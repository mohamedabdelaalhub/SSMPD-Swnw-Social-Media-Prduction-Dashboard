-- LIVE dry-run of 20270103303000_supplier_paid_outside (ends in ROLLBACK, nothing is kept). Run the WHOLE file as postgres after 20270103302000 is applied, after closing:
-- the approvals hold the finance day lock until the rollback. Throwaway people, supplier, partner, item, invoice and drawer only. Prints t/f rows. Expected: every row t.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table spo_res(chk text, ok boolean, detail text) on commit drop;
create temp table spo_ctx(k text primary key, v uuid) on commit drop;
create temp table spo_keep(k text primary key, j jsonb) on commit drop;
-- the books as they were before this run (everything made here carries now()): ledger, journal, every drawer and safe, and the shifts that are open
create function pg_temp.books() returns text language sql as $f$ select concat_ws(' | ',
  (select 'ledger ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now()),
  (select 'journal ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.created_at < now()),
  (select 'drawers ' || coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now() and l.account in (select g.account_code from clinic_finance.registers g)),
  (select 'open shifts ' || count(*) || ' ' || md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.id), '')) from clinic_finance.shifts s where s.status = 'open' and s.opened_at < now())) $f$;
create temp table _books on commit drop as select pg_temp.books() b;
-- one call the way the browser makes it, signed in as that person; a refusal comes back as {"error": …, "hint": …}
create function pg_temp.as_(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text := (select a.user_id::text from public.admins a join spo_ctx c on c.v = a.id where c.k = p_who); v jsonb; m text; h text; home text := current_user;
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
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'clinic_finance') and ((p.proname ~ 'supplier' or p.proname in ('drawer_set_invoices', 'drawer_row_merge', 'clinic_finance_drawer_request'))) $f$;
do $$ declare r text[]; u uuid; a uuid; g uuid; acct text; tag text := left(gen_random_uuid()::text, 8); b uuid; s uuid; sh uuid; e uuid; it uuid; o uuid; i int; loc uuid; begin
  foreach r slice 1 in array array[['maker', 'super_admin'], ['boss', 'super_admin'], ['acc', 'accountant'], ['cash', 'reception']] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'spo-dryrun-' || r[1] || tag || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'spo-dryrun-' || r[1] || tag || '@invalid.test', 'تجربة موردين ' || translate(left(u::text, 8), '0123456789abcdef', 'ابتثجحخدذرزسشصضط'), r[2], true) returning id into a;
    insert into spo_ctx values (r[1], a);
  end loop;
  insert into spo_ctx values ('cashuser', u);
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
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (g, a, gen_random_uuid(), 0) returning id into sh; insert into spo_ctx values ('shift', sh);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run collect', sh, a) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', 2000, 0), (e, '4110', 0, 2000);
  -- a supplier with one received invoice of 300
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = (select v from spo_ctx where k = 'maker')), true);
  insert into public.inventory_suppliers(name) values ('مورد تجربة ' || translate(tag, '0123456789abcdef', 'ابتثجحخدذرزسشصضط')) returning id into s; insert into spo_ctx values ('sup', s);
  insert into public.inventory_items(name, created_by) values ('صنف تجربة ' || translate(tag, '0123456789abcdef', 'ابتثجحخدذرزسشصضط'), a) returning id into it;
  select l.id into loc from public.inventory_locations l where l.kind = 'central';
  for i in 2 .. 2 loop
    insert into public.inventory_requests(request_type, status, requester_id, supplier_name) values ('purchase', 'completed', a, 'مورد تجربة ' || translate(tag, '0123456789abcdef', 'ابتثجحخدذرزسشصضط')) returning id into o;
    insert into public.inventory_movements(item_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by, location_id) values (it, 'receipt', 1, case i when 1 then 500 else 300 end, 'purchase', o, a, loc);
    insert into clinic_finance.supplier_receipts(supplier_id, order_id, reference, payload, created_by, token, invoice_date) values (s, o, 'T-INV-' || i, '{}', a, gen_random_uuid(), (now() at time zone 'Africa/Cairo')::date - 3 + i) returning id into e;
    insert into spo_ctx values ('inv' || i, e);
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', u::text || '/drw-dryrun.jpg');
end $$;
create function pg_temp.id_(p text) returns text language sql as $f$ select v::text from spo_ctx where k = p $f$;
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
  insert into spo_ctx values (p_key, (r->>'id')::uuid);
  v := pg_temp.as_('boss', 'clinic_finance_asset_choice', 'review', jsonb_build_object('id', r->>'id', 'approve', true, 'note', 'تجربة اعتماد'));
  return v;
end $f$;
create function pg_temp.lines(p_req text default null) returns jsonb language sql as $f$
  select pg_temp.as_('acc', 'clinic_finance_drawer_request', 'supplier_lines', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'request_id', p_req)) $f$;
create function pg_temp.left_(p text) returns numeric language sql as $f$ select coalesce((select (l->>'open')::numeric from jsonb_array_elements(pg_temp.lines()->'lines') l where l->>'id' = pg_temp.id_(p)), 0) $f$;
create function pg_temp.bal() returns numeric language sql as $f$ select clinic_finance.supplier_balance(pg_temp.id_('sup')::uuid) $f$;
create function pg_temp.pay(p_inv jsonb, p_more jsonb default '{}') returns jsonb language sql as $f$
  select pg_temp.as_('maker', 'clinic_finance_supplier_pay', 'request', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'method', 'bank', 'reference', 'T-BANK', 'note', 'تجربة سداد', 'token', gen_random_uuid(), 'invoices', p_inv) || p_more) $f$;


