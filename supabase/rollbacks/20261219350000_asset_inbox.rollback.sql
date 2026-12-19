-- Exact rollback of 20261219350000_asset_inbox: drops the two wrappers and moves the saved bodies back
-- (clinic_finance.asset_choice_before_inbox → public.clinic_finance_asset_choice, clinic_finance.review_inbox_before_asset →
-- public.clinic_review_inbox), drops the duplicate-guard index / function, and restores the original status check.
-- A request a maker cancelled («إلغاء طلبي») has no place in the old status list: it becomes 'rejected' with its note kept
-- («ألغاه صاحب الطلب…») — same effect (nothing posted, line / cash freed). Nothing else is touched.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare d text; cn text; cd text;
begin
  if to_regprocedure('clinic_finance.asset_choice_before_inbox(text,jsonb)') is null then raise exception 'الملف 20261219350000 مش متطبّق'; end if;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_asset() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;

  drop function public.clinic_finance_asset_choice(text, jsonb);
  alter function clinic_finance.asset_choice_before_inbox(text, jsonb) rename to clinic_finance_asset_choice;
  alter function clinic_finance.clinic_finance_asset_choice(text, jsonb) set schema public;
  revoke all on function public.clinic_finance_asset_choice(text, jsonb) from public, anon;
  grant execute on function public.clinic_finance_asset_choice(text, jsonb) to authenticated;

  drop index clinic_finance.asset_classifications_supplier_ref;
  drop function clinic_finance.asset_ref_key(text);

  update clinic_finance.asset_classifications set status = 'rejected' where status = 'cancelled';
  select def into d from clinic_finance.asset_choice_saved_defs where sig = 'inbox:status_constraint';
  cn := split_part(d, E'\n', 1); cd := substr(d, length(cn) + 2);
  alter table clinic_finance.asset_classifications drop constraint asset_classifications_status_cancel;
  execute format('alter table clinic_finance.asset_classifications add constraint %I %s', cn, cd);
  delete from clinic_finance.asset_choice_saved_defs where sig = 'inbox:status_constraint';
end $$;
-- <<< rollback <<<
commit;
