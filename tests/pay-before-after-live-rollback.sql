-- Live rollback test for 20261204090000_pay_before_after_service.sql («الدفع قبل أو بعد الخدمة»).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK — nothing is kept (no receipt, no visit,
-- no money). Acts as Mazen (reception, admin f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb) on the live workspace dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3.
-- Uses Mazen's open, not handed-over clinic_finance shift (synced to reception with sync_native_links); otherwise opens a
-- fresh one with clinic_booking_shift('open') (the reception screen's path) on a collection register assigned to him (created inside the txn if none is free); his
-- real shift is not touched; the unrelated shift-guard lock is stubbed in
-- the txn only if Mazen is locked. Two walk-ins (same doctor + service as a recent cash visit): P1 pays before, P2 (control) does not.
-- Rows: 0 fixture · 1 prepay → credit, in Mazen's shift · 2 «تنفيذ» uses the credit by itself (due 0, allocation 'credit', no new
-- receipt, shift cash unchanged) · 3 doctor fee = control's fee · 4 second service (no credit left) → owed · 5 «إنهاء الزيارة» with
-- the rest owed · 6 «الباقي يتأجل» (date + customer-service follower) → list · 7 contact · 8 later «حصّل» → Mazen's shift, list
-- «اتدفعت» · 9 rollback body · masa-auto-service-check rows (unrelated standing check, reads only). Output: one table (step, expected, actual, ok). Prints flags and counts only.
do $$ begin
  if to_regclass('clinic_reception.owed_follow_ups') is not null then
    raise exception '20261204090000 already applied — this dry-run is for before the apply'; end if;
end $$;

begin;
create temp table pb_live(n serial, step text, expected text, actual text, ok boolean);
create temp table pb_fx(sub uuid, me uuid, w uuid, sh uuid, prov uuid, svc uuid, src text, p1 uuid, p2 uuid, ap1 uuid, v1 uuid, ap2 uuid, v2 uuid, o1 uuid, o2 uuid, ref text);

-- >>> MIGRATION BODY: supabase/migrations/20261204090000_pay_before_after_service.sql (between its begin; / commit;) >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.invoices') is null or to_regclass('clinic_reception.allocations') is null
     or to_regprocedure('clinic_reception.due(uuid)') is null
     or to_regprocedure('clinic_reception.balance(uuid,text,text,text)') is null
     or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_reception.follow_up_can_change(uuid)') is null then
    raise exception 'طبّق ملفات الاستقبال والمتابعات (20261121120000) الأول'; end if;
  if to_regclass('clinic_reception.owed_follow_ups') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.credit_free(p_workspace uuid, p_patient uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(-clinic_reception.balance(p_workspace, '2150', 'patient_id', p_patient::text)
    - coalesce((select sum(r.amount) from clinic_reception.requests r join clinic_reception.payments p on p.id = r.subject_id
                 where r.workspace_id = p_workspace and r.kind = 'refund' and r.status = 'pending' and p.patient_id = p_patient), 0), 2))
$$;
revoke all on function clinic_reception.credit_free(uuid, uuid) from public, anon, authenticated;

create function clinic_reception.auto_credit_apply() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare i clinic_reception.invoices%rowtype; amt numeric; v uuid; me uuid := public.my_admin_id();
begin
  begin
    select * into i from clinic_reception.invoices where id = new.id for update;
    if not found or i.kind <> 'service' or i.order_id is null then return null; end if;
    amt := round(least(clinic_reception.due(i.id), clinic_reception.credit_free(i.workspace_id, i.patient_id)), 2);
    if amt is null or amt <= 0 then return null; end if;
    insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount) values (i.workspace_id, i.id, 'credit', amt) returning id into v;
    perform clinic_reception.post(i.workspace_id, 'credit_apply', v, 'استخدام رصيد المريض تلقائيًا عند التنفيذ', '2150', '1122', amt,
                                  jsonb_build_object('patient_id', i.patient_id, 'invoice_id', i.id));
    if me is not null then
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (i.workspace_id, me, 'credit_auto_apply', i.id, jsonb_build_object('amount', amt, 'allocation_id', v, 'order_id', i.order_id));
    end if;
  exception when others then
    raise warning 'auto credit skipped for invoice %: %', new.id, sqlerrm;   -- never block an execution
  end;
  return null;
end $$;
revoke all on function clinic_reception.auto_credit_apply() from public, anon, authenticated;

create constraint trigger invoices_auto_credit after insert on clinic_reception.invoices
  deferrable initially deferred for each row execute function clinic_reception.auto_credit_apply();

