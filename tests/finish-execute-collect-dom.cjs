// ci:fast
// «✓ نفّذ وحصّل» (owner 2026-12-05 «يطلعله زرار تنفيذ الخدمة في نفس التنبيه … يرجعه مباشرة للتحصيل في خطوة واحدة») — rules 9 / 10 / 11,
// as the RECEPTION role on the LIVE board (today-operations + v2, the board the live page loads), with the real reception windows
// (reception-services «تنفيذ» / «حصّل», reception-execute-all «✓ تنفيذ الكل», reception-owed «تحصيل الفرق»):
//  1) one service waiting → «فيه (1) خدمة لسه ماتنفّذتش: …» with «✓ نفّذ وحصّل» (focused), «رجوع», «اقفل من غير تنفيذ», ✕;
//     «رجوع» / ✕ / Esc → nothing sent; «✓ نفّذ وحصّل» → the SAME «تنفيذ» window (doctor + the only store prefilled) → execute →
//     visit_complete (no extra confirmation) → the «حصّل» window opens by itself («تحصيل الفرق»).
//  2) a package session not deducted yet → the same window + the package line → execute → close → nothing due → «تم».
//  3) two services waiting → «✓ نفّذ وحصّل» → «✓ تنفيذ الكل» → execute_many → close.
//  4) «اقفل من غير تنفيذ» → one reason → order_cancel for each waiting service → close. Closing that window → nothing.
//  5) the #1166 «مفيش ولا خدمة» warning stays as it is.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const wait=(ms=20)=>new Promise(r=>setTimeout(r,ms));
function realModal(w){const src=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'),i=src.indexOf('function modal(title,body,save,onSaved,opts)'),j=src.indexOf('return root;}',i)+'return root;}'.length;
 w.eval('var host=null;function load(){} function friendly(e){return e;} function esc(v){return String(v==null?"":v).replace(/[&<>"\']/g,function(c){return {"&":"&amp;","<":"&lt;",">":"&gt;","\\"":"&quot;","\'":"&#39;"}[c];});}'+src.slice(i,j)+';window.__modal=modal;');return w.__modal;}
