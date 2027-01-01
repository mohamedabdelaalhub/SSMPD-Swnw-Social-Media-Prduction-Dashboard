-- READ-ONLY (no patient data): why laser hair-removal services are missing from «باكج مخصوص لمريض» → «الخدمة (تجميل / جلدية / ليزر)».
-- The picker (assets/js/reception/reception-custom-package.js line 30) keeps a snapshot service only when ALL hold:
--   active <> false · price > 0 · not placeholder · department ~* (تجميل|جلد|ليزر|بشرة|cosmetic|derma|laser)
-- This mirrors that filter on clinic_reception.services for the LIVE workspace and every ACTIVE practice/training workspace, latest version
-- per code (as the screen shows one row per service), for services whose NAME looks like laser / hair removal.
begin;
set transaction read only;
set local statement_timeout = '60s';
with ws as (
  select w.id, case when w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false) then 'live'
                    when coalesce((to_jsonb(w)->>'training')::boolean, false) then 'practice' else w.mode end as kind
    from clinic_reception.workspaces w
   where (w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false))
      or (coalesce((to_jsonb(w)->>'training')::boolean, false) and (to_jsonb(w)->>'training_archived_at') is null)),
svc as (
  select distinct on (s.workspace_id, s.code) ws.kind, s.workspace_id, s.code, s.name, s.department, s.price, s.active,
         coalesce((to_jsonb(s)->>'placeholder')::boolean, false) as placeholder
    from clinic_reception.services s join ws on ws.id = s.workspace_id
   order by s.workspace_id, s.code, coalesce((to_jsonb(s)->>'version')::int, 0) desc),
laser as (select * from svc where name ~* '(ليزر|laser|إزال|ازال|شعر)')
-- 1) per workspace: how many laser/hair services exist and where each one drops out of the picker
select 'SUMMARY' as part, kind, left(workspace_id::text, 8) as ws,
       count(*) as laser_or_hair_services,
       count(*) filter (where active is false) as dropped_inactive,
       count(*) filter (where active is not false and not (price > 0)) as dropped_price_zero,
       count(*) filter (where active is not false and price > 0 and placeholder) as dropped_placeholder,
       count(*) filter (where active is not false and price > 0 and not placeholder and coalesce(department, '') !~* '(تجميل|جلد|ليزر|بشرة|cosmetic|derma|laser)') as dropped_department,
       count(*) filter (where active is not false and price > 0 and not placeholder and coalesce(department, '') ~* '(تجميل|جلد|ليزر|بشرة|cosmetic|derma|laser)') as picker_shows
  from laser group by kind, workspace_id order by kind, ws;

-- 2) the departments those laser/hair services carry, and whether the picker's department filter accepts them
with ws as (
  select w.id, case when w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false) then 'live' else 'practice' end as kind
    from clinic_reception.workspaces w
   where (w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false))
      or (coalesce((to_jsonb(w)->>'training')::boolean, false) and (to_jsonb(w)->>'training_archived_at') is null)),
svc as (
  select distinct on (s.workspace_id, s.code) ws.kind, s.code, s.name, s.department, s.price, s.active
    from clinic_reception.services s join ws on ws.id = s.workspace_id
   order by s.workspace_id, s.code, coalesce((to_jsonb(s)->>'version')::int, 0) desc)
select 'DEPARTMENTS' as part, kind, coalesce(department, '(none)') as department,
       coalesce(department, '') ~* '(تجميل|جلد|ليزر|بشرة|cosmetic|derma|laser)' as accepted_by_picker,
       count(*) as services, count(*) filter (where active is not false and price > 0) as active_priced,
       min(name) as example_name
  from svc where name ~* '(ليزر|laser|إزال|ازال|شعر)'
 group by kind, department order by kind, services desc;
rollback;
