-- Nurses 20% on the in-clinic ER nursing services (owner 2026-12-04: «موافق: ٢٠٪ للطوارئ … بس اتأكد ان ده المتبع مع التمريض»).
-- «المتبع مع التمريض» (live 2026-12-04): the 19 in-clinic «بواسطة التمريض» ER / chemo nurse contracts + NUR-F61284 are all 20%,
-- basis performed, base_scope service, deduction none, refund proportional_revenue, fee_kind percent, to 2027-12-31, filed by the super
-- admin and approved by the general manager (maker-checker). The script COPIES those terms from the live 0000180 contract (and refuses
-- if they ever differ) — nothing new is invented except the reference «طوارئ بواسطة التمريض — 20% — قرار المالك 2026-12-04».
-- Services filed (49; none has a nurse or doctor contract today; done in the last 60 days only by the «التمريض» unit: 0000172 ×5,
-- 0000175 ×1). Owner 2026-12-04 «٢٠٪» on «الحقن، الكانيولا، المحاليل، النيبولايزر، القياسات، الجبس» and the like:
--   measurements / injections / cannula / IV / nebulizer / oxygen / monitor: 0000167–0000175, 0000177, 0000186, 0000199, 0000200, 0000207,
--   0000210, 0000211, 0000226; casts / splints / bandages / tapes / removing casts or stitches: 0000208, 0000212, 0000213, 0000216–0000225,
--   0000227, 0000228, 0000231, 0000232, 0000234–0000237, 0000239, 0000240, 0000243–0000251.
-- NOT filed (another provider / fee or a doctor procedure today — listed for the owner): «بواسطة الطبيب» 0000176 / 178 / 179 / 191 / 193 /
--   195 / 201 / 204 / 242; chemo 0000699–0000703 (2 doctors hold «قسم:الكيماوي» 40%); doctor procedures 0000189 CVP, 0000206 / 0000209
--   foreign body, 0000214 / 0000238 / 0000252 suturing, 0000215 abscess, 0000229 wire, 0000233 nasal fracture, 0000241 intubation,
--   0000253 CPR.
-- NOTE: a nurse fee applies only when the NURSE herself is the provider; services run through the unit provider «التمريض» stay fee-less.
-- Filed as NORMAL contract requests (pending → a different finance account approves). Re-run safe («skip»).
-- If the automatic nurse contracts (20261205250000) are applied, the 49 scopes are also added (on conflict nothing: #1121 already seeds them) to the nurses' template for new nurses.
-- Default = DRY-RUN: ends in ROLLBACK. The main chat sets maker_user and changes the last line to COMMIT.
begin;
set local lock_timeout = '5s';
create temp table er_nurse(code text primary key, name text);
create temp table er_count(phase text, code text, n int);
create temp table er_out(n serial, code text, name text, scope text, sname text, result text);
do $$ declare maker_user uuid := null; -- << auth.users id of the finance account that files the requests (the main chat fills it);
  today date := (now() at time zone 'Africa/Cairo')::date; x record; res text; tpl record;
begin
  if maker_user is null then raise exception 'حدد حساب مسؤول الحسابات (maker_user)'; end if;
  -- nurses: linked login role nursing / head_nursing (primary or extra), active / on_leave, classified (HR chat + owner 2026-12-04)
  insert into er_nurse(code, name)
  select p.code, p.full_name from clinic_people.people p join public.admins a on a.id = p.admin_id
   where a.active and p.status in ('active', 'on_leave') and p.kind <> 'unclassified' and p.code like 'EMP-%'
     and (a.role in ('nursing', 'head_nursing') or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role in ('nursing', 'head_nursing')));
  -- terms = the existing in-clinic «بواسطة التمريض» nurse contracts (0000180 غيار كبير بواسطة تمريض, EMP-000001 first): «المتبع مع التمريض»
  select c.rate, c.basis, c.base_scope, c.deduction, c.refund_policy, c.fee_kind, c.valid_to into tpl
    from clinic_finance.doctor_contracts c where c.service_scope = '0000180' and c.status = 'active' order by (c.doctor_key = 'EMP-000001') desc, c.created_at limit 1;
  if tpl.rate is null or tpl.rate <> 20 or tpl.basis <> 'performed' or tpl.base_scope <> 'service' or tpl.deduction <> 'none' then
    raise exception 'شروط عقود التمريض الحالية مش زي المتوقع (20%% performed service none) — راجع قبل التسجيل';
  end if;
  insert into er_count(phase, code, n) select 'before', n.code, (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status in ('active', 'pending') and c.service_scope in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251')) from er_nurse n;
  for x in
    select n.code, n.name, s.code scope, s.name sname,
           case when exists (select 1 from clinic_finance.doctor_contracts e where e.doctor_key = n.code and e.service_scope = s.code and e.status in ('active', 'pending') and e.valid_to >= today)
                then 'skip: موجود قبل كده (فعّال أو مستني)' end pre
      from er_nurse n cross join (select distinct on (sv.code) sv.code, sv.name from clinic_reception.services sv
                                   where sv.code in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251') order by sv.code) s
     order by n.code, s.code
  loop
    res := x.pre;
    if res is null then
      perform set_config('request.jwt.claims', json_build_object('sub', maker_user, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', maker_user::text, true);
      execute 'set local role authenticated';
      begin
        perform public.clinic_finance_doctor_command('contract', jsonb_build_object('doctor_key', x.code, 'doctor_name', x.name, 'scope', x.scope,
          'from', today, 'to', tpl.valid_to, 'fee_kind', tpl.fee_kind, 'rate', tpl.rate, 'basis', tpl.basis, 'base_scope', tpl.base_scope,
          'deduction', tpl.deduction, 'refund_policy', tpl.refund_policy, 'reference', 'طوارئ بواسطة التمريض — 20% — قرار المالك 2026-12-04',
          'note', 'قرار المالك 2026-12-04: «موافق: ٢٠٪ للطوارئ … اتأكد ان ده المتبع مع التمريض» — نفس شروط عقود «بواسطة التمريض»'), gen_random_uuid());
        res := 'طلب اتسجّل — مستني الاعتماد';
      exception when others then res := 'error: ' || sqlerrm; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    end if;
    insert into er_out(code, name, scope, sname, result) values (x.code, x.name, x.scope, x.sname, res);
  end loop;
  insert into er_count(phase, code, n) select 'after', n.code, (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status in ('active', 'pending') and c.service_scope in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251')) from er_nurse n;
  -- new nurses get them too, once the automatic nurse contracts (20261205250000) are applied
  if to_regclass('clinic_finance.nurse_contract_template') is not null then
    insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, fee_kind, valid_to, reference, updated_by)
    select s, tpl.rate, tpl.basis, tpl.base_scope, tpl.deduction, tpl.refund_policy, tpl.fee_kind, tpl.valid_to, 'طوارئ بواسطة التمريض — 20% — قرار المالك 2026-12-04', (select id from public.admins where user_id = maker_user)
      from unnest(array['0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251']) s on conflict (scope) do nothing;
  end if;
end $$;
select phase, code, n from er_count order by code, phase desc;
select code, name, scope, sname, result from er_out order by n;
rollback; -- << COMMIT only after the owner approves; then a second finance account approves the pending requests
