// Owner 2026-12-04 «عايز يظهر للموظف في الريسبشن السعر بعد الخصم، مش معقول يبقى ظاهر له 600»: Rule 9 + 10 — real browser, real
// reception screens (reception-workspace + reception-look + reception-services + reception-execute-all), real server functions (PGlite),
// RECEPTION user, LIVE workspace. Booking «فيزيتا شامل» 40% on a 600 service → arrive → «تفاصيل الزيارة» shows 360 (600 struck,
// «خصم 40%»), «إجمالي الزيارة» 360, the visit card 360 — before «تنفيذ» and after it (server net_revenue 360). Fake data only.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
 const today=cairoDay(new Date()),at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');let k=100;const key=()=>'62000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 let snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=snap.providers[0].id,service=snap.services.find(s=>s.code==='CONSULT').id,[p1,p2]=snap.patients.map(p=>p.id);
 await db.exec('reset role');await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);await db.query("update clinic_reception.services set price=600 where id=$1",[service]);await as(1);
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('availability',{provider_id:provider,starts_at:at('08:00'),ends_at:at('22:00')});
 const a1=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at('20:00')})).id,a2=(await cmd('book',{patient_id:p2,provider_id:provider,service_id:service,starts_at:at('20:30')})).id;
 const p3=(await (async()=>{await db.exec('reset role');const r=(await db.query("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'F3','موظف تالت','01000000003',$2) returning id",[w,id(1)])).rows[0].id;await as(1);return r;})());
 const a3=(await cmd('book',{patient_id:p3,provider_id:provider,service_id:service,starts_at:at('21:00')})).id;
 await db.exec('reset role');
 await db.query("update clinic_reception.patients set phone='01000000001' where id=$1",[p1]);await db.query("update clinic_reception.patients set phone='01000000002' where id=$1",[p2]);
 await db.exec(fs.readFileSync('supabase/migrations/20261123130000_visit_discount_all_services.sql','utf8'));
 await db.exec("alter table clinic_reception.services add column if not exists pricing_evidence jsonb");
 await db.exec(fs.readFileSync('supabase/migrations/20261123200000_offer_no_other_discount.sql','utf8'));
 await db.exec("alter table public.patients add column if not exists phone text; create schema if not exists clinic_people; create table clinic_people.people(id uuid primary key default gen_random_uuid(),code text not null,full_name text not null,phone text not null default '',status text not null default 'active',end_date date);");
 await db.query("insert into clinic_people.people(code,full_name,phone) values('EMP-000201','موظفة الاستقبال','01000000001'),('EMP-000203','موظف تالت','+201000000003')");
 await db.exec(fs.readFileSync('supabase/migrations/20261126170000_staff_discount.sql','utf8'));
 await db.exec(fs.readFileSync('supabase/migrations/20261126190000_vezeeta_sms_proof.sql','utf8'));
 await db.query("update clinic_reception.providers set name='د.دينا حسني',doctor_key='DR-DINA' where id=$1",[provider]);
 await db.query("update clinic_reception.patients set phone='01012345678' where id=$1",[p1]);
 const tomorrow=new Date(Date.parse(today)+86400000).toISOString().slice(0,10);await as(1);await cmd('availability',{provider_id:provider,starts_at:tomorrow+'T06:00:00Z',ends_at:tomorrow+'T20:00:00Z'});await db.exec('reset role');
 await db.query("update clinic_reception.patients set phone='01012345678' where id=$1",[p1]);await as(1);const s0=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});
 const SMS='Dear Doctor Test, You received a new Shamel booking Mona Adel - 01012345678 Today - Hadayek El-Ahram';
 const av=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at('21:40'),source:'vezeeta',discount_kind:'vezeeta',discount_percent:'40',discount_proof_text:SMS})).id;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});const ag=(await cmd('agreement',{provider_id:provider,service_code:s0.services.find(x=>x.id===service).code,rate:20,deduct_material_cost:false,from:new Date(Date.parse(today)-86400000).toISOString().slice(0,10),to:'2030-01-01',reference:'AG-NP'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await as(3);await cmd('arrive',{id:av});
 let s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const vis=s.visits.find(v=>v.appointment_id===av),ord=s.orders.find(o=>o.visit_id===vis.id);
 assert.equal(+ord.price,600);assert.equal(+ord.discount,40,'orders.discount is the percent');assert.equal(ord.status,'ordered');
 const page=await browser.newPage({viewport:{width:1280,height:950}}),errors=[];page.on('pageerror',e=>errors.push(e.message));page.on('dialog',d=>{errors.push('dialog: '+d.message());d.dismiss();});
 await page.exposeFunction('rxRpc',(n,a)=>rpc(n,a));await page.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><main id="root"></main></html>'}));await page.goto('https://reception.test/');
 for(const f of ['styles','finance-cash','reception-workspace','reception-look','reception-execute-all'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
 await page.addScriptTag({content:`try{localStorage.setItem('swnw-reception-guide-v2:rec:live','done')}catch(e){};window.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};window.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};window.SSMPDDb={client:{rpc:(n,a)=>rxRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))},receptionWorkspaces:()=>Promise.resolve([{id:'${w}',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('${w}'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 for(const f of ['swnw-print','finance/finance-cash','reception/reception-look','reception/reception-services','reception/reception-execute-all','reception/reception-workspace'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 const start=async()=>{await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForTimeout(400);const sk=page.locator('[data-guide-skip]');if(await sk.count()&&await sk.first().isVisible())await sk.first().click();
  const sec=page.locator('[data-rx-section="visits"]');if(!(await sec.isVisible())&&await page.locator('[data-rx-action="back"]').count())await page.locator('[data-rx-action="back"]').first().click();
  if(await sec.isVisible())await sec.click();await page.waitForSelector('.rv-vcard',{timeout:8000});};
 await start();
 const card=()=>page.locator('.rv-vcard').filter({has:page.locator(`[data-rx-action="visit-detail"][data-id="${vis.id}"]`)});
 const num=t=>t.replace(/\s+/g,' ').trim();
 // (1) the visit card: 360 (600 struck)
 assert.match(num(await card().locator('.rv-amt').innerText()),/600 ج\.م 360 ج\.م/);assert.equal(num(await card().locator('[data-rv-net]').innerText()),'360 ج.م');
 // (2) «تفاصيل الزيارة» BEFORE «تنفيذ»: line 360 + struck 600 + «خصم 40%», «إجمالي الزيارة» 360
 await card().locator('[data-rx-action="visit-detail"]').click();await page.waitForSelector('.rx-modal .rv-orow');
 const row=page.locator('.rx-modal .rv-orow.wait').first();assert.equal(await row.locator('[data-rx-action="execute"]').count(),1,'«تنفيذ» still there');
 assert.equal(num(await row.locator('[data-rv-net]').innerText()),'360 ج.م');assert.equal(num(await row.locator('[data-rv-was]').innerText()),'600 ج.م');
 assert.equal(await row.locator('[data-rv-was]').evaluate(e=>e.tagName),'S','original struck through');assert.equal(num(await row.locator('[data-rv-off]').innerText()),'خصم 40%');
 assert.equal(num(await page.locator('.rx-modal [data-rv-total] [data-rv-net]').innerText()),'360 ج.م','إجمالي الزيارة');
 // (3) press «تنفيذ» (real handler, real role) → the execute window says 600 → 360 too
 await row.locator('[data-rx-action="execute"]').click();await page.waitForSelector('.rx-modal form');
 const xt=num(await page.locator('.rx-modal').last().innerText());assert.match(xt,/360/,'execute window shows the price after the discount: '+xt.slice(0,300));
 // the execute window closes with ✕ (Rule 10); the execution itself is posted through the server. This PGlite harness has no live
 // finance bridge (live posting → «الربط المالي الفعلي لم يعتمد بعد»), so ONLY for the execute call the workspace is trial, then live again.
 await page.locator('.rx-modal').last().locator('.modal-close').click();await page.waitForFunction(()=>!document.querySelector('.rx-modal form'),null,{timeout:4000});
 await db.exec('reset role');await db.query("update clinic_reception.workspaces set mode='trial' where id=$1",[w]);await as(1);
 const loc=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).locations;
 await cmd('execute',{id:ord.id,provider_id:provider,location_id:(loc&&loc[0]&&loc[0].id)||null,additional_confirmed:false,material_note:'بدون مستلزمات'});
 await db.exec('reset role');await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);await as(3);
 s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const done=s.orders.find(o=>o.id===ord.id);assert.equal(done.status,'completed');assert.equal(+done.net_revenue,360,'server net_revenue');
 // (4) AFTER «تنفيذ»: the same 360
 await page.evaluate(()=>{document.querySelectorAll('.rx-modal').forEach(m=>m.remove());});await start();
 assert.equal(num(await card().locator('[data-rv-net]').innerText()),'360 ج.م');
 await card().locator('[data-rx-action="visit-detail"]').click();await page.waitForSelector('.rx-modal .rv-orow.done');
 const drow=page.locator('.rx-modal .rv-orow.done').first();assert.equal(num(await drow.locator('[data-rv-net]').innerText()),'360 ج.م');assert.equal(num(await drow.locator('[data-rv-off]').innerText()),'خصم 40%');
 assert.equal(num(await page.locator('.rx-modal [data-rv-total] [data-rv-net]').innerText()),'360 ج.م');
 // Rule 10: ✕ closes the visit window
 await page.locator('.rx-modal .modal-close').last().click();await page.waitForSelector('.rx-modal .rv-mh',{state:'detached',timeout:4000});
 // a visit without a discount still shows the plain price (no struck / tag)
 const plain=page.locator('.rv-vcard').filter({hasNot:page.locator(`[data-id="${vis.id}"]`)}).first();if(await plain.count())assert.equal(await plain.locator('[data-rv-was]').count(),0);
 assert(!errors.length,errors.join('\n'));
 console.log('PASS reception net price (reception, live, real server functions): «فيزيتا شامل» 40% on 600 → visit card 360 (600 struck), «تفاصيل الزيارة» line 360 + «خصم 40%» + «إجمالي الزيارة» 360 before «تنفيذ»; execute window 360; after «تنفيذ» (posted by the server; trial only for that one call — no live finance bridge in PGlite) net_revenue 360 and the screen still 360; ✕ closes; undiscounted visits unchanged.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
