-- Exact rollback of 20261214240000_business_date.
--   * refused while a LATER rename-wrap sits on top of this file's wrappers (e.g. 20261214220000 «تنازل الطبيب» applied after this one):
--     roll that one back first;
--   * the three report functions get their saved text back; the two wrappers are dropped and the saved bodies renamed back;
--   * triggers, helpers, the RPC, the setting / notes tables are dropped;
--   * clinic_finance.entries.business_date: history was never re-dated; rows inserted after the apply get the old default (the Cairo
--     calendar date of created_at) unless that or their current date is inside a closed period (then left as they are);
--   * clinic_reception.journal: the after-settlement keys this file added to dimensions are removed; the business_date column is dropped.
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.business_date_settings') is null then raise exception 'الملف ده مش متطبّق'; end if;
  -- order guard: 20261214260000 (reports on the work day, phase 2a) uses work_day / business_day of this file — roll it back first
  if to_regclass('clinic_finance.business_date_p2a_saved_defs') is not null then
    raise exception 'ارجع 20261214260000 (تقارير يوم الشغل) الأول — مبني على الملف ده'; end if;
  if position('business_date wrapper (20261214240000)' in pg_get_functiondef('public.clinic_reception_doctor_payout(text,jsonb,uuid)'::regprocedure)) = 0
     or position('business_date wrapper (20261214240000)' in pg_get_functiondef('clinic_finance.doctor_dues(text,date,date)'::regprocedure)) = 0 then
    raise exception 'في ملف اتطبّق بعد ده ولفّ حساب الطبيب تاني (مثلاً 20261214220000) — ارجعه الأول';
  end if;
end $$;

-- reports
do $$
declare r record;
begin
  for r in select sig, def from clinic_finance.business_date_saved_defs loop
    execute r.def;
  end loop;
end $$;

-- the doctor wrappers
drop function public.clinic_reception_doctor_payout(text, jsonb, uuid);
alter function clinic_finance.doctor_payout_before_business_date(text, jsonb, uuid) set schema public;
alter function public.doctor_payout_before_business_date(text, jsonb, uuid) rename to clinic_reception_doctor_payout;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;
drop function clinic_finance.doctor_dues(text, date, date);
alter function clinic_finance.doctor_dues_before_business_date(text, date, date) rename to doctor_dues;
revoke all on function clinic_finance.doctor_dues(text, date, date) from public, anon, authenticated;

-- triggers + helpers + RPC
drop trigger ab_stamp_business_date on clinic_reception.journal;
drop trigger ab_stamp_business_date on clinic_finance.entries;
drop function public.clinic_finance_business_date(text, jsonb);
drop function clinic_finance.mark_after_settlement(jsonb);
drop function clinic_finance.after_settlement_cases(text, date, date, uuid);
drop function clinic_reception.stamp_business_date();
drop function clinic_finance.stamp_business_date();
drop function clinic_finance.business_date_pick(text, uuid, text, text, text, uuid, uuid, uuid, boolean);

-- finance dates
do $$
declare closed date := (select max(closed_through) from clinic_finance.periods); at0 timestamptz := (select applied_at from clinic_finance.business_date_settings where id);
begin
  update clinic_finance.entries e set business_date = (e.created_at at time zone 'Africa/Cairo')::date
   where e.created_at >= at0 and e.business_date is distinct from (e.created_at at time zone 'Africa/Cairo')::date
     and (closed is null or (e.business_date > closed and (e.created_at at time zone 'Africa/Cairo')::date > closed));
end $$;

-- the reception journal
update clinic_reception.journal set dimensions = dimensions - 'after_settlement' - 'work_day' where dimensions ? 'after_settlement';
drop index clinic_reception.reception_journal_after_settlement;
drop index clinic_reception.reception_journal_business_date;
alter table clinic_reception.journal drop column business_date;

drop function clinic_finance.work_day(timestamptz, timestamptz);
drop function clinic_finance.doctor_settled_through(text, uuid);
drop function clinic_finance.is_doctor_fee_source(text);
drop function clinic_finance.uuid_or_null(text);
drop table clinic_finance.business_date_exceptions;
drop table clinic_finance.business_date_settings;
drop table clinic_finance.business_date_saved_defs;

notify pgrst, 'reload schema';
commit;
