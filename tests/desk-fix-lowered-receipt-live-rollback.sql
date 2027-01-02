-- LIVE dry-run of 20270104307000_lowered_receipt_after_finish: ONE transaction ending in ROLLBACK. Throwaway people (@invalid.test) and invented rows only; nothing real is printed. Expect 28 rows, all ok.
-- A receipt typed 400 (true: 40), 4000 and others, lowered after the finish used its money; posting at «تنفيذ» and posting at «إنهاء».
-- The body and the way back are the files themselves, word for word.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
-- 20270104301000_raised_receipt_settles comes first: while it is not on the server yet this file carries it, word for word, and the rollback at the end takes it back too
do $need$ begin if to_regprocedure('clinic_reception.receipt_owes(uuid)') is null then execute $file$set local lock_timeout = '5s';
-- the invoices a raised receipt settles first, in turn, each with something still due: those it pays (directly, or through its credit), then the others of the visit it was taken for
create function clinic_reception.receipt_owes(p_payment uuid) returns table(invoice_id uuid, turn bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  with mine as (select a.invoice_id from clinic_reception.allocations a where a.payment_id = p_payment and a.source = 'payment'
                union select a.invoice_id from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id where u.payment_id = p_payment)
  select i.id, row_number() over (order by i.id not in (select m.invoice_id from mine m), i.created_at, i.id)
    from clinic_reception.payments p join clinic_reception.invoices i on i.workspace_id = p.workspace_id
   where p.id = p_payment and i.package_id is null
     and (i.id in (select m.invoice_id from mine m) or i.visit_id = (select t.visit_id from clinic_reception.payment_visits t where t.payment_id = p.id and t.visit_id is not null))
     and clinic_reception.due(i.id) > 0 $$;
revoke all on function clinic_reception.receipt_owes(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.receipt_owes(uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', array['fce5d1cdf81e11f192253004728ccfc6'], array['994b8d52792752e021154cf4e42e90c1']),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', array['3a657b5f253656d967d4bb1368b34925'], array['d1eeb8864b176dfe6285f4d70179f40e']),
    ('public.clinic_reception_self_fix(uuid,text,jsonb,uuid)', array['947da5ed8d698a60b04d10a2027cc631'], array['842727cca8cf36d63388c4e0d1cf3547'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$  else
    perform clinic_reception.post(p_workspace, 'receipt_amount_fix', r.id, 'تصحيح مبلغ إيصال — المريض دفع أكتر من المكتوب (رصيد للمريض)', account, '2150', -diff, dims);
    update clinic_reception.payments set credit_amount = credit_amount - diff where id = p.id;
  end if;$q$,
     $q$  else
    -- what the visit still owes first, one list for the accounts and the cashier (receipt_owes); the rest is the patient's credit (20270104301000)
    rest := -diff;
    for a in select i.id, i.patient_id, clinic_reception.due(i.id) due from clinic_reception.receipt_owes(p.id) q join clinic_reception.invoices i on i.id = q.invoice_id order by q.turn for update of i loop
      exit when rest <= 0;
      take := least(rest, a.due);
      if take > 0 then
        insert into clinic_reception.allocations(workspace_id, invoice_id, payment_id, source, amount) values (p_workspace, a.id, p.id, 'payment', take) returning id into refund_id;
        perform clinic_reception.post(p_workspace, 'receipt_amount_fix_due', refund_id, 'تصحيح مبلغ إيصال — باقي الزيارة اتدفع', account, '1122', take, dims || jsonb_build_object('invoice_id', a.id, 'patient_id', a.patient_id));
        rest := rest - take;
      end if;
    end loop;
    if rest > 0 then
      perform clinic_reception.post(p_workspace, 'receipt_amount_fix', r.id, 'تصحيح مبلغ إيصال — المريض دفع أكتر من المكتوب (رصيد للمريض)', account, '2150', rest, dims);
      update clinic_reception.payments set credit_amount = credit_amount + rest where id = p.id;
    end if;
  end if;$q$),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', $q$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);$q$,
     $q$credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);
      -- raised: what the visit still owes is settled first (a minus on «باقي على الزيارة»), the rest is credit (20270104301000)
      if credit > 0 then
        unpaid := -least(credit, coalesce((select sum(clinic_reception.due(q.invoice_id)) from clinic_reception.receipt_owes(pay.id) q), 0));
        credit := credit + unpaid;
      end if;$q$),
    ('public.clinic_reception_self_fix(uuid,text,jsonb,uuid)', $q$from clinic_reception.invoices i
                where i.workspace_id = p_workspace and i.package_id is null
                  and i.id in (select a.invoice_id from clinic_reception.allocations a where a.payment_id = pay.id and a.source = 'payment') order by i.created_at, i.id for update of i loop$q$,
     $q$from clinic_reception.receipt_owes(pay.id) w_ join clinic_reception.invoices i on i.id = w_.invoice_id order by w_.turn for update of i loop$q$)) t(f, was, now_) loop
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
do $s$ declare u uuid := gen_random_uuid(); g uuid; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dsk-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'dsk-' || left(u::text, 8) || '@invalid.test', 'محاسب تجربة استقبال', 'accountant', true) returning id into g; perform pg_temp.put('acc', g);
  insert into public.admin_branches(admin_id, branch_id) values (g, public.default_branch_id()) on conflict do nothing;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (pg_temp.g('ws'), g, array['view', 'collect', 'finance_review']) on conflict do nothing;
