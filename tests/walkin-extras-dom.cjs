// ci:fast
// «بدون ميعاد بكذا خدمة» (owner 2026-12-02 «موافق على بدون ميعاد بكذا خدمة»): reception (Mazen, live workspace). In «حجز موعد» with
// «حضور بدون ميعاد» the «+ إضافة خدمة» rows are accepted with no time; «حفظ» sends walk_in, then «سجّل حضوره دلوقتي؟» (✕ / «بعدين» /
// «تسجيل حضور»); «تسجيل حضور» opens the normal arrival window; after the arrival every extra is sent as order_add on the SAME visit;
// a refused line is shown with its reason and the rest go on; «بعدين» keeps them until «تسجيل حضور» from the card. Sample data.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{const d=new JSDOM('<main id="root"></main>',{url:'https://r.test/',runScripts:'outside-only'}),w=d.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
w.SSMPDAuth={currentAdmin:{id:'mazen',role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
const T=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());
const svc=(id,name)=>({id,code:id,name,department:'المعمل',price:100,minutes:10});
const snap={workspace:{id:'w',mode:'live'},can_manage:false,patients:[{id:'pt',file_no:'1',name:'منى',archive_patient_id:'arch-pt'}],services:[svc('cbc','صورة دم كاملة'),svc('lft','وظائف كبد'),svc('fbs','سكر صائم'),svc('kft','وظائف كلى')],
 providers:[{id:'lab',name:'أخصائي التحاليل',department:'المعمل'}],availability:[],appointments:[],visits:[],orders:[],packages:[],catalog_unavailable:[],consultation_scopes:{},provider_service_scopes:{}};
const cmds=[],alerts=[],toasts=[];let n=0;
w.SSMPDDb={receptionBootstrap:async()=>'w',receptionWorkspaces:async()=>[{id:'w',mode:'live'}],receptionSnapshot:async()=>JSON.parse(JSON.stringify(snap)),
 receptionCommand:async(ws,a,p)=>{cmds.push([a,JSON.parse(JSON.stringify(p))]);
  if(a==='walk_in'){const id='ap'+(++n);snap.appointments.push({id,patient_id:p.patient_id,provider_id:p.provider_id,service_id:p.service_id,status:'booked',starts_at:new Date().toISOString(),ends_at:new Date(Date.now()+6e5).toISOString()});return {id,walk_in:true};}
  if(a==='arrive'){const ap=snap.appointments.find(x=>x.id===p.id);ap.status='arrived';snap.visits.push({id:'v-'+p.id,appointment_id:p.id,patient_id:'pt',status:'open',visit_no:1});return {id:'v-'+p.id};}
  if(a==='order_add'){if(p.service_id==='kft'){const e=new Error('الخدمة دي متسجلة على نفس الزيارة');throw e;}return {id:'o-'+p.service_id};}
  return {id:'x'};},client:{rpc:async(n)=>n==='clinic_reception_appointment_extra_lines'?{data:null,error:{code:'PGRST202',message:'not deployed yet'}}:({data:{},error:null})}};/* 20261205450000 not live → the browser fallback this test covers */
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
// 1) extras accepted with walk-in: no time box, the note says «نفس الزيارة»
let rows=await book(['lft','fbs','kft']);await sleep(30);
assert.equal(rows.length,3);rows.forEach(r=>{assert.ok(r.querySelector('[data-x-time-box]').hidden,'no time for walk-in extras');assert.match(r.querySelector('[data-x-note]').textContent,/نفس الزيارة/);});
{const b=q('.rx-modal [data-rx-src-pick="walk_in"]');if(b&&!q('.rx-modal [name=source]').value)b.click();}/* owner 2026-12-02: booking source required */q('.rx-modal form').dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));
await wait(()=>q('.rx-modal [data-wx-ask]'));
const wk=cmds.find(c=>c[0]==='walk_in');assert.ok(wk,'walk_in sent (no refusal any more)');assert.equal(wk[1].service_id,'cbc');assert.equal(wk[1].provider_id,'lab');
assert.equal(cmds.filter(c=>c[0]==='book').length,0,'extras are NOT booked as separate appointments');
let ask=q('.rx-modal');assert.match(ask.textContent,/سجّل حضوره دلوقتي/);assert.match(ask.textContent,/وظائف كبد، سكر صائم، وظائف كلى/);assert.ok(ask.querySelector('.modal-close'),'✕');
assert.match(ask.querySelector('[data-rx-cancel]').textContent,/بعدين/);
// 2) «تسجيل حضور» → the normal arrival window → arrive → order_add ×3 on the SAME visit; the refused one is reported with its reason
ask.querySelector('[type=submit]').click();await wait(()=>q('.rx-modal [name="encounter_type"]'));
set('encounter_type','lab');q('.rx-modal [type=submit]').click();
await wait(()=>alerts.length&&toasts.some(t=>/اتضاف على نفس الزيارة/.test(t)));
const arr=cmds.find(c=>c[0]==='arrive');assert.equal(arr[1].id,'ap1');
const adds=cmds.filter(c=>c[0]==='order_add').map(c=>c[1]);
assert.deepEqual(adds,[{visit_id:'v-ap1',service_id:'lft',provider_id:'lab',quantity:1},{visit_id:'v-ap1',service_id:'fbs',provider_id:'lab',quantity:1},{visit_id:'v-ap1',service_id:'kft',provider_id:'lab',quantity:1}]);
assert.ok(toasts.some(t=>t==='اتضاف على نفس الزيارة: وظائف كبد، سكر صائم'));assert.match(alerts[0],/وظائف كلى: الخدمة دي متسجلة على نفس الزيارة/);
assert.equal(w.localStorage.getItem('ssmpd.walkinExtras'),'{}','nothing left waiting');
// 3) «بعدين»: kept until «تسجيل حضور» from the card; ✕ on the ask also keeps them
await sleep(100);rows=await book(['lft']);{const b=q('.rx-modal [data-rx-src-pick="walk_in"]');if(b&&!q('.rx-modal [name=source]').value)b.click();}/* owner 2026-12-02: booking source required */q('.rx-modal form').dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await wait(()=>q('.rx-modal [data-wx-ask]'));
q('.rx-modal [data-rx-cancel]').click();await sleep(30);assert.equal(q('.rx-modal'),null,'«بعدين» closes');
assert.deepEqual(Object.keys(JSON.parse(w.localStorage.getItem('ssmpd.walkinExtras'))),['ap2'],'kept on the booking');
const before=cmds.filter(c=>c[0]==='order_add').length;
await sleep(150);const sec=q('[data-rx-section="appointments"]');if(sec)sec.click();await sleep(150);
const open=q('[data-tl-open="ap2"]');if(open&&!q('[data-rx-action="arrive"][data-id="ap2"]'))open.click();await wait(()=>q('[data-rx-action="arrive"][data-id="ap2"]'));
q('[data-rx-action="arrive"][data-id="ap2"]').click();await wait(()=>q('.rx-modal [name="encounter_type"]'));set('encounter_type','lab');q('.rx-modal [type=submit]').click();
await wait(()=>cmds.filter(c=>c[0]==='order_add').length>before);
assert.deepEqual(cmds.filter(c=>c[0]==='order_add').slice(before).map(c=>c[1]),[{visit_id:'v-ap2',service_id:'lft',provider_id:'lab',quantity:1}]);
// 4) booked WITH a time: extras still need their time (unchanged)
await sleep(100);const src=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8');assert.match(src,/var extras=appointment\?\[\]:planExtras\(true\)/);
assert.deepEqual(errors,[]);console.log('PASS walk-in with several services (reception, live): extras accepted with no time, walk_in sent, «سجّل حضوره دلوقتي؟» (✕/بعدين/تسجيل حضور), arrival → order_add on the same visit, refused line with its reason, «بعدين» kept until arrival from the card.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
