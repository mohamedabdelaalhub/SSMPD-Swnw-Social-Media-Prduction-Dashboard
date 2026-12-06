-- APPLY (COMMIT) — scripts/sql/hydrafacial-3-masks-service-2026-12-06.apply.sql — run only after the dry-run passed and with the owner's go
begin;
-- «جلسة هيدرافيشال + 3 ماسكات (شامل المستلزمات)» — 800 ج (owner 2026-12-06 via main chat 7: «ضيفها انت»).
-- Copies EVERY setting of «جلسة تنظيف بشرة هيدرافيشال ( شامل المستلزمات)» (499dfef0, booking 0001261, 600) except the name, the price,
-- the booking code (next free 7-digit) and the canonical code (its trigger assigns the next SVC-…). The old service is not touched.
-- Masks: there is NO mask item in the supplies list (public.pricing_supplies) — supplies_used stays as the old one ([]), nothing invented.
-- Doctor: Dr. Kholoud's contracts are per service code; NONE covers 0001261 or the new code — NOT changed here (needs a contract
-- request + review in «عقود الأطباء»). Reception gets the service on its next catalogue sync (checked below inside the transaction).
do $$
declare actor constant uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'; -- the owner
  new_name constant text := 'جلسة هيدرافيشال + 3 ماسكات (شامل المستلزمات)'; new_price constant numeric := 800;
  o public.pricing_services%rowtype; n public.pricing_services%rowtype; code text; o_before jsonb; ws uuid; seen boolean;
begin
  select * into o from public.pricing_services where id = '499dfef0-d688-4be4-a107-e1a4fcea4106';
  if o.id is null or not o.active or o.booking_code <> '0001261' or o.base_price <> 600 then raise exception 'الخدمة الأصلية 499dfef0 اتغيّرت — راجع'; end if;
  if exists (select 1 from public.pricing_services where btrim(name) = new_name) then raise exception 'الخدمة موجودة قبل كده'; end if;
  o_before := to_jsonb(o);
  select lpad((max(booking_code::bigint) + 1)::text, 7, '0') into code from public.pricing_services where booking_code ~ '^[0-9]{7}$';
  insert into public.pricing_services
  select * from jsonb_populate_record(null::public.pricing_services, to_jsonb(o) || jsonb_build_object(
    'id', gen_random_uuid(), 'name', new_name, 'base_price', new_price, 'booking_code', code, 'canonical_code', 'pending',
    'created_by', actor, 'created_at', now(), 'updated_at', now()))
  returning * into n;
  raise notice 'new service % booking % canonical %', n.id, n.booking_code, n.canonical_code;
  -- checks
  if n.booking_code !~ '^[0-9]{7}$' or n.canonical_code !~ '^SVC-[0-9]{7}$' or n.canonical_code = o.canonical_code then raise exception 'الكود ما اتولّدش صح'; end if;
  if n.base_price <> 800 or not n.active or not n.booking_enabled or n.category is distinct from o.category or n.booking_department is distinct from o.booking_department
     or n.booking_minutes is distinct from o.booking_minutes or n.booking_requires_device <> o.booking_requires_device or n.supplies_used <> o.supplies_used
     or n.profit_margin_percent <> o.profit_margin_percent or n.canonical_unit <> o.canonical_unit then raise exception 'الإعدادات مش زي الخدمة الأصلية'; end if;
  if (select to_jsonb(x) from public.pricing_services x where x.id = o.id) <> o_before then raise exception 'الخدمة القديمة اتغيّرت!'; end if;
  -- reception catalogue (live workspace): the sync the reception screen runs on load
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1;
  perform clinic_reception.sync_catalog(ws);
  select exists (select 1 from clinic_reception.services x where x.workspace_id = ws
                   and (to_jsonb(x)->>'code' in (n.booking_code, n.canonical_code) or to_jsonb(x)->>'pricing_service_id' = n.id::text)) into seen;
  if not seen then raise exception 'الخدمة ما ظهرتش في كتالوج الاستقبال بعد المزامنة'; end if;
  raise notice 'OK: % — % ج — حجز % — % — ظاهرة في الاستقبال', n.name, n.base_price, n.booking_code, n.canonical_code;
end $$;
select id, name, base_price, booking_code, canonical_code, category, booking_department, booking_minutes, booking_enabled, supplies_used
  from public.pricing_services where name like '%هيدرافيشال%' order by created_at;
commit;
