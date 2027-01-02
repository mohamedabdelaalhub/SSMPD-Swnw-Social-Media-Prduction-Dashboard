-- live dry-run of 20270103100000_nurse_waste_entry: everything is undone at the end. Invented people and items in a real store; no real person is signed in.
-- The rows below say only right or wrong, never a name or a live figure.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f';

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_reception.nurse_waste_entries') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.nursing_stores(text, jsonb)') is null then raise exception 'يلزم تطبيق شاشات المخازن لرئيس التمريض (20261227190000) أولًا'; end if;
  if to_regprocedure('clinic_reception.performer_locations(uuid, jsonb)') is null or not exists (select 1 from pg_proc x where x.pronamespace = 'public'::regnamespace and x.proname = 'inventory_allocate_at')
     or to_regprocedure('clinic_finance.post_waste()') is null or to_regprocedure('clinic_finance.post_inventory_usage()') is null or to_regprocedure('clinic_finance.lock_day()') is null
     or to_regprocedure('public.write_branch_id()') is null or to_regprocedure('public.branch_read_ids()') is null
    then raise exception 'مكونات المخزون أو الحسابات غير موجودة'; end if;
  -- the row of «تسجيل هالك» and its entry are repeated and reversed here: they must still be the ones this file was written on
  if (select md5(x.prosrc) from pg_proc x where x.oid = to_regprocedure('clinic_finance.post_waste()')) is distinct from '0dae92aa7c44a3ae8814fe976cf6a536' then raise exception 'نص post_waste مختلف عن المتوقع'; end if;
  if (select md5(x.prosrc) from pg_proc x where x.oid = to_regprocedure('clinic_finance.stock_consume_base(uuid,uuid,numeric,text,text,text,text,uuid)')) is distinct from 'a7437dc1eb2f5b0d6c402944a4e4b6f7' then raise exception 'نص stock_consume_base مختلف عن المتوقع'; end if;
end $$;

create table clinic_reception.nurse_waste_entries(
  id uuid primary key default gen_random_uuid(),
  token uuid not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  location_id uuid not null references public.inventory_locations(id), item_id uuid not null references public.inventory_items(id),
  lot_id uuid references public.inventory_lots(id),                    -- null = the nearest expiry first, as «تسجيل هالك» does
  quantity numeric(14,3) not null check (quantity > 0),
  reason text not null check (reason in ('broken', 'opened', 'expired', 'other')), note text not null default '' check (length(note) <= 250),
  status text not null default 'new' check (status in ('new', 'seen', 'wrong')),
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  returned_quantity numeric(14,3) not null default 0 check (returned_quantity >= 0 and returned_quantity <= quantity),
  unique (created_by, token),
  check ((status = 'new') = (reviewed_by is null) and (status = 'wrong') = (returned_quantity > 0) and (status <> 'wrong' or length(review_note) >= 3)));
create index nurse_waste_entries_waiting on clinic_reception.nurse_waste_entries(created_at) where status = 'new';
create index nurse_waste_entries_day on clinic_reception.nurse_waste_entries(created_at);
alter table clinic_reception.nurse_waste_entries enable row level security;
revoke all on clinic_reception.nurse_waste_entries from public, anon, authenticated;

-- the stores the signed-in person may record waste from: of the branch the person works in now, and no other
create function clinic_reception.nurse_waste_stores() returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ws uuid; here uuid := public.write_branch_id(); mine uuid[] := '{}';
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' and coalesce((select s.live_enabled from clinic_reception.settings s where s.id), false);
  if ws is not null then
    select coalesce(array_agg(l.inventory_location_id), '{}') into mine
      from jsonb_array_elements(clinic_reception.performer_locations(ws, clinic_reception.performer_scope(ws))) x join clinic_reception.locations l on l.id = (x->>'id')::uuid
     where l.inventory_location_id is not null;
  end if;
  return (select coalesce(array_agg(l.id), '{}') from public.inventory_locations l
           where l.active and l.branch_id = here
             and (l.id = any(mine) or public.inventory_location_can(l.id, 'receive') or public.inventory_location_can(l.id, 'manage')));
end $$;
revoke all on function clinic_reception.nurse_waste_stores() from public, anon, authenticated;

