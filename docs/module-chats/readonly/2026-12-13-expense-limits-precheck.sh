# READ-ONLY
# Reception chat 2 — owner meeting item 2: raise the reception shift-expense limit (non-doctor payouts) to 2000 EGP.
# Prints (a) every register's limit columns (shift_expense_allowance / shift_expense_max + any other *limit*/*max*/*allowance* column),
# (b) the last limit changes (audit), (c) every function that writes an expense-like request or cash-out line, with hints whether its
# body checks a cap, (d) the last 30 days of expense-like requests per kind / source: count, max and total amount.
# Ids (8 chars) / names of registers & functions / amounts only — no patient data. One transaction ending in ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '60s';
-- (a) limit-like columns on registers
select '01 register cols' q, string_agg(column_name || ':' || data_type, ', ' order by column_name) cols
  from information_schema.columns
 where table_schema = 'clinic_finance' and table_name = 'registers' and column_name ~ '(limit|max|allowance|cap|ceiling)';
do $$ declare cols text; begin
  select string_agg(format('%I', column_name), ', ' order by column_name) into cols from information_schema.columns
   where table_schema = 'clinic_finance' and table_name = 'registers' and column_name ~ '(limit|max|allowance|cap|ceiling)';
  execute format($f$create temp table rg as select left(r.id::text, 8) reg, r.name, %s, %s, %s, %s from clinic_finance.registers r$f$,
    case when exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'treasury_kind') then 'r.treasury_kind' else 'null::text treasury_kind' end,
    case when exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'branch_id') then 'left(r.branch_id::text, 8) branch' else 'null::text branch' end,
    case when exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'registers' and column_name = 'active') then 'r.active' else 'null::boolean active' end,
    coalesce(nullif(cols, ''), 'null::text no_limit_cols'));
end $$;
select '02 register' q, * from rg order by 4 nulls last, 2;
-- (b) last limit changes
select '03 limit change' q, a.created_at, left(a.actor::text, 8) actor, left(a.entity_id::text, 8) reg, a.detail::text
  from clinic_finance.audit a where a.action in ('shift_expense_limits') order by a.created_at desc limit 15;
-- (c) functions that create expense-like requests / cash-out, with cap hints
select '04 path' q, n.nspname || '.' || p.proname fn, pg_get_function_identity_arguments(p.oid) args,
       (p.prosrc ~* 'shift_expense_max|shift_expense_allowance') uses_shift_limits,
       (p.prosrc ~* '(limit|max_amount|cap|ceiling|allowance|حد |الحد|يتجاوز|أقصى)') any_cap_word,
       (p.prosrc ~* 'proven|cash_available|available_cash|الكاش المثبت|النقد المثبت') cash_proof_check,
       (p.prosrc ~* 'allowed\(''review''\)|maker|checker|created_by = me|approve') review_hint
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public', 'clinic_finance', 'clinic_reception')
   and (p.prosrc ~* $r$kind\s*(=|in)\s*\(?\s*'(expense|supplier_payout|fund|doctor_payout|recurring|advance)'$r$
        or p.prosrc ~* $r$'(shift_expense|expense|supplier_payout|drawer_float|recurring_expense|payout)'$r$ and p.prosrc ~* 'clinic_finance\.post\(')
 order by 2;
-- (d) last 30 days of expense-like requests
select '05 requests 30d' q, r.kind, coalesce(r.payload->>'source', '-') source, r.status, count(*) n, max(r.amount) max_amount, sum(r.amount) total
  from clinic_finance.requests r
 where r.created_at >= now() - interval '30 days' and r.kind in ('expense', 'supplier_payout', 'fund', 'doctor_payout', 'refund')
 group by 2, 3, 4 order by 2, 3, 4;
rollback;
SQL
