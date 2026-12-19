// PGlite check for the 2026-12-19 price-list ops files (no live database, no patient data):
//   docs/ops/2026-12-19-new-year-offer-list.sql (+ -live-rollback.sql)
//   docs/ops/2026-12-19-center-list-2027.sql (+ -live-rollback.sql)
//   docs/ops/2026-12-19-center-list-2027-price-sheet-TEMPLATE.sql
// The clinic_prices schema, RPC chain, triggers and resolve() are built from the REAL migration files (statements split and run
// as written; only statements that need other modules — reception sync, contract activation, data backfills — are skipped).
// Tables outside clinic_prices (admins, pricing_services, contracts) are minimal stubs with the columns those statements use.
// Run: node docs/ops/2026-12-19-price-lists.pglite.mjs
import { PGlite } from '@electric-sql/pglite';
import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');

function split(sql) {
  const out = []; let cur = '', i = 0; const n = sql.length;
  while (i < n) {
    const c = sql[i];
    if (c === '-' && sql[i + 1] === '-') { const j = sql.indexOf('\n', i); const e = j < 0 ? n : j; cur += sql.slice(i, e); i = e; continue; }
    if (c === "'") { let j = i + 1; while (j < n) { if (sql[j] === "'") { if (sql[j + 1] === "'") { j += 2; continue; } break; } j++; } cur += sql.slice(i, j + 1); i = j + 1; continue; }
    if (c === '$') { const m = sql.slice(i).match(/^\$[A-Za-z_]*\$/); if (m) { const j = sql.indexOf(m[0], i + m[0].length); cur += sql.slice(i, j + m[0].length); i = j + m[0].length; continue; } }
    if (c === ';') { out.push(cur.trim()); cur = ''; i++; continue; }
    cur += c; i++;
  }
  if (cur.trim()) out.push(cur.trim());
  return out.filter((s) => s.replace(/--[^\n]*/g, '').trim());
}
const bare = (s) => s.replace(/--[^\n]*/g, '').trim();