create function clinic_reception.nurse_waste_reason(p_reason text, p_note text) returns text language sql immutable set search_path = pg_catalog as $$
  select concat_ws(' — ', case p_reason when 'broken' then 'تمزق أو كسر' when 'opened' then 'فُتح ولم يُستخدم' when 'expired' then 'انتهاء الصلاحية' end, nullif(btrim(p_note), ''))
$$;
revoke all on function clinic_reception.nurse_waste_reason(text, text) from public, anon, authenticated;

create function clinic_reception.nurse_waste_row(e clinic_reception.nurse_waste_entries) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', e.id, 'at', e.created_at, 'item', i.name, 'unit', i.base_unit, 'quantity', e.quantity, 'store', l.name, 'lot', nullif(btrim(t.lot_number), ''),
      'reason', clinic_reception.nurse_waste_reason(e.reason, e.note), 'who', clinic_reception.stores_name(e.created_by), 'status', e.status,
      'review_note', e.review_note, 'reviewed_at', e.reviewed_at, 'reviewer', clinic_reception.stores_name(e.reviewed_by), 'returned', e.returned_quantity)
    from public.inventory_items i join public.inventory_locations l on l.id = e.location_id left join public.inventory_lots t on t.id = e.lot_id where i.id = e.item_id
$$;
revoke all on function clinic_reception.nurse_waste_row(clinic_reception.nurse_waste_entries) from public, anon, authenticated;

create function clinic_reception.nurse_waste_clean_reversal() returns boolean language sql immutable set search_path = pg_catalog as $$ select true $$;
revoke all on function clinic_reception.nurse_waste_clean_reversal() from public, anon, authenticated;

