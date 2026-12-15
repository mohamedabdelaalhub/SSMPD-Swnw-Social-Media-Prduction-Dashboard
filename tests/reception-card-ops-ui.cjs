// ci:fast
// البند 7 (owner 2026-12-13 option «ب»): assets/js/reception/reception-card-ops.js — the next «تشغيل اليوم» step on the reception booking
// card. Real Chromium, every index.html stylesheet, the REAL today layers (the same as tests/today-booking-details-ui.cjs); the reception
// shell is reduced to its context (SSMPDReception.ctx) + one opened booking card per appointment, as reception-workspace.js draws it.
// Rule 9: pressed as reception in a LIVE workspace — «نادي» runs clinic_reception_journey_command 'call' after the board's own confirm,
// «بدأ الكشف» → 'consultation_start', «إنهاء الزيارة» → 'visit_complete' (the board's confirm), «حصّل» opens the board's collect.
// No row: a booked (not arrived) card, a trial workspace, customer service (the board shows it none of these). Rule 10: the confirm has
// ✕ and «تراجع». «تشغيل اليوم» untouched: the buttons are the board's own (same labels, same ids). Phone 390 + 1280: nothing sideways.
const fs=require('fs'),os=require('os'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const ROOT=path.resolve(__dirname,'..'),idx=fs.readFileSync(path.join(ROOT,'index.html'),'utf8'),css=[...idx.matchAll(/href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]);
if(!css.includes('assets/css/reception-card-ops.css'))css.push('assets/css/reception-card-ops.css');
const LAYERS=['latin-digits','today/today-operations','today/today-operations-consistency','today/today-operations-display','today/today-operations-unified','today/today-operations-finalize','today/today-operations-queue','reception/reception-card-ops'];
const SHOTS=process.env.SHOTS||'';
async function page(browser,{role,width,mode}){
 const p=await browser.newPage({viewport:{width,height:width<500?844:900},deviceScaleFactor:SHOTS?2:1,timezoneId:'Africa/Cairo'});const errs=[];p.on('pageerror',e=>errs.push(e.message));p.errs=errs;
 const file=path.join(fs.mkdtempSync(path.join(os.tmpdir(),'bco-')),'page.html');
 fs.writeFileSync(file,'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><base href="file://'+ROOT+'/">'+css.map(h=>'<link rel="stylesheet" href="'+h+'">').join('')+'</head><body class="calm"><div id="view-container" style="padding:12px;display:block;min-width:0;width:auto"><main id="host" style="display:block;min-width:0;width:auto;max-width:100%"></main></div></body></html>');
 await p.goto('file://'+file);
 await p.evaluate(({role,mode})=>{/* midday of TODAY in Cairo (never «yesterday» right after midnight) */const at=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date())+'T10:00:00Z';
  const ap=(id,q,extra)=>Object.assign({id,patient_id:'p-'+id,patient_name:'مريض تجربة '+id,file_no:'F-'+id,phone:'01000000001',provider_id:'d1',provider_name:'د. تجريبي',department:'جلدية',service_name:'كشف',starts_at:at,queue_status:q,priority:0,wait_minutes:5,can_view_finance:true,patient_due:0,patient_payable_total:300,patient_paid:0,due_invoices:[]},extra||{});
  window.__snap={day:new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date()),settings:{},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],
   appointments:[ap('a1','waiting',{visit_id:'v1'}),ap('a2','called',{visit_id:'v2'}),ap('a3','in_service',{visit_id:'v3'}),ap('a4','completed',{visit_id:'v4',patient_due:300,due_invoices:[{id:'i4',due:300}]}),ap('a5','expected')]};
  window.__calls=[];window.SSMPDAuth={currentAdmin:{id:'u1',role}};window.SSMPDRoles={rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>(l||[]).includes(role)};
  window.SSMPDToast={show:(m)=>window.__calls.push(['toast',m])};
  window.SSMPDDb={client:{rpc:async(n,args)=>{window.__calls.push([n,args]);if(n==='clinic_reception_journey_hub_snapshot')return {data:JSON.parse(JSON.stringify(window.__snap)),error:null};
   if(n==='clinic_reception_journey_command')return {data:{ok:true},error:null};
   if(n==='clinic_reception_journey_prepare_finish')return {data:{ready:true,open_orders:[]},error:null};
   if(n==='clinic_reception_queue')return {data:args.p_action==='state'?{rooms:[],doctors:[],departments:[],dept_tickets:[],calls:[]}:{bookings:[]},error:null};return {data:{bookings:[],rows:[]},error:null};}}};
  const esc=v=>String(v).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
  /* same markup / submit behaviour as the reception modal() (reception-workspace.js): ✕, «تراجع», submit runs the handler with the form values */
  const modal=(title,body,run,_x,o)=>{if(document.querySelector('.rx-modal'))return null;o=o||{};const r=document.createElement('div');r.className='modal-backdrop rx-modal';r.innerHTML='<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3>'+esc(title)+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form">'+body+'<footer><button class="btn btn-primary" type="submit">'+esc(o.ok||'حفظ')+'</button><button class="btn" type="button" data-rx-cancel>'+esc(o.cancel||'إلغاء')+'</button></footer></form></section>';document.body.appendChild(r);
   r.querySelector('.modal-close').onclick=()=>r.remove();r.querySelector('[data-rx-cancel]').onclick=()=>r.remove();
   r.querySelector('form').onsubmit=e=>{e.preventDefault();const v=Object.fromEntries(new FormData(e.target).entries());Promise.resolve(run&&run(v)).then(()=>r.remove());};return r;};
  const field=(n,l,t,v)=>'<label>'+l+'<input name="'+n+'" type="'+(t||'text')+'" value="'+(v||'')+'"></label>',select=(n,l,o)=>'<label>'+l+'<select name="'+n+'">'+(o||[]).map(x=>'<option value="'+x[0]+'">'+x[1]+'</option>').join('')+'</select></label>';
  window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};
  const host=document.getElementById('host'),st={a1:'arrived',a2:'arrived',a3:'arrived',a4:'completed',a5:'booked'};
  const rap=Object.keys(st).map(id=>({id,patient_id:'p-'+id,provider_id:'d1',starts_at:at,status:st[id]}));
  /* one opened card per appointment, the same shell reception-workspace.js draws (article[data-tl-card] > header + footer) */
  /* the real timeline structure reception-workspace.js draws: hour row → slot → names → the opened card (st-<status>) */
  host.innerHTML='<section class="rx-tl"><ol class="rx-tl-hours">'+rap.map(a=>'<li class="rx-tl-hr now"><time class="rx-tl-h">الآن</time><span class="rx-tl-rail" aria-hidden="true"><span class="rx-tl-dot"></span></span><div class="rx-tl-slot"><div class="rx-tl-names"><article class="rx-tl-card st-'+a.status+'" data-tl-card="'+a.id+'"><header><h4>مريض تجربة '+a.id+'</h4></header><footer><button type="button" class="btn rx-top-btn">ملف المريض</button><details class="rx-tl-more"><summary aria-label="إجراءات أخرى">⋯</summary><div></div></details></footer></article></div></div></li>').join('')+'</ol></section>';
  const ctx={host,workspace:'ws',data:{workspace:{mode},invoices:[],appointments:rap},modal,field,select};
  window.SSMPDReception={ctx:()=>ctx,workspace:()=>'ws'};},{role,mode});
 for(const f of LAYERS)await p.addScriptTag({path:path.join(ROOT,'assets/js/'+f+'.js')});
 await p.evaluate(()=>window.SSMPDBookingCardOps.scan());
 return p;}
