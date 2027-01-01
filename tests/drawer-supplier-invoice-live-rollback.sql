-- LIVE dry-run of 20261224390000_drawer_supplier_invoice (ends in ROLLBACK, nothing is kept). Run the WHOLE file as postgres, before the apply, after closing:
-- the drawer steps hold the finance day lock until the rollback. Throwaway people, supplier, item, invoices and drawer only. Prints t/f rows. Expected: every row t.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table dsi_res(chk text, ok boolean, detail text) on commit drop;
create temp table dsi_ctx(k text primary key, v uuid) on commit drop;
create temp table dsi_keep(k text primary key, j jsonb) on commit drop;
-- one call the way the browser makes it, signed in as that person; a refusal comes back as {"error": …, "hint": …}
create function pg_temp.as_(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text := (select a.user_id::text from public.admins a join dsi_ctx c on c.v = a.id where c.k = p_who); v jsonb; m text; h text; home text := current_user;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute format('select public.%I($1, $2)', p_fn) into v using p_action, p;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', m, 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.defs() returns jsonb language sql as $f$
  select jsonb_object_agg(p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), ''))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') and (p.proname ~ '^supplier_' or p.proname ~ 'drawer') $f$;
do $$ declare r text[]; u uuid; a uuid; g uuid; acct text; tag text := left(gen_random_uuid()::text, 8); b uuid; s uuid; sh uuid; e uuid; it uuid; o uuid; i int; loc uuid; begin
  foreach r slice 1 in array array[['maker', 'super_admin'], ['acc', 'accountant'], ['cash', 'reception']] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dsi-dryrun-' || r[1] || tag || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'dsi-dryrun-' || r[1] || tag || '@invalid.test', 'تجربة (rollback) ' || r[1] || tag, r[2], true) returning id into a;
    insert into dsi_ctx values (r[1], a);
  end loop;
  insert into dsi_ctx values ('cashuser', u);
  select x.branch_id into b from clinic_finance.registers x where x.treasury_kind = 'main' order by x.created_at limit 1;
  insert into public.admin_branches(admin_id, branch_id) values (a, b) on conflict do nothing;
  select x.id into g from clinic_finance.registers x where x.assigned_to = a and x.treasury_kind = 'collection';
  if g is null then
    acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0');
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'درج تجربة (rollback) ' || tag, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values ('درج تجربة (rollback) ' || tag, 0, a, 'collection', acct, a, (select m.id from clinic_finance.registers m where m.treasury_kind = 'main' order by m.created_at limit 1), b) returning id into g;
  end if;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (g, a, gen_random_uuid(), 0) returning id into sh; insert into dsi_ctx values ('shift', sh);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', sh, a) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 2000, 0), (e, '4110', 0, 2000);
  -- a supplier with two received invoices: 500 and 300
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = (select v from dsi_ctx where k = 'maker')), true);
  insert into public.inventory_suppliers(name) values ('مورد تجربة (rollback) ' || tag) returning id into s; insert into dsi_ctx values ('sup', s);
  insert into public.inventory_items(name, created_by) values ('صنف تجربة (rollback) ' || tag, a) returning id into it;
  select l.id into loc from public.inventory_locations l where l.kind = 'central';
  for i in 1 .. 2 loop
    insert into public.inventory_requests(request_type, status, requester_id, supplier_name) values ('purchase', 'completed', a, 'مورد تجربة (rollback) ' || tag) returning id into o;
    insert into public.inventory_movements(item_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by, location_id) values (it, 'receipt', 1, case i when 1 then 500 else 300 end, 'purchase', o, a, loc);
    insert into clinic_finance.supplier_receipts(supplier_id, order_id, reference, payload, created_by, token, invoice_date) values (s, o, 'T-INV-' || i, '{}', a, gen_random_uuid(), (now() at time zone 'Africa/Cairo')::date - 3 + i) returning id into e;
    insert into dsi_ctx values ('inv' || i, e);
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', u::text || '/drw-dryrun.jpg');
end $$;
create function pg_temp.id_(p text) returns text language sql as $f$ select v::text from dsi_ctx where k = p $f$;
create function pg_temp.ask(p_amount numeric, p_inv jsonb default null) returns jsonb language sql as $f$
  select pg_temp.as_('cash', 'clinic_finance_drawer_request', 'request', jsonb_strip_nulls(jsonb_build_object('kind', 'supplier', 'supplier_id', pg_temp.id_('sup'), 'amount', p_amount, 'reason', 'تجربة فاتورة مورد',
    'evidence', pg_temp.id_('cashuser') || '/drw-dryrun.jpg', 'token', gen_random_uuid(), 'invoices', p_inv))) $f$;
