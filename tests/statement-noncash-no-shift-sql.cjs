// ci:fast
// 20261226140000 «كشف الخزينة» ← «تحصيلات غير نقدية»: a receipt without a drawer shift (InstaPay / wallet / bank) is on the drawer of the shift of the
// person who recorded it, once; nobody's shift = nowhere. The REAL statement body (20261201230000 + the branch line of 20261210160000), behind the
// read-only wall as on the server and without it; the REAL shift rule (20261222090000). Exact rollback; nothing applied on an unknown body.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const name = '20261226140000_statement_noncash_no_shift', rd = f => fs.readFileSync(f, 'utf8');
const M = rd(`supabase/migrations/${name}.sql`), RB = rd(`supabase/rollbacks/${name}.rollback.sql`), L = rd('tests/statement-noncash-no-shift-live-rollback.sql');
const part = (s, n) => s.split(`-- >>> ${n} >>>\n`)[1].split(`\n-- <<< ${n} <<<`)[0];
const U = n => '00000000-0000-0000-0000-' + Buffer.from(n).toString('hex').padStart(12, '0');
const SIG = 'clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)';
const D = rd('supabase/migrations/20261201230000_treasury_statement_details.sql'), S = rd('supabase/migrations/20261222090000_no_shift_payment_one_shift.sql');
let body = D.slice(D.indexOf('create function public.clinic_finance_account_statement'), D.indexOf('-- the new function gets the grants'));
const line = "where fs.register_id = p_register and p.method <> 'cash'"; assert.equal(body.split(line).length, 2);
body = body.replace(line, line + ' and clinic_finance.branch_visible(fs.branch_id)');
const rule = S.slice(S.indexOf('create function clinic_finance.no_shift_payment_shift'), S.indexOf('do $mig$'));