create function pg_temp.page(p text default 'sup') returns jsonb language sql as $f$ select pg_temp.as_('maker', 'clinic_finance_supplier_page', 'page', jsonb_build_object('supplier_id', pg_temp.id_(p))) $f$;
create function pg_temp.row_(p jsonb, p_list text, p_key text) returns jsonb language sql as $f$ select l from jsonb_array_elements(p->p_list) l where l->>'id' = pg_temp.id_(p_key) $f$;
create function pg_temp.sum_open(p text default 'sup') returns numeric language sql as $f$ select coalesce(sum(o.open), 0) from clinic_finance.supplier_open_lines(pg_temp.id_(p)::uuid) o $f$;
create function pg_temp.approve(p_id text) returns text language plpgsql as $f$ declare m text := 'ok'; begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = pg_temp.id_('boss')::uuid), true);
  begin perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', p_id, 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid()); exception when others then m := sqlerrm; end;
  perform set_config('request.jwt.claim.sub', '', true); return m;
end $f$;
-- open debts + what waiting requests hold = what we owe
create function pg_temp.agrees(p uuid) returns boolean language plpgsql as $f$ declare o numeric; h numeric; b numeric; begin
  select coalesce(sum(x.open), 0) into o from clinic_finance.supplier_open_lines(p) x; select coalesce(sum(x.amount), 0) into h from clinic_finance.supplier_ledger(p) x where x.side = 'held';
  b := clinic_finance.supplier_balance(p); return o = greatest(b - h, 0);
end $f$;

create function pg_temp.proof(p_who text, p text) returns text language sql as $f$ select 'suppliers/' || pg_temp.id_('sup') || '/' || pg_temp.id_(p_who) || '/spo-dryrun-' || p || '.jpg' $f$;
create function pg_temp.out_(p_who text, p jsonb) returns jsonb language sql as $f$
  select pg_temp.as_(p_who, 'clinic_finance_supplier_outside', 'request', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'payer', 'partner', 'payer_id', pg_temp.id_('partner'), 'amount', 100,
    'paid_on', (now() at time zone 'Africa/Cairo')::date - 1, 'proof', pg_temp.proof(p_who, '1'), 'token', gen_random_uuid()) || p) $f$;
-- may this person open that photo
create function pg_temp.reads_(p_who text, p_path text) returns boolean language plpgsql as $f$ declare v boolean; begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = pg_temp.id_(p_who)::uuid), true);
  v := public.supplier_file_allowed(p_path, false); perform set_config('request.jwt.claim.sub', '', true); return v; end $f$;
create function pg_temp.yes_(p_who text, p_id text) returns text language plpgsql as $f$ declare m text := 'ok'; begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = pg_temp.id_(p_who)::uuid), true);
  begin perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', p_id, 'approve', true, 'note', 'تجربة اعتماد'), gen_random_uuid()); exception when others then m := sqlerrm; end;
  perform set_config('request.jwt.claim.sub', '', true); return m;
end $f$;
-- all the money the centre holds: every safe, drawer, bank, card and wallet account
create function pg_temp.money_() returns numeric language sql as $f$ select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l where l.account in ('1111', '1112', '1114', '1115', '1119') or exists (select 1 from clinic_finance.registers g where g.account_code = l.account) $f$;
create function pg_temp.posted(p_id text) returns text language sql as $f$ select string_agg(case when l.debit > 0 then 'Dr ' else 'Cr ' end || l.account || ' ' || (l.debit + l.credit)::text, ' / ' order by l.debit desc) || coalesce(' shift ' || min(e.shift_id::text), '')
  from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.source = 'supplier_payment' and e.source_id = p_id::uuid $f$;
do $$ declare a text := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); x uuid; r jsonb; i int; begin
  insert into spo_keep values ('defs', pg_temp.defs());
  insert into clinic_finance.accounts(code, name, kind) values (a, 'جاري شريك تجربة (rollback)', 'equity'); insert into clinic_finance.account_config(code, is_system) values (a, true);
  insert into clinic_finance.partners(name, account) values ('شريك تجربة ' || translate(left(gen_random_uuid()::text, 8), '0123456789abcdef', 'ابتثجحخدذرزسشصضط'), a) returning id into x; insert into spo_ctx values ('partner', x); insert into spo_keep values ('acct', to_jsonb(a));
  insert into clinic_finance.accounts(code, name, kind) values ('2112', 'مستحقات منصات الحجز', 'liability') on conflict (code) do nothing;
  for i in 1 .. 4 loop insert into storage.objects(bucket_id, name) values ('payment-proofs', pg_temp.proof('maker', i::text)); end loop;
  -- a maintenance debt of 3,700 beside the invoice of 300
  r := pg_temp.credit('fix', jsonb_build_object('choice', 'expense', 'name', 'صيانة تجربة', 'cost', 3700, 'supplier_ref', 'T-FIX-1', 'expense_account',
    (select c.code from clinic_finance.accounts c where c.kind = 'expense' and not exists (select 1 from clinic_finance.accounts b where b.code like c.code || '%' and b.code <> c.code) order by c.code limit 1)));
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('fix', 3700)), '{"method": "outside"}');
  insert into spo_res values ('01 before: a payment made outside the safe has no way in (the fault)', to_regprocedure('public.clinic_finance_supplier_outside(text,jsonb)') is null and r->>'error' = 'حدد طريقة السداد' and pg_temp.bal() = 4000, r::text);
  insert into spo_keep values ('money', to_jsonb(pg_temp.money_()));