create function pg_temp.inv(p text, p_amount numeric) returns jsonb language sql as $f$ select jsonb_build_object('id', pg_temp.id_(p), 'amount', p_amount) $f$;
create function pg_temp.open_(p text) returns numeric language sql as $f$ select clinic_finance.supplier_invoice_open(pg_temp.id_(p)::uuid) $f$;

-- before: the fault as it is today
do $$ declare q jsonb; begin
  insert into dsi_keep values ('defs', pg_temp.defs());
  q := pg_temp.ask(100); q := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true));
  q := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'pay', jsonb_build_object('id', q->>'id'));
  insert into dsi_keep values ('old', q);
  insert into dsi_res values ('01 today: a paid drawer payment leaves both invoices fully open', q->>'status' = 'paid' and pg_temp.open_('inv1') = 500 and pg_temp.open_('inv2') = 300, coalesce(q->>'error', ''));
end $$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.drawer_request_invoices') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['public.clinic_finance_drawer_request(text,jsonb)', 'clinic_finance.drawer_request_before_pay_less(text,jsonb)', 'clinic_finance.drawer_row_merge(jsonb)',
      'clinic_finance.supplier_invoice_rows()', 'clinic_finance.supplier_open_lines(uuid)', 'clinic_finance.supplier_opening_open(uuid)', 'clinic_finance.supplier_opening_reserved(uuid)',
      'clinic_finance.supplier_opening_of(uuid)', 'clinic_finance.supplier_invoice_open(uuid)', 'clinic_finance.require_access(text)'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %', t; end if;
  end loop;
end $$;

create table clinic_finance.drawer_invoice_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.drawer_invoice_saved_defs enable row level security;
revoke all on clinic_finance.drawer_invoice_saved_defs from public, anon, authenticated;

create table clinic_finance.drawer_request_invoices(
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references clinic_finance.drawer_requests(id),
  receipt_id uuid references clinic_finance.supplier_receipts(id),
  opening_id uuid references clinic_finance.supplier_actions(id),
  ord int not null,
  amount numeric(14,2) not null check (amount > 0),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  check (num_nonnulls(receipt_id, opening_id) = 1),
  unique (request_id, receipt_id), unique (request_id, opening_id));
create index drawer_request_invoices_receipt on clinic_finance.drawer_request_invoices(receipt_id);
create index drawer_request_invoices_opening on clinic_finance.drawer_request_invoices(opening_id);
alter table clinic_finance.drawer_request_invoices enable row level security;
revoke all on clinic_finance.drawer_request_invoices from public, anon, authenticated;

-- what drawer requests still waiting to be paid hold of one invoice (or of the opening balance)
create function clinic_finance.drawer_invoice_reserved(p_target uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(i.amount), 0) from clinic_finance.drawer_request_invoices i join clinic_finance.drawer_requests q on q.id = i.request_id
   where (i.receipt_id = p_target or i.opening_id = p_target) and q.status in ('pending', 'first_ok', 'approved')
$$;
revoke all on function clinic_finance.drawer_invoice_reserved(uuid) from public, anon, authenticated;

