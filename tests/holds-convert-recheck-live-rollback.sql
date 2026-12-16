-- Live dry-run of 20261216110000_holds_convert_recheck.sql (security (iii): «فلوس قبل الخدمة» convert re-checks the holds after its lock).
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept, no hold / payment / journal is created. Output: ONE table, FAILURES FIRST,
-- result PASS / FAIL in the first column, 'actual' cut at 70 characters.
--   C1 the re-check sits right after the lock line, exactly once   C2 nothing else in the live body changed (saved body + the block only)
--   C3 grants unchanged (convert revoked from clients; the holds RPC still for authenticated)   C4 the «not live → skip» guard is still there
--   C5 the patched body runs (a plain reception account, an unknown visit → its own «visit not found» error)   C6 no hold was ever returned AND converted
begin;
savepoint hc_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
-- >>> BEGIN migration body <<<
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
-- >>> END migration body <<<
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare d text; old text; i int; j int; e text := $e$'waiting', v_wait); end if;$e$; err text; ws uuid; rec_admin uuid; rec_uid uuid; n int;
begin
  d := pg_get_functiondef('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)'::regprocedure);
  select def into old from clinic_reception.holds_convert_saved_defs where sig = 'clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)';
  insert into dry values ('C1 re-check after the lock, once', 'lock line, then the re-check; 1 block',
    'blocks=' || ((length(d) - length(replace(d, 'holds_convert_recheck', ''))) / length('holds_convert_recheck')),
    (length(d) - length(replace(d, 'holds_convert_recheck', ''))) / length('holds_convert_recheck') = 1
    and position('any(v_ids) for update;' in d) < position('holds_convert_recheck' in d)
    and position('holds_convert_recheck' in d) < position($s$where y.id = any(v_ids) and y.status = 'pending' and y.holder_id = me;$s$ in d));
  i := position(E'\n    -- holds_convert_recheck' in d); j := position(e in substr(d, i)) + i - 1 + length(e);
  insert into dry values ('C2 nothing else changed', 'live body = saved body + the block', case when i > 0 and substr(d, 1, i - 1) || substr(d, j) = old then 'same' else 'DIFFERENT' end,
    i > 0 and substr(d, 1, i - 1) || substr(d, j) = old);
  insert into dry values ('C3 grants unchanged', 'convert: anon ✗ authenticated ✗ · holds RPC: authenticated ✓',
    has_function_privilege('anon', 'clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)', 'execute')::text || '/' ||
    has_function_privilege('authenticated', 'clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)', 'execute')::text || '/' ||
    has_function_privilege('authenticated', 'public.clinic_reception_holds(uuid,text,jsonb,uuid)', 'execute')::text,
    not has_function_privilege('anon', 'clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)', 'execute')
    and has_function_privilege('authenticated', 'public.clinic_reception_holds(uuid,text,jsonb,uuid)', 'execute'));
  insert into dry values ('C4 not-live guard kept', 'body still skips a non-live workspace', case when position('not_live' in d) > 0 then 'present' else 'MISSING' end,
    position('not_live' in d) > 0);
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  select w.id into ws from clinic_reception.workspaces w where clinic_reception.ws_is_live(w.id) order by w.created_at, w.id limit 1;
  if rec_admin is null or ws is null then raise exception 'dry-run: no plain reception account / live workspace'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin
    perform clinic_reception.pre_service_holds_convert(ws, gen_random_uuid(), rec_admin); err := 'ACCEPTED';
  exception when others then err := sqlerrm; end;
  insert into dry values ('C5 patched body runs', 'its own «visit not found» error', err, err like '%الزيارة مش موجودة%');
  select count(*) into n from (select hold_id from clinic_reception.pre_service_hold_events group by hold_id
                                having bool_or(kind = 'return') and bool_or(kind = 'convert')) x;
  insert into dry values ('C6 no hold returned AND converted', '0', n::text || ' (holds on live: ' || (select count(*) from clinic_reception.pre_service_holds) || ')', n = 0);
end $t$;
select case when ok then 'PASS' else 'FAIL' end result, step, left(actual, 70) actual, left(expected, 50) expected from dry order by ok, step;
rollback;