end $s$;
create function pg_temp.take(p text, a numeric, r text default 'r') returns text language plpgsql as $f$ declare z jsonb; begin   -- one more receipt of the visit
  z := pg_temp.cmd('desk1', 'collect', jsonb_build_object('patient_id', pg_temp.g(p || '.p'), 'visit_id', pg_temp.g(p || '.v'), 'method', 'cash', 'amount', a::text, 'reference', 'ZZ-DSK-' || p || r, 'shift_id', pg_temp.g('sh1')));
  if z ? 'error' then return z->>'error'; end if; perform pg_temp.put(p || '.' || r, (z->>'id')::uuid); return 'ok'; end $f$;
create function pg_temp.ask_(p text, a numeric, r text default 'r', p_who text default 'acc') returns text language sql as $f$ select coalesce('ask: ' || (z->>'error'), 'ok') from pg_temp.cmd(p_who, 'request', jsonb_build_object('kind', 'receipt_amount_fix', 'subject_id', pg_temp.g(p || '.' || r), 'amount', '0', 'amount_to', a::text, 'reason', 'المريض دفع المبلغ ده', 'evidence', 'RC', 'remaining', 'due')) z $f$;
create function pg_temp.say_ok(p text, p_ok boolean default true, r text default 'r', p_who text default 'boss') returns text language sql as $f$ select coalesce(z->>'error', 'ok') from pg_temp.cmd(p_who, 'request_review', jsonb_build_object('id', (select q.id from clinic_reception.requests q where q.subject_id = pg_temp.g(p || '.' || r) and q.status = 'pending'), 'approve', p_ok, 'note', 'تمام كده')) z $f$;
create function pg_temp.fix(p text, a numeric, r text default 'r') returns text language plpgsql as $f$ declare z text := pg_temp.ask_(p, a, r); begin if z <> 'ok' then return z; end if; return pg_temp.say_ok(p, true, r); end $f$;
-- due on the visit / the receipt / the free part of it / the patient's credit in the books
create function pg_temp.see(p text, r text default 'r') returns text language sql as $f$ select concat_ws(' ', trim_scale(coalesce((select sum(clinic_reception.due(i.id)) from clinic_reception.invoices i where i.visit_id = pg_temp.g(p || '.v')), 0)), trim_scale(y.amount), trim_scale(clinic_reception.payment_left(y.id)), trim_scale(-clinic_reception.balance(pg_temp.g('ws'), '2150', 'patient_id', pg_temp.g(p || '.p')::text))) from clinic_reception.payments y where y.id = pg_temp.g(p || '.' || r) $f$;
create function pg_temp.view_(p text, a numeric) returns text language sql as $f$ select concat_ws(' ', trim_scale((x->>'credit')::numeric), trim_scale((x->>'unpaid')::numeric), trim_scale((x->>'drawer')::numeric)) from clinic_reception.correction_impact(pg_temp.g('ws'), 'receipt_amount_fix', pg_temp.g(p || '.r'), jsonb_build_object('amount_to', a::text)) x $f$;
create function pg_temp.start(p text, a numeric, p_svcs text[] default array['A']) returns text language plpgsql as $f$ declare z text; begin perform pg_temp.visit(p, p_svcs); z := pg_temp.take(p, a); if z <> 'ok' then return z; end if; return pg_temp.exfin(p, array_length(p_svcs, 1)); end $f$;
do $b$ declare m boolean; z text; begin foreach m in array array[false, true] loop perform pg_temp.sw(m);
  z := pg_temp.start('x' || m, 400) || ' ' || pg_temp.ask_('x' || m, 40); perform pg_temp.say(case when m then 2 else 1 end, 'before the file: refused once the finish used the money', z like 'ok ask: الفرق أكبر%', z);
