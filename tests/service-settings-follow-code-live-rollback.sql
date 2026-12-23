-- LIVE dry-run of 20261223280000_service_settings_follow_code (ends in ROLLBACK; nothing stays). Run it when the reception is quiet: it blocks writes to the services table
-- and new commands for the second or two it takes. New versions are made switched off, for services that exist. Counts and codes only.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '8s';
-- >>> body >>>
-- the version a new services row replaces: the same priced service, else the same code — the newest one
create function clinic_reception.previous_service_version(p_workspace uuid, p_id uuid, p_pricing uuid, p_code text) returns clinic_reception.services
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r clinic_reception.services%rowtype;
begin
  if p_pricing is not null then
    select * into r from clinic_reception.services where workspace_id = p_workspace and pricing_service_id = p_pricing and id <> p_id order by created_at desc, version desc limit 1;
    if found then return r; end if;
  end if;
  select * into r from clinic_reception.services where workspace_id = p_workspace and code = p_code and id <> p_id order by created_at desc, version desc limit 1;
  if found then return r; end if;
  return null;
end $$;
revoke all on function clinic_reception.previous_service_version(uuid, uuid, uuid, text) from public, anon, authenticated;

-- the two switches kept on the row itself. Runs after services_nursing_default (triggers run by name)
create function clinic_reception.service_settings_carry_flags() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.services%rowtype;
begin
  if new.placeholder then return new; end if;
  o := clinic_reception.previous_service_version(new.workspace_id, new.id, new.pricing_service_id, new.code);
  if o.id is null then return new; end if;
  new.supplies_included := new.supplies_included or o.supplies_included;
  if new.name is not distinct from o.name and new.department is not distinct from o.department then new.nursing := o.nursing; end if;   -- renamed → the name rule decides again
  return new;
end $$;
revoke all on function clinic_reception.service_settings_carry_flags() from public, anon, authenticated;
create trigger services_settings_carry_flags before insert on clinic_reception.services for each row execute function clinic_reception.service_settings_carry_flags();

-- the settings kept in their own tables: copied, so the old version keeps its own for the visits already on it
create function clinic_reception.service_settings_carry_rows() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o uuid;
begin
  if new.placeholder then return null; end if;
  o := (clinic_reception.previous_service_version(new.workspace_id, new.id, new.pricing_service_id, new.code)).id;
  if o is null then return null; end if;
  insert into clinic_reception.follow_up_rules(service_id, workspace_id, included_count, valid_days, active, note, updated_by, updated_at)
    select new.id, r.workspace_id, r.included_count, r.valid_days, r.active, r.note, r.updated_by, r.updated_at from clinic_reception.follow_up_rules r where r.service_id = o on conflict do nothing;
  insert into clinic_reception.service_billing(workspace_id, service_id, item_id, billable, updated_by, updated_at)
    select b.workspace_id, new.id, b.item_id, b.billable, b.updated_by, b.updated_at from clinic_reception.service_billing b where b.service_id = o on conflict do nothing;
  insert into clinic_reception.service_performers(service_id, doctor_key, specialty_id)
    select new.id, p.doctor_key, p.specialty_id from clinic_reception.service_performers p where p.service_id = o on conflict do nothing;
  insert into clinic_reception.service_specialties(service_id, specialty_id)
    select new.id, x.specialty_id from clinic_reception.service_specialties x where x.service_id = o on conflict do nothing;
  insert into clinic_reception.provider_cost_list(provider_id, service_id, year, cost)
    select c.provider_id, new.id, c.year, c.cost from clinic_reception.provider_cost_list c where c.service_id = o on conflict do nothing;
  return null;
