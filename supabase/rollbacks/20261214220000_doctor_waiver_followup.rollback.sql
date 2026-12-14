-- Exact rollback of 20261214220000_doctor_waiver_followup. Restores public.clinic_reception_line_relief's exact text, the confirm_mode
-- CHECK of clinic_reception.line_reliefs, and the previous public.clinic_reception_doctor_payout / clinic_finance.doctor_dues (renamed
-- back). Refused while a waiver row made by a contract term exists (it changed a line's price — decide it first).
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.waiver_followup_saved_defs') is null then raise exception 'الملف 20261214220000 مش متطبّق'; end if;
  -- order guard: 20261214240000 wraps the same doctor_payout / doctor_dues on top of this file's wrappers — roll it back first
  if to_regclass('clinic_finance.business_date_saved_defs') is not null then
    raise exception 'ارجع 20261214240000 (يوم الشغل) الأول — بيلفّ نفس دوال حساب الطبيب فوق الملف ده'; end if;
  if exists (select 1 from clinic_reception.line_reliefs where confirm_mode = 'term') then
    raise exception 'فيه خدمة اتطبّق عليها تنازل دائم من عقد الدكتور — مينفعش الرجوع قبل ما يتقرر'; end if;
end $$;
drop function clinic_finance.doctor_dues(text, date, date);
alter function clinic_finance.doctor_dues_before_waivers(text, date, date) rename to doctor_dues;
revoke all on function clinic_finance.doctor_dues(text, date, date) from public, anon, authenticated;
drop function public.clinic_reception_doctor_payout(text, jsonb, uuid);
alter function clinic_finance.doctor_payout_before_waivers(text, jsonb, uuid) set schema public;
alter function public.doctor_payout_before_waivers(text, jsonb, uuid) rename to clinic_reception_doctor_payout;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;
drop function clinic_reception.line_relief_waived_cases(text, date, date);
do $$ begin execute (select def from clinic_reception.waiver_followup_saved_defs where name = 'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)'); end $$;
revoke all on function public.clinic_reception_line_relief(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_line_relief(uuid, text, jsonb, uuid) to authenticated;
drop trigger line_relief_term_on_order on clinic_reception.orders;
drop function clinic_reception.line_relief_term_on_order();
drop function clinic_reception.line_relief_term_apply(uuid);
drop function clinic_reception.line_relief_term_share(uuid);
alter table clinic_reception.line_reliefs drop constraint line_reliefs_confirm_mode_check;
do $$ declare s record; begin
  for s in select substr(name, 12) c, def from clinic_reception.waiver_followup_saved_defs where name like 'constraint:%' loop
    execute format('alter table clinic_reception.line_reliefs add constraint %I %s', s.c, s.def);
  end loop;
end $$;
drop function clinic_reception.fee_rate_base(uuid, uuid, numeric);
drop table clinic_reception.waiver_followup_saved_defs;
notify pgrst, 'reload schema';
commit;