create table clinic_reception.owed_follow_ups(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  patient_id uuid not null references clinic_reception.patients(id),
  visit_id uuid not null references clinic_reception.visits(id),
  amount numeric(14,2) not null check (amount > 0),
  due_on date not null,
  follower_id uuid not null references public.admins(id),
  note text check (note is null or length(note) <= 300),
  status text not null default 'open' check (status in ('open', 'closed')),
  contacts int not null default 0,
  last_contact_at timestamptz,
  last_outcome text,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index owed_follow_ups_visit_open on clinic_reception.owed_follow_ups(visit_id) where status = 'open';
create index owed_follow_ups_ws_idx on clinic_reception.owed_follow_ups(workspace_id, status, due_on);
create table clinic_reception.owed_follow_up_events(
  id bigserial primary key,
  follow_up_id uuid not null references clinic_reception.owed_follow_ups(id) on delete cascade,
  kind text not null check (kind in ('deferred', 'redeferred', 'contact')),
  outcome text check (outcome is null or outcome in ('answered', 'no_answer', 'promised')),
  promised_on date,
  note text,
  actor_id uuid references public.admins(id),
  at timestamptz not null default now()
);
alter table clinic_reception.owed_follow_ups enable row level security;
alter table clinic_reception.owed_follow_up_events enable row level security;
revoke all on clinic_reception.owed_follow_ups, clinic_reception.owed_follow_up_events from public, anon, authenticated;

create function clinic_reception.visit_owed(p_visit uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(greatest(clinic_reception.due(i.id), 0)), 0) from clinic_reception.invoices i where i.visit_id = p_visit
$$;
revoke all on function clinic_reception.visit_owed(uuid) from public, anon, authenticated;

create function clinic_reception.owed_follower_ok(p_admin uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.id = p_admin and a.active
                  and (a.role = 'customer_service' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'customer_service')))
$$;
revoke all on function clinic_reception.owed_follower_ok(uuid) from public, anon, authenticated;

