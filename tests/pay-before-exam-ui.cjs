// ci:fast
// «السداد قبل الفحص» (20270103500000, owner 2026-12-29) in Chromium at 1280 / 390 / 360, invented people and amounts:
//   reception — the REAL screen on the REAL server functions (PGlite), live workspace, signed in as reception: setting off → as before; on → the line and «تحصيل» in the
//     visit window with this service's price only, «تنفيذ» refused opens the window, paid → «تنفيذ» is back and goes through;
//     reception alone records «حالة طارئة» with the doctor's name; the service then goes through;
//   nurse / head nurse — step 3 of «تشغيل اليوم» and doctor — the patient sheet: the state only, no button; owner — the setting; manager — the list.
// Each runs once as سونو (blue) and once as زمزم (teal): the branch of the screen is in its title, the other one is nowhere on it. «كل الفروع»: choose a branch first.
// Nobody without money rights sees an amount. → on the right, ✕ on the left, no sideways scroll, buttons 44 high. SHOTS=<folder> writes the pictures.
const { chromium } = require('./helpers/page-playwright.cjs'), { openBooking } = require('./helpers/booking-wizard-harness.cjs'), PF = require('./helpers/pay-first-db.cjs');
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), root = path.join(__dirname, '..'), SHOTS = process.env.SHOTS, WIDTHS = (process.env.WIDTHS || '1280,390,360').split(',').map(Number);
const CSS = [...fs.readFileSync(path.join(root, 'index.html'), 'utf8').matchAll(/href="assets\/css\/([\w-]+)\.css/g)].map(x => x[1]).filter(c => fs.existsSync(path.join(root, 'assets/css', c + '.css')));
const TYPE = { '.js': 'text/javascript', '.css': 'text/css', '.woff2': 'font/woff2' };

const ENT = { swnw: { id: PF.HOME, name: 'سونو حدائق الأهرام' }, zamzam: { id: PF.ZAM, name: 'زمزم' } }, LIST = [{ id: PF.HOME, name_ar: ENT.swnw.name, is_default: true }, { id: PF.ZAM, name_ar: ENT.zamzam.name }];
// the branch picked at the top of the page, as branch-selector.js answers, and the look branch-scope.js gives it
async function atBranch(page, ent, base) { await page.evaluate(([l, id]) => { const c = { can_switch: true, active_branch_id: id, branches: l }; window.SSMPDBranches = { load: () => Promise.resolve(c), context: () => c }; if (window.SSMPDReception) window.SSMPDReception.render.__branchScope = true; }, [LIST, ent ? ENT[ent].id : null]); await page.addScriptTag({ url: base + '/assets/js/branch-scope.js' }); }
// one branch on the screen: its name in the title line, nothing of the other one, its colour on the main button
async function only(page, sel, ent, tag) { const t = await page.locator(sel).innerText(), o = ent === 'swnw' ? 'zamzam' : 'swnw'; assert.match(await page.locator(sel + ' :is(h2,h3)').first().innerText(), new RegExp(ENT[ent].name), tag + ': the title says the branch'); assert.doesNotMatch(t, o === 'zamzam' ? /زمزم/ : /سونو|حدائق الأهرام/, tag + ': the other one');
  await page.waitForTimeout(250); const c = await page.evaluate(s => [...document.querySelectorAll(s + ' .calm-btn.primary:not([disabled]),' + s + ' .pf-at')].filter(e => e.getClientRects().length).map(e => { const c = getComputedStyle(e); return e.classList.contains('pf-at') ? c.color : c.backgroundColor; }), sel); for (const x of c) assert.match(x, ent === 'zamzam' ? /rgb\((3, 124, 132|2, 106, 113)\)/ : /rgb\((15, 54, 157|11, 42, 125)\)/, tag + ': the colour of the branch'); }

async function fine(page, sel, tag) {
  assert.deepEqual(await page.evaluate(sel => {
    const o = [], see = e => e.getClientRects().length, box = document.querySelector(sel); if (!box) return ['missing ' + sel]; if (document.documentElement.scrollWidth > innerWidth + 1) o.push('sideways');
    box.querySelectorAll('*').forEach(e => { if (!see(e) || e.closest('svg')) return; const r = e.getBoundingClientRect(); if (r.left < -0.5 || r.right > innerWidth + 0.5) o.push('out ' + e.className); if (e.tagName === 'BUTTON' && r.height < 43.5) o.push('small ' + e.textContent + r.height); });
    if ([...box.querySelectorAll('.calm-btn.primary')].filter(see).length > 1) o.push('two blue');
    const h = box.querySelector('.calm-dlg-h'); if (h) { const b = h.querySelectorAll('button'), l = b[b.length - 1]; if (b[0].getAttribute('aria-label') !== 'رجوع' || l.getAttribute('aria-label') !== 'قفل' || b[0].getBoundingClientRect().left < l.getBoundingClientRect().left) o.push('→ right, ✕ left'); }
    return o;
  }, sel), [], tag);
}
const shot = async (page, n, w) => { if (SHOTS) { await page.waitForTimeout(250); await page.screenshot({ path: path.join(SHOTS, n + '-' + w + '.png') }); } };

// ------------------------------------------------------------------ reception, the real screen on the real functions
async function reception(b, width, ent) {
  const HERE = ENT[ent].id;
  const X = {}; const seed = async ({ db, as, id, cmd, snap, w, today }) => {
    await as(1); const dept = snap.providers[0].department, dr = snap.providers[0].id;
    for (const [c, n, p] of [['PF-CON', 'كشف تجريبي', 200], ['PF-LAB', 'صورة دم تجريبية', 100]]) {
      X[c] = (await cmd('service', { code: c, name: n, department: dept, price: p, minutes: 15, bom: [] })).id;
      const a = (await cmd('agreement', { provider_id: dr, service_code: c, rate: 0, from: today, to: '2030-01-01', reference: 'AG-' + c })).id; await cmd('member', { admin_id: id(2), capabilities: ['view', 'review', 'manage'] }); await as(2); await cmd('agreement_review', { id: a, approve: true }); await as(1);
    }
    await db.exec('reset role'); await db.exec('alter table admins add column if not exists email text');
    await db.exec(PF.mig('20261204090000').match(/create function clinic_reception\.auto_credit_apply\(\)[\s\S]*?\$\$;/)[0] + 'create constraint trigger invoices_auto_credit after insert on clinic_reception.invoices deferrable initially deferred for each row execute function clinic_reception.auto_credit_apply();');
    await db.exec(PF.mig('20261116230000'));   // the live «execute» reads the doctor's agreement by the Cairo day: without it nothing is performed between 00:00 and 02:00
    await PF.stand(db); await db.exec("create table if not exists clinic_reception.arrival_pay_later(visit_id uuid primary key,reason_code text,reason_text text,created_at timestamptz);create or replace function public.money_scope() returns text language sql stable as $f$select 'reception'$f$");
    await db.exec(PF.fnText('20261205100000', 'public.clinic_reception_arrival')); await db.exec('grant execute on function public.clinic_reception_arrival(uuid,text,jsonb) to authenticated');
    { const t = PF.mig('20261127140000'), i = t.search(/create (or replace )?function public\.clinic_reception_collect_review/); await db.exec('set check_function_bodies=off'); await db.exec(t.slice(i, t.indexOf('$$;', t.indexOf('$$', i) + 2) + 3)); await db.exec('grant execute on function public.clinic_reception_collect_review(uuid,uuid) to authenticated;set check_function_bodies=on'); }
    await db.exec(PF.mig(PF.MIG)); await db.query('update clinic_reception.workspaces set branch_id=$1', [HERE]); await db.query('update public.inventory_branches set name=$2 where id=$1', [HERE, ENT[ent].name]); await db.query('insert into public.admin_branches values($1,$2) on conflict do nothing', [id(3), HERE]); await PF.at(db, id(1), HERE); await PF.at(db, id(3), HERE);
    // this boot has no finance bridge: its own ledger posts for the live workspace too
    for (const r of (await db.query("select pg_get_functiondef(p.oid) d from pg_proc p where p.prokind='f' and position('الربط المالي الفعلي لم يعتمد بعد' in p.prosrc)>0")).rows) await db.exec(r.d.replace(/if exists\(select 1 from clinic_reception\.workspaces where id=p_workspace and mode='live'\) then raise exception 'الربط المالي الفعلي لم يعتمد بعد';end if;/, ''));
    await db.query("update clinic_reception.patients set name='مريض تجريبي '||right(file_no,1)");
    const pat = (await db.query('select id from clinic_reception.patients order by file_no limit 1')).rows[0].id; await as(1); X.dr = dr; X.pat = pat;
  };
  const h = await openBooking(b, { width, height: width < 500 ? 844 : 900, dpr: SHOTS ? 2 : 1, seed }), { page, db, as, id, cmd, w, rpc, errors } = h;
  const q = async (s, v) => { await db.exec('reset role'); const r = (await db.query(s, v)).rows; await as(3); return r; };
  const setting = async s => { await as(1); await rpc('clinic_reception_pay_first', { p_action: 'setting_save', p_payload: JSON.stringify({ branch_id: HERE, scope: s }) }); await as(3); await page.evaluate(() => { if (window.SSMPDPayFirst) window.SSMPDPayFirst.reset(); }); };
  const newVisit = async () => { await as(1); const a = (await cmd('walk_in', { patient_id: X.pat, provider_id: X.dr, service_id: X['PF-CON'], walk_in: true }).catch(() => cmd('book', { patient_id: X.pat, provider_id: X.dr, service_id: X['PF-CON'], starts_at: h.at(String(9 + (X.n = (X.n || 0) + 1)) + ':00') }))).id;
    const v = (await cmd('arrive', { id: a }).catch(() => null)) || {}; const vis = v.id || (await q('select id from clinic_reception.visits where appointment_id=$1', [a]))[0].id; await as(1); const o = (await cmd('order_add', { visit_id: vis, service_id: X['PF-LAB'], provider_id: X.dr, quantity: 1 })).id;
    await db.exec('reset role'); const prov = X.lab = X.lab || (await db.query("insert into clinic_reception.providers(workspace_id,name,department,branch,active) select workspace_id,'المعمل','التحاليل',branch,true from clinic_reception.providers where id=$1 returning id", [X.dr])).rows[0].id;
    await db.query("update clinic_reception.orders set provider_id=$1,snapshot=jsonb_set(snapshot,'{department}','\"التحاليل\"') where id=$2", [prov, o]);
    await db.query("insert into clinic_reception.doctor_agreements select (jsonb_populate_record(a,jsonb_build_object('id',gen_random_uuid(),'provider_id',$1::text))).* from clinic_reception.doctor_agreements a where service_code='PF-LAB' and status='active' and not exists (select 1 from clinic_reception.doctor_agreements z where z.provider_id=$1::uuid) limit 1", [prov]); await as(3); return { v: vis, o }; };
  const openVisit = async x => { await page.evaluate(() => { document.querySelectorAll('.rx-modal').forEach(m => m.remove()); return window.SSMPDReception.render(document.querySelector('#root')); }); await page.waitForTimeout(150); const sk = page.locator('[data-guide-skip]'); if (await sk.count() && await sk.first().isVisible()) await sk.first().click(); await page.evaluate(v => { window.SSMPDReceptionModules.act('visit-detail', v, window.SSMPDReception.ctx()); }, x.v); await page.waitForSelector('.rv-olist'); await page.waitForTimeout(250); };
  await page.addScriptTag({ url: '/assets/js/lazy-load.js' }); await page.evaluate(() => { document.head.insertAdjacentHTML('beforeend', '<meta name="viewport" content="width=device-width,initial-scale=1">'); }); await atBranch(page, ent, '');
  // off: the window as before
  let x = await newVisit(); await openVisit(x); const EX = `.rv-orow [data-rx-action="execute"][data-id="${x.o}"]`; assert.equal(await page.locator(EX).isVisible(), true); assert.equal(await page.locator('[data-pf-line]').count(), 0, 'off: no line');
  // on
  await setting('tests'); x = await newVisit(); await openVisit(x); const EXEC = `.rv-orow [data-rx-action="execute"][data-id="${x.o}"]`, LINE = `[data-pf-line="${x.o}"]`;
  await page.waitForSelector(LINE); assert.equal(await page.locator(EXEC).isVisible(), false, '«تنفيذ» of the test is hidden, still there'); assert.equal(await page.locator('[data-pf-line]').count(), 1, 'the consultation has no line'); assert.equal(await page.locator('.rv-orow [data-rx-action="execute"]').filter({ visible: true }).count(), 1);
  assert.match((await page.locator(LINE).innerText()).replace(/\s+/g, ' '), /بانتظار السداد تحصيل حالة طارئة/); assert.match(await page.locator('.rx-modal :is(h2,h3)').first().innerText(), new RegExp(ENT[ent].name)); await fine(page, LINE, 'the line at ' + width); assert.equal(await page.evaluate(() => getComputedStyle(document.querySelector('.rx-modal .pf-at')).color === getComputedStyle(document.querySelector('.rx-modal .pf-at').parentNode).color), true, 'the name is readable on the coloured title'); await page.locator(LINE).scrollIntoViewIfNeeded(); await shot(page, ent + '-reception-1-visit', width);
  // the refusal of the server opens the same thing as a window, nothing is performed
  const res = page.evaluate(([ws, o]) => window.SSMPDDb.receptionCommand(ws, 'execute', { id: o, materials: [] }, crypto.randomUUID()).then(() => 'done', e => e.hint + ' ' + e.message), [w, x.o]);
  await page.waitForSelector('[data-pf-dlg=wait]'); await fine(page, '[data-pf-dlg=wait]', 'the window at ' + width); await only(page, '[data-pf-dlg=wait]', ent, 'refused'); assert.match(await page.locator('[data-pf-dlg=wait]').innerText(), /صورة دم تجريبية[\s\S]*بانتظار السداد[\s\S]*بعد تحصيل قيمتها/); await shot(page, ent + '-reception-2-refused', width);
  await page.click('[data-pf-dlg=wait] [aria-label="قفل"]'); assert.match(await res, /unpaid_cancelled لم تُنفَّذ الخدمة/); assert.equal((await q('select status from clinic_reception.orders where id=$1', [x.o]))[0].status, 'ordered');
  // «تحصيل»: the normal collection window, this patient, this visit, the price of the test only (the consultation, 200, is not asked for)
  await page.click(LINE + ' [data-pf-do=collect]'); await page.waitForSelector('.rx-modal [data-ac-credit]'); await page.waitForTimeout(400); assert.doesNotMatch(await page.locator('.rx-modal').innerText(), /مقدرتش أجيب/); const f = await page.evaluate(() => { const e = document.querySelector('.rx-modal form').elements; return [e.patient_id.value, e.amount.value, e.visit_id.value]; }); assert.deepEqual(f, [X.pat, '100', x.v]); await shot(page, ent + '-reception-3-collect', width);
  // paid → «تنفيذ» is back and goes through
  await q("insert into clinic_reception.pre_service_holds(workspace_id,patient_id,visit_id,amount) values($1,$2,$3,100)", [w, X.pat, x.v]); await openVisit(x); assert.equal(await page.locator(EXEC).isVisible(), true); assert.equal(await page.locator(LINE).count(), 0);
  assert.equal(await page.evaluate(([ws, o]) => window.SSMPDDb.receptionCommand(ws, 'execute', { id: o, materials: [] }, crypto.randomUUID()).then(() => 'done', e => e.message), [w, x.o]), 'done'); assert.equal((await q('select status from clinic_reception.orders where id=$1', [x.o]))[0].status, 'completed');
  // «حالة طارئة», by reception: the doctor's name is a must; then the service may be done, and the amount stays on the visit
  x = await newVisit(); await openVisit(x); const L2 = `[data-pf-line="${x.o}"]`; await page.waitForSelector(L2); await page.click(L2 + ' [data-pf-do=emergency]'); await page.waitForSelector('[data-pf-dlg=emergency]'); const E = '[data-pf-dlg=emergency]'; assert.equal(await page.locator(E + ' [name=decided_by]').inputValue(), '', 'nobody is written in for him');
  await page.click(E + ' [data-pf-save]'); assert.match(await page.locator(E + ' .pf-err').innerText(), /اسم الطبيب صاحب القرار/); await page.locator(E + ' [name=decided_by]').fill('د. تجريبي'); await page.locator(E + ' [name=note]').fill('ألم شديد بالصدر'); await fine(page, E, 'emergency at ' + width); await only(page, E, ent, 'emergency'); assert.match(await page.locator(E).innerText(), /صورة دم تجريبية[\s\S]*الطبيب صاحب القرار/); await shot(page, ent + '-reception-4-emergency', width);
  await page.click(E + ' [data-pf-save]'); await page.waitForFunction(s => /حالة طارئة: تُنفَّذ الآن، ويبقى المبلغ على الزيارة/.test((document.querySelector(s) || {}).textContent), L2); assert.deepEqual((await q('select decided_by,note,recorded_by from clinic_reception.pay_first_emergencies where order_id=$1', [x.o]))[0], { decided_by: 'د. تجريبي', note: 'ألم شديد بالصدر', recorded_by: id(3) });
  assert.equal(await page.locator(`.rv-orow [data-rx-action="execute"][data-id="${x.o}"]`).isVisible(), true); await page.locator(L2).scrollIntoViewIfNeeded(); await page.waitForTimeout(3500); await shot(page, ent + '-reception-5-recorded', width);
  assert.equal(await page.evaluate(([ws, o]) => window.SSMPDDb.receptionCommand(ws, 'execute', { id: o, materials: [], unpaid_checked: true }, crypto.randomUUID()).then(() => 'done', e => e.message), [w, x.o]), 'done');
  assert.deepEqual(errors.filter(e => !/load /.test(e)), []); await page.close(); await db.close();
}

// ------------------------------------------------------------------ the other screens, with the server's own answers written down
async function stage(b, width, roles, files, state, ent) {
  const page = await b.newPage({ viewport: { width, height: width < 600 ? 844 : 900 }, deviceScaleFactor: SHOTS ? 2 : 1 }), S = Object.assign({ calls: [], errors: [] }, state); page.on('pageerror', e => S.errors.push(e.message));
  await page.route('**/*', r => { const u = new URL(r.request().url()), f = path.join(root, u.pathname); if (u.host !== 'pf.test') return r.abort();
    if (u.pathname === '/') return r.fulfill({ contentType: 'text/html', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' + CSS.map(c => '<link rel="stylesheet" href="assets/css/' + c + '.css">').join('') + '</head><body><main id="view-container" style="padding:14px 16px"></main></body></html>' });
    return fs.existsSync(f) ? r.fulfill({ path: f, contentType: TYPE[path.extname(f)] || 'application/octet-stream' }) : r.fulfill({ status: 404, body: '' }); });
  await page.exposeFunction('__rpc', (fn, a) => { S.calls.push([fn, a.p_action, a.p_payload || {}]); return S.rpc(fn, a.p_action, a.p_payload || {}, S); });
  await page.goto('https://pf.test/');
  await page.evaluate(roles => { window.toasts = []; window.SSMPDToast = { show: (t, k) => window.toasts.push([k || 'success', t]), error: t => window.toasts.push(['error', t]) }; window.SSMPDAuth = { currentAdmin: { id: 'me', roles, role: roles[0] } }; window.SSMPDRoles = { hasAnyRole: (a, l) => a.roles.some(r => l.includes(r)), rolesOf: a => a.roles, canSeeTab: () => true, canModuleAction: () => true, label: x => x };
    window.SSMPDDb = { client: { rpc: (fn, a) => window.__rpc(fn, a || {}) } }; }, roles);
  for (const f of ['lazy-load', 'latin-digits', ...files]) await page.addScriptTag({ url: 'https://pf.test/assets/js/' + f + '.js' });
  if (ent !== undefined) await atBranch(page, ent, 'https://pf.test'); await page.evaluate(() => document.fonts.ready); return { page, S };
}
const row = (n, name, state) => ({ order_id: 'o' + n, visit_id: 'v1', name, kind: 'lab', state });
const answer = (S, x) => ({ data: { on: S.on !== false, can_collect: false, can_emergency: false, branch: S.branch, rows: x } });
const NOMONEY = s => assert.doesNotMatch(s, /ج\.م|\b(100|300)\b/, 'no amount');

async function nurse(b, width, ent) {
  const O = (n, name, x) => ({ id: 'o' + n, visit_id: 'v1', status: 'ordered', visit_status: 'open', name, department: 'التحاليل', section: 'general', quantity: 1, patient_name: 'مريض تجريبي 1', file_no: 'TEST-0001', starts_at: '2026-12-29T10:00:00+02:00', doctor: 'المعمل', can_execute: true, bom: [], ...x });
  const rpc = (fn, k, p, S) => {
    if (fn === 'clinic_reception_performer') { if (k === 'today') return { data: { date: '2026-12-29', me: 'ممرضة تجريبية', scope: {}, locations: [{ id: 'L', name: 'مخزن التمريض' }], items: [], orders: [O(1, 'صورة دم تجريبية'), O(2, 'تركيب كانيولا', { department: 'التمريض' })] } }; return { data: { id: p.order_id, invoice_amount: 0 } }; }
    if (fn === 'clinic_reception_pay_first' && k === 'check') { if (S.gone) return { error: { message: 'function does not exist' } }; return answer(S, [row(1, 'صورة دم تجريبية', S.state || 'unpaid'), row(2, 'تركيب كانيولا', 'other')]); }
    return { data: null };
  };
  for (const role of ['nursing', 'head_nursing']) {
    const { page, S } = await stage(b, width, [role], ['inventory/performer-supplies'], { rpc, branch: ENT[ent].name }, ent);
    await page.evaluate(async () => { await window.SSMPDLazy.css('assets/css/nursing-day.css'); const v = document.getElementById('view-container'); v.innerHTML = '<div class="nd calm calm-one" data-nd-root><header class="calm-top"><button class="calm-icon-btn" aria-label="رجوع"><svg viewBox="0 0 24 24"><path d="M5 12h14M13 6l6 6-6 6"/></svg></button><h2>المستلزمات</h2><button class="calm-icon-btn" aria-label="قفل"><svg viewBox="0 0 24 24"><path d="M6 6l12 12M18 6L6 18"/></svg></button></header><div id="step"></div></div>'; const no = () => {}; window.SSMPDPerformerSupplies.mount(document.getElementById('step'), { workspace: 'w', step: { match: () => true, loaded: no, saved: no, none: no, later: no, how: no } }); });
    await page.waitForSelector('[data-pf-wait]'); const card = await page.locator('[data-pf-wait]').innerText(); assert.match(card, /صورة دم تجريبية[\s\S]*بانتظار السداد في الاستقبال/); NOMONEY(card); await only(page, '[data-nd-root]', ent, 'nurse');
    assert.equal(await page.locator('[data-pf=exec]').count(), 0, '«نفّذت» is not offered'); assert.equal(await page.locator('[data-pf-do]').count(), 0, role + ': the money and the emergency are the reception’s');
    await fine(page, '[data-nd-root]', 'nurse at ' + width); await shot(page, ent + '-nurse-1-waiting', width);
    if (role === 'nursing') { // the other service of the same patient is not asked; paid → the form is back
      await page.click('[data-pf=cur][data-o=o2]'); assert.equal(await page.locator('[data-pf=exec]').count(), 1); await page.click('[data-pf=cur][data-o=o1]'); S.state = 'paid'; await page.click('[data-pf=recheck]'); await page.waitForSelector('[data-pf=exec][data-o=o1]'); assert.equal(await page.locator('[data-pf-now]').count(), 0);
    } else { // recorded by reception → «حالة طارئة: تُنفَّذ الآن» and the form is back
      S.state = 'emergency'; await page.click('[data-pf=recheck]'); await page.waitForSelector('[data-pf-now]'); await page.waitForSelector('[data-pf=exec][data-o=o1]'); const t = await page.locator('[data-pf-now]').innerText(); assert.match(t, /حالة طارئة: تُنفَّذ الآن/); NOMONEY(t); assert.equal(await page.locator('[data-pf-do]').count(), 0); await only(page, '[data-nd-root]', ent, 'nurse, emergency'); await fine(page, '[data-nd-root]', 'nurse emergency at ' + width); await shot(page, ent + '-nurse-2-emergency', width);
    }
    await page.click('[data-pf=exec]'); await page.waitForFunction(() => window.toasts.length); assert.deepEqual(S.calls.filter(c => c[1] === 'execute').map(c => c[2].order_id), ['o1']); assert.equal(S.calls.filter(c => c[1] === 'emergency').length, 0);
    assert.deepEqual(S.errors, []); await page.close();
  }
  // off, or a server without the function: the form as before
  for (const st of [{ on: false }, { gone: true }]) { const { page, S } = await stage(b, width, ['nursing'], ['inventory/performer-supplies'], { rpc, ...st }); await page.evaluate(() => window.SSMPDPerformerSupplies.mount(document.getElementById('view-container'), { workspace: 'w' })); await page.waitForSelector('[data-pf=exec][data-o=o1]'); await page.waitForTimeout(200); assert.equal(await page.locator('[data-pf-wait],[data-pf-line]').count(), 0); assert.deepEqual(S.errors, []); await page.close(); }
}

async function doctor(b, width, ent) {
  const P = { patient: 'مريض تجريبي 1', full_name: 'مريض تجريبي 1', file_no: 'TEST-0001', triage: { status: 'recorded', bp_sys: 120, bp_dia: 80, pulse: 78, chief_complaint: 'ألم بالصدر' }, allergies: '', chronic: [], visits: [], note: null };
  const rpc = (fn, k, p, S) => { if (fn === 'doctor_day') return { data: k === 'list' ? { linked: true, date: '2026-12-29', totals: {}, rows: [{ appointment_id: 'a1', time: '10:00', patient: 'مريض تجريبي 1', file_no: 'TEST-0001', service: 'كشف باطنة', state: 'in_visit', triage: 'recorded', paid: false }] } : P };
    if (fn === 'clinic_reception_pay_first') { return answer(S, [row(1, 'رسم قلب تجريبي', 'other'), row(2, 'صورة دم تجريبية', S.state || 'unpaid'), row(3, 'أشعة صدر تجريبية', 'unpaid')]); } return { data: null }; };
  const { page, S } = await stage(b, width, ['sono_doctor'], ['management/doctor-day'], { rpc, branch: ENT[ent].name }, ent);
  await page.evaluate(() => { const D = window.SSMPDDoctorDay, v = document.getElementById('view-container'); return D.mount ? D.mount(v) : D.render(v); }); await page.click('[data-dd-card="a1"]'); await page.waitForSelector('.pf-card'); const t = await page.locator('.pf-card').innerText(); assert.match(t, /صورة دم تجريبية[\s\S]*بانتظار السداد في الاستقبال[\s\S]*أشعة صدر تجريبية/); assert.doesNotMatch(t, /رسم قلب/); NOMONEY(t);
  assert.equal(await page.locator('.pf-card button').count(), 0, 'the doctor sees the state only'); await only(page, '.pf-card', ent, 'doctor'); await fine(page, '.pf-card', 'doctor at ' + width); await page.locator('.pf-card').scrollIntoViewIfNeeded(); await shot(page, ent + '-doctor-1-sheet', width);
  // recorded by reception: he sees it the next time he opens the sheet
  S.state = 'emergency'; await page.click('[data-dd-close]'); await page.click('[data-dd-card="a1"]'); await page.waitForFunction(() => /حالة طارئة: تُنفَّذ الآن/.test((document.querySelector('.pf-card [data-pf-line=o2]') || {}).textContent)); assert.match(await page.locator('.pf-card [data-pf-line=o3]').innerText(), /بانتظار السداد في الاستقبال/); await page.locator('.pf-card').scrollIntoViewIfNeeded(); await shot(page, ent + '-doctor-2-emergency', width);
  assert.equal(S.calls.filter(c => c[1] === 'emergency').length, 0); assert.deepEqual(S.errors, []); await page.close();
}

async function owner(b, width, ent) {
  const me = ENT[ent], B = { scope: 'off', log: [], more: { after: [], debt: false, night: 'desk', from: '00:00', to: '08:00' } }, T = '2026-12-29T08:00:00Z', view = () => ({ branch: { id: me.id, name: me.name, scope: B.scope, since: B.scope === 'off' ? null : T }, departments: ['الأشعة', 'التحاليل', 'باقي التحاليل'], more: B.more, all_departments: ['الأشعة', 'التحاليل', 'باقي التحاليل', 'النسا والتوليد', 'الأسنان'], log: B.log });
  const empty = () => ({ branch: { id: me.id, name: me.name }, today: '2026-12-29', count: 0, total: 0, rows: [] });
  // the server's rule: one branch, the one he works in
  const rpc = (fn, k, p, S) => { if (fn !== 'clinic_reception_pay_first') return { data: null }; if (S.role) return { data: null }; if (!p.branch_id && S.all) return { data: k === 'emergencies' ? { pick: true, any: !!S.any } : { pick: true } }; if (p.branch_id !== me.id) return { error: { message: 'هذا الفرع ليس الفرع الذي تعمل عليه الآن.' } };
    if (k === 'setting_save') { if (S.fail) { S.fail = 0; return { error: { message: 'JWT expired' } }; } B.log = [{ at: T, from: B.scope, to: p.scope, more: !!p.more, by: 'مدير تجريبي' }].concat(B.log); B.scope = p.scope; if (p.more) B.more = p.more; }
    if (k === 'emergencies') return { data: S.list || empty() }; return { data: view() }; };
  const { page, S } = await stage(b, width, ['super_admin'], ['pay-first'], { rpc }, ent), D = '[data-pf-dlg=setting]', gone = () => page.waitForFunction(() => !document.querySelector('.pf-root')); await page.evaluate(() => { window.SSMPDPayFirst.setting(); }); await page.waitForSelector('.pf-branch');
  assert.equal(await page.locator('.pf-branch').count(), 1, 'one branch on the sheet'); assert.equal(await page.locator('.pf-branch .pf-opt').count(), 3); assert.equal(await page.locator('[data-pf-save]').isDisabled(), true, 'nothing to save'); await fine(page, D, 'setting at ' + width); await only(page, D, ent, 'setting'); await shot(page, ent + '-setting-1-off', width);
  const pick = ent === 'swnw' ? 'tests' : 'all'; await page.click('.pf-branch input[value=' + pick + ']'); S.fail = 1; await page.click('[data-pf-save]'); await page.waitForSelector(D + ' .calm-word.no'); assert.doesNotMatch(await page.locator(D + ' .pf-err').innerText(), /JWT/); S.calls.length = 0; await only(page, D, ent, 'setting, chosen');
  await page.click('[data-pf-save]'); await page.waitForSelector(D + ' .calm-word.ok'); assert.deepEqual(S.calls.map(c => [c[1], c[2]]), [['setting_save', { branch_id: me.id, scope: pick }]]); await shot(page, ent + '-setting-2-saved', width);
  // the options: closed and careful until somebody opens them; only what was changed is sent
  await page.click(D + ' [data-pf-more] summary'); assert.equal(await page.locator(D + ' [data-pf-more] input:checked').count(), 0); assert.equal(await page.locator(D + ' [data-pf-night]').inputValue(), 'desk'); assert.equal(await page.locator(D + ' .pf-hours').isVisible(), false); await fine(page, D, 'options at ' + width); await page.locator(D + ' [data-pf-more]').scrollIntoViewIfNeeded(); await shot(page, ent + '-setting-3-options', width);
  S.calls.length = 0; await page.check(D + ' [data-pf-after][value="الأسنان"]'); assert.equal(await page.locator('[data-pf-save]').isDisabled(), false); await page.selectOption(D + ' [data-pf-night]', 'head_nursing'); assert.equal(await page.locator(D + ' .pf-hours').isVisible(), true); await fine(page, D, 'options chosen at ' + width); await page.locator(D + ' .pf-hours').scrollIntoViewIfNeeded(); await shot(page, ent + '-setting-4-options-chosen', width);
  await page.click('[data-pf-save]'); await page.waitForSelector(D + ' .calm-word.ok'); assert.deepEqual(S.calls.map(c => c[2]), [{ branch_id: me.id, scope: pick, more: { after: ['الأسنان'], debt: false, night: 'head_nursing', from: '00:00', to: '08:00' } }]); assert.equal(await page.locator('[data-pf-save]').isDisabled(), true); await only(page, D, ent, 'setting, options');
  await page.click(D + ' [data-pf-log] summary'); assert.match(await page.locator(D + ' [data-pf-log]').innerText(), /تعديل الخيارات الإضافية/); assert.match(await page.locator(D + ' .calm-dlg-b').innerText(), ent === 'swnw' ? /من «متوقف» إلى «المعمل والأشعة»/ : /من «متوقف» إلى «كل الخدمات»/); await only(page, D, ent, 'setting, changes'); await page.click(D + ' [aria-label="رجوع"]'); await gone();
  // another branch picked while the sheet is open: it closes, nothing of the old one stays
  await page.evaluate(() => { window.SSMPDPayFirst.setting(); }); await page.waitForSelector('.pf-branch'); await page.evaluate(() => window.dispatchEvent(new CustomEvent('ssmpd:branch-change', { detail: { scope: true } }))); await gone();
  // the card of the control panel: a super admin only
  await page.evaluate(() => { window.SSMPDPushHours = {}; }); await page.addScriptTag({ url: 'https://pf.test/assets/js/management/admin-workspace.js' }); const mount = () => page.evaluate(() => { const v = document.getElementById('view-container'); v.innerHTML = '<h2>لوحة التحكم</h2><div id="admin-alerts"><p>تنبيهات</p></div>'; window.SSMPDAdminWorkspace.mount(v, []); });
  await mount(); await page.waitForSelector('[data-pay-first-card]'); const card = await page.locator('[data-pay-first-card]').innerText(); assert.match(card, new RegExp('السداد قبل الفحص[\\s\\S]*' + me.name + ': يعمل الآن')); await page.click('[data-pay-first-card]'); await page.waitForSelector('[data-pf-dlg=setting]'); await page.keyboard.press('Escape'); await gone(); S.role = 'other'; await mount(); await page.waitForTimeout(150); assert.equal(await page.locator('[data-pay-first-card]').count(), 0); S.role = '';
  // the manager's list
  S.list = { branch: { id: me.id, name: me.name }, today: '2026-12-29', count: 2, total: 400, rows: [{ order_id: 'o1', day: '2026-12-29', at: '2026-12-29T09:10:00Z', service: 'صورة دم تجريبية', patient: 'مريض تجريبي 1', file_no: 'TEST-0001', decided_by: 'د. تجريبي 1', recorded_by: 'موظف استقبال تجريبي', note: 'ألم شديد بالصدر', due: 100 }, { order_id: 'o2', day: '2026-12-28', at: '2026-12-28T19:40:00Z', service: 'أشعة صدر تجريبية', patient: 'مريض تجريبي 2', file_no: 'TEST-0002', decided_by: 'د. تجريبي 2', recorded_by: 'موظف استقبال تجريبي', note: null, due: 300 }] };
  const Z = '[data-pf-dlg=list]'; await page.evaluate(() => { document.getElementById('view-container').innerHTML = ''; window.SSMPDPayFirst.list(); }); await page.waitForSelector('[data-pf-row]'); await fine(page, Z, 'list at ' + width); await only(page, Z, ent, 'list'); const l = await page.locator(Z).innerText(); assert.match(l, /400[\s\S]*مريض تجريبي 1[\s\S]*100[\s\S]*الطبيب صاحب القرار: د\. تجريبي 1/); await shot(page, ent + '-manager-1-list', width); await page.click(Z + ' [aria-label="قفل"]'); await gone();
  S.list = null; await page.evaluate(() => { window.SSMPDPayFirst.list(); }); await page.waitForSelector(Z + ' .calm-empty'); await page.click(Z + ' [aria-label="قفل"]');
  // … and where a manager finds it: «إجراءات سريعة», only while there is one in his branch
  S.list = { ...empty(), count: 1, total: 100, rows: [{ order_id: 'o1', day: '2026-12-29', at: '2026-12-29T09:10:00Z', service: 'صورة دم تجريبية', patient: 'مريض تجريبي 1', file_no: 'TEST-0001', decided_by: 'د. تجريبي 1', recorded_by: 'موظف استقبال تجريبي', due: 100 }] };
  await page.evaluate(() => { window.SSMPDAuth.currentAdmin = { id: 'm', role: 'general_manager', roles: ['general_manager'], active: true }; }); await page.addScriptTag({ url: 'https://pf.test/assets/js/reception/reception-drawer.js' });
  const want = () => page.evaluate(() => { window.SSMPDReceptionDrawer.want(); }), G = '[data-pf-emergencies]'; await want(); await page.waitForSelector(G); assert.match(await page.locator(G).innerText(), new RegExp('حالات طارئة لم تُسدَّد \\(1\\)[\\s\\S]*' + me.name)); await shot(page, ent + '-manager-0-quick-actions', width); await page.click(G); await page.waitForSelector('[data-pf-row=o1]'); await page.click(Z + ' [aria-label="قفل"]');
  S.list = null; await want(); await page.waitForSelector('[data-rd-want]'); await page.waitForTimeout(200); assert.equal(await page.locator(G).count(), 0);
  // «كل الفروع»: choose a branch first. No option, no save, no row, no figure, no name of a branch
  S.all = true; S.any = true; await page.evaluate(() => { const c = window.SSMPDBranches.context(); c.active_branch_id = null; document.querySelectorAll('[data-rd-want]').forEach(x => x.remove()); }); S.calls.length = 0;
  for (const [f, sel] of [['setting', D], ['list', Z]]) { await page.evaluate(f => { window.SSMPDPayFirst[f](); }, f); await page.waitForSelector(sel + ' [data-pf-pick]'); await fine(page, sel, f + ', all branches at ' + width); const t = await page.locator(sel).innerText(); assert.match(t, /اختر الفرع أولًا/); assert.doesNotMatch(t, /سونو|زمزم|\d/); assert.equal(await page.locator(sel + ' :is(input,[data-pf-save],[data-pf-row])').count(), 0); if (f === 'setting' && ent === 'swnw') await shot(page, 'all-setting', width); await page.click(sel + ' [data-pf-choose]'); await gone(); }
  assert.deepEqual(S.calls.map(c => c[2]), [{}, {}]); await want(); await page.waitForSelector(G); assert.match(await page.locator(G).innerText(), /اختر الفرع أولًا/); assert.doesNotMatch(await page.locator(G).innerText(), /\d|سونو|زمزم/); await page.evaluate(() => document.querySelectorAll('[data-rd-want]').forEach(x => x.remove())); await mount(); await page.waitForSelector('[data-pay-first-card]'); assert.match(await page.locator('[data-pay-first-card]').innerText(), /اختر الفرع أولًا/);
  assert.deepEqual(S.errors, []); await page.close();
}

(async () => {
  const b = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try { const only = (process.env.ONLY || 'nurse,doctor,owner,reception').split(','), F = { nurse, doctor, owner, reception }; for (const w of WIDTHS) for (const k of only) for (const ent of (process.env.ENT || 'swnw,zamzam').split(',')) { if (k === 'reception' && (w === 360 || (w === 1280 && ent === 'zamzam'))) continue; await F[k](b, w, ent); } } finally { await b.close(); }
  console.log('PASS pay-before-exam screens: reception (real functions), nurse, head nurse, doctor, setting, control-panel card, manager list, each for one branch in its own colour, «كل الفروع» asks for one, at ' + WIDTHS.join(' / '));
})().catch(e => { console.error(e); process.exit(1); });
