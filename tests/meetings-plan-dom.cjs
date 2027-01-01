// ci:fast
// «الاجتماعات» الجزء التاني (owner 2026-12-15, the approved sample screens 1, 2, 3, 6): the real task-meetings.js + task-meetings-plan.js
// with a mocked server, per role (rule 9). Every button: «+ حدد اجتماع جديد», the form (team chips, typed search, ✕ on a person, the
// Gemini switch, checks before saving, Egypt time → UTC, the Meet link pasted or made from the linked Google account, the event removed again
// when saving fails), the meeting screen (who comes / apologised and why / joined and how late; «عدّل»; «الغي الاجتماع» asks first and
// removes the Google event; after the end «+ ضيف ملخص الاجتماع ده» links the new summary, «اربط الملخص»; «الاجتماع الجاي»), the follow-up
// inside a summary («فكّر المتأخرين», «افتح كل المهام», «حدد الاجتماع الجاي»), and for every employee: corner cards (✕ / «رد على الدعوة»),
// the invite («هحضر», «معتذر» needs a reason), «الاجتماع بدأ دلوقتي» («ادخل الاجتماع» opens Meet, «هتأخر 5 دقايق», ✕ = 5 minutes,
// «مش هقدر أحضر» needs a reason, the Gemini hint only for the organizer / managers), device notifications only when allowed and hidden.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const A=fs.readFileSync('assets/js/content/task-meetings.js','utf8'),B=fs.readFileSync('assets/js/content/task-meetings-plan.js','utf8');
const MEETURL='https://meet.google.com/abc-defg-hij';
const PEOPLE=[{id:'a1',name:'محمد عبدالعال',roles:['super_admin']},{id:'a2',name:'سامح',roles:['general_manager']},{id:'a3',name:'مريم',roles:['reception','nursing']},
 {id:'a4',name:'هبة',roles:['reception']},{id:'a5',name:'شروق',roles:['designer']},{id:'a6',name:'زينة',roles:['content']}];
const OPT={me:'a2',people:PEOPLE,carry:{meeting_id:'m1',title:'اجتماع 13',open:5,pending:['ميزانية الإعلانات']},last:null};
const SCH=x=>Object.assign({id:'s1',title:'اجتماع المقترحات',kind:'proposals',kind_txt:'مقترحات',starts_at:'2026-12-27T16:00:00Z',ends_at:'2026-12-27T17:00:00Z',duration_min:60,repeat:'biweekly',
 meet_url:MEETURL,agenda:['الباقات','الاستقبال'],gemini:true,status:'scheduled',calendar_event_id:null,when_txt:'الأحد 27 ديسمبر · 6:00 م',started:false,ended:false,summary_id:null,
 created_by:'a2',created_by_name:'سامح',invited:4,yes:2,no:1,joined:0,carry:{meeting_id:'m1',open:5,pending:[]},
 invites:[{admin_id:'a2',name:'سامح',organizer:true,rsvp:'yes'},{admin_id:'a3',name:'مريم',rsvp:'no',rsvp_reason:'عندي كشف'},{admin_id:'a4',name:'هبة',rsvp:'yes',joined_at:'2026-12-27T16:07:00Z',late_min:7},
  {admin_id:'a5',name:'شروق',rsvp:'none'}],summary:null,next:null},x||{});
