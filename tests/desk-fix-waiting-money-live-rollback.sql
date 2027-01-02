-- LIVE dry-run of 20270104304000_waiting_money_in_windows: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 23 rows, all ok.
-- What the two windows say before the execution, and a patient with two open visits and one credit.
-- The body and the way back are the files themselves, word for word.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
-- 20270104303000_external_extra_at_arrival comes first: while it is not on the server yet this file carries it, word for word, and the rollback at the end takes it back too
do $need$ begin if to_regprocedure('clinic_reception.order_external_extra(uuid)') is null then execute $file$set local lock_timeout = '5s';
-- false = as today: the extra of an outside service is asked for after the service is done
create function clinic_reception.external_extra_at_arrival_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_reception.external_extra_at_arrival_on() from public, anon, authenticated;
do $$ begin
  if to_regclass('clinic_reception.appointment_external') is null then raise exception 'المبلغ الإضافي للخدمة الخارجية غير موجود على السيرفر'; end if;
end $$;
-- the extra of the booking that is not on an invoice yet, on the first waiting service of the visit only (0 for every other line)
create function clinic_reception.order_external_extra(p_order uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select x.external_extra
      from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
      join clinic_reception.appointment_external x on x.appointment_id = v.appointment_id and x.applied_invoice_id is null
     where clinic_reception.external_extra_at_arrival_on() and o.id = p_order and o.status = 'ordered'
       and o.id = (select f.id from clinic_reception.orders f where f.visit_id = o.visit_id and f.status = 'ordered' order by f.created_at, f.id limit 1)), 0) $$;
revoke all on function clinic_reception.order_external_extra(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.order_external_extra(uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.order_patient_estimate(uuid)', array['d307c3aeade2f69c8f93a67b8cdf3d7f'], array['4cb8a93c319516ed2cfa57e1559c554d']),
    ('clinic_reception.order_share(uuid)', array['b78b24ff9e33446c701e532bb3236cca'], array['6fbe8bf6118846c84c400ae36448b816']),
    ('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', array['5449196c9a11e5c998fc0f7ce444fae2'], array['e2df9fdf1398f1ffdbe9f572c8026902'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.order_patient_estimate(uuid)', $q$select case when o.status <> 'ordered' or o.entitlement_id is not null then 0$q$,
     $q$select clinic_reception.order_external_extra(o.id) + case when o.status <> 'ordered' or o.entitlement_id is not null then 0$q$),
    ('clinic_reception.order_share(uuid)', $q$'package', o.entitlement_id is not null)$q$,
     $q$'package', o.entitlement_id is not null)
      || case when clinic_reception.order_external_extra(o.id) > 0 then jsonb_build_object('external_extra', clinic_reception.order_external_extra(o.id)) else '{}'::jsonb end$q$),
    ('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', $q$share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);$q$,
     $q$share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);
      -- the extra goes back with the last waiting service: while one that is not picked still waits it is kept for the rest of the visit (20270104303000)
      if clinic_reception.order_external_extra(o.id) > 0
         and exists (select 1 from clinic_reception.orders oth where oth.visit_id = o.visit_id and oth.status = 'ordered' and oth.id <> o.id)
         and (p_orders is null or exists (select 1 from clinic_reception.orders oth where oth.visit_id = o.visit_id and oth.status = 'ordered' and not oth.id = any(p_orders))) then
        share := share - clinic_reception.order_external_extra(o.id); rest := rest + clinic_reception.order_external_extra(o.id); end if;$q$)) t(f, was, now_) loop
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
declare pt uuid := gen_random_uuid(); ap uuid := gen_random_uuid(); vi uuid := gen_random_uuid(); o uuid; s text; i int := 0; t timestamptz := coalesce((p_opt->>'at')::timestamptz, now() - interval '1 hour'); begin
  execute 'set local session_replication_role = replica';
  insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pt, pg_temp.g('ws'), 'ZZ-DSK-' || left(pt::text, 8), 'زمردة تجربة استقبال', '010' || lpad((floor(random() * 100000000))::bigint::text, 8, '0'), pg_temp.g('desk1'));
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
  select pg_temp.cmd(p_who, 'collect', jsonb_build_object('patient_id', pg_temp.g(p || '.p'), 'visit_id', pg_temp.g(p || '.v'), 'method', 'cash', 'amount', p_amount::text, 'reference', 'ZZ-DSK-' || p, 'shift_id', pg_temp.g(p_shift))) $f$;

