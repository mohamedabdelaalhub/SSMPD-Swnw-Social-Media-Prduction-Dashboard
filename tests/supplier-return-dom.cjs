// ci:fast
// «مرتجع من فاتورة» + «إشعار مدين» (step C) — every button pressed as its real role (rule 9), live mode, REAL RPCs (steps A + B + C on
// the shared PGlite fixture with the live supplier_command): the financial manager (finance + store permission) requests, the owner
// approves (maker ≠ checker); the accountant (no store permission) never sees «مرتجع من الفاتورة دي». ✕ / Esc / إلغاء close.
process.env.FIXED_DAY_NOW=process.env.FIXED_DAY_NOW||'2026-12-20T10:00:00Z';require('./helpers/fixed-day.cjs'); // debit notes are numbered per year; the one below is 2026
const {JSDOM}=require('jsdom'),fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const tick=(ms=60)=>new Promise(r=>setTimeout(r,ms));
(async()=>{
  const db=new PGlite();for(const s of [SCHEMA,DATA,FIN,COMMAND].concat(['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8')))) await db.exec(s);
  const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>',{runScripts:'outside-only',url:'https://example.test/'});
  const w=dom.window,d=w.document;let me=U(2);const FM=U(2),ACC=U(1),OWN=U(5);
  w.SSMPDDb={client:{rpc:async(fn,args)=>{await db.exec(`set t.me='${me}'`);try{return {data:(await db.query(`select public.${fn}($1,$2::jsonb) r`,[args.p_action,JSON.stringify(args.p||{})])).rows[0].r,error:null};}catch(e){await db.exec('rollback').catch(()=>{});return {data:null,error:{message:e.message}};}}},financeSupplierCommand:()=>Promise.resolve()};
  const printed=[];
  w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));w.eval(fs.readFileSync('assets/js/swnw-print.js','utf8'));
  w.SSMPDPrint.blank=()=>({document:{body:{}}});w.SSMPDPrint.open=h=>printed.push(h);
  w.SSMPDFinanceControls={panel:t=>'<p data-prior="'+t+'"></p>',act:()=>false,due:()=>0};
  for(const f of ['finance-supplier-invoices','finance-supplier-pay','finance-supplier-return']) w.eval(fs.readFileSync('assets/js/finance/'+f+'.js','utf8'));
  const C=w.SSMPDFinanceControls,h={btn:(a,id,t)=>'<button data-fin-action="'+a+'">'+t+'</button>'};
  const html=C.panel('suppliers',{can_create:true},h);
  assert.ok(html.includes('data-fin-action="supplier-returns"')&&html.includes('data-fin-action="supplier-invoices"')&&html.includes('data-fin-action="supplier-pay"')&&html.includes('data-prior="suppliers"'));
  const top=()=>[...d.querySelectorAll('.sinv')].pop();
  const openInvoice=async ref=>{w.SSMPDSupplierInvoices.open();await tick();[...top().querySelectorAll('tbody tr[data-open]')].find(r=>r.textContent.includes(ref)).click();await tick(150);};
  // accountant: no return button (no store permission → the server would refuse)
  me=ACC;await openInvoice('INV-1');assert.equal(top().querySelector('[data-sret-open]'),null,'hidden for the accountant');
  top().querySelector('[data-sinv-close]').click();
  // financial manager: button, window, validation, send
  me=FM;await openInvoice('INV-1');
  const b=top().querySelector('[data-sret-open]');assert.ok(b,'«مرتجع من الفاتورة دي» for the financial manager');b.click();await tick(150);
  const R=()=>d.querySelector('.sret-back .sinv');
  assert.match(R().querySelector('h3').textContent,/مرتجع من فاتورة INV-1/);assert.ok(R().querySelector('[data-sret-close]'),'✕');
  R().querySelector('[data-send]').click();await tick();assert.match(R().querySelector('[data-err]').textContent,/صنف واحد على الأقل/);
  const q=R().querySelector('[data-q]');q.value='19';q.dispatchEvent(new w.Event('input'));
  R().querySelector('[data-send]').click();await tick();assert.match(R().querySelector('[data-err]').textContent,/أكبر من المتاح \(18\)/);
  q.value='3';q.dispatchEvent(new w.Event('input'));assert.match(R().querySelector('[data-total]').textContent,/285\.00/);
  R().querySelector('[data-send]').click();await tick();assert.match(R().querySelector('[data-err]').textContent,/سبب الإرجاع/);
  R().querySelector('[data-reason]').value='عبوات تالفة';R().querySelector('[data-send]').click();await tick(150);
  assert.match(R().textContent,/اتبعت للاعتماد — 1 صنف/);R().querySelector('[data-done]').click();await tick(150);
  assert.equal(R(),null);assert.match(top().querySelector('h3').textContent,/فاتورة/,'back on the invoice');
  // the maker sees her request, without approve buttons
  C.act('supplier-returns','',{},h);await tick(150);
  assert.match(R().textContent,/INV-1/);assert.match(R().textContent,/طلبك/);assert.equal(R().querySelector('[data-yes]'),null,'maker ≠ checker');
  R().querySelector('[data-sret-close]').click();
  // a second return on INV-2 to reject
  me=FM;await db.exec(`set t.me='${FM}'`);await db.query(`select public.clinic_finance_supplier_return('request',$1::jsonb)`,[JSON.stringify({receipt_id:U(51),reason:'مقاس غلط',token:U(820),lines:[{movement_id:U(61),quantity:1}]})]);
  // the owner approves INV-1, prints the debit note, rejects INV-2
  me=OWN;C.act('supplier-returns','',{},h);await tick(150);
  assert.equal(R().querySelectorAll('[data-yes]').length,2);
  w.prompt=()=>'الأصناف اتفحصت';R().querySelector('[data-yes]').click();await tick(250);
  assert.match(R().textContent,/اتعتمد المرتجع وخرج من المخزن/);
  R().querySelector('[data-dn]').click();await tick(150);
  const dn=printed.pop();assert.match(dn,/إشعار مدين/);assert.match(dn,/DN-2026-000002/);assert.match(dn,/جوانتي/);assert.match(dn,/285\.00/);assert.match(dn,/INV-1/);assert.match(dn,/عبوات تالفة/);
  w.prompt=()=>'مش مطابق';R().querySelector('[data-no]').click();await tick(250);
  assert.match(R().textContent,/اترفض المرتجع/);assert.match(R().textContent,/مفيش مرتجعات مستنية الاعتماد/);
  assert.equal((await db.query(`select count(*)::int n from public.inventory_movements where reference_type='supplier_return'`)).rows[0].n,2,'the older one + the approved one');
  d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(R(),null,'Esc closes');
  // invoice detail now lists the return with its debit note
  me=FM;await openInvoice('INV-1');assert.equal(top().querySelectorAll('[data-print-dn]').length,2);
  console.log('supplier-return-dom: OK');
})().catch(e=>{console.error(e);process.exit(1);});
