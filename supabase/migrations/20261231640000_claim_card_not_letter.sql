-- The claim sent to an insurer prints a card number only when it is one.
-- Before: a booking with an approval letter saved the letter's number as the patient's membership number, so the claim printed it under «رقم البطاقة», and the first letter's number again on
-- every later claim. Now a letter's number is not saved there, and a number that is a letter of this patient with this contract is not printed as a card (the approval number is still on the claim in
-- authorization_ref). A coupon / card booking and a number written by hand are as before. No row is changed.
-- Rollback: supabase/rollbacks/20261231640000_claim_card_not_letter.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.entity_mark_appointment(uuid,jsonb,uuid)', $q$(c->>'contract_id')::uuid, c->>'card', p_me);
  elsif$q$,
     $q$(c->>'contract_id')::uuid, case when c->>'mode' = 'letter' then null else c->>'card' end, p_me);   -- a letter's number is not a card
  elsif$q$),
    ('clinic_finance.desk_claim_doc(uuid)', $q$  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$,
     $q$  -- the number of an approval letter is not a card number (it is printed as authorization_ref)
  if exists (select 1 from clinic_reception.appointments a where a.patient_id = i.patient_id and a.payer_mode = 'letter' and a.payer_contract_id = k and btrim(a.payer_coupon_no) = btrim(member)) then member := null; end if;
  if exists (select 1 from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = o.visit_id and a.payer_mode = 'letter' and btrim(a.payer_coupon_no) = btrim(c.snapshot->>'coupon'))
    then c.snapshot := c.snapshot - 'coupon'; end if;
  select coalesce(sum(-m.quantity * m.sale_price), 0) into mat$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
