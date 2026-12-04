-- READ ONLY. Owner rule (2026-12-02): psychiatry/psychology: centre patient 60%, the doctor's own patient 70%; every other specialty:
-- centre patient 50%, own patient 60% — always after the platform share — and the own-patient bump is on the «كشف» ONLY (owner
-- 2026-12-02: «زيادة مريض الدكتور نفسه على الكشف فقط»). So a contract gets a suggested rate only when its scope covers a كشف
-- (a كشف service, or a department that has one). Lists every active / pending doctor contract with its
-- department, current terms and the suggested «مريض الدكتور نفسه» rate, and flags what does not fit the rule (owner decides those).
-- Works before or after 20261202230000 (own_patient_rate read through to_jsonb). Run as postgres; nothing is written.
with c as (
  select c.*, to_jsonb(c)->>'own_patient_rate' cur_own,
         exists (select 1 from clinic_reception.services s where s.active and clinic_reception.consult_kind(s.name) = 'K'
                    and (s.code = c.service_scope or s.name = c.service_scope or 'قسم:' || btrim(s.department) = c.service_scope)) has_kashf,
         coalesce(clinic_finance.department_scope_name(c.service_scope),
                  (select s.department from clinic_reception.services s
                    where s.active and (s.code = c.service_scope or s.name = c.service_scope) order by s.code limit 1)) dept
    from clinic_finance.doctor_contracts c
   where c.status in ('active', 'pending') and c.valid_to >= (now() at time zone 'Africa/Cairo')::date
), r as (
  select c.*, (coalesce(dept, '') ~ 'نفس|psych') psych from c
)
select doctor_name                                        as "الدكتور",
       doctor_key                                         as "الكود",
       service_scope                                      as "النطاق",
       coalesce(dept, '؟')                                as "القسم",
       case when psych then 'نفسي' else 'تخصص تاني' end  as "النوع",
       status                                             as "الحالة",
       valid_from || ' → ' || valid_to                    as "الفترة",
       case when fee_kind = 'fixed' then 'ثابت ' || fixed_amount else rate::numeric(6,2)::text || '%' end as "النسبة الحالية",
       coalesce(cur_own, '—')                             as "مريضه الحالية",
       case when has_kashf then 'فيه كشف' else 'مفيهوش كشف' end as "الكشف",
       case when fee_kind = 'fixed' or not has_kashf then '—' when psych then '70%' else '60%' end as "مريضه المقترحة",
       case when not has_kashf then 'مفيهوش كشف — النسبة العادية بس (مفيش تعديل)'
            when fee_kind = 'fixed' then 'عقد ثابت — مفيش نسبة مريضه (المالك يقرر)'
            when dept is null then 'القسم مش معروف — راجع النطاق'
            when psych and rate <> 60 then 'النسبة مش 60% زي القاعدة — المالك يقرر'
            when not psych and rate <> 50 then 'النسبة مش 50% زي القاعدة — المالك يقرر'
            when status = 'pending' then 'طلب لسه مستني مراجعة'
            when cur_own is not null then 'متسجلة قبل كده'
            else 'جاهز لطلب التعديل' end                  as "ملاحظة"
  from r
 order by has_kashf desc, (fee_kind = 'fixed' or dept is null or (psych and rate <> 60) or (not psych and rate <> 50)) desc, psych desc, doctor_name, service_scope;
