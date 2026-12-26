-- ONE FULL CASH DAY ON LIVE — everything ROLLS BACK. As postgres. No names, no real amounts printed.
-- Runs before EVERY cash release (docs/CASH-FULL-DAY-TEST.md): it carries no migration body, it tests whatever is installed. To test a file
-- that is not applied yet, paste that file's body right after «begin;».
-- A throwaway branch with its own main safe, three drawers and six throwaway staff (@invalid.test); every step goes through the RPC the screen
-- calls, signed in as that person. No real drawer, safe, shift or case is touched (row 19). It holds the finance day lock
-- while it runs (row 19 prints the seconds), so run it at a quiet minute. Every row must be ok = true.
-- After every step: what each drawer would count = the book of its shift, the drawer's own balance is the expected figure, and an open shift
-- with cash in it never has a zero limit («the books»).
-- ONLY AFTER CLOSING: until its rollback it holds the finance day lock and the live reception workspace row, and every opening of the bookings
-- screen waits for that row (8 s limit). While the desk works, staff would see «statement timeout».
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';   -- it holds the finance day lock while it runs: never for long
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;

-- one call exactly as the browser makes it, signed in as that person; a refusal comes back as {error, hint}
-- one press = one moment. The whole file is one transaction, so now() never moves; on live every press is later than the one before, and the
-- difference of a shift counts only what was posted BEFORE it ended (shift_own_difference). So before each press, what the throwaway drawers
-- already hold gets 2 seconds older. Only their rows (day.regs), nothing else.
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
-- the books: p_count = what each drawer's OPEN shift would count (null = no open shift), p_book = the balance of each register. '' = right
create function pg_temp.books(p_regs uuid[], p_count numeric[], p_book numeric[]) returns text language plpgsql as $f$
declare i int; s uuid; a numeric; l numeric; b numeric; bad text := ''; n text[] := array['drawer 1', 'drawer 2', 'drawer 3', 'safe']; begin
  for i in 1..4 loop
    select x.id into s from clinic_finance.shifts x where x.register_id = p_regs[i] and x.status = 'open' and x.ended_at is null;
    if (s is null) <> (p_count[i] is null) then bad := bad || format(' [%s: shift %s]', n[i], case when s is null then 'not open' else 'still open' end);
    elsif s is not null then
      a := case when i = 4 then clinic_finance.shift_cash(s) else clinic_finance.shift_available(s) end;
      if a <> p_count[i] then bad := bad || format(' [%s: counts %s, its shift says %s]', n[i], p_count[i], a); end if;
      if i < 4 then l := clinic_finance.cash_limit(s); if p_count[i] > 0 and l <= 0 then bad := bad || format(' [%s: zero limit with %s in it]', n[i], p_count[i]); end if; end if;
    end if;
    b := clinic_finance.treasury_balance(p_regs[i]);
    if b <> p_book[i] then bad := bad || format(' [%s: book %s, expected %s]', n[i], b, p_book[i]); end if;
  end loop;
  return bad;
end $f$;
-- how many times a case shows in «للمراجعة», and what it asks for
create function pg_temp.inbox(p_who uuid, p_case uuid) returns text language sql as $f$
  select coalesce(v->>'error', (select string_agg(coalesce(e->>'todo', e->>'source'), ',') from jsonb_array_elements(v->'requests') e where e->>'id' = p_case::text), 'none')
    from pg_temp.rpc(p_who, 'select public.clinic_review_inbox() where $1 is null or $2 is null or $3 is null or $4 is null or true', '', '{}', null) v $f$;
-- a patient with a service invoice, as the reception leaves it before «حصّل»
create function pg_temp.visit(p_ws uuid, p_by uuid, p_amount numeric, p_n int, out pt uuid, out vi uuid, out inv uuid) language plpgsql as $f$
declare prov uuid; svc uuid; ap uuid; t0 timestamptz := ((current_date - 30)::timestamp + make_interval(mins => 180 + p_n * 30)) at time zone 'Africa/Cairo'; begin
  select o.provider_id, o.service_id into prov, svc from clinic_reception.orders o where o.workspace_id = p_ws and o.status = 'completed' and o.provider_id is not null order by o.created_at desc limit 1;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (p_ws, 'ZZ-DAY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', p_by) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (p_ws, pt, prov, svc, t0, t0 + interval '10 minutes', 'completed', p_by) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (p_ws, ap, pt, 'open', p_by, now()) returning id into vi;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, kind, amount, description) values (p_ws, pt, vi, 'service', p_amount, 'تجربة — يتلغي') returning id into inv;
