// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — batch 5a, HR (mig 20261220020000): leave / permission request, external mission and its
// travel hours, manual attendance line and imported attendance file, overtime, shift swap. The approver approves / rejects each and it goes to
// its EXISTING RPC with the payload its own HR screen sends; blocked → «رفض» only; own row no buttons; no amount; ✕ (rule 10); English
// digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){const b={at:now(),by:'الموارد البشرية',mine:false,approve_blocked:null,note_required:true,amount:null};return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[],
 requests:[
  {...b,source:'hr_request',kind:'leave',leave_type:'annual',id:'q1',person:'موظف تجريبي',department:'الاستقبال',from:'2026-12-22',to:'2026-12-24',units:3,reason:'ظرف عائلي'},
  {...b,source:'hr_request',kind:'leave',leave_type:'sick',id:'q2',person:'موظف آخر',from:'2026-12-20',to:'2026-12-20',units:1,approve_blocked:'طلب خارج القواعد — محتاج اعتماد المدير العام أو السوبر أدمن'},
  {...b,source:'hr_request',kind:'permission',id:'q3',person:'موظف تجريبي',from:'2026-12-21',to:'2026-12-21',units:2},
  {...b,source:'hr_mission',kind:'mission',id:'m1',person:'موظف تجريبي',place:'مستشفى خارجي',from:'2026-12-23',to:'2026-12-23',from_time:'10:00:00',to_time:'13:00:00'},
  {...b,source:'hr_mission',kind:'travel',id:'m2',person:'موظف آخر',place:'المعمل',from:'2026-12-18',to:'2026-12-18',travel_minutes:90},
  {...b,source:'hr_attendance',kind:'manual',id:'a1',person:'موظف تجريبي',day:'2026-12-19',scheduled_start:'2026-12-19T07:00:00Z',scheduled_end:'2026-12-19T15:00:00Z',actual_start:'2026-12-19T07:20:00Z',actual_end:'2026-12-19T15:00:00Z'},
  {...b,source:'hr_attendance',kind:'import',id:'i1',file:'punches-dec.xlsx',rows:240,people:12,absent:5,from:'2026-12-01',to:'2026-12-19'},
  {...b,source:'hr_overtime',kind:'overtime',id:'o1',person:'موظف تجريبي',day:'2026-12-19',minutes:90},
  {...b,source:'hr_swap',kind:'cover',id:'s1',person:'موظف تجريبي',partner:'موظف آخر',day_a:'2026-12-25',partner_note:'موافق'},
  {...b,source:'hr_overtime',kind:'overtime',id:'o2',person:'أنا',day:'2026-12-19',minutes:30,mine:true,by:'أنا'}],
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
 'hr_request:q1':[/إجازة اعتيادية — موظف تجريبي/,/الاستقبال · 2026-12-22 ← 2026-12-24 · 3 يوم/,'hr_command',(ok,n,c)=>assert.deepEqual(c,{p_action:'request_review',p_payload:{id:'q1',decision:ok?'approved':'rejected',review_note:n}})],
 'hr_request:q3':[/إذن — موظف تجريبي/,/2026-12-21 · 2 ساعة/,'hr_command',(ok,n,c)=>assert.deepEqual(c,{p_action:'request_review',p_payload:{id:'q3',decision:ok?'approved':'rejected',review_note:n}})],
 'hr_mission:m1':[/مهمة خارجية — موظف تجريبي/,/مستشفى خارجي · 2026-12-23 · 10:00 ← 13:00/,'hr_mission',(ok,n,c)=>assert.deepEqual(c,{p_action:'review',p_payload:{id:'m1',decision:ok?'approved':'rejected',note:n}})],
 'hr_mission:m2':[/ساعات سفر مهمة خارجية — موظف آخر/,/المعمل · 2026-12-18 · 1 ساعة و30 دقيقة/,'hr_mission',(ok,n,c)=>assert.deepEqual(c,{p_action:'travel_review',p_payload:{id:'m2',decision:ok?'approved':'rejected',note:n}})],
 'hr_attendance:a1':[/حضور يدوي — موظف تجريبي/,/2026-12-19 · الموعد 09:00 ← 17:00 · الفعلي 09:20 ← 17:00/,'hr_command',(ok,n,c)=>assert.deepEqual(c,{p_action:'attendance_review',p_payload:{id:'a1',decision:ok?'approved':'rejected',review_note:n}})],
 'hr_attendance:i1':[/ملف حضور مستورد — punches-dec.xlsx/,/240 سطر · 12 موظف · 5 غياب · 2026-12-01 ← 2026-12-19/,'hr_payroll_command',(ok,n,c)=>assert.deepEqual(c,{p_action:'attendance_import_review',p_payload:{id:'i1',decision:ok?'approved':'rejected',review_note:n}})],
 'hr_overtime:o1':[/ساعات إضافية — موظف تجريبي/,/2026-12-19 · 1 ساعة و30 دقيقة/,'hr_overtime',(ok,n,c)=>assert.deepEqual(c,{p_action:'review',p_payload:{id:'o1',approve:ok,note:n}})],
 'hr_swap:s1':[/تغطية وردية — موظف تجريبي وموظف آخر/,/2026-12-25 · رد الزميل: موافق/,'hr_shift_swap_command',(ok,n,c)=>assert.deepEqual(c,{p_action:ok?'approve':'reject',p_payload:{id:'s1',note:n}})]};
(async()=>{
 let t=await run('general_manager',fixture());
 const reqs=t.d.querySelector('[data-tri-grp-sec="requests"]');assert(reqs,'requests group');
 assert(!/نوع طلب غير معروف/.test(t.d.body.textContent));assert(!/[٠-٩]/.test(reqs.textContent),'English digits');
 for(const [k,[ti,su]] of Object.entries(EXP)){const el=item(t,k);assert(el,k+' listed');const tx=el.textContent.replace(/[\u2066\u2069]/g,'');assert.match(tx,ti,k+' title');assert.match(tx,su,k+' subject');assert(!/\u2066[^\u2069]*$/.test(el.textContent),k+' isolates closed');assert(!el.querySelector('.tri-amt'),k+' no amount');}
 const q2=item(t,'hr_request:q2');assert(!q2.querySelector('[data-tri-do="approve"]'));assert(q2.querySelector('[data-tri-do="reject"]'));assert.match(q2.querySelector('[data-tri-blocked]').textContent,/محتاج اعتماد المدير العام/);
 const own=item(t,'hr_overtime:o2');assert(!own.querySelector('[data-tri-do]')&&/لازم حد تاني/.test(own.textContent),'own row: no buttons');
 item(t,'hr_swap:s1').querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/تتغيّر الورديات في الجدول/);
 t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 for(const [k,[,,rpcName,check]] of Object.entries(EXP)){
  t=await run('general_manager',fixture());item(t,k).querySelector('[data-tri-do="approve"]').click();await submit(t,'راجعت الطلب');check(true,'راجعت الطلب',last(t,rpcName)[1]);
  t=await run('general_manager',fixture());item(t,k).querySelector('[data-tri-do="reject"]').click();await submit(t,'غير مناسب');check(false,'غير مناسب',last(t,rpcName)[1]);}
 console.log('PASS inbox hr 5a: leave / permission / mission / travel / manual attendance / attendance file / overtime / swap titled, approve / reject to each existing RPC with its own payload, blocked → «رفض» only, own row, no amount, ✕, digits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
