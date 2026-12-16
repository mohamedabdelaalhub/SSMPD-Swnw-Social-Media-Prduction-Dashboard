-- Live dry-run of 20261213980000_test_patient_admin_flags — ONE transaction ending in ROLLBACK (nothing kept).
-- 1) Before the body: today's «daily flash», «staff productivity» (7 days) and report_orders (30 days) as a super admin (own JWT).
-- 2) After the body with NOTHING flagged: the same three results are IDENTICAL (byte-equal jsonb / counts).
-- 3) A THROWAWAY reception patient + today's appointment / visit / completed order (123.45), created inside the transaction (a real doctor /
--    service / workspace id is only borrowed), shows in the flash; flagged 'patient' → the flash drops exactly that order, visit and
--    appointment. No real patient, booking or shift is touched. Output: one table + «999 all checks». Counts only.
begin;
set local statement_timeout = '180s';
create temp table tf_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table tf_ctx(k text primary key, v text) on commit drop;
create function pg_temp.tf_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.tf_run(what text) returns jsonb language plpgsql as $f$
declare r jsonb; d date := (now() at time zone 'Africa/Cairo')::date; begin
  -- report_orders is internal (revoked from authenticated; the reports call it as the owner) → run it as postgres, like they do
  if what <> 'orders' then perform set_config('role', 'authenticated', true); end if;
  if what = 'flash' then r := public.report_daily_flash(d, null);
  elsif what = 'staff' then r := public.report_staff_productivity(d - 6, d, null);
  else r := to_jsonb((select count(*) from public.report_orders(d - 29, d, null))); end if;
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
do $pre$
declare su uuid;
begin
  select a.user_id into su from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1;
  insert into tf_ctx values ('su', su::text);
  perform pg_temp.tf_as(su);
  insert into tf_ctx values ('flash0', pg_temp.tf_run('flash')::text), ('staff0', pg_temp.tf_run('staff')::text), ('orders0', pg_temp.tf_run('orders')::text);
  insert into tf_res(chk, ok, detail) values ('00 reports run as super admin (before)', su is not null and (select v from tf_ctx where k = 'flash0') not like '%"error"%'
    and (select v from tf_ctx where k = 'staff0') not like '%"error"%', left((select v from tf_ctx where k = 'flash0'), 120));
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.test_flags') is null or to_regprocedure('public.report_orders(date,date,uuid)') is null
     or to_regprocedure('public.report_daily_flash(date,uuid)') is null or to_regprocedure('public.report_staff_productivity(date,date,uuid)') is null then
    raise exception 'طبّق أداة السجلات التجريبية ومركز التقارير الأول'; end if;
  if to_regclass('clinic_finance.test_kind_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.test_kind_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.test_kind_saved_defs enable row level security;
revoke all on clinic_finance.test_kind_saved_defs from public, anon, authenticated;

-- 1. record types
do $$
declare d text;
begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'clinic_finance.test_flags'::regclass and conname = 'test_flags_record_type_check';
  if d is null then raise exception 'test_flags_record_type_check not found'; end if;
  if position('''patient''::text' in d) > 0 then raise exception 'patient type exists already'; end if;
  insert into clinic_finance.test_kind_saved_defs values ('constraint:test_flags_record_type_check', d);
  if (length(d) - length(replace(d, '])', ''))) / 2 <> 1 then raise exception 'unexpected check shape: %', d; end if;
  alter table clinic_finance.test_flags drop constraint test_flags_record_type_check;
  execute 'alter table clinic_finance.test_flags add constraint test_flags_record_type_check ' || replace(d, '])', ', ''patient''::text, ''admin''::text])');
end $$;

-- 2. helper
create function clinic_finance.is_test(p_type text, p_key text) returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.test_flags f where f.record_type = p_type and f.record_key = p_key and f.unflagged_at is null and f.deleted_at is null)
$$;
revoke all on function clinic_finance.is_test(text, text) from public, anon, authenticated;

-- 3. reports
do $$
declare r record; d text; p text; i int; n int;
begin
  for r in select * from (values
      ('public.report_orders(date,date,uuid)',
       array[$a$   where o.status = 'completed'$a$],
       array[$b$   where o.status = 'completed' and not clinic_finance.is_test('patient', pt.id::text)$b$]),
      ('public.report_daily_flash(date,uuid)',
       array[$a$where (a.starts_at at time zone 'Africa/Cairo')::date = d and coalesce(a.source, '') <> 'sandbox')$a$,
             $a$where (vi.opened_at at time zone 'Africa/Cairo')::date = d),$a$],
       array[$b$where (a.starts_at at time zone 'Africa/Cairo')::date = d and coalesce(a.source, '') <> 'sandbox' and not clinic_finance.is_test('patient', a.patient_id::text))$b$,
             $b$where (vi.opened_at at time zone 'Africa/Cairo')::date = d and not clinic_finance.is_test('patient', vi.patient_id::text)),$b$]),
      ('public.report_staff_productivity(date,date,uuid)',
       array[$a$from ids join public.admins ad on ad.id = ids.id$a$],
       array[$b$from ids join public.admins ad on ad.id = ids.id and not clinic_finance.is_test('admin', ad.id::text)$b$])
    ) t(sig, olds, news) loop
    d := pg_get_functiondef(r.sig::regprocedure);
    insert into clinic_finance.test_kind_saved_defs values (r.sig, d);
    p := d;
    for i in 1 .. array_length(r.olds, 1) loop
      n := (length(p) - length(replace(p, r.olds[i], ''))) / length(r.olds[i]);
      if n <> 1 then raise exception '% anchor % found % times (expected 1, md5 %)', r.sig, i, n, md5(d); end if;
      p := replace(p, r.olds[i], r.news[i]);
    end loop;
    execute p;
  end loop;
end $$;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare su uuid; ws uuid; ra uuid; prov uuid; svc uuid; pt uuid; ap uuid; vi uuid; f1 jsonb; f2 jsonb; o1 jsonb; o2 jsonb; err text;
begin
  select v::uuid into su from tf_ctx where k = 'su';
  perform pg_temp.tf_as(su);
  insert into tf_res(chk, ok, detail) values ('01 nothing flagged: daily flash identical', (pg_temp.tf_run('flash')::text = (select v from tf_ctx where k = 'flash0') and (select v from tf_ctx where k = 'flash0') not like '%"error"%'), 'flash');
  insert into tf_res(chk, ok, detail) values ('02 nothing flagged: staff productivity identical', (pg_temp.tf_run('staff')::text = (select v from tf_ctx where k = 'staff0') and (select v from tf_ctx where k = 'staff0') not like '%"error"%'), 'staff');
  insert into tf_res(chk, ok, detail) values ('03 nothing flagged: report_orders count identical', (pg_temp.tf_run('orders')::text = (select v from tf_ctx where k = 'orders0') and (select v from tf_ctx where k = 'orders0') not like '%"error"%'), (select v from tf_ctx where k = 'orders0'));
  -- throwaway fixture
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', no privileged extra role (only used as the fixture's creator)
  select xr_a.id into ra from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception'
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select o.provider_id, o.service_id into prov, svc from clinic_reception.orders o where o.workspace_id = ws and o.status = 'completed' order by o.created_at desc limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by, source)
      values (ws, pt, prov, svc, now(), now() + interval '15 minutes', 'arrived', ra, 'phone') returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (ws, ap, pt, 'open', ra) returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      values (ws, vi, svc, prov, 123.45, jsonb_build_object('code', 'DRY', 'name', 'تجربة'), 'completed', ra);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into tf_res(chk, ok, detail) values ('04 throwaway patient / visit / order', err is null and pt is not null, coalesce(err, 'ok'));
  if pt is null then return; end if;
  f1 := pg_temp.tf_run('flash'); o1 := pg_temp.tf_run('orders');
  insert into clinic_finance.test_flags(record_type, record_key, label, reason, flagged_by) values ('patient', pt::text, 'مريض تجربة — يتلغي', 'تجربة استبعاد من التقارير', (select id from public.admins where user_id = su));
  f2 := pg_temp.tf_run('flash'); o2 := pg_temp.tf_run('orders');
  insert into tf_res(chk, ok, detail) values ('05b flagged: report_orders −1 order (it really ran)',
    jsonb_typeof(o1) = 'number' and jsonb_typeof(o2) = 'number' and o1::text::int - o2::text::int = 1, concat_ws(' / ', o1::text, o2::text));
  insert into tf_res(chk, ok, detail) values ('05 flagged: revenue −123.45, visits −1, appointments −1',
    (f1->>'revenue')::numeric - (f2->>'revenue')::numeric = 123.45 and (f1->>'visits')::int - (f2->>'visits')::int = 1 and (f1->>'appointments')::int - (f2->>'appointments')::int = 1,
    concat_ws(' / ', f1->>'revenue', f2->>'revenue', f1->>'visits', f2->>'visits', f1->>'appointments', f2->>'appointments'));
  insert into tf_res(chk, ok, detail) values ('06 is_test true for the flag, false otherwise', clinic_finance.is_test('patient', pt::text) and not clinic_finance.is_test('patient', gen_random_uuid()::text), 'is_test');
  begin insert into clinic_finance.test_flags(record_type, record_key, label, reason, flagged_by) values ('nonsense', 'x', 'x', 'تجربة قيد', (select id from public.admins where user_id = su));
    insert into tf_res(chk, ok, detail) values ('07 unknown types still refused', false, 'inserted?!');
  exception when check_violation then insert into tf_res(chk, ok, detail) values ('07 unknown types still refused', true, 'check'); end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into tf_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 9, count(*) filter (where ok) || '/' || count(*) from tf_res;
select n, chk, ok, detail from tf_res order by n;
rollback;