do $$
declare at text := 'fixture'; ws uuid; br uuid; main uuid; u uuid; g uuid; x uuid; i int; acct text; st uuid; ist uuid; it uuid; iv uuid; lt uuid; d date := (now() at time zone 'Africa/Cairo')::date; dk text := 'zz-dsk-' || left(gen_random_uuid()::text, 8); dk2 text := 'zz-dsl-' || left(gen_random_uuid()::text, 8);
  nm constant text[] := array['استقبال تجربة أول', 'استقبال تجربة ثانٍ', 'ممرضة تجربة استقبال', 'مديرة تجربة استقبال']; rl constant text[] := array['reception', 'reception', 'nursing', 'super_admin']; kk constant text[] := array['desk1', 'desk2', 'nurse', 'boss'];
  r jsonb; r2 jsonb; w jsonb; m0 text; m1 text; t text; a text; b text; n int; mats jsonb; q record; cash1 numeric; day0 date;
begin
begin
  select y.id, coalesce(y.branch_id, public.default_branch_id()) into ws, br from clinic_reception.workspaces y where y.mode = 'live' and y.branch_id is not distinct from coalesce((select z.branch_id from clinic_reception.workspaces z where z.mode = 'live' and z.branch_id = public.default_branch_id() limit 1), y.branch_id) order by y.created_at limit 1;
  perform pg_temp.put('ws', ws);
  select y.id into main from clinic_finance.registers y where y.treasury_kind = 'main' and y.branch_id = br order by y.created_at limit 1;
  for i in 1..4 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dsk-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'dsk-' || left(u::text, 8) || '@invalid.test', nm[i], rl[i], true) returning id into g; perform pg_temp.put(kk[i], g);
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i <= 2 then array['view', 'book', 'execute', 'collect'] when i = 3 then array['view', 'execute'] else array['view', 'manage', 'execute', 'collect', 'review'] end) on conflict do nothing;
  end loop;
  at := 'drawers';
  for i in 1..2 loop
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts y where y.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'DSK dry-run ' || i, 'asset'); insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    g := gen_random_uuid(); perform pg_temp.put('reg' || i, g);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values (g, 'DSK dry-run ' || g, 0, pg_temp.g('boss'), 'collection', acct, pg_temp.g('desk' || i), main, br);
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
  insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (iv, 'ZZ-DSK', d + 300, 200, 20, pg_temp.g('boss')) returning id into lt;
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by, created_at) values (iv, ist, lt, 'opening_balance', 200, 20, 'import', 'تجربة', pg_temp.g('boss'), now() - interval '1 day');
  insert into clinic_reception.items(workspace_id, code, name, unit, markup, sale_price, highest_cost, track_expiry, inventory_item_id, patient_billable) values (ws, 'ZZ-DSK-' || left(iv::text, 8), 'شاش تجربة استقبال', 'قطعة', 50, 30, 20, true, iv, true) returning id into it; perform pg_temp.put('it', it); perform pg_temp.put('iv', iv);
  for q in select * from (values ('A', 'كشف تجربة', 400, '[]'::jsonb), ('B', 'جلسة تجربة', 250, '[]'), ('C', 'غيار تجربة', 200, jsonb_build_array(jsonb_build_object('item_id', it, 'quantity', 1, 'included', true))), ('L', 'ليزر تجربة', 10, '[]'), ('X', 'خدمة عقدها انتهى', 100, '[]')) y(c, nm, price, bom) loop
    insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(y) || jsonb_build_object('id', gen_random_uuid(), 'code', 'ZZDSK-' || q.c || '-' || left(iv::text, 8), 'name', q.nm, 'department', 'قسم تجربة', 'bom', q.bom, 'price', q.price, 'requires_device', q.c = 'L', 'nursing', false, 'supplies_included', false, 'pricing_service_id', null, 'active', true))).*
      from (select * from clinic_reception.services z where z.workspace_id = ws order by z.id limit 1) y returning id into x;
    perform pg_temp.put('s.' || q.c, x);
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status, payload, created_by, token, reviewed_by)
      select y.k, 'طبيب تجربة', 'ZZDSK-' || q.c || '-' || left(iv::text, 8), d - 60, d + 60, y.r, 'performed', 'service', 'none', 'proportional_revenue', 'ZZ-DSK-' || q.c || y.r, 'active', '{}', pg_temp.g('boss'), gen_random_uuid(), pg_temp.g('boss') from (values (dk, 50), (dk2, 30)) y(k, r);
  end loop;
  insert into clinic_reception.laser_pulse_services(service_code) select code from clinic_reception.services where id = pg_temp.g('s.L');
  insert into clinic_reception.devices(workspace_id, code, name, meter_kind) values (ws, 'ZZ-DSK-' || left(iv::text, 8), 'جهاز تجربة', 'shots') returning id into x; perform pg_temp.put('dev', x);
  insert into clinic_reception.package_templates(workspace_id, code, name, version, price, visits, validity_days, terms) values (ws, 'ZZ-DSK-' || left(iv::text, 8), 'باكيدج تجربة', 1, 900, 3, 90, 'تجربة') returning id into x; perform pg_temp.put('tpl', x);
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
create function pg_temp.win(p text) returns text language plpgsql as $f$ declare a jsonb; b jsonb; begin   -- collected, remaining (details) | owed (collection review)
  a := pg_temp.rpc('desk1', format('select public.clinic_reception_booking_details(%L, %L)', pg_temp.g('ws'), pg_temp.g(p || '.a'))); b := pg_temp.rpc('desk1', format('select public.clinic_reception_collect_review(%L, %L)', pg_temp.g('ws'), pg_temp.g(p || '.p')));
  return coalesce(a->>'error', concat_ws(' ', trim_scale((a#>>'{totals,collected}')::numeric), trim_scale((a#>>'{totals,remaining}')::numeric))) || ' | ' || coalesce(b->>'error', trim_scale((b#>>'{totals,owed}')::numeric)::text); end $f$;
-- a second open visit of the same patient, opened later
create function pg_temp.more(p text, p_svc text, p_of text) returns void language plpgsql as $f$ begin
  perform pg_temp.visit(p, array[p_svc], jsonb_build_object('at', now() - interval '10 minutes')); execute 'set local session_replication_role = replica';
  update clinic_reception.visits set patient_id = pg_temp.g(p_of || '.p') where id = pg_temp.g(p || '.v'); update clinic_reception.appointments set patient_id = pg_temp.g(p_of || '.p') where id = pg_temp.g(p || '.a'); update clinic_reception.queue_entries set patient_id = pg_temp.g(p_of || '.p') where visit_id = pg_temp.g(p || '.v');
  execute 'set local session_replication_role = origin'; perform pg_temp.put(p || '.p', pg_temp.g(p_of || '.p')); end $f$;
create function pg_temp.credit(p text, a numeric) returns text language sql as $f$ select coalesce(r->>'error', 'ok') from pg_temp.cmd('desk1', 'collect', jsonb_build_object('patient_id', pg_temp.g(p || '.p'), 'method', 'cash', 'amount', a::text, 'reference', 'ZZ-DSK-CR-' || p, 'shift_id', pg_temp.g('sh1'))) r $f$;
select pg_temp.visit('owes', array['A']), pg_temp.visit('paid', array['A']), pg_temp.visit('part', array['A', 'B']), pg_temp.visit('ent', array['A'], '{"cover": 80}'), pg_temp.visit('two', array['A']), pg_temp.visit('done', array['B']);
select pg_temp.say(1, 'before: 400 is owed and both windows say 0', pg_temp.win('owes') = '0 0 | 0', pg_temp.win('owes'));
select pg_temp.say(2, 'the advances of the trial are taken', bool_and(x = 'ok'), string_agg(x, ' ')) from (select coalesce(pg_temp.pay('desk1', 'paid', 400, 'sh1')->>'error', 'ok') x union all select coalesce(pg_temp.pay('desk1', 'part', 150, 'sh1')->>'error', 'ok') union all select pg_temp.exfin('done')) z;
create temp table t_done on commit drop as select pg_temp.win('done') w;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.order_external_extra(uuid)') is null then raise exception 'طبّق المبلغ الإضافي للخدمة الخارجية (20270104303000) أولًا'; end if;
end $$;
-- the services of a patient's open visits that are not executed yet: his part, and how much of it money he already paid covers, every pound once
create function clinic_reception.patient_waiting(p_workspace uuid, p_patient uuid) returns table(visit_id uuid, patient numeric, advance numeric)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v record; free_ numeric; loose numeric; common numeric; own numeric; part numeric;
begin
  select coalesce(sum(y.amount), 0) into loose from clinic_reception.pre_service_holds y where y.workspace_id = p_workspace and y.patient_id = p_patient and y.status = 'pending' and y.visit_id is null and y.appointment_id is null;
  free_ := greatest(0, clinic_reception.credit_free(p_workspace, p_patient) - clinic_reception.credit_kept(p_workspace, p_patient, null));   -- belongs to no visit
  common := free_ + loose;
  for v in select x.id, (select coalesce(sum(clinic_reception.order_patient_estimate(o.id)), 0) from clinic_reception.orders o where o.visit_id = x.id and o.status = 'ordered') need
             from clinic_reception.visits x where x.workspace_id = p_workspace and x.patient_id = p_patient and x.status = 'open' order by x.opened_at desc, x.id loop
    continue when v.need <= 0;
    -- taken for this very visit: its receipts, and what is held for it
    own := greatest(0, clinic_reception.credit_for_visit(p_workspace, p_patient, v.id) - free_) + greatest(0, clinic_reception.visit_held(v.id) - loose);
    part := least(v.need - least(v.need, own), common); common := common - part;
    visit_id := v.id; patient := v.need; advance := least(v.need, own) + part;
    return next;
  end loop;
end $$;
revoke all on function clinic_reception.patient_waiting(uuid, uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.patient_waiting(uuid, uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', array['4a3aeb81aac161381858e97b9edd57b0'], array['53616d452833877650d02064335b4894']),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', array['5a9257023f33c44cf29cedf41827f55c'], array['3fdaba76a5560c59922363469e5b7787'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', $q$'amount', coalesce(i.amount,$q$,
     $q$'external_extra', clinic_reception.order_external_extra(o.id), 'amount', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$q$),
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', $q$'paid', coalesce(sum((s->>'paid')::numeric), 0), 'owed', coalesce(sum((s->>'owed')::numeric), 0))$q$,
     $q$'paid', coalesce(sum((s->>'paid')::numeric), 0),
                 -- a waiting service has no invoice yet: what the patient still pays for it (20270104304000)
                 'owed', coalesce(sum((s->>'owed')::numeric), 0)
                         + coalesce((select sum(z.patient - z.advance) from clinic_reception.patient_waiting(p_workspace, p_patient) z), 0))$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$v_inv uuid[]; can_book boolean$q$,
     $q$v_inv uuid[]; v_wait numeric := 0; v_adv numeric := 0; can_book boolean$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'due', coalesce(i.amount,$q$,
     $q$'external_extra', clinic_reception.order_external_extra(o.id), 'due', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
  end if;$q$,
     $q$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
    -- not executed yet: the entity's part of a waiting service, and what the patient still pays / already paid (20270104304000)
    if v_visit.status = 'open' then
      select v_insurance || coalesce(jsonb_agg(jsonb_build_object('service', coalesce(o.snapshot->>'name', 'خدمة'), 'payer_amount', (h.s->>'payer')::numeric, 'entity', h.s->>'payer_name') order by o.created_at), '[]')
        into v_insurance from clinic_reception.orders o cross join lateral (select clinic_reception.order_share(o.id) s) h
       where o.visit_id = v_visit.id and o.status = 'ordered' and coalesce((h.s->>'payer')::numeric, 0) > 0;
      select z.patient, z.advance into v_wait, v_adv from clinic_reception.patient_waiting(p_workspace, v_visit.patient_id) z where z.visit_id = v_visit.id;
    end if;
  end if;$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'collected', (select coalesce(sum((x->>'collected')::numeric), 0) from$q$,
     $q$'advance', coalesce(v_adv, 0), 'collected', coalesce(v_adv, 0) + (select coalesce(sum((x->>'collected')::numeric), 0) from$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'remaining', (select coalesce(sum((x->>'remaining')::numeric), 0) from$q$,
     $q$'remaining', coalesce(v_wait, 0) - coalesce(v_adv, 0) + (select coalesce(sum((x->>'remaining')::numeric), 0) from$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
select pg_temp.say(3, 'after: nothing paid = 400 still owed, in both windows', pg_temp.win('owes') = '0 400 | 400', pg_temp.win('owes'));
select pg_temp.say(4, 'paid in advance: collected 400, 0 left; a part of 150 of 650: 500 left', pg_temp.win('paid') = '400 0 | 0' and pg_temp.win('part') = '150 500 | 500', pg_temp.win('paid') || ' / ' || pg_temp.win('part'));
select pg_temp.say(5, 'on an entity: the patient''s 80 only', pg_temp.win('ent') = '0 80 | 80', pg_temp.win('ent'));
select pg_temp.say(6, 'a finished visit is as before', pg_temp.win('done') = w and w = '0 250 | 250', w || ' / ' || pg_temp.win('done')) from t_done;
-- two open visits: 400 and 250, with 250 of credit that belongs to neither
select pg_temp.more('two2', 'B', 'two'); select pg_temp.put('c', null);
select pg_temp.say(7, 'two open visits with no money: 650 owed', pg_temp.win('two') like '% | 650', pg_temp.win('two'));
do $b$ declare z text := pg_temp.credit('two', 250); begin
  perform pg_temp.say(8, 'a free credit of 250 is counted once: 400 still owed, not 150', z = 'ok' and pg_temp.win('two') like '% | 400' and pg_temp.win('two2') like '% | 400', z || ' ' || pg_temp.win('two') || ' / ' || pg_temp.win('two2'));
  perform pg_temp.say(9, 'the details of the two bookings add up to the same: it covers the newest, the other shows its 400', pg_temp.win('two') = '0 400 | 400' and pg_temp.win('two2') = '250 0 | 400', pg_temp.win('two') || ' / ' || pg_temp.win('two2'));
  z := coalesce(pg_temp.pay('desk1', 'two', 100, 'sh1')->>'error', 'ok');
  perform pg_temp.say(10, '100 taken for the older visit stays on it: 300 left there, 300 in all', z = 'ok' and pg_temp.win('two') = '100 300 | 300' and pg_temp.win('two2') = '250 0 | 300', z || ' ' || pg_temp.win('two') || ' / ' || pg_temp.win('two2'));
end $b$;
update clinic_reception.visits set status = 'completed', closed_at = now() where id = pg_temp.g('owes.v');
select pg_temp.say(11, 'a closed visit: a service that never happened is not owed', pg_temp.win('owes') = '0 0 | 0', pg_temp.win('owes'));
-- one visit from the payment to the end, posting at «تنفيذ» and posting at «إنهاء»: both windows say the same at every step
do $b$ declare m boolean; z text; n int; w text; p text; begin foreach m in array array[false, true] loop
  perform pg_temp.sw(m); n := case when m then 200 else 100 end; p := 'm' || n; w := case when m then 'posting at «إنهاء»: ' else 'posting at «تنفيذ»: ' end;
  perform pg_temp.visit(p, array['A', 'B']); z := coalesce(pg_temp.pay('desk1', p, 150, 'sh1')->>'error', '') || pg_temp.win(p); z := z || ' / ' || coalesce(pg_temp.exec('desk1', p, 1)->>'error', pg_temp.win(p)); z := z || ' / ' || coalesce(pg_temp.exec('desk1', p, 2)->>'error', pg_temp.win(p));
  z := z || ' / ' || coalesce(pg_temp.fin('desk1', p, '{"missing_ack": true}')->>'error', pg_temp.win(p));
  perform pg_temp.say(n + 1, w || '150 of 650 paid: 500 left at arrival, after each «تنفيذ» and after «إنهاء»', z = '150 500 | 500 / 150 500 | 500 / 150 500 | 500 / 150 500 | 500', z);
  perform pg_temp.visit(p || 'e', array['A'], '{"cover": 80}'); z := pg_temp.win(p || 'e') || ' / ' || coalesce(pg_temp.exec('desk1', p || 'e')->>'error', pg_temp.win(p || 'e')); z := z || ' / ' || coalesce(pg_temp.fin('desk1', p || 'e', '{"missing_ack": true}')->>'error', pg_temp.win(p || 'e'));
  perform pg_temp.say(n + 2, w || 'on an entity: the patient''s 80 at every step', z = '0 80 | 80 / 0 80 | 80 / 0 80 | 80', z);
  -- two open visits and one free credit, the older one executed and finished first
  perform pg_temp.visit(p || 'x', array['A']); perform pg_temp.more(p || 'y', 'B', p || 'x'); z := pg_temp.credit(p || 'x', 250) || ' ' || pg_temp.win(p || 'x'); z := z || ' / ' || pg_temp.exfin(p || 'x') || ' ' || pg_temp.win(p || 'x') || ' / ' || pg_temp.exfin(p || 'y') || ' ' || pg_temp.win(p || 'y');
  perform pg_temp.say(n + 3, w || 'two visits of 650 and a free credit of 250: 400 owed in all, before and after each is finished', split_part(z, ' / ', 1) like '% | 400' and split_part(z, ' / ', 2) like 'ok % | 400' and split_part(z, ' / ', 3) like 'ok % | 400', z);
end loop; perform pg_temp.sw_back(); end $b$;
select pg_temp.say(12, 'nothing was written by reading, and the new function is closed', not has_function_privilege('authenticated', 'clinic_reception.patient_waiting(uuid,uuid)', 'execute'));
select pg_temp.say(90, 'only the expected functions changed', x is null, x) from (select string_agg(coalesce('+ ' || z.f, '- ' || e.f), ' ') x from (select coalesce(x.sig, y.sig) f from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z
  full join unnest(array['clinic_reception.patient_waiting', 'ro_inner.clinic_reception_booking_details', 'ro_inner.clinic_reception_collect_review']) e(f) on e.f = split_part(z.f, '(', 1) where z.f is null or e.f is null) q;
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', array['3fdaba76a5560c59922363469e5b7787'], array['5a9257023f33c44cf29cedf41827f55c']),
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', array['53616d452833877650d02064335b4894'], array['4a3aeb81aac161381858e97b9edd57b0'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'remaining', coalesce(v_wait, 0) - coalesce(v_adv, 0) + (select coalesce(sum((x->>'remaining')::numeric), 0) from$q$,
     $q$'remaining', (select coalesce(sum((x->>'remaining')::numeric), 0) from$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'advance', coalesce(v_adv, 0), 'collected', coalesce(v_adv, 0) + (select coalesce(sum((x->>'collected')::numeric), 0) from$q$,
     $q$'collected', (select coalesce(sum((x->>'collected')::numeric), 0) from$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
    -- not executed yet: the entity's part of a waiting service, and what the patient still pays / already paid (20270104304000)
    if v_visit.status = 'open' then
      select v_insurance || coalesce(jsonb_agg(jsonb_build_object('service', coalesce(o.snapshot->>'name', 'خدمة'), 'payer_amount', (h.s->>'payer')::numeric, 'entity', h.s->>'payer_name') order by o.created_at), '[]')
        into v_insurance from clinic_reception.orders o cross join lateral (select clinic_reception.order_share(o.id) s) h
       where o.visit_id = v_visit.id and o.status = 'ordered' and coalesce((h.s->>'payer')::numeric, 0) > 0;
      select z.patient, z.advance into v_wait, v_adv from clinic_reception.patient_waiting(p_workspace, v_visit.patient_id) z where z.visit_id = v_visit.id;
    end if;
  end if;$q$,
     $q$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
  end if;$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'external_extra', clinic_reception.order_external_extra(o.id), 'due', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$q$,
     $q$'due', coalesce(i.amount,$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$v_inv uuid[]; v_wait numeric := 0; v_adv numeric := 0; can_book boolean$q$,
     $q$v_inv uuid[]; can_book boolean$q$),
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', $q$'paid', coalesce(sum((s->>'paid')::numeric), 0),
                 -- a waiting service has no invoice yet: what the patient still pays for it (20270104304000)
                 'owed', coalesce(sum((s->>'owed')::numeric), 0)
                         + coalesce((select sum(z.patient - z.advance) from clinic_reception.patient_waiting(p_workspace, p_patient) z), 0))$q$,
     $q$'paid', coalesce(sum((s->>'paid')::numeric), 0), 'owed', coalesce(sum((s->>'owed')::numeric), 0))$q$),
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', $q$'external_extra', clinic_reception.order_external_extra(o.id), 'amount', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$q$,
     $q$'amount', coalesce(i.amount,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.patient_waiting(uuid, uuid);
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
