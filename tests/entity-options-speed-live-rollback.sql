-- LIVE dry-run of 20261224040000_entity_options_speed (ends in ROLLBACK). Every entity, before and after: same rows, same figures. No patients; entities are
-- counted, not named. About a minute, most of it the OLD function (5 s a call). It holds no lock on bookings; it can run while people work, but a quiet time is kinder.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table eo_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table eo_ctx on commit drop as select w.id ws, (now() at time zone 'Africa/Cairo')::date d from clinic_reception.workspaces w where w.mode = 'live';
-- a receptionist; and somebody who sees more or fewer branches than he does (any other active member of another role)
create temp table eo_who on commit drop as (select 'reception' who, a.id, a.user_id from public.admins a join eo_ctx c on true join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = c.ws where a.active and a.user_id is not null and a.role = 'reception' and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id) order by a.id limit 1)
  union all (select 'manager', a.id, a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.id limit 1);
-- the services: none chosen · the dearest consultation · the dearest other service · one that some entity excludes
create temp table eo_svc on commit drop as select 'none' k, null::uuid id
  union all (select 'consultation', s.id from clinic_reception.services s join eo_ctx c on c.ws = s.workspace_id where s.active and to_jsonb(s)->>'pricing_service_id' is not null and clinic_reception.is_consultation(s.id) order by s.price desc, s.id limit 1)
  union all (select 'other', s.id from clinic_reception.services s join eo_ctx c on c.ws = s.workspace_id where s.active and to_jsonb(s)->>'placeholder' is distinct from 'true' and not clinic_reception.is_consultation(s.id) order by s.price desc, s.id limit 1)
  union all (select 'excluded by an entity', s.id from clinic_reception.services s join eo_ctx c on c.ws = s.workspace_id where s.active and to_jsonb(s)->>'pricing_service_id' is not null and exists (select 1 from clinic_reception.entity_discount_terms t where t.status = 'active' and s.code = any(t.excluded_service_codes)) order by s.id limit 1)
  union all (select 'consultation, no price link', s.id from clinic_reception.services s join eo_ctx c on c.ws = s.workspace_id where s.active and to_jsonb(s)->>'pricing_service_id' is null and clinic_reception.is_consultation(s.id) order by s.id limit 1);
create temp table eo_ans(step text, who text, k text, j jsonb, ms numeric) on commit drop;
create function pg_temp.norm(j jsonb) returns jsonb language sql immutable as $f$ select (j - 'entities') || jsonb_build_object('entities', (select coalesce(jsonb_agg(e order by e->>'id'), '[]') from jsonb_array_elements(j->'entities') e)) $f$;
create function pg_temp.eo_run(p_step text, p_who text, p_k text) returns void language plpgsql as $f$ declare w record; s record; c record; j jsonb; t0 timestamptz; begin
  select * into w from eo_who where who = p_who; select * into s from eo_svc where k = p_k; select * into c from eo_ctx; if w.id is null or s.k is null then return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', w.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', w.user_id::text, true), set_config('test.admin', w.id::text, true);
  t0 := clock_timestamp(); begin j := public.clinic_reception_entity_options(c.ws, s.id, c.d); exception when object_not_in_prerequisite_state then j := jsonb_build_object('error', sqlerrm, 'entities', '[]'::jsonb); end; insert into eo_ans values (p_step, p_who, p_k, j, extract(epoch from clock_timestamp() - t0) * 1000); end $f$;
-- the percent rule for every entity and a few services, before
create temp table eo_pct on commit drop as select e.id e, s.id s, clinic_reception.entity_percent(e.id, s.id, c.d) a from eo_ctx c, public.contracting_entities e, (select id from eo_svc where id is not null union (select v.id from clinic_reception.services v join eo_ctx c2 on c2.ws = v.workspace_id where v.active order by v.code limit 3)) s;
create temp table eo_old on commit drop as select 'percent' f, md5(pg_get_functiondef('clinic_reception.entity_percent(uuid,uuid,date)'::regprocedure)) d union all
  select 'options', md5(pg_get_functiondef(coalesce(to_regprocedure('ro_inner.clinic_reception_entity_options(uuid,uuid,date)'), to_regprocedure('public.clinic_reception_entity_options(uuid,uuid,date)'))));