end $$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.supplier_outside_payments') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regprocedure('clinic_finance.supplier_debts(uuid)') is null then raise exception 'طبّق أولًا 20270103302000'; end if;
  if to_regclass('clinic_finance.partners') is null or to_regclass('clinic_finance.month_end_parties') is null or not exists (select 1 from clinic_finance.accounts where code = '2135') then raise exception 'حسابات الشركاء أو المنصات أو العاملين ناقصة'; end if;
end $$;
create table clinic_finance.supplier_outside_payments(
  action_id uuid primary key references clinic_finance.supplier_actions(id),
  payer text not null check (payer in ('partner', 'employee', 'platform')),
  partner_id uuid references clinic_finance.partners(id),
  employee_id uuid references public.admins(id),
  party text references clinic_finance.month_end_parties(key),
  payer_name text not null check (length(btrim(payer_name)) >= 1),
  account text not null references clinic_finance.accounts(code),   -- who the centre owes instead of the supplier
  paid_on date not null,
  proof text not null unique,
  twins jsonb not null default '[]'::jsonb,   -- what looked like the same money when it was asked for, and the maker said it is another payment
  created_at timestamptz not null default now(),
  check (num_nonnulls(partner_id, employee_id, party) = 1 and (payer = 'partner') = (partner_id is not null) and (payer = 'employee') = (employee_id is not null)));
alter table clinic_finance.supplier_outside_payments enable row level security;
revoke all on clinic_finance.supplier_outside_payments from public, anon, authenticated;
create table clinic_finance.supplier_outside_settings(id boolean primary key default true check (id), enabled boolean not null default false,
  payers text[] not null default '{partner}' check (cardinality(payers) > 0 and payers <@ array['partner', 'employee', 'platform']));
insert into clinic_finance.supplier_outside_settings default values;
alter table clinic_finance.supplier_outside_settings enable row level security;
revoke all on clinic_finance.supplier_outside_settings from public, anon, authenticated;
create table clinic_finance.supplier_outside_saved_defs(ord serial, name text primary key, def text not null, new_md5 text);
alter table clinic_finance.supplier_outside_saved_defs enable row level security;
revoke all on clinic_finance.supplier_outside_saved_defs from public, anon, authenticated;
insert into clinic_finance.supplier_outside_saved_defs(name, def) select 'method check', pg_get_constraintdef(c.oid) from pg_constraint c where c.conrelid = 'clinic_finance.supplier_actions'::regclass and c.conname = 'supplier_actions_method_check';
alter table clinic_finance.supplier_actions drop constraint supplier_actions_method_check;
alter table clinic_finance.supplier_actions add constraint supplier_actions_method_check check (method in ('cash', 'bank', 'instapay', 'cheque', 'outside'));

-- the account that takes the debt over, asked for at the approval. The person who paid never approves the payment
create function clinic_finance.supplier_outside_account(p_id uuid) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_finance.supplier_outside_payments%rowtype;
begin
  select * into o from clinic_finance.supplier_outside_payments z where z.action_id = p_id;
  if not found then raise exception 'لم يُحدَّد من دفع هذا السداد'; end if;
  if o.employee_id = public.my_admin_id() then raise exception 'لا يمكن لمن دفع المبلغ أن يعتمد السداد' using errcode = '42501'; end if;
  if o.partner_id is not null and not exists (select 1 from clinic_finance.partners z where z.id = o.partner_id and z.active and z.account = o.account) then raise exception 'تغيّر حساب الشريك: ارفض الطلب وقدّم طلبًا جديدًا'; end if;
  return o.account;
end $$;
revoke all on function clinic_finance.supplier_outside_account(uuid) from public, anon, authenticated;

