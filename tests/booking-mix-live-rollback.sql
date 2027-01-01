-- LIVE dry-run of 20261224250000_booking_mix — ONE transaction ending in ROLLBACK: nothing is kept, no message leaves. As postgres.
-- ONLY AFTER CLOSING: the review table points at bookings and staff, so writes to those wait until the rollback (some seconds).
-- THROWAWAY rows only: three staff (@invalid.test), one patient, a doctor, two services, entities with a contract. The same scenes run four times — before the
-- file, with it OFF, with refuse, with warn — each through the RPC the screen calls and each undone right after, so every answer can be compared.
-- Real rows are only read: the INFO rows are counts per rule, no names, no amounts.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '90s';
create temp table bm_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table bm_ctx(k text primary key, v text) on commit drop;
create temp table bm_res(phase text, scene text, door text, r jsonb, primary key (phase, scene)) on commit drop;
create temp table bm_defs on commit drop as select p.oid, p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname in ('clinic_reception', 'public', 'ro_inner') and p.prokind = 'f';
create temp table bm_real on commit drop as select count(*) c, coalesce(sum(hashtext(a::text)::bigint), 0) h from clinic_reception.appointments a;
create function pg_temp.g(k text) returns text language sql as $f$ select v from bm_ctx where bm_ctx.k = $1 $f$;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into bm_out values (n, what, coalesce(good, false), left(more, 400)) $f$;
create function pg_temp.rpc(p_who text, p_sql text, p jsonb) returns jsonb language plpgsql as $f$
declare u text; v jsonb; home text := current_user; h text; begin
  select user_id::text into u from public.admins where id = pg_temp.g(p_who)::uuid;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p; exception when others then get stacked diagnostics h = pg_exception_hint; v := jsonb_build_object('error', sqlerrm, 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.cmd(p_action text, p jsonb) returns jsonb language sql as $f$
  select pg_temp.rpc('desk', format('select public.clinic_reception_command(%L, %L, $1, gen_random_uuid())', pg_temp.g('ws'), p_action), p) $f$;
-- what the reception form sends for a new booking: m = minutes after the first free hour, x = source, payer, discount …
create function pg_temp.form(m int, x jsonb) returns jsonb language sql as $f$
  select jsonb_build_object('patient_id', pg_temp.g('pt'), 'provider_id', pg_temp.g('prov'), 'service_id', pg_temp.g('svc'), 'starts_at', pg_temp.g('t0')::timestamptz + m * interval '1 minute', 'payer_kind', 'cash',
    'same_day_ok', true, 'confirm_duplicate', true) || x $f$;
create function pg_temp.pay(way text, no text default null) returns jsonb language sql as $f$ select case way
  when 'letter' then jsonb_build_object('payer_kind', 'contract', 'payer_mode', 'letter', 'payer_entity_id', pg_temp.g('ins'), 'payer_doc_no', coalesce(no, 'BM-1'), 'payer_total', '500', 'payer_claim', '250', 'payer_valid_until', current_date + 200)
  when 'coupon' then jsonb_build_object('payer_kind', 'contract', 'payer_mode', 'coupon', 'payer_entity_id', pg_temp.g('ins'), 'payer_doc_no', coalesce(no, 'BM-C'), 'payer_claim', '100', 'service_id', pg_temp.g('cons'))
  when 'union' then jsonb_build_object('payer_kind', 'union', 'payer_mode', 'direct', 'payer_entity_id', pg_temp.g('uni'), 'payer_member_no', 'M-12', 'payer_member_until', current_date + 200)
  when 'card' then jsonb_build_object('payer_kind', 'union', 'payer_mode', 'card', 'payer_entity_id', pg_temp.g('card'), 'payer_member_no', 'M-13', 'payer_member_until', current_date + 200)
  when 'special' then jsonb_build_object('discount_kind', 'special', 'discount_reason', 'تجربة خصم', 'discount_percent', '10')
  when 'shamel' then jsonb_build_object('discount_kind', 'vezeeta', 'discount_proof_text', 'New Shamel booking Tgrba ' || pg_temp.g('phone') || ' Hadayek branch') end $f$;
-- an old booking as it would stand today, written past every door (no command ran): x = columns
create function pg_temp.old(m int, x jsonb, p_status text default 'booked') returns uuid language plpgsql as $f$
declare a uuid; vi uuid; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by, created_at, source, quantity)
    values (pg_temp.g('ws')::uuid, pg_temp.g('pt')::uuid, pg_temp.g('prov')::uuid, pg_temp.g('svc')::uuid, pg_temp.g('t0')::timestamptz + m * interval '1 minute', pg_temp.g('t0')::timestamptz + (m + 15) * interval '1 minute',
            'booked', pg_temp.g('desk')::uuid, now() - interval '2 days', coalesce(x->>'source', 'phone'), coalesce((x->>'quantity')::int, 1)) returning id into a;
  if x->>'pay' is not null then
    update clinic_reception.appointments set payer_kind = case when x->>'pay' = 'letter' then 'contract' else 'union' end, payer_mode = case x->>'pay' when 'union' then 'direct' else x->>'pay' end, payer_entity_id = pg_temp.g(case x->>'pay' when 'letter' then 'ins' when 'union' then 'uni' else 'card' end)::uuid,
      payer_contract_id = case when x->>'pay' = 'letter' then pg_temp.g('con')::uuid end, payer_entity_name = 'تجربة', payer_coverage_percent = case when x->>'pay' = 'letter' then 50 end, payer_note = x->>'note' where id = a;
    if x->>'pay' = 'letter' then insert into clinic_reception.entity_letters(workspace_id, entity_id, contract_id, mode, doc_no, doc_key, valid_until, total, claim, patient_id, appointment_id, service_id, created_by)
      values (pg_temp.g('ws')::uuid, pg_temp.g('ins')::uuid, pg_temp.g('con')::uuid, 'letter', 'BM-OLD-' || m, 'BMOLD' || m, current_date + 200, 500, 250, pg_temp.g('pt')::uuid, a, pg_temp.g('svc')::uuid, pg_temp.g('desk')::uuid); end if;
  end if;
  if x->>'disc' is not null then update clinic_reception.appointments set discount_kind = 'special', discount_percent = 10, discount_reason = 'تجربة خصم' where id = a; end if;
  if p_status = 'arrived' then
    update clinic_reception.appointments set status = 'arrived', arrived_at = now() where id = a;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (pg_temp.g('ws')::uuid, a, pg_temp.g('pt')::uuid, 'open', pg_temp.g('desk')::uuid) returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      select pg_temp.g('ws')::uuid, vi, s.id, pg_temp.g('prov')::uuid, s.price, jsonb_build_object('code', s.code, 'name', s.name, 'department', s.department, 'bom', '[]'::jsonb), 'ordered', pg_temp.g('desk')::uuid from clinic_reception.services s where s.id = pg_temp.g('svc')::uuid;
  end if;
  return a; end $f$;
create function pg_temp.ord(a uuid) returns uuid language sql as $f$ select o.id from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where v.appointment_id = a limit 1 $f$;
-- the edit form: the booking's own values + the change
create function pg_temp.edit(a uuid, m int, x jsonb) returns jsonb language plpgsql as $f$ begin
  return pg_temp.cmd('reschedule', pg_temp.form(m, jsonb_build_object('id', a, 'source', (select source from clinic_reception.appointments where id = a)) || x)); end $f$;
