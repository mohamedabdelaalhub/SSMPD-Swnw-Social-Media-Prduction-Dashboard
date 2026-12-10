// ci:fast
// 20261210600000 «فرع الموظف الجديد + الفروع في المستخدمين» (PGlite, on top of 20261210520000 H1). Owner 2026-12-10 (main chat 8):
// «وعند تسجيل موظف جديد نحط اوبشن الفروع … وكمان عايز تصنيف الفروع في المستخدمين بحيث يبقي كل فرع ليه زرار جواه الموظفين».
//   - refuses before H1, and a second run;
//   - hr_new_employee_branches: owner → every active branch, default = their current branch (FM without HR management → refused, like the form); a Zamzam-only HR manager → Zamzam;
//     a Sono-only HR manager → Sono; GM (manages HR, not a mover) → can_pick false; a plain employee / signed-out → refused;
//   - hr_save_employee_in_branch: no branch → exactly hr_save_employee (Sono, no log); owner into Zamzam → the person in Zamzam + ONE
//     people_branch_log row («فرع الموظف عند تسجيله»); into the default branch → no log; a Sono-only HR manager into Zamzam / GM / an
//     inactive or unknown branch / an existing file (payload id) → refused and NOTHING created; a Zamzam HR manager «new» login → person
//     Zamzam (no move needed) + admin_branches = Zamzam; the same request again → nothing twice; owner «new» into Sono → no
//     admin_branches; linking an EXISTING login into Zamzam → the person moves, the login is NOT re-scoped;
//   - every «إنشاء مستخدم» (plain hr_save_employee too, new or existing file) → the new login gets admin_branches + active branch = the
//     employee's branch when it is not the default; a Sono employee's login unchanged; an old login never re-scoped by a job row;
//   - admin_users_branches: super_admin only; per login: admin_branches else the default, explicit flag, sees_all, the HR-file branch;
//   - rollback drops the 3 functions, nothing else; the live dry-run carries the exact migration + rollback bodies.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const H1 = R('supabase/migrations/20261210520000_hr_employee_branch.sql');
const MIG = R('supabase/migrations/20261210600000_hr_branch_new_employee_users.sql'), RB = R('supabase/rollbacks/20261210600000_hr_branch_new_employee_users.rollback.sql');
const LIVE = R('tests/hr-branch-new-employee-users-live-rollback.sql');
const body = (s, a, b) => s.slice(s.indexOf(a) + a.length, s.indexOf(b)).trim();
assert.equal(body(LIVE, '-- >>> body >>>\n', '\n-- <<< body <<<'), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.equal(body(LIVE, '-- >>> rollback >>>\n', '\n-- <<< rollback <<<'), RB.slice(RB.indexOf('begin;\n') + 7, RB.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact rollback body');
assert.match(LIVE.trim(), /rollback;$/);
{ const m = MIG.replace(/--.*$/gm, ''); assert(!/create or replace|alter table|drop (table|trigger)|update public\.|update clinic_people\./i.test(m), 'only new functions + one trigger');
  assert.deepEqual(m.match(/create trigger \w+/gi), ['create trigger hr_account_jobs_branch'], 'the only trigger'); }
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003', OFF = U(99);
const SA = U(1), FM = U(2), GM = U(3), HR = U(4), ZHR = U(5), EMP = U(8), P2 = U(22);
(async () => {
  const db = new PGlite();
  const as = async who => db.exec(`select set_config('test.me', '${who || ''}', false)`);
  const one = async q => (await db.query(q)).rows[0];
  const n = async q => (await one(q)).n;
  const call = async (who, q) => { await as(who); try { return (await one(q)).v; } catch (e) { return 'ERR ' + e.message; } };
  const errx = async q => { try { await db.exec(q); return 'OK'; } catch (e) { await db.exec('rollback').catch(() => {}); return 'ERR ' + e.message; } };
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_people;
    create table public.admins(id uuid primary key, role text, name text, active boolean default true, has_hr_access boolean default false, created_at timestamptz not null default now(), user_id uuid);
    insert into public.admins(id, role, name, active, has_hr_access, created_at) values ('${SA}','super_admin','مالك',true,false,'2026-01-01'),('${FM}','financial_manager','مدير مالي',true,false,'2026-01-01'),
      ('${GM}','general_manager','مدير عام',true,false,'2026-01-01'),('${HR}','hr','مدير موارد سونو',true,true,'2026-01-01'),('${ZHR}','hr','مدير موارد زمزم',true,true,'2026-01-01'),
      ('${EMP}','reception','موظف',true,false,'2026-01-01');
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r)
      or exists (select 1 from public.admin_extra_roles where admin_id = public.my_admin_id() and role = r) $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','الفرع الرئيسي - حدائق الأهرام',true),('${ZM}','زمزم',true),('${GR}','إدارة المجموعة',true),('${OFF}','فرع مقفول',false);
    create table public.branch_settings(branch_id uuid primary key, sort int);
    insert into public.branch_settings values ('${SONO}',1),('${ZM}',2),('${GR}',3),('${OFF}',4);
    create view clinic_finance.branch_list as select b.id, b.name name_ar, b.active, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid, primary key (admin_id, branch_id)); insert into public.admin_branches values ('${ZHR}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid, updated_at timestamptz not null default now());
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then (select array_agg(id order by sort) from clinic_finance.branch_list where active)
        else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create function public.active_branch_id() returns uuid language sql stable as $$
      select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.write_branch_id() returns uuid language sql stable as $$
      select coalesce(public.active_branch_id(), case when public.default_branch_id() = any(public.my_branch_ids()) then public.default_branch_id() end,
                      (public.my_branch_ids())[1], public.default_branch_id()) $$;
    create table clinic_people.people(id uuid primary key default gen_random_uuid(), code text, admin_id uuid, full_name text not null, branch text not null default '',
      department text not null default '', status text default 'active', updated_at timestamptz default now());
    create function clinic_people.manage() returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and active and (has_hr_access or role in ('super_admin','general_manager'))) $$;
    insert into clinic_people.people(id, code, admin_id, full_name) values ('${P2}','EMP-000002','${EMP}','موظف تاني');
    create table public.hr_account_jobs(id uuid primary key, person_id uuid, admin_id uuid);
    -- the real hr_save_employee's shape: guard, «new» login (idempotent by request id) / «existing» link / «none»; INSERT (full_name) then UPDATE
    create function public.hr_save_employee(p_payload jsonb, p_mode text default 'existing', p_role text default null, p_request_id uuid default gen_random_uuid()) returns jsonb
    language plpgsql security definer as $$
    declare aid uuid; pid uuid := nullif(p_payload->>'id','')::uuid; j public.hr_account_jobs%rowtype;
    begin
      if public.my_admin_id() is null or not clinic_people.manage() then raise exception 'تحتاج إدارة الموارد البشرية'; end if;
      if p_mode = 'new' then
        select * into j from public.hr_account_jobs where id = p_request_id;
        if found then return jsonb_build_object('person_id', j.person_id, 'job_id', j.id, 'status', 'pending'); end if;
        insert into public.admins(id, role, name) values (gen_random_uuid(), p_role, p_payload->>'full_name') returning id into aid;
      elsif p_mode = 'existing' then aid := nullif(p_payload->>'admin_id','')::uuid; end if;
      if pid is null then insert into clinic_people.people(full_name) values (p_payload->>'full_name') returning id into pid; end if;
      update clinic_people.people set admin_id = aid, department = coalesce(p_payload->>'department', '') where id = pid;
      if p_mode = 'new' then insert into public.hr_account_jobs values (p_request_id, pid, aid); end if;
      return jsonb_build_object('person_id', pid, 'job_id', case when p_mode = 'new' then p_request_id end, 'status', case when p_mode = 'new' then 'pending' else 'linked' end);
    end $$;`);
  await as(null);
  assert.match(await errx(MIG), /طبّق 20261210520000/, 'refused before H1');
  await db.exec(H1);
  assert.match(await errx(RB), /الملف ده مش متطبق/);
  await db.exec(MIG);
  assert.match(await errx(MIG), /تم تطبيق هذا الملف من قبل/);
  // 1) the picker list
  const nb = who => call(who, 'select public.hr_new_employee_branches() v');
  let r = await nb(SA); assert.equal(r.can_pick, true); assert.deepEqual(r.branches.map(b => b.name), ['الفرع الرئيسي - حدائق الأهرام', 'زمزم', 'إدارة المجموعة']); assert.equal(r.default_branch_id, SONO);
  await db.exec(`insert into public.admin_active_branch values ('${SA}','${ZM}')`);
  r = await nb(SA); assert.equal(r.can_pick, true); assert.equal(r.branches.length, 3); assert.equal(r.default_branch_id, ZM, "default = the caller's current branch");
  await db.exec(`delete from public.admin_active_branch`);
  assert.match(await nb(FM), /تحتاج إدارة الموارد البشرية/, 'the form itself needs HR management (hr_save_employee)');
  r = await nb(ZHR); assert.deepEqual(r.branches.map(b => b.name), ['زمزم']); assert.equal(r.default_branch_id, ZM);
  r = await nb(HR); assert.deepEqual(r.branches.map(b => b.name), ['الفرع الرئيسي - حدائق الأهرام']); assert.equal(r.default_branch_id, SONO);
  r = await nb(GM); assert.equal(r.can_pick, false); assert.deepEqual(r.branches, []);
  assert.match(await nb(EMP), /تحتاج إدارة الموارد البشرية/); assert.match(await nb(null), /سجل الدخول/);
  // 2) create in a branch
  const people = () => n('select count(*)::int n from clinic_people.people'), logs = () => n('select count(*)::int n from clinic_people.people_branch_log');
  const save = (who, name, mode, branch, extra = {}, req = null) => call(who, `select public.hr_save_employee_in_branch('${JSON.stringify(Object.assign({ full_name: name }, extra))}'::jsonb, '${mode}', ${mode === 'new' ? "'reception'" : 'null'}, ${req ? `'${req}'` : 'gen_random_uuid()'}, ${branch ? `'${branch}'` : 'null'}) v`);
  const br = async name => (await one(`select branch_id from clinic_people.people where full_name = '${name}'`)).branch_id;
  r = await save(GM, 'بدون فرع', 'none', null); assert.equal(r.status, 'linked'); assert.equal(await br('بدون فرع'), SONO); assert.equal(await logs(), 0, 'no branch → hr_save_employee only');
  r = await save(SA, 'مالك لزمزم', 'none', ZM); assert.equal(r.branch_name, 'زمزم'); assert.equal(await br('مالك لزمزم'), ZM);
  const lg = await one(`select reason, changed_by, from_branch, to_branch from clinic_people.people_branch_log`);
  assert.deepEqual([lg.reason, lg.changed_by, lg.from_branch, lg.to_branch], ['فرع الموظف عند تسجيله', SA, SONO, ZM], 'audited move');
  r = await save(SA, 'مالك لسونو', 'none', SONO); assert.equal(await br('مالك لسونو'), SONO); assert.equal(await logs(), 1, 'default branch → no log');
  const before = await people();
  assert.match(await save(HR, 'سونو لزمزم', 'none', ZM), /ليس لديك صلاحية على هذا الفرع/);
  assert.match(await save(GM, 'مدير عام لزمزم', 'none', ZM), /للملاك والمدير المالي ومدير الموارد البشرية بس/);
  assert.match(await save(SA, 'مقفول', 'none', OFF), /اختار الفرع/); assert.match(await save(SA, 'مجهول', 'none', U(98)), /اختار الفرع/);
  assert.match(await save(SA, 'موظف تاني', 'existing', ZM, { id: P2, admin_id: EMP }), /نقل لفرع تاني/);
  assert.match(await save(EMP, 'موظف', 'none', SONO), /للملاك والمدير المالي ومدير الموارد البشرية بس/);
  assert.equal(await people(), before, 'refused → nothing created');
  const REQ = U(500);
  r = await save(ZHR, 'جديد زمزم بحساب', 'new', ZM, {}, REQ); assert.equal(r.status, 'pending'); assert.equal(await br('جديد زمزم بحساب'), ZM);
  assert.equal(await logs(), 1, 'stamped in Zamzam already → no move');
  const newAdmin = (await one(`select admin_id from clinic_people.people where full_name = 'جديد زمزم بحساب'`)).admin_id;
  assert.deepEqual((await db.query(`select branch_id from public.admin_branches where admin_id = '${newAdmin}'`)).rows.map(x => x.branch_id), [ZM], 'the new login works in Zamzam');
  assert.equal((await one(`select branch_id from public.admin_active_branch where admin_id = '${newAdmin}'`)).branch_id, ZM, 'and starts on Zamzam');
  const counts = async () => [await people(), await logs(), await n('select count(*)::int n from public.admins'), await n('select count(*)::int n from public.admin_branches')];
  const c1 = await counts(); r = await save(ZHR, 'جديد زمزم بحساب', 'new', ZM, {}, REQ); assert.deepEqual(await counts(), c1, 'same request → nothing twice');
  r = await save(SA, 'مالك جديد زمزم بحساب', 'new', ZM); assert.equal(await br('مالك جديد زمزم بحساب'), ZM); assert.equal(await logs(), 2);
  const a2 = (await one(`select admin_id from clinic_people.people where full_name = 'مالك جديد زمزم بحساب'`)).admin_id;
  assert.equal(await n(`select count(*)::int n from public.admin_branches where admin_id = '${a2}' and branch_id = '${ZM}'`), 1);
  r = await save(SA, 'مالك جديد سونو بحساب', 'new', SONO);
  const a3 = (await one(`select admin_id from clinic_people.people where full_name = 'مالك جديد سونو بحساب'`)).admin_id;
  assert.equal(await n(`select count(*)::int n from public.admin_branches where admin_id = '${a3}'`), 0, 'Sono login stays on the default rule');
  await db.exec(`insert into public.admins(id, role, name, created_at) values ('${U(9)}','reception','حساب قديم','2026-01-01')`);
  r = await save(SA, 'ربط حساب قديم', 'existing', ZM, { admin_id: U(9) }); assert.equal(await br('ربط حساب قديم'), ZM);
  assert.equal(await n(`select count(*)::int n from public.admin_branches where admin_id = '${U(9)}'`), 0, 'an existing login is never re-scoped here');
  // 2b) the plain «إنشاء مستخدم» of the HR file (hr_save_employee itself, no picker) follows the person's branch — every path
  const loginOf = async name => (await one(`select admin_id from clinic_people.people where full_name = '${name}'`)).admin_id;
  const scope = async a => (await db.query(`select branch_id from public.admin_branches where admin_id = '${a}'`)).rows.map(x => x.branch_id);
  await as(ZHR); await db.query(`select public.hr_save_employee('{"full_name":"زمزم من غير اختيار"}'::jsonb, 'new', 'reception', gen_random_uuid())`);
  assert.equal(await br('زمزم من غير اختيار'), ZM); assert.deepEqual(await scope(await loginOf('زمزم من غير اختيار')), [ZM], 'old path, Zamzam HR → Zamzam login');
  await as(HR); await db.query(`select public.hr_save_employee('{"full_name":"سونو من غير اختيار"}'::jsonb, 'new', 'reception', gen_random_uuid())`);
  assert.deepEqual(await scope(await loginOf('سونو من غير اختيار')), [], 'Sono employee → login unchanged (default rule)');
  assert.equal(await n(`select count(*)::int n from public.admin_active_branch where admin_id = '${await loginOf('سونو من غير اختيار')}'`), 0);
  // an EXISTING Zamzam file gets its login later (edit, «إنشاء مستخدم») → Zamzam
  await as(SA); await db.query(`select public.hr_save_employee_in_branch('{"full_name":"ملف زمزم قديم"}'::jsonb, 'none', null, gen_random_uuid(), '${ZM}')`);
  const oldId = (await one(`select id from clinic_people.people where full_name = 'ملف زمزم قديم'`)).id;
  await as(ZHR); await db.query(`select public.hr_save_employee('{"id":"${oldId}","full_name":"ملف زمزم قديم"}'::jsonb, 'new', 'reception', gen_random_uuid())`);
  assert.deepEqual(await scope(await loginOf('ملف زمزم قديم')), [ZM], 'existing Zamzam file + new login → Zamzam');
  // an existing login is never re-scoped by a job row (not created in this transaction)
  await db.exec(`insert into public.admins(id, role, name, created_at) values ('${U(10)}','reception','قديم','2026-01-01'); insert into public.hr_account_jobs values ('${U(600)}', (select id from clinic_people.people where full_name = 'مالك لزمزم'), '${U(10)}')`);
  assert.deepEqual(await scope(U(10)), [], 'old login untouched');
  // 3) the users screen
  await db.exec(`insert into public.admin_extra_roles values ('${GM}','financial_manager')`);
  r = await call(SA, 'select public.admin_users_branches() v');
  assert.equal(r.default_branch_id, SONO); assert.deepEqual(r.branches.map(b => b.name), ['الفرع الرئيسي - حدائق الأهرام', 'زمزم', 'إدارة المجموعة']);
  const row = id => r.rows.find(x => x.admin_id === id);
  assert.deepEqual([row(ZHR).branch_ids, row(ZHR).explicit, row(ZHR).sees_all], [[ZM], true, false]);
  assert.deepEqual([row(EMP).branch_ids, row(EMP).explicit, row(EMP).person_branch_id], [[SONO], false, SONO]);
  assert.deepEqual([row(SA).sees_all, row(FM).sees_all, row(GM).sees_all, row(HR).sees_all], [true, true, true, false], 'sees_all incl. extra role');
  assert.equal(row(U(9)).person_branch_id, ZM, 'HR-file branch shown'); assert.deepEqual(row(U(9)).branch_ids, [SONO]);
  for (const who of [FM, GM, HR, EMP]) assert.match(await call(who, 'select public.admin_users_branches() v'), /ليس لديك صلاحية/, 'refused ' + who);
  assert.match(await call(null, 'select public.admin_users_branches() v'), /سجل الدخول/);
  // rollback
  await as(null); await db.exec(RB);
  for (const f of ['public.hr_new_employee_branches()', 'public.hr_save_employee_in_branch(jsonb,text,text,uuid,uuid)', 'public.admin_users_branches()', 'clinic_people.login_follow_branch(uuid,uuid)', 'clinic_people.hr_account_jobs_branch()'])
    assert.equal((await one(`select to_regprocedure('${f}') f`)).f, null, 'dropped ' + f);
  assert.notEqual((await one(`select to_regprocedure('public.hr_set_employee_branch(uuid,uuid,text)') f`)).f, null, 'H1 untouched');
  assert.match(await errx(RB), /الملف ده مش متطبق/);
  console.log('PASS hr branch new employee + users: picker list per role (owner all, scoped HR theirs, GM none); create in branch = hr_save_employee + audited H1 move (none when stamped / default); refused → nothing created; a new login in a non-default branch gets admin_branches, retries idempotent, existing logins untouched; admin_users_branches super_admin only (branches / explicit / sees_all / HR-file branch); every new login follows the employee branch (Sono unchanged, old logins untouched); rollback drops only what it added.');
})().catch(e => { console.error(e); process.exit(1); });
