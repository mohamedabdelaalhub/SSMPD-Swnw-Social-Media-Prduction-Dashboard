-- 2026-12-18 — DEACTIVATE (never delete) the 4 pricing packages an employee made while she believed she was in «وضع التجربة»
-- (الحسابات → التسعير → الباكدجات writes the REAL shared catalogue; public.pricing_packages has no workspace).
-- Live facts from main 10: «ليزر +تنضيف بشره», «for u», «gizele», «SHINNY», created 2026-12-16…18 by one staff account,
-- 3 of them booking_enabled with 1 ACTIVE clinic_reception.package_templates row each in the LIVE workspace; sold 0, offers 0.
-- Run ONLY after the owner's typed word, via main. One transaction; every guard raises and rolls back if live data differs.
-- Saves each touched row (full jsonb) in clinic_finance.ops_practice_pkgs_20261218 first. UNDO is at the bottom.
-- No patient data anywhere. sync_catalog already treats an inactive / not-booking_enabled package's template as inactive,
-- so a later sync keeps them off. The update touches only active / booking_enabled / updated_at (no price / offer trigger fires).

begin;

create table if not exists clinic_finance.ops_practice_pkgs_20261218 (
  kind text not null check (kind in ('pricing_package','package_template')),
  id uuid not null, row_before jsonb not null, saved_at timestamptz not null default now(), primary key (kind, id));

do $$
declare n_pkg int; n_tpl int; n_sold int; n_saved int;
begin
  create temp table t_pkg on commit drop as
    select p.id from public.pricing_packages p
     where p.created_at >= '2026-12-16' and p.created_at < '2026-12-19'
       and btrim(lower(p.name)) in ('ليزر +تنضيف بشره', 'for u', 'gizele', 'shinny');
  select count(*) into n_pkg from t_pkg;
  if n_pkg <> 4 then raise exception 'expected 4 packages, found % — stop, nothing changed', n_pkg; end if;
  if (select count(distinct p.created_by) from public.pricing_packages p join t_pkg using (id)) <> 1 then
    raise exception 'packages are not all from one staff account — stop'; end if;

  create temp table t_tpl on commit drop as
    select t.id from clinic_reception.package_templates t where t.pricing_package_id in (select id from t_pkg) and t.active;
  select count(*) into n_tpl from t_tpl;
  if n_tpl <> 3 then raise exception 'expected 3 active templates, found % — stop', n_tpl; end if;

  select count(*) into n_sold from clinic_reception.packages k
    join clinic_reception.package_templates t on t.id = k.template_id where t.pricing_package_id in (select id from t_pkg);
  if n_sold <> 0 then raise exception 'a package was already sold (%) — stop, ask finance', n_sold; end if;

  insert into clinic_finance.ops_practice_pkgs_20261218(kind, id, row_before)
    select 'pricing_package', p.id, to_jsonb(p) from public.pricing_packages p where p.id in (select id from t_pkg)
    union all
    select 'package_template', t.id, to_jsonb(t) from clinic_reception.package_templates t where t.id in (select id from t_tpl)
  on conflict do nothing;
  get diagnostics n_saved = row_count;
  if n_saved <> 7 then raise exception 'saved % rows, expected 7 (already run?) — stop', n_saved; end if;

  update clinic_reception.package_templates set active = false where id in (select id from t_tpl);
  update public.pricing_packages set active = false, booking_enabled = false, updated_at = now() where id in (select id from t_pkg);
end $$;

-- CHECK (expect 4 rows, all active=false, booking_enabled=false, active_templates=0)
select p.name, p.active, p.booking_enabled,
       (select count(*) from clinic_reception.package_templates t where t.pricing_package_id = p.id and t.active) as active_templates
  from public.pricing_packages p
 where p.id in (select id from clinic_finance.ops_practice_pkgs_20261218 where kind = 'pricing_package')
 order by p.name;

commit;

-- ===================== UNDO (only on the owner's word) =====================
-- begin;
-- update public.pricing_packages p set active = (s.row_before->>'active')::boolean,
--        booking_enabled = (s.row_before->>'booking_enabled')::boolean, updated_at = now()
--   from clinic_finance.ops_practice_pkgs_20261218 s where s.kind = 'pricing_package' and s.id = p.id;
-- update clinic_reception.package_templates t set active = (s.row_before->>'active')::boolean
--   from clinic_finance.ops_practice_pkgs_20261218 s where s.kind = 'package_template' and s.id = t.id;
-- -- (if another active template now holds the same workspace+code, the unique index stops the undo — nothing half-done)
-- commit;
