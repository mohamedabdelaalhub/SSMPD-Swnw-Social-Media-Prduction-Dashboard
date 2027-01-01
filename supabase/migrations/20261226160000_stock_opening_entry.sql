-- «رصيد افتتاحي للمخزون» (via the main chat, 2026-12-26: the owner approved the picture and the draft; the goods were bought before the dashboard).
-- The opening quantities entered the stores without an entry in the books, so account 1131 is lower than the stores by exactly their value.
-- New: clinic_finance_stock_opening(state | moves | request | review). The server works the amount out; nobody types it.
--   request: accountant or financial manager. review: general manager or super_admin, never the one who asked.
--   On approval, dated that day: Dr 1131 / Cr 3199. Profit, cash and the quantities do not change.
-- Every opening movement that entered is kept by its id (stock_opening_moves.movement_id is the primary key), so it can never enter twice. A later opening
-- file is offered alone. What was read is what is posted: if the movements changed since, both request and approval refuse (hint «stale»).
-- Rollback: supabase/rollbacks/20261226160000_stock_opening_entry.rollback.sql. Live dry-run: tests/stock-opening-live-rollback.sql
begin;
set local lock_timeout = '5s';

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.stock_openings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.inventory_movements') is null or to_regclass('clinic_finance.manual_batches') is null or to_regprocedure('clinic_finance.lock_day()') is null
     or to_regprocedure('clinic_finance.require_access(text)') is null or to_regprocedure('clinic_finance.supplier_opening_branch_ok()') is null
     or to_regprocedure('public.default_branch_id()') is null or to_regprocedure('public.clinic_review_inbox()') is null then
    raise exception 'مكونات المخزون أو الحسابات مش موجودة'; end if;
  if (select count(*) from clinic_finance.accounts where code in ('1131', '3199')) <> 2 then raise exception 'الحساب 1131 أو 3199 مش موجود في الشجرة'; end if;
end $$;

create table clinic_finance.stock_openings(
  id uuid primary key default gen_random_uuid(),
  token uuid not null unique,
  amount numeric(14,2) not null check (amount > 0),
  moves int not null check (moves > 0),
  mark text not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  requested_by uuid not null references public.admins(id),
  requested_at timestamptz not null default now(),
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text,
  entry_id uuid references clinic_finance.entries(id),
  check (reviewed_by is null or reviewed_by <> requested_by),
  check ((status = 'approved') = (entry_id is not null))
);
create unique index stock_openings_one_pending on clinic_finance.stock_openings((true)) where status = 'pending';
create table clinic_finance.stock_opening_moves(
  movement_id uuid primary key references public.inventory_movements(id),
  opening_id uuid not null references clinic_finance.stock_openings(id),
  amount numeric not null
);
create index stock_opening_moves_opening on clinic_finance.stock_opening_moves(opening_id);
alter table clinic_finance.stock_openings enable row level security;
alter table clinic_finance.stock_opening_moves enable row level security;
revoke all on clinic_finance.stock_openings from public, anon, authenticated;
revoke all on clinic_finance.stock_opening_moves from public, anon, authenticated;

-- the opening movements that are not in the books yet. «mark» = exactly these movements with these quantities and costs
create function clinic_finance.stock_opening_waiting(out amount numeric, out moves int, out no_cost int, out from_file int, out file_amount numeric, out mark text)
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(round(sum(m.quantity_delta * m.unit_cost), 2), 0), count(*)::int, (count(*) filter (where m.unit_cost = 0))::int, (count(*) filter (where m.reference_type = 'import'))::int,
         coalesce(round(sum(m.quantity_delta * m.unit_cost) filter (where m.reference_type = 'import'), 2), 0),
         md5(coalesce(string_agg(m.id || ':' || m.quantity_delta || ':' || m.unit_cost, ',' order by m.id), ''))
    from public.inventory_movements m
   where m.movement_type = 'opening_balance' and not exists (select 1 from clinic_finance.stock_opening_moves x where x.movement_id = m.id)
$$;
revoke all on function clinic_finance.stock_opening_waiting() from public, anon, authenticated;

-- a clinic-wide opening entry that already carries the stock would double it
create function clinic_finance.stock_opening_elsewhere() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.manual_batches b, jsonb_array_elements(case when jsonb_typeof(b.payload->'lines') = 'array' then b.payload->'lines' else '[]'::jsonb end) l
                  where b.kind = 'opening' and b.status in ('pending', 'approved') and l->>'account' = '1131')
$$;
revoke all on function clinic_finance.stock_opening_elsewhere() from public, anon, authenticated;

