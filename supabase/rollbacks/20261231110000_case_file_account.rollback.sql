-- Rollback of 20261231110000_case_file_account: the accounts, their lines, payments and reviews go; part 1 stays. It refuses when a real account (is_test = false) exists.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from case_file.accounts where not is_test) then raise exception 'فيه حسابات حقيقية: احفظها الأول'; end if; end $$;
drop function public.case_file(uuid), public.case_file_one(uuid, uuid), public.case_file_act(uuid, text, jsonb);
drop function case_file.board(uuid), case_file.one(case_file.accounts), case_file.pay_row(case_file.payments), case_file.file_row(case_file.accounts), case_file.sums(case_file.accounts), case_file.parts(case_file.accounts),
  case_file.operation_line(uuid, text, text, text, numeric, numeric, timestamptz, uuid, text), case_file.sync_branch(uuid), case_file.sync(uuid), case_file.withdraw(case_file.accounts, bigint, uuid, text), case_file.from_source(case_file.accounts, text),
  case_file.from_orders(case_file.accounts, text), case_file.from_charges(case_file.accounts, text), case_file.from_companion(case_file.accounts), case_file.from_days(case_file.accounts), case_file.log(case_file.accounts, uuid, text, jsonb, jsonb, text);
drop type case_file.src;
drop table case_file.audit, case_file.reviews, case_file.payments, case_file.lines, case_file.companions, case_file.accounts;
drop function case_file.keep();
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
