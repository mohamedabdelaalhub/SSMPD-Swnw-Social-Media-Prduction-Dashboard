// ci:fast
// «طلب سداد مورد» — «مبلغ واحد على الحساب» + «الخصم من المنبع» + «إشعار خصم وتحصيل تحت حساب الضريبة» (20261220050000), pressed as the real
// roles (rule 9), live mode, REAL RPCs (steps A+B+C + the opening balance + this migration on the shared PGlite fixture, the live
// supplier_command): the accountant types one amount → the preview spreads it oldest first (opening balance, then invoices; «مسددة
// بالكامل» / the red amount left), an amount above everything open is refused, the withholding (services 3% on an edited base) shows
// the three tiles and needs the supplier's tax number, cheque + withholding is not offered, the financial manager approves through
// the usual review, then «اطبع إشعار الخصم» (lazy-loaded printer) prints the notice on the letterhead from the request window and
// from the supplier statement; «أختار فواتير بنفسي» still shows the invoices; ✕ and Esc close.
const {JSDOM}=require('jsdom'),fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const tick=(ms=80)=>new Promise(r=>setTimeout(r,ms));
const OPEN=`create function clinic_finance.supplier_command_pre_opening(text,jsonb,uuid) returns uuid language sql as $$select null::uuid$$;
alter table clinic_finance.supplier_actions add constraint supplier_actions_kind_check check (kind in ('supplier_payment','supplier_refund','supplier_return','patient_return','supplier_opening'));
insert into clinic_finance.supplier_actions(id,kind,supplier_id,amount,reference,note,payload,created_by,created_at,status,reviewed_by,reviewed_at) values
 ('${U(80)}','supplier_opening','${U(10)}',26507,'OB-1','رصيد افتتاحي','{"direction":"payable","as_of":"2026-11-30"}','${U(1)}','2026-12-16 20:00+02','approved','${U(2)}','2026-12-16 21:00+02');
insert into clinic_finance.supplier_events(supplier_id,amount,description,created_at) values('${U(10)}',26507,'رصيد افتتاحي — OB-1','2026-12-16 21:00+02');`;
(async()=>{
  const db=new PGlite();
  for(const s of [SCHEMA,DATA,FIN,COMMAND,...['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8')),OPEN,
    fs.readFileSync('supabase/migrations/20261217020000_supplier_pay_opening.sql','utf8'),`insert into clinic_finance.accounts values('2141','ضرائب مستقطعة مستحقة','liability')`,
    fs.readFileSync('supabase/migrations/20261220050000_supplier_pay_amount_wht.sql','utf8')]) await db.exec(s);
  const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>',{runScripts:'outside-only',url:'https://example.test/'});
  const w=dom.window,d=w.document;let me=U(1);const used=[];
  const call=async(fn,args)=>{await db.exec(`set t.me='${me}'`);try{return {data:(await db.query(`select public.${fn}($1,$2::jsonb) r`,[args.p_action,JSON.stringify(args.p||{})])).rows[0].r,error:null};}catch(e){await db.exec('rollback').catch(()=>{});return {data:null,error:{message:e.message}};}};
  w.SSMPDDb={client:{rpc:async(fn,args)=>{used.push(args.p_action);return call(fn,args);}},financeSupplierCommand:()=>Promise.resolve()};
  const printed=[],lazy=[];
  w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));w.eval(fs.readFileSync('assets/js/swnw-print.js','utf8'));
  const realOpen=w.SSMPDPrint.open;w.SSMPDPrint.blank=()=>({document:{body:{}}});w.SSMPDPrint.open=h=>printed.push(h);
  w.SSMPDLazy={script:list=>{lazy.push(list[0]);w.eval(fs.readFileSync(list[0].split('?')[0],'utf8'));return Promise.resolve();}};
  w.SSMPDFinanceControls={panel:t=>'',act:()=>false,due:()=>0};
  for(const f of ['finance-supplier-invoices','finance-supplier-pay','finance-supplier-return']) w.eval(fs.readFileSync('assets/js/finance/'+f+'.js','utf8'));
  assert.equal(w.SSMPDWhtNotice,undefined,'the notice printer is not loaded up front');
  const C=w.SSMPDFinanceControls,h={btn:(a,id,t)=>'<button data-fin-action="'+a+'">'+t+'</button>'};
  const box=()=>d.querySelector('.spay-back .sinv'),q=s=>box().querySelector(s);
  const type=(sel,v,ev='input')=>{const e=q(sel);e.value=v;e.dispatchEvent(new w.Event(ev));};
  const openFor=async()=>{C.act('supplier-pay','',{can_create:true},h);await tick();type('[data-sup]',U(10),'change');await tick(150);};
  await openFor();
  assert.ok(q('[data-spay-close]'),'✕ (rule 10)');
  assert.equal(q('[data-mode="amount"]').getAttribute('aria-pressed'),'true','«مبلغ واحد على الحساب» is the default');
  assert.equal(q('[data-part-pick]').hidden,true);assert.equal(q('[data-part-amount]').hidden,false);
  assert.match(q('[data-part-amount]').textContent,/الرقم ده لازم يطابق كشف حساب المورد/);
  const ctx=(await call('clinic_finance_supplier_pay',{p_action:'context',p:{supplier_id:U(10)}})).data,openTotal=Number(ctx.open_total);
  assert.ok(openTotal>26507,'opening + invoices are open');
  const fmt=n=>Number(n).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
  assert.equal(q('[data-t-before]').textContent,fmt(openTotal),'tile: الباقي للمورد قبل السداد');
  // one amount → oldest first
  type('[data-pay-amt]','26600');await tick(450);
  const rows=[...box().querySelectorAll('[data-preview] tbody tr')];
  assert.equal(rows.length,2,'the opening balance, then the oldest invoice');
  assert.match(rows[0].textContent,/رصيد افتتاحي/);assert.match(rows[0].textContent,/26,507\.00/);assert.ok(rows[0].querySelector('.spay-ok'),'«مسددة بالكامل»');
  assert.match(rows[1].textContent,/INV-1/);assert.match(rows[1].textContent,/93\.00/);assert.ok(rows[1].querySelector('.spay-due-amt'),'what is left on the invoice in red');
  assert.equal(q('[data-t-paid]').textContent,'26,600.00');assert.equal(q('[data-t-after]').textContent,fmt(openTotal-26600));
  assert.equal(q('[data-n]').textContent,'2');
  // above everything open → refused here and by the server
  type('[data-pay-amt]',String(openTotal+1));await tick(450);
  assert.match(q('[data-preview]').textContent,/أكبر من الباقي كله للمورد/);
  type('[data-ref]','TRX-55');type('[data-note]','سداد على الحساب');
  q('[data-send]').click();await tick(150);assert.match(q('[data-err]').textContent,/أكبر من الباقي كله/);
  const srv=await call('clinic_finance_supplier_pay',{p_action:'request',p:{supplier_id:U(10),mode:'amount',amount:openTotal+1,method:'bank',reference:'X',note:'سداد',token:U(901)}});
  assert.match(srv.error.message,/أكبر من الباقي كله/,'the server refuses it too');
  type('[data-pay-amt]','26600');await tick(450);
  // withholding: cheque is not offered with it
  type('[data-method]','cheque','change');assert.equal(q('[data-wht]').disabled,true);assert.equal(q('[data-wht-cheque]').hidden,false);
  type('[data-method]','bank','change');assert.equal(q('[data-wht]').disabled,false);
  const chk=q('[data-wht]');chk.checked=true;chk.dispatchEvent(new w.Event('change'));
  assert.equal(q('[data-wbox]').hidden,false);assert.equal(q('[data-wbase]').value,'26600.00','the base defaults to the paid amount');
  assert.equal(q('[data-w-amt]').textContent,'266.00','supplies 1% by default');
  q('[data-wkind="services"]').click();assert.equal(q('[data-wkind="services"]').getAttribute('aria-pressed'),'true');
  type('[data-wbase]','20000');
  assert.equal(q('[data-w-rate]').textContent,'3');assert.equal(q('[data-w-paid]').textContent,'26,600.00');assert.equal(q('[data-w-amt]').textContent,'600.00');assert.equal(q('[data-w-net]').textContent,'26,000.00');
  type('[data-wbase]','30000');q('[data-send]').click();await tick(150);assert.match(q('[data-err]').textContent,/مش أكبر من المدفوع/);
  type('[data-wbase]','20000');q('[data-send]').click();await tick(150);assert.match(q('[data-err]').textContent,/9 أرقام/);
  type('[data-wtax]','123-456-789');q('[data-send]').click();await tick(250);
  assert.match(box().textContent,/اتبعت للاعتماد — 26,600\.00 على 2 بند/);assert.match(box().textContent,/600\.00/);assert.match(box().textContent,/26,000\.00/);
  const id=(await db.query(`select id from clinic_finance.supplier_actions where reference='TRX-55'`)).rows[0].id;
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.supplier_payment_invoices where action_id=$1`,[id])).rows[0].n,2,'real invoice links');
  assert.equal((await db.query(`select tax_registration_no t from public.inventory_suppliers where id=$1`,[U(10)])).rows[0].t,'123-456-789','saved on the supplier');
  q('[data-spay-done]').click();assert.equal(box(),null);
  // no notice before approval
  await openFor();assert.equal(q('[data-notice]'),null,'no notice while pending');
  assert.equal(q('[data-wtax]').value,'123-456-789','the tax number is prefilled next time');
  q('[data-spay-close]').click();
  // the financial manager approves (maker ≠ checker)
  await db.exec(`set t.me='${U(2)}'`);await db.query(`select public.clinic_finance_supplier_command('review',$1::jsonb,null)`,[JSON.stringify({id,approve:true,note:'معتمد'})]);
  const ent=(await db.query(`select e.source,l.account,l.debit,l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source_id=$1 order by e.source,l.account`,[id])).rows.map(r=>[r.source,r.account,Number(r.debit),Number(r.credit)]);
  assert.deepEqual(ent,[['supplier_payment','1112',0,26000],['supplier_payment','2111',26000,0],['supplier_wht','2111',600,0],['supplier_wht','2141',0,600]]);
  // «اطبع إشعار الخصم» in the request window (lazy-loaded printer)
  await openFor();const nb=q('[data-notice]');assert.ok(nb,'«اطبع إشعار الخصم»');assert.equal(nb.textContent,'اطبع إشعار الخصم');
  nb.click();await tick(200);
  assert.equal(lazy.length,1);assert.match(lazy[0],/^assets\/js\/finance\/finance-wht-notice\.js\?v=[A-Za-z0-9._-]+$/,'loaded on demand (the ?v= stamp is set after merge)');
  let html=printed.pop();assert.ok(html,'printed');
  assert.match(html,/swnw-official-letterhead\.png/,'official letterhead');
  const h2=html.match(/<h2>([^<]*)<\/h2>/)[1],ttl=html.match(/<title>([^<]*)<\/title>/)[1];
  assert.equal(h2,'إشعار خصم وتحصيل تحت حساب الضريبة');
  for(const t of [h2,ttl])assert.ok(!/سونو|Swnw|Sono/i.test(t),'no centre name in the title');
  assert.match(html,/WHT-\d{4}-\d{6}/);assert.match(html,/شركة دار النقاهة الطبية/);assert.match(html,/758-688-423/);assert.match(html,/123-456-789/);
  assert.match(html,/رصيد افتتاحي/);assert.match(html,/INV-1/);assert.match(html,/خدمات/);assert.match(html,/600\.00/);assert.match(html,/26,000\.00/);
  assert.match(html,/المحاسب/);assert.match(html,/المدير المالي/);assert.match(html,/ختم المركز/);assert.match(html,/الربع الضريبي/);
  assert.ok(!/[٠-٩]/.test(html),'English digits only');
  q('[data-spay-close]').click();
  // re-print from the supplier statement
  w.SSMPDSupplierInvoices.open();await tick();
  const sup=d.querySelector('.sinv [data-sinv-supplier]');sup.value=U(10);sup.dispatchEvent(new w.Event('change'));
  d.querySelector('.sinv [data-sinv-statement]').click();await tick(200);
  const sb=d.querySelector('.sinv [data-wht-notices] [data-notice]');assert.ok(sb,'the notice is listed in the statement');
  sb.click();await tick(200);assert.match(printed.pop()||'',/إشعار خصم وتحصيل تحت حساب الضريبة/);
  d.querySelector('.sinv [data-sinv-close]').click();
  // «أختار فواتير بنفسي» still shows the invoices
  await openFor();q('[data-mode="pick"]').click();assert.equal(q('[data-part-pick]').hidden,false);assert.ok(box().querySelectorAll('[data-pick]').length>=1);
  d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(box(),null,'Esc closes');
  // reception cannot see the preview (rule 9: the request button is shown only with can_create)
  me=U(3);assert.ok((await call('clinic_finance_supplier_pay',{p_action:'allocate',p:{supplier_id:U(10),amount:1}})).error,'reception refused');
  void realOpen;console.log('supplier-pay-amount-wht-dom: OK ('+used.length+' RPC calls)');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
