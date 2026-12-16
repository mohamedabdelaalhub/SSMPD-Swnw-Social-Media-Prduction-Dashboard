-- «تعديل سعر سريع» (owner 2026-12-16 via main 9: «اعمل زرار «تعديل سعر سريع»» — changing one center price needed a new list version
-- and a second person's approval). SUPER ADMIN ONLY, enforced here (the screen shows the button only when the context says allowed).
--   public.price_quick_context()  → {allowed:false} for anyone else; for a super admin: the active center list, every active
--                                    pricing service with its CURRENT center price (clinic_prices.resolve), and the last 30 changes.
--   public.price_quick_set(p_service, p_price, p_from, p_reason) → sets the CENTER price now, in one transaction:
--     * clinic_prices.items of the ONE active center list (list_kind 'center', no contract, status 'active'): fixed_price = the new
--       price (the item is added when the service had none — it was priced by the list's fallback). A line with a list discount is
--       refused (the shown price would not be the entered one).
--     * public.pricing_services.base_price = the new price only when that IS the selling price (no supplies, margin 0); otherwise
--       base_price is kept (the center list item decides the price) and the result says so.
--     * the list's revision + 1 (open screens refresh). Reception: clinic_reception.services follows by itself — every write to
--       clinic_prices / pricing_services bumps clinic_reception.catalog_input_epoch, and the next «تشغيل اليوم» load runs
--       sync_catalog, which makes a new service version at the resolved price. Orders already placed keep their price (snapshot).
--     * clinic_prices.audit action 'quick_price' {service, name, old, new, reason, from, item: updated|added, base_updated}.
--     p_from: null or today (Cairo) only — a future date is refused («لتاريخ بعدين اعمل نسخة قائمة جديدة»): items have no date.
--     After the change the result also gives charged_today (clinic_prices.resolve): an active offer list can still price it lower.
--   NOT touched: contract lists, syndicate lists, the reference list, drafts, other services.
-- Rollback: supabase/rollbacks/20261216100000_price_quick_set.rollback.sql (drops the two functions; prices already changed stay —
-- each change is in clinic_prices.audit with its old price). Live dry-run: tests/price-quick-set-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_prices.resolve(uuid,numeric,date,uuid)') is null or to_regclass('clinic_prices.audit') is null then
    raise exception 'clinic_prices.resolve / audit مش موجودين'; end if;
  if to_regprocedure('public.price_quick_set(uuid,numeric,date,text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_prices.quick_center_list() returns uuid
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare n int; l uuid;
begin
  select count(*), min(id::text)::uuid into n, l from clinic_prices.lists
   where list_kind = 'center' and contract_id is null and status = 'active' and deleted_at is null;
  if n <> 1 then raise exception 'لازم قائمة أسعار مركز نشطة واحدة بالظبط (لقيت %)', n; end if;
  return l;
end $$;
revoke all on function clinic_prices.quick_center_list() from public, anon, authenticated;

-- the current center price of a service (what reception would charge today, before supplies of a non-fixed line)
create function clinic_prices.quick_current_price(p_service uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select (clinic_prices.resolve(s.id, s.base_price, (now() at time zone 'Africa/Cairo')::date)->>'price')::numeric
    from public.pricing_services s where s.id = p_service
$$;
revoke all on function clinic_prices.quick_current_price(uuid) from public, anon, authenticated;

create function public.price_quick_context() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare l uuid;
begin
  if public.my_admin_id() is null or not coalesce(public.is_super(), false) then return jsonb_build_object('allowed', false); end if;
  l := clinic_prices.quick_center_list();
  return jsonb_build_object('allowed', true, 'list_id', l, 'list_name', (select name from clinic_prices.lists where id = l),
    'today', (now() at time zone 'Africa/Cairo')::date,
    'services', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'code', s.booking_code, 'category', s.category,
                 'price', clinic_prices.quick_current_price(s.id),
                 'discounted', exists (select 1 from clinic_prices.items i where i.list_id = l and i.service_id = s.id and (i.discount_percent > 0 or i.discount_amount > 0)))
                 order by s.category, s.name) from public.pricing_services s where s.active), '[]'::jsonb),
    'history', coalesce((select jsonb_agg(jsonb_build_object('at', to_jsonb(a)->>'created_at', 'by', (select name from public.admins where id = a.actor_id),
                 'service', a.details->>'name', 'old', (a.details->>'old')::numeric, 'new', (a.details->>'new')::numeric, 'reason', a.details->>'reason')
                 order by a.id desc)
       from (select * from clinic_prices.audit where action = 'quick_price' order by id desc limit 30) a), '[]'::jsonb));
