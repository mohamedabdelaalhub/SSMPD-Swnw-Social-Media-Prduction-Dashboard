-- Live dry-run of 20261214290000_practice_training_space — ONE transaction ending in ROLLBACK (nothing kept, nothing sent).
-- The body is applied, then: a plain reception account and a plain NON-reception account (docs/LIVE-TESTS.md pick, no privileged extra
-- role) open the training space; it is checked against the live catalog; access gives reception rights there only; reset is refused to the
-- plain account and run as a manager; the nightly job runs; live rows, notifications and the old one-trial-per-owner rule are checked.
-- No real person, booking, shift or stock is touched. Output: table + «999».
begin;
set local statement_timeout = '120s';
create temp table pg_res(n serial, chk text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.access_before_training(uuid,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('public.default_branch_id()') is null then raise exception 'مكونات ناقصة'; end if;
  if not exists (select 1 from pg_constraint where conrelid = 'clinic_reception.workspaces'::regclass and conname = 'workspaces_owner_id_mode_key') then
    raise exception 'قيد workspaces_owner_id_mode_key مش موجود — راجع'; end if;
end $$;

alter table clinic_reception.workspaces add column training boolean not null default false, add column training_archived_at timestamptz;
alter table clinic_reception.workspaces drop constraint workspaces_owner_id_mode_key;
create unique index workspaces_owner_mode_personal on clinic_reception.workspaces(owner_id, mode) where not training;
create index workspaces_training_current on clinic_reception.workspaces(branch_id) where training and training_archived_at is null;

create function clinic_reception.training_current(p_branch uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select id from clinic_reception.workspaces where training and training_archived_at is null and mode = 'trial'
     and branch_id is not distinct from p_branch order by created_at desc limit 1
$$;
revoke all on function clinic_reception.training_current(uuid) from public, anon, authenticated;

create function clinic_reception.training_reset(p_branch uuid, p_by uuid default null) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare live uuid; own uuid; w uuid; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  select id into live from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from p_branch order by created_at limit 1;
  if live is null then raise exception 'مفيش مساحة حقيقية للفرع ده'; end if;
  perform pg_advisory_xact_lock(hashtext('ssmpd-training:' || coalesce(p_branch::text, '-')));
  own := coalesce(p_by, (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  update clinic_reception.workspaces set training_archived_at = now() where training and training_archived_at is null and branch_id is not distinct from p_branch;
  insert into clinic_reception.workspaces(name, mode, owner_id, branch_id, training)
    values ('مساحة التدريب', 'trial', own, p_branch, true) returning id into w;
  -- doctors (names / departments only — never a real doctor_key)
  insert into clinic_reception.providers(workspace_id, name, department, branch, active, doctor_key)
    select w, p.name, p.department, p.branch, true, null from clinic_reception.providers p where p.workspace_id = live and p.active;
  -- services with their prices; no stock recipe, no device (nothing to consume in training)
  insert into clinic_reception.services(workspace_id, code, name, department, price, minutes, requires_device, bom, active, is_home, nursing)
    select distinct on (s.code) w, s.code, s.name, s.department, s.price, s.minutes, false, '[]'::jsonb, true, s.is_home, s.nursing
      from clinic_reception.services s where s.workspace_id = live and s.active and not s.placeholder order by s.code, s.version desc;
  -- one ACTIVE agreement per doctor × service of his department, at the live rate when there is one (else 0)
  insert into clinic_reception.doctor_agreements(workspace_id, provider_id, service_code, rate, deduct_material_cost, valid_from, valid_to, reference, status, created_by, reviewed_by)
    select w, tp.id, ts.code,
           coalesce((select a.rate from clinic_reception.doctor_agreements a join clinic_reception.providers lp on lp.id = a.provider_id
                      where a.workspace_id = live and a.status = 'active' and lp.name = tp.name and a.service_code = ts.code order by a.valid_from desc limit 1), 0),
           false, today - 1, today + 365, 'تدريب', 'active', own, own
      from clinic_reception.providers tp join clinic_reception.services ts on ts.workspace_id = w and ts.department = tp.department
     where tp.workspace_id = w;
  -- today's availability for every doctor
  insert into clinic_reception.availability(workspace_id, provider_id, starts_at, ends_at)
    select w, tp.id, (today::timestamp + time '00:05') at time zone 'Africa/Cairo', (today::timestamp + time '23:55') at time zone 'Africa/Cairo'
      from clinic_reception.providers tp where tp.workspace_id = w;
  -- 10 DEMO patients, fake phones, never linked to the archive
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
    select w, 'TRN-' || lpad(g::text, 3, '0'), 'مريض تدريب ' || g, '0100000' || lpad(g::text, 4, '0'), own from generate_series(1, 10) g;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (w, own, 'training_reset', w, jsonb_build_object('branch_id', p_branch, 'by', p_by));
  return w;
end $$;
revoke all on function clinic_reception.training_reset(uuid, uuid) from public, anon, authenticated;

-- access: inside an ACTIVE training space every active employee gets the reception rights (view/book/execute/collect); everything else unchanged
alter function clinic_reception.access(uuid, text) rename to access_before_training;
revoke all on function clinic_reception.access_before_training(uuid, text) from public, anon, authenticated;
create function clinic_reception.access(p_workspace uuid, p_action text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
-- practice_training_space wrapper
declare me uuid;
begin
  if p_action in ('view', 'book', 'execute', 'collect')
     and exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.training and w.training_archived_at is null and w.mode = 'trial') then
    me := public.my_admin_id();
    if me is not null and exists (select 1 from public.admins a where a.id = me and a.active) then return me; end if;
  end if;
  return clinic_reception.access_before_training(p_workspace, p_action);
end $$;
revoke all on function clinic_reception.access(uuid, text) from public, anon, authenticated;

create function public.clinic_reception_training(p_action text default 'open') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); br uuid := public.default_branch_id(); w uuid;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if p_action = 'open' then
    perform pg_advisory_xact_lock(hashtext('ssmpd-training:' || coalesce(br::text, '-')));  -- two first openers → one space
    w := clinic_reception.training_current(br);
    if w is null then w := clinic_reception.training_reset(br, null); end if;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, me, array['view', 'book', 'execute', 'collect'])
      on conflict (workspace_id, admin_id) do nothing;
    return jsonb_build_object('workspace_id', w, 'training', true,
      'created_at', (select created_at from clinic_reception.workspaces where id = w));
  elsif p_action = 'reset' then
    if not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'مسح التدريب للمدير بس' using errcode = '42501'; end if;
    w := clinic_reception.training_reset(br, me);
    return jsonb_build_object('workspace_id', w, 'reset', true);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_training(text) from public, anon;
grant execute on function public.clinic_reception_training(text) to authenticated;

-- nightly fresh space (04:30 Cairo winter = 02:30 UTC) for every branch that has one
create function clinic_reception.training_nightly() returns integer language plpgsql security definer set search_path = pg_catalog, public as $$
declare b uuid; n int := 0;
begin
  for b in select distinct branch_id from clinic_reception.workspaces where training and training_archived_at is null loop
    perform clinic_reception.training_reset(b, null); n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function clinic_reception.training_nightly() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.schedule('ssmpd-training-nightly', '30 2 * * *', 'select clinic_reception.training_nightly();');
  end if;
end $$;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare rec_admin uuid; rec_uid uuid; oth_admin uuid; oth_uid uuid; mg_uid uuid; live_ws uuid; t uuid; t2 uuid; r jsonb; err text; n0 int; n1 int; k0 int; k1 int; p0 int; p1 int; x uuid;
begin
  insert into pg_res(chk, ok, detail) values ('00 body applied', to_regprocedure('clinic_reception.access_before_training(uuid,text)') is not null, 'ok');
  select id into live_ws from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1;
  select count(*) into k0 from clinic_reception.providers where workspace_id = live_ws and doctor_key is not null;
  select count(*) into p0 from clinic_reception.patients where workspace_id = live_ws;
  select count(*) into n0 from public.staff_notifications;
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
  -- a plain account of ANOTHER role (not reception / customer service), same exclusion
  select xr_a.id, xr_a.user_id into oth_admin, oth_uid
    from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null
     and xr_a.role not in ('reception','customer_service','super_admin','general_manager','financial_manager','head_nursing','accountant','owner')
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if oth_admin is null then raise exception 'no plain non-reception account to test with'; end if;
  select xr_a.user_id into mg_uid from public.admins xr_a where xr_a.active and xr_a.user_id is not null and xr_a.role in ('super_admin','general_manager') order by xr_a.created_at limit 1;

  -- 01 the plain non-reception account opens first → one fresh space
  perform set_config('request.jwt.claims', jsonb_build_object('sub', oth_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', oth_uid::text, true);
  begin r := public.clinic_reception_training('open'); t := (r->>'workspace_id')::uuid; err := null; exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('01 a plain non-reception employee opens the training space', t is not null, coalesce(err, 'ok'));
  -- 02 reception rights there, never review / manage
  begin
    insert into pg_res(chk, ok, detail) values ('02 view/book/execute/collect allowed in training',
      clinic_reception.access(t, 'view') = oth_admin and clinic_reception.access(t, 'book') = oth_admin and clinic_reception.access(t, 'execute') = oth_admin and clinic_reception.access(t, 'collect') = oth_admin, 'ok');
  exception when others then insert into pg_res(chk, ok, detail) values ('02 view/book/execute/collect allowed in training', false, left(sqlerrm, 200)); end;
  begin x := clinic_reception.access(t, 'review'); err := 'allowed'; exception when others then err := null; end;
  insert into pg_res(chk, ok, detail) values ('03 review refused in training', err is null, coalesce(err, 'refused'));
  begin x := clinic_reception.access(live_ws, 'book'); err := 'allowed'; exception when others then err := null; end;
  insert into pg_res(chk, ok, detail) values ('04 the same account still cannot book in the LIVE workspace', err is null, coalesce(err, 'refused'));
  begin r := public.clinic_reception_training('reset'); err := 'allowed'; exception when others then err := null; end;
  insert into pg_res(chk, ok, detail) values ('05 reset refused to a plain employee', err is null, coalesce(err, 'refused'));

  -- 06 the plain reception account reuses the same space
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin r := public.clinic_reception_training('open'); err := null; exception when others then err := left(sqlerrm, 200); r := null; end;
  insert into pg_res(chk, ok, detail) values ('06 a second open reuses the same space', (r->>'workspace_id')::uuid = t, coalesce(err, 'ok'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);

  -- 07 the seeded catalog
  insert into pg_res(chk, ok, detail) select '07 doctors copied without doctor_key, services without recipe/device',
    (select count(*) from clinic_reception.providers where workspace_id = t) = (select count(*) from clinic_reception.providers where workspace_id = live_ws and active)
    and not exists (select 1 from clinic_reception.providers where workspace_id = t and doctor_key is not null)
    and (select count(*) from clinic_reception.services where workspace_id = t) > 0
    and not exists (select 1 from clinic_reception.services where workspace_id = t and (requires_device or bom <> '[]'::jsonb)),
    (select count(*) from clinic_reception.providers where workspace_id = t) || ' doctors, ' || (select count(*) from clinic_reception.services where workspace_id = t) || ' services';
  insert into pg_res(chk, ok, detail) select '08 agreements, today slots, 10 demo patients (no archive link)',
    (select count(*) from clinic_reception.doctor_agreements where workspace_id = t and status = 'active') > 0
    and (select count(*) from clinic_reception.availability where workspace_id = t) = (select count(*) from clinic_reception.providers where workspace_id = t)
    and (select count(*) from clinic_reception.patients where workspace_id = t and patient_id is null and phone like '0100000%') = 10,
    (select count(*) from clinic_reception.doctor_agreements where workspace_id = t) || ' agreements';

  -- 09 a manager reset archives and makes a new one; the nightly job runs
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mg_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mg_uid::text, true);
  begin r := public.clinic_reception_training('reset'); t2 := (r->>'workspace_id')::uuid; err := null; exception when others then err := left(sqlerrm, 200); end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into pg_res(chk, ok, detail) values ('09 manager reset archives the old space', t2 is not null and t2 <> t
    and (select training_archived_at is not null from clinic_reception.workspaces where id = t), coalesce(err, 'ok'));
  begin perform clinic_reception.training_nightly(); err := null; exception when others then err := left(sqlerrm, 200); end;
  insert into pg_res(chk, ok, detail) values ('10 nightly job runs (one active space per branch)', err is null
    and (select count(*) from clinic_reception.workspaces where training and training_archived_at is null and branch_id is not distinct from public.default_branch_id()) = 1, coalesce(err, 'ok'));
  -- 11 live untouched
  select count(*) into k1 from clinic_reception.providers where workspace_id = live_ws and doctor_key is not null;
  select count(*) into p1 from clinic_reception.patients where workspace_id = live_ws;
  select count(*) into n1 from public.staff_notifications;
  insert into pg_res(chk, ok, detail) values ('11 live doctors / patients / staff notifications untouched', k1 = k0 and p1 = p0 and n1 = n0, k1 || '/' || p1 || '/' || (n1 - n0) || ' new');
  -- 12 personal trial spaces still one per owner
  begin
    insert into clinic_reception.workspaces(name, mode, owner_id) select 'تجربة — تتلغي', 'trial', w.owner_id from clinic_reception.workspaces w where w.mode = 'trial' and not w.training limit 1;
    err := case when found then 'allowed a second personal trial' else 'no personal trial to test' end;
  exception when unique_violation then err := null; end;
  insert into pg_res(chk, ok, detail) values ('12 personal trial spaces still one per owner', err is null or err = 'no personal trial to test', coalesce(err, 'refused'));
end $post$;

insert into pg_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 13, count(*) filter (where ok) || '/' || count(*) from pg_res;
select n, chk, ok, detail from pg_res order by n;
rollback;
