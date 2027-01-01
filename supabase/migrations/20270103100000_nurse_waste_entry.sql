-- «تسجيل هالك القسم»: a nurse records waste herself, the stock goes down at once, and the head nurse looks at it afterwards (staff request 63; approved for a draft 2026-12-28).
-- One function, public.nurse_waste(action, p). No key it returns is a price, a cost or a value.
--   context {}                                              nursing + head nursing: the stores this person uses today, what is on their shelves by batch, and the last own entries.
--   save    {token, store, item, lot?, quantity, reason, note?}   nursing + head nursing. Same token = same answer, once.
--   list    {from, to}                                      head nursing and the managers: the entries of the period, and every entry still waiting whatever its day.
--   seen    {id}  ·  wrong {id, reason, quantity?}          head nursing only.
-- Stores of a person: the ones «تنفيذ وتسجيل المستلزمات» gives her today (performer_scope / performer_locations), and the ones she is assigned to issue from
--   (inventory_location_can receive / manage). Only active stores of her branch (branch_read_ids) or the central store.
-- Stock and accounts: the movement row is the one clinic_finance.stock_consume_base writes for «تسجيل هالك» today (same batches order, same columns), so the existing
--   trigger posts the same entry: inventory_waste, 5217 debit, 1131 credit, at cost. That function itself refuses a nurse, and it is not changed here.
-- «غير صحيح» deletes nothing. Decision of the financial manager, 2026-12-30: the waste entry itself is reversed. The quantity comes back to the same batch at the same cost as a «return»
--   movement, which no trigger posts, never more than was recorded, and one entry inventory_waste_return is made (1131 debit, 5217 credit) whose text holds the number of the first entry.
--   clinic_reception.nurse_waste_clean_reversal() = true is that decision. (false = the older way: a count_adjustment movement, 1131 debit, 4117 credit.)
-- Branches: recording is in one branch only, the one the person works in now (write_branch_id), and never in the central store. The review reads the branches the person may see
--   (branch_read_ids). Both entries are written in the branch of the store itself.
-- One existing function changes, by one word and only from the text it has now (md5): clinic_reception.stores_ops leaves the returned quantity of a wrong entry out of «حركة المخازن» and
--   «استهلاكي اليوم وأمس», otherwise the reviewer would read as someone who gave supplies back. New table clinic_reception.nurse_waste_entries. No trigger or policy changes.
-- Rollback: supabase/rollbacks/20270103100000_nurse_waste_entry.rollback.sql. Live dry-run: tests/nurse-waste-entry-live-rollback.sql
begin;
set local lock_timeout = '5s';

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

notify pgrst, 'reload schema';
commit;