-- the same money recorded another way, so nothing is counted twice: a payment of the same amount to this supplier, a drawer request for it, the partner's cash that came into the safe,
-- an entry that already gave the partner this amount, or the partner's card purchase in «مصروفات ومطالبات» that is not posted yet. Ten days around the day of payment
create function clinic_finance.supplier_outside_twins(p_supplier uuid, p_account text, p_partner uuid, p_amount numeric, p_day date, p_self uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb; c jsonb := '[]'::jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object('what', z.what, 'day', z.day, 'ref', left(coalesce(z.ref, ''), 120)) order by z.day desc), '[]'::jsonb) into v from (
    select case a.status when 'pending' then 'طلب سداد للمورد نفسه بالمبلغ نفسه' else 'سداد للمورد نفسه بالمبلغ نفسه' end what, coalesce(o.paid_on, (a.created_at at time zone 'Africa/Cairo')::date) as day, a.reference ref
      from clinic_finance.supplier_actions a left join clinic_finance.supplier_outside_payments o on o.action_id = a.id
     where a.supplier_id = p_supplier and a.kind = 'supplier_payment' and a.status in ('pending', 'approved') and a.amount = p_amount and a.id is distinct from p_self
       and (coalesce(o.paid_on, (a.created_at at time zone 'Africa/Cairo')::date) between p_day - 10 and p_day + 10 or (a.created_at at time zone 'Africa/Cairo')::date between p_day - 10 and p_day + 10)
    union all
    select 'طلب صرف من الدرج للمورد نفسه بالمبلغ نفسه', (q.requested_at at time zone 'Africa/Cairo')::date, q.reason from clinic_finance.drawer_requests q
     where q.supplier_id = p_supplier and q.status in ('pending', 'first_ok', 'approved') and q.amount = p_amount
    union all
    select 'توريد من الشريك إلى الخزينة بالمبلغ نفسه', (v2.created_at at time zone 'Africa/Cairo')::date, v2.reason from clinic_finance.partner_moves v2
     where p_partner is not null and v2.partner_id = p_partner and v2.kind = 'deposit' and v2.status in ('pending', 'approved') and v2.amount = p_amount and (v2.created_at at time zone 'Africa/Cairo')::date between p_day - 10 and p_day + 10
    union all
    select 'قيد سابق أضاف المبلغ نفسه إلى حساب الشريك', (e.created_at at time zone 'Africa/Cairo')::date, e.description from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
     where p_partner is not null and l.account = p_account and l.credit = p_amount and (e.created_at at time zone 'Africa/Cairo')::date >= p_day - 10 and e.source not in ('partner_move', 'supplier_payment')) z;
  if p_partner is not null and to_regprocedure('clinic_finance.ec_movements()') is not null then
    execute $q$select coalesce(jsonb_agg(jsonb_build_object('what', 'مشتريات بكارت الشريك في «مصروفات ومطالبات» بالمبلغ نفسه', 'day', x.day, 'ref', left(coalesce(x.vendor, ''), 120)) order by x.day desc), '[]'::jsonb)
      from clinic_finance.ec_movements() x where x.class = 'partner_card' and x.kind = 'charge' and x.credit_account = $1 and x.amount = $2 and not x.posted and x.day between $3 - 10 and $3 + 10$q$ into c using p_account, p_amount, p_day;
  end if;
  return v || c;
end $$;
revoke all on function clinic_finance.supplier_outside_twins(uuid, text, uuid, numeric, date, uuid) from public, anon, authenticated;

