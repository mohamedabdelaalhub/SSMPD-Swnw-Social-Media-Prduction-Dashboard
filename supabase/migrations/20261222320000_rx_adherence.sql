-- What the patient did with his prescription (owner 2026-12-22, mockup version 2). Part C: the doctor sees it in «عيادتي اليوم» and in the patient file.
-- Parts A and B (20261222300000_rx_portal_doses, 20261222310000_rx_form_context) must be there first. No table, no column, no policy, nothing removed.
--   public.rx_adherence(patient, prescription, visit): read only. Counts only doses whose time has come (Africa/Cairo): taken / recorded by the patient as not
--   taken / not recorded, which are three different things; exercises up to yesterday; the last 30 days dose by dose. Asked for nothing in particular it answers
--   for the latest prescription (or visit with medicines) that has a dose already due, else the latest one with a schedule.
--   ACCESS CHANGE (needs the owner's word): today's case doctor can read prescriptions but not visit medicines and their dose records; this function shows him
--   those doses for his patient of today. Everyone else already reads the same rows (archive, archive review, leads, the assigned doctor).
--   Branch scope and the assistant block apply as on the tables. It returns no phone, no account, and no stop reason.
-- Rollback: supabase/rollbacks/20261222320000_rx_adherence.rollback.sql   PGlite: tests/rx-adherence-sql.cjs   Live dry-run: tests/rx-adherence-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.rx_form_context(uuid,uuid)') is null or to_regprocedure('public.visit_medication_doses(uuid)') is null then
    raise exception 'طبّق 20261222300000_rx_portal_doses ثم 20261222310000_rx_form_context أولًا'; end if;
end $$;

create or replace function public.rx_adherence(p_patient uuid, p_rx uuid default null, p_visit uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_now timestamp := public.rx_now(); today date := public.rx_now()::date; is_case boolean; out_v jsonb;
begin
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  is_case := coalesce(public.doctor_day_case_patient(p_patient), false);
  if not coalesce(is_case or public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.is_assigned_doctor_for_patient(p_patient), false)
     or not public.instinct_not_ai() or (public.patient_branch_ids() is not null and not public.patient_in_scope(p_patient)) then
    raise exception 'لا يمكنك عرض جرعات هذا المريض' using errcode = '42501'; end if;

  with src as (
    select i.id, 'rx'::text src, p.id grp, p.report_date dt, p.created_at made, p.doctor_name doctor, i.kind, i.name, i.per_day
      from public.patient_rx_items i join public.patient_prescriptions p on p.id = i.prescription_id
     where p.patient_id = p_patient and p_visit is null and (p_rx is null or p.id = p_rx)
    union all
    select m.id, 'visit', t.id, t.visit_date, t.created_at, t.doctor_name, 'drug', concat_ws(' ', m.medicine_name, m.strength), null
      from public.patient_visit_medications m join public.patient_visits t on t.id = m.visit_id
     where t.patient_id = p_patient and p_rx is null and (p_visit is null or t.id = p_visit)),
  d as (select src.*, x.at, x.occ, x.status, case src.kind when 'drug' then x.at <= v_now else x.at::date < today end due from src, lateral (
          select at, occ, status from public.rx_item_doses(src.id) where src.src = 'rx'
          union all select at, null, status from public.visit_medication_doses(src.id) where src.src = 'visit') x),
  pick as (select d.src, d.grp, d.dt, d.doctor from d group by d.src, d.grp, d.dt, d.made, d.doctor order by bool_or(d.due) desc, d.dt desc, d.made desc, d.grp limit 1),
  z as (select d.* from d join pick using (src, grp))
  select jsonb_build_object('src', k.src, 'id', k.grp, 'date', k.dt, 'doctor', k.doctor,
      'visible', not exists (select 1 from public.patient_portal_visibility v where v.entity_type = case k.src when 'rx' then 'prescription' else 'visit' end
                               and v.entity_id = k.grp and v.portal_status in ('hidden', 'internal')),
      'can_edit', k.src = 'rx' and coalesce(public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(p_patient)
                               or (is_case and (select p.created_by = me from public.patient_prescriptions p where p.id = k.grp)), false),
      'total', (select count(*) from z where kind = 'drug'),
      'drugs', (select jsonb_build_object('due', count(*), 'taken', count(*) filter (where status = 'taken'), 'missed', count(*) filter (where status = 'missed'),
                  'unrecorded', count(*) filter (where status is null)) from z where kind = 'drug' and due),
      'exercises', (select jsonb_build_object('due', count(*), 'done', count(*) filter (where status = 'taken')) from z where kind = 'exercise' and due),
      'older', exists (select 1 from z where due and at < today - 29),
      'doses', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'name', name, 'day', at::date, 'time', case when kind = 'drug' then to_char(at, 'HH24:MI') end,
                  'occ', occ, 'of', per_day, 'status', status) order by at::date desc, kind, at, name, occ) from z where due and at >= today - 29), '[]'::jsonb))
    into out_v from pick k;

  return coalesce(out_v, '{}'::jsonb) || jsonb_build_object('now', to_char(v_now, 'YYYY-MM-DD"T"HH24:MI'),
    'portal_active', exists (select 1 from public.patient_account_access x join public.patient_accounts a on a.id = x.account_id
        where x.patient_id = p_patient and a.status = 'active' and a.activation_completed_at is not null
          and x.verification_status = 'approved' and x.revoked_at is null and (x.expires_at is null or x.expires_at > now())),
    'nutrition', exists (select 1 from public.patient_nutrition_visits n where n.patient_id = p_patient and jsonb_typeof(n.meals) = 'array' and jsonb_array_length(n.meals) > 0));
end $$;
revoke all on function public.rx_adherence(uuid, uuid, uuid) from public, anon;
grant execute on function public.rx_adherence(uuid, uuid, uuid) to authenticated;

commit;
