// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — the queued reversal of in-centre nurse shares (mig 20261220060000): ONE row titled «عكس نسب
// تمريض داخل المركز», per nurse lines + amount, the owner's rule as the reason, the total; the finance reviewer (general manager / financial
// manager, not the requester) approves / rejects with a note → clinic_finance_nurse_share_fix('approve' | 'reject', {note}); the requester's
// own row has no buttons; paid out meanwhile → «رفض» only with the reason; ✕ closes the dialog (rule 10); English digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const RULE='قرار المالك: «خدمات التمريض داخل المركز مش عليها نسب، النسب علي الخدمات المنزلية فقط»';
const row=o=>({source:'nurse_share_fix',kind:'in_centre_reversal',id:'6e5f0000-0000-4000-8000-00000000f1c5',amount:281.2,lines:25,
 nurses:[{nurse:'ممرضة تجريبية',nurse_key:'EMP-000001',lines:3,amount:30},{nurse:'ممرض تجريبي',nurse_key:'EMP-000003',lines:12,amount:150},{nurse:'',nurse_key:'EMP-000008',lines:1,amount:30},{nurse:'ممرضة أخرى',nurse_key:'EMP-000011',lines:9,amount:71.2}],
 by:'المالك',at:new Date().toISOString(),reason:RULE,mine:false,approve_blocked:null,note_required:true,rpc:'clinic_finance_nurse_share_fix',action:'approve',...o});
const fixture=o=>({visible:true,can_review:true,shifts:[],open_shifts:[],handovers:[],requests:[row(o)],counts:{requests:o&&o.mine?0:1,total:o&&o.mine?0:1}});
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data,error:null});return Promise.resolve({data:{reversed:25,amount:281.2},error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls};
}
async function submit(t,note){const f=t.d.querySelector('.tri-modal form');if(f.elements.note)f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();}
const K='[data-tri-item="nurse_share_fix:6e5f0000-0000-4000-8000-00000000f1c5"]';
const last=(t,n)=>t.calls.filter(c=>c[0]===n).pop();
(async()=>{
 for(const role of ['general_manager','financial_manager','super_admin']){
  let t=await run(role,fixture());const el=t.d.querySelector(K);assert(el,role+': row listed');const tx=el.textContent.replace(/[\u2066\u2069]/g,'');
  assert(!/نوع طلب غير معروف/.test(t.d.body.textContent));assert(!/[٠-٩]/.test(el.textContent),'English digits');
  assert.match(tx,/عكس نسب تمريض داخل المركز/);
  assert.match(tx,/ممرضة تجريبية: 3 خدمات — 30 · ممرض تجريبي: 12 خدمة — 150 · EMP-000008: 1 خدمة — 30 · ممرضة أخرى: 9 خدمات — 71.20/,'per nurse');
  assert.match(tx,/النسب علي الخدمات المنزلية فقط/,'owner rule as the reason');assert.equal(el.querySelector('.tri-amt').textContent.trim(),'281.20');
  el.querySelector('[data-tri-details]').click();assert.match(t.d.querySelector(K).textContent,/مدين 2120/,'details: what approval does');
  t.d.querySelector(K+' [data-tri-do="approve"]').click();assert(t.d.querySelector('.tri-modal'),'dialog');t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
  t.d.querySelector(K+' [data-tri-do="approve"]').click();await submit(t,'راجعت الكشف');
  assert.deepEqual(last(t,'clinic_finance_nurse_share_fix')[1],{p_action:'approve',p:{note:'راجعت الكشف'}},role+' approve');
  t=await run(role,fixture());t.d.querySelector(K+' [data-tri-do="reject"]').click();await submit(t,'مش دلوقتي');
  assert.deepEqual(last(t,'clinic_finance_nurse_share_fix')[1],{p_action:'reject',p:{note:'مش دلوقتي'}},role+' reject');}
 // the requester: no buttons
 let t=await run('super_admin',fixture({mine:true}));const own=t.d.querySelector(K);assert(own&&!own.querySelector('[data-tri-do]')&&/لازم حد تاني/.test(own.textContent),'own row: no buttons');
 // paid out meanwhile: «رفض» only, the reason shown
 t=await run('general_manager',fixture({approve_blocked:'فيه نسب داخل المركز دخلت في طلب صرف (EMP-000003) — راجع الصرف قبل العكس'}));
 const bl=t.d.querySelector(K);assert(!bl.querySelector('[data-tri-do="approve"]')&&bl.querySelector('[data-tri-do="reject"]'));assert.match(bl.querySelector('[data-tri-blocked]').textContent,/طلب صرف/);
 console.log('PASS nurse-share inbox: one row, per nurse lines / amount, owner rule, approve / reject with note → clinic_finance_nurse_share_fix as GM / FM / owner, own row no buttons, blocked → «رفض» only, ✕, digits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
