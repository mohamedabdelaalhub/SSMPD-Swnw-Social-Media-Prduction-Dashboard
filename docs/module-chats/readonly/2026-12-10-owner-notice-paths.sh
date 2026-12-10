# READ-ONLY
# Reception chat 2 — #1347 follow-up: which notification paths reach the owner's account, and which still carry Sono items under Zamzam
# (owner «ليه اشعارات الحجوزات في سونو بتظهر في زمزم»). One READ ONLY transaction ending in ROLLBACK; counts / types / ids of branches only —
# no names, no phones, no message text. Run with psql on the production database (bridge).
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off <<'SQL'
begin transaction read only;
-- 1. booking notices of the last 7 days by workspace branch / mode
select '01 notices_7d' q, coalesce(w.branch_id::text, 'null') br, w.mode, b.event, count(*) n, max(b.created_at) last
  from public.booking_notices b left join clinic_reception.workspaces w on w.id = b.workspace_id
 where b.created_at > now() - interval '7 days' group by 2, 3, 4 order by 2, 3, 4;
-- 2. workspaces and their branch
select '02 workspaces' q, id, mode, coalesce(branch_id::text, 'null') br from clinic_reception.workspaces order by created_at;
-- 3. the owners' current branch pick
select '03 owner_picks' q, x.id admin_id, a.branch_id from public.admins x left join public.admin_active_branch a on a.admin_id = x.id
 where x.active and x.role = 'super_admin' and x.user_id is not null order by x.created_at;
-- act as the first owner (same pick as the live tests)
select set_config('request.jwt.claims', jsonb_build_object('sub', x.user_id, 'role', 'authenticated')::text, true),
       set_config('request.jwt.claim.sub', x.user_id::text, true)
  from public.admins x where x.active and x.role = 'super_admin' and x.user_id is not null and coalesce(x.name, '') <> 'Admin Test'
 order by x.created_at, x.id limit 1;
select '04 branch_read_ids' q, public.branch_read_ids() ids, public.active_branch_id() active;
-- 4. corner toasts (app_toasts_feed): bookings / decisions
select '05 toasts' q, jsonb_array_length(coalesce(f->'bookings', '[]')) bookings, jsonb_array_length(coalesce(f->'decisions', '[]')) decisions
  from (select public.app_toasts_feed() f) s;
-- 5. the bell (personal_home_inbox): notice types, and how many mention a booking (حجز) — text not returned
select '06 bell' q, coalesce(n->>'type', n->>'kind', '?') t, count(*) n, count(*) filter (where n::text like '%حجز%') mentions_booking
  from jsonb_array_elements(coalesce(public.personal_home_inbox()->'notices', '[]')) n group by 2 order by 2;
-- 6. the orange approvals bar (clinic_review_inbox): requests by source / kind / workspace branch
select '07 review_inbox' q, r->>'source' src, r->>'kind' kind, coalesce(w.branch_id::text, 'null') br, count(*) n
  from jsonb_array_elements(coalesce(public.clinic_review_inbox()->'requests', '[]')) r
  left join clinic_reception.workspaces w on w.id = nullif(r->>'workspace_id', '')::uuid group by 2, 3, 4 order by 2, 3;
-- 7. system alerts currently open (bridge_down etc. — Masa = Sono)
select '08 sys_alert_fn' q, to_regprocedure('public.system_alert_notice(uuid)') is not null present;
-- 8. every function that looks like a notice / feed path
select '09 functions' q, n.nspname, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public', 'clinic_reception') and p.proname ~ '(inbox|notice|toast|alert|notif|bell|feed)' order by 2, 3;
rollback;
SQL