create function public.nurse_waste(p_action text, p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid := public.my_admin_id(); head boolean; e clinic_reception.nurse_waste_entries%rowtype; stores uuid[]; br uuid[]; a record; it public.inventory_items%rowtype;
  tok uuid; loc uuid; item uuid; lot uuid; q numeric; lft numeric; take numeric; kind text; why text; d1 date; d2 date; t1 timestamptz; t2 timestamptz;
  today date := (now() at time zone 'Africa/Cairo')::date; clean boolean; mv uuid; was record;
begin
  head := public.has_role('head_nursing');
  p := coalesce(p, '{}');

  if p_action in ('context', 'save') then
    if me is null or not (head or public.has_role('nursing')) then raise exception 'تسجيل هالك القسم متاح للتمريض فقط' using errcode = '42501'; end if;
  elsif p_action = 'list' then
    if me is null or not (head or public.has_role('general_manager') or public.has_role('super_admin')) then raise exception 'عرض هالك التمريض لرئيس التمريض والإدارة' using errcode = '42501'; end if;
  elsif p_action in ('seen', 'wrong') then
    if me is null or not head then raise exception 'مراجعة الهالك متاحة لرئيس التمريض فقط' using errcode = '42501'; end if;
  else raise exception 'إجراء غير معروف'; end if;

  if p_action = 'context' then
    stores := clinic_reception.nurse_waste_stores();
    return (
      with b as (select m.location_id, m.item_id, m.lot_id, sum(m.quantity_delta) n from public.inventory_movements m
                  where m.location_id = any(stores) group by 1, 2, 3 having sum(m.quantity_delta) > 0),
      shelf as (select b.location_id, b.item_id, i.name, i.base_unit, sum(b.n) n,
                  coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'lot', nullif(btrim(t.lot_number), ''), 'expiry', t.expiry_date, 'expired', coalesce(t.expiry_date < today, false), 'quantity', b.n)
                    order by t.expiry_date nulls last, t.id) filter (where t.id is not null), '[]') lots
                  from b join public.inventory_items i on i.id = b.item_id and i.active left join public.inventory_lots t on t.id = b.lot_id group by 1, 2, 3, 4)
      select jsonb_build_object('today', today,
        'stores', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'items', coalesce((select jsonb_agg(jsonb_build_object('id', s.item_id, 'name', s.name, 'unit', s.base_unit,
            'quantity', s.n, 'lots', s.lots) order by s.name) from shelf s where s.location_id = l.id), '[]')) order by (l.name ~ 'أدوية'), l.name) from public.inventory_locations l where l.id = any(stores)), '[]'),
        'mine', coalesce((select jsonb_agg(clinic_reception.nurse_waste_row(z) order by z.created_at desc) from (select x.* from clinic_reception.nurse_waste_entries x join public.inventory_locations l on l.id = x.location_id and l.branch_id = public.write_branch_id() where x.created_by = me order by x.created_at desc limit 20) z), '[]')));
  end if;

  if p_action = 'list' then
    begin d1 := coalesce(nullif(p->>'from', '')::date, today); d2 := coalesce(nullif(p->>'to', '')::date, d1); exception when others then raise exception 'يرجى مراجعة التاريخ'; end;
    if d1 > d2 or d2 - d1 > 92 then raise exception 'الحد الأقصى للفترة 3 شهور'; end if;
    t1 := d1::timestamp at time zone 'Africa/Cairo'; t2 := (d2 + 1)::timestamp at time zone 'Africa/Cairo'; br := public.branch_read_ids();
    return (
      with x as (select z as entry, z.created_at, z.status from clinic_reception.nurse_waste_entries z join public.inventory_locations l on l.id = z.location_id and (br is null or l.branch_id = any(br)))
      select jsonb_build_object('can_review', head,
        'waiting', coalesce((select jsonb_agg(clinic_reception.nurse_waste_row(x.entry) order by x.created_at desc) from x where x.status = 'new'), '[]'),
        'rows', coalesce((select jsonb_agg(clinic_reception.nurse_waste_row(x.entry) order by x.created_at desc) from x where x.created_at >= t1 and x.created_at < t2), '[]')));
  end if;

  if p_action = 'save' then
    begin
      tok := nullif(p->>'token', '')::uuid; loc := nullif(p->>'store', '')::uuid; item := nullif(p->>'item', '')::uuid; lot := nullif(p->>'lot', '')::uuid; q := nullif(p->>'quantity', '')::numeric;
    exception when others then raise exception 'يرجى مراجعة الصنف والكمية'; end;
    kind := p->>'reason'; why := btrim(coalesce(p->>'note', ''));
    if tok is null or loc is null or item is null then raise exception 'يرجى اختيار المخزن والصنف'; end if;
    if q is null or q::text in ('NaN', 'Infinity', '-Infinity') or q <= 0 or q > 1000000 or q <> round(q, 3) then raise exception 'يجب أن تكون الكمية أكبر من صفر'; end if;
    if kind is null or kind not in ('broken', 'opened', 'expired', 'other') then raise exception 'يرجى اختيار السبب'; end if;
    if length(why) > 250 then raise exception 'الحد الأقصى للملاحظة 250 حرفًا'; end if;
    if kind = 'other' and length(why) < 3 then raise exception 'يرجى كتابة السبب في الملاحظة'; end if;
    perform clinic_finance.lock_day();
    perform pg_advisory_xact_lock(hashtextextended('nurse_waste:' || me::text || tok::text, 0));
    select * into e from clinic_reception.nurse_waste_entries x where x.created_by = me and x.token = tok;
    if found then
      if (e.location_id, e.item_id, e.quantity, e.reason, e.note) is distinct from (loc, item, q, kind, why) or e.lot_id is distinct from lot then raise exception 'تم تسجيل هذا الطلب من قبل ببيانات مختلفة. يرجى إعادة فتح الشاشة'; end if;
      return clinic_reception.nurse_waste_row(e);
    end if;
    if not (loc = any(clinic_reception.nurse_waste_stores())) then raise exception 'هذا المخزن ليس من مخازن قسمك' using errcode = '42501'; end if;
    if lot is not null and not exists (select 1 from public.inventory_lots t where t.id = lot and t.item_id = item) then raise exception 'هذه التشغيلة لا تخص الصنف المختار'; end if;
    insert into clinic_reception.nurse_waste_entries(token, created_by, location_id, item_id, lot_id, quantity, reason, note) values (tok, me, loc, item, lot, q, kind, why) returning * into e;
    select * into it from public.inventory_items i where i.id = item and i.active for update;
    perform set_config('clinic_finance.entry_branch', (select l.branch_id::text from public.inventory_locations l where l.id = loc), true);
    -- the same row clinic_finance.stock_consume_base writes for waste; only the link to this entry is added
    for a in select * from public.inventory_allocate_at(loc, item, q, true, lot) loop
      insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, unit_sale_price, margin_percent, profit_amount, patient_invoice_ref, payment_method, note, created_by, reference_type, reference_id)
        values (item, loc, a.lot_id, case when kind = 'expired' then 'expired' else 'waste' end, -a.qty, a.unit_cost, 0, it.markup_percent, -round(a.unit_cost * a.qty, 2), '', '',
                clinic_reception.nurse_waste_reason(kind, why), me, 'nurse_waste', e.id);
    end loop;
    perform set_config('clinic_finance.entry_branch', '', true);
    return clinic_reception.nurse_waste_row(e);
  end if;

  -- seen / wrong
  perform clinic_finance.lock_day();
  br := public.branch_read_ids();
  begin select x.* into e from clinic_reception.nurse_waste_entries x join public.inventory_locations l on l.id = x.location_id and (br is null or l.branch_id = any(br))
         where x.id = nullif(p->>'id', '')::uuid for update of x;
  exception when invalid_text_representation then e := null; end;
  if e.id is null then raise exception 'هذا الهالك غير موجود في فرعك'; end if;
  if p_action = 'seen' then
    if e.status = 'wrong' then raise exception 'تم تسجيل هذا الهالك «غير صحيح» من قبل'; end if;
    if e.status = 'new' then update clinic_reception.nurse_waste_entries x set status = 'seen', reviewed_by = me, reviewed_at = now() where x.id = e.id returning * into e; end if;
    return clinic_reception.nurse_waste_row(e);
  end if;
  if e.status = 'wrong' then return clinic_reception.nurse_waste_row(e); end if;       -- pressed twice: the stock came back once
  why := btrim(coalesce(p->>'reason', ''));
  if length(why) not between 3 and 250 then raise exception 'يرجى كتابة السبب'; end if;
  begin q := coalesce(nullif(p->>'quantity', '')::numeric, e.quantity); exception when others then raise exception 'يرجى مراجعة الكمية'; end;
  if q::text in ('NaN', 'Infinity', '-Infinity') or q <= 0 or q <> round(q, 3) then raise exception 'يجب أن تكون الكمية أكبر من صفر'; end if;
  if q > e.quantity then raise exception 'الكمية المرتجعة أكبر من الكمية المسجلة'; end if;
  perform 1 from public.inventory_items i where i.id = e.item_id for update;
  lft := q; clean := clinic_reception.nurse_waste_clean_reversal();
  perform set_config('clinic_finance.entry_branch', (select l.branch_id::text from public.inventory_locations l where l.id = e.location_id), true);
  for a in select m.* from public.inventory_movements m left join public.inventory_lots t on t.id = m.lot_id where m.reference_type = 'nurse_waste' and m.reference_id = e.id and m.movement_type in ('waste', 'expired')
      order by t.expiry_date desc nulls first, m.lot_id desc nulls first, m.id loop      -- a part goes back to the batch taken last
    exit when lft <= 0; take := least(lft, -a.quantity_delta); lft := lft - take;
    insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, margin_percent, note, created_by, reference_type, reference_id)
      values (a.item_id, a.location_id, a.lot_id, case when clean then 'return' else 'count_adjustment' end, take, a.unit_cost, a.margin_percent, 'إلغاء هالك غير صحيح: ' || why, me, 'nurse_waste_return', e.id) returning id into mv;
    if clean then
      select x.event_no, (select sum(l.debit) from clinic_finance.lines l where l.entry_id = x.id) amount into was from clinic_finance.entries x where x.source = 'inventory_waste' and x.source_id = a.id;
      if was.amount > 0 and round(take * a.unit_cost, 2) > 0 then
        perform clinic_finance.post('inventory_waste_return', mv, 'عكس قيد هالك رقم ' || was.event_no || ' — ' || why, null, '1131', '5217', least(round(take * a.unit_cost, 2), was.amount)); end if;
    end if;
  end loop;
  perform set_config('clinic_finance.entry_branch', '', true);
  if lft > 0 then raise exception 'حركة الهالك الأصلية غير مكتملة'; end if;
  update clinic_reception.nurse_waste_entries x set status = 'wrong', reviewed_by = me, reviewed_at = now(), review_note = why, returned_quantity = q where x.id = e.id returning * into e;
  return clinic_reception.nurse_waste_row(e);
