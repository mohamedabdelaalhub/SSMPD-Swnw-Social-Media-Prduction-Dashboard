-- Live dry-run of 20261208150000_employee_debt_at_arrival.sql («على حساب الموظف — يتخصم من المرتب» at «تحصيل عند الوصول»; owner report
-- 2026-12-08, visit 445). ONE transaction ending in ROLLBACK, run as postgres; the migration body is applied inside it verbatim.
-- Every call AS A PLAIN reception account (xr_a / xr_e pick) / a financial manager. Output: ONE table — codes, counts, yes/no only.
--   A1 visit_options on an open, not executed, not package visit of an employee / first-degree relative with an amount (prefer 445)
--   A2 the request on the VISIT → pending, no invoice yet, amount = what the arrival card shows; the same token again → the same row
--   A3 board / due → «على حساب الموظف» (state 'employee')
--   A4 the requester approves → refused (the reception is not a reviewer)
--   A5 a financial manager approves before «تنفيذ» → refused «الزيارة لسه ما اتنفذتش»
--   A6 the financial manager rejects (with a reason) → rejected; A7 no payment / allocation / journal for the visit
-- («تنفيذ» → tied to the invoice → the base approval posts it: tests/employee-debt-at-arrival-sql.cjs on the REAL 20261126210000.)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «على حساب الموظف — يتخصم من المرتب» at «تحصيل عند الوصول» (owner report 2026-12-08 via main chat 7: visit 445, an employee
-- (EMP-000007) with «خصم العاملين 40%», 100 → 60, and «طريقة السداد» had no «يتخصم من المرتب» — «مفيش اوبشن يتخصم من المرتب»).
-- Until now the option was only in «تسجيل تحصيل» of an EXECUTED service invoice; at arrival there is no invoice yet (the money taken
-- there is the patient's credit, used at «تنفيذ»). Now the SAME request can be made on the VISIT, before «تنفيذ»:
--   * clinic_finance.employee_debts: + visit_id; invoice_id may stay empty ONLY for a 'service' request made on a visit.
--   * public.clinic_finance_employee_debt (rename-wrap, the same RPC):
--       visit_options {visit_id}  — what «تحصيل عند الوصول» needs: live, the eligible employees (clinic_reception.staff_for_patient,
--                                    the same rule as «خصم العاملين»), package?, executed?, the amount the arrival card shows
--                                    (clinic_reception.visit_to_collect: after the booking discount), the open request.
--       request {kind 'service', visit_id, person_id, months, first_month, reason, token} — the same checks as the invoice request
--                                    ('collect' access, live, eligible employee, not a package, an amount, once / 2–12 months from this
--                                    month or the next 3, a reason, one open request per visit, idempotent per token), for an OPEN
--                                    visit not executed yet (executed → «تسجيل تحصيل» of the invoice, as before). No money moves.
--       options / review          — a visit request is tied to the visit's service invoice once «تنفيذ» made it (exactly one
--                                    unpaid non-package service invoice; clinic_finance.employee_debt_link, audited). Approval is the
--                                    base one unchanged (financial manager / owner, never the requester; the posting Dr 1142 / Cr 1122,
--                                    the allocation 'employee', the installments, the advance) — and it still refuses when the
--                                    invoice's due is not the requested amount («ارفضه واطلب تاني»). Before «تنفيذ»: approval is
--                                    refused («الزيارة لسه ما اتنفذتش»); rejecting / cancelling work as before.
--   * public.clinic_reception_arrival (rename-wrap): 'board' rows with an open visit request get state 'employee' (+ status / employee);
--     'due' gets employee_debt — so the card says «على حساب الموظف — مستني الموافقة» instead of «مستني تحصيل».
--   * clinic_finance.employee_debt_row: + visit_id, at_arrival, and the visit number from the visit while there is no invoice.
-- No direct write from the page; every write is through these functions. Previous bodies kept:
-- clinic_finance.employee_debt_before_arrival, clinic_reception.arrival_before_employee_debt, the row function's text in
-- clinic_finance.employee_debt_saved_defs ('employee_debt_row_before_arrival'). Nothing removed.
-- Rollback: supabase/rollbacks/20261208150000_employee_debt_at_arrival.rollback.sql
-- Live dry-run (rolled back): tests/employee-debt-at-arrival-live-rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_finance_employee_debt(text,jsonb)') is null or to_regclass('clinic_finance.employee_debts') is null
     or to_regprocedure('public.clinic_reception_arrival(uuid,text,jsonb)') is null or to_regprocedure('clinic_reception.visit_to_collect(uuid)') is null
     or to_regprocedure('clinic_finance.employee_debt_row(clinic_finance.employee_debts)') is null then
    raise exception 'طبّق «على حساب الموظف» (20261126210000) و«التحصيل عند الوصول» (20261205100000) الأول'; end if;
  if to_regprocedure('clinic_finance.employee_debt_before_arrival(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into clinic_finance.employee_debt_saved_defs values
  ('employee_debt_row_before_arrival', pg_get_functiondef('clinic_finance.employee_debt_row(clinic_finance.employee_debts)'::regprocedure));

alter table clinic_finance.employee_debts add column visit_id uuid references clinic_reception.visits(id);
alter table clinic_finance.employee_debts alter column invoice_id drop not null;
alter table clinic_finance.employee_debts add constraint employee_debts_invoice_or_visit
  check (invoice_id is not null or (kind = 'service' and visit_id is not null));
create unique index employee_debts_visit_once on clinic_finance.employee_debts(visit_id)
  where kind = 'service' and visit_id is not null and status in ('pending', 'approved');

create or replace function clinic_finance.employee_debt_row(x clinic_finance.employee_debts) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', x.id, 'kind', x.kind, 'workspace_id', x.workspace_id, 'invoice_id', x.invoice_id, 'payment_id', x.payment_id,
    'invoice_no', (select invoice_no from clinic_reception.invoices where id = x.invoice_id),
    'visit_no', coalesce((select v.visit_no from clinic_reception.invoices i join clinic_reception.visits v on v.id = i.visit_id where i.id = x.invoice_id),
                         (select v.visit_no from clinic_reception.visits v where v.id = x.visit_id)),
    'visit_id', coalesce(x.visit_id, (select i.visit_id from clinic_reception.invoices i where i.id = x.invoice_id)), 'at_arrival', x.visit_id is not null,
    'person_id', x.person_id, 'person_name', x.person_name, 'relation', x.relation, 'amount', x.amount, 'months', x.months,
    'first_month', x.first_month, 'installment', round(x.amount / x.months, 2), 'reason', x.reason, 'status', x.status,
    'at', x.requested_at, 'by', (select name from public.admins where id = x.requested_by), 'mine', x.requested_by = public.my_admin_id(),
    'reviewed_by', (select name from public.admins where id = x.reviewed_by), 'reviewed_at', x.reviewed_at, 'note', x.review_note,
    'shift_open', x.shift_open,
    'recovered', coalesce((select sum(i.amount) from clinic_finance.employee_debt_installments i join clinic_finance.business_requests b on b.id = i.payroll_id
                            where i.debt_id = x.id and b.status = 'approved'), 0),
    'last_month', (select max(month) from clinic_finance.employee_debt_installments where debt_id = x.id))
