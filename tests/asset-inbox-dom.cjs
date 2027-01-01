// ci:fast
// «تنبيه الأصول» (20261219350000, owner 2026-12-19 «ابني تنبيه الأصول»): every new button pressed as its real role (rule 9), live mode,
// with the REAL RPCs (the shared PGlite fixture + 20261217010000 + 20261219330000 + 20261219350000, a minimal inbox base) behind
// SSMPDDb.client.rpc:
//   * the FINANCIAL MANAGER sees the accountant's pending «أصل ثابت» in «للمراجعة النهاردة» (title, supplier invoice, amount, «تفاصيل» with
//     the posting), the decision window has ✕ (rule 10), «اعتماد» + note → the request is approved in the DB and leaves the list;
//   * his own request shows «طلبك — لازم حد تاني يعتمده» with no buttons;
//   * the ACCOUNTANT presses «إلغاء طلبي» in «تصنيفات مستنية الاعتماد» → status «أُلغي بطلب صاحبه» in the DB and on screen; the window has ✕;
//   * a duplicate supplier invoice is refused with the server's message. English digits only.
const {JSDOM}=require('jsdom'),fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const tick=(ms=80)=>new Promise(r=>setTimeout(r,ms));
const src=fs.readFileSync('tests/asset-or-expense-sql.cjs','utf8');
const USAGE=fs.readFileSync('tests/fixtures/post-inventory-usage-live.sql','utf8');
const EXTRA=src.slice(src.indexOf('const EXTRA=`')+13,src.indexOf('`;',src.indexOf('const EXTRA=`'))).replace('${U(600)}',U(600)).replace('${USAGE}',USAGE);
const INBOX=`create function public.clinic_review_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('visible', true, 'can_review', true, 'treasury', jsonb_build_object('configured', false), 'shifts', '[]'::jsonb, 'open_shifts', '[]'::jsonb,
    'handovers', '[]'::jsonb, 'requests', '[]'::jsonb, 'counts', jsonb_build_object('requests', 0, 'total', 0)) $$;`;
