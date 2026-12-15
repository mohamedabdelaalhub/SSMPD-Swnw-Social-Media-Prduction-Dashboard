-- PREVIEW (read-only) — new reception service «تركيب محلول غير شامل المستلزمات», «الطوارئ», 150 EGP (owner typed 2026-12-14 via main 9;
-- asked for by reception; supplies are billed separately). Shows the TEMPLATE «تركيب أنبوبة حنجرية (غير شامل المستلزمات)» end to end
-- (pricing row → center price list → live reception service → doctor / nurse fee contracts and scopes), the next free booking code,
-- name collisions, and the fee terms used today on the nearest nursing service «محلول وريدي» (for the owner's fee decision).
begin;   -- reads only: the one write is the session temp table below, dropped by the final ROLLBACK (a read-only transaction refuses CREATE TEMP TABLE AS)
set local statement_timeout = '60s';
create temp table r on commit drop as select 0 n, ''::text k, ''::text v limit 0;
do $$
declare t public.pricing_services%rowtype; nt int; ws uuid; cl clinic_prices.lists%rowtype; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  select count(*) into nt from public.pricing_services s where s.active and s.booking_enabled
     and translate(s.name, 'أإآةى', 'اااهي') like '%انبوب%حنجري%' and translate(coalesce(s.booking_department, ''), 'أإآ', 'ااا') like '%طوارئ%';
  insert into r values (1, 'template rows found (must be 1)', nt::text);
  select * into t from public.pricing_services s where s.active and s.booking_enabled
     and translate(s.name, 'أإآةى', 'اااهي') like '%انبوب%حنجري%' and translate(coalesce(s.booking_department, ''), 'أإآ', 'ااا') like '%طوارئ%' order by s.created_at limit 1;
  insert into r values (2, 'template pricing row', (to_jsonb(t) - 'created_by')::text);
  select * into cl from clinic_prices.lists where status = 'active' and contract_id is null and today between valid_from and valid_to order by valid_from desc limit 1;
  insert into r values (3, 'active center list (name / fallback / discount)', coalesce(cl.name || ' / ' || cl.fallback || ' / ' || cl.discount_percent || '% ' || cl.discount_amount, 'none'));
  insert into r select 4, 'template center-list item', to_jsonb(i)::text from clinic_prices.items i where i.list_id = cl.id and i.service_id = t.id;
  insert into r select 5, 'template in other lists', count(*)::text from clinic_prices.items i where i.service_id = t.id and i.list_id is distinct from cl.id;
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1;
  insert into r select 6, 'template live reception service', jsonb_build_object('code', s.code, 'version', s.version, 'department', s.department, 'price', s.price,
     'minutes', s.minutes, 'nursing', s.nursing, 'requires_device', s.requires_device, 'bom', s.bom, 'is_home', s.is_home)::text
    from clinic_reception.services s where s.workspace_id = ws and s.pricing_service_id = t.id and s.active;
  insert into r select 7, 'template fee contract', jsonb_build_object('doctor', c.doctor_name, 'key', c.doctor_key, 'scope', c.service_scope, 'rate', c.rate, 'basis', c.basis,
     'base_scope', c.base_scope, 'deduction', c.deduction, 'status', c.status, 'to', c.valid_to)::text
    from clinic_finance.doctor_contracts c where c.service_scope = t.booking_code and c.status in ('active', 'pending');
  insert into r select 8, 'template scope rows (providers)', string_agg(p.name, ' · ') from clinic_reception.provider_service_scopes x join clinic_reception.providers p on p.id = x.provider_id
    where x.service_code = t.booking_code;
  insert into r select 9, 'fee contracts on «محلول وريدي» (nurse reference)', s.booking_code || ' ' || s.name || ': ' || count(c.*) || ' contract(s), rates ' || coalesce(string_agg(distinct c.rate::text, '/'), '-')
    from public.pricing_services s left join clinic_finance.doctor_contracts c on c.service_scope = s.booking_code and c.status = 'active'
   where s.active and translate(s.name, 'أإآةى', 'اااهي') like '%محلول%' group by s.booking_code, s.name;
  insert into r select 10, 'name collision (must be empty)', s.booking_code || ' ' || s.name from public.pricing_services s
   where translate(s.name, 'أإآةى', 'اااهي') like '%تركيب محلول%';
  insert into r select 11, 'next free booking code', lpad((max(booking_code::bigint) + 1)::text, 7, '0') from public.pricing_services where booking_code ~ '^[0-9]{7}$';
  insert into r select 12, 'active «التمريض» providers (serve ER services, 20261203010000)', string_agg(p.name, ' · ') from clinic_reception.providers p
   where p.workspace_id = ws and p.active and p.department = 'التمريض';
  insert into r select 13, 'active «الطوارئ» providers', coalesce(string_agg(p.name, ' · '), 'none') from clinic_reception.providers p
   where p.workspace_id = ws and p.active and p.department = 'الطوارئ';
end $$;
select * from r order by n, k;
rollback;
