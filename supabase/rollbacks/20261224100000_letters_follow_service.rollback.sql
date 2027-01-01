-- Rollback of 20261224100000_letters_follow_service: the four functions come back exactly as saved. Run it BEFORE the rollback of 20261223330000,
-- 20261222100000 or 20261213100000. Letters and cases that already moved with their booking stay with it (the same version as the booking, same code).
begin;
set local lock_timeout = '3s';
do $$ declare r record; begin
  if to_regclass('clinic_reception.letters_follow_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if;
  for r in select * from clinic_reception.letters_follow_saved_defs loop
    if (select md5(prosrc) from pg_proc where oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد التطبيق — راجع الفرق الأول', r.name; end if;
  end loop;
end $$;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_reception.letters_follow_saved_defs loop execute r.def; end loop;
end $$;
drop function clinic_reception.booking_papers_follow(uuid, uuid, uuid);
drop table clinic_reception.letters_follow_saved_defs;
-- <<< rollback <<<
commit;
