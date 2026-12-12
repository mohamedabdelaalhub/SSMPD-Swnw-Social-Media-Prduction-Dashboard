// 20261129210000 «الدرجة العلمية للأطباء» end to end on the real reception screen + real server functions (PGlite): the settings button
// opens the screen, a grade is saved (as the workspace owner), the booking form shows the chosen doctor's grade, ✕ closes; a reception
// user without an editing role sees the screen read-only (no «حفظ»). Setup copied from tests/booking-payer-kind-ui.cjs.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere','booking_payer_kind']);
 const today=cairoDay(new Date()),yday=new Date(Date.parse(today)-86400000).toISOString().slice(0,10),at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');let k=100;const key=()=>'62000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 let snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=snap.providers[0].id,service=snap.services.find(s=>s.code==='CONSULT').id,[p1,p2]=snap.patients.map(p=>p.id);
 await db.exec('reset role');await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);await db.query("update clinic_reception.services set price=500 where id=$1",[service]);
 // live-shaped contracts / price lists / links / storage (see supabase/live-capture); one active insurance contract with an active list
 await db.exec(`create table public.contracting_entities(id uuid primary key default gen_random_uuid(),name text not null,category text not null);
  create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(),entity_id uuid not null,status text not null,start_date date,end_date date);
  create table public.pricing_services(id uuid primary key default gen_random_uuid(),name text);alter table clinic_reception.services add column pricing_service_id uuid;
  create schema clinic_prices;create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text not null,version int not null default 1,contract_id uuid,mode text,fallback text not null,discount_percent numeric,discount_amount numeric,valid_from date not null,valid_to date not null,status text not null);
  create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid not null,service_id uuid not null,fixed_price numeric,discount_percent numeric,discount_amount numeric);
  create table public.contract_patient_links(id uuid primary key default gen_random_uuid(),contract_id uuid not null,patient_id uuid not null,member_reference text,insurance_plan_id uuid,linked_from date not null,linked_until date,linked_by uuid);
  create schema storage;create table storage.objects(bucket_id text,name text);grant usage on schema storage to authenticated;grant insert on storage.objects to authenticated;`);
 const one=async(q,a)=>(await db.query(q,a)).rows[0];
 const ent=await one("insert into public.contracting_entities(name,category) values('ميد نت','insurance') returning id");await db.query("insert into public.contracting_entities(name,category) values('نقابة المهندسين','unions'),('حضانة تجريبية','cash')");
 const ctr=(await one("insert into public.contracting_entity_contracts(entity_id,status,start_date) values($1,'active',$2) returning id",[ent.id,yday])).id;
 const ps=(await one("insert into public.pricing_services(name) values('كشف') returning id")).id;await db.query("update clinic_reception.services set pricing_service_id=$1 where id=$2",[ps,service]);
 const list=(await one("insert into clinic_prices.lists(name,contract_id,fallback,valid_from,valid_to,status) values('لائحة 2026',$1,'block',$2,'2030-01-01','active') returning id",[ctr,yday])).id;await db.query("insert into clinic_prices.items(list_id,service_id,fixed_price) values($1,$2,400)",[list,ps]);
 for(const p of [p1,p2]){const arch=(await one("insert into public.patients(id) values(gen_random_uuid()) returning id")).id;await db.query("update clinic_reception.patients set patient_id=$1 where id=$2",[arch,p]);}
 await as(1);await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('availability',{provider_id:provider,starts_at:at('08:00'),ends_at:at('22:00')});
 const a1=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at('20:00'),payer_kind:'cash'})).id,a2=(await cmd('book',{patient_id:p2,provider_id:provider,service_id:service,starts_at:at('20:30'),payer_kind:'cash'})).id;
 await as(3);await cmd('arrive',{id:a2});
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/migrations/20261129210000_doctor_academic_grade.sql','utf8'));await as(1);
 const page=await browser.newPage({viewport:{width:1280,height:950}}),errors=[];page.on('pageerror',e=>errors.push(e.message));page.on('dialog',d=>{errors.push('dialog: '+d.message());d.dismiss();});
 await page.exposeFunction('rxRpc',(n,a)=>rpc(n,a));
 await page.exposeFunction('rxUpload',async(bucket,path)=>{await db.exec('reset role');await db.query('insert into storage.objects values($1,$2)',[bucket,path]);await as(3);return path;});
 await page.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><main id="root"></main></html>'}));await page.goto('https://reception.test/');
 for(const f of ['styles','finance-cash','reception-workspace','reception-booking-discount','reception-payer-kind'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};window.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};window.SSMPDDb={client:{rpc:(n,a)=>rxRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}})),auth:{getUser:()=>Promise.resolve({data:{user:{id:'rec-uid'}}})},storage:{from:b=>({upload:p=>rxUpload(b,p).then(()=>({data:{path:p},error:null}))})}},receptionWorkspaces:()=>Promise.resolve([{id:'${w}',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('${w}'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 for(const f of ['reception/reception-booking-discount','reception/reception-payer-kind','patients/doctor-grades','reception/reception-workspace'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-rx-section]',{timeout:8000}).catch(async e=>{console.log('ROOT:',(await page.textContent('#root')).slice(0,400),errors);throw e;});const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();
 // as the workspace owner (id 1): settings → «الدرجة العلمية للأطباء»
 await page.locator('[data-rx-section="settings"]').click();const gb=page.locator('[data-rx-action="doctor-grades"]');await gb.waitFor();
 await gb.click();await page.waitForSelector('[data-doctor-grades] [data-dg-row]');
 const row=page.locator(`[data-doctor-grades] [data-dg-row="${provider}"]`);
 assert.equal(await row.locator('[data-dg-grade]').inputValue(),'');assert.equal(await page.locator('[data-doctor-grades] [data-dg-missing]').isVisible(),true);
 await page.fill('[data-doctor-grades] [data-dg-q]','لا يوجد طبيب بالاسم ده');assert.equal(await row.isHidden(),true,'search filters');await page.fill('[data-doctor-grades] [data-dg-q]','');
 // owner + Dr. Dina 2026-11-30: only استشاري / أخصائي are offered; «أستاذ مساعد» is hidden from the choice, not deleted
 assert.deepEqual(await row.locator('[data-dg-grade] option').evaluateAll(o=>o.map(x=>x.value)),['','consultant','specialist'],'picker: two grades only');
 await row.locator('[data-dg-grade]').selectOption('specialist');await row.locator('[data-dg-save]').click();
 await page.waitForFunction(p=>{const s=document.querySelector(`[data-doctor-grades] [data-dg-row="${p}"] [data-dg-grade]`);return s&&s.value==='specialist'&&!document.querySelector('[data-doctor-grades] [data-dg-missing]');},provider);
 let g=await rpc('clinic_reception_doctor_grades',{p_workspace:w});assert.equal(g.doctors.find(x=>x.provider_id===provider).grade,'specialist');
 await page.locator('[data-doctor-grades] .modal-close').click();assert.equal(await page.locator('[data-doctor-grades]').count(),0,'✕ closes');
 // a doctor who already has «أستاذ مساعد» (saved before 2026-11-30) keeps it: shown, selected, marked, and a re-save keeps it
 await rpc('clinic_reception_set_doctor_grade',{p_workspace:w,p_provider:provider,p_grade:'assistant_professor'});
 await gb.click();await page.waitForSelector('[data-doctor-grades] [data-dg-row]');
 assert.equal(await row.locator('[data-dg-grade]').inputValue(),'assistant_professor','old value kept and selected');
 assert.match(await row.locator('[data-dg-grade] option[value="assistant_professor"]').textContent(),/قديمة — مش في الاختيار/);
 await row.locator('[data-dg-save]').click();await page.waitForFunction(()=>!document.querySelector('[data-doctor-grades] [data-dg-save][disabled]'));
 g=await rpc('clinic_reception_doctor_grades',{p_workspace:w});assert.equal(g.doctors.find(x=>x.provider_id===provider).grade,'assistant_professor','re-save keeps it');
 await page.locator('[data-doctor-grades] .modal-close').click();assert.equal(await page.locator('[data-doctor-grades]').count(),0,'✕ closes');
 // booking form: the chosen doctor's grade under the doctor field
 await page.locator('[data-rx-action="back"]').first().click().catch(()=>{});await page.locator('[data-rx-section="patients"]').click();
 await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector('.rx-modal [data-rpk]');
 await page.evaluate(sv=>{const f=document.querySelector('.rx-modal form'),e=f.elements.service_id;e.value=sv;e.dispatchEvent(new Event('change',{bubbles:true}));},service);
 await page.waitForFunction(p=>{const s=document.querySelector('.rx-modal select[name="provider_id"]');return s&&[...s.options].some(o=>o.value===p);},provider);
 await page.selectOption('.rx-modal select[name="provider_id"]',provider);
 await page.waitForFunction(()=>{const h=document.querySelector('.rx-modal [data-dg-hint]');return h&&!h.hidden;});
 assert.equal((await page.locator('.rx-modal [data-dg-hint]').textContent()).trim(),'الدرجة العلمية: أستاذ مساعد');
 await page.locator('.rx-modal [data-rx-cancel]').click();
 // reception user (id 3, no editing role): the screen is read-only, no «حفظ»
 await as(3);await page.locator('[data-rx-action="back"]').first().click().catch(()=>{});await page.locator('[data-rx-section="settings"]').click();
 await page.locator('[data-rx-action="doctor-grades"]').click();await page.waitForSelector('[data-doctor-grades] [data-dg-row]');
 assert.equal(await page.locator('[data-doctor-grades] [data-dg-save]').count(),0,'no save button for reception');
 assert.equal(await page.locator('[data-doctor-grades] [data-dg-grade]').count(),0);
 assert.match(await page.locator(`[data-doctor-grades] [data-dg-row="${provider}"]`).textContent(),/أستاذ مساعد/);
 await page.keyboard.press('Escape');await page.locator('[data-doctor-grades] .modal-close').click().catch(()=>{});
 assert(!errors.length,errors.join('\n'));
 console.log('PASS doctor grade UI (real reception screen + server functions): settings button → screen, search, picker offers استشاري/أخصائي only, save أخصائي (owner), an existing «أستاذ مساعد» kept + marked + re-save keeps it, ✕ closes, booking form shows the grade, reception user read-only without «حفظ»');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
