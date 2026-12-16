// ci:fast
// «زكاة المال» (owner 2026-12-12, «طبّقها» after the sample): sono-dashboard tab, super admin / owner only — rules 8/9/10/11.
//  * the math: 2.5% of the net on the hawl day if it reaches the nisab (85 g gold 21k), payments deducted, the Ramadan
//    (hijri) each payment counts for, USD/AED converted at the rate typed, debts subtracted, Alameda = his own capital × rate.
//  * super admin (zakatCtx: isSuper): every control — gold price, each asset amount / currency / rate, the Alameda tick
//    (saveSettings), «+ تسجيل دفعة زكاة» popup with ✕, «إلغاء», Esc, click outside, «حفظ الدفعة» (addPayment, checks),
//    «حذف» (deletePayment), the hawl picker.
//  * not super: the tab says it is the owner's only, nothing loads, no buttons.
//  * tables not created yet: a clear message, the screen still opens.
//  * gold pounds (owner 2026-12-12, «صحيح» on the sample): pounds × 8 g + grams 21k, × the gram price; crypto keeps key 'gold'.
//  * Alameda rate for zakat only (owner 2026-12-12 «نحسب الاميدا علي سعر البنك»): typed rate used, empty = the Alameda tab's
//    rate; saved inside assets as {k:'amidafx', fx}; the Alameda store is never written.
//  * wiring: tab button + pane + scripts in sono-dashboard/index.html, super-only in app.js, «أدوات الإدارة» group.
//  * English digits only.
const { JSDOM } = require(require.resolve('jsdom', { paths: [process.env.SSMPD_TEST_MODULES || process.cwd()] }));
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const root = path.join(__dirname, '..'), R = f => fs.readFileSync(path.join(root, f), 'utf8');
const tick = (ms = 20) => new Promise(r => setTimeout(r, ms));
const near = (a, b) => assert(Math.abs(a - b) < 0.01, a + ' ≈ ' + b);

