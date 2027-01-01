-- Owner's case of 2026-12-23: the hand-over screen showed a cashier 0 while the drawer held today's cash.
-- clinic_finance.cash_limit(shift) = greatest(0, least(book, physical)). «book» is the ledger cash of the DRAWER over all its shifts; «physical» is the last count plus
-- the cash of the shifts still open since. Bug: when a shift handed over MORE than its book (a surplus whose case is still waiting for a decision), the drawer's book stays
-- lower by that surplus, so the next shift's cash is eaten by it: «المتاح للتسليم» shows less than what is in the drawer (0 when they are equal), and a part handover, a
-- refund or a payout from that drawer is refused until the case is settled.
-- Fix (one exact anchor, found once): after a close that left the drawer empty (last count = 0: everything was handed over) what is in the drawer is exactly what came in
-- since, so the old book no longer pulls it down. After a close that left cash in the drawer nothing changes.
-- The limit never goes down for anyone, and never goes above the cash that came in since the last close. No entry, case, count or setting is touched; the surplus still waits for its decision.
-- Rollback: supabase/rollbacks/20261223234000_cash_limit_handed_over_surplus.rollback.sql — live dry-run: tests/cash-limit-surplus-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$
declare d text; n int;
  a constant text := 'least(book.v,coalesce(physical.v,book.v))';
  b constant text := 'case when (select c.counted from last_count c)=0 then physical.v else least(book.v,coalesce(physical.v,book.v)) end';
begin
  if to_regprocedure('clinic_finance.cash_limit_before_surplus(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.cash_limit_before_post_close(uuid)') is null then raise exception 'طبّق 20261208920000 (حد الكاش بعد القفل) الأول'; end if;
  d := pg_get_functiondef('clinic_finance.cash_limit(uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'anchor in cash_limit found % times (md5 %): the live body changed, nothing applied', n, md5(d); end if;
  -- the exact previous body, for the rollback
  execute replace(replace(d, 'FUNCTION clinic_finance.cash_limit(', 'FUNCTION clinic_finance.cash_limit_before_surplus('), 'CREATE OR REPLACE', 'CREATE');
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.cash_limit_before_surplus(uuid) from public, anon, authenticated;

commit;
