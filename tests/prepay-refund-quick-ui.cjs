// ci:fast
// 20261214160000 «رجّع المقدّم» + «تنفيذ من غير تحصيل» + «أعمار رصيد المرضى» on the REAL reception screen (helpers/booking-wizard-harness.cjs:
// every reception script of index.html, real reception server functions on PGlite, LIVE workspace). The new RPC public.clinic_reception_prepay
// needs the finance bridge (proven as the real roles in tests/prepay-refund-quick-sql.cjs); here its answers are the shapes that test returns,
// served in the page, and every call is recorded. Rules 9 / 10 / 12:
//   RECEPTION: visit card «↩ رجّع المقدّم» → the window (money table of advance receipts, before / after service) → «رجّع … من درجي» →
//     refund_quick {payment_id, amount, note} with a token → «تمام»; the after-service explanation opens the ordinary «طلب مالي» → «استرداد»;
//     ✕ closes; «تنفيذ» of a self-pay service not covered → «تنفيذ من غير تحصيل» window: ✕ = nothing executed, a short reason refused,
//     «كمّل التنفيذ» sends the real «تنفيذ» once (no reason stored when the server refuses it); no «أعمار رصيد المرضى» card (the server says no).
//   SUPER ADMIN: the «رصيد المرضى المقدّم» mini card → «أعمار رصيد المرضى» (buckets, search by typing, money table with total) → ✕.
// SHOTS=dir writes the screenshots at 1440 / 1024 / 390.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.SHOTS||'',HTML=process.env.SHOTS_HTML||'';
// SHOTS_HTML=dir also saves each shot's page as a static HTML (stylesheets from the checkout) for docs/ui-references/tools/layout-check.cjs
const snap=async(page,name)=>{await page.screenshot({path:SHOTS+'/'+name+'.png'});if(HTML){const root=require('path').resolve(__dirname,'..');let h=await page.content();h=h.replace(/<script[\s\S]*?<\/script>/g,'').replace(/(href|src)="\/assets\//g,'$1="assets/').replace('<head>','<head><base href="file://'+root+'/">');fs.writeFileSync(HTML+'/'+name+'.html',h);}};
const STUB=`(function(){var C=window.SSMPDDb.client,orig=C.rpc.bind(C);window.__prq=[];
 C.rpc=function(n,a){if(n!=='clinic_reception_prepay')return orig(n,a);var x=a.p_action,p=a.p_payload||{};window.__prq.push({action:x,payload:JSON.parse(JSON.stringify(p)),token:a.p_token});var me=window.SSMPDAuth.currentAdmin.role,data;
  if(x==='access')data={live:true,aging:me!=='reception',refund:true};
  else if(x==='list')data={patient_id:p.patient_id,patient_name:'مريض اختبار',file_no:'F-1001',credit:600,credit_free:600,can_refund:true,
    my_shift:{id:'s4',register:'درج نهى',direction:'receive',cash:470},
    receipts:[{payment_id:'pay-1',receipt_no:'RC-2001',created_at:'2026-12-14T08:10:00Z',method:'cash',amount:500,credit_amount:500,left:500,before_service:true,quick:true,pending_refund:0},
              {payment_id:'pay-2',receipt_no:'RC-1990',created_at:'2026-12-10T09:00:00Z',method:'instapay',amount:100,credit_amount:100,left:100,before_service:false,quick:false,pending_refund:0}]};
  else if(x==='refund_quick')data={id:'q1',request_id:'r1',amount:p.amount,reference:'PRQ-1A2B3C4D5E6F',cash_left:470-p.amount,credit_free:600-p.amount};
  else if(x==='execute_check')data={live:true,needs_reason:true,due:250,credit_free:0,uncovered:250,orders:(p.order_ids||[]).map(function(i){return {id:i,name:'كشف',share:250,exempt:null};})};
  else if(x==='unpaid_reason')data={ok:true,rows:(p.order_ids||[]).length};
  else if(x==='aging')data={today:'2026-12-14',total:2900,buckets:{'0':{count:1,amount:500},'30':{count:1,amount:900},'60':{count:1,amount:600},'90':{count:1,amount:900}},
    rows:[{patient_id:'a',patient_name:'سارة محمود',file_no:'F-1203',phone:'01000000001',amount:900,age_days:104,bucket:'90',oldest_at:'2026-09-01T10:00:00Z',last_visit_at:'2026-09-01T10:00:00Z'},
          {patient_id:'b',patient_name:'أحمد علي',file_no:'F-1188',phone:'01000000002',amount:600,age_days:71,bucket:'60',oldest_at:'2026-10-04T10:00:00Z',last_visit_at:'2026-11-20T10:00:00Z'},
          {patient_id:'c',patient_name:'منى سمير',file_no:'F-1150',phone:'01000000003',amount:900,age_days:41,bucket:'30',oldest_at:'2026-11-03T10:00:00Z',last_visit_at:'2026-12-01T10:00:00Z'},
          {patient_id:'d',patient_name:'يوسف حسن',file_no:'F-1301',phone:'01000000004',amount:500,age_days:3,bucket:'0',oldest_at:'2026-12-11T10:00:00Z',last_visit_at:null}]};
  else return Promise.resolve({data:null,error:{message:'إجراء غير معروف'}});
  return Promise.resolve({data:data,error:null});};})();`;
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const runs=SHOTS?[['reception',1440,900],['reception',1024,800],['reception',390,844],['super_admin',1440,900],['super_admin',1024,800],['super_admin',390,844]]:[['reception',1280,900],['reception',390,844],['super_admin',1280,900]];
 for(const [role,width,height] of runs){
  let V=null,P=null;
  const seed=async({db,as,cmd,snap,at,w,id})=>{P=snap.patients[0].id;const svc=snap.services.find(x=>x.code==='CONSULT').id;
   const ap=(await cmd('book',{patient_id:P,provider_id:snap.providers[0].id,service_id:svc,starts_at:at('01:00'),payer_kind:'cash',source:'phone'})).id;
   V=(await cmd('arrive',{id:ap})).id;
   await cmd('member',{admin_id:id(2),capabilities:['view','review','manage']});const yday=new Date(Date.now()-86400000).toISOString().slice(0,10),ag=(await cmd('agreement',{provider_id:snap.providers[0].id,service_code:'CONSULT',rate:20,from:yday,to:'2030-01-01',reference:'AG-PRQ'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
   // the patient has 600 of credit (an advance), as the journal would hold it
   await db.exec('reset role');const j=(await db.query("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id) values($1,'patient_credit',gen_random_uuid(),'رصيد لصالح المريض',$2,(select id from admins limit 1)) returning id",[w,{patient_id:P}])).rows[0].id;
   await db.query("insert into clinic_reception.journal_lines values($1,'1111',600,0),($1,'2150',0,600)",[j]);await as(1);};
  const {page,errors,calls}=await openBooking(browser,{role,width,height,seed});
  await page.evaluate(STUB);
  const ctx=()=>page.evaluate(()=>!!window.SSMPDReception.ctx());assert.ok(await ctx(),'reception context');
  const noOverflow=async m=>assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow '+m);
  if(role==='reception'){
   // the patient credit card is not offered to reception (the server says aging:false)
   await page.locator('[data-rx-section="operations"]').click().catch(()=>{});await page.waitForTimeout(300);
   assert.equal(await page.locator('[data-mini="credit-aging"]').count(),0,'no aging card for plain reception');
   // ── «↩ رجّع المقدّم» on the open visit card ──
   await page.evaluate(v=>window.SSMPDReception.ctx().act('visit-detail',v),V);
   const btn=page.locator('[data-rx-action="prepay_refund"]');await btn.first().waitFor();await btn.first().click();
   await page.waitForSelector('[data-pr="refund"] [data-pr-receipts]');
   const tbl=await page.locator('[data-pr="refund"] [data-pr-receipts]').textContent();
   assert.match(tbl,/RC-2001/);assert.match(tbl,/قبل الخدمة/);assert.match(tbl,/مش كاش — بطلب/);assert.doesNotMatch(tbl,/[٠-٩]/,'digits 0-9');
   const amt=page.locator('[data-pr-form] [name="amount"]');assert.equal(await amt.inputValue(),'470','max = least(left 500, free 600, drawer 470)');
   await noOverflow('refund window');
   if(SHOTS)await snap(page,'refund-'+width);
   await amt.fill('600');await page.locator('[data-pr-go]').click();assert.match(await page.locator('[data-pr-err]').textContent(),/أقصى مبلغ/);
   await amt.fill('200');await page.locator('[data-pr-form] [name="note"]').fill('المريض مش هيكمل النهارده');
   await page.locator('[data-pr-go]').click();await page.waitForSelector('[data-pr-done]');
   const rq=await page.evaluate(()=>window.__prq.filter(c=>c.action==='refund_quick'));assert.equal(rq.length,1);
   assert.deepEqual(rq[0].payload,{payment_id:'pay-1',amount:200,note:'المريض مش هيكمل النهارده'});assert.match(rq[0].token,/^[0-9a-f-]{36}$/);
   assert.match(await page.locator('[data-pr-done]').textContent(),/PRQ-1A2B3C4D5E6F/);
   if(SHOTS)await snap(page,'refund-done-'+width);
   await page.locator('[data-pr-ok]').click();await page.waitForSelector('[data-pr="refund"]',{state:'detached'});
   // ✕ closes; the after-service path opens the ordinary request form
   await page.evaluate(v=>window.SSMPDPrepayRefund.open(v,window.SSMPDReception.ctx()),P);await page.waitForSelector('[data-pr="refund"] [data-pr-receipts]');
   await page.locator('[data-pr="refund"] [data-pr-close]').click();await page.waitForSelector('[data-pr="refund"]',{state:'detached'});
   await page.evaluate(()=>{const C=window.SSMPDDb.client,o=C.rpc;C.rpc=function(n,a){if(n==='clinic_reception_prepay'&&a.p_action==='list')return o(n,a).then(r=>{r.data.receipts=r.data.receipts.map(x=>Object.assign({},x,{quick:false,before_service:false}));return r;});return o(n,a);};});
   await page.evaluate(v=>window.SSMPDPrepayRefund.open(v,window.SSMPDReception.ctx()),P);await page.waitForSelector('[data-pr-explain]');
   assert.match(await page.locator('[data-pr-explain]').textContent(),/المدير المالي/);assert.equal(await page.locator('[data-pr-form]').count(),0,'no quick refund after the service');
   if(SHOTS)await snap(page,'refund-after-'+width);
   await page.locator('[data-pr-request]').click();await page.waitForSelector('.rx-modal form [name="kind"]');
   assert.equal(await page.locator('.rx-modal form [name="kind"]').inputValue(),'refund','the ordinary «استرداد» request');
   await page.locator('.rx-modal .modal-close').click();await page.waitForSelector('.rx-modal',{state:'detached'});
   // ── «تنفيذ» of a self-pay service with nothing collected → the reason window ──
   const order=await page.evaluate(v=>window.SSMPDReception.ctx().data.orders.find(o=>o.visit_id===v&&o.status==='ordered').id,V);
   const exec=()=>page.evaluate(o=>window.SSMPDDb.receptionCommand(window.SSMPDReception.ctx().workspace,'execute',{id:o,additional_confirmed:true},crypto.randomUUID()).then(()=>'ok',e=>'ERR '+e.message),order);
   let run=exec();await page.waitForSelector('[data-ue] [data-ue-form]');
   assert.match(await page.locator('[data-ue]').textContent(),/مفيش أي فلوس متحصّلة/);await noOverflow('reason window');
   if(SHOTS)await snap(page,'unpaid-reason-'+width);
   await page.locator('[data-ue-x]').click();assert.match(await run,/^ERR ما اتنفذتش/);
   assert.equal(calls.filter(c=>c.n==='clinic_reception_command'&&c.a.p_action==='execute').length,0,'✕ = nothing executed');
   run=exec();await page.waitForSelector('[data-ue] [data-ue-form]');await page.locator('[data-ue-reason]').fill('لسه');await page.locator('[data-ue-go]').click();
   assert.match(await page.locator('[data-ue-err]').textContent(),/5 حروف/);
   await page.locator('[data-ue-reason]').fill('هيدفع بعد الكشف مع والده');await page.locator('[data-ue-go]').click();const res=await run;
   assert.equal(calls.filter(c=>c.n==='clinic_reception_command'&&c.a.p_action==='execute').length,1,'executed once (server answer: '+res+')');
   const ur=await page.evaluate(()=>window.__prq.filter(c=>c.action==='unpaid_reason'));
   // this harness has no finance bridge, so the real «تنفيذ» is refused by the server here: the reason is stored only AFTER a successful
   // execution (the success path is in tests/prepay-refund-quick-dom.cjs)
   assert.match(res,/^ERR /,'the real «تنفيذ» was sent and answered by the server');assert.equal(ur.length,0,'no reason stored for an execution that did not happen');
  }else{
   // ── «أعمار رصيد المرضى» (super admin) ──
   await page.locator('[data-rx-section="operations"]').click().catch(()=>{});
   const card=page.locator('[data-mini="credit-aging"]');await card.waitFor({timeout:8000});await card.click();
   await page.waitForSelector('[data-pr="aging"] [data-pr-aging-table]');
   const t=await page.locator('[data-pr="aging"]').textContent();for(const k of ['0–29 يوم','30–59 يوم','60–89 يوم','90+ يوم','سارة محمود','أقدم دفعة','آخر زيارة'])assert(t.includes(k),k);
   assert.doesNotMatch(t,/[٠-٩]/,'digits 0-9');await noOverflow('aging');
   if(SHOTS)await snap(page,'aging-'+width);
   await page.locator('[data-pr-bucket="90"]').click();assert.equal(await page.locator('[data-pr-aging-table] tbody tr').count(),1);
   await page.locator('[data-pr-bucket="all"]').click();await page.locator('[data-pr-q]').fill('منى');
   assert.equal(await page.locator('[data-pr-aging-table] tbody tr').count(),1,'search by typing');assert.match(await page.locator('[data-pr-aging-total]').textContent(),/900/);
   await page.locator('[data-pr="aging"] [data-pr-close]').click();await page.waitForSelector('[data-pr="aging"]',{state:'detached'});
  }
  assert.deepEqual(errors,[],'no page errors');await page.close();}
 console.log('PASS «رجّع المقدّم» / «تنفيذ من غير تحصيل» / «أعمار رصيد المرضى» (live, in-shell): reception refunds from her drawer (max = drawer cash, token, done), after-service → ordinary request form, ✕ everywhere, reason window (✕ = nothing executed, short reason refused, the real «تنفيذ» sent once, no reason stored when refused), no aging card for reception; super admin aging (buckets, search, total)');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