create function pg_temp.scene(k text) returns jsonb language plpgsql as $f$
declare a uuid; b uuid; r jsonb; r2 jsonb; ws text := pg_temp.g('ws'); fix text := format('select public.clinic_reception_source_fix(%L, ''request'', $1)', pg_temp.g('ws')); st jsonb; begin
  case k
  when 'book_platform_cash' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "vezeeta"}')); a := (r->>'id')::uuid;
  when 'book_shamel' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "vezeeta"}' || pg_temp.pay('shamel'))); a := (r->>'id')::uuid;
  when 'book_entity' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "phone"}' || pg_temp.pay('letter'))); a := (r->>'id')::uuid;
  when 'book_union_source' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "syndicate"}' || pg_temp.pay('union'))); a := (r->>'id')::uuid;
  when 'X_book_platform_letter' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "akshef"}' || pg_temp.pay('letter'))); a := (r->>'id')::uuid;
  when 'X_walk_in_platform_union' then r := pg_temp.cmd('walk_in', (pg_temp.form(0, '{"source": "clinidu"}' || pg_temp.pay('union'))) - 'starts_at'); a := (r->>'id')::uuid;
  when 'X_book_platform_card' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "kafaret"}' || pg_temp.pay('card'))); a := (r->>'id')::uuid;
  when 'X_book_platform_discount' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "vezeeta"}' || pg_temp.pay('special'))); a := (r->>'id')::uuid;
  when 'X_book_shamel_other_source' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "facebook"}' || pg_temp.pay('shamel'))); a := (r->>'id')::uuid;
  when 'X_book_union_source_cash' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "syndicate"}')); a := (r->>'id')::uuid;
  when 'X_edit_source' then a := pg_temp.old(0, '{"pay": "union"}'); r := pg_temp.edit(a, 60, '{"source": "vezeeta"}' || pg_temp.pay('union'));
  when 'X_edit_payer' then a := pg_temp.old(0, '{"source": "vezeeta"}'); r := pg_temp.edit(a, 60, pg_temp.pay('letter'));
  when 'X_edit_discount' then a := pg_temp.old(0, '{"source": "akshef"}'); r := pg_temp.edit(a, 60, pg_temp.pay('special'));
  when 'old_mix_moves' then a := pg_temp.old(0, '{"source": "akshef", "disc": "special"}'); r := pg_temp.edit(a, 60, pg_temp.pay('special'));
  when 'X_old_mix_new_source' then a := pg_temp.old(0, '{"source": "akshef", "disc": "special"}'); r := pg_temp.edit(a, 60, '{"source": "clinidu"}' || pg_temp.pay('special'));
  when 'note_kept' then a := pg_temp.old(0, '{"source": "vezeeta"}'); r := pg_temp.edit(a, 60, '{"source": "phone"}' || pg_temp.pay('letter'));
    r2 := pg_temp.cmd('set_payer', jsonb_build_object('id', a) || pg_temp.pay('letter', 'BM-2')); r := r || jsonb_build_object('again', r2 ? 'error');
  when 'X_set_payer' then a := pg_temp.old(0, '{"source": "kafaret"}'); r := pg_temp.cmd('set_payer', jsonb_build_object('id', a) || pg_temp.pay('letter'));
  when 'X_booking_discount' then a := pg_temp.old(0, '{"source": "clinidu"}'); r := pg_temp.cmd('booking_discount', jsonb_build_object('id', a) || pg_temp.pay('special'));
  when 'X_attribution' then a := pg_temp.old(0, '{"pay": "union"}'); r := pg_temp.cmd('attribution', jsonb_build_object('appointment_id', a, 'source', 'akshef', 'evidence', 'patient', 'notes', ''));
  when 'X_order_payer' then a := pg_temp.old(0, '{"source": "vezeeta"}', 'arrived'); r := pg_temp.cmd('order_payer', jsonb_build_object('order_id', pg_temp.ord(a)) || pg_temp.pay('letter'));
  when 'X_order_discount' then a := pg_temp.old(0, '{"source": "vezeeta"}', 'arrived'); r := pg_temp.cmd('order_discount', jsonb_build_object('order_id', pg_temp.ord(a)) || pg_temp.pay('special'));
  when 'X_discount_request' then a := pg_temp.old(0, '{"source": "vezeeta"}', 'arrived'); r := pg_temp.cmd('discount', jsonb_build_object('id', pg_temp.ord(a), 'percent', '10', 'reason', 'تجربة خصم'));
  when 'discount_request_other' then a := pg_temp.old(0, '{"source": "phone"}', 'arrived'); r := pg_temp.cmd('discount', jsonb_build_object('id', pg_temp.ord(a), 'percent', '10', 'reason', 'تجربة خصم'));
  when 'X_source_fix' then a := pg_temp.old(0, '{"pay": "union"}', 'arrived'); r := pg_temp.rpc('boss', fix, jsonb_build_object('appointment_id', a, 'source', 'vezeeta', 'reason', 'تجربة تصحيح'));
  when 'source_fix_fine' then a := pg_temp.old(0, '{"pay": "union"}', 'arrived'); r := pg_temp.rpc('boss', fix, jsonb_build_object('appointment_id', a, 'source', 'syndicate', 'reason', 'تجربة تصحيح'));
  when 'X_source_fix_approve' then a := pg_temp.old(0, '{"pay": "union"}', 'arrived');   -- asked before the setting was on
    insert into clinic_reception.source_fixes(workspace_id, appointment_id, visit_id, old_source, new_source, reason, requested_by) select ws::uuid, a, v.id, 'phone', 'akshef', 'تجربة تصحيح', pg_temp.g('boss')::uuid from clinic_reception.visits v where v.appointment_id = a;
    r := pg_temp.rpc('root', format('select public.clinic_reception_source_fix(%L, ''approve'', $1)', ws), jsonb_build_object('id', (select id from clinic_reception.source_fixes where appointment_id = a)));
  when 'X_source_fix_direct' then a := pg_temp.old(0, '{"pay": "union"}', 'arrived');   -- the desk's own open shift
    insert into clinic_reception.registers(workspace_id, name, direction) values (ws::uuid, 'تجربة خلط (rollback)', 'receive') returning id into b;
    insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, opened_at) values (ws::uuid, b, pg_temp.g('desk')::uuid, now() - interval '1 hour');
    r := pg_temp.rpc('desk', fix, jsonb_build_object('appointment_id', a, 'source', 'vezeeta', 'reason', 'تجربة تصحيح'));
  when 'X_correction_file' then a := pg_temp.old(0, '{"pay": "union"}', 'arrived');
    r := pg_temp.rpc('desk', 'select public.clinic_finance_corrections(''report'', $1, gen_random_uuid())', jsonb_build_object('workspace_id', ws, 'appointment_id', a, 'kind', 'source', 'description', 'تجربة بلاغ مصدر'));
    r := pg_temp.rpc('boss', 'select public.clinic_finance_corrections(''prepare'', $1, gen_random_uuid())', jsonb_build_object('workspace_id', ws, 'id', r->>'id', 'correction', 'source_fix', 'source', 'vezeeta', 'reason', 'تجربة تصحيح'));
  when 'X_ad_code' then a := pg_temp.old(0, '{"source": "phone", "disc": "special"}'); update clinic_reception.appointments set discount_kind = 'vezeeta', discount_percent = 40, discount_proof_text = 'New Shamel booking proof text' where id = a;
    r := pg_temp.rpc('desk', 'select clinic_reception.ad_code_apply((select $1->>''ws'')::uuid, ($1->>''a'')::uuid, ''BM-CODE'', ''none'', ''تجربة'', true, false, true)', jsonb_build_object('ws', ws, 'a', a));
  when 'X_quantity_book' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "phone", "quantity": "3"}' || pg_temp.pay('letter'))); a := (r->>'id')::uuid;
  when 'X_quantity_coupon' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "phone", "quantity": "2"}' || pg_temp.pay('coupon'))); a := (r->>'id')::uuid;
  when 'X_quantity_edit' then a := pg_temp.old(0, '{"pay": "letter"}'); r := pg_temp.edit(a, 60, '{"quantity": "2"}' || pg_temp.pay('letter'));
  when 'X_quantity_payer' then a := pg_temp.old(0, '{"quantity": 3}'); r := pg_temp.cmd('set_payer', jsonb_build_object('id', a) || pg_temp.pay('letter'));
  when 'quantity_old_moves' then a := pg_temp.old(0, '{"pay": "letter", "quantity": 3}'); r := pg_temp.edit(a, 60, '{"quantity": "3"}' || pg_temp.pay('letter'));
  when 'quantity_to_one' then a := pg_temp.old(0, '{"pay": "letter", "quantity": 3}'); r := pg_temp.edit(a, 60, '{"quantity": "1"}' || pg_temp.pay('letter'));
  when 'quantity_cash' then r := pg_temp.cmd('book', pg_temp.form(0, '{"source": "phone", "quantity": "3"}')); a := (r->>'id')::uuid;
  when 'old_mix_arrives' then a := pg_temp.old(0, '{"source": "akshef", "disc": "special"}'); r := pg_temp.cmd('arrive', jsonb_build_object('id', a));
  when 'I_import' then r := pg_temp.rpc('desk', 'select public.bm_probe_import($1)', jsonb_build_object('ws', ws, 'p', pg_temp.form(0, '{"source": "vezeeta", "quantity": "2"}' || pg_temp.pay('letter')))); a := (r->>'id')::uuid;
  when 'I_masa' then a := pg_temp.old(0, '{"source": "unknown", "pay": "union"}');
    insert into clinic_reception.masa_doctor_links(masa_doctor_id, workspace_id, masa_name) values (990077, ws::uuid, 'تجربة');
    insert into clinic_reception.masa_bookings(official_booking_id, workspace_id, masa_doctor_id, starts_at, ends_at, source_kind) values ('bm-dry-run', ws::uuid, 990077, now(), now() + interval '1 hour', 'vezeeta');
    insert into clinic_reception.external_bookings(source, external_id, official_booking_id, day, appointment_id, state) values ('masa', 'bm-dry-run', 'bm-dry-run', current_date, a, 'booked')
      on conflict (source, external_id) do update set appointment_id = excluded.appointment_id;
    r := jsonb_build_object('source', (select source from clinic_reception.appointments where id = a));
  when 'I_message' then a := pg_temp.old(0, '{"source": "unknown", "pay": "union"}');
    insert into public.vezeeta_sms(msg_key, sender, body, source, kind, parsed) values (repeat('0', 64), 'BM', 'New booking dry-run', 'vezeeta', 'booking', '{}') returning id into b;
    update public.vezeeta_sms set match_state = 'pending', status = 'new', parsed = jsonb_build_object('kind', 'booking', 'phone', clinic_reception.bsms_phone(pg_temp.g('phone')), 'day', (pg_temp.g('t0')::timestamptz at time zone 'Africa/Cairo')::date) where id = b;
    r := jsonb_build_object('matched', clinic_reception.bsms_match(b), 'source', (select source from clinic_reception.appointments where id = a));
  end case;
  select jsonb_build_object('source', x.source, 'kind', x.payer_kind, 'mode', x.payer_mode, 'discount', x.discount_kind, 'quantity', x.quantity, 'status', x.status, 'note', x.payer_note) into st from clinic_reception.appointments x where x.id = a;
  if st is not null and to_regclass('clinic_reception.booking_mix_reviews') is not null then execute 'select $1 || jsonb_build_object(''review'', (select jsonb_agg(w.rule order by w.rule) from clinic_reception.booking_mix_reviews w where w.appointment_id = $2))' into st using st, a; end if;
  return jsonb_build_object('answer', r, 'booking', st);