end $f$;
-- what the throwaway staff touched outside their own drawers: must be nothing. (By person, so real work saved meanwhile does not count.)
create function pg_temp.outside(p_regs uuid[], p_who uuid[]) returns int language sql as $f$ select (
  (select count(*) from clinic_finance.entries e left join clinic_finance.shifts s on s.id = e.shift_id where e.created_by = any(p_who) and not coalesce(s.register_id = any(p_regs), false))
  + (select count(*) from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id where c.updated_by = any(p_who) and not s.register_id = any(p_regs))
  + (select count(*) from clinic_finance.shifts s where s.cashier_id = any(p_who) and not s.register_id = any(p_regs)))::int $f$;

do $$
declare res jsonb := '[]'; at text := 'staff'; who uuid[] := '{}'; u uuid; g uuid; i int; br uuid := gen_random_uuid(); ws uuid; regs uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  roles text[] := array['reception', 'reception', 'reception', 'financial_manager', 'super_admin', 'general_manager'];   -- 1..3 cashiers, 4 holds the safe, 5 decides, 6 the second signature
  home text := current_user; acct text; pre text; s1 uuid; s1b uuid; s2 uuid; s3 uuid; m1 uuid; m2 uuid; rs uuid; rs3 uuid; p1 record; p2 record; p3 record; p4 record; v jsonb; w jsonb; k uuid; k2 uuid; k3 uuid; h uuid; q uuid; n int; n2 int; bad text; j jsonb; c text;
  t uuid := gen_random_uuid(); t2 uuid := gen_random_uuid(); simple boolean := false; settle_on boolean := to_regprocedure('clinic_finance.cross_shift_collect_settle(uuid)') is not null;
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  peer constant text := 'select to_jsonb(public.clinic_finance_peer_handover($1, $2, $3)) where $4 is null';
  safe constant text := 'select to_jsonb(public.clinic_finance_treasury_command($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  mate constant text := 'select to_jsonb(public.clinic_reception_cross_shift($4, $1, $2, $3))';
  main_open constant text := 'select to_jsonb(public.clinic_finance_open_shift(($2->>''id'')::uuid, $3)) where $4 is null and $1 is not null';
  main_close constant text := 'select to_jsonb(public.clinic_finance_close_shift(($2->>''id'')::uuid, $2->''counts'', $1)) where $3 is not null and $4 is null';
  main_count constant text := 'select to_jsonb(public.clinic_finance_main_count($2, $1, $3)) where $4 is null';
  decide constant text := 'select to_jsonb(public.clinic_finance_case_decide(($2->>''id'')::uuid, $1, $2->>''note'', null, $3)) where $4 is null';
  settle constant text := 'select to_jsonb(public.clinic_finance_case_settle($1, $2, $3)) where $4 is null';
