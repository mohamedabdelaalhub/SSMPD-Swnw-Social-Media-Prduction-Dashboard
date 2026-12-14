-- APPLY — only on the owner's words (consultation price / doctor share decided). Same as the dry-run; the added service ids are kept
-- in clinic_reception.follow_up_rules_added_20261213 for the exact rollback.
begin;
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_reception.follow_up_rules_added_20261213') is not null then raise exception 'applied already'; end if; end $$;
-- full backup of the table before the change (kept with the record table; dropped by the rollback)
create table clinic_reception.follow_up_rules_backup_20261213 as select * from clinic_reception.follow_up_rules;
alter table clinic_reception.follow_up_rules_backup_20261213 enable row level security;
revoke all on clinic_reception.follow_up_rules_backup_20261213 from public, anon, authenticated;
create table clinic_reception.follow_up_rules_added_20261213(service_id uuid primary key);
alter table clinic_reception.follow_up_rules_added_20261213 enable row level security;
revoke all on clinic_reception.follow_up_rules_added_20261213 from public, anon, authenticated;
do $$
declare ws uuid; who uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select id into who from public.admins where active and role = 'super_admin' order by created_at limit 1;
  if ws is null or who is null then raise exception 'workspace / admin missing — nothing applied'; end if;
  with ins as (
    insert into clinic_reception.follow_up_rules(service_id, workspace_id, included_count, valid_days, active, note, updated_by, updated_at)
    select s.id, ws, 1, 14, true, 'اجتماع 2026-12-13: استشارة خلال أسبوعين', who, now() from clinic_reception.services s
     where s.workspace_id = ws and s.active and clinic_reception.consult_kind(s.name) = 'K'
       and not exists (select 1 from clinic_reception.follow_up_rules fr where fr.service_id = s.id)
    returning service_id)
  insert into clinic_reception.follow_up_rules_added_20261213 select service_id from ins;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    select ws, who, 'follow_up_rule', service_id, jsonb_build_object('included_count', 1, 'valid_days', 14, 'source', 'meeting 2026-12-13') from clinic_reception.follow_up_rules_added_20261213;
end $$;
select 'added' k, count(*) n from clinic_reception.follow_up_rules_added_20261213
union all select 'backup rows', count(*) from clinic_reception.follow_up_rules_backup_20261213;
commit;
