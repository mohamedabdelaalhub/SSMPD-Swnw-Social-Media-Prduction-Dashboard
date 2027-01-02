-- LIVE dry-run of 20270104600500_prepaid_receipt_readers_more: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 26 rows, all ok.
-- The same visit paid BEFORE its service is posted and paid AFTER it, with posting at «إنهاء» off and on: the department's net, the refund quote, the work day, the report of a mistake, «على حساب الموظف».
-- The body and the way back are the files themselves, word for word. It stops itself after 48 seconds.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
-- 20270104600000_prepaid_receipt_readers comes first: while it is not on the server yet this file carries it, word for word
do $need$ begin if to_regclass('clinic_reception.receipt_pays') is null then execute $file$set local lock_timeout = '5s';
-- what each receipt paid: 'direct' = its own line on the invoice, 'credit' = the invoice used the patient's credit and this receipt is where that credit came from
create view clinic_reception.receipt_pays as
  select a.payment_id, a.invoice_id, a.amount, 'direct'::text via, a.created_at used_at, a.id allocation_id from clinic_reception.allocations a where a.payment_id is not null
  union all
  select u.payment_id, a.invoice_id, u.amount, 'credit'::text, u.created_at, a.id from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id;
revoke all on clinic_reception.receipt_pays from public, anon, authenticated;
-- the receipt's own lines were read by a full scan of the table, once for every receipt on a screen
create index allocations_payment on clinic_reception.allocations (payment_id) where payment_id is not null;
-- from when a prepaid visit's platform share is set aside: the work day on which posting at «إنهاء» was turned on
create function clinic_finance.platform_prepaid_from() returns timestamptz language sql stable set search_path = pg_catalog as $$ select '2027-01-02 04:00:00+02'::timestamptz $$;
revoke all on function clinic_finance.platform_prepaid_from() from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then
  revoke all on clinic_reception.receipt_pays from service_role; revoke all on function clinic_finance.platform_prepaid_from() from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.platform_share_rows(uuid,date)', 'ef39dec2c42995101df75948b29e2568', 'c0eea65f7fd35f926546dc41175a57a3'),
    ('public.clinic_reception_visit_reopen(uuid,uuid,text,uuid)', 'b743f21a337fc01357bc6dd4631bc9c7', 'ea3c7a985359fe485a7aa0b2fc61ad01'),
    ('public.report_case_lines(date,date,uuid)', '1316a1c7c61d41f69411aa5550b476a2', '9336d45341b99ea835dd0b2ff8c17f47'),
    ('clinic_finance.movement_people(uuid)', 'd8fcc8e4a9d885c2ccc18b64a98b66f5', '91867e6a838f628909f4d03b731ddce6'),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', '9b623f46a08866a423ccaa913a0fa0cc', '16b23c503210cb4e6925957c4253cf07')) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = x.now_ then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> x.was then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.platform_share_rows(uuid,date)', $q$    join clinic_reception.allocations al on al.payment_id = pp.id
$q$,
     $q$    join clinic_reception.receipt_pays al on al.payment_id = pp.id and (al.via = 'direct' or al.used_at >= clinic_finance.platform_prepaid_from())   -- also paid before it was posted (20270104600000)
$q$),
    ('public.clinic_reception_visit_reopen(uuid,uuid,text,uuid)', $q$where i.visit_id = v.id and al.source = 'payment')$q$,
     $q$where i.visit_id = v.id and al.source in ('payment', 'credit'))$q$),
    ('public.report_case_lines(date,date,uuid)', $q$from clinic_reception.allocations al join clinic_reception.payments p on p.id = al.payment_id$q$,
     $q$from clinic_reception.receipt_pays al join clinic_reception.payments p on p.id = al.payment_id$q$),
    ('clinic_finance.movement_people(uuid)', $q$select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id$q$,
     $q$select a.invoice_id id from pay, clinic_reception.receipt_pays a where a.payment_id = p_source$q$),
    ('clinic_finance.movement_people(uuid)', $q$coalesce((select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id), (select adv.doc from adv))$q$,
     $q$coalesce((select adv.doc from adv), (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id))$q$),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', $q$select string_agg(distinct i.description,' + ') descr from clinic_reception.allocations a$q$,
     $q$select string_agg(distinct i.description,' + ') descr from clinic_reception.receipt_pays a$q$),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', $q$select e.name payer,c.amount claim,i.amount total from clinic_reception.allocations a$q$,
     $q$select e.name payer,c.amount claim,i.amount total from clinic_reception.receipt_pays a$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
$file$; end if; end $need$;
create temp table t_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table k(k text primary key, id uuid) on commit drop;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into t_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.g(p text) returns uuid language sql as $f$ select id from k where k = p $f$;
create function pg_temp.put(p text, p_id uuid) returns void language sql as $f$ insert into k values (p, p_id) on conflict (k) do update set id = excluded.id $f$;
create function pg_temp.sigs() returns table(sig text, d text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and s.nspname in ('public', 'clinic_finance', 'clinic_reception', 'clinic_prices', 'clinic_people', 'clinic_inventory', 'ro_inner') $f$;
create temp table t_defs on commit drop as select * from pg_temp.sigs();
create temp table t_keep_s on commit drop as select id, md5(s::text) m from clinic_finance.shifts s where status = 'open';
create temp table t_keep_l on commit drop as select count(*) n, coalesce(sum(l.debit), 0) d, coalesce(sum(l.credit), 0) c, coalesce(max(e.event_no), 0) e from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id;
create temp table tm(ms int) on commit drop;
create function pg_temp.rpc(p_who text, p_sql text, p jsonb default '{}', p_token uuid default gen_random_uuid()) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; t0 timestamptz := clock_timestamp(); begin
  if t0 > now() + interval '48 seconds' then raise exception 'stopped after 48 seconds so that nobody waits'; end if;
  select user_id::text into u from public.admins where id = pg_temp.g(p_who);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p, p_token; execute 'set constraints all immediate'; execute 'set constraints all deferred';
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into tm values ((extract(epoch from clock_timestamp() - t0) * 1000)::int);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.cmd(p_who text, p_action text, p jsonb, p_token uuid default gen_random_uuid()) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, format('select public.clinic_reception_command(%L, %L, $1, $2)', pg_temp.g('ws'), p_action), p, p_token) $f$;
create function pg_temp.ask(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, format('select public.%I(%L, %L, $1)', p_fn, pg_temp.g('ws'), p_action), p) $f$;
-- everything one visit wrote: the reception journal by source and account, the invoice, the share of the doctor, the stock, the claims
create function pg_temp.fp(p text) returns text language sql as $f$ select concat_ws(' ; ',
  (select string_agg(z.source || ' ' || z.account || ' ' || z.a, ', ' order by z.source, z.account) from (select j.source, l.account, sum(l.debit - l.credit) a from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.dimensions->>'visit_id' = pg_temp.g(p || '.v')::text or j.dimensions->>'invoice_id' in (select i.id::text from clinic_reception.invoices i where i.visit_id = pg_temp.g(p || '.v')) group by 1, 2) z),
  (select 'inv ' || count(*) || ' ' || coalesce(sum(i.amount), 0) || ' due ' || coalesce(sum(clinic_reception.due(i.id)), 0) from clinic_reception.invoices i where i.visit_id = pg_temp.g(p || '.v')),
  (select 'orders ' || string_agg(o.status || ' ' || o.quantity || ' fee ' || coalesce(o.doctor_fee, 0) || ' cost ' || coalesce(o.cost, 0) || ' net ' || coalesce(o.net_revenue, 0), ' + ' order by o.snapshot->>'name') from clinic_reception.orders o where o.visit_id = pg_temp.g(p || '.v')),
  (select 'stock ' || coalesce(sum(m.quantity), 0) from clinic_reception.movements m join clinic_reception.orders o on o.id = m.source_id where o.visit_id = pg_temp.g(p || '.v')),
  (select 'claims ' || coalesce(sum(c.amount), 0) from clinic_reception.claims c join clinic_reception.invoices i on i.id = c.invoice_id where i.visit_id = pg_temp.g(p || '.v'))) $f$;