end $f$;
-- every scene of a phase, each undone right after it answered; ids, times and the like are blanked so that two phases can be compared
create function pg_temp.play(p_phase text) returns void language plpgsql as $f$
declare k text; m text; begin
  foreach k in array array['book_platform_cash', 'book_shamel', 'book_entity', 'book_union_source', 'X_book_platform_letter', 'X_walk_in_platform_union', 'X_book_platform_card', 'X_book_platform_discount', 'X_book_shamel_other_source',
      'X_book_union_source_cash', 'X_edit_source', 'X_edit_payer', 'X_edit_discount', 'old_mix_moves', 'X_old_mix_new_source', 'note_kept', 'X_set_payer', 'X_booking_discount', 'X_attribution', 'X_order_payer', 'X_order_discount', 'X_discount_request',
      'discount_request_other', 'X_source_fix', 'source_fix_fine', 'X_source_fix_approve', 'X_source_fix_direct', 'X_correction_file', 'X_ad_code', 'X_quantity_book', 'X_quantity_coupon', 'X_quantity_edit', 'X_quantity_payer', 'quantity_old_moves', 'quantity_to_one', 'quantity_cash',
      'old_mix_arrives', 'I_import', 'I_masa', 'I_message'] loop
    begin
      raise exception using errcode = 'BMOUT', message = pg_temp.scene(k)::text;
    exception when sqlstate 'BMOUT' then get stacked diagnostics m = message_text;
      when others then m := jsonb_build_object('answer', jsonb_build_object('error', 'SCENE ' || sqlerrm))::text; end;
    insert into bm_res(phase, scene, r) values (p_phase, k, regexp_replace(regexp_replace(m, '[0-9a-f]{8}-[0-9a-f-]{27}', '#', 'g'), '\d{4}-\d\d-\d\dT[0-9:.+]+', '@', 'g')::jsonb);
  end loop;
