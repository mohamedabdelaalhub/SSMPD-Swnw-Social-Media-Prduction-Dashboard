// ci:fast
// «حجز موعد»: no «اكتب للبحث…» box under «المريض» (owner 2026-12-07 «شيل بوكس البحث تحت المريض», rule 11 — explicit order).
// Covers assets/js/reception/reception-booking-wizard.js (enhance sets data-ss-off on the patient select before select-search.js attaches).
// Real «حجز موعد» (helpers/booking-wizard-harness.cjs): reception user, LIVE workspace, real server functions; steps and «حجز سريع»; 1280 / 390.
// 10 made-up patients are added to the page's snapshot so the list is big enough for select-search.js to attach (it did, before this fix).
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.RECEPTION_QA;
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390])for(const quick of [false,true]){
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1});const {page,errors}=h,M='.rx-modal';
 await page.evaluate(()=>{const o=window.rxRpc;window.rxRpc=async(n,a)=>{const r=await o(n,a);if(n==='clinic_reception_snapshot'&&r&&r.patients){for(let i=1;i<=10;i++)r.patients.push({id:'00000000-0000-4000-8000-0000000002'+String(i).padStart(2,'0'),name:'مريض تجريبي '+i,file_no:'F-'+(200+i),phone:'0100000'+String(i).padStart(4,'0')});}return r;};return SSMPDReception.render(document.querySelector('#root'));});
 await page.waitForSelector('[data-rx-section]');const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();
 await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector(`${M} [data-bw]`);
 if(quick)await page.locator(`${M} [data-bw-quick]`).click();
 await page.waitForTimeout(400);
 const st=await page.evaluate(()=>{const s=document.querySelector('.rx-modal select[name=patient_id]'),l=s.closest('label');return {off:s.hasAttribute('data-ss-off'),ss:!!s.__ss,under:l?l.querySelectorAll('.ss-box,.sss').length:-1,opts:s.options.length,archive:!!document.querySelector('.rx-modal .rx-archive-search input')};});
 const tag=width+(quick?' quick':' steps');
 assert(st.opts>=12,'the patient list is big enough for select-search '+tag);
 assert.deepEqual([st.off,st.ss,st.under],[true,false,0],'no «اكتب للبحث…» box under «المريض» '+tag+' '+JSON.stringify(st));
 assert(st.archive&&await page.locator(`${M} .rx-archive-search input`).isVisible(),'the archive search above stays '+tag);
 // choosing the patient from the «المريض» combo still works
 const combo=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await combo.fill('تجريبي 7');
 await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
 assert.equal(await page.locator(`${M} select[name=patient_id]`).inputValue(),'00000000-0000-4000-8000-000000000207','patient chosen from the combo '+tag);
 assert.match(await combo.inputValue(),/مريض تجريبي 7/,'combo shows the chosen patient '+tag);
 if(SHOTS)await page.screenshot({path:SHOTS+'/patient-no-box-'+width+(quick?'-quick':'')+'.png'});
 const clear=page.locator(`${M} label:has(select[name=patient_id]) .rx-combo-clear`);if(await clear.isVisible()){await clear.click();assert.equal(await page.locator(`${M} select[name=patient_id]`).inputValue(),'','✕ clears «المريض» '+tag);}
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+tag);assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS booking patient no search box (reception user, live workspace, real server functions, steps + «حجز سريع», 1280/390): no select-search box under «المريض», the archive search stays, choosing from the «المريض» combo works, ✕ clears it.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