create function pg_temp.moved() returns text language sql as $f$ select concat_ws(' ', (select count(*) from clinic_finance.entries where created_at >= now()), (select count(*) from clinic_reception.journal where created_at >= now()),
  (select count(*) from clinic_reception.invoices where created_at >= now()), (select count(*) from clinic_reception.movements where created_at >= now()), (select count(*) from public.inventory_movements where created_at >= now()), (select count(*) from clinic_reception.device_uses where created_at >= now()),
  (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.registers g on g.account_code = l.account where g.id in (pg_temp.g('reg1'), pg_temp.g('reg2')))) $f$;
create function pg_temp.drawer(p text) returns numeric language sql as $f$ select clinic_finance.shift_cash(pg_temp.g(p)) $f$;

-- an invented patient with an open visit and its waiting services; p_svcs names them
create function pg_temp.visit(p text, p_svcs text[], p_opt jsonb default '{}') returns void language plpgsql as $f$
declare pt uuid := coalesce(pg_temp.g(p_opt->>'same'), gen_random_uuid()); ap uuid := gen_random_uuid(); vi uuid := gen_random_uuid(); o uuid; s text; i int := 0; t timestamptz := coalesce((p_opt->>'at')::timestamptz, now() - interval '1 hour'); begin
  execute 'set local session_replication_role = replica';
  if not p_opt ? 'same' then insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pt, pg_temp.g('ws'), 'ZZ-PRE-' || left(pt::text, 8), 'زمردة تجربة استقبال', '010' || lpad((floor(random() * 100000000))::bigint::text, 8, '0'), pg_temp.g('desk1')); end if;
  insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, created_by, referrer_kind, referrer_provider_id, arrived_at)
    values (ap, pg_temp.g('ws'), pt, pg_temp.g('doc'), pg_temp.g('s.' || p_svcs[1]), t, t + interval '10 minutes', 'arrived', coalesce(p_opt->>'source', 'reception'), pg_temp.g('desk1'), case when p_opt ? 'ref' then 'internal' end, case when p_opt ? 'ref' then pg_temp.g('doc2') end, t);
  insert into clinic_reception.visits(id, workspace_id, appointment_id, patient_id, opened_by, opened_at) values (vi, pg_temp.g('ws'), ap, pt, pg_temp.g('desk1'), t);
  insert into clinic_reception.queue_entries(workspace_id, appointment_id, visit_id, patient_id, provider_id, status, scheduled_at, queued_at) values (pg_temp.g('ws'), ap, vi, pt, pg_temp.g('doc'), 'in_service', t, t);
  foreach s in array p_svcs loop
    i := i + 1; o := gen_random_uuid();
    insert into clinic_reception.orders(id, workspace_id, visit_id, service_id, provider_id, price, discount, snapshot, created_by, created_at) select o, x.workspace_id, vi, x.id, pg_temp.g('doc'), x.price, coalesce((p_opt->>'discount')::numeric, 0), to_jsonb(x), pg_temp.g('desk1'), t + i * interval '1 second' from clinic_reception.services x where x.id = pg_temp.g('s.' || s);
    perform pg_temp.put(p || '.o' || i, o);
  end loop;
  if p_opt ? 'cover' then insert into clinic_reception.order_quotes(order_id, workspace_id, contract_id, snapshot, authorization_ref, quoted_by)
    values (pg_temp.g(p || '.o1'), pg_temp.g('ws'), pg_temp.g('contract'), (select to_jsonb(c) || jsonb_build_object('entity_name', 'شركة تجربة استقبال', 'entity_kind', 'insurer') from clinic_reception.entity_contracts c where c.id = pg_temp.g('contract')), 'خطاب تجربة', pg_temp.g('desk1')); end if;
  if p_opt ? 'pack' then
    insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, funded, created_by) values (pg_temp.g('ws'), pt, pg_temp.g('tpl'), 'باكيدج تجربة', 900, 3, current_date + 90, 'تجربة', 900, pg_temp.g('desk1')) returning id into ap;
    insert into clinic_reception.entitlements(package_id, visit_no, service_id, quantity, allocated_value, snapshot) values (ap, 1, pg_temp.g('s.' || p_svcs[1]), 1, 300, '{}') returning id into ap;
    update clinic_reception.orders set entitlement_id = ap where id = pg_temp.g(p || '.o1'); perform pg_temp.put(p || '.en', ap);
  end if;
  execute 'set local session_replication_role = origin';
  perform pg_temp.put(p || '.v', vi); perform pg_temp.put(p || '.p', pt); perform pg_temp.put(p || '.a', (select appointment_id from clinic_reception.visits where id = vi));
