-- The accountant on desk claims (20261226040000), on top of #1782: this is the live dry-run of 20261224240000 with this file's body after it, its rows A1-A4, and both ways back.
-- LIVE dry-run of 20261224240000_desk_claims_entity_dues — everything ROLLS BACK. As postgres. No names, invented amounts.
-- Throwaway people (@invalid.test): a cashier, a finance manager, a super admin; every step through the RPC the screen calls.
-- ONLY AFTER CLOSING: it holds the finance day lock and locks on clinic_reception.claims/requests until its rollback (the last rows print the seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

create temp table _led on commit drop as select (select count(*) from clinic_finance.entries) n, (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1121') b;
create temp table _cols on commit drop as select table_schema, table_name, column_name, is_nullable from information_schema.columns where table_schema in ('clinic_finance', 'clinic_reception');
create temp table _trg on commit drop as select tgrelid, tgname from pg_trigger where not tgisinternal and tgname !~ '^ro_';

-- >>> body >>>
do $$
declare f text;
begin
  if to_regclass('clinic_finance.desk_claims_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['public.entity_claims_workspace(uuid,date,date,text)', 'public.entity_claim_document(text,uuid)', 'public.entity_service_bill(jsonb,uuid)',
      'public.entity_billing_context(uuid)', 'public.entity_claim_batch_command(text,jsonb,uuid)', 'public.entity_claim_collect(uuid,numeric,text,text,uuid,uuid)',
      'public.entity_claim_adjust(text,jsonb,uuid)', 'clinic_finance.claim_due(uuid)', 'clinic_finance.branch_scope_claims(jsonb,uuid[])',
      'public.insurance_claims_workspace(uuid)', 'clinic_reception.void_direct_ok(uuid,uuid)', 'clinic_reception.doctor_reduction(uuid,numeric,numeric)',
      'clinic_reception.account(text)', 'clinic_finance.in_branches(uuid,uuid[])'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
  if clinic_reception.account('1123') <> '1121' then raise exception 'حصة الجهة في الاستقبال مش بتترحّل على 1121 — راجع الأول'; end if;
end $$;

create table clinic_finance.desk_claims_saved_defs (sig text primary key, def text not null, new_def text not null);
alter table clinic_finance.desk_claims_saved_defs enable row level security;
revoke all on clinic_finance.desk_claims_saved_defs from public, anon, authenticated;

alter table clinic_finance.insurance_claims add column desk_claim_id uuid references clinic_reception.claims(id);
create unique index insurance_claims_desk_claim on clinic_finance.insurance_claims(desk_claim_id) where desk_claim_id is not null;
alter table clinic_finance.insurance_claims alter column invoice_id drop not null;
alter table clinic_finance.insurance_claims add constraint insurance_claims_one_source check ((invoice_id is null) <> (desk_claim_id is null));
alter table clinic_finance.entity_claim_batch_lines alter column invoice_id drop not null;

create function clinic_finance.desk_claim_branch(p_desk uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select w.branch_id from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id where c.id = p_desk $$;
revoke all on function clinic_finance.desk_claim_branch(uuid) from public, anon, authenticated;

-- the visit (public.patient_visits) has a service performed at the desk
create function clinic_reception.visit_performed_at_desk(p_visit uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
                   join clinic_reception.orders o on o.visit_id = v.id and o.status = 'completed' where v.archive_visit_id = p_visit) $$;
revoke all on function clinic_reception.visit_performed_at_desk(uuid) from public, anon, authenticated;

-- the claim's document, in the same shape as entity_service_invoices.snapshot (list, batch statement, Excel and print read that shape)
create function clinic_finance.desk_claim_doc(p_desk uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.claims%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; ent record; pt record; sv record; pr record;
  k uuid; t clinic_finance.entity_billing_terms%rowtype; member text; mat numeric; net numeric; gross numeric; total numeric; lines jsonb; pays jsonb; cov numeric;
begin
  select * into c from clinic_reception.claims where id = p_desk; if not found then return null; end if;
  select * into i from clinic_reception.invoices where id = c.invoice_id;
  select * into o from clinic_reception.orders where id = i.order_id;
  select e.contracting_entity_id eid, coalesce(x.name, e.name) ename into ent from clinic_reception.entities e
    left join public.contracting_entities x on x.id = e.contracting_entity_id where e.id = c.entity_id;
  select p.name, p.file_no, p.patient_id into pt from clinic_reception.patients p where p.id = i.patient_id;
  select s.name, s.department, s.price, s.pricing_service_id into sv from clinic_reception.services s where s.id = o.service_id;
  select p.name, p.department into pr from clinic_reception.providers p where p.id = o.provider_id;
  k := clinic_finance.try_uuid(case when coalesce((c.snapshot->>'after_service')::boolean, false) then c.snapshot->>'contract_id' else c.snapshot->>'external_contract_id' end);
  select x.id into k from public.contracting_entity_contracts x where x.id = k;
  select * into t from clinic_finance.entity_billing_terms where contract_id = k;
  select l.member_reference into member from public.contract_patient_links l where l.contract_id = k and l.patient_id = pt.patient_id limit 1;
  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat from clinic_reception.movements m where m.workspace_id = i.workspace_id and m.source_id = o.id and m.kind = 'sale';
  if coalesce((c.snapshot->>'after_service')::boolean, false) then
    net := round((c.snapshot->>'price')::numeric * coalesce((c.snapshot->>'quantity')::numeric, 1), 2); mat := 0; gross := greatest(i.amount, net);
  else
    mat := round(mat, 2); net := i.amount - mat;
    gross := case when o.entitlement_id is null then greatest(net, round(coalesce((o.snapshot->>'price')::numeric, sv.price, 0) * o.quantity, 2)) else net end;
  end if;
  total := net + mat; cov := (c.snapshot->>'coverage')::numeric;
  lines := jsonb_build_array(jsonb_build_object('kind', 'service', 'name', coalesce(o.snapshot->>'name', sv.name, i.description), 'category', sv.department,
    'quantity', o.quantity, 'unit', 'خدمة', 'gross', gross, 'discount', gross - net, 'net', net, 'copay_type', 'percentage', 'copay_value', 100 - cov,
    'patient', net - c.amount, 'entity', c.amount));
  if mat > 0 then lines := lines || jsonb_build_array(jsonb_build_object('kind', 'supply', 'name', 'مستلزمات إضافية', 'quantity', 1, 'unit', 'مجموعة',
    'gross', mat, 'discount', 0, 'net', mat, 'patient', mat, 'entity', 0)); end if;
  select coalesce(jsonb_agg(jsonb_build_object('receipt_no', x.r, 'method', x.m, 'reference', x.f, 'amount', x.a) order by x.at), '[]'::jsonb) into pays from (
    select to_jsonb(p)->>'receipt_no' r, p.method m, p.reference f, sum(a.amount) a, min(a.created_at) at
      from clinic_reception.allocations a join clinic_reception.payments p on p.id = a.payment_id where a.invoice_id = i.id and a.source = 'payment' group by p.id) x;
  return jsonb_build_object('desk_claim', true, 'desk_claim_id', c.id, 'invoice_id', i.id, 'reference', 'RX-' || i.invoice_no, 'patient_id', pt.patient_id,
    'patient_name', pt.name, 'medical_record_no', pt.file_no, 'member_reference', coalesce(nullif(btrim(coalesce(member, '')), ''), nullif(c.snapshot->>'coupon', '')),
    'doctor_name', pr.name, 'specialty', pr.department, 'service_id', sv.pricing_service_id, 'service_name', coalesce(o.snapshot->>'name', sv.name, i.description),
    'service_category', sv.department, 'entity_service_name', c.snapshot->>'entity_service_name', 'entity_service_code', c.snapshot->>'entity_service_code',
    'service_date', (i.created_at at time zone 'Africa/Cairo')::date, 'contract_id', k, 'entity_id', ent.eid, 'entity_name', ent.ename,
    'authorization_ref', c.authorization_ref, 'invoice_note', t.invoice_note, 'requirements', t.requirements, 'settlement_days', coalesce(t.settlement_days, 30),
    'account_code', clinic_reception.account('1123'), 'currency', 'EGP', 'lines', lines, 'total', total, 'patient_total', total - c.amount, 'entity_total', c.amount,
    'service_net', net, 'payments', pays);
end $$;
revoke all on function clinic_finance.desk_claim_doc(uuid) from public, anon, authenticated;

-- one desk claim → one finance claim. No entry. Idempotent. null = nothing to link.
create function clinic_finance.desk_claim_link(p_desk uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.claims%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; q jsonb; open numeric; who uuid; ref text; svc uuid; v uuid;
begin
  select x.* into c from clinic_reception.claims x join clinic_reception.workspaces w on w.id = x.workspace_id and w.mode = 'live' where x.id = p_desk;
  if not found then return null; end if;
  select id into v from clinic_finance.insurance_claims where desk_claim_id = c.id; if found then return v; end if;
  open := c.amount - c.paid - c.contractual;
  if open <= 0 or c.allowance <> 0 then return null; end if;
  -- a desk request on it is waiting: it stays on the desk path until that is decided (then the next claim links it)
  if exists (select 1 from clinic_reception.requests r where r.subject_id = c.id and r.kind like 'claim\_%' and r.status = 'pending') then return null; end if;
  select * into i from clinic_reception.invoices where id = c.invoice_id; select * into o from clinic_reception.orders where id = i.order_id;
  who := coalesce(public.my_admin_id(), o.executed_by, o.created_by); q := clinic_finance.desk_claim_doc(c.id);
  ref := q->>'reference'; if exists (select 1 from clinic_finance.insurance_claims where reference = ref) then ref := ref || '-' || left(c.id::text, 8); end if;
  select s.id into svc from public.pricing_services s where s.id = clinic_finance.try_uuid(q->>'service_id');
  insert into clinic_finance.insurance_claims(desk_claim_id, reference, insurer, amount, created_by, token, created_at, contract_id, service_id, center_price,
      contracted_price, contractual_discount, patient_copay, receivable_account_code)
    values (c.id, ref, q->>'entity_name', open, who, c.id, i.created_at, clinic_finance.try_uuid(q->>'contract_id'), svc, (q->'lines'->0->>'gross')::numeric,
      (q->>'total')::numeric, (q->'lines'->0->>'discount')::numeric, (q->>'patient_total')::numeric, q->>'account_code') returning id into v;
  update clinic_reception.claims set snapshot = snapshot || jsonb_build_object('finance_claim_id', v) where id = c.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (who, 'desk_claim_linked', v, jsonb_build_object('desk_claim_id', c.id, 'amount', open));
  return v;
end $$;
revoke all on function clinic_finance.desk_claim_link(uuid) from public, anon, authenticated;

-- every open desk claim that has no finance claim yet; one that fails never stops the others, nor «نفّذ» (it is tried again with the next claim)
create function clinic_finance.desk_claims_sync() returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare z record; n integer := 0;
begin
  for z in select c.id, coalesce(public.my_admin_id(), o.executed_by, o.created_by) who from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id and w.mode = 'live'
             join clinic_reception.invoices i on i.id = c.invoice_id join clinic_reception.orders o on o.id = i.order_id
            where c.status <> 'settled' and c.allowance = 0 and not exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = c.id) order by i.created_at, c.id loop
    begin
      if clinic_finance.desk_claim_link(z.id) is not null then n := n + 1; end if;
    exception when others then
      insert into clinic_finance.audit(actor, action, entity_id, detail) select z.who, 'desk_claim_link_failed', z.id, jsonb_build_object('error', left(sqlerrm, 500))
       where not exists (select 1 from clinic_finance.audit a where a.action = 'desk_claim_link_failed' and a.entity_id = z.id);
    end;
  end loop;
  return n;
end $$;
revoke all on function clinic_finance.desk_claims_sync() from public, anon, authenticated;

create function clinic_finance.desk_claim_follow() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'INSERT' then perform clinic_finance.desk_claims_sync(); return null; end if;
  -- voided at the desk: its own entries already took 1121 back
  if coalesce((new.snapshot->>'voided')::boolean, false) and not coalesce((old.snapshot->>'voided')::boolean, false) then
    update clinic_finance.insurance_claims set status = 'cancelled', updated_at = now() where desk_claim_id = new.id and status <> 'cancelled';
  end if;
  return null;
end $$;
revoke all on function clinic_finance.desk_claim_follow() from public, anon, authenticated;
create trigger zz_desk_claim_link after insert on clinic_reception.claims for each row execute function clinic_finance.desk_claim_follow();
create trigger zz_desk_claim_void after update of snapshot on clinic_reception.claims for each row execute function clinic_finance.desk_claim_follow();

-- may the desk still take it back? not while finance holds it in a live batch or a request on it waits
create function clinic_finance.desk_claim_free(p_desk uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select not exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = p_desk
    and (exists (select 1 from clinic_finance.entity_claim_batch_lines l where l.claim_id = k.id and not l.released)
      or exists (select 1 from clinic_finance.insurance_actions a where a.claim_id = k.id and a.status = 'pending'))) $$;
revoke all on function clinic_finance.desk_claim_free(uuid) from public, anon, authenticated;

-- finance → desk: the amounts the desk screens and the reports read
create function clinic_finance.desk_claim_money(p_claim uuid, p_paid numeric, p_cut numeric, p_status text) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d uuid; al numeric;
begin
  select desk_claim_id into d from clinic_finance.insurance_claims where id = p_claim; if d is null then return; end if;
  al := greatest(0, least(clinic_finance.claim_allowance(p_claim), clinic_finance.claim_due(p_claim)));
  update clinic_reception.claims set paid = paid + p_paid, contractual = contractual + p_cut, allowance = al,
         status = case when amount = paid + p_paid + contractual + p_cut then 'settled' else coalesce(p_status, status) end where id = d;
end $$;
revoke all on function clinic_finance.desk_claim_money(uuid, numeric, numeric, text) from public, anon, authenticated;

create function clinic_finance.desk_claim_receipt() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_finance.desk_claim_money(new.claim_id, case when tg_op = 'INSERT' then new.amount else 0 end, 0, null);
  return null;
end $$;
revoke all on function clinic_finance.desk_claim_receipt() from public, anon, authenticated;
create trigger zz_desk_claim_receipt after insert or update of released_allowance on clinic_finance.insurance_claim_receipts for each row execute function clinic_finance.desk_claim_receipt();

create function clinic_finance.desk_claim_action() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.claims%rowtype; i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; fee numeric := 0; rq uuid;
begin
  if new.status <> 'approved' or old.status = 'approved' then return null; end if;
  select x.* into c from clinic_finance.insurance_claims k join clinic_reception.claims x on x.id = k.desk_claim_id where k.id = new.claim_id for update of x;
  if not found then return null; end if;
  if new.kind in ('contractual', 'credit_loss') then
    select * into i from clinic_reception.invoices where id = c.invoice_id; select * into o from clinic_reception.orders where id = i.order_id;
    if new.kind = 'contractual' then fee := coalesce(clinic_reception.doctor_reduction(i.id, coalesce(o.doctor_fee, 0), new.amount), 0); end if;
    -- the approved request is the desk's own record of the cut: «المرفوضات والتسويات» and the next fee reduction read it
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by, reviewed_by, review_note)
      values (c.workspace_id, case new.kind when 'contractual' then 'claim_contractual' else 'claim_loss' end, c.id, new.amount,
        jsonb_build_object('finance_action_id', new.id), new.reason, new.reference, 'approved', new.created_by, new.reviewed_by, new.review_note) returning id into rq;
  end if;
  perform clinic_finance.desk_claim_money(new.claim_id, case new.kind when 'payment' then new.amount else 0 end, case new.kind when 'contractual' then new.amount else 0 end,
    case new.kind when 'correction' then 'correction' when 'resubmit' then 'submitted' end);
  if fee > 0 then
    perform clinic_reception.post(c.workspace_id, 'doctor_contractual', rq, 'تسوية أتعاب مرتبطة بتخفيض الإيراد', '2120', '5111', fee,
      jsonb_build_object('patient_id', i.patient_id, 'entity_id', c.entity_id, 'invoice_id', i.id, 'claim_id', c.id, 'request_id', rq, 'provider_id', o.provider_id));
  end if;
  return null;
end $$;
revoke all on function clinic_finance.desk_claim_action() from public, anon, authenticated;
create trigger zz_desk_claim_action after update of status on clinic_finance.insurance_actions for each row execute function clinic_finance.desk_claim_action();

create function clinic_finance.desk_claim_batch() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare st text := case new.status when 'submitted' then 'submitted' when 'returned' then 'correction' when 'cancelled' then 'ready' end;
begin
  if st is null or new.status = old.status then return null; end if;
  update clinic_reception.claims c set status = st from clinic_finance.entity_claim_batch_lines l join clinic_finance.insurance_claims k on k.id = l.claim_id
   where l.batch_id = new.id and k.desk_claim_id = c.id and c.status <> 'settled';
  return null;
end $$;
revoke all on function clinic_finance.desk_claim_batch() from public, anon, authenticated;
create trigger zz_desk_claim_batch after update of status on clinic_finance.entity_claim_batches for each row execute function clinic_finance.desk_claim_batch();

-- one path: the desk's own claim requests stop at a linked claim (new ones, and approving one that was waiting; refusing it still works)
create function clinic_reception.claim_request_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = new.subject_id) then
    raise exception 'المطالبة دي بقت في الحسابات — التحصيل والتسوية من «فواتير ومطالبات الجهات»' using hint = 'claim_in_finance';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.claim_request_guard() from public, anon, authenticated;
create trigger trg_claim_request_new before insert on clinic_reception.requests for each row
  when (new.kind in ('claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment') and new.status = 'pending') execute function clinic_reception.claim_request_guard();
create trigger trg_claim_request_approve before update of status on clinic_reception.requests for each row
  when (new.kind in ('claim_correction', 'claim_submit', 'claim_contractual', 'claim_loss', 'claim_payment') and old.status = 'pending' and new.status = 'approved')
  execute function clinic_reception.claim_request_guard();

-- in-place patches of the bodies as they are today: each anchor must be there the exact number of times, or nothing is applied
do $patch$
declare g record; d text; old text; k text[]; n int; snap text; track text; follow text;
begin
  select p.oid::regprocedure::text into strict snap from pg_proc p where p.pronamespace = 'clinic_finance'::regnamespace
     and position('from clinic_finance.insurance_claims c join clinic_finance.invoices i on i.id=c.invoice_id where (reviewer or c.created_by=me)' in p.prosrc) > 0;
  -- a desk claim belongs to the whole accounts team, not to whoever pressed «نفّذ»: the accountant sees it, follows it up and opens its paper
  select p.oid::regprocedure::text into strict track from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace, 'public'::regnamespace) and p.prokind = 'f'
     and position('where (reviewer or c.created_by=me) and clinic_finance.claim_due(c.id)>0' in p.prosrc) > 0;
  select p.oid::regprocedure::text into strict follow from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace, 'public'::regnamespace) and p.prokind = 'f'
     and position($a$from clinic_finance.insurance_claims where id=(p_payload->>'claim_id')::uuid and (created_by=me or clinic_finance.allowed('review'))$a$ in p.prosrc) > 0;
  for g in select * from (values
    ('clinic_finance.claim_due(uuid)', array[
      array['select c.amount-', $b$select case when c.status='cancelled' then 0 else c.amount-$b$],
      array[' from clinic_finance.insurance_claims c where c.id=p_id', ' end from clinic_finance.insurance_claims c where c.id=p_id']]),
    (snap, array[
      array['from clinic_finance.insurance_claims c join clinic_finance.invoices i on i.id=c.invoice_id where (reviewer or c.created_by=me)',
            'from clinic_finance.insurance_claims c left join clinic_finance.invoices i on i.id=c.invoice_id where (reviewer or c.created_by=me or c.desk_claim_id is not null)'],
      array[$a$'invoice_reference',i.reference$a$, $b$'invoice_reference',coalesce(i.reference,c.reference)$b$]]),
    (track, array[
      array['where (reviewer or c.created_by=me) and clinic_finance.claim_due(c.id)>0', 'where (reviewer or c.created_by=me or c.desk_claim_id is not null) and clinic_finance.claim_due(c.id)>0']]),
    (follow, array[
      array[$a$where id=(p_payload->>'claim_id')::uuid and (created_by=me or clinic_finance.allowed('review'))$a$, $b$where id=(p_payload->>'claim_id')::uuid and (created_by=me or clinic_finance.allowed('review') or desk_claim_id is not null)$b$]]),
    ('clinic_finance.branch_scope_claims(jsonb,uuid[])', array[
      array[$a$from clinic_finance.insurance_claims c join clinic_finance.invoices i on i.id = c.invoice_id$a$, $b$from clinic_finance.insurance_claims c left join clinic_finance.invoices i on i.id = c.invoice_id$b$],
      array['coalesce(i.branch_id, public.default_branch_id())', 'coalesce(i.branch_id, clinic_finance.desk_claim_branch(c.desk_claim_id), public.default_branch_id())']]),
    ('public.insurance_claims_workspace(uuid)', array[
      array['clinic_finance.branch_visible((select i.branch_id from clinic_finance.invoices i where i.id=c.invoice_id))',
            'clinic_finance.branch_visible(coalesce((select i.branch_id from clinic_finance.invoices i where i.id=c.invoice_id),clinic_finance.desk_claim_branch(c.desk_claim_id)))']]),
    ('public.entity_claim_batch_command(text,jsonb,uuid)', array[
      array[$a$   if doc is null then raise exception 'الفاتورة خارج الجهة$a$, $b$   if c.desk_claim_id is not null then doc:=clinic_finance.desk_claim_doc(c.desk_claim_id);
    if (doc->>'entity_id')::uuid is distinct from b.entity_id or (doc->>'service_date')::date not between b.period_from and b.period_to then doc:=null;end if;end if;
   if doc is null then raise exception 'الفاتورة خارج الجهة$b$],
      array['   if (select count(*) from clinic_finance.insurance_claims where invoice_id=c.invoice_id', '   if c.desk_claim_id is null and (select count(*) from clinic_finance.insurance_claims where invoice_id=c.invoice_id'],
      array['from clinic_finance.entity_claim_batch_lines l join clinic_finance.invoices i on i.id=l.invoice_id join', 'from clinic_finance.entity_claim_batch_lines l left join clinic_finance.invoices i on i.id=l.invoice_id join'],
      array['and (i.voided or ic.status=', 'and (coalesce(i.voided,false) or ic.status=']]),
    ('public.entity_claim_document(text,uuid)', array[
      array[$a$ elsif p_kind='batch' then$a$, $b$  if doc is null then select clinic_finance.desk_claim_doc(k.desk_claim_id)||jsonb_build_object('claim_id',k.id) into doc from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id=k.desk_claim_id where c.invoice_id=p_id and clinic_finance.allowed('view') and clinic_finance.branch_visible(clinic_finance.desk_claim_branch(c.id));end if;
 elsif p_kind='batch' then$b$]]),
    ('public.entity_billing_context(uuid)', array[
      array[$a$then raise exception 'الزيارة غير مرتبطة بجهة';end if;$a$, $b$then raise exception 'الزيارة غير مرتبطة بجهة';end if;
 if clinic_reception.visit_performed_at_desk(p_visit) then raise exception 'خدمات الزيارة دي اتنفذت واتحاسبت في الاستقبال — لو عليها حصة جهة هتلاقيها في «الفواتير»، ومفيش داعي لفاتورة تانية';end if;$b$]]),
    ('public.entity_service_bill(jsonb,uuid)', array[
      array[$a$ perform 1 from public.patient_visits where id=v_visit for update;$a$, $b$ perform 1 from public.patient_visits where id=v_visit for update;
 if clinic_reception.visit_performed_at_desk(v_visit) then raise exception 'خدمات الزيارة دي اتنفذت واتحاسبت في الاستقبال — لو عليها حصة جهة هتلاقيها في «الفواتير»، ومفيش داعي لفاتورة تانية';end if;$b$]]),
    ('clinic_reception.void_direct_ok(uuid,uuid)', array[
      array[$a$and not coalesce(c.snapshot ? 'after_service', false) end;$a$, $b$and not coalesce(c.snapshot ? 'after_service', false) and clinic_finance.desk_claim_free(c.id) end;$b$]]),
    -- «فاتورة تأمين» (older screen, same double revenue): the function lives on the server only, so it is patched where it exists
    ('public.insurance_bill_visit(uuid,uuid,text,text,text,uuid,uuid)', array[
      array['select * into v from public.patient_visits where id=p_visit for update;', $b$select * into v from public.patient_visits where id=p_visit for update;
 if clinic_reception.visit_performed_at_desk(p_visit) then raise exception 'خدمات الزيارة دي اتنفذت واتحاسبت في الاستقبال — لو عليها حصة جهة هتلاقيها في «الفواتير»، ومفيش داعي لفاتورة تانية';end if;$b$]])
    ) t(sig, edits) where to_regprocedure(sig) is not null loop
    d := pg_get_functiondef(g.sig::regprocedure); old := d;
    foreach k slice 1 in array g.edits loop
      n := (length(d) - length(replace(d, k[1], ''))) / length(k[1]);
      if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل 1): %', g.sig, n, left(k[1], 80); end if;
      d := replace(d, k[1], k[2]);
    end loop;
    execute d;
    insert into clinic_finance.desk_claims_saved_defs values (g.sig, old, pg_get_functiondef(g.sig::regprocedure));
  end loop;
end $patch$;

-- the entity's list: the finance invoices as they are + the desk claims, same row shape, same screen
alter function public.entity_claims_workspace(uuid, date, date, text) set schema clinic_finance;
alter function clinic_finance.entity_claims_workspace(uuid, date, date, text) rename to entity_claims_workspace_before_desk;
revoke all on function clinic_finance.entity_claims_workspace_before_desk(uuid, date, date, text) from public, anon, authenticated;
create function public.entity_claims_workspace(p_entity uuid default null, p_from date default current_date - 31, p_to date default current_date, p_term text default '') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- desk claims wrapper (20261224240000)
declare v jsonb := clinic_finance.entity_claims_workspace_before_desk(p_entity, p_from, p_to, p_term); vis uuid[]; x jsonb; b jsonb; n int; pat numeric; rem numeric;
begin
  if not coalesce((v->>'can_view')::boolean, false) then return v; end if;
  vis := clinic_finance.visible_branches();
  with d as (
    select k.id, k.status = 'cancelled' voided, clinic_finance.claim_due(k.id) due, clinic_finance.desk_claim_doc(c.id) doc,
           (select l.batch_id from clinic_finance.entity_claim_batch_lines l where l.claim_id = k.id and not l.released) batch
      from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id = k.desk_claim_id join clinic_reception.invoices i on i.id = c.invoice_id
      join clinic_reception.entities e on e.id = c.entity_id join clinic_reception.workspaces w on w.id = c.workspace_id
     where clinic_finance.in_branches(w.branch_id, vis) and (p_entity is null or e.contracting_entity_id = p_entity)
       and (i.created_at at time zone 'Africa/Cairo')::date between p_from and p_to),
  f as (select * from d where coalesce(p_term, '') = '' or concat(doc->>'patient_name', ' ', doc->>'reference', ' ', doc->>'medical_record_no') ilike '%' || p_term || '%')
  select count(*), coalesce(sum((doc->>'patient_total')::numeric) filter (where not voided), 0), coalesce(sum(due), 0),
         jsonb_agg(jsonb_build_object('invoice_id', doc->'invoice_id', 'reference', doc->'reference', 'service_date', doc->'service_date', 'snapshot', doc,
           'claim_id', case when not voided then id end, 'remaining', due, 'batch_id', batch, 'voided', voided))
    into n, pat, rem, x from f;
  if n > 0 then
    v := v || jsonb_build_object('totals', jsonb_build_object('count', (v->'totals'->>'count')::int + n, 'patient', (v->'totals'->>'patient')::numeric + pat,
        'remaining', (v->'totals'->>'remaining')::numeric + rem),
      'invoices', (select jsonb_agg(z.e order by z.e->>'service_date' desc, z.e->>'reference')
                     from (select e from jsonb_array_elements((v->'invoices') || x) e order by e->>'service_date' desc, e->>'reference' limit 5001) z));
  end if;
  -- a desk claim has no finance invoice: count it by its claim
  select jsonb_agg(e || jsonb_build_object('invoice_count', (select count(distinct coalesce(l.invoice_id, l.claim_id)) from clinic_finance.entity_claim_batch_lines l
           where l.batch_id = (e->>'id')::uuid)) order by o) into b from jsonb_array_elements(v->'batches') with ordinality t(e, o);
  return case when b is null then v else v || jsonb_build_object('batches', b) end;
end $$;
revoke all on function public.entity_claims_workspace(uuid, date, date, text) from public, anon, authenticated;
grant execute on function public.entity_claims_workspace(uuid, date, date, text) to authenticated;

-- the claims that are already there: linked once, and proven not to have moved a single account
do $$
declare e0 bigint; b0 numeric; n int; left_over int;
begin
  select count(*) into e0 from clinic_finance.entries; select coalesce(sum(debit - credit), 0) into b0 from clinic_finance.lines where account = '1121';
  n := clinic_finance.desk_claims_sync();
  if (select count(*) from clinic_finance.entries) <> e0 or (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1121') <> b0 then
    raise exception 'الربط غيّر القيود — مفيش حاجة اتطبقت'; end if;
  select count(*) into left_over from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id and w.mode = 'live'
   where c.status <> 'settled' and not exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = c.id);
  raise notice 'desk claims linked: %, open and not linked: %', n, left_over;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

insert into _r(step, ok, detail) select '1 only the named functions changed; the list is wrapped',
    (select count(*) from _before b left join pg_proc p on p.oid = b.oid where (p.oid is null or pg_temp.fh(p.oid) <> b.h) and coalesce(p.proname, '') <> 'entity_claims_workspace_before_desk')
      = (select count(*) from clinic_finance.desk_claims_saved_defs) and position('desk claims wrapper' in pg_get_functiondef('public.entity_claims_workspace(uuid,date,date,text)'::regprocedure)) > 0,
    (select string_agg(b.sig, ', ') from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h);
insert into _r(step, ok, detail) select '2 the claims already there: linked, 1121 before = after, no new entry', (select count(*) from clinic_finance.entries) = l.n
    and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1121') = l.b
    and not exists (select 1 from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id = k.desk_claim_id where clinic_finance.claim_due(k.id) <> c.amount - c.paid - c.contractual),
    (select 'linked ' || count(*) || ', failed ' || (select count(*) from clinic_finance.audit where action = 'desk_claim_link_failed') from clinic_finance.insurance_claims where desk_claim_id is not null)
    || ', open and not linked ' || (select count(*) from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id and w.mode = 'live' where c.status <> 'settled'
      and not exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id = c.id)) from _led l;

