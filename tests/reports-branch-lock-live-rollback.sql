-- Live rollback dry-run for 20261229400000_reports_branch_lock.sql. ONE transaction ending with ROLLBACK: nothing is kept.
-- It prints report codes, keys and run times only: no names, no amounts.
--  1) whoever sees all branches: every report the same before and after, for all branches and for each branch
--  2) one existing person is locked inside the transaction to: the default branch / another branch / a temporary extra branch / two branches.
--     No branch asked for = own branch; a branch outside their own = refused; own branch = what the owner sees for it
begin;
set local statement_timeout = '900s';
create temp table t_res(run text, who text, br uuid, fn text, ok boolean, ms numeric, o jsonb) on commit drop;
create temp table t_ids(k text, id uuid) on commit drop;
grant select on t_ids to authenticated;
create function pg_temp.run_reports(p_run text, p_who text, p_user uuid, p_brs uuid[]) returns void language plpgsql as $f$
declare f record; b uuid; j jsonb; q text; good boolean; t timestamptz;
begin
  perform set_config('request.jwt.claim.sub', p_user::text, true), set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  for f in select p.oid, p.proname, p.proargnames from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'report\_%'
             and 'p_branch' = any(p.proargnames) and has_function_privilege('authenticated', p.oid, 'execute') loop
    foreach b in array p_brs loop
      q := format('select public.%I(%s)', f.proname, (select string_agg(case a when 'p_from' then 'p_from => current_date - 6' when 'p_to' then 'p_to => current_date'
        when 'p_as_of' then 'p_as_of => current_date' when 'p_day' then 'p_day => current_date - 1' when 'p_month' then 'p_month => current_date'
        when 'p_branch' then format('p_branch => %L::uuid', b) end, ', ') from unnest(f.proargnames) a));
      t := clock_timestamp(); execute 'set local role authenticated';
      begin execute q into j; good := true; exception when others then good := false; j := to_jsonb(sqlstate); end;
      execute 'reset role';
      insert into t_res values (p_run, p_who, b, f.proname, good, round(extract(epoch from clock_timestamp() - t) * 1000), j);
    end loop;
  end loop;
end $f$;
insert into t_ids select 'owner', user_id from (select user_id from public.admins where active and user_id is not null and role = 'super_admin' order by id limit 1) x;
insert into t_ids select 'person', user_id from (select user_id from public.admins a where active and user_id is not null and role <> 'super_admin' and role <> 'ai_assistant'
   and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('super_admin', 'financial_manager')) and role <> 'financial_manager'
   order by (role = 'general_manager') desc, id limit 1) x;
insert into t_ids select 'person_admin', a.id from public.admins a join t_ids i on i.k = 'person' and i.id = a.user_id;
insert into t_ids values ('main', public.default_branch_id()), ('extra', gen_random_uuid());
insert into t_ids select 'other', id from (select id from clinic_finance.branch_list where active and id <> public.default_branch_id() order by sort limit 1) x;
do $$ begin if (select count(*) from t_ids where id is not null) <> 6 then raise exception 'FAIL 0: an owner, one more person and two branches are needed'; end if; end $$;
insert into public.inventory_branches(id, name, active) select id, 'فرع مؤقت للاختبار', true from t_ids where k = 'extra';
insert into public.branch_settings(branch_id, is_default, sort, kind) select id, false, 999, 'branch' from t_ids where k = 'extra';
delete from public.admin_branches where admin_id = (select id from t_ids where k = 'person_admin');
delete from public.admin_active_branch where admin_id in (select id from t_ids where k = 'person_admin' union all select id from public.admins where user_id = (select id from t_ids where k = 'owner'));
insert into public.report_access(report_code, admin_id) select g.code, i.id from public.report_registry g, t_ids i where i.k = 'person_admin'
   and not exists (select 1 from public.report_access a where a.report_code = g.code and a.admin_id = i.id);
select pg_temp.run_reports('before', 'owner', (select id from t_ids where k = 'owner'), (select array_agg(id) || null::uuid from t_ids where k in ('main', 'other', 'extra')));
select pg_temp.run_reports('before', 'main', (select id from t_ids where k = 'person'), array[null::uuid]);
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.reports_branch_lock_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.my_branch_ids()') is null or to_regprocedure('public.active_branch_id()') is null or to_regprocedure('public.sees_all_branches()') is null
  then raise exception 'مكونات الفروع غير موجودة'; end if;
