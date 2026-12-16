// ci:fast
// «⬇ تصدير الوارد والمنصرف PDF» (owner 2026-12-04 «وعايز اوبشن pdf كمان»), REAL finance-shift-movements.js + swnw-print.js, the card
// «كل الحركات بالتفصيل» in الحسابات. html2canvas / jsPDF are stubbed (jsdom has no canvas); the real file was checked in Chromium.
//  - the button sits right after «⬇ تصدير الوارد والمنصرف Excel», disabled with no rows; busy («جاري تجهيز PDF…») while the file is made;
//  - the PDF is drawn from the SAME «الوارد والمنصرف» document as the print (ioHtml: official letterhead, same columns «الطبيب» /
//    «جهة التعاقد», totals, filters), one A4 page here: letterhead + content + footer «صفحة 1 من 1» and «طُبع بواسطة: … — dd-mm-yyyy …»;
//  - it is saved as «الوارد والمنصرف — من dd-mm-yyyy إلى dd-mm-yyyy.pdf» (English digits) and the hidden frame is removed;
//  - the chip filter and the employee / period go into the document; a cashier gets her own shift;
//  - if the libraries cannot load: a message + the print window opens (Save as PDF there); any other error shows a message.
// Roles: financial_manager, general_manager, super_admin (manager card) and the reception cashier (own shift).
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('fs'), assert = require('node:assert/strict');
const tick = (ms = 10) => new Promise((r) => setTimeout(r, ms));
const until = async (f, what) => { for (let i = 0; i < 500; i++) { if (f()) return; await tick(10); } throw new Error('timeout: ' + what); };
const base = { cashier_name: 'موظف 1', register_name: 'خزينة 1' };
const MV = [
  { ...base, at: '2026-12-03T07:10:00Z', direction: 'in', kind: 'self', title: 'مريض تجريبي 1', detail: 'كشف باطنة · ملف P-101', method: 'cash', receipt_no: 'RC-1001', amount: 2500, patient_name: 'مريض تجريبي 1', doctor_names: 'د. سامي' },
  { ...base, at: '2026-12-03T08:00:00Z', direction: 'in', kind: 'self', title: 'مريض تجريبي 2', detail: 'سونار · ملف P-102', method: 'pos', receipt_no: 'RC-1002', amount: 1000, patient_name: 'مريض تجريبي 2', doctor_names: 'د. هالة', payer_names: 'نقابة تجريبية' },
  { ...base, at: '2026-12-03T10:00:00Z', direction: 'out', kind: 'out', title: 'مصروف', detail: 'مياه', method: 'cash', reference: 'EX-1', amount: -50 }];