$$;
revoke all on function clinic_finance.employee_debt_row(clinic_finance.employee_debts) from public, anon, authenticated;

-- a visit request → the visit's service invoice, once «تنفيذ» made it (exactly one unpaid, non-package; not already requested)
create function clinic_finance.employee_debt_link(p_debt uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_finance.employee_debts%rowtype; ids uuid[];
begin
  select * into x from clinic_finance.employee_debts where id = p_debt for update;
  if not found or x.invoice_id is not null or x.visit_id is null or x.status <> 'pending' then return x.invoice_id; end if;
  select array_agg(i.id order by i.created_at, i.id) into ids from clinic_reception.invoices i
   where i.visit_id = x.visit_id and i.kind = 'service' and i.package_id is null and coalesce(clinic_reception.due(i.id), 0) > 0;
  if coalesce(array_length(ids, 1), 0) <> 1 then return null; end if;
  if exists (select 1 from clinic_finance.employee_debts d where d.invoice_id = ids[1] and d.kind = 'service' and d.status in ('pending', 'approved')) then return null; end if;
  update clinic_finance.employee_debts set invoice_id = ids[1] where id = x.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (coalesce(public.my_admin_id(), x.requested_by), 'employee_debt_link', x.id, jsonb_build_object('visit_id', x.visit_id, 'invoice_id', ids[1]));
  return ids[1];
end $$;
revoke all on function clinic_finance.employee_debt_link(uuid) from public, anon, authenticated;

alter function public.clinic_finance_employee_debt(text, jsonb) rename to employee_debt_before_arrival;
alter function public.employee_debt_before_arrival(text, jsonb) set schema clinic_finance;
revoke all on function clinic_finance.employee_debt_before_arrival(text, jsonb) from public, anon, authenticated;

create function public.clinic_finance_employee_debt(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); x clinic_finance.employee_debts%rowtype; vis clinic_reception.visits%rowtype; who record;
  amt numeric; n int; m0 date; tok uuid; why text; d uuid; ws uuid; cairo date := (now() at time zone 'Africa/Cairo')::date;
begin
  p := coalesce(p, '{}'::jsonb);
  if p_action = 'visit_options' then
    if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
    begin select * into vis from clinic_reception.visits where id = nullif(p->>'visit_id', '')::uuid; exception when others then vis := null; end;
    if vis.id is null then raise exception 'الزيارة مش موجودة'; end if;
    perform clinic_reception.access(vis.workspace_id, 'collect');
    if not exists (select 1 from clinic_reception.workspaces where id = vis.workspace_id and mode = 'live') then return jsonb_build_object('live', false, 'staff', '[]'::jsonb); end if;
    return jsonb_build_object('live', true, 'visit_id', vis.id, 'visit_status', vis.status,
      'executed', exists (select 1 from clinic_reception.invoices i where i.visit_id = vis.id and i.kind = 'service'),
      'package', coalesce((select a.package_id is not null from clinic_reception.appointments a where a.id = vis.appointment_id), false),
      'amount', clinic_reception.visit_to_collect(vis.id),
      'staff', coalesce((select jsonb_agg(jsonb_build_object('id', s.person_id, 'name', s.name, 'code', s.code, 'relation', s.relation))
                          from clinic_reception.staff_for_patient(vis.patient_id, cairo) s), '[]'::jsonb),
      'default_person', (select a.discount_staff_id from clinic_reception.appointments a where a.id = vis.appointment_id),
      'next_month', (date_trunc('month', cairo) + interval '1 month')::date,
      'open', (select clinic_finance.employee_debt_row(e) from clinic_finance.employee_debts e where e.visit_id = vis.id and e.status in ('pending', 'approved') limit 1));
  end if;

  if p_action = 'request' and p->>'kind' = 'service' and nullif(p->>'invoice_id', '') is null and nullif(p->>'visit_id', '') is not null then
    if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
    tok := nullif(p->>'token', '')::uuid;
    if tok is null then raise exception 'طلب غير صالح'; end if;
    select * into x from clinic_finance.employee_debts where requested_by = me and token = tok;
    if found then return clinic_finance.employee_debt_row(x); end if;
    n := coalesce(nullif(p->>'months', '')::int, 1);
    if n < 1 or n > 12 then raise exception 'عدد الشهور من 1 لـ 12'; end if;
    m0 := date_trunc('month', coalesce(nullif(p->>'first_month', '')::date, (date_trunc('month', cairo) + interval '1 month')::date))::date;
    if m0 < date_trunc('month', cairo)::date or m0 > (date_trunc('month', cairo) + interval '3 months')::date then
      raise exception 'أول خصم من مرتب الشهر ده أو الـ 3 شهور الجايين'; end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 3 then raise exception 'اكتب السبب'; end if;
    begin select * into vis from clinic_reception.visits where id = (p->>'visit_id')::uuid for update; exception when others then vis := null; end;
    if vis.id is null then raise exception 'الزيارة مش موجودة'; end if;
    perform clinic_reception.access(vis.workspace_id, 'collect');
    if not exists (select 1 from clinic_reception.workspaces where id = vis.workspace_id and mode = 'live') then raise exception 'على حساب الموظف في المساحة الحقيقية بس'; end if;
    if vis.status <> 'open' then raise exception 'الزيارة دي اتقفلت — سجّلها من «تسجيل تحصيل» للفاتورة'; end if;
    if exists (select 1 from clinic_reception.invoices i where i.visit_id = vis.id and i.kind = 'service') then
      raise exception 'الزيارة اتنفذت — سجّلها من «تسجيل تحصيل» للفاتورة (طريقة السداد «على حساب الموظف»)'; end if;
    if exists (select 1 from clinic_reception.appointments a where a.id = vis.appointment_id and a.package_id is not null) then
      raise exception 'فواتير الباكدج مش بتتحوّل على حساب الموظف'; end if;
    amt := clinic_reception.visit_to_collect(vis.id);
    if amt is null or amt <= 0 then raise exception 'الزيارة مفيش عليها مبلغ'; end if;
    select * into who from clinic_reception.staff_for_patient(vis.patient_id, cairo) s where s.person_id = nullif(p->>'person_id', '')::uuid;
    if not found then
      raise exception 'على حساب الموظف للموظفين الشغالين وقرايبهم من الدرجة الأولى بس — المريض لازم يكون الموظف نفسه أو مربوط بيه في «أفراد العيلة»'; end if;
    if exists (select 1 from clinic_finance.employee_debts e where e.visit_id = vis.id and e.kind = 'service' and e.status in ('pending', 'approved')) then
      raise exception 'عليه طلب بالفعل'; end if;
    insert into clinic_finance.employee_debts(kind, workspace_id, patient_id, invoice_id, visit_id, payment_id, person_id, person_name, relation, amount, months, first_month, reason, requested_by, token)
      values ('service', vis.workspace_id, vis.patient_id, null, vis.id, null, who.person_id, who.name, who.relation, round(amt, 2), n, m0, left(why, 300), me, tok)
      returning * into x;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'employee_debt_request', x.id, clinic_finance.employee_debt_row(x));
    return clinic_finance.employee_debt_row(x);
  end if;

  if p_action = 'options' and nullif(p->>'invoice_id', '') is not null then
    -- «تسجيل تحصيل» of the visit's invoice after «تنفيذ»: a visit request becomes this invoice's request (shown as open there)
    begin ws := (p->>'workspace_id')::uuid; exception when others then ws := null; end;
    perform clinic_reception.access(ws, 'collect');
    begin
      select e.id into d from clinic_finance.employee_debts e join clinic_reception.invoices i on i.visit_id = e.visit_id
       where i.id = (p->>'invoice_id')::uuid and i.workspace_id = ws and e.invoice_id is null and e.status = 'pending' limit 1;
    exception when others then d := null; end;
    if d is not null then perform clinic_finance.employee_debt_link(d); end if;
  end if;

  if p_action = 'review' then
    begin select * into x from clinic_finance.employee_debts where id = nullif(p->>'id', '')::uuid; exception when others then x := null; end;
    if x.id is not null and x.invoice_id is null and x.visit_id is not null and x.status = 'pending' then
      perform clinic_finance.employee_debt_link(x.id);
      if p->>'ok' = 'true' and (select invoice_id from clinic_finance.employee_debts where id = x.id) is null then
        if not (public.has_role('financial_manager') or public.has_role('super_admin')) then
          raise exception 'الموافقة للمدير المالي أو المالك بس' using errcode = '42501'; end if;
        if x.requested_by = me then raise exception 'الموافقة لازم من شخص غير اللي طلب'; end if;
        if exists (select 1 from clinic_reception.invoices i where i.visit_id = x.visit_id and i.kind = 'service') then
          raise exception 'الزيارة فيها أكتر من فاتورة أو الفاتورة اتدفعت — ارفض الطلب واطلبه من «تسجيل تحصيل» للفاتورة'; end if;
        raise exception 'الزيارة لسه ما اتنفذتش — الموافقة بعد «تنفيذ» (لما الفاتورة تتعمل)';
      end if;
    end if;
  end if;

  return clinic_finance.employee_debt_before_arrival(p_action, p);
