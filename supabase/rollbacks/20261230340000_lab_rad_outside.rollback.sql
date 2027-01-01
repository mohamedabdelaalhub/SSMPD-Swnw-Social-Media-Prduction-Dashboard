-- Rollback of 20261230340000_lab_rad_outside: three public functions, five tables and the setting go; the partner lab's prices and our price list were only read. It refuses when a real sample was sent out.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from lab_rad.outside_sends x join lab_rad.orders o on o.id = x.order_id where not o.is_test) then raise exception 'توجد عينات حقيقية أُرسلت: احفظها أولًا'; end if; end $$;
drop function public.lab_rad_outside(uuid), public.lab_rad_outside_act(uuid, text, jsonb), public.lab_rad_mode(uuid, text, jsonb);
drop function lab_rad.outside_view(uuid), lab_rad.mode_view(uuid);
create or replace function lab_rad.base(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('now', now(), 'me', public.my_admin_id(), 'branch', jsonb_build_object('id', l.id, 'name', l.name_ar, 'color', s.color), 'setup_mode', s.setup_mode,
    'parts', (select jsonb_object_agg(k, v) from jsonb_each(to_jsonb(s)) e(k, v) where k like '%\_on'),
    'can', (select jsonb_object_agg(a, lab_rad.may(p_branch, a)) from unnest(array['setup', 'order', 'sample', 'result', 'sign', 'approve', 'exam', 'report', 'tests', 'quality', 'device', 'supply']) a))
  from lab_rad.settings s join clinic_finance.branch_list l on l.id = s.branch_id where s.branch_id = p_branch $$;
create or replace function lab_rad.route(p_branch uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select 'inside'::text $$;
revoke all on function lab_rad.base(uuid), lab_rad.route(uuid) from public, anon, authenticated;
drop table lab_rad.outside_approvals, lab_rad.outside_arrivals, lab_rad.outside_sends, lab_rad.outside_costs, lab_rad.test_services;
update lab_rad.orders set route = 'inside', status = 'collected' where route = 'outside' and status = 'started';
alter table lab_rad.settings drop constraint settings_outside_named, drop column lab_mode, drop column outside_lab;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
