-- Exact rollback of 20261217010000_asset_or_expense.sql. Refuses once a classification exists (rolling back would lose it and
-- leave its postings / asset without their record). Restores post_inventory_usage from the saved definition.
begin;
do $$ begin
  if exists (select 1 from clinic_finance.asset_classifications) then raise exception 'فيه تصنيفات اتسجلت — الرجوع هيضيعها، راجع قبل الرجوع'; end if;
end $$;
drop function public.clinic_finance_asset_choice(text, jsonb);
drop function clinic_finance.asset_choice_row(clinic_finance.asset_classifications);
drop function clinic_finance.asset_line_free(uuid);
do $$ declare s record; begin for s in select * from clinic_finance.asset_choice_saved_defs loop execute s.def; end loop; end $$;
revoke all on function clinic_finance.post_inventory_usage() from public, anon, authenticated;
drop table clinic_finance.asset_classifications;
drop table clinic_finance.asset_types;
drop table clinic_finance.asset_choice_saved_defs;
notify pgrst, 'reload schema';
commit;