end $$;
revoke all on function public.clinic_finance_employee_debt(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_employee_debt(text, jsonb) to authenticated;

alter function public.clinic_reception_arrival(uuid, text, jsonb) rename to arrival_before_employee_debt;
alter function public.arrival_before_employee_debt(uuid, text, jsonb) set schema clinic_reception;

create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.arrival_before_employee_debt(p_workspace, p_action, p_payload);
  if p_action = 'board' and jsonb_typeof(r->'rows') = 'array' then
    r := r || jsonb_build_object('rows', coalesce((
      select jsonb_agg(case when e.id is not null and x->>'state' <> 'paid'
                            then x || jsonb_build_object('state', 'employee', 'employee_debt', jsonb_build_object('status', e.status, 'person_name', e.person_name))
                            else x end order by o)
        from jsonb_array_elements(r->'rows') with ordinality q(x, o)
        left join lateral (select e2.* from clinic_finance.employee_debts e2
                            where e2.visit_id = nullif(x->>'visit_id', '')::uuid and e2.status in ('pending', 'approved') limit 1) e on true), '[]'::jsonb));
  elsif p_action = 'due' and nullif(r->>'visit_id', '') is not null then
    r := r || jsonb_build_object('employee_debt', (select jsonb_build_object('id', e.id, 'status', e.status, 'person_name', e.person_name, 'months', e.months)
      from clinic_finance.employee_debts e where e.visit_id = (r->>'visit_id')::uuid and e.status in ('pending', 'approved') limit 1));
  end if;
  return r;
end $$;
-- the wrappers get exactly the privileges of the functions they wrap
do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_arrival(uuid,text,jsonb) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.arrival_before_employee_debt(uuid,text,jsonb)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_arrival(uuid,text,jsonb) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.arrival_before_employee_debt(uuid,text,jsonb) from public, anon, authenticated';
end $$;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; fm_uid uuid; vis record; o jsonb; r jsonb; r2 jsonb; b jsonb; dd jsonb; err text; tok uuid := gen_random_uuid();
  pay0 int; alloc0 int; jr0 int;
begin
  -- the visit first (any live workspace), then a PLAIN reception account that really has 'collect' on THAT workspace
  select v.id, v.visit_no, v.appointment_id, v.workspace_id into vis from clinic_reception.visits v
    join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
   where v.status = 'open'
     and not exists (select 1 from clinic_reception.invoices i where i.visit_id = v.id and i.kind = 'service')
     and not exists (select 1 from clinic_reception.appointments a where a.id = v.appointment_id and a.package_id is not null)
     and exists (select 1 from clinic_reception.staff_for_patient(v.patient_id, (now() at time zone 'Africa/Cairo')::date))
     and clinic_reception.visit_to_collect(v.id) > 0
   order by (v.visit_no::text = '445') desc, v.opened_at desc limit 1;
  if vis.id is null then raise exception 'dry-run: no open, not executed visit of an employee / relative with an amount on live right now'; end if;
  ws := vis.workspace_id;
  for rec_uid, rec_id in
    select xr_a.user_id, xr_a.id from public.admins xr_a
     where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
       and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                         and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     order by xr_a.created_at, xr_a.id
  loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec_uid::text, true);
    begin perform clinic_reception.access(ws, 'collect'); exit; exception when others then rec_uid := null; rec_id := null; end;
  end loop;
  select a.user_id into fm_uid from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' and a.id is distinct from rec_id order by a.created_at limit 1;
  if rec_uid is null then raise exception 'dry-run: no plain reception account with collect access on the visit workspace'; end if;
  select count(*) into pay0 from clinic_reception.payments;
  select count(*) into alloc0 from clinic_reception.allocations a join clinic_reception.invoices i on i.id = a.invoice_id where i.visit_id = vis.id;
  select count(*) into jr0 from clinic_reception.journal where source like 'employee_debt%';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);

  set local role authenticated;
  begin o := public.clinic_finance_employee_debt('visit_options', jsonb_build_object('visit_id', vis.id)); err := null; exception when others then o := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A1 visit ' || vis.visit_no || ' visit_options', 'live, not executed, not package, an amount, ≥ 1 employee, nothing open',
    coalesce(err, 'live=' || (o->>'live') || ' executed=' || (o->>'executed') || ' package=' || (o->>'package') || ' amount>0=' || ((o->>'amount')::numeric > 0)
      || ' staff=' || jsonb_array_length(o->'staff') || ' (' || coalesce((select string_agg(x->>'code', ',') from jsonb_array_elements(o->'staff') x), '') || ') open=' || coalesce(o->>'open', 'none')),
    err is null and (o->>'live')::boolean and not (o->>'executed')::boolean and not (o->>'package')::boolean and (o->>'amount')::numeric > 0
      and jsonb_array_length(o->'staff') > 0 and o->'open' = 'null'::jsonb);

  set local role authenticated;
  begin
    r := public.clinic_finance_employee_debt('request', jsonb_build_object('kind', 'service', 'visit_id', vis.id, 'person_id', o->'staff'->0->>'id',
           'months', 1, 'reason', 'dry-run — يتخصم من المرتب', 'token', tok));
    r2 := public.clinic_finance_employee_debt('request', jsonb_build_object('kind', 'service', 'visit_id', vis.id, 'person_id', o->'staff'->0->>'id',
           'months', 1, 'reason', 'dry-run — يتخصم من المرتب', 'token', tok)); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A2 request on the visit', 'pending, no invoice, amount = the card''s, same token → same row',
    coalesce(err, 'status=' || (r->>'status') || ' invoice=' || coalesce(r->>'invoice_id', 'none') || ' amount=card:' || ((r->>'amount')::numeric = round(clinic_reception.visit_to_collect(vis.id), 2))
      || ' visit_no=' || (r->>'visit_no') || ' same=' || (r->>'id' = r2->>'id')),
    err is null and r->>'status' = 'pending' and r->>'invoice_id' is null and (r->>'amount')::numeric = round(clinic_reception.visit_to_collect(vis.id), 2) and r->>'id' = r2->>'id');

  set local role authenticated;
  begin b := public.clinic_reception_arrival(ws, 'board', jsonb_build_object('appointment_ids', jsonb_build_array(vis.appointment_id)));
        dd := public.clinic_reception_arrival(ws, 'due', jsonb_build_object('visit_id', vis.id)); err := null;
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('A3 board / due', 'state employee, due.employee_debt pending',
    coalesce(err, 'board=' || coalesce((select x->>'state' from jsonb_array_elements(b->'rows') x where x->>'visit_id' = vis.id::text), 'none') || ' due=' || coalesce(dd->'employee_debt'->>'status', 'none')),
    err is null and (select x->>'state' from jsonb_array_elements(b->'rows') x where x->>'visit_id' = vis.id::text) = 'employee' and dd->'employee_debt'->>'status' = 'pending');

  set local role authenticated;
  begin perform public.clinic_finance_employee_debt('review', jsonb_build_object('id', r->>'id', 'ok', true)); err := 'approved?!'; exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('A4 the requester approves', 'refused', err, err like 'الموافقة للمدير المالي أو المالك بس%');

  if fm_uid is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm_uid::text, true);
    set local role authenticated;
    begin perform public.clinic_finance_employee_debt('review', jsonb_build_object('id', r->>'id', 'ok', true)); err := 'approved?!'; exception when others then err := sqlerrm; end;
    reset role;
    insert into dry values ('A5 financial manager approves before «تنفيذ»', 'refused «الزيارة لسه ما اتنفذتش»', err, err like 'الزيارة لسه ما اتنفذتش%');
    set local role authenticated;
    begin r2 := public.clinic_finance_employee_debt('review', jsonb_build_object('id', r->>'id', 'ok', false, 'note', 'dry-run')); err := null; exception when others then err := sqlerrm; end;
    reset role;
    insert into dry values ('A6 financial manager rejects', 'rejected', coalesce(err, r2->>'status'), err is null and r2->>'status' = 'rejected');
  else
    insert into dry values ('A5/A6 financial manager', 'a financial manager account', 'none active — skipped', true);
  end if;
  insert into dry values ('A7 no money', 'no payment, no allocation on the visit, no employee-debt journal',
    'payments+' || ((select count(*) from clinic_reception.payments) - pay0) || ' allocations+' || ((select count(*) from clinic_reception.allocations a join clinic_reception.invoices i on i.id = a.invoice_id where i.visit_id = vis.id) - alloc0)
      || ' journal+' || ((select count(*) from clinic_reception.journal where source like 'employee_debt%') - jr0),
    (select count(*) from clinic_reception.payments) = pay0 and (select count(*) from clinic_reception.journal where source like 'employee_debt%') = jr0);
end $t$;
select * from dry;
rollback;
