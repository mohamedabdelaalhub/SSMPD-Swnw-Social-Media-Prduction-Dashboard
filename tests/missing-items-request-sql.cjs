// ci:fast
// 20261228130000 «طلب النواقص» (public.inventory_missing) on PGlite over the REAL stores files (items, lots, stores, «طلب مستلزمات», the home card, the inventory part of the orange
// button). Covers: who asks (the head nurse with a grant) and who does not, who decides (the store's manager, GM, super; never the maker, never the storekeeper), a plain nurse loses the
// button and the server refuses her, everyone else keeps it, an open old request of a nurse can still be closed, refused forms, one token once, approve and reject once, no movement,
// no price, dispatch refused, the snapshot, the home card, the inbox row, a missing anchor stops the file, the live dry-run file, the exact rollback.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const root = path.resolve(__dirname, '..'), R = f => fs.readFileSync(path.join(root, f), 'utf8'), V = '20261228130000_missing_items_request';
const up = R('supabase/migrations/' + V + '.sql'), down = R('supabase/rollbacks/' + V + '.rollback.sql'), live = R('tests/missing-items-request-live-rollback.sql');
const cut = (s, m) => s.split('-- >>> ' + m + ' >>>\n')[1].split('-- <<< ' + m + ' <<<')[0].trim();
assert.equal(cut(live, 'body'), cut(up, 'body'), 'the live test holds the migration body'); assert.equal(cut(live, 'rollback'), cut(down, 'rollback'), 'and the rollback body');
const id = n => '10000000-0000-4000-8000-' + String(n).padStart(12, '0'), BR = '00000000-0000-4000-8000-000000000002', CENTRAL = '00000000-0000-4000-8000-000000000001', tok = () => require('crypto').randomUUID();
const PEOPLE = { 1: 'super_admin', 2: 'head_nursing', 3: 'nursing', 4: 'nursing', 5: 'reception', 6: 'accountant', 7: 'reception', 8: 'reception', 9: 'general_manager', 10: 'nursing', 11: 'doctor_assistant' };
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;create schema clinic_finance;create schema clinic_reception;
    create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
    create table public.admins(id uuid primary key,user_id uuid unique references auth.users(id) on delete cascade,name text,email text,role text,active boolean default true);create table public.admin_extra_roles(admin_id uuid,role text);
    create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and active$$;
    create function public.has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r) or exists(select 1 from public.admin_extra_roles where admin_id=public.my_admin_id() and role=r)$$;
    create function public.is_supervisor() returns boolean language sql stable as $$select false$$;
    create function clinic_reception.can_see_cost() returns boolean language sql stable security definer as $$select public.has_role('general_manager') or public.has_role('super_admin')$$;
    create table clinic_finance.periods(closed_through date primary key);create table clinic_finance.entries(id uuid);
    create function public.clinic_review_inbox() returns jsonb language sql stable security definer as $$select jsonb_build_object('visible',true,'requests','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0))$$;
    create table public.task_projects(id uuid primary key default gen_random_uuid(),title text,description text,created_by uuid,manager_id uuid,archived_at timestamptz);
    create table public.task_project_members(project_id uuid,admin_id uuid,role_name text,unique(project_id,admin_id));
    create table public.tasks(id uuid primary key default gen_random_uuid(),project_id uuid,title text,description text,expected_output text,assignee_id uuid,created_by uuid,status text,priority text,due_at timestamptz,completed_at timestamptz,updated_at timestamptz);
    create table public.task_updates(task_id uuid,author_id uuid,body text,status_from text,status_to text);create table public.task_notifications(recipient_id uuid,task_id uuid,kind text,message text);
    grant usage on schema public to authenticated;`);
  await db.exec(R('supabase/migrations/202610130003_inventory_module.sql').replace('create extension if not exists pgcrypto;', '').split('-- التنبيهات والجرد الدوري يعملان تلقائياً')[0]);
  for (const f of ['202610160001_inventory_lots_suppliers', '202610160003_inventory_locations_transfers', '202610160005_inventory_staff_supplies']) await db.exec(R('supabase/migrations/' + f + '.sql'));
  { const f = R('supabase/migrations/202610160006_personal_home.sql'), i = f.indexOf('create or replace function public.personal_home_supplies()'); await db.exec(f.slice(i, f.indexOf('create or replace function public.personal_home_inbox()'))); }
  await db.exec('alter table public.inventory_request_lines add column requested_unit_cost numeric;');
  for (const [n, r] of Object.entries(PEOPLE)) { await db.query('insert into auth.users(id) values($1)', [id(900 + +n)]); await db.query('insert into public.admins values($1,$2,$3,$4,$5,true)', [id(n), id(900 + +n), 'موظف تجربة ' + n, 'n' + n + '@example.invalid', r]); }
  await db.query("insert into public.admin_extra_roles values($1,'reception')", [id(10)]);
  const as = async n => { await db.exec('reset role'); await db.query("select set_config('request.jwt.claim.sub',$1,false)", [n ? id(900 + n) : '']); if (n) await db.exec('set role authenticated'); };
  const own = async (s, a = []) => { await as(0); return (await db.query(s, a)).rows; };
  const call = async (n, fn, a = []) => { await as(n); try { return (await db.query(`select public.${fn}(${a.map((_, i) => '$' + (i + 1)).join(',')}) v`, a)).rows[0].v; } finally { await as(0); } };
  const M = (n, a, p) => call(n, 'inventory_missing', [a, p || {}]);
  const snapAll = async () => own("select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_finance','clinic_reception') and p.prokind='f' order by 1");

  const [S, S2] = (await own('select id from public.inventory_locations where branch_id=$1 order by name', [BR])).map(r => r.id);
  const item = async (n, min) => (await own("insert into public.inventory_items(name,category,base_unit,minimum_quantity,created_by) values($1,'عام','علبة',$2,$3) returning id", [n, min, id(1)]))[0].id;
  const gl = await item('جوانتي تجربة', 10), ct = await item('قطن تجربة', 5), ga = await item('شاش تجربة', 2);
  const put = (i, l, q) => own("insert into public.inventory_movements(item_id,location_id,movement_type,quantity_delta,unit_cost,created_by) values($1,$2,'opening_balance',$3,7,$4)", [i, l, q, id(1)]);
  await put(gl, S, 4); await put(ga, S, 30); await put(gl, S2, 90);
  for (const n of [2, 3, 4, 5, 6, 10, 11]) await call(1, 'inventory_supply_set_permissions', [id(n), [S]]);
  await own("insert into public.inventory_location_staff values($1,$2,'manager'),($1,$3,'storekeeper')", [S, id(7), id(8)]);
  // two old requests of a nurse, made before the file
  const line = [{ item_id: ga, quantity: 3 }], oldA = await call(3, 'inventory_supply_create', [S, JSON.stringify(line), 'للعمل', tok()]), oldB = await call(4, 'inventory_supply_create', [S, JSON.stringify(line), 'للعمل', tok()]);

  await assert.rejects(() => db.exec(up), /query returned no rows/, 'without the orange button part it stops'); await db.exec('rollback');
  await db.exec(R('supabase/migrations/20261220010000_inbox_inventory_4.sql'));
  { const f = (await own("select pg_get_functiondef('public.inventory_supply_snapshot()'::regprocedure) d"))[0].d; await db.exec(f.replace("jsonb_build_object('me',me,", "jsonb_build_object( 'me',me,")); await assert.rejects(() => db.exec(up), /نقطة الربط رقم 4/, 'a changed function stops the whole file'); await db.exec('rollback'); await db.exec(f); }
  const before = await snapAll(); await db.exec(up); await assert.rejects(() => db.exec(up), /من قبل/); await db.exec('rollback');

  // ---------- the button and the old request
  const button = n => call(n, 'inventory_supply_my_access');
  assert.deepEqual([await button(3), await button(4)], [true, true], 'a nurse whose request is still open sees it');
  await call(8, 'inventory_supply_process', [oldA, 'dispatch', '']); await call(8, 'inventory_supply_process', [oldB, 'reject', 'مش متاح']); assert.deepEqual([await button(3), await button(4)], [true, false], 'handed over: until she confirms; refused: closed');
  const nurse = await call(3, 'inventory_supply_snapshot'); assert.deepEqual([nurse.locations, nurse.requests.length, nurse.can_missing], [[], 1, false], 'no store to ask from'); await call(3, 'inventory_supply_confirm', [oldA]); assert.equal(await button(3), false, 'and then the button goes');
  await assert.rejects(() => call(3, 'inventory_supply_create', [S, JSON.stringify(line), 'للعمل', tok()]), /غير مسموح/); await assert.rejects(() => call(3, 'inventory_supply_snapshot'), /لم تُفعّل/);
  for (const n of [2, 5, 6, 10, 11]) assert.equal(await button(n), true, PEOPLE[n] + ' keeps it'); assert.equal(await button(7), true, 'who works in a store too');
  const plain = await call(5, 'inventory_supply_create', [S, JSON.stringify(line), 'للعمل', tok()]); assert(plain);

  // ---------- who asks
  for (const n of [1, 3, 5, 6, 7, 8, 9, 10, 11]) for (const a of ['context', 'create']) await assert.rejects(() => M(n, a), /لرئيس التمريض فقط/, PEOPLE[n] + ' ' + a);
  await assert.rejects(() => M(2, 'delete'), /غير معروف/); await assert.rejects(() => M(2, null), /غير معروف/);
  await own("insert into public.admin_extra_roles values($1,'head_nursing')", [id(3)]); assert.equal((await M(3, 'context')).stores.length, 1, 'the extra role is enough'); assert.equal(await button(3), true); await own("delete from public.admin_extra_roles where admin_id=$1", [id(3)]);
  const c = await M(2, 'context'); assert.deepEqual(c.stores.map(s => s.id), [S], 'the granted store only'); assert.deepEqual(c.stores[0].items.map(i => [i.name, i.left, i.minimum, i.low]), [['جوانتي تجربة', 4, 10, true], ['قطن تجربة', 0, 5, true], ['شاش تجربة', 27, 2, false]], 'what ran out first; this store only');
  assert(!/cost|price|7\.0/i.test(JSON.stringify(c)), 'no price');

  // ---------- the request
  const P = x => ({ token: tok(), store: S, needed: 'today', note: 'الشغل زاد', lines: [{ item: gl, quantity: 20 }, { item: ct, quantity: 10 }], ...x });
  for (const [x, re] of [[{ token: null }, /المخزن/], [{ store: null }, /المخزن/], [{ store: 'x' }, /المخزن/], [{ store: S2 }, /غير متاح/], [{ store: CENTRAL }, /غير متاح/], [{ needed: null }, /موعد الاحتياج/], [{ needed: 'later' }, /موعد الاحتياج/], [{ note: 'x'.repeat(501) }, /500/], [{ lines: [] }, /صنفًا/], [{ lines: null }, /صنفًا/],
    [{ lines: Array.from({ length: 31 }, () => ({ item: gl, quantity: 1 })) }, /30/], [{ lines: [{ item: gl, quantity: 0 }] }, /الكمية/], [{ lines: [{ item: gl, quantity: -2 }] }, /الكمية/], [{ lines: [{ item: gl, quantity: 'NaN' }] }, /الكمية/], [{ lines: [{ item: gl, quantity: 1.2345 }] }, /الكمية/], [{ lines: [{ item: id(77), quantity: 1 }] }, /الصنف/], [{ lines: [{ item: gl, quantity: 1 }, { item: gl, quantity: 2 }] }, /مكرر/]])
    await assert.rejects(() => M(2, 'create', P(x)), re, JSON.stringify(x).slice(0, 80));
  assert.equal((await own('select count(*)::int n from public.inventory_requests where supply_missing'))[0].n, 0, 'a refused one leaves nothing');
  const moves = async () => (await own('select count(*)::int n from public.inventory_movements'))[0].n, n0 = await moves(), p1 = P(), e = (await M(2, 'create', p1)).id; assert.equal((await M(2, 'create', p1)).id, e, 'one token, one request');
  const row = (await own('select * from public.inventory_requests where id=$1', [e]))[0]; assert.deepEqual([row.request_type, row.status, row.supplier_name, row.staff_supply, row.supply_missing, row.supply_needed, row.note], ['issue', 'pending', '', true, true, 'today', 'الشغل زاد']);
  assert.deepEqual((await own('select quantity::float8 q,package_cost::float8 c,requested_unit_cost u from public.inventory_request_lines where request_id=$1 order by 1', [e])), [{ q: 10, c: 0, u: null }, { q: 20, c: 0, u: null }], 'no price is written');
  const of = async n => (await call(n, 'inventory_supply_snapshot')).requests.find(r => r.id === e), row2 = await of(2); assert.deepEqual([row2.missing, row2.needed, row2.can_approve, row2.can_manage], [true, 'today', false, false]); assert.deepEqual([(await of(7)).can_approve, (await of(8)).can_approve, (await of(9)).can_approve], [true, false, true]); assert.equal((await call(2, 'inventory_supply_snapshot')).can_missing, true); assert.equal((await call(5, 'inventory_supply_snapshot')).requests.some(r => r.id === e), false, 'not other people');
  assert.equal((await call(7, 'personal_home_supplies')).some(r => r.id === e), false, 'not «بانتظار الصرف» on the home screen'); assert.equal((await call(7, 'personal_home_supplies')).some(r => r.id === plain), true, 'the ordinary ones are');

  // ---------- the orange button
  const inbox = async n => (await call(n, 'clinic_review_inbox')), line1 = (await inbox(7)).requests.find(r => r.id === e);
  assert.deepEqual([line1.source, line1.kind, line1.needed, line1.amount, line1.rpc, line1.action, line1.approve_blocked, line1.mine], ['inv_supply', 'missing', 'today', null, 'inventory_missing', 'approve', null, false]); assert.match(line1.items, /جوانتي تجربة × 20 علبة/);
  assert.equal((await inbox(9)).requests.some(r => r.id === e), true); assert.equal((await inbox(8)).requests.some(r => r.id === e), false, 'the storekeeper does not approve it'); const ord = (await inbox(8)).requests.find(r => r.id === plain); assert.deepEqual([ord.kind, ord.rpc, ord.action, ord.needed, ord.amount], ['supply', 'inventory_supply_process', 'dispatch', null, 21], 'the ordinary row as it was');
  assert.equal((await inbox(7)).counts.requests, (await inbox(7)).requests.length);

  // ---------- the decision
  for (const n of [2, 3, 5, 6, 8, 10, 11]) for (const a of ['approve', 'reject']) await assert.rejects(() => M(n, a, { id: e, note: 'سبب' }), /لمدير المخزن فقط/, PEOPLE[n] + ' ' + a);
  for (const x of [{}, { id: 'x' }, { id: plain }]) await assert.rejects(() => M(7, 'approve', x), /لمدير المخزن فقط/, 'an ordinary request is not decided here');
  await own("insert into public.inventory_location_staff values($1,$2,'manager')", [S, id(2)]); await assert.rejects(() => M(2, 'approve', { id: e }), /بنفسك/); await own('delete from public.inventory_location_staff where admin_id=$1', [id(2)]);
  for (const a of ['dispatch', 'reject']) await assert.rejects(() => call(8, 'inventory_supply_process', [e, a, 'سبب']), /طلب نواقص/); await assert.rejects(() => call(1, 'inventory_review_request', [e, true, '']), /شاشة طلبات الموظفين/);
  await assert.rejects(() => M(7, 'reject', { id: e, note: ' ' }), /سبب الرفض/); assert.equal((await M(7, 'approve', { id: e })).status, 'approved'); assert.equal((await M(7, 'approve', { id: e })).status, 'approved'); await assert.rejects(() => M(9, 'reject', { id: e, note: 'سبب' }), /من قبل/);
  await assert.rejects(() => call(8, 'inventory_supply_process', [e, 'dispatch', '']), /طلب نواقص/); assert.equal((await inbox(7)).requests.some(r => r.id === e), false, 'gone from the list'); assert.equal(await moves(), n0, 'nothing moved');
  assert.deepEqual((await of(2)).events.map(x => x.kind), ['supply_requested', 'supply_approved']);
  const e2 = (await M(2, 'create', P({ note: '', needed: 'normal' }))).id; assert.equal((await M(9, 'reject', { id: e2, note: 'موجود في الرئيسي' })).status, 'rejected'); assert.equal((await call(2, 'personal_home_supplies')).find(r => r.id === e2).status, 'rejected', 'the one who asked is told');
  await call(8, 'inventory_supply_process', [plain, 'dispatch', '']); assert.equal(await moves(), n0 + 1, 'the ordinary dispatch still works');
  assert.deepEqual((await own("select has_function_privilege('anon','public.inventory_missing(text,jsonb)','execute') a, has_function_privilege('authenticated','public.inventory_missing(text,jsonb)','execute') b, has_function_privilege('authenticated','clinic_finance.supply_plain_nurse()','execute') c, has_table_privilege('authenticated','clinic_finance.missing_items_saved_defs','select') d"))[0], { a: false, b: true, c: false, d: false });

  // ---------- the way back, and the live dry-run file itself
  await assert.rejects(() => db.exec(down), /طلبات نواقص/); await db.exec('rollback'); await own('delete from public.inventory_request_lines where request_id=any($1)', [[e, e2]]); await own('delete from public.inventory_requests where id=any($1)', [[e, e2]]); await db.exec(down); assert.deepEqual(await snapAll(), before, 'the rollback restores every function and grant');
  await db.query("select set_config('request.jwt.claim.sub','',false)");
  const out = (await db.exec(live)).flatMap(r => r.rows || []).filter(r => r.result); if (process.env.SHOW) console.table(out); assert(out.length > 30); assert.deepEqual(out.filter(r => r.result !== 'PASS'), [], 'every row of the live dry-run passes here');
  assert.equal((await own("select count(*)::int n from public.inventory_items where name like '%rollback%'"))[0].n, 0, 'it leaves nothing');
  await db.close(); console.log('PASS missing items: who asks, who decides, the button, old requests, refused forms, one token, no movement, no price, no dispatch, inbox, home, anchors, live file, rollback');
})().catch(x => { console.error(process.env.SHORT ? [x.message, x.where, String(x.query || "").slice(0, 300), (x.stack || "").split("\n").filter(l => l.includes("missing-items"))].join("\n") : x); process.exit(1); });
