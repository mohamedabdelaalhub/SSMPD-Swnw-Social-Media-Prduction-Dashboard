// ci:fast
// «إعلان» as a booking source (owner 2026-12-13): the real reception booking screen (live workspace, RECEPTION user). «إعلان» shows the ad-code box + «اعمل ليد من الحجز»;
// save without a code is blocked; with a code the SENT payload has ad_code + make_lead; another source hides and clears the box; editing a booking never shows it; ✕ closes.
// (the server side — matching, attribution, lead, no duplicate lead — is proven in tests/ad-booking-source-live-rollback.sql.)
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
 const save=async()=>{await page.locator('.rx-modal button[type="submit"]').click();};
 // 1) «إعلان» is one of the source buttons, the box is hidden until it is picked
 await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector('.rx-modal [data-rx-src]');
 assert.equal(await page.locator('.rx-modal [data-rx-src-pick="ad"]').count(),1,'«إعلان» button exists');
 assert.match(await page.locator('.rx-modal [data-rx-src-pick="ad"]').textContent(),/إعلان/);
 assert.equal(await page.locator('.rx-modal [data-rx-src-ad]').isHidden(),true,'box hidden before picking');
 assert.equal(await page.locator('.rx-modal input[name="ad_code"]').isDisabled(),true,'disabled while hidden (not sent)');
 // 2) pick it → the code box + the checkbox appear, the code is required
 await page.locator('.rx-modal [data-rx-src-pick="ad"]').click();await page.waitForSelector('.rx-modal [data-rx-src-ad]:not([hidden])');
 assert.equal(await page.locator('.rx-modal [data-rx-src-pick="ad"]').getAttribute('aria-pressed'),'true');
 assert.equal(await page.locator('.rx-modal input[name="ad_code"]').isEnabled(),true);
 assert.equal(await page.evaluate(()=>document.querySelector('.rx-modal input[name="ad_code"]').required),true,'code required');
 assert.match(await page.locator('.rx-modal [data-rx-src-ad]').textContent(),/اعمل ليد من الحجز/);
 assert.equal(await page.locator('.rx-modal input[name="make_lead"]').isChecked(),false,'unchecked by default');
 if(process.env.SHOT)await page.locator('.rx-modal [data-rx-src]').screenshot({path:process.env.SHOT+'/ad-booking-source.png'});
 // 3) another source hides the box and clears it; back to «إعلان» it is empty
 await page.fill('.rx-modal input[name="ad_code"]','PHY1');await page.locator('.rx-modal input[name="make_lead"]').check();
 await page.locator('.rx-modal [data-rx-src-pick="facebook"]').click();
 assert.equal(await page.locator('.rx-modal [data-rx-src-ad]').isHidden(),true,'hidden for another source');
 assert.equal(await page.locator('.rx-modal input[name="ad_code"]').isDisabled(),true);
 await page.locator('.rx-modal [data-rx-src-pick="ad"]').click();
 assert.equal(await page.locator('.rx-modal input[name="ad_code"]').inputValue(),'','cleared');assert.equal(await page.locator('.rx-modal input[name="make_lead"]').isChecked(),false);
 // 4) save with no code → the browser blocks it, nothing sent
 const before=sent.length;await save();await page.waitForTimeout(150);
 assert.equal(await page.locator('.rx-modal').count(),1,'not saved without a code');assert.equal(sent.length,before,'nothing sent without a code');
 assert.equal(await page.evaluate(()=>document.querySelector('.rx-modal input[name="ad_code"]').validity.valueMissing),true);
 // 4b) a full booking with a code + «اعمل ليد من الحجز» → the SENT 'book' payload carries both (the server wrapper strips them and records the booking)
 await page.selectOption('.rx-modal select[name="patient_id"]',p2);
 await page.waitForFunction(()=>document.querySelector('.rx-modal select[name="service_id"]')&&document.querySelector('.rx-modal select[name="service_id"]').options.length>1);
 await page.evaluate(([sv,pv])=>{const f=document.querySelector('.rx-modal form');f.elements.service_id.value=sv;f.elements.service_id.dispatchEvent(new Event('change',{bubbles:true}));f.elements.provider_id.value=pv;f.elements.provider_id.dispatchEvent(new Event('change',{bubbles:true}));},[service,provider]);
 await page.fill('.rx-modal input[name="ad_code"]','phy1');await page.locator('.rx-modal input[name="make_lead"]').check();
 await page.waitForFunction(()=>[...document.querySelectorAll('.rx-modal select[name="starts_at"] option')].some(o=>o.value&&o.value!=='__custom__'));
 await page.evaluate(()=>{const s=document.querySelector('.rx-modal select[name="starts_at"]');s.value=[...s.options].map(o=>o.value).filter(v=>v&&v!=='__custom__').pop();s.dispatchEvent(new Event('change',{bubbles:true}));});
 await save();await page.waitForTimeout(800);
 const bk=sent.filter(x=>x[0]==='book').pop();
 assert.ok(bk,'the booking was sent');assert.equal(bk[1].source,'ad');assert.equal(bk[1].ad_code,'phy1');assert.ok(bk[1].make_lead,'make_lead sent');
 if(await page.locator('.rx-modal').count())await page.locator('.rx-modal .modal-close').click();
 await page.waitForSelector('.rx-modal',{state:'detached'});
 // 6) editing an existing booking: «إعلان» never shows the box (the code is only for a new booking)
 const card=page.locator(`[data-tl-card="${a1}"]`);if(await card.isHidden())await page.locator(`[data-tl-open="${a1}"]`).click();await card.waitFor();
 const more=card.locator('details.rx-tl-more');if(await more.count())await more.first().evaluate(d=>d.open=true);
 await card.locator('[data-rx-action="reschedule"]').click();await page.waitForSelector('.rx-modal [data-rx-src]');
 await page.locator('.rx-modal [data-rx-src-pick="ad"]').click();
 assert.equal(await page.locator('.rx-modal [data-rx-src-ad]').isHidden(),true,'no code box when editing');
 await page.locator('.rx-modal .modal-close').click();await page.waitForSelector('.rx-modal',{state:'detached'});
 assert(!errors.length,errors.join('\n'));
 console.log('PASS ad booking source UI (reception, live): «إعلان» button, code box + «اعمل ليد من الحجز» appear, code required, another source clears it, edit mode never shows it, ✕ closes.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
