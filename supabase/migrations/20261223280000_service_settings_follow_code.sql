-- A price change makes a new version (a new row, a new id) of the reception service, and only «خدمة منزلية» moved to it. These stayed on the old
-- version and stopped working: the free follow-ups (follow_up_rules), «شاملة المستلزمات» (services.supplies_included), the per-service supply
-- billing (service_billing), who may perform it (service_performers, service_specialties), the outside provider's cost (provider_cost_list) and
-- the nursing switch (services.nursing). Now a new version starts with the settings of the version it replaces.
-- It does NOT repair settings already lost: docs/ops/2026-12-23-follow-up-rules-on-old-versions.sql lists them (read-only) for the owner.
-- Rollback: supabase/rollbacks/20261223280000_service_settings_follow_code.rollback.sql — live dry-run: tests/service-settings-follow-code-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ declare t text; begin
  if to_regprocedure('clinic_reception.service_settings_carry_rows()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['follow_up_rules', 'service_billing', 'service_performers', 'service_specialties', 'provider_cost_list'] loop
    if to_regclass('clinic_reception.' || t) is null then raise exception 'جدول % مش موجود — راجع القاعدة الحية', t; end if;
  end loop;
end $$;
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
commit;
