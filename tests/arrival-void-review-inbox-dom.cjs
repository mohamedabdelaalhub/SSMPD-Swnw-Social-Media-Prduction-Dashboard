// ci:fast
// Three-press visit phase 3 — «للمراجعة النهاردة» rows for «مشي من غير كشف — رجّع فلوسه» (mockup three-press-visit.html p8; server
// 20261218473000: public.clinic_review_inbox() rows source 'arrival_void' + public.clinic_finance_arrival_void_review).
// The inbox and the review RPC are answered in their EXACT shapes, with the server's permission rules (mgr = FM / GM / super admin;
// «راجعت» = finance review, never the cashier; reject needs a note ≥ 3) — so a button that the server would refuse must not show (rule 9):
//   FINANCIAL MANAGER: «راجعت» on a done return (window with an optional note — #1642's flow, merged), «وافق» / «ارفض» on a waiting one (window with ✕ — rule 10),
//     «ارفض» only when approval is blocked; the per-cashier counter (returns / cash receipts, amount) with 7 / 30 days;
//   GENERAL MANAGER: approves a waiting one;
//   ACCOUNTANT: «راجعت» only — a waiting one shows no button («الموافقة للمدير المالي أو المدير العام»);
//   the CASHIER HIMSELF (accountant who gave the money back): no button on his own return; the orange bar uses the same dialog.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8'),money=fs.readFileSync(path.join(__dirname,'..','assets','js','money-format.js'),'utf8');
const now=()=>new Date().toISOString(),tick=ms=>new Promise(r=>setTimeout(r,ms||30));
const C1='c1000000-0000-4000-8000-000000000001',C2='c2000000-0000-4000-8000-000000000002';
// the inbox wrapper's row (20261218473000) as the server builds it for `me`
function rows(role,me){const mgr=['financial_manager','general_manager','super_admin'].includes(role);
 const base=[{id:'av1',status:'done',amount:300,reason_code:'doctor_late',reason:null,cashier_id:C1,by:'موظف الاستقبال (1)',cashier_today:{count:1,amount:300},shift_id:'s1',visit_id:'v1',file_no:'P-2026-000204'},
  {id:'av2',status:'pending',amount:400,reason_code:'could_not_wait',reason:null,cashier_id:C2,by:'موظف الاستقبال (2)',cashier_today:{count:2,amount:650},shift_id:'s2',visit_id:'v2'},
  {id:'av3',status:'pending',amount:250,reason_code:'other',reason:'اضطر للسفر',cashier_id:C2,by:'موظف الاستقبال (2)',cashier_today:{count:2,amount:650},shift_id:'s3',visit_id:'v3',closed:true}];
 return base.map(x=>({source:'arrival_void',kind:'arrival_void',id:x.id,status:x.status,amount:x.amount,reason_code:x.reason_code,reason:x.reason,at:now(),visit_id:x.visit_id,shift_id:x.shift_id,cashier_id:x.cashier_id,by:x.by,file_no:x.file_no,
  doctor_saw:false,late:false,cashier_today:x.cashier_today,mine:x.cashier_id===me||(x.status==='pending'&&!mgr),actions:x.status==='pending'?['approve','reject']:['reviewed'],
  approve_blocked:x.status==='pending'&&x.closed?'وردية الموظف اتقفلت — ارفض الطلب':null,note_required:x.status==='pending',rpc:'clinic_finance_arrival_void_review',action:x.status==='pending'?'approve':'reviewed'}));}
const CASHIERS={1:[{cashier_id:C1,name:'موظف الاستقبال (1)',returns:1,amount:300,waiting:0,cash_receipts:24,ratio:0.042},{cashier_id:C2,name:'موظف الاستقبال (2)',returns:3,amount:1050,waiting:2,cash_receipts:11,ratio:0.273}],
 7:[{cashier_id:C1,name:'موظف الاستقبال (1)',returns:4,amount:1300,waiting:0,cash_receipts:160,ratio:0.025}],30:[]};
