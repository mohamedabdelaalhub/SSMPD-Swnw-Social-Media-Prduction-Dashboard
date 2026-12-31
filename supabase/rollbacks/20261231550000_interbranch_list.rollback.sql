-- Rollback of 20261231550000_interbranch_list: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_interbranch(text,jsonb,uuid)', $q$(select jsonb_agg(jsonb_build_object('branch_id', b.branch_id, 'balance', b.balance)) from (select l.branch_id, sum(l.debit - l.credit) balance
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id) b)$q$,
     $q$(select jsonb_agg(jsonb_build_object('branch_id', l.branch_id, 'balance', sum(l.debit - l.credit)))
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id)$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
