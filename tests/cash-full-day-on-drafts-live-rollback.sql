-- ONE FULL CASH DAY ON TOP OF THE OPEN DRAFTS — everything ROLLS BACK. As postgres. No names, no real amounts.
-- It carries NO migration: paste the bodies of the drafts, in version order, right after «begin;» (they must include 20261224120000,
-- 20261224300000 and 20261224390000). A throwaway branch with its own safe, two drawers, five people, a doctor, a supplier and an entity; every
-- step goes through the RPC the screen calls, signed in as that person. After every step pg_temp.books compares, for each place:
--   the limit = the drawer's figure = the one account (drawer_now) = what the hand-over screen, the spending screen and the reviewer's list show;
--   the cash of the «حركة الوردية» report = the book of the drawer; and the server's own check (cash_check) finds nothing wrong on these drawers.
-- ONLY AFTER CLOSING: until its rollback it holds the finance day lock and the live reception workspace row (the bookings screen waits for that row).
-- Every row must be ok = true.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;

create function pg_temp.later() returns void language plpgsql as $f$
declare g uuid[] := string_to_array(nullif(current_setting('day.regs', true), ''), ',')::uuid[]; d constant interval := '2 seconds'; begin
  if g is null then return; end if;
  update clinic_finance.entries e set created_at = e.created_at - d from clinic_finance.shifts s where s.id = e.shift_id and s.register_id = any(g);
  update clinic_finance.shifts set opened_at = opened_at - d, ended_at = ended_at - d, closed_at = closed_at - d where register_id = any(g);
end $f$;
create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  perform pg_temp.later();
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 200), 'hint', h); end;
  perform set_config('role', home, true);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
-- p_count = what each place's OPEN shift must say (null = no open shift); p_book = its balance in the accounts. '' = everything agrees
create function pg_temp.books(p_who uuid[], p_regs uuid[], p_count numeric[], p_book numeric[]) returns text language plpgsql as $f$
declare i int; s uuid; b numeric; bad text := ''; v jsonb; x jsonb; r record; nm text[] := array['drawer 1', 'drawer 2', 'safe'];
  peer constant text := 'select public.clinic_finance_peer_handover($1, $2, $3) where $4 is null';
  spend constant text := 'select public.clinic_finance_shift_expense($1, $2) where $3 is null and $4 is null';
  list constant text := 'select public.clinic_finance_open_drawers() where $1 is null and $2 is null and $3 is null and $4 is null';
  rep constant text := $q$select public.clinic_finance_shift_movements(($2->>'id')::uuid) where $1 is null and $3 is null and $4 is null$q$;
