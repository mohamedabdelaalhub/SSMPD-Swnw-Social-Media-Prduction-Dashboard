-- LIVE dry-run of 20270104600000_prepaid_receipt_readers: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 30 rows, all ok.
-- The same visit paid BEFORE its service is posted and paid AFTER it, with posting at «إنهاء» off and on: what the readers say without the file (1-9), then with it (101-...).
-- The body and the way back are the files themselves, word for word. It stops itself after 48 seconds.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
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
-- the platform share the drawer owes for one visit
create function pg_temp.share(p text) returns numeric language sql as $f$ select coalesce(sum(x.share), 0) from clinic_finance.platform_share_rows(pg_temp.g('reg1'), current_date - 30) x join clinic_reception.invoices i on i.id = x.invoice_id where i.visit_id = pg_temp.g(p || '.v') $f$;
create function pg_temp.owed() returns numeric language sql as $f$ select coalesce(sum(x.due), 0) from clinic_finance.platform_share_due(pg_temp.g('reg1')) x $f$;
-- «تعديل بعد الإنهاء», tried and taken back
create function pg_temp.reopen(p text) returns text language plpgsql as $f$ declare z jsonb; begin
  begin z := pg_temp.rpc('desk1', format('select public.clinic_reception_visit_reopen(%L, %L, ''تجربة'', gen_random_uuid())', pg_temp.g('ws'), pg_temp.g(p || '.v'))); raise exception 'undo' using errcode = 'ZZ001';
  exception when sqlstate 'ZZ001' then null; end;
  return case when z->>'status' = 'open' then 'opened' when z->>'error' like 'اتحصّل على الزيارة دي%' then 'refused: paid' else 'other: ' || coalesce(z->>'error', '') end; end $f$;
-- what every reader says about a visit and its receipt
create function pg_temp.reads(p text, r text default 'r') returns text language sql as $f$ select concat_ws(' | ', 'share ' || trim_scale(pg_temp.share(p)),
  'method ' || coalesce((select string_agg(coalesce(c.pay_method, '-'), '+') from public.report_case_lines(clinic_reception.cairo_day(now() - interval '1 day'), clinic_reception.cairo_day(now()), null) c where c.visit_id = pg_temp.g(p || '.v')), 'no line'),
  'section ' || coalesce(m->>'department_names', '-'), 'branch ' || coalesce(m->>'branch', '-'), 'doctor ' || coalesce(m->>'doctor_names', '-'), 'payer ' || coalesce(m->>'payer_names', '-'),
  'drawer line ' || coalesce((select concat_ws(' ', x->>'kind', split_part(x->>'detail', ' · ', 1), x->>'department_names', x->'insurance') from jsonb_array_elements(pg_temp.rpc('desk1', format('select public.clinic_finance_shift_movements(%L)', pg_temp.g('fs1')))->'movements') x where x->>'source_id' = pg_temp.g(p || '.' || r)::text), '-'),
  'reopen ' || pg_temp.reopen(p)) from clinic_finance.movement_people(pg_temp.g(p || '.' || r)) m $f$;
-- money and people that must read the same whatever this file does
create function pg_temp.fixed() returns text language sql as $f$ select concat_ws(' ; ', pg_temp.drawer('fs1'), pg_temp.drawer('fs2'), clinic_finance.hand_in_expected(pg_temp.g('fs2')), clinic_finance.shift_available(pg_temp.g('fs1')), clinic_finance.cash_limit(pg_temp.g('fs1')), md5(clinic_finance.drawer_now(pg_temp.g('fs1'))::text || clinic_finance.drawer_now(pg_temp.g('fs2'))::text),
  (select string_agg(md5(z::text) || case when z ? 'error' then ' ' || (z->>'error') else '' end, ' ') from (select pg_temp.rpc('boss', 'select jsonb_agg(to_jsonb(x)) from public.clinic_finance_doctor_dues($1->>''k'', current_date - 30, current_date + 1) x', jsonb_build_object('k', (select doctor_key from clinic_reception.providers where id = pg_temp.g('doc')))) z
    union all select pg_temp.rpc('boss', 'select jsonb_agg(to_jsonb(x)) from public.clinic_finance_doctor_statement($1->>''k'', current_date - 30, current_date + 1) x', jsonb_build_object('k', (select doctor_key from clinic_reception.providers where id = pg_temp.g('doc'))))) q),
  (select md5(z::text) || coalesce(' ' || (z->>'error'), '') from pg_temp.rpc('desk1', 'select public.clinic_reception_doctor_payout(''detail'', $1)', jsonb_build_object('workspace_id', pg_temp.g('ws'), 'provider_id', pg_temp.g('doc'))) z)) $f$;
