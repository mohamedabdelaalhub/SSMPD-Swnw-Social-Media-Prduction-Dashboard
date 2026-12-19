// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — «مشي من غير كشف — رجّع فلوسه» rows (source 'arrival_void', mig 20261218473000).
// Before this the server listed them and the screen said «نوع طلب غير معروف». Real roles: the financial manager approves / rejects a
// waiting return and marks a done one «راجعت» (clinic_finance_arrival_void_review approve / reject / reviewed with the note); a waiting
// return whose cashier shift closed shows only «رفض»; the cashier's own row has no buttons; ✕ closes the window (rule 10). Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[],
 requests:[
  {source:'arrival_void',kind:'arrival_void',id:'av1',status:'pending',amount:600,reason_code:'doctor_late',reason:null,at:now(),visit_id:'v1',shift_id:'s1',cashier_id:'c1',by:'كاشير الاستقبال',doctor_saw:false,late:false,cashier_today:{count:2,amount:900},mine:false,actions:['approve','reject'],approve_blocked:null,note_required:true,rpc:'clinic_finance_arrival_void_review',action:'approve'},
  {source:'arrival_void',kind:'arrival_void',id:'av2',status:'pending',amount:250,reason_code:'changed_mind',reason:null,at:now(),visit_id:'v2',shift_id:'s2',cashier_id:'c1',by:'كاشير الاستقبال',late:true,cashier_today:{count:0,amount:0},mine:false,actions:['approve','reject'],approve_blocked:'وردية الموظف اتقفلت — ارفض الطلب',note_required:true,rpc:'clinic_finance_arrival_void_review',action:'approve'},
  {source:'arrival_void',kind:'arrival_void',id:'av3',status:'done',amount:300,reason_code:'could_not_wait',reason:null,at:now(),visit_id:'v3',shift_id:'s1',cashier_id:'c1',by:'كاشير الاستقبال',late:false,cashier_today:{count:2,amount:900},mine:false,actions:['reviewed'],approve_blocked:null,note_required:false,rpc:'clinic_finance_arrival_void_review',action:'reviewed'},
  {source:'arrival_void',kind:'arrival_void',id:'av4',status:'done',amount:100,reason_code:'other',reason:'سافر',at:now(),visit_id:'v4',shift_id:'s3',cashier_id:'a1',by:'أنا',late:false,cashier_today:{count:1,amount:100},mine:true,actions:['reviewed'],approve_blocked:null,note_required:false,rpc:'clinic_finance_arrival_void_review',action:'reviewed'}],
 counts:{requests:3,total:3}};}
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];let current=data;
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:current,error:null});return Promise.resolve({data:{ok:true},error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls,set:v=>{current=v;}};
}
async function submit(t,note){const f=t.d.querySelector('.tri-modal form');f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();}
const item=(t,k)=>t.d.querySelector('[data-tri-item="'+k+'"]');
const last=(t,n)=>t.calls.filter(c=>c[0]===n).pop();
(async()=>{
 let t=await run('financial_manager',fixture());
 const reqs=t.d.querySelector('[data-tri-grp-sec="requests"]');assert(reqs,'requests group');
 assert(!/نوع طلب غير معروف/.test(t.d.body.textContent));
 const a1=item(t,'arrival_void:av1');assert(a1,'pending return listed');
 assert.match(a1.textContent,/رد مبلغ — بانتظار الاعتماد/);assert.match(a1.textContent,/الكاشير: كاشير الاستقبال · تأخّر الطبيب · ردود اليوم: 2 بإجمالي 900/);assert.match(a1.textContent,/600/);
 assert(a1.querySelector('[data-tri-do="approve"]')&&a1.querySelector('[data-tri-do="reject"]'),'approve + reject');
 const a2=item(t,'arrival_void:av2');assert.match(a2.textContent,/\(من يوم سابق\)/);assert(!a2.querySelector('[data-tri-do="approve"]'),'closed shift: no approve');
 assert.match(a2.querySelector('[data-tri-blocked]').textContent,/اتقفلت/);assert(a2.querySelector('[data-tri-do="reject"]'));
 const a3=item(t,'arrival_void:av3');assert.match(a3.textContent,/رُدّ مبلغ — للمراجعة/);
 assert(a3.querySelector('[data-tri-av-reviewed]')&&!a3.querySelector('[data-tri-do="reject"]'),'done: «راجعت» only');
 const a4=item(t,'arrival_void:av4');assert(!a4.querySelector('[data-tri-do]')&&/يراجعها غيرك/.test(a4.textContent),'own return: no buttons');
 assert(!/[٠-٩]/.test(reqs.textContent),'English digits');
 // ✕ closes (rule 10)
 a1.querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/اللي هيحصل: مريض انصرف دون كشف/);
 t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 // approve
 a1.querySelector('[data-tri-do="approve"]').click();
 {const f=fixture();f.requests=f.requests.filter(x=>x.id!=='av1');t.set(f);}
 await submit(t,'الدكتور اعتذر فعلاً');
 let c=last(t,'clinic_finance_arrival_void_review')[1];assert.equal(c.p_action,'approve');assert.deepEqual(c.p_payload,{id:'av1',note:'الدكتور اعتذر فعلاً'});assert.match(c.p_token,/^[0-9a-f-]{36}$/);
 assert(!item(t,'arrival_void:av1'),'decided row gone');
 // reject the closed-shift one
 item(t,'arrival_void:av2').querySelector('[data-tri-do="reject"]').click();await submit(t,'الوردية اتقفلت');
 c=last(t,'clinic_finance_arrival_void_review')[1];assert.equal(c.p_action,'reject');assert.deepEqual(c.p_payload,{id:'av2',note:'الوردية اتقفلت'});
 // «راجعت» on the done one
 item(t,'arrival_void:av3').querySelector('[data-tri-av-reviewed]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/راجعت/);
 assert.match(t.d.querySelector('.tri-modal').textContent,/لا يغيّر أي مبلغ/);await submit(t,'تمام راجعت الإيصال');
 c=last(t,'clinic_finance_arrival_void_review')[1];assert.equal(c.p_action,'reviewed');assert.deepEqual(c.p_payload,{id:'av3',note:'تمام راجعت الإيصال'});
 // other sources keep working
 assert.equal(typeof t.w.document.querySelector('[data-tri-grp-sec="requests"]'),'object');
 console.log('PASS inbox arrival_void: titles, subject, approve / reject / «راجعت» → clinic_finance_arrival_void_review, blocked shift, own row, ✕.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