(async()=>{
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const ap=(id,q,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:'مريض تجريبي '+id,file_no:'F'+id,phone:'',provider_id:'d1',provider_name:'د. تجربة',department:'جلدية',service_name:'كشف',starts_at:new Date().toISOString(),queue_status:q,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_paid:0,patient_payable_total:0,due_invoices:[]},extra||{});
 const model={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:['6','7','9','10','11'].map(i=>ap(i,'in_service',{visit_id:'v'+i}))};
 const ord=(id,visit,name,extra)=>Object.assign({id,visit_id:visit,status:'ordered',price:300,quantity:1,discount:0,provider_id:'d1',service_id:'s-'+id,entitlement_id:null,snapshot:{name,department:'جلدية',minutes:15,bom:[]}},extra||{});
 const orders=[ord('o6','v6','ليزر وش'),ord('o7','v7','جلسة ليزر من الباكيدج',{entitlement_id:'e7',price:0}),ord('o9a','v9','حقنة'),ord('o9b','v9','رسم قلب'),ord('o10a','v10','ليزر إبط'),ord('o10b','v10','ليزر رجل'),ord('o11','v11','كشف',{status:'cancelled'})];
 const data={workspace:{mode:'live',id:'ws-live'},patients:['6','7','9','10','11'].map(i=>({id:'p'+i,name:'مريض تجريبي '+i,file_no:'F'+i})),visits:['6','7','9','10','11'].map(i=>({id:'v'+i,appointment_id:i,patient_id:'p'+i,visit_no:'V'+i,status:'open'})),
  appointments:['6','7','9','10','11'].map(i=>({id:i,patient_id:'p'+i,provider_id:'d1',status:'arrived'})),orders,providers:[{id:'d1',name:'د. تجربة',department:'جلدية'}],locations:[{id:'L1',name:'مخزن العيادة'}],devices:[],items:[],device_uses:[],
  invoices:[{id:'inv6',visit_id:'v6',patient_id:'p6',amount:300,due:300,paid:0,status:'open'}],packages:[],templates:[],services:[]};
 const dom=new JSDOM('<main id="host"></main>',{url:'https://board.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,calls=[],cmds=[],toasts=[],errors=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.alert=m=>errors.push('alert '+m);
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0,canSeeTab:()=>true};w.SSMPDToast={show:(m,k)=>toasts.push([m,k||'success'])};
 const due={v6:{visit_id:'v6',patient_id:'p6',patient_name:'مريض تجريبي 6',due:300,invoice_ids:['inv6']}};
 w.SSMPDDb={client:{rpc:async(name,args)=>{calls.push([name,JSON.parse(JSON.stringify(args||{}))]);
  if(name==='clinic_reception_journey_hub_snapshot')return {data:JSON.parse(JSON.stringify(model)),error:null};
  if(name==='clinic_reception_journey_prepare_finish'){const v='v'+args.p_appointment,open=orders.filter(o=>o.visit_id===v&&o.status==='ordered');return {data:open.length?{ready:false,auto_executed:false,open_orders:open.map(o=>({id:o.id,name:o.snapshot.name,department:'جلدية'}))}:{ready:true,auto_executed:false},error:null};}
  if(name==='clinic_reception_finish_check')return {data:{visit_id:args.p_payload.visit_id||'v'+args.p_payload.appointment_id,missing:[],total:0},error:null};
  if(name==='clinic_reception_visit_supplies'&&args.p_action==='list'){const v=args.p_payload.visit_id;return {data:{visit:{id:v,status:'open'},missing:[],orders:orders.filter(o=>o.visit_id===v&&o.status!=='cancelled').map(o=>({id:o.id,name:o.snapshot.name,status:o.status,lines:[]})),items:[],locations:[]},error:null};}
  if(name==='clinic_reception_journey_command')return {data:{ok:true},error:null};
  if(name==='clinic_reception_owed'&&args.p_action==='visit_due'){const v='v'+args.p_payload.appointment_id;return {data:due[v]||{visit_id:v,due:0,invoice_ids:[]},error:null};}
  if(name==='clinic_reception_owed')return {data:{rows:[]},error:null};
  if(name==='clinic_reception_execute_all_info')return {data:{can_execute:true,pulse_codes:[]},error:null};
  return {data:null,error:{message:'unexpected '+name}};}}};
 for(const f of ['reception/reception-look','reception/reception-services','today/today-operations','today/today-operations-unified','today/today-operations-v2','reception/reception-empty-visit','reception/reception-visit-supplies','reception/reception-execute-all','reception/reception-owed'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const modal=realModal(w),host=w.document.querySelector('#host');
 const field=(n,l,t,v,x)=>'<label>'+l+'<input name="'+n+'" type="'+(t||'text')+'" value="'+(v||'')+'" '+(x||'')+'></label>';
 const select=(n,l,opts,v)=>'<label>'+l+'<select name="'+n+'"><option value="">اختر</option>'+(opts||[]).map(o=>'<option value="'+o[0]+'"'+(o[0]===v?' selected':'')+'>'+o[1]+'</option>').join('')+'</select></label>';
 const command=(a,p)=>{cmds.push([a,JSON.parse(JSON.stringify(p))]);if(a==='execute'){orders.find(o=>o.id===p.id).status='completed';}if(a==='execute_many'){(p.orders||[]).map(x=>x.id).forEach(id=>{const o=orders.find(x=>x.id===id);if(o)o.status='completed';});}if(a==='order_cancel'){orders.find(o=>o.id===p.id).status='cancelled';}return Promise.resolve({ok:true});};
 const ctx={host,workspace:'ws-live',data,modal,field,select,esc:s=>String(s==null?'':s),money:n=>Number(n).toFixed(2),btn:(a,id,l)=>'<button data-rx-action="'+a+'" data-id="'+id+'">'+l+'</button>',lookup:(k,id)=>{const r=(data[k]||[]).find(x=>x.id===id);return r?(r.name||r.visit_no||''):'';},command,load:()=>{}};
 host.innerHTML=w.SSMPDReceptionModules.panel('journey',ctx);
 const q=s=>host.querySelector(s),D=s=>w.document.querySelector(s);for(let n=0;n<200&&!q('.journey-board');n++)await wait(10);assert(q('.journey-board'),'board');
 const W=()=>D('[data-empty-visit]'),M=()=>D('.rx-modal'),jc=()=>calls.filter(c=>c[0]==='clinic_reception_journey_command');
 const until=async(f,what)=>{for(let n=0;n<150;n++){if(f())return;await wait(20);}throw Error('timeout '+what+': '+w.document.body.textContent.slice(-400));};
 const finish=async id=>{q('[data-journey-action="visit_complete"][data-id="'+id+'"]').click();await until(()=>W(),'warning '+id);};
 const submit=async()=>{const f=M().querySelector('form');f.requestSubmit?f.requestSubmit():f.dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await wait(60);};
 // 1) one service waiting
 await finish('6');
 assert.equal(W().getAttribute('data-empty-visit'),'open');assert.equal(W().querySelector('[data-emv-msg]').textContent,'فيه (1) خدمة لسه ماتنفّذتش: ليزر وش');
 assert.equal(W().querySelector('[data-emv-exec]').textContent,'✓ نفّذ وحصّل');assert.equal(W().querySelector('[data-emv-back]').textContent,'رجوع');assert.equal(W().querySelector('[data-emv-skip]').textContent,'اقفل من غير تنفيذ');
 assert(W().querySelector('[data-emv-x]'),'✕ (rule 10)');assert.equal(w.document.activeElement,W().querySelector('[data-emv-exec]'),'«✓ نفّذ وحصّل» is the main button');assert.equal(W().querySelector('[data-emv-pkg]'),null);
 assert.equal(M(),null,'the old «لا يمكن إنهاء الزيارة الآن» window does not open on the live board');
 W().querySelector('[data-emv-back]').click();await wait(40);assert.equal(W(),null);assert.equal(M(),null);
 await finish('6');W().querySelector('[data-emv-x]').click();await wait(40);assert.equal(M(),null);
 await finish('6');w.document.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));await wait(40);assert.equal(W(),null);assert.equal(M(),null);
 assert.equal(cmds.length+jc().length,0,'nothing sent');
 await finish('6');W().querySelector('[data-emv-exec]').click();await until(()=>M()&&/تنفيذ ليزر وش/.test(M().textContent),'execute window');
 await wait(200);assert.equal(M().querySelector('select[name="location_id"]').value,'L1','the only store is prefilled');
 await submit();await until(()=>jc().length===1,'visit_complete');
 assert.equal(cmds[0][0],'execute');assert.equal(cmds[0][1].id,'o6');assert.equal(cmds[0][1].location_id,'L1');
 assert.equal(jc()[0][1].p_action,'visit_complete');assert.equal(jc()[0][1].p_payload.appointment_id,'6');assert.equal(jc()[0][1].p_payload.missing_ack,undefined);
 await until(()=>M()&&M().querySelector('[data-ow-diff]'),'collect window');
 assert.match(M().querySelector('#rx-title').textContent,/تحصيل الفرق/);assert(M().querySelector('[name="amount"]'),'the «حصّل» form');
 M().querySelector('.modal-close').click();await wait(40);
 // 2) a package session
 await finish('7');assert.equal(W().querySelector('[data-emv-msg]').textContent,'فيه (1) خدمة لسه ماتنفّذتش: جلسة ليزر من الباكيدج');assert(W().querySelector('[data-emv-pkg]'),'package line');
 W().querySelector('[data-emv-exec]').click();await until(()=>M()&&/تنفيذ جلسة ليزر من الباكيدج/.test(M().textContent),'execute window 7');await wait(200);await submit();
 await until(()=>jc().length===2,'visit_complete 7');assert.equal(jc()[1][1].p_payload.appointment_id,'7');
 await until(()=>toasts.some(t=>t[0]==='تم — الزيارة اتقفلت'),'«تم»');assert.equal(M(),null,'nothing to collect');
 // 3) two services → «✓ تنفيذ الكل»
 await finish('10');assert.equal(W().querySelector('[data-emv-msg]').textContent,'فيه (2) خدمة لسه ماتنفّذتش: ليزر إبط، ليزر رجل');
 W().querySelector('[data-emv-exec]').click();await until(()=>M()&&M().querySelector('[data-xall-doc],[data-xall-split]'),'execute-all window');await wait(200);
 assert.equal(M().querySelector('select[name="location_id"]').value,'L1');await submit();
 await until(()=>cmds.some(c=>c[0]==='execute_many'),'execute_many');
 assert.deepEqual(cmds.find(c=>c[0]==='execute_many')[1].orders.map(o=>o.id),['o10a','o10b']);
 await until(()=>jc().length===3,'visit_complete 10');assert.equal(jc()[2][1].p_payload.appointment_id,'10');
 for(let n=0;n<20&&M();n++){const x=M().querySelector('.modal-close');if(x)x.click();await wait(30);}
 // 4) «اقفل من غير تنفيذ»
 await finish('9');W().querySelector('[data-emv-skip]').click();await until(()=>M()&&/اقفل من غير تنفيذ/.test(M().textContent),'cancel window');
 assert.match(M().querySelector('[data-emv-cancel-msg]').textContent,/حقنة، رسم قلب/);M().querySelector('[data-rx-cancel]').click();await wait(400);
 assert.equal(cmds.filter(c=>c[0]==='order_cancel').length,0,'closing the window cancels nothing');assert.equal(jc().length,3);
 await finish('9');W().querySelector('[data-emv-skip]').click();await until(()=>M()&&/اقفل من غير تنفيذ/.test(M().textContent),'cancel window 2');
 M().querySelector('[name="reason"]').value='المريض مشي';await submit();
 await until(()=>jc().length===4,'visit_complete 9');
 assert.deepEqual(cmds.filter(c=>c[0]==='order_cancel').map(c=>[c[1].id,c[1].reason]),[['o9a','المريض مشي'],['o9b','المريض مشي']]);assert.equal(jc()[3][1].p_payload.appointment_id,'9');
 for(let n=0;n<20&&M();n++){const x=M().querySelector('.modal-close');if(x)x.click();await wait(30);}
 // 5) #1166 stays: nothing left at all → «مفيش ولا خدمة»
 await finish('11');assert.equal(W().getAttribute('data-empty-visit'),'empty');W().querySelector('[data-emv-back]').click();await wait(30);
 assert.deepEqual(errors,[]);
 console.log('PASS «✓ نفّذ وحصّل» (reception, live board): waiting service → 3 buttons + ✕ (رجوع/✕/Esc send nothing) → «تنفيذ» window (store prefilled) → execute → visit_complete → «تحصيل الفرق» opens; package session → execute → close → «تم»; 2 services → «✓ تنفيذ الكل» → execute_many → close; «اقفل من غير تنفيذ» → reason → order_cancel ×2 → close (closing the window cancels nothing); «مفيش ولا خدمة» unchanged.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