end $$;

create table public.reports_branch_lock_saved_defs (sig text primary key, def text not null, after_md5 text not null, saved_at timestamptz not null default now());
alter table public.reports_branch_lock_saved_defs enable row level security;
revoke all on public.reports_branch_lock_saved_defs from public, anon, authenticated;

create function public.report_branch_locked() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and not public.sees_all_branches() $$;

create function public.report_branch_for(p_branch uuid) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare mine uuid[]; one uuid;
begin
  if not public.report_branch_locked() then return p_branch; end if;
  mine := public.my_branch_ids();
  one := coalesce(p_branch, public.active_branch_id(), mine[1]);
  if one is null or not coalesce(one = any(mine), false) then raise exception 'هذا التقرير متاح لفرعك فقط' using errcode = '42501'; end if;
  return one;
end $$;

-- the stores of a branch; a store with no branch belongs to the default branch, and only its own people get it added here
create function public.report_locations_for(p_branch uuid) returns table(location_id uuid, location text, location_kind text, branch_name text, is_pharmacy boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  select l.* from public.report_locations(p_branch) l
  union
  select l.* from public.report_locations(null) l join public.inventory_locations x on x.id = l.location_id
   where x.branch_id is null and p_branch = public.default_branch_id() and public.report_branch_locked() $$;
revoke all on function public.report_branch_locked(), public.report_branch_for(uuid), public.report_locations_for(uuid) from public, anon, authenticated;

do $patch$
declare f record; e record; o oid; d text; m text; n int; k int := 0;
begin
  -- function, md5 of its text now (pg_proc.prosrc), a second accepted text (the same function after 20261229310000 of the stores), and whether it takes the gate line
  for f in select * from (values
    ('public.report_ad_funnel(date,date,uuid)', '68e9f1a5091f13936c4b5ff8c37580e0', null, true),
    ('public.report_adjustments_log(date,date,uuid,text)', 'a040541f22a6e12b0161e28f756a5e95', null, true),
    ('public.report_ar_aging(date,uuid)', '9a0d2eddc98ce1664d6f35776031b010', null, true),
    ('public.report_attendance_summary(date,date,uuid)', 'fb6ad405d0048b8ebf1587354a4b1dcb', null, true),
    ('public.report_avg_case_value(date,date,uuid,jsonb)', 'e8609b017640fbb7eaee5c5ae79e227c', null, true),
    ('public.report_balance_sheet(date,uuid)', '57485c1619d24bffbc8190dca8a4454d', null, true),
    ('public.report_branch_pnl(date,date,uuid)', '92e90ef4c1304c7e8c36fa675fa67ec5', null, true),
    ('public.report_case_filters(uuid)', 'cf1b97ead973edfb662740a3afd078a5', null, true),
    ('public.report_case_statement(date,date,uuid,jsonb)', 'fd418e584997b6360d700865ba5a6ee9', null, true),
    ('public.report_cases_by_department(date,date,uuid,jsonb)', '8caa0d2b524adce963e273e89da7f65a', null, true),
    ('public.report_cases_by_doctor(date,date,uuid,jsonb)', 'd60123a8de7d4638542e66a0922af6da', null, true),
    ('public.report_cases_by_employee(date,date,uuid,jsonb)', '54b19fd3d0cea94a013718a3e5b0d074', null, true),
    ('public.report_cases_compare(date,date,uuid,jsonb)', '535f5a8ae14b6df6914bcfb2abbd8d82', null, true),
    ('public.report_cash_closing(date,date,uuid)', 'd689a917c6a51bc382a8ceb32b15347c', null, true),
    ('public.report_cash_flow(date,date,uuid)', 'de49d03c9a27efd5c3bd13bad9e12f74', null, true),
    ('public.report_cashier_variance(date,date,uuid)', 'dfe4baf614500c42e3a32a0a1c3b6d98', null, true),
    ('public.report_claim_adjustments(date,date,uuid)', '029d692b33681cc54637a24f6f363331', null, true),
    ('public.report_claims_monthly(date,date,uuid)', 'bb3af9c8d538d4f4925fc101d7a6ef61', null, true),
    ('public.report_daily_flash(date,uuid)', '0b2d0018366cde637ec1d987f71a4fbc', 'e9b58af2be9dcd0b1596c1dc279afe63', true),
    ('public.report_deferred_revenue(date,uuid)', 'd1d2afa3b1051809821eee9a77bc61e6', null, true),
    ('public.report_device_roi(date,date,uuid)', '9dca4e39569515bcddb87819f7655136', null, true),
    ('public.report_discounts_by_employee(date,date,uuid,jsonb)', '47608d3b58bdffc016643cb158e4a31f', null, true),
    ('public.report_doctor_dues(date,date,uuid,uuid)', 'aba88eba262c17cde1b4773a5123ed2b', null, true),
    ('public.report_entity_profitability(date,date,uuid)', '94ef9876ef8c7200f19ff46d6d722985', null, true),
    ('public.report_fixed_assets(date,date,uuid)', '91744e446159bdf9515be7dd8c7ba451', null, true),
    ('public.report_gna_expenses(date,date,uuid)', 'f200b96ac3b854bfb0125859807425a9', null, true),
    ('public.report_lead_response(date,date,uuid)', '8bdf1314b9befa4adc1d98a5f36e5d7a', null, true),
    ('public.report_lost_followups(date,date,uuid,jsonb)', '36dc84820365f9c03e0bd09cf2a3b464', null, true),
    ('public.report_medicines_consumption(date,date,uuid)', '7a3858637d0be0a6ee877ca01caea2e6', null, true),
    ('public.report_no_show_by_doctor(date,date,uuid)', 'eda2b141823736feed60b2509a4bf41b', null, true),
    ('public.report_nursing_variance(date,date,uuid)', '6981f51a7cbd0cf18abf50001d77c977', null, true),
    ('public.report_patient_balances(date,uuid)', 'cc3ec8341cf84486ace81f0557463334', null, true),
    ('public.report_patient_sources(date,date,uuid)', '45c0aade0761eb322cc0aa4e4184deba', null, true),
    ('public.report_peak_hours(date,date,uuid,jsonb)', 'f520015d1a88b94b88ab069349ef1a19', null, true),
    ('public.report_referral_efficiency(date,date,uuid)', '09c8654a4787dc49bb78bb6bdfc1ca07', null, true),
    ('public.report_revenue_by_doctor(date,date,uuid,jsonb)', '9a0dc22e7dce207ccffe9a1021b2c87a', null, true),
    ('public.report_service_margin(date,date,uuid)', '03589e0a3e4ecde7cbbca3b1617a3c77', null, true),
    ('public.report_service_profit(date,date,uuid)', '2a1eb794f9324c41ac555987e85098a1', null, true),
    ('public.report_slot_occupancy(date,date,uuid)', 'cf1a857a55ecf6d39a2f8d22c9d34696', null, true),
    ('public.report_social_cases(date,date,uuid)', 'ebea7a65b3f0ddfd91f352feb40d79c9', null, true),
    ('public.report_social_cases_detail(date,date,uuid)', '02e3e9ab75725e56b0c4981424aae953', null, true),
    ('public.report_staff_productivity(date,date,uuid)', '2ce0047c45cd63cf99a3963e7bfe9149', null, true),
    ('public.report_stock_shortage_expiry(date,uuid)', '297b7957daf4cdc540cfa59c59272bdf', null, true),
    ('public.report_supplies_consumption(date,date,uuid)', '302d98a57d1a2e2812109b6d6ff6b4a4', null, true),
    ('public.report_targets_vs_actual(date,uuid)', 'd95ec2514d64be4eab852df4bbfd7743', null, true),
    ('public.report_tax_position(date,date,uuid)', '222814055c1a53d0d36843c8964ea485', null, true),
    ('public.report_top_services(date,date,uuid,jsonb)', '824bd11dc0da69ae6f780240382cfc1b', null, true),
    ('public.report_unbilled_services(date,date,uuid)', '99e665e11f68ee6f63a1a76272ac20eb', null, true),
    ('public.report_waiting_time(date,date,uuid)', 'df9a1ad7ea7a1f1f19832eb95b329bc4', null, true),
    ('public.report_catalog()', '82b8b945871202fcd2331de26623b609', null, false),
    ('public.report_doctor_day(date,text)', '36c840bf397c647f68e804fea26ee4e2', null, false),
    ('public.report_gl(uuid)', '72f2c268095fa769dd78bba48f2fa75b', null, false),
    ('public.report_stock_out(date,date,uuid)', '9b611503b587b060a6ff8aa8cd728828', null, false),
    ('public.report_targets_admin(text,jsonb)', '69c6e91413bc3fcb1f06e2a535af97c1', null, false)) t(sig, before_, or_, gate) loop
    o := to_regprocedure(f.sig);
    if o is null then raise exception 'الدالة % غير موجودة. لم يُطبَّق شيء', f.sig; end if;
    select md5(p.prosrc) into m from pg_proc p where p.oid = o;
    if m <> f.before_ and m is distinct from f.or_ then raise exception 'نص الدالة % مختلف عن المتوقع (%). لم يُطبَّق شيء', f.sig, m; end if;
    d := pg_get_functiondef(o);
    insert into public.reports_branch_lock_saved_defs(sig, def, after_md5) values (f.sig, d, '');
    if f.gate then
      if d !~ '\n\s*begin\n' then raise exception 'لا توجد بداية للدالة %. لم يُطبَّق شيء', f.sig; end if;
      d := regexp_replace(d, '(\n\s*begin\n)', E'\\1  p_branch := public.report_branch_for(p_branch);   -- a person locked to branches reads only their own\n');
    end if;
    -- the lines that change besides the gate, each found the expected number of times
    for e in select * from (values
      ('public.report_supplies_consumption(date,date,uuid)', 1, $x$report_supplies_consumption_full(p_from, p_to, p_branch)$x$,
        $x$report_supplies_consumption_full(p_from, p_to, public.report_branch_for(p_branch))$x$),
      ('public.report_medicines_consumption(date,date,uuid)', 1, $x$report_medicines_consumption_full(p_from, p_to, p_branch)$x$,
        $x$report_medicines_consumption_full(p_from, p_to, public.report_branch_for(p_branch))$x$),
      ('public.report_nursing_variance(date,date,uuid)', 1, $x$report_nursing_variance_full(p_from, p_to, p_branch)$x$,
        $x$report_nursing_variance_full(p_from, p_to, public.report_branch_for(p_branch))$x$),
      ('public.report_service_profit(date,date,uuid)', 1, $x$service_profit_before_transport(p_from, p_to, p_branch)$x$,
        $x$service_profit_before_transport(p_from, p_to, public.report_branch_for(p_branch))$x$),
      ('public.report_gl(uuid)', 1, $x$(public.my_admin_id() is null or public.sees_all_branches() or coalesce(eb.branch_id = any(public.my_branch_ids()), false))$x$,
        $x$((select public.my_admin_id()) is null or (select public.sees_all_branches()) or coalesce(eb.branch_id = any((select public.my_branch_ids())::uuid[]), false))$x$),
      ('public.report_branch_pnl(date,date,uuid)', 1, $x$'unallocated', case when p_branch is null then null$x$,
        $x$'unallocated', case when p_branch is null or public.report_branch_locked() then null$x$),
      ('public.report_balance_sheet(date,uuid)', 1, $x$from public.report_gl(null) where day <= d $x$,
        $x$from public.report_gl(case when public.report_branch_locked() then p_branch end) where in_branch and day <= d $x$),
      ('public.report_balance_sheet(date,uuid)', 1, $x$public.report_gl_health(null)$x$,
        $x$public.report_gl_health(case when public.report_branch_locked() then p_branch end)$x$),
      ('public.report_balance_sheet(date,uuid)', 1, $x$'scope', 'company'$x$,
        $x$'scope', case when public.report_branch_locked() then 'branch' else 'company' end$x$),
      ('public.report_fixed_assets(date,date,uuid)', 1, $x$from public.report_gl(null) where account like '12%' or account = '5221')$x$,
        $x$from public.report_gl(case when public.report_branch_locked() then p_branch end) where in_branch and (account like '12%' or account = '5221'))$x$),
      ('public.report_fixed_assets(date,date,uuid)', 1, $x$public.report_gl_health(null)$x$,
        $x$public.report_gl_health(case when public.report_branch_locked() then p_branch end)$x$),
      ('public.report_fixed_assets(date,date,uuid)', 1, $x$'scope', 'company'$x$,
        $x$'scope', case when public.report_branch_locked() then 'branch' else 'company' end$x$),
      ('public.report_tax_position(date,date,uuid)', 1, $x$from public.report_gl(null) where account like '214%' or account = '1143')$x$,
        $x$from public.report_gl(case when public.report_branch_locked() then p_branch end) where in_branch and (account like '214%' or account = '1143'))$x$),
      ('public.report_tax_position(date,date,uuid)', 1, $x$public.report_gl_health(null)$x$,
        $x$public.report_gl_health(case when public.report_branch_locked() then p_branch end)$x$),
      ('public.report_tax_position(date,date,uuid)', 1, $x$'scope', 'company'$x$,
        $x$'scope', case when public.report_branch_locked() then 'branch' else 'company' end$x$),
      ('public.report_attendance_summary(date,date,uuid)', 1, $x$from ids i join clinic_people.people p on p.id = i.person_id
$x$,
        $x$from ids i join clinic_people.people p on p.id = i.person_id and ((select not public.report_branch_locked()) or p.branch_id = p_branch)
$x$),
      ('public.report_attendance_summary(date,date,uuid)', 1, $x$'scope', 'company'$x$,
        $x$'scope', case when public.report_branch_locked() then 'branch' else 'company' end$x$),
      ('public.report_adjustments_log(date,date,uuid,text)', 1, $x$where p_branch is null and r.kind in ('refund', 'void')$x$,
        $x$where (p_branch is null or ((select public.report_branch_locked()) and r.branch_id = p_branch)) and r.kind in ('refund', 'void')$x$),
      ('public.report_stock_out(date,date,uuid)', 1, $x$join public.report_locations(p_branch) loc$x$,
        $x$join public.report_locations_for(p_branch) loc$x$),
      ('public.report_stock_shortage_expiry(date,uuid)', 2, $x$join public.report_locations(p_branch)$x$,
        $x$join public.report_locations_for(p_branch)$x$),
      ('public.report_doctor_day(date,text)', 1, $x$join public.report_workspaces(null) w on w.workspace_id = a.workspace_id$x$,
        $x$join public.report_workspaces(case when v_preview and nullif(btrim(p_doctor_key), '') is not null then public.report_branch_for(null) end) w on w.workspace_id = a.workspace_id$x$),
      ('public.report_doctor_day(date,text)', 1, $x$join public.report_workspaces(null) w on w.workspace_id = pr.workspace_id$x$,
        $x$join public.report_workspaces(public.report_branch_for(null)) w on w.workspace_id = pr.workspace_id$x$),
      ('public.report_targets_admin(text,jsonb)', 1, $x$  if p_action = 'set' then
$x$,
        $x$  if p_action = 'set' then
    if nullif(p_payload->>'branch_id', '') is not null then perform public.report_branch_for((p_payload->>'branch_id')::uuid); end if;
$x$),
      ('public.report_targets_admin(text,jsonb)', 1, $x$where (t.month = v_month or t.month is null) and t.status <> 'rejected'), '[]'::jsonb)$x$,
        $x$where (t.month = v_month or t.month is null) and t.status <> 'rejected'
                  and (t.branch_id is null or not public.report_branch_locked() or t.branch_id = any(public.my_branch_ids()))), '[]'::jsonb)$x$),
      ('public.report_targets_admin(text,jsonb)', 1, $x$from public.inventory_branches where active)$x$,
        $x$from public.inventory_branches where active and (not public.report_branch_locked() or id = any(public.my_branch_ids())))$x$),
      ('public.report_catalog()', 1, $x$from public.inventory_branches b where b.active), '[]'::jsonb),$x$,
        $x$from public.inventory_branches b where b.active and (not public.report_branch_locked() or b.id = any(public.my_branch_ids()))), '[]'::jsonb),
    'branch_locked', public.report_branch_locked(), 'branch_id', case when public.report_branch_locked() then public.report_branch_for(null) end,$x$)) x(sig, times, a, b) where x.sig = f.sig loop
      n := (length(d) - length(replace(d, e.a, ''))) / length(e.a);
      if n <> e.times then raise exception 'سطر التعديل في % موجود % مرة. لم يُطبَّق شيء', f.sig, n; end if;
      d := replace(d, e.a, e.b); k := k + 1;
    end loop;
    execute d;
    update public.reports_branch_lock_saved_defs s set after_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = o) where s.sig = f.sig;
  end loop;
  if k <> 26 then raise exception 'عدد التعديلات % غير المتوقع. لم يُطبَّق شيء', k; end if;
