-- Live dry-run of 20261214240000_business_date — ONE transaction ending in ROLLBACK (nothing kept, no money moves, no message sent).
-- Ids are read as postgres BEFORE the body; throwaway ledger rows are inserted straight into clinic_reception.journal /
-- clinic_finance.entries (explicit columns, the stamp triggers decide the date) on a real live workspace + a provider with a
-- doctor_key; one throwaway approved period payout (under replica, explicit branch) settles that doctor through today − 3.
-- Every expected day is derived from the system's own functions (business_day, periods, doctor_settled_through).
-- RPCs are called with the real JWT of a financial manager / super admin / plain reception member (role authenticated).
-- Output: one table + «999 all checks» (exactly 20 checks). Ids / counts / days only.
begin;
set local statement_timeout = '180s';
create temp table bd_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table bd_ctx(k text primary key, v text) on commit drop;
create function pg_temp.bd_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
do $pre$
declare fm uuid; fmu uuid; sa uuid; sau uuid; rxu uuid; ws uuid; pr uuid; dk text; br uuid; n bigint; closed date;
begin
  select a.id, a.user_id into fm, fmu from public.admins a where a.active and a.role = 'financial_manager' and a.user_id is not null order by a.created_at limit 1;
  select a.id, a.user_id into sa, sau from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1;
  select a.user_id into rxu from public.admins a where a.active and a.role = 'reception' and a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
   order by a.created_at limit 1;
  select p.id, p.workspace_id, btrim(p.doctor_key), coalesce(w.branch_id, public.default_branch_id()) into pr, ws, dk, br
    from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id
   where w.mode = 'live' and p.active and nullif(btrim(p.doctor_key), '') is not null order by p.name limit 1;
  closed := (select max(closed_through) from clinic_finance.periods);
  select count(*) into n from clinic_finance.entries e where e.business_date is distinct from clinic_reception.business_day(e.created_at)
     and (closed is null or (e.business_date > closed and clinic_reception.business_day(e.created_at) > closed));
  insert into bd_ctx values ('fm', fm::text), ('fmu', fmu::text), ('sa', sa::text), ('sau', sau::text), ('rxu', rxu::text), ('ws', ws::text),
    ('pr', pr::text), ('dk', dk), ('br', br::text), ('redate', n::text), ('closed', closed::text);