begin
begin
  if to_regprocedure('clinic_finance.simple_shifts_on()') is not null then execute 'select clinic_finance.simple_shifts_on()' into simple; if simple then raise exception 'the simple shifts switch is ON: this file walks today''s flow (switch OFF)'; end if; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  insert into public.inventory_branches(id, name) values (br, 'فرع تجربة (rollback) ' || left(br::text, 8));
  -- a free document prefix, so no real receipt number is used
  select 'Z' || chr(65 + a) || chr(65 + b) into pre from generate_series(25, 0, -1) a, generate_series(25, 0, -1) b where not exists (select 1 from public.branch_settings z where z.doc_prefix = 'Z' || chr(65 + a) || chr(65 + b)) limit 1;
  insert into public.branch_settings(branch_id, doc_prefix) values (br, pre);
  for i in 1..6 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'day-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'day-' || left(u::text, 8) || '@invalid.test', 'تجربة يوم ' || i || ' (rollback)', roles[i], true) returning id into g;
    who := who || g;
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i <= 3 then array['view', 'book', 'execute', 'collect'] else array['view'] end) on conflict do nothing;
    -- the safe's keeper sees every branch: they pick this one in the top bar, or «جرد الخزينة» means the default branch's safe (write_branch_id)
    if i = 4 then insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id; end if;
    -- the manager, the owner and the general manager work through the accounting permission row, as the real ones do
    if i > 3 then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, false) on conflict do nothing; end if;
  end loop;
  at := 'drawers and safe';
  -- plain inserts with every guard on, as the screens' own functions write them: the main safe first, then the drawers under it
  for i in reverse 4..1 loop
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts a where a.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'DAY dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
      values (regs[i], 'DAY dry-run (rollback) ' || regs[i], 0, who[4], case when i = 4 then 'main' else 'collection' end, acct, who[i], case when i < 4 then regs[4] end, br);
  end loop;
  if (select count(*) from clinic_finance.registers r where r.id = any(regs) and r.branch_id = br and (r.treasury_kind = 'main') = (r.id = regs[4])) <> 4 then raise exception 'the throwaway safe and drawers were not created in the throwaway branch'; end if;

  perform set_config('day.regs', array_to_string(regs, ','), true);
  at := '01 open';
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', regs[1]), t); w := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', regs[1]), t);
  j := jsonb_build_array(v, w, pg_temp.rpc(who[2], shift_, 'open', jsonb_build_object('register_id', regs[2]), gen_random_uuid()), pg_temp.rpc(who[3], shift_, 'open', jsonb_build_object('register_id', regs[3]), gen_random_uuid()),
    pg_temp.rpc(who[4], main_open, 'open', jsonb_build_object('id', regs[4]), gen_random_uuid()));
  select max(id::text) filter (where register_id = regs[1])::uuid, max(id::text) filter (where register_id = regs[2])::uuid, max(id::text) filter (where register_id = regs[3])::uuid, max(id::text) filter (where register_id = regs[4])::uuid, count(*)
    into s1, s2, s3, m1, n from clinic_finance.shifts where register_id = any(regs);
  bad := pg_temp.books(regs, '{0,0,0,0}', '{0,0,0,0}');
  res := res || jsonb_build_array(jsonb_build_array('01 three drawers and the safe open empty; the same press twice opens one shift', n = 4 and bad = '' and v = w, bad || case when n <> 4 then ' ' || j::text else '' end));
  if n <> 4 then raise exception 'the shifts did not open'; end if;

  at := '02 collect';
  perform clinic_reception.sync_native_links(ws);
  select id into rs from clinic_reception.shifts where finance_shift_id = s1; select id into rs3 from clinic_reception.shifts where finance_shift_id = s3;
  select * into p1 from pg_temp.visit(ws, who[1], 300, 1);
  v := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', p1.pt, 'invoice_id', p1.inv, 'method', 'cash', 'amount', '300', 'reference', 'DAY-' || left(t::text, 8), 'shift_id', rs), t, ws);
  perform pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', p1.pt, 'invoice_id', p1.inv, 'method', 'cash', 'amount', '300', 'reference', 'DAY-' || left(t::text, 8), 'shift_id', rs), t, ws);
  select count(*) into n from clinic_reception.payments where patient_id = p1.pt; bad := pg_temp.books(regs, '{300,0,0,0}', '{300,0,0,0}');
  res := res || jsonb_build_array(jsonb_build_array('02 «حصّل» 300: one receipt, the invoice paid, the drawer has it (pressed twice)', n = 1 and clinic_reception.due(p1.inv) = 0 and bad = '', concat_ws(' ', v->>'error', bad)));
  if v ? 'error' then raise exception 'collect: %', v->>'error'; end if;

  at := '03 part hand-over'; t := gen_random_uuid();
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'amount', 100), t); w := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1, 'to_shift', s2, 'amount', 100), t);
  h := (v->>'id')::uuid; select count(*) into n from clinic_finance.peer_handovers where from_shift = s1;
  bad := pg_temp.books(regs, '{200,0,0,0}', '{300,0,0,0}');   -- on its way: out of the count at once, off the book at the receipt
  w := pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', h, 'counted', 100), gen_random_uuid()); perform pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', h, 'counted', 100), gen_random_uuid());
  bad := bad || pg_temp.books(regs, '{200,100,0,0}', '{200,100,0,0}');
  res := res || jsonb_build_array(jsonb_build_array('03 100 of it to a colleague, exact: received once (both pressed twice)', n = 1 and bad = '' and (select count(*) = 2 from clinic_finance.entries where source_id = h), concat_ws(' ', v->>'error', w->>'error', bad)));

  at := '04 surplus without a reason';
  v := pg_temp.rpc(who[1], safe, 'end_shift', jsonb_build_object('shift_id', s1, 'counts', '{"200": 1, "50": 1}'::jsonb), gen_random_uuid());
  bad := pg_temp.books(regs, '{200,100,0,0}', '{200,100,0,0}');
  res := res || jsonb_build_array(jsonb_build_array('04 250 against 200 with no reason: refused, nothing half done', v->>'hint' = 'over_book' and bad = '' and not exists (select 1 from clinic_finance.treasury_transfers where from_shift = s1), concat_ws(' ', coalesce(v->>'error', 'accepted'), bad)));

  at := '05 surplus with its reason'; t := gen_random_uuid(); j := jsonb_build_object('shift_id', s1, 'counts', '{"200": 1, "50": 1}'::jsonb, 'note', 'خمسين زيادة لقيتها في الدرج');
  v := pg_temp.rpc(who[1], safe, 'end_shift', j, t); perform pg_temp.rpc(who[1], safe, 'end_shift', j, t);
  select count(*), max(id::text)::uuid into n, h from clinic_finance.treasury_transfers where from_shift = s1;
  w := pg_temp.rpc(who[4], safe, 'transfer_review', jsonb_build_object('id', h, 'approve', true, 'counted', 250, 'note', 'عدّيت واستلمت'), gen_random_uuid());
  select max(id::text)::uuid, count(*) into k, n2 from clinic_finance.cash_cases where shift_id = s1;
  bad := pg_temp.books(regs, '{null,100,0,250}', '{-50,100,0,250}');
  res := res || jsonb_build_array(jsonb_build_array('05 with the reason it goes; the safe receives 250; the shift closes; one case of +50', n = 1 and n2 = 1 and bad = '' and (select difference = 50 from clinic_finance.cash_cases where id = k)
    and (select closed_at is not null and status <> 'open' from clinic_finance.shifts where id = s1), concat_ws(' ', v->>'error', w->>'error', bad, n || ' hand-over, ' || n2 || ' case, ' || (select 'difference ' || difference from clinic_finance.cash_cases where id = k), (select 'shift ' || status from clinic_finance.shifts where id = s1))));
  if k is null then raise exception 'no case after the surplus'; end if;

  at := '06 the next shift';
  v := pg_temp.rpc(who[1], shift_, 'open', jsonb_build_object('register_id', regs[1]), gen_random_uuid());
  select id into s1b from clinic_finance.shifts where register_id = regs[1] and status = 'open' and ended_at is null; perform clinic_reception.sync_native_links(ws);
  select * into p2 from pg_temp.visit(ws, who[1], 80, 2);
  w := pg_temp.rpc(who[1], desk, 'collect', jsonb_build_object('patient_id', p2.pt, 'invoice_id', p2.inv, 'method', 'cash', 'amount', '80', 'reference', 'DAY-' || left(t2::text, 8), 'shift_id', (select id from clinic_reception.shifts where finance_shift_id = s1b)), t2, ws);
  bad := pg_temp.books(regs, '{80,100,0,250}', '{30,100,0,250}');   -- the undecided 50 is on the OLD shift
  res := res || jsonb_build_array(jsonb_build_array('06 the next shift opens at 0 with the surplus undecided, collects 80, and may hand all 80', s1b is not null and bad = '' and clinic_finance.cash_limit(s1b) = 80, concat_ws(' ', v->>'error', w->>'error', bad, 'limit ' || clinic_finance.cash_limit(s1b))));
  v := pg_temp.rpc(who[1], peer, 'request', jsonb_build_object('from_shift', s1b, 'to_shift', s2, 'amount', 30), gen_random_uuid());
  w := pg_temp.rpc(who[2], peer, 'accept', jsonb_build_object('id', v->>'id', 'counted', 30), gen_random_uuid());
  bad := pg_temp.books(regs, '{50,130,0,250}', '{0,130,0,250}');
  res := res || jsonb_build_array(jsonb_build_array('07 it hands 30 to the colleague without a question', not v ? 'error' and not w ? 'error' and bad = '', concat_ws(' ', v->>'error', w->>'error', bad)));

  at := '08 decide'; c := pg_temp.inbox(who[5], k); t := gen_random_uuid(); j := jsonb_build_object('id', k, 'note', 'زيادة مش معروف صاحبها');
  v := pg_temp.rpc(who[5], decide, 'center', j, t);
  res := res || jsonb_build_array(jsonb_build_array('08 the case waits once for a decision; deciding it moves no money', c = 'decide' and not v ? 'error' and pg_temp.books(regs, '{50,130,0,250}', '{0,130,0,250}') = ''
    and (select status = 'decided' and settle_status = 'pending' from clinic_finance.cash_cases where id = k), concat_ws(' ', v->>'error', 'was: ' || c, 'todo now: ' || coalesce(clinic_finance.case_todo(k), 'none'))));
  v := pg_temp.rpc(who[5], decide, 'center', j, gen_random_uuid()); w := pg_temp.rpc(who[5], settle, 'review', jsonb_build_object('id', k, 'approve', true, 'note', 'موافق'), gen_random_uuid());
  res := res || jsonb_build_array(jsonb_build_array('09 a second decision is refused, and the one who decided cannot sign the settlement', v ? 'error' and w ? 'error', concat_ws(' / ', coalesce(v->>'error', 'accepted'), coalesce(w->>'error', 'accepted'))));

  at := '10 settle'; j := jsonb_build_object('id', k, 'approve', true, 'note', 'موافق على التسوية');
  v := pg_temp.rpc(who[6], settle, 'review', j, t2); perform pg_temp.rpc(who[6], settle, 'review', j, t2); w := pg_temp.rpc(who[6], settle, 'review', j, gen_random_uuid());
  select count(*) into n from clinic_finance.entries where source = 'cash_case_settlement' and source_id = k;
  bad := pg_temp.books(regs, '{50,130,0,250}', '{50,130,0,250}');   -- lands on the OLD shift: the open one keeps its 50
  res := res || jsonb_build_array(jsonb_build_array('10 settled by a second person: one entry (pressed three times), drawer = book, the open shift untouched', not v ? 'error' and w ? 'error' and n = 1 and bad = '', concat_ws(' ', v->>'error', bad, n || ' entries')));
  c := concat_ws(',', pg_temp.inbox(who[5], k), pg_temp.inbox(who[4], k));
  res := res || jsonb_build_array(jsonb_build_array('11 the decided case does not come back, for the owner or the manager', c = 'none,none' and clinic_finance.case_todo(k) is null, c));

  at := '12 end of the next shift';
  v := pg_temp.rpc(who[1], safe, 'end_shift', jsonb_build_object('shift_id', s1b, 'counts', '{"50": 1}'::jsonb), gen_random_uuid());
  w := pg_temp.rpc(who[4], safe, 'transfer_review', jsonb_build_object('id', (select id from clinic_finance.treasury_transfers where from_shift = s1b), 'approve', true, 'counted', 50, 'note', 'عدّيت واستلمت'), gen_random_uuid());
  bad := pg_temp.books(regs, '{null,130,0,300}', '{0,130,0,300}');
  res := res || jsonb_build_array(jsonb_build_array('12 it hands over its exact 50: received, closed, no case, no reason asked', bad = '' and not exists (select 1 from clinic_finance.cash_cases where shift_id = s1b) and (select status = 'reviewed' from clinic_finance.shifts where id = s1b),
    concat_ws(' ', v->>'error', w->>'error', bad)));

  at := '13 the safe, a late entry'; t := gen_random_uuid();
  v := pg_temp.rpc(who[4], main_count, 'جرد الخزينة', '{"200": 1, "50": 1, "20": 2}', t); w := pg_temp.rpc(who[4], main_count, 'جرد الخزينة', '{"200": 1, "50": 1, "20": 2}', t);   -- closes and opens again, pressed twice
  select max(id::text)::uuid, count(*) into k2, n from clinic_finance.cash_cases where shift_id = m1; select id into m2 from clinic_finance.shifts where register_id = regs[4] and status = 'open';
  c := concat_ws(' ', v->>'error', w->>'error', (select 'case ' || difference from clinic_finance.cash_cases where id = k2));
  if k2 is null or m2 is null then raise exception 'the safe was not counted 10 short and opened again: %', c; end if;
  v := pg_temp.rpc(who[5], decide, 'center', jsonb_build_object('id', k2, 'note', 'عجز بسيط على المركز'), gen_random_uuid());
  w := pg_temp.rpc(who[6], settle, 'review', jsonb_build_object('id', k2, 'approve', true, 'note', 'موافق على التسوية'), gen_random_uuid());
  bad := pg_temp.books(regs, '{null,130,0,290}', '{0,130,0,290}');
  res := res || jsonb_build_array(jsonb_build_array('13 the safe counts 10 short (one case); the settlement lands late on the closed shift and the open one expects the live book', n = 1 and bad = '' and not v ? 'error' and not w ? 'error'
    and (select difference = -10 from clinic_finance.cash_cases where id = k2) and pg_temp.inbox(who[5], k2) = 'none', concat_ws(' ', c, v->>'error', w->>'error', bad)));
  n := 0;
  begin insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('dry_run', gen_random_uuid(), 'dry-run', s1, who[1]); exception when others then n := 1; c := sqlerrm; end;
  res := res || jsonb_build_array(jsonb_build_array('14 any other late entry on an ended drawer shift is refused', n = 1 and c like '%انتهت الوردية%', case when n = 1 then c else 'accepted' end));

  at := '15 a colleague''s open shift';
  select * into p3 from pg_temp.visit(ws, who[2], 60, 3);
  v := pg_temp.rpc(who[2], mate, 'request', jsonb_build_object('visit_id', p3.vi, 'shift_id', rs3, 'amount', 60), gen_random_uuid(), ws);
  w := pg_temp.rpc(who[3], mate, 'confirm', jsonb_build_object('id', v->>'id'), gen_random_uuid(), ws); perform pg_temp.rpc(who[3], mate, 'confirm', jsonb_build_object('id', v->>'id'), gen_random_uuid(), ws);
  select count(*) into n from clinic_reception.payments where patient_id = p3.pt; bad := pg_temp.books(regs, '{null,130,60,290}', '{0,130,60,290}');
  res := res || jsonb_build_array(jsonb_build_array('15 60 given to a colleague whose shift is open: on HER drawer once, nothing on mine', n = 1 and bad = '', concat_ws(' ', v->>'error', w->>'error', bad)));

  at := '16 a colleague''s closed shift';
  v := pg_temp.rpc(who[3], safe, 'end_shift', jsonb_build_object('shift_id', s3, 'counts', '{"200": 1, "50": 1, "10": 1}'::jsonb, 'note', 'فلوس لسه ما اتسجلتش'), gen_random_uuid());
  w := pg_temp.rpc(who[4], safe, 'transfer_review', jsonb_build_object('id', (select id from clinic_finance.treasury_transfers where from_shift = s3), 'approve', true, 'counted', 260, 'note', 'عدّيت واستلمت'), gen_random_uuid());
  select id into k3 from clinic_finance.cash_cases where shift_id = s3; perform clinic_reception.sync_native_links(ws); c := concat_ws(' ', v->>'error', w->>'error');
  select * into p4 from pg_temp.visit(ws, who[2], 200, 4);
  v := pg_temp.rpc(who[2], mate, 'request', jsonb_build_object('visit_id', p4.vi, 'shift_id', rs3, 'amount', 200), gen_random_uuid(), ws); q := (v->>'id')::uuid;
  w := pg_temp.rpc(who[3], mate, 'confirm', jsonb_build_object('id', q), gen_random_uuid(), ws);
  bad := pg_temp.books(regs, '{null,130,null,550}', '{0,130,-200,550}');
  res := res || jsonb_build_array(jsonb_build_array('16 200 unrecorded cash went with her closed shift (case +200); her «أيوه» posts nothing, it goes to the accounts', bad = '' and w->>'status' = 'confirmed_closed' and (select difference = 200 from clinic_finance.cash_cases where id = k3),
    concat_ws(' ', c, v->>'error', w->>'error', bad, 'case ' || coalesce((select difference::text from clinic_finance.cash_cases where id = k3), 'none'))));
  v := pg_temp.rpc(who[4], mate, 'decide', jsonb_build_object('id', q, 'approve', true), gen_random_uuid(), ws);
  if settle_on then
    w := pg_temp.rpc(who[4], mate, 'decide', jsonb_build_object('id', q, 'approve', true), gen_random_uuid(), ws); select count(*) into n from clinic_reception.payments where patient_id = p4.pt;
    bad := pg_temp.books(regs, '{null,130,null,550}', '{0,130,0,550}');
    res := res || jsonb_build_array(jsonb_build_array('17 «سوّيها»: the patient is paid once on her shift, her drawer back to 0, nothing left to take as a surplus', v->>'status' = 'settled' and w ? 'error' and n = 1 and bad = '' and clinic_reception.due(p4.inv) = 0
      and clinic_finance.case_settle_amount(k3) = 0, concat_ws(' ', v->>'error', bad)));
  else
    bad := pg_temp.books(regs, '{null,130,null,550}', '{0,130,-200,550}');
    res := res || jsonb_build_array(jsonb_build_array('17 «سوّيها» is NOT INSTALLED yet (20261223237000): refused, nothing moved', v ? 'error' and bad = '', concat_ws(' ', v->>'error', bad)));
  end if;

  at := '18 end of the day';
  v := pg_temp.rpc(who[2], safe, 'end_shift', jsonb_build_object('shift_id', s2, 'counts', '{"100": 1, "20": 1, "10": 1}'::jsonb), gen_random_uuid());
  w := pg_temp.rpc(who[4], safe, 'transfer_review', jsonb_build_object('id', (select id from clinic_finance.treasury_transfers where from_shift = s2), 'approve', true, 'counted', 130, 'note', 'عدّيت واستلمت'), gen_random_uuid());
  c := concat_ws(' ', v->>'error', w->>'error');
  v := pg_temp.rpc(who[4], main_close, 'عدّ آخر اليوم', jsonb_build_object('id', m2, 'counts', '{"200": 3, "50": 1, "20": 1, "10": 1}'::jsonb), gen_random_uuid());
  bad := pg_temp.books(regs, array[null, null, null, null]::numeric[], array[0, 0, case when settle_on then 0 else -200 end, 680]);
  select count(*) into n from clinic_finance.cash_cases cc join clinic_finance.shifts s on s.id = cc.shift_id where s.register_id = any(regs);
  res := res || jsonb_build_array(jsonb_build_array('18 every drawer empty, the safe counts exactly 680 = its book; three cases in the whole day, each once', bad = '' and n = 3 and not v ? 'error', concat_ws(' ', c, v->>'error', bad, n || ' cases')));
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id join clinic_finance.shifts s on s.id = e.shift_id where s.register_id = any(regs) group by e.id having sum(l.debit) <> sum(l.credit)) b;
  select count(*) into n2 from (select e.source, e.source_id from clinic_finance.entries e join clinic_finance.shifts s on s.id = e.shift_id where s.register_id = any(regs) group by 1, 2 having count(*) > 1) b;
  select concat_ws('/', coalesce(sum(l.credit - l.debit) filter (where l.account = '4119'), 0), coalesce(sum(l.debit - l.credit) filter (where l.account = '5227'), 0), coalesce(sum(l.debit - l.credit) filter (where l.account = '1119'), 0)) into c
    from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.shifts s on s.id = e.shift_id where s.register_id = any(regs);
  res := res || jsonb_build_array(jsonb_build_array('19 every entry balances, none twice; surplus 50, shortage 10, nothing left on its way; nothing written outside the throwaway drawers', n = 0 and n2 = 0
    and (string_to_array(c, '/')::numeric[]) = array[50, 10, 0]::numeric[] and pg_temp.outside(regs, who) = 0, c || ' / outside ' || pg_temp.outside(regs, who) || ' / took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s'));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select a->>0, coalesce((a->>1)::boolean, false), a->>2 from jsonb_array_elements(res) with ordinality b(a, o) order by o;
end $$;
select step, ok, detail from _r order by n;
rollback;
