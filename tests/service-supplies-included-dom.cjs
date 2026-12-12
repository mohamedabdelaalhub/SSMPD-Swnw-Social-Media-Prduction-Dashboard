// ci:fast
// «خدمة شاملة / غير شاملة الأدوية والمستلزمات» (owner 2026-12-06; mig 20261206650000): assets/js/reception/reception-supplies-mode.js +
// the finance inbox case (today/today-review-inbox.js, source 'supplies_mode'). Rule 9: each button pressed by the role that uses it —
// RECEPTION asks «شاملة» in the execute window; the ACCOUNTANT switches a service in «الأدوية والمستلزمات (شاملة / غير شاملة)»;
// the FINANCIAL MANAGER approves / rejects in «للمراجعة النهاردة». Rule 10: ✕ / رجوع. Rule 12: the service list has type-to-search.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const read=f=>fs.readFileSync(path.join(__dirname,'..','assets','js',f),'utf8');const tick=ms=>new Promise(r=>setTimeout(r,ms||40));
const WS='11111111-1111-4111-8111-111111111111',O='00000000-0000-4000-8000-0000000000a1';
(async()=>{
 // ---------- reception: the execute window ----------
 {const dom=new JSDOM('<!doctype html><html><body><div data-rx-modal><form><p>السعر المحفوظ 600</p><div data-rx-lines></div><footer><button type="submit">نفّذت</button></footer></form></div></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://t.invalid/'});
  const w=dom.window,d=w.document,calls=[],toasts=[];let st={order_id:O,order_status:'ordered',service_included:false,request:null,can_request:true};
  w.SSMPDAuth={currentAdmin:{id:'r1',role:'reception'}};w.SSMPDToast={show:m=>toasts.push(m)};
  w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a))]);if(a.p_action==='order')return Promise.resolve({data:JSON.parse(JSON.stringify(st))});
    if(a.p_action==='request'){st={...st,request:{id:'q1',status:'pending',reason:a.p_payload.reason,mine:true}};return Promise.resolve({data:{id:'q1',status:'pending'}});}return Promise.resolve({data:{}});}}};
  w.eval(read('reception/reception-supplies-mode.js'));const root=d.querySelector('[data-rx-modal]');
  w.SSMPDSuppliesMode.attach(root,{workspace:WS,data:{workspace:{mode:'trial'}}},{id:O});assert.equal(root.querySelector('[data-sm-box]'),null,'trial: nothing');
  await w.SSMPDSuppliesMode.attach(root,{workspace:WS,data:{workspace:{mode:'live'}}},{id:O});await tick();
  const box=root.querySelector('[data-sm-box]');assert.ok(box);assert.equal(box.previousElementSibling.tagName,'P','under the saved price');
  assert.equal(box.querySelector('[data-sm-mode]').textContent,'غير شاملة — الأدوية والمستلزمات بسعر البيع');
  box.querySelector('[data-sm-ask]').click();assert.ok(box.querySelector('[data-sm-form]'));
  box.querySelector('[data-sm-cancel]').click();assert.equal(box.querySelector('[data-sm-form]'),null,'رجوع');
  box.querySelector('[data-sm-ask]').click();box.querySelector('[data-sm-send]').click();assert.match(box.querySelector('[data-sm-err]').textContent,/٣ حروف/);
  box.querySelector('textarea').value='لايحة عقد شركة تجربة';box.querySelector('[data-sm-send]').click();await tick(80);
  const req=calls.find(c=>c[1].p_action==='request');assert.deepEqual(req[1],{p_workspace:WS,p_action:'request',p_payload:{order_id:O,reason:'لايحة عقد شركة تجربة'}});
  assert.equal(box.querySelector('[data-sm-mode]').getAttribute('data-sm-mode'),'pending');assert.match(box.textContent,/لحد ما يوافق، الخدمة بتتحاسب «غير شاملة»/);assert.equal(box.querySelector('[data-sm-ask]'),null);
  assert.match(toasts.join(' '),/اتبعت طلب «شاملة»/);
  // approved / service-level states
  st={...st,request:{id:'q1',status:'approved'}};const r2=d.createElement('div');r2.innerHTML='<form><p>x</p></form>';d.body.appendChild(r2);await w.SSMPDSuppliesMode.attach(r2,{workspace:WS,data:{workspace:{mode:'live'}}},{id:O});await tick();
  assert.equal(r2.querySelector('[data-sm-mode]').textContent,'شاملة — موافقة المدير المالي ✓');
  st={...st,service_included:true,request:null};const r3=d.createElement('div');r3.innerHTML='<form><p>x</p></form>';d.body.appendChild(r3);await w.SSMPDSuppliesMode.attach(r3,{workspace:WS,data:{workspace:{mode:'live'}}},{id:O});await tick();
  assert.equal(r3.querySelector('[data-sm-mode]').textContent,'شاملة الأدوية والمستلزمات');assert.equal(r3.querySelector('[data-sm-ask]'),null);
  st={...st,service_included:false,text_included:true,price_text:'جلسة نضارة (شامل المستلزمات)',can_request:false};const r4=d.createElement('div');r4.innerHTML='<form><p>x</p></form>';d.body.appendChild(r4);await w.SSMPDSuppliesMode.attach(r4,{workspace:WS,data:{workspace:{mode:'live'}}},{id:O});await tick();
  assert.equal(r4.querySelector('[data-sm-mode]').textContent,'شاملة الأدوية والمستلزمات (من نص قايمة الأسعار)');assert.match(r4.textContent,/جلسة نضارة \(شامل المستلزمات\)/);assert.equal(r4.querySelector('[data-sm-ask]'),null);}
 // ---------- accountant: the accounts window ----------
 {const dom=new JSDOM('<!doctype html><html><body><div class="acc-tools"><button class="btn btn-primary" id="acc-add-service">+ إضافة خدمة</button></div></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://t.invalid/'});
  const w=dom.window,d=w.document,calls=[];let rows=[{id:'s1',name:'جلسة هيدرافيشال',department:'جلدية',included:false,supplies:3},{id:'s2',name:'جلسة علاج طبيعي',department:'علاج طبيعي',included:true,supplies:1},{id:'s3',name:'اختبار حساسية',department:'جلدية',included:false,by_text:true,supplies:0}];
  w.SSMPDAuth={currentAdmin:{id:'a1',role:'accountant'}};
  w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a))]);if(a.p_action==='services')return Promise.resolve({data:{rows:JSON.parse(JSON.stringify(rows)),can_set:true,counts:{included:rows.filter(r=>r.included||r.by_text).length,not_included:rows.filter(r=>!(r.included||r.by_text)).length}}});
    if(a.p_action==='set'){rows=rows.map(r=>r.id===a.p_payload.service_id?{...r,included:a.p_payload.included}:r);return Promise.resolve({data:{ok:true}});}return Promise.resolve({data:{}});}}};
  w.eval(read('reception/reception-supplies-mode.js'));await tick();
  const open=d.querySelector('[data-sm-open]');assert.ok(open,'button next to «+ إضافة خدمة»');assert.equal(open.previousElementSibling.id,'acc-add-service');
  open.click();await tick();const m=d.querySelector('[data-sm-accounts]');assert.ok(m);
  assert.match(m.textContent,/شاملة: 2/);assert.match(m.textContent,/غير شاملة: 1/);
  const q=m.querySelector('[data-sm-q]');q.value='هيدرا';q.dispatchEvent(new w.Event('input'));assert.equal(m.querySelectorAll('[data-sm-svc]').length,1,'type-to-search');
  m.querySelector('[data-sm-toggle="s1"]').click();await tick(80);
  assert.deepEqual(calls.find(c=>c[1].p_action==='set')[1],{p_workspace:null,p_action:'set',p_payload:{service_id:'s1',included:true}});
  q.value='';q.dispatchEvent(new w.Event('input'));assert.match(m.querySelector('[data-sm-svc="s1"]').textContent,/شاملة/);assert.match(m.textContent,/شاملة: 3/);
  assert.equal(m.querySelector('[data-sm-svc="s3"] [data-sm-state]').textContent,'شاملة (من نص قايمة سونو)');assert.equal(m.querySelector('[data-sm-toggle="s3"]'),null,'text decides: no manual button');
  m.querySelector('[data-sm-close]').click();assert.equal(d.querySelector('[data-sm-accounts]'),null,'✕');
  open.click();await tick();d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(d.querySelector('[data-sm-accounts]'),null,'Esc');
  // read only for others
  w.SSMPDDb.client.rpc=(n,a)=>Promise.resolve({data:{rows:JSON.parse(JSON.stringify(rows)),can_set:false,counts:{}}});open.click();await tick();
  assert.equal(d.querySelectorAll('[data-sm-toggle]').length,0);assert.match(d.querySelector('[data-sm-accounts]').textContent,/التعليم للحسابات بس/);d.querySelector('[data-sm-close]').click();}
 // ---------- financial manager: the inbox ----------
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];const item=id=>({source:'supplies_mode',id,kind:'supplies_mode',workspace_id:WS,amount:600,visit_no:512,patient:'مريض تجريبي',doctor:'د. تجربة',service:'جلسة هيدرافيشال',
   reason:'لايحة عقد شركة تجربة',by:'مازن',at:new Date().toISOString(),mine:false,rpc:'clinic_reception_supplies_mode'});
 let cur={visible:true,can_review:true,treasury:null,shifts:[],open_shifts:[],handovers:[],requests:[item('m1'),item('m2')],counts:{requests:2,total:2}};
 w.SSMPDAuth={currentAdmin:{id:'fm',role:'financial_manager'}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:cur,error:null});return Promise.resolve({data:{status:'approved'},error:null});}}};
 w.eval(read('today/today-review-inbox.js'));await tick(80);const D=w.document;
 const grp=D.querySelector('[data-tri-grp="requests"]');if(grp&&grp.getAttribute('aria-expanded')!=='true')grp.click();
 const card=D.querySelector('[data-tri-item="supplies_mode:m1"]');assert(card,'listed in the inbox');assert.match(card.textContent,/«شاملة الأدوية والمستلزمات»: جلسة هيدرافيشال/);
 D.querySelector('[data-tri-key="supplies_mode:m1"][data-tri-do="approve"]').click();
 const mod=D.querySelector('.tri-modal');assert.match(mod.textContent,/للزيارة دي بس تتحاسب «شاملة»/);
 let f=mod.querySelector('form');f.elements.note.value='مطابق للايحة';cur={...cur,requests:[item('m2')]};f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick(80);
 let call=calls.find(c=>c[0]==='clinic_reception_supplies_mode');assert.deepEqual(call[1],{p_workspace:WS,p_action:'approve',p_payload:{id:'m1',note:'مطابق للايحة'}});
 D.querySelector('[data-tri-key="supplies_mode:m2"][data-tri-do="reject"]').click();f=D.querySelector('.tri-modal form');f.elements.note.value='اللايحة مش شاملة';cur={...cur,requests:[]};
 f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick(80);
 call=calls.filter(c=>c[0]==='clinic_reception_supplies_mode').at(-1);assert.deepEqual(call[1],{p_workspace:WS,p_action:'reject',p_payload:{id:'m2',note:'اللايحة مش شاملة'}});
 console.log('PASS service supplies included DOM: reception asks «شاملة» in the execute window (live only, reason required, رجوع, pending/approved/service states); accountant switches services (type-to-search, ✕ / Esc, read-only for others); financial manager approves / rejects in the inbox.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