-- «سداد من خارج الخزينة»: the supplier was paid with money that never left our safe, drawers or bank
--   context: is it on, who can be named as the payer, and for one supplier who paid what. detail: one request, for whoever approves. request: who, when, how much, the photo.
--   The approval is the one of every supplier payment (the same command, somebody else)
create function public.clinic_finance_supplier_outside(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; sup uuid; amt numeric; tot numeric; d date; tok uuid; who text; nm text; acct text; pid uuid; eid uuid; pk text; prf text; ref text; inv jsonb; r jsonb; ra clinic_finance.supplier_actions%rowtype; st clinic_finance.supplier_outside_settings%rowtype; tw jsonb; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  p := coalesce(p, '{}'::jsonb);
  if not clinic_finance.sees_default_branch() then raise exception 'الموردون تابعون للفرع الرئيسي' using errcode = '42501'; end if;
  select * into st from clinic_finance.supplier_outside_settings;
  if p_action = 'context' then
    me := clinic_finance.require_access('view');
    begin sup := (p->>'supplier_id')::uuid; exception when others then sup := null; end;
    return jsonb_build_object('enabled', st.enabled, 'payers', to_jsonb(st.payers), 'can_create', st.enabled and clinic_finance.supplier_page_writer(),
      'paid_by', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'status', a.status, 'name', o.payer_name, 'day', o.paid_on,
                    'debts', (select coalesce(jsonb_agg(coalesce(k.receipt_id, k.opening_id, k.choice_id)), '[]'::jsonb) from clinic_finance.supplier_payment_invoices k where k.action_id = a.id)) order by o.paid_on desc), '[]'::jsonb)
                    from clinic_finance.supplier_outside_payments o join clinic_finance.supplier_actions a on a.id = o.action_id where sup is not null and a.supplier_id = sup and a.status in ('pending', 'approved')),
      'partners', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name) order by z.name), '[]'::jsonb) from clinic_finance.partners z where z.active and 'partner' = any(st.payers)),
      'employees', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name) order by z.name), '[]'::jsonb) from public.admins z where z.active and btrim(coalesce(z.name, '')) <> '' and 'employee' = any(st.payers)),
      'platforms', (select coalesce(jsonb_agg(jsonb_build_object('id', z.key, 'name', z.name) order by z.sort), '[]'::jsonb) from clinic_finance.month_end_parties z where 'platform' = any(st.payers) and z.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret')));
  elsif p_action = 'detail' then
    me := clinic_finance.require_access('view');
    begin select a.* into ra from clinic_finance.supplier_actions a where a.id = (p->>'id')::uuid and a.method = 'outside'; exception when others then ra.id := null; end;
    if ra.id is null then raise exception 'السداد غير موجود'; end if;
    return (select jsonb_build_object('id', ra.id, 'status', ra.status, 'amount', ra.amount, 'supplier', (select z.name from public.inventory_suppliers z where z.id = ra.supplier_id), 'payer', o.payer, 'payer_name', o.payer_name,
        'paid_on', o.paid_on, 'by', (select z.name from public.admins z where z.id = ra.created_by), 'mine', ra.created_by = me, 'can_review', coalesce(clinic_finance.allowed('review'), false) and ra.status = 'pending' and ra.created_by <> me and o.employee_id is distinct from me,
        'proof', o.proof, 'note', ra.payload->>'note', 'debts', (select coalesce(jsonb_agg(jsonb_build_object('label', d.label, 'kind', d.kind, 'day', d.day, 'amount', k.amount) order by d.day), '[]'::jsonb)
          from clinic_finance.supplier_payment_invoices k join clinic_finance.supplier_debts(ra.supplier_id) d on d.id = coalesce(k.receipt_id, k.opening_id, k.choice_id) where k.action_id = ra.id),
        'twins', clinic_finance.supplier_outside_twins(ra.supplier_id, o.account, o.partner_id, ra.amount, o.paid_on, ra.id)) from clinic_finance.supplier_outside_payments o where o.action_id = ra.id);
  elsif p_action <> 'request' then raise exception 'إجراء غير معروف'; end if;

  me := clinic_finance.require_access('create');
  begin tok := (p->>'token')::uuid; sup := (p->>'supplier_id')::uuid; exception when others then tok := null; end;
  if tok is null then raise exception 'طلب غير صالح'; end if;
  select * into ra from clinic_finance.supplier_actions where created_by = me and token = tok;
  if found then return jsonb_build_object('id', ra.id, 'amount', ra.amount, 'repeat', true); end if;
  if not st.enabled then raise exception 'تسجيل السداد من خارج الخزينة غير مفعّل بعد'; end if;
  if not exists (select 1 from public.inventory_suppliers where id = sup and active) then raise exception 'اختر المورد'; end if;
  begin amt := (p->>'amount')::numeric; exception when others then amt := null; end;
  if amt is null or amt <= 0 or amt::text in ('NaN', 'Infinity', '-Infinity') or amt <> round(amt, 2) then raise exception 'اكتب المبلغ'; end if;
  begin d := (p->>'paid_on')::date; exception when others then d := null; end;
  if d is null or d > today then raise exception 'اكتب تاريخ الدفع، على ألا يكون بعد تاريخ اليوم'; end if;
  who := p->>'payer';
  if who is null or not who = any(st.payers) then raise exception 'يُسجَّل حاليًا ما دفعه الشركاء فقط'; end if;
  begin
    if who = 'partner' then pid := (p->>'payer_id')::uuid; elsif who = 'employee' then eid := (p->>'payer_id')::uuid; elsif who = 'platform' then pk := p->>'payer_id'; end if;
  exception when others then null; end;
  if who = 'partner' then select z.name, z.account into nm, acct from clinic_finance.partners z where z.id = pid and z.active;
  elsif who = 'employee' then select z.name, '2135' into nm, acct from public.admins z where z.id = eid and z.active;
  elsif who = 'platform' then select z.name, '2112' into nm, acct from clinic_finance.month_end_parties z where z.key = pk and z.key in ('vezeeta', 'clinidu', 'akshef', 'kafaret'); end if;
  if nm is null then raise exception 'اختر من دفع المبلغ'; end if;
  if who = 'platform' and not exists (select 1 from clinic_finance.accounts z where z.code = '2112') then raise exception 'حساب المنصات غير موجود'; end if;
  prf := btrim(coalesce(p->>'proof', ''));
  if prf = '' then raise exception 'أرفق صورة الفاتورة أو إيصال الدفع'; end if;
  if prf !~ ('^suppliers/' || sup || '/' || me || '/[A-Za-z0-9._-]{8,80}$') or not exists (select 1 from storage.objects o where o.bucket_id = 'payment-proofs' and o.name = prf) then raise exception 'لم يتم رفع الصورة: أعد رفعها'; end if;
  if exists (select 1 from clinic_finance.supplier_outside_payments z where z.proof = prf) then raise exception 'هذه الصورة مستخدمة في سداد آخر'; end if;
  perform pg_advisory_xact_lock(hashtextextended('supplier-pay-supplier:' || sup, 0));
  -- nothing is written yet: the maker sees what looks like the same money, and says it is another payment
  tw := clinic_finance.supplier_outside_twins(sup, acct, pid, amt, d);
  if jsonb_array_length(tw) > 0 and coalesce(p->>'sure', '') <> 'true' then return jsonb_build_object('twins', tw); end if;
  -- the invoices somebody chose, or the oldest first: the link is written with the request, in this same call
  if jsonb_typeof(p->'invoices') = 'array' and jsonb_array_length(p->'invoices') > 0 then
    inv := p->'invoices';
    if (select sum((e->>'amount')::numeric) from jsonb_array_elements(inv) e) is distinct from amt then raise exception 'يجب أن يساوي مجموع الفواتير المبلغ المدفوع'; end if;
  else
    select coalesce(sum(l.open), 0) into tot from clinic_finance.supplier_open_lines(sup) l;
    if amt > tot then raise exception 'المبلغ (% جنيه) أكبر من إجمالي المستحق للمورد (% جنيه)', to_char(amt, 'FM999999990.00'), to_char(tot, 'FM999999990.00'); end if;
    select jsonb_agg(jsonb_build_object('id', a.id, 'amount', a.take) order by a.ord) into inv from clinic_finance.supplier_allocate(sup, amt) a;
  end if;
  ref := btrim(coalesce(p->>'reference', '')); if length(ref) < 2 then ref := 'خارج الخزينة ' || to_char(d, 'YYYY-MM-DD') || ' — ' || upper(left(tok::text, 8)); end if;
  perform set_config('clinic_finance.supplier_outside', 'on', true);
  r := clinic_finance.supplier_pay_before_wht('request', jsonb_build_object('supplier_id', sup, 'method', 'outside', 'reference', ref, 'token', tok, 'invoices', inv,
         'note', left('سداد من خارج الخزينة — دفعه ' || nm || ' يوم ' || to_char(d, 'DD/MM/YYYY') || coalesce(' — ' || nullif(btrim(coalesce(p->>'note', '')), ''), ''), 500)));
  perform set_config('clinic_finance.supplier_outside', '', true);
  insert into clinic_finance.supplier_outside_payments(action_id, payer, partner_id, employee_id, party, payer_name, account, paid_on, proof, twins) values ((r->>'id')::uuid, who, pid, eid, pk, nm, acct, d, prf, tw);
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'supplier_outside_request', (r->>'id')::uuid, jsonb_build_object('payer', who, 'account', acct, 'paid_on', d, 'amount', amt, 'twins', tw));
  return r || jsonb_build_object('invoices', inv);
