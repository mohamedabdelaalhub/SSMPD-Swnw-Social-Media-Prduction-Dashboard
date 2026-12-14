// ci:fast
// «طلب خدمة أثناء الزيارة» with the optional doctor (owner 2026-12-14 «حوّل لدكتور تاني», mig 20261214200000), real V3 modal
// (today-operations-service-request-v3.js), as reception on the LIVE today board:
//   • the modal has «الدكتور اللي هيعمل الخدمة (اختياري)» with «بيتحدد وقت التنفيذ» first;
//   • empty → only clinic_reception_journey_request_service (as before);
//   • a doctor → the request, then clinic_reception_command 'order_provider' on the returned order with that doctor;
//   • a server refusal of the move keeps the request and shows the reason; «نفس الدكتور» is silent.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
async function run(providerPick,moveError){
 const dom=new JSDOM('<!doctype html><body><div data-journey-root><button data-journey-action="request_service" data-id="ap1">طلب خدمة</button></div></body>',{runScripts:'outside-only'});
 const w=dom.window,d=w.document,tick=(n=30)=>new Promise(r=>setTimeout(r,n)),calls=[],toasts=[];
 const services=[{id:'s1',name:'تنظيف بشرة',code:'SK1',department:'تجميل',active:true},{id:'s2',name:'كشف جلدية',code:'DR1',department:'جلدية',active:true}];
 const providers=[{id:'p1',name:'د. تجميل',department:'تجميل',active:true},{id:'p2',name:'د. جلدية',department:'جلدية',active:true}];
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,a]);if(n==='clinic_reception_journey_request_service')return Promise.resolve({data:{order_id:'o9',event_id:'e1'},error:null});
  if(n==='clinic_reception_command'&&moveError)return Promise.resolve({data:null,error:{message:moveError}});return Promise.resolve({data:{ok:true},error:null});}}};
 w.SSMPDAuth={currentAdmin:{id:'rec',role:'reception'}};w.SSMPDToast={show:(m,k)=>toasts.push([m,k])};
 let saveFn=null,closed=false;const ctx={workspace:'ws1',data:{services,providers},modal:(title,body,save)=>{const m=d.createElement('div');m.className='rx-modal';m.innerHTML='<h3>'+title+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button><form>'+body+'<button type="submit">حفظ</button></form>';d.body.appendChild(m);m.querySelector('.modal-close').onclick=()=>{closed=true;m.remove();};saveFn=()=>save(Object.fromEntries(new w.FormData(m.querySelector('form'))));return m;}};
 w.SSMPDReceptionModules={panel:()=>''};
 for(const f of ['reception/service-select-search','today/today-operations-service-request-v3'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 await tick(300);w.SSMPDReceptionModules.panel('journey',ctx);
 d.querySelector('[data-journey-action="request_service"]').dispatchEvent(new w.MouseEvent('click',{bubbles:true,cancelable:true}));await tick(80);
 const m=d.querySelector('.rx-modal');assert(m,'modal opened');
 const doc=m.querySelector('select[name="provider_id"]');assert(doc,'doctor select');assert.match(doc.closest('label').textContent,/الدكتور اللي هيعمل الخدمة \(اختياري\)/);
 assert.equal(doc.options[0].value,'');assert.match(doc.options[0].textContent,/بيتحدد وقت التنفيذ/);assert.equal(doc.options.length,3);
 m.querySelector('select[name="service_id"]').value='s2';doc.value=providerPick||'';
 await saveFn();await tick(50);
 return {calls,toasts,closeOk:()=>{const m2=d.querySelector('.rx-modal');return m2;}};
}
(async()=>{
 let r=await run('');assert.deepEqual(r.calls.map(c=>c[0]),['clinic_reception_journey_request_service'],'no doctor → request only');
 r=await run('p2');assert.deepEqual(r.calls.map(c=>c[0]),['clinic_reception_journey_request_service','clinic_reception_command']);
 const mv=r.calls[1][1];assert.equal(mv.p_action,'order_provider');assert.equal(JSON.stringify(mv.p_payload),JSON.stringify({order_id:'o9',provider_id:'p2'}));assert.equal(mv.p_workspace,'ws1');assert(mv.p_token,'token');
 r=await run('p1','الدكتور ده مش بيعمل الخدمة دي');assert.equal(r.calls.length,2);assert(r.toasts.some(t=>/الخدمة اتطلبت، بس الدكتور ما اتغيّرش: الدكتور ده مش بيعمل/.test(t[0])&&t[1]==='error'),'refusal shown');
 r=await run('p2','ده نفس الدكتور');assert.equal(r.toasts.filter(t=>t[1]==='error').length,0,'same doctor is silent');
 console.log('PASS «طلب خدمة» + optional doctor (reception, live board, real V3 modal): «بيتحدد وقت التنفيذ» by default (request only), a chosen doctor → order_provider on the returned order, a refusal keeps the request and shows the reason');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
