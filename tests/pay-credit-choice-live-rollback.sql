-- LIVE dry-run of 20261224470000_pay_credit_choice (ends in ROLLBACK, nothing is kept). Run the WHOLE file as postgres, before the apply, after closing:
-- the drawer steps hold the finance day lock until the rollback. Throwaway people, supplier, item, invoices and drawer only. Prints t/f rows. Expected: every row t.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table pcc_res(chk text, ok boolean, detail text) on commit drop;
create temp table pcc_ctx(k text primary key, v uuid) on commit drop;
create temp table pcc_keep(k text primary key, j jsonb) on commit drop;
-- one call the way the browser makes it, signed in as that person; a refusal comes back as {"error": …, "hint": …}
create function pg_temp.as_(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text := (select a.user_id::text from public.admins a join pcc_ctx c on c.v = a.id where c.k = p_who); v jsonb; m text; h text; home text := current_user;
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
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') and (p.proname ~ 'supplier' or p.proname ~ 'drawer') $f$;
do $$ declare r text[]; u uuid; a uuid; g uuid; acct text; tag text := left(gen_random_uuid()::text, 8); b uuid; s uuid; sh uuid; e uuid; it uuid; o uuid; i int; loc uuid; begin
  foreach r slice 1 in array array[['maker', 'super_admin'], ['boss', 'super_admin'], ['acc', 'accountant'], ['cash', 'reception']] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'pcc-dryrun-' || r[1] || tag || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'pcc-dryrun-' || r[1] || tag || '@invalid.test', 'تجربة (rollback) ' || r[1] || tag, r[2], true) returning id into a;
    insert into pcc_ctx values (r[1], a);
  end loop;
  insert into pcc_ctx values ('cashuser', u);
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
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (g, a, gen_random_uuid(), 0) returning id into sh; insert into pcc_ctx values ('shift', sh);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', sh, a) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 2000, 0), (e, '4110', 0, 2000);
  -- a supplier with one received invoice of 300
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = (select v from pcc_ctx where k = 'maker')), true);
  insert into public.inventory_suppliers(name) values ('مورد تجربة (rollback) ' || tag) returning id into s; insert into pcc_ctx values ('sup', s);
  insert into public.inventory_items(name, created_by) values ('صنف تجربة (rollback) ' || tag, a) returning id into it;
  select l.id into loc from public.inventory_locations l where l.kind = 'central';
  for i in 2 .. 2 loop
    insert into public.inventory_requests(request_type, status, requester_id, supplier_name) values ('purchase', 'completed', a, 'مورد تجربة (rollback) ' || tag) returning id into o;
    insert into public.inventory_movements(item_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by, location_id) values (it, 'receipt', 1, case i when 1 then 500 else 300 end, 'purchase', o, a, loc);
    insert into clinic_finance.supplier_receipts(supplier_id, order_id, reference, payload, created_by, token, invoice_date) values (s, o, 'T-INV-' || i, '{}', a, gen_random_uuid(), (now() at time zone 'Africa/Cairo')::date - 3 + i) returning id into e;
    insert into pcc_ctx values ('inv' || i, e);
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', u::text || '/drw-dryrun.jpg');
end $$;
create function pg_temp.id_(p text) returns text language sql as $f$ select v::text from pcc_ctx where k = p $f$;
create function pg_temp.ask(p_amount numeric, p_inv jsonb default null) returns jsonb language sql as $f$
  select pg_temp.as_('cash', 'clinic_finance_drawer_request', 'request', jsonb_strip_nulls(jsonb_build_object('kind', 'supplier', 'supplier_id', pg_temp.id_('sup'), 'amount', p_amount, 'reason', 'تجربة سداد صيانة',
    'evidence', pg_temp.id_('cashuser') || '/drw-dryrun.jpg', 'token', gen_random_uuid(), 'invoices', p_inv))) $f$;
create function pg_temp.inv(p text, p_amount numeric) returns jsonb language sql as $f$ select jsonb_build_object('id', pg_temp.id_(p), 'amount', p_amount) $f$;
create function pg_temp.inv_open(p text) returns numeric language sql as $f$ select clinic_finance.supplier_invoice_open(pg_temp.id_(p)::uuid) $f$;

