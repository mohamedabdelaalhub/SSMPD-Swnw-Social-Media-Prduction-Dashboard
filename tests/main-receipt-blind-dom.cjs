// ci:fast
// P4 blind receipt for handovers to the MAIN treasury (owner «موافق» 2026-12-18; server Finance 6 #1571), live mode (no practice layer):
// 1) the main custodian (FM, accountant role) on «جرد الخزينة الرئيسية»: rows without amount, «عُدّ واستلم» (shared count sheet: ✕, رجوع,
//    counted + optional note → transfer_review {id, approve:true, counted, note}), «استلمت 0» (counted 0); the refusal «افتح وردية الخزينة
//    الرئيسية باسمك» shows «افتح الوردية» which presses the box's own open button; old server (no caps) keeps «استلم» with the amount.
// 2) «للمراجعة النهاردة» / the approvals window (same itemHtml + dialog): a blind handover has no amount and NO «رفض» (owner order, hidden).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const tick=(ms=20)=>new Promise(r=>setTimeout(r,ms)),now=new Date().toISOString();
function win(html){const w=new JSDOM(html||'<div id="b"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window;Object.defineProperty(w,'crypto',{value:webcrypto});
 const loaded=[];w.SSMPDLazy={css(){return Promise.resolve();},script(l){for(const u of l){const f=u.split('?')[0];if(!loaded.includes(f)){loaded.push(f);w.eval(fs.readFileSync(f,'utf8'));}}return Promise.resolve();}};
 w.SSMPDToast={show(){},error(){}};return {w,d:w.document,loaded};}
(async()=>{
 /* ---- 1. main-treasury-count.js ---- */
 let {w,d,loaded}=win();const calls=[];let fail=null,failHint;
 const count={configured:true,register_id:'R',register:'الخزينة الرئيسية',is_custodian:true,can_review:false,open_shift:null,last_count:null,pending_reviews:0,overdue_reviews:0,pending:[],can_count:false,can_open:true};
 const pend=[{id:'T1',at:now,from:'هبة',register:'خزينة استقبال 1',end_of_shift:true,mine:false},{id:'T2',at:now,from:'مريم',register:'خزينة مريم',mine:false}];
 let caps={accept_counted:true,blind_receipt:true};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);
  if(n==='clinic_finance_main_count_status')return Promise.resolve({data:{...count,caps}});
  if(n==='clinic_finance_main_custody')return Promise.resolve({data:{configured:true,is_custodian:true,holder:{id:'fm',mine:true,since:now,name:'أ/محمود'},can_take:false,pending:caps?pend:pend.map(p=>({...p,amount:1250})),taken_from_me:[],log:[],caps}});
  if(n==='clinic_finance_treasury_command'&&fail)return Promise.resolve({error:{message:fail,hint:failHint}});
  return Promise.resolve({data:{}});}}};
 w.eval(fs.readFileSync('assets/js/finance/main-treasury-count.js','utf8'));const box=d.getElementById('b');await w.SSMPDMainCount.mount(box,{});
 const pb=box.querySelector('[data-mcu-pending]');assert.ok(pb,'«تسليمات بانتظارك» on the main box');assert.match(pb.textContent,/تسليمات بانتظارك/);
 assert.equal(pb.querySelectorAll('[data-mcu-count]').length,2);assert.equal(pb.querySelectorAll('[data-mcu-zero]').length,2);assert.ok(!pb.querySelector('[data-mcu-receive]'),'no old «استلم»');assert.ok(!/1,250|ج\.م/.test(pb.textContent.replace(/المبلغ/,'')),'no amount');
 const tr=()=>calls.filter(c=>c[0]==='clinic_finance_treasury_command').map(c=>c[1].p_payload);
 box.querySelector('[data-mcu-count="T1"]').click();await tick();assert.deepEqual(loaded,['assets/js/finance/finance-handover-inbox.js'],'sheet loads lazily');
 let sh=d.querySelector('[data-hib-sheet]');assert.ok(sh);assert.match(sh.textContent,/استلام تسليم هبة/);sh.querySelector('.modal-close').click();assert.ok(!d.querySelector('[data-hib-sheet]'),'✕ closes');
 box.querySelector('[data-mcu-count="T1"]').click();await tick();sh=d.querySelector('[data-hib-sheet]');sh.querySelector('footer [data-hib-close]').click();assert.ok(!d.querySelector('[data-hib-sheet]'),'رجوع closes');
 // refusal: no open main shift in my name → «افتح الوردية» presses the box's open button
 fail='افتح وردية الخزينة الرئيسية باسمك قبل الاستلام';box.querySelector('[data-mcu-count="T1"]').click();await tick();sh=d.querySelector('[data-hib-sheet]');
 sh.querySelector('[data-hib-counted]').value='1250';sh.querySelector('[data-hib-confirm]').click();await tick(40);
 const ob=sh.querySelector('[data-hib-open-shift]');assert.ok(ob,'«افتح الوردية» next to the refusal');ob.click();await tick(40);
 assert.ok(calls.some(c=>c[0]==='clinic_finance_open_shift'&&c[1].p_register==='R'),'it opens the main shift (existing open)');assert.ok(!d.querySelector('[data-hib-sheet]'));
 // the same refusal recognised by its hint (Finance 6: hint 'open_main_shift'), whatever the wording
 fail='Main shift required';failHint='open_main_shift';box.querySelector('[data-mcu-count="T1"]').click();await tick();sh=d.querySelector('[data-hib-sheet]');
 sh.querySelector('[data-hib-counted]').value='5';sh.querySelector('[data-hib-confirm]').click();await tick(40);assert.ok(sh.querySelector('[data-hib-open-shift]'),'hint alone shows «افتح الوردية»');sh.__close();failHint=undefined;
 fail=null;await w.SSMPDMainCount.mount(box,{});box.querySelector('[data-mcu-count="T1"]').click();await tick();sh=d.querySelector('[data-hib-sheet]');
 sh.querySelector('[data-hib-counted]').value='1250';sh.querySelector('[data-hib-note]').value='ورقة مقطوعة';sh.querySelector('[data-hib-confirm]').click();await tick(40);
 assert.deepEqual(tr().pop(),{id:'T1',approve:true,counted:1250,note:'ورقة مقطوعة'},'blind count → transfer_review with counted');
 box.querySelector('[data-mcu-zero="T2"]').click();await tick(40);assert.deepEqual(tr().pop(),{id:'T2',approve:true,counted:0,note:''},'«استلمت 0»');
 // old server: today's «استلم» with the amount
 caps=undefined;await w.SSMPDMainCount.mount(box,{});assert.ok(box.querySelector('[data-mcu-receive="T1"]'),'old server keeps «استلم»');assert.match(box.querySelector('[data-mcu-pending]').textContent,/1,250/);assert.ok(!box.querySelector('[data-mcu-count]'));

 /* ---- 2. today-review-inbox.js (also the approvals window: same itemHtml + dialog) ---- */
 ({w,d,loaded}=win('<div id="x"></div>'));const c2=[];const items=[{id:'H1',by:'زينة',at:now,blind_receipt:true,mine:false},{id:'H2',by:'مازن',at:now,amount:900,mine:false}];
 w.SSMPDAuth={currentAdmin:{id:'fm',role:'accountant'}};w.SSMPDRoles={rolesOf:a=>[a.role]};
 w.SSMPDDb={client:{rpc:(n,a)=>{c2.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:{visible:true,can_review:true,shifts:[],open_shifts:[],handovers:items,requests:[],handover_caps:{accept_counted:true,blind_receipt:true}}});return Promise.resolve({data:'ok'});}}};
 w.eval(fs.readFileSync('assets/js/today/today-review-inbox.js','utf8'));const R=w.SSMPDReviewInbox;await R.load(true);await tick();
 const host=d.getElementById('x'),it1=R.find('handover:H1'),it2=R.find('handover:H2');assert.ok(it1&&it2,'handovers listed');
 host.innerHTML=R.itemHtml(it1);assert.ok(!host.querySelector('.tri-amt'),'blind: no amount');assert.ok(!/رفض/.test(host.textContent),'no «رفض» on a blind handover to the main');
 assert.match(host.querySelector('[data-tri-blind]').textContent,/عُدّ واستلم/);assert.ok(host.querySelector('[data-tri-blind-zero]'));
 host.innerHTML=R.itemHtml(it2);assert.ok(/رفض/.test(host.textContent)&&host.querySelector('.tri-amt'),'old row unchanged');
 const tr2=()=>c2.filter(c=>c[0]==='clinic_finance_treasury_command').map(c=>c[1].p_payload);
 R.dialog(it1,true);await tick();sh=d.querySelector('[data-hib-sheet]');assert.ok(sh,'«عُدّ واستلم» → count sheet');sh.querySelector('[data-hib-counted]').value='4230';sh.querySelector('[data-hib-confirm]').click();await tick(40);
 assert.deepEqual(tr2().pop(),{id:'H1',approve:true,counted:4230,note:''});assert.ok(!d.querySelector('[data-hib-sheet]'));
 R.dialog(it1,false);await tick(40);assert.deepEqual(tr2().pop(),{id:'H1',approve:true,counted:0,note:''},'«استلمت 0» never sends a reject');
 assert.ok(!c2.some(c=>c[0]==='clinic_finance_treasury_command'&&c[1].p_payload.approve===false),'no reject call');
 console.log('main-receipt-blind-dom: ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
