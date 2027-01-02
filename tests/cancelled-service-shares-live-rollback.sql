-- LIVE dry-run of 20270103300000_cancelled_service_shares — everything ROLLS BACK. As postgres. No names, invented amounts, throwaway people (@invalid.test), no drawer and no cash.
-- Rows 01-03 show the fault with the code that is there today, the rest runs on the new one. ONLY AFTER CLOSING: it holds the finance day lock until its rollback.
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
    insert into public.admins(user_id, email, name, role, active) values (u, 'cs-' || left(u::text, 8) || '@invalid.test', (array['تجربة أنصبة الطالب', 'تجربة أنصبة المراجع'])[i], 'super_admin', true) returning id into g;
    insert into _w values ((array['maker', 'checker'])[i], g);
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
-- «على حساب الموظف» on it: approved, p_n instalments, the first p_cut of them already in an approved payroll (p_state 'approved') or in one that waits ('pending')
create function pg_temp.debt(p text, p_n int, p_cut int, p_state text) returns void language plpgsql as $f$
declare ws uuid := pg_temp.w('ws'); pe uuid; e uuid; k int; pay uuid; m date := date_trunc('month', now() at time zone 'Africa/Cairo')::date; sub text := 'zz-cs-' || left(gen_random_uuid()::text, 8); i uuid := pg_temp.w(p || '.i');
begin
  perform pg_temp.be('maker');
  insert into clinic_people.people(code, full_name, kind, finance_subject, created_by) values (left(sub, 16), 'موظف تجربة', 'employee', sub, pg_temp.w('maker')) returning id into pe;
  insert into clinic_finance.employee_debts(kind, workspace_id, patient_id, invoice_id, person_id, person_name, relation, amount, months, first_month, reason, status, requested_by, token, reviewed_by, reviewed_at)
    values ('service', ws, pg_temp.w(p || '.p'), i, pe, 'موظف تجربة', 'self', 400, p_n, m, 'تجربة', 'approved', pg_temp.w('maker'), gen_random_uuid(), pg_temp.w('checker'), now()) returning id into e;
  insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount) values (ws, i, 'employee', 400);
  perform clinic_finance.employee_debt_post(ws, 'employee_debt', e, 'تجربة', '1142', '1122', 400, jsonb_build_object('patient_id', pg_temp.w(p || '.p'), 'invoice_id', i, 'person_id', pe, 'employee_debt_id', e), pg_temp.w('maker'), null);
  for k in 1..p_n loop insert into clinic_finance.employee_debt_installments(debt_id, month, amount) values (e, (m + make_interval(months => k - 1))::date, 400.0 / p_n); end loop;
  perform clinic_finance.employee_debt_materialize(pe);
  if p_cut > 0 then
    insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token, status, reviewed_by)
      values ('payroll', sub, 'ZZ-CS-' || left(gen_random_uuid()::text, 8), 1000, jsonb_build_object('recovery', 400.0 / p_n * p_cut), pg_temp.w('maker'), gen_random_uuid(), p_state, case when p_state = 'approved' then pg_temp.w('checker') end) returning id into pay;
    update clinic_finance.employee_debt_installments set payroll_id = pay where debt_id = e and month < (m + make_interval(months => p_cut))::date;
  end if;
  insert into _w values (p || '.e', e), (p || '.pe', pe); perform pg_temp.be('-');
end $f$;
-- «إلغاء خدمة»: one files it, another approves it. Gives the error text, or null
create function pg_temp.cancel(p text) returns text language plpgsql as $f$
declare rq uuid; m text;
begin
  perform pg_temp.be('maker');
  begin
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
      values (pg_temp.w('ws'), 'service_void', pg_temp.w(p || '.i'), 0, '{}', 'خدمة اتسجلت غلط', 'تجربة', pg_temp.w('maker')) returning id into rq;
    insert into _w values (p || '.r', rq);
    perform pg_temp.be('checker');
    perform clinic_reception.review_operation_before_conditional(pg_temp.w('ws'), jsonb_build_object('id', rq, 'approve', true, 'note', 'تمام'), pg_temp.w('checker'));
  exception when others then get stacked diagnostics m = message_text; end;
  perform pg_temp.be('-'); return m;
end $f$;
-- the performer is corrected to another one, and a later correction took 100 more from the first, as «تصحيح المصدر» did
create function pg_temp.other_doctor(p text) returns void language plpgsql as $f$ declare d jsonb; ws uuid := pg_temp.w('ws'); begin
  perform pg_temp.be('maker'); d := jsonb_build_object('patient_id', pg_temp.w(p || '.p'), 'invoice_id', pg_temp.w(p || '.i'), 'order_id', pg_temp.w(p || '.o'));
  perform clinic_reception.post(ws, 'doctor_fee_reroute_out', gen_random_uuid(), 'تجربة', '2120', '5111', 100, d || jsonb_build_object('provider_id', pg_temp.w('doc')));
  perform clinic_reception.post(ws, 'doctor_fee_reroute_in', gen_random_uuid(), 'تجربة', '5111', '2120', 200, d || jsonb_build_object('provider_id', pg_temp.w('doc2')));
  perform clinic_reception.post(ws, 'doctor_fee_source_fix', gen_random_uuid(), 'تجربة', '2120', '5111', 100, d || jsonb_build_object('provider_id', pg_temp.w('doc')));
  update clinic_reception.orders set provider_id = pg_temp.w('doc2'), doctor_fee = 200 where id = pg_temp.w(p || '.o'); perform pg_temp.be('-');
