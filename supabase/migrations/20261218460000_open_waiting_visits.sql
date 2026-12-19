-- «زيارات مفتوحة بها خدمات لم تُنفَّذ» (owner 2026-12-18 via main 10, variant A + part b; mockup
-- docs/ui-references/mockups/execute-before-collect.html). Real case: live visit 639 (walk-in after midnight, one service never executed,
-- nothing collected) stayed open ~20 h and no screen showed it — the reception snapshot only returns visits OPENED inside the requested
-- day range, so an open visit from yesterday is invisible today.
-- ONE read-only function for the shift-close list and the board badge «مفتوحة منذ أمس»:
--   public.clinic_reception_open_waiting_visits(p_workspace) → jsonb array (newest work day last, max 200) of the workspace's OPEN visits
--   that still have at least one 'ordered' (not executed) service, any day: visit_id, visit_no, appointment_id, patient_id, file_no
--   (no name / phone), services [{id, name}], opened_at, work_day, before_today (work day earlier than today's), age_days (work days
--   since), opened_by (staff name). The screen shows the last 2 work days and folds older ones under «عرض الأقدم (N)».
-- Gated by clinic_reception.access(p_workspace, 'view') — the same gate as the reception snapshot (workspace members / managers, and on the
-- live workspace also nursing / sono_doctor by role, 20261022194140). No write, no snapshot change.
-- Rollback: supabase/rollbacks/20261218460000_open_waiting_visits.rollback.sql — live dry-run: tests/open-waiting-visits-live-rollback.sql
begin;
do $$ begin
  if to_regprocedure('public.clinic_reception_open_waiting_visits(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.business_day(timestamptz)') is null then
    raise exception 'clinic_reception.access / business_day غير موجودة'; end if;
end $$;

create function public.clinic_reception_open_waiting_visits(p_workspace uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); today date := clinic_reception.business_day(now()); out jsonb;
begin
  select coalesce(jsonb_agg(x order by x->>'opened_at'), '[]'::jsonb) into out from (
    select jsonb_build_object(
             'visit_id', v.id, 'visit_no', v.visit_no, 'appointment_id', v.appointment_id, 'patient_id', v.patient_id,
             'file_no', (select p.file_no from clinic_reception.patients p where p.id = v.patient_id),
             'services', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'name', coalesce(o.snapshot->>'name', 'خدمة')) order by o.created_at), '[]'::jsonb)
                            from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered'),
             'opened_at', v.opened_at, 'work_day', clinic_reception.business_day(v.opened_at),
             'before_today', clinic_reception.business_day(v.opened_at) < today,
             'age_days', today - clinic_reception.business_day(v.opened_at),
             'opened_by', coalesce((select a.name from public.admins a where a.id = v.opened_by), '')) x
      from clinic_reception.visits v
     where v.workspace_id = p_workspace and v.status = 'open'
       and exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered')
     order by v.opened_at desc limit 200) q;
  return out;
end $$;
revoke all on function public.clinic_reception_open_waiting_visits(uuid) from public, anon;
grant execute on function public.clinic_reception_open_waiting_visits(uuid) to authenticated;

commit;
