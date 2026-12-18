-- Live rollback test for 20261218260000_payroll_debt_typed.sql (D3: the typed advance recovery may not include the automatic debt).
-- Run the WHOLE file as postgres, BEFORE the apply. ONE transaction, ends with ROLLBACK. Fixture (rolled back): ONE throwaway APPROVED
-- «على حساب الموظف» debt of 10 (kind 'service', on a reception invoice that has no open debt, for a person with a finance subject) with
-- its installment this month; an existing active financial manager acts through JWT claims only. Results go to _r after the claims reset.
--   01 body applied · 02 fixture (none possible → skipped, ok) · 03 clinic_finance_payroll_debt: debt_due ≥ 10, debt_open = payroll_debt_open,
--   typed_max = advance − open · 04 a payroll request typing typed_max + 1 → refused (payroll_debt_auto), nothing inserted · 05 typing
--   typed_max → not refused by this check · 06 rollback body.
do $g$ begin
  if to_regprocedure('clinic_finance.payroll_debt_open(uuid)') is not null then raise exception '20261218260000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

-- ===== migration body (verbatim between the markers; tests/payroll-debt-typed-sql.cjs checks it) =====
-- >>> body >>>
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
-- <<< body <<<

-- ===== the checks (everything below is rolled back) =====
do $t$
declare fm record; per record; inv record; did uuid := gen_random_uuid(); mon date := date_trunc('month', now() at time zone 'Africa/Cairo')::date;
  x jsonb; err text; hint text; err5 text; hint5 text; tok uuid := gen_random_uuid(); tok5 uuid := gen_random_uuid(); n4 int; tmax numeric;
begin
  insert into _r(step, ok, detail) select '01 body applied', to_regprocedure('public.clinic_finance_payroll_debt(text,date)') is not null
    and to_regprocedure('clinic_finance.business_command_before_debt_typed(text,jsonb,uuid)') is not null, null;
  select ad.id, ad.user_id into fm from public.admins ad where ad.active and ad.role = 'financial_manager' and ad.user_id is not null order by ad.created_at limit 1;
  -- a person with no payroll filed for this month (so step 05 can file one) — fixture is self-contained below
  select p.id, p.finance_subject into per from clinic_people.people p where p.finance_subject is not null
     and not exists (select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject
                       and b.payload->>'month' = mon::text and b.status in ('pending', 'approved'))
   order by p.finance_subject limit 1;
  select i.id, i.workspace_id, i.patient_id into inv from clinic_reception.invoices i
   where i.patient_id is not null and not exists (select 1 from clinic_finance.employee_debts d where d.invoice_id = i.id and d.status in ('pending', 'approved'))
   order by i.created_at desc limit 1;
  if fm.id is null or per.id is null or inv.id is null then
    insert into _r(step, ok, detail) values ('02 fixture', true, 'no financial manager / person with a finance subject / invoice — 03-05 skipped'); return; end if;
  begin
    insert into clinic_finance.employee_debts(id, kind, workspace_id, patient_id, invoice_id, person_id, person_name, relation, amount, months, first_month, reason,
                                              status, requested_by, token, reviewed_by, reviewed_at, review_note)
      values (did, 'service', inv.workspace_id, inv.patient_id, inv.id, per.id, 'تجربة تراجع', 'self', 10, 1, mon, 'اختبار تراجع', 'approved', fm.id, gen_random_uuid(), fm.id, now(), 'اختبار تراجع');
    insert into clinic_finance.employee_debt_installments(debt_id, month, amount) values (did, mon, 10);
    -- a throwaway approved advance of 50, so the advance balance is above the debt and typed_max > 0 (step 05 really runs)
    insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token, status, reviewed_by, review_note)
      values ('advance', per.finance_subject, 'DRYRUN-ADV-' || left(did::text, 8), 50, jsonb_build_object('note', 'اختبار تراجع'), fm.id, gen_random_uuid(), 'approved', fm.id, 'اختبار تراجع');
  exception when others then
    insert into _r(step, ok, detail) values ('02 fixture', false, left(sqlerrm, 300)); return;
  end;
  insert into _r(step, ok, detail) values ('02 fixture: an approved debt of 10 due this month + an approved advance of 50', true, per.finance_subject);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm.user_id::text, true);
  begin x := public.clinic_finance_payroll_debt(per.finance_subject, mon); err := null; exception when others then err := sqlerrm; end;
  tmax := (x->>'typed_max')::numeric;
  begin
    perform public.clinic_finance_business_command('request', jsonb_build_object('kind', 'payroll', 'subject', per.finance_subject, 'month', mon,
      'reference', 'DRYRUN-' || left(tok::text, 8), 'note', 'اختبار تراجع', 'amount', 1000, 'recovery', tmax + 1), tok);
    hint := null;
  exception when others then get stacked diagnostics hint = pg_exception_hint; end;
  if tmax > 0 then
    begin
      perform public.clinic_finance_business_command('request', jsonb_build_object('kind', 'payroll', 'subject', per.finance_subject, 'month', mon,
        'reference', 'DRYRUN-' || left(tok5::text, 8), 'note', 'اختبار تراجع', 'amount', 1000, 'recovery', tmax), tok5);
      err5 := null; hint5 := null;
    exception when others then get stacked diagnostics err5 = message_text, hint5 = pg_exception_hint; end;
  end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);

  insert into _r(step, ok, detail) values ('03 clinic_finance_payroll_debt as the financial manager', err is null and (x->>'debt_due')::numeric >= 10
    and (x->>'debt_open')::numeric = clinic_finance.payroll_debt_open(per.id) and tmax = greatest((x->>'advance')::numeric - (x->>'debt_open')::numeric, 0),
    coalesce(err, x::text));
  select count(*) into n4 from clinic_finance.business_requests where token = tok;
  insert into _r(step, ok, detail) values ('04 typing typed_max + 1 → refused (payroll_debt_auto), nothing inserted', hint = 'payroll_debt_auto' and n4 = 0, coalesce(hint, 'not refused'));
  insert into _r(step, ok, detail) values ('05 typing typed_max → not refused by this check (typed_max ≥ 50 from the fixture)', tmax >= 50 and hint5 is distinct from 'payroll_debt_auto',
    'typed_max ' || coalesce(tmax::text, 'null') || ' — ' || coalesce(err5, 'filed'));
end $t$;

-- ===== rollback body (verbatim between the markers; tests/payroll-debt-typed-sql.cjs checks it) =====
-- >>> rollback >>>
set local lock_timeout = '5s';
drop function public.clinic_finance_payroll_debt(text, date);
drop function public.clinic_finance_business_command(text, jsonb, uuid);
alter function clinic_finance.business_command_before_debt_typed(text, jsonb, uuid) set schema public;
alter function public.business_command_before_debt_typed(text, jsonb, uuid) rename to clinic_finance_business_command;
revoke all on function public.clinic_finance_business_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_business_command(text, jsonb, uuid) to authenticated;
drop function clinic_finance.payroll_debt_open(uuid);
-- <<< rollback <<<
insert into _r(step, ok, detail) select '06 rollback body restores the business command',
  to_regprocedure('clinic_finance.payroll_debt_open(uuid)') is null and to_regprocedure('public.clinic_finance_payroll_debt(text,date)') is null
  and to_regprocedure('clinic_finance.business_command_before_debt_typed(text,jsonb,uuid)') is null
  and to_regprocedure('public.clinic_finance_business_command(text,jsonb,uuid)') is not null, null;
select step, ok, detail from _r order by n;
rollback;
