// Laser pulses in «تنبيه الباكج» (owner 2026-12-24 «أيوه، جهّز التنبيه جنب الخدمة أم 800») — assets/js/reception/reception-package-hint.js on the
// REAL reception screen (helpers/booking-wizard-harness.cjs), real package / visit commands on PGlite, RECEPTION user, LIVE, 1440 and 390.
// Invented names and prices. Stubs (their own tests exist): clinic_reception_quantity_caps (the pulse codes), clinic_reception_offers_for
// (one row of `ph_offer`), clinic_reception_journey_request_service (= the real 'order_add').
//   booking: session 1,000 pulses → amber «بـ450 بدل 800» → «كمّل بالسعر العادي» / «تعاقد باكج»; wrong N / device → nothing; an offer that
//            makes the session cheaper → nothing; the patient's own pulse package → green, «احجز من الباكج» picks the per-pulse service.
//   open visit: «+ إضافة خدمة», «غيّر الخدمة», «ضيف خدمة» → the same boxes; «احجز من الباكج» → saved AND attached to the package;
//            a contract patient → no amber box; no prices → no amber box.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const mig=n=>fs.readFileSync('supabase/migrations/'+n,'utf8'),SHOTS=process.env.SHOTS;
async function stubs(db){const has=async sig=>(await db.query('select to_regprocedure($1) r',[sig])).rows[0].r!==null;
 if(!(await has('clinic_reception.today()')))await db.exec("create function clinic_reception.today() returns date language sql stable as $b$select (now() at time zone 'Africa/Cairo')::date$b$");
 if(!(await has('clinic_reception.provider_serves_code(uuid,text,text,date)')))await db.exec("create function clinic_reception.provider_serves_code(p uuid,d text,c text,t date) returns boolean language sql stable as $b$select exists(select 1 from clinic_reception.providers where id=p and department=d)$b$");
 if(!(await has('clinic_reception.scope_refusal(uuid,text,text,text)')))await db.exec("create function clinic_reception.scope_refusal(p uuid,d text,c text,f text) returns text language sql stable as $b$select f$b$");
 await db.exec(`create table if not exists clinic_reception.laser_pulse_services(service_code text primary key);insert into clinic_reception.laser_pulse_services values('0001227'),('0001228') on conflict do nothing;
  create schema if not exists clinic_finance;create table if not exists clinic_finance.accounts(code text primary key,name text not null,kind text not null);insert into clinic_finance.accounts values('2151','مقدمات باكجات','liability') on conflict do nothing;
  create or replace function clinic_finance.lock_day() returns void language sql as $$select$$;`);
 await db.exec(mig('20261123110000_legacy_prepaid_package.sql'));await db.exec(mig('20261125130000_package_partial_pulse.sql'));await db.exec(mig('20261214200000_open_visit_service_change.sql'));
 await db.exec(`create table public.ph_offer(net numeric);grant select on public.ph_offer to authenticated;
  create or replace function public.clinic_reception_quantity_caps(p_workspace uuid) returns jsonb language sql as $$select '{"pulse_codes":["0001227","0001228"],"pulse_max":9999,"max":99}'::jsonb$$;
  create or replace function public.clinic_reception_offers_for(p_workspace uuid,p_service uuid,p_provider uuid default null,p_patient uuid default null,p_day date default null) returns jsonb language sql as $$select jsonb_build_object('price',800,'offers',coalesce((select jsonb_agg(jsonb_build_object('code','NY','label','عرض تجربة','percent',50,'valid_from','2026-12-01','valid_to','2030-01-01','price',800,'net',net,'unit_net',net)) from public.ph_offer),'[]'::jsonb))$$;
  create or replace function public.clinic_reception_journey_request_service(p_workspace uuid,p_appointment uuid,p_service uuid,p_token uuid) returns jsonb language plpgsql security definer as $$declare r jsonb;begin
   r:=public.clinic_reception_command(p_workspace,'order_add',jsonb_build_object('visit_id',(select id from clinic_reception.visits where appointment_id=p_appointment),'service_id',p_service,'provider_id',(select provider_id from clinic_reception.appointments where id=p_appointment),'quantity','1'),p_token);
   return jsonb_build_object('order_id',r->>'id');end$$;`);}
