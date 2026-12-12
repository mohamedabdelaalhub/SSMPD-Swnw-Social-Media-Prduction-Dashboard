// ci:fast
// «حجز موعد»: «الخدمة» combo width (owner 2026-12-07 «عدل الكلام بتاع الجلسة سريعا»). With «الخدمة تتحدد عند الحضور» on, its box sat inside the
// service row (.rbp-row, 1fr + 132px) and squeezed «الخدمة» into the 132px column — typing «جلسة» showed results one letter per line.
// Covers assets/css/reception-booking-plus.css (any other box in the row spans it) and assets/css/reception-workspace.css (#rx-svc-list wraps on words,
// min width). Real «حجز موعد» (helpers/booking-wizard-harness.cjs): reception user, LIVE workspace, real server functions; 1110 / 1280 / 390.
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.RECEPTION_QA;
(async()=>{const browser=await chromium.launch();try{for(const width of [1110,1280,390]){
 const h=await openBooking(browser,{width,height:900,dpr:SHOTS?2:1});const {page,errors}=h,M='.rx-modal';
 // the snapshot of a workspace with «الخدمة تتحدد عند الحضور» carries service_later (empty list = feature on, nothing pending)
 await page.evaluate(()=>{const o=window.rxRpc;window.rxRpc=async(n,a)=>{const r=await o(n,a);if(n==='clinic_reception_snapshot'&&r&&!r.service_later)r.service_later=[];return r;};return SSMPDReception.render(document.querySelector('#root'));});
 await page.waitForSelector('[data-rx-section]');const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();
 await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector(`${M} [data-bw-quick]`);
 await page.locator(`${M} [data-bw-quick]`).click();await page.waitForSelector(`${M} #rx-svc-q`,{state:'visible'});
 const box=await page.evaluate(()=>{const r=e=>e.getBoundingClientRect(),sl=document.querySelector('.rx-modal [data-sl]'),f=document.querySelector('.rx-modal .rx-combo-field'),row=f.closest('.rbp-row')||f.parentElement;
  return {sl:!!(sl&&sl.offsetParent),slW:sl?Math.round(r(sl).width):0,slBottom:sl?Math.round(r(sl).bottom):0,fieldW:Math.round(r(f).width),fieldTop:Math.round(r(f).top),rowW:Math.round(r(row).width)};});
 assert(box.sl,'«الخدمة تتحدد عند الحضور» still shown '+width);
 assert(box.slW>=box.rowW-1,`the box spans the whole row ${width}: ${JSON.stringify(box)}`);
 assert(box.fieldTop>=box.slBottom-1,`«الخدمة» is under the box, not beside it ${width}: ${JSON.stringify(box)}`);
 assert(box.fieldW>=Math.min(300,box.rowW-150),`«الخدمة» has a real width ${width}: ${JSON.stringify(box)}`);
 await page.locator(`${M} #rx-svc-q`).fill('جلسة');await page.waitForSelector('#rx-svc-list li[data-i]',{state:'visible'});
 const list=await page.evaluate(()=>{const u=document.querySelector('#rx-svc-list'),li=u.querySelector('li[data-i]'),nm=li.querySelector('.rx-combo-nm')||li,lh=parseFloat(getComputedStyle(nm).lineHeight)||parseFloat(getComputedStyle(nm).fontSize)*1.6;
  return {listW:Math.round(u.getBoundingClientRect().width),fieldW:Math.round(document.querySelector('.rx-modal .rx-combo').getBoundingClientRect().width),nameH:Math.round(nm.getBoundingClientRect().height),lineH:Math.round(lh),liH:Math.round(li.getBoundingClientRect().height),scrollX:u.scrollWidth>u.clientWidth+1};});
 assert(list.listW>=list.fieldW-1,`list at least as wide as the field ${width}: ${JSON.stringify(list)}`);
 assert(list.nameH<=list.lineH*2+2,`first result name is one or two lines, not a column of letters ${width}: ${JSON.stringify(list)}`);
 assert(list.liH<=120,`first result is short ${width}: ${JSON.stringify(list)}`);assert(!list.scrollX,'no sideways scroll in the list '+width);
 if(SHOTS){await page.evaluate(()=>document.querySelector('#rx-svc-list').scrollIntoView({block:'end'}));await page.screenshot({path:SHOTS+'/service-combo-'+width+'.png'});}
 await page.locator(`${M} [aria-label="مسح الخدمة"]`).click();assert.equal(await page.locator(`${M} #rx-svc-q`).inputValue(),'','✕ clears the service');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no page overflow '+width);assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS booking service combo width (reception user, live workspace, real server functions, 1110/1280/390): with «الخدمة تتحدد عند الحضور» on, the box spans the row and «الخدمة» is full width under it; typing «جلسة» opens a list at least as wide as the field with one/two-line names and no sideways scroll; ✕ clears.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
