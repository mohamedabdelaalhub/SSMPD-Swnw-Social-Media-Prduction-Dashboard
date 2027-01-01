// ci:fast
// Owner 2026-12-07 (EMP-000008: a 20-day annual leave saved as 1 day because «الكمية» kept its default 1): in the HR request form the
// days of a leave follow the period automatically and are shown for review; a different number is refused without a written reason.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');const tick=()=>new Promise(r=>setTimeout(r,20));
(async()=>{const dom=new JSDOM('<main></main>',{url:'https://test.invalid',runScripts:'outside-only'}),w=dom.window,d=w.document;
w.SSMPDAuth={currentAdmin:{id:'reviewer'}};w.SSMPDRoles={ALL:{},hasRole:()=>false,hasAnyRole:()=>true,canModuleAction:()=>true,canSeeTab:()=>true};
const people=[{id:'p1',full_name:'موظفة اختبار',code:'EMP-T1',kind:'employee',status:'active',revision:1,leave_balance:16}];
const requests=[
  {id:'q1',person_id:'p1',kind:'leave',leave_type:'casual',from_date:'2026-12-03',to_date:'2026-12-03',units:1,note:'ظرف',status:'pending',created_by:'emp',rule_breaks:['casual_pace'],rule_break_labels:['تجاوز توزيع العارضة (يومين في الشهر و3 أيام في الربع)'],notice_reason:'طارئ'},
  {id:'q2',person_id:'p1',kind:'leave',leave_type:'sick',from_date:'2026-12-10',to_date:'2026-12-11',units:2,note:'برد',status:'pending',created_by:'emp',rule_breaks:[],rule_break_labels:[],certificate_due:'2026-11-18T10:00:00Z'}];
const calls=[];w.SSMPDDb={client:{rpc:async(fn,args)=>{calls.push([fn,args]);
  if(fn==='hr_workspace')return {data:{can_manage:true,owner_level:false,people,documents:[],attendance:[],requests,accounts:[],doctor_keys:[],employee_keys:[]}};
  if(fn==='hr_payroll_workspace')return {data:{rules:[],adjustments:[],devices:[],imports:[],services:[]}};
  return {data:null};}}};const toasts=[];w.SSMPDToast={show:m=>toasts.push(m)};
for(const f of ['hr/workforce-prices','hr/hr-payroll-workspace','hr/hr-navigation'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
w.SSMPDHumanResources.render(d.querySelector('main'));await tick();
const reqs=d.querySelector('[data-hr-section=requests]');
const pick=()=>{const s=reqs.querySelector('[name=person_for_request]');if(s&&!s.value){s.value=Array.from(s.options).find(o=>o.value).value;s.dispatchEvent(new w.Event('change',{bubbles:true}));}};
const open=async()=>{for(const n of Array.from(d.querySelectorAll('.wp-overlay')))n.remove();pick();reqs.querySelector('[data-wp=request]').click();await tick();return Array.from(d.querySelectorAll('.wp-modal form')).pop();};
const set=(f,k,v)=>{f.elements[k].value=v;f.elements[k].dispatchEvent(new w.Event('input',{bubbles:true}));f.elements[k].dispatchEvent(new w.Event('change',{bubbles:true}));};
const sent=()=>calls.filter(x=>x[0]==='hr_command'&&x[1].p_action==='request');
// 1) annual 15/11 → 4/12: the days become 20 by themselves and the line shows the period
let f=await open();f.elements.leave_type.value='annual';set(f,'from_date','2026-11-15');set(f,'to_date','2026-12-04');
const box=f.querySelector('[data-leave-days]');assert(box&&!box.hidden,'review line shown');assert.equal(f.elements.units.value,'20','units follow the period');
assert.match(box.textContent,/مدة الإجازة: من 2026-11-15 لـ 2026-12-04 = 20 يوم — هيتسجل 20 يوم/);
f.elements.note.value='ظروف عائلية';f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick();await tick();
let r=sent().pop();assert(r,'sent');assert.equal(r[1].p_payload.units,'20');assert.equal(r[1].p_payload.leave_type,'annual');
// 2) a different number without a reason → refused on the screen, nothing sent; with a reason → sent
f=await open();f.elements.leave_type.value='annual';set(f,'from_date','2026-12-20');set(f,'to_date','2026-12-24');assert.equal(f.elements.units.value,'5');
set(f,'units','4');assert.match(f.querySelector('[data-leave-days]').textContent,/الأيام المكتوبة 4.*مش زي المدة/);
f.elements.note.value='سبب';const before=sent().length;f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick();await tick();
assert.equal(sent().length,before,'not sent without a reason');assert.match(f.closest('.wp-modal').querySelector('[role=alert]').textContent,/عدد الأيام \(4\) مش زي مدة الإجازة \(5 يوم\)/);
f.elements.notice_reason.value='يوم الجمعة راحته الأسبوعية';f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick();await tick();
r=sent().pop();assert.equal(sent().length,before+1);assert.equal(r[1].p_payload.units,'4');assert.equal(r[1].p_payload.notice_reason,'يوم الجمعة راحته الأسبوعية');
// 3) not a leave (permission hours): no review line, units untouched
f=await open();f.elements.kind.value='permission';f.elements.kind.onchange();f.elements.kind.dispatchEvent(new w.Event('change',{bubbles:true}));
set(f,'units','2');assert(f.querySelector('[data-leave-days]').hidden,'no day line for a permission');
// 4) staff request #19: a leave across two years is stopped on the screen with the two periods to file; nothing sent
f=await open();f.elements.leave_type.value='annual';set(f,'from_date','2026-12-31');set(f,'to_date','2027-01-05');f.elements.note.value='سفر';
const two=/بتعدّي على سنتين.*قدّم طلبين: من 31\/12 لـ31\/12، ومن 1\/1 لـ5\/1\./;
assert.match(f.querySelector('[data-year-split]').textContent,two,'shown before sending');
const n4=sent().length;f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick();await tick();
assert.equal(sent().length,n4,'not sent');assert.match(f.closest('.wp-modal').querySelector('[role=alert]').textContent,two);
set(f,'to_date','2026-12-31');assert.equal(f.querySelector('[data-year-split]'),null,'gone once inside one year');
f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick();await tick();assert.equal(sent().length,n4+1,'one year is sent');
f=await open();
// ✕ closes the window
f.closest('.wp-modal').querySelector('header [data-close]').click();await tick();assert.equal(d.querySelectorAll('.wp-modal').length,0,'✕ closes');
dom.window.close();console.log('PASS leave units follow the period; a different number needs a written reason.');
})().catch(e=>{console.error(e);process.exit(1)});
