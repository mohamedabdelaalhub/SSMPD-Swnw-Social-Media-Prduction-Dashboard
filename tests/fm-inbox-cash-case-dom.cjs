// ci:fast
// P5 «للمراجعة النهاردة» — the FM single inbox (cashier-flow plan 2026-12-18 §P5, mockup screens 12–13), live mode, real roles:
// chips with counts filter the requests («الكل / فروق / صرف / مرتجعات / سندات»); a cash case (source 'cash_case', provisional — Finance 6)
// shows its signed difference and «قرّر» (not on the cashier's own case); the lazy sheet (today-cash-case.js) has ✕ + «رجوع», one number,
// «مصروف على المركز» / «على الموظف — دَين يظهر في المرتب» (only when the server lists it) / surplus «إيراد فروق زيادة الخزينة»;
// «تأكيد» needs a reason and files clinic_finance_case_settle 'request' {id, kind, note} (two-person settlement stays: the second person
// approves the cash_case_settle row); «يحتاج مراجعة» only when the row says can_hold. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const root=path.join(__dirname,'..'),src=fs.readFileSync(path.join(root,'assets/js/today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[],
 requests:[
  {source:'cash_case',id:'k1',amount:50,difference:-50,sent:5400,counted:5350,receiver:'مريم',register:'خزنة استقبال 1',by:'مازن',at:now(),mine:false,kinds:['shortage_expense','shortage_employee']},
  {source:'cash_case',id:'k2',amount:20,difference:20,register:'خزنة استقبال 2',by:'زينة',at:now(),mine:false,can_hold:true},
  {source:'cash_case',id:'k3',amount:10,difference:-10,register:'خزنة استقبال 1',by:'أنا',at:now(),mine:true},
  {source:'cash_case_settle',kind:'shortage_expense',id:'c1',amount:80,difference:-80,register:'خزنة الاستقبال',reason:'عجز',at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:true},
  {source:'doctor_payout',id:'p1',amount:2500,doctor:'د. سامي',at:now(),by:'مريم',mine:false},
  {source:'cash_voucher',kind:'pay',id:'v1',voucher_no:12,amount:100,recipient:'مورد الصيانة',register:'الخزينة الرئيسية',at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:true}],
 counts:{requests:5,total:5}};}
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[],loaded=[];let current=data,fail=null;
 if(!w.SSMPDMoney)w.eval(fs.readFileSync(path.join(root,'assets/js/money-format.js'),'utf8'));
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDLazy={css(){return Promise.resolve();},script(l){for(const u of l){const f=u.split('?')[0];if(!loaded.includes(f)){loaded.push(f);w.eval(fs.readFileSync(path.join(root,f),'utf8'));}}return Promise.resolve();}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:current,error:null});if(fail&&n==='clinic_finance_case_settle')return Promise.resolve({data:null,error:{message:fail}});return Promise.resolve({data:{ok:true},error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls,loaded,set:v=>{current=v;},fail:v=>{fail=v;}};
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
 assert.equal(n('all'),'5');assert.equal(n('diff'),'3','2 cases + 1 settlement');assert.equal(n('pay'),'1');assert.equal(n('vouch'),'1');assert.equal(n('ret'),'0');
 assert.ok(chips.querySelector('[data-tri-chip="ret"]').disabled,'an empty kind is greyed');assert.ok(!chips.querySelector('[data-tri-chip="other"]'),'«أخرى» only when there is one');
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
 const picks=[...s.querySelectorAll('[data-tcc-kind]')].map(b=>b.textContent);assert.equal(JSON.stringify(picks),JSON.stringify(['مصروف على المركز','على الموظف — دَين يظهر في المرتب']),'server-allowed choices; no «يحتاج مراجعة» without can_hold');
 assert.match(s.textContent,/«الحسابات» ← «فروق الخزن»/);
 s.querySelector('[data-tcc-x]').click();assert.ok(!sheet(t),'✕ closes');
 k1.querySelector('[data-tri-case]').click();await tick();sheet(t).querySelector('[data-tcc-foot] [data-tcc-back]').click();assert.ok(!sheet(t),'رجوع closes');
 /* reason required */
 k1.querySelector('[data-tri-case]').click();await tick();s=sheet(t);s.querySelector('[data-tcc-kind="shortage_employee"]').click();assert.match(s.querySelector('[data-tcc-hint]').textContent,/دَين/);
 let f=s.querySelector('[data-tcc-form]');f.elements.note.value='لا';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 assert.match(s.querySelector('[data-tcc-err]').textContent,/3 حروف/);assert.ok(!last(t,'clinic_finance_case_settle'),'nothing sent without a reason');
 /* a refusal stays in the sheet, verbatim */
 t.fail('الحالة لسه ما اتراجعتش');f.elements.note.value='راجعت الوردية';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 assert.match(s.querySelector('[data-tcc-err]').textContent,/الحالة لسه ما اتراجعتش/);assert.ok(sheet(t),'sheet stays open on refusal');sheet(t).querySelector('[data-tcc-x]').click();t.fail(null);
 /* «على الموظف» files the request (first person) and the row leaves */
 {const nx=fixture();nx.requests=nx.requests.filter(r=>r.id!=='k1');t.set(nx);} /* the server drops the decided case */
 await decide(t,'cash_case:k1','shortage_employee','راجعت الوردية');
 {const c=last(t,'clinic_finance_case_settle')[1];assert.equal(c.p_action,'request');assert.equal(JSON.stringify(c.p_payload),JSON.stringify({id:'k1',kind:'shortage_employee',note:'راجعت الوردية'}));assert.match(c.p_token,/^[0-9a-f-]{36}$/);}
 assert.ok(!sheet(t),'sheet closed');assert.ok(!item(t,'cash_case:k1'),'decided case leaves the list');
 /* surplus: «إيراد» only, plus «يحتاج مراجعة» when the server offers it */
 item(t,'cash_case:k2').querySelector('[data-tri-case]').click();await tick();s=sheet(t);
 assert.equal(JSON.stringify([...s.querySelectorAll('[data-tcc-kind]')].map(b=>b.getAttribute('data-tcc-kind'))),JSON.stringify(['surplus_income','hold']));assert.ok(!/فروق الخزن»\./.test(s.textContent));
 s.querySelector('[data-tcc-x]').click();
 await decide(t,'cash_case:k2','hold','محتاج نراجع الكاميرا');
 {const c=last(t,'clinic_finance_case_settle')[1];assert.equal(c.p_action,'hold');assert.equal(JSON.stringify(c.p_payload),JSON.stringify({id:'k2',note:'محتاج نراجع الكاميرا'}));}
 /* the second person still approves the settlement from the same inbox (two-person settlement, owner 2026-12-18) */
 assert.ok(item(t,'cash_case_settle:c1').querySelector('[data-tri-do="approve"]'),'settlement approval stays');
 assert(!/[٠-٩]/.test(t.d.body.textContent),'English digits');
 /* accountant sees the same inbox */
 t=await run('accountant',fixture());assert.ok(item(t,'cash_case:k1').querySelector('[data-tri-case]'),'accountant can decide');
 /* old server: no cash_case rows → no «قرّر», chips still count */
 const old=fixture();old.requests=old.requests.filter(r=>r.source!=='cash_case');t=await run('financial_manager',old);
 assert.ok(!t.d.querySelector('[data-tri-case]'));assert.equal(t.d.querySelector('[data-tri-chip="diff"]').textContent.replace(/\D+/g,''),'1');
 console.log('PASS fm inbox cash case DOM (P5): chips with counts filter (own excluded, empty greyed); cash case row with signed difference + «قرّر» (not own); lazy sheet with ✕/رجوع, one number, server-allowed choices, reason required, refusal verbatim, request {id, kind, note} then the row leaves; surplus «إيراد» + «يحتاج مراجعة» only on can_hold; second-person approval stays; old server unchanged');
})().then(()=>process.exit(0),e=>{console.error(e);process.exit(1);});
