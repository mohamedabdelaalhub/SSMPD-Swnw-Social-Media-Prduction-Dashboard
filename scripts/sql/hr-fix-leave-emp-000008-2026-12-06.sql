-- Leave of EMP-000008 (محمود عبدالباري), request 36ef9b92-e663-4580-854c-dcdf05d9d968 — owner 2026-12-06 via main chat 7:
-- «صلّح إجازة محمود عبدالباري 20 يوم». Recorded as annual 2026-11-15 → 2026-12-15 with units = 1 (the only approved leave on live
-- whose units ≠ its calendar days — the form's default 1 left as is). He came back on 2026-12-05, so the leave he took is
-- 2026-11-15 → 2026-12-04 = 20 days.
-- Chosen: ONE direct correction (cleaner than units = 31 then a cut): to_date = 2026-12-04, units = 20, and the return recorded on
-- the leave the way «رجع بدري» records it (original_to_date 2026-12-15 / original_units 1, return_date 2026-12-05,
-- return_status 'approved', reviewed by the owner) so the screens show «كانت لحد 15 ديسمبر». One clinic_people.audit row
-- 'leave_correction' (owner as actor) with before / after and the reason. No other leave is touched.
-- Effects printed before / after: the 2026 balance (30 a year, leave_allowance + approved credits − approved annual/casual
-- units) and the unpaid-leave deduction of Nov / Dec 2026 (same formula as hr_payroll_calculate: units / span × leave days in
-- the month, closures excluded, × day_wage). If a month's salary was already sent to finance it is flagged — the extra deduction
-- would then need its own reviewed adjustment (not done here).
-- ENDS IN ROLLBACK. To apply: main chat changes the last line to COMMIT.
begin;
create temp view _lv as
  select q.id, q.from_date, q.to_date, q.units, q.status, q.leave_type, q.return_status, q.return_date, q.original_to_date, q.original_units
    from clinic_people.requests q where q.id = '36ef9b92-e663-4580-854c-dcdf05d9d968';
create temp view _fx as
  select p.code, p.finance_subject,
         clinic_people.leave_allowance(2026) + coalesce((select sum(case when q.kind = 'leave_credit' then q.units when q.kind = 'leave' and q.leave_type in ('annual','casual') then -q.units else 0 end)
           from clinic_people.requests q where q.person_id = p.id and q.status = 'approved' and extract(year from q.from_date) = 2026), 0) as balance_2026,
         (select round(sum(clinic_people.leave_unpaid_days(q.from_date, q.to_date, q.units, date '2026-11-01')), 2) from clinic_people.requests q
           where q.person_id = p.id and q.kind = 'leave' and q.status = 'approved' and q.leave_type <> 'excused') as unpaid_days_nov,
         (select round(sum(clinic_people.leave_unpaid_days(q.from_date, q.to_date, q.units, date '2026-12-01')), 2) from clinic_people.requests q
           where q.person_id = p.id and q.kind = 'leave' and q.status = 'approved' and q.leave_type <> 'excused') as unpaid_days_dec,
         clinic_people.day_wage(p.id, date '2026-11-01') as day_wage_nov, clinic_people.day_wage(p.id, date '2026-12-01') as day_wage_dec,
         exists (select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject and b.status in ('pending','approved')
                  and (b.payload->>'month')::date = date '2026-11-01') as nov_salary_sent,
         exists (select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject and b.status in ('pending','approved')
                  and (b.payload->>'month')::date = date '2026-12-01') as dec_salary_sent
    from clinic_people.people p where p.code = 'EMP-000008';
select 'before' as step, * from _lv;
select 'before' as step, f.*, round(f.unpaid_days_nov * f.day_wage_nov, 2) as unpaid_deduction_nov, round(f.unpaid_days_dec * f.day_wage_dec, 2) as unpaid_deduction_dec from _fx f;

do $$
declare r clinic_people.requests%rowtype; a clinic_people.requests%rowtype; owner_admin uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
begin
  select * into r from clinic_people.requests where id = '36ef9b92-e663-4580-854c-dcdf05d9d968' for update;
  if not found then raise exception 'الإجازة مش موجودة'; end if;
  if (select code from clinic_people.people where id = r.person_id) <> 'EMP-000008' then raise exception 'الإجازة مش بتاعة EMP-000008'; end if;
  if r.to_date = date '2026-12-04' and r.units = 20 then raise notice 'already corrected — nothing written'; return; end if;
  if r.kind <> 'leave' or r.status <> 'approved' or r.from_date <> date '2026-11-15' or r.to_date <> date '2026-12-15' or r.units <> 1
     or r.return_status is not null then
    raise exception 'الإجازة اتغيرت عن المتوقع (% → %، % يوم، رجوع %) — راجع قبل التصحيح', r.from_date, r.to_date, r.units, r.return_status; end if;
  if not exists (select 1 from public.admins where id = owner_admin) then raise exception 'حساب المالك مش موجود'; end if;
  update clinic_people.requests set to_date = date '2026-12-04', units = 20,
         original_to_date = r.to_date, original_units = r.units,
         return_date = date '2026-12-05', return_units_back = 0, return_reason = 'تصحيح من المالك: رجع يوم 5 ديسمبر، والإجازة 20 يوم',
         return_status = 'approved', return_by = owner_admin, return_at = now(), return_reviewed_by = owner_admin,
         return_review_note = 'قرار المالك 2026-12-06: «صلّح إجازة محمود عبدالباري 20 يوم»'
   where id = r.id returning * into a;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (owner_admin, 'leave_correction', r.id, to_jsonb(r), to_jsonb(a) || jsonb_build_object('reason',
    'قرار المالك 2026-12-06: «صلّح إجازة محمود عبدالباري 20 يوم» — الإجازة كانت متسجلة يوم واحد لـ31 يوم، ورجع يوم 5 ديسمبر'));
end $$;

select 'after' as step, * from _lv;
select 'after' as step, f.*, round(f.unpaid_days_nov * f.day_wage_nov, 2) as unpaid_deduction_nov, round(f.unpaid_days_dec * f.day_wage_dec, 2) as unpaid_deduction_dec from _fx f;
select 'check' as step, k, ok from (
  select 'corrected' k, (select to_date = date '2026-12-04' and units = 20 and original_to_date = date '2026-12-15' and original_units = 1 and return_status = 'approved'
                          from clinic_people.requests where id = '36ef9b92-e663-4580-854c-dcdf05d9d968') ok
  union all select 'audited', exists (select 1 from clinic_people.audit where action = 'leave_correction' and record_id = '36ef9b92-e663-4580-854c-dcdf05d9d968'
                                        and (before_data->>'units')::numeric = 1 and (after_data->>'units')::numeric = 20)
  union all select 'one_leave_only', (select count(*) = 1 from clinic_people.audit where action = 'leave_correction' and created_at >= now() - interval '1 minute')) x;
rollback;
