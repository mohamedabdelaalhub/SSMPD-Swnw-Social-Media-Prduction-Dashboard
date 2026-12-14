// ci:fast
// «تبديل خدمة بعد التنفيذ» (mig 20261214140000): assets/js/reception/reception-service-swap.js + its row in assets/js/reception/reception-drawer.js.
// Real browser, mocked RPC (the server rules are in tests/service-swap-sql.cjs + the live dry-run). Rule 9 as RECEPTION:
// «إجراءات سريعة» → «تبديل خدمة بعد التنفيذ» → patient (a select with many options gets search, rule 12) → the executed service (a package
// one is disabled with its reason) → the new service + optional doctor + reason (required) → «ابعت طلب التبديل» (payload checked) →
// «طلباتي» shows states; an approved swap has «نفّذ الخدمة الجديدة» (reopen) and the toast says the swap ends with the execution.
// ✕ and Esc close (rule 10). 1280 + 390 nothing sideways; SHOTS=dir writes 1440/1024/390.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.SHOTS||'';
const APPTS=[{id:'a1',visit_id:'v1',patient_name:'مريض تجربة 1',file_no:'F-1',phone:'01000000001',queue_status:'completed'},{id:'a2',visit_id:'v2',patient_name:'مريض تجربة 2',file_no:'F-2',phone:'01000000002',queue_status:'waiting'}];
const ORD=[{order_id:'o1',service:'حشو عصب',service_id:'s1',amount:1000,why_not:null},{order_id:'o2',service:'تنظيف جير',service_id:'s3',amount:300,why_not:'من باكج'}];
const SVC=[{id:'s1',name:'حشو عصب',price:1000,active:true},{id:'s2',name:'حشو عادي',price:400,active:true},{id:'s3',name:'تنظيف جير',price:300,active:true}];
const LIST=[{id:'q1',status:'voided',patient:'مريض تجربة 1',old_service:'حشو عصب',new_service:'حشو عادي',reason:'الدكتور عمل حشو عادي',ops_status:'approved'},{id:'q2',status:'pending',patient:'مريض تجربة 3',old_service:'كشف',new_service:'استشارة',reason:'غلط',ops_status:'pending'}];
(async()=>{const b=await chromium.launch({args:['--no-sandbox']});try{
for(const [width,height] of (SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,900],[390,844]])){
 const p=await b.newPage({viewport:{width,height},deviceScaleFactor:SHOTS?2:1}),errors=[];p.on('pageerror',e=>errors.push(e.message));
 await p.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><main id="host"></main></body></html>'}));
 await p.goto('https://reception.test/');for(const c of ['styles','swnw-calm'])if(fs.existsSync('assets/css/'+c+'.css'))await p.addStyleTag({path:'assets/css/'+c+'.css'});await p.evaluate(()=>document.body.classList.add('calm'));
 await p.evaluate(({APPTS,ORD,SVC,LIST})=>{window.__calls=[];window.__toasts=[];window.SSMPDToast={show:(m,k)=>window.__toasts.push([m,k])};
  window.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};window.SSMPDRoles={hasAnyRole:(a,l)=>l.indexOf('reception')>=0,hasRole:(a,r)=>r==='reception',rolesOf:()=>['reception'],canSeeTab:()=>true};
  window.SSMPDReception={workspace:()=>'ws1',ctx:()=>({workspace:'ws1',data:{services:SVC,providers:[{id:'d1',name:'د. تجريبي'}]}})};
  window.SSMPDTodayOps={appointments:()=>APPTS,context:()=>({workspace:'ws1'})};
  window.SSMPDDb={client:{rpc:(n,a)=>{window.__calls.push([n,a.p_action,JSON.parse(JSON.stringify(a.p_payload||{}))]);const ok=d=>Promise.resolve({data:d,error:null});
   if(n!=='clinic_reception_service_swap')return ok({});if(a.p_action==='orders')return ok(ORD);if(a.p_action==='request')return ok({id:'q9',status:'pending'});
   if(a.p_action==='list')return ok(LIST);if(a.p_action==='reopen')return ok({id:a.p_payload.id,visit_id:'v1'});return ok({});}}};},{APPTS,ORD,SVC,LIST});
 for(const f of ['reception/reception-drawer','reception/reception-service-swap'])await p.addScriptTag({path:'assets/js/'+f+'.js'});
 await p.evaluate(()=>window.SSMPDReceptionDrawer.want());const row=p.locator('[data-rd-go="swap"]');assert.equal(await row.count(),1);assert.match(await row.textContent(),/تبديل خدمة بعد التنفيذ/);
 await row.click();await p.waitForSelector('[data-ssw] [data-ssw-f="visit"]');
 assert.deepEqual(await p.locator('[data-ssw-f="visit"] option').evaluateAll(o=>o.map(x=>x.value).filter(Boolean)),['v1'],'only finished visits');
 await p.selectOption('[data-ssw-f="visit"]','v1');await p.waitForSelector('[data-ssw-f="order"]');
 assert.equal(await p.locator('[data-ssw-f="order"] option[value="o2"]').evaluate(o=>o.disabled),true,'package service disabled');assert.match(await p.locator('[data-ssw-f="order"] option[value="o2"]').textContent(),/من باكج/);
 await p.selectOption('[data-ssw-f="order"]','o1');await p.waitForSelector('[data-ssw-f="service"]');
 assert.deepEqual(await p.locator('[data-ssw-f="service"] option').evaluateAll(o=>o.map(x=>x.value).filter(Boolean)),['s2','s3'],'the same service is not offered');
 await p.selectOption('[data-ssw-f="service"]','s2');await p.click('[data-ssw="send"]');assert.equal((await p.evaluate(()=>__calls.filter(c=>c[1]==='request'))).length,0,'reason required');
 await p.fill('[data-ssw-f="reason"]','الدكتور عمل حشو عادي مش عصب');assert.match(await p.textContent('[data-ssw]'),/التبديل بيخلص لما تنفّذ الخدمة الجديدة/);
 if(SHOTS)await p.screenshot({path:SHOTS+'/service-swap-new-'+width+'.png'});
 assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'nothing sideways @'+width);
 await p.click('[data-ssw="send"]');await p.waitForFunction(()=>__calls.some(c=>c[1]==='request'));
 const req=(await p.evaluate(()=>__calls.filter(c=>c[1]==='request')))[0][2];assert.equal(req.order_id,'o1');assert.equal(req.service_id,'s2');assert.equal(req.provider_id,null);assert.equal(req.reason,'الدكتور عمل حشو عادي مش عصب');assert(req.token);
 await p.waitForSelector('[data-ssw-item="q1"]');assert.match(await p.textContent('[data-ssw-item="q1"]'),/اتعتمد — نفّذ الخدمة الجديدة/);assert.equal(await p.locator('[data-ssw-item="q2"] [data-ssw="reopen"]').count(),0,'pending: no button');
 if(SHOTS)await p.screenshot({path:SHOTS+'/service-swap-list-'+width+'.png'});
 await p.click('[data-ssw-item="q1"] [data-ssw="reopen"]');await p.waitForFunction(()=>__toasts.some(t=>/التبديل بيخلص بعد التنفيذ/.test(t[0])));
 assert.deepEqual((await p.evaluate(()=>__calls.filter(c=>c[1]==='reopen')))[0][2],{id:'q1'});
 await p.click('[data-ssw-close]');assert.equal(await p.locator('[data-ssw]').count(),0,'✕ closes');
 await p.evaluate(()=>window.SSMPDServiceSwap.open('list'));await p.waitForSelector('[data-ssw]');await p.keyboard.press('Escape');assert.equal(await p.locator('[data-ssw]').count(),0,'Esc closes');
 assert.deepEqual(errors,[]);await p.close();}
 console.log('PASS «تبديل خدمة بعد التنفيذ» UI (reception, 1280 + 390): drawer row, finished visits only, package service disabled with its reason, same service not offered, reason required, request payload, «طلباتي» states, «نفّذ الخدمة الجديدة» → reopen + toast that the swap ends with the execution, ✕ + Esc');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exit(1);});