-- «مصروف أو أصل ثابت»، آجل على المورد: asked by one person, approved by another, through the real function
create function pg_temp.credit(p_key text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; v jsonb; begin
  r := pg_temp.as_('maker', 'clinic_finance_asset_choice', 'request', p || jsonb_build_object('funding', 'supplier', 'supplier_id', pg_temp.id_('sup'), 'token', gen_random_uuid()));
  if r ? 'error' then return r; end if;
  insert into pcc_ctx values (p_key, (r->>'id')::uuid);
  v := pg_temp.as_('boss', 'clinic_finance_asset_choice', 'review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'تجربة اعتماد'));
  return v;
end $f$;
create function pg_temp.lines(p_req text default null) returns jsonb language sql as $f$
  select pg_temp.as_('acc', 'clinic_finance_drawer_request', 'supplier_lines', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'request_id', p_req)) $f$;
create function pg_temp.left_(p text) returns numeric language sql as $f$ select coalesce((select (l->>'open')::numeric from jsonb_array_elements(pg_temp.lines()->'lines') l where l->>'id' = pg_temp.id_(p)), 0) $f$;
create function pg_temp.bal() returns numeric language sql as $f$ select clinic_finance.supplier_balance(pg_temp.id_('sup')::uuid) $f$;
create function pg_temp.pay(p_inv jsonb, p_more jsonb default '{}') returns jsonb language sql as $f$
  select pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'request', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'method', 'bank', 'reference', 'T-BANK', 'note', 'تجربة سداد', 'token', gen_random_uuid(), 'invoices', p_inv) || p_more) $f$;

-- before: the fault as it is today
do $$ declare q jsonb; r jsonb; begin
  insert into pcc_keep values ('defs', pg_temp.defs());
  r := pg_temp.credit('fix', jsonb_build_object('choice', 'expense', 'name', 'صيانة تجربة', 'cost', 900, 'supplier_ref', 'T-FIX-1', 'expense_account',
    (select a.code from clinic_finance.accounts a where a.kind = 'expense' and not exists (select 1 from clinic_finance.accounts b where b.code like a.code || '%' and b.code <> a.code) order by a.code limit 1)));
  insert into pcc_res values ('01 a maintenance invoice on credit is on the supplier''s account', r->>'status' = 'approved' and pg_temp.bal() = 1200, coalesce(r->>'error', ''));
  r := pg_temp.credit('dev', jsonb_build_object('choice', 'asset', 'name', 'جهاز تجربة', 'cost', 600, 'supplier_ref', 'T-DEV-1', 'asset_type_id', (select t.id from clinic_finance.asset_types t where t.active order by t.sort limit 1),
    'start_date', (now() at time zone 'Africa/Cairo')::date));
  insert into pcc_res values ('02 so is a device on credit', r->>'status' = 'approved' and pg_temp.bal() = 1800, coalesce(r->>'error', ''));
  q := pg_temp.lines();
  insert into pcc_res values ('03 today: neither is in the list the drawer may pay', jsonb_array_length(q->'lines') = 1, coalesce(q->>'error', ''));
  q := pg_temp.pay(jsonb_build_array(pg_temp.inv('fix', 100)));
  insert into pcc_res values ('04 today: «طلب سداد مورد» refuses it too', q->>'error' like '%مش للمورد%', q->>'error');
end $$;
insert into pcc_keep select 'info', jsonb_build_object('n', count(*), 'suppliers', count(distinct supplier_id)) from clinic_finance.asset_classifications
 where funding = 'supplier' and status = 'approved' and supplier_id <> (select v from pcc_ctx where k = 'sup');
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.credit_choice_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.asset_classifications') is null or to_regclass('clinic_finance.drawer_request_invoices') is null or to_regclass('clinic_finance.supplier_wht_lines') is null then
    raise exception 'طبّق 20261224390000 الأول'; end if;
end $$;
create table clinic_finance.credit_choice_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.credit_choice_saved_defs enable row level security;
revoke all on clinic_finance.credit_choice_saved_defs from public, anon, authenticated;

-- 1. a payment, a drawer request and a withholding line may name it: exactly one of the three targets
do $$ declare t text; c record; begin
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    select x.conname into strict c from pg_constraint x where x.conrelid = ('clinic_finance.' || t)::regclass and x.contype = 'c' and pg_get_constraintdef(x.oid) like '%num_nonnulls(receipt_id, opening_id)%';
    execute format('alter table clinic_finance.%I add column choice_id uuid references clinic_finance.asset_classifications(id)', t);
    execute format('alter table clinic_finance.%I drop constraint %I', t, c.conname);
    execute format('alter table clinic_finance.%I add constraint %I check (num_nonnulls(receipt_id, opening_id, choice_id) = 1)', t, c.conname);
  end loop;
