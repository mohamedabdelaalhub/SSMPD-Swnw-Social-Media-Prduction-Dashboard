// The Zamzam bed board in the REAL page (index.html, every script and stylesheet) with the REAL migration behind it (PGlite, invented patients, the clock at 14:30):
//  - the board, bookings, day cases and setup at 390 and 1280: the numbers of the approved pictures, no sideways scroll, no blue, every button at least 44px;
//  - book, confirm arrival, cancel with a reason, move, clean with two confirmations, a day case that fits and one that does not, add / stop / rename a bed, the limits, the log;
//  - setup mode is said on every view and in the windows; «بدء الخروج» is shown and closed; the text of the coming steps stays reachable;
//  - with Swnw picked the tab is gone and no inpatient call is made; a server without the board shows the old text.
// SHOTS=<folder> saves pictures.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const { chromium } = require('./helpers/page-playwright.cjs'), { boot, patient, SONO, ZM } = require('./helpers/zamzam-beds-db.cjs');
const ROOT = path.resolve(__dirname, '..'), SHOTS = process.env.SHOTS;
const MIME = { '.js': 'text/javascript', '.css': 'text/css', '.html': 'text/html', '.svg': 'image/svg+xml', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png' };
const WARD = 'الإقامة الداخلية', MID = 'الرعاية المتوسطة', ICU = 'الرعاية المركزة', INC = 'الحضانات', ER = 'الطوارئ';
async function scene() {
  const db = await boot({ clock: true }); await db.as('gm'); await db.at('2026-12-25T09:00');
  const ids = {}; for (const u of (await db.board()).units) for (const x of u.beds) ids[u.name + x.name] = x.id;
  const base = { source: 'doctor', source_name: 'د. تجريبي 6', payer: 'insurance' }, bed = (u, n) => ids[u + (u === INC ? 'حضانة ' : 'سرير ') + n];
  const book = async (u, n, p, arrive, nights, dr = 1) => (await db.act('book', { ...base, doctor: 'د. تجريبي ' + dr, bed_id: bed(u, n), patient_id: patient(p), arrive, nights })).bookings.find(k => k.patient === 'مريض تجريبي ' + p);
  const enter = async (t, u, n, p, nights = 6) => { await db.at(t); return db.act('arrive', { id: (await book(u, n, p, t, nights)).id, order_reviewed: true }); };
  const day = (t, u, n, p, leave) => db.at(t).then(() => db.act('day_case', { ...base, doctor: 'د. تجريبي 2', bed_id: bed(u, n), patient_id: patient(p), procedure: 'إجراء تجريبي', arrive: t, leave, order_reviewed: true }));
  await enter('2026-12-25T10:00', WARD, 7, 7, 8); await enter('2026-12-27T10:00', WARD, 2, 2, 3); await enter('2026-12-28T10:00', WARD, 4, 4);
  for (const [u, n, p] of [[MID, 1, 41], [MID, 2, 42], [ICU, 1, 45], [ICU, 2, 46], [ICU, 4, 47], [INC, 1, 48], [INC, 4, 49], [INC, 5, 50], [INC, 6, 51], [ER, 1, 52], [ER, 2, 53]]) await enter('2026-12-28T12:00', u, n, p);
  await enter('2026-12-28T13:00', WARD, 3, 5); await enter('2026-12-28T13:05', MID, 8, 54); await enter('2026-12-28T13:10', INC, 3, 55);
  await day('2026-12-29T05:30', WARD, 10, 10, '2026-12-29T15:00'); await day('2026-12-29T09:00', WARD, 12, 12, '2026-12-29T16:00'); await day('2026-12-29T10:00', MID, 6, 16, '2026-12-29T18:00');
  await db.at('2026-12-29T10:05'); await enter('2026-12-29T10:06', WARD, 6, 6);
  await book(WARD, 5, 31, '2026-12-29T12:45', 2, 3); await book(ICU, 3, 25, '2026-12-29T14:00', 2, 1); await book(MID, 4, 28, '2026-12-29T16:00', 2, 2); await book(WARD, 9, 35, '2026-12-29T16:30', 2, 1); await book(WARD, 1, 21, '2026-12-29T21:00', 2, 4);
  // three beds under cleaning, from moves at 14:15
  await db.at('2026-12-29T14:15'); const b = await db.board(), stay = (u, n) => b.units.find(x => x.name === u).beds.find(x => x.id === bed(u, n)).stay.id;
  await db.act('move', { stay_id: stay(WARD, 3), bed_id: bed(ICU, 5), reason: 'قرار الطبيب المعالج' }); await db.act('move', { stay_id: stay(MID, 8), bed_id: bed(MID, 7), reason: 'قرار الطبيب المعالج' }); await db.act('move', { stay_id: stay(INC, 3), bed_id: bed(MID, 5), reason: 'قرار الطبيب المعالج' });
  await db.at('2026-12-29T14:30'); return db;
}
async function open(browser, width, db, o = {}) {
  const ctx = await browser.newContext({ viewport: { width, height: 860 }, deviceScaleFactor: SHOTS ? 2 : 1, timezoneId: 'America/New_York' }), page = await ctx.newPage(), errors = [], calls = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route(/^https?:\/\/(?!app\.test)/, r => /supabase-js/.test(r.request().url()) ? r.fulfill({ contentType: 'text/javascript', body: 'window.supabase={createClient:function(){return window.__fake}}' }) : r.fulfill({ status: 200, contentType: 'application/json', body: '{}' }));
  await page.route('https://app.test/**', r => { let u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') u = '/index.html'; const f = path.join(ROOT, u); return fs.existsSync(f) ? r.fulfill({ contentType: MIME[path.extname(f)] || 'application/octet-stream', body: fs.readFileSync(f) }) : r.fulfill({ status: 404, body: '' }); });
  let chain = Promise.resolve();                                             // one connection: one call at a time
  await page.exposeFunction('__inpatient', (n, a) => { calls.push(n); if (o.missing) return { data: null, error: { code: 'PGRST202', message: 'Could not find the function public.' + n } };
    return (chain = chain.then(() => db.rpc(n, a)).then(data => ({ data, error: null }), e => ({ data: null, error: { code: e.code, message: e.message } }))); });
  await page.addInitScript(o => {
    const ME = { id: 'admin-1', user_id: 'user-1', email: 'a@b.c', name: 'موظف تجريبي', role: 'super_admin', active: true, created_at: new Date().toISOString() };
    const mine = [{ id: o.SONO, name_ar: 'الفرع الرئيسي', kind: 'branch', is_default: true }, { id: o.ZM, name_ar: 'زمزم', kind: 'branch', is_default: false }].concat(o.extra); let active = o.active;
    const ctxOf = () => ({ branches: mine, active_branch_id: active, can_switch: true, sees_all: true, can_report: false, company: {} });
    function q(t) { const s = { single: false, p: new Proxy({}, { get(_, k) { if (k === 'then') return (ok, no) => Promise.resolve({ data: t === 'admins' ? (s.single ? ME : [ME]) : (s.single ? null : []), error: null }).then(ok, no); if (k === 'single' || k === 'maybeSingle') return () => { s.single = true; return s.p; }; return () => s.p; } }) }; return s.p; }
    window.__fake = { from: q, auth: { getSession: () => Promise.resolve({ data: { session: { user: { id: ME.user_id, email: ME.email } } } }), signOut: () => Promise.resolve({}), onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }) },
      rpc: (n, a) => { if (/^inpatient_/.test(n)) return window.__inpatient(n, a); if (n === 'set_active_branch') active = a.p_branch || null;
        return Promise.resolve({ data: n === 'branches_context' || n === 'set_active_branch' ? ctxOf() : n === 'list_admins_basic' ? [ME] : n === 'app_toasts_feed' ? { bookings: [], decisions: [] } : [], error: null }); },
      storage: { from: () => ({}) }, functions: { invoke: () => Promise.resolve({ data: null, error: null }) }, channel() { return { on() { return this; }, subscribe() { return this; } }; }, removeChannel() {} };
  }, { SONO, ZM, active: o.active === null ? null : o.active || ZM, extra: o.extra || [] });
  await page.goto('https://app.test/'); await page.waitForSelector('#view-container', { timeout: 30000 });
  await page.addStyleTag({ content: '.usage-notice{display:none!important}' });
  await page.waitForFunction(() => window.SSMPDBranchScope && window.SSMPDBranches && window.SSMPDBranches.context()); await page.waitForTimeout(400);
  await page.evaluate(() => window.SSMPDGotoTab('inpatient_services')); await page.waitForTimeout(300);
  return { page, ctx, errors, calls };
}
(async () => {
  const browser = await chromium.launch({ args: ['--no-sandbox'] });
  try {
    for (const width of [390, 1280]) {
      const db = await scene(), { page, ctx, errors, calls } = await open(browser, width, db), W = width + ' ';
      const $ = (s, o) => page.locator(s, o), dlg = $('.ibd dialog'), txt = async s => (await $(s).innerText()).replace(/\s+/g, ' ').trim();
      await page.waitForSelector('.ibd .rooms');
      // what every view and window must keep: no sideways scroll, nothing cut, no blue, big enough buttons
      const check = async name => {
        await page.waitForTimeout(250);
        const r = await page.evaluate(() => { const bad = [], vw = document.documentElement.clientWidth, B = window.SSMPDBranchScope, box = document.querySelector('.ibd dialog[open]') || document.querySelector('.ibd [data-body]');
          box.querySelectorAll('*').forEach(e => { const x = e.getBoundingClientRect(); if (!x.width || !e.getClientRects().length) return; if (x.left < -1 || x.right > vw + 1) bad.push('out ' + e.tagName + ' ' + e.textContent.slice(0, 20)); if (['BUTTON', 'B', 'H3', 'H4', 'H2'].includes(e.tagName) && e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).display !== 'inline') bad.push('cut ' + e.textContent.slice(0, 25)); if (e.tagName === 'BUTTON' && x.height < 43.5) bad.push('small ' + e.textContent.slice(0, 20)); const c = getComputedStyle(e); if (['color', 'backgroundColor', 'stroke'].some(p => B.isBlue(c[p]))) bad.push('blue ' + e.tagName + ' ' + e.textContent.slice(0, 20)); });
          return { side: document.documentElement.scrollWidth > innerWidth + 1, bad: [...new Set(bad)] }; });
        assert.deepEqual(r, { side: false, bad: [] }, W + name);
        assert(await page.evaluate(() => [...document.querySelectorAll('.ibd [data-body] .calm-btn.primary, .ibd dialog[open] .calm-btn.primary')].filter(b => b.offsetParent).length <= 2), W + name + ' one filled button per layer');
        if (SHOTS) { fs.mkdirSync(SHOTS, { recursive: true }); await page.evaluate(() => { window.scrollTo(0, 0); document.querySelectorAll('[class*=toast]').forEach(t => { if (!t.contains(document.querySelector('.ibd'))) t.style.display = 'none'; }); }); const open = await dlg.evaluate(e => e.open), h = open ? await dlg.evaluate(e => e.scrollHeight) : 0; if (open) { await page.setViewportSize({ width, height: Math.max(860, Math.ceil(h / 0.9) + 40) }); await page.waitForTimeout(150); }
          await page.screenshot({ path: path.join(SHOTS, name + '-' + width + '.png'), fullPage: !open }); await page.setViewportSize({ width, height: 860 }); }
      };
      const tab = n => $('.ibd .tabs button', { hasText: n }).nth(0), press = n => dlg.locator('button', { hasText: n }).first().click(), pickBed = n => $('.ibd .rooms button').filter({ has: page.locator(`b:text-is("${n}")`) }).click();
      const closed = () => page.waitForFunction(() => !document.querySelector('.ibd dialog').open), chip = async t => dlg.locator('.ch button', { hasText: t }).first().click();
      const choosePatient = async (q, name) => { await dlg.locator('[data-patient]').fill(q); await dlg.locator('.hits button', { hasText: name }).first().click(); };
      // ── board ──
      assert.match(await txt('.ibd .calm-hero'), /أسرّة فارغة الآن شرح 12 من 40 .*21 مشغول 4 محجوز 3 تنظيف/, W + 'the numbers of the approved picture');
      assert.match(await txt('.ibd .calm-note'), /حجز ينتهي بعد 15 دقيقة الإقامة الداخلية · سرير 5 · مريض تجريبي 31/); assert.match(await txt('[data-setup-mode]'), /وضع التجهيز.*تجريبيين فقط/); assert.match(await txt('.ibd .calm-top'), /زمزم · الآن 14:30/);
      const cells = (await $('.ibd .rooms button').allInnerTexts()).map(t => t.replace(/\s+/g, ' ').trim()); assert.equal(cells.length, 12);
      assert.equal(cells[0], 'سرير 1 فارغ محجوز من 18:00 · وصول 21:00'); assert.equal(cells[1], 'سرير 2 مشغول مريض تجريبي 2 · اليوم 3'); assert.equal(cells[2], 'سرير 3 تحت التنظيف حتى 15:15'); assert.equal(cells[4], 'سرير 5 محجوز وصول 12:45 · ينتهي 14:45'); assert.equal(cells[9], 'سرير 10 مشغول مريض تجريبي 10 · نهارية');
      const pos = await page.evaluate(() => { const r = s => document.querySelector('.ibd .calm-top [data-a="' + s + '"]').getBoundingClientRect().x; return [r('back'), r('close')]; }); assert(pos[0] > pos[1], W + 'back is on the right, ✕ on the left');
      await check('1-board');
      await $('.ibd [data-a="find"]').click(); await $('.ibd [data-q]').fill('ZM-P-0045'); assert.equal(await $('.ibd .rooms button').count(), 1); assert.match(await txt('.ibd .rooms'), /مريض تجريبي 45/); await $('.ibd .unit').first().click(); assert.equal(await $('.ibd .rooms button').count(), 12);
      await $('.ibd .calm-hero [data-a="how"]').click(); assert.match(await dlg.innerText(), /تأكيد التمريض وتأكيد الإشراف/); await check('1a-how'); await press('رجوع');
      // ── book ──
      await pickBed('سرير 8'); await press('تأكيد الحجز'); assert.match(await dlg.locator('[data-err]').innerText(), /اختر المريض/);
      await dlg.locator('[data-patient]').fill('سونو'); await dlg.locator('.hits p', { hasText: 'غير موجود' }).waitFor(); await choosePatient('ZM-P-0040', 'مريض تجريبي 40');
      await dlg.locator('[data-f="arrive"]').fill('2026-12-29T17:00'); await dlg.locator('[data-f="nights"]').fill('3'); assert.match(await dlg.locator('[data-foot]').innerText(), /«محجوز» الآن، وينتهي الحجز 19:00/);
      await dlg.locator('[data-f="doctor"]').fill('د. تجريبي 1'); await chip('طبيب محوِّل'); assert.equal(await dlg.locator('[data-patient]').inputValue(), 'مريض تجريبي 40 · ZM-P-0040', 'nothing is lost when the window changes'); await dlg.locator('[data-f="source_name"]').fill('د. تجريبي 6'); await chip('نقدي'); await check('2-book-bed');
      await press('تأكيد الحجز'); await closed(); assert.match(await txt('.ibd .calm-hero'), /11 من 40/);
      // ── bookings: cancel and arrival ──
      await tab('الحجوزات').click(); assert.match(await txt('.ibd .calm-hero'), /حجوزات قائمة شرح 6 .*للإقامة الداخلية فقط 1 ينتهي قريبًا 1 تأخر الوصول 4 لم يحن الموعد/); const rows = (await $('.ibd .rw').allInnerTexts()).map(t => t.replace(/\s+/g, ' ')); assert.match(rows[0], /مريض تجريبي 31 .*متبقٍ 15 دقيقة/); assert.match(rows[1], /الرعاية المركزة · سرير 3 تأخر 30 دقيقة .*لا ينتهي تلقائيًا/); await check('3-bookings');
      const inRow = (p, b) => $('.ibd .rw', { hasText: p }).locator('button', { hasText: b }).click();
      await inRow('مريض تجريبي 40', 'إلغاء الحجز'); await press('تأكيد الإلغاء'); assert.match(await dlg.locator('[data-err]').innerText(), /سبب الإلغاء/); await chip('اعتذر المريض'); await chip('نعم'); await check('3b-cancel-booking'); await press('تأكيد الإلغاء'); await closed(); assert.equal(await $('.ibd .rw').count(), 5);
      await inRow('مريض تجريبي 31', 'تأكيد الوصول'); await press('تأكيد الدخول'); assert.match(await dlg.locator('[data-err]').innerText(), /أمر الدخول/); await chip('تمت مراجعته'); await check('3c-confirm-arrival'); await press('تأكيد الدخول'); await closed(); assert.equal(await $('.ibd .rw').count(), 4);
      // ── an occupied bed, moving, cleaning ──
      await tab('الأسرّة').click(); await pickBed('سرير 2'); assert.match(await dlg.innerText(), /اليوم 3/); assert.equal(await dlg.locator('[data-next-step]').isDisabled(), true); assert.match(await dlg.innerText(), /الخطوة القادمة/); await check('4-occupied-bed');
      await press('نقل إلى سرير آخر'); await press('تأكيد النقل'); assert.match(await dlg.locator('[data-err]').innerText(), /اختر السرير/); await chip('سرير 9'); await dlg.locator('[data-f="reason"]').fill('بناءً على قرار الطبيب المعالج.'); await check('4b-move-bed'); await press('تأكيد النقل'); await closed();
      await pickBed('سرير 2'); await press('حفظ التأكيد'); assert.match(await dlg.locator('[data-err]').innerText(), /اسم من أكّد/); await dlg.locator('[data-f="nursing"]').fill('ممرض تجريبي 1'); await press('حفظ التأكيد'); await closed(); assert.match((await $('.ibd .rooms button').nth(1).innerText()), /تحت التنظيف/);
      await pickBed('سرير 2'); assert.match(await dlg.innerText(), /أكّد 14:30/); await dlg.locator('[data-f="supervision"]').fill('مشرف تجريبي 1'); await check('1b-cleaning-bed'); await press('حفظ التأكيد'); await closed(); assert.match((await $('.ibd .rooms button').nth(1).innerText()), /فارغ/);
      // ── day cases ──
      await tab('النهارية').click(); assert.match(await txt('.ibd .calm-hero'), /حالات نهارية الآن شرح 3 .*1 اقترب الحد 0 تجاوز الموعد 2 في الموعد/); assert.match(await txt('.ibd .calm-note'), /مريض تجريبي 10 متبقٍ ساعة/); await check('5-day-cases');
      await $('.ibd .foot button').click(); await dlg.locator('[data-f="bed"]').selectOption({ index: 0 }); await choosePatient('ZM-P-0044', 'مريض تجريبي 44'); await dlg.locator('[data-f="procedure"]').fill('إجراء تجريبي'); await dlg.locator('[data-f="arrive"]').fill('2026-12-29T14:30'); await dlg.locator('[data-f="leave"]').fill('2026-12-29T17:30');
      assert.match(await dlg.locator('[data-day]').innerText(), /يتأخر 30 دقيقة/); assert.match(await dlg.locator('[data-day]').innerText(), /آخر موعد للخروج 17:00/); assert.equal(await dlg.locator('.primary').innerText(), 'اختيار سرير آخر'); await check('5c-day-case-conflict');
      await dlg.locator('[data-f="leave"]').fill('2026-12-29T16:00'); assert.match(await dlg.locator('[data-day]').innerText(), /يمكن الدخول: السرير جاهز قبل الحجز التالي بساعة/); await dlg.locator('[data-f="doctor"]').fill('د. تجريبي 1'); await chip('دخول مباشر'); await chip('نقدي'); await chip('تمت مراجعته'); await check('5b-day-case-fits'); await press('تأكيد الدخول'); await closed(); assert.match(await txt('.ibd .calm-hero'), /شرح 4/);
      // ── setup ──
      await $('.ibd [data-a="more"]').click(); await check('6a-more'); await press('إعداد الوحدات والأسرّة'); await $('.ibd .unit', { hasText: INC }).click(); assert.match(await txt('.ibd [data-body]'), /8، منها 2 كبسولة/); await check('6-setup');
      await $('.ibd .foot button').click(); await dlg.locator('[data-f="name"]').fill('حضانة 9'); await dlg.locator('[data-f="room"]').fill('غرفة تجريبية'); await check('6b-add-bed'); await press('إضافة السرير'); await closed(); await $('.ibd button', { hasText: 'عرض الكل' }).click(); assert.equal(await $('.ibd .rw').count(), 9);
      await inRow('حضانة 9', 'تعديل'); await chip('متوقف'); await press('حفظ التعديل'); assert.match(await dlg.locator('[data-err]').innerText(), /سبب الإيقاف/); await chip('صيانة'); await check('6c-edit-stop-bed'); await press('حفظ التعديل'); await closed(); assert.match((await $('.ibd .rw', { hasText: 'حضانة 9' }).innerText()), /متوقف/);
      await inRow('حضانة 1', 'تعديل'); await chip('متوقف'); await chip('صيانة'); await press('حفظ التعديل'); await dlg.locator('[data-err]', { hasText: 'لا يمكن إيقاف' }).waitFor(); await press('إلغاء');
      await $('[data-lim="alert_minutes"]').fill('30'); await $('.ibd button', { hasText: 'حفظ المدد' }).click(); await page.waitForFunction(() => document.querySelector('[data-lim-save]').hidden); assert.equal(await $('[data-lim="alert_minutes"]').inputValue(), '30');
      await $('.ibd [data-a="back"]').click(); await $('.ibd [data-a="more"]').click(); await press('سجل التعديلات'); await dlg.locator('text=تعديل المدد').first().waitFor(); assert.match(await dlg.innerText(), /التنبيه قبل الإلغاء: 15 ← 30 دقيقة/); await check('6d-log'); await press('رجوع');
      // the coming steps stay reachable, and ✕ leaves the tab
      await $('.ibd [data-a="more"]').click(); await press('الخطوات القادمة'); assert.equal(await $('.ips-parts li').count(), 6); await $('[data-ips-close]').click(); await page.waitForSelector('.ibd .rooms');
      assert(!/ج\.م|جنيه|0100000/.test(await $('.ibd').innerText()), 'no amount, no phone');
      await $('.ibd [data-a="close"]').click(); await page.waitForTimeout(300); assert.equal(await $('.ibd').count(), 0, W + '✕ closes');
      assert.deepEqual(errors, [], W + 'no page errors'); assert(calls.length > 10); await ctx.close();
      // ── Swnw picked: no tab, no call · the server has no board yet: the text ──
      const s = await open(browser, width, db, { active: SONO }); assert.equal(await s.page.locator('[data-inpatient-services]').count(), 0); assert.deepEqual(s.calls, [], W + 'no inpatient call with Swnw picked'); assert.equal(await s.page.evaluate(() => !!window.SSMPDInpatientBeds), false, 'the file is not loaded'); await s.ctx.close();
      // ── a second hospital and a second clinic: the server's list decides, the name and colour come from the branch, the first setup is one button ──
      if (width === 390) {
        const H2 = 'c0000000-0000-4000-8000-0000000000a1', C2 = 'c0000000-0000-4000-8000-0000000000a2', extra = [{ id: H2, name_ar: 'مستشفى تجريبي ثانٍ', kind: 'branch', is_default: false }, { id: C2, name_ar: 'فرع عيادات تجريبي', kind: 'branch', is_default: false }];
        await db.exec(`insert into public.inventory_branches values ('${H2}', 'مستشفى تجريبي ثانٍ'), ('${C2}', 'فرع عيادات تجريبي'); insert into public.branch_settings values ('${H2}', 'HB', false, 5), ('${C2}', 'CB', false, 6); insert into inpatient.settings(branch_id, inpatient_on, color) values ('${H2}', true, '#5B2A86')`); await db.as('owner');
        const h = await open(browser, width, db, { active: H2, extra }), H = h.page; await H.locator('.ibd .foot button', { hasText: 'إنشاء الوحدات والأسرّة' }).click(); await H.waitForSelector('.ibd .rooms');
        assert.match(await H.locator('.ibd .calm-hero').innerText(), /40\s*من 40/); assert.match(await H.locator('.ibd .calm-top').innerText(), /مستشفى تجريبي ثانٍ/); assert(!/زمزم/.test(await H.locator('.ibd').innerText())); assert.equal(await H.evaluate(() => getComputedStyle(document.querySelector('.ibd')).getPropertyValue('--calm-blue').trim()), '#5B2A86'); assert.deepEqual(h.errors, []); await h.ctx.close();
        const c = await open(browser, width, db, { active: C2, extra }); await c.page.waitForTimeout(300); assert.equal(await c.page.locator('[data-inpatient-services]').count(), 0, 'the clinic has no tab'); assert.equal(await c.page.evaluate(() => window.SSMPDBranchScope.tabAllowed('inpatient_services')), false); assert.deepEqual([...new Set(c.calls)], ['inpatient_branches']); await c.ctx.close();
        const a = await open(browser, width, db, { active: null, extra }); await a.page.waitForSelector('[data-ips-branch]'); assert.deepEqual(await a.page.locator('[data-ips-branch]').allInnerTexts(), ['زمزم', 'مستشفى تجريبي ثانٍ']); await a.page.locator('[data-ips-branch]').first().click(); await a.page.waitForSelector('.ibd .rooms'); assert.match(await a.page.locator('.ibd .calm-top').innerText(), /زمزم/); await a.ctx.close(); await db.as('gm');
      }
      const m = await open(browser, width, db, { missing: true }); await m.page.waitForSelector('.ips-parts li'); assert.equal(await m.page.locator('.ibd').count(), 0); assert.deepEqual(m.errors, []); await m.ctx.close();
      console.log(W + 'ok');
    }
    console.log('zamzam-bed-board-ui: ok'); await browser.close(); process.exit(0);
  } catch (e) { await browser.close(); throw e; }
})().catch(e => { console.error(e); process.exit(1); });