end loop; end $b$;
-- >>> body >>>
set local lock_timeout = '5s';
-- how much a receipt can be lowered by: free = not used yet, direct = on invoices it pays itself, used = on invoices it pays through the patient's credit
create function clinic_reception.receipt_lowers(p_payment uuid, out free numeric, out direct numeric, out used numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, least(p.credit_amount, coalesce(clinic_reception.payment_refundable(p.id), clinic_reception.payment_left(p.id)), -clinic_reception.balance(p.workspace_id, '2150', 'patient_id', p.patient_id::text))),
         coalesce((select sum(a.amount) from clinic_reception.allocations a where a.payment_id = p.id and a.source = 'payment'), 0),
         coalesce((select sum(greatest(0, u.amount + least(0, clinic_reception.due(i.id)))) from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id
                     join clinic_reception.invoices i on i.id = a.invoice_id and i.package_id is null where u.payment_id = p.id), 0)
    from clinic_reception.payments p where p.id = p_payment $$;
revoke all on function clinic_reception.receipt_lowers(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.receipt_lowers(uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.receipt_amount_fix_check()', array['ff014ff03960d6eaca419ef88204c702'], array['3edf33b3755086fd0c9e1ff7920846fa']),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', array['994b8d52792752e021154cf4e42e90c1'], array['2bb7f07e948c6f7e1ea5fbdcfe6d1e1c']),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', array['d1eeb8864b176dfe6285f4d70179f40e'], array['fad741bfa890f21aa9f60c605785aee5'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.receipt_amount_fix_check()', $q$    select coalesce(sum(amount), 0) into alloc from clinic_reception.allocations where payment_id = p.id and source = 'payment';
    credit_left := least(p.credit_amount, greatest(-clinic_reception.balance(new.workspace_id, '2150', 'patient_id', p.patient_id::text), 0));
$q$,
     $q$    select z.direct + z.used, z.free into alloc, credit_left from clinic_reception.receipt_lowers(p.id) z;
$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$    from_credit := least(diff, p.credit_amount, greatest(-clinic_reception.balance(p_workspace, '2150', 'patient_id', p.patient_id::text), 0));
$q$,
     $q$    select least(diff, z.free) into from_credit from clinic_reception.receipt_lowers(p.id) z;
$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', a.id, 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id));
      rest := rest - take;
    end loop;
$q$,
     $q$perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', gen_random_uuid(), 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id, 'allocation_id', a.id));
      rest := rest - take;
    end loop;
    -- 3) then what the patient's credit paid out of this receipt («إنهاء الزيارة» used it), newest first: owed again on the visit (20270104307000)
    for a in select l.id, l.invoice_id, l.amount total, least(u.amount, greatest(0, u.amount + least(0, clinic_reception.due(i.id)))) amount, i.patient_id
               from clinic_reception.credit_uses u join clinic_reception.allocations l on l.id = u.allocation_id join clinic_reception.invoices i on i.id = l.invoice_id and i.package_id is null
              where u.payment_id = p.id order by u.created_at desc, l.created_at desc, l.id desc for update of l, i loop
      exit when rest <= 0;
      take := least(rest, a.amount); continue when take <= 0;
      if take = a.total then delete from clinic_reception.allocations where id = a.id;   -- its credit_uses go with it
      else
        update clinic_reception.allocations set amount = amount - take where id = a.id;
        delete from clinic_reception.credit_uses where allocation_id = a.id and payment_id = p.id and amount = take;
        if not found then update clinic_reception.credit_uses set amount = amount - take where allocation_id = a.id and payment_id = p.id; end if;
      end if;
      update clinic_reception.payments set credit_amount = credit_amount - take where id = p.id;
      perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', gen_random_uuid(), 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id, 'allocation_id', a.id));
      rest := rest - take;
    end loop;
