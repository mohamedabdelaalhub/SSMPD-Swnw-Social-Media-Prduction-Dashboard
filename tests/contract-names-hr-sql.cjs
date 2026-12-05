// ci:fast
// New contracts take the HR name (owner 2026-12-04 «موافق نوحد الأسماء», migration 20261205310000) + the one-time script's update logic.
// PGlite stand-in: real migration + rollback + the one-time script body on stub tables.
const assert = require('assert'), fs = require('fs'), path = require('path');
const { PGlite } = require('@electric-sql/pglite');
const root = path.join(__dirname, '..');
const read = f => fs.readFileSync(path.join(root, f), 'utf8');
const mig = read('supabase/migrations/20261205310000_contract_name_from_hr.sql'), rb = read('supabase/rollbacks/20261205310000_contract_name_from_hr.rollback.sql');
const script = read('scripts/sql/contract-names-hr-2026-12-04.sql');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_finance; create schema clinic_people;
    create table clinic_people.people(code text primary key, full_name text);
    insert into clinic_people.people values ('EMP-000006','خلود علاء الدين شلتوت'),('EMP-000023','د.شادي حسام'),('EMP-000031','د.أحمد سمير'),
      ('EMP-000035','د.شيماء خليفة'),('EMP-000036','د.داليا سعيد'),('EMP-000038','د.عمر خالد'),('EMP-000044','د.أيمن عبدالله'),('EMP-000048','د.محمد أبو طالب');
    create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(), doctor_key text, doctor_name text, payload jsonb default '{}', created_at timestamptz default now());
    create table clinic_finance.audit(id bigserial primary key, actor uuid not null, action text, entity_id uuid, detail jsonb, created_at timestamptz default now());`);
  const ins = (k, n, p) => db.query(`insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, payload) values ($1,$2,$3) returning doctor_name, payload`, [k, n, JSON.stringify(p || { doctor_name: n })]);
  // old rows (before the migration): mixed spellings
  for (const [k, n] of [['EMP-000036', 'د. داليا سعيد'], ['EMP-000036', 'د.داليا سعيد'], ['EMP-000023', 'د. شادي حسام عبد الفتاح'], ['EMP-000006', 'د. خلود شلتوت'], ['EMP-000044', 'د.أيمن احمد عبدالله'], ['EMP-000044', 'د.أيمن عبدالله'], ['EMP-000048', 'د.أحمد محمد أبو طالب'], ['EMP-000048', 'د.محمد أبو طالب']]) await ins(k, n);
  await ins('EMP-000035', 'د. شيماء خليفة علي', { other: 1 });   // payload without doctor_name stays without it
  await db.exec(mig);
  let r = (await ins('EMP-000036', 'اسم غلط')).rows[0]; assert.equal(r.doctor_name, 'د.داليا سعيد', 'HR name'); assert.equal(r.payload.doctor_name, 'اسم غلط', 'payload untouched');
  r = (await ins('ZZ-NOHR', 'د. خارجي')).rows[0]; assert.equal(r.doctor_name, 'د. خارجي', 'not in HR keeps typed');
  // one-time script: body only (it ends in ROLLBACK by default) — run it inside our own transaction and keep the result here
  const body = script.split('\nbegin;')[1].split('\nrollback;')[0].replace(/on commit drop/, '');
  await db.exec('begin;' + body + 'commit;');
  const names = async k => (await db.query(`select distinct doctor_name from clinic_finance.doctor_contracts where doctor_key = $1 order by 1`, [k])).rows.map(x => x.doctor_name);
  assert.deepEqual(await names('EMP-000036'), ['د.داليا سعيد']); assert.deepEqual(await names('EMP-000023'), ['د.شادي حسام']); assert.deepEqual(await names('EMP-000006'), ['خلود علاء الدين شلتوت']);
  assert.deepEqual(await names('EMP-000044'), ['د.أيمن احمد عبدالله', 'د.أيمن عبدالله'], 'left out'); assert.equal((await names('EMP-000048')).length, 2, 'left out');
  assert.equal(+(await db.query(`select count(*) n from clinic_finance.doctor_contracts where payload ? 'doctor_name' and payload->>'doctor_name' <> doctor_name and doctor_key in ('EMP-000006','EMP-000023','EMP-000036')`)).rows[0].n, 0, 'payload names fixed');
  assert.equal((await db.query(`select payload from clinic_finance.doctor_contracts where doctor_key = 'EMP-000035'`)).rows[0].payload.doctor_name, undefined, 'no key added to payload');
  assert.equal(+(await db.query(`select count(*) n from clinic_finance.audit where action = 'doctor_contract_name_unify'`)).rows[0].n, 4, 'one audit per changed key (6,23,35,36)');
  // a drifted HR name stops the script
  await db.exec(`update clinic_people.people set full_name = 'د.داليا سعيد محمد' where code = 'EMP-000036'`);
  await db.exec('drop table nm_keys;');
  await assert.rejects(db.exec('begin;' + body + 'commit;'), /اسم الموارد البشرية اتغير/); await db.exec('rollback;').catch(() => {});
  await db.exec(rb); r = (await ins('EMP-000036', 'اسم بعد الاسترجاع')).rows[0]; assert.equal(r.doctor_name, 'اسم بعد الاسترجاع', 'rollback: typed name again');
  assert.ok(script.trim().endsWith('-- change to COMMIT to apply (main chat, owner\'s words)') && /\nrollback;/.test(script), 'script ends in ROLLBACK by default');
  console.log('PASS contract names from HR: new contracts take the HR name (payload untouched, non-HR keys kept); one-time script fixes 6 keys + payload, leaves 044/048, audits, stops on drift; rollback');
})().catch(e => { console.error(e); process.exit(1); });
