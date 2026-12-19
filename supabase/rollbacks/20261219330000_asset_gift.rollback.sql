-- Exact rollback of 20261219330000_asset_gift: refused once a gift request exists; restores the saved bodies of
-- public.clinic_finance_asset_choice and clinic_finance.asset_choice_row, the original «اتدفع منين» constraint, drops the gift columns /
-- constraints / function, and removes the gift account if it has no lines.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare d text; k text; cn text; cd text;
begin
  if to_regprocedure('clinic_finance.gift_asset_account()') is null then raise exception 'الملف 20261219330000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.asset_classifications where funding = 'gift') then raise exception 'فيه هدايا متسجّلة — مينفعش الرجوع'; end if;
  select def into d from clinic_finance.asset_choice_saved_defs where sig = 'gift:public.clinic_finance_asset_choice(text,jsonb)'; execute d;
  select def into d from clinic_finance.asset_choice_saved_defs where sig = 'gift:clinic_finance.asset_choice_row'; execute d;
  select def into d from clinic_finance.asset_choice_saved_defs where sig = 'gift:constraint';
  cn := split_part(d, E'\n', 1); cd := substr(d, length(cn) + 2);
  alter table clinic_finance.asset_classifications drop constraint asset_classifications_gift_rules, drop constraint asset_classifications_funding_gift;
  execute format('alter table clinic_finance.asset_classifications add constraint %I %s', cn, cd);
  alter table clinic_finance.asset_classifications drop column donor_name, drop column gift_ref;
  k := clinic_finance.gift_asset_account();
  if not exists (select 1 from clinic_finance.lines where account = k) then
    if to_regclass('clinic_finance.account_config') is not null then delete from clinic_finance.account_config where code = k; end if;
    delete from clinic_finance.accounts where code = k;
  end if;
  delete from clinic_finance.asset_choice_saved_defs where sig like 'gift:%';
end $$;
drop function clinic_finance.gift_asset_account();
revoke all on function public.clinic_finance_asset_choice(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_asset_choice(text, jsonb) to authenticated;
revoke all on function clinic_finance.asset_choice_row(clinic_finance.asset_classifications) from public, anon, authenticated;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
