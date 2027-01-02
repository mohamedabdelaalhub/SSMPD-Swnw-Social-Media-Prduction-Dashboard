-- Exact way back of 20270104214000_centre_card_not_partner_debt.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('public.clinic_finance_expenses_claims(text,jsonb)', array['7a37ec7b1389a00c1ecba4f6a8c8f311'], array['851cc70259cf787ebc01307e86cbb00c']),
    ('clinic_finance.ec_partner_file_balance()', array['6483da4c600cbf2a045905470acb55ef'], array['e45b88c955fd0ee0820cb63c53f10847']),
    ('clinic_finance.ec_movements()', array['0fc0856cd9af691dd107adbbfa0a421c'], array['42b17719a840510fee9453c65a8a86e6'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('public.clinic_finance_expenses_claims(text,jsonb)', $q$where duplicate_of is null and not (source <> 'sheet' and class in ('center_card', 'center_refund')) and coalesce(day, (month || '-01')::date) < st.posting_from)$q$,
     $q$where duplicate_of is null and coalesce(day, (month || '-01')::date) < st.posting_from)$q$),
    ('public.clinic_finance_expenses_claims(text,jsonb)', $q$class not in ('center_offset', 'center_card', 'center_refund') group by month$q$,
     $q$class <> 'center_offset' and class <> 'center_card' group by month$q$),
    ('clinic_finance.ec_partner_file_balance()', $q$where m.source <> 'sheet' and m.class not in ('center_card', 'center_refund') and m.duplicate_of is null$q$,
     $q$where m.source <> 'sheet' and m.duplicate_of is null$q$),
    ('clinic_finance.ec_movements()', $q$        when r.k = 'payment' and r.card = st.center_card_last4 and r.source <> 'sheet' and clinic_finance.centre_card_refund_apart_on() then 'center_refund'
        when r.k = 'payment' then 'payment'
$q$,
     $q$        when r.k = 'payment' then 'payment'
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.centre_card_refund_apart_on();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
