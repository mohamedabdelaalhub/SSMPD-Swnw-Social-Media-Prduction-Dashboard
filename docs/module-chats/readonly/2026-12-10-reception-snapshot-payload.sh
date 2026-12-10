# READ-ONLY
# Reception chat 2 — follow-up to 2026-12-10-reception-snapshot-timing: WHAT makes the reception snapshot 6.9 MB / ~3 s.
# 01 per top-level key of public.clinic_reception_snapshot(<live Sono ws>, today, today) as a plain reception member: type, element count, bytes.
# 02 for the 6 biggest array/object keys: bytes per field summed over elements (which columns are fat).
# 03 clinic_reception.services: rows per workspace/active, avg/total bytes per column (25 MB table).
# 04 Zeina lookup with a looser filter (id / role / flags only — no names) + her own outer-snapshot timing if found.
# 05 EXPLAIN ANALYZE of the lead_booking layer's own query (as owner — it reads only appointments/attributions/admins, no writes).
# Writes nothing real: one transaction ending in ROLLBACK (plain BEGIN only because of the temp tables). Output: keys / ids / counts / bytes / ms only.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
create temp table sp_snap(who text, ms numeric, v jsonb) on commit drop;
do $$
declare ws uuid; d date := (now() at time zone 'Africa/Cairo')::date; p record; t0 timestamptz; v jsonb;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  for p in
    (select 'other_reception' who, xr_a.id, xr_a.user_id from public.admins xr_a
      where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and xr_a.name !~ 'زين'
        and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                         and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
        and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws)
      order by xr_a.created_at limit 1)
    union all
    (select 'zeina', a.id, a.user_id from public.admins a where a.active and a.user_id is not null and a.name ~ '^\s*زين[ةهه]' order by a.created_at limit 1)
  loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', p.user_id::text, true);
    t0 := clock_timestamp(); v := null;
    begin v := public.clinic_reception_snapshot(ws, d, d); exception when others then v := jsonb_build_object('__err', left(sqlstate || ' ' || sqlerrm, 120)); end;
    insert into sp_snap values (p.who, round(extract(epoch from clock_timestamp() - t0) * 1000, 1), v);
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
select '00 total' q, who, ms, octet_length(v::text) bytes, (select count(*) from jsonb_object_keys(v)) keys, coalesce(v->>'__err', '') err from sp_snap order by who;
select '01 key' q, k.key, jsonb_typeof(k.value) typ,
       case jsonb_typeof(k.value) when 'array' then jsonb_array_length(k.value) when 'object' then (select count(*) from jsonb_object_keys(k.value)) end n,
       octet_length(k.value::text) bytes
  from sp_snap s, jsonb_each(s.v) k where s.who = 'other_reception' order by bytes desc limit 40;
with big as (
  select k.key, k.value from sp_snap s, jsonb_each(s.v) k
   where s.who = 'other_reception' and jsonb_typeof(k.value) in ('array', 'object') order by octet_length(k.value::text) desc limit 6),
elems as (
  select b.key, e.value el from big b, jsonb_array_elements(case when jsonb_typeof(b.value) = 'array' then b.value else '[]'::jsonb end) e
  union all
  select b.key, o.value from big b, jsonb_each(case when jsonb_typeof(b.value) = 'object' then b.value else '{}'::jsonb end) o),
fields as (
  select e.key, f.key field, octet_length(f.value::text) b from elems e, jsonb_each(case when jsonb_typeof(e.el) = 'object' then e.el else '{}'::jsonb end) f),
ranked as (
  select key, field, count(*) n, sum(b) bytes, row_number() over (partition by key order by sum(b) desc) rn from fields group by key, field)
select '02 field' q, key, field, n, bytes from ranked where rn <= 12 order by key, bytes desc;
select '03 svc rows' q, s.workspace_id, w.mode, s.active, count(*) n,
       pg_size_pretty(sum(pg_column_size(s.*))::bigint) row_bytes
  from clinic_reception.services s left join clinic_reception.workspaces w on w.id = s.workspace_id
 group by 2, 3, 4 order by n desc limit 12;
do $$ declare c record; tot bigint; avgb numeric; begin
  create temp table sp_cols(col text, total bigint, avg_b numeric) on commit drop;
  for c in select attname from pg_attribute where attrelid = 'clinic_reception.services'::regclass and attnum > 0 and not attisdropped loop
    execute format('select sum(pg_column_size(%1$I)), round(avg(pg_column_size(%1$I)), 1) from clinic_reception.services', c.attname) into tot, avgb;
    insert into sp_cols values (c.attname, tot, avgb);
  end loop;
end $$;
select '03 svc col' q, col, pg_size_pretty(total) total, avg_b from sp_cols order by total desc nulls last limit 15;
select '04 zeina' q, a.id, a.role, a.active, (a.user_id is not null) has_login,
       (select string_agg(x.role, ',') from public.admin_extra_roles x where x.admin_id = a.id) extra,
       (select count(*) from clinic_reception.members m where m.admin_id = a.id) memberships
  from public.admins a where a.name ~ 'زين' or a.email ~* 'zein|zain|zina|zeena';
explain (analyze, buffers, timing off, costs off)
select jsonb_object_agg(a.id, jsonb_build_object('lead_id', t.lead_id, 'agent', coalesce(ad.name, ad.email), 'source', t.source))
  from clinic_reception.appointments a
  join clinic_reception.attributions t on t.appointment_id = a.id and t.lead_id is not null
  left join public.admins ad on ad.id = a.created_by
 where a.workspace_id = (select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1)
   and (a.starts_at at time zone 'Africa/Cairo')::date between (now() at time zone 'Africa/Cairo')::date and (now() at time zone 'Africa/Cairo')::date;
rollback;
SQL
