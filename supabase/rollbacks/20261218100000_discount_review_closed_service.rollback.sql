-- Exact rollback of 20261218100000_discount_review_closed_service: the saved service_operation body comes back; requests already rejected
-- stay rejected (a rejection changes nothing on the order).
begin;
do $$ declare d text; begin
  if to_regclass('clinic_reception.discount_review_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  select def into strict d from clinic_reception.discount_review_saved_defs where name = 'service_operation';
  execute d;
end $$;
drop table clinic_reception.discount_review_saved_defs;
commit;
