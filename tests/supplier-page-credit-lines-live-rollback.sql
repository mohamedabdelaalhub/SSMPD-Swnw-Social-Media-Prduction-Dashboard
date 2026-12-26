-- LIVE dry-run of 20261224480000_supplier_page_credit_lines (ends in ROLLBACK, nothing is kept). Run the WHOLE file as postgres after 20261224400000 and 20261224470000 are applied, after closing:
-- the approvals hold the finance day lock until the rollback. Throwaway people, supplier, item, invoice and drawer only. Prints t/f rows. Expected: every row t.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table spc_res(chk text, ok boolean, detail text) on commit drop;
create temp table spc_ctx(k text primary key, v uuid) on commit drop;
create temp table spc_keep(k text primary key, j jsonb) on commit drop;
-- one call the way the browser makes it, signed in as that person; a refusal comes back as {"error": …, "hint": …}
create function pg_temp.as_(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text := (select a.user_id::text from public.admins a join spc_ctx c on c.v = a.id where c.k = p_who); v jsonb; m text; h text; home text := current_user;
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
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') and (p.proname ~ 'supplier') $f$;
do $$ declare r text[]; u uuid; a uuid; g uuid; acct text; tag text := left(gen_random_uuid()::text, 8); b uuid; s uuid; sh uuid; e uuid; it uuid; o uuid; i int; loc uuid; begin
  foreach r slice 1 in array array[['maker', 'super_admin'], ['boss', 'super_admin'], ['acc', 'accountant'], ['cash', 'reception']] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'spc-dryrun-' || r[1] || tag || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'spc-dryrun-' || r[1] || tag || '@invalid.test', 'تجربة (rollback) ' || r[1] || tag, r[2], true) returning id into a;
    insert into spc_ctx values (r[1], a);
  end loop;
  insert into spc_ctx values ('cashuser', u);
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
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (g, a, gen_random_uuid(), 0) returning id into sh; insert into spc_ctx values ('shift', sh);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', sh, a) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 2000, 0), (e, '4110', 0, 2000);
  -- a supplier with one received invoice of 300
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = (select v from spc_ctx where k = 'maker')), true);
  insert into public.inventory_suppliers(name) values ('مورد تجربة (rollback) ' || tag) returning id into s; insert into spc_ctx values ('sup', s);
  insert into public.inventory_items(name, created_by) values ('صنف تجربة (rollback) ' || tag, a) returning id into it;
  select l.id into loc from public.inventory_locations l where l.kind = 'central';
  for i in 2 .. 2 loop
    insert into public.inventory_requests(request_type, status, requester_id, supplier_name) values ('purchase', 'completed', a, 'مورد تجربة (rollback) ' || tag) returning id into o;
    insert into public.inventory_movements(item_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by, location_id) values (it, 'receipt', 1, case i when 1 then 500 else 300 end, 'purchase', o, a, loc);
    insert into clinic_finance.supplier_receipts(supplier_id, order_id, reference, payload, created_by, token, invoice_date) values (s, o, 'T-INV-' || i, '{}', a, gen_random_uuid(), (now() at time zone 'Africa/Cairo')::date - 3 + i) returning id into e;
    insert into spc_ctx values ('inv' || i, e);
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', u::text || '/drw-dryrun.jpg');
end $$;
create function pg_temp.id_(p text) returns text language sql as $f$ select v::text from spc_ctx where k = p $f$;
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
  insert into spc_ctx values (p_key, (r->>'id')::uuid);
  v := pg_temp.as_('boss', 'clinic_finance_asset_choice', 'review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'تجربة اعتماد'));
  return v;
end $f$;
create function pg_temp.lines(p_req text default null) returns jsonb language sql as $f$
  select pg_temp.as_('acc', 'clinic_finance_drawer_request', 'supplier_lines', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'request_id', p_req)) $f$;
create function pg_temp.left_(p text) returns numeric language sql as $f$ select coalesce((select (l->>'open')::numeric from jsonb_array_elements(pg_temp.lines()->'lines') l where l->>'id' = pg_temp.id_(p)), 0) $f$;
create function pg_temp.bal() returns numeric language sql as $f$ select clinic_finance.supplier_balance(pg_temp.id_('sup')::uuid) $f$;
create function pg_temp.pay(p_inv jsonb, p_more jsonb default '{}') returns jsonb language sql as $f$
  select pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'request', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'method', 'bank', 'reference', 'T-BANK', 'note', 'تجربة سداد', 'token', gen_random_uuid(), 'invoices', p_inv) || p_more) $f$;

