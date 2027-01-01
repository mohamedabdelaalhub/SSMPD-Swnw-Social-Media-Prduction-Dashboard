// كشف الخزينة — compact view (owner 2026-12-01 «دا محتاج شكله يتظبط»), REAL finance-account-statements.js in Chromium:
// screen (1440 / 390): no table cell on more than two lines; the printed A4-landscape page on the official paper: nothing cut or hidden; repeated values (account / treasury /
// branch / «مرحّل») in the head, entry no. + ref in one column, «مين عمل الحركة», ✕ and «فتح المستند» still there, no page error.
const fs = require('fs'), path = require('path'), http = require('http'), assert = require('node:assert/strict'); const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const PAGE = "<!doctype html><html lang=\"ar\" dir=\"rtl\"><head><meta charset=\"utf-8\"><link rel=\"stylesheet\" href=\"/assets/css/styles.css\"><link rel=\"stylesheet\" href=\"/assets/css/finance-account-statements.css\"></head><body>\n<form class=\"fc-filters\"><input type=\"hidden\" name=\"from\" value=\"2026-11-30\"><input type=\"hidden\" name=\"to\" value=\"2026-11-30\"></form><script>\nwindow.SSMPDToast={show:function(){}};window.SSMPDFinanceControls={panel:function(){return ''},act:function(){return false}};window.SSMPDLedgerEditor={ledger:function(){return ''}};\nvar ROWS=[\n {s:'reception_invoice_payment',d:350,c:0,b:1124.5,t:'07:12',ref:'RCPT-1182',desc:'تحصيل فاتورة',pm:'cash',pt:'مريض تجريبي 1',dr:'د. طبيب تجريبي أ',sv:'كشف باطنة',who:'موظف استقبال تجريبي'},\n {s:'reception_invoice_payment',d:820,c:0,b:1944.5,t:'07:40',ref:'RCPT-1185',desc:'تحصيل فاتورة',pm:'cash',pt:'مريض تجريبي 2',dr:'د. طبيب تجريبي ب، د. طبيب تجريبي ج',sv:'أشعة سونار، تحليل صورة دم',who:'موظف استقبال تجريبي'},\n {s:'shift_expense',d:0,c:145,b:1799.5,t:'09:05',ref:'PV-0291',desc:'أدوات نظافة',rc:'محل تجريبي',who:'محاسب تجريبي'},\n {s:'reception_invoice_payment',d:200,c:0,b:1999.5,t:'10:30',ref:'RCPT-1191',desc:'تحصيل فاتورة',pm:'cash',pt:'مريض تجريبي 3',dr:'د. طبيب تجريبي أ',sv:'متابعة باطنة',who:'موظف استقبال تجريبي'},\n {s:'employee_advance',d:0,c:300,b:1699.5,t:'11:10',ref:'ADV-0045',desc:'سلفة موظف',rc:'موظف تجريبي',who:'محاسب تجريبي'},\n {s:'treasury_transfer_out',d:0,c:600,b:1099.5,t:'14:00',ref:'TT-0118',desc:'تحويل للخزينة الرئيسية',who:'محاسب تجريبي'}];\nwindow.SSMPDDb={financeAccountStatement:function(code,from,to,ch,reg,off,lim){return Promise.resolve({code:'0102010104',name:'خزينة موظف استقبال تجريبي',register_name:'خزينة موظف استقبال تجريبي',from:from,to:to,count:ROWS.length,opening:774.5,debit:1370,credit:1045,closing:1099.5,asof:1,offset:off,\n rows:ROWS.map(function(r,i){return {serial:i+1,source:r.s,business_date:'2026-11-30',created_at:'2026-11-30T'+r.t+':00Z',event_no:4521+i*6,entry_id:'e'+i,reference:r.ref,account:'0102010104',account_name:'خزينة موظف استقبال تجريبي',description:r.desc,counterpart:r.s==='shift_expense'?'مصروفات نظافة':r.s==='employee_advance'?'سلف الموظفين':r.s==='treasury_transfer_out'?'الخزينة الرئيسية':'إيرادات الخدمات',debit:r.d,credit:r.c,balance:r.b,actor_name:r.who,register_name:'خزينة موظف استقبال تجريبي',branch:'حدائق الأهرام',recipient:r.rc,payment_method:r.pm,patient_name:r.pt,doctor_names:r.dr,service_names:r.sv};}),\n noncash:{count:4,total:2100,totals:{instapay:1150,pos:600,wallet:350},rows:[\n {created_at:'2026-11-30T08:15:00Z',payment_method:'instapay',patient_name:'مريض تجريبي 4',doctor_names:'د. طبيب تجريبي ب',service_names:'أشعة سونار',amount:450,reference:'IPN-77812'},\n {created_at:'2026-11-30T12:20:00Z',payment_method:'pos',patient_name:'مريض تجريبي 5',doctor_names:'د. طبيب تجريبي ج',service_names:'جلسة علاج طبيعي',amount:600,reference:'POS-55120'},\n {created_at:'2026-11-30T13:05:00Z',payment_method:'wallet',patient_name:'مريض تجريبي 6',doctor_names:'د. طبيب تجريبي أ',service_names:'كشف باطنة',amount:350,reference:'VF-90231'},\n {created_at:'2026-11-30T16:40:00Z',payment_method:'instapay',patient_name:'مريض تجريبي 7',doctor_names:'د. طبيب تجريبي أ، د. طبيب تجريبي ب',service_names:'كشف باطنة، أشعة سونار',amount:700,reference:'IPN-77890'}]}});}};\n</script><script src=\"/assets/js/swnw-print.js\"></script><script src=\"/assets/js/finance/finance-treasury.js\"></script><script src=\"/assets/js/finance/finance-account-statements.js\"></script><script src=\"/assets/js/finance/finance-cash.js\"></script>\n<script>var d={me:'fm',can_create:true,can_review:true,finance_accounts:[{code:'0102010104',name:'خزينة موظف استقبال تجريبي',kind:'asset'}],registers:[{id:'reg',account_code:'0102010104',treasury_kind:'collection',name:'خزينة موظف استقبال تجريبي'}],active_shifts:[]};\nwindow.SSMPDFinanceControls.act('treasury-statement','',d,window.SSMPDFinanceCash.helpers);</script></body></html>";
const lines = async function(page){return page.evaluate(()=>{const out=[];document.querySelectorAll('.fas-view td').forEach(td=>{const cs=getComputedStyle(td);const lh=parseFloat(cs.lineHeight)||parseFloat(cs.fontSize)*1.35;const pad=parseFloat(cs.paddingTop)+parseFloat(cs.paddingBottom);
 // count rendered text lines: distinct line tops of client rects of text nodes
 const r=document.createRange();const tops=new Set();td.querySelectorAll('*').forEach(()=>{});const walker=document.createTreeWalker(td,NodeFilter.SHOW_TEXT);let n;while((n=walker.nextNode())){if(!n.textContent.trim())continue;r.selectNodeContents(n);for(const b of r.getClientRects()){if(b.width>0)tops.add(Math.round(b.top/4));}}
 const vis=[...td.querySelectorAll('.fas-clamp')].length?Math.round(td.querySelector('.fas-clamp').getBoundingClientRect().height/lh):tops.size;out.push({lines:Math.min(tops.size,vis||tops.size),text:td.textContent.trim().slice(0,30),cls:td.className});});return out;});};
