// 20261213940000 (meeting 2026-12-13): «اطلب مدّ الصلاحية» gets «بتعليمات الطبيب — المدّ لحد أسبوعين (14 يوم)». Real browser, RECEPTION
// (request) and a manager (the «طلبات المدّ» list shows the tag). Unticked = the same payload as before; ticked = days up to 14 +
// doctor_instruction:true. SHOTS=dir writes 1440/1024/390. Harness from follow-up-visits-ui.cjs.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.SHOTS||'';
const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const SRC={fee:100,follow_ups:[{id:'f1',origin_visit_id:'v206',visit_no:206,service:'حشو عصب',provider_id:'d1',provider:'د. تجريبي',department:'أسنان',done_on:'2026-11-27',included:3,left:2,valid_until:'2026-12-27',expired:false,used:1,pending_extension:false,has_service:true},
 {id:'f2',origin_visit_id:'v188',visit_no:188,service:'خلع',provider_id:'d1',provider:'د. تجريبي',department:'أسنان',done_on:'2026-11-02',included:1,left:1,valid_until:'2026-11-16',expired:true,used:0,pending_extension:false,has_service:true}],
 visits:[{visit_id:'v230',visit_no:230,service:'كشف أسنان',provider_id:'d1',provider:'د. تجريبي',done_on:'2026-11-20',has_service:true}],packages:[{id:'pk',expires_on:'2027-06-30',visits:12,left:8}]};
