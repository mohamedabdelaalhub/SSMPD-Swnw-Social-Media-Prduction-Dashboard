// ci:fast
// «اطلب تسليم الوردية» (20261212700000, owner 2026-12-12 via main chat «… تبقى زرار ادوس عليه يروح له طلب تسليم الوردية», sample «نفّذ»).
// PGlite on top of the shift guard (20261123100000), sample data only:
//  - only super admin / general manager / financial manager may ask (accountant / reception refused); not oneself; the employee must
//    have an OPEN collection shift; the same shift again only after 15 minutes;
//  - the manager list (shift_watch) carries `ask` on the stale row (by, seen_at); the employee's own state (shift_guard) carries `ask`;
//  - the bell (personal_home_inbox): «طلب تسليم الوردية من …: <register>، المتوقع … ج», type ho_ask, key hoask:<id>, for that employee only;
//  - clinic_reception_handover_ask_open: own only (42501 otherwise), marks seen + read, says whether the shift is still open;
//  - once handed over (ended_at) the ask is gone from the guard / list and a new ask is refused; the table is not readable directly;
//  - the live dry-run carries the migration body verbatim; rollback restores the guard, the list and the bell; re-apply works.
const fs = require('fs'), assert = require('node:assert/strict'), boot = require('./helpers/reception-bridge.cjs');
const MIG = 'supabase/migrations/20261212700000_shift_handover_ask.sql', RB = 'supabase/rollbacks/20261212700000_shift_handover_ask.rollback.sql';
(async () => {
  const { db, as, call, owner, id } = await boot();
  try {
    await db.exec("alter table admins add column if not exists user_id uuid;alter table admins add column if not exists email text;create table if not exists admin_extra_roles(admin_id uuid,role text);create or replace function public.is_super() returns boolean language sql stable as $$select has_role('super_admin')$$;");
    const load = s => fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find(x => x.endsWith('_' + s + '.sql')), 'utf8');
    await db.exec(load('human_resources_workspace'));
    await db.exec(load('live_presence'));
    await db.exec(`create table stub_eval(person_id uuid, first_in timestamptz, exp_start timestamptz, exp_end timestamptz, status text);
      create or replace function clinic_people.attendance_eval(p_day date, p_now timestamptz default now())
      returns table(person_id uuid, template_id uuid, template_name text, color text, grace integer, exp_start timestamptz, exp_end timestamptz,
        device_user_id integer, first_in timestamptz, status text, late_min integer, since_start integer, excused boolean)
      language sql stable as $$ select s.person_id, null::uuid, null, null, 0, s.exp_start, s.exp_end, null::int, s.first_in, s.status, 0, 0, false from stub_eval s $$;`);
    await db.exec(`alter table clinic_finance.shifts add column if not exists ended_at timestamptz, add column if not exists end_counted numeric,
      add column if not exists is_main boolean not null default false;
      create unique index if not exists fin_cashier_collection_active on clinic_finance.shifts(cashier_id) where status<>'reviewed' and not is_main;`);
    await db.exec(load('shift_open_clear_message'));
    await db.exec("alter table clinic_finance.registers add column if not exists treasury_kind text not null default 'collection'");
    await db.exec(fs.readFileSync('supabase/migrations/20261123100000_reception_shift_guard.sql', 'utf8'));
    // the bell layer below (the personal home inbox), as in the bell tests
    await db.exec(`create table if not exists public.personal_notice_reads(admin_id uuid not null, notice_key text not null, primary key(admin_id, notice_key));
      do $$ begin if to_regprocedure('public.personal_home_inbox()') is null then
        create function public.personal_home_inbox() returns jsonb language sql stable security definer as
          'select jsonb_build_object(''notices'', jsonb_build_array(jsonb_build_object(''key'',''task:1'',''type'',''task'',''id'',''1'',''at'',''2026-01-01T00:00:00Z'',''message'',''قديم'',''read'',true)), ''unread'', 0, ''limited'', false)';
        grant execute on function public.personal_home_inbox() to authenticated; end if; end $$;`);
    const M = fs.readFileSync(MIG, 'utf8');
    { const live = fs.readFileSync('tests/shift-handover-ask-live-rollback.sql', 'utf8'), core = M.replace('\nbegin;\n', '\n').replace(/commit;\s*$/, '').trim().split('\n').slice(1).join('\n');
      assert.ok(live.includes(core), 'live dry-run has the migration body verbatim (minus its own begin / commit)'); assert.match(live, /rollback;\s*$/); }
    await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
    const rec = id(4), mgr = id(3);
    await owner("update admins set role='reception' where id=$1", [rec]);
    const freg = (await owner("insert into clinic_finance.registers(name,petty_limit,created_by) values('خزينة الاستقبال 1',0,$1) returning id", [id(1)]))[0].id;
    const ask = async (n, who) => { await as(n); return call('clinic_reception_handover_ask', [who]); };
    const guard = async () => { await as(4); return call('clinic_reception_shift_guard', []); };
    const watch = async (n = 3) => { await as(n); return call('clinic_reception_shift_watch', []); };
    const bell = async n => { await as(n); return call('personal_home_inbox', []); };
    const openAsk = async (n, k) => { await as(n); return call('clinic_reception_handover_ask_open', [k]); };

    // who may ask
    await assert.rejects(() => ask(2, rec), /للمدير العام والمدير المالي بس/, 'accountant refused');
    await assert.rejects(() => ask(4, id(2)), /للمدير العام والمدير المالي بس/, 'reception refused');
    await assert.rejects(() => ask(3, rec), /مفيش وردية مفتوحة باسم Test 4/, 'no open shift');
    // a collection shift left open since yesterday (stale)
    const sh = (await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,opened_at) values($1,$2,gen_random_uuid(),0,now()-interval '30 hours') returning id", [freg, rec]))[0].id;
    await assert.rejects(() => ask(3, mgr), /اختار موظف تاني/, 'not oneself');
    const r = await ask(3, rec);
    assert.equal(r.name, 'Test 4'); assert.equal(r.register, 'خزينة الاستقبال 1'); assert.equal(typeof +r.expected, 'number'); assert.match(r.id, /^[0-9a-f-]{36}$/);
    await assert.rejects(() => ask(1, rec), /من أقل من 15 دقيقة/, 'same shift again within 15 minutes (any manager)');
    // the manager list
    let w = await watch(); let it = w.items.find(x => x.admin_id === rec);
    assert.equal(it.kind, 'stale'); assert.equal(it.ask.id, r.id); assert.equal(it.ask.by, 'Test 3'); assert.equal(it.ask.seen_at, null);
    assert.equal((await watch(2)).visible, false, 'accountant: still no list');
    // the employee's state: still locked by the stale shift, plus the ask
    let g = await guard(); assert.equal(g.locked, true); assert.equal(g.reason, 'stale'); assert.equal(g.ask.id, r.id); assert.equal(g.ask.register, 'خزينة الاستقبال 1');
    // the bell
    let b = await bell(4); let n = b.notices.find(x => x.type === 'ho_ask');
    assert.equal(n.key, 'hoask:' + r.id); assert.equal(n.id, r.id); assert.equal(n.read, false); assert.equal(b.unread, 1);
    assert.match(n.message, /^طلب تسليم الوردية من Test 3: خزينة الاستقبال 1، المتوقع [0-9,.]+ ج$/);
    assert(b.notices.some(x => x.key === 'task:1'), 'older notices kept');
    assert.equal((await bell(3)).notices.filter(x => x.type === 'ho_ask').length, 0, 'the manager gets nothing in the bell');
    // open: own only, marks seen + read
    await assert.rejects(() => openAsk(3, r.id), /الطلب ده مش ليك/);
    const o = await openAsk(4, r.id); assert.equal(o.open, true); assert.equal(o.by, 'Test 3'); assert(o.seen_at);
    b = await bell(4); assert.equal(b.notices.find(x => x.type === 'ho_ask').read, true); assert.equal(b.unread, 0);
    it = (await watch()).items.find(x => x.admin_id === rec); assert(it.ask.seen_at, '«اتشاف» for the manager');
    // the table is not readable directly
    await as(4); await assert.rejects(() => db.query('select * from clinic_reception.handover_asks'), /permission denied/);
    // after 15 minutes: «فكّره تاني»
    await owner("update clinic_reception.handover_asks set asked_at=now()-interval '16 minutes'");
    const r2 = await ask(1, rec); it = (await watch()).items.find(x => x.admin_id === rec);
    assert.equal(it.ask.id, r2.id); assert.equal(it.ask.by, 'Test 1'); assert.equal(it.ask.seen_at, null, 'the reminder is new');
    assert.equal((await bell(4)).notices.filter(x => x.type === 'ho_ask').length, 2);
    // handed over (ended_at, waits for the receipt) → no ask on the guard / list, no new ask
    await owner('update clinic_finance.shifts set ended_at=now(), end_counted=0 where id=$1', [sh]);
    g = await guard(); assert.equal(g.ask, undefined, 'card gone'); assert.equal((await watch()).items.filter(x => x.admin_id === rec && x.kind === 'stale').length, 0);
    await owner("update clinic_reception.handover_asks set asked_at=now()-interval '20 minutes'");
    await assert.rejects(() => ask(3, rec), /مفيش وردية مفتوحة باسم Test 4/);
    assert.equal((await openAsk(4, r.id)).open, false, 'the bell window says the shift is closed');
    // rollback restores the layer below; re-apply works
    await db.exec('reset role'); await db.exec(fs.readFileSync(RB, 'utf8'));
    assert.equal((await owner("select to_regclass('clinic_reception.handover_asks') r"))[0].r, null);
    assert.equal((await owner("select to_regprocedure('public.clinic_reception_handover_ask(uuid)') r"))[0].r, null);
    assert.doesNotMatch((await owner("select pg_get_functiondef('public.clinic_reception_shift_guard()'::regprocedure) d"))[0].d, /handover_ask/);
    assert.doesNotMatch((await owner("select pg_get_functiondef('public.clinic_reception_shift_watch()'::regprocedure) d"))[0].d, /handover_ask/);
    g = await guard(); assert.equal(g.ask, undefined); assert.equal(typeof g.locked, 'boolean');
    b = await bell(4); assert(b.notices.some(x => x.key === 'task:1')); assert.equal(b.notices.filter(x => x.type === 'ho_ask').length, 0);
    assert.equal((await watch()).visible, true, 'manager list back');
    await db.exec('reset role'); await db.exec(M); await db.exec('reset role');
    assert.match((await owner("select pg_get_functiondef('public.personal_home_inbox()'::regprocedure) d"))[0].d, /handover_ask_inbox_merge/, 're-applied');
    console.log('PASS handover ask: managers only, not oneself, open shift only, 15-minute gap; list + own state carry the ask; bell notice for the employee only; open = own only, seen + read; gone after handover; table closed; rollback + re-apply.');
  } finally { await db.close(); }
})().catch(e => { console.error(e); process.exit(1); });