end $$;
revoke all on function public.nurse_waste(text, jsonb) from public, anon;
grant execute on function public.nurse_waste(text, jsonb) to authenticated;

-- the returned quantity is not a use and not a hand-back
do $p$ declare h text; d text; begin
  select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])');
  if h is distinct from 'ca978c5f4f326fe4ac14ee0c92173e3c' then raise exception 'نص stores_ops مختلف عن المتوقع (md5 %)', h; end if;
  d := pg_get_functiondef('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])'::regprocedure);
  execute replace(d, $t$not in ('supplier_return', 'asset_classification')$t$, $t$not in ('supplier_return', 'asset_classification', 'nurse_waste_return')$t$);
  select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])');
  if h is distinct from '18c9b257fee599c1236b2b997bf4861b' then raise exception 'نص stores_ops بعد التعديل مختلف عن المتوقع (md5 %)', h; end if;
end $p$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

create temp table _w(k text primary key, a uuid default gen_random_uuid(), u uuid default gen_random_uuid(), role text) on commit drop;
insert into _w(k, role) values ('head', 'head_nursing'), ('nurse', 'nursing'), ('nurse2', 'nursing'), ('assistant', 'doctor_assistant'), ('owner', 'super_admin'), ('general', 'general_manager'), ('desk', 'reception'), ('accountant', 'accountant'), ('off', 'nursing');
-- the server wants an auth.users row behind every admin. The people are made with the triggers off (no contract, no notice for an invented nurse); everything after runs with them on.
set local session_replication_role = replica;
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', k || '-' || left(a::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'تجربة ' || k || ' (rollback)', k || '-' || left(a::text, 8) || '@invalid.test', role, k <> 'off' from _w;
set local session_replication_role = origin;
-- a second, invented branch: «nurse2» works there and nowhere else, the others have no branch of their own and so belong to the default one
create temp table _b(k text primary key, id uuid) on commit drop;
do $b$
declare b uuid; l uuid; d uuid := public.default_branch_id();
begin
  insert into public.inventory_branches(name) values ('فرع تجربة rollback ' || left(gen_random_uuid()::text, 8)) returning id into b;
  if exists (select 1 from pg_attribute where attrelid = 'public.branch_settings'::regclass and attname = 'entity_id' and not attisdropped) then
    execute 'insert into public.branch_settings(branch_id, sort, entity_id) select $1, 95, s.entity_id from public.branch_settings s where s.branch_id = $2' using b, d;
  else insert into public.branch_settings(branch_id, sort) values (b, 95); end if;
  insert into public.inventory_locations(name, kind, active, branch_id) values ('مخزن تجربة rollback', 'substore', true, b) returning id into l;
  delete from public.admin_branches where admin_id in (select a from _w);
  insert into public.admin_branches(admin_id, branch_id) select a, b from _w where k = 'nurse2';
  insert into public.inventory_location_staff(location_id, admin_id, responsibility) select l, a, 'receiver' from _w where k in ('nurse', 'nurse2');
  insert into _b values ('home', d), ('second', b), ('store', l);