do $do$
declare r record; d text; n int;
begin
  for r in select * from (values
    ('clinic_finance.supplier_invoice_rows()', $a$coalesce(pay.reserved, 0)$a$, $b$coalesce(pay.reserved, 0) + clinic_finance.drawer_invoice_reserved(rc.id)$b$),
    ('clinic_finance.supplier_opening_reserved(uuid)', $a$select coalesce(sum(a.amount), 0) from$a$, $b$select clinic_finance.drawer_invoice_reserved(p_id) + coalesce(sum(a.amount), 0) from$b$),
    ('clinic_finance.supplier_opening_open(uuid)', $a$select o.amount - coalesce((select$a$, $b$select o.amount - clinic_finance.drawer_invoice_reserved(p_id) - coalesce((select$b$)) v(fn, a, b) loop
    d := pg_get_functiondef(r.fn::regprocedure);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل في % لقيتها % مرة', r.fn, n; end if;
    insert into clinic_finance.drawer_invoice_saved_defs(name, def) values (r.fn, d);
    execute replace(d, r.a, r.b);
    update clinic_finance.drawer_invoice_saved_defs set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = r.fn::regprocedure) where name = r.fn;
  end loop;
end $do$;

-- the invoices of one request, replaced as a whole. The parts must add up to the request and fit what is left on every invoice.
create function clinic_finance.drawer_set_invoices(p_request uuid, p_invoices jsonb, p_by uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare q clinic_finance.drawer_requests%rowtype; e jsonb; o int := 0; target uuid; part numeric; tot numeric := 0; rc uuid; left_ numeric;
begin
  select * into q from clinic_finance.drawer_requests where id = p_request;
  if jsonb_typeof(p_invoices) is distinct from 'array' or jsonb_array_length(p_invoices) = 0 then
    raise exception 'اختار الفاتورة اللي المبلغ ده بيسددها' using hint = 'choose_invoice'; end if;
  if (select count(distinct x->>'id') from jsonb_array_elements(p_invoices) x) <> jsonb_array_length(p_invoices) then raise exception 'الفاتورة متكررة'; end if;
  delete from clinic_finance.drawer_request_invoices where request_id = q.id;
  for e in select x from jsonb_array_elements(p_invoices) x loop
    o := o + 1;
    begin target := (e->>'id')::uuid; part := (e->>'amount')::numeric; exception when others then raise exception 'راجع المبلغ من كل فاتورة'; end;
    if part is null or part <= 0 or part::text in ('NaN', 'Infinity', '-Infinity') or part <> round(part, 2) then raise exception 'راجع المبلغ من كل فاتورة'; end if;
    rc := (select z.id from clinic_finance.supplier_receipts z where z.id = target and z.supplier_id = q.supplier_id);
    if rc is null and clinic_finance.supplier_opening_of(target) is distinct from q.supplier_id then raise exception 'الفاتورة مش للمورد ده'; end if;
    left_ := case when rc is not null then clinic_finance.supplier_invoice_open(target) else clinic_finance.supplier_opening_open(target) end;
    if part > coalesce(left_, 0) then
      raise exception 'المبلغ أكبر من الباقي على الفاتورة % (% جنيه)', coalesce((select z.reference from clinic_finance.supplier_receipts z where z.id = rc), 'رصيد افتتاحي'),
        to_char(greatest(coalesce(left_, 0), 0), 'FM999999990.00') using hint = 'choose_invoice'; end if;
    insert into clinic_finance.drawer_request_invoices(request_id, receipt_id, opening_id, ord, amount, created_by)
      values (q.id, rc, case when rc is null then target end, o, part, p_by);
    tot := tot + part;
  end loop;
  if tot <> q.amount then
    raise exception 'مجموع الفواتير (% جنيه) لازم يساوي مبلغ الطلب (% جنيه)', to_char(tot, 'FM999999990.00'), to_char(q.amount, 'FM999999990.00') using hint = 'choose_invoice'; end if;
end $$;
revoke all on function clinic_finance.drawer_set_invoices(uuid, jsonb, uuid) from public, anon, authenticated;

-- every row the screens read (status, inbox, list, and the answer of each action) carries its invoices
alter function clinic_finance.drawer_row_merge(jsonb) rename to drawer_row_merge_before_invoices;
create function clinic_finance.drawer_row_merge(j jsonb) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.drawer_row_merge_before_invoices(j) || case when jsonb_typeof(j) = 'object' and j->>'kind' = 'supplier' and nullif(j->>'id', '') is not null
    then jsonb_build_object('invoices', (select coalesce(jsonb_agg(jsonb_build_object('id', coalesce(i.receipt_id, i.opening_id), 'kind', case when i.opening_id is null then 'invoice' else 'opening' end,
           'reference', coalesce(z.reference, 'رصيد افتتاحي'), 'amount', i.amount) order by i.ord), '[]'::jsonb)
           from clinic_finance.drawer_request_invoices i left join clinic_finance.supplier_receipts z on z.id = i.receipt_id where i.request_id = (j->>'id')::uuid))
    else '{}'::jsonb end
$$;
revoke all on function clinic_finance.drawer_row_merge(jsonb) from public, anon, authenticated;

alter function public.clinic_finance_drawer_request(text, jsonb) rename to drawer_request_before_invoices;
alter function public.drawer_request_before_invoices(text, jsonb) set schema clinic_finance;
revoke all on function clinic_finance.drawer_request_before_invoices(text, jsonb) from public, anon, authenticated;

create function public.clinic_finance_drawer_request(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q clinic_finance.drawer_requests%rowtype; sup uuid; res jsonb; rest numeric; part numeric; i record; named boolean;
begin
  p := coalesce(p, '{}'::jsonb);

  if p_action = 'supplier_lines' then
    if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
    if not (public.has_role('accountant') or public.has_role('financial_manager') or clinic_finance.allowed('view')
            or exists (select 1 from clinic_finance.shifts s where s.cashier_id = me and s.status = 'open' and s.ended_at is null and not s.is_main)) then
      raise exception 'الفواتير دي للحسابات أو لموظف ورديته مفتوحة' using errcode = '42501'; end if;
    begin sup := (p->>'supplier_id')::uuid; exception when others then sup := null; end;
    if sup is null then raise exception 'اختار المورد'; end if;
    -- what the request itself already holds is free for that same request
    return jsonb_build_object('lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'reference', l.reference, 'day', l.day, 'open', l.open + l.own) order by l.day, l.reference), '[]'::jsonb)
      from (select z.id, z.kind, z.reference, z.day, z.open, coalesce((select sum(h.amount) from clinic_finance.drawer_request_invoices h join clinic_finance.drawer_requests hq on hq.id = h.request_id
                      where hq.id::text = p->>'request_id' and hq.status in ('pending', 'first_ok', 'approved') and z.id in (h.receipt_id, h.opening_id)), 0) own
              from (select v.id, 'invoice'::text kind, v.reference, coalesce(v.invoice_date, (v.received_at at time zone 'Africa/Cairo')::date) as day, v.remaining - v.reserved as open
                      from clinic_finance.supplier_invoice_rows() v where v.supplier_id = sup
                    union all
                    select a.id, 'opening', 'رصيد افتتاحي', (a.payload->>'as_of')::date, clinic_finance.supplier_opening_open(a.id)
                      from clinic_finance.supplier_actions a where clinic_finance.supplier_opening_of(a.id) = sup) z) l
     where l.open + l.own > 0));

  elsif p_action = 'unlinked' then
    perform clinic_finance.require_access('view');
    return jsonb_build_object('can_link', clinic_finance.allowed('create'), 'items', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'request_id', d.id, 'supplier_id', d.supplier_id,
        'supplier', s.name, 'amount', a.amount, 'at', d.paid_at, 'reference', a.reference, 'reason', d.reason, 'evidence', d.evidence, 'by', w.name) order by d.paid_at desc), '[]'::jsonb)
      from clinic_finance.drawer_requests d join clinic_finance.supplier_actions a on a.id = d.linked_id join public.inventory_suppliers s on s.id = d.supplier_id
      left join public.admins w on w.id = d.requested_by
     where d.kind = 'supplier' and d.status = 'paid' and a.status = 'approved' and not exists (select 1 from clinic_finance.supplier_payment_invoices k where k.action_id = a.id)));
  end if;

  if p_action not in ('request', 'review', 'pay') then return clinic_finance.drawer_request_before_invoices(p_action, p); end if;

  -- the same lock «طلب سداد مورد» takes, and in the same order (supplier first, then the day)
  if p_action = 'request' then
    begin sup := case when p->>'kind' = 'supplier' then (p->>'supplier_id')::uuid end; exception when others then sup := null; end;
  else
    select d.supplier_id into sup from clinic_finance.drawer_requests d where d.id::text = p->>'id';
  end if;
  if sup is null then return clinic_finance.drawer_request_before_invoices(p_action, p - 'invoices'); end if;
  perform pg_advisory_xact_lock(hashtextextended('supplier-pay-supplier:' || sup, 0));
  named := jsonb_typeof(p->'invoices') = 'array' and jsonb_array_length(p->'invoices') > 0;

  res := clinic_finance.drawer_request_before_invoices(p_action, p - 'invoices');   -- who may, the amount, the photo, the balance: unchanged
  select * into q from clinic_finance.drawer_requests where id = (res->>'id')::uuid;

  if p_action = 'request' then
    if named and q.status = 'pending' and not exists (select 1 from clinic_finance.drawer_request_invoices x where x.request_id = q.id) then
      perform clinic_finance.drawer_set_invoices(q.id, p->'invoices', me); end if;

  elsif p_action = 'review' then
    if q.status = 'approved' then
      if named then perform clinic_finance.drawer_set_invoices(q.id, p->'invoices', me);
      elsif not exists (select 1 from clinic_finance.drawer_request_invoices x where x.request_id = q.id) then perform clinic_finance.drawer_set_invoices(q.id, null, me);
      end if;
    end if;

  elsif q.status = 'paid' and q.linked_id is not null and not exists (select 1 from clinic_finance.supplier_payment_invoices k where k.action_id = q.linked_id) then
    rest := q.amount;
    for i in select x.* from clinic_finance.drawer_request_invoices x where x.request_id = q.id order by x.ord loop
      exit when rest <= 0;
      part := least(i.amount, rest); rest := rest - part;
      insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, opening_id, amount, created_by) values (q.linked_id, i.receipt_id, i.opening_id, part, me);
      if coalesce(case when i.receipt_id is not null then clinic_finance.supplier_invoice_open(i.receipt_id) else clinic_finance.supplier_opening_open(i.opening_id) end, -1) < 0 then
        raise exception 'الباقي على الفاتورة بقى أقل من المبلغ. الغي الطلب ده واطلب من جديد'; end if;
    end loop;
  end if;
  return clinic_finance.drawer_row_merge(res);
