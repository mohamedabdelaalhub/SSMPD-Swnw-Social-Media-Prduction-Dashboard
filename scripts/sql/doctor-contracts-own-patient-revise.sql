-- Batch «نسبة مريض الدكتور نفسه» as normal CONTRACT REVISION REQUESTS (maker-checker). Needs 20261202230000 applied.
-- Default = DRY-RUN: ends in ROLLBACK and prints what WOULD be requested. To really file the requests, the main chat changes the last
-- line to COMMIT after the owner approves the report (scripts/sql/doctor-contracts-own-patient-report.sql). Nothing becomes active
-- here: every request is 'pending' until a DIFFERENT finance account approves it in «الحسابات → الأطباء» (one by one or the batch
-- review), exactly like a revision typed on the screen.
--   * only ACTIVE PERCENT contracts whose scope covers a «كشف» (owner: «زيادة مريض الدكتور نفسه على الكشف فقط» — the fee itself also
--     applies the bump to a كشف only) and that fit the rule (psych rate 60 → own 70; any other department rate 50 → own 60), with no
--     own_patient_rate yet and no revision already pending. Everything else is listed as skipped for the owner.
--   * terms are copied unchanged (rate, basis, base_scope, deduction, valid_to); from = tomorrow (Cairo) — the revise command refuses
--     today or the past; a contract ending before tomorrow is skipped.
--   * the maker is the finance manager account set below (the RPC is called AS that admin, like the screen does).
begin;
set local lock_timeout = '5s';
create temp table opr(n serial, doctor text, scope text, dept text, rate numeric, own numeric, result text);
grant insert, select on opr to authenticated; grant usage on sequence opr_n_seq to authenticated;
do $$ declare maker_user uuid := null; -- << auth.users id of the finance manager who files the requests (the main chat fills it)
  tm date := (now() at time zone 'Africa/Cairo')::date + 1; c record; own numeric; res text; dept text; psych boolean;
begin
  if to_regprocedure('clinic_finance.contract_own_patient_from_payload()') is null then raise exception 'طبّق 20261202230000 الأول'; end if;
  if maker_user is null then raise exception 'حدد حساب مسؤول الحسابات (maker_user)'; end if;
  for c in select x.* from clinic_finance.doctor_contracts x where x.status in ('active', 'pending') and x.valid_to >= tm - 1 order by x.doctor_name, x.service_scope loop
    dept := coalesce(clinic_finance.department_scope_name(c.service_scope),
                     (select s.department from clinic_reception.services s where s.active and (s.code = c.service_scope or s.name = c.service_scope) order by s.code limit 1));
    psych := coalesce(dept, '') ~ 'نفس|psych';
    own := case when psych then 70 else 60 end;
    res := case when c.status <> 'active' then 'skip: طلب مستني مراجعة'
                when not exists (select 1 from clinic_reception.services s where s.active and clinic_reception.consult_kind(s.name) = 'K'
                    and (s.code = c.service_scope or s.name = c.service_scope or 'قسم:' || btrim(s.department) = c.service_scope)) then 'skip: النطاق مفيهوش كشف'
                when c.fee_kind = 'fixed' then 'skip: عقد ثابت'
                when dept is null then 'skip: القسم مش معروف'
                when c.rate <> case when psych then 60 else 50 end then 'skip: النسبة ' || c.rate::numeric(6,2) || '% مش زي القاعدة'
                when c.own_patient_rate is not null then 'skip: متسجلة ' || c.own_patient_rate
                when c.valid_to < tm then 'skip: العقد بيخلص قبل بكرة'
                when exists (select 1 from clinic_finance.doctor_contracts p where p.supersedes = c.id and p.status = 'pending') then 'skip: فيه تعديل مستني'
                else null end;
    if res is null then
      perform set_config('request.jwt.claims', json_build_object('sub', maker_user, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', maker_user::text, true);
      execute 'set local role authenticated';
      begin
        perform public.clinic_finance_doctor_command('contract_revise', jsonb_build_object('supersedes', c.id, 'from', tm, 'to', c.valid_to,
          'fee_kind', 'percent', 'rate', c.rate, 'own_patient_rate', own, 'basis', c.basis, 'base_scope', c.base_scope, 'deduction', c.deduction,
          'refund_policy', 'proportional_revenue', 'reference', 'قرار المالك 2026-12-02 — نسبة مريض الدكتور نفسه',
          'note', 'مريض الدكتور نفسه ' || own || '% (المركز ' || c.rate::numeric(6,2) || '%)'), gen_random_uuid());
        res := 'طلب تعديل اتسجّل — مستني الاعتماد';
      exception when others then res := 'error: ' || sqlerrm; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    end if;
    insert into opr(doctor, scope, dept, rate, own, result) values (c.doctor_name, c.service_scope, coalesce(dept, '؟'), c.rate, case when res like 'طلب%' then own end, res);
  end loop;
end $$;
select doctor, scope, dept, rate, own, result from opr order by (result like 'طلب%') desc, n;
select count(*) filter (where status = 'pending' and payload->>'own_patient_rate' is not null) as pending_own_patient_requests from clinic_finance.doctor_contracts;
rollback; -- << COMMIT only after the owner approves; then a second finance account reviews the pending requests
