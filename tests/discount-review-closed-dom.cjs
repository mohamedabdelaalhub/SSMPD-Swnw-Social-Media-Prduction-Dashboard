// ci:fast
// Owner bug 2026-12-18 (visit 634): a «خصم 20%» request on a line that was cancelled afterwards. In the approvals window (financial
// manager, the real role):
//   • «اعتماد» → the server's reason in red + «ارفض الطلب» (one click) → the «رفض» window with the reason already written → the SAME
//     clinic_reception_command 'discount_review' with approve=false; ✕ on both windows (rule 10);
//   • «تفاصيل الحالة» no longer reads 15 days at once (it timed out on live): the case's day first, then 3 days, then 14 — and a wide read
//     that fails keeps the narrower result instead of showing «statement timeout». Sample data only.
const fs=require('fs'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const inbox=fs.readFileSync('assets/js/today/today-review-inbox.js','utf8'),banner=fs.readFileSync('assets/js/approvals-banner.js','utf8'),details=fs.readFileSync('assets/js/today/today-review-details.js','utf8');
const WS='11111111-1111-4111-8111-111111111111',tick=ms=>new Promise(r=>setTimeout(r,ms||30));
const REFUSE='الخدمة دي اتلغت أو اتنفذت — الخصم ما ينفعش يتعتمد عليها. ارفض الطلب وخلي الاستقبال يطلب الخصم تاني على الخدمة اللي لسه مفتوحة';
const item={source:'rx_discount',id:'dq1',kind:'discount',percent:20,amount:10,service:'حقنة عضل (شاملة المستلزمات)',reason:'حقن يومية متفق عليها مع المريض',by:'مازن',mine:false,patient:'مريض تجريبي',visit_no:634,rpc:'clinic_reception_command',action:'discount_review',workspace_id:WS};
const data=()=>({visible:true,can_review:true,treasury:{configured:false},shifts:[],open_shifts:[],handovers:[],requests:[item],counts:{total:1}});
const snapWith={visits:[{id:'v634',visit_no:634,patient_id:'p1',opened_at:new Date().toISOString()}],patients:[{id:'p1',name:'مريض تجريبي',file_no:'9'}],
 orders:[{id:'o1',visit_id:'v634',snapshot:{name:'حقنة عضل (شاملة المستلزمات)'},price:50,quantity:1,discount:0,status:'cancelled'},{id:'o2',visit_id:'v634',snapshot:{name:'حقنة عضل (شاملة المستلزمات)'},price:50,quantity:1,discount:0,status:'ordered'}],
 invoices:[],allocations:[],payments:[],people:[],requests:[]};
async function run(found){
 const dom=new JSDOM('<!doctype html><html dir="rtl"><body><header><div style="position:relative"><button id="notif-bell-btn">🔔</button></div></header><div id="tabs-bar"><button class="tab-btn" data-tab="leads">الليدز</button></div><main></main></body></html>',{runScripts:'outside-only',url:'https://ssmpd.test/'});
 const w=dom.window,calls=[],windows=[];
 w.SSMPDAuth={currentAdmin:{id:'a1',role:'financial_manager'}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};w.SSMPDMotion={sound:{notify:()=>{}}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);const ok=v=>Promise.resolve({data:v,error:null}),no=m=>Promise.resolve({data:null,error:{message:m}});
  if(n==='clinic_review_inbox')return ok(data());
  if(n==='clinic_reception_snapshot'){const days=Math.round((Date.parse(a.p_to)-Date.parse(a.p_from))/864e5);windows.push(days);
   if(days===14&&found==='never')return no('canceling statement due to statement timeout');return ok(days===found?snapWith:{visits:[],orders:[],invoices:[],patients:[],requests:[]});}
  if(n==='clinic_reception_command'&&a.p_action==='discount_review')return a.p_payload.approve?no(REFUSE):ok({id:'dq1'});
  return ok({ok:true});}}};
 w.eval(inbox);w.eval(details);w.eval(banner);await tick(80);w.SSMPDApprovalsBanner.tick();
 return {w,d:w.document,calls,windows};
}
(async()=>{
 // 1) visit found on the 3-day read: 0 → 3, never 14
 {const t=await run(3),d=t.d;d.querySelector('[data-apb-open]').click();await tick();
  [...d.querySelectorAll('[data-tri-do="approve"]')].find(b=>/dq1/.test(b.getAttribute('data-tri-key'))).click();await tick(150);
  assert.deepEqual(t.windows,[0,3],'the case day first, then 3 days — not 15 days at once');
  const m=d.querySelector('.tri-modal');assert.ok(m.querySelector('[data-tri-x]'),'✕ on the approve window');assert.doesNotMatch(m.textContent,/statement timeout/);
  const f=m.querySelector('form');f.elements.note.value='راجعت الزيارة';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick(80);
  const err=m.querySelector('[data-tri-err]');assert.equal(err.hidden,false);assert.match(err.textContent,/اتلغت أو اتنفذت/,'the reason in plain words');
  const out=err.querySelector('[data-tri-reject-closed]');assert.ok(out,'«ارفض الطلب» right under the reason');assert.equal(out.textContent,'ارفض الطلب');
  out.click();await tick(80);assert.equal(d.querySelectorAll('.tri-modal').length,1,'one window: the reject one');
  const r=d.querySelector('.tri-modal');assert.match(r.querySelector('h3').textContent,/رفض/);assert.ok(r.querySelector('[data-tri-x]'),'✕ on the reject window');
  const rf=r.querySelector('form');assert.match(rf.elements.note.value,/الاستقبال يطلب الخصم تاني/,'reason already written');
  rf.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick(80);
  const sent=t.calls.filter(c=>c[0]==='clinic_reception_command');assert.equal(sent.length,2);assert.equal(sent[1][1].p_payload.approve,false,'same RPC, approve=false');assert.equal(sent[1][1].p_payload.id,'dq1');
  assert.equal(d.querySelector('.tri-modal'),null,'closed after the rejection');
  t.w.SSMPDApprovalsBanner.stop();t.w.SSMPDReviewInbox.stop();}
 // 2) nothing found and the 14-day read times out → the narrower result, no timeout text; ✕ closes
 {const t=await run('never'),d=t.d;d.querySelector('[data-apb-open]').click();await tick();
  [...d.querySelectorAll('[data-tri-do="reject"]')].find(b=>/dq1/.test(b.getAttribute('data-tri-key'))).click();await tick(200);
  assert.deepEqual(t.windows,[0,3,14]);const m=d.querySelector('.tri-modal');assert.doesNotMatch(m.textContent,/statement timeout/,'no timeout text');assert.match(m.textContent,/ما لقيتش الزيارة/);
  m.querySelector('[data-tri-x]').click();assert.equal(d.querySelector('.tri-modal'),null,'✕ closes');
  t.w.SSMPDApprovalsBanner.stop();t.w.SSMPDReviewInbox.stop();}
 console.log('PASS discount on a cancelled line (financial manager): the reason + «ارفض الطلب» one click → reject window with the reason written → same RPC approve=false; ✕ on both; «تفاصيل الحالة» reads 1 → 3 → 14 days and a timed-out wide read keeps the narrower result');
})().catch(e=>{console.error(e);process.exit(1);});
