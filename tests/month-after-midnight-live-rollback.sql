-- LIVE dry-run of 20270104200000_month_after_midnight: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 18 rows, all ok.
-- The clock is set by replacing the one function that reads it, inside this transaction only: 00:30 in Cairo on day 1 of next month. Payroll, depreciation and an old asset of that month.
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
create temp table t_rows on commit drop as select id, md5(b::text) m from clinic_finance.business_requests b;
create temp table t_cash on commit drop as select coalesce(sum(debit - credit), 0) v, count(*) n from clinic_finance.lines where account in ('1111', '1112') or account in (select code from clinic_finance.cash_accounts);
create temp table t_shift on commit drop as select id, md5(s::text) m from clinic_finance.shifts s where status = 'open';
-- next month, as its 00:30 in Cairo
select pg_temp.put('nm', (date_trunc('month', now() at time zone 'Africa/Cairo') + interval '1 month')::date::text);
select pg_temp.put('clock', ((pg_temp.val('nm')::timestamp + interval '30 minutes') at time zone 'Africa/Cairo')::text);
-- >>> body >>>
set local lock_timeout = '5s';
create function clinic_finance.cairo_month(p_now timestamptz default now()) returns date language sql stable set search_path = pg_catalog as $$
  select date_trunc('month', p_now at time zone 'Africa/Cairo')::date $$;
revoke all on function clinic_finance.cairo_month(timestamptz) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', array['2fef6e455803db2d940a4e16ad333fec'], array['22550f138c6eda95b47215d8c45ca2c8']),
    ('public.clinic_finance_month_depreciation(text,jsonb)', array['a813c474cd4dd1d23546424cd6dea461'], array['7125704c69e9a91c93f625c98256b7d8']),
    ('public.clinic_finance_legacy_asset(text,jsonb,uuid)', array['348d46e5a6e35c2d54771fbc1c4f0bf2'], array['504b41fe25cd47a90dd757e733b5dd59'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', $q$mon>date_trunc('month',now())::date or mon<date_trunc('month',(c.payload->>'from')::date)::date$q$,
     $q$mon>clinic_finance.cairo_month() or mon<date_trunc('month',(c.payload->>'from')::date)::date$q$),
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', $q$mon>date_trunc('month',now())::date or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب$q$,
     $q$mon>clinic_finance.cairo_month() or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب$q$),
    ('public.clinic_finance_month_depreciation(text,jsonb)', $q$this_month date := date_trunc('month', now())::date;$q$,
     $q$this_month date := clinic_finance.cairo_month();$q$),
    ('public.clinic_finance_legacy_asset(text,jsonb,uuid)', $q$make_interval(months=>elapsed))::date>date_trunc('month',now())::date$q$,
     $q$make_interval(months=>elapsed))::date>clinic_finance.cairo_month()$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(1, 'winter: 00:30 in Cairo on 1 January is January, 23:59 is December', clinic_finance.cairo_month('2026-12-31 22:30+00') = '2027-01-01' and clinic_finance.cairo_month('2026-12-31 21:59+00') = '2026-12-01');
