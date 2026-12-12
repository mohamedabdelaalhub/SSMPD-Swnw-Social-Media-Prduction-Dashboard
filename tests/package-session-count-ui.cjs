// «عدد الجلسات من الباقة» in «حجز موعد» (owner 2026-12-07 «نفّذ عدد الجلسات في الباقة»; mig 20261207720000). Covers
// assets/js/reception/reception-services.js (the field, shown only with a package) and assets/js/reception/reception-booking-wizard.js (the field
// lives with the package fields in step 2). Playwright on the real «حجز موعد» (helpers/booking-wizard-harness.cjs): RECEPTION user, LIVE workspace,
// real server functions incl. the new command layer. 1280 + 390.
//   hidden without a package → «باكج» + a package → visible (1 by default, 1–3) → 2 → «سجّل الحجز» sends package_sessions 2 → ONE appointment,
//   package_visits [1,2], twice the length; arrive (real command) → 2 package orders; a 2nd 2-session booking when only 1 session is left is refused
//   with «الرصيد مش كفاية» shown on the screen.
const assert=require('node:assert/strict'),fs=require('fs'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const MIG=fs.readFileSync('supabase/migrations/20261207720000_package_session_count.sql','utf8');
const SHOTS=process.env.RECEPTION_QA;
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 let P=null,pat=null;
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,seed:async({db,cmd,snap})=>{
   const service=snap.services.find(x=>x.code==='CONSULT').id;pat=snap.patients[1].id;
   const t=(await cmd('template',{code:'UI-PT3',name:'باقة 3 جلسات تجريبي',price:900,visits:3,validity_days:90,terms:'تجربة',lines:[1,2,3].map(visit_no=>({visit_no,service_id:service,quantity:1}))})).id;
   P=(await cmd('package_sell',{patient_id:pat,template_id:t})).id;
   await db.exec('reset role');
   // live: the booking length comes from booking_minutes (20261017051044's patch of workspace_command) — the same patch here
   await db.exec(`do $x$ declare def text := pg_get_functiondef('clinic_reception.workspace_command(uuid,text,jsonb,uuid)'::regprocedure); p text; begin
     p := replace(def, 'e:=t+make_interval(mins=>s.minutes);', 'e:=t+make_interval(mins=>clinic_reception.booking_minutes(p_workspace,p_payload));'); if p <> def then execute p; end if; end $x$;`);
   await db.exec(MIG);
 }});
 const {page,errors,calls,db}=h,M='.rx-modal',next=()=>page.locator(`${M} [data-bw-next]`).click(),pane=n=>page.locator(`${M} [data-bw-pane="${n}"]`);
 const onStep=async n=>{await page.waitForFunction(k=>{const p=document.querySelector(`.rx-modal [data-bw-pane="${k}"]`);return p&&!p.hidden&&p.offsetParent;},n);};
 await page.locator('[data-rx-section="appointments"]').click();const book=page.locator('[data-rx-action="book"]').first();await book.waitFor();
 const ses=()=>page.locator(`${M} input[name=package_sessions]`);
 async function packageBooking(n){
  await book.click();await page.waitForSelector(`${M} [data-bw]`);
  const pq=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await pq.click();await pq.fill('تجربة 2');await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
  await page.locator(`${M} [data-rx-src-pick="phone"]`).click();await next();await onStep(2);
  assert.equal(await ses().isVisible(),false,'hidden without a package');
  await page.locator(`${M} [data-bw-pkg]`).click();await page.selectOption(`${M} select[name=package_id]`,P);
  await page.fill(`${M} input[name=package_visit_no]`,String(n.first));
  assert.equal(await ses().isVisible(),true,'shown with a package');assert.equal(await ses().inputValue(),'1','1 by default');
  assert.deepEqual([await ses().getAttribute('min'),await ses().getAttribute('max')],['1','3']);
  await ses().fill(String(n.count));if(SHOTS&&n.shot)await page.screenshot({path:SHOTS+'/package-sessions-'+width+'.png'});
  await next();await onStep(3);
  const dc=page.locator(`${M} [data-bw-doc]`);if(await dc.count())await dc.first().click();
  await page.waitForSelector(`${M} [data-bw-slot]`);const chip=page.locator(`${M} [data-bw-slot]:not([data-bw-slot="__custom__"])`).nth(n.slot);await chip.click();
  await next();await onStep(4);
  const c0=calls.length;await page.locator(`${M} button[type=submit]`).click();
  return c0;
 }
 // 2 sessions → one appointment, visits [1,2], twice the length
 let c0=await packageBooking({first:1,count:2,slot:2,shot:true});await page.waitForSelector(M,{state:'detached',timeout:8000});
 const bk=calls.slice(c0).find(c=>c.n==='clinic_reception_command'&&c.a.p_action==='book');assert(bk,'one book command');assert.equal(String(bk.a.p_payload.package_sessions),'2','sends the count');
 assert.equal(calls.slice(c0).filter(c=>c.n==='clinic_reception_command'&&c.a.p_action==='book').length,1,'ONE booking');
 await db.exec('reset role');const A=(await db.query('select id,package_visit_no,package_visits,extract(epoch from ends_at-starts_at)/60 m from clinic_reception.appointments where package_id=$1',[P])).rows;
 assert.equal(A.length,1);assert.deepEqual([A[0].package_visit_no,A[0].package_visits],[1,[1,2]]);
 const base=+(await db.query(`select minutes from clinic_reception.services where code='CONSULT' limit 1`)).rows[0].minutes;assert.equal(+A[0].m,base*2,'twice the length');
 // arrive (the real command, as reception) → 2 package orders
 await page.evaluate(([id,ws])=>window.rxRpc('clinic_reception_command',{p_workspace:ws,p_action:'arrive',p_payload:{id},p_token:crypto.randomUUID()}),[A[0].id,h.w]);
 await db.exec('reset role');const O=(await db.query('select e.visit_no from clinic_reception.orders o join clinic_reception.entitlements e on e.id=o.entitlement_id join clinic_reception.visits v on v.id=o.visit_id where v.appointment_id=$1 order by e.visit_no',[A[0].id])).rows;
 assert.deepEqual(O.map(o=>o.visit_no),[1,2],'one package order per session');
 // only 1 session left → 2 refused, shown on the screen
 c0=await packageBooking({first:3,count:2,slot:4});
 await page.waitForFunction(()=>/الرصيد مش كفاية: باقي 1 جلسة/.test((document.querySelector('.rx-modal [data-rx-status]')||{}).textContent+(document.querySelector('.rx-modal [data-bw-err]')||{}).textContent));
 await page.locator(`${M} .modal-close`).click();await page.waitForSelector(M,{state:'detached'});
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await db.close();}
 console.log('PASS package session count UI (reception user, live workspace, real server functions, 1280/390): field hidden without a package, shown with it (1 by default, 1–3), 2 → ONE booking (package_visits [1,2], twice the length), arrive → 2 package orders, a short balance refused with «الرصيد مش كفاية» on the screen.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
