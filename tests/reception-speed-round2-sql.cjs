// ci:fast
// 20261214970000 reception speed, round 2 (PGlite), owner 2026-12-14 «دوّر عليه» / «جهّزه». Runs the LIVE bodies (read 2026-12-14,
// tests/fixtures/reception-speed-round2-live-defs.sql) before and after the migration on generated data:
//   - doctors' allowed services: the same map for 40 random workspaces (active / inactive doctors, units, restricted and extra departments,
//     basic services, placeholders, several versions of a code, codes with no service, an empty code, contracts in and out of date, ER nursing);
//   - patients' archive link: the same list, order and link with and without archive access (a patient of another workspace, an unknown id);
//   - mirror: every mirrored row ends exactly as before (name / phone / gender changes, a blank archive phone kept, fixed prices, registers,
//     shifts), each shift's cash is computed once, and a second run writes nothing;
//   - refused when an anchor is not found exactly once (nothing changed); second run refused; exact rollback (bodies byte-identical);
//     the live dry-run carries the migration body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261214970000_reception_speed_round2.sql'), RB = R('supabase/rollbacks/20261214970000_reception_speed_round2.rollback.sql');
const LIVE = R('tests/reception-speed-round2-live-rollback.sql'), DEFS = R('tests/fixtures/reception-speed-round2-live-defs.sql');
const NORM = R('supabase/migrations/20261117130000_reception_basic_services_readiness.sql').match(/create or replace function clinic_reception\.norm_ar[\s\S]*?\$\$;/)[0];
const FIXED = R('supabase/migrations/20261202120000_reception_fixed_price.sql').match(/create function clinic_reception\.fixed_price_guard[\s\S]*?end \$\$;/)[0];
const PHONE = R('supabase/migrations/20261208130000_assistant_patient_lookup.sql').match(/create function clinic_reception\.keep_reception_phone[\s\S]*?end \$\$;/)[0];
const MIRROR = R('supabase/migrations/20261017044739_reception_system_bridge.sql').match(/create or replace function clinic_reception\.mirror_item_price[\s\S]*?end \$\$;/)[0];
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the migration body verbatim');
assert.match(LIVE.trim(), /rollback;$/);

