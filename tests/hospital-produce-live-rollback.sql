-- Fruit and vegetables of a hospital
-- A dry run of 20261230230000_hospital_produce.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint hospital_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('hospital.produce_items') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('hospital.meal_sheets') is null then raise exception 'طبّق 20261230220000 الأول'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('produce', 'توريد الخضار والفاكهة', 93);
insert into hospital.duties(code, name, services, sort) values ('produce_buyer', 'مسؤول طلب الخضار والفاكهة', '{produce}', 9301), ('produce_approver', 'معتمد طلب الخضار والفاكهة', '{produce}', 9302),
  ('produce_receiver', 'مسؤول الفحص والاستلام', '{produce}', 9303), ('produce_accounts', 'حسابات موردي الخضار والفاكهة', '{produce}', 9304);
insert into hospital.setting_keys(key, service, label, kind, unit, lo, hi, start, sort) values ('produce_alert_percent', 'produce', 'التنبيه إذا زاد السعر عن المرجعي', 'int', '%', 0, 500, null, 9301);

create table hospital.produce_items (
  id integer generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), name text not null check (length(btrim(name)) between 2 and 80), unit text not null check (unit in ('kg', 'crate')),
  per_meal numeric(10,4) check (per_meal > 0),                                 -- for one meal; null = nobody set it, the quantity is typed
  reference_price numeric(12,2) check (reference_price > 0), unique (branch_id, name), unique (id, branch_id)
);
create table hospital.produce_orders (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), no text not null, for_day date not null, meals integer not null check (meals between 0 and 9999),
  state text not null default 'draft' check (state in ('draft', 'review', 'approved', 'received')), approval_id uuid, refused_note text not null default '',
  supplier text not null default '', invoice_no text not null default '', received_by uuid references public.admins(id), received_at timestamptz,
  is_test boolean not null, created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  unique (branch_id, no), unique (id, branch_id), foreign key (approval_id, branch_id) references hospital.approvals(id, branch_id), check (state <> 'received' or (received_at is not null and length(btrim(supplier)) >= 2 and length(btrim(invoice_no)) >= 1))
);
create unique index produce_orders_one_draft on hospital.produce_orders(branch_id) where state in ('draft', 'review');
create table hospital.produce_lines (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, order_id uuid not null, item_id integer not null, qty numeric(12,3) not null check (qty > 0), counted boolean not null default false,     -- counted = per meal × meals
  actual numeric(12,3) check (actual >= 0), quality text check (quality in ('fresh', 'accepted', 'rejected')), price numeric(12,2) check (price >= 0), reason text not null default '', picture uuid, checked_by uuid references public.admins(id), checked_at timestamptz,
  return_sent_at timestamptz, return_sent_by uuid references public.admins(id), return_ref text not null default '', return_done_at timestamptz, return_done_by uuid references public.admins(id),
  unique (order_id, item_id), foreign key (order_id, branch_id) references hospital.produce_orders(id, branch_id) on delete cascade, foreign key (item_id, branch_id) references hospital.produce_items(id, branch_id), foreign key (picture, branch_id) references hospital.files(id, branch_id),
  check ((quality is null) = (checked_at is null)), check (quality is distinct from 'rejected' or (length(btrim(reason)) >= 3 and picture is not null)), check (return_sent_at is null or quality = 'rejected'), check (return_done_at is null or return_sent_at is not null)
);
create index produce_lines_item on hospital.produce_lines(item_id, checked_at desc) where checked_at is not null;
alter table hospital.produce_items enable row level security;
alter table hospital.produce_orders enable row level security;
alter table hospital.produce_lines enable row level security;
revoke all on hospital.produce_items, hospital.produce_orders, hospital.produce_lines from public, anon, authenticated;

-- three meals for everyone who eats now: patients on beds, their companions' meals, and the doctors of the last order
create function hospital.expected_meals(p_branch uuid) returns integer language sql stable security definer set search_path = pg_catalog, public as $$
  select 3 * ((select count(*) from hospital.stays_now(p_branch))::int + coalesce((select sum(k.companion_meals) from hospital.kitchen_rooms k join hospital.stays_now(p_branch) s on s.stay_id = k.stay_id), 0)::int
    + coalesce((select doctors from hospital.meal_sheets where branch_id = p_branch order by day desc, approved_at desc limit 1), 0)) $$;
