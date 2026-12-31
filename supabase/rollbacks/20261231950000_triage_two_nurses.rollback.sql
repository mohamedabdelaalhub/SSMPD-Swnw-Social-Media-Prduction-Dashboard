-- Rollback of 20261231950000_triage_two_nurses.sql: public.nursing_before_cost goes back letter for letter (md5 checked), the helper is dropped. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text := pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure); begin
  if md5(d) <> '284cf6e97d56db58f29bf7abf2490d36' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  d := replace(d, E'    p := clinic_reception.triage_merge(p_workspace, p);\n', '');
  d := replace(d, '''kept'', coalesce(p->''kept'', ''[]''), ', '');
  execute d;
  if md5(pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure)) <> 'b6fc2858a954d60e7c4c44cca7d4d797' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop function clinic_reception.triage_merge(uuid, jsonb);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
