// ci:fast
// 20261214180000 «كاش قبل الخدمة» on the REAL reception screen (helpers/booking-wizard-harness.cjs: every reception script of index.html, real
// reception server functions on PGlite, LIVE workspace). public.clinic_reception_holds needs the finance bridge and is proven as the real
// roles in tests/pre-service-holds-sql.cjs; here a page-side server with the same answers keeps the holds, and every call is recorded.
// Rules 9 / 10 / 12:
//   RECEPTION: open visit → «💵 كاش قبل الخدمة» → «استلمت الكاش» 150 (take {patient_id, visit_id, amount, note} + token) → the row →
//     «رجّع الفلوس» (reason) → returned; ✕ closes. The «كاش قبل الخدمة معايا» card → my holds → «سلّم لزميل» (searchable colleague list +
//     note) → handover; an incoming handover → «استلمت». The shift close window shows «فلوس قبل الخدمة في إيدك». «تنفيذ» of a self-pay
//     service with nothing collected → the reason window (✕ = nothing executed). No aging card (the server says no).
//   SUPER ADMIN: «أعمار كاش قبل الخدمة» (buckets, per holder, search, total) → ✕.
// SHOTS=dir writes 1440 / 1024 / 390; SHOTS_HTML=dir also saves each shot as static HTML for docs/ui-references/tools/layout-check.cjs.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.SHOTS||'',HTML=process.env.SHOTS_HTML||'';
const snap=async(page,name)=>{await page.screenshot({path:SHOTS+'/'+name+'.png'});if(HTML){const root=require('path').resolve(__dirname,'..');let h=await page.content();h=h.replace(/<script[\s\S]*?<\/script>/g,'').replace(/(href|src)="\/assets\//g,'$1="assets/').replace('<head>','<head><base href="file://'+root+'/">');fs.writeFileSync(HTML+'/'+name+'.html',h);}};
const STUB=`(function(){var C=window.SSMPDDb.client,orig=C.rpc.bind(C);window.__ph=[];var me=window.SSMPDAuth.currentAdmin.id,role=window.SSMPDAuth.currentAdmin.role,
 holds=[{id:'h-in',patient_id:'px',patient_name:'سارة محمود',file_no:'F-1203',amount:80,status:'pending',created_at:'2026-12-14T07:30:00Z',taken_by:'u9',taken_by_name:'منى',holder_id:'u9',holder_name:'منى',handover_to:me,handover_to_name:'أنا',visit_status:'open',age_days:0}];
 function mine(){return holds.filter(function(h){return h.status==='pending'&&h.holder_id===me;}).reduce(function(a,h){return a+h.amount;},0);}
 C.rpc=function(n,a){if(n!=='clinic_reception_holds')return orig(n,a);var x=a.p_action,p=a.p_payload||{},data;window.__ph.push({action:x,payload:JSON.parse(JSON.stringify(p)),token:a.p_token});
  if(x==='access')data={live:true,take:true,aging:role!=='reception',mine:mine(),mine_count:holds.filter(function(h){return h.status==='pending'&&h.holder_id===me;}).length,incoming:holds.filter(function(h){return h.status==='pending'&&h.handover_to===me;}).length,shift_id:'s4'};
  else if(x==='list')data={me:me,can_take:true,shift_id:'s4',mine:mine(),rows:holds.filter(function(h){return p.mine?h.status==='pending'&&(h.holder_id===me||h.handover_to===me):h.visit_id===p.visit_id;})};
  else if(x==='take'){var h={id:'h'+(holds.length+1),patient_id:p.patient_id,patient_name:'مريض اختبار',visit_id:p.visit_id,amount:p.amount,note:p.note,status:'pending',created_at:new Date().toISOString(),taken_by:me,taken_by_name:'نهى',holder_id:me,holder_name:'نهى',visit_status:'open',age_days:0};holds.unshift(h);data=h;}
  else if(x==='return'){holds.forEach(function(h){if(h.id===p.id){h.status='returned';h.reason=p.reason;}});data={status:'returned'};}
  else if(x==='handover'){holds.forEach(function(h){if(p.ids.indexOf(h.id)>=0){h.handover_to=p.to_admin_id;h.handover_to_name='زميل';}});data={ids:p.ids};}
  else if(x==='handover_accept'){holds.forEach(function(h){if(p.ids.indexOf(h.id)>=0){h.holder_id=me;h.holder_name='نهى';h.handover_to=null;}});data={ids:p.ids};}
  else if(x==='execute_check')data={live:true,needs_reason:true,due:250,credit_free:0,uncovered:250,orders:(p.order_ids||[]).map(function(i){return {id:i,name:'كشف',share:250,exempt:null};})};
  else if(x==='convert')data={converted:0,reason:'visit_open',waiting:[]};
  else if(x==='aging')data={total:2300,buckets:{'0':{count:1,amount:500},'30':{count:1,amount:900},'60':{count:1,amount:0},'90':{count:1,amount:900}},
    holders:[{holder_id:'u9',holder_name:'منى',count:2,amount:1400,oldest_days:104},{holder_id:'u8',holder_name:'نهى',count:2,amount:900,oldest_days:41}],
    rows:[{id:'a',patient_name:'سارة محمود',file_no:'F-1203',holder_name:'منى',amount:900,age_days:104,bucket:'90',created_at:'2026-09-01T10:00:00Z'},
          {id:'b',patient_name:'منى سمير',file_no:'F-1150',holder_name:'نهى',amount:900,age_days:41,bucket:'30',created_at:'2026-11-03T10:00:00Z'},
          {id:'c',patient_name:'يوسف حسن',file_no:'F-1301',holder_name:'منى',amount:500,age_days:3,bucket:'0',created_at:'2026-12-11T10:00:00Z'}]};
  else return Promise.resolve({data:null,error:{message:'إجراء غير معروف'}});
  return Promise.resolve({data:data,error:null});};})();`;
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const runs=SHOTS?[['reception',1440,900],['reception',1024,800],['reception',390,844],['super_admin',1440,900],['super_admin',1024,800],['super_admin',390,844]]:[['reception',1280,900],['reception',390,844],['super_admin',1280,900]];
 for(const [role,width,height] of runs){
  let V=null;
  const seed=async({as,cmd,snap,at})=>{const P=snap.patients[0].id,svc=snap.services.find(x=>x.code==='CONSULT').id;
   const ap=(await cmd('book',{patient_id:P,provider_id:snap.providers[0].id,service_id:svc,starts_at:at('01:00'),payer_kind:'cash',source:'phone'})).id;V=(await cmd('arrive',{id:ap})).id;await as(1);};
  const {page,errors,calls}=await openBooking(browser,{role,width,height,seed});
  await page.evaluate(STUB);
  const noOverflow=async m=>assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow '+m);
  const PH=()=>page.evaluate(()=>window.__ph);
  await page.evaluate(()=>{const c=window.SSMPDReception.ctx();window.SSMPDPreServiceHolds.decorate(c,'operations');});
  if(role==='reception'){
   await page.waitForTimeout(300);assert.equal(await page.locator('[data-mini="pre-holds-aging"]').count(),0,'no aging card for plain reception');
   // ── «💵 كاش قبل الخدمة» on the open visit ──
   await page.evaluate(v=>window.SSMPDReception.ctx().act('visit-detail',v),V);
   await page.locator('[data-rx-action="pre_hold"]').first().click();await page.waitForSelector('[data-ph="visit"] [data-ph-take]');
   await page.locator('[data-ph-take] [name="amount"]').fill('150');await page.locator('[data-ph-take] [name="note"]').fill('دفع وهو مستني الكشف');
   await page.locator('[data-ph-take] [type="submit"]').click();await page.waitForSelector('[data-ph="visit"] [data-ph-return]');
   const tk=(await PH()).filter(c=>c.action==='take');assert.equal(tk.length,1);assert.deepEqual({...tk[0].payload,patient_id:null},{patient_id:null,visit_id:V,amount:150,note:'دفع وهو مستني الكشف'});assert.match(tk[0].token,/^[0-9a-f-]{36}$/);
   const t=await page.locator('[data-ph="visit"]').textContent();assert.match(t,/150/);assert.match(t,/كاش بس/);assert.doesNotMatch(t,/[٠-٩]/,'digits 0-9');
   await noOverflow('visit window');if(SHOTS)await snap(page,'visit-'+width);
   await page.locator('[data-ph="visit"] [data-ph-return]').first().click();await page.locator('[data-ph-inline] [name="reason"]').fill('المريض مشي من غير خدمة');
   await page.locator('[data-ph-inline] [type="submit"]').click();await page.waitForFunction(()=>window.__ph.some(c=>c.action==='return'));
   assert.equal((await PH()).filter(c=>c.action==='return')[0].payload.reason,'المريض مشي من غير خدمة');
   await page.locator('[data-ph="visit"] [data-ph-close]').click();await page.waitForSelector('[data-ph="visit"]',{state:'detached'});
   await page.locator('.rx-modal .modal-close').click().catch(()=>{});
   // take again (to have one in hand) through the API the window uses
   await page.evaluate(v=>window.SSMPDPreServiceHolds.open(v,window.SSMPDReception.ctx()),V);await page.waitForSelector('[data-ph-take]');
   await page.locator('[data-ph-take] [name="amount"]').fill('120');await page.locator('[data-ph-take] [type="submit"]').click();await page.waitForFunction(()=>window.__ph.filter(c=>c.action==='take').length===2);
   await page.locator('[data-ph="visit"] [data-ph-close]').click();
   // no open shift: today's words with the simple shifts OFF; ON = the same form, the shift opens by itself on the server
   await page.evaluate(()=>{const c=window.SSMPDDb.client,r=c.rpc;window.__rpc0=r;c.rpc=function(n,a){const x=r.apply(c,arguments);return n==='clinic_reception_holds'&&a.p_action==='list'?Promise.resolve(x).then(v=>({...v,data:{...v.data,shift_id:null}})):x;};
    window.__D=window.SSMPDReceptionDrawer;window.__on=false;window.SSMPDReceptionDrawer=Object.assign({},window.__D,{simpleEnabled:()=>window.__on});});
   for(const on of [false,true]){await page.evaluate(([v,o])=>{window.__on=o;window.SSMPDPreServiceHolds.open(v,window.SSMPDReception.ctx());},[V,on]);await page.waitForSelector('[data-ph="visit"] .pr-sum');
    const t=await page.locator('[data-ph="visit"]').textContent();assert.equal(await page.locator('[data-ph-take]').count(),on?1:0);assert.match(t,on?/هتتفتح لوحدها/:/افتح ورديتك الأول/);await noOverflow('no shift '+on);
    await page.locator('[data-ph="visit"] [data-ph-close]').click();await page.waitForSelector('[data-ph="visit"]',{state:'detached'});}
   await page.evaluate(()=>{window.SSMPDDb.client.rpc=window.__rpc0;window.SSMPDReceptionDrawer=window.__D;});
   // ── «كاش قبل الخدمة معايا» ──
   await page.evaluate(()=>{window.SSMPDPreServiceHolds._t.state.access=null;window.SSMPDPreServiceHolds.decorate(window.SSMPDReception.ctx(),'operations');});
   const card=page.locator('[data-mini="pre-holds"]');await card.waitFor();await card.click();await page.waitForSelector('[data-ph="mine"] [data-ph-table]');
   await page.locator('[data-ph="mine"] [data-ph-accept]').click();await page.waitForFunction(()=>window.__ph.some(c=>c.action==='handover_accept'));
   await page.waitForSelector('[data-ph="mine"] [data-ph-hand]');await noOverflow('mine');if(SHOTS)await snap(page,'mine-'+width);
   await page.locator('[data-ph="mine"] [data-ph-hand]').first().click();await page.waitForSelector('[data-ph-inline] select[name="to"]');
   const opts=await page.locator('[data-ph-inline] select[name="to"] option').count();assert.ok(opts>=1);
   await page.evaluate(()=>{const s=document.querySelector('[data-ph-inline] select[name="to"]');const o=new Option('زميل','u5');s.add(o);s.value='u5';});
   await page.locator('[data-ph-inline] [name="note"]').fill('مروّحة — الفلوس مع زميلتي');await page.locator('[data-ph-inline] [type="submit"]').click();
   await page.waitForFunction(()=>window.__ph.some(c=>c.action==='handover'));const hv=(await PH()).filter(c=>c.action==='handover')[0];assert.equal(hv.payload.to_admin_id,'u5');assert.equal(hv.payload.note,'مروّحة — الفلوس مع زميلتي');
   await page.locator('[data-ph="mine"] [data-ph-close]').click();await page.waitForSelector('[data-ph="mine"]',{state:'detached'});
   // ── the shift close window ──
   await page.evaluate(()=>{window.SSMPDPreServiceHolds._t.state.access=null;const c=window.SSMPDReception.ctx();c.modal('إغلاق الوردية وعد النقدية الفعلية','<label>الكاش المعدود فعليًا<input name="counted"></label>',()=>Promise.resolve(),()=>{});});
   await page.waitForSelector('[data-ph-close-line]');assert.match(await page.locator('[data-ph-close-line]').textContent(),/فلوس قبل الخدمة في إيدك/);
   if(SHOTS)await snap(page,'shift-close-'+width);
   await page.locator('.rx-modal .modal-close').click();await page.waitForSelector('.rx-modal',{state:'detached'});
   // ── «تنفيذ» with nothing collected → the reason window ──
   const order=await page.evaluate(v=>window.SSMPDReception.ctx().data.orders.find(o=>o.visit_id===v&&o.status==='ordered').id,V);
   const run=page.evaluate(o=>window.SSMPDDb.receptionCommand(window.SSMPDReception.ctx().workspace,'execute',{id:o,additional_confirmed:true},crypto.randomUUID()).then(()=>'ok',e=>'ERR '+e.message),order);
   await page.waitForSelector('[data-ue] [data-ue-form]');assert.match(await page.locator('[data-ue]').textContent(),/مفيش أي فلوس متحصّلة/);await noOverflow('reason window');
   if(SHOTS)await snap(page,'unpaid-reason-'+width);
   await page.locator('[data-ue-x]').click();assert.match(await run,/^ERR ما اتنفذتش/);
   assert.equal(calls.filter(c=>c.n==='clinic_reception_command'&&c.a.p_action==='execute').length,0,'✕ = nothing executed');
  }else{
   const card=page.locator('[data-mini="pre-holds-aging"]');await card.waitFor({timeout:8000});await card.click();
   await page.waitForSelector('[data-ph="aging"] [data-ph-aging-table]');
   const t=await page.locator('[data-ph="aging"]').textContent();for(const k of ['0–29 يوم','30–59 يوم','60–89 يوم','90+ يوم','لكل موظف','منى','سارة محمود'])assert(t.includes(k),k);
   assert.doesNotMatch(t,/[٠-٩]/,'digits 0-9');await noOverflow('aging');if(SHOTS)await snap(page,'aging-'+width);
   await page.locator('[data-ph-bucket="90"]').click();assert.equal(await page.locator('[data-ph-aging-table] tbody tr').count(),1);
   await page.locator('[data-ph-bucket="all"]').click();await page.locator('[data-ph-q]').fill('يوسف');
   assert.equal(await page.locator('[data-ph-aging-table] tbody tr').count(),1,'search by typing');assert.match(await page.locator('[data-ph-aging-total]').textContent(),/500/);
   await page.locator('[data-ph="aging"] [data-ph-close]').click();await page.waitForSelector('[data-ph="aging"]',{state:'detached'});
  }
  assert.deepEqual(errors,[],'no page errors');await page.close();}
 console.log('PASS «كاش قبل الخدمة» (live, in-shell): reception takes cash on the visit (token), returns it with a reason, ✕; my holds card: accept an incoming handover, hand over (colleague + note); the shift close window line; the unpaid reason window (✕ = nothing executed); no aging card for reception; super admin aging (buckets, per holder, search, total)');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
