// Renders the real approvals window («للمراجعة النهاردة» from the orange button) with two made-up pending «مصروف أو أصل ثابت» requests
// (20261219350000), opens «تفاصيل» on the first, then screenshots desktop + phone. Fake data only.
const fs = require('fs'), path = require('path');
const R = path.resolve(__dirname, '../../../..'), OUT = __dirname;
const { JSDOM } = require(path.join(R, 'node_modules/jsdom'));
const { chromium } = require('playwright');
const read = (f) => fs.readFileSync(path.join(R, f), 'utf8');
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 40));
const base = { source: 'asset_classification', rpc: 'clinic_finance_asset_choice', action: 'review', note_required: true, approve_blocked: null, status: 'pending', at: '2026-12-19T10:20:00Z' };
const reqs = [
  { ...base, id: 'a1', kind: 'asset', choice: 'asset', funding: 'supplier', name: 'جهاز رسم قلب', amount: 45000, cost: 45000, supplier: 'شركة النور للأجهزة الطبية', supplier_ref: 'INV-1163',
    by: 'المحاسب (مثال)', mine: false, debit: '1211', credit: '2111', type: 'أجهزة طبية', life_years: 6, months: 72, monthly: 625, edited: false },
  { ...base, id: 'a2', kind: 'expense', choice: 'expense', funding: 'cash', name: 'مروحة سقف', amount: 1200, cost: 1200, by: 'أنت', mine: true, debit: '05040201', credit: '1111',
    expense_account: '05040201', expense_name: 'مصاريف صيانة' }];
(async () => {
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window;
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'financial_manager' } }; w.SSMPDRoles = { rolesOf: (a) => [a.role] }; w.SSMPDToast = { show() {} };
  w.SSMPDDb = { client: { rpc: (n) => Promise.resolve({ data: n === 'clinic_review_inbox' ? { visible: true, can_review: true, shifts: [], handovers: [], open_shifts: [], counts: { requests: 1, total: 1 }, requests: reqs } : {}, error: null }) } };
  w.eval(read('assets/js/money-format.js')); w.eval(read('assets/js/today/today-review-details.js')); w.eval(read('assets/js/today/today-review-inbox.js')); w.eval(read('assets/js/approvals-banner.js'));
  await tick(80); w.SSMPDApprovalsBanner.tick(); await tick(40);
  const bar = w.document.querySelector('[data-apb]') ? w.document.querySelector('[data-apb]').outerHTML : '';
  w.SSMPDApprovalsBanner.open(); await tick(80);
  const m = w.document.querySelector('[data-apb-modal]'); m.querySelector('[data-tri-details]').click(); await tick(200);
  w.SSMPDApprovalsBanner.stop(); w.SSMPDReviewInbox.stop();
  const box = m.querySelector('.apb-box').outerHTML;
  const b64 = (f) => fs.readFileSync(path.join(R, 'assets/fonts', f)).toString('base64');
  const css = ['assets/css/approvals-banner.css', 'assets/css/today-review-inbox.css', 'assets/css/today-review-details.css'].map(read).join('\n');
  const page = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>عينة — تنبيه الأصول</title><style>
@font-face{font-family:"Hiragino Kaku";src:url(data:font/woff2;base64,${b64('Hiragino-W3.woff2')}) format("woff2");font-weight:400}
@font-face{font-family:"Hiragino Kaku";src:url(data:font/woff2;base64,${b64('Hiragino-W6.woff2')}) format("woff2");font-weight:700}
:root{--c-positive:#00B0BD;--c-primary:#0F369D;--c-alert:#F15A22;--c-dark:#16212E;--c-negative:#D0402A;--c-border:#E3E8F2;--c-card:#fff}
*{box-sizing:border-box}html,body{margin:0;background:#F3F5F9;color:#16212E;font:14px/1.6 "Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:9px 17px;border-radius:9px;border:1px solid var(--c-border);background:#fff;color:#16212E;font:inherit;font-weight:600;font-size:13.5px;cursor:pointer}
.intro{max-width:780px;margin:0 auto;padding:18px 16px 6px}.intro h1{margin:0 0 4px;font-size:20px;color:#0F369D}.intro p{margin:0;color:#5B6577;font-size:13px}
.tag{display:inline-block;background:#FFF4EE;color:#B8461A;border-radius:99px;padding:1px 10px;font-size:12px;font-weight:700;margin-bottom:6px}
.stage{padding:12px 16px 28px;display:grid;justify-items:center}.stage .apb-box{position:static;max-height:none;width:min(780px,100%);margin:0;box-shadow:0 18px 50px rgba(15,54,157,.16)}
${css}</style></head><body>
<div class="intro"><span class="tag">عينة — بيانات وهمية</span><h1>طلبات «مصروف أو أصل ثابت» في الزرار الأورنج</h1><p>الطلب يظهر للمدير المالي في «للمراجعة النهاردة»، ويُعتمد أو يُرفض من هنا. طلبك يظهر «طلبك» من غير أزرار.</p></div>
<div class="stage">${box}</div></body></html>`;
  fs.writeFileSync(path.join(OUT, 'asset-inbox.html'), page);   // temporary: removed after the screenshots
  const b = await chromium.launch();
  for (const [vw, tag] of [[1100, 'desktop'], [390, 'mobile']]) {
    const p = await b.newPage({ viewport: { width: vw, height: 700 }, deviceScaleFactor: 2 });
    await p.goto('file://' + path.join(OUT, 'asset-inbox.html'));
    await p.screenshot({ path: path.join(OUT, 'asset-inbox-' + tag + '.png'), fullPage: true }); await p.close();
  }
  await b.close(); fs.unlinkSync(path.join(OUT, 'asset-inbox.html')); console.log('ok');
})().catch((e) => { console.error(e); process.exit(1); });
