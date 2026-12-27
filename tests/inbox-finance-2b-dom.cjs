// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — finance batch 2b (mig 20261219380000): legacy asset, advance refund, card-charge posting,
// platform claim payment, own-case retro rate, doctor contract, journal correction, manual journal, POS settlement, insurance action. The
// financial manager approves / rejects each and it goes to its EXISTING RPC with the payload its own screen sends (tokens where needed);
// blocked → «رفض» only; own row no buttons; no «0» amount on rate-only rows; ✕ (rule 10); English digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){const b={at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:true};return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[],
 requests:[
  {...b,source:'legacy_asset',kind:'legacy_asset',id:'la1',amount:30000,subject:'جهاز أشعة',reference:'OLD-1'},
  {...b,source:'advance_refund',kind:'cash',id:'ar1',amount:200,method:'cash',reference:'ADV-5'},
  {...b,source:'ec_post',kind:'ec_post',id:'ep1',amount:1500,rows:12,note_required:false},
  {...b,source:'ec_claim_pay',kind:'bank',id:'cp1',amount:900,party:'فيزيتا',month:'2026-11-01',claim_no:'C-77',method:'bank',note_required:false},
  {...b,source:'own_case_retro',kind:'own_case_retro',id:'oc1',amount:null,rate:40,doctor:'د. تجريبي',effective_from:'2026-12-01'},
  {...b,source:'doctor_contract',kind:'revision',id:'dc1',amount:null,rate:35,fee_kind:'percent',doctor:'د. تجريبي',scope:'أسنان',valid_from:'2027-01-01'},
  {...b,source:'journal_correction',kind:'journal_correction',id:'jc1',amount:500,entry:'قيد مصروف',reference:'COR-1'},
  {...b,source:'manual_batch',kind:'opening',id:'mb1',amount:100000,reference:'OPEN-2026',approve_blocked:'راجع استيراد الأصول والمقدمات القديمة قبل اعتماد الافتتاح العام'},
  {...b,source:'pos_settlement',kind:'pos_settlement',id:'ps1',amount:5000,fee:75,reference:'POS-3'},
  {...b,source:'insurance_action',kind:'credit_loss',id:'ia1',amount:250,insurer:'شركة تأمين',claim:'CL-9',reference:'R-1'},
  {...b,source:'doctor_contract',kind:'new',id:'dc2',amount:null,rate:30,fee_kind:'percent',doctor:'د. آخر',scope:'جلدية',mine:true,by:'أنا'}],
 counts:{requests:10,total:10}};}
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
const T=/^[0-9a-f-]{36}$/;
const EXP={
 'legacy_asset:la1':[/أصل قديم \(رصيد افتتاحي\)/,/جهاز أشعة · OLD-1/,'clinic_finance_legacy_asset',(ok,n,c)=>{assert.equal(c.p_action,'review');assert.deepEqual(c.p_payload,{id:'la1',approve:ok,note:n});assert.match(c.p_token,T);}],
 'advance_refund:ar1':[/رد مقدم حجز/,/كاش · ADV-5/,'clinic_booking_command',(ok,n,c)=>{assert.equal(c.p_action,'refund_review');assert.deepEqual(c.p_payload,{id:'ar1',approve:ok,note:n});assert.match(c.p_token,T);}],
 'ec_post:ep1':[/ترحيل سحبات البطاقات/,/12 سطر/,'clinic_finance_expenses_claims',(ok,n,c)=>assert.deepEqual(c,{p_action:'post_review',p:{id:'ep1',ok,note:n}})],
 'ec_claim_pay:cp1':[/سداد مطالبة منصة — فيزيتا/,/2026-11 · مطالبة C-77 · بنك/,'clinic_finance_expenses_claims',(ok,n,c)=>assert.deepEqual(c,{p_action:'claim_pay_review',p:{id:'cp1',ok,note:n}})],
 'own_case_retro:oc1':[/نسبة حالات الطبيب الخاصة بأثر رجعي/,/د. تجريبي · 40% · من 2026-12-01/,'clinic_finance_own_case_retro',(ok,n,c)=>{assert.equal(c.p_action,'review');assert.deepEqual(c.p_payload,{id:'oc1',approve:ok,note:n});assert.match(c.p_token,T);}],
 'doctor_contract:dc1':[/تعديل عقد طبيب/,/د. تجريبي · أسنان · 35% · من 2027-01-01/,'clinic_finance_doctor_command',(ok,n,c)=>{assert.equal(c.p_action,'contract_review');assert.deepEqual(c.p_payload,{id:'dc1',approve:ok,note:n});assert.match(c.p_token,T);}],
 'journal_correction:jc1':[/تصحيح قيد/,/قيد مصروف · COR-1/,'clinic_finance_ledger_command',(ok,n,c)=>{assert.equal(c.p_action,'correction_review');assert.deepEqual(c.p_payload,{id:'jc1',approve:ok,note:n});assert.match(c.p_token,T);}],
 'pos_settlement:ps1':[/تسوية ماكينة البطاقات/,/POS-3 · الرسوم 75/,'clinic_finance_bank_command',(ok,n,c)=>{assert.equal(c.p_action,'pos_review');assert.deepEqual(c.p_payload,{id:'ps1',approve:ok,note:n});assert.match(c.p_token,T);}],
 'insurance_action:ia1':[/إعدام جزء من مطالبة — شركة تأمين/,/مطالبة CL-9 · R-1/,'clinic_finance_insurance_review',(ok,n,c)=>assert.deepEqual(c,{p_id:'ia1',p_approve:ok,p_note:n})]};
