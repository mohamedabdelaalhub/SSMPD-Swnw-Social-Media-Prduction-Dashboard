// «مساعد الاستقبال ✦» guide (owner 2026-12-08 via main chat 7). Real screenshots of the real reception page (tests/helpers/booking-wizard-harness.cjs):
// RECEPTION user (collection page: super admin, the harness has no accountant), LIVE workspace, real server functions incl.
// public.clinic_reception_assistant, the REAL logic.ts in the page; only the model's field reading is a fixed table per sentence (as in
// tests/reception-assistant-ui.cjs). Test data only («مريض تجربة»). Run from the repo root: node docs/guides/assistant-guide-v1/make.cjs
const fs=require('fs'),path=require('path'),ts=require('typescript'),{chromium}=require('playwright');
const ROOT=path.resolve(__dirname,'..','..','..'),OUT=__dirname,K=require('../_lib/guide-kit.cjs');
const {openBooking,cairoDay}=require(path.join(ROOT,'tests/helpers/booking-wizard-harness.cjs'));
const MIG=fs.readFileSync(path.join(ROOT,'supabase/migrations/20261207700000_reception_assistant_pending.sql'),'utf8');
const LOGIC=ts.transpileModule(fs.readFileSync(path.join(ROOT,'supabase/functions/reception-assistant/logic.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const tomorrow=cairoDay(new Date(Date.now()+86400000));
async function session(browser,role){
 const h=await openBooking(browser,{width:390,height:844,dpr:2,role,capabilities:['view','book','execute'],seed:async({db,cmd,at,snap})=>{
   await db.exec('reset role');await db.exec("do $$ begin if to_regprocedure('public.has_role(text)') is null then execute $f$create function public.has_role(p text) returns boolean language sql stable as 'select p in (''super_admin'',''general_manager'') and public.my_admin_id()=''61000000-0000-4000-8000-000000000001'''$f$; end if; end $$;");
   await db.exec("do $$ begin if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;");await db.exec(MIG);
   await cmd('availability',{provider_id:snap.providers[0].id,starts_at:new Date(Date.parse(at('00:05'))+86400000).toISOString(),ends_at:new Date(Date.parse(at('23:55'))+86400000).toISOString()});}});
 const {page,w,snap}=h,prov=snap.providers[0],svc=snap.services.find(s=>s.department===prov.department&&/كشف|CONSULT/.test(s.name+s.code))||snap.services[0],pat=snap.patients[0];
 const say=m=>({intent:'book',patient_name:null,patient_phone:null,patient_file:null,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,...m});
 const EX={'احجز لمريض تجربة 1 كشف بكرة الساعة 1 الضهر، جاي من فيسبوك':say({patient_file:pat.file_no,doctor:prov.name,service:svc.name,day:tomorrow,time:'13:00',source:'فيسبوك'}),
  'احجز لمريض تجربة 1 كشف بكرة، جاي من فيسبوك':say({patient_file:pat.file_no,doctor:prov.name,service:svc.name,day:tomorrow,source:'فيسبوك'}),
  'احجز لمريض تجربة كشف بكرة الساعة 2':say({patient_name:'مريض',doctor:prov.name,service:svc.name,day:tomorrow,time:'14:00',source:'تليفون'}),
  'احجز لمريض تجربة 2 كشف بكرة الساعة 1، جاي من فيسبوك':say({patient_file:snap.patients[1]?snap.patients[1].file_no:pat.file_no,doctor:prov.name,service:svc.name,day:tomorrow,time:'13:00',source:'فيسبوك'}),
  'حصّل من مريض تجربة 1 ‏450 تحويل':say({intent:'collect',patient_file:pat.file_no,amount_said:450,payment_method:'تحويل'})};
 await page.evaluate(({LOGIC,EX,w})=>{const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
  const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
  window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],client:{rpc,functions:{invoke:async(name,{body})=>{
   const key=Object.keys(EX).find(k=>body.message===k)||Object.keys(EX)[0];
   const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
   const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
   const ex=Object.assign({},EX[key]);const file=/ملف (\S+)/.exec(body.message);if(file){ex.patient_file=file[1];ex.patient_name=null;}
   const t=/يوم (\S+) الساعة (\S+)/.exec(body.message);if(t){ex.day=t[1];ex.time=t[2];}
   return {data:L.propose(ex,snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can),error:null};}}}});
  const tab=document.createElement('button');tab.className='tab-btn active';tab.setAttribute('data-tab','reception_services');tab.hidden=true;document.body.appendChild(tab);},{LOGIC,EX,w});
 await page.waitForTimeout(500);await page.locator('[data-rxa-fab]').waitFor();
 return h;
}
const P='[data-rxa-panel]';
async function ask(page,text){await page.fill('[data-rxa-input]',text);await page.click('[data-rxa-send]');await page.waitForFunction(n=>document.querySelectorAll('.rxa-bot').length>=n,1);await page.waitForTimeout(400);}
async function scrollLog(page){await page.evaluate(()=>{const l=document.querySelector('[data-rxa-log]');if(l)l.scrollTop=l.scrollHeight;});}
(async()=>{const browser=await chromium.launch();try{
 const shot=async(page,name,marks)=>{if(marks)await K.mark(page,marks);await page.screenshot({path:path.join(OUT,name+'.png')});await K.clear(page);};
 // ---------- reception ----------
 let h=await session(browser,'reception'),page=h.page;
 await shot(page,'a1-open',[{sel:'[data-rxa-fab]',n:1}]);
 await page.click('[data-rxa-fab]');await page.waitForSelector(P,{state:'visible'});await page.waitForFunction(()=>/مثلاً/.test(document.querySelector('[data-rxa-log]').textContent));
 // owner 2026-12-08: the «الحد اليومي» line is for the super admin only — the staff member never sees it
 await page.waitForTimeout(600);
 await shot(page,'a2-panel',[{sel:'[data-rxa-input]',n:1},{sel:'[data-rxa-send]',n:2,side:'left'},{sel:'[data-rxa-back]',n:3}]);
 await ask(page,'احجز لمريض تجربة 1 كشف بكرة الساعة 1 الضهر، جاي من فيسبوك');await page.waitForSelector('[data-rxa-hold]');await scrollLog(page);
 await shot(page,'a3-review',[{sel:'.rxa-bot:last-of-type ul',n:1,pad:2},{sel:'.rxa-assume',n:2,side:'left'},{sel:'[data-rxa-hold]',n:3},{sel:'[data-rxa-edit]',n:4,side:'left'}]);
 await page.click('[data-rxa-hold]');await page.waitForSelector('[data-rxa-pending]');await scrollLog(page);
 await shot(page,'a4-pending',[{sel:'[data-rxa-pending] .rxa-chip',n:1},{sel:'[data-rxa-pending] [data-rxa-confirm]',n:2},{sel:'[data-rxa-pending] [data-rxa-cancel]',n:3,side:'left'}]);
 await page.click('[data-rxa-confirm]');await page.waitForSelector('.rxa-done');await scrollLog(page);
 await shot(page,'a5-confirmed',[{sel:'.rxa-done:last-of-type .rxa-sign',n:1}]);
 // a missing field → the question
 await ask(page,'احجز لمريض تجربة 1 كشف بكرة، جاي من فيسبوك');await scrollLog(page);
 await shot(page,'a6-question',[{sel:'.rxa-bot:last-of-type',n:1}]);
 // same name → choose
 await ask(page,'احجز لمريض تجربة كشف بكرة الساعة 2');await scrollLog(page);
 await shot(page,'a7-same-name',[{sel:'.rxa-bot:last-of-type',n:1},{sel:'.rxa-bot:last-of-type button',n:2,side:'left'}]);
 // taken time → nearest free
 await ask(page,'احجز لمريض تجربة 2 كشف بكرة الساعة 1، جاي من فيسبوك');await scrollLog(page);
 await shot(page,'a8-taken',[{sel:'.rxa-bot:last-of-type',n:1},{sel:'[data-rxa-alt]',n:2,side:'left'}]);
 // reception asking to collect without the right
 await ask(page,'حصّل من مريض تجربة 1 ‏450 تحويل');await scrollLog(page);
 await shot(page,'a9-no-right',[{sel:'.rxa-bot:last-of-type',n:1}]);
 // hold one and look at the day list (the dashed ✦ tag)
 await page.close();await h.db.close();
 // ---------- super admin: collection ----------
 h=await session(browser,'super_admin');page=h.page;
 await h.db.exec('reset role');await h.db.query("insert into clinic_reception.invoices(workspace_id,patient_id,kind,amount,description) values($1,$2,'service',500,'كشف')",[h.w,h.snap.patients[0].id]);
 await page.click('[data-rxa-fab]');await page.waitForSelector(P,{state:'visible'});
 await ask(page,'حصّل من مريض تجربة 1 ‏450 تحويل');await page.waitForSelector('[data-rxa-hold]');await scrollLog(page);
 await shot(page,'b1-collect-review',[{sel:'.rxa-bot:last-of-type ul',n:1,pad:2},{sel:'[data-rxa-hold]',n:2}]);
 await page.click('[data-rxa-hold]');await page.waitForSelector('[data-rxa-ref]');await scrollLog(page);
 await shot(page,'b2-collect-ref',[{sel:'[data-rxa-ref]',n:1},{sel:'[data-rxa-pending] [data-rxa-confirm]',n:2}]);
 await page.close();await h.db.close();
 console.log('shots done');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
