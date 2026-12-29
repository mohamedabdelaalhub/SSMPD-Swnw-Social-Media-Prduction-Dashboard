// ci:fast
// Stores of the branches (20261229600000, 20261229610000, 20261229620000) on PGlite: the whole live dry-run runs here, on the real text of the functions.
// tests/fixtures/stores-branch-split.json holds the tables, and for each function its header and the migration its text comes from. The text is read from that migration and must have
// the md5 the fixture and the three files expect; a text that main builds by changing an older one is written out in the fixture (key «body»).
// Only what the stores need is in this copy, so some screens of the reception and the accounts answer «does not exist», before and after alike. ABSENT lists them: they are proved by the
// same file on a full copy of the structure and on the live system. Invented people, stores, branches and amounts.
const fs = require('fs'), path = require('path'), crypto = require('crypto'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const root = path.resolve(__dirname, '..'), R = f => fs.readFileSync(path.join(root, f), 'utf8'), md5 = s => crypto.createHash('md5').update(s).digest('hex');
const V = ['20261229600000_stores_branch_gate', '20261229610000_stores_branch_side_doors', '20261229620000_stores_entry_branch'];
const live = R('tests/stores-branch-split-live-rollback.sql'), F = JSON.parse(R('tests/fixtures/stores-branch-split.json'));
const block = (s, a, b) => { const i = s.indexOf(a + '\n'), j = s.indexOf(b, i); assert(i >= 0 && j > i, a); return s.slice(i + a.length + 1, j); };
const up = V.map(v => R('supabase/migrations/' + v + '.sql')), down = V.map(v => R('supabase/rollbacks/' + v + '.rollback.sql'));
V.forEach((v, i) => {
  assert.equal(block(live, '-- >>> body ' + v + ' >>>', '-- <<< body'), block(up[i], '-- >>> body >>>', '-- <<< body'), v + ': the live dry-run holds the file');
  assert.equal(block(live, '-- >>> rollback ' + v + ' >>>', '-- <<< rollback'), block(down[i], '-- >>> rollback >>>', '-- <<< rollback'), v + ': and its rollback');
  assert(!/b0000000-0000|0000-4000-8000-000000000002/.test(up[i]), v + ': no branch is known by its id');
});
function text(f) {
  if (f.body != null) return f.body;
  const s = R('supabase/migrations/' + f.file), re = /\bas\s+(\$[a-z_]*\$)/gi; let m;
  while ((m = re.exec(s))) { const from = m.index + m[0].length, e = s.indexOf(m[1], from), b = e > 0 ? s.slice(from, e) : ''; if (md5(b) === f.md5) return b; }
  throw Error('the text of the function is no longer in ' + f.file + ': ' + f.head.split('\n')[0]);
}
const SHOW = !!process.env.SHOW, ABSENT = new Set(['clinic_finance_supplier_invoices', 'clinic_finance_supplier_invoices statement', 'clinic_finance_supplier_page', 'clinic_review_inbox', 'report_stock_shortage_expiry', 'report_stock_shortage_expiry (branch)', 'supply_sale sell']);
// once as the branches are today, once with the entity level above them (20261229500000), where a branch cannot have settings without an entity
async function run(entities) {
  const db = new PGlite(), q = async (s, a) => (await db.query(s, a || [])).rows;
  await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;create schema storage;create schema clinic_reception;create schema clinic_finance;
    create schema clinic_prices;create schema clinic_people;set check_function_bodies=off;grant usage on schema public,auth to authenticated;
    create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
    create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;grant execute on function auth.uid() to authenticated;`);
  // tables ask for functions in their rules, and functions ask for tables in their types: what is not ready waits for the next round
  let todo = [...F.tables, ...F.functions.map(f => { const b = text(f); assert.equal(md5(b), f.md5); return f.head + '\nAS $function$' + b + '$function$;'; })], n = 0, why = '';
  while (todo.length && todo.length !== n) { n = todo.length; const wait = []; for (const s of todo) try { await db.exec(s); } catch (e) { wait.push(s); why = e.message + ' <- ' + s.slice(0, 200); } todo = wait; }
  assert.equal(todo.length, 0, todo.length + ' not created, the last: ' + why);
  await db.exec(`revoke all on all functions in schema public, clinic_reception, clinic_finance from public;`);
  for (const f of F.functions.filter(x => x.grant.length)) { const s = (await q('select oid::regprocedure::text s from pg_proc where md5(prosrc)=$1 and proname=$2', [f.md5, f.head.match(/FUNCTION [a-z_]+\.([a-z_0-9]+)\(/)[1]]))[0].s; await db.exec(`grant execute on function ${s} to ${f.grant.join(',')}`); }
  await db.exec(`set session_replication_role=replica;
    insert into public.inventory_branches(id,name) values('00000000-0000-4000-8000-000000000002','فرع أ'),('b0000000-0000-4000-8000-000000000002','فرع ب');
    insert into public.branch_settings(branch_id,is_default,sort) values('00000000-0000-4000-8000-000000000002',true,1),('b0000000-0000-4000-8000-000000000002',false,2);
    insert into public.inventory_locations(id,name,kind,branch_id) values('00000000-0000-4000-8000-000000000001','الرئيسي','central',null),('30000000-0000-4000-8000-000000000001','مخزن أ','substore','00000000-0000-4000-8000-000000000002');
    insert into auth.users(id) values('20000000-0000-4000-8000-000000000001'),('20000000-0000-4000-8000-000000000002');
    insert into public.admins(id,user_id,name,email,role) values('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','تجربة','a@example.invalid','super_admin'),('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000002','تجربة','b@example.invalid','nursing');
    insert into public.inventory_location_staff(location_id,admin_id,responsibility) values('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','storekeeper');
    insert into clinic_reception.workspaces(id,name,mode,owner_id,branch_id) values('40000000-0000-4000-8000-000000000001','الاستقبال','live','10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');
    insert into clinic_reception.settings(id,live_enabled,cutover_at) values(true,true,now());insert into public.report_registry(code,title,area) values('stock_shortage_expiry','x','stock');set session_replication_role=origin;`);
  if (entities) await db.exec(`create table public.org_entities(id uuid primary key default gen_random_uuid(),name_ar text not null unique,kind text not null check(kind in('clinic','hospital','management')),sort integer not null default 50);
    insert into public.org_entities(name_ar,kind,sort) values('كيان أ','clinic',1),('كيان ب','hospital',2);alter table public.branch_settings add column entity_id uuid references public.org_entities(id);
    update public.branch_settings s set entity_id=e.id from public.org_entities e where e.kind=case when s.is_default then 'clinic' else 'hospital' end;alter table public.branch_settings alter column entity_id set not null;`);
  const state = async () => (await q(`select (select md5(string_agg(p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce((select string_agg(x::text,',' order by x::text) from unnest(p.proacl) x),''),'|' order by p.oid::regprocedure::text)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where p.prokind='f' and n.nspname in('public','clinic_reception','clinic_finance')) f, (select md5(string_agg(x::text,'|' order by x.tablename,x.policyname)) from pg_policies x) p, (select count(*) from public.inventory_movements) m, (select count(*) from clinic_finance.entries) e`))[0];
  const before = await state();

  // ---------- the whole live dry-run
  const rows = (await db.exec(live)).flatMap(r => r.rows).filter(r => r.result && r.result !== 'INFO'), name = r => r.what.replace('its own people can: ', '');
  if (SHOW) for (const r of rows) console.log(r.n, r.result, r.what);
  assert.deepEqual(rows.filter(r => r.result !== 'PASS' && !(r.n === 5 && ABSENT.has(name(r)))).map(r => r.what), []);
  assert(rows.length > 120 && rows.filter(r => r.n === 5 && r.result === 'PASS').length >= 25, 'the checks are there: ' + rows.length);
  assert.deepEqual(await state(), before, 'and nothing stays');

  // ---------- the files themselves: in order, once, stopped by a text that is not the expected one, exact rollback
  const refuse = async (s, re, want) => { await assert.rejects(() => db.exec(s), re); await db.exec('rollback'); assert.deepEqual(await state(), want || before); };
  await refuse(up[1], /20261229600000/); await refuse(up[2], /20261229600000/); await refuse(down[0], /غير مطبّق/);
  const was = (await q("select pg_get_functiondef('public.inventory_prepare_count(uuid)'::regprocedure) d"))[0].d;
  await db.exec(was.replace('begin', 'begin -- another change')); await refuse(up[0], /مختلف عن المتوقع/, await state()); await db.exec(was); assert.deepEqual(await state(), before);
  for (const s of up) await db.exec(s);
  const all = await state(); await refuse(up[0], /من قبل/, all); await refuse(down[0], /أولًا/, all);
  for (const s of [...down].reverse()) await db.exec(s);
  assert.deepEqual(await state(), before, 'the rollback is exact');
  await db.close(); return rows.length;
}
(async () => { const a = await run(false), b = await run(true); console.log('stores-branch-split-sql passed (' + a + ' checks, and ' + b + ' with entities)'); })().catch(e => { console.error(e); process.exit(1); });
