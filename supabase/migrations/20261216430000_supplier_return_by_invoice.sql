-- «مرتجع من فاتورة» + «إشعار مدين» — step (C). Owner 2026-12-16 «موافق على مرحلة (ج) المرتجع والإشعار المدين». Needs step A
-- (20261216410000); built after step B (20261216420000) in the same series.
--   * One return = one batch (clinic_finance.supplier_return_batches) on ONE supplier invoice, with 1..30 of its received lines, each
--     quantity ≤ received − already returned (pending + approved). Each line is the existing supplier_return request of
--     clinic_finance_supplier_command (unchanged): its approval takes the stock out of the store it was received in, reduces the
--     supplier's balance (supplier_events) and posts 2111/1131 (+ cost variance) exactly as today; maker ≠ checker and the store
--     permission stay as they are. public.clinic_finance_supplier_return: context / request / pending / review (the whole batch at once).
--   * One debit note per return: DN-YYYY-NNNNNN now numbers returns (a batch, or a single older return), and print_dn lists all its
--     approved lines with the invoice and what is left on it.
-- Exact rollback: supabase/rollbacks/20261216430000_supplier_return_by_invoice.rollback.sql (refuses once a batch exists).
begin;

do $$
begin
  if to_regclass('clinic_finance.supplier_return_batches') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_supplier_invoices(text,jsonb)') is null or to_regprocedure('clinic_finance.supplier_action_rows()') is null then
    raise exception 'طبّق فواتير الموردين (20261216410000) الأول'; end if;
  if to_regprocedure('public.clinic_finance_supplier_command(text,jsonb,uuid)') is null then raise exception 'مكونات مرتجعات الموردين مش موجودة'; end if;
end $$;

create table clinic_finance.supplier_return_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.supplier_return_saved_defs enable row level security;
revoke all on clinic_finance.supplier_return_saved_defs from public, anon, authenticated;
insert into clinic_finance.supplier_return_saved_defs
  select s, pg_get_functiondef(s::regprocedure) from unnest(array['clinic_finance.supplier_action_rows()', 'public.clinic_finance_supplier_invoices(text,jsonb)']) s;

create table clinic_finance.supplier_return_batches(
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references clinic_finance.supplier_receipts(id),
  reason text not null check (length(btrim(reason)) between 3 and 500),
  created_by uuid not null references public.admins(id),
  token uuid not null,
  created_at timestamptz not null default now(),
  unique (created_by, token));
alter table clinic_finance.supplier_return_batches enable row level security;
revoke all on clinic_finance.supplier_return_batches from public, anon, authenticated;

-- 1. debit-note numbers per return (a batch, or one older single return); payment voucher numbers unchanged
create or replace function clinic_finance.supplier_action_rows() returns table(id uuid, kind text, no text, supplier_id uuid, movement_id uuid,
  quantity numeric, amount numeric, method text, reference text, note text, status text, created_at timestamptz, reviewed_at timestamptz,
  created_by text, reviewed_by text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with a as (
    select x.*, coalesce(x.payload->>'batch', x.id::text) doc from clinic_finance.supplier_actions x
     where x.kind in ('supplier_payment', 'supplier_refund', 'supplier_return')),
  sp as (
    select a.id, 'SP-' || to_char(coalesce(a.reviewed_at, a.created_at) at time zone 'Africa/Cairo', 'YYYY') || '-' ||
           lpad((row_number() over (partition by extract(year from coalesce(a.reviewed_at, a.created_at) at time zone 'Africa/Cairo')
                                     order by coalesce(a.reviewed_at, a.created_at), a.id))::text, 6, '0') no
      from a where a.kind = 'supplier_payment' and a.status = 'approved'),
  dn as (
    select d.doc, 'DN-' || to_char(d.t at time zone 'Africa/Cairo', 'YYYY') || '-' ||
           lpad((row_number() over (partition by extract(year from d.t at time zone 'Africa/Cairo') order by d.t, d.doc))::text, 6, '0') no
      from (select a.doc, min(coalesce(a.reviewed_at, a.created_at)) t from a where a.kind = 'supplier_return' and a.status = 'approved' group by a.doc) d)
  select a.id, a.kind, case when a.status = 'approved' then coalesce(sp.no, dn.no) end, a.supplier_id, a.movement_id, a.quantity,
         case when a.kind = 'supplier_return' then round(a.quantity * coalesce(m.unit_cost, 0), 2) else a.amount end,
         a.method, a.reference, a.note, a.status, a.created_at, a.reviewed_at, c.name, r.name
    from a left join sp on sp.id = a.id left join dn on dn.doc = a.doc and a.kind = 'supplier_return'
    left join public.inventory_movements m on m.id = a.movement_id
    left join public.admins c on c.id = a.created_by left join public.admins r on r.id = a.reviewed_by
$$;
revoke all on function clinic_finance.supplier_action_rows() from public, anon, authenticated;

-- all approved lines of the return an action belongs to (for the debit note)
create function clinic_finance.supplier_return_doc(p_action uuid) returns jsonb language sql stable security definer
set search_path = pg_catalog, public as $$
  with me as (select coalesce(payload->>'batch', id::text) doc from clinic_finance.supplier_actions where id = p_action),
  l as (select a.id, a.quantity, m.unit_cost, m.quantity_delta received, it.name item, it.base_unit unit, a.note, round(a.quantity * m.unit_cost, 2) amount
          from clinic_finance.supplier_actions a join me on coalesce(a.payload->>'batch', a.id::text) = me.doc
          join public.inventory_movements m on m.id = a.movement_id join public.inventory_items it on it.id = m.item_id
         where a.kind = 'supplier_return' and a.status = 'approved')
  select jsonb_build_object('lines', coalesce((select jsonb_agg(jsonb_build_object('item', item, 'unit', unit, 'received', received, 'quantity', quantity,
           'unit_cost', unit_cost, 'amount', amount) order by item) from l), '[]'),
         'amount', (select coalesce(sum(amount), 0) from l),
         'reason', coalesce((select b.reason from clinic_finance.supplier_return_batches b join me on b.id::text = me.doc), (select note from l limit 1)))
$$;
revoke all on function clinic_finance.supplier_return_doc(uuid) from public, anon, authenticated;

do $$
declare d text; p text; n int;
  a text := $a$                    where m.id = act.movement_id);$a$;
  b text := $b$                    where m.id = act.movement_id) || clinic_finance.supplier_return_doc(act.id);$b$;
