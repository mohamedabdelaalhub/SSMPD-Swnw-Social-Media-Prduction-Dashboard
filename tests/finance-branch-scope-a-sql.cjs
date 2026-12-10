// ci:fast
// 20261210150000 «فصل الفروع في الحسابات — PR A» (PGlite) on the LIVE bodies of the 8 functions it patches (read 2026-12-10 through the
// mailbox, tests/fixtures/finance-branch-scope-a-functions-live.sql). The temp tables carry the live check constraints the live dry-run's
// temp rows must pass (main_custody_log from <> to, cash_cases difference / status) — the first live run stopped on from = to. Owner 2026-12-10: «عايز فصل تام بين الفروع وموظفي فرع مايشوفوش
// تفاصيل الفرع التاني» / «عايز الفصل يبقي آمن تماما».
//   1) Sono only (today's live data): every output (snapshot, overview, open drawers, custody, count status) is BYTE-IDENTICAL before and
//      after the migration for a Sono accountant, the FM, a super_admin on «all» and on Sono, and reception.
//   2) With Zamzam rows (main + collection register, shifts, a request, a handover, an entry, a custody log, a cash case):
//      a Sono accountant / reception / SA on Sono get 0 Zamzam rows, and the same Sono numbers as before; SA on Zamzam gets ONLY Zamzam
//      (the badges: 1 request, 1 shift); SA / FM on «all» get both; direct calls with a Zamzam id are refused or empty.
//   3) No signed-in person (cron / service): the helpers keep everything.
//   4) second run refused, exact rollback, live body verbatim in the live dry-run.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210150000_finance_branch_scope_a.sql'), RB = R('supabase/rollbacks/20261210150000_finance_branch_scope_a.rollback.sql');
const LIVE = R('tests/finance-branch-scope-a-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const FX = R('tests/fixtures/finance-branch-scope-a-functions-live.sql').split('\n-- ---\n');
assert.equal(FX.length, 8);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), FM = U(2), ACC = U(3), REC = U(4), ZREC = U(5);
const SMAIN = U(11), SCOL = U(12), ZMAIN = U(13), ZCOL = U(14);
const SSH_MAIN = U(21), SSH_COL = U(22), SSH_SUB = U(23), ZSH_MAIN = U(24), ZSH_COL = U(25), ZSH_SUB = U(26);
const D = "(now() at time zone 'Africa/Cairo')::date";
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    set check_function_bodies = off;
    create table public.admins(id uuid primary key, role text, name text, active boolean default true);
    insert into public.admins values ('${SA}','super_admin','مالك تجربة'),('${FM}','financial_manager','مدير مالي تجربة'),('${ACC}','accountant','محاسب سونو تجربة'),
      ('${REC}','reception','استقبال سونو تجربة'),('${ZREC}','reception','استقبال زمزم تجربة');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and role = $1) $$;
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('financial_manager') $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then array['${SONO}'::uuid, '${ZM}'::uuid]
        else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    -- live public.active_branch_id(), verbatim
    create function public.active_branch_id() returns uuid language sql stable security definer set search_path to 'pg_catalog', 'public' as $$
  select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                  case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.write_branch_id() returns uuid language sql stable as $$ select coalesce(public.active_branch_id(), public.default_branch_id()) $$;
    create table clinic_finance.registers(id uuid primary key, name text, branch_id uuid not null, treasury_kind text, account_code text, assigned_to uuid, created_at timestamptz default now(), parent_register_id uuid);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text default 'open', opened_at timestamptz default now(), ended_at timestamptz, closed_at timestamptz,
      counted numeric, opening_book numeric default 0, denominations jsonb, end_counts jsonb, end_counted numeric, is_main boolean default false, reviewed_by uuid, branch_id uuid not null);
    create table clinic_finance.invoices(id uuid primary key, reference text, amount numeric, created_by uuid, created_at timestamptz default now(), branch_id uuid not null);
    create table clinic_finance.payments(id uuid primary key, invoice_id uuid, shift_id uuid, method text, amount numeric, created_by uuid, created_at timestamptz default now(), branch_id uuid not null);
    create table clinic_finance.requests(id uuid primary key, kind text, shift_id uuid, payment_id uuid, invoice_id uuid, amount numeric, created_by uuid, created_at timestamptz default now(), status text, branch_id uuid not null);
    create table clinic_finance.accounts(code text primary key, name text, kind text);
    create table clinic_finance.entries(id uuid primary key, business_date date, created_at timestamptz default now(), branch_id uuid not null, shift_id uuid, description text, event_no bigserial);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table clinic_finance.treasury_transfers(id uuid primary key, from_shift uuid, to_register uuid, to_shift uuid, amount numeric, reference text, status text, reviewed_at timestamptz, created_by uuid, created_at timestamptz default now(), branch_id uuid not null);
    create table clinic_finance.recurring_expenses(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.audit(id bigserial primary key, actor uuid, action text, entity_id uuid, detail jsonb, created_at timestamptz default now());
    create table clinic_finance.periods(closed_through date);
    create table clinic_finance.blind_count_settings(id boolean primary key, enabled boolean); insert into clinic_finance.blind_count_settings values (true, true);
    create table clinic_finance.main_custody_log(id uuid primary key default gen_random_uuid(), register_id uuid not null, from_admin uuid not null, to_admin uuid not null, counted numeric, expected numeric, reason text not null check (reason in ('vacation','absent','return','other')), note text, created_at timestamptz default now(), seen_at timestamptz, check (from_admin <> to_admin));
    create table clinic_finance.cash_cases(id uuid primary key, shift_id uuid not null unique, difference numeric not null check (difference <> 0), status text not null default 'recorded' check (status in ('recorded','reviewed','responsibility','decided')));
    create table clinic_finance.count_attempts(id uuid primary key default gen_random_uuid(), shift_id uuid, counted numeric, counts jsonb, matched boolean, created_by uuid, created_at timestamptz default now());
    create table clinic_finance.count_check_settings(id boolean primary key, enabled boolean, updated_at timestamptz, updated_by uuid); insert into clinic_finance.count_check_settings values (true, true, now(), null);
    create table clinic_finance.doctor_payouts(gross numeric, withheld numeric, created_at timestamptz default now(), status text, shift_id uuid);
    create table clinic_finance.business_requests(amount numeric, created_at timestamptz default now(), kind text, status text);
    create table clinic_finance.supplier_actions(amount numeric, created_at timestamptz default now(), kind text, status text, shift_id uuid);
    create table clinic_finance.advance_uses(payment_id uuid);
    create table clinic_finance.journal_operations(actor uuid, token uuid, action text, payload jsonb, result jsonb);
    create table clinic_finance.advances(method text, amount numeric, shift_id uuid, status text, created_at timestamptz default now());
    create table clinic_finance.insurance_claim_receipts(amount numeric, shift_id uuid, created_at timestamptz default now());
    create table clinic_finance.insurance_actions(kind text, status text, amount numeric, reviewed_at timestamptz, created_at timestamptz default now());
    create table clinic_finance.insurance_claims(id uuid primary key, created_at timestamptz default now());
    create table clinic_finance.claim_followups(id uuid, claim_id uuid, due_date date, created_at timestamptz);
    create table clinic_finance.bank_statements(status text, to_date date);
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create table clinic_reception.shifts(id uuid primary key, finance_shift_id uuid);
    create table clinic_reception.payments(id uuid primary key, workspace_id uuid, shift_id uuid, method text, amount numeric, created_at timestamptz default now(), finance_payment_id uuid);
    create table clinic_reception.requests(id uuid primary key, workspace_id uuid, kind text, status text, amount numeric, created_at timestamptz default now());
    create table clinic_reception.journal(workspace_id uuid, source text, source_id uuid, created_at timestamptz);
    create function clinic_finance.require_access(text) returns uuid language plpgsql stable as $$ begin if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if; return public.my_admin_id(); end $$;
    create function clinic_finance.allowed(p text) returns boolean language sql stable as $$ select not public.has_role('reception') or p in ('view','create') $$;
    create function clinic_finance.can_view_books() returns boolean language sql stable as $$ select not public.has_role('reception') $$;
    create function clinic_finance.main_custodian() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('financial_manager') $$;
    create function clinic_finance.shift_cash(uuid) returns numeric language sql stable as $$ select 100::numeric $$;
    create function clinic_finance.claim_due(uuid) returns numeric language sql stable as $$ select 0::numeric $$;
    create function clinic_finance.doctor_accounts() returns jsonb language sql stable as $$ select '{"doctors":[]}'::jsonb $$;
    create function clinic_finance.blind_reveal(jsonb, uuid) returns jsonb language sql stable as $$ select $1 $$;
    -- the layers between snapshot_base and the public snapshot, reduced to what matters here: the handover layer replaces «registers»
    -- with every register and adds every handover (live handover_snapshot_base for a reviewer), plus a list of plain settings
    create function clinic_finance.snapshot_pre_blind_switch(p_from date, p_to date, p_offset integer default 0) returns jsonb language sql stable as $$
      select clinic_finance.snapshot_base(p_from, p_to, p_offset) || jsonb_build_object(
        'registers', (select coalesce(jsonb_agg(to_jsonb(r) order by name), '[]') from clinic_finance.registers r),
        'treasury_transfers', (select coalesce(jsonb_agg(to_jsonb(t) order by created_at desc), '[]') from clinic_finance.treasury_transfers t),
        'treasury_staff', (select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from public.admins),
        'disbursements', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'shift_id', r.shift_id, 'amount', r.amount)), '[]') from clinic_finance.requests r),
        -- the live shape that leaked in the first live dry-run: the booking snapshot embedded as «advance_data», its registers WITHOUT branch_id
        'advance_data', jsonb_build_object('can_review', true, 'registers', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'operation_mode', 'both') order by r.name), '[]') from clinic_finance.registers r),
          'shifts', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'status', s.status, 'register', jsonb_build_object('id', s.register_id))), '[]') from clinic_finance.shifts s))) $$;
    insert into clinic_finance.accounts values ('0102010101','الخزينة الرئيسية','asset'),('0102010201','تحصيل','asset'),('0501','مصروفات','expense'),('0102010203','الخزينة الرئيسية — زمزم','asset'),('0102010204','تحصيل زمزم','asset');
    insert into clinic_reception.workspaces values ('${U(90)}','live');`);
  for (const f of FX) await db.exec(f);
  // Sono data (what live has today)
  await db.exec(`insert into clinic_finance.registers values ('${SMAIN}','الخزينة الرئيسية','${SONO}','main','0102010101',null, now() - interval '90 days', null),
      ('${SCOL}','تحصيل الاستقبال','${SONO}','collection','0102010201','${REC}', now() - interval '80 days','${SMAIN}');
    insert into clinic_finance.shifts(id, register_id, cashier_id, status, is_main, branch_id, ended_at, closed_at, counted) values
      ('${SSH_MAIN}','${SMAIN}','${FM}','open',true,'${SONO}',null,null,null),('${SSH_COL}','${SCOL}','${REC}','open',false,'${SONO}',now(),null,null),
      ('${SSH_SUB}','${SCOL}','${REC}','submitted',false,'${SONO}',now() - interval '1 day',now() - interval '1 day',90);
    insert into clinic_finance.invoices values ('${U(31)}','INV-S1',200,'${REC}',now(),'${SONO}');
    insert into clinic_finance.payments values ('${U(32)}','${U(31)}','${SSH_COL}','cash',200,'${REC}',now(),'${SONO}');
    insert into clinic_finance.requests values ('${U(33)}','expense','${SSH_MAIN}',null,null,50,'${ACC}',now(),'pending','${SONO}');
    insert into clinic_finance.entries(id, business_date, branch_id, shift_id, description) values ('${U(34)}',${D},'${SONO}','${SSH_COL}','تحصيل سونو');
    insert into clinic_finance.lines values ('${U(34)}','0102010201',200,0),('${U(34)}','0501',0,200);
    insert into clinic_finance.treasury_transfers values ('${U(35)}','${SSH_COL}','${SMAIN}',null,100,'H-S1','pending',null,'${REC}',now(),'${SONO}');
    insert into clinic_finance.main_custody_log(register_id, from_admin, to_admin, counted, expected, reason) values ('${SMAIN}','${FM}','${SA}',100,100,'vacation');
    insert into clinic_finance.cash_cases values ('${U(36)}','${SSH_SUB}',-10,'recorded');
    insert into clinic_finance.count_attempts(shift_id, counted, matched, created_by) values ('${SSH_SUB}',90,false,'${REC}');
    insert into clinic_finance.audit(actor, action, entity_id) values ('${ACC}','shift_submitted','${SSH_SUB}');
    insert into clinic_reception.shifts values ('${U(37)}','${SSH_COL}');
    insert into clinic_reception.payments values ('${U(38)}','${U(90)}','${U(37)}','cash',300,now(),null);`);
  const as = async (who, sql, p) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql, p)).rows; } finally { await db.query("select set_config('test.me','',false)"); } };
  const pick = async (who, b) => { await db.query('delete from public.admin_active_branch where admin_id = $1', [who]); if (b) await db.query('insert into public.admin_active_branch values ($1,$2)', [who, b]); };
  const one = async (who, sql) => { const [r] = await as(who, sql); return JSON.stringify(r.v); };
  const outputs = async who => ({
    snapshot: await one(who, `select public.clinic_finance_snapshot(${D} - 30, ${D}, 0) v`),
    overview: await one(who, `select public.clinic_finance_overview() - 'generated_at' v`),
    drawers: [REC, ZREC].includes(who) ? null : await one(who, `select public.clinic_finance_open_drawers() v`),
    custody: await one(who, `select public.clinic_finance_main_custody('status', '{}'::jsonb, null) v`),
    attempts: [REC, ZREC].includes(who) ? null : await one(who, `select public.clinic_finance_count_check('attempts', '{"case_ids":["${U(36)}"]}'::jsonb) v`),
  });
  const PEOPLE = [['accountant', ACC], ['fm', FM], ['sa_all', SA], ['sa_sono', SA], ['reception', REC]];
  const all = async () => { const o = {}; for (const [k, who] of PEOPLE) { await pick(SA, k === 'sa_sono' ? SONO : null); o[k] = await outputs(who); } await pick(SA, null); return o; };
  const timeIt = async who => { const t = []; for (let i = 0; i < 5; i++) { const t0 = performance.now(); await as(who, `select public.clinic_finance_snapshot(${D} - 30, ${D}, 0) v`); t.push(performance.now() - t0); } return t.sort((x, y) => x - y)[2]; };
  const tBefore = await timeIt(ACC);
  const before = await all();
  assert.match(before.accountant.snapshot, new RegExp(SSH_SUB), 'sanity: the accountant sees the Sono shift before');
  await assert.rejects(() => db.exec(RB), /الملف ده مش متطبق/); await db.exec('rollback');
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  // 1) Sono only: byte-identical for everyone
  const after = await all();
  for (const [k] of PEOPLE) for (const part of Object.keys(before[k])) assert.equal(after[k][part], before[k][part], `Sono byte-identical: ${k} / ${part}`);
  const tAfter = await timeIt(ACC);
  console.log(`timing (PGlite, median of 5, Sono accountant snapshot): before ${tBefore.toFixed(1)} ms, after ${tAfter.toFixed(1)} ms, ratio ${(tAfter / tBefore).toFixed(2)}`);
  // the short-circuit (no row outside the person's branches → untouched) and the full list filter give the SAME output when nothing needs
  // removing: every list of the snapshot through json_list_scope with an empty foreign set and with a foreign set of unrelated ids
  const [sc] = await as(ACC, `select clinic_finance.branch_foreign_ids(clinic_finance.visible_branches()) = '{}'::jsonb empty,
      clinic_finance.branch_scope_json(v) = v same_short,
      not exists (select 1 from jsonb_each(v) j where jsonb_typeof(j.value) = 'array'
                   and clinic_finance.json_list_scope(j.value, clinic_finance.visible_branches(), '{"${U(999)}":true}'::jsonb) <> j.value) same_filter
      from (select clinic_finance.snapshot_pre_blind_switch(${D} - 30, ${D}, 0) v) x`);
  assert.deepEqual(sc, { empty: true, same_short: true, same_filter: true }, 'short-circuit path = filter path = untouched');
  // cron / service: the helpers keep everything
  const [cron] = await as(null, `select clinic_finance.visible_branches() vb, clinic_finance.branch_visible('${ZM}') z, clinic_finance.branch_scope_json('{"registers":[{"branch_id":"${ZM}"}]}'::jsonb) j`);
  assert.equal(cron.vb, null); assert.equal(cron.z, true); assert.deepEqual(cron.j, { registers: [{ branch_id: ZM }] }, 'no signed-in person: nothing removed');
  // 2) Zamzam rows
  await db.exec(`insert into clinic_finance.registers values ('${ZMAIN}','الخزينة الرئيسية — زمزم','${ZM}','main','0102010203',null, now() - interval '1 day', null),
      ('${ZCOL}','تحصيل زمزم','${ZM}','collection','0102010204','${ZREC}', now(),'${ZMAIN}');
    insert into clinic_finance.shifts(id, register_id, cashier_id, status, is_main, branch_id, ended_at, closed_at, counted) values
      ('${ZSH_MAIN}','${ZMAIN}','${SA}','open',true,'${ZM}',null,null,null),('${ZSH_COL}','${ZCOL}','${ZREC}','open',false,'${ZM}',now(),null,null),
      ('${ZSH_SUB}','${ZCOL}','${ZREC}','submitted',false,'${ZM}',now() - interval '1 day',now() - interval '1 day',70);
    insert into clinic_finance.invoices values ('${U(41)}','INV-Z1',500,'${ZREC}',now(),'${ZM}');
    insert into clinic_finance.payments values ('${U(42)}','${U(41)}','${ZSH_COL}','cash',500,'${ZREC}',now(),'${ZM}');
    insert into clinic_finance.requests values ('${U(43)}','expense','${ZSH_MAIN}',null,null,70,'${SA}',now(),'pending','${ZM}');
    insert into clinic_finance.entries(id, business_date, branch_id, shift_id, description) values ('${U(44)}',${D},'${ZM}','${ZSH_COL}','تحصيل زمزم');
    insert into clinic_finance.lines values ('${U(44)}','0102010204',500,0),('${U(44)}','0501',0,500);
    insert into clinic_finance.treasury_transfers values ('${U(45)}','${ZSH_COL}','${ZMAIN}',null,400,'H-Z1','pending',null,'${ZREC}',now(),'${ZM}');
    insert into clinic_finance.main_custody_log(register_id, from_admin, to_admin, counted, expected, reason) values ('${ZMAIN}','${SA}','${FM}',400,400,'return');
    insert into clinic_finance.cash_cases values ('${U(46)}','${ZSH_SUB}',-30,'recorded');
    insert into clinic_finance.count_attempts(shift_id, counted, matched, created_by) values ('${ZSH_SUB}',70,false,'${ZREC}');
    insert into clinic_finance.audit(actor, action, entity_id) values ('${SA}','shift_submitted','${ZSH_SUB}');
    insert into clinic_finance.doctor_payouts values (80, 0, now(), 'pending', '${ZSH_MAIN}');
    insert into clinic_finance.supplier_actions values (60, now(), 'supplier_payment', 'pending', '${ZSH_MAIN}');
    insert into clinic_reception.shifts values ('${U(47)}','${ZSH_COL}');
    insert into clinic_reception.payments values ('${U(48)}','${U(90)}','${U(47)}','cash',700,now(),null);`);
  const Z_IDS = [ZMAIN, ZCOL, ZSH_MAIN, ZSH_COL, ZSH_SUB, U(41), U(42), U(43), U(44), U(45)];
  const noZ = (label, s) => { for (const id of Z_IDS) assert.ok(!s.includes(id), `${label}: Zamzam row ${id} leaked`); };
  const withZ = await all();
  const [sc2] = await as(ACC, `select clinic_finance.branch_foreign_ids(clinic_finance.visible_branches()) ? '${ZMAIN}' has_main`);
  assert.equal(sc2.has_main, true, 'with Zamzam rows the short-circuit is OFF (the filter runs)');
  // a Sono-only value with Zamzam rows in the tables: nothing to remove → the very same value
  const [sc3] = await as(ACC, `select clinic_finance.branch_scope_json(v) = v same from (select '{"registers":[{"id":"${SMAIN}","name":"x"}],"advance_data":{"registers":[{"id":"${SCOL}"}]}}'::jsonb v) x`);
  assert.equal(sc3.same, true);
  // the full-text proof used by the live test: no Zamzam id ANYWHERE in the Sono accountant's snapshot
  for (const k of ['accountant', 'sa_sono', 'reception']) {
    for (const part of Object.keys(withZ[k])) if (withZ[k][part] !== null) { noZ(`${k} / ${part}`, withZ[k][part]); assert.equal(withZ[k][part], before[k][part], `Sono numbers unchanged with Zamzam rows present: ${k} / ${part}`); }
  }
  for (const k of ['fm', 'sa_all']) { assert.ok(withZ[k].snapshot.includes(ZSH_SUB) && withZ[k].snapshot.includes(SSH_SUB), k + ': «all» sees both'); assert.ok(withZ[k].drawers.includes(ZSH_COL) && withZ[k].drawers.includes(SSH_COL), k + ': all drawers'); }
  // SA on Zamzam: only Zamzam
  await pick(SA, ZM);
  const z = await outputs(SA), zs = JSON.parse(z.snapshot), zo = JSON.parse(z.overview);
  for (const id of [SMAIN, SCOL, SSH_MAIN, SSH_COL, SSH_SUB, U(31), U(32), U(33), U(34), U(35)]) for (const part of ['snapshot', 'drawers']) assert.ok(!z[part].includes(id), `SA on Zamzam: Sono row ${id} in ${part}`);
  assert.deepEqual(zs.registers.map(r => r.id).sort(), [ZMAIN, ZCOL].sort());
  assert.deepEqual(zs.advance_data.registers.map(r => r.id).sort(), [ZMAIN, ZCOL].sort(), 'nested lists (advance_data.registers, no branch_id) are scoped too');
  assert.equal(zs.requests.filter(r => r.status === 'pending').length, 1, 'badge «طلبات»: 1 (Zamzam)'); assert.equal(zs.shifts.filter(r => r.status === 'submitted').length, 1, 'badge «ورديات»: 1 (Zamzam)');
  assert.deepEqual(zs.treasury_transfers.map(t => t.id), [U(45)]); assert.equal(zs.treasury_staff.length, 5, 'plain lists (staff) are kept');
  assert.deepEqual(zs.trial.filter(t => +t.debit || +t.credit).map(t => [t.code, +t.debit, +t.credit]), [['0102010204', 500, 0], ['0501', 0, 500]], 'trial balance: Zamzam lines only');
  assert.equal(+zo.today_collections.amount, 1200, 'overview collections: Zamzam only (700 reception + 500 finance desk)'); assert.equal(zo.pending_requests.count, 3, 'overview requests: Zamzam request + doctor + supplier on Zamzam shifts');
  assert.deepEqual(zo.needs.map(n => [n.kind, n.count]), [['shift_review', 1], ['handover', 1], ['requests', 3], ['cash_cases', 1]]);
  assert.ok(!z.custody.includes('vacation') && z.custody.includes('return'), 'custody log: Zamzam only');
  assert.match(z.attempts, /\[\]/, 'attempts of a Sono case: hidden on Zamzam');
  await pick(SA, null);
  // direct calls by a Sono-scoped accountant with Zamzam ids
  await assert.rejects(() => as(ACC, `select public.clinic_finance_shift_movements('${ZSH_COL}')`), /الوردية مش متاحة لك/, 'shift movements of a Zamzam shift: refused');
  await assert.rejects(() => as(ACC, `select public.clinic_finance_count_repeat('${ZSH_SUB}', '{"100":1}'::jsonb)`), /الجرد ده لصاحب الوردية/, 'count repeat on a Zamzam shift: refused');
  assert.equal(JSON.stringify((await as(ACC, `select public.clinic_finance_count_check('attempts', '{"case_ids":["${U(46)}"]}'::jsonb) v`))[0].v), '[]', 'attempts of a Zamzam case: empty');
  const [acc] = await as(ACC, `select clinic_finance.visible_branches() vb`); assert.deepEqual(acc.vb, [SONO]);
  // the Zamzam person sees Zamzam only (and cannot pick Sono — active_branch_id ignores a branch outside his set)
  await pick(ZREC, SONO); const zr = await outputs(ZREC); for (const id of [SMAIN, SCOL, SSH_COL, U(33), U(35)]) assert.ok(!zr.snapshot.includes(id), 'Zamzam reception: no Sono ' + id);
  // rollback: exact bodies
  const def = async f => (await db.query(`select pg_get_functiondef('${f}'::regprocedure) d`)).rows[0].d;
  await db.exec(RB);
  for (const f of FX) {
    const name = f.match(/CREATE OR REPLACE FUNCTION ([\w.]+)\(/)[1], sig = (await db.query(`select p.oid::regprocedure::text s from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname || '.' || p.proname = $1`, [name])).rows[0].s;
    assert.equal((await def(sig)).trim(), f.trim(), 'rollback exact: ' + name);
  }
  assert.equal((await db.query("select to_regclass('clinic_finance.branch_scope_a_saved_defs') t, to_regprocedure('clinic_finance.branch_visible(uuid)') f")).rows[0].f, null);
  console.log('PASS finance branch scope A: Sono byte-identical for accountant / FM / SA all / SA Sono / reception (snapshot, overview, drawers, custody, attempts), also with Zamzam rows present; SA on Zamzam sees only Zamzam (registers, shifts, badges 1/1, trial, overview, custody); FM / SA «all» see both; direct Zamzam ids refused / empty for a Sono accountant; cron keeps everything; exact rollback; live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
