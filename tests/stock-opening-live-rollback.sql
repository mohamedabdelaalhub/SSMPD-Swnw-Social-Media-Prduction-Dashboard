-- live dry-run of 20261226160000_stock_opening_entry: everything is undone at the end. Invented people, items and amounts; no real person is signed in.
-- The opening movements already in the stores are read together with the invented ones, so the rows below say only right or wrong, never the live amount.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f';
create temp table _check0 on commit drop as select rule, id from clinic_finance.cash_check();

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

create temp table _w(k text primary key, id uuid not null default gen_random_uuid(), u uuid not null default gen_random_uuid()) on commit drop;
insert into _w(k) values ('desk'), ('accountant'), ('manager'), ('general'), ('owner');
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'soe-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, email, name, role, active) select id, u, 'soe-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k || ' (rollback)',
  case k when 'owner' then 'super_admin' when 'general' then 'general_manager' when 'manager' then 'financial_manager' when 'accountant' then 'accountant' else 'reception' end, true from _w;
insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update) select id, 'accounting', true, true, true from _w where k in ('accountant', 'manager');
insert into public.admin_active_branch(admin_id, branch_id) select id, public.default_branch_id() from _w where public.default_branch_id() is not null on conflict (admin_id) do update set branch_id = excluded.branch_id;
create function pg_temp.w(p text) returns uuid language sql as $f$ select id from _w where k = p $f$;
create function pg_temp.call(p_who text, p_action text, p jsonb default '{}', p_token uuid default null) returns jsonb language plpgsql as $f$
declare s text; v jsonb; m text; hh text; home text := current_user; begin
  select u::text into s from _w where k = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', s, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', s, true), set_config('role', 'authenticated', true);
  begin
    if p_action = 'inbox' then v := public.clinic_review_inbox(); else v := public.clinic_finance_stock_opening(p_action, p, p_token); end if;
  exception when others then get stacked diagnostics m = message_text, hh = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', hh); end;
  perform set_config('role', home, true), set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.bal(p_account text) returns numeric language sql as $f$ select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = p_account $f$;

