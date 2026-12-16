// «زراير المريض» phase 1 (owner «موافق على زراير المريض» 2026-11-29, mockup docs/ui-references/mockups/patient-actions.html @4aab294e).
// Real today-operations.js + fix-visit.js + patient-actions.js in Chromium, reception LIVE workspace (not the sandbox), as the real roles
// reception / nursing / super_admin at 1440 and 390. Every button is pressed and must reach the EXISTING handler with the right id:
// card buttons → SSMPDTodayOps.press, bookings-section buttons → the reception context (book / act / command), fix → SSMPDFixVisit.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const CSS=['styles','dashboard-theme','fix-visit','patient-actions'];
async function open(browser,width,role){
 const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',r=>{const u=new URL(r.request().url());if(u.origin==='https://pa.test'){if(u.pathname==='/')return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="host"></main></body></html>'});const f=path.resolve('.'+u.pathname);if(f.startsWith(path.resolve('assets')+path.sep)&&fs.existsSync(f))return r.fulfill({path:f});}return r.abort();});
 await page.goto('https://pa.test/');for(const f of CSS)await page.addStyleTag({url:'/assets/css/'+f+'.css'});
 await page.evaluate(role=>{
  window.calls=[];const later=new Date(Date.now()+60*60000).toISOString(),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const ap=(id,name,q,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'0100'+id,provider_id:'d1',provider_name:'د. تجربة',service_name:'كشف',starts_at:later,queue_status:q,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_paid:0,due_invoices:[]},extra||{});
  const model={day,settings:{max_wait_minutes:20},doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[
   ap('1','منى أحمد','called',{visit_id:'v1'}),ap('2','خالد محمود','expected'),
   ap('3','سارة علي','completed',{visit_id:'v3',patient_due:500,due_invoices:[{id:'i1',due:500}]}),ap('5','هالة سمير','in_service',{visit_id:'v5'})]};
  window.SSMPDToast={show:(m,k)=>window.calls.push(['toast',m,k||''])};
  window.SSMPDAuth={currentAdmin:{id:'u1',role}};window.SSMPDRoles={rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>l.includes(role),canSeeTab:()=>true};
  window.SSMPDDb={client:{rpc:async name=>name==='clinic_reception_journey_hub_snapshot'?{data:JSON.parse(JSON.stringify(model)),error:null}:{data:null,error:null}},
   receptionDirectory:async(ws,term)=>{window.calls.push(['directory',ws,term]);return /قديمة|0109/.test(term)?[{id:'arch1',full_name:'سلمى قديمة',patient_code:'F900',phone:'0109'}]:/بدون/.test(term)?[{id:'arch2',full_name:'سلمى بدون تليفون',patient_code:'F901',phone:null}]:[];}};
  window.SSMPDReceptionLook={_state:{}};window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};
  /* package check: the real canUse needs the whole visit/invoice model; here: «patient 1 has a usable package» */
  window.SSMPDLegacyPackage={canUse:a=>!!a&&a.id==='1',openUse:()=>true};
  window.__ctx={workspace:'ws1',sandbox:false,data:{workspace:{mode:'live'},appointments:[{id:'1',status:'arrived',patient_id:'p1'},{id:'2',status:'booked',patient_id:'p2',confirmed_at:null},{id:'3',status:'completed',patient_id:'p3'},{id:'5',status:'arrived',patient_id:'p5'}],
    packages:[{patient_id:'p1',status:'active'}],patients:[{id:'p2',name:'خالد محمود',file_no:'F2'}],services:[{id:'s1'}],visits:[],orders:[{id:'o5',visit_id:'v5',status:'ordered',service_id:'s1'}]},
   modal:(t)=>{window.calls.push(['modal',t]);return null;},field:()=>'',select:()=>'',
   book:pid=>window.calls.push(['book',pid]),act:(a,id)=>window.calls.push(['act',a,id]),
   command:async(a,p)=>{window.calls.push(['command',a,JSON.stringify(p)]);return {id:'p900'};},load:async()=>window.calls.push(['load'])};
 },role);
 for(const f of ['today/today-operations','reception/fix-visit','patients/patient-actions'])await page.addScriptTag({url:'/assets/js/'+f+'.js'});
 await page.evaluate(()=>{const host=document.querySelector('#host');window.__ctx.host=host;host.innerHTML=window.SSMPDReceptionModules.panel('journey',window.__ctx);});
 await page.waitForSelector('.journey-board');await page.waitForSelector('[data-pa-bar]');
 /* spy on the card handler: the real one still runs */
 await page.evaluate(()=>{const T=window.SSMPDTodayOps,orig=T.press;T.press=function(n,id,v2){window.calls.push(['press',n,id,!!v2]);return orig.apply(this,arguments);};});
 return {page,errors};
}
const calls=p=>p.evaluate(()=>window.calls.slice());
const reset=p=>p.evaluate(()=>{window.calls=[];});
const last=async(p,kind)=>(await calls(p)).filter(c=>c[0]===kind).pop();
async function openFor(page,id,viaCard){
 await page.evaluate(()=>window.SSMPDPatientActions.close());
 if(viaCard){const chip=page.locator(`[data-journey-open="${id}"]`);await chip.scrollIntoViewIfNeeded();await chip.click();}
 else await page.evaluate(id=>window.SSMPDPatientActions.open(id),id);
 await page.waitForSelector('[data-pa] .pa-h');
}
const big=(page,k)=>page.locator(`[data-pa-big="${k}"]`);
const noOverflow=async(page,m)=>assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no page overflow '+m);

