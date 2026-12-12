// «زراير المريض» phase 2 (owner «موافق على زراير المريض» 2026-11-29, mockup docs/ui-references/mockups/patient-actions.html @4aab294e):
// «تحصيل» with the previous credit, «جلسة من الباكج», the patient's package shown and chosen in «حجز / تسجيل».
// Real today-operations.js + fix-visit.js + patient-actions.js, reception LIVE workspace, roles reception / super_admin / nursing at 1440 and 390.
// Still only existing paths: collect_due (the «تسجيل تحصيل» window with every invoice ticked, the review, the image box and the excess
// question — covered by collect-visit / reception-collect-review tests), credit_apply for the first open invoice (#1006 prefills it),
// use-package (order_use_package), legacy-package (legacy_package_request). Nursing sees none of the money / booking windows.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const CSS=['styles','dashboard-theme','fix-visit','patient-actions'];
async function open(browser,width,role){
 const page=await browser.newPage({viewport:{width,height:900},deviceScaleFactor:process.env.PA2_SHOTS?2:1}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',r=>{const u=new URL(r.request().url());if(u.origin==='https://pa2.test'){if(u.pathname==='/')return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="host"></main></body></html>'});const f=path.resolve('.'+u.pathname);if(f.startsWith(path.resolve('assets')+path.sep)&&fs.existsSync(f))return r.fulfill({path:f});}return r.abort();});
 await page.goto('https://pa2.test/');for(const f of CSS)await page.addStyleTag({url:'/assets/css/'+f+'.css'});
 await page.evaluate(role=>{
  window.calls=[];const later=new Date(Date.now()+60*60000).toISOString(),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const ap=(id,name,q,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'0100'+id,provider_id:'d1',provider_name:'د. تجربة',service_name:'كشف',starts_at:later,queue_status:q,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_paid:0,due_invoices:[]},extra||{});
  const model={day,settings:{max_wait_minutes:20},doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[
   ap('1','سلمى عادل','in_service',{visit_id:'v1'}),ap('2','خالد محمود','expected'),
   ap('3','منى أحمد','completed',{visit_id:'v3',patient_due:650,due_invoices:[{id:'i31',due:450},{id:'i32',due:200}]}),
   ap('4','نادية فؤاد','completed',{visit_id:'v4',patient_due:300,due_invoices:[{id:'i4',due:300}]})]};
  window.SSMPDToast={show:(m,k)=>window.calls.push(['toast',m,k||''])};
  window.SSMPDAuth={currentAdmin:{id:'u1',role}};window.SSMPDRoles={rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>l.includes(role),canSeeTab:()=>true};
  window.SSMPDDb={client:{rpc:async name=>name==='clinic_reception_journey_hub_snapshot'?{data:JSON.parse(JSON.stringify(model)),error:null}:{data:null,error:null}},receptionDirectory:async()=>[]};
  window.SSMPDReceptionLook={_state:{}};window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};
  /* package check: the real canUse needs the whole visit/invoice model; here «patient 1 has a usable session today» */
  window.SSMPDLegacyPackage={canUse:a=>!!a&&a.id==='1',openUse:()=>true,openRequest:()=>true};
  const lines=(n,used)=>Array.from({length:n},(_,i)=>({visit_no:i+1,quantity:1,used:i<used?1:0}));
  window.__ctx={workspace:'ws1',sandbox:false,data:{workspace:{mode:'live'},
    appointments:[{id:'1',status:'arrived',patient_id:'p1'},{id:'2',status:'booked',patient_id:'p2',confirmed_at:null},{id:'3',status:'completed',patient_id:'p3'},{id:'4',status:'completed',patient_id:'p4'}],
    packages:[{id:'k1',patient_id:'p1',status:'active',name:'باكج علاج طبيعي',visits:6,lines:lines(6,3)},{id:'k2',patient_id:'p2',status:'active',name:'باكج ليزر',visits:4,lines:lines(4,1)},{id:'k9',patient_id:'p9',status:'active',name:'باكج مريض تاني',visits:2,lines:lines(2,0)}],
    patients:[{id:'p1',name:'سلمى عادل',credit:0},{id:'p2',name:'خالد محمود',credit:0},{id:'p3',name:'منى أحمد',credit:150,due:650},{id:'p4',name:'نادية فؤاد',credit:0,due:300}],
    invoices:[{id:'i31',patient_id:'p3',description:'كشف استشاري',amount:450,due:450},{id:'i32',patient_id:'p3',description:'رسم قلب',amount:200,due:200},{id:'i4',patient_id:'p4',description:'كشف',amount:300,due:300}],
    services:[{id:'s1'}],visits:[],orders:[]},
   modal:(t)=>{window.calls.push(['modal',t]);return null;},field:()=>'',select:()=>'',
   /* the real «حجز موعد» window: patient + package (all patients' packages) inside «خيارات متقدمة» — same markup as bookingFields */
   book:pid=>{window.calls.push(['book',pid]);document.querySelectorAll('.rx-modal').forEach(x=>x.remove());const m=document.createElement('div');m.className='rx-modal';
    m.innerHTML='<form><label>المريض<select name="patient_id"><option value="p1">سلمى</option><option value="p2">خالد</option><option value="p9">مريض تاني</option></select></label><label>الخدمة<select name="service_id"><option value="s1">جلسة</option></select></label>'+
     '<details class="rx-advanced"><summary>خيارات متقدمة: مصدر الحجز والليد والجهاز والباكج</summary><div class="rx-advanced-body"><label>مصدر الحجز<select name="source"><option value="unknown">غير معروف</option></select></label>'+
     '<label>الباكج إن وجد<select name="package_id"><option value="">خدمة منفردة</option><option value="k1">باكج علاج طبيعي</option><option value="k2">باكج ليزر</option><option value="k9">باكج مريض تاني</option></select></label>'+
     '<label>رقم زيارة الباكج<input name="package_visit_no" type="number"></label></div></details></form>';
    document.body.appendChild(m);m.querySelector('[name=patient_id]').value=pid;},
   act:(a,id)=>window.calls.push(['act',a,id]),
   command:async(a,p)=>{window.calls.push(['command',a,JSON.stringify(p)]);return {id:'p900'};},load:async()=>window.calls.push(['load'])};
 },role);
 for(const f of ['today/today-operations','reception/fix-visit','patients/patient-actions'])await page.addScriptTag({url:'/assets/js/'+f+'.js'});
 await page.evaluate(()=>{const host=document.querySelector('#host');window.__ctx.host=host;host.innerHTML=window.SSMPDReceptionModules.panel('journey',window.__ctx);});
 await page.waitForSelector('.journey-board');await page.waitForSelector('[data-pa-bar]');
 await page.evaluate(()=>{const T=window.SSMPDTodayOps,orig=T.press;T.press=function(n,id,v2){window.calls.push(['press',n,id,!!v2]);return orig.apply(this,arguments);};});
 return {page,errors};
}
const calls=p=>p.evaluate(()=>window.calls.slice());
const reset=p=>p.evaluate(()=>{window.calls=[];});
const last=async(p,kind)=>(await calls(p)).filter(c=>c[0]===kind).pop();
async function openFor(page,id){await page.evaluate(()=>window.SSMPDPatientActions.close());await page.evaluate(id=>window.SSMPDPatientActions.open(id),id);await page.waitForSelector('[data-pa] .pa-h');}
const big=(page,k)=>page.locator(`[data-pa-big="${k}"]`);
const noOverflow=async(page,m)=>assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no page overflow '+m);
const shot=process.env.PA2_SHOTS;

