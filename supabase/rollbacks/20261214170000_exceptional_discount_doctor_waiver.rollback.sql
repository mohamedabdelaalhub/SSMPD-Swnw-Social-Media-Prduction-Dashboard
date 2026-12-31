-- Exact rollback of 20261214170000_exceptional_discount_doctor_waiver. clinic_reception.fee_rate gets back the exact text saved before
-- the patch. Refused while an APPROVED exceptional discount / doctor waiver or an ACTIVE / ENDED contract term exists (they changed a
-- line's price or a doctor's fee — decide them first); pending / rejected / cancelled requests are removed with the tables.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.line_relief_saved_defs') is null then raise exception 'الملف 20261214170000 مش متطبّق'; end if;
  -- order guard: 20261214220000 builds on this file's tables and functions — roll it back first
  if to_regclass('clinic_reception.waiver_followup_saved_defs') is not null then
    raise exception 'ارجع 20261214220000 (متابعة التنازل) الأول — مبني على الملف ده'; end if;
  if exists (select 1 from clinic_reception.line_reliefs where status = 'approved') then
    raise exception 'فيه خصم استثنائي أو تنازل طبيب اتطبّق على خدمة — مينفعش الرجوع قبل ما يتقرر'; end if;
  if exists (select 1 from clinic_finance.doctor_fee_waiver_terms where status in ('active', 'ended')) then
    raise exception 'فيه تنازل دائم في عقد طبيب اتعمل بيه — مينفعش الرجوع قبل ما يتقرر'; end if;
end $$;
do $$ begin execute (select def from clinic_reception.line_relief_saved_defs where name = 'fee_rate'); end $$;
revoke all on function clinic_reception.fee_rate(uuid, uuid, numeric) from public, anon, authenticated;
drop function public.clinic_reception_line_relief(uuid, text, jsonb, uuid);
drop function clinic_reception.line_relief_json(clinic_reception.line_reliefs, uuid);
drop trigger line_relief_no_other_discount on clinic_reception.discount_requests;
drop function clinic_reception.line_relief_no_other_discount();
drop function clinic_reception.fee_waived(uuid, uuid);
drop function clinic_reception.line_relief_apply(uuid);
drop function clinic_reception.line_relief_share(uuid, numeric);
drop function clinic_reception.line_relief_block(uuid);
drop function clinic_reception.line_relief_finance(boolean);
drop function clinic_reception.line_relief_is_doctor(uuid);
drop function clinic_reception.line_relief_can_approve(numeric);
drop function clinic_reception.line_relief_limits();
drop table clinic_finance.doctor_fee_waiver_terms;
drop table clinic_reception.line_reliefs;
drop table clinic_reception.line_relief_saved_defs;
notify pgrst, 'reload schema';
commit;
