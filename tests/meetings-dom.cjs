// ci:fast
// «الاجتماعات» (owner 2026-12-15): the real assets/js/content/task-meetings.js with a mocked server, per role (rule 9). Every button is clicked:
// ✕ / Esc / → on every screen, «+ ضيف ملخص اجتماع», «اقرا الملخص» (link → edge function → import), «حوّله لتشيك ليست» (pasted text),
// the owner picker, the tick, «شيل الخطوة» (asks «أكيد؟» first), «ابعت المهام» (confirm screen with who gets what → «ابعت»), the task chip
// (opens the task), «امسح الاجتماع» (asks first), «اربط حساب جوجل» / «افصل», search on a long list, the «اكتمل» notice once. Employees see
// nothing; refused calls show the server's words; digits are English.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const SRC=fs.readFileSync('assets/js/content/task-meetings.js','utf8');
const NOTES=['اجتماع في 13 ديسمبر 2026 عند الساعة 16:01 UTC','','الخطوات التالية','* [Swnw Reception] مراجعة جدول الحجوزات: تراجع حجوزات الأسبوع','* [All] حضور التدريب','','القرارات','تم التوافق','* تقليل وقت الانتظار'].join('\n');
const STEPS=[{id:'i1',kind:'step',sort_order:1,title:'مراجعة جدول الحجوزات',detail:'تراجع حجوزات الأسبوع',owner_label:'Swnw Reception',generic:false,assignee_id:'a3',assignee_name:'Swnw Reception',task_id:null,done:false,closed:false},
 {id:'i2',kind:'step',sort_order:2,title:'تصميم بوست',detail:'',owner_label:'shrouk shaltout',generic:false,assignee_id:null,task_id:null,done:false,closed:false},
 {id:'i3',kind:'step',sort_order:3,title:'حضور التدريب',detail:'',owner_label:'All',generic:true,assignee_id:null,task_id:null,done:false,closed:false},
 {id:'i4',kind:'step',sort_order:4,title:'متابعة المرضى',detail:'',owner_label:'مريم',generic:false,assignee_id:'a6',assignee_name:'مريم أحمد',task_id:'t9',task_status:'in_progress',done:false,closed:false},
 {id:'i5',kind:'agreed',sort_order:1,title:'تقليل وقت الانتظار',detail:'15 دقيقة'},{id:'i6',kind:'pending',sort_order:1,title:'ميزانية الإعلانات',detail:''}];