-- a partial price cut, or the whole service cancelled, asked by the accounts and approved
create function pg_temp.cut(p text, k text, a numeric) returns text language plpgsql as $f$ declare z jsonb; i uuid; begin
  select x.id into i from clinic_reception.invoices x where x.visit_id = pg_temp.g(p || '.v') order by x.created_at, x.id limit 1;
  z := pg_temp.cmd('acc', 'request', jsonb_build_object('kind', k, 'subject_id', i, 'amount', a::text, 'reason', 'تجربة تعديل بعد التنفيذ', 'evidence', 'RC1', 'remaining', 'credit')); if z ? 'error' then return 'ask: ' || (z->>'error'); end if;
  z := pg_temp.cmd('boss', 'request_review', jsonb_build_object('id', (select q.id from clinic_reception.requests q where q.kind = k and q.status = 'pending' and q.subject_id = i), 'approve', true, 'note', 'تمام كده')); return coalesce(z->>'error', 'ok'); end $f$;
-- «إلغاء واسترداد» in cash from the desk, then the approval when one is asked for: what happened, and the cash that left the drawer
create function pg_temp.back(p text) returns text language plpgsql as $f$ declare z jsonb; c numeric := pg_temp.drawer('fs1'); q uuid; o text; begin
  z := pg_temp.rpc('desk1', format('select public.clinic_reception_cancel_refund(%L, ''submit'', $1, $2)', pg_temp.g('ws')), jsonb_build_object('visit_id', pg_temp.g(p || '.v'), 'order_ids', jsonb_build_array(pg_temp.g(p || '.o1')), 'settle', 'cash', 'reason_code', 'changed_mind', 'reason_text', 'المريض غيّر رأيه')); if z ? 'error' then return 'refused: ' || (z->>'error'); end if;
  o := z->>'status'; select y.id into q from clinic_reception.requests y join clinic_reception.invoices i on i.id = y.subject_id where i.visit_id = pg_temp.g(p || '.v') and y.status = 'pending' order by y.created_at desc limit 1;
  if q is not null then z := pg_temp.cmd('boss', 'request_review', jsonb_build_object('id', q, 'approve', true, 'note', 'تمام كده')); o := o || ', approved ' || coalesce('refused: ' || (z->>'error'), 'ok'); end if;
  return o || ', order ' || (select y.status from clinic_reception.orders y where y.id = pg_temp.g(p || '.o1')) || ', cash ' || trim_scale(pg_temp.drawer('fs1') - c); end $f$;
create temp table was(p text primary key, x text) on commit drop;
-- the real custody of the platforms is used when there is one; otherwise one is set up here by its own screen
do $s$ declare z jsonb; begin if clinic_finance.platform_custody_register() is null then
  z := pg_temp.rpc('boss', 'select public.clinic_finance_platform_custody(''settings'', $1, $2)', jsonb_build_object('holder_id', pg_temp.g('boss'), 'start_date', current_date - 5)); if z ? 'error' then raise exception 'custody: %', z->>'error'; end if; end if; end $s$;
do $b$ declare s text; z text; w text; f text; begin
foreach s in array array['off', 'on'] loop
  perform pg_temp.sw(s = 'on');
  perform pg_temp.visit(s || 'after', array['A'], '{"source": "vezeeta"}'); z := pg_temp.exfin(s || 'after') || ' ' || pg_temp.payinv(s || 'after', 400);
  perform pg_temp.visit(s || 'first', array['A'], '{"source": "vezeeta"}'); z := z || ' ' || pg_temp.take(s || 'first', 400) || ' ' || pg_temp.exfin(s || 'first');
  w := pg_temp.reads(s || 'after'); f := pg_temp.reads(s || 'first'); insert into was values (s || 'after', w), (s || 'first', f);
  perform pg_temp.say(case s when 'off' then 1 else 2 end, 'posting at «إنهاء» ' || s || ', paid after: every reader knows the receipt', z = 'ok ok ok ok' and pg_temp.share(s || 'after') > 0 and w like '% | method cash | section قسم تجربة |%| reopen refused: paid', z || ' / ' || w);
  perform pg_temp.say(case s when 'off' then 3 else 4 end, 'the fault, ' || s || ': the same visit paid first has no share, no way of payment, no section, and can be opened again', f like 'share 0 | method - | section - | branch - |%رصيد مقدم للمريض%| reopen opened', f);
