-- Rollback of 20261231990000_nurse_holds_patient.sql: the two public functions go back letter for letter (md5 checked), the helpers, the holds and their log
-- are dropped. Checks, drafts and prep marks stay. A nursing page that is open meanwhile carries on without holds.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text := pg_get_functiondef('public.nursing_before_doctor_scope(uuid,text,jsonb)'::regprocedure);
  e text := pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure); begin
  if md5(d) <> '5669885fc0d70772da63492f49752bbc' or md5(e) <> 'ca294f0a5579857292e729fd3121ee24' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  execute replace(d, 'clinic_reception.nursing_with_holds(p_workspace', 'public.nursing_before_cost(p_workspace');
  execute replace(e, E'    perform clinic_reception.nursing_hold_supplies(o.visit_id, sc);\n', '');
  if md5(pg_get_functiondef('public.nursing_before_doctor_scope(uuid,text,jsonb)'::regprocedure)) <> '4c57bb53b6886778944e4db36b991874'
     or md5(pg_get_functiondef('public.clinic_reception_performer(uuid,text,jsonb)'::regprocedure)) <> 'b80906f39edc94780651632899bb9591' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop function clinic_reception.nursing_hold_supplies(uuid, jsonb);
drop function clinic_reception.nursing_with_holds(uuid, text, jsonb);
drop function clinic_reception.nursing_hold_key(text);
drop function clinic_reception.nursing_day_holds(jsonb, uuid, boolean);
drop function clinic_reception.nursing_hold_put(uuid, uuid, uuid, text);
drop function clinic_reception.nursing_hold_lock(uuid);
drop function clinic_reception.nursing_hold_end(clinic_reception.nursing_holds, text);
drop function clinic_reception.nursing_hold_over(clinic_reception.nursing_holds);
drop table clinic_reception.nursing_hold_log;
drop table clinic_reception.nursing_holds;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
