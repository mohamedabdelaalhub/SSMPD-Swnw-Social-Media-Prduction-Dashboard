// ci:fast
// Owner 2026-11-29 (photo of «تسجيل تحصيل» → «راجع قبل ما تحصّل»: «إجمالي الزيارات 360 · اتدفع قبل كده 0 · الباقي عليه 360 · رصيد مقدم 600»
// — «عايز زرار استخدام الرصيد جنب رصيد المريض في الشاشة دي»). Real reception screen + real server functions (PGlite), RECEPTION member:
// opened the way the «تشغيل اليوم» visit card does (collect-invoice for the visit invoice) and the «درجي» way (collect + pick the patient):
// «استخدم الرصيد» sits next to «رصيد مقدم» in the summary line → «استخدام رصيد سابق للمريض» for the owed invoice, amount = min(credit, owed)
// → saved through the real credit_apply → the invoice is settled from the credit. ✕ on every window (rules 9 / 10).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{webcrypto,randomUUID}=require('crypto');
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const cmd=(p_action,p_payload,p_token=randomUUID())=>rpc('clinic_reception_command',{p_workspace:ws,p_action,p_payload,p_token}),snapshot=()=>rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});let data=await snapshot();
const provider=data.providers[0].id,service=data.services.find(x=>x.code==='CONSULT').id,patient=data.patients[0].id;
await cmd('member',{admin_id:id(2),capabilities:['manage','view','review']});await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
await cmd('availability',{provider_id:provider,starts_at:day+'T06:00Z',ends_at:day+'T15:00Z'});const app=(await cmd('book',{patient_id:patient,provider_id:provider,service_id:service,starts_at:day+'T08:00Z'})).id;await cmd('arrive',{id:app});
data=await snapshot();const visit=data.visits.find(v=>v.appointment_id===app);assert(visit,'arrive opens the visit');
let order=data.orders.find(o=>o.visit_id===visit.id);if(!order){await cmd('order_add',{visit_id:visit.id,service_id:service,provider_id:provider,quantity:1});data=await snapshot();order=data.orders.find(o=>o.visit_id===visit.id);}
await db.exec('reset role');await db.query("insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,order_id,kind,amount,description) values($1,$2,$3,$4,'service',360,'كشف استشاري (اختبار)')",[ws,patient,visit.id,order.id]);await as(3);await cmd('collect',{patient_id:patient,method:'wallet',amount:'600',reference:'CREDIT-T1'});await as(1);
// the same migration also wraps the doctor payout / drawer functions (tested in review-before-money-*-sql.cjs): minimal stand-ins here
await db.exec('reset role');await db.exec(`create schema if not exists clinic_finance;
 do $$ begin if to_regclass('clinic_finance.doctor_payouts') is null then create table clinic_finance.doctor_payouts(id uuid primary key); end if;
  if to_regclass('clinic_finance.desk_payouts') is null then create table clinic_finance.desk_payouts(payout_id uuid); end if;
  if to_regclass('clinic_finance.desk_payout_rx') is null then create table clinic_finance.desk_payout_rx(payout_id uuid); end if;
  if to_regclass('clinic_finance.drawer_requests') is null then create table clinic_finance.drawer_requests(id uuid primary key); end if; end $$;
 create or replace function public.clinic_reception_doctor_payout(text,jsonb,uuid default null) returns jsonb language sql as $q$select '{}'::jsonb$q$;
 create or replace function public.clinic_finance_drawer_request(text,jsonb default '{}'::jsonb) returns jsonb language sql as $q$select '{}'::jsonb$q$;`);
await db.exec(fs.readFileSync('supabase/migrations/20261127140000_review_before_money.sql','utf8'));
await as(3);
const calls=[],reviews=[];const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
w.SSMPDAuth={currentAdmin:{id:id(3),role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
const wrap=p=>p.catch(e=>{const x=new Error(e.message);x.hint=e.hint;x.details=e.detail;throw x;});
w.SSMPDDb={receptionWorkspaces:()=>rpc('clinic_reception_workspaces'),receptionBootstrap:()=>rpc('clinic_reception_bootstrap'),receptionSnapshot:(p_workspace,p_from,p_to)=>rpc('clinic_reception_snapshot',{p_workspace,p_from,p_to}),receptionReport:(p_workspace,p_from,p_to)=>rpc('clinic_reception_report',{p_workspace,p_from,p_to}),
 receptionCommand:(p_workspace,p_action,p_payload,p_token)=>{calls.push([p_action,JSON.parse(JSON.stringify(p_payload)),p_token]);return wrap(rpc('clinic_reception_command',{p_workspace,p_action,p_payload,p_token}));},
 client:{rpc:(n,a)=>{reviews.push([n,JSON.parse(JSON.stringify(a))]);return rpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}));}}};
