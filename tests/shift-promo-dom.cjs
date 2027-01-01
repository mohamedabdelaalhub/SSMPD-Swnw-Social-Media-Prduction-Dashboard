// ci:fast
// «الرسائل الدعائية» — shift checklist phase 3 (owner «موافق» 2026-12-18): real Chromium, the real shell + personal home + role-landing,
// today-shift-checklist.js and today-promo.js lazy-loaded. Reception: the morning task is automatic, «افتح» opens the list; while the
// text holds «...» nothing can be marked and no wa.me link shows; ✕ / «رجوع» / Esc close and the card reloads. GM: «الرسائل الدعائية»
// on the managers' card → «تعديل النص» («رجوع» without a call, «حفظ» saves). Reception / customer service: «واتساب» opens wa.me with
// the ready text in a new tab (nothing sent by the system), «اتبعتت ✓», «تراجع», «لا يريد رسائل» asks again («رجوع» / «تأكيد»), a stale
// refusal reloads. Accountant: none. Mocked RPCs with server-like state; widths 1440 and 390, no sideways scroll, no page errors.
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/personal-home.css"><link rel="stylesheet" href="/assets/css/role-landing.css"></head><body><div id="app-root"></div><script>
window.calls=[];window.fail={};window.SSMPDToast={show(){},error(){}};window.SSMPDI18n={textHtml:s=>s,t:s=>s,buttonHtml:()=>''};window.SSMPD_CONFIG={centerName:'سونو'};
window.SSMPDAuth={currentAdmin:{id:'rx1',name:'استقبال',role:'reception'}};
const T=(id,list,title,mode,src,open,pos)=>({id,list,title,mode,source:src,open,weekdays:null,position:pos,hidden:false});
window.ST={cut:'16:00',ticks:{},tasks:[T('t1','morning','تسجيل وصول المرضى','auto','cases','journey',1),T('t2','morning','التأكيد على المرضى','auto','confirm_today','appointments',2),T('t3','morning','إرسال الرسائل الدعائية للمرضى','auto','promo','promo',3),T('t4','morning','تسجيل الأرشيف','auto','archive','archive',4),T('t5','evening','تقفيل اليوم','auto','day_closed','operations',1)]};
const AUTO={get t3(){return [PR.sent.length>=PR.n?'auto':'none',PR.sent.length+' من '+PR.n+' رسالة اليوم'];},t1:['auto','14 مريض سُجِّل وصوله'],t2:['none','6 من 9 لم تُؤكَّد بعد'],t4:['none','لم يُرفع شيء بعد'],t5:['none','الوردية مفتوحة']};
function state(list){return ST.tasks.filter(t=>t.list===list&&!t.hidden).sort((a,b)=>a.position-b.position).map(t=>t.mode==='auto'?{id:t.id,title:t.title,mode:'auto',open:t.open,state:(AUTO[t.id]||['none','—'])[0],sub:(AUTO[t.id]||['none','—'])[1]}:{id:t.id,title:t.title,mode:'manual',open:t.open,state:ST.ticks[t.id]?'manual':'none',at:ST.ticks[t.id]&&ST.ticks[t.id].at,note:ST.ticks[t.id]&&ST.ticks[t.id].note});}
function mine(){const r=SSMPDAuth.currentAdmin.role;if(r!=='reception'&&r!=='customer_service')return {show:false};const ts=state('morning');return {show:true,day:'2026-12-18',list:'morning',evening_from:ST.cut,opened_at:'2026-12-18T07:00:00Z',done:ts.filter(t=>t.state!=='none').length,total:ts.length,tasks:ts};}
function admin(){return {evening_from:ST.cut,tasks:ST.tasks.map(t=>Object.assign({},t)).sort((a,b)=>a.list.localeCompare(b.list)||a.position-b.position)};}
function row(day,id,name,miss){const ts=state('morning').map(t=>Object.assign({},t,{state:miss.indexOf(t.id)>=0?'none':(t.mode==='manual'?'manual':'auto'),at:'2026-12-18T09:40:00Z',note:t.mode==='manual'?'تم':null}));return {day,admin_id:id,name,list:'morning',opened_at:day+'T07:00:00Z',done:ts.filter(t=>t.state!=='none').length,total:ts.length,tasks:ts};}

window.PR={n:3,ready:false,text:'مرحبًا، يسعد مركز عيادات سونو التخصصية تذكيركم بعرض هذا الشهر على ... للحجز ردّ على هذه الرسالة.',sent:[],out:[],
 files:[1,2,3,4,5,6].map(i=>({id:'p'+i,file_no:'F-'+i,name:'ملف تجريبي '+i,phone:'2010000000'+String(i).padStart(2,'0'),last_visit:i%2?'2026-03-10T09:00:00Z':null}))};