select pg_temp.say(2, 'summer: 00:30 on 1 July is July, 23:59 is June', clinic_finance.cairo_month('2026-06-30 21:30+00') = '2026-07-01' and clinic_finance.cairo_month('2026-06-30 20:59+00') = '2026-06-01');
select pg_temp.say(3, 'no row was changed by the migration', not exists (select 1 from t_rows r full join clinic_finance.business_requests b on b.id = r.id where md5(b::text) is distinct from r.m));
select pg_temp.say(4, 'nobody but the server may call the new function', not has_function_privilege('authenticated', 'clinic_finance.cairo_month(timestamptz)', 'execute') and not has_function_privilege('anon', 'clinic_finance.cairo_month(timestamptz)', 'execute'));
create function pg_temp.req(p_k text, p jsonb) returns text language sql as $f$ select pg_temp.try(p_k, format('select public.clinic_finance_business_command(''request'', %L::jsonb, gen_random_uuid())', p || jsonb_build_object('reference', 'CF-' || gen_random_uuid(), 'note', 'تجربة'))) $f$;
create function pg_temp.ok(p_id text) returns text language sql as $f$ select pg_temp.try('fm', format('select public.clinic_finance_business_command(''review'', jsonb_build_object(''id'', %L, ''approve'', true, ''note'', ''تجربة''), gen_random_uuid())', p_id)) $f$;
create function pg_temp.pay(p_month date) returns text language sql as $f$ select pg_temp.req('acc', jsonb_build_object('kind', 'payroll', 'subject', 'CF-MONTH-MAN', 'contract_id', pg_temp.val('con'), 'month', p_month)) $f$;
create function pg_temp.dep(p_month date) returns text language sql as $f$ select pg_temp.req('acc', jsonb_build_object('kind', 'depreciation', 'subject', 'تجربة', 'asset_id', pg_temp.val('asset'), 'month', p_month)) $f$;
create function pg_temp.old_asset(p_start date) returns text language sql as $f$ select pg_temp.try('acc', format('select public.clinic_finance_legacy_asset(''request'', %L::jsonb, gen_random_uuid())',
  jsonb_build_object('subject', 'أصل قديم ' || gen_random_uuid(), 'reference', 'CF-' || gen_random_uuid(), 'note', 'تجربة', 'amount', 1200, 'accumulated', 100, 'residual', 0, 'months', 12, 'elapsed', 1, 'start', p_start))) $f$;
select pg_temp.put('con', pg_temp.req('acc', jsonb_build_object('kind', 'employment', 'subject', 'CF-MONTH-MAN', 'employee_name', 'موظف تجربة', 'base', 1000, 'from', (pg_temp.val('nm')::date - 40), 'to', (pg_temp.val('nm')::date + 90)))),
       pg_temp.put('asset', pg_temp.req('acc', jsonb_build_object('kind', 'asset', 'subject', 'أصل تجربة الشهر', 'amount', 1200, 'residual', 0, 'months', 12, 'start', pg_temp.val('nm'), 'method', 'bank')));
select pg_temp.say(5, 'a contract and an asset are approved', pg_temp.ok(pg_temp.val('con')) not like 'no:%' and pg_temp.ok(pg_temp.val('asset')) not like 'no:%', pg_temp.val('con') || ' ' || pg_temp.val('asset'));
select pg_temp.say(6, 'today: the month after this one is still refused', pg_temp.pay(pg_temp.val('nm')::date) like 'no:%المستقبل%', pg_temp.pay(pg_temp.val('nm')::date));
-- the same minute, first as it was counted before (UTC), then as it is counted now
select pg_temp.put('def', pg_get_functiondef('clinic_finance.cairo_month(timestamptz)'::regprocedure));
do $c$ begin execute format('create or replace function clinic_finance.cairo_month(p_now timestamptz default now()) returns date language sql stable set search_path = pg_catalog as $x$ select date_trunc(''month'', timestamptz %L at time zone ''UTC'')::date $x$', pg_temp.val('clock')); end $c$;
select pg_temp.say(7, 'the fault: at 00:30 the month in UTC refuses the payroll', pg_temp.pay(pg_temp.val('nm')::date) like 'no:%المستقبل%');
select pg_temp.say(8, 'the fault: and the depreciation', pg_temp.dep(pg_temp.val('nm')::date) like 'no:%شهرًا بشهر%' and pg_temp.try('acc', format('select public.clinic_finance_month_depreciation(''preview'', jsonb_build_object(''month'', %L))', left(pg_temp.val('nm'), 7))) like 'no:%لسه ماجاش%');
do $c$ begin execute format('create or replace function clinic_finance.cairo_month(p_now timestamptz default now()) returns date language sql stable set search_path = pg_catalog as $x$ select date_trunc(''month'', timestamptz %L at time zone ''Africa/Cairo'')::date $x$', pg_temp.val('clock')); end $c$;
select pg_temp.put('pay', pg_temp.pay(pg_temp.val('nm')::date));
select pg_temp.say(9, 'now: at 00:30 the payroll of the new month is accepted', pg_temp.val('pay') not like 'no:%', pg_temp.val('pay'));
select pg_temp.say(10, 'the month after it is still refused', pg_temp.pay((pg_temp.val('nm')::date + interval '1 month')::date) like 'no:%المستقبل%');
select pg_temp.say(11, 'the month before it is still accepted', pg_temp.pay((pg_temp.val('nm')::date - interval '1 month')::date) not like 'no:%');
select pg_temp.put('dm', pg_temp.try('acc', format('select public.clinic_finance_month_depreciation(''preview'', jsonb_build_object(''month'', %L))', left(pg_temp.val('nm'), 7))));
select pg_temp.say(12, 'the monthly depreciation opens on the new month, and the asset is in it', (pg_temp.val('dm')::jsonb)->>'current' = pg_temp.val('nm') and (pg_temp.val('dm')::jsonb)->'assets' @> '[{"name": "أصل تجربة الشهر", "amount": 100}]');
select pg_temp.say(13, 'a depreciation of one asset for the new month is accepted', pg_temp.dep(pg_temp.val('nm')::date) not like 'no:%');
select pg_temp.say(14, 'an old asset used up to the new month is accepted, one month further is not (or the import is closed)', x like 'no:%الافتتاح العام%' or (x not like 'no:%' and pg_temp.old_asset(pg_temp.val('nm')::date) like 'no:%غير صالح%'), x)
  from (select pg_temp.old_asset((pg_temp.val('nm')::date - interval '1 month')::date) x) q;