end $b$;
create function pg_temp.w(p_k text) returns uuid language sql as $$ select a from _w where k = p_k $$;
create function pg_temp.act(p_k text) returns void language plpgsql as $$
declare x uuid;
begin
  select u into x from _w where k = p_k;
  perform set_config('request.jwt.claims', case when x is null then '' else jsonb_build_object('sub', x, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(x::text, ''), true);
end $$;
create function pg_temp.call(p_k text, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.act(p_k);
  begin v := public.nurse_waste(p_action, p); exception when others then v := jsonb_build_object('error', sqlerrm, 'state', sqlstate); end;
  perform pg_temp.act(null); return v;
end $$;
create function pg_temp.posted(p_entry text, p_type text) returns text language sql as $$
  select coalesce(string_agg(e.source || ' ' || l.account || ' ' || (l.debit - l.credit)::numeric(14,2), ', ' order by l.debit desc), '') from public.inventory_movements m
    join clinic_finance.entries e on e.source_id = m.id join clinic_finance.lines l on l.entry_id = e.id where m.reference_type = p_type and m.reference_id = p_entry::uuid
$$;

do $t$
declare v jsonb; x jsonb; r record; it uuid; loc uuid; l1 uuid; tok uuid := gen_random_uuid(); d date := (now() at time zone 'Africa/Cairo')::date; e text; base jsonb; sb uuid := (select id from _b where k = 'store'); b2 uuid := (select id from _b where k = 'second'); home uuid := (select id from _b where k = 'home');
begin
  insert into _r select 1, not (pg_temp.call(k, 'context') ? 'error'), 'opens the entry: ' || k from _w where k in ('nurse', 'head');
  insert into _r select 2, pg_temp.call(k, 'context')->>'state' = '42501' and pg_temp.call(k, 'save')->>'state' = '42501', 'no entry: ' || k from _w where k in ('assistant', 'owner', 'general', 'desk', 'accountant', 'off');
  insert into _r select 3, (pg_temp.call(k, 'list')->>'state' is not distinct from case when k in ('head', 'owner', 'general') then null else '42501' end) and (k = 'head' or pg_temp.call(k, 'seen')->>'state' = '42501' and pg_temp.call(k, 'wrong')->>'state' = '42501'), 'list and review: ' || k from _w;

  x := pg_temp.call('nurse', 'context'); loc := (x#>>'{stores,0,id}')::uuid;
  if loc is null then raise exception 'the invented nurse has no store'; end if;
  insert into _r select 4, not exists (select 1 from jsonb_array_elements(x->'stores') z where not exists (select 1 from public.inventory_locations l where l.id = (z->>'id')::uuid and l.active and l.branch_id = home)), 'only active stores of the branch she works in, and not the central store';
  insert into public.inventory_items(name, category, base_unit, created_by) values ('هالك تجربة rollback', 'عام', 'قطعة', pg_temp.w('owner')) returning id into it;
  insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (it, 'RB-1', d + 9, 10, 2.5, pg_temp.w('owner')) returning id into l1;
  perform pg_temp.act('owner');
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (it, loc, l1, 'opening_balance', 10, 2.5, 'import', 'تجربة (rollback)', pg_temp.w('owner'));

  base := jsonb_build_object('token', tok, 'store', loc, 'item', it, 'lot', l1, 'quantity', 4, 'reason', 'broken', 'note', 'سبب تجربة');
  v := pg_temp.call('nurse', 'save', base); e := v->>'id';
  if e is null then raise exception 'save: %', v->>'error'; end if;
  insert into _r values (5, v->>'status' = 'new' and public.inventory_location_balance(loc, it) = 6, 'the stock went down at once');
  insert into _r values (6, pg_temp.call('nurse', 'save', base)->>'id' = e and public.inventory_location_balance(loc, it) = 6, 'the same token twice: once');
  insert into _r values (7, pg_temp.call('nurse', 'save', base || jsonb_build_object('token', gen_random_uuid(), 'quantity', 7)) ? 'error' and public.inventory_location_balance(loc, it) = 6, 'more than the shelf: refused, nothing moved');
  insert into _r values (8, pg_temp.posted(e, 'nurse_waste') = 'inventory_waste 5217 10.00, inventory_waste 1131 -10.00', 'posts what «تسجيل هالك» posts: 5217 / 1131');
  -- the keeper's own window, on the same item
  perform pg_temp.act('owner'); perform public.inventory_consume_at(loc, it, 1, 'waste', 'سبب تجربة', '', '', l1);
  insert into _r select 9, count(distinct (movement_type, unit_cost, unit_sale_price, margin_percent, round(profit_amount / quantity_delta, 2), patient_invoice_ref, payment_method)) = 1, 'the same kind of row as «تسجيل هالك»' from public.inventory_movements where item_id = it and movement_type = 'waste';

  x := pg_temp.call('head', 'list', jsonb_build_object('from', d, 'to', d));
  insert into _r values (10, (x->>'can_review')::boolean and exists (select 1 from jsonb_array_elements(x->'waiting') z where z->>'id' = e), 'the head nurse sees it waiting');
  insert into _r values (11, pg_temp.call('head', 'wrong', jsonb_build_object('id', e)) ? 'error' and pg_temp.call('head', 'wrong', jsonb_build_object('id', e, 'reason', 'مش هالك', 'quantity', 5)) ? 'error' and public.inventory_location_balance(loc, it) = 5, '«غير صحيح» needs a reason and never more than was recorded');
  v := pg_temp.call('head', 'wrong', jsonb_build_object('id', e, 'reason', 'مش هالك')); x := pg_temp.call('head', 'wrong', jsonb_build_object('id', e, 'reason', 'مش هالك'));
  insert into _r values (12, v->>'status' = 'wrong' and x->>'status' = 'wrong' and public.inventory_location_balance(loc, it) = 9 and (select count(*) from public.inventory_movements where reference_id = e::uuid) = 2, '«غير صحيح» brings it back once, and both movements stay');
  insert into _r select 13, clinic_reception.nurse_waste_clean_reversal() and pg_temp.posted(e, 'nurse_waste_return') = 'inventory_waste_return 1131 10.00, inventory_waste_return 5217 -10.00'
    and (select count(*) = 1 and bool_and(x.description like '%رقم ' || (select o.event_no from clinic_finance.entries o join public.inventory_movements m on m.id = o.source_id where m.reference_type = 'nurse_waste' and m.reference_id = e::uuid) || ' %')
           from clinic_finance.entries x join public.inventory_movements m on m.id = x.source_id where m.reference_type = 'nurse_waste_return' and m.reference_id = e::uuid), '«غير صحيح» reverses the waste entry: 1131 / 5217, the same cost, with the number of the first entry';
  v := pg_temp.call('nurse', 'save', base || jsonb_build_object('token', gen_random_uuid(), 'quantity', 1)); v := pg_temp.call('head', 'seen', jsonb_build_object('id', v->>'id'));
  insert into _r values (14, v->>'status' = 'seen' and public.inventory_location_balance(loc, it) = 8, '«تمت المراجعة» changes no stock');
  insert into _r values (15, not (pg_temp.call('nurse', 'context')::text || pg_temp.call('head', 'list')::text) ~* '"[a-z_]*(cost|price|amount|value|sale|profit|margin)[a-z_]*":', 'no money key in any answer');
  v := pg_temp.call('nurse', 'save', base || jsonb_build_object('token', gen_random_uuid(), 'quantity', 3)); e := v->>'id'; v := pg_temp.call('head', 'wrong', jsonb_build_object('id', e, 'reason', 'جزء سليم', 'quantity', 1));
  insert into _r values (18, v->>'status' = 'wrong' and public.inventory_location_balance(loc, it) = 6 and pg_temp.posted(e, 'nurse_waste_return') = 'inventory_waste_return 1131 2.50, inventory_waste_return 5217 -2.50', 'a part comes back: only its own cost is reversed');
  -- two branches
  perform pg_temp.act('owner');
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (it, sb, l1, 'opening_balance', 5, 2.5, 'import', 'تجربة (rollback)', pg_temp.w('owner'));
  x := pg_temp.call('nurse2', 'context');
  insert into _r values (19, jsonb_array_length(x->'stores') = 1 and x#>>'{stores,0,id}' = sb::text and not exists (select 1 from jsonb_array_elements(pg_temp.call('nurse', 'context')->'stores') z where z->>'id' = sb::text), 'two branches: each nurse sees the stores of her own branch only, even when assigned to one in the other');
  insert into _r values (20, pg_temp.call('nurse', 'save', base || jsonb_build_object('token', gen_random_uuid(), 'store', sb, 'quantity', 1))->>'state' = '42501' and pg_temp.call('nurse2', 'save', base || jsonb_build_object('token', gen_random_uuid(), 'quantity', 1))->>'state' = '42501'
    and public.inventory_location_balance(sb, it) = 5 and public.inventory_location_balance(loc, it) = 6, 'two branches: writing in a store of the other one is refused, both ways');
  v := pg_temp.call('nurse2', 'save', base || jsonb_build_object('token', gen_random_uuid(), 'store', sb, 'quantity', 2)); x := pg_temp.call('head', 'list', jsonb_build_object('from', d, 'to', d));
  insert into _r select 21, v ? 'id' and not (x->'rows' @> jsonb_build_array(jsonb_build_object('id', v->>'id'))) and pg_temp.call('head', 'wrong', jsonb_build_object('id', v->>'id', 'reason', 'مش هالك')) ? 'error' and public.inventory_location_balance(sb, it) = 3
    and (select count(*) = 1 and bool_and(o.branch_id = b2) from clinic_finance.entries o join public.inventory_movements m on m.id = o.source_id where m.reference_type = 'nurse_waste' and m.reference_id = (v->>'id')::uuid), 'two branches: a head nurse of the first neither sees nor reviews the second, and the entry belongs to the branch of the store';
  -- the screens that count what was used
  perform pg_temp.act('head'); v := public.nursing_my_use(); x := public.nursing_stores('moves', jsonb_build_object('from', d, 'to', d)); perform pg_temp.act(null);
  insert into _r values (22, v#>'{days,0,moves}' = '[]' and v#>'{days,0,items}' = '[]' and not exists (select 1 from jsonb_array_elements(x->'moves') z where z->>'item' = 'هالك تجربة rollback' and z->>'kind' = 'back'), 'what came back is not a use of the reviewer in «استهلاكي اليوم وأمس», nor a hand-back in «حركة المخازن»');
  insert into _r select 23, count(*) > 4 and bool_and(l.account in ('5217', '1131')) and sum(l.debit) = sum(l.credit)
    and sum(l.debit - l.credit) filter (where l.account = '1131') = (select sum(round(m.quantity_delta * m.unit_cost, 2)) from public.inventory_movements m where m.item_id = it and m.reference_type in ('nurse_waste', 'nurse_waste_return')),
    'the books move by exactly what left and came back to the shelf; no cash, drawer or shift account' from clinic_finance.lines l join clinic_finance.entries x on x.id = l.entry_id
    join public.inventory_movements m on m.id = x.source_id where m.item_id = it and m.reference_type in ('nurse_waste', 'nurse_waste_return');
exception when others then insert into _r values (99, false, 'stopped: ' || sqlerrm);
end $t$;
insert into _r select 16, not has_function_privilege('anon', 'public.nurse_waste(text, jsonb)', 'execute') and not has_function_privilege('authenticated', 'clinic_reception.nurse_waste_stores()', 'execute')
  and not has_table_privilege('authenticated', 'clinic_reception.nurse_waste_entries', 'select'), 'signed-in people only; the helpers and the table are closed';
delete from clinic_reception.nurse_waste_entries;

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_reception.nurse_waste_entries') is null then raise exception 'غير مطبق'; end if;
  if exists (select 1 from clinic_reception.nurse_waste_entries) then raise exception 'يوجد هالك مسجل من التمريض، والتراجع يحذف مراجعته'; end if;
end $$;
drop function public.nurse_waste(text, jsonb);
drop function clinic_reception.nurse_waste_row(clinic_reception.nurse_waste_entries);
drop function clinic_reception.nurse_waste_reason(text, text);
drop function clinic_reception.nurse_waste_clean_reversal();
drop function clinic_reception.nurse_waste_stores();
drop table clinic_reception.nurse_waste_entries;
do $p$ declare h text; d text; begin
  select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])');
  if h is distinct from '18c9b257fee599c1236b2b997bf4861b' then raise exception 'نص stores_ops مختلف عن المتوقع (md5 %)', h; end if;
  d := pg_get_functiondef('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])'::regprocedure);
  execute replace(d, $t$not in ('supplier_return', 'asset_classification', 'nurse_waste_return')$t$, $t$not in ('supplier_return', 'asset_classification')$t$);
  select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure('clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])');
  if h is distinct from 'ca978c5f4f326fe4ac14ee0c92173e3c' then raise exception 'نص stores_ops بعد التعديل مختلف عن المتوقع (md5 %)', h; end if;
end $p$;
-- <<< rollback <<<
insert into _r select 17, not exists (
    (select sig, h, acl from _before except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f')
    union all
    (select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f' except select sig, h, acl from _before)),
  'the rollback restores every function and grant exactly';
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r order by n;
rollback;
