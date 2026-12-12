// ci:fast
// «التحاليل في نفس الحجز» (owner 2026-12-05, mig 20261205450000) — reception role, LIVE workspace, the real booking window
// (reception-workspace.js):
//  1) «حجز / تسجيل» with lab extras on the same جهة → ONE walk_in, the extras saved ON THE SERVER (clinic_reception_appointment_extra_lines
//     'add' with the booking id), nothing kept in this browser, no extra appointments; «سجّل حضوره دلوقتي؟» still asks;
//  2) a patient with an OPEN visit today → «ضيف على الزيارة المفتوحة» (focused) opens «＋ خدمات متعددة» on that visit; «لأ، حجز جديد» hides it;
//  3) «تشغيل اليوم» card: «+ … — على نفس الحجز، هتتضاف عند الوصول» / «على نفس الزيارة» / a refused line with its reason.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{const d=new JSDOM('<main id="root"></main>',{url:'https://r.test/',runScripts:'outside-only'}),w=d.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
w.SSMPDAuth={currentAdmin:{id:'mazen',role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
const T=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());
const svc=(id,name)=>({id,code:id,name,department:'المعمل',price:100,minutes:10});
const snap={workspace:{id:'w',mode:'live'},can_manage:false,patients:[{id:'pt',file_no:'1',name:'منى',archive_patient_id:'arch-pt'}],services:[svc('cbc','صورة دم كاملة'),svc('lft','وظائف كبد'),svc('fbs','سكر صائم'),svc('kft','وظائف كلى')],
 providers:[{id:'lab',name:'أخصائي التحاليل',department:'المعمل'}],availability:[],appointments:[],visits:[],orders:[],packages:[],catalog_unavailable:[],consultation_scopes:{},provider_service_scopes:{}};
const cmds=[],alerts=[],toasts=[],rpcs=[],picks=[];let n=0;
w.SSMPDDb={receptionBootstrap:async()=>'w',receptionWorkspaces:async()=>[{id:'w',mode:'live'}],receptionSnapshot:async()=>JSON.parse(JSON.stringify(snap)),
 receptionCommand:async(ws,a,p)=>{cmds.push([a,JSON.parse(JSON.stringify(p))]);
  if(a==='walk_in'){const id='ap'+(++n);snap.appointments.push({id,patient_id:p.patient_id,provider_id:p.provider_id,service_id:p.service_id,status:'booked',starts_at:new Date().toISOString(),ends_at:new Date(Date.now()+6e5).toISOString()});return {id,walk_in:true};}
  if(a==='arrive'){const ap=snap.appointments.find(x=>x.id===p.id);ap.status='arrived';snap.visits.push({id:'v-'+p.id,appointment_id:p.id,patient_id:'pt',status:'open',visit_no:1});return {id:'v-'+p.id};}
  if(a==='order_add'){if(p.service_id==='kft'){const e=new Error('الخدمة دي متسجلة على نفس الزيارة');throw e;}return {id:'o-'+p.service_id};}
  return {id:'x'};},client:{rpc:async(n,a)=>{rpcs.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_reception_appointment_extra_lines'&&a.p_action==='add')return {data:{rows:a.p_payload.items.map((x,i)=>({id:'e'+i,appointment_id:a.p_payload.appointment_id,service_id:x.service_id,name:x.service_id,added:false}))},error:null};return {data:{},error:null};}}};
w.SSMPDToast={show:(m)=>toasts.push(m)};w.alert=m=>alerts.push(m);
w.eval(fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'));const q=s=>w.document.querySelector(s),sleep=ms=>new Promise(r=>setTimeout(r,ms));
const wait=async f=>{for(let i=0;i<300;i++){if(f())return;await sleep(10);}throw Error('timeout: '+(q('.rx-modal')||w.document.body).textContent.slice(0,300));};
w.SSMPDReception.render(q('#root'));await sleep(80);const sk=q('[data-guide-skip]');if(sk)sk.click();
q('[data-rx-section="appointments"]').click();await sleep(60);
const set=(n,v,root)=>{const e=(root||q('.rx-modal')).querySelector('[name="'+n+'"]');e.value=v;e.dispatchEvent(new w.Event('change',{bubbles:true}));};
async function book(extras){q('[data-rx-action="book"]').click();await wait(()=>q('.rx-modal [name=walk_in]'));
 set('patient_id','pt');set('service_id','cbc');set('provider_id','lab');const cb=q('.rx-modal [name=walk_in]');cb.checked=true;cb.dispatchEvent(new w.Event('change'));
 for(const s of extras){q('.rx-modal [data-rx-add-extra]').click();const rows=[...w.document.querySelectorAll('.rx-modal [data-rx-extra]')],row=rows[rows.length-1],sel=row.querySelector('[data-x-service]');sel.value=s;sel.dispatchEvent(new w.Event('change',{bubbles:true}));}
 return [...w.document.querySelectorAll('.rx-modal [data-rx-extra]')];}
w.SSMPDMultiPick={visit:(c,id)=>picks.push(id),booking:()=>{},open:()=>{},isLab:()=>true};
// 1) walk-in with 2 lab extras → server
let rows=await book(['lft','fbs']);await sleep(30);
{const b=q('.rx-modal [data-rx-src-pick="walk_in"]');if(b&&!q('.rx-modal [name=source]').value)b.click();}
q('.rx-modal form').dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));
await wait(()=>rpcs.some(r=>r[0]==='clinic_reception_appointment_extra_lines'));
const wk=cmds.filter(c=>c[0]==='walk_in');assert.equal(wk.length,1);assert.equal(cmds.filter(c=>c[0]==='book').length,0,'no extra appointments');
const add=rpcs.find(r=>r[0]==='clinic_reception_appointment_extra_lines');assert.equal(add[1].p_action,'add');assert.equal(add[1].p_workspace,'w');
assert.equal(add[1].p_payload.appointment_id,'ap1');assert.deepEqual(add[1].p_payload.items.map(x=>x.service_id),['lft','fbs']);
await wait(()=>q('.rx-modal [data-wx-ask]'));assert.match(q('.rx-modal').textContent,/سجّل حضوره دلوقتي/);
assert.ok(!w.localStorage.getItem('ssmpd.walkinExtras')||w.localStorage.getItem('ssmpd.walkinExtras')==='{}','nothing kept in this browser');
assert.ok(toasts.some(t=>/اتضاف على نفس الحجز: وظائف كبد، سكر صائم — هتتحاسب مرة واحدة/.test(t)),JSON.stringify(toasts));
q('.rx-modal .modal-close').click();await sleep(30);
// 2) open visit today → «ضيف على الزيارة المفتوحة»
snap.appointments.push({id:'apv',patient_id:'pt',provider_id:'lab',service_id:'cbc',status:'arrived',starts_at:new Date().toISOString(),ends_at:new Date(Date.now()+6e5).toISOString()});
snap.visits.push({id:'v-open',appointment_id:'apv',patient_id:'pt',status:'open',visit_no:9,opened_at:new Date().toISOString()});
w.SSMPDReception.render(q('#root'));await sleep(80);if(q('[data-guide-skip]'))q('[data-guide-skip]').click();if(q('[data-rx-section="appointments"]'))q('[data-rx-section="appointments"]').click();await sleep(60);
q('[data-rx-action="book"]').click();await wait(()=>q('.rx-modal [name=walk_in]'));set('patient_id','pt');await sleep(20);
let ov=q('.rx-modal [data-rx-open-visit]');assert.ok(ov&&!ov.hidden,'offer shown');assert.match(ov.textContent,/عنده زيارة مفتوحة النهارده مع أخصائي التحاليل \(المعمل\)/);
assert.equal(w.document.activeElement,ov.querySelector('[data-rx-add-open]'),'«ضيف على الزيارة المفتوحة» is the default');
ov.querySelector('[data-rx-new-booking]').click();assert.equal(ov.hidden,true,'«لأ، حجز جديد» hides it');
q('.rx-modal .modal-close').click();await sleep(30);
q('[data-rx-action="book"]').click();await wait(()=>q('.rx-modal [name=walk_in]'));set('patient_id','pt');await sleep(20);
q('.rx-modal [data-rx-add-open]').click();await sleep(20);assert.equal(q('.rx-modal'),null,'booking closed');assert.deepEqual(picks,['v-open'],'multi-pick on that visit');
// 3) the board card
w.eval(fs.readFileSync('assets/js/reception/reception-appointment-extras.js','utf8'));
w.SSMPDDb.client.rpc=async(n,a)=>({data:{rows:[{id:'e1',appointment_id:'A1',name:'Urine Analysis',quantity:1,added:false},{id:'e2',appointment_id:'A1',name:'Stool Analysis',quantity:1,added:false},
 {id:'e3',appointment_id:'A2',name:'CBC',quantity:1,added:true},{id:'e4',appointment_id:'A2',name:'ESR',quantity:1,added:false,error:'الخدمة مش متاحة'}]},error:null});
const board=w.document.createElement('div');board.innerHTML='<article class="journey-card" data-appointment="A1"><div class="journey-card-actions"></div></article><article class="journey-card" data-appointment="A2"><div class="journey-card-actions"></div></article><article class="journey-card" data-appointment="A3"><div class="journey-card-actions"></div></article>';w.document.body.appendChild(board);
w.SSMPDApptExtras.decorateBoard(board,{workspace:'w'});await sleep(40);
assert.equal(board.querySelector('[data-appointment="A1"] [data-apx]').textContent,'+ Urine Analysis، Stool Analysis — على نفس الحجز، هتتضاف عند الوصول');
assert.match(board.querySelector('[data-appointment="A2"] [data-apx]').textContent,/ما اتضافتش «ESR»: الخدمة مش متاحة/);
assert.equal(board.querySelector('[data-appointment="A3"] [data-apx]'),null);
assert.match(fs.readFileSync('assets/js/today/today-operations-v2.js','utf8'),/window\.SSMPDApptExtras\.decorateBoard\(r,lastContext\)/);
assert.match(fs.readFileSync('index.html','utf8'),/reception-appointment-extras\.js\?v=/);
assert.deepEqual(errors,[]);assert.deepEqual(alerts,[]);
console.log('PASS lab one visit (reception, live): walk-in + lab extras → one walk_in + server extras (no browser copy, no extra appointments); open visit today → «ضيف على الزيارة المفتوحة» (default) → multi-pick on it, «لأ، حجز جديد» hides; board card shows the lines / added / refused reason.');
process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