create function pg_temp.page() returns jsonb language sql as $f$ select pg_temp.as_('maker', 'clinic_finance_supplier_page', 'page', jsonb_build_object('supplier_id', pg_temp.id_('sup'))) $f$;
create function pg_temp.row_(p jsonb, p_list text, p_key text) returns jsonb language sql as $f$ select l from jsonb_array_elements(p->p_list) l where l->>'id' = pg_temp.id_(p_key) $f$;
do $$ declare r jsonb; p jsonb; begin
  insert into spc_keep values ('defs', pg_temp.defs());
  r := pg_temp.credit('fix', jsonb_build_object('choice', 'expense', 'name', 'صيانة تجربة', 'cost', 900, 'supplier_ref', 'T-FIX-1', 'expense_account',
    (select a.code from clinic_finance.accounts a where a.kind = 'expense' and not exists (select 1 from clinic_finance.accounts b where b.code like a.code || '%' and b.code <> a.code) order by a.code limit 1)));
  p := pg_temp.page();
  insert into spc_res values ('01 before: the maintenance invoice is only in the «other» part of the balance', r->>'status' = 'approved' and (p->>'balance')::numeric = 1200 and (p->>'lines')::numeric = 300 and (p->>'other')::numeric = 900, coalesce(r->>'error', p->>'error', ''));
