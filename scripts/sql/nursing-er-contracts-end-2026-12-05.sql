-- Owner 2026-12-04, verbatim: «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات تحدث منزلية».
-- The 102 in-centre ER nurse contracts (reference exactly «تمريض طوارئ داخل المركز — ممرض/ة 20% — قرار المالك 2026-12-04») were APPROVED
-- on 2026-12-04 22:43–22:44Z (reviewer: super admin Dr. Dina Hosni) before the owner's decision reached her — so the reject script no longer
-- applies (it stops: it expects pending rows). This ENDS them as never applied, exactly like the «إنهاء عقد» review does when the last day falls
-- before the start (public.clinic_finance_doctor_contract_end): status → 'superseded', ended_by = the owner's admin, ended_at = now(),
-- end_reason quotes the owner; valid_from / valid_to / rates stay as the record. One audit row per contract (doctor_contract_end).
-- Checked on live 2026-12-05 before writing: NO order was executed on a nurse provider for these 17 services and no reception agreement was
-- built from these contracts, so no fee was ever posted — nothing to reverse. The script re-checks that and stops if it changed.
-- ROLLBACK BY DEFAULT: prints BEFORE / AFTER / AUDIT; the main chat changes the last line to COMMIT (owner's words) and runs it again.
begin;
set local lock_timeout = '5s';
create temp table en(id uuid primary key, doctor_key text, service_scope text) on commit drop;
insert into en select id, doctor_key, service_scope from clinic_finance.doctor_contracts
 where status = 'active' and reference = 'تمريض طوارئ داخل المركز — ممرض/ة 20% — قرار المالك 2026-12-04' for update;
select 'BEFORE' phase, c.status, count(*), count(distinct c.doctor_key) nurses, count(distinct c.service_scope) scopes, min(c.reviewed_at) approved_from, max(c.reviewed_at) approved_to
  from clinic_finance.doctor_contracts c where c.reference = 'تمريض طوارئ داخل المركز — ممرض/ة 20% — قرار المالك 2026-12-04' group by 2;
do $$ declare n int; begin
  if (select count(*) from en) <> 102 then raise exception 'المتوقع 102 عقد ساري، لقيت % — راجع قبل التشغيل', (select count(*) from en); end if;
  -- money check: any executed order on a nurse provider for these scopes, or any reception agreement built from these contracts?
  select count(*) into n from clinic_reception.orders o join clinic_reception.providers p on p.id = o.provider_id
   where o.status = 'completed' and p.doctor_key in (select doctor_key from en) and o.snapshot->>'code' in (select service_scope from en) and o.doctor_fee > 0;
  if n > 0 then raise exception 'فيه % خدمة اتنفذت بنسبة على العقود دي — لازم تتراجع الأول (كلّم الشات الرئيسي)', n; end if;
  select count(*) into n from clinic_reception.doctor_agreements g where g.finance_contract_id in (select id from en) and g.status = 'active';
  if n > 0 then raise exception 'فيه % اتفاق استقبال ساري مبني على العقود دي — راجع قبل التشغيل', n; end if;
end $$;
with up as (
  update clinic_finance.doctor_contracts c
     set status = 'superseded', ended_by = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', ended_at = now(),
         end_reason = 'إنهاء بقرار المالك 2026-12-04 (ماتطبقش ولا يوم): «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات تحدث منزلية»'
    from en where en.id = c.id and c.status = 'active'
  returning c.id, c.doctor_key, c.service_scope)
insert into clinic_finance.audit(actor, action, entity_id, detail)
select 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', 'doctor_contract_end', up.id,
       jsonb_build_object('note', 'إنهاء بقرار المالك 2026-12-04: «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات تحدث منزلية»',
                          'doctor_key', up.doctor_key, 'service_scope', up.service_scope, 'never_applied', true, 'script', 'nursing-er-contracts-end-2026-12-05')
  from up;
do $$ begin
  if (select count(*) from clinic_finance.doctor_contracts where id in (select id from en) and status = 'superseded') <> 102 then raise exception 'مش كل الـ102 اتنهوا'; end if;
end $$;
select 'AFTER' phase, c.status, count(*) from clinic_finance.doctor_contracts c where c.reference = 'تمريض طوارئ داخل المركز — ممرض/ة 20% — قرار المالك 2026-12-04' group by 2;
select 'HOME untouched' phase, c.status, count(*) from clinic_finance.doctor_contracts c where c.reference like 'تمريض منزلي%' group by 2;
select 'AUDIT' phase, count(*) from clinic_finance.audit where action = 'doctor_contract_end' and detail->>'script' = 'nursing-er-contracts-end-2026-12-05';
rollback;   -- change to COMMIT to apply (main chat, owner's words)
