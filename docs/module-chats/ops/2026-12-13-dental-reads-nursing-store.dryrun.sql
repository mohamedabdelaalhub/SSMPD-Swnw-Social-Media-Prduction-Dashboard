-- DRY-RUN (ROLLBACK) — meeting 2026-12-13 item 11, «نقص وهمي» in dental.
-- Live map today (main chat 9 read-only run): dental → «رئيسي أسنان» only; general / physio → «رئيسي أدوية» + «فرعي مستلزمات تمريض».
-- Syringes / gloves / cannulas … sit in «فرعي مستلزمات تمريض», so a dental service that uses them shows «ناقص».
-- Proposal: dental ALSO reads «فرعي مستلزمات تمريض» and «رئيسي أدوية» (the latter was in the original 2026-11-25 seed for dental).
-- general / physio are NOT given «رئيسي أسنان»: dental materials are for dental only (owner rule 2026-11-22), so their «ناقص» under
-- general is not a real need. Nothing else changes (stores, stock, prices). Output: before / after rows + fake-short counts. ROLLBACK.
begin;
set local statement_timeout = '60s';
create temp table r on commit drop as select 1 n, 'x'::text k, 'x'::text v limit 0;
do $$
declare ws uuid; nurse uuid; meds uuid; dent uuid; n0 int; n1 int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select l.id into nurse from clinic_reception.locations l join public.inventory_locations i on i.id = l.inventory_location_id
   where l.workspace_id = ws and i.name = 'فرعي مستلزمات تمريض' and i.active;
  select l.id into meds from clinic_reception.locations l join public.inventory_locations i on i.id = l.inventory_location_id
   where l.workspace_id = ws and i.name = 'رئيسي أدوية' and i.active;
  select l.id into dent from clinic_reception.locations l where l.workspace_id = ws and l.inventory_location_id = '552cff60-fcad-4f4f-9e0e-5c7df1c3b6b7';
  insert into r values (0, 'stores found', concat_ws(' / ', left(nurse::text, 8), left(meds::text, 8), left(dent::text, 8)));
  if nurse is null or meds is null or dent is null then raise exception 'a store is missing — stop'; end if;
  insert into r select 1, 'before ' || c.section, string_agg(l.name, ' + ' order by l.name) from clinic_reception.consume_locations c
    join clinic_reception.locations l on l.id = c.location_id where c.workspace_id = ws group by c.section;
  -- dental items short at the dental stores but in stock somewhere in reception
  select count(*) into n0 from clinic_reception.items i where i.workspace_id = ws
     and coalesce((select sum(m.quantity) from clinic_reception.movements m join clinic_reception.consume_locations c on c.location_id = m.location_id and c.section = 'dental' and c.workspace_id = ws where m.item_id = i.id), 0) <= 0
     and coalesce((select sum(m.quantity) from clinic_reception.movements m where m.item_id = i.id), 0) > 0;
  insert into clinic_reception.consume_locations(workspace_id, section, location_id) values (ws, 'dental', nurse), (ws, 'dental', meds) on conflict do nothing;
  select count(*) into n1 from clinic_reception.items i where i.workspace_id = ws
     and coalesce((select sum(m.quantity) from clinic_reception.movements m join clinic_reception.consume_locations c on c.location_id = m.location_id and c.section = 'dental' and c.workspace_id = ws where m.item_id = i.id), 0) <= 0
     and coalesce((select sum(m.quantity) from clinic_reception.movements m where m.item_id = i.id), 0) > 0;
  insert into r select 2, 'after ' || c.section, string_agg(l.name, ' + ' order by l.name) from clinic_reception.consume_locations c
    join clinic_reception.locations l on l.id = c.location_id where c.workspace_id = ws group by c.section;
  insert into r values (3, 'dental items short-but-in-stock before → after', n0 || ' → ' || n1);
  insert into r values (4, 'gate check: dental may consume from nursing store', clinic_reception.consume_location_ok(ws, 'أسنان', nurse)::text);
end $$;
select * from r order by n, k;
rollback;