begin
  x := pg_temp.rpc(p_who[3], list, null, null, null); if x ? 'error' then bad := bad || ' [list: ' || (x->>'error') || ']'; end if;
  for i in 1..3 loop
    select z.id into s from clinic_finance.shifts z where z.register_id = p_regs[i] and z.status = 'open' and z.ended_at is null;
    if (s is null) <> (p_count[i] is null) then bad := bad || format(' [%s: shift %s]', nm[i], case when s is null then 'not open' else 'still open' end);
    elsif s is not null then
      if clinic_finance.cash_limit(s) <> p_count[i] then bad := bad || format(' [%s: limit %s, expected %s]', nm[i], clinic_finance.cash_limit(s), p_count[i]); end if;
      if clinic_finance.shift_available(s) <> p_count[i] then bad := bad || format(' [%s: figure %s, expected %s]', nm[i], clinic_finance.shift_available(s), p_count[i]); end if;
      if (clinic_finance.drawer_now(s)).amount <> p_count[i] then bad := bad || format(' [%s: one account %s, expected %s]', nm[i], (clinic_finance.drawer_now(s)).amount, p_count[i]); end if;
      if i < 3 then
        v := pg_temp.rpc(p_who[i], peer, 'options', '{}', null);
        if (v#>>'{shift,cash}')::numeric is distinct from p_count[i] then bad := bad || format(' [%s: hand-over screen %s, expected %s]', nm[i], coalesce(v#>>'{shift,cash}', v->>'error'), p_count[i]); end if;
        v := pg_temp.rpc(p_who[i], spend, 'status', '{}', null);
        if (v->>'cash')::numeric is distinct from p_count[i] then bad := bad || format(' [%s: spending screen %s, expected %s]', nm[i], coalesce(v->>'cash', v->>'error'), p_count[i]); end if;
        select (e->>'cash')::numeric into b from jsonb_array_elements(x->'drawers') e where e->>'shift_id' = s::text;
        if coalesce(b, 0) <> p_count[i] then bad := bad || format(' [%s: the reviewer''s list %s, expected %s]', nm[i], b, p_count[i]); end if;
      end if;
    end if;
    b := clinic_finance.treasury_balance(p_regs[i]); if b <> p_book[i] then bad := bad || format(' [%s: book %s, expected %s]', nm[i], b, p_book[i]); end if;
    if i < 3 then
      select z.id into s from clinic_finance.shifts z where z.register_id = p_regs[i];
      v := pg_temp.rpc(p_who[3], rep, null, jsonb_build_object('id', s), null);
      select coalesce(sum((e->>'amount')::numeric) filter (where e->>'method' = 'cash'), 0) into b from jsonb_array_elements(v->'movements') e;
      if v ? 'error' or b <> p_book[i] then bad := bad || format(' [%s: the report %s, book %s]', nm[i], coalesce(v->>'error', b::text), p_book[i]); end if;
    end if;
  end loop;
  for r in select q.rule, q.was, q.should_be from clinic_finance.cash_check() q where q.rule not like '5 %' and q.id in (
      select z.id from clinic_finance.shifts z where z.register_id = any(p_regs) union select c.id from clinic_finance.cash_cases c join clinic_finance.shifts z on z.id = c.shift_id where z.register_id = any(p_regs)
      union select h.id from clinic_finance.peer_handovers h join clinic_finance.shifts z on z.id = h.from_shift where z.register_id = any(p_regs)
      union select t.id from clinic_finance.treasury_transfers t join clinic_finance.shifts z on z.id = t.from_shift where z.register_id = any(p_regs)) loop
    bad := bad || format(' [check: %s — %s against %s]', r.rule, r.was, r.should_be); end loop;
  return bad;
end $f$;
-- a finished visit of the throwaway doctor as «تنفيذ» leaves it: the service on the patient, the entity's share moved to the entity, the doctor's fee
create function pg_temp.visit(p_ws uuid, p_by uuid, p_prov uuid, p_amount numeric, p_payer numeric, p_fee numeric, p_n int, out pt uuid, out inv uuid, out cl uuid) language plpgsql as $f$
declare svc uuid; ap uuid; vi uuid; ord uuid; ent uuid; u text; d jsonb; t0 timestamptz := ((current_date - 35)::timestamp + make_interval(mins => 180 + p_n * 30)) at time zone 'Africa/Cairo'; begin
  select user_id::text into u from public.admins where id = p_by;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  select s.id into svc from clinic_reception.services s where s.workspace_id = p_ws and s.active order by s.id limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (p_ws, 'ZZ-FDD-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', p_by) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (p_ws, pt, p_prov, svc, t0, t0 + interval '10 minutes', 'completed', p_by) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (p_ws, ap, pt, 'open', p_by, now()) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (p_ws, vi, svc, p_prov, p_amount, jsonb_build_object('name', 'تجربة — يتلغي', 'price', p_amount), p_by) returning id into ord;
  update clinic_reception.orders set price = p_amount, discount = 0, doctor_fee = p_fee, status = 'completed' where id = ord;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (p_ws, pt, vi, ord, 'service', p_amount, 'تجربة — يتلغي') returning id into inv;
  d := jsonb_build_object('patient_id', pt, 'invoice_id', inv, 'order_id', ord, 'provider_id', p_prov);
  perform clinic_reception.post(p_ws, 'service', ord, 'تجربة — يتلغي', '1122', '4110', p_amount, d);
  if p_fee > 0 then perform clinic_reception.post(p_ws, 'doctor_fee', ord, 'تجربة — يتلغي', '5111', '2120', p_fee, d); end if;
  if p_payer > 0 then
    insert into clinic_reception.entities(workspace_id, name, kind) values (p_ws, 'جهة تجربة ' || left(gen_random_uuid()::text, 8), 'insurer') returning id into ent;
    insert into clinic_reception.claims(workspace_id, invoice_id, entity_id, amount, authorization_ref, snapshot) values (p_ws, inv, ent, p_payer, 'FDD', '{"coverage": 80}') returning id into cl;
    perform clinic_reception.post(p_ws, 'payer_ar', cl, 'تجربة — يتلغي', '1123', '1122', p_payer, d); update clinic_reception.invoices set payer_amount = p_payer where id = inv;
  end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $f$;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid := gen_random_uuid(); who uuid[] := '{}'; us uuid[] := '{}'; regs uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  u uuid; g uuid; i int; acct text; pre text; prov uuid; sa uuid; sb uuid; sm uuid; ra uuid; a record; v jsonb; w jsonb; x jsonb; y jsonb; tok uuid; h uuid; k uuid; n int; n2 int; bad text; c text; ev text; sup uuid; it uuid; o uuid; loc uuid; si uuid; m0 bigint; q numeric[] := '{0,0,0}'; b numeric[] := '{0,0,0}'; paid numeric := 0; short numeric := 0;   -- q = what each place must say, b = its book: moved only by a step that went through, so one refusal is one f and not all that follow
  roles text[] := array['reception', 'reception', 'financial_manager', 'super_admin', 'general_manager'];   -- 1, 2 cashiers; 3 keeps the safe and reviews; 4 decides; 5 the second signature
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  proof constant text := $q$select public.clinic_reception_payment_proof($4, $1, $2->>'path') where $3 is null$q$;
  spend constant text := 'select public.clinic_finance_shift_expense($1, $2) where $3 is null and $4 is null';
  pay constant text := 'select public.clinic_reception_doctor_payout($1, $2, $3) where $4 is null';
  sreq constant text := 'select public.clinic_finance_drawer_request($1, $2) where $3 is null and $4 is null';
  peer constant text := 'select to_jsonb(public.clinic_finance_peer_handover($1, $2, $3)) where $4 is null';
  safe constant text := 'select to_jsonb(public.clinic_finance_treasury_command($1, $2, $3)) where $4 is null';
  main_open constant text := $q$select to_jsonb(public.clinic_finance_open_shift(($2->>'id')::uuid, $3)) where $4 is null and $1 is not null$q$;
  main_close constant text := $q$select to_jsonb(public.clinic_finance_close_shift(($2->>'id')::uuid, $2->'counts', $1)) where $3 is not null and $4 is null$q$;
  decide constant text := $q$select to_jsonb(public.clinic_finance_case_decide(($2->>'id')::uuid, $1, $2->>'note', null, $3)) where $4 is null$q$;
  settle constant text := 'select to_jsonb(public.clinic_finance_case_settle($1, $2, $3)) where $4 is null';
begin
begin
  if to_regprocedure('clinic_finance.drawer_now(uuid)') is null or to_regclass('clinic_finance.one_figure_saved_defs') is null then raise exception 'the drafts are not applied in this transaction'; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1; select coalesce(max(event_no), 0) into m0 from clinic_finance.entries;
  insert into public.inventory_branches(id, name) values (br, 'فرع تجربة (rollback) ' || left(br::text, 8));
  select 'Z' || chr(65 + p1) || chr(65 + p2) into pre from generate_series(25, 0, -1) p1, generate_series(25, 0, -1) p2 where not exists (select 1 from public.branch_settings z where z.doc_prefix = 'Z' || chr(65 + p1) || chr(65 + p2)) limit 1;
  insert into public.branch_settings(branch_id, doc_prefix) values (br, pre);
  -- each branch pays its doctors from its own drawers (20261210140000): only inside this rollback the reception belongs to the throwaway branch
  update clinic_reception.workspaces set branch_id = br where id = ws; if clinic_finance.ws_branch(ws) is distinct from br then raise exception 'the reception is not in the throwaway branch'; end if;
  for i in 1..5 loop
    u := gen_random_uuid(); us := us || u;
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'fdd-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'fdd-' || left(u::text, 8) || '@invalid.test', 'تجربة يوم ' || i || ' (rollback)', roles[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i < 3 then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
    if i > 2 then
      insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
      insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, false) on conflict do nothing;
    end if;
  end loop;
  at := 'drawers and safe';
  for i in reverse 3..1 loop
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'FDD dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values (regs[i], 'FDD dry-run (rollback) ' || regs[i], 0, who[3], case when i = 3 then 'main' else 'collection' end, acct, who[i], case when i < 3 then regs[3] end, br);
  end loop;
  perform set_config('day.regs', array_to_string(regs, ','), true);
  update clinic_finance.drawer_floats set active = false where active;   -- only inside this rollback: the drawer alone pays
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  update clinic_reception.providers set doctor_key = 'fdd-' || left(prov::text, 8) where id = prov;
  at := 'supplier';
  perform set_config('request.jwt.claim.sub', us[4]::text, true);
  insert into public.inventory_suppliers(name) values ('مورد تجربة (rollback) ' || left(br::text, 8)) returning id into sup;
  insert into public.inventory_items(name, created_by) values ('صنف تجربة (rollback) ' || left(br::text, 8), who[4]) returning id into it;
  select l.id into loc from public.inventory_locations l where l.kind = 'central' limit 1;
  insert into public.inventory_requests(request_type, status, requester_id, supplier_name) values ('purchase', 'completed', who[4], 'مورد تجربة (rollback) ' || left(br::text, 8)) returning id into o;
  insert into public.inventory_movements(item_id, movement_type, quantity_delta, unit_cost, reference_type, reference_id, created_by, location_id) values (it, 'receipt', 1, 500, 'purchase', o, who[4], loc);
  insert into clinic_finance.supplier_receipts(supplier_id, order_id, reference, payload, created_by, token, invoice_date) values (sup, o, 'FDD-INV-1', '{}', who[4], gen_random_uuid(), (now() at time zone 'Africa/Cairo')::date - 2) returning id into si;
  perform set_config('request.jwt.claim.sub', '', true);

  at := '01 open';
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', regs[1]), gen_random_uuid()); w := pg_temp.rpc(who[2], shift_, 'open', jsonb_build_object('register_id', regs[2]), gen_random_uuid());
  x := pg_temp.rpc(who[3], main_open, 'open', jsonb_build_object('id', regs[3]), gen_random_uuid());
  select id into sa from clinic_finance.shifts where register_id = regs[1]; select id into sb from clinic_finance.shifts where register_id = regs[2]; select id into sm from clinic_finance.shifts where register_id = regs[3];
  if sa is null or sb is null or sm is null then raise exception 'open: %', concat_ws(' / ', v->>'error', w->>'error', x->>'error'); end if;
  perform clinic_reception.sync_native_links(ws); select id into ra from clinic_reception.shifts where finance_shift_id = sa;
  bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('01 two drawers and the safe open empty', bad = '', bad));

  at := '02 cash'; tok := gen_random_uuid();
  select * into a from pg_temp.visit(ws, who[1], prov, 600, 0, 100, 1);
  y := jsonb_build_object('patient_id', a.pt, 'invoice_id', a.inv, 'method', 'cash', 'amount', '600', 'reference', 'FDD-1', 'shift_id', ra);
  v := pg_temp.rpc(who[1], desk, 'collect', y, tok, ws); if v ? 'error' then raise exception 'collect: %', v->>'error'; end if; perform pg_temp.rpc(who[1], desk, 'collect', y, tok, ws); q[1] := q[1] + 600; b[1] := b[1] + 600;
  select count(*) into n from clinic_reception.payments where patient_id = a.pt; bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('02 600 cash (pressed twice): one receipt, the invoice paid, the drawer has it', n = 1 and clinic_reception.due(a.inv) = 0 and bad = '', concat_ws(' ', n, bad)));

  at := '03 card';
  select * into a from pg_temp.visit(ws, who[1], prov, 250, 0, 0, 2);
  v := pg_temp.rpc(who[1], proof, 'FDD-POS-1', jsonb_build_object('path', ws::text || '/' || who[1]::text || '/fdd-dry-run.jpg'), null, ws); if v ? 'error' then raise exception 'proof: %', v->>'error'; end if;
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', a.pt, 'invoice_id', a.inv, 'method', 'pos', 'amount', '250', 'reference', 'FDD-POS-1', 'shift_id', ra), gen_random_uuid(), ws);
  bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('03 250 by card: the invoice paid, 250 on the card account, the drawer still 600', not v ? 'error' and clinic_reception.due(a.inv) = 0 and bad = ''
    and (select sum(l.debit - l.credit) = 250 from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where l.account = '1114' and e.created_by = who[1]), concat_ws(' ', v->>'error', bad)));

  at := '04 entity';
  select * into a from pg_temp.visit(ws, who[1], prov, 300, 240, 0, 3);
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', a.pt, 'invoice_id', a.inv, 'method', 'cash', 'amount', '60', 'reference', 'FDD-2', 'shift_id', ra), gen_random_uuid(), ws);
  if not v ? 'error' then q[1] := q[1] + 60; b[1] := b[1] + 60; end if;
  bad := pg_temp.books(who, regs, q, b); c := 'not installed here';
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'insurance_claims' and column_name = 'desk_claim_id') then
    execute 'select concat(count(*), '' claim, due '', round(max(clinic_finance.claim_due(k.id)), 2)) from clinic_finance.insurance_claims k where k.desk_claim_id = $1' into c using a.cl; if c <> '1 claim, due 240.00' then bad := bad || ' ' || c; end if; end if;
  res := res || jsonb_build_array(jsonb_build_array('04 a 300 service, 240 on the entity: the patient pays 60 and owes nothing; 240 stays on the entity, once', not v ? 'error' and clinic_reception.due(a.inv) = 0 and bad = ''
    and (select sum(l.debit - l.credit) = 240 from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where l.account = '1121' and e.created_by = who[1]), concat_ws(' ', v->>'error', bad, 'accounts: ' || c)));

  at := '05 expense';
  ev := us[1]::text || '/fdd-dry-run.jpg'; insert into storage.objects(bucket_id, name) values ('shift-expense-receipts', ev);
  v := pg_temp.rpc(who[1], spend, 'spend', jsonb_build_object('shift_id', sa, 'item', 'cleaning', 'amount', '50', 'reason', 'تجربة مصروف', 'receipt_path', ev, 'token', gen_random_uuid()), null);
  if not v ? 'error' then q[1] := q[1] - 50; b[1] := b[1] - 50; end if;
  bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('05 a 50 expense from the drawer', not v ? 'error' and bad = '', concat_ws(' ', v->>'error', bad)));

  at := '06 doctor'; tok := gen_random_uuid(); y := jsonb_build_object('workspace_id', ws, 'provider_id', prov, 'expected', 100);
  v := pg_temp.rpc(who[1], pay, 'request', y, tok); perform pg_temp.rpc(who[1], pay, 'request', y, tok); c := v->>'status';
  if c = 'pending' then w := pg_temp.rpc(who[3], pay, 'approve', jsonb_build_object('id', v->>'id'), null); else w := '{}'; end if;
  if not v ? 'error' and not w ? 'error' then q[1] := q[1] - 100; b[1] := b[1] - 100; paid := 100; end if;
  bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('06 the doctor''s 100 from the drawer, once (pressed twice)', not v ? 'error' and not w ? 'error' and bad = '', concat_ws(' ', c, v->>'error', w->>'error', bad)));

  at := '07 supplier';
  v := pg_temp.rpc(who[1], sreq, 'request', jsonb_build_object('kind', 'supplier', 'supplier_id', sup, 'amount', 200, 'reason', 'تجربة فاتورة مورد', 'evidence', ev, 'token', gen_random_uuid(), 'invoices', jsonb_build_array(jsonb_build_object('id', si, 'amount', 200))), null);
  w := pg_temp.rpc(who[3], sreq, 'review', jsonb_build_object('id', v->>'id', 'ok', true), null);
  bad := pg_temp.books(who, regs, q, b);   -- approved, not paid yet: the money is still in the drawer
  x := pg_temp.rpc(who[1], sreq, 'pay', jsonb_build_object('id', v->>'id'), null); perform pg_temp.rpc(who[1], sreq, 'pay', jsonb_build_object('id', v->>'id'), null);
  if x->>'status' = 'paid' then q[1] := q[1] - 200; b[1] := b[1] - 200; end if;
  bad := bad || pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('07 200 to a supplier on their invoice: nothing leaves at the approval, 200 leaves once at «ادفع»; 300 left on the invoice', w->>'status' = 'approved' and x->>'status' = 'paid' and clinic_finance.supplier_invoice_open(si) = 300 and bad = '',
    concat_ws(' ', v->>'error', w->>'error', x->>'error', bad)));

  at := '08 colleague'; tok := gen_random_uuid(); y := jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', 110);
  v := pg_temp.rpc(who[1], peer, 'request', y, tok); perform pg_temp.rpc(who[1], peer, 'request', y, tok); h := (v->>'id')::uuid;
  if h is not null then q[1] := q[1] - 110; end if;
  bad := pg_temp.books(who, regs, q, b);   -- on its way: out of the figure at once, off the book at the receipt
  w := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', sa, 'to_shift', sb, 'amount', q[1] + 1), gen_random_uuid()); if not w ? 'error' then perform pg_temp.rpc(who[1], peer, 'cancel', jsonb_build_object('id', w->>'id'), null); end if;
  x := pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', h, 'counted', 110), gen_random_uuid()); perform pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', h, 'counted', 110), gen_random_uuid());
  if not x ? 'error' then q[2] := q[2] + 110; b[1] := b[1] - 110; b[2] := b[2] + 110; end if;
  bad := bad || pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('08 110 to a colleague: off this drawer while it is on its way (1 more than what is left is refused), received once', w ? 'error' and not x ? 'error' and bad = '', concat_ws(' ', v->>'error', x->>'error', bad)));

  at := '09 part to the safe'; tok := gen_random_uuid(); y := jsonb_build_object('from_shift', sb, 'to_register', regs[3], 'amount', '40', 'reference', 'FDD-T1', 'reason', 'تجربة تسليم جزء');
  v := pg_temp.rpc(who[2], safe, 'transfer_request', y, tok);
  if not v ? 'error' then q[2] := q[2] - 40; end if;
  bad := pg_temp.books(who, regs, q, b);
  w := pg_temp.rpc(who[3], safe, 'transfer_review', jsonb_build_object('id', v->>'id', 'approve', true, 'counted', 40, 'note', 'عدّيت واستلمت'), gen_random_uuid());
  if not w ? 'error' then q[3] := q[3] + 40; b[2] := b[2] - 40; b[3] := b[3] + 40; end if;
  bad := bad || pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('09 40 to the main safe in the middle of the shift', not v ? 'error' and not w ? 'error' and bad = '', concat_ws(' ', v->>'error', w->>'error', bad)));

  at := '10 end short'; tok := gen_random_uuid(); y := jsonb_build_object('shift_id', sa, 'counts', jsonb_build_object('10', ((q[1] - 10) / 10)::int), 'note', 'ناقص عشرة');
  v := pg_temp.rpc(who[1], safe, 'end_shift', y, tok); perform pg_temp.rpc(who[1], safe, 'end_shift', y, tok); select count(*), max(id::text)::uuid into n, h from clinic_finance.treasury_transfers where from_shift = sa;
  w := pg_temp.rpc(who[3], safe, 'transfer_review', jsonb_build_object('id', h, 'approve', true, 'counted', q[1] - 10, 'note', 'عدّيت واستلمت'), gen_random_uuid());
  select count(*), max(id::text)::uuid into n2, k from clinic_finance.cash_cases where shift_id = sa;
  if not w ? 'error' then q[3] := q[3] + q[1] - 10; b[3] := b[3] + q[1] - 10; b[1] := 10; q[1] := null; end if; bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('10 the shift ends with 10 less than its drawer: the safe receives what was counted, one case of -10', n = 1 and n2 = 1 and bad = '' and (select difference = -10 from clinic_finance.cash_cases where id = k), concat_ws(' ', v->>'error', w->>'error', bad, n2 || ' case')));

  at := '11 settle'; tok := gen_random_uuid();
  v := pg_temp.rpc(who[4], decide, 'center', jsonb_build_object('id', k, 'note', 'عجز بسيط على المركز'), gen_random_uuid()); bad := pg_temp.books(who, regs, q, b);
  w := pg_temp.rpc(who[4], settle, 'review', jsonb_build_object('id', k, 'approve', true, 'note', 'موافق'), gen_random_uuid());
  y := jsonb_build_object('id', k, 'approve', true, 'note', 'موافق على التسوية'); x := pg_temp.rpc(who[5], settle, 'review', y, tok); perform pg_temp.rpc(who[5], settle, 'review', y, tok);
  select count(*) into n from clinic_finance.entries where source = 'cash_case_settlement' and source_id = k; if n > 0 then b[1] := b[1] - 10; short := short + 10; end if; bad := bad || pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('11 decided (no money moves), refused for the one who decided, settled once by a second person: the old drawer is at 0', not v ? 'error' and w ? 'error' and not x ? 'error' and n = 1 and bad = '',
    concat_ws(' ', v->>'error', x->>'error', n || ' entry', bad)));

  at := '12 end exact';
  v := pg_temp.rpc(who[2], safe, 'end_shift', jsonb_build_object('shift_id', sb, 'counts', jsonb_build_object('10', (q[2] / 10)::int)), gen_random_uuid());
  w := pg_temp.rpc(who[3], safe, 'transfer_review', jsonb_build_object('id', (select id from clinic_finance.treasury_transfers where from_shift = sb and status = 'pending'), 'approve', true, 'counted', q[2], 'note', 'عدّيت واستلمت'), gen_random_uuid());
  if not w ? 'error' then q[3] := q[3] + q[2]; b[3] := b[3] + q[2]; b[2] := 0; q[2] := null; end if; bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('12 the colleague ends with exactly what the drawer has: received, no case', not v ? 'error' and not w ? 'error' and bad = '' and not exists (select 1 from clinic_finance.cash_cases where shift_id = sb), concat_ws(' ', v->>'error', w->>'error', bad)));

  at := '13 the safe';
  v := pg_temp.rpc(who[3], main_close, 'عدّ آخر اليوم', jsonb_build_object('id', sm, 'counts', jsonb_build_object('10', (q[3] / 10)::int)), gen_random_uuid());
  bad := pg_temp.books(who, regs, case when v ? 'error' then q else q[1:2] || null::numeric end, b);
  select count(*) into n from clinic_finance.cash_cases cc join clinic_finance.shifts z on z.id = cc.shift_id where z.register_id = any(regs);
  res := res || jsonb_build_array(jsonb_build_array('13 the safe counts exactly its book and closes; one case in the whole day', not v ? 'error' and n = 1 and bad = '', concat_ws(' ', v->>'error', n || ' case', bad)));

  at := '14 the next morning';
  v := pg_temp.rpc(who[3], main_open, 'open', jsonb_build_object('id', regs[3]), gen_random_uuid()); bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('14 the safe opens again with its cash, and may spend all of it', not v ? 'error' and bad = '', concat_ws(' ', v->>'error', bad)));

  at := '14b the safe short'; select id into sm from clinic_finance.shifts where register_id = regs[3] and status = 'open';
  v := pg_temp.rpc(who[3], main_close, 'جرد الصبح', jsonb_build_object('id', sm, 'counts', jsonb_build_object('10', ((q[3] - 10) / 10)::int)), gen_random_uuid());
  w := pg_temp.rpc(who[3], main_open, 'open', jsonb_build_object('id', regs[3]), gen_random_uuid());
  select id into sb from clinic_finance.shifts where register_id = regs[3] and status = 'open'; select id into k from clinic_finance.cash_cases where shift_id = sm;
  n := (clinic_finance.cash_limit(sb) = q[3] - 10 and clinic_finance.shift_available(sb) = q[3])::int;   -- counted as not there: shown, not spendable
  x := pg_temp.rpc(who[4], decide, 'center', jsonb_build_object('id', k, 'note', 'عجز بسيط على المركز'), gen_random_uuid());
  y := pg_temp.rpc(who[5], settle, 'review', jsonb_build_object('id', k, 'approve', true, 'note', 'موافق على التسوية'), gen_random_uuid());
  if not y ? 'error' then q[3] := q[3] - 10; b[3] := b[3] - 10; short := short + 10; end if; bad := pg_temp.books(who, regs, q, b);
  res := res || jsonb_build_array(jsonb_build_array('14b the safe counts 10 short: until it is settled it still says its book and may spend 10 less; settled, everything says the counted cash', k is not null and n = 1 and not x ? 'error' and not y ? 'error' and bad = '',
    concat_ws(' ', v->>'error', w->>'error', x->>'error', y->>'error', bad, case when n = 0 then 'limit ' || clinic_finance.cash_limit(sb) end)));

  at := '15 the accounts';
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.event_no > m0 and e.created_by = any(who) group by e.id having sum(l.debit) <> sum(l.credit)) z;
  select count(*) into n2 from clinic_finance.entries e join clinic_finance.shifts z on z.id = e.shift_id where e.event_no > m0 and e.created_by = any(who) and not z.register_id = any(regs);
  select string_agg(t.a || ' ' || t.v, ', ' order by t.a) into c from (select l.account a, sum(l.debit - l.credit) v from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id
    where e.event_no > m0 and e.created_by = any(who) and l.account in ('1114', '1119', '1121', '1122', '2120', '4110', '4119', '5227') group by 1) t;
  res := res || jsonb_build_array(jsonb_build_array('15 every entry balances, none on a real drawer; revenue 1150 = 660 cash + 250 card + 240 on the entity; shortage 20; nothing left on its way, on the patients or for the doctor (what a refused step left out is left out here too)', n = 0 and n2 = 0
    and c = format('1114 250.00, 1119 0.00, 1121 240.00, 1122 0.00, 2120 %s, 4110 -1150.00, 5227 %s', round(paid - 100, 2), round(short, 2)), concat_ws(' ', c, '/ took', round(extract(epoch from clock_timestamp() - now())::numeric, 1), 's')));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select e->>0, coalesce((e->>1)::boolean, false), e->>2 from jsonb_array_elements(res) with ordinality t(e, ord) order by t.ord;
end $$;
select step, ok, detail from _r order by n;
rollback;
