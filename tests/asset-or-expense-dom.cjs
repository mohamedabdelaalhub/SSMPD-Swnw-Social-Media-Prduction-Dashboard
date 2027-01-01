// ci:fast
// «مصروف أو أصل ثابت» + «معدلات الإهلاك» — every button pressed as its real role (rule 9), live mode, the REAL RPC (supplier steps
// A+B+C + 20261217010000 on the shared PGlite fixture, the live post_inventory_usage) behind SSMPDDb.client.rpc: the accountant
// registers (and edits the rates table), the financial manager approves (maker ≠ checker). The screen file loads with its screen
// (SSMPDLazy, owner rule 2026-12-16). ✕ / Esc close; validation messages; default vs edited rate shown to the approver.
const {JSDOM}=require('jsdom'),fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const tick=(ms=80)=>new Promise(r=>setTimeout(r,ms));
const USAGE=fs.readFileSync('tests/fixtures/post-inventory-usage-live.sql','utf8');
const EXTRA=`create table clinic_finance.shifts(id uuid primary key default gen_random_uuid());insert into clinic_finance.shifts(id) values('${U(600)}');
insert into clinic_finance.accounts values('1211','تكلفة الأصول الثابتة','asset'),('5123','استهلاك مستلزمات','expense'),('05','المصروفات','expense'),('05040201','مصاريف مستلزمات طبية','expense');
create table clinic_finance.business_requests(id uuid primary key default gen_random_uuid(),kind text not null,subject text not null,reference text not null unique,amount numeric(14,2) not null,payload jsonb not null,created_by uuid not null,token uuid not null,created_at timestamptz not null default now(),status text not null default 'pending',reviewed_by uuid,review_note text,unique(created_by,token));
${USAGE};create trigger clinic_finance_inventory_usage after insert on public.inventory_movements for each row execute function clinic_finance.post_inventory_usage();`;
(async()=>{
  const db=new PGlite();
  for(const s of [SCHEMA,DATA,FIN,COMMAND,...['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8')),EXTRA,fs.readFileSync('supabase/migrations/20261217010000_asset_or_expense.sql','utf8')]) await db.exec(s);
  const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>',{runScripts:'outside-only',url:'https://example.test/'});
  const w=dom.window,d=w.document;let me=U(1);const ACC=U(1),FM=U(2);
  w.SSMPDDb={client:{rpc:async(fn,args)=>{await db.exec(`set t.me='${me}'`);try{return {data:(await db.query(`select public.${fn}($1,$2::jsonb) r`,[args.p_action,JSON.stringify(args.p||{})])).rows[0].r,error:null};}catch(e){await db.exec('rollback').catch(()=>{});return {data:null,error:{message:e.message}};}}},financeSupplierCommand:()=>Promise.resolve()};
  const lazy=[];w.SSMPDLazy={script:list=>{lazy.push(...list);for(const u of list){const p=u.split('?')[0];if(!w.__loaded){w.__loaded={};}if(!w.__loaded[p]){w.eval(fs.readFileSync(p,'utf8'));w.__loaded[p]=1;}}return Promise.resolve();}};
  w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));w.eval(fs.readFileSync('assets/js/swnw-print.js','utf8'));
  w.SSMPDPrint.blank=()=>({document:{body:{}}});w.SSMPDPrint.open=()=>{};
  w.SSMPDFinanceControls={panel:t=>'<p data-prior="'+t+'"></p>',act:()=>false,due:()=>0};
  for(const f of ['finance-supplier-invoices','finance-supplier-pay','finance-supplier-return']) w.eval(fs.readFileSync('assets/js/finance/'+f+'.js','utf8'));
  assert.equal(w.SSMPDAssetChoice,undefined,'not loaded on the first open');
  const C=w.SSMPDFinanceControls,h={btn:(a,id,t)=>'<button data-fin-action="'+a+'">'+t+'</button>'};
  const html=C.panel('assets',{},h);
  assert.ok(['asset-choice','asset-types','asset-pending'].every(a=>html.includes('data-fin-action="'+a+'"'))&&html.includes('data-prior="assets"'));
  const D={active_shifts:[{id:U(600),register_name:'خزينة المحاسب'}]};
  const B=()=>d.querySelector('.asch-back .sinv'),$=s=>B().querySelector(s);
  const set=(s,v)=>{const e=$(s);e.value=v;e.dispatchEvent(new w.Event('input'));e.dispatchEvent(new w.Event('change'));};
  // the accountant registers the BP device on credit, with «تعديل المعدل»
  assert.equal(C.act('asset-choice','',D,h),true);await tick(150);
  assert.ok(lazy.some(u=>/finance-asset-choice\.js\?v=[A-Za-z0-9-]+$/.test(u)),'loaded with its screen');
  assert.ok($('[data-asch-close]'),'✕');assert.equal($('[data-fund]').value,'supplier');
  $('[data-send]').click();await tick();assert.match($('[data-err]').textContent,/اكتب التمن/);
  set('[data-cost]','2360');set('[data-name]','جهاز ضغط إلكتروني');$('[data-send]').click();await tick();assert.match($('[data-err]').textContent,/رقم فاتورة المورد/);
  set('[data-sref]','INV-7781');$('[data-send]').click();await tick();assert.match($('[data-err]').textContent,/نوع الأصل/);
  const bp=[...$('[data-type]').options].find(o=>o.textContent.startsWith('جهاز ضغط إلكتروني'));set('[data-type]',bp.value);
  assert.match($('[data-default]').textContent,/6 سنين \/ 16\.67%/);assert.match($('[data-monthly]').textContent,/32\.78/);
  const ed=$('[data-edit]');ed.checked=true;ed.dispatchEvent(new w.Event('change'));assert.equal($('[data-life]').value,'6');
  set('[data-life]','3');assert.match($('[data-default]').textContent,/6 سنين \/ 16\.67% \(معدل النوع\) → 3 سنين \/ 33\.33%/);assert.match($('[data-monthly]').textContent,/65\.56/);
  assert.match($('[data-post]').textContent,/Dr 1211.*2,360\.00.*Cr 2111/);
  $('[data-send]').click();await tick();assert.match($('[data-err]').textContent,/سبب تعديل المعدل/);
  set('[data-reason]','بيتغيّر كل 3 سنين');$('[data-send]').click();await tick(150);
  assert.match(B().textContent,/اتبعت للاعتماد — أصل ثابت 2,360\.00/);$('[data-done]').click();assert.equal(B(),null);
  // the maker sees «طلبك», no approve
  C.act('asset-pending','',D,h);await tick(150);assert.match(B().textContent,/طلبك/);assert.equal($('[data-yes]'),null);$('[data-asch-close]').click();
  // the financial manager sees default vs edited and approves
  me=FM;C.act('asset-pending','',D,h);await tick(150);
  assert.ok($('.asch-strike')&&/6 سنين \/ 16\.67%/.test($('.asch-strike').textContent));assert.match($('.asch-chg').textContent,/3 سنين \/ 33\.33% ⚠ معدّل/);
  assert.match(B().textContent,/بيتغيّر كل 3 سنين/);assert.match(B().textContent,/65\.56 × 36/);
  w.prompt=()=>'معتمد';$('[data-yes]').click();await tick(250);assert.match(B().textContent,/اتعتمد واتسجل في الأصول AST-/);
  assert.deepEqual((await db.query(`select l.account,l.debit::float d,l.credit::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='asset_classification' order by l.debit desc`)).rows,[{account:'1211',d:2360,c:0},{account:'2111',d:0,c:2360}]);
  d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(B(),null,'Esc closes');
  // inside a supplier invoice: a line → expense from the store
  me=ACC;w.SSMPDSupplierInvoices.open();await tick(150);
  [...d.querySelectorAll('.sinv tbody tr[data-open]')].find(r=>r.textContent.includes('INV-2')).click();await tick(250);
  const lb=d.querySelector('[data-asch-line]');assert.ok(lb,'«مصروف أو أصل ثابت؟» on the invoice line');lb.click();await tick(150);
  assert.equal($('[data-fund]').value,'store');assert.match(B().textContent,/المتاح 95/,'100 received − 5 pending return');
  B().querySelector('[data-ch="expense"]').click();assert.equal($('[data-part="expense"]').hidden,false);
  set('[data-qty]','2');set('[data-acct]','05040201');assert.match($('[data-post]').textContent,/Dr 05040201 12\.00/);
  $('[data-send]').click();await tick(150);assert.match(B().textContent,/اتبعت للاعتماد — مصروف 12\.00/);$('[data-done]').click();await tick(250);
  assert.match(d.querySelector('[data-asch-lines]').textContent,/مصروف/,'the line shows its classification');
  d.querySelector('.sinv [data-sinv-close]').click();
  // rates table: search, edit, add (accountant)
  C.act('asset-types','',D,h);await tick(150);
  assert.equal(B().querySelectorAll('tbody tr').length,31);
  set('[data-q]','ضغط');assert.equal([...B().querySelectorAll('tbody tr')].filter(r=>!r.hidden).length,1);
  w.prompt=()=>'5';[...B().querySelectorAll('[data-ed]')].find(b=>b.getAttribute('data-n')==='جهاز ضغط إلكتروني').click();await tick(250);
  assert.match([...B().querySelectorAll('tbody tr')].find(r=>r.textContent.includes('جهاز ضغط')).textContent,/20%/);
  let k=0;w.prompt=()=>(k++?'4':'ميزان طبي');$('[data-add]').click();await tick(250);assert.equal(B().querySelectorAll('tbody tr').length,32);
  $('[data-asch-close]').click();assert.equal(B(),null);
  console.log('asset-or-expense-dom: OK');
})().catch(e=>{console.error(e);process.exit(1);});
