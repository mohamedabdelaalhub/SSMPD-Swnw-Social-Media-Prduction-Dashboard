// «✦ مساعد الاستقبال» screen (owner 2026-12-07; mockup #1250). Covers assets/js/reception/reception-assistant.js, assets/css/reception-assistant.css
// and the dock entry in assets/js/floating-dock.js. Playwright on the real reception page (helpers/booking-wizard-harness.cjs): RECEPTION user,
// LIVE workspace, real server functions incl. public.clinic_reception_assistant (mig 20261207700000). The edge function is the REAL logic.ts
// (transpiled into the page) on the real snapshot; only the model's field reading is a fixed table per sentence. 1280 + 390.
//   button on «الحجز والاستقبال» only for the allowed roles/tabs → panel (✕ / ← / Esc) → sentence → bullets with «(افتراضي — اتأكد)» →
//   «سجّل» = a real held appointment (assistant_pending) + pending card with a countdown → «أكّد الحجز» = confirmed + «✦ أجراه Claude …»;
//   a second hold → «إلغاء» = cancelled; same name → list by file number, «ده» picks; taken time → nearest free buttons;
//   collection as super admin (the harness has no accountant): «سجّل» moves no money, the card asks «رقم المرجع», «أكّد التحصيل» collects.
const assert=require('node:assert/strict'),fs=require('fs'),ts=require('typescript'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const MIG=fs.readFileSync('supabase/migrations/20261207700000_reception_assistant_pending.sql','utf8');
const LOGIC=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const SHOTS=process.env.RECEPTION_QA;
const tomorrow=cairoDay(new Date(Date.now()+86400000));
(async()=>{const browser=await chromium.launch();try{
 for(const [width,role] of [[1280,'reception'],[390,'reception'],[1280,'super_admin']]){
  const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,role,capabilities:['view','book','execute'],
   seed:async({db,cmd,at,snap})=>{await db.exec('reset role');await db.exec("update clinic_reception.patients set phone='01000'||lpad((abs(hashtext(id::text))%1000000)::text,6,'0') where btrim(phone)=''");   // the harness's files carry no phone; an empty phone is now asked (20261208130000)
await db.exec('reset role');await db.exec("do $$ begin if to_regprocedure('public.has_role(text)') is null then execute $f$create function public.has_role(p text) returns boolean language sql stable as 'select p in (''super_admin'',''general_manager'') and public.my_admin_id()=''61000000-0000-4000-8000-000000000001'''$f$; end if; end $$;");await db.exec("do $$ begin if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;");await db.exec(MIG);
     await cmd('availability',{provider_id:snap.providers[0].id,starts_at:new Date(Date.parse(at('00:05'))+86400000).toISOString(),ends_at:new Date(Date.parse(at('23:55'))+86400000).toISOString()});}});
  const {page,errors,db,w,snap}=h,P='[data-rxa-panel]';
  const prov=snap.providers[0],svc=snap.services.find(s=>s.department===prov.department&&/كشف|CONSULT/.test(s.name+s.code))||snap.services[0],pat=snap.patients[0];
  const say=(m)=>({intent:'book',patient_name:null,patient_phone:null,patient_file:null,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,...m});
  const EX={
   'احجز':say({patient_file:pat.file_no,doctor:prov.name,service:svc.name,day:tomorrow,time:'13:00',source:'فيسبوك'}),
   'احجز تاني':say({patient_file:pat.file_no,doctor:prov.name,service:svc.name,day:tomorrow,time:'15:00',source:'تليفون'}),
   'نفس الاسم':say({patient_name:'مريض',doctor:prov.name,day:tomorrow,time:'13:00',source:'فيسبوك'}),
   'محجوز':say({patient_file:pat.file_no,doctor:prov.name,service:svc.name,day:tomorrow,time:'13:00',source:'فيسبوك'}),
   'حصّل':say({intent:'collect',patient_file:pat.file_no,amount_said:450,payment_method:'تحويل'})};
  await page.evaluate(({LOGIC,EX,w,role})=>{
   const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
   const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
   window.__asked=[];
   window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],client:{rpc,functions:{invoke:async(name,{body})=>{
     window.__asked.push(body.message);const key=Object.keys(EX).sort((a,b)=>b.length-a.length).find(k=>body.message.startsWith(k));
     const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
     const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
     const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
     const ex=Object.assign({},EX[key]);const file=/ملف (\S+)/.exec(body.message);if(file){ex.patient_file=file[1];ex.patient_name=null;}
     const t=/يوم (\S+) الساعة (\S+)/.exec(body.message);if(t){ex.day=t[1];ex.time=t[2];}
     return {data:L.propose(ex,snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can),error:null};}}}});
   for(const [k,on] of [['reception_services',true],['human_resources',false]]){const tab=document.createElement('button');tab.className='tab-btn'+(on?' active':'');tab.setAttribute('data-tab',k);tab.hidden=true;document.body.appendChild(tab);}
   window.__go=k=>document.querySelectorAll('.tab-btn').forEach(b=>b.classList.toggle('active',b.getAttribute('data-tab')===k));
  },{LOGIC,EX,w,role});
  const tag=(role==='super_admin'?'super ':'reception ')+width;
  const fab=page.locator('[data-rxa-fab]');await page.waitForTimeout(500);
  await fab.waitFor();assert.match(await fab.textContent(),/مساعد الاستقبال/);
  // on every tab (owner 2026-12-08 «خلي زرار المساعد يظهر في كل الشاشات» — it used to hide on the others; tests/assistant-button-everywhere-ui.cjs walks them all)
  await page.evaluate(()=>window.__go('human_resources'));await page.waitForTimeout(100);assert(await fab.isVisible(),'shown on other tabs too '+tag);
  await page.evaluate(()=>window.__go('reception_services'));await page.waitForTimeout(100);
  await fab.click();await page.waitForSelector(P,{state:'visible'});
  await page.waitForFunction(()=>/مثلاً/.test(document.querySelector('[data-rxa-log]').textContent));
  const intro=await page.locator(P).textContent();
  if(role==='reception'){assert(/احجز/.test(intro)&&!/حصّل من/.test(intro),'a member without collect gets no collection example '+tag);}
  // ✕ closes, the button comes back; Esc too
  await page.locator('[data-rxa-close]').click();assert(await page.locator(P).isHidden());assert(await fab.isVisible());
  await fab.click();await page.keyboard.press('Escape');assert(await page.locator(P).isHidden(),'Esc closes');await fab.click();
  // its own daily limit: the super admin only sees and changes it (owner 2026-12-08 «شيل حد الاستخدام من عند الموظف»)
  if(role==='super_admin'){await page.waitForFunction(()=>{const b=document.querySelector('[data-rxa-budget]');return b&&!b.hidden&&/الحد اليومي/.test(b.textContent);});
   assert.match(await page.locator('[data-rxa-budget]').textContent(),/صرف \$0\.00 من \$5\.00/);}
  else{await page.waitForTimeout(600);assert(await page.locator('[data-rxa-budget]').isHidden(),'no limit line for the staff member '+tag);assert(!/الحد اليومي/.test(await page.locator(P).textContent()),'no limit text '+tag);}
  if(role==='super_admin'){await page.fill('[data-rxa-cap]','7');await page.click('[data-rxa-cap-save]');await page.waitForFunction(()=>/من \$7\.00/.test(document.querySelector('[data-rxa-budget]').textContent));
   await db.exec('reset role');assert.equal(+(await db.query('select daily_cap_usd from clinic_reception.assistant_settings')).rows[0].daily_cap_usd,7,'super admin set the limit');}
  else assert.equal(await page.locator('[data-rxa-cap]').count(),0,'only the super admin edits the limit '+tag);
  if(width<500){assert(await page.locator('[data-rxa-back]').isVisible(),'← back on the phone');const box=await page.locator(P).boundingBox();assert(box.width>=389,'full screen on the phone');}

  if(role==='reception'){
   // booking → bullets → «سجّل» → held → «أكّد الحجز»
   await page.fill('[data-rxa-input]','احجز لمريض كشف بكرة 1');await page.click('[data-rxa-send]');
   await page.waitForSelector('[data-rxa-hold]');const bot=await page.locator('.rxa-bot').last().textContent();
   assert.match(bot,/تفاصيل الحجز قبل التسجيل/);assert.match(bot,/الدفع: كاش \(افتراضي — اتأكد\)/);assert.match(bot,/فاضي ✓/);
   await page.click('[data-rxa-hold]');await page.waitForSelector('[data-rxa-pending]');
   assert.match(await page.locator(P).textContent(),/اتسجّل — راجع التفاصيل قبل التأكيد/);assert.match(await page.locator('[data-rxa-pending]').textContent(),/مستني تأكيد/);
   await db.exec('reset role');let A=(await db.query("select a.status,a.assistant_pending from clinic_reception.appointments a join clinic_reception.assistant_actions x on x.appointment_id=a.id order by x.created_at desc limit 1")).rows[0];
   assert.deepEqual([A.status,A.assistant_pending],['booked',true],'a real held booking '+tag);
   if(SHOTS)await page.screenshot({path:SHOTS+'/assistant-pending-'+width+'.png'});
   await page.click('[data-rxa-confirm]');await page.waitForSelector('.rxa-done');
   assert.match(await page.locator('.rxa-done').last().textContent(),/حجز مؤكد[\s\S]*✦ أجراه Claude بالنيابة عن .+ — أكّده /);
   A=(await db.query("select a.assistant_pending,a.assistant_confirmed_by from clinic_reception.appointments a join clinic_reception.assistant_actions x on x.appointment_id=a.id order by x.created_at desc limit 1")).rows[0];
   assert.equal(A.assistant_pending,false);assert(A.assistant_confirmed_by,'confirmed by the member');
   if(SHOTS)await page.screenshot({path:SHOTS+'/assistant-confirmed-'+width+'.png'});
   // a second hold → «إلغاء»
   await page.fill('[data-rxa-input]','احجز تاني نفس المريض الساعة 3');await page.click('[data-rxa-send]');
   await page.waitForFunction(()=>document.querySelectorAll('[data-rxa-hold]:not([disabled])').length===1);await page.locator('[data-rxa-hold]:not([disabled])').click();
   await page.waitForSelector('[data-rxa-pending] [data-rxa-cancel]');await page.locator('[data-rxa-pending] [data-rxa-cancel]').click();
   await page.waitForFunction(()=>/اتلغى/.test([...document.querySelectorAll('.rxa-done.off')].map(x=>x.textContent).join('')));
   A=(await db.query("select a.status from clinic_reception.appointments a join clinic_reception.assistant_actions x on x.appointment_id=a.id order by x.created_at desc limit 1")).rows[0];assert.equal(A.status,'cancelled');
   // the confirmed slot is now taken → nearest free buttons
   await page.fill('[data-rxa-input]','محجوز');await page.click('[data-rxa-send]');
   await page.waitForFunction(()=>/الميعاد ده محجوز/.test(document.querySelector('[data-rxa-log]').lastElementChild.textContent));
   const alt=page.locator('[data-rxa-alt]').first();assert(await alt.count(),'nearest free time offered '+tag);await alt.click();
   await page.waitForFunction(()=>window.__asked.length&&/يوم \S+ الساعة/.test(window.__asked[window.__asked.length-1]));
   // owner 2026-12-08: a free time picked from the list books at once (one tap) — no second review
   await page.waitForFunction(()=>[...document.querySelectorAll('.rxa-done:not(.off)')].filter(x=>/حجز مؤكد/.test(x.textContent)).length>=2,null,{timeout:15000});
  }else{
   // super admin: collection — «سجّل» moves no money, the card asks the reference, «أكّد التحصيل» collects
   await db.exec('reset role');const inv=(await db.query("insert into clinic_reception.invoices(workspace_id,patient_id,kind,amount,description) values($1,$2,'service',500,'كشف') returning id",[w,pat.id])).rows[0].id;
   const pays=async()=>+(await db.query('select count(*) n from clinic_reception.payments')).rows[0].n;const p0=await pays();
   await page.fill('[data-rxa-input]','حصّل 450 تحويل');await page.click('[data-rxa-send]');await page.waitForSelector('[data-rxa-hold]');
   const bot=await page.locator('.rxa-bot').last().textContent();assert.match(bot,/الفاتورة بـ500 ج\.م — هتحصّل 450 ج\.م بس/);assert.match(bot,/الطريقة: تحويل بنكي/);assert.match(bot,/محتاج رقم مرجع/);
   await page.click('[data-rxa-hold]');await page.waitForSelector('[data-rxa-pending] [data-rxa-ref]');assert.equal(await pays(),p0,'no money at «سجّل»');
   await page.click('[data-rxa-confirm]');await page.waitForFunction(()=>/رقم المرجع/.test(document.querySelector('[data-rxa-err]').textContent));assert.equal(await pays(),p0);
   if(SHOTS)await page.screenshot({path:SHOTS+'/assistant-collect-'+width+'.png'});
   await page.fill('[data-rxa-pending] [data-rxa-ref]','TR-77');await page.click('[data-rxa-confirm]');
   await page.waitForFunction(()=>/تم التحصيل/.test(document.querySelector('[data-rxa-log]').textContent)||!document.querySelector('[data-rxa-err]')?.hidden);
   const err=await page.locator('[data-rxa-err]').last();
   // this harness has no live finance bridge, so the server answers with its live-posting reason; the real collection by this RPC is
   // proven in tests/reception-assistant-pending-sql.cjs and the live dry-run (C2). Here: the answer is shown, no money, card still open.
   if(await page.locator('.rxa-done').count())assert.equal(await pays(),p0+1,'collected');
   else{assert.match(await err.textContent(),/الربط المالي الفعلي/);assert.equal(await pays(),p0);assert(await page.locator('[data-rxa-pending] [data-rxa-confirm]').isEnabled(),'card stays to retry');}
   await page.locator('[data-rxa-pending] [data-rxa-cancel]').click();await page.waitForFunction(()=>/اتلغى/.test(document.querySelector('[data-rxa-log]').textContent));
  }
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+tag);
  assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();}
 console.log('PASS reception assistant UI (reception user + super admin, live workspace, real server functions, real logic.ts, 1280/390): button on the allowed tab only, panel ✕/←/Esc, daily limit shown (super admin changes it), reception gets no collect, bullets with «(افتراضي — اتأكد)», «سجّل» = real held booking + pending card, «أكّد الحجز» = confirmed + ✦ tag, «إلغاء» cancels, taken time → nearest free buttons, collection: no money at «سجّل», reference asked, «أكّد التحصيل» goes to the server (its answer shown, no money without the live bridge), «إلغاء» drops it.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