end $$;
revoke all on function clinic_reception.service_settings_carry_rows() from public, anon, authenticated;
create trigger services_settings_carry_rows after insert on clinic_reception.services for each row execute function clinic_reception.service_settings_carry_rows();
-- <<< body <<<
create temp table chk_out(n int, chk text, ok boolean, detail text) on commit drop;
do $do$
declare s clinic_reception.services%rowtype; v clinic_reception.services%rowtype; w clinic_reception.services%rowtype; x record; i int := 0; bad int := 0; t0 timestamptz; me uuid; it uuid; ep uuid;
begin
  -- 1. every active service that has a rule today → its next version has the same rule
  t0 := clock_timestamp();
  for s in select a.* from clinic_reception.services a join clinic_reception.follow_up_rules r on r.service_id = a.id where a.active order by a.id limit 200 loop
    v := s; v.id := gen_random_uuid(); v.version := s.version + 1000; v.active := false; v.created_at := clock_timestamp(); v.nursing := false; v.supplies_included := false;
    insert into clinic_reception.services select (v).*;
    i := i + 1;
    if not exists (select 1 from clinic_reception.follow_up_rules a join clinic_reception.follow_up_rules b on b.service_id = v.id where a.service_id = s.id
        and (a.included_count, a.valid_days, a.active, a.note) is not distinct from (b.included_count, b.valid_days, b.active, b.note)) then bad := bad + 1; end if;
    select * into w from clinic_reception.services where id = v.id;
    if (w.nursing, w.supplies_included, w.is_home) is distinct from (s.nursing, s.supplies_included, s.is_home) then bad := bad + 1; end if;
  end loop;
  insert into chk_out values (1, 'next version keeps the follow-up rule and the switches', bad = 0, i || ' services, ' || bad || ' different, ' || round((extract(epoch from clock_timestamp() - t0) * 1000)::numeric) || ' ms');
  -- 2. another service (not used in 1) with every kind of setting, put on it here
  select a.* into s from clinic_reception.services a join clinic_reception.workspaces ws on ws.id = a.workspace_id and ws.mode = 'live' where a.active and not a.placeholder and a.pricing_service_id is not null
     and not exists (select 1 from clinic_reception.follow_up_rules r where r.service_id = a.id) order by a.id limit 1;
  select id into me from public.admins order by id limit 1; select id into it from clinic_reception.items where workspace_id = s.workspace_id order by id limit 1;
  select id into ep from clinic_reception.external_providers where workspace_id = s.workspace_id order by id limit 1;
  update clinic_reception.services set supplies_included = true, nursing = not s.nursing where id = s.id;
  insert into clinic_reception.service_billing(workspace_id, service_id, item_id, billable, updated_by) values (s.workspace_id, s.id, it, true, me) on conflict do nothing;
  insert into clinic_reception.service_performers(service_id, doctor_key) values (s.id, 'dry-run');
  insert into clinic_reception.service_specialties(service_id, specialty_id) values (s.id, 'dry-run');
  if ep is not null then insert into clinic_reception.provider_cost_list(provider_id, service_id, year, cost) values (ep, s.id, 2099, 1); end if;
  v := s; v.id := gen_random_uuid(); v.version := s.version + 2000; v.active := false; v.created_at := clock_timestamp(); v.supplies_included := false;
  insert into clinic_reception.services select (v).*; select * into w from clinic_reception.services where id = v.id;
  for x in select 2 n, 'supplies included and nursing' chk, w.supplies_included and w.nursing is distinct from s.nursing ok
    union all select 3, 'supply billing', exists (select 1 from clinic_reception.service_billing where service_id = v.id and item_id = it)
    union all select 4, 'who may perform it', exists (select 1 from clinic_reception.service_performers where service_id = v.id and doctor_key = 'dry-run') and exists (select 1 from clinic_reception.service_specialties where service_id = v.id and specialty_id = 'dry-run')
    union all select 5, 'outside provider cost' || case when ep is null then ' (no outside provider to try)' else '' end, ep is null or exists (select 1 from clinic_reception.provider_cost_list where service_id = v.id and year = 2099) loop
    insert into chk_out values (x.n, x.chk, x.ok, s.code);
  end loop;
end $do$;
select n, chk, ok, detail from chk_out order by n;
rollback;