function promoToday(){const mgr=['super_admin','general_manager','owner'].indexOf(SSMPDAuth.currentAdmin.role)>=0;
 const sent=PR.sent.map(s=>Object.assign({},PR.files.find(f=>f.id===s.id),{sent:true,mine:s.by===SSMPDAuth.currentAdmin.id,sent_at:'2026-12-18T08:05:00Z'}));
 const nxt=PR.files.filter(f=>!PR.sent.some(s=>s.id===f.id)&&PR.out.indexOf(f.id)<0).slice(0,Math.max(PR.n-PR.sent.length,0)).map(f=>Object.assign({},f,{sent:false,mine:false,sent_at:null}));
 return {day:'2026-12-18',base:6-PR.out.length,n:PR.n,sent:PR.sent.length,ready:PR.ready,text:PR.text,manager:mgr,rows:sent.concat(nxt)};}
function promoAdmin(){return {base:6-PR.out.length,n:PR.n,sent:PR.sent.length,ready:PR.ready,text:PR.text,optouts:PR.out.length,sent_30:PR.sent.length};}
window.SSMPDBusinessDay={today:()=> '2026-12-18'};
window.SSMPDDb={unsubscribe(){},subscribeTable:()=>null,receptionWorkspaces:()=>Promise.resolve([{id:'live-ws',mode:'live'}]),client:{channel:()=>({on(){return this},subscribe(){return this}}),rpc:(n,a)=>{calls.push([n,a]);
 if(fail[n]){const f=fail[n];delete fail[n];return Promise.resolve({error:f});}
 if(n==='clinic_reception_workspaces')return Promise.resolve({data:[{id:'live-ws',mode:'live'}]});
 if(n==='clinic_reception_journey_hub_snapshot')return Promise.resolve({data:{appointments:[]}});
 if(n==='clinic_finance_overview')return Promise.resolve({data:{can_review:true,needs:[]}});
 if(n==='personal_home_inbox')return Promise.resolve({data:{notices:[],unread:0,limited:false}});if(n==='personal_home_rating_queue')return Promise.resolve({data:[]});
 if(n==='promo_today'){const r=SSMPDAuth.currentAdmin.role;if(['reception','customer_service','super_admin','general_manager','owner'].indexOf(r)<0)return Promise.resolve({error:{message:'refused'}});return Promise.resolve({data:promoToday()});}
 if(n==='promo_mark'){if(a.p_action==='sent'){if(!PR.ready)return Promise.resolve({error:{message:'نص الرسالة لم يكتمل بعد',hint:'stale'}});PR.sent.push({id:a.p_patient,by:SSMPDAuth.currentAdmin.id});}
  else if(a.p_action==='undo')PR.sent=PR.sent.filter(s=>!(s.id===a.p_patient&&s.by===SSMPDAuth.currentAdmin.id));else if(a.p_action==='optout')PR.out.push(a.p_patient);return Promise.resolve({data:promoToday()});}
 if(n==='promo_admin'){if(['super_admin','general_manager','owner'].indexOf(SSMPDAuth.currentAdmin.role)<0)return Promise.resolve({error:{message:'refused'}});if(a.p_action==='text'){PR.text=a.p.text;PR.ready=PR.text.indexOf('...')<0&&PR.text.indexOf('…')<0;}return Promise.resolve({data:promoAdmin()});}
 if(n==='shift_checklist_mine')return Promise.resolve({data:mine()});
 if(n==='shift_checklist_tick'){if(a.p_done)ST.ticks[a.p_task]={at:'2026-12-18T09:40:00Z',note:a.p_note};else delete ST.ticks[a.p_task];return Promise.resolve({data:mine()});}
 if(n==='shift_checklist_followup')return Promise.resolve({data:{from:a.p_from,to:a.p_to,today:'2026-12-18',rows:[row('2026-12-18','rx1','موظفة استقبال (أ)',['t2','t4']),row('2026-12-17','rx1','موظفة استقبال (أ)',[]),row('2026-12-18','rx2','موظفة استقبال (ب)',[])]}});
 if(n==='shift_checklist_admin'){const p=a.p||{};const t=ST.tasks.find(x=>x.id===p.id);
  if(a.p_action==='save'){if(p.mode==='auto'&&!p.source)return Promise.resolve({error:{message:'check'}});if(t)Object.assign(t,{title:p.title,mode:p.mode,source:p.source,open:p.open,weekdays:p.weekdays});else ST.tasks.push(T('n'+ST.tasks.length,p.list,p.title,p.mode,p.source,p.open,99));}
  else if(a.p_action==='hide')t.hidden=true;else if(a.p_action==='restore')t.hidden=false;else if(a.p_action==='settings')ST.cut=p.evening_from;
  else if(a.p_action==='move'){const l=ST.tasks.filter(x=>x.list===t.list&&!x.hidden).sort((x,y)=>x.position-y.position),i=l.indexOf(t),j=p.dir==='up'?i-1:i+1;const q=l[j].position;l[j].position=t.position;t.position=q;}
  return Promise.resolve({data:admin()});}
 return Promise.resolve({data:{generated_at:new Date().toISOString(),tasks:null,content:null,supplies:[]}});}}};
