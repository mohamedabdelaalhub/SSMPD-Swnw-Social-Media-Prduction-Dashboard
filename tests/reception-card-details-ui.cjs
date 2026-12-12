// ci:fast
// Owner 2026-12-10 «مش لاقي التفاصيل» (after #1367): his «تشغيل اليوم» card is the RECEPTION timeline card (reception-workspace.js —
// «ملف المريض / تحصيل / المزيد ⋯» from reception-card-top.js), not the day-board card that got the link. This test opens the REAL reception
// screen (every reception script + stylesheet of index.html, server functions on PGlite, live workspace, signed in as RECEPTION) with a
// Masa booking whose visit is finished and a booked one, and checks: «تفاصيل» is on BOTH cards (not hidden in «المزيد»), it opens the
// window with the real clinic_reception_booking_details answer, «طلب إصلاح» on the finished visit, «تعديل» on the booked one opens the
// card's own «تعديل الحجز», ✕ closes (rule 10). Covers assets/js/reception/reception-workspace.js and assets/js/today/today-booking-details.js.
// One fixed «today» (12:00 Cairo, tests/helpers/fixed-day.cjs) in node — so PGlite's now() and the harness's bookings — and in the page:
// on the real clock just after midnight Cairo the click on the booked card timed out (main, 2026-12-10 22:05 UTC run, issue #1373).
const day=require('./helpers/fixed-day.cjs');
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(x=>x.endsWith(n)),'utf8');
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']}),pinned={newPage:async o=>{const p=await browser.newPage(o);await day.pinPage(p);return p;}};try{
 for(const width of [1280,390]){let done,booked;
  const seed=async({db,cmd,at,snap})=>{
   await db.exec('reset role');
   await db.exec(`create or replace function public.money_scope() returns text language sql stable security definer set search_path=pg_catalog,public as $$
     select case when public.my_admin_id() is null then 'none' when public.has_role('super_admin') or public.has_role('general_manager') then 'all' when public.has_role('reception') then 'reception' else 'none' end $$`);
   await db.exec(`alter table clinic_reception.payments add column if not exists receipt_no text`);
   await db.exec(mig('_reception_booking_details.sql'));
   const svc=snap.services[0].id,prov=snap.providers[0].id,pt=snap.patients[0].id;
   await db.exec('set role authenticated');
   done=(await cmd('book',{patient_id:pt,provider_id:prov,service_id:svc,starts_at:at('09:00'),source:'phone'})).id;
   booked=(await cmd('book',{patient_id:snap.patients[1].id,provider_id:prov,service_id:svc,starts_at:at('11:00'),source:'whatsapp'})).id;
   await db.exec('reset role');
   await db.query(`update clinic_reception.appointments set status='completed',arrived_at=now(),source='masa' where id=$1`,[done]);
   await db.query(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_by,status) select workspace_id,id,patient_id,created_by,'completed' from clinic_reception.appointments where id=$1`,[done]);
  };
  const h=await openBooking(pinned,{width,height:width<500?844:900,seed});const {page,errors,calls}=h;
  done=done&&done;assert.ok(done&&booked,'seeded');
  await page.addScriptTag({url:'/assets/js/today/today-booking-details.js'});
  await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-rx-section]');
  await page.locator('[data-rx-section="appointments"]').click();
  for(const [id,finished] of [[done,true],[booked,false]]){
   await page.locator(`[data-tl-open="${id}"]`).click();
   const card=page.locator(`[data-tl-card="${id}"]`);await card.waitFor();
   const link=card.locator('[data-rx-action="booking-details"]');
   assert.equal(await link.count(),1,`«تفاصيل» on the ${finished?'finished Masa':'booked'} reception card @${width}`);
   assert(await link.isVisible(),'visible, not inside «المزيد»');assert.equal(await card.locator('details [data-rx-action="booking-details"]').count(),0);
   // Owner 2026-12-11 «خلي زرار تفاصيل … جنب زرار تحصيل على اليمين بنفس الشكل»: in the button row, right after the first front
   // button («تحصيل» on the visit), with the front buttons' look; no longer on its own line under the phone.
   const row=await card.locator('footer > *').evaluateAll(l=>l.map(e=>e.dataset.rxAction||(e.matches('details')?'more':e.className)));
   const first=await card.locator('footer > .rx-top-btn').first().getAttribute('data-rx-action');
   assert.equal(await card.locator('footer > .rx-top-btn[data-rx-action="booking-details"]').count(),1,'«تفاصيل» in the button row with the front look @'+width+': '+row);
   if(finished)assert.equal(first,'arrived-collect','«تحصيل» first on the visit card: '+row);
   assert.equal(row[row.indexOf(first)+1],'booking-details','«تفاصيل» right next to «'+first+'»: '+row);
   assert.equal(await card.locator('.rx-tl-details').count(),0,'no separate line under the phone');
   const looks=await card.locator('footer > .rx-top-btn').evaluateAll(l=>l.map(b=>{const c=getComputedStyle(b);return [c.backgroundColor,c.color,c.borderTopColor,c.fontWeight,c.borderRadius,Math.round(b.getBoundingClientRect().height)].join('|');}));
   assert.equal(new Set(looks).size,1,'same look as «تحصيل» / «ملف المريض» @'+width+': '+looks.join(' ; '));
   const box=await card.boundingBox(),rects=await card.locator('footer > *').evaluateAll(l=>l.map(e=>{const r=e.getBoundingClientRect();return [r.left,r.right];}));
   assert(rects.every(([l,r])=>l>=box.x-1&&r<=box.x+box.width+1),'row inside the card @'+width);
   if(process.env.RECEPTION_QA){await card.scrollIntoViewIfNeeded();await page.screenshot({path:process.env.RECEPTION_QA+'/card-details-'+(finished?'visit':'booked')+'-'+width+'.png'});}
   await link.click();await page.waitForSelector('.rx-modal [data-bd-sec="booking"]');
   const t=await page.locator('.rx-modal').innerText();assert.match(t,/تفاصيل الحجز/);assert.match(t,/الحجز جه منين/);assert.match(t,finished?/ماسا/:/واتساب/);
   assert.doesNotMatch(t,/[٠-٩]/,'digits 0-9');
   assert.equal(await page.locator('.rx-modal [data-bd-report]').count(),finished?1:0,'«طلب إصلاح» only on the visit');
   assert.equal(await page.locator('.rx-modal [data-bd-edit]').count(),finished?0:1,'«تعديل» only before the visit (reception has book)');
   assert.equal(await page.locator('.rx-modal [data-bd-sec="shares"]').count(),0,'reception: no doctor/centre split');
   if(!finished&&width===1280){await page.locator('.rx-modal [data-bd-edit]').click();await page.waitForSelector('.rx-modal');
     assert.match(await page.locator('.rx-modal #rx-title').innerText(),/تعديل الحجز/,'«تعديل» opens the card\'s own «تعديل الحجز»');}
   await page.locator('.rx-modal .modal-close').click();assert.equal(await page.locator('.rx-modal').count(),0,'✕ closes');
  }
  assert(calls.some(c=>c.n==='clinic_reception_booking_details'),'real RPC called');
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no sideways page @'+width);
  assert.deepEqual(errors.filter(e=>!/favicon/.test(e)),[]);await page.close();}
 }finally{await browser.close();}
 console.log('PASS reception card «تفاصيل» (1280 + 390, real reception screen, reception role): on the finished Masa visit and the booked card, visible (not in «المزيد»), in the button row right after the first front button («تحصيل» on the visit) with the same look; opens the window with the real RPC; «طلب إصلاح» / «تعديل» by state, «تعديل» opens «تعديل الحجز»; no split for reception; ✕ closes.');
})().catch(e=>{console.error(e);process.exit(1);});
