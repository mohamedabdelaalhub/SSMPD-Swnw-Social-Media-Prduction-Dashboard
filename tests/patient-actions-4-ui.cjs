// «زراير المريض» phase 4 — the nursing version (owner «موافق على زراير المريض» 2026-11-29, mockup docs/ui-references/mockups/patient-actions.html @4aab294e).
// Real today-operations.js + nursing-day-ops.js + performer-supplies.js + nursing-home.js + patient-actions(.nursing).js in Chromium, LIVE workspace,
// as nursing / head_nursing / doctor_assistant (and reception, to prove its panel is unchanged) at 1440 and 390.
// Every nursing button is pressed and must reach the EXISTING path with this patient: triage_get → triage_save (clinic_reception_nursing),
// clinic_reception_performer execute for this patient's service only, «صرف مستلزم إضافي لمريض» searched for the file; money buttons hidden.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const CSS=['styles','dashboard-theme','fix-visit','patient-actions'];
async function open(browser,width,role){
 const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',r=>{const u=new URL(r.request().url());if(u.origin==='https://pa4.test'){if(u.pathname==='/')return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><button data-goto="inventory" hidden></button><main id="host"></main><div id="inv"></div></body></html>'});const f=path.resolve('.'+u.pathname);if(f.startsWith(path.resolve('assets')+path.sep)&&fs.existsSync(f))return r.fulfill({path:f});}return r.abort();});
 await page.goto('https://pa4.test/');for(const f of CSS)await page.addStyleTag({url:'/assets/css/'+f+'.css'});
 await page.evaluate(role=>{
  window.calls=[];const later=new Date(Date.now()+60*60000).toISOString(),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const ap=(id,name,q,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'0100'+id,provider_id:'d1',provider_name:'د. تجربة',service_name:'ليزر وجه',starts_at:later,queue_status:q,priority:0,wait_minutes:0,can_view_finance:role==='reception',patient_due:0,patient_paid:0,due_invoices:[]},extra||{});
  const journey={day,settings:{max_wait_minutes:20},doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[ap('1','منى أحمد','called',{visit_id:'v1'}),ap('5','هالة سمير','in_service',{visit_id:'v5'})]};
  const nday={date:day,my_section:'general',sections:['general'],unread:0,appointments:[
   {id:'5',starts_at:later,section:'general',patient_name:'هالة سمير',file_no:'F5',archive_patient_id:'arch5',service:'ليزر وجه',doctor:'د. تجربة',status:'arrived',queue_status:'waiting',ticket_no:3,triage:null,prep:[]},
   {id:'1',starts_at:later,section:'general',patient_name:'منى أحمد',file_no:'F1',archive_patient_id:'arch1',service:'كشف',doctor:'د. تجربة',status:'arrived',queue_status:'called',ticket_no:1,triage:'recorded',prep:[]}]};
  const perf={date:day,me:'ممرضة',locations:[{id:'L1',name:'مخزن التمريض'}],items:[{id:'it1',name:'جل تبريد',billable:false,sale_price:0}],orders:[
   {id:'o5',visit_id:'v5',status:'ordered',visit_status:'open',name:'ليزر وجه',quantity:1,patient_name:'هالة سمير',file_no:'F5',starts_at:later,doctor:'د. تجربة',can_execute:true,bom:[{item_id:'it1',item:'جل تبريد',quantity:1,billable:false,sale_price:0}]},
   {id:'o9',visit_id:'v9',status:'ordered',visit_status:'open',name:'جلسة',quantity:1,patient_name:'مريض تاني',file_no:'F9',starts_at:later,can_execute:true,bom:[]}]};
  window.SSMPDToast={show:(m,k)=>window.calls.push(['toast',m,k||''])};
  window.SSMPDAuth={currentAdmin:{id:'u1',role}};
  window.SSMPDRoles={rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>l.includes(role),
   canSeeTab:(a,t)=>!(role==='head_nursing'&&t==='reception_services'),canModuleAction:()=>true,isNursingDayOnly:()=>false};
  window.SSMPDGotoTab=t=>window.calls.push(['goto',t]);
  window.SSMPDRenderInventory={go:v=>{window.calls.push(['inventory',v]);document.querySelector('#inv').innerHTML='<button data-w-usage-patient>صرف مستلزم إضافي لمريض</button>';
   document.querySelector('[data-w-usage-patient]').onclick=()=>{document.querySelector('#inv').innerHTML='<input name="supply_search"><button data-supply-search>بحث</button>';
    document.querySelector('[data-supply-search]').onclick=()=>window.calls.push(['supply_search',document.querySelector('[name=supply_search]').value]);};}};
  window.SSMPDDb={receptionWorkspaces:async()=>[{id:'ws1',mode:'live'}],client:{rpc:async(name,args)=>{
   if(name==='clinic_reception_journey_hub_snapshot')return {data:JSON.parse(JSON.stringify(journey)),error:null};
   if(name==='clinic_reception_nursing'){window.calls.push(['nursing',args.p_action,JSON.stringify(args.p_payload||{})]);
    if(args.p_action==='day')return {data:JSON.parse(JSON.stringify(nday)),error:null};
    if(args.p_action==='triage_get')return {data:{triage:{}},error:null};
    if(args.p_action==='triage_save')return {data:{ok:true},error:null};
    if(args.p_action==='notifications')return {data:{items:[],unread:0},error:null};
    return {data:null,error:null};}
   if(name==='clinic_reception_performer'){window.calls.push(['performer',args.p_action,JSON.stringify(args.p_payload||{})]);
    if(args.p_action==='today')return {data:JSON.parse(JSON.stringify(perf)),error:null};
    return {data:{ok:true,invoice_amount:0},error:null};}
   if(name==='inventory_workspace_snapshot')return {data:{can_receive:true,can_manage:false,location_id:'L1'},error:null};
   return {data:null,error:null};}}};
  window.SSMPDReceptionLook={_state:{}};window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};
  window.__ctx={workspace:'ws1',sandbox:false,data:{workspace:{mode:'live'},appointments:[{id:'1',status:'arrived',patient_id:'p1'},{id:'5',status:'arrived',patient_id:'p5'}],
    packages:[],patients:[],services:[],visits:[],orders:[]},modal:()=>null,field:()=>'',select:()=>'',
   book:pid=>window.calls.push(['book',pid]),act:(a,id)=>window.calls.push(['act',a,id]),command:async()=>({}),load:async()=>{}};
  /* «تشغيل اليوم — التمريض» opened by the panel: the reception screen draws the nursing section */
  window.SSMPDReception={openSection:async key=>{window.calls.push(['section',key]);const host=document.querySelector('#host');host.innerHTML=window.SSMPDReceptionModules.panel(key,window.__ctx);return true;}};
 },role);
 for(const f of ['today/today-operations','patients/nursing-day-ops','inventory/performer-supplies','patients/nursing-home','reception/fix-visit','patients/patient-actions','patients/patient-actions-nursing'])await page.addScriptTag({url:'/assets/js/'+f+'.js'});
 await page.evaluate(()=>{const host=document.querySelector('#host');window.__ctx.host=host;host.innerHTML=window.SSMPDReceptionModules.panel('journey',window.__ctx);});
 await page.waitForSelector('.journey-board');await page.waitForSelector('[data-pa-bar]');
 await page.evaluate(()=>{const T=window.SSMPDTodayOps,orig=T.press;T.press=function(n,id,v2){window.calls.push(['press',n,id,!!v2]);return orig.apply(this,arguments);};});
 return {page,errors};
}
const calls=p=>p.evaluate(()=>window.calls.slice());
const reset=p=>p.evaluate(()=>{window.calls=[];});
const has=async(p,fn)=>(await calls(p)).some(fn);
const noOverflow=async(page,m)=>assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no page overflow '+m);
async function openPanel(page,id){await page.evaluate(()=>{window.SSMPDPatientActions.close();window.SSMPDPatientActionsNursing._t.clear();});await page.evaluate(id=>window.SSMPDPatientActions.open(id),id);await page.waitForSelector('[data-pa] .pa-h');}

