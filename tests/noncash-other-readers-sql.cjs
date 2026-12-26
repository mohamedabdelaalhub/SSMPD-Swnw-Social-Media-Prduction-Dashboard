// ci:fast
// 20261226150000: InstaPay / wallet / bank receipts without a drawer shift in «الإقفال اليومي للخزنة» (report_cash_closing) and «اللي حصّلته في ورديتك»
// (clinic_finance_my_shift_collections): on the shift of the person who recorded them, once. The REAL bodies (20261120050000 lineage, 20261115240000) and the REAL
// shift rule (20261222090000). Expected / counted / difference unchanged; exact rollback; nothing applied on an unknown body.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const name = '20261226150000_noncash_other_readers', rd = f => fs.readFileSync(f, 'utf8');
const M = rd(`supabase/migrations/${name}.sql`), RB = rd(`supabase/rollbacks/${name}.rollback.sql`), L = rd('tests/noncash-other-readers-live-rollback.sql');
const part = (s, n) => s.split(`-- >>> ${n} >>>\n`)[1].split(`\n-- <<< ${n} <<<`)[0];
const U = n => '00000000-0000-0000-0000-' + Buffer.from(n).toString('hex').padStart(12, '0');
const from = (f, start) => { const s = rd('supabase/migrations/' + f), i = s.indexOf(start); assert(i >= 0, start); const q = /as (\$\w*\$)/.exec(s.slice(i))[1], b = s.indexOf(q, i), e = s.indexOf(q, b + q.length); return s.slice(i, e + q.length) + ';'; };
const report = from('20261120050000_reports_hotfix_admin_name.sql', 'create or replace function public.report_cash_closing');
const mine = from('20261115240000_reception_finance_corrections.sql', 'create or replace function public.clinic_finance_my_shift_collections');
const rule = from('20261222090000_no_shift_payment_one_shift.sql', 'create function clinic_finance.no_shift_payment_shift');
(async () => {
  assert.equal(part(L, 'body'), part(M, 'body'), 'live dry-run body == migration body'); assert.equal(part(L, 'rollback'), part(RB, 'rollback'), 'live dry-run rollback == rollback file');
  assert.match(L, /\nrollback;\s*$/); assert.ok(!/\bcommit;/i.test(L), 'never commits');
  const db = new PGlite();
  await db.exec(`set timezone = 'Africa/Cairo'; create role authenticated; create schema clinic_finance; create schema clinic_reception; create schema ro_inner;
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.report_require(p text) returns void language plpgsql stable as $$ begin end $$;
    create table public.admins(id uuid primary key, name text, active boolean default true);
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create function public.report_workspaces(p uuid) returns table(workspace_id uuid, branch_id uuid, branch_name text) language sql stable as $$ select id, null::uuid, 'فرع' from clinic_reception.workspaces where mode = 'live' $$;
    create table clinic_finance.registers(id uuid primary key, name text); create table clinic_reception.registers(id uuid primary key, name text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text, opened_at timestamptz, closed_at timestamptz, is_main boolean default false);
    create table clinic_reception.shifts(id uuid primary key, workspace_id uuid, register_id uuid, cashier_id uuid, status text, opened_at timestamptz, closed_at timestamptz, expected numeric, counted numeric, difference numeric, reviewed_by uuid, finance_shift_id uuid);
    create table clinic_reception.payments(id uuid primary key default gen_random_uuid(), workspace_id uuid, method text, shift_id uuid, amount numeric, created_by uuid, created_at timestamptz, finance_payment_id uuid);
    create table clinic_finance.payments(id uuid primary key, method text, amount numeric, shift_id uuid);
    ${rule} ${report} ${mine}
    grant execute on function public.report_cash_closing(date, date, uuid), public.clinic_finance_my_shift_collections() to authenticated;`);
  const [A, B, N, W, T, R1, R2] = ['a', 'b', 'n', 'w', 't', 'r1', 'r2'].map(U), ago = h => `now() - interval '${h} hours'`;
  await db.exec(`insert into public.admins(id, name) values ('${A}', 'أ'), ('${B}', 'ب'), ('${N}', 'ج'); insert into clinic_reception.workspaces values ('${W}', 'live'), ('${T}', 'trial');
    insert into clinic_finance.registers values ('${R1}', 'درج 1'), ('${R2}', 'درج 2'); insert into clinic_reception.registers select * from clinic_finance.registers;
    insert into clinic_finance.shifts(id, register_id, cashier_id, status, opened_at, closed_at) values ('${U('s1')}', '${R1}', '${A}', 'open', ${ago(8)}, null), ('${U('s2')}', '${R2}', '${A}', 'open', ${ago(3)}, null),
      ('${U('s4')}', '${R2}', '${B}', 'reviewed', ${ago(8)}, ${ago(4)});
    insert into clinic_reception.shifts select ('1' || substr(id::text, 2))::uuid, '${W}', register_id, cashier_id, status, opened_at, closed_at, 70, 70, 0, null, id from clinic_finance.shifts;`);
  const x1 = '1' + U('s1').slice(1);
  const pay = (method, amount, by, h, shift = null, ws = W) => db.exec(`insert into clinic_reception.payments(workspace_id, method, shift_id, amount, created_by, created_at) values ('${ws}', '${method}', ${shift ? `'${shift}'` : 'null'}, ${amount}, '${by}', ${ago(h)})`);
  await pay('cash', 70, A, 6, x1); await pay('pos', 90, A, 6, x1); await pay('instapay', 40, A, 6); await pay('wallet', 60, A, 5); await pay('bank', 25, A, 5);
  await pay('instapay', 7, A, 1);                                   // two shifts cover it: the later one
  await pay('wallet', 11, B, 6);
  await pay('instapay', 13, B, 2); await pay('instapay', 900, N, 6); await pay('instapay', 800, A, 30); await pay('instapay', 700, A, 6, null, T);   // after the shift; no shift; before every shift; practice space
  const rep = async () => { const v = (await db.query(`select public.report_cash_closing(current_date - 2, current_date) v`)).rows[0].v;
    assert.deepEqual([v.totals.shifts, v.totals.cash, v.totals.pos, v.totals.expected, v.totals.counted, v.totals.difference], [3, 70, 90, 210, 210, 0]);
    return { rows: v.rows.map(r => [r.register, r.cashier, r.instapay, r.bank].join(' ')).sort(), sum: [v.totals.instapay, v.totals.bank] }; };
  const my = async who => { await db.exec(`set test.me = '${who}'`); return Object.fromEntries((await db.query(`select public.clinic_finance_my_shift_collections() v`)).rows[0].v.map(s => [s.register_name, s.methods.map(m => `${m.method} ${m.amount} ${m.receipts}`).join(', ')])); };
  const shape = async () => JSON.stringify((await db.query(`select p.oid::regprocedure::text n, md5(pg_get_functiondef(p.oid)) d, proacl::text g from pg_proc p join pg_namespace s on s.oid = pronamespace where nspname in ('public', 'ro_inner', 'clinic_finance') order by 1`)).rows);
  const s0 = await shape(), before = { rep: { rows: ['درج 1 أ 0 0', 'درج 2 أ 0 0', 'درج 2 ب 0 0'], sum: [0, 0] }, a: { 'درج 1': 'cash 70 1, pos 90 1', 'درج 2': '' } };
  assert.deepEqual(await rep(), before.rep); assert.deepEqual(await my(A), before.a);
  // an unknown second body: nothing is applied, the first one neither
  const def = (await db.query(`select pg_get_functiondef('public.clinic_finance_my_shift_collections()'::regprocedure) d`)).rows[0].d;
  await db.exec(def.replace('rs.finance_shift_id=fs.id', 'rs.finance_shift_id = fs.id')); await assert.rejects(() => db.exec(M), /0 مرة بدل 1/); await db.exec('rollback'); await db.exec(def); assert.equal(await shape(), s0);
  await db.exec(M);
  assert.deepEqual(await rep(), { rows: ['درج 1 أ 100 25', 'درج 2 أ 7 0', 'درج 2 ب 11 0'], sum: [118, 25] });
  assert.deepEqual(await my(A), { 'درج 1': 'bank 25 1, cash 70 1, instapay 40 1, pos 90 1, wallet 60 1', 'درج 2': 'instapay 7 1' });
  assert.deepEqual(await my(B), {}); assert.deepEqual(await my(N), {}); await assert.rejects(() => my(''), /سجل الدخول/);
  await db.exec(RB); assert.equal(await shape(), s0, 'exact rollback'); assert.deepEqual(await rep(), before.rep); assert.deepEqual(await my(A), before.a);
  console.log('PASS the closing report and «my shift» count receipts without a shift on the shift of the person who recorded them, once'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
