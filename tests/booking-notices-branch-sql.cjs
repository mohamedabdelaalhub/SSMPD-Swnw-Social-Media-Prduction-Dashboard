// ci:fast
// 20261210470000 booking notifications per branch (PGlite) on the LIVE body of public.app_toasts_feed (read 2026-12-10 through the mailbox:
// tests/helpers/booking-notices-branch-live-defs.json), owner «ليه اشعارات الحجوزات في سونو بتظهر في زمزم»:
//   - before: every account gets every branch's booking notices;
//   - after: reception (Sono) gets Sono's only and the feed is byte-identical while every notice is Sono; a Zamzam-only account Zamzam's only;
//     the owner every branch with «كل الفروع», only the picked branch otherwise; the per-recipient «decisions» are unchanged;
//   - second run refused; exact rollback (body byte-identical); live body verbatim in the dry-run.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210470000_booking_notices_branch.sql'), RB = R('supabase/rollbacks/20261210470000_booking_notices_branch.rollback.sql');
const LIVE = R('tests/booking-notices-branch-live-rollback.sql');
const DEF = JSON.parse(R('tests/helpers/booking-notices-branch-live-defs.json'))['public.app_toasts_feed()'];
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), REC = U(5), ZREC = U(6), WS = U(90), WZ = U(91);
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_reception;
    create table public.admins(id uuid primary key, role text); insert into public.admins values ('${SA}','super_admin'),('${REC}','reception'),('${ZREC}','reception');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
    create function public.my_branch_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then array['${SONO}','${ZM}']::uuid[]
      else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array['${SONO}'::uuid]) end $$;
    create function public.active_branch_id() returns uuid language sql stable as $$ select coalesce((select branch_id from public.admin_active_branch where admin_id = public.my_admin_id() and branch_id = any(public.my_branch_ids())),
      case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.branch_read_ids() returns uuid[] language sql stable as $$ select case when public.my_admin_id() is null then null
      when public.sees_all_branches() then case when public.active_branch_id() is null then null else array[public.active_branch_id()] end
      else (select coalesce(array_agg(x), '{}') from unnest(public.my_branch_ids()) x where public.active_branch_id() is null or x = public.active_branch_id()) end $$;
    create table clinic_reception.workspaces(id uuid primary key, branch_id uuid); insert into clinic_reception.workspaces values ('${WS}','${SONO}'),('${WZ}','${ZM}');
    create function public.booking_notice_visible(k text) returns boolean language sql stable as $$ select true $$;
    create table public.booking_notices(id uuid primary key default gen_random_uuid(), appointment_id uuid, workspace_id uuid, source_key text, source_label text, patient_name text, provider_name text, department text, service_name text,
      starts_at timestamptz, created_by uuid, created_at timestamptz default now(), event text, old_starts_at timestamptz, doctor_key text);
    create table public.app_toast_dismissals(admin_id uuid, kind text, ref_id uuid);
    create table public.request_decision_notices(id uuid primary key default gen_random_uuid(), decision text, kind_label text, subject text, decided_by_name text, note text, appointment_id uuid, appointment_day date, created_at timestamptz default now(), recipient_admin_id uuid, read_at timestamptz);
    insert into public.booking_notices(appointment_id, workspace_id, source_key, source_label, patient_name, created_at) values (gen_random_uuid(), '${WS}', 'w', 'واتساب', 'مريض سونو', now() - interval '1 hour');
    insert into public.request_decision_notices(decision, subject, recipient_admin_id) values ('approved', 'طلب', '${REC}');`);
  await db.exec(DEF);
  const as = async (id, branch) => { await db.exec(`select set_config('test.me', '${id || ''}', false)`);
    if (id && branch !== undefined) await db.exec(`delete from public.admin_active_branch where admin_id = '${id}'; ${branch ? `insert into public.admin_active_branch values ('${id}', '${branch}')` : ''}`); };
  const feed = async () => (await db.query('select public.app_toasts_feed() v')).rows[0].v;
  const names = async () => (await feed()).bookings.map(b => b.patient_name).sort();
  await as(REC); const recBefore = JSON.stringify(await feed());
  await as(SA, null); const saBefore = JSON.stringify(await feed());
  await as(null); await db.exec(MIG);
  await as(REC); assert.equal(JSON.stringify(await feed()), recBefore, 'reception: byte-identical while every notice is Sono');
  assert.equal((await feed()).decisions.length, 1, 'decisions unchanged');
  await as(SA, null); assert.equal(JSON.stringify(await feed()), saBefore, 'owner «كل الفروع»: byte-identical');
  await as(null); await db.exec(`insert into public.booking_notices(appointment_id, workspace_id, source_key, source_label, patient_name) values (gen_random_uuid(), '${WZ}', 'w', 'واتساب', 'مريض زمزم')`);
  await as(REC); assert.deepEqual(await names(), ['مريض سونو'], 'reception: Sono notices only');
  await as(ZREC); assert.deepEqual(await names(), ['مريض زمزم'], 'Zamzam-only account: Zamzam notices only');
  await as(SA, null); assert.deepEqual(await names(), ['مريض زمزم', 'مريض سونو'], 'owner «كل الفروع»: both');
  await as(SA, ZM); assert.deepEqual(await names(), ['مريض زمزم'], 'owner with Zamzam picked: no Sono notice');
  await as(SA, SONO); assert.deepEqual(await names(), ['مريض سونو'], 'owner with Sono picked: Sono only');
  await as(null);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(RB);
  assert.equal((await db.query(`select pg_get_functiondef('public.app_toasts_feed()'::regprocedure) d`)).rows[0].d.trim(), DEF.trim(), 'rollback: body byte-identical');
  await as(REC); assert.equal((await names()).length, 2, 'after rollback: every branch again');
  console.log('booking-notices-branch-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