create function public.clinic_reception_owed(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; today date := (now() at time zone 'Africa/Cairo')::date; vis clinic_reception.visits%rowtype;
  f clinic_reception.owed_follow_ups%rowtype; owed numeric; d date; fol uuid; sc text := coalesce(nullif(p_payload->>'scope', ''), 'open');
  oc text; v_id uuid;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_action in ('followers', 'visit_due', 'list') then
    me := clinic_reception.access(p_workspace, 'view');
  elsif p_action in ('defer', 'contact') then
    me := clinic_reception.follow_up_can_change(p_workspace);
  else
    raise exception 'إجراء غير معروف';
  end if;

  if p_action = 'followers' then
    return jsonb_build_object('rows', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', coalesce(nullif(a.name, ''), a.email)) order by a.name)
      from public.admins a where clinic_reception.owed_follower_ok(a.id)), '[]'::jsonb));
  end if;

  if p_action in ('visit_due', 'defer') then
    if nullif(p_payload->>'visit_id', '') is not null then
      select * into vis from clinic_reception.visits where id = (p_payload->>'visit_id')::uuid and workspace_id = p_workspace;
    else
      select * into vis from clinic_reception.visits where appointment_id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace;
    end if;
    if vis.id is null then
      if p_action = 'visit_due' then return jsonb_build_object('visit_id', null, 'due', 0); end if;
      raise exception 'الزيارة غير موجودة';
    end if;
    owed := clinic_reception.visit_owed(vis.id);
    if p_action = 'visit_due' then
      return jsonb_build_object('visit_id', vis.id, 'patient_id', vis.patient_id, 'visit_status', vis.status, 'due', owed,
        'patient_name', (select name from clinic_reception.patients where id = vis.patient_id),
        'invoice_ids', coalesce((select jsonb_agg(i.id order by i.created_at, i.id) from clinic_reception.invoices i
                                  where i.visit_id = vis.id and clinic_reception.due(i.id) > 0 and i.package_id is null), '[]'::jsonb),
        'follow_up', (select jsonb_build_object('id', o.id, 'due_on', o.due_on, 'follower_id', o.follower_id) from clinic_reception.owed_follow_ups o
                       where o.visit_id = vis.id and o.status = 'open'));
    end if;
    -- defer
    if owed <= 0 then raise exception 'مفيش مبلغ باقي على الزيارة دي'; end if;
    begin d := nullif(p_payload->>'due_on', '')::date; exception when others then d := null; end;
    if d is null or d < today then raise exception 'اختار هيدفع إمتى (النهارده أو بعد كده)'; end if;
    if d > today + 365 then raise exception 'ميعاد الدفع بعيد جدًا (أقصى سنة)'; end if;
    begin fol := nullif(p_payload->>'follower_id', '')::uuid; exception when others then fol := null; end;
    if fol is null or not clinic_reception.owed_follower_ok(fol) then raise exception 'اختار مين من خدمة العملاء يتابع'; end if;
    select * into f from clinic_reception.owed_follow_ups where visit_id = vis.id and status = 'open' for update;
    if found then
      update clinic_reception.owed_follow_ups set amount = owed, due_on = d, follower_id = fol,
             note = coalesce(left(nullif(btrim(p_payload->>'note'), ''), 300), note), updated_at = now() where id = f.id;
      insert into clinic_reception.owed_follow_up_events(follow_up_id, kind, promised_on, note, actor_id)
        values (f.id, 'redeferred', d, left(nullif(btrim(p_payload->>'note'), ''), 300), me);
      return jsonb_build_object('id', f.id, 'due_on', d, 'amount', owed);
    end if;
    insert into clinic_reception.owed_follow_ups(workspace_id, patient_id, visit_id, amount, due_on, follower_id, note, created_by)
      values (p_workspace, vis.patient_id, vis.id, owed, d, fol, left(nullif(btrim(p_payload->>'note'), ''), 300), me) returning id into v_id;
    insert into clinic_reception.owed_follow_up_events(follow_up_id, kind, promised_on, note, actor_id)
      values (v_id, 'deferred', d, left(nullif(btrim(p_payload->>'note'), ''), 300), me);
    return jsonb_build_object('id', v_id, 'due_on', d, 'amount', owed);
  end if;

  if p_action = 'list' then
    return (with x as (
      select o.*, clinic_reception.visit_owed(o.visit_id) remaining from clinic_reception.owed_follow_ups o
       where o.workspace_id = p_workspace and o.status = 'open')
    select jsonb_build_object('today', today, 'me', me,
      'rows', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'patient_id', x.patient_id, 'patient_name', p.name, 'file_no', p.file_no,
          'phone', p.phone, 'visit_id', x.visit_id, 'visit_no', vi.visit_no, 'appointment_id', vi.appointment_id, 'amount', x.amount,
          'remaining', x.remaining, 'due_on', x.due_on, 'days', x.due_on - today, 'age_days', today - (x.created_at at time zone 'Africa/Cairo')::date,
          'follower_id', x.follower_id, 'follower_name', coalesce(nullif(a.name, ''), a.email), 'note', x.note, 'contacts', x.contacts,
          'last_contact_at', x.last_contact_at, 'last_outcome', x.last_outcome,
          'invoice_ids', coalesce((select jsonb_agg(i.id order by i.created_at, i.id) from clinic_reception.invoices i
                                    where i.visit_id = x.visit_id and clinic_reception.due(i.id) > 0 and i.package_id is null), '[]'::jsonb))
          order by x.due_on, p.name)
        from x join clinic_reception.patients p on p.id = x.patient_id join clinic_reception.visits vi on vi.id = x.visit_id
        left join public.admins a on a.id = x.follower_id
        where case sc when 'paid' then x.remaining <= 0 and x.updated_at > now() - interval '60 days'
                      when 'today' then x.remaining > 0 and x.due_on = today
                      when 'late' then x.remaining > 0 and x.due_on < today
                      when 'mine' then x.remaining > 0 and x.follower_id = me
                      else x.remaining > 0 end), '[]'::jsonb),
      'counts', (select jsonb_build_object('open', count(*) filter (where remaining > 0), 'today', count(*) filter (where remaining > 0 and due_on = today),
                   'late', count(*) filter (where remaining > 0 and due_on < today), 'mine', count(*) filter (where remaining > 0 and follower_id = me),
                   'total', coalesce(sum(remaining) filter (where remaining > 0), 0)) from x)));
  end if;

  -- contact
  select * into f from clinic_reception.owed_follow_ups where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace for update;
  if not found then raise exception 'المتابعة غير موجودة'; end if;
  oc := nullif(p_payload->>'outcome', '');
  if oc is null or oc not in ('answered', 'no_answer', 'promised') then raise exception 'اختار نتيجة التواصل'; end if;
  d := null;
  if oc = 'promised' then
    begin d := nullif(p_payload->>'promised_on', '')::date; exception when others then d := null; end;
    if d is null or d < today or d > today + 365 then raise exception 'اختار هيدفع يوم كام'; end if;
  end if;
  update clinic_reception.owed_follow_ups set contacts = contacts + 1, last_contact_at = now(), last_outcome = oc,
         due_on = coalesce(d, due_on), updated_at = now() where id = f.id;
  insert into clinic_reception.owed_follow_up_events(follow_up_id, kind, outcome, promised_on, note, actor_id)
    values (f.id, 'contact', oc, d, left(nullif(btrim(p_payload->>'note'), ''), 300), me);
  return jsonb_build_object('id', f.id, 'ok', true, 'due_on', coalesce(d, f.due_on));