const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SETUP = `do $$ begin create role anon; exception when duplicate_object then null; end $$;
  do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
  create schema clinic_finance; create schema clinic_reception;
  set check_function_bodies = off;
  create table public.t_acc(ok boolean); insert into public.t_acc values (true);
  create sequence public.t_cash;
  create function public.has_archive_access() returns boolean language sql stable as $$ select ok from public.t_acc $$;
  create function public.has_archive_review_access() returns boolean language sql stable as $$ select false $$;
  create function clinic_reception.today() returns date language sql stable as $$ select date '2026-12-14' $$;
  create function clinic_reception.access(p uuid, a text) returns uuid language sql as $$ select '${U(1)}'::uuid $$;
  create table public.admins(id uuid primary key, role text, name text);
  create table public.patients(id uuid primary key, patient_code text, full_name text, phone text, gender text);
  create table public.inventory_items(id uuid primary key, active boolean, name text, base_unit text, markup_percent numeric, track_lots boolean,
    pricing_kind text, fixed_sale_price numeric, current_sale_price numeric, updated_at timestamptz);
  create table public.inventory_lots(id uuid primary key, item_id uuid, lot_number text, expiry_date date, unit_cost numeric);
  create table public.inventory_movements(lot_id uuid, location_id uuid, quantity_delta numeric);
  create table public.inventory_locations(id uuid primary key, active boolean, name text);
  create table public.inventory_suppliers(id uuid primary key, active boolean, name text);
  create table clinic_finance.registers(id uuid primary key, name text, operation_mode text);
  create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text, opened_at timestamptz, closed_at timestamptz,
    counted numeric, reviewed_by uuid, review_note text, opening_book numeric);
  create function clinic_finance.shift_cash(p uuid) returns numeric language plpgsql stable as $f$ begin perform nextval('public.t_cash');
    return (select opening_book from clinic_finance.shifts where id = p); end $f$;
  create table clinic_finance.doctor_contracts(doctor_key text, service_scope text, status text, valid_from date, valid_to date, basis text, base_scope text, deduction text);
  create table clinic_reception.workspaces(id uuid primary key, mode text);
  create table clinic_reception.settings(id boolean primary key, live_enabled boolean, communications_enabled boolean); insert into clinic_reception.settings values (true, true, false);
  create table clinic_reception.providers(id uuid primary key, workspace_id uuid, name text, active boolean, doctor_key text, department text);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(), workspace_id uuid, code text, department text, name text, active boolean, version int, placeholder boolean);
  create table clinic_reception.provider_service_scopes(provider_id uuid, service_code text, primary key (provider_id, service_code));
  create table clinic_reception.provider_departments(provider_id uuid, department text, primary key (provider_id, department));
  create table clinic_reception.provider_restricted_departments_set(provider_id uuid, department text, primary key (provider_id, department));
  create table clinic_reception.patients(id uuid primary key, workspace_id uuid, patient_id uuid, file_no text, name text, phone text, gender text, created_by uuid);
  create table clinic_reception.items(id uuid primary key default gen_random_uuid(), workspace_id uuid, code text, name text, unit text, markup numeric,
    track_expiry boolean, inventory_item_id uuid, sale_price numeric, unique (workspace_id, code));
  create table clinic_reception.locations(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, inventory_location_id uuid);
  create table clinic_reception.suppliers(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, inventory_supplier_id uuid);
  create table clinic_reception.registers(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, direction text, finance_register_id uuid);
  create table clinic_reception.shifts(id uuid primary key, workspace_id uuid, register_id uuid, cashier_id uuid, status text, opened_at timestamptz, closed_at timestamptz,
    counted numeric, reviewed_by uuid, review_note text, expected numeric, difference numeric, finance_shift_id uuid);
  create table clinic_reception.lots(id uuid primary key, inventory_lot_id uuid, workspace_id uuid);
  create table clinic_reception.audit(workspace_id uuid, actor_id uuid);
  create table clinic_reception.cutovers(id uuid, trial_workspace_id uuid, configuration jsonb);
  create table clinic_reception.consents(workspace_id uuid, note text);
  create table clinic_reception.invoices(id uuid, workspace_id uuid, order_id uuid);
  create table clinic_reception.movements(source_id uuid, workspace_id uuid, kind text, item_id uuid, quantity numeric, sale_price numeric);
  create function clinic_reception.controls_snapshot(p uuid, a date, b date) returns jsonb language sql stable as $$
    select jsonb_build_object('workspace', jsonb_build_object('mode', 'live'), 'can_manage', true, 'patients',
      coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by x.name desc) from clinic_reception.patients x where x.workspace_id = p), '[]')
      || jsonb_build_array(jsonb_build_object('id', '${U(999)}', 'name', 'unknown'), jsonb_build_object('id', '${U(305)}', 'name', 'other workspace'),
         jsonb_build_object('name', 'no id'))) $$;
  create function clinic_reception.snapshot_before_provider_scopes(p uuid, a date, b date) returns jsonb language sql stable as $$
    select jsonb_build_object('workspace', jsonb_build_object('mode', 'live')) $$;
  ${NORM}
  ${FIXED}
  create trigger zz_reception_fixed_price before insert or update on clinic_reception.items for each row execute function clinic_reception.fixed_price_guard();
  ${PHONE}
  create trigger keep_reception_phone before update of phone on clinic_reception.patients for each row execute function clinic_reception.keep_reception_phone();
  ${MIRROR}
  create trigger reception_item_price_bridge after update on clinic_reception.items for each row execute function clinic_reception.mirror_item_price();`;

