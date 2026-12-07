// «محجوز لحد ما المرضى يدفعوا» opens the held cases (owner 2026-12-07 via main chat 7; mig 20261207750000 held_cases). Covers
// assets/js/reception/reception-doctor-payout.js (the held amount is a button → the list: case, date, what the patient owes, the doctor's fee,
// the reason, «تفاصيل الحالة»; ✕ closes the list). Playwright on the real reception screen (helpers/booking-wizard-harness.cjs): RECEPTION user,
// LIVE workspace, real server functions for the case («تفاصيل الحالة» = clinic_reception_snapshot + clinic_reception_appointment_details).
// Stand-in: public.clinic_reception_doctor_payout (finance, not in this harness) returns a real unpaid reception invoice as its held case,
// with the shape of 20261207750000 (tests/doctor-held-cases-sql.cjs runs the real migration). 1280 + 390.
const assert=require('node:assert/strict'),{chromium}=require('playwright'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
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
     select jsonb_build_object('name','د. تجربة','state','nothing','paid_today',0,'payouts','[]'::jsonb,'invoices','[]'::jsonb,'held',200,'held_cases',jsonb_build_array(jsonb_build_object(
       'invoice_id',i.id,'source','reception','reference','RX-256','case','مريض تجربة — DEMO-001','service',i.description,'created_at',i.created_at,'fee',200,
       'patient_open',i.amount,'insurer_open',0,'reason','المريض لسه ما دفعش')),
       'payable',1540,'limit',jsonb_build_object('balance',2040,'held',500,'finance',0,'cap',1540),'overpaid_total',500,
       'overpaid_cases',jsonb_build_array(jsonb_build_object('invoice_id',i.id,'reference','RX-189','created_at',i.created_at,'paid',500,'fee_now',0,'overpaid',500,
         'voided_at','2026-12-02T14:16:00Z','reason','الخدمة اتسجلت بالغلط')),
       'not_today',jsonb_build_array(jsonb_build_object('invoice_id',i.id,'reference','RX-338','created_at',i.created_at,'case','مريض تجربة 6 — F-6','service','كشف','fee',350,'in_today',0,'left_out',350,'reason','الرصيد مش مكفّي — هتتصرف لما الرصيد يسمح'),
         jsonb_build_object('invoice_id',i.id,'reference','RX-339','created_at',i.created_at,'case','مريض تجربة 4 — F-4','service','كشف','fee',500,'in_today',390,'left_out',110,'reason','الرصيد مش مكفّي — هتتصرف لما الرصيد يسمح')))
     from clinic_reception.invoices i where i.id='${inv.id}' $f$;grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;`);
 }});
 const {page,errors,calls}=h;
 await page.evaluate(([w,p,d])=>window.SSMPDDoctorPayout.open(w,p,d),[h.w,h.provider,h.today]);
 // «ليه المستحق 1,540؟»: the cap, the overpaid line (→ the case), the cases left out today (→ list with ✕)
 const why=page.locator('[data-dp-why]');await why.waitFor();const wt=await why.innerText();
 for(const want of ['ليه المستحق 1,540 ج؟','2,040 ج','محجوز 500 ج','1,540 ج','مخصوم: صرف زيادة على RX-189 (اتلغت 2/12) — 500 ج','الخدمة اتسجلت بالغلط','حالات مستحقة مش داخلة النهارده (2) — 460 ج'])assert(wt.includes(want),'why shows '+want+'\n'+wt);
 await why.locator('[data-dp-over] [data-case-open]').click();await page.locator('.rx-sp-backdrop').waitFor();
 await page.locator('.rx-sp-backdrop [data-sp-x]').click();await page.waitForFunction(()=>!document.querySelector('.rx-sp-backdrop'));
 await why.locator('[data-dp-nt]').click();const ntl=page.locator('[data-dp-nt-list]');await ntl.waitFor();const nt=await ntl.innerText();
 for(const want of ['RX-338','350 ج','RX-339','110 ج','داخل 390 ج من 500 ج','الرصيد مش مكفّي — هتتصرف لما الرصيد يسمح','تفاصيل الحالة'])assert(nt.includes(want),'not today shows '+want+'\n'+nt);
 if(SHOTS)await page.screenshot({path:SHOTS+'/why-'+width+'.png'});
 await ntl.locator('[data-dp-nt-x]').click();await page.waitForFunction(()=>!document.querySelector('[data-dp-nt-list]'));
 const btn=page.locator('[data-dp-held]');await btn.waitFor();
 assert.match(await btn.innerText(),/200 ج — شوف الحالات \(1\)/);
 await btn.click();const list=page.locator('[data-dp-held-list]');await list.waitFor();
 const t=await list.innerText();
 for(const want of ['الحالات المحجوزة لحد ما تتدفع','مريض تجربة — DEMO-001','RX-256',String(Number(inv.amount))+' ج','200 ج','المريض لسه ما دفعش','تفاصيل الحالة'])assert(t.includes(want),'shows '+want+'\n'+t);
 if(SHOTS)await page.screenshot({path:SHOTS+'/held-cases-'+width+'.png'});
 assert(await page.evaluate(()=>{const m=document.querySelector('.dp-modal');return m.scrollWidth<=m.clientWidth+1;}),'no sideways scroll in the window '+width);
 // «تفاصيل الحالة» → the real case
 let c0=calls.length;await list.locator('[data-case-open]').click();
 const box=page.locator('.rx-sp-backdrop').last();await box.waitFor();
 const bt=await box.innerText();for(const want of [latin(inv.patient),'الباقي','مين عمل إيه وامتى'])assert(bt.includes(want),'case shows '+want);
 const used=calls.slice(c0).map(c=>c.n);assert(used.includes('clinic_reception_snapshot')&&used.includes('clinic_reception_appointment_details'),'real reads');
 await box.locator('[data-sp-x]').click();await page.waitForFunction(()=>!document.querySelector('.rx-sp-backdrop'));
 // ✕ closes the list, the button toggles it back
 await list.locator('[data-dp-held-x]').click();await page.waitForFunction(()=>!document.querySelector('[data-dp-held-list]'));
 assert.equal(await btn.getAttribute('aria-expanded'),'false');
 await btn.click();await list.waitFor();await btn.click();await page.waitForFunction(()=>!document.querySelector('[data-dp-held-list]'));
 await page.locator('.dp-x').first().click();
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await h.db.close();}
 console.log('PASS doctor held cases UI (reception user, live workspace): «محجوز … شوف الحالات (N)» → the held cases (case, date, patient owes, fee, reason) → «تفاصيل الحالة» opens the real case → ✕ closes the list; 1280/390.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
