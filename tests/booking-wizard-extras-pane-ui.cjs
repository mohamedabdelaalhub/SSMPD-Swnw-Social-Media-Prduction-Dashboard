// Booking wizard (real reception screen, every index.html reception script / stylesheet, PGlite, LIVE, reception member): «+ إضافة خدمة»
// must keep the «خدمة إضافية» box in step 3. Bug on main 2026-12-13: the step-1 finder «.rx-guide-tip» matched the new row's note
// ([data-x-note]) and moved the whole extras box to step 1 (hidden) — the team «couldn't use» several services in one booking.
// Also: the 8b choice «على نفس الحجز (زيارة واحدة)» is there for a same-doctor service, with its note. ✕ closes.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
(async()=>{const b=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const [width,height] of [[1280,900],[390,844]]){
  const seed=async({cmd,snap})=>{await cmd('service',{code:'EXTRA1',name:'تنظيف بشرة',department:snap.providers[0].department,price:500,minutes:30,bom:[]});};
  const h=await openBooking(b,{width,height,dpr:1,seed});const p=h.page,M='.rx-modal';
  await p.locator('[data-rx-section="appointments"]').click();await p.locator('[data-rx-action="book"]').first().click();await p.waitForSelector(M+' [data-bw]');
  await p.evaluate(()=>{const f=document.querySelector('.rx-modal form');const s=f.elements.patient_id;s.value=s.options[1].value;s.dispatchEvent(new Event('change',{bubbles:true}));});
  await p.locator(M+' [data-rx-src-pick="phone"]').click();await p.locator(M+' [data-bw-next]').click();
  await p.locator(M+' label.rpk-opt:has(input[value="cash"])').click();await p.locator(M+' [data-bw-next]').click();await p.waitForSelector(M+' [data-bw-pane="3"]:not([hidden])');
  await p.evaluate(()=>{const f=document.querySelector('.rx-modal form');const sv=f.elements.service_id;const o=[...sv.options].find(o=>/كشف/.test(o.textContent));sv.value=o.value;sv.dispatchEvent(new Event('change',{bubbles:true}));});
  const paneOf=()=>p.evaluate(()=>{const e=document.querySelector('.rx-modal [data-rx-extras]');const s=e&&e.closest('[data-bw-pane]');return s&&s.getAttribute('data-bw-pane');});
  assert.equal(await paneOf(),'3','extras in step 3 before');
  await p.locator(M+' [data-rx-add-extra]').click();
  assert.equal(await paneOf(),'3','extras STILL in step 3 after «+ إضافة خدمة»');assert.equal(await p.locator(M+' [data-rx-extra]').first().isVisible(),true,'the new row is visible');
  await p.evaluate(()=>{const r=document.querySelector('.rx-modal [data-rx-extra]');const s=r.querySelector('[data-x-service]');s.value=[...s.options].find(o=>/تنظيف بشرة/.test(o.textContent)).value;s.dispatchEvent(new Event('change',{bubbles:true}));});
  assert.equal(await p.locator(M+' [data-x-mode]').inputValue(),'after','default unchanged');await p.locator(M+' [data-x-mode]').selectOption('same');
  assert.match(await p.locator(M+' [data-rx-extra] [data-x-note]').textContent(),/على نفس الحجز — زيارة واحدة/);
  assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow');
  await p.locator(M+' .modal-close').click();await p.waitForSelector(M,{state:'detached'});assert.deepEqual(h.errors,[]);await p.close();}
 console.log('PASS booking wizard extras (reception, live, in-shell): «+ إضافة خدمة» keeps the box in step 3 (bug fixed), same-booking choice + note, ✕');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exit(1);});
