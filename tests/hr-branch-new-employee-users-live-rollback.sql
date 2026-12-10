-- Live dry-run for 20261210600000_hr_branch_new_employee_users.sql (owner 2026-12-10 via main chat 8: branch picker when registering a new
-- employee + branch buttons in «المستخدمون والصلاحيات»). ONE transaction ending in ROLLBACK, run as postgres, after H1 (20261210520000)
-- is live. The migration body and the rollback body are copied verbatim between the markers (tests/hr-branch-new-employee-users-sql.cjs).
-- Real accounts: the first super_admin (no «Admin Test»), the plain general_manager; a plain reception login made «HR manager»
-- (has_hr_access, admin_branches = Sono) inside the transaction (docs/LIVE-TESTS.md plain pick). Nothing is sent: hr_save_employee's
-- «new» mode only writes rows (the invite is a separate call, not made here); everything is rolled back.
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   A. hr_new_employee_branches: owner can_pick with every active branch (Sono + Zamzam at least); the Sono-only HR manager → Sono only;
--      the general manager (not a mover) → can_pick false; anon has no EXECUTE on the 3 functions;
--   B. owner creates a file (account «none») in Zamzam through the REAL hr_save_employee → the person is on Zamzam + one
--      people_branch_log row «فرع الموظف عند تسجيله» by the owner; in Sono → no log row;
--   C. the Sono-only HR manager into Zamzam → refused and no person created; the general manager with a branch → refused;
--   D. owner creates a file WITH a new login («new», role reception) in Zamzam → person Zamzam, the new login's admin_branches = Zamzam,
--      the hr_account_jobs row exists (pending); the same request id again → no second person / login / log row;
--      the new login also starts on Zamzam (admin_active_branch);
--   E. admin_users_branches: owner reads every login (count = admins), the HR manager's branches = [Sono] explicit; HR manager refused;
--   G. «إنشاء مستخدم» through the plain hr_save_employee (owner 2026-12-10 «… نتأكد انه هيعمل مستخدم حسب الفرع»): a temp Zamzam person
--      (created in Zamzam) gets a new login → admin_branches = Zamzam only + active Zamzam; signed in as that login (a throw-away auth user
--      bound inside the transaction) my_branch_ids() = [Zamzam], can_see_branch(Sono) false; a temp Sono person's new login → no
--      admin_branches row, signed in: my_branch_ids() = [Sono], can_see_branch(Zamzam) false; Sono unchanged; existing logins untouched;
--   F. the rollback body drops the 3 functions + the trigger + its 2 helpers, H1 stays.
begin;
create temp table fd_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table fd_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table fd_r(n serial, r text) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid;
begin
  insert into fd_people select 'sa', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into fd_people select 'gm', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager'
     and not exists (select 1 from public.admin_extra_roles xe where xe.admin_id = xa.id and xe.role in ('super_admin','financial_manager','owner'))
     and not xa.has_hr_access order by xa.created_at, xa.id limit 1;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  insert into fd_people values ('hr', rec_admin, rec_uid);
  if (select count(*) from fd_people) <> 3 then raise exception 'missing a test account'; end if;
  if not exists (select 1 from clinic_finance.branch_list where id = 'b0000000-0000-4000-8000-000000000002' and active) then raise exception 'Zamzam branch not active'; end if;
  set local session_replication_role = replica;
  update public.admins set has_hr_access = true where id = rec_admin;
  set local session_replication_role = origin;
  delete from public.admin_branches where admin_id = rec_admin;
  insert into public.admin_branches(admin_id, branch_id) values (rec_admin, public.default_branch_id());
end $p$;
create function pg_temp.fd_sign(p_label text) returns void language plpgsql as $f$
declare u uuid;
begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if p_label = 'none' then return; end if;
  select fp.user_id into u from fd_people fp where fp.label = p_label;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
end $f$;
create function pg_temp.fd_try(p_label text, p_sql text) returns text language plpgsql as $f$
declare v jsonb;
begin
  perform pg_temp.fd_sign(p_label);
  begin
    execute p_sql into v;
    perform pg_temp.fd_sign('none'); return coalesce(v::text, 'OK');
  exception when others then perform pg_temp.fd_sign('none'); return 'ERR ' || sqlstate || ' ' || sqlerrm; end;