// ---- the printed page (financial manager 2026-12-28 «مش طالع كل الجداول»): the whole statement is on the paper, nothing outside it and nothing hidden
const openPaper = async (b, html) => { const pp = await b.newPage({ viewport: { width: 1123, height: 794 } }); await pp.emulateMedia({ media: 'print' });
  await pp.route('https://mohamedabdelaalhub.github.io/**', (r) => r.fulfill({ path: path.join(root, decodeURIComponent(new URL(r.request().url()).pathname.split('/').slice(2).join('/'))), headers: { 'access-control-allow-origin': '*' } }));
  await pp.setContent(html, { waitUntil: 'load' }); await pp.evaluate(() => document.fonts.ready); return pp; };
const checkPaper = async (pp, rows, name) => {
  const bad = await pp.evaluate(() => { const out = [], W = 297 / 25.4 * 96, edge = 9.5 / 25.4 * 96;
    document.querySelectorAll('.fas-p *').forEach((el) => { const c = getComputedStyle(el), r = el.getBoundingClientRect(); if (!r.width) return;
      if (r.left < edge || r.right > W - edge) out.push('outside the page: ' + el.className + ' ' + el.textContent.slice(0, 30));
      if (c.overflowX !== 'visible' || c.textOverflow === 'ellipsis' || (c.webkitLineClamp !== 'none' && c.webkitLineClamp)) out.push('hides text: ' + el.className);
      if (/^(TD|TH)$/.test(el.tagName) && el.scrollWidth > el.clientWidth + 1) out.push('cell overflows: ' + el.textContent.slice(0, 30)); });
    return out; });
  assert.deepEqual(bad.slice(0, 5), [], name);
  assert.equal(await pp.locator('.fas-view tbody tr').count(), rows, name + ': every row');
  for (const x of ['ملخص الفترة', 'الدخل حسب طريقة الدفع', 'الإجمالي حسب نوع الحركة', 'تحصيلات غير نقدية', 'رصيد أول الفترة', 'رصيد آخر الفترة']) assert.ok((await pp.textContent('.fas-p')).includes(x), name + ': ' + x);
  assert.equal(await pp.evaluate(() => getComputedStyle(document.querySelector('.fas-view thead')).display), 'table-header-group', 'the header repeats'); };