end $f$;
-- the books: what a party still holds on the order (2120 less what he owes on 1194)
create function pg_temp.has(p text, p_prov text) returns numeric language sql as $f$
  select coalesce(sum(l.credit - l.debit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
   where j.dimensions->>'invoice_id' = pg_temp.w(p || '.i')::text and j.dimensions->>'provider_id' = pg_temp.w(p_prov)::text and j.source not in ('doctor_payout', 'doctor_receivable_offset') $f$;
create function pg_temp.acc(p text, p_acc text) returns numeric language sql as $f$
  select coalesce(sum(l.debit - l.credit), 0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = p_acc where j.dimensions->>'patient_id' = pg_temp.w(p || '.p')::text $f$;
create function pg_temp.five(p text) returns text language sql as $f$
  select format('performer %s, referrer %s, home nurse %s, unit nurse %s', pg_temp.has(p, 'doc'), pg_temp.has(p, 'ref'), pg_temp.has(p, 'nurse'), pg_temp.has(p, 'unit')) $f$;
create function pg_temp.owed(p text) returns numeric language sql as $f$ select coalesce(sum(amount), 0) from clinic_finance.employee_debt_installments where debt_id = pg_temp.w(p || '.e') and payroll_id is null $f$;

-- ---------- the code that is there today (undone by its own error; the results travel in the message)
do $$
declare m text; res jsonb := '[]'; msg text;
begin
  begin
    perform pg_temp.svc('a', 1, 400); m := pg_temp.cancel('a');
    res := res || jsonb_build_array(jsonb_build_array('01 today: a paid service is cancelled and the referrer keeps the share', m is null and pg_temp.has('a', 'doc') = 0 and pg_temp.has('a', 'ref') = 40, coalesce(m, pg_temp.five('a'))));
    perform pg_temp.svc('b', 2, 0); perform pg_temp.debt('b', 2, 0, null); m := pg_temp.cancel('b');
    res := res || jsonb_build_array(jsonb_build_array('02 today: a service on an employee is cancelled and the salary still loses it', m is null and pg_temp.owed('b') = 400 and pg_temp.acc('b', '1142') = 400 and pg_temp.acc('b', '2150') = -400, coalesce(m, pg_temp.owed('b')::text)));
    perform pg_temp.svc('c', 3, 400); perform pg_temp.other_doctor('c'); m := pg_temp.cancel('c');
    res := res || jsonb_build_array(jsonb_build_array('03 today: the performer was corrected, then a cancellation: the first one is left with -100', m is null and pg_temp.has('c', 'doc') = -100 and pg_temp.has('c', 'doc2') = 0, coalesce(m, pg_temp.has('c', 'doc') || ' / ' || pg_temp.has('c', 'doc2'))));
    raise exception using errcode = 'ZZ001', message = res::text;
  exception when sqlstate 'ZZ001' then get stacked diagnostics msg = message_text; end;
  insert into _r(chk, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(msg::jsonb) with ordinality z(x, o) order by o;
end $$;

-- >>> body >>>
set local lock_timeout = '5s';
do $$
declare z record;
begin
  if to_regclass('clinic_reception.order_shares_saved_defs') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regprocedure('clinic_reception.sync_referral(uuid)') is null or to_regprocedure('clinic_reception.home_nurse_sync(uuid)') is null or to_regprocedure('clinic_reception.home_unit_nurse_sync(uuid)') is null
     or to_regprocedure('clinic_reception.void_direct_apply(uuid,uuid,uuid,text)') is null or to_regclass('clinic_reception.refund_settlements') is null or to_regclass('clinic_finance.desk_payout_rx') is null
     or to_regclass('clinic_finance.employee_debt_changes') is null or to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null then
    raise exception 'طبّق أولًا نسب الإحالة والتمريض ومديونية الموظف وتسوية الاسترداد'; end if;
  -- these three are written again in full below: refused when the text on the server is not the one reviewed (main, 1/1/2027)
  for z in select * from (values ('clinic_reception.sync_referral(uuid)', 'f902aa6e397c22cb2ffad475f960f86d'), ('clinic_reception.home_nurse_sync(uuid)', '82bd9ec6802a0583cb7a51bd41c0bb3c'),
                                 ('clinic_reception.home_unit_nurse_sync(uuid)', '9893d334bff7e1a76c5c96b17fd972a1')) v(sig, h) loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(z.sig)) is distinct from z.h then raise exception 'تغيّر نص % عن النسخة المراجَعة', z.sig; end if;
  end loop;
end $$;

-- the bodies this file changes, exactly as they were
create table clinic_reception.order_shares_saved_defs(sig text primary key, def text not null, new_def text);
revoke all on clinic_reception.order_shares_saved_defs from public, anon, authenticated;
alter table clinic_reception.order_shares_saved_defs enable row level security;

-- ONE function per order: what every party holds on it now and what it should hold.
--   performer            — what the books hold (its own corrections set it); a cancelled order: 0, except a share the centre said it bears
--                          («الأتعاب على مين؟» = «المركز يتحمّل», owner 2026-12-07)
--   referrer, home_nurse, unit_nurse — the booked share, cut with the credit note / contractual cut; a cancelled order: 0
--   platform             — a figure that is read, never booked here: 0 once the order is cancelled
--   staff                — what is still to be cut from the employee's salary for it; a cancelled order: 0
create function clinic_reception.order_shares(p_order uuid)
returns table(party text, provider_id uuid, held numeric, target numeric, dims jsonb)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; i clinic_reception.invoices%rowtype; h clinic_reception.home_unit_nurse%rowtype; keep numeric := 1; gone boolean; bears numeric := 0; worth numeric; first_ref numeric; first_home numeric;
begin
  select * into o from clinic_reception.orders x where x.id = p_order;
  if not found then return; end if;
  select * into i from clinic_reception.invoices x where x.order_id = p_order and x.kind = 'service' order by x.created_at limit 1;
  select * into h from clinic_reception.home_unit_nurse x where x.order_id = p_order;
  gone := o.status = 'cancelled';
  if i.id is not null and i.amount > 0 then
    keep := greatest(0, 1 - (coalesce(i.credit_amount, 0) + coalesce((select sum(c.contractual) from clinic_reception.claims c where c.invoice_id = i.id), 0)) / i.amount);
  end if;
  if gone and i.id is not null then
    worth := clinic_reception.service_value(i.id);
    if worth > 0 then
      bears := round(coalesce(o.doctor_fee, 0) * least(1, coalesce((select sum(s.amount) from clinic_reception.refund_settlements s
                 where s.invoice_id = i.id and s.status = 'approved' and s.fee_policy = 'center'), 0) / worth), 2);
    end if;
  end if;
  return query
  with mine as (
    select j.source, j.created_at, j.dimensions d, nullif(j.dimensions->>'provider_id', '')::uuid prov, l.credit - l.debit amt, l.account acc,
           coalesce(j.dimensions->>'share_party', case when j.source like 'referral%' then 'referrer' when j.source in ('home_nurse_fee', 'home_nurse_adjust') then 'home_nurse'
                      when j.source like 'home_unit_nurse%' or j.source = 'home_nurse_retro' then 'unit_nurse' else 'performer' end) p
      from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account in ('2120', '1194')
     where j.workspace_id = o.workspace_id and j.source not in ('doctor_payout', 'doctor_receivable_offset')
       and (j.dimensions->>'order_id' = p_order::text or j.dimensions->>'invoice_id' = i.id::text
            or j.source_id = p_order and j.source in ('doctor_fee', 'referral_fee', 'referral_reversal', 'referral_restore', 'home_nurse_fee', 'home_unit_nurse_fee', 'home_nurse_retro'))),
  sums as (
    select m.p, m.prov, sum(m.amt) amt, (array_agg(m.d order by m.created_at))[1] d,
           sum(m.amt) filter (where m.source in ('referral_fee', 'home_nurse_fee') and m.acc = '2120') first_ from mine m where m.prov is not null group by 1, 2
    union all
    select 'unit_nurse', h.provider_id, 0, null, null where h.order_id is not null and not exists (select 1 from mine m where m.p = 'unit_nurse' and m.prov = h.provider_id))
  select s.p, s.prov, round(s.amt, 2),
         case when gone then case when s.p = 'performer' and s.prov = o.provider_id then greatest(0, least(s.amt, bears)) else 0 end
              when i.id is null or i.amount <= 0 then case when s.p = 'unit_nurse' and s.prov = h.provider_id then 0 else round(s.amt, 2) end
              when s.p in ('referrer', 'home_nurse') and s.first_ > 0 then round(s.first_ * keep, 2)
              when s.p = 'unit_nurse' and s.prov = h.provider_id then round(coalesce(o.net_revenue, 0) * h.rate / 100 * keep, 2)
              else round(s.amt, 2) end,
         coalesce(s.d, (select j.dimensions from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'service' and j.source_id = o.id), '{}'::jsonb)
           || jsonb_build_object('order_id', o.id, 'invoice_id', i.id, 'provider_id', s.prov) || case when s.p = 'unit_nurse' then jsonb_build_object('home_unit_nurse', true) else '{}'::jsonb end
    from sums s
  union all
  select 'platform', null::uuid, p.v, p.v, null::jsonb
    from (select case when o.status = 'completed' then clinic_reception.platform_cut(o.id, coalesce(o.net_revenue, round(o.price * o.quantity * (1 - o.discount / 100), 2))) else 0 end v) p where p.v <> 0
  union all
  select 'staff', null::uuid, q.v, case when gone then 0 else q.v end, null::jsonb
    from (select coalesce(sum(n.amount), 0) v from clinic_finance.employee_debts e join clinic_finance.employee_debt_installments n on n.debt_id = e.id
           where e.invoice_id = i.id and e.status = 'approved'
             and (n.payroll_id is null or exists (select 1 from clinic_finance.business_requests b where b.id = n.payroll_id and b.status = 'pending'))) q where q.v <> 0;
end $$;
revoke all on function clinic_reception.order_shares(uuid) from public, anon, authenticated;

-- the employee's side of a cancelled service: what was not cut from the salary yet is dropped, the last months first. What was already cut stays the patient's credit, as before.
create function clinic_reception.order_staff_debt_void(p_order uuid, p_request uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare i clinic_reception.invoices%rowtype; e clinic_finance.employee_debts%rowtype; n record; open_ numeric; cut numeric; left_ numeric; take numeric; was jsonb; total numeric := 0; me uuid := public.my_admin_id();
begin
  select * into i from clinic_reception.invoices where order_id = p_order and kind = 'service' order by created_at limit 1;
  if not found then return 0; end if;
  -- a request nobody approved yet has nothing left to pay for
  for e in select * from clinic_finance.employee_debts x where x.status = 'pending'
             and (x.invoice_id = i.id or x.invoice_id is null and x.visit_id = i.visit_id and not exists (select 1 from clinic_reception.orders k where k.visit_id = i.visit_id and k.status <> 'cancelled')) for update loop
    update clinic_finance.employee_debts set status = 'cancelled' where id = e.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(me, e.requested_by), 'employee_debt_cancel', e.id, jsonb_build_object('order_id', p_order, 'request_id', p_request, 'why', 'service_void'));
  end loop;
  for e in select * from clinic_finance.employee_debts x where x.status = 'approved' and x.invoice_id = i.id order by x.requested_at for update loop
    if exists (select 1 from clinic_finance.employee_debt_installments k join clinic_finance.business_requests b on b.id = k.payroll_id and b.status = 'pending' where k.debt_id = e.id) then
      raise exception 'هذه الخدمة على حساب موظف، وأحد أقساطها في مرتب بانتظار الاعتماد. اعتمد المرتب أو ارفضه أولًا، ثم ألغِ الخدمة' using hint = 'payroll_pending'; end if;
    select coalesce(sum(k.amount), 0) into open_ from clinic_finance.employee_debt_installments k where k.debt_id = e.id and k.payroll_id is null;
    -- the cancellation gave the patient this money as credit; only credit that is still there can close the debt
    cut := least(open_, greatest(0, round(-clinic_reception.balance(i.workspace_id, '2150', 'patient_id', i.patient_id::text), 2)));
    if cut <= 0 then continue; end if;
    was := clinic_finance.employee_debt_row(e) || jsonb_build_object('schedule', clinic_finance.employee_debt_open_schedule(e.id));
    perform clinic_reception.post(i.workspace_id, 'employee_debt_void', e.id, 'إلغاء خدمة على حساب الموظف — الباقي لا يُخصم من المرتب', '2150', '1142', cut,
      jsonb_build_object('patient_id', i.patient_id, 'invoice_id', i.id, 'order_id', p_order, 'person_id', e.person_id, 'employee_debt_id', e.id, 'request_id', p_request));
    left_ := cut;
    for n in select k.id, k.amount from clinic_finance.employee_debt_installments k where k.debt_id = e.id and k.payroll_id is null order by k.month desc loop
      exit when left_ <= 0;
      take := least(left_, n.amount); left_ := left_ - take;
      if take = n.amount then delete from clinic_finance.employee_debt_installments where id = n.id; else update clinic_finance.employee_debt_installments set amount = amount - take where id = n.id; end if;
    end loop;
    update clinic_finance.employee_debt_changes set status = 'cancelled' where debt_id = e.id and status = 'pending';
    if cut = e.amount then update clinic_finance.employee_debts set status = 'cancelled' where id = e.id; else update clinic_finance.employee_debts set amount = amount - cut where id = e.id; end if;
    -- the advance behind it («سلف العاملين») carries the same figure
    update clinic_finance.business_requests set amount = amount - cut, payload = payload || jsonb_build_object('voided', cut) where id = e.advance_id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(me, e.reviewed_by), 'employee_debt_void', e.id, jsonb_build_object('before', was, 'cut', cut, 'order_id', p_order, 'request_id', p_request));
    total := total + cut;
  end loop;
  return total;
end $$;
revoke all on function clinic_reception.order_staff_debt_void(uuid, uuid) from public, anon, authenticated;

-- brings every share of the order to its target and posts only the difference. p_parties = some of them (the follow-ups of a credit note); null = all, which is what a cancellation calls.
create function clinic_reception.order_shares_sync(p_order uuid, p_request uuid default null, p_parties text[] default null) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; s record; diff numeric; src text; sid uuid; txt text; dm jsonb; paid numeric; owed numeric;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return; end if;
  for s in select * from clinic_reception.order_shares(p_order) x where x.provider_id is not null and (p_parties is null or x.party = any(p_parties)) order by x.party, x.provider_id loop
    diff := s.held - s.target;
    if diff <> 0 then
      dm := s.dims || jsonb_build_object('share_party', s.party) || case when p_request is null then '{}'::jsonb else jsonb_build_object('request_id', p_request) end;
      sid := gen_random_uuid(); src := 'order_share_void'; txt := 'عكس نصيب في خدمة ملغاة';
      if s.party = 'performer' then
        if diff > 0 and s.provider_id = o.provider_id and p_request is not null then src := 'service_void_doctor'; sid := p_request; txt := 'عكس أتعاب خدمة ملغاة'; end if;
      elsif s.party = 'referrer' then
        src := case when diff > 0 then 'referral_reversal' else 'referral_restore' end;
        txt := case when diff > 0 then 'رد نسبة إحالة (إشعار دائن / خصم تعاقدي / إلغاء)' else 'إعادة نسبة إحالة بعد تعديل الإشعار' end;
        if not exists (select 1 from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = src and j.source_id = o.id) then sid := o.id; end if;
      elsif s.party = 'home_nurse' then
        src := 'home_nurse_adjust';
        txt := case when diff > 0 then 'رد أتعاب ممرض/ة الزيارة المنزلية (إشعار دائن / خصم تعاقدي / إلغاء)' else 'إعادة أتعاب ممرض/ة الزيارة المنزلية بعد تعديل الإشعار' end;
      else
        src := 'home_unit_nurse_adjust';
        txt := case when diff > 0 then 'رد نسبة ممرض/ة زيارة منزلية (إشعار دائن / خصم تعاقدي / إلغاء)' else 'نسبة ممرض/ة زيارة منزلية' end;
      end if;
      if diff > 0 then perform clinic_reception.post(o.workspace_id, src, sid, txt, '2120', '5111', diff, dm);
      else perform clinic_reception.post(o.workspace_id, src, sid, txt, '5111', '2120', -diff, dm); end if;
    end if;
    -- a share already paid out is collected from the coming dues (owner 2026-12-06). The performer's shows by itself in clinic_finance.doctor_debts; the others get their own line.
    if o.status = 'cancelled' and p_parties is null and s.party <> 'performer' then
      select coalesce(sum(k.fee), 0) into paid from clinic_finance.desk_payout_rx k join clinic_finance.doctor_payouts dp on dp.id = k.payout_id and dp.status = 'approved'
        join clinic_reception.providers pr on pr.id = s.provider_id and pr.doctor_key = k.doctor_key where k.rx_invoice_id = nullif(s.dims->>'invoice_id', '')::uuid;
      select greatest(0, paid - s.target) - coalesce(sum(l.debit), 0) into owed from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '1194'
       where j.workspace_id = o.workspace_id and j.source <> 'doctor_receivable_offset' and j.dimensions->>'invoice_id' = s.dims->>'invoice_id' and j.dimensions->>'provider_id' = s.provider_id::text;
      if owed > 0 then
        perform clinic_reception.post(o.workspace_id, 'doctor_receivable_share_void', gen_random_uuid(), 'نصيب صُرف في خدمة أُلغيت — يُخصم من المستحقات القادمة', '1194', '2120', owed,
          s.dims || jsonb_build_object('share_party', s.party, 'void_request', p_request));
      end if;
    end if;
  end loop;
  if o.status = 'cancelled' and p_parties is null then
    perform clinic_reception.order_staff_debt_void(p_order, p_request);
    if exists (select 1 from clinic_reception.order_shares(p_order) x where x.provider_id is not null and x.held <> x.target) then raise exception 'لم يرجع أحد أنصبة الخدمة الملغاة إلى صفر. أبلغ الحسابات'; end if;
  end if;
end $$;
revoke all on function clinic_reception.order_shares_sync(uuid, uuid, text[]) from public, anon, authenticated;

insert into clinic_reception.order_shares_saved_defs(sig, def) select s, pg_get_functiondef(s::regprocedure)
  from unnest(array['clinic_reception.sync_referral(uuid)', 'clinic_reception.home_nurse_sync(uuid)', 'clinic_reception.home_unit_nurse_sync(uuid)']) s;
-- the three old formulas are gone: their names stay because the triggers call them. A replaced function keeps the rights it has
-- grant-decision: clinic_reception.sync_referral
-- grant-decision: clinic_reception.home_nurse_sync
-- grant-decision: clinic_reception.home_unit_nurse_sync
create or replace function clinic_reception.sync_referral(p_invoice uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare o uuid;
begin
  select x.order_id into o from clinic_reception.invoices x join clinic_reception.journal j on j.workspace_id = x.workspace_id and j.source = 'referral_fee' and j.source_id = x.order_id where x.id = p_invoice;
  if o is not null then perform clinic_reception.order_shares_sync(o, null, array['referrer']); end if;
end $$;
create or replace function clinic_reception.home_nurse_sync(p_order uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform clinic_reception.order_shares_sync(p_order, null, array['home_nurse']); end $$;
create or replace function clinic_reception.home_unit_nurse_sync(p_order uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform clinic_reception.order_shares_sync(p_order, null, array['unit_nurse']); end $$;

-- the two ways a performed service is cancelled lose their own fee line and call the one function, after the order is cancelled
do $$
declare z record; d text; p text; f regprocedure; c int;
begin
  for z in select * from (values
      ('the approved cancellation', 'clinic_reception', $a$  fee:=case when i.amount>0 then round(coalesce(o.doctor_fee,0)*r.amount/i.amount,2) else 0 end;
  if fee>0 then perform clinic_reception.post(p_workspace,'service_void_doctor',r.id,'عكس أتعاب خدمة ملغاة','2120','5111',fee,dims||jsonb_build_object('provider_id',o.provider_id));end if;
  update clinic_reception.orders set status='cancelled' where id=o.id;$a$,
       $b$  update clinic_reception.orders set status='cancelled' where id=o.id;
  perform clinic_reception.order_shares_sync(o.id,r.id);$b$),
      ('the uncollected cancellation', 'clinic_reception', $a$  fee := coalesce(o.doctor_fee, 0);
  if fee > 0 then
    perform clinic_reception.post(x.workspace_id, 'service_void_doctor', rq, 'عكس أتعاب خدمة ملغاة', '2120', '5111', fee, dims || jsonb_build_object('provider_id', o.provider_id));
  end if;
  update clinic_reception.orders set status = 'cancelled' where id = o.id;$a$,
       $b$  update clinic_reception.orders set status = 'cancelled' where id = o.id;
  perform clinic_reception.order_shares_sync(o.id, rq);$b$),
      ('the referral report', 'report', $a$select j.source_id order_id, sum(l.credit - l.debit) fee from clinic_reception.journal j$a$,
       $b$select coalesce(nullif(j.dimensions->>'order_id', '')::uuid, j.source_id) order_id, sum(l.credit - l.debit) fee from clinic_reception.journal j$b$),
      ('the referral report, grouping', 'report', $a$where j.source in ('referral_fee', 'referral_reversal', 'referral_restore') group by j.source_id),$a$,
       $b$where j.source in ('referral_fee', 'referral_reversal', 'referral_restore') group by 1),$b$)) v(what, area, a, b) loop
    select count(*), min(q.oid::regprocedure::text) into c, p from pg_proc q join pg_namespace n on n.oid = q.pronamespace
     where q.prokind = 'f' and (z.area = 'clinic_reception' and n.nspname = 'clinic_reception' or z.area = 'report' and n.nspname in ('public', 'ro_inner')) and position(z.a in q.prosrc) > 0;
    if c <> 1 then raise exception 'تغيّرت نقطة الربط: % (%)', z.what, c; end if;
    f := p::regprocedure; d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, z.a, ''))) / length(z.a) <> 1 then raise exception 'تغيّرت نقطة الربط: %', z.what; end if;
    insert into clinic_reception.order_shares_saved_defs(sig, def) values (p, d) on conflict (sig) do nothing;
    execute replace(d, z.a, z.b);
  end loop;
  update clinic_reception.order_shares_saved_defs s set new_def = pg_get_functiondef(s.sig::regprocedure);