$q$),
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', $q$      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),$q$,
     $q$      -- lowered: what is still free of this receipt comes off the patient's credit, the rest is owed again (20270104307000)
      if unpaid > 0 and credit = 0 then
        select least(unpaid, z.free) into v from clinic_reception.receipt_lowers(pay.id) z; credit := -v; unpaid := unpaid - v;
      end if;
      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $b$ declare m boolean; n int; w text; p text; z text; c numeric; begin foreach m in array array[false, true] loop
  perform pg_temp.sw(m); n := case when m then 200 else 100 end; p := 'k' || n; w := case when m then 'posting at «إنهاء»: ' else 'posting at «تنفيذ»: ' end;
  z := pg_temp.start(p || 'a', 400) || ' ' || pg_temp.see(p || 'a') || ' / ' || pg_temp.view_(p || 'a', 40); perform pg_temp.say(n + 1, w || 'paid 400, used by the visit; the preview says 360 owed again, 360 out of the drawer, no credit', z = 'ok 0 400 0 0 / 0 360 -360', z);
  c := pg_temp.drawer('fs1'); z := pg_temp.fix(p || 'a', 40); perform pg_temp.say(n + 2, w || 'approved: the receipt is 40, 360 owed again, no credit, the drawer is down by 360 once', z = 'ok' and pg_temp.see(p || 'a') = '360 40 0 0' and c - pg_temp.drawer('fs1') = 360, z || ' ' || pg_temp.see(p || 'a') || ' ' || (c - pg_temp.drawer('fs1')));
  z := coalesce(pg_temp.cmd('desk1', 'collect', jsonb_build_object('patient_id', pg_temp.g(p || 'a.p'), 'invoice_id', (select i.id from clinic_reception.invoices i where i.visit_id = pg_temp.g(p || 'a.v')), 'method', 'cash', 'amount', '360', 'reference', 'ZZ-DSK-' || p || 'again', 'shift_id', pg_temp.g('sh1')))->>'error', 'ok');
  perform pg_temp.say(n + 3, w || 'and the desk can collect the 360', z = 'ok' and pg_temp.see(p || 'a') = '0 40 0 0', z || ' ' || pg_temp.see(p || 'a'));
  c := pg_temp.drawer('fs1'); z := pg_temp.start(p || 'b', 4000) || ' ' || pg_temp.see(p || 'b') || ' / ' || pg_temp.view_(p || 'b', 300) || ' / ' || pg_temp.fix(p || 'b', 300) || ' ' || pg_temp.see(p || 'b');
  perform pg_temp.say(n + 4, w || 'typed 4,000, true 300: 3,600 comes off his credit, 100 is owed, the drawer holds 300', z = 'ok 0 4000 3600 3600 / -3600 100 -3700 / ok 100 300 0 0' and pg_temp.drawer('fs1') - c = 300, z || ' ' || (pg_temp.drawer('fs1') - c));
