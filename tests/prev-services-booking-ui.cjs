// 20261213940000 (meeting 2026-12-13): «خدمات سابقة» in «حجز موعد». Real reception screen (every index.html reception script / stylesheet),
// real server functions on PGlite, LIVE workspace, signed in as a RECEPTION member (rule 9). Choosing a patient with an executed service
// shows the strip with service · date · doctor ONLY; a patient without history says so; ✕ still closes. SHOTS=dir writes 1440/1024/390.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.SHOTS||'';
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const [width,height] of (SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,900],[390,844]])){
  let P=null;
  const seed=async({db,as,cmd,snap,at})=>{await db.exec('reset role');
    const f=fs.readdirSync('supabase/migrations').find(n=>n.startsWith('20261213940000'));
    if(!(await db.query("select to_regprocedure('public.clinic_reception_follow_up(uuid,text,jsonb)') p")).rows[0].p){
      // this harness lacks «متابعة»: only the new read function is needed here
      const m=fs.readFileSync('supabase/migrations/'+f,'utf8');await db.exec(m.slice(m.indexOf('create function public.clinic_reception_previous_services'),m.indexOf('notify pgrst')));}
    else await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));
    await as(1);P=snap.patients[0].id;const svc=snap.services.find(x=>x.code==='CONSULT').id;
    const ap=(await cmd('book',{patient_id:P,provider_id:snap.providers[0].id,service_id:svc,starts_at:at('01:00'),payer_kind:'cash',source:'phone'})).id;
    await db.exec('reset role');await db.query("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,opened_by) select workspace_id,id,patient_id,'completed',created_by from clinic_reception.appointments where id=$1",[ap]);
    await db.query("insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,status,created_by) select v.workspace_id,v.id,a.service_id,a.provider_id,100,'{}'::jsonb,'completed',a.created_by from clinic_reception.visits v join clinic_reception.appointments a on a.id=v.appointment_id where a.id=$1",[ap]);
    await as(1);};
  const h=await openBooking(browser,{width,height,dpr:1,seed});const {page,errors,calls}=h;
  await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector('.rx-modal [data-bw]');
  assert.equal(await page.locator('.rx-modal [data-pvs]').count(),1,'strip in the form');assert.equal(await page.locator('.rx-modal [data-pvs]').isVisible(),false,'hidden before a patient');
  const pick=async v=>page.evaluate(v=>{const s=document.querySelector('.rx-modal form').elements.patient_id;s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},v);
  const opts=await page.evaluate(()=>[...document.querySelector('.rx-modal form').elements.patient_id.options].map(o=>o.value).filter(Boolean));
  await pick(P);await page.waitForSelector('.rx-modal [data-pvs] .pvs-list li');
  const row=await page.locator('.rx-modal [data-pvs] .pvs-list li').first().textContent();assert.match(row,/كشف/,'service name');assert.match(row,/[0-9]{4}/,'date with English digits');
  const c=calls.filter(x=>x.n==='clinic_reception_previous_services');assert(c.length>=1);assert.equal(c[c.length-1].a.p_patient,P);
  const keys=await page.evaluate(()=>[...document.querySelectorAll('.rx-modal [data-pvs] .pvs-list li')][0].children.length);assert.equal(keys,3,'service · date · doctor only');
  if(SHOTS){await page.locator('.rx-modal [data-pvs]').scrollIntoViewIfNeeded();await page.screenshot({path:SHOTS+'/pvs-'+width+'.png'});}
  const other=opts.find(v=>v!==P);if(other){await pick(other);await page.waitForSelector('.rx-modal [data-pvs] .pvs-empty');assert.match(await page.locator('.rx-modal [data-pvs]').textContent(),/مفيش خدمات سابقة/);}
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow');
  await page.locator('.rx-modal .modal-close').click();await page.waitForSelector('.rx-modal',{state:'detached'});
  assert.deepEqual(errors,[],'no page errors');await page.close();}
 console.log('PASS «خدمات سابقة» at booking (reception, live, in-shell): strip after choosing a patient, service · date · doctor only, empty state, ✕ closes, no overflow');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
