# READ-ONLY
# Reception chat 2 — #1347 follow-up, run 2: the two owners who have a branch pick (admins bd5a528f… / fefb0277…), as they are NOW.
# For each: the pick, the corner toasts by notice branch, the bell items by type (+ how many mention حجز) and, for the bell «kpi» items,
# the staff member's branch (public.staff_kpi_alerts.admin_id → public.admin_branches, none = Sono). Counts / ids of branches only — no names,
# no phones, no message text. One READ ONLY transaction ending in ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off <<'SQL'
begin transaction read only;
create temp table ro_out(admin text, q text, k text, n bigint) on commit drop;
do $$
declare r record; f jsonb; b jsonb;
begin
  for r in select x.id, x.user_id, left(x.id::text, 8) tag from public.admins x
            where x.user_id is not null and (x.id::text like 'bd5a528f%' or x.id::text like 'fefb0277%') loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', r.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', r.user_id::text, true);
    insert into ro_out values (r.tag, '01 pick', coalesce((select a.branch_id::text from public.admin_active_branch a where a.admin_id = r.id), 'none (كل الفروع)'), null);
    insert into ro_out values (r.tag, '02 branch_read_ids', coalesce(public.branch_read_ids()::text, 'null = all'), null);
    f := public.app_toasts_feed();
    insert into ro_out select r.tag, '03 toast bookings by notice branch', coalesce(w.branch_id::text, 'null'), count(*)
      from jsonb_array_elements(coalesce(f->'bookings', '[]')) e join public.booking_notices n on n.id = (e->>'id')::uuid
      left join clinic_reception.workspaces w on w.id = n.workspace_id group by 3;
    b := public.personal_home_inbox();
    insert into ro_out select r.tag, '04 bell type (all / mention حجز / unread)', coalesce(n->>'type', '?'),
           count(*) * 10000 + count(*) filter (where n::text like '%حجز%') * 100 + count(*) filter (where not coalesce((n->>'read')::boolean, false))
      from jsonb_array_elements(coalesce(b->'notices', '[]')) n group by 3;
    insert into ro_out select r.tag, '05 bell kpi: staff branch', coalesce(string_agg(distinct ab.branch_id::text, ','), 'none = Sono'), count(*)
      from jsonb_array_elements(coalesce(b->'notices', '[]')) n join public.staff_kpi_alerts a on a.id = (n->>'id')::uuid
      left join public.admin_branches ab on ab.admin_id = a.admin_id where n->>'type' = 'kpi' group by a.admin_id;
    insert into ro_out select r.tag, '06 bell rq_decision: appointment workspace branch', coalesce(w.branch_id::text, 'no appointment / null'), count(*)
      from jsonb_array_elements(coalesce(b->'notices', '[]')) n
      left join public.request_decision_notices d on d.id::text = n->>'id'
      left join clinic_reception.appointments ap on ap.id = d.appointment_id
      left join clinic_reception.workspaces w on w.id = ap.workspace_id where n->>'type' = 'rq_decision' group by 3;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
select * from ro_out order by admin, q, k;
rollback;
SQL