end $$;
revoke all on function public.clinic_reception_owed(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_owed(uuid, text, jsonb) to authenticated;
-- <<< END MIGRATION BODY <<<

-- >>> BEGIN masa-auto-service-check (same text in tests/masa-auto-service-live-check.sql; CI: tests/masa-auto-service-guard.cjs) <<<
-- Re-runs the auto picker on the REAL Masa bookings of the last 7 days and compares the department of the picked service with
-- the doctor's own departments (home / provider_departments / scope row). Expected: 0 outside. Reads only.
create function pg_temp.masa_chk_member(p_provider uuid, p_department text, p_code text) returns boolean language sql stable as $f$
  select exists (select 1 from clinic_reception.providers p where p.id = p_provider and p.department = p_department)
      or exists (select 1 from clinic_reception.provider_departments d where d.provider_id = p_provider and d.department = p_department)
      or exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = p_provider and sc.service_code = p_code)
$f$;
create temp table masa_chk as
  with pairs as (select e.provider_id, e.needed_service, count(*) n from clinic_reception.external_bookings e
                  where e.source = 'masa' and e.created_at >= now() - interval '7 days' and e.provider_id is not null group by 1, 2)
  select x.provider_id, x.needed_service, x.n, s.department svc_dept, s.code, s.name svc_name, s.is_home, s.placeholder
    from (select pr.provider_id, pr.needed_service, pr.n, clinic_reception.auto_time_service(p.workspace_id, pr.provider_id, pr.needed_service) svc
            from pairs pr join clinic_reception.providers p on p.id = pr.provider_id) x
    left join clinic_reception.services s on s.id = x.svc;
create temp table masa_chk_result(n serial, step text, expected text, actual text, ok boolean);
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: Masa bookings of the last 7 days re-picked (once per doctor + Masa text)', '> 0 (info)',
       coalesce(sum(n), 0) || ' bookings / ' || count(*) || ' pairs (' || coalesce(sum(n) filter (where code is null), 0) || ' → wait for staff)', true from masa_chk;
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: picked service outside the doctor''s departments', '0', coalesce(sum(n), 0)::text, coalesce(sum(n), 0) = 0
  from masa_chk where code is not null and not pg_temp.masa_chk_member(provider_id, svc_dept, code);
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: picked a home / placeholder / non-consult service for a consult text', '0', coalesce(sum(n), 0)::text, coalesce(sum(n), 0) = 0
  from masa_chk c
 where c.code is not null and clinic_reception.consult_kind(c.needed_service) is not null
   and (c.is_home or coalesce(c.placeholder, false) or not clinic_reception.consult_pickable(c.svc_name));
-- >>> END masa-auto-service-check <<<
insert into pb_live(step, expected, actual, ok) select 'masa — ' || step, expected, actual, ok from masa_chk_result order by n;


do $$ declare sub uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; sh uuid; g jsonb;
  prov uuid; svc uuid; src text; p1 uuid; p2 uuid; freg uuid; fsh uuid; srcacc text; parentreg uuid; newacc text; ref text := 'PB-ROLLBACK-' || to_char(clock_timestamp(), 'HH24MISSMS'); err text := 'ok';
