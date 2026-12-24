// ci:fast
// 20261224110000 «الاستقبال يصرف للطبيب من غير اعتماد لو المبلغ زي السيستم» (owner 2026-12-24) on PGlite: the real desk payout chain
// (live bodies of the balance / payable / request functions + 20261210140000 + 20261211100000 + the real review layer) with stand-ins around
// it. A full cash day: matching request pays at once and records nobody else; retries and a second receptionist pay once; changed amount,
// removed case or accounts ≠ desk → approval; short cash (also cash on its way to a colleague) → refused with what is missing; float;
// a case cancelled after the payout; an old tab; exact rollback. INVENTED data.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8'), M = n => R('supabase/migrations/' + fs.readdirSync('supabase/migrations').find(x => x.startsWith(n)));
const MIG = M('20261224110000'), RB = R('supabase/rollbacks/20261224110000_desk_payout_auto.rollback.sql');
const SRC = R('tests/doctor-balance-per-branch-sql.cjs');
const between = (s, a, b) => { const i = s.indexOf(a); assert(i >= 0, a); const j = s.indexOf(b, i); assert(j > i, b); return s.slice(i, j); };
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = U(2), ZM = 'b0000000-0000-4000-8000-000000000002', SA = U(1), FM = U(102), ACC = U(3), REC = U(4), REC2 = U(5), ZREC = REC2;
const WS = U(10), WS2 = U(11), PR1 = U(20), PR2 = U(21), PR1Z = U(22), REG_S = U(30), REG_Z = U(31), SH_S = U(32), SH_Z = U(33), SH_2 = U(34);
const RX1 = U(40), RX2 = U(41), RX3 = U(42), RX4 = U(43), RX5 = U(44), D1 = 'EMP-1', D2 = 'EMP-2';
const MARK = 'صُرف تلقائي — مطابق للسيستم';
(async () => {
  const db = new PGlite();
  // the per-branch test's fixture schema, with the money parts below made real (a ledger instead of constants)
  const base = between(SRC, 'await db.exec(`set check_function_bodies = off;', "  const fee = async").replace('await db.exec(`', '').replace(/`\);\s*$/, '');
  await db.exec(new Function('SA', 'FM', 'ACC', 'REC', 'ZREC', 'SONO', 'ZM', 'WS', 'WS2', 'PR1', 'PR2', 'PR1Z', 'REG_S', 'REG_Z', 'SH_S', 'SH_Z', 'RX1', 'RX2', 'RX3', 'RX4', 'D1', 'D2', 'U', 'return `' + base + '`')(
    SA, FM, ACC, REC, ZREC, SONO, ZM, WS, WS2, PR1, PR2, PR1Z, REG_S, REG_Z, SH_S, SH_Z, RX1, RX2, RX3, RX4, D1, D2, U));
  await db.exec(R('tests/fixtures/doctor-balance-branch-live.sql'));
  await db.exec(M('20261210140000'));
  await db.exec(M('20261211100000'));
  const pick = (sql, name) => { const m = new RegExp('create (?:or replace )?function ' + name.replace(/\./g, '\\.') + '\\(').exec(sql); assert(m, name); const t = sql.slice(m.index), q = /as (\$\w*\$)/.exec(t)[1], e = t.indexOf(q, t.indexOf(q) + q.length); return t.slice(0, e + q.length); };
  await db.exec(`set check_function_bodies = off; delete from public.admin_branches; delete from clinic_finance.doctor_payouts;
    insert into clinic_reception.invoices(id, invoice_no, amount) values ('${RX5}','5',900) on conflict do nothing;
    alter table clinic_finance.shifts add column if not exists opened_at timestamptz default now();
    insert into clinic_finance.shifts(id, register_id, cashier_id, status, branch_id) values ('${SH_2}','${REG_S}','${REC2}','open','${SONO}');
    insert into clinic_reception.shifts(workspace_id, cashier_id, status, finance_shift_id) values ('${WS}','${REC2}','open','${SH_2}');
    create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, description text, shift_id uuid, created_by uuid, created_at timestamptz default clock_timestamp());
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table test_transit(shift_id uuid, amount numeric); create table test_float(bal numeric); insert into test_float values (0);
    create table test_day(inv uuid primary key, d date);
    drop function clinic_finance.shift_cash(uuid);
    create function clinic_finance.shift_cash(s uuid) returns numeric language sql stable as $$ select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.shift_id = s and l.account = '1111' $$;
    create function clinic_finance.cash_limit(s uuid) returns numeric language sql stable as $$ select greatest(0, clinic_finance.shift_cash(s)) $$;
    create function clinic_finance.shift_in_transit(s uuid) returns numeric language sql stable as $$ select coalesce(sum(amount), 0) from public.test_transit where shift_id = s $$;
    create or replace function clinic_finance.float_balance(f uuid) returns numeric language sql stable as $$ select bal from public.test_float $$;
    create function clinic_finance.uuid_or_null(t text) returns uuid language plpgsql immutable as $$ begin return t::uuid; exception when others then return null; end $$;
    create function clinic_finance.workday_case(p uuid) returns jsonb language sql stable as $$ select coalesce((select jsonb_build_object('work_day', d) from public.test_day where inv = p), '{}'::jsonb) $$;
    create function clinic_finance.register_direction(s uuid, k text) returns void language plpgsql as $$ begin raise exception 'الخزينة دي استلام فقط'; end $$;
    create function public.clinic_finance_entry_people(p_entries uuid[]) returns jsonb language sql stable security definer as $$ select '{}'::jsonb $$;
    ${pick(M('20261118030000'), 'clinic_finance.desk_payout_from_collection')};
    drop function clinic_finance.post(text,uuid,text,uuid,text,text,numeric);
    -- a collection drawer: pays only a desk payout, never above its cash (as the live post does)
    create function clinic_finance.post(p_source text, p_source_id uuid, p_description text, p_shift uuid, p_debit text, p_credit text, p_amount numeric) returns uuid language plpgsql security definer as $$ declare v uuid; begin
      if p_credit = '1111' and not (p_source = 'doctor_payment' and clinic_finance.desk_payout_from_collection(p_source_id, p_shift)) then perform clinic_finance.register_direction(p_shift, 'pay'); end if;
      if p_credit = '1111' and p_amount > clinic_finance.cash_limit(p_shift) then raise exception 'الكاش المتاح لا يكفي'; end if;
      insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values (p_source, p_source_id, p_description, p_shift, public.my_admin_id()) returning id into v;
      insert into clinic_finance.lines values (v, p_debit, p_amount, 0), (v, p_credit, 0, p_amount); return v; end $$;`);
  // the intermediate treasury's alert, as a counter
  await db.exec(`create table test_alerts(id uuid, status text); create function clinic_finance.intermediate_alert() returns trigger language plpgsql as $$ begin insert into public.test_alerts values (new.id, new.status); return new; end $$;
    create trigger intermediate_alert_doctor after insert on clinic_finance.doctor_payouts for each row execute function clinic_finance.intermediate_alert();`);
  // the other sources the statement's people list reads: empty here
  for (const [t, c] of [['supplier_actions', 'created_by uuid, reviewed_by uuid'], ['month_end_settlements', 'created_by uuid, reviewed_by uuid'], ['treasury_transfers', 'created_by uuid, reviewed_by uuid'], ['peer_handovers', 'created_by uuid, decided_by uuid'],
    ['instapay_deposits', 'created_by uuid, reviewed_by uuid'], ['drawer_requests', 'requested_by uuid, approved_by uuid'], ['cash_vouchers', 'created_by uuid, reviewed_by uuid'], ['business_requests', 'created_by uuid, reviewed_by uuid'], ['partner_moves', 'created_by uuid, reviewed_by uuid'],
    ['employee_debts', 'requested_by uuid, reviewed_by uuid'], ['advance_uses', 'created_by uuid, reviewed_by uuid'], ['manual_batches', 'created_by uuid, reviewed_by uuid'], ['pos_settlements', 'created_by uuid, reviewed_by uuid'], ['ec_claim_payments', 'created_by uuid, reviewed_by uuid'], ['cash_cases', 'settle_by uuid, settle_reviewed_by uuid']])
    await db.exec(`create table clinic_finance.${t}(id uuid, ${c})`);
  await db.exec(`alter table clinic_finance.doctor_contracts add created_at timestamptz default now(); alter table clinic_finance.requests add id uuid, add created_by uuid, add reviewed_by uuid; alter table clinic_finance.float_moves add decided_by uuid;
    alter table clinic_reception.journal add actor_id uuid; alter table clinic_reception.requests add created_by uuid, add reviewed_by uuid;
    create function clinic_finance.can_view_books() returns boolean language sql stable as $$ select clinic_finance.allowed('review') $$;`);
  const JSONM = M('20261119010000'), REV = M('20261127140000'), PPL = M('20261206710000'), PART = M('20261205200000');
  await db.exec(pick(JSONM, 'clinic_finance.desk_payout_json').replace('create function', 'create or replace function') + ';');
  await db.exec(`drop function public.clinic_finance_entry_people(uuid[]);` + pick(PPL, 'public.clinic_finance_entry_people') + ';' + pick(PART, 'public.clinic_finance_doctor_payout_receipt') + ';');
  // as live since 20261218610000: the public name is a thin read-only shell, the body sits in ro_inner
  await db.exec(`create schema ro_inner; revoke all on schema ro_inner from public;
    alter function public.clinic_finance_entry_people(uuid[]) set schema ro_inner; revoke all on function ro_inner.clinic_finance_entry_people(uuid[]) from public;
    create function public.ro_shape(p text, j jsonb) returns jsonb language sql stable as $$ select j $$;
    create function public.clinic_finance_entry_people(p_entries uuid[]) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$begin return public.ro_shape('finance', ro_inner.clinic_finance_entry_people($1)); end$$;`);
  await db.exec(between(REV, 'create table clinic_finance.desk_payout_review', 'alter table clinic_finance.desk_payout_review enable') + pick(REV, 'clinic_finance.desk_review_merge') + ';');
  // the live chain around the real body: held-cases layer → review layer → before_review
  await db.exec(`drop function clinic_finance.doctor_payout_before_held_cases(text,jsonb,uuid);` + pick(REV, 'public.clinic_reception_doctor_payout').replace('public.clinic_reception_doctor_payout(', 'clinic_finance.doctor_payout_before_held_cases(') + ';');
  const one = async (who, sql, p) => { await db.query("select set_config('test.me',$1,false)", [who || '']); return (await db.query(sql, p)).rows[0].v; };
  const q1 = async (sql, p) => (await db.query(sql, p)).rows[0];
  let k = 700; const key = () => U(++k);
  const call = (who, a, p, t) => one(who, 'select public.clinic_reception_doctor_payout($1,$2::jsonb,$3) v', [a, JSON.stringify(Object.assign({ workspace_id: WS }, p)), t || key()]);
  const ask = (who, p, t) => call(who, 'request', Object.assign({ provider_id: PR1 }, p), t);
  const cash = async s => Number((await q1('select clinic_finance.shift_cash($1) v', [s])).v);
  const fund = (s, n) => db.query(`with e as (insert into clinic_finance.entries(source, shift_id) values ('collection', $1) returning id) insert into clinic_finance.lines select id, '1111', $2, 0 from e`, [s, n]);
  const fee = (pr, inv, amt) => db.query(`with j as (insert into clinic_reception.journal(workspace_id, source, dimensions) values ('${WS}','doctor_fee', jsonb_build_object('provider_id',$1::text,'invoice_id',$2::text)) returning id)
    insert into clinic_reception.journal_lines(entry_id, account, credit, debit) select id, '2120', greatest($3::numeric, 0), greatest(-$3::numeric, 0) from j`, [pr, inv, amt]);
  const count = async () => Number((await q1("select count(*) v from clinic_finance.entries where source = 'doctor_payment'")).v);
  const SIGS = ['public.clinic_reception_doctor_payout(text,jsonb,uuid)', 'clinic_finance.desk_payout_from_collection(uuid,uuid)', 'clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)',
    'public.clinic_finance_doctor_payout_receipt(uuid)', 'public.clinic_finance_entry_people(uuid[])', 'ro_inner.clinic_finance_entry_people(uuid[])', 'clinic_finance.doctor_accounts()'];
  const defs = async () => { const o = {}; for (const s of SIGS) o[s] = (await q1('select pg_get_functiondef($1::regprocedure) v', [s])).v; return o; };
  const before = await defs();
  const accounts = async () => (await one(FM, 'select clinic_finance.doctor_accounts() v')).doctors.find(x => x.doctor_key === D1);

  // the doctor: 1000 collected, 300 waiting for the patient
  await fee(PR1, RX1, 1000); await fee(PR1, RX2, 300);
  assert.equal(Number((await accounts()).payable_now), 1300, 'before: the accounts list ignores the reception case still waiting');
  await db.exec(MIG);
  await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  let a = await accounts(); assert.equal(Number(a.payable_now), 1000, 'the list = what the desk pays'); assert.equal(Number(a.waiting), 300); assert.equal(Number(a.waiting_invoices), 1);

  // the day starts: not enough cash → refused with what is missing, nothing saved
  await fund(SH_S, 700);
  await assert.rejects(() => ask(REC, { expected: 1000 }), /في الدرج 700 والمطلوب للدكتور 1000 — ناقص 300/);
  assert.equal((await q1('select count(*)::int v from clinic_finance.doctor_payouts')).v, 0);
  // cash on its way to a colleague is not his to pay
  await fund(SH_S, 800); await db.query('insert into test_transit values ($1, 600)', [SH_S]);
  await assert.rejects(() => ask(REC, { expected: 1000 }), /في الدرج 900 .* ناقص 100/);
  await db.exec('delete from test_transit');
  // shown ≠ computed → refused, nothing saved
  await assert.rejects(() => ask(REC, { expected: 1300 }), /المبلغ اتغيّر .*كان 1300 وبقى 1000/);
  assert.equal((await q1('select count(*)::int v from clinic_finance.doctor_payouts')).v, 0);
  // matching → approved and posted in the same call, nobody else's name on it
  const t1 = key(); let r = await ask(REC, { expected: 1000 }, t1);
  assert.equal(r.status, 'approved'); assert.equal(r.auto, true); assert.equal(r.reviewed_by, 'السيستم — المبلغ مطابق'); assert.equal(r.review_note, MARK); assert.equal(r.requested_by, 'استقبال');
  let row = await q1('select * from clinic_finance.doctor_payouts where id = $1', [r.id]); assert.equal(row.reviewed_by, null); assert.equal(row.created_by, REC);
  const ent = await q1("select * from clinic_finance.entries where source = 'doctor_payment'"); assert.equal(ent.shift_id, SH_S); assert.equal(ent.created_by, REC); assert.match(ent.description, new RegExp(MARK));
  assert.deepEqual((await db.query('select account, debit::int d, credit::int c from clinic_finance.lines where entry_id = $1 order by account', [ent.id])).rows, [{ account: '1111', d: 0, c: 1000 }, { account: '2120', d: 1000, c: 0 }]);
  assert.equal(await cash(SH_S), 500);
  // retry of the same press, then a second press, then the second receptionist: paid once
  assert.equal((await ask(REC, { expected: 1000 }, t1)).id, r.id);
  await assert.rejects(() => ask(REC, { expected: 1000 }), /مفيش مبلغ مستحق/);
  await fund(SH_2, 5000); await assert.rejects(() => ask(REC2, { expected: 1000 }), /مفيش مبلغ مستحق/);
  assert.equal(await count(), 1); assert.equal(await cash(SH_2), 5000);
  // hand-over as before; who made / approved it in the statement and on the accounts' receipt
  assert.ok((await call(REC, 'handover', { id: r.id })).handed_at);
  const ppl = await one(FM, 'select public.clinic_finance_entry_people(array[$1]::uuid[]) v', [ent.id]);
  assert.equal(ppl[ent.id].made_by, 'استقبال'); assert.equal(ppl[ent.id].approved_by, 'السيستم — المبلغ مطابق');

  const rc = await one(FM, 'select public.clinic_finance_doctor_payout_receipt($1) v', [r.id]);
  assert.equal(rc.reviewed_by_name, 'السيستم — المبلغ مطابق'); assert.equal(rc.created_by_name, 'استقبال'); assert.equal(rc.lines.length, 1);

  // the waiting patient pays: only the new 300, by the second receptionist from HIS drawer
  await db.exec(`update clinic_reception.invoices set due_amt = 0 where id = '${RX2}'`);
  r = await ask(REC2, { expected: 300 }); assert.equal(r.auto, true); assert.equal(await cash(SH_2), 4700); assert.equal(await cash(SH_S), 500);

  // changed by the employee → the approval of today
  await fee(PR1, RX3, 400); await fee(PR1, RX4, 500);
  r = await ask(REC2, { expected: 700, gross: 700, note: 'الدكتور طلب أقل' });
  assert.equal(r.status, 'pending'); assert.equal(r.auto, false); assert.equal(r.auto_reason, 'edited'); assert.equal(await cash(SH_2), 4700);
  await assert.rejects(() => ask(REC, { expected: 900 }), /طلب صرف معلّق/);
  await assert.rejects(() => call(REC2, 'approve', { id: r.id }), /للمدير المالي/);
  await call(FM, 'reject', { id: r.id, note: 'اطلبه كامل' });
  r = await ask(REC2, { expected: 500, remove: [RX3], note: 'حالة هتتراجع' }); assert.equal(r.status, 'pending'); assert.equal(r.auto_reason, 'edited'); await call(FM, 'reject', { id: r.id, note: 'اطلبه كامل' });
  // work days: whole days left out with the picker = the system's amount; exact days only
  await db.exec(`insert into test_day values ('${RX3}','2026-12-20'),('${RX4}','2026-12-21')`);
  const day = { expected: 500, remove: [RX3], note: 'صرف يوم الشغل', work_from: '2026-12-21', work_to: '2026-12-21' };
  r = await ask(REC2, Object.assign({}, day, { work_from: '2026-12-20' })); assert.equal(r.status, 'pending', 'a case of a chosen day removed by hand'); await call(FM, 'reject', { id: r.id, note: 'تجربة' });
  r = await ask(REC2, Object.assign({}, day, { work_from: '2026-12-19', work_to: '2026-12-19' })); assert.equal(r.status, 'pending', 'a case outside the chosen days kept'); await call(FM, 'reject', { id: r.id, note: 'تجربة' });
  r = await ask(REC2, day); assert.equal(r.auto, true); assert.equal(Number(r.gross), 500); assert.equal(await cash(SH_2), 4200);
  // «طلب مستني اعتمادك»: one alert for every request that waited, none for one that paid itself
  const al = (await db.query(`select q.id, d.auto, (select count(*)::int from public.test_alerts a where a.id = q.id) n from clinic_finance.doctor_payouts q join clinic_finance.desk_payouts d on d.payout_id = q.id`)).rows;
  assert(al.some(x => x.auto) && al.some(x => !x.auto)); for (const x of al) assert.equal(x.n, x.auto ? 0 : 1);

  // an old tab (no expected) → exactly the old request; an approver still approves with his own name
  r = await ask(REC2, {}); assert.equal(r.status, 'pending'); assert.equal(r.auto, false); assert.equal(r.auto_reason, undefined);
  r = await call(FM, 'approve', { id: r.id }); assert.equal(r.status, 'approved'); assert.equal(r.reviewed_by, 'مدير مالي'); assert.equal(await cash(SH_2), 3800);

  // a case cancelled after it was paid: the doctor owes 1000, so the next 900 is not paid by itself
  await fee(PR1, RX1, -1000); await fee(PR1, RX5, 900);
  await assert.rejects(() => ask(REC2, { expected: 900 }), /مفيش مبلغ مستحق/); assert.equal(await cash(SH_2), 3800);
  await fee(PR1, RX5, 600);   // 1500 earned − 1000 owed = 500
  r = await ask(REC2, { expected: 500 }); assert.equal(r.auto, true); assert.equal(await cash(SH_2), 3300, 'only what is really left');

  // accounts ≠ desk (a paid accounting invoice whose visit is still open is not offered at the desk) → approval
  await db.exec(`insert into clinic_reception.visits values ('${U(80)}','open'); insert into clinic_finance.invoices(id, reference, amount, branch_id) values ('${U(81)}','F-1',400,'${SONO}');
    insert into clinic_reception.invoices(id, invoice_no, amount, visit_id, finance_invoice_id) values ('${U(82)}','82',400,'${U(80)}','${U(81)}'); insert into clinic_finance.doctor_accruals(invoice_id, doctor_key, delta) values ('${U(81)}','${D2}',200)`);
  await db.exec(`insert into clinic_reception.invoices(id, invoice_no, amount) values ('${U(83)}','83',300)`); await fee(PR2, U(83), 150);
  const d2 = await q1(`select clinic_finance.doctor_payable_now('${D2}', array['${SONO}'::uuid]) cap, (select sum(fee) from clinic_finance.desk_payable('${D2}', array['${SONO}'::uuid])) desk`);
  assert.notEqual(Number(d2.cap), Number(d2.desk));
  r = await ask(REC2, { provider_id: PR2, expected: Number(d2.desk) }); assert.equal(r.status, 'pending'); assert.equal(r.auto_reason, 'figures');
  await call(FM, 'reject', { id: r.id, note: 'راجع الأول' });
  await db.exec(`update clinic_reception.visits set status = 'completed'`);

  // drawer empty, the float covers → from the float, reviewed by nobody
  await db.exec(`delete from clinic_finance.lines l using clinic_finance.entries e where e.id = l.entry_id and e.shift_id = '${SH_S}'; update test_float set bal = 5000`);
  const left = Number((await q1(`select sum(fee) v from clinic_finance.desk_payable('${D2}', array['${SONO}'::uuid])`)).v);
  r = await ask(REC, { provider_id: PR2, expected: left }); assert.equal(r.auto, true);
  const fm = await q1('select * from clinic_finance.float_moves where payout_id = $1', [r.id]); assert.equal(fm.reviewed_by, null); assert.equal(fm.review_note, MARK); assert.equal(Number(fm.amount), left);

  // closed shift → refused
  await fee(PR1, RX5, 100); await db.exec(`update clinic_reception.shifts set status = 'closed' where cashier_id = '${REC}'`);
  await assert.rejects(() => ask(REC, { expected: 100 }), /افتح وردية الخزينة/);
  await assert.rejects(() => ask(REC, { expected: 'abc' }), /راجع المبلغ/);

  // every automatic payout: one entry, one amount
  const all = (await db.query(`select q.gross::numeric g, (select count(*)::int from clinic_finance.entries e where e.source = 'doctor_payment' and e.source_id = q.id) n from clinic_finance.doctor_payouts q where q.status = 'approved'`)).rows;
  assert.ok(all.length >= 6); all.forEach(x => assert.equal(x.n, 1));
  await db.exec(RB); assert.deepEqual(await defs(), before, 'every body restored exactly');
  assert.equal((await q1("select count(*)::int v from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'desk_payouts' and column_name = 'auto'")).v, 0);
  console.log('PASS desk payout without approval: matching amount paid once in one call and marked «تلقائي», shown = paid, retries / second receptionist / second shift once, changed or differing figures → approval, short cash and cash in transit refused with the missing amount, float, cancelled case netted, old tab unchanged, accounts list = desk, exact rollback.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
