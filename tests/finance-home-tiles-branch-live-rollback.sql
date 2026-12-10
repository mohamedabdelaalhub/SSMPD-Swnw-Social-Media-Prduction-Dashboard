-- Live dry-run for 20261210440000_finance_home_tiles_branch.sql (Accounts HOME tiles per branch; owner 2026-12-10 with «زمزم» picked:
-- «مستحقات الأطباء 10,518.02 ج — 18 أطباء» was Sono's — «الحاجات دي كلها المفروض ما تظهرش في زمزم»). ONE transaction ending in ROLLBACK.
-- The migration body is copied verbatim between the markers (tests/finance-home-tiles-branch-sql.cjs checks it).
-- Real accounts: first super_admin (no «Admin Test»), first financial_manager, a plain accountant (admin_branches = Sono inside the txn);
-- «sa_all» / «sa_sono» / «sa_zamzam» = the super_admin with no branch / Sono / Zamzam picked; cron = no claims.
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   A. clinic_finance_overview() (minus generated_at) byte-identical before / after for accountant, FM, sa_all, sa_sono, cron.
--   B. sa_zamzam: every tile 0 / empty — cash on hand 0, today's collections 0, doctor dues 0 (was Sono's before the body), pending
--      requests 0, no «needs», expenses of the month empty.
--   C. the Sono accountant cannot get Zamzam / other totals directly: overview with ssmpd.doctor_branch forced to Zamzam is refused (42501).
begin;
create temp table fh_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table fh_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table fh_out(phase text, label text, body text) on commit drop;
do $p$
declare acc_admin uuid; acc_uid uuid;
begin
  if to_regclass('clinic_finance.branch_scope_a_saved_defs') is null then raise exception 'PR A must be live first'; end if;
  insert into fh_people select 'sa', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  insert into fh_people select 'fm', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'financial_manager' order by xa.created_at, xa.id limit 1;
  select xr_a.id, xr_a.user_id into acc_admin, acc_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if acc_admin is null then raise exception 'no plain accountant account to test with'; end if;
  insert into fh_people values ('accountant', acc_admin, acc_uid);
  if (select count(*) from fh_people) <> 3 then raise exception 'missing a test account'; end if;
  delete from public.admin_branches where admin_id = acc_admin;
  insert into public.admin_branches(admin_id, branch_id) values (acc_admin, public.default_branch_id());
end $p$;
create function pg_temp.fh_sign(p_label text) returns void language plpgsql as $f$
declare who text := case when p_label like 'sa\_%' then 'sa' else p_label end; u uuid; a uuid;
begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if p_label = 'cron' then return; end if;
  select fp.admin_id, fp.user_id into a, u from fh_people fp where fp.label = who;
  if p_label like 'sa\_%' then
    delete from public.admin_active_branch where admin_id = a;
    if p_label <> 'sa_all' then
      insert into public.admin_active_branch(admin_id, branch_id)
        values (a, case p_label when 'sa_sono' then public.default_branch_id() else 'b0000000-0000-4000-8000-000000000002'::uuid end);
    end if;
  end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
end $f$;
create function pg_temp.fh_call(p_sql text) returns text language plpgsql as $f$
declare v jsonb;
begin
  execute p_sql into v; return coalesce(v::text, 'null');
exception when others then return 'ERR ' || sqlstate || ' ' || sqlerrm;
end $f$;
create function pg_temp.fh_collect(p_phase text, p_label text) returns void language plpgsql as $f$
begin
  perform pg_temp.fh_sign(p_label);
  insert into fh_out values (p_phase, p_label, pg_temp.fh_call('select public.clinic_finance_overview() - ''generated_at'''));
  perform pg_temp.fh_sign('cron');
end $f$;
select pg_temp.fh_collect('before', x) from unnest(array['accountant','fm','sa_all','sa_sono','cron','sa_zamzam']) x;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.home_tiles_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.branch_scope_a_saved_defs') is null or to_regprocedure('clinic_finance.doctor_view_branches()') is null
  then raise exception 'طبّق 20261210150000_finance_branch_scope_a وفصل حسابات الأطباء (#1335) الأول'; end if;
