-- Rollback of 20261205480000_package_same_service_code.sql: the three saved definitions go back exactly as they were, then the
-- helper and the saved table go. Orders already linked to a package stay linked (they are normal package sessions).
begin;
do $$ declare r record; begin
  if to_regclass('clinic_reception.package_code_saved') is null then return; end if;
  for r in select name, def from clinic_reception.package_code_saved loop execute r.def; end loop;
end $$;
drop table if exists clinic_reception.package_code_saved;
drop function if exists clinic_reception.same_service_code(uuid, uuid);
commit;