// the visit card of «تشغيل اليوم»: what it offers for this visit, and its handler (records the press, opens its own window)
const pressed=[];let lastCtx=null;
w.SSMPDTodayOps={context:()=>lastCtx,actions:aid=>aid===app?[{name:'visit_reopen',id:aid,label:'إعادة فتح الزيارة'},{name:'arrive',id:aid,label:'وصل'}]:[],
 press:(name,aid)=>{pressed.push([name,aid]);lastCtx.modal('إعادة فتح الزيارة قبل التحصيل','<p>تأكيد</p>',()=>Promise.resolve({}));return true;}};
for(const file of ['reception/reception-controls','reception/reception-services','reception/reception-collect-once','reception/reception-collect-review','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+file+'.js','utf8'));
const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(s,c)=>{lastCtx=c;return P(s,c);};
const q=s=>w.document.querySelector(s),click=s=>{assert(q(s),'missing '+s);q(s).click();},set=(n,v)=>{const el=q('.rx-modal [name="'+n+'"]');assert(el,n);el.value=v;el.dispatchEvent(new w.Event('change',{bubbles:true}));},
 wait=async(f,why)=>{for(let n=0;n<300;n++){if(f())return;await new Promise(r=>setTimeout(r,10));}throw Error('timeout '+(why||'')+': '+(q('.rx-modal')||w.document.body).textContent.slice(0,300));};
w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));if(q('[data-guide-skip]'))click('[data-guide-skip]');
click('[data-rx-section="operations"]');await new Promise(r=>setTimeout(r,300));await wait(()=>q('[data-rx-action="collect"]')&&lastCtx,'operations');
const inv=()=>data.invoices.find(i=>i.visit_id===visit.id&&i.kind==='service');data=await snapshot();const I=inv();assert(I&&+I.due>0,'service executed → invoice owed');
const credit0=+data.patients.find(p=>p.id===patient).credit;assert(credit0>0,'patient has credit');
const box=()=>q('.rx-modal [data-collect-review]');
// 1) like the «تشغيل اليوم» card «حصّل»: collect-invoice for the visit invoice
lastCtx.act('collect-invoice',I.id);await wait(()=>box()&&!box().hidden&&q('.rx-modal [data-rbm-credit]'),'«استخدم الرصيد» in the summary');
const line=q('.rx-modal .rbm-tot');assert.match(line.textContent,/رصيد مقدم/);assert.ok(line.querySelector('[data-rbm-credit]').closest('span').textContent.includes('رصيد مقدم'),'button next to «رصيد مقدم»');
assert.equal(q('.rx-modal [data-rbm-credit]').textContent,'استخدم الرصيد');
click('.rx-modal [data-rbm-credit]');await wait(()=>q('.rx-modal h3')&&/استخدام رصيد سابق للمريض/.test(q('.rx-modal h3').textContent),'credit form');
const want=String(Math.round(Math.min(credit0,+I.due)*100)/100);assert.equal(q('.rx-modal [name="invoice_id"]').value,I.id,'the visit invoice');assert.equal(q('.rx-modal [name="amount"]').value,want,'min(credit, owed)');
assert(q('.rx-modal .modal-close'),'✕');q('.rx-modal form').dispatchEvent(new w.Event('submit',{cancelable:true}));
await wait(()=>calls.some(c=>c[0]==='credit_apply')&&!q('.rx-modal'),'saved');
data=await snapshot();assert.equal(+data.invoices.find(i=>i.id===I.id).due,Math.max(0,+I.due-+want),'invoice settled from the credit (real server)');
// 2) «درجي» way: «تسجيل تحصيل» + pick the patient — button shown only while something is owed and there is credit
await wait(()=>q('[data-rx-action="collect"]'));click('[data-rx-action="collect"]');set('patient_id',patient);await wait(()=>box()&&!box().hidden&&/راجع قبل ما تحصّل/.test(box().textContent)&&!/بيحمّل/.test(box().textContent),'review loaded');
const owedNow=+data.invoices.filter(i=>i.patient_id===patient).reduce((s,i)=>s+(+i.due||0),0),creditNow=+data.patients.find(p=>p.id===patient).credit;
assert.equal(!!q('.rx-modal [data-rbm-credit]'),owedNow>0&&creditNow>0,'button only when owed AND credit');
click('.rx-modal .modal-close');assert(!q('.rx-modal'));
assert.deepEqual(errors,[]);await db.close();console.log('PASS collect review credit (reception, real server functions): «استخدم الرصيد» next to «رصيد مقدم» in «راجع قبل ما تحصّل» (card collect-invoice and «تسجيل تحصيل» + patient) → credit form for the owed invoice, min(credit, owed) → real credit_apply settles it; ✕ everywhere.');
})().catch(e=>{console.error(e);process.exit(1);});