// 320 rows, every column different so every optional column is there (17 columns), long names, long references, millions
const longStatement = async (b, port) => {
  const p = await b.newPage({ viewport: { width: 1440, height: 900 } }); await p.goto('http://localhost:' + port + '/p'); await p.waitForSelector('.fas-noncash');
  await p.evaluate(() => { const pm = ['cash', 'pos', 'instapay'], N = 320;
    const all = Array.from({ length: N }, (_, i) => ({ serial: i + 1, business_date: '2026-11-30', created_at: '2026-11-30T10:00:00Z', event_no: 4000 + i, entry_id: 'e' + i, reference: i % 7 ? 'RCPT-2026-' + (i + 1) : 'PLT-0123456789012345678901234567890123456789',
      source: i % 5 ? 'reception_invoice_payment' : 'shift_expense', account: '01020101' + (i % 2), account_name: 'حساب تجريبي رقم ' + (i % 2), description: 'بيان تجريبي طويل جدًا لحركة فيها تفاصيل كتير علشان السطر يلف ' + (i + 1), counterpart: 'الحساب المقابل التجريبي الطويل', recipient: i % 5 ? '' : 'مستفيد تجريبي',
      debit: i % 5 ? 1234567.89 : 0, credit: i % 5 ? 0 : 1234.5, balance: 12345678.9, payment_method: pm[i % 3], patient_name: i % 5 ? 'مريض تجريبي اسمه رباعي طويل ' + i : null, department_names: 'العلاج الطبيعي والتأهيل', doctor_names: 'د. طبيب تجريبي أ، د. طبيب تجريبي ب، د. طبيب تجريبي ج', service_names: 'كشف باطنة، أشعة سونار، تحليل صورة دم كاملة',
      made_by: 'موظف تجريبي ' + (i % 4), approved_by: 'مراجع تجريبي', actor_name: 'x', register_name: 'خزينة تجريبية ' + (i % 2), branch: 'فرع تجريبي ' + (i % 2) }));
    const nc = Array.from({ length: 60 }, (_, i) => ({ created_at: '2026-11-30T10:00:00Z', payment_method: 'pos', patient_name: 'مريض غير نقدي ' + i, doctor_names: 'د. طبيب تجريبي أ', service_names: 'كشف باطنة', amount: 100, reference: 'POS-' + i }));
    SSMPDDb.financeAccountStatement = async (c, from, to, ch, reg, off, lim) => ({ code: '0102010104', name: 'خزينة تجريبية', register_name: 'خزينة تجريبية', from, to, count: N, opening: 1, debit: 2, credit: 3, closing: 4, asof: 9, rows: all.slice(off, off + lim), noncash: { count: 60, total: 6000, totals: { pos: 6000 }, rows: nc } });
    document.querySelector('form.fas-filters').dispatchEvent(new Event('submit', { cancelable: true })); });
  await p.waitForFunction(() => /320 حركة/.test(document.querySelector('[data-fas-output]').textContent));
  let html = ''; await p.exposeFunction('__cap', (x) => { html = x; });
  await p.evaluate(() => { window.open = () => ({ document: { write: (x) => window.__cap(x), close() {} }, print() {} }); document.querySelector('[data-fas-print]').click(); });
  for (let i = 0; i < 40 && !html.includes('fas-p'); i++) await p.waitForTimeout(100);
  const pp = await openPaper(b, html); await checkPaper(pp, 320, 'long'); assert.equal(await pp.locator('.fas-view th').count(), 17, 'every optional column');
  assert.equal(await pp.locator('.fas-noncash tbody tr').count(), 60, 'the whole non-cash table');
  const pdf = await pp.pdf({ preferCSSPageSize: true, printBackground: true }), txt = pdf.toString('latin1'), pages = (txt.match(/\/Type\s*\/Page\b/g) || []).length;
  assert.ok(pages > 5, 'a real PDF of many pages: ' + pages); assert.match(txt, /\/MediaBox\s*\[0 0 84[12][.\d]* 59[45][.\d]*\]/, 'A4 landscape');
  const wrapped = await pp.evaluate(() => [...document.querySelectorAll('.fas-view td.c-m')].filter((td) => { const r = document.createRange(); r.selectNodeContents(td); return r.getClientRects().length > 1; }).length); assert.equal(wrapped, 0, 'an amount is never broken over two lines');
  if (process.env.PDF_OUT) fs.writeFileSync(process.env.PDF_OUT, pdf);
  await p.close(); await pp.close(); };