end $f$;
create function pg_temp.exec(p_who text, p text, p_n int default 1, p_more jsonb default '{}') returns jsonb language sql as $f$
  select pg_temp.cmd(p_who, 'execute', jsonb_build_object('id', pg_temp.g(p || '.o' || p_n), 'provider_id', pg_temp.g('doc'), 'materials', '[]'::jsonb) || p_more) $f$;
create function pg_temp.fin(p_who text, p text, p_more jsonb default '{}') returns jsonb language sql as $f$ select pg_temp.cmd(p_who, 'visit_close', jsonb_build_object('id', pg_temp.g(p || '.v')) || p_more) $f$;
create function pg_temp.pay(p_who text, p text, p_amount numeric, p_shift text) returns jsonb language sql as $f$
  select pg_temp.cmd(p_who, 'collect', jsonb_build_object('patient_id', pg_temp.g(p || '.p'), 'visit_id', pg_temp.g(p || '.v'), 'method', 'cash', 'amount', p_amount::text, 'reference', 'ZZ-PRE-' || p, 'shift_id', pg_temp.g(p_shift))) $f$;

do $$
declare at text := 'fixture'; ws uuid; br uuid; main uuid; u uuid; g uuid; x uuid; i int; acct text; st uuid; ist uuid; it uuid; iv uuid; lt uuid; d date := (now() at time zone 'Africa/Cairo')::date; dk text := 'zz-pre-' || left(gen_random_uuid()::text, 8); dk2 text := 'zz-prf-' || left(gen_random_uuid()::text, 8);
  nm constant text[] := array['استقبال تجربة أول', 'استقبال تجربة ثانٍ', 'ممرضة تجربة استقبال', 'مديرة تجربة استقبال']; rl constant text[] := array['reception', 'reception', 'nursing', 'super_admin']; kk constant text[] := array['desk1', 'desk2', 'nurse', 'boss'];
  r jsonb; r2 jsonb; w jsonb; m0 text; m1 text; t text; a text; b text; n int; mats jsonb; q record; cash1 numeric; day0 date;
begin
begin
  select y.id, coalesce(y.branch_id, public.default_branch_id()) into ws, br from clinic_reception.workspaces y where y.mode = 'live' and y.branch_id is not distinct from coalesce((select z.branch_id from clinic_reception.workspaces z where z.mode = 'live' and z.branch_id = public.default_branch_id() limit 1), y.branch_id) order by y.created_at limit 1;
  perform pg_temp.put('ws', ws);
  select y.id into main from clinic_finance.registers y where y.treasury_kind = 'main' and y.branch_id = br order by y.created_at limit 1;
  for i in 1..4 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'pre-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'pre-' || left(u::text, 8) || '@invalid.test', nm[i], rl[i], true) returning id into g; perform pg_temp.put(kk[i], g);
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i <= 2 then array['view', 'book', 'execute', 'collect'] when i = 3 then array['view', 'execute'] else array['view', 'manage', 'execute', 'collect', 'review'] end) on conflict do nothing;
  end loop;
  at := 'drawers';
  for i in 1..2 loop
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts y where y.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'PRE dry-run ' || i, 'asset'); insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    g := gen_random_uuid(); perform pg_temp.put('reg' || i, g);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values (g, 'PRE dry-run ' || g, 0, pg_temp.g('boss'), 'collection', acct, pg_temp.g('desk' || i), main, br);
    r := pg_temp.rpc('desk' || i, 'select to_jsonb(public.clinic_booking_shift(''open'', $1, $2))', jsonb_build_object('register_id', g)); if r ? 'error' then raise exception 'open: %', r->>'error'; end if;
  end loop;
  perform clinic_reception.sync_native_links(ws);
  for i in 1..2 loop
    select y.id into x from clinic_finance.shifts y where y.register_id = pg_temp.g('reg' || i); perform pg_temp.put('fs' || i, x);
    select y.id into x from clinic_reception.shifts y where y.finance_shift_id = x; perform pg_temp.put('sh' || i, x);
  end loop;
  at := 'doctor, services and stock';
  st := (clinic_reception.dept_locations(ws, 'قسم تجربة'))[1]; select l.inventory_location_id into ist from clinic_reception.locations l where l.id = st; if ist is null then raise exception 'no store of the general section'; end if;
  perform pg_temp.put('st', st);
  execute 'set local session_replication_role = replica';
  insert into clinic_reception.providers(workspace_id, name, department, branch, doctor_key) values (ws, 'طبيب تجربة استقبال', 'قسم تجربة', 'تجربة', dk) returning id into x; perform pg_temp.put('doc', x);
  insert into clinic_reception.providers(workspace_id, name, department, branch, doctor_key) values (ws, 'طبيب تجربة بديل', 'قسم تجربة', 'تجربة', dk2) returning id into x; perform pg_temp.put('doc2', x);
  insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, track_lots, created_by) values ('شاش تجربة استقبال', 'عام', 'قطعة', 50, 30, true, pg_temp.g('boss')) returning id into iv;
  insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (iv, 'ZZ-PRE', d + 300, 200, 20, pg_temp.g('boss')) returning id into lt;
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by, created_at) values (iv, ist, lt, 'opening_balance', 200, 20, 'import', 'تجربة', pg_temp.g('boss'), now() - interval '1 day');
  insert into clinic_reception.items(workspace_id, code, name, unit, markup, sale_price, highest_cost, track_expiry, inventory_item_id, patient_billable) values (ws, 'ZZ-PRE-' || left(iv::text, 8), 'شاش تجربة استقبال', 'قطعة', 50, 30, 20, true, iv, true) returning id into it; perform pg_temp.put('it', it); perform pg_temp.put('iv', iv);
  for q in select * from (values ('A', 'كشف تجربة', 400, '[]'::jsonb), ('B', 'جلسة تجربة', 250, '[]'), ('C', 'غيار تجربة', 200, jsonb_build_array(jsonb_build_object('item_id', it, 'quantity', 1, 'included', true))), ('L', 'ليزر تجربة', 10, '[]'), ('X', 'خدمة عقدها انتهى', 100, '[]')) y(c, nm, price, bom) loop
    insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(y) || jsonb_build_object('id', gen_random_uuid(), 'code', 'ZZPRE-' || q.c || '-' || left(iv::text, 8), 'name', q.nm, 'department', 'قسم تجربة', 'bom', q.bom, 'price', q.price, 'requires_device', q.c = 'L', 'nursing', false, 'supplies_included', false, 'pricing_service_id', null, 'active', true))).*
      from (select * from clinic_reception.services z where z.workspace_id = ws order by z.id limit 1) y returning id into x;
    perform pg_temp.put('s.' || q.c, x);
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status, payload, created_by, token, reviewed_by)
      select y.k, 'طبيب تجربة', 'ZZPRE-' || q.c || '-' || left(iv::text, 8), d - 60, d + 60, y.r, 'performed', 'service', 'none', 'proportional_revenue', 'ZZ-PRE-' || q.c || y.r, 'active', '{}', pg_temp.g('boss'), gen_random_uuid(), pg_temp.g('boss') from (values (dk, 50), (dk2, 30)) y(k, r);
  end loop;
  insert into clinic_reception.laser_pulse_services(service_code) select code from clinic_reception.services where id = pg_temp.g('s.L');
  insert into clinic_reception.devices(workspace_id, code, name, meter_kind) values (ws, 'ZZ-PRE-' || left(iv::text, 8), 'جهاز تجربة', 'shots') returning id into x; perform pg_temp.put('dev', x);
  insert into clinic_reception.package_templates(workspace_id, code, name, version, price, visits, validity_days, terms) values (ws, 'ZZ-PRE-' || left(iv::text, 8), 'باكيدج تجربة', 1, 900, 3, 90, 'تجربة') returning id into x; perform pg_temp.put('tpl', x);
  insert into clinic_reception.entities(workspace_id, name, kind) values (ws, 'شركة تجربة استقبال', 'insurer') returning id into x; perform pg_temp.put('entity', x);
  insert into clinic_reception.entity_contracts(workspace_id, entity_id, service_code, price, coverage, valid_from, valid_to, reference, terms, status, created_by, reviewed_by)
    select ws, x, y.code, 400, 80, d - 30, d + 30, 'عقد تجربة', 'شروط تجربة', 'active', pg_temp.g('boss'), pg_temp.g('desk2') from clinic_reception.services y where y.id = pg_temp.g('s.A') returning id into x; perform pg_temp.put('contract', x);
  execute 'set local session_replication_role = origin';
  perform pg_temp.say(0, 'invented people, doctor, services, stock and two drawers', true);