end $f$;
do $pre$
declare w uuid; br uuid; t timestamptz; sfx text := left(gen_random_uuid()::text, 6); u uuid; i uuid; e uuid; c uuid; k text; ph text := '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); who uuid;
begin
  select id, branch_id into w, br from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  t := (((now() at time zone 'Africa/Cairo')::date + 20)::timestamp + interval '10 hours') at time zone 'Africa/Cairo';
  insert into bm_ctx values ('ws', w), ('t0', t), ('phone', ph);
  foreach k in array array['desk:reception', 'boss:general_manager', 'root:super_admin'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'bm-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'bm-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k, split_part(k, ':', 2), true) returning id into i;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, i, array['view', 'book', 'execute', 'collect']);
    insert into bm_ctx values (split_part(k, ':', 1), i);
  end loop;
  who := pg_temp.g('desk')::uuid;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (w, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into i; insert into bm_ctx values ('prov', i);
  insert into clinic_reception.availability(workspace_id, provider_id, starts_at, ends_at) values (w, i, t - interval '1 hour', t + interval '10 hours'), (w, i, now() - interval '10 minutes', now() + interval '6 hours');
  insert into public.patients(full_name, phone, age, created_by) values ('مريض تجربة تراجع خلط', ph, 30, who) returning id into u;
  insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, created_by) values (w, u, 'ZZ-BM-' || sfx, 'تجربة — يتلغي', ph, who) returning id into i; insert into bm_ctx values ('pt', i);
  -- two services of the price catalogue, brought to the reception by its own sync, as a real one is
  foreach k in array array['svc:جلسة تجربة', 'cons:كشف تجربة'] loop
    insert into public.pricing_services(name, category, base_price, booking_enabled, booking_code, booking_department, booking_minutes, canonical_code)
      values (split_part(k, ':', 2) || ' ' || sfx, 'تجربة', 500, true, 'ZZ-BM-' || split_part(k, ':', 1), 'تجربة', 15, 'ZZ-BM-' || split_part(k, ':', 1)) returning id into u;
    perform clinic_reception.sync_catalog_scoped(w, array[u], '{}');
    insert into bm_ctx select split_part(k, ':', 1), x.id from clinic_reception.services x where x.workspace_id = w and x.pricing_service_id = u and x.active;
  end loop;
  insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('شركة تأمين تجربة ' || sfx, 'other', 'insurance', 'contracted') returning id into e; insert into bm_ctx values ('ins', e);
  insert into public.contracting_entity_contracts(entity_id, status, start_date) values (e, 'active', current_date - 6) returning id into c; insert into bm_ctx values ('con', c);
  insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('نقابة تجربة ' || sfx, 'union', 'unions', 'direct_discount') returning id into e; insert into bm_ctx values ('uni', e);
  insert into clinic_reception.entity_discount_terms(entity_id, scope, percent, valid_from, status) values (e, 'all', 20, current_date - 6, 'active');
  insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('كارت تجربة ' || sfx, 'other', 'cash', 'discount_card') returning id into e; insert into bm_ctx values ('card', e);
  insert into clinic_reception.entity_discount_terms(entity_id, scope, percent, valid_from, status) values (e, 'all', 20, current_date - 6, 'active');
  -- a stand-in for an import (its name is not a reception screen's), and the open-shift check off: both go with the rollback
  create function public.bm_probe_import(p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $b$ begin return public.clinic_reception_command((p->>'ws')::uuid, 'book', p->'p', gen_random_uuid()); end $b$;
  grant execute on function public.bm_probe_import(jsonb) to authenticated;
  grant usage on schema clinic_reception to authenticated; grant execute on function clinic_reception.ad_code_apply(uuid, uuid, text, text, text, boolean, boolean, boolean) to authenticated;
  perform set_config('clinic_reception.performer_exec', w::text, true);
end $pre$;
do $do$ begin perform pg_temp.play('before'); end $do$;
-- >>> body >>>
set local lock_timeout = '3s';

do $$
declare f text;
begin
  if to_regclass('clinic_reception.booking_mix_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['public.clinic_reception_command(uuid,text,jsonb,uuid)', 'clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)',
      'clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', 'clinic_reception.ad_code_apply(uuid,uuid,text,text,text,boolean,boolean,boolean)',
      'clinic_reception.masa_apply_source(uuid,boolean)', 'clinic_reception.bsms_match(uuid)',
      'clinic_reception.source_fix_label(text)', 'clinic_reception.access(uuid,text)', 'public.ro_shape(text,jsonb)'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ tables
create table clinic_reception.booking_mix_settings(
  id boolean primary key default true check (id),
  mode text not null default 'off' check (mode in ('off', 'warn', 'refuse')),
  starts_on date,                                            -- changes made on or after this day
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (mode = 'off' or starts_on is not null)
);
insert into clinic_reception.booking_mix_settings default values;
create table clinic_reception.booking_mix_reviews(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id) on delete cascade,
  rule text not null,
  door text not null,
  source text,
  payer_type text,
  discount_kind text,
  by_staff boolean not null,
  actor_id uuid references public.admins(id),
  created_at timestamptz not null default now(),
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text,
  check ((reviewed_at is null) = (reviewed_by is null))
);
create unique index booking_mix_reviews_open on clinic_reception.booking_mix_reviews(appointment_id, rule) where reviewed_at is null;
create index booking_mix_reviews_list on clinic_reception.booking_mix_reviews(workspace_id, created_at) where reviewed_at is null;
create table clinic_reception.booking_mix_saved_defs(sig text primary key, def text not null, new_def text not null);
alter table clinic_reception.booking_mix_settings enable row level security;
alter table clinic_reception.booking_mix_reviews enable row level security;
alter table clinic_reception.booking_mix_saved_defs enable row level security;
revoke all on clinic_reception.booking_mix_settings, clinic_reception.booking_mix_reviews, clinic_reception.booking_mix_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the verdict
-- p_type: cash | contract | direct | card | package · p_etype: union | club | any (typed by name) | other. null = nothing wrong
create function clinic_reception.booking_mix_verdict(p_source text, p_type text, p_etype text, p_discount text) returns jsonb
language sql immutable set search_path = pg_catalog as $$
  select case when x.rule is null then null else jsonb_build_object('rule', x.rule, 'message', case x.rule
      when 'platform_entity' then '«' || x.name || '» مع الكاش بس — غيّر المصدر أو الصفة، واكتب في الملاحظة إنه جاي من ' || x.name
      when 'platform_package' then '«' || x.name || '» مع الكاش بس، والحجز ده باكج — غيّر المصدر، واكتب في الملاحظة إنه جاي من ' || x.name
      when 'platform_discount' then case when p_source = 'vezeeta' then 'المصدر «فيزيتا» مالوش خصم غير «فيزيتا شامل» — شيل الخصم أو غيّر المصدر'
                                         else 'المصدر «' || x.name || '» مالوش خصم تاني — شيل الخصم أو غيّر المصدر' end
      when 'shamel_source' then '«فيزيتا شامل» لما المصدر فيزيتا بس — غيّر المصدر أو شيل الخصم'
      when 'source_entity' then '«' || x.name || '» محتاج الجهة نفسها تبقى ' || x.name || ' — غيّر المصدر أو الصفة'
      else 'المصدر «' || x.name || '» خصمه من الجهة نفسها — مفيش خصم تاني معاه' end) end
    from (select clinic_reception.source_fix_label(p_source) as name, case
      when p_source in ('vezeeta', 'akshef', 'clinidu', 'kafaret') then case
        when p_type = 'package' then 'platform_package' when p_type <> 'cash' then 'platform_entity'
        when p_discount is not null and not (p_source = 'vezeeta' and p_discount = 'vezeeta') then 'platform_discount' end
      when p_discount = 'vezeeta' and coalesce(p_source, 'unknown') <> 'unknown' then 'shamel_source'
      when p_source = 'syndicate' and coalesce(p_etype, '') not in ('union', 'any') or p_source = 'club' and coalesce(p_etype, '') not in ('club', 'any') then 'source_entity'
      when p_source in ('syndicate', 'club') and p_discount is not null and p_discount not in ('entity', 'syndicate') then 'source_discount' end as rule) x $$;
revoke all on function clinic_reception.booking_mix_verdict(text, text, text, text) from public, anon, authenticated;

-- PART 2: letter / coupon for more than one — judged while the booking waits for the patient; after the arrival the line's own check stays as it is
create function clinic_reception.booking_letter_quantity_verdict(p_state jsonb) returns jsonb language sql immutable set search_path = pg_catalog as $$
  select case when p_state->>'status' = 'booked' and p_state->>'mode' in ('letter', 'coupon') and (p_state->>'quantity')::int <> 1
    then jsonb_build_object('rule', 'letter_quantity', 'message', 'الجواب / الكوبون لخدمة واحدة — خلي العدد 1') end $$;
revoke all on function clinic_reception.booking_letter_quantity_verdict(jsonb) from public, anon, authenticated;

-- what the booking is now
create function clinic_reception.booking_mix_state(p_appointment uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('source', coalesce(a.source, 'unknown'), 'type', t.type, 'discount', a.discount_kind, 'mode', a.payer_mode, 'quantity', a.quantity, 'status', a.status, 'etype', case
      when t.type in ('cash', 'direct') and a.payer_mode is null then case when a.payer_kind = 'union' then 'any' when a.discount_kind = 'syndicate' then case a.discount_org_type when 'syndicate' then 'union' when 'club' then 'club' end end
      when t.type = 'contract' and a.payer_entity_id is null then
        (select case when e.entity_type in ('union', 'club') then e.entity_type when e.category = 'unions' then 'union' else e.entity_type end
           from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id where c.id = a.payer_contract_id)
      when t.type in ('contract', 'direct') then (select e.entity_type from public.contracting_entities e where e.id = a.payer_entity_id) end)
    from clinic_reception.appointments a cross join lateral (select case when a.package_id is not null then 'package' when a.payer_mode in ('entity_cash', 'letter', 'coupon') or a.payer_kind = 'contract' then 'contract'
      when a.payer_mode = 'card' then 'card' when a.payer_mode = 'direct' or a.payer_kind = 'union' then 'direct' else 'cash' end as type) t where a.id = p_appointment $$;
revoke all on function clinic_reception.booking_mix_state(uuid) from public, anon, authenticated;

-- the setting as it applies today: null (off / not started), warn, refuse
create function clinic_reception.booking_mix_mode() returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select s.mode from clinic_reception.booking_mix_settings s where s.mode <> 'off' and s.starts_on <= (now() at time zone 'Africa/Cairo')::date $$;
revoke all on function clinic_reception.booking_mix_mode() from public, anon, authenticated;

-- one open row per booking and rule; it must never stop what it records
create function clinic_reception.booking_mix_record(p_appointment uuid, p_state jsonb, p_rule text, p_door text, p_staff boolean) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  insert into clinic_reception.booking_mix_reviews(workspace_id, appointment_id, rule, door, source, payer_type, discount_kind, by_staff, actor_id)
    select a.workspace_id, a.id, p_rule, p_door, p_state->>'source', p_state->>'type', p_state->>'discount', p_staff, public.my_admin_id() from clinic_reception.appointments a where a.id = p_appointment
    on conflict (appointment_id, rule) where reviewed_at is null do nothing;
exception when others then null;
end $$;
revoke all on function clinic_reception.booking_mix_record(uuid, jsonb, text, text, boolean) from public, anon, authenticated;

-- a source written by an import function itself (Masa, platform messages): recorded, never refused
create function clinic_reception.booking_mix_import(p_appointment uuid, p_door text) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare s jsonb; v jsonb;
begin
  if clinic_reception.booking_mix_mode() is null then return; end if;
  s := clinic_reception.booking_mix_state(p_appointment);
  v := clinic_reception.booking_mix_verdict(s->>'source', s->>'type', s->>'etype', s->>'discount');
  if v is not null then perform clinic_reception.booking_mix_record(p_appointment, s, v->>'rule', p_door, false); end if;
exception when others then null;
end $$;
revoke all on function clinic_reception.booking_mix_import(uuid, text) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the command: before and after
create function clinic_reception.booking_mix_before(p_workspace uuid, p_action text, p_payload jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare aid uuid; note text;
begin
  if p_action is null or p_action not in ('book', 'walk_in', 'overbook', 'reschedule', 'booking_discount', 'set_payer', 'attribution', 'lead_link', 'order_payer', 'order_discount', 'discount')
     or jsonb_typeof(p_payload) is distinct from 'object' or clinic_reception.booking_mix_mode() is null then return null; end if;
  if p_action in ('book', 'walk_in', 'overbook') then return '{}'::jsonb; end if;
  begin
    if p_action in ('order_payer', 'order_discount', 'discount') then
      select v.appointment_id into aid from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where o.id = nullif(case when p_action = 'discount' then p_payload->>'id' else p_payload->>'order_id' end, '')::uuid and o.workspace_id = p_workspace;
    else
      select a.id into aid from clinic_reception.appointments a where a.workspace_id = p_workspace
         and a.id = nullif(case when p_action in ('attribution', 'lead_link') then p_payload->>'appointment_id' else p_payload->>'id' end, '')::uuid;
    end if;
  exception when invalid_text_representation then return null; end;   -- the action itself says what is wrong
  if aid is null then return null; end if;
  select a.payer_note into note from clinic_reception.appointments a where a.id = aid;
  return jsonb_build_object('id', aid, 'state', clinic_reception.booking_mix_state(aid), 'from', substring(note from 'جاي من (فيزيتا|اكشف|كلينيدو|كفارة وسلامتك)'));
end $$;
revoke all on function clinic_reception.booking_mix_before(uuid, text, jsonb) from public, anon, authenticated;

-- is it a person at a reception screen? Any function on the call stack that is not one of the screens' own → an import, never refused
create function clinic_reception.booking_mix_by_staff(p_stack text) returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null or exists (select 1 from clinic_reception.auto_book_settings s where s.system_admin_id = me) then return false; end if;
  return not exists (select 1 from regexp_matches(coalesce(p_stack, ''), '(?:^|\n)(?:PL/pgSQL|SQL) function "?([A-Za-z0-9_.]+)', 'g') m
    where m[1] !~ '^(public\.|clinic_reception\.|ro_inner\.)?(clinic_reception_command|command_before_[a-z_]+|booking_mix_[a-z_]+|clinic_reception_journey_reschedule|clinic_reception_sandbox_command|clinic_reception_assistant|assistant_before_[a-z_]+|assistant_try|clinic_reception_follow_up|inline_code_block)$'
      and m[1] !~ '^pg_temp');
end $$;
revoke all on function clinic_reception.booking_mix_by_staff(text) from public, anon, authenticated;

create function clinic_reception.booking_mix_after(p_action text, p_before jsonb, p_out jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare aid uuid; was jsonb := p_before->'state'; s jsonb; v jsonb; q jsonb; ctx text; staff boolean; m text := clinic_reception.booking_mix_mode(); came text; note text;
begin
  if p_before is null or m is null then return p_out; end if;
  if p_before ? 'id' then aid := (p_before->>'id')::uuid;
  else   -- a new booking: only the one made by THIS call (a repeated press gets the saved answer of an old one)
    begin select a.id into aid from clinic_reception.appointments a where a.id = nullif(p_out->>'id', '')::uuid and a.created_at = now(); exception when invalid_text_representation then return p_out; end;
  end if;
  if aid is null then return p_out; end if;
  s := clinic_reception.booking_mix_state(aid);
  -- 1. source × payer × discount. A discount asked for on one service ('discount') is not on the booking's own row
  if p_action = 'discount' then v := clinic_reception.booking_mix_verdict(s->>'source', s->>'type', s->>'etype', 'request');
  elsif was is null or (was->'source', was->'type', was->'discount', was->'etype') is distinct from (s->'source', s->'type', s->'discount', s->'etype') then
    v := clinic_reception.booking_mix_verdict(s->>'source', s->>'type', s->>'etype', s->>'discount'); end if;
  -- 2. letter / coupon with a quantity
  if was is null or (was->'mode', was->'quantity') is distinct from (s->'mode', s->'quantity') then q := clinic_reception.booking_letter_quantity_verdict(s); end if;
  if v is not null or q is not null then
    get diagnostics ctx = pg_context;
    staff := clinic_reception.booking_mix_by_staff(ctx);
    if staff and m = 'refuse' then raise exception '%', coalesce(v, q)->>'message' using hint = 'booking_mix'; end if;
    if v is not null then perform clinic_reception.booking_mix_record(aid, s, v->>'rule', p_action, staff); end if;
    if q is not null then perform clinic_reception.booking_mix_record(aid, s, q->>'rule', p_action, staff); end if;
    if staff and jsonb_typeof(p_out) = 'object' then p_out := p_out || jsonb_build_object('mix_warning', concat_ws(' · ', v->>'message', q->>'message')); end if;
  end if;
  -- the entity's patient came from a platform: the note stays with the booking
  came := case when was->>'source' in ('vezeeta', 'akshef', 'clinidu', 'kafaret') then clinic_reception.source_fix_label(was->>'source') else p_before->>'from' end;
  if came is not null then
    select a.payer_note into note from clinic_reception.appointments a where a.id = aid and a.payer_mode is not null and a.source not in ('vezeeta', 'akshef', 'clinidu', 'kafaret') for update;
    if found and position('جاي من ' in coalesce(note, '')) = 0 then
      update clinic_reception.appointments set payer_note = left(coalesce(nullif(btrim(note), '') || ' — ', ''), 280 - length(came)) || 'جاي من ' || came where id = aid;
    end if;
  end if;
  return p_out;
end $$;
revoke all on function clinic_reception.booking_mix_after(text, jsonb, jsonb) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ a source about to be corrected
-- {mode, rule, message} when the booking would be a mix with that source; null otherwise
create function clinic_reception.booking_mix_source(p_appointment uuid, p_source text) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare m text := clinic_reception.booking_mix_mode(); s jsonb;
begin
  if m is null then return null; end if;
  s := clinic_reception.booking_mix_state(p_appointment);
  if s is null or s->>'source' = p_source then return null; end if;
  return clinic_reception.booking_mix_verdict(p_source, s->>'type', s->>'etype', s->>'discount') || jsonb_build_object('mode', m, 'state', s || jsonb_build_object('source', p_source));
end $$;
revoke all on function clinic_reception.booking_mix_source(uuid, text) from public, anon, authenticated;

-- refuses, or answers the piece that is added to the screen's answer ({} = nothing to say)
create function clinic_reception.booking_mix_source_door(p_appointment uuid, p_source text, p_door text, p_record boolean) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_reception.booking_mix_source(p_appointment, p_source);
begin
  if v is null then return '{}'::jsonb; end if;
  if v->>'mode' = 'refuse' then raise exception '%', v->>'message' using hint = 'booking_mix'; end if;
  if p_record then perform clinic_reception.booking_mix_record(p_appointment, v->'state', v->>'rule', p_door, true); end if;
  return jsonb_build_object('mix_warning', v->>'message');
end $$;
revoke all on function clinic_reception.booking_mix_source_door(uuid, text, text, boolean) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the setting and the list
create function public.clinic_reception_booking_mix(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'::jsonb); m text; d date; r clinic_reception.booking_mix_reviews%rowtype; v jsonb; i uuid;
begin
  if jsonb_typeof(p) <> 'object' then raise exception 'طلب غير صالح'; end if;
  if p_action = 'setting' then
    me := clinic_reception.access(p_workspace, 'view');
    if p ? 'mode' then
      if not public.has_role('super_admin') then raise exception 'الإعداد ده للسوبر أدمن بس' using errcode = '42501'; end if;
      m := p->>'mode';
      if m is null or m not in ('off', 'warn', 'refuse') then raise exception 'اختار: مقفول أو تنبيه أو منع'; end if;
      begin d := nullif(p->>'starts_on', '')::date; exception when others then raise exception 'راجع تاريخ البداية'; end;
      if m <> 'off' and d is null then raise exception 'اختار تاريخ البداية'; end if;
      update clinic_reception.booking_mix_settings set mode = m, starts_on = d, updated_by = me, updated_at = now();
      insert into clinic_reception.audit(workspace_id, actor_id, action, detail) values (p_workspace, me, 'booking_mix_setting', jsonb_build_object('mode', m, 'starts_on', d));
    end if;
    return (select jsonb_build_object('mode', s.mode, 'starts_on', s.starts_on, 'active', clinic_reception.booking_mix_mode() is not null, 'can_set', public.has_role('super_admin')) from clinic_reception.booking_mix_settings s);
  elsif p_action = 'list' then
    me := clinic_reception.access(p_workspace, 'review');
    -- a booking that is no longer mixed leaves the list by itself
    select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'appointment_id', x.appointment_id, 'rule', x.rule, 'message', y.now->>'message', 'door', x.door, 'by_staff', x.by_staff, 'by_name', x.by_name,
             'at', x.created_at, 'starts_at', x.starts_at, 'source', x.source_now, 'source_label', clinic_reception.source_fix_label(x.source_now), 'patient', jsonb_build_object('name', x.pname, 'file_no', x.file_no)) order by x.created_at, x.id), '[]') into v
      from (select w.*, ad.name by_name, a.starts_at, a.source source_now, pt.name pname, pt.file_no, clinic_reception.booking_mix_state(a.id) s from clinic_reception.booking_mix_reviews w join clinic_reception.appointments a on a.id = w.appointment_id and a.status not in ('cancelled', 'no_show')
              join clinic_reception.patients pt on pt.id = a.patient_id left join public.admins ad on ad.id = w.actor_id
             where w.workspace_id = p_workspace and w.reviewed_at is null order by w.created_at limit 500) x
      cross join lateral (select case when x.rule = 'letter_quantity' then clinic_reception.booking_letter_quantity_verdict(x.s) else clinic_reception.booking_mix_verdict(x.s->>'source', x.s->>'type', x.s->>'etype', coalesce(x.s->>'discount', case when x.door = 'discount' then 'request' end)) end as now) y
     where y.now is not null;
    return public.ro_shape('patients', jsonb_build_object('rows', v));
  elsif p_action = 'reviewed' then
    me := clinic_reception.access(p_workspace, 'review');
    begin i := nullif(p->>'id', '')::uuid; exception when others then raise exception 'طلب غير صالح'; end;
    select * into r from clinic_reception.booking_mix_reviews where id = i and workspace_id = p_workspace for update;
    if not found then raise exception 'السطر ده مش موجود'; end if;
    if r.reviewed_at is null then
      update clinic_reception.booking_mix_reviews set reviewed_by = me, reviewed_at = now(), review_note = left(nullif(btrim(coalesce(p->>'note', '')), ''), 300) where id = r.id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'booking_mix_reviewed', r.appointment_id, jsonb_build_object('review', r.id, 'rule', r.rule));
    end if;
    return jsonb_build_object('id', r.id, 'reviewed', true);
  end if;
  raise exception 'إجراء مش معروف';
end $$;
revoke all on function public.clinic_reception_booking_mix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_booking_mix(uuid, text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ anchored patches (each anchor exactly once)
do $patch$
declare g record; old text; d text; i int; n int; sig text;
begin
  for g in select * from (values
    ('public.clinic_reception_command(uuid,text,jsonb,uuid)', array[
      $a$keep boolean := false; out jsonb;
begin
$a$, $b$keep boolean := false; out jsonb; mix jsonb := clinic_reception.booking_mix_before(p_workspace, p_action, p_payload);   -- booking_mix: null while its setting is off
begin
$b$,
      $a$    return clinic_reception.command_before_service_follow(p_workspace, p_action, p_payload, p_token);$a$,
      $b$    if mix is null then return clinic_reception.command_before_service_follow(p_workspace, p_action, p_payload, p_token); end if;
    out := clinic_reception.command_before_service_follow(p_workspace, p_action, p_payload, p_token);
    return clinic_reception.booking_mix_after(p_action, mix, out);$b$,
      $a$  return out;
end $a$, $b$  if mix is not null then out := clinic_reception.booking_mix_after(p_action, mix, out); end if;
  return out;
end $b$]),
    ('clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)', array[
      $a$sug text; new_id uuid;$a$, $b$sug text; new_id uuid; mix jsonb := '{}';$b$,
      $a$    sug := clinic_reception.source_fix_suggest(ap.id);$a$,
      $b$    mix := clinic_reception.booking_mix_source_door(ap.id, src, 'source_fix', false);
    sug := clinic_reception.source_fix_suggest(ap.id);$b$,
      $a$    return jsonb_build_object('id', new_id, 'status', 'pending');$a$, $b$    return jsonb_build_object('id', new_id, 'status', 'pending') || mix;$b$,
      $a$        update clinic_reception.appointments set source = fx.new_source where id = ap.id;$a$,
      $b$        mix := clinic_reception.booking_mix_source_door(ap.id, fx.new_source, 'source_fix', true);
        update clinic_reception.appointments set source = fx.new_source where id = ap.id;$b$,
      $a$when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end);$a$, $b$when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end) || mix;$b$]),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', array[
      $a$      if ap.source = src then raise exception 'المصدر ده هو نفس المصدر الحالي'; end if;$a$,
      $b$      if ap.source = src then raise exception 'المصدر ده هو نفس المصدر الحالي'; end if;
      perform clinic_reception.booking_mix_source_door(ap.id, src, 'source_fix', false);$b$]),
    ('clinic_reception.ad_code_apply(uuid,uuid,text,text,text,boolean,boolean,boolean)', array[
      $a$  if blk is not null then return$a$, $b$  blk := coalesce(blk, (select x.v->>'message' from (select clinic_reception.booking_mix_source(a.id, 'ad') v) x where x.v->>'mode' = 'refuse'));
  if blk is not null then return$b$,
      $a$  update clinic_reception.appointments set source = 'ad' where id = p_appointment and source is distinct from 'ad';$a$,
      $b$  perform clinic_reception.booking_mix_source_door(p_appointment, 'ad', 'ad_code', true);
  update clinic_reception.appointments set source = 'ad' where id = p_appointment and source is distinct from 'ad';$b$]),
    ('clinic_reception.masa_apply_source(uuid,boolean)', array[
      $a$  update clinic_reception.appointments set source = src where id = a.id;$a$,
      $b$  update clinic_reception.appointments set source = src where id = a.id;
  perform clinic_reception.booking_mix_import(a.id, 'masa');$b$]),
    ('clinic_reception.bsms_match(uuid)', array[
      $a$    update clinic_reception.appointments set source = v.source where id = aid and source = 'unknown';$a$,
      $b$    update clinic_reception.appointments set source = v.source where id = aid and source = 'unknown';
    if found then perform clinic_reception.booking_mix_import(aid, 'platform_message'); end if;$b$])) v(sig, p) loop
    sig := case when to_regprocedure(replace(g.sig, 'public.', 'ro_inner.')) is not null then replace(g.sig, 'public.', 'ro_inner.') else g.sig end;
    old := pg_get_functiondef(sig::regprocedure); d := old;
    for i in 1 .. array_length(g.p, 1) / 2 loop
      n := (length(d) - length(replace(d, g.p[2 * i - 1], ''))) / length(g.p[2 * i - 1]);
      if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, sig, n; end if;
      d := replace(d, g.p[2 * i - 1], g.p[2 * i]);
    end loop;
    execute d;
    insert into clinic_reception.booking_mix_saved_defs(sig, def, new_def) values (sig, old, pg_get_functiondef(sig::regprocedure));
  end loop;
