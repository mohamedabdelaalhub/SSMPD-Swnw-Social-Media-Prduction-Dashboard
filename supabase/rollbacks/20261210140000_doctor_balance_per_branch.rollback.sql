-- Rollback for 20261210140000_doctor_balance_per_branch.sql: the 16 patched functions get back the EXACT bodies they had before the
-- migration (saved in clinic_finance.doctor_branch_saved_defs), then the per-branch overloads, helpers, the 4-arg statement / detail /
-- dues RPCs, the payout guard and the payout branch columns are dropped — the doctor's balance is one group balance again.
-- Note: dropping doctor_payouts.branch_id forgets which branch paid each payout made after the migration.
begin;
set local lock_timeout = '5s';
do $$
declare r record; n int := 0;
begin
  if to_regclass('clinic_finance.doctor_branch_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select name, def from clinic_finance.doctor_branch_saved_defs order by name loop execute r.def; n := n + 1; end loop;
  if n <> 16 then raise exception 'النسخ المحفوظة ناقصة (لقيت % بدل 16)', n; end if;
end $$;
drop trigger aa_payout_branch on clinic_finance.doctor_payouts;
drop trigger aa_desk_payout_branch on clinic_finance.desk_payouts;
drop function clinic_finance.payout_branch_guard();
drop function public.clinic_finance_doctor_statement(text, date, date, uuid);
drop function public.clinic_finance_doctor_statement_detail(text, date, date, uuid);
drop function public.clinic_finance_doctor_dues(text, date, date, uuid);
drop function clinic_finance.doctor_debts(text, uuid[]);
drop function clinic_finance.desk_overpaid_cases(text, uuid[]);
drop function clinic_finance.rx_dues(text, uuid[]);
drop function clinic_finance.doctor_payable_now(text, uuid[]);
drop function clinic_finance.desk_payable(text, uuid[]);
drop function clinic_finance.desk_held(text, uuid[]);
drop function clinic_finance.doctor_held_fees(text, uuid[]);
drop function clinic_finance.doctor_held_fees_before_rx(text, uuid[]);
drop function clinic_finance.desk_rx_fees(text, uuid[]);
drop function clinic_finance.doctor_balance(text, uuid[]);
drop function clinic_finance.legacy_doctor_balance(text, uuid[]);
drop function clinic_finance.doctor_report_branches(uuid);
drop function clinic_finance.doctor_view_branches();
drop function clinic_finance.payout_branch(uuid, uuid);
drop function clinic_finance.ws_branch(uuid);
drop index clinic_finance.doctor_payouts_branch;
alter table clinic_finance.desk_payouts drop column branch_id;
alter table clinic_finance.doctor_payouts drop column branch_id;
drop table clinic_finance.doctor_branch_saved_defs;
notify pgrst, 'reload schema';
commit;