exception when others then
  execute 'set local session_replication_role = origin';
  raise exception 'fixture stopped at %: %', at, sqlerrm;
end;
end $$;

-- «التسجيل عند إنهاء الزيارة» is tried both ways inside this transaction; the switch is put back as it was before the last rows
create temp table t_sw on commit drop as select pg_get_functiondef('clinic_reception.post_at_finish_on()'::regprocedure) d;
create function pg_temp.sw(p_on boolean) returns void language plpgsql as $f$ begin execute format('create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $b$ select %L::boolean $b$', p_on); end $f$;
create function pg_temp.sw_back() returns void language plpgsql as $f$ begin execute (select d from t_sw); end $f$;
-- «تنفيذ» then «إنهاء الزيارة», as the desk does it; the first refusal is the answer
create function pg_temp.exfin(p text, p_n int default 1, p_more jsonb default '{}') returns text language plpgsql as $f$ declare r jsonb; i int; begin
  for i in 1..p_n loop r := pg_temp.exec('desk1', p, i, p_more); if r ? 'error' then return r->>'error'; end if; end loop;
  r := pg_temp.fin('desk1', p, '{"missing_ack": true}'); return coalesce(r->>'error', 'ok'); end $f$;
do $s$ declare u uuid := gen_random_uuid(); g uuid; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'pre-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'pre-' || left(u::text, 8) || '@invalid.test', 'محاسب تجربة استقبال', 'accountant', true) returning id into g; perform pg_temp.put('acc', g);
  insert into public.admin_branches(admin_id, branch_id) values (g, public.default_branch_id()) on conflict do nothing;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (pg_temp.g('ws'), g, array['view', 'collect', 'finance_review']) on conflict do nothing;
end $s$;
create function pg_temp.take(p text, a numeric, r text default 'r') returns text language plpgsql as $f$ declare z jsonb; begin   -- one more receipt of the visit
  z := pg_temp.cmd('desk1', 'collect', jsonb_build_object('patient_id', pg_temp.g(p || '.p'), 'visit_id', pg_temp.g(p || '.v'), 'method', 'cash', 'amount', a::text, 'reference', 'ZZ-PRE-' || p || r, 'shift_id', pg_temp.g('sh1')));
  if z ? 'error' then return z->>'error'; end if; perform pg_temp.put(p || '.' || r, (z->>'id')::uuid); return 'ok'; end $f$;
create function pg_temp.ask_(p text, a numeric, r text default 'r', p_who text default 'acc') returns text language sql as $f$ select coalesce('ask: ' || (z->>'error'), 'ok') from pg_temp.cmd(p_who, 'request', jsonb_build_object('kind', 'receipt_amount_fix', 'subject_id', pg_temp.g(p || '.' || r), 'amount', '0', 'amount_to', a::text, 'reason', 'المريض دفع المبلغ ده', 'evidence', 'RC', 'remaining', 'due')) z $f$;
create function pg_temp.say_ok(p text, p_ok boolean default true, r text default 'r', p_who text default 'boss') returns text language sql as $f$ select coalesce(z->>'error', 'ok') from pg_temp.cmd(p_who, 'request_review', jsonb_build_object('id', (select q.id from clinic_reception.requests q where q.subject_id = pg_temp.g(p || '.' || r) and q.status = 'pending'), 'approve', p_ok, 'note', 'تمام كده')) z $f$;
create function pg_temp.fix(p text, a numeric, r text default 'r') returns text language plpgsql as $f$ declare z text := pg_temp.ask_(p, a, r); begin if z <> 'ok' then return z; end if; return pg_temp.say_ok(p, true, r); end $f$;
-- paid after «إنهاء»: the receipt is written on the invoice itself; paid before: pg_temp.take
create function pg_temp.payinv(p text, a numeric, r text default 'r', m text default 'cash') returns text language plpgsql as $f$ declare z jsonb; begin
  z := pg_temp.cmd('desk1', 'collect', jsonb_build_object('patient_id', pg_temp.g(p || '.p'), 'invoice_id', (select i.id from clinic_reception.invoices i where i.visit_id = pg_temp.g(p || '.v') order by i.created_at, i.id limit 1), 'method', m, 'amount', a::text, 'reference', 'ZZ-PRE-' || p || r, 'shift_id', pg_temp.g('sh1')));
  if z ? 'error' then return z->>'error'; end if; perform pg_temp.put(p || '.' || r, (z->>'id')::uuid); return 'ok'; end $f$;
