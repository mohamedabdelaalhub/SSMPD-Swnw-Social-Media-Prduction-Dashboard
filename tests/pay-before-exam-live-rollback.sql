-- LIVE dry-run of 20270103500000_pay_before_exam. ONE transaction ending in ROLLBACK, run as postgres BEFORE the migration: nothing is kept.
-- Throwaway accounts (@invalid.test), two throwaway patients and invented amounts; real rows are only counted, no name or amount is printed. No cash, drawer or entry is touched.
-- It holds a lock on the reception services table until its rollback: run it at a quiet minute. Output: ONE table, FAILURES FIRST. Expect 21 rows, all PASS. The last row prints the seconds (limit 60).
-- tests/pay-before-exam-sql.cjs runs this file on PGlite and fails if the two bodies differ from the migration and the rollback.
begin;
savepoint pay_first_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
set local lock_timeout = '5s';
set local statement_timeout = '50s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.defs() returns table(sig text, d text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_'
  union all select 'trigger ' || t.tgrelid::regclass || ' ' || t.tgname, md5(pg_get_triggerdef(t.oid)) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace s on s.oid = c.relnamespace
   where not t.tgisinternal and t.tgname <> '_ro_wall' and s.nspname in ('clinic_finance', 'clinic_reception') $f$;
create temp table _defs on commit drop as select * from pg_temp.defs();
-- the money of the whole system: entries, drawers, receipts, cash held. Only compared, never printed
create function pg_temp.money() returns text language sql as $f$
  select concat_ws('|', (select count(*) || ',' || coalesce(sum(debit), 0) || ',' || coalesce(sum(credit), 0) from clinic_finance.lines),
    (select md5(coalesce(string_agg(md5(to_jsonb(s)::text), '' order by s.id), '')) from clinic_finance.shifts s where to_jsonb(s)->>'status' is distinct from 'closed'),
    (select count(*) || ',' || coalesce(sum(amount), 0) from clinic_reception.payments)) $f$;
create temp table _money on commit drop as select pg_temp.money() m;
create function pg_temp.rpc(p_who uuid, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true); perform set_config('role', 'authenticated', true);
  begin v := public.clinic_reception_pay_first(p_action, p); exception when others then get stacked diagnostics m = message_text; v := jsonb_build_object('error', left(m, 200)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- a real function of the screens, called as that person: 'ok' or the refusal
create function pg_temp.press(p_who uuid, p_sql text) returns text language plpgsql as $f$
declare u text; m text := 'ok'; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true); perform set_config('role', 'authenticated', true);
  begin execute p_sql; exception when others then get stacked diagnostics m = message_text; m := left(m, 160); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return m;