(async()=>{const b=await chromium.launch({args:['--no-sandbox']});try{
for(const [width,height] of (SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,950],[390,844]]))for(const role of ['reception','general_manager']){const p=await b.newPage({viewport:{width,height}}),errors=[];p.on('pageerror',e=>errors.push(e.message));
 await p.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="host"><div class="journey-board"><article class="journey-card" data-appointment="ap1"><div class="journey-card-main"><b>مريض تجريبي</b></div></article></div></main></body></html>'}));
 await p.goto('https://reception.test/');for(const c of ['styles','swnw-calm'])if(fs.existsSync('assets/css/'+c+'.css'))await p.addStyleTag({path:'assets/css/'+c+'.css'});await p.evaluate(()=>document.body.classList.add('calm'));
 await p.evaluate(([SRC,role,day])=>{window.__calls=[];window.__toasts=[];window.SSMPDToast={show:(m,k)=>window.__toasts.push([m,k])};
  window.SSMPDAuth={currentAdmin:{id:'u1',role}};window.SSMPDRoles={hasAnyRole:(a,l)=>l.indexOf(role)>=0,hasRole:(a,r)=>r===role,rolesOf:()=>[role],canSeeTab:()=>true};
  window.SSMPDTodayOps={context:()=>({workspace:'ws1',data:{workspace:{id:'ws1',mode:'live'},patients:[{id:'pA',name:'مريض تجريبي',file_no:'P-2026-000555',phone:'01000000001'},{id:'pB',name:'مريضة تانية',file_no:'P-2026-000556',phone:'01000000002'}]}}),day:()=>day,ready:()=>true};
  const ext=[{id:'x1',days:14,doctor_instruction:true,reason:'تعليمات د. تجريبي: أسبوعين',requested_by:'موظف استقبال',mine:false,patient:'مريض تجريبي',file_no:'P-2026-000555',visit_no:188,provider:'د. تجريبي',expires_on:'2026-11-16'}];
  window.SSMPDDb={client:{rpc:(n,a)=>{window.__calls.push([a.p_action,JSON.parse(JSON.stringify(a.p_payload))]);const P=a.p_action,ok=d=>Promise.resolve({data:d,error:null});
   if(P==='sources')return ok(SRC);if(P==='book')return ok({id:'apN',coverage:a.p_payload.follow_up_id==='f1'?'included':'fee',fee:a.p_payload.follow_up_id==='f1'?0:100,visit_no:206,left:1});
   if(P==='extend_request')return ok({id:'x9',status:'pending'});if(P==='extensions')return ok({can_review:role!=='reception',items:ext});if(P==='extend_review')return ok({ok:true});
   if(P==='report')return ok({doctors:[{provider:'د. تجريبي',included:14,fee:6,fee_income:600,booked:3,no_show:2}],remaining:[{file_no:'P-2026-000555',patient:'مريض تجريبي',visit_no:206,service:'حشو عصب',provider:'د. تجريبي',left:2,included:3,valid_until:'2026-12-27'}]});
   if(P==='rules_get')return ok({can_manage:role!=='reception',fee:100,services:[{service_id:'s1',code:'RCT',name:'حشو عصب',department:'أسنان',price:1000,included_count:3,valid_days:30},{service_id:'s2',code:'EXT',name:'خلع',department:'أسنان',price:500,included_count:null,valid_days:null}]});
   if(P==='rules_set')return ok({ok:true});if(P==='board')return ok({ap1:{coverage:'included',visit_no:206,left:2,included:3,fee:100}});return Promise.resolve({data:null,error:{message:'unexpected '+P}});}}};
 },[SRC,role,day]);
 for(const f of ['reception/reception-drawer','reception/reception-follow-up'])await p.addScriptTag({path:'assets/js/'+f+'.js'});
 if(role==='reception'){await p.evaluate(()=>window.SSMPDReceptionDrawer.want());await p.locator('[data-rd-go="followup"]').click();}else await p.evaluate(()=>window.SSMPDFollowUp.open());
 await p.waitForSelector('[data-fu] [data-fu-q]');await p.fill('[data-fu-q]','مريض تجريبى');await p.locator('[data-fu-pat="pA"]').click();await p.waitForSelector('[data-fu-opt]');
 if(role==='reception'){
  const exp=p.locator('[data-fu-opt="f:f2"]');await exp.locator('[data-fu-ext="f2"]').click();
  const opts=async()=>exp.locator('[data-fu-days] option').evaluateAll(o=>o.map(x=>x.value));
  assert.deepEqual(await opts(),['1','2','3'],'1..3 by default');
  await exp.locator('[data-fu-docins]').check();assert.deepEqual(await opts(),['1','2','3','7','10','14'],'up to 14 with the doctor');
  assert.equal(await exp.locator('[data-fu-days]').inputValue(),'14','defaults to two weeks');assert.match(await exp.locator('[data-fu-reason]').getAttribute('placeholder'),/تعليمات الطبيب/);
  await exp.locator('[data-fu-reason]').fill('تعليمات د. تجريبي: أسبوعين');
  if(SHOTS){await exp.scrollIntoViewIfNeeded();await p.screenshot({path:SHOTS+'/ext-'+width+'.png'});}
  await exp.locator('[data-fu-extgo]').click();await p.waitForFunction(()=>window.__calls.some(c=>c[0]==='extend_request'));
  const call=(await p.evaluate(()=>window.__calls)).find(c=>c[0]==='extend_request');assert.deepEqual(call[1],{follow_up_id:'f2',days:14,reason:'تعليمات د. تجريبي: أسبوعين',doctor_instruction:true});
  // unticking goes back to 1..3 (no flag sent) — checked on a fresh form
  await p.waitForSelector('[data-fu-opt]');const e2=p.locator('[data-fu-opt="f:f2"]');await e2.locator('[data-fu-ext="f2"]').click();
  await e2.locator('[data-fu-docins]').check();await e2.locator('[data-fu-docins]').uncheck();assert.deepEqual(await e2.locator('[data-fu-days] option').evaluateAll(o=>o.map(x=>x.value)),['1','2','3']);
  await e2.locator('[data-fu-extno]').click();
 }else{
  await p.locator('[data-fu] [data-fu-tab="ext"], [data-fu] button:has-text("طلبات المدّ")').first().click();await p.waitForSelector('.fu-docins-tag');
  assert.match(await p.locator('.fu-docins-tag').first().textContent(),/بتعليمات الطبيب/);if(SHOTS)await p.screenshot({path:SHOTS+'/list-'+width+'.png'});}
 assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow');
 await p.locator('[data-fu] [data-fu-close]').click();assert.equal(await p.locator('[data-fu]').count(),0,'✕ closes');
 assert.deepEqual(errors,[]);await p.close();}
 console.log('PASS «بتعليمات الطبيب» extension (reception request up to 14 days + flag; manager list tag; ✕; no overflow)');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exit(1);});