create temp table eo_acl on commit drop as select p.oid::regprocedure::text f, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a from pg_proc p where p.proname in ('clinic_reception_entity_options', 'entity_percent');
-- where the time goes, before: the branch check, the percent, the coupon price
do $do$ declare c record; s uuid := (select id from eo_svc where k = 'consultation'); t0 timestamptz; a numeric; b numeric; p numeric; n int; m int; w record; begin
  select * into c from eo_ctx; select * into w from eo_who where who = 'reception'; perform set_config('request.jwt.claims', jsonb_build_object('sub', w.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', w.user_id::text, true), set_config('test.admin', w.id::text, true);
  select count(*) into n from public.contracting_entities; t0 := clock_timestamp(); perform public.contracting_entity_in_scope(e.id) from public.contracting_entities e; a := extract(epoch from clock_timestamp() - t0) * 1000;
  t0 := clock_timestamp(); perform clinic_reception.entity_percent(e.id, s, c.d) from public.contracting_entities e; b := extract(epoch from clock_timestamp() - t0) * 1000;
  select count(*) into m from public.contracting_entity_contracts k where k.status = 'active'; t0 := clock_timestamp(); perform clinic_reception.payer_price(k.id, s, c.d) from public.contracting_entity_contracts k where k.status = 'active'; p := extract(epoch from clock_timestamp() - t0) * 1000;
  insert into eo_out values (6, 'INFO where the time went, before', true, n || ' entities: branch check ' || round(a) || ' ms, percent ' || round(b) || ' ms (asked twice) · ' || m || ' active contracts: coupon price ' || round(p) || ' ms');
  t0 := clock_timestamp(); perform public.clinic_reception_payer_options(c.ws, s, c.d); insert into eo_out values (7, 'INFO clinic_reception_payer_options, not changed here', true, round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
end $do$;
select pg_temp.eo_run('before', 'reception', 'none');
select pg_temp.eo_run('before', 'reception', 'consultation');
select pg_temp.eo_run('before', 'reception', 'other');
select pg_temp.eo_run('before', 'reception', 'consultation, no price link');
select pg_temp.eo_run('before', 'manager', 'consultation');
-- migration body, verbatim: supabase/migrations/20261224040000_entity_options_speed.sql
-- >>> body >>>
create table clinic_reception.entity_options_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.entity_options_saved_defs enable row level security;
revoke all on clinic_reception.entity_options_saved_defs from public, anon, authenticated;

-- THE rule of an entity's percent for a service on a day, for one entity or for all in one read: one row per entity that has a term that day
create function clinic_reception.entity_percents(p_service uuid, p_day date, p_entity uuid default null) returns table(entity_id uuid, answer jsonb)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare cons boolean := clinic_reception.is_consultation(p_service); code text;
begin
  select s.code into code from clinic_reception.services s where s.id = p_service;
  return query
    select t.entity_id, case when code = any(t.excluded_service_codes) then jsonb_build_object('reason', 'excluded')
                             else jsonb_build_object('percent', t.percent, 'term_id', t.id, 'valid_to', t.valid_to) end
      from (select distinct on (x.entity_id) x.* from clinic_reception.entity_discount_terms x
             where (p_entity is null or x.entity_id = p_entity) and x.status = 'active' and p_day >= x.valid_from and (x.valid_to is null or p_day <= x.valid_to)
               and x.scope in ('all', case when cons then 'consultation' else 'other' end)
             order by x.entity_id, (x.scope <> 'all') desc) t;
end $$;
revoke all on function clinic_reception.entity_percents(uuid, date, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.entity_percent(uuid, uuid, date) from public, anon, authenticated; -- as it is today

do $do$
declare fn text; d text; n int; i int; r record;
begin
  -- the same rule for one entity (booking, arrival, added services): asked from the function above, so there is one rule and not two
  d := pg_get_functiondef('clinic_reception.entity_percent(uuid,uuid,date)'::regprocedure);
  insert into clinic_reception.entity_options_saved_defs(name, def) values ('clinic_reception.entity_percent(uuid,uuid,date)', d);
  create or replace function clinic_reception.entity_percent(p_entity uuid, p_service uuid, p_day date) returns jsonb
  language sql stable security definer set search_path = pg_catalog, public as $f$
    select coalesce((select t.answer from clinic_reception.entity_percents(p_service, p_day, p_entity) t where p_entity is not null), '{"reason": "no_percent"}'::jsonb)
  $f$;
  -- the form's list: the body behind the read-only wall when the function is behind it (20261218610000), else the public one; the wrapper is not touched
  fn := case when to_regprocedure('ro_inner.clinic_reception_entity_options(uuid,uuid,date)') is not null then 'ro_inner' else 'public' end || '.clinic_reception_entity_options(uuid,uuid,date)';
  d := pg_get_functiondef(fn::regprocedure);
  insert into clinic_reception.entity_options_saved_defs(name, def) values (fn, d);
  for r in select * from (values
    -- 1. all the percents in one read
    ($a$  select coalesce(jsonb_agg(x order by x->>'name'), '[]'::jsonb) into rows from ($a$,
     $b$  with pct as materialized (select t.entity_id, t.answer from clinic_reception.entity_percents(p_service, d, null) t where p_service is not null),
  -- 2. may the caller see it: the same check, asked once per branch and not once per entity
  seen as materialized (select g.branch_id from (select e0.branch_id, (array_agg(e0.id))[1] one from public.contracting_entities e0 group by e0.branch_id) g where public.contracting_entity_in_scope(g.one))
  select coalesce(jsonb_agg(x order by x->>'name'), '[]'::jsonb) into rows from ($b$),
    ($a$case when p_service is not null then clinic_reception.entity_percent(e.id, p_service, d)->'percent' end$a$, $b$case when p_service is not null then p.answer->'percent' end$b$),
    ($a$case when p_service is not null then clinic_reception.entity_percent(e.id, p_service, d)->'reason' end$a$, $b$case when p_service is not null then case when p.entity_id is null then '"no_percent"'::jsonb else p.answer->'reason' end end$b$),
    ($a$      from public.contracting_entities e
$a$, $b$      from public.contracting_entities e
      left join pct p on p.entity_id = e.id
$b$),
    ($a$public.contracting_entity_in_scope(e.id)) q;$a$, $b$exists (select 1 from seen where seen.branch_id is not distinct from e.branch_id)) q;$b$)) v(a, b) loop
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل لقيتها % مرة: %', n, left(r.a, 60); end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
  update clinic_reception.entity_options_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = s.name::regprocedure);
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.eo_run('after', b.who, b.k) from (select who, k from eo_ans where step = 'before') b;
insert into eo_out select 1, 'the same entities with the same figures — ' || b.who || ', ' || b.k, pg_temp.norm(a.j) = pg_temp.norm(b.j) and (jsonb_array_length(b.j->'entities') > 0 or b.j ? 'error'), coalesce('FAILS before and after: ' || (b.j->>'error') || ' · ', '') || jsonb_array_length(b.j->'entities') || ' entities, ' || (select count(*) from jsonb_array_elements(b.j->'entities') e where jsonb_typeof(e->'percent') = 'number') || ' with a percent, ' || (select count(*) from jsonb_array_elements(b.j->'entities') e where jsonb_typeof(e->'coupon_total') = 'number') || ' with a coupon price · ' || round(b.ms) || ' → ' || round(a.ms) || ' ms'
  from eo_ans b join eo_ans a on a.step = 'after' and a.who = b.who and a.k = b.k where b.step = 'before';
insert into eo_out select 2, 'the percent rule, every entity: the same answer', count(*) filter (where q.b is distinct from q.a) = 0 and count(*) > 0, count(*) || ' pairs, ' || count(*) filter (where q.a ? 'percent') || ' with a percent, ' || count(*) filter (where q.a->>'reason' = 'excluded') || ' excluded, different ' || count(*) filter (where q.b is distinct from q.a) from (select x.*, clinic_reception.entity_percent(x.e, x.s, c.d) b from eo_pct x, eo_ctx c offset 0) q;
insert into eo_out select 3, 'fast enough while the form is open', max(ms) < 700, 'slowest ' || round(max(ms)) || ' ms, before ' || (select round(max(ms)) from eo_ans where step = 'before') || ' ms' from eo_ans where step = 'after';
insert into eo_out select 4, 'the same rights', bool_and(a.a is not distinct from (select string_agg(x::text, ' ' order by x::text) from pg_proc p, unnest(p.proacl) x where p.oid = a.f::regprocedure)), count(*) || ' functions' from eo_acl a;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_reception.entity_options_saved_defs order by name loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع في الأحدث الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop function clinic_reception.entity_percents(uuid, date, uuid);
drop table clinic_reception.entity_options_saved_defs;
-- <<< rollback <<<
insert into eo_out select 5, 'the rollback puts both back byte for byte', bool_and(o.d = md5(pg_get_functiondef(case o.f when 'percent' then 'clinic_reception.entity_percent(uuid,uuid,date)'::regprocedure else coalesce(to_regprocedure('ro_inner.clinic_reception_entity_options(uuid,uuid,date)'), to_regprocedure('public.clinic_reception_entity_options(uuid,uuid,date)')) end))), null from eo_old o;
-- a failure found while testing, NOT changed by this file: payer_price raises 55000 for a service with no pricing link when the contract has an active price list
insert into eo_out select 8, 'INFO active services with no pricing link (coupon price fails for them)', true, count(*) || ' of ' || (select count(*) from clinic_reception.services v join eo_ctx c2 on c2.ws = v.workspace_id where v.active) || ' services, ' || count(*) filter (where clinic_reception.is_consultation(s.id)) || ' consultations · contracts with an active price list today: ' || (select count(distinct l.contract_id) from clinic_prices.lists l, eo_ctx c3 where l.contract_id is not null and l.status = 'active' and c3.d between l.valid_from and l.valid_to)
  from clinic_reception.services s join eo_ctx c on c.ws = s.workspace_id where s.active and to_jsonb(s)->>'pricing_service_id' is null;
insert into eo_out values (9, 'INFO whole run', true, round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s');
select n, chk, ok, detail from eo_out order by n, chk;
rollback;
