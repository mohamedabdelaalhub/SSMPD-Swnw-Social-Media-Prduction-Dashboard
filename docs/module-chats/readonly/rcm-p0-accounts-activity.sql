# READ-ONLY
-- RCM Phase 0 open accounting question (1121 vs 1123; 1193/4191 missing). Facts only, for the financial manager.
-- psql "${DATABASE_URL:?}" -f docs/module-chats/readonly/rcm-p0-accounts-activity.sql
-- Counts and balances per account code; no party/patient names.
\pset pager off
select a.* from clinic_finance.accounts a where a.code in ('1121','1122','1123','1193','1194','1292','4153','4191','5230','2150') order by a.code;
-- which ledger table holds postings? show candidates
select table_name from information_schema.tables where table_schema='clinic_finance' and (table_name like '%ledger%' or table_name like '%journal%' or table_name like '%lines%' or table_name like '%entries%') order by 1;
