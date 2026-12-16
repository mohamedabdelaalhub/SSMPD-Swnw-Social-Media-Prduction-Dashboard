-- Rollback of 20261216110000_holds_convert_recheck.sql: puts back the exact body saved before the patch (grants untouched; no data changes).
begin;
do $$
declare r record;
begin
  if to_regclass('clinic_reception.holds_convert_saved_defs') is null then return; end if;
  for r in select sig, def from clinic_reception.holds_convert_saved_defs loop
    execute r.def;
  end loop;
  drop table clinic_reception.holds_convert_saved_defs;
end $$;
commit;
