// ci:fast
// «غيّر الخدمة / دكتور تاني» (mig 20261214200000) on the REAL reception screen (tests/helpers/booking-wizard-harness.cjs: every reception
// script of index.html, the real server functions in PGlite), as a RECEPTION user in a LIVE workspace, at 1280 and 390:
//   • a waiting service in «تفاصيل الزيارة» shows «غيّر الخدمة» and «دكتور تاني» next to «تنفيذ»; an executed one does not;
//   • «دكتور تاني» lists only doctors of the service's department (not the current one) and moves the service on the server;
//   • «غيّر الخدمة» replaces it (old cancelled, new waiting, same visit) in one save; ✕ closes the window without a change.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const MIG=fs.readFileSync('supabase/migrations/20261214200000_open_visit_service_change.sql','utf8');
async function stubs(db){const has=async sig=>(await db.query('select to_regprocedure($1) r',[sig])).rows[0].r!==null;
 if(!(await has('clinic_reception.today()')))await db.exec("create function clinic_reception.today() returns date language sql stable as $b$select (now() at time zone 'Africa/Cairo')::date$b$");
 if(!(await has('clinic_reception.provider_serves_code(uuid,text,text,date)')))await db.exec("create function clinic_reception.provider_serves_code(p uuid,d text,c text,t date) returns boolean language sql stable as $b$select exists(select 1 from clinic_reception.providers where id=p and department=d)$b$");
 if(!(await has('clinic_reception.scope_refusal(uuid,text,text,text)')))await db.exec("create function clinic_reception.scope_refusal(p uuid,d text,c text,f text) returns text language sql stable as $b$select f$b$");}
