// ci:fast
// «عداد الضغطات» (owner «طبق عداد الضغطات» 2026-12-14, item 6) on the reception booking card (reception-card-top.js): in a real browser
// on the real reception screen and the real server functions (PGlite), as a RECEPTION user in a LIVE workspace:
//   • a new user (fewer than MIN_CLICKS presses) keeps the approved state order out front;
//   • after enough presses the 3 front buttons are HIS most-pressed ones; the rest stay in «⋯ المزيد»; the button set never changes;
//   • a press on a front or «⋯ المزيد» button is counted for that user only (another user keeps the state order);
//   • «رجّع الترتيب الأصلي» clears his counts and the state order comes back; no overflow at 390.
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
 await page.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-card-top.js','utf8')});await start();
 const open=async ap=>{const card=page.locator(`[data-tl-card="${ap}"]`);if(await card.isHidden())await page.locator(`[data-tl-open="${ap}"]`).click();await card.waitFor();return card;};
 const front=async ap=>(await open(ap)).locator('footer > .rx-top-btn').evaluateAll(l=>l.map(b=>b.dataset.rxAction));
 const store=()=>page.evaluate(()=>JSON.parse(localStorage.getItem('ssmpd.rxCardUse.rec')||'{}'));
 const MIN=await page.evaluate(()=>SSMPDRxCardTop.MIN_CLICKS);assert.equal(MIN,10);
 // new user: the approved order
 const base=await actions(a1);assert.deepEqual(await front(a1),['confirm','reschedule','edit-patient']);
 let card=await open(a1);assert.equal(await card.locator('[data-rx-rest-mine]').count(),0,'no «حسب استخدامك» line yet');
 const rest=await card.locator('.rx-tl-rest [data-rx-action]').evaluateAll(l=>l.map(b=>b.dataset.rxAction));assert(rest.length>=2,'menu has buttons');
 const [x1,x2]=rest.slice(-2);
 // his counts: two «⋯ المزيد» buttons he uses a lot + a little «confirm»
 await page.evaluate(([x1,x2])=>localStorage.setItem('ssmpd.rxCardUse.rec',JSON.stringify({[x1]:6,[x2]:4,confirm:1})),[x1,x2]);await start();
 assert.deepEqual(await front(a1),[x1,x2,'confirm'],'front = his most pressed, ties keep the state order');
 assert.deepEqual(await actions(a1),base,'same buttons, nothing lost or added');
 card=await open(a1);assert.equal(await card.locator('.rx-tl-rest [data-rx-action="reschedule"]').count(),1,'«تعديل الحجز» tucked in «⋯ المزيد», not removed');
 assert.equal(await card.locator(`.rx-tl-rest [data-rx-action="${x1}"]`).count(),0,'not twice');
 // a press in «⋯ المزيد» is counted
 await card.locator('details.rx-tl-rest summary').click();assert(await card.locator('[data-rx-rest-mine]').isVisible(),'«مترتبة حسب استخدامك» line');
 await card.locator('.rx-tl-rest [data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal');await page.locator('.rx-modal .modal-close').first().click();await page.waitForSelector('.rx-modal',{state:'detached'});
 assert.equal((await store()).reschedule,1,'press counted');
 // a front press is counted too
 card=await open(a1);const before=(await store()).confirm;await card.locator('footer > [data-rx-action="confirm"]').click();
 await page.waitForFunction(ap=>{const c=document.querySelector(`[data-tl-card="${ap}"]`);return c&&c.classList.contains('st-confirmed');},a1);
 assert.equal((await store()).confirm,before+1,'front press counted');
 // another user on the same device: his own (empty) counts → the approved order
 await page.evaluate(()=>{window.SSMPDAuth.currentAdmin.id='rec2';});await start();assert.deepEqual(await front(a1),['reschedule','booking-discount','edit-patient'],'other user: state order');
 await page.evaluate(()=>{window.SSMPDAuth.currentAdmin.id='rec';});await start();
 if(process.env.RECEPTION_QA){card=await open(a1);await card.locator('details.rx-tl-rest summary').click();await card.scrollIntoViewIfNeeded();await page.screenshot({path:process.env.RECEPTION_QA+'/card-counter-'+width+'.png'});await card.locator('[data-rx-rest-x]').click();}
 // «رجّع الترتيب الأصلي»
 card=await open(a1);assert.notDeepEqual(await front(a1),['reschedule','booking-discount','edit-patient']);
 await card.locator('details.rx-tl-rest summary').click();await card.locator('[data-rx-rest-reset]').click();
 await page.waitForFunction(()=>localStorage.getItem('ssmpd.rxCardUse.rec')===null);
 await page.waitForFunction(ap=>{const c=document.querySelector(`[data-tl-card="${ap}"]`);return c&&!c.querySelector('[data-rx-rest-mine]');},a1);
 assert.deepEqual(await front(a1),['reschedule','booking-discount','edit-patient'],'reset → state order back');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);assert.deepEqual(errors,[]);await page.close();await db.close();}
 console.log('PASS «عداد الضغطات» on the reception card (reception user, live workspace, real server functions, 1280/390): state order until 10 presses, then his most-pressed out front with the same button set, front + «⋯ المزيد» presses counted per user, another user unaffected, «رجّع الترتيب الأصلي» restores.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
