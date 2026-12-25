-- Exact rollback of 20261224110000_desk_payout_auto.sql. Payouts already made automatically stay approved and posted (their review_note says so).
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.desk_auto_saved_defs') is null then raise exception 'الملف مش مطبق'; end if;
  if position('automatic desk payout (20261224110000)' in pg_get_functiondef('public.clinic_reception_doctor_payout(text,jsonb,uuid)'::regprocedure)) = 0 then
    raise exception 'في ملف اتطبّق بعد ده ولفّ حساب الطبيب تاني — ارجعه الأول'; end if;
end $$;

drop function public.clinic_reception_doctor_payout(text, jsonb, uuid);
alter function clinic_finance.doctor_payout_before_auto(text, jsonb, uuid) set schema public;
alter function public.doctor_payout_before_auto(text, jsonb, uuid) rename to clinic_reception_doctor_payout;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

do $$ declare r record; begin
  for r in select def from clinic_finance.desk_auto_saved_defs order by sig loop execute r.def; end loop;
end $$;
drop trigger intermediate_alert_doctor_waits on clinic_finance.doctor_payouts;
drop trigger intermediate_alert_doctor on clinic_finance.doctor_payouts;
create trigger intermediate_alert_doctor after insert on clinic_finance.doctor_payouts for each row execute function clinic_finance.intermediate_alert();
drop function clinic_finance.desk_auto_whole_days();
alter table clinic_finance.desk_payouts drop column auto;
drop table clinic_finance.desk_auto_saved_defs;
notify pgrst, 'reload schema';
commit;
