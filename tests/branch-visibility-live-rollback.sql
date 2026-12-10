-- Live dry-run for 20261210120000_branch_visibility.sql (Zamzam step 1 / PR 3 — who sees which branch; owner «كل واحد يشوف فرعه … الناس
-- الوحيدة اللي بتشوف كل الفروع الملاك والمدير المالي»). ONE transaction ending in ROLLBACK, run as postgres BEFORE the migration is live.
-- Nothing is kept. The migration body is copied verbatim between the markers (tests/branch-visibility-sql.cjs checks it). Reads only.
-- Real accounts: the first active super_admin, financial_manager, general_manager and accountant (primary role), and a plain reception
-- account (docs/LIVE-TESTS.md snippet).
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   super_admin and financial_manager: sees_all = true, can_switch, my_branch_ids = every finance branch;
--   general_manager: sees_all false after (true before — removed by the owner's order), my_branch_ids = their branch(es) only;
--   accountant and reception: sees_all false, their branch only;
--   report_gl as the GM with no branch: only lines of the GM's branches; as the FM: every line (= the cron / service view).
begin;
create temp table bv_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table bv_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table bv_before(label text, sees_all boolean) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid; r record;
begin
  insert into bv_people select 'super_admin', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into bv_people select 'financial_manager', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
  insert into bv_people select 'general_manager', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'general_manager' order by xa.created_at, xa.id limit 1;
  insert into bv_people select 'accountant', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'accountant' order by xa.created_at, xa.id limit 1;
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
  insert into bv_people values ('reception', rec_admin, rec_uid);
  for r in select * from bv_people loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    insert into bv_before values (r.label, public.sees_all_branches());
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.branch_visibility_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.sees_all_branches()') is null or to_regprocedure('public.report_gl(uuid)') is null
     or to_regprocedure('public.my_branch_ids()') is null or to_regprocedure('public.has_role(text)') is null
  then raise exception 'مكونات الفروع أو التقارير مش موجودة'; end if;
end $$;

create table public.branch_visibility_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table public.branch_visibility_saved_defs enable row level security;
revoke all on public.branch_visibility_saved_defs from public, anon, authenticated;
insert into public.branch_visibility_saved_defs(name, def) values
  ('sees_all_branches', pg_get_functiondef('public.sees_all_branches()'::regprocedure)),
  ('report_gl', pg_get_functiondef('public.report_gl(uuid)'::regprocedure));

create or replace function public.sees_all_branches() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;

do $$
declare d text := pg_get_functiondef('public.report_gl(uuid)'::regprocedure); n int;
  a text := '(p_branch is null or coalesce(eb.branch_id = p_branch, false))';
  b text := '(p_branch is null or coalesce(eb.branch_id = p_branch, false)) and (public.my_admin_id() is null or public.sees_all_branches() or coalesce(eb.branch_id = any(public.my_branch_ids()), false))';
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في report_gl اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
do $t$
declare r record; v boolean; ids uuid[]; allb uuid[]; mine_n bigint; all_n bigint; gm_ids uuid[]; was boolean;
begin
  select coalesce(array_agg(id order by id), '{}') into allb from clinic_finance.branch_list where active;
  select count(*) into all_n from public.report_gl(null) where in_branch;
  for r in select * from bv_people order by label loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    v := public.sees_all_branches(); ids := public.my_branch_ids();
    select b.sees_all into was from bv_before b where b.label = r.label;
    if r.label in ('super_admin', 'financial_manager') then
      insert into bv_res(step, ok, detail) values (r.label || ': sees every branch', v and (select array_agg(x order by x) from unnest(ids) x) = allb, 'branches ' || cardinality(ids));
      select count(*) into mine_n from public.report_gl(null) where in_branch;
      insert into bv_res(step, ok, detail) values (r.label || ': report_gl = every line', mine_n = all_n, mine_n || ' / ' || all_n);
    else
      insert into bv_res(step, ok, detail) values (r.label || ': only own branch(es)' || case when r.label = 'general_manager' then ' (was all: ' || coalesce(was::text, '?') || ' — removed by the owner)' else '' end,
        not v and cardinality(ids) >= 1 and (select array_agg(x order by x) from unnest(ids) x) <> allb or (not v and cardinality(allb) = 1), 'branches ' || cardinality(ids));
      select count(*) into mine_n from public.report_gl(null) where in_branch;
      insert into bv_res(step, ok, detail) values (r.label || ': report_gl only own-branch lines',
        mine_n = (select count(*) from public.report_gl(null) g join clinic_finance.entries e on e.id = g.entry_id where e.branch_id = any(ids)), mine_n || ' of ' || all_n);
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
select n, step, ok, left(detail, 300) detail from bv_res order by n;
select bool_and(ok) as all_ok, count(*) as checks from bv_res;
rollback;
