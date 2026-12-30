-- The one summary of a hospital's support services (request 96, picture approved 2026-12-29): one card for each service that works, the figures it already keeps, and the way into it.
-- Stands on 20261230100000 (the base) ONLY. Any other service may be missing, switched off or fail: its card is not there, or says that it could not be read, and the others stay.
-- OFF: the service row is added, no branch has it switched on. ONLY NEW OBJECTS, no table. It writes nothing.
--   Who: the administrative manager (the duty the security service already has, given the summary too) and the medical manager, in their branch, and the super admins. The mortuary's card is only for a person who also has a duty in the mortuary. «فتح» only where the person has a duty.
--   No amount of money: the value of what was wasted needs prices that nobody keeps. It is shown by weight and by pieces.
-- Rollback: supabase/rollbacks/20261230240000_hospital_summary.rollback.sql · PGlite: tests/hospital-summary-sql.cjs · Live dry-run: tests/hospital-summary-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('hospital.summary_card(uuid,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('hospital.access(uuid,text,text[])') is null then raise exception 'طبّق 20261230100000 الأول'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('summary', 'تشغيل المستشفى', 87);
insert into hospital.duties(code, name, services, sort) values ('admin_manager', 'المدير الإداري', '{summary}', 8803), ('medical_manager', 'المدير الطبي', '{summary}', 8701)
  on conflict (code) do update set services = hospital.duties.services || excluded.services;

-- the figures of one service, asked in text so that this function stands without the service's tables. null = that service is not on this server
create function hospital.summary_card(p_branch uuid, p_service text) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare q text; r jsonb;
begin
  q := case
    when p_service = 'security' and to_regclass('hospital.incidents') is not null then
      $q$ select jsonb_build_object('open', count(*), 'critical', count(*) filter (where severity = 'high')) from hospital.incidents where branch_id = $1 and closed_at is null $q$
    when p_service = 'housekeeping' and to_regprocedure('hospital.clean_list(uuid)') is not null then
      $q$ with l as materialized (select * from hospital.clean_list($1)), p as (select x.key, exists (select 1 from l where l.place_key = x.key and l.done_at is null) busy, exists (select 1 from l where l.place_key = x.key and l.done_at is null and l.kind in ('after_exit', 'after_case')) deep from hospital.clean_places($1) x where x.key like 'b:%')
          select jsonb_build_object('rooms', count(*), 'ready', count(*) filter (where not busy), 'deep', count(*) filter (where deep), 'minutes', (select round(avg(extract(epoch from done_at - asked_at) / 60)) from l where kind = 'after_exit' and hospital.day(done_at) = hospital.day(now()))) from p $q$
    when p_service = 'laundry' and to_regclass('hospital.linen_deliveries') is not null then
      $q$ select jsonb_build_object('condemned', coalesce(sum(condemned), 0), 'shortage', coalesce(sum(shortage), 0)) from hospital.linen_deliveries where branch_id = $1 and hospital.day(at) = hospital.day(now()) $q$
    when p_service = 'kitchen' and to_regclass('hospital.meal_lines') is not null then
      $q$ select jsonb_build_object('late', coalesce((select sum(x.qty) from hospital.meal_lines x join hospital.meal_sheets h on h.id = x.sheet_id where h.branch_id = $1 and h.day = hospital.day(now()) and hospital.meal_late($1, h.day, h.meal, x.state)), 0),
            'times', jsonb_array_length(coalesce(hospital.setting($1, 'kitchen_meal_times'), '[]')) = 3 and hospital.setting_int($1, 'kitchen_late_minutes') is not null, 'waste', coalesce((select sum(kg) from hospital.kitchen_waste where branch_id = $1 and hospital.day(at) = hospital.day(now())), 0), 'doctor', (select count(*) from hospital.hotel_orders where branch_id = $1 and state = 'doctor')) $q$
    when p_service = 'produce' and to_regprocedure('hospital.produce_prices(uuid)') is not null then
      $q$ select jsonb_build_object('high', count(*) filter (where alert), 'set', hospital.setting_int($1, 'produce_alert_percent') is not null, 'top', (select jsonb_build_object('name', name, 'over', over) from hospital.produce_prices($1) where alert order by over desc limit 1)) from hospital.produce_prices($1) $q$
    when p_service = 'supplies' and to_regprocedure('hospital.supply_left(integer)') is not null then
      $q$ with x as (select i.name, i.unit, hospital.supply_left(i.id) v, i.minimum m from hospital.supply_items i where i.branch_id = $1 and i.active and i.minimum is not null)
          select jsonb_build_object('low', count(*) filter (where v <= m), 'first', (select jsonb_build_object('name', name, 'left', v, 'unit', unit) from x where v <= m order by v / nullif(m, 0) nulls first, name limit 1)) from x $q$
    when p_service = 'waste' and to_regprocedure('hospital.waste_room(uuid)') is not null then
      $q$ select coalesce((select jsonb_build_object('weight', t.weight, 'unweighed', t.unweighed, 'must_leave', t.must_leave, 'alert_at', t.alert_at) from hospital.waste_room($1) t where t.kind is null), '{"weight":0}') || jsonb_build_object(
            'receipt', (select receipt_no from hospital.waste_disposals where branch_id = $1 order by created_at desc limit 1)) $q$
    when p_service = 'mortuary' and to_regclass('hospital.mortuary_cases') is not null then
      $q$ select jsonb_build_object('inside', count(*), 'oldest', min(in_at)) from hospital.mortuary_cases where branch_id = $1 and out_at is null $q$ end;
  if q is null then return null; end if;
  execute q into r using p_branch;
  return r;
exception when others then
  raise warning 'hospital.summary_card %: %', p_service, sqlerrm;                                            -- one service that fails does not close the page
  return '{"failed":true}';
end $$;
create function public.hospital_summary(p_branch uuid, p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform hospital.access(p_branch, 'summary');
  return hospital.common(p_branch, 'summary') || jsonb_build_object('can', '{}'::jsonb, 'cards', (select coalesce(jsonb_agg(jsonb_build_object('service', x.code, 'name', x.name, 'open', x.mine, 'data', x.card) order by x.sort), '[]') from (
    select v.code, v.name, v.sort, d.mine, hospital.summary_card(p_branch, v.code) card from hospital.services v join hospital.branch_services w on w.service = v.code and w.branch_id = p_branch and w.is_on
      cross join lateral (select hospital.has_duty(p_branch, (select array_agg(z.code) from hospital.duties z where v.code = any(z.services))) mine) d where v.code <> 'summary' and (v.code <> 'mortuary' or d.mine) offset 0) x where x.card is not null));
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.summary_card
-- grant-decision: public.hospital_summary
revoke all on function public.hospital_summary(uuid, jsonb) from public, anon;
grant execute on function public.hospital_summary(uuid, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
commit;
