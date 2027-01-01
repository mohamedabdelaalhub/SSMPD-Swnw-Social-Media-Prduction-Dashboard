-- Rollback of 20270103301000_paid_credit_note_shares.sql: the old bodies come back exactly. Entries already posted stay. Goes before the rollback of 20270103300000.
begin;
-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_reception.note_shares_saved_defs') is null then raise exception 'هذا الملف غير مطبّق'; end if;
  for z in select * from clinic_reception.note_shares_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% تغيّرت بعد هذا الملف. تراجع عن الأحدث أولًا', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function clinic_reception.note_shares_needs();
drop table clinic_reception.note_shares_saved_defs;
drop table clinic_reception.share_settings;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
