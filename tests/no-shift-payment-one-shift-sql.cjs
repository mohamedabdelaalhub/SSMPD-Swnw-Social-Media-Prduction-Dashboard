// ci:fast
// 20261222090000 (staff report via the owner 2026-12-22 «حاسبلي حالة واخدة حقنة مرتين»): a no-shift payment (wallet / instapay / bank)
// is joined to ONE shift only. PGlite over stand-ins that carry the exact live anchor lines of the two report functions (the live
// bodies are exercised by tests/no-shift-payment-one-shift-live-rollback.sql). Checks: the md5 guard refuses an unexpected body,
// before = the payment twice for a cashier with two overlapping shifts, after = once (latest-opened shift), the older shift alone no
// longer shows it, a non-main shift wins over a main one, a drawer payment and a single shift are unchanged, idempotency refused,
// the helper has no grant to app roles, exact rollback (md5 back, helper gone).
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  try {
    await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_reception; create schema ro_inner;
      create table clinic_finance.shifts(id uuid primary key, cashier_id uuid, opened_at timestamptz, closed_at timestamptz, is_main boolean default false);
      create table clinic_reception.shifts(id uuid primary key, finance_shift_id uuid);
      create table clinic_reception.payments(id uuid primary key, shift_id uuid, created_by uuid, created_at timestamptz, method text, amount numeric);`);
    // stand-ins: same CTE names and the exact anchor lines of the live bodies
    const A = `create function ro_inner.clinic_finance_shift_movements(p_shift uuid default null,p_from date default null,p_to date default null,p_cashier uuid default null,p_register uuid default null)
returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare ids uuid[]; v jsonb;
begin
 select array_agg(fs.id) into ids from clinic_finance.shifts fs where (p_shift is null or fs.id=p_shift) and (p_cashier is null or fs.cashier_id=p_cashier);
 with fsh as (select fs.id,fs.cashier_id,fs.opened_at,coalesce(fs.closed_at,now()) until_at from clinic_finance.shifts fs where fs.id=any(ids)),
 rsh as (select rs.id rid,f.* from clinic_reception.shifts rs join fsh f on f.id=rs.finance_shift_id),
 rpay as (
   select rp.*,f.id fid from clinic_reception.payments rp join rsh f on f.rid=rp.shift_id
   union all
   select rp.*,f.id from clinic_reception.payments rp join fsh f on rp.shift_id is null and rp.created_by=f.cashier_id and rp.created_at between f.opened_at and f.until_at),
 x as (select 1)
 select coalesce(jsonb_agg(jsonb_build_object('source_id',id,'shift_id',fid,'amount',amount) order by fid, id),'[]') into v from rpay;
 return jsonb_build_object('rows',v);
end $$;`;
    const B = `create function clinic_finance.day_movements_before_money_scope(p_shift uuid default null, p_from date default null, p_to date default null, p_cashier uuid default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ids uuid[]; v jsonb;
begin
  select array_agg(fs.id) into ids from clinic_finance.shifts fs where (p_shift is null or fs.id = p_shift) and (p_cashier is null or fs.cashier_id = p_cashier);
  with fsh as (
    select fs.id, fs.cashier_id, fs.opened_at, coalesce(fs.closed_at, now()) until_at from clinic_finance.shifts fs where fs.id = any(ids)),
  pays as (
      select rp.*, f.id fid
      from clinic_reception.payments rp join fsh f on rp.shift_id is null and rp.created_by = f.cashier_id and rp.created_at between f.opened_at and f.until_at),
  y as (select 1)
  select coalesce(jsonb_agg(jsonb_build_object('source_id', id, 'shift_id', fid, 'amount', amount) order by fid, id), '[]') into v from pays;
  return jsonb_build_object('payments', v);
end $$;`;
    await db.exec(A); await db.exec(B);
    await db.exec(`grant execute on function ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid) to authenticated;`);
    const md5 = async sig => (await db.query(`select md5(prosrc) m from pg_proc where oid = '${sig}'::regprocedure`)).rows[0].m;
    const SA = 'ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', SB = 'clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)';
    const mA = await md5(SA), mB = await md5(SB);
    const M0 = fs.readFileSync('supabase/migrations/20261222090000_no_shift_payment_one_shift.sql', 'utf8');
    const RB0 = fs.readFileSync('supabase/rollbacks/20261222090000_no_shift_payment_one_shift.rollback.sql', 'utf8');
    assert.ok(M0.includes('51fd3390384aaf25cc4c8299004ad0cf') && M0.includes('e2cda9ef6fd3a3409ddd2bd3036ceac1'), 'live md5s in the migration');
    const sub = s => s.replaceAll('51fd3390384aaf25cc4c8299004ad0cf', mA).replaceAll('e2cda9ef6fd3a3409ddd2bd3036ceac1', mB);
    const M = sub(M0), RB = sub(RB0);
    // the live test embeds the migration body exactly
    { const T = fs.readFileSync('tests/no-shift-payment-one-shift-live-rollback.sql', 'utf8'); const lb = T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
      assert.equal(lb, M0.split('\nbegin;\n')[1].split('\ncommit;')[0], 'live dry-run body == migration body'); assert.match(T, /\nrollback;\s*$/); }
    // an unexpected body (the real live md5 ≠ stand-in) is refused, nothing changed
    await assert.rejects(() => db.exec(M0), /اتغيّر/); await db.exec('rollback');
    assert.equal(await md5(SA), mA); assert.equal((await db.query("select to_regprocedure('clinic_finance.no_shift_payment_shift(uuid,timestamptz)') r")).rows[0].r, null);

    const C = '00000000-0000-4000-8000-0000000000c1', S1 = '00000000-0000-4000-8000-000000000011', S2 = '00000000-0000-4000-8000-000000000012', SM = '00000000-0000-4000-8000-000000000013';
    const P = '00000000-0000-4000-8000-0000000000a1', PD = '00000000-0000-4000-8000-0000000000a2', RS = '00000000-0000-4000-8000-0000000000b2';
    await db.query(`insert into clinic_finance.shifts values ($1,$4,now()-interval '5 hours',null,false), ($2,$4,now()-interval '2 hours',null,false), ($3,$4,now()-interval '6 hours',null,true)`, [S1, S2, SM, C]);
    await db.query(`insert into clinic_reception.shifts values ($1,$2)`, [RS, S2]);
    await db.query(`insert into clinic_reception.payments values ($1,null,$3,now()-interval '1 hour','wallet',50), ($2,$4,$3,now()-interval '30 minutes','cash',100)`, [P, PD, C, RS]);
    const rowsA = async (args) => (await db.query(`select ro_inner.clinic_finance_shift_movements(${args})->'rows' r`)).rows[0].r;
    const rowsB = async (args) => (await db.query(`select clinic_finance.day_movements_before_money_scope(${args})->'payments' r`)).rows[0].r;
    const n = (rows, id) => rows.filter(r => r.source_id === id).length;
    // before: the wallet receipt is counted on all 3 shifts covering it
    assert.equal(n(await rowsA(`p_cashier => '${C}'`), P), 3); assert.equal(n(await rowsB(`p_cashier => '${C}'`), P), 3);
    const s2Before = await rowsA(`p_shift => '${S2}'`), s2BeforeB = await rowsB(`p_shift => '${S2}'`);
    await db.exec(M);
    // after: once, on the latest-opened NON-main shift (S2), for both functions
    for (const f of [rowsA, rowsB]) {
      const all = await f(`p_cashier => '${C}'`); assert.equal(n(all, P), 1, 'once'); assert.equal(all.find(r => r.source_id === P).shift_id, S2);
      assert.equal(n(await f(`p_shift => '${S1}'`), P), 0, 'older shift alone no longer shows it');
      assert.equal(n(await f(`p_shift => '${SM}'`), P), 0, 'main shift loses to a non-main one');
    }
    assert.deepEqual(await rowsA(`p_shift => '${S2}'`), s2Before, 'the chosen shift alone: unchanged'); assert.deepEqual(await rowsB(`p_shift => '${S2}'`), s2BeforeB);
    assert.equal(n(await rowsA(`p_cashier => '${C}'`), PD), 1, 'drawer payment unchanged');
    // tie on opened_at → the highest id; only a main shift covering → the main one
    await db.query(`update clinic_finance.shifts set opened_at = (select opened_at from clinic_finance.shifts where id = $1) where id = $2`, [S2, S1]);
    assert.equal((await db.query(`select clinic_finance.no_shift_payment_shift($1, now()-interval '1 hour') s`, [C])).rows[0].s, S2);
    await db.query(`update clinic_finance.shifts set closed_at = now()-interval '3 hours' where id in ($1,$2)`, [S1, S2]);
    assert.equal((await db.query(`select clinic_finance.no_shift_payment_shift($1, now()-interval '1 hour') s`, [C])).rows[0].s, SM);
    // owner / volatility / security / grants kept; helper: no app-role grant
    const pr = (await db.query(`select provolatile v, prosecdef d, proacl::text a from pg_proc where oid = '${SA}'::regprocedure`)).rows[0];
    assert.equal(pr.v, 's'); assert.equal(pr.d, true); assert.match(pr.a, /authenticated=X/);
    assert.doesNotMatch((await db.query(`select coalesce(proacl::text,'') a from pg_proc where proname = 'no_shift_payment_shift'`)).rows[0].a, /authenticated|anon|(^|[{,])=X/);
    // a second run is refused (md5 no longer the reviewed one), nothing changes
    await assert.rejects(() => db.exec(M), /already exists|اتغيّر/); await db.exec('rollback');
    // exact rollback
    await db.exec(RB);
    assert.equal(await md5(SA), mA); assert.equal(await md5(SB), mB);
    assert.equal((await db.query("select to_regprocedure('clinic_finance.no_shift_payment_shift(uuid,timestamptz)') r")).rows[0].r, null);
    console.log('PASS no-shift payment → one shift: md5 guard, once instead of 3×, latest non-main shift, older/main shift alone without it, chosen shift + drawer unchanged, tie → id, grants kept, exact rollback');
  } finally { await db.close(); }
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
