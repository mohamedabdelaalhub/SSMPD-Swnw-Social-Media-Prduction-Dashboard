// «زراير المريض» phase 3 — «تصليح خدمة أو سعر» (owner «موافق على زراير المريض» 2026-11-29; money windows from the reception chat's
// approved «غلط في الفلوس» mockup afcfcba7, server #1005 applied, finance-only review #1007 applied). Real today-operations.js + fix-visit.js +
// fix-visit-money.js + patient-actions.js, reception LIVE workspace; roles reception / super_admin / nursing at 1440 and 390.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const CSS=['styles','dashboard-theme','fix-visit','patient-actions'];
async function open(browser,width,role){
 const page=await browser.newPage({viewport:{width,height:900},deviceScaleFactor:process.env.PA3_SHOTS?2:1}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',r=>{const u=new URL(r.request().url());if(u.origin==='https://pa3.test'){if(u.pathname==='/')return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="host"></main></body></html>'});const f=path.resolve('.'+u.pathname);if(f.startsWith(path.resolve('assets')+path.sep)&&fs.existsSync(f))return r.fulfill({path:f});}return r.abort();});
 await page.goto('https://pa3.test/');for(const f of CSS)await page.addStyleTag({url:'/assets/css/'+f+'.css'});
 await page.evaluate(role=>{
  window.calls=[];const later=new Date(Date.now()+60*60000).toISOString(),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const ap=(id,name,q,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'0100'+id,provider_id:'d1',provider_name:'د. تجربة',service_name:'كشف',starts_at:later,queue_status:q,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_paid:0,due_invoices:[]},extra||{});
  const model={day,settings:{max_wait_minutes:20},doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[
   ap('1','سلمى عادل','in_service',{visit_id:'v1'}),ap('2','خالد محمود','expected'),
   ap('3','منى أحمد','completed',{visit_id:'v3',patient_due:650,due_invoices:[{id:'i31',due:450},{id:'i32',due:200}]}),
   ap('4','نادية فؤاد','completed',{visit_id:'v4',patient_due:300,due_invoices:[{id:'i4',due:300}]}),
   ap('5','هبة سامي','completed',{visit_id:'v5',patient_paid:600,patient_due:0}),ap('6','عمر سعيد','completed',{visit_id:'v6',patient_paid:600,patient_due:0}),
   ap('7','كريم فتحي','waiting',{visit_id:'v7',patient_paid:0}),ap('8','رحاب سمير','completed',{visit_id:'v8',patient_paid:600,patient_due:0})]};
  window.SSMPDToast={show:(m,k)=>window.calls.push(['toast',m,k||''])};
  window.SSMPDAuth={currentAdmin:{id:'u1',role}};window.SSMPDRoles={rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>l.includes(role),canSeeTab:()=>true};
  const rc=(id,extra)=>Object.assign({id,receipt_no:'RC-2026-'+id,method:'cash',amount:600,created_at:new Date().toISOString(),shift_open:true,pending:false,refunded:0,package:false},extra||{});
  const inv=id=>[{id:'i'+id,description:'كشف استشاري',amount:600,paid:600,due:0}];
  window.FIXCTX={'5':{receipts:[rc('r5')],invoices:inv('5'),credit:0,my_shift_id:'sh1',my_shift_can_pay:false},
   '6':{receipts:[rc('r6')],invoices:inv('6'),credit:200,my_shift_id:'sh1',my_shift_can_pay:true},
   '7':{receipts:[],invoices:[],credit:0,my_shift_id:'sh1',my_shift_can_pay:true},
   '8':{receipts:[rc('r8',{pending:true})],invoices:inv('8'),credit:0,my_shift_id:'sh1',my_shift_can_pay:true}};
  window.SSMPDDb={client:{rpc:async(name,args)=>{if(name==='clinic_reception_journey_hub_snapshot')return {data:JSON.parse(JSON.stringify(model)),error:null};
    window.calls.push(['rpc',name,JSON.stringify(args)]);if(name==='clinic_reception_receipt_fix_context')return {data:JSON.parse(JSON.stringify(window.FIXCTX[args.p_appointment]||{})),error:null};
    if(name==='clinic_reception_command')return {data:{ok:true},error:null};return {data:null,error:null};}},receptionDirectory:async()=>[]};
  window.SSMPDReceptionLook={_state:{}};window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};
  /* package check: the real canUse needs the whole visit/invoice model; here «patient 1 has a usable session today» */
  window.SSMPDLegacyPackage={canUse:a=>!!a&&a.id==='1',openUse:()=>true,openRequest:()=>true};
  const lines=(n,used)=>Array.from({length:n},(_,i)=>({visit_no:i+1,quantity:1,used:i<used?1:0}));
  window.__ctx={workspace:'ws1',sandbox:false,data:{workspace:{mode:'live'},
    appointments:[{id:'1',status:'arrived',patient_id:'p1'},{id:'2',status:'booked',patient_id:'p2',confirmed_at:null},{id:'3',status:'completed',patient_id:'p3'},{id:'4',status:'completed',patient_id:'p4'},{id:'5',status:'completed',patient_id:'p5'},{id:'6',status:'completed',patient_id:'p6'},{id:'7',status:'arrived',patient_id:'p7'},{id:'8',status:'completed',patient_id:'p8'}],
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
 for(const f of ['today/today-operations','reception/fix-visit','finance/fix-visit-money','patients/patient-actions'])await page.addScriptTag({url:'/assets/js/'+f+'.js'});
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
const shot=process.env.PA3_SHOTS;
const req=async p=>(await calls(p)).filter(c=>c[0]==='rpc'&&c[1]==='clinic_reception_command').map(c=>JSON.parse(c[2]));
async function fixFor(page,id){await openFor(page,id);await big(page,'fix').click();await page.waitForSelector('[data-pa-win="fix"] [data-pa-strip]');}
const choice=(page,k)=>page.locator(`[data-pa-fix="${k}"]`);
const fvm=page=>page.locator('[data-fvm-win]');

(async()=>{
 const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});
 try{for(const role of ['reception','super_admin','nursing'])for(const width of [1440,390]){
  const tag=role+'@'+width,{page,errors}=await open(browser,width,role),staff=role!=='nursing',phone=width<=760;
  if(!staff){await openFor(page,'5');assert.equal(await big(page,'fix').count(),0,'nursing: no «تصليح» '+tag);
   assert.equal(await page.locator('[data-pa-big]').count(),0);assert.deepEqual(errors,[]);await page.close();continue;}
  // (a) collected + «استلام فقط»
  await openFor(page,'5');assert.match(await big(page,'fix').innerText(),/بيروح للمدير المالي أو الإدارة/,'fix button says who approves '+tag);
  await reset(page);await fixFor(page,'5');
  const c5=(await calls(page)).filter(c=>c[1]==='clinic_reception_receipt_fix_context')[0];assert.deepEqual(JSON.parse(c5[2]),{p_workspace:'ws1',p_appointment:'5'},'context for this visit');
  const strip=(await page.locator('[data-pa-strip]').allInnerTexts()).join(' | ');
  assert.match(strip,/اتحصّل عليها — أي تصليح فلوس بيروح للمدير المالي أو الإدارة/);assert.match(strip,/درجك «استلام فقط»: لو الخدمة أو السعر غلط، الفرق هيبقى رصيد للمريض/);
  assert.equal(await page.locator('[data-pa-fix]').count(),4);
  for(const k of ['amount','price'])assert.match(await choice(page,k).innerText(),/بيروح للمدير المالي أو الإدارة/,k+' tag');
  assert.equal(await choice(page,'refund').getAttribute('aria-disabled'),'true','refund closed on a receive-only drawer');assert.match(await choice(page,'refund').innerText(),/درجك استلام فقط — جرّب «الخدمة اتسجلت غلط»/);
  assert.equal(await choice(page,'legacy').getAttribute('aria-disabled'),'true');assert.match(await choice(page,'legacy').innerText(),/محتاج تنفيذ/);
  assert.equal(await page.locator('[data-pa] button',{hasText:/^(اعتمد|ارفض|موافقة)$/}).count(),0,'no approve / reject for '+tag);
  assert(await page.locator('[data-pa-win="fix"] [data-pa-back]').isVisible()&&await page.locator('[data-pa] .pa-x').isVisible(),'back + ✕ '+tag);
  if(shot)await page.screenshot({path:`${shot}/patient-actions-3-built-${phone?'mobile':'desktop'}.png`});
  if(shot&&width===1440){await page.setViewportSize({width:1024,height:900});await page.screenshot({path:`${shot}/patient-actions-3-built-tablet.png`});await page.setViewportSize({width:1440,height:900});}
  if(process.env.PA3_STATIC)fs.writeFileSync(`${process.env.PA3_STATIC}/fix-${width}.html`,(await page.content()).split('https://pa3.test/').join('file://'+path.resolve('.')+'/'));
  await choice(page,'refund').click({force:true});assert.equal(await fvm(page).count(),0,'disabled choice does nothing');
  // 1) amount written wrong: 600 → 360 = receipt_amount_fix (works on «استلام فقط»)
  await reset(page);await choice(page,'amount').click();await page.waitForSelector('[data-fvm-win] [data-fvm-amt]');
  assert(await page.locator('[data-fvm-win] [data-fvm-x]').isVisible()&&await page.locator('[data-fvm-win] [data-fvm-back]').isVisible(),'money window ✕ + back');
  await page.locator('[data-fvm-amt]').fill('360');await page.locator('[data-fvm-send]').click();await page.waitForSelector('[data-fvm-done]');
  let r=await req(page);assert.equal(r.length,1);assert.equal(r[0].p_action,'request');assert.equal(r[0].p_workspace,'ws1');
  assert.deepEqual({k:r[0].p_payload.kind,s:r[0].p_payload.subject_id,a:r[0].p_payload.amount,to:r[0].p_payload.amount_to,rem:r[0].p_payload.remaining},{k:'receipt_amount_fix',s:'r5',a:'0',to:'360',rem:'due'},'receipt_amount_fix payload '+tag);
  await page.locator('[data-fvm-done]').click();await page.waitForSelector('[data-pa-win="fix"] [data-pa-strip]');
  // 2) price wrong on «استلام فقط»: cash option disabled → credit_note without refund_now
  await reset(page);await choice(page,'price').click();await page.waitForSelector('[data-fvm-price]');
  assert.equal(await page.locator('[data-fvm-win] input[name=fvm-diff][value=cash]').isDisabled(),true,'no cash back from a receive-only drawer');
  await page.locator('[data-fvm-price]').fill('360');await page.locator('[data-fvm-send]').click();await page.waitForSelector('[data-fvm-done]');
  r=await req(page);assert.deepEqual({k:r[0].p_payload.kind,s:r[0].p_payload.subject_id,a:r[0].p_payload.amount,n:!!r[0].p_payload.refund_now},{k:'credit_note',s:'i5',a:'240',n:false},'credit_note → credit '+tag);
  await page.locator('[data-fvm-done]').click();
  // (b) collected + can pay + credit: refund open; price wrong with cash back → refund_now
  await fixFor(page,'6');assert.equal(await choice(page,'refund').getAttribute('aria-disabled'),null,'refund open when the drawer pays and credit > 0');
  assert.match(await choice(page,'refund').innerText(),/لحد رصيده 200 ج\.م/);
  await reset(page);await choice(page,'price').click();await page.waitForSelector('[data-fvm-price]');await page.locator('[data-fvm-price]').fill('360');
  await page.locator('[data-fvm-win] input[name=fvm-diff][value=cash]').check();await page.locator('[data-fvm-send]').click();await page.waitForSelector('[data-fvm-done]');
  r=await req(page);assert.deepEqual(r[0].p_payload.refund_now,{amount:'240',shift_id:'sh1',reference:'كاش من الدرج'},'refund_now from my drawer '+tag);
  await page.locator('[data-fvm-done]').click();await page.waitForSelector('[data-pa-win="fix"] [data-pa-strip]');
  await reset(page);await choice(page,'refund').click();await page.waitForSelector('[data-fvm-win] [data-fvm-amt]');await page.locator('[data-fvm-amt]').fill('150');await page.locator('[data-fvm-send]').click();await page.waitForSelector('[data-fvm-done]');
  r=await req(page);assert.deepEqual({k:r[0].p_payload.kind,s:r[0].p_payload.subject_id,a:r[0].p_payload.amount,sh:r[0].p_payload.shift_id},{k:'refund',s:'r6',a:'150',sh:'sh1'},'refund payload '+tag);
  await page.locator('[data-fvm-done]').click();
  // (d) a pending fix already
  await fixFor(page,'8');assert.match((await page.locator('[data-pa-strip]').allInnerTexts()).join(' '),/فيه طلب تصليح على إيصال من الزيارة دي مستني المراجعة/);
  await choice(page,'amount').click();await page.waitForSelector('[data-fvm-win] .fvm-rc');assert.match(await page.locator('[data-fvm-win] .fvm-rc').innerText(),/عليه طلب مستني المراجعة/,'pending receipt blocked');
  await page.locator('[data-fvm-win] [data-fvm-x]').click();assert.equal(await fvm(page).count(),0,'✕ closes the money window');
  // (c) nothing collected: direct options only (no accounts)
  await openFor(page,'7');if(await big(page,'fix').getAttribute('aria-disabled')!=='true'){
   await big(page,'fix').click();await page.waitForSelector('[data-pa-win="fix"] [data-pa-strip]');
   assert.match(await page.locator('[data-pa-strip]').first().innerText(),/لسه ماتحصّلش حاجة/);assert.equal(await page.locator('[data-pa-fix]').count(),0,'no accounts choices before collection');
   const direct=await page.locator('[data-pa-direct]').allInnerTexts();assert(direct.length>=1,'direct options shown '+tag);
   await reset(page);await page.locator('[data-pa-direct]').first().click();const pr=await last(page,'press');assert(pr&&['change_service','visit_discount','booking_discount'].includes(pr[1]),'direct = the card’s own action '+tag);
  } else console.log('note: «تصليح» off for appointment 7 @'+tag);
  // «كل التصليحات» keeps «في غلط في زيارة أو حساب مريض» reachable
  await fixFor(page,'5');await page.locator('[data-pa-fvall]').click();assert.equal(await page.locator('[data-pa]').count(),0,'«كل التصليحات» opens the old fix panel');
  await page.keyboard.press('Escape');
  await openFor(page,'5');assert(!/[٠-٩]/.test(await page.locator('[data-pa]').innerText()),'English digits '+tag);
  await noOverflow(page,tag);assert.deepEqual(errors,[],'no page errors '+tag);await page.close();
 }}finally{await browser.close();}
 console.log('PASS patient actions phase 3 (reception / super_admin / nursing @1440/390, live): «تصليح» → «إيه اللي غلط؟» from clinic_reception_receipt_fix_context — strips (collected, receive-only, pending), receipt_amount_fix / credit_note (credit vs refund_now) / refund payloads through clinic_reception_command request, refund closed without a paying drawer or credit, «محتاج تنفيذ», direct change_service / discount before collection, «بيروح للمدير المالي أو الإدارة», no approve buttons, ✕ / back, nursing hidden.');
})().catch(e=>{console.error(e);process.exit(1);});
