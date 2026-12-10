// ci:fast
// 20261210950000 «تراخيص الأطباء» (PGlite). Owner 2026-12-10 (mockup #1352 approved): one type «ترخيص مزاولة المهنة», required for
// doctors; HR alone enters it (never their own); expiry date OPTIONAL — a date or «مش مكتوب عليه تاريخ انتهاء», one of the two;
// alerts 30 d + 7 d, red when expired, nothing blocked; branch manager (scoped general_manager) sees only his branch's doctors.
//   - board: who may open it, which doctors (doctor / both, not ended, scoped), counts, can_edit;
//   - save / edit / renew: every refusal (role, own licence, not a doctor, ended, date rules, unknown photo, stale licence id), the log;
//   - person / mine: scope and the doctor's own read-only view;
//   - bell: one notice per licence at the latest stage, scoped, own wording, read marks; hr_licence_notice scope;
//   - photo bucket rules; grants; second run refused; rollback refused with licences, exact otherwise (bell back to the layer below).
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210950000_hr_doctor_licences.sql'), RB = R('supabase/rollbacks/20261210950000_hr_doctor_licences.rollback.sql');
const LIVE = R('tests/hr-doctor-licences-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> rollback >>>\n') + 20, LIVE.indexOf('\n-- <<< rollback <<<')).trim(), RB.slice(RB.indexOf('begin;\n') + 7, RB.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact rollback body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), FM = U(2), GMS = U(3), GMZ = U(4), HR = U(5), ACC = U(6), DOC = U(7), HRDOC = U(8), OLDHR = U(9);
const D1 = U(21), D2 = U(22), D3 = U(23), E1 = U(24), D4 = U(25), D5 = U(26);
const IMG = (p, n) => p + '/' + U(900 + n) + '.jpg';
(async () => {
  const db = new PGlite();
  const as = async who => db.exec(`select set_config('test.me', '${who || ''}', false)`);
  const one = async q => (await db.query(q)).rows[0];
  const err = async q => { try { await db.query(q); return 'OK'; } catch (e) { return 'ERR ' + e.message; } };
  const errx = async q => { try { await db.exec(q); return 'OK'; } catch (e) { await db.exec('rollback').catch(() => {}); return 'ERR ' + e.message; } };
  const L = async (action, payload) => (await one(`select public.hr_licences('${action}', ${payload ? payload : `'{}'::jsonb`}) r`)).r;
  const T = n => `(clinic_people.licence_today() + ${n})::text`;
  const pay = (o) => 'jsonb_build_object(' + Object.entries(o).map(([k, v]) => `'${k}', ${v}`).join(', ') + ')';
  await db.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_people; create schema storage;
    create table public.admins(id uuid primary key, role text, name text, active boolean default true, has_hr_access boolean default false);
    insert into public.admins values ('${SA}','super_admin','مالك',true,false),('${FM}','financial_manager','مدير مالي',true,false),
      ('${GMS}','general_manager','مدير فرع سونو',true,false),('${GMZ}','general_manager','مدير فرع زمزم',true,false),('${HR}','hr','موارد',true,true),
      ('${ACC}','accountant','محاسب',true,false),('${DOC}','sono_doctor','طبيب تجربة',true,false),('${HRDOC}','hr','موارد وطبيب',true,true),('${OLDHR}','hr','موارد قديم',false,true);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','الفرع الرئيسي',true),('${ZM}','زمزم',true);
    create table public.branch_settings(branch_id uuid primary key, sort int); insert into public.branch_settings values ('${SONO}',1),('${ZM}',2);
    create view clinic_finance.branch_list as select b.id, b.name name_ar, b.active, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${GMZ}','${ZM}');
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then (select array_agg(id order by sort) from clinic_finance.branch_list where active)
        else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create table clinic_people.people(id uuid primary key, code text, admin_id uuid, full_name text not null, kind text not null default 'employee',
      department text not null default '', status text default 'active', branch_id uuid not null default '${SONO}', created_at timestamptz default now());
    insert into clinic_people.people(id, code, admin_id, full_name, kind, department, status, branch_id) values
      ('${D1}','EMP-1','${DOC}','طبيب تجربة 1','doctor','الباطنة','active','${SONO}'),('${D2}','EMP-2',null,'طبيب تجربة 2','doctor','العظام','active','${ZM}'),
      ('${D3}','EMP-3','${HRDOC}','طبيبة تجربة 3','both','الجلدية','active','${SONO}'),('${E1}','EMP-4',null,'موظف تجربة 4','employee','الاستقبال','active','${SONO}'),
      ('${D4}','EMP-5',null,'طبيب تجربة 5','doctor','الأسنان','ended','${SONO}'),('${D5}','EMP-6',null,'طبيب تجربة 6','doctor','الأطفال','active','${ZM}');
    create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text);
    create function storage.protect_delete() returns trigger language plpgsql as $$ begin raise exception 'Direct deletion from storage tables is not allowed. Use the Storage API instead.'; end $$;
    create trigger protect_buckets_delete before delete on storage.buckets for each statement execute function storage.protect_delete();
    create table public.personal_notice_reads(admin_id uuid, notice_key text, primary key (admin_id, notice_key));
    create function public.personal_home_inbox() returns jsonb language sql stable as $$
      select jsonb_build_object('notices', jsonb_build_array(jsonb_build_object('key','base:1','type','tab','id','x','at', '2025-01-01T00:00:00Z'::timestamptz,'read',false,'message','قديم')), 'unread', 1, 'limited', false) $$;`);
  const baseInbox = (await one('select public.personal_home_inbox() r')).r;
  await as(null);
  await db.exec('alter table clinic_people.people rename column branch_id to bx');
  assert.match(await errx(MIG), /20261210520000/, 'needs H1');
  await db.exec('alter table clinic_people.people rename column bx to branch_id');
  assert.equal(await errx(MIG), 'OK');
  assert.match(await errx(MIG), /تم تطبيق هذا الملف من قبل/);
  assert.equal((await one(`select public from storage.buckets where id = 'hr-licences'`)).public, false, 'private bucket');

  // grants
  assert.equal((await one(`select has_function_privilege('anon', 'public.hr_licences(text,jsonb)', 'execute') a`)).a, false);
  assert.equal((await one(`select has_function_privilege('authenticated', 'public.hr_licences(text,jsonb)', 'execute') a`)).a, true);
  assert.equal((await one(`select has_function_privilege('authenticated', 'clinic_people.licence_notices_feed()', 'execute') a`)).a, false);
  assert.equal((await one(`select has_table_privilege('authenticated', 'clinic_people.licences', 'select') a`)).a, false);

  // board
  await as(null); assert.match(await err(`select public.hr_licences('board')`), /سجّل الدخول/);
  for (const who of [ACC, DOC, OLDHR]) { await as(who); assert.match(await err(`select public.hr_licences('board')`), /للموارد البشرية والإدارة/, who); }
  await as(SA); let b = await L('board');
  assert.deepEqual(b.doctors.map(x => x.person_id).sort(), [D1, D2, D3, D5].sort(), 'doctors + both, not employees, not ended');
  assert.equal(b.counts.missing, 4); assert.equal(b.can_edit, true); assert.equal(b.all_branches, true); assert.equal(b.branches.length, 2);
  await as(FM); b = await L('board'); assert.equal(b.doctors.length, 4); assert.equal(b.can_edit, false);
  await as(HR); b = await L('board'); assert.equal(b.doctors.length, 4); assert.equal(b.can_edit, true);
  assert.equal(b.doctors.find(x => x.person_id === D3).can_edit, true);
  await as(HRDOC); b = await L('board'); assert.equal(b.doctors.find(x => x.person_id === D3).can_edit, false, 'never own');
  await as(GMS); b = await L('board'); assert.deepEqual(b.doctors.map(x => x.person_id).sort(), [D1, D3].sort(), 'Sono manager: Sono doctors only');
  assert.equal(b.can_edit, false); assert.deepEqual(b.branches.map(x => x.id), [SONO]);
  await as(GMZ); b = await L('board'); assert.deepEqual(b.doctors.map(x => x.person_id).sort(), [D2, D5].sort(), 'Zamzam manager: Zamzam doctors only');

  // save — refusals
  const base1 = { person_id: `'${D1}'`, number: `'MOH-2024-10233'`, issued_on: `'2024-03-01'`, expires_on: T(20) };
  for (const who of [GMS, FM, ACC, OLDHR, DOC]) { await as(who); assert.match(await err(`select public.hr_licences('save', ${pay(base1)})`), /للموارد البشرية بس/, who); }
  await as(HR);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, no_expiry: 'true' })})`), /مش الاتنين/);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, expires_on: `''` })})`), /أو علّم «مش مكتوب عليه تاريخ انتهاء»/);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, expires_on: `'2024-01-01'` })})`), /بعد تاريخ الإصدار/);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, issued_on: T(3) })})`), /لسه مجاش/);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, number: `' '` })})`), /اكتب رقم الترخيص/);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, expires_on: `'31-02-2027'` })})`), /التاريخ مش مظبوط/);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, person_id: `'${E1}'` })})`), /للأطباء بس/);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, person_id: `'${D4}'` })})`), /خلّص شغله/);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, file_path: `'${IMG(D1, 1)}'` })})`), /صورة الترخيص مش متسجلة/);
  await db.exec(`insert into storage.objects(bucket_id, name) values ('hr-licences', '${IMG(D2, 2)}'), ('hr-licences', '${IMG(D1, 1)}')`);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, file_path: `'${IMG(D2, 2)}'` })})`), /صورة الترخيص مش متسجلة/, 'another doctor\'s folder');
  await as(HRDOC); assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, person_id: `'${D3}'` })})`), /ترخيصك بنفسك/);
  assert.equal((await one('select count(*)::int n from clinic_people.licences')).n, 0, 'nothing written by any refusal');

  // save — ok
  await as(HR); let r = await L('save', pay({ ...base1, file_path: `'${IMG(D1, 1)}'` }));
  assert.equal(r.state, 'soon'); assert.equal(r.licence.days_left, 20); assert.equal(r.licence.issuer, 'وزارة الصحة'); assert.equal(r.licence.file_path, IMG(D1, 1));
  assert.equal(r.log.length, 1); assert.equal(r.log[0].action, 'add'); assert.equal(r.log[0].by, 'موارد');
  const lic1 = r.licence.id;
  assert.match(await err(`select public.hr_licences('save', ${pay(base1)})`), /استخدم «تعديل» أو «تجديد»/, 'a second current licence refused');
  r = await L('save', pay({ person_id: `'${D2}'`, number: `'MOH-2019-04471'`, issued_on: `'2019-09-15'`, no_expiry: 'true' }));
  assert.equal(r.state, 'no_expiry'); assert.equal(r.licence.expires_on, null);
  await as(SA); r = await L('save', pay({ person_id: `'${D3}'`, number: `'MOH-2020-07781'`, issued_on: `'2020-01-01'`, expires_on: T(-3) }));
  assert.equal(r.state, 'expired'); const lic3 = r.licence.id;
  await as(HR); r = await L('save', pay({ person_id: `'${D5}'`, number: `'MOH-2021-08812'`, expires_on: T(5) })); assert.equal(r.state, 'soon');
  // edit
  r = await L('save', pay({ ...base1, licence_id: `'${lic1}'`, expires_on: T(200), note: `'اتصحح من الورقة'` }));
  assert.equal(r.state, 'valid'); assert.equal(r.licence.id, lic1); assert.equal(r.licence.file_path, IMG(D1, 1), 'photo kept when not sent');
  assert.deepEqual(r.log.map(x => x.action), ['edit', 'add']);
  await db.exec(`update clinic_people.licences set expires_on = clinic_people.licence_today() + 20 where id = '${lic1}'`);
  assert.match(await err(`select public.hr_licences('save', ${pay({ ...base1, licence_id: `'${U(77)}'` })})`), /استخدم «تعديل» أو «تجديد»/);
  b = await L('board'); assert.deepEqual(b.counts, { expired: 1, soon: 2, ok: 1, missing: 0 });
  assert.equal(b.doctors[0].state, 'expired', 'expired first');

  // person / mine
  await as(DOC); r = await L('mine'); assert.equal(r.is_doctor, true); assert.equal(r.can_edit, false); assert.equal(r.licence.id, lic1); assert.deepEqual(r.log, []);
  r = await L('person', pay({ person_id: `'${D1}'` })); assert.equal(r.can_edit, false); assert.deepEqual(r.log, [], 'own file: no log');
  assert.match(await err(`select public.hr_licences('person', ${pay({ person_id: `'${D2}'` })})`), /مش مسموحلك/);
  await as(ACC); r = await L('mine'); assert.equal(r.is_doctor, false);
  await as(GMZ); assert.match(await err(`select public.hr_licences('person', ${pay({ person_id: `'${D1}'` })})`), /مش مسموحلك/);
  r = await L('person', pay({ person_id: `'${D2}'` })); assert.equal(r.state, 'no_expiry'); assert.equal(r.can_edit, false);
  await as(GMS); r = await L('person', pay({ person_id: `'${D1}'` })); assert.equal(r.log.length, 2);
  r = await L('person', pay({ person_id: `'${E1}'` })); assert.equal(r.is_doctor, false);
  await as(HR); assert.match(await err(`select public.hr_licences('wipe', ${pay({ person_id: `'${D1}'` })})`), /إجراء غير معروف/);

  // bell
  const bell = async who => { await as(who); return (await one('select public.personal_home_inbox() r')).r; };
  const lic = n => n.notices.filter(x => x.type === 'hr_licence');
  let n = await bell(GMS); assert.deepEqual(lic(n).map(x => x.key).sort(), [`hr_licence:${lic1}:30`, `hr_licence:${lic3}:exp`].sort());
  assert.match(lic(n).find(x => x.key.endsWith(':exp')).message, /ترخيص منتهي: طبيبة تجربة 3 · الفرع الرئيسي/);
  assert.equal(n.unread, 3); assert.equal(n.notices.length, 3, 'base notice kept');
  n = await bell(GMZ); assert.deepEqual(lic(n).map(x => x.key), [`hr_licence:${(await one(`select id from clinic_people.licences where person_id = '${D5}'`)).id}:7`], 'Zamzam: D5 at 7 days, D2 has no expiry → nothing');
  n = await bell(DOC); assert.equal(lic(n).length, 1); assert.match(lic(n)[0].message, /بتاعك هينتهي/);
  n = await bell(SA); assert.equal(lic(n).length, 3);
  n = await bell(ACC); assert.equal(lic(n).length, 0); assert.deepEqual(n, baseInbox, 'no licence notice → the inbox is byte-identical');
  await db.exec(`insert into public.personal_notice_reads values ('${GMS}', 'hr_licence:${lic3}:exp')`);
  n = await bell(GMS); assert.equal(lic(n).find(x => x.key.endsWith(':exp')).read, true); assert.equal(n.unread, 2);
  await as(GMZ); assert.match(await err(`select public.hr_licence_notice('${lic1}')`), /مش ليك/);
  await as(DOC); r = (await one(`select public.hr_licence_notice('${lic1}') r`)).r; assert.equal(r.own, true); assert.equal(r.can_open_board, false);
  await as(GMS); r = (await one(`select public.hr_licence_notice('${lic3}') r`)).r; assert.equal(r.own, false); assert.equal(r.can_open_board, true);

  // renew
  await as(HR);
  assert.match(await err(`select public.hr_licences('renew', ${pay({ person_id: `'${D3}'`, number: `'X-1'`, expires_on: T(300) })})`), /مفيش ترخيص حالي للتجديد/, 'stale id');
  assert.match(await err(`select public.hr_licences('renew', ${pay({ person_id: `'${D3}'`, licence_id: `'${lic3}'`, number: `'X-1'`, expires_on: T(-10) })})`), /بعد القديم/);
  r = await L('renew', pay({ person_id: `'${D3}'`, licence_id: `'${lic3}'`, number: `'MOH-2026-55555'`, issued_on: T(-1), expires_on: T(1825) }));
  assert.equal(r.state, 'valid'); assert.notEqual(r.licence.id, lic3); assert.equal(r.older.length, 1); assert.equal(r.older[0].id, lic3);
  assert.equal(r.log[0].action, 'renew');
  assert.equal((await one(`select count(*)::int n from clinic_people.licences where person_id = '${D3}' and status = 'current'`)).n, 1);
  assert.equal((await one(`select replaced_by::text r from clinic_people.licences where id = '${lic3}'`)).r, r.licence.id);
  n = await bell(GMS); assert.equal(lic(n).some(x => x.key.includes(lic3)), false, 'renewed → the red notice is gone');

  // photo rules
  const allowed = async (who, name, write) => { await as(who); return (await one(`select public.hr_licence_file_allowed('${name}', ${write}) a`)).a; };
  assert.equal(await allowed(HR, IMG(D1, 5), true), true);
  assert.equal(await allowed(GMS, IMG(D1, 5), true), false);
  assert.equal(await allowed(HR, IMG(E1, 5), true), false, 'not a doctor');
  assert.equal(await allowed(HR, D1 + '/x.jpg', true), false, 'bad name');
  assert.equal(await allowed(HRDOC, IMG(D3, 5), true), false, 'own');
  assert.equal(await allowed(GMS, IMG(D1, 1), false), true);
  assert.equal(await allowed(GMZ, IMG(D1, 1), false), false);
  assert.equal(await allowed(DOC, IMG(D1, 1), false), true);
  assert.equal(await allowed(DOC, IMG(D2, 2), false), false);

  // rollback
  await as(null);
  assert.match(await errx(RB), /فيه تراخيص متسجلة/);
  assert.equal((await one(`select to_regclass('clinic_people.licences') is not null x`)).x, true);
  await db.exec('delete from clinic_people.licence_log; update clinic_people.licences set replaced_by = null, status = \'current\' where false; delete from clinic_people.licences where status = \'replaced\'; delete from clinic_people.licences; delete from storage.objects;');
  assert.equal(await errx(RB), 'OK');
  for (const f of ['public.hr_licences(text,jsonb)', 'public.hr_licence_notice(uuid)', 'clinic_people.licence_notices_feed()', 'public.hr_licence_file_allowed(text,boolean)', 'clinic_finance.home_inbox_before_hr_licences()'])
    assert.equal((await one(`select to_regprocedure('${f}') is null x`)).x, true, f);
  assert.equal((await one(`select to_regclass('clinic_people.licences') is null x`)).x, true);
  assert.equal((await one(`select count(*)::int n from storage.buckets where id = 'hr-licences'`)).n, 1, 'bucket kept (live refuses DELETE on storage.buckets)');
  assert.equal((await one(`select count(*)::int n from pg_policies where policyname like 'hr_licences_%'`)).n, 0, 'no policy left');
  await as(ACC); assert.deepEqual((await one('select public.personal_home_inbox() r')).r, baseInbox, 'bell back to the layer below');
  await as(null); assert.equal(await errx(MIG), 'OK', 'applies again after the rollback');

  // the live dry-run file itself, on a fresh database shaped like live (sign-in by JWT sub → admins.user_id)
  const lv = new PGlite();
  await lv.exec(`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_people; create schema storage; create schema auth;
    create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
    create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid references auth.users(id), email text, role text, name text, active boolean default true, has_hr_access boolean default false, created_at timestamptz default now());
    create table public.admin_extra_roles(admin_id uuid, role text);
    insert into auth.users(id) values ('${U(101)}');
    insert into public.admins(id, user_id, role, name, created_at) values ('${SA}','${U(101)}','super_admin','مالك','2026-01-01');
    create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create table public.inventory_branches(id uuid primary key, name text, active boolean default true);
    insert into public.inventory_branches values ('${SONO}','الفرع الرئيسي',true),('${ZM}','زمزم',true);
    create table public.branch_settings(branch_id uuid primary key, sort int); insert into public.branch_settings values ('${SONO}',1),('${ZM}',2);
    create view clinic_finance.branch_list as select b.id, b.name name_ar, b.active, s.sort from public.inventory_branches b join public.branch_settings s on s.branch_id = b.id;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager')) $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid);
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then (select array_agg(id order by sort) from clinic_finance.branch_list where active)
        else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create table clinic_people.people(id uuid primary key default gen_random_uuid(), code text, admin_id uuid unique, full_name text not null, kind text not null default 'employee',
      department text not null default '', status text default 'active', branch_id uuid not null default '${SONO}', created_by uuid not null, created_at timestamptz default now());
    create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text);
    create function storage.protect_delete() returns trigger language plpgsql as $$ begin raise exception 'Direct deletion from storage tables is not allowed. Use the Storage API instead.'; end $$;
    create trigger protect_buckets_delete before delete on storage.buckets for each statement execute function storage.protect_delete();
    create table public.personal_notice_reads(admin_id uuid, notice_key text, primary key (admin_id, notice_key));
    create table clinic_finance.bell_base(x int);
    create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable as $$ select jsonb_build_object('notices', '[]'::jsonb, 'unread', 0, 'limited', false, 'who', public.my_admin_id()) $$;
    create function public.personal_home_inbox() returns jsonb language sql stable as $$ select clinic_finance.home_inbox_before_unread_daily() $$;`);
  const run = LIVE.trim().replace(/rollback;$/, '');
  await lv.exec(run);
  const res = (await lv.query('select step, ok, detail from lc_res order by n')).rows;
  await lv.exec('rollback');
  const bad = res.filter(x => !x.ok);
  assert.equal(bad.length, 0, 'live dry-run file: ' + JSON.stringify(bad, null, 1));
  assert.ok(res.length >= 20, 'live dry-run checks ' + res.length);
  console.log('hr-doctor-licences-sql: PASS (live file ' + res.length + ' checks)');
})().catch(e => { console.error(e); process.exit(1); });