end $$;
revoke all on function public.clinic_finance_supplier_outside(text, jsonb) from public, anon, authenticated;
grant execute on function public.clinic_finance_supplier_outside(text, jsonb) to authenticated;

do $do$
declare f record; r record; d text; n int;
begin
  create temp table supplier_outside_patch(ord serial, fn text, n int, a text, b text) on commit drop;
  insert into supplier_outside_patch(fn, n, a, b) values
    -- «outside» gets in only through the function above
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$if m not in ('cash', 'bank', 'instapay', 'cheque') then$a$, $b$if m not in ('cash', 'bank', 'instapay', 'cheque') and not (m = 'outside' and coalesce(current_setting('clinic_finance.supplier_outside', true), '') = 'on') then$b$),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', 1, $a$and not (k='supplier_payment' and p_payload->>'method'='cheque')$a$, $b$and not (k='supplier_payment' and p_payload->>'method'='cheque') and not (k='supplier_payment' and p_payload->>'method'='outside' and coalesce(current_setting('clinic_finance.supplier_outside',true),'')='on')$b$),
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', 1, $a$when r.method='cheque' then '2113' else '1112' end$a$, $b$when r.method='cheque' then '2113' when r.method='outside' then clinic_finance.supplier_outside_account(r.id) else '1112' end$b$),
    -- whoever approves opens the photo: until now only the uploader and the files of the supplier's page were readable
    ('public.supplier_file_allowed(text,boolean)', 1, $a$or exists (select 1 from clinic_finance.supplier_files f where f.path = p_name and f.removed_at is null);$a$, $b$or exists (select 1 from clinic_finance.supplier_files f where f.path = p_name and f.removed_at is null)
    or exists (select 1 from clinic_finance.supplier_outside_payments z where z.proof = p_name);$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$when 'cheque' then 'شيك' else a.method end$a$, $b$when 'cheque' then 'شيك' when 'outside' then 'خارج الخزينة' else a.method end$b$);
  for f in select p.fn from supplier_outside_patch p group by p.fn order by min(p.ord) loop
    d := pg_get_functiondef(to_regprocedure(f.fn)); insert into clinic_finance.supplier_outside_saved_defs(name, def) values (f.fn, d);
    for r in select * from supplier_outside_patch p where p.fn = f.fn order by p.ord loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> r.n then raise exception 'نقطة التعديل % في % وُجدت % مرة', r.ord, f.fn, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
    update clinic_finance.supplier_outside_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(f.fn)) where s.name = f.fn;
  end loop;
  drop table supplier_outside_patch;
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $$ declare r jsonb; begin
  r := pg_temp.out_('maker', '{}');
  insert into spo_res values ('02a the switch is off after the file: refused, and the screen is told so', r->>'error' = 'تسجيل السداد من خارج الخزينة غير مفعّل بعد' and pg_temp.as_('maker', 'clinic_finance_supplier_outside', 'context', '{}')->>'enabled' = 'false', r::text);
  update clinic_finance.supplier_outside_settings set enabled = true;
  r := pg_temp.out_('maker', jsonb_build_object('payer', 'employee', 'payer_id', pg_temp.id_('boss')));
  insert into spo_res values ('02b switched on: partners only, an employee is not accepted and not listed', r->>'error' = 'يُسجَّل حاليًا ما دفعه الشركاء فقط' and jsonb_array_length(pg_temp.as_('maker', 'clinic_finance_supplier_outside', 'context', '{}')->'employees') = 0, r::text);
  -- the other two payers are built and closed: they are opened here to be tried
  update clinic_finance.supplier_outside_settings set payers = '{partner,employee,platform}';