end $f$;
create function pg_temp.fd_last() returns text language sql as $f$ select r from fd_r order by n desc limit 1 $f$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)') is not null
     or to_regprocedure('public.hr_new_employee_branches()') is not null or to_regprocedure('public.admin_users_branches()') is not null
     or to_regprocedure('clinic_people.login_follow_branch(uuid,uuid)') is not null
    then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.hr_set_employee_branch(uuid,uuid,text)') is null or to_regprocedure('clinic_people.branch_mover()') is null
     or to_regprocedure('public.hr_save_employee(jsonb,text,text,uuid)') is null or to_regprocedure('public.write_branch_id()') is null
     or to_regclass('public.hr_account_jobs') is null or to_regclass('public.admin_active_branch') is null
    then raise exception 'طبّق 20261210520000 (فرع الموظف) الأول'; end if;
end $$;

-- 4) a brand-new login follows its employee's branch (never an existing login, never the default branch)
create function clinic_people.login_follow_branch(p_admin uuid, p_branch uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_admin is null or p_branch is null or p_branch = public.default_branch_id() then return; end if;
  if not exists (select 1 from clinic_finance.branch_list b where b.id = p_branch and b.active) then return; end if;
  if exists (select 1 from public.admin_branches ab where ab.admin_id = p_admin) then return; end if;
  if not exists (select 1 from public.admins a where a.id = p_admin and a.created_at = now() and a.user_id is null) then return; end if;
  insert into public.admin_branches(admin_id, branch_id) values (p_admin, p_branch);
  insert into public.admin_active_branch(admin_id, branch_id) values (p_admin, p_branch)
    on conflict (admin_id) do update set branch_id = excluded.branch_id, updated_at = now();
end $$;
revoke all on function clinic_people.login_follow_branch(uuid, uuid) from public, anon, authenticated;

create function clinic_people.hr_account_jobs_branch() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_people.login_follow_branch(new.admin_id, (select p.branch_id from clinic_people.people p where p.id = new.person_id));
  return new;
end $$;
revoke all on function clinic_people.hr_account_jobs_branch() from public, anon, authenticated;
create trigger hr_account_jobs_branch after insert on public.hr_account_jobs for each row execute function clinic_people.hr_account_jobs_branch();

create function public.hr_new_employee_branches() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); mover boolean; all_ boolean := public.sees_all_branches(); mine uuid[] := public.my_branch_ids();
  lst jsonb; d uuid;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not clinic_people.manage() then raise exception 'تحتاج إدارة الموارد البشرية' using errcode = '42501'; end if;
  mover := clinic_people.branch_mover();
  if not mover then return jsonb_build_object('can_pick', false, 'branches', '[]'::jsonb, 'default_branch_id', null); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name_ar) order by b.sort, b.name_ar), '[]'::jsonb) into lst
    from clinic_finance.branch_list b where b.active and (all_ or b.id = any(mine));
  d := public.write_branch_id();
  if d is null or not exists (select 1 from jsonb_array_elements(lst) x where (x->>'id')::uuid = d) then d := (lst->0->>'id')::uuid; end if;
  return jsonb_build_object('can_pick', jsonb_array_length(lst) > 0, 'branches', lst, 'default_branch_id', d);
end $$;