do $t$
declare s0 jsonb; s jsonb; v jsonb; x jsonb; y jsonb; it uuid := gen_random_uuid(); loc uuid; r1 uuid; r2 uuid; tok uuid := gen_random_uuid(); e0 bigint; a0 numeric; b0 numeric; q0 numeric; n0 int; late uuid := gen_random_uuid(); t0 timestamptz;
begin
  s0 := pg_temp.call('accountant', 'state');
  insert into _r values (1, not s0 ? 'error' and (s0->>'can_request')::boolean and not (s0->>'can_review')::boolean and jsonb_array_length(s0->'done') = 0, 'an accountant opens the screen: ' || coalesce(s0->>'error', 'ok'));
  insert into _r values (2, round((s0->>'stores')::numeric + (s0->>'moving')::numeric - (s0->>'ledger')::numeric - (s0->>'amount')::numeric, 2) between -1 and 1,
    'today the stores are above the books by exactly the opening (within 1): ' || case when round((s0->>'stores')::numeric + (s0->>'moving')::numeric - (s0->>'ledger')::numeric - (s0->>'amount')::numeric, 2) = 0 then 'exact' else 'a small or a real difference is left' end);
  select id into loc from public.inventory_locations where kind = 'central' order by created_at limit 1;
  insert into public.inventory_items(id, name, base_unit, created_by) values (it, 'صنف تجربة ' || left(it::text, 8), 'قطعة', pg_temp.w('owner'));
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (it, loc, 'opening_balance', 10, 60, 'opening', 'تجربة (rollback)', pg_temp.w('owner')),
    (it, loc, 'opening_balance', 4, 2.5, 'import', 'تجربة (rollback)', pg_temp.w('owner'));
  s := pg_temp.call('manager', 'state');
  insert into _r values (3, (s->>'amount')::numeric - (s0->>'amount')::numeric = 610 and (s->>'moves')::int - (s0->>'moves')::int = 2 and s->>'ledger' = s0->>'ledger', 'two invented opening movements add 610 to what waits; the books did not move');
  v := pg_temp.call('desk', 'state'); insert into _r values (4, v ? 'error', 'a receptionist is refused');
  t0 := clock_timestamp(); v := pg_temp.call('manager', 'moves');
  insert into _r values (5, jsonb_array_length(v) = (s->>'moves')::int, 'the list holds every movement, read in ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
  e0 := (select count(*) from clinic_finance.entries); a0 := pg_temp.bal('1131'); b0 := pg_temp.bal('3199'); q0 := (select sum(quantity_delta) from public.inventory_movements); n0 := (pg_temp.call('general', 'inbox')#>>'{counts,requests}')::int;

  insert into _r values (6, (pg_temp.call('general', 'request', jsonb_build_object('mark', s->>'mark'), gen_random_uuid())) ? 'error' and (pg_temp.call('accountant', 'request', '{"mark":"x"}', gen_random_uuid()))->>'hint' = 'stale', 'the general manager does not ask; an old figure is refused');
  v := pg_temp.call('accountant', 'request', jsonb_build_object('mark', s->>'mark'), tok); r1 := (v->>'id')::uuid; x := pg_temp.call('accountant', 'request', jsonb_build_object('mark', s->>'mark'), tok);
  insert into _r values (7, v->>'status' = 'pending' and x->>'id' = v->>'id' and (pg_temp.call('manager', 'request', jsonb_build_object('mark', s->>'mark'), gen_random_uuid())) ? 'error' and (select count(*) from clinic_finance.entries) = e0,
    'asked once, nothing posted: ' || coalesce(v->>'error', ''));
  v := pg_temp.call('general', 'inbox'); x := pg_temp.call('accountant', 'inbox'); y := pg_temp.call('manager', 'inbox');
  insert into _r values (8, (v#>>'{counts,requests}')::int = n0 + 1 and exists (select 1 from jsonb_array_elements(v->'requests') z where z->>'id' = r1::text and not (z->>'mine')::boolean)
    and exists (select 1 from jsonb_array_elements(x->'requests') z where z->>'id' = r1::text and (z->>'mine')::boolean) and not exists (select 1 from jsonb_array_elements(y->'requests') z where z->>'id' = r1::text), 'the row is with the general manager and the one who asked, not with a financial manager');
  x := jsonb_build_object('id', r1, 'approve', true);
  insert into _r values (9, (pg_temp.call('manager', 'review', x)) ? 'error' and (pg_temp.call('accountant', 'review', x)) ? 'error', 'a financial manager and an accountant cannot approve');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from _w where k = 'owner'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', (select u::text from _w where k = 'owner'), true);
  update public.admins set role = 'general_manager' where id = pg_temp.w('accountant'); v := pg_temp.call('accountant', 'review', x); perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from _w where k = 'owner'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', (select u::text from _w where k = 'owner'), true); update public.admins set role = 'accountant' where id = pg_temp.w('accountant'); perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  insert into _r values (10, v->>'error' like '%غير اللي طلب%', 'the one who asked cannot approve, even as general manager: ' || coalesce(v->>'error', 'APPROVED'));
  insert into public.inventory_movements(id, item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (late, it, loc, 'opening_balance', 1, 60, 'opening', 'تجربة (rollback)', pg_temp.w('owner'));
  v := pg_temp.call('general', 'review', x); y := pg_temp.call('general', 'review', jsonb_build_object('id', r1, 'approve', false, 'note', 'الحركات اتغيّرت'));
  insert into _r values (11, v->>'hint' = 'stale' and y->>'status' = 'rejected' and (select count(*) from clinic_finance.entries) = e0, 'a movement added after the request: approval refused, the request can be refused, nothing posted');

  s := pg_temp.call('manager', 'state'); v := pg_temp.call('manager', 'request', jsonb_build_object('mark', s->>'mark'), gen_random_uuid()); r2 := (v->>'id')::uuid;
  y := pg_temp.call('owner', 'review', jsonb_build_object('id', r2, 'approve', true)); v := pg_temp.call('owner', 'review', jsonb_build_object('id', r2, 'approve', true));
  insert into _r values (12, y->>'status' = 'approved' and v->>'status' = 'approved' and (select count(*) from clinic_finance.entries) = e0 + 1, 'another person approves; a second press posts nothing more: ' || coalesce(y->>'error', ''));
  insert into _r values (13, pg_temp.bal('1131') - a0 = (s->>'amount')::numeric and pg_temp.bal('3199') - b0 = -(s->>'amount')::numeric and (select sum(quantity_delta) from public.inventory_movements) = q0 + 1,
    'one entry: 1131 up, 3199 the other side, by the amount on the screen; the quantities did not move');
  insert into _r values (14, (select e.business_date = clinic_reception.business_day(now()) and e.branch_id is not distinct from public.default_branch_id() and e.shift_id is null from clinic_finance.entries e where e.source = 'stock_opening' and e.source_id = r2)
    and not exists (select 1 from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.source_id = r2 and l.account not in ('1131', '3199')), 'dated the work day of the approval (before 4 am = the day before, like every entry), on the main branch, no other account');
  s := pg_temp.call('accountant', 'state');
  insert into _r values (15, (s->>'amount')::numeric = 0 and (s->>'moves')::int = 0 and s#>>'{done,0,id}' = r2::text and (pg_temp.call('accountant', 'request', jsonb_build_object('mark', s->>'mark'), gen_random_uuid())) ? 'error', '«recorded already»: nothing waits and it cannot be asked again');
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by) values (it, loc, 'opening_balance', 2, 5, 'import', 'تجربة (rollback)', pg_temp.w('owner'));
  s := pg_temp.call('accountant', 'state'); insert into _r values (16, (s->>'amount')::numeric = 10 and (s->>'moves')::int = 1, 'a later opening file is offered alone');
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from _w where k = 'owner'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', (select u::text from _w where k = 'owner'), true);
  insert into public.inventory_movements(item_id, location_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, note, created_by) values (it, loc, 'count_adjustment', -1, 60, 'count', gen_random_uuid(), 'تجربة (rollback)', pg_temp.w('owner'));
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  v := pg_temp.call('accountant', 'state'); insert into _r values (17, v->>'amount' = s->>'amount' and v->>'mark' = s->>'mark', 'a count difference does not change the opening');
  insert into _r values (18, (select count(*) from clinic_finance.audit where entity_id in (r1, r2)) = 4, 'every step is in the audit');
exception when others then insert into _r values (99, false, 'stopped: ' || sqlerrm);
end $t$;
insert into _r select 19, count(*) = 0, 'the nightly check has no new row: ' || coalesce(string_agg(z.rule, ', '), 'none') from clinic_finance.cash_check() z
  where not exists (select 1 from _check0 o where o.rule = z.rule and o.id = z.id);
insert into _r select 20, not has_table_privilege('authenticated', 'clinic_finance.stock_openings', 'select') and not has_table_privilege('authenticated', 'clinic_finance.stock_opening_moves', 'select')
  and not has_function_privilege('anon', 'public.clinic_finance_stock_opening(text,jsonb,uuid)', 'execute'), 'the tables are closed, the function is for signed-in people only';
delete from clinic_finance.stock_opening_moves; delete from clinic_finance.stock_openings;

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.stock_openings') is null then raise exception 'مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.stock_openings where status = 'approved') then raise exception 'رصيد المخزون الافتتاحي متسجّل في الدفتر. الرجوع عن الملف ده ممنوع'; end if;
end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_stock_opening() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_stock_opening(text, jsonb, uuid);
drop function clinic_finance.stock_opening_elsewhere();
drop function clinic_finance.stock_opening_waiting();
drop table clinic_finance.stock_opening_moves;
drop table clinic_finance.stock_openings;
-- <<< rollback <<<
insert into _r select 21, not exists (
    (select sig, h, acl from _before except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f')
    union all
    (select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f' except select sig, h, acl from _before)),
  'the rollback restores every function and grant exactly';
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r order by n;
rollback;
