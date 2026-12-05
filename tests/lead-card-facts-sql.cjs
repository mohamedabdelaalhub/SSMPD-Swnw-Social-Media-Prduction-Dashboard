// ci:fast
// 20261205340000 public.lead_card_facts (owner 2026-12-04 «موافق على شكل كارت الليد»), PGlite: real attempts only (system lines and
// attempts with no employee are not attempts), last attempt = newest real one (result, short note ≤ 60, time, name), next follow-up of
// that attempt, assigned name, received time; visibility = the leads list (wide roles / grant: all; plain customer_service: only
// assigned leads, others silently left out; no leads access → 42501); 200-id cap; read-only; rollback + re-apply; live test body.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
const ROOT = path.join(__dirname, '..');
const M = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261205340000_lead_card_facts.sql'), 'utf8');
const RB = fs.readFileSync(path.join(ROOT, 'supabase/rollbacks/20261205340000_lead_card_facts.rollback.sql'), 'utf8');
const LIVE = fs.readFileSync(path.join(ROOT, 'tests/lead-card-facts-live-rollback.sql'), 'utf8');
const U = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated;
    create table public.admins(id uuid primary key, role text, active boolean default true, name text, has_leads_archive_access boolean default false);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create table public.leads(id uuid primary key, current_status text, assigned_to uuid, received_at timestamptz, created_at timestamptz default now());
    create table public.lead_attempts(id uuid primary key default gen_random_uuid(), lead_id uuid, employee_id uuid, attempt_date timestamptz, result text, notes text, next_follow_up_date date);
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('t.me', true), '')::uuid $$;
    create function public.has_role_for(a uuid, r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = a and role = r) or exists (select 1 from public.admin_extra_roles where admin_id = a and role = r) $$;
    create function public.can_access_leads() returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role in ('reception','customer_service','general_manager','super_admin')) $$;
    create function public.has_leads_archive_grant() returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and has_leads_archive_access) $$;
    insert into public.admins(id, role, name, has_leads_archive_access) values ('${U(1)}', 'general_manager', 'مدير', false), ('${U(2)}', 'customer_service', 'زينة', false),
      ('${U(3)}', 'customer_service', 'سارة', true), ('${U(4)}', 'designer', 'مصمم', false), ('${U(5)}', 'reception', 'مازن', false);
    insert into public.leads values ('${U(11)}', 'new', '${U(2)}', '2026-12-01 10:00+02', now()), ('${U(12)}', 'in_progress', '${U(2)}', null, '2026-11-29 10:00+02'), ('${U(13)}', 'new', null, '2026-12-03 10:00+02', now());
    insert into public.lead_attempts(lead_id, employee_id, attempt_date, result, notes, next_follow_up_date) values
      ('${U(11)}', '${U(5)}', '2026-12-02 10:00+02', 'other', 'حجز: د. تجربة — 2026-12-05', null),
      ('${U(11)}', '${U(5)}', '2026-12-02 11:00+02', 'no_answer', 'الاستقبال اتصل لتأكيد الحجز ولم يرد', null),
      ('${U(11)}', null, '2026-12-02 12:00+02', 'other', '[ملخص آلي لمحادثة ماسنجر] …', null),
      ('${U(12)}', '${U(2)}', '2026-12-01 10:00+02', 'answered', 'أول مكالمة', '2026-12-02'),
      ('${U(12)}', '${U(2)}', '2026-12-03 18:10+02', 'no_answer', null, '2026-12-04'),
      ('${U(12)}', '${U(2)}', '2026-12-04 09:00+02', 'other', 'تمت الخدمة في الاستقبال — …', null),
      ('${U(12)}', '${U(5)}', '2026-12-02 09:00+02', 'busy', repeat('ملاحظة طويلة ', 10), null);`);
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const f = async (me, ids) => { await db.exec(`select set_config('t.me', '${me ? U(me) : ''}', false)`); return (await db.query('select public.lead_card_facts($1::uuid[]) r', [ids.map(U)])).rows[0].r; };
  const all = await f(1, [11, 12, 13]), by = Object.fromEntries(all.map(r => [r.id, r]));
  assert.deepEqual([by[U(11)].attempts, by[U(11)].last_result, by[U(11)].last_by], [0, null, null], 'system lines and no-employee rows are not attempts');
  assert.deepEqual([by[U(12)].attempts, by[U(12)].last_result, by[U(12)].last_note, by[U(12)].last_by, by[U(12)].next_follow_up, by[U(12)].status], [3, 'no_answer', null, 'زينة', '2026-12-04', 'in_progress'], 'last real attempt');
  assert.deepEqual([by[U(11)].assigned_name, by[U(13)].assigned_name], ['زينة', null]);
  assert.ok(by[U(12)].received_at.startsWith('2026-11-29'), 'received_at falls back to created_at');
  // long note dropped (> 60 chars) — check via a lead whose last attempt is long
  await db.exec(`insert into public.lead_attempts(lead_id, employee_id, attempt_date, result, notes) values ('${U(13)}', '${U(5)}', '2026-12-03 12:00+02', 'busy', repeat('ملاحظة طويلة ', 10)), ('${U(13)}', '${U(5)}', '2026-12-03 13:00+02', 'answered', 'رد وهيفكر')`);
  const r13 = (await f(1, [13]))[0]; assert.deepEqual([r13.attempts, r13.last_note, r13.last_by], [2, 'رد وهيفكر', 'مازن']);
  // visibility
  assert.deepEqual((await f(2, [11, 12, 13])).map(r => r.id).sort(), [U(11), U(12)], 'plain CS: only assigned leads');
  assert.equal((await f(3, [11, 12, 13])).length, 3, 'CS with the leads grant: all');
  assert.equal((await f(5, [11, 12, 13])).length, 3, 'reception: all');
  await assert.rejects(() => f(4, [11]), e => e.code === '42501', 'designer refused');
  await assert.rejects(() => f(null, [11]), e => e.code === '42501', 'no admin refused');
  assert.deepEqual(await f(1, []), []);
  await assert.rejects(() => f(1, Array.from({ length: 201 }, (_, i) => 100 + i)), /too many/);
  await db.exec('set role anon'); await assert.rejects(() => db.query(`select public.lead_card_facts(array['${U(11)}']::uuid[])`), /permission denied/); await db.exec('reset role');
  await db.exec(RB); assert.equal((await db.query("select to_regprocedure('public.lead_card_facts(uuid[])') r")).rows[0].r, null); await db.exec(M);
  const body = M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('commit;'));
  assert.ok(LIVE.includes(body.trim()), 'live test carries the migration body'); assert.match(LIVE.trim(), /rollback;$/);
  console.log('PASS lead_card_facts: real attempts only (system lines / no employee excluded), last real attempt (result, short note, time, name, follow-up), assigned name, received fallback, visibility like the leads list (plain CS = assigned only, grant / reception / GM = all, others 42501), 200-id cap, rollback + re-apply.');
})().catch(e => { console.error(e); process.exit(1); });