end $$;

create table clinic_finance.home_tiles_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.home_tiles_saved_defs enable row level security;
revoke all on clinic_finance.home_tiles_saved_defs from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  ov text := 'public.clinic_finance_overview()';
begin
  for p in
    select * from (values
      (ov, E'  bv uuid[] := clinic_finance.visible_branches();\n',
           E'  bv uuid[] := clinic_finance.visible_branches();\n  dprev text := coalesce(current_setting(''ssmpd.doctor_branch'', true), '''');\n', 1),
      (ov, 'from clinic_finance.bank_statements;',
           'from clinic_finance.bank_statements where clinic_finance.in_branches(null, bv);', 1),
      (ov, E'    d := clinic_finance.doctor_accounts();\n',
           E'    if bv is not null and cardinality(bv) = 1 and dprev = '''' then perform set_config(''ssmpd.doctor_branch'', bv[1]::text, true); end if;\n'
           || E'    d := clinic_finance.doctor_accounts();\n    perform set_config(''ssmpd.doctor_branch'', dprev, true);\n', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.home_tiles_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 1 then raise exception 'عدد الدوال المعدلة % بدل 1', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.fh_collect('after', x) from unnest(array['accountant','fm','sa_all','sa_sono','cron','sa_zamzam']) x;
insert into fh_res(step, ok, detail)
select 'A same overview: ' || b.label, md5(b.body) = md5(a.body), 'md5 ' || md5(b.body) || case when md5(b.body) <> md5(a.body) then ' → ' || md5(a.body) else '' end
  from fh_out b join fh_out a on a.label = b.label and a.phase = 'after' where b.phase = 'before' and b.label <> 'sa_zamzam' order by b.label;
insert into fh_res(step, ok, detail)
select 'B before the body sa_zamzam saw Sono doctor dues (the owner screenshot)', coalesce((b.body::jsonb#>>'{doctor_dues_now,amount}')::numeric, 0) > 0, b.body::jsonb#>>'{doctor_dues_now,amount}'
  from fh_out b where b.phase = 'before' and b.label = 'sa_zamzam';
insert into fh_res(step, ok, detail)
select 'B sa_zamzam every tile 0 / empty', coalesce((o#>>'{cash_on_hand,amount}')::numeric, 0) = 0 and coalesce((o#>>'{today_collections,amount}')::numeric, 0) = 0
       and coalesce((o#>>'{doctor_dues_now,amount}')::numeric, 0) = 0 and coalesce((o#>>'{doctor_dues_now,doctors}')::int, 0) = 0
       and coalesce((o#>>'{pending_requests,count}')::int, 0) = 0 and coalesce(o->'needs', '[]') = '[]' and coalesce(o->'expenses_month', '[]') = '[]'
       and not exists (select 1 from jsonb_array_elements(coalesce(o->'collections_14d', '[]')) d where (d->>'cash')::numeric + (d->>'card')::numeric + (d->>'insurance')::numeric + (d->>'other')::numeric <> 0),
       left(o::text, 400)
  from (select body::jsonb o from fh_out where phase = 'after' and label = 'sa_zamzam') x;
select pg_temp.fh_sign('accountant');
insert into fh_res(step, ok, detail)
select 'C accountant forcing ssmpd.doctor_branch = Zamzam: refused', v like 'ERR 42501%', v
  from (select pg_temp.fh_call('select (select public.clinic_finance_overview() from (select set_config(''ssmpd.doctor_branch'', ''b0000000-0000-4000-8000-000000000002'', true)) s)') v) x;
select set_config('ssmpd.doctor_branch', '', true);
select pg_temp.fh_sign('cron');
select n, step, ok, detail from fh_res order by n;
select bool_and(ok) as all_ok, count(*) as steps, count(*) filter (where not ok) as failed from fh_res;
rollback;