end $$;
revoke all on function public.clinic_finance_drawer_request(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_drawer_request(text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $$ declare q jsonb; r jsonb; v jsonb; a1 text; begin
  v := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'supplier_lines', jsonb_build_object('supplier_id', pg_temp.id_('sup')));
  insert into dsi_res values ('02 the cashier with an open shift reads the two open invoices', jsonb_array_length(v->'lines') = 2 and (v#>>'{lines,0,open}')::numeric = 500, coalesce(v->>'error', ''));
  -- without an invoice
  q := pg_temp.ask(200); r := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true));
  insert into dsi_res values ('03 the desk may ask without an invoice', q->>'status' = 'pending' and q->'invoices' = '[]', coalesce(q->>'error', ''));
  insert into dsi_res values ('04 the approval without an invoice is refused, the request stays waiting', r->>'hint' = 'choose_invoice' and (select d.status from clinic_finance.drawer_requests d where d.id::text = q->>'id') = 'pending', r->>'error');
  r := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true, 'invoices', jsonb_build_array(pg_temp.inv('inv1', 150))));
  insert into dsi_res values ('05 the parts must add up to the amount', r->>'error' like '%150.00%200.00%', r->>'error');
  r := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true, 'invoices', jsonb_build_array(pg_temp.inv('inv1', 200)))); a1 := r->>'id';
  insert into dsi_res values ('06 approved on the first invoice: 200 of it is held, 300 left to ask for', r->>'status' = 'approved' and r#>>'{invoices,0,reference}' = 'T-INV-1' and pg_temp.open_('inv1') = 300, coalesce(r->>'error', ''));
  v := pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'request', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'method', 'bank', 'reference', 'T-1', 'token', gen_random_uuid(), 'invoices', jsonb_build_array(pg_temp.inv('inv1', 301))));
  insert into dsi_res values ('07 «طلب سداد مورد» cannot ask for the held part again', v->>'error' like '%T-INV-1%300%', v->>'error');
  r := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'pay', jsonb_build_object('id', a1));
  insert into dsi_res values ('08 paid: the payment is linked to the invoice, still 300 left on it', r->>'status' = 'paid' and pg_temp.open_('inv1') = 300
    and (select i.paid = 200 and i.reserved = 0 from clinic_finance.supplier_invoice_rows() i where i.id::text = pg_temp.id_('inv1')), coalesce(r->>'error', ''));
  r := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'pay', jsonb_build_object('id', a1));
  insert into dsi_res values ('09 pressing it twice links once', r->>'status' = 'paid' and (select count(*) from clinic_finance.supplier_payment_invoices k join clinic_finance.drawer_requests d on d.linked_id = k.action_id where d.id::text = a1) = 1, coalesce(r->>'error', ''));
  -- two invoices named at the desk, less paid than approved
  q := pg_temp.ask(400, jsonb_build_array(pg_temp.inv('inv2', 300), pg_temp.inv('inv1', 100)));
  insert into dsi_res values ('10 the desk names two invoices; both are held from the request', q->>'status' = 'pending' and pg_temp.open_('inv2') = 0 and pg_temp.open_('inv1') = 200, coalesce(q->>'error', ''));
  v := pg_temp.ask(50, jsonb_build_array(pg_temp.inv('inv2', 50)));
  insert into dsi_res values ('11 a second request on the held invoice is refused', v->>'error' like '%T-INV-2%', v->>'error');
  v := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'supplier_lines', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'request_id', q->>'id'));
  insert into dsi_res values ('12 the accountant sees what this request itself holds as open', (select sum((l->>'open')::numeric) from jsonb_array_elements(v->'lines') l) = 600, coalesce(v->>'error', ''));
  r := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true));
  r := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'pay', jsonb_build_object('id', q->>'id', 'amount', 320, 'note', 'المورد أخد أقل'));
  insert into dsi_res values ('13 paid 320 of 400: the first invoice is closed, 20 goes to the second, the rest is free again', r->>'status' = 'paid' and pg_temp.open_('inv2') = 0 and pg_temp.open_('inv1') = 280, coalesce(r->>'error', ''));
  -- refused and cancelled requests free the invoice
  q := pg_temp.ask(80, jsonb_build_array(pg_temp.inv('inv1', 80))); perform pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', false, 'note', 'تجربة رفض'));
  q := pg_temp.ask(80, jsonb_build_array(pg_temp.inv('inv1', 80))); perform pg_temp.as_('cash', 'clinic_finance_drawer_request', 'cancel', jsonb_build_object('id', q->>'id'));
  insert into dsi_res values ('14 a refused or cancelled request holds nothing', pg_temp.open_('inv1') = 280, pg_temp.open_('inv1')::text);
  -- the old payment
  v := pg_temp.as_('maker', 'clinic_finance_drawer_request', 'unlinked', '{}'); q := (select x from jsonb_array_elements(v->'items') x where x->>'supplier_id' = pg_temp.id_('sup'));
  insert into dsi_res values ('15 only the old payment is in the list of payments without an invoice', (q->>'amount')::numeric = 100 and (select count(*) from jsonb_array_elements(v->'items') x where x->>'supplier_id' = pg_temp.id_('sup')) = 1, coalesce(v->>'error', ''));
  insert into dsi_res values ('15b INFO real payments in that list', true, (jsonb_array_length(v->'items') - 1)::text);
  r := pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'link_old', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'kind', 'action', 'id', q->>'id', 'invoices', jsonb_build_array(pg_temp.inv('inv1', 100))));
  v := pg_temp.as_('maker', 'clinic_finance_drawer_request', 'unlinked', '{}');
  insert into dsi_res values ('16 «اربط بالفواتير» takes it off the list', (r->>'linked')::numeric = 100 and pg_temp.open_('inv1') = 180 and not exists (select 1 from jsonb_array_elements(v->'items') x where x->>'supplier_id' = pg_temp.id_('sup')), coalesce(r->>'error', ''));
  insert into dsi_res values ('17 what is left on the invoices = the supplier balance', pg_temp.open_('inv1') + pg_temp.open_('inv2') = clinic_finance.supplier_balance(pg_temp.id_('sup')::uuid), '');
  v := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'unlinked', '{}'); insert into dsi_res values ('18 the desk cannot read that list', v ? 'error', v->>'error');
  insert into dsi_res select '19 nobody may call the new inner functions directly', not bool_or(has_function_privilege(w, f, 'execute')), '' from unnest(array['anon', 'authenticated']) w,
    unnest(array['clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 'clinic_finance.drawer_invoice_reserved(uuid)', 'clinic_finance.drawer_request_before_invoices(text,jsonb)', 'clinic_finance.drawer_row_merge(jsonb)']) f;
  insert into dsi_res values ('20 the public function: signed-in people only', has_function_privilege('authenticated', 'public.clinic_finance_drawer_request(text,jsonb)', 'execute') and not has_function_privilege('anon', 'public.clinic_finance_drawer_request(text,jsonb)', 'execute'), '');
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.drawer_request_invoices') is null then raise exception 'الملف 20261224390000 مش متطبق'; end if;
  for r in select * from clinic_finance.drawer_invoice_saved_defs loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيرت بعد الملف ده: رجّع اللي بعده الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop function public.clinic_finance_drawer_request(text, jsonb);
alter function clinic_finance.drawer_request_before_invoices(text, jsonb) set schema public;
alter function public.drawer_request_before_invoices(text, jsonb) rename to clinic_finance_drawer_request;
revoke all on function public.clinic_finance_drawer_request(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_drawer_request(text, jsonb) to authenticated;
drop function clinic_finance.drawer_row_merge(jsonb);
alter function clinic_finance.drawer_row_merge_before_invoices(jsonb) rename to drawer_row_merge;
drop function clinic_finance.drawer_set_invoices(uuid, jsonb, uuid);
drop function clinic_finance.drawer_invoice_reserved(uuid);
drop table clinic_finance.drawer_request_invoices;
drop table clinic_finance.drawer_invoice_saved_defs;
-- <<< rollback <<<
insert into dsi_res select '21 the rollback gives every supplier and drawer function back byte for byte, same rights', (select j from dsi_keep where k = 'defs') = pg_temp.defs(), '';
select chk, ok, detail from dsi_res union all select '99 all', bool_and(ok), count(*) filter (where ok is not true) || ' failed' from dsi_res order by 1;
rollback;
