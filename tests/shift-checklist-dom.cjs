// ci:fast
// «مهام الشيفت اليومية» phase 1 (owner 2026-12-18): real Chromium, the real app shell + personal home + role-landing, the module lazy-loaded.
// Reception / customer service (live workspace): the card of the employee's shift, «افتح» opens the section, a manual task «تمّت ✓» with a
// note (✕ / «رجوع» / Esc close without a call), «تراجع», a stale answer reloads. GM / super admin: «متابعة مهام الشيفتات» today / 7 days /
// one day (→ back), «تعديل القوائم»: move, edit (auto needs a source), add, hide, restore, cutoff; ✕ closes. Others see neither.
// Mocked RPCs with server-like state; widths 1440 and 390, no sideways scroll, no page errors.
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/personal-home.css"><link rel="stylesheet" href="/assets/css/role-landing.css"></head><body><div id="app-root"></div><script>
window.calls=[];window.fail={};window.SSMPDToast={show(){},error(){}};window.SSMPDI18n={textHtml:s=>s,t:s=>s,buttonHtml:()=>''};window.SSMPD_CONFIG={centerName:'سونو'};
window.SSMPDAuth={currentAdmin:{id:'rx1',name:'استقبال',role:'reception'}};
const T=(id,list,title,mode,src,open,pos)=>({id,list,title,mode,source:src,open,weekdays:null,position:pos,hidden:false});
window.ST={cut:'16:00',ticks:{},tasks:[T('t1','morning','تسجيل وصول المرضى','auto','cases','journey',1),T('t2','morning','التأكيد على المرضى','auto','confirm_today','appointments',2),T('t3','morning','إرسال الرسائل الدعائية للمرضى','manual',null,null,3),T('t4','morning','تسجيل الأرشيف','auto','archive','archive',4),T('t5','evening','تقفيل اليوم','auto','day_closed','operations',1)]};
const AUTO={t1:['auto','14 مريض سُجِّل وصوله'],t2:['none','6 من 9 لم تُؤكَّد بعد'],t4:['none','لم يُرفع شيء بعد'],t5:['none','الوردية مفتوحة']};
function state(list){return ST.tasks.filter(t=>t.list===list&&!t.hidden).sort((a,b)=>a.position-b.position).map(t=>t.mode==='auto'?{id:t.id,title:t.title,mode:'auto',open:t.open,state:(AUTO[t.id]||['none','—'])[0],sub:(AUTO[t.id]||['none','—'])[1]}:{id:t.id,title:t.title,mode:'manual',open:t.open,state:ST.ticks[t.id]?'manual':'none',at:ST.ticks[t.id]&&ST.ticks[t.id].at,note:ST.ticks[t.id]&&ST.ticks[t.id].note});}
function mine(){const r=SSMPDAuth.currentAdmin.role;if(r!=='reception'&&r!=='customer_service')return {show:false};const ts=state('morning');return {show:true,day:'2026-12-18',list:'morning',evening_from:ST.cut,opened_at:'2026-12-18T07:00:00Z',done:ts.filter(t=>t.state!=='none').length,total:ts.length,tasks:ts};}
function admin(){return {evening_from:ST.cut,tasks:ST.tasks.map(t=>Object.assign({},t)).sort((a,b)=>a.list.localeCompare(b.list)||a.position-b.position)};}
function row(day,id,name,miss){const ts=state('morning').map(t=>Object.assign({},t,{state:miss.indexOf(t.id)>=0?'none':(t.mode==='manual'?'manual':'auto'),at:'2026-12-18T09:40:00Z',note:t.mode==='manual'?'تم':null}));return {day,admin_id:id,name,list:'morning',opened_at:day+'T07:00:00Z',done:ts.filter(t=>t.state!=='none').length,total:ts.length,tasks:ts};}
window.SSMPDBusinessDay={today:()=> '2026-12-18'};
window.SSMPDDb={unsubscribe(){},subscribeTable:()=>null,receptionWorkspaces:()=>Promise.resolve([{id:'live-ws',mode:'live'}]),client:{channel:()=>({on(){return this},subscribe(){return this}}),rpc:(n,a)=>{calls.push([n,a]);
 if(fail[n]){const f=fail[n];delete fail[n];return Promise.resolve({error:f});}
 if(n==='clinic_reception_workspaces')return Promise.resolve({data:[{id:'live-ws',mode:'live'}]});
 if(n==='clinic_reception_journey_hub_snapshot')return Promise.resolve({data:{appointments:[]}});
 if(n==='clinic_finance_overview')return Promise.resolve({data:{can_review:true,needs:[]}});
 if(n==='personal_home_inbox')return Promise.resolve({data:{notices:[],unread:0,limited:false}});if(n==='personal_home_rating_queue')return Promise.resolve({data:[]});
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
try{for(const width of [1440,390]){const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));await page.goto('http://localhost:'+server.address().port);
 await page.evaluate(()=>{ST.ticks={};});await as(page,{id:'rx1',name:'استقبال',role:'reception'});
 // reception: the card
 await page.waitForSelector('[data-sc-card]');
 assert.match(await page.textContent('[data-sc-card] h3'),/مهام الشيفت الصباحي/);assert.match(await page.textContent('[data-sc-count]'),/^1 من 4$/);
 assert.deepEqual(await page.$$eval('[data-sc-row]',x=>x.map(e=>e.dataset.scState)),['auto','none','none','none']);
 assert.equal(await page.locator('[data-sc-row="t1"] .sc-m.sc-auto').count(),1,'auto mark');assert.match(await page.textContent('[data-sc-row="t1"] small'),/^تلقائي14 مريض سُجِّل وصوله$/);
 // owner 2026-12-19: every row carries «تلقائي» or «يُعلَّم يدويًا»; automatic rows have no hand tick
 assert.deepEqual(await page.$$eval('[data-sc-row]',x=>x.map(e=>[...e.querySelectorAll('[data-sc-kind]')].map(k=>k.dataset.scKind+':'+k.textContent).join())),['auto:تلقائي','auto:تلقائي','manual:يُعلَّم يدويًا','auto:تلقائي']);
 assert.equal(await page.locator('[data-sc-row]:has([data-sc-kind="auto"]) [data-sc-tick]').count(),0,'automatic rows cannot be ticked');
 assert.equal(await page.locator('[data-sc-row]:has([data-sc-kind="manual"]) [data-sc-tick]').count(),1);
 assert.match(await page.getAttribute('[data-sc-row="t1"] [data-sc-kind]','title'),/لا يُعلَّم باليد/);assert.match(await page.textContent('.sc-legend'),/«تلقائي» = يتعلّم وحده/);
 assert.equal(await page.locator('[data-sc-row="t1"] [data-sc-tick]').count(),0,'auto task has no tick');
 assert.equal(await page.locator('[data-rl-scm]:not([hidden])').count(),0,'reception has no manager card');
 if(shots)await page.locator('[data-sc-card]').screenshot({path:path.join(shots,'sc-card-'+width+'.png')});if(width===390)await snap(page,'sc-card');
 await wide(page);
 // «افتح» → the reception section
 await page.click('[data-sc-row="t1"] [data-sc-open]');await page.waitForSelector('#rx-page[data-section="journey"]');
 await as(page,{id:'rx1',name:'استقبال',role:'reception'});await page.waitForSelector('[data-sc-card]');
 // manual tick: ✕, رجوع and Esc close without a call
 for(const close of ['[data-sc-x]','[data-sc-back]','Escape']){await page.click('[data-sc-row="t3"] [data-sc-tick]');await page.waitForSelector('[data-sc-sheet]');
  if(close==='Escape')await page.keyboard.press('Escape');else await page.click(close);await page.waitForSelector('[data-sc-sheet]',{state:'detached'});}
 assert.equal((await calls(page,'shift_checklist_tick')).length,0);
 await page.click('[data-sc-row="t3"] [data-sc-tick]');await page.fill('[data-sc-note]','تم إرسال 10 رسائل');
 if(shots)await page.screenshot({path:path.join(shots,'sc-sheet-'+width+'.png')});
 await page.click('[data-sc-done]');await page.waitForSelector('[data-sc-sheet]',{state:'detached'});
 assert.deepEqual((await calls(page,'shift_checklist_tick')).pop()[1],{p_task:'t3',p_done:true,p_note:'تم إرسال 10 رسائل'});
 await page.waitForSelector('[data-sc-row="t3"][data-sc-state="manual"]');assert.match(await page.textContent('[data-sc-row="t3"] small'),/^يُعلَّم يدويًاعلّمتها .+ · تم إرسال 10 رسائل$/);assert.match(await page.textContent('[data-sc-count]'),/^2 من 4$/);
 await page.click('[data-sc-untick="t3"]');await page.waitForSelector('[data-sc-row="t3"][data-sc-state="none"]');
 assert.deepEqual((await calls(page,'shift_checklist_tick')).pop()[1],{p_task:'t3',p_done:false,p_note:null});
 // a server refusal shows in the window; stale reloads the card
 await page.evaluate(()=>{fail.shift_checklist_tick={message:'المهمة ليست في قائمتك اليوم',hint:'stale'};});
 const before=(await calls(page,'shift_checklist_mine')).length;
 await page.click('[data-sc-row="t3"] [data-sc-tick]');await page.click('[data-sc-done]');await page.waitForSelector('[data-sc-serr]:not([hidden])');
 assert.match(await page.textContent('[data-sc-serr]'),/ليست في قائمتك/);await page.waitForFunction(n=>calls.filter(c=>c[0]==='shift_checklist_mine').length>n,before);await page.click('[data-sc-x]');
 // customer service: the card too
 await as(page,{id:'cs1',name:'خدمة عملاء',role:'customer_service'});await page.waitForSelector('[data-sc-card]');
 // accountant: neither
 await as(page,{id:'acc1',name:'محاسب',role:'accountant',module_permissions:[{module_key:'accounting',can_view:true}]});await page.waitForSelector('[data-rl-kind="finance"]');await page.waitForTimeout(300);
 assert.equal(await page.locator('[data-sc-card],[data-sc-mgr]').count(),0,'accountant sees neither');
 // GM: «متابعة مهام الشيفتات»
 await as(page,{id:'gm1',name:'مدير',role:'general_manager'});await page.waitForSelector('[data-sc-mgr]');assert.equal(await page.locator('[data-sc-card]').count(),0);
 await page.click('[data-sc-follow]');await page.waitForSelector('[data-sc-emp]');
 assert.deepEqual(await calls(page,'shift_checklist_followup').then(c=>c.pop()[1]),{p_from:'2026-12-12',p_to:'2026-12-18'});
 assert.equal(await page.locator('.sc-emp').count(),2,'today: two employees');assert.match(await page.textContent('.sc-emp'),/لم يتم: التأكيد على المرضى · تسجيل الأرشيف/);
 assert.equal(await page.textContent('[data-sc-pback]'),'✕');
 if(shots)await page.screenshot({path:path.join(shots,'sc-follow-'+width+'.png')});if(width===390)await snap(page,'sc-follow');
 await wide(page);
 await page.click('.sc-emp');await page.waitForSelector('[data-sc-ptitle]:has-text("تفاصيل اليوم")');assert.equal(await page.textContent('[data-sc-pback]'),'→');
 assert.match(await page.textContent('[data-sc-pbody]'),/يدوي · .*«تم»/);
 await page.click('[data-sc-pback]');await page.waitForSelector('[data-sc-tab="week"]');
 await page.click('[data-sc-tab="week"]');await page.waitForSelector('.sc-tbl');
 assert.equal(await page.locator('.sc-tbl tbody tr').count(),2);assert.equal(await page.locator('.sc-tbl button.sc-dot').count(),3);
 if(shots)await page.screenshot({path:path.join(shots,'sc-week-'+width+'.png')});if(width===390)await snap(page,'sc-week');
 await page.click('.sc-tbl button.sc-dot.sc-g >> nth=0');await page.waitForSelector('[data-sc-ptitle]:has-text("تفاصيل اليوم")');await page.click('[data-sc-pback]');
 // the lists
 await page.click('[data-sc-pbody] [data-sc-edit]');await page.waitForSelector('[data-sc-ed]');
 assert.deepEqual(await page.$$eval('[data-sc-ed]',x=>x.map(e=>e.dataset.scEd)),['t1','t2','t3','t4']);
 if(shots)await page.screenshot({path:path.join(shots,'sc-lists-'+width+'.png')});if(width===390)await snap(page,'sc-lists');
 await page.click('[data-sc-up="t2"]');await page.waitForFunction(()=>document.querySelector('[data-sc-ed]').dataset.scEd==='t2');
 assert.deepEqual(await lastAct(page,'move'),{p_action:'move',p:{id:'t2',dir:'up'}});
 await page.click('[data-sc-ed-open="t3"]');await page.waitForSelector('[data-sc-form]');assert.equal(await page.isVisible('[data-sc-src]'),false,'manual: no source');
 await page.selectOption('[data-sc-form] select[name=mode]','auto');assert.equal(await page.isVisible('[data-sc-src]'),true);
 const n0=(await calls(page,'shift_checklist_admin')).length;await page.click('[data-sc-save]');await page.waitForSelector('[data-sc-ferr]:not([hidden])');assert.equal((await calls(page,'shift_checklist_admin')).length,n0,'auto without a source: no call');
 await page.selectOption('[data-sc-form] select[name=mode]','manual');await page.fill('[data-sc-form] input[name=title]','إرسال الرسائل الدعائية');await page.check('[data-sc-form] input[name=day][value="0"]');await page.check('[data-sc-form] input[name=day][value="1"]');
 await page.click('[data-sc-save]');await page.waitForSelector('[data-sc-ed="t3"]');
 assert.deepEqual(await lastAct(page,'save'),{p_action:'save',p:{id:'t3',list:'morning',title:'إرسال الرسائل الدعائية',mode:'manual',source:null,open:null,weekdays:[0,1]}});
 assert.match(await page.textContent('[data-sc-ed="t3"]'),/الأحد، الاثنين/);
 await page.click('[data-sc-add]');await page.waitForSelector('[data-sc-form]');assert.equal(await page.textContent('[data-sc-ptitle]'),'مهمة جديدة');await page.click('[data-sc-cancel]');await page.waitForSelector('[data-sc-ed]');
 await page.click('[data-sc-add]');await page.fill('[data-sc-form] input[name=title]','مراجعة جدول الغد');await page.selectOption('[data-sc-form] select[name=open]','appointments');await page.click('[data-sc-save]');await page.waitForSelector('[data-sc-ed]:has-text("مراجعة جدول الغد")');
 assert.deepEqual((await lastAct(page,'save')).p,{id:null,list:'morning',title:'مراجعة جدول الغد',mode:'manual',source:null,open:'appointments',weekdays:null});
 await page.click('[data-sc-ed-open="t4"]');await page.click('[data-sc-hide]');await page.waitForSelector('details.sc-box');assert.equal(await page.locator('[data-sc-ed="t4"]').count(),0);
 await page.click('details.sc-box summary');await page.click('[data-sc-restore="t4"]');await page.waitForSelector('[data-sc-ed="t4"]');
 await page.click('[data-sc-list="evening"]');await page.waitForSelector('[data-sc-ed="t5"]');
 assert.equal(await page.inputValue('[data-sc-cut] select[name=t]'),'16:00');assert.match(await page.textContent('[data-sc-cut] option[value="16:00"]'),/^4:00 م$/);await page.selectOption('[data-sc-cut] select[name=t]','15:30');await page.click('[data-sc-cut] button');await page.waitForFunction(()=>ST.cut==='15:30');
 assert.deepEqual(await lastAct(page,'settings'),{p_action:'settings',p:{evening_from:'15:30'}});
 await wide(page);
 await page.click('[data-sc-pback]');await page.waitForSelector('[data-sc-tab]');await page.click('[data-sc-pback]');await page.waitForSelector('[data-sc-panel]',{state:'detached'});
 // «تعديل القوائم» straight from the home; ✕ closes
 await page.click('[data-sc-mgr] [data-sc-edit]');await page.waitForSelector('[data-sc-ed]');assert.equal(await page.textContent('[data-sc-pback]'),'✕');await page.click('[data-sc-pback]');await page.waitForSelector('[data-sc-panel]',{state:'detached'});
 // super admin too
 await as(page,{id:'sa1',name:'سوبر',role:'super_admin'});await page.waitForSelector('[data-sc-mgr]');
 assert.deepEqual(errors,[]);await page.close();
 await browser.newPage().then(p=>p.close());}
 console.log('PASS shift checklist DOM 1440/390: reception + customer service card (auto/manual/none, «افتح» → section, «تمّت ✓» with note, ✕/«رجوع»/Esc without a call, «تراجع», stale reloads), accountant none, GM/super admin follow-up today/7 days/day (→ back), lists move/edit (auto needs a source)/add/hide/restore/cutoff, ✕ closes; mocked RPCs');
}finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exit(1)});