const row=(p,id)=>p.locator(`[data-tl-card="${id}"] [data-bco]`);
const labels=async(p,id)=>(await row(p,id).locator('[data-bco-press]').allTextContents()).map(s=>s.trim());
(async()=>{const browser=await chromium.launch();try{
 for(const width of SHOTS?[1440,1024,390]:[1280,390]){
  const p=await page(browser,{role:'reception',width,mode:'live'});
  await p.waitForSelector('[data-tl-card="a1"] [data-bco]',{timeout:15000});
  assert.equal(await p.locator('[data-bco-holder]').count(),1,'the board was loaded once, hidden');assert(await p.locator('[data-bco-holder]').isHidden());
  assert.deepEqual((await labels(p,'a1')).slice(0,1),['نادي'],'waiting → «نادي» first');
  assert((await labels(p,'a2')).includes('بدأ الكشف'),'called → «بدأ الكشف»');
  assert((await labels(p,'a3')).includes('إنهاء الزيارة'),'in service → «إنهاء الزيارة»');
  assert((await labels(p,'a4')).some(t=>/حصّل/.test(t)),'completed with due → «حصّل»');
  assert.equal(await row(p,'a5').count(),0,'booked (not arrived) → no row');
  /* the board's own buttons: same action names / ids as SSMPDTodayOps.actions */
  const same=await p.evaluate(()=>['a1','a2','a3','a4'].every(id=>{const keep=SSMPDBookingCardOps.KEEP,b=SSMPDTodayOps.actions(id).filter(x=>keep.includes(x.name)).map(x=>x.name+'|'+x.id).join(',');
   const r=[...document.querySelectorAll('[data-tl-card="'+id+'"] [data-bco-press]')].map(x=>x.dataset.bcoPress+'|'+x.dataset.bcoId).join(',');return b===r;}));
  assert(same,'exactly the «تشغيل اليوم» card buttons');
  if(SHOTS)await p.screenshot({path:path.join(SHOTS,'booking-card-ops-'+width+'.png'),fullPage:true});
  /* «نادي»: the board's confirm (✕ + تراجع), then the real command */
  const press=async(id,label,action)=>{await row(p,id).locator('[data-bco-press]',{hasText:label}).first().click();await p.waitForSelector('.rx-modal');
   assert.equal(await p.locator('.rx-modal .modal-close').count(),1,'✕ on the confirm');assert.match(await p.locator('.rx-modal').innerText(),/تأكيد/);
   await p.locator('.rx-modal .modal-close').click();assert.equal(await p.locator('.rx-modal').count(),0,'✕ closes');
   await row(p,id).locator('[data-bco-press]',{hasText:label}).first().click();await p.waitForSelector('.rx-modal');await p.locator('.rx-modal [type="submit"]').click();
   await p.waitForFunction(a=>window.__calls.some(c=>c[0]==='clinic_reception_journey_command'&&c[1].p_action===a),action);
   // the confirm closes only when the command's promise settles (.then(()=>r.remove())); wait for it, or on a busy runner the next
   // press finds the old confirm still open, the board opens nothing, and waitForSelector times out (#1487 run 1, TimeoutError)
   await p.waitForSelector('.rx-modal',{state:'detached'});
   const c=await p.evaluate(a=>window.__calls.filter(c=>c[0]==='clinic_reception_journey_command'&&c[1].p_action===a).pop()[1],action);assert.equal(c.p_payload.appointment_id,id,label+' on its own patient');};
  await press('a1','نادي','call');
  await press('a2','بدأ الكشف','consultation_start');
  await press('a3','إنهاء الزيارة','visit_complete');
  /* «حصّل»: the board's own collect handler, on this patient (SSMPDTodayOps.press → the card button) */
  await p.evaluate(()=>{const o=SSMPDTodayOps.press;window.__pressed=[];SSMPDTodayOps.press=function(n,id,v2){const r=o(n,id,v2);window.__pressed.push([n,id,r]);return r;};});
  await row(p,'a4').locator('[data-bco-press]',{hasText:'حصّل'}).first().click();
  assert.deepEqual(await p.evaluate(()=>window.__pressed),[['collect_due','a4',true]],'«حصّل» pressed the board button of a4');
  assert(!(await p.evaluate(()=>window.__calls.some(c=>c[0]==='toast'&&/تعذر/.test(c[1])))),'no failure toast');
  await p.evaluate(()=>document.querySelectorAll('.rx-modal').forEach(m=>m.remove()));
  /* after the action the board refreshes and the card follows it */
  await p.evaluate(()=>{window.__snap.appointments.find(a=>a.id==='a1').queue_status='called';SWNTodayOperations.refresh();});
  await p.waitForFunction(()=>[...document.querySelectorAll('[data-tl-card="a1"] [data-bco-press]')].some(b=>b.textContent.trim()==='بدأ الكشف'),null,{timeout:8000});
  assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1&&[...document.querySelectorAll('[data-tl-card]')].every(e=>e.getBoundingClientRect().right<=innerWidth+1)),'nothing sideways @'+width);
  assert.doesNotMatch(await p.locator('#host').innerText(),/[٠-٩]/,'digits 0-9');
  assert.deepEqual(p.errs,[]);await p.close();}
 /* no row: trial workspace; customer service (the board gives it none of these) */
 {const p=await page(browser,{role:'reception',width:1280,mode:'trial'});await p.waitForTimeout(1200);
  assert.equal(await p.locator('[data-bco]').count(),0,'trial workspace → nothing');assert.equal(await p.locator('[data-bco-holder]').count(),0);await p.close();}
 {const p=await page(browser,{role:'customer_service',width:1280,mode:'live'});await p.waitForTimeout(2500);
  const any=await p.evaluate(()=>['a1','a2','a3','a4'].some(id=>SSMPDTodayOps.ready()&&SSMPDTodayOps.actions(id).some(x=>SSMPDBookingCardOps.KEEP.includes(x.name))));
  assert.equal(await p.locator('[data-bco]').count()>0,any,'customer service sees exactly what the board gives it');await p.close();}
 }finally{await browser.close();}
 console.log('PASS البند 7: «تشغيل اليوم» buttons on the booking card (reception, live, 1280 + 390) — نادي / بدأ الكشف / إنهاء الزيارة run the board\'s own confirm (✕ closes) + clinic_reception_journey_command call / consultation_start / visit_complete on the right patient, «حصّل» on a finished visit with due, the row follows the refreshed board, same buttons as the board, none on a booked card / trial / roles the board gives none; no sideways page; digits 0-9');
})().catch(e=>{console.error(e);process.exit(1);});