end $$;
do $$ declare r jsonb; m text; m2 text; id1 text; acct text := (select j #>> '{}' from spo_keep where k = 'acct'); money numeric := (select (j #>> '{}')::numeric from spo_keep where k = 'money'); begin
  r := pg_temp.pay(jsonb_build_array(pg_temp.inv('fix', 3700)), '{"method": "outside"}');
  insert into spo_res values ('02 the ordinary payment request still refuses it: only the new function lets it in', r->>'error' = 'حدد طريقة السداد', r::text);
  insert into spo_res select '03 refused without: ' || t.k, z.v->>'error' like t.want, coalesce(z.v->>'error', z.v::text) from (values
    ('a proof', '{"proof": ""}'::jsonb, 'أرفق صورة الفاتورة أو إيصال الدفع'), ('a proof that was uploaded', jsonb_build_object('proof', pg_temp.proof('maker', '9')), 'لم يتم رفع الصورة%'), ('a payer', '{"payer_id": null}', 'اختر من دفع المبلغ'), ('who kind of payer', '{"payer": "bank"}', 'يُسجَّل حاليًا%'),
    ('the day', '{"paid_on": null}', 'اكتب تاريخ الدفع%'), ('a day that came', jsonb_build_object('paid_on', (now() at time zone 'Africa/Cairo')::date + 1), 'اكتب تاريخ الدفع%'), ('an amount we owe', '{"amount": 9000}', 'المبلغ (9000.00%')) t(k, p, want)
    cross join lateral (select pg_temp.out_('maker', t.p) v) z;
  r := pg_temp.out_('cash', '{}');
  insert into spo_res values ('04 the reception cannot ask for it', r->>'error' is not null and not r ? 'id', r::text);
  r := pg_temp.out_('maker', jsonb_build_object('amount', 3700, 'invoices', jsonb_build_array(pg_temp.inv('fix', 3700)))); id1 := r->>'id';
  insert into spo_res values ('05 asked for: linked to its debt in the same step, held, nothing posted', id1 is not null and pg_temp.agrees(pg_temp.id_('sup')::uuid) and pg_temp.sum_open() = 300 and pg_temp.bal() = 4000 and pg_temp.posted(id1) is null
    and (select z.amount from clinic_finance.supplier_payment_invoices z where z.action_id = id1::uuid and z.choice_id = pg_temp.id_('fix')::uuid) = 3700, r::text);
  m2 := pg_temp.as_('boss', 'clinic_finance_supplier_outside', 'detail', jsonb_build_object('id', id1))::text;
  insert into spo_res values ('05a whoever approves sees who paid, the day, who recorded it, the debts and the photo', m2::jsonb->>'payer_name' like 'شريك تجربة%' and (m2::jsonb->>'can_review')::boolean and not (m2::jsonb->>'mine')::boolean
    and m2::jsonb->>'proof' = pg_temp.proof('maker', '1') and pg_temp.reads_('boss', pg_temp.proof('maker', '1')) and not pg_temp.reads_('boss', pg_temp.proof('maker', '2')) and not pg_temp.reads_('cash', pg_temp.proof('maker', '1')) and jsonb_array_length(m2::jsonb->'debts') = 1 and m2::jsonb->'twins' = '[]'::jsonb, m2);
  m := pg_temp.yes_('maker', id1);
  insert into spo_res values ('06 whoever asked cannot approve', m <> 'ok' and pg_temp.bal() = 4000, m);
  m := pg_temp.yes_('boss', id1);
  insert into spo_res values ('07 somebody else approves: 3,700 leaves the supplier and is owed to the partner', m = 'ok' and pg_temp.posted(id1) = 'Dr 2111 3700.00 / Cr ' || acct || ' 3700.00' and pg_temp.bal() = 300 and pg_temp.sum_open() = 300, m || ' ' || coalesce(pg_temp.posted(id1), ''));
  insert into spo_res values ('08 no safe, drawer, bank, card or wallet moved', pg_temp.money_() = money, pg_temp.money_() || ' / ' || money);
  insert into spo_res values ('09 the supplier page: the debt is settled, the statement says it was outside the safe', pg_temp.row_(pg_temp.page(), 'settled', 'fix')->>'method' = 'outside'
    and exists (select 1 from clinic_finance.supplier_statement_rows(pg_temp.id_('sup')::uuid) z where z.label like '%(خارج الخزينة%'), '');
  r := pg_temp.out_('maker', jsonb_build_object('amount', 3700, 'proof', pg_temp.proof('maker', '2')));
  insert into spo_res values ('09a the same amount again for this supplier: nothing is written, it says what it looks like', not r ? 'id' and not r ? 'error' and jsonb_array_length(r->'twins') >= 1
    and (select count(*) from clinic_finance.supplier_outside_payments) = 1, r::text);
  insert into clinic_finance.partner_moves(partner_id, kind, amount, method, reason, created_by, token) values (pg_temp.id_('partner')::uuid, 'deposit', 77, 'bank', 'توريد تجربة', pg_temp.id_('maker')::uuid, gen_random_uuid());
  r := pg_temp.out_('maker', jsonb_build_object('amount', 77, 'proof', pg_temp.proof('maker', '2')));
  insert into spo_res values ('09b money the partner put in our safe is not recorded a second time', r->'twins'->0->>'what' = 'توريد من الشريك إلى الخزينة بالمبلغ نفسه' and not r ? 'id', r::text);
  r := pg_temp.out_('maker', jsonb_build_object('amount', 77, 'sure', true, 'proof', pg_temp.proof('maker', '4')));
  perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = pg_temp.id_('boss')::uuid), true);
  begin perform public.clinic_finance_supplier_command('review', jsonb_build_object('id', r->>'id', 'approve', false, 'note', 'تجربة رفض'), gen_random_uuid()); m := 'ok'; exception when others then m := sqlerrm; end; perform set_config('request.jwt.claim.sub', '', true);
  insert into spo_res values ('09c the maker says it is another payment: filed with what it looked like; refused by the other person: nothing is posted, the debt is free again', r ? 'id' and m = 'ok' and pg_temp.posted(r->>'id') is null
    and (select jsonb_array_length(o.twins) from clinic_finance.supplier_outside_payments o where o.action_id = (r->>'id')::uuid) = 1 and pg_temp.sum_open() = 300 and pg_temp.bal() = 300, m || r::text);
  r := pg_temp.out_('maker', '{}');
  insert into spo_res values ('10 one proof serves one payment', r->>'error' = 'هذه الصورة مستخدمة في سداد آخر', r::text);
  r := pg_temp.out_('maker', jsonb_build_object('payer', 'employee', 'payer_id', pg_temp.id_('boss'), 'proof', pg_temp.proof('maker', '2')));
  m := pg_temp.yes_('boss', r->>'id');
  insert into spo_res values ('11 an employee who paid cannot approve it', m = 'لا يمكن لمن دفع المبلغ أن يعتمد السداد' and pg_temp.bal() = 300, m || r::text);
  r := pg_temp.as_('boss', 'clinic_finance_supplier_outside', 'request', jsonb_build_object('supplier_id', pg_temp.id_('sup'), 'payer', 'platform', 'payer_id', 'vezeeta', 'amount', 50, 'paid_on', (now() at time zone 'Africa/Cairo')::date, 'proof', pg_temp.proof('maker', '3'), 'token', gen_random_uuid()));
  insert into spo_res values ('12 a proof somebody else uploaded is refused', r->>'error' like 'لم يتم رفع الصورة%', r::text);
  r := pg_temp.out_('maker', jsonb_build_object('payer', 'platform', 'payer_id', 'vezeeta', 'amount', 50, 'proof', pg_temp.proof('maker', '3'))); m := pg_temp.yes_('boss', r->>'id');
  insert into spo_res values ('13 a platform''s money: owed to the platform, the oldest debt takes it, no cash moves', m = 'ok' and pg_temp.posted(r->>'id') = 'Dr 2111 50.00 / Cr 2112 50.00' and pg_temp.bal() = 250 and pg_temp.money_() = money
    and exists (select 1 from clinic_finance.supplier_payment_invoices z where z.action_id = (r->>'id')::uuid and z.receipt_id = pg_temp.id_('inv2')::uuid), m || r::text);
  r := pg_temp.as_('maker', 'clinic_finance_supplier_outside', 'context', '{}');
  insert into spo_res values ('14 who can be named: partners, employees, platforms, and no account numbers or balances', jsonb_array_length(r->'partners') > 0 and jsonb_array_length(r->'employees') > 0 and jsonb_array_length(r->'platforms') > 0 and r::text not like '%account%', '');
