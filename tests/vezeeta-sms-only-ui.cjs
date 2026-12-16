// 20261203100000 «فيزيتا شامل» = رسالة فيزيتا بس (owner 2026-12-04): Rule 9 + 10 — real browser, real reception screen, real server
// functions (PGlite), RECEPTION user, LIVE workspace. «تعديل الحجز» / «خصم على الحجز» / «خصم على الزيارة» show NO card fields for
// «فيزيتا شامل», only «الصق رسالة فيزيتا (SMS)» (required); old card rows are kept when the booking is edited. Fake names / numbers only.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
 const today=cairoDay(new Date()),at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');let k=100;const key=()=>'62000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 let snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=snap.providers[0].id,service=snap.services.find(s=>s.code==='CONSULT').id,[p1,p2]=snap.patients.map(p=>p.id);
 await db.exec('reset role');await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);await db.query("update clinic_reception.services set price=500 where id=$1",[service]);await as(1);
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
 await as(3);await cmd('arrive',{id:a2});await cmd('arrive',{id:a3});
 const page=await browser.newPage({viewport:{width:1280,height:950}}),errors=[];page.on('pageerror',e=>errors.push(e.message));page.on('dialog',d=>{errors.push('dialog: '+d.message());d.dismiss();});
 await page.exposeFunction('rxRpc',(n,a)=>rpc(n,a));await page.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><main id="root"></main></html>'}));await page.goto('https://reception.test/');
 for(const f of ['styles','finance-cash','reception-workspace','reception-booking-discount'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};window.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};window.SSMPDDb={client:{rpc:(n,a)=>rxRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))},receptionWorkspaces:()=>Promise.resolve([{id:'${w}',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('${w}'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 await page.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-booking-discount.js','utf8')});await page.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-vezeeta-paste.js','utf8')});await page.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-workspace.js','utf8')});
 await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-rx-section]',{timeout:8000}).catch(async e=>{console.log('ROOT:',(await page.textContent('#root')).slice(0,400),errors);throw e;});const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();
 await page.locator('[data-rx-section="appointments"]').click();await page.waitForSelector('.rx-tl-week');
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/migrations/20261203100000_vezeeta_sms_only.sql','utf8'));await as(3);
 const openCard=async ap=>{const card=page.locator(`[data-tl-card="${ap}"]`);if(await card.isHidden())await page.locator(`[data-tl-open="${ap}"]`).click();await card.waitFor();const more=card.locator('details.rx-tl-more');if(!(await more.evaluate(d=>d.open)))await card.locator('.rx-tl-more summary').click();return card;};
 const dbRow=async(sql,args)=>{await db.exec('reset role');const r=(await db.query(sql,args)).rows;await as(3);return r;};
 const reload=async()=>{await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForTimeout(300);const sk=page.locator('[data-guide-skip]');if(await sk.count()&&await sk.first().isVisible())await sk.first().click();const sec=page.locator('[data-rx-section="appointments"]');if(await sec.count()&&await sec.isVisible())await sec.click();await page.waitForSelector('.rx-tl-week',{timeout:8000}).catch(async e=>{console.log('ROOT:',(await page.textContent('#root')).slice(0,300));throw e;});};
 const sms=(phone,name)=>'Dear Doctor Dina Hosny, You received a new Shamel booking '+name+' - '+phone+' Today '+today.slice(8,10)+'/'+today.slice(5,7)+' - Hadayek El-Ahram';
 const noCard=async()=>{for(const n of ['discount_card_no','discount_card_expiry'])assert.equal(await page.locator(`.rx-modal input[name="${n}"]`).isVisible(),false,n+' hidden for «فيزيتا شامل»');
  assert.equal(await page.locator('.rx-modal [data-rbd-syn]').isHidden(),true,'no card block');assert.equal(await page.locator('.rx-modal [data-rbd-file]').isVisible(),false,'no card photo');
  assert.equal(await page.locator('.rx-modal [data-rbd-vz]').isVisible(),true,'SMS box');assert.match(await page.locator('.rx-modal [data-rbd-vz]').textContent(),/الصق رسالة فيزيتا \(SMS\)/);};
 const fillEdit=async()=>{const src=page.locator('.rx-modal select[name="source"]');if(await src.count()&&!(await src.inputValue()))await src.evaluate(x=>{const d=x.closest('details');if(d)d.open=true;x.value='vezeeta';x.dispatchEvent(new Event('change',{bubbles:true}));});
  const st=page.locator('.rx-modal select[name="starts_at"]');if(await st.count()&&!(await st.inputValue())){const v=await st.evaluate(x=>([...x.options].find(o=>o.value&&o.value!=='__custom__')||{}).value||'');if(v)await st.selectOption(v);}};
 const save=async()=>{await fillEdit();await page.locator('.rx-modal button[type="submit"]').click();await page.waitForSelector('.rx-modal',{state:'detached',timeout:8000}).catch(async e=>{console.log('MODAL:',(await page.locator('.rx-modal').textContent()).slice(0,600),errors,await page.evaluate(()=>[...document.querySelectorAll('.rx-modal :invalid')].map(x=>x.name+':'+x.validationMessage).join(' | ')),await page.locator('.rx-modal .rx-error,.rx-modal [role=alert]').allTextContents());throw e;});};
 // (1) «تعديل الحجز» on a booked card → «فيزيتا شامل»: no card fields, the SMS box is required; a non-Shamel message is refused in the screen
 let card=await openCard(a1);await card.locator('[data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal [data-rbd]');
 assert.match(await page.locator('.rx-modal').textContent(),/تعديل الحجز/);
 await page.locator('.rx-modal [data-rbd-on]').check();await page.locator('.rx-modal label.rbd-chip:has(input[name="discount_kind"][value="vezeeta"])').click();await noCard();
 assert.equal(await page.locator('.rx-modal [data-rbd-proof]').evaluate(t=>t.required&&!t.disabled),true,'SMS required');
 await page.locator('.rx-modal button[type="submit"]').click();await page.waitForTimeout(200);assert.equal(await page.locator('.rx-modal').count(),1,'empty SMS blocks the save');
 assert.match(await page.locator('.rx-modal [data-rbd-proof]').evaluate(t=>t.validationMessage),/الصق رسالة فيزيتا/);
 await page.fill('.rx-modal [data-rbd-proof]','Dear Doctor Dina Hosny, You received a new booking Mona Adel - 01012345678 Today - 7:30 PM - Hadayek El-Ahram');
 await page.waitForSelector('.rx-modal [data-rbd-vz-err]');assert.match(await page.locator('.rx-modal [data-rbd-vz-err]').textContent(),/مش «فيزيتا شامل»/);
 await page.fill('.rx-modal [data-rbd-proof]',sms('01012345678','Mona Adel'));await page.waitForSelector('.rx-modal [data-rbd-vz-ok]');
 assert.match(await page.locator('.rx-modal [data-rbd-vz-ok]').textContent(),/Mona Adel/);assert.equal(await page.locator('.rx-modal [data-rbd-proofnote]').isVisible(),true);
 assert.equal(await page.inputValue('.rx-modal input[name="discount_percent"]'),'40');
 await save();
 let r=(await dbRow('select discount_kind,discount_percent,discount_proof_text,discount_card_path from clinic_reception.appointments where id=$1',[a1]))[0];
 assert.equal(r.discount_kind,'vezeeta');assert.equal(+r.discount_percent,40);assert.match(r.discount_proof_text,/Shamel booking Mona Adel/);assert.equal(r.discount_card_path,null);
 // (2) «تعديل الحجز» again → the saved message is shown; saving keeps it
 await reload();card=await openCard(a1);await card.locator('[data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal [data-rbd]');
 assert.equal(await page.locator('.rx-modal [data-rbd-on]').isChecked(),true);await noCard();assert.match(await page.inputValue('.rx-modal [data-rbd-proof]'),/Shamel booking Mona Adel/);
 await save();r=(await dbRow('select discount_kind,discount_proof_text from clinic_reception.appointments where id=$1',[a1]))[0];assert.equal(r.discount_kind,'vezeeta');assert.match(r.discount_proof_text,/Mona Adel/);
 // (3) an OLD card row (before the owner dropped the card): «تعديل الحجز» shows no card fields, the SMS is optional, saving keeps the card
 await as(1);const a4=(await cmd('book',{patient_id:p2,provider_id:provider,service_id:service,starts_at:at('21:30')})).id;await as(3);
 await dbRow("update clinic_reception.appointments set discount_kind='vezeeta',discount_percent=40,discount_card_no='VZ-7788',discount_card_expiry=current_date+365,discount_card_path='old/ws/card.jpg' where id=$1",[a4]);
 await reload();card=await openCard(a4);await card.locator('[data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal [data-rbd]');await noCard();
 assert.equal(await page.locator('.rx-modal [data-rbd-vz-legacy]').isVisible(),true,'old card note');assert.equal(await page.locator('.rx-modal [data-rbd-proof]').evaluate(t=>t.required),false,'SMS optional for an old card row');
 await save();r=(await dbRow('select discount_kind,discount_card_no,discount_card_path from clinic_reception.appointments where id=$1',[a4]))[0];
 assert.equal(r.discount_kind,'vezeeta');assert.equal(r.discount_card_no,'VZ-7788');assert.equal(r.discount_card_path,'old/ws/card.jpg');
 // (4) ⋯ «تعديل / شيل الخصم» (booking-discount) on that booking → paste the SMS → the message replaces the old card
 card=await openCard(a4);await card.locator('[data-rx-action="booking-discount"]').click();await page.waitForSelector('.rx-modal [data-rbd]');await noCard();
 await page.fill('.rx-modal [data-rbd-proof]',sms('01000000002','Sara Ali'));await page.waitForSelector('.rx-modal [data-rbd-vz-ok]');await save();
 r=(await dbRow('select discount_kind,discount_proof_text,discount_card_path from clinic_reception.appointments where id=$1',[a4]))[0];assert.equal(r.discount_kind,'vezeeta');assert.match(r.discount_proof_text,/Sara Ali/);assert.equal(r.discount_card_path,null);
 // (5) arrived card ⋯ «خصم على الزيارة» → «فيزيتا شامل» with the SMS only → 500 → 300
 await reload();card=await openCard(a3);await card.locator('[data-rx-action="visit-discount"]').click();await page.waitForSelector('.rx-modal [data-rbd]');
 await page.locator('.rx-modal label.rbd-chip:has(input[name="discount_kind"][value="vezeeta"])').click();await noCard();
 await page.fill('.rx-modal [data-rbd-proof]',sms('01000000003','Omar Samy'));await page.waitForSelector('.rx-modal [data-rbd-vz-ok]');await save();
 let s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const vis=s.visits.find(v=>v.appointment_id===a3),ord=s.orders.find(o=>o.visit_id===vis.id);
 assert.equal(+ord.discount,40);assert.equal(+ord.price*(1-ord.discount/100),300);
 const dr=(await dbRow('select percent,status,reason from clinic_reception.discount_requests where order_id=$1',[ord.id]))[0];assert.equal(+dr.percent,40);assert.equal(dr.status,'approved');assert.match(dr.reason,/^خصم الحجز: فيزيتا شامل — رسالة فيزيتا/);
 r=(await dbRow('select discount_kind,discount_percent,discount_proof_text from clinic_reception.appointments where id=$1',[a3]))[0];assert.equal(r.discount_kind,'vezeeta');assert.equal(+r.discount_percent,40);assert.match(r.discount_proof_text,/Omar Samy/);
 // (6) server refusals for the same reception user: no message, a message for another phone
 const vis2=s.visits.find(v=>v.appointment_id===a2),ord2=s.orders.find(o=>o.visit_id===vis2.id);
 await assert.rejects(cmd('order_discount',{order_id:ord2.id,discount_kind:'vezeeta'}),/الصق رسالة فيزيتا/);
 await assert.rejects(cmd('order_discount',{order_id:ord2.id,discount_kind:'vezeeta',discount_proof_text:sms('01099999999','X')}),/رقم تليفون المريض/);
 await as(1);const a5=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:tomorrow+'T10:00:00Z'})).id;await as(3);
 await assert.rejects(cmd('booking_discount',{id:a5,discount_kind:'vezeeta'}),/الصق رسالة فيزيتا/);
 // Rule 10: the edit window with the SMS box closes with ✕
 await reload();card=await openCard(a1);await card.locator('[data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal [data-rbd-vz]');
 await page.locator('.rx-modal .modal-close').click();await page.waitForSelector('.rx-modal',{state:'detached',timeout:4000});
 assert(!errors.length,errors.join('\n'));
 console.log('PASS vezeeta SMS only UI (reception, live, real server functions): «تعديل الحجز» + «فيزيتا شامل» → no card number / valid-until / photo, SMS required, non-Shamel refused, Shamel SMS saved (proof, no card); re-edit shows + keeps it; old card row kept on edit (SMS optional); «تعديل / شيل الخصم» SMS replaces the card; «خصم على الزيارة» SMS only 500 → 300 (40%, approved); server refuses vezeeta without the message / with another phone; ✕ closes the edit window.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