const only=(process.env.WIDTH||'1440,390').split(',').map(Number);
(async()=>{const b=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{for(const width of only){
 const F={};
 const h=await openBooking(b,{width,height:900,seed:async({db,cmd,snap,at,w})=>{
  await db.exec('reset role');await stubs(db);const P=snap.providers[0];F.P=P.id;
  const svc=async(code,name,price)=>(await db.query("insert into clinic_reception.services(workspace_id,code,name,department,price,minutes,active) values($1,$2,$3,$4,$5,20,true) returning id",[w,code,name,P.department,price])).rows[0].id;
  F.pc=await svc('0001228','سعر النبضة الواحدة كانديلا',1);F.pd=await svc('0001227','سعر النبضة الواحدة دايود',1);
  F.c1=await svc('0001317','جلسة ليزر إزالة الشعر  كانديلا( 1000نبضة)',800);F.c3=await svc('0001319','جلسة ليزر إزالة الشعر كانديلا (3000 نبضة)',2000);F.d1=await svc('0001316','جلسة ليزر إزالة الشعر دايود (1000 نبضة)',700);
  await cmd('availability',{provider_id:F.P,starts_at:at('00:05'),ends_at:at('23:55')}).catch(()=>{});
  F.tpl=(await cmd('template',{code:'PC1',name:'باكج ليزر كانديلا — 1000 نبضة',price:450,visits:1,validity_days:120,terms:'تجربة',lines:[{visit_no:1,service_id:F.pc,quantity:1000}]})).id;
  F.p1=snap.patients[0].id;F.p2=snap.patients[1].id;await cmd('package_sell',{patient_id:F.p2,template_id:F.tpl});
  const first=snap.services.find(s=>s.code==='CONSULT')||snap.services[0];F.consult=first.id;
  for(const [k,p,t] of [['v1',F.p1,'20:00'],['v2',F.p2,'21:00']]){const a=(await cmd('book',{patient_id:p,provider_id:F.P,service_id:first.id,starts_at:at(t)})).id;await cmd('arrive',{id:a});F[k+'ap']=a;F[k]=(await db.query('select id from clinic_reception.visits where appointment_id=$1',[a])).rows[0].id;}}});
 const {page,errors,db,as,calls}=h,M='.rx-modal',box=`${M} [data-rph]`;
 const q=async(sql,p)=>{await db.exec('reset role');const r=await db.query(sql,p);await as(3);return r.rows;};
 const shot=async n=>{if(!SHOTS)return;await page.locator(box).scrollIntoViewIfNeeded().catch(()=>{});await page.waitForTimeout(150);await page.screenshot({path:`${SHOTS}/pulse-${n}-${width}.png`});};
 const kind=k=>page.waitForSelector(`${box}[data-rph-kind="${k}"]:not([hidden])`,{timeout:8000}),text=()=>page.locator(box).innerText();
 const silent=async m=>{await page.waitForTimeout(500);assert.equal(await page.locator(box).isVisible(),false,m);};
 const close=async()=>{await page.locator(`${M} .modal-close`).first().click();await page.waitForSelector(M,{state:'detached'});};
 const choose=id=>page.locator(`${M} select[name=service_id]`).evaluate((s,v)=>{s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},id);
 const act=async(a,id)=>{await page.evaluate(()=>SSMPDReception.ctx().load());await page.evaluate(([x,i])=>SSMPDReception.ctx().act(x,i),[a,id]);await page.waitForSelector(`${M} select[name=service_id]`,{state:'attached'});};
 const amber=async()=>{await kind('cheaper');const t=await text();assert.match(t,/باكج ليزر كانديلا — 1000 نبضة/);assert.match(t,/\(1,000 نبضة\) بـ450 بدل 800/);assert.doesNotMatch(t,/جلسات/);assert.doesNotMatch(t,/[٠-٩]/);};
 const sold=async pid=>{await page.locator(`${box} [data-rph-sell]`).click();await page.waitForFunction(t=>{const f=document.querySelector('.rx-modal form');return f&&f.elements.template_id&&f.elements.template_id.value===t;},F.tpl);assert.equal(await page.inputValue(`${M} select[name=patient_id]`),pid);await close();};

 // ── «حجز موعد» ─────────────────────────────────────────
 await page.locator('[data-rx-section="appointments"]').click();
 const toService=async name=>{await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector(`${M} [data-bw]`);
  const pq=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await pq.click();await pq.fill(name);await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
  await page.locator(`${M} [data-rx-src-pick="phone"]`).click();await page.locator(`${M} [data-bw-next]`).click();await page.locator(`${M} label.rpk-opt:has(input[value="cash"])`).click();await page.locator(`${M} [data-bw-next]`).click();};
 await toService('تجربة 1');await choose(F.c1);await amber();await shot('book-cheaper');
 await choose(F.c3);await silent('3,000 pulses: no such package');await choose(F.d1);await silent('another device');
 await choose(F.c1);await kind('cheaper');await page.locator(`${box} [data-rph-skip]`).click();await silent('«كمّل بالسعر العادي»');await close();
 await toService('تجربة 1');await choose(F.c1);await kind('cheaper');await sold(F.p1);
 await q('insert into public.ph_offer values(400)');await toService('تجربة 1');await choose(F.c1);await silent('an offer makes the session 400 < 450');await shot('book-offer-400');await close();
 await q('update public.ph_offer set net=600');await toService('تجربة 1');await choose(F.c1);await kind('cheaper');await close();await q('delete from public.ph_offer');
 await toService('تجربة 2');await choose(F.c1);await kind('own');assert.match(await text(),/فاضل له 1,000 نبضة/);await shot('book-own');
 await page.locator(`${box} [data-rph-use]`).click();await kind('from');assert.equal(await page.inputValue(`${M} select[name=service_id]`),F.pc,'the per-pulse service of the package');assert(await page.inputValue(`${M} select[name=package_id]`));assert.match(await text(),/النبضات بتتخصم/);await close();

 // ── open visit: «+ إضافة خدمة» ─────────────────────────
 await act('order_add',F.v1);await choose(F.c1);await amber();await shot('visit-add-cheaper');await page.locator(`${box} [data-rph-skip]`).click();await silent('skip');await close();
 await act('order_add',F.v1);await choose(F.c1);await kind('cheaper');await sold(F.p1);
 await act('order_add',F.v2);await choose(F.c1);await kind('own');await shot('visit-add-own');
 await page.locator(`${box} [data-rph-use]`).click();await kind('from');assert.equal(await page.inputValue(`${M} select[name=service_id]`),F.pc);await shot('visit-add-picked');
 await page.locator(`${box} [data-rph-undo]`).click();await kind('own');assert.equal(await page.inputValue(`${M} select[name=service_id]`),F.c1,'«رجوع»');
 await page.locator(`${box} [data-rph-use]`).click();await kind('from');await page.locator(`${M} select[name=provider_id]`).evaluate((s,v)=>{s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},F.P);
 await page.locator(`${M} button[type=submit]`).click();await page.waitForSelector(M,{state:'detached',timeout:8000}).catch(async e=>{console.log(await page.locator(`${M} [data-rx-status]`).textContent());throw e;});
 const line=async v=>(await q("select id,service_id,entitlement_id,quantity from clinic_reception.orders where visit_id=$1 and status='ordered' and service_id=$2",[v,F.pc]))[0];
 {const o=await line(F.v2);assert(o&&o.entitlement_id,'saved and attached to the package');assert.equal(+o.quantity,1000);
  // the line is taken by an open service: no second offer of the same pulses on the visit
  await act('order_add',F.v2);await choose(F.c1);await page.waitForTimeout(500);assert.notEqual(await page.locator(box).getAttribute('data-rph-kind'),'own');await close();
  await q("update clinic_reception.orders set status='cancelled' where id=$1",[o.id]);}

 // ── «غيّر الخدمة» ──────────────────────────────────────
 const waiting=async v=>(await q("select id from clinic_reception.orders where visit_id=$1 and status='ordered'",[v]))[0].id;
 await act('order_swap',await waiting(F.v1));await choose(F.c1);await amber();await shot('visit-swap-cheaper');await close();
 await act('order_swap',await waiting(F.v2));await choose(F.c1);await kind('own');await page.locator(`${box} [data-rph-use]`).click();await kind('from');await page.locator(`${M} button[type=submit]`).click();await page.waitForSelector(M,{state:'detached',timeout:8000});
 {const o=await line(F.v2);assert(o&&o.entitlement_id,'swapped and attached');await q("update clinic_reception.orders set status='cancelled' where id=$1",[o.id]);}

 // ── «ضيف خدمة» (today screen window) ───────────────────
 await page.evaluate(()=>SSMPDReception.ctx().load());await page.addScriptTag({url:'/assets/js/today/today-operations-service-request-v3.js'});
 await page.evaluate(()=>{SSMPDReceptionModules.panel('journey',SSMPDReception.ctx());const r=document.createElement('div');r.setAttribute('data-journey-root','');r.dataset.journeyMode='live';r.id='jr';document.body.appendChild(r);});
 const request=async ap=>{await page.evaluate(id=>{const r=document.querySelector('#jr');r.innerHTML='<button data-journey-action="request_service" data-id="'+id+'"></button>';r.firstChild.click();},ap);await page.waitForSelector(`${M} select[name=service_id]`,{state:'attached'});};
 await request(F.v1ap);await choose(F.c1);await amber();await shot('request-cheaper');await close();
 await request(F.v2ap);await choose(F.c1);await kind('own');await page.locator(`${box} [data-rph-use]`).click();await kind('from');await page.locator(`${M} button[type=submit]`).click();await page.waitForSelector(M,{state:'detached',timeout:8000});
 assert((await line(F.v2)).entitlement_id,'requested and attached');

 // ── who never sees the amber box ───────────────────────
 const as2=async(fn,m)=>{await page.evaluate(()=>SSMPDReception.ctx().load());await page.evaluate(fn,F.v1ap);await page.evaluate(v=>SSMPDReception.ctx().act('order_add',v),F.v1);await page.waitForSelector(`${M} select[name=service_id]`,{state:'attached'});await choose(F.c1);await silent(m);await close();};
 await as2(id=>{SSMPDReception.ctx().data.appointments.find(a=>a.id===id).payer_kind='contract';},'contract patient');
 await as2(()=>{const d=SSMPDReception.ctx().data;d.money_hidden=true;d.services.forEach(s=>{delete s.price;});},'a role without prices');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);assert.deepEqual(errors,[]);await page.close();await h.db.close();
 console.log('PASS pulse package hint '+width);}
}finally{await b.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
