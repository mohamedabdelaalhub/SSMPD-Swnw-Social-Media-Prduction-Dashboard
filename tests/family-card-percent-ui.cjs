// Owner 2026-12-13 «الحل التالت لكارت العيلة»: a family that started on the old system picks its CURRENT percent (20/30/40/50) in the
// booking discount box → the screen turns it into old-visit count (next visit = that percent), the family-card image is REQUIRED, and it goes
// to the same approvers as 20261125140000 (nothing applies before approval). Rule 9: real browser, real reception screen, real server
// functions (PGlite), LIVE workspace, reception then financial manager. Sample data only.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
 const today=cairoDay(new Date()),at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');let k=100;const key=()=>'63000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 let snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=snap.providers[0].id,service=snap.services.find(s=>s.code==='CONSULT').id,p1=snap.patients[0].id;
 await db.exec('reset role');await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);await db.query("update clinic_reception.services set price=500 where id=$1",[service]);
 await db.exec("insert into admins values('61000000-0000-4000-8000-000000000009','financial_manager',true)");
 await db.exec(fs.readFileSync('supabase/migrations/20261125140000_family_card_legacy_visits.sql','utf8'));await as(1);
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});await cmd('member',{admin_id:id(9),capabilities:['view']});
 await cmd('availability',{provider_id:provider,starts_at:at('08:00'),ends_at:at('22:00')});
 const a1=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at('20:00')})).id;
 await as(3);
 const page=await browser.newPage({viewport:{width:+(process.env.VW||1280),height:950}}),errors=[];page.on('pageerror',e=>errors.push(e.message));page.on('dialog',d=>{errors.push('dialog: '+d.message());d.dismiss();});
 await page.exposeFunction('rxRpc',(n,a)=>rpc(n,a));await page.exposeFunction('rxAs',n=>as(n));
 await page.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><main id="root"></main></html>'}));await page.goto('https://reception.test/');
 for(const f of ['styles','finance-cash','reception-workspace','reception-booking-discount','reception-legacy-package'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};window.SSMPDRoles={canSeeTab:()=>true,rolesOf:a=>[a.role],hasRole:(a,r)=>a.role===r,hasAnyRole:(a,l)=>l.indexOf(a.role)>=0};window.SSMPDToast={show:m=>{window.lastToast=m;}};window.uploads=[];window.SSMPDDb={client:{storage:{from:b=>({upload:(p,f)=>{window.uploads.push(b+':'+p);return Promise.resolve({data:{path:p},error:null});}})},auth:{getUser:()=>Promise.resolve({data:{user:{id:'u1'}}})},rpc:(n,a)=>rxRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))},receptionWorkspaces:()=>Promise.resolve([{id:'${w}',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('${w}'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 for(const f of ['reception/reception-booking-discount','reception/reception-family-legacy','reception/reception-workspace'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 const render=async()=>{await page.evaluate(()=>{document.querySelector('#root').innerHTML='';SSMPDReception.render(document.querySelector('#root'));});await page.waitForSelector('[data-rx-section], .rx-tl-week',{timeout:8000});const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();};
 const openCard=async ap=>{const card=page.locator(`[data-tl-card="${ap}"]`);if(await card.isHidden())await page.locator(`[data-tl-open="${ap}"]`).click();await card.waitFor();const more=card.locator('details.rx-tl-more');if(!(await more.evaluate(d=>d.open)))await card.locator('.rx-tl-more summary').click();return card;};
 const openFamily=async()=>{await render();if(!(await page.locator('.rx-tl-week').count()))await page.locator('[data-rx-section="appointments"]').click();await page.waitForSelector('.rx-tl-week');
  const card=await openCard(a1);await card.locator('[data-rx-action="booking-discount"]').click();await page.waitForSelector('.rx-modal [data-rbd]');
  await page.locator('.rx-modal label.rbd-chip:has(input[name="discount_kind"][value="family"])').click();await page.waitForSelector('.rx-modal [data-rbd-legacy]');};

 // 1) reception: «العيلة وصلت لنسبة كام» 30% → 2 old visits (no new-system family visit yet), card image required, sent for approval
 await openFamily();assert.equal((await page.locator('.rx-modal .rbd-st.now').textContent()).trim(),'10٪');
 await page.locator('.rx-modal [data-rbd-legacy-open]').click();
 const chips=page.locator('.rx-modal [data-rbd-lg-pct]');assert.deepEqual(await chips.allTextContents(),['20٪','30٪','40٪','50٪']);
 await page.locator('.rx-modal [data-rbd-lg-pct="30"]').click();
 assert.equal(await page.inputValue('.rx-modal [data-rbd-lg-n]'),'2','30% → 2 old visits');
 assert.equal(await page.locator('.rx-modal [data-rbd-lg-pct="30"]').getAttribute('aria-pressed'),'true');
 assert.match(await page.locator('.rx-modal [data-rbd-lg-pct-note]').textContent(),/= 2 زيارة قديمة → الزيارة الجاية بخصم 30٪ بعد الاعتماد/);
 assert.match(await page.inputValue('.rx-modal [data-rbd-lg-why]'),/ووصلت 30٪/,'reason prefilled');
 // a note alone is NOT enough on this path: the family-card image is required
 await page.fill('.rx-modal [data-rbd-lg-note]','دفتر الاستقبال صفحة 3');
 await page.locator('.rx-modal [data-rbd-lg-go]').click();assert.match(await page.locator('.rx-modal [data-rbd-lg-up]').textContent(),/ارفع صورة كارت العيلة — إجباري/);
 assert.equal(await page.locator('.rx-modal [data-rbd-legacy-pending]').count(),0,'nothing sent without the card');
 await page.setInputFiles('.rx-modal [data-rbd-lg-f]',{name:'card.jpg',mimeType:'image/jpeg',buffer:Buffer.from([0xff,0xd8,0xff,0xd9])});
 await page.waitForFunction(()=>/اترفع ✓/.test(document.querySelector('.rx-modal [data-rbd-lg-up]').textContent));
 assert.match((await page.evaluate(()=>window.uploads))[0],/^booking-discount-cards:/,'uploaded to the card bucket');
 if(process.env.SHOT)await page.locator('.rx-modal [data-rbd-fam]').screenshot({path:process.env.SHOT+'/family-percent-enter.png'});
 await page.locator('.rx-modal [data-rbd-lg-go]').click();await page.waitForSelector('.rx-modal [data-rbd-legacy-pending]');
 assert.match(await page.locator('.rx-modal [data-rbd-legacy-pending]').textContent(),/2 زيارة مستنية الاعتماد/);
 assert.equal((await page.locator('.rx-modal .rbd-st.now').textContent()).trim(),'10٪','pending does not count');
 await db.exec('reset role');const row=(await db.query("select visits, proof_path, reason from clinic_reception.family_legacy_visits order by created_at desc limit 1")).rows[0];await as(3);
 assert.equal(row.visits,2);assert.ok(row.proof_path,'card path stored as the proof');assert.match(row.reason,/30٪/);
 await page.locator('.rx-modal [data-rx-cancel]').click();
 // typing the count by hand still works and clears the chip choice (and its card requirement)
 // 2) financial manager approves (same approvers as before)
 await page.evaluate(()=>{window.SSMPDAuth.currentAdmin={id:'fm',role:'financial_manager'};});await page.evaluate(()=>rxAs(9));await render();
 await page.waitForSelector('[data-rfl-approvals] [data-rfl-ok]');await page.locator('[data-rfl-approvals] [data-rfl-ok]').click();await page.waitForSelector('[data-rfl-approvals]',{state:'detached'});
 // 3) reception: next family visit 30%, booking saves 30%
 await page.evaluate(()=>{window.SSMPDAuth.currentAdmin={id:'rec',role:'reception'};});await page.evaluate(()=>rxAs(3));await openFamily();
 await page.waitForSelector('.rx-modal [data-rbd-legacy-approved]');assert.equal((await page.locator('.rx-modal .rbd-st.now').textContent()).trim(),'30٪');
 // manual edit clears the chip: open the edit box, pick 50%, then type another count
 await page.locator('.rx-modal [data-rbd-legacy-open]').click();await page.locator('.rx-modal [data-rbd-lg-pct="50"]').click();
 assert.equal(await page.inputValue('.rx-modal [data-rbd-lg-n]'),'4');
 await page.fill('.rx-modal [data-rbd-lg-n]','6');await page.locator('.rx-modal [data-rbd-lg-n]').dispatchEvent('input');
 assert.equal(await page.locator('.rx-modal [data-rbd-lg-pct="50"]').getAttribute('aria-pressed'),'false','typing by hand clears the chip');
 assert.equal((await page.locator('.rx-modal [data-rbd-lg-pct-note]').textContent()).trim(),'');
 if(process.env.SHOT)await page.locator('.rx-modal [data-rbd-fam]').screenshot({path:process.env.SHOT+'/family-percent-approved.png'});
 await page.locator('.rx-modal [data-rx-cancel]').click();
 assert(!errors.length,errors.join('\n'));
 console.log('PASS family card percent (option 3, live): reception picks 30% → 2 old visits + card image required → pending (still 10%) → financial manager approves → next visit 30%; typing the count by hand still works.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
