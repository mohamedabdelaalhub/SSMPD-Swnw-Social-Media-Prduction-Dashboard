-- D3 of the 2026-12-18 finance audit (docs/audits/2026-12-18-finance-audit.md #7, C-doctors-suppliers-payroll.md D3): a payroll request
-- adds the employee's due debt installments («على حساب الموظف — يتخصم من المرتب», 20261126210000) to the advance recovery the clerk TYPES,
-- silently. The debt is also part of the advance balance (it is materialised as an approved 'advance'), so a clerk who types the whole
-- advance balance gets the debt deducted twice — or the payroll refused at review («استرداد السلفة يتجاوز رصيد الموظف»).
--   * clinic_finance.payroll_debt_open(person) = the debt installments not recovered yet (unclaimed, or claimed by a payroll still pending).
--   * public.clinic_finance_business_command, payroll 'request' (not a replay): the typed recovery may cover only the OTHER advances —
--     typed ≤ employee_advance(subject) − payroll_debt_open; otherwise refused (hint 'payroll_debt_auto'). The automatic part is unchanged.
--     Every caller is covered (finance «مرتب», HR «احسب المرتب» → hr_payroll_command, workforce prices): they all go through this function.
--   * public.clinic_finance_payroll_debt(subject, month) — read only, same 'create' access as the request: what the payroll will deduct
--     automatically this month (debt_due), the open debt (debt_open), the advance balance (advance) and the most the clerk may type
--     (typed_max), so the forms can show «يتخصم أوتوماتيك: X مديونية» next to «قسط سلفة».
-- Wrapper by rename (body untouched): public.clinic_finance_business_command → clinic_finance.business_command_before_debt_typed. Nothing removed.
-- Rollback: supabase/rollbacks/20261218260000_payroll_debt_typed.rollback.sql — live dry-run: tests/payroll-debt-typed-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.payroll_debt_open(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.business_command_before_employee_debt(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.employee_debt_materialize(uuid)') is null or to_regprocedure('clinic_finance.employee_advance(text)') is null
     or to_regprocedure('public.clinic_finance_business_command(text,jsonb,uuid)') is null or to_regclass('clinic_finance.employee_debt_installments') is null then
    raise exception 'طبّق مديونية الموظف (20261126210000) الأول'; end if;
end $$;

create function clinic_finance.payroll_debt_open(p_person uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(i.amount), 0) from clinic_finance.employee_debt_installments i join clinic_finance.employee_debts d on d.id = i.debt_id
   where d.person_id = p_person and d.status = 'approved'
     and (i.payroll_id is null or exists (select 1 from clinic_finance.business_requests b where b.id = i.payroll_id and b.status = 'pending'))
$$;
revoke all on function clinic_finance.payroll_debt_open(uuid) from public, anon, authenticated;

alter function public.clinic_finance_business_command(text, jsonb, uuid) rename to business_command_before_debt_typed;
alter function public.business_command_before_debt_typed(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.business_command_before_debt_typed(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_finance_business_command(p_action text, p_payload jsonb, p_token uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pid uuid; typed numeric; open_debt numeric;
begin
  if p_action = 'request' and p_payload->>'kind' = 'payroll'
     and not exists (select 1 from clinic_finance.business_requests where token = p_token and created_by = public.my_admin_id()) then
    begin typed := coalesce(nullif(p_payload->>'recovery', '')::numeric, 0); exception when others then typed := 0; end;   -- the base validates it
    if typed > 0 then
      perform clinic_finance.require_access('create');
      select id into pid from clinic_people.people where finance_subject = p_payload->>'subject';
      if pid is not null then
        perform clinic_finance.employee_debt_materialize(pid);
        open_debt := clinic_finance.payroll_debt_open(pid);
        if open_debt > 0 and typed > clinic_finance.employee_advance(p_payload->>'subject') - open_debt then
          raise exception 'قسط السلفة اللي اتكتب داخل فيه مديونية «على حساب الموظف» — دي بتتخصم أوتوماتيك. اكتب قسط السلف التانية بس'
            using hint = 'payroll_debt_auto'; end if;
      end if;
    end if;
  end if;
  return clinic_finance.business_command_before_debt_typed(p_action, p_payload, p_token);
end $$;
revoke all on function public.clinic_finance_business_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_business_command(text, jsonb, uuid) to authenticated;

create function public.clinic_finance_payroll_debt(p_subject text, p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare pid uuid; adv numeric; open_debt numeric := 0; due numeric := 0; mon date := coalesce(date_trunc('month', p_month)::date, date_trunc('month', now() at time zone 'Africa/Cairo')::date);
begin
  perform clinic_finance.require_access('create');
  adv := clinic_finance.employee_advance(p_subject);
  select id into pid from clinic_people.people where finance_subject = p_subject;
  if pid is not null then
    -- approved debts not materialised yet join the advance balance at the payroll request (employee_debt_materialize)
    adv := adv + coalesce((select sum(d.amount) from clinic_finance.employee_debts d where d.person_id = pid and d.status = 'approved' and d.advance_id is null), 0);
    open_debt := clinic_finance.payroll_debt_open(pid);
    due := coalesce((select sum(i.amount) from clinic_finance.employee_debt_installments i join clinic_finance.employee_debts d on d.id = i.debt_id
                      where d.person_id = pid and d.status = 'approved' and i.payroll_id is null and i.month <= mon), 0);
  end if;
  return jsonb_build_object('subject', p_subject, 'month', mon, 'debt_due', due, 'debt_open', open_debt, 'advance', adv,
                            'typed_max', greatest(adv - open_debt, 0));
end $$;
revoke all on function public.clinic_finance_payroll_debt(text, date) from public, anon;
grant execute on function public.clinic_finance_payroll_debt(text, date) to authenticated;
commit;
