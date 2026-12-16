// «تنبيه الباكج في الحجز» (owner 2026-12-12, sample approved «تمام كده») — assets/js/reception/reception-package-hint.js, hooked in
// assets/js/reception/reception-workspace.js (bookModal) and placed under «الخدمة» in step 3 by assets/js/reception/reception-booking-wizard.js.
// Real «حجز موعد» (helpers/booking-wizard-harness.cjs: every reception script of index.html, real server functions on PGlite, LIVE
// workspace, signed in as RECEPTION). Every new button is clicked (rule 9), the windows are closed with ✕ (rule 10):
//   تجربة 2 has a sold package with «كشف تجربة» → green box: «احجز جلسة منفصلة» hides it; «احجز من الباكج» picks the package + visit and
//   the booking is saved FROM the package (book command carries package_id).
//   تجربة 1 has no package, «كشف تجربة» costs 500 and a 2-visit package of it sells at 600 → amber box: «كمّل بالسعر العادي» hides it;
//   «تعاقد باكج» closes the booking and opens «تعاقد باكج» with the patient and the package chosen.
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 let tpl=null,pkg=null,p1=null,p2=null;
 const seed=async({cmd,snap,rpc,w,today})=>{const service=snap.services.find(x=>x.code==='CONSULT').id;p1=snap.patients[0].id;p2=snap.patients[1].id;
  tpl=(await cmd('template',{code:'PH-PKG',name:'باكج كشفين تجريبي',price:600,visits:2,validity_days:90,terms:'تجربة',lines:[1,2].map(visit_no=>({visit_no,service_id:service,quantity:1}))})).id;
  await cmd('package_sell',{patient_id:p2,template_id:tpl});
  pkg=((await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).packages||[]).find(x=>x.patient_id===p2&&x.status==='active').id;};
 const h=await openBooking(browser,{seed});const {page,errors,calls}=h;
 const M='.rx-modal',box=`${M} [data-rph]`,next=()=>page.locator(`${M} [data-bw-next]`).click();
 const pane=n=>page.locator(`${M} [data-bw-pane="${n}"]`);
 await page.locator('[data-rx-section="appointments"]').click();const book=page.locator('[data-rx-action="book"]').first();await book.waitFor();
 const toService=async name=>{await book.click();await page.waitForSelector(`${M} [data-bw]`);
  const pq=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await pq.click();await pq.fill(name);await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
  await page.locator(`${M} [data-rx-src-pick="phone"]`).click();await next();assert.equal(await pane(2).isVisible(),true,'step 2');
  await page.locator(`${M} label.rpk-opt:has(input[value="cash"])`).click();await next();assert.equal(await pane(3).isVisible(),true,'step 3');
  const sq=page.locator(`${M} #rx-svc-q`);await sq.click();await sq.fill('كشف');const so=page.locator(`${M} #rx-svc-list [role=option]`).first();await so.waitFor();await so.click();
  assert(await page.inputValue(`${M} select[name=service_id]`),'service chosen');};
 const close=async()=>{await page.locator(`${M} .modal-close`).click();await page.waitForSelector(M,{state:'detached'});};
 assert(pkg,'package sold in the seed');

 // ── 1. the patient's own package ─────────────────────────────────────────
 await toService('تجربة 2');
 await page.waitForSelector(`${box}[data-rph-kind="own"]:not([hidden])`);
 assert.equal(await pane(3).locator('[data-rph]').count(),1,'the box sits in step 3 (with «الخدمة»)');
 {const t=await page.locator(box).textContent();assert.match(t,/المريض ده عنده باكج فيه الخدمة دي/);assert.match(t,/باكج كشفين تجريبي/);assert.match(t,/فاضل له 2 جلسات/);assert.doesNotMatch(t,/[٠-٩]/,'Latin digits (rule 8)');}
 await page.locator(`${box} [data-rph-skip]`).click();
 assert.equal(await page.locator(box).isVisible(),false,'«احجز جلسة منفصلة» hides the box');
 assert.equal(await page.inputValue(`${M} select[name=package_id]`),'','… and books a single session');
 await close();

 await toService('تجربة 2');
 await page.waitForSelector(`${box}[data-rph-kind="own"]:not([hidden])`);
 const svc=await page.inputValue(`${M} select[name=service_id]`);
 await page.locator(`${box} [data-rph-use]`).click();
 assert.equal(await page.inputValue(`${M} select[name=package_id]`),pkg,'«احجز من الباكج» picks the package');
 assert.equal(await page.inputValue(`${M} [name=package_visit_no]`),'1','… and its first open visit');
 assert.equal(await page.inputValue(`${M} select[name=service_id]`),svc,'… the service stays');
 await page.waitForSelector(`${box}[data-rph-kind="from"]:not([hidden])`);assert.match(await page.locator(box).textContent(),/الحجز ده من الباكج/);
 assert.equal(await page.locator(`${M} [data-bw-pkg]`).getAttribute('aria-pressed'),'true','the «باكج» payment tile is on');
 {const dc=page.locator(`${M} [data-bw-doc]`);if(await dc.count())await dc.first().click();}
 await page.waitForSelector(`${M} [data-bw-slot]`);await page.locator(`${M} [data-bw-slot]:not([data-bw-slot="__custom__"])`).nth(1).click();
 await next();assert.equal(await pane(4).isVisible(),true,'review');
 const n0=calls.length;await page.locator(`${M} button[type=submit]`).click();
 await page.waitForSelector(M,{state:'detached',timeout:8000}).catch(async e=>{console.log('STATUS',await page.locator(`${M} [data-rx-status]`).textContent().catch(()=>''),await page.locator(`${M} [data-bw-err]`).textContent().catch(()=>''));throw e;});
 const bk=calls.slice(n0).find(c=>c.n==='clinic_reception_command'&&c.a.p_action==='book');
 assert(bk,'booked');assert.equal(bk.a.p_payload.package_id,pkg,'saved FROM the package');assert.equal(String(bk.a.p_payload.package_visit_no),'1');

 // ── 2. a cheaper package to sell ─────────────────────────────────────────
 await toService('تجربة 1');
 await page.waitForSelector(`${box}[data-rph-kind="cheaper"]:not([hidden])`);
 {const t=await page.locator(box).textContent();assert.match(t,/الخدمة دي ليها باكج أرخص/);assert.match(t,/باكج كشفين تجريبي/);assert.match(t,/600 ج/);assert.match(t,/500 ج/);assert.match(t,/2 جلسات/);}
 await page.locator(`${box} [data-rph-skip]`).click();
 assert.equal(await page.locator(box).isVisible(),false,'«كمّل بالسعر العادي» hides the box');
 await close();

 await toService('تجربة 1');
 await page.waitForSelector(`${box}[data-rph-kind="cheaper"]:not([hidden])`);
 await page.locator(`${box} [data-rph-sell]`).click();
 await page.waitForFunction(()=>{const f=document.querySelector('.rx-modal form');return f&&f.elements.template_id&&!f.querySelector('[data-bw]');});
 await page.waitForFunction(t=>document.querySelector('.rx-modal form').elements.template_id.value===t,tpl);
 assert.equal(await page.inputValue(`${M} select[name=patient_id]`),p1,'«تعاقد باكج» opens with the patient chosen');
 assert.equal(await page.inputValue(`${M} select[name=template_id]`),tpl,'… and the cheaper package chosen');
 assert.equal(await page.locator(`${M} [data-bw]`).count(),0,'the booking window is closed');
 await close();

 assert.deepEqual(errors,[],'no page errors');await page.close();await h.db.close();
 console.log('PASS booking package hint (reception, live): own package box (احجز من الباكج → saved from the package / احجز جلسة منفصلة), cheaper package box (تعاقد باكج → sale form prefilled / كمّل بالسعر العادي), ✕ closes');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