(async()=>{
 const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});
 try{for(const role of ['reception','super_admin','nursing'])for(const width of [1440,390]){
  const tag=role+'@'+width,{page,errors}=await open(browser,width,role),staff=role!=='nursing';
  // 1) «تحصيل» with previous credit: the window lists every open invoice, the total, the credit, and two ways
  await openFor(page,'3');
  if(staff){
   assert.match(await big(page,'collect').innerText(),/عليه 650 ج\.م · له رصيد 150 ج\.م/,'collect button says the credit '+tag);
   await big(page,'collect').click();await page.waitForSelector('[data-pa-win="collect"]');
   assert.deepEqual(await page.locator('.pa-line .pa-lt').allInnerTexts(),['كشف استشاري','رسم قلب'],'every open invoice listed '+tag);
   assert.match(await page.locator('.pa-total').innerText(),/650 ج\.م/);assert.match(await page.locator('[data-pa-credit]').innerText(),/ادفع من رصيده — 150 ج\.م/);
   assert(await page.locator('[data-pa-win="collect"] [data-pa-back]').isVisible()&&await page.locator('[data-pa] .pa-x').isVisible(),'back + ✕ '+tag);
   if(shot){await page.screenshot({path:`${shot}/patient-actions-2-built-collect-${width<=760?'mobile':'desktop'}.png`});if(process.env.PA2_STATIC)fs.writeFileSync(`${process.env.PA2_STATIC}/collect-${width}.html`,(await page.content()).split('https://pa2.test/').join('file://'+path.resolve('.')+'/'));}
   await reset(page);await page.locator('[data-pa-credit]').click();assert.deepEqual(await last(page,'act'),['act','credit_apply','i31'],'ادفع من رصيده = credit_apply on the first open invoice (#1006 prefills it)');
   assert.equal(await page.locator('[data-pa]').count(),0,'panel closes when the existing window opens');
   await openFor(page,'3');await big(page,'collect').click();await page.waitForSelector('[data-pa-collect]');await reset(page);await page.locator('[data-pa-collect]').click();
   assert.deepEqual(await last(page,'press'),['press','collect_due','3',false],'حصّل = the existing «تسجيل تحصيل» (collect_due)');
   await openFor(page,'3');await big(page,'collect').click();await page.waitForSelector('[data-pa-back]');await page.locator('[data-pa-back]').click();await page.waitForSelector('[data-pa-big="collect"]');
   // no credit → «تحصيل» goes straight to the existing window (no extra click)
   await openFor(page,'4');await reset(page);await big(page,'collect').click();assert.deepEqual(await last(page,'press'),['press','collect_due','4',false],'no credit → straight to collect '+tag);
   assert.equal(await page.locator('[data-pa-win]').count(),0);
  } else assert.equal(await page.locator('[data-pa-big]').count(),0,'nursing: no money windows '+tag);
  // 2) «جلسة من الباكج»: dots used / next / left, «اخصم جلسة» = use-package, «باكج مدفوع قبل السيستم» = legacy-package
  await openFor(page,'1');
  if(staff){
   assert.match(await big(page,'pkg').innerText(),/فاضل 3 من 6 — خصم جلسة النهارده/);
   await big(page,'pkg').click();await page.waitForSelector('[data-pa-win="pkg"]');
   assert.equal(await page.locator('.pa-dots i.used').count(),3);assert.equal(await page.locator('.pa-dots i.next').count(),1);assert.equal(await page.locator('.pa-dots i').count(),6);
   assert.match(await page.locator('.pa-pkg').innerText(),/باكج علاج طبيعي[\s\S]*اتاخد 3 من 6 · فاضل 3/);
   if(shot){await page.screenshot({path:`${shot}/patient-actions-2-built-package-${width<=760?'mobile':'desktop'}.png`});if(process.env.PA2_STATIC)fs.writeFileSync(`${process.env.PA2_STATIC}/package-${width}.html`,(await page.content()).split('https://pa2.test/').join('file://'+path.resolve('.')+'/'));}
   await reset(page);await page.locator('[data-pa-use]').click();assert.deepEqual(await last(page,'act'),['act','use-package','1'],'اخصم جلسة = use-package');
   await openFor(page,'1');await big(page,'pkg').click();await page.waitForSelector('[data-pa-legacy]');await reset(page);await page.locator('[data-pa-legacy]').click();
   assert.deepEqual(await last(page,'act'),['act','legacy-package','p1'],'باكج مدفوع قبل السيستم = legacy-package request');
   // a package but not arrived yet: the window opens, explains, and offers no «اخصم جلسة»
   await openFor(page,'2');assert.match(await big(page,'pkg').innerText(),/فاضل 3 من 4 — الخصم بعد الوصول/);
   await big(page,'pkg').click();await page.waitForSelector('[data-pa-win="pkg"]');assert.equal(await page.locator('[data-pa-use]').count(),0);
   assert.match(await page.locator('[data-pa-win="pkg"] .pa-auto').innerText(),/بعد ما المريض يوصل/);
   await page.locator('[data-pa] .pa-x').click();assert.equal(await page.locator('[data-pa]').count(),0,'✕ closes the package window');
  }
  // 3) «حجز / تسجيل»: the patient's own package is chosen and shown next to the service (moved out of «خيارات متقدمة», not copied)
  if(staff){
   await openFor(page,'2');await reset(page);await big(page,'book').click();assert.deepEqual(await last(page,'book'),['book','p2']);
   await page.waitForFunction(()=>{const f=document.querySelector('.rx-modal form');return f&&f.elements.package_id.value==='k2';});
   const st=await page.evaluate(()=>{const f=document.querySelector('.rx-modal form'),adv=f.querySelector('details.rx-advanced');
    return {inside:adv.contains(f.elements.package_id),vno:adv.contains(f.elements.package_visit_no),opts:[...f.elements.package_id.options].map(o=>o.value),n:f.querySelectorAll('[name=package_id]').length,tip:f.querySelector('[data-pa-pkgtip]').textContent,source:adv.contains(f.elements.source)};});
   assert.deepEqual(st.opts,['','k2'],'only this patient’s packages '+tag);assert.equal(st.inside,false,'package visible, not under «خيارات متقدمة»');assert.equal(st.vno,false);assert.equal(st.n,1,'moved, not copied');
   assert.match(st.tip,/المريض عنده باكج/);assert.equal(st.source,true,'the rest of «خيارات متقدمة» stays where it was');
   await page.locator('.rx-modal [name=patient_id]').selectOption('p9');
   assert.deepEqual(await page.evaluate(()=>[...document.querySelector('.rx-modal [name=package_id]').options].map(o=>o.value)),['','k9'],'changing the patient re-filters the packages');
   assert.equal(await page.locator('.rx-modal [name=package_id]').inputValue(),'k9');
   await page.locator('.rx-modal [name=package_id]').selectOption('');assert.equal(await page.locator('.rx-modal [name=package_id]').inputValue(),'','«خدمة منفردة» still selectable');
   await page.evaluate(()=>document.querySelectorAll('.rx-modal').forEach(x=>x.remove()));
  } else {await openFor(page,'2');assert.equal(await big(page,'book').count(),0,'nursing: no booking '+tag);}
  await openFor(page,'3');assert(!/[٠-٩]/.test(await page.locator('[data-pa]').innerText()),'English digits '+tag);
  await noOverflow(page,tag);assert.deepEqual(errors,[],'no page errors '+tag);await page.close();
 }}finally{await browser.close();}
 console.log('PASS patient actions phase 2 (reception / super_admin / nursing @1440/390, live): «تحصيل» with previous credit (every open invoice, total, «ادفع من رصيده» = credit_apply on the first open invoice, «حصّل» = collect_due, no credit → straight to collect), «جلسة من الباكج» (dots, «اخصم جلسة» = use-package, «باكج مدفوع قبل السيستم» = legacy-package, not arrived → explained, no deduct), «حجز / تسجيل» with the patient’s own package chosen and moved next to the service (filtered per patient, «خدمة منفردة» kept), ✕ / رجوع, nursing sees none, English digits, no overflow.');
})().catch(e=>{console.error(e);process.exit(1);});