end $pre$;
select k, case when k in ('redate', 'closed') then v else left(v, 8) end v from bd_ctx order by k;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.business_day(timestamptz)') is null then raise exception 'طبّق 20261127340000 (يوم العمل) الأول'; end if;
  if to_regclass('clinic_finance.periods') is null or to_regclass('clinic_finance.desk_payout_rx') is null or to_regclass('clinic_finance.doctor_payout_invoices') is null
     or to_regprocedure('public.default_branch_id()') is null then raise exception 'مكونات الحسابات / صرف الأطباء غير موجودة'; end if;
  if not exists (select 1 from pg_attribute where attrelid = 'clinic_finance.entries'::regclass and attname = 'business_date' and not attisdropped)
     or not exists (select 1 from pg_attribute where attrelid = 'clinic_finance.entries'::regclass and attname = 'branch_id' and not attisdropped)
     or not exists (select 1 from pg_attribute where attrelid = 'clinic_finance.doctor_payouts'::regclass and attname = 'branch_id' and not attisdropped)
     or not exists (select 1 from pg_attribute where attrelid = 'clinic_reception.workspaces'::regclass and attname = 'branch_id' and not attisdropped) then
    raise exception 'أعمدة business_date / branch_id غير موجودة'; end if;
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.doctor_dues(text,date,date)') is null
     or to_regprocedure('public.report_orders(date,date,uuid)') is null or to_regprocedure('public.report_doctor_dues(date,date,uuid,uuid)') is null
     or to_regprocedure('public.report_doctor_dues_before_balances(date,date,uuid,uuid)') is null then
    raise exception 'حساب الطبيب / مركز التقارير غير موجود'; end if;
  if to_regclass('clinic_finance.business_date_settings') is not null or exists (select 1 from pg_attribute where attrelid = 'clinic_reception.journal'::regclass and attname = 'business_date' and not attisdropped) then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.business_date_saved_defs(sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.business_date_saved_defs enable row level security;
revoke all on clinic_finance.business_date_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the setting + the notes
create table clinic_finance.business_date_settings(
  id boolean primary key default true check (id),
  locked_day_mode text not null default 'post_today' check (locked_day_mode in ('post_today', 'refuse')),
  max_back_days integer not null default 7 check (max_back_days between 0 and 31),
  applied_at timestamptz not null default now(),
  updated_by uuid references public.admins(id), updated_at timestamptz, reason text);
insert into clinic_finance.business_date_settings(id) values (true);
alter table clinic_finance.business_date_settings enable row level security;
revoke all on clinic_finance.business_date_settings from public, anon, authenticated;

create table clinic_finance.business_date_exceptions(
  id bigint generated always as identity primary key,
  entry_id uuid not null,
  ledger text not null check (ledger in ('reception', 'finance')),
  source text not null, description text,
  wanted_day date not null, used_day date not null,
  reason text not null check (reason in ('future', 'too_old', 'locked', 'after_settlement', 'locked_default')),
  doctor_key text, provider_id uuid, visit_id uuid, branch_id uuid,
  created_by uuid, at timestamptz not null default now());
create index business_date_exceptions_at on clinic_finance.business_date_exceptions(at desc);
create index business_date_exceptions_doctor on clinic_finance.business_date_exceptions(doctor_key, used_day) where reason = 'after_settlement';
alter table clinic_finance.business_date_exceptions enable row level security;
revoke all on clinic_finance.business_date_exceptions from public, anon, authenticated;

create table clinic_finance.business_date_backfill(entry_id uuid primary key, old_date date not null, new_date date not null);
alter table clinic_finance.business_date_backfill enable row level security;
revoke all on clinic_finance.business_date_backfill from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 1. columns + back-fill
alter table clinic_reception.journal add column business_date date;
do $$
declare m timestamptz; k bigint; n bigint := 0;
begin
  for m in select distinct date_trunc('month', created_at) from clinic_reception.journal order by 1 loop
    update clinic_reception.journal set business_date = clinic_reception.business_day(created_at)
     where created_at >= m and created_at < m + interval '1 month' and business_date is null;
    get diagnostics k = row_count; n := n + k;
  end loop;
  update clinic_reception.journal set business_date = clinic_reception.business_day(created_at) where business_date is null;
  raise notice 'business_date: % reception journal rows back-filled', n;
end $$;
alter table clinic_reception.journal alter column business_date set default clinic_reception.business_day(now());
alter table clinic_reception.journal alter column business_date set not null;
create index reception_journal_business_date on clinic_reception.journal(workspace_id, business_date);
create index reception_journal_after_settlement on clinic_reception.journal((dimensions->>'invoice_id')) where dimensions ? 'after_settlement';

do $$
declare closed date := (select max(closed_through) from clinic_finance.periods); k bigint;
begin
  insert into clinic_finance.business_date_backfill(entry_id, old_date, new_date)
  select e.id, e.business_date, clinic_reception.business_day(e.created_at) from clinic_finance.entries e
   where e.business_date is distinct from clinic_reception.business_day(e.created_at)
     and (closed is null or (e.business_date > closed and clinic_reception.business_day(e.created_at) > closed));
  update clinic_finance.entries e set business_date = b.new_date from clinic_finance.business_date_backfill b where b.entry_id = e.id;
  get diagnostics k = row_count;
  raise notice 'business_date: % finance entries re-dated (closed through %)', k, closed;
end $$;

-- ------------------------------------------------------------------------------------------------ 2. helpers
create function clinic_finance.uuid_or_null(p text) returns uuid language sql immutable as $$
  select case when p ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p::uuid end $$;

-- every journal source that moves a doctor's / nurse's fee (5111 ↔ 2120 / 1194), reception and finance
create function clinic_finance.is_doctor_fee_source(p_source text) returns boolean language sql immutable as $$
  select coalesce(p_source = any(array['doctor_fee', 'referral_fee', 'referral_restore', 'referral_reversal', 'home_nurse_fee', 'home_nurse_adjust',
    'home_unit_nurse_fee', 'home_unit_nurse_adjust', 'home_unit_nurse_paid', 'doctor_contractual', 'doctor_credit_note', 'service_void_doctor',
    'package_price_diff_fee', 'doctor_fee_reroute_in', 'doctor_fee_reroute_out', 'doctor_fee_reroute_paid', 'approval_doctor_fee',
    'approval_doctor_fee_up', 'visit_edit_fee_in', 'visit_edit_fee_out', 'visit_edit_fee_paid', 'doctor_accrual']), false) $$;

-- the last WORK day a doctor is already settled through (in a branch, or any branch): the latest work day of a case covered by a payout
-- request that is pending or approved (desk_payout_rx: the visit's arrival day; doctor_payout_invoices: the finance invoice's day), and
-- for an old period payout with no case rows, the end of its period (never after the day it was made). A rejected payout settles nothing.
create function clinic_finance.doctor_settled_through(p_doctor_key text, p_branch uuid default null) returns date
language sql stable security definer set search_path = pg_catalog, public as $$
  select max(d) from (
    select clinic_reception.business_day(coalesce(v.opened_at, i.created_at)) d
      from clinic_finance.desk_payout_rx x
      join clinic_finance.doctor_payouts q on q.id = x.payout_id and q.status in ('pending', 'approved') and (p_branch is null or q.branch_id = p_branch)
      join clinic_reception.invoices i on i.id = x.rx_invoice_id
      left join clinic_reception.visits v on v.id = i.visit_id
     where x.doctor_key = p_doctor_key
    union all
    select clinic_reception.business_day(i.created_at)
      from clinic_finance.doctor_payout_invoices x
      join clinic_finance.doctor_payouts q on q.id = x.payout_id and q.status in ('pending', 'approved') and (p_branch is null or q.branch_id = p_branch)
      join clinic_finance.invoices i on i.id = x.invoice_id
     where x.doctor_key = p_doctor_key
    union all
    select least(q.period_to, clinic_reception.business_day(q.created_at))
      from clinic_finance.doctor_payouts q
     where q.doctor_key = p_doctor_key and q.status in ('pending', 'approved') and (p_branch is null or q.branch_id = p_branch)
       and not exists (select 1 from clinic_finance.desk_payout_rx x where x.payout_id = q.id)
       and not exists (select 1 from clinic_finance.doctor_payout_invoices x where x.payout_id = q.id)) z
$$;

-- revenue / fee day of a service: the visit's arrival work day while it is at most max_back_days before the day it was done, else that day
create function clinic_finance.work_day(p_opened timestamptz, p_done timestamptz) returns date
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_opened is not null and p_done is not null
               and clinic_reception.business_day(p_done) - clinic_reception.business_day(p_opened)
                   between 0 and coalesce((select max_back_days from clinic_finance.business_date_settings where id), 7)
              then clinic_reception.business_day(p_opened)
              else clinic_reception.business_day(coalesce(p_done, p_opened, now())) end $$;

-- the one decision (both ledgers)
create function clinic_finance.business_date_pick(p_ledger text, p_entry uuid, p_source text, p_description text, p_doctor_key text,
  p_branch uuid, p_provider uuid, p_visit uuid, p_log boolean, out used_day date, out wanted_day date, out after_settlement boolean)
language plpgsql security definer set search_path = pg_catalog, public as $$
declare raw text := nullif(btrim(coalesce(current_setting('clinic_finance.posting_day', true), '')), '');
  today date := clinic_reception.business_day(now()); cal date := (now() at time zone 'Africa/Cairo')::date;
  closed date := (select max(closed_through) from clinic_finance.periods);
  st clinic_finance.business_date_settings%rowtype; why text; settled date;
begin
  after_settlement := false;
  select * into st from clinic_finance.business_date_settings where id;
  if raw is not null then begin wanted_day := raw::date; exception when others then wanted_day := null; end; end if;
  if wanted_day is null then
    used_day := today;
    if closed is not null and today <= closed and cal > closed then used_day := cal; wanted_day := today; why := 'locked_default'; end if;
  elsif wanted_day > today then
    used_day := today; why := 'future';
  elsif wanted_day < today - coalesce(st.max_back_days, 7) then
    used_day := today; why := 'too_old';
  else
    if wanted_day < today and p_doctor_key is not null and clinic_finance.is_doctor_fee_source(p_source) then
      settled := clinic_finance.doctor_settled_through(p_doctor_key, p_branch);
      if settled is not null and settled >= wanted_day then used_day := today; why := 'after_settlement'; after_settlement := true; end if;
    end if;
    if why is null and closed is not null and wanted_day <= closed then
      if coalesce(st.locked_day_mode, 'post_today') = 'refuse' then
        raise exception 'يوم الشغل % مقفول في الحسابات (اتقفل لحد %) — القيد مش هيتسجّل على يوم تاني؛ كلّم المدير المالي', wanted_day, closed;
      end if;
      used_day := today; why := 'locked';
    end if;
    if why is null then used_day := wanted_day; end if;
  end if;
  if why is not null and why <> 'locked_default' and closed is not null and used_day <= closed and cal > closed then used_day := cal; end if;
  if why is not null and p_log then
    insert into clinic_finance.business_date_exceptions(entry_id, ledger, source, description, wanted_day, used_day, reason, doctor_key, provider_id, visit_id, branch_id, created_by)
    values (p_entry, p_ledger, p_source, left(p_description, 300), wanted_day, used_day, why, p_doctor_key, p_provider, p_visit, p_branch, public.my_admin_id());
  end if;
end $$;

create function clinic_reception.stamp_business_date() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare pid uuid := clinic_finance.uuid_or_null(new.dimensions->>'provider_id'); vid uuid := clinic_finance.uuid_or_null(new.dimensions->>'visit_id');
  dk text; br uuid; live boolean; r record;
begin
  select w.mode = 'live', w.branch_id into live, br from clinic_reception.workspaces w where w.id = new.workspace_id;
  br := coalesce(br, public.default_branch_id());
  if pid is not null and clinic_finance.is_doctor_fee_source(new.source) then
    select nullif(btrim(p.doctor_key), '') into dk from clinic_reception.providers p where p.id = pid;
  end if;
  select * into r from clinic_finance.business_date_pick('reception', new.id, new.source, new.description, dk, br, pid, vid, coalesce(live, false));
  new.business_date := r.used_day;
  if r.after_settlement then
    new.dimensions := coalesce(new.dimensions, '{}'::jsonb) || jsonb_build_object('after_settlement', true, 'work_day', r.wanted_day);
  end if;
  return new;
end $$;

create function clinic_finance.stamp_business_date() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare j date;
begin
  if new.source like 'reception\_%' then
    select x.business_date into j from clinic_reception.journal x where x.id = new.source_id;
    if j is not null then new.business_date := j; return new; end if;
  end if;
  new.business_date := (clinic_finance.business_date_pick('finance', new.id, new.source, new.description, null, new.branch_id, null, null, true)).used_day;
  return new;
end $$;

create trigger ab_stamp_business_date before insert on clinic_reception.journal for each row execute function clinic_reception.stamp_business_date();
create trigger ab_stamp_business_date before insert on clinic_finance.entries for each row execute function clinic_finance.stamp_business_date();

-- ------------------------------------------------------------------------------------------------ 3. the doctor statement / dues flag
create function clinic_finance.after_settlement_cases(p_doctor_key text, p_from date, p_to date, p_branch uuid default null) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('entry_id', x.entry_id, 'invoice_id', j.dimensions->>'invoice_id', 'visit_id', x.visit_id,
           'source', x.source, 'description', x.description, 'work_day', x.wanted_day, 'used_day', x.used_day,
           'fee', coalesce((select sum(l.credit - l.debit) from clinic_reception.journal_lines l where l.entry_id = x.entry_id and l.account = '2120'), 0),
           'label', 'حالة بعد التسوية — يوم ' || to_char(x.wanted_day, 'YYYY-MM-DD')) order by x.used_day, x.at), '[]'::jsonb)
    from clinic_finance.business_date_exceptions x
    left join clinic_reception.journal j on j.id = x.entry_id
   where x.reason = 'after_settlement' and x.ledger = 'reception' and x.doctor_key = p_doctor_key
     and x.used_day between p_from and p_to and (p_branch is null or x.branch_id = p_branch)
