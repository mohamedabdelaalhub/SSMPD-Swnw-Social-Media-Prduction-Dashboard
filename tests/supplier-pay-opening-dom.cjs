// ci:fast
// The supplier's opening balance in «طلب سداد مورد» (20261217020000) — pressed as the real roles (rule 9), live mode, REAL RPCs
// (steps A+B+C + this migration on the shared PGlite fixture, the live supplier_command): the accountant ticks «رصيد افتتاحي (حتى …)»,
// pays part of it, the financial manager approves through the usual review, and the voucher lists the opening line.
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
  for(const s of [SCHEMA,DATA,FIN,COMMAND,...['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8')),OPEN,fs.readFileSync('supabase/migrations/20261217020000_supplier_pay_opening.sql','utf8')]) await db.exec(s);
  const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>',{runScripts:'outside-only',url:'https://example.test/'});
  const w=dom.window,d=w.document;let me=U(1);
  w.SSMPDDb={client:{rpc:async(fn,args)=>{await db.exec(`set t.me='${me}'`);try{return {data:(await db.query(`select public.${fn}($1,$2::jsonb) r`,[args.p_action,JSON.stringify(args.p||{})])).rows[0].r,error:null};}catch(e){await db.exec('rollback').catch(()=>{});return {data:null,error:{message:e.message}};}}},financeSupplierCommand:()=>Promise.resolve()};
  const printed=[];
  w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));w.eval(fs.readFileSync('assets/js/swnw-print.js','utf8'));
  w.SSMPDPrint.blank=()=>({document:{body:{}}});w.SSMPDPrint.open=h=>printed.push(h);
  w.SSMPDFinanceControls={panel:t=>'',act:()=>false,due:()=>0};
  for(const f of ['finance-supplier-invoices','finance-supplier-pay','finance-supplier-return']) w.eval(fs.readFileSync('assets/js/finance/'+f+'.js','utf8'));
  const C=w.SSMPDFinanceControls,h={btn:(a,id,t)=>'<button data-fin-action="'+a+'">'+t+'</button>'};
  const box=()=>d.querySelector('.spay-back .sinv');
  // 20261220050000: the window opens on «مبلغ واحد على الحساب»; these checks are for «أختار فواتير بنفسي»
  const pm=()=>{const b=box().querySelector('[data-mode="pick"]');assert.ok(b,'mode toggle');b.click();};
  C.act('supplier-pay','',{can_create:true},h);await tick();
  const s=box().querySelector('[data-sup]');s.value=U(10);s.dispatchEvent(new w.Event('change'));await tick(150);pm();
  const pick=[...box().querySelectorAll('[data-pick]')].find(p=>p.getAttribute('data-pick')===U(80));
  assert.ok(pick,'the opening balance is a payable line');assert.match(pick.textContent,/رصيد افتتاحي \(حتى 30\/11\/2026\)/);assert.match(pick.textContent,/26,507\.00/);
  const chk=pick.querySelector('[data-chk]');chk.checked=true;chk.dispatchEvent(new w.Event('change'));
  assert.equal(pick.querySelector('[data-amt]').value,'26507.00');
  pick.querySelector('[data-amt]').value='7000';pick.querySelector('[data-amt]').dispatchEvent(new w.Event('input'));
  box().querySelector('[data-ref]').value='TRX-7000';box().querySelector('[data-note]').value='دفعة من الرصيد الافتتاحي';
  box().querySelector('[data-send]').click();await tick(200);
  assert.match(box().textContent,/اتبعت للاعتماد — 7,000\.00 على 1 فاتورة/);
  const id=(await db.query(`select action_id from clinic_finance.supplier_payment_invoices where opening_id=$1`,[U(80)])).rows[0].action_id;
  box().querySelector('[data-spay-done]').click();
  await db.exec(`set t.me='${U(2)}'`);await db.query(`select public.clinic_finance_supplier_command('review',$1::jsonb,null)`,[JSON.stringify({id,approve:true,note:'معتمد'})]);
  // reopen: 19,507 left
  C.act('supplier-pay','',{can_create:true},h);await tick();const s2=box().querySelector('[data-sup]');s2.value=U(10);s2.dispatchEvent(new w.Event('change'));await tick(150);pm();
  assert.match([...box().querySelectorAll('[data-pick]')].find(p=>p.getAttribute('data-pick')===U(80)).textContent,/19,507\.00/);
  box().querySelector('[data-spay-close]').click();
  // the voucher lists the opening line
  w.SSMPDSupplierInvoices.open();await tick(150);
  const sel=d.querySelector('.sinv [data-sinv-supplier]');sel.value=U(10);sel.dispatchEvent(new w.Event('change'));
  d.querySelector('.sinv [data-sinv-statement]').click();await tick(200);
  assert.match(d.querySelector('.sinv').textContent,/سداد على فواتير رصيد افتتاحي/);
  for(const b of d.querySelectorAll('.sinv [data-print-sp]')){b.click();await tick(120);}
  const v=printed.find(x=>/TRX-7000/.test(x));assert.ok(v,'voucher printed');assert.match(v,/رصيد افتتاحي \(حتى 30\/11\/2026\)/);assert.match(v,/7,000\.00/);assert.ok(!/غير مربوطة بفاتورة محددة/.test(v));
  d.querySelector('.sinv [data-sinv-close]').click();
  console.log('supplier-pay-opening-dom: OK');
})().catch(e=>{console.error(e);process.exit(1);});
