-- Live rollback test for 20261218230000_held_in_owed.sql (R4: pending «كاش قبل الخدمة» counts in what is owed). Run the WHOLE file as
-- postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK. Fixtures created inside the transaction only: a THROWAWAY reception
-- admin (new auth user, member of the oldest live workspace with a real reception member's capabilities + view/book) and two pending
-- holds on one existing visit that has a due (read, never changed: every hold row is rolled back). Every expectation is read from the
-- system's own functions (visit_owed, visit_to_collect_before_held), never a constant. Results are collected in variables and written to
-- _r only after «reset role».
--   01 throwaway reception member · 02 a live visit with a due (none → the remaining steps are skipped, ok) · 03 a pending hold → visit_held
--   and visit_to_collect drop by it · 04 visit_due as reception: due = invoices due − held, invoices_due, held, held_by (her) · 05 a hold
--   covering the rest → «الباقي يتأجل» refused (hint held_covers), nothing written · 06 rollback body → old functions back (exact names).
do $g$ begin
  if to_regprocedure('clinic_reception.visit_held(uuid)') is not null then raise exception '20261218230000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (verbatim between the markers; tests/held-in-owed-sql.cjs checks it) =====
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.visit_held(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.pre_service_holds') is null or to_regprocedure('clinic_reception.visit_owed(uuid)') is null
     or to_regprocedure('clinic_reception.visit_to_collect(uuid)') is null or to_regprocedure('public.clinic_reception_owed(uuid,text,jsonb)') is null
     or to_regprocedure('clinic_reception.follow_up_can_change(uuid)') is null then
    raise exception 'المكونات المطلوبة مش موجودة (فلوس قبل الخدمة 20261214180000 / الباقي على المريض 20261204090000 / التحصيل عند الوصول 20261205100000)'; end if;
end $$;

-- pending pre-service cash of a visit, whoever holds it (same match as pre_service_holds_convert)
create function clinic_reception.visit_held(p_visit uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(y.amount), 0) from clinic_reception.visits v
    join clinic_reception.pre_service_holds y on y.workspace_id = v.workspace_id and y.status = 'pending'
     and (y.visit_id = v.id or (y.visit_id is null and y.appointment_id = v.appointment_id)
          or (y.visit_id is null and y.appointment_id is null and y.patient_id = v.patient_id))
   where v.id = p_visit
$$;
create function clinic_reception.visit_held_by(p_visit uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('holder_id', x.holder_id, 'amount', x.s,
           'holder_name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = x.holder_id)) order by x.s desc), '[]'::jsonb)
    from (select y.holder_id, sum(y.amount) s from clinic_reception.visits v
            join clinic_reception.pre_service_holds y on y.workspace_id = v.workspace_id and y.status = 'pending'
             and (y.visit_id = v.id or (y.visit_id is null and y.appointment_id = v.appointment_id)
                  or (y.visit_id is null and y.appointment_id is null and y.patient_id = v.patient_id))
           where v.id = p_visit group by y.holder_id) x
$$;
revoke all on function clinic_reception.visit_held(uuid), clinic_reception.visit_held_by(uuid) from public, anon, authenticated;

-- arrival «حصّل» / employee debt at arrival: what nobody holds yet
alter function clinic_reception.visit_to_collect(uuid) rename to visit_to_collect_before_held;
create function clinic_reception.visit_to_collect(p_visit uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(clinic_reception.visit_to_collect_before_held(p_visit) - clinic_reception.visit_held(p_visit), 2))
$$;
revoke all on function clinic_reception.visit_to_collect(uuid) from public, anon, authenticated;

alter function public.clinic_reception_owed(uuid, text, jsonb) rename to owed_before_held;
alter function public.owed_before_held(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.owed_before_held(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_owed(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; vis clinic_reception.visits%rowtype; held numeric := 0; owed numeric; v_rows jsonb; today date := (now() at time zone 'Africa/Cairo')::date;
  sc text;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_action = 'defer' then
    perform clinic_reception.follow_up_can_change(p_workspace);
    if nullif(p_payload->>'visit_id', '') is not null then
      select * into vis from clinic_reception.visits where id = (p_payload->>'visit_id')::uuid and workspace_id = p_workspace;
    else
      select * into vis from clinic_reception.visits where appointment_id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace;
    end if;
    if vis.id is not null then
      held := clinic_reception.visit_held(vis.id); owed := clinic_reception.visit_owed(vis.id);
      if held > 0 and owed > 0 and owed - held <= 0 then
        raise exception 'الباقي على الزيارة دي كاش قبل الخدمة مع موظف — بيتحوّل لإيصال، مفيش حاجة تتأجل' using hint = 'held_covers'; end if;
    end if;
  end if;

  v := clinic_reception.owed_before_held(p_workspace, p_action, p_payload);

  if p_action = 'visit_due' and nullif(v->>'visit_id', '') is not null then
    held := clinic_reception.visit_held((v->>'visit_id')::uuid);
    return v || jsonb_build_object('invoices_due', v->'due', 'held', held,
      'due', greatest(round(coalesce((v->>'due')::numeric, 0) - held, 2), 0),
      'held_by', clinic_reception.visit_held_by((v->>'visit_id')::uuid));
  elsif p_action = 'defer' and held > 0 then
    update clinic_reception.owed_follow_ups set amount = round(owed - held, 2) where id = (v->>'id')::uuid;
    return v || jsonb_build_object('amount', round(owed - held, 2), 'held', held);
  elsif p_action = 'list' and jsonb_typeof(v->'rows') = 'array' then
    sc := coalesce(nullif(p_payload->>'scope', ''), 'open');
    select coalesce(jsonb_agg(r || jsonb_build_object('held', h, 'remaining', greatest(round((r->>'remaining')::numeric - h, 2), 0)) order by o), '[]'::jsonb)
      into v_rows
      from (select r, o, clinic_reception.visit_held((r->>'visit_id')::uuid) h from jsonb_array_elements(v->'rows') with ordinality t(r, o)) x
     where sc = 'paid' or (r->>'remaining')::numeric - h > 0;
    return v || jsonb_build_object('rows', v_rows,
      'counts', (with y as (select o.follower_id, o.due_on,
                     clinic_reception.visit_owed(o.visit_id) - clinic_reception.visit_held(o.visit_id) remaining
                   from clinic_reception.owed_follow_ups o where o.workspace_id = p_workspace and o.status = 'open')
        select jsonb_build_object('open', count(*) filter (where remaining > 0), 'today', count(*) filter (where remaining > 0 and due_on = today),
                 'late', count(*) filter (where remaining > 0 and due_on < today),
                 'mine', count(*) filter (where remaining > 0 and follower_id = (v->>'me')::uuid),
                 'total', coalesce(sum(remaining) filter (where remaining > 0), 0)) from y));
  end if;
  return v;
end $$;
revoke all on function public.clinic_reception_owed(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_owed(uuid, text, jsonb) to authenticated;
-- <<< body <<<

-- ===== the checks (REAL roles; everything below is rolled back) =====
do $t$
declare w uuid; br uuid; rec uuid; rec_u uuid; vis uuid; d0 numeric; h0 numeric; t0 numeric; amt numeric; x jsonb; err text; hint text; n0 int; n1 int;
  ok3 boolean := false; ok4 boolean := false; ok5 boolean := false;
begin
  select xw.id into w from clinic_reception.workspaces xw where xw.mode = 'live' order by xw.created_at limit 1;
  if w is not null then
    rec_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (rec_u, 'authenticated', 'authenticated', 'held-owed-dryrun-' || left(rec_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (rec_u, 'held-owed-dryrun-' || left(rec_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true) returning id into rec;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities)
      values (w, rec, (select array(select distinct c from unnest(coalesce((select m.capabilities from clinic_reception.members m
                                  join public.admins a on a.id = m.admin_id and a.active and a.role = 'reception'
                                 where m.workspace_id = w and 'view' = any(m.capabilities) order by cardinality(m.capabilities) desc, a.created_at limit 1),
                                '{}'::text[]) || array['view', 'book']) c)));
    br := coalesce((select nullif(to_jsonb(xw)->>'branch_id', '')::uuid from clinic_reception.workspaces xw where xw.id = w), public.default_branch_id());
    if br is not null and exists (select 1 from public.inventory_branches b where b.id = br) then
      insert into public.admin_branches(admin_id, branch_id) values (rec, br) on conflict do nothing;
    end if;
  end if;
  insert into _r(step, ok, detail) values ('01 throwaway reception member of a live workspace (rolled back)', w is not null and rec is not null,
    'rec ' || coalesce(rec::text, '-'));
  if rec is null then return; end if;

  select v.id into vis from clinic_reception.visits v where v.workspace_id = w and clinic_reception.visit_owed(v.id) > 0
   order by v.visit_no desc nulls last, v.id limit 1;
  if vis is null then
    insert into _r(step, ok, detail) values ('02 a live visit with a due', true, 'none on live — steps 03-05 skipped'); return; end if;
  d0 := clinic_reception.visit_owed(vis); h0 := clinic_reception.visit_held(vis); t0 := clinic_reception.visit_to_collect_before_held(vis);
  insert into _r(step, ok, detail) values ('02 a live visit with a due', d0 > 0, 'owed ' || d0 || ' · held already ' || h0 || ' · to_collect before ' || t0);

  amt := greatest(round(greatest(d0 - h0, 0) / 2, 2), 0.01);
  insert into clinic_reception.pre_service_holds(workspace_id, patient_id, visit_id, amount, taken_by, holder_id, token)
    select w, v.patient_id, v.id, amt, rec, rec, gen_random_uuid() from clinic_reception.visits v where v.id = vis;
  ok3 := clinic_reception.visit_held(vis) = h0 + amt and clinic_reception.visit_to_collect(vis) = greatest(0, round(t0 - h0 - amt, 2))
         and clinic_reception.visit_owed(vis) = d0;
  insert into _r(step, ok, detail) values ('03 a pending hold → visit_held + amount, visit_to_collect − held, visit_owed unchanged', ok3,
    'hold ' || amt || ' · held ' || clinic_reception.visit_held(vis) || ' · to_collect ' || clinic_reception.visit_to_collect(vis));
  if not ok3 then return; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_u::text, true);
  execute 'set local role authenticated';
  begin x := public.clinic_reception_owed(w, 'visit_due', jsonb_build_object('visit_id', vis)); err := null;
  exception when others then err := sqlerrm; end;
  execute 'reset role';
  ok4 := err is null and (x->>'invoices_due')::numeric = d0 and (x->>'held')::numeric = h0 + amt
         and (x->>'due')::numeric = greatest(round(d0 - h0 - amt, 2), 0)
         and exists (select 1 from jsonb_array_elements(x->'held_by') e where (e->>'holder_id')::uuid = rec and (e->>'amount')::numeric >= amt);
  insert into _r(step, ok, detail) values ('04 visit_due as reception: due = invoices due − held, held_by names the holder', ok4,
    coalesce(err, 'due ' || (x->>'due') || ' · invoices_due ' || (x->>'invoices_due') || ' · held ' || (x->>'held')));
  if not ok4 then return; end if;

  insert into clinic_reception.pre_service_holds(workspace_id, patient_id, visit_id, amount, taken_by, holder_id, token)
    select w, v.patient_id, v.id, d0, rec, rec, gen_random_uuid() from clinic_reception.visits v where v.id = vis;
  select count(*) into n0 from clinic_reception.owed_follow_ups where visit_id = vis;
  execute 'set local role authenticated';
  begin
    x := public.clinic_reception_owed(w, 'defer', jsonb_build_object('visit_id', vis, 'due_on', (now() at time zone 'Africa/Cairo')::date + 3));
    err := null; hint := null;
  exception when others then get stacked diagnostics err = message_text, hint = pg_exception_hint; end;
  execute 'reset role';
  select count(*) into n1 from clinic_reception.owed_follow_ups where visit_id = vis;
  ok5 := hint = 'held_covers' and n1 = n0;
  insert into _r(step, ok, detail) values ('05 held cash covers the rest → «الباقي يتأجل» refused (held_covers), nothing written', ok5, coalesce(err, 'no error'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $t$;

-- ===== rollback body (verbatim between the markers; tests/held-in-owed-sql.cjs checks it) =====
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.clinic_reception_owed(uuid, text, jsonb);
alter function clinic_reception.owed_before_held(uuid, text, jsonb) set schema public;
alter function public.owed_before_held(uuid, text, jsonb) rename to clinic_reception_owed;
revoke all on function public.clinic_reception_owed(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_owed(uuid, text, jsonb) to authenticated;
drop function clinic_reception.visit_to_collect(uuid);
alter function clinic_reception.visit_to_collect_before_held(uuid) rename to visit_to_collect;
revoke all on function clinic_reception.visit_to_collect(uuid) from public, anon, authenticated;
drop function clinic_reception.visit_held_by(uuid);
drop function clinic_reception.visit_held(uuid);
-- <<< rollback <<<
insert into _r(step, ok, detail) select '06 rollback body restores the old functions under their names',
  to_regprocedure('clinic_reception.visit_held(uuid)') is null and to_regprocedure('clinic_reception.owed_before_held(uuid,text,jsonb)') is null
  and to_regprocedure('clinic_reception.visit_to_collect_before_held(uuid)') is null and to_regprocedure('clinic_reception.visit_to_collect(uuid)') is not null
  and to_regprocedure('public.clinic_reception_owed(uuid,text,jsonb)') is not null, null;
select step, ok, detail from _r order by n;
rollback;
