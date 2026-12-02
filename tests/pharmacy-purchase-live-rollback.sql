-- Live rollback check for 20261202130000_pharmacy_purchase.sql («اشترينا من برا»). ONE transaction ending in ROLLBACK, as postgres.
-- Applies the migration body, then on the LIVE workspace as Mazen (reception):
--   P0 walk-in + arrive (the service being executed)
--   P1 existing item + «درج ورديتي» → Dr 1131 / Cr the drawer on Mazen's open shift, cash −1, stock +1
--      (no open shift now → refused with hint pharmacy_no_shift, which is the expected answer then)
--   P2 NEW temporary item + «الخزنة الرئيسية» → pending_review + billable, Dr 1131 / Cr 2111, «صيدليات خارجية» balance +2
--   P3 existing item + «من جيبي» → Dr 1131 / Cr 2135; the same token twice → one purchase
--   P4 600 (> 500) → needs_approval
--   P5 «تنفيذ» with the bought temp item → completed, billed at its sale price
--   P6 the review list refuses reception (42501)
-- Nothing is kept (the receipt object row is inserted inside the transaction too). Output: ONE table (step, expected, actual, ok).
-- No patient data in the output.
begin;
set local lock_timeout = '5s';
select set_config('ph_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('ph_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
-- >>> BEGIN migration body: supabase/migrations/20261202130000_pharmacy_purchase.sql (without begin / commit) <<<
set local lock_timeout = '5s';

do $$
declare d text; a constant text := $a$p_credit='1111' and p_source<>'deposit'$a$; b constant text := $b$and e.source<>'treasury_transfer_out'$b$;
begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.consume_location_ok(uuid,text,uuid)') is null
     or to_regprocedure('clinic_reception.sync_stock(uuid)') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regprocedure('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)') is null
     or to_regprocedure('clinic_finance.cash_line_guard()') is null or to_regprocedure('clinic_finance.cash_limit(uuid)') is null
     or to_regclass('clinic_finance.supplier_events') is null or to_regclass('public.inventory_lots') is null
     or to_regprocedure('public.inventory_is_manager()') is null or to_regprocedure('clinic_reception.admin_name(uuid)') is null then
    raise exception 'مكونات الاستقبال / المخزن / الخزينة غير موجودة'; end if;
  if to_regclass('clinic_reception.pharmacy_purchases') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'سطر اتجاه الخزينة في post اتغيّر (md5 %)', md5(d); end if;
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  if (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 'نقطة الربط في cash_line_guard اتغيّرت (md5 %)', md5(d); end if;
end $$;

-- ---------------------------------------------------------------- temporary item flag, account, supplier, settings
alter table public.inventory_items add column pending_review boolean not null default false;
create index inventory_items_pending_review_idx on public.inventory_items(created_at) where pending_review;

insert into clinic_finance.accounts(code, name, kind) values ('2135', 'مستحقات العاملين — مشتريات دفعوها من جيبهم', 'liability') on conflict (code) do nothing;
insert into clinic_finance.account_config(code, is_system) values ('2135', true) on conflict (code) do nothing;
insert into public.inventory_suppliers(name, notes) values ('صيدليات خارجية', 'شراء عاجل من صيدلية خارجية من نافذة التنفيذ — بيتدفع من الخزنة الرئيسية')
  on conflict (name) do nothing;

create table clinic_reception.pharmacy_settings(
  id boolean primary key default true check (id),
  approval_limit numeric(14,2) not null default 500 check (approval_limit >= 0),
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
insert into clinic_reception.pharmacy_settings(id) values (true);
alter table clinic_reception.pharmacy_settings enable row level security;
revoke all on clinic_reception.pharmacy_settings from public, anon, authenticated;

create table clinic_reception.pharmacy_purchases(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  token uuid not null,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  order_id uuid not null references clinic_reception.orders(id),
  visit_id uuid not null references clinic_reception.visits(id),
  item_id uuid not null references clinic_reception.items(id),
  inventory_item_id uuid not null references public.inventory_items(id),
  new_item boolean not null default false,
  location_id uuid not null references clinic_reception.locations(id),
  quantity numeric(14,3) not null check (quantity > 0 and quantity <= 10000),
  unit text not null,
  unit_cost numeric(14,2) not null check (unit_cost > 0 and unit_cost <= 100000),
  total numeric(14,2) not null check (total > 0),
  sale_price numeric(14,2) not null default 0,
  pharmacy text not null check (length(btrim(pharmacy)) between 2 and 120),
  paid_from text not null check (paid_from in ('drawer', 'supplier', 'employee')),
  finance_shift_id uuid references clinic_finance.shifts(id),
  supplier_id uuid references public.inventory_suppliers(id),
  receipt text not null check (length(receipt) between 2 and 300),   -- storage path, or 'no-receipt'
  note text,
  lot_id uuid references public.inventory_lots(id),
  movement_id uuid references public.inventory_movements(id),
  entry_id uuid references clinic_finance.entries(id),
  status text not null check (status in ('posted', 'needs_approval', 'approved', 'rejected')),
  approval_reason text,
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  response jsonb,
  unique (workspace_id, created_by, token),
  check ((paid_from = 'drawer') = (finance_shift_id is not null)),
  check ((paid_from = 'supplier') = (supplier_id is not null)));
create index pharmacy_purchases_status_idx on clinic_reception.pharmacy_purchases(status, created_at desc);
create index pharmacy_purchases_item_idx on clinic_reception.pharmacy_purchases(inventory_item_id, created_at);
alter table clinic_reception.pharmacy_purchases enable row level security;
revoke all on clinic_reception.pharmacy_purchases from public, anon, authenticated;

-- ---------------------------------------------------------------- the ONLY door through the two cash-out guards
create function clinic_finance.pharmacy_drawer_ok(p_id uuid, p_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.pharmacy_purchases r join clinic_finance.shifts s on s.id = p_shift
                 where r.id = p_id and r.paid_from = 'drawer' and r.finance_shift_id = p_shift and r.entry_id is null and r.total = p_amount
                   and s.cashier_id = r.created_by and s.status = 'open' and s.ended_at is null and not s.is_main)
$$;
revoke all on function clinic_finance.pharmacy_drawer_ok(uuid, uuid, numeric) from public, anon, authenticated;

create table clinic_reception.pharmacy_saved_defs(name text primary key, def text not null);
revoke all on clinic_reception.pharmacy_saved_defs from public, anon, authenticated;
insert into clinic_reception.pharmacy_saved_defs values
  ('post', pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure)),
  ('cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure));

do $$ begin
  execute replace(pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure),
    $a$p_credit='1111' and p_source<>'deposit'$a$,
    $b$p_credit='1111' and p_source<>'deposit' and not (p_source='pharmacy_purchase' and clinic_finance.pharmacy_drawer_ok(p_source_id,p_shift,p_amount))$b$);
  execute replace(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure),
    $a$and e.source<>'treasury_transfer_out'$a$,
    $b$and e.source<>'treasury_transfer_out' and not (e.source='pharmacy_purchase' and clinic_finance.pharmacy_drawer_ok(e.source_id,e.shift_id,new.credit))$b$);
end $$;

-- ---------------------------------------------------------------- «سجّل الشراء وكمّل التنفيذ»
create function public.clinic_reception_pharmacy_buy(p_workspace uuid, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'::jsonb); me uuid; w clinic_reception.workspaces%rowtype; prev clinic_reception.pharmacy_purchases%rowtype;
  o clinic_reception.orders%rowtype; rx clinic_reception.items%rowtype; loc clinic_reception.locations%rowtype; inv public.inventory_items%rowtype;
  q numeric; ucost numeric; tot numeric; pharm text; paid text; ev text; why text; nm text; un text; mk numeric := 0; lim numeric;
  shid uuid; sup uuid; pid uuid := gen_random_uuid(); lot uuid; mv uuid; e uuid; is_new boolean := false; st text; areason text; exp date; out jsonb;
begin
  if jsonb_typeof(p) <> 'object' or p_token is null then raise exception 'طلب غير صالح'; end if;
  me := clinic_reception.access(p_workspace, 'execute');
  select * into w from clinic_reception.workspaces where id = p_workspace;
  if w.mode is distinct from 'live' then raise exception 'الشراء من برا متاح في مساحة التشغيل بس'; end if;
  perform clinic_finance.lock_day();
  select * into prev from clinic_reception.pharmacy_purchases where workspace_id = p_workspace and created_by = me and token = p_token;
  if found then return prev.response || jsonb_build_object('duplicate', true); end if;

  -- the service being executed + the store gate
  begin select * into o from clinic_reception.orders where workspace_id = p_workspace and id = nullif(p->>'order_id', '')::uuid;
  exception when others then o := null; end;
  if o.id is null or o.status not in ('ordered', 'completed') then raise exception 'الشراء بيتسجل على خدمة بتتنفّذ — افتح «تنفيذ» الأول'; end if;
  begin select * into loc from clinic_reception.locations where workspace_id = p_workspace and id = nullif(p->>'location_id', '')::uuid;
  exception when others then loc := null; end;
  if loc.id is null then raise exception 'اختار مخزن الصرف'; end if;
  if loc.inventory_location_id is null then raise exception 'المخزن ده مش مربوط بالمخزن الفعلي — كلّم مسؤول المخزن'; end if;
  if not clinic_reception.consume_location_ok(p_workspace, o.snapshot->>'department', loc.id) then
    raise exception 'المخزن ده مش مسموح يتصرف منه لخدمات القسم ده — اختار مخزن القسم'; end if;

  -- numbers
  begin q := round((p->>'quantity')::numeric, 3); ucost := (p->>'unit_cost')::numeric; exception when others then raise exception 'راجع الكمية والسعر'; end;
  if q is null or q <= 0 or q > 10000 then raise exception 'اكتب الكمية'; end if;
  if ucost is null or ucost <= 0 or ucost > 100000 or ucost <> round(ucost, 2) then raise exception 'اكتب سعر الشراء الفعلي للوحدة'; end if;
  tot := round(q * ucost, 2);
  if tot <= 0 then raise exception 'راجع الكمية والسعر'; end if;
  pharm := btrim(coalesce(p->>'pharmacy', ''));
  if length(pharm) < 2 or length(pharm) > 120 then raise exception 'اكتب اسم الصيدلية'; end if;
  paid := p->>'paid_from';
  if paid is null or paid not in ('drawer', 'supplier', 'employee') then raise exception 'اختار اتدفع منين'; end if;
  why := nullif(btrim(coalesce(p->>'note', '')), '');
  if nullif(p->>'expiry_date', '') is not null then
    begin exp := (p->>'expiry_date')::date; exception when others then raise exception 'تاريخ الصلاحية غير صالح'; end;
    if exp < (now() at time zone 'Africa/Cairo')::date then raise exception 'الصنف ده منتهي الصلاحية'; end if;
  end if;

  -- receipt photo (same bucket / rule as shift expenses), or «من غير فاتورة» with a written reason
  if coalesce((p->>'no_receipt')::boolean, false) then
    if length(coalesce(why, '')) < 5 then raise exception 'اكتب ليه مفيش فاتورة (٥ حروف على الأقل)'; end if;
    ev := 'no-receipt';
  else
    ev := btrim(coalesce(p->>'receipt_path', ''));
    if ev = '' or split_part(ev, '/', 1) <> auth.uid()::text
       or not exists (select 1 from storage.objects x where x.bucket_id = 'shift-expense-receipts' and x.name = ev) then
      raise exception 'صوّر فاتورة الصيدلية وارفعها الأول'; end if;
  end if;

  -- the item: an existing one (reception items id) or a temporary one (free text)
  if nullif(p->>'item_id', '') is not null then
    begin select * into rx from clinic_reception.items where workspace_id = p_workspace and id = (p->>'item_id')::uuid;
    exception when others then rx := null; end;
    if rx.id is null then raise exception 'الصنف مش موجود'; end if;
    if rx.inventory_item_id is null then raise exception 'الصنف ده مش مربوط بالمخزن الفعلي — كلّم مسؤول المخزن'; end if;
    select * into inv from public.inventory_items where id = rx.inventory_item_id and active for update;
    if not found then raise exception 'الصنف ده موقوف في المخزن'; end if;
  else
    nm := regexp_replace(btrim(coalesce(p->>'item_name', '')), '\s+', ' ', 'g');
    un := regexp_replace(btrim(coalesce(p->>'unit', '')), '\s+', ' ', 'g');
    if length(nm) < 2 or length(nm) > 180 then raise exception 'اكتب اسم الصنف'; end if;
    if length(un) < 1 or length(un) > 40 then raise exception 'اكتب الوحدة (أمبول، علبة، قطعة…)'; end if;
    -- the same temporary item bought again is reused; an existing permanent item must be picked from the list
    select * into inv from public.inventory_items i where i.active and lower(i.name) = lower(nm) order by i.pending_review, i.created_at limit 1 for update;
    if found and not inv.pending_review then raise exception 'الصنف «%» موجود في المخزن — اختاره من القايمة', inv.name using hint = 'pharmacy_item_exists'; end if;
    if not found then
      if to_regclass('clinic_finance.inventory_pricing_settings') is not null then
        execute 'select markup_percent from clinic_finance.inventory_pricing_settings where id and configured' into mk;
      end if;
      mk := coalesce(mk, 0);
      insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, patient_billable, track_lots, pending_review, created_by)
        values (nm, 'مشتريات صيدليات — صنف مؤقت', un, mk, round(ucost * (1 + mk / 100), 2), true, false, true, me)
        returning * into inv;
      is_new := true;
    end if;
    select * into rx from clinic_reception.items where workspace_id = p_workspace and inventory_item_id = inv.id;
    if not found then
      insert into clinic_reception.items(workspace_id, code, name, unit, markup, inventory_item_id, track_expiry)
        values (p_workspace, 'INV-' || inv.id, inv.name, inv.base_unit, inv.markup_percent, inv.id, false)
        on conflict (workspace_id, code) do update set name = excluded.name, unit = excluded.unit, markup = excluded.markup
        returning * into rx;
    end if;
  end if;

  -- money source
  if paid = 'drawer' then
    select s.id into shid from clinic_finance.shifts s
     where s.cashier_id = me and s.status = 'open' and s.ended_at is null and not s.is_main order by s.opened_at desc limit 1 for update;
    if shid is null then raise exception 'افتح ورديتك الأول — أو اختار «الخزنة الرئيسية» أو «من جيبي»' using hint = 'pharmacy_no_shift'; end if;
    if tot > clinic_finance.cash_limit(shid) then
      raise exception 'النقدية اللي في درجك (% جنيه) أقل من المبلغ — اختار «الخزنة الرئيسية» أو «من جيبي»', clinic_finance.cash_limit(shid) using hint = 'pharmacy_over_cash'; end if;
  elsif paid = 'supplier' then
    select id into sup from public.inventory_suppliers where name = 'صيدليات خارجية';
    if sup is null then raise exception 'مورد «صيدليات خارجية» مش موجود — كلّم الحسابات'; end if;
  end if;

  select approval_limit into lim from clinic_reception.pharmacy_settings where id;
  areason := concat_ws(' · ', case when tot > coalesce(lim, 500) then 'فوق ' || to_char(coalesce(lim, 500), 'FM999999990') || ' ج' end,
                              case when ev = 'no-receipt' then 'من غير فاتورة' end);
  st := case when areason <> '' then 'needs_approval' else 'posted' end;

  insert into clinic_reception.pharmacy_purchases(id, workspace_id, token, created_by, order_id, visit_id, item_id, inventory_item_id, new_item,
      location_id, quantity, unit, unit_cost, total, pharmacy, paid_from, finance_shift_id, supplier_id, receipt, note, status, approval_reason)
    values (pid, p_workspace, p_token, me, o.id, o.visit_id, rx.id, inv.id, is_new, loc.id, q, inv.base_unit, ucost, tot, pharm, paid,
      case when paid = 'drawer' then shid end, sup, ev, why, st, nullif(areason, ''));

  -- stock: one lot + one receipt movement into the department store, at the actual buy price
  insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, supplier_name, created_by)
    values (inv.id, 'PH-' || to_char(now() at time zone 'Africa/Cairo', 'YYMMDD') || '-' || upper(left(replace(pid::text, '-', ''), 6)), exp, q, ucost, left(pharm, 160), me)
    returning id into lot;
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, note, created_by)
    values (inv.id, loc.inventory_location_id, lot, 'receipt', q, ucost, 'pharmacy_purchase', pid, left('شراء عاجل من صيدلية خارجية — ' || pharm, 300), me)
    returning id into mv;

  -- money
  if paid = 'drawer' then
    e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية — ' || inv.name || ' — ' || pharm, shid, '1131', '1111', tot);
  elsif paid = 'supplier' then
    insert into clinic_finance.supplier_events(supplier_id, movement_id, amount, description)
      values (sup, mv, tot, left('شراء عاجل من صيدلية خارجية — ' || pharm || ' — ' || inv.name, 300));
    e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية (للمورد «صيدليات خارجية») — ' || inv.name || ' — ' || pharm, null, '1131', '2111', tot);
  else
    e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية من جيب ' || coalesce((select name from public.admins where id = me), 'الموظف') || ' — ' || inv.name, null, '1131', '2135', tot);
  end if;

  -- reception mirror: the lot becomes consumable by «تنفيذ»; a «سعر ثابت» item keeps its fixed price
  perform clinic_reception.sync_stock(p_workspace);
  if to_jsonb(inv)->>'pricing_kind' = 'fixed' and nullif(to_jsonb(inv)->>'fixed_sale_price', '') is not null then
    update clinic_reception.items set sale_price = (to_jsonb(inv)->>'fixed_sale_price')::numeric
     where id = rx.id and sale_price is distinct from (to_jsonb(inv)->>'fixed_sale_price')::numeric;
  end if;
  select * into rx from clinic_reception.items where id = rx.id;

  out := jsonb_build_object('purchase_id', pid, 'item_id', rx.id, 'location_id', loc.id, 'status', st, 'item_name', rx.name, 'unit', rx.unit,
    'quantity', q, 'total', tot, 'sale_price', rx.sale_price, 'new_item', is_new, 'paid_from', paid, 'approval_reason', nullif(areason, ''));
  update clinic_reception.pharmacy_purchases set lot_id = lot, movement_id = mv, entry_id = e, sale_price = rx.sale_price, response = out where id = pid;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'pharmacy_buy', o.id, jsonb_build_object('purchase_id', pid, 'item', rx.name, 'new_item', is_new, 'quantity', q,
      'unit_cost', ucost, 'total', tot, 'paid_from', paid, 'pharmacy', pharm, 'status', st, 'service', o.snapshot->>'name'));
  return out;