end $$;
create unique index supplier_payment_invoices_action_choice on clinic_finance.supplier_payment_invoices(action_id, choice_id) where choice_id is not null;
create unique index supplier_payment_invoices_event_choice on clinic_finance.supplier_payment_invoices(event_id, choice_id) where choice_id is not null;
create index supplier_payment_invoices_choice on clinic_finance.supplier_payment_invoices(choice_id) where choice_id is not null;
create unique index drawer_request_invoices_request_choice on clinic_finance.drawer_request_invoices(request_id, choice_id) where choice_id is not null;
create index drawer_request_invoices_choice on clinic_finance.drawer_request_invoices(choice_id) where choice_id is not null;

-- 2. what is left on it
create function clinic_finance.supplier_credit_rows() returns table(id uuid, supplier_id uuid, kind text, title text, reference text, label text, day date, at timestamptz, total numeric, paid numeric, reserved numeric, open numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select c.id, c.supplier_id, c.choice, c.name, c.supplier_ref, c.name || ' — فاتورة ' || c.supplier_ref, (coalesce(c.reviewed_at, c.created_at) at time zone 'Africa/Cairo')::date,
         coalesce(c.reviewed_at, c.created_at), c.cost, z.paid, z.reserved, c.cost - z.paid - z.reserved
    from clinic_finance.asset_classifications c
    cross join lateral (
      select coalesce(sum(a.amount) filter (where a.event_id is not null or (x.status = 'approved' and coalesce(q.status, 'open') <> 'bounced')), 0) paid,
             coalesce(sum(a.amount) filter (where x.status = 'pending'), 0) + clinic_finance.drawer_invoice_reserved(c.id) reserved
        from clinic_finance.supplier_payment_invoices a left join clinic_finance.supplier_actions x on x.id = a.action_id
        left join clinic_finance.supplier_cheques q on q.action_id = a.action_id where a.choice_id = c.id) z
   where c.funding = 'supplier' and c.status = 'approved'
$$;
revoke all on function clinic_finance.supplier_credit_rows() from public, anon, authenticated;
create function clinic_finance.supplier_credit_of(p_id uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select c.supplier_id from clinic_finance.asset_classifications c where c.id = p_id and c.funding = 'supplier' and c.status = 'approved'
$$;
revoke all on function clinic_finance.supplier_credit_of(uuid) from public, anon, authenticated;
create function clinic_finance.supplier_credit_open(p_id uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select r.open from clinic_finance.supplier_credit_rows() r where r.id = p_id
$$;
revoke all on function clinic_finance.supplier_credit_open(uuid) from public, anon, authenticated;
create function clinic_finance.supplier_credit_label(p_id uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select c.name || ' — فاتورة ' || c.supplier_ref from clinic_finance.asset_classifications c where c.id = p_id
$$;
revoke all on function clinic_finance.supplier_credit_label(uuid) from public, anon, authenticated;

-- 3. every reader and writer of the other two kinds learns the third one (n = how many times the anchor must be there)
do $do$
declare f record; r record; d text; n int; o oid;
begin
  create temp table credit_choice_patch(ord serial, fn text, n int, a text, b text) on commit drop;
  insert into credit_choice_patch(fn, n, a, b) values
    ('clinic_finance.drawer_invoice_reserved(uuid)', 1, $a$i.opening_id = p_target)$a$, $b$i.opening_id = p_target or i.choice_id = p_target)$b$),
    ('clinic_finance.supplier_open_lines(uuid)', 1, $a$from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier) q$a$, $b$from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier
      union all
      select k.id, k.kind, k.label, k.day, k.open, 1, k.at, '' from clinic_finance.supplier_credit_rows() k where k.supplier_id = p_supplier) q$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$coalesce(r.reference, 'رصيد افتتاحي'), '، ' order by coalesce(r.invoice_date, (op.payload->>'as_of')::date), r.reference)$a$, $b$coalesce(r.reference, clinic_finance.supplier_credit_label(ch.id), 'رصيد افتتاحي'), '، ' order by coalesce(r.invoice_date, (op.payload->>'as_of')::date), r.reference)$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$left join clinic_finance.supplier_actions op on op.id = a.opening_id