(async()=>{const b=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{for(const width of [1280,390]){
 const F={};
 const h=await openBooking(b,{width,height:900,seed:async({db,cmd,snap,at,w})=>{
  await db.exec('reset role');await stubs(db);await db.exec(MIG);
  const P1=snap.providers[0];F.P1=P1.id;F.dept=P1.department;
  F.P2=(await db.query("insert into clinic_reception.providers(workspace_id,name,department,branch,active) values($1,'دكتور تاني تجربة',$2,'حدائق الأهرام',true) returning id",[w,P1.department])).rows[0].id;
  F.PX=(await db.query("insert into clinic_reception.providers(workspace_id,name,department,branch,active) values($1,'دكتور قسم تاني تجربة','قسم تجربة آخر','حدائق الأهرام',true) returning id",[w])).rows[0].id;
  F.S2=(await db.query("insert into clinic_reception.services(workspace_id,code,name,department,price,minutes,active) values($1,'SW2','جلسة تجربة',$2,250,20,true) returning id",[w,P1.department])).rows[0].id;
  const svc=snap.services.find(s=>s.code==='CONSULT')||snap.services[0];F.S1=svc.id;
  await cmd('availability',{provider_id:F.P2,starts_at:at('00:05'),ends_at:at('23:55')}).catch(()=>{});
  F.ap=(await cmd('book',{patient_id:snap.patients[0].id,provider_id:P1.id,service_id:svc.id,starts_at:at('21:00')})).id;await cmd('arrive',{id:F.ap});
  F.visit=(await db.query('select id from clinic_reception.visits where appointment_id=$1',[F.ap])).rows[0].id;
  let o=(await db.query("select id from clinic_reception.orders where visit_id=$1 and status='ordered'",[F.visit])).rows[0];
  if(!o){await cmd('order_add',{visit_id:F.visit,service_id:svc.id,provider_id:P1.id});o=(await db.query("select id from clinic_reception.orders where visit_id=$1 and status='ordered'",[F.visit])).rows[0];}
  F.o1=o.id;}});
 const {page,errors,db,as}=h;
 const q=async(sql,p)=>{await db.exec('reset role');const r=await db.query(sql,p);await as(3);return r.rows;};
 const detail=async()=>{await page.evaluate(v=>{const c=SSMPDReception.ctx();return c.load();},F.visit);
  await page.evaluate(v=>{const x=document.querySelector('.rx-modal .modal-close');if(x)x.click();return SSMPDReceptionModules.act('visit-detail',v,SSMPDReception.ctx());},F.visit);
  await page.waitForSelector('.rv-modal .rv-orow.wait');};
 await detail();
 const row=page.locator('.rv-modal .rv-orow.wait').first();
 assert.equal(await row.locator('[data-rx-action="order_swap"]').count(),1,'«غيّر الخدمة» on the waiting service');assert.equal(await row.locator('[data-rx-action="order_provider"]').count(),1,'«دكتور تاني»');
 // «دكتور تاني»: only same-department doctors, not the current one; ✕ closes without change first
 await row.locator('[data-rx-action="order_provider"]').evaluate(e=>e.click());await page.waitForSelector('.rx-modal select[name="provider_id"]');
 const opts=await page.locator('.rx-modal select[name="provider_id"] option').evaluateAll(l=>l.map(o=>o.value).filter(Boolean));
 assert(opts.includes(F.P2),'second doctor offered');assert(!opts.includes(F.P1),'current doctor not offered');assert(!opts.includes(F.PX),'other-department doctor not offered');
 await page.locator('.rx-modal .modal-close').first().click();await page.waitForSelector('.rx-modal select[name="provider_id"]',{state:'detached'});
 assert.equal((await q('select provider_id from clinic_reception.orders where id=$1',[F.o1]))[0].provider_id,F.P1,'✕ → nothing changed');
 await detail();await page.locator('.rv-modal .rv-orow.wait [data-rx-action="order_provider"]').first().evaluate(e=>e.click());await page.waitForSelector('.rx-modal select[name="provider_id"]');
 if(process.env.RECEPTION_QA)await page.screenshot({path:process.env.RECEPTION_QA+'/ovc-doctor-'+width+'.png'});
 await page.locator('.rx-modal select[name="provider_id"]').selectOption(F.P2);await page.locator('.rx-modal button[type="submit"]').click();
 for(let i=0;i<60&&(await q('select provider_id from clinic_reception.orders where id=$1',[F.o1]))[0].provider_id!==F.P2;i++)await page.waitForTimeout(100);
 assert.equal((await q('select provider_id from clinic_reception.orders where id=$1',[F.o1]))[0].provider_id,F.P2,'moved on the server');
 // «غيّر الخدمة»
 await detail();await page.locator('.rv-modal .rv-orow.wait [data-rx-action="order_swap"]').first().evaluate(e=>e.click());await page.waitForSelector('.rx-modal select[name="service_id"]');
 assert.equal(await page.locator('.rx-modal select[name="provider_id"]').inputValue(),F.P2,'the current doctor is preselected');
 assert.equal(await page.locator(`.rx-modal select[name="service_id"] option[value="${F.S1}"]`).count(),0,'the same service is not offered');
 await page.locator('.rx-modal select[name="service_id"]').selectOption(F.S2);
 if(process.env.RECEPTION_QA)await page.screenshot({path:process.env.RECEPTION_QA+'/ovc-swap-'+width+'.png'});
 await page.locator('.rx-modal button[type="submit"]').click();
 for(let i=0;i<60&&(await q('select status from clinic_reception.orders where id=$1',[F.o1]))[0].status!=='cancelled';i++)await page.waitForTimeout(100);
 assert.equal((await q('select status from clinic_reception.orders where id=$1',[F.o1]))[0].status,'cancelled','old cancelled');
 const nw=await q("select service_id,provider_id from clinic_reception.orders where visit_id=$1 and status='ordered'",[F.visit]);
 assert.equal(nw.length,1);assert.equal(nw[0].service_id,F.S2);assert.equal(nw[0].provider_id,F.P2);
 // executed service: no buttons
 await q("update clinic_reception.orders set status='completed' where visit_id=$1 and status='ordered'",[F.visit]);await detail().catch(()=>{});
 await page.waitForSelector('.rv-modal');assert.equal(await page.locator('.rv-modal [data-rx-action="order_swap"]').count(),0,'executed: no «غيّر الخدمة»');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS «غيّر الخدمة / دكتور تاني» on the real reception screen (reception, live, 1280/390): buttons on waiting services only, «دكتور تاني» = same-department doctors, moves on the server, ✕ changes nothing, «غيّر الخدمة» replaces in one save with the doctor preselected');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
