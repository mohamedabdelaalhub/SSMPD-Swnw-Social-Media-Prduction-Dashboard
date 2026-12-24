-- Rollback of 20261224040000_entity_options_speed: both functions go back byte for byte, same rights. No data.
begin;
set local lock_timeout = '3s';
do $$ begin if to_regclass('clinic_reception.entity_options_saved_defs') is null then raise exception 'الملف ده مش متطبّق'; end if; end $$;
-- >>> rollback >>>
do $$ declare r record; begin
  for r in select * from clinic_reception.entity_options_saved_defs order by name loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع في الأحدث الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop function clinic_reception.entity_percents(uuid, date, uuid);
drop table clinic_reception.entity_options_saved_defs;
-- <<< rollback <<<
commit;
