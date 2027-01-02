-- Exact way back of 20270104219000_claim_card_not_letter.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.desk_claim_doc(uuid)', array['43c964f9da27d208d947cd2945526010'], array['71335571dfc1ba39b1abb0986ca47b45']),
    ('clinic_reception.entity_mark_appointment(uuid,jsonb,uuid)', array['f999f9f0a5fd615f46bf0fa1a05ef2d6'], array['c6ab22b4e2f1ce335ec7fd665485cbb5'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.desk_claim_doc(uuid)', $q$  -- the number of an approval letter is not a card number (it is printed as authorization_ref)
  if exists (select 1 from clinic_reception.appointments a where a.patient_id = i.patient_id and a.payer_mode = 'letter' and a.payer_contract_id = k and btrim(a.payer_coupon_no) = btrim(member)) then member := null; end if;
  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$,
     $q$  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$),
    ('clinic_reception.entity_mark_appointment(uuid,jsonb,uuid)', $q$(c->>'contract_id')::uuid, case when c->>'mode' = 'letter' then null else c->>'card' end, p_me);   -- a letter's number is not a card
  elsif$q$,
     $q$(c->>'contract_id')::uuid, c->>'card', p_me);
  elsif$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
