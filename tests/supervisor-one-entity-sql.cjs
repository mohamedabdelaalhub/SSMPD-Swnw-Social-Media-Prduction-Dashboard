// ci:fast
// 20270103530000: one «مشرف النظام» for each entity, and he never sees the other one. The stand of tests/system-supervisor-sql.cjs (the REAL 20261218610000 on the
// reception / finance / requests stubs) with two branches, each with its own live workspace. The live dry-run file runs here as it is.
const fs = require('fs'), path = require('path'), ROOT = path.resolve(__dirname, '..');
const own = fs.readFileSync(path.join(__dirname, 'system-supervisor-sql.cjs'), 'utf8');
const cut = (a, b) => { const i = own.indexOf(a), j = own.indexOf(b, i); if (i < 0 || j < 0) throw new Error('marker moved: ' + a); return own.slice(i, j); };
const head = own.slice(0, own.indexOf('const ROOT')) + `const ROOT = ${JSON.stringify(ROOT)}, rd = p => fs.readFileSync(path.join(ROOT, p), 'utf8'); const MIG = rd('supabase/migrations/20261218610000_system_supervisor.sql');\n`;
const stand = cut("const U = n =>", "  // live dry-run on this stub first").replace(/  await assert\.rejects\(\(\) => add\('SUP'[^\n]*\n/, '') + cut("  const [STEP_A, STEP_B]", "  // between the steps") + '  await db.exec(STEP_B);\n';
const mine = String.raw`
  const NAME = '20270103530000_supervisor_one_entity', ME = rd('supabase/migrations/' + NAME + '.sql'), RBK = rd('supabase/rollbacks/' + NAME + '.rollback.sql'), LV = rd('tests/supervisor-one-entity-live-rollback.sql');
  const part = (t, k) => t.slice(t.indexOf('-- >>> ' + k + ' >>>'), t.indexOf('-- <<< ' + k + ' <<<'));
  assert.equal(part(LV, 'body'), part(ME, 'body')); assert.equal(part(LV, 'rollback'), part(RBK, 'rollback')); assert.match(LV.trim(), /\nrollback;$/); assert.ok(!/^commit;/m.test(LV));
  const A = U(801), B = U(802), OFF = U(803), WS_B = U(904);
  await db.exec("create table public.inventory_branches(id uuid primary key default gen_random_uuid(), name text, active boolean default true); create table public.branch_settings(branch_id uuid primary key, kind text, is_default boolean default false, sort int);" +
    "create table public.admin_branches(admin_id uuid, branch_id uuid, primary key(admin_id, branch_id)); create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);" +
    "insert into public.inventory_branches(id, name) values ('" + A + "','سونو'),('" + B + "','زمزم'),('" + OFF + "','إدارة'); insert into public.branch_settings values ('" + A + "','branch',true,1),('" + B + "','branch',false,2),('" + OFF + "','group_office',false,3);" +
    "create function public.default_branch_id() returns uuid language sql stable security definer as $$ select branch_id from public.branch_settings where is_default $$;" +
    "create function public.my_branch_ids() returns uuid[] language sql stable security definer as $$ select case when public.has_role('super_admin') then (select array_agg(branch_id) from public.branch_settings) else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;" +
    "create function public.can_see_branch(p uuid) returns boolean language sql stable security definer as $$ select p = any(public.my_branch_ids()) $$;" +
    "alter table clinic_reception.workspaces add column created_at timestamptz default now(); alter table public.admins alter column id set default gen_random_uuid(); create table auth.users(id uuid, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);" +
    "create table clinic_finance.registers(id uuid primary key, branch_id uuid); create table clinic_finance.entries(id uuid primary key, branch_id uuid);" +
    "insert into clinic_reception.workspaces values ('" + WS_B + "', 'live', false, null, '" + B + "'); insert into clinic_reception.patients(workspace_id, file_no, name, phone) values ('" + WS_B + "', 'Z-1', 'مريض الكيان الآخر', '01099990000');" +
    "create function public.raw_money() returns jsonb language plpgsql security definer as $$ begin perform clinic_finance.require_access('view'); return (select jsonb_agg(amount) from clinic_finance.invoices); end $$; grant execute on function public.raw_money() to authenticated;" +
    "create function public.clinic_finance_reports() returns jsonb language plpgsql stable security definer as $$ begin perform clinic_finance.require_access('view'); return '{\"all\": 1}'; end $$; create function public.clinic_finance_overview() returns jsonb language plpgsql stable security definer as $$ begin perform clinic_finance.require_access('view'); return jsonb_build_object('mine', 1, 'financial_reports', public.clinic_finance_reports()); end $$; grant execute on function public.clinic_finance_overview() to authenticated; grant execute on function public.clinic_finance_reports() to authenticated; select ro_inner.wrap('clinic_finance_reports', 'finance'); select ro_inner.wrap('clinic_finance_overview', 'finance'); select public.ro_wall_attach();");
  const as = async k => { await db.exec('reset role'); await db.query("select set_config('request.jwt.claim.sub', $1, false)", [k ? acc[k][1] : '']); if (k) await db.exec('set role authenticated'); };
  const one = async (s, p) => Object.values((await db.query(s, p)).rows[0])[0], no = async f => { try { await f(); } catch (e) { return e.message; } return ''; };
  const text = async () => { await as(null); return JSON.stringify((await db.query("select p.oid::regprocedure::text f, md5(pg_get_functiondef(p.oid)) m, p.proacl::text a from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public','clinic_reception','clinic_finance','ro_inner','modreq') order by 1")).rows); };
  const everyone = async () => { const o = []; for (const k of ['REC', 'GM', 'SU', 'NUR']) { await as(k); for (const s of ["select public.clinic_reception_workspaces()", "select public.clinic_reception_snapshot('" + WS_LIVE + "')", "select public.clinic_finance_snapshot()", "select public.clinic_finance_reports()", "select public.raw_money()", "select public.money_scope()"]) o.push(k + JSON.stringify(await one(s).catch(e => e.message))); } await as(null); return o; };
  const was = await text(), before = await everyone();
  // the live dry-run, as sent
  { const res = await db.exec(LV), rows = res.filter(x => x.fields && x.fields.some(f => f.name === 'result')).pop().rows; if (process.env.SHOW) console.log(rows.map(r => r.result + ' ' + r.step + ' — ' + r.detail).join('\n')); assert.deepEqual(rows.filter(r => r.result !== 'PASS'), []); assert.equal(rows.length, 14); assert.equal(await text(), was, 'nothing stays'); }
  await db.exec(ME); assert.match(await no(() => db.exec(ME)), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  assert.deepEqual(await everyone(), before, 'everybody else: the same answers');
  // giving the role: super admin, one entity, no extra role. Not by hand without an entity
  await as(null); await db.exec("insert into public.admins(id,user_id,role,name) values ('" + acc.SUP[0] + "','" + acc.SUP[1] + "','nursing','SUP')");
  const set = b => db.query('select public.system_supervisor_set($1, $2) v', [acc.SUP[0], b]).then(r => r.rows[0].v), role = async () => { await as(null); return one("select role from public.admins where id='" + acc.SUP[0] + "'"); };
  for (const k of ['GM', 'REC', 'SUP']) { await as(k); assert.match(await no(() => set(A)), /للسوبر أدمن فقط/); }
  await as('SU'); assert.deepEqual((await set(null)).branches.map(x => x.name), ['سونو', 'زمزم'], 'the two entities, not the office'); assert.equal(await role(), 'nursing', 'asking changes nothing'); await as('SU');
  assert.match(await no(() => db.exec("update public.admins set role='system_supervisor' where id='" + acc.SUP[0] + "'")), /حدد كيان/); assert.match(await no(() => set(OFF)), /اختر كيانًا/); assert.match(await no(() => db.query('select public.system_supervisor_set($1, $2)', [acc.SU[0], A])), /حسابك أنت/);
  await as(null); await db.exec("insert into public.admin_extra_roles values ('" + acc.SUP[0] + "','reception')"); await as('SU'); assert.match(await no(() => set(A)), /الأدوار الإضافية/); await as(null); await db.exec('delete from public.admin_extra_roles');
  await as(null); await db.exec("alter table public.admins add column has_hr_access boolean not null default false"); await db.exec("update public.admins set has_hr_access=true where id='" + acc.SUP[0] + "'"); await as('SU'); assert.match(await no(() => set(A)), /الصلاحيات الخاصة/); await db.exec("update public.admins set has_hr_access=false where id='" + acc.SUP[0] + "'");
  const names = async () => { await as('SUP'); const o = []; for (const w of [WS_LIVE, WS_B]) o.push(await one("select public.clinic_reception_snapshot('" + w + "')").then(r => r.patients.map(x => x.file_no).join(), e => e.message)); o.push((await one('select public.clinic_reception_workspaces()')).join()); return o; };
  const SHUT = 'هذا الفرع غير متاح لحسابك';
  await as('SU'); assert.equal((await set(A)).branch_id, A); assert.equal(await role(), 'system_supervisor'); assert.deepEqual(await names(), ['10234', SHUT, WS_LIVE]);
  await as('SU'); await set(B); assert.deepEqual(await names(), [SHUT, 'Z-1', WS_B], 'moved: the other entity only');
  for (const a of ['view', 'book', 'execute', 'collect', 'manage', 'warehouse', 'reports', 'review', 'finance_review']) { await as(null); await db.query("select set_config('request.jwt.claim.sub', $1, false)", [acc.SUP[1]]); assert.match(await no(() => db.query('select clinic_reception.access($1, $2)', [WS_LIVE, a])), /غير متاح لحسابك/, a); }
  await as('SU'); assert.match(await no(() => db.exec("update public.admins set has_hr_access=true where id='" + acc.SUP[0] + "'")), /الصلاحيات الخاصة/, 'nor added later');
  // a second branch, or none
  await as(null); assert.match(await no(() => db.exec("insert into public.admin_branches values ('" + acc.SUP[0] + "','" + A + "')")), /كيان واحد فقط/); assert.match(await no(() => db.exec("delete from public.admin_branches where admin_id='" + acc.SUP[0] + "'")), /كيان واحد فقط/);
  await db.exec("begin; delete from public.admin_branches where admin_id='" + acc.SUP[0] + "'; insert into public.admin_branches values ('" + acc.SUP[0] + "','" + B + "'); commit;");
  // money: closed, then only the reviewed reads
  await as('SUP'); assert.equal(await one('select public.money_scope()'), 'none'); assert.match(await no(() => db.query('select public.clinic_finance_snapshot()')), /ليس لديك صلاحية/);
  await as('SU'); await db.exec("update public.admins set sup_money=true where id='" + acc.SUP[0] + "'"); await as('SUP'); assert.ok((await one('select public.clinic_finance_snapshot()')).invoices);
  assert.match(await no(() => db.query('select public.clinic_finance_reports()')), /غير متاح لحساب/); assert.deepEqual(await one('select public.clinic_finance_overview()'), { mine: 1, financial_reports: null }, 'the company statements inside an opened read come empty'); assert.match(await no(() => db.query('select public.raw_money()')), /ليس لديك صلاحية/, 'a finance function that was not reviewed');
  assert.match(await no(() => db.exec('begin; select public.clinic_finance_snapshot(); select public.raw_money();')), /ليس لديك صلاحية/, 'the door closes behind the reviewed read'); await db.exec('rollback');
  await as('SU'); await set(A); await as(null); assert.equal(await one("select sup_money from public.admins where id='" + acc.SUP[0] + "'"), true, 'moving keeps the switches');
  // the row lost by any way: nothing opens, and nothing may be written
  await db.exec("set session_replication_role=replica; delete from public.admin_branches; set session_replication_role=origin"); await as('SUP'); assert.equal(await one('select public.is_supervisor()'), false); assert.match(await no(() => db.query("select public.clinic_reception_snapshot('" + WS_LIVE + "')")), /صلاحية|غير متاح/); assert.match(await no(() => db.query('select public.clinic_finance_snapshot()')), /ليس لديك صلاحية/);
  assert.match(await no(() => db.exec('update public.pricing_services set base_price = 1')), /للاطّلاع فقط/);
  assert.deepEqual(await everyone(), before);
  // the rollback
  assert.match(await no(() => db.exec(RBK)), /يوجد حساب بدور/); await db.exec('rollback'); await as(null); await db.exec("delete from public.admins where id='" + acc.SUP[0] + "'"); await db.exec(RBK); assert.equal(await text(), was, 'exact rollback'); await db.exec(ME); await db.close();
  console.log('PASS supervisor one entity: role with one branch only, the other workspace closed in every action and in the list, money only through the reviewed reads, everybody else unchanged, exact rollback');
})().catch(e => { console.error(e); process.exit(1); });`;
const file = path.join(ROOT, 'tests', '.supervisor-one-entity-' + process.pid + '.cjs');
fs.writeFileSync(file, head + stand + mine);
process.on('exit', () => { try { fs.unlinkSync(file); } catch (_) { /* gone */ } });
require(file);
