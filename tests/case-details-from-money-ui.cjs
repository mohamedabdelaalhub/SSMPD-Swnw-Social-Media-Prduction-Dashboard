// «ادوس على اسم الحالة يطلع لي تفاصيلها» (owner 2026-12-07, via main chat 7). Covers assets/js/reception/reception-case-details.js,
// assets/js/reception/reception-doctor-payout.js (the case name in «التفاصيل» is a link), assets/js/reception/reception-same-patient.js (the
// existing «تفاصيل الحجز» window: extra rows, «مين عمل إيه وامتى», ✕) and assets/js/finance/finance-cash.js (the invoice cell of «التحصيل»).
// Playwright on the real reception screen (helpers/booking-wizard-harness.cjs): RECEPTION user, LIVE workspace, real server functions:
//   a real case (book by phone → arrive → execute) → «حساب الطبيب» window → «التفاصيل» → the case name → «تفاصيل الحجز» shows the patient,
//   service, doctor, source, visit, invoice / paid / left and the steps (اتحجز / وصل / اتنفذت) from the REAL clinic_reception_snapshot +
//   clinic_reception_appointment_details → ✕ closes it. Then the finance link (data-case-fin = the finance invoice id) opens the same case.
// Stand-in: public.clinic_reception_doctor_payout (finance, not in this harness) returns the real reception invoice as its one case.
// 1280 + 390.
const assert=require('node:assert/strict'),fs=require('fs'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.RECEPTION_QA,latin=t=>String(t).replace(/[٠-٩]/g,c=>'٠١٢٣٤٥٦٧٨٩'.indexOf(c));
const src=fs.readFileSync('assets/js/finance/finance-cash.js','utf8');
assert(/SSMPDCaseDetails\.link\('data-case-fin="'\+esc\(p\.invoice_id\)/.test(src),'«التحصيل» invoice cell links to the case');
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
     select jsonb_build_object('name','د. تجربة','state','nothing','payable',0,'held',0,'paid_today',0,'payouts','[]'::jsonb,'invoices',jsonb_build_array(jsonb_build_object(
       'invoice_id',i.id,'reference','RX-'||coalesce(to_jsonb(i)->>'invoice_no','1'),'description',i.description,'created_at',i.created_at,'amount',i.amount,'fee',40)))
     from clinic_reception.invoices i where i.id='${inv.id}' $f$;grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;`);
 }});
 const {page,errors,calls}=h;
 assert.equal(await page.evaluate(()=>typeof window.SSMPDCaseDetails&&typeof window.SSMPDCaseDetails.open),'function');
 // «حساب الطبيب» → «التفاصيل» → the case name
 await page.evaluate(([w,p,d])=>window.SSMPDDoctorPayout.open(w,p,d),[h.w,h.provider,h.today]);
 await page.locator('.dp-details summary').click();
 const link=page.locator('.dp-details [data-case-open]');await link.waitFor();
 assert.match(await link.innerText(),new RegExp(inv.description));
 let c0=calls.length;await link.click();
 const box=page.locator('.rx-sp-backdrop').last();await box.waitFor();
 const txt=await box.innerText();
 for(const want of [latin(inv.patient),inv.description,'تليفون','زيارة 1','الفاتورة','المدفوع','الباقي','مين عمل إيه وامتى','اتحجز','وصل وفتح زيارة','اتنفذت','نهى (استقبال)'])assert(txt.includes(want),'shows '+want+'\n'+txt);
 assert(txt.includes(String(Number(inv.amount))),'invoice amount');
 const used=calls.slice(c0).map(c=>c.n);assert(used.includes('clinic_reception_snapshot')&&used.includes('clinic_reception_appointment_details'),'real reads: '+used.join(','));
 if(SHOTS)await page.screenshot({path:SHOTS+'/case-details-'+width+'.png'});
 assert(await page.evaluate(()=>{const m=document.querySelector('.rx-sp-backdrop:last-of-type .rx-sp');return !m||m.scrollWidth<=m.clientWidth+1;}),'no sideways scroll in the window');
 await box.locator('[data-sp-x]').click();await page.waitForFunction(()=>!document.querySelector('.rx-sp-backdrop'));
 await page.locator('.dp-x').click();
 // «التحصيل» (finance): the invoice cell's link by the finance invoice id opens the same case
 await page.evaluate(([f,at])=>{const d=document.createElement('div');d.id='fc-test';d.innerHTML=window.SSMPDCaseDetails.link('data-case-fin="'+f+'" data-case-at="'+at+'"','RX-1');document.body.appendChild(d);},[fin,inv.created_at.toISOString?inv.created_at.toISOString():inv.created_at]);
 await page.locator('#fc-test [data-case-open]').click();await page.locator('.rx-sp-backdrop').waitFor();
 assert((await page.locator('.rx-sp-backdrop').innerText()).includes(latin(inv.patient)));
 await page.keyboard.press('Escape');await page.waitForFunction(()=>!document.querySelector('.rx-sp-backdrop'));
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await h.db.close();}
 console.log('PASS case details from money screens (reception user, live workspace, real reads): «حساب الطبيب» case name → «تفاصيل الحجز» (patient, service, source, visit, invoice / paid / left, who did each step) → ✕; the «التحصيل» invoice link opens the same case; 1280/390.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
