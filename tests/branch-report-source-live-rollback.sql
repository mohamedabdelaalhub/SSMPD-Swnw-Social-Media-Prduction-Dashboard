-- Live dry-run for 20261210110000_branch_report_source.sql (Zamzam step 1 / PR 2 — one branch source for the reports). ONE transaction
-- ending in ROLLBACK, run as postgres BEFORE the migration is live. Nothing is kept. The migration body is copied verbatim between the markers
-- (tests/branch-report-source-sql.cjs checks it). Reads only; prints totals, no patient data.
-- Real accounts: the first active super_admin (reports allowed) and a plain reception account (docs/LIVE-TESTS.md snippet, refused).
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   1 report_gl(null) (consolidated): same rows / debit / credit before and after;
--   2 report_gl(Sono): after = every line whose entry is stamped Sono (expenses, doctor payments … now included); before it had only reception lines;
--   3 report_gl(Zamzam) = only Zamzam-stamped lines (today 0);
--   4 dept_net_month(this month) byte-identical before / after; dept_net_month(this month, Sono) reception revenue = the all-branches one
--     (every existing row is Sono); dept_net_month(this month, Zamzam) reception revenue = 0;
--   5 report_branch_pnl(this month, Sono) answers for the super_admin, and is refused for the plain reception account.
begin;
create temp table brs_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table brs_before as
  select (select count(*) from public.report_gl(null)) gl_n, (select sum(debit) from public.report_gl(null)) gl_d, (select sum(credit) from public.report_gl(null)) gl_c,
         (select count(*) from public.report_gl('00000000-0000-4000-8000-000000000002') where in_branch) sono_n,
         (select coalesce(jsonb_agg(to_jsonb(x) order by x.dept), '[]') from clinic_finance.dept_net_month((now() at time zone 'Africa/Cairo')::date) x) dnm;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_report_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.report_gl(uuid)') is null or to_regprocedure('clinic_finance.dept_net_month(date)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'entries' and column_name = 'branch_id')
     or to_regprocedure('public.default_branch_id()') is null
  then raise exception 'مكونات التقارير أو الفروع مش موجودة'; end if;
end $$;

create table clinic_finance.branch_report_saved_defs (name text primary key, def text not null, acl text, saved_at timestamptz not null default now());
alter table clinic_finance.branch_report_saved_defs enable row level security;
revoke all on clinic_finance.branch_report_saved_defs from public, anon, authenticated;
insert into clinic_finance.branch_report_saved_defs(name, def) values
  ('report_gl', pg_get_functiondef('public.report_gl(uuid)'::regprocedure)),
  ('dept_net_month', pg_get_functiondef('clinic_finance.dept_net_month(date)'::regprocedure));

