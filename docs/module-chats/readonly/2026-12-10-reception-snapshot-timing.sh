# READ-ONLY
# Reception chat 2 — «canceling statement due to statement timeout» on «خدمات العيادات الخارجية» (owner report, user «زينة»).
# The screen's load = public.clinic_reception_snapshot(<live ws>, today, today) (wrapped many times). This times EVERY layer of that chain
# (functions (uuid,date,date) named *snapshot*) as Zeina and as another plain reception account, twice each (cold / warm), plus her scope
# vs the other's (counts only), table sizes and pg_stat_statements (if present). Writes nothing real: one transaction ending in ROLLBACK
# (plain BEGIN only because of the temp table). Output: ids / counts / ms only — no names, no patient data.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
create temp table st_res(n serial, who text, fn text, run int, ms numeric, bytes int, err text) on commit drop;
do $$
declare ws uuid; d date := (now() at time zone 'Africa/Cairo')::date; p record; f record; t0 timestamptz; v jsonb; e text; i int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  for p in
    (select 'zeina' who, a.id, a.user_id from public.admins a where a.active and a.user_id is not null and a.name like 'زينة%' order by a.created_at limit 1)
    union all
    (select 'other_reception', xr_a.id, xr_a.user_id from public.admins xr_a
      where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and xr_a.name not like 'زينة%'
        and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                         and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
        and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws)
      order by xr_a.created_at limit 1)
  loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', p.user_id::text, true);
    for f in select pr.oid::regprocedure fn from pg_proc pr join pg_namespace n on n.oid = pr.pronamespace
              where n.nspname in ('public', 'clinic_reception') and pr.proname ~ 'snapshot' and pg_get_function_identity_arguments(pr.oid) ~ '^[a-z_]+ uuid, [a-z_]+ date, [a-z_]+ date$'
              order by length(pr.proname), pr.proname loop
      for i in 1..2 loop
        t0 := clock_timestamp(); e := null; v := null;
        begin
          execute format('select to_jsonb(%s($1, $2, $3))', f.fn::oid::regproc) using ws, d, d into v;
        exception when others then e := left(sqlstate || ' ' || sqlerrm, 120); end;
        insert into st_res(who, fn, run, ms, bytes, err) values (p.who, f.fn::text, i, round(extract(epoch from clock_timestamp() - t0) * 1000, 1), octet_length(v::text), e);
      end loop;
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
select '01 timing' q, who, run, ms, bytes, coalesce(err, '') err, fn from st_res order by who, fn, run;
-- her account vs the other (ids / roles / counts only)
select '02 who' q, a.id, a.role, (select string_agg(x.role, ',') from public.admin_extra_roles x where x.admin_id = a.id) extra,
       (select count(*) from clinic_reception.members m where m.admin_id = a.id) memberships,
       (select string_agg(cardinality(m.capabilities)::text, ',') from clinic_reception.members m where m.admin_id = a.id) caps,
       (select count(*) from public.admin_branches b where b.admin_id = a.id) branches,
       (select count(*) from public.admin_active_branch b where b.admin_id = a.id) picked
  from public.admins a where a.active and a.name like 'زينة%';
-- table sizes the snapshot reads
select '03 size' q, c.oid::regclass::text, c.reltuples::bigint est_rows, pg_size_pretty(pg_total_relation_size(c.oid)) size
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'clinic_reception' and c.relkind = 'r' order by c.reltuples desc limit 25;
-- slowest statements (normalized text, no literals) if pg_stat_statements exists
do $$ begin
  if to_regclass('public.pg_stat_statements') is null and to_regclass('extensions.pg_stat_statements') is null then raise notice 'no pg_stat_statements'; end if;
end $$;
rollback;
SQL
psql "${DATABASE_URL:?}" -X -P pager=off -A -F $'\t' -c "select '04 pss' q, calls, round(mean_exec_time::numeric, 1) mean_ms, round(max_exec_time::numeric, 1) max_ms, left(regexp_replace(query, '\s+', ' ', 'g'), 220) query from pg_stat_statements where query ilike '%reception%' order by mean_exec_time desc limit 15" 2>&1 || true
