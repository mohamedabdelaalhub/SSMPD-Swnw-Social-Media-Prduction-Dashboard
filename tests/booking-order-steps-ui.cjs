// The owner's booking order (2026-12-24) with the switch ON, real screen + real server functions, signed in as RECEPTION (rule 9), at 1440 and 390:
// the 5 steps and what stands in each, a letter booking to the end (same «book» payload names), drafts (step 4 / 5 and an old draft),
// «حجز سريع» in the same order, «تعديل الحجز» without steps, and with the switch OFF (or on for another workspace) the 4 steps of before.
// SHOTS=<dir> writes a screenshot of every step.
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openOrder,M}=require('./helpers/booking-order.cjs');
const SHOTS=process.env.SHOTS,WIDTHS=process.env.WIDTH?[+process.env.WIDTH]:[1440,390];
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 await Promise.all(WIDTHS.map(async width=>{const T=await openOrder(browser,{width,dpr:SHOTS?2:1}),{h,X,page,$}=T,{calls,rpc,w,today}=h;
  const shot=async (n,at)=>{await page.waitForTimeout(80);if(at===0)await $('.bw').evaluate(b=>{b.scrollTop=0;});if(at)await $('.bw').evaluate(b=>{b.scrollTop=b.scrollHeight;});if(SHOTS)await page.screenshot({path:`${SHOTS}/${n}-${width}.png`});};
  const paneOf=n=>page.evaluate(([m,n])=>{let e=document.querySelector(m+' form').elements[n];if(e&&!e.tagName)e=e[0];const p=e&&e.closest('[data-bw-pane]');return p?+p.getAttribute('data-bw-pane'):0;},[M,n]);
  await T.open();await T.onStep(1);assert.match(await $('[data-bw-sub]').textContent(),/الخطوة 1 من 5 — المريض/);
  // ── what stands where
  const want={patient_id:1,x_note:1,payer_kind:2,payer_entity_id:2,payer_mode:2,payer_member_no:2,payer_doc_no:2,payer_valid_until:2,payer_note:2,payer_contract_id:2,payer_coverage_percent:2,payer_union:2,package_id:2,package_visit_no:2,package_sessions:2,source:2,ad_code:2,patient_owner_provider_id:2,source_evidence:2,lead_id:2,referrer_kind:2,
   service_id:3,quantity:3,continuation_of:3,discount_kind:3,discount_percent:3,payer_total:3,payer_claim:3,provider_id:4,x_home:4,x_area:4,performer_mode:4,nurse_admin_id:4,travel_minutes:4,walk_in:4,day:4,starts_at:4,custom_time:4,manual_time:4,duration_choice:4,device_id:4,x_appointment_note:4};
  for(const n in want)assert.equal(await paneOf(n),want[n],'step of '+n);
  assert.deepEqual(await page.evaluate(m=>[...document.querySelector(m+' form').elements].filter(e=>e.name&&!e.closest('[data-bw-pane]')).map(e=>e.name),M),[],'no field outside the steps (rule 11)');
  // ── 1 patient only
  await T.next();await T.onStep(1);await T.set('patient_id',X.p1);await shot('step1-patient');await T.layout();assert.equal(await $('[data-rx-src]').isVisible(),false,'no source on the patient step');await T.next();await T.onStep(2);
  // ── 2 type → entity → source (a dropdown with typed search)
  await shot('step2-type');await T.next();await T.onStep(2);
  await T.kind('جهة تعاقد');await T.entity(X.ins);await T.way('letter');await $('input[name=payer_doc_no]').fill('AP-77');await $('input[name=payer_valid_until]').fill(X.until);
  assert.equal(await $('.rx-src-grid').isVisible(),false,'no source buttons');assert.equal(await $('select[name=source]').isVisible(),true);assert.equal(await $('[data-rx-src] [data-ss-q]').isVisible(),true,'typed search (rule 12)');
  const top=async s=>(await $(s).boundingBox()).y;assert(await top('[data-rpk]')<await top('[data-rx-src]')&&await top('[data-rx-src]')<await top('details.rxd'),'type and entity, then source, then documents');
  await T.next();await T.onStep(2);assert.match(await T.err(),/مصدر الحجز/);await $('[data-rx-src] [data-ss-q]').fill('تليفون');await page.waitForTimeout(80);assert.equal(await T.src(),'phone','typed source');
  await T.layout();await shot('step2-entity',0);await shot('step2-source-documents',1);await T.next();await T.onStep(3);
  // ── 3 service, then the letter's total and share, and what the patient pays
  assert.equal(await $('input[name=payer_total]').isVisible(),true);await T.set('service_id',X.cons);assert(await top('[data-rbp]')<await top('[data-rpk-money]'),'the letter money under the service');
  await T.next();await T.onStep(3);await $('input[name=payer_total]').fill('360');await $('input[name=payer_claim]').fill('400');assert.match(await $('[data-x-merr]').textContent(),/تحمل الجهة أكبر من إجمالي الجواب/);await T.next();await T.onStep(3);
  await $('input[name=payer_claim]').fill('180');assert.match((await $('[data-rpk-xsum]').textContent()).replace(/\s+/g,' '),/إجمالي الجواب360 ج\.م.*المريض يدفع180/);await T.layout();await shot('step3-service',0);await shot('step3-letter-money',1);await T.next();await T.onStep(4);
  // ── 4 doctor, then place, day, time
  await page.waitForTimeout(150);await shot('step4-doctor-time',0);assert(await top('[data-bw-docs]')<await top('[data-bw-place]')&&await top('[data-bw-place]')<await top('[data-bw-days]')&&await top('[data-bw-days]')<await top('[data-bw-slots]'),'doctor, place, day, time');
  await T.set('provider_id',X.provider);await T.set('starts_at',await T.slots());await T.layout();
  await $('[data-bw-home="1"]').click();assert.equal(await $('[data-rxe-home]').isVisible(),true,'home address under the place');await $('[data-bw-home="0"]').click();
  // ── «استكمل لاحقاً» on step 4 → sent as 4, comes back on 4
  await $('[data-bw-later]').click();await page.waitForSelector(M,{state:'detached'});const d1=calls.filter(c=>c.a.p_action==='save').pop().a.p_payload;assert.deepEqual([d1.step,d1.values.bw_step],[4,4]);
  await page.locator('[data-bw-draft-go]').first().waitFor();assert.match(await page.locator('[data-bw-draft]').first().textContent(),/الخطوة 4 من 5 — الطبيب والميعاد/);
  await page.locator('[data-bw-draft-go]').first().click();await page.waitForFunction(m=>/الخطوة 4 من 5/.test((document.querySelector(m+' [data-bw-sub]')||{}).textContent),M);await page.waitForTimeout(400);
  assert.deepEqual([await T.val('service_id'),await T.val('provider_id'),await T.val('payer_total'),await T.val('payer_claim'),await T.src(),await $('[data-x-e]').inputValue(),await $('input[name=payer_mode]:checked').inputValue()],[X.cons,X.provider,'360','180','phone',X.ins,'letter'],'the draft comes back whole');assert.equal(await T.tell(),'','a draft clears nothing');
  if(!(await T.val('starts_at')))await T.set('starts_at',await T.slots());await T.next();await T.onStep(5);
  // ── 5 review; the draft saved here goes as 4 and opens on 5
  const rv=(await $('[data-bw-review]').textContent()).replace(/\s+/g,' ');for(const x of [/جهة تعاقد/,/شركة تأمين تجربة/,/حجز تليفون/,/كشف تجربة/,/د\.سلمى تجربة/,/المريض يدفع 180/])assert.match(rv,x);assert.equal(await $('[data-bw-edit]').count(),4);await shot('step5-review');await T.layout();
  await $('[data-bw-later]').click();await page.waitForSelector(M,{state:'detached'});const d2=calls.filter(c=>c.a.p_action==='save').pop().a.p_payload;assert.deepEqual([d2.step,d2.values.bw_step],[4,5]);
  await page.waitForFunction(()=>/الخطوة 5 من 5/.test((document.querySelector('[data-bw-draft]')||{}).textContent||''));await page.locator('[data-bw-draft-go]').first().click();await page.waitForFunction(m=>/الخطوة 5 من 5/.test((document.querySelector(m+' [data-bw-sub]')||{}).textContent),M);await page.waitForTimeout(400);await T.onStep(5);
  const at=await T.val('starts_at');const b=await T.save();
  assert.equal(b.p_action,'book');const {patient_id,service_id,provider_id,starts_at,source,payer_kind,payer_mode,payer_entity_id,payer_doc_no,payer_total,payer_claim}=b.p_payload;
  assert.deepEqual({patient_id,service_id,provider_id,starts_at,source,payer_kind,payer_mode,payer_entity_id,payer_doc_no,payer_total,payer_claim},{patient_id:X.p1,service_id:X.cons,provider_id:X.provider,starts_at:at,source:'phone',payer_kind:'contract',payer_mode:'letter',payer_entity_id:X.ins,payer_doc_no:'AP-77',payer_total:'360',payer_claim:'180'});
  assert(!Object.keys(b.p_payload).some(k=>/^(bw_|x_|vzp|rof)/.test(k)),'no new name is sent');
  const S=()=>rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const ap=(await S()).appointments.find(a=>a.patient_id===X.p1&&a.payer_mode==='letter');assert.deepEqual([+ap.payer_price,+ap.payer_claim,ap.source],[360,180,'phone']);
  // ── an old draft (4 steps): 4 was the review → opens on 5, 2 → 2; the step in the card too
  await rpc('clinic_reception_booking_draft',{p_workspace:w,p_action:'save',p_payload:{patient_id:X.p2,patient_label:'مسودة قديمة',step:4,values:{patient_id:X.p2,source:'phone',payer_kind:'cash',service_id:X.cons,provider_id:X.provider}}});
  await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));const od=page.locator('[data-bw-draft]').filter({hasText:'مسودة قديمة'});await od.waitFor();assert.match(await od.textContent(),/الخطوة 5 من 5/);await od.locator('[data-bw-draft-go]').click();
  await page.waitForFunction(m=>/الخطوة 5 من 5/.test((document.querySelector(m+' [data-bw-sub]')||{}).textContent),M);await page.waitForTimeout(300);assert.equal(await T.val('service_id'),X.cons);await T.close();
  // ── «حجز سريع»: one screen, the same order, the letter money seen, walk_in
  await T.open();await $('[data-bw-quick]').click();await T.set('patient_id',X.p1);await T.kind('جهة تعاقد');await T.entity(X.ins);await T.way('letter');await $('input[name=payer_doc_no]').fill('AP-78');await $('input[name=payer_valid_until]').fill(X.until);await T.set('service_id',X.cons);
  assert.equal(await $('input[name=payer_total]').isVisible(),true,'the letter total in the quick booking');assert(await top('label:has(select[name=patient_id])')<await top('[data-rpk]')&&await top('[data-rpk]')<await top('[data-rbp]')&&await top('[data-rbp]')<await top('[data-rpk-money]')&&await top('[data-rpk-money]')<await top('[data-bw-docs]'),'quick: patient, type, service, money, doctor');
  assert.equal(await $('[data-rx-src]').isVisible(),false);assert.equal(await T.src(),'walk_in');await $('input[name=payer_total]').fill('300');await $('input[name=payer_claim]').fill('100');await T.set('provider_id',X.provider);await T.layout();await shot('quick');
  const q=await T.save();assert.deepEqual([q.p_action,q.p_payload.source,q.p_payload.payer_total,q.p_payload.payer_claim],['walk_in','walk_in','300','100']);
  // ── «تعديل الحجز»: the same order under each other, nothing cleared by the filling
  const edit=async id=>{const c=page.locator(`[data-tl-card="${id}"]`);await page.locator(`[data-tl-open="${id}"]`).waitFor({state:'attached'});if(await c.isHidden())await page.locator(`[data-tl-open="${id}"]`).click();const d=c.locator('details.rx-tl-more');if(!(await d.evaluate(x=>x.open)))await c.locator('.rx-tl-more summary').click();await c.locator('[data-rx-action="reschedule"]').first().click();await page.waitForSelector(M+' [data-bw]');await page.waitForTimeout(500);};
  await edit(ap.id);assert.equal(await $('.bw-steps').isVisible(),false);assert.equal(await $('[data-bw-next]').isVisible(),false);assert.equal(await $('[data-bw-later]').isVisible(),false);assert.equal(await $('[data-bw-quick]').count(),0);for(const n of [1,2,3,4])assert.equal(await $(`[data-bw-pane="${n}"]`).isVisible(),true);
  assert.deepEqual([await T.val('service_id'),await T.val('provider_id'),await T.src(),await $('[data-x-e]').inputValue(),await T.val('payer_total'),await T.val('payer_claim'),await T.tell()],[X.cons,X.provider,'phone',X.ins,'360','180',''],'an old booking is filled in, nothing cleared');await T.layout();await shot('edit');
  await T.entity(X.ins2);assert.match(await T.tell(),/اتشالت خدمة «كشف تجربة».*الجهة بقت «شركة تانية تجربة» بدل «شركة تأمين تجربة»/);assert.equal(await T.val('service_id'),'');assert.equal(await T.val('payer_total'),'');await shot('edit-cleared');
  await $('[data-bw-back]').click();await page.waitForSelector(M,{state:'detached'});
  await edit(ap.id);await T.set('starts_at',await T.slots());const r=await T.save();assert.equal(r.p_action,'reschedule');assert.deepEqual([r.p_payload.payer_total,r.p_payload.payer_claim,r.p_payload.payer_mode,r.p_payload.source],['360','180','letter','phone']);
  // ── switch off / on for another workspace only → the four steps of before; on for this one → five
  for(const [f,n] of [[undefined,4],[false,4],[['other'],4],[[w],5]]){await page.evaluate(f=>{window.SSMPD_CONFIG={flags:{bookingOrderSteps:f}};},f);const b=page.locator('[data-rx-action="book"]').first();await b.click();await page.waitForSelector(M+' [data-bw]');assert.equal(await $('.bw-st').count(),n,'switch '+JSON.stringify(f));assert.equal(await page.locator('.bw-five').count(),n===5?1:0);
   if(n===4){assert.equal(await $('[data-rpk-money]').count(),0);assert.equal(await paneOf('source'),1);assert.equal(await $('.rx-src-grid').isVisible(),true);}await T.close();}
  assert.deepEqual(h.errors,[]);await page.close();}));
 console.log('PASS booking order ('+WIDTHS.join(' + ')+'): 5 steps, every field in its step, letter booking with the same payload names, drafts 4/5 + old draft, quick booking, edit without steps, switch off = 4 steps');
}finally{await browser.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
