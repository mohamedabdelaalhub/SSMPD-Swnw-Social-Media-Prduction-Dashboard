// «اربط المساعدين» (owner 2026-12-08 via main chat 7): «اسأل المساعد» → «✦ مساعد الاستقبال» + «ودّيني هناك». Covers
// assets/js/hr/staff-assistant.js and assets/js/reception/reception-assistant.js (intentOf / handoff). Playwright on the real reception page
// (helpers/booking-wizard-harness.cjs), LIVE workspace, real server functions (clinic_reception_assistant 20261207700000 + 20261208100000),
// the REAL reception-assistant logic.ts in the page (only the model's field reading is a fixed table); the help assistant's own server
// (staff_assistant_* + assistant-answer) is stubbed; the top-search catalogue is the real search-destinations.js + ui-titles.js.
//   RECEPTION and SUPER ADMIN: «اعملي حجز باسم … بكرة 1» in «اسأل المساعد» → «✦ مساعد الاستقبال» opens by itself with the SAME sentence and
//   its bullets + «سجّل»; «اسأل المساعد» is not asked (no model, no «مالقيتش … افتح طلب»).
//   «عايز أروح للخزنة» → «ودّيني هناك ←» (no model call) → the screen opens. «إزاي أحجز؟» stays an explanation.
//   A reception member WITHOUT booking rights: «احجز …» stays an explanation, never «افتح طلب».  1280 + 390, shots.
const assert=require('node:assert/strict'),fs=require('fs'),ts=require('typescript'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const BASE=fs.readFileSync('supabase/migrations/20261207700000_reception_assistant_pending.sql','utf8'),MIGA=fs.readFileSync('supabase/migrations/20261208100000_assistant_cancel_reschedule.sql','utf8');
const LOGIC=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const SHOTS=process.env.RECEPTION_QA,tomorrow=cairoDay(new Date(Date.now()+86400000));
const SAY='اعملي حجز باسم مريض تجربة 1 مع الدكتور بكرة الساعة 1، جاي من فيسبوك';
const MARK=async(page,ms)=>{if(!SHOTS)return;await page.evaluate(ms=>{document.querySelectorAll('[data-gk]').forEach(x=>x.remove());ms.forEach(m=>{const el=[...document.querySelectorAll(m.sel)].filter(e=>e.getClientRects().length)[m.nth||0];if(!el)return;const r=el.getBoundingClientRect();
 const b=document.createElement('div');b.setAttribute('data-gk','');Object.assign(b.style,{position:'fixed',left:r.left-4+'px',top:r.top-4+'px',width:r.width+8+'px',height:r.height+8+'px',border:'3px solid #F15A22',borderRadius:'12px',zIndex:2147483646,pointerEvents:'none'});
 const d=document.createElement('div');d.setAttribute('data-gk','');d.textContent=m.n;Object.assign(d.style,{position:'fixed',left:Math.max(2,Math.min(innerWidth-34,(m.side==='left'?r.left-20:r.right-12)))+'px',top:Math.max(2,r.top-20)+'px',width:'32px',height:'32px',borderRadius:'50%',background:'#F15A22',color:'#fff',font:'700 18px/32px system-ui',textAlign:'center',zIndex:2147483647,border:'2px solid #fff'});document.body.append(b,d);});},ms);};
async function session(browser,width,role,caps){
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,role,capabilities:caps,seed:async({db,cmd,at,snap})=>{await db.exec('reset role');await db.exec("update clinic_reception.patients set phone='01000'||lpad((abs(hashtext(id::text))%1000000)::text,6,'0') where btrim(phone)=''");   // the harness's files carry no phone; an empty phone is now asked (20261208130000)

   await db.exec('reset role');await db.exec("do $$ begin if to_regprocedure('public.has_role(text)') is null then execute $f$create function public.has_role(p text) returns boolean language sql stable as 'select p in (''super_admin'',''general_manager'') and public.my_admin_id()=''61000000-0000-4000-8000-000000000001'''$f$; end if; end $$;");
   await db.exec("do $$ begin if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;");await db.exec(BASE);await db.exec(MIGA);
   await cmd('availability',{provider_id:snap.providers[0].id,starts_at:new Date(Date.parse(at('00:05'))+86400000).toISOString(),ends_at:new Date(Date.parse(at('23:55'))+86400000).toISOString()});}});
 const {page,w,snap}=h,prov=snap.providers[0],svc=snap.services.find(s=>s.department===prov.department)||snap.services[0],pat=snap.patients[0];
 const EX={[SAY]:{intent:'book',patient_name:null,patient_phone:null,patient_file:pat.file_no,doctor:prov.name,department:null,service:svc.name,day:tomorrow,time:'13:00',source:'فيسبوك',payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null}};
 for(const f of ['assets/js/ui-titles.js','assets/js/search-destinations.js','assets/js/hr/staff-assistant.js','assets/js/floating-dock.js'])await page.addScriptTag({url:'/'+f});
 await page.evaluate(({LOGIC,EX,w})=>{const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
  window.__asked=[];window.__went=[];window.SSMPDApp={switchTab:t=>window.__went.push(t)};window.SSMPDRoles.canModuleAction=()=>true;
  const real=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
  const rpc=(n,a)=>/^staff_assistant_/.test(n)?Promise.resolve({data:n==='staff_assistant_my_requests'?[]:{ok:true},error:null}):real(n,a);
  window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],client:Object.assign({},window.SSMPDDb.client,{rpc,functions:{invoke:async(name,{body})=>{
   if(name==='assistant-answer'){window.__asked.push(body.question);return {data:{ok:true,steps:/ازاي|إزاي/.test(body.question)?['افتح «خدمات العيادات الخارجية»','دوس «حجز موعد»']:[],help_article_id:null,help_title:null,open:null,suggest_request:true,note:'ما لقيتش في مقالات المساعد — افتح طلب للإدارة'},error:null};}
   const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
   const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
   return {data:L.propose(Object.assign({},EX[body.message]),snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can),error:null};}}})});
  const tab=document.createElement('button');tab.className='tab-btn active';tab.setAttribute('data-tab','reception_services');tab.hidden=true;document.body.appendChild(tab);},{LOGIC,EX,w});
 await page.evaluate(()=>window.SSMPDStaffAssistant.mount());await page.waitForSelector('[data-sa-fab]',{state:'attached'});
 return h;
}
const shotOf=async(page,n,width)=>{if(SHOTS){await page.screenshot({path:SHOTS+'/ask-'+n+'-'+width+'.png'});await page.evaluate(()=>document.querySelectorAll('[data-gk]').forEach(x=>x.remove()));}};
const askIt=async(page,text)=>{if(!(await page.locator('.sa-panel').count()))await page.evaluate(()=>{if(window.SSMPDFloatingDock&&innerWidth<=768)window.SSMPDFloatingDock.open();});await page.click('[data-sa-fab]');await page.fill('[data-sa-input]',text);await page.click('[data-sa-send]');};
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390])for(const role of ['reception','super_admin']){
 const tag=role+' '+width,h=await session(browser,width,role,['view','book','execute']),{page,errors,db}=h;
 // 1) an order → «✦ مساعد الاستقبال» opens by itself with the same sentence
 await page.evaluate(()=>{if(window.SSMPDFloatingDock&&innerWidth<=768)window.SSMPDFloatingDock.open();});await page.click('[data-sa-fab]');await page.fill('[data-sa-input]',SAY);
 await MARK(page,[{sel:'[data-sa-input]',n:1},{sel:'[data-sa-send]',n:2,side:'left'}]);if(role==='reception')await shotOf(page,'1-ask',width);
 await page.click('[data-sa-send]');
 await page.waitForSelector('[data-rxa-panel]:not([hidden])',{timeout:15000});await page.waitForSelector('[data-rxa-hold]',{timeout:15000});
 const log=await page.locator('[data-rxa-log]').textContent();
 assert(log.includes(SAY),'the same sentence was sent '+tag);for(const want of ['المريض:','الدكتور:','الخدمة:','الميعاد:','المصدر: فيسبوك'])assert(log.includes(want),'bullets '+want+' '+tag);
 assert.equal(await page.locator('.sa-panel').count(),0,'«اسأل المساعد» closed '+tag);
 assert.deepEqual(await page.evaluate(()=>window.__asked),[],'the help assistant was not asked '+tag);
 assert(!/لقيتش في مقالات|افتح طلب/.test(await page.locator('body').textContent()),'no «مالقيتش … افتح طلب» '+tag);
 await page.evaluate(()=>{const l=document.querySelector('[data-rxa-log]');l.scrollTop=l.scrollHeight;});
 await MARK(page,[{sel:'.rxa-me',n:1},{sel:'.rxa-bot:last-of-type ul',n:2},{sel:'[data-rxa-hold]',n:3}]);if(role==='reception')await shotOf(page,'2-handoff',width);
 await page.waitForTimeout(400);assert(await page.locator('[data-rxa-panel]').isVisible(),'the panel stays open (opened from the help assistant) '+tag);
 await page.click('[data-rxa-close]');assert(await page.locator('[data-rxa-panel]').isHidden(),'✕ closes it '+tag);
 // 2) «عايز أروح للخزنة» → «ودّيني هناك ←» (no model) → goes there
 await askIt(page,'عايز أروح للخزنة');await page.waitForSelector('[data-sa-go]');
 const place=await page.locator('.sa-place').last().textContent();assert.match(place,/^مكانها: «خزينة الاستقبال والحجوزات»/);assert(!/الخطوات|1\./.test(place),'one line, no title, no number '+tag);assert.equal(await page.locator('.sa-place').last().locator('ol').count(),0);assert.deepEqual(await page.evaluate(()=>window.__asked),[],'no model for a place '+tag);
 await MARK(page,[{sel:'.sa-place p',n:1},{sel:'[data-sa-go]',n:2}]);if(role==='reception')await shotOf(page,'3-go',width);
 await page.click('[data-sa-go]');assert.deepEqual(await page.evaluate(()=>window.__went),['booking_cash'],'went there '+tag);assert.equal(await page.locator('.sa-panel').count(),0);
 for(const [q,want] of [['فين شاشة المخزن','المخزن والجرد'],['ودّيني الحسابات','الحسابات'],['عايز أروح للتقارير','التقارير']]){
  await askIt(page,q);await page.waitForFunction(n=>document.querySelectorAll('[data-sa-go]').length>=n,1);
  assert.match(await page.locator('.sa-m').last().textContent(),new RegExp('مكانها: «'+want),q+' '+tag);await page.click('[data-sa-close]');}
 // every known screen: «عايز أروح لـ<اسمها>» / «فين <اسمها>» lands on that screen (the same catalogue as the top search, role-checked)
 if(width===1280){const miss=await page.evaluate(()=>{const T=window.SSMPDUITitles,S=window.SSMPDStaffAssistant,bad=[];
   Object.keys(T.tabs).forEach(tab=>{const name=T.label(tab,window.SSMPDAuth.currentAdmin);for(const q of ['عايز أروح ل'+name,'فين '+name,'ودّيني '+name]){const r=S._navTarget(q);if(!r||r.id!=='tab-'+tab)bad.push(q+' → '+(r?r.id:'—'));}});return {bad,n:Object.keys(T.tabs).length};});
  assert.deepEqual(miss.bad,[],'every screen ('+miss.n+') '+tag);}
 // 3) a how-to question stays an explanation
 await askIt(page,'إزاي أحجز لمريض؟');await page.waitForFunction(()=>window.__asked.length===1);
 assert.equal(await page.locator('[data-rxa-panel]:not([hidden])').count(),0,'a question does not open the reception assistant '+tag);await page.click('[data-sa-close]');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+tag);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await db.close();}
 // 4) a reception member WITHOUT booking: «احجز» → the explanation, never «افتح طلب»
 const h=await session(browser,390,'reception',['view']),{page,db}=h;
 await askIt(page,SAY);await page.waitForFunction(()=>window.__asked.length===1);await page.waitForSelector('.sa-steps');
 const t=await page.locator('.sa-panel').textContent();assert.match(t,/حسابك مالوش صلاحية الحجز/);assert(!/لقيتش في مقالات|افتح طلب/.test(t),'no «افتح طلب» for an order');
 assert.equal(await page.locator('[data-rxa-panel]:not([hidden])').count(),0);
 await MARK(page,[{sel:'.sa-m:last-of-type',n:1}]);await shotOf(page,'4-no-right',390);await page.close();await db.close();
 console.log('PASS ask ↔ reception assistant (real page, live workspace, real server functions + logic.ts; reception + super admin, 1280/390): «اعملي حجز …» opens «✦ مساعد الاستقبال» with the same sentence and its bullets (help assistant not asked, no «افتح طلب»); «عايز أروح للخزنة / فين المخزن / ودّيني الحسابات / التقارير» → «ودّيني هناك ←» and it goes; «إزاي أحجز» stays an explanation; without booking rights the explanation stays, never «افتح طلب».');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