end $$;
-- <<< body <<<

insert into _r(chk, ok, detail) select '04 only the named functions changed, with the same rights', count(*) = 6 and bool_and(substr(b.h, 33) = substr(pg_temp.fh(b.oid), 33)), string_agg(b.sig, ', ')
  from _before b where pg_temp.fh(b.oid) is distinct from b.h;

do $$
declare m text; ws uuid := pg_temp.w('ws'); n numeric; k int; po uuid; e clinic_finance.employee_debts%rowtype;
begin
  perform pg_temp.svc('a', 1, 400);
  select coalesce(sum(s.held), 0) into n from clinic_reception.order_shares(pg_temp.w('a.o')) s where s.provider_id is not null;
  insert into _r(chk, ok, detail) values ('05 one list has every party before the cancellation', n = 230 and not exists (select 1 from clinic_reception.order_shares(pg_temp.w('a.o')) s where s.held <> s.target), n::text);
  select count(*) into k from clinic_finance.month_end_lines('vezeeta', (now() - interval '40 days')::date, now()::date); m := pg_temp.cancel('a');
  insert into _r(chk, ok, detail) values ('06 paid, then cancelled: performer, referrer and both nurses are at 0, and the patient has the 400 as credit',
    m is null and pg_temp.has('a', 'doc') = 0 and pg_temp.has('a', 'ref') = 0 and pg_temp.has('a', 'nurse') = 0 and pg_temp.has('a', 'unit') = 0 and pg_temp.acc('a', '2150') = -400 and pg_temp.acc('a', '5111') = 0, coalesce(m, pg_temp.five('a')));
  insert into _r(chk, ok, detail) values ('07 the platform: the cancelled order gives it nothing and leaves its month',
    not exists (select 1 from clinic_reception.order_shares(pg_temp.w('a.o')) s where s.party = 'platform')
    and (select count(*) from clinic_finance.month_end_lines('vezeeta', (now() - interval '40 days')::date, now()::date)) = k - case when k > 0 then 1 else 0 end, k::text);

  perform pg_temp.svc('b', 2, 0); perform pg_temp.debt('b', 2, 0, null); m := pg_temp.cancel('b'); select * into e from clinic_finance.employee_debts where id = pg_temp.w('b.e');
  insert into _r(chk, ok, detail) values ('08 on an employee, nothing cut yet: no instalment is left, the advance is 0, no credit is made from it', m is null and pg_temp.owed('b') = 0 and e.status = 'cancelled' and pg_temp.acc('b', '1142') = 0 and pg_temp.acc('b', '2150') = 0
    and clinic_finance.employee_advance((select finance_subject from clinic_people.people where id = pg_temp.w('b.pe'))) = 0 and not exists (select 1 from clinic_reception.order_shares(pg_temp.w('b.o')) s where s.held <> 0), coalesce(m, pg_temp.owed('b') || ' ' || e.status));
  perform pg_temp.svc('d', 4, 0); perform pg_temp.debt('d', 4, 1, 'approved'); m := pg_temp.cancel('d'); select * into e from clinic_finance.employee_debts where id = pg_temp.w('d.e');
  insert into _r(chk, ok, detail) values ('09 one instalment of four was cut: the other three are dropped, what was cut stays the patient credit', m is null and pg_temp.owed('d') = 0 and e.status = 'approved' and e.amount = 100 and pg_temp.acc('d', '2150') = -100 and pg_temp.acc('d', '1142') = 100
    and clinic_finance.employee_advance((select finance_subject from clinic_people.people where id = pg_temp.w('d.pe'))) = 0, coalesce(m, e.amount || ' ' || pg_temp.acc('d', '2150')));
  perform pg_temp.svc('f', 5, 0); perform pg_temp.debt('f', 2, 1, 'pending'); m := pg_temp.cancel('f');
  insert into _r(chk, ok, detail) values ('10 an instalment inside a payroll that waits: refused with the reason, nothing changes', m like '%مرتب بانتظار الاعتماد%' and (select status from clinic_reception.orders where id = pg_temp.w('f.o')) = 'completed' and pg_temp.owed('f') = 200 and pg_temp.has('f', 'ref') = 40, m);

  perform pg_temp.svc('g', 6, 400); perform pg_temp.other_doctor('g'); m := pg_temp.cancel('g');
  insert into _r(chk, ok, detail) values ('11 the performer was corrected, then a cancellation: both performers are at 0', m is null and pg_temp.has('g', 'doc') = 0 and pg_temp.has('g', 'doc2') = 0, coalesce(m, pg_temp.has('g', 'doc') || ' / ' || pg_temp.has('g', 'doc2')));

  perform pg_temp.svc('h', 7, 0); perform pg_temp.be('maker'); update clinic_reception.invoices set credit_amount = 100 where id = pg_temp.w('h.i'); perform pg_temp.be('-');
  insert into _r(chk, ok, detail) values ('12 a credit note of a quarter: the same cut as before for the referrer and the nurses', pg_temp.has('h', 'ref') = 30 and pg_temp.has('h', 'nurse') = 37.50 and pg_temp.has('h', 'unit') = 30 and pg_temp.has('h', 'doc') = 100, pg_temp.five('h'));
  perform pg_temp.be('maker'); update clinic_reception.invoices set credit_amount = 0 where id = pg_temp.w('h.i'); update clinic_reception.invoices set credit_amount = 200 where id = pg_temp.w('h.i'); perform pg_temp.be('-');
  insert into _r(chk, ok, detail) values ('13 the note changes again: the referrer follows the second time too', pg_temp.has('h', 'ref') = 20 and pg_temp.has('h', 'nurse') = 25 and pg_temp.has('h', 'unit') = 20
    and not exists (select 1 from clinic_reception.referral_issues where order_id = pg_temp.w('h.o') and resolved_at is null), pg_temp.five('h'));

  -- the performer and the referrer were paid out before the cancellation
  perform pg_temp.svc('j', 8, 400); perform pg_temp.be('checker');
  for k in 1..2 loop
    insert into clinic_finance.doctor_payouts(doctor_key, gross, withheld, method, reference, period_from, period_to, payload, created_by, token, status, reviewed_by, reviewed_at)
      select doctor_key, case k when 1 then 100 else 40 end, 0, 'bank', 'ZZ-CS-' || left(gen_random_uuid()::text, 8), now()::date, now()::date, '{}', pg_temp.w('maker'), gen_random_uuid(), 'approved', pg_temp.w('checker'), now()
        from clinic_reception.providers where id = pg_temp.w(case k when 1 then 'doc' else 'ref' end) returning id into po;
    insert into clinic_finance.desk_payout_rx(payout_id, rx_invoice_id, doctor_key, fee) select po, pg_temp.w('j.i'), doctor_key, case k when 1 then 100 else 40 end from clinic_reception.providers where id = pg_temp.w(case k when 1 then 'doc' else 'ref' end);
  end loop;
  perform pg_temp.be('-'); m := pg_temp.cancel('j');
  insert into _r(chk, ok, detail) values ('14 paid out before the cancellation: the share is 0 and the referrer owes the 40 back from the coming dues, once', m is null and pg_temp.has('j', 'ref') = 0 and pg_temp.has('j', 'doc') = 0
    and (select sum(l.debit) from clinic_reception.journal q join clinic_reception.journal_lines l on l.entry_id = q.id and l.account = '1194' where q.dimensions->>'invoice_id' = pg_temp.w('j.i')::text) = 40, coalesce(m, pg_temp.five('j')));
  perform pg_temp.be('checker'); perform clinic_reception.order_shares_sync(pg_temp.w('j.o'), pg_temp.w('j.r')); perform pg_temp.be('-');
  insert into _r(chk, ok, detail) values ('15 calling the function again posts nothing', (select count(*) from clinic_reception.journal q where q.dimensions->>'invoice_id' = pg_temp.w('j.i')::text and q.source = 'doctor_receivable_share_void') = 1 and pg_temp.has('j', 'ref') = 0, null);

  -- the approved settlement said the centre bears the fee of the half it gave back
  perform pg_temp.svc('q', 9, 400); perform pg_temp.be('checker');
  insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by, reviewed_by)
    values (ws, 'credit_note', pg_temp.w('q.i'), 200, '{}', 'تجربة تسوية', 'تجربة', 'approved', pg_temp.w('maker'), pg_temp.w('checker')) returning id into po;
  insert into clinic_reception.refund_settlements(workspace_id, token, request_id, invoice_id, amount, paid_at, paid_by, channel, reason_kind, reason, fee_policy, timing, quote, status, created_by)
    values (ws, gen_random_uuid(), po, pg_temp.w('q.i'), 200, now(), pg_temp.w('maker'), 'pocket', 'other', 'تجربة تسوية', 'center', 'other_day', '{}', 'approved', pg_temp.w('maker'));
  perform pg_temp.be('-'); m := pg_temp.cancel('q');
  insert into _r(chk, ok, detail) values ('16 «المركز يتحمّل» on half of it, then a cancellation: that half of the fee stays with the performer, the others are at 0',
    m is null and pg_temp.has('q', 'doc') = 50 and pg_temp.has('q', 'ref') = 0 and pg_temp.has('q', 'nurse') = 0 and pg_temp.has('q', 'unit') = 0, coalesce(m, pg_temp.five('q')));

  select count(*) into k from (select q.id from clinic_finance.entries q join clinic_finance.lines l on l.entry_id = q.id where q.created_by in (pg_temp.w('maker'), pg_temp.w('checker')) group by 1 having sum(l.debit) <> sum(l.credit)) z;
  insert into _r(chk, ok, detail) values ('17 every entry balances and no cash account moved', k = 0 and not exists (select 1 from clinic_finance.entries q join clinic_finance.lines l on l.entry_id = q.id and l.account = '1111' where q.created_by in (pg_temp.w('maker'), pg_temp.w('checker'))), k::text);
