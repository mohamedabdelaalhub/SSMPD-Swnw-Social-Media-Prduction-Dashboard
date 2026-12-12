// ci:fast
// «تحذير الزيارة الفاضية» (owner 2026-12-05) — rules 9 / 10 / 11, as the RECEPTION role on the LIVE workspace, pressing the real buttons:
//  1) today board «إنهاء الزيارة» on a visit with nothing left (only order cancelled) → «مفيش ولا خدمة اتنفّذت في الزيارة دي — متأكد إنك
//     عايز تقفلها؟»; «رجوع» is focused; «رجوع» / ✕ / Esc / click outside → nothing sent; «أيوه اقفلها» → the usual «تأكيد: إنهاء الزيارة»
//     → journey visit_complete. A visit with an executed service → no warning, the usual confirmation.
//  2) «تفاصيل الزيارة» → «إنهاء الزيارة» (reception-services → finishGuard) → the same warning → «أيوه اقفلها» → visit_close.
//  3) «إلغاء الطلب» on a package session (entitlement_id) → «دي جلسة من باكيدج المريض …»; «رجوع» → no form; «أيوه الغيها» → the
//     usual «إلغاء خدمة لم تنفذ» form → order_cancel. A normal order → the form directly (no window).
//  4) a read error → no warning (never blocks).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const wait=(ms=20)=>new Promise(r=>setTimeout(r,ms));
function realModal(w){const src=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'),i=src.indexOf('function modal(title,body,save,onSaved,opts)'),j=src.indexOf('return root;}',i)+'return root;}'.length;
 w.eval('var host=null;function load(){} function friendly(e){return e;} function esc(v){return String(v==null?"":v).replace(/[&<>"\']/g,function(c){return {"&":"&amp;","<":"&lt;",">":"&gt;","\\"":"&quot;","\'":"&#39;"}[c];});}'+src.slice(i,j)+';window.__modal=modal;');return w.__modal;}
