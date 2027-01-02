// ci:fast
// «دورة الشراء» in a real browser, through the loader in approvals-banner.js, with a stand-in server: switched off nothing is loaded or shown; the invoice with a registered and a new item;
// the sale price as suggested and changed; the receipt with a smaller quantity; no money on the nursing screens; the return and its approval; ← ✕ and Esc; no sideways scroll at 390 and 1280.
// SHOTS=<folder> also writes pictures. Invented data only.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), { chromium } = require('playwright');
const root = path.resolve(__dirname, '..'), shots = process.env.SHOTS, P = '.pur-full ';
const LINES = [{ id: 'l1', item: 'سرنجة تجريبية', unit: 'قطعة', pack_unit: 'علبة', units: 100, quantity: 500, package_cost: 240, amount: 1200, received: null, waiting: 0, returned: 0, left: 0, price_state: '' },
  { id: 'l2', item: 'أمبول تجريبي', unit: 'أمبول', pack_unit: 'علبة', units: 10, quantity: 30, package_cost: 320, amount: 960, received: null, waiting: 0, returned: 0, left: 0, price_state: 'pending', is_new: true, track_lots: true }];
(async () => {
  const css = [...fs.readFileSync(root + '/index.html', 'utf8').matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m => m[1]);
  const lazy = [...fs.readFileSync(root + '/index.html', 'utf8').matchAll(/src="(assets\/js\/[^"?]*lazy[^"?]*\.js)/g)].map(m => m[1]);
  assert.equal(lazy.length, 1, 'the lazy loader of the dashboard');
  const html = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${css.map(c => `<link rel="stylesheet" href="${c}">`).join('')}</head><body><nav id="tabs-bar"></nav><div><button type="button" data-inv-direct-invoice>فاتورة مورد مباشرة</button></div><div class="nd"><button type="button" data-nd="myuse">استهلاكي</button></div></body></html>`;
  const browser = await chromium.launch(process.env.PW_CHROMIUM ? { executablePath: process.env.PW_CHROMIUM, args: ['--no-sandbox'] } : {}), errors = [];
  async function start(width, role, on, order) {
    const page = await browser.newPage({ viewport: { width, height: width > 600 ? 900 : 844 }, deviceScaleFactor: 2 }), asked = [];
    page.on('pageerror', e => errors.push(role + ': ' + e.message)); page.on('request', r => asked.push(r.url()));
    await page.route('http://pur.test/**', r => { const u = decodeURIComponent(new URL(r.request().url()).pathname); if (u === '/') return r.fulfill({ contentType: 'text/html; charset=utf-8', body: html });
      const f = path.join(root, u); return fs.existsSync(f) ? r.fulfill({ path: f }) : r.fulfill({ status: 404, body: '' }); });
    await page.goto('http://pur.test/');
    await page.evaluate(([role, on, order, lines]) => {
      const can = { record: role === 'general_manager', price: role === 'financial_manager', receive: role === 'head_nursing', return: role === 'head_nursing', return_review: role !== 'head_nursing' }, money = role !== 'head_nursing';
      window.calls = []; window.fail = '';
      const strip = l => { const x = { ...l }; if (!money) { delete x.package_cost; delete x.amount; } return x; };
      const make = () => ({ id: 'o1', no: 7, status: 'recorded', supplier: 'مورد تجريبي', reference: 'ت-7', invoice_date: '2026-12-30', store: 'مخزن تجريبي', recorded_by: 'مسجّل تجريبي', recorded_at: '2026-12-30T10:00:00Z', mine: role === 'general_manager', items: 2, names: 'سرنجة تجريبية، أمبول تجريبي', prices_waiting: 1, return_state: null,
        returns: [], lines: lines.map(strip), can, money, can_review_return: can.return_review, ...(money ? { total: 2160, posted: null, returned_amount: 0, supplier_id: 's1' } : {}) });
      const O = order ? [make()] : [];
      if (order === 'return') Object.assign(O[0], { status: 'received', posted: 1920, return_state: 'waiting', returns: [{ id: 'r1', status: 'pending', by: 'ممرض تجريبي', mine: false, reason: 'تالف', amount: 960, lines: [{ item: 'أمبول تجريبي', unit: 'أمبول', quantity: 30 }] }] });
      const items = [{ item_id: 'i1', name: 'كانيولا تجريبية', unit: 'قطعة', cost: 14, percent: 100, suggested: 28, medicine: false, supplier: 'مورد تجريبي', no: 7, by: 'مسجّل تجريبي', mine: false }, { item_id: 'i2', name: 'أمبول تجريبي', unit: 'أمبول', cost: 32, suggested: 32, medicine: true, supplier: 'مورد تجريبي', no: 7, by: 'مسجّل تجريبي', mine: false }];
      window.SSMPDDb = { client: { rpc: async (name, a) => { a = JSON.parse(JSON.stringify(a || {})); window.calls.push([a.p_action, a.p]); if (name !== 'purchase_cycle') return { data: null };
        if (window.fail) { const m = window.fail; window.fail = ''; return { error: { message: m } }; }
        const A = a.p_action, p = a.p, copy = v => ({ data: JSON.parse(JSON.stringify(v)) });
        if (A === 'status') return copy(on ? { on: true, can, branch: 'فرع تجريبي', waiting: { receive: can.receive ? 1 : 0, price: can.price ? items.length : 0, return_review: order === 'return' ? 1 : 0 } } : { on: false });
        if (A === 'list') return copy({ can, money, orders: O }); if (A === 'order') return copy(O[0]); if (A === 'prices') return copy({ can, items });
        if (A === 'context') return copy({ today: '2026-12-31', suppliers: [{ id: 's1', name: 'مورد تجريبي' }], stores: [{ id: 'k1', name: 'مخزن تجريبي' }], categories: ['مستلزمات'], items: [{ id: 'i9', name: 'سرنجة تجريبية', unit: 'قطعة', pack_unit: 'علبة', units: 100 }] });
        if (A === 'record') { O.push(make()); return copy(O[0]); }
        if (A === 'price') { items.splice(items.findIndex(i => i.item_id === p.item_id), 1); return copy({}); }
        if (A === 'receive') { O[0].status = 'received'; p.lines.forEach(x => { const l = O[0].lines.find(y => y.id === x.line_id); l.received = l.left = x.quantity; l.reason = x.reason; }); return copy({ id: 'o1' }); }
        if (A === 'return') { O[0].return_state = 'waiting'; O[0].returns = [{ id: 'r1', status: 'pending', by: 'أنا', mine: true, reason: p.reason, lines: [{ item: 'سرنجة تجريبية', unit: 'قطعة', quantity: p.lines[0].quantity }] }]; return copy({ id: 'o1' }); }
        if (A === 'return_review') { O[0].return_state = 'all'; O[0].returned_amount = 960; Object.assign(O[0].returns[0], { status: 'approved', reviewed_by: 'مراجع تجريبي' }); return copy({ id: 'o1' }); } } } };
      window.SSMPDAuth = { currentAdmin: { id: 'a-' + role, role } };
    }, [role, on, order, LINES]);
    for (const f of ['assets/js/money-format.js', 'assets/js/toast.js', lazy[0], 'assets/js/approvals-banner.js']) await page.addScriptTag({ url: 'http://pur.test/' + f });
    if (on) { await page.waitForFunction(() => window.SSMPDPurchaseCycle); await page.evaluate(() => document.fonts.ready); } else await page.waitForTimeout(600);
    page.sent = a => page.evaluate(a => window.calls.filter(c => c[0] === a).map(c => c[1]), a); page.asked = asked;
    page.look = async n => {
      const bad = await page.evaluate(() => { const vw = document.documentElement.clientWidth; return [...document.querySelectorAll('.pur-full *')].filter(e => { const r = e.getBoundingClientRect(); return r.width && (r.left < -1 || r.right > vw + 1); }).map(e => e.className || e.tagName); });
      assert.deepEqual(bad, [], n + ' ' + width + ': nothing outside the screen');
      const low = await page.evaluate(() => [...document.querySelectorAll('.pur button, .pur select, .pur input:not([type=checkbox])')].filter(e => e.offsetParent && e.getBoundingClientRect().height < 43.5).map(e => e.textContent || e.name)); assert.deepEqual(low, [], n + ': every target is 44px');
      assert((await page.locator(P + '.calm-btn.primary:visible').count()) <= 1, n + ': one filled button');
      const at = await page.evaluate(() => { const b = document.querySelector('.pur-full [data-pur=back]').getBoundingClientRect(), x = document.querySelector('.pur-full [data-pur=close]').getBoundingClientRect(); return b.left > x.left; }); assert(at, n + ': the back arrow is on the right, ✕ on the left');
      if (shots) await page.screenshot({ path: `${shots}/${n}-${width}.png`, fullPage: true });
    };
    return page;
  }
  try {
    for (const width of [390, 1280]) {
      // off, or a role with no step: no file, no bar, no button
      let p = await start(width, 'general_manager', false); assert.equal((await p.sent('status')).length, 1); assert.equal(p.asked.filter(u => /purchase-cycle/.test(u)).length, 0, 'off: the files are not even asked for'); assert.equal(await p.locator('[data-pur-entry],[data-pur-bar]').count(), 0); await p.close();
      p = await start(width, 'reception', false); assert.equal((await p.sent('status')).length, 0, 'the desk does not ask'); await p.close();

      // 1) record
      p = await start(width, 'general_manager', true); assert.equal(await p.locator('[data-inv-direct-invoice]').count(), 1, 'the button that was there stays');
      await p.click('div > [data-pur-entry] >> nth=0'); await p.locator(P + '[data-pur=record]').click(); await p.locator(P + '[name=supplier]').waitFor();
      await p.click(P + '[data-pur=save]'); assert.match(await p.textContent(P + '.pur-err'), /اختر المورد/); await p.selectOption(P + '[name=supplier]', 's1'); assert.equal(await p.locator(P + '.pur-err').count(), 0, 'the message goes when it is answered'); await p.fill(P + '[name=reference]', 'ت-7');
      await p.click(P + '[data-pur=add]'); await p.click(P + '[data-pur=put]'); assert.match(await p.textContent(P + '.pur-err'), /اختر الصنف/);
      await p.fill(P + '[name=item]', 'سرنجة تجريبية'); await p.fill(P + '[name=packs]', '٥'); await p.fill(P + '[name=cost]', '240'); assert.match(await p.textContent(P + '[data-pur-piece]'), /2\.4.*1,200/); await p.click(P + '[data-pur=put]');
      await p.click(P + '[data-pur=add]'); await p.click(P + '[data-pur=kind][data-id=new]'); await p.fill(P + '[name=name]', 'أمبول تجريبي'); await p.check(P + '[name=medicine]'); await p.fill(P + '[name=unit]', 'أمبول'); await p.fill(P + '[name=units]', '10'); await p.fill(P + '[name=packs]', '3'); await p.fill(P + '[name=cost]', '320'); await p.look('1b-item'); await p.click(P + '[data-pur=put]');
      assert.match(await p.textContent(P + '.pur-sum'), /2,160/); await p.look('1-record');
      await p.evaluate(() => { window.fail = 'رقم الفاتورة مسجّل من قبل لهذا المورد'; }); await p.click(P + '[data-pur=save]'); await p.locator(P + '.pur-err').waitFor(); assert.equal(await p.inputValue(P + '[name=reference]'), 'ت-7', 'a refusal keeps what was typed');
      await p.click(P + '[data-pur=save]'); await p.locator(P + '.pur-track').waitFor(); let s = await p.sent('record'); assert.equal(s.length, 2); assert.equal(s[0].token, s[1].token, 'the second try carries the same token');
      assert.deepEqual(s[1].lines, [{ packs: 5, package_cost: 240, item_id: 'i9' }, { packs: 3, package_cost: 320, new: { name: 'أمبول تجريبي', unit: 'أمبول', pack_unit: 'علبة', units: 10, category: 'أدوية', medicine: true, track_lots: false } }]);
      assert.equal(await p.locator(P + '[data-pur=receive]').count(), 0, 'who recorded is not offered the receipt'); await p.look('1c-order'); await p.keyboard.press('Escape'); await p.locator(P + '.calm-hero').waitFor(); await p.click(P + '[data-pur=close]'); assert.equal(await p.locator('.pur-full').count(), 0); await p.close();

      // the sale price
      p = await start(width, 'financial_manager', true, 'open'); await p.locator('[data-pur-bar] button').click(); await p.click(P + '[data-pur=prices]'); await p.locator('[data-pur-price=i1]').waitFor(); await p.look('2-price');
      assert.equal(await p.locator('[data-pur-price=i2] [data-pur=edit]').count(), 0, 'a medicine: no change of price'); await p.click('[data-pur-price=i1] [data-pur=edit]'); await p.fill(P + '[name=price]', '10'); assert.match(await p.textContent(P + '[data-pur-gain]'), /أقل من سعر الشراء/); await p.fill(P + '[name=price]', '25'); assert.match(await p.textContent(P + '[data-pur-gain]'), /11/);
      await p.click('[data-pur-price=i1] [data-pur=approve]'); await p.waitForFunction(() => document.querySelectorAll('[data-pur-price]').length === 1); await p.click('[data-pur-price=i2] [data-pur=approve]'); await p.locator(P + '.calm-empty').waitFor();
      assert.deepEqual(await p.sent('price'), [{ item_id: 'i1', cost: 14, mode: 'fixed', price: 25 }, { item_id: 'i2', cost: 32, mode: 'suggested' }]); await p.close();

      // 2) receive, 3) return
      p = await start(width, 'head_nursing', true, 'open'); assert.equal(await p.locator('.nd [data-pur-entry]').count(), 1, 'the way in from the nursing screen'); await p.locator('[data-pur-bar] button').click(); await p.click(P + '[data-pur=order]'); await p.locator(P + '[data-pur=receive]').waitFor(); assert.doesNotMatch(await p.textContent('.pur-full'), /ج\.م/, 'no money for nursing');
      await p.click(P + '[data-pur=receive]'); await p.fill('[data-pur-line=l1] [name=got]', '6'); await p.click(P + '[data-pur=receive-save]'); assert.match(await p.textContent(P + '.pur-err'), /أكبر من الفاتورة/); await p.fill('[data-pur-line=l1] [name=got]', '4'); await p.click(P + '[data-pur=receive-save]'); assert.match(await p.textContent(P + '.pur-err'), /سبب اختلاف/);
      await p.fill('[data-pur-line=l1] [name=reason]', 'وصلت 4 علب'); await p.click(P + '[data-pur=receive-save]'); assert.match(await p.textContent(P + '.pur-err'), /تاريخ انتهاء/); await p.fill('[data-pur-line=l2] [name=expiry]', '2030-01-31'); await p.look('3-receive'); await p.click(P + '[data-pur=receive-save]'); await p.locator(P + '[data-pur=ret]').waitFor();
      s = (await p.sent('receive'))[0]; assert(s.token); assert.deepEqual(s.lines, [{ line_id: 'l1', quantity: 400, reason: 'وصلت 4 علب', expiry_date: null, lot_number: '' }, { line_id: 'l2', quantity: 30, reason: '', expiry_date: '2030-01-31', lot_number: '' }]);
      await p.click(P + '[data-pur=ret]'); await p.fill('[data-pur-line=l1] [name=back]', '401'); await p.fill(P + '[name=why]', 'تالف'); await p.click(P + '[data-pur=ret-save]'); assert.match(await p.textContent(P + '.pur-err'), /أكبر من المتاح/); await p.fill('[data-pur-line=l1] [name=back]', '100'); await p.look('4-return'); await p.click(P + '[data-pur=ret-save]'); await p.locator(P + '.calm-note.wait').waitFor();
      assert.deepEqual((await p.sent('return'))[0].lines, [{ line_id: 'l1', quantity: 100 }]); assert.equal(await p.locator(P + '[data-pur=ret-ok]').count(), 0, 'who recorded the return is not offered its approval'); await p.close();
      p = await start(width, 'general_manager', true, 'return'); await p.locator('[data-pur-bar] button').click(); await p.click(P + '[data-pur=order]'); await p.locator(P + '[data-pur=ret-ok]').waitFor(); await p.click(P + '[data-pur=ret-ok]'); assert.match(await p.textContent(P + '.pur-err'), /ملاحظة/); await p.fill(P + '[name=note]', 'تمت المراجعة'); await p.look('5-return-approval');
      await p.click(P + '[data-pur=ret-ok]'); await p.locator(P + '.calm-note.ok').waitFor(); assert.deepEqual((await p.sent('return_review'))[0], { order_id: 'o1', return_id: 'r1', approve: true, note: 'تمت المراجعة' }); assert.equal(await p.locator(P + '[data-pur=supplier]').count(), 1, 'and from here to the supplier\'s account'); await p.close();
    }
    assert.deepEqual(errors, []);
  } finally { await browser.close(); }
  console.log('purchase-cycle-ui passed');
})().catch(e => { console.error(e); process.exit(1); });
