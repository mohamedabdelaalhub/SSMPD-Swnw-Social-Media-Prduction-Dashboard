// ci:fast
// 20261214110000 «خدمات سابقة — تفاصيل» (owner 2026-12-13 via main chat 9): assets/js/reception/reception-prev-services.js. Real reception screen,
// real server functions on PGlite (the new public.clinic_reception_previous_services_full + the plain one), LIVE workspace. Rule 9: as SUPER ADMIN
// «تفاصيل» shows price / discount / paid / payer / doctor fee / status from the server and «إخفاء التفاصيل» folds it; as RECEPTION there is no
// «تفاصيل» and the server refuses the full call. ✕ closes the booking window. SHOTS=dir writes 1440/1024/390 (super admin, details open).
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.SHOTS||'';
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const [role,width,height] of (SHOTS?[['super_admin',1440,900],['super_admin',1024,800],['super_admin',390,844]]:[['super_admin',1280,900],['super_admin',390,844],['reception',1280,900]])){
  let P=null;
  const seed=async({db,as,cmd,snap,at})=>{await db.exec('reset role');
    const f=fs.readdirSync('supabase/migrations').find(n=>n.startsWith('20261213970000'));
    if(!(await db.query("select to_regprocedure('public.clinic_reception_follow_up(uuid,text,jsonb)') p")).rows[0].p){
      // this harness lacks «متابعة»: only the new read function is needed here
      const m=fs.readFileSync('supabase/migrations/'+f,'utf8');await db.exec(m.slice(m.indexOf('create function public.clinic_reception_previous_services'),m.indexOf('notify pgrst')));}
    else await db.exec(fs.readFileSync('supabase/migrations/'+f,'utf8'));
    // live helpers this partial database may lack (same rule: super admin / GM / financial manager for 'review')
    await db.exec(`create or replace function public.is_super() returns boolean language sql stable as $x$select public.has_role('super_admin')$x$;create schema if not exists clinic_finance;grant usage on schema clinic_finance to authenticated;`);
    if(!(await db.query("select to_regprocedure('clinic_finance.allowed(text)') p")).rows[0].p)await db.exec(`create function clinic_finance.allowed(p text) returns boolean language sql stable as $x$select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager'))$x$;`);
    await db.exec(fs.readFileSync('supabase/migrations/20261214110000_prev_services_full.sql','utf8'));
    await as(1);P=snap.patients[0].id;const svc=snap.services.find(x=>x.code==='CONSULT').id;
    const ap=(await cmd('book',{patient_id:P,provider_id:snap.providers[0].id,service_id:svc,starts_at:at('01:00'),payer_kind:'cash',source:'phone'})).id;
    await db.exec('reset role');await db.query("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,opened_by) select workspace_id,id,patient_id,'completed',created_by from clinic_reception.appointments where id=$1",[ap]);
    await db.query("insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,status,created_by) select v.workspace_id,v.id,a.service_id,a.provider_id,100,'{}'::jsonb,'completed',a.created_by from clinic_reception.visits v join clinic_reception.appointments a on a.id=v.appointment_id where a.id=$1",[ap]);
    await as(1);};
  const h=await openBooking(browser,{role,width,height,dpr:1,seed});const {page,errors,calls}=h;
  await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector('.rx-modal [data-bw]');
  assert.equal(await page.locator('.rx-modal [data-pvs]').count(),1,'strip in the form');assert.equal(await page.locator('.rx-modal [data-pvs]').isVisible(),false,'hidden before a patient');
  const pick=async v=>page.evaluate(v=>{const s=document.querySelector('.rx-modal form').elements.patient_id;s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},v);
  const opts=await page.evaluate(()=>[...document.querySelector('.rx-modal form').elements.patient_id.options].map(o=>o.value).filter(Boolean));
  await pick(P);await page.waitForSelector('.rx-modal [data-pvs] .pvs-list li');
  const row=await page.locator('.rx-modal [data-pvs] .pvs-list li').first().textContent();assert.match(row,/كشف/,'service name');assert.match(row,/[0-9]{4}/,'date with English digits');
  const full=page.locator('.rx-modal [data-pvs] [data-pvs-full]');
  if(role==='reception'){assert.equal(await full.count(),0,'reception: no «تفاصيل»');
   const r=await page.evaluate(P=>window.SSMPDDb.client.rpc('clinic_reception_previous_services_full',{p_workspace:window.SSMPDReception.workspace(),p_patient:P}),P);
   assert(r&&r.error&&/للسوبر أدمن والمدير المالي بس/.test(r.error.message||''),'reception refused on the server');}
  else{assert.equal(await full.count(),1,'super admin: «تفاصيل»');await full.click();await page.waitForSelector('.rx-modal [data-pvs] .pvs-full');
   const t=await page.locator('.rx-modal [data-pvs] .pvs-full').first().textContent();
   for(const k of ['السعر','الخصم','دفع','الدافع','أتعاب الطبيب','الحالة'])assert(t.includes(k),'full row has '+k);assert.match(t,/100/,'the real price from the server');assert.doesNotMatch(t,/[٠-٩]/,'digits 0-9');
   const c=calls.filter(x=>x.n==='clinic_reception_previous_services_full');assert.equal(c[c.length-1].a.p_patient,P);
   if(SHOTS){await page.locator('.rx-modal [data-pvs]').scrollIntoViewIfNeeded();await page.screenshot({path:SHOTS+'/pvs-full-'+width+'.png'});}
   assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow (details open)');
   await page.locator('.rx-modal [data-pvs] [data-pvs-full]').click();assert.equal(await page.locator('.rx-modal [data-pvs] .pvs-full').count(),0,'«إخفاء التفاصيل» folds it');}
  const other=opts.find(v=>v!==P);if(other){await pick(other);await page.waitForSelector('.rx-modal [data-pvs] .pvs-empty');assert.match(await page.locator('.rx-modal [data-pvs]').textContent(),/مفيش خدمات سابقة/);}
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow');
  await page.locator('.rx-modal .modal-close').click();await page.waitForSelector('.rx-modal',{state:'detached'});
  assert.deepEqual(errors,[],'no page errors');await page.close();}
 console.log('PASS «خدمات سابقة — تفاصيل» (live, in-shell): super admin opens / folds the full row from the server (price, discount, paid, payer, doctor fee, status); reception has no «تفاصيل» and the server refuses it; ✕ closes; no overflow');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
