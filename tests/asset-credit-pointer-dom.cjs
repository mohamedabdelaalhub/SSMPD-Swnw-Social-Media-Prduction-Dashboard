// ci:fast
// «اتشرى آجل من مورد؟» (owner 2026-12-19 «موافق», mockup docs/ui-references/mockups/20261219-asset-credit): the old form
// «تسجيل طلب» → «شراء جهاز أو أصل» gains a box + button «سجّله آجل على المورد». Pressed as the ACCOUNTANT in live mode, it closes the
// old form (✕ path) and opens the existing «مصروف أو أصل ثابت» screen (lazy-loaded) with «آجل على المورد» selected; the request goes
// through the REAL public.clinic_finance_asset_choice (20261217010000 on the shared PGlite fixture) and the FINANCIAL MANAGER approves
// (maker ≠ checker): Dr 1211 / Cr 2111. Not shown for «استيراد أصل قديم». The rows' hidden flags are checked here; their REAL
// display (the CSS bug fixed in the same PR) is checked in a browser by tests/asset-choice-hidden-ui.cjs.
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
  const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><head></head><body></body></html>',{runScripts:'outside-only',url:'https://example.test/',pretendToBeVisual:true});
  const w=dom.window,d=w.document;let me=U(1);const ACC=U(1),FM=U(2);
  w.SSMPDDb={client:{rpc:async(fn,args)=>{await db.exec(`set t.me='${me}'`);try{return {data:(await db.query(`select public.${fn}($1,$2::jsonb) r`,[args.p_action,JSON.stringify(args.p||{})])).rows[0].r,error:null};}catch(e){await db.exec('rollback').catch(()=>{});return {data:null,error:{message:e.message}};}}},financeSupplierCommand:()=>Promise.resolve()};
  const lazy=[];w.SSMPDLazy={script:list=>{lazy.push(...list);for(const u of list){const p=u.split('?')[0];w.__loaded=w.__loaded||{};if(!w.__loaded[p]){w.eval(fs.readFileSync(p,'utf8'));w.__loaded[p]=1;}}return Promise.resolve();}};
  w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));w.eval(fs.readFileSync('assets/js/swnw-print.js','utf8'));
  w.SSMPDPrint.blank=()=>({document:{body:{}}});w.SSMPDPrint.open=()=>{};
  w.SSMPDFinanceControls={panel:t=>'',act:()=>false,due:()=>0};
  for(const f of ['finance-business','finance-supplier-invoices','finance-supplier-pay','finance-supplier-return']) w.eval(fs.readFileSync('assets/js/finance/'+f+'.js','utf8'));
  // the finance-cash.js helpers (same markup)
  const esc=v=>String(v==null?'':v).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const h={esc,money:n=>(Number(n)||0).toFixed(2),table:()=>'',btn:(a,id,t)=>'<button data-fin-action="'+a+'">'+t+'</button>',
    field:(n,l,t,v,x)=>'<label class="fc-field">'+esc(l)+'<input name="'+n+'" type="'+(t||'text')+'" value="'+esc(v||'')+'" '+(x||'required')+'></label>',
    select:(n,l,o)=>'<label class="fc-field">'+esc(l)+'<select name="'+n+'" required><option value="">اختر</option>'+o.map(x=>'<option value="'+esc(x[0])+'">'+esc(x[1])+'</option>').join('')+'</select></label>',
    modal:(title,body)=>{if(d.querySelector('.fc-modal'))return;const r=d.createElement('div');r.className='modal-backdrop fc-modal';r.innerHTML='<section class="modal" role="dialog"><div class="modal-head"><h3 id="fc-modal-title">'+esc(title)+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></div><form class="fc-form">'+body+'<p data-fc-status></p><div class="fc-actions"><button class="btn btn-primary" type="submit">حفظ</button></div></form></section>';d.body.appendChild(r);r.querySelector('.modal-close').onclick=()=>r.remove();}};
  const C=w.SSMPDFinanceControls,D={me:ACC,can_create:true,active_shifts:[{id:U(600),register_name:'خزينة المحاسب',cashier_id:ACC}],employment_contracts:[],business_requests:[],fixed_assets:[]};
  const F=()=>d.querySelector('.fc-modal form'),kind=v=>{F().elements.kind.value=v;F().elements.kind.dispatchEvent(new w.Event('change'));};
  // the accountant opens «تسجيل طلب» on «الأصول»
  C.act('business-new','assets',D,h);assert.ok(F(),'the old form opens');
  kind('legacy_asset');assert.equal(F().querySelector('[data-asset-credit]'),null,'not for «استيراد أصل قديم»');
  kind('asset');const box=F().querySelector('[data-asset-credit-box]');assert.ok(box,'the box shows for «شراء جهاز أو أصل»');
  assert.match(box.textContent,/اتشرى آجل من مورد؟/);assert.ok(F().elements.method,'«هيتصرف إزاي؟» is still there (nothing removed)');
  assert.deepEqual([...F().elements.method.options].map(o=>o.value),['','cash','bank'],'cash + bank unchanged');
  assert.ok(d.querySelector('.fc-modal .modal-close'),'✕ on the old form');
  F().querySelector('[data-asset-credit]').click();await tick(150);
  assert.equal(d.querySelector('.fc-modal'),null,'the old form closed');
  assert.ok(lazy.some(u=>/finance-asset-choice\.js\?v=[A-Za-z0-9-]+$/.test(u)),'the screen loads with its screen (lazy)');
  const B=()=>d.querySelector('.asch-back .sinv'),$=s=>B().querySelector(s);
  const set=(s,v)=>{const e=$(s);e.value=v;e.dispatchEvent(new w.Event('input'));e.dispatchEvent(new w.Event('change'));};
  assert.ok(B()&&/مصروف أو أصل ثابت/.test(B().querySelector('h3').textContent),'«مصروف أو أصل ثابت» opened');
  assert.ok($('[data-asch-close]'),'✕');assert.equal($('[data-fund]').value,'supplier','«آجل على المورد» pre-selected');
  // display bug: hidden rows are really not displayed
  const shown=e=>w.getComputedStyle(e).display!=='none';
  const cashRow=$('[data-row="cash"]'),editRow=$('[data-editrow]');
  assert.equal(cashRow.hidden,true);assert.equal(shown(cashRow),false,'«الوردية النقدية» not displayed for «آجل على المورد»');
  assert.equal(editRow.hidden,true);assert.equal(shown(editRow),false,'«العمر بالسنين / سبب التعديل» not displayed before «تعديل المعدل»');
  assert.equal(shown($('[data-row="supplier"]')),true,'the supplier row is displayed');
  set('[data-fund]','cash');assert.equal(shown(cashRow),true,'cash → the shift row shows');assert.equal(shown($('[data-row="supplier"]')),false,'cash → no supplier row');
  set('[data-fund]','supplier');
  const ed=$('[data-edit]');ed.checked=true;ed.dispatchEvent(new w.Event('change'));assert.equal(shown(editRow),true,'ticked → the edit row shows');ed.checked=false;ed.dispatchEvent(new w.Event('change'));
  // the accountant sends it (real RPC)
  set('[data-cost]','4800');set('[data-name]','جهاز رسم قلب');set('[data-sref]','INV-9902');
  const t=[...$('[data-type]').options].find(o=>o.value);set('[data-type]',t.value);
  assert.match($('[data-post]').textContent,/Dr 1211.*4,800\.00.*Cr 2111/);
  $('[data-send]').click();await tick(200);assert.match(B().textContent,/اتبعت للاعتماد — أصل ثابت 4,800\.00/);$('[data-done]').click();assert.equal(B(),null);
  // the financial manager approves (maker ≠ checker)
  me=FM;C.act('asset-pending','',D,h);await tick(150);w.prompt=()=>'معتمد — فاتورة المورد';$('[data-yes]').click();await tick(250);
  assert.match(B().textContent,/اتعتمد واتسجل في الأصول AST-/);
  const rows=(await db.query(`select l.account,l.debit::float d,l.credit::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='asset_classification' order by l.debit desc`)).rows;
  assert.deepEqual(rows,[{account:'1211',d:4800,c:0},{account:'2111',d:0,c:4800}],'Dr 1211 / Cr 2111');
  const c=(await db.query(`select funding,supplier_ref,status from clinic_finance.asset_classifications`)).rows[0];assert.deepEqual(c,{funding:'supplier',supplier_ref:'INV-9902',status:'approved'});
  $('[data-asch-close]').click();assert.equal(B(),null);
  console.log('asset-credit-pointer-dom: OK');
})().catch(e=>{console.error(e);process.exit(1);});
