// «✦ مساعد الاستقبال» records a refund that already left (owner 2026-12-08; mig 20261208120000, PR C). Covers assets/js/reception/reception-assistant.js
// and supabase/functions/reception-assistant/logic.ts. Playwright on the real reception page (helpers/booking-wizard-harness.cjs): RECEPTION
// user, LIVE workspace, real server functions (20261207700000 + 20261208100000 + 20261208110000 + 20261208120000), the REAL logic.ts in the
// page; only the model's field reading is a fixed table per sentence; public.clinic_reception_refund_settlement is a stand-in with the live
// 'cases' query and the 'file' checks (tests/assistant-refund-sql.cjs; the live dry-run uses the real one). 1280 + 390.
//   two paid cases → pick list («استرداد» sends the invoice) → bullets (الحالة / المبلغ / امتى / مين / منين / السبب / الأتعاب على مين / اللي هيحصل /
//   الاعتماد) → «سجّل» (nothing filed) → «ابعت للاعتماد» → one settlement by the member waiting for the financial manager.
const assert=require('node:assert/strict'),fs=require('fs'),ts=require('typescript'),{chromium}=require('playwright'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const BASE=fs.readFileSync('supabase/migrations/20261207700000_reception_assistant_pending.sql','utf8'),MIGA=fs.readFileSync('supabase/migrations/20261208100000_assistant_cancel_reschedule.sql','utf8'),MIGB=fs.readFileSync('supabase/migrations/20261208110000_assistant_report_void.sql','utf8'),MIG=fs.readFileSync('supabase/migrations/20261208120000_assistant_refund.sql','utf8');
const LOGIC=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const SHOTS=process.env.RECEPTION_QA,tomorrow=cairoDay(new Date(Date.now()+86400000));
const MARK=async(page,ms)=>{if(!SHOTS)return;await page.evaluate(ms=>{document.querySelectorAll('[data-gk]').forEach(x=>x.remove());ms.forEach(m=>{const el=[...document.querySelectorAll(m.sel)].filter(e=>e.getClientRects().length)[m.nth||0];if(!el)return;const r=el.getBoundingClientRect();
 const b=document.createElement('div');b.setAttribute('data-gk','');Object.assign(b.style,{position:'fixed',left:r.left-4+'px',top:r.top-4+'px',width:r.width+8+'px',height:r.height+8+'px',border:'3px solid #F15A22',borderRadius:'12px',zIndex:2147483646,pointerEvents:'none'});
 const d=document.createElement('div');d.setAttribute('data-gk','');d.textContent=m.n;Object.assign(d.style,{position:'fixed',left:Math.max(2,Math.min(innerWidth-34,(m.side==='left'?r.left-20:r.right-12)))+'px',top:Math.max(2,r.top-20)+'px',width:'32px',height:'32px',borderRadius:'50%',background:'#F15A22',color:'#fff',font:'700 18px/32px system-ui',textAlign:'center',zIndex:2147483647,border:'2px solid #fff'});document.body.append(b,d);});},ms);};
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 let INV,AP;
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
   await db.exec(MIGB);
   await db.exec(`create table clinic_reception.refund_settlements(id uuid primary key default gen_random_uuid(),workspace_id uuid,token uuid,request_id uuid,invoice_id uuid,amount numeric,paid_at timestamptz,paid_by uuid,channel text,fee_policy text,reason_kind text,reason text,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create function public.clinic_reception_refund_settlement(p_workspace uuid,p_action text,p_payload jsonb default '{}',p_token uuid default null) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$
  declare me uuid:=public.my_admin_id(); p jsonb:=coalesce(p_payload,'{}'); ws uuid:=p_workspace; q text; s clinic_reception.refund_settlements%rowtype; i clinic_reception.invoices%rowtype; v_amt numeric; v_at timestamptz; rid uuid;
  begin
   perform clinic_reception.access(ws,'book');
   if p_action='cases' then q:=nullif(btrim(coalesce(p->>'q','')),'');
    return jsonb_build_object('workspace_id',ws,'cases',coalesce((select jsonb_agg(c order by (c->>'created_at') desc) from (
      select jsonb_build_object('invoice_id',i2.id,'reference','RX-'||coalesce(to_jsonb(i2)->>'invoice_no',left(i2.id::text,4)),'patient',pt.name,'file_no',pt.file_no,'phone',pt.phone,'service',coalesce(o.snapshot->>'name',i2.description),
        'doctor',pr.name,'amount',i2.amount,'created_at',i2.created_at,'paid',(select coalesce(sum(al.amount),0) from clinic_reception.allocations al where al.invoice_id=i2.id)) c
      from clinic_reception.invoices i2 join clinic_reception.patients pt on pt.id=i2.patient_id left join clinic_reception.orders o on o.id=i2.order_id left join clinic_reception.providers pr on pr.id=o.provider_id
      where i2.workspace_id=ws and i2.kind='service' and exists(select 1 from clinic_reception.allocations al where al.invoice_id=i2.id)
        and (q is null or pt.name ilike '%'||q||'%' or pt.file_no ilike '%'||q||'%') order by i2.created_at desc limit 40) t),'[]'::jsonb));
   elsif p_action='options' then
    return jsonb_build_object('workspace_id',ws,'me',me,'staff',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'name',a.name)) from public.admins a),'[]'::jsonb),'shifts','[]'::jsonb);
   end if;
   if p_action<>'file' then raise exception 'stand-in: cases / options / file only'; end if;
   select * into s from clinic_reception.refund_settlements x where x.workspace_id=ws and x.created_by=me and x.token=p_token;
   if found then return jsonb_build_object('id',s.id); end if;
   v_amt:=nullif(p->>'amount','')::numeric; v_at:=nullif(p->>'paid_at','')::timestamptz;
   if v_amt is null or v_amt<=0 then raise exception 'اكتب المبلغ اللي رجع'; end if;
   if v_at is null or v_at>now()+interval '5 minutes' then raise exception 'اكتب امتى اتدفع (التاريخ والساعة) — مش في المستقبل'; end if;
   if coalesce(p->>'channel','') not in ('shift','instapay','bank','pocket') then raise exception 'اختار اتدفع منين'; end if;
   if coalesce(p->>'reason_kind','') not in ('service','price','wait','other') then raise exception 'اختار سبب الاسترداد'; end if;
   if length(btrim(coalesce(p->>'reason','')))<5 then raise exception 'اكتب السبب (5 حروف على الأقل)'; end if;
   if coalesce(p->>'fee_policy','') not in ('center','doctor') then raise exception 'اختار الأتعاب على مين'; end if;
   select * into i from clinic_reception.invoices where id=nullif(p->>'invoice_id','')::uuid and workspace_id=ws and kind='service';
   if not found then raise exception 'اختار الحالة (فاتورة خدمة اتنفذت)'; end if;
   if exists(select 1 from clinic_reception.requests x where x.subject_id=i.id and x.kind in ('service_void','credit_note') and x.status='pending') then raise exception 'فيه طلب على نفس الحالة مستني المراجعة'; end if;
   insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,evidence,created_by) values(ws,'credit_note',i.id,v_amt,'{}','تسوية استرداد اتدفع خلاص','x',me) returning id into rid;
   insert into clinic_reception.refund_settlements(workspace_id,token,request_id,invoice_id,amount,paid_at,paid_by,channel,fee_policy,reason_kind,reason,created_by)
     values(ws,p_token,rid,i.id,v_amt,v_at,(p->>'paid_by')::uuid,p->>'channel',p->>'fee_policy',p->>'reason_kind',p->>'reason',me) returning * into s;
   return jsonb_build_object('id',s.id);
  end $f$; grant execute on function public.clinic_reception_refund_settlement(uuid,text,jsonb,uuid) to authenticated;`);
   await db.exec(MIG);
   const pro=snap.providers[0].id,svc=snap.services.find(s=>s.department===snap.providers[0].department),pat=snap.patients[0].id;
   await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
   const ag=(await cmd('agreement',{provider_id:pro,service_code:svc.code,rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-RF'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
   AP=(await cmd('book',{patient_id:pat,provider_id:pro,service_id:svc.id,starts_at:at('00:30'),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
   // the harness has no live finance posting — the case is made in the trial mode, then shown live; the payments are seeded
   await db.exec('reset role');await db.query("update clinic_reception.workspaces set mode='trial' where id=(select workspace_id from clinic_reception.appointments where id=$1)",[AP]);
   await as(1);const v=(await cmd('arrive',{id:AP})).id;
   await db.exec('reset role');const o1=(await db.query('select id from clinic_reception.orders where visit_id=$1',[v])).rows[0].id;await as(1);
   await cmd('order_add',{visit_id:v,service_id:svc.id,provider_id:pro,quantity:1});await cmd('execute',{id:o1});await db.exec('reset role');
   const o2=(await db.query("select id from clinic_reception.orders where visit_id=$1 and status='ordered'",[v])).rows[0].id;await as(1);await cmd('execute',{id:o2});await db.exec('reset role');
   INV=(await db.query("select id,amount from clinic_reception.invoices where visit_id=$1 and kind='service' order by created_at",[v])).rows;
   await db.exec('alter table clinic_reception.allocations drop constraint if exists allocations_source_check');
   await db.query("update clinic_reception.invoices set created_at=now()-interval '3 hours' where visit_id=$1",[v]);
   await db.query("insert into clinic_reception.allocations(workspace_id,invoice_id,payment_id,source,amount) select workspace_id,id,null,'cash',amount from clinic_reception.invoices where visit_id=$1 and kind='service'",[v]);
   await db.query("update clinic_reception.workspaces set mode='live' where id=(select workspace_id from clinic_reception.appointments where id=$1)",[AP]);}});
 const {page,errors,db,w,snap}=h,P='[data-rxa-panel]',pat=snap.patients[0];
const paid=new Date(Date.now()-30*60e3),pday=cairoDay(paid),phm=new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit',hour12:false}).format(paid);
 const SAY='المريضة أخدت 50 جنيه من جيبي — شكوى من الخدمة، الأتعاب على المركز';
 const ex=o=>({intent:'refund',patient_name:null,patient_phone:null,patient_file:pat.file_no,doctor:null,department:null,service:null,day:pday,time:phm,source:null,payment_method:null,amount_said:50,old_day:null,old_time:null,reason:'شكوى من الخدمة — المريضة مش راضية',error_kind:null,refund_from:'من جيبي',paid_by_name:null,fee_on:'على المركز',reference:null,...o});
 const EX={[SAY]:ex({})};
 await page.evaluate(({LOGIC,EX,w})=>{const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
  const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
  window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],client:{rpc,functions:{invoke:async(name,{body})=>{
   const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
   const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
   const ex=Object.assign({},EX[body.message],{invoice_id:body.pick&&body.pick.invoice_id||null});
   // as index.ts: the screen's own cases / options, as the member
   const cs=(await rpc('clinic_reception_refund_settlement',{p_workspace:w,p_action:'cases',p_payload:{q:ex.patient_file},p_token:null})).data,op=(await rpc('clinic_reception_refund_settlement',{p_workspace:w,p_action:'options',p_payload:{},p_token:null})).data;
   return {data:L.propose(ex,snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can,{cases:cs.cases,staff:op.staff,shifts:op.shifts}),error:null};}}}});
  const tab=document.createElement('button');tab.className='tab-btn active';tab.setAttribute('data-tab','reception_services');tab.hidden=true;document.body.appendChild(tab);},{LOGIC,EX,w});
 const q=async(sql,v)=>{await db.exec('reset role');return (await db.query(sql,v)).rows;};
 await page.waitForTimeout(500);await page.click('[data-rxa-fab]');await page.waitForSelector(P,{state:'visible'});
 await page.waitForFunction(()=>/أخدت 200 جنيه/.test(document.querySelector('[data-rxa-log]').textContent),null,{timeout:8000});
 const shot=async n=>{if(SHOTS){await page.evaluate(()=>{const l=document.querySelector('[data-rxa-log]');l.scrollTop=l.scrollHeight;});await page.screenshot({path:SHOTS+'/assistant-'+n+'-'+width+'.png'});await page.evaluate(()=>document.querySelectorAll('[data-gk]').forEach(x=>x.remove()));}};
 // two paid cases → pick list
 await page.fill('[data-rxa-input]',SAY);await page.click('[data-rxa-send]');
 await page.waitForFunction(()=>document.querySelectorAll('[data-rxa-bk]').length>=2);
 assert.match(await page.locator('.rxa-bot').last().textContent(),/اختر الحالة المراد الاسترداد لها:/);assert.deepEqual([...new Set(await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').allTextContents())],['استرداد']);assert(!/الحد اليومي/.test(await page.locator(P).textContent()),'no limit line for the staff member');
 const labels=await page.locator('.rxa-bot:last-of-type .rxa-pick b').allTextContents();assert.equal(labels.length,2,labels.join('|'));for(const l of labels)assert.match(l,/^RX-\w+ — .+ — مدفوع \d+/);
 await MARK(page,[{sel:'.rxa-bot:last-of-type .rxa-pick',n:1}]);await shot('refund-pick');
 assert((await page.locator('[data-rxa-input]').boundingBox()).height<70,'the input stays one line when the limit line is hidden');
 await page.locator('.rxa-bot:last-of-type [data-rxa-bk]').nth(1).click();await page.waitForFunction(()=>document.querySelectorAll('[data-rxa-hold]:not([disabled])').length===1);
 let bot=await page.locator('.rxa-bot').last().textContent();
 for(const want of ['تفاصيل الاسترداد قبل إرساله للاعتماد:','الحالة: RX-','المبلغ اللي رجع: 50 ج.م','امتى اتدفع:','مين اللي دفع: ','(إنت)','(افتراضي — اتأكد)','اتدفع منين: من جيب','عهدة على المركز','السبب: شكوى من الخدمة — المريضة مش راضية','الأتعاب على مين: المركز يتحمّل بالكامل','اللي هيحصل: بيروح للاعتماد كإشعار دائن','الاعتماد: المدير المالي بيعتمد أو يرفض'])assert(bot.includes(want),'shows '+want+'\n'+bot);
 await MARK(page,[{sel:'.rxa-bot:last-of-type ul',n:1},{sel:'[data-rxa-hold]:not([disabled])',n:2}]);await shot('refund-review');
 await page.locator('[data-rxa-hold]:not([disabled])').click();await page.waitForSelector('[data-rxa-pending] [data-rxa-confirm]');
 assert.equal((await q('select count(*)::int n from clinic_reception.refund_settlements'))[0].n,0,'«سجّل» files nothing');
 assert.equal((await q("select count(*)::int n from clinic_reception.requests where kind='credit_note'"))[0].n,0);
 assert.match(await page.locator('[data-rxa-pending] [data-rxa-confirm]').textContent(),/ابعت الاسترداد للاعتماد/);
 await MARK(page,[{sel:'[data-rxa-pending] [data-rxa-confirm]',n:1}]);await shot('refund-pending');
 await page.click('[data-rxa-pending] [data-rxa-confirm]');await page.waitForFunction(()=>/الاسترداد اتبعت للاعتماد — مستني المدير المالي/.test([...document.querySelectorAll('.rxa-done')].map(x=>x.textContent).join('')));
 const R=await q('select s.invoice_id,s.amount,s.channel,s.fee_policy,s.reason_kind,s.created_by,s.paid_by,q.status from clinic_reception.refund_settlements s join clinic_reception.requests q on q.id=s.request_id');
 const me=await page.evaluate(()=>window.SSMPDAuth.currentAdmin.id),picked=INV.map(x=>x.id).filter(x=>x!==undefined);
 assert.equal(R.length,1);assert.deepEqual([Number(R[0].amount),R[0].channel,R[0].fee_policy,R[0].reason_kind,R[0].created_by,R[0].paid_by,R[0].status],[50,'pocket','center','service',me,me,'pending'],'filed as the member, waiting for the financial manager');
 assert(picked.includes(R[0].invoice_id),'the picked case');
 await MARK(page,[{sel:'.rxa-done:last-of-type',n:1}]);await shot('refund-done');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await db.close();}
 console.log('PASS assistant refund UI (reception user, live workspace, real server functions + logic.ts, 1280/390): two paid cases → pick list → bullets (case, amount, when, payer = you, from your pocket = custody, reason, fee on the centre, what happens, approval) → «سجّل» files nothing → «ابعت للاعتماد» → one settlement by the member waiting for the financial manager.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
function cairoISO(day,hhmm){const [y,mo,d]=day.split('-').map(Number),[h,mi]=hhmm.split(':').map(Number);const guess=Date.UTC(y,mo-1,d,h-2,mi);const off=new Date(guess).toLocaleString('en-US',{timeZone:'Africa/Cairo',hour12:false,hour:'2-digit'});return new Date(guess+(h-((+off)%24))*3600e3).toISOString();}
