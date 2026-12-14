// ci:fast
// «اعتماد التشغيل» (mig 20261214130000): assets/js/reception/reception-ops-approval.js + the «اعتماد التشغيل» row in
// assets/js/reception/reception-drawer.js + the tag in assets/js/today/today-review-inbox.js. Real browser, mocked RPC (the server rules are
// proven in tests/ops-approval-step-sql.cjs and the live dry-run). Rule 9, every button by its real role:
//  * reception WITH the right (the server answers her queue): «إجراءات سريعة» → «اعتماد التشغيل» → reason required → «اعتماد — يروح للحسابات»
//    / «رفض» send decide; her own request has no buttons; ✕ and Esc close (rule 10);
//  * reception WITHOUT the right (the server refuses): no row in «إجراءات سريعة»;
//  * super admin: «مين عنده الصلاحية» → search by typing (rule 12) → «إدّي الصلاحية» / «شيل الصلاحية» send grant / revoke.
// 1280 + 390, nothing sideways; SHOTS=dir writes 1440/1024/390.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.SHOTS||'';
const Q=[{id:'r1',kind:'service_void',visit_void:true,amount:300,reason:'المريض مشي قبل الكشف',created_at:new Date().toISOString(),created_by:'منى',mine:false,patient:'مريض تجربة 1',service:'كشف جلدية'},
 {id:'r2',kind:'visit_edit',visit_void:false,amount:0,reason:'الأشعة على دكتور غلط',created_at:new Date().toISOString(),created_by:'سارة',mine:false,patient:'مريض تجربة 2',service:'أشعة'},
 {id:'r3',kind:'visit_edit',visit_void:false,amount:0,reason:'طلبي أنا',created_at:new Date().toISOString(),created_by:'شروق',mine:true,patient:'مريض تجربة 3',service:'كشف'}];
const P=[{admin_id:'a1',name:'شروق',role:'reception',ops:true},{admin_id:'a2',name:'دينا',role:'reception',ops:false},{admin_id:'a3',name:'منى',role:'reception',ops:false}];
async function page(b,width,height,role,approver){const p=await b.newPage({viewport:{width,height},deviceScaleFactor:SHOTS?2:1}),errors=[];p.on('pageerror',e=>errors.push(e.message));p.errors=errors;
 await p.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><main id="host"></main></body></html>'}));
 await p.goto('https://reception.test/');for(const c of ['styles','swnw-calm'])if(fs.existsSync('assets/css/'+c+'.css'))await p.addStyleTag({path:'assets/css/'+c+'.css'});await p.evaluate(()=>document.body.classList.add('calm'));
 await p.evaluate(({role,approver,Q,P})=>{window.__calls=[];window.__toasts=[];window.SSMPDToast={show:(m,k)=>window.__toasts.push([m,k])};
  window.SSMPDAuth={currentAdmin:{id:'me',role}};window.SSMPDRoles={hasAnyRole:(a,l)=>l.indexOf(role)>=0,hasRole:(a,r)=>r===role,rolesOf:()=>[role],canSeeTab:()=>true};
  window.SSMPDReception={workspace:()=>'ws1'};
  window.SSMPDDb={client:{rpc:(n,a)=>{window.__calls.push([n,a.p_action,JSON.parse(JSON.stringify(a.p_payload||{}))]);const ok=d=>Promise.resolve({data:d,error:null});
   if(n!=='clinic_reception_ops_approval')return Promise.resolve({data:{},error:null});
   if(a.p_action==='queue')return approver||role==='super_admin'?ok(Q.slice()):Promise.resolve({data:null,error:{message:'الشاشة دي للي عنده «اعتماد التشغيل»'}});
   if(a.p_action==='approvers')return ok(P.slice());if(a.p_action==='decide')return ok({id:a.p_payload.id,ops_status:a.p_payload.approve?'approved':'rejected'});
   if(a.p_action==='grant'||a.p_action==='revoke')return ok({admin_id:a.p_payload.admin_id,ops:a.p_action==='grant'});return ok({});}}};},{role,approver,Q,P});
 for(const f of ['reception/reception-drawer','reception/reception-ops-approval'])await p.addScriptTag({path:'assets/js/'+f+'.js'});
 await p.evaluate(()=>window.SSMPDOpsApproval.refresh());return p;}
