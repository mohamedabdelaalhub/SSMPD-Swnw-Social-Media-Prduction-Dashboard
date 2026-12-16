-- Reception can hand a doctor payout over again (owner report 2026-12-11: «سلّمت الفلوس للدكتور» shows «record "new" has no field "status"»).
-- Cause: 20261210140000 (#1335) put ONE trigger function, clinic_finance.payout_branch_guard, on doctor_payouts AND desk_payouts. Its UPDATE
-- branch tests `tg_table_name = 'doctor_payouts' and new.status = 'approved' …`; PL/pgSQL resolves new.status for the whole expression, so on
-- desk_payouts (no status column) every UPDATE fails: the handover (handed_at) and the receipt upload (receipt_path). Last handover on the
-- live DB: 2026-12-09 23:23 Cairo; 8 approved desk payouts are waiting.
-- Change — one anchor, exactly once: the doctor_payouts status test reads the row through to_jsonb, which works on both tables. Same rule,
-- same message, same branch check; desk_payouts UPDATE now passes (branch_id still can't change).
-- In-place text patch (old body saved for the exact rollback).
-- Rollback: supabase/rollbacks/20261211100000_desk_payout_handover_fix.rollback.sql
begin;
set local lock_timeout = '5s';

create table clinic_finance.handover_fix_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.handover_fix_saved_defs enable row level security;
revoke all on clinic_finance.handover_fix_saved_defs from public, anon, authenticated;

do $$
declare d text; n int;
  sa text := 'if tg_table_name = ''doctor_payouts'' and new.status = ''approved'' and old.status is distinct from ''approved'' then';
  sb text := 'if tg_table_name = ''doctor_payouts'' and to_jsonb(new)->>''status'' = ''approved'' and to_jsonb(old)->>''status'' is distinct from ''approved'' then';
begin
  d := pg_get_functiondef('clinic_finance.payout_branch_guard()'::regprocedure);
  n := (length(d) - length(replace(d, sa, ''))) / length(sa);
  if n <> 1 then raise exception 'payout_branch_guard: الجملة المتوقعة موجودة % مرة بدل مرة واحدة', n; end if;
  insert into clinic_finance.handover_fix_saved_defs values ('clinic_finance.payout_branch_guard()', d);
  execute replace(d, sa, sb);
end $$;
revoke all on function clinic_finance.payout_branch_guard() from public, anon, authenticated, service_role;

commit;
