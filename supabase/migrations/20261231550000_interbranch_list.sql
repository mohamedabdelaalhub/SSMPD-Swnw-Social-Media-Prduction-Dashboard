-- «الحساب الجاري بين الفروع»: the list opens again.
-- Before: the balances line put a sum inside an aggregate (error 42803), so 'list' failed for everybody and the section hid itself. Now the sums are made first.
-- Requests, approvals and entries are not changed.
-- Rollback: supabase/rollbacks/20261231550000_interbranch_list.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_interbranch(text,jsonb,uuid)', $q$(select jsonb_agg(jsonb_build_object('branch_id', l.branch_id, 'balance', sum(l.debit - l.credit)))
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id)$q$,
     $q$(select jsonb_agg(jsonb_build_object('branch_id', b.branch_id, 'balance', b.balance)) from (select l.branch_id, sum(l.debit - l.credit) balance
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id) b)$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