-- money and people that must read the same whatever this file does
create function pg_temp.fixed() returns text language sql as $f$ select concat_ws(' ; ', pg_temp.drawer('fs1'), pg_temp.drawer('fs2'), clinic_finance.hand_in_expected(pg_temp.g('fs2')), clinic_finance.shift_available(pg_temp.g('fs1')), clinic_finance.cash_limit(pg_temp.g('fs1')), md5(clinic_finance.drawer_now(pg_temp.g('fs1'))::text || clinic_finance.drawer_now(pg_temp.g('fs2'))::text),
  (select string_agg(md5(z::text) || case when z ? 'error' then ' ' || (z->>'error') else '' end, ' ') from (select pg_temp.rpc('boss', 'select jsonb_agg(to_jsonb(x)) from public.clinic_finance_doctor_dues($1->>''k'', current_date - 30, current_date + 1) x', jsonb_build_object('k', (select doctor_key from clinic_reception.providers where id = pg_temp.g('doc')))) z
    union all select pg_temp.rpc('boss', 'select jsonb_agg(to_jsonb(x)) from public.clinic_finance_doctor_statement($1->>''k'', current_date - 30, current_date + 1) x', jsonb_build_object('k', (select doctor_key from clinic_reception.providers where id = pg_temp.g('doc'))))) q),
  (select md5(z::text) || coalesce(' ' || (z->>'error'), '') from pg_temp.rpc('desk1', 'select public.clinic_reception_doctor_payout(''detail'', $1)', jsonb_build_object('workspace_id', pg_temp.g('ws'), 'provider_id', pg_temp.g('doc'))) z)) $f$;
create function pg_temp.inv(p text) returns uuid language sql as $f$ select i.id from clinic_reception.invoices i where i.visit_id = pg_temp.g(p || '.v') order by i.created_at, i.id limit 1 $f$;
create function pg_temp.net(d date default current_date) returns numeric[] language plpgsql as $f$ declare r record; begin select * into r from clinic_finance.dept_net_month(d) x where x.dept = 'reception'; return array[r.revenue, r.performer_fees, r.supplies, r.cuts]; end $f$;
-- the month without the invented receipts: they are moved out of it, read, and put back
create function pg_temp.net_rest() returns numeric[] language plpgsql as $f$ declare v numeric[]; begin
  begin execute 'set local session_replication_role = replica'; update clinic_reception.payments set created_at = '2020-03-15 12:00+02' where created_by = pg_temp.g('desk1'); v := pg_temp.net(); raise exception 'undo' using errcode = 'ZZ001'; exception when sqlstate 'ZZ001' then null; end; return v; end $f$;
-- what the real receipts of this month that were taken before posting should add, worked out from the tables and not from the list of the file: income, fees, supplies, cuts
create function pg_temp.real_first() returns numeric[] language sql as $f$ select array[0, coalesce(sum(q.part * c.fees), 0), coalesce(sum(q.part * (c.supplies + clinic_reception.supply_sale_cost(q.id))), 0), coalesce(sum(q.part * c.cuts), 0)]
  from (select i.id, i.order_id, least(u.amount / nullif(i.amount, 0), 1) part from clinic_reception.payments y join clinic_reception.workspaces w on w.id = y.workspace_id and w.mode = 'live' join clinic_reception.credit_uses u on u.payment_id = y.id
          join clinic_reception.allocations a on a.id = u.allocation_id join clinic_reception.invoices i on i.id = a.invoice_id
         where y.created_by <> pg_temp.g('desk1') and public.staff_target_dept(y.created_by) = 'reception' and y.created_at >= public.staff_bd_lo(date_trunc('month', current_date)::date) and y.created_at < public.staff_bd_lo(clinic_reception.business_day(now()) + 1)) q
  cross join lateral clinic_finance.order_direct_costs(q.order_id) c $f$;
