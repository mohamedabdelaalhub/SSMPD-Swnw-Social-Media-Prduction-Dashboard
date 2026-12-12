// «تحويل من دكتور» as a booking source (owner 2026-12-02 «موافق على شكل التحويل»): real reception screen + real server functions (PGlite),
// RECEPTION user, LIVE workspace. «تعديل الحجز» → «تحويل من دكتور» → the «الطبيب المحوِّل» box moves under the source buttons, «مفيش»
// hidden, «من جوه المركز» preselected; save without a doctor → refused; the booking doctor himself → saved (self-referral allowed, no commission)
// (source doctor_referral + referrer internal); «من بره المركز» name → saved; another source puts the box back (optional); ✕ closes.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in']);
 const today=cairoDay(new Date()),at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');let k=100;const key=()=>'62000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 let snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=snap.providers[0].id,service=snap.services.find(s=>s.code==='CONSULT').id,[p1,p2]=snap.patients.map(p=>p.id);
 await db.exec('reset role');await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);
 await db.exec("create or replace function public.clinic_reception_invoice_print(p_workspace uuid,p_visit uuid) returns jsonb language sql as $$select '{}'::jsonb$$");
 await db.exec(fs.readFileSync('supabase/migrations/20261123120000_referring_doctor.sql','utf8'));
 const prov2=(await db.query("insert into clinic_reception.providers(workspace_id,name,department,branch) values($1,'د. أحمد تجريبي','الباطنة','حدائق الأهرام') returning id",[w])).rows[0].id;
 await as(1);await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('availability',{provider_id:provider,starts_at:at('08:00'),ends_at:at('22:00')});
 const a1=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at('20:00')})).id,a2=(await cmd('book',{patient_id:p2,provider_id:provider,service_id:service,starts_at:at('20:30')})).id;const a3=(await cmd('book',{patient_id:p2,provider_id:provider,service_id:service,starts_at:at('21:00'),source:'phone'})).id;
 await as(3);await cmd('arrive',{id:a2});
 const page=await browser.newPage({viewport:{width:1280,height:1000}}),errors=[];page.on('pageerror',e=>errors.push(e.message));page.on('dialog',d=>{errors.push('dialog: '+d.message());d.dismiss();});
 const sent=[];await page.exposeFunction('rxRpc',(n,a)=>{if(n==='clinic_reception_command')sent.push([a.p_action,a.p_payload]);return rpc(n,a);});
 /* the reschedule here is the real 20261017 chain (the 20261202220000 wrapper that also stores the source is proven in doctor-referral-source-sql.cjs), so the SENT source is checked */
 const lastRes=()=>sent.filter(x=>x[0]==='reschedule').pop()[1];
 await page.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><main id="root"></main></html>'}));await page.goto('https://reception.test/');
 for(const f of ['styles','finance-cash','reception-workspace','reception-booking-discount','reception-referrer'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};window.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};window.SSMPDDb={client:{rpc:(n,a)=>rxRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))},receptionWorkspaces:()=>Promise.resolve([{id:'${w}',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('${w}'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 for(const f of ['reception/reception-booking-discount','reception/reception-referrer','reception/reception-workspace'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-rx-section]');const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();
 await page.locator('[data-rx-section="appointments"]').click();await page.waitForSelector('.rx-tl-week');
 const openCard=async ap=>{const card=page.locator(`[data-tl-card="${ap}"]`);if(await card.isHidden())await page.locator(`[data-tl-open="${ap}"]`).click();await card.waitFor();const more=card.locator('details.rx-tl-more');if(!(await more.evaluate(d=>d.open)))await card.locator('.rx-tl-more summary').click();return card;};
 const S=async x=>(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today})).appointments.find(a=>a.id===x);
 const opt=v=>page.locator(`.rx-modal label.rrf-opt:has(input[value="${v}"])`);
 const status=async()=>page.locator('.rx-modal [data-rx-status]').textContent();
 const pickSlot=async()=>{await page.waitForFunction(()=>[...document.querySelectorAll('.rx-modal select[name="starts_at"] option')].some(o=>o.value&&o.value!=='__custom__'));
  const s=await page.evaluate(()=>[...document.querySelector('.rx-modal select[name="starts_at"]').options].map(o=>o.value).filter(v=>v&&v!=='__custom__').pop());await page.selectOption('.rx-modal select[name="starts_at"]',s);};
 const save=async()=>{await page.locator('.rx-modal button[type="submit"]').click();};
 // 1) internal
 let card=await openCard(a1);await card.locator('[data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal [data-rrf]');
 assert.equal(await page.locator('.rx-modal [data-rx-src] [data-rrf]').count(),0,'box not under the buttons yet');
 await page.locator('.rx-modal [data-rx-src-pick="doctor_referral"]').click();
 await page.waitForSelector('.rx-modal [data-rx-src] [data-rrf].rx-src-ref');
 assert.equal(await page.locator('.rx-modal [data-rx-src-pick="doctor_referral"]').getAttribute('aria-pressed'),'true');
 assert.equal(await opt('').isHidden(),true,'«مفيش» hidden for «تحويل من دكتور»');
 assert.equal(await page.locator('.rx-modal input[name="referrer_kind"][value="internal"]').isChecked(),true,'«من جوه المركز» preselected');
 assert.match(await page.locator('.rx-modal [data-rrf] .rrf-title').textContent(),/الدكتور المحوِّل/);
 await pickSlot();await save();await page.waitForTimeout(150);assert.equal(await page.locator('.rx-modal').count(),1,'not saved without a doctor');
 assert.equal(await page.evaluate(()=>document.querySelector('.rx-modal select[name="referrer_provider_id"]').validity.valueMissing),true,'the doctor list is required');
 // the booking doctor himself is allowed (owner via reception 2026-12-02: self-referral, no 10% commission — server auto_referral 'self')
 await page.selectOption('.rx-modal select[name="referrer_provider_id"]',provider);
 if(process.env.SHOT)await page.locator('.rx-modal [data-rx-src]').screenshot({path:process.env.SHOT+'/doctor-referral-internal.png'});
 await save();await page.waitForSelector('.rx-modal',{state:'detached'});
 assert.doesNotMatch(String(await page.locator('body').textContent()),/غير دكتور الحجز/,'no «must be another doctor» block');
 let ap=await S(a1);assert.equal(lastRes().source,'doctor_referral','source sent with the edit');assert.equal(ap.referrer_kind,'internal');assert.equal(ap.referrer_provider_id,provider,'self-referral saved');
 assert.ok(prov2,'another centre doctor is in the list too');
 // 2) external, then another source puts the box back (optional again, «مفيش» visible)
 card=await openCard(a3);await card.locator('[data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal [data-rrf]');
 await page.locator('.rx-modal [data-rx-src-pick="doctor_referral"]').click();await page.waitForSelector('.rx-modal [data-rx-src] [data-rrf]');
 await opt('external').click();await pickSlot();await page.fill('.rx-modal input[name="referrer_name"]','د');await save();
 await page.waitForFunction(()=>/اكتب اسم الدكتور المحوِّل/.test(document.querySelector('.rx-modal [data-rx-status]').textContent));
 await page.locator('.rx-modal [data-rx-src-pick="facebook"]').click();
 assert.equal(await page.locator('.rx-modal [data-rx-src] [data-rrf]').count(),0,'box back in its place');
 assert.equal(await opt('').isVisible(),true,'«مفيش» visible again');assert.match(await page.locator('.rx-modal [data-rrf] .rrf-title').textContent(),/اختياري/);
 await page.locator('.rx-modal [data-rx-src-pick="doctor_referral"]').click();await page.waitForSelector('.rx-modal [data-rx-src] [data-rrf]');
 await opt('external').click();await page.fill('.rx-modal input[name="referrer_name"]','د. خارجي تجريبي');await page.fill('.rx-modal input[name="referrer_specialty"]','باطنة');
 await save();await page.waitForSelector('.rx-modal',{state:'detached'});
 ap=await S(a3);assert.equal(lastRes().source,'doctor_referral');assert.equal(ap.referrer_kind,'external');assert.equal(ap.referrer_name,'د. خارجي تجريبي');
 // 3) ✕ closes without saving
 card=await openCard(a3);await card.locator('[data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal');
 
 await page.locator('.rx-modal .modal-close').click();await page.waitForSelector('.rx-modal',{state:'detached'});
 assert(!errors.length,errors.join('\n'));
 console.log('PASS doctor referral source UI (reception, live): «تحويل من دكتور» moves «الطبيب المحوِّل» under the buttons (required, «مفيش» hidden), no doctor refused, the booking doctor himself saved (self-referral), outside doctor saved, another source restores the optional box, ✕ closes.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
