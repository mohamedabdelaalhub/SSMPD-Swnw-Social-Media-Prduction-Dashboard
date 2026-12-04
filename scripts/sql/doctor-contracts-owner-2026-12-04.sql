-- Owner contract decisions of 2026-12-04, filed as NORMAL contract requests (maker-checker). Nothing becomes active here: every
-- request stays 'pending' until a DIFFERENT finance account approves it in «الحسابات ← الأطباء» (one by one or the batch review).
-- Default = DRY-RUN: ends in ROLLBACK and prints what WOULD be requested. The main chat changes the last line to COMMIT.
--   A) Dentistry: «كل اطباء الاسنان من خدمات الاسنان ٣٠٪ و٥٠٪ من الكشف» — each doctor with an active «قسم:الاسنان» contract gets an
--      EXACT contract on the dental كشف (0001394 كشف استشاري تقويم أسنان) at 50%, same dates / basis / base / deduction as the
--      department contract («من أول العقد»). An exact contract wins over the department one, so the other dental services stay 30%.
--      No own-patient bump (owner: «دك الاسنان بياخد نفس النسبة»).
--   B) Physiotherapy: «العلاج الطبيعي ٤٠٪ من الخدمات والجلسات و٥٠٪ من الكشف» — same, on 0001169 جلسة كشف وتقييم علاج طبيعي at 50%;
--      no own-patient bump («العلاج الطبيعي بياخد نسبته العاديه»).
--   C) د. لينا الحسيني «نسبتها من ١٥ نوفمبر ٦٠٪» on all her services (owner chose «كل خدماتها 60%»): every active percent contract of
--      EMP-000010 (أ/ لينا) and EMP-000057 (د. لينا) that is not 60% is revised to 60%, other terms and any own_patient_rate kept.
--      A revision can only start tomorrow; checked on live 2026-12-04: no service of hers was executed since 2026-11-15, so nothing
--      earlier changes money. Merging her two staff records is NOT done here (separate decision for the main chat).
--   D) «شيل اختبار طبيب تجربة»: the active contract(s) of EMP-000059 «اختبار – طبيب تجربة» get an end request, last day today
--      (no past end date is allowed). Checked on live 2026-12-04: no executed order of that doctor. The 4 «طبيب تجربة» reception
--      providers (no doctor key) are NOT touched.
-- Live check 2026-12-04: no executed dental 0001394 / physio 0001169 order by these doctors, so «من أول العقد» needs no fee correction.
begin;
set local lock_timeout = '5s';
create temp table occ(n serial, part text, doctor text, scope text, terms text, result text);
grant insert, select on occ to authenticated; grant usage on sequence occ_n_seq to authenticated;
do $$ declare maker_user uuid := null; -- << auth.users id of the finance manager who files the requests (the main chat fills it)
  today date := (now() at time zone 'Africa/Cairo')::date; tm date := (now() at time zone 'Africa/Cairo')::date + 1;
  c record; x record; res text; act text; p jsonb; fn text;
begin
  if maker_user is null then raise exception 'حدد حساب مسؤول الحسابات (maker_user)'; end if;
  for x in
    -- A + B: new exact كشف contracts
    select 'A/B' part, 'contract' act, d.doctor_name, d.doctor_key, k.code scope,
           jsonb_build_object('doctor_key', d.doctor_key, 'doctor_name', d.doctor_name, 'scope', k.code, 'from', d.valid_from, 'to', d.valid_to,
             'fee_kind', 'percent', 'rate', 50, 'basis', d.basis, 'base_scope', d.base_scope, 'deduction', d.deduction,
             'refund_policy', 'proportional_revenue', 'reference', 'قرار المالك 2026-12-04 — الكشف 50%',
             'note', 'كشف ' || k.dept || ' 50% (باقي خدمات القسم بنسبة العقد ' || d.rate::numeric(6,2) || '%)') payload,
           case when exists (select 1 from clinic_finance.doctor_contracts e where e.doctor_key = d.doctor_key and e.service_scope = k.code
                              and e.status in ('active', 'pending') and e.valid_to >= today) then 'skip: فيه عقد كشف موجود' end pre
      from clinic_finance.doctor_contracts d
      join (values ('قسم:الاسنان', '0001394', 'الأسنان'), ('قسم:العلاج الطبيعي', '0001169', 'العلاج الطبيعي')) k(scope, code, dept) on k.scope = d.service_scope
     where d.status = 'active' and d.fee_kind = 'percent' and d.valid_to >= today
    union all
    -- C: د. لينا → 60%
    select 'C', 'contract_revise', l.doctor_name, l.doctor_key, l.service_scope,
           jsonb_build_object('supersedes', l.id, 'from', tm, 'to', l.valid_to, 'fee_kind', 'percent', 'rate', 60, 'basis', l.basis,
             'base_scope', l.base_scope, 'deduction', l.deduction, 'refund_policy', 'proportional_revenue',
             'reference', 'قرار المالك 2026-12-04 — د. لينا 60%', 'note', 'كل خدماتها 60% (كانت ' || l.rate::numeric(6,2) || '%)')
             || case when to_jsonb(l)->>'own_patient_rate' is not null then jsonb_build_object('own_patient_rate', to_jsonb(l)->>'own_patient_rate') else '{}'::jsonb end,
           case when l.valid_to < tm then 'skip: العقد بيخلص قبل بكرة'
                when exists (select 1 from clinic_finance.doctor_contracts q where q.supersedes = l.id and q.status = 'pending') then 'skip: فيه تعديل مستني' end
      from clinic_finance.doctor_contracts l
     where l.doctor_key in ('EMP-000010', 'EMP-000057') and l.status = 'active' and l.fee_kind = 'percent' and l.rate <> 60 and l.valid_to >= today
    union all
    -- D: end the test doctor's contract(s)
    select 'D', 'end', t.doctor_name, t.doctor_key, t.service_scope,
           jsonb_build_object('id', t.id, 'last_day', today, 'reason', 'قرار المالك 2026-12-04: «شيل اختبار طبيب تجربة» — حساب تجربة'),
           case when t.end_request_last_day is not null then 'skip: فيه طلب إنهاء مستني' end
      from clinic_finance.doctor_contracts t
     where t.doctor_key = 'EMP-000059' and t.status = 'active' and t.valid_to >= today
    order by 1, 3, 5
  loop
    res := x.pre;
    if res is null then
      perform set_config('request.jwt.claims', json_build_object('sub', maker_user, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', maker_user::text, true);
      execute 'set local role authenticated';
      begin
        if x.act = 'end' then perform public.clinic_finance_doctor_contract_end('request', x.payload, gen_random_uuid());
        else perform public.clinic_finance_doctor_command(x.act, x.payload, gen_random_uuid()); end if;
        res := 'طلب اتسجّل — مستني الاعتماد';
      exception when others then res := 'error: ' || sqlerrm; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    end if;
    insert into occ(part, doctor, scope, terms, result) values (x.part, x.doctor_name, x.scope,
      case when x.act = 'end' then 'إنهاء — آخر يوم ' || (x.payload->>'last_day')
           else (x.payload->>'rate') || '% من ' || (x.payload->>'from') || ' لـ ' || (x.payload->>'to') end, res);
  end loop;
end $$;
select part, doctor, scope, terms, result from occ order by n;
rollback; -- << COMMIT only after the owner approves; then a second finance account reviews the pending requests
