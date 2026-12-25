// «حجز موعد»: step 1 (المريض) must not show the service row when «خدمة خارجية» is on. The external box carries a hidden note of the same class
// as the booking's own guide note, and the wizard took it for that note, so the whole service row moved into step 1. It happened only where
// clinic_reception_external_enabled() answers true (the live system); the other wizard tests never turn it on. Real booking window, reception
// member, 1280 and 390: new booking, choosing the patient (this is what moved it), «حجز سريع», the trial guide note, and editing a booking (no wizard, no external box).
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const width of [1280,390]){const h=await openBooking(browser,{width,height:width<500?844:900}),{page,errors,cmd,snap,provider,as}=h,M='.rx-modal',$=s=>page.locator(`${M} ${s}`);
  await page.evaluate(()=>{window.SSMPDDb.receptionExternalEnabled=()=>Promise.resolve(true);});
  const paneOf=s=>page.evaluate(q=>{const e=document.querySelector('.rx-modal form').querySelector(q),p=e&&e.closest('[data-bw-pane]');return p&&p.getAttribute('data-bw-pane');},s);
  const check=async when=>{for(const s of ['[name=service_id]','#rx-svc-q','[data-rx-external]','[data-rx-external-note]','[name=provider_id]'])assert.equal(await paneOf(s),'3',`${when}: ${s} belongs to step 3 @${width}`);
   assert.equal(await paneOf('[name=patient_id]'),'1',when+': the patient stays in step 1');};
  const open=async()=>{await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector(`${M} [data-bw]`);await page.waitForSelector(`${M} [data-rx-external]`,{state:'attached'});await page.waitForTimeout(150);};
  await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').first().waitFor();
  // new booking
  await open();await check('new booking');
  assert.equal(await $('#rx-svc-q').isVisible(),false,'step 1 has no service search');
  // «خدمة خارجية» still works, in step 3
  await $('[data-bw-go="1"]').click();const id=snap.patients[0].id;await $('select[name=patient_id]').evaluate((s,v)=>{s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},id);
  await page.waitForTimeout(300);await check('patient chosen');assert.equal(await $('#rx-svc-q').isVisible(),false,'step 1 still has no service search after choosing the patient');
  await $('[data-rx-src-pick="phone"]').click();await $('[data-bw-next]').click();await $('label.rpk-opt:has(input[value="cash"])').click();await $('[data-bw-next]').click();
  assert.equal(await $('#rx-svc-q').isVisible(),true,'the service search is in step 3');await $('#rx-svc-q').click();await $('#rx-svc-q').fill('كشف');await $('#rx-svc-list [role=option]').first().click();
  await $('[name=external_service]').check();await $('[name=external_extra]').fill('250');assert.equal(await $('[data-rx-external-note]').isVisible(),true,'the external note shows beside its amount');await check('external chosen');
  await $('.modal-close').click();await page.waitForSelector(M,{state:'detached'});
  // «حجز سريع» on and off again
  await open();await $('[data-bw-quick]').click();await check('quick booking');for(const s of ['select[name=patient_id]','#rx-svc-q'])assert.equal(await page.locator(`${M} label:has(${s}), ${M} .rx-combo-field:has(${s})`).first().isVisible(),true,'quick shows '+s);
  await $('[data-bw-quick]').click();await check('back from quick');assert.equal(await $('#rx-svc-q').isVisible(),false,'step 1 again without the service');
  await $('.modal-close').click();await page.waitForSelector(M,{state:'detached'});
  // editing a booking: one plain window, no steps and no external box
  await as(1);const a=await cmd('book',{patient_id:id,provider_id:provider,service_id:snap.services.find(x=>x.code==='CONSULT').id,starts_at:h.at('23:00'),payer_kind:'cash',source:'phone'});await as(3);
  await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForTimeout(500);{const t=page.locator('[data-rx-section="appointments"]');if(await t.count())await t.first().click();}
  await page.waitForSelector(`[data-rx-action="reschedule"][data-id="${a.id}"]`,{state:'attached'});await page.evaluate(i=>document.querySelector(`[data-rx-action="reschedule"][data-id="${i}"]`).click(),a.id);
  await page.waitForSelector(`${M} .rx-card`);await page.waitForTimeout(200);assert.equal(await page.locator(`${M} [data-bw], ${M} [data-rx-external]`).count(),0,'editing: no wizard, no external box');
  assert.equal(await $('.rx-combo-field').isVisible(),true);assert.equal(await $('.rx-c-svc').evaluate(e=>/إيه الخدمة/.test(e.closest('.rx-card').textContent)),true,'editing: the service in its own card');
  await $('.modal-close').click();await page.waitForSelector(M,{state:'detached'});
  // a trial workspace: the booking's own guide note still opens step 1, alone
  await page.evaluate(()=>{const o=window.SSMPDDb.receptionSnapshot;window.SSMPDDb.receptionSnapshot=(...x)=>o(...x).then(r=>({...r,workspace:{...r.workspace,mode:'trial'}}));return SSMPDReception.render(document.querySelector('#root'));});
  await page.waitForTimeout(500);{const g=page.locator('[data-guide-skip]');if(await g.count())await g.click();const t=page.locator('[data-rx-section="appointments"]');if(await t.count())await t.first().click();}
  await open();await check('trial');
  await $('select[name=patient_id]').evaluate((s,v)=>{s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},id);await page.waitForTimeout(300);await check('trial, patient chosen');
  assert.match(await $('[data-bw-pane="1"] > .rx-guide-tip').first().textContent(),/حجز تجربة فقط/,'the guide note is in step 1');
  assert.deepEqual(errors,[]);await page.close();await h.db.close();}
 console.log('PASS booking wizard with «خدمة خارجية» on (1280 / 390): the service row stays in step 3 for a new booking, after choosing the patient and in «حجز سريع»; the trial note opens step 1; editing has no wizard.');
}finally{await browser.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