end $$;
revoke all on function public.clinic_reception_pharmacy_buy(uuid, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_pharmacy_buy(uuid, jsonb, uuid) to authenticated;

-- ---------------------------------------------------------------- «مشتريات الصيدليات» — review + monthly report
create function public.clinic_reception_pharmacy_review(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'::jsonb); me uuid := public.my_admin_id(); ws uuid := p_workspace;
  stock boolean := coalesce(public.inventory_is_manager(), false); fin boolean := coalesce(clinic_finance.allowed('review'), false);
  see_cost boolean := public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin');
  r clinic_reception.pharmacy_purchases%rowtype; it public.inventory_items%rowtype; f date; t date; m date; nm text; cat text; pr numeric; mk numeric; lim numeric;
begin
  if me is null or not (stock or fin) then raise exception 'مشتريات الصيدليات لمسؤول المخزن والحسابات' using errcode = '42501'; end if;
  if ws is null then select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1; end if;
  if p_action = 'list' then
    f := coalesce(nullif(p->>'from', '')::date, date_trunc('month', now() at time zone 'Africa/Cairo')::date);
    t := coalesce(nullif(p->>'to', '')::date, (now() at time zone 'Africa/Cairo')::date);
    return jsonb_build_object('can_cost', see_cost, 'can_fix', stock or public.has_role('super_admin'), 'can_limit', fin, 'from', f, 'to', t,
      'limit', (select approval_limit from clinic_reception.pharmacy_settings where id),
      'purchases', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'at', x.created_at, 'by', clinic_reception.admin_name(x.created_by),
          'mine', x.created_by = me, 'item', i.name, 'inventory_item_id', i.id, 'temp', i.pending_review, 'new_item', x.new_item,
          'quantity', x.quantity, 'unit', x.unit, 'unit_cost', case when see_cost then x.unit_cost end, 'total', case when see_cost then x.total end,
          'sale_price', x.sale_price, 'pharmacy', x.pharmacy, 'paid_from', x.paid_from, 'status', x.status, 'approval_reason', x.approval_reason,
          'receipt', x.receipt, 'note', x.note, 'reviewed_by', clinic_reception.admin_name(x.reviewed_by), 'review_note', x.review_note,
          'service', o.snapshot->>'name') order by (x.status in ('posted', 'needs_approval')) desc, x.created_at desc)
        from clinic_reception.pharmacy_purchases x join public.inventory_items i on i.id = x.inventory_item_id
        join clinic_reception.orders o on o.id = x.order_id
        where x.workspace_id = ws and (x.status in ('posted', 'needs_approval') or i.pending_review
               or (x.created_at at time zone 'Africa/Cairo')::date between f and t)), '[]'::jsonb),
      'temp_items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'unit', i.base_unit, 'category', i.category,
          'sale_price', i.current_sale_price, 'markup', i.markup_percent, 'at', i.created_at) order by i.created_at)
        from public.inventory_items i where i.pending_review and i.active), '[]'::jsonb));
  elsif p_action in ('approve', 'reject') then
    select * into r from clinic_reception.pharmacy_purchases where id = nullif(p->>'id', '')::uuid and workspace_id = ws for update;
    if not found then raise exception 'الشراء مش موجود'; end if;
    if r.created_by = me then raise exception 'مينفعش تراجع شراء سجّلته بنفسك' using errcode = '42501'; end if;
    if r.status not in ('posted', 'needs_approval') then raise exception 'الشراء ده اتراجع قبل كده'; end if;
    if p_action = 'reject' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    update clinic_reception.pharmacy_purchases set status = case when p_action = 'approve' then 'approved' else 'rejected' end,
      reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), '') where id = r.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (r.workspace_id, me, 'pharmacy_' || p_action, r.id, jsonb_build_object('note', p->>'note', 'was', r.status));
    return jsonb_build_object('id', r.id, 'status', case when p_action = 'approve' then 'approved' else 'rejected' end);
  elsif p_action = 'fix_item' then
    if not (stock or public.has_role('super_admin')) then raise exception 'تثبيت الصنف لمسؤول المخزن' using errcode = '42501'; end if;
    select * into it from public.inventory_items where id = nullif(p->>'item_id', '')::uuid for update;
    if not found or not it.pending_review then raise exception 'الصنف ده مش صنف مؤقت'; end if;
    nm := regexp_replace(btrim(coalesce(p->>'name', it.name)), '\s+', ' ', 'g');
    cat := btrim(coalesce(nullif(p->>'category', ''), it.category));
    if length(nm) < 2 or length(nm) > 180 then raise exception 'اكتب اسم الصنف'; end if;
    if length(cat) < 2 then raise exception 'اختار الفئة'; end if;
    if exists (select 1 from public.inventory_items i where i.active and i.id <> it.id and lower(i.name) = lower(nm)) then
      raise exception 'فيه صنف تاني بنفس الاسم — غيّر الاسم'; end if;
    begin pr := nullif(p->>'fixed_sale_price', '')::numeric; mk := nullif(p->>'markup_percent', '')::numeric; exception when others then raise exception 'راجع السعر'; end;
    if pr is not null and (pr < 0 or pr > 1000000) then raise exception 'راجع سعر البيع'; end if;
    if mk is not null and (mk < 0 or mk > 1000) then raise exception 'راجع هامش الربح'; end if;
    update public.inventory_items set name = nm, category = cat, pending_review = false, updated_at = now(),
      markup_percent = coalesce(mk, markup_percent) where id = it.id;
    if pr is not null then
      if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'inventory_items' and column_name = 'fixed_sale_price') then
        execute 'update public.inventory_items set pricing_kind = ''fixed'', fixed_sale_price = $2, current_sale_price = $2 where id = $1' using it.id, pr;
      else
        update public.inventory_items set current_sale_price = pr where id = it.id;
      end if;
      update clinic_reception.items set sale_price = pr where inventory_item_id = it.id;
    end if;
    update clinic_reception.items x set name = nm, markup = coalesce(mk, x.markup) where x.inventory_item_id = it.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'pharmacy_fix_item', it.id, jsonb_build_object('from', it.name, 'name', nm, 'category', cat, 'fixed_sale_price', pr, 'markup', mk));
    return jsonb_build_object('item_id', it.id, 'name', nm, 'pending_review', false);
  elsif p_action = 'report' then
    begin m := date_trunc('month', coalesce(nullif(p->>'month', '') || '-01', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-01'))::date)::date;
    exception when others then raise exception 'اختار الشهر'; end;
    return jsonb_build_object('month', to_char(m, 'YYYY-MM'), 'can_cost', see_cost, 'rows', coalesce((select jsonb_agg(z order by z->>'sort' desc, z->>'item') from (
        select jsonb_build_object('item', i.name, 'inventory_item_id', i.id, 'temp', i.pending_review, 'unit', max(x.unit), 'times', count(*),
          'quantity', sum(x.quantity), 'total', case when see_cost then sum(x.total) end, 'sort', lpad(count(*)::text, 6, '0') || lpad(round(sum(x.quantity))::text, 9, '0')) z
          from clinic_reception.pharmacy_purchases x join public.inventory_items i on i.id = x.inventory_item_id
         where x.workspace_id = ws and x.status <> 'rejected' and (x.created_at at time zone 'Africa/Cairo')::date >= m
           and (x.created_at at time zone 'Africa/Cairo')::date < (m + interval '1 month')::date
         group by i.id, i.name, i.pending_review) s), '[]'::jsonb),
      'total', case when see_cost then (select coalesce(sum(x.total), 0) from clinic_reception.pharmacy_purchases x where x.workspace_id = ws and x.status <> 'rejected'
           and (x.created_at at time zone 'Africa/Cairo')::date >= m and (x.created_at at time zone 'Africa/Cairo')::date < (m + interval '1 month')::date) end);
  elsif p_action = 'set_limit' then
    if not fin then raise exception 'حد الموافقة للحسابات' using errcode = '42501'; end if;
    begin lim := (p->>'limit')::numeric; exception when others then lim := null; end;
    if lim is null or lim < 0 or lim > 1000000 then raise exception 'اكتب الحد بالجنيه'; end if;
    update clinic_reception.pharmacy_settings set approval_limit = lim, updated_by = me, updated_at = now() where id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (ws, me, 'pharmacy_limit', null, jsonb_build_object('limit', lim));
    return jsonb_build_object('limit', lim);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_pharmacy_review(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_pharmacy_review(uuid, text, jsonb) to authenticated;
-- >>> END migration body <<<
create temp table ph_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on ph_live to authenticated; grant usage on sequence ph_live_n_seq to authenticated;
do $$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; mz uuid; ws uuid; pr record; svc uuid; pat uuid; loc uuid; it uuid; sh uuid;
  ap uuid; vis uuid; ord uuid; r jsonb; r2 jsonb; err text; hint text; c0 numeric; c1 numeric; s0 numeric; s1 numeric; sb0 numeric; sb1 numeric;
  rc text := mazen::text || '/pharmacy-dryrun-' || replace(gen_random_uuid()::text, '-', '') || '.jpg'; tok uuid := gen_random_uuid();
  acc text; tmp uuid; temp_flag boolean; inv0 numeric; inv1 numeric; st text; sup uuid; lst jsonb;
  big uuid; big2 uuid; rv record; reg record; other record; dir text; mk numeric; opened boolean := false; pid uuid;
  today date := (now() at time zone 'Africa/Cairo' - interval '4 hours')::date;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into mz from public.admins where user_id = mazen and active limit 1;
  -- a provider + a simple service of his department (no device), a patient with nothing booked around now
  select p.id, p.department into pr from clinic_reception.providers p where p.workspace_id = ws and p.active
     and exists (select 1 from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false)
                   and not coalesce(s.requires_device, false) and s.department = p.department and s.price > 0)
   order by p.name limit 1;
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false)
     and not coalesce(s.requires_device, false) and s.department = pr.department and s.price > 0 order by s.minutes, s.name limit 1;
  select x.id into pat from clinic_reception.patients x where x.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  select l.id into loc from clinic_reception.locations l where l.workspace_id = ws and l.inventory_location_id is not null
     and clinic_reception.consume_location_ok(ws, pr.department, l.id) order by (l.name = 'فرعي مستلزمات تمريض') desc, l.name limit 1;
  select i.id into it from clinic_reception.items i join public.inventory_items v on v.id = i.inventory_item_id
   where i.workspace_id = ws and v.active and not v.pending_review order by v.patient_billable desc, i.name limit 1;
  select id into sup from public.inventory_suppliers where name = 'صيدليات خارجية';
  insert into ph_live(step, expected, actual, ok) values ('setup', 'Mazen + provider/service + patient + store + item + supplier',
    'mazen '||(mz is not null)||' · '||coalesce(pr.department,'—')||' · svc '||(svc is not null)||' · pat '||(pat is not null)||' · store '||(loc is not null)||' · item '||(it is not null)||' · supplier '||(sup is not null),
    mz is not null and svc is not null and pat is not null and loc is not null and it is not null and sup is not null);
  if mz is null or svc is null or pat is null or loc is null or it is null or sup is null then return; end if;
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', rc);   -- rolled back with everything else

  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat, 'provider_id', pr.id, 'service_id', svc, 'same_day_ok', true, 'source', 'unknown', 'source_evidence', 'unknown'), gen_random_uuid());
    ap := (r->>'id')::uuid;
    r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'session'), gen_random_uuid()); vis := (r->>'id')::uuid;
    err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  select id into ord from clinic_reception.orders where visit_id = vis order by created_at limit 1;
  insert into ph_live(step, expected, actual, ok) values ('P0 Mazen: walk-in + arrive (the service being executed)', 'ok', err, err = 'ok' and ord is not null);
  if ord is null then return; end if;

  -- P1 existing item + «درج ورديتي»
  select s.id into sh from clinic_finance.shifts s where s.cashier_id = mz and s.status = 'open' and s.ended_at is null and not s.is_main order by s.opened_at desc limit 1;
  if sh is not null then c0 := clinic_finance.shift_cash(sh); end if;
  select coalesce(sum(m.quantity_delta), 0) into s0 from public.inventory_movements m join clinic_reception.items i on i.inventory_item_id = m.item_id join clinic_reception.locations l on l.inventory_location_id = m.location_id where i.id = it and l.id = loc;
  execute 'set local role authenticated'; hint := null;
  begin r := public.clinic_reception_pharmacy_buy(ws, jsonb_build_object('order_id', ord, 'location_id', loc, 'item_id', it, 'quantity', 1, 'unit_cost', 1, 'pharmacy', 'dry-run صيدلية', 'paid_from', 'drawer', 'receipt_path', rc), gen_random_uuid()); err := 'ok';
  exception when others then err := 'refused: ' || sqlerrm; get stacked diagnostics hint = pg_exception_hint; r := null; end;
  execute 'reset role';
  if r is not null then
    c1 := clinic_finance.shift_cash(sh);
    select coalesce(sum(m.quantity_delta), 0) into s1 from public.inventory_movements m join clinic_reception.items i on i.inventory_item_id = m.item_id join clinic_reception.locations l on l.inventory_location_id = m.location_id where i.id = it and l.id = loc;
    select string_agg(l.account || ':' || l.debit || '/' || l.credit, ' ' order by l.debit desc) into acc from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'pharmacy_purchase' and e.source_id = (r->>'purchase_id')::uuid and e.shift_id = sh;
    insert into ph_live(step, expected, actual, ok) values ('P1 existing item + my drawer (1 × 1.00)', 'posted · Dr 1131 / Cr drawer on Mazen shift · cash −1 · stock +1',
      (r->>'status')||' · '||coalesce(acc,'no entry')||' · cash '||c0||'→'||c1||' · stock '||s0||'→'||s1,
      r->>'status' = 'posted' and acc like '1131:1.00/0%' and c1 = c0 - 1 and s1 = s0 + 1);
  else
    insert into ph_live(step, expected, actual, ok) values ('P1 existing item + my drawer (1 × 1.00)', case when sh is null then 'refused · pharmacy_no_shift (Mazen has no open shift now)' else 'posted' end,
      err||' · '||coalesce(hint,''), sh is null and hint = 'pharmacy_no_shift' or (sh is not null and c0 < 1 and hint = 'pharmacy_over_cash'));
  end if;

  -- P2 NEW temporary item + «الخزنة الرئيسية» (supplier «صيدليات خارجية»)
  sb0 := clinic_finance.supplier_balance(sup);
  execute 'set local role authenticated';
  begin r := public.clinic_reception_pharmacy_buy(ws, jsonb_build_object('order_id', ord, 'location_id', loc, 'item_name', 'صنف تجربة dry-run ' || left(replace(gen_random_uuid()::text, '-', ''), 6), 'unit', 'قطعة',
      'quantity', 1, 'unit_cost', 2, 'pharmacy', 'dry-run صيدلية', 'paid_from', 'supplier', 'receipt_path', rc), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; r := null; end;
  execute 'reset role';
  tmp := (r->>'item_id')::uuid; sb1 := clinic_finance.supplier_balance(sup);
  select v.pending_review and v.patient_billable into temp_flag from clinic_reception.items i join public.inventory_items v on v.id = i.inventory_item_id where i.id = tmp;
  select string_agg(l.account || ':' || l.debit || '/' || l.credit, ' ' order by l.debit desc) into acc from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'pharmacy_purchase' and e.source_id = (r->>'purchase_id')::uuid;
  insert into ph_live(step, expected, actual, ok) values ('P2 new temp item + main treasury later (1 × 2.00)', 'posted · temp item (pending_review, billable) · Dr 1131 / Cr 2111 · «صيدليات خارجية» +2',
    err||' · '||coalesce(r->>'status','')||' · temp '||coalesce(temp_flag::text,'—')||' · '||coalesce(acc,'no entry')||' · supplier '||sb0||'→'||sb1,
    err = 'ok' and r->>'status' = 'posted' and temp_flag and acc = '1131:2.00/0.00 2111:0.00/2.00' and sb1 = sb0 + 2);

  -- P3 «من جيبي» + token replay
  execute 'set local role authenticated';
  begin r := public.clinic_reception_pharmacy_buy(ws, jsonb_build_object('order_id', ord, 'location_id', loc, 'item_id', it, 'quantity', 1, 'unit_cost', 3, 'pharmacy', 'dry-run صيدلية', 'paid_from', 'employee', 'receipt_path', rc), tok);
        r2 := public.clinic_reception_pharmacy_buy(ws, jsonb_build_object('order_id', ord, 'location_id', loc, 'item_id', it, 'quantity', 1, 'unit_cost', 3, 'pharmacy', 'dry-run صيدلية', 'paid_from', 'employee', 'receipt_path', rc), tok); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; r := null; end;
  execute 'reset role';
  select string_agg(l.account || ':' || l.debit || '/' || l.credit, ' ' order by l.debit desc) into acc from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'pharmacy_purchase' and e.source_id = (r->>'purchase_id')::uuid;
  insert into ph_live(step, expected, actual, ok) values ('P3 existing item + my pocket (1 × 3.00), same token twice', 'posted · Dr 1131 / Cr 2135 · replay = same purchase, one entry',
    err||' · '||coalesce(r->>'status','')||' · '||coalesce(acc,'no entry')||' · replay '||coalesce((r2->>'purchase_id' = r->>'purchase_id')::text,'—'),
    err = 'ok' and r->>'status' = 'posted' and acc = '1131:3.00/0.00 2135:0.00/3.00' and r2->>'purchase_id' = r->>'purchase_id' and (r2->>'duplicate')::boolean);

  -- P4 > 500 → needs_approval
  execute 'set local role authenticated';
  begin r := public.clinic_reception_pharmacy_buy(ws, jsonb_build_object('order_id', ord, 'location_id', loc, 'item_id', it, 'quantity', 1, 'unit_cost', 600, 'pharmacy', 'dry-run صيدلية', 'paid_from', 'employee', 'receipt_path', rc), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; r := null; end;
  execute 'reset role';
  insert into ph_live(step, expected, actual, ok) values ('P4 one purchase of 600 (> 500)', 'needs_approval', err||' · '||coalesce(r->>'status','')||' · '||coalesce(r->>'approval_reason',''),
    err = 'ok' and r->>'status' = 'needs_approval');
  big := (r->>'purchase_id')::uuid;

  -- P5 «تنفيذ» consumes the temp item at its sale price (a nurse is named as performer: harmless before «مين نفّذ الخدمة؟» #1069, required by it for nursing services)
  select amount into inv0 from clinic_reception.invoices where order_id = ord;
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', ord, 'location_id', loc, 'additional_confirmed', true, 'materials', jsonb_build_array(jsonb_build_object('item_id', tmp, 'quantity', 1)), 'material_note', 'dry-run')
      || coalesce((select jsonb_build_object('performer_id', a.id) from public.admins a where a.active and a.role in ('nursing','head_nursing') order by a.role = 'nursing' desc limit 1), '{}'::jsonb), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  select o.status into st from clinic_reception.orders o where o.id = ord;
  select amount into inv1 from clinic_reception.invoices where order_id = ord;
  insert into ph_live(step, expected, actual, ok) values ('P5 Mazen «تنفيذ» with the bought temp item', 'completed · invoice + sale price of the temp item',
    err||' · '||coalesce(st,'')||' · invoice '||coalesce(inv0::text,'—')||'→'||coalesce(inv1::text,'—')||' · sale '||coalesce((select sale_price::text from clinic_reception.items where id = tmp),'—'),
    err = 'ok' and st = 'completed' and inv1 = coalesce(inv0, (select price * quantity from clinic_reception.orders where id = ord)) + (select sale_price from clinic_reception.items where id = tmp));

  -- P6 review is not for reception
  execute 'set local role authenticated'; hint := null;
  begin lst := public.clinic_reception_pharmacy_review(ws, 'list', '{}'::jsonb); hint := 'allowed'; exception when others then get stacked diagnostics hint = returned_sqlstate; end;
  execute 'reset role';
  insert into ph_live(step, expected, actual, ok) values ('P6 Mazen opens the review list', '42501', coalesce(hint,''), hint = '42501');
  -- P7 «درج ورديتي» that SUCCEEDS: Mazen's open shift (or one opened inside this transaction on a reception register), cash seeded
  --    inside the transaction if needed, then 1 × 1.00 from the drawer → Dr 1131 / Cr cash on HIS shift, cash −1
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  select s.id into sh from clinic_finance.shifts s where s.cashier_id = mz and s.status = 'open' and s.ended_at is null and not s.is_main order by s.opened_at desc limit 1;
  if sh is null then
    -- the register reception actually uses (latest non-main reception shift), else any non-main receive/both register
    select g.* into reg from clinic_finance.shifts x join clinic_finance.registers g on g.id = x.register_id join public.admins a on a.id = x.cashier_id
     where not x.is_main and a.role = 'reception' order by x.opened_at desc limit 1;
    if reg.id is null then
      select g.* into reg from clinic_finance.registers g where coalesce(to_jsonb(g)->>'treasury_kind','') <> 'main' and coalesce(to_jsonb(g)->>'direction','both') in ('receive','both') order by g.id limit 1;
    end if;
    begin sh := public.clinic_booking_shift('open', jsonb_build_object('register_id', reg.id), gen_random_uuid()); opened := true; err := 'opened by clinic_booking_shift';
    exception when others then err := 'clinic_booking_shift refused: ' || left(sqlerrm, 90); end;
    if sh is null and reg.id is not null then
      -- test-only fallback (rolled back): the same row clinic_booking_shift inserts
      insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book)
      values (reg.id, mz, gen_random_uuid(), coalesce((select sum(l.debit - l.credit) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
                                                        join clinic_finance.shifts sx on sx.id = e.shift_id where sx.register_id = reg.id and l.account = '1111'), 0))
      returning id into sh;
      opened := true; err := err || ' → opened directly (test only, rolled back)';
    end if;
    insert into ph_live(step, expected, actual, ok) values ('P7 setup: open a shift for Mazen inside the transaction', 'a shift', coalesce(err,'')||' · register '||coalesce(reg.id::text,'—')||' · shift '||coalesce(sh::text,'—'), sh is not null);
  end if;
  if sh is not null and clinic_finance.shift_cash(sh) < 5 then
    perform clinic_finance.post('collection', gen_random_uuid(), 'dry-run seed cash (rolled back)', sh, '1111', '2150', 10);
  end if;
  c0 := clinic_finance.shift_cash(sh); err := null;
  execute 'set local role authenticated'; hint := null; r := null;
  begin r := public.clinic_reception_pharmacy_buy(ws, jsonb_build_object('order_id', ord, 'location_id', loc, 'item_id', it, 'quantity', 1, 'unit_cost', 1, 'pharmacy', 'dry-run صيدلية', 'paid_from', 'drawer', 'receipt_path', rc), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; get stacked diagnostics hint = pg_exception_hint; end;
  execute 'reset role';
  c1 := clinic_finance.shift_cash(sh); pid := (r->>'purchase_id')::uuid;
  select string_agg(l.account || ':' || l.debit || '/' || l.credit, ' ' order by l.debit desc) into acc from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'pharmacy_purchase' and e.source_id = pid;
  insert into ph_live(step, expected, actual, ok) values ('P7 my drawer, success (shift '||case when opened then 'opened in this transaction' else 'already open' end||')',
    'posted · Dr 1131 / Cr the drawer''s cash account on Mazen''s shift · cash −1',
    coalesce(err,'')||' · '||coalesce(hint,'')||' · '||coalesce(r->>'status','')||' · '||coalesce(acc,'no entry')||' · entry shift = his '||coalesce((select (e.shift_id = sh)::text from clinic_finance.entries e where e.source='pharmacy_purchase' and e.source_id = pid),'—')||' · cash '||coalesce(c0::text,'—')||'→'||coalesce(c1::text,'—'),
    coalesce(err = 'ok' and r->>'status' = 'posted' and acc like '1131:1.00/0.00 %:0.00/1.00' and c1 = c0 - 1
      and (select e.shift_id = sh from clinic_finance.entries e where e.source='pharmacy_purchase' and e.source_id = pid), false));

  -- P8 another employee can't spend from Mazen's drawer: another active reception user (no shift of his own here) → refused; and the
  --    door itself refuses Mazen's shift for a purchase that is not his
  select a.id, a.user_id into other from public.admins a where a.active and a.user_id is not null and a.id <> mz and a.role = 'reception'
     and not exists (select 1 from clinic_finance.shifts s where s.cashier_id = a.id and s.status = 'open' and s.ended_at is null and not s.is_main) order by a.id limit 1;
  if other.id is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', other.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', other.user_id::text, true);
    execute 'set local role authenticated'; hint := null;
    begin perform public.clinic_reception_pharmacy_buy(ws, jsonb_build_object('order_id', ord, 'location_id', loc, 'item_id', it, 'quantity', 1, 'unit_cost', 1, 'pharmacy', 'dry-run صيدلية', 'paid_from', 'drawer', 'shift_id', sh, 'receipt_path', rc), gen_random_uuid()); err := 'spent';
    exception when others then err := 'refused'; get stacked diagnostics hint = pg_exception_hint; end;
    execute 'reset role';
  else err := 'no other reception user'; end if;
  insert into ph_live(step, expected, actual, ok) values ('P8 another reception user → «درج ورديتي» (even naming Mazen''s shift)', 'refused (own shift only)',
    err||' · '||coalesce(hint,''), err = 'refused' or other.id is null);
  insert into ph_live(step, expected, actual, ok) values ('P8b the door with Mazen''s shift for a purchase that is not a drawer purchase of his', 'false',
    coalesce(clinic_finance.pharmacy_drawer_ok(big, sh, 600)::text,'null')||' · '||coalesce(clinic_finance.pharmacy_drawer_ok(gen_random_uuid(), sh, 1)::text,'null'),
    not clinic_finance.pharmacy_drawer_ok(big, sh, 600) and not clinic_finance.pharmacy_drawer_ok(gen_random_uuid(), sh, 1));

  -- P9 the door opened nothing else: a cash-out from the drawer with source pharmacy_purchase but no matching purchase, and an
  --    ordinary non-pharmacy cash-out, both go through the same checks as before; the existing «مصروفات الوردية» path still works
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  select coalesce(to_jsonb(g)->>'direction','both') into dir from clinic_finance.shifts s join clinic_finance.registers g on g.id = s.register_id where s.id = sh;
  dir := coalesce(dir, 'no shift');
  -- (a) a fake pharmacy_purchase cash-out and (b) an ordinary cash-out must behave EXACTLY the same (the door only opens for a real
  --     drawer purchase of the shift's own cashier). Each runs in its own savepoint so a success is undone right away.
  begin perform clinic_finance.post('pharmacy_purchase', gen_random_uuid(), 'dry-run fake', sh, '1131', '1111', 1); err := 'POSTED'; raise exception 'undo';
  exception when others then if err is distinct from 'POSTED' or sqlerrm <> 'undo' then err := 'refused: ' || left(sqlerrm, 70); end if; end;
  hint := err; err := null;
  begin perform clinic_finance.post('dryrun_manual', gen_random_uuid(), 'dry-run manual cash-out', sh, '5216', '1111', 1); err := 'POSTED'; raise exception 'undo';
  exception when others then if err is distinct from 'POSTED' or sqlerrm <> 'undo' then err := 'refused: ' || left(sqlerrm, 70); end if; end;
  insert into ph_live(step, expected, actual, ok) values ('P9a/b drawer cash-out: fake pharmacy_purchase vs ordinary source (register '||dir||')',
    'same outcome for both · '||case when dir = 'receive' then 'both refused (receive-only)' else 'register allows pay' end||' · not a shift-ownership refusal',
    'fake: '||coalesce(hint,'—')||' | ordinary: '||coalesce(err,'—'),
    sh is not null and hint = err and coalesce(hint,'') not like '%تخصك%' and (dir <> 'receive' or hint like 'refused%'));
  execute 'set local role authenticated';
  begin r := public.clinic_finance_shift_expense('spend', jsonb_build_object('token', gen_random_uuid(), 'shift_id', sh, 'item', 'tips', 'amount', 1, 'reason', 'dry-run tips', 'vendor', '')); err := 'ok';
  exception when others then err := 'refused: ' || left(sqlerrm, 80); end;
  execute 'reset role';
  insert into ph_live(step, expected, actual, ok) values ('P9c «مصروفات الوردية» (tips 1.00) on the same drawer still works', 'ok (or its own limit message, as before)',
    err||' · '||coalesce((select string_agg(l.account||':'||l.debit||'/'||l.credit,' ' order by l.debit desc) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='shift_expense' and e.source_id=(r->>'id')::uuid),''),
    err = 'ok' or err like 'refused: %الهامش%' or err like 'refused: %مقفول%' or err like 'refused: %الحد%' or err like 'refused: %does not exist%');

  -- P10 approval: the 600 purchase (P4) — Mazen can't approve his own; a super admin approves it; a second one is rejected with a reason
  execute 'set local role authenticated'; hint := null;
  begin perform public.clinic_reception_pharmacy_review(ws, 'approve', jsonb_build_object('id', big)); err := 'approved';
  exception when others then err := 'refused'; get stacked diagnostics hint = returned_sqlstate; end;
  execute 'reset role';
  insert into ph_live(step, expected, actual, ok) values ('P10a Mazen approves his own 600 purchase', 'refused · 42501', err||' · '||coalesce(hint,''), err = 'refused' and hint = '42501');
  execute 'set local role authenticated';
  begin r := public.clinic_reception_pharmacy_buy(ws, jsonb_build_object('order_id', ord, 'location_id', loc, 'item_id', it, 'quantity', 1, 'unit_cost', 700, 'pharmacy', 'dry-run صيدلية', 'paid_from', 'employee', 'receipt_path', rc), gen_random_uuid()); big2 := (r->>'purchase_id')::uuid;
  exception when others then big2 := null; end;
  execute 'reset role';
  select a.id, a.user_id into rv from public.admins a where a.active and a.user_id is not null and a.id <> mz and a.role = 'super_admin' order by a.id limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', rv.user_id, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rv.user_id::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_reception_pharmacy_review(ws, 'approve', jsonb_build_object('id', big)); err := 'ok';
        perform public.clinic_reception_pharmacy_review(ws, 'reject', jsonb_build_object('id', big2, 'note', 'dry-run: سعر مش منطقي')); err := err || ' · ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  insert into ph_live(step, expected, actual, ok) values ('P10b super admin approves the 600 / rejects a 700 with a reason', 'approved · rejected · entries already posted at purchase (not reversed)',
    err||' · '||coalesce((select status from clinic_reception.pharmacy_purchases where id = big),'—')||' · '||coalesce((select status from clinic_reception.pharmacy_purchases where id = big2),'—')
      ||' · entries '||(select count(*) from clinic_finance.entries e where e.source = 'pharmacy_purchase' and e.source_id in (big, big2)),
    err = 'ok · ok' and (select status from clinic_reception.pharmacy_purchases where id = big) = 'approved' and (select status from clinic_reception.pharmacy_purchases where id = big2) = 'rejected'
      and (select count(*) from clinic_finance.entries e where e.source = 'pharmacy_purchase' and e.source_id in (big, big2)) = 2);

  -- P11 the sale price of the new temp item (info): highest buy cost × (1 + standard markup)
  if to_regclass('clinic_finance.inventory_pricing_settings') is not null then execute 'select markup_percent from clinic_finance.inventory_pricing_settings limit 1' into mk; end if;
  mk := coalesce(mk, (select markup from clinic_reception.items where id = tmp));
  insert into ph_live(step, expected, actual, ok) values ('P11 temp item sale price = buy × (1 + standard markup) (info)', '2.00 × (1 + markup%)',
    'standard markup '||coalesce(mk::text,'—')||'% · sale '||coalesce((select sale_price::text from clinic_reception.items where id = tmp),'—')||' · expected '||coalesce(round(2*(1+mk/100),2)::text,'—'),
    (select sale_price from clinic_reception.items where id = tmp) = round(2*(1+coalesce(mk,0)/100),2));
end $$;
select step, expected, actual, ok from ph_live order by n;
rollback;
