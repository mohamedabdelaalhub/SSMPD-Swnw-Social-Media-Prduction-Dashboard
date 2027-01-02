-- LIVE dry-run of 20270104213000_month_end_settled_percent: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 14 rows, all ok.
-- a percent holds from a month on; a settled month keeps its own
-- The body and the way back are the files themselves, word for word.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table t_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table t_who(k text primary key, id uuid, u uuid) on commit drop;
create temp table t_v(k text primary key, v text) on commit drop;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into t_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.put(p_k text, p_v text) returns text language sql as $f$ insert into t_v values (p_k, p_v) on conflict (k) do update set v = excluded.v returning v $f$;
create function pg_temp.val(p_k text) returns text language sql stable as $f$ select v from t_v where k = p_k $f$;
create function pg_temp.act(p_k text) returns void language sql as $f$ select set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u::text, true) from t_who where k = p_k $f$;
-- runs one statement as that person: its value, or «no: » and the server's message
create function pg_temp.try(p_k text, p_sql text) returns text language plpgsql as $f$ declare r text; begin perform pg_temp.act(p_k); execute p_sql into r; return coalesce(r, '-'); exception when others then return 'no: ' || sqlerrm; end $f$;
create function pg_temp.sigs() returns table(sig text, d text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_prices', 'clinic_people', 'clinic_inventory') $f$;
create temp table t_defs on commit drop as select * from pg_temp.sigs();
create temp table t_ent on commit drop as select coalesce(max(event_no), 0) n from clinic_finance.entries;
do $pre$ declare x record; g uuid; b uuid := public.default_branch_id(); uu uuid; begin
  for x in select * from (values ('owner', 'super_admin'), ('gm', 'general_manager'), ('fm', 'financial_manager'), ('acc', 'accountant'), ('desk', 'reception'), ('desk2', 'reception')) t(k, r) loop
    uu := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (uu, 'authenticated', 'authenticated', 'cf-' || left(uu::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (uu, 'cf-' || left(uu::text, 8) || '@invalid.test', 'تجربة ' || case x.k when 'owner' then 'مالك' when 'gm' then 'مدير عام' when 'fm' then 'مدير مالي' when 'acc' then 'محاسب' when 'desk' then 'استقبال أول' else 'استقبال ثان' end, x.r, true) returning id into g;
    insert into public.admin_branches(admin_id, branch_id) values (g, b) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, b) on conflict (admin_id) do update set branch_id = excluded.branch_id;
    if x.k in ('fm', 'acc') then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, true); end if;
    insert into t_who values (x.k, g, uu);
  end loop;
end $pre$;
create temp table t_keep_s on commit drop as select id, md5(s::text) m from clinic_finance.shifts s where status = 'open';
create temp table t_keep_l on commit drop as select count(*) n, coalesce(sum(l.debit), 0) d, coalesce(sum(l.credit), 0) c, coalesce(max(e.event_no), 0) e from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id;
create function pg_temp.me(p_who text, p_a text, p jsonb) returns text language sql as $f$ select pg_temp.try(p_who, format('select public.clinic_finance_month_end(%L, %L::jsonb)', p_a, p)) $f$;
create function pg_temp.th(p_m date, p_k text default 'accrued') returns text language plpgsql as $f$ declare r text; begin perform pg_temp.act('fm');
  select x->>p_k into r from jsonb_array_elements(public.clinic_finance_month_end('statement', jsonb_build_object('month', p_m))->'parties') x where x->>'key' = 'tahera'; return r; end $f$;
create function pg_temp.mon(n int) returns date language sql stable as $f$ select (date_trunc('month', now() at time zone 'Africa/Cairo') + make_interval(months => n))::date $f$;
-- a clean centre for the trial (the real lines and settlements come back with the rollback): 1,000 in each of the last two months; the older one is settled
update clinic_finance.month_end_items set voided_at = now(), void_reason = 'trial', voided_by = (select id from t_who where k = 'fm') where party = 'tahera' and voided_at is null;
update clinic_finance.month_end_settlements set status = 'rejected' where party = 'tahera';
update clinic_finance.month_end_parties set percent = 30 where key = 'tahera';
insert into clinic_finance.month_end_items(party, day, ref, description, amount, created_by, token) select 'tahera', pg_temp.mon(-n), 'CF-' || n, 'أشعة', 1000, id, gen_random_uuid() from t_who, generate_series(1, 2) n where k = 'desk';
insert into clinic_finance.month_end_settlements(party, month, amount, method, reference, created_by, token, status) select 'tahera', pg_temp.mon(-2), 300, 'bank', 'CF-1', id, gen_random_uuid(), 'approved' from t_who where k = 'gm';
create temp table t_was on commit drop as select x->>'key' k, m, x - 'rate_from' x from generate_series(-3, 0) m cross join lateral (select pg_temp.act('fm')) a cross join lateral jsonb_array_elements(public.clinic_finance_month_end('statement', jsonb_build_object('month', pg_temp.mon(m)))->'parties') x;
create temp table t_cut on commit drop as select o.id, clinic_reception.platform_cut(o.id, 100) c from clinic_reception.orders o where o.status = 'completed' order by o.created_at desc limit 500;

-- >>> body >>>
set local lock_timeout = '5s';
create table if not exists clinic_finance.month_end_rates (   -- kept by the way back: the history of the percents is never lost
  id bigint generated always as identity primary key,
  party text not null references clinic_finance.month_end_parties(key),
  from_month date not null check (from_month = date_trunc('month', from_month::timestamp)::date),
  percent numeric(6,3) check (percent is null or percent between 0 and 100),
  set_by uuid references public.admins(id),
  set_at timestamptz not null default now());
create index if not exists month_end_rates_party on clinic_finance.month_end_rates(party, id desc);
alter table clinic_finance.month_end_rates enable row level security;
revoke all on clinic_finance.month_end_rates from public, anon, authenticated;
-- the percent of the month of a day: the last one that covers it
create function clinic_finance.month_end_rate(p_party text, p_day date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.percent from clinic_finance.month_end_rates r where r.party = p_party and r.from_month <= p_day order by r.id desc limit 1 $$;
-- the last month whose percent is fixed: a platform by its audits, the centre by its settlements (waiting ones too); none = null
create function clinic_finance.month_end_locked_to(p_party text) returns date
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_party in ('vezeeta', 'clinidu', 'akshef', 'kafaret')
    then (select max(a.to_month) from clinic_finance.platform_audits a where a.party = p_party and a.status in ('pending', 'approved'))
    else (select max(s.month) from clinic_finance.month_end_settlements s where s.party = p_party and s.status in ('pending', 'approved')) end $$;
-- the first month a new percent applies to: the one after the last settled month; nothing settled = null = every month
create function clinic_finance.month_end_rate_from(p_party text) returns date
language sql stable security definer set search_path = pg_catalog, public as $$
  select (clinic_finance.month_end_locked_to(p_party) + interval '1 month')::date $$;
revoke all on function clinic_finance.month_end_rate(text, date) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_locked_to(text) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_rate_from(text) from public, anon, authenticated;
-- the starting point: today's percent for every month; applied again after a way back, a percent changed in between covers the months that are not settled
insert into clinic_finance.month_end_rates(party, from_month, percent, set_by)
  select p.key, case when h.party is null then date '2000-01-01' else coalesce(clinic_finance.month_end_rate_from(p.key), date '2000-01-01') end, p.percent, p.updated_by
    from clinic_finance.month_end_parties p left join lateral (select r.party, r.percent from clinic_finance.month_end_rates r where r.party = p.key order by r.id desc limit 1) h on true
   where p.key not in ('lab', 'dental_lab') and (h.party is null or h.percent is distinct from p.percent);
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.month_end_lines(text,date,date)', array['334eb1f4b5fd7f65e797cdc5be74abff'], array['dff1340c5f9a69a3f387a6e746d13ad8']),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', array['9ecad73349687ee168145e3f0f702933', '3690e1d1a2c4a33d9cf2fb14972d924e'], array['c2ff2ec1766d4118a866c304a089141d', '064b4db91a2224bf12ef49a97d1b45ff']),
    ('public.clinic_finance_month_end(text,jsonb)', array['6b61aa98697461378715a7900974ff43'], array['ac6b57fa30438851157c67bb25e76c52']),
    ('clinic_reception.platform_cut(uuid,numeric)', array['9f35014f2a3c1754056c542c1ce68af8'], array['8e11c901b74af3a147c745567805bdd7'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.month_end_lines(text,date,date)', $q$declare pct numeric;
begin
  select percent into pct from clinic_finance.month_end_parties where key = p_party;$q$,
     $q$-- the percent is the one of each line's own month (month_end_rate)
begin$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$    if pct is null then return; end if;
$q$,
     $q$    -- a month with no percent has no lines
$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$o.price * o.quantity * (1 - o.discount / 100))) * pct / 100, 2)$q$,
     $q$o.price * o.quantity * (1 - o.discount / 100))) * clinic_finance.month_end_rate(p_party, (a.starts_at at time zone 'Africa/Cairo')::date) / 100, 2)$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$and coalesce(a.discount_kind, '') <> 'vezeeta' $q$,
     $q$and clinic_finance.month_end_rate(p_party, (a.starts_at at time zone 'Africa/Cairo')::date) is not null
        and coalesce(a.discount_kind, '') <> 'vezeeta' $q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$round(i.amount * coalesce(pct, 0) / 100, 2)$q$,
     $q$round(i.amount * coalesce(clinic_finance.month_end_rate('tahera', i.day), 0) / 100, 2)$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$select q.key, q.name, q.direction, q.percent, q.sort,$q$,
     $q$select q.key, q.name, q.direction, clinic_finance.month_end_rate(q.key, m) percent, clinic_finance.month_end_rate_from(q.key) rate_from, q.sort,$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$'tahera_percent', (select percent from clinic_finance.month_end_parties where key = 'tahera')$q$,
     $q$'tahera_percent', clinic_finance.month_end_rate('tahera', (now() at time zone 'Africa/Cairo')::date)$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