begin
  select id into me from public.admins where user_id = sub or id = sub order by (id = sub) desc limit 1;
  if me is null or not exists (select 1 from clinic_reception.workspaces where id = w and mode = 'live') then raise exception 'Mazen / live workspace missing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select coalesce(user_id, id) from public.admins where id = me), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select coalesce(user_id, id) from public.admins where id = me)::text, true);
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    begin g := clinic_reception.shift_guard_state();
      if coalesce((g->>'locked')::boolean, false) then
        execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
        insert into pb_live(step, expected, actual, ok) values ('shift guard (unrelated)', 'stubbed in this txn', 'Mazen was locked', true);
      end if;
    exception when others then null; end;
  end if;
  -- a recent cash, non-nursing executed service with a price (doctor + service + source of a real visit)
  select o.provider_id, o.service_id, a.source into prov, svc, src from clinic_reception.orders o
    join clinic_reception.services s on s.id = o.service_id join clinic_reception.visits vi on vi.id = o.visit_id join clinic_reception.appointments a on a.id = vi.appointment_id
   where o.workspace_id = w and o.status = 'completed' and o.price > 0 and not coalesce(s.nursing, false) and s.active and o.entitlement_id is null
     and o.agreement_id is not null and coalesce(a.payer_kind, 'cash') = 'cash' and a.source is not null and a.source not in ('unknown', 'doctor_referral', 'own_patient', 'referral')
     and o.completed_at > now() - interval '30 days'
   order by o.completed_at desc limit 1;
  select x.id into p1 from clinic_reception.patients x where x.workspace_id = w and x.patient_id is not null
     and -clinic_reception.balance(w, '2150', 'patient_id', x.id::text) = 0
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  select x.id into p2 from clinic_reception.patients x where x.workspace_id = w and x.patient_id is not null and x.id <> p1
     and -clinic_reception.balance(w, '2150', 'patient_id', x.id::text) = 0
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  -- Mazen's shift that the SERVER accepts for a new collection: his clinic_finance shift that is open and not handed over
  -- (ended_at is null — the same column the «انتهت الوردية وهي بانتظار التسليم» guard reads) on a collection (not pay-only) register.
  select fs.id into fsh from clinic_finance.shifts fs join clinic_finance.registers r on r.id = fs.register_id
   where fs.cashier_id = me and fs.status = 'open' and fs.ended_at is null and coalesce(r.operation_mode, 'both') <> 'pay'
   order by fs.opened_at desc limit 1;
  if fsh is null then
    -- none: open one the way the reception screen does (clinic_booking_shift 'open') on a collection register assigned to him; if
    -- none is free, a collection register (cloned asset account) is created FOR THIS TRANSACTION ONLY (pattern of
    -- tests/quick-actions-super-admin-live-rollback.sql step 7). His real shifts are not touched.
    begin
      select r.id into freg from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to = me
         and not exists (select 1 from clinic_finance.shifts x where x.register_id = r.id and x.status = 'open' and x.ended_at is null) limit 1;
      if freg is null then
        select r3.account_code, r3.parent_register_id into srcacc, parentreg from clinic_finance.registers r3
         where r3.treasury_kind = 'collection' and r3.account_code is not null order by r3.created_at desc limit 1;
        if srcacc is null then raise exception 'no collection register on live to copy an account from'; end if;
        newacc := srcacc || '9';
        while exists (select 1 from clinic_finance.accounts where code = newacc) loop newacc := newacc || '9'; end loop;
        insert into clinic_finance.accounts select (jsonb_populate_record(null::clinic_finance.accounts, to_jsonb(a) || jsonb_build_object('code', newacc, 'name', 'PB dry-run drawer'))).*
          from clinic_finance.accounts a where a.code = srcacc;
        insert into clinic_finance.account_config select (jsonb_populate_record(null::clinic_finance.account_config, to_jsonb(c) || jsonb_build_object('code', newacc, 'is_system', false))).*
          from clinic_finance.account_config c where c.code = srcacc;
        if to_regclass('clinic_finance.cash_accounts') is not null then
          execute 'insert into clinic_finance.cash_accounts select (jsonb_populate_record(null::clinic_finance.cash_accounts, to_jsonb(x) || jsonb_build_object(''code'', $1))).* from clinic_finance.cash_accounts x where x.code = $2'
            using newacc, srcacc;
        end if;
        insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, assigned_to, account_code, parent_register_id)
          values (ref, 0, me, 'collection', me, newacc, parentreg) returning id into freg;
      end if;
      execute 'set local role authenticated';
      fsh := public.clinic_booking_shift('open', jsonb_build_object('register_id', freg), gen_random_uuid());
      execute 'reset role';
    exception when others then execute 'reset role'; err := 'shift: ' || sqlerrm; end;
  end if;
  if fsh is not null then
    perform clinic_reception.sync_native_links(w);   -- reception mirror of registers / shifts (reception shift id = finance shift id)
    select id into sh from clinic_reception.shifts where workspace_id = w and finance_shift_id = fsh and status = 'open';
    if sh is null and err = 'ok' then err := 'shift: reception mirror of finance shift not found'; end if;
  end if;
  insert into pb_fx(sub, me, w, sh, prov, svc, src, p1, p2, ref) values (sub, me, w, sh, prov, svc, src, p1, p2, ref);
  insert into pb_live(step, expected, actual, ok) values ('0 fixture', 'Mazen + live ws + doctor/service + 2 patients with no credit + open shift',
    err || ' · service ' || (svc is not null) || ' · patients ' || (p1 is not null and p2 is not null) || ' · shift ' || (sh is not null),
    err = 'ok' and svc is not null and p1 is not null and p2 is not null and sh is not null);
end $$;

