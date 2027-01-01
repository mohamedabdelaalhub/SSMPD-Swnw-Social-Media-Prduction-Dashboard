-- Rollback of 20261216830000_supplier_opening_balance.sql: the previous clinic_finance_supplier_command comes back exactly (it was only
-- moved and renamed), the wrapper and the branch helper are dropped, the supplier balance in the finance snapshot goes back to reviewers
-- only, and the 'supplier_opening' kind / one-per-supplier index are removed.
-- Refused while any supplier opening balance exists (pending, approved or rejected): an approved one already posted its journal entry and
-- supplier_events row, and removing the code must not leave records nobody can read or review. Reverse them first, then roll back.
begin;
set local lock_timeout = '5s';

do $$
begin
  if to_regprocedure('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)') is null then raise exception 'الملف 20261216830000 مش متطبق'; end if;
  if exists (select 1 from clinic_finance.supplier_actions where kind = 'supplier_opening') then
    raise exception 'فيه أرصدة افتتاحية لموردين متسجلة — مينفعش الرجوع قبل ما تتعالج';
  end if;
end $$;

do $$
declare
  d text := pg_get_functiondef('clinic_finance.bank_snapshot_base(date,date,integer)'::regprocedure);
  a text := $s$'suppliers',case when reviewer or clinic_finance.allowed('create') then($s$;
  b text := $s$'suppliers',case when reviewer then($s$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'clinic_finance.bank_snapshot_base اتغيّرت عن النص المتوقع'; end if;
  execute replace(d, a, b);
end $$;

drop function public.clinic_finance_supplier_command(text,jsonb,uuid);
drop function clinic_finance.supplier_opening_branch_ok();
alter function clinic_finance.supplier_command_pre_opening(text,jsonb,uuid) set schema public;
alter function public.supplier_command_pre_opening(text,jsonb,uuid) rename to clinic_finance_supplier_command;
revoke all on function public.clinic_finance_supplier_command(text,jsonb,uuid) from public, anon;
grant execute on function public.clinic_finance_supplier_command(text,jsonb,uuid) to authenticated;

drop index clinic_finance.supplier_one_opening;
alter table clinic_finance.supplier_actions drop constraint supplier_actions_kind_check;
alter table clinic_finance.supplier_actions add constraint supplier_actions_kind_check
  check (kind in ('supplier_payment','supplier_refund','supplier_return','patient_return'));

commit;
