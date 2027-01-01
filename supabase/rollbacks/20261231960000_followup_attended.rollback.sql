-- Rollback of 20261231960000_followup_attended.sql: refresh_overdue_followups goes back letter for letter (md5 checked). Rows it marked meanwhile stay as they are.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) <> 'cb1862570e3cd6d34e7714c08d070cd4' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
end $$;
-- grant-decision: public.refresh_overdue_followups
CREATE OR REPLACE FUNCTION public.refresh_overdue_followups()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  changed_count integer;
begin
  perform public.require_staff_caller();
  update public.patient_visits
  set follow_up_status = 'no_show',
      follow_up_status_at = now()
  where follow_up_date is not null
    and follow_up_status in ('pending', 'rescheduled')
    and follow_up_date < timezone('Africa/Cairo', now())::date;

  get diagnostics changed_count = row_count;
  return changed_count;
end;
$function$;
do $$ begin
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) <> '230f2c965a8b9c6e54852d510a736d47' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