-- walk-in + arrive for both patients (as Mazen)
do $$ declare f pb_fx; r jsonb; err text := 'ok';
begin select * into f from pb_fx; if f.sh is null or f.svc is null then return; end if;
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_command(f.w, 'walk_in', jsonb_build_object('patient_id', f.p1, 'provider_id', f.prov, 'service_id', f.svc, 'same_day_ok', true,
           'source', f.src, 'source_evidence', 'patient', 'payer_kind', 'cash'), gen_random_uuid()); f.ap1 := (r->>'id')::uuid;
    r := public.clinic_reception_command(f.w, 'arrive', jsonb_build_object('id', f.ap1, 'encounter_type', 'session'), gen_random_uuid()); f.v1 := (r->>'id')::uuid;
    r := public.clinic_reception_command(f.w, 'walk_in', jsonb_build_object('patient_id', f.p2, 'provider_id', f.prov, 'service_id', f.svc, 'same_day_ok', true,
           'source', f.src, 'source_evidence', 'patient', 'payer_kind', 'cash'), gen_random_uuid()); f.ap2 := (r->>'id')::uuid;
    r := public.clinic_reception_command(f.w, 'arrive', jsonb_build_object('id', f.ap2, 'encounter_type', 'session'), gen_random_uuid()); f.v2 := (r->>'id')::uuid;
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  select id into f.o1 from clinic_reception.orders where visit_id = f.v1 and status = 'ordered' order by created_at limit 1;
  select id into f.o2 from clinic_reception.orders where visit_id = f.v2 and status = 'ordered' order by created_at limit 1;
  update pb_fx set ap1 = f.ap1, v1 = f.v1, ap2 = f.ap2, v2 = f.v2, o1 = f.o1, o2 = f.o2;
  insert into pb_live(step, expected, actual, ok) values ('0b walk-in + arrive ×2', 'two open visits, one ordered service each', err || ' · orders ' || (f.o1 is not null and f.o2 is not null), err = 'ok' and f.o1 is not null and f.o2 is not null);
end $$;

