// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — wider audience (mig 20261220040000, owner 2026-12-20): a storekeeper / HR officer / direct
// manager has no finance role, so the page asks the server ONCE per sign-in; when it answers {visible, narrow} the orange inbox appears with only
// those rows and their buttons work (each existing RPC, same payload); when it answers visible:false nothing appears and nothing is polled again;
// a finance role behaves as before; the read waits for the sign-in; ✕ closes the decision window (rule 10); English digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
const b={at:now(),by:'الطالب',mine:false,approve_blocked:null,note_required:true,amount:null};
const NARROW={visible:true,narrow:true,can_review:false,shifts:[],open_shifts:[],handovers:[],requests:[
  {...b,source:'inv_supply',kind:'supply',id:'s1',store:'فرع 1 / مخزن التمريض',items:'جوانتي × 2 علبة',reason:'نقص في الوردية'},
  {...b,source:'hr_overtime',kind:'overtime',id:'o1',person:'موظف تجريبي',day:'2026-12-19',minutes:90,reason:'ضغط شغل'}],counts:{requests:2,total:2}};
const NONE={visible:false,requests:[],shifts:[],handovers:[],open_shifts:[],counts:{total:0}};
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data,signedIn=true){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];
 w.SSMPDAuth={currentAdmin:signedIn?{id:'a1',role}:null};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:data,error:null});return Promise.resolve({data:null,error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls};
}
async function submit(t,note){const f=t.d.querySelector('.tri-modal form');if(f.elements.note)f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();}
const item=(t,k)=>t.d.querySelector('[data-tri-item="'+k+'"]');
const reads=t=>t.calls.filter(c=>c[0]==='clinic_review_inbox').length;
const last=(t,n)=>t.calls.filter(c=>c[0]===n).pop();
(async()=>{
 // 1) a storekeeper / HR / direct manager (page_manager role) — the server says narrow → the inbox shows their rows only
 let t=await run('page_manager',NARROW);
 assert.equal(t.w.SSMPDReviewInbox.eligible(),true,'eligible once the server says narrow');
 assert.equal(t.w.SSMPDReviewInbox.requests().length,2,'orange bar gets the 2 rows');
 assert(item(t,'inv_supply:s1')&&item(t,'hr_overtime:o1'),'both rows listed');
 assert(!item(t,'inv_supply:s1').querySelector('.tri-amt'),'hidden inventory money → no «0»');
 assert(!/[٠-٩]/.test(t.d.querySelector('[data-tri-grp-sec="requests"]').textContent),'English digits');
 item(t,'inv_supply:s1').querySelector('[data-tri-do="reject"]').click();await submit(t,'غير مطلوب');
 assert.deepEqual(last(t,'inventory_supply_process')[1],{p_id:'s1',p_action:'reject',p_note:'غير مطلوب'});
 t=await run('page_manager',NARROW);item(t,'inv_supply:s1').querySelector('[data-tri-do="approve"]').click();await submit(t,'تمام');
 assert.deepEqual(last(t,'inventory_supply_process')[1],{p_id:'s1',p_action:'dispatch',p_note:''});
 t=await run('page_manager',NARROW);item(t,'hr_overtime:o1').querySelector('[data-tri-do="approve"]').click();await submit(t,'موافق');
 assert.equal(last(t,'hr_overtime')[1].p_action,'review');assert.equal(last(t,'hr_overtime')[1].p_payload.id,'o1');assert.equal(last(t,'hr_overtime')[1].p_payload.approve,true);
 t=await run('page_manager',NARROW);item(t,'hr_overtime:o1').querySelector('[data-tri-do="reject"]').click();
 assert(t.d.querySelector('.tri-modal'),'decision window');t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 // 2) nobody (the server says not visible) — one read, nothing shown, no polling afterwards
 t=await run('page_manager',NONE);
 assert.equal(t.w.SSMPDReviewInbox.eligible(),false);assert(!t.d.querySelector('[data-tri-item]'),'nothing shown');
 await t.w.SSMPDReviewInbox.load(true);await t.w.SSMPDReviewInbox.load(true);t.d.body.appendChild(t.d.createElement('div'));await tick();
 assert.equal(reads(t),1,'asked the server once only');
 // 3) the read waits for the sign-in
 t=await run('page_manager',NARROW,false);assert.equal(reads(t),0,'no read before sign-in');
 t.w.SSMPDAuth.currentAdmin={id:'a2',role:'page_manager'};await t.w.SSMPDReviewInbox.load(true);await tick();
 assert.equal(reads(t),1);assert.equal(t.w.SSMPDReviewInbox.eligible(),true,'after sign-in');
 // 4) a finance role: as before (eligible by role, reads normally)
 t=await run('financial_manager',{...NARROW,narrow:undefined,can_review:true,requests:[{...NARROW.requests[0],amount:120}]});assert.equal(t.w.SSMPDReviewInbox.eligible(),true);
 assert.equal(item(t,'inv_supply:s1').querySelector('.tri-amt').textContent.trim(),'120','money shown when the server sends it');
 console.log('PASS inbox audience 6: narrow inbox for storekeeper / HR / direct manager (rows + buttons to the existing RPCs), one read for others, waits for sign-in, finance unchanged, ✕, digits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
