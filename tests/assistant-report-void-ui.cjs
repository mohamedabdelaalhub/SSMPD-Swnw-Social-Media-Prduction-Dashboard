// «✦ مساعد الاستقبال» files a mistake report / cancels a service (owner 2026-12-08; mig 20261208110000). Covers assets/js/reception/reception-assistant.js and
// supabase/functions/reception-assistant/logic.ts. Playwright on the real reception page (helpers/booking-wizard-harness.cjs): RECEPTION user,
// LIVE workspace, real server functions (20261207700000 + 20261208100000 + 20261208110000), the REAL logic.ts in the page; only the model's
// field reading is a fixed table per sentence; public.clinic_finance_corrections('report') is the stand-in of tests/assistant-report-void-sql.cjs
// (the same checks as the live «في غلطة»). 1280 + 390.
//   report: bullets (الزيارة / نوع الغلطة / اللي حصل / الاعتماد) → «سجّل» (nothing filed) → «ابعت البلاغ» → filed as the member, «مستني الاعتماد».
//   void: two services → pick list → the one not executed → «سجّل» (nothing changes) → «أكّد إلغاء الخدمة» → the real «إلغاء الطلب».
const assert=require('node:assert/strict'),fs=require('fs'),ts=require('typescript'),{chromium}=require('playwright'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const BASE=fs.readFileSync('supabase/migrations/20261207700000_reception_assistant_pending.sql','utf8'),MIGA=fs.readFileSync('supabase/migrations/20261208100000_assistant_cancel_reschedule.sql','utf8'),MIG=fs.readFileSync('supabase/migrations/20261208110000_assistant_report_void.sql','utf8');
const LOGIC=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const SHOTS=process.env.RECEPTION_QA,tomorrow=cairoDay(new Date(Date.now()+86400000));
const MARK=async(page,ms)=>{if(!SHOTS)return;await page.evaluate(ms=>{document.querySelectorAll('[data-gk]').forEach(x=>x.remove());ms.forEach(m=>{const el=[...document.querySelectorAll(m.sel)].filter(e=>e.getClientRects().length)[m.nth||0];if(!el)return;const r=el.getBoundingClientRect();
 const b=document.createElement('div');b.setAttribute('data-gk','');Object.assign(b.style,{position:'fixed',left:r.left-4+'px',top:r.top-4+'px',width:r.width+8+'px',height:r.height+8+'px',border:'3px solid #F15A22',borderRadius:'12px',zIndex:2147483646,pointerEvents:'none'});
 const d=document.createElement('div');d.setAttribute('data-gk','');d.textContent=m.n;Object.assign(d.style,{position:'fixed',left:Math.max(2,Math.min(innerWidth-34,(m.side==='left'?r.left-20:r.right-12)))+'px',top:Math.max(2,r.top-20)+'px',width:'32px',height:'32px',borderRadius:'50%',background:'#F15A22',color:'#fff',font:'700 18px/32px system-ui',textAlign:'center',zIndex:2147483647,border:'2px solid #fff'});document.body.append(b,d);});},ms);};
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 let O1,O2,AP;
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,capabilities:['view','book','execute'],seed:async({db,cmd,as,id,at,snap})=>{
   await db.exec('reset role');await db.exec("do $$ begin if to_regprocedure('public.has_role(text)') is null then execute $f$create function public.has_role(p text) returns boolean language sql stable as 'select p in (''super_admin'',''general_manager'') and public.my_admin_id()=''61000000-0000-4000-8000-000000000001'''$f$; end if; end $$;");
   await db.exec("do $$ begin if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;");await db.exec(BASE);await db.exec(MIGA);
   await db.exec(`create table clinic_reception.error_reports(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,visit_id uuid,kind text,description text,reported_by uuid,status text default 'open',history jsonb,created_at timestamptz default now());
  create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$
  declare p jsonb:=coalesce(p_payload,'{}'); ws uuid:=nullif(p->>'workspace_id','')::uuid; me uuid; k text; why text; ap clinic_reception.appointments%rowtype; v uuid; e clinic_reception.error_reports%rowtype;
  begin
   if p_action<>'report' then raise exception 'stand-in: report only'; end if;
   me:=clinic_reception.access(ws,'view'); k:=p->>'kind'; why:=btrim(coalesce(p->>'description',''));
   if k is null or k not in ('service','medicine','price','source','other') then raise exception 'اختار نوع الغلطة'; end if;
   if length(why)<5 then raise exception 'اكتب اللي حصل (5 حروف على الأقل)'; end if;
   select * into ap from clinic_reception.appointments where id=nullif(p->>'appointment_id','')::uuid and workspace_id=ws;
   if not found then raise exception 'الزيارة مش موجودة'; end if;
   if ap.status in ('cancelled','no_show') then raise exception 'الحجز ده ملغي'; end if;
   select id into v from clinic_reception.visits where appointment_id=ap.id;
   if v is null then raise exception 'الحجز ده لسه ما بقاش زيارة — عدّله من «تعديل الحجز»'; end if;
   if exists(select 1 from clinic_reception.error_reports x where x.appointment_id=ap.id and x.kind=k and x.status in ('open','sent')) then raise exception 'فيه بلاغ مفتوح بنفس النوع على الزيارة دي — الحسابات شغالة عليه'; end if;
   insert into clinic_reception.error_reports(workspace_id,appointment_id,visit_id,kind,description,reported_by,history) values(ws,ap.id,v,k,left(why,500),me,'[]') returning * into e;
   return jsonb_build_object('id',e.id,'status',e.status);
  end $f$; grant execute on function public.clinic_finance_corrections(text,jsonb,uuid) to authenticated;`);
   await db.exec(MIG);
   const pro=snap.providers[0].id,svc=snap.services.find(s=>s.department===snap.providers[0].department),pat=snap.patients[0].id;
   await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
   const ag=(await cmd('agreement',{provider_id:pro,service_code:svc.code,rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-RV'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
   AP=(await cmd('book',{patient_id:pat,provider_id:pro,service_id:svc.id,starts_at:at('00:30'),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
   // the harness has no live finance posting — the visit is made in the trial mode, then shown live
   await db.exec('reset role');await db.query("update clinic_reception.workspaces set mode='trial' where id=(select workspace_id from clinic_reception.appointments where id=$1)",[AP]);
   await as(1);const v=(await cmd('arrive',{id:AP})).id;
   await db.exec('reset role');O1=(await db.query('select id from clinic_reception.orders where visit_id=$1',[v])).rows[0].id;await as(1);
   await cmd('order_add',{visit_id:v,service_id:svc.id,provider_id:pro,quantity:1});await cmd('execute',{id:O1});await db.exec('reset role');
   O2=(await db.query("select id from clinic_reception.orders where visit_id=$1 and status='ordered'",[v])).rows[0].id;
   // a second visit today (its service executed) → the report asks «اختر الحالة المراد الإبلاغ عنها»
   await as(1);const AP2=(await cmd('book',{patient_id:pat,provider_id:pro,service_id:svc.id,starts_at:at('01:00'),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;const v2=(await cmd('arrive',{id:AP2})).id;
   await db.exec('reset role');const o3=(await db.query('select id from clinic_reception.orders where visit_id=$1',[v2])).rows[0].id;await as(1);await cmd('execute',{id:o3});await db.exec('reset role');
   await db.query("update clinic_reception.workspaces set mode='live' where id=(select workspace_id from clinic_reception.appointments where id=$1)",[AP]);}});
 const {page,errors,db,w,snap}=h,P='[data-rxa-panel]',pat=snap.patients[0];
 const ex=o=>({intent:'report_error',patient_name:null,patient_phone:null,patient_file:pat.file_no,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,error_kind:null,...o});
 const EX={'في غلطة في سعر الزيارة — خصم النقابة ناقص':ex({error_kind:'خصم النقابة',reason:'خصم النقابة ناقص — كان 20% واتحسب 10%'}),'ألغي خدمة من زيارة النهارده عشان ما اتعملتش':ex({intent:'void_service',reason:'ما اتعملتش'})};
 await page.evaluate(({LOGIC,EX,w})=>{const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
  const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
  window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],client:{rpc,functions:{invoke:async(name,{body})=>{
   const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
   const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
   const ex=Object.assign({},EX[body.message],{appointment_id:body.pick&&body.pick.appointment_id||null,order_id:body.pick&&body.pick.order_id||null});
   return {data:L.propose(ex,snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can),error:null};}}}});
  const tab=document.createElement('button');tab.className='tab-btn active';tab.setAttribute('data-tab','reception_services');tab.hidden=true;document.body.appendChild(tab);},{LOGIC,EX,w});
 const q=async(sql,v)=>{await db.exec('reset role');return (await db.query(sql,v)).rows;};
 await page.waitForTimeout(500);await page.click('[data-rxa-fab]');await page.waitForSelector(P,{state:'visible'});
 await page.waitForFunction(()=>/في غلطة/.test(document.querySelector('[data-rxa-log]').textContent),null,{timeout:8000});
 const shot=async n=>{if(SHOTS){await page.evaluate(()=>{const l=document.querySelector('[data-rxa-log]');l.scrollTop=l.scrollHeight;});await page.screenshot({path:SHOTS+'/assistant-'+n+'-'+width+'.png'});await page.evaluate(()=>document.querySelectorAll('[data-gk]').forEach(x=>x.remove()));}};
 // ── report
 await page.fill('[data-rxa-input]','في غلطة في سعر الزيارة — خصم النقابة ناقص');await page.click('[data-rxa-send]');
 await page.waitForFunction(()=>document.querySelectorAll('[data-rxa-bk]').length>=2);assert(!/الحد اليومي/.test(await page.locator(P).textContent()),'no limit line for the staff member');
 assert.match(await page.locator('.rxa-bot').last().textContent(),/اختر الحالة المراد الإبلاغ عنها:/);assert.deepEqual([...new Set(await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').allTextContents())],['بلاغ']);
 await MARK(page,[{sel:'.rxa-bot:last-of-type .rxa-pick',n:1}]);await shot('report-pick');
 await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').first().click();await page.waitForSelector('[data-rxa-hold]');
 let bot=await page.locator('.rxa-bot').last().textContent();
 for(const want of ['تفاصيل البلاغ قبل إرساله للحسابات:','الزيارة:','نوع الغلطة: سعر / خصم غلط','اللي حصل: خصم النقابة ناقص','الاعتماد: الحسابات بتراجع وتصلّح، والمدير المالي بيعتمد'])assert(bot.includes(want),'shows '+want+'\n'+bot);
 await MARK(page,[{sel:'.rxa-bot:last-of-type ul',n:1},{sel:'[data-rxa-hold]',n:2}]);await shot('report-review');
 await page.click('[data-rxa-hold]');await page.waitForSelector('[data-rxa-pending] [data-rxa-confirm]');
 assert.equal((await q('select count(*)::int n from clinic_reception.error_reports'))[0].n,0,'«سجّل» files nothing');
 assert.match(await page.locator('[data-rxa-pending] [data-rxa-confirm]').textContent(),/ابعت البلاغ/);
 await page.click('[data-rxa-pending] [data-rxa-confirm]');await page.waitForFunction(()=>/البلاغ اتبعت للحسابات — مستني الاعتماد/.test([...document.querySelectorAll('.rxa-done')].map(x=>x.textContent).join('')));
 const R=await q('select kind,status,reported_by from clinic_reception.error_reports');assert.deepEqual(R.map(r=>[r.kind,r.status]),[['price','open']],'filed, at the accounts');
 await MARK(page,[{sel:'.rxa-done:last-of-type',n:1}]);await shot('report-done');
 // ── void: two services → pick the one not executed
 await page.fill('[data-rxa-input]','ألغي خدمة من زيارة النهارده عشان ما اتعملتش');await page.click('[data-rxa-send]');
 await page.waitForFunction(()=>document.querySelectorAll('[data-rxa-bk]').length>=2);
 await MARK(page,[{sel:'.rxa-bot:last-of-type .rxa-pick',n:1}]);await shot('void-pick');
 assert.match(await page.locator('.rxa-bot').last().textContent(),/اختر الخدمة المراد إلغاؤها:/);assert.deepEqual([...new Set(await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').allTextContents())],['إلغاء']);
 const labels=await page.locator('.rxa-bot:last-of-type .rxa-pick b').allTextContents();const iNot=labels.findIndex(t=>/لسه ما اتنفذتش/.test(t));assert(iNot>=0,labels.join('|'));
 await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').nth(iNot).click();await page.waitForFunction(()=>document.querySelectorAll('[data-rxa-hold]:not([disabled])').length===1);
 bot=await page.locator('.rxa-bot').last().textContent();for(const want of ['تفاصيل إلغاء الخدمة قبل التسجيل:','لسه ما اتنفذتش','السبب: ما اتعملتش','بتتلغي من الزيارة على طول','الاعتماد: مش محتاج'])assert(bot.includes(want),'shows '+want+'\n'+bot);
 await MARK(page,[{sel:'.rxa-bot:last-of-type ul',n:1},{sel:'[data-rxa-hold]:not([disabled])',n:2}]);await shot('void-review');
 await page.locator('[data-rxa-hold]:not([disabled])').click();await page.waitForSelector('[data-rxa-pending] [data-rxa-confirm]');
 assert.equal((await q('select status from clinic_reception.orders where id=$1',[O2]))[0].status,'ordered','«سجّل» changes nothing');
 assert.match(await page.locator('[data-rxa-pending] [data-rxa-confirm]').textContent(),/أكّد إلغاء الخدمة/);
 await page.click('[data-rxa-pending] [data-rxa-confirm]');await page.waitForFunction(()=>/الخدمة اتلغت/.test([...document.querySelectorAll('.rxa-done')].map(x=>x.textContent).join('')));
 assert.equal((await q('select status from clinic_reception.orders where id=$1',[O2]))[0].status,'cancelled','the real «إلغاء الطلب»');
 assert.equal((await q('select status from clinic_reception.orders where id=$1',[O1]))[0].status,'completed','the executed one untouched');
 await shot('void-done');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await db.close();}
 console.log('PASS assistant report / void UI (reception user, live workspace, real server functions + logic.ts, 1280/390): report bullets → «سجّل» files nothing → «ابعت البلاغ» files it, «مستني الاعتماد»; void pick list → not executed → «سجّل» changes nothing → «أكّد إلغاء الخدمة» = the real «إلغاء الطلب», executed one untouched.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
function cairoISO(day,hhmm){const [y,mo,d]=day.split('-').map(Number),[h,mi]=hhmm.split(':').map(Number);const guess=Date.UTC(y,mo-1,d,h-2,mi);const off=new Date(guess).toLocaleString('en-US',{timeZone:'Africa/Cairo',hour12:false,hour:'2-digit'});return new Date(guess+(h-((+off)%24))*3600e3).toISOString();}
