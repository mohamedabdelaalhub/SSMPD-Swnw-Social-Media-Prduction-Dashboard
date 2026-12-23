// ci:fast
// P5 «للمراجعة النهاردة» — the FM single inbox (cashier-flow plan 2026-12-18 §P5, mockup screens 12–13), live mode, real roles:
// chips with counts filter the requests («الكل / فروق / صرف / مرتجعات / سندات»); a cash case (source 'cash_case', Finance 6 #1582)
// shows its signed difference and «قرّر» (not on the cashier's own case); the lazy sheet (today-cash-case.js) has ✕ + «رجوع», one number,
// «مصروف على المركز» / «على الموظف — دَين يظهر في المرتب» (unless kinds[] leaves it out) / surplus «إيراد فروق زيادة الخزينة», and
// «يحتاج مراجعة»; «تأكيد» needs a reason and calls clinic_finance_case_decide(p_id, p_choice center|employee|needs_review, p_note, p_token)
// (two-person settlement stays: the second person approves the cash_case_settle row); hint case_settled → message + reload.
// Late handovers (> 12 h): handovers[] late/hours tag, read-only source late_handover without amount. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const root=path.join(__dirname,'..'),src=fs.readFileSync(path.join(root,'assets/js/today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[{id:'H9',by:'مازن',at:now(),amount:700,mine:false,late:true,hours:13}],
 requests:[
  {source:'cash_case',id:'k1',amount:50,difference:-50,sent:5400,counted:5350,receiver:'مريم',register:'خزنة استقبال 1',by:'مازن',at:now(),mine:false,kinds:['shortage_expense','shortage_employee']},
  {source:'cash_case',id:'k2',amount:20,difference:20,register:'خزنة استقبال 2',by:'زينة',at:now(),mine:false,settle_status:'rejected',last_note:'الإيصال ناقص'},
  {source:'cash_case',id:'k4',amount:30,difference:-30,register:'خزنة استقبال 2',by:'هبة',at:now(),mine:false,kinds:['shortage_expense']},
  {source:'cash_case',id:'k5',todo:'settle',amount:60,difference:60,register:'خزنة استقبال 2',by:'سلمى',at:now(),mine:false,kinds:['surplus_income'],decision:'no_employee_charge',decision_note:'زيادة من غير مسؤول',decided_by:'مدير',decided_at:now()},
  {source:'late_handover',kind:'peer',id:'L1',amount:null,hours:14,from:'هبة',to:'مريم',register:'الخزينة الوسيطة',at:now(),late:true,to_shift_open:false,readonly:true,mine:true},
  {source:'cash_case',id:'k3',amount:10,difference:-10,register:'خزنة استقبال 1',by:'أنا',at:now(),mine:true},
  {source:'cash_case_settle',kind:'shortage_expense',id:'c1',amount:80,difference:-80,register:'خزنة الاستقبال',reason:'عجز',at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:true},
  {source:'doctor_payout',id:'p1',amount:2500,doctor:'د. سامي',at:now(),by:'مريم',mine:false},
  {source:'cash_voucher',kind:'pay',id:'v1',voucher_no:12,amount:100,recipient:'مورد الصيانة',register:'الخزينة الرئيسية',at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:true}],
 counts:{requests:7,total:8,late_handovers:2}};}
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[],loaded=[];let current=data,fail=null,failHint=null;
 if(!w.SSMPDMoney)w.eval(fs.readFileSync(path.join(root,'assets/js/money-format.js'),'utf8'));
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDLazy={css(){return Promise.resolve();},script(l){for(const u of l){const f=u.split('?')[0];if(!loaded.includes(f)){loaded.push(f);w.eval(fs.readFileSync(path.join(root,f),'utf8'));}}return Promise.resolve();}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:current,error:null});if(fail&&n==='clinic_finance_case_decide')return Promise.resolve({data:null,error:{message:fail,hint:failHint}});return Promise.resolve({data:{ok:true},error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls,loaded,set:v=>{current=v;},fail:(v,h)=>{fail=v;failHint=h||null;}};
}
const item=(t,k)=>t.d.querySelector('[data-tri-item="'+k+'"]');
const sheet=t=>t.d.querySelector('[data-tcc]');
const last=(t,n)=>t.calls.filter(c=>c[0]===n).pop();
async function decide(t,k,kind,note){item(t,k).querySelector('[data-tri-case]').click();await tick();const s=sheet(t);s.querySelector('[data-tcc-kind="'+kind+'"]').click();const f=s.querySelector('[data-tcc-form]');f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();return s;}
(async()=>{
 let t=await run('financial_manager',fixture());
 /* chips: counts of the rows that wait for me (own case excluded), and they filter */
 const chips=t.d.querySelector('[data-tri-chips]');assert(chips,'chips over the requests');
 const n=c=>chips.querySelector('[data-tri-chip="'+c+'"]').textContent.replace(/\D+/g,'');
 assert.equal(n('all'),'7');assert.equal(n('diff'),'5','4 cases + 1 settlement');assert.equal(n('pay'),'1');assert.equal(n('vouch'),'1');assert.equal(n('ret'),'0');
 assert.ok(chips.querySelector('[data-tri-chip="ret"]').disabled,'an empty kind is greyed');assert.ok(!chips.querySelector('[data-tri-chip="other"]'),'«أخرى» only when one waits for me (late_handover is read-only)');
 chips.querySelector('[data-tri-chip="diff"]').click();await tick();
 assert.ok(item(t,'cash_case:k1')&&!item(t,'doctor_payout:p1')&&!item(t,'cash_voucher:v1'),'«فروق» shows the differences only');
 assert.equal(t.d.querySelector('[data-tri-chip="diff"]').getAttribute('aria-pressed'),'true');
 t.d.querySelector('[data-tri-chip="all"]').click();await tick();assert.ok(item(t,'doctor_payout:p1'),'«الكل» shows everything again');
 /* the cash-case row */
 const k1=item(t,'cash_case:k1');assert.match(k1.textContent,/فرق خزينة — مازن/);assert.match(k1.textContent,/-50/);assert.ok(k1.querySelector('[data-tri-case]'),'«قرّر»');
 assert.ok(!item(t,'cash_case:k3').querySelector('[data-tri-case]'),'no «قرّر» on my own shift');assert.match(item(t,'cash_case:k3').textContent,/لازم حد تاني يقرّر/);
 /* the sheet: lazy, ✕ and رجوع close it */
 k1.querySelector('[data-tri-case]').click();await tick();assert.deepEqual(t.loaded,['assets/js/today/today-cash-case.js'],'sheet loads lazily');
 let s=sheet(t);assert(s,'sheet open');assert.match(s.textContent,/المُسلَّم\s*5,400/);assert.match(s.textContent,/المستلَم فعلًا \(مريم\)\s*5,350/);assert.match(s.textContent,/فرق هذا التسليم\s*-50/);
 const picks=[...s.querySelectorAll('[data-tcc-kind]')].map(b=>b.textContent);assert.equal(JSON.stringify(picks),JSON.stringify(['مصروف على المركز','على الموظف — دَين يظهر في المرتب','يحتاج مراجعة (اكتب السبب)']),'shortage choices');
 assert.match(s.textContent,/«الحسابات» ← «فروق الخزن»/);
 s.querySelector('[data-tcc-x]').click();assert.ok(!sheet(t),'✕ closes');
 k1.querySelector('[data-tri-case]').click();await tick();sheet(t).querySelector('[data-tcc-foot] [data-tcc-back]').click();assert.ok(!sheet(t),'رجوع closes');
 /* reason required */
 k1.querySelector('[data-tri-case]').click();await tick();s=sheet(t);s.querySelector('[data-tcc-kind="employee"]').click();assert.match(s.querySelector('[data-tcc-hint]').textContent,/دَين/);
 let f=s.querySelector('[data-tcc-form]');f.elements.note.value='لا';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 assert.match(s.querySelector('[data-tcc-err]').textContent,/3 حروف/);assert.ok(!last(t,'clinic_finance_case_settle'),'nothing sent without a reason');
 /* a refusal stays in the sheet, verbatim */
 t.fail('الحالة اتسوّت خلاص',null);f.elements.note.value='راجعت الوردية';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 assert.match(s.querySelector('[data-tcc-err]').textContent,/الحالة اتسوّت خلاص/);assert.ok(sheet(t),'sheet stays open on refusal');
 let loads=t.calls.filter(c=>c[0]==='clinic_review_inbox').length;t.fail('الحالة اتسوّت خلاص','case_settled');f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 assert.ok(t.calls.filter(c=>c[0]==='clinic_review_inbox').length>loads,'case_settled reloads the inbox');assert.match(s.querySelector('[data-tcc-err]').textContent,/اتسوّت/);
 sheet(t).querySelector('[data-tcc-x]').click();t.fail(null);
 /* «على الموظف» files the request (first person) and the row leaves */
 {const nx=fixture();nx.requests=nx.requests.filter(r=>r.id!=='k1');t.set(nx);} /* the server drops the decided case */
 await decide(t,'cash_case:k1','employee','راجعت الوردية');
 {const c=last(t,'clinic_finance_case_decide')[1];assert.equal(c.p_id,'k1');assert.equal(c.p_choice,'employee');assert.equal(c.p_note,'راجعت الوردية');assert.match(c.p_token,/^[0-9a-f-]{36}$/);assert.ok(!last(t,'clinic_finance_case_settle'),'never case_settle directly');}
 assert.ok(!sheet(t),'sheet closed');assert.ok(!item(t,'cash_case:k1'),'decided case leaves the list');
 /* surplus: «إيراد» (center) or «يحتاج مراجعة»; a rejected earlier settlement and the last note are shown */
 item(t,'cash_case:k2').querySelector('[data-tri-case]').click();await tick();s=sheet(t);
 assert.equal(JSON.stringify([...s.querySelectorAll('[data-tcc-kind]')].map(b=>b.textContent)),JSON.stringify(['إيراد فروق زيادة الخزينة','يحتاج مراجعة (اكتب السبب)']));
 assert.match(s.textContent,/التسوية السابقة اترفضت/);assert.match(s.textContent,/آخر ملاحظة: «الإيصال ناقص»/);s.querySelector('[data-tcc-x]').click();
 await decide(t,'cash_case:k2','center_surplus','زيادة من باقي فكة');
 {const c=last(t,'clinic_finance_case_decide')[1];assert.equal(c.p_id,'k2');assert.equal(c.p_choice,'center');}
 /* kinds[] without the employee kind → no «على الموظف»; «يحتاج مراجعة» → needs_review */
 item(t,'cash_case:k4').querySelector('[data-tri-case]').click();await tick();s=sheet(t);
 assert.equal(JSON.stringify([...s.querySelectorAll('[data-tcc-kind]')].map(b=>b.getAttribute('data-tcc-kind'))),JSON.stringify(['center_short','needs_review']));s.querySelector('[data-tcc-x]').click();
 await decide(t,'cash_case:k4','needs_review','محتاج نراجع الكاميرا');
 {const c=last(t,'clinic_finance_case_decide')[1];assert.equal(c.p_id,'k4');assert.equal(c.p_choice,'needs_review');assert.equal(c.p_note,'محتاج نراجع الكاميرا');}
 /* owner 2026-12-23: a decided case asks for its settlement only, with the decision that was taken — never a decision again */
 {const k5=item(t,'cash_case:k5');assert.equal(k5.querySelector('[data-tri-case]').textContent,'اطلب التسوية');assert.match(k5.textContent,/محتاجة تسوية/);assert.match(k5.textContent,/اتقرر قبل كده: عدم تحميل الموظف — «زيادة من غير مسؤول» · مدير/);
  k5.querySelector('[data-tri-case]').click();await tick();s=sheet(t);assert.match(s.textContent,/تسوية فرق خزينة — سلمى/);assert.match(s.querySelector('[data-tcc-decided]').textContent,/عدم تحميل الموظف«زيادة من غير مسؤول»صاحب القرار: مدير/);
  assert.equal(JSON.stringify([...s.querySelectorAll('[data-tcc-kind]')].map(b=>b.textContent)),JSON.stringify(['إيراد فروق زيادة الخزينة']));s.querySelector('[data-tcc-x]').click();assert.ok(!sheet(t));
  await decide(t,'cash_case:k5','center_surplus','قيد الزيادة');const c=last(t,'clinic_finance_case_decide')[1];assert.deepEqual([c.p_id,c.p_choice,c.p_note],['k5','center','قيد الزيادة']);}
 /* late handovers: the handover row is tagged; late_handover is read-only and shows no amount */
 assert.match(t.d.querySelector('[data-tri-item="handover:H9"]').textContent,/متأخر 13 ساعة/);
 const L1=item(t,'late_handover:L1');assert(L1,'late handover listed');assert.match(L1.textContent,/تسليم مستني استلام من 14 ساعة/);assert.match(L1.textContent,/هبة ← مريم · الخزينة الوسيطة · وردية المستلم اتقفلت/);
 assert.ok(!L1.querySelector('[data-tri-do],[data-tri-case]'),'read-only');assert.ok(L1.querySelector('[data-tri-late]'));assert.ok(!L1.querySelector('.tri-amt'),'no amount (blind count)');
 /* the second person still approves the settlement from the same inbox (two-person settlement, owner 2026-12-18) */
 assert.ok(item(t,'cash_case_settle:c1').querySelector('[data-tri-do="approve"]'),'settlement approval stays');
 assert(!/[٠-٩]/.test(t.d.body.textContent),'English digits');
 /* accountant sees the same inbox */
 t=await run('accountant',fixture());assert.ok(item(t,'cash_case:k1').querySelector('[data-tri-case]'),'accountant can decide');
 /* old server: no cash_case rows → no «قرّر», chips still count */
 const old=fixture();old.requests=old.requests.filter(r=>r.source!=='cash_case');t=await run('financial_manager',old);
 assert.ok(!t.d.querySelector('[data-tri-case]'));assert.equal(t.d.querySelector('[data-tri-chip="diff"]').textContent.replace(/\D+/g,''),'1');
 console.log('PASS fm inbox cash case DOM (P5): chips with counts filter (own excluded, empty greyed); cash case row with signed difference + «قرّر» (not own); lazy sheet with ✕/رجوع, one number, server-allowed choices, reason required, refusal verbatim, case_decide {p_id, p_choice, p_note} then the row leaves; case_settled reloads; surplus «إيراد»/«يحتاج مراجعة»; kinds[] hides «على الموظف»; late handovers tagged / read-only without amount; second-person approval stays; old server unchanged');
})().then(()=>process.exit(0),e=>{console.error(e);process.exit(1);});
