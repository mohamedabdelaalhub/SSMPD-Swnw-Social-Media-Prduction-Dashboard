-- Owner 2026-12-08 «هتصرف 375 وخزينتها فيها 450 وبيقول ان الرصيد لا يكفي».
-- clinic_finance.cash_limit(shift) = greatest(0, least(book, physical)), physical = the register's last count + cash lines posted after that
-- count's event number. Bug: lines posted AFTER the close that belong to the CLOSED shift itself — e.g. «تسوية فرق خزينة» (cash_case_settlement)
-- settling that shift's shortage — were subtracted from the physical cash a second time. The count already reflects the missing money.
-- Live: خزينة زينة, shift b682297a closed 07/12 02:10 (event 1352) counted 0 with a 315 shortage; event 1360 (02:26) posted −315 on that closed
-- shift; today's shift c116ff70 holds 450 in the book and in the drawer, but cash_limit returned 135 (0 + (−315) + 450) and refused a 375 payout.
-- Fix (one exact anchor, count checked): physical counts only lines of shifts that are still open (closed_at is null). Every closed shift's cash is
-- already inside its count. Book is unchanged; nothing else in the function changes.
-- Rollback: supabase/rollbacks/20261208920000_cash_limit_post_close.rollback.sql. Live dry-run: tests/cash-limit-post-close-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$
declare d text; a text := 'and e.event_no>c.close_event_no),0) v from last_count c)'; b text := 'and e.event_no>c.close_event_no and s.closed_at is null),0) v from last_count c)'; n int;
begin
  if to_regprocedure('clinic_finance.cash_limit_before_post_close(uuid)') is not null then raise exception '20261208920000 متطبّق قبل كده'; end if;
  d := pg_get_functiondef('clinic_finance.cash_limit(uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في cash_limit اتغيّرت (لقيتها % مرة، md5 %)', n, md5(d); end if;
  -- keep the exact previous body for the rollback
  execute replace(replace(d, 'FUNCTION clinic_finance.cash_limit(', 'FUNCTION clinic_finance.cash_limit_before_post_close('), 'CREATE OR REPLACE', 'CREATE');
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.cash_limit_before_post_close(uuid) from public, anon, authenticated;

commit;
