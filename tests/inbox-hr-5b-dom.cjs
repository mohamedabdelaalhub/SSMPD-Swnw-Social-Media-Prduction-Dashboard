// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — batch 5b, HR money items (mig 20261220030000): salary item, pay rule, early return from
// leave, final settlement (reject = «إعادة الكشف»), commitment deduction (over the monthly cap → the approval confirms it). The approver
// approves / rejects each and it goes to its EXISTING RPC with the payload its own screen sends; blocked → «رفض» only; own row no buttons;
// amounts only where there is money; ✕ (rule 10); English digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){const b={at:now(),by:'الموارد البشرية',mine:false,approve_blocked:null,note_required:true,amount:null};return {visible:true,can_review:true,shifts:[],open_shifts:[],handovers:[],
 requests:[
  {...b,source:'hr_pay_adjustment',kind:'bonus',id:'p1',amount:750,person:'موظف تجريبي',department:'الاستقبال',month:'2026-12-01',reference:'BON-12',reason:'تميز في الشغل',at:null},
  {...b,source:'hr_pay_adjustment',kind:'deduction',id:'p2',amount:120,person:'موظف آخر',month:'2026-12-01',reference:'DED-3',reason:'تلفيات',at:null},
  {...b,source:'hr_pay_rule',kind:'replace',id:'r1',person:'موظف تجريبي',department:'الاستقبال',from:'2027-01-01',to:'2027-12-31',late_grace:10,late_minute:2.5,absence_day:300,overtime_hour:60,guaranteed_minimum:true,at:null},
  {...b,source:'hr_pay_rule',kind:'new',id:'r2',person:'موظف آخر',from:'2027-01-01',to:'2027-06-30',late_grace:0,late_minute:1,absence_day:200,overtime_hour:40,approve_blocked:'توجد قواعد أجر متداخلة — راجع فترات السريان',at:null},
  {...b,source:'hr_leave_return',kind:'annual',id:'l1',person:'موظف تجريبي',department:'الاستقبال',from:'2026-12-20',to:'2026-12-28',return_date:'2026-12-24',units_back:5,reason:'احتياج الوردية'},
  {...b,source:'hr_offboarding',kind:'resignation',id:'f1',amount:4250,revision:3,person:'موظف آخر',last_day:'2026-12-31',to_him:5000,on_him:750},
  {...b,source:'hr_offboarding',kind:'termination',id:'f2',amount:100,revision:1,person:'موظف ثالث',last_day:'2026-12-31',to_him:100,on_him:0,approve_blocked:'عالج كل العهد والمستندات (تسليم أو خصم أو تنازل) قبل الاعتماد'},
  {...b,source:'staff_commit',kind:'week',id:'c1',amount:600,person:'موظف تجريبي',department:'التمريض',from:'2026-12-13',to:'2026-12-18',days:2,work_days:5,over_cap:true,by:'الحساب التلقائي للالتزام'},
  {...b,source:'staff_commit',kind:'streak',id:'c2',amount:null,person:'موظف آخر',from:'2026-12-14',to:'2026-12-16',days:1,work_days:3,over_cap:false,by:'الحساب التلقائي للالتزام',approve_blocked:'الموظف ليس له قيمة يوم غياب في قاعدة الأجر — حددها من الموارد البشرية أولًا'},
  {...b,source:'hr_pay_adjustment',kind:'commission',id:'p3',amount:90,person:'أنا',month:'2026-12-01',reference:'COM-1',mine:true,by:'أنا',at:null}],
 counts:{requests:9,total:9}};}
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];let current=data;
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:current,error:null});return Promise.resolve({data:null,error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls,set:v=>{current=v;}};
}
async function submit(t,note){const f=t.d.querySelector('.tri-modal form');if(f.elements.note)f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();}
const item=(t,k)=>t.d.querySelector('[data-tri-item="'+k+'"]');
const last=(t,n)=>t.calls.filter(c=>c[0]===n).pop();
const EXP={
 'hr_pay_adjustment:p1':[/مكافأة — موظف تجريبي/,/الاستقبال · مرتب شهر 2026-12 · BON-12/,'hr_payroll_command',(ok,n,c)=>assert.deepEqual(c,{p_action:'adjustment_review',p_payload:{id:'p1',decision:ok?'approved':'rejected',review_note:n}}),'750'],
 'hr_pay_adjustment:p2':[/خصم — موظف آخر/,/مرتب شهر 2026-12 · DED-3/,'hr_payroll_command',(ok,n,c)=>assert.deepEqual(c,{p_action:'adjustment_review',p_payload:{id:'p2',decision:ok?'approved':'rejected',review_note:n}}),'120'],
 'hr_pay_rule:r1':[/قاعدة أجر بديلة — موظف تجريبي/,/2027-01-01 ← 2027-12-31 · الغياب 300 لليوم · التأخير 2.50 للدقيقة بعد 10 دقيقة سماح · الإضافي 60 للساعة · حد أدنى مضمون/,'hr_payroll_command',(ok,n,c)=>assert.deepEqual(c,{p_action:'rule_review',p_payload:{id:'r1',decision:ok?'approved':'rejected',review_note:n}}),null],
 'hr_leave_return:l1':[/رجوع مبكر من إجازة — موظف تجريبي/,/الإجازة 2026-12-20 ← 2026-12-28 · يرجع 2026-12-24 · 5 يوم للرصيد/,'hr_leave_return',(ok,n,c)=>assert.deepEqual(c,{p_action:'review',p_payload:{id:'l1',decision:ok?'approved':'rejected',note:n}}),null],
 'hr_offboarding:f1':[/مخالصة نهاية خدمة — موظف آخر/,/آخر يوم 2026-12-31 · له 5,000 · عليه 750/,'hr_offboarding_command',(ok,n,c)=>assert.deepEqual(c,ok?{p_action:'approve',p_payload:{id:'f1',revision:3}}:{p_action:'return_sheet',p_payload:{id:'f1',note:n}}),'4,250'],
 'staff_commit:c1':[/خصم الالتزام — موظف تجريبي/,/التمريض · 2026-12-13 ← 2026-12-18 · 2 يوم خصم · 5 أيام شغل بدون حالات · يتخطى سقف الخصم الشهري/,'staff_commitment_decide',(ok,n,c)=>assert.deepEqual(c,{p_event:'c1',p_action:ok?'approve':'reject',p_payload:{note:n,confirm_over_cap:true}}),'600']};
