// ci:fast
// + «خدمة اتاخدت ونُسيت» (mig 20261215540000): late_adds_open → read-only group «خدمات منسية مستنية تنفيذ» the same way.
// Finance 4 review of «تبديل خدمة بعد التنفيذ» (mig 20261214140000): an approved / re-opened swap whose new service is not executed yet
// shows on the reviewers' inbox (today-review-inbox.js) as a read-only group «تبديلات مستنية تنفيذ» — count, old →
// new service, «أكتر من يوم» after a day, no amount and no decision button — and nothing when the list is empty. The swap request
// kind has its own label. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const WS='11111111-1111-4111-8111-111111111111';
const now=()=>new Date().toISOString(),ago=h=>new Date(Date.now()-h*3600e3).toISOString();
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];let current=data;
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,a]);if(n==='clinic_review_inbox')return Promise.resolve({data:current,error:null});return Promise.resolve({data:'ok',error:null});}}};
 w.eval(src);await tick();
 return {w,d:w.document,calls};
}
const base=extra=>Object.assign({visible:true,can_review:true,treasury:null,shifts:[],open_shifts:[],handovers:[],requests:[],counts:{total:0}},extra);
(async()=>{
 const t=await run('financial_manager',base({
  requests:[{source:'rx_request',id:'q1',kind:'service_swap',amount:1000,reason:'الدكتور عمل حشو عادي',by:'منار',at:now(),mine:false,ops_pending:true,rpc:'clinic_reception_command',action:'request_review',workspace_id:WS}],
  swaps_open:[{id:'s1',status:'reopened',patient:'مريض تجريبي',file_no:'F-1',old_service:'حشو عصب',new_service:'حشو عادي',since:ago(30),created_by:'منار'},
              {id:'s2',status:'voided',patient:'مريض تجريبي 2',old_service:'خلع',new_service:'خلع جراحي',since:ago(1),created_by:'منار'}]}));
 const d=t.d;
 const g=d.querySelector('[data-tri-grp="swaps"]');assert(g,'swap group button');assert.match(g.textContent,/تبديلات مستنية تنفيذ/);
 assert.equal(g.querySelector('.tri-cnt').textContent,'2','count');assert.match(g.textContent,/⚠ 1/,'older than a day is urgent');
 g.click();const body=d.querySelector('[data-tri-swaps]');assert(!body.closest('.tri-grp-body').hidden,'button opens the group');
 const s1=body.querySelector('[data-tri-swap="s1"]');assert.match(s1.textContent,/حشو عصب ← حشو عادي/);assert.match(s1.textContent,/الزيارة مفتوحة من/);assert.match(s1.textContent,/أكتر من يوم/);
 assert.match(body.querySelector('[data-tri-swap="s2"]').textContent,/اتعتمد من/);assert.match(s1.textContent,/الاستقبال لازم ينفّذ الخدمة الجديدة/);
 assert.equal(body.querySelectorAll('button').length,0,'read-only: no decision buttons');assert.doesNotMatch(body.textContent,/1,000|ج\.م/,'no amount on the open-swap list');
 const rq=d.querySelector('[data-tri-item="rx_request:q1"]');assert(rq&&/تبديل خدمة بعد التنفيذ — مستني اعتماد التشغيل/.test(rq.textContent),'swap request kind label');
 assert(!/[٠-٩]/.test(d.body.textContent),'English digits only');
 {const L=await run('financial_manager',base({late_adds_open:[{id:'l1',status:'approved',patient:'مريض تجريبي 3',file_no:'F-3',service:'تركيب محلول',qty:2,since:ago(30),created_by:'محاسب'}]}));
  const lg=L.d.querySelector('[data-tri-grp="lateadds"]');assert(lg,'late add group');assert.match(lg.textContent,/خدمات منسية مستنية تنفيذ/);assert.equal(lg.querySelector('.tri-cnt').textContent,'1');
  lg.click();const lb=L.d.querySelector('[data-tri-lateadds]');assert.match(lb.textContent,/تركيب محلول × 2/);assert.match(lb.textContent,/اتعتمد من/);assert.match(lb.textContent,/أكتر من يوم/);
  assert.equal(lb.querySelectorAll('button').length,0,'read-only');assert.doesNotMatch(lb.textContent,/ج\.م/);}
 assert.equal((await run('financial_manager',base({late_adds_open:[]}))).d.querySelector('[data-tri-grp="lateadds"]'),null,'empty → no late add group');
 const e=await run('financial_manager',base({swaps_open:[]}));assert.equal(e.d.querySelector('[data-tri-grp="swaps"]'),null,'empty list → no group');
 console.log('PASS open service swaps on the reviewers inbox: read-only group with count, old → new, re-opened / approved since, ⚠ after a day, no amount, no buttons, swap kind label, hidden when empty');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
