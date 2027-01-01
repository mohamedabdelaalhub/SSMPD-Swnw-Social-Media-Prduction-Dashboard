// ci:fast
// 20270103304000 «اللي علينا واللي لينا»: PGlite with the real supplier migrations, the real claim_due and the real claims screen reads. Suppliers' total = the sum of supplier_balance and
// = ages − unlinked + other; claims' total = the claims screen; age from the submission, not submitted apart; written names kept and marked; platforms, desk claims, cancelled claims
// outside; who sees what as on the claims screen; a desk claim counted once with 20261224240000; nothing written; exact rollback; the live dry-run holds the same body.
const { PGlite } = require('@electric-sql/pglite'), assert = require('node:assert/strict');
const F = require('./fixtures/supplier-page.cjs'), O = require('./fixtures/owe-overview.cjs'), { U, S, read } = F, { E } = O;
const M = read('supabase/migrations/20270103304000_owe_overview.sql'), RB = read('supabase/rollbacks/20270103304000_owe_overview.rollback.sql'), L = read('tests/owe-overview-live-rollback.sql');
const cut = (s, a) => s.split('-- >>> ' + a + ' >>>\n')[1].split('-- <<< ' + a + ' <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n' + cut(M, 'body') + '-- <<< body <<<'), 'live body == migration body'); assert.ok(L.includes('-- >>> rollback >>>\n' + cut(RB, 'rollback') + '-- <<< rollback <<<')); assert.ok(/\nrollback;\s*$/.test(L));
(async () => {
  const db = await F.stand(new PGlite(), [O.CLAIMS, read('supabase/migrations/20261224400000_supplier_page.sql')]), C = O.drawnClaims(); await db.exec(F.drawn().sql + C.sql);
  const one = async (s, a) => (await db.query(s, a || [])).rows[0], num = Number;
  const defs = `select md5(string_agg(pg_get_functiondef(p.oid), '' order by p.oid::regprocedure::text)) v from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance','public') and p.prokind = 'f'`, before = (await one(defs)).v;
  { const rows = (await db.exec(L)).find(r => r.fields && r.fields.some(f => f.name === 'chk')).rows; for (const r of rows) assert.equal(r.ok, true, 'live row ' + r.chk + ' — ' + r.detail); assert.equal(rows.length, 12); assert.equal((await one(defs)).v, before); await db.exec(`set request.jwt.claim.sub=''`); }
  await db.exec(M); await assert.rejects(db.exec(M), /سبق تطبيق هذا الملف/); await db.exec('rollback');
  const call = async (who, fn, args, set = '') => { await db.exec(`set t.me='${who}';set t.branch='';set t.other_branch='';${set}set role authenticated`); try { return (await db.query(`select public.${fn} v`, args)).rows[0].v; } finally { await db.exec('reset role;reset t.branch;reset t.other_branch'); } };
  const over = (who, set) => call(who, `clinic_finance_owe('overview')`, [], set), ent = (who, key, set) => call(who, `clinic_finance_owe('entity',$1::jsonb)`, [JSON.stringify({ key })], set);
  const FM = U(2), ACC = U(1), ws = async (who, e = null, set) => { let t = 0; for (const [f, z] of [[720, 361], [360, 0]]) t += num((await call(who, `entity_claims_workspace($1,current_date-${f},current_date-${z},'')`, [e], set)).totals.remaining); return t; };
  let R = await over(FM); const e = k => R.entities.find(x => x.key === k);
  // suppliers
  assert.equal(num(R.owed), 93300); assert.equal(num(R.owed) - num(R.owed_to_us), num((await one('select sum(clinic_finance.supplier_balance(id)) v from public.inventory_suppliers')).v));
  const pos = R.suppliers.filter(s => num(s.balance) >= 0), t = k => pos.reduce((a, s) => a + num(s[k]), 0); assert.deepEqual([t('a30'), t('a45'), t('a99'), t('free'), t('other')], [57300, 14000, 27000, 5000, 0]); assert.equal(t('a30') + t('a45') + t('a99') - t('free') + t('other'), num(R.owed));
  assert.deepEqual(R.platforms.map(p => num(p.balance)), [7800]);
  // claims
  assert.equal(num(R.claims), 62400 + 21700 + 16500 + 8200 + 1500); assert.equal(num(R.claims) - 1500, await ws(FM), 'the figure of the claims screen, plus the claim it cannot list'); for (const k of Object.values(E)) assert.equal(num(e(k).total), await ws(FM, k));
  const w = e(E.waha); assert.deepEqual(['a30', 'a45', 'a99', 'wait', 'w30', 'late', 'late_days', 'loose'].map(k => num(w[k])), [0, 14400, 30000, 18000, 18000, 30000, 12, 18000]);
  assert.deepEqual([num(e(E.naqaba).returned), num(e(E.naqaba).a45), num(e(E.naqaba).a30)], [12000, 12000, 9700]); assert.deepEqual([num(e(E.riyada).approved), num(e(E.riyada).wait), num(e(E.riyada).a30)], [16500, 16500, 0], 'approved is not submitted');
  for (const x of R.entities) { assert.equal(num(x.a30) + num(x.a45) + num(x.a99) + num(x.wait), num(x.total)); assert.equal(num(x.w30) + num(x.w45) + num(x.w99), num(x.wait)); }
  const old = e('name:شركة قديمة'); assert.deepEqual([old.linked, old.name, num(old.w99)], [false, 'شركة قديمة', 1500], 'kept under the written name');
  assert.deepEqual(R.desk.map(d => [d.key, num(d.amount), d.oldest]), [[E.waha, 2600, 8], ['name:جهة في الاستقبال', 800, 33]], 'practice never shows'); assert.equal(num(R.gone), 0);
  // a written name equal to an entity's is still not matched; a contract is
  await db.exec(O.claim(700, { insurer: 'الواحة للتأمين', day: 3 }).sql + `insert into public.contracting_entity_contracts(id,entity_id) values('${U(870)}','${E.nakheel}');` + O.claim(300, { insurer: 'x', day: 3, contract: U(870) }).sql + O.claim(50, { entity: E.waha, day: 3, voided: true }).sql + O.claim(60, { entity: E.waha, day: 3, cancelled: true }).sql);
  R = await over(FM); assert.equal(num(e('name:الواحة للتأمين').total), 700); assert.equal(num(e(E.waha).total), 62400); assert.equal(num(e(E.nakheel).total), 8500); assert.equal(num(R.gone), 110, 'cancelled and voided are said, outside');
  // the entity page
  let p = await ent(FM, E.waha); assert.deepEqual([num(p.total), num(p.late), p.name], [62400, 30000, 'الواحة للتأمين']);
  assert.deepEqual(p.batches.map(b => [b.reference, b.age, b.late, num(b.claimed), num(b.collected), num(b.cut), num(b.left)]), [['CLM-1021', 57, 12, 42000, 10850, 1150, 30000], ['CLM-1047', 39, 0, 14400, 0, 0, 14400]]);
  assert.deepEqual([p.loose.count, num(p.loose.amount), p.loose.rows.length], [11, 18000, 11]); assert.deepEqual(p.money.map(x => [num(x.amount), x.for]), [[10850, 'CLM-1021']]); assert.deepEqual(p.cuts.map(x => [num(x.amount), x.reason]), [[1150, 'خدمة من غير موافقة']]); assert.equal(p.followup.note, 'قالوا التحويل الأسبوع الجاي');
  assert.deepEqual(p.targets.slice(0, 2).map(x => [x.id, x.label, num(x.left)]), [[C.c.oct.id, 'CLM-1021', 30000], [p.targets[1].id, 'CLM-1047', 14400]]); assert.equal(p.targets.length, 13); assert.equal(num(p.desk.amount), 2600);
  p = await ent(FM, 'name:شركة قديمة'); assert.deepEqual([p.linked, p.entity_id, p.loose.rows.length], [false, null, 1]); p = await ent(FM, 'name:جهة في الاستقبال'); assert.deepEqual([num(p.total), num(p.desk.amount)], [0, 800]); await assert.rejects(ent(FM, 'name:مفيش'), /غير موجودة/);
  // who: a non-reviewer sees the claims he entered, as on the claims screen; branches; no finance view
  R = await over(ACC); assert.equal(R.own_only, true); assert.equal(num(R.claims), 0); assert.equal(num(R.claims), await ws(ACC)); assert.equal(num(R.owed), 93300); await assert.rejects(ent(ACC, 'name:شركة قديمة'), /غير موجودة/);
  await db.exec(O.claim(40, { entity: E.waha, day: 1, by: ACC, branch: U(91) }).sql); R = await over(ACC, `set t.branch='${U(91)}';`); assert.equal(num(R.claims), 40);
  R = await over(FM, `set t.branch='${U(91)}';set t.other_branch='1';`); assert.deepEqual([num(R.claims), R.suppliers.length, R.suppliers_seen, R.desk.length, R.platforms.length], [40, 0, false, 0, 0], 'the other branch sees its own only');
  // nothing picked: the main branch only, and the other branch is named, not added
  R = await over(FM); assert.deepEqual([num(e(E.waha).total), R.elsewhere], [62400, ['فرع آخر تجربة']]); R = await over(FM, `set t.branch='${U(91)}';`); assert.deepEqual(R.elsewhere, []);
  for (const who of [U(3), U(4)]) { await assert.rejects(over(who), /ليس لديك صلاحية/); await assert.rejects(ent(who, E.waha), /ليس لديك صلاحية/); }
  // with 20261224240000 a desk claim gets its row on the claims screen: it moves, it is not counted twice
  await db.exec(`begin;alter table clinic_finance.insurance_claims add column desk_claim_id uuid;alter table clinic_finance.insurance_claims alter column invoice_id drop not null;insert into clinic_finance.insurance_claims(desk_claim_id,reference,insurer,amount,created_by) values('${U(888)}','RX-1','جهة',2600,'${FM}');`);
  R = await over(FM); assert.deepEqual([num(e(E.waha).total), num(e(E.waha).w30), R.desk.length], [62400 + 2600, 18000 + 2600, 1]); await db.exec('rollback');
  assert.equal((await one(`select bool_or(has_function_privilege(r,f,'execute')) v from unnest(array['anon','authenticated']) r,unnest(array['clinic_finance.owe_overview()','clinic_finance.owe_entity(text)','clinic_finance.owe_claim_rows(uuid[])','clinic_finance.owe_desk_rows(uuid[])','clinic_finance.owe_branches()']) f`)).v, false); assert.equal((await one(`select has_function_privilege('anon','public.clinic_finance_owe(text,jsonb)','execute') v`)).v, false);
  assert.equal((await one('select count(*)::int n from clinic_finance.audit')).n, 0); await assert.rejects(db.exec(read('supabase/rollbacks/20261224400000_supplier_page.rollback.sql')), /ارجع عن/); await db.exec('rollback');
  await db.exec(RB); assert.equal((await one(defs)).v, before, 'exact rollback');
  console.log('owe-overview-sql: PASS'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
