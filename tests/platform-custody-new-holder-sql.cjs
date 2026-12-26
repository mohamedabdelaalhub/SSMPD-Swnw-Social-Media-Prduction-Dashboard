// ci:fast
// 20261224450000: the person in charge of «عهدة المنصات» can change while shares are only on their way; a shift that is not reviewed, held money,
// a payment or a return that waits still refuse. The real function text comes from 20261207300000 (invented people and amounts).
const { PGlite } = require('@electric-sql/pglite'), fs = require('fs'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(f, 'utf8'), V = '20261224450000_platform_custody_new_holder';
const src = R('supabase/migrations/20261207300000_platform_custody_own_register.sql'), i = src.indexOf('create function clinic_finance.platform_custody_ensure_register');
const fn = src.slice(i, src.indexOf('end $$;', i) + 7), up = R(`supabase/migrations/${V}.sql`), down = R(`supabase/rollbacks/${V}.rollback.sql`), live = R('tests/platform-custody-new-holder-live-rollback.sql');
const A = '00000000-0000-4000-8000-00000000000a', B = '00000000-0000-4000-8000-00000000000b', G = '00000000-0000-4000-8000-0000000000f1';
(async () => {
  const body = s => s.slice(s.indexOf('do $mig$'), s.indexOf('end $mig$;') + 10);
  assert.ok(live.includes('-- >>> body >>>\n' + body(up)), 'the live test holds the migration body'); assert.ok(live.includes('-- >>> rollback >>>\n' + body(down)), 'and the rollback body');
  const db = new PGlite();
  await db.exec(`set check_function_bodies=off; create role anon; create role authenticated; create schema clinic_finance;
    create table public.admins(id uuid primary key, name text, active boolean default true);
    create function public.my_admin_id() returns uuid language sql as $$ select '${A}'::uuid $$;
    create table clinic_finance.registers(id uuid primary key, assigned_to uuid, treasury_kind text);
    create table clinic_finance.platform_custody_registers(register_id uuid);
    create table clinic_finance.shifts(id int, register_id uuid, cashier_id uuid, status text, opened_at timestamptz default now());
    create table clinic_finance.audit(actor uuid, action text, entity_id uuid, detail jsonb);
    create table clinic_finance.h(platform text, in_transit numeric default 0, pending_pay numeric default 0, returning_ numeric default 0, held numeric default 0);
    create function clinic_finance.platform_custody_held() returns setof clinic_finance.h language sql as $$ select * from clinic_finance.h $$;
    insert into public.admins values ('${A}','مسؤول أول'),('${B}','مسؤول تاني'); insert into clinic_finance.registers values ('${G}','${A}','collection'); insert into clinic_finance.platform_custody_registers values ('${G}');`);
  await db.exec(fn); await db.exec('revoke all on function clinic_finance.platform_custody_ensure_register(uuid) from public, anon, authenticated');
  const def = async () => (await db.query(`select pg_get_functiondef('clinic_finance.platform_custody_ensure_register(uuid)'::regprocedure) d, (select proacl::text from pg_proc where proname='platform_custody_ensure_register') a`)).rows[0];
  const change = async to => { try { await db.query('select clinic_finance.platform_custody_ensure_register($1)', [to]); return 'ok'; } catch (e) { return e.message; } };
  const state = async rows => { await db.exec('delete from clinic_finance.h; delete from clinic_finance.shifts;'); await db.query('update clinic_finance.registers set assigned_to=$1', [A]); for (const r of rows) await db.query('insert into clinic_finance.h values ($1,$2,$3,$4,$5)', [r.p || 'vezeeta', r.t || 0, r.pay || 0, r.ret || 0, r.held || 0]); };
  const before = await def();
  await state([{ t: 90 }]); assert.match(await change(B), /لسه فيها فلوس/, 'the old rule: refused');
  await db.exec(up);
  await state([{ t: 90 }, { p: 'akshef', t: 30 }]); assert.equal(await change(B), 'ok'); assert.equal((await db.query('select assigned_to a from clinic_finance.registers')).rows[0].a, B);
  assert.deepEqual((await db.query("select detail->>'to' t from clinic_finance.audit")).rows, [{ t: B }]);
  for (const r of [{ held: 40, t: 90 }, { pay: 10 }, { ret: 5 }]) { await state([r]); assert.match(await change(B), /لسه فيها فلوس/, JSON.stringify(r)); }
  await state([{ held: 100 }, { p: 'akshef', held: -100 }]); assert.match(await change(B), /لسه فيها فلوس/, 'two platforms never cancel each other');
  await state([{ t: 90 }]); await db.query("insert into clinic_finance.shifts values (1,$1,$2,'submitted')", [G, A]); assert.match(await change(B), /اقفل وردية/); await db.exec("update clinic_finance.shifts set status='reviewed'"); assert.equal(await change(B), 'ok');
  await db.exec(`update public.admins set active=false where id='${A}'`); await state([{ t: 90 }]); assert.equal(await change(B), 'ok', 'the old person has left');
  await assert.rejects(db.exec(up), /expected version/, 'applied once'); await db.exec('rollback');
  await db.exec(down); assert.deepEqual(await def(), before, 'the rollback restores the function and its grants exactly');
  console.log('platform custody new holder: ok'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
