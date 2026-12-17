-- READ-ONLY inventory before a clean-slate finance reset (owner 2026-12-18 «التلاتة … عايز الناس تجرب على نضافة»). Finance 5.
-- Counts and money totals only — no names, phones or patient data. Writes nothing but a temp table; ends with ROLLBACK.
-- Every base table of the money schemas (+ public tables whose name looks financial), its exact row count, rows since 2026-12-01 when it
-- has a created_at, and the SUM of each money-looking numeric column (amount / debit / credit / total / paid / price / balance / cost /
-- fee / due / counted / expected / difference / opening / funded / recognized / net / gross / value).
begin;   -- only a temp table is written; everything ends with ROLLBACK
create temp table t_inv(schema_name text, table_name text, rows bigint, rows_since_dec bigint, money jsonb) on commit drop;
do $$
declare t record; col record; n bigint; nd bigint; m jsonb; v numeric; has_created boolean;
begin
  for t in
    select ns.nspname s, pc.relname r from pg_class pc join pg_namespace ns on ns.oid = pc.relnamespace
     where pc.relkind in ('r', 'p') and not pc.relispartition
       and (ns.nspname in ('clinic_finance', 'clinic_reception', 'clinic_labs', 'clinic_prices', 'clinic_people')
            or ns.nspname = 'public' and pc.relname ~ '(pay|salar|advance|invoice|receipt|expense|supplier|purchase|asset|depreciat|loan|debt|claim|settle|wallet|cash|treasur|ledger|journal|refund|commission|bonus|deduct|allowance)')
     order by 1, 2 loop
    execute format('select count(*) from %I.%I', t.s, t.r) into n;
    has_created := exists (select 1 from information_schema.columns where table_schema = t.s and table_name = t.r and column_name = 'created_at');
    nd := null;
    if has_created then execute format('select count(*) from %I.%I where created_at >= %L', t.s, t.r, '2026-12-01') into nd; end if;
    m := '{}'::jsonb;
    for col in select column_name from information_schema.columns
              where table_schema = t.s and table_name = t.r and data_type in ('numeric', 'integer', 'bigint', 'double precision', 'real')
                and column_name ~ '(amount|debit|credit|total|paid|price|balance|cost|fee|due|counted|expected|difference|opening|funded|recognized|net|gross|value)'
                and column_name !~ '(_id|_no|percent|rate|_count|quantity|qty|days|months|years|minutes|visits)$' loop
      execute format('select sum(%I) from %I.%I', col.column_name, t.s, t.r) into v;
      if v is not null and v <> 0 then m := m || jsonb_build_object(col.column_name, round(v, 2)); end if;
    end loop;
    insert into t_inv values (t.s, t.r, n, nd, m);
  end loop;
end $$;
-- 1) everything that has rows (money columns summed)
select schema_name, table_name, rows, rows_since_dec, money from t_inv where rows > 0 order by schema_name, rows desc;
-- 2) the ledger at a glance
select (select count(*) from clinic_finance.entries) entries, (select count(*) from clinic_finance.lines) lines,
       (select sum(debit) - sum(credit) from clinic_finance.lines) trial_balance_diff,
       (select min(created_at) from clinic_finance.entries) first_entry, (select max(created_at) from clinic_finance.entries) last_entry;
select e.source, count(distinct e.id) entries, sum(l.debit) debit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id
 group by 1 order by 3 desc nulls last;
-- 3) every register book now
select r.name, r.treasury_kind, clinic_finance.treasury_balance(r.id) book,
       (select count(*) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed') not_reviewed_shifts
  from clinic_finance.registers r order by r.treasury_kind, r.name;
-- 4) account balances that are not zero (what a reset would take to zero)
select l.account, sum(l.debit - l.credit) balance from clinic_finance.lines l group by 1 having round(sum(l.debit - l.credit), 2) <> 0 order by 1;
-- 5) empty money tables (for completeness: the reset has nothing to do there)
select schema_name, string_agg(table_name, ', ' order by table_name) empty_tables from t_inv where rows = 0 group by 1 order by 1;
rollback;