end loop;
-- the other cases, posting at «إنهاء»
z := pg_temp.start('two', 400) || ' ' || pg_temp.fix('two', 300) || ' ' || pg_temp.see('two') || ' / ' || pg_temp.fix('two', 40) || ' ' || pg_temp.see('two'); perform pg_temp.say(301, 'lowered twice: 400 to 300 to 40', z = 'ok ok 100 300 0 0 / ok 360 40 0 0', z);
z := pg_temp.start('updn', 40) || ' ' || pg_temp.fix('updn', 400) || ' ' || pg_temp.fix('updn', 10) || ' ' || pg_temp.see('updn'); perform pg_temp.say(302, 'raised to 400, then lowered to 10: one receipt that pays both ways', z = 'ok ok ok 390 10 0 0', z);
perform pg_temp.visit('mix', array['A', 'B']); z := pg_temp.take('mix', 300) || ' ' || pg_temp.take('mix', 350, 'r2') || ' ' || pg_temp.exfin('mix', 2) || ' ' || pg_temp.see('mix') || ' / ' || pg_temp.fix('mix', 50, 'r2') || ' ' || pg_temp.see('mix', 'r2') || ' / ' || pg_temp.see('mix');
perform pg_temp.say(303, 'two receipts on two services, the second lowered by 300: 300 owed, the first receipt is as it was', z = 'ok ok ok 0 300 0 0 / ok 300 50 0 0 / 300 300 0 0', z);
perform pg_temp.say(304, 'what each receipt pays still adds up to what the invoices got', not exists (select 1 from clinic_reception.allocations a where a.source = 'credit' and a.created_at >= now() and a.amount <> (select coalesce(sum(u.amount), 0) from clinic_reception.credit_uses u where u.allocation_id = a.id))
  and not exists (select 1 from clinic_reception.payments y where y.created_at >= now() and y.credit_amount < (select coalesce(sum(u.amount), 0) from clinic_reception.credit_uses u where u.payment_id = y.id)));
