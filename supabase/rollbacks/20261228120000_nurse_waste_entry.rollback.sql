-- rollback of 20261228120000_nurse_waste_entry. The stock movements and their ledger entries stay: they are real stock. Refused once a nurse has recorded something,
-- because the review (who, seen or wrong) would be lost; then hide the button instead.
begin;
set local lock_timeout = '5s';

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_reception.nurse_waste_entries') is null then raise exception 'غير مطبق'; end if;
  if exists (select 1 from clinic_reception.nurse_waste_entries) then raise exception 'يوجد هالك مسجل من التمريض، والتراجع يحذف مراجعته'; end if;
end $$;
drop function public.nurse_waste(text, jsonb);
drop function clinic_reception.nurse_waste_row(clinic_reception.nurse_waste_entries);
drop function clinic_reception.nurse_waste_reason(text, text);
drop function clinic_reception.nurse_waste_clean_reversal();
drop function clinic_reception.nurse_waste_stores();
drop table clinic_reception.nurse_waste_entries;
-- <<< rollback <<<

notify pgrst, 'reload schema';
commit;
