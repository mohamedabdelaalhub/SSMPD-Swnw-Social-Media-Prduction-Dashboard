// «محجوز لحد ما المرضى يدفعوا» opens the held cases (owner 2026-12-07 via main chat 7; mig 20261207750000 held_cases). Covers
// assets/js/reception/reception-doctor-payout.js (the held amount is a button → the list: case, date, what the patient owes, the doctor's fee,
// the reason, «تفاصيل الحالة»; ✕ closes the list). Playwright on the real reception screen (helpers/booking-wizard-harness.cjs): RECEPTION user,
// LIVE workspace, real server functions for the case («تفاصيل الحالة» = clinic_reception_snapshot + clinic_reception_appointment_details).
// Stand-in: public.clinic_reception_doctor_payout (finance, not in this harness) returns a real unpaid reception invoice as its held case,
// with the shape of 20261207750000 (tests/doctor-held-cases-sql.cjs runs the real migration). 1280 + 390.
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.RECEPTION_QA,latin=t=>String(t).replace(/[٠-٩]/g,c=>'٠١٢٣٤٥٦٧٨٩'.indexOf(c));
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 let inv=null,fin='63000000-0000-4000-8000-000000000001';
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,capabilities:['view','book','execute','collect','manage'],seed:async({db,cmd,as,id,snap,at})=>{const provider=snap.providers[0].id;
   const s=snap.services[0];
   await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
   const ag=(await cmd('agreement',{provider_id:provider,service_code:s.code,rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-CASE'})).id;
   await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
   const ap=(await cmd('book',{patient_id:snap.patients[0].id,provider_id:provider,service_id:s.id,starts_at:at('00:30'),source:'phone'})).id;
   // the harness has no live finance posting (clinic_reception.post refuses live) — the case is made in the trial mode, then shown live
   await db.exec('reset role');await db.query("update clinic_reception.workspaces set mode='trial' where id=(select workspace_id from clinic_reception.appointments where id=$1)",[ap]);
   await as(3);const v=(await cmd('arrive',{id:ap})).id;
   await db.exec('reset role');const o=(await db.query('select id from clinic_reception.orders where visit_id=$1',[v])).rows[0].id;await as(3);await cmd('execute',{id:o});
   await db.exec('reset role');inv=(await db.query('select i.*,p.name patient from clinic_reception.invoices i join clinic_reception.patients p on p.id=i.patient_id where i.visit_id=$1',[v])).rows[0];
   await db.query('update clinic_reception.invoices set finance_invoice_id=$1 where id=$2',[fin,inv.id]);
   await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[inv.workspace_id]);
   // finance stand-in: the doctor's account lists this real case
   await db.exec(`create or replace function public.clinic_reception_doctor_payout(p_action text,p_payload jsonb,p_token uuid) returns jsonb language sql security definer as $f$
     select jsonb_build_object('name','د. تجربة','state','nothing','paid_today',0,'payouts','[]'::jsonb,'invoices',jsonb_build_array(jsonb_build_object('invoice_id',i.id,'reference','RX-339','description',i.description,'created_at',i.created_at,'amount',500,'fee',390)),'held',200,'held_cases',jsonb_build_array(jsonb_build_object(
       'invoice_id',i.id,'source','reception','reference','RX-256','case','مريض تجربة — DEMO-001','service',i.description,'created_at',i.created_at,'fee',200,
       'patient_open',i.amount,'insurer_open',0,'reason','المريض لسه ما دفعش')),
       'payable',1540,'limit',jsonb_build_object('balance',2040,'held',500,'finance',0,'cap',1540),'overpaid_total',500,
       'overpaid_cases',jsonb_build_array(jsonb_build_object('invoice_id',i.id,'reference','RX-189','created_at','2026-12-01T09:00:00Z','paid',500,'fee_now',0,'overpaid',500,'service','كشف','case','مريض تجربة 5 — F-5',
         'paid_at','2026-12-01T10:00:00Z','voided_at','2026-12-02T14:16:00Z','reason','الخدمة اتسجلت بالغلط (كان رسم مخ مش كشف)')),
       'not_today',jsonb_build_array(jsonb_build_object('invoice_id',i.id,'reference','RX-338','created_at','2026-12-07T10:00:00Z','case','مريض تجربة 6 — F-6','service','كشف','fee',350,'in_today',0,'left_out',350,'reason','الرصيد مش مكفّي — هتتصرف لما الرصيد يسمح'),
         jsonb_build_object('invoice_id',i.id,'reference','RX-339','created_at','2026-12-07T11:00:00Z','case','مريض تجربة 4 — F-4','service','كشف','fee',500,'in_today',390,'left_out',110,'reason','الرصيد مش مكفّي — هتتصرف لما الرصيد يسمح')))
     from clinic_reception.invoices i where i.id='${inv.id}' $f$;grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;`);
 }});
 const {page,errors,calls}=h;
 await page.evaluate(([w,p,d])=>window.SSMPDDoctorPayout.open(w,p,d),[h.w,h.provider,h.today]);
 // «ليه اللي هيتصرف النهارده 1,540؟»: the explanation, then each number opens its cases with a full sentence (owner 2026-12-07 rule)
 const why=page.locator('[data-dp-why]');await why.waitFor();const wt=await why.innerText();
 for(const want of ['ليه اللي هيتصرف النهارده 1,540 ج.م؟','كل أتعاب الدكتور اللي لسه ما اتصرفتش 2,040 ج.م (بعد ما اتخصم منها 500 ج.م)','ناقص المحجوز 500 ج.م','يفضل 1,540 ج.م',
   'محجوز لحد ما المرضى يدفعوا 200 ج.م — شوف الحالات (1)','مخصوم: فلوس اتصرفت قبل كده على حالة اتلغت 500 ج.م — شوف الحالات (1)','مستحق بس مش داخل النهارده 460 ج.م — شوف الحالات (2)'])assert(wt.includes(want),'why shows '+want+'\n'+wt);
 const colors=await page.evaluate(()=>['held','over','nt'].map(k=>getComputedStyle(document.querySelector('[data-dp-list="'+k+'"]')).backgroundColor));
 assert.equal(new Set(colors).size,3,'held / deducted / not today in different colours '+colors);
 const openK=async k=>{await why.locator('[data-dp-list="'+k+'"]').click();const b=page.locator('[data-dp-list-box="'+k+'"]');await b.waitFor();return b;};
 let box2=await openK('over');let lt=await box2.innerText();
 assert(lt.includes('كشف 1 ديسمبر (RX-189) — الدكتور أخد أتعابه 500 ج.م يوم 1 ديسمبر، وبعدين الحالة اتلغت يوم 2 ديسمبر لأن الخدمة اتسجلت بالغلط (كان رسم مخ مش كشف) — فالـ500 ج.م دي بتتخصم من مستحقاته الجديدة.'),lt);
 assert(!/محجوز/.test(lt),'deducted is never called held');
 await box2.locator('[data-case-open]').click();await page.locator('.rx-sp-backdrop').waitFor();await page.locator('.rx-sp-backdrop [data-sp-x]').click();await page.waitForFunction(()=>!document.querySelector('.rx-sp-backdrop'));
 box2=await openK('nt');lt=await box2.innerText();
 assert(lt.includes('كشف 7 ديسمبر (RX-338) — مستحق 350 ج.م، بس مش هيتصرف النهارده لأن الـ500 ج.م المخصومة اتشالت من فلوس الدكتور — هيتصرف في الصرف الجاي.'),lt);
 assert(lt.includes('كشف 7 ديسمبر (RX-339) — مستحق 500 ج.م، داخل منه النهارده 390 ج.م بس، والباقي 110 ج.م مش هيتصرف النهارده لأن'),lt);
 if(SHOTS)await page.screenshot({path:SHOTS+'/why-'+width+'.png'});
 await box2.locator('[data-dp-list-x]').click();await page.waitForFunction(()=>!document.querySelector('[data-dp-list-box]'));
 // the big payable number opens «التفاصيل»
 await page.locator('[data-dp-payable]').click();assert(await page.evaluate(()=>document.querySelector('.dp-details').open),'payable opens the cases');
 const btn=page.locator('[data-dp-held]');await btn.waitFor();
 assert.match(await btn.innerText(),/200 ج.م — شوف الحالات \(1\)/);
 await btn.click();const list=page.locator('[data-dp-list-box="held"]');await list.waitFor();
 const t=await list.innerText();
 for(const want of ['المحجوز — مستني المرضى يدفعوا','مريض تجربة — DEMO-001','(RX-256) — المريض لسه ما دفعش '+Number(inv.amount).toLocaleString('en-US')+' ج.م — أتعاب الدكتور 200 ج.م هتتصرف أول ما المريض يدفع.','تفاصيل الحالة'])assert(t.includes(want),'shows '+want+'\n'+t);
 if(SHOTS)await page.screenshot({path:SHOTS+'/held-cases-'+width+'.png'});
 assert(await page.evaluate(()=>{const m=document.querySelector('.dp-modal');return m.scrollWidth<=m.clientWidth+1;}),'no sideways scroll in the window '+width);
 // «تفاصيل الحالة» → the real case
 let c0=calls.length;await list.locator('[data-case-open]').click();
 const box=page.locator('.rx-sp-backdrop').last();await box.waitFor();
 const bt=await box.innerText();for(const want of [latin(inv.patient),'الباقي','مين عمل إيه وامتى'])assert(bt.includes(want),'case shows '+want);
 const used=calls.slice(c0).map(c=>c.n);assert(used.includes('clinic_reception_snapshot')&&used.includes('clinic_reception_appointment_details'),'real reads');
 await box.locator('[data-sp-x]').click();await page.waitForFunction(()=>!document.querySelector('.rx-sp-backdrop'));
 // ✕ closes the list, the button toggles it back
 await list.locator('[data-dp-list-x]').click();await page.waitForFunction(()=>!document.querySelector('[data-dp-list-box]'));
 assert.equal(await btn.getAttribute('aria-expanded'),'false');
 await btn.click();await list.waitFor();await btn.click();await page.waitForFunction(()=>!document.querySelector('[data-dp-list-box]'));
 await page.locator('.dp-x').first().click();
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await h.db.close();}
 console.log('PASS doctor held cases UI (reception user, live workspace): «محجوز … شوف الحالات (N)» → the held cases (case, date, patient owes, fee, reason) → «تفاصيل الحالة» opens the real case → ✕ closes the list; 1280/390.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
