-- Rollback of 20270102120000_hospital_bill_leaving: the trigger on the permits, the four public functions and every table of the bill go; part 1 stays. It refuses when a real bill (is_test = false) exists.
-- The permits that were issued stay in hospital.patient_permits, and the payments in the case file: they are theirs.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital_bill.bills where not is_test) then raise exception 'فيه فواتير حقيقية: احفظها الأول'; end if; end $$;
drop trigger hospital_bill_guard on hospital.patient_permits;
drop function public.hospital_bill(uuid), public.hospital_bill_one(uuid, uuid), public.hospital_bill_file(uuid, uuid), public.hospital_bill_act(uuid, text, jsonb);
drop function hospital_bill.one(uuid, uuid), hospital_bill.board(uuid), hospital_bill.refund_json(hospital_bill.refunds), hospital_bill.note_json(hospital_bill.notes), hospital_bill.stay_row(inpatient.stays), hospital_bill.steps(uuid), hospital_bill.permit_guard(),
  hospital_bill.permit_checks(uuid), hospital_bill.last_permit(uuid), hospital_bill.late(hospital_bill.bills), hospital_bill.now_sums(hospital_bill.bills), hospital_bill.draft(case_file.accounts), hospital_bill.approval(case_file.accounts, numeric),
  hospital_bill.groups(jsonb), hospital_bill.ops_open(case_file.accounts), hospital_bill.items(case_file.accounts), hospital_bill.file_add(uuid, jsonb, uuid), hospital_bill.money(numeric), hospital_bill.log(uuid, uuid, uuid, text, jsonb, text);
drop table hospital_bill.audit, hospital_bill.papers, hospital_bill.refunds, hospital_bill.taken, hospital_bill.notes, hospital_bill.files, hospital_bill.bill_lines, hospital_bill.bills, hospital_bill.settled, hospital_bill.covers, hospital_bill.blood, hospital_bill.returns, hospital_bill.closings, hospital_bill.orders;
drop function hospital_bill.keep();
delete from hospital.numbers where kind in ('final_bill', 'bill_note');
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
