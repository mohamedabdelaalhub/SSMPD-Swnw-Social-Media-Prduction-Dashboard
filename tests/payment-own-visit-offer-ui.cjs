// 20261224340000 on the screen, real browser at 390 and 1440, role RECEPTION, LIVE workspace, invented data. The patient has 600 of credit: 400 of it is paid
// for another open visit. 1) «راجع قبل ما تحصّل» offers the visit the server allows, with the allowed amount only, and says where the rest is. 2) «استخدام رصيد
// المريض» does the same for the chosen invoice and does not send more. 3) no usable credit → nothing is offered. 4) no answer from the server → the old
// offer. 5) a refusal in the long «تسجيل تحصيل» form is seen without scrolling, above the fixed «حفظ».
const { chromium } = require('./helpers/page-playwright.cjs'), path = require('path'), fs = require('fs'), assert = require('node:assert/strict');
const ROOT = path.resolve(__dirname, '..');
const CSS = [...fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8').matchAll(/href="(assets\/css\/[^"?]+\.css)/g)].map(m => m[1]).filter(f => fs.existsSync(path.join(ROOT, f))).map(f => fs.readFileSync(path.join(ROOT, f), 'utf8')).join('\n');
const svc = (n, inv, owed) => ({ id: 'o' + n, name: 'خدمة ' + n, provider: 'طبيب تجربة', status: 'completed', gross: owed, discount_percent: 0, discount: 0, invoice_id: inv, amount: owed, payer_amount: 0, paid: 0, owed });
const REVIEW = { patient: { id: 'p1', name: 'هاجر تجريبية', file_no: 'F-101' }, credit: 600, my_receipts: [], totals: { amount: 850, payer: 0, paid: 0, owed: 850 },
  visits: [{ id: 'v1', visit_no: 11, status: 'open', at: '2026-12-20T09:00:00Z', provider: 'طبيب تجربة', services: [svc(1, 'i1', 500)] }, { id: 'v2', visit_no: 12, status: 'open', at: '2026-12-20T10:00:00Z', provider: 'طبيب تجربة', services: [svc(2, 'i2', 350)] }] };
const DATA = { workspace: { id: 'w', mode: 'live' }, patients: [{ id: 'p1', file_no: 'F-101', name: 'هاجر تجريبية', phone: '01000000001', due: 850, credit: 600 }],
  invoices: [{ id: 'i1', visit_id: 'v1', patient_id: 'p1', description: 'كشف', amount: 500, due: 500, created_at: '2026-12-20T09:00:00Z' }, { id: 'i2', visit_id: 'v2', patient_id: 'p1', description: 'جلسة', amount: 350, due: 350, created_at: '2026-12-20T10:00:00Z' }],
  services: [], providers: [], visits: [], orders: [], packages: [], appointments: [], availability: [], catalog_unavailable: [], can_manage: false,
  shifts: [], registers: [] };
(async () => {
  const browser = await chromium.launch({ ...(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM } : {}), args: ['--no-sandbox'] });
  try {
    for (const [width, height] of [[390, 700], [1440, 760]]) for (const [name, free] of [['part', { v1: 0, v2: 200 }], ['none', { v1: 0, v2: 0 }], ['no-answer', null]]) {
      const at = width + ' ' + name + ': ', page = await browser.newPage({ viewport: { width, height } }), errors = []; page.on('pageerror', e => errors.push(e.message));
      await page.route('https://reception.test/**', r => r.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>' + CSS + '</style></head><body><main id="view-container"></main></body></html>' }));
      await page.goto('https://reception.test/');
      await page.evaluate(({ d, review, free }) => {
        window.SSMPDAuth = { currentAdmin: { id: 'me', role: 'reception' } };
        window.SSMPDRoles = { canSeeTab: () => true, rolesOf: a => [a.role], hasRole: (a, r) => r === 'reception', hasAnyRole: (a, l) => l.includes('reception') };
        window.__cmds = []; window.__fail = null;
        window.SSMPDDb = { receptionWorkspaces: async () => [{ id: 'w', mode: 'live' }], receptionBootstrap: async () => 'w', receptionSnapshot: async () => JSON.parse(JSON.stringify(d)),
          receptionCommand: async (ws, a, p) => { window.__cmds.push([a, p]); if (window.__fail) throw new Error(window.__fail); return { id: 'x' }; },
          client: { rpc: async (n, a) => n === 'clinic_reception_collect_review' ? { data: review } : n === 'clinic_reception_arrival' && a.p_action === 'due' && free ? { data: { visit_id: a.p_payload.visit_id, credit: free[a.p_payload.visit_id] } } : { error: { message: 'no' } } } };
        try { localStorage.setItem('swnw-reception-guide-v2:me:live', 'done'); } catch (e) {}
      }, { d: DATA, review: REVIEW, free });
      for (const f of ['select-search', 'reception/reception-workspace', 'reception/reception-services', 'reception/reception-collect-review', 'reception/reception-look']) await page.addScriptTag({ path: path.join(ROOT, 'assets/js', f + '.js') });
      await page.evaluate(() => { const M = window.SSMPDReceptionModules, P = M.panel; M.panel = (s, c) => { window.__ctx = c; return P(s, c); }; window.SSMPDReception.render(document.getElementById('view-container')); });
      await page.click('[data-rx-section="operations"]'); await page.waitForFunction(() => window.__ctx);
      const open = (a, id) => page.evaluate(([a, id]) => window.__ctx.act(a, id), [a, id]), amount = page.locator('.rx-modal [name="amount"]'), kept = page.locator('.rx-modal [data-rx-credit-kept]');
      // 1) the review box of «تسجيل تحصيل»
      await open('collect-invoice', 'i1'); await page.waitForSelector('.rbm-tot'); const use = page.locator('[data-rbm-credit]');
      if (name === 'none') { assert.equal(await use.count(), 0, at + 'nothing to offer'); assert.match(await page.locator('[data-rbm-credit-kept]').innerText(), /مدفوع لزيارة تانية لسه مفتوحة أو محجوز لاسترداد/); await page.click('.rx-modal .modal-close'); }
      else {
        if (name === 'part') assert.match(await page.locator('[data-rbm-credit-kept]').innerText(), /لزيارة 12: 200/, at + 'which visit and how much'); else assert.equal(await page.locator('[data-rbm-credit-kept]').count(), 0);
        await use.click(); await page.waitForSelector('.rx-modal select[name="invoice_id"]'); if (name === 'part') await kept.waitFor();
        assert.equal(await page.locator('.rx-modal select[name="invoice_id"]').inputValue(), name === 'part' ? 'i2' : 'i1', at + 'the invoice the server allows'); assert.equal(await amount.inputValue(), name === 'part' ? '200' : '500', at + 'the amount');
        if (name === 'part') {
          // 2) more than allowed is not sent; the allowed amount is
          await amount.fill('300'); await page.click('.rx-modal footer [type="submit"]'); assert.deepEqual(await page.evaluate(() => window.__cmds), [], at + 'nothing sent'); assert.match(await amount.evaluate(e => e.validationMessage), /200/);
          await amount.fill('200'); await page.click('.rx-modal footer [type="submit"]'); await page.waitForFunction(() => window.__cmds.length); const [a, p] = await page.evaluate(() => window.__cmds[0]); assert.deepEqual([a, p.invoice_id, +p.amount], ['credit_apply', 'i2', 200]);
          await page.waitForFunction(() => !document.querySelector('.rx-modal'));
          await open('credit_apply', 'i1'); await kept.waitFor(); assert.match(await kept.innerText(), /مفيش رصيد متاح للزيارة دي/); assert.equal(await amount.inputValue(), '', at + 'no amount for a visit with none'); await page.click('.rx-modal .modal-close');
        } else await page.click('.rx-modal .modal-close');
      }
      // 5) the refusal is on the screen
      await page.evaluate(() => { window.__fail = 'الفاتورة دي مدفوعة بالكامل — ما اتسجلش أي مبلغ. حدّث الشاشة'; window.__cmds = []; }); await open('collect-invoice', 'i1'); await page.waitForSelector('.rbm-tot');
      await page.selectOption('.rx-modal [name="method"]', 'wallet'); await amount.fill('500'); await page.locator('.rx-modal [name="reference"]').fill('T-100'); await page.click('.rx-modal footer [type="submit"]');
      await page.waitForFunction(() => /مدفوعة بالكامل/.test(document.querySelector('.rx-modal [data-rx-status]').textContent)); await page.waitForTimeout(400);
      const box = await page.evaluate(() => { const s = document.querySelector('.rx-modal [data-rx-status]').getBoundingClientRect(), f = document.querySelector('.rx-modal .rx-form>footer').getBoundingClientRect(), m = document.querySelector('.rx-modal .modal').getBoundingClientRect(); return { top: s.top, bottom: s.bottom, foot: f.top, mt: Math.max(0, m.top) }; });
      assert.ok(box.top >= box.mt && box.bottom <= box.foot + 1, at + 'the refusal is above «حفظ» and inside the window ' + JSON.stringify(box));
      if (process.env.SHOT) await page.screenshot({ path: process.env.SHOT + '-' + width + '-' + name + '.png' });
      assert.deepEqual(errors, []); await page.close();
    }
    console.log('PASS own-visit offers (reception, live, 390/1440): only the credit the server allows for the visit is offered, more is not sent, none → said plainly, no answer → old offer; a refusal is seen above «حفظ».');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exit(1); });