begin
  d := pg_get_functiondef('public.clinic_finance_supplier_invoices(text,jsonb)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'clinic_finance_supplier_invoices print_dn anchor found % times (expected 1, md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $$;
revoke all on function public.clinic_finance_supplier_invoices(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_invoices(text, jsonb) to authenticated;

-- 2. the return by invoice
create function public.clinic_finance_supplier_return(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; rc clinic_finance.supplier_receipts%rowtype; bt clinic_finance.supplier_return_batches%rowtype; x jsonb; mv public.inventory_movements%rowtype;
  q numeric; tok uuid; why text; n int := 0; ok boolean; loc uuid; done numeric;
begin
  p := coalesce(p, '{}');
  if p_action = 'context' then
    me := clinic_finance.require_access('view');
    select * into rc from clinic_finance.supplier_receipts where id = nullif(p->>'receipt_id', '')::uuid;
    if not found then raise exception 'الفاتورة مش موجودة'; end if;
    select m.location_id into loc from public.inventory_movements m where m.reference_type = 'purchase' and m.reference_id = rc.order_id
       and m.movement_type = 'receipt' and m.created_at = rc.created_at limit 1;
    return jsonb_build_object('reference', rc.reference, 'supplier', (select name from public.inventory_suppliers where id = rc.supplier_id),
      'can_request', clinic_finance.allowed('create') and coalesce(public.inventory_location_can(loc, 'manage'), false),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('movement_id', m.id, 'item', it.name, 'unit', it.base_unit, 'received', m.quantity_delta,
                  'unit_cost', m.unit_cost, 'returned', rq.qq, 'left', m.quantity_delta - rq.qq) order by it.name, m.id), '[]')
                  from public.inventory_movements m join public.inventory_items it on it.id = m.item_id
                  cross join lateral (select coalesce(sum(a.quantity), 0) qq from clinic_finance.supplier_actions a
                                       where a.movement_id = m.id and a.kind = 'supplier_return' and a.status in ('pending', 'approved')) rq
                 where m.reference_type = 'purchase' and m.reference_id = rc.order_id and m.movement_type = 'receipt' and m.created_at = rc.created_at));

  elsif p_action = 'request' then
    me := clinic_finance.require_access('create');
    tok := nullif(p->>'token', '')::uuid;
    if tok is null then raise exception 'طلب غير صالح'; end if;
    perform pg_advisory_xact_lock(hashtextextended('supplier-return:' || me || ':' || tok, 0));
    select * into bt from clinic_finance.supplier_return_batches where created_by = me and token = tok;
    if found then return jsonb_build_object('id', bt.id, 'repeat', true); end if;
    select * into rc from clinic_finance.supplier_receipts where id = nullif(p->>'receipt_id', '')::uuid;
    if not found then raise exception 'الفاتورة مش موجودة'; end if;
    why := btrim(coalesce(p->>'reason', ''));
    if length(why) < 3 then raise exception 'اكتب سبب الإرجاع (3 حروف على الأقل)'; end if;
    if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') not between 1 and 30 then raise exception 'اختار صنف واحد على الأقل'; end if;
    if (select count(distinct e->>'movement_id') from jsonb_array_elements(p->'lines') e) <> jsonb_array_length(p->'lines') then raise exception 'الصنف متكرر'; end if;
    for x in select * from jsonb_array_elements(p->'lines') loop
      select * into mv from public.inventory_movements where id = nullif(x->>'movement_id', '')::uuid and reference_type = 'purchase'
         and reference_id = rc.order_id and movement_type = 'receipt' and created_at = rc.created_at;
      if not found then raise exception 'الصنف مش من الفاتورة دي'; end if;
      q := nullif(x->>'quantity', '')::numeric;
      if q is null or q <= 0 or q::text in ('NaN', 'Infinity', '-Infinity') or q <> round(q, 3) then raise exception 'راجع الكمية المرتجعة'; end if;
      select coalesce(sum(quantity), 0) into done from clinic_finance.supplier_actions where movement_id = mv.id and kind = 'supplier_return' and status in ('pending', 'approved');
      if q > mv.quantity_delta - done then raise exception 'الكمية المرتجعة أكبر من المستلم ناقص اللي اترجع قبل كده (%)', mv.quantity_delta - done; end if;
    end loop;
    insert into clinic_finance.supplier_return_batches(receipt_id, reason, created_by, token) values (rc.id, why, me, tok) returning * into bt;
    for x in select * from jsonb_array_elements(p->'lines') loop
      perform public.clinic_finance_supplier_command('request', jsonb_build_object('kind', 'supplier_return', 'movement_id', x->>'movement_id',
        'quantity', (x->>'quantity')::numeric, 'reference', 'مرتجع فاتورة ' || rc.reference, 'note', why, 'batch', bt.id),
        md5(tok::text || (x->>'movement_id'))::uuid);
      n := n + 1;
    end loop;
    return jsonb_build_object('id', bt.id, 'lines', n);

  elsif p_action = 'pending' then
    me := clinic_finance.require_access('view');
    return jsonb_build_object('can_review', clinic_finance.allowed('review'), 'me', me,
      'returns', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'receipt_id', b.receipt_id, 'reference', r.reference, 'supplier', s.name,
                    'reason', b.reason, 'at', b.created_at, 'by', ad.name, 'mine', b.created_by = me,
                    'lines', (select jsonb_agg(jsonb_build_object('item', it.name, 'quantity', a.quantity, 'amount', round(a.quantity * m.unit_cost, 2)) order by it.name)
                                from clinic_finance.supplier_actions a join public.inventory_movements m on m.id = a.movement_id
                                join public.inventory_items it on it.id = m.item_id where a.payload->>'batch' = b.id::text and a.status = 'pending'),
                    'amount', (select sum(round(a.quantity * m.unit_cost, 2)) from clinic_finance.supplier_actions a join public.inventory_movements m on m.id = a.movement_id
                                where a.payload->>'batch' = b.id::text and a.status = 'pending')) order by b.created_at), '[]')
                    from clinic_finance.supplier_return_batches b join clinic_finance.supplier_receipts r on r.id = b.receipt_id
                    join public.inventory_suppliers s on s.id = r.supplier_id left join public.admins ad on ad.id = b.created_by
                   where exists (select 1 from clinic_finance.supplier_actions a where a.payload->>'batch' = b.id::text and a.status = 'pending')));

  elsif p_action = 'review' then
    me := clinic_finance.require_access('review');
    select * into bt from clinic_finance.supplier_return_batches where id = nullif(p->>'id', '')::uuid for update;
    if not found then raise exception 'المرتجع مش موجود'; end if;
    ok := (p->>'approve')::boolean;
    if ok is null or length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اختار القرار واكتب ملاحظة (3 حروف على الأقل)'; end if;
    for x in select to_jsonb(a) from clinic_finance.supplier_actions a where a.payload->>'batch' = bt.id::text and a.status = 'pending' order by a.created_at, a.id loop
      perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', x->>'id', 'approve', ok, 'note', p->>'note'), null);
      n := n + 1;
    end loop;
    if n = 0 then raise exception 'المرتجع ده اتاخد فيه قرار خلاص'; end if;
    return jsonb_build_object('id', bt.id, 'lines', n, 'approved', ok,
      'debit_note', (select a.no from clinic_finance.supplier_action_rows() a join clinic_finance.supplier_actions y on y.id = a.id
                      where y.payload->>'batch' = bt.id::text and a.status = 'approved' limit 1),
      'action_id', (select a.id from clinic_finance.supplier_actions a where a.payload->>'batch' = bt.id::text and a.status = 'approved' limit 1));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_supplier_return(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_return(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
commit;
