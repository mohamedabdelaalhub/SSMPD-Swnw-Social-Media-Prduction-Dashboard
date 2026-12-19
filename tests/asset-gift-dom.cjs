// ci:fast
// «هدية من شركة (بدون مقابل)» (20261219330000, owner 2026-12-19) in «مصروف أو أصل ثابت» — every button pressed as its real role
// (rule 9), live mode, the REAL RPC (the shared PGlite fixture + 20261217010000 + 20261219330000) behind SSMPDDb.client.rpc: the
// ACCOUNTANT files a gift from a listed supplier and one from a company typed by hand, the FINANCIAL MANAGER (a different person)
// approves → Dr 1211 / Cr «أصول مهداة». Gift fields only show for a gift; «مصروف» is locked; the store line has no gift; ✕ / Esc close.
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
  for(const s of [SCHEMA,DATA,FIN,COMMAND,...['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8')),EXTRA,fs.readFileSync('supabase/migrations/20261217010000_asset_or_expense.sql','utf8'),fs.readFileSync('supabase/migrations/20261219330000_asset_gift.sql','utf8')]) await db.exec(s);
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
  const vis=s=>{const e=$(s);return !!e&&!e.closest('[hidden]');};
  // the accountant: a gift from a listed supplier
  assert.equal(C.act('asset-choice','',D,h),true);await tick(150);
  assert.ok($('[data-asch-close]'),'✕');
  assert.ok([...$('[data-fund]').options].some(o=>o.value==='gift'&&o.textContent==='هدية من شركة (بدون مقابل)'));
  assert.equal(vis('[data-donor]'),false,'gift fields hidden for other fundings');assert.equal(vis('[data-gref]'),false);
  set('[data-fund]','gift');
  assert.equal(vis('[data-donor]'),true);assert.equal(vis('[data-gref]'),true);assert.equal(vis('[data-sref]'),false);assert.equal(vis('[data-shift]'),false);
  assert.equal(vis('[data-donor-name]'),false,'typed name only for a company not in the list');
  assert.equal($('[data-cost-lbl]').textContent,'القيمة التقديرية (سعر السوق)');assert.ok(vis('small[data-row="gift"]'),'the value hint');
  assert.equal($('[data-ch="expense"]').disabled,true,'a gift is a fixed asset only');assert.equal(vis('[data-acct]'),false);
  assert.ok([...$('[data-donor]').options].some(o=>o.value===''&&/غير موجودة في القائمة/.test(o.textContent)));
  set('[data-donor]',U(10));set('[data-name]','جهاز رسم قلب');set('[data-cost]','45000');set('[data-gref]','خطاب 2026/118');
  const bp=[...$('[data-type]').options].find(o=>o.textContent.startsWith('جهاز ضغط إلكتروني'));set('[data-type]',bp.value);
  assert.match($('[data-monthly]').textContent,/625\.00/);
  assert.match($('[data-post]').textContent,/Dr 1211.*45,000\.00.*Cr أصول مهداة \(حقوق ملكية\) 45,000\.00/);
  $('[data-send]').click();await tick(150);assert.match(B().textContent,/اتبعت للاعتماد — أصل ثابت 45,000\.00/);$('[data-done]').click();assert.equal(B(),null);
  // a company typed by hand
  C.act('asset-choice','',D,h);await tick(150);set('[data-fund]','gift');set('[data-donor]','');
  assert.equal(vis('[data-donor-name]'),true);
  set('[data-name]','كرسي أسنان');set('[data-cost]','1000');set('[data-type]',bp.value);
  $('[data-send]').click();await tick();assert.match($('[data-err]').textContent,/اختار الشركة المُهدية أو اكتب اسمها/);
  set('[data-donor-name]','شركة المستقبل');$('[data-send]').click();await tick(150);assert.match(B().textContent,/اتبعت للاعتماد/);$('[data-done]').click();
  // switching back to another funding restores the normal form
  C.act('asset-choice','',D,h);await tick(150);set('[data-fund]','gift');set('[data-fund]','bank');
  assert.equal($('[data-ch="expense"]').disabled,false);assert.equal($('[data-cost-lbl]').textContent,'تمن الشراء');assert.equal(vis('[data-donor]'),false);
  $('[data-asch-close]').click();assert.equal(B(),null,'✕ closes');
  // the financial manager sees the donor and approves both
  me=FM;C.act('asset-pending','',D,h);await tick(150);
  assert.match(B().textContent,/هدية من شركة — شركة النور \(خطاب 2026\/118\)/);assert.match(B().textContent,/هدية من شركة — شركة المستقبل/);
  assert.match(B().textContent,/Cr 3120/);
  w.prompt=()=>'معتمد';$('[data-yes]').click();await tick(250);assert.match(B().textContent,/اتعتمد واتسجل في الأصول AST-/);
  d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(B(),null,'Esc closes');
  me=FM;C.act('asset-pending','',D,h);await tick(150);$('[data-yes]').click();await tick(250);d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));
  assert.deepEqual((await db.query(`select l.account,sum(l.debit)::float d,sum(l.credit)::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='asset_classification' group by 1 order by 1`)).rows,[{account:'1211',d:46000,c:0},{account:'3120',d:0,c:46000}]);
  // a store line (inside a supplier invoice) never offers a gift
  me=ACC;w.SSMPDSupplierInvoices.open();await tick(150);
  [...d.querySelectorAll('.sinv tbody tr[data-open]')].find(r=>r.textContent.includes('INV-2')).click();await tick(250);
  d.querySelector('[data-asch-line]').click();await tick(150);
  assert.deepEqual([...$('[data-fund]').options].map(o=>o.value),['store']);assert.equal($('[data-gref]'),null);
  console.log('asset-gift-dom: OK');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