$a$, $b$left join clinic_finance.supplier_actions op on op.id = a.opening_id left join clinic_finance.asset_classifications ch on ch.id = a.choice_id
$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$where coalesce(r.supplier_id, op.supplier_id) = p_supplier$a$, $b$where coalesce(r.supplier_id, op.supplier_id, ch.supplier_id) = p_supplier$b$),
    ('clinic_finance.supplier_pay_requests(uuid)', 1, $a$coalesce(a.receipt_id, a.opening_id) inv, a.receipt_id, a.opening_id,$a$, $b$coalesce(a.receipt_id, a.opening_id, a.choice_id) inv, a.receipt_id, a.opening_id, a.choice_id,$b$),
    ('clinic_finance.supplier_pay_requests(uuid)', 1, $a$partition by coalesce(a.receipt_id, a.opening_id),$a$, $b$partition by coalesce(a.receipt_id, a.opening_id, a.choice_id),$b$),
    ('clinic_finance.supplier_pay_requests(uuid)', 1, $a$case when t.opening_id is null then 'invoice' else 'opening' end$a$, $b$case when t.choice_id is not null then 'credit' when t.opening_id is null then 'invoice' else 'opening' end$b$),
    ('clinic_finance.supplier_pay_requests(uuid)', 1, $a$coalesce(r.reference, 'رصيد افتتاحي')$a$, $b$coalesce(r.reference, clinic_finance.supplier_credit_label(t.choice_id), 'رصيد افتتاحي')$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$                        and clinic_finance.supplier_opening_open(o.id) > 0),$a$, $b$                        and clinic_finance.supplier_opening_open(o.id) > 0)
                   || (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'no', null, 'kind', k.kind, 'reference', k.label, 'invoice_date', k.day, 'total', k.total, 'returns', 0,
                         'paid', k.paid, 'reserved', k.reserved, 'open', k.open) order by k.day, k.label), '[]') from clinic_finance.supplier_credit_rows() k where k.supplier_id = sup and k.open > 0),$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 2, $a$      elsif clinic_finance.supplier_opening_of(rid) = sup then cap := clinic_finance.supplier_opening_open(rid);$a$, $b$      elsif clinic_finance.supplier_opening_of(rid) = sup then cap := clinic_finance.supplier_opening_open(rid);
      elsif clinic_finance.supplier_credit_of(rid) = sup then cap := clinic_finance.supplier_credit_open(rid);$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$coalesce((select reference from clinic_finance.supplier_receipts where id = rid), 'رصيد افتتاحي')$a$, $b$coalesce((select reference from clinic_finance.supplier_receipts where id = rid), clinic_finance.supplier_credit_label(rid), 'رصيد افتتاحي')$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, opening_id, amount, created_by)
      select v, r.id, case when r.id is null then (e->>'id')::uuid end,$a$, $b$insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, opening_id, choice_id, amount, created_by)
      select v, r.id, case when r.id is null and clinic_finance.supplier_credit_of((e->>'id')::uuid) is null then (e->>'id')::uuid end,
             case when r.id is null and clinic_finance.supplier_credit_of((e->>'id')::uuid) is not null then (e->>'id')::uuid end,$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$supplier_payment_invoices(action_id, event_id, receipt_id, opening_id, amount, created_by)$a$, $b$supplier_payment_invoices(action_id, event_id, receipt_id, opening_id, choice_id, amount, created_by)$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$then ev.id end, r.id, case when r.id is null then (e->>'id')::uuid end,$a$, $b$then ev.id end, r.id,
             case when r.id is null and clinic_finance.supplier_credit_of((e->>'id')::uuid) is null then (e->>'id')::uuid end,
             case when r.id is null and clinic_finance.supplier_credit_of((e->>'id')::uuid) is not null then (e->>'id')::uuid end,$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$insert into clinic_finance.supplier_wht_lines(action_id, receipt_id, opening_id, paid, base, amount)$a$, $b$insert into clinic_finance.supplier_wht_lines(action_id, receipt_id, opening_id, choice_id, paid, base, amount)$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$select v, rc.id, case when rc.id is null then ids[i] end, paids[i]$a$, $b$select v, rc.id, case when rc.id is null and clinic_finance.supplier_credit_of(ids[i]) is null then ids[i] end,
                 case when rc.id is null and clinic_finance.supplier_credit_of(ids[i]) is not null then ids[i] end, paids[i]$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$jsonb_build_object('reference', coalesce(rc.reference, 'رصيد افتتاحي'),$a$, $b$jsonb_build_object('reference', coalesce(rc.reference, clinic_finance.supplier_credit_label(l.choice_id), 'رصيد افتتاحي'),$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$(rc.created_at at time zone 'Africa/Cairo')::date, (op.payload->>'as_of')::date),$a$, $b$(rc.created_at at time zone 'Africa/Cairo')::date, (op.payload->>'as_of')::date, (select k.day from clinic_finance.supplier_credit_rows() k where k.id = l.choice_id)),$b$),
    ('public.clinic_finance_supplier_invoices(text,jsonb)', 1, $a$                     from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_actions o on o.id = a.opening_id where a.action_id = act.id),$a$, $b$                     from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_actions o on o.id = a.opening_id where a.action_id = act.id)
               || (select coalesce(jsonb_agg(jsonb_build_object('kind', k.kind, 'reference', k.label, 'total', k.total, 'this', a.amount) order by k.day, k.label), '[]')
                     from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_credit_rows() k on k.id = a.choice_id where a.action_id = act.id),$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$left_ numeric;
