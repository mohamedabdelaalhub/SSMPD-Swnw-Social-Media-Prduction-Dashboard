-- OPS (data op; run only after the owner's words in the main chat) — staff request #4, 2026-12-18.
-- Cause (confirmed live by Main 10): last night's hand-made close «قفل الورديات المفتوحة بأمر المالك» set closed_at on shifts but not
-- close_event_no. clinic_finance.cash_limit takes the register's LAST closed shift as the count anchor: physical = counted + cash lines of
-- open shifts with event_no > close_event_no. With close_event_no NULL nothing is added → «خزينة زينة» (open shift 22bced36, 600 in the
-- book) shows 0 available: no mid-shift handover, no payout.
-- Fix: fill the NULL marker on EVERY closed shift (collection, intermediate AND main — cash_limit reads any register the same way) with the
-- value every normal close path writes, and the same rule the original backfill used (20261017004849 line 6):
--   close_event_no := coalesce(max(entries.event_no) where entries.created_at <= closed_at, 0).
-- Touches ONE column, only where it is NULL. No ledger line, no amount, counted / status / closed_at / reviewed_* untouched; no trigger on
-- shifts fires for this column (status / ended_at guards only). The old value (NULL) is saved per shift → exact undo:
-- docs/ops/2026-12-18-cash-anchor-close-event-undo.sql. Live dry-run: tests/cash-anchor-ops-live-rollback.sql. A second run changes nothing.
begin;
set local lock_timeout = '5s';
-- before: who is affected (read-only listing; no patient data)
select left(s.id::text, 8) shift, r.name register, r.treasury_kind, coalesce(s.is_main, false) is_main, s.status, s.closed_at, s.counted,
       coalesce((select max(e.event_no) from clinic_finance.entries e where e.created_at <= s.closed_at), 0) new_close_event_no,
       (select s2.id from clinic_finance.shifts s2 where s2.register_id = s.register_id and s2.closed_at is not null order by s2.closed_at desc, s2.id desc limit 1) = s.id is_register_anchor
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
 where s.closed_at is not null and s.close_event_no is null
 order by s.closed_at;
create table if not exists clinic_finance.ops_cash_anchor_20261218(shift_id uuid primary key, old_close_event_no bigint, new_close_event_no bigint not null,
  saved_at timestamptz not null default now());
alter table clinic_finance.ops_cash_anchor_20261218 enable row level security;
revoke all on clinic_finance.ops_cash_anchor_20261218 from public, anon, authenticated;
insert into clinic_finance.ops_cash_anchor_20261218(shift_id, old_close_event_no, new_close_event_no)
select s.id, s.close_event_no, coalesce((select max(e.event_no) from clinic_finance.entries e where e.created_at <= s.closed_at), 0)
  from clinic_finance.shifts s where s.closed_at is not null and s.close_event_no is null
on conflict (shift_id) do nothing;
update clinic_finance.shifts s set close_event_no = o.new_close_event_no
  from clinic_finance.ops_cash_anchor_20261218 o where o.shift_id = s.id and s.close_event_no is null;
-- after: every open shift, cash vs cash_limit
select left(s.id::text, 8) shift, r.name register, clinic_finance.shift_cash(s.id) shift_cash, clinic_finance.cash_limit(s.id) cash_limit
  from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
 where s.status = 'open' and s.ended_at is null order by r.name;
commit;