end $f$;
create function pg_temp.done(p_order uuid) returns text language plpgsql as $f$
begin update clinic_reception.orders set status = 'completed', completed_at = now() where id = p_order; return 'ok'; exception when others then return left(sqlerrm, 200); end $f$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$
declare x text[]; n int; t text;
begin
  if to_regclass('clinic_reception.pay_first_settings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['clinic_reception.pre_service_holds', 'clinic_reception.payment_visits', 'clinic_reception.credit_uses', 'clinic_reception.late_adds',
      'clinic_reception.service_swaps', 'clinic_reception.queue_entries', 'clinic_reception.dept_tickets', 'clinic_finance.employee_debts', 'public.inventory_branches', 'public.branch_settings'] loop
    if to_regclass(t) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', t; end if;
  end loop;
  if to_regprocedure('public.active_branch_id()') is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', 'public.active_branch_id()'; end if;
  -- the functions this reads, by their text (blanks folded): another text = review before applying
  foreach x slice 1 in array array[
      ['clinic_reception.order_patient_estimate(uuid)', '86fc78f2a590cb6fe35f09e826aaa5a1'],
      ['clinic_reception.due(uuid)', '70bdc6effa0006a08380abf80f0b5c1c'],
      ['clinic_reception.payment_left(uuid)', 'db2607dc905eb6e715f3367374bba537'],
      ['clinic_reception.credit_for_visit(uuid,uuid,uuid)', 'd316df17c04b3c2a3b049d196e6c565c'],
      ['clinic_reception.visit_to_collect(uuid)', '945069d79469c0e22156259efc8e3d4c']] loop
    if to_regprocedure(x[1]) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', x[1]; end if;
    select md5(btrim(regexp_replace(p.prosrc, '\s+', ' ', 'g'))) into t from pg_proc p where p.oid = to_regprocedure(x[1]);
    if t <> x[2] then raise exception '% نصها اتغيّر (md5 %) — راجع قبل التطبيق', x[1], t; end if;
  end loop;
  -- one place marks a service as done. A second one would mean a path nobody reviewed
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception', 'clinic_finance', 'ro_inner') and p.prosrc ~* 'update\s+clinic_reception\.orders\s+(o\s+)?set\s+status\s*=\s*''completed''';
  if n <> 1 then raise exception 'تنفيذ الخدمة بيتسجل من % مكان (المتوقع واحد) — راجع قبل التطبيق', n; end if;
end $$;

create table clinic_reception.pay_first_settings (
  branch_id uuid primary key references public.inventory_branches(id),
  scope text not null default 'off' check (scope in ('off', 'tests', 'all')),
  since timestamptz not null default now(),      -- visits opened before this moment (the switch, or an option made stricter) are not asked
  after_departments text[] not null default '{}',                      -- done during the examination and collected after it
  debt_counts boolean not null default false,                          -- a «على حساب الموظف» request still waiting for its approval counts as paid
  night_recorder text not null default 'desk' check (night_recorder in ('desk', 'head_nursing')),
  night_from time not null default '00:00', night_to time not null default '08:00',
  updated_by uuid references public.admins(id));
create table clinic_reception.pay_first_log (
  id bigint generated always as identity primary key,
  branch_id uuid not null references public.inventory_branches(id),
  old_scope text not null, new_scope text not null,
  old_more jsonb not null default '{}', new_more jsonb not null default '{}',
  actor_id uuid not null references public.admins(id),
  at timestamptz not null default now());
create table clinic_reception.pay_first_emergencies (
  order_id uuid primary key references clinic_reception.orders(id) on delete cascade,
  workspace_id uuid not null references clinic_reception.workspaces(id),
  visit_id uuid not null references clinic_reception.visits(id) on delete cascade,
  reason text not null default 'حالة طارئة',
  decided_by text not null check (length(btrim(decided_by)) between 3 and 120),
  note text check (note is null or length(note) <= 300),
  recorded_by uuid not null references public.admins(id),
  recorded_at timestamptz not null default now());
create index pay_first_emergencies_ws on clinic_reception.pay_first_emergencies(workspace_id, recorded_at desc);
create index pay_first_emergencies_visit on clinic_reception.pay_first_emergencies(visit_id);
alter table clinic_reception.pay_first_settings enable row level security;
alter table clinic_reception.pay_first_log enable row level security;
alter table clinic_reception.pay_first_emergencies enable row level security;
revoke all on clinic_reception.pay_first_settings, clinic_reception.pay_first_log, clinic_reception.pay_first_emergencies from public, anon, authenticated;

-- 'lab' / 'radiology' / null, from the department the service was ordered under. The names (any spelling of أ / ة / ى), or the category's group in the contract
-- pricing groups, so a new department of another branch is recognised without a change here.
create function clinic_reception.pay_first_kind(p_department text) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare f text := btrim(regexp_replace(translate(coalesce(p_department, ''), 'أإآةى', 'اااهي'), '\s+', ' ', 'g')); g text;
begin
  if f ~ '(^| )(ال)?(معمل|معامل|تحاليل|تحليل|مختبر)( |$)' then return 'lab'; end if;
  if f ~ '(^| )(ال)?(اشعه|اشعات)( |$)' then return 'radiology'; end if;
  if f = '' or to_regclass('clinic_prices.service_group_categories') is null then return null; end if;
  execute 'select group_code from clinic_prices.service_group_categories where category = $1 and group_code in (''lab'', ''radiology'')' into g using p_department;
  return g;
end $$;

-- an inpatient's open account. There are no inpatient accounts yet: the file that builds them replaces this one function
create function clinic_reception.pay_first_open_account(p_visit uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$ select false $$;

-- how much of the patient's part of THIS service his money covers
create function clinic_reception.pay_first_paid(p_order uuid) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v clinic_reception.visits%rowtype; sc text; since_ timestamptz; after_ text[]; debts boolean; e record; t0 timestamptz; cap numeric; named numeric; pool numeric := 0; part numeric;
  ids uuid[] := '{}'; needs numeric[] := '{}'; cls int[] := '{}'; got numeric[] := '{}'; k int; i int; amt numeric; one_test boolean; all_tests boolean; plain boolean; ord int[];
begin
  select x.* into v from clinic_reception.visits x join clinic_reception.orders o on o.visit_id = x.id where o.id = p_order;
  if v.id is null then return 0; end if;
  select s.scope, s.since, s.after_departments, s.debt_counts into sc, since_, after_, debts from clinic_reception.workspaces w join clinic_reception.pay_first_settings s on s.branch_id = coalesce(w.branch_id, public.default_branch_id())
   where w.id = v.workspace_id;
  select min(created_at) + interval '2 minutes' into t0 from clinic_reception.orders where visit_id = v.id;   -- what was booked together was there when he paid at the desk
  select clinic_reception.credit_for_visit(v.workspace_id, v.patient_id, v.id)
       + coalesce((select sum(a.amount) from clinic_reception.allocations a join clinic_reception.invoices j on j.id = a.invoice_id where j.visit_id = v.id and a.source = 'credit'), 0) into cap;

  begin
    for e in
      with pay as (   -- receipts that became the patient's credit: what is left of them + what this visit used
        select greatest(p.created_at, t0) at, sum(x.amount) amount
          from clinic_reception.payments p left join clinic_reception.payment_visits t on t.payment_id = p.id
          cross join lateral (select case when t.visit_id = v.id or t.visit_id is null then clinic_reception.payment_left(p.id) else 0 end
              + coalesce((select sum(u.amount) from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id
                            join clinic_reception.invoices j on j.id = a.invoice_id where u.payment_id = p.id and j.visit_id = v.id), 0) amount) x
         where p.workspace_id = v.workspace_id and p.patient_id = v.patient_id and p.credit_amount > 0 and x.amount > 0
         group by p.id, greatest(p.created_at, t0)),
      ev as (
        select o.created_at at, 0 kind, o.id oid,
               case when o.status = 'ordered' then clinic_reception.order_patient_estimate(o.id)
                    else coalesce((select greatest(clinic_reception.due(j.id), 0) + coalesce((select sum(a.amount) from clinic_reception.allocations a where a.invoice_id = j.id and a.source = 'credit'), 0)
                                     from clinic_reception.invoices j where j.order_id = o.id), 0) end amount,
               case when o.id = p_order then 2
                    when exists (select 1 from clinic_reception.pay_first_emergencies m where m.order_id = o.id) then 4
                    when o.snapshot->>'department' = any(after_) then 4
                    when sc <> 'all' and clinic_reception.pay_first_kind(o.snapshot->>'department') is null then 4
                    when o.status = 'completed' then case when v.opened_at < since_ then 4 else 1 end   -- it went through paid: its money is not counted twice
                    else 3 end c
          from clinic_reception.orders o where o.visit_id = v.id and o.status in ('ordered', 'completed') and o.entitlement_id is null
        union all select pay.at, 1, null, pay.amount, null from pay
        union all select t0, 1, null, cap - coalesce((select sum(pay.amount) from pay), 0), null      -- credit from somewhere else (a cancelled invoice)
        union all select greatest(h.created_at, t0), 2, null, h.amount, null from clinic_reception.pre_service_holds h   -- cash with the employee, no receipt yet
         where h.workspace_id = v.workspace_id and h.status = 'pending' and (h.visit_id = v.id or (h.visit_id is null and h.appointment_id = v.appointment_id)
               or (h.visit_id is null and h.appointment_id is null and h.patient_id = v.patient_id))
        union all select greatest(d.requested_at, t0), 2, null, d.amount, null from clinic_finance.employee_debts d   -- «على حساب الموظف» is not money before its approval, unless the branch says so
         where debts and d.visit_id = v.id and d.kind = 'service' and d.status = 'pending')
      select * from ev where kind = 0 or amount > 0 order by at, kind, amount desc, oid
    loop
      if e.kind = 0 then
        ids := ids || e.oid; needs := needs || round(e.amount, 2); cls := cls || e.c; k := cardinality(ids);
        part := least(pool, needs[k]); got := got || part; pool := pool - part; continue;
      end if;
      amt := e.amount;
      if e.kind = 1 then amt := least(amt, cap); cap := cap - amt; end if;                              -- never more than the credit he really has
      continue when amt <= 0;
      -- the exact price of one service is that service's money (a test before another service of the same price). The exact total of what is not a test goes
      -- there too. Anything else: the tests first, this one before the others that are still waiting
      select bool_or(z.c < 4 and abs(z.r - amt) < 1), abs(sum(z.r) filter (where z.c < 4) - amt) < 1,
             bool_or(z.c = 4 and abs(z.r - amt) < 1) or abs(sum(z.r) filter (where z.c = 4) - amt) < 1
        into one_test, all_tests, plain from (select cls[g] c, needs[g] - got[g] r from generate_series(1, cardinality(ids)) g) z where z.r > 0;
      one_test := coalesce(one_test, false); plain := coalesce(plain, false) and not one_test and not coalesce(all_tests, false);
      select array_agg(g order by case when one_test and cls[g] < 4 and abs(needs[g] - got[g] - amt) < 1 then case when cls[g] = 2 then -3 else -2 end
                                       when plain and cls[g] = 4 then case when abs(needs[g] - got[g] - amt) < 1 then -2 else -1 end
                                       else cls[g] end, g)
        into ord from generate_series(1, cardinality(ids)) g;
      pool := pool + amt;
      foreach i in array coalesce(ord, '{}'::int[]) loop
        exit when pool <= 0;
        part := least(pool, greatest(needs[i] - got[i], 0)); got[i] := got[i] + part; pool := pool - part;
      end loop;
    end loop;
  end;
  k := array_position(ids, p_order);
  return case when k is null then 0 else got[k] end;
end $$;

-- THE check. 'unpaid' = may not be done yet; every other word says why it may
create function clinic_reception.pay_first_state(p_order uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; v clinic_reception.visits%rowtype; s record; share numeric; paid numeric; pulse boolean := false;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if o.id is null or o.status <> 'ordered' then return 'done'; end if;
  select f.scope, f.since, f.after_departments into s from clinic_reception.workspaces w join clinic_reception.pay_first_settings f on f.branch_id = coalesce(w.branch_id, public.default_branch_id())
   where w.id = o.workspace_id and w.mode = 'live';
  if not found or s.scope = 'off' then return 'off'; end if;
  if s.scope = 'tests' and clinic_reception.pay_first_kind(o.snapshot->>'department') is null then return 'other'; end if;
  if o.snapshot->>'department' = any(s.after_departments) then return 'after_exam'; end if;
  select * into v from clinic_reception.visits where id = o.visit_id;
  if v.opened_at < s.since then return 'before_switch'; end if;
  if exists (select 1 from clinic_reception.pay_first_emergencies e where e.order_id = o.id) then return 'emergency'; end if;
  if o.entitlement_id is not null then return 'package'; end if;
  if exists (select 1 from clinic_reception.late_adds x where x.visit_id = v.id and x.service_id = o.service_id and x.status in ('approved', 'reopened'))
     or exists (select 1 from clinic_reception.service_swaps x where x.visit_id = v.id and x.new_service_id = o.service_id and x.status in ('voided', 'reopened')) then return 'correction'; end if;
  if clinic_reception.pay_first_open_account(v.id) then return 'open_account'; end if;
  share := clinic_reception.order_patient_estimate(o.id);
  if coalesce(share, 0) < 1 then return 'nothing_due'; end if;
  paid := clinic_reception.pay_first_paid(o.id);
  if share - paid < 1 then return 'paid'; end if;
  -- priced per pulse: the final price is known only after the session, so the difference is collected after it
  if paid > 0 and to_regclass('clinic_reception.laser_pulse_services') is not null then
    execute 'select exists (select 1 from clinic_reception.laser_pulse_services where service_code = $1)' into pulse using o.snapshot->>'code';
    if pulse then return 'paid'; end if;
  end if;
  return 'unpaid';
end $$;

create function clinic_reception.pay_first_gate() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  -- the replay at «إنهاء الزيارة» (20261214210000) posts a service that was checked when it was done
  if coalesce(current_setting('clinic_reception.paf_replay', true), '') = '1' then return new; end if;
  if clinic_reception.pay_first_state(old.id) = 'unpaid' then
    raise exception 'هذه الخدمة بانتظار السداد. يُرجى تحصيل قيمتها في الاستقبال أولًا، ثم تنفيذها.' using errcode = 'P0001', hint = 'pay_first', detail = old.id::text; end if;
  return new;
end $$;
create trigger pay_first_gate before update of status on clinic_reception.orders for each row
  when (old.status = 'ordered' and new.status = 'completed') execute function clinic_reception.pay_first_gate();

create function clinic_reception.pay_first_start() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare vis uuid; waits int; free_ int;
begin
  select v.id into vis from clinic_reception.visits v where v.appointment_id = new.appointment_id and v.status = 'open';
  if vis is null then return new; end if;
  select count(*) filter (where o.status = 'ordered' and z.s = 'unpaid'), count(*) filter (where o.status = 'completed' or z.s <> 'unpaid') into waits, free_
    from clinic_reception.orders o cross join lateral (select clinic_reception.pay_first_state(o.id) s) z where o.visit_id = vis and o.status in ('ordered', 'completed');
  if waits > 0 and free_ = 0 then
    raise exception 'لا يمكن بدء الفحص قبل السداد. يُرجى تحصيل قيمته في الاستقبال أولًا.' using errcode = 'P0001', hint = 'pay_first'; end if;
  return new;
end $$;
create trigger pay_first_start before update of status on clinic_reception.queue_entries for each row
  when (new.status = 'in_service' and old.status is distinct from new.status) execute function clinic_reception.pay_first_start();
create trigger pay_first_start before update of status on clinic_reception.dept_tickets for each row
  when (new.status = 'in_service' and old.status is distinct from new.status) execute function clinic_reception.pay_first_start();

-- who records an emergency: whoever may collect at the desk today (no new role). Nursing and doctors never, unless the person also has a desk role.
-- One exception, off by default: the branch may let the head nurse record it during its night hours, when nobody is at the desk
create function clinic_reception.pay_first_may_record(p_workspace uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s clinic_reception.pay_first_settings%rowtype; t time := (now() at time zone 'Africa/Cairo')::time;
begin
  select f.* into s from clinic_reception.workspaces w join clinic_reception.pay_first_settings f on f.branch_id = coalesce(w.branch_id, public.default_branch_id()) where w.id = p_workspace;
  if s.scope <> 'off' and s.night_recorder = 'head_nursing' and public.has_role('head_nursing')
     and (case when s.night_from <= s.night_to then t >= s.night_from and t < s.night_to else t >= s.night_from or t < s.night_to end) then return true; end if;
  if (public.has_role('nursing') or public.has_role('head_nursing') or public.has_role('sono_doctor') or public.has_role('doctor_assistant') or public.has_role('psychology_specialist'))
     and not (public.has_role('reception') or public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin')) then return false; end if;
  perform clinic_reception.access(p_workspace, 'collect'); return true;
exception when others then return false;
end $$;

-- the options of a branch, as the screen and the log read them
create function clinic_reception.pay_first_more(p_branch uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select jsonb_build_object('after', to_jsonb(f.after_departments), 'debt', f.debt_counts, 'night', f.night_recorder, 'from', to_char(f.night_from, 'HH24:MI'), 'to', to_char(f.night_to, 'HH24:MI'))
                     from clinic_reception.pay_first_settings f where f.branch_id = p_branch),
    '{"after": [], "debt": false, "night": "desk", "from": "00:00", "to": "08:00"}'::jsonb) $$;

create function public.clinic_reception_pay_first(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'::jsonb); ws uuid; br uuid; ids uuid[]; vid uuid; old_ text; new_ text; who text; n int; collect_ boolean := false; here uuid := public.active_branch_id(); m jsonb; old_m jsonb; all_ text[]; af text[];
begin
  if me is null or not exists (select 1 from public.admins a where a.id = me and a.active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if jsonb_typeof(p) <> 'object' then raise exception 'طلب غير صالح'; end if;

  -- the setting and the list are of ONE branch: the one the person is working in. Another one is refused; none chosen («all branches») → nothing but «choose a branch»
  if p_action in ('setting', 'setting_save', 'emergencies') then
    begin br := nullif(p->>'branch_id', '')::uuid; exception when invalid_text_representation then raise exception 'طلب غير صالح'; end;
  end if;

  -- every department with an active service of that branch: what the option «بعد الكشف» may name
  if p_action in ('setting', 'setting_save') then
    select array_agg(distinct z.department order by z.department) into all_ from clinic_reception.services z join clinic_reception.workspaces w on w.id = z.workspace_id and w.mode = 'live'
     where z.active and nullif(btrim(z.department), '') is not null and coalesce(w.branch_id, public.default_branch_id()) = br;
  end if;

  -- the setting: super admin. Anybody else gets null, and his control panel shows no card
  if p_action in ('setting', 'setting_save') then
    if not public.has_role('super_admin') then
      if p_action = 'setting' then return null; end if;
      raise exception 'هذا الإعداد متاح للسوبر أدمن فقط' using errcode = '42501'; end if;
    if br is distinct from here then raise exception 'هذا الفرع ليس الفرع الذي تعمل عليه الآن. اختره من «الفرع» أعلى الصفحة أولًا.' using errcode = '42501'; end if;
    if br is null or not exists (select 1 from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id and s.kind = 'branch' where b.id = br and b.active) then
      if p_action = 'setting' then return jsonb_build_object('pick', true); end if;
      raise exception 'اختر الفرع أولًا'; end if;
    if p_action = 'setting_save' then
      new_ := p->>'scope';
      if new_ is null or new_ not in ('off', 'tests', 'all') then raise exception 'اختر أحد الاختيارات الثلاثة'; end if;
      insert into clinic_reception.pay_first_settings(branch_id, scope, since, updated_by) values (br, 'off', now(), me) on conflict (branch_id) do nothing;
      select scope into old_ from clinic_reception.pay_first_settings where branch_id = br for update;
      old_m := clinic_reception.pay_first_more(br); m := old_m;
      if jsonb_typeof(p->'more') = 'object' then   -- an option not sent stays as it is
        m := old_m || (select coalesce(jsonb_object_agg(k.key, k.value), '{}') from jsonb_each(p->'more') k where k.key in ('after', 'debt', 'night', 'from', 'to'));
        if jsonb_typeof(m->'after') <> 'array' or jsonb_typeof(m->'debt') <> 'boolean' or coalesce(m->>'night', '') not in ('desk', 'head_nursing')
           or coalesce(m->>'from', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or coalesce(m->>'to', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or m->>'from' = m->>'to' then raise exception 'راجع الخيارات الإضافية'; end if;
        select coalesce(array_agg(distinct x order by x), '{}') into af from jsonb_array_elements_text(m->'after') x;
        if not af <@ (coalesce(all_, '{}') || (select f.after_departments from clinic_reception.pay_first_settings f where f.branch_id = br)) then raise exception 'قسم غير موجود في هذا الفرع'; end if;
        m := m || jsonb_build_object('after', to_jsonb(af));
      end if;
      if old_ <> new_ or m <> old_m then
        update clinic_reception.pay_first_settings set scope = new_, since = case when old_ <> new_ or not ((old_m->'after') <@ (m->'after')) or (old_m->'debt' = 'true' and m->'debt' = 'false') then clock_timestamp() else since end, updated_by = me,
          after_departments = array(select jsonb_array_elements_text(m->'after')), debt_counts = (m->>'debt')::boolean, night_recorder = m->>'night', night_from = (m->>'from')::time, night_to = (m->>'to')::time where branch_id = br;
        insert into clinic_reception.pay_first_log(branch_id, old_scope, new_scope, old_more, new_more, actor_id) values (br, old_, new_, old_m, m, me);
      end if;
    end if;
    return jsonb_build_object(
      'branch', (select jsonb_build_object('id', b.id, 'name', b.name, 'scope', coalesce(f.scope, 'off'), 'since', case when f.scope <> 'off' then f.since end)
                   from public.inventory_branches b left join clinic_reception.pay_first_settings f on f.branch_id = b.id where b.id = br),
      'more', clinic_reception.pay_first_more(br), 'all_departments', to_jsonb(coalesce(all_, '{}'::text[])),
      'departments', (select coalesce(jsonb_agg(distinct z.department), '[]') from clinic_reception.services z join clinic_reception.workspaces w on w.id = z.workspace_id and w.mode = 'live'
                       where z.active and coalesce(w.branch_id, public.default_branch_id()) = br and clinic_reception.pay_first_kind(z.department) is not null),
      'log', (select coalesce(jsonb_agg(jsonb_build_object('at', l.at, 'from', l.old_scope, 'to', l.new_scope, 'more', l.old_more <> l.new_more, 'by', l.who) order by l.id desc), '[]')
                from (select g.*, coalesce(nullif(to_jsonb(a)->>'name', ''), 'موظف') who from clinic_reception.pay_first_log g
                        join public.admins a on a.id = g.actor_id where g.branch_id = br order by g.id desc limit 5) l));
  end if;

  -- the manager's list: done as an emergency before payment, and still not paid
  if p_action = 'emergencies' then
    if not (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager')) then raise exception 'هذه القائمة متاحة للإدارة فقط' using errcode = '42501'; end if;
    if br is distinct from here then raise exception 'هذا الفرع ليس الفرع الذي تعمل عليه الآن. اختره من «الفرع» أعلى الصفحة أولًا.' using errcode = '42501'; end if;
    -- «all branches»: no row, no figure, no name; only whether there is anything to choose a branch for
    return (with r as (
        select e.*, o.snapshot->>'name' service, pt.name patient, pt.file_no, coalesce(nullif(to_jsonb(a)->>'name', ''), 'موظف') recorder,
               case when o.status = 'completed' then least(coalesce((select greatest(clinic_reception.due(i.id), 0) from clinic_reception.invoices i where i.order_id = o.id), 0), clinic_reception.visit_to_collect(e.visit_id)) end due
          from clinic_reception.pay_first_emergencies e join clinic_reception.orders o on o.id = e.order_id join clinic_reception.visits v on v.id = e.visit_id
          join clinic_reception.patients pt on pt.id = v.patient_id join clinic_reception.workspaces w on w.id = e.workspace_id
          join public.admins a on a.id = e.recorded_by
         where o.status = 'completed' and public.can_see_branch(coalesce(w.branch_id, public.default_branch_id())) and (br is null or coalesce(w.branch_id, public.default_branch_id()) = br))
      select case when br is null then jsonb_build_object('pick', true, 'any', count(*) > 0) else jsonb_build_object('branch', (select jsonb_build_object('id', b.id, 'name', b.name) from public.inventory_branches b where b.id = br), 'today', (now() at time zone 'Africa/Cairo')::date, 'count', count(*), 'total', coalesce(sum(r.due), 0),
          'rows', coalesce(jsonb_agg(jsonb_build_object('order_id', r.order_id, 'visit_id', r.visit_id, 'day', (r.recorded_at at time zone 'Africa/Cairo')::date, 'at', r.recorded_at, 'service', r.service,
            'patient', r.patient, 'file_no', r.file_no, 'decided_by', r.decided_by, 'recorded_by', r.recorder, 'note', r.note, 'due', r.due) order by r.recorded_at desc), '[]')) end from r where r.due >= 1);
  end if;

  if p_action not in ('check', 'emergency') then raise exception 'إجراء غير معروف'; end if;
  begin
    ws := nullif(p->>'workspace_id', '')::uuid; vid := nullif(p->>'visit_id', '')::uuid;
    if nullif(p->>'appointment_id', '') is not null then select v.id into vid from clinic_reception.visits v where v.appointment_id = (p->>'appointment_id')::uuid; end if;
    if vid is not null then select array_agg(o.id) into ids from clinic_reception.orders o where o.visit_id = vid and o.status = 'ordered';
    else select array_agg(distinct z::uuid) into ids from jsonb_array_elements_text(coalesce(p->'order_ids', '[]'::jsonb)) z; end if;
  exception when invalid_text_representation then raise exception 'طلب غير صالح'; end;
  ids := ids[1:200];
  if ws is null then select o.workspace_id into ws from clinic_reception.orders o where o.id = ids[1]; end if;
  if ws is null then return jsonb_build_object('on', false, 'rows', '[]'::jsonb); end if;
  select coalesce(w.branch_id, public.default_branch_id()) into br from clinic_reception.workspaces w where w.id = ws;
  if not public.can_see_branch(br) then raise exception 'هذا الفرع غير متاح لحسابك' using errcode = '42501'; end if;
  if here is not null and br <> here then raise exception 'هذه الزيارة في فرع آخر. اختر فرعها من «الفرع» أعلى الصفحة أولًا.' using errcode = '42501'; end if;

  if p_action = 'emergency' then
    if not clinic_reception.pay_first_may_record(ws) then raise exception 'تسجيل «حالة طارئة» من الاستقبال فقط' using errcode = '42501'; end if;
    who := left(nullif(btrim(coalesce(p->>'decided_by', '')), ''), 120);
    if who is null or length(who) < 3 then raise exception 'اكتب اسم الطبيب صاحب القرار'; end if;
    if ids is null then raise exception 'اختر الخدمة'; end if;
    perform 1 from clinic_reception.orders o where o.id = any(ids) and o.workspace_id = ws for update;
    insert into clinic_reception.pay_first_emergencies(order_id, workspace_id, visit_id, decided_by, note, recorded_by)
      select o.id, ws, o.visit_id, who, left(nullif(btrim(coalesce(p->>'note', '')), ''), 300), me from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id and v.status = 'open'
       where o.id = any(ids) and o.workspace_id = ws and clinic_reception.pay_first_state(o.id) = 'unpaid'
      on conflict (order_id) do nothing;
    get diagnostics n = row_count;
    if n = 0 and not exists (select 1 from clinic_reception.pay_first_emergencies e where e.order_id = any(ids)) then raise exception 'الخدمة ليست بانتظار السداد. يُرجى تحديث الشاشة.'; end if;
    -- the same audit line «تنفيذ من غير تحصيل» writes, so its reports count it too
    if n > 0 then
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        select ws, me, 'unpaid_execute_reason', e.order_id, jsonb_build_object('unpaid_execute_reason', e.reason, 'decided_by', e.decided_by, 'context', 'pay_first')
          from clinic_reception.pay_first_emergencies e where e.order_id = any(ids) and e.recorded_by = me and e.recorded_at = now();
    end if;
  end if;

  begin perform clinic_reception.access(ws, 'collect'); collect_ := true; exception when others then collect_ := false; end;
  return (select jsonb_build_object('on', coalesce((select f.scope <> 'off' from clinic_reception.pay_first_settings f where f.branch_id = br), false),
      'branch', (select b.name from public.inventory_branches b where b.id = br), 'can_collect', collect_, 'can_emergency', clinic_reception.pay_first_may_record(ws),
      'rows', coalesce(jsonb_agg(jsonb_build_object('order_id', o.id, 'visit_id', o.visit_id, 'name', o.snapshot->>'name', 'kind', clinic_reception.pay_first_kind(o.snapshot->>'department'),
        'state', clinic_reception.pay_first_state(o.id)) order by o.created_at, o.id), '[]'))
    from clinic_reception.orders o where o.id = any(ids) and o.workspace_id = ws and o.status = 'ordered');
end $$;

revoke all on function clinic_reception.pay_first_kind(text) from public, anon, authenticated;
revoke all on function clinic_reception.pay_first_open_account(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.pay_first_paid(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.pay_first_state(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.pay_first_gate() from public, anon, authenticated;
revoke all on function clinic_reception.pay_first_start() from public, anon, authenticated;
revoke all on function clinic_reception.pay_first_more(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.pay_first_may_record(uuid) from public, anon, authenticated;
revoke all on function public.clinic_reception_pay_first(text, jsonb) from public, anon;
grant execute on function public.clinic_reception_pay_first(text, jsonb) to authenticated;
-- <<< body <<<

insert into _r(step, ok, detail) select '01 no function or trigger that was there changed; three triggers and nine functions are new', count(*) filter (where x.d is distinct from y.d and y.sig is not null) = 0 and count(*) filter (where y.sig is null) = 12,
  count(*) filter (where x.d is distinct from y.d and y.sig is not null) || ' changed, ' || count(*) filter (where y.sig is null) || ' new' from pg_temp.defs() x full join _defs y on y.sig = x.sig;
insert into _r(step, ok, detail) select '02 active services recognised, by kind (counts)', count(*) filter (where k = 'lab') > 0 and count(*) filter (where k = 'radiology') > 0,
  'lab ' || count(*) filter (where k = 'lab') || ', radiology ' || count(*) filter (where k = 'radiology') || ', others ' || count(*) filter (where k is null)
    || ', to review (sonar / echo / ECG / x-ray / sample in the name, in another department) ' || count(*) filter (where k is null and name ~ '(سونار|إيكو|ايكو|دوبلر|رسم قلب|رسم عصب|رسم مخ|أشعة|اشعة|أشعه|اشعه|تحليل|عينة|عينه|مزرعة)')
    || ', dental x-ray inside radiology ' || count(*) filter (where k = 'radiology' and name ~ '(أسنان|اسنان|بانوراما)')
  from (select s.name, clinic_reception.pay_first_kind(s.department) k from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live' where s.active) z;
insert into _r(step, ok, detail) select '03 switch off: no service that waits now is asked (300 at most)', count(*) filter (where s <> 'off') = 0, count(*) || ' waiting'
  from (select clinic_reception.pay_first_state(o.id) s from clinic_reception.orders o join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live' join clinic_reception.visits v on v.id = o.visit_id and v.status = 'open' where o.status = 'ordered' order by o.created_at desc limit 300) z;

do $$
declare res jsonb := '[]'; at text := 'accounts'; home text := current_user; ws uuid; br uuid; own uuid; desk uuid; head_ uuid; gm uuid; k text; u uuid; i uuid; prov uuid; pt uuid; ap uuid; va uuid; vb uuid; vold uuid; vc uuid; aqb uuid; aqc uuid; room uuid; tick uuid; o_c uuid; t3 text;
  lab record; xr record; con record; o_con uuid; o_lab uuid; o_xr uuid; o_b uuid; o_old uuid; v jsonb; w jsonb; t text; t2 text; n int; need numeric;
begin
begin
  select x.id, coalesce(x.branch_id, public.default_branch_id()) into ws, br from clinic_reception.workspaces x where x.mode = 'live' order by (x.branch_id is not distinct from public.default_branch_id()) desc, x.created_at limit 1;
  foreach k in array array['super_admin', 'reception', 'head_nursing', 'general_manager'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'pf-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'pf-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback)', k, true) returning id into i;
    if k = 'super_admin' then own := i; elsif k = 'reception' then desk := i; elsif k = 'head_nursing' then head_ := i; else gm := i; end if;
    if k in ('reception', 'head_nursing') then insert into public.admin_branches(admin_id, branch_id) values (i, br) on conflict do nothing;
    else insert into public.admin_active_branch(admin_id, branch_id) values (i, br); end if;   -- the branch he is working in
  end loop;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, desk, array['view', 'book', 'execute', 'collect']), (ws, head_, array['view', 'execute']) on conflict do nothing;
  at := 'visits';
  select s.* into lab from clinic_reception.services s where s.workspace_id = ws and s.active and s.price >= 10 and clinic_reception.pay_first_kind(s.department) = 'lab' order by s.price desc, s.id limit 1;
  select s.* into xr from clinic_reception.services s where s.workspace_id = ws and s.active and s.price >= 10 and clinic_reception.pay_first_kind(s.department) = 'radiology' order by s.price desc, s.id limit 1;
  select s.* into con from clinic_reception.services s where s.workspace_id = ws and s.active and s.price >= 10 and clinic_reception.pay_first_kind(s.department) is null and not coalesce((to_jsonb(s)->>'placeholder')::boolean, false) order by s.price desc, s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  for n in 1..4 loop
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-PF-' || left(gen_random_uuid()::text, 8), 'مريض تجربة يتلغي', '0109' || lpad(floor(random() * 10000000)::int::text, 7, '0'), desk) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, prov, con.id, now() - interval '30 days' + n * interval '40 minutes', now() - interval '30 days' + n * interval '40 minutes' + interval '10 minutes', 'arrived', desk) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap, pt, 'open', desk, case when n = 3 then now() - interval '1 hour' else clock_timestamp() + interval '1 second' end) returning id into i;
    if n = 1 then va := i; elsif n = 2 then vb := i; elsif n = 3 then vold := i; else vc := i; end if;
  end loop;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by, created_at) values (ws, va, con.id, prov, 200, to_jsonb(con), desk, now()) returning id into o_con;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by, created_at) values (ws, va, lab.id, prov, 100, to_jsonb(lab), desk, now() + interval '10 minutes') returning id into o_lab;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by, created_at) values (ws, va, xr.id, prov, 300, to_jsonb(xr), desk, now() + interval '11 minutes') returning id into o_xr;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (ws, vb, lab.id, prov, 100, to_jsonb(lab), desk) returning id into o_b;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (ws, vold, lab.id, prov, 100, to_jsonb(lab), desk) returning id into o_old;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (ws, vc, lab.id, prov, 100, to_jsonb(lab), desk) returning id into o_c;
  need := clinic_reception.order_patient_estimate(o_con);

  at := '04 setting';
  v := pg_temp.rpc(desk, 'setting_save', jsonb_build_object('branch_id', br, 'scope', 'tests')); w := pg_temp.rpc(own, 'setting_save', jsonb_build_object('branch_id', br, 'scope', 'tests'));
  select b.id into u from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id where b.id <> br order by s.sort limit 1;   -- another branch than his
  res := res || jsonb_build_array(jsonb_build_array('04 the setting: reception refused, the super admin turns his branch on and gets that branch alone, another branch is refused, no branch gives nothing, one log line', v ? 'error' and not w ? 'error'
    and w->'branch'->>'id' = br::text and w->'branch'->>'scope' = 'tests' and not w ? 'branches' and jsonb_array_length(w->'log') = 1 and pg_temp.rpc(desk, 'setting') is null
    and pg_temp.rpc(own, 'setting', jsonb_build_object('branch_id', u)) ? 'error' and pg_temp.rpc(own, 'setting_save', jsonb_build_object('branch_id', u, 'scope', 'all')) ? 'error' and pg_temp.rpc(own, 'setting_save', jsonb_build_object('scope', 'all')) ? 'error'
    and (select count(*) from clinic_reception.pay_first_settings) = 1, concat_ws(' / ', w->>'error', w->'branch'->>'scope')));
  update clinic_reception.visits set opened_at = clock_timestamp() + interval '1 second' where id in (va, vb, vc);
  at := '05 open visits';
  select count(*), count(*) filter (where s = 'unpaid') into n, k from (select clinic_reception.pay_first_state(o.id) s from clinic_reception.orders o join clinic_reception.visits x on x.id = o.visit_id and x.status = 'open'
     where o.workspace_id = ws and o.status = 'ordered' and o.id not in (o_con, o_lab, o_xr, o_b, o_c) order by o.created_at desc limit 300) z;
  res := res || jsonb_build_array(jsonb_build_array('05 every visit already open when it is turned on is left alone (300 at most)', k = '0' and clinic_reception.pay_first_state(o_old) = 'before_switch', n || ' waiting'));
  at := '06 refuse';
  t := pg_temp.done(o_lab); t2 := pg_temp.done(o_xr);
  res := res || jsonb_build_array(jsonb_build_array('06 a laboratory and a radiology service unpaid: refused; the other service is not asked', t like '%بانتظار السداد%' and t2 like '%بانتظار السداد%' and clinic_reception.pay_first_state(o_con) = 'other', left(t, 80)));
  at := '07 whose money';
  insert into clinic_reception.pre_service_holds(workspace_id, branch_id, patient_id, visit_id, amount, taken_by, holder_id, token, created_at) select ws, br, x.patient_id, va, need, desk, desk, gen_random_uuid(), now() + interval '1 minute' from clinic_reception.visits x where x.id = va;
  t := clinic_reception.pay_first_state(o_lab);
  insert into clinic_reception.pre_service_holds(workspace_id, branch_id, patient_id, visit_id, amount, taken_by, holder_id, token, created_at) select ws, br, x.patient_id, va, clinic_reception.order_patient_estimate(o_lab), desk, desk, gen_random_uuid(), now() + interval '12 minutes' from clinic_reception.visits x where x.id = va;
  res := res || jsonb_build_array(jsonb_build_array('07 the money of the first service does not cover the test asked for later; its own money does, and only it', t = 'unpaid' and clinic_reception.pay_first_state(o_lab) = 'paid' and clinic_reception.pay_first_state(o_xr) = 'unpaid', t));
  at := '08 done';
  t := pg_temp.done(o_lab); t2 := pg_temp.done(o_xr);
  res := res || jsonb_build_array(jsonb_build_array('08 the paid test goes through, the other one still waits', t = 'ok' and t2 like '%بانتظار السداد%', t));
  at := '09 screens';
  v := pg_temp.rpc(desk, 'check', jsonb_build_object('visit_id', va)); w := pg_temp.rpc(head_, 'check', jsonb_build_object('visit_id', va));
  res := res || jsonb_build_array(jsonb_build_array('09 the screens: reception may collect and record an emergency, the head nurse sees the state only; no amount in the answer', (v->>'can_collect')::boolean and (v->>'can_emergency')::boolean and not (w->>'can_collect')::boolean and not (w->>'can_emergency')::boolean
    and v::text !~ '(price|amount|due)', concat_ws(' / ', v->>'error', w->>'error', v->>'can_collect', w->>'can_collect', w->>'can_emergency')));
  at := '10 emergency';
  v := pg_temp.rpc(head_, 'emergency', jsonb_build_object('order_ids', jsonb_build_array(o_xr), 'decided_by', 'تجربة')); w := pg_temp.rpc(desk, 'emergency', jsonb_build_object('order_ids', jsonb_build_array(o_xr), 'decided_by', 'تجربة'));
  t := pg_temp.done(o_xr);
  res := res || jsonb_build_array(jsonb_build_array('10 «حالة طارئة»: the head nurse refused, reception records it, the service goes through', v ? 'error' and not w ? 'error' and t = 'ok', concat_ws(' / ', w->>'error', t)));
  at := '11 list';
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) select ws, x.patient_id, va, o_xr, 'service', 300, 'تجربة يتلغي' from clinic_reception.visits x where x.id = va;
  v := pg_temp.rpc(gm, 'emergencies', jsonb_build_object('branch_id', br)); w := pg_temp.rpc(desk, 'emergencies', jsonb_build_object('branch_id', br));
  res := res || jsonb_build_array(jsonb_build_array('11 the manager''s list of his branch has it while it is unpaid; another branch is refused; reception has no list', (v->>'count')::int = 1 and v->'branch'->>'id' = br::text and w ? 'error'
    and pg_temp.rpc(gm, 'emergencies', jsonb_build_object('branch_id', u)) ? 'error', concat_ws(' / ', v->>'error', v->>'count')));
  at := '12 turn';
  -- the server makes the queue entry of a booking by itself, and «بدء الكشف» is one function for every screen: reception, today's work, the doctor
  select x.appointment_id into aqb from clinic_reception.visits x where x.id = vb; select x.appointment_id into aqc from clinic_reception.visits x where x.id = vc;
  select count(*) into n from clinic_reception.queue_entries where appointment_id in (aqb, aqc) and status = 'waiting';
  t := pg_temp.press(desk, format('select public.clinic_reception_journey_command(%L, ''consultation_start'', jsonb_build_object(''appointment_id'', %L::uuid), gen_random_uuid())', ws, aqb));
  res := res || jsonb_build_array(jsonb_build_array('12 «بدء الكشف» of a turn that is only an unpaid test is refused, and the turn stays waiting', n = 2 and t like '%لا يمكن بدء الفحص قبل السداد%' and (select status from clinic_reception.queue_entries where appointment_id = aqb) = 'waiting', n || ' entries / ' || t));
  at := '19 another turn';
  -- the turn is called or held first, then started: the same answer
  update clinic_reception.queue_entries set status = 'called' where appointment_id = aqb; get diagnostics n = row_count; t := pg_temp.press(desk, format('select public.clinic_reception_journey_command(%L, ''consultation_start'', jsonb_build_object(''appointment_id'', %L::uuid), gen_random_uuid())', ws, aqb));
  update clinic_reception.queue_entries set status = 'on_hold' where appointment_id = aqb; t2 := pg_temp.press(head_, format('select public.clinic_reception_journey_command(%L, ''consultation_start'', jsonb_build_object(''appointment_id'', %L::uuid), gen_random_uuid())', ws, aqb));
  res := res || jsonb_build_array(jsonb_build_array('19 called first, or put on hold first and started by nursing: refused too', n = 1 and t like '%قبل السداد%' and t2 like '%قبل السداد%', t || ' / ' || t2));
  at := '20 lab room';
  insert into clinic_reception.rooms(workspace_id, label, kind) values (ws, 'غرفة تجربة ' || left(gen_random_uuid()::text, 8), 'lab') returning id into room;
  insert into clinic_reception.dept_tickets(workspace_id, room_id, ticket_date, ticket_no, appointment_id, created_by) values (ws, room, (now() at time zone 'Africa/Cairo')::date, 9999, aqb, desk) returning id into tick;
  t := pg_temp.press(desk, format('select public.clinic_reception_queue(%L, ''dept_start'', jsonb_build_object(''id'', %L::uuid))', ws, tick));
  res := res || jsonb_build_array(jsonb_build_array('20 «بدء» on the screen of the laboratory room is refused, and the number stays waiting', t like '%قبل السداد%' and (select status from clinic_reception.dept_tickets where id = tick) = 'waiting', t));
  at := '21 after payment';
  -- the same two buttons after the money is taken: they start, so the refusals above came from the rule and not from the test
  t := pg_temp.press(desk, format('select public.clinic_reception_journey_command(%L, ''consultation_start'', jsonb_build_object(''appointment_id'', %L::uuid), gen_random_uuid())', ws, aqc));
  insert into clinic_reception.pre_service_holds(workspace_id, branch_id, patient_id, visit_id, amount, taken_by, holder_id, token, created_at) select ws, br, x.patient_id, vc, clinic_reception.order_patient_estimate(o_c), desk, desk, gen_random_uuid(), now() + interval '1 minute' from clinic_reception.visits x where x.id = vc;
  update clinic_reception.dept_tickets set appointment_id = aqc where id = tick;
  t2 := pg_temp.press(desk, format('select public.clinic_reception_journey_command(%L, ''consultation_start'', jsonb_build_object(''appointment_id'', %L::uuid), gen_random_uuid())', ws, aqc)); t3 := pg_temp.press(desk, format('select public.clinic_reception_queue(%L, ''dept_start'', jsonb_build_object(''id'', %L::uuid))', ws, tick));
  res := res || jsonb_build_array(jsonb_build_array('21 before payment refused, after it both buttons start', t like '%قبل السداد%' and t2 = 'ok' and t3 = 'ok' and (select status from clinic_reception.queue_entries where appointment_id = aqc) = 'in_service' and (select status from clinic_reception.dept_tickets where id = tick) = 'in_service', concat_ws(' / ', t, t2, t3)));
  at := '15 options';
  v := pg_temp.rpc(own, 'setting', jsonb_build_object('branch_id', br));
  res := res || jsonb_build_array(jsonb_build_array('15 the options start careful: nothing collected after the examination, «على حساب الموظف» is not paid before its approval, reception alone records an emergency', v->'more' = '{"after": [], "debt": false, "night": "desk", "from": "00:00", "to": "08:00"}'::jsonb, concat_ws(' / ', v->>'error', v->>'more')));
  at := '16 night';
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (ws, vb, xr.id, prov, 300, to_jsonb(xr), desk) returning id into o_xr;
  w := pg_temp.rpc(own, 'setting_save', jsonb_build_object('branch_id', br, 'scope', 'tests', 'more', jsonb_build_object('night', 'head_nursing', 'from', to_char((now() at time zone 'Africa/Cairo') - interval '1 hour', 'HH24:MI'), 'to', to_char((now() at time zone 'Africa/Cairo') + interval '1 hour', 'HH24:MI'))));
  v := pg_temp.rpc(head_, 'emergency', jsonb_build_object('order_ids', jsonb_build_array(o_xr), 'decided_by', 'تجربة'));
  res := res || jsonb_build_array(jsonb_build_array('16 with the night option on and inside its hours the head nurse records it too', not v ? 'error' and clinic_reception.pay_first_state(o_xr) = 'emergency', concat_ws(' / ', w->>'error', v->>'error')));
  at := '17 after the examination';
  w := pg_temp.rpc(own, 'setting_save', jsonb_build_object('branch_id', br, 'scope', 'tests', 'more', jsonb_build_object('after', jsonb_build_array(lab.department))));
  t := clinic_reception.pay_first_state(o_b); w := pg_temp.rpc(own, 'setting_save', jsonb_build_object('branch_id', br, 'scope', 'tests', 'more', jsonb_build_object('after', '[]'::jsonb)));
  update clinic_reception.visits set opened_at = clock_timestamp() + interval '1 second' where id = vb;
  res := res || jsonb_build_array(jsonb_build_array('17 a department marked «بعد الكشف» does not wait; unmarked, it waits again', t = 'after_exam' and clinic_reception.pay_first_state(o_b) = 'unpaid', concat_ws(' / ', w->>'error', t)));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z->>0, coalesce((z->>1)::boolean, false), z->>2 from jsonb_array_elements(res) z;
end $$;

-- the rollback file on top: only throwaway rows exist, so they are cleared first
do $$ begin delete from clinic_reception.pay_first_emergencies; update clinic_reception.pay_first_settings set scope = 'off'; end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.pay_first_settings') is null then raise exception 'الملف ده مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.pay_first_settings where scope <> 'off') then raise exception 'اقفل «السداد قبل الفحص» في كل الفروع الأول'; end if;
  if exists (select 1 from clinic_reception.pay_first_emergencies) then raise exception 'فيه حالات طارئة متسجلة: قفل الإعداد كفاية، والسجل يفضل موجود'; end if;
end $$;
drop trigger pay_first_gate on clinic_reception.orders;
drop trigger pay_first_start on clinic_reception.queue_entries;
drop trigger pay_first_start on clinic_reception.dept_tickets;
drop function public.clinic_reception_pay_first(text, jsonb);
drop function clinic_reception.pay_first_gate();
drop function clinic_reception.pay_first_start();
drop function clinic_reception.pay_first_state(uuid);
drop function clinic_reception.pay_first_paid(uuid);
drop function clinic_reception.pay_first_kind(text);
drop function clinic_reception.pay_first_open_account(uuid);
drop function clinic_reception.pay_first_may_record(uuid);
drop function clinic_reception.pay_first_more(uuid);
drop table clinic_reception.pay_first_emergencies;
drop table clinic_reception.pay_first_log;
drop table clinic_reception.pay_first_settings;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '13 the rollback leaves every function and trigger exactly as it was', count(*) = 0, count(*) || ' differ' from pg_temp.defs() x full join _defs y on y.sig = x.sig where x.d is distinct from y.d;
insert into _r(step, ok, detail) select '18 entries, receipts and every open drawer are as they were', pg_temp.money() = m, '' from _money;
insert into _r(step, ok, detail) select '14 under 60 seconds', extract(epoch from clock_timestamp() - now()) < 60, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s';
select case when ok then 'PASS' else 'FAIL' end as result, step, detail from _r order by ok, n;
rollback;
