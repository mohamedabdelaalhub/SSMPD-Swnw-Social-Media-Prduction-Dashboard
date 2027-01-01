-- LIVE dry-run of 20270103301000_paid_credit_note_shares — everything ROLLS BACK. As postgres. No names, invented amounts, throwaway people (@invalid.test), no drawer and no cash.
-- Needs 20270103300000 applied, or put its body in front of this one. The request and the approval go through clinic_reception_command, the RPC of the two screens, as role "authenticated".
-- ONLY AFTER CLOSING: it holds the finance day lock until its rollback.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '90s';
create temp table _r(n int generated always as identity, chk text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create temp table _w(k text primary key, id uuid) on commit drop;
-- the books as they were before this run (everything made here carries now()): ledger, journal, every drawer and safe, and the shifts that are open
create function pg_temp.books() returns text language sql as $f$ select concat_ws(' | ',
  (select 'ledger ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now()),
  (select 'journal ' || count(*) || ' ' || coalesce(sum(l.debit), 0) || ' ' || coalesce(sum(l.credit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.created_at < now()),
  (select 'drawers ' || coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now() and l.account in (select g.account_code from clinic_finance.registers g)),
  (select 'open shifts ' || count(*) || ' ' || md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.id), '')) from clinic_finance.shifts s where s.status = 'open' and s.opened_at < now())) $f$;
create temp table _books on commit drop as select pg_temp.books() b;
create function pg_temp.w(p text) returns uuid language sql as $f$ select id from _w where k = p $f$;
create function pg_temp.be(p text) returns void language plpgsql as $f$ declare u text; begin
  select user_id::text into u from public.admins where id = pg_temp.w(p);
  perform set_config('request.jwt.claims', case when u is null then '' else jsonb_build_object('sub', u, 'role', 'authenticated')::text end, true); perform set_config('request.jwt.claim.sub', coalesce(u, ''), true); end $f$;

do $$
declare u uuid; g uuid; i int; ws uuid; br uuid; x uuid;
begin
  select id, coalesce(branch_id, public.default_branch_id()) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  insert into _w values ('ws', ws);
  for i in 1..2 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'cs-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'cs-' || left(u::text, 8) || '@invalid.test', (array['تجربة أنصبة الطالب', 'تجربة أنصبة المراجع'])[i], (array['reception', 'financial_manager'])[i], true) returning id into g;
    insert into _w values ((array['maker', 'checker'])[i], g);
    if to_regclass('public.admin_module_permissions') is not null and i = 2 then insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, false) on conflict do nothing; end if;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, array['view', 'book', 'collect']) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, br) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  end loop;
  for i in 1..5 loop
    insert into clinic_reception.providers(workspace_id, name, department, branch, doctor_key) values (ws, (array['طبيب تجربة أول', 'طبيب تجربة بديل', 'طبيب تجربة محيل', 'ممرض تجربة منزل', 'ممرض تجربة وحدة'])[i], 'تجربة', 'تجربة', 'zz-cs-' || i || '-' || left(gen_random_uuid()::text, 8)) returning id into x;
    insert into _w values ((array['doc', 'doc2', 'ref', 'nurse', 'unit'])[i], x);
  end loop;
  select s.id into x from clinic_reception.services s where s.workspace_id = ws and s.active order by coalesce(clinic_reception.consult_kind(s.name), '') in ('K', 'S') desc, s.id limit 1;
  insert into _w values ('svc', x);
end $$;