$q$,
     $q$    m := coalesce(clinic_finance.month_end_rate_from(pt.key), date '2000-01-01');
    insert into clinic_finance.month_end_rates(party, from_month, percent, set_by) values (pt.key, m, amt, me);
    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt));
    return jsonb_build_object('party', pt.key, 'percent', amt);$q$,
     $q$jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt, 'from_month', m));
    return jsonb_build_object('party', pt.key, 'percent', amt, 'from_month', m);$q$),
    ('public.clinic_finance_month_end(text,jsonb)', $q$'name', pt.name, 'percent', pt.percent, 'from', f$q$,
     $q$'name', pt.name, 'percent', clinic_finance.month_end_rate(pt.key, t), 'from', f$q$),
    ('clinic_reception.platform_cut(uuid,numeric)', $q$* q.percent / 100, 2)$q$,
     $q$* clinic_finance.month_end_rate(q.key, (a.starts_at at time zone 'Africa/Cairo')::date) / 100, 2)$q$),
    ('clinic_reception.platform_cut(uuid,numeric)', $q$and q.percent is not null$q$,
     $q$and clinic_finance.month_end_rate(q.key, (a.starts_at at time zone 'Africa/Cairo')::date) is not null$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(1, 'on the day it is applied no figure of any party moves, 4 months', count(*) > 0 and bool_and(w.x = (n.x - 'rate_from')), count(*) || ' rows') from t_was w cross join lateral (select pg_temp.act('fm')) a
  join lateral (select e x from jsonb_array_elements(public.clinic_finance_month_end('statement', jsonb_build_object('month', pg_temp.mon(w.m)))->'parties') e where e->>'key' = w.k) n on true;
select pg_temp.say(2, 'the platform part of 500 recent services is the same', coalesce(bool_and(clinic_reception.platform_cut(id, 100) = c), true), count(*)::text) from t_cut;
select pg_temp.say(3, 'the statement says from which month a new percent would apply: the one after the settled month', pg_temp.th(pg_temp.mon(0), 'rate_from') = pg_temp.mon(-1)::text, pg_temp.th(pg_temp.mon(0), 'rate_from'));
create function pg_temp.set_(n numeric) returns text language sql as $f$ select pg_temp.me('fm', 'set_rate', jsonb_build_object('party', 'tahera', 'percent', n)) $f$;
select pg_temp.put('x', pg_temp.set_(40));
select pg_temp.say(4, 'a new percent: the settled month keeps its 300, every other month moves as today', pg_temp.val('x') not like 'no:%' and pg_temp.th(pg_temp.mon(-2))::numeric = 300 and pg_temp.th(pg_temp.mon(-1))::numeric = 400 and pg_temp.th(pg_temp.mon(0), 'percent')::numeric = 40, pg_temp.val('x'));
insert into clinic_finance.month_end_settlements(party, month, amount, method, reference, created_by, token, status) select 'tahera', pg_temp.mon(-1), 400, 'bank', 'CF-2', id, gen_random_uuid(), 'pending' from t_who where k = 'gm';
select pg_temp.put('x', pg_temp.set_(25));
select pg_temp.say(5, 'a month that waits for its settlement is kept too', pg_temp.th(pg_temp.mon(-1))::numeric = 400 and pg_temp.th(pg_temp.mon(-2))::numeric = 300 and pg_temp.th(pg_temp.mon(0), 'percent')::numeric = 25, pg_temp.val('x'));
update clinic_finance.month_end_settlements set status = 'rejected' where reference = 'CF-2' and party = 'tahera';
select pg_temp.put('x', pg_temp.set_(35));
select pg_temp.say(6, 'refused, that month is open again and follows the newest percent', pg_temp.th(pg_temp.mon(-1))::numeric = 350 and pg_temp.th(pg_temp.mon(0), 'percent')::numeric = 35 and pg_temp.th(pg_temp.mon(-2))::numeric = 300, pg_temp.val('x'));
select pg_temp.say(7, 'the log keeps every change', array_agg(trim_scale(percent) order by id desc) filter (where o <= 3) = array[35, 25, 40]::numeric[], null) from (select id, percent, row_number() over (order by id desc) o from clinic_finance.month_end_rates where party = 'tahera') z;
select pg_temp.say(8, 'refused: reception, 101%, the lab', a like 'no:%' and b like 'no:%' and e like 'no:%', concat_ws(' / ', a, b, e)) from pg_temp.me('desk', 'set_rate', '{"party":"tahera","percent":1}') a, pg_temp.me('fm', 'set_rate', '{"party":"tahera","percent":101}') b,
  pg_temp.me('fm', 'set_rate', '{"party":"lab","percent":1}') e;
select pg_temp.say(9, 'the new table and functions are closed to a signed-in person', not has_table_privilege('authenticated', 'clinic_finance.month_end_rates', 'select') and not has_function_privilege('authenticated', 'clinic_finance.month_end_rate(text,date)', 'execute'), null);
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.clinic_finance_month_end_before_audit', 'clinic_finance.month_end_lines', 'clinic_finance.month_end_locked_to', 'clinic_finance.month_end_rate', 'clinic_finance.month_end_rate_from', 'clinic_finance_month_end', 'clinic_reception.platform_cut']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.platform_cut(uuid,numeric)', array['8e11c901b74af3a147c745567805bdd7'], array['9f35014f2a3c1754056c542c1ce68af8']),
    ('public.clinic_finance_month_end(text,jsonb)', array['ac6b57fa30438851157c67bb25e76c52'], array['6b61aa98697461378715a7900974ff43']),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', array['c2ff2ec1766d4118a866c304a089141d', '064b4db91a2224bf12ef49a97d1b45ff'], array['9ecad73349687ee168145e3f0f702933', '3690e1d1a2c4a33d9cf2fb14972d924e']),
    ('clinic_finance.month_end_lines(text,date,date)', array['dff1340c5f9a69a3f387a6e746d13ad8'], array['334eb1f4b5fd7f65e797cdc5be74abff'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.platform_cut(uuid,numeric)', $q$and clinic_finance.month_end_rate(q.key, (a.starts_at at time zone 'Africa/Cairo')::date) is not null$q$,
     $q$and q.percent is not null$q$),
    ('clinic_reception.platform_cut(uuid,numeric)', $q$* clinic_finance.month_end_rate(q.key, (a.starts_at at time zone 'Africa/Cairo')::date) / 100, 2)$q$,
     $q$* q.percent / 100, 2)$q$),
    ('public.clinic_finance_month_end(text,jsonb)', $q$'name', pt.name, 'percent', clinic_finance.month_end_rate(pt.key, t), 'from', f$q$,
     $q$'name', pt.name, 'percent', pt.percent, 'from', f$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt, 'from_month', m));
    return jsonb_build_object('party', pt.key, 'percent', amt, 'from_month', m);$q$,
     $q$jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt));
    return jsonb_build_object('party', pt.key, 'percent', amt);$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    m := coalesce(clinic_finance.month_end_rate_from(pt.key), date '2000-01-01');
    insert into clinic_finance.month_end_rates(party, from_month, percent, set_by) values (pt.key, m, amt, me);
    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
