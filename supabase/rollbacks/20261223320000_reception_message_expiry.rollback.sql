-- Rollback of 20261223320000_reception_message_expiry: both functions go back byte for byte, the rule is dropped. No row is touched.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.message_still_useful(text,timestamptz,timestamptz)') is null then
    raise exception 'الملف ده مش متطبّق'; end if;
  execute replace(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure),
    'clinic_reception.message_still_useful(o.kind,o.created_at,a.starts_at) and ', '');
  execute replace(pg_get_functiondef('public.clinic_reception_message_validate(uuid,uuid)'::regprocedure),
    'clinic_reception.message_still_useful(o.kind,o.created_at,a.starts_at) and ', '');
end $$;
drop function clinic_reception.message_still_useful(text, timestamptz, timestamptz);
commit;
