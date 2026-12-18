// ci:fast
// Owner bug 2026-12-17 (practice mode, «حجز موعد» step 4): «سجّل الحجز» did nothing. Cause: picking the service / day on step 3 refills the
// «النقابة / النادي» list of step 2 (reception-payer-kind.js) and «أخرى…» went back to «اختار» unseen; the browser then refused the form on a
// field of a HIDDEN step with no message at all (its check runs before «submit»). Real reception screen (every reception script of
// index.html), real server functions (PGlite), LIVE workspace, signed in as a plain RECEPTION member (rule 9), 1280 + 390:
//   (1) نقابات / نوادي → «أخرى…» + card no + expiry + card photo → service + doctor + «أقرب ميعاد» → «سجّل الحجز» books (one «book»);
//   (2) a step-2 field still empty at «سجّل الحجز» → step 2 opens with an Arabic message (never a silent button);
//   (3) a server refusal shows its message on step 4.
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const PNG=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==','base64');
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const width of [1280,390])for(const mode of ['ok','empty','server']){
  const h=await openBooking(browser,{width,height:width<500?844:900});const {page,errors,calls,rpc,w,today}=h;const M='.rx-modal';
  const appts=async()=>(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).appointments.length,before=await appts();
  const sub=()=>page.locator(`${M} [data-bw-sub]`).textContent(),next=()=>page.locator(`${M} [data-bw-next]`).click();
  await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector(`${M} [data-bw]`);
  const pq=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await pq.click();await pq.fill('تجربه 2');await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
  await page.locator(`${M} [data-rx-src-pick="phone"]`).click();await next();assert.match(await sub(),/الخطوة 2/);
  await page.locator(`${M} label.rpk-opt:has(input[value="union"])`).click();await page.waitForFunction(()=>document.querySelectorAll('.rx-modal [data-rpk-u] option').length>1);
  await page.selectOption(`${M} [data-rpk-u]`,'__other').catch(async()=>{await page.selectOption(`${M} [data-rpk-u]`,{label:'أخرى… (اكتب الاسم)'});});
  await page.fill(`${M} input[name=payer_union_other]`,'نقابة تجربة');await page.fill(`${M} input[name=payer_card_no]`,'12345');await page.fill(`${M} input[name=payer_card_expiry]`,'2030-12-31');
  await page.locator(`${M} [data-rpk-ufile]`).setInputFiles({name:'c.png',mimeType:'image/png',buffer:PNG});await page.waitForFunction(()=>document.querySelector('.rx-modal input[name=payer_card_path]').value);
  await next();assert.match(await sub(),/الخطوة 3/);
  const sq=page.locator(`${M} #rx-svc-q`);await sq.click();await sq.fill('كشف');await page.locator(`${M} #rx-svc-list [role=option]`).first().click();
  await page.locator(`${M} [data-bw-doc]`).first().click();await page.waitForSelector(`${M} [data-bw-slot]`);await page.locator(`${M} [data-bw-slot]:not([data-bw-slot="__custom__"])`).first().click();
  assert.equal(await page.inputValue(`${M} [data-rpk-u]`),'__other','«أخرى…» kept after the service / day refill (the bug)');
  await next();assert.match(await sub(),/الخطوة 4/);
  if(mode==='empty')await page.evaluate(()=>{const u=document.querySelector('.rx-modal [data-rpk-u]');u.value='';});
  if(mode==='server')await page.evaluate(()=>{const o=window.rxRpc;window.rxRpc=(n,a)=>n==='clinic_reception_command'&&a.p_action==='book'?Promise.reject(new Error('الميعاد ده مش متاح')):o(n,a);});
  const n0=calls.length;await page.locator(`${M} button[type=submit]`).click();
  if(mode==='ok'){await page.waitForSelector(M,{state:'detached',timeout:10000});const bk=calls.slice(n0).filter(c=>c.n==='clinic_reception_command'&&c.a.p_action==='book');
   assert.equal(bk.length,1,'one «book»');assert.equal(bk[0].a.p_payload.payer_kind,'union');assert.equal(await appts(),before+1,'booked');}
  if(mode==='empty'){await page.waitForFunction(()=>/الخطوة 2/.test(document.querySelector('.rx-modal [data-bw-sub]').textContent));
   const e=page.locator(`${M} [data-bw-err]`);assert.equal(await e.isVisible(),true,'a visible message');assert.match(await e.textContent(),/النقابة \/ النادي — لازم تختار/);
   assert.equal(calls.slice(n0).filter(c=>c.a&&c.a.p_action==='book').length,0,'nothing sent');assert.equal(await appts(),before);}
  if(mode==='server'){const s=page.locator(`${M} [data-rx-status]`);await page.waitForFunction(()=>/مش متاح/.test(document.querySelector('.rx-modal [data-rx-status]').textContent));
   assert.equal(await s.isVisible(),true,'server refusal shown');assert.match(await sub(),/الخطوة 4/);}
  const ox=await page.evaluate(()=>document.documentElement.scrollWidth-innerWidth);assert(ox<=1,'no horizontal overflow '+width);
  assert.deepEqual(errors,[],'no page errors');await page.close();
 }
 console.log('PASS «سجّل الحجز» with نقابات / نوادي (reception, live @1280/390): «أخرى…» survives the step-3 refill and books once; an empty step-2 field opens step 2 with an Arabic message; a server refusal is shown — never a silent button');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