$q$,
     $q$    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$'tahera_percent', clinic_finance.month_end_rate('tahera', (now() at time zone 'Africa/Cairo')::date)$q$,
     $q$'tahera_percent', (select percent from clinic_finance.month_end_parties where key = 'tahera')$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$select q.key, q.name, q.direction, clinic_finance.month_end_rate(q.key, m) percent, clinic_finance.month_end_rate_from(q.key) rate_from, q.sort,$q$,
     $q$select q.key, q.name, q.direction, q.percent, q.sort,$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$round(i.amount * coalesce(clinic_finance.month_end_rate('tahera', i.day), 0) / 100, 2)$q$,
     $q$round(i.amount * coalesce(pct, 0) / 100, 2)$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$and clinic_finance.month_end_rate(p_party, (a.starts_at at time zone 'Africa/Cairo')::date) is not null
        and coalesce(a.discount_kind, '') <> 'vezeeta' $q$,
     $q$and coalesce(a.discount_kind, '') <> 'vezeeta' $q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$o.price * o.quantity * (1 - o.discount / 100))) * clinic_finance.month_end_rate(p_party, (a.starts_at at time zone 'Africa/Cairo')::date) / 100, 2)$q$,
     $q$o.price * o.quantity * (1 - o.discount / 100))) * pct / 100, 2)$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$    -- a month with no percent has no lines
$q$,
     $q$    if pct is null then return; end if;
$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$-- the percent is the one of each line's own month (month_end_rate)
begin$q$,
     $q$declare pct numeric;
begin
  select percent into pct from clinic_finance.month_end_parties where key = p_party;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.month_end_rate_from(text);
drop function clinic_finance.month_end_locked_to(text);
drop function clinic_finance.month_end_rate(text, date);
-- clinic_finance.month_end_rates stays, closed to everybody: it is the record of who set which percent and when
-- <<< rollback <<<
select pg_temp.say(98, 'the way back keeps the log, and the file applies again with the percent of today', count(*) >= 4, count(*)::text) from clinic_finance.month_end_rates where party = 'tahera';
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