$a$, $b$left_ numeric; cr boolean;
$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$    if rc is null and clinic_finance.supplier_opening_of(target) is distinct from q.supplier_id then$a$, $b$    cr := rc is null and coalesce(clinic_finance.supplier_credit_of(target) = q.supplier_id, false);   -- a device or a maintenance invoice on credit
    if rc is null and not cr and clinic_finance.supplier_opening_of(target) is distinct from q.supplier_id then$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$then clinic_finance.supplier_invoice_open(target) else$a$, $b$then clinic_finance.supplier_invoice_open(target) when cr then clinic_finance.supplier_credit_open(target) else$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$where z.id = rc), 'رصيد افتتاحي')$a$, $b$where z.id = rc), case when cr then clinic_finance.supplier_credit_label(target) end, 'رصيد افتتاحي')$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$(request_id, receipt_id, opening_id, ord,$a$, $b$(request_id, receipt_id, opening_id, choice_id, ord,$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$case when rc is null then target end,$a$, $b$case when rc is null and not cr then target end, case when cr then target end,$b$),
    ('clinic_finance.drawer_row_merge(jsonb)', 1, $a$coalesce(i.receipt_id, i.opening_id), 'kind', case when i.opening_id$a$, $b$coalesce(i.receipt_id, i.opening_id, i.choice_id), 'title', ch.name, 'kind', case when ch.id is not null then ch.choice when i.opening_id$b$),
    ('clinic_finance.drawer_row_merge(jsonb)', 1, $a$coalesce(z.reference, 'رصيد افتتاحي')$a$, $b$coalesce(z.reference, ch.supplier_ref, 'رصيد افتتاحي')$b$),
    ('clinic_finance.drawer_row_merge(jsonb)', 1, $a$on z.id = i.receipt_id where$a$, $b$on z.id = i.receipt_id left join clinic_finance.asset_classifications ch on ch.id = i.choice_id where$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$'reference', l.reference, 'day', l.day,$a$, $b$'reference', l.reference, 'title', l.title, 'day', l.day,$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$select z.id, z.kind, z.reference, z.day,$a$, $b$select z.id, z.kind, z.title, z.reference, z.day,$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$z.id in (h.receipt_id, h.opening_id)$a$, $b$z.id in (h.receipt_id, h.opening_id, h.choice_id)$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$'invoice'::text kind, v.reference,$a$, $b$'invoice'::text kind, null::text title, v.reference,$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$select a.id, 'opening', 'رصيد افتتاحي',$a$, $b$select a.id, 'opening', null, 'رصيد افتتاحي',$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$where clinic_finance.supplier_opening_of(a.id) = sup) z)$a$, $b$where clinic_finance.supplier_opening_of(a.id) = sup
                    union all
                    select k.id, k.kind, k.title, k.reference, k.day, k.open from clinic_finance.supplier_credit_rows() k where k.supplier_id = sup) z)$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$(action_id, receipt_id, opening_id, amount, created_by) values (q.linked_id, i.receipt_id, i.opening_id, part, me)$a$, $b$(action_id, receipt_id, opening_id, choice_id, amount, created_by) values (q.linked_id, i.receipt_id, i.opening_id, i.choice_id, part, me)$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$then clinic_finance.supplier_invoice_open(i.receipt_id) else$a$, $b$then clinic_finance.supplier_invoice_open(i.receipt_id) when i.choice_id is not null then clinic_finance.supplier_credit_open(i.choice_id) else$b$),
    ('clinic_finance.drawer_request_before_pay_less(text,jsonb)', 1, $a$سجّل فاتورة المورد بأصنافها في المخزن الأول (المستحق %)$a$, $b$سجّل الفاتورة الأول: الأصناف في المخزن، والصيانة أو الجهاز من «مصروف أو أصل ثابت» (المستحق %)$b$);
  for f in select distinct p.fn from credit_choice_patch p loop
    o := to_regprocedure(f.fn); if o is null then raise exception 'ناقص %', f.fn; end if;
    d := pg_get_functiondef(o); insert into clinic_finance.credit_choice_saved_defs(name, def) values (f.fn, d);
    for r in select * from credit_choice_patch p where p.fn = f.fn order by p.ord loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> r.n then raise exception 'نقطة التعديل % في % لقيتها % مرة', r.ord, f.fn, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
    update clinic_finance.credit_choice_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = o) where s.name = f.fn;
  end loop;
  drop table credit_choice_patch;