$$;

create function clinic_finance.mark_after_settlement(p_list jsonb) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when jsonb_typeof(p_list) is distinct from 'array' then p_list else coalesce((
    select jsonb_agg(case when jsonb_typeof(e) = 'object' and m.wd is not null
                          then e || jsonb_build_object('after_settlement', true, 'settled_work_day', m.wd,
                                                       'after_settlement_label', 'حالة بعد التسوية — يوم ' || m.wd)
                          else e end order by n)
      from jsonb_array_elements(p_list) with ordinality t(e, n)
      left join lateral (select min(j.dimensions->>'work_day') wd from clinic_reception.journal j
                          where jsonb_typeof(e) = 'object' and j.dimensions ? 'after_settlement' and j.dimensions->>'invoice_id' = e->>'invoice_id'
                            and (j.dimensions->>'after_settlement')::boolean) m on true), '[]'::jsonb) end
$$;

alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_business_date;
alter function public.doctor_payout_before_business_date(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.doctor_payout_before_business_date(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- business_date wrapper (20261214240000)
declare out jsonb; k text; br uuid; t date := clinic_reception.business_day(now());
begin
  out := clinic_finance.doctor_payout_before_business_date(p_action, p_payload, p_token);   -- every check and answer as before
  if p_action = 'detail' and jsonb_typeof(out) = 'object' then
    select nullif(btrim(pr.doctor_key), ''), w.branch_id into k, br from clinic_reception.providers pr left join clinic_reception.workspaces w on w.id = pr.workspace_id
     where pr.id = clinic_finance.uuid_or_null(p_payload->>'provider_id');
    if jsonb_typeof(out->'invoices') = 'array' then out := jsonb_set(out, '{invoices}', clinic_finance.mark_after_settlement(out->'invoices')); end if;
    out := out || jsonb_build_object('after_settlement_cases', case when k is null then '[]'::jsonb
             else clinic_finance.after_settlement_cases(k, t - 60, t, coalesce(br, public.default_branch_id())) end);
  end if;
  return out;
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

alter function clinic_finance.doctor_dues(text, date, date) rename to doctor_dues_before_business_date;
revoke all on function clinic_finance.doctor_dues_before_business_date(text, date, date) from public, anon, authenticated;
create function clinic_finance.doctor_dues(p_doctor text, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- business_date wrapper (20261214240000)
declare d jsonb; t date := clinic_reception.business_day(now()); br uuid := clinic_finance.uuid_or_null(current_setting('ssmpd.doctor_branch', true));
begin
  d := clinic_finance.doctor_dues_before_business_date(p_doctor, p_from, p_to);   -- access check + every line and amount as before
  if jsonb_typeof(d) is distinct from 'object' then return d; end if;
  if jsonb_typeof(d->'invoices') = 'array' then d := jsonb_set(d, '{invoices}', clinic_finance.mark_after_settlement(d->'invoices')); end if;
  return d || jsonb_build_object('after_settlement_cases', clinic_finance.after_settlement_cases(p_doctor,
    coalesce(p_from, date_trunc('month', t)::date), coalesce(p_to, t), br));
end $$;
revoke all on function clinic_finance.doctor_dues(text, date, date) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 4. reports on the work day
do $$
declare r record; d text; p text; i int; n int;
begin
  for r in select * from (values
      ('public.report_orders(date,date,uuid)',
       array[$a$(coalesce(o.completed_at, o.created_at) at time zone 'Africa/Cairo')::date$a$],
       array[$b$clinic_finance.work_day(v.opened_at, coalesce(o.completed_at, o.created_at))$b$], array[2]),
      ('public.report_doctor_dues_before_balances(date,date,uuid,uuid)',
       array[$a$(j.created_at at time zone 'Africa/Cairo')::date$a$], array[$b$j.business_date$b$], array[2]),
      ('public.report_doctor_dues(date,date,uuid,uuid)',
       array[$a$(j.created_at at time zone 'Africa/Cairo')::date > p_to$a$], array[$b$j.business_date > p_to$b$], array[1])
    ) t(sig, olds, news, counts) loop
    d := pg_get_functiondef(r.sig::regprocedure);
    insert into clinic_finance.business_date_saved_defs(sig, def) values (r.sig, d);
    p := d;
    for i in 1 .. array_length(r.olds, 1) loop
      n := (length(p) - length(replace(p, r.olds[i], ''))) / length(r.olds[i]);
      if n <> r.counts[i] then raise exception '% anchor % found % times (expected %, md5 %)', r.sig, i, n, r.counts[i], md5(d); end if;
      p := replace(p, r.olds[i], r.news[i]);
    end loop;
    execute p;
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ 5. the owner list «قيود بتاريخ مختلف»
create function public.clinic_finance_business_date(p_action text default 'list', p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); sa boolean; fm boolean; f date; t date; m text; why text; st clinic_finance.business_date_settings%rowtype;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  sa := public.has_role('super_admin'); fm := public.has_role('financial_manager');
  if not (sa or fm) then raise exception 'قايمة «قيود بتاريخ مختلف» للمالك والمدير المالي بس' using errcode = '42501'; end if;
  select * into st from clinic_finance.business_date_settings where id;
  if coalesce(p_action, 'list') = 'list' then
    begin
      f := nullif(p_payload->>'from', '')::date; t := nullif(p_payload->>'to', '')::date;
    exception when others then raise exception 'راجع التاريخ'; end;
    t := coalesce(t, clinic_reception.business_day(now())); f := coalesce(f, t - 30);
    if f > t or t - f > 366 then raise exception 'راجع الفترة'; end if;
    return jsonb_build_object('today', clinic_reception.business_day(now()), 'from', f, 'to', t,
      'settings', jsonb_build_object('locked_day_mode', st.locked_day_mode, 'max_back_days', st.max_back_days, 'can_set', sa,
                                     'updated_at', st.updated_at, 'reason', st.reason),
      'rows', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'at', x.at, 'entry_id', x.entry_id, 'ledger', x.ledger, 'source', x.source,
          'description', x.description, 'wanted_day', x.wanted_day, 'used_day', x.used_day, 'reason', x.reason,
          'label', case x.reason when 'future' then 'يوم الشغل في المستقبل — اتسجّل على النهارده'
                                 when 'too_old' then 'أقدم من ' || st.max_back_days || ' أيام — اتسجّل على النهارده'
                                 when 'locked' then 'اليوم مقفول في الحسابات — اتسجّل على النهارده'
                                 when 'after_settlement' then 'حالة بعد التسوية — يوم ' || to_char(x.wanted_day, 'YYYY-MM-DD')
                                 else 'يوم الشغل مقفول — اتسجّل على تاريخ النهارده' end,
          'doctor', (select p.name from clinic_reception.providers p where p.id = x.provider_id),
          'branch', (select b.name from public.inventory_branches b where b.id = x.branch_id),
          'amount', case x.ledger when 'reception' then (select coalesce(sum(l.debit), 0) from clinic_reception.journal_lines l where l.entry_id = x.entry_id)
                                  else (select coalesce(sum(l.debit), 0) from clinic_finance.lines l where l.entry_id = x.entry_id) end)
          order by x.at desc, x.id desc)
        from (select * from clinic_finance.business_date_exceptions e
               where (e.at at time zone 'Africa/Cairo')::date between f and t order by e.at desc, e.id desc limit 500) x), '[]'::jsonb));
  elsif p_action = 'set_mode' then
    if not sa then raise exception 'تغيير الإعداد ده للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
    m := p_payload->>'locked_day_mode';
    if m is null or m not in ('post_today', 'refuse') then raise exception 'اختار: يتسجّل على النهارده أو يترفض'; end if;
    why := btrim(coalesce(p_payload->>'reason', ''));
    if length(why) < 3 then raise exception 'اكتب سبب التغيير'; end if;
    update clinic_finance.business_date_settings set locked_day_mode = m, updated_by = me, updated_at = now(), reason = left(why, 300) where id;
    return jsonb_build_object('locked_day_mode', m, 'changed', m is distinct from st.locked_day_mode);
  end if;
  raise exception 'إجراء غير معروف';