// deterministic random
let seed = 7; const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648; const pick = a => a[Math.floor(rnd() * a.length)];
const DEPTS = ['جلدية', 'ليزر', 'أسنان', 'الطوارئ', 'التمريض', 'خدمات الكشف', 'المعمل'];
const NAMES = ['كشف جلدية', 'جلسة ليزر', 'حشو', 'غيار', 'متابعة', 'تحليل دم', 'زيارة منزلية كشف', 'تنظيف'];
let n = 1000;
function scopeData(ws) {
  const sql = [`insert into clinic_reception.workspaces values ('${ws}', 'live');`];
  const codes = Array.from({ length: 14 }, (_, i) => 'C' + i).concat(['']);
  for (const c of codes) if (c && rnd() < 0.85) {
    const versions = 1 + Math.floor(rnd() * 2);
    for (let v = 1; v <= versions; v++)
      sql.push(`insert into clinic_reception.services(workspace_id, code, department, name, active, version, placeholder) values ('${ws}', '${c}', '${pick(DEPTS)}', '${pick(NAMES)}', ${rnd() < 0.8}, ${v}, ${rnd() < 0.15 ? 'true' : rnd() < 0.5 ? 'false' : 'null'});`);
  }
  for (let i = 0; i < 6; i++) {
    const p = U(++n), key = rnd() < 0.3 ? null : 'K' + n;
    sql.push(`insert into clinic_reception.providers values ('${p}', '${ws}', 'p${n}', ${rnd() < 0.9}, ${key ? `'${key}'` : 'null'}, ${rnd() < 0.1 ? 'null' : `'${pick(DEPTS)}'`});`);
    for (const c of codes) if (rnd() < 0.5) sql.push(`insert into clinic_reception.provider_service_scopes values ('${p}', '${c}');`);
    if (rnd() < 0.3) sql.push(`insert into clinic_reception.provider_departments values ('${p}', '${pick(DEPTS)}') on conflict do nothing;`);
    if (rnd() < 0.3) sql.push(`insert into clinic_reception.provider_restricted_departments_set values ('${p}', '${pick(DEPTS)}') on conflict do nothing;`);
    if (key) for (const c of codes) if (rnd() < 0.3)
      sql.push(`insert into clinic_finance.doctor_contracts values ('${key}', '${c}', '${rnd() < 0.8 ? 'active' : 'ended'}', '${rnd() < 0.8 ? '2026-01-01' : '2026-12-20'}', '2027-12-31', 'performed', 'service', '${pick(['none', 'cost', 'percent'])}');`);
  }
  return sql.join('\n');
}