end $$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.supplier_page_credit_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.supplier_line_rows()') is null or to_regprocedure('clinic_finance.supplier_credit_rows()') is null then raise exception 'طبّق 20261224400000 و20261224470000 الأول'; end if;
end $$;
create table clinic_finance.supplier_page_credit_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.supplier_page_credit_saved_defs enable row level security;
revoke all on clinic_finance.supplier_page_credit_saved_defs from public, anon, authenticated;
do $do$
declare f record; r record; d text; n int; o oid;
begin
  create temp table page_credit_patch(ord serial, fn text, n int, a text, b text) on commit drop;
  insert into page_credit_patch(fn, n, a, b) values
    ('clinic_finance.supplier_line_rows()', 1, $a$where o.kind = 'supplier_opening' and o.status = 'approved' and o.payload->>'direction' = 'payable'
$a$, $b$where o.kind = 'supplier_opening' and o.status = 'approved' and o.payload->>'direction' = 'payable'
  union all
  select k.supplier_id, k.id, k.kind, k.label, k.day, k.total, 0, k.paid, k.reserved, k.total - k.paid, null, false, '' from clinic_finance.supplier_credit_rows() k
$b$),
    ('clinic_finance.supplier_page(uuid)', 1, $a$or (x.kind = 'charge' and x.label not like 'شيك مرتد%'$a$, $b$or (x.kind = 'charge' and x.label not like 'شيك مرتد%' and not exists (select 1 from clinic_finance.supplier_credit_rows() k where k.supplier_id = s.id
             and x.label in ('أصل ثابت على الحساب — ' || k.label, 'مصروف على الحساب — ' || k.label))$b$),
    ('clinic_finance.supplier_page(uuid)', 1, $a$coalesce(z.receipt_id, z.opening_id) = l.id$a$, $b$coalesce(z.receipt_id, z.opening_id, z.choice_id) = l.id$b$),
    ('clinic_finance.supplier_page(uuid)', 3, $a$coalesce(r.reference, 'الرصيد الافتتاحي')$a$, $b$coalesce(r.reference, clinic_finance.supplier_credit_label(z.choice_id), 'الرصيد الافتتاحي')$b$);
  for f in select distinct p.fn from page_credit_patch p loop
    o := to_regprocedure(f.fn); d := pg_get_functiondef(o); insert into clinic_finance.supplier_page_credit_saved_defs(name, def) values (f.fn, d);
    for r in select * from page_credit_patch p where p.fn = f.fn order by p.ord loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> r.n then raise exception 'نقطة التعديل % في % لقيتها % مرة', r.ord, f.fn, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
    update clinic_finance.supplier_page_credit_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = o) where s.name = f.fn;
  end loop;
  drop table page_credit_patch;
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $$ declare q jsonb; r jsonb; p jsonb; x jsonb; begin
  p := pg_temp.page(); x := pg_temp.row_(p, 'open', 'fix');
  insert into spc_res values ('02 it is an open invoice with what is left; the balance did not move', (p->>'balance')::numeric = 1200 and (p->>'lines')::numeric = 1200 and (p->>'other')::numeric = 0 and p->'other_rows' = '[]'
    and x->>'kind' = 'expense' and x->>'reference' = 'صيانة تجربة — فاتورة T-FIX-1' and (x->>'left')::numeric = 900, coalesce(p->>'error', p::text));
  q := pg_temp.ask(500, jsonb_build_array(pg_temp.inv('fix', 500))); x := pg_temp.row_(pg_temp.page(), 'open', 'fix');
  insert into spc_res values ('03 asked for from the drawer: held, still on the account', (x->>'reserved')::numeric = 500 and (x->>'left')::numeric = 900, coalesce(q->>'error', x::text));
  r := pg_temp.as_('acc', 'clinic_finance_drawer_request', 'review', jsonb_build_object('id', q->>'id', 'ok', true)); r := pg_temp.as_('cash', 'clinic_finance_drawer_request', 'pay', jsonb_build_object('id', q->>'id'));
  p := pg_temp.page(); x := pg_temp.row_(p, 'open', 'fix');
  insert into spc_res values ('04 paid from the drawer: 400 left, the payment says for what, nothing else moved', r->>'status' = 'paid' and (x->>'left')::numeric = 400 and (x->>'paid')::numeric = 500 and (x->>'reserved')::numeric = 0
    and p#>>'{payments,0,for}' = 'صيانة تجربة — فاتورة T-FIX-1' and (p->>'balance')::numeric = 700 and (p->>'lines')::numeric = 700 and (p->>'other')::numeric = 0 and (p->>'free_total')::numeric = 0, coalesce(r->>'error', p->>'error', x::text));
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('fix', 400))); p := pg_temp.page();
  insert into spc_res values ('05 a waiting «طلب سداد مورد» names it', exists (select 1 from jsonb_array_elements(p->'requests') z where z->>'id' = r->>'id' and z->>'for' = 'صيانة تجربة — فاتورة T-FIX-1'), coalesce(r->>'error', ''));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = (select z.v from spc_ctx z where z.k = 'boss')), true);
  begin perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid()); q := '{}'; exception when others then q := jsonb_build_object('error', sqlerrm); end;
  perform set_config('request.jwt.claim.sub', '', true); p := pg_temp.page(); x := pg_temp.row_(p, 'settled', 'fix');
  insert into spc_res values ('06 settled: moved to the settled list with its two payments', (x->>'payments')::int = 2 and x->>'no' is not null and pg_temp.row_(p, 'open', 'fix') is null and (p->>'balance')::numeric = 300, coalesce(q->>'error', x::text));
  insert into spc_res select '07 every supplier: lines − free + other = the balance (the list and the ledger agree)', not exists (select 1 from jsonb_array_elements(clinic_finance.supplier_list_rows()) z
    where abs((z->>'balance')::numeric - clinic_finance.supplier_balance((z->>'id')::uuid)) > 0.005 or abs((z->>'lines')::numeric - (z->>'free')::numeric + (z->>'other')::numeric - (z->>'balance')::numeric) > 0.005), '';
  -- what is free on the page's lines (left − held) = what «طلب سداد مورد» offers, now with the devices and maintenance on credit
  insert into spc_res select '07b every real supplier: the page and the payment request offer the same open amount', count(*) filter (where z.page is distinct from z.ask) = 0, count(*) filter (where z.page is distinct from z.ask) || ' of ' || count(*) || ' differ' from (
    select (select coalesce(sum(greatest(l.left_ - l.reserved, 0)), 0) from clinic_finance.supplier_line_rows() l where l.supplier_id = v.id and l.left_ <> 0) page,
           (select coalesce(sum(o.open), 0) from clinic_finance.supplier_open_lines(v.id) o where not exists (select 1 from clinic_finance.supplier_offset_rows() f where f.receipt_id = o.id)) ask
      from public.inventory_suppliers v) z;
end $$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.supplier_page_credit_saved_defs') is null then raise exception 'الملف 20261224480000 مش متطبق'; end if;
  for r in select * from clinic_finance.supplier_page_credit_saved_defs loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% اتغيرت بعد الملف ده: رجّع اللي بعده الأول', r.name; end if;
    execute r.def;
  end loop;
end $$;
drop table clinic_finance.supplier_page_credit_saved_defs;
-- <<< rollback <<<
insert into spc_res select '08 the rollback gives both bodies back byte for byte, same rights', (select j from spc_keep where k = 'defs') = pg_temp.defs(), '';
select chk, ok, detail from spc_res union all select '99 all', bool_and(ok is true), count(*) filter (where ok is not true) || ' failed' from spc_res order by 1;
rollback;
