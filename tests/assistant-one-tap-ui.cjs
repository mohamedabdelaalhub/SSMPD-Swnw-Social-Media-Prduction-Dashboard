// «نفّذ» بضغطة واحدة (owner 2026-12-08 via main chat 7: «مش عايز الموظف يدوس على زراير كتير جوه الشات، يكتب الطلب والزرار المناسب يطلع
// له او الاجراء المناسب يتعمل اوتوماتيك»). Covers assets/js/reception/reception-assistant.js + supabase/functions/reception-assistant/logic.ts.
// Playwright on the real reception page (helpers/booking-wizard-harness.cjs): RECEPTION user, LIVE workspace, real server functions
// (20261207700000 + 20261208100000), the REAL logic.ts in the page; only the model's field reading is a fixed table per sentence. Every
// click inside the assistant is COUNTED (the sentence is sent with Enter):
//   a complete booking   = typing + 1 click («نفّذ») → «حجز مؤكد» with ✦, a real booked appointment confirmed by the member;
//   a cancel, 2 bookings = typing + 1 click («إلغاء» on the right one) → cancelled at once with the reason, no review, no second button;
//   a cancel w/o reason  = typing + 0 clicks: ONE question in the input line («اكتب سبب الإلغاء») → the answer + Enter → cancelled;
//   «سجّل لبعدين» stays as a small link (the 15-minute hold, «أكّد» / «تراجع» on the card).  1280 + 390, shots.
const assert=require('node:assert/strict'),fs=require('fs'),ts=require('typescript'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const BASE=fs.readFileSync('supabase/migrations/20261207700000_reception_assistant_pending.sql','utf8'),MIGA=fs.readFileSync('supabase/migrations/20261208100000_assistant_cancel_reschedule.sql','utf8');
const LOGIC=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const SHOTS=process.env.RECEPTION_QA,tomorrow=cairoDay(new Date(Date.now()+86400000)),after=cairoDay(new Date(Date.now()+2*86400000));
const MARK=async(page,ms)=>{if(!SHOTS)return;await page.evaluate(ms=>{const lg=document.querySelector('[data-rxa-log]');if(lg)lg.scrollTop=lg.scrollHeight;document.querySelectorAll('[data-gk]').forEach(x=>x.remove());ms.forEach(m=>{const all=[...document.querySelectorAll(m.sel)].filter(e=>e.getClientRects().length),el=m.nth==='last'?all[all.length-1]:all[m.nth||0];if(!el)return;const r=el.getBoundingClientRect();
 const b=document.createElement('div');b.setAttribute('data-gk','');Object.assign(b.style,{position:'fixed',left:r.left-4+'px',top:r.top-4+'px',width:r.width+8+'px',height:r.height+8+'px',border:'3px solid #F15A22',borderRadius:'12px',zIndex:2147483646,pointerEvents:'none'});
 const d=document.createElement('div');d.setAttribute('data-gk','');d.textContent=m.n;Object.assign(d.style,{position:'fixed',left:Math.max(2,Math.min(innerWidth-34,(m.side==='left'?r.left-20:r.right-12)))+'px',top:Math.max(2,r.top-20)+'px',width:'32px',height:'32px',borderRadius:'50%',background:'#F15A22',color:'#fff',font:'700 18px/32px system-ui',textAlign:'center',zIndex:2147483647,border:'2px solid #fff'});document.body.append(b,d);});},ms);};
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 let A1,A2,A3;
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,capabilities:['view','book','execute'],seed:async({db,cmd,at,snap})=>{await db.exec('reset role');await db.exec("update clinic_reception.patients set phone='01000'||lpad((abs(hashtext(id::text))%1000000)::text,6,'0') where btrim(phone)=''");   // the harness's files carry no phone; an empty phone is now asked (20261208130000)

   await db.exec('reset role');await db.exec("do $$ begin if to_regprocedure('public.has_role(text)') is null then execute $f$create function public.has_role(p text) returns boolean language sql stable as 'select p in (''super_admin'',''general_manager'') and public.my_admin_id()=''61000000-0000-4000-8000-000000000001'''$f$; end if; end $$;");
   await db.exec("do $$ begin if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;");await db.exec(BASE);await db.exec(MIGA);
   const pro=snap.providers[0].id,svc=snap.services.find(s=>s.department===snap.providers[0].department).id,pat=snap.patients[0].id;
   const T=(d,t)=>new Date(Date.parse(at(t))+d*86400000).toISOString();
   await cmd('availability',{provider_id:pro,starts_at:T(1,'00:05'),ends_at:T(1,'23:55')});await cmd('availability',{provider_id:pro,starts_at:T(2,'00:05'),ends_at:T(2,'23:55')});
   const bk=(d,t)=>cmd('book',{patient_id:pat,provider_id:pro,service_id:svc,starts_at:T(d,t),source:'phone',same_day_ok:true,confirm_duplicate:true});
   A1=(await bk(1,'11:00')).id;A2=(await bk(1,'16:00')).id;A3=(await bk(2,'10:00')).id;}});
 const {page,errors,db,w,snap}=h,P='[data-rxa-panel]',pat=snap.patients[0],prov=snap.providers[0],svc=snap.services.find(s=>s.department===prov.department);
 const ex=o=>({intent:'book',patient_name:null,patient_phone:null,patient_file:pat.file_no,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,...o});
 const BOOK='احجز لمريض تجربة 1 كشف بكرة الساعة 1 مع الدكتور، جاي من فيسبوك',CANCEL='ألغي حجز بكرة عشان المريض اعتذر',NOREASON='ألغي حجز بعد بكرة';
 const EX={[BOOK]:ex({doctor:prov.name,service:svc.name,day:tomorrow,time:'13:00',source:'فيسبوك'}),[CANCEL]:ex({intent:'cancel',day:tomorrow,reason:'المريض اعتذر'}),
  [NOREASON]:ex({intent:'cancel',day:after}),[NOREASON+' — المريض مسافر']:ex({intent:'cancel',day:after,reason:'المريض مسافر'}),[BOOK.replace('الساعة 1','الساعة 3')]:ex({doctor:prov.name,service:svc.name,day:tomorrow,time:'15:00',source:'فيسبوك'})};
 await page.evaluate(({LOGIC,EX,w})=>{const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
  window.__asked=[];window.__clicks=0;
  document.addEventListener('click',e=>{const b=e.target.closest&&e.target.closest('button');if(b&&b.closest('[data-rxa-panel]')&&!b.matches('[data-rxa-close],[data-rxa-back],[data-rxa-send]'))window.__clicks++;},true);
  const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
  window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],client:{rpc,functions:{invoke:async(name,{body})=>{
   window.__asked.push(body.message);
   const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
   const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
   const ex=Object.assign({},EX[body.message],{appointment_id:body.pick&&body.pick.appointment_id||null});
   return {data:L.propose(ex,snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can),error:null};}}}});
  const tab=document.createElement('button');tab.className='tab-btn active';tab.setAttribute('data-tab','reception_services');tab.hidden=true;document.body.appendChild(tab);},{LOGIC,EX,w});
 const q=async(sql,v)=>{await db.exec('reset role');return (await db.query(sql,v)).rows;};
 const shot=async n=>{if(SHOTS){await page.evaluate(()=>{const l=document.querySelector('[data-rxa-log]');l.scrollTop=l.scrollHeight;});await page.screenshot({path:SHOTS+'/one-tap-'+n+'-'+width+'.png'});await page.evaluate(()=>document.querySelectorAll('[data-gk]').forEach(x=>x.remove()));}};
 const type=async t=>{await page.fill('[data-rxa-input]',t);await page.press('[data-rxa-input]','Enter');};
 const clicks=()=>page.evaluate(()=>window.__clicks),reset=()=>page.evaluate(()=>{window.__clicks=0;});
 const done=async re=>page.waitForFunction(s=>[...document.querySelectorAll('.rxa-done:not(.off)')].some(x=>new RegExp(s).test(x.textContent)),re,{timeout:15000});
 await page.waitForTimeout(500);await page.click('[data-rxa-fab]');await page.waitForSelector(P,{state:'visible'});await page.waitForFunction(()=>/مثلاً/.test(document.querySelector('[data-rxa-log]').textContent));
 // ── a complete booking: typing + ONE click
 await reset();await type(BOOK);await page.waitForSelector('[data-rxa-do]');
 const bot=await page.locator('.rxa-bot').last();assert.equal(await bot.locator('button.btn').count(),1,'ONE button under the bullets ('+width+')');
 assert.equal(await bot.locator('[data-rxa-do]').textContent(),'نفّذ');assert.equal(await bot.locator('[data-rxa-edit]').textContent(),'عدّل');
 await MARK(page,[{sel:'.rxa-bot ul',n:1,nth:'last'},{sel:'[data-rxa-do]',n:2}]);await shot('1-book-review');
 const n0=+(await q('select count(*) n from clinic_reception.appointments'))[0].n;
 await page.click('[data-rxa-do]');await done('حجز مؤكد');
 assert.equal(await clicks(),1,'a complete booking = typing + 1 click');
 const B=(await q("select a.status,a.assistant_pending,a.assistant_confirmed_by,a.source from clinic_reception.appointments a join clinic_reception.assistant_actions x on x.appointment_id=a.id where x.kind='book' order by x.created_at desc limit 1"))[0];
 assert.deepEqual([B.status,B.assistant_pending,!!B.assistant_confirmed_by,B.source],['booked',false,true,'facebook'],'a real booking, confirmed by the member, ✦');
 assert.equal(+(await q('select count(*) n from clinic_reception.appointments'))[0].n,n0+1);
 assert.match(await page.locator('.rxa-done').last().textContent(),/✦ أجراه Claude بالنيابة عن .+ — أكّده /);
 await MARK(page,[{sel:'.rxa-done',n:1,nth:'last'}]);await shot('2-book-done');
 // ── cancel: two bookings → «إلغاء» on the right one: typing + ONE click, no review
 await reset();await type(CANCEL);await page.waitForFunction(()=>document.querySelectorAll('.rxa-bot:last-of-type [data-rxa-bk]').length>=2);
 await MARK(page,[{sel:'.rxa-pick',n:1,nth:'last'}]);await shot('3-cancel-pick');
 await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').first().click();await done('الحجز اتلغى');
 assert.equal(await clicks(),1,'a cancel with two bookings = typing + 1 click');
 assert.equal(await page.locator('[data-rxa-bk]:not([disabled])').count(),0,'the list switches off once one is pressed');
 const C=(await q('select status,cancel_reason from clinic_reception.appointments where id=$1',[A1]))[0];assert.deepEqual([C.status,C.cancel_reason],['cancelled','المريض اعتذر']);
 assert.equal((await q('select status from clinic_reception.appointments where id=$1',[A2]))[0].status,'booked','the other one untouched');
 await MARK(page,[{sel:'.rxa-done',n:1,nth:'last'}]);await shot('4-cancel-done');
 // ── cancel without a reason: ONE question in the input line → the answer + Enter → cancelled (0 clicks)
 await reset();await type(NOREASON);await page.waitForSelector('.rxa-bot:last-of-type [data-rxa-ask]');
 assert.match(await page.locator('.rxa-bot').last().textContent(),/السبب: اكتب سبب الإلغاء/);assert.equal(await page.getAttribute('[data-rxa-input]','placeholder'),'اكتب الناقص هنا…');
 await MARK(page,[{sel:'.rxa-bot',n:1,nth:'last'},{sel:'[data-rxa-input]',n:2}]);await shot('5-ask-reason');
 await type('المريض مسافر');await done('الحجز اتلغى.*المريض مسافر|المريض مسافر[\\s\\S]*الحجز اتلغى');
 assert.equal(await clicks(),0,'the missing reason = one typed answer, no click');
 const D=(await q('select status,cancel_reason from clinic_reception.appointments where id=$1',[A3]))[0];assert.deepEqual([D.status,D.cancel_reason],['cancelled','المريض مسافر']);
 assert.equal(await page.getAttribute('[data-rxa-input]','placeholder'),'اكتب طلبك… (مثلاً: احجز لمنى كشف بكرة 5)','the input is back to normal');
 await MARK(page,[{sel:'.rxa-done',n:1,nth:'last'}]);await shot('6-reason-done');
 // ── «سجّل لبعدين» still holds for 15 minutes (secondary link) — nothing changes until «أكّد»
 await type(BOOK.replace('الساعة 1','الساعة 3'));await page.waitForFunction(()=>document.querySelectorAll('[data-rxa-hold]:not([disabled])').length===1);
 assert.equal(await page.locator('[data-rxa-hold]:not([disabled])').textContent(),'سجّل لبعدين');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await db.close();}
 console.log('PASS one-tap assistant (reception user, live workspace, real server functions + logic.ts, 1280/390): a complete booking = typing + 1 click («نفّذ» = hold + confirm, real confirmed booking with ✦); a cancel with two bookings = typing + 1 click («إلغاء» on the right one, no review); a missing reason = one question in the input line, answer + Enter, 0 clicks; «سجّل لبعدين» stays as a small link.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