async function run(wall) {
  const db = new PGlite();
  try {
    await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_reception; create schema ro_inner;
      create function public.money_scope() returns text language sql stable as $$ select coalesce(nullif(current_setting('test.scope', true), ''), 'all') $$;
      create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as $$ select p is distinct from nullif(current_setting('test.hidden', true), '')::uuid $$;
      create function clinic_finance.statement_entry_details(p uuid) returns jsonb language sql stable as $$ select null::jsonb $$;
      create function clinic_finance.statement_invoice_people(p uuid) returns jsonb language sql stable as $$ select '{}'::jsonb $$;
      create function clinic_finance.account_statement_before_details(text, date, date, boolean, uuid, integer, integer, bigint) returns jsonb language sql stable as $$ select '{"closing": 500, "rows": []}'::jsonb $$;
      create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, opened_at timestamptz, ended_at timestamptz, closed_at timestamptz, is_main boolean not null default false, branch_id uuid);
      create table clinic_reception.workspaces(id uuid primary key, mode text); create table clinic_reception.patients(id uuid primary key, name text);
      create table clinic_reception.shifts(id uuid primary key, finance_shift_id uuid); create table clinic_reception.allocations(invoice_id uuid, payment_id uuid);
      create table clinic_reception.payments(id uuid primary key default gen_random_uuid(), workspace_id uuid, patient_id uuid, method text, shift_id uuid, amount numeric, reference text, created_by uuid, created_at timestamptz);
      ${rule} ${body} grant execute on function public.${SIG} to authenticated;`);
    if (wall) await db.exec(`alter function public.${SIG} set schema ro_inner; revoke all on function ro_inner.${SIG} from public, authenticated;
      create function public.clinic_finance_account_statement(p_code text, p_from date, p_to date, p_children boolean default true, p_register uuid default null, p_offset integer default 0, p_limit integer default 200, p_asof bigint default null)
      returns jsonb language plpgsql stable security definer as $$ begin return ro_inner.clinic_finance_account_statement(p_code, p_from, p_to, p_children, p_register, p_offset, p_limit, p_asof); end $$;`);
    const at = h => `'2026-12-10 ${h}+02'`, [A, B, N] = ['a', 'b', 'n'].map(U), [R1, R2, RM, BR] = ['r1', 'r2', 'rm', 'br'].map(U), W = U('w'), T = U('t');
    await db.exec(`insert into clinic_reception.workspaces values ('${W}', 'live'), ('${T}', 'trial'); insert into clinic_reception.patients values ('${U('p')}', 'مريض تجربة');
      insert into clinic_finance.shifts values
        ('${U('s1')}', '${R1}', '${A}', ${at('09:00')}, ${at('13:00')}, ${at('15:00')}, false, '${BR}'), ('${U('s2')}', '${R2}', '${A}', ${at('13:30')}, null, ${at('20:00')}, false, '${BR}'),
        ('${U('s3')}', '${RM}', '${B}', ${at('10:00')}, null, ${at('22:00')}, true, '${BR}'), ('${U('s4')}', '${R2}', '${B}', ${at('09:00')}, null, ${at('12:00')}, false, '${BR}');
      insert into clinic_reception.shifts values ('${U('x1')}', '${U('s1')}');`);
    const pay = (method, amount, by, hour, shift = null, ws = W) => db.exec(`insert into clinic_reception.payments(workspace_id, patient_id, method, shift_id, amount, reference, created_by, created_at)
      values ('${ws}', '${U('p')}', '${method}', ${shift ? `'${shift}'` : 'null'}, ${amount}, 'REF-${amount}', '${by}', ${at(hour)})`);
    await pay('instapay', 40, A, '10:00'); await pay('wallet', 60, A, '12:00'); await pay('bank', 25, A, '12:30'); await pay('pos', 90, A, '11:00', U('x1')); await pay('cash', 70, A, '11:00', U('x1'));
    await pay('instapay', 7, A, '14:00');       // two shifts cover it: the later one
    await pay('wallet', 11, B, '11:00');        // a drawer and the main safe cover it: the drawer
    await pay('instapay', 13, B, '18:00');      // the main safe alone
    await pay('instapay', 900, N, '11:00'); await pay('instapay', 800, A, '23:00'); await pay('instapay', 700, A, '10:00', null, T);   // no shift; after every shift; practice space
    const st = async r => (await db.query(`select public.clinic_finance_account_statement(null, '2026-12-10', '2026-12-10', true, '${r}') v`)).rows[0].v;
    const all = async () => { const o = {}; for (const [k, r] of [['r1', R1], ['r2', R2], ['main', RM]]) { const v = await st(r); assert.equal(v.closing, 500); o[k] = v.noncash.rows.map(x => x.amount).sort((a, b) => a - b); assert.equal(v.noncash.count, o[k].length); assert.equal(v.noncash.total, o[k].reduce((a, b) => a + b, 0)); } return o; };
    const shape = async () => JSON.stringify((await db.query(`select p.oid::regprocedure::text n, md5(pg_get_functiondef(p.oid)) d, proacl::text g from pg_proc p join pg_namespace s on s.oid = pronamespace where nspname in ('public', 'ro_inner', 'clinic_finance') order by 1`)).rows);
    const s0 = await shape();
    assert.deepEqual(await all(), { r1: [90], r2: [], main: [] }, 'before: only the card receipt');
    // an unknown body, and a second body with the same lines: nothing is applied
    const where = wall ? 'ro_inner' : 'public', def = (await db.query(`select pg_get_functiondef('${where}.${SIG}'::regprocedure) d`)).rows[0].d;
    await db.exec(def.replace('rs.id = p.shift_id', 'rs.id = p.shift_id and true')); await assert.rejects(() => db.exec(M), /0 مرة بدل 1/); await db.exec('rollback'); await db.exec(def); assert.equal(await shape(), s0);
    await db.exec(M); await assert.rejects(() => db.exec(M), /0 مرة بدل 1/); await db.exec('rollback');
    assert.deepEqual(await all(), { r1: [25, 40, 60, 90], r2: [7, 11], main: [13] });
    assert.deepEqual((await st(R1)).noncash.totals, { bank: 25, instapay: 40, pos: 90, wallet: 60 });
    await db.exec(`set test.hidden = '${BR}'`); assert.equal((await st(R1)).noncash.count, 0, 'another branch stays hidden'); await db.exec(`set test.hidden = ''`);
    await db.exec(`set test.scope = 'none'`); assert.equal((await st(R1)).noncash, undefined, 'no names without the finance scope'); await db.exec(`set test.scope = ''`);
    assert.notEqual(await shape(), s0); await db.exec(RB); assert.equal(await shape(), s0, 'exact rollback'); assert.deepEqual(await all(), { r1: [90], r2: [], main: [] });
  } finally { await db.close(); }
}
(async () => {
  assert.equal(part(L, 'body'), part(M, 'body'), 'live dry-run body == migration body'); assert.equal(part(L, 'rollback'), part(RB, 'rollback'), 'live dry-run rollback == rollback file');
  assert.match(L, /\nrollback;\s*$/); assert.ok(!/\bcommit;/i.test(L), 'never commits');
  await run(true); await run(false);
  console.log('PASS receipts without a shift are on the drawer of the person who recorded them, once'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
