// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — the requests that waited in no inbox (finance audit 2026-12-18 item 10, mig 20261218280000):
// a month-end settlement (FM), a cash voucher and a cash-case settlement (finance review). Real roles click «اعتماد» / «رفض»: each goes to
// its EXISTING RPC with the mandatory note; an orphaned cash request (approve_blocked) shows only «رفض» and the reason; own items / the case's
// own cashier get no buttons; the decision window has ✕ (rule 10). Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[],
 requests:[
  {source:'month_end_settlement',kind:'month_end_settlement',id:'m1',amount:700,party:'فيزيتا',direction:'payable',method:'cash',month:'2026-11-01',reference:'إيصال 55',register:'الخزينة الوسيطة',at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:false,rpc:'clinic_finance_month_end',action:'settle_review'},
  {source:'month_end_settlement',kind:'month_end_settlement',id:'m2',amount:300,party:'فيزيتا',direction:'payable',method:'cash',month:'2026-11-01',reference:'إيصال 56',register:'الخزينة الوسيطة',at:now(),by:'المحاسب',mine:false,approve_blocked:'الوردية اللي اتعمل عليها الطلب اتقفلت — ارفضه واعمل طلب جديد',note_required:false,rpc:'clinic_finance_month_end',action:'settle_review'},
  {source:'cash_voucher',kind:'pay',id:'v1',voucher_no:12,amount:100,gross:120,withheld:20,reference:'ف-1',recipient:'مورد الصيانة',reason:'صيانة التكييف',register:'الخزينة الرئيسية',at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:true,rpc:'clinic_finance_cash_voucher_command',action:'review'},
  {source:'cash_case_settle',kind:'shortage_expense',id:'c1',amount:80,difference:-80,register:'خزنة الاستقبال',reason:'عجز',at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:true,rpc:'clinic_finance_case_settle',action:'review'},
  {source:'cash_voucher',kind:'receive',id:'v2',voucher_no:13,amount:50,reference:'ق-1',recipient:'موظف',register:'الخزينة الرئيسية',at:now(),by:'أنا',mine:true,approve_blocked:null,note_required:true,rpc:'clinic_finance_cash_voucher_command',action:'review'}],
 counts:{requests:4,total:4}};}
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
 // ---- the financial manager
 let t=await run('financial_manager',fixture());
 const reqs=t.d.querySelector('[data-tri-grp-sec="requests"]');assert(reqs,'requests group');
 assert.equal(reqs.querySelector('.tri-cnt').textContent,'4','count excludes own voucher');
 const m1=item(t,'month_end_settlement:m1');assert(m1,'settlement listed');assert.match(m1.textContent,/سداد لـفيزيتا — حسابات آخر الشهر/);assert.match(m1.textContent,/2026-11 · كاش من الخزينة · إيصال 55/);assert.match(m1.textContent,/700/);
 assert.match(item(t,'cash_voucher:v1').textContent,/سند صرف/);assert.match(item(t,'cash_voucher:v1').textContent,/رقم 12 · مورد الصيانة/);
 assert.match(item(t,'cash_case_settle:c1').textContent,/تسوية فرق خزينة — العجز مصروف/);
 assert(!/[٠-٩]/.test(reqs.textContent),'English digits');
 // orphaned settlement: no «اعتماد», the reason, «رفض» only
 const m2=item(t,'month_end_settlement:m2');assert(!m2.querySelector('[data-tri-do="approve"]'),'no approve on an orphan');
 assert.match(m2.querySelector('[data-tri-blocked]').textContent,/اتقفلت/);assert(m2.querySelector('[data-tri-do="reject"]'));
 // own voucher: no buttons
 const v2=item(t,'cash_voucher:v2');assert(!v2.querySelector('[data-tri-do]')&&/لازم حد تاني/.test(v2.textContent),'own voucher: no decision');
 // ✕ closes the decision window (rule 10)
 m1.querySelector('[data-tri-do="approve"]').click();assert(t.d.querySelector('.tri-modal'),'window opens');
 assert.match(t.d.querySelector('.tri-modal').textContent,/اللي هيحصل: السداد/);t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 // approve the settlement → clinic_finance_month_end settle_review {id, ok:true, note}
 m1.querySelector('[data-tri-do="approve"]').click();
 {const f=fixture();f.requests=f.requests.filter(x=>x.id!=='m1');t.set(f);}
 await submit(t,'راجعت إيصال المندوب');
 assert.deepEqual(last(t,'clinic_finance_month_end')[1],{p_action:'settle_review',p:{id:'m1',ok:true,note:'راجعت إيصال المندوب'}});
 assert(!item(t,'month_end_settlement:m1'),'decided item gone');
 // reject the orphan → ok:false
 item(t,'month_end_settlement:m2').querySelector('[data-tri-do="reject"]').click();await submit(t,'الوردية اتقفلت — هيتعمل طلب جديد');
 assert.deepEqual(last(t,'clinic_finance_month_end')[1],{p_action:'settle_review',p:{id:'m2',ok:false,note:'الوردية اتقفلت — هيتعمل طلب جديد'}});
 // ---- the accountant (finance review): voucher + case settlement
 t=await run('accountant',fixture());
 item(t,'cash_voucher:v1').querySelector('[data-tri-do="approve"]').click();await submit(t,'الفاتورة مرفقة');
 {const c=last(t,'clinic_finance_cash_voucher_command')[1];assert.equal(c.p_action,'review');assert.deepEqual(c.p_payload,{id:'v1',approve:true,note:'الفاتورة مرفقة'});assert.match(c.p_token,/^[0-9a-f-]{36}$/);}
 item(t,'cash_case_settle:c1').querySelector('[data-tri-do="reject"]').click();await submit(t,'المستند ناقص');
 {const c=last(t,'clinic_finance_case_settle')[1];assert.equal(c.p_action,'review');assert.deepEqual(c.p_payload,{id:'c1',approve:false,note:'المستند ناقص'});}
 console.log('PASS inbox stuck requests DOM (item 10): settlement / voucher / case settlement listed with title, details and amount; FM approves a settlement and rejects an orphan (approve hidden, reason shown); accountant approves a voucher and rejects a case settlement — each to its existing RPC with the note; own item no buttons; ✕ closes the window; English digits');
})().then(()=>process.exit(0),e=>{console.error(e);process.exit(1);});
