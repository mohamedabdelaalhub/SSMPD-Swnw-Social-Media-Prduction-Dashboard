// ci:fast
// «طلب سداد مورد» بالفواتير + «شيكات تحت الصرف» (step B) — every button pressed as its real role (rule 9), live mode, with the REAL
// RPCs (steps A + B applied to the shared PGlite fixture, the live supplier_command text) behind SSMPDDb.client.rpc: the accountant
// requests / links / clears, the financial manager approves (through the usual review) and is the only one who sees «ارتد».
// Also: the old suppliers button «طلب سداد مورد» opens the new window; an older form sending a payment without invoices opens it
// prefilled; validation messages; the voucher shows the invoices and the cheque; ✕ / Esc close.
const {JSDOM}=require('jsdom'),fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const tick=(ms=40)=>new Promise(r=>setTimeout(r,ms));
(async()=>{
  const db=new PGlite();for(const s of [SCHEMA,DATA,FIN,COMMAND,fs.readFileSync('supabase/migrations/20261216410000_supplier_invoices_view.sql','utf8'),fs.readFileSync('supabase/migrations/20261216420000_supplier_pay_by_invoice_cheques.sql','utf8')]) await db.exec(s);
  const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><div id="host"></div></body></html>',{runScripts:'outside-only',url:'https://example.test/'});
  const w=dom.window,d=w.document;let me=U(1);const ACC=U(1),FM=U(2);
  const call=async(fn,args)=>{await db.exec(`set t.me='${me}'`);try{const r=(await db.query(`select public.${fn}($1,$2::jsonb) r`,[args.p_action,JSON.stringify(args.p||{})])).rows[0].r;return {data:r,error:null};}catch(e){await db.exec('rollback').catch(()=>{});return {data:null,error:{message:e.message}};}};
  const used=[];let legacy=0;
  w.SSMPDDb={client:{rpc:async(fn,args)=>{used.push(fn+':'+args.p_action);return call(fn,args);}},financeSupplierCommand:()=>{legacy++;return Promise.resolve('x');}};
  const printed=[];
  w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));w.eval(fs.readFileSync('assets/js/swnw-print.js','utf8'));
  w.SSMPDPrint.blank=()=>({document:{body:{}}});w.SSMPDPrint.open=html=>printed.push(html);
  w.SSMPDFinanceControls={panel:t=>'<p data-prior="'+t+'"></p>',act:()=>false,due:()=>0};
  w.eval(fs.readFileSync('assets/js/finance/finance-supplier-invoices.js','utf8'));
  w.eval(fs.readFileSync('assets/js/finance/finance-supplier-pay.js','utf8'));
  const C=w.SSMPDFinanceControls,h={btn:(a,id,t)=>'<button type="button" data-fin-action="'+a+'" data-id="'+(id||'')+'">'+t+'</button>'};
  const review=async(id,ok)=>{me=FM;await db.exec(`set t.me='${FM}'`);await db.query(`select public.clinic_finance_supplier_command('review',$1::jsonb,null)`,[JSON.stringify({id,approve:ok,note:'معتمد من المدير المالي'})]);me=ACC;};
  const D={can_create:true,can_review:false,active_shifts:[{id:U(600),register_name:'خزينة المحاسب'}]};
  // entry buttons
  let html=C.panel('suppliers',D,h);
  assert.ok(html.includes('data-fin-action="supplier-pay"')&&html.includes('data-fin-action="supplier-cheques"')&&html.includes('data-fin-action="supplier-invoices"')&&html.includes('data-prior="suppliers"'));
  assert.ok(!C.panel('suppliers',{can_create:false},h).includes('data-fin-action="supplier-pay"'),'no request button without create (rule 9)');
  const box=()=>d.querySelector('.spay-back .sinv');
  // 20261220050000: the window opens on «مبلغ واحد على الحساب»; these checks are for «أختار فواتير بنفسي»
  const pm=()=>{const b=box().querySelector('[data-mode="pick"]');assert.ok(b,'mode toggle');b.click();};
  // the existing «طلب سداد مورد» (open-disbursement supplier_payment) opens the new window
  assert.equal(C.act('open-disbursement','supplier_payment',D,h),true);await tick();
  assert.ok(box()&&box().querySelector('[data-spay-close]'),'✕ (rule 10)');
  const s=box().querySelector('[data-sup]');s.value=U(10);s.dispatchEvent(new w.Event('change'));await tick();pm();
  const picks=()=>[...box().querySelectorAll('[data-pick]')];
  assert.deepEqual(picks().map(p=>p.textContent.match(/INV-\d/)[0]),['INV-1','INV-2']);
  assert.match(box().textContent,/سداد قديم غير مربوط/);assert.ok(box().querySelector('[data-link]'));
  const send=async()=>{box().querySelector('[data-send]').click();await tick(80);};
  await send();assert.match(box().querySelector('[data-err]').textContent,/فاتورة واحدة على الأقل/);
  const tickP=(i,amt)=>{const p=picks()[i];const c=p.querySelector('[data-chk]');c.checked=true;c.dispatchEvent(new w.Event('change'));if(amt!=null){const a=p.querySelector('[data-amt]');a.value=String(amt);a.dispatchEvent(new w.Event('input'));}};
  tickP(0,500);tickP(1);
  assert.equal(picks()[1].querySelector('[data-amt]').value,'600.00','auto-fills what is left');
  assert.match(box().querySelector('[data-total]').textContent,/1,100\.00/);assert.equal(box().querySelector('[data-n]').textContent,'2');
  picks()[1].querySelector('[data-amt]').value='700';picks()[1].querySelector('[data-amt]').dispatchEvent(new w.Event('input'));
  box().querySelector('[data-note]').value='سداد ديسمبر';await send();assert.match(box().querySelector('[data-err]').textContent,/أكبر من الباقي/);
  picks()[1].querySelector('[data-amt]').value='600';picks()[1].querySelector('[data-amt]').dispatchEvent(new w.Event('input'));
  await send();assert.match(box().querySelector('[data-err]').textContent,/رقم العملية/);
  box().querySelector('[data-ref]').value='TRX-20';await send();
  assert.match(box().textContent,/اتبعت للاعتماد — 1,100\.00 على 2 فاتورة/);
  const P1=(await db.query(`select id from clinic_finance.supplier_actions where reference='TRX-20'`)).rows[0].id;
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.supplier_payment_invoices where action_id=$1`,[P1])).rows[0].n,2);
  box().querySelector('[data-spay-done]').click();assert.equal(box(),null);
  // cheque
  C.act('supplier-pay','',D,h);await tick();s.value;box().querySelector('[data-sup]').value=U(10);box().querySelector('[data-sup]').dispatchEvent(new w.Event('change'));await tick();pm();
  assert.deepEqual(picks().map(p=>p.textContent.match(/INV-\d/)[0]),['INV-1'],'INV-2 fully reserved by the pending request');
  tickP(0,100);const m=box().querySelector('[data-method]');m.value='cheque';m.dispatchEvent(new w.Event('change'));
  assert.equal(box().querySelector('[data-chq]').hidden,false,'cheque fields shown for «شيك»');assert.equal(box().querySelector('[data-shift-row]').hidden,true);
  assert.equal(box().querySelector('[data-cpayee]').value,'شركة النور','payee defaults to the supplier');
  box().querySelector('[data-note]').value='شيك ديسمبر';await send();assert.match(box().querySelector('[data-err]').textContent,/رقم الشيك/);
  box().querySelector('[data-cno]').value='00412387';box().querySelector('[data-cbank]').value='البنك الأهلي — الحساب الجاري';
  await send();assert.match(box().textContent,/اتبعت للاعتماد — 100\.00 على 1 فاتورة/);
  const Q1=(await db.query(`select action_id from clinic_finance.supplier_cheques where cheque_no='00412387'`)).rows[0].action_id;
  m.value;box().querySelector('[data-spay-close]').click();
  // cash shows the shift picker
  C.act('supplier-pay','',D,h);await tick();box().querySelector('[data-sup]').value=U(10);box().querySelector('[data-sup]').dispatchEvent(new w.Event('change'));await tick();pm();
  box().querySelector('[data-method]').value='cash';box().querySelector('[data-method]').dispatchEvent(new w.Event('change'));
  assert.equal(box().querySelector('[data-shift-row]').hidden,false);assert.match(box().querySelector('[data-shift]').textContent,/خزينة المحاسب/);
  // link the old 1000 payment to INV-1 (auto-fills ≤ what is left on the invoice and on the payment)
  box().querySelector('[data-link]').click();await tick();
  assert.match(box().querySelector('h3').textContent,/ربط سداد قديم/);
  const lp=box().querySelector('[data-pick] [data-chk]');lp.checked=true;lp.dispatchEvent(new w.Event('change'));
  assert.equal(box().querySelector('[data-pick] [data-amt]').value,'1000.00');
  box().querySelector('[data-save]').click();await tick(80);
  assert.match(box().querySelector('h3').textContent,/طلب سداد مورد/,'back to the request window');
  assert.ok(!/سداد قديم غير مربوط/.test(box().textContent),'nothing left to link');
  box().querySelector('[data-spay-close]').click();
  // the financial manager approves both requests (review, maker ≠ checker)
  await review(P1,true);await review(Q1,true);
  // cheques window as the accountant: «اتصرف» shown (due today), «ارتد» not (financial manager only)
  C.act('supplier-cheques','',D,h);await tick(80);
  assert.match(box().textContent,/00412387/);assert.match(box().textContent,/مستحق/);
  assert.ok(box().querySelector('[data-clear]'));assert.equal(box().querySelector('[data-bounce]'),null,'no «ارتد» for the accountant');
  w.prompt=()=>'ظهر في كشف البنك';box().querySelector('[data-clear]').click();await tick(120);
  assert.match(box().textContent,/اتصرف/);assert.equal(box().querySelector('[data-clear]'),null);
  assert.equal((await db.query(`select status from clinic_finance.supplier_cheques where action_id=$1`,[Q1])).rows[0].status,'cleared');
  box().querySelector('[data-spay-close]').click();
  // the financial manager sees «ارتد» on a due cheque
  me=ACC;await db.exec(`set t.me='${ACC}'`);
  const Q2=(await call('clinic_finance_supplier_pay',{p_action:'request',p:{supplier_id:U(10),method:'cheque',note:'شيك تاني',token:U(700),invoices:[{id:U(50),amount:20}],cheque:{no:'555',bank:'بنك',due_date:new Date(Date.now()+2*3600e3).toISOString().slice(0,10),payee:'شركة النور'}}})).data.id;
  await review(Q2,true);me=FM;
  C.act('supplier-cheques','',D,h);await tick(80);
  assert.ok(box().querySelector('[data-bounce]'),'«ارتد» for the financial manager');
  w.prompt=()=>'رصيد غير كافي';box().querySelector('[data-bounce]').click();await tick(120);
  assert.match(box().textContent,/ارتد/);box().querySelector('[data-spay-close]').click();me=ACC;
  // the voucher of the cheque payment: invoices + cheque
  w.SSMPDSupplierInvoices.open();await tick();
  const sup=d.querySelector('.sinv [data-sinv-supplier]');sup.value=U(10);sup.dispatchEvent(new w.Event('change'));
  d.querySelector('.sinv [data-sinv-statement]').click();await tick(80);
  const sp=[...d.querySelectorAll('.sinv [data-print-sp]')];assert.ok(sp.length>=2,'vouchers for the approved payments');
  for(const b of sp){b.click();await tick(80);}
  html=printed.find(x=>/00412387/.test(x));assert.ok(html,'cheque voucher printed');
  assert.match(html,/طريقة الدفع:<\/span> شيك/);assert.match(html,/صُرف من البنك/);assert.match(html,/البنك الأهلي/);
  assert.ok(printed.some(x=>/555/.test(x)&&/ارتد ولم يُصرف/.test(x)),'the bounced cheque voucher says so');assert.match(html,/INV-1/);assert.match(html,/استلمت الشيك/);
  html=printed.find(x=>/TRX-20/.test(x));assert.ok(html&&/INV-2/.test(html)&&/مسدّدة بالكامل/.test(html),'bank voucher lists both invoices');
  d.querySelector('.sinv [data-sinv-close]').click();
  // an older form sending a supplier payment without invoices opens the new window instead
  await assert.rejects(w.SSMPDDb.financeSupplierCommand('request',{kind:'supplier_payment',supplier_id:U(10),amount:5,method:'bank',reference:'OLD-1',note:'قديم'},'t'),/لازم تختار الفواتير/);
  await tick(80);assert.match(box().querySelector('h3').textContent,/طلب سداد مورد/);assert.equal(box().querySelector('[data-ref]').value,'OLD-1','prefilled');
  assert.equal(legacy,0,'nothing sent through the old path');
  w.SSMPDDb.financeSupplierCommand('review',{id:'x'},'t');assert.equal(legacy,1,'other commands pass through');
  d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(box(),null,'Esc closes');
  console.log('supplier-pay-dom: OK ('+used.length+' RPC calls)');
})().catch(e=>{console.error(e);process.exit(1);});
