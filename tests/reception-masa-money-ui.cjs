// ci:fast
// «من ماسا» (20261215520000 + reception-masa-money.js) in a real browser on the REAL reception screen and server functions (PGlite), as a
// RECEPTION user in a LIVE workspace. clinic_reception_masa_money is answered with synthetic items (the RPC itself: masa-money-on-card-sql.cjs):
//   • the booked appointment's card shows «من ماسا: 1,000 − خصم 300 = 700 · اتدفع 700 نقدي (إيصال 5001)»;
//   • the toolbar shows «من ماسا (2) · 1 مش محجوزين هنا»; it opens the list (the not-booked one first, with Masa's reason), search by file /
//     receipt filters (rule 12), ✕ closes (rule 10), Esc closes;
//   • money hidden → the card line has no amounts; no horizontal overflow at 390; no page errors.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{for(const [width,hidden] of [[1280,false],[390,false],[1280,true]]){
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in']);
 const today=cairoDay(new Date()),at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');let k=100;const key=()=>'62000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 let snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});const provider=snap.providers[0].id,service=snap.services.find(s=>s.code==='CONSULT').id,p1=snap.patients[0].id;
 await db.exec('reset role');await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);await as(1);
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});await cmd('availability',{provider_id:provider,starts_at:at('08:00'),ends_at:at('22:00')});
 const a1=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at('20:00')})).id;await as(3);
 const items=[{official_booking_id:'B1',appointment_id:a1,day:today,doctor:'د. تجربة',masa_patient_id:'90001',patient_name:'مريض تجريبي أ',invoice:hidden?{invoice_no:'9001'}:{invoice_no:'9001',price:1000,discount:300,net:700,paid:700,remaining:0},
   receipts:[{receipt_no:'5001',lines:hidden?[{method:'cash',label:'نقدي'}]:[{method:'cash',label:'نقدي',amount:700}],...(hidden?{}:{amount:700})}],...(hidden?{}:{paid_total:700})},
  {official_booking_id:'B2',day:today,doctor:'دكتور ماسا 2',masa_patient_id:'90002',patient_name:'مريض تجريبي ب',booking:{state:'skipped',reason:'محجوزله على السيستم',day_only:true},same_day:[{appointment_id:a1,starts_at:at('20:00'),status:'booked',doctor:'د. تجربة'}],
   receipts:[{receipt_no:'5002',lines:hidden?[{method:'cash',label:'نقدي'},{method:'card',label:'فيزا'}]:[{method:'cash',label:'نقدي',amount:500},{method:'card',label:'فيزا',amount:200}],...(hidden?{}:{amount:700})}],...(hidden?{}:{paid_total:700})}];
 const page=await browser.newPage({viewport:{width,height:950}}),errors=[];page.on('pageerror',e=>errors.push(e.message));page.on('dialog',d=>{errors.push('dialog: '+d.message());d.dismiss();});
 let mmCalls=0;
 await page.exposeFunction('rxRpc',(n,a)=>{if(n==='clinic_reception_masa_money'){mmCalls++;assert.equal(a.p_workspace,w);return Promise.resolve({items,money_hidden:hidden,from:a.p_from,to:a.p_to});}return rpc(n,a);});
 await page.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><main id="root" style="padding:16px"></main></html>'}));await page.goto('https://reception.test/');
 for(const f of ['styles','reception-workspace','reception-masa-money'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};window.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};window.SSMPDDb={client:{rpc:(n,a)=>rxRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))},receptionWorkspaces:()=>Promise.resolve([{id:'${w}',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('${w}'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 for(const f of ['reception-workspace','reception-masa-money'])await page.addScriptTag({content:fs.readFileSync('assets/js/reception/'+f+'.js','utf8')});
 await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-rx-section],.rx-tl-week',{timeout:8000});
 const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();if(!(await page.locator('.rx-tl-week').count()))await page.locator('[data-rx-section="appointments"]').click();await page.waitForSelector('.rx-tl-week');
 const card=page.locator(`[data-tl-card="${a1}"]`);if(await card.isHidden())await page.locator(`[data-tl-open="${a1}"]`).click();await card.waitFor();
 const line=card.locator('[data-masa-money="B1"]');await line.waitFor({timeout:5000});const t=await line.textContent();
 const other=card.locator('[data-masa-money="B2"]');await other.waitFor({timeout:5000});assert.match(await other.textContent(),/من حجز ماسا تاني لنفس المريض/,'skipped booking of the same patient goes on the one same-day card');
 if(!hidden)assert.match(await other.textContent(),/اتدفع 500 نقدي \+ 200 فيزا \(إيصال 5002\)/);
 if(hidden){assert.doesNotMatch(t,/1,000|700|300/,'no amounts when money is hidden');assert.match(t,/فاتورة 9001/);assert.match(t,/إيصال 5001/);}
 else assert.equal(t,'من ماسا: 1,000 − خصم 300 = 700 · اتدفع 700 نقدي (إيصال 5001)');
 assert(mmCalls>=1);
 const btn=page.locator('[data-masa-list]');await btn.waitFor();assert.equal((await btn.textContent()).trim(),'من ماسا (2) · 1 مش محجوزين هنا');
 await btn.click();const panel=page.locator('[data-masa-panel]');await panel.waitFor();
 const rows=panel.locator('[data-masa-item]');assert.equal(await rows.count(),2);assert.match(await rows.nth(0).textContent(),/مش محجوز هنا — محجوزله على السيستم/,'not-booked one first');assert.match(await rows.nth(0).textContent(),/اتحط على زيارة نفس المريض: /);
 if(!hidden)assert.match(await rows.nth(0).textContent(),/اتدفع 500 نقدي \+ 200 فيزا \(إيصال 5002\)/);
 await panel.locator('[data-masa-search]').fill('٩٠٠٠١');assert.equal(await rows.nth(0).isHidden(),true);assert.equal(await rows.nth(1).isVisible(),true,'search by file (Arabic digits)');
 await panel.locator('[data-masa-search]').fill('5002');assert.equal(await rows.nth(0).isVisible(),true);assert.equal(await rows.nth(1).isHidden(),true,'search by receipt');
 const over=await page.evaluate(()=>document.documentElement.scrollWidth-window.innerWidth);assert(over<=1,'no overflow at '+width+': '+over);
 if(width===390)await page.screenshot({path:'/tmp/masa-money-390.png'});
 await panel.locator('[data-masa-close]').click();assert.equal(await panel.count(),0,'✕ closes');
 await btn.click();await page.locator('[data-masa-panel]').waitFor();await page.keyboard.press('Escape');assert.equal(await page.locator('[data-masa-panel]').count(),0,'Esc closes');
 assert.deepEqual(errors,[],'no page errors');await page.close();
 }console.log('PASS «من ماسا»: card line with price / discount / net / paid / receipt; toolbar count with the not-booked ones; list (not-booked first, reason), search by file / receipt, ✕ and Esc; money hidden = no amounts; 390 fits');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