const MEET=x=>Object.assign({id:'m1',title:'اجتماع الإدارة',held_at:'2026-12-13T16:01:00Z',notes_url:'https://docs.google.com/document/d/1AbCdEfGhIjKlMnOp/edit',summary:'ملخص قصير',created_by_name:'سامح',completed_at:null,items:JSON.parse(JSON.stringify(STEPS))},x||{});
function mk(o){
 const dom=new JSDOM('<body></body>',{url:'https://x.test/'+(o.hash||''),runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,calls=[],toasts=[];
 w.__SSMPDMeetingsNoBoot=!o.boot;w.SSMPDAuth={currentAdmin:{id:o.id||'a2',roles:o.roles}};w.SSMPDToast={show:m=>toasts.push(m)};
 w.SSMPDRoles={hasAnyRole:(a,r)=>(a.roles||[]).some(x=>r.includes(x))};
 const ok=v=>Promise.resolve({data:v,error:null}),no=m=>Promise.resolve({data:null,error:{message:m}});
 const rpc=(n,a)=>{calls.push([n,a]);const f=(o.rpc||{})[n];if(f!==undefined)return typeof f==='function'?f(a):ok(f);return ok({ok:true});};
 const invoke=(name,{body})=>{calls.push(['fn:'+name,body]);const f=o.fn&&o.fn(body);return Promise.resolve(f||{data:{},error:null});};
 w.SSMPDDb={client:{rpc,functions:{invoke}},taskPeople:()=>{calls.push(['task_people']);return Promise.resolve([{id:'a3',name:'Swnw Reception'},{id:'a4',name:'شروق شلتوت'},{id:'a6',name:'مريم أحمد'}]);}};
 w.SSMPDOpenTask=id=>calls.push(['open_task',id]);w.SSMPDNavigate=u=>calls.push(['go',u]);
 w.eval(SRC);
 return {w,D:w.document,calls,toasts,has:(n,p)=>calls.some(c=>c[0]===n&&(!p||p(c[1]||{}))),P:()=>w.document.querySelector('[data-mtg-panel]')};
}
const btn=(P,s)=>{const b=P().querySelector(s);assert.ok(b,'button '+s);b.click();};
(async()=>{
 // 1. employees: nothing, no calls, no notice
 let t=mk({roles:['reception'],boot:true,rpc:{meeting_done_unseen:[{id:'m1',title:'x'}]}});await sleep(20);
 assert.equal(await t.w.SSMPDMeetings.open(),false);assert.equal(t.D.querySelector('[data-mtg-pop],.mtg-done'),null);assert.equal(t.calls.length,0,'no server call for an employee');

 // 2. manager: list (not linked, owner can link), long list search, ✕ / Esc
 const many=Array.from({length:8},(_,i)=>({id:'m'+i,title:i===3?'اجتماع المحتوى':'اجتماع رقم '+(i+1),held_at:'2026-12-1'+i+'T10:00:00Z',steps:6,closed:i,tasks:i?2:0,completed_at:i===6?'2026-12-15T10:00:00Z':null}));
 t=mk({roles:['super_admin'],rpc:{meeting_list:many,meeting_google_status:{linked:false,can_link:true},meeting_detail:MEET()},fn:b=>b.action==='auth_url'?{data:{url:'https://accounts.google.com/o/oauth2/v2/auth?x=1'},error:null}:null});
 let {w,D,calls,has,P}=t;assert.equal(await w.SSMPDMeetings.open(),true);
 assert.ok(!D.querySelector('[data-mtg-pop]').hidden);assert.equal(P().querySelectorAll('[data-mtg-open]').length,8);
 assert.match(P().textContent,/3 من 6/);assert.match(P().textContent,/اكتمل ✓/);assert.match(P().textContent,/2 مهمة اتبعتت/);assert.doesNotMatch(P().textContent,/[٠-٩]/,'English digits');
 const q=P().querySelector('[data-mtg-q]');assert.ok(q,'search on a long list');q.value='المحتوى';q.dispatchEvent(new w.Event('input',{bubbles:true}));
 assert.equal([...P().querySelectorAll('[data-mtg-open]')].filter(b=>!b.hidden).length,1);q.value='مش موجود';q.dispatchEvent(new w.Event('input',{bubbles:true}));assert.ok(!P().querySelector('[data-mtg-none]').hidden);
 btn(P,'[data-mtg-act="google"]');await sleep(10);assert.ok(has('fn:meeting-notes',b=>b.action==='auth_url'));assert.ok(has('go',u=>String(u).startsWith('https://accounts.google.com/')));
 btn(P,'[data-mtg-close]');assert.ok(D.querySelector('[data-mtg-pop]').hidden,'✕ closes');
 await w.SSMPDMeetings.open();P().dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));assert.ok(D.querySelector('[data-mtg-pop]').hidden,'Esc closes');
 // GM: not linked, cannot link → paste hint; linked → email, no unlink for GM
 t=mk({roles:['general_manager'],rpc:{meeting_list:[],meeting_google_status:{linked:false,can_link:false}}});await t.w.SSMPDMeetings.open();
 assert.equal(t.P().querySelector('[data-mtg-act="google"]'),null);assert.match(t.P().textContent,/الصق نص الملخص بدل اللينك/);assert.match(t.P().textContent,/مفيش اجتماعات لسه/);
 t=mk({roles:['general_manager'],rpc:{meeting_list:[],meeting_google_status:{linked:true,email:'reception@x.test',can_link:false}}});await t.w.SSMPDMeetings.open();
 assert.match(t.P().textContent,/reception@x\.test/);assert.equal(t.P().querySelector('[data-mtg-act="unlink"]'),null);
 t=mk({roles:['super_admin'],rpc:{meeting_list:[],meeting_google_status:{linked:true,email:'reception@x.test',can_link:true},meeting_google_unlink:{linked:false}}});await t.w.SSMPDMeetings.open();
 btn(t.P,'[data-mtg-act="unlink"]');await sleep(10);assert.ok(t.has('meeting_google_unlink'));assert.match(t.P().textContent,/اتفصل/);

 // 3. add by pasted text → import with the parsed steps → detail
 let imported=null;
 t=mk({roles:['general_manager'],rpc:{meeting_list:[],meeting_google_status:{linked:false,can_link:false},meeting_import:a=>{imported=a.p;return Promise.resolve({data:{id:'m1',existing:false},error:null});},meeting_detail:MEET()}});
 ({w,D,calls,has,P}=t);await w.SSMPDMeetings.open();btn(P,'[data-mtg-act="add"]');
 assert.ok(P().querySelector('[data-mtg-back]')&&P().querySelector('[data-mtg-close]'),'→ and ✕');
 btn(P,'[data-mtg-act="paste"]');assert.match(P().textContent,/الصق نص الملخص كامل الأول/);assert.ok(!has('meeting_import'));
 btn(P,'[data-mtg-act="read"]');assert.match(P().textContent,/حط لينك الملخص الأول/);
 let ta=P().querySelector('[data-mtg-text]');ta.value='كلام عادي مالوش علاقة بأي اجتماع خالص';ta.dispatchEvent(new w.Event('input',{bubbles:true}));btn(P,'[data-mtg-act="paste"]');await sleep(10);
 assert.match(P().textContent,/مالقيتش «الخطوات التالية»/);assert.ok(!has('meeting_import'),'nothing saved when nothing was found');
 ta=P().querySelector('[data-mtg-text]');ta.value=NOTES;ta.dispatchEvent(new w.Event('input',{bubbles:true}));btn(P,'[data-mtg-act="paste"]');await sleep(20);
 assert.deepEqual(JSON.parse(JSON.stringify(imported.steps.map(s=>s.owner+'|'+s.title))),['Swnw Reception|مراجعة جدول الحجوزات','All|حضور التدريب']);
 assert.equal(imported.agreed[0].title,'تقليل وقت الانتظار');assert.equal(imported.held_at,'2026-12-13T16:01:00.000Z');assert.equal(imported.doc_id,undefined);
 assert.match(P().textContent,/اتحوّل لتشيك ليست/);

 // 4. detail: order, next step, owner picker, tick, remove (asks first), task chip
 assert.deepEqual([...P().querySelectorAll('.mtg-step b')].map(b=>b.textContent),['مراجعة جدول الحجوزات','تصميم بوست','حضور التدريب','متابعة المرضى']);
 assert.ok(P().querySelectorAll('.mtg-step')[0].classList.contains('is-next'));assert.match(P().textContent,/0 من 4 خطوات خلصت/);
 assert.match(P().textContent,/اتفقنا على/);assert.match(P().textContent,/محتاجة نقاش تاني/);assert.match(P().textContent,/ميزانية الإعلانات/);
 assert.equal(P().querySelector('[data-mtg-tick="i4"]'),null,'no tick on a step with a task');assert.match(P().querySelector('[data-mtg-task="t9"]').textContent,/شغالة/);
 assert.match(P().querySelector('[data-mtg-who="i3"] option').textContent,/مش على حد بعينه/);assert.equal(P().querySelector('[data-mtg-who="i2"]').value,'');
 t.w.SSMPDDb.client.rpc=((orig)=>(n,a)=>n==='meeting_assign'?(calls.push([n,a]),Promise.resolve({data:{id:a.p_item,assignee_id:a.p_admin,assignee_name:'شروق شلتوت'},error:null})):orig(n,a))(t.w.SSMPDDb.client.rpc);
 const sel=P().querySelector('[data-mtg-who="i2"]');sel.value='a4';sel.dispatchEvent(new w.Event('change',{bubbles:true}));await sleep(10);
 assert.ok(has('meeting_assign',a=>a.p_item==='i2'&&a.p_admin==='a4'));assert.equal(P().querySelector('[data-mtg-who="i2"]').value,'a4');
 t.w.SSMPDDb.client.rpc=((orig)=>(n,a)=>n==='meeting_check'?(calls.push([n,a]),Promise.resolve({data:{id:a.p_item,done:a.p_done,complete:false},error:null})):orig(n,a))(t.w.SSMPDDb.client.rpc);
 const tk=P().querySelector('[data-mtg-tick="i3"]');tk.checked=true;tk.dispatchEvent(new w.Event('change',{bubbles:true}));await sleep(10);
 assert.ok(has('meeting_check',a=>a.p_item==='i3'&&a.p_done===true));assert.match(P().textContent,/1 من 4 خطوات خلصت/);
 btn(P,'[data-mtg-rm="i2"]');assert.ok(!has('meeting_item_remove'),'first tap only asks');assert.match(P().querySelector('[data-mtg-rm="i2"]').textContent,/أكيد/);
 btn(P,'[data-mtg-rm="i2"]');await sleep(10);assert.ok(has('meeting_item_remove',a=>a.p_item==='i2'));

 // 5. send: confirm screen lists who gets what, → goes back, «ابعت» sends with the due date
 t=mk({roles:['general_manager'],rpc:{meeting_list:[],meeting_google_status:{linked:true,can_link:false},meeting_detail:MEET(),meeting_send_tasks:{sent:1,project_id:'p1',complete:false}}});
 ({w,D,calls,has,P}=t);await w.SSMPDMeetings.open('m1');await sleep(10);
 assert.match(P().querySelector('[data-mtg-act="send"]').textContent,/ابعت المهام \(1\)/);assert.match(P().textContent,/1 خطوة لسه من غير مسؤول/);
 const due=P().querySelector('[data-mtg-due]');assert.match(due.value,/^\d{4}-\d{2}-\d{2}$/,'default due date');due.value='2026-12-20';due.dispatchEvent(new w.Event('change',{bubbles:true}));
 btn(P,'[data-mtg-act="send"]');assert.ok(!has('meeting_send_tasks'),'nothing sent before «ابعت»');assert.match(P().textContent,/Swnw Reception/);assert.match(P().textContent,/مراجعة جدول الحجوزات/);assert.match(P().textContent,/20 ديسمبر 2026/);
 btn(P,'[data-mtg-back]');assert.ok(P().querySelector('.mtg-steps'),'→ back to the checklist');
 btn(P,'[data-mtg-act="send"]');btn(P,'[data-mtg-act="send-go"]');await sleep(20);
 assert.ok(has('meeting_send_tasks',a=>a.p_meeting==='m1'&&a.p_due_at==='2026-12-20T19:00:00.000Z'));assert.match(P().textContent,/اتبعت 1 مهمة/);
 btn(P,'[data-mtg-task="t9"]');assert.ok(has('open_task',x=>x==='t9'));assert.ok(D.querySelector('[data-mtg-pop]').hidden,'opening a task closes the panel');
 // remove the meeting: asks first, tasks stay
 t.w.SSMPDDb.client.rpc=((orig)=>(n,a)=>n==='meeting_remove'?(calls.push([n,a]),Promise.resolve({data:{id:'m1',tasks_kept:1},error:null})):orig(n,a))(t.w.SSMPDDb.client.rpc);
 await w.SSMPDMeetings.open('m1');await sleep(10);btn(P,'[data-mtg-act="remove"]');assert.ok(!has('meeting_remove'));btn(P,'[data-mtg-act="remove"]');await sleep(10);
 assert.ok(has('meeting_remove'));assert.match(P().textContent,/1 مهمة فاضلين في «المهام»/);
 // complete meeting: banner + seen
 t=mk({roles:['super_admin'],rpc:{meeting_list:[],meeting_google_status:null,meeting_detail:MEET({completed_at:'2026-12-15T10:00:00Z',items:[Object.assign({},STEPS[0],{done:true,closed:true})]})}});
 await t.w.SSMPDMeetings.open('m1');await sleep(10);assert.match(t.P().textContent,/الاجتماع ده كل تفاصيله اكتملت ✓/);assert.ok(t.has('meeting_seen',a=>a.p_meeting==='m1'));
 assert.equal(t.P().querySelector('[data-mtg-act="send"]'),null,'nothing to send');

 // 6. link → edge function read → import with the doc id; a refused read shows the server's words
 imported=null;
 t=mk({roles:['general_manager'],rpc:{meeting_list:[],meeting_google_status:{linked:true,can_link:false},meeting_import:a=>{imported=a.p;return Promise.resolve({data:{id:'m1',existing:true},error:null});},meeting_detail:MEET()},
  fn:b=>b.url.includes('bad')?{data:null,error:{context:{json:async()=>({error:'الحساب المربوط مش شايف الملف ده — اعمله مشاركة مع الحساب المربوط، أو الصق نص الملخص'})}}}
   :{data:{doc_id:'1AbCdEfGhIjKlMnOp',title:'اجتماع الإدارة - 2026/12/13 16:01 GMT - ملاحظات بواسطة Gemini',created:'2026-12-13T17:00:00Z',text:NOTES},error:null}});
 ({w,D,calls,has,P}=t);await w.SSMPDMeetings.open();btn(P,'[data-mtg-act="add"]');
 let li=P().querySelector('[data-mtg-link]');li.value='https://docs.google.com/document/d/bad/edit';li.dispatchEvent(new w.Event('input',{bubbles:true}));btn(P,'[data-mtg-act="read"]');await sleep(20);
 assert.match(P().textContent,/مش شايف الملف ده/);assert.equal(imported,null);
 li=P().querySelector('[data-mtg-link]');li.value='https://docs.google.com/document/d/1AbCdEfGhIjKlMnOp/edit';li.dispatchEvent(new w.Event('input',{bubbles:true}));btn(P,'[data-mtg-act="read"]');await sleep(30);
 assert.ok(has('fn:meeting-notes',b=>b.action==='read'));assert.equal(imported.doc_id,'1AbCdEfGhIjKlMnOp');assert.equal(imported.title,'اجتماع الإدارة');assert.equal(imported.notes_url,'https://docs.google.com/document/d/1AbCdEfGhIjKlMnOp/edit');
 assert.match(P().textContent,/متضاف قبل كده/);

 // 7. refused list → panel closes with the server's words; the «اكتمل» notice once for the one who added it
 t=mk({roles:['general_manager'],rpc:{meeting_list:()=>Promise.resolve({data:null,error:{message:'الاجتماعات للمديرين بس'}})}});
 assert.equal(await t.w.SSMPDMeetings.open(),false);assert.ok(t.D.querySelector('[data-mtg-pop]').hidden);assert.deepEqual(t.toasts,['الاجتماعات للمديرين بس']);
 t=mk({roles:['general_manager'],boot:true,rpc:{meeting_done_unseen:[{id:'m1',title:'اجتماع الإدارة'}],meeting_list:[],meeting_google_status:null,meeting_detail:MEET()}});await sleep(30);
 const n=t.D.querySelector('.mtg-done');assert.ok(n);assert.match(n.textContent,/الاجتماع «اجتماع الإدارة» كل تفاصيله اكتملت ✓/);
 n.querySelector('[data-open]').click();await sleep(20);assert.ok(t.has('meeting_seen',a=>a.p_meeting==='m1'));assert.equal(t.D.querySelector('.mtg-done'),null);assert.ok(t.has('meeting_detail'));
 // back from Google: the panel opens with the result
 t=mk({roles:['super_admin'],boot:true,hash:'#meetings-google=ok&msg='+encodeURIComponent('اتربط reception@x.test'),rpc:{meeting_list:[],meeting_google_status:{linked:true,email:'reception@x.test',can_link:true}}});await sleep(30);
 assert.match(t.P().textContent,/اتربط reception@x\.test/);assert.equal(t.w.location.hash,'');assert.ok(!t.has('meeting_done_unseen'));
 console.log('PASS meetings screen: employees see nothing, list + search + progress, Google link / unlink per role, paste and link import (nothing saved when nothing found), ordered checklist with next step, owner picker, tick, remove asks first, send confirm with who gets what + due date, task chip opens the task, remove meeting asks first, complete banner + notice once, refused calls show the server words, English digits.');
})().catch(e=>{console.error(e);process.exit(1);});
