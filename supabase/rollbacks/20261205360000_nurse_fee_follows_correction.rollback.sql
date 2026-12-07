-- Rollback for 20261205360000_nurse_fee_follows_correction.sql: the correction goes back to moving the performer only.
-- Money already moved stays as posted (its journal rows and clinic_reception.fee_reroutes are the record) — snapshot fee_reroutes first if
-- it must be kept: the table is dropped here.
begin;
drop function public.clinic_reception_set_performer(uuid, uuid, uuid, text);
alter function clinic_reception.set_performer_before_reroute(uuid, uuid, uuid, text) set schema public;
alter function public.set_performer_before_reroute(uuid, uuid, uuid, text) rename to clinic_reception_set_performer;
revoke all on function public.clinic_reception_set_performer(uuid, uuid, uuid, text) from public, anon;
grant execute on function public.clinic_reception_set_performer(uuid, uuid, uuid, text) to authenticated;
drop function clinic_reception.fee_reroute(uuid, text);
drop function clinic_reception.nurse_key_ok(text, date);
drop table clinic_reception.fee_reroutes;
do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'public.clinic_reception_set_performer(uuid,uuid,uuid,text)'::regprocedure) <> '608741e39884e1de819fae65489e9e1e' then
    raise exception 'الاسترجاع مش مطابق'; end if;
end $$;
commit;
