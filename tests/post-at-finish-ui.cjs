// ci:fast
// «التسجيل عند إنهاء الزيارة» (mig 20261214210000) on the REAL reception screen (in-shell harness, real server functions in PGlite),
// as a RECEPTION user, switch ON, at 1280 and 390: after «تنفيذ» the service shows «✓ اتعملت» + «اتعملت — لسه ما اتقفلتش» instead of
// «تنفيذ», nothing is invoiced, «غيّر الخدمة» / «دكتور تاني» stay; the switch ships OFF (see post-at-finish-sql.cjs).
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const PR1=fs.readFileSync('supabase/migrations/20261214200000_open_visit_service_change.sql','utf8'),MIG=fs.readFileSync('supabase/migrations/20261214210000_post_at_finish.sql','utf8');
async function stubs(db){const has=async sig=>(await db.query('select to_regprocedure($1) r',[sig])).rows[0].r!==null;
 if(!(await has('clinic_reception.today()')))await db.exec("create function clinic_reception.today() returns date language sql stable as $b$select (now() at time zone 'Africa/Cairo')::date$b$");
 if(!(await has('clinic_reception.provider_serves_code(uuid,text,text,date)')))await db.exec("create function clinic_reception.provider_serves_code(p uuid,d text,c text,t date) returns boolean language sql stable as $b$select exists(select 1 from clinic_reception.providers where id=p and department=d)$b$");
 if(!(await has('clinic_reception.business_day(timestamptz)')))await db.exec("create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $b$select ((p_at at time zone 'Africa/Cairo') - time '04:00')::date$b$");
 if(!(await has('clinic_reception.scope_refusal(uuid,text,text,text)')))await db.exec("create function clinic_reception.scope_refusal(p uuid,d text,c text,f text) returns text language sql stable as $b$select f$b$");}
(async()=>{const b=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{for(const [width,height] of (process.env.PAF_SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,900],[390,844]])){
 const F={};
 const h=await openBooking(b,{width,height,dpr:process.env.PAF_SHOTS?2:1,seed:async({db,cmd,snap,at,as,id})=>{
  await db.exec('reset role');await stubs(db);await db.exec(PR1);await db.exec(MIG);
  // test only: the live finance bridge is not in this boot — let the base posting run in a live workspace
  for(const g of (await db.query("select p.oid::regprocedure::text s from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='clinic_reception' and p.prokind='f' and p.prosrc like '%الربط المالي الفعلي%'")).rows.map(r=>r.s)){const d=(await db.query('select pg_get_functiondef($1::regprocedure) d',[g])).rows[0].d;await db.exec(d.replace(/if exists\(select 1 from clinic_reception\.workspaces where id=p_workspace and mode='live'\) then raise exception 'الربط المالي الفعلي لم يعتمد بعد';end if;/,''));}
  await db.exec("create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $$ select true $$");
  const svc=snap.services.find(s=>s.code==='CONSULT')||snap.services[0];
  await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
  const ag=await cmd('agreement',{provider_id:snap.providers[0].id,service_code:svc.code,rate:0,from:'2020-01-01',to:'2030-01-01',reference:'PAF-UI'});
  await as(2);await cmd('agreement_review',{id:ag.id,approve:true});await as(1);
  F.ap=(await cmd('book',{patient_id:snap.patients[0].id,provider_id:snap.providers[0].id,service_id:svc.id,starts_at:at('21:00')})).id;await cmd('arrive',{id:F.ap});
  await db.exec('reset role');F.visit=(await db.query('select id from clinic_reception.visits where appointment_id=$1',[F.ap])).rows[0].id;
  let o=(await db.query("select id from clinic_reception.orders where visit_id=$1 and status='ordered'",[F.visit])).rows[0];
  if(!o){await cmd('order_add',{visit_id:F.visit,service_id:svc.id,provider_id:snap.providers[0].id});o=(await db.query("select id from clinic_reception.orders where visit_id=$1 and status='ordered'",[F.visit])).rows[0];}
  F.o=o.id;F.r=await cmd('execute',{id:F.o,provider_id:snap.providers[0].id,materials:[]});}});
 const {page,errors,db,as}=h;
 assert.equal(F.r.deferred,true,'«تنفيذ» kept (switch on)');
 await db.exec('reset role');assert.equal((await db.query('select count(*)::int n from clinic_reception.invoices where order_id=$1',[F.o])).rows[0].n,0,'nothing invoiced');await as(3);
 await page.evaluate(()=>SSMPDReception.ctx().load());
 await page.evaluate(v=>SSMPDReceptionModules.act('visit-detail',v,SSMPDReception.ctx()),F.visit);await page.waitForSelector('.rv-modal .rv-orow.wait');
 const row=page.locator('.rv-modal .rv-orow.wait').first();
 assert.equal(await row.locator('[data-kept]').count(),1,'«✓ اتعملت»');assert.equal(await row.locator('[data-rx-action="execute"]').count(),0,'no «تنفيذ» again');
 assert.match(await row.innerText(),/اتعملت — لسه ما اتقفلتش/);
 assert.equal(await row.locator('[data-rx-action="order_swap"]').count(),1,'«غيّر الخدمة» stays');assert.equal(await row.locator('[data-rx-action="order_provider"]').count(),1,'«دكتور تاني» stays');
 if(process.env.PAF_SHOTS){await row.scrollIntoViewIfNeeded();await page.waitForTimeout(300);await page.screenshot({path:process.env.PAF_SHOTS+'/paf-kept-'+width+'.png'});}
 await page.locator('.rv-modal .modal-close, .rv-modal [data-rx-close], .rx-modal .modal-close').first().click().catch(()=>{});
 // the list of visits: done and still open, not «مستنية تنفيذ» (20270103810000)
 {const s=await page.evaluate(v=>{const c=SSMPDReception.ctx(),d=document.createElement('div');d.innerHTML=SSMPDReceptionLook.visits(c);const f=k=>{const b=d.querySelector('[data-rv-filter="'+k+'"] i');return b&&b.textContent;};return {wait:f('wait'),done:f('done'),tile:d.querySelector('[data-rv-tile=wait] b').textContent,card:!!d.querySelector('.rv-vcard.done')};},F.visit);assert.deepEqual(s,{wait:'0',done:'1',tile:'0',card:true},'kept = done, still open');}
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS «التسجيل عند إنهاء الزيارة» on the real reception screen (reception, 1280/390): kept «تنفيذ» shows «✓ اتعملت — لسه ما اتقفلتش», no second «تنفيذ», nothing invoiced, «غيّر الخدمة» / «دكتور تاني» stay');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