function page(admin, opts = {}) {
  const d = new JSDOM('<main id="h"></main>', { runScripts: 'outside-only', url: 'https://x.test/' }), w = d.window, errors = [];
  w.addEventListener('error', (e) => errors.push(e.message));
  w.SSMPD_CONFIG = { centerName: 'مركز عيادات سونو التخصصية — فرع حدائق الأهرام' }; w.SSMPDAuth = { currentAdmin: admin };
  w.eval(fs.readFileSync('assets/js/swnw-print.js', 'utf8')); w.eval(fs.readFileSync('assets/js/finance/finance-shift-movements.js', 'utf8'));
  const log = { text: [], images: [], pages: 1, saved: [], canvasOf: [], frames: 0, scripts: [] };
  // canvas stub (jsdom has none): records the footer text that is drawn
  w.HTMLCanvasElement.prototype.getContext = function () { return { fillRect() {}, drawImage() {}, fillText: (t) => log.text.push(t), set fillStyle(v) {}, set font(v) {}, set textBaseline(v) {}, set direction(v) {}, set textAlign(v) {} }; };
  w.HTMLCanvasElement.prototype.toDataURL = () => 'data:image/png;base64,AA==';
  // jsdom loads no images: mark the letterhead in the hidden frame as loaded
  const bap = w.document.body.appendChild.bind(w.document.body);
  w.document.body.appendChild = (n) => { const r = bap(n); if (n.tagName === 'IFRAME') { const ip = n.contentWindow.HTMLImageElement.prototype; Object.defineProperty(ip, 'complete', { get: () => true }); Object.defineProperty(ip, 'naturalWidth', { get: () => 1240 }); Object.defineProperty(ip, 'naturalHeight', { get: () => 1754 }); } return r; };
  w.URL.createObjectURL = () => 'blob:pdf'; w.URL.revokeObjectURL = () => {};
  w.HTMLAnchorElement.prototype.click = function () { if (this.download) log.saved.push(this.download); };
  if (!opts.noLib) {
    w.html2canvas = (el) => { log.canvasOf.push(el.ownerDocument.documentElement.outerHTML); log.frames = w.document.querySelectorAll('iframe').length; return new Promise((r) => setTimeout(() => r({ width: 1588, height: 2000 }), 20)); };
    w.jspdf = { jsPDF: function (o) { log.opts = o; this.addPage = () => { log.pages++; }; this.addImage = (...a) => log.images.push(a.slice(1, 6)); this.output = (t) => { log.output = t; return new w.Blob(['%PDF']); }; } };
  } else {
    const ap = w.document.head.appendChild.bind(w.document.head);
    w.document.head.appendChild = (n) => { if (n.tagName === 'SCRIPT') { log.scripts.push(n.src); setTimeout(() => n.onerror && n.onerror(), 5); return n; } return ap(n); };
  }
  const cap = { html: '' }; w.open = () => ({ document: { open() {}, write(x) { cap.html += x; }, close() {}, images: [] }, focus() {}, print() {} });
  const toasts = []; w.SSMPDToast = { show: (m) => toasts.push(m) };
  return { w, doc: w.document, errors, log, toasts, cap };
}
(async () => {
  for (const role of ['financial_manager', 'general_manager', 'super_admin']) {
    const { w, doc, errors, log, toasts } = page({ id: 'a-' + role, name: 'مستخدم ' + role, role });
    const calls = []; const rpc = (n, a) => { calls.push(a); return Promise.resolve({ shifts: [], movements: a.p_cashier === 'e2' ? [] : MV, manager: true }); };
    const host = doc.createElement('div'); doc.body.append(host);
    w.SSMPDShiftMovements.mount(host, { rpc, manager: true, staff: [{ id: 'e1', name: 'موظف 1' }, { id: 'e2', name: 'موظف 2' }] }); await tick();
    assert.deepEqual([...host.querySelectorAll('.mv-tools [data-mv-export]')].map((b) => b.dataset.mvExport), ['xlsx', 'pdf', 'io', 'ioxlsx', 'iopdf'], role + ': the PDF button right after the Excel, the rest kept');
    const from = host.querySelector('[data-mv-from]'); from.value = '2026-12-01'; from.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
    const sel = host.querySelector('[data-mv-cashier]'); sel.value = 'e1'; sel.dispatchEvent(new w.Event('change', { bubbles: true })); await tick();
    const btn = host.querySelector('[data-mv-export="iopdf"]'); assert.equal(btn.textContent, '⬇ تصدير الوارد والمنصرف PDF'); assert.equal(btn.disabled, false);
    btn.click(); assert.equal(btn.textContent, 'جاري تجهيز PDF…', 'busy while the file is made'); assert.equal(btn.disabled, true); assert.equal(btn.getAttribute('aria-busy'), 'true');
    btn.click(); await until(() => !btn.disabled, 'pdf done');
    assert.equal(log.canvasOf.length, 1, 'one render (a second click while busy does nothing)'); assert.equal(log.frames, 1, 'laid out in a hidden frame');
    assert.equal(doc.querySelectorAll('iframe').length, 0, 'frame removed after');
    const H = new JSDOM(log.canvasOf[0]).window.document;
    assert.match(H.body.innerHTML, /swnw-official-letterhead/, 'official paper (rule 7)'); assert.equal(H.querySelector('h2').textContent, 'الوارد والمنصرف', 'no centre name in the title');
    assert.deepEqual([...H.querySelectorAll('.io-in thead th')].map((t) => t.textContent), ['م', 'الفرع', 'رقم الإيصال', 'المريض', 'رقم الملف', 'التاريخ', 'الخدمة', 'الطبيب', 'جهة التعاقد', 'البيان', 'القيمة', 'الملاحظات'], 'same columns as the print');
    const inRows = [...H.querySelectorAll('.io-in .io-t > tbody > tr:not(.gt)')].map((tr) => [...tr.children].map((c) => c.textContent.trim()));
    assert.deepEqual(inRows.map((r) => [r[7], r[8]]), [['د. سامي', 'سونو'], ['د. هالة', 'نقابة تجريبية']]);
    assert.match(H.querySelector('.io-in tr.gt').textContent, /إجمالي الوارد.*3,500\.00/); assert.match(H.querySelector('.io-net').textContent, /2,450\.00/);
    const meta = H.querySelector('.meta').textContent; assert.match(meta, /من:\s*01-12-2026/); assert.match(meta, /الموظف:\s*موظف 1/); assert.match(meta, new RegExp('طُبع بواسطة:\\s*مستخدم ' + role));
    assert.equal(log.opts.format, 'a4'); assert.equal(log.pages, 1); assert.equal(log.output, 'blob');
    assert.ok(log.images.some((a) => a[0] === 'JPEG' && a[1] === 0 && a[2] === 0 && a[3] === 210 && a[4] === 288), 'letterhead on the page');
    assert.ok(log.images.some((a) => a[0] === 'PNG' && a[2] === 44), 'content under the letterhead head');
    assert.ok(log.text.includes('صفحة 1 من 1'), 'page x of y'); assert.ok(log.text.some((t) => new RegExp('^طُبع بواسطة: مستخدم ' + role + ' — \\d{2}-\\d{2}-\\d{4} ').test(t)), 'printed by + time');
    assert.equal(log.saved.length, 1); assert.match(log.saved[0], /^الوارد والمنصرف — من 01-12-2026 إلى \d{2}-\d{2}-\d{4}\.pdf$/, 'file name, English digits');
    assert.equal(btn.textContent, '⬇ تصدير الوارد والمنصرف PDF'); assert.equal(btn.disabled, false); assert.equal(btn.hasAttribute('aria-busy'), false, 'button back');
    assert.ok(log.text.concat(log.saved).every((t) => !/[٠-٩]/.test(t)), 'English digits');
    // chip filter
    host.querySelector('[data-mv-filter="pos"]').click(); log.canvasOf.length = 0; host.querySelector('[data-mv-export="iopdf"]').click(); await until(() => log.saved.length === 2, 'filtered pdf');
    const F = new JSDOM(log.canvasOf[0]).window.document; assert.equal(F.querySelectorAll('.io-in .io-t > tbody > tr:not(.gt)').length, 1); assert.match(F.querySelector('.meta').textContent, /التصفية:\s*فيزا/);
    // no rows → disabled
    const pick = async (v) => { const x = host.querySelector('[data-mv-cashier]'); x.value = v; x.dispatchEvent(new w.Event('change', { bubbles: true })); await tick(); };
    await pick('e2'); assert.equal(host.querySelector('[data-mv-export="iopdf"]').disabled, true);
    // another error → a message, button back
    await pick('e1'); host.querySelector('[data-mv-filter="all"]').click();
    w.html2canvas = () => Promise.reject(new Error('boom')); host.querySelector('[data-mv-export="iopdf"]').click(); await until(() => toasts.length, 'error toast');
    assert.deepEqual(toasts, ['تعذر تجهيز ملف PDF — boom']); assert.equal(host.querySelector('[data-mv-export="iopdf"]').disabled, false); assert.equal(doc.querySelectorAll('iframe').length, 0);
    assert.deepEqual(errors, []);
  }
  // libraries cannot load → message + the print window (Save as PDF there)
  {
    const { w, doc, errors, log, toasts, cap } = page({ id: 'fm', name: 'مدير مالي', role: 'financial_manager' }, { noLib: true });
    const host = doc.createElement('div'); doc.body.append(host);
    w.SSMPDShiftMovements.mount(host, { rpc: () => Promise.resolve({ shifts: [], movements: MV, manager: true }), manager: true, staff: [] }); await tick();
    host.querySelector('[data-mv-export="iopdf"]').click(); await until(() => toasts.length && cap.html, 'fallback');
    assert.deepEqual(log.scripts, ['https://cdnjs.cloudflare.com/ajax/libs/html2canvas/1.4.1/html2canvas.min.js', 'https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js'], 'exact pinned versions from cdnjs');
    assert.deepEqual(toasts, ['تعذر تحميل ملف PDF — هتتفتح نافذة الطباعة، اختار فيها «حفظ كـ PDF».']); assert.match(cap.html, /<h2>الوارد والمنصرف<\/h2>/, 'print window opened instead');
    assert.equal(host.querySelector('[data-mv-export="iopdf"]').disabled, false); assert.deepEqual(log.saved, []); assert.deepEqual(errors, []);
  }
  // reception cashier: own shift
  {
    const { w, doc, errors, log } = page({ id: 'r1', name: 'موظف 1', role: 'reception' }); const calls = [];
    const host = doc.createElement('div'); doc.body.append(host);
    w.SSMPDShiftMovements.mount(host, { rpc: (n, a) => { calls.push(a); return Promise.resolve({ shifts: [{ id: 's1', register_name: 'خزينة 1', cashier_name: 'موظف 1' }], movements: MV, manager: false }); } }); await tick();
    assert.equal(JSON.stringify(calls[0]), '{}', 'own shift only'); host.querySelector('[data-mv-export="iopdf"]').click(); await until(() => log.saved.length, 'cashier pdf');
    assert.match(new JSDOM(log.canvasOf[0]).window.document.querySelector('.meta').textContent, /الوردية:\s*وردية خزينة 1/); assert.equal(log.saved.length, 1); assert.deepEqual(errors, []);
  }
  console.log('movements-io-pdf-dom: ok');
})().catch((e) => { console.error(e); process.exit(1); });
