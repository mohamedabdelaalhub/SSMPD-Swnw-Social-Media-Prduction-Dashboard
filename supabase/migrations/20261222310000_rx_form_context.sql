-- The doctor's prescription form (owner 2026-12-22, mockup version 2). Part B: what the new form needs from the server. Part A
-- (20261222300000_rx_portal_doses) must be there first. No table, no column, nothing removed.
--   1. public.rx_form_context(patient, prescription): what is filled in by itself — the doctor (the logged-in doctor of today's case, else the one doctor linked to
--      the account, else the one doctor of today's visit, else nobody: he is chosen, never guessed), the center's doctors, the recorded drug-allergy text as it is
--      written, whether the patient has an active portal account (yes / no only), the current nutrition plan, and for a saved prescription: may the caller edit it,
--      is it visible, and how many doses are left. Read only. Only for whoever may write a prescription for this patient today (the same three conditions as the
--      insert policies), inside his branches, never for the assistant account.
--   2. ACCESS CHANGE (needs the owner's word): policy "doctor day update" — the doctor of today's case may edit / stop a prescription HE wrote for that patient.
--      Today he can write and read it but not correct it. Everyone else is as before; the branch, assistant and read-only walls still apply to him.
-- Rollback: supabase/rollbacks/20261222310000_rx_form_context.rollback.sql   PGlite: tests/rx-form-sql.cjs   Live dry-run: tests/rx-form-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.patient_rx_items') is null or to_regprocedure('public.rx_item_doses(uuid)') is null then raise exception 'طبّق 20261222300000_rx_portal_doses أولًا'; end if;
  if to_regprocedure('public.doctor_day_case_patient(uuid)') is null or to_regprocedure('public.report_my_doctor_keys()') is null
     or to_regprocedure('public.patient_in_scope(uuid)') is null or to_regprocedure('public.instinct_not_ai()') is null
     or to_regclass('clinic_reception.visit_triage') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

create or replace function public.rx_form_context(p_patient uuid, p_rx uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_now timestamp := public.rx_now(); is_full boolean; is_case boolean; d jsonb; src text; docs jsonb; r public.patient_prescriptions; rx jsonb;
  lo timestamptz := public.staff_bd_lo(clinic_reception.business_day(now())); hi timestamptz := public.staff_bd_lo(clinic_reception.business_day(now()) + 1);
begin
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  is_full := public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(p_patient);
  is_case := public.doctor_day_case_patient(p_patient);
  if not coalesce(is_full or is_case, false) or not public.instinct_not_ai()
     or (public.patient_branch_ids() is not null and not public.patient_in_scope(p_patient)) then
    raise exception 'لا يمكنك كتابة روشتة لهذا المريض' using errcode = '42501'; end if;

  -- one doctor, or nobody
  select jsonb_agg(x), 'case' into d, src from (select distinct on (pr.doctor_key) pr.name, pr.department specialty from clinic_reception.appointments a
      join clinic_reception.patients rp on rp.id = a.patient_id join clinic_reception.providers pr on pr.id = a.provider_id
     where rp.patient_id = p_patient and clinic_reception.doctor_day_own(a.id) order by pr.doctor_key, a.starts_at) x;
  if d is null then
    select jsonb_agg(x), 'account' into d, src from (select distinct on (btrim(p.doctor_key)) p.name, p.department specialty from clinic_reception.providers p
        join clinic_reception.workspaces w on w.id = p.workspace_id
       where w.mode = 'live' and p.active and btrim(p.doctor_key) in (select btrim(k) from public.report_my_doctor_keys() k) order by btrim(p.doctor_key), p.name) x;
  end if;
  if d is null then
    select jsonb_agg(x), 'visit' into d, src from (select distinct pr.name, pr.department specialty from clinic_reception.appointments a
        join clinic_reception.patients rp on rp.id = a.patient_id join clinic_reception.providers pr on pr.id = a.provider_id join clinic_reception.workspaces w on w.id = a.workspace_id
       where rp.patient_id = p_patient and w.mode = 'live' and a.starts_at >= lo and a.starts_at < hi
         and a.status not in ('cancelled', 'no_show') and coalesce(a.source, '') <> 'sandbox') x;
  end if;
  if jsonb_array_length(coalesce(d, '[]'::jsonb)) = 1 then d := d->0 || jsonb_build_object('source', src); else d := null; end if;
  select coalesce(jsonb_agg(jsonb_build_object('name', x.name, 'specialty', x.department) order by x.name), '[]'::jsonb) into docs
    from (select distinct on (btrim(p.doctor_key)) p.name, p.department from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id
           where w.mode = 'live' and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null order by btrim(p.doctor_key), p.name) x;

  if p_rx is not null then
    select * into r from public.patient_prescriptions where id = p_rx and patient_id = p_patient;
    if r.id is null then raise exception 'الروشتة غير موجودة' using errcode = 'P0002'; end if;
    rx := jsonb_build_object('can_edit', coalesce(is_full or (is_case and r.created_by = me), false),
      'portal_status', (select v.portal_status from public.patient_portal_visibility v where v.entity_type = 'prescription' and v.entity_id = r.id),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('line_id', i.line_id, 'kind', i.kind, 'per_day', i.per_day, 'left', z.n, 'next', to_char(z.a, 'YYYY-MM-DD"T"HH24:MI'))), '[]'::jsonb)
                  from public.patient_rx_items i cross join lateral (select count(*) n, min(q.at) a from public.rx_item_doses(i.id) q where q.at > v_now) z
                 where i.prescription_id = r.id and i.dose_until is null));
  end if;

  return jsonb_build_object('now', to_char(v_now, 'YYYY-MM-DD"T"HH24:MI'), 'doctor', d, 'doctors', docs, 'rx', rx,
    'allergies', (select coalesce(jsonb_agg(jsonb_build_object('text', z.t, 'from', z.f)), '[]'::jsonb) from (
        select coalesce(nullif(btrim(x->>'medication'), ''), 'مسجَّلة بلا تفاصيل') t, 'file' f from public.patient_medical_profile mp,
               jsonb_array_elements(case when jsonb_typeof(mp.chronic_conditions) = 'array' then mp.chronic_conditions else '[]'::jsonb end) x
         where mp.patient_id = p_patient and x->>'name' = 'drug_allergies' and lower(coalesce(x->>'has', '')) in ('true', 'yes', '1', 'نعم')
        union all
        (select btrim(t.allergies), 'triage' from clinic_reception.visit_triage t join clinic_reception.patients rp on rp.id = t.patient_id
           join clinic_reception.workspaces w on w.id = t.workspace_id
          where rp.patient_id = p_patient and w.mode = 'live' and nullif(btrim(t.allergies), '') is not null order by t.updated_at desc limit 1)) z),
    'portal_active', exists (select 1 from public.patient_account_access x join public.patient_accounts a on a.id = x.account_id
        where x.patient_id = p_patient and a.status = 'active' and a.activation_completed_at is not null
          and x.verification_status = 'approved' and x.revoked_at is null and (x.expires_at is null or x.expires_at > now())),
    'nutrition', (select jsonb_build_object('date', n.visit_date, 'name', n.template_name_snapshot, 'meals', n.meals) from public.patient_nutrition_visits n
        where n.patient_id = p_patient and jsonb_typeof(n.meals) = 'array' and jsonb_array_length(n.meals) > 0 order by n.visit_date desc, n.id limit 1));
end $$;
revoke all on function public.rx_form_context(uuid, uuid) from public, anon;
grant execute on function public.rx_form_context(uuid, uuid) to authenticated;

drop policy if exists "doctor day update" on public.patient_prescriptions;
create policy "doctor day update" on public.patient_prescriptions for update to authenticated
  using (created_by = public.my_admin_id() and public.doctor_day_case_patient(patient_id))
  with check (created_by = public.my_admin_id() and public.doctor_day_case_patient(patient_id));

commit;
