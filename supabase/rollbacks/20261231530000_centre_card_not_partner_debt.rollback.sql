-- Rollback of 20261231530000_centre_card_not_partner_debt: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_expenses_claims(text,jsonb)', $q$where duplicate_of is null and not (source <> 'sheet' and class in ('center_card', 'center_refund')) and coalesce(day, (month || '-01')::date) < st.posting_from)$q$,
     $q$where duplicate_of is null and coalesce(day, (month || '-01')::date) < st.posting_from)$q$),
    ('public.clinic_finance_expenses_claims(text,jsonb)', $q$class not in ('center_offset', 'center_card', 'center_refund') group by month$q$,
     $q$class <> 'center_offset' and class <> 'center_card' group by month$q$),
    ('clinic_finance.ec_partner_file_balance()', $q$where m.source <> 'sheet' and m.class not in ('center_card', 'center_refund') and m.duplicate_of is null$q$,
     $q$where m.source <> 'sheet' and m.duplicate_of is null$q$),
    ('clinic_finance.ec_movements()', $q$        when r.k = 'payment' and r.card = st.center_card_last4 and r.source <> 'sheet' then 'center_refund'
        when r.k = 'payment' then 'payment'
$q$,
     $q$        when r.k = 'payment' then 'payment'
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
