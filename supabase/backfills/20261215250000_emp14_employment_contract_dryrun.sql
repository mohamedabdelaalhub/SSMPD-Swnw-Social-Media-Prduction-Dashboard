-- EMP-000014 (سمر ابو بكر بحر, reception) — the missing employment contract. READ-ONLY + DRY-RUN: everything ends in ROLLBACK.
-- Owner data (via Main 2026-12-15): base 7,500 EGP / month, no allowances, start 2026-12-09 (owner typed «٩ ديسمبر»;
--   HR's start_date 2026-09-12 is a day/month swap — corrected separately by 20261215260000_emp14_start_date_fix.sql).
-- December is a part month (9..31): hr_payroll_calculate refuses it («يلزم عقد موظف معتمد يغطي الشهر بالكامل»), so December
--   is a MANUAL payroll request: gross = contract base (7,500) + salary_deduction for the 8 days before the start (1..8 Dec)
--   at the system's own day rate base/30 (clinic_people unpaid-leave rule) = 8 × 250 = 2,000 → net 5,500. Step D2 dry-runs it.
-- The normal path is the same one the other 13 employees went through (no direct insert, no new function):
--   1) an accountant files public.clinic_finance_business_command('request', {kind:'employment', subject, reference, note,
--      employee_name, base, from, to}) -> a pending request;
--   2) a DIFFERENT person with review rights (financial manager) approves it: ('review', {id, approve:true, note});
--   3) HR links the person to the contract: public.hr_command('person', {... the whole profile ..., finance_subject}).
-- The actors below are THROWAWAY logins (an accountant, a financial manager, an HR user) created and removed with the rollback.
-- Run the whole file in one go; it prints a result table and rolls back. Nothing is kept.
begin;

create temp table emp14_result(n serial, step text, ok boolean, detail text) on commit drop;

-- ===================== 1) read-only: what is there today =====================
insert into emp14_result(step, ok, detail)
select 'R1 person EMP-000014', p.id is not null,
       coalesce(jsonb_build_object('name', p.full_name, 'status', p.status, 'start_date', p.start_date, 'end_date', p.end_date,
         'finance_subject', p.finance_subject, 'branch_id', p.branch_id, 'default_branch', public.default_branch_id(),
         'job', p.job_title, 'department', p.department, 'revision', p.revision)::text, 'NOT FOUND')
from (select 1) one left join clinic_people.people p on p.code = 'EMP-000014';

insert into emp14_result(step, ok, detail)
select 'R2 existing employment contracts (the 13)', true,
       coalesce(jsonb_agg(jsonb_build_object('subject', b.subject, 'reference', b.reference, 'status', b.status, 'name', b.payload->>'employee_name',
         'base', b.amount, 'from', b.payload->>'from', 'to', b.payload->>'to', 'person_code', p.code, 'person_start', p.start_date,
         'linked', p.finance_subject = b.subject, 'created', b.created_at::date) order by b.subject)::text, '[]')
from clinic_finance.business_requests b left join clinic_people.people p on p.finance_subject = b.subject
where b.kind = 'employment';

insert into emp14_result(step, ok, detail)
select 'R3 anything already filed for EMP-000014 (any kind)', count(*) = 0,
       coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'subject', subject, 'reference', reference, 'status', status, 'amount', amount))::text, 'none')
from clinic_finance.business_requests where subject ilike '%EMP-000014%' or payload->>'employee_name' like '%سمر%';

insert into emp14_result(step, ok, detail)
select 'R4 HR pay rules for her', true,
       coalesce(jsonb_agg(jsonb_build_object('status', r.status, 'valid_from', r.valid_from, 'valid_to', r.valid_to))::text, 'none')
from clinic_people.pay_rules r join clinic_people.people p on p.id = r.person_id where p.code = 'EMP-000014';

insert into emp14_result(step, ok, detail)
select 'R5 her attendance days by month', true,
       coalesce(jsonb_object_agg(m, c)::text, 'none')
from (select to_char(a.day, 'YYYY-MM') m, count(*) c from clinic_people.attendance a join clinic_people.people p on p.id = a.person_id
      where p.code = 'EMP-000014' group by 1) x;

-- ===================== 2) dry-run of the normal path, once per start-date option =====================
do $$
declare acc_u uuid := gen_random_uuid(); fm_u uuid := gen_random_uuid(); hr_u uuid := gen_random_uuid(); acc uuid; fm uuid; hr uuid;
  per clinic_people.people%rowtype; subj text; subj_rule text; to_d date; opt record; req uuid; ref text; br uuid; payl jsonb;
  res text; okv boolean; mon date; cover text;