create function public.clinic_finance_stock_opening(p_action text, p jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid; x clinic_finance.stock_openings%rowtype; q record; ok boolean; txt text; e1 uuid; total numeric; n int; branch_ok boolean;
  may_ask boolean := public.has_role('accountant') or public.has_role('financial_manager'); may_decide boolean := public.has_role('general_manager') or public.has_role('super_admin');
begin
  branch_ok := clinic_finance.supplier_opening_branch_ok();
  if p_action in ('state', 'moves') then
    me := clinic_finance.require_access('view');
    if not branch_ok then raise exception 'رصيد المخزون الافتتاحي للفرع الرئيسي بس' using errcode = '42501'; end if;
    if p_action = 'moves' then
      begin x.id := (p->>'id')::uuid; exception when others then x.id := null; end;
      return (select coalesce(jsonb_agg(jsonb_build_object('item', i.name, 'unit', i.base_unit, 'store', l.name, 'quantity', m.quantity_delta, 'cost', m.unit_cost,
                       'value', round(m.quantity_delta * m.unit_cost, 2), 'at', m.occurred_at) order by i.name, l.name, m.id), '[]'::jsonb)
                from public.inventory_movements m join public.inventory_items i on i.id = m.item_id join public.inventory_locations l on l.id = m.location_id
                left join clinic_finance.stock_opening_moves c on c.movement_id = m.id
               where m.movement_type = 'opening_balance' and c.opening_id is not distinct from x.id);
    end if;
    select * into q from clinic_finance.stock_opening_waiting();
    select * into x from clinic_finance.stock_openings where status = 'pending';
    return jsonb_build_object('amount', q.amount, 'moves', q.moves, 'no_cost', q.no_cost, 'file_moves', q.from_file, 'file_amount', q.file_amount, 'mark', q.mark,
      'can_request', may_ask and clinic_finance.allowed('create'), 'can_review', may_decide, 'elsewhere', clinic_finance.stock_opening_elsewhere(),
      'pending', case when x.id is not null then jsonb_build_object('id', x.id, 'amount', x.amount, 'moves', x.moves, 'by', (select a.name from public.admins a where a.id = x.requested_by),
         'at', x.requested_at, 'mine', x.requested_by = me, 'changed', x.mark <> q.mark) end,
      'done', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'amount', o.amount, 'moves', o.moves, 'by', (select a.name from public.admins a where a.id = o.requested_by),
         'approved_by', (select a.name from public.admins a where a.id = o.reviewed_by), 'at', o.reviewed_at, 'entry_no', e.event_no, 'entry_id', e.id) order by o.reviewed_at desc), '[]'::jsonb)
         from clinic_finance.stock_openings o join clinic_finance.entries e on e.id = o.entry_id where o.status = 'approved'),
      -- the goods as the stores value them, plus what is on its way between two stores
      'stores', (select coalesce(round(sum(s.v), 2), 0) from (select case when sum(m.quantity_delta) > 0 then greatest(0, sum(m.quantity_delta * m.unit_cost)) else 0 end v
                   from public.inventory_movements m group by m.location_id, m.item_id, m.lot_id) s),
      'moving', (select greatest(0, -coalesce(round(sum(m.quantity_delta * m.unit_cost), 2), 0)) from public.inventory_movements m where m.movement_type in ('transfer_out', 'transfer_in')),
      'ledger', (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l where l.account = '1131'));
  end if;

  if p_action is null or p_action not in ('request', 'review') then raise exception 'طلب غير معروف'; end if;
  me := clinic_finance.require_access(case p_action when 'request' then 'create' else 'review' end);
  if p_action = 'request' and not may_ask then raise exception 'الطلب للمحاسب أو المدير المالي' using errcode = '42501'; end if;
  if p_action = 'review' and not may_decide then raise exception 'الموافقة للمدير العام أو صاحب المركز' using errcode = '42501'; end if;
  if not branch_ok then raise exception 'رصيد المخزون الافتتاحي للفرع الرئيسي بس' using errcode = '42501'; end if;
  perform clinic_finance.lock_day();

  if p_action = 'request' then
    if p_token is null then raise exception 'مفتاح الطلب ناقص. اقفل الشاشة وافتحها تاني'; end if;
    select * into x from clinic_finance.stock_openings where token = p_token;
    if found then
      if x.requested_by <> me or x.mark is distinct from p->>'mark' then raise exception 'مفتاح الطلب مكرر'; end if;
      return jsonb_build_object('id', x.id, 'status', x.status, 'amount', x.amount, 'moves', x.moves);
    end if;
    if exists (select 1 from clinic_finance.stock_openings where status = 'pending') then raise exception 'فيه طلب متقدّم ومستني الموافقة' using hint = 'stale'; end if;
    if clinic_finance.stock_opening_elsewhere() then raise exception 'المخزون داخل في القيد الافتتاحي العام، ومينفعش يتسجل مرتين'; end if;
    select * into q from clinic_finance.stock_opening_waiting();
    if q.moves = 0 or q.amount <= 0 then raise exception 'مفيش رصيد افتتاحي مستني يتسجل' using hint = 'stale'; end if;
    if q.mark is distinct from p->>'mark' then raise exception 'الرقم اتغيّر من وقت ما فتحت الشاشة. افتحها تاني' using hint = 'stale'; end if;
    insert into clinic_finance.stock_openings(token, amount, moves, mark, requested_by) values (p_token, q.amount, q.moves, q.mark, me) returning * into x;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'stock_opening_requested', x.id, jsonb_build_object('amount', x.amount, 'moves', x.moves));
    return jsonb_build_object('id', x.id, 'status', x.status, 'amount', x.amount, 'moves', x.moves);
  end if;

  begin x.id := (p->>'id')::uuid; ok := (p->>'approve')::boolean; exception when others then ok := null; end;
  select * into x from clinic_finance.stock_openings where id = x.id for update;
  if not found or ok is null then raise exception 'الطلب مش موجود'; end if;
  if x.status <> 'pending' then
    if x.reviewed_by = me and (x.status = 'approved') = ok then return jsonb_build_object('id', x.id, 'status', x.status, 'amount', x.amount, 'moves', x.moves); end if;
    raise exception 'الطلب ده اتقرر قبل كده' using hint = 'stale'; end if;
  if x.requested_by = me then raise exception 'الموافقة لازم من شخص غير اللي طلب' using errcode = '42501'; end if;
  txt := left(btrim(coalesce(p->>'note', '')), 1000);
  if not ok then
    if length(txt) < 3 then raise exception 'اكتب سبب الرفض (3 حروف على الأقل)'; end if;
    update clinic_finance.stock_openings set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = txt where id = x.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'stock_opening_rejected', x.id, jsonb_build_object('note', txt));
    return jsonb_build_object('id', x.id, 'status', 'rejected');
  end if;
  if clinic_finance.stock_opening_elsewhere() then raise exception 'المخزون داخل في القيد الافتتاحي العام، ومينفعش يتسجل مرتين. ارفض الطلب'; end if;
  select * into q from clinic_finance.stock_opening_waiting();
  if q.mark <> x.mark or q.amount <> x.amount then raise exception 'حركات المخزون اتغيّرت من بعد الطلب. ارفضه واطلبوا واحد جديد' using hint = 'stale'; end if;
  -- the movements are taken and counted in one statement: what is covered is what is posted
  with taken as (insert into clinic_finance.stock_opening_moves(movement_id, opening_id, amount)
      select m.id, x.id, m.quantity_delta * m.unit_cost from public.inventory_movements m
       where m.movement_type = 'opening_balance' and not exists (select 1 from clinic_finance.stock_opening_moves c where c.movement_id = m.id) returning amount)
    select round(sum(taken.amount), 2), count(*)::int into total, n from taken;
  if total is distinct from x.amount or n is distinct from x.moves then raise exception 'حركات المخزون اتغيّرت من بعد الطلب. ارفضه واطلبوا واحد جديد' using hint = 'stale'; end if;
  insert into clinic_finance.entries(source, source_id, description, created_by, branch_id)
    values ('stock_opening', x.id, 'رصيد افتتاحي للمخزون — ' || n || ' حركة', me, public.default_branch_id()) returning id into e1;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e1, '1131', total, 0), (e1, '3199', 0, total);
  update clinic_finance.stock_openings set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(txt, ''), entry_id = e1 where id = x.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'stock_opening_approved', x.id, jsonb_build_object('amount', total, 'moves', n, 'entry', e1));
  return jsonb_build_object('id', x.id, 'status', 'approved', 'amount', total, 'moves', n);
end $$;
revoke all on function public.clinic_finance_stock_opening(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_stock_opening(text, jsonb, uuid) to authenticated;

-- the inbox: the waiting request, for the two roles that decide and for the one who asked
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_stock_opening;
revoke all on function clinic_finance.review_inbox_before_stock_opening() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- stock_opening wrapper
declare r jsonb := clinic_finance.review_inbox_before_stock_opening(); me uuid := public.my_admin_id(); y jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin
    select jsonb_agg(jsonb_build_object('source', 'stock_opening', 'kind', 'stock_opening', 'id', x.id, 'amount', x.amount, 'count', x.moves, 'by', a.name, 'at', x.requested_at,
             'mine', x.requested_by = me, 'rpc', 'clinic_finance_stock_opening', 'action', 'review')), count(*) filter (where x.requested_by <> me)
      into y, n from clinic_finance.stock_openings x join public.admins a on a.id = x.requested_by
     where x.status = 'pending' and clinic_finance.supplier_opening_branch_ok()
       and (x.requested_by = me or public.has_role('general_manager') or public.has_role('super_admin'));
    if y is null then return r; end if;
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || y);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;
