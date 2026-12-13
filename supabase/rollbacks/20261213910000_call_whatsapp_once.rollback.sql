-- Exact rollback of 20261213910000_call_whatsapp_once: puts back the saved body (each call queues its own message again).
-- Outbox rows already written with version 'call:<appointment>' stay as history (they are normal approved / delivered messages).
begin;
set local lock_timeout = '5s';
do $$
declare r record; n int := 0;
begin
  if to_regclass('clinic_reception.call_once_saved_defs') is null then raise exception 'الملف ده مش متطبّق (call_once_saved_defs مش موجود)'; end if;
  for r in select sig, def from clinic_reception.call_once_saved_defs loop execute r.def; n := n + 1; end loop;
  if n <> 1 then raise exception 'متوقع دالة واحدة محفوظة، لقيت %', n; end if;
end $$;
drop table clinic_reception.call_once_saved_defs;
notify pgrst, 'reload schema';
commit;
