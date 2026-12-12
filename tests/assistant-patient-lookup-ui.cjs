// «✦ مساعد الاستقبال» finds the patient — the owner's EXACT sentence (report 2026-12-08 17:19, via main chat 7):
// «عايز اعمل حجز باسم محمد عبدالعال عند د. دينا حسني اليوم الساعة 11» → was «مالقيتش ملف للمريض ده». Covers reception-assistant.js,
// logic.ts and index.ts's archive search (the same calls, in the page), mig 20261208130000. Playwright on the real reception page
// (helpers/booking-wizard-harness.cjs): RECEPTION user, LIVE workspace, real server functions (20261207700000 … 20261208130000 with the
// stand-ins of the earlier tests for «في غلطة» / the refund screen); archive stand-ins: public.patients columns + the archive-right checks
// + the booking screen's «patient_attach» (the harness has no archive bridge; the live dry-run uses the real ones); patients-create
// (the booking screen's new-file function) answers from public.patients. Only the model's field reading is a fixed table. 1280 + 390.
//   1) the exact sentence → «اختر المريض» with 3 files (محمد عبد العال / محمد عبدالعال / محمد عبدالعال حسن) found in the ARCHIVE;
//      «اختيار» on one → the missing source is ONE question → «تليفون» + Enter → booked at once on that archive file (attached), and
//      «اليوم الساعة 11» after 11 in the morning → 11 at night (the doctor works then)
//   2) a name with no file at all → ONE question «رقم موبايل المريض» → the number + Enter → bullets «ملف جديد …» + «نفّذ» → the file is
//      made (patients-create), attached and booked in that one tap; never «اعمله ملف الأول»
const assert=require('node:assert/strict'),fs=require('fs'),ts=require('typescript'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const BASE=fs.readFileSync('supabase/migrations/20261207700000_reception_assistant_pending.sql','utf8'),MIGA=fs.readFileSync('supabase/migrations/20261208100000_assistant_cancel_reschedule.sql','utf8'),MIGB=fs.readFileSync('supabase/migrations/20261208110000_assistant_report_void.sql','utf8'),MIG=fs.readFileSync('supabase/migrations/20261208120000_assistant_refund.sql','utf8'),MIGP=fs.readFileSync('supabase/migrations/20261208130000_assistant_patient_lookup.sql','utf8');
const LOGIC=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const SHOTS=process.env.RECEPTION_QA;
const SAY='عايز اعمل حجز باسم محمد عبدالعال عند د. دينا حسني اليوم الساعة 11',NEW0='عايز اعمل حجز باسم سامي تجربة جديد عند د. دينا حسني اليوم الساعة ';
const MARK=async(page,ms)=>{if(!SHOTS)return;await page.evaluate(ms=>{const lg=document.querySelector('[data-rxa-log]');if(lg)lg.scrollTop=lg.scrollHeight;document.querySelectorAll('[data-gk]').forEach(x=>x.remove());ms.forEach(m=>{const all=[...document.querySelectorAll(m.sel)].filter(e=>e.getClientRects().length),el=m.nth==='last'?all[all.length-1]:all[m.nth||0];if(!el)return;const r=el.getBoundingClientRect();
 const b=document.createElement('div');b.setAttribute('data-gk','');Object.assign(b.style,{position:'fixed',left:r.left-4+'px',top:r.top-4+'px',width:r.width+8+'px',height:r.height+8+'px',border:'3px solid #F15A22',borderRadius:'12px',zIndex:2147483646,pointerEvents:'none'});
 const d=document.createElement('div');d.setAttribute('data-gk','');d.textContent=m.n;Object.assign(d.style,{position:'fixed',left:Math.max(2,Math.min(innerWidth-34,(m.side==='left'?r.left-20:r.right-12)))+'px',top:Math.max(2,r.top-20)+'px',width:'32px',height:'32px',borderRadius:'50%',background:'#F15A22',color:'#fff',font:'700 18px/32px system-ui',textAlign:'center',zIndex:2147483647,border:'2px solid #fff'});document.body.append(b,d);});},ms);};
// The clock is PINNED to the owner's report time — today 17:19 Cairo — in node (so the PGlite now() of the harness follows) and in the
// page (logic.ts reads «الساعة 11» against it). Without it the test depended on the hour CI ran: after ~22:00 Cairo both 11 in the
// morning and 11 at night had passed, the assistant rightly offered the nearest free times instead of asking the source, and the test
// timed out on every PR (2026-12-08 ~21:00Z, shard 6/6) — a test problem, not a code one (same failure on #1282's own commit then).
const PIN=Date.parse(new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date())+'T17:19:00+02:00'),OFF=PIN-Date.now();
{const R=Date;class F extends R{constructor(...a){if(a.length)super(...a);else super(R.now()+OFF);}static now(){return R.now()+OFF;}}global.Date=F;}
// «الساعة 11» is read as 11:00; at 17:19 the morning has passed → 11 at night (the rule below stays for a run with another pin)
const cairoHour=+new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',hour:'2-digit',hour12:false}).format(new Date());
const SAID=cairoHour>=11&&cairoHour<=21?11:Math.max(1,Math.min(10,cairoHour>=12?cairoHour-12+1:cairoHour-1)),EVENING=cairoHour>=2&&cairoHour<=21;
const NEW=NEW0+Math.max(1,SAID-1)+' جاي من تليفون';   // the 2nd booking an hour earlier (step 1 took '+SAID+' at night)
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 let A=[];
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
   // archive stand-ins (the live archive bridge: public.patients + the rights + «patient_attach»)
   await db.exec('reset role');
   await db.exec(`alter table public.patients add column if not exists full_name text, add column if not exists phone text, add column if not exists patient_code text, add column if not exists status text, add column if not exists gender text;
    do $s$ begin
     if to_regprocedure('public.has_archive_access()') is null then create function public.has_archive_access() returns boolean language sql stable as 'select true'; end if;
     if to_regprocedure('public.has_archive_review_access()') is null then create function public.has_archive_review_access() returns boolean language sql stable as 'select false'; end if;
     if to_regprocedure('public.can_access_leads()') is null then create function public.can_access_leads() returns boolean language sql stable as 'select false'; end if;
     if to_regprocedure('public.can_manage_contracting_entities()') is null then create function public.can_manage_contracting_entities() returns boolean language sql stable as 'select false'; end if;
     if to_regprocedure('public.is_controlled_finance()') is null then create function public.is_controlled_finance() returns boolean language sql stable as 'select false'; end if;
     if to_regprocedure('public.finance_module_allowed(text,text)') is null then create function public.finance_module_allowed(text,text) returns boolean language sql stable as 'select true'; end if;
     if to_regprocedure('public.clinic_reception_directory(uuid,text)') is null then create function public.clinic_reception_directory(uuid,text) returns jsonb language sql stable as 'select ''[]''::jsonb'; end if;
    end $s$;
    alter function public.clinic_reception_command(uuid,text,jsonb,uuid) rename to clinic_reception_command_before_attach_standin;
    create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$
    declare person public.patients%rowtype; v uuid; begin
     if p_action<>'patient_attach' then return public.clinic_reception_command_before_attach_standin(p_workspace,p_action,p_payload,p_token); end if;
     perform clinic_reception.access(p_workspace,'book');
     select * into person from public.patients where id=(p_payload->>'patient_id')::uuid and status='active'; if not found then raise exception 'ملف المريض غير متاح'; end if;
     select id into v from clinic_reception.patients where workspace_id=p_workspace and patient_id=person.id;
     if v is null then insert into clinic_reception.patients(workspace_id,patient_id,file_no,name,phone,created_by) values(p_workspace,person.id,person.patient_code,person.full_name,person.phone,public.my_admin_id()) returning id into v; end if;
     return jsonb_build_object('id',v); end $f$;
    grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
   await db.exec(MIGP);
   for(const [n,c,ph] of [['محمد عبد العال','P-2026-000201','01000000201'],['محمد عبدالعال','P-2026-000202','01000000202'],['محمد عبدالعال حسن','P-2026-000203','01000000203']])
     A.push((await db.query("insert into public.patients(id,full_name,patient_code,phone,status) values(gen_random_uuid(),$1,$2,$3,'active') returning id",[n,c,ph])).rows[0].id);
   await db.query("update clinic_reception.providers set name='د. دينا حسني' where id=$1",[snap.providers[0].id]);}});
 const {page,errors,db,w,snap}=h,P='[data-rxa-panel]';
 await page.evaluate(off=>{const R=Date;class F extends R{constructor(...a){if(a.length)super(...a);else super(R.now()+off);}static now(){return R.now()+off;}}window.Date=F;},OFF);   // the page on the same pinned clock
 const prov=snap.providers[0],svc=snap.services.find(s=>s.department===prov.department)||snap.services[0];
 const ex=o=>({intent:'book',patient_name:'محمد عبدالعال',patient_phone:null,patient_file:null,doctor:'دينا حسني',department:null,service:svc.name,day:'اليوم',time:String(SAID).padStart(2,'0')+':00',source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,error_kind:null,refund_from:null,paid_by_name:null,fee_on:null,reference:null,...o});
 const EX={[SAY]:ex({}),[SAY+' — ملف P-2026-000202']:ex({patient_file:'P-2026-000202'}),[SAY+' — ملف P-2026-000202 — تليفون']:ex({patient_file:'P-2026-000202',source:'تليفون'}),
  [NEW]:ex({patient_name:'سامي تجربة جديد',source:'تليفون',time:String(Math.max(1,SAID-1)).padStart(2,'0')+':00'}),[NEW+' — 01099988877']:ex({patient_name:'سامي تجربة جديد',source:'تليفون',patient_phone:'01099988877',time:String(Math.max(1,SAID-1)).padStart(2,'0')+':00'})};   // the 2nd booking an hour earlier (step 1 took 11 at night)
 await page.exposeFunction('rxNewPatient',async(p)=>{await db.exec('reset role');const r=(await db.query("insert into public.patients(id,full_name,phone,patient_code,status) values(gen_random_uuid(),$1,$2,'P-2026-000299','active') returning id,full_name,phone,patient_code",[p.full_name,p.phone])).rows[0];await h.as(3);return {patient:r};});
 await page.evaluate(({LOGIC,EX,w})=>{const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
  window.__asked=[];window.__created=[];window.__clicks=0;
  document.addEventListener('click',e=>{const b=e.target.closest&&e.target.closest('button');if(b&&b.closest('[data-rxa-panel]')&&!b.matches('[data-rxa-close],[data-rxa-back],[data-rxa-send]'))window.__clicks++;},true);
  const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
  window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],createPatientArchive:async(p)=>{window.__created.push(p);return window.rxNewPatient(p);},client:{rpc,functions:{invoke:async(name,{body})=>{
   window.__asked.push(body.message);
   const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
   const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
   const ex=Object.assign({},EX[body.message]);
   // as index.ts: the archive files for this sentence, as the user (clinic_reception_patient_lookup), merged once
   const known=new Set((snap.patients||[]).map(p=>p.id));
   for(const term of [ex.patient_file,ex.patient_phone,String(ex.patient_name||'').replace(/^\s*باسم\s+/,'').trim()].filter(t=>t&&t.length>=2)){
    const lk=await rpc('clinic_reception_patient_lookup',{p_workspace:w,p_term:term});if(lk.error||!Array.isArray(lk.data))continue;
    for(const f of lk.data){if(f.id&&known.has(f.id))continue;known.add(f.id||f.archive_patient_id);snap.patients.push({id:f.id||null,archive_patient_id:f.archive_patient_id,name:f.name,file_no:f.file_no,phone:f.phone});}
    if(lk.data.length)break;}
   return {data:L.propose(ex,snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can),error:null};}}}});
  const tab=document.createElement('button');tab.className='tab-btn active';tab.setAttribute('data-tab','reception_services');tab.hidden=true;document.body.appendChild(tab);},{LOGIC,EX,w});
 const q=async(sql,v)=>{await db.exec('reset role');return (await db.query(sql,v)).rows;};
 const shot=async n=>{if(SHOTS){await page.screenshot({path:SHOTS+'/lookup-'+n+'-'+width+'.png'});await page.evaluate(()=>document.querySelectorAll('[data-gk]').forEach(x=>x.remove()));}};
 const type=async t=>{await page.fill('[data-rxa-input]',t);await page.press('[data-rxa-input]','Enter');};
 const done=async re=>page.waitForFunction(s=>[...document.querySelectorAll('.rxa-done:not(.off)')].some(x=>new RegExp(s).test(x.textContent)),re,{timeout:20000});
 await page.waitForTimeout(500);await page.click('[data-rxa-fab]');await page.waitForSelector(P,{state:'visible'});await page.waitForFunction(()=>/مثلاً/.test(document.querySelector('[data-rxa-log]').textContent));
 // ── 1) the exact sentence → the 3 archive files
 await type(SAY);await page.waitForFunction(()=>document.querySelectorAll('.rxa-bot:last-of-type [data-rxa-cand]').length===3,null,{timeout:15000});
 const box=await page.locator('.rxa-bot').last().textContent();
 assert.match(box,/فيه 3 مرضى بنفس الاسم — اختر المريض:/);for(const c of ['P-2026-000201','P-2026-000202','P-2026-000203','محمد عبد العال','محمد عبدالعال حسن'])assert(box.includes(c),'lists '+c);
 assert(!/مالقيتش ملف|اعمله ملف/.test(await page.locator(P).textContent()),'never «مالقيتش» / «اعمله ملف الأول» for a file that exists');
 await MARK(page,[{sel:'.rxa-pick',n:1,nth:'last'}]);await shot('1-pick');
 await page.locator('.rxa-bot:last-of-type [data-rxa-cand]').nth(1).click();   // P-2026-000202 (sorted by name: عبد العال, عبدالعال, عبدالعال حسن)
 await page.waitForSelector('.rxa-bot:last-of-type [data-rxa-ask]',{timeout:15000});
 assert.match(await page.locator('.rxa-bot').last().textContent(),/المصدر: اكتب مصدر الحجز/);
 if(EVENING)assert.match(await page.locator('.rxa-bot').last().textContent(),new RegExp(SAID+' الصبح عدّت — فهمتها '+SAID+' بالليل'));
 await MARK(page,[{sel:'.rxa-bot',n:1,nth:'last'},{sel:'[data-rxa-input]',n:2}]);await shot('2-ask-source');
 await type('تليفون');await done('حجز مؤكد');
 const B=(await q("select a.status,a.assistant_pending,a.starts_at,a.source,p.patient_id from clinic_reception.appointments a join clinic_reception.assistant_actions x on x.appointment_id=a.id join clinic_reception.patients p on p.id=a.patient_id where x.kind='book' order by x.created_at desc limit 1"))[0];
 assert.deepEqual([B.status,B.assistant_pending,B.source,B.patient_id],['booked',false,'phone',A[1]],'booked on the chosen ARCHIVE file (attached by the server)');
 const hh=+new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',hour:'2-digit',hour12:false}).format(new Date(B.starts_at));
 if(EVENING)assert.equal(hh,SAID+12,'«الساعة '+SAID+'» after the morning → '+(SAID+12)+':00');
 assert.equal(await page.evaluate(()=>window.__clicks),1,'one click (the file) + typing');
 await MARK(page,[{sel:'.rxa-done',n:1,nth:'last'}]);await shot('3-booked');
 // ── 2) no file at all → one question (the mobile) → «نفّذ» makes the file and books
 await page.evaluate(()=>{window.__clicks=0;});
 await type(NEW);await page.waitForSelector('.rxa-bot:last-of-type [data-rxa-ask]',{timeout:15000});
 const nb=await page.locator('.rxa-bot').last().textContent();assert.match(nb,/مالقيتش ملف باسم «سامي تجربة جديد» — اكتب رقم موبايل المريض وأنا أعمله ملف جديد وأحجز/);assert(!/اعمله ملف الأول/.test(nb));
 await MARK(page,[{sel:'.rxa-bot',n:1,nth:'last'},{sel:'[data-rxa-input]',n:2}]);await shot('4-ask-phone');
 await type('01099988877');await page.waitForSelector('.rxa-bot:last-of-type [data-rxa-do]',{timeout:15000});
 assert.match(await page.locator('.rxa-bot').last().textContent(),/المريض: ملف جديد — سامي تجربة جديد — \u20660109\*\*\*\*877\u2069/);
 assert.deepEqual(await page.evaluate(()=>window.__created),[],'no file before «نفّذ»');
 await MARK(page,[{sel:'.rxa-bot ul',n:1,nth:'last'},{sel:'[data-rxa-do]',n:2,nth:'last'}]);await shot('5-new-review');
 await page.locator('.rxa-bot:last-of-type [data-rxa-do]').click();await page.waitForFunction(()=>[...document.querySelectorAll('.rxa-done:not(.off)')].filter(x=>/حجز مؤكد/.test(x.textContent)).length>=2,null,{timeout:20000});
 assert.deepEqual(await page.evaluate(()=>window.__created),[{full_name:'سامي تجربة جديد',phone:'01099988877'}],'the file was made by the booking screen\'s path, once');
 const N=(await q("select a.status,p.name,p.phone from clinic_reception.appointments a join clinic_reception.assistant_actions x on x.appointment_id=a.id join clinic_reception.patients p on p.id=a.patient_id where x.kind='book' order by x.created_at desc limit 1"))[0];
 assert.deepEqual([N.status,N.name,N.phone],['booked','سامي تجربة جديد','01099988877'],'the new file is attached and booked');
 assert.equal(await page.evaluate(()=>window.__clicks),1,'a new patient = the mobile typed + 1 click («نفّذ»)');
 await MARK(page,[{sel:'.rxa-done',n:1,nth:'last'}]);await shot('6-new-booked');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await db.close();}
 console.log('PASS assistant patient lookup UI (reception user, live workspace, real server functions + logic.ts, the owner\'s exact sentence, 1280/390): «محمد عبدالعال» → «اختر المريض» with the 3 archive files (عبد العال / عبدالعال / عبدالعال حسن); «اختيار» → one question (source) → booked at once on that archive file, «الساعة 11» after the morning → 11 at night; no file → one question (mobile) → «نفّذ» makes the file and books, never «اعمله ملف الأول».');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