// migration → statements to skip (regex on the statement text)
const MIGRATIONS = [
  ['20261024162707_price_lists_workspace.sql', []],
  ['20261024183344_contract_price_imports_and_service_identity.sql', []],
  ['20261028204901_service_mapping_review.sql', [/item_mapping_command|price_service_mapping|function clinic_prices\.resolve\(|revoke all on function clinic_prices\.item_mapping/i]],
  ['20261028215551_shared_price_references_and_list_permissions.sql', [/price_master_command|item_mapping_command|price_service_mapping/, /clinic_reception\./, /^(update|insert into) clinic_prices\.(lists|aliases)/i, /^update public\.contracting_entity_contracts/i]],
  ['20261028233357_price_section_edit_and_delete.sql', []],
  ['20261028233420_price_clone_preflight_permissions.sql', []],
  ['20261123080000_contract_activation_optional_docs.sql', [/guard_contract_activation_role|contract_activation_role_guard|contracting_contract_activate/]],
  ['20261123160000_offer_price_lists.sql', []],
  ['20261123190000_offer_no_stacking.sql', []],
  ['20261126140000_resolve_center_list_no_contract.sql', []],
];

const STUBS = `
create role anon; create role authenticated; create role service_role;
create schema auth;
create function auth.uid() returns uuid language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), (nullif(current_setting('request.jwt.claims', true), '')::jsonb)->>'sub')::uuid $$;
create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid, name text, email text, role text not null, active boolean not null default true,
  has_price_lists_access boolean not null default false, created_at timestamptz not null default now());
create table public.admin_extra_roles(admin_id uuid references public.admins(id), role text);
create function public.my_admin_id() returns uuid language sql security definer stable set search_path = public as $$
  select id from public.admins where user_id = auth.uid() and active limit 1 $$;
create function public.has_role(p_role text) returns boolean language sql security definer stable set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid() and active and role = p_role)
      or exists (select 1 from public.admin_extra_roles r join public.admins a on a.id = r.admin_id where a.user_id = auth.uid() and a.active and r.role = p_role) $$;
create function public.is_super() returns boolean language sql security definer stable set search_path = public as $$ select public.has_role('super_admin') $$;
create table public.pricing_supplies(id uuid primary key default gen_random_uuid(), name text, package_price numeric, units_per_package numeric, active boolean default true);
create schema clinic_reception;
create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(), name text not null, mode text not null, training boolean not null default false, branch_id uuid);
create table clinic_reception.services(id uuid primary key default gen_random_uuid(), workspace_id uuid not null references clinic_reception.workspaces(id), code text, name text,
  version int not null default 1, department text, price numeric, active boolean not null default true, pricing_service_id uuid, pricing_evidence jsonb not null default '{}');
create table public.pricing_services(id uuid primary key default gen_random_uuid(), name text not null, base_price numeric not null default 0,
  supplies_used jsonb not null default '[]', profit_margin_percent numeric not null default 0, category text, active boolean not null default true,
  created_by uuid references public.admins(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  booking_enabled boolean not null default false, booking_code text, booking_department text, booking_minutes integer);
create table public.contracting_entities(id uuid primary key default gen_random_uuid(), name text, category text);
create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(), entity_id uuid references public.contracting_entities(id),
  contract_number text, start_date date, end_date date, status text, booking_service_ids uuid[] not null default '{}', discount_percent numeric default 0,
  booking_billing_kind text, booking_coverage numeric);
`;

const OWNER = '11111111-1111-4111-8111-111111111111', OWNER_USER = '22222222-2222-4222-8222-222222222222';
const OTHER = '33333333-3333-4333-8333-333333333333';
const V4 = 'eac3d9d1-0000-4000-8000-000000000004';
const NAME = 'قائمة أسعار سونو / دار النقاهة';
// [code, name, category, booking_department, v4 price, item discount %, active]
const SERVICES = [
  ['0000001', 'كشف أسنان', 'الأسنان', 'الأسنان', 400, 0, true],
  ['0000002', 'خلع بسيط', 'الاسنان', 'الأسنان', 10, 0, true],             // 7.5 → 10 = not cheaper → skipped
  ['0000003', 'تقويم معدني', 'تقويم الأسنان', 'الأسنان', 3000, 0, true],
  ['0000004', 'جراحة الفم — خلع ضرس عقل', 'الأسنان', 'الأسنان', 1500, 0, true], // dental: NAME rule off (owner 2026-12-19) → IN 1500×0.75=1125
  ['0000005', 'كشف أطفال', 'الأطفال', 'الأطفال', 300, 0, true],
  ['0000006', 'أشعة عادية صغيرة', 'الاشعة', 'الأشعة', 3, 0, true],          // 1.5 → 0 → skipped
  ['0000007', 'صورة دم', 'التحاليل', 'التحاليل', 120, 0, true],
  ['0000008', 'سكر صائم', 'التحاليل', 'التحاليل', 85, 0, true],             // 42.5 → 45
  ['0000009', 'تحليل قديم', 'التحاليل', 'التحاليل', 90, 0, false],         // inactive → skipped
  ['0000010', 'فيتامين د', 'باقي التحاليل', 'التحاليل', 700, 10, true],     // item discount → skipped
  ['0000011', 'متابعة حمل', 'النساء والتوليد', 'النسا والتوليد', 500, 0, true],
  ['0000012', 'كشف باطنة', 'خدمات الكشف', 'الباطنة', 250, 0, true],
  ['0000013', 'كشف طوارئ', 'خدمات الكشف', 'الطوارئ', 350, 0, true],         // link + name → OUT
  ['0000014', 'كشف جراحة عامة', 'خدمات الكشف', 'الجراحة', 300, 0, true],    // link + name → OUT
  ['0000015', 'استشارة أورام', 'خدمات الكشف', 'الكيماوي', 400, 0, true],    // link only → OUT
  ['0000016', 'زيارة تمريض منزلي', 'خدمات الكشف', 'خدمات الكشف', 450, 0, true], // name only → OUT
  ['0000017', 'كشف عظام', 'خدمات الكشف', 'العظام', 200, 0, true],           // on an active overlapping offer → skipped
  ['0000018', 'كشف مخ وأعصاب', 'المخ والأعصاب', 'المخ والأعصاب', 350, 0, true],
  ['0000019', 'جلسة علاج طبيعي', 'العلاج الطبيعي', 'العلاج الطبيعي', 200, 0, true],
  ['0000020', 'تقرير طبي مع كشف', 'التقارير الطبية', 'التقارير الطبية', 150, 0, true], // OUT department
  ['0000021', 'خياطة جرح', 'الطوارئ', 'الطوارئ', 250, 0, true],            // OUT department
  ['0000022', 'نبضة كانديلا', 'الجلدية والتجميل', 'الجلدية والتجميل', 1, 0, true], // OUT (derm)
  ['0000023', 'نحت بطن', 'نحت وتنسيق القوام', 'نحت وتنسيق القوام', 5000, 0, true],
  ['0000024', 'علبة شاش', 'الصيدلية', 'الصيدلية', 100, 0, true],            // «وغيرها»
  ['0000025', 'جلسة تخاطب', 'النفسية والتخاطب', 'النفسية والتخاطب', 400, 0, true],
  ['0000026', 'كشف مسالك', 'المسالك', 'المسالك', 300, 0, true],
];
// expected offer price per code (include only)
const EXPECT_A = { '0000001': 300, '0000003': 2250, '0000004': 1125, '0000005': 150, '0000007': 60, '0000008': 45, '0000011': 250, '0000012': 125,
  '0000018': 175, '0000019': 100, '0000025': 200, '0000026': 150,
  '0000030': 150, '0000032': 110, '0000036': 390 }; // last three: no v4 line (pricing model)

const db = new PGlite();
const q = async (sql, params) => (await db.query(sql, params)).rows;
async function run(file, { expectError } = {}) {
  try {
    const res = await db.exec(file);
    if (expectError) throw new Error('expected an error: ' + expectError);
    return res;
  } catch (e) {
    await db.exec('rollback').catch(() => {});
    if (expectError && String(e.message).includes(expectError)) return null;
    throw e;
  }
}
const part = (res, name) => res.filter((r) => r.rows.length && r.rows[0].part === name).flatMap((r) => r.rows);
const undoOf = (sql) => sql.slice(sql.indexOf('-- ===================== UNDO')).split('\n').filter((l) => l.startsWith('-- ') && !l.startsWith('-- =====') && !/^-- (The|Restores|The screen)/.test(l)).map((l) => l.slice(3)).join('\n');

// ---------- build ----------
await db.exec(STUBS);
for (const [file, skip] of MIGRATIONS) {
  for (const st of split(read('supabase/migrations/' + file))) {
    const b = bare(st);
    if (/^(begin|commit|notify)\b/i.test(b) || skip.some((r) => r.test(b))) continue;
    try { await db.exec(st); } catch (e) { throw new Error(`${file}: ${e.message}\n${b.slice(0, 200)}`); }
  }
}
// sanity: the live chain exists
for (const f of ['public.price_lists_command(text,jsonb)', 'clinic_prices.price_lists_command_before_approver(text,jsonb)', 'clinic_prices.list_command_previous(text,jsonb)',
  'clinic_prices.command_v1(text,jsonb)', 'clinic_prices.decide_list(uuid,text,text)', 'clinic_prices.resolve(uuid,numeric,date,uuid)',
  'clinic_prices.resolve_before_offer(uuid,numeric,date,uuid)', 'public.price_import_command(text,jsonb)'])
  assert.ok((await q(`select to_regprocedure($1) is not null as ok`, [f]))[0].ok, f);
assert.match((await q(`select prosrc from pg_proc where oid = 'clinic_prices.resolve_before_offer(uuid,numeric,date,uuid)'::regprocedure`))[0].prosrc, /contract_id is null and deleted_at is null and status='active'.*order by valid_from desc/);

// ---------- seed ----------
await db.exec(`insert into public.admins(id, user_id, name, role) values ('${OWNER}', '${OWNER_USER}', 'محمد عبدالعال', 'super_admin'),
  ('${OTHER}', gen_random_uuid(), 'مراجع الأسعار', 'financial_manager');`);
const ids = {};
for (const [code, name, cat, bd, price, , active] of SERVICES) {
  ids[code] = (await q(`insert into public.pricing_services(name, category, booking_department, booking_code, base_price, active, booking_enabled)
    values ($1, $2, $3, $4, $5, $6, true) returning id`, [name, cat, bd, code, price, active]))[0].id;
}
// ---- services with NO v4 line (priced by the pricing model; today's price = the Sono live reception row) ----
const WS = (await q(`insert into clinic_reception.workspaces(name, mode, branch_id) values ('سونو', 'live', '00000000-0000-4000-8000-000000000002') returning id`))[0].id;
const ZM = (await q(`insert into clinic_reception.workspaces(name, mode, branch_id) values ('زمزم', 'live', 'b0000000-0000-4000-8000-000000000002') returning id`))[0].id;
await q(`insert into clinic_reception.workspaces(name, mode, training) values ('تدريب', 'live', true)`);
const sup = (await q(`insert into public.pricing_supplies(name, package_price, units_per_package) values ('مادة حشو', 100, 10) returning id`))[0].id;
// [code, name, category, booking_department, base, margin %, supplies, sono reception price (null = no row), evidence source, extra rows]
const MODEL = [
  ['0000030', 'كشف قلب', 'خدمات الكشف', 'القلب', 300, 0, [], 300, 'price_list', 0],                 // IN → 150
  ['0000031', 'كشف طوارئ ليلي', 'خدمات الكشف', 'الطوارئ', 400, 0, [], 400, 'price_list', 0],          // specialty OUT
  ['0000032', 'كشف تغذية', 'التغذية والتخسيس', 'التغذية', 200, 10, [], 220, 'existing', 0],          // 220 → 110
  ['0000033', 'جلسة موجات تصادمية', 'العلاج الطبيعي', 'العلاج الطبيعي', 500, 0, [], 550, 'price_list', 0], // price_mismatch
  ['0000034', 'رسم مخ', 'المخ والأعصاب', 'المخ والأعصاب', 600, 0, [], null, null, 0],              // no reception row
  ['0000035', 'سونار بطن', 'الاشعة', 'الأشعة', 400, 0, [], 200, 'offer', 0],                        // offer evidence
  ['0000036', 'حشو عصب', 'الأسنان', 'الأسنان', 500, 0, [{ supply_id: sup, quantity: 2 }], 520, 'price_list', 0], // 520 → 390
  ['0000037', 'كشف أطفال متابعة', 'الأطفال', 'الأطفال', 200, 0, [], 200, 'price_list', 1],          // two active rows
  ['0000038', 'علبة قطن', 'الصيدلية', 'الصيدلية', 50, 0, [], 50, 'price_list', 0],                  // «وغيرها» non-v4: ignored
];
for (const [code, name, cat, bd, base, margin, supplies, rp, ev, extraRows] of MODEL) {
  ids[code] = (await q(`insert into public.pricing_services(name, category, booking_department, booking_code, base_price, profit_margin_percent, supplies_used, booking_enabled)
    values ($1, $2, $3, $4, $5, $6, $7::jsonb, true) returning id`, [name, cat, bd, code, base, margin, JSON.stringify(supplies)]))[0].id;
  if (rp != null) for (let k = 0; k <= extraRows; k++)
    await q(`insert into clinic_reception.services(workspace_id, code, name, price, pricing_service_id, pricing_evidence) values ($1, $2, $3, $4, $5, $6::jsonb)`,
      [WS, code, name, rp, ids[code], JSON.stringify({ source: ev, price: rp })]);
  await q(`insert into clinic_reception.services(workspace_id, code, name, price, pricing_service_id, pricing_evidence) values ($1, $2, $3, 999, $4, '{"source":"existing"}')`, [ZM, code, name, ids[code]]);
}
await q(`insert into clinic_reception.services(workspace_id, code, name, price, pricing_service_id, active) values ($1, '0000030', 'كشف قلب', 1, $2, false)`, [WS, ids['0000030']]); // inactive old version ignored
await db.exec(`
insert into clinic_prices.lists(id, name, version, mode, fallback, valid_from, valid_to, status, created_by, reviewed_by, list_kind, issue_year, application_year, notes)
 values ('${V4}', '${NAME}', 4, 'fixed', 'base', '2026-06-01', '2026-12-31', 'active', '${OWNER}', '${OTHER}', 'center', 2026, 2026, 'شروط سونو'),
        (gen_random_uuid(), '${NAME}', 3, 'fixed', 'base', '2026-01-01', '2026-05-31', 'retired', '${OWNER}', '${OTHER}', 'center', 2026, 2026, ''),
        (gen_random_uuid(), 'قائمة أسعار زمزم', 1, 'fixed', 'base', '2026-12-01', '2026-12-31', 'draft', '${OWNER}', null, 'center', 2026, 2026, '');
insert into clinic_prices.sections(list_id, name) values ('${V4}', 'عام');`);
const sec = (await q(`select id from clinic_prices.sections where list_id = $1`, [V4]))[0].id;
for (const [code, , , , price, disc] of SERVICES)
  await q(`insert into clinic_prices.items(list_id, service_id, fixed_price, discount_percent, section_id, external_code, notes) values ($1, $2, $3, $4, $5, $6, 'v4')`,
    [V4, ids[code], price, disc, sec, code]);
// active Candela-style offers: Dec 2026 (overlaps the new-year offer; prices 0000017 and the pulse) and Feb 2027
for (const [nm, from, to] of [['عرض نبضات كانديلا 2026-12', '2026-12-01', '2026-12-31'], ['عرض نبضات كانديلا 2027-02', '2027-02-01', '2027-02-28']]) {
  const o = (await q(`insert into clinic_prices.lists(name, version, mode, fallback, valid_from, valid_to, status, created_by, reviewed_by, list_kind)
    values ($1, 1, 'fixed', 'base', $2, $3, 'active', $4, $4, 'offer') returning id`, [nm, from, to, OWNER]))[0].id;
  await q(`insert into clinic_prices.items(list_id, service_id, fixed_price) values ($1, $2, 0.5), ($1, $3, 150)`, [o, ids['0000022'], ids['0000017']]);
}
const v4Items = SERVICES.length;
const snapshot = async () => (await q(`select md5(string_agg(to_jsonb(l)::text || coalesce((select string_agg(to_jsonb(i)::text, '|' order by i.service_id) from clinic_prices.items i where i.list_id = l.id), ''), '#' order by l.id)) as m from clinic_prices.lists l`))[0].m;

const A = read('docs/ops/2026-12-19-new-year-offer-list.sql'), Adry = read('docs/ops/2026-12-19-new-year-offer-list-live-rollback.sql');
const C = read('docs/ops/2026-12-19-center-list-2027.sql'), Cdry = read('docs/ops/2026-12-19-center-list-2027-live-rollback.sql');
const T = read('docs/ops/2026-12-19-center-list-2027-price-sheet-TEMPLATE.sql');
assert.ok(Adry.includes(A.slice(0, A.indexOf('\ncommit;\n\n-- ===================== UNDO'))), 'A dry-run body = apply body');
assert.ok(Cdry.includes(C.slice(0, C.indexOf('\ncommit;\n\n-- ===================== UNDO'))), 'C dry-run body = apply body');

// ---------- A dry-run ----------
let before = await snapshot();
let res = await run(Adry);
const chk = part(res, 'CHECK')[0];
console.log('A dry-run CHECK', chk);
assert.equal(chk.approved_in_simulation, true); assert.equal(chk.list_ok, true);
assert.equal(Number(chk.items), Object.keys(EXPECT_A).length); assert.equal(Number(chk.expected_items), Object.keys(EXPECT_A).length);
for (const k of ['price_rule_mismatches', 'below5_or_not_cheaper', 'overlap_other_active_offers', 'resolve_not_offer_on_12_20', 'still_offer_on_01_16']) assert.equal(Number(chk[k]), 0, k);
assert.equal(chk.v4_unchanged, true);
assert.equal(Number(chk.model_items), 3); assert.equal(Number(chk.model_not_today_price_on_01_16), 0);
console.log('A P2 by department'); console.table(part(res, 'P2 by department').map(({ part: _, ...r }) => r));
const p3 = part(res, 'P3 other departments (not in offer)'); assert.deepEqual(p3.map((r) => r.department), ['الصيدلية']);
const p4 = part(res, 'P4 on another active offer'); assert.deepEqual(p4.map((r) => r.booking_code), ['0000017']);
const p5 = Object.fromEntries(part(res, 'P5 skipped').map((r) => [r.booking_code, r.decision]));
for (const k of ['0000033', '0000034', '0000035', '0000037']) delete p5[k];
assert.deepEqual(p5, { '0000002': 'skip_no_discount_after_rounding', '0000006': 'skip_rounds_to_zero', '0000009': 'skip_inactive', '0000010': 'skip_not_plain_fixed' });
const p8 = part(res, 'P8 خدمات الكشف'); console.log('A P8 خدمات الكشف'); console.table(p8.map(({ part: _, ...r }) => r));
assert.deepEqual(Object.fromEntries(p8.map((r) => [r.code, r.in_out + '/' + r.source])), { '0000012': 'IN/v4', '0000013': 'OUT/v4', '0000014': 'OUT/v4', '0000015': 'OUT/v4',
  '0000016': 'OUT/v4', '0000017': 'OUT/v4', '0000030': 'IN/model', '0000031': 'OUT/model' });
assert.match(p8.find((r) => r.code === '0000031').specialty_reason, /link: booking_department «الطوارئ» \+ name: «طوارئ»/);
const p10 = part(res, 'P10 non-v4 (model) lines'); console.log('A P10'); console.table(p10.map(({ part: _, ...r }) => r));
assert.deepEqual(Object.fromEntries(p10.map((r) => [r.code, r.decision])), { '0000030': 'include', '0000031': 'skip_specialty_out', '0000032': 'include',
  '0000033': 'skip_price_mismatch', '0000034': 'skip_no_reception_row', '0000035': 'skip_offer_or_contract_evidence', '0000036': 'include', '0000037': 'skip_many_reception_rows' });
assert.equal(Number(p10.find((r) => r.code === '0000036').model_price), 520);
assert.match(p8.find((r) => r.code === '0000015').specialty_reason, /^link: booking_department «الكيماوي»$/);
assert.match(p8.find((r) => r.code === '0000016').specialty_reason, /^name: «تمريض»$/);
const p9 = part(res, 'P9 specialty OUT (other departments)'); console.log('A P9'); console.table(p9.map(({ part: _, ...r }) => r));
assert.deepEqual(p9.map((r) => [r.code, r.name_only]), []);  // owner 2026-12-19: dental «جراح» lines are IN
assert.deepEqual(part(res, 'P0 live workspaces').filter((r) => r.used_as_sono).map((r) => r.name), ['سونو']);
console.log('A P11'); console.table(part(res, 'P11 totals by source').map(({ part: _, ...r }) => r));
assert.equal(await snapshot(), before, 'A dry-run left no trace');

// ---------- C dry-run ----------
res = await run(Cdry);
const c = part(res, 'CHECK')[0];
console.log('C dry-run CHECK', c);
assert.equal(c.approved_in_simulation, true); assert.equal(Number(c.v4_items), v4Items); assert.equal(Number(c.copy_items), v4Items);
for (const k of ['v4_minus_copy', 'copy_minus_v4', 'not_new_list_on_2027_01_01', 'not_v4_on_2026_12_31', 'offer_not_offer']) assert.equal(Number(c[k]), 0, k);
assert.equal(Number(c.offer_days_checked), 2); assert.equal(c.v4_unchanged, true);
console.log('C C1 lists'); console.table(part(res, 'C1 lists').map(({ part: _, ...r }) => r));
assert.equal(part(res, 'C2 scope columns on lists').length, 0);
assert.deepEqual(part(res, 'C1 lists').filter((r) => r.named_zamzam).map((r) => r.name), ['قائمة أسعار زمزم']);
assert.equal(await snapshot(), before, 'C dry-run left no trace');

// ---------- A apply, re-run stops ----------
res = await run(A);
const r1 = part(res, 'R1 created')[0];
assert.equal(r1.status, 'draft'); assert.equal(r1.list_kind, 'offer'); assert.equal(r1.created_by, 'محمد عبدالعال'); assert.equal(r1.version, 1);
const got = Object.fromEntries((await q(`select s.booking_code, i.fixed_price::numeric as p from clinic_prices.items i join clinic_prices.lists l on l.id = i.list_id
  join public.pricing_services s on s.id = i.service_id where l.name = 'عرض خصومات رأس السنة' and l.deleted_at is null`)).map((r) => [r.booking_code, Number(r.p)]));
assert.deepEqual(got, EXPECT_A);
assert.equal((await q(`select count(*)::int n from clinic_prices.audit where action = 'save' and actor_id = $1`, [OWNER]))[0].n, 1);
await run(A, { expectError: 'already exists' });
// ---------- C apply, re-run stops ----------
res = await run(C);
const c1 = part(res, 'R1 created')[0];
assert.equal(c1.status, 'draft'); assert.equal(c1.version, 5); assert.equal(Number(c1.items), v4Items); assert.equal(Number(c1.sections), 1);
assert.equal(String(c1.valid_from instanceof Date ? c1.valid_from.toISOString().slice(0, 10) : c1.valid_from), '2027-01-01');
assert.equal(c1.issue_year, 2027);
assert.equal((await q(`select count(*)::int n from ((select service_id, fixed_price, discount_percent, discount_amount, notes, external_code from clinic_prices.items where list_id = $1)
  except (select service_id, fixed_price, discount_percent, discount_amount, notes, external_code from clinic_prices.items where list_id = $2)) x`, [V4, c1.id]))[0].n, 0);
assert.equal((await q(`select status from clinic_prices.lists where id = $1`, [V4]))[0].status, 'active');
await run(C, { expectError: 'newer version' });

// ---------- price-sheet template on the 2027 draft (+ its undo) ----------
const filled = T.replace(`  ('__EXAMPLE__', 0::numeric)   -- ← replace this line with the sheet rows, one per line: ('0001234', 450),`,
  `  ('__EXAMPLE__', 0::numeric), ('0000001', 450), ('0000007', 130), ('0000024', 100)`);
await run(T, { expectError: 'the sheet is empty' });
res = await run(filled);
assert.deepEqual(part(res, 'S2 result')[0], { part: 'S2 result', now_at_sheet_price: 3, sheet_lines: 3 });
const p27 = async (code) => Number((await q(`select i.fixed_price from clinic_prices.items i join public.pricing_services s on s.id = i.service_id where i.list_id = $1 and s.booking_code = $2`, [c1.id, code]))[0].fixed_price);
assert.equal(await p27('0000001'), 450); assert.equal(await p27('0000007'), 130); assert.equal(await p27('0000005'), 300);
assert.equal(Number((await q(`select fixed_price from clinic_prices.items where list_id = $1 and service_id = $2`, [V4, ids['0000001']]))[0].fixed_price), 400, 'v4 untouched');
await run(undoOf(T));
assert.equal(await p27('0000001'), 400); assert.equal(await p27('0000007'), 120);
// the screen path on the same draft: price_import_command accepts the draft (batch 'update' + apply_batch by service_id)
await db.exec(`select set_config('request.jwt.claims', '{"sub":"${OWNER_USER}","role":"authenticated"}', false)`);
const rev = (await q(`select revision from clinic_prices.lists where id = $1`, [c1.id]))[0].revision;
const sec27 = (await q(`select id from clinic_prices.sections where list_id = $1`, [c1.id]))[0].id;
const bid = (await q(`select public.price_import_command('batch', $1::jsonb) as id`, [JSON.stringify({ list_id: c1.id, list_revision: rev, section_id: sec27, operation: 'update',
  filename: 'prices-2027.xlsx', checksum: 'x1', rows: [{ service_id: ids['0000005'], confirmed: true, price: 333, code: '0000005', name: 'كشف أطفال', sheet: 'S', row: 2 }] })]))[0].id;
const rev2 = (await q(`select revision from clinic_prices.lists where id = $1`, [c1.id]))[0].revision;
await q(`select public.price_import_command('apply_batch', $1::jsonb)`, [JSON.stringify({ list_id: c1.id, list_revision: rev2, id: bid, revision: 1 })]);
assert.equal(await p27('0000005'), 333, 'screen import updates the draft');
await db.exec(`select set_config('request.jwt.claims', '', false)`);

// ---------- UNDO A and C (soft delete through the screen RPC) ----------
await run(undoOf(A)); await run(undoOf(C));
assert.equal((await q(`select count(*)::int n from clinic_prices.lists where (name = 'عرض خصومات رأس السنة' or valid_from = '2027-01-01') and deleted_at is null`))[0].n, 0);
assert.equal((await q(`select status from clinic_prices.lists where id = $1`, [V4]))[0].status, 'active');
// after UNDO both files run again (next free version numbers)
res = await run(A); assert.equal(part(res, 'R1 created')[0].version, 2);
res = await run(C); assert.equal(part(res, 'R1 created')[0].version, 6);
console.log('OK — 2026-12-19 price-list ops files pass on PGlite');
