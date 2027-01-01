// Renders the real approvals window («للمراجعة النهاردة» from the orange button) with two made-up finance batch 2a rows
// (20261219370000), opens «تفاصيل» on the first, then screenshots desktop + phone. Fake data only.
const fs = require('fs'), path = require('path');
const R = path.resolve(__dirname, '../../../..'), OUT = __dirname;
const { JSDOM } = require(path.join(R, 'node_modules/jsdom'));
const { chromium } = require('playwright');
const read = (f) => fs.readFileSync(path.join(R, f), 'utf8');
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 40));
const base = { at: '2026-12-19T10:20:00Z', by: 'المحاسب (مثال)', mine: false, approve_blocked: null, note_required: false };
const reqs = [
  { ...base, source: 'supplier_discount', kind: 'supplier_discount', id: 'sd1', amount: 450, supplier: 'مورد الأدوية (مثال)', month: '2026-11-01', percent: 3, rpc: 'clinic_finance_supplier_discount', action: 'review' },
  { ...base, source: 'float_refill', kind: 'main', id: 'fr1', amount: 800, float: 'عهدة درج الاستقبال', register: 'الخزينة الرئيسية', rpc: 'clinic_finance_drawer_float', action: 'refill_decide' },
  { ...base, source: 'partner_move', kind: 'withdrawal', id: 'pm1', amount: 5000, partner: 'الشريك (مثال)', method: 'cash', rpc: 'clinic_finance_partner', action: 'review', approve_blocked: 'وردية الخزينة الرئيسية اتقفلت — ارفضه واعمل طلب جديد' },
  { ...base, source: 'employee_debt', kind: 'service', id: 'ed1', amount: 600, employee: 'موظف (مثال)', months: 3, rpc: 'clinic_finance_employee_debt', action: 'review' },
  { ...base, source: 'interbranch', kind: 'interbranch', id: 'ib1', amount: 2000, from: 'الفرع الأول', to: 'الفرع الثاني', evidence: 'إيصال 7', rpc: 'clinic_finance_interbranch', action: 'approve' }];
(async () => {
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window;
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'financial_manager' } }; w.SSMPDRoles = { rolesOf: (a) => [a.role] }; w.SSMPDToast = { show() {} };
  w.SSMPDDb = { client: { rpc: (n) => Promise.resolve({ data: n === 'clinic_review_inbox' ? { visible: true, can_review: true, shifts: [], handovers: [], open_shifts: [], counts: { requests: 5, total: 5 }, requests: reqs } : {}, error: null }) } };
  w.eval(read('assets/js/money-format.js')); w.eval(read('assets/js/today/today-review-details.js')); w.eval(read('assets/js/today/today-review-inbox.js')); w.eval(read('assets/js/approvals-banner.js'));
  await tick(80); w.SSMPDApprovalsBanner.tick(); await tick(40);
  const bar = w.document.querySelector('[data-apb]') ? w.document.querySelector('[data-apb]').outerHTML : '';
  w.SSMPDApprovalsBanner.open(); await tick(80);
  const m = w.document.querySelector('[data-apb-modal]'); m.querySelector('[data-tri-details]').click(); await tick(200);
  w.SSMPDApprovalsBanner.stop(); w.SSMPDReviewInbox.stop();
  const box = m.querySelector('.apb-box').outerHTML;
  const b64 = (f) => fs.readFileSync(path.join(R, 'assets/fonts', f)).toString('base64');
  const css = ['assets/css/approvals-banner.css', 'assets/css/today-review-inbox.css', 'assets/css/today-review-details.css'].map(read).join('\n');
  const page = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>عينة — طلبات الحسابات في الزرار الأورنج</title><style>
@font-face{font-family:"Hiragino Kaku";src:url(data:font/woff2;base64,${b64('Hiragino-W3.woff2')}) format("woff2");font-weight:400}
@font-face{font-family:"Hiragino Kaku";src:url(data:font/woff2;base64,${b64('Hiragino-W6.woff2')}) format("woff2");font-weight:700}
:root{--c-positive:#00B0BD;--c-primary:#0F369D;--c-alert:#F15A22;--c-dark:#16212E;--c-negative:#D0402A;--c-border:#E3E8F2;--c-card:#fff}
*{box-sizing:border-box}html,body{margin:0;background:#F3F5F9;color:#16212E;font:14px/1.6 "Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:9px 17px;border-radius:9px;border:1px solid var(--c-border);background:#fff;color:#16212E;font:inherit;font-weight:600;font-size:13.5px;cursor:pointer}
.intro{max-width:780px;margin:0 auto;padding:18px 16px 6px}.intro h1{margin:0 0 4px;font-size:20px;color:#0F369D}.intro p{margin:0;color:#5B6577;font-size:13px}
.tag{display:inline-block;background:#FFF4EE;color:#B8461A;border-radius:99px;padding:1px 10px;font-size:12px;font-weight:700;margin-bottom:6px}
.stage{padding:12px 16px 28px;display:grid;justify-items:center}.stage .apb-box{position:static;max-height:none;width:min(780px,100%);margin:0;box-shadow:0 18px 50px rgba(15,54,157,.16)}
${css}</style></head><body>
<div class="intro"><span class="tag">عينة — بيانات وهمية</span><h1>طلبات الحسابات في الزرار الأورنج</h1><p>خصم المورد الشهري، وتزويد عهدة الدرج، ومراجعة المنصات، وحركات الشركاء، وعلى حساب الموظف وتأجيل أقساطه، والتحويل بين الفروع — تُعتمد أو تُرفض من هنا مباشرة.</p></div>
<div class="stage">${box}</div></body></html>`;
  fs.writeFileSync(path.join(OUT, 'finance-2a-inbox.html'), page);   // temporary: removed after the screenshots
  const b = await chromium.launch();
  for (const [vw, tag] of [[1100, 'desktop'], [390, 'mobile']]) {
    const p = await b.newPage({ viewport: { width: vw, height: 700 }, deviceScaleFactor: 2 });
    await p.goto('file://' + path.join(OUT, 'finance-2a-inbox.html'));
    await p.screenshot({ path: path.join(OUT, 'finance-2a-inbox-' + tag + '.png'), fullPage: true }); await p.close();
  }
  await b.close(); fs.unlinkSync(path.join(OUT, 'finance-2a-inbox.html')); console.log('ok');
})().catch((e) => { console.error(e); process.exit(1); });