const submit=async(w)=>{const f=w.document.querySelector('.rx-modal form');f.requestSubmit?f.requestSubmit():f.dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await wait(40);};
const MSG='مفيش ولا خدمة اتنفّذت في الزيارة دي — متأكد إنك عايز تقفلها؟',PKG='دي جلسة من باكيدج المريض — لو اتلغت مش هتتخصم من الباكيدج ومفيش نسبة للدكتور. متأكد؟';
(async()=>{
 assert(/<script src="assets\/js\/reception\/reception-empty-visit\.js\?v=[^"]+"><\/script>/.test(fs.readFileSync('index.html','utf8')),'index.html loads reception-empty-visit.js');
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const ap=(id,name,q,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'',provider_id:'d1',provider_name:'د. تجربة',department:'جلدية',service_name:'كشف',starts_at:new Date().toISOString(),queue_status:q,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_paid:0,patient_payable_total:0,due_invoices:[]},extra||{});
 const model={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[ap('4','مريض تجريبي 1','in_service',{visit_id:'v4'}),ap('8','مريض تجريبي 2','in_service',{visit_id:'v8'})]};
 const dom=new JSDOM('<main id="host"></main>',{url:'https://board.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,calls=[],errors=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.alert=m=>errors.push('alert '+m);
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>false};w.SSMPDToast={show:()=>{}};
 const visitOf={'4':'v4','8':'v8'};let listFails=false;
 const lists={v4:{visit:{id:'v4',status:'open'},missing:[],orders:[],items:[],locations:[]},v8:{visit:{id:'v8',status:'open'},missing:[],orders:[{id:'o8',name:'كشف',status:'completed',lines:[]}],items:[],locations:[]}};
 w.SSMPDDb={client:{rpc:async(name,args)=>{calls.push([name,JSON.parse(JSON.stringify(args||{}))]);
  if(name==='clinic_reception_journey_hub_snapshot')return {data:JSON.parse(JSON.stringify(model)),error:null};
  if(name==='clinic_reception_finish_check'){const v=args.p_payload.visit_id||visitOf[args.p_payload.appointment_id];return {data:{visit_id:v,missing:[],total:0,employee:'موظف استقبال'},error:null};}
  if(name==='clinic_reception_journey_command')return {data:{ok:true},error:null};
  if(name==='clinic_reception_visit_supplies'&&args.p_action==='list'){if(listFails)return {data:null,error:{message:'network'}};return {data:lists[args.p_payload.visit_id],error:null};}
  return {data:null,error:{message:'unexpected '+name}};}}};
 w.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};
 for(const f of ['today/today-operations','today/today-operations-unified','reception/reception-empty-visit','reception/reception-visit-supplies'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const modal=realModal(w),host=w.document.querySelector('#host');
 const field=(n,l,t,v,x)=>'<label>'+l+'<input name="'+n+'" type="'+(t||'text')+'" value="'+(v||'')+'" '+(x||'')+'></label>';
 const ctx={host,workspace:'ws-live',data:{workspace:{mode:'live'},invoices:[]},modal,field,select:()=>'',load:()=>{}};
 host.innerHTML=w.SSMPDReceptionModules.panel('journey',ctx);
 const q=s=>host.querySelector(s),D=s=>w.document.querySelector(s);for(let n=0;n<200&&!q('.journey-board');n++)await wait(10);assert(q('.journey-board'),'board');
 const btn=(id,act)=>q('[data-journey-action="'+act+'"][data-id="'+id+'"]');const M=()=>D('.rx-modal'),W=()=>D('[data-empty-visit]');
 const sent=()=>calls.filter(c=>c[0]==='clinic_reception_journey_command');
 // 1) empty visit on the board
 const openWarn=async()=>{btn('4','visit_complete').click();for(let n=0;n<50&&!W();n++)await wait(10);assert(W(),'warning window');};
 await openWarn();
 assert.equal(W().getAttribute('data-empty-visit'),'empty');assert.equal(W().querySelector('[data-emv-msg]').textContent,MSG);
 assert.equal(W().querySelector('[data-emv-back]').textContent,'رجوع');assert.equal(W().querySelector('[data-emv-yes]').textContent,'أيوه اقفلها');
 assert.equal(w.document.activeElement,W().querySelector('[data-emv-back]'),'«رجوع» is the default (focused)');assert(W().querySelector('[data-emv-x]'),'✕ (rule 10)');
 assert.equal(M(),null,'no confirmation behind the warning');
 W().querySelector('[data-emv-back]').click();await wait(30);assert.equal(W(),null);assert.equal(M(),null);assert.equal(sent().length,0,'«رجوع» sends nothing');
 await openWarn();W().querySelector('[data-emv-x]').click();await wait(30);assert.equal(W(),null);assert.equal(M(),null);assert.equal(sent().length,0,'✕ sends nothing');
 await openWarn();w.document.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));await wait(30);assert.equal(W(),null);assert.equal(sent().length,0,'Esc sends nothing');
 await openWarn();W().click();await wait(30);assert.equal(W(),null);assert.equal(sent().length,0,'outside click sends nothing');
 await openWarn();W().querySelector('[data-emv-yes]').click();await wait(60);
 assert.match(M().textContent,/تأكيد: إنهاء الزيارة|إنهاء الزيارة/,'the usual confirmation follows');await submit(w);await wait(40);
 assert.equal(sent().length,1);assert.equal(sent()[0][1].p_action,'visit_complete');assert.equal(sent()[0][1].p_payload.appointment_id,'4');
 const lc=calls.filter(c=>c[0]==='clinic_reception_visit_supplies');assert(lc.every(c=>c[1].p_action==='list'&&c[1].p_workspace==='ws-live'),'read only');assert.equal(lc[0][1].p_payload.visit_id,'v4');
 // a visit with an executed service → no warning
 btn('8','visit_complete').click();await wait(80);assert.equal(W(),null,'no warning when a service was executed');assert.match(M().textContent,/إنهاء الزيارة/);await submit(w);await wait(40);
 assert.equal(sent().length,2);assert.equal(sent()[1][1].p_payload.appointment_id,'8');
 // 4) a read error → no warning
 listFails=true;btn('4','visit_complete').click();await wait(80);assert.equal(W(),null,'read error → no warning');assert(M(),'the usual confirmation');M().querySelector('[data-rx-cancel]').click();await wait(20);listFails=false;
 // 2) «تفاصيل الزيارة» → «إنهاء الزيارة»
 const cmds=[];const c2=Object.assign({},ctx,{command:(a,p)=>{cmds.push([a,p]);return Promise.resolve({});}});
 assert.equal(w.SSMPDVisitSupplies.act('visit_close','v4',c2),true);for(let n=0;n<50&&!W();n++)await wait(10);
 assert.equal(W().querySelector('[data-emv-msg]').textContent,MSG);W().querySelector('[data-emv-back]').click();await wait(30);assert.equal(M(),null);assert.equal(cmds.length,0);
 w.SSMPDVisitSupplies.act('visit_close','v4',c2);for(let n=0;n<50&&!W();n++)await wait(10);W().querySelector('[data-emv-yes]').click();await wait(60);
 assert.match(M().textContent,/إنهاء الزيارة/);M().querySelector('[name="reason"]').value='المريض مشي';await submit(w);await wait(20);
 assert.deepEqual(JSON.parse(JSON.stringify(cmds)),[['visit_close',{reason:'المريض مشي',id:'v4'}]]);
 assert.deepEqual(errors,[]);
 // 1b) the live board loads today-operations-v2 (today-operations-consistency.js): «إنهاء الزيارة» → prepare_finish → the same gate
 {const dv=new JSDOM('<main id="host"></main>',{url:'https://board2.test/',runScripts:'outside-only',pretendToBeVisual:true}),wv=dv.window,cv=[];Object.defineProperty(wv,'crypto',{value:webcrypto});wv.addEventListener('error',e=>errors.push(e.message));
  wv.SSMPDAuth=w.SSMPDAuth;wv.SSMPDRoles=w.SSMPDRoles;wv.SSMPDToast={show:()=>{}};
  wv.SSMPDDb={client:{rpc:async(name,args)=>{cv.push([name,JSON.parse(JSON.stringify(args||{}))]);
   if(name==='clinic_reception_journey_hub_snapshot')return {data:JSON.parse(JSON.stringify(model)),error:null};
   if(name==='clinic_reception_journey_prepare_finish')return {data:{ready:true,auto_executed:false},error:null};
   if(name==='clinic_reception_finish_check')return {data:{visit_id:visitOf[args.p_payload.appointment_id],missing:[],total:0},error:null};
   if(name==='clinic_reception_visit_supplies')return {data:lists[args.p_payload.visit_id],error:null};
   if(name==='clinic_reception_journey_command')return {data:{ok:true},error:null};
   return {data:null,error:{message:'unexpected '+name}};}}};
  wv.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};
  for(const f of ['today/today-operations','today/today-operations-unified','today/today-operations-v2','reception/reception-empty-visit','reception/reception-visit-supplies'])wv.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
  const hv=wv.document.querySelector('#host');hv.innerHTML=wv.SSMPDReceptionModules.panel('journey',Object.assign({},ctx,{host:hv,modal:realModal(wv)}));
  for(let n=0;n<200&&!hv.querySelector('.journey-board');n++)await wait(10);
  const bv=()=>hv.querySelector('[data-journey-action="visit_complete"][data-id="4"]'),Wv=()=>wv.document.querySelector('[data-empty-visit]'),Mv=()=>wv.document.querySelector('.rx-modal'),jv=()=>cv.filter(c=>c[0]==='clinic_reception_journey_command');
  bv().click();for(let n=0;n<50&&!Wv();n++)await wait(10);assert(Wv(),'v2: warning');assert.equal(Wv().querySelector('[data-emv-msg]').textContent,MSG);
  assert(cv.findIndex(c=>c[0]==='clinic_reception_journey_prepare_finish')<cv.findIndex(c=>c[0]==='clinic_reception_visit_supplies'),'v2: after prepare_finish');
  Wv().querySelector('[data-emv-back]').click();await wait(30);assert.equal(Mv(),null);assert.equal(jv().length,0,'v2: «رجوع» sends nothing');
  bv().click();for(let n=0;n<50&&!Wv();n++)await wait(10);Wv().querySelector('[data-emv-yes]').click();await wait(60);
  assert.match(Mv().textContent,/تأكيد: إنهاء الزيارة/);const fv=Mv().querySelector('form');fv.requestSubmit?fv.requestSubmit():fv.dispatchEvent(new wv.Event('submit',{cancelable:true,bubbles:true}));await wait(60);
  assert.equal(jv().length,1);assert.equal(jv()[0][1].p_action,'visit_complete');}
 // 3) «إلغاء الطلب» on a package session (reception-services)
 const d2=new JSDOM('<main></main>',{url:'https://rx.test/',runScripts:'outside-only',pretendToBeVisual:true}),w2=d2.window;Object.defineProperty(w2,'crypto',{value:webcrypto});
 w2.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w2.SSMPDRoles={rolesOf:()=>['reception'],hasRole:()=>true,hasAnyRole:()=>true,canSeeTab:()=>true};
 for(const f of ['reception/reception-services','reception/reception-empty-visit'])w2.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));const modal2=realModal(w2),done=[];
 const c3={workspace:'ws-live',data:{workspace:{mode:'live'},orders:[{id:'pk1',visit_id:'v9',status:'ordered',entitlement_id:'e1',price:0,quantity:1,snapshot:{name:'جلسة ليزر'}},{id:'n1',visit_id:'v9',status:'ordered',entitlement_id:null,price:300,quantity:1,snapshot:{name:'كشف'}}]},
   esc:s=>String(s==null?'':s),money:n=>Number(n).toFixed(2),btn:(a,id,l)=>'<button data-rx-action="'+a+'" data-id="'+id+'">'+l+'</button>',field,select:()=>'',modal:modal2,lookup:()=>'',command:(a,p)=>{done.push([a,p]);return Promise.resolve({});},load:()=>{}};
 const W2=()=>w2.document.querySelector('[data-empty-visit]'),M2=()=>w2.document.querySelector('.rx-modal');
 w2.SSMPDReceptionModules.act('order_cancel','pk1',c3);await wait(20);
 assert.equal(W2().getAttribute('data-empty-visit'),'pkg');assert.equal(W2().querySelector('[data-emv-msg]').textContent,PKG);assert(W2().querySelector('[data-emv-x]'),'✕');
 assert.equal(w2.document.activeElement,W2().querySelector('[data-emv-back]'));assert.equal(M2(),null,'no form before the answer');
 W2().querySelector('[data-emv-back]').click();await wait(20);assert.equal(M2(),null,'«رجوع» → no form');
 w2.SSMPDReceptionModules.act('order_cancel','pk1',c3);await wait(20);W2().querySelector('[data-emv-x]').click();await wait(20);assert.equal(M2(),null,'✕ → no form');
 w2.SSMPDReceptionModules.act('order_cancel','pk1',c3);await wait(20);W2().querySelector('[data-emv-yes]').click();await wait(20);
 assert.match(M2().textContent,/إلغاء خدمة لم تنفذ/);const r=M2().querySelector('[name="reason"]');assert(r,'reason field');r.value='المريض مشي';
 const f2=M2().querySelector('form');f2.requestSubmit?f2.requestSubmit():f2.dispatchEvent(new w2.Event('submit',{cancelable:true,bubbles:true}));await wait(30);
 assert.equal(done.length,1);assert.equal(done[0][0],'order_cancel');assert.equal(done[0][1].id,'pk1');
 M2()&&M2().querySelector('[data-rx-cancel]').click();await wait(20);
 // a normal order → the form directly
 w2.SSMPDReceptionModules.act('order_cancel','n1',c3);await wait(20);assert.equal(W2(),null,'no window for a normal order');assert.match(M2().textContent,/إلغاء خدمة لم تنفذ/);
 console.log('PASS empty-visit warning (reception, live): board «إنهاء الزيارة» on an empty visit → warning («رجوع» default; رجوع/✕/Esc/outside send nothing; «أيوه اقفلها» → usual confirm → visit_complete); executed visit / read error → no warning; «تفاصيل الزيارة» close → same warning → visit_close; package-session «إلغاء الطلب» → warning → «أيوه الغيها» → form → order_cancel; normal order → form directly.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