do $$
declare d text; n int; a text; b text; pair text[];
  pairs text[][] := array[
    array[$x$join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live'$x$,
          $x$join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' and (p_branch is null or w.branch_id = p_branch)$x$],
    array[$x$join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'$x$,
          $x$join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live' and (p_branch is null or w.branch_id = p_branch)$x$],
    array[$x$   where clinic_reception.lead_sourced(r.appointment_id) and $x$,
          $x$   where (p_branch is null or exists (select 1 from clinic_reception.appointments ax join clinic_reception.workspaces wx on wx.id = ax.workspace_id where ax.id = r.appointment_id and wx.branch_id = p_branch)) and clinic_reception.lead_sourced(r.appointment_id) and $x$],
    array[$x$e.source not like 'reception\_%' and l.account <> '5233';$x$,
          $x$e.source not like 'reception\_%' and l.account <> '5233' and (p_branch is null or e.branch_id = p_branch);$x$],
    array[$x$  if prov then$x$,
          $x$  if prov and (p_branch is null or p_branch = public.default_branch_id()) then$x$],
    array[$x$clinic_finance.dept_net_month(p_month date)$x$,
          $x$clinic_finance.dept_net_month(p_month date, p_branch uuid DEFAULT NULL::uuid)$x$]];
begin
  -- 1) report_gl
  d := pg_get_functiondef('public.report_gl(uuid)'::regprocedure);
  a := 'select e.id, e.business_date, w.branch_id'; b := 'select e.id, e.business_date, coalesce(e.branch_id, w.branch_id) as branch_id';
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل في report_gl اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a, b);
  -- 2) dept_net_month(p_month) → dept_net_month(p_month, p_branch default null)
  d := pg_get_functiondef('clinic_finance.dept_net_month(date)'::regprocedure);
  foreach pair slice 1 in array pairs loop
    n := (length(d) - length(replace(d, pair[1], ''))) / length(pair[1]);
    if n <> 1 then raise exception 'نقطة التعديل في dept_net_month اتغيرت («%» لقيتها % مرة) — راجع', left(pair[1], 60), n; end if;
    d := replace(d, pair[1], pair[2]);
  end loop;
  drop function clinic_finance.dept_net_month(date);
  execute d;
  revoke all on function clinic_finance.dept_net_month(date, uuid) from public, anon, authenticated;
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
do $t$
declare b brs_before%rowtype; n bigint; d numeric; c numeric; sono constant uuid := '00000000-0000-4000-8000-000000000002'; zm constant uuid := 'b0000000-0000-4000-8000-000000000002';
  sa_uid uuid; rec_admin uuid; rec_uid uuid; out jsonb; m0 date := date_trunc('month', (now() at time zone 'Africa/Cairo'))::date; today date := (now() at time zone 'Africa/Cairo')::date;
  r_all numeric; r_sono numeric; r_zm numeric; j jsonb;
begin
  select * into b from brs_before;
  select count(*), sum(debit), sum(credit) into n, d, c from public.report_gl(null);
  insert into brs_res(step, ok, detail) values ('consolidated report_gl unchanged', n = b.gl_n and d = b.gl_d and c = b.gl_c, n || ' rows');
  select count(*) into n from public.report_gl(sono) where in_branch;
  insert into brs_res(step, ok, detail) values ('Sono report_gl = every Sono-stamped line',
    n = (select count(*) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.branch_id = sono) and n >= b.sono_n,
    'before ' || b.sono_n || ' → after ' || n);
  select count(*) into n from public.report_gl(zm) where in_branch;
  insert into brs_res(step, ok, detail) values ('Zamzam report_gl = only Zamzam lines',
    n = (select count(*) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.branch_id = zm), n::text);
  select coalesce(jsonb_agg(to_jsonb(x) order by x.dept), '[]') into j from clinic_finance.dept_net_month(today) x;
  select revenue into r_all from clinic_finance.dept_net_month(today) where dept = 'reception';
  select revenue into r_sono from clinic_finance.dept_net_month(today, sono) where dept = 'reception';
  select revenue into r_zm from clinic_finance.dept_net_month(today, zm) where dept = 'reception';
  insert into brs_res(step, ok, detail) values ('dept_net_month: identical without branch; Sono = all; Zamzam = 0',
    j = b.dnm and r_sono = r_all and r_zm = 0, 'all ' || r_all || ' · sono ' || r_sono || ' · zamzam ' || r_zm);
  select xa.user_id into sa_uid from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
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
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa_uid::text, true);
  begin
    out := public.report_branch_pnl(m0, today, sono);
    insert into brs_res(step, ok, detail) values ('super_admin: Sono P&L answers', jsonb_typeof(out) = 'object', left(coalesce(out->>'totals', ''), 200));
  exception when others then insert into brs_res(step, ok, detail) values ('super_admin: Sono P&L answers', false, sqlstate || ' ' || sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin
    out := public.report_branch_pnl(m0, today, sono);
    insert into brs_res(step, ok, detail) values ('plain reception: P&L refused', false, 'FAIL: allowed');
  exception when others then insert into brs_res(step, ok, detail) values ('plain reception: P&L refused', true, sqlstate || ' ' || sqlerrm); end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;
select n, step, ok, left(detail, 300) detail from brs_res order by n;
select bool_and(ok) as all_ok, count(*) as checks from brs_res;
rollback;