end loop;
-- an ordinary visit and a covered one, paid after: must not change at all
perform pg_temp.visit('plain', array['A', 'B']); z := pg_temp.exfin('plain', 2) || ' ' || pg_temp.payinv('plain', 150); perform pg_temp.visit('cov', array['A'], '{"cover": true}'); z := z || ' ' || pg_temp.exfin('cov') || ' ' || pg_temp.payinv('cov', 80);
perform pg_temp.visit('open', array['A'], '{"source": "vezeeta"}'); z := z || ' ' || pg_temp.take('open', 400);
insert into was select p, pg_temp.reads(p) from unnest(array['plain', 'cov', 'open']) p; insert into was values ('fixed', pg_temp.fixed());
perform pg_temp.say(5, 'an ordinary visit, a covered one and one that is paid and not finished', z = 'ok ok ok ok ok', z || ' / ' || (select string_agg(x, ' / ') from was where p in ('cov', 'open')));
end $b$;
-- >>> body >>>
set local lock_timeout = '5s';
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
-- <<< body <<<
do $b$ declare s text; z text; w text; f text; u numeric; x numeric; h uuid; n int; i int := 0; e0 numeric; e1 numeric; c0 numeric; p text; begin
u := pg_temp.share('onafter');
perform pg_temp.say(101, 'the drawers, what can be paid from them, the doctor''s dues, statement and payout at the desk read exactly as before the file', pg_temp.fixed() = (select w.x from was w where w.p = 'fixed'), pg_temp.fixed());
select string_agg(w.p, ' ') into z from was w where w.p in ('offafter', 'onafter', 'plain', 'cov', 'open') and w.x is distinct from pg_temp.reads(w.p);
perform pg_temp.say(102, 'paid after, off and on, ordinary, covered, and paid but not finished: every reader word for word as before', z is null, z);
foreach s in array array['off', 'on'] loop i := i + 1;
  f := pg_temp.reads(s || 'first'); w := pg_temp.reads(s || 'after');
  perform pg_temp.say(102 + i, 'paid first, ' || s || ': now the same answers as paid after', f = w, f);
end loop;
foreach s in array array['off', 'on'] loop p := s || 'n'; perform pg_temp.sw(s = 'on'); e0 := pg_temp.owed();
  perform pg_temp.visit(p, array['A'], '{"source": "vezeeta"}'); z := pg_temp.take(p, 400); e1 := pg_temp.owed() - e0; c0 := clinic_finance.shift_cash(pg_temp.g('fs1'));
  z := z || ' ' || trim_scale(e1) || ' ' || pg_temp.exfin(p) || ' ' || trim_scale(pg_temp.owed() - e0);
  perform pg_temp.say(case s when 'off' then 105 else 106 end, 'a new one, ' || s || ': nothing is due when the money is taken, the share is due once after the finish, the cash in the drawer does not move', z = 'ok 0 ok ' || trim_scale(u) and clinic_finance.shift_cash(pg_temp.g('fs1')) = c0, z);