create function pg_temp.minus(a numeric[], b numeric[]) returns text language sql as $f$ select string_agg(trim_scale(x - y)::text, ' ' order by o) from unnest(a, b) with ordinality z(x, y, o) $f$;
-- the refund quote: where the money came in, and whether it is the same shift
create function pg_temp.quote(p text) returns text language sql as $f$ select concat_ws(' ', q->>'timing', q#>>'{origin,method}', case when q#>>'{origin,shift_id}' = pg_temp.g('sh1')::text then 'her drawer' else 'no drawer' end, q->>'refundable') from clinic_reception.refund_settlement_quote(pg_temp.g('ws'), jsonb_build_object('invoice_id', pg_temp.inv(p), 'channel', 'shift', 'shift_id', pg_temp.g('sh1'), 'paid_by', pg_temp.g('desk1'))) q $f$;
-- a case at an hour when no shift was open: the shift can only come from its receipt
create function pg_temp.wday(p text) returns text language plpgsql as $f$ declare z text; i uuid := pg_temp.inv(p); begin
  begin execute 'set local session_replication_role = replica'; update clinic_reception.invoices set created_at = '2020-01-15 12:00+02' where id = i; update clinic_reception.visits set opened_at = '2020-01-15 11:00+02' where id = pg_temp.g(p || '.v');
    z := (clinic_finance.workday_case(i) - 'invoice_id')::text || (clinic_finance.workday_case_before_opener(i))::text; raise exception 'undo' using errcode = 'ZZ001'; exception when sqlstate 'ZZ001' then null; end;
  return case when z like '%' || pg_temp.g('fs1') || '%' or z like '%' || pg_temp.g('sh1') || '%' then 'with its shift ' else 'no shift ' end || md5(z); end $f$;
-- a report of a mistake on the visit: how many receipts it lists, and whether the way of payment of one can be corrected from it. Tried and taken back
create function pg_temp.report(p text) returns text language plpgsql as $f$ declare z jsonb; o text; begin
  begin z := pg_temp.rpc('desk1', 'select public.clinic_finance_corrections(''report'', $1, $2)', jsonb_build_object('workspace_id', pg_temp.g('ws'), 'appointment_id', pg_temp.g(p || '.a'), 'kind', 'price', 'description', 'تجربة بلاغ على الإيصال')); o := coalesce('report: ' || (z->>'error'), '');
    perform pg_temp.put('rep', (z->>'id')::uuid); z := pg_temp.rpc('boss', 'select public.clinic_finance_corrections(''context'', $1, $2)', jsonb_build_object('workspace_id', pg_temp.g('ws'), 'id', pg_temp.g('rep'))); o := o || coalesce(z->>'error', jsonb_array_length(z->'receipts') || ' receipts');
    z := pg_temp.rpc('boss', 'select public.clinic_finance_corrections(''prepare'', $1, $2)', jsonb_build_object('workspace_id', pg_temp.g('ws'), 'id', pg_temp.g('rep'), 'correction', 'method_fix', 'subject_id', pg_temp.g(p || '.r'), 'method', 'instapay', 'reference', 'ZZPRE' || left(pg_temp.g('rep')::text, 6), 'reason', 'تجربة تصحيح طريقة الدفع')); o := o || ', ' || coalesce(z->>'error', z->>'status');
    raise exception 'undo' using errcode = 'ZZ001'; exception when sqlstate 'ZZ001' then null; end; return o; end $f$;
-- «على حساب الموظف»: offered, asked at the desk, approved by another person; the cash that left the drawer's book and the two accounts
create function pg_temp.staff(p text) returns void language plpgsql as $f$ declare x uuid; begin
  insert into clinic_people.people(full_name, phone, created_by) select 'موظف تجربة استقبال', y.phone, pg_temp.g('boss') from clinic_reception.patients y where y.id = pg_temp.g(p || '.p') returning id into x; perform pg_temp.put(p || '.e', x); end $f$;
create function pg_temp.offered(p text) returns text language sql as $f$ select case when z ? 'error' then z->>'error' else coalesce((select 'offered ' || (i->>'amount') from jsonb_array_elements(z->'items') i where i->>'payment_id' = pg_temp.g(p || '.r')::text), 'not offered') end from pg_temp.rpc('desk1', 'select public.clinic_finance_employee_debt(''convertible'', $1)', jsonb_build_object('workspace_id', pg_temp.g('ws'))) z $f$;
create function pg_temp.owe(p text, p_go boolean) returns text language plpgsql as $f$ declare z jsonb; o text; c numeric := pg_temp.drawer('fs1'); d uuid; begin
  z := pg_temp.rpc('desk1', 'select public.clinic_finance_employee_debt(''request'', $1)', jsonb_build_object('kind', 'convert', 'payment_id', pg_temp.g(p || '.r'), 'person_id', pg_temp.g(p || '.e'), 'reason', 'تجربة على حساب الموظف', 'months', 1, 'token', gen_random_uuid())); if z ? 'error' then return z->>'error'; end if;
  if not p_go then return 'asked'; end if; d := (z->>'id')::uuid; o := 'asked ' || trim_scale((z->>'amount')::numeric);
  z := pg_temp.rpc('boss', 'select public.clinic_finance_employee_debt(''review'', $1)', jsonb_build_object('id', d, 'ok', true)); if z ? 'error' then return o || ' ' || (z->>'error'); end if;
  return concat_ws(', ', o, 'cash ' || trim_scale(pg_temp.drawer('fs1') - c), (select string_agg(l.account || ' ' || trim_scale(l.debit - l.credit), ' ' order by l.account) from clinic_finance.employee_debts y join clinic_reception.journal_lines l on l.entry_id = y.journal_id where y.id = d), 'due ' || trim_scale(clinic_reception.due(pg_temp.inv(p)))); end $f$;
create temp table was(p text primary key, x text, n numeric[]) on commit drop;
do $b$ declare s text; i int := 0; z text; a text; f text; n0 numeric[]; n1 numeric[]; n2 numeric[]; m jsonb := jsonb_build_object('location_id', pg_temp.g('st'), 'materials', jsonb_build_array(jsonb_build_object('item_id', pg_temp.g('it'), 'quantity', 1))); begin
foreach s in array array['off', 'on'] loop perform pg_temp.sw(s = 'on');
  n0 := pg_temp.net();
  perform pg_temp.visit(s || 'a', array['C']); z := pg_temp.exfin(s || 'a', 1, m) || ' ' || pg_temp.payinv(s || 'a', 230); n1 := pg_temp.net();
  perform pg_temp.visit(s || 'f', array['C']); z := z || ' ' || pg_temp.take(s || 'f', 230) || ' ' || pg_temp.exfin(s || 'f', 1, m); n2 := pg_temp.net();
  insert into was values (s || 'a', pg_temp.minus(n1, n0)), (s || 'f', pg_temp.minus(n2, n1));
  perform pg_temp.say(1 + i, 'the fault, ' || s || ': the department''s income counts both receipts, the doctor''s fee and the supply only of the one paid after', z = 'ok ok ok ok' and pg_temp.minus(n1, n0) like '230 100 20 0' and pg_temp.minus(n2, n1) = '230 0 0 0', z || ' after ' || pg_temp.minus(n1, n0) || ' / first ' || pg_temp.minus(n2, n1));
  perform pg_temp.staff(s || 'a'); perform pg_temp.staff(s || 'f');
  a := concat_ws(' | ', pg_temp.quote(s || 'a'), pg_temp.wday(s || 'a'), pg_temp.report(s || 'a'), pg_temp.offered(s || 'a')); f := concat_ws(' | ', pg_temp.quote(s || 'f'), pg_temp.wday(s || 'f'), pg_temp.report(s || 'f'), pg_temp.offered(s || 'f'), pg_temp.owe(s || 'f', false));
  insert into was values (s || 'a.r', a), (s || 'f.r', f);
  perform pg_temp.say(3 + i, 'paid after, ' || s || ': the refund quote, the work day, the report of a mistake and «على حساب الموظف» all know the receipt', a like 'same_shift cash her drawer 230% | with its shift % | 1 receipts, sent | offered 230%', a);
  perform pg_temp.say(5 + i, 'the fault, ' || s || ': paid first, none of them does', f like 'other_shift no drawer 230% | no shift % | 0 receipts, الإيصال ده مش من الزيارة% | not offered | الإيصال ده موزع%', f);
  i := i + 1;
end loop;
-- an earlier month: the same receipt moved to January 2020
perform pg_temp.visit('past', array['A']); z := pg_temp.take('past', 400) || ' ' || pg_temp.exfin('past'); execute 'set local session_replication_role = replica'; update clinic_reception.payments set created_at = '2020-01-15 12:00+02' where id = pg_temp.g('past.r'); execute 'set local session_replication_role = origin';
insert into was values ('past', z, pg_temp.net('2020-01-10')), ('now', null, pg_temp.net()), ('rest', null, pg_temp.net_rest());
insert into was values ('fixed', pg_temp.fixed());
end $b$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_reception.receipt_pays') is null then raise exception 'طبّق 20270104600000 أولًا — لم يُطبَّق أي شيء'; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.dept_net_month(date,uuid)', 'fb76ec018edaf4e5134a52921600e0ac', '1485c537b0684637656d813133ea2c69'),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', '8cfd6d64c24331cabcbde7082b15f09a', 'a71c412cbcdf9941d9038177628eb535'),
    ('clinic_reception.refund_settlement_quote(uuid,jsonb)', '1fde198d9d27278048de634a0b4e93a5', 'cf62adab8c0417423d5e1d7f2b93892b'),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', '614549a4c751c903f354fabea1b99160', '22738de648a01ef589c3275a53867711'),
    ('clinic_finance.workday_case(uuid)', '44fe65e4c78ebfea7cdc35896030a12e', 'f6168ed95cf84371cd3e50ebb2126bed'),
    ('clinic_finance.workday_case_before_opener(uuid)', 'edf515d92edd1299eac488957e557f4b', 'c334cfe03c42a85735f5bbb3d1afc500')) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = x.now_ then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> x.was then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.dept_net_month(date,uuid)', $q$    left join clinic_reception.allocations al on al.payment_id = p.id