end $$;

insert into _r(chk, ok, detail) select '18 what was in the books before is untouched: ledger, journal, drawers, open shifts', pg_temp.books() = b, b || ' -> ' || pg_temp.books() from _books;
insert into _r(chk, ok, detail) select '19 no drawer and no safe got or lost a pound from this run', coalesce(sum(l.debit - l.credit), 0) = 0, coalesce(sum(l.debit - l.credit), 0)::text
  from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_by in (pg_temp.w('maker'), pg_temp.w('checker')) and l.account in (select g.account_code from clinic_finance.registers g);
-- >>> rollback >>>
do $$
declare z record;
begin
  if to_regclass('clinic_reception.order_shares_saved_defs') is null then raise exception 'هذا الملف غير مطبّق'; end if;
  for z in select * from clinic_reception.order_shares_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% تغيّرت بعد هذا الملف. تراجع عن الأحدث أولًا', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function clinic_reception.order_shares_sync(uuid, uuid, text[]);
drop function clinic_reception.order_staff_debt_void(uuid, uuid);
drop function clinic_reception.order_shares(uuid);
drop table clinic_reception.order_shares_saved_defs;
-- <<< rollback <<<
insert into _r(chk, ok, detail) select '20 the rollback gives every body back, same rights',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h) and to_regprocedure('clinic_reception.order_shares(uuid)') is null, null;
insert into _r(chk, ok, detail) select '99 all', bool_and(ok is true), count(*) filter (where ok is not true) || ' failed' from _r;
select chk, ok, detail from _r order by n;
rollback;