(async()=>{
 const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});
 try{for(const role of ['nursing','head_nursing','doctor_assistant','reception'])for(const width of [1440,390]){
  const tag=role+'@'+width,{page,errors}=await open(browser,width,role),nurse=role!=='reception',rx=role!=='head_nursing';
  if(!nurse){ // reception: the phase 1–3 panel, unchanged
   await openPanel(page,'5');assert.equal(await page.locator('[data-pa-nurse],[data-pa-n]').count(),0,'reception: no nursing panel '+tag);
   assert(await page.locator('[data-pa-big="book"]').count()===1,'reception big buttons still there '+tag);
   await page.evaluate(()=>{document.body.insertAdjacentHTML('beforeend','<div class="pp-page" data-pp-patient-id="arch5"><div class="modal"><div class="modal-head pp-header"><button class="modal-close">x</button></div></div></div>');});
   await page.waitForTimeout(100);assert.equal(await page.locator('[data-pa-pp]').count(),0,'reception: no «زراير المريض» in the patient file '+tag);
   assert.deepEqual(errors,[]);await page.close();continue;}
  // 1) from the one search / a card on «تشغيل اليوم»: the nursing panel, no money
  await openPanel(page,'5');await page.waitForSelector('[data-pa-nurse]');
  assert.match(await page.locator('[data-pa] .pa-h').innerText(),/هالة سمير[\s\S]*ملف F5/);assert(await page.locator('[data-pa] .pa-x').isVisible(),'✕ '+tag);
  const facts=await page.locator('[data-pa] .pa-f').allInnerTexts();
  assert(facts.some(f=>/الفحص ناقص/.test(f)),'«الفحص ناقص» '+tag);assert(facts.some(f=>/1 خدمة مستنية تنفيذ/.test(f)),'pending services '+tag);
  assert(!facts.some(f=>/ج\.م|عليه|اتحصّل/.test(f)),'no money facts '+tag);
  assert.equal(await page.locator('[data-pa-big]').count(),0,'no booking / collect / fix / reschedule / cancel / package '+tag);
  await page.waitForSelector('[data-pa-n="sup"]:not([hidden])');
  const shown=await page.locator('[data-pa-n]:not([hidden])').evaluateAll(b=>b.map(x=>x.getAttribute('data-pa-n')));
  assert.deepEqual(shown,rx?['vit','exec','sup']:['exec','sup'],'nursing big buttons '+tag);
  if(rx)assert.match(await page.locator('[data-pa-n="vit"]').getAttribute('class'),/is-main/,'vitals is the main button when triage is missing '+tag);
  assert.deepEqual(await page.locator('[data-pa-nx]').allInnerTexts(),['زيارات المريض','مهامي']);
  // the approved nursing mockup has no next-step bar: the card's next step is the first item of «⋯ المزيد» (kept, rule 11)
  assert.equal(await page.locator('[data-pa-next]').count(),0,'no next-step bar for nursing '+tag);
  await page.locator('[data-pa] .pa-rest summary').click();assert.equal(await page.locator('[data-pa-nr="0"]').innerText(),'إنهاء الزيارة');
  // owner 2026-12-04: search inside «⋯ المزيد» for nursing too (ة/ه folded), ✕ closes
  await page.locator('[data-pa-rest-q]').fill('انهاء الزياره');assert.deepEqual(await page.locator('[data-pa-nr]:visible').allInnerTexts(),['إنهاء الزيارة'],'nursing search '+tag);
  await page.locator('[data-pa-rest-q]').fill('');
  await reset(page);await page.locator('[data-pa-nr="0"]').click();assert(await has(page,c=>c[0]==='press'&&c[1]==='visit_complete'&&c[2]==='5'),'«⋯» → the card handler '+tag);
  await openPanel(page,'5');await page.waitForSelector('[data-pa-n="sup"]:not([hidden])');
  await noOverflow(page,tag);
  // «تنفيذ»: this patient's services only, supplies in the same window, «نفّذت ✓» = clinic_reception_performer execute
  await page.locator('[data-pa-n="exec"]').click();await page.waitForSelector('[data-pa-win="exec"] [data-pf-order]');
  assert.deepEqual(await page.locator('[data-pa-win="exec"] [data-pf-order]').evaluateAll(a=>a.map(x=>x.getAttribute('data-pf-order'))),['o5'],'only this patient (F5) '+tag);
  assert.equal(await page.locator('[data-pa-win="exec"] [data-pf="back"]').count(),0,'one «رجوع» only '+tag);
  assert(await page.locator('[data-pa-detail]').count()===1,'«بالجهاز والعداد — تنفيذ الكل» from the card «تفاصيل الزيارة» '+tag);
  await reset(page);await page.locator('[data-pa-win="exec"] [data-pf="exec"][data-o="o5"]').click();
  await page.waitForFunction(()=>window.calls.some(c=>c[0]==='performer'&&c[1]==='execute'));
  const ex=JSON.parse((await calls(page)).find(c=>c[0]==='performer'&&c[1]==='execute')[2]);
  assert.equal(ex.order_id,'o5');assert.equal(ex.location_id,'L1');assert.deepEqual(ex.materials,[{item_id:'it1',quantity:1}]);assert.equal(typeof ex.token,'string');
  await page.locator('[data-pa-win="exec"] [data-pa-back]').click();await page.waitForSelector('[data-pa-nurse]');
  await page.locator('[data-pa-n="exec"]').click();await page.waitForSelector('[data-pa-detail]');await reset(page);await page.locator('[data-pa-detail]').click();
  assert(await has(page,c=>c[0]==='press'&&c[1]==='visit_detail'&&c[2]==='v5'),'device / counter → the card «تفاصيل الزيارة» '+tag);
  // «صرف مستلزمات»: «صرف مستلزم إضافي لمريض» searched for this file
  await openPanel(page,'5');await page.waitForSelector('[data-pa-n="sup"]:not([hidden])');await reset(page);await page.locator('[data-pa-n="sup"]').click();
  await page.waitForFunction(()=>window.calls.some(c=>c[0]==='supply_search'));
  assert(await has(page,c=>c[0]==='inventory'&&c[1]==='usage'),'inventory usage view '+tag);assert(await has(page,c=>c[0]==='supply_search'&&c[1]==='F5'),'searched for F5 '+tag);
  // «كمان»: «مهامي» → tasks tab, «زيارات المريض» → patients tab
  await openPanel(page,'5');await page.waitForSelector('[data-pa-nx="tasks"]');await reset(page);await page.locator('[data-pa-nx="tasks"]').click();assert(await has(page,c=>c[0]==='goto'&&c[1]==='tasks'));
  await openPanel(page,'5');await page.waitForSelector('[data-pa-nx="visits"]');await reset(page);await page.locator('[data-pa-nx="visits"]').click();assert(await has(page,c=>c[0]==='goto'&&c[1]==='patients'));
  // 2) from the patient file in «المرضى»: «زراير المريض» in its header → today's appointment of this archive patient
  await page.evaluate(()=>{document.body.insertAdjacentHTML('beforeend','<div class="pp-page" data-pp-patient-id="arch5"><div class="modal"><div class="modal-head pp-header"><button class="modal-close">العودة للأرشيف</button></div></div></div>');});
  await page.waitForSelector('[data-pa-pp]');await page.evaluate(()=>window.SSMPDPatientActions.close());await page.locator('[data-pa-pp]').click();
  await page.waitForSelector('[data-pa-nurse]');assert.match(await page.locator('[data-pa] .pa-h').innerText(),/هالة سمير/,'patient file → its panel '+tag);
  await page.locator('[data-pa] .pa-x').click();assert.equal(await page.locator('[data-pa]').count(),0,'✕ closes '+tag);
  await page.evaluate(()=>document.querySelector('.pp-page').remove());
  if(rx){
   // «العلامات الحيوية»: opens «تشغيل اليوم — التمريض» and its own triage form for this appointment, then «حفظ وإبلاغ الدكتور»
   await openPanel(page,'5');await page.waitForSelector('[data-pa-n="vit"]');await reset(page);await page.locator('[data-pa-n="vit"]').click();
   await page.waitForSelector('[data-nd-form]');
   const cs=await calls(page);assert(cs.some(c=>c[0]==='section'&&c[1]==='nursing'),'opens the nursing section');
   assert(cs.some(c=>c[0]==='nursing'&&c[1]==='triage_get'&&JSON.parse(c[2]).appointment_id==='5'),'triage_get for this appointment '+tag);
   await page.fill('[data-nd-form] [name=pulse]','80');await reset(page);await page.locator('[data-nd="save_rec"]').click();
   await page.waitForFunction(()=>window.calls.some(c=>c[0]==='nursing'&&c[1]==='triage_save'));
   const sv=JSON.parse((await calls(page)).find(c=>c[0]==='nursing'&&c[1]==='triage_save')[2]);
   assert.equal(sv.appointment_id,'5');assert.equal(sv.status,'recorded');assert.equal(sv.pulse,80);assert.equal(sv.vital_states.pulse,'measured');
   // 3) each card of «تشغيل اليوم — التمريض»: «زراير المريض» in its «⋯» menu
   await page.waitForSelector('[data-nd-card="5"] [data-pa-nd]',{state:'attached'});
   await page.evaluate(()=>{const m=document.querySelector('[data-nd-card="5"] details.nd-menu');m.open=true;});
   await page.locator('[data-nd-card="5"] [data-pa-nd]').click();await page.waitForSelector('[data-pa-nurse]');
   assert.match(await page.locator('[data-pa] .pa-h').innerText(),/هالة سمير/,'nursing card → its panel '+tag);
   await page.locator('[data-pa] .pa-x').click();
  }
  if(process.env.PA4_SHOTS){await openPanel(page,'5');await page.waitForSelector('[data-pa-n="sup"]:not([hidden])');await page.waitForTimeout(150);await page.screenshot({path:process.env.PA4_SHOTS+'/panel-'+role+'-'+width+'.png'});
   if(width===1440&&role==='nursing'){const snap=async n=>fs.writeFileSync(process.env.PA4_SHOTS+'/'+n+'.html',(await page.evaluate(()=>{document.querySelectorAll('script').forEach(x=>x.remove());return '<!doctype html>'+document.documentElement.outerHTML;})).replace(/(href|src)="\/assets\//g,'$1="'+path.resolve('assets')+'/'));await snap('static-panel');}
   await page.locator('[data-pa-n="exec"]').click();await page.waitForSelector('[data-pa-win="exec"] [data-pf-order]');await page.waitForTimeout(150);await page.screenshot({path:process.env.PA4_SHOTS+'/exec-'+role+'-'+width+'.png'});
   if(width===1440&&role==='nursing'){fs.writeFileSync(process.env.PA4_SHOTS+'/static-exec.html',(await page.evaluate(()=>{document.querySelectorAll('script').forEach(x=>x.remove());return '<!doctype html>'+document.documentElement.outerHTML;})).replace(/(href|src)="\/assets\//g,'$1="'+path.resolve('assets')+'/'));}}
  assert.deepEqual(errors,[],'no page errors '+tag);await page.close();
 }}finally{await browser.close();}
 console.log('PASS patient actions phase 4 (nursing / head_nursing / doctor_assistant + reception unchanged @1440/390): nursing panel with no money (no booking / collect / fix / reschedule / cancel / package), facts «الفحص ناقص» + pending services, «العلامات الحيوية» → nursing section triage_get/triage_save for this appointment (hidden for head nursing without the reception screen), «تنفيذ» → clinic_reception_performer execute for this patient only + «تفاصيل الزيارة» for device / counter, «صرف مستلزمات» → inventory «صرف مستلزم إضافي لمريض» searched for the file (only when the user works in a store), «كمان» (زيارات المريض / مهامي), entries from the patient file and the nursing card «⋯», ✕ and رجوع, no overflow, no page errors.');
})().catch(e=>{console.error(e);process.exit(1);});
