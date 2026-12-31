-- Rollback of 20261231640000_claim_card_not_letter: the changed lines go back letter for letter. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.desk_claim_doc(uuid)', $q$  -- the number of an approval letter is not a card number (it is printed as authorization_ref)
  if exists (select 1 from clinic_reception.appointments a where a.patient_id = i.patient_id and a.payer_mode = 'letter' and a.payer_contract_id = k and btrim(a.payer_coupon_no) = btrim(member)) then member := null; end if;
  if exists (select 1 from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = o.visit_id and a.payer_mode = 'letter' and btrim(a.payer_coupon_no) = btrim(c.snapshot->>'coupon'))
    then c.snapshot := c.snapshot - 'coupon'; end if;
  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$,
     $q$  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$),
    ('clinic_reception.entity_mark_appointment(uuid,jsonb,uuid)', $q$(c->>'contract_id')::uuid, case when c->>'mode' = 'letter' then null else c->>'card' end, p_me);   -- a letter's number is not a card
  elsif$q$,
     $q$(c->>'contract_id')::uuid, c->>'card', p_me);
  elsif$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
