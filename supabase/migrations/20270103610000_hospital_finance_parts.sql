-- The finance of a hospital in two parts, «الحسابات العامة» and «حسابات المرضى» (owner 2027-01-01; the financial manager agreed to the split). Built as a draft. OFF.
-- NEW OBJECTS: one table and one public function that only reads. No existing table, function, policy, duty or row changes, and there is no new ledger: it says which of the screens that already exist
--   belong to «حسابات المرضى» for this person, so the dashboard can show them together. Each of those screens keeps its own switch, its own duties and its own door on the server.
--   «الحسابات العامة» is the accounting tab as it is, for whoever has it today (roles.js + the finance functions). Nothing here opens it for anybody.
--   The switch: case_file.finance_parts.parts_on. The first hospital gets a row with parts_on = FALSE. To open it for a branch:
--     update case_file.finance_parts set parts_on = true where branch_id = '…';
-- Rollback: supabase/rollbacks/20270103610000_hospital_finance_parts.rollback.sql · PGlite: tests/hospital-finance-sql.cjs · Live dry-run: tests/hospital-finance-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('case_file.finance_parts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('hospital_claims.is_on(uuid)') is null then raise exception 'طبّق 20270103600000 الأول'; end if;
end $$;

create table case_file.finance_parts (
  branch_id uuid primary key references case_file.branches(branch_id),
  parts_on boolean not null default false                                      -- THE switch
);
alter table case_file.finance_parts enable row level security;
revoke all on case_file.finance_parts from public, anon, authenticated;

-- the branches where the split is on, with the screens of «حسابات المرضى» that this person may open now: the same questions the screens' own doors ask.
--   files = the case file · pay, bill, leave = the three sides of the bill and the leave permit · approvals, claims = the payers. An empty list = this person has the general accounts only, if he has them
create function public.hospital_finance_home() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name_ar, 'items', (select coalesce(jsonb_agg(x.k order by x.n), '[]') from (values
        (1, 'files', i.inpatient_on and hospital.has_duty(b.branch_id, array['patient_accounts', 'hospital_cash'])),
        (2, 'pay', s.bill and hospital.has_duty(b.branch_id, array['patient_accounts', 'hospital_cash', 'hospital_reception'])),
        (3, 'bill', s.bill and (hospital.has_duty(b.branch_id, array['patient_accounts', 'patient_accounts_head']) or hospital_bill.approves(b.branch_id))),
        (4, 'approvals', s.claims and (hospital.has_duty(b.branch_id, array['theatre_approvals', 'patient_accounts', 'patient_accounts_head']) or hospital_bill.approves(b.branch_id))),
        (5, 'claims', s.claims and (hospital.has_duty(b.branch_id, array['patient_accounts', 'claim_reviewer', 'hospital_cash', 'patient_accounts_head']) or hospital_bill.approves(b.branch_id))),
        (6, 'leave', s.bill and hospital.has_duty(b.branch_id, array['patient_accounts', 'patient_accounts_head']))) x(n, k, ok) where x.ok)) order by l.sort, l.name_ar), '[]')
    from case_file.finance_parts b join case_file.branches c on c.branch_id = b.branch_id and c.case_on join inpatient.settings i on i.branch_id = b.branch_id join clinic_finance.branch_list l on l.id = b.branch_id
      cross join lateral (select hospital_bill.is_on(b.branch_id) bill, hospital_claims.is_on(b.branch_id) claims) s
    where b.parts_on and i.inpatient_on and public.can_see_branch(b.branch_id));
end $$;
revoke all on function public.hospital_finance_home() from public, anon;
grant execute on function public.hospital_finance_home() to authenticated;
-- grant-decision: public.hospital_finance_home

-- the first hospital: its row, switched OFF
insert into case_file.finance_parts(branch_id, parts_on) values ('b0000000-0000-4000-8000-000000000002', false);

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