(async()=>{
 let t=await run('financial_manager',fixture());
 const reqs=t.d.querySelector('[data-tri-grp-sec="requests"]');assert(reqs,'requests group');
 assert(!/نوع طلب غير معروف/.test(t.d.body.textContent));assert(!/[٠-٩]/.test(reqs.textContent),'English digits');
 for(const [k,[ti,su]] of Object.entries(EXP)){const el=item(t,k);assert(el,k+' listed');assert.match(el.textContent,ti,k+' title');assert.match(el.textContent,su,k+' subject');}
 assert(!item(t,'own_case_retro:oc1').querySelector('.tri-amt'),'rate-only row: no amount');assert(!item(t,'doctor_contract:dc1').querySelector('.tri-amt'));
 const mb=item(t,'manual_batch:mb1');assert.match(mb.textContent,/قيد افتتاحي/);assert(!mb.querySelector('[data-tri-do="approve"]'));assert.match(mb.querySelector('[data-tri-blocked]').textContent,/الافتتاح العام/);assert(mb.querySelector('[data-tri-do="reject"]'));
 const own=item(t,'doctor_contract:dc2');assert(!own.querySelector('[data-tri-do]')&&/لازم حد تاني/.test(own.textContent),'own row: no buttons');
 item(t,'insurance_action:ia1').querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/اللي هيحصل: عند الاعتماد يُطبَّق الإجراء/);
 t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 for(const [k,[,,rpcName,check]] of Object.entries(EXP)){
  t=await run('financial_manager',fixture());item(t,k).querySelector('[data-tri-do="approve"]').click();await submit(t,'راجعت المستند');check(true,'راجعت المستند',last(t,rpcName)[1]);
  t=await run('financial_manager',fixture());item(t,k).querySelector('[data-tri-do="reject"]').click();await submit(t,'ناقص مستند');check(false,'ناقص مستند',last(t,rpcName)[1]);}
 t=await run('financial_manager',fixture());item(t,'manual_batch:mb1').querySelector('[data-tri-do="reject"]').click();await submit(t,'استورد الأصول الأول');
 const c=last(t,'clinic_finance_manual_command')[1];assert.equal(c.p_action,'review');assert.deepEqual(c.p_payload,{id:'mb1',approve:false,note:'استورد الأصول الأول'});
 console.log('PASS inbox finance 2b: 10 sources titled, approve / reject to each existing RPC with its own payload and token, blocked → «رفض» only, own row, no amount on rate rows, ✕, digits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
