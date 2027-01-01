-- Rollback of 20261231950000_triage_two_nurses.sql: public.nursing_before_cost goes back letter for letter (md5 checked), the helpers are dropped.
-- No data to undo: the log rows written meanwhile keep one more key («form»), which nothing else reads.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare d text := pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure); begin
  if md5(d) <> '1382174df39a02cf69d3580fdff72c7d' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  d := replace(d, E'    p := clinic_reception.triage_merge(p_workspace, p);\n    if p ? ''refused'' then return p->''refused''; end if;\n', '');
  d := replace(d, '''states'', states, ''form'', p->''form'')', '''states'', states)');
  d := replace(d, '''kept'', coalesce(p->''kept'', ''[]''), ''kept_values'', coalesce(p->''kept_values'', ''{}''), ', '');
  execute d;
  if md5(pg_get_functiondef('public.nursing_before_cost(uuid,text,jsonb)'::regprocedure)) <> 'b6fc2858a954d60e7c4c44cca7d4d797' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
drop function clinic_reception.triage_merge(uuid, jsonb), clinic_reception.triage_by(uuid, int, text, jsonb), clinic_reception.triage_say(text, jsonb), clinic_reception.triage_at(uuid, int), clinic_reception.triage_norm(jsonb);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
