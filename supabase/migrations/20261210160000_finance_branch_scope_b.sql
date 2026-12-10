-- Finance branch separation / PR B — account statements, cash vouchers, entry origin / people, tax report (owner 2026-12-10: «عايز فصل
-- تام بين الفروع وموظفي فرع مايشوفوش تفاصيل الفرع التاني» … «عايز الفصل يبقي آمن تماما»; and the same day: the patient archive is PER
-- BRANCH, so no patient-linked money of another branch either). READ paths only. Needs PR A (20261210150000: visible_branches /
-- in_branches / branch_visible). Same rule: no signed-in person or super_admin / financial_manager on «كل الفروع» → everything, unchanged;
-- a picked branch → that branch; else the person's branches; a row with no branch counts as the default branch (Sono).
-- Patched (exact anchors, counts checked, previous bodies saved for the rollback):
--   clinic_finance.account_statement_before_details («كشف حساب» / «كشف الخزينة»): opening balance, movements and the «as of» cutoff
--     count only visible-branch entries; a register of another branch is refused like an unknown one;
--   public.clinic_finance_account_statement: the non-cash receipts of a register (patient names) only for a visible register;
--   public.clinic_finance_cash_vouchers («سندات القبض والصرف»): vouchers of visible-branch shifts only;
--   public.clinic_finance_entry_origin + clinic_finance.statement_origin_base («مصدر القيد»): another branch's entry = «القيد غير موجود»;
--   public.clinic_finance_entry_people (who made / approved each line): visible-branch entries only;
--   public.clinic_finance_tax_report: the finance-desk invoices (patient-linked) of visible branches only.
-- Not here: reception visits in the tax report and the wallet / bank breakdown (clinic_reception — the Reception chat), doctor balances
-- (claude/doctor-balance-per-branch), expenses / suppliers / payroll / month-end (next PR).
-- Rollback: supabase/rollbacks/20261210160000_finance_branch_scope_b.rollback.sql — live dry-run: tests/finance-branch-scope-b-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_scope_b_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.visible_branches()') is null or to_regprocedure('clinic_finance.in_branches(uuid,uuid[])') is null
     or to_regprocedure('clinic_finance.branch_visible(uuid)') is null
  then raise exception 'طبّق migration 20261210150000_finance_branch_scope_a الأول'; end if;
end $$;

create table clinic_finance.branch_scope_b_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_scope_b_saved_defs enable row level security;
revoke all on clinic_finance.branch_scope_b_saved_defs from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  st text := 'clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)';
begin
  for p in
    select * from (values
      (st, 'declare result jsonb;v_code text:=p_code;cutoff bigint;begin',
           'declare result jsonb;v_code text:=p_code;cutoff bigint;bv uuid[]:=clinic_finance.visible_branches();begin', 1),
      (st, 'select account_code into v_code from clinic_finance.registers where id=p_register;',
           'select account_code into v_code from clinic_finance.registers where id=p_register and clinic_finance.in_branches(branch_id,bv);', 1),
      (st, 'select coalesce(max(event_no),0) into cutoff from clinic_finance.entries;',
           'select coalesce(max(event_no),0) into cutoff from clinic_finance.entries where clinic_finance.in_branches(branch_id,bv);', 1),
      (st, 'and e.business_date<p_from and e.event_no<=cutoff', 'and e.business_date<p_from and e.event_no<=cutoff and clinic_finance.in_branches(e.branch_id,bv)', 1),
      (st, 'and e.business_date between p_from and p_to and e.event_no<=cutoff', 'and e.business_date between p_from and p_to and e.event_no<=cutoff and clinic_finance.in_branches(e.branch_id,bv)', 1),
      ('public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)',
        'where fs.register_id = p_register and p.method <> ''cash''',
        'where fs.register_id = p_register and p.method <> ''cash'' and clinic_finance.branch_visible(fs.branch_id)', 1),
      ('public.clinic_finance_cash_vouchers(date,date,integer)',
        'where (clinic_finance.allowed(''review'') or v.created_by=public.my_admin_id()) and',
        'where (clinic_finance.allowed(''review'') or v.created_by=public.my_admin_id()) and clinic_finance.branch_visible(s.branch_id) and', 1),
      ('public.clinic_finance_entry_origin(uuid)',
        'where e.id=p_entry and e.source in(',
        'where e.id=p_entry and clinic_finance.branch_visible(e.branch_id) and e.source in(', 1),
      ('clinic_finance.statement_origin_base(uuid)',
        'select * into e from clinic_finance.entries where id=p_entry;',
        'select * into e from clinic_finance.entries where id=p_entry and clinic_finance.branch_visible(branch_id);', 1),
      ('public.clinic_finance_entry_people(uuid[])',
        'from clinic_finance.entries where id = any (p_entries))',
        'from clinic_finance.entries where id = any (p_entries) and clinic_finance.branch_visible(branch_id))', 1),
      ('public.clinic_finance_tax_report(date,date)',
        E'from clinic_finance.invoices f\n     where (f.created_at',
        E'from clinic_finance.invoices f\n     where clinic_finance.branch_visible(f.branch_id) and (f.created_at', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_scope_b_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 7 then raise exception 'عدد الدوال المعدلة % بدل 7', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';

commit;