z := pg_temp.start('oth', 400); z := z || ' ' || coalesce(pg_temp.cmd('desk1', 'collect', jsonb_build_object('patient_id', pg_temp.g('oth.p'), 'method', 'cash', 'amount', '500', 'reference', 'ZZ-DSK-free', 'shift_id', pg_temp.g('sh1')))->>'error', 'ok') || ' ' || pg_temp.fix('oth', 40) || ' ' || pg_temp.see('oth');
perform pg_temp.say(305, 'the patient also holds 500 from another receipt: that money is not touched, 360 is owed again', z = 'ok ok ok 360 40 0 500', z);
c := pg_temp.drawer('fs1'); z := pg_temp.start('rej', 400) || ' ' || pg_temp.ask_('rej', 40) || ' ' || pg_temp.say_ok('rej', false) || ' ' || pg_temp.see('rej'); perform pg_temp.say(306, 'a refused request moves nothing', z = 'ok ok ok 0 400 0 0' and pg_temp.drawer('fs1') - c = 400, z);
z := pg_temp.ask_('rej', 40) || ' / ' || pg_temp.say_ok('rej', true, 'r', 'acc') || ' / ' || pg_temp.say_ok('rej', true, 'r', 'desk2') || ' / ' || pg_temp.see('rej'); perform pg_temp.say(307, 'the one who asked cannot approve, nor can reception; nothing moved', z like 'ok / % / % / 0 400 0 0' and split_part(z, ' / ', 2) <> 'ok' and split_part(z, ' / ', 3) <> 'ok', z);
z := pg_temp.ask_('updn', 5, 'r', 'boss') || ' / ' || pg_temp.say_ok('updn') || ' / ' || pg_temp.see('updn'); perform pg_temp.say(312, 'a finance manager who asked cannot approve it either', z like 'ok / الطلب يحتاج مراجعًا آخر% / 390 10 0 0', z);
z := pg_temp.ask_('two', 500, 'r', 'desk1'); perform pg_temp.say(308, 'reception still cannot ask for it', z like 'ask: %', z);
perform pg_temp.visit('op', array['A']); z := pg_temp.take('op', 400) || ' ' || coalesce(pg_temp.exec('desk1', 'op')->>'error', 'ok') || ' ' || pg_temp.view_('op', 40) || ' ' || pg_temp.fix('op', 40) || ' ' || pg_temp.see('op') || ' / ' || coalesce(pg_temp.fin('desk1', 'op', '{"missing_ack": true}')->>'error', 'ok') || ' ' || pg_temp.see('op');
perform pg_temp.say(309, 'lowered between «تنفيذ» and «إنهاء»: it comes off the money waiting for the visit, and the finish leaves 360 owed', z = 'ok ok -360 0 -360 ok 0 40 40 40 / ok 360 40 0 0', z);
z := pg_temp.start('cn', 400); z := z || ' ' || coalesce(pg_temp.cmd('acc', 'request', jsonb_build_object('kind', 'credit_note', 'subject_id', (select i.id from clinic_reception.invoices i where i.visit_id = pg_temp.g('cn.v')), 'amount', '100', 'reason', 'تخفيض السعر بعد التنفيذ', 'evidence', 'RC1', 'remaining', 'credit'))->>'error', 'ok');
z := z || ' ' || coalesce(pg_temp.cmd('boss', 'request_review', jsonb_build_object('id', (select q.id from clinic_reception.requests q where q.kind = 'credit_note' and q.status = 'pending' and q.subject_id in (select i.id from clinic_reception.invoices i where i.visit_id = pg_temp.g('cn.v'))), 'approve', true, 'note', 'تمام كده'))->>'error', 'ok') || ' ' || pg_temp.see('cn');
z := z || ' / ' || pg_temp.view_('cn', 40) || ' / ' || pg_temp.fix('cn', 40) || ' ' || pg_temp.see('cn'); perform pg_temp.say(313, '100 of the 400 was given back to his credit: it comes off the credit first, and 260 is owed (300 less the 40 he paid)', z = 'ok ok ok 0 400 0 100 / -100 260 -360 / ok 260 40 0 0', z);
z := pg_temp.ask_('mix', 20, 'r2') || ' '; execute 'set local session_replication_role = replica'; update clinic_reception.shifts set status = 'submitted' where id = pg_temp.g('sh1'); update clinic_finance.shifts set status = 'submitted', ended_at = now(), closed_at = now(), counted = 0, end_counted = 0 where id = pg_temp.g('fs1'); execute 'set local session_replication_role = origin';
z := z || pg_temp.say_ok('mix', true, 'r2') || ' / ' || pg_temp.ask_('two', 20) || ' / ' || pg_temp.see('mix', 'r2'); perform pg_temp.say(310, 'the shift was closed: both the approval and a new request are refused, as today', z like 'ok الوردية بتاعة%/ ask: الوردية بتاعة%/ 300 50 0 0', z);
perform pg_temp.sw_back(); end $b$;
select pg_temp.say(311, 'every entry of these patients is balanced, and no patient has a credit below zero', count(*) = 0 and not exists (select 1 from clinic_reception.patients y where y.created_by = pg_temp.g('desk1') and -clinic_reception.balance(pg_temp.g('ws'), '2150', 'patient_id', y.id::text) < 0), count(*)::text)
  from (select j.id from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.created_at >= now() group by j.id having sum(l.debit) <> sum(l.credit)) z;
select pg_temp.say(90, 'only the expected functions changed', x is null, x) from (select string_agg(coalesce('+ ' || z.f, '- ' || e.f), ' ') x from (select coalesce(x.sig, y.sig) f from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d) z
  full join unnest(array['clinic_reception.correction_impact', 'clinic_reception.receipt_amount_fix_check', 'clinic_reception.receipt_lowers', 'clinic_reception.review_operation_before_finance_only']) e(f) on e.f = split_part(z.f, '(', 1) where z.f is null or e.f is null) q;