end loop;
-- one receipt, two visits
perform pg_temp.visit('m1', array['A'], '{"source": "vezeeta"}'); perform pg_temp.visit('m2', array['A'], '{"source": "vezeeta", "same": "m1.p"}');
z := coalesce(pg_temp.cmd('desk1', 'collect', jsonb_build_object('patient_id', pg_temp.g('m1.p'), 'method', 'cash', 'amount', '800', 'reference', 'ZZ-PRE-m', 'shift_id', pg_temp.g('sh1')))->>'error', 'ok'); z := z || ' ' || pg_temp.exfin('m1') || ' ' || trim_scale(pg_temp.share('m1') / u) || trim_scale(pg_temp.share('m2') / u) || ' ' || pg_temp.exfin('m2') || ' ' || trim_scale(pg_temp.share('m1') / u) || trim_scale(pg_temp.share('m2') / u);
perform pg_temp.say(111, 'one receipt of 800 for two visits: one share after the first finish, two after the second', z = 'ok ok 10 ok 11', z);
perform pg_temp.visit('left', array['A'], '{"source": "vezeeta"}'); z := pg_temp.take('left', 650) || ' ' || pg_temp.exfin('left') || ' ' || trim_scale(pg_temp.share('left') / u); z := z || ' left ' || trim_scale(clinic_reception.payment_left(pg_temp.g('left.r')));
perform pg_temp.say(112, '650 taken for 400: the share of 400 only, 250 stays his credit and owes nothing', z = 'ok ok 1 left 250', z);
perform pg_temp.visit('half', array['A'], '{"source": "vezeeta"}'); z := pg_temp.take('half', 100) || ' ' || pg_temp.exfin('half') || ' ' || trim_scale(pg_temp.share('half') / u) || ' ' || pg_temp.payinv('half', 300, 'r2') || ' ' || trim_scale(pg_temp.share('half') / u);
perform pg_temp.say(113, '100 before and 300 after: a quarter of the share, then all of it, once', z = 'ok ok 0.25 ok 1' or z like 'ok ok 0.25% ok 1', z);
perform pg_temp.visit('two', array['A'], '{"source": "vezeeta"}'); z := pg_temp.take('two', 150) || ' ' || pg_temp.take('two', 250, 'r2') || ' ' || pg_temp.exfin('two') || ' ' || trim_scale(pg_temp.share('two') / u); z := z || ' ' || (select count(*) from clinic_finance.platform_share_rows(pg_temp.g('reg1'), current_date - 30) y join clinic_reception.invoices i on i.id = y.invoice_id where i.visit_id = pg_temp.g('two.v'));
perform pg_temp.say(114, 'two receipts before the finish: one share between them', z = 'ok ok ok 1 2', z);
perform pg_temp.visit('nov', array['A'], '{"source": "phone"}'); z := pg_temp.take('nov', 400) || ' ' || pg_temp.exfin('nov') || ' ' || trim_scale(pg_temp.share('nov')); perform pg_temp.say(115, 'not a platform booking: no share', z = 'ok ok 0', z);
-- price cut and cancel: the same as a visit paid after
perform pg_temp.visit('c1', array['A'], '{"source": "vezeeta"}'); perform pg_temp.visit('c2', array['A'], '{"source": "vezeeta"}');
z := pg_temp.take('c1', 400) || ' ' || pg_temp.exfin('c1') || ' ' || pg_temp.cut('c1', 'credit_note', 100) || ' ' || pg_temp.exfin('c2') || ' ' || pg_temp.payinv('c2', 400) || ' ' || pg_temp.cut('c2', 'credit_note', 100);
perform pg_temp.say(121, '100 of the 400 given back: the share is what it is today for a visit paid after', z = 'ok ok ok ok ok ok' and pg_temp.share('c1') = pg_temp.share('c2') and pg_temp.share('c1') > 0, z || ' ' || pg_temp.share('c1') || ' ' || pg_temp.share('c2'));
perform pg_temp.visit('k1', array['A'], '{"source": "vezeeta"}'); perform pg_temp.visit('k2', array['A'], '{"source": "vezeeta"}');
z := pg_temp.take('k1', 400) || ' ' || pg_temp.exfin('k1') || ' ' || pg_temp.back('k1') || ' / ' || pg_temp.exfin('k2') || ' ' || pg_temp.payinv('k2', 400) || ' ' || pg_temp.back('k2');
perform pg_temp.say(122, '«إلغاء واسترداد» in cash after the finish, asked at the desk and approved: the same result paid first or after, and no share is left', z like 'ok ok % / ok ok %' and split_part(z, ' / ', 1) = split_part(z, ' / ', 2) and z not like '%refused%' and pg_temp.share('k1') = 0 and pg_temp.share('k2') = 0, z || ' ' || pg_temp.share('k1') || ' ' || pg_temp.share('k2'));
perform pg_temp.visit('v1', array['A'], '{"source": "vezeeta"}'); perform pg_temp.visit('v2', array['A'], '{"source": "vezeeta"}');
z := pg_temp.take('v1', 400) || ' ' || pg_temp.exfin('v1') || ' ' || pg_temp.cut('v1', 'service_void', 0) || ' ' || pg_temp.exfin('v2') || ' ' || pg_temp.payinv('v2', 400) || ' ' || pg_temp.cut('v2', 'service_void', 0);
perform pg_temp.say(123, 'the whole service cancelled: no share, both ways', z = 'ok ok ok ok ok ok' and pg_temp.share('v1') = 0 and pg_temp.share('v2') = 0, z || ' ' || pg_temp.share('v1') || ' ' || pg_temp.share('v2'));
-- credit used before the start of the rule stays as it was
perform pg_temp.visit('old', array['A'], '{"source": "vezeeta"}'); z := pg_temp.take('old', 400) || ' ' || pg_temp.exfin('old'); update clinic_reception.credit_uses set created_at = clinic_finance.platform_prepaid_from() - interval '1 minute' where payment_id = pg_temp.g('old.r');
perform pg_temp.say(124, 'credit used before the day the rule starts: not set aside, as today', z = 'ok ok' and pg_temp.share('old') = 0, z);
-- the list agrees with the allocations
perform pg_temp.say(125, 'what the receipts paid adds up: never more than the receipt, never more than the invoice got', not exists (select 1 from clinic_reception.receipt_pays y join clinic_reception.payments q on q.id = y.payment_id where q.created_at >= now() group by q.id, q.amount having sum(y.amount) > q.amount)
  and not exists (select 1 from clinic_reception.receipt_pays y join clinic_reception.invoices q on q.id = y.invoice_id where q.created_at >= now() group by q.id having sum(y.amount) > (select sum(a.amount) from clinic_reception.allocations a where a.invoice_id = q.id)));
