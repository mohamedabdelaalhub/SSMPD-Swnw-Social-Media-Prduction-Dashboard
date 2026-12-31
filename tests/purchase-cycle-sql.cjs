// ci:fast
// «دورة الشراء» (20261231500000, public.purchase_cycle) on PGlite: the whole live dry-run runs here, on the real text of the stores and supplier functions.
// tests/fixtures/purchase-cycle.json holds the tables, the triggers and for each function its header and the migration its text comes from; the text is read from there and must have the
// md5 the fixture says. A text that main builds by changing an older one is written out in the fixture (key «body»). The other sources of the bell are stubs. Invented data only.
const fs = require('fs'), path = require('path'), crypto = require('crypto'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const root = path.resolve(__dirname, '..'), R = f => fs.readFileSync(path.join(root, f), 'utf8'), md5 = s => crypto.createHash('md5').update(s).digest('hex');
const V = '20261231500000_purchase_cycle', up = R('supabase/migrations/' + V + '.sql'), down = R('supabase/rollbacks/' + V + '.rollback.sql');
const live = R('tests/purchase-cycle-live-rollback.sql'), F = JSON.parse(R('tests/fixtures/purchase-cycle.json'));
const block = (s, a, b) => { const i = s.indexOf(a + '\n'), j = s.indexOf(b, i); assert(i >= 0 && j > i, a); return s.slice(i + a.length + 1, j); };
assert.equal(block(live, '-- >>> body >>>', '-- <<< body'), block(up, '-- >>> body >>>', '-- <<< body'), 'the live dry-run holds the file');
assert.equal(block(live, '-- >>> rollback >>>', '-- <<< rollback'), block(down, '-- >>> rollback >>>', '-- <<< rollback'), 'and its rollback');
assert(/^begin;$/m.test(live) && /\nrollback;\s*$/.test(live) && !/^commit;/m.test(live), 'one transaction that ends in rollback');
assert(!/b0000000-0000|0000-4000-8000-000000000002/.test(up), 'no branch is known by its id');
function text(f) {
  if (f.body != null) return f.body;
  const s = R('supabase/migrations/' + f.file), re = /\bas\s+(\$[a-z_]*\$)/gi; let m;
  while ((m = re.exec(s))) { const from = m.index + m[0].length, e = s.indexOf(m[1], from), b = e > 0 ? s.slice(from, e) : ''; if (md5(b) === f.md5) return b; }
  throw Error('the text of the function is no longer in ' + f.file + ': ' + f.head.split('\n')[0]);
}
(async () => {
  const db = new PGlite(), q = async (s, a) => (await db.query(s, a || [])).rows;
  await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;create schema clinic_reception;create schema clinic_finance;create schema clinic_prices;create schema modreq;
    set check_function_bodies=off;grant usage on schema public,auth to authenticated;
    create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
    create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
    create function public.is_supervisor() returns boolean language sql stable as $$select false$$;
    create function modreq.home_inbox_before_claude_asks() returns jsonb language sql stable as $$select '{"notices":[],"unread":0}'::jsonb$$;
    create function modreq.ask_inbox_merge(b jsonb) returns jsonb language sql stable as $$select b$$;`);
  // tables ask for functions in their defaults, and functions for tables in their types: what is not ready waits for the next round
  let todo = [...F.tables, ...F.functions.filter(f => !/FUNCTION public\.is_supervisor/.test(f.head)).map(f => { const b = text(f); assert.equal(md5(b), f.md5); return f.head + '\nAS $function$' + b + '$function$;'; }), ...F.triggers], n = 0, why = '';
  while (todo.length && todo.length !== n) { n = todo.length; const wait = []; for (const s of todo) try { await db.exec('begin;' + s + ';commit;'); } catch (e) { await db.exec('rollback'); wait.push(s); why = e.message + ' <- ' + s.slice(0, 200); } todo = wait; }
  assert.equal(todo.length, 0, todo.length + ' not created, the last: ' + why);
  await db.exec(`revoke all on all functions in schema public, clinic_reception, clinic_finance from public;set session_replication_role=replica;
    insert into public.inventory_branches(id,name) values('00000000-0000-4000-8000-000000000002','فرع أ');insert into public.branch_settings(branch_id,is_default,sort) values('00000000-0000-4000-8000-000000000002',true,1);
    insert into public.inventory_locations(id,name,kind,branch_id,is_main) values('00000000-0000-4000-8000-000000000001','الرئيسي','central',null,true);
    insert into clinic_finance.supply_price_tiers(min_cost,percent) values(0,150),(5,100),(50,75),(200,40);insert into clinic_prices.unit_rounding values(true,'nearest');
    insert into clinic_finance.accounts(code,name,kind) values('1131','مخزون','asset'),('2111','موردون','liability'),('5122','فروق مرتجعات','expense'),('5121','مستلزمات','expense');set session_replication_role=origin;`);
  const state = async () => (await q(`select (select md5(string_agg(p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce((select string_agg(x::text,',' order by x::text) from unnest(p.proacl) x),''),'|' order by p.oid::regprocedure::text)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where p.prokind='f' and n.nspname in('public','clinic_reception','clinic_finance','modreq')) f, (select count(*) from pg_class where relkind in ('r','i') and relnamespace='clinic_finance'::regnamespace) t, (select count(*) from pg_trigger) g, (select count(*) from public.inventory_movements) m, (select count(*) from clinic_finance.entries) e`))[0];
  const before = await state();

  // ---------- the whole live dry-run
  const rows = (await db.exec(live)).flatMap(r => r.rows).filter(r => r.result);
  if (process.env.SHOW) for (const r of rows) console.log(r.n, r.result, r.what, r.detail || '');
  assert.deepEqual(rows.filter(r => r.result !== 'PASS'), []);
  assert.equal(rows.length, 51, 'the 50 checks and their count');
  assert.deepEqual(await state(), before, 'nothing stays');

  // ---------- the files themselves: once, stopped by a text that is not the expected one, exact way back
  const refuse = async (s, re, want) => { await assert.rejects(() => db.exec(s), re); await db.exec('rollback'); assert.deepEqual(await state(), want || before); };
  await refuse(down, /غير مطبّق/);
  const was = (await q("select pg_get_functiondef('clinic_finance.supplier_receive_base(uuid,jsonb,text)'::regprocedure) d"))[0].d;
  await db.exec(was.replace('begin', 'begin -- another change')); await refuse(up, /مختلف عن المتوقع/, await state()); await db.exec(was); assert.deepEqual(await state(), before);
  await db.exec(up); const applied = await state(); await refuse(up, /من قبل/, applied);
  // a recorded order stops the way back
  await db.exec(`set session_replication_role=replica;insert into public.inventory_suppliers(id,name) values('90000000-0000-4000-8000-000000000001','مورد تجربة');insert into public.admins(id,user_id,name,email,role) values('90000000-0000-4000-8000-000000000002',gen_random_uuid(),'تجربة','a@example.invalid','general_manager');
    insert into clinic_finance.purchase_orders(branch_id,no,location_id,supplier_id,reference,invoice_date,total,recorded_by,token) values('00000000-0000-4000-8000-000000000002',1,'00000000-0000-4000-8000-000000000001','90000000-0000-4000-8000-000000000001','T-1',current_date,1,'90000000-0000-4000-8000-000000000002',gen_random_uuid());set session_replication_role=origin;`);
  await refuse(down, /أوقف دورة الشراء/, applied);
  await assert.rejects(() => db.exec("update clinic_finance.purchase_orders set status='received', received_by=recorded_by, received_at=now()"), /check/, 'the table itself refuses one person for both steps');
  await db.exec('delete from clinic_finance.purchase_orders');
  await db.exec(down); assert.deepEqual(await state(), before, 'the way back is exact');
  await db.close(); console.log('purchase-cycle-sql passed (' + (rows.length - 1) + ' checks)');
})().catch(e => { console.error(e); process.exit(1); });