-- the last price of each item beside its reference. over = how much above it, in %; alert = above the percentage somebody set
create function hospital.produce_prices(p_branch uuid) returns table(item_id integer, name text, unit text, price numeric, at timestamptz, reference numeric, over integer, alert boolean) language sql stable security definer set search_path = pg_catalog, public as $$
  select i.id, i.name, i.unit, l.price, l.checked_at, i.reference_price, round((l.price / i.reference_price - 1) * 100)::int, coalesce(l.price > i.reference_price * (1 + hospital.setting_int(p_branch, 'produce_alert_percent') / 100.0), false)
    from hospital.produce_items i join lateral (select price, checked_at from hospital.produce_lines where item_id = i.id and price is not null order by checked_at desc limit 1) l on true where i.branch_id = p_branch $$;
create function hospital.produce_board(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o hospital.produce_orders; r hospital.produce_orders;
begin
  select * into o from hospital.produce_orders where branch_id = p_branch and state in ('draft', 'review'); if not found then select * into o from hospital.produce_orders where branch_id = p_branch and state = 'approved' and for_day > hospital.day(now()) order by created_at desc limit 1; end if;
  select * into r from hospital.produce_orders where branch_id = p_branch and state = 'approved' order by for_day, created_at limit 1; if not found then select * into r from hospital.produce_orders where branch_id = p_branch and state = 'received' and hospital.day(received_at) = hospital.day(now()) order by received_at desc limit 1; end if;
  return hospital.common(p_branch, 'produce') || jsonb_build_object(
    'can', jsonb_build_object('buy', hospital.has_duty(p_branch, array['produce_buyer']), 'check', hospital.has_duty(p_branch, array['produce_receiver']), 'accounts', hospital.has_duty(p_branch, array['produce_accounts'])),
    'expected', hospital.expected_meals(p_branch), 'tomorrow', hospital.day(now()) + 1,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.unit, 'per_meal', i.per_meal, 'reference', i.reference_price) order by i.name), '[]') from hospital.produce_items i where i.branch_id = p_branch),
    'order', case when o.id is not null then jsonb_build_object('id', o.id, 'no', o.no, 'for_day', o.for_day, 'meals', o.meals, 'state', o.state, 'refused', o.refused_note, 'approval', case when o.approval_id is not null then hospital.approval_json(o.approval_id) end,
        'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'item', l.item_id, 'name', i.name, 'unit', i.unit, 'qty', l.qty, 'counted', l.counted) order by i.id), '[]') from hospital.produce_lines l join hospital.produce_items i on i.id = l.item_id where l.order_id = o.id)) end,
    'receiving', case when r.id is not null then jsonb_build_object('id', r.id, 'no', r.no, 'for_day', r.for_day, 'state', r.state, 'supplier', r.supplier, 'invoice', r.invoice_no, 'received_at', r.received_at, 'more', (select count(*) from hospital.produce_orders where branch_id = p_branch and state = 'approved' and id <> r.id),
        'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', i.name, 'unit', i.unit, 'qty', l.qty, 'actual', l.actual, 'quality', l.quality, 'price', l.price, 'reason', l.reason, 'picture', l.picture) order by i.id), '[]') from hospital.produce_lines l join hospital.produce_items i on i.id = l.item_id where l.order_id = r.id)) end,
    'suppliers', (select coalesce(jsonb_agg(distinct x.supplier), '[]') from hospital.produce_orders x where x.branch_id = p_branch and x.supplier <> ''),
    'prices', (select coalesce(jsonb_agg(jsonb_build_object('item', q.item_id, 'name', q.name, 'unit', q.unit, 'price', q.price, 'at', q.at, 'reference', q.reference, 'over', q.over, 'alert', q.alert,
        'history', (select jsonb_agg(jsonb_build_object('at', h.checked_at, 'price', h.price, 'supplier', h.supplier) order by h.checked_at desc) from (select l.checked_at, l.price, x.supplier from hospital.produce_lines l join hospital.produce_orders x on x.id = l.order_id where l.item_id = q.item_id and l.price is not null order by l.checked_at desc limit 10) h)) order by q.alert desc, q.over desc nulls last, q.name), '[]') from hospital.produce_prices(p_branch) q),
    'returns', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', i.name, 'unit', i.unit, 'supplier', x.supplier, 'invoice', x.invoice_no, 'qty', l.actual, 'value', round(l.actual * l.price, 2), 'reason', l.reason, 'picture', l.picture, 'at', l.checked_at, 'sent', l.return_sent_at is not null, 'done', l.return_done_at is not null, 'ref', l.return_ref) order by l.return_done_at is not null, l.checked_at desc), '[]')
      from (select * from hospital.produce_lines where branch_id = p_branch and quality = 'rejected' order by checked_at desc limit 40) l join hospital.produce_items i on i.id = l.item_id join hospital.produce_orders x on x.id = l.order_id where x.state = 'received'));
