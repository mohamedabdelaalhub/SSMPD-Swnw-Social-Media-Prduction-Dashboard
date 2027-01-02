-- «الحساب الجاري بين الفروع»: the list opens again.
-- Before: the balances line put a sum inside an aggregate (error 42803), so 'list' failed for everybody and the section hid itself. Now the sums are made first.
-- Requests, approvals and entries are not changed.
-- Rollback: supabase/rollbacks/20270104211000_interbranch_list.rollback.sql — live test: tests/check-fix-interbranch-list-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_interbranch(text,jsonb,uuid)', array['71b6559322accf97d5e782917bdd4624'], array['63cc2ebf58fc79b38b954bab79ede950'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_finance_interbranch(text,jsonb,uuid)', $q$(select jsonb_agg(jsonb_build_object('branch_id', l.branch_id, 'balance', sum(l.debit - l.credit)))
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id)$q$,
     $q$(select jsonb_agg(jsonb_build_object('branch_id', b.branch_id, 'balance', b.balance)) from (select l.branch_id, sum(l.debit - l.credit) balance
         from clinic_finance.lines l where l.account = '1180' and l.branch_id = any(public.my_branch_ids()) group by l.branch_id) b)$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