function boot(saved, payments, opts) {
  opts = opts || {};
  const dom = new JSDOM('<!doctype html><body dir="rtl"><div id="pane-zakat"></div></body>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, calls = [];
  w.confirm = () => true; w.alert = m => calls.push(['alert', m]);
  w.eval(R('sono-dashboard/assets/js/charts.js'));
  let rows = JSON.parse(JSON.stringify(payments || []));
  let n = 0;
  w.SonoZakatStore = {
    loadSettings: async () => { calls.push(['loadSettings']); if (opts.missing) throw new Error('جدول zakat_settings لسه مش موجود في قاعدة البيانات.'); return saved ? JSON.parse(JSON.stringify(saved)) : null; },
    saveSettings: async (sb, s) => { calls.push(['saveSettings', JSON.parse(JSON.stringify(s))]); },
    listPayments: async () => { calls.push(['listPayments']); if (opts.missing) throw new Error('جدول zakat_payments لسه مش موجود في قاعدة البيانات.'); return JSON.parse(JSON.stringify(rows)); },
    addPayment: async (sb, p) => { calls.push(['addPayment', p]); rows.push({ id: 'new' + (n++), paid_on: p.paidOn, amount: p.amount, currency: p.currency, fx_rate: p.fx, amount_egp: p.amountEgp, hawl_year: p.hawl, note: p.note }); },
    deletePayment: async (sb, id) => { calls.push(['deletePayment', id]); rows = rows.filter(r => r.id !== id); }
  };
  w.SonoAmidaStore = { loadSettings: async () => ({ principal: 10000, annualRate: 38, exchangeRate: 60, deduction: 0, partners: [{ name: 'شريك', amount: 50000 }] }) };
  w.SonoAuth = { user: () => ({ name: 'محمد عبدالعال' }) };
  w.eval(R('sono-dashboard/assets/js/render-zakat.js'));
  const el = w.document.getElementById('pane-zakat');
  return { w, el, calls, ctx: Object.assign({ sb: {}, canWrite: true, isSuper: true }, opts.ctx) };
}
const $ = (w, s) => w.document.querySelector(s);
const click = (w, s) => { const b = typeof s === 'string' ? $(w, s) : s; assert(b, 'button ' + s); b.click(); };
const typeIn = (w, node, v) => { node.value = v; node.dispatchEvent(new w.Event('input', { bubbles: true })); };
const pick = (w, node, v) => { node.value = v; node.dispatchEvent(new w.Event('change', { bubbles: true })); };
const noArabicDigits = (w, where) => assert(!/[٠-٩]/.test(w.document.body.textContent), 'English digits only: ' + where);
const kpis = w => [...w.document.querySelectorAll('#zkResults .kpi .val')].map(v => v.textContent.replace(/[^\d,]/g, ''));

(async () => {
  /* ---------- 1) الحساب ---------- */
  const T0 = boot(null, []);
  const Cx = T0.w.SonoRenderZakat._calc;
  {
    const s = Cx.normalize({ goldPrice: 5920, includeAmida: true, assets: [
      { k: 'cash', amount: 1200000, cur: 'EGP' }, { k: 'sono', amount: 900000, cur: 'EGP' }, { k: 'gold', amount: 3000, cur: 'USD', fx: 50 }, { k: 'debts', amount: 100000, cur: 'EGP' }] });
    const r = Cx.calc(s, 600000, 45000);
    near(r.net, 2750000); near(r.nisab, 503200); near(r.due, 68750); near(r.remaining, 23750); assert.equal(Math.round(r.pct), 65); assert.equal(r.reached, true);
    near(Cx.calc(Object.assign({}, s, { includeAmida: false }), 600000, 0).due, 53750);
    near(Cx.calc(s, 600000, 80000).extra, 11250);
    const low = Cx.calc(Cx.normalize({ goldPrice: 5920, assets: [{ k: 'cash', amount: 400000 }] }), 0, 0);
    assert.equal(low.reached, false); assert.equal(low.due, 0);
    // gold pounds: 2 pounds = 16 g × 5,920 = 94,720; grams add on; no price → 0
    assert.equal(Cx.POUND_GRAMS, 8);
    const gp = Cx.normalize({ goldPrice: 5920, assets: [{ k: 'goldpcs', pounds: 2, grams: 4 }, { k: 'gold', amount: 1000, cur: 'EGP' }] });
    const plain = o => JSON.parse(JSON.stringify(o));   // objects made inside the jsdom window: compare as plain data
    assert.deepEqual(plain(gp.assets.find(a => a.k === 'goldpcs')), { k: 'goldpcs', pounds: 2, grams: 4 });
    near(Cx.toEgp({ k: 'goldpcs', pounds: 2, grams: '' }, 5920), 94720);
    near(Cx.calc(gp, 0, 0).plus, 20 * 5920 + 1000);
    assert.equal(Cx.toEgp({ k: 'goldpcs', pounds: 2 }, 0), 0);
    assert.deepEqual(plain(Cx.normalize({}).assets.find(a => a.k === 'goldpcs')), { k: 'goldpcs', pounds: '', grams: '' });
    // Alameda rate for zakat only
    const AM = { usd: 176000, fx: 86 };
    near(Cx.amidaEgpOf(Cx.normalize({ assets: [] }), AM), 15136000);
    const az = Cx.normalize({ assets: [{ k: 'amidafx', fx: 54.19 }] });
    assert.equal(az.amidaFx, 54.19); near(Cx.amidaEgpOf(az, AM), 9537440);
    assert.equal(Cx.amidaEgpOf(az, null), 0);
    assert.deepEqual(plain(Cx.toSave(az).assets.find(a => a.k === 'amidafx')), { k: 'amidafx', fx: 54.19 });
    assert(!Cx.toSave(Cx.normalize({})).assets.some(a => a.k === 'amidafx'), 'nothing saved when empty');
    assert(!('amidaFx' in Cx.toSave(az)), 'only the store shape is saved');
    near(Cx.toEgp({ amount: 1000, cur: 'AED', fx: 13.5 }), 13500); assert.equal(Cx.toEgp({ amount: 1000, cur: 'USD', fx: '' }), 0);
    // the Ramadan a payment counts for (Ramadan 1448 ≈ 8 Feb 2027, Eid ≈ 9 Mar 2027)
    assert.equal(Cx.hawlOf('2026-12-12'), 1448); assert.equal(Cx.hawlOf('2027-02-20'), 1448);
    assert.equal(Cx.hawlOf('2027-03-12'), 1448, 'with Eid → the Ramadan just ended'); assert.equal(Cx.hawlOf('2027-03-25'), 1449); assert.equal(Cx.hawlOf('2027-06-01'), 1449);
    assert.equal(Cx.tabularHijri(new Date(Date.UTC(2026, 11, 12))).y, 1448, 'fallback calendar');
    assert.equal(Cx.RATE, 2.5); assert.equal(Cx.NISAB_GRAMS, 85);
  }

  /* ---------- 2) السوبر أدمن: كل الزراير ---------- */
  const today = new Date(); const tIso = new Date(Date.UTC(today.getFullYear(), today.getMonth(), today.getDate())).toISOString().slice(0, 10);
  const H = Cx.hawlOf(tIso);
  const saved = { goldPrice: 5920, goldDate: '2026-12-12', includeAmida: true, assets: [
    { k: 'cash', amount: 1200000, cur: 'EGP' }, { k: 'sono', amount: 900000, cur: 'EGP' }, { k: 'zamzam', amount: '', cur: 'EGP' },
    { k: 'gold', amount: 150000, cur: 'EGP' }, { k: 'debts', amount: 100000, cur: 'EGP' }] };
  const payments = [
    { id: 'p1', paid_on: '2026-10-03', amount: 15000, currency: 'EGP', fx_rate: 1, amount_egp: 15000, hawl_year: H, note: '' },
    { id: 'p2', paid_on: '2026-11-09', amount: 800, currency: 'AED', fx_rate: 12.5, amount_egp: 10000, hawl_year: H, note: 'درهم' },
    { id: 'p3', paid_on: '2026-12-02', amount: 20000, currency: 'EGP', fx_rate: 1, amount_egp: 20000, hawl_year: H, note: '' },
    { id: 'old', paid_on: '2025-12-01', amount: 30000, currency: 'EGP', fx_rate: 1, amount_egp: 30000, hawl_year: H - 1, note: 'السنة اللي فاتت' }];
  {
    const T = boot(saved, payments);
    const { w, el, calls } = T;
    await w.SonoRenderZakat.render(el, T.ctx); await tick();
    assert(!$(w, '.notice'), 'no error');
    assert(new RegExp('رمضان ' + H).test($(w, '#zkHead').textContent) && /بالجنيه/.test($(w, '#zkHead').textContent), 'hawl line');
    assert.deepEqual(kpis(w), ['68,750', '45,000', '23,750', '503,200'], 'due / paid / remaining / nisab');
    assert.equal($(w, '#zkBar').getAttribute('aria-valuenow'), '65');
    assert(/600,000/.test($(w, '#zkAmidaEgp').textContent) && /\$10,000 ×/.test($(w, '#zkAmidaRow').textContent) && $(w, '#zkAmidaFx').placeholder === '60', 'Alameda: his capital only × rate');
    assert(/2,750,000/.test($(w, '#zkNet').textContent));
    const ptxt = $(w, '#zkPays').textContent;
    assert(/03\/10\/2026/.test(ptxt) && /800 درهم/.test(ptxt) && /بسعر 12.5/.test(ptxt) && /10,000 ج/.test(ptxt) && /45,000 ج/.test(ptxt) && !/السنة اللي فاتت/.test(ptxt), 'this hawl payments + total');
    noArabicDigits(w, 'loaded');

    // gold price → nisab
    typeIn(w, $(w, '#zkGold'), '6000');
    assert.equal(kpis(w)[3], '510,000');
    pick(w, $(w, '#zkGoldDate'), '2026-12-13');
    // amounts / currency / rate
    const rows = [...w.document.querySelectorAll('.zkRow')];
    assert.equal(rows.length, 6);
    assert(rows[3].classList.contains('zkPcs') && /الدهب اللي شايله/.test(rows[3].textContent), 'gold row');
    assert(/الكريبتو/.test(rows[4].textContent), 'crypto row keeps the old amount');
    typeIn(w, rows[0].querySelector('.zkAmt'), '1300000');
    assert.equal(kpis(w)[0], '71,250', 'cash +100,000 → due +2,500');
    const goldRow = rows[4];
    assert(goldRow.querySelector('.zkFx').disabled, 'rate off for EGP');
    pick(w, goldRow.querySelector('.zkCur'), 'USD');
    assert(!goldRow.querySelector('.zkFx').disabled, 'rate on for USD');
    typeIn(w, goldRow.querySelector('.zkAmt'), '3000');
    assert(/اكتب سعر الصرف/.test(goldRow.textContent), 'asks for the rate');
    typeIn(w, goldRow.querySelector('.zkFx'), '50');
    assert(/150,000 ج/.test(goldRow.textContent)); assert.equal(kpis(w)[0], '71,250');
    // Alameda tick
    const am = $(w, '#zkAmidaOn'); am.checked = false; am.dispatchEvent(new w.Event('change'));
    assert.equal(kpis(w)[0], '56,250'); assert(/مش محسوب/.test($(w, '#zkAmidaEgp').textContent));
    am.checked = true; am.dispatchEvent(new w.Event('change'));
    assert.equal(kpis(w)[0], '71,250');
    // gold pounds: 2 pounds + 4 g = 20 g × 6,000 = 120,000 → due +3,000
    const pcs = rows[3];
    assert.equal(pcs.querySelector('.zkEgp').textContent, '—');
    typeIn(w, pcs.querySelector('.zkPounds'), '2');
    assert(/96,000 ج/.test(pcs.textContent) && /16 جرام عيار 21/.test(pcs.textContent), '2 pounds = 16 g');
    typeIn(w, pcs.querySelector('.zkGrams'), '4');
    assert(/120,000 ج/.test(pcs.textContent)); assert.equal(kpis(w)[0], '74,250');
    typeIn(w, $(w, '#zkGold'), '');
    assert(/اكتب سعر الجرام فوق/.test(pcs.textContent), 'asks for the gram price');
    typeIn(w, $(w, '#zkGold'), '6000');
    assert.equal(kpis(w)[0], '74,250');
    // Alameda rate for zakat only: $10,000 × 60 → × 50 = 500,000 → due −2,500; empty → back to 60
    const ax = $(w, '#zkAmidaFx');
    assert(ax && ax.placeholder === '60', 'placeholder = the Alameda tab rate');
    assert(/فاضي = بسعر تاب الأميدا 60/.test($(w, '#zkAmidaFxNote').textContent));
    typeIn(w, ax, '50');
    assert.equal(kpis(w)[0], '71,750'); assert(/500,000 ج/.test($(w, '#zkAmidaEgp').textContent));
    assert(/بسعر 50 للزكاة بس/.test($(w, '#zkAmidaFxNote').textContent) && /سعر تاب الأميدا 60 زي ما هو/.test($(w, '#zkAmidaFxNote').textContent));
    typeIn(w, ax, '');
    assert.equal(kpis(w)[0], '74,250');
    typeIn(w, ax, '50');
    await tick(800);
    const sv = calls.filter(c => c[0] === 'saveSettings').pop();
    assert(sv, 'saveSettings called');
    assert.equal(sv[1].goldPrice, 6000); assert.equal(sv[1].goldDate, '2026-12-13'); assert.equal(sv[1].includeAmida, true);
    assert.deepEqual(sv[1].assets.find(a => a.k === 'gold'), { k: 'gold', amount: 3000, cur: 'USD', fx: 50 });
    assert.deepEqual(sv[1].assets.find(a => a.k === 'goldpcs'), { k: 'goldpcs', pounds: 2, grams: 4 });
    assert.deepEqual(sv[1].assets.find(a => a.k === 'amidafx'), { k: 'amidafx', fx: 50 });
    assert(!calls.some(c => /^amida/i.test(c[0])), 'the Alameda store is never written');
    typeIn(w, ax, '');

    // add payment popup: ✕, cancel, Esc, outside
    click(w, '#zkAddPay'); assert($(w, '#zkPayModal')); click(w, '#zkPayClose'); assert(!$(w, '#zkPayModal'), '✕ closes');
    click(w, '#zkAddPay'); click(w, '#zkPayCancel'); assert(!$(w, '#zkPayModal'), 'cancel closes');
    click(w, '#zkAddPay'); w.document.dispatchEvent(new w.KeyboardEvent('keydown', { key: 'Escape' })); assert(!$(w, '#zkPayModal'), 'Esc closes');
    click(w, '#zkAddPay'); $(w, '#zkPayModal').click(); assert(!$(w, '#zkPayModal'), 'outside closes');
    // save: checks
    click(w, '#zkAddPay');
    assert.equal($(w, '#zkPDate').value, tIso); assert.equal($(w, '#zkPHawl').value, String(H));
    click(w, '#zkPaySave'); await tick();
    assert(/اكتب المبلغ/.test($(w, '#zkPMsg').textContent)); assert(!calls.some(c => c[0] === 'addPayment'));
    typeIn(w, $(w, '#zkPAmt'), '200'); pick(w, $(w, '#zkPCur'), 'USD');
    click(w, '#zkPaySave'); await tick();
    assert(/سعر الصرف/.test($(w, '#zkPMsg').textContent));
    typeIn(w, $(w, '#zkPFx'), '50');
    assert(/10,000 ج/.test($(w, '#zkPPreview').textContent));
    typeIn(w, $(w, '#zkPNote'), 'تجربة'); $(w, '#zkPNote').value = 'تجربة';
    click(w, '#zkPaySave'); await tick(50);
    const ad = calls.find(c => c[0] === 'addPayment');
    assert(ad, 'addPayment called');
    assert.equal(ad[1].amount, 200); assert.equal(ad[1].currency, 'USD'); assert.equal(ad[1].fx, 50); assert.equal(ad[1].amountEgp, 10000);
    assert.equal(ad[1].hawl, H); assert.equal(ad[1].paidOn, tIso); assert.equal(ad[1].note, 'تجربة'); assert.equal(ad[1].createdBy, 'محمد عبدالعال');
    assert(!$(w, '#zkPayModal'), 'closed after save');
    assert.equal(kpis(w)[1], '55,000'); assert(/200 دولار/.test($(w, '#zkPays').textContent));
    // a payment after Eid can be moved to another Ramadan from the picker
    click(w, '#zkAddPay');
    pick(w, $(w, '#zkPDate'), '2027-06-01'); assert.equal($(w, '#zkPHawl').value, String(Cx.hawlOf('2027-06-01')));
    pick(w, $(w, '#zkPHawl'), String(H)); pick(w, $(w, '#zkPDate'), '2027-07-01'); assert.equal($(w, '#zkPHawl').value, String(H), 'a picked hawl stays');
    click(w, '#zkPayClose');

    // delete
    click(w, $(w, '.zkDelPay[data-id="p1"]')); await tick();
    assert(calls.some(c => c[0] === 'deletePayment' && c[1] === 'p1'));
    assert.equal(kpis(w)[1], '40,000');

    // hawl picker (payments from last year exist)
    const hp = $(w, '#zkHawl'); assert(hp, 'hawl picker');
    pick(w, hp, String(H - 1));
    assert(/السنة اللي فاتت/.test($(w, '#zkPays').textContent) && /30,000/.test($(w, '#zkResults').textContent), 'last year paid only');
    pick(w, hp, String(H));
    assert.equal(kpis(w).length, 4);
    noArabicDigits(w, 'after edits');
  }

  /* ---------- 3) مش سوبر أدمن ---------- */
  {
    const T = boot(saved, payments, { ctx: { isSuper: false } });
    const { w, el, calls } = T;
    await w.SonoRenderZakat.render(el, T.ctx); await tick();
    assert(/للمالك بس/.test(el.textContent)); assert(!$(w, 'button') && !$(w, 'input'));
    assert(!calls.some(c => c[0] === 'loadSettings' || c[0] === 'listPayments'), 'nothing loaded');
  }

  /* ---------- 4) الجداول لسه ما اتعملتش ---------- */
  {
    const T = boot(null, [], { missing: true });
    const { w, el } = T;
    await w.SonoRenderZakat.render(el, T.ctx); await tick();
    assert(/لسه مش موجود/.test($(w, '.notice').textContent), 'clear message');
    assert($(w, '#zkAddPay') && $(w, '#zkGold'), 'screen still opens');
    assert.equal($(w, '#zkGold').value, '5920', 'default gold price');
  }

  /* ---------- 5) الربط ---------- */
  {
    const html = R('sono-dashboard/index.html'), app = R('sono-dashboard/assets/js/app.js'), ws = R('sono-dashboard/assets/js/workspace-ui.js');
    assert(/<button role="tab" data-t="zakat"[^>]*id="tabZakat">زكاة المال<\/button>/.test(html));
    assert(/<section class="tabpane hide" id="pane-zakat"><\/section>/.test(html));
    assert(/assets\/js\/zakat-store\.js\?v=/.test(html) && /assets\/js\/render-zakat\.js\?v=/.test(html));
    assert(html.indexOf('render-zakat.js') > html.indexOf('charts.js') && html.indexOf('render-zakat.js') > html.indexOf('amida-store.js'));
    assert(/const SENSITIVE_TABS = \['amida', 'dist', 'zakat'\];/.test(app) && /const SUPER_ONLY_TABS = \['zakat'\];/.test(app));
    assert(/if \(SUPER_ONLY_TABS\.includes\(t\)\) return !!RO\.isSuper\(AU\.user\(\)\);/.test(app));
    assert(/zakat: 'pane-zakat'/.test(app) && /zakat: \(\) => root\.SonoRenderZakat\.render\(el, zakatCtx\(\)\)/.test(app) && /NO_DATA_NEEDED = \['dist', 'roi', 'amida', 'zakat'\]/.test(app));
    assert(/\['tools','أدوات الإدارة',\['sch','dist','amida','zakat'\]\]/.test(ws));
    // nothing removed (rule 11): the Alameda tab is still there
    assert(/id="tabAmida"/.test(html) && /amida: \(\) => root\.SonoRenderAmida\.render/.test(app));
    const sql = R('supabase/migrations/20261212950000_sono_zakat.sql');
    assert(/zakat_settings/.test(sql) && /zakat_payments/.test(sql) && (sql.match(/legacy_dashboard\.is_super\(\)/g) || []).length >= 4, 'owner-only RLS');
  }

  console.log('PASS sono zakat: math (2.5%, nisab 85g, hawl by Ramadan), every control as super admin (✕/cancel/Esc/outside, save, delete, hawl), owner-only, missing tables, wiring, English digits.');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
