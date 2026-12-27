// ci:fast
// «للمراجعة النهاردة» — «إلغاء واسترداد» (mig 20261222110000), as the financial manager: the ONE approval of a performed service shows the
// money and how it goes back (the existing request_review RPC); a cash one whose shift closed shows only «رفض»; money already given back
// for an unperformed service has «راجعت» only (clinic_finance_cancel_refund_review), «فوق الحد» is written on it; own row: no buttons;
// a plain service_void looks as before; ✕ closes (rule 10). Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
const sv=(id,x)=>Object.assign({source:'rx_request',kind:'service_void',workspace_id:'w1',id,status:'pending',amount:0,reason:'المريض مش عايز يكمّل',visit_no:7,at:now(),by:'كاشير الاستقبال',mine:false,actions:['approve','reject'],note_required:true,rpc:'clinic_reception_command',action:'request_review'},x||{});
const cr=(id,x)=>Object.assign({source:'cancel_refund',kind:'cancel_refund',id,status:'done',amount:300,settle:'cash',reason_code:'changed_mind',reason:null,over_cap:false,at:now(),visit_id:'v',shift_id:'s1',by:'كاشير الاستقبال',mine:false,late:false,actions:['reviewed'],note_required:false,rpc:'clinic_finance_cancel_refund_review',action:'reviewed'},x||{});
function fixture(){return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'أمين'},count:{last_count:{at:now(),difference:0}}},shifts:[],open_shifts:[],handovers:[],
 requests:[sv('r1',{refund_settle:'cash',refund_amount:450,refund_blocked:null}),sv('r2',{refund_settle:'cash',refund_amount:200,refund_blocked:'وردية الموظف اتقفلت — ارفض الطلب، ويتعمل من جديد'}),sv('r3'),sv('r4',{refund_settle:'credit',refund_amount:150,refund_blocked:null}),
  sv('r5',{refund_settle:'cash',refund_amount:120,refund_blocked:null,refund_payer:'زميل تجربة',refund_payer_me:false}),sv('r6',{refund_settle:'cash',refund_amount:130,refund_blocked:null,refund_payer:'أنا تجربة',refund_payer_me:true}),
  cr('c1',{over_cap:true,settle:'pos'}),cr('c2',{mine:true}),cr('c3',{direct:true,settle:'none',payer_amount:240,reason:'سجّلت خدمة غلط'})],counts:{requests:8,total:8}};}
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
 const t=await run('financial_manager',fixture());assert(!/نوع طلب غير معروف|undefined|null/.test(t.d.body.textContent));
 const r1=item(t,'rx_request:r1');assert.match(r1.textContent,/إلغاء خدمة واسترداد/);assert.match(r1.textContent,/يرجع 450.* كاش/);assert(!r1.querySelector('.tri-amt'),'no 0.00 beside the refund');
 const r2=item(t,'rx_request:r2');assert(!r2.querySelector('[data-tri-do="approve"]')&&r2.querySelector('[data-tri-do="reject"]'),'closed shift: only «رفض»');assert.match(r2.textContent,/اتقفلت/);
 const r3=item(t,'rx_request:r3');assert.match(r3.textContent,/إلغاء خدمة/);assert(!/واسترداد|يرجع/.test(r3.textContent)&&r3.querySelector('.tri-amt')&&r3.querySelector('[data-tri-do="approve"]'),'plain service_void as before');
 assert.match(item(t,'rx_request:r4').textContent,/150.* رصيد للمريض/);
 /* «هدفعها من درجي» (mig 20261223230000): the approver sees who pays; the payer has no buttons */
 {const r5=item(t,'rx_request:r5'),r6=item(t,'rx_request:r6');assert.match(r5.textContent,/يرجع 120.* كاش من درج زميل تجربة/);r5.querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/كاش من درج زميل تجربة\./);t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!r6.querySelector('[data-tri-do]')&&/لازم حد تاني يعتمدها/.test(r6.textContent));assert.match(r1.textContent,/يرجع 450.* كاش(?! من درج)/);}
 const c1=item(t,'cancel_refund:c1');assert.match(c1.textContent,/رجع للمريض — للمراجعة · فوق الحد/);assert.match(c1.textContent,/الكاشير: كاشير الاستقبال · المريض مش عايز يكمّل · رجع فيزا/);assert(c1.querySelector('[data-tri-cr-reviewed]')&&!c1.querySelector('[data-tri-do="reject"]'));
 const c2=item(t,'cancel_refund:c2');assert(!c2.querySelector('[data-tri-do]')&&/يراجعها غيرك/.test(c2.textContent));
 /* performed, not collected, cancelled by the desk (mig 20261224160000) */
 {const c3=item(t,'cancel_refund:c3');assert.match(c3.textContent,/خدمة اتعملت واتلغت — للمراجعة/);assert.match(c3.textContent,/سجّلت خدمة غلط · منها 240.* كانت على الجهة/);assert(!/رجع/.test(c3.querySelector('b').textContent)&&!c3.querySelector('[data-tri-do="reject"]'));c3.querySelector('[data-tri-cr-reviewed]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/أتعاب الدكتور ومطالبة الجهة/);await submit(t,'تمام راجعت');assert.equal(last(t,'clinic_finance_cancel_refund_review')[1].p_id,'c3');}
 r1.querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/اعتماد واحد للاتنين/);t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 r1.querySelector('[data-tri-do="approve"]').click();await submit(t,'راجعت الزيارة');
 let c=last(t,'clinic_reception_command')[1];assert.equal(c.p_action,'request_review');assert.deepEqual(c.p_payload,{id:'r1',approve:true,note:'راجعت الزيارة'});
 item(t,'rx_request:r2').querySelector('[data-tri-do="reject"]').click();await submit(t,'الوردية اتقفلت');c=last(t,'clinic_reception_command')[1];assert.deepEqual(c.p_payload,{id:'r2',approve:false,note:'الوردية اتقفلت'});
 item(t,'cancel_refund:c1').querySelector('[data-tri-cr-reviewed]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/مش بيغيّر أي مبلغ/);await submit(t,'تمام راجعت');assert.deepEqual(last(t,'clinic_finance_cancel_refund_review')[1],{p_id:'c1',p_note:'تمام راجعت'});
 assert(!/[٠-٩]/.test(t.d.body.textContent),'digits 0-9');
 console.log('PASS inbox cancel_refund');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