-- a performed, uncollected service exactly as «تنفيذ» leaves it: order, invoice, the two entries, and the entity's claim when p_payer > 0
-- >>> accountant >>>
do $$ begin
  if to_regclass('clinic_finance.desk_claims_saved_defs') is null then raise exception 'طبّق 20261224240000 (مطالبات الاستقبال في مستحقات الجهات) الأول'; end if;
  if to_regprocedure('clinic_finance.desk_claim_team(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- a claim that came from the desk, in a branch this person sees: it belongs to the accounts team, not to whoever pressed «نفّذ»
create function clinic_finance.desk_claim_team(p_claim uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.insurance_claims k where k.id = p_claim and k.desk_claim_id is not null
                    and clinic_finance.branch_visible(clinic_finance.desk_claim_branch(k.desk_claim_id))) $$;
revoke all on function clinic_finance.desk_claim_team(uuid) from public, anon, authenticated;
-- a batch made of such claims only; one invoice of another kind in it and it stays with its maker and the reviewers
create function clinic_finance.desk_batch_team(p_batch uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select bool_and(clinic_finance.desk_claim_team(l.claim_id)) from clinic_finance.entity_claim_batch_lines l where l.batch_id = p_batch), false) $$;
revoke all on function clinic_finance.desk_batch_team(uuid) from public, anon, authenticated;