create function public.hr_save_employee_in_branch(p_payload jsonb, p_mode text default 'existing', p_role text default null,
  p_request_id uuid default gen_random_uuid(), p_branch uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r jsonb; pid uuid; cur uuid; aid uuid; v_name text;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if p_branch is null then return public.hr_save_employee(p_payload, p_mode, p_role, p_request_id); end if;
  if nullif(p_payload->>'id', '') is not null then raise exception 'فرع الموظف الموجود بيتغير من «نقل لفرع تاني» في ملفه'; end if;
  if not clinic_people.branch_mover() then
    raise exception 'اختيار فرع الموظف للملاك والمدير المالي ومدير الموارد البشرية بس' using errcode = '42501'; end if;
  select b.name_ar into v_name from clinic_finance.branch_list b where b.id = p_branch and b.active;
  if v_name is null then raise exception 'اختار الفرع'; end if;
  if not (public.sees_all_branches() or p_branch = any(public.my_branch_ids())) then
    raise exception 'ليس لديك صلاحية على هذا الفرع' using errcode = '42501'; end if;
  r := public.hr_save_employee(p_payload, p_mode, p_role, p_request_id);
  pid := (r->>'person_id')::uuid;
  select p.branch_id, p.admin_id into cur, aid from clinic_people.people p where p.id = pid;
  if not found then raise exception 'الموظف غير موجود'; end if;
  if cur is distinct from p_branch then perform public.hr_set_employee_branch(pid, p_branch, 'فرع الموظف عند تسجيله'); end if;
  if p_mode = 'new' and aid is not null then perform clinic_people.login_follow_branch(aid, p_branch); end if;
  return r || jsonb_build_object('branch_id', p_branch, 'branch_name', v_name);
end $$;

create function public.admin_users_branches() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d uuid := public.default_branch_id();
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not public.has_role('super_admin') then raise exception 'ليس لديك صلاحية' using errcode = '42501'; end if;
  return jsonb_build_object('default_branch_id', d,
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name_ar) order by b.sort, b.name_ar), '[]'::jsonb)
                   from clinic_finance.branch_list b where b.active),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('admin_id', a.id,
        'branch_ids', coalesce((select jsonb_agg(ab.branch_id order by b.sort) from public.admin_branches ab
                                  join clinic_finance.branch_list b on b.id = ab.branch_id and b.active where ab.admin_id = a.id), jsonb_build_array(d)),
        'explicit', exists (select 1 from public.admin_branches ab where ab.admin_id = a.id),
        'sees_all', a.role in ('super_admin', 'financial_manager')
                    or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'financial_manager')),
        'person_branch_id', (select p.branch_id from clinic_people.people p where p.admin_id = a.id order by p.code limit 1))), '[]'::jsonb)
      from public.admins a));
end $$;

revoke all on function public.hr_new_employee_branches(), public.hr_save_employee_in_branch(jsonb, text, text, uuid, uuid),
  public.admin_users_branches() from public, anon;
grant execute on function public.hr_new_employee_branches(), public.hr_save_employee_in_branch(jsonb, text, text, uuid, uuid),
  public.admin_users_branches() to authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<
-- A
insert into fd_r(r) select pg_temp.fd_try('sa', $q$select public.hr_new_employee_branches()$q$);
insert into fd_res(step, ok, detail) select 'A owner picks every active branch', (pg_temp.fd_last()::jsonb->>'can_pick')::boolean
  and jsonb_array_length(pg_temp.fd_last()::jsonb->'branches') = (select count(*) from clinic_finance.branch_list where active)
  and pg_temp.fd_last() like '%b0000000-0000-4000-8000-000000000002%', pg_temp.fd_last();
insert into fd_r(r) select pg_temp.fd_try('hr', $q$select public.hr_new_employee_branches()$q$);
insert into fd_res(step, ok, detail) select 'A Sono-only HR manager → Sono only', (pg_temp.fd_last()::jsonb->>'can_pick')::boolean
  and pg_temp.fd_last()::jsonb->'branches' = jsonb_build_array(jsonb_build_object('id', public.default_branch_id(), 'name', (select name_ar from clinic_finance.branch_list where id = public.default_branch_id())))
  and (pg_temp.fd_last()::jsonb->>'default_branch_id')::uuid = public.default_branch_id(), pg_temp.fd_last();
insert into fd_r(r) select pg_temp.fd_try('gm', $q$select public.hr_new_employee_branches()$q$);
insert into fd_res(step, ok, detail) select 'A general manager cannot pick', pg_temp.fd_last() like 'ERR%' or not (pg_temp.fd_last()::jsonb->>'can_pick')::boolean, pg_temp.fd_last();
insert into fd_res(step, ok, detail) select 'A anon has no EXECUTE', not has_function_privilege('anon', 'public.hr_new_employee_branches()', 'execute')
  and not has_function_privilege('anon', 'public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)', 'execute')
  and not has_function_privilege('anon', 'public.admin_users_branches()', 'execute')
  and has_function_privilege('authenticated', 'public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)', 'execute'), '';
