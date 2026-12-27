-- Choosing how the patient pays: the list of entities (جهات) took 5.5 s on average on the live server (149 calls, slowest 8.1 s, 5 failures in 24 h).
-- Cause, from the code: for EACH entity it asked again who the caller is and which branches he sees (contracting_entity_in_scope), and asked the percent rule
-- TWICE, each time finding out again whether the chosen service is a consultation. Now: the caller's branches once, the percents of all entities in one read.
-- The screen gets the same rows with the same figures. The list still carries every entity, because the form shows them all with their percent.
-- One rule, not two: entity_percent (the money path at booking and arrival) now asks the same new function entity_percents for its one entity.
-- Rollback: supabase/rollbacks/20261224040000_entity_options_speed.rollback.sql — live dry-run: tests/entity-options-speed-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('clinic_reception.entity_options_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.entity_percent(uuid,uuid,date)') is null or to_regprocedure('public.clinic_reception_entity_options(uuid,uuid,date)') is null
     or to_regprocedure('public.contracting_entity_in_scope(uuid)') is null then raise exception 'دوال جهات التعاقد ناقصة'; end if;
end $$;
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
commit;