window.SSMPDReception={render:r=>{r.innerHTML='<div id="rx-page" data-section="'+(window.__rxSection||'')+'">الاستقبال</div>';},openSection:async k=>{window.__rxSection=k;document.querySelector('[data-goto="reception_services"]').click();return true;}};
window.SSMPDRenderAccounting={selectSection(){},render:r=>{r.innerHTML='<div id="acc-page">الحسابات</div>';}};
window.SSMPDRenderTasks={render:r=>r.innerHTML='<div id="task-page">المهام</div>'};window.SSMPDRenderLeads={render:r=>r.innerHTML='<div id="leads-page">الليدز</div>'};
</script><script src="/assets/js/lazy-load.js"></script><script src="/assets/js/roles.js"></script><script src="/assets/js/ui-titles.js"></script><script src="/assets/js/finance/finance-today.js"></script><script src="/assets/js/role-landing.js"></script><script src="/assets/js/personal-home.js"></script><script src="/assets/js/app.js"></script><script>__homeApp.shell();</script></body></html>`;
(async()=>{const server=http.createServer((req,res)=>{const u=req.url.split('?')[0];if(u==='/'){res.setHeader('content-type','text/html; charset=utf-8');return res.end(html);}const p=path.join(root,u);if(!p.startsWith(root)||!fs.existsSync(p)){res.statusCode=404;return res.end();}res.setHeader('content-type',p.endsWith('.css')?'text/css; charset=utf-8':'text/javascript; charset=utf-8');let s=fs.readFileSync(p,'utf8');if(u==='/assets/js/app.js')s=s.slice(0,s.indexOf('  // ---------- تشغيل ----------'))+'window.__homeApp={shell:renderShell,go:switchTab};})();';res.end(s);}).listen(0);
const browser=await chromium.launch({args:['--no-sandbox']});const shots=process.env.SC_SHOTS;
const as=async(page,admin)=>{await page.evaluate(a=>{SSMPDAuth.currentAdmin=a;SSMPDRoleLanding.reset();window.__rxSection='';__homeApp.shell();__homeApp.go('home');},admin);await page.waitForSelector('.personal-home');};
const calls=async(page,n)=>(await page.evaluate(()=>calls)).filter(c=>c[0]===n);
const lastAct=async(page,act)=>(await calls(page,'shift_checklist_admin')).filter(c=>c[1].p_action===act).pop()[1];
const snap=async(page,name)=>{if(shots)fs.writeFileSync(path.join(shots,name+'.html'),(await page.content()).replace(/<script[\s\S]*?<\/script>/g,'').replace(/href="\/?assets/g,'href="'+root+'/assets'));};
const wide=async page=>{const s=await page.evaluate(()=>({w:innerWidth,s:document.documentElement.scrollWidth}));assert(s.s<=s.w+1,'no sideways scroll '+JSON.stringify(s));};
try{for(const width of [1440,390]){const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.context().route('https://wa.me/**',r=>r.fulfill({status:200,contentType:'text/html',body:'<p>wa</p>'}));
 await page.goto('http://localhost:'+server.address().port);
 await as(page,{id:'rx1',name:'استقبال',role:'reception'});await page.waitForSelector('[data-sc-card]');
 // the morning task is automatic and opens the list
 assert.match(await page.textContent('[data-sc-row="t3"] small'),/0 من 3 رسالة اليوم/);assert.equal(await page.locator('[data-sc-row="t3"] [data-sc-tick]').count(),0,'automatic: no tick');
 await page.click('[data-sc-row="t3"] [data-sc-open]');await page.waitForSelector('[data-pr-panel] [data-pr-sum]');
 assert.match(await page.textContent('[data-pr-sum]'),/قائمة اليوم — 3 أرقام/);assert.match(await page.textContent('[data-pr-count]'),/تمّ 0 · المتبقي 3/);
 assert.equal(await page.isVisible('[data-pr-wait]'),true,'«...» → waiting');assert.match(await page.textContent('[data-pr-wait]'),/في انتظار المدير/);
 assert.equal(await page.locator('[data-pr-wa]').count(),0,'no wa.me while the text is not ready');assert.equal(await page.locator('[data-pr-sent]').count(),0);
 assert.equal(await page.locator('[data-pr-edit]').count(),0,'reception cannot edit the text');
 assert.deepEqual(await page.$$eval('[data-pr-row]',x=>x.map(e=>e.dataset.prRow)),['p1','p2','p3']);
 assert.match(await page.textContent('[data-pr-row="p1"] small'),/آخر زيارة: مارس 2026/);assert.match(await page.textContent('[data-pr-row="p2"] small'),/لا توجد زيارة مسجّلة/);
 await wide(page);
 // ✕ / «رجوع» / Esc close; the card reloads
 for(const how of ['x','back','esc']){const m0=(await calls(page,'shift_checklist_mine')).length;
  if(how==='x')await page.click('[data-pr-x]');else if(how==='back')await page.click('[data-pr-back]');else await page.keyboard.press('Escape');
  await page.waitForSelector('[data-pr-panel]',{state:'detached'});await page.waitForFunction(m=>calls.filter(c=>c[0]==='shift_checklist_mine').length>m,m0);
  await page.click('[data-sc-row="t3"] [data-sc-open]');await page.waitForSelector('[data-pr-panel] [data-pr-sum]');}
 assert.equal((await calls(page,'promo_mark')).length,0,'closing makes no promo call');
 await page.click('[data-pr-x]');await page.waitForSelector('[data-pr-panel]',{state:'detached'});
 // GM: «الرسائل الدعائية» on the managers' card → «تعديل النص»
 await as(page,{id:'gm1',name:'مدير',role:'general_manager'});await page.waitForSelector('[data-sc-mgr] [data-sc-promo]');
 await page.waitForSelector('[data-sc-promo-wait]');assert.match(await page.textContent('[data-sc-promo-wait]'),/ينتظر عرض هذا الشهر/,'managers\' card warns while «...»');if(shots)await page.locator('[data-sc-mgr]').screenshot({path:path.join(shots,'pr-mgrcard-'+width+'.png')});if(width===390)await snap(page,'pr-mgrcard');
 await page.click('[data-sc-mgr] [data-sc-promo]');await page.waitForSelector('[data-pr-stats]');
 assert.match(await page.textContent('[data-pr-stats]'),/الأرقام المستهدفة 6 · رفضوا الرسائل 0/);assert.match(await page.textContent('[data-pr-wait]'),/تعديل النص/);
 await page.click('[data-pr-edit]');await page.waitForSelector('[data-pr-text]');const t0=(await calls(page,'promo_admin')).filter(c=>c[1].p_action==='text').length;
 await page.click('[data-pr-cancel]');await page.waitForSelector('[data-pr-msg]');assert.equal((await calls(page,'promo_admin')).filter(c=>c[1].p_action==='text').length,t0,'«رجوع» saves nothing');
 const TXT='مرحبًا، يسعد مركز عيادات سونو التخصصية تذكيركم بعرض هذا الشهر على كشف الجلدية. للحجز ردّ على هذه الرسالة.';
 await page.click('[data-pr-edit]');await page.fill('[data-pr-text]',TXT);await page.click('[data-pr-save]');await page.waitForSelector('[data-pr-wa]');
 assert.deepEqual((await calls(page,'promo_admin')).filter(c=>c[1].p_action==='text').pop()[1],{p_action:'text',p:{text:TXT}});
 assert.equal(await page.locator('[data-pr-wait]').count(),0,'ready');assert.match(await page.textContent('.pr-text'),/كشف الجلدية/);
 if(shots){await page.screenshot({path:path.join(shots,'pr-manager-'+width+'.png')});}if(width===390)await snap(page,'pr-manager');
 await wide(page);await page.keyboard.press('Escape');await page.waitForSelector('[data-pr-panel]',{state:'detached'});
 await page.waitForSelector('[data-sc-promo-wait]',{state:'detached'});
 // reception: «واتساب» → wa.me in a new tab with the text; «اتبعتت ✓»; «تراجع»
 for(const role of ['reception','customer_service']){await page.evaluate(()=>{PR.sent=[];PR.out=[];});
  await as(page,{id:'rx1',name:'استقبال',role});await page.waitForSelector('[data-sc-card]');await page.click('[data-sc-row="t3"] [data-sc-open]');await page.waitForSelector('[data-pr-wa]');
  const href=await page.getAttribute('[data-pr-row="p1"] [data-pr-wa]','href');assert.equal(href,'https://wa.me/201000000001?text='+encodeURIComponent(TXT));
  assert.equal(await page.getAttribute('[data-pr-row="p1"] [data-pr-wa]','target'),'_blank');
  const w0=(await calls(page,'promo_mark')).length;const [pop]=await Promise.all([page.waitForEvent('popup'),page.click('[data-pr-row="p1"] [data-pr-wa]')]);await pop.waitForURL(/wa\.me/);assert.match(pop.url(),/^https:\/\/wa\.me\/201000000001\?text=/);await pop.close();
  assert.equal((await calls(page,'promo_mark')).length,w0,'opening WhatsApp records nothing');
  await page.click('[data-pr-row="p1"] [data-pr-sent]');await page.waitForSelector('[data-pr-row="p1"][data-pr-sent-row]');
  assert.deepEqual((await calls(page,'promo_mark')).pop()[1],{p_patient:'p1',p_action:'sent'});
  assert.match(await page.textContent('[data-pr-count]'),/تمّ 1 · المتبقي 2/);assert.match(await page.textContent('[data-pr-row="p1"] small'),/اتبعتت/);
  if(shots&&role==='reception'){await page.screenshot({path:path.join(shots,'pr-list-'+width+'.png')});}if(width===390&&role==='reception')await snap(page,'pr-list');
  await page.click('[data-pr-row="p1"] [data-pr-undo]');await page.waitForSelector('[data-pr-row="p1"] [data-pr-sent]');assert.deepEqual((await calls(page,'promo_mark')).pop()[1],{p_patient:'p1',p_action:'undo'});
  // «لا يريد رسائل»: asks again — «رجوع» no call, «تأكيد» opts out
  const m0=(await calls(page,'promo_mark')).length;
  await page.click('[data-pr-row="p2"] [data-pr-out]');await page.waitForSelector('[data-pr-out-ok]');await page.click('[data-pr-out-no]');await page.waitForSelector('[data-pr-row="p2"] [data-pr-out]');
  assert.equal((await calls(page,'promo_mark')).length,m0,'«رجوع» makes no call');
  await page.click('[data-pr-row="p2"] [data-pr-out]');await page.click('[data-pr-out-ok]');await page.waitForSelector('[data-pr-row="p2"]',{state:'detached'});
  assert.deepEqual((await calls(page,'promo_mark')).pop()[1],{p_patient:'p2',p_action:'optout'});assert.deepEqual(await page.$$eval('[data-pr-row]',x=>x.map(e=>e.dataset.prRow)),['p1','p3','p4']);
  // a stale refusal reloads the list and shows the reason
  const r0=(await calls(page,'promo_today')).length;await page.evaluate(()=>{fail.promo_mark={message:'وصلت رسالة دعائية لهذا الرقم خلال آخر 30 يومًا',hint:'stale'};});
  await page.click('[data-pr-row="p3"] [data-pr-sent]');await page.waitForSelector('[data-pr-err]:not([hidden])');
  assert.match(await page.textContent('[data-pr-err]'),/30 يومًا/);assert((await calls(page,'promo_today')).length>r0,'reloaded');
  await wide(page);await page.click('[data-pr-x]');await page.waitForSelector('[data-pr-panel]',{state:'detached'});}
 // checklist row follows the sends
 await page.evaluate(()=>{PR.sent=[{id:'p1',by:'x'},{id:'p3',by:'x'},{id:'p4',by:'x'}];});await as(page,{id:'rx1',name:'استقبال',role:'reception'});await page.waitForSelector('[data-sc-row="t3"][data-sc-state="auto"]');
 // accountant: no card, no promo
 await as(page,{id:'ac1',name:'محاسب',role:'accountant'});await page.waitForTimeout(150);
 assert.equal(await page.locator('[data-sc-card]').count(),0);assert.equal(await page.locator('[data-sc-promo]').count(),0);
 assert.deepEqual(errors,[]);await page.evaluate(()=>{PR.sent=[];PR.out=[];PR.ready=false;PR.text=PR.text.replace(/كشف الجلدية\./,'...');});await page.close();}
 console.log('PASS shift promo DOM 1440/390: automatic morning task → list, «...» read-only (no wa.me), ✕/«رجوع»/Esc close + card reload, GM «تعديل النص» («رجوع» no call, «حفظ»), reception + customer service «واتساب» (new tab, records nothing) / «اتبعتت ✓» / «تراجع» / «لا يريد رسائل» (asks again) / stale reloads, accountant none');
}finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exit(1)});