begin
  select * into per from clinic_people.people where code = 'EMP-000014';
  if per.id is null then insert into emp14_result(step, ok, detail) values ('D0 person', false, 'EMP-000014 not found'); return; end if;

  -- subject: follow the pattern of the other 13 (EMP-0000NN-EMPLOYMENT-YYYY-NN). If every existing subject ends in its own
  -- employee number, use 14; otherwise report the pattern so Main can choose.
  select case when count(*) > 0 and bool_and(split_part(b.subject, '-', 5)::int = substring(p.code from 5)::int) then 'trailing = employee number'
              else 'trailing is NOT the employee number — check R2' end
    into subj_rule
  from clinic_finance.business_requests b join clinic_people.people p on p.finance_subject = b.subject
  where b.kind = 'employment' and b.subject ~ '^EMP-[0-9]{6}-EMPLOYMENT-[0-9]{4}-[0-9]+$';
  subj := 'EMP-000014-EMPLOYMENT-2026-14';
  -- contract end: the most common end date among the approved contracts
  select (payload->>'to')::date into to_d from clinic_finance.business_requests where kind = 'employment' and status = 'approved'
   group by 1 order by count(*) desc, 1 desc limit 1;
  to_d := coalesce(to_d, date '2027-12-31');
  insert into emp14_result(step, ok, detail) values ('D0 subject / end date used', true,
    format('subject %s (%s); to = %s (most common end date of the approved contracts)', subj, coalesce(subj_rule, 'no linked subjects to compare'), to_d));

  -- throwaway actors
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (acc_u, 'authenticated', 'authenticated', 'emp14-acc-' || left(acc_u::text, 8) || '@invalid.test', now(), now()),
    (fm_u,  'authenticated', 'authenticated', 'emp14-fm-'  || left(fm_u::text, 8)  || '@invalid.test', now(), now()),
    (hr_u,  'authenticated', 'authenticated', 'emp14-hr-'  || left(hr_u::text, 8)  || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (acc_u, 'emp14-acc-' || left(acc_u::text, 8) || '@invalid.test', 'تجربة محاسب (rollback)', 'accountant', true) returning id into acc;
  insert into public.admins(user_id, email, name, role, active) values (fm_u, 'emp14-fm-' || left(fm_u::text, 8) || '@invalid.test', 'تجربة مدير مالي (rollback)', 'financial_manager', true) returning id into fm;
  insert into public.admins(user_id, email, name, role, active, has_hr_access) values (hr_u, 'emp14-hr-' || left(hr_u::text, 8) || '@invalid.test', 'تجربة موارد بشرية (rollback)', 'accountant', true, true) returning id into hr;
  insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values
    (acc, 'accounting', true, true, true, false), (fm, 'accounting', true, true, true, false)
    on conflict (admin_id, module_key) do update set can_view = true, can_create = true, can_update = true;

  for opt in select * from (values ('A', date '2026-12-09')) v(k, d) loop
    begin
      res := '';
      ref := 'EMP-C-000014-' || to_char(opt.d, 'YYYYMMDD') || '-DRY';
      payl := jsonb_build_object('kind', 'employment', 'subject', subj, 'reference', ref,
        'note', 'عقد موظفة الاستقبال سمر ابو بكر بحر — بيانات من المالك', 'employee_name', per.full_name,
        'base', 7500, 'from', opt.d, 'to', to_d);
      -- 1) accountant files the request
      perform set_config('request.jwt.claim.sub', acc_u::text, true); execute 'set local role authenticated';
      req := public.clinic_finance_business_command('request', payl, gen_random_uuid());
      execute 'reset role';
      select branch_id into br from clinic_finance.business_requests where id = req;
      res := res || format('created %s status=%s branch=%s (person branch %s); ', ref,
        (select status from clinic_finance.business_requests where id = req), br, per.branch_id);
      -- the same accountant cannot approve his own request
      begin
        perform set_config('request.jwt.claim.sub', acc_u::text, true); execute 'set local role authenticated';
        perform public.clinic_finance_business_command('review', jsonb_build_object('id', req, 'approve', true, 'note', 'تجربة اعتماد ذاتي'), gen_random_uuid());
        execute 'reset role'; res := res || 'SELF-APPROVE WAS ALLOWED (bad); ';
      exception when others then res := res || 'self-approve refused ✓; ';
      end;
      execute 'reset role';
      -- 2) the financial manager approves
      perform set_config('request.jwt.claim.sub', fm_u::text, true); execute 'set local role authenticated';
      perform public.clinic_finance_business_command('review', jsonb_build_object('id', req, 'approve', true, 'note', 'اعتماد عقد بعد مراجعة البيانات'), gen_random_uuid());
      execute 'reset role';
      res := res || format('approved=%s; journal lines for the contract=%s; ',
        ((select status from clinic_finance.business_requests where id = req) = 'approved')::text,
        (select count(*) from clinic_finance.entries e where e.source_id = req));
      -- 3) HR links the person (whole profile re-sent, only finance_subject changes)
      begin
        perform set_config('request.jwt.claim.sub', hr_u::text, true); execute 'set local role authenticated';
        perform public.hr_command('person', to_jsonb(per) || jsonb_build_object('finance_subject', subj));
        execute 'reset role';
      exception when others then execute 'reset role'; res := res || 'HR link error: ' || sqlerrm || '; ';
      end;
      res := res || format('HR link=%s, start_date kept=%s; ',
        coalesce((select finance_subject from clinic_people.people where id = per.id) = subj, false)::text,
        (select start_date from clinic_people.people where id = per.id));
      -- what payroll months the contract allows
      cover := '';
      for mon in select generate_series(date '2026-09-01', date '2026-12-01', interval '1 month')::date loop
        cover := cover || format('%s: manual payroll %s / HR-calculated %s, ', to_char(mon, 'YYYY-MM'),
          case when mon >= date_trunc('month', opt.d)::date and mon <= date_trunc('month', now())::date then 'allowed' else 'refused' end,
          case when mon >= opt.d then 'covered' when (mon + interval '1 month')::date <= opt.d then 'before the contract' else 'NOT covered (contract starts mid-month)' end);
      end loop;
      res := res || 'months → ' || cover;
      -- she now appears in the advance picker source (approved contract + employee_balances)
      res := res || format('in employment_contracts list=%s',
        (exists (select 1 from clinic_finance.business_requests where kind = 'employment' and status = 'approved' and subject = subj))::text);
      -- December (part month): manual payroll with the 8 missing days as salary_deduction, approved by the FM
      begin
        perform set_config('request.jwt.claim.sub', acc_u::text, true); execute 'set local role authenticated';
        req := public.clinic_finance_business_command('request', jsonb_build_object('kind', 'payroll', 'subject', subj,
          'reference', 'PAY-000014-202612-DRY', 'note', 'مرتب ديسمبر من 9 ديسمبر (8 أيام قبل البداية)',
          'contract_id', (select id from clinic_finance.business_requests where kind = 'employment' and status = 'approved' and subject = subj),
          'month', '2026-12-01', 'allowance', 0, 'tax', 0, 'insurance', 0, 'recovery', 0, 'salary_deduction', 2000), gen_random_uuid());
        execute 'reset role';
        perform set_config('request.jwt.claim.sub', fm_u::text, true); execute 'set local role authenticated';
        perform public.clinic_finance_business_command('review', jsonb_build_object('id', req, 'approve', true, 'note', 'اعتماد مرتب ديسمبر الجزئي'), gen_random_uuid());
        execute 'reset role';
        res := res || format('; D2 Dec payroll: gross=%s status=%s net due=%s',
          (select amount from clinic_finance.business_requests where id = req), (select status from clinic_finance.business_requests where id = req),
          clinic_finance.employee_due(subj));
      exception when others then execute 'reset role'; res := res || '; D2 Dec payroll error: ' || sqlerrm;
      end;
      raise exception 'undo-option:%', res;
    exception when others then
      execute 'reset role';
      okv := sqlerrm like 'undo-option:%' and sqlerrm like '%approved=true%' and sqlerrm like '%HR link=true%' and sqlerrm like '%self-approve refused%' and sqlerrm like '%net due=5500%';
      insert into emp14_result(step, ok, detail) values ('D' || opt.k || ' start ' || opt.d, okv, replace(sqlerrm, 'undo-option:', ''));
    end;
  end loop;
end $$;

select n, step, case when ok then 'PASS' else 'CHECK' end result, detail from emp14_result order by n;
rollback;