select pg_temp.put('done', pg_temp.ok(pg_temp.val('pay')));
select pg_temp.say(15, 'the approved payroll is charged to its own month, and only the invented asset left the bank', pg_temp.val('done') not like 'no:%' and e.d = pg_temp.val('nm') and (c.v - 1200, c.n + 1) = (k.v, k.n), pg_temp.val('done') || ' / ' || coalesce(e.d, '-') || ' / ' || (k.v - c.v) || ' / ' || (k.n - c.n))
  from t_cash c, (select coalesce(sum(debit - credit), 0) v, count(*) n from clinic_finance.lines where account in ('1111', '1112') or account in (select code from clinic_finance.cash_accounts)) k,
       (select min(date_trunc('month', business_date)::date::text) d from clinic_finance.entries where source = 'payroll_gross' and source_id = pg_temp.val('pay')::uuid) e;
select pg_temp.say(16, 'open shifts are as they were', not exists (select 1 from t_shift t left join clinic_finance.shifts s on s.id = t.id where md5(s::text) is distinct from t.m));
do $c$ begin execute pg_temp.val('def'); end $c$;
select pg_temp.say(90, 'only the expected functions changed', (select array_agg(split_part(sig, '(', 1) order by sig) from (select coalesce(x.sig, y.sig) sig from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z) = (select array_agg(f order by f) from unnest(array['clinic_finance.cairo_month', 'clinic_finance_legacy_asset', 'clinic_finance_month_depreciation', 'clinic_people.finance_business_v1']) f),
  (select string_agg(coalesce(x.sig, y.sig), ' ') from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_legacy_asset(text,jsonb,uuid)', array['504b41fe25cd47a90dd757e733b5dd59'], array['348d46e5a6e35c2d54771fbc1c4f0bf2']),
    ('public.clinic_finance_month_depreciation(text,jsonb)', array['7125704c69e9a91c93f625c98256b7d8'], array['a813c474cd4dd1d23546424cd6dea461']),
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', array['22550f138c6eda95b47215d8c45ca2c8'], array['2fef6e455803db2d940a4e16ad333fec'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_finance_legacy_asset(text,jsonb,uuid)', $q$make_interval(months=>elapsed))::date>clinic_finance.cairo_month()$q$,
     $q$make_interval(months=>elapsed))::date>date_trunc('month',now())::date$q$),
    ('public.clinic_finance_month_depreciation(text,jsonb)', $q$this_month date := clinic_finance.cairo_month();$q$,
     $q$this_month date := date_trunc('month', now())::date;$q$),
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', $q$mon>clinic_finance.cairo_month() or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب$q$,
     $q$mon>date_trunc('month',now())::date or mon<>(date_trunc('month',(c.payload->>'start')::date)+make_interval(months=>months))::date then raise exception 'يجب$q$),
    ('clinic_people.finance_business_v1(text,jsonb,uuid)', $q$mon>clinic_finance.cairo_month() or mon<date_trunc('month',(c.payload->>'from')::date)::date$q$,
     $q$mon>date_trunc('month',now())::date or mon<date_trunc('month',(c.payload->>'from')::date)::date$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.cairo_month(timestamptz);
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
