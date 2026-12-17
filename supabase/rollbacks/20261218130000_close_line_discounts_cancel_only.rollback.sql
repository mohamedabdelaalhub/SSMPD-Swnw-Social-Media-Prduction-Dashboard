-- Exact rollback of 20261218130000_close_line_discounts_cancel_only: the saved trigger body comes back.
begin;
do $$ declare d text; begin
  if to_regclass('clinic_reception.close_line_discounts_saved_defs') is null then raise exception 'الملف مش متطبّق'; end if;
  select def into strict d from clinic_reception.close_line_discounts_saved_defs where name = 'close_line_discounts';
  execute d;
end $$;
drop table clinic_reception.close_line_discounts_saved_defs;
commit;