(async () => {
  const db = new PGlite();
  await db.exec(SETUP); await db.exec('set check_function_bodies = off;\n' + DEFS);
  const one = async sql => { const r = (await db.query(sql)).rows; if (!r.length) throw new Error('no row: ' + sql); return Object.values(r[0])[0]; };
  const defs = async () => (await db.query(`select p.oid::regprocedure::text f, pg_get_functiondef(p.oid) d from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname = 'clinic_reception' and p.proname in ('bridge_snapshot', 'snapshot_before_closures', 'sync_native_links') order by 1`)).rows;

  // data: 40 scope workspaces, and one workspace (W) for the bridge / mirror
  const SW = Array.from({ length: 40 }, (_, i) => U(100 + i));
  for (const ws of SW) await db.exec(scopeData(ws));
  const W = U(50), OTHER = U(51);
  await db.exec(`insert into clinic_reception.workspaces values ('${W}', 'live'), ('${OTHER}', 'live');
  create function public.t_reset() returns void language plpgsql as $r$ begin
    delete from public.patients; delete from clinic_reception.patients; delete from public.inventory_items; delete from clinic_reception.items;
    delete from clinic_finance.registers; delete from clinic_reception.registers; delete from clinic_finance.shifts; delete from clinic_reception.shifts;
    insert into public.patients values ('${U(201)}', 'F1', 'Old name', '0100', 'f'), ('${U(202)}', 'F2', 'Same', null, 'm'), ('${U(203)}', 'F3', 'Same3', null, null),
      ('${U(204)}', 'F4', 'Same4', '0104', 'f'), ('${U(205)}', 'F5', 'Other ws', '0105', 'm');
    insert into clinic_reception.patients values ('${U(301)}', '${W}', '${U(201)}', 'F1', 'Older', '0100', 'f', null),
      ('${U(302)}', '${W}', '${U(202)}', 'F2', 'Same', '0122', 'm', null), ('${U(303)}', '${W}', '${U(203)}', 'F3', 'Same3', null, null, null),
      ('${U(304)}', '${W}', '${U(204)}', 'F4', 'Same4', '0104', 'f', null), ('${U(305)}', '${OTHER}', '${U(205)}', 'F5', 'Other ws', '0105', 'm', null);
    insert into public.inventory_items values ('${U(401)}', true, 'Gauze', 'box', 10, true, 'cost', null, null, null),
      ('${U(402)}', true, 'Gel new', 'tube', 20, false, 'fixed', 55, null, null), ('${U(403)}', true, 'Same item', 'pc', 5, false, 'fixed', 30, null, null),
      ('${U(404)}', true, 'Plain', 'pc', 5, false, 'cost', null, null, null);
    insert into clinic_reception.items(id, workspace_id, code, name, unit, markup, track_expiry, inventory_item_id, sale_price) values
      ('${U(501)}', '${W}', 'INV-1', 'Gauze', 'box', 10, true, '${U(401)}', 12), ('${U(502)}', '${W}', 'INV-2', 'Gel', 'tube', 20, false, '${U(402)}', 55),
      ('${U(504)}', '${W}', 'INV-4', 'Plain', 'pc', 5, false, '${U(404)}', 9);
    insert into clinic_reception.items(id, workspace_id, code, name, unit, markup, track_expiry, inventory_item_id, sale_price) values
      ('${U(503)}', '${W}', 'INV-3', 'Same item', 'pc', 5, false, '${U(403)}', 30);
    insert into clinic_finance.registers values ('${U(601)}', 'Cash', 'in'), ('${U(602)}', 'Card', 'in'), ('${U(603)}', 'Mixed', 'out');
    insert into clinic_reception.registers(id, workspace_id, name, direction, finance_register_id) values ('${U(611)}', '${W}', 'Cash old', 'in', '${U(601)}'), ('${U(612)}', '${W}', 'Card', 'in', '${U(602)}'),
      ('${U(613)}', '${W}', 'Mixed', 'in', '${U(603)}');
    insert into clinic_finance.shifts values ('${U(701)}', '${U(601)}', '${U(1)}', 'closed', timestamptz '2026-12-14 10:00+04', timestamptz '2026-12-14 10:00+04', 100, null, null, 90),
      ('${U(702)}', '${U(601)}', '${U(1)}', 'open', timestamptz '2026-12-14 10:00+04', null, null, null, null, 50), ('${U(703)}', '${U(602)}', '${U(1)}', 'reviewed', timestamptz '2026-12-14 10:00+04', timestamptz '2026-12-14 10:00+04', 70, '${U(1)}', 'ok', 70);
    insert into clinic_reception.shifts values ('${U(701)}', '${W}', '${U(611)}', '${U(1)}', 'open', timestamptz '2026-12-14 10:00+04', null, null, null, null, 80, null, '${U(701)}'),
      ('${U(702)}', '${W}', '${U(611)}', '${U(1)}', 'open', timestamptz '2026-12-14 10:00+04', null, null, null, null, 50, null, '${U(702)}'),
      ('${U(703)}', '${W}', '${U(612)}', '${U(1)}', 'reviewed', timestamptz '2026-12-14 10:00+04', timestamptz '2026-12-14 10:00+04', 70, '${U(1)}', 'ok', 70, 0, '${U(703)}');
    -- a fixed item whose reception price drifted without its fixed price changing (only the every-read guard set it back before)
    alter table clinic_reception.items disable trigger zz_reception_fixed_price; update clinic_reception.items set sale_price = 31 where id = '${U(503)}';
    alter table clinic_reception.items enable trigger zz_reception_fixed_price;
  end $r$;
  select public.t_reset();`);

  const scopes = async () => { const r = {}; for (const ws of SW) r[ws] = await one(`select clinic_reception.snapshot_before_closures('${ws}', date '2026-12-14', date '2026-12-14')::text`); return r; };
  const bridge = async () => { const r = []; await one('select public.t_reset()::text'); for (const ok of [true, false]) { await db.exec(`update public.t_acc set ok = ${ok}`);
      r.push(await one(`select clinic_reception.bridge_snapshot('${W}', date '2026-12-14', date '2026-12-14')::text`)); } return r; };
  const STATE = `select md5(string_agg(t, '|' order by t)) from (
      select 'p' || to_jsonb(x)::text t from clinic_reception.patients x union all select 'i' || to_jsonb(x)::text from clinic_reception.items x
      union all select 'r' || to_jsonb(x)::text from clinic_reception.registers x union all select 's' || to_jsonb(x)::text from clinic_reception.shifts x
      union all select 'v' || (to_jsonb(x) - 'updated_at')::text || (x.updated_at is not null)::text from public.inventory_items x
      union all select 'l' || to_jsonb(x)::text from clinic_reception.locations x union all select 'u' || to_jsonb(x)::text from clinic_reception.suppliers x) z`;
  const mirror = async () => {
    await one('select public.t_reset()::text'); const c0 = Number(await one(`select nextval('public.t_cash')`));
    await db.exec(`select clinic_reception.sync_native_links('${W}')`);
    const cash = Number(await one(`select nextval('public.t_cash')`)) - c0 - 1, st = await one(STATE);
    const x0 = await one(`select string_agg(id::text || ctid::text, ',' order by id) from (select id, ctid from clinic_reception.patients union all select id, ctid from clinic_reception.items
      union all select id, ctid from clinic_reception.registers union all select id, ctid from clinic_reception.shifts) z`);
    await db.exec(`select clinic_reception.sync_native_links('${W}')`);
    const x1 = await one(`select string_agg(id::text || ctid::text, ',' order by id) from (select id, ctid from clinic_reception.patients union all select id, ctid from clinic_reception.items
      union all select id, ctid from clinic_reception.registers union all select id, ctid from clinic_reception.shifts) z`);
    return { cash, st, rewrote: x0 !== x1 };
  };

  const before = { defs: await defs(), scopes: await scopes(), bridge: await bridge(), mirror: await mirror() };
  const allowed = Object.values(before.scopes).reduce((a, s) => a + Object.values(JSON.parse(s).provider_service_scopes).flat().length, 0);
  assert.ok(allowed > 60, 'the generated data allows a fair number of scope rows: ' + allowed);
  assert.equal(before.mirror.cash, 6, 'before: each shift cash computed twice');
  assert.equal(before.mirror.rewrote, true, 'before: a second run rewrites every row');

  // refused when an anchor is not found exactly once — nothing changes
  await db.exec(`create or replace function clinic_reception.sync_native_links(p_workspace uuid) returns void language plpgsql security definer set search_path to 'pg_catalog', 'public' as $f$begin null; end $f$`);
  await assert.rejects(db.exec(MIG), /نقطة التعديل native_mirror/); await db.exec('rollback');
  await db.exec('set check_function_bodies = off;\n' + DEFS.slice(DEFS.indexOf('CREATE OR REPLACE FUNCTION clinic_reception.sync_native_links'), DEFS.indexOf('CREATE OR REPLACE FUNCTION clinic_reception.has_provider_service_scope(')).replace(/;\s*$/, ''));
  assert.deepEqual(await defs(), before.defs, 'a refused run changes nothing');
  assert.equal(await one(`select to_regclass('clinic_reception.speed2_saved_defs') is null`), true);

  await db.exec(MIG);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const after = { scopes: await scopes(), bridge: await bridge(), mirror: await mirror() };
  for (const ws of SW) assert.equal(after.scopes[ws], before.scopes[ws], 'same allowed services for workspace ' + ws);
  assert.deepEqual(after.bridge, before.bridge, 'patients archive link: same list, order and links (with and without access)');
  const b0 = JSON.parse(before.bridge[0]).patients; assert.equal(b0.filter(p => p.archive_patient_id).length, 4, 'with access: the 4 own patients are linked');
  assert.equal(JSON.parse(before.bridge[1]).patients.filter(p => p.archive_patient_id).length, 0, 'without access: none linked');
  assert.equal(after.mirror.st, before.mirror.st, 'mirror: every row ends exactly as before');
  assert.equal(after.mirror.cash, 3, 'after: each shift cash computed once');
  assert.equal(after.mirror.rewrote, false, 'after: a second run writes nothing');
  assert.deepEqual((await db.query(`select name from clinic_reception.speed2_saved_defs order by 1`)).rows.map(r => r.name), ['native_mirror', 'patients_archive_link', 'provider_scopes']);

  await db.exec(RB);
  assert.deepEqual(await defs(), before.defs, 'rollback: bodies byte-identical');
  assert.equal(await one(`select to_regclass('clinic_reception.speed2_saved_defs') is null`), true);
  await assert.rejects(db.exec(RB), /الملف مش متطبّق/); await db.exec('rollback');
  console.log('reception speed round 2: ok (' + allowed + ' allowed scope rows in 40 workspaces)');
})().catch(e => { console.error(e); process.exit(1); });
