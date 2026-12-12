// ci:fast
// «تفاصيل» on every appointment of «تشغيل اليوم» (owner 2026-12-10): assets/js/today/today-booking-details.js + the button / handler in
// assets/js/today/today-operations.js. Real Chromium, every index.html stylesheet, the real today layers. The window shows the REAL answer
// of public.clinic_reception_booking_details (20261210700000, run on PGlite as the same role — tests/helpers/booking-details-db.cjs).
// Rule 9: the button is clicked as reception, general manager and customer service (a board member with no money role), on a booked
// card and a collected card + nursing (view only). Rule 10: ✕ closes it. Owner 2026-12-10: bottom «تعديل» (booked, 'book') / «طلب إصلاح» (visit) — both pressed. Rule 8: digits 0-9 only. Phone 390 + desktop 1280: nothing wider than the screen.
// SHOTS=<folder> writes phone screenshots of the button and the window there.
const fs=require('fs'),os=require('os'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/booking-details-db.cjs');
const ROOT=path.resolve(__dirname,'..'),SHOTS=process.env.SHOTS||'';
const idx=fs.readFileSync(path.join(ROOT,'index.html'),'utf8'),css=[...idx.matchAll(/href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]);
const LAYERS=['latin-digits','reception/reception-error-report','today/today-operations','today/today-operations-consistency','today/today-operations-display','today/today-operations-unified','today/today-operations-finalize','today/today-operations-queue'];
const ROLES=[['reception',3,'reception'],['general_manager',5,'all'],['customer_service',6,'none'],['nursing',9,'none']];
(async()=>{const S=await boot();await S.apply();
 const a1=await S.book('whatsapp'),a2=await S.seedPaid(),answers={};
 await S.q(`alter table clinic_reception.outbox add column if not exists delivered_at timestamptz, add column if not exists last_error text`);
 await S.q(`insert into clinic_reception.outbox(workspace_id,appointment_id,kind,version,body,status,created_by,last_error) values($1,$2,'reminder','v1','نص سري 01000000001','approved',$3,'WA_131026 recipient 01000000001')`,[S.ws,a2,S.id(1)]);
 const inv2=(await S.q(`select i.id from clinic_reception.invoices i join clinic_reception.visits v on v.id=i.visit_id where v.appointment_id=$1`,[a2]))[0].id;
 await S.q(`insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,evidence,created_by) values($1,'refund',$2,50,'{}','المريض اتأخر عليه','-',$3)`,[S.ws,inv2,S.id(3)]);
 for(const [role,who] of ROLES)answers[role]={[a1]:await S.det(who,a1),[a2]:await S.det(who,a2)};
 const browser=await chromium.launch();try{
 for(const [role,,scope] of ROLES)for(const width of [1280,390]){const mobile=width<500;
  const p=await browser.newPage({viewport:{width,height:mobile?844:900},deviceScaleFactor:SHOTS&&mobile?2:1,timezoneId:'Africa/Cairo'});const errs=[];p.on('pageerror',e=>errs.push(e.message));
  const file=path.join(fs.mkdtempSync(path.join(os.tmpdir(),'bdui-')),'page.html');
  fs.writeFileSync(file,'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><base href="file://'+ROOT+'/">'+css.map(h=>'<link rel="stylesheet" href="'+h+'">').join('')+'</head><body class="calm"><div id="view-container" style="padding:12px"><main id="host"></main></div></body></html>');
  await p.goto('file://'+file);
  await p.evaluate(({role,answers,a1,a2})=>{const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const fin=role!=='customer_service',at=new Date(Date.now()+30*60000).toISOString();
   const ap=(id,q,extra)=>Object.assign({id,patient_id:'p1',patient_name:'مريض تجريبي',file_no:'F-1',phone:'01000000001',provider_id:'d1',provider_name:'د. تجريبي',department:'جلدية',service_name:'كشف',starts_at:at,queue_status:q,priority:0,wait_minutes:0,can_view_finance:fin,patient_due:0,patient_payable_total:fin?360:null,patient_paid:fin?300:null,due_invoices:[]},extra||{});
   window.__snap={day,settings:{},can_view_finance:fin,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[ap(a1,'expected',{booking_source:'whatsapp'}),ap(a2,'completed',{visit_id:'v2',booking_source:'facebook'})]};
   window.__calls=[];window.SSMPDAuth={currentAdmin:{id:'u1',role}};window.SSMPDRoles={rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>(l||[]).includes(role)};
   window.SSMPDDb={client:{rpc:async(n,args)=>{window.__calls.push([n,args]);if(n==='clinic_reception_journey_hub_snapshot')return {data:JSON.parse(JSON.stringify(window.__snap)),error:null};
    if(n==='clinic_finance_corrections')return {data:{id:'er1',status:'open'},error:null};
    /* «حجوزات آلية» (a Masa WhatsApp mirror row that became appointment a2) and «حجوزات الموظفين» (GM) — owner 2026-12-10 «من أي داهية» */
    if(n==='clinic_reception_auto_booking'&&args.p_action==='list')return {data:{can_manage:false,bookings:[{id:'c0000000-0000-4000-8000-0000000000aa',channel:'whatsapp',customer_name:'مريض واتساب ماسا',phone:'01000000009',doctor_name:'د. تجريبي',provider_id:'d1',appointment_date:day,appointment_time:'18:00:00',status:'confirmed',registered:true,tries:0}]},error:null};
    if(n==='clinic_reception_booking_actions')return {data:{rows:(args.p_payload.ids||[]).map(i=>({id:i,appointment_id:a2}))},error:null};
    if(n==='clinic_reception_bookings_by_staff')return {data:{from:day,to:day,staff:[{id:'u1',name:'نهى',count:1}],rows:[{id:a2,patient_name:'مريض تجريبي',starts_at:at,provider_name:'د. تجريبي',service_name:'كشف',status:'completed',created_at:at,created_by_name:'نهى'}]},error:null};
    if(n==='clinic_reception_booking_details'){await new Promise(r=>setTimeout(r,60));return {data:answers[args.p_appointment],error:null};}
    if(n==='clinic_reception_queue')return {data:args.p_action==='state'?{rooms:[],doctors:[],departments:[],dept_tickets:[],calls:[]}:{bookings:[]},error:null};return {data:{bookings:[],rows:[]},error:null};}}};
   const esc=v=>String(v).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
   /* same markup / close behaviour as clinic reception's modal() (reception-workspace.js) */
   const modal=(title,body)=>{if(document.querySelector('.rx-modal'))return null;const r=document.createElement('div');r.className='modal-backdrop rx-modal';r.innerHTML='<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3>'+esc(title)+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form">'+body+'<p role="status" data-rx-status></p><footer><button class="btn btn-primary" type="submit">حفظ</button><button class="btn" type="button" data-rx-cancel>إلغاء</button></footer></form></section>';document.body.appendChild(r);r.querySelector('.modal-close').onclick=()=>r.remove();r.querySelector('[data-rx-cancel]').onclick=()=>r.remove();r.querySelector('form').onsubmit=e=>e.preventDefault();return r;};
   window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};window.__modal=modal;},{role,answers:answers[role],a1,a2});
  for(const f of LAYERS)await p.addScriptTag({path:path.join(ROOT,'assets/js/'+f+'.js')});
  await p.waitForFunction(()=>!!window.__SWNWTodayOperationsUXV2);/* the live app loads the v2 layer (reschedule) before the board opens */
  await p.evaluate(()=>{const host=document.querySelector('#host');const ap=window.__snap.appointments.map(x=>({id:x.id,patient_id:x.patient_id,provider_id:x.provider_id,service_id:'s1',starts_at:x.starts_at,status:'booked'}));
   /* same shape as the reception helpers c.field / c.select (reception-workspace.js) */
   const field=(n,l,t,v)=>'<label>'+l+'<input name="'+n+'" type="'+(t||'text')+'" value="'+(v||'')+'"></label>',select=(n,l,o)=>'<label>'+l+'<select name="'+n+'">'+(o||[]).map(x=>'<option value="'+x[0]+'">'+x[1]+'</option>').join('')+'</select></label>';
   host.innerHTML=window.SSMPDReceptionModules.panel('journey',{host,workspace:'ws-live',data:{invoices:[],appointments:ap},modal:window.__modal,field,select});});
  await p.waitForSelector('.journey-hour .journey-chip');await p.waitForFunction(()=>!!window.SSMPDTodayBookingDetails);
  const openCard=async id=>{const chip=p.locator(`.journey-card[data-appointment="${id}"] [data-journey-open]`);if(!(await p.locator(`.journey-card[data-appointment="${id}"].is-open`).count()))await chip.click();};
  const win='.rx-modal [data-bd-win]';
  for(const [id,paid] of [[a1,false],[a2,true]]){
   await openCard(id);const btn=p.locator(`.journey-card[data-appointment="${id}"] [data-journey-action="booking_details"]`);
   assert.equal(await btn.count(),1,`«تفاصيل» on the ${paid?'collected':'booked'} card (${role} @${width})`);assert.equal((await btn.textContent()).trim(),'تفاصيل');assert(await btn.isVisible(),'not hidden in ⋯');
   await btn.click();await p.waitForSelector(win+' [data-bd-sec="booking"]');
   const call=await p.evaluate(()=>window.__calls.filter(c=>c[0]==='clinic_reception_booking_details').pop()[1]);assert.deepEqual(call,{p_workspace:'ws-live',p_appointment:id});
   const t=await p.locator('.rx-modal').innerText();
   assert.match(t,/تفاصيل الحجز — مريض تجريبي/);assert.match(t,paid?/فيسبوك/:/واتساب/,'where the booking came from');assert.match(t,/سجّله/);assert.match(t,/01000000001/);
   assert.doesNotMatch(t,/[٠-٩۰-۹]/,'English digits only (rule 8)');
   const shares=await p.locator(win+' [data-bd-sec="shares"]').count();
   if(scope==='all'){assert.equal(shares,1,'GM sees the split');const st=await p.locator(win+' [data-bd-sec="shares"]').innerText();
     if(paid){assert.match(st,/نصيب الدكتور · 40%/);assert.match(st,/144 ج\.م/);assert.match(st,/نصيب المركز · 60%/);assert.match(st,/216 ج\.م/);assert.match(st,/متسجّل/);}
     else{assert.match(st,/تقديري/);assert.match(st,/160 ج\.م/);assert.match(st,/240 ج\.م/);}}
   else assert.equal(shares,0,role+' never sees the doctor / centre split');
   for(const sec of ['booking','patient','place','history','services','messages'])assert.equal(await p.locator(win+` [data-bd-sec="${sec}"]`).count(),1,sec+' section for '+role);
   assert.match(t,/المكان والمواعيد/);assert.match(t,/جلدية/);assert.match(t,/حدائق الأهرام/);assert.match(t,/سجل الحالة/);
   if(!paid){assert.match(t,/لسه/,'empty «before collection» fields say «لسه»');}
   else{assert.match(t,/تذكير/);assert.match(t,/خطأ WA_131026/);assert.doesNotMatch(t,/نص سري|recipient/,'never the message text');}
   assert.equal(await p.locator(win+' [data-bd-sec="refunds"]').count(),scope==='none'?0:1,'refunds/insurance only for money roles');
   if(scope!=='none'&&paid){const rt=await p.locator(win+' [data-bd-sec="refunds"]').innerText();assert.match(rt,/استرداد فلوس/);assert.match(rt,/مستني المراجعة/);assert.match(rt,/50 ج\.م/);}
   if(scope==='none'){assert.equal(await p.locator(win+' [data-bd-money-hidden]').count(),1);assert.doesNotMatch(t,/اتحصّل|إيصال/);}
   else if(paid){assert.equal(await p.locator(win+' [data-bd-receipt]').count(),2,'both receipts');assert.match(t,/نقدي/);assert.match(t,/إنستا باي/);assert.match(t,/RC-1/);assert.match(t,/300 ج\.م/);assert.match(t,/الباقي على المريض/);assert.match(t,/60 ج\.م/);}
   else assert.match(t,/لسه متحصّلش حاجة/);
   assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no sideways page @'+width);
   const box=await p.locator('.rx-modal .modal').boundingBox();assert(box.x>=-1&&box.x+box.width<=width+1,'window inside the screen @'+width);
   if(SHOTS&&mobile&&role==='general_manager'&&paid){await p.screenshot({path:path.join(SHOTS,'today-booking-details-window.png')});}
   // owner 2026-12-10: no bottom «إغلاق»; «تعديل» before the visit (roles with 'book'), «طلب إصلاح» after it; ✕ closes (rule 10)
   assert.equal(await p.locator('.rx-modal [data-rx-cancel]').isVisible(),false,'bottom «إغلاق» replaced');assert.equal(await p.locator('.rx-modal [type="submit"]').isVisible(),false,'no «حفظ»');
   const canBook=role!=='nursing',ed=p.locator('.rx-modal [data-bd-edit]'),rp=p.locator('.rx-modal [data-bd-report]');
   assert.equal(await ed.count(),!paid&&canBook?1:0,'«تعديل» only before the visit and only for a role the reschedule RPC accepts ('+role+')');
   assert.equal(await rp.count(),paid?1:0,'«طلب إصلاح» only after the visit ('+role+')');
   if(SHOTS&&mobile&&role==='reception'){await p.locator('.rx-modal form footer').scrollIntoViewIfNeeded();await p.screenshot({path:path.join(SHOTS,'today-booking-details-'+(paid?'report':'edit')+'.png')});}
   if(!paid&&canBook&&width===1280){await ed.click();await p.waitForSelector('.rx-modal');assert.match(await p.locator('.rx-modal h3').innerText(),/تغيير يوم وموعد الحجز/,'«تعديل» opens the existing reschedule');await p.locator('.rx-modal .modal-close').click();}
   else if(paid&&width===1280){await rp.click();await p.waitForSelector('[data-er]');assert.equal(await p.locator('.rx-modal').count(),0,'details closed');
     await p.locator('[data-er-kind="price"]').click();await p.locator('[data-er-desc]').fill('السعر اتسجل غلط على الكشف');await p.locator('[data-er-send]').click();
     await p.waitForFunction(()=>window.__calls.some(c=>c[0]==='clinic_finance_corrections'&&c[1].p_action==='report'));
     const rc=await p.evaluate(()=>window.__calls.filter(c=>c[0]==='clinic_finance_corrections'&&c[1].p_action==='report').pop()[1]);
     assert.equal(rc.p_action,'report');assert.equal(rc.p_payload.appointment_id,a2);assert.equal(rc.p_payload.kind,'price');
     await p.waitForFunction(()=>!document.querySelector('[data-er]')||true);if(await p.locator('[data-er] [data-er-close]').count())await p.locator('[data-er] [data-er-close]').click();}
   else await p.locator('.rx-modal .modal-close').click();
   assert.equal(await p.locator('.rx-modal').count(),0,'closed');
  }
  if(SHOTS&&mobile&&role==='general_manager'){await openCard(a2);await p.screenshot({path:path.join(SHOTS,'today-booking-details-button.png')});}
  if(width===1280&&role==='reception'){/* «حجوزات آلية» card → «تفاصيل» → the appointment it became (booking_actions state) */
   await p.locator('[data-tds-tile="auto"]').click();await p.locator('[data-tab-src="whatsapp"]').click();
   const l=p.locator('[data-tab-bk] [data-bd-row]');await l.waitFor();await l.click();await p.waitForSelector(win+' [data-bd-sec="place"]');
   assert.match(await p.locator('.rx-modal').innerText(),/فيسبوك/,'auto-booking card opens the full window of its appointment');await p.locator('.rx-modal .modal-close').click();
   await p.locator('[data-tds-close]').first().click();}
  if(width===1280&&role==='general_manager'){/* «حجوزات الموظفين» row → «تفاصيل» */
   await p.locator('details.journey-tools > summary').click();await p.locator('[data-staff-toggle]').first().click();
   await p.locator(`[data-staff-open="${a2}"]`).click();const l=p.locator(`[data-staff-row="${a2}"] [data-journey-action="booking_details"]`);await l.waitFor();await l.click();
   await p.waitForSelector(win+' [data-bd-sec="shares"]');await p.locator('.rx-modal .modal-close').click();}
  // the old «الحساب والخط الزمني» entry is still there (rule 11)
  assert.equal(await p.locator(`.journey-card[data-appointment="${a2}"] [data-journey-action="account"]`).count(),1,'«الحساب والخط الزمني» kept');
  assert.deepEqual(errs,[]);await p.close();}
 }finally{await browser.close();}
 console.log('PASS «تفاصيل» (1280 + 390): visible on booked and collected cards; reception — source, who booked, receipts (نقدي + إنستا باي, RC-1), remaining, NO split; general manager — + doctor 40% 144 / centre 60% 216 (stored) and «تقديري» 160 / 240 before arrival; customer service — no money, no split; server answers from the real function; ✕ / «إغلاق» close; digits 0-9; nothing wider than the screen; «الحساب والخط الزمني» kept.');
})().catch(e=>{console.error(e);process.exit(1);});