do $patch$
declare g record; d text; n int;
begin
  for g in select * from (values
    ('public.entity_claim_collect(uuid,numeric,text,text,uuid,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review'))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$b$),
    ('public.entity_claim_batch_command(text,jsonb,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review'))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$b$),
    ('public.clinic_finance_insurance_action(jsonb,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review'))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$b$),
    ('clinic_finance.entity_claims_workspace_before_desk(uuid,date,date,text)', $a$where (clinic_finance.allowed('review') or b.created_by=me) and clinic_finance.in_branches((select i2.branch_id$a$, $b$where (clinic_finance.allowed('review') or b.created_by=me or clinic_finance.desk_batch_team(b.id)) and clinic_finance.in_branches((select i2.branch_id$b$),
    ('public.entity_claim_document(text,uuid)', $a$where b.id=p_id and (b.created_by=public.my_admin_id() or clinic_finance.allowed('review'))$a$, $b$where b.id=p_id and (b.created_by=public.my_admin_id() or clinic_finance.allowed('review') or clinic_finance.desk_batch_team(b.id))$b$)
    ) t(sig, a, b) loop
    if to_regprocedure(g.sig) is null then raise exception 'الدالة % مش موجودة — مفيش حاجة اتطبقت', g.sig; end if;
    d := pg_get_functiondef(g.sig::regprocedure);
    n := (length(d) - length(replace(d, g.a, ''))) / length(g.a);
    if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل 1) — مفيش حاجة اتطبقت', g.sig, n; end if;
    execute replace(d, g.a, g.b);
  end loop;
end $patch$;
-- <<< accountant <<<
create function pg_temp.done(p_ws uuid, p_pt uuid, p_prov uuid, p_svc uuid, p_by uuid, p_n int, p_payer numeric, out vi uuid, out ord uuid, out inv uuid) language plpgsql as $f$
declare ap uuid; ent uuid; cl uuid; d jsonb; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (p_ws, p_pt, p_prov, p_svc, now() - interval '30 days' + p_n * interval '30 minutes', now() - interval '30 days' + p_n * interval '30 minutes' + interval '10 minutes', 'completed', p_by) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (p_ws, ap, p_pt, 'open', p_by, now()) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (p_ws, vi, p_svc, p_prov, 300, jsonb_build_object('name', 'تجربة — يتلغي', 'price', 300), p_by) returning id into ord;
  update clinic_reception.orders set price = 300, discount = 0, doctor_fee = 60, status = 'completed' where id = ord;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (p_ws, p_pt, vi, ord, 'service', 300, 'تجربة — يتلغي') returning id into inv;
  d := jsonb_build_object('patient_id', p_pt, 'invoice_id', inv, 'order_id', ord, 'provider_id', p_prov);
  perform clinic_reception.post(p_ws, 'service', ord, 'تجربة — يتلغي', '1122', '4110', 300, d); perform clinic_reception.post(p_ws, 'doctor_fee', ord, 'تجربة — يتلغي', '5111', '2120', 60, d);
  if p_payer > 0 then
    insert into clinic_reception.entities(workspace_id, name, kind) values (p_ws, 'جهة تجربة ' || left(gen_random_uuid()::text, 8), 'insurer') returning id into ent;
    insert into clinic_reception.claims(workspace_id, invoice_id, entity_id, amount, authorization_ref, snapshot) values (p_ws, inv, ent, p_payer, 'DCL', '{"coverage": 80}') returning id into cl;
    perform clinic_reception.post(p_ws, 'payer_ar', cl, 'تجربة — يتلغي', '1123', '1122', p_payer, d); update clinic_reception.invoices set payer_amount = p_payer where id = inv;
  end if;
end $f$;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; who uuid[] := '{}'; reg uuid := gen_random_uuid(); u uuid; g uuid; i int; acct text;
  svc uuid; prov uuid; pt uuid; a record; b record; f0 uuid; f1 uuid; d0 uuid; old_visit uuid; ts timestamptz := clock_timestamp(); v jsonb; w jsonb; x jsonb; n int; m int; b0 numeric; b1 numeric;
  fee0 numeric; fee1 numeric; ad uuid; tok uuid := gen_random_uuid();
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  canc constant text := 'select public.clinic_reception_cancel_refund($4, $1, $2, $3)';
  list constant text := $q$select public.entity_claims_workspace(null, (now() at time zone 'Africa/Cairo')::date - 2, (now() at time zone 'Africa/Cairo')::date, $2->>'q') where $1 is null and $3 is null and $4 is null$q$;
  docu constant text := $q$select public.entity_claim_document($1, ($2->>'id')::uuid) where $3 is null and $4 is null$q$;
  snap constant text := $q$select public.clinic_finance_snapshot((now() at time zone 'Africa/Cairo')::date - 2, (now() at time zone 'Africa/Cairo')::date, 0) where $1 is null and $2 is not null and $3 is null and $4 is null$q$;
  bill constant text := 'select to_jsonb(public.entity_service_bill($2, $3)) where $1 is null and $4 is null';
  coll constant text := $q$select to_jsonb(public.entity_claim_collect(($2->>'id')::uuid, ($2->>'amount')::numeric, 'bank', 'DCL-1', null, $3)) where $1 is null and $4 is null$q$;
  btch constant text := 'select to_jsonb(public.entity_claim_batch_command($1, $2, $3)) where $4 is null';
  ra record; rb record; f2 uuid; f3 uuid; ce uuid; bt uuid; bm uuid; rv int; lst jsonb;
  adju constant text := 'select to_jsonb(public.entity_claim_adjust($1, $2, $3)) where $4 is null';
  bal constant text := $q$select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1121'$q$;
  fee constant text := $q$select coalesce(sum(l.debit - l.credit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.dimensions->>'invoice_id' = $1::text and l.account = '2120'$q$;
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  for i in 1..4 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dcl-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'dcl-' || left(u::text, 8) || '@invalid.test', 'تجربة مطالبات ' || i || ' (rollback)', (array['reception', 'financial_manager', 'super_admin', 'accountant'])[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i = 1 then array['view', 'book', 'collect'] else array['view', 'review'] end) on conflict do nothing;
    if i > 1 then insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id; end if;
  end loop;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (who[2], 'accounting', true, true, true, false), (who[4], 'accounting', true, true, false, false) on conflict do nothing;
  at := 'drawer';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'DCL dry-run (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (reg, 'DCL dry-run (rollback) ' || reg, 0, who[2], 'collection', acct, who[1], main, br);
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', reg), gen_random_uuid()); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  perform clinic_reception.sync_native_links(ws);
  at := 'fixture';
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active order by s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DCL-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', who[1]) returning id into pt;
  execute bal into b0;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = who[1]), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = who[1]), true);
  select * into a from pg_temp.done(ws, pt, prov, svc, who[1], 1, 240); select * into b from pg_temp.done(ws, pt, prov, svc, who[1], 2, 240);
  update clinic_reception.orders set net_revenue = 300 where id in (a.ord, b.ord);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  at := '3 link';
  select k.id, c.id into f0, d0 from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id = k.desk_claim_id where c.invoice_id = a.inv;
  select k.id into f1 from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id = k.desk_claim_id where c.invoice_id = b.inv;
  execute bal into b1;
  res := res || jsonb_build_array(jsonb_build_array('3 a claim at the desk is a finance claim by itself; 1121 carries it once', f0 is not null and f1 is not null and clinic_finance.claim_due(f0) = 240 and b1 - b0 = 480,
    (select string_agg(z.detail->>'error', ' / ') from clinic_finance.audit z where z.action = 'desk_claim_link_failed')));
  at := '4 list';
  v := pg_temp.rpc(who[2], list, null, jsonb_build_object('q', 'مريض تجربة — يتلغي'), null); w := pg_temp.rpc(who[2], docu, 'invoice', jsonb_build_object('id', a.inv), null); x := pg_temp.rpc(who[1], list, null, '{"q": ""}', null);
  select count(*) into n from jsonb_array_elements(v->'invoices') e where e->>'claim_id' in (f0::text, f1::text) and (e->>'remaining')::numeric = 240;
  res := res || jsonb_build_array(jsonb_build_array('4 the finance manager sees both in the entity''s dues and opens the document; the cashier is refused', n = 2 and w->>'claim_id' = f0::text and (w->>'entity_total')::numeric = 240 and x ? 'error',
    concat_ws(' / ', v->>'error', w->>'error', n)));
  v := pg_temp.rpc(who[4], list, null, jsonb_build_object('q', 'مريض تجربة — يتلغي'), null); w := pg_temp.rpc(who[4], docu, 'invoice', jsonb_build_object('id', a.inv), null);
  x := pg_temp.rpc(who[4], snap, null, '{}', null);
  select count(*) into n from jsonb_array_elements(v->'invoices') e where e->>'claim_id' in (f0::text, f1::text) and (e->>'remaining')::numeric = 240;
  select count(*) into m from jsonb_array_elements(x->'insurance_claims') e where e->>'id' in (f0::text, f1::text);
  res := res || jsonb_build_array(jsonb_build_array('4b an accountant, who did not press «نفّذ», sees the same two in the dues and in the accounts'' list, and opens the document', n = 2 and m = 2 and w->>'claim_id' = f0::text,
    concat_ws(' / ', v->>'error', w->>'error', x->>'error', n, m)));
  at := 'A accountant';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = who[1]), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = who[1]), true);
  select * into ra from pg_temp.done(ws, pt, prov, svc, who[1], 3, 240); select * into rb from pg_temp.done(ws, pt, prov, svc, who[1], 4, 240);
  insert into public.contracting_entities(name, entity_type, category) values ('جهة تجربة DCL ' || left(gen_random_uuid()::text, 8), 'other', 'insurance') returning id into ce;
  update clinic_reception.entities set contracting_entity_id = ce where id in (select z.entity_id from clinic_reception.claims z where z.invoice_id = ra.inv);
  update clinic_reception.claims set entity_id = (select z.entity_id from clinic_reception.claims z where z.invoice_id = ra.inv) where invoice_id = rb.inv;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select k.id into f2 from clinic_finance.insurance_claims k join clinic_reception.claims z on z.id = k.desk_claim_id where z.invoice_id = ra.inv;
  select k.id into f3 from clinic_finance.insurance_claims k join clinic_reception.claims z on z.id = k.desk_claim_id where z.invoice_id = rb.inv;
  select count(*) into n from clinic_finance.entries; execute bal into b0;
  v := pg_temp.rpc(who[4], coll, null, jsonb_build_object('id', f2, 'amount', 100), gen_random_uuid()); x := pg_temp.rpc(who[1], coll, null, jsonb_build_object('id', f2, 'amount', 10), gen_random_uuid());
  select count(*) into m from clinic_finance.entries; execute bal into b1;
  res := res || jsonb_build_array(jsonb_build_array('A1 the accountant collects 100 on a claim someone else performed: one entry, off 1121; the cashier is refused', not v ? 'error' and x ? 'error' and m = n + 1 and b0 - b1 = 100 and clinic_finance.claim_due(f2) = 140,
    concat_ws(' / ', v->>'error', x->>'error')));
  v := pg_temp.rpc(who[4], adju, 'request', jsonb_build_object('claim_id', f2, 'kind', 'contractual', 'amount', 40, 'reference', 'DCL-B', 'reason', 'خطاب استقطاع تجربة'), gen_random_uuid());
  select id into ad from clinic_finance.insurance_actions where claim_id = f2; m := clinic_finance.claim_due(f2);
  w := pg_temp.rpc(who[4], adju, 'review', jsonb_build_object('id', ad, 'approve', true, 'note', 'تجربة'), gen_random_uuid()); x := pg_temp.rpc(who[2], adju, 'review', jsonb_build_object('id', ad, 'approve', true, 'note', 'تجربة'), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('A2 the accountant asks for a settlement; nothing moves until the finance manager approves; the accountant cannot', not v ? 'error' and m = 140 and w ? 'error' and not x ? 'error' and clinic_finance.claim_due(f2) = 100,
    concat_ws(' / ', v->>'error', w->>'error', x->>'error')));
  v := pg_temp.rpc(who[4], btch, 'create', jsonb_build_object('entity_id', ce, 'reference', 'DCL-MINE', 'from', (now() at time zone 'Africa/Cairo')::date - 2, 'to', (now() at time zone 'Africa/Cairo')::date, 'claim_ids', jsonb_build_array(f2)), gen_random_uuid());
  select id, revision into bt, rv from clinic_finance.entity_claim_batches where reference = 'DCL-MINE' and entity_id = ce;
  w := pg_temp.rpc(who[4], btch, 'submit_review', jsonb_build_object('id', bt, 'revision', rv, 'note', 'للمراجعة'), gen_random_uuid()); x := pg_temp.rpc(who[4], btch, 'approve', jsonb_build_object('id', bt, 'revision', rv + 1, 'note', 'تجربة'), gen_random_uuid());
  lst := pg_temp.rpc(who[2], btch, 'approve', jsonb_build_object('id', bt, 'revision', rv + 1, 'note', 'تجربة'), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('A3 the accountant prepares a batch and sends it to review; approving it is refused to them and done by the finance manager', x ? 'error' and (select status from clinic_finance.entity_claim_batches where id = bt) = 'approved',
    concat_ws(' / ', v->>'error', w->>'error', x->>'error', lst->>'error')));
  v := pg_temp.rpc(who[2], btch, 'create', jsonb_build_object('entity_id', ce, 'reference', 'DCL-FM', 'from', (now() at time zone 'Africa/Cairo')::date - 2, 'to', (now() at time zone 'Africa/Cairo')::date, 'claim_ids', jsonb_build_array(f3)), gen_random_uuid());
  select id, revision into bm, rv from clinic_finance.entity_claim_batches where reference = 'DCL-FM' and entity_id = ce;
  lst := pg_temp.rpc(who[4], list, null, '{"q": ""}', null); w := pg_temp.rpc(who[4], docu, 'batch', jsonb_build_object('id', bm), null);
  x := pg_temp.rpc(who[4], btch, 'cancel', jsonb_build_object('id', bm, 'revision', rv, 'note', 'تجربة'), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('A4 a batch the finance manager made of desk claims: the accountant sees and opens it; cancelling it is refused', (lst->'batches') @> jsonb_build_array(jsonb_build_object('id', bm)) and w->>'reference' = 'DCL-FM' and x ? 'error',
    concat_ws(' / ', v->>'error', lst->>'error', w->>'error', x->>'error')));
  at := '5 billed once';
  select z.archive_visit_id into old_visit from clinic_reception.visits z join clinic_reception.orders o on o.visit_id = z.id and o.status = 'completed' where z.workspace_id = ws and z.archive_visit_id is not null limit 1;
  if old_visit is null then   -- nothing arrived on this copy yet: an invented visit file of an existing person
    insert into public.patient_visits(patient_id) select p.id from public.patients p limit 1 returning id into old_visit; update clinic_reception.visits set archive_visit_id = old_visit where id = a.vi;
  end if;
  v := pg_temp.rpc(who[2], bill, null, jsonb_build_object('visit_id', old_visit, 'service_id', gen_random_uuid(), 'reference', 'DCL-X', 'items', '[]'::jsonb, 'expected_quote', '{}'::jsonb), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('5 a visit performed at the desk cannot be billed again', coalesce(v->>'error', '') like '%اتنفذت واتحاسبت في الاستقبال%', coalesce(v->>'error', v::text)));
  at := '6 one path';
  v := pg_temp.rpc(who[3], desk, 'request', jsonb_build_object('kind', 'claim_contractual', 'subject_id', d0, 'amount', '10', 'reason', 'تجربة تتلغي', 'evidence', 'تجربة'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('6 the desk''s own claim request is refused', coalesce(v->>'error', '') like '%بقت في الحسابات%', coalesce(v->>'error', v::text)));
  at := '7 collect';
  select count(*) into n from clinic_finance.entries; execute bal into b0;
  v := pg_temp.rpc(who[2], coll, null, jsonb_build_object('id', f0, 'amount', 100), tok); w := pg_temp.rpc(who[2], coll, null, jsonb_build_object('id', f0, 'amount', 100), tok);
  select count(*) into m from clinic_finance.entries; execute bal into b1;
  res := res || jsonb_build_array(jsonb_build_array('7 collected once (pressed twice), off 1121, and the desk claim follows', m = n + 1 and b0 - b1 = 100 and (select paid from clinic_reception.claims where id = d0) = 100, concat_ws(' / ', v->>'error', w->>'error')));
  at := '8 cut';
  execute fee into fee0 using a.inv;
  v := pg_temp.rpc(who[2], adju, 'request', jsonb_build_object('claim_id', f0, 'kind', 'contractual', 'amount', 40, 'reference', 'DCL-A', 'reason', 'خطاب استقطاع تجربة'), gen_random_uuid());
  select id into ad from clinic_finance.insurance_actions where claim_id = f0 order by created_at desc limit 1;
  w := pg_temp.rpc(who[3], adju, 'review', jsonb_build_object('id', ad, 'approve', true, 'note', 'تجربة'), gen_random_uuid()); execute bal into b0; execute fee into fee1 using a.inv;
  res := res || jsonb_build_array(jsonb_build_array('8 a cut approved by a second person: off 1121 once, on the desk claim, and off the doctor''s fee', b1 - b0 = 40 and (select contractual from clinic_reception.claims where id = d0) = 40
    and clinic_finance.claim_due(f0) = 100 and fee1 - fee0 = 8, concat_ws(' / ', v->>'error', w->>'error', 'fee ' || (fee1 - fee0))));
  at := '9 void';
  v := pg_temp.rpc(who[1], canc, 'submit', jsonb_build_object('visit_id', b.vi, 'order_ids', jsonb_build_array(b.ord), 'settle', 'none', 'reason_code', 'other', 'reason_text', 'الجهة غلط'), gen_random_uuid(), ws); execute bal into b1;
  w := pg_temp.rpc(who[1], canc, 'submit', jsonb_build_object('visit_id', a.vi, 'order_ids', jsonb_build_array(a.ord), 'settle', 'none', 'reason_code', 'other', 'reason_text', 'الجهة غلط'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('9 voided at the desk: cancelled in finance too, 1121 back; the one finance collected on is refused', v->>'status' = 'done' and w ? 'error' and b0 - b1 = 240
    and (select status from clinic_finance.insurance_claims where id = f1) = 'cancelled' and clinic_finance.claim_due(f1) = 0, concat_ws(' / ', v->>'error', w->>'error')));
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  res := res || jsonb_build_array(jsonb_build_array('10 every entry balances', n = 0, 'took ' || round(extract(epoch from clock_timestamp() - ts)::numeric, 1) || ' s'));
  raise exception 'dcl_undo';   -- undo the whole try, so that the rollback file below meets the state the migration left
exception when others then
  perform set_config('role', home, true);
  if sqlerrm <> 'dcl_undo' then res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm)); end if;
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;

