-- Follow-ups: a patient who came is no longer written «مجاش المتابعة».
-- Before: refresh_overdue_followups (the patient file calls it after every save, for ALL patients) turned every past follow-up to no_show from the date alone.
--   A patient who came on the day and has the visit in the file was marked absent, in the file, in the portal and in the attendance figure.
-- Now, for a follow-up whose date has passed and that nobody confirmed:
--   1) a visit on that day or later with the same doctor, or written as a follow-up with no doctor named → attended;
--   2) a visit on that day or later that is not clearly this follow-up (another doctor) → left as it is, for a person to decide («تم الحضور» / «لم يتم الحضور»);
--   3) no visit at all → no_show, as before.
-- Rows already marked are not touched. Signature, grants, the caller check and search_path as before.
-- Rollback: supabase/rollbacks/20261231960000_followup_attended.rollback.sql — test: tests/followup-attended-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) = 'cb1862570e3cd6d34e7714c08d070cd4' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) <> '230f2c965a8b9c6e54852d510a736d47' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.refresh_overdue_followups
create or replace function public.refresh_overdue_followups() returns integer
language plpgsql security definer set search_path to 'public' as $function$
declare
  changed_count integer;
begin
  perform public.require_staff_caller();
  with due as (
    select v.id, bool_or(c.id is not null) as came,
           bool_or(btrim(coalesce(c.doctor_name, '')) = btrim(coalesce(v.doctor_name, '')) and btrim(coalesce(v.doctor_name, '')) <> ''
                   or c.encounter_type = 'follow_up' and (btrim(coalesce(c.doctor_name, '')) = '' or btrim(coalesce(v.doctor_name, '')) = '')) as this_one
      from public.patient_visits v
      left join public.patient_visits c on c.patient_id = v.patient_id and c.id <> v.id and c.visit_date >= v.follow_up_date and c.visit_date > v.visit_date
     where v.follow_up_date is not null
       and v.follow_up_status in ('pending', 'rescheduled')
       and v.follow_up_date < timezone('Africa/Cairo', now())::date
     group by v.id)
  update public.patient_visits p
  set follow_up_status = case when due.this_one then 'attended' else 'no_show' end,
      follow_up_status_at = now()
  from due
  where p.id = due.id and (due.this_one or not due.came);

  get diagnostics changed_count = row_count;
  return changed_count;
end;
$function$;
do $$ begin
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) <> 'cb1862570e3cd6d34e7714c08d070cd4' then raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
