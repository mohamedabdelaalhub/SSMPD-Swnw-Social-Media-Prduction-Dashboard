// ci:fast
// «رحلة المريض» بالستايل الهادي (المالك 2026-12-07 «موافق، كمّل — بس ترتيب التايم لاين دا ما تلغيهوش»).
// Real today-operations.js + real CSS, live workspace (not sandbox), mocked server. Opens «الحساب والخط الزمني» from the card's ⋯ as
// reception (finance + collect), nursing (no finance) and super_admin; checks header/stepper/chips/account/timeline, same labels
// (+ the two that used to show raw codes), Arabic source, mistaken pill, «تحصيل المتبقي» = same collect path, ✕ / Esc / «إغلاق»,
// mobile bottom sheet — and that the hour-timeline board («تايم لاين الساعات») has the exact same layout with or without the new CSS.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const read=f=>fs.readFileSync(path.join('assets/css',f+'.css'),'utf8');
const MARK='/* «رحلة المريض» بالستايل الهادي (المالك 2026-12-07).';
const today=read('today-operations');assert(today.includes(MARK),'journey calm CSS block present');
const cssWith=['styles','dashboard-theme','reception-workspace','swnw-calm'].map(read).join('\n')+'\n'+today;
const cssWithout=['styles','dashboard-theme','reception-workspace','swnw-calm'].map(read).join('\n')+'\n'+today.slice(0,today.indexOf(MARK));
const SHOT=process.env.JT_SHOTS||'';
async function open(b,{width,role,css,state}){
 const p=await b.newPage({viewport:{width,height:900},deviceScaleFactor:SHOT?2:1,timezoneId:'Africa/Cairo'});const errs=[];p.on('pageerror',e=>errs.push(e.message));
 await p.setContent('<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body style="margin:0;font-family:Tahoma,sans-serif"><div id="view-container" style="padding:12px"><main id="host"></main></div></body></html>');
 await p.addStyleTag({content:css});
 await p.evaluate(({role,state})=>{const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const ago=m=>new Date(Date.now()-m*60000).toISOString();
  const ap=(id,name,q,mins,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'P-2026-01023'+id,phone:'0100000000'+id,provider_id:'d1',provider_name:'د. رانيا فوزي',department:'علاج طبيعي',service_name:'جلسة علاج طبيعي',starts_at:ago(mins),queue_status:q,priority:0,wait_minutes:0,can_view_finance:role!=='nursing',patient_due:0,patient_payable_total:0,patient_paid:0,due_invoices:[]},extra||{});
  const ev=(id,a,type,mins,source,meta)=>({id,appointment_id:a,event_type:type,event_at:ago(mins),source:source||'dashboard',metadata:meta||{}});
  const S={
   in_consult:{q:'in_service',ev:[['patient.on_the_way',95,'patient_portal'],['patient.arrived',80],['queue.called',62],['consultation.started',58]],due:150},
   waiting_lab:{q:'on_hold',ev:[['patient.on_the_way',125,'patient_portal'],['patient.arrived',110],['queue.priority_changed',104],['queue.called',92],['consultation.started',88],['lab.requested',78],['consultation.on_hold',77],['patient.help_requested',64],['consultation.review',61,null,{mistaken:true}],['result.ready',50],['consultation.review',46]],due:150},
   done:{q:'completed',ev:[['patient.arrived',90,'qr'],['queue.called',72],['consultation.started',68],['imaging.requested',60],['appointment.rescheduled',59,'whatsapp'],['some.future_event',58,'kiosk_x'],['visit.completed',42]],due:0},
   no_show:{q:'no_show',ev:[['appointment.no_show',20,'system']],due:0}};
  const s=S[state||'in_consult'];
  const paid=s.due?200:350;
  window.__m={day,settings:{max_wait_minutes:20},can_view_finance:role!=='nursing',doctor_sessions:[],help_requests:[],outbox:[],
   appointments:[ap('1','سلمى عادل',s.q,100,{visit_id:'v1',patient_payable_total:350,patient_paid:paid,patient_due:s.due,due_invoices:s.due?[{id:'i1',invoice_no:'INV-1',due:s.due}]:[]}),ap('2','منى أحمد','waiting',30,{visit_id:'v2'}),ap('3','نور محمد','expected',-30)],
   events:s.ev.map((e,i)=>ev('e'+i,'1',e[0],e[1],e[2],e[3]))};
  window.SSMPDAuth={currentAdmin:{id:'u1',role}};window.SSMPDRoles={rolesOf:()=>[role],hasRole:(a,r)=>r===role,hasAnyRole:(a,l)=>l.includes(role)};
  window.__rpc=[];window.SSMPDDb={client:{rpc:async n=>{window.__rpc.push(n);return n==='clinic_reception_journey_hub_snapshot'?{data:JSON.parse(JSON.stringify(window.__m)),error:null}:{data:null,error:{message:'unexpected '+n}};}}};
  window.__acts=[];window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:(a,id)=>{window.__acts.push([a,id]);return a==='collect-invoice';},bookingFields:()=>'',bookingWire:()=>{}};
 },{role,state});
 for(const f of ['today/today-operations','today/today-operations-unified'])await p.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await p.evaluate(()=>{const esc=s=>String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
  /* same markup + close wiring as reception-workspace.js modal() */
  const modal=(title,body,save)=>{if(document.querySelector('.rx-modal'))return null;const root=document.createElement('div');root.className='modal-backdrop rx-modal';
   root.innerHTML='<section class="modal" role="dialog" aria-modal="true" aria-labelledby="rx-title"><header class="modal-head"><h3 id="rx-title">'+esc(title)+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form">'+body+'<p role="status" data-rx-status></p><footer><button class="btn btn-primary" type="submit">حفظ</button><button class="btn" type="button" data-rx-cancel>إلغاء</button></footer></form></section>';
   document.body.appendChild(root);const close=()=>root.remove();root.querySelector('.modal-close').onclick=close;root.querySelector('[data-rx-cancel]').onclick=close;root.onkeydown=e=>{if(e.key==='Escape'){e.preventDefault();close();}};root.onclick=e=>{if(e.target===root)close();};return root;};
  const host=document.querySelector('#host');host.innerHTML=window.SSMPDReceptionModules.panel('journey',{host,workspace:'ws1',data:{invoices:[{id:'i1'}]},modal,field:()=>'',select:()=>''});});
 await p.waitForSelector('.journey-hour .journey-chip');
 return {p,errs};
}
async function boardBoxes(p){return p.evaluate(()=>[...document.querySelectorAll('.journey-rail .journey-hour, .journey-rail .journey-hour-label, .journey-rail .journey-chip, .journey-now')].map(e=>{const r=e.getBoundingClientRect(),cs=getComputedStyle(e);return [e.className,Math.round(r.x),Math.round(r.y),Math.round(r.width),Math.round(r.height),cs.color,cs.backgroundColor,cs.borderTopStyle,cs.fontSize].join('|');}));}
async function openJourney(p){
 await p.locator('[data-appointment="1"] [data-journey-open]').first().click().catch(()=>{});
 await p.evaluate(()=>{const b=document.querySelector('[data-journey-action="account"][data-id="1"]');b.closest('details')&&(b.closest('details').open=true);b.click();});
 await p.waitForSelector('.rx-modal.jtl-modal .jtl');
}
(async()=>{const b=await chromium.launch();let n=0;try{
 /* 1) the hour-timeline board is pixel-identical with and without the new CSS (owner: «ترتيب التايم لاين دا ما تلغيهوش») */
 for(const width of [1280,390]){const A=await open(b,{width,role:'reception',css:cssWithout});const B=await open(b,{width,role:'reception',css:cssWith});
  const a=await boardBoxes(A.p),bb=await boardBoxes(B.p);assert(a.length>3,'board rendered');assert.deepEqual(bb,a,'hour-timeline board unchanged @'+width);
  if(SHOT&&width===1280){await A.p.screenshot({path:SHOT+'/journey-timeline-built-board-before-desktop.png'});await B.p.screenshot({path:SHOT+'/journey-timeline-built-board-after-desktop.png'});}
  await A.p.close();await B.p.close();n++;}
 /* 2) the journey window */
 for(const [role,width] of [['reception',1280],['reception',390],['nursing',1280],['super_admin',390]])for(const state of ['in_consult','waiting_lab','done','no_show']){
  const {p,errs}=await open(b,{width,role,css:cssWith,state});await openJourney(p);
  const M=p.locator('.rx-modal.jtl-modal');
  assert.equal(await M.locator('#rx-title').textContent(),'سلمى عادل');
  const st={in_consult:'داخل الخدمة',waiting_lab:'انتظار نتيجة',done:'انتهى',no_show:'لم يحضر'}[state];
  assert.equal(await M.locator('[data-jtl-status]').textContent(),st,'status pill '+state);
  assert.match(await M.locator('.jtl-line').textContent(),/د\. رانيا فوزي · جلسة علاج طبيعي · الموعد \d{1,2}:\d{2}/,'booking line, English digits');
  assert.equal(await M.locator('.jtl-line2 bdi[dir="ltr"]').count(),2,'file no + phone in <bdi>');
  assert.equal(await M.locator('.jtl-steps .jtl-st').count(),5,'5 stages');
  if(state==='in_consult')assert.equal(await M.locator('.jtl-st.now b').textContent(),'في الكشف');
  if(state==='waiting_lab')assert.equal(await M.locator('.jtl-side').textContent(),'انتظار تحليل');
  if(state==='done')assert.equal(await M.locator('.jtl-st.fin b').textContent(),'خلص');
  if(state==='no_show'){assert.equal(await M.locator('.jtl-st.bad b').textContent(),'وصل');assert.equal(await M.locator('.jtl-side').textContent(),'لم يحضر');}
  const labels=await M.locator('.jtl-ev:not(.next) strong').allTextContents();
  if(state==='waiting_lab'){assert.deepEqual(labels,['المريض في الطريق','وصل المريض','تغيرت الأولوية','تم استدعاء المريض','بدأ الكشف','تم طلب تحليل','انتظار تحليل أو إجراء','طلب مساعدة','عودة للطبيب','ظهرت النتيجة','عودة للطبيب']);
   assert.equal(await M.locator('.jtl-ev.is-mist .journey-mistaken').textContent(),'بالغلط — مش بيتحسب');assert(await M.locator('.jtl-hour').count()>=1,'hour dividers when >6 events');
   assert.match(await M.locator('.jtl-chip.warn').textContent(),/انتظار التحليل \d+ د/);assert.equal(await M.locator('.jtl-ev').first().locator('small').textContent(),'من المريض (الموبايل)');}
  if(state==='done'){assert.deepEqual(labels,['وصل المريض','تم استدعاء المريض','بدأ الكشف','تم طلب أشعة','تم تغيير الموعد','حدث','انتهت الزيارة'],'result/rescheduled named, unknown → «حدث»');
   assert.equal(await M.locator('[data-event-type="some.future_event"] strong').getAttribute('title'),'some.future_event');
   assert.equal(await M.locator('[data-event-type="some.future_event"] small').textContent(),'من النظام');assert.equal(await M.locator('[data-event-type="appointment.rescheduled"] small').textContent(),'من الواتساب');
   assert.equal(await M.locator('.jtl-ev').first().locator('small').textContent(),'من كود QR');
   assert.match((await M.locator('.jtl-chips').textContent()),/انتظار 18 د.*كشف 26 د.*إجمالي 48 د/);assert.equal(await M.locator('.jtl-ev.next').count(),0);}
  if(state==='in_consult'){assert.equal(await M.locator('.jtl-ev.next strong').textContent(),'انتهت الزيارة');assert.match(await M.locator('.jtl-ev').nth(2).locator('.jtl-ev-time span').textContent(),/^بعد 18 د$/);}
  for(const t of await M.locator('.jtl-ev-time time').allTextContents())assert.match(t,/^\d{1,2}:\d{2}\s?[صم]$/,'English-digit time: '+t);
  assert.equal(await M.locator('.jtl-ev small:text-is("dashboard")').count(),0,'no raw «dashboard»');
  const finance=role!=='nursing';
  assert.equal(await M.locator('.jtl-acc-sec').count(),finance?1:0,'account card only with finance');
  const collect=M.locator('[data-journey-account-collect]');
  const canCollect=finance&&(state==='in_consult'||state==='waiting_lab');
  assert.equal(await collect.count(),canCollect?1:0,'«تحصيل المتبقي» same conditions');
  assert(await M.locator('.modal-close').isVisible(),'✕ visible');assert.equal(await M.locator('[data-rx-cancel]').textContent(),'إغلاق');
  assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'no sideways scroll');
  const box=await M.locator('.modal').boundingBox();assert(box.x>=-0.5&&box.x+box.width<=width+0.5,'window inside the screen');
  if(width<=600)assert(Math.abs(box.y+box.height-900)<2,'bottom sheet on phones');
  if(SHOT&&role!=='nursing'&&!(role==='super_admin')){await p.screenshot({path:SHOT+'/journey-timeline-built-'+state+'-'+(width>600?'desktop':'mobile')+'.png'});}
  // close paths
  const how=n%3;if(canCollect&&how===0){await collect.click();assert.equal(await p.locator('.rx-modal').count(),0,'window closes');assert.deepEqual(await p.evaluate(()=>window.__acts),[['collect-invoice','i1']],'same collect path');}
  else if(how===0){await M.locator('.modal-close').click();}else if(how===1){await M.locator('.modal-close').focus();await p.keyboard.press('Escape');}else{await M.locator('[data-rx-cancel]').click();}
  assert.equal(await p.locator('.rx-modal').count(),0,'closed');
  assert(!(await p.evaluate(()=>window.__rpc)).some(r=>r!=='clinic_reception_journey_hub_snapshot'),'no new RPC');
  assert.deepEqual(errs,[]);await p.close();n++;}
}finally{await b.close();}
 console.log('PASS «رحلة المريض» calm ('+n+' runs): hour-timeline board pixel-identical with/without the new CSS @1280/390; reception/nursing/super_admin @1280/390 × in_consult/waiting_lab/done/no_show — status pill, 5 stages + side pills, chips, account card + «تحصيل المتبقي» (same collect path), same event labels (+ result/rescheduled, unknown → «حدث»), Arabic source, mistaken pill, hour dividers, «اللي جاي», English-digit times, ✕/Esc/«إغلاق», bottom sheet on phones, no new RPC.');
})().catch(e=>{console.error(e);process.exit(1);});
