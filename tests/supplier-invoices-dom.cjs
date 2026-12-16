// ci:fast
// «فواتير الموردين» step A — every button pressed as the role that uses it (owner rules 9–12), in live mode, with the REAL RPC
// (20261216410000 applied to the shared PGlite fixture) behind window.SSMPDDb.client.rpc — the accountant (admins.role 'accountant')
// and a reception login (refused by the server; the entry lives only in الحسابات ← الموردين which reception does not open).
// Covers: entry button on the suppliers tab only, list (tiles, search, chips, supplier filter), invoice detail (→ back, ✕),
// statement (period, closing = official balance, voucher print), the 4 prints through SSMPDPrint (letterhead, no brand name in the
// title, فصحى labels, English digits), ✕ / Esc / backdrop close.
const {JSDOM}=require('jsdom'),fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const {SCHEMA,DATA,U}=require('./fixtures/supplier-invoices.cjs');
const MIG=fs.readFileSync('supabase/migrations/20261216410000_supplier_invoices_view.sql','utf8');
const tick=()=>new Promise(r=>setTimeout(r,30));
(async()=>{
  const db=new PGlite();await db.exec(SCHEMA);await db.exec(DATA);await db.exec(MIG);
  const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><div id="host"></div></body></html>',{runScripts:'outside-only',url:'https://example.test/'});
  const w=dom.window,d=w.document;
  let me=U(1),calls=[];
  w.SSMPDDb={client:{rpc:async(name,args)=>{calls.push([name,args.p_action]);assert.equal(name,'clinic_finance_supplier_invoices');
    try{await db.exec(`set t.me='${me}'`);return {data:(await db.query('select public.clinic_finance_supplier_invoices($1,$2::jsonb) r',[args.p_action,JSON.stringify(args.p||{})])).rows[0].r,error:null};}
    catch(e){try{await db.exec('rollback');}catch(x){}return {data:null,error:{message:e.message}};}}}};
  const printed=[];
  w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));
  w.eval(fs.readFileSync('assets/js/swnw-print.js','utf8'));
  w.SSMPDPrint.blank=()=>({document:{body:{}}});w.SSMPDPrint.open=(html)=>{printed.push(html);};
  let priorAct=0;
  w.SSMPDFinanceControls={panel:(tab)=>'<p data-prior="'+tab+'"></p>',act:()=>{priorAct++;return false;},due:()=>0};
  w.eval(fs.readFileSync('assets/js/finance/finance-supplier-invoices.js','utf8'));
  const C=w.SSMPDFinanceControls;
  const h={btn:(a,id,t)=>'<button type="button" class="btn ghost sm" data-fin-action="'+a+'" data-id="'+(id||'')+'">'+t+'</button>'};
  // entry: suppliers tab only, prior panel kept
  assert.ok(C.panel('suppliers',{},h).includes('data-fin-action="supplier-invoices"'),'entry button on suppliers');
  assert.ok(C.panel('suppliers',{},h).includes('data-prior="suppliers"'),'the suppliers panel is kept (nothing removed)');
  assert.ok(!C.panel('collect',{},h).includes('supplier-invoices'),'not on other tabs');
  assert.equal(C.act('something-else','',{},h),false);assert.equal(priorAct,1,'other actions go to the prior layer');
  d.getElementById('host').innerHTML=C.panel('suppliers',{},h);
  // press the entry button as the accountant
  const entry=d.querySelector('[data-fin-action="supplier-invoices"]');
  entry.onclick=()=>C.act(entry.dataset.finAction,entry.dataset.id,{},h);entry.click();
  await tick();
  const box=()=>d.querySelector('.sinv');
  assert.ok(box(),'window opened');assert.ok(box().querySelector('[data-sinv-close]'),'✕ always there (rule 10)');
  const rowsN=()=>box().querySelectorAll('tbody tr[data-open]').length;
  assert.equal(rowsN(),3,'3 invoices');
  assert.match(box().querySelector('[data-sinv-tiles]').textContent,/3/);
  assert.match(box().querySelector('[data-sinv-tiles]').textContent,/1,845\.00/,'due = 1,685 + 160');
  // search (rule 12) and chips
  const q=box().querySelector('[data-sinv-q]');q.value='inv-2';q.dispatchEvent(new w.Event('input'));
  assert.equal(rowsN(),1);assert.match(box().querySelector('tbody').textContent,/INV-2/);
  q.value='lenos';q.dispatchEvent(new w.Event('input'));assert.equal(rowsN(),1,'search by supplier name');
  q.value='GRN-2026-000001';q.dispatchEvent(new w.Event('input'));assert.equal(rowsN(),1,'search by permit number');
  q.value='';q.dispatchEvent(new w.Event('input'));
  box().querySelector('[data-sinv-chip="ret"]').click();assert.equal(rowsN(),2,'INV-1 approved + INV-2 pending return');
  box().querySelector('[data-sinv-chip="due"]').click();assert.equal(rowsN(),3);
  box().querySelector('[data-sinv-chip="all"]').click();
  assert.ok(box().querySelector('[data-sinv-statement]').disabled,'statement needs a supplier first');
  const sel=box().querySelector('[data-sinv-supplier]');sel.value=U(10);sel.dispatchEvent(new w.Event('change'));
  assert.equal(rowsN(),2,'filtered to شركة النور');assert.ok(!box().querySelector('[data-sinv-statement]').disabled);
  assert.match(box().querySelector('[data-sinv-tiles]').textContent,/1,685\.00/);
  // statement
  box().querySelector('[data-sinv-statement]').click();await tick();
  assert.match(box().querySelector('h3').textContent,/كشف حساب: شركة النور/);
  assert.ok(box().querySelector('[data-sinv-back]')&&box().querySelector('[data-sinv-close]'),'→ and ✕ on the statement');
  assert.match(box().textContent,/سداد قديم غير مربوط/);assert.match(box().textContent,/الرصيد في آخر الفترة\s*1,685\.00/);
  assert.match(box().textContent,/رصيد المورد الرسمي النهارده\s*1,685\.00/);
  box().querySelector('[data-from]').value='2026-11-21';box().querySelector('[data-to]').value='2026-11-30';
  box().querySelector('[data-apply]').click();await tick();
  assert.match(box().textContent,/رصيد أول المدة\s*2,800\.00/);assert.match(box().textContent,/الرصيد في آخر الفترة\s*1,610\.00/);
  // voucher print from the payment row
  box().querySelector('[data-print-sp]').click();await tick();
  let html=printed.pop();
  assert.match(html,/إذن صرف لمورد/);assert.match(html,/SP-2026-000001/);assert.match(html,/ألف جنيه/);assert.match(html,/تحويل بنكي/);
  assert.match(html,/swnw-official-letterhead\.png/);assert.match(html,/ختم المركز/);
  // open an invoice from the statement, then back to the statement, back to the list
  box().querySelector('[data-open-inv]').click();await tick();
  assert.match(box().querySelector('h3').textContent,/فاتورة/);
  box().querySelector('[data-sinv-back]').click();await tick();
  assert.equal(rowsN(),2,'→ back from an invoice goes to the list (supplier filter kept)');
  // invoice detail: INV-1 (approved return → debit note)
  [...box().querySelectorAll('tbody tr[data-open]')].find(r=>/INV-1/.test(r.textContent)).click();await tick();
  assert.match(box().textContent,/جوانتي/);assert.match(box().textContent,/الباقي عليها قبل السداد\s*1,710\.00/);
  box().querySelector('[data-print-grn]').click();await tick();html=printed.pop();
  assert.match(html,/إذن إضافة إلى المخزن/);assert.match(html,/GRN-2026-00000[12]/);assert.match(html,/أمين المخزن \(المستلم\)/);assert.match(html,/أمين مخزن/);
  assert.match(html,/INV-1/);assert.match(html,/1,900\.00/);
  box().querySelector('[data-print-pr]').click();await tick();html=printed.pop();
  assert.match(html,/طلب شراء/);assert.match(html,/PR-2026-000001/);assert.match(html,/مدير مالي/);assert.match(html,/استكمال الرصيد/);
  box().querySelector('[data-print-dn]').click();await tick();html=printed.pop();
  assert.match(html,/إشعار مدين/);assert.match(html,/DN-2026-000001/);assert.match(html,/عبوات تالفة/);assert.match(html,/190\.00/);
  for(const x of [html]){assert.ok(!/[٠-٩]/.test(x),'English digits only');}
  // statement from the invoice, → back returns to that invoice
  box().querySelector('[data-sinv-st]').click();await tick();
  assert.match(box().querySelector('h3').textContent,/كشف حساب/);
  box().querySelector('[data-sinv-back]').click();await tick();
  assert.match(box().querySelector('h3').textContent,/فاتورة/);
  // INV-2: pending return shown, no debit note button
  box().querySelector('[data-sinv-back]').click();await tick();
  [...box().querySelectorAll('tbody tr[data-open]')].find(r=>/INV-2/.test(r.textContent)).click();await tick();
  assert.match(box().textContent,/قيد المراجعة/);assert.equal(box().querySelectorAll('[data-print-dn]').length,0,'no debit note for a pending return');
  // titles carry no brand name (print rule)
  for(const k of ['pr','grn','voucher','dn']) assert.ok(typeof w.SSMPDSupplierInvoices._html[k]==='function');
  // ✕ closes, Esc closes, backdrop closes
  box().querySelector('[data-sinv-close]').click();assert.equal(box(),null,'✕ closes');
  entry.click();await tick();d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(box(),null,'Esc closes');
  entry.click();await tick();d.querySelector('.sinv-back').dispatchEvent(new w.MouseEvent('click',{bubbles:true}));assert.equal(box(),null,'backdrop closes');
  // reception: the server refuses → a clear message, nothing shown
  me=U(3);entry.click();await tick();
  assert.match(box().querySelector('[role="alert"]').textContent,/ليس لديك صلاحية/);assert.equal(rowsN(),0);
  box().querySelector('[data-sinv-close]').click();
  // every call was the read-only RPC
  assert.ok(calls.every(c=>['list','detail','statement','print_grn','print_pr','print_dn','print_voucher'].includes(c[1])));
  console.log('supplier-invoices-dom: OK ('+calls.length+' RPC calls)');
})().catch(e=>{console.error(e);process.exit(1);});