-- 1) «دفع مقدّم»: collect for the patient with no invoice → credit, in Mazen's shift
do $$ declare f pb_fx; r jsonb; err text := 'ok'; net numeric; cr0 numeric; cr1 numeric; pay clinic_reception.payments%rowtype;
begin select * into f from pb_fx; if f.o1 is null then return; end if;
  select round(price * quantity * (1 - discount / 100), 2) into net from clinic_reception.orders where id = f.o1;
  cr0 := clinic_reception.credit_free(f.w, f.p1);
  execute 'set local role authenticated';
  begin r := public.clinic_reception_command(f.w, 'collect', jsonb_build_object('patient_id', f.p1, 'amount', net, 'method', 'cash', 'reference', f.ref || '-PRE', 'shift_id', f.sh), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  select * into pay from clinic_reception.payments where workspace_id = f.w and patient_id = f.p1 and reference = f.ref || '-PRE';
  cr1 := clinic_reception.credit_free(f.w, f.p1);
  insert into pb_live(step, expected, actual, ok) values ('1 «دفع مقدّم» = service price, cash', 'ok · whole amount = credit · in Mazen''s shift',
    err || ' · credit +' || (cr1 - cr0 = net) || ' · shift ' || coalesce((pay.shift_id = f.sh)::text, '?'), err = 'ok' and cr1 - cr0 = net and pay.shift_id = f.sh);
end $$;

-- 2) «تنفيذ» → the credit is used by itself at the end of the transaction
do $$ declare f pb_fx; err text := 'ok'; inv uuid; pays0 int; pays1 int; cash0 numeric; cash1 numeric; al record;
begin select * into f from pb_fx; if f.o1 is null then return; end if;
  select count(*) into pays0 from clinic_reception.payments where workspace_id = f.w and patient_id = f.p1;
  cash0 := clinic_reception.balance(f.w, '1111', 'shift_id', f.sh::text);
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(f.w, 'execute', jsonb_build_object('id', f.o1, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  execute 'set constraints all immediate'; execute 'set constraints all deferred';   -- = the end of the «تنفيذ» transaction
  select id into inv from clinic_reception.invoices where order_id = f.o1;
  select source, amount, payment_id into al from clinic_reception.allocations where invoice_id = inv and source = 'credit';
  select count(*) into pays1 from clinic_reception.payments where workspace_id = f.w and patient_id = f.p1;
  cash1 := clinic_reception.balance(f.w, '1111', 'shift_id', f.sh::text);
  insert into pb_live(step, expected, actual, ok) values ('2 Mazen «تنفيذ»', 'due 0 · allocation credit · no new receipt · shift cash unchanged · audit',
    err || ' · due ' || coalesce(clinic_reception.due(inv)::text, '?') || ' · credit alloc ' || (al.source is not null) || ' · receipts +' || (pays1 - pays0)
      || ' · cash Δ ' || (cash1 - cash0) || ' · audit ' || exists (select 1 from clinic_reception.audit where action = 'credit_auto_apply' and entity_id = inv),
    err = 'ok' and clinic_reception.due(inv) = 0 and al.source = 'credit' and al.payment_id is null and pays1 = pays0 and cash1 = cash0
      and exists (select 1 from clinic_reception.audit where action = 'credit_auto_apply' and entity_id = inv));
end $$;

-- 3) doctor fee as before: same as the control patient who paid nothing before
do $$ declare f pb_fx; err text := 'ok'; a record; b record;
begin select * into f from pb_fx; if f.o2 is null then return; end if;
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(f.w, 'execute', jsonb_build_object('id', f.o2, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  execute 'set constraints all immediate'; execute 'set constraints all deferred';
  select doctor_fee, net_revenue into a from clinic_reception.orders where id = f.o1;
  select doctor_fee, net_revenue into b from clinic_reception.orders where id = f.o2;
  insert into pb_live(step, expected, actual, ok) values ('3 doctor fee (prepaid vs control)', 'same fee and net revenue · control still owes',
    err || ' · fee ' || (a.doctor_fee = b.doctor_fee) || ' · net ' || (a.net_revenue = b.net_revenue) || ' · control due ' || (clinic_reception.visit_owed(f.v2) > 0),
    err = 'ok' and a.doctor_fee = b.doctor_fee and a.net_revenue = b.net_revenue and clinic_reception.visit_owed(f.v2) > 0);
end $$;

-- 4–5) a second service with no credit left, then «إنهاء الزيارة» with the rest owed
do $$ declare f pb_fx; err text := 'ok'; o3 uuid; st text;
begin select * into f from pb_fx; if f.v1 is null then return; end if;
  execute 'set local role authenticated';
  begin
    perform public.clinic_reception_command(f.w, 'order_add', jsonb_build_object('visit_id', f.v1, 'service_id', f.svc, 'provider_id', f.prov, 'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  execute 'reset role';   -- read the new order as postgres (authenticated has no direct read on clinic_reception)
  select id into o3 from clinic_reception.orders where visit_id = f.v1 and status = 'ordered' order by created_at desc limit 1;
  if err = 'ok' then
    execute 'set local role authenticated';
    begin perform public.clinic_reception_command(f.w, 'execute', jsonb_build_object('id', o3, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid());
    exception when others then err := sqlerrm; end;
    execute 'reset role';
  end if;
  execute 'set constraints all immediate'; execute 'set constraints all deferred';
  insert into pb_live(step, expected, actual, ok) values ('4 second service, no credit left', 'executed · owed > 0', err || ' · owed ' || (clinic_reception.visit_owed(f.v1) > 0), err = 'ok' and clinic_reception.visit_owed(f.v1) > 0);
  err := 'ok';
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(f.w, 'visit_close', jsonb_build_object('id', f.v1, 'reason', '', 'missing_ack', true), gen_random_uuid());
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  select status into st from clinic_reception.visits where id = f.v1;
  insert into pb_live(step, expected, actual, ok) values ('5 Mazen «إنهاء الزيارة» with money owed', 'ok · completed · still owed', err || ' · ' || coalesce(st, '?') || ' · owed ' || (clinic_reception.visit_owed(f.v1) > 0),
    err = 'ok' and st = 'completed' and clinic_reception.visit_owed(f.v1) > 0);
end $$;

-- 6–7) «الباقي يتأجل» + contact (as Mazen; follower = an active customer-service account)
do $$ declare f pb_fx; err text := 'ok'; fol uuid; r jsonb; l jsonb; row jsonb; d date := (now() at time zone 'Africa/Cairo')::date + 3;
begin select * into f from pb_fx; if f.v1 is null then return; end if;
  execute 'set local role authenticated';
  begin
    fol := ((public.clinic_reception_owed(f.w, 'followers', '{}'::jsonb)->'rows')->0->>'id')::uuid;
    r := public.clinic_reception_owed(f.w, 'defer', jsonb_build_object('appointment_id', f.ap1, 'due_on', d, 'follower_id', fol, 'note', 'dry-run'));
    l := public.clinic_reception_owed(f.w, 'list', '{}'::jsonb);
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  select x into row from jsonb_array_elements(coalesce(l->'rows', '[]'::jsonb)) x where x->>'visit_id' = f.v1::text;
  insert into pb_live(step, expected, actual, ok) values ('6 «الباقي يتأجل» (date + customer service)', 'row in «مبالغ على المرضى» · remaining = owed · follower = customer service',
    err || ' · follower ' || (fol is not null) || ' · listed ' || (row is not null) || ' · remaining ok ' || coalesce(((row->>'remaining')::numeric = clinic_reception.visit_owed(f.v1))::text, '?'),
    err = 'ok' and fol is not null and row is not null and (row->>'remaining')::numeric = clinic_reception.visit_owed(f.v1) and (row->>'due_on')::date = d);
  err := 'ok';
  execute 'set local role authenticated';
  begin r := public.clinic_reception_owed(f.w, 'contact', jsonb_build_object('id', row->>'id', 'outcome', 'promised', 'promised_on', d + 2, 'note', 'dry-run'));
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  insert into pb_live(step, expected, actual, ok) select '7 «سجّل تواصل» (هيدفع يوم …)', 'contacts 1 · due date moved', err || ' · contacts ' || o.contacts || ' · moved ' || (o.due_on = d + 2),
    err = 'ok' and o.contacts = 1 and o.due_on = d + 2 from clinic_reception.owed_follow_ups o where o.visit_id = f.v1;
end $$;

-- 8) later «حصّل» → whoever collects (Mazen's shift), the row moves to «اتدفعت»
do $$ declare f pb_fx; err text := 'ok'; ids jsonb; owed numeric; pay clinic_reception.payments%rowtype; l jsonb;
begin select * into f from pb_fx; if f.v1 is null then return; end if;
  -- the deferred amount is paid on a later day in real life: age this txn's prepay receipt so the «same amount within 2 minutes»
  -- guard (20261127110000) does not take it for a double click (same pattern as tests/collect-once-live-rollback.sql)
  update clinic_reception.payments set created_at = created_at - interval '10 minutes' where workspace_id = f.w and patient_id = f.p1 and reference = f.ref || '-PRE';
  owed := clinic_reception.visit_owed(f.v1);
  select jsonb_agg(i.id order by i.created_at) into ids from clinic_reception.invoices i where i.visit_id = f.v1 and clinic_reception.due(i.id) > 0;
  execute 'set local role authenticated';
  begin
    if jsonb_array_length(ids) = 1 then
      perform public.clinic_reception_command(f.w, 'collect', jsonb_build_object('patient_id', f.p1, 'invoice_id', ids->>0, 'amount', owed, 'method', 'cash', 'reference', f.ref || '-LATER', 'shift_id', f.sh), gen_random_uuid());
    else
      perform public.clinic_reception_command(f.w, 'collect_multi', jsonb_build_object('patient_id', f.p1, 'invoice_ids', ids, 'amount', owed, 'method', 'cash', 'reference', f.ref || '-LATER', 'shift_id', f.sh), gen_random_uuid());
    end if;
    l := public.clinic_reception_owed(f.w, 'list', '{"scope":"paid"}'::jsonb);
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  select * into pay from clinic_reception.payments where workspace_id = f.w and patient_id = f.p1 and reference = f.ref || '-LATER';
  insert into pb_live(step, expected, actual, ok) values ('8 later «حصّل» of the deferred amount', 'ok · receipt in the collector''s (Mazen''s) shift · owed 0 · «اتدفعت»',
    err || ' · shift ' || coalesce((pay.shift_id = f.sh)::text, '?') || ' · owed ' || clinic_reception.visit_owed(f.v1)
      || ' · paid list ' || exists (select 1 from jsonb_array_elements(coalesce(l->'rows', '[]'::jsonb)) x where x->>'visit_id' = f.v1::text),
    err = 'ok' and pay.shift_id = f.sh and clinic_reception.visit_owed(f.v1) = 0
      and exists (select 1 from jsonb_array_elements(coalesce(l->'rows', '[]'::jsonb)) x where x->>'visit_id' = f.v1::text));
end $$;

-- >>> ROLLBACK BODY: supabase/rollbacks/20261204090000_pay_before_after_service.rollback.sql (between its begin; / commit;) >>>
set local lock_timeout = '5s';
drop function public.clinic_reception_owed(uuid, text, jsonb);
drop function clinic_reception.owed_follower_ok(uuid);
drop function clinic_reception.visit_owed(uuid);
drop table clinic_reception.owed_follow_up_events;
drop table clinic_reception.owed_follow_ups;
drop trigger invoices_auto_credit on clinic_reception.invoices;
drop function clinic_reception.auto_credit_apply();
drop function clinic_reception.credit_free(uuid, uuid);
-- <<< END ROLLBACK BODY <<<
insert into pb_live(step, expected, actual, ok) select '9 rollback body', 'trigger + tables + RPC gone',
  (to_regclass('clinic_reception.owed_follow_ups') is null)::text || ' · ' || (to_regprocedure('public.clinic_reception_owed(uuid,text,jsonb)') is null)
    || ' · ' || (not exists (select 1 from pg_trigger where tgname = 'invoices_auto_credit')),
  to_regclass('clinic_reception.owed_follow_ups') is null and to_regprocedure('public.clinic_reception_owed(uuid,text,jsonb)') is null
    and not exists (select 1 from pg_trigger where tgname = 'invoices_auto_credit');

select step, expected, actual, ok from pb_live order by n;
rollback;