end $$;
create function public.hospital_produce(p_branch uuid, p jsonb default '{}') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'produce'); return hospital.produce_board(p_branch); end $$;

create function public.hospital_produce_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; test boolean; o hospital.produce_orders; l hospital.produce_lines; i hospital.produce_items; t text; v numeric; f uuid; n integer; was jsonb;
begin
  me := hospital.access(p_branch, 'produce', case when p_action in ('start', 'meals', 'line', 'line_remove', 'send') then array['produce_buyer'] when p_action = 'decide' then array['produce_approver'] when p_action in ('check', 'receive', 'return_send') then array['produce_receiver'] when p_action in ('reference', 'return_done') then array['produce_accounts'] else '{}' end);
  select setup_mode into test from hospital.branches where branch_id = p_branch;

  if p_action in ('meals', 'line', 'line_remove', 'send', 'decide') then
    select * into o from hospital.produce_orders where branch_id = p_branch and state in ('draft', 'review') for update;
    if not found then raise exception 'لا يوجد طلب مفتوح'; end if;
    if (o.state = 'review') <> (p_action = 'decide') then raise exception '%', case when o.state = 'review' then 'الطلب قيد الاعتماد. لا يُعدَّل' else 'الطلب لم يُرسل للاعتماد' end; end if;
  end if;

  if p_action = 'start' then                                                 -- the request of tomorrow, with every item whose quantity for a meal is known
    if exists (select 1 from hospital.produce_orders where branch_id = p_branch and state in ('draft', 'review')) then raise exception 'يوجد طلب مفتوح'; end if;
    insert into hospital.produce_orders(branch_id, no, for_day, meals, is_test, created_by) values (p_branch, hospital.next_no(p_branch, 'produce_order', 'ط-', 3), hospital.day(now()) + 1, hospital.expected_meals(p_branch), test, me) returning * into o;
    insert into hospital.produce_lines(branch_id, order_id, item_id, qty, counted) select p_branch, o.id, z.id, round(z.per_meal * o.meals, 1), true from hospital.produce_items z where z.branch_id = p_branch and round(z.per_meal * o.meals, 1) > 0;
    perform hospital.log(p_branch, 'produce', me, 'started', o.id::text, null, jsonb_build_object('no', o.no, 'meals', o.meals));

  elsif p_action = 'meals' then                                              -- the counted quantities follow, what was typed by hand stays
    if coalesce(p->>'meals', '') !~ '^\d{1,4}$' or (p->>'meals')::int < 1 then raise exception 'اكتب عدد الوجبات المتوقعة'; end if;
    update hospital.produce_orders set meals = (p->>'meals')::int where id = o.id;
    update hospital.produce_lines z set qty = round(y.per_meal * (p->>'meals')::int, 1) from hospital.produce_items y where z.order_id = o.id and z.counted and y.id = z.item_id and round(y.per_meal * (p->>'meals')::int, 1) > 0;
    perform hospital.log(p_branch, 'produce', me, 'meals', o.id::text, to_jsonb(o.meals), p->'meals');

  elsif p_action = 'line' then                                               -- an item of the list, or a new name
    if coalesce(p->>'item', '') <> '' then
      select * into i from hospital.produce_items where id::text = p->>'item' and branch_id = p_branch for update;
      if not found then raise exception 'اختر الصنف'; end if;
      if coalesce(p->>'unit', '') not in ('', i.unit) then
        if exists (select 1 from hospital.produce_lines where item_id = i.id and checked_at is not null) then raise exception 'سُجِّل استلام بهذه الوحدة. أضف صنفًا باسم آخر'; end if;
        update hospital.produce_items set unit = hospital.pick(p->>'unit', array['kg', 'crate'], 'اختر الوحدة') where id = i.id returning * into i;
      end if;
    else
      t := hospital.need(p->>'name', 2, 80, 'اكتب اسم الصنف'); perform hospital.pick(p->>'unit', array['kg', 'crate'], 'اختر الوحدة');
      if exists (select 1 from hospital.produce_items where branch_id = p_branch and name = t) then raise exception 'الصنف موجود. اختره من القائمة'; end if;
      insert into hospital.produce_items(branch_id, name, unit) values (p_branch, t, p->>'unit') returning * into i;
    end if;
    if p ? 'per_meal' then update hospital.produce_items set per_meal = case when coalesce(p->>'per_meal', '') = '' then null else hospital.num(p->>'per_meal', 0.001, 9999, 'اكتب كمية الوجبة الواحدة بالأرقام') end where id = i.id returning * into i; end if;
    v := case when coalesce(p->>'qty', '') = '' and i.per_meal is not null then round(i.per_meal * o.meals, 1) else hospital.num(p->>'qty', 0.001, 99999, 'اكتب الكمية المطلوبة') end;
    if v <= 0 then raise exception 'اكتب الكمية المطلوبة'; end if;
    insert into hospital.produce_lines(branch_id, order_id, item_id, qty, counted) values (p_branch, o.id, i.id, v, coalesce(p->>'qty', '') = '') on conflict (order_id, item_id) do update set qty = excluded.qty, counted = excluded.counted;
    perform hospital.log(p_branch, 'produce', me, 'line', o.id::text, null, jsonb_build_object('item', i.name, 'qty', v, 'per_meal', i.per_meal));

  elsif p_action = 'line_remove' then
    delete from hospital.produce_lines where id::text = p->>'id' and order_id = o.id returning * into l;
    if not found then raise exception 'الصنف غير موجود في الطلب'; end if;
    perform hospital.log(p_branch, 'produce', me, 'line_removed', o.id::text, to_jsonb(l), null);

  elsif p_action = 'send' then
    if not exists (select 1 from hospital.produce_lines where order_id = o.id) then raise exception 'أضف صنفًا واحدًا على الأقل'; end if;
    update hospital.produce_orders set state = 'review', refused_note = '', approval_id = hospital.approval_open(p_branch, 'produce', o.id::text, array['produce_approver'], me) where id = o.id;
    perform hospital.notify(p_branch, 'produce', 'produce_approver', 'طلب توريد خضار وفاكهة', o.no || ' بانتظار الاعتماد'); perform hospital.log(p_branch, 'produce', me, 'sent', o.id::text, null, null);

  elsif p_action = 'decide' then
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر القرار'; end if;
    t := btrim(coalesce(p->>'note', '')); if not (p->>'ok')::boolean and length(t) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    perform hospital.approval_sign(p_branch, o.approval_id, 'produce_approver', (p->>'ok')::boolean, t, me);
    update hospital.produce_orders set state = case when (p->>'ok')::boolean then 'approved' else 'draft' end, refused_note = case when (p->>'ok')::boolean then '' else left(t, 500) end where id = o.id;     -- refused = back to be corrected
    perform hospital.log(p_branch, 'produce', me, case when (p->>'ok')::boolean then 'approved' else 'refused' end, o.id::text, null, null, t);

  elsif p_action = 'check' then
    select * into l from hospital.produce_lines where id::text = p->>'id' and branch_id = p_branch for update;
    if not found then raise exception 'الصنف غير موجود'; end if;
    select * into o from hospital.produce_orders where id = l.order_id for update;
    if o.state <> 'approved' then raise exception 'تم تأكيد الاستلام. لا يتغير الفحص'; end if;
    perform hospital.need(p->>'supplier', 2, 120, 'اكتب اسم المورد'); perform hospital.need(p->>'invoice', 1, 60, 'اكتب رقم الفاتورة'); v := hospital.num(p->>'actual', 0, 99999, 'اكتب الكمية الفعلية');
    perform hospital.num(p->>'price', 0.001, 999999, 'اكتب سعر الوحدة'); perform hospital.pick(p->>'quality', array['fresh', 'accepted', 'rejected'], 'اختر الجودة عند الاستلام');
    if exists (select 1 from hospital.produce_orders z where z.branch_id = p_branch and z.id <> o.id and z.supplier = btrim(p->>'supplier') and z.invoice_no = btrim(p->>'invoice')) then raise exception 'رقم الفاتورة مسجل من قبل لهذا المورد'; end if;
    t := ''; f := null;
    if p->>'quality' = 'rejected' then
      if v = 0 then raise exception 'اكتب الكمية المرفوضة'; end if;
      t := hospital.need(p->>'reason', 3, 300, 'اكتب سبب الرفض'); f := l.picture;
      if jsonb_typeof(p->'picture') = 'object' then f := hospital.file_add(p_branch, 'produce', 'photo', 'مرفوض من طلب ' || o.no, p->'picture', me); elsif f is null then raise exception 'أرفق صورة المرفوض'; end if;
    end if;
    update hospital.produce_lines set actual = v, price = round((p->>'price')::numeric, 2), quality = p->>'quality', reason = t, picture = f, checked_by = me, checked_at = now() where id = l.id;
    update hospital.produce_orders set supplier = btrim(p->>'supplier'), invoice_no = btrim(p->>'invoice') where id = o.id;
    perform hospital.log(p_branch, 'produce', me, 'checked', l.id::text, to_jsonb(l), (p - 'picture') - 'id');

  elsif p_action = 'receive' then
    select * into o from hospital.produce_orders where id::text = p->>'id' and branch_id = p_branch for update;
    if not found or o.state <> 'approved' then raise exception 'الطلب غير موجود أو استُلم من قبل'; end if;
    if exists (select 1 from hospital.produce_lines where order_id = o.id and quality is null) then raise exception 'افحص كل الأصناف أولًا'; end if;
    update hospital.produce_orders set state = 'received', received_by = me, received_at = now() where id = o.id;
    perform hospital.log(p_branch, 'produce', me, 'received', o.id::text, null, jsonb_build_object('supplier', o.supplier, 'invoice', o.invoice_no));

  elsif p_action = 'return_send' then
    update hospital.produce_lines z set return_sent_at = now(), return_sent_by = me from hospital.produce_orders x where x.id = z.order_id and x.state = 'received' and z.branch_id = p_branch and z.quality = 'rejected' and z.return_sent_at is null;
    get diagnostics n = row_count; if n = 0 then raise exception 'لا توجد مرتجعات جديدة'; end if;
    perform hospital.notify(p_branch, 'produce', 'produce_accounts', 'مرتجعات خضار وفاكهة', n || ' بانتظار الحسابات'); perform hospital.log(p_branch, 'produce', me, 'returns_sent', '', null, to_jsonb(n));

  elsif p_action = 'return_done' then                                        -- accounts entered it in the supplier's account themselves
    t := hospital.need(p->>'ref', 1, 60, 'اكتب رقم القيد أو الإشعار');
    update hospital.produce_lines set return_ref = t, return_done_at = now(), return_done_by = me where id::text = p->>'id' and branch_id = p_branch and return_sent_at is not null and return_done_at is null returning * into l;
    if not found then raise exception 'المرتجع غير موجود أو سُجِّل من قبل'; end if;
    perform hospital.log(p_branch, 'produce', me, 'return_done', l.id::text, null, to_jsonb(t));

  elsif p_action = 'reference' then
    select to_jsonb(reference_price) into was from hospital.produce_items where id::text = p->>'item' and branch_id = p_branch for update;
    if not found then raise exception 'اختر الصنف'; end if;
    v := case when coalesce(p->>'price', '') = '' then null else round(hospital.num(p->>'price', 0.01, 999999, 'اكتب السعر المرجعي'), 2) end;
    update hospital.produce_items set reference_price = v where id::text = p->>'item' and branch_id = p_branch;
    perform hospital.log(p_branch, 'produce', me, 'reference', p->>'item', was, to_jsonb(v));
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.produce_board(p_branch);
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.expected_meals
-- grant-decision: hospital.produce_prices
-- grant-decision: hospital.produce_board
-- grant-decision: public.hospital_produce
-- grant-decision: public.hospital_produce_act
revoke all on function public.hospital_produce(uuid, jsonb), public.hospital_produce_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_produce(uuid, jsonb), public.hospital_produce_act(uuid, text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the hospital schema changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'every table: row security, the wall, no client right', bool_and(c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
    and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text from pg_class c where c.relnamespace = 'hospital'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and(case when n.nspname = 'hospital' then not has_function_privilege('authenticated', p.oid, 'execute') else has_function_privilege('authenticated', p.oid, 'execute') end
    and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'hospital' or p.proname like 'hospital\_%';
insert into dry(step, ok, actual) select 'every branch is still switched off', not bool_or(support_on), count(*)::text from hospital.branches;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 5);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'hs-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'hs-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 5 on conflict do nothing;   -- 5 stays a clinic account
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', (select u from tp where n = p)::text, true), set_config('request.jwt.claims', jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, true), set_config('ssmpd.ro', '', true); end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default '42501') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; r jsonb; m text := ''; i int; moves bigint; v_line uuid; pic jsonb;
begin
  for i in 1..5 loop perform pg_temp.me(i); m := m || pg_temp.refused(format('select public.hospital_produce(%L)', z)); end loop;
  insert into dry(step, ok, actual) values ('off: refused for everyone', m = '', m); select count(*) into moves from public.inventory_movements;
  update hospital.branches set support_on = true where branch_id = z; insert into hospital.branch_services(branch_id, service, is_on) values (z, 'produce', true);
  perform pg_temp.duty(1, 'produce_buyer'), pg_temp.duty(1, 'produce_approver'), pg_temp.duty(2, 'produce_approver'), pg_temp.duty(3, 'produce_receiver'), pg_temp.duty(4, 'produce_accounts');
  perform pg_temp.me(1); r := public.hospital_produce_act(z, 'start', '{}'); r := public.hospital_produce_act(z, 'line', '{"name":"صنف تجربة","unit":"kg","qty":"5"}'); r := public.hospital_produce_act(z, 'send', '{}');
  insert into dry(step, ok, actual) select 'the maker of a request cannot approve it', q = '', q from pg_temp.refused(format('select public.hospital_produce_act(%L, ''decide'', ''{"ok":true}'')', z)) q;
  perform pg_temp.me(2); r := public.hospital_produce_act(z, 'decide', '{"ok":true}'); v_line := (select id from hospital.produce_lines); insert into dry(step, ok, actual) values ('a second person approved it', r->'receiving'->>'state' = 'approved', r->'receiving'->>'no');
  pic := jsonb_build_object('mime', 'image/jpeg', 'b64', encode('\xffd8ffe0'::bytea || decode(repeat('07', 300), 'hex'), 'base64'));
  perform pg_temp.me(3); r := public.hospital_produce_act(z, 'check', jsonb_build_object('id', v_line, 'supplier', 'مورد تجربة', 'invoice', '1', 'actual', '5', 'price', '10', 'quality', 'rejected', 'reason', 'تلف ظاهر', 'picture', pic)); r := public.hospital_produce_act(z, 'receive', jsonb_build_object('id', r->'receiving'->>'id'));
  insert into dry(step, ok, actual) values ('a rejected item is a return with its value', (r->'returns'->0->>'value')::numeric = 50, r->'returns'->0->>'value');
  insert into dry(step, ok, actual) select 'no stock movement was written', count(*) = moves, count(*)::text from public.inventory_movements;
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account is refused', q = '', q from pg_temp.refused(format('select public.hospital_produce(%L)', z)) q;
end $$;
-- the way back
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital.produce_orders where not is_test) then raise exception 'فيه طلبات حقيقية: احفظها الأول'; end if; end $$;
drop function public.hospital_produce(uuid, jsonb), public.hospital_produce_act(uuid, text, jsonb), hospital.produce_board(uuid), hospital.produce_prices(uuid), hospital.expected_meals(uuid);
drop table hospital.produce_lines, hospital.produce_orders, hospital.produce_items;
delete from hospital.numbers where kind = 'produce_order'; delete from hospital.audit where service = 'produce'; delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'produce'); delete from hospital.notices where service = 'produce';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'produce'); delete from hospital.approvals where service = 'produce'; delete from hospital.files where service = 'produce';
delete from hospital.settings where key like 'produce\_%'; delete from hospital.setting_history where key like 'produce\_%'; delete from hospital.setting_keys where service = 'produce';
delete from hospital.assignments where duty like 'produce\_%'; delete from hospital.duties where code like 'produce\_%';
delete from hospital.branch_services where service = 'produce'; delete from hospital.services where code = 'produce';
notify pgrst, 'reload schema';
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;
