-- READ-ONLY PREVIEW for 2026-12-13-consult-window-14-days.apply.sql — writes nothing (plain SELECTs). Service names + counts only.
-- Rule (same filter as apply): live Sono workspace, services.active, clinic_reception.consult_kind(name) = 'K' («كشف»).
-- action = 'ADD' → apply inserts ONE follow_up_rules row (included_count 1, valid_days 14, active, note «اجتماع 2026-12-13…»);
-- action = 'KEEP' → the service already has a follow_up_rules row: never touched.
with ws as (select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1)
select case when fr.service_id is null then 'ADD' else 'KEEP' end action, s.department, s.name,
       fr.included_count cur_included, fr.valid_days cur_days, fr.active cur_active
  from clinic_reception.services s join ws on s.workspace_id = ws.id
  left join clinic_reception.follow_up_rules fr on fr.service_id = s.id
 where s.active and clinic_reception.consult_kind(s.name) = 'K'
 order by 1, 2, 3;
with ws as (select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1)
select case when fr.service_id is null then 'ADD' else 'KEEP' end action, count(*) n
  from clinic_reception.services s join ws on s.workspace_id = ws.id
  left join clinic_reception.follow_up_rules fr on fr.service_id = s.id
 where s.active and clinic_reception.consult_kind(s.name) = 'K' group by 1 order by 1;