end $do$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $$ declare q jsonb; r jsonb; v jsonb; a1 text; n int; act uuid; e0 int; begin
  v := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'supplier_lines', jsonb_build_object('supplier_id', pg_temp.id_('sup')));
  insert into pcc_res values ('05 the desk reads three open lines: the store invoice, the maintenance and the device', jsonb_array_length(v->'lines') = 3
    and exists (select 1 from jsonb_array_elements(v->'lines') l where l->>'kind' = 'expense' and l->>'title' = 'صيانة تجربة' and l->>'reference' = 'T-FIX-1' and (l->>'open')::numeric = 900)
    and exists (select 1 from jsonb_array_elements(v->'lines') l where l->>'kind' = 'asset' and (l->>'open')::numeric = 600), coalesce(v->>'error', ''));
  insert into pcc_res values ('06 what is left on the lines = the supplier balance', (select sum((l->>'open')::numeric) from jsonb_array_elements(v->'lines') l) = pg_temp.bal(), pg_temp.bal()::text);
  -- the desk names the maintenance invoice: a part of it
  q := pg_temp.ask(500, jsonb_build_array(pg_temp.inv('fix', 500)));
  insert into pcc_res values ('07 the desk asks for 500 of the 900: held at once', q->>'status' = 'pending' and q#>>'{invoices,0,kind}' = 'expense' and q#>>'{invoices,0,title}' = 'صيانة تجربة' and pg_temp.left_('fix') = 400, coalesce(q->>'error', ''));
  r := pg_temp.ask(401, jsonb_build_array(pg_temp.inv('fix', 401)));
  insert into pcc_res values ('08 a second request cannot take the held part', r->>'error' like '%T-FIX-1%400.00%', r->>'error');
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('fix', 401)));
  insert into pcc_res values ('09 nor can «طلب سداد مورد»', r->>'error' like '%T-FIX-1%400%', r->>'error');
  r := pg_temp.lines(q->>'id');
  insert into pcc_res values ('10 the accountant sees what this request itself holds as open', exists (select 1 from jsonb_array_elements(r->'lines') l where l->>'id' = pg_temp.id_('fix') and (l->>'open')::numeric = 900), coalesce(r->>'error', ''));
  r := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true));
  insert into pcc_res values ('11 the desk cannot approve its own request', r ? 'error', r->>'error');
  r := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true));
  insert into pcc_res values ('12 the accountant approves the invoice the desk named', r->>'status' = 'approved', coalesce(r->>'error', ''));
  select count(*) into e0 from clinic_finance.entries;
  r := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'pay', jsonb_build_object('id', q->>'id')); a1 := q->>'id';
  select d.linked_id into act from clinic_finance.drawer_requests d where d.id::text = a1;
  insert into pcc_res values ('13 paid: 400 left on it, the balance went down by 500', r->>'status' = 'paid' and pg_temp.left_('fix') = 400 and pg_temp.bal() = 1300, coalesce(r->>'error', ''));
  insert into pcc_res select '14 one entry only, Dr suppliers / Cr drawer: no new expense, no second asset', (select count(*) from clinic_finance.entries) = e0 + 1
    and (select sum(l.debit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'drawer_payout' and e.source_id = q2.id and l.account = '2111') = 500
    and not exists (select 1 from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id join clinic_finance.accounts a on a.code = l.account where e.source = 'drawer_payout' and e.source_id = q2.id and (a.kind = 'expense' or a.code = '1211')), ''
    from (select a1::uuid id) q2;
  r := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'pay', jsonb_build_object('id', a1));
  insert into pcc_res values ('15 pressing it twice pays once', pg_temp.left_('fix') = 400 and (select count(*) from clinic_finance.supplier_payment_invoices k where k.action_id = act) = 1, '');
  -- named at the approval; the device and the maintenance together; less paid than approved
  q := pg_temp.ask(700); r := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true));
  insert into pcc_res values ('16 no approval without an invoice, as before', r->>'hint' = 'choose_invoice', r->>'error');
  r := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true, 'invoices', jsonb_build_array(pg_temp.inv('dev', 600), pg_temp.inv('fix', 100))));
  insert into pcc_res values ('17 the accountant names the device and the maintenance', r->>'status' = 'approved' and pg_temp.left_('dev') = 0 and pg_temp.left_('fix') = 300, coalesce(r->>'error', ''));
  r := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'pay', jsonb_build_object('id', q->>'id', 'amount', 450, 'note', 'المورد أخد أقل'));
  insert into pcc_res values ('18 paid 450 of 700: all on the device, the rest is free again', r->>'status' = 'paid' and pg_temp.left_('dev') = 150 and pg_temp.left_('fix') = 400 and pg_temp.bal() = 850, coalesce(r->>'error', ''));
  q := pg_temp.ask(50, jsonb_build_array(pg_temp.inv('dev', 50))); perform pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', false, 'note', 'تجربة رفض'));
  insert into pcc_res values ('19 a refused request holds nothing', pg_temp.left_('dev') = 150, '');
  -- «طلب سداد مورد»
  v := pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'context', jsonb_build_object('supplier_id', pg_temp.id_('sup')));
  insert into pcc_res values ('20 «طلب سداد مورد» shows the same amounts', (select sum((i->>'open')::numeric) from jsonb_array_elements(v->'invoices') i) = 850 and (v->>'open_total')::numeric = 850
    and exists (select 1 from jsonb_array_elements(v->'invoices') i where i->>'reference' = 'صيانة تجربة — فاتورة T-FIX-1' and (i->>'paid')::numeric = 500), coalesce(v->>'error', ''));
  v := pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'allocate', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'amount', 850));
  insert into pcc_res values ('21 «مبلغ واحد على الحساب» spreads over them too', jsonb_array_length(v->'lines') = 3 and not (v->>'over')::boolean, coalesce(v->>'error', ''));
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('fix', 400)), jsonb_build_object('wht', jsonb_build_object('kind', 'services', 'tax_no', '123456789')));
  insert into pcc_res values ('22 a bank payment of the rest with 3% withheld', (r->>'wht')::numeric = 12 and pg_temp.left_('fix') = 0 and pg_temp.bal() = 850, coalesce(r->>'error', ''));
  v := pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'context', jsonb_build_object('supplier_id', pg_temp.id_('sup')));
  insert into pcc_res values ('23 the waiting request is shown by the name of the invoice', exists (select 1 from jsonb_array_elements(v->'requests') i where i->>'status' = 'pending' and i->>'reference' like 'صيانة تجربة%T-FIX-1' and i->>'invoice_id' = pg_temp.id_('fix')), coalesce(v->>'error', ''));
  act := (r->>'id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = (select x.v from pcc_ctx x where x.k = 'boss')), true);
  begin perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', act, 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid()); q := '{}'; exception when others then q := jsonb_build_object('error', sqlerrm); end;
  perform set_config('request.jwt.claim.sub', '', true);
  insert into pcc_res values ('24 approved by the second person: the maintenance invoice is closed', q = '{}' and pg_temp.left_('fix') = 0 and pg_temp.bal() = 450 and (select k.paid = 900 and k.reserved = 0 from clinic_finance.supplier_credit_rows() k where k.id::text = pg_temp.id_('fix')), coalesce(q->>'error', ''));
  v := pg_temp.as_('maker', 'clinic_finance_supplier_invoices', 'print_voucher', jsonb_build_object('id', act));
  insert into pcc_res values ('25 the printed voucher names it', v#>>'{openings,0,reference}' = 'صيانة تجربة — فاتورة T-FIX-1' and (v#>>'{openings,0,this}')::numeric = 400, coalesce(v->>'error', ''));
  v := pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'notice', jsonb_build_object('id', act));
  insert into pcc_res values ('26 and so does the withholding notice', v#>>'{lines,0,reference}' = 'صيانة تجربة — فاتورة T-FIX-1' and v#>>'{lines,0,day}' is not null, coalesce(v->>'error', ''));
  v := pg_temp.as_('maker', 'clinic_finance_supplier_invoices', 'statement', jsonb_build_object('supplier_id', pg_temp.id_('sup')));
  insert into pcc_res values ('27 the statement closes on the balance; every payment is linked', (v->>'closing')::numeric = 450 and (v->>'balance')::numeric = 450 and (v->>'unlinked_paid')::numeric = 0
    and exists (select 1 from jsonb_array_elements(v->'rows') x where x->>'label' like 'سداد على فواتير صيانة تجربة — فاتورة T-FIX-1%'), coalesce(v->>'error', ''));
  insert into pcc_res values ('28 what is left = the balance at the end', pg_temp.left_('fix') + pg_temp.left_('dev') + pg_temp.left_('inv2') = pg_temp.bal(), '');
  -- another supplier's invoice, and one still waiting for its approval
  insert into public.inventory_suppliers(name) values ('مورد تاني تجربة (rollback) ' || left(gen_random_uuid()::text, 8)) returning id into act;
  r := pg_temp.as_('maker', 'clinic_finance_asset_choice', 'request', jsonb_build_object('choice', 'asset', 'funding', 'supplier', 'supplier_id', pg_temp.id_('sup'), 'token', gen_random_uuid(), 'name', 'جهاز مستني', 'cost', 70, 'supplier_ref', 'T-WAIT',
    'asset_type_id', (select t.id from clinic_finance.asset_types t where t.active order by t.sort limit 1), 'start_date', (now() at time zone 'Africa/Cairo')::date));
  v := pg_temp.ask(70, jsonb_build_array(jsonb_build_object('id', r->>'id', 'amount', 70)));
  insert into pcc_res values ('29 a device still waiting for approval cannot be paid', v->>'error' like '%مش للمورد%', coalesce(v->>'error', ''));
  update clinic_finance.asset_classifications set supplier_id = act, status = 'approved' where id::text = r->>'id';
  v := pg_temp.ask(70, jsonb_build_array(jsonb_build_object('id', r->>'id', 'amount', 70)));
  insert into pcc_res values ('30 nor another supplier''s', v->>'error' like '%مش للمورد%', coalesce(v->>'error', ''));
  insert into pcc_res select '31 nobody may call the new inner functions directly', not bool_or(has_function_privilege(w, f, 'execute')), '' from unnest(array['anon', 'authenticated']) w,
    unnest(array['clinic_finance.supplier_credit_rows()', 'clinic_finance.supplier_credit_of(uuid)', 'clinic_finance.supplier_credit_open(uuid)', 'clinic_finance.supplier_credit_label(uuid)']) f;
  insert into pcc_res select '32 INFO real approved invoices of this kind (and their suppliers) that become payable', true, (j->>'n') || ' / ' || (j->>'suppliers') from pcc_keep where k = 'info';
  insert into pcc_res select '33 INFO of these suppliers, how many have more open lines than balance (an old payment to link first)', true, count(*)::text from (
    select k.supplier_id from clinic_finance.supplier_credit_rows() k where k.supplier_id not in (act, pg_temp.id_('sup')::uuid) group by k.supplier_id) z
    where (select coalesce(sum(l.open), 0) from clinic_finance.supplier_open_lines(z.supplier_id) l) > clinic_finance.supplier_balance(z.supplier_id);
end $$;
-- the rollback is refused while a payment names one; without them it is exact
do $$ begin
  insert into pcc_res select '34 the rollback would refuse now (payments name such an invoice)', exists (select 1 from clinic_finance.supplier_payment_invoices where choice_id is not null), '';
  delete from clinic_finance.supplier_wht_lines where choice_id is not null; delete from clinic_finance.supplier_payment_invoices where choice_id is not null; delete from clinic_finance.drawer_request_invoices where choice_id is not null;
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; t text; c text; begin
  if to_regclass('clinic_finance.credit_choice_saved_defs') is null then raise exception 'الملف 20261224470000 مش متطبق'; end if;
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    execute format('select 1 from clinic_finance.%I where choice_id is not null limit 1', t) into c;
    if c is not null then raise exception 'فيه سداد أو طلب على فاتورة صيانة أو جهاز: الرجوع بقى مش ممكن'; end if;
  end loop;
  for r in select * from clinic_finance.credit_choice_saved_defs loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيرت بعد الملف ده: رجّع اللي بعده الأول', r.name; end if;
    execute r.def;
  end loop;
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    select x.conname into strict c from pg_constraint x where x.conrelid = ('clinic_finance.' || t)::regclass and x.contype = 'c' and pg_get_constraintdef(x.oid) like '%num_nonnulls(receipt_id, opening_id, choice_id)%';
    execute format('alter table clinic_finance.%I drop column choice_id', t);
    execute format('alter table clinic_finance.%I drop constraint if exists %I', t, c);
    execute format('alter table clinic_finance.%I add constraint %I check (num_nonnulls(receipt_id, opening_id) = 1)', t, c);
  end loop;
end $$;
drop function clinic_finance.supplier_credit_open(uuid);
drop function clinic_finance.supplier_credit_rows();
drop function clinic_finance.supplier_credit_of(uuid);
drop function clinic_finance.supplier_credit_label(uuid);
drop table clinic_finance.credit_choice_saved_defs;
-- <<< rollback <<<
insert into pcc_res select '35 the rollback gives every supplier and drawer function back byte for byte, same rights', (select j from pcc_keep where k = 'defs') = pg_temp.defs(), '';
select chk, ok, detail from pcc_res union all select '99 all', bool_and(ok is true), count(*) filter (where ok is not true) || ' failed' from pcc_res order by 1;
rollback;
