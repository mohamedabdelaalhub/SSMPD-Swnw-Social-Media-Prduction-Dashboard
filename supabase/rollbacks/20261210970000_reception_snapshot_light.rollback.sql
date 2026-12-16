-- Exact rollback of 20261210970000_reception_snapshot_light: puts back the saved bodies of clinic_reception.workspace_snapshot and
-- clinic_reception.controls_snapshot (full services pricing_evidence, the whole outbox again), then drops the new functions and the
-- saved-defs table. Nothing else is touched. The screen's «تحميل رسائل أقدم» button hides itself when outbox_older is absent.
begin;
set local lock_timeout = '5s';
do $$
declare r record; n int := 0;
begin
  if to_regclass('clinic_reception.snapshot_light_saved_defs') is null then raise exception 'الملف ده مش متطبّق (snapshot_light_saved_defs مش موجود)'; end if;
  for r in select sig, def from clinic_reception.snapshot_light_saved_defs order by sig loop
    execute r.def; n := n + 1;
  end loop;
  if n <> 2 then raise exception 'متوقع دالتين محفوظتين، لقيت %', n; end if;
end $$;
drop function public.clinic_reception_outbox_more(uuid, date, date, integer, integer);
drop function clinic_reception.outbox_in_snapshot(uuid, text, timestamptz, uuid, date, date);
drop function clinic_reception.snapshot_light_service(jsonb);
drop table clinic_reception.snapshot_light_saved_defs;
notify pgrst, 'reload schema';
commit;