select pg_temp.say(91, 'the open shifts and every entry made before are as they were', not exists (select 1 from t_keep_s k left join clinic_finance.shifts s on s.id = k.id where md5(s::text) is distinct from k.m)
  and (select (count(*), coalesce(sum(l.debit), 0), coalesce(sum(l.credit), 0)) = (k.n, k.d, k.c) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.event_no <= k.e), k.n || ' lines') from t_keep_l k;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', array['fad741bfa890f21aa9f60c605785aee5'], array['d1eeb8864b176dfe6285f4d70179f40e']),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', array['2bb7f07e948c6f7e1ea5fbdcfe6d1e1c'], array['994b8d52792752e021154cf4e42e90c1']),
    ('clinic_reception.receipt_amount_fix_check()', array['3edf33b3755086fd0c9e1ff7920846fa'], array['ff014ff03960d6eaca419ef88204c702'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.correction_impact(uuid,text,uuid,jsonb)', $q$      -- lowered: what is still free of this receipt comes off the patient's credit, the rest is owed again (20270104307000)
      if unpaid > 0 and credit = 0 then
        select least(unpaid, z.free) into v from clinic_reception.receipt_lowers(pay.id) z; credit := -v; unpaid := unpaid - v;
      end if;
      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),$q$,
     $q$      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', gen_random_uuid(), 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id, 'allocation_id', a.id));
      rest := rest - take;
    end loop;
    -- 3) then what the patient's credit paid out of this receipt («إنهاء الزيارة» used it), newest first: owed again on the visit (20270104307000)
    for a in select l.id, l.invoice_id, l.amount total, least(u.amount, greatest(0, u.amount + least(0, clinic_reception.due(i.id)))) amount, i.patient_id
               from clinic_reception.credit_uses u join clinic_reception.allocations l on l.id = u.allocation_id join clinic_reception.invoices i on i.id = l.invoice_id and i.package_id is null
              where u.payment_id = p.id order by u.created_at desc, l.created_at desc, l.id desc for update of l, i loop
      exit when rest <= 0;
      take := least(rest, a.amount); continue when take <= 0;
      if take = a.total then delete from clinic_reception.allocations where id = a.id;   -- its credit_uses go with it
      else
        update clinic_reception.allocations set amount = amount - take where id = a.id;
        delete from clinic_reception.credit_uses where allocation_id = a.id and payment_id = p.id and amount = take;
        if not found then update clinic_reception.credit_uses set amount = amount - take where allocation_id = a.id and payment_id = p.id; end if;
      end if;
      update clinic_reception.payments set credit_amount = credit_amount - take where id = p.id;
      perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', gen_random_uuid(), 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id, 'allocation_id', a.id));
      rest := rest - take;
    end loop;
$q$,
     $q$perform clinic_reception.post(p_workspace, 'receipt_amount_fix_ar', a.id, 'تصحيح مبلغ إيصال — المبلغ يرجع مطلوب على المريض', '1122', account, take, dims || jsonb_build_object('invoice_id', a.invoice_id));
      rest := rest - take;
    end loop;
$q$),
    ('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)', $q$    select least(diff, z.free) into from_credit from clinic_reception.receipt_lowers(p.id) z;
$q$,
     $q$    from_credit := least(diff, p.credit_amount, greatest(-clinic_reception.balance(p_workspace, '2150', 'patient_id', p.patient_id::text), 0));
$q$),
    ('clinic_reception.receipt_amount_fix_check()', $q$    select z.direct + z.used, z.free into alloc, credit_left from clinic_reception.receipt_lowers(p.id) z;
$q$,
     $q$    select coalesce(sum(amount), 0) into alloc from clinic_reception.allocations where payment_id = p.id and source = 'payment';
    credit_left := least(p.credit_amount, greatest(-clinic_reception.balance(new.workspace_id, '2150', 'patient_id', p.patient_id::text), 0));
$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.receipt_lowers(uuid);
-- <<< rollback <<<
select pg_temp.say(99, 'the way back: every function as it was', not exists (select 1 from t_defs x full join pg_temp.sigs() y using (sig) where x.d is distinct from y.d));
select pg_temp.say(999, 'all checks', (select bool_and(ok) from t_out), (select count(*) filter (where ok) || ' of ' || count(*) from t_out));
select n, chk, ok, detail from t_out order by n;
rollback;
