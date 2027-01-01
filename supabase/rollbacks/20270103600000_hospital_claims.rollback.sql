-- Rollback of 20270103600000_hospital_claims: the trigger on the accounts, the public functions and the whole schema «hospital_claims» go. It refuses when a real claim exists or a payer was sent something real.
-- What it wrote elsewhere stays: the limits of the accounts (with their log), the lines of refused implants, the decisions in hospital_bill.settled, the class a payer covers and the pictures. They belong to those modules.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital_claims.claims c join hospital_bill.bills b on b.id = c.bill_id where not b.is_test) or exists (select 1 from hospital_claims.approvals q join case_file.accounts a on a.id = q.account_id where not a.is_test) then raise exception 'فيه موافقات أو مطالبات حقيقية: احفظها الأول'; end if;
end $$;
drop trigger hospital_claims_limit on case_file.accounts;
drop function public.hospital_claims_home(), public.hospital_claims(uuid), public.hospital_claims_one(uuid, text, uuid), public.hospital_claims_file(uuid, uuid), public.hospital_claims_act(uuid, text, jsonb), public.hospital_claims_setup(uuid), public.hospital_claims_setup_act(uuid, text, jsonb);
drop schema hospital_claims cascade;
delete from hospital.assignments where duty = 'claim_reviewer';
delete from hospital.duties where code = 'claim_reviewer';
delete from hospital.numbers where kind = 'claim';
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