const calls=(p,a)=>p.evaluate(a=>window.__calls.filter(c=>c[1]===a),a);
const fit=p=>p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1);
(async()=>{const b=await chromium.launch({args:['--no-sandbox']});try{
for(const [width,height] of (SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,900],[390,844]])){
 // reception WITH the right
 let p=await page(b,width,height,'reception',true);
 await p.evaluate(()=>window.SSMPDReceptionDrawer.want());const row=p.locator('[data-rd-go="opsok"]');assert.equal(await row.count(),1,'row for an approver');assert.match(await row.textContent(),/اعتماد التشغيل/);
 await row.click();await p.waitForSelector('[data-opa] [data-opa-req="r1"]');
 assert.match(await p.textContent('[data-opa-req="r1"]'),/الزيارة اتسجلت غلط/);assert.match(await p.textContent('[data-opa-req="r2"]'),/تعديل الزيارة/);
 assert.equal(await p.locator('[data-opa-req="r3"] [data-opa="yes"]').count(),0,'own request: no buttons');
 if(SHOTS)await p.screenshot({path:SHOTS+'/ops-approval-queue-'+width+'.png'});
 assert(await fit(p),'nothing sideways @'+width);
 await p.click('[data-opa-req="r1"] [data-opa="yes"]');assert.equal((await calls(p,'decide')).length,0,'reason required');assert.match((await p.evaluate(()=>__toasts)).pop()[0],/اكتب سبب/);
 await p.fill('[data-opa-req="r1"] [data-opa-note]','الزيارة فعلاً غلط');await p.click('[data-opa-req="r1"] [data-opa="yes"]');
 await p.waitForFunction(()=>__calls.some(c=>c[1]==='decide'));assert.deepEqual((await calls(p,'decide'))[0][2],{id:'r1',approve:true,note:'الزيارة فعلاً غلط'});
 await p.waitForSelector('[data-opa-req="r2"] [data-opa-note]');await p.fill('[data-opa-req="r2"] [data-opa-note]','الدكتور صح');await p.click('[data-opa-req="r2"] [data-opa="no"]');
 await p.waitForFunction(()=>__calls.filter(c=>c[1]==='decide').length===2);assert.deepEqual((await calls(p,'decide'))[1][2],{id:'r2',approve:false,note:'الدكتور صح'});
 await p.click('[data-opa-close]');assert.equal(await p.locator('[data-opa]').count(),0,'✕ closes');
 await p.evaluate(()=>window.SSMPDOpsApproval.open());await p.waitForSelector('[data-opa]');await p.keyboard.press('Escape');assert.equal(await p.locator('[data-opa]').count(),0,'Esc closes');
 assert.equal(await p.locator('[data-opa="tab"][data-t="people"]').count(),0,'no «مين عنده الصلاحية» for reception');assert.deepEqual(p.errors,[]);await p.close();
 // reception WITHOUT the right
 p=await page(b,width,height,'reception',false);await p.evaluate(()=>window.SSMPDReceptionDrawer.want());
 assert.equal(await p.locator('[data-rd-go="opsok"]').count(),0,'no row without the right');assert.deepEqual(p.errors,[]);await p.close();
 // super admin
 p=await page(b,width,height,'super_admin',false);await p.evaluate(()=>window.SSMPDOpsApproval.open('people'));await p.waitForSelector('[data-opa-person="a1"]');
 await p.fill('[data-opa-q]','دين');assert.equal(await p.locator('[data-opa-person]').count(),1,'search by typing');
 if(SHOTS)await p.screenshot({path:SHOTS+'/ops-approval-people-'+width+'.png'});
 await p.click('[data-opa-person="a2"] [data-opa="grant"]');await p.waitForFunction(()=>__calls.some(c=>c[1]==='grant'));assert.deepEqual((await calls(p,'grant'))[0][2],{admin_id:'a2'});
 await p.fill('[data-opa-q]','');await p.click('[data-opa-person="a1"] [data-opa="revoke"]');await p.waitForFunction(()=>__calls.some(c=>c[1]==='revoke'));assert.deepEqual((await calls(p,'revoke'))[0][2],{admin_id:'a1'});
 assert(await fit(p));await p.click('[data-opa-close]');assert.deepEqual(p.errors,[]);await p.close();}
 console.log('PASS «اعتماد التشغيل» UI (1280 + 390): approver — row in «إجراءات سريعة», reason required, «اعتماد» / «رفض» send decide, own request has no buttons, ✕ + Esc; no row without the right; super admin — search, «إدّي الصلاحية» / «شيل الصلاحية»; nothing sideways');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exit(1);});