end $$;
insert into spo_res select '14a what was in the books before is untouched: ledger, journal, drawers and safes, open shifts', pg_temp.books() = b, b || ' -> ' || pg_temp.books() from _books;
-- the rollback refuses while such a payment exists. Here they go, to show the exact way back
delete from clinic_finance.supplier_outside_payments; delete from clinic_finance.supplier_payment_invoices z using clinic_finance.supplier_actions a where a.id = z.action_id and a.method = 'outside'; delete from clinic_finance.supplier_actions where method = 'outside';
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.supplier_outside_payments') is null then raise exception 'الملف 20270103303000 غير مطبّق'; end if;
  if exists (select 1 from clinic_finance.supplier_actions where method = 'outside') then raise exception 'يوجد سداد مسجّل خارج الخزينة: لا يمكن التراجع قبل معالجته'; end if;
  for r in select * from clinic_finance.supplier_outside_saved_defs where new_md5 is not null loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.name)) is distinct from r.new_md5 then raise exception '% تغيّرت بعد هذا الملف: تراجع عن الأحدث أولًا', r.name; end if;
    execute r.def;
  end loop;
  alter table clinic_finance.supplier_actions drop constraint supplier_actions_method_check;
  execute 'alter table clinic_finance.supplier_actions add constraint supplier_actions_method_check ' || (select s.def from clinic_finance.supplier_outside_saved_defs s where s.name = 'method check');
end $$;
drop function public.clinic_finance_supplier_outside(text, jsonb);
drop function clinic_finance.supplier_outside_account(uuid);
drop function clinic_finance.supplier_outside_twins(uuid, text, uuid, numeric, date, uuid);
drop table clinic_finance.supplier_outside_payments;
drop table clinic_finance.supplier_outside_saved_defs;
drop table clinic_finance.supplier_outside_settings;
-- <<< rollback <<<
insert into spo_res select '15 the rollback gives every body back byte for byte, same rights', (select j from spo_keep where k = 'defs') = pg_temp.defs(), '';
select chk, ok, detail from spo_res union all select '99 all', bool_and(ok is true), count(*) filter (where ok is not true) || ' failed' from spo_res order by 1;
rollback;
