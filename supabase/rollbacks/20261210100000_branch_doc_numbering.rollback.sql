-- Rollback for 20261210100000_branch_doc_numbering.sql: both functions get back the EXACT bodies they had before (saved in
-- clinic_reception.branch_numbering_saved_defs). Numbers already given stay as they are (Zamzam ones keep «ZM-…»; Sono never changed).
begin;
set local lock_timeout = '5s';
do $$
declare r record;
begin
  if to_regclass('clinic_reception.branch_numbering_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  if (select count(*) from clinic_reception.branch_numbering_saved_defs) <> 2 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for r in select def from clinic_reception.branch_numbering_saved_defs order by name loop execute r.def; end loop;
end $$;
drop table clinic_reception.branch_numbering_saved_defs;
notify pgrst, 'reload schema';
commit;