-- into the custody, once
e0 := pg_temp.owed(); c0 := clinic_finance.shift_cash(pg_temp.g('fs1')); e1 := clinic_finance.hand_in_expected(pg_temp.g('fs1'));
z := coalesce(pg_temp.rpc('desk1', 'select public.clinic_finance_platform_custody(''hand'', $1, $2)', jsonb_build_object('shift_id', pg_temp.g('fs1')))->>'error', 'ok'); select count(*), coalesce(sum(y.total), 0) into n, x from clinic_finance.platform_handovers y where y.register_id = pg_temp.g('reg1');
perform pg_temp.say(131, 'the cashier hands the shares over: one envelope with all that is due; the cash goes down by it and the amount she is expected to hand in does not move', z = 'ok' and n = 1 and x = e0 and e0 > 0 and pg_temp.owed() = 0 and clinic_finance.shift_cash(pg_temp.g('fs1')) = c0 - e0 and e1 = c0 - e0 and clinic_finance.hand_in_expected(pg_temp.g('fs1')) = e1, concat_ws(' ', z, n, x, e0, c0, e1));
z := coalesce(pg_temp.rpc('desk1', 'select public.clinic_finance_platform_custody(''hand'', $1, $2)', jsonb_build_object('shift_id', pg_temp.g('fs1')))->>'error', 'ok'); select count(*) into n from clinic_finance.platform_handovers y where y.register_id = pg_temp.g('reg1');
perform pg_temp.visit('late', array['A'], '{"source": "vezeeta"}'); z := z || ' / ' || pg_temp.take('late', 400) || ' ' || pg_temp.exfin('late') || ' ' || trim_scale(pg_temp.owed());
perform pg_temp.say(132, 'a second press hands nothing; a visit after it owes its own share only', n = 1 and z like '% / ok ok ' || trim_scale(u), n || ' ' || z);
perform pg_temp.say(133, 'nobody outside can read the list', not has_table_privilege('authenticated', 'clinic_reception.receipt_pays', 'select') and not has_table_privilege('anon', 'clinic_reception.receipt_pays', 'select') and not has_function_privilege('authenticated', 'clinic_finance.platform_prepaid_from()', 'execute') and not has_function_privilege('anon', 'clinic_finance.platform_prepaid_from()', 'execute'));
perform pg_temp.sw_back(); end $b$;
select pg_temp.say(134, 'every entry of these patients is balanced, and no patient has a credit below zero', count(*) = 0 and not exists (select 1 from clinic_reception.patients y where y.created_by = pg_temp.g('desk1') and -clinic_reception.balance(pg_temp.g('ws'), '2150', 'patient_id', y.id::text) < 0), count(*)::text)
  from (select j.id from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.created_at >= now() group by j.id having sum(l.debit) <> sum(l.credit)) z;
