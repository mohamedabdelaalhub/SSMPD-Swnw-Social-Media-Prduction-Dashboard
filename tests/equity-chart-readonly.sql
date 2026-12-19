-- READ-ONLY (begin … rollback). The live equity part of the chart, to place the new «أصول مهداة» account (gift assets, owner 2026-12-19).
-- Prints every account of kind 'equity' (and any 3xxx code): code, name, parent, system/active/archived, whether it has lines, and its balance.
-- Also: whether the candidate codes 3120 / 3130 / 3140 / 3150 are free, and the accounts named like رأس المال / capital. No people data.
begin;
set local statement_timeout = '30s';
select a.code, a.name, a.kind, c.parent_code, coalesce(c.is_system, true) as is_system, coalesce(c.active, true) as active,
       coalesce(c.archived, false) as archived,
       (select count(*) from clinic_finance.lines l where l.account = a.code) as lines,
       (select coalesce(sum(l.credit - l.debit), 0) from clinic_finance.lines l where l.account = a.code) as credit_balance
  from clinic_finance.accounts a left join clinic_finance.account_config c on c.code = a.code
 where a.kind = 'equity' or a.code like '3%' or a.name ilike '%رأس المال%' or a.name ilike '%capital%'
 order by a.code;
select x.code as candidate, exists (select 1 from clinic_finance.accounts a where a.code = x.code) as taken
  from (values ('3120'), ('3130'), ('3140'), ('3150'), ('3121')) x(code);
rollback;
