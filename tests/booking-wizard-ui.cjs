// «حجز موعد» بخطوات + «استكمل لاحقاً» / «حجوزات مش مكتملة» (owner 2026-12-06 «تمام للكل — طبق بالترتيب»; mockup
// docs/ui-references/mockups/booking-wizard.html). Real reception screen with EVERY reception script/stylesheet of index.html, real server
// functions (PGlite) in a LIVE workspace, signed in as a RECEPTION member (rule 9). Every new button is clicked:
//   progress bar / «التالي» (+ Enter) / «السابق» / back arrow → (far right) / ✕ / «حجز سريع» / «استكمل لاحقاً» / «كمّل» / مسح مسودة /
//   «تعديل» on the review / time chips / «سجّل الحجز» / «احجز دلوقتي»; type-to-search in the patient and service lists (rule 12);
//   every field still in the form (rule 11); same clinic_reception_command book / walk_in; a member without «book» sees no drafts.
// SHOTS=1 writes docs/ui-references/mockups/booking-wizard-built-*.png (1280 + 390, scale 2).
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=!!process.env.SHOTS,DIR='docs/ui-references/mockups/booking-wizard-built-';
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const width of [1280,390]){const mobile=width<500;
  let asked=0;const badDialogs=[];const seed=async({cmd,snap})=>{const service=snap.services.find(x=>x.code==='CONSULT').id;const t=(await cmd('template',{code:'UI-PKG',name:'باكج جلستين تجريبي',price:500,visits:2,validity_days:90,terms:'جل مشمول لكل زيارة',lines:[1,2].map(visit_no=>({visit_no,service_id:service,quantity:1}))})).id;await cmd('package_sell',{patient_id:snap.patients[1].id,template_id:t});};
  const h=await openBooking(browser,{width,height:mobile?844:900,dpr:SHOTS?2:1,capacity:{booked:9,capacity:12},seed,onDialog:d=>{if(/تمسح مسودة حجز/.test(d.message())){asked++;return d.accept();}badDialogs.push(d.message());return d.dismiss();}});const {page,errors,calls,rpc,w,today}=h;
  const shot=async n=>{if(SHOTS)await page.screenshot({path:DIR+n+'-'+(mobile?'mobile':'desktop')+'.png',fullPage:false});};
  const M='.rx-modal',pane=n=>page.locator(`${M} [data-bw-pane="${n}"]`),onStep=async n=>{for(const k of [1,2,3,4])assert.equal(await pane(k).isVisible(),k===n,`step ${n} shown alone (pane ${k})`);};
  const next=()=>page.locator(`${M} [data-bw-next]`).click(),prev=()=>page.locator(`${M} [data-bw-prev]`).click();
  const appts=async()=>(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).appointments.length;
  await page.locator('[data-rx-section="appointments"]').click();const book=page.locator('[data-rx-action="book"]').first();await book.waitFor();
  assert.equal(await page.locator('[data-bw-drafts]').count(),0,'no drafts card while there are no drafts');
  const before=await appts();
  // ── step 1 ─────────────────────────────────────────────────────────────
  await book.click();await page.waitForSelector(`${M} [data-bw]`);await onStep(1);
  const hb=await page.locator(`${M} .modal-head`).boundingBox(),bb=await page.locator(`${M} [data-bw-back]`).boundingBox(),xb=await page.locator(`${M} .modal-close`).boundingBox();
  assert(bb.x+bb.width>hb.x+hb.width-60,'back arrow at the far right');assert(xb.x<hb.x+60,'✕ at the far left');
  assert.equal(await page.locator(`${M} [data-bw-prev]`).isVisible(),false,'no «السابق» on step 1');assert.equal(await page.locator(`${M} button[type=submit]`).isVisible(),false,'no save before the review');
  assert.equal(await page.locator(`${M} [data-bw-later]`).isVisible(),true,'«استكمل لاحقاً» for a booking member');
  const outside=await page.evaluate(()=>[...document.querySelector('.rx-modal form').elements].filter(e=>e.name&&!e.closest('[data-bw-pane]')).map(e=>e.name));assert.deepEqual(outside,[],'every field is inside a step (rule 11)');
  for(const n of ['patient_id','source','source_evidence','lead_id','referrer_kind','payer_kind','package_id','package_visit_no','discount_kind','x_home','service_id','provider_id','walk_in','day','starts_at','duration_choice','device_id','manual_time','x_appointment_note'])
   assert.equal(await page.locator(`${M} [name="${n}"]`).count()>0,true,'field kept: '+n);
  {const nb=page.locator(`${M} [data-bw-note]`);assert.equal(await nb.isVisible(),true,'«+ ملاحظة دائمة للمريض» one line');assert.equal(await page.locator(`${M} textarea[name=x_note]`).isVisible(),false,'note folded');
   await nb.click();assert.equal(await page.locator(`${M} textarea[name=x_note]`).isVisible(),true,'note opens');}
  await next();await onStep(1);// nothing chosen → stays
  const pq=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await pq.click();await pq.fill('تجربه 2');// typed search ignores ة/ه (rule 12)
  await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
  const pid=await page.inputValue(`${M} select[name=patient_id]`);assert(pid,'patient chosen by typing');
  await next();await onStep(1);assert.match(await page.locator(`${M} [data-bw-err]`).textContent(),/مصدر الحجز/,'source required before «التالي»');
  assert.equal(await page.locator(`${M} [data-rx-src]`).evaluate(e=>e.classList.contains('is-bad')),true);await shot('error');
  await page.locator(`${M} [data-rx-src-pick="phone"]`).click();await shot('step1');
  await page.locator(`${M} select[name=source_evidence]`).focus();await page.keyboard.press('Enter');await onStep(2);// Enter = التالي
  // ── step 2 ─────────────────────────────────────────────────────────────
  assert.match(await page.locator(`${M} [data-bw-sub]`).textContent(),/الخطوة 2 من 4/);
  await prev();await onStep(1);assert.equal(await page.inputValue(`${M} select[name=patient_id]`),pid,'«السابق» keeps the data');assert.equal(await page.inputValue(`${M} select[name=source]`),'phone');
  await page.locator(`${M} [data-bw-go="2"]`).click();await onStep(2);// progress bar
  {const c0=page.locator(`${M} [data-bw-home="0"]`),c1=page.locator(`${M} [data-bw-home="1"]`);assert.equal(await c0.getAttribute('aria-checked'),'true','«في المركز» by default');
   assert.equal(await page.locator(`${M} label:has(> input[name=x_home])`).isVisible(),false,'the old switch is replaced by the cards');
   const top=async s=>(await page.locator(s).boundingBox()).y;assert(await top(`${M} [data-bw-place]`)<await top(`${M} [data-rpk]`),'«مكان الخدمة» above «مين بيدفع؟»');
   await c1.click();assert.equal(await page.locator(`${M} input[name=x_home]`).isChecked(),true,'cards drive x_home');assert.equal(await page.locator(`${M} [data-rxe-home]`).isVisible(),true,'home sub-fields under the cards');
   await c0.click();assert.equal(await page.locator(`${M} input[name=x_home]`).isChecked(),false);assert.equal(await page.locator(`${M} [data-rxe-home]`).isVisible(),false);
   const db=page.locator(`${M} [data-bw-docbtn]`);assert.equal(await db.textContent(),'اختار ملف');await db.click();assert.equal(await page.locator(`${M} details.rxd`).evaluate(d=>d.open),true,'documents row opens');await db.click();}
  await next();await onStep(2);// no payment type → stays
  // the missing field by its own name, under its own choices and in sight (screen check 2026-12-31: «كاشالمريض بيدفع — …» at 1,499 px of a 900 px window)
  {const e=page.locator(`${M} [data-bw-err]`);assert.match(await e.textContent(),/^طريقة الدفع — لازم تختار/);const at=await e.evaluate(el=>{const r=el.getBoundingClientRect(),h=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);return {seen:!!h&&el.contains(h),under:!!el.previousElementSibling.querySelector('input[name=payer_kind]')};});assert.deepEqual(at,{seen:true,under:true});}
  assert.equal(await page.locator(`${M} [data-rpk] .rpk-opt`).count(),4,'«باكج» is the 4th tile');assert.equal(await page.locator(`${M} select[name=package_id]`).isVisible(),false,'package fields behind the tile');
  await page.locator(`${M} label.rpk-opt:has(input[value="cash"])`).click();await shot('step2');
  // «استكمل لاحقاً» → toast, modal closed, nothing booked, the draft listed for the whole reception
  await page.locator(`${M} [data-bw-later]`).click();await page.waitForSelector(M,{state:'detached'});
  const saved=calls.filter(c=>c.n==='clinic_reception_booking_draft'&&c.a.p_action==='save');assert.equal(saved.length,1);assert.equal(saved[0].a.p_payload.step,2);assert.equal(saved[0].a.p_payload.values.payer_kind,'cash');assert.equal(saved[0].a.p_payload.patient_id,pid);
  assert.equal(await appts(),before,'a draft books nothing');
  {const t=page.locator('.bw-toast');if(await t.count()){assert.match(await t.textContent(),/اتحفظت مسودة الحجز/);await t.locator('[data-bw-toast-x]').click();assert.equal(await t.count(),0,'toast ✕');}}
  await page.waitForSelector('[data-bw-drafts] [data-bw-draft]');const card=page.locator('[data-bw-drafts]');
  assert.match(await card.textContent(),/حجوزات مش مكتملة/);assert.match(await card.textContent(),/الخطوة 2 من 4/);assert.match(await card.textContent(),/نهى \(استقبال\)/);assert.match(await card.textContent(),/مش بتحجز الميعاد/);
  await card.scrollIntoViewIfNeeded();await shot('drafts');
  // «كمّل» → same step, same values
  await card.locator('[data-bw-draft-go]').first().click();await page.waitForSelector(`${M} [data-bw]`);await page.waitForFunction(()=>{const s=document.querySelector('.rx-modal [data-bw-sub]');return s&&/الخطوة 2/.test(s.textContent);});
  await onStep(2);assert.equal(await page.inputValue(`${M} select[name=patient_id]`),pid);assert.equal(await page.locator(`${M} input[name=payer_kind][value=cash]`).isChecked(),true);assert.equal(await page.inputValue(`${M} select[name=source]`),'phone');
  await next();await onStep(3);
  // ── step 3 ─────────────────────────────────────────────────────────────
  const sq=page.locator(`${M} #rx-svc-q`);await sq.click();await sq.fill('كشف');const so=page.locator(`${M} #rx-svc-list [role=option]`).first();await so.waitFor();await so.click();
  assert(await page.inputValue(`${M} select[name=service_id]`),'service chosen by typing');
  assert.equal(await page.locator(`${M} [data-mp-booking] svg`).count(),1,'«اختر كذا خدمة» = quiet text button with an icon');
  const prov=page.locator(`${M} select[name=provider_id]`);{const dc=page.locator(`${M} [data-bw-doc]`);assert(await dc.count()>=1,'doctors as cards');await dc.first().click();assert.equal(await prov.inputValue(),await dc.first().getAttribute('data-bw-doc'),'card picks the doctor');assert.equal(await dc.first().getAttribute('aria-checked'),'true');}
  {const days=page.locator(`${M} [data-bw-day]`);assert.equal(await days.count(),7,'7 day chips');assert.equal(await page.locator(`${M} [data-bw-day].today.on`).count(),1,'today marked + chosen');
   assert.match(await page.locator(`${M} [data-bw-day].today`).textContent(),/النهارده/);assert.match(await page.locator(`${M} [data-bw-days]`).textContent(),/سبت.*جمعة/);
   const tom=new Date(Date.parse(today+'T00:00:00Z')+864e5).toISOString().slice(0,10),tc=page.locator(`${M} [data-bw-day="${tom}"]`);
   assert.equal(await page.locator(`${M} input[name=day]`).isVisible(),false,'date field behind «تاريخ تاني…»');
   if(await tc.count()){await tc.click();assert.equal(await page.inputValue(`${M} input[name=day]`),tom,'day chip sets the date');assert.equal(await tc.getAttribute('aria-pressed'),'true');await page.locator(`${M} [data-bw-day="${today}"]`).click();assert.equal(await page.inputValue(`${M} input[name=day]`),today);}
   await page.locator(`${M} [data-bw-day-free]`).click();assert.equal(await page.locator(`${M} input[name=day]`).isVisible(),true,'«تاريخ تاني…» opens the date field');
   await page.fill(`${M} input[name=day]`,tom);assert.equal(await page.locator(`${M} [data-bw-day="${tom}"].on`).count(),1,'typed date → its week, chosen');await page.fill(`${M} input[name=day]`,today);
   await page.locator(`${M} [data-bw-day-free]`).click();assert.equal(await page.locator(`${M} input[name=day]`).isVisible(),false);
   await page.waitForSelector(`${M} [data-bw-capbar]:not([hidden])`);assert.match(await page.locator(`${M} [data-bw-capbar]`).textContent(),/9 من 12/,'doctor day load as a bar');}
  await page.waitForSelector(`${M} [data-bw-slot]`);const chip=page.locator(`${M} [data-bw-slot]:not([data-bw-slot="__custom__"])`).nth(1);const cv=await chip.getAttribute('data-bw-slot');await chip.click();
  assert.equal(await page.inputValue(`${M} select[name=starts_at]`),cv,'time chip sets the time');assert.equal(await page.locator(`${M} [data-bw-slot="${cv}"]`).getAttribute('aria-pressed'),'true','the chosen chip (found by its value — the chip row is re-drawn on change)');
  assert.match(await page.locator(`${M} [data-bw-sum]`).textContent(),/حجز تليفون/,'summary grows');await page.locator(`${M} [data-bw]`).evaluate(b=>b.scrollTop=0);await shot('step3');
  await page.locator(`${M} [data-bw-go="1"]`).click();await onStep(1);await page.locator(`${M} [data-bw-go="3"]`).click();await onStep(3);
  await next();await onStep(4);
  // ── step 4: review, «تعديل», «سجّل الحجز» ─────────────────────────────
  const rv=await pane(4).textContent();assert.match(rv,/حجز تليفون/);assert.match(rv,/كاش/);assert.match(rv,/تجربة 2/,'review: patient');assert.match(rv,/كشف/,'review: service');assert.doesNotMatch(rv,/فيزيتا شامل/,'review skips hidden choices');assert.equal(await page.locator(`${M} button[type=submit]`).textContent(),'سجّل الحجز');await shot('step4');
  await page.locator(`${M} [data-bw-edit="2"]`).click();await onStep(2);
  assert.equal(await page.locator(`${M} [data-bw-disc]`).isVisible(),true,"discount chips row");{const ch=page.locator(`${M} [data-bw-disc-v]`);assert.equal(await ch.first().textContent(),'مفيش خصم');assert.equal(await ch.first().getAttribute('aria-checked'),'true');
   await page.locator(`${M} [data-bw-disc-v="vezeeta"]`).click();assert.equal(await page.locator(`${M} [data-rbd-on]`).isChecked(),true,'chip turns the discount on');assert.equal(await page.locator(`${M} input[name=discount_kind][value=vezeeta]`).isChecked(),true);
   await shot('discount');await ch.first().click();assert.equal(await page.locator(`${M} [data-rbd-on]`).isChecked(),false,'«مفيش خصم» turns it off');}await page.locator(`${M} [data-bw-go="4"]`).click();await onStep(4);
  const n0=calls.length;await page.locator(`${M} button[type=submit]`).click();await page.waitForSelector(M,{state:'detached',timeout:8000}).catch(async e=>{console.log('STATUS',await page.locator(`${M} [data-rx-status]`).textContent(),await page.locator(`${M} [data-bw-err]`).textContent(),await page.evaluate(()=>{const f=document.querySelector('.rx-modal form');return [...f.elements].filter(x=>x.willValidate&&!x.checkValidity()).map(x=>x.name+'|'+x.id+':'+x.validationMessage+' pane='+(x.closest('[data-bw-pane]')||{}).getAttribute?.('data-bw-pane')).join(' ; ')+' sub='+document.querySelector('.rx-modal [data-bw-sub]').textContent;}));throw e;});
  const bk=calls.slice(n0).find(c=>c.n==='clinic_reception_command'&&c.a.p_action==='book');assert(bk,'same «book» command');assert.equal(bk.a.p_payload.patient_id,pid);assert.equal(bk.a.p_payload.source,'phone');assert.equal(bk.a.p_payload.payer_kind,'cash');assert.equal(bk.a.p_payload.starts_at,cv);
  assert.equal(await appts(),before+1,'booked once');
  await page.waitForFunction(()=>!document.querySelector('[data-bw-drafts]'),null,{timeout:6000});assert.equal((await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).appointments.length,before+1);
  assert.equal(calls.some(c=>c.n==='clinic_reception_booking_draft'&&c.a.p_action==='delete'),true,'the draft is removed after the booking');
  // ── «حجز سريع» → walk_in, source «حضور مباشر» ───────────────────────────
  await book.click();await page.waitForSelector(`${M} [data-bw]`);await page.locator(`${M} [data-bw-quick]`).click();
  assert.equal(await page.locator(`${M} [data-bw-quick-note]`).isVisible(),true);assert.equal(await page.locator(`${M} button[type=submit]`).textContent(),'احجز دلوقتي');
  assert.equal(await page.locator(`${M} [data-rx-src]`).isVisible(),false,'only the quick fields');
  const qq=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await qq.click();await qq.fill('تجربة 1');await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
  await page.locator(`${M} label.rpk-opt:has(input[value="cash"])`).click();/* right after picking the patient: one click is enough */assert.equal(await page.locator(`${M} .modal-close`).isVisible(),true,'✕ in quick mode too');assert.equal(await page.locator(`${M} input[name=payer_kind][value=cash]`).isChecked(),true);const sq2=page.locator(`${M} #rx-svc-q`);await sq2.click();await sq2.fill('كشف');await page.locator(`${M} #rx-svc-list [role=option]`).first().click();
  if(!(await prov.inputValue()))await page.locator(`${M} [data-bw-doc]`).first().click();
  await shot('quick');const n1=calls.length;await page.locator(`${M} button[type=submit]`).click();await page.waitForSelector(M,{state:'detached',timeout:8000}).catch(async e=>{console.log('STATUS',await page.locator(`${M} [data-rx-status]`).textContent(),await page.locator(`${M} [data-bw-err]`).textContent(),await page.evaluate(()=>{const f=document.querySelector('.rx-modal form');return [...f.elements].filter(x=>x.willValidate&&!x.checkValidity()).map(x=>x.name+'|'+x.id+':'+x.validationMessage+' pane='+(x.closest('[data-bw-pane]')||{}).getAttribute?.('data-bw-pane')).join(' ; ')+' sub='+document.querySelector('.rx-modal [data-bw-sub]').textContent;}));throw e;});
  const wk=calls.slice(n1).find(c=>c.n==='clinic_reception_command'&&c.a.p_action==='walk_in');assert(wk,'quick booking = walk_in');assert.equal(wk.a.p_payload.source,'walk_in');
  // ── «باكج» tile = the package fields that exist today; the package is the payment (today's rule: payment type disabled, not sent);
  //    كاش / تأمين / نقابة in ONE click leaves package mode; the package's visit fills the service in step 3 ──
  await book.click();await page.waitForSelector(`${M} [data-bw]`);
  {const pq2=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await pq2.click();await pq2.fill('تجربة 2');await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
   await page.locator(`${M} [data-rx-src-pick="phone"]`).click();await next();await onStep(2);
   const tile=page.locator(`${M} [data-bw-pkg]`);await tile.click();assert.equal(await tile.getAttribute('aria-pressed'),'true');
   assert.equal(await page.locator(`${M} select[name=package_id]`).isVisible(),true);assert.match(await page.locator(`${M} [data-bw-pkg-note]`).textContent(),/الباكج هو طريقة الدفع/);
   await next();await onStep(2);assert.match(await page.locator(`${M} [data-bw-err]`).textContent()+await page.locator(`${M} select[name=package_id]`).evaluate(e=>e.validationMessage),/./,'package mode needs a package');
   const pv=await page.locator(`${M} select[name=package_id] option`).nth(1).getAttribute('value');await page.selectOption(`${M} select[name=package_id]`,pv);
   const svcId=await page.inputValue(`${M} select[name=service_id]`);assert(svcId,'the package fills the service (existing package module)');
   assert.equal(await page.locator(`${M} input[name=payer_kind][value=cash]`).isDisabled(),true,'package = payment (today): payment type not used');
   assert.equal(await tile.isVisible(),true,'tile stays visible with a package');await shot('package');
   // one click on كاش leaves package mode and picks كاش
   /* force: Playwright will not click a label whose radio is disabled (today's package rule); a person can — the real pointer events still run */
   await page.locator(`${M} label.rpk-opt:has(input[value="cash"])`).click({force:true});assert.equal(await page.locator(`${M} input[name=payer_kind][value=cash]`).isChecked(),true,'كاش in one click');
   assert.equal(await page.inputValue(`${M} select[name=package_id]`),'','package cleared');assert.equal(await tile.getAttribute('aria-pressed'),'false');assert.equal(await page.locator(`${M} select[name=package_id]`).isVisible(),false);
   // back to the package, then step 3: service prefilled
   await tile.click();await page.selectOption(`${M} select[name=package_id]`,pv);await next();await onStep(3);
   assert.equal(await page.inputValue(`${M} select[name=service_id]`),svcId,'service prefilled in step 3');
   await page.locator(`${M} .modal-close`).click();await page.waitForSelector(M,{state:'detached'});}
  // ── ✕ / back arrow close; a draft deleted with ✕ (confirm) ──────────────
  await book.click();await page.waitForSelector(`${M} [data-bw]`);await page.locator(`${M} [data-bw-back]`).click();await page.waitForSelector(M,{state:'detached'});
  await book.click();await page.waitForSelector(`${M} [data-bw]`);await page.locator(`${M} .modal-close`).click();await page.waitForSelector(M,{state:'detached'});
  await book.click();await page.waitForSelector(`${M} [data-bw]`);await page.locator(`${M} [data-bw-later]`).click();await page.waitForSelector(M,{state:'detached'});
  if(SHOTS){await page.waitForSelector('.bw-toast, .ssmpd-toast, [role=status]');await shot('later-toast');}
  await page.waitForSelector('[data-bw-drafts] [data-bw-draft-x]');
  await page.locator('[data-bw-drafts] [data-bw-draft-x]').first().click();await page.waitForFunction(()=>!document.querySelector('[data-bw-drafts]'),null,{timeout:6000});assert.equal(asked,1,'delete asks first');assert.deepEqual(badDialogs,[]);
  if(!mobile){/* layout: no sideways scroll */}
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),true,'no page overflow @'+width);
  assert.deepEqual(errors,[],'no page errors @'+width);await page.close();await h.db.close();
 }
 // a member WITHOUT «book» sees no drafts (the server refuses them) — rule 9
 {const h=await openBooking(browser,{capabilities:['view','execute','collect'],seed:async({rpc,w})=>{await rpc('clinic_reception_booking_draft',{p_workspace:w,p_action:'save',p_payload:{patient_label:'من المدير',step:1,values:{}}}).catch(()=>{});}});
  const {page,errors}=h;await page.locator('[data-rx-section="appointments"]').click().catch(()=>{});await page.waitForTimeout(600);
  assert.equal(await page.locator('[data-bw-drafts]').count(),0,'no drafts card without «book»');assert.deepEqual(errors,[]);await page.close();await h.db.close();}
 console.log('PASS booking wizard (reception, live @1280/390): 4 steps with every field placed, progress bar, «التالي»/Enter/«السابق»/back → /✕, per-step validation (patient, source, payment), typed patient/service search, day chips + doctor day-load bar + «تاريخ تاني…», time chips, «باكج» tile (the existing package fields; the package is the payment as before; كاش/تأمين/نقابة leaves it in one click; service prefilled), «مكان الخدمة» cards, discount chips, documents row, doctor cards, one-line permanent note, growing summary, review with «تعديل», same book / walk_in command, «حجز سريع», «استكمل لاحقاً» → «حجوزات مش مكتملة» (who started it, step N of 4, «كمّل» restores the step and values, ✕ deletes), draft removed after the booking, hidden without «book».');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