(async()=>{
 let t=await run('general_manager',fixture());
 const reqs=t.d.querySelector('[data-tri-grp-sec="requests"]');assert(reqs,'requests group');
 assert(!/نوع طلب غير معروف/.test(t.d.body.textContent));assert(!/[٠-٩]/.test(reqs.textContent),'English digits');
 for(const [k,[ti,su,,,amt]] of Object.entries(EXP)){const el=item(t,k);assert(el,k+' listed');const tx=el.textContent.replace(/[\u2066\u2069]/g,'');assert.match(tx,ti,k+' title');assert.match(tx,su,k+' subject');
  assert(!/\u2066[^\u2069]*$/.test(el.textContent),k+' isolates closed');const a=el.querySelector('.tri-amt');if(amt)assert.equal(a&&a.textContent.trim(),amt,k+' amount');else assert(!a,k+' no amount');}
 for(const k of ['hr_pay_rule:r2','hr_offboarding:f2','staff_commit:c2']){const el=item(t,k);assert(!el.querySelector('[data-tri-do="approve"]'),k+' no approve');assert(el.querySelector('[data-tri-do="reject"]'),k+' reject');assert(el.querySelector('[data-tri-blocked]').textContent.length>10,k+' reason shown');}
 assert(!item(t,'staff_commit:c2').querySelector('.tri-amt'),'no day value → no amount');
 assert.equal(item(t,'hr_offboarding:f1').querySelector('[data-tri-do="reject"]').textContent,'إعادة الكشف');
 const own=item(t,'hr_pay_adjustment:p3');assert(!own.querySelector('[data-tri-do]')&&/لازم حد تاني/.test(own.textContent),'own row: no buttons');
 item(t,'staff_commit:c1').querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/يتخطى سقف الشهر/);
 t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 for(const [k,[,,rpcName,check]] of Object.entries(EXP)){
  t=await run('general_manager',fixture());item(t,k).querySelector('[data-tri-do="approve"]').click();await submit(t,'راجعت الطلب');check(true,'راجعت الطلب',last(t,rpcName)[1]);
  t=await run('general_manager',fixture());item(t,k).querySelector('[data-tri-do="reject"]').click();await submit(t,'غير مناسب');check(false,'غير مناسب',last(t,rpcName)[1]);}
 t=await run('general_manager',fixture());item(t,'hr_offboarding:f2').querySelector('[data-tri-do="reject"]').click();await submit(t,'ناقص عهدة');
 assert.deepEqual(last(t,'hr_offboarding_command')[1],{p_action:'return_sheet',p_payload:{id:'f2',note:'ناقص عهدة'}},'blocked settlement → return the sheet');
 console.log('PASS inbox hr 5b: salary item / pay rule / early return / final settlement / commitment deduction titled, amounts where money, approve / reject to each existing RPC with its own payload (settlement: approve {id, revision} / «إعادة الكشف»; over cap confirmed), blocked → «رفض» only, own row, ✕, digits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
