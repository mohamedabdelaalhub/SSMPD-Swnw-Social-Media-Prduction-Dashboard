// ci:fast
// Owner 2026-12-15 weekly sheets → supabase/activation/hr-weekly-schedules-2026-12-15{.dryrun,,.rollback}.sql (PGlite):
//   - the dry-run changes nothing, lists WHO / BEFORE / AFTER, and reports why a real run stops (ambiguous «محمود»);
//   - the apply refuses while an owner answer is still 'ASK_OWNER';
//   - with answers: the schedule valid before FROM is closed at FROM-1 (history kept), a future schedule is replaced (backed up),
//     7 rows per person from FROM, day off = empty template, templates reused by exact time or created;
//   - the rollback brings person_shifts + shift_templates back byte-identical.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync('supabase/activation/' + f, 'utf8');
const DRY = R('hr-weekly-schedules-2026-12-15.dryrun.sql'), APP = R('hr-weekly-schedules-2026-12-15.sql'), RB = R('hr-weekly-schedules-2026-12-15.rollback.sql');
const body = s => s.slice(s.indexOf('create temp table ws_err'), s.lastIndexOf('\n'));
assert.equal(body(DRY).replace(/\n(rollback|commit);$/, ''), body(APP).replace(/\n(rollback|commit);$/, ''), 'dry-run and apply share the same body');
const names = ['محمود عبد العال', 'محمود سعيد', 'وضاحه علي', 'شهد محمد', 'أحمد علاء الدين', 'مريم هشام', 'شروق شلتوت', 'سمر أبو بكر بحر', 'مازن خالد', 'زينة أحمد', 'منار سامي'];
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
(async () => {
  const db = new PGlite(); const one = async q => (await db.query(q)).rows[0];
  await db.exec(`create schema clinic_people;
    create table public.admins(id uuid primary key); insert into public.admins values ('bd5a528f-af8d-4ada-afe9-ce64e68b1d92');
    create table clinic_people.people(id uuid primary key, code text, full_name text, kind text default 'employee', status text default 'active', department text default '', job_title text default '');
    create table clinic_people.shift_templates(id uuid primary key default gen_random_uuid(), name text unique, start_time time, end_time time, grace_minutes int default 10, color text default '#0F369D', active boolean default true, created_by uuid, created_at timestamptz default now());
    create table clinic_people.person_shifts(id bigint generated always as identity primary key, person_id uuid, dow smallint, template_id uuid, valid_from date, valid_to date, created_by uuid, created_at timestamptz default now());
    create table clinic_people.flex_links(id uuid primary key default gen_random_uuid(), person_id uuid, valid_from date, valid_to date);
    create table clinic_people.audit(id bigint generated always as identity primary key, actor_id uuid not null, action text, record_id uuid, before_data jsonb, after_data jsonb, created_at timestamptz default now());
    insert into clinic_people.shift_templates(id, name, start_time, end_time, created_at) values ('${U(900)}', 'مسائي', '16:00', '00:00', '2026-11-01');`);
  for (let i = 0; i < names.length; i++) await db.query(`insert into clinic_people.people values ($1, $2, $3)`, [U(i + 1), 'EMP-' + (i + 1), names[i]]);
  await db.exec(`insert into clinic_people.person_shifts(person_id, dow, template_id, valid_from) select '${U(8)}', g, '${U(900)}', '2026-11-01' from generate_series(0,6) g;
    insert into clinic_people.person_shifts(person_id, dow, template_id, valid_from) select '${U(9)}', g, null, '2026-12-26' from generate_series(0,6) g;
    insert into clinic_people.flex_links(person_id, valid_from) values ('${U(3)}', '2026-12-01');`);
  const snap = async () => (await one(`select md5(coalesce(string_agg(row(s.*)::text, '|' order by id), '')) a, (select md5(string_agg(row(t.*)::text, '|' order by id)) from clinic_people.shift_templates t) b, (select count(*) from clinic_people.audit) c from clinic_people.person_shifts s`));
  const s0 = await snap();
  const res = await db.exec(DRY);
  const rows = res.flatMap(r => r.rows || []);
  assert.equal(JSON.stringify(await snap()), JSON.stringify(s0), 'dry-run changed nothing');
  assert.ok(rows.some(r => r.part === 'WHO' && r.label === 'محمود (جدول 1)' && Number(r.matches) === 2), 'sheet-1 محمود is ambiguous');
  assert.ok(rows.some(r => r.part === 'ERROR' && /محمود \(جدول 1\) → 2 files/.test(r.msg)));
  assert.ok(rows.some(r => r.part === 'FLEX' && r.label === 'وضاحة'));
  let e = null; try { await db.exec(APP); } catch (x) { e = x.message; await db.exec('rollback').catch(() => {}); }
  assert.match(e, /owner answers still missing/); assert.equal(JSON.stringify(await snap()), JSON.stringify(s0));
  const ans = APP.replace("array['محمود'], '16:00', array['ASK_OWNER: start date','ASK_OWNER: sheet-1 محمود','ASK_OWNER: سمر Wednesday']", "array['محمود','سعيد'], '16:00', array[]::text[]");
  assert.notEqual(ans, APP);
  await db.exec(ans);
  assert.equal((await one(`select count(*)::int n from clinic_people.person_shifts where valid_from = '2026-12-19'`)).n, 77);
  assert.equal((await one(`select count(*)::int n from clinic_people.person_shifts where person_id = '${U(8)}' and valid_to = '2026-12-18'`)).n, 7, 'Samar old week closed, kept');
  assert.equal((await one(`select count(*)::int n from clinic_people.person_shifts where person_id = '${U(9)}' and valid_from = '2026-12-26'`)).n, 0, 'future week replaced');
  assert.equal((await one(`select template_id::text t from clinic_people.person_shifts where person_id = '${U(8)}' and valid_from = '2026-12-19' and dow = 0`)).t, U(900), 'template reused by time');
  assert.equal((await one(`select count(*)::int n from clinic_people.person_shifts where person_id = '${U(8)}' and valid_from = '2026-12-19' and dow = 6 and template_id is null`)).n, 1, 'Saturday off');
  assert.equal((await one(`select count(*)::int n from clinic_people.shift_templates`)).n, 6, '5 new templates + the old one');
  await db.exec(RB);
  const s1 = await snap(); assert.equal(s1.a, s0.a, 'person_shifts back byte-identical'); assert.equal(s1.b, s0.b, 'templates back');
  e = null; try { await db.exec(RB); } catch (x) { e = x.message; await db.exec('rollback').catch(() => {}); } assert.match(e, /already rolled back/);
  console.log('hr-weekly-schedules-2026-12-15-sql: PASS');
})().catch(e => { console.error(e); process.exit(1); });
