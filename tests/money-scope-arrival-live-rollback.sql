-- Live dry-run for 20261205240000_money_scope_arrival.sql (owner 2026-12-04: CS sees the amount in «الباقي يتأجل» only, not in
-- «التحصيل عند الوصول»). ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. The migration body is copied verbatim
-- between the markers, then the rollback body.
-- Real accounts: customer service (a real login with no finance / reception role; if live has none, an active money-free account is
-- made customer_service inside this transaction only, acting as the first active primary super admin for that one update —
-- guard_admin_changes), reception Mazen, general_manager Shorouk, financial_manager Mahmoud.
-- Real data: the live workspace and its latest open visit (one with something to collect first).
-- Expected: CS → 'due' and 'board' without to_collect / paid / credit / gross / patient, with has_due = (to_collect > 0) and the same
-- board states; every other account → byte-identical answers; after the rollback body → CS gets the amounts again.
begin;
select set_config('ar_live.in_txn', 'yes', true);
create temp table ar_res(n serial, step text, who text, ok boolean, detail text);
create temp table ar_people(label text, user_id uuid);
create temp table ar_calls(phase text, label text, action text, val jsonb);
create function pg_temp.ar_call(p_user uuid, p_ws uuid, p_action text, p_payload jsonb) returns jsonb language plpgsql as $f$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  execute 'set local role authenticated';
  begin v := public.clinic_reception_arrival(p_ws, p_action, p_payload);
  exception when others then v := jsonb_build_object('error', sqlstate, 'message', left(sqlerrm, 120)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.ar_scope(p_user uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
  execute 'set local role authenticated'; v := public.money_scope(); execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.ar_snap(p_phase text) returns void language plpgsql as $f$
declare p record; ws uuid := nullif(current_setting('ar_live.ws', true), '')::uuid; vis uuid := nullif(current_setting('ar_live.vis', true), '')::uuid;
  ap uuid := nullif(current_setting('ar_live.ap', true), '')::uuid;
begin
  for p in select * from ar_people loop
    insert into ar_calls values (p_phase, p.label, 'due', pg_temp.ar_call(p.user_id, ws, 'due', jsonb_build_object('visit_id', vis)));
    insert into ar_calls values (p_phase, p.label, 'board', pg_temp.ar_call(p.user_id, ws, 'board', jsonb_build_object('appointment_ids', jsonb_build_array(ap))));
  end loop;
end $f$;

do $p$
declare fin text[] := array['super_admin', 'general_manager', 'financial_manager', 'accountant']; ws uuid; vis uuid; ap uuid; r record; cs uuid;
begin
  if current_setting('ar_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select v.id, v.appointment_id into vis, ap from clinic_reception.visits v where v.workspace_id = ws and v.status = 'open'
   order by (clinic_reception.visit_to_collect(v.id) > 0) desc, v.created_at desc limit 1;
  perform set_config('ar_live.ws', coalesce(ws::text, ''), true); perform set_config('ar_live.vis', coalesce(vis::text, ''), true);
  perform set_config('ar_live.ap', coalesce(ap::text, ''), true);
  -- customer service: a real login with no finance / reception role (primary or extra)
  select a.user_id into cs from public.admins a
   where a.active and a.user_id is not null
     and (a.role = 'customer_service' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'customer_service'))
     and a.role <> all(fin || array['reception'])
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin || array['reception']))
   order by (a.role = 'customer_service') desc, a.created_at limit 1;
  if cs is null then
    select a.id, a.user_id, a.role into r from public.admins a
     where a.active and a.user_id is not null and a.role <> all(fin || array['reception', 'customer_service'])
       and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = any(fin || array['reception']))
     order by a.created_at limit 1;
    if r.id is not null then
      perform set_config('request.jwt.claim.sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1)::text, true);
      perform set_config('request.jwt.claims', json_build_object('sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1), 'role', 'authenticated')::text, true);
      update public.admins set role = 'customer_service' where id = r.id;
      perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claims', '', true);
      cs := r.user_id;
      insert into ar_res(step, who, ok, detail) values ('fixture customer service', r.role || ' -> customer_service (in this transaction only)', true, 'no real one without a finance / reception role');
    end if;
  end if;
  insert into ar_people values ('customer_service', cs);
  insert into ar_people select 'reception (Mazen)', a.user_id from public.admins a join clinic_people.people pp on pp.admin_id = a.id
   where a.active and a.user_id is not null and a.role = 'reception' and pp.full_name like 'مازن%' order by a.created_at limit 1;
  insert into ar_people select r2, (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = r2 order by a.created_at limit 1)
    from unnest(array['general_manager', 'financial_manager']) r2;
  delete from ar_people where user_id is null;
  insert into ar_res(step, who, ok, detail) values ('fixture', (select string_agg(label, ', ') from ar_people),
    ws is not null and vis is not null and exists (select 1 from ar_people where label = 'customer_service') and exists (select 1 from ar_people where label like 'reception%'),
    'workspace ' || coalesce(ws::text, '-') || ', visit ' || coalesce(vis::text, '-') || ', to_collect ' || coalesce(clinic_reception.visit_to_collect(vis)::text, '-'));
  insert into ar_res(step, who, ok, detail) select 'money_scope', p.label,
    pg_temp.ar_scope(p.user_id) = case when p.label = 'customer_service' then 'none' when p.label like 'reception%' then 'reception' else 'all' end,
    pg_temp.ar_scope(p.user_id) from ar_people p;
end
$p$;
select pg_temp.ar_snap('before');

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام PR1 (money_scope) الأول'; end if;
  if to_regprocedure('public.clinic_reception_arrival(uuid,text,jsonb)') is null then raise exception 'طبّق 20261205100000 (التحصيل عند الوصول) الأول'; end if;
  if to_regprocedure('clinic_reception.arrival_before_money_scope(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter function public.clinic_reception_arrival(uuid, text, jsonb) rename to arrival_before_money_scope;
alter function public.arrival_before_money_scope(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.arrival_before_money_scope(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.arrival_before_money_scope(p_workspace, p_action, p_payload);   -- access check first, unchanged
  if p_action not in ('due', 'board') or jsonb_typeof(r) is distinct from 'object' or public.money_scope() <> 'none' then return r; end if;
  if p_action = 'board' then
    return r || jsonb_build_object('money_hidden', true, 'rows', coalesce((
      select jsonb_agg((x - 'to_collect') || jsonb_build_object('money_hidden', true) order by o)
        from jsonb_array_elements(coalesce(r->'rows', '[]'::jsonb)) with ordinality t(x, o)), '[]'::jsonb));
  end if;
  return (r - 'to_collect' - 'paid' - 'credit')
         || jsonb_build_object('has_due', coalesce((r->>'to_collect')::numeric, 0) > 0, 'money_hidden', true)
         || case when jsonb_typeof(r->'lines') = 'array' then jsonb_build_object('lines', coalesce((
              select jsonb_agg(l - 'gross' - 'patient' order by o) from jsonb_array_elements(r->'lines') with ordinality t(l, o)), '[]'::jsonb))
            else '{}'::jsonb end;
end $$;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
-- <<< body <<<

select pg_temp.ar_snap('after');
insert into ar_res(step, who, ok, detail)
select 'after = before', a.label || ' ' || a.action, a.val = b.val, case when a.val = b.val then 'identical' else left(a.val::text, 160) end
  from ar_calls a join ar_calls b on b.label = a.label and b.action = a.action and b.phase = 'before'
 where a.phase = 'after' and a.label <> 'customer_service';
insert into ar_res(step, who, ok, detail)
select 'CS no amount', 'customer_service ' || a.action,
       a.val ? 'error' and b.val ? 'error' and a.val->>'error' = b.val->>'error'
       or (not (a.val::text ~ '"(to_collect|paid|credit|gross|patient)":') and (a.val->>'money_hidden')::boolean
           and case when a.action = 'due' then (a.val->>'has_due')::boolean = (coalesce((b.val->>'to_collect')::numeric, 0) > 0)
                    else (select coalesce(jsonb_agg(x->'state' order by o), '[]') from jsonb_array_elements(coalesce(a.val->'rows', '[]')) with ordinality t(x, o))
                       = (select coalesce(jsonb_agg(x->'state' order by o), '[]') from jsonb_array_elements(coalesce(b.val->'rows', '[]')) with ordinality t(x, o)) end),
       'before ' || left(b.val::text, 90) || ' → after ' || left(a.val::text, 90)
  from ar_calls a join ar_calls b on b.label = a.label and b.action = a.action and b.phase = 'before'
 where a.phase = 'after' and a.label = 'customer_service';

-- rollback body
do $$ begin
  if to_regprocedure('clinic_reception.arrival_before_money_scope(uuid,text,jsonb)') is null then raise exception 'الملف مش متطبق'; end if;
end $$;
drop function public.clinic_reception_arrival(uuid, text, jsonb);
alter function clinic_reception.arrival_before_money_scope(uuid, text, jsonb) set schema public;
alter function public.arrival_before_money_scope(uuid, text, jsonb) rename to clinic_reception_arrival;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;

select pg_temp.ar_snap('rolled back');
insert into ar_res(step, who, ok, detail)
select 'rollback restores', a.label || ' ' || a.action, a.val = b.val, case when a.val = b.val then 'identical to before' else left(a.val::text, 160) end
  from ar_calls a join ar_calls b on b.label = a.label and b.action = a.action and b.phase = 'before'
 where a.phase = 'rolled back';
select step, who, ok, detail from ar_res order by n;
select 'VERDICT' v, count(*) filter (where ok) || '/' || count(*) passed, bool_and(ok) all_ok from ar_res;
rollback;
