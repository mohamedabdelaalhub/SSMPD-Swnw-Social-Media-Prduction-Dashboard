// «ترتيب الزراير حسب الاستخدام» phase 1 (owner «موافق، ابدأ بكارت الحجز في الريسبشن» 2026-12-03, mockup
// docs/ui-references/mockups/usage-ranked-buttons.html §2): in a real browser on the real reception screen and the real server
// functions (PGlite), as a RECEPTION user in a LIVE workspace:
//   • the card shows up to 3 of its «⋯» buttons out front by state (unconfirmed / confirmed / arrived), the rest in «⋯ المزيد»;
//   • not one button is lost or added versus the old menu (rule 11 / rule 9);
//   • the front buttons work: «تأكيد الحجز» confirms on the server, «تعديل الحجز» and «خصم» open their forms, «ملف المريض» opens;
//   • «⋯ المزيد» has type-to-search (rule 12) with Arabic folding and a ✕ that closes it (rule 10); no overflow at 390.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{for(const width of [1280,390]){
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
 const today=cairoDay(new Date()),at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');let k=100;const key=()=>'62000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 let snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=snap.providers[0].id,service=snap.services.find(s=>s.code==='CONSULT').id,[p1,p2]=snap.patients.map(p=>p.id);
 await db.exec('reset role');await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);await db.query("update clinic_reception.services set price=500 where id=$1",[service]);await as(1);
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('availability',{provider_id:provider,starts_at:at('08:00'),ends_at:at('22:00')});
 const a1=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at('20:00')})).id,a2=(await cmd('book',{patient_id:p2,provider_id:provider,service_id:service,starts_at:at('20:30')})).id;
 await as(3);await cmd('arrive',{id:a2});
 const page=await browser.newPage({viewport:{width,height:950}}),errors=[];page.on('pageerror',e=>errors.push(e.message));page.on('dialog',d=>{errors.push('dialog: '+d.message());d.dismiss();});
 await page.exposeFunction('rxRpc',(n,a)=>rpc(n,a));await page.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><main id="root" style="padding:16px"></main></html>'}));await page.goto('https://reception.test/');
 for(const f of ['styles','finance-cash','reception-workspace','reception-booking-discount','dashboard-glass'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};window.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};window.SSMPDDb={client:{rpc:(n,a)=>rxRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))},receptionWorkspaces:()=>Promise.resolve([{id:'${w}',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('${w}'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 await page.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-booking-discount.js','utf8')});await page.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-workspace.js','utf8')});
 const start=async()=>{await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-rx-section],.rx-tl-week',{timeout:8000});const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();if(!(await page.locator('.rx-tl-week').count())){await page.locator('[data-rx-section="appointments"]').click();}await page.waitForSelector('.rx-tl-week');};
 const actions=id=>page.locator(`[data-tl-card="${id}"] [data-rx-action]`).evaluateAll(l=>l.map(b=>b.dataset.rxAction+'|'+b.textContent).sort());
 // Baseline: the old screen (no reception-card-top.js) — every button sits in «⋯».
 await start();const before1=await actions(a1),before2=await actions(a2);
 assert.equal(await page.locator(`[data-tl-card="${a1}"] footer > [data-rx-action]`).count(),1,'old card: only «تسجيل حضور» out front');
 // With the new file.
 await page.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-card-top.js','utf8')});await start();
 assert.deepEqual(await actions(a1),before1,'booked card: same buttons, nothing lost or added');assert.deepEqual(await actions(a2),before2,'arrived card: same buttons, nothing lost or added');
 const open=async ap=>{const card=page.locator(`[data-tl-card="${ap}"]`);if(await card.isHidden())await page.locator(`[data-tl-open="${ap}"]`).click();await card.waitFor();return card;};
 const front=async ap=>(await open(ap)).locator('footer > .rx-top-btn').evaluateAll(l=>l.map(b=>b.dataset.rxAction));
 // Unconfirmed booking: تأكيد الحجز · تعديل الحجز · ملف المريض out front, «تسجيل حضور» still the one blue button.
 let card=await open(a1);assert.deepEqual(await front(a1),['confirm','reschedule','edit-patient']);
 assert.equal(await card.locator('footer > .btn-primary').textContent(),'تسجيل حضور');
 assert.equal(await card.locator('.rx-tl-rest [data-rx-action="confirm"]').count(),0,'not twice');
 const offs=await card.locator('footer > *').evaluateAll(l=>l.map(e=>{const r=e.getBoundingClientRect();return [e.textContent.trim().slice(0,20),Math.round(r.left),Math.round(r.right)];}));assert(offs.every(o=>o[1]>=0&&o[2]<=width+1),'footer on screen at '+width+': '+JSON.stringify(offs));
 await card.locator('details.rx-tl-rest summary').click();assert(await card.evaluate(c=>c.scrollWidth<=c.clientWidth+1),'open «⋯ المزيد» stays inside the card at '+width);await card.locator('[data-rx-rest-x]').click();
 // «⋯ المزيد»: count, search with Arabic folding, nothing-found line, ✕ closes and clears.
 const rest=card.locator('details.rx-tl-rest');const restN=await rest.locator('[data-rx-action]').count();assert.equal(await rest.locator('.rx-rest-n').textContent(),String(restN));
 await rest.locator('summary').click();assert(await rest.evaluate(d=>d.open));
 await rest.locator('[data-rx-rest-q]').fill('الغاء');const shown=await rest.locator('[data-rx-action]:not([hidden])').evaluateAll(l=>l.map(b=>b.textContent));
 assert.deepEqual(shown,['إلغاء الحجز'],'typing «الغاء» finds «إلغاء الحجز»');
 await rest.locator('[data-rx-rest-q]').fill('zzz');assert(await rest.locator('[data-rx-rest-none]').isVisible(),'nothing-found line');
 await rest.locator('[data-rx-rest-x]').click();assert.equal(await rest.evaluate(d=>d.open),false,'✕ closes');assert.equal(await rest.locator('[data-rx-rest-q]').inputValue(),'','✕ clears the search');
 assert.equal(await rest.locator('[data-rx-action][hidden]').count(),0,'all buttons back after ✕');
 if(process.env.RECEPTION_QA){await rest.locator('summary').click();await card.scrollIntoViewIfNeeded();await page.screenshot({path:process.env.RECEPTION_QA+'/card-top-booked-'+width+'.png'});await rest.locator('[data-rx-rest-x]').click();}
 // Front «تعديل الحجز» opens the edit form; front «ملف المريض» opens the patient file.
 await card.locator('footer > [data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal');assert.match(await page.locator('.rx-modal').innerText(),/تعديل الحجز/);await page.locator('.rx-modal .modal-close').first().click();await page.waitForSelector('.rx-modal',{state:'detached'});
 await page.evaluate(()=>{window.SSMPDDb.receptionPatientBasic=(w,op,p)=>Promise.resolve({id:p.id,name:'مريض تجربة',phone:'01000000000'});});card=await open(a1);await card.locator('footer > [data-rx-action="edit-patient"]').click();
 await page.waitForSelector('.rx-modal');assert.match(await page.locator('.rx-modal').innerText(),/تعديل بيانات المريض/);await page.locator('.rx-modal .modal-close').first().click();await page.waitForSelector('.rx-modal',{state:'detached'});
 // Front «تأكيد الحجز» confirms on the real server; the card then shows the confirmed set.
 card=await open(a1);await card.locator('footer > [data-rx-action="confirm"]').click();
 await page.waitForFunction(ap=>{const c=document.querySelector(`[data-tl-card="${ap}"]`);return c&&c.classList.contains('st-confirmed');},a1);
 snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});assert(snap.appointments.find(x=>x.id===a1).confirmed_at,'confirmed on the server');
 assert.deepEqual(await front(a1),['reschedule','booking-discount','edit-patient']);
 card=await open(a1);assert.equal(await card.locator('.rx-tl-rest [data-rx-action="unconfirm"]').count(),1,'«إلغاء التأكيد» kept in «⋯ المزيد»');
 await card.locator('footer > [data-rx-action="booking-discount"]').click();await page.waitForSelector('.rx-modal [data-rbd]');await page.locator('.rx-modal .modal-close').first().click();await page.waitForSelector('.rx-modal',{state:'detached'});
 // Arrived visit: «خصم على الزيارة» and «ملف المريض» out front («تحصيل» joins them where the collect module is loaded).
 assert.deepEqual(await front(a2),['visit-discount','edit-patient']);
 card=await open(a2);await card.locator('footer > [data-rx-action="visit-discount"]').click();await page.waitForSelector('.rx-modal [data-rbd]');await page.locator('.rx-modal .modal-close').first().click();await page.waitForSelector('.rx-modal',{state:'detached'});
 if(process.env.RECEPTION_QA){card=await open(a2);await card.scrollIntoViewIfNeeded();await page.screenshot({path:process.env.RECEPTION_QA+'/card-top-arrived-'+width+'.png'});}
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);assert.deepEqual(errors,[]);await page.close();await db.close();}
 console.log('PASS reception card top (reception user, live workspace, real server functions, 1280/390): 3 most-used «⋯» buttons out front by state, same button set as before, «تأكيد الحجز» confirms on the server, «تعديل الحجز» / «خصم» / «خصم على الزيارة» / «ملف المريض» open, «⋯ المزيد» search + nothing-found + ✕.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