-- B
create temp table fd_cnt on commit drop as select (select count(*) from clinic_people.people) p, (select count(*) from clinic_people.people_branch_log) l;
insert into fd_r(r) select pg_temp.fd_try('sa', $q$select public.hr_save_employee_in_branch('{"kind":"employee","department":"اختبار","full_name":"اختبار مؤقت فرع زمزم جديد","status":"needs_setup"}'::jsonb, 'none', null, gen_random_uuid(), 'b0000000-0000-4000-8000-000000000002')$q$);
insert into fd_res(step, ok, detail) select 'B owner → new file on Zamzam + audited', pg_temp.fd_last() not like 'ERR%'
  and (select p.branch_id from clinic_people.people p where p.full_name = 'اختبار مؤقت فرع زمزم جديد') = 'b0000000-0000-4000-8000-000000000002'
  and exists (select 1 from clinic_people.people_branch_log l join clinic_people.people p on p.id = l.person_id where p.full_name = 'اختبار مؤقت فرع زمزم جديد'
              and l.reason = 'فرع الموظف عند تسجيله' and l.changed_by = (select admin_id from fd_people where label = 'sa') and l.from_branch = public.default_branch_id()), pg_temp.fd_last();
insert into fd_r(r) select pg_temp.fd_try('sa', $q$select public.hr_save_employee_in_branch('{"kind":"employee","department":"اختبار","full_name":"اختبار مؤقت فرع سونو جديد","status":"needs_setup"}'::jsonb, 'none', null, gen_random_uuid(), public.default_branch_id())$q$);
insert into fd_res(step, ok, detail) select 'B owner → Sono, no log row', pg_temp.fd_last() not like 'ERR%'
  and (select p.branch_id from clinic_people.people p where p.full_name = 'اختبار مؤقت فرع سونو جديد') = public.default_branch_id()
  and (select count(*) from clinic_people.people_branch_log) = (select l from fd_cnt) + 1, pg_temp.fd_last();
-- C
insert into fd_r(r) select pg_temp.fd_try('hr', $q$select public.hr_save_employee_in_branch('{"kind":"employee","department":"اختبار","full_name":"اختبار مؤقت فرع ممنوع"}'::jsonb, 'none', null, gen_random_uuid(), 'b0000000-0000-4000-8000-000000000002')$q$);
insert into fd_res(step, ok, detail) select 'C Sono-only HR manager into Zamzam refused, nothing created', pg_temp.fd_last() like 'ERR 42501%ليس لديك صلاحية على هذا الفرع%'
  and not exists (select 1 from clinic_people.people where full_name = 'اختبار مؤقت فرع ممنوع'), pg_temp.fd_last();
insert into fd_r(r) select pg_temp.fd_try('gm', $q$select public.hr_save_employee_in_branch('{"kind":"employee","department":"اختبار","full_name":"اختبار مؤقت مدير عام"}'::jsonb, 'none', null, gen_random_uuid(), public.default_branch_id())$q$);
insert into fd_res(step, ok, detail) select 'C general manager with a branch refused', pg_temp.fd_last() like 'ERR%' and not exists (select 1 from clinic_people.people where full_name = 'اختبار مؤقت مدير عام'), pg_temp.fd_last();
-- D
insert into fd_r(r) select pg_temp.fd_try('sa', $q$select public.hr_save_employee_in_branch('{"kind":"employee","department":"اختبار","full_name":"اختبار مؤقت حساب زمزم","email":"hr-branch-dryrun@invalid.test","phone":"0100000000"}'::jsonb, 'new', 'reception', '7f000000-0000-4000-8000-0000000000b1', 'b0000000-0000-4000-8000-000000000002')$q$);
insert into fd_res(step, ok, detail) select 'D new login in Zamzam: person Zamzam, admin_branches + active Zamzam, job pending', pg_temp.fd_last() not like 'ERR%'
  and (select ab.branch_id from public.admin_active_branch ab join public.admins a on a.id = ab.admin_id where lower(a.email) = 'hr-branch-dryrun@invalid.test') = 'b0000000-0000-4000-8000-000000000002'
  and (select p.branch_id from clinic_people.people p where p.full_name = 'اختبار مؤقت حساب زمزم') = 'b0000000-0000-4000-8000-000000000002'
  and (select array_agg(ab.branch_id) from public.admin_branches ab join public.admins a on a.id = ab.admin_id where lower(a.email) = 'hr-branch-dryrun@invalid.test') = array['b0000000-0000-4000-8000-000000000002'::uuid]
  and exists (select 1 from public.hr_account_jobs where id = '7f000000-0000-4000-8000-0000000000b1'), pg_temp.fd_last();