async function run(role,me){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[],toasts=[],done=new Set(),mgr=['financial_manager','general_manager','super_admin'].includes(role),rev=mgr||role==='accountant';
 w.SSMPDAuth={currentAdmin:{id:me,role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:(m,k)=>toasts.push([m,k]),error:m=>toasts.push([m,'error'])};w.eval(money);
 const refuse=(m,code)=>Promise.resolve({data:null,error:{message:m,code}});
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);
  if(n==='clinic_review_inbox')return Promise.resolve({data:{visible:true,can_review:true,treasury:null,shifts:[],open_shifts:[],handovers:[],requests:rows(role,me).filter(x=>!done.has(x.id)),counts:{total:3}},error:null});
  if(n==='clinic_finance_arrival_void_review'){const p=a.p_payload||{};
   if(!rev)return refuse('المراجعة للحسابات فقط','42501');
   if(a.p_action==='cashiers'){if(![1,7,30].includes(+p.days))return refuse('المدة 1 أو 7 أو 30 يوم');return Promise.resolve({data:{days:+p.days,cashiers:CASHIERS[p.days]},error:null});}
   const x=rows(role,me).find(r=>r.id===p.id);if(!x)return refuse('العملية غير موجودة');if(x.cashier_id===me)return refuse('لا يراجع الموظف عمليته','42501');
   if(a.p_action==='reviewed'){if(x.status!=='done')return refuse('العملية لم تتم بعد');done.add(x.id);return Promise.resolve({data:{status:'reviewed',id:x.id},error:null});}
   if(!mgr)return refuse('الموافقة للمدير المالي أو المدير العام','42501');
   if(a.p_action==='reject'){if(String(p.note||'').trim().length<3)return refuse('اكتب سبب الرفض');done.add(x.id);return Promise.resolve({data:{status:'rejected',id:x.id},error:null});}
   if(a.p_action==='approve'){if(x.approve_blocked)return refuse('وردية الموظف اللي طلب الرد اتقفلت — ارفض الطلب');done.add(x.id);return Promise.resolve({data:{status:'done',id:x.id,amount:x.amount,approved:true,message_queued:true},error:null});}
   return refuse('إجراء غير معروف');}
  return Promise.resolve({data:null,error:{message:'unexpected '+n}});}}};
 w.eval(src);for(let i=0;i<60&&!w.document.querySelector('[data-review-inbox]');i++)await tick(20);
 const d=w.document,box=d.querySelector('[data-review-inbox]');assert(box,role+': inbox mounted');
 d.querySelector('[data-tri-fold-toggle]').click();
 for(let i=0;i<60&&!d.querySelector('[data-tri-grp="av"]');i++)await tick(20);
 for(const g of ['requests','av']){const b=d.querySelector('[data-tri-grp="'+g+'"]');if(b&&b.getAttribute('aria-expanded')!=='true')b.click();}
 return {w,d,calls,toasts,item:id=>d.querySelector('[data-tri-item="arrival_void:'+id+'"]')};
}
const last=(t,act)=>t.calls.filter(c=>c[0]==='clinic_finance_arrival_void_review'&&(!act||c[1].p_action===act)).pop();
(async()=>{
 // ── FINANCIAL MANAGER ──
 let t=await run('financial_manager','f0000000-0000-4000-8000-00000000000f'),d=t.d;
 const i1=t.item('av1'),i2=t.item('av2'),i3=t.item('av3');assert(i1&&i2&&i3,'three rows');
 assert.match(i1.textContent,/رُدّ مبلغ — للمراجعة/);assert.match(i1.textContent,/تأخّر الطبيب/);assert.match(i1.textContent,/موظف الاستقبال \(1\)/);assert.match(i1.textContent,/300/);
 assert.equal(i1.querySelector('[data-tri-av-ok]').textContent,'لم تُنفَّذ أي خدمة ✓');assert.match(i1.textContent,/ملف P-2026-000204/,'file_no from the inbox row');assert(!/ملف /.test(i2.textContent.replace(/ملفات/g,'')),'no file_no → no «ملف» line');
 assert.match(i2.textContent,/رد مبلغ — بانتظار الاعتماد/);assert.match(i2.textContent,/ردود اليوم: 2 بإجمالي 650/);assert.match(i3.textContent,/اضطر للسفر/);
 assert.deepEqual([...i1.querySelectorAll('.tri-acts .btn')].map(b=>b.textContent),['راجعت','تفاصيل']);
 assert.deepEqual([...i2.querySelectorAll('.tri-acts .btn')].map(b=>b.textContent),['وافق','ارفض','تفاصيل']);
 assert.deepEqual([...i3.querySelectorAll('.tri-acts .btn')].map(b=>b.textContent),['رفض','تفاصيل'],'blocked approval → only «ارفض» (rule 9)');assert.match(i3.textContent,/وردية الموظف اتقفلت — ارفض الطلب/);
 assert.equal(d.querySelector('[data-tri-chip="ret"] b').textContent,'3','in the «مرتجعات» chip');
 // the per-cashier counter (p8)
 const av=d.querySelector('[data-tri-grp-sec="av"]');assert(av,'counter section');assert.match(av.textContent,/ردود المبالغ — مشي من غير كشف/);
 const tr=[...av.querySelectorAll('[data-tri-av-table] tbody tr')].map(r=>[...r.cells].map(c=>c.textContent));
 assert.deepEqual(JSON.parse(JSON.stringify(tr)),[['موظف الاستقبال (1)','1 / 24','300'],['موظف الاستقبال (2)2 ينتظر الموافقة','3 / 11','1,050']]);
 assert(av.querySelectorAll('[data-tri-av-table] tbody tr')[1].cells[1].classList.contains('tri-neg'),'a cashier with 3 returns is red');
 assert.deepEqual(last(t,'cashiers')[1],{p_action:'cashiers',p_payload:{days:1},p_token:null});
 av.querySelector('[data-tri-av-days="7"]').click();for(let i=0;i<40&&!/1,300/.test(d.querySelector('[data-tri-grp-sec="av"]').textContent);i++)await tick(20);
 assert.deepEqual(last(t,'cashiers')[1].p_payload,{days:7});assert.equal(d.querySelector('[data-tri-av-days="7"]').getAttribute('aria-pressed'),'true');assert.match(d.querySelector('[data-tri-grp-sec="av"]').textContent,/4 \/ 160/);
 d.querySelector('[data-tri-av-days="30"]').click();for(let i=0;i<40&&!d.querySelector('[data-tri-av-empty]');i++)await tick(20);
 assert.equal(d.querySelector('[data-tri-av-empty]').textContent,'لا توجد ردود في هذه الفترة');d.querySelector('[data-tri-av-days="1"]').click();for(let i=0;i<40&&!/1 \/ 24/.test(d.querySelector('[data-tri-grp-sec="av"]').textContent);i++)await tick(20);
 // «راجعت»: a window (✕) with an optional note → 'reviewed' {id, note}
 t.item('av1').querySelector('[data-tri-av-reviewed]').click();let rm=d.querySelector('.tri-modal');assert(rm&&rm.querySelector('[data-tri-x]'),'«راجعت» window with ✕');assert.match(rm.textContent,/لا يغيّر أي مبلغ/);
 rm.querySelector('form').elements.note.value='تمام راجعت';rm.querySelector('form').dispatchEvent(new t.w.Event('submit',{cancelable:true}));for(let i=0;i<40&&t.item('av1');i++)await tick(20);
 assert.deepEqual(last(t,'reviewed')[1].p_payload,{id:'av1',note:'تمام راجعت'});assert.match(last(t,'reviewed')[1].p_token,/^[0-9a-f-]{36}$/);
 assert(!t.item('av1'),'reviewed row leaves the list');
 // «ارفض»: a window with ✕ (rule 10) and a mandatory note → 'reject' {id, note}
 t.item('av2').querySelector('[data-tri-do="reject"]').click();let m=d.querySelector('.tri-modal');assert(m,'reject window');assert(m.querySelector('[data-tri-x]'),'✕');assert.match(m.textContent,/ارفض — رد مبلغ — بانتظار الاعتماد/);
 m.querySelector('[data-tri-x]').click();assert(!d.querySelector('.tri-modal'),'✕ closes');assert(!last(t,'reject'),'nothing sent');
 t.item('av3').querySelector('[data-tri-do="reject"]').click();m=d.querySelector('.tri-modal');const f=m.querySelector('form');f.elements.note.value='لا';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 assert(!m.querySelector('[data-tri-err]').hidden,'short note refused on the screen');assert(!last(t,'reject'));
 f.elements.note.value='الوردية اتقفلت';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));for(let i=0;i<40&&t.item('av3');i++)await tick(20);
 assert.deepEqual(last(t,'reject')[1].p_payload,{id:'av3',note:'الوردية اتقفلت'});assert(!t.item('av3'));
 // «وافق» → 'approve' {id, note}
 t.item('av2').querySelector('[data-tri-do="approve"]').click();m=d.querySelector('.tri-modal');assert.match(m.textContent,/يُرَدّ المبلغ المحسوب على السيرفر من درج الكاشير نفسه/);
 m.querySelector('form').elements.note.value='موافق — تأخر الطبيب فعلاً';m.querySelector('form').dispatchEvent(new t.w.Event('submit',{cancelable:true}));for(let i=0;i<40&&t.item('av2');i++)await tick(20);
 assert.deepEqual(last(t,'approve')[1].p_payload,{id:'av2',note:'موافق — تأخر الطبيب فعلاً'});assert(!t.item('av2'));
 assert(!t.calls.some(c=>c[0]==='clinic_finance_arrival_void_review'&&/refuse/.test(JSON.stringify(c))));
 assert(!/[٠-٩]/.test(d.querySelector('[data-review-inbox]').textContent),'English digits');
 t.w.SSMPDReviewInbox.stop();t.w.close();

 // ── GENERAL MANAGER approves ──
 t=await run('general_manager','90000000-0000-4000-8000-000000000009');
 assert.deepEqual([...t.item('av2').querySelectorAll('.tri-acts .btn')].map(b=>b.textContent),['وافق','ارفض','تفاصيل']);
 t.item('av2').querySelector('[data-tri-do="approve"]').click();let g=t.d.querySelector('.tri-modal form');g.elements.note.value='موافق';g.dispatchEvent(new t.w.Event('submit',{cancelable:true}));for(let i=0;i<40&&t.item('av2');i++)await tick(20);
 assert.deepEqual(last(t,'approve')[1].p_payload,{id:'av2',note:'موافق'});assert(!t.item('av2'),'approved as GM');
 t.w.SSMPDReviewInbox.stop();t.w.close();

 // ── ACCOUNTANT: «راجعت» only, no approval buttons ──
 t=await run('accountant','a0000000-0000-4000-8000-00000000000a');
 assert.deepEqual([...t.item('av1').querySelectorAll('.tri-acts .btn')].map(b=>b.textContent),['راجعت','تفاصيل']);
 for(const k of ['av2','av3']){assert.equal(t.item(k).querySelector('[data-tri-do]'),null,'no approve / reject for the accountant ('+k+')');assert.match(t.item(k).textContent,/الموافقة للمدير المالي أو المدير العام/);}
 // through the orange bar's path (SSMPDReviewInbox.dialog) — «راجعت» works the same
 t.w.SSMPDReviewInbox.dialog(t.w.SSMPDReviewInbox.find('arrival_void:av1'),true);{const af=t.d.querySelector('.tri-modal form');af.elements.note.value='راجعت';af.dispatchEvent(new t.w.Event('submit',{cancelable:true}));}for(let i=0;i<40&&t.item('av1');i++)await tick(20);
 assert.deepEqual(last(t,'reviewed')[1].p_payload,{id:'av1',note:'راجعت'});assert(!t.item('av1'),'reviewed as accountant');
 assert.equal(t.w.SSMPDReviewInbox.actionable(t.w.SSMPDReviewInbox.find('arrival_void:av2')),false,'not counted as waiting for the accountant');
 t.w.SSMPDReviewInbox.stop();t.w.close();

 // ── the CASHIER himself (an accountant who gave the money back): no button on his own return ──
 t=await run('accountant',C1);
 assert.equal(t.item('av1').querySelector('[data-tri-do]'),null,'no «راجعت» on his own return');assert.match(t.item('av1').textContent,/عمليتك — يراجعها غيرك/);
 t.w.SSMPDReviewInbox.stop();t.w.close();

 // ── reception: no inbox, no counter call ──
 const dom=new JSDOM('<!doctype html><body><div data-journey-root></div></body>',{runScripts:'outside-only',url:'https://ssmpd.test/'}),rw=dom.window,rc=[];
 rw.SSMPDAuth={currentAdmin:{id:C1,role:'reception'}};rw.SSMPDRoles={rolesOf:a=>[a.role]};rw.SSMPDDb={client:{rpc:(n,a)=>{rc.push(n);return Promise.resolve({data:null,error:null});}}};rw.eval(money);rw.eval(src);await tick(60);
 assert(!rw.document.querySelector('[data-review-inbox]'));assert(!rc.includes('clinic_finance_arrival_void_review'),'no counter read for reception (the narrow inbox read of #1654 is allowed)');rw.SSMPDReviewInbox.stop();rw.close();
 console.log('PASS arrival-void review inbox: rows «رد مبلغ» + «لم تُنفَّذ أي خدمة ✓» + reason / cashier today; FM: «راجعت» (window, optional note → reviewed), «وافق» / «ارفض» (window ✕, note) → approve / reject, blocked → only «ارفض»; per-cashier counter 1 / 7 / 30 (returns / cash receipts, red ≥ 3); GM approves; accountant «راجعت» only (also via the orange bar dialog); the cashier sees no button on his own; reception nothing.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
