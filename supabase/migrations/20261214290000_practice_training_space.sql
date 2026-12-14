-- «وضع التجربة» P1 — the shared TRAINING space (owner 2026-12-14 via main chat 9; defaults approved: one shared space per branch,
-- every active employee, reset 04:30 + a manager button). A training space is an ordinary NON-LIVE reception workspace (mode 'trial'),
-- so every existing live-only guard (postings → trial journal, shifts, stock, outbox, reports …) already keeps it out of the real data;
-- #1453 closes the remaining reception gaps and the finance chat closes f1–f5 BEFORE the header switch (P2) is turned on.
--   * clinic_reception.workspaces + training (bool) + training_archived_at; the old one-trial-per-owner rule stays for personal
--     trial spaces only (partial unique index instead of the constraint — the constraint is restored by the rollback);
--   * clinic_reception.training_reset(branch): a FRESH training space for the branch — a copy of the live catalog (doctors by name
--     only, no doctor_key; services with their prices but NO stock recipe and no device; one ACTIVE doctor agreement per doctor and
--     service of his department at the live rate or 0), today's availability for every doctor, 10 DEMO patients with fake 0100000xxxx
--     phones and never a link to the patient archive. The previous space is archived (kept, unreachable), so a reset never deletes rows;
--   * clinic_reception.access is wrapped: inside an ACTIVE training space any active employee gets the reception rights (view / book /
--     execute / collect — never review, manage, reports or warehouse); everywhere else the previous body decides (unchanged);
--   * public.clinic_reception_training('open') → the branch's current training space (created on first use; the caller becomes a member
--     with the reception rights so the screens show their buttons); ('reset') → super admin / general manager only, audited;
--   * nightly at 04:30 Cairo (02:30 UTC, pg_cron when present): a fresh space for every branch that has one.
-- Nothing here is reachable from the screens until P2 adds the switch. Nothing removed.
-- Rollback: supabase/rollbacks/20261214290000_practice_training_space.rollback.sql — Live dry-run: tests/practice-training-space-live-rollback.sql
begin;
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
commit;
