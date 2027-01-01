-- Rollback of 20261224090000_zero_price_log_daily: every attempt is logged again. No data.
begin;
set local lock_timeout = '3s';
-- >>> rollback >>>
drop trigger price_zero_event_once on clinic_reception.price_zero_events;
drop function clinic_reception.price_zero_event_once();
-- <<< rollback <<<
commit;