end $patch$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.run_reports('after', 'owner', (select id from t_ids where k = 'owner'), (select array_agg(id) || null::uuid from t_ids where k in ('main', 'other', 'extra')));
do $$
declare p uuid := (select id from t_ids where k = 'person'); pa uuid := (select id from t_ids where k = 'person_admin'); brs uuid[]; k_ text;
begin
  select array_agg(id) || null::uuid into brs from t_ids where k in ('main', 'other', 'extra');
  foreach k_ in array array['main', 'other', 'extra', 'two'] loop
    delete from public.admin_branches where admin_id = pa;
    insert into public.admin_branches(admin_id, branch_id) select pa, id from t_ids where k = k_ or (k_ = 'two' and k in ('other', 'extra'));
    perform pg_temp.run_reports('after', k_, p, brs);
  end loop;
end $$;
do $$
declare bad text; r record; own uuid[];
begin
  select string_agg(distinct a.fn, ', ') into bad from t_res a join t_res b on b.run = 'after' and b.who = 'owner' and b.fn = a.fn and b.br is not distinct from a.br
   where a.run = 'before' and a.who = 'owner' and (a.ok <> b.ok or a.o is distinct from b.o);
  if bad is not null then raise exception 'FAIL 1: the owner''s report changed: %', bad; end if;
  raise notice 'PASS 1: % reports, the owner''s answers are identical for all branches and for each branch', (select count(distinct fn) from t_res where run = 'after');
  for r in select w.who, array_agg(i.id) ids from (values ('main','main'),('other','other'),('extra','extra'),('two','other'),('two','extra')) w(who, k) join t_ids i on i.k = w.k group by w.who loop
    own := r.ids;
    select string_agg(distinct fn, ', ') into bad from t_res where run = 'after' and who = r.who and br is not null and not br = any(own) and (ok or o <> to_jsonb('42501'::text));
    if bad is not null then raise exception 'FAIL 2 (%): a branch outside their own was answered: %', r.who, bad; end if;
    select string_agg(distinct a.fn, ', ') into bad from t_res a where a.run = 'after' and a.who = r.who and a.br is null
       and not exists (select 1 from t_res b where b.run = 'after' and b.who = r.who and b.fn = a.fn and b.br = any(own) and b.o is not distinct from a.o);
    if bad is not null then raise exception 'FAIL 3 (%): no branch asked for is not their own branch: %', r.who, bad; end if;
    select string_agg(distinct a.fn, ', ') into bad from t_res a join t_res b on b.run = 'after' and b.who = 'owner' and b.fn = a.fn and b.br = a.br
     where a.run = 'after' and a.who = r.who and a.br = any(own) and a.ok and a.o is distinct from b.o;
    raise notice 'PASS 2+3 (%): refused outside, own branch inside. Reports that differ from the owner''s view of the branch (expected: adjustments, attendance, statements, stock of the main branch, cost columns): %', r.who, coalesce(bad, 'none');
  end loop;
  if exists (select 1 from t_res where run = 'after' and who <> 'owner' and fn = 'report_branch_pnl' and ok and coalesce(o->'unallocated', 'null') <> 'null'::jsonb) then raise exception 'FAIL 4: totals of other branches were sent'; end if;
  raise notice 'PASS 4: no totals outside the branch in the income statement of a locked person';
  for r in select a.fn, (select string_agg(k, ', ') from jsonb_object_keys(a.o || b.o) k where a.o->k is distinct from b.o->k) keys from t_res a join t_res b on b.run = 'after' and b.who = 'main' and b.fn = a.fn and b.br is null
            where a.run = 'before' and a.who = 'main' and a.ok and b.ok and jsonb_typeof(a.o) = 'object' and a.o is distinct from b.o loop
    raise notice 'INFO main branch person, default view, before / after: % differs in: %', r.fn, r.keys;
  end loop;
  for r in select b.fn, max(b.ms) filter (where b.run = 'before') before_ms, max(b.ms) filter (where b.run = 'after') after_ms from t_res b where who = 'owner' group by 1 order by 2 desc limit 10 loop
    raise notice 'INFO slowest call: % % ms -> % ms', r.fn, r.before_ms, r.after_ms;
  end loop;
end $$;
rollback;
