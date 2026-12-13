-- APPLY — only on the owner's words. Same change as the dry-run: dental ALSO reads «فرعي مستلزمات تمريض» + «رئيسي أدوية».
-- The rows actually inserted are kept in clinic_reception.consume_locations_added_20261213 for the exact rollback.
begin;
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_reception.consume_locations_added_20261213') is not null then raise exception 'applied already'; end if; end $$;
create table clinic_reception.consume_locations_added_20261213(workspace_id uuid, section text, location_id uuid, primary key (workspace_id, section, location_id));
alter table clinic_reception.consume_locations_added_20261213 enable row level security;
revoke all on clinic_reception.consume_locations_added_20261213 from public, anon, authenticated;
do $$
declare ws uuid; nurse uuid; meds uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select l.id into nurse from clinic_reception.locations l join public.inventory_locations i on i.id = l.inventory_location_id
   where l.workspace_id = ws and i.name = 'فرعي مستلزمات تمريض' and i.active;
  select l.id into meds from clinic_reception.locations l join public.inventory_locations i on i.id = l.inventory_location_id
   where l.workspace_id = ws and i.name = 'رئيسي أدوية' and i.active;
  if ws is null or nurse is null or meds is null then raise exception 'store / workspace missing — nothing applied'; end if;
  with ins as (
    insert into clinic_reception.consume_locations(workspace_id, section, location_id) values (ws, 'dental', nurse), (ws, 'dental', meds)
    on conflict do nothing returning workspace_id, section, location_id)
  insert into clinic_reception.consume_locations_added_20261213 select * from ins;
end $$;
select 'added' k, count(*) n from clinic_reception.consume_locations_added_20261213;
commit;
