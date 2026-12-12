// Renders the real approvals window + «تفاصيل» with made-up data, then writes a static sample page.
const fs = require('fs'), path = require('path');
const R = process.argv[2], OUT = process.argv[3];
const { JSDOM } = require(path.join(R, 'node_modules/jsdom'));
const read = (f) => fs.readFileSync(path.join(R, f), 'utf8');
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 40));
const WS = '11111111-1111-4111-8111-111111111111';
const desk = { source: 'desk_payout', id: 'dp1', kind: 'desk_payout', amount: 825, doctor: 'د. مثال تجريبي', by: 'موظفة استقبال', at: '2026-12-11T13:08:00Z', reason: 'صرف استقبال', mine: false, rpc: 'clinic_reception_doctor_payout' };
const cases = [
  { invoice_id: 'i1', reference: 'RX-501', description: 'كشف جلدية', amount: 400, fee: 200, created_at: '2026-12-11T07:20:00Z' },
  { invoice_id: 'i2', reference: 'RX-504', description: 'جلسة ليزر', amount: 600, fee: 300, created_at: '2026-12-11T08:05:00Z' },
  { invoice_id: 'i3', reference: 'RX-509', description: 'متابعة جلدية', amount: 250, fee: 125, created_at: '2026-12-11T09:40:00Z' },
  { invoice_id: 'i4', reference: 'RX-512', description: 'جلسة تقشير', amount: 500, fee: 200, created_at: '2026-12-11T11:15:00Z' }];
const snap = { invoices: cases.map((c, n) => ({ id: c.invoice_id, order_id: 'o' + n, amount: c.amount })),
  orders: cases.map((c, n) => ({ id: 'o' + n, snapshot: { name: c.description }, price: n === 1 ? 667 : c.amount, quantity: 1, discount: n === 1 ? 10 : 0, agreement_id: 'ag' })),
  agreements: [{ id: 'ag', rate: 50 }], visits: [], patients: [], allocations: [], payments: [] };
(async () => {
  const dom = new JSDOM('<!doctype html><html dir="rtl"><body><div id="tabs-bar"></div></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true, url: 'https://ssmpd.test/' });
  const w = dom.window;
  w.SSMPDAuth = { currentAdmin: { id: 'a1', role: 'super_admin' } }; w.SSMPDRoles = { rolesOf: (a) => [a.role] }; w.SSMPDToast = { show() {} };
  w.SSMPDDb = { client: { rpc: (n, a) => { const ok = (v) => Promise.resolve({ data: v, error: null });
    if (n === 'clinic_review_inbox') return ok({ visible: true, can_review: true, shifts: [], handovers: [], open_shifts: [], counts: { total: 1 }, requests: [desk] });
    if (n === 'clinic_reception_doctor_payout') return ok({ approver: true, items: [{ id: 'dp1', net: 825, gross: 825, workspace_id: WS, provider_id: 'p', invoices: cases }] });
    if (n === 'clinic_reception_snapshot') return ok(snap); return ok({}); } } };
  w.eval(read('assets/js/today/today-review-details.js')); w.eval(read('assets/js/today/today-review-inbox.js')); w.eval(read('assets/js/approvals-banner.js'));
  await tick(80); w.SSMPDApprovalsBanner.tick(); w.SSMPDApprovalsBanner.open(); await tick(80);
  const m = w.document.querySelector('[data-apb-modal]'); m.querySelector('[data-tri-details]').click(); await tick(200);
  w.SSMPDApprovalsBanner.stop(); w.SSMPDReviewInbox.stop();
  const box = m.querySelector('.apb-box').outerHTML;
  const b64 = (f) => fs.readFileSync(path.join(R, 'assets/fonts', f)).toString('base64');
  const css = ['assets/css/approvals-banner.css', 'assets/css/today-review-inbox.css', 'assets/css/today-review-details.css'].map(read).join('\n');
  const page = `<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>عينة — تفاصيل صرف الدكتور</title>
<style>
@font-face{font-family:"Hiragino Kaku";src:url(data:font/woff2;base64,${b64('Hiragino-W3.woff2')}) format("woff2");font-weight:400}
@font-face{font-family:"Hiragino Kaku";src:url(data:font/woff2;base64,${b64('Hiragino-W6.woff2')}) format("woff2");font-weight:700}
:root{--c-positive:#00B0BD;--c-primary:#0F369D;--c-alert:#F15A22;--c-dark:#16212E;--c-negative:#D0402A;--c-border:#E3E8F2;--c-card:#fff}
*{box-sizing:border-box}html,body{margin:0;background:#F3F5F9;color:#16212E;font:14px/1.6 "Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;padding:9px 17px;border-radius:9px;border:1px solid var(--c-border);background:#fff;color:#16212E;font:inherit;font-weight:600;font-size:13.5px;cursor:pointer}
.intro{max-width:780px;margin:0 auto;padding:18px 16px 6px}.intro h1{margin:0 0 4px;font-size:20px;color:#0F369D}.intro p{margin:0;color:#5B6577;font-size:13px}
.tag{display:inline-block;background:#FFF4EE;color:#B8461A;border-radius:99px;padding:1px 10px;font-size:12px;font-weight:700;margin-bottom:6px}
.stage{padding:12px 16px 28px;display:grid;justify-items:center}
.stage .apb-box{position:static;max-height:none;width:min(780px,100%);margin:0;box-shadow:0 18px 50px rgba(15,54,157,.16)}
</style></head><body>
<div class="intro"><span class="tag">عينة — بيانات وهمية</span><h1>«تفاصيل» على صرف الدكتور</h1><p>لما تدوس «تفاصيل» على كارت «صرف من الديسك» تظهر تحته كل حالة داخلة في المبلغ ونسبة الدكتور منها والمجموع. الأسماء والأرقام هنا للتجربة بس.</p></div>
<div class="stage">${box}</div>
</body></html>`;
  fs.writeFileSync(OUT, page); console.log('wrote', OUT, page.length);
})().catch((e) => { console.error(e); process.exit(1); });