const MIGS=['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8'));
(async()=>{
  const db=new PGlite();
  for(const s of [SCHEMA,DATA,FIN,COMMAND,...MIGS,EXTRA,...['20261217010000_asset_or_expense','20261219330000_asset_gift'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8')),INBOX,
    fs.readFileSync('supabase/migrations/20261219350000_asset_inbox.sql','utf8')]) await db.exec(s);
  const ACC=U(1),FM=U(2);
  const q=async(me,sql,params)=>{await db.exec(`set t.me='${me}'`);try{return (await db.query(sql,params)).rows[0].r;}catch(e){await db.exec('rollback').catch(()=>{});throw e;}};
  const ty=(await q(ACC,`select public.clinic_finance_asset_choice('context','{}'::jsonb) r`)).types[0].id;
  const sup=(await db.query(`select id from public.inventory_suppliers where active order by name limit 1`)).rows[0].id;
  const today=new Date(Date.now()+2*3600e3).toISOString().slice(0,10);
  const file=(me,ref,tok,name)=>q(me,`select public.clinic_finance_asset_choice('request',$1::jsonb) r`,[JSON.stringify({choice:'asset',funding:'supplier',supplier_id:sup,supplier_ref:ref,cost:1500,name,asset_type_id:ty,start_date:today,token:tok})]);
  const A=await file(ACC,'INV-1163',U(901),'جهاز ضغط');
  const F=await file(FM,'INV-77',U(902),'طابعة');
  const page=(role,me)=>{
    const dom=new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body><div id="tabs-bar"></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
    const w=dom.window;
    w.SSMPDAuth={currentAdmin:{id:me,role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
    w.SSMPDDb={client:{rpc:async(fn,args)=>{try{
      if(fn==='clinic_review_inbox') return {data:await q(me,`select public.clinic_review_inbox() r`),error:null};
      if(fn==='clinic_finance_asset_choice') return {data:await q(me,`select public.clinic_finance_asset_choice($1,$2::jsonb) r`,[args.p_action,JSON.stringify(args.p||{})]),error:null};
      return {data:null,error:{message:'unexpected rpc '+fn}};
    }catch(e){return {data:null,error:{message:e.message}};}}}};
    w.eval(fs.readFileSync('assets/js/money-format.js','utf8'));
    return w;
  };
  const status=async id=>(await db.query(`select status from clinic_finance.asset_classifications where id=$1`,[id])).rows[0].status;

  // ---- the financial manager: «للمراجعة النهاردة»
  let w=page('financial_manager',FM),d=w.document;
  w.eval(fs.readFileSync('assets/js/today/today-review-inbox.js','utf8'));await tick(300);
  const fold=d.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false'){fold.click();await tick();}
  const g=d.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false'){g.click();await tick();}
  const it=()=>d.querySelector('[data-tri-item="asset_classification:'+A.id+'"]');
  assert.ok(it(),'the pending asset request is listed');
  assert.match(it().textContent,/أصل ثابت — جهاز ضغط \(على حساب المورد\)/);assert.match(it().textContent,/فاتورة INV-1163/);assert.match(it().textContent,/1,500/);
  assert.equal(d.querySelector('[data-tri-grp-sec="requests"] .tri-cnt').textContent,'1','own request not counted');
  const mine=d.querySelector('[data-tri-item="asset_classification:'+F.id+'"]');
  assert.ok(mine&&!mine.querySelector('[data-tri-do]')&&/طلبك — لازم حد تاني يعتمده/.test(mine.textContent),'own request: no buttons');
  it().querySelector('[data-tri-details]').click();await tick();
  assert.match(it().querySelector('[data-tri-asset-details]').textContent,/القيد: مدين 1211 \/ دائن 2111/);
  assert.match(it().textContent,/يُضاف إلى سجل الأصول/);
  it().querySelector('[data-tri-do="approve"]').click();await tick();
  assert.ok(d.querySelector('.tri-modal'),'decision window');d.querySelector('.tri-modal [data-tri-x]').click();assert.ok(!d.querySelector('.tri-modal'),'✕ closes');
  it().querySelector('[data-tri-do="approve"]').click();await tick();
  const f=d.querySelector('.tri-modal form');f.elements.note.value='راجعت الفاتورة';f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick(400);
  assert.equal(await status(A.id),'approved','approved through the existing review');
  assert.ok(!it(),'decided request leaves the list');
  assert.ok(!/[٠-٩]/.test(d.body.textContent),'English digits');

  // ---- the accountant: «إلغاء طلبي» + duplicate refusal
  const B=await file(ACC,'INV-200',U(903),'مكتب');
  await assert.rejects(file(ACC,' inv 200 ',U(904),'مكتب'),/مسجّلة من قبل/);
  w=page('accountant',ACC);d=w.document;w.prompt=()=>'اتسجل بالغلط';
  w.eval(fs.readFileSync('assets/js/finance/finance-asset-choice.js','utf8'));
  w.SSMPDAssetChoice.pending();await tick(300);
  assert.ok(d.querySelector('[data-asch-close]'),'✕ on the window');
  const cb=d.querySelector('[data-cancel="'+B.id+'"]');assert.ok(cb&&cb.textContent==='إلغاء طلبي','«إلغاء طلبي» on own pending');
  assert.ok(!d.querySelector('[data-cancel="'+F.id+'"]'),'not on someone else\'s request');
  cb.click();await tick(400);
  assert.equal(await status(B.id),'cancelled');
  assert.match(d.body.textContent,/تم إلغاء الطلب/);assert.match(d.body.textContent,/أُلغي بطلب صاحبه/);
  assert.ok(!d.querySelector('[data-cancel="'+B.id+'"]'),'no cancel after cancelling');
  assert.equal((await file(ACC,'INV 200',U(905),'مكتب')).status,'pending','a cancelled invoice can be filed again');
  d.querySelector('[data-asch-close]').click();assert.ok(!d.querySelector('[data-asch-close]'),'✕ closes');
  console.log('PASS asset inbox DOM: FM sees the pending asset (title, invoice, amount, details with the posting), ✕ closes the decision window, «اعتماد» approves in the DB; own request no buttons; accountant «إلغاء طلبي» cancels in the DB; duplicate invoice refused; English digits');
  process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