-- a performed service of 400 as «تنفيذ» leaves it: performer 100, referrer 40, the home nurse 50, the unit nurse 10% = 40 (dates apart, so no two bookings meet)
create function pg_temp.svc(p text, p_n int, p_paid numeric) returns void language plpgsql as $f$
declare ws uuid := pg_temp.w('ws'); ap uuid; vi uuid; o uuid; i uuid; pt uuid; d jsonb; t timestamptz := now() - interval '20 days' + p_n * interval '37 minutes';
begin
  perform pg_temp.be('maker');
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-CS-' || left(gen_random_uuid()::text, 8), 'مريض تجربة أنصبة', '010' || lpad((floor(random() * 100000000))::bigint::text, 8, '0'), pg_temp.w('maker')) returning id into pt;
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, created_by)
    values (ws, pt, pg_temp.w('doc'), pg_temp.w('svc'), t, t + interval '10 minutes', 'completed', 'vezeeta', pg_temp.w('maker')) returning id into ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap, pt, 'open', pg_temp.w('maker'), t) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (ws, vi, pg_temp.w('svc'), pg_temp.w('doc'), 400, '{"name":"تجربة"}', pg_temp.w('maker')) returning id into o;
  update clinic_reception.orders set status = 'completed', price = 400, discount = 0, doctor_fee = 100, net_revenue = 400 where id = o;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (ws, pt, vi, o, 'service', 400, 'تجربة') returning id into i;
  d := jsonb_build_object('patient_id', pt, 'visit_id', vi, 'invoice_id', i, 'order_id', o);
  perform clinic_reception.post(ws, 'service', o, 'تجربة', '1122', '4110', 400, d);
  perform clinic_reception.post(ws, 'doctor_fee', o, 'تجربة', '5111', '2120', 100, d || jsonb_build_object('provider_id', pg_temp.w('doc')));
  perform clinic_reception.post(ws, 'referral_fee', o, 'تجربة', '5111', '2120', 40, d || jsonb_build_object('provider_id', pg_temp.w('ref'), 'referral', true));
  perform clinic_reception.post(ws, 'home_nurse_fee', o, 'تجربة', '5111', '2120', 50, d || jsonb_build_object('provider_id', pg_temp.w('nurse'), 'home_nurse', true));
  insert into clinic_reception.home_unit_nurse(order_id, workspace_id, provider_id, nurse_key, rate) values (o, ws, pg_temp.w('unit'), (select doctor_key from clinic_reception.providers where id = pg_temp.w('unit')), 10);
  perform clinic_reception.post(ws, 'home_unit_nurse_fee', o, 'تجربة', '5111', '2120', 40, d || jsonb_build_object('provider_id', pg_temp.w('unit'), 'home_unit_nurse', true));
  if p_paid > 0 then
    insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount) values (ws, i, 'credit', p_paid);
    perform clinic_reception.post(ws, 'cs_paid', i, 'تجربة — مدفوعة', '1112', '1122', p_paid, d);
  end if;
  insert into _w values (p || '.o', o), (p || '.i', i), (p || '.p', pt); perform pg_temp.be('-');