end $patch$;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $do$ declare q text := format('select public.clinic_reception_booking_mix(%L, ''setting'', $1)', pg_temp.g('ws')); a jsonb; b jsonb; c jsonb; begin
  perform pg_temp.play('off');
  a := pg_temp.rpc('boss', q, '{"mode": "refuse", "starts_on": "2026-01-01"}'); b := pg_temp.rpc('root', q, '{"mode": "refuse"}');
  c := pg_temp.rpc('root', q, jsonb_build_object('mode', 'refuse', 'starts_on', current_date + 5));
  perform pg_temp.say(1, 'the setting: super admin only, a start date is a must, a later start date changes nothing yet', a->>'error' like '%سوبر%' and b->>'error' like '%تاريخ%' and not (c->>'active')::boolean, coalesce(c->>'error', b->>'error'));
  c := pg_temp.rpc('root', q, '{"mode": "refuse", "starts_on": "2026-01-01"}'); perform pg_temp.play('refuse');
  c := pg_temp.rpc('root', q, '{"mode": "warn", "starts_on": "2026-01-01"}'); perform pg_temp.play('warn');
  c := pg_temp.rpc('root', q, '{"mode": "off"}');
end $do$;
do $do$ declare x record; begin
  select count(*) n, count(*) filter (where o.r - 'x' = b.r) same, string_agg(b.scene, ', ') filter (where (o.r #- '{booking,review}') <> b.r) bad, bool_and((o.r #- '{booking,review}') = b.r and o.r#>>'{booking,review}' is null) ok
    into x from bm_res b join bm_res o on o.scene = b.scene and o.phase = 'off' where b.phase = 'before';
  perform pg_temp.say(2, 'OFF: every answer and every booking is the same as before the file (' || x.n || ' scenes)', x.ok, x.bad);
  for x in select b.scene, coalesce(b.r#>>'{answer,error}', '') e from bm_res b where b.phase = 'before' loop
    if x.e <> '' then perform pg_temp.say(2, 'before the file this scene was accepted: ' || x.scene, false, x.e); end if;
  end loop;
  for x in select f.scene, f.r, w.r wr, b.r br from bm_res b join bm_res f on f.scene = b.scene and f.phase = 'refuse' join bm_res w on w.scene = b.scene and w.phase = 'warn' where b.phase = 'before' order by f.scene loop
    if x.scene = 'X_ad_code' then
      perform pg_temp.say(3, 'refuse: X_ad_code is skipped with the reason; warn: done and recorded', x.r#>>'{answer,action}' = 'skip' and x.r#>>'{answer,reason}' like '%شامل%' and x.r#>>'{booking,source}' = 'phone' and x.wr#>>'{answer,action}' = 'change' and x.wr#>'{booking,review}' ? 'shamel_source', x.r#>>'{answer,reason}');
    elsif x.scene like 'X\_%' then
      perform pg_temp.say(3, 'refuse: ' || x.scene, x.r#>>'{answer,hint}' = 'booking_mix', x.r#>>'{answer,error}');
      perform pg_temp.say(4, 'warn: ' || x.scene || ' is saved as before, with the warning' || case when x.scene in ('X_source_fix', 'X_correction_file') then ' (the approval records it)' else ' and a line to review' end,
        (x.scene = 'X_correction_file' or x.wr#>>'{answer,mix_warning}' = x.r#>>'{answer,error}') and (x.wr#>'{answer}') - 'mix_warning' = x.br->'answer' and (x.wr->'booking') - 'review' = x.br->'booking' and (x.scene in ('X_source_fix', 'X_correction_file') or jsonb_array_length(coalesce(nullif(x.wr#>'{booking,review}', 'null'), '[]')) = 1), x.wr#>>'{booking,review}');
    elsif x.scene like 'I\_%' then
      perform pg_temp.say(5, 'an import is never refused: ' || x.scene || ' is saved the same and recorded, refuse and warn alike', x.r->'answer' = x.br->'answer' and x.wr->'answer' = x.br->'answer' and (x.r->'booking') - 'review' = x.br->'booking' and x.r#>'{booking,review}' ? 'platform_entity'
        and (x.scene <> 'I_import' or x.r#>'{booking,review}' ? 'letter_quantity'), x.r#>>'{booking,review}');
    elsif x.scene = 'note_kept' then
      perform pg_temp.say(6, 'فيزيتا → phone + letter: saved, «جاي من فيزيتا» is on the booking and stays when the payer is changed again', not (x.r->'answer') ? 'error' and not (x.r#>>'{answer,again}')::boolean and x.r#>>'{booking,note}' = 'جاي من فيزيتا' and x.br#>>'{booking,note}' is null, coalesce(x.r#>>'{answer,error}', x.r#>>'{booking,note}'));
    else
      perform pg_temp.say(6, 'allowed, exactly as before: ' || x.scene, (x.r #- '{booking,review}') = x.br and (x.wr #- '{booking,review}') = x.br and x.r#>>'{booking,review}' is null, x.r#>>'{answer,error}');
    end if;
  end loop;
end $do$;
-- a repeated press, the list and its rights
do $do$ declare ws text := pg_temp.g('ws'); tok uuid := gen_random_uuid(); f jsonb; a jsonb; b jsonb; l jsonb; m jsonb; q text := format('select public.clinic_reception_booking_mix(%L, %%L, $1)', pg_temp.g('ws')); begin
  f := pg_temp.form(300, '{"source": "akshef"}' || pg_temp.pay('union'));
  a := pg_temp.rpc('desk', format('select public.clinic_reception_command(%L, ''book'', $1, %L)', ws, tok), f);
  perform pg_temp.rpc('root', format(q, 'setting'), '{"mode": "refuse", "starts_on": "2026-01-01"}');
  update clinic_reception.appointments set created_at = now() - interval '1 minute' where id = (a->>'id')::uuid;   -- it was saved in an earlier call
  b := pg_temp.rpc('desk', format('select public.clinic_reception_command(%L, ''book'', $1, %L)', ws, tok), f);
  perform pg_temp.say(7, 'the same press again after the setting went on: the saved answer, not a refusal', a->>'id' = b->>'id', b->>'error');
  perform clinic_reception.booking_mix_import((a->>'id')::uuid, 'masa');
  l := pg_temp.rpc('boss', format(q, 'list'), '{}'); m := pg_temp.rpc('desk', format(q, 'list'), '{}');
  perform pg_temp.say(7, 'the review list: the manager sees the line, the desk does not', exists (select 1 from jsonb_array_elements(l->'rows') r where r->>'appointment_id' = a->>'id' and r->>'rule' = 'platform_entity' and not (r->>'by_staff')::boolean) and m ? 'error', coalesce(l->>'error', m->>'error'));
  update clinic_reception.appointments set source = 'phone' where id = (a->>'id')::uuid; m := pg_temp.rpc('boss', format(q, 'list'), '{}');
  perform pg_temp.say(7, 'a booking that was put right leaves the list by itself; «راجعت» closes a line', not exists (select 1 from jsonb_array_elements(m->'rows') r where r->>'appointment_id' = a->>'id')
    and (pg_temp.rpc('boss', format(q, 'reviewed'), jsonb_build_object('id', (select id from clinic_reception.booking_mix_reviews where appointment_id = (a->>'id')::uuid)))->>'reviewed')::boolean, m->>'error');
  perform pg_temp.rpc('root', format(q, 'setting'), '{"mode": "off"}');
  perform pg_temp.say(8, 'rights: tables and inner functions private, RLS and the wall on, the patched functions keep their rights',
    (select count(*) = 3 and bool_and(c.relrowsecurity and not has_table_privilege('authenticated', c.oid, 'select') and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')) from pg_class c where c.relnamespace = 'clinic_reception'::regnamespace and c.relkind = 'r' and c.relname like 'booking\_mix\_%')
    and (select bool_and(not has_function_privilege('anon', p.oid, 'execute') and has_function_privilege('authenticated', p.oid, 'execute') = (p.pronamespace = 'public'::regnamespace)) from pg_proc p where p.proname ~ '^(clinic_reception_)?booking_(mix|letter_quantity)')
    and not exists (select 1 from bm_defs b join pg_proc p on p.oid = b.oid where p.proacl::text is distinct from b.a and b.sig not like '%ad\_code\_apply%'));
  perform pg_temp.say(8, 'exactly the six named functions changed', (select count(*) from bm_defs b join pg_proc p on p.oid = b.oid where md5(pg_get_functiondef(p.oid)) <> b.d) = 6);
end $do$;
-- INFO: real bookings, counts per rule only
do $do$ declare t0 timestamptz := clock_timestamp(); n int; per text; disc int; act int; act_disc int; q int; doors text; begin
  create temp table bm_info on commit drop as select a.id, a.status, s.s, clinic_reception.booking_mix_verdict(s.s->>'source', s.s->>'type', s.s->>'etype', s.s->>'discount')->>'rule' rule from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    cross join lateral (select clinic_reception.booking_mix_state(a.id) s) s where a.patient_id <> pg_temp.g('pt')::uuid and a.created_at >= now() - interval '30 days' and a.status not in ('cancelled', 'no_show');
  select count(*) into n from bm_info; select string_agg(x.rule || ' ' || x.c, ', ' order by x.rule) into per from (select rule, count(*) c from bm_info where rule is not null group by 1) x;
  perform pg_temp.say(9, 'INFO bookings made in the last 30 days: ' || n || ' — would be refused, per rule', true, coalesce(per, 'none') || ' — took ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
  select string_agg(x.k || ' ' || x.c, ', ' order by x.c desc, x.k) into doors from (select (s->>'source') || ' × ' || (s->>'type') || coalesce(' + ' || (s->>'discount'), '') k, count(*) c from bm_info where rule is not null group by 1) x;
  perform pg_temp.say(9, 'INFO the same by source × payer type + discount kind', true, coalesce(doors, 'none'));
  select count(distinct o.id) into disc from bm_info i join clinic_reception.visits v on v.appointment_id = i.id join clinic_reception.orders o on o.visit_id = v.id join clinic_reception.line_reliefs l on l.order_id = o.id and l.kind = 'discount' and l.status in ('pending', 'approved')
   where i.s->>'source' in ('vezeeta', 'akshef', 'clinidu', 'kafaret');
  perform pg_temp.say(9, 'INFO «خصم استثنائي» on a platform booking in those 30 days (door NOT covered)', true, disc::text);
  select count(*) into q from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live' where a.status = 'booked' and a.starts_at >= now() - interval '1 day' and a.payer_mode in ('letter', 'coupon') and a.quantity <> 1 and a.patient_id <> pg_temp.g('pt')::uuid;
  perform pg_temp.say(9, 'INFO open bookings by letter / coupon with a quantity above 1 (they will be refused at arrival: put the quantity to 1)', true, q::text);
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$
declare z record;
begin
  if to_regclass('clinic_reception.booking_mix_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if (select count(*) from clinic_reception.booking_mix_saved_defs) <> 6 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for z in select * from clinic_reception.booking_mix_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function public.clinic_reception_booking_mix(uuid, text, jsonb);
drop function clinic_reception.booking_mix_source_door(uuid, text, text, boolean);
drop function clinic_reception.booking_mix_source(uuid, text);
drop function clinic_reception.booking_mix_after(text, jsonb, jsonb);
drop function clinic_reception.booking_mix_by_staff(text);
drop function clinic_reception.booking_mix_before(uuid, text, jsonb);
drop function clinic_reception.booking_mix_import(uuid, text);
drop function clinic_reception.booking_mix_record(uuid, jsonb, text, text, boolean);
drop function clinic_reception.booking_mix_mode();
drop function clinic_reception.booking_mix_state(uuid);
drop function clinic_reception.booking_letter_quantity_verdict(jsonb);
drop function clinic_reception.booking_mix_verdict(text, text, text, text);
drop table clinic_reception.booking_mix_saved_defs;
drop table clinic_reception.booking_mix_reviews;
drop table clinic_reception.booking_mix_settings;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin
  perform pg_temp.say(10, 'the rollback file puts every function back and leaves nothing', to_regclass('clinic_reception.booking_mix_reviews') is null and not exists (select 1 from pg_proc where proname ~ 'booking_(mix|letter_quantity)')
    and not exists (select 1 from bm_defs b left join pg_proc p on p.oid = b.oid where p.oid is null or md5(pg_get_functiondef(p.oid)) <> b.d or (p.proacl::text is distinct from b.a and b.sig not like '%ad\_code\_apply%')));
  perform pg_temp.say(10, 'no real booking changed', (select c = (select count(*) from clinic_reception.appointments a where a.patient_id <> pg_temp.g('pt')::uuid) and h = (select coalesce(sum(hashtext(a::text)::bigint), 0) from clinic_reception.appointments a where a.patient_id <> pg_temp.g('pt')::uuid) from bm_real));
end $do$;
select n, chk, ok, detail from bm_out order by n, chk;
rollback;