function mk(o){
 const dom=new JSDOM('<body></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,calls=[],toasts=[],notes=[];
 w.__SSMPDMeetingsNoBoot=!o.boot;w.SSMPDAuth={currentAdmin:{id:o.id||'a2',roles:o.roles}};w.SSMPDToast={show:m=>toasts.push(m)};
 w.SSMPDRoles={hasAnyRole:(a,r)=>(a.roles||[]).some(x=>r.includes(x)),label:r=>({reception:'الاستقبال',nursing:'التمريض',designer:'التصميم'})[r]||r};
 const ok=v=>Promise.resolve({data:v,error:null});
 const rpc=(n,a)=>{calls.push([n,a]);const f=(o.rpc||{})[n];if(f!==undefined)return typeof f==='function'?f(a):ok(JSON.parse(JSON.stringify(f)));return ok({ok:true});};
 const invoke=(name,{body})=>{calls.push(['fn:'+name,body]);const f=o.fn&&o.fn(body);return Promise.resolve(f||{data:{},error:null});};
 w.SSMPDDb={client:{rpc,functions:{invoke}},taskPeople:()=>Promise.resolve(PEOPLE.map(p=>({id:p.id,name:p.name})))};
 w.SSMPDOpenTask=id=>calls.push(['open_task',id]);w.SSMPDNavigate=u=>calls.push(['go',u]);
 const tabs=[];w.open=(u)=>{const t={closed:false,opener:{},location:{href:u}};tabs.push(t);return t;};
 w.Notification=function(t,opt){notes.push([t,opt.body]);this.close=()=>{};};w.Notification.permission=o.perm||'default';w.Notification.requestPermission=()=>{w.Notification.permission='granted';return Promise.resolve('granted');};
 if(o.hidden)Object.defineProperty(w.document,'hidden',{get:()=>true});
 w.eval(A);w.eval(B);
 return {w,D:w.document,calls,toasts,notes,tabs,has:(n,p)=>calls.some(c=>c[0]===n&&(!p||p(c[1]||{}))),last:n=>calls.filter(c=>c[0]===n).pop(),P:()=>w.document.querySelector('[data-mtg-panel]')};
}
const click=(root,s)=>{const b=root.querySelector(s);assert.ok(b,'button '+s);b.click();};
const type=(w,el,v,ev)=>{el.value=v;el.dispatchEvent(new w.Event(ev||'input',{bubbles:true}));};
(async()=>{
 // Egypt time → UTC (winter +2, summer +3), read back
 let t=mk({roles:['general_manager']});const X=t.w.SSMPDMeetings._plan;
 assert.equal(X.fromCairo('2026-12-27','18:00'),'2026-12-27T16:00:00.000Z');assert.equal(X.fromCairo('2026-07-10','18:00'),'2026-07-10T15:00:00.000Z');
 assert.deepEqual(JSON.parse(JSON.stringify(X.cairoParts('2026-12-27T16:00:00Z'))),{day:'2026-12-27',time:'18:00'});assert.equal(X.fromCairo('','18:00'),null);

 // 1. manager: the list shows the upcoming meetings first
 const MGR={meeting_list:[{id:'m1',title:'اجتماع 13',held_at:'2026-12-13T16:00:00Z',steps:6,closed:2,tasks:4}],meeting_google_status:{linked:false,can_link:false},
  meeting_schedules:[SCH(),SCH({id:'s2',title:'اجتماع قديم',started:true,ended:true,summary_id:null,repeat:'none'}),SCH({id:'s3',title:'اجتماع ملغي',status:'cancelled',repeat:'none'})],
  meeting_schedule_options:OPT,meeting_schedule_detail:a=>Promise.resolve({data:SCH(a.p_id==='s2'?{id:'s2',started:true,ended:true,repeat:'none',next:{id:'s9',when_txt:'الأحد 10 يناير · 6:00 م'}}:{}),error:null}),
  meeting_schedule_save:{id:'s1',invited:4,notified:3,moved:false,added:0},meeting_schedule_cancel:{id:'s1',cancelled:true,notified:3,calendar_event_id:'ev12345'}};
 t=mk({roles:['general_manager'],rpc:MGR});let {w,D,P,has,last}=t;
 assert.equal(await w.SSMPDMeetings.open(),true);
 let txt=P().textContent;assert.match(txt,/الاجتماعات الجاية/);assert.match(txt,/2 من 4 هيحضروا/);assert.match(txt,/خلص · اربط الملخص/);assert.match(txt,/اتلغى/);assert.match(txt,/كل أسبوعين/);
 assert.match(txt,/ملخصات الاجتماعات/);assert.ok(txt.indexOf('الاجتماعات الجاية')<txt.indexOf('ملخصات الاجتماعات'));assert.doesNotMatch(txt,/[٠-٩]/);

 // 2. the form (screen 1)
 click(P(),'[data-mtg-act="plan-new"]');await sleep(5);
 assert.ok(P().querySelector('[data-mtg-back]')&&P().querySelector('[data-mtg-close]'),'→ and ✕');
 txt=P().textContent;assert.match(txt,/اجتماع جديد/);assert.match(txt,/متابعة اللي فات \(5 لسه مفتوحة، و1 محتاجة نقاش\)/);assert.match(txt,/المدعوين \(1\)/);assert.match(txt,/سامح \(إنت\)/);
 assert.match(txt,/الصق|meet\.google\.com/);assert.ok(P().querySelector('[data-mtgp-gemini]').checked);
 click(P(),'[data-mtg-act="plan-save"]');assert.match(P().textContent,/اكتب عنوان الاجتماع/);
 type(w,P().querySelector('[data-mtgp="title"]'),'اجتماع المقترحات');click(P(),'[data-mtg-act="plan-save"]');assert.match(P().textContent,/اختار مين المدعوين/);
 // team chip adds both reception people; again removes them; typed search adds one; ✕ removes
 click(P(),'[data-mtg-group="reception"]');assert.match(P().textContent,/المدعوين \(3\)/);assert.match(P().textContent,/فريق الاستقبال \(2\)/);
 click(P(),'[data-mtg-group="reception"]');assert.match(P().textContent,/المدعوين \(1\)/);click(P(),'[data-mtg-group="reception"]');
 type(w,P().querySelector('[data-mtgp-q]'),'شرو');assert.equal(D.activeElement.getAttribute('data-mtgp-q'),'','search keeps focus');click(P(),'[data-mtg-who-add="a5"]');assert.match(P().textContent,/المدعوين \(4\)/);
 type(w,P().querySelector('[data-mtgp-q]'),'مش موجود');assert.match(P().textContent,/مفيش حد بالاسم ده/);type(w,P().querySelector('[data-mtgp-q]'),'');
 click(P(),'[data-mtg-unwho="a4"]');assert.match(P().textContent,/المدعوين \(3\)/);assert.equal(P().querySelector('[data-mtg-unwho="a2"]'),null,'the organizer stays');
 const realNow=Date.now;w.Date.now=()=>new Date('2026-12-20T10:00:00Z').getTime(); // the meeting below is on 2026-12-27
 type(w,P().querySelector('[data-mtgp="day"]'),'2026-12-27','change');type(w,P().querySelector('[data-mtgp="time"]'),'18:00','change');
 type(w,P().querySelector('[data-mtgp="agenda"]'),'الباقات\n\nالاستقبال');type(w,P().querySelector('[data-mtgp="kind"]'),'proposals','change');type(w,P().querySelector('[data-mtgp="repeat"]'),'biweekly','change');
 click(P(),'[data-mtg-act="plan-save"]');assert.match(P().textContent,/الصق لينك جوجل ميت/,'no Google link → the Meet link is needed');
 type(w,P().querySelector('[data-mtgp="meet"]'),'https://zoom.us/j/1');click(P(),'[data-mtg-act="plan-save"]');assert.match(P().textContent,/لازم يكون لينك جوجل ميت/);
 type(w,P().querySelector('[data-mtgp="meet"]'),MEETURL);const g=P().querySelector('[data-mtgp-gemini]');g.checked=false;g.dispatchEvent(new w.Event('change',{bubbles:true}));
 type(w,P().querySelector('[data-mtgp="day"]'),'2020-01-01','change');click(P(),'[data-mtg-act="plan-save"]');assert.match(P().textContent,/الميعاد ده فات/);
 type(w,P().querySelector('[data-mtgp="day"]'),'2026-12-27','change');
 click(P(),'[data-mtg-act="plan-save"]');await sleep(10);w.Date.now=realNow;
 let sv=JSON.parse(JSON.stringify(last('meeting_schedule_save')[1].p));
 assert.deepEqual(sv.invitees.slice().sort(),['a2','a3','a5']);delete sv.invitees;
 assert.deepEqual(sv,{id:null,title:'اجتماع المقترحات',kind:'proposals',starts_at:'2026-12-27T16:00:00.000Z',duration_min:60,repeat:'biweekly',meet_url:MEETURL,calendar_event_id:null,
  agenda:['الباقات','الاستقبال'],gemini:false});assert.ok(!has('fn:meeting-notes'),'no Google call when not linked');

 // 3. the meeting screen: who comes, who apologised and why, joined and how late
 txt=P().textContent;assert.match(txt,/اتبعتت الدعوات لـ 3 شخص/);assert.match(txt,/✗ معتذر: عندي كشف/);assert.match(txt,/✓ دخل .* · اتأخر 7 دقيقة/);assert.match(txt,/لسه ما ردّش/);
 assert.match(txt,/\(اللي حدده\)/);assert.match(txt,/متابعة اللي فات \(5 لسه مفتوحة\)/);assert.ok(P().querySelector('[data-mtg-meet]').getAttribute('href')===MEETURL);
 click(P(),'[data-mtg-act="plan-edit"]');await sleep(5);assert.match(P().textContent,/تعديل الاجتماع/);assert.equal(P().querySelector('[data-mtgp="title"]').value,'اجتماع المقترحات');
 assert.equal(P().querySelector('[data-mtgp="time"]').value,'18:00');assert.match(P().querySelector('[data-mtg-act="plan-save"]').textContent,/احفظ التعديل/);
 click(P(),'[data-mtg-back]');await sleep(5);click(P(),'[data-mtg-plan="s1"]');await sleep(5);
 click(P(),'[data-mtg-act="plan-cancel"]');assert.ok(!has('meeting_schedule_cancel'),'asks first');assert.match(P().textContent,/أكيد؟/);
 click(P(),'[data-mtg-act="plan-cancel"]');await sleep(10);assert.ok(has('meeting_schedule_cancel',a=>a.p_id==='s1'));assert.ok(has('fn:meeting-notes',b=>b.action==='meet_cancel'&&b.event_id==='ev12345'));
 assert.match(P().textContent,/اتلغى واتبلّغ 3 شخص/);
 // after the end: add a summary for it (links after the import), or link one, and the next meeting
 click(P(),'[data-mtg-back]');await sleep(5);click(P(),'[data-mtg-plan="s2"]');await sleep(5);
 assert.match(P().textContent,/الاجتماع الجاي: الأحد 10 يناير/);assert.equal(P().querySelector('[data-mtg-act="plan-edit"]'),null,'no edit after the end');
 click(P(),'[data-mtg-act="plan-link"]');assert.match(P().textContent,/اختار الملخص الأول/);
 type(w,P().querySelector('[data-mtgp-link]'),'m1','change');click(P(),'[data-mtg-act="plan-link"]');await sleep(10);assert.ok(has('meeting_schedule_link',a=>a.p_schedule==='s2'&&a.p_meeting==='m1'));
 click(P(),'[data-mtg-act="plan-add-summary"]');assert.ok(P().querySelector('[data-mtg-act="paste"]'),'the add screen of part 1');
 t.calls.length=0;

 // 4. Google linked: an empty link makes the Meet link + calendar event; a failed save removes it again
 let fail=true;
 t=mk({roles:['super_admin'],id:'a1',rpc:Object.assign({},MGR,{meeting_google_status:{linked:true,email:'r@x.test',can_link:true},meeting_schedule_options:Object.assign({},OPT,{me:'a1'}),
   meeting_schedule_save:a=>fail?Promise.resolve({data:null,error:{message:'اختار مين المدعوين'}}):Promise.resolve({data:{id:'s1',notified:2},error:null})}),
   fn:b=>b.action==='meet'?{data:{meet_url:MEETURL,event_id:'ev999'},error:null}:null});
 ({w,P,has,last}=t);await w.SSMPDMeetings.open();click(P(),'[data-mtg-act="plan-new"]');await sleep(5);
 assert.match(P().textContent,/سيبه فاضي ويتعمل لينك جوجل ميت لوحده/);
 type(w,P().querySelector('[data-mtgp="title"]'),'اجتماع التدريب');type(w,P().querySelector('[data-mtgp-q]'),'زين');click(P(),'[data-mtg-who-add="a6"]');
 click(P(),'[data-mtg-act="plan-save"]');await sleep(15);
 assert.ok(has('fn:meeting-notes',b=>b.action==='meet'&&b.invitees.includes('a6')&&b.event_id===null));assert.ok(has('fn:meeting-notes',b=>b.action==='meet_cancel'&&b.event_id==='ev999'),'failed save → event removed');
 assert.match(P().textContent,/اختار مين المدعوين/);
 fail=false;click(P(),'[data-mtg-act="plan-save"]');await sleep(15);assert.equal(last('meeting_schedule_save')[1].p.meet_url,MEETURL);assert.equal(last('meeting_schedule_save')[1].p.calendar_event_id,'ev999');

 // 5. follow-up inside a summary (screen 6)
 const past='2026-12-01T10:00:00Z',fut='2099-01-01T10:00:00Z';
 const SUM={id:'m1',title:'اجتماع 13',held_at:'2026-12-13T16:00:00Z',completed_at:null,items:[
  {id:'i1',kind:'step',title:'خطوة 1',assignee_id:'a3',assignee_name:'مريم',task_id:'t1',task_status:'done',task_due_at:past,closed:true},
  {id:'i2',kind:'step',title:'خطوة 2',assignee_id:'a3',assignee_name:'مريم',task_id:'t2',task_status:'in_progress',task_due_at:past,closed:false},
  {id:'i3',kind:'step',title:'خطوة 3',assignee_id:'a5',assignee_name:'شروق',task_id:'t3',task_status:'in_progress',task_due_at:fut,closed:false}]};
 t=mk({roles:['general_manager'],rpc:Object.assign({},MGR,{meeting_schedules:[SCH()],meeting_detail:SUM,meeting_nudge_late:{sent:1}})});({w,P,has}=t);
 await w.SSMPDMeetings.open('m1');await sleep(5);txt=P().textContent;
 assert.match(txt,/المتابعة/);assert.match(txt,/1 خلصت/);assert.match(txt,/1 شغالة/);assert.match(txt,/1 متأخرة/);assert.match(txt,/مريم1 من 2 · 1 متأخرة/);assert.match(txt,/شروق0 من 1/);
 assert.match(txt,/الاجتماع الجاي: الأحد 27 ديسمبر/);
 click(P(),'[data-mtg-nudge="m1"]');await sleep(5);assert.ok(has('meeting_nudge_late',a=>a.p_meeting==='m1'));assert.match(P().textContent,/اتبعت تذكير لـ 1 مهمة متأخرة/);
 click(P(),'[data-mtg-all-tasks]');assert.ok(has('open_task'));assert.ok(t.D.querySelector('[data-mtg-pop]').hidden);
 t=mk({roles:['general_manager'],rpc:Object.assign({},MGR,{meeting_schedules:[],meeting_detail:SUM})});await t.w.SSMPDMeetings.open('m1');await sleep(5);
 click(t.P(),'[data-mtg-act="plan-new"]');await sleep(5);assert.match(t.P().textContent,/اجتماع جديد/);

 // 6. employees: no managers' panel; corner cards, the invite, the live popup
 const MY={notices:[{id:'n1',kind:'invite',message:'عندك اجتماع مع الإدارة: «اجتماع المقترحات» الأحد 27 ديسمبر · 6:00 م',schedule_id:'s1',rsvp:'none'},
   {id:'n2',kind:'cancelled',message:'اتلغى اجتماع «قديم».',schedule_id:'s3',rsvp:'yes'}],live:[]};
 const INV=x=>Object.assign(SCH(),{invited_me:true,mine:{rsvp:'none'}},x||{});
 let inv=INV();
 t=mk({roles:['reception'],id:'a3',boot:true,rpc:{meeting_my:MY,meeting_invite:()=>Promise.resolve({data:JSON.parse(JSON.stringify(inv)),error:null}),
   meeting_rsvp:a=>{inv.mine={rsvp:a.p_yes?'yes':'no',rsvp_reason:a.p_reason};return Promise.resolve({data:{rsvp:'x'},error:null});}}});
 ({w,D,has}=t);await sleep(30);
 assert.equal(await w.SSMPDMeetings.open(),false,'no managers panel');assert.ok(!has('meeting_schedules'));
 let cards=D.querySelectorAll('[data-mtgn]');assert.equal(cards.length,2);assert.match(cards[0].textContent,/رد على الدعوة/);assert.equal(cards[1].querySelector('[data-go]'),null,'cancelled: no button');
 click(cards[1],'[data-x]');await sleep(5);assert.ok(has('meeting_notice_done',a=>a.p_ids[0]==='n2'));assert.equal(D.querySelectorAll('[data-mtgn]').length,1);
 await w.SSMPDMeetings.poll();assert.equal(D.querySelectorAll('[data-mtgn]').length,1,'a card shows once');
 click(D.querySelector('[data-mtgn="n1"]'),'[data-go]');await sleep(10);
 let m=D.querySelector('[data-mtgi]');assert.ok(m&&!m.hidden);txt=m.textContent;
 assert.match(txt,/عندك اجتماع مع الإدارة/);assert.match(txt,/الأحد 27 ديسمبر · 6:00 م \(60 دقيقة\)/);assert.match(txt,/من سامح · 4 مدعوين/);assert.match(txt,/الباقات/);
 click(m,'[data-mtgi-perm]');await sleep(5);assert.equal(w.Notification.permission,'granted');assert.equal(m.querySelector('[data-mtgi-perm]'),null);
 click(m,'[data-mtgi-no]');assert.ok(m.querySelector('[data-mtgi-why]'));click(m,'[data-mtgi-no-go]');assert.match(m.textContent,/اكتب سبب الاعتذار/);assert.ok(!has('meeting_rsvp'));
 type(w,m.querySelector('[data-mtgi-why]'),'عندي كشف');click(m,'[data-mtgi-no-go]');await sleep(10);
 assert.ok(has('meeting_rsvp',a=>a.p_yes===false&&a.p_reason==='عندي كشف'));assert.match(m.textContent,/إنت معتذر: عندي كشف/);
 click(m,'[data-mtgi-yes]');await sleep(10);assert.ok(has('meeting_rsvp',a=>a.p_yes===true));assert.match(m.textContent,/إنت قلت هتحضر/);
 click(m,'.mtg-icon[data-mtgi-x]');assert.ok(m.hidden,'✕ closes');
 // the bell → the invite
 w.SSMPDMeetings.openInvite('s1');await sleep(5);assert.ok(!D.querySelector('[data-mtgi]').hidden);

 // 7. «الاجتماع بدأ دلوقتي» (screen 3)
 const LIVE={id:'s1',title:'اجتماع المقترحات',time_txt:'6:00 م',meet_url:MEETURL,organizer:false,organizer_name:'سامح',invited:7,inside:4};
 let my={notices:[],live:[LIVE]};
 t=mk({roles:['reception'],id:'a3',boot:true,perm:'granted',hidden:true,rpc:{meeting_my:()=>Promise.resolve({data:JSON.parse(JSON.stringify(my)),error:null}),meeting_join:{meet_url:MEETURL}}});
 ({w,D,has}=t);await sleep(30);
 let L=D.querySelector('[data-mtgl]');assert.ok(L&&!L.hidden);txt=L.textContent;
 assert.match(txt,/الاجتماع بدأ دلوقتي/);assert.match(txt,/مع سامح · 6:00 م/);assert.match(txt,/4 من 7 جوه دلوقتي/);assert.doesNotMatch(txt,/Take notes for me/,'hint only for the organizer');
 assert.deepEqual(t.notes.pop(),['الاجتماع بدأ دلوقتي','اجتماع المقترحات · ادخل الاجتماع'],'device notification while the tab is hidden');
 click(L,'[data-mtgl-absent]');click(L,'[data-mtgl-absent-go]');assert.match(L.textContent,/اكتب السبب/);assert.ok(!has('meeting_absent'));
 click(L,'[data-mtgl-back]');assert.ok(L.querySelector('[data-mtgl-join]'));
 click(L,'[data-mtgl-join]');await sleep(10);assert.ok(has('meeting_join',a=>a.p_id==='s1'));assert.equal(t.tabs[0].location.href,MEETURL);assert.equal(t.tabs[0].opener,null);assert.ok(L.hidden,'gone after join');
 // late (and ✕ is the same 5 minutes), absent with a reason
 t=mk({roles:['general_manager'],id:'a2',boot:true,rpc:{meeting_my:{notices:[],live:[Object.assign({},LIVE,{organizer:true})]},meeting_late:{},meeting_absent:{absent:true}}});({w,D,has}=t);await sleep(30);
 L=D.querySelector('[data-mtgl]');assert.match(L.textContent,/Take notes for me/);
 click(L,'.mtgl-x');await sleep(5);assert.ok(has('meeting_late'));assert.ok(L.hidden);assert.ok(t.toasts.some(x=>/بعد 5 دقايق/.test(x)));
 t=mk({roles:['reception'],id:'a3',boot:true,rpc:{meeting_my:{notices:[],live:[LIVE]},meeting_absent:{absent:true}}});({w,D,has}=t);await sleep(30);
 L=D.querySelector('[data-mtgl]');click(L,'[data-mtgl-late]');await sleep(5);assert.ok(has('meeting_late'));
 await w.SSMPDMeetings.poll();L=D.querySelector('[data-mtgl]');assert.ok(!L.hidden,'back after the snooze (server answers live again)');
 click(L,'[data-mtgl-absent]');type(w,L.querySelector('[data-mtgl-why]'),'الكهربا قطعت');click(L,'[data-mtgl-absent-go]');await sleep(5);
 assert.ok(has('meeting_absent',a=>a.p_reason==='الكهربا قطعت'));assert.ok(L.hidden);
 // the server refuses → its words
 t=mk({roles:['reception'],id:'a3',boot:true,rpc:{meeting_my:{notices:[],live:[LIVE]},meeting_join:()=>Promise.resolve({data:null,error:{message:'الاجتماع ده اتلغى'}})}});await sleep(30);
 L=t.D.querySelector('[data-mtgl]');click(L,'[data-mtgl-join]');await sleep(10);assert.match(L.textContent,/الاجتماع ده اتلغى/);
 // no device notification when not allowed or the tab is visible
 t=mk({roles:['reception'],id:'a3',boot:true,perm:'granted',rpc:{meeting_my:MY}});await sleep(30);assert.equal(t.notes.length,0);

 // app.js: the bell's «📅» lines open the invite
 assert.match(fs.readFileSync('assets/js/app.js','utf8'),/if\(type==='meeting'\)\{if\(window\.SSMPDMeetings&&window\.SSMPDMeetings\.openInvite\)window\.SSMPDMeetings\.openInvite\(id\);return;\}/);
 console.log('PASS meetings plan DOM: upcoming list, the form (teams, typed search, ✕, Gemini switch, checks, Egypt time), Meet link pasted / made + removed on a failed save, the meeting screen (answers, reasons, lateness, edit, cancel asks first + removes the event, link / add the summary, next), follow-up (per person, nudge, all tasks, next meeting), corner cards, the invite (yes / apology with a reason, device notifications), «الاجتماع بدأ دلوقتي» (join opens Meet, late / ✕ = 5 minutes, absent with a reason, Gemini hint for the organizer), the bell link.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
