-- READ-ONLY check before 2026-12-13-dental-reads-nursing-store.apply.sql: is it applied? what does each section read today? which
-- dental BOM items sit only in the stores dental does not read (the «نقص وهمي» the change fixes)? Nothing is written.
begin;   -- reads only: the one write is the session temp table below, dropped by the final ROLLBACK (a read-only transaction refuses CREATE TEMP TABLE AS)
set local statement_timeout = '60s';
create temp table r on commit drop as select 0 n, ''::text k, ''::text v limit 0;
do $$
declare ws uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  insert into r values (1, 'applied already? (record table exists)', (to_regclass('clinic_reception.consume_locations_added_20261213') is not null)::text);
  insert into r select 2, 'map: ' || c.section, string_agg(i.name, ' + ' order by i.name)
    from clinic_reception.consume_locations c join clinic_reception.locations l on l.id = c.location_id
    join public.inventory_locations i on i.id = l.inventory_location_id where c.workspace_id = ws group by c.section;
  insert into r select 3, 'store exists / active: ' || n, coalesce((select i.active::text from clinic_reception.locations l join public.inventory_locations i on i.id = l.inventory_location_id
     where l.workspace_id = ws and i.name = n limit 1), 'MISSING')
    from unnest(array['فرعي مستلزمات تمريض', 'رئيسي أدوية', 'رئيسي أسنان']) n;
  insert into r select 4, 'active dental services with a stock recipe', count(*)::text from clinic_reception.services s
   where s.workspace_id = ws and s.active and translate(s.department, 'أإآ', 'ااا') like '%اسنان%' and jsonb_array_length(coalesce(s.bom, '[]')) > 0;
end $$;
select * from r order by n, k;
rollback;
