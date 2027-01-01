// Renders the real approvals window («للمراجعة النهاردة» from the orange button) with made-up batch 5b (HR money items) rows
// (20261220030000), opens «تفاصيل» on the first, then screenshots desktop + phone. Fake data only.
const fs = require('fs'), path = require('path');
const R = path.resolve(__dirname, '../../../..'), OUT = __dirname;
const { JSDOM } = require(path.join(R, 'node_modules/jsdom'));
const { chromium } = require('playwright');
const read = (f) => fs.readFileSync(path.join(R, f), 'utf8');
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 40));
const base = { at: '2026-12-19T10:20:00Z', by: 'مسؤول الموارد البشرية (مثال)', mine: false, approve_blocked: null, note_required: true, amount: null };
const reqs = [
  { ...base, source: 'hr_pay_adjustment', kind: 'bonus', id: 'p1', amount: 750, person: 'موظف (مثال)', department: 'الاستقبال', month: '2026-12-01', reference: 'BON-12', reason: 'تميز في الشغل', at: null, rpc: 'hr_payroll_command', action: 'adjustment_review' },
  { ...base, source: 'hr_pay_rule', kind: 'replace', id: 'r1', person: 'موظفة (مثال)', department: 'التمريض', from: '2027-01-01', to: '2027-12-31', late_grace: 10, late_minute: 2.5, absence_day: 300, overtime_hour: 60, reason: 'تعديل بعد التقييم', at: null, rpc: 'hr_payroll_command', action: 'rule_review' },
  { ...base, source: 'hr_leave_return', kind: 'annual', id: 'l1', person: 'موظف (مثال)', department: 'الاستقبال', from: '2026-12-20', to: '2026-12-28', return_date: '2026-12-24', units_back: 5, reason: 'احتياج الوردية', rpc: 'hr_leave_return', action: 'review' },
  { ...base, source: 'hr_offboarding', kind: 'resignation', id: 'f1', amount: 4250, revision: 3, person: 'موظف (مثال)', department: 'المعمل', last_day: '2026-12-31', to_him: 5000, on_him: 750, rpc: 'hr_offboarding_command', action: 'approve' },
  { ...base, source: 'staff_commit', kind: 'week', id: 'c1', amount: 600, person: 'موظفة (مثال)', department: 'التمريض', from: '2026-12-13', to: '2026-12-18', days: 2, work_days: 5, over_cap: true, by: 'الحساب التلقائي للالتزام', rpc: 'staff_commitment_decide', action: 'approve' },
  { ...base, source: 'staff_commit', kind: 'streak', id: 'c2', person: 'موظف (مثال)', department: 'الاستقبال', from: '2026-12-14', to: '2026-12-16', days: 1, work_days: 3, by: 'الحساب التلقائي للالتزام', approve_blocked: 'الموظف ليس له قيمة يوم غياب في قاعدة الأجر — حددها من الموارد البشرية أولًا', rpc: 'staff_commitment_decide', action: 'approve' }];
(async () => {
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window;
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'general_manager' } }; w.SSMPDRoles = { rolesOf: (a) => [a.role] }; w.SSMPDToast = { show() {} };
  w.SSMPDDb = { client: { rpc: (n) => Promise.resolve({ data: n === 'clinic_review_inbox' ? { visible: true, can_review: true, shifts: [], handovers: [], open_shifts: [], counts: { requests: 6, total: 6 }, requests: reqs } : {}, error: null }) } };
  w.eval(read('assets/js/money-format.js')); w.eval(read('assets/js/today/today-review-details.js')); w.eval(read('assets/js/today/today-review-inbox.js')); w.eval(read('assets/js/approvals-banner.js'));
  await tick(80); w.SSMPDApprovalsBanner.tick(); await tick(40);
  const bar = w.document.querySelector('[data-apb]') ? w.document.querySelector('[data-apb]').outerHTML : '';
  w.SSMPDApprovalsBanner.open(); await tick(80);
  const m = w.document.querySelector('[data-apb-modal]'); m.querySelector('[data-tri-details]').click(); await tick(200);
  w.SSMPDApprovalsBanner.stop(); w.SSMPDReviewInbox.stop();
  const box = m.querySelector('.apb-box').outerHTML;
  const b64 = (f) => fs.readFileSync(path.join(R, 'assets/fonts', f)).toString('base64');
  const css = ['assets/css/approvals-banner.css', 'assets/css/today-review-inbox.css', 'assets/css/today-review-details.css'].map(read).join('\n');
  const page = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>عينة — بنود المرتب في الزرار الأورنج</title><style>
@font-face{font-family:"Hiragino Kaku";src:url(data:font/woff2;base64,${b64('Hiragino-W3.woff2')}) format("woff2");font-weight:400}
@font-face{font-family:"Hiragino Kaku";src:url(data:font/woff2;base64,${b64('Hiragino-W6.woff2')}) format("woff2");font-weight:700}
:root{--c-positive:#00B0BD;--c-primary:#0F369D;--c-alert:#F15A22;--c-dark:#16212E;--c-negative:#D0402A;--c-border:#E3E8F2;--c-card:#fff}
*{box-sizing:border-box}html,body{margin:0;background:#F3F5F9;color:#16212E;font:14px/1.6 "Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:9px 17px;border-radius:9px;border:1px solid var(--c-border);background:#fff;color:#16212E;font:inherit;font-weight:600;font-size:13.5px;cursor:pointer}
.intro{max-width:780px;margin:0 auto;padding:18px 16px 6px}.intro h1{margin:0 0 4px;font-size:20px;color:#0F369D}.intro p{margin:0;color:#5B6577;font-size:13px}
.tag{display:inline-block;background:#FFF4EE;color:#B8461A;border-radius:99px;padding:1px 10px;font-size:12px;font-weight:700;margin-bottom:6px}
.stage{padding:12px 16px 28px;display:grid;justify-items:center}.stage .apb-box{position:static;max-height:none;width:min(780px,100%);margin:0;box-shadow:0 18px 50px rgba(15,54,157,.16)}
${css}</style></head><body>
<div class="intro"><span class="tag">عينة — بيانات وهمية</span><h1>بنود المرتب في الزرار الأورنج</h1><p>المكافآت والخصومات، وقواعد الأجر، والرجوع المبكر من الإجازة، ومخالصة نهاية الخدمة، وخصم الالتزام — كلها تصل لصاحب الاعتماد في الزرار الأورنج.</p></div>
<div class="stage">${box}</div></body></html>`;
  fs.writeFileSync(path.join(OUT, 'hr-5b-inbox.html'), page);   // temporary: removed after the screenshots
  const b = await chromium.launch();
  for (const [vw, tag] of [[1100, 'desktop'], [390, 'mobile']]) {
    const p = await b.newPage({ viewport: { width: vw, height: 700 }, deviceScaleFactor: 2 });
    await p.goto('file://' + path.join(OUT, 'hr-5b-inbox.html'));
    await p.screenshot({ path: path.join(OUT, 'hr-5b-inbox-' + tag + '.png'), fullPage: true }); await p.close();
  }
  await b.close(); fs.unlinkSync(path.join(OUT, 'hr-5b-inbox.html')); console.log('ok');
})().catch((e) => { console.error(e); process.exit(1); });
