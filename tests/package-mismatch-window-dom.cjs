// ci:fast
// «اخصم جلسة» when the order isn't a package line (owner 2026-12-05 «توضيح للموظف وتوجيه للإجراء السليم بشكل مباشر»; was the alert
// «المريض مالوش جلسات باكج للخدمات دي»). assets/js/reception/reception-legacy-package.js, RECEPTION role, LIVE workspace, real modal:
//  1) same service (same code / name) sold at an older price → «الجلسة دي مش بتتخصم من الباكج كده» says why + what to do;
//     «احجز الجلسة من الباكج» opens «حجز / تسجيل» for the patient with the package chosen; ✕ closes; no alert;
//  2) a service that is not in the patient's packages → «الخدمة دي مش في باكج المريض — هتتحصّل عادي» + «تمام».
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const wait=(ms=30)=>new Promise(r=>setTimeout(r,ms));
function realModal(w){const src=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'),i=src.indexOf('function modal(title,body,save,onSaved,opts)'),j=src.indexOf('return root;}',i)+'return root;}'.length;
 w.eval('var host=null;function load(){} function friendly(e){return e;} function esc(v){return String(v==null?"":v).replace(/[&<>"\']/g,function(c){return {"&":"&amp;","<":"&lt;",">":"&gt;","\\"":"&quot;","\'":"&#39;"}[c];});}'+src.slice(i,j)+';window.__modal=modal;');return w.__modal;}
(async()=>{
 const dom=new JSDOM('<main></main>',{url:'https://rx.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,d=w.document,errors=[],alerts=[],booked=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.alert=m=>alerts.push(m);
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>true,canSeeTab:()=>true};w.SSMPDToast={show:()=>{}};
 let sessions=[];
 w.SSMPDDb={client:{rpc:async(n,a)=>n==='clinic_reception_legacy_packages'?{data:{sessions},error:null}:{data:null,error:{message:'unexpected '+n}}}};
 w.eval(fs.readFileSync('assets/js/reception/reception-legacy-package.js','utf8'));
 const modal=realModal(w),M=()=>d.querySelector('.rx-modal');
 const data={workspace:{mode:'live'},appointments:[{id:'ap1',patient_id:'pt',status:'arrived'}],visits:[{id:'v1',appointment_id:'ap1',patient_id:'pt',status:'open'}],
  orders:[{id:'o1',visit_id:'v1',service_id:'svc-new',status:'ordered',price:500,quantity:1,discount:0,entitlement_id:null,snapshot:{name:'جلسة علاج طبيعي',code:'0001166'}}],
  services:[{id:'svc-new',code:'0001166',name:'جلسة علاج طبيعي',price:500}],packages:[{id:'pk1',patient_id:'pt',status:'active'}],invoices:[],discounts:[]};
 const c={workspace:'ws-live',data,modal,command:()=>Promise.resolve({}),book:(pid)=>{booked.push(pid);const m=d.createElement('div');m.className='modal-backdrop rx-modal';m.innerHTML='<form><select name="package_id"><option value="">خدمة منفردة</option><option value="pk1">باكج علاج طبيعي</option></select></form>';d.body.appendChild(m);}};
 // 1) the package was sold on the OLD version of the same service
 sessions=[{entitlement_id:'e3',package_id:'pk1',package:'باكج علاج طبيعي 6 جلسات (400 للجلسة)',service_id:'svc-old',service:'جلسة علاج طبيعي',visit_no:3,value:400,left:4,of:6}];
 await w.SSMPDLegacyPackage.openUse('ap1',c);await wait();
 assert.deepEqual(alerts,[],'no alert any more');
 assert.equal(M().querySelector('#rx-title').textContent,'الجلسة دي مش بتتخصم من الباكج كده');
 const why=M().querySelector('[data-rlp-why]').textContent;
 assert.match(why,/ليه مش بتتخصم\؟ الخدمة اللي على الزيارة «جلسة علاج طبيعي» \(500/);assert.match(why,/اتباع على سعر قديم \(قيمة الجلسة 400/);
 assert.match(why,/«إلغاء الطلب»/);assert.match(why,/فاضل في الباكج: 4 من 6/);
 assert.equal(M().querySelector('[type="submit"]').textContent,'احجز الجلسة من الباكج');assert.ok(M().querySelector('.modal-close'),'✕ (rule 10)');
 M().querySelector('.modal-close').click();await wait();assert.equal(M(),null,'✕ closes');assert.deepEqual(booked,[]);
 await w.SSMPDLegacyPackage.openUse('ap1',c);await wait();
 const f=M().querySelector('form');f.requestSubmit?f.requestSubmit():f.dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await wait(400);
 assert.deepEqual(booked,['pt'],'«حجز / تسجيل» opened for the patient');
 assert.equal(d.querySelector('.rx-modal [name="package_id"]').value,'pk1','the package is chosen');
 d.querySelectorAll('.rx-modal').forEach(x=>x.remove());
 // 2) nothing on the patient's packages
 sessions=[{entitlement_id:'e9',package_id:'pk1',package:'باكج ليزر',service_id:'svc-laser',service:'جلسة ليزر',left:2,of:6,value:300}];
 await w.SSMPDLegacyPackage.openUse('ap1',c);await wait();
 assert.equal(M().querySelector('#rx-title').textContent,'مش من الباكج');
 assert.match(M().querySelector('[data-rlp-why]').textContent,/الخدمة دي مش في باكج المريض — هتتحصّل عادي\.[\s\S]*الباكج فيه: جلسة ليزر/);
 assert.equal(M().querySelector('[type="submit"]').textContent,'تمام');
 const f2=M().querySelector('form');f2.requestSubmit?f2.requestSubmit():f2.dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await wait(100);assert.equal(M(),null,'«تمام» closes');
 // a real package line still opens the deduction window (unchanged)
 sessions=[{entitlement_id:'e4',package_id:'pk1',package:'باكج علاج طبيعي',service_id:'svc-new',service:'جلسة علاج طبيعي',left:4,of:6,value:400}];
 await w.SSMPDLegacyPackage.openUse('ap1',c);await wait();assert.equal(M().querySelector('#rx-title').textContent,'خصم من باكج المريض');
 // after 20261205480000 the list carries the code: the same code on an old version → the deduction window directly
 sessions=[{entitlement_id:'e5',package_id:'pk1',package:'باكج علاج طبيعي 6 جلسات (400 للجلسة)',service_id:'svc-old',code:'0001166',service:'جلسة علاج طبيعي',left:4,of:6,value:400}];
 d.querySelectorAll('.rx-modal').forEach(x=>x.remove());
 await w.SSMPDLegacyPackage.openUse('ap1',c);await wait();assert.equal(M().querySelector('#rx-title').textContent,'خصم من باكج المريض','same code → deduct');
 assert.deepEqual(errors,[]);assert.deepEqual(alerts,[]);
 console.log('PASS package mismatch window (reception, live): old-price package → why + «احجز الجلسة من الباكج» (booking opens, package chosen) + ✕; not in a package → «هتتحصّل عادي» + «تمام»; a real line → deduction window as before; no alert.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
