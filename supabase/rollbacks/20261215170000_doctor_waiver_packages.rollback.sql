-- Exact rollback of 20261215170000_doctor_waiver_packages: the execution trigger and its two functions and the record table dropped;
-- line_relief_term_on_order back to its saved text.
-- Refused once a package session was adjusted (its invoice / package / ledger lines were changed by this file — reverse them first).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.package_waiver_shares') is null then raise exception 'الملف 20261215170000 مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.package_waiver_shares) then
    raise exception 'فيه جلسات باكج اتطبّق عليها تنازل الطبيب — مينفعش الرجوع قبل عكسها'; end if;
end $$;
drop trigger package_waiver_on_execute on clinic_reception.orders;
drop function clinic_reception.package_waiver_on_execute();
drop function clinic_reception.package_waiver_share(uuid);
drop table clinic_reception.package_waiver_shares;
do $$ begin execute (select def from clinic_reception.waiver_packages_saved_defs where name = 'clinic_reception.line_relief_term_on_order()'); end $$;
drop table clinic_reception.waiver_packages_saved_defs;
notify pgrst, 'reload schema';
commit;
