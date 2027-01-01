// ci:fast
// Leave: the direct manager first, then HR (owner 2026-12-20 «الاتنين», mig 20261220080000).
// (1) «للمراجعة النهاردة»: the direct manager (page_manager, narrow inbox) gets «إجازة … — موافقة المدير المباشر — <employee>» with
//     period / days, approves / rejects with a reason → hr_leave_manager('approve' | 'reject', {id, note}); ✕ closes the window (rule 10);
//     the owner level sees HR's row flagged «لسه مستني موافقة المدير المباشر» and can still decide it (hr_command request_review).
// (2) HR screens (hr-navigation.js «الطلبات» and the employee file in workforce-prices.js): a leave waiting for the manager shows
//     «مستني موافقة المدير المباشر» and NO «مراجعة» button for HR (the server would refuse — rule 9); the owner level keeps «مراجعة»;
//     after the manager's approval the row says «وافق المدير المباشر — ينتظر الموارد البشرية» with «مراجعة». English digits. Sample data.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
const b={at:now(),by:'موظف تجريبي',mine:false,approve_blocked:null,note_required:true,amount:null};
const MGR={visible:true,narrow:true,can_review:false,shifts:[],open_shifts:[],handovers:[],requests:[
  {...b,source:'hr_leave_manager',kind:'annual',leave_type:'annual',id:'l1',person:'موظف تجريبي',department:'الاستقبال',from:'2027-01-10',to:'2027-01-12',units:3,reason:'سفر'}],counts:{requests:1,total:1}};
const OWN={visible:true,can_review:true,shifts:[],open_shifts:[],handovers:[],requests:[
  {...b,source:'hr_request',kind:'leave',leave_type:'annual',id:'l1',person:'موظف تجريبي',from:'2027-01-10',to:'2027-01-12',units:3,manager_waiting:true,rpc:'hr_command',action:'request_review'}],counts:{requests:1,total:1}};
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data,error:null});return Promise.resolve({data:{},error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls};
}
async function submit(t,note){const f=t.d.querySelector('.tri-modal form');if(f.elements.note)f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();}
const last=(t,n)=>t.calls.filter(c=>c[0]===n).pop();
(async()=>{
 // (1) the manager's row
 let t=await run('page_manager',MGR);const K='[data-tri-item="hr_leave_manager:l1"]';const el=t.d.querySelector(K);assert(el,'manager row listed');
 const tx=el.textContent.replace(/[\u2066\u2069]/g,'');assert.match(tx,/إجازة اعتيادية — موافقة المدير المباشر — موظف تجريبي/);assert.match(tx,/الاستقبال · 2027-01-10 ← 2027-01-12 · 3 يوم/);
 assert(!el.querySelector('.tri-amt'),'no amount');assert(!/[٠-٩]/.test(el.textContent),'English digits');
 el.querySelector('[data-tri-details]').click();assert.match(t.d.querySelector(K).textContent,/للموارد البشرية للاعتماد النهائي/);
 t.d.querySelector(K+' [data-tri-do="approve"]').click();assert(t.d.querySelector('.tri-modal'));t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 t.d.querySelector(K+' [data-tri-do="approve"]').click();await submit(t,'الوردية متغطية');
 assert.deepEqual(last(t,'hr_leave_manager')[1],{p_action:'approve',p:{id:'l1',note:'الوردية متغطية'}});
 t=await run('page_manager',MGR);t.d.querySelector(K+' [data-tri-do="reject"]').click();await submit(t,'مفيش تغطية');
 assert.deepEqual(last(t,'hr_leave_manager')[1],{p_action:'reject',p:{id:'l1',note:'مفيش تغطية'}});
 // the owner level: HR's row flagged, still decidable
 t=await run('super_admin',OWN);const o=t.d.querySelector('[data-tri-item="hr_request:l1"]');assert.match(o.textContent,/لسه مستني موافقة المدير المباشر/);
 o.querySelector('[data-tri-do="approve"]').click();await submit(t,'اعتماد استثنائي');
 assert.deepEqual(last(t,'hr_command')[1],{p_action:'request_review',p_payload:{id:'l1',decision:'approved',review_note:'اعتماد استثنائي'}});
 // (2) HR screens — the rendering branches, exercised on the real source text
 for(const f of ['assets/js/hr/hr-navigation.js','assets/js/hr/workforce-prices.js']){
  const s=fs.readFileSync(f,'utf8');
  assert.match(s,/manager_status==='waiting'\?'مستني موافقة المدير المباشر'/,f+' waiting label');
  assert.match(s,/manager_status==='approved'\?'وافق المدير المباشر — ينتظر الموارد البشرية'/,f+' approved label');
  assert.match(s,/manager_status!=='waiting'\|\|data\.owner_level\)\?/,f+' «مراجعة» hidden while waiting (owner level keeps it)');}
 console.log('PASS leave manager step: manager row (title, period, days, approve / reject with reason → hr_leave_manager, ✕), owner level flagged + decides, HR screens hide «مراجعة» while the manager waits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