create temp table fd_cnt2 on commit drop as select (select count(*) from clinic_people.people) p, (select count(*) from clinic_people.people_branch_log) l, (select count(*) from public.admins) a, (select count(*) from public.admin_branches) b;
insert into fd_r(r) select pg_temp.fd_try('sa', $q$select public.hr_save_employee_in_branch('{"kind":"employee","department":"اختبار","full_name":"اختبار مؤقت حساب زمزم","email":"hr-branch-dryrun@invalid.test","phone":"0100000000"}'::jsonb, 'new', 'reception', '7f000000-0000-4000-8000-0000000000b1', 'b0000000-0000-4000-8000-000000000002')$q$);
insert into fd_res(step, ok, detail) select 'D same request again → nothing twice', pg_temp.fd_last() not like 'ERR%'
  and (select count(*) from clinic_people.people) = (select p from fd_cnt2) and (select count(*) from clinic_people.people_branch_log) = (select l from fd_cnt2)
  and (select count(*) from public.admins) = (select a from fd_cnt2) and (select count(*) from public.admin_branches) = (select b from fd_cnt2), pg_temp.fd_last();
-- E
insert into fd_r(r) select pg_temp.fd_try('sa', $q$select public.admin_users_branches()$q$);
insert into fd_res(step, ok, detail) select 'E owner reads every login; HR manager = [Sono] explicit', pg_temp.fd_last() not like 'ERR%'
  and jsonb_array_length(pg_temp.fd_last()::jsonb->'rows') = (select count(*) from public.admins)
  and exists (select 1 from jsonb_array_elements(pg_temp.fd_last()::jsonb->'rows') x where (x->>'admin_id')::uuid = (select admin_id from fd_people where label = 'hr')
              and x->'branch_ids' = jsonb_build_array(public.default_branch_id()) and (x->>'explicit')::boolean), left(pg_temp.fd_last(), 300);
insert into fd_r(r) select pg_temp.fd_try('hr', $q$select public.admin_users_branches()$q$);
insert into fd_res(step, ok, detail) select 'E HR manager refused', pg_temp.fd_last() like 'ERR 42501%', pg_temp.fd_last();
-- G
create temp table fd_ab_before on commit drop as select md5(coalesce(string_agg(admin_id::text || ':' || branch_id::text, '|' order by admin_id, branch_id), '')) m from public.admin_branches
  where admin_id not in (select a.id from public.admins a where lower(a.email) like 'hr-branch-%@invalid.test');
insert into fd_r(r) select pg_temp.fd_try('sa', $q$select public.hr_save_employee_in_branch('{"kind":"employee","department":"اختبار","full_name":"اختبار مؤقت ملف زمزم للحساب","status":"needs_setup"}'::jsonb, 'none', null, gen_random_uuid(), 'b0000000-0000-4000-8000-000000000002')$q$);
insert into fd_r(r) select pg_temp.fd_try('sa', format($q$select public.hr_save_employee('{"kind":"employee","department":"اختبار","id":"%s","full_name":"اختبار مؤقت ملف زمزم للحساب","email":"hr-branch-zm2@invalid.test","phone":"0100000001","status":"needs_setup","revision":%s}'::jsonb, 'new', 'reception', '7f000000-0000-4000-8000-0000000000b2')$q$,
  (select id from clinic_people.people where full_name = 'اختبار مؤقت ملف زمزم للحساب'), (select revision from clinic_people.people where full_name = 'اختبار مؤقت ملف زمزم للحساب')));
insert into fd_res(step, ok, detail) select 'G Zamzam file + «إنشاء مستخدم» (plain hr_save_employee) → login Zamzam only + active Zamzam', pg_temp.fd_last() not like 'ERR%'
  and (select array_agg(ab.branch_id) from public.admin_branches ab join public.admins a on a.id = ab.admin_id where lower(a.email) = 'hr-branch-zm2@invalid.test') = array['b0000000-0000-4000-8000-000000000002'::uuid]
  and (select ab.branch_id from public.admin_active_branch ab join public.admins a on a.id = ab.admin_id where lower(a.email) = 'hr-branch-zm2@invalid.test') = 'b0000000-0000-4000-8000-000000000002', pg_temp.fd_last();