end $$;

revoke all on function clinic_finance.uuid_or_null(text), clinic_finance.is_doctor_fee_source(text), clinic_finance.doctor_settled_through(text, uuid),
  clinic_finance.work_day(timestamptz, timestamptz),
  clinic_finance.business_date_pick(text, uuid, text, text, text, uuid, uuid, uuid, boolean), clinic_reception.stamp_business_date(),
  clinic_finance.stamp_business_date(), clinic_finance.after_settlement_cases(text, date, date, uuid), clinic_finance.mark_after_settlement(jsonb)
  from public, anon, authenticated;
revoke all on function public.clinic_finance_business_date(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_business_date(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare c jsonb := (select jsonb_object_agg(k, v) from bd_ctx);
  fm uuid := (c->>'fm')::uuid; fmu uuid := (c->>'fmu')::uuid; sau uuid := (c->>'sau')::uuid; rxu uuid := (c->>'rxu')::uuid;
  ws uuid := (c->>'ws')::uuid; pr uuid := (c->>'pr')::uuid; dk text := c->>'dk'; br uuid := (c->>'br')::uuid;
  today date := clinic_reception.business_day(now()); closed date; exp date; got date; settled date; err text; r jsonb; ok boolean;
  j0 uuid; j2 uuid; jf uuid; jo uuid; jl uuid; fee uuid; fee2 uuid; e1 uuid; e2 uuid; dims jsonb; nn int; nr int; ids uuid[] := '{}';
begin
  -- 01 / 02 / 03 back-fill + saved texts
  insert into bd_res(chk, ok, detail) select '01 journal.business_date NOT NULL = business_day(created_at) on every row',
    count(*) filter (where business_date is null or business_date <> clinic_reception.business_day(created_at)) = 0,
    count(*) || ' rows, ' || count(*) filter (where business_date is null or business_date <> clinic_reception.business_day(created_at)) || ' off'
    from clinic_reception.journal;
  closed := (select max(closed_through) from clinic_finance.periods);
  insert into bd_res(chk, ok, detail) select '02 finance entries re-dated = the expected count, none off outside closed periods',
    (select count(*) from clinic_finance.business_date_backfill) = (c->>'redate')::bigint and count(*) = 0,
    (select count(*) from clinic_finance.business_date_backfill) || ' re-dated / expected ' || (c->>'redate') || ', off ' || count(*)
    from clinic_finance.entries e where e.business_date <> clinic_reception.business_day(e.created_at)
     and (closed is null or (e.business_date > closed and clinic_reception.business_day(e.created_at) > closed));
  insert into bd_res(chk, ok, detail) select '03 3 report texts saved and patched',
    count(*) = 3 and position('clinic_finance.work_day(v.opened_at' in pg_get_functiondef('public.report_orders(date,date,uuid)'::regprocedure)) > 0
      and position('j.business_date between p_from and p_to' in pg_get_functiondef('public.report_doctor_dues_before_balances(date,date,uuid,uuid)'::regprocedure)) > 0
      and position('j.business_date > p_to' in pg_get_functiondef('public.report_doctor_dues(date,date,uuid,uuid)'::regprocedure)) > 0,
    count(*) || ' saved' from clinic_finance.business_date_saved_defs;
  if ws is null or fm is null then insert into bd_res(chk, ok, detail) values ('04 fixtures (live workspace + doctor provider + FM)', false, 'missing'); return; end if;

  -- 04 no posting_day
  insert into clinic_reception.journal(workspace_id, source, source_id, description, actor_id) values (ws, 'service', gen_random_uuid(), 'تجربة يوم الشغل 04', fm) returning id, business_date into j0, got;
  ids := ids || j0;
  insert into bd_res(chk, ok, detail) values ('04 no posting_day → today, no note', got = today and not exists (select 1 from clinic_finance.business_date_exceptions where entry_id = j0), got::text);
  -- 05 / 06 posting_day today − 2 (expected from the closed periods)
  perform set_config('clinic_finance.posting_day', (today - 2)::text, true);
  exp := case when closed is not null and today - 2 <= closed then today else today - 2 end;
  insert into clinic_reception.journal(workspace_id, source, source_id, description, actor_id) values (ws, 'service', gen_random_uuid(), 'تجربة يوم الشغل 05', fm) returning id, business_date into j2, got;
  ids := ids || j2;
  insert into bd_res(chk, ok, detail) values ('05 posting_day today−2 → ' || exp, got = exp, got::text);
  insert into clinic_finance.entries(source, source_id, description, created_by) values ('reception_service', j2, 'تجربة يوم الشغل 06', fm) returning id, business_date into e1, got;
  ids := ids || e1;
  insert into bd_res(chk, ok, detail) values ('06 the reception mirror copies the journal day', got = exp and not exists (select 1 from clinic_finance.business_date_exceptions where entry_id = e1), got::text);
  -- 07 future / 08 too old
  perform set_config('clinic_finance.posting_day', (today + 1)::text, true);
  insert into clinic_reception.journal(workspace_id, source, source_id, description, actor_id) values (ws, 'service', gen_random_uuid(), 'تجربة يوم الشغل 07', fm) returning id, business_date into jf, got;
  ids := ids || jf;
  insert into bd_res(chk, ok, detail) values ('07 future → today + note future', got = today and exists (select 1 from clinic_finance.business_date_exceptions where entry_id = jf and reason = 'future'), got::text);
  perform set_config('clinic_finance.posting_day', (today - 9)::text, true);
  insert into clinic_reception.journal(workspace_id, source, source_id, description, actor_id) values (ws, 'service', gen_random_uuid(), 'تجربة يوم الشغل 08', fm) returning id, business_date into jo, got;
  ids := ids || jo;
  insert into bd_res(chk, ok, detail) values ('08 older than 7 days → today + note too_old', got = today and exists (select 1 from clinic_finance.business_date_exceptions where entry_id = jo and reason = 'too_old'), got::text);
  -- 09 locked day (close through today − 3 when not closed yet)
  if closed is null or closed < today - 3 then insert into clinic_finance.periods(closed_through, created_by) values (today - 3, fm); end if;
  perform set_config('clinic_finance.posting_day', (today - 4)::text, true);
  insert into clinic_reception.journal(workspace_id, source, source_id, description, actor_id) values (ws, 'service', gen_random_uuid(), 'تجربة يوم الشغل 09', fm) returning id, business_date into jl, got;
  ids := ids || jl;
  insert into bd_res(chk, ok, detail) values ('09 locked day (post_today) → today + note locked', got = today and exists (select 1 from clinic_finance.business_date_exceptions where entry_id = jl and reason = 'locked'), got::text);
  -- 10 refuse
  update clinic_finance.business_date_settings set locked_day_mode = 'refuse' where id; err := null;
  begin insert into clinic_reception.journal(workspace_id, source, source_id, description, actor_id) values (ws, 'service', gen_random_uuid(), 'تجربة يوم الشغل 10', fm);
  exception when others then err := left(sqlerrm, 160); end;
  insert into bd_res(chk, ok, detail) values ('10 refuse mode → a locked day is refused', err like '%مقفول في الحسابات%', coalesce(err, 'accepted?!'));
  -- 11 a throwaway approved period payout settles the doctor through today − 3
  perform set_config('session_replication_role', 'replica', true);
  insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, reference, period_from, period_to, payload, created_by, token, status, branch_id)
  values (dk, 1, 0, 'bank', 'BD-LIVE-TEST', today - 9, today - 3, '{}'::jsonb, fm, gen_random_uuid(), 'approved', br);
  perform set_config('session_replication_role', 'origin', true);
  settled := clinic_finance.doctor_settled_through(dk, br);
  insert into bd_res(chk, ok, detail) values ('11 doctor_settled_through ≥ today−3', settled >= today - 3, coalesce(settled::text, 'null'));
  -- 12 a doctor fee for today − 4 (refuse + locked + settled) → never refused, today + flag + note
  err := null;
  begin insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
    values (ws, 'doctor_fee', gen_random_uuid(), 'تجربة يوم الشغل 12', jsonb_build_object('provider_id', pr), fm) returning id, business_date, dimensions into fee, got, dims;
  exception when others then err := left(sqlerrm, 160); end;
  if fee is not null then ids := ids || fee; insert into clinic_reception.journal_lines(entry_id, account, debit, credit) values (fee, '5111', 10, 0), (fee, '2120', 0, 10); end if;
  insert into bd_res(chk, ok, detail) values ('12 settled doctor fee → today + {after_settlement, work_day} + note, never refused',
    err is null and got = today and (dims->>'after_settlement')::boolean and dims->>'work_day' = (today - 4)::text
      and exists (select 1 from clinic_finance.business_date_exceptions where entry_id = fee and reason = 'after_settlement' and doctor_key = dk),
    coalesce(err, got::text || ' ' || coalesce(dims->>'work_day', '-')));
  update clinic_finance.business_date_settings set locked_day_mode = 'post_today' where id;
  -- 13 a fee for today − 2: on its day unless the doctor is (really) settled through it
  perform set_config('clinic_finance.posting_day', (today - 2)::text, true);
  closed := (select max(closed_through) from clinic_finance.periods);
  exp := case when settled >= today - 2 or (closed is not null and today - 2 <= closed) then today else today - 2 end;
  insert into clinic_reception.journal(workspace_id, source, source_id, description, dimensions, actor_id)
    values (ws, 'doctor_fee', gen_random_uuid(), 'تجربة يوم الشغل 13', jsonb_build_object('provider_id', pr), fm) returning id, business_date into fee2, got;
  ids := ids || fee2;
  insert into bd_res(chk, ok, detail) values ('13 fee for today−2 → ' || exp, got = exp, got::text);
  perform set_config('clinic_finance.posting_day', '', true);
  -- 14 / 15 / 16 the owner RPC
  select count(*) into nn from clinic_finance.business_date_exceptions where entry_id = any(ids);
  perform pg_temp.bd_as(fmu); err := null;
  begin perform set_config('role', 'authenticated', true); r := public.clinic_finance_business_date('list', '{}'::jsonb); perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  select count(*) into nr from jsonb_array_elements(coalesce(r->'rows', '[]'::jsonb)) x where (x->>'entry_id')::uuid = any(ids);
  insert into bd_res(chk, ok, detail) values ('14 FM «قيود بتاريخ مختلف» lists every note of ours (as authenticated)', err is null and nr = nn and nn >= 4 and r->'settings'->>'locked_day_mode' = 'post_today',
    coalesce(err, nr || '/' || nn));
  err := null;
  begin perform set_config('role', 'authenticated', true); r := public.clinic_finance_business_date('set_mode', '{"locked_day_mode":"refuse","reason":"تجربة"}'::jsonb); perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  ok := err like '%السوبر أدمن%';
  if rxu is not null then
    perform pg_temp.bd_as(rxu); err := null;
    begin perform set_config('role', 'authenticated', true); r := public.clinic_finance_business_date('list', '{}'::jsonb); perform set_config('role', 'postgres', true);
    exception when others then err := left(sqlerrm, 160); perform set_config('role', 'postgres', true); end;
    ok := ok and err like '%والمدير المالي بس%';
  end if;
  insert into bd_res(chk, ok, detail) values ('15 FM cannot set the mode; plain reception cannot list', ok, coalesce(err, '-'));
  perform pg_temp.bd_as(sau); err := null;
  begin perform set_config('role', 'authenticated', true); r := public.clinic_finance_business_date('set_mode', '{"locked_day_mode":"refuse","reason":"تجربة الإعداد"}'::jsonb); perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into bd_res(chk, ok, detail) values ('16 super admin sets the mode (reason kept)', err is null and (select locked_day_mode = 'refuse' and updated_by is not null from clinic_finance.business_date_settings where id),
    coalesce(err, r::text));
  update clinic_finance.business_date_settings set locked_day_mode = 'post_today' where id;
  -- 17 the accounting doctor dues carry the case (as FM)
  perform pg_temp.bd_as(fmu); err := null; r := null;
  begin perform set_config('role', 'authenticated', true); r := public.clinic_finance_doctor_dues(dk, today - 7, today); perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into bd_res(chk, ok, detail) values ('17 doctor dues (FM): after_settlement_cases has the fee, work day today−4',
    err is null and exists (select 1 from jsonb_array_elements(coalesce(r->'after_settlement_cases', '[]'::jsonb)) x where (x->>'entry_id')::uuid = fee and x->>'work_day' = (today - 4)::text and (x->>'fee')::numeric = 10),
    coalesce(err, jsonb_array_length(coalesce(r->'after_settlement_cases', '[]'::jsonb))::text));
  -- 18 the doctor dues report (FM) puts the fee on today
  err := null; r := null;
  begin perform set_config('role', 'authenticated', true); r := public.report_doctor_dues(today, today, null, pr); perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into bd_res(chk, ok, detail) values ('18 report_doctor_dues (FM): the fee line on its business_date (today)',
    err is null and exists (select 1 from jsonb_array_elements(coalesce(r->'lines', '[]'::jsonb)) x where x->>'description' = 'تجربة يوم الشغل 12' and x->>'day' = today::text and (x->>'credit')::numeric = 10),
    coalesce(err, jsonb_array_length(coalesce(r->'lines', '[]'::jsonb))::text));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  -- 19 mark_after_settlement on a desk-style case list
  r := clinic_finance.mark_after_settlement(jsonb_build_array(jsonb_build_object('invoice_id', 'none')));
  insert into bd_res(chk, ok, detail) values ('19 a case without an after-settlement row is unchanged', r = jsonb_build_array(jsonb_build_object('invoice_id', 'none')), r::text);
  -- 20 the wrappers sit on the previous bodies
  insert into bd_res(chk, ok, detail) values ('20 doctor desk + dues rename-wrapped',
    position('business_date wrapper (20261214240000)' in pg_get_functiondef('public.clinic_reception_doctor_payout(text,jsonb,uuid)'::regprocedure)) > 0
    and position('business_date wrapper (20261214240000)' in pg_get_functiondef('clinic_finance.doctor_dues(text,date,date)'::regprocedure)) > 0
    and to_regprocedure('clinic_finance.doctor_payout_before_business_date(text,jsonb,uuid)') is not null
    and to_regprocedure('clinic_finance.doctor_dues_before_business_date(text,date,date)') is not null, '-');
end $post$;

insert into bd_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) = 20, count(*) filter (where ok) || '/' || count(*) from bd_res;
select n, chk, ok, detail from bd_res order by n;
rollback;