$q$,
     $q$    left join clinic_reception.receipt_pays al on al.payment_id = p.id and (al.via = 'direct' or m0 >= date '2027-01-01')   -- also paid before it was posted; earlier months as they were (20270104600500)
$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$sum(a2.amount) amount, count(*) c from clinic_reception.allocations a2$q$,
     $q$sum(a2.amount) amount, count(*) c from clinic_reception.receipt_pays a2$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$(select count(*) from clinic_reception.allocations a3 where$q$,
     $q$(select count(*) from clinic_reception.receipt_pays a3 where$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$(select count(*) from clinic_reception.allocations where payment_id = pay.id) <> 1$q$,
     $q$(select count(*) from clinic_reception.receipt_pays where payment_id = pay.id) <> 1$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$select al.amount into amt from clinic_reception.allocations al where$q$,
     $q$select al.amount into amt from clinic_reception.receipt_pays al where$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$where id = (select invoice_id from clinic_reception.allocations where payment_id = pay.id);$q$,
     $q$where id = (select invoice_id from clinic_reception.receipt_pays where payment_id = pay.id);$q$),
    ('clinic_reception.refund_settlement_quote(uuid,jsonb)', $q$select py.* into v_pay from clinic_reception.allocations al$q$,
     $q$select py.* into v_pay from clinic_reception.receipt_pays al$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$and exists (select 1 from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id$q$,
     $q$and exists (select 1 from clinic_reception.receipt_pays al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.allocations al$q$,
     $q$if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.receipt_pays al$q$),
    ('clinic_finance.workday_case(uuid)', $q$select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id$q$,
     $q$select p.shift_id into rs from clinic_reception.receipt_pays l join clinic_reception.payments p on p.id = l.payment_id$q$),
    ('clinic_finance.workday_case_before_opener(uuid)', $q$select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id$q$,
     $q$select p.shift_id into rs from clinic_reception.receipt_pays l join clinic_reception.payments p on p.id = l.payment_id$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $b$ declare s text; i int := 0; z text; a text; f text; n0 numeric[]; n1 numeric[]; begin
perform pg_temp.say(100, 'the drawers, what can be paid from them, the doctor''s dues, statement and payout at the desk read exactly as before the file', pg_temp.fixed() = (select w.x from was w where w.p = 'fixed'), pg_temp.fixed());
n1 := pg_temp.net_rest(); n0 := (select n from was where p = 'rest'); f := pg_temp.minus((select n from was where p = 'now'), n0); z := pg_temp.minus(pg_temp.net(), n1);
perform pg_temp.say(101, 'the invented receipts alone, this month with them less this month without them: before the file the costs of two of the four, now of all four, once', f = '920 200 40 0' and z = '920 400 80 0', f || ' / ' || z);
select string_agg(trim_scale(round(x, 2))::text, ' ' order by o), coalesce(bool_and(abs(x - (n1[o] - n0[o])) < 0.03), false)::text into a, f from unnest(pg_temp.real_first()) with ordinality r(x, o);
perform pg_temp.say(98, 'the rest of the month: same income, and the costs grow by exactly those of the real receipts taken before posting', f = 'true', 'moved ' || pg_temp.minus(n1, n0) || ' / expected ' || a);
perform pg_temp.say(102, 'an earlier month reads exactly as before, although its receipt has the same fault', (select w.x = 'ok ok' and w.n = pg_temp.net('2020-01-10') and w.n[1] >= 400 from was w where w.p = 'past'), (select w.n::text from was w where w.p = 'past'));
foreach s in array array['off', 'on'] loop perform pg_temp.sw(s = 'on');
  a := concat_ws(' | ', pg_temp.quote(s || 'a'), pg_temp.wday(s || 'a'), pg_temp.report(s || 'a'), pg_temp.offered(s || 'a')); f := concat_ws(' | ', pg_temp.quote(s || 'f'), pg_temp.wday(s || 'f'), pg_temp.report(s || 'f'), pg_temp.offered(s || 'f'));
  perform pg_temp.say(103 + i, 'paid after, ' || s || ': every answer word for word as before', a = (select x from was where p = s || 'a.r'), a);
  perform pg_temp.say(105 + i, 'paid first, ' || s || ': now the same answers', f like 'same_shift cash her drawer 230% | with its shift % | 1 receipts, sent | offered 230%', f);
  a := pg_temp.owe(s || 'a', true); f := pg_temp.owe(s || 'f', true);
  perform pg_temp.say(107 + i, '«على حساب الموظف», ' || s || ', asked and approved: the same entry and the same cash out of the drawer''s book, paid first or after', a = f and a like 'asked 230, cash -230, %1142 230%, due 0', a || ' / ' || f);
  perform pg_temp.say(109 + i, 'and it is offered as open, not asked twice', pg_temp.owe(s || 'f', false) = 'عليه طلب بالفعل', pg_temp.owe(s || 'f', false));
  i := i + 1;
end loop;
perform pg_temp.visit('m1', array['A']); perform pg_temp.visit('m2', array['A'], '{"same": "m1.p"}'); perform pg_temp.staff('m1');
z := coalesce((select pg_temp.cmd('desk1', 'collect', jsonb_build_object('patient_id', pg_temp.g('m1.p'), 'method', 'cash', 'amount', '800', 'reference', 'ZZ-PRE-m', 'shift_id', pg_temp.g('sh1')))->>'error'), 'ok'); perform pg_temp.put('m1.r', (select y.id from clinic_reception.payments y where y.patient_id = pg_temp.g('m1.p')));
z := z || ' ' || pg_temp.exfin('m1') || ' ' || pg_temp.exfin('m2'); z := z || ' ' || pg_temp.offered('m1') || ' ' || pg_temp.owe('m1', false);
perform pg_temp.say(111, 'a receipt that paid two visits is not offered and is refused, as today', z like 'ok ok ok not offered الإيصال ده موزع على أكتر من فاتورة%', z);
perform pg_temp.say(112, 'the drawers and the reception journal add up: the cash in her book is what the receipts took less what was turned over to the staff', pg_temp.drawer('fs1') = (select sum(y.amount) from clinic_reception.payments y where y.shift_id = pg_temp.g('sh1') and y.method = 'cash') - 920 and pg_temp.drawer('fs2') = 0, pg_temp.drawer('fs1')::text);
perform pg_temp.sw_back(); end $b$;
select pg_temp.say(113, 'every entry of these patients is balanced, and no patient has a credit below zero', count(*) = 0 and not exists (select 1 from clinic_reception.patients y where y.created_by = pg_temp.g('desk1') and -clinic_reception.balance(pg_temp.g('ws'), '2150', 'patient_id', y.id::text) < 0), count(*)::text)
  from (select j.id from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.created_at >= now() group by j.id having sum(l.debit) <> sum(l.credit)) z;
select pg_temp.say(90, 'only the expected functions changed', x is null, x) from (select string_agg(coalesce('+ ' || z.f, '- ' || e.f), ' ') x from (select coalesce(x.sig, y.sig) f from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z
  full join unnest(array['clinic_finance.dept_net_month', 'clinic_finance.employee_debt_before_arrival', 'clinic_reception.refund_settlement_quote', 'clinic_reception.corrections_before_case_doctor', 'clinic_finance.workday_case', 'clinic_finance.workday_case_before_opener']) e(f) on e.f = split_part(z.f, '(', 1) where z.f is null or e.f is null) q;
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
select pg_temp.say(92, 'time', (select sum(ms) from tm) < 45000, (select count(*) || ' calls, ' || sum(ms) || ' ms, slowest ' || max(ms) from tm));
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.dept_net_month(date,uuid)', '1485c537b0684637656d813133ea2c69', 'fb76ec018edaf4e5134a52921600e0ac'),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', 'a71c412cbcdf9941d9038177628eb535', '8cfd6d64c24331cabcbde7082b15f09a'),
    ('clinic_reception.refund_settlement_quote(uuid,jsonb)', 'cf62adab8c0417423d5e1d7f2b93892b', '1fde198d9d27278048de634a0b4e93a5'),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', '22738de648a01ef589c3275a53867711', '614549a4c751c903f354fabea1b99160'),
    ('clinic_finance.workday_case(uuid)', 'f6168ed95cf84371cd3e50ebb2126bed', '44fe65e4c78ebfea7cdc35896030a12e'),
    ('clinic_finance.workday_case_before_opener(uuid)', 'c334cfe03c42a85735f5bbb3d1afc500', 'edf515d92edd1299eac488957e557f4b')) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = x.now_ then raise exception 'هذا الملف غير مطبَّق'; end if;
    if d <> x.was then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.workday_case_before_opener(uuid)', $q$select p.shift_id into rs from clinic_reception.receipt_pays l join clinic_reception.payments p on p.id = l.payment_id$q$,
     $q$select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id$q$),
    ('clinic_finance.workday_case(uuid)', $q$select p.shift_id into rs from clinic_reception.receipt_pays l join clinic_reception.payments p on p.id = l.payment_id$q$,
     $q$select p.shift_id into rs from clinic_reception.allocations l join clinic_reception.payments p on p.id = l.payment_id$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.receipt_pays al$q$,
     $q$if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.allocations al$q$),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', $q$and exists (select 1 from clinic_reception.receipt_pays al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id$q$,
     $q$and exists (select 1 from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id$q$),
    ('clinic_reception.refund_settlement_quote(uuid,jsonb)', $q$select py.* into v_pay from clinic_reception.receipt_pays al$q$,
     $q$select py.* into v_pay from clinic_reception.allocations al$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$where id = (select invoice_id from clinic_reception.receipt_pays where payment_id = pay.id);$q$,
     $q$where id = (select invoice_id from clinic_reception.allocations where payment_id = pay.id);$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$select al.amount into amt from clinic_reception.receipt_pays al where$q$,
     $q$select al.amount into amt from clinic_reception.allocations al where$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$(select count(*) from clinic_reception.receipt_pays where payment_id = pay.id) <> 1$q$,
     $q$(select count(*) from clinic_reception.allocations where payment_id = pay.id) <> 1$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$(select count(*) from clinic_reception.receipt_pays a3 where$q$,
     $q$(select count(*) from clinic_reception.allocations a3 where$q$),
    ('clinic_finance.employee_debt_before_arrival(text,jsonb)', $q$sum(a2.amount) amount, count(*) c from clinic_reception.receipt_pays a2$q$,
     $q$sum(a2.amount) amount, count(*) c from clinic_reception.allocations a2$q$),
    ('clinic_finance.dept_net_month(date,uuid)', $q$    left join clinic_reception.receipt_pays al on al.payment_id = p.id and (al.via = 'direct' or m0 >= date '2027-01-01')   -- also paid before it was posted; earlier months as they were (20270104600500)
$q$,
     $q$    left join clinic_reception.allocations al on al.payment_id = p.id
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