(async () => {
  const srv = http.createServer((q, s) => { const u = decodeURIComponent(q.url.split('?')[0]); if (u === '/p') { s.setHeader('content-type', 'text/html'); return s.end(PAGE); }
    const f = path.join(root, u); if (!f.startsWith(root) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { s.statusCode = 404; return s.end(''); } s.end(fs.readFileSync(f)); }).listen(0);
  await new Promise((r) => srv.on('listening', r)); const port = srv.address().port;
  const b = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    for (const width of [1440, 390]) {
      const p = await b.newPage({ viewport: { width, height: 900 } }), errors = []; p.on('pageerror', (e) => errors.push(e.message));
      await p.goto('http://localhost:' + port + '/p'); await p.waitForSelector('.fas-noncash');
      const ms = await lines(p); assert.ok(ms.length > 50, 'cells measured'); assert.deepEqual(ms.filter((x) => x.lines > 2), [], width + ': no screen cell on more than two lines');
      const ths = await p.$$eval('.fas-view th', (a) => a.map((x) => x.textContent));
      assert.ok(ths.includes('القيد / السند') && ths.includes('عملها') && ths.includes('اعتمدها') && !ths.includes('الخزينة') && !ths.includes('الحساب') && !ths.includes('طريقة الدفع'), 'compact columns');
      assert.match(await p.textContent('.fas-head'), /طريقة الدفع\s*نقدي/, 'same method on every row → head');
      assert.match(await p.textContent('.fas-head'), /حدائق الأهرام/); assert.equal(await p.locator('[data-fas-entry]').count(), 6, '«فتح المستند» on every row');
      assert.ok(await p.locator('.fc-modal .modal-close').isVisible(), '✕ visible');
      if (width === 1440) {
        let html = ''; await p.exposeFunction('__cap', (x) => { html = x; });
        await p.evaluate(() => { window.open = () => ({ document: { write: (x) => window.__cap(x), close() {} }, print() {} }); document.querySelector('[data-fas-print]').click(); });
        await p.waitForTimeout(500); assert.ok(html.includes('@page{size:A4 landscape'), 'A4 landscape');
        const pp = await openPaper(b, html); await checkPaper(pp, 6, 'short'); if (process.env.PDF_OUT) fs.writeFileSync(process.env.PDF_OUT + '.short.pdf', await pp.pdf({ preferCSSPageSize: true, printBackground: true }));
        assert.match(await pp.textContent('.fas-head'), /كل الحركات مرحّلة/); assert.equal(await pp.locator('.fas-view th', { hasText: 'الإجراء' }).count(), 0, 'print: «مرحّل» in the head');
        const mp = await lines(pp); assert.ok(Math.max(...mp.map((x) => x.lines)) <= 4, 'print: rows stay short');
        assert.ok(!/<h2>[^<]*(Swnw|سونو)/.test(html) && html.includes('swnw-official-letterhead.png'), 'official paper, no centre name in the title');
        assert.ok(!/(^|\s)(مش|دي|بس|الخزنة)(\s|$)/.test(await pp.textContent('.fas-p')), 'formal wording on paper');
        await pp.close();
      }
      assert.deepEqual(errors, []); await p.close();
    }
    await longStatement(b, port);
    console.log('treasury-statement-layout-ui: ok');
  } finally { await b.close(); srv.close(); }
})().catch((e) => { console.error(e); process.exit(1); });
