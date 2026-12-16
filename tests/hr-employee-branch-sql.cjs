// ci:fast
// 20261210520000 «فرع الموظف» — HR branch link H1 (PGlite). Owner 2026-12-10: the owners, the FM AND the HR manager may move a person
// between branches, audited; one primary branch per person («مرتبه كله عليه»).
//   - existing people all become Sono through the column default — no UPDATE (a BEFORE UPDATE guard that raises proves it), every other
//     column byte-identical (md5 before = after);
//   - a new person with no branch → Sono; a Zamzam-only HR manager's new person → Zamzam; a Sono HR manager into Zamzam → refused;
//     service (no signed-in person) unrestricted;
//   - a plain UPDATE of branch_id (hr_save_employee-style, or direct) is refused; other column updates untouched;
//   - hr_set_employee_branch: SA / FM / HR manager (has_hr_access) move with a reason and a log row; GM, accountant, an inactive HR
//     account → refused; a scoped HR manager only between branches they see; same branch / no reason / unknown or inactive branch → refused;
//   - hr_employee_branch: the branch, can_move, the branches to pick (scoped), the log; a stranger refused; own file readable;
//   - the transaction-local flag never leaks to another person; second run refused; rollback refuses after a move, exact otherwise.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210520000_hr_employee_branch.sql'), RB = R('supabase/rollbacks/20261210520000_hr_employee_branch.rollback.sql');
const LIVE = R('tests/hr-employee-branch-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> rollback >>>\n') + 20, LIVE.indexOf('\n-- <<< rollback <<<')).trim(), RB.slice(RB.indexOf('begin;\n') + 7, RB.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact rollback body');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003', OFF = U(99);
const SA = U(1), FM = U(2), GM = U(3), HR = U(4), ZHR = U(5), ACC = U(6), OLDHR = U(7), EMP = U(8);
const P1 = U(21), P2 = U(22), P3 = U(23);
(async () => {
  const db = new PGlite();
  const as = async who => db.exec(`select set_config('test.me', '${who || ''}', false)`);
  const one = async q => (await db.query(q)).rows[0];
  const err = async q => { try { await db.query(q); return 'OK'; } catch (e) { return 'ERR ' + e.message; } };
  const errx = async q => { try { await db.exec(q); return 'OK'; } catch (e) { await db.exec('rollback').catch(() => {}); return 'ERR ' + e.message; } };
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_people;
    create table public.admins(id uuid primary key, role text, name text, active boolean default true, has_hr_access boolean default false);
    insert into public.admins values ('${SA}','super_admin','مالك',true,false),('${FM}','financial_manager','مدير مالي',true,false),('${GM}','general_manager','مدير عام',true,false),
      ('${HR}','hr','مدير موارد سونو',true,true),('${ZHR}','hr','مدير موارد زمزم',true,true),('${ACC}','accountant','محاسب',true,false),('${OLDHR}','hr','موارد قديم',false,true),('${EMP}','staff','موظف',true,false);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','الفرع الرئيسي - حدائق الأهرام',true),('${ZM}','زمزم',true),('${GR}','إدارة المجموعة',true),('${OFF}','فرع مقفول',false);
    create table public.branch_settings(branch_id uuid primary key, sort int);
    insert into public.branch_settings values ('${SONO}',1),('${ZM}',2),('${GR}',3),('${OFF}',4);
    create view clinic_finance.branch_list as select b.id, b.name name_ar, b.active, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZHR}','${ZM}');
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then (select array_agg(id order by sort) from clinic_finance.branch_list where active)
        else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create table clinic_people.people(id uuid primary key default gen_random_uuid(), code text, admin_id uuid, full_name text not null, branch text not null default '',
      department text not null default '', status text default 'active', updated_at timestamptz default now());
    create function clinic_people.manage() returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and active and (has_hr_access or role in ('super_admin','general_manager'))) $$;
    insert into clinic_people.people(id, code, admin_id, full_name, branch) values ('${P1}','EMP-000001',null,'موظف أول','حدايق الاهرام'),('${P2}','EMP-000002','${EMP}','موظف تاني',''),('${P3}','EMP-000003',null,'موظف تالت','حدائق الأهرام');
    create table clinic_people.update_seen(n int); insert into clinic_people.update_seen values (0);
    create function clinic_people.no_update() returns trigger language plpgsql as $$ begin update clinic_people.update_seen set n = n + 1; return new; end $$;
    create trigger zz_nurse_contracts_auto_upd before update on clinic_people.people for each row execute function clinic_people.no_update();`);
  const md5 = async () => (await one(`select md5(string_agg(row(id, code, admin_id, full_name, branch, department, status, updated_at)::text, '|' order by id)) m from clinic_people.people`)).m;
  const before = await md5();
  await as(null);
  await db.exec('alter table public.admins rename column has_hr_access to hr_x');
  assert.match(await errx(MIG), /has_hr_access/);
  await db.exec('alter table public.admins rename column hr_x to has_hr_access');
  assert.match(await errx(RB), /الملف ده مش متطبق/);
  await db.exec(MIG);
  assert.match(await errx(MIG), /تم تطبيق هذا الملف من قبل/);
  assert.equal(await md5(), before, 'every other column byte-identical');
  assert.equal((await one('select n from clinic_people.update_seen')).n, 0, 'no UPDATE at ADD time');
  assert.equal((await one(`select count(*)::int n from clinic_people.people where branch_id = '${SONO}'`)).n, 3, 'everybody Sono');
  // inserts
  await as(HR); await db.exec(`insert into clinic_people.people(full_name) values ('جديد سونو')`);
  assert.equal((await one(`select branch_id from clinic_people.people where full_name = 'جديد سونو'`)).branch_id, SONO);
  assert.match(await err(`insert into clinic_people.people(full_name, branch_id) values ('سونو لزمزم', '${ZM}')`), /ليس لديك صلاحية على هذا الفرع/);
  await as(ZHR); await db.exec(`insert into clinic_people.people(full_name) values ('جديد زمزم')`);
  assert.equal((await one(`select branch_id from clinic_people.people where full_name = 'جديد زمزم'`)).branch_id, ZM, 'Zamzam-only HR → Zamzam');
  await as(SA); await db.exec(`insert into clinic_people.people(full_name, branch_id) values ('مالك لزمزم', '${ZM}')`);
  await as(null); await db.exec(`insert into clinic_people.people(full_name, branch_id) values ('خدمة', '${GR}')`);
  // plain updates
  await as(HR);
  assert.match(await err(`update clinic_people.people set branch_id = '${ZM}' where id = '${P1}'`), /زرار «نقل لفرع تاني»/);
  await as(SA);
  assert.match(await err(`update clinic_people.people set branch_id = '${ZM}' where id = '${P1}'`), /زرار «نقل لفرع تاني»/, 'even the owner goes through the RPC');
  assert.equal(await err(`update clinic_people.people set department = 'تمريض', branch_id = branch_id where id = '${P1}'`), 'OK', 'same branch in SET is fine');
  assert.equal(await err(`update clinic_people.people set department = '' where id = '${P1}'`), 'OK');
  // moves
  const mv = async (who, p, b, why = 'نقل للتشغيل') => { await as(who); return err(`select public.hr_set_employee_branch('${p}', '${b}', '${why}')`); };
  for (const who of [GM, ACC, OLDHR, EMP]) assert.match(await mv(who, P1, ZM), /للملاك والمدير المالي ومدير الموارد البشرية بس/, 'refused ' + who);
  assert.match(await mv(HR, P1, ZM), /ليس لديك صلاحية على هذا الفرع/, 'Sono HR manager cannot reach Zamzam');
  assert.match(await mv(SA, P1, SONO), /على الفرع ده فعلاً/);
  assert.match(await mv(SA, P1, ZM, 'x'), /اكتب سبب النقل/);
  assert.match(await mv(SA, P1, OFF), /اختار الفرع/); assert.match(await mv(SA, P1, U(98)), /اختار الفرع/);
  assert.match(await mv(SA, U(97), ZM), /الموظف غير موجود/);
  assert.equal(await mv(FM, P1, ZM), 'OK', 'FM moves');
  assert.equal(await mv(SA, P3, GR, 'إدارة المجموعة'), 'OK', 'owner moves');
  assert.equal((await one(`select branch_id from clinic_people.people where id = '${P1}'`)).branch_id, ZM);
  assert.equal(await mv(ZHR, P1, ZM), 'ERR الموظف على الفرع ده فعلاً');
  assert.match(await mv(ZHR, P3, ZM), /ليس لديك صلاحية على هذا الفرع/, 'Zamzam HR cannot take a group-office person');
  // the flag never leaks to another row in the same transaction
  await as(SA); await db.exec('begin');
  await db.query(`select public.hr_set_employee_branch('${P1}', '${SONO}', 'رجوع')`);
  assert.equal((await one(`select coalesce(current_setting('clinic_people.branch_move', true), '') f`)).f, '', 'flag cleared');
  assert.match(await err(`update clinic_people.people set branch_id = '${ZM}' where id = '${P2}'`), /زرار «نقل لفرع تاني»/);
  await db.exec('rollback');
  // HR manager moves with a reason (their own branch both ends): a Zamzam HR manager returns P1? (P1 Zamzam → Sono not visible) refused; Sono HR moves P2 Sono → Sono refused; the admin_branches for HR = Sono only
  await db.exec(`insert into public.admin_branches values ('${HR}','${SONO}'),('${HR}','${ZM}')`);
  assert.equal(await mv(HR, P2, ZM, 'شغال في زمزم'), 'OK', 'HR manager with both branches moves');
  assert.equal((await one(`select count(*)::int n from clinic_people.people_branch_log`)).n, 3);
  const log = await one(`select l.reason, l.changed_by, l.from_branch, l.to_branch from clinic_people.people_branch_log l where person_id = '${P2}'`);
  assert.deepEqual([log.reason, log.changed_by, log.from_branch, log.to_branch], ['شغال في زمزم', HR, SONO, ZM]);
  // read
  const rd = async (who, p) => { await as(who); try { return (await one(`select public.hr_employee_branch('${p}') v`)).v; } catch (e) { return 'ERR ' + e.message; } };
  let r = await rd(SA, P2); assert.equal(r.branch_name, 'زمزم'); assert.equal(r.can_move, true); assert.deepEqual(r.branches.map(b => b.name), ['الفرع الرئيسي - حدائق الأهرام', 'زمزم', 'إدارة المجموعة']);
  assert.equal(r.log.length, 1); assert.equal(r.log[0].by, 'مدير موارد سونو'); assert.equal(r.log[0].from, 'الفرع الرئيسي - حدائق الأهرام');
  r = await rd(ZHR, P2); assert.equal(r.can_move, true); assert.deepEqual(r.branches.map(b => b.name), ['زمزم']);
  r = await rd(ZHR, P3); assert.equal(r.can_move, false); assert.deepEqual(r.branches, []);
  r = await rd(GM, P2); assert.equal(r.can_move, false, 'GM reads, cannot move');
  r = await rd(EMP, P2); assert.equal(r.branch_name, 'زمزم', 'own file'); assert.equal(r.can_move, false);
  assert.match(await rd(EMP, P1), /الموظف غير موجود/); assert.match(await rd(ACC, P1), /الموظف غير موجود/); assert.match(await rd(null, P1), /سجل الدخول/);
  // rollback refuses after moves; exact after undoing them
  await as(null);
  assert.match(await errx(RB), /فيه موظفين اتنقلوا لفرع تاني/);
  await db.exec(`delete from clinic_people.people where full_name in ('جديد سونو','جديد زمزم','مالك لزمزم','خدمة'); delete from clinic_people.people_branch_log;
    alter table clinic_people.people disable trigger people_aa_branch_stamp; update clinic_people.people set branch_id = '${SONO}'; alter table clinic_people.people enable trigger people_aa_branch_stamp;`);
  await db.exec(RB);
  assert.equal((await one(`select count(*)::int n from information_schema.columns where table_schema = 'clinic_people' and table_name = 'people' and column_name = 'branch_id'`)).n, 0);
  assert.equal((await one(`select to_regprocedure('public.hr_set_employee_branch(uuid,uuid,text)') f`)).f, null);
  assert.equal((await one(`select to_regclass('clinic_people.people_branch_log') t`)).t, null);
  console.log('PASS hr employee branch H1: existing people Sono by default (no UPDATE, byte-identical); inserts follow the creator\'s branch; plain branch updates refused; SA / FM / HR manager move with reason + log, GM / accountant / inactive HR refused, scoped HR only within its branches; read RPC scoped; flag never leaks; second run refused; rollback refuses after a move, exact otherwise.');
})().catch(e => { console.error(e); process.exit(1); });
