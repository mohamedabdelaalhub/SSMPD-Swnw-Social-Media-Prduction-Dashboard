-- 20261216110000 SECURITY (iii): «فلوس قبل الخدمة» (#1442) — the convert re-checks the holds AFTER it locks them (owner «صلح نقاط الأمان»,
-- main chat 9, 2026-12-16; finding: swnw-agent-exchange to-muse/2026-12-16.md §4, live check C: race present, 0 holds so far).
-- clinic_reception.pre_service_holds_convert picks the holder's pending holds WITHOUT a lock, then locks them and never looked again:
--   * a «return» committed between the pick and the lock → a cash receipt was still posted for cash already handed back, and the hold went
--     returned → converted;
--   * a «handover_accept» committed in between → the receipt was posted on the ORIGINAL holder's shift for cash the colleague now holds;
--   * two converts for the same holds (same patient, holds with no visit) → the second one re-converted and re-split.
-- Fix: right after the existing lock line, the ids and the sum are picked AGAIN from the locked rows that are still 'pending' and still held by
-- the caller; nothing left → {"converted": 0, "reason": "changed"} and nothing is posted. Everything else in the body is unchanged.
-- Anchored in-place patch of the LAST effective body on live (20261214180000 + the «not live → skip» guard of 20261215140000): the anchor
-- (the lock line) must be found exactly once, otherwise nothing is applied; the old body is saved in clinic_reception.holds_convert_saved_defs.
-- Grants are untouched (CREATE OR REPLACE keeps them: still revoked from every client role).
-- Nothing removed. Rollback: supabase/rollbacks/20261216110000_holds_convert_recheck.rollback.sql (restores the saved body exactly).
-- Live dry-run (rolled back): tests/holds-convert-recheck-live-rollback.sql   PGlite: tests/holds-convert-recheck-sql.cjs
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)') is null then
    raise exception 'apply 20261214180000 (pre_service_holds) first'; end if;
  if to_regclass('clinic_reception.holds_convert_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.holds_convert_saved_defs(sig text primary key, def text not null, patched text not null, saved_at timestamptz not null default now());
alter table clinic_reception.holds_convert_saved_defs enable row level security;
revoke all on clinic_reception.holds_convert_saved_defs from public, anon, authenticated;

do $$
declare
  v_sig text := 'clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)';
  d text; n int; v_new text;
  a text := $a$    perform 1 from clinic_reception.pre_service_holds where id = any(v_ids) for update;
$a$;
  b text := $b$    perform 1 from clinic_reception.pre_service_holds where id = any(v_ids) for update;
    -- holds_convert_recheck (20261216110000): look again AFTER the lock — a hold returned, converted or handed over meanwhile is left out
    select array_agg(y.id order by y.created_at, y.id), coalesce(sum(y.amount), 0) into v_ids, v_sum from clinic_reception.pre_service_holds y
     where y.id = any(v_ids) and y.status = 'pending' and y.holder_id = me;
    if v_ids is null then return jsonb_build_object('converted', 0, 'reason', 'changed', 'waiting', v_wait); end if;
$b$;
begin
  d := pg_get_functiondef(v_sig::regprocedure);
  if position('holds_convert_recheck' in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'anchor for % found % times — the live body changed, nothing applied', v_sig, n; end if;
  v_new := replace(d, a, b);
  insert into clinic_reception.holds_convert_saved_defs(sig, def, patched) values (v_sig, d, v_new);
  execute v_new;
end $$;

commit;
