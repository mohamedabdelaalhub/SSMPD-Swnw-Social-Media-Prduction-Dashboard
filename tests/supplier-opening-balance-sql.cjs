// «رصيد افتتاحي لمورد» (owner 2026-12-16 اعمله زي العينة (رصيد افتتاحي لمورد), migration 20261216830000) — PGlite.
// The REAL supplier_actions table, supplier_balance and the REAL supplier snapshot body (20261017011033, as clinic_finance.bank_snapshot_base)
// + small stubs for roles / branches / posting. Covers: accountant asks, one opening per supplier (pending or approved; rejected can be
// redone), the creator can never approve (server), approval posts Dr 3199 / Cr 2111 (علينا للمورد) or Dr 2111 / Cr 3199 (لينا عند المورد)
// and moves the supplier balance, rejection posts nothing, every other supplier action still goes to the previous command, the
// clinic-wide opening batch is not touched (only read to refuse a double opening), branch rule, the accountant now sees balances,
// grants, and the rollback. Test data only (مورد تجربة 1 …).
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { randomUUID } = require('crypto');
const M = 'supabase/migrations/20261216830000_supplier_opening_balance.sql', R = 'supabase/rollbacks/20261216830000_supplier_opening_balance.rollback.sql';
const base = fs.readFileSync('supabase/migrations/20261017011033_clinic_supplier_finance.sql', 'utf8');
const pick = (src, start, end) => { const i = src.indexOf(start); assert.ok(i >= 0, 'fixture source: ' + start); const j = src.indexOf(end, i); assert.ok(j > i, 'fixture end: ' + end); return src.slice(i, j + end.length); };
(async () => {
  const db = new PGlite(), id = () => randomUUID(), q = (s, p) => db.query(s, p), one = async (s, p) => (await q(s, p)).rows[0];
  const P = { acc: [id(), id(), 'accountant'], acc2: [id(), id(), 'accountant'], fm: [id(), id(), 'financial_manager'], sa: [id(), id(), 'super_admin'],
    zacc: [id(), id(), 'accountant'], pm: [id(), id(), 'page_manager'], rec: [id(), id(), 'reception'] };
  const SONO = id(), ZAM = id(), S1 = id(), S2 = id(), S3 = id(), S4 = id(), OFF = id();
  const today = new Date(Date.now() + 2 * 3600e3).toISOString().slice(0, 10), tomorrow = new Date(Date.now() + 50 * 3600e3).toISOString().slice(0, 10);
  try {
    await db.exec(`create role authenticated; create role anon; create schema auth; create schema clinic_finance;
      create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
      create table admins(id uuid primary key, user_id uuid, name text, role text, active boolean default true);
      create function my_admin_id() returns uuid language sql stable security definer as $$select id from admins where user_id=auth.uid()$$;
      create function my_role() returns text language sql stable security definer as $$select role from admins where user_id=auth.uid()$$;
      create function has_role(r text) returns boolean language sql stable security definer as $$select my_role()=r$$;
      create table branch_settings(branch_id uuid, is_default boolean); create table admin_branches(admin_id uuid, branch_id uuid);
      create function public.default_branch_id() returns uuid language sql stable security definer as $$select branch_id from branch_settings where is_default$$;
      create function public.my_branch_ids() returns uuid[] language sql stable security definer as $$select case when my_admin_id() is null then '{}'::uuid[]
        when my_role() in ('super_admin','financial_manager') then (select array_agg(branch_id) from branch_settings)
        else coalesce((select array_agg(branch_id) from admin_branches where admin_id=my_admin_id()), array[default_branch_id()]) end$$;
      create table inventory_suppliers(id uuid primary key, name text, phone text, active boolean default true);
      create table inventory_items(id uuid primary key, name text, track_lots boolean);
      create table inventory_movements(id uuid primary key default gen_random_uuid(), item_id uuid, location_id uuid, lot_id uuid, movement_type text, quantity_delta numeric,
        unit_cost numeric, unit_sale_price numeric, reference_type text, reference_id uuid, note text, created_by uuid, created_at timestamptz default now());
      create table inventory_requests(id uuid primary key, request_type text, status text, requester_id uuid, requested_at timestamptz default now(), supplier_name text);
      create table inventory_request_lines(request_id uuid, item_id uuid, quantity numeric);
      create function inventory_location_can(l uuid, a text) returns boolean language sql stable as $$select true$$;
      create function clinic_finance.allowed(a text) returns boolean language sql stable security definer as $$select my_admin_id() is not null and (my_role() in ('super_admin','general_manager')
        or (my_role() in ('accountant','financial_manager') and (a<>'review' or my_role()='financial_manager')))$$;
      create function clinic_finance.require_access(a text) returns uuid language plpgsql security definer as $f$begin if not clinic_finance.allowed(a) then
        raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode='42501'; end if; return my_admin_id(); end$f$;
      create function clinic_finance.lock_day() returns void language sql as $$select$$;
      create table clinic_finance.audit(id bigserial, actor uuid, action text, entity_id uuid, detail jsonb);
      create table clinic_finance.accounts(code text primary key, name text, kind text);
      insert into clinic_finance.accounts values ('2111','مستحقات الموردين','liability'),('3199','أرصدة افتتاحية تحت التسوية','equity'),('1112','البنك','asset');
      create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, description text, shift_id uuid, created_by uuid);
      create table clinic_finance.lines(id uuid primary key default gen_random_uuid(), entry_id uuid, account text references clinic_finance.accounts(code), debit numeric(14,2) default 0, credit numeric(14,2) default 0);
      create function clinic_finance.post(p_source text, p_source_id uuid, p_description text, p_shift uuid, p_debit text, p_credit text, p_amount numeric) returns uuid
        language plpgsql security definer as $f$declare e uuid; begin if my_admin_id() is null or p_amount <= 0 then raise exception 'المبلغ أو المستخدم غير صالح'; end if;
        insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values (p_source, p_source_id, p_description, p_shift, my_admin_id()) returning id into e;
        insert into clinic_finance.lines(entry_id, account, debit) values (e, p_debit, p_amount); insert into clinic_finance.lines(entry_id, account, credit) values (e, p_credit, p_amount); return e; end$f$;
      create table clinic_finance.requests(id uuid primary key); create table clinic_finance.shifts(id uuid primary key);
      create table clinic_finance.invoices(id uuid primary key, reference text, created_by uuid);
      create table clinic_finance.manual_batches(id uuid primary key default gen_random_uuid(), kind text, status text, payload jsonb);
      create table clinic_finance.supplier_events(id uuid primary key default gen_random_uuid(), supplier_id uuid not null references public.inventory_suppliers(id),
        movement_id uuid unique references public.inventory_movements(id), amount numeric(14,2) not null, description text not null, created_at timestamptz not null default now());`);
    // the real supplier_actions table (its inline kind check is the constraint the migration replaces) and the real balance function
    await db.exec(pick(base, 'create table if not exists clinic_finance.supplier_actions(', 'unique(created_by,token));'));
    await db.exec(pick(base, 'create or replace function clinic_finance.supplier_balance(', '$$;'));
    // the real supplier snapshot body (renamed to bank_snapshot_base on the server by 20261017012432) over a stub base
    await db.exec(`create function clinic_finance.supplier_snapshot_base(a date, b date, c integer) returns jsonb language sql stable as $$select '{}'::jsonb$$;`);
    await db.exec(pick(base, 'create or replace function public.clinic_finance_snapshot(', 'end $$;').replace('function public.clinic_finance_snapshot(', 'function clinic_finance.bank_snapshot_base('));
    // the command before this migration: marks what it receives (every non-opening action must still reach it)
    await db.exec(`create function public.clinic_finance_supplier_command(p_action text, p_payload jsonb, p_token uuid) returns uuid language plpgsql security definer as $f$
      begin insert into clinic_finance.audit(actor, action, detail) values (my_admin_id(), 'pre_' || p_action, p_payload); return '00000000-0000-4000-8000-0000000000b0'; end$f$;
      grant execute on function public.clinic_finance_supplier_command(text,jsonb,uuid) to authenticated;`);
    for (const [k, [aid, uid, role]] of Object.entries(P)) await q('insert into admins(id,user_id,name,role) values($1,$2,$3,$4)', [aid, uid, 'محاسب تجربة ' + k, role]);
    await q('insert into branch_settings values ($1,true),($2,false)', [SONO, ZAM]);
    await q('insert into admin_branches values ($1,$2)', [P.zacc[0], ZAM]);
    await q("insert into inventory_suppliers(id,name) values ($1,'مورد تجربة 1'),($2,'مورد تجربة 2'),($3,'مورد تجربة 3'),($4,'مورد تجربة 4')", [S1, S2, S3, S4]);
    await q("insert into inventory_suppliers(id,name,active) values ($1,'مورد تجربة موقوف',false)", [OFF]);

    await db.exec(fs.readFileSync(M, 'utf8'));
    await assert.rejects(() => db.exec(fs.readFileSync(M, 'utf8')), /تم تطبيق هذا الملف من قبل/, 'applied twice is refused'); await db.exec('rollback'); // the file opens its own transaction: PGlite keeps one session

    const as = k => db.exec(`select set_config('request.jwt.claim.sub','${P[k][1]}',false)`);
    const cmd = async (action, payload, token) => (await one('select public.clinic_finance_supplier_command($1,$2::jsonb,$3) v', [action, JSON.stringify(payload), token || id()])).v;
    const open = (sup, direction, amount, extra) => Object.assign({ kind: 'supplier_opening', supplier_id: sup, direction, amount, as_of: '2026-11-30', reference: 'كشف حساب 2026-11', note: '' }, extra || {});
    const row = async v => one('select * from clinic_finance.supplier_actions where id=$1', [v]);
    const lines = async v => (await q('select l.account, l.debit::float8 d, l.credit::float8 c from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where e.source_id=$1 order by l.debit desc', [v])).rows;
    const bal = async s => Number((await one('select clinic_finance.supplier_balance($1)::float8 b', [s])).b);

    // ---- request by the accountant: pending, nothing posted
    await as('acc');
    const tk = id(), a1 = await cmd('request', open(S1, 'payable', 1500), tk);
    assert.equal(await cmd('request', open(S1, 'payable', 1500), tk), a1, 'same token = same request');
    await assert.rejects(() => cmd('request', open(S1, 'payable', 1600), tk), /مفتاح طلب مختلف/);
    let r = await row(a1);
    assert.equal(r.kind, 'supplier_opening'); assert.equal(r.status, 'pending'); assert.equal(Number(r.amount), 1500); assert.equal(r.reference, 'كشف حساب 2026-11');
    assert.equal(r.note, 'رصيد افتتاحي', 'empty note gets a plain default'); assert.equal(r.method, null); assert.equal(r.payload.direction, 'payable'); assert.equal(r.payload.as_of, '2026-11-30');
    assert.equal((await lines(a1)).length, 0, 'pending posts nothing'); assert.equal(await bal(S1), 0, 'pending does not count');
    // ---- validation
    await assert.rejects(() => cmd('request', open(S1, 'payable', 10)), /رصيد واحد بس لكل مورد/, 'second opening while one is pending');
    await assert.rejects(() => cmd('request', open(OFF, 'payable', 10)), /اختار المورد/);
    await assert.rejects(() => cmd('request', open('x', 'payable', 10)), /اختار المورد/);
    await assert.rejects(() => cmd('request', open(S2, 'both', 10)), /علينا للمورد ولا لينا/);
    await assert.rejects(() => cmd('request', open(S2, 'payable', 0)), /أكبر من صفر/);
    await assert.rejects(() => cmd('request', open(S2, 'payable', -5)), /أكبر من صفر/);
    await assert.rejects(() => cmd('request', open(S2, 'payable', 10.005)), /أكبر من صفر/);
    await assert.rejects(() => cmd('request', open(S2, 'payable', 'abc')), /أكبر من صفر/);
    await assert.rejects(() => cmd('request', open(S2, 'payable', 10, { as_of: tomorrow })), /مش بعد النهارده/);
    await assert.rejects(() => cmd('request', open(S2, 'payable', 10, { as_of: '' })), /مش بعد النهارده/);
    await assert.rejects(() => cmd('request', open(S2, 'payable', 10, { reference: ' ' })), /رقم المستند/);
    // ---- who may ask / review
    await as('pm'); await assert.rejects(() => cmd('request', open(S2, 'payable', 10)), /صلاحية/, 'no finance access');
    await as('rec'); await assert.rejects(() => cmd('request', open(S2, 'payable', 10)), /صلاحية/);
    await as('zacc'); await assert.rejects(() => cmd('request', open(S2, 'payable', 10)), /للفرع الرئيسي/, 'branch staff without the default branch');
    await as('acc'); await assert.rejects(() => cmd('review', { id: a1, approve: true, note: 'مراجعة المستند' }), /صلاحية/, 'the accountant does not review');
    await as('fm');
    const a2 = await cmd('request', open(S2, 'receivable', 400, { note: 'دفعة مقدمة قديمة', as_of: today }));
    await assert.rejects(() => cmd('review', { id: a2, approve: true, note: 'اعتماد ذاتي' }), /لازم شخص تاني/, 'the creator can never approve (server)');
    await assert.rejects(() => cmd('review', { id: a2, approve: false, note: 'رفض ذاتي' }), /لازم شخص تاني/, 'nor reject his own');
    await assert.rejects(() => cmd('review', { id: a1, approve: true, note: 'ok' }), /الطلب غير متاح/, 'a reason of 3 letters at least');
    await assert.rejects(() => cmd('review', { id: a1, approve: 'maybe', note: 'مراجعة المستند' }), /الطلب غير متاح/);

    // ---- approve «علينا للمورد»: Dr 3199 / Cr 2111, balance +1500
    assert.equal(await cmd('review', { id: a1, approve: true, note: 'مطابق لكشف حساب المورد' }), a1);
    r = await row(a1); assert.equal(r.status, 'approved'); assert.equal(r.reviewed_by, P.fm[0]); assert.equal(r.review_note, 'مطابق لكشف حساب المورد');
    assert.deepEqual(await lines(a1), [{ account: '3199', d: 1500, c: 0 }, { account: '2111', d: 0, c: 1500 }]);
    const e1 = await one("select source, description from clinic_finance.entries where source_id=$1", [a1]);
    assert.equal(e1.source, 'supplier_opening'); assert.match(e1.description, /مورد تجربة 1/); assert.match(e1.description, /لحد 2026-11-30/);
    assert.equal(await bal(S1), 1500, 'counts in the supplier balance');
    assert.equal(Number((await one("select amount::float8 a from clinic_finance.supplier_events where supplier_id=$1", [S1])).a), 1500);
    await assert.rejects(() => cmd('review', { id: a1, approve: true, note: 'مرة تانية' }), /الطلب غير متاح/, 'reviewed once');
    await as('acc'); await assert.rejects(() => cmd('request', open(S1, 'receivable', 5)), /رصيد واحد بس لكل مورد/, 'second opening after approval');

    // ---- approve «لينا عند المورد»: Dr 2111 / Cr 3199, balance −400
    await as('sa'); await cmd('review', { id: a2, approve: 'yes', note: 'مطابق لإيصال الدفعة' });
    assert.deepEqual(await lines(a2), [{ account: '2111', d: 400, c: 0 }, { account: '3199', d: 0, c: 400 }]);
    assert.equal(await bal(S2), -400);

    // ---- rejection posts nothing; a rejected one can be redone
    await as('acc'); const a3 = await cmd('request', open(S3, 'payable', 250));
    await as('fm'); await cmd('review', { id: a3, approve: false, note: 'الكشف مش مختوم' });
    assert.equal((await row(a3)).status, 'rejected'); assert.equal((await lines(a3)).length, 0); assert.equal(await bal(S3), 0);
    assert.equal(Number((await one('select count(*)::int n from clinic_finance.supplier_events where supplier_id=$1', [S3])).n), 0);
    await as('acc'); const a3b = await cmd('request', open(S3, 'payable', 260, { reference: 'كشف حساب مختوم' }));
    assert.equal((await row(a3b)).status, 'pending', 'redone after rejection');
    await as('acc2'); await assert.rejects(() => cmd('request', open(S3, 'payable', 1)), /رصيد واحد/, 'one per supplier for every accountant');
    // the unique index holds even if the check were skipped
    await assert.rejects(() => q("insert into clinic_finance.supplier_actions(kind,supplier_id,amount,reference,note,payload,created_by,token) values('supplier_opening',$1,1,'x','x','{}',$2,$3)", [S3, P.acc[0], id()]), /supplier_one_opening/);

    // ---- the clinic-wide opening batch is not used; a supplier already in it is refused (no double opening)
    await q("insert into clinic_finance.manual_batches(kind,status,payload) values('opening','pending',$1::jsonb)", [JSON.stringify({ lines: [{ account: '2111', subject: S4, debit: 0, credit: 90 }, { account: '3199', subject: '', debit: 90, credit: 0 }] })]);
    await as('acc'); await assert.rejects(() => cmd('request', open(S4, 'payable', 90)), /القيد الافتتاحي العام/);
    await q("update clinic_finance.manual_batches set status='rejected'");
    const a4 = await cmd('request', open(S4, 'payable', 90)); assert.ok(a4);
    assert.equal(Number((await one("select count(*)::int n from clinic_finance.manual_batches where status in ('pending','approved')")).n), 0, 'no batch row made');

    // ---- every other action still reaches the previous command unchanged
    const pay = { kind: 'supplier_payment', supplier_id: S1, amount: 100, method: 'bank', reference: 'تحويل تجربة', note: 'سداد تجربة' };
    assert.equal(await cmd('request', pay), '00000000-0000-4000-8000-0000000000b0');
    await as('fm'); assert.equal(await cmd('review', { id: id(), approve: true, note: 'مراجعة' }), '00000000-0000-4000-8000-0000000000b0');
    assert.equal(await cmd('review', { id: 'not-a-uuid', approve: true, note: 'مراجعة' }), '00000000-0000-4000-8000-0000000000b0');
    assert.deepEqual((await q("select action from clinic_finance.audit where action like 'pre_%' order by id")).rows.map(x => x.action), ['pre_request', 'pre_review', 'pre_review']);
    assert.deepEqual((await one("select detail from clinic_finance.audit where action='pre_request'")).detail, pay, 'payload passed as is');

    // ---- balances: the accountant now sees the numbers; a role without finance create still does not
    const snap = async k => { await as(k); return (await one("select clinic_finance.bank_snapshot_base('2026-01-01','2026-12-31',0) v")).v; };
    const balOf = (s, sup) => s.suppliers.find(x => x.id === sup);
    let s = await snap('acc'); assert.equal(Number(balOf(s, S1).balance), 1500, 'accountant sees the balance'); assert.equal(Number(balOf(s, S2).balance), -400);
    assert.ok(s.supplier_actions.every(x => x.created_by === P.acc[0]), 'the accountant still lists only his own requests');
    s = await snap('fm'); assert.equal(Number(balOf(s, S1).balance), 1500, 'reviewer unchanged');
    s = await snap('pm'); assert.equal(balOf(s, S1).balance, undefined, 'no finance create → no balance (as before)'); assert.deepEqual(Object.keys(balOf(s, S1)).sort(), ['id', 'name']);

    // ---- grants
    const can = async (role, fn) => (await one('select has_function_privilege($1,$2,$3) v', [role, fn, 'execute'])).v;
    assert.equal(await can('authenticated', 'public.clinic_finance_supplier_command(text,jsonb,uuid)'), true);
    assert.equal(await can('anon', 'public.clinic_finance_supplier_command(text,jsonb,uuid)'), false);
    assert.equal(await can('authenticated', 'clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)'), false);
    assert.equal(await can('authenticated', 'clinic_finance.supplier_opening_branch_ok()'), false);

    // ---- rollback: refused while openings exist; then the previous command and snapshot come back exactly
    await db.exec("select set_config('request.jwt.claim.sub','',false)");
    const snapDef = async () => (await one("select pg_get_functiondef('clinic_finance.bank_snapshot_base(date,date,integer)'::regprocedure) d")).d;
    assert.match(await snapDef(), /case when reviewer or clinic_finance\.allowed\('create'\) then\(/);
    await assert.rejects(() => db.exec(fs.readFileSync(R, 'utf8')), /أرصدة افتتاحية لموردين متسجلة/); await db.exec('rollback');
    await db.exec("delete from clinic_finance.lines; delete from clinic_finance.entries; delete from clinic_finance.supplier_events; delete from clinic_finance.supplier_actions where kind='supplier_opening'");
    await db.exec(fs.readFileSync(R, 'utf8'));
    assert.match(await snapDef(), /'suppliers',case when reviewer then\(/); assert.doesNotMatch(await snapDef(), /allowed\('create'\)/);
    assert.equal((await q("select 1 from pg_proc where proname in ('supplier_command_pre_opening','supplier_opening_branch_ok')")).rows.length, 0);
    assert.equal(await can('authenticated', 'public.clinic_finance_supplier_command(text,jsonb,uuid)'), true);
    await as('acc'); assert.equal(await cmd('request', pay), '00000000-0000-4000-8000-0000000000b0', 'the previous command answers again');
    await assert.rejects(() => q("insert into clinic_finance.supplier_actions(kind,supplier_id,amount,reference,note,payload,created_by,token) values('supplier_opening',$1,1,'x','x','{}',$2,$3)", [S1, P.acc[0], id()]), /supplier_actions_kind_check/);
    console.log('PASS supplier opening balance SQL: accountant request, one per supplier (rejected can be redone), creator never approves, Dr 3199/Cr 2111 and Dr 2111/Cr 3199, rejection posts nothing, balance, previous command untouched, accountant sees balances, grants, rollback');
  } catch (e) { console.error(e.message, e.where || ''); process.exitCode = 1; }
})();