end $f$;
-- the books: what a party still holds on the order (2120 less what he owes on 1194)
create function pg_temp.has(p text, p_prov text) returns numeric language sql as $f$
  select coalesce(sum(l.credit - l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
   where j.dimensions->>'invoice_id' = pg_temp.w(p || '.i')::text and j.dimensions->>'provider_id' = pg_temp.w(p_prov)::text and j.source not in ('doctor_payout', 'doctor_receivable_offset') $f$;
create function pg_temp.acc(p text, p_acc text) returns numeric language sql as $f$
  select coalesce(sum(l.debit - l.credit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = p_acc where j.dimensions->>'patient_id' = pg_temp.w(p || '.p')::text $f$;
create function pg_temp.five(p text) returns text language sql as $f$
  select format('performer %s, referrer %s, home nurse %s, unit nurse %s', pg_temp.has(p, 'doc'), pg_temp.has(p, 'ref'), pg_temp.has(p, 'nurse'), pg_temp.has(p, 'unit')) $f$;
create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
-- «تخفيض السعر»: reception asks, the finance manager approves. Gives the error text, or null
create function pg_temp.note(p text, p_amount numeric, p_scope text default 'service', p_no int default 1) returns text language plpgsql as $f$
declare v jsonb; rq uuid; desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
begin
  v := pg_temp.rpc(pg_temp.w('maker'), desk, 'request', jsonb_build_object('kind', 'credit_note', 'subject_id', pg_temp.w(p || '.i'), 'amount', p_amount::text, 'scope', p_scope, 'reason', 'السعر الصح أقل', 'evidence', 'تجربة'), gen_random_uuid(), pg_temp.w('ws'));
  if v ? 'error' then return 'request: ' || (v->>'error'); end if;
  select id into rq from clinic_reception.requests where subject_id = pg_temp.w(p || '.i') and status = 'pending'; insert into _w values (p || '.n' || p_no, rq);
  v := pg_temp.rpc(pg_temp.w('checker'), desk, 'request_review', jsonb_build_object('id', rq, 'approve', true, 'note', 'تجربة'), gen_random_uuid(), pg_temp.w('ws'));
  return v->>'error';
end $f$;
create function pg_temp.settle(p text, p_who text) returns text language plpgsql as $f$
declare v jsonb; begin
  v := pg_temp.rpc(pg_temp.w('maker'), 'select public.clinic_reception_refund_settlement($4, $1, $2, $3)', 'file', jsonb_build_object('invoice_id', pg_temp.w(p || '.i'), 'amount', 100, 'paid_at', now(), 'paid_by', pg_temp.w('maker'), 'channel', 'pocket',
         'reason_kind', 'price', 'reason', 'تجربة تسوية', 'fee_policy', p_who), gen_random_uuid(), pg_temp.w('ws'));
  if v ? 'error' then return 'file: ' || (v->>'error'); end if;
  v := pg_temp.rpc(pg_temp.w('checker'), 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))', 'request_review', jsonb_build_object('id', v->>'request_id', 'approve', true, 'note', 'تجربة'), gen_random_uuid(), pg_temp.w('ws'));
  return v->>'error';
end $f$;

-- ---------- the code before this file (undone by its own error; the result travels in the message)
do $$
declare m text; res jsonb := '[]'; msg text;
begin
  begin
    perform pg_temp.svc('a', 1, 400); m := pg_temp.note('a', 100);
    res := res || jsonb_build_array(jsonb_build_array('01 before: a quarter off a PAID service cuts the performer only', m is null and pg_temp.has('a', 'doc') = 75 and pg_temp.has('a', 'ref') = 40 and pg_temp.has('a', 'nurse') = 50 and pg_temp.has('a', 'unit') = 40, coalesce(m, pg_temp.five('a'))));
    raise exception using errcode = 'ZZ001', message = res::text;
  exception when sqlstate 'ZZ001' then get stacked diagnostics msg = message_text; end;
  insert into _r(chk, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(msg::jsonb) with ordinality z(x, o) order by o;
end $$;

-- >>> body >>>
set local lock_timeout = '5s';
do $$
begin
  if to_regclass('clinic_reception.note_shares_saved_defs') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regclass('clinic_reception.order_shares_saved_defs') is null then raise exception 'طبّق أولًا «أنصبة الخدمة الملغاة» (20270103300000)'; end if;
end $$;

-- the bodies this file changes, exactly as they were
create table clinic_reception.note_shares_saved_defs(sig text primary key, def text not null, new_def text);
revoke all on clinic_reception.note_shares_saved_defs from public, anon, authenticated;
alter table clinic_reception.note_shares_saved_defs enable row level security;
-- «المركز يتحمّل» in a settlement: false (today) = the referrer and the nurses keep their share too; true = they are cut with the price and only the performer's fee is borne by the centre
create table clinic_reception.share_settings(id boolean primary key default true check (id), others_cut_when_centre_bears boolean not null default false);
insert into clinic_reception.share_settings default values;
revoke all on clinic_reception.share_settings from public, anon, authenticated;
alter table clinic_reception.share_settings enable row level security;
-- never called: it ties this file to order_shares_sync, so the database refuses to take 20270103300000 back while the approval of a note still calls it
create function clinic_reception.note_shares_needs() returns void language sql begin atomic select clinic_reception.order_shares_sync(null, null, null); end;
revoke all on function clinic_reception.note_shares_needs() from public, anon, authenticated;

do $$
declare z record; d text; f regprocedure;
begin
  for z in select * from (values
      -- the part of a note that became the patient's credit counts like the part that lowered what is due (invoices.credit_amount holds the second one only)
      ('clinic_reception.order_shares(uuid)', $a$(coalesce(i.credit_amount, 0) + coalesce($a$,
       $b$(coalesce(i.credit_amount, 0) + coalesce((select sum(l.credit - l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2150'
              where j.workspace_id = o.workspace_id and j.source = 'credit_note_credit' and j.dimensions->>'invoice_id' = i.id::text
                and not exists (select 1 from clinic_reception.requests q where q.id = j.source_id and (q.payload->>'scope' = 'materials'
                  or q.payload#>>'{settlement,fee_policy}' = 'center' and not coalesce((select g.others_cut_when_centre_bears from clinic_reception.share_settings g), false)))), 0) + coalesce($b$),
      -- a share that was paid out before the note: what is over the new share is collected from the coming dues, as in a cancellation
      ('clinic_reception.order_shares_sync(uuid,uuid,text[])', $a$if o.status = 'cancelled' and p_parties is null and s.party <> 'performer' then$a$,
       $b$if (o.status = 'cancelled' and p_parties is null or p_request is not null) and s.party <> 'performer' then$b$),
      ('clinic_reception.order_shares_sync(uuid,uuid,text[])', $a$'نصيب صُرف في خدمة أُلغيت — يُخصم من المستحقات القادمة'$a$,
       $b$case when o.status = 'cancelled' then 'نصيب صُرف في خدمة أُلغيت — يُخصم من المستحقات القادمة' else 'نصيب صُرف في خدمة خُفّض سعرها — تُخصم الزيادة من المستحقات القادمة' end$b$),
      -- the approval of a note calls the one function, after both of its money lines
      ('clinic_reception.financial_review_operation(uuid,jsonb,uuid)', $a$  -- A financial credit never fabricates a stock return$a$,
       $b$  if i.order_id is not null then perform clinic_reception.order_shares_sync(i.order_id,r.id,array['referrer','home_nurse','unit_nurse']);end if;
  -- A financial credit never fabricates a stock return$b$)) v(sig, a, b) loop
    f := to_regprocedure(z.sig); if f is null then raise exception 'ناقص: %', z.sig; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, z.a, ''))) / length(z.a) <> 1 then raise exception 'تغيّرت نقطة الربط: %', z.sig; end if;
    insert into clinic_reception.note_shares_saved_defs(sig, def) values (z.sig, d) on conflict (sig) do nothing;
    execute replace(d, z.a, z.b);
    update clinic_reception.note_shares_saved_defs set new_def = pg_get_functiondef(f) where sig = z.sig;
  end loop;
end $$;
-- <<< body <<<

insert into _r(chk, ok, detail) select '02 only the three named functions changed, with the same rights', count(*) = 3 and bool_and(substr(b.h, 33) = substr(pg_temp.fh(b.oid), 33)), string_agg(b.sig, ', ' order by b.sig)
  from _before b where pg_temp.fh(b.oid) is distinct from b.h;

do $$
declare m text; k int; po uuid; n numeric;
begin
  perform pg_temp.svc('a', 1, 400); m := pg_temp.note('a', 100);
  insert into _r(chk, ok, detail) values ('03 a quarter off a PAID service: everybody loses a quarter, the patient has the 100 as credit', m is null and pg_temp.has('a', 'doc') = 75 and pg_temp.has('a', 'ref') = 30 and pg_temp.has('a', 'nurse') = 37.50
    and pg_temp.has('a', 'unit') = 30 and pg_temp.acc('a', '2150') = -100, coalesce(m, pg_temp.five('a')));
  perform pg_temp.svc('b', 2, 0); m := pg_temp.note('b', 100);
  insert into _r(chk, ok, detail) values ('04 the same note on an UNPAID service: the same shares, and counted once', m is null and pg_temp.five('b') = pg_temp.five('a') and pg_temp.acc('b', '2150') = 0, coalesce(m, pg_temp.five('b')));
  perform pg_temp.svc('c', 3, 340); m := pg_temp.note('c', 100);
  insert into _r(chk, ok, detail) values ('05 partly paid (60 lowers the due, 40 becomes credit): the same shares', m is null and pg_temp.five('c') = pg_temp.five('a') and pg_temp.acc('c', '2150') = -40, coalesce(m, pg_temp.five('c')));
  m := pg_temp.note('a', 100, 'service', 2);
  insert into _r(chk, ok, detail) values ('06 a second note: half is left for everybody', m is null and pg_temp.has('a', 'doc') = 50 and pg_temp.has('a', 'ref') = 20 and pg_temp.has('a', 'nurse') = 25 and pg_temp.has('a', 'unit') = 20
    and not exists (select 1 from clinic_reception.referral_issues where order_id = pg_temp.w('a.o') and resolved_at is null), coalesce(m, pg_temp.five('a')));

  -- the referrer had been paid the 40 before the note
  perform pg_temp.svc('d', 4, 400); perform pg_temp.be('checker');
  insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, reference, period_from, period_to, payload, created_by, token, status, reviewed_by, reviewed_at)
    select doctor_key, 40, 0, 'bank', 'ZZ-CS-' || left(gen_random_uuid()::text, 8), now()::date, now()::date, '{}', pg_temp.w('maker'), gen_random_uuid(), 'approved', pg_temp.w('checker'), now() from clinic_reception.providers where id = pg_temp.w('ref') returning id into po;
  insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee) select po, pg_temp.w('d.i'), doctor_key, 40 from clinic_reception.providers where id = pg_temp.w('ref');
  perform pg_temp.be('-'); m := pg_temp.note('d', 100);
  select coalesce(sum(l.debit), 0) into n from clinic_reception.journal q join clinic_reception.journal_lines l on l.entry_id = q.id and l.account = '1194' where q.dimensions->>'invoice_id' = pg_temp.w('d.i')::text and q.dimensions->>'provider_id' = pg_temp.w('ref')::text;
  insert into _r(chk, ok, detail) values ('07 the referrer was paid 40 before the note: 30 is the share, the 10 over it is owed back, once', m is null and pg_temp.has('d', 'ref') = 30 and n = 10, coalesce(m, pg_temp.five('d') || ' owes ' || n));
  m := pg_temp.note('d', 100, 'service', 2);
  select coalesce(sum(l.debit), 0) into n from clinic_reception.journal q join clinic_reception.journal_lines l on l.entry_id = q.id and l.account = '1194' where q.dimensions->>'invoice_id' = pg_temp.w('d.i')::text and q.dimensions->>'provider_id' = pg_temp.w('ref')::text;
  insert into _r(chk, ok, detail) values ('08 a second note on it: 20 owed in all, not 30', m is null and pg_temp.has('d', 'ref') = 20 and n = 20, coalesce(m, pg_temp.five('d') || ' owes ' || n));

  perform pg_temp.be('checker'); perform clinic_reception.order_shares_sync(pg_temp.w('a.o'), pg_temp.w('a.n2'), array['referrer', 'home_nurse', 'unit_nurse']); perform pg_temp.be('-');
  insert into _r(chk, ok, detail) values ('09 calling the function again posts nothing', pg_temp.has('a', 'ref') = 20 and pg_temp.has('a', 'nurse') = 25 and pg_temp.has('a', 'unit') = 20, pg_temp.five('a'));

  -- «تسوية استرداد اتدفع خلاص», by its own screen: reception files it, the finance manager approves. The two answers to «الأتعاب على مين»
  if to_regprocedure('public.clinic_reception_refund_settlement(uuid,text,jsonb,uuid)') is null then
    insert into _r(chk, ok, detail) values ('10 SKIPPED: no settlement function on this database', true, 'skipped'), ('11 SKIPPED: no settlement function on this database', true, 'skipped'), ('12 SKIPPED: no settlement function on this database', true, 'skipped');
  else
    perform pg_temp.svc('e', 5, 400); m := pg_temp.settle('e', 'center');
    insert into _r(chk, ok, detail) values ('10 a settlement of a quarter, «المركز يتحمّل»: nobody loses anything, as today, and no credit is left', m is null and pg_temp.has('e', 'doc') = 100 and pg_temp.has('e', 'ref') = 40
      and pg_temp.has('e', 'nurse') = 50 and pg_temp.has('e', 'unit') = 40 and pg_temp.acc('e', '2150') = 0 and (select status from clinic_reception.refund_settlements where invoice_id = pg_temp.w('e.i')) = 'approved', coalesce(m, pg_temp.five('e')));
    perform pg_temp.svc('f', 6, 400); m := pg_temp.settle('f', 'doctor');
    insert into _r(chk, ok, detail) values ('11 the same settlement, «تتحصّل من الطبيب»: everybody loses a quarter', m is null and pg_temp.five('f') = 'performer 75.00, referrer 30.00, home nurse 37.50, unit nurse 30.00' and pg_temp.acc('f', '2150') = 0, coalesce(m, pg_temp.five('f')));
    update clinic_reception.share_settings set others_cut_when_centre_bears = true;
    perform pg_temp.svc('g', 7, 400); m := pg_temp.settle('g', 'center');
    insert into _r(chk, ok, detail) values ('12 with the setting on: the performer keeps the whole fee, the referrer and the nurses lose a quarter', m is null and pg_temp.five('g') = 'performer 100.00, referrer 30.00, home nurse 37.50, unit nurse 30.00', coalesce(m, pg_temp.five('g')));
    update clinic_reception.share_settings set others_cut_when_centre_bears = false;
  end if;

  select count(*) into k from (select q.id from clinic_finance.entries q join clinic_finance.lines l on l.entry_id = q.id where q.created_by in (pg_temp.w('maker'), pg_temp.w('checker')) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  insert into _r(chk, ok, detail) values ('13 every entry balances and no cash account moved', k = 0 and not exists (select 1 from clinic_finance.entries q join clinic_finance.lines l on l.entry_id = q.id and l.account = '1111' where q.created_by in (pg_temp.w('maker'), pg_temp.w('checker'))), k::text);
end $$;

insert into _r(chk, ok, detail) select '14 what was in the books before is untouched: ledger, journal, drawers, open shifts', pg_temp.books() = b, b || ' -> ' || pg_temp.books() from _books;
-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_reception.note_shares_saved_defs') is null then raise exception 'هذا الملف غير مطبّق'; end if;
  for z in select * from clinic_reception.note_shares_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% تغيّرت بعد هذا الملف. تراجع عن الأحدث أولًا', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function clinic_reception.note_shares_needs();
drop table clinic_reception.note_shares_saved_defs;
drop table clinic_reception.share_settings;
-- <<< rollback <<<
insert into _r(chk, ok, detail) select '15 the rollback gives every body back, same rights', not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h), null;
insert into _r(chk, ok, detail) select '99 all', count(*) = 15 and bool_and(ok is true), count(*) filter (where ok is not true) || ' failed' from _r;
select chk, ok, detail from _r order by n;
rollback;
