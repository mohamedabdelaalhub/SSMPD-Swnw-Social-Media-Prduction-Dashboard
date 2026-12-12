// ci:fast
// «زراير الحجوزات» part 3 (owner 2026-12-02): alerts open their item. Real scripts, sample data:
// (1) reception (Mazen) — Masa comparison alert «افتح الحجز» opens the appointment it is about (no appointment → the old name search);
// (2) reception — «بلّغ المريض بالميعاد» row «📂 افتح الموعد»; (3) leads banner «ليدز محتاجة متابعة عاجلة»: each name opens the lead.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 // (1) Masa comparison alerts
 {const d=new JSDOM('<main id="root"></main>',{url:'https://r.test/',runScripts:'outside-only'}),w=d.window;Object.defineProperty(w,'crypto',{value:webcrypto});w.HTMLElement.prototype.scrollIntoView=function(){};
  w.SSMPDAuth={currentAdmin:{id:'mazen',role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true};
  const snap={workspace:{id:'w',mode:'live'},can_manage:false,patients:[],services:[],providers:[],availability:[],appointments:[],visits:[],orders:[],packages:[],catalog_unavailable:[],consultation_scopes:{},provider_service_scopes:{}};
  const data={bookings:[],alerts:[{id:'al1',kind:'missing_in_masa',customer_name:'هبة',doctor_name:'د. داليا',appointment_date:'2026-12-03',appointment_time:'10:00'},{id:'al2',kind:'double_booked',customer_name:'منى',doctor_name:'د. داليا',appointment_date:'2026-12-03',appointment_time:'11:00'}],masa_imports:[]};
  const rpcs=[];w.SSMPDDb={receptionBootstrap:async()=>'w',receptionSnapshot:async()=>JSON.parse(JSON.stringify(snap)),receptionCommand:async()=>({}),
   client:{rpc:async(n,a)=>{rpcs.push([n,JSON.parse(JSON.stringify(a))]);if(n==='clinic_reception_booking_actions')return {data:a.p_payload.alert_id==='al1'?{appointment_id:'33333333-3333-3333-3333-333333333333',appointment_day:'2026-12-03'}:{},error:null};if(a.p_action==='list')return {data,error:null};return {data:{ok:true},error:null};}}};
  for(const f of ['assets/js/reception/reception-fallback.js','assets/js/reception/reception-workspace.js','assets/js/reception/booking-actions.js'])w.eval(fs.readFileSync('assets/'+f.slice(7),'utf8'));
  const q=s=>w.document.querySelector(s);w.SSMPDReception.render(q('#root'));await sleep(80);const sk=q('[data-guide-skip]');if(sk)sk.click();
  q('[data-rx-section="appointments"]').click();await sleep(80);
  const opened=[];w.SSMPDReception.openAppointment=async(id,day)=>{opened.push([id,day]);return true;};
  const btn=id=>q('[data-fb-act="open_booking"][data-alert="'+id+'"]');assert.ok(btn('al1')&&btn('al2'),'«افتح الحجز» carries the alert id');
  btn('al1').click();await sleep(40);assert.deepEqual(opened,[['33333333-3333-3333-3333-333333333333','2026-12-03']],'opens the appointment');
  assert.deepEqual(rpcs.filter(r=>r[0]==='clinic_reception_booking_actions').pop()[1],{p_workspace:'w',p_action:'alert_target',p_payload:{alert_id:'al1'}});
  btn('al2').click();await sleep(40);assert.equal(opened.length,1,'no appointment: not opened');const tq=q('[data-tl-q]');assert.ok(tq&&tq.value==='منى','falls back to the name search');}
 // (2) «بلّغ المريض بالميعاد» → «📂 افتح الموعد»
 {const dom=new JSDOM('<body><div id="host"><header class="rx-header"><div class="rx-actions"></div></header><div class="rx-actions" data-section-actions></div></div></body>',{runScripts:'outside-only'}),w=dom.window;
  const T=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());
  const rows=[{id:'e1',source:'masa',state:'booked',auto_timed:true,day:'2099-01-05',starts_at:'2099-01-05T08:00:00Z',appointment_id:'44444444-4444-4444-4444-444444444444',customer_name:'كريم',doctor_name:'د. سارة'}];
  w.SSMPDToast={show(){}};w.SSMPDDb={client:{rpc:async(n,a)=>a.p_action==='list'?{data:{enabled:true,synced_at:new Date().toISOString(),rows},error:null}:{data:{},error:null}}};
  w.eval(fs.readFileSync('assets/js/reception/reception-auto-book.js','utf8'));w.eval(fs.readFileSync('assets/js/reception/booking-actions.js','utf8'));
  const opened=[];w.SSMPDReception={openAppointment:async(id,day)=>{opened.push([id,day]);return true;}};
  const host=w.document.getElementById('host');await w.SSMPDReceptionAutoBook.decorate({host,workspace:'ws1',from:T,to:T,data:{workspace:{mode:'live'}},load:()=>Promise.resolve()},'appointments');await sleep(30);
  host.querySelector('[data-ab-open="told"]').click();const b=w.document.querySelector('.rx-ab-modal [data-ab-appt]');assert.ok(b&&/افتح الموعد/.test(b.textContent),'«📂 افتح الموعد» on the told row');
  b.click();await sleep(20);assert.deepEqual(opened,[['44444444-4444-4444-4444-444444444444','2099-01-05']]);assert.equal(w.document.querySelector('.rx-ab-modal'),null,'list window closed');}
 // (3) leads banner names
 {const dom=new JSDOM('<main id="c"></main>',{url:'https://x.test/',runScripts:'outside-only'}),w=dom.window,errs=[];w.addEventListener('error',e=>errs.push(e.message));w.SSMPDToast={show(){}};
  w.SSMPDAuth={currentAdmin:{id:'u1',role:'general_manager',roles:['general_manager'],active:true}};w.eval(fs.readFileSync('assets/js/roles.js','utf8'));
  const old=new Date(Date.now()-72*3600e3).toISOString(),got=[];
  const qb={select(){return qb},eq(){return qb},order(){return qb},limit(){return qb},single(){return qb},maybeSingle(){return qb},in(){return qb},then(a,b){return Promise.resolve({data:{id:'l9',customer_name:'ليد متأخر',current_status:'new'},error:null}).then(a,b);}};
  const db={client:{from:()=>qb,rpc:async()=>({data:null,error:null})},listEmployees:async()=>({employees:[]}),listLeads:async f=>({leads:f&&f.status==='new'?[{id:'l9',customer_name:'ليد متأخر',phone_raw:'01012340000',current_status:'new',created_at:old}]:[],total:1}),
   getLeadsStats:async()=>({open:1}),getAppSettings:async()=>({leads_sla_hours:24}),getLead:async id=>{got.push(id);return {lead:{id,customer_name:'ليد متأخر'},attempts:[]};}};
  w.SSMPDDb=new Proxy(db,{get:(t,k)=>k in t?t[k]:async()=>({})});
  w.eval(fs.readFileSync('assets/js/finance/accounts-cards.js','utf8'));w.eval(fs.readFileSync('assets/js/leads/leads-dashboard-look.js','utf8'));w.eval(fs.readFileSync('assets/js/leads/render-leads.js','utf8'));
  const c=w.document.querySelector('#c');w.SSMPDRenderLeads.render(c);await sleep(60);const dash=c.querySelector('[data-sub="dashboard"]');if(dash){dash.click();await sleep(80);}
  const n=c.querySelector('[data-ld-urgent="l9"]');assert.ok(n&&n.textContent==='ليد متأخر','the name is a button');
  n.click();await sleep(60);assert.ok(w.document.querySelector('.modal-backdrop'),'opens the lead window');assert.deepEqual(errs,[]);}
 // (4) «يحتاج تدخل»: the waiting patient's name opens the card (hook in today-operations.js, routed to booking-actions.js)
 {const src=fs.readFileSync('assets/js/today/today-operations.js','utf8');assert.match(src,/data-journey-open-appt="'\+esc\(long\.id\)\+'" data-day="'\+esc\(cairoDay\(long\.starts_at\)\)\+'"/);
  assert.match(src,/closest\('\[data-journey-open-appt\]'\);if\(oa&&window\.SSMPDBookingActions\)\{e\.preventDefault\(\);window\.SSMPDBookingActions\.openAppointment\(oa\.dataset\.journeyOpenAppt,oa\.dataset\.day\)/);}
 console.log('PASS booking actions alerts: Masa alert opens its appointment (name search otherwise), told row «📂 افتح الموعد», leads banner names open the lead, waiting alert hook.');
})().catch(e=>{console.error(e);process.exit(1);});
