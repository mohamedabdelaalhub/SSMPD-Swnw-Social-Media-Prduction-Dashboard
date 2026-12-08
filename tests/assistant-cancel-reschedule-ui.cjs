// «✦ مساعد الاستقبال» cancels / reschedules (owner 2026-12-08; mig 20261208100000). Covers assets/js/reception/reception-assistant.js and
// supabase/functions/reception-assistant/logic.ts. Playwright on the real reception page (helpers/booking-wizard-harness.cjs): RECEPTION user,
// LIVE workspace, real server functions (20261207700000 + 20261208100000), the REAL logic.ts in the page; only the model's field reading is a
// fixed table per sentence (as in tests/reception-assistant-ui.cjs). 1280 + 390.
//   cancel: two bookings that day → pick list → «ده» → bullets (الحجز / السبب / الاعتماد) → «سجّل» (nothing changes) → «أكّد الإلغاء» → the
//   booking is cancelled with the reason, «✓ الحجز اتلغى» + ✦. reschedule: before → after (فاضي ✓) → «سجّل» → «تراجع — سيبه زي ما هو» (nothing
//   changes) → again → «أكّد التعديل» → moved, «✓ الميعاد اتغيّر».
const assert=require('node:assert/strict'),fs=require('fs'),ts=require('typescript'),{chromium}=require('playwright'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const BASE=fs.readFileSync('supabase/migrations/20261207700000_reception_assistant_pending.sql','utf8'),MIG=fs.readFileSync('supabase/migrations/20261208100000_assistant_cancel_reschedule.sql','utf8');
const LOGIC=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const SHOTS=process.env.RECEPTION_QA,tomorrow=cairoDay(new Date(Date.now()+86400000));
const MARK=async(page,ms)=>{if(!SHOTS)return;await page.evaluate(ms=>{document.querySelectorAll('[data-gk]').forEach(x=>x.remove());ms.forEach(m=>{const el=[...document.querySelectorAll(m.sel)].filter(e=>e.getClientRects().length)[m.nth||0];if(!el)return;const r=el.getBoundingClientRect();
 const b=document.createElement('div');b.setAttribute('data-gk','');Object.assign(b.style,{position:'fixed',left:r.left-4+'px',top:r.top-4+'px',width:r.width+8+'px',height:r.height+8+'px',border:'3px solid #F15A22',borderRadius:'12px',zIndex:2147483646,pointerEvents:'none'});
 const d=document.createElement('div');d.setAttribute('data-gk','');d.textContent=m.n;Object.assign(d.style,{position:'fixed',left:Math.max(2,Math.min(innerWidth-34,(m.side==='left'?r.left-20:r.right-12)))+'px',top:Math.max(2,r.top-20)+'px',width:'32px',height:'32px',borderRadius:'50%',background:'#F15A22',color:'#fff',font:'700 18px/32px system-ui',textAlign:'center',zIndex:2147483647,border:'2px solid #fff'});document.body.append(b,d);});},ms);};
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 let A1,A2,A3;
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,capabilities:['view','book','execute'],seed:async({db,cmd,at,snap})=>{
   await db.exec('reset role');await db.exec("do $$ begin if to_regprocedure('public.has_role(text)') is null then execute $f$create function public.has_role(p text) returns boolean language sql stable as 'select p in (''super_admin'',''general_manager'') and public.my_admin_id()=''61000000-0000-4000-8000-000000000001'''$f$; end if; end $$;");
   await db.exec("do $$ begin if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;");await db.exec(BASE);await db.exec(MIG);
   const pro=snap.providers[0].id,svc=snap.services.find(s=>s.department===snap.providers[0].department).id,pat=snap.patients[0].id,T=t=>new Date(Date.parse(at(t))+86400000).toISOString();
   await cmd('availability',{provider_id:pro,starts_at:T('00:05'),ends_at:T('23:55')});
   const bk=t=>cmd('book',{patient_id:pat,provider_id:pro,service_id:svc,starts_at:T(t),source:'phone',same_day_ok:true,confirm_duplicate:true});
   A1=(await bk('11:00')).id;A2=(await bk('13:00')).id;A3=(await bk('16:00')).id;}});
 const {page,errors,db,w,snap}=h,P='[data-rxa-panel]',pat=snap.patients[0];
 const ex=o=>({intent:'cancel',patient_name:null,patient_phone:null,patient_file:pat.file_no,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,...o});
 const EX={'ألغي حجز بكرة عشان اعتذر':ex({day:tomorrow,reason:'المريض اعتذر'}),'أجّل حجز بكرة الساعة 1 للساعة 3':ex({intent:'reschedule',old_day:tomorrow,old_time:'13:00',day:tomorrow,time:'15:00'}),'أجّل حجز بكرة للساعة 3':ex({intent:'reschedule',old_day:tomorrow,day:tomorrow,time:'15:00'})};
 await page.evaluate(({LOGIC,EX,w})=>{const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
  const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
  window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],client:{rpc,functions:{invoke:async(name,{body})=>{
   const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
   const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
   const ex=Object.assign({},EX[body.message],{appointment_id:body.pick&&body.pick.appointment_id||null});
   return {data:L.propose(ex,snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can),error:null};}}}});
  const tab=document.createElement('button');tab.className='tab-btn active';tab.setAttribute('data-tab','reception_services');tab.hidden=true;document.body.appendChild(tab);},{LOGIC,EX,w});
 const appt=async i=>{await db.exec('reset role');return (await db.query('select status,cancel_reason,starts_at,source from clinic_reception.appointments where id=$1',[i])).rows[0];};
 await page.waitForTimeout(500);await page.click('[data-rxa-fab]');await page.waitForSelector(P,{state:'visible'});
 await page.waitForFunction(()=>/ألغي حجز/.test(document.querySelector('[data-rxa-log]').textContent),null,{timeout:8000});
 const shot=async n=>{if(SHOTS){await page.evaluate(()=>{const l=document.querySelector('[data-rxa-log]');l.scrollTop=l.scrollHeight;});await page.screenshot({path:SHOTS+'/assistant-'+n+'-'+width+'.png'});await page.evaluate(()=>document.querySelectorAll('[data-gk]').forEach(x=>x.remove()));}};
 // ── cancel: two bookings tomorrow → pick list
 await page.fill('[data-rxa-input]','ألغي حجز بكرة عشان اعتذر');await page.click('[data-rxa-send]');
 await page.waitForSelector('[data-rxa-bk]');assert.equal(await page.locator('[data-rxa-bk]').count(),3,'all of tomorrow\'s booked bookings listed');assert(!/الحد اليومي/.test(await page.locator(P).textContent()),'no limit line for the staff member');
 assert.match(await page.locator('.rxa-bot').last().textContent(),/اختر الحجز المراد إلغاؤه:/);assert.deepEqual([...new Set(await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').allTextContents())],['إلغاء'],'the pick says the action (owner «بدل دا»)');
 await MARK(page,[{sel:'.rxa-bot:last-of-type .rxa-pick',n:1},{sel:'[data-rxa-bk]',n:2,side:'left'}]);await shot('cancel-pick');
 await page.locator('[data-rxa-bk]').first().click();await page.waitForSelector('[data-rxa-hold]');
 let bot=await page.locator('.rxa-bot').last().textContent();
 for(const want of ['تفاصيل الإلغاء قبل التسجيل:','الحجز:','السبب: المريض اعتذر','الاعتماد: مش محتاج'])assert(bot.includes(want),'shows '+want+'\n'+bot);
 await MARK(page,[{sel:'.rxa-bot:last-of-type ul',n:1},{sel:'[data-rxa-hold]',n:2},{sel:'[data-rxa-edit]',n:3,side:'left'}]);await shot('cancel-review');
 await page.click('[data-rxa-hold]');await page.waitForSelector('[data-rxa-pending]');
 assert.equal((await appt(A1)).status,'booked','«سجّل» changes nothing');
 assert.match(await page.locator('[data-rxa-pending]').textContent(),/مفيش حاجة اتغيّرت لسه/);
 await MARK(page,[{sel:'[data-rxa-pending] [data-rxa-confirm]',n:1},{sel:'[data-rxa-pending] [data-rxa-cancel]',n:2,side:'left'}]);await shot('cancel-pending');
 await page.click('[data-rxa-pending] [data-rxa-confirm]');await page.waitForFunction(()=>/الحجز اتلغى/.test([...document.querySelectorAll('.rxa-done')].map(x=>x.textContent).join('')));
 let A=await appt(A1);assert.deepEqual([A.status,A.cancel_reason],['cancelled','المريض اعتذر'],'really cancelled with the reason');
 assert.match(await page.locator('.rxa-done').last().textContent(),/✦ أجراه Claude بالنيابة عن/);await shot('cancel-done');
 // ── reschedule: more than one booking → «اختر الحجز المراد تعديله» with «تعديل» buttons (shot only)
 await page.fill('[data-rxa-input]','أجّل حجز بكرة للساعة 3');await page.click('[data-rxa-send]');
 await page.waitForFunction(()=>/اختر الحجز المراد تعديله/.test(document.querySelector('[data-rxa-log]').lastElementChild.textContent));
 assert.deepEqual([...new Set(await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').allTextContents())],['تعديل']);
 await MARK(page,[{sel:'.rxa-bot:last-of-type .rxa-pick',n:1}]);await shot('reschedule-pick');
 // ── reschedule: before → after → «تراجع» → again → «أكّد التعديل»
 const resched=async()=>{await page.fill('[data-rxa-input]','أجّل حجز بكرة الساعة 1 للساعة 3');await page.click('[data-rxa-send]');
   await page.waitForFunction(()=>document.querySelectorAll('[data-rxa-hold]:not([disabled])').length===1);};
 await resched();bot=await page.locator('.rxa-bot').last().textContent();
 for(const want of ['تفاصيل التعديل قبل التسجيل:','قبل:','بعد:','(فاضي ✓)','الاعتماد: مش محتاج'])assert(bot.includes(want),'shows '+want+'\n'+bot);
 await MARK(page,[{sel:'.rxa-bot:last-of-type ul',n:1},{sel:'[data-rxa-hold]:not([disabled])',n:2}]);await shot('reschedule-review');
 await page.locator('[data-rxa-hold]:not([disabled])').click();await page.waitForSelector('[data-rxa-pending] [data-rxa-cancel]');
 assert.match(await page.locator('[data-rxa-pending] [data-rxa-cancel]').textContent(),/تراجع — سيبه زي ما هو/);
 await page.locator('[data-rxa-pending] [data-rxa-cancel]').click();await page.waitForFunction(()=>/اتلغى\./.test([...document.querySelectorAll('.rxa-done.off')].map(x=>x.textContent).join('')));
 assert.equal(Date.parse((await appt(A2)).starts_at),Date.parse(new Date(Date.parse(cairoISO(tomorrow,'13:00'))).toISOString()),'«تراجع» changes nothing');
 await resched();await page.locator('[data-rxa-hold]:not([disabled])').click();await page.waitForSelector('[data-rxa-pending] [data-rxa-confirm]');
 await page.click('[data-rxa-pending] [data-rxa-confirm]');await page.waitForFunction(()=>/الميعاد اتغيّر/.test([...document.querySelectorAll('.rxa-done')].map(x=>x.textContent).join('')));
 A=await appt(A2);assert.equal(Date.parse(A.starts_at),Date.parse(cairoISO(tomorrow,'15:00')),'moved to 3');assert.equal(A.source,'phone','its own fields kept');
 await shot('reschedule-done');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await db.close();}
 console.log('PASS assistant cancel / reschedule UI (reception user, live workspace, real server functions + logic.ts, 1280/390): pick list → bullets → «سجّل» changes nothing → «أكّد الإلغاء» cancels with the reason + ✦; reschedule before → after (فاضي ✓) → «تراجع» changes nothing → «أكّد التعديل» moves it, own fields kept.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
function cairoISO(day,hhmm){const [y,mo,d]=day.split('-').map(Number),[h,mi]=hhmm.split(':').map(Number);const guess=Date.UTC(y,mo-1,d,h-2,mi);const off=new Date(guess).toLocaleString('en-US',{timeZone:'Africa/Cairo',hour12:false,hour:'2-digit'});return new Date(guess+(h-((+off)%24))*3600e3).toISOString();}