end $$;
revoke all on function public.price_quick_context() from public, anon;
grant execute on function public.price_quick_context() to authenticated;

create function public.price_quick_set(p_service uuid, p_price numeric, p_from date default null, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); today date := (now() at time zone 'Africa/Cairo')::date; l uuid; s public.pricing_services%rowtype;
        it clinic_prices.items%rowtype; old numeric; newp numeric; how text; base_upd boolean := false; why text := left(btrim(coalesce(p_reason, '')), 300); after numeric;
begin
  if me is null or not coalesce(public.is_super(), false) then
    raise exception 'تعديل السعر السريع للسوبر أدمن بس' using errcode = '42501'; end if;
  if p_price is null or p_price::text in ('NaN', 'Infinity') or p_price <= 0 or p_price > 1000000 then raise exception 'اكتب سعر صحيح أكبر من صفر'; end if;
  newp := round(p_price, 2);
  if p_from is not null and p_from <> today then
    raise exception 'التعديل السريع بيشتغل من النهارده بس — لتاريخ بعدين اعمل نسخة قائمة جديدة'; end if;
  l := clinic_prices.quick_center_list();
  perform 1 from clinic_prices.lists where id = l for update;
  select * into s from public.pricing_services where id = p_service and active for update;
  if not found then raise exception 'اختار الخدمة من القايمة'; end if;
  select * into it from clinic_prices.items where list_id = l and service_id = s.id for update;
  if it.id is not null and (it.discount_percent > 0 or it.discount_amount > 0) then
    raise exception 'الخدمة عليها خصم في قائمة المركز — عدّلها من القائمة نفسها'; end if;
  old := clinic_prices.quick_current_price(s.id);
  if old = newp then raise exception 'السعر الجديد زي الحالي (%)', newp; end if;
  if it.id is null then
    insert into clinic_prices.items(list_id, service_id, fixed_price, notes) values (l, s.id, newp, 'تعديل سعر سريع ' || today);
    how := 'added';
  else
    update clinic_prices.items set fixed_price = newp where id = it.id;
    how := 'updated';
  end if;
  if coalesce(jsonb_array_length(s.supplies_used), 0) = 0 and coalesce(s.profit_margin_percent, 0) = 0 then
    update public.pricing_services set base_price = newp where id = s.id;
    base_upd := true;
  end if;
  update clinic_prices.lists set revision = revision + 1 where id = l;
  -- what reception charges today after the change (an active OFFER list can still price it lower: reported, not refused)
  after := clinic_prices.quick_current_price(s.id);
  insert into clinic_prices.audit(actor_id, action, list_id, details)
    values (me, 'quick_price', l, jsonb_build_object('service_id', s.id, 'name', s.name, 'code', s.booking_code, 'old', old, 'new', newp,
            'reason', why, 'from', today, 'item', how, 'base_updated', base_upd, 'charged_today', after));
  return jsonb_build_object('service_id', s.id, 'name', s.name, 'old', old, 'new', newp, 'item', how, 'base_updated', base_upd, 'list_id', l,
                            'charged_today', after, 'offer_active', after is distinct from newp);
end $$;
revoke all on function public.price_quick_set(uuid, numeric, date, text) from public, anon;
grant execute on function public.price_quick_set(uuid, numeric, date, text) to authenticated;

notify pgrst, 'reload schema';
commit;
