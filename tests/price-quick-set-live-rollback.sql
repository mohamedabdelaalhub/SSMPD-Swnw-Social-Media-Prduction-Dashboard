-- Live dry run of 20261216100000_price_quick_set («تعديل سعر سريع»). Ends in ROLLBACK: nothing is kept.
-- The migration body runs verbatim (between the body markers), then the checks with THROWAWAY logins (docs/LIVE-TESTS.md):
-- a throwaway super admin, a throwaway reception login and a throwaway financial manager. One real center-list service (an item, no
-- discount) gets current + 1 through the RPC; reception's catalogue is re-synced inside the transaction to show the mirror.
-- Expected: 9 PASS rows (qp_result), 0 FAIL.
begin;
create temp table qp_result(n serial, step text, ok boolean, note text);
-- >>> body >>>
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
-- <<< body <<<
do $$
declare su_u uuid := gen_random_uuid(); rc_u uuid := gen_random_uuid(); fm_u uuid := gen_random_uuid(); su uuid; rc uuid; fm uuid;
        l uuid; sid uuid; sname text; scode text; old numeric; newp numeric; ctx jsonb; r jsonb; nt text; ok boolean; ws uuid; rp numeric; rev0 int;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (su_u, 'authenticated', 'authenticated', 'qp-su-dryrun-' || left(su_u::text, 8) || '@invalid.test', now(), now()),
    (rc_u, 'authenticated', 'authenticated', 'qp-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', now(), now()),
    (fm_u, 'authenticated', 'authenticated', 'qp-fm-dryrun-' || left(fm_u::text, 8) || '@invalid.test', now(), now());
  begin
    insert into public.admins(user_id, email, name, role, active) values (su_u, 'qp-su-dryrun-' || left(su_u::text, 8) || '@invalid.test', 'تجربة سوبر أدمن (rollback)', 'super_admin', true) returning id into su;
  exception when others then insert into qp_result(step, ok, note) values ('00 throwaway super admin', false, sqlerrm); end;
  insert into public.admins(user_id, email, name, role, active) values (rc_u, 'qp-rc-dryrun-' || left(rc_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true) returning id into rc;
  insert into public.admins(user_id, email, name, role, active) values (fm_u, 'qp-fm-dryrun-' || left(fm_u::text, 8) || '@invalid.test', 'تجربة مدير مالي (rollback)', 'financial_manager', true) returning id into fm;

  l := clinic_prices.quick_center_list();
  select s.id, s.name, s.booking_code into sid, sname, scode from clinic_prices.items i join public.pricing_services s on s.id = i.service_id
   where i.list_id = l and s.active and s.booking_enabled and i.discount_percent = 0 and i.discount_amount = 0 and i.fixed_price is not null
     and clinic_prices.quick_current_price(s.id) = i.fixed_price   -- no active offer on it, so today's charge = the center price
   order by s.name limit 1;
  old := clinic_prices.quick_current_price(sid); newp := old + 1;
  select revision into rev0 from clinic_prices.lists where id = l;

  -- reception and financial manager: no context, refused
  foreach ok in array array[true, false] loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', case when ok then rc_u else fm_u end, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', (case when ok then rc_u else fm_u end)::text, true);
    execute 'set local role authenticated';
    ctx := public.price_quick_context();
    begin perform public.price_quick_set(sid, newp, null, 'تجربة'); nt := 'ALLOWED'; exception when others then nt := sqlstate || ' ' || sqlerrm; end;
    execute 'reset role';
    insert into qp_result(step, ok, note) values ('0' || case when ok then '1 reception' else '2 financial manager' end || ': no button (allowed false) and the RPC refuses',
      ctx = '{"allowed": false}'::jsonb and nt like '42501%', nt);
  end loop;

  if su is null then return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su_u::text, true);
  execute 'set local role authenticated';
  ctx := public.price_quick_context();
  begin r := public.price_quick_set(sid, newp, (now() at time zone 'Africa/Cairo')::date, 'تجربة تعديل سعر سريع (rollback)'); nt := null;
  exception when others then r := null; nt := sqlerrm; end;
  execute 'reset role';
  insert into qp_result(step, ok, note) values ('03 super admin: context allowed, lists the service at its current price',
    coalesce((ctx->>'allowed')::boolean, false) and exists (select 1 from jsonb_array_elements(ctx->'services') x where x->>'id' = sid::text and (x->>'price')::numeric = old),
    sname || ' (' || scode || ') ' || old);
  insert into qp_result(step, ok, note) values ('04 super admin sets ' || newp, r is not null and (r->>'new')::numeric = newp and r->>'item' = 'updated', coalesce(nt, r::text));
  insert into qp_result(step, ok, note) values ('05 active center list item = new price, revision +1',
    (select fixed_price from clinic_prices.items where list_id = l and service_id = sid) = newp and (select revision from clinic_prices.lists where id = l) = rev0 + 1, null);
  insert into qp_result(step, ok, note) values ('06 resolve() gives the new price today', clinic_prices.quick_current_price(sid) = newp, null);
  insert into qp_result(step, ok, note) values ('07 audit quick_price with old / new / reason',
    exists (select 1 from clinic_prices.audit where action = 'quick_price' and actor_id = su and (details->>'old')::numeric = old and (details->>'new')::numeric = newp
             and details->>'reason' like 'تجربة%'), null);
  insert into qp_result(step, ok, note) values ('08 contract / reference lists unchanged for that service',
    not exists (select 1 from clinic_prices.items i join clinic_prices.lists x on x.id = i.list_id where i.service_id = sid and x.id <> l and i.fixed_price = newp), null);
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1;
  perform clinic_reception.sync_catalog(ws);
  select price into rp from clinic_reception.services where workspace_id = ws and code = scode and active order by version desc limit 1;
  insert into qp_result(step, ok, note) values ('09 reception catalogue (after its sync) charges the new price', rp = newp, 'reception ' || coalesce(rp::text, 'none'));
end $$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from qp_result order by n;
rollback;
