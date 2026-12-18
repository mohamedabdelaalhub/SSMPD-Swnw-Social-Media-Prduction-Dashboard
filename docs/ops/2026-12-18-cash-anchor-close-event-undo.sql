-- UNDO of docs/ops/2026-12-18-cash-anchor-close-event.sql — exact: the saved old value (NULL) goes back, only on rows still carrying the
-- value the op wrote (a later real close is never overwritten). The saved table is kept (audit); drop it by hand if wanted.
begin;
set local lock_timeout = '5s';
update clinic_finance.shifts s set close_event_no = o.old_close_event_no
  from clinic_finance.ops_cash_anchor_20261218 o where o.shift_id = s.id and s.close_event_no is not distinct from o.new_close_event_no;
select count(*) restored from clinic_finance.ops_cash_anchor_20261218 o join clinic_finance.shifts s on s.id = o.shift_id
 where s.close_event_no is not distinct from o.old_close_event_no;
commit;