select pg_temp.say(90, 'only the expected functions changed', x is null, x) from (select string_agg(coalesce('+ ' || z.f, '- ' || e.f), ' ') x from (select coalesce(x.sig, y.sig) f from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z
  full join unnest(array['clinic_finance.platform_share_rows', 'clinic_finance.platform_prepaid_from', 'clinic_reception_visit_reopen', 'report_case_lines', 'clinic_finance.movement_people', 'ro_inner.clinic_finance_shift_movements']) e(f) on e.f = split_part(z.f, '(', 1) where z.f is null or e.f is null) q;
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
select pg_temp.say(92, 'time', (select sum(ms) from tm) < 45000, (select count(*) || ' calls, ' || sum(ms) || ' ms, slowest ' || max(ms) from tm));
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from pg_proc p where p.oid = to_regprocedure('clinic_finance.dept_net_month(date,uuid)') and p.prosrc like '%receipt_pays%') then raise exception 'ارجع عن 20270104600500 الأول'; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.platform_share_rows(uuid,date)', 'c0eea65f7fd35f926546dc41175a57a3', 'ef39dec2c42995101df75948b29e2568'),
    ('public.clinic_reception_visit_reopen(uuid,uuid,text,uuid)', 'ea3c7a985359fe485a7aa0b2fc61ad01', 'b743f21a337fc01357bc6dd4631bc9c7'),
    ('public.report_case_lines(date,date,uuid)', '9336d45341b99ea835dd0b2ff8c17f47', '1316a1c7c61d41f69411aa5550b476a2'),
    ('clinic_finance.movement_people(uuid)', '91867e6a838f628909f4d03b731ddce6', 'd8fcc8e4a9d885c2ccc18b64a98b66f5'),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', '16b23c503210cb4e6925957c4253cf07', '9b623f46a08866a423ccaa913a0fa0cc')) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = x.now_ then raise exception 'هذا الملف غير مطبَّق'; end if;
    if d <> x.was then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', $q$select e.name payer,c.amount claim,i.amount total from clinic_reception.receipt_pays a$q$,
     $q$select e.name payer,c.amount claim,i.amount total from clinic_reception.allocations a$q$),
    ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', $q$select string_agg(distinct i.description,' + ') descr from clinic_reception.receipt_pays a$q$,
     $q$select string_agg(distinct i.description,' + ') descr from clinic_reception.allocations a$q$),
    ('clinic_finance.movement_people(uuid)', $q$coalesce((select adv.doc from adv), (select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id))$q$,
     $q$coalesce((select string_agg(distinct pr.name, '، ') from o join clinic_reception.providers pr on pr.id = o.provider_id), (select adv.doc from adv))$q$),
    ('clinic_finance.movement_people(uuid)', $q$select a.invoice_id id from pay, clinic_reception.receipt_pays a where a.payment_id = p_source$q$,
     $q$select a.invoice_id id from pay join clinic_reception.allocations a on a.payment_id = pay.id$q$),
    ('public.report_case_lines(date,date,uuid)', $q$from clinic_reception.receipt_pays al join clinic_reception.payments p on p.id = al.payment_id$q$,
     $q$from clinic_reception.allocations al join clinic_reception.payments p on p.id = al.payment_id$q$),
    ('public.clinic_reception_visit_reopen(uuid,uuid,text,uuid)', $q$where i.visit_id = v.id and al.source in ('payment', 'credit'))$q$,
     $q$where i.visit_id = v.id and al.source = 'payment')$q$),
    ('clinic_finance.platform_share_rows(uuid,date)', $q$    join clinic_reception.receipt_pays al on al.payment_id = pp.id and (al.via = 'direct' or al.used_at >= clinic_finance.platform_prepaid_from())   -- also paid before it was posted (20270104600000)
$q$,
     $q$    join clinic_reception.allocations al on al.payment_id = pp.id
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.platform_prepaid_from();
drop view clinic_reception.receipt_pays;
drop index clinic_reception.allocations_payment;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was, the list is gone', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) and to_regclass('clinic_reception.receipt_pays') is null);
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