-- >>> accountant back >>>
do $$ begin
  if to_regprocedure('clinic_finance.desk_claim_team(uuid)') is null then raise exception 'الملف مش متطبق'; end if;
end $$;
do $patch$
declare g record; d text; n int;
begin
  for g in select * from (values
    ('public.entity_claim_collect(uuid,numeric,text,text,uuid,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review'))$b$),
    ('public.entity_claim_batch_command(text,jsonb,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review'))$b$),
    ('public.clinic_finance_insurance_action(jsonb,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review'))$b$),
    ('clinic_finance.entity_claims_workspace_before_desk(uuid,date,date,text)', $a$where (clinic_finance.allowed('review') or b.created_by=me or clinic_finance.desk_batch_team(b.id)) and clinic_finance.in_branches((select i2.branch_id$a$, $b$where (clinic_finance.allowed('review') or b.created_by=me) and clinic_finance.in_branches((select i2.branch_id$b$),
    ('public.entity_claim_document(text,uuid)', $a$where b.id=p_id and (b.created_by=public.my_admin_id() or clinic_finance.allowed('review') or clinic_finance.desk_batch_team(b.id))$a$, $b$where b.id=p_id and (b.created_by=public.my_admin_id() or clinic_finance.allowed('review'))$b$)
    ) t(sig, a, b) loop
    if to_regprocedure(g.sig) is null then raise exception 'الدالة % مش موجودة — مفيش حاجة اتطبقت', g.sig; end if;
    d := pg_get_functiondef(g.sig::regprocedure);
    n := (length(d) - length(replace(d, g.a, ''))) / length(g.a);
    if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل 1) — مفيش حاجة اتطبقت', g.sig, n; end if;
    execute replace(d, g.a, g.b);
  end loop;
end $patch$;
drop function clinic_finance.desk_batch_team(uuid);
drop function clinic_finance.desk_claim_team(uuid);
-- <<< accountant back <<<
-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_finance.desk_claims_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.insurance_claims k where k.desk_claim_id is not null and (
       exists (select 1 from clinic_finance.insurance_claim_receipts r where r.claim_id = k.id) or exists (select 1 from clinic_finance.insurance_actions a where a.claim_id = k.id)
       or exists (select 1 from clinic_finance.claim_followups f where f.claim_id = k.id) or exists (select 1 from clinic_finance.entity_claim_batch_lines l where l.claim_id = k.id))) then
    raise exception 'الرجوع ممنوع: الحسابات اشتغلت على مطالبات جاية من الاستقبال'; end if;
  if position('desk claims wrapper' in pg_get_functiondef('public.entity_claims_workspace(uuid,date,date,text)'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق قايمة مطالبات الجهات — ارجع عنه الأول'; end if;
  for z in select * from clinic_finance.desk_claims_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function public.entity_claims_workspace(uuid, date, date, text);
alter function clinic_finance.entity_claims_workspace_before_desk(uuid, date, date, text) rename to entity_claims_workspace;
alter function clinic_finance.entity_claims_workspace(uuid, date, date, text) set schema public;
revoke all on function public.entity_claims_workspace(uuid, date, date, text) from public, anon, authenticated;
grant execute on function public.entity_claims_workspace(uuid, date, date, text) to authenticated;
drop trigger zz_desk_claim_link on clinic_reception.claims;
drop trigger zz_desk_claim_void on clinic_reception.claims;
drop trigger zz_desk_claim_receipt on clinic_finance.insurance_claim_receipts;
drop trigger zz_desk_claim_action on clinic_finance.insurance_actions;
drop trigger zz_desk_claim_batch on clinic_finance.entity_claim_batches;
drop trigger trg_claim_request_new on clinic_reception.requests;
drop trigger trg_claim_request_approve on clinic_reception.requests;
drop function clinic_reception.claim_request_guard();
drop function clinic_finance.desk_claim_batch();
drop function clinic_finance.desk_claim_action();
drop function clinic_finance.desk_claim_receipt();
drop function clinic_finance.desk_claim_money(uuid, numeric, numeric, text);
drop function clinic_finance.desk_claim_free(uuid);
drop function clinic_finance.desk_claim_follow();
drop function clinic_finance.desk_claims_sync();
drop function clinic_finance.desk_claim_link(uuid);
drop function clinic_finance.desk_claim_doc(uuid);
drop function clinic_reception.visit_performed_at_desk(uuid);
drop function clinic_finance.desk_claim_branch(uuid);
update clinic_reception.claims set snapshot = snapshot - 'finance_claim_id' where snapshot ? 'finance_claim_id';
delete from clinic_finance.insurance_claims where desk_claim_id is not null;
alter table clinic_finance.entity_claim_batch_lines alter column invoice_id set not null;
alter table clinic_finance.insurance_claims drop constraint insurance_claims_one_source;
alter table clinic_finance.insurance_claims alter column invoice_id set not null;
drop index clinic_finance.insurance_claims_desk_claim;
alter table clinic_finance.insurance_claims drop column desk_claim_id;
drop table clinic_finance.desk_claims_saved_defs;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '11 the rollback file puts every function, column and trigger back; 1121 unchanged',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h)
  and not exists ((select * from _cols except select table_schema, table_name, column_name, is_nullable from information_schema.columns where table_schema in ('clinic_finance', 'clinic_reception'))
    union all (select table_schema, table_name, column_name, is_nullable from information_schema.columns where table_schema in ('clinic_finance', 'clinic_reception') except select * from _cols))
  and not exists ((select * from _trg except select tgrelid, tgname from pg_trigger) union all (select tgrelid, tgname from pg_trigger where not tgisinternal and tgname !~ '^ro_' except select * from _trg))
  and (select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = '1121') = (select b from _led), 'whole file ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s';
select step, ok, detail from _r order by n;
rollback;
