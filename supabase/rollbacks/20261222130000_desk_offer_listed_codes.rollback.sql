-- Rollback of 20261222130000_desk_offer_listed_codes: the saved definition of desk_offer_service_out comes back exactly.
-- Run it BEFORE the rollback of 20261220130000_desk_offers.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
do $do$
declare fn constant text := 'clinic_reception.desk_offer_service_out(text,uuid,uuid)'; d text; m text;
begin
  if to_regclass('clinic_reception.offer_listed_codes_saved') is null then raise exception 'الملف ده مش متطبق'; end if;
  select md5(prosrc) into m from pg_proc where oid = fn::regprocedure;
  if m <> '24f500d6c959dc8e8774906bf5a73cd8' then raise exception 'desk_offer_service_out اتغيّرت بعد التطبيق (md5 %) — راجع الفرق الأول', m; end if;
  select def into d from clinic_reception.offer_listed_codes_saved where name = fn;
  execute d;
  select md5(prosrc) into m from pg_proc where oid = fn::regprocedure;
  if m <> 'dcdc1f5e8397ed54b9360bea36262371' then raise exception 'الرجوع مش مطابق (md5 %)', m; end if;
end $do$;
drop table clinic_reception.offer_listed_codes_saved;
commit;