insert into fd_r(r) select pg_temp.fd_try('sa', $q$select public.hr_save_employee('{"kind":"employee","department":"اختبار","full_name":"اختبار مؤقت ملف سونو للحساب","email":"hr-branch-so2@invalid.test","phone":"0100000002","status":"needs_setup"}'::jsonb, 'new', 'reception', '7f000000-0000-4000-8000-0000000000b3')$q$);
insert into fd_res(step, ok, detail) select 'G Sono file + new login → no admin_branches / active row (default rule, as before)', pg_temp.fd_last() not like 'ERR%'
  and (select p.branch_id from clinic_people.people p where p.full_name = 'اختبار مؤقت ملف سونو للحساب') = public.default_branch_id()
  and not exists (select 1 from public.admin_branches ab join public.admins a on a.id = ab.admin_id where lower(a.email) = 'hr-branch-so2@invalid.test')
  and not exists (select 1 from public.admin_active_branch ab join public.admins a on a.id = ab.admin_id where lower(a.email) = 'hr-branch-so2@invalid.test'), pg_temp.fd_last();
-- sign in as the two new logins (throw-away auth users bound inside this transaction)
do $g$ declare k text; e text; u uuid; begin
  foreach k in array array['zm2', 'so2'] loop
    e := 'hr-branch-' || k || '@invalid.test'; u := case k when 'zm2' then '7f000000-0000-4000-8000-0000000000c2'::uuid else '7f000000-0000-4000-8000-0000000000c3'::uuid end;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', e, now(), now());
    set local session_replication_role = replica;
    update public.admins set user_id = u where lower(email) = e;
    set local session_replication_role = origin;
    insert into fd_people values (k, (select id from public.admins where lower(email) = e), u);
  end loop;
end $g$;
insert into fd_r(r) select pg_temp.fd_try('zm2', $q$select jsonb_build_object('mine', public.my_branch_ids(), 'sono', public.can_see_branch(public.default_branch_id()), 'zm', public.can_see_branch('b0000000-0000-4000-8000-000000000002'))$q$);
insert into fd_res(step, ok, detail) select 'G the Zamzam login sees Zamzam only', pg_temp.fd_last()::jsonb->'mine' = '["b0000000-0000-4000-8000-000000000002"]'::jsonb
  and not (pg_temp.fd_last()::jsonb->>'sono')::boolean and (pg_temp.fd_last()::jsonb->>'zm')::boolean, pg_temp.fd_last();
insert into fd_r(r) select pg_temp.fd_try('so2', $q$select jsonb_build_object('mine', public.my_branch_ids(), 'sono', public.can_see_branch(public.default_branch_id()), 'zm', public.can_see_branch('b0000000-0000-4000-8000-000000000002'))$q$);
insert into fd_res(step, ok, detail) select 'G the Sono login sees Sono only (no Zamzam data)', pg_temp.fd_last()::jsonb->'mine' = jsonb_build_array(public.default_branch_id())
  and (pg_temp.fd_last()::jsonb->>'sono')::boolean and not (pg_temp.fd_last()::jsonb->>'zm')::boolean, pg_temp.fd_last();
insert into fd_res(step, ok, detail) select 'G every other login''s branches untouched', b.m = (select md5(coalesce(string_agg(admin_id::text || ':' || branch_id::text, '|' order by admin_id, branch_id), '')) from public.admin_branches
  where admin_id not in (select a.id from public.admins a where lower(a.email) like 'hr-branch-%@invalid.test')), '' from fd_ab_before b;
-- F
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)') is null then raise exception 'الملف ده مش متطبق'; end if;
end $$;
drop function public.admin_users_branches();
drop function public.hr_save_employee_in_branch(jsonb, text, text, uuid, uuid);
drop function public.hr_new_employee_branches();
drop trigger hr_account_jobs_branch on public.hr_account_jobs;
drop function clinic_people.hr_account_jobs_branch();
drop function clinic_people.login_follow_branch(uuid, uuid);
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into fd_res(step, ok, detail) select 'F rollback drops the 3 functions + trigger + helpers, H1 stays',
  to_regprocedure('public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)') is null and to_regprocedure('public.hr_new_employee_branches()') is null
  and to_regprocedure('clinic_people.login_follow_branch(uuid,uuid)') is null and not exists (select 1 from pg_trigger where tgname = 'hr_account_jobs_branch')
  and to_regprocedure('public.admin_users_branches()') is null and to_regprocedure('public.hr_set_employee_branch(uuid,uuid,text)') is not null, '';
select n, step, ok, left(detail, 200) as detail from fd_res order by n;
select 'all_ok' as part, bool_and(ok) as all_ok, count(*) as checks from fd_res;
rollback;