(async()=>{
 const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});
 try{for(const role of ['reception','super_admin','nursing'])for(const width of [1440,390]){
  const tag=role+'@'+width,{page,errors}=await open(browser,width,role),staff=role!=='nursing';if(process.env.PA_TRACE)console.log('…',tag);
  // 1) one search above the board: today's bookings + the archive, by name / phone / file no.
  const q=page.locator('[data-pa-q]');assert.match(await q.getAttribute('placeholder'),/بالاسم أو التليفون أو رقم الملف/);
  await q.pressSequentially('خالد');await page.waitForSelector('[data-pa-open="2"]');assert.equal(await page.locator('[data-pa-open]').count(),1,'search by name '+tag);
  await q.fill('');await q.pressSequentially('F3');await page.waitForSelector('[data-pa-open="3"]');
  await q.fill('');await q.pressSequentially('01005');await page.waitForSelector('[data-pa-open="5"]');
  await q.fill('');await q.pressSequentially('قديمة');await page.waitForSelector('[data-pa-arch]');
  assert.deepEqual(await last(page,'directory'),['directory','ws1','قديمة'],'archive search uses the existing clinic_reception_directory');
  // archive patient → «حجز / تسجيل» = patient_attach (same as «اختيار نفس الملف») → book on that file
  await page.locator('[data-pa-arch]').first().click();await page.waitForSelector('[data-pa] .pa-h');
  if(staff){await reset(page);await page.locator('[data-pa-bookp]').click();await page.waitForFunction(()=>window.calls.some(c=>c[0]==='book'));
   const cs=await calls(page);assert.deepEqual(cs.find(c=>c[0]==='command'),['command','patient_attach','{"patient_id":"arch1"}']);assert.deepEqual(cs.find(c=>c[0]==='book'),['book','p900']);}
  else assert.equal(await page.locator('[data-pa-bookp]').count(),0,'nursing: no booking '+tag);
  await page.evaluate(()=>window.SSMPDPatientActions.close());await q.fill('');
  // an archive file with NO phone (2026-12-08): «حجز / تسجيل» asks the mobile first; it rides on patient_attach (reception copy only)
  if(staff){await q.pressSequentially('بدون');await page.waitForSelector('[data-pa-arch]');await page.locator('[data-pa-arch]').first().click();await page.waitForSelector('[data-pa-phone]');
   assert.match(await page.locator('.pa-phone').innerText(),/الملف ده مالوش تليفون — اكتب رقم موبايل المريض/);
   await reset(page);await page.locator('[data-pa-bookp]').click();await page.waitForFunction(()=>window.calls.some(c=>c[0]==='toast'));
   assert(!(await calls(page)).some(c=>c[0]==='command'),'no attach without a mobile '+tag);assert.match((await calls(page)).find(c=>c[0]==='toast')[1],/اكتب رقم موبايل صحيح/);
   await page.fill('[data-pa-phone]','01099999990');await reset(page);await page.locator('[data-pa-bookp]').click();await page.waitForFunction(()=>window.calls.some(c=>c[0]==='book'));
   assert.deepEqual((await calls(page)).find(c=>c[0]==='command'),['command','patient_attach','{"patient_id":"arch2"}']);
   assert.equal(await page.evaluate(()=>(window.SSMPDAttachPhones||{}).arch2),'01099999990','the mobile is registered for db.js (patient_attach {phone})');
   await page.evaluate(()=>window.SSMPDPatientActions.close());await q.fill('');}
  // 2) a booked patient, opened by tapping the card
  await openFor(page,'2',true);
  assert.match(await page.locator('[data-pa] .pa-h').innerText(),/خالد محمود/);assert(await page.locator('[data-pa] .pa-x').isVisible(),'✕ visible');
  assert.match(await page.locator('[data-pa-next]').innerText(),/الخطوة الجاية[\s\S]*وصل/);
  const shownBig=await page.locator('[data-pa-big]').evaluateAll(b=>b.map(x=>x.getAttribute('data-pa-big')));
  if(staff){assert.deepEqual(shownBig,['book','collect','fix','resched','cancel'],'reception: 5 big buttons (no package) '+tag);
   assert.equal(await big(page,'collect').getAttribute('aria-disabled'),'true','nothing to collect yet');}
  else assert.deepEqual(shownBig,[],'nursing: no booking / collect / fix / reschedule / cancel '+tag);
  await reset(page);await page.locator('[data-pa-next]').click();assert.deepEqual(await last(page,'press'),['press','arrive','2',false],'next step = the card «وصل» '+tag);
  if(staff){
   await openFor(page,'2');await reset(page);await big(page,'book').click();assert.deepEqual(await last(page,'book'),['book','p2'],'حجز / تسجيل on the same file');
   await openFor(page,'2');await reset(page);await big(page,'resched').click();assert.deepEqual(await last(page,'press'),['press','reschedule','2',true],'تغيير ميعاد = journey v2 reschedule');
   await openFor(page,'2');await big(page,'cancel').click();await page.waitForSelector('[data-pa-c]');
   assert.deepEqual(await page.locator('[data-pa-c] b').allInnerTexts(),['لم يحضر','إلغاء الحجز']);
   await page.locator('[data-pa-back]').click();await page.waitForSelector('[data-pa-big="cancel"]');await big(page,'cancel').click();
   await reset(page);await page.locator('[data-pa-c]').nth(1).click();assert.deepEqual(await last(page,'act'),['act','cancel','2'],'إلغاء الحجز = the bookings-section cancel');
   await openFor(page,'2');await big(page,'cancel').click();await reset(page);await page.locator('[data-pa-c]').first().click();assert.deepEqual(await last(page,'press'),['press','no_show','2',false]);
   await openFor(page,'2');await reset(page);await page.locator('[data-pa-extra]',{hasText:'تأكيد الحجز'}).click();assert.deepEqual(await last(page,'act'),['act','confirm','2'],'تأكيد الحجز');
  }
  // «⋯ المزيد» = the card's own menu, unchanged (QR خاص last: under 5 clicks)
  await openFor(page,'2');await page.locator('.pa-rest summary').click();const rest=await page.locator('[data-pa-rest]').allInnerTexts();
  assert.ok(rest.includes('في الطريق')&&rest.includes('لم يحضر'),'old menu kept '+tag);
  assert.ok(rest.indexOf('QR خاص')>rest.indexOf('في الطريق'),'rarely used at the end '+tag);
  await reset(page);await page.locator('[data-pa-rest]',{hasText:'في الطريق'}).click();assert.deepEqual(await last(page,'press'),['press','on_the_way','2',false]);
  // owner 2026-12-04 «موافق خانة بحث جوه «⋯ المزيد»»: type-to-search (أ/إ/آ, ة/ه, ى/ي, tashkeel ignored), nothing-found, Esc clears, ✕ closes (rules 10, 12)
  await openFor(page,'2');await page.locator('.pa-rest summary').click();const rq=page.locator('[data-pa-rest-q]');assert.equal(await rq.getAttribute('placeholder'),'اكتب اسم الزرار…');
  const shown=()=>page.locator('[data-pa-rest]:visible').allInnerTexts();
  await rq.fill('الطَّرِيق');assert.deepEqual(await shown(),['في الطريق'],'search ignores tashkeel '+tag);
  await rq.fill('لم يحضر');assert.deepEqual(await shown(),['لم يحضر'],'search by name '+tag);
  await rq.fill('ﻻﻻﻻ zz');assert.deepEqual(await shown(),[],'no match '+tag);assert.ok(await page.locator('[data-pa-rest-none]').isVisible(),'nothing-found note '+tag);
  await rq.press('Escape');assert.equal(await rq.inputValue(),'','Esc clears the search '+tag);assert.ok(await page.locator('[data-pa]').isVisible(),'Esc in the search keeps the panel '+tag);assert.ok((await shown()).length===rest.length,'all buttons back '+tag);
  await rq.fill('الطريق');await rq.press('Enter');assert.deepEqual(await last(page,'press'),['press','on_the_way','2',false],'Enter on the only match presses it '+tag);
  await openFor(page,'2');await page.locator('.pa-rest summary').click();await page.locator('[data-pa-rest-q]').fill('لم');await page.locator('[data-pa-rest-x]').click();
  assert.equal(await page.locator('.pa-rest').evaluate(e=>e.open),false,'✕ closes «⋯ المزيد» '+tag);assert.equal(await page.locator('[data-pa-rest-q]').inputValue(),'','✕ clears the search '+tag);
  // 3) called patient with a package: next = «بدأ الكشف», «جلسة من الباكج» big, «تصليح» → fix-visit panel on that patient
  await openFor(page,'1');assert.match(await page.locator('[data-pa-next]').innerText(),/بدأ الكشف/);
  if(staff){assert.equal(await big(page,'pkg').count(),1,'package button only with a package');
   await big(page,'pkg').click();await page.waitForSelector('[data-pa-use]');await reset(page);await page.locator('[data-pa-use]').click();assert.deepEqual(await last(page,'act'),['act','use-package','1'],'جلسة من الباكج → «اخصم جلسة» = use-package');
   await openFor(page,'1');
   if(role==='reception'){await big(page,'fix').click();await page.waitForSelector('[data-fv] .fv-steps');assert.match(await page.locator('[data-fv-title]').innerText(),/منى أحمد/,'fix = «في غلط في زيارة» on this patient');
    assert.ok(await page.locator('[data-fv-act="change_service"]').count(),'تغيير الخدمة inside');await page.locator('[data-fv-close]').click();}
   else assert.equal(await big(page,'fix').getAttribute('aria-disabled'),'true','the card offers «تغيير الخدمة» to reception only → disabled for '+role);}
  else assert.equal(await page.locator('[data-pa-big]').count(),0,'nursing: no big money buttons '+tag);
  await reset(page);await openFor(page,'1');await page.locator('[data-pa-next]').click();assert.deepEqual(await last(page,'press'),['press','consultation_start','1',false]);
  // 4) finished with money due: next = «حصّل», «تحصيل» = collect_due
  await openFor(page,'3');
  if(staff){const nt=await page.locator('[data-pa-next] .pa-next-t b').innerText();assert.equal(nt,'حصّل 500 ج.م','whole amounts without .00 '+tag);
   const tb=await page.locator('[data-pa-next] .pa-next-t b').evaluate(e=>{const r=e.getBoundingClientRect(),lh=parseFloat(getComputedStyle(e).lineHeight);return r.height<lh*1.5;});assert.ok(tb,'next-step title on one line '+tag);assert.match(await big(page,'collect').innerText(),/عليه 500/);await reset(page);await big(page,'collect').click();assert.deepEqual(await last(page,'press'),['press','collect_due','3',false]);}
  else assert.equal(await page.locator('[data-pa-next]').count(),0,'nursing: no collect');
  // 5) inside with an ordered service: «كمان» = تفاصيل الزيارة / تنفيذ → visit window
  await openFor(page,'5');const extra=await page.locator('[data-pa-extra]').allInnerTexts();
  assert.ok(extra.includes('تفاصيل الزيارة')&&extra.includes('تنفيذ'),'كمان row '+tag);
  await reset(page);await page.locator('[data-pa-extra]',{hasText:'تنفيذ'}).click();assert.deepEqual(await last(page,'press'),['press','visit_detail','v5',false]);
  // ✕, Esc and backdrop close; English digits; no overflow
  await openFor(page,'5');await page.locator('[data-pa] .pa-x').click();assert.equal(await page.locator('[data-pa]').count(),0,'✕ closes');
  await openFor(page,'5');await page.keyboard.press('Escape');assert.equal(await page.locator('[data-pa]').count(),0,'Esc closes');
  await openFor(page,'3');assert(!/[٠-٩]/.test(await page.locator('[data-pa]').innerText()),'English digits '+tag);
  if(width<=760){const box=await page.locator('.pa-box').boundingBox();assert(box.y>0&&Math.round(box.y+box.height)>=899,'bottom sheet on phones');}
  await noOverflow(page,tag);
  assert.deepEqual(errors,[],'no page errors '+tag);await page.close();
 }}finally{await browser.close();}
 console.log('PASS patient actions (reception / super_admin / nursing @1440/390, live): one search (today + archive via clinic_reception_directory, attach → book on the same file), card tap opens the panel, next step = card primary (وصل / بدأ الكشف / حصّل), حجز / تسجيل, تحصيل (collect_due), تصليح → fix-visit on the patient, تغيير ميعاد (v2 reschedule), إلغاء أو مجاش chooser (no_show / bookings cancel), جلسة من الباكج only with a package (use-package), كمان (تأكيد / تفاصيل / تنفيذ), ⋯ = old menu unchanged with rare items last, nursing sees none of the money/booking buttons, ✕ / Esc, English digits, bottom sheet on phones, no overflow.');
})().catch(e=>{console.error(e);process.exit(1);});
