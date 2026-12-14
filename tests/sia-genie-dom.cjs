// ci:fast
// «سيا» الجني والعصفورة (owner 2026-12-14): the real sia-art.js + sia-genie.js + sia-mistake-owner.js with a mocked server, per real role (rule 9).
// Every button is clicked: blue genie (answer → confirm → سجّل, reply needs text, later, open task, ✕, Esc, →), red genie (حاضر / عذر / التفاصيل),
// bird inbox, owner (اختار الكل / صنّف حسب / group pick / search on a 42-item list, bulk approve / return with a note / follow-up / content open-approve-reply), the bird for managers (red / ready lines /
// own text, search, details, team scope), «الغلطة على مين». Refused calls → nothing shows; buttons the server refuses are not drawn.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const ART=fs.readFileSync('assets/js/sia-art.js','utf8'),SIA=fs.readFileSync('assets/js/sia-genie.js','utf8'),MO=fs.readFileSync('assets/js/finance/finance-sia-mistake-owner.js','utf8');
const day=n=>new Date(Date.now()-n*864e5).toISOString();
function mk(o){
 const dom=new JSDOM('<body><div id="view-container"></div><button data-goto="tasks"></button></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,calls=[];
 w.__SSMPDSiaNoBoot=true;w.SSMPDAuth={currentAdmin:{id:o.id||'u1',roles:o.roles}};w.SSMPDToast={show(){}};
 const ok=v=>Promise.resolve({data:v,error:null}),no=m=>Promise.resolve({data:null,error:{message:m}});
 const rpc=(n,a)=>{calls.push([n,a]);const f=(o.rpc||{})[n];if(o.refuse)return no('مش مسموح');if(f)return typeof f==='function'?f(a):ok(f);return ok({ok:true});};
 w.SSMPDDb={client:{rpc},taskReview:(id,ap,note)=>{calls.push(['task_review',{id,ap,note}]);return o.reviewFail===id?Promise.reject(new Error('مش مسموح')):Promise.resolve();},
  taskAddComment:(id,body)=>{calls.push(['task_add_comment',{id,body}]);return Promise.resolve();},
  updateContentItem:(id,p)=>{calls.push(['update_content',{id,p}]);return Promise.resolve({id});},logActivity:r=>{calls.push(['log_activity',r]);return Promise.resolve();},
  addComment:r=>{calls.push(['add_comment',r]);return Promise.resolve(r);}};
 w.SSMPDOpenTask=id=>calls.push(['open_task',id]);w.SSMPDApp={switchTab:t=>calls.push(['switch_tab',t])};
 w.eval(ART);w.eval(SIA);if(o.mo)w.eval(MO);
 return {w,D:w.document,calls,has:(n,p)=>calls.some(c=>c[0]===n&&(!p||p(c[1]||{})))};
}
const card=D=>D.querySelector('[data-sia-card]'),click=(D,s)=>{const b=card(D).querySelector(s);assert.ok(b,'button '+s);b.click();};
const ME=(x)=>Object.assign({name:'نورا سمير',admin_name:'نورا',tasks:[],overdue:0,news:[],inbox:[],red:false,stern:null,is_owner:false,can_bird:false,can_content:false},x);
(async()=>{
 // 1. server refuses sia_me → nothing at all
 let t=mk({roles:['reception'],refuse:true});await t.w.SSMPDSia.load();await sleep(10);
 assert.equal(t.D.querySelector('[data-sia-fab],[data-sia-bird-fab],[data-sia-pop]'),null,'refused → nothing');

 // 2. employee (reception): blue genie
 const tasks=[{id:'t1',title:'الاتصال بمرضى الليزر',project:'متابعة المرضى',due_at:day(3),priority:'high',status:'todo',days_late:3,ask:'كام مريض رجع حجز؟',ask_by:'هالة'},
  {id:'t2',title:'تسجيل الفواتير',project:'المصروفات',due_at:day(2),priority:'normal',status:'in_progress',days_late:2}];
 t=mk({roles:['reception'],rpc:{sia_me:ME({tasks:tasks.map(x=>Object.assign({},x)),overdue:4,news:[{kind:'task_done',title:'جرد الاستقبال'}]})}});
 let {w,D,calls,has}=t;await w.SSMPDSia.load();await sleep(10);
 assert.ok(has('sia_me',a=>a.p_stern===true),'first time asks for the weekly numbers');
 const pop=D.querySelector('[data-sia-pop]');assert.ok(pop&&!pop.hidden,'pops by itself on the first visit of the day');
 assert.ok(D.querySelector('[data-sia-fab]'),'genie button for an employee with late tasks');assert.equal(D.querySelector('[data-sia-bird-fab]'),null,'no bird for a plain employee');
 assert.match(D.querySelector('[data-sia-fab] .sia-badge').textContent,/^4$/,'badge in English digits');
 assert.ok(pop.querySelector('.sia-gen'),'blue genie drawn');assert.ok(!pop.classList.contains('sia-red'));
 let c=card(D);assert.match(c.textContent,/الاتصال بمرضى الليزر/);assert.match(c.textContent,/هالة كاتب: «كام مريض رجع حجز؟»/);assert.match(c.textContent,/جرد الاستقبال/);
 assert.match(c.textContent,/متأخرة 3 أيام/);assert.match(c.textContent,/عندك 4 متأخرة/);assert.doesNotMatch(c.textContent,/[٠-٩]/,'English digits only');
 assert.ok(has('sia_genie_log',a=>a.p_kind==='shown'&&a.p_task==='t1'),'shown logged');
 assert.ok(c.querySelector('[data-sia-close]'),'✕');assert.equal(c.querySelector('[data-sia-back]'),null,'no back on the first step');
 // reply needs words
 click(D,'[data-sia-q="reply"]');assert.ok(card(D).querySelector('[data-sia-next]').disabled,'reply without text is blocked');
 const tx=card(D).querySelector('[data-sia-tx]');tx.value='رجع 5 حجزوا';tx.dispatchEvent(new w.Event('input',{bubbles:true}));assert.ok(!card(D).querySelector('[data-sia-next]').disabled);
 click(D,'[data-sia-next]');assert.match(card(D).textContent,/ده اللي هيتكتب/);assert.match(card(D).textContent,/«رجع 5 حجزوا»/);
 click(D,'[data-sia-back]');assert.ok(card(D).querySelector('[data-sia-q="reply"][aria-pressed="true"]'),'→ goes back with the choice kept');
 click(D,'[data-sia-next]');click(D,'[data-sia-edit]');assert.ok(card(D).querySelector('[data-sia-tx]'),'عدّل goes back');
 click(D,'[data-sia-next]');assert.ok(!has('sia_genie_answer'),'nothing written before سجّل');click(D,'[data-sia-save]');await sleep(10);
 assert.ok(has('sia_genie_answer',a=>a.p_task==='t1'&&a.p_choice==='reply'&&a.p_note==='رجع 5 حجزوا'));assert.match(card(D).textContent,/الرد وصل للي سألك/);
 click(D,'[data-sia-more]');assert.match(card(D).textContent,/تسجيل الفواتير/);
 click(D,'[data-sia-q="done"]');click(D,'[data-sia-next]');assert.match(card(D).textContent,/هسلّمها للمراجعة/);assert.match(card(D).textContent,/«خلصت المهمة»/);
 click(D,'[data-sia-save]');await sleep(10);assert.ok(has('sia_genie_answer',a=>a.p_task==='t2'&&a.p_choice==='done'&&a.p_note===null));
 assert.match(card(D).textContent,/عند مدير المشروع للمراجعة، وهو اللي بيقفلها/);click(D,'[data-sia-close]');assert.ok(pop.hidden,'تمام closes');
 // no second pop the same day
 await w.SSMPDSia.load();await sleep(10);assert.ok(pop.hidden,'once a day');
 // the button opens it again; later / open task / Esc
 w.SSMPDSia._state.me.tasks=[Object.assign({},tasks[1])];D.querySelector('[data-sia-fab]').click();assert.ok(!pop.hidden);
 click(D,'[data-sia-open]');assert.ok(has('open_task',a=>a==='t2'||true)&&calls.some(x=>x[0]==='open_task'&&x[1]==='t2'),'افتح المهمة');assert.ok(pop.hidden);
 D.querySelector('[data-sia-fab]').click();click(D,'[data-sia-later]');assert.ok(has('sia_genie_log',a=>a.p_kind==='later'&&a.p_task==='t2'));assert.ok(pop.hidden);
 assert.ok(Number(w.localStorage.getItem('sia_snooze_u1'))>Date.now(),'snoozed for an hour');
 D.querySelector('[data-sia-fab]').click();D.querySelector('[data-sia-card]').dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));assert.ok(pop.hidden,'Esc closes');
 D.querySelector('[data-sia-fab]').click();D.querySelector('[data-sia-dim]').click();assert.ok(pop.hidden,'tap outside closes');

 // 3. red genie sent by the manager
 t=mk({roles:['accountant'],id:'u5',rpc:{sia_me:ME({name:'كريم',red:true,overdue:4,stern:{late_days:3,late_min:95,absent_days:1,overdue:4,mistakes:2,ignored:3,has_attendance:true}})}});({w,D,calls,has}=t);
 await w.SSMPDSia.load();await sleep(10);let p2=D.querySelector('[data-sia-pop]');assert.ok(!p2.hidden&&p2.classList.contains('sia-red'),'red genie');
 assert.ok(has('sia_genie_log',a=>a.p_kind==='red_shown'));c=card(D);assert.match(c.textContent,/مديرك بعتني ليك/);assert.match(c.textContent,/الساعة عندك بتتأخر/);assert.match(c.textContent,/رسالة ليك انت بس/);
 assert.equal(c.querySelectorAll('.sia-stats div').length,3);assert.match(c.textContent,/95 دقيقة/);
 click(D,'[data-sia-rq="see"]');assert.ok(!c.querySelector('[data-sia-detail]').hidden,'التفاصيل');assert.match(c.querySelector('[data-sia-detail]').textContent,/اتسجل عليك 2 أخطاء/);
 click(D,'[data-sia-mytasks]');assert.ok(p2.hidden,'افتح مهامي');w.SSMPDSia.open();
 click(D,'[data-sia-rq="why"]');click(D,'[data-sia-sendwhy]');assert.ok(!has('sia_genie_log',a=>a.p_kind==='red_ack'),'empty excuse not sent');assert.match(card(D).textContent,/اكتب عذرك الأول/);
 card(D).querySelector('[data-sia-why-tx]').value='كان عندي مشوار للمستشفى';click(D,'[data-sia-sendwhy]');await sleep(10);
 assert.ok(has('sia_genie_log',a=>a.p_kind==='red_ack'&&a.p_note==='كان عندي مشوار للمستشفى'));assert.match(card(D).textContent,/العذر وصل لمديرك/);
 // weekly red with «حاضر»
 t=mk({roles:['accountant'],id:'u6',rpc:{sia_me:ME({name:'منى',stern:{late_days:0,late_min:0,absent_days:2,overdue:0,mistakes:0,ignored:0,has_attendance:true}})}});({w,D,calls,has}=t);
 await w.SSMPDSia.load();await sleep(10);assert.ok(D.querySelector('[data-sia-pop]').classList.contains('sia-red'),'weekly red');assert.doesNotMatch(card(D).textContent,/مديرك بعتني/);
 click(D,'[data-sia-rq="ok"]');await sleep(10);assert.ok(has('sia_genie_log',a=>a.p_kind==='red_ack'&&a.p_note==='حاضر، هظبط'));
 assert.ok(Number(w.localStorage.getItem('sia_red_u6'))>0);await w.SSMPDSia.load();await sleep(10);assert.ok(calls.filter(x=>x[0]==='sia_me').pop()[1].p_stern===false,'not again this week');
 // nothing notable, no tasks → nothing pops, no button
 t=mk({roles:['accountant'],id:'u7',rpc:{sia_me:ME({stern:{late_days:0,late_min:0,absent_days:0,overdue:0,mistakes:0,ignored:0,has_attendance:false}})}});({w,D}=t);
 await w.SSMPDSia.load();await sleep(10);assert.equal(D.querySelector('[data-sia-pop]'),null,'calm week → silent');assert.equal(D.querySelector('[data-sia-fab]'),null,'nothing to show → no button');

 // 4. a bird message for the employee (sender hidden)
 t=mk({roles:['reception'],id:'u4',rpc:{sia_me:ME({inbox:[{id:'m1',tone:'good',body:'خلّي بالك، المدير بيتكلم عنك كويس. ابسط يا عم!',at:day(0)},{id:'m2',tone:'strict',body:'التزم شوية.',at:day(0)}]})}});({w,D,calls,has}=t);
 await w.SSMPDSia.load();await sleep(10);let p4=D.querySelector('[data-sia-pop]');assert.ok(p4.classList.contains('sia-tw'),'bird brings the message');assert.match(card(D).textContent,/من المدير، والعصفورة بس بتوصّل/);
 const firstBird=p4.querySelector('[data-sia-art]').innerHTML;
 click(D,'[data-sia-bseen="شكرًا"]');await sleep(10);assert.ok(has('sia_bird_seen',a=>a.p_id==='m1'&&a.p_reply==='شكرًا'));assert.match(card(D).textContent,/التزم شوية/);
 click(D,'[data-sia-bseen-tx]');assert.match(card(D).textContent,/اكتب ردّك الأول/);card(D).querySelector('[data-sia-breply]').value='حاضر يا فندم';click(D,'[data-sia-bseen-tx]');await sleep(10);
 assert.ok(has('sia_bird_seen',a=>a.p_id==='m2'&&a.p_reply==='حاضر يا فندم'));
 // the bird takes turns between the 3 designs
 w.SSMPDSia.close();w.SSMPDSia._state.mode='';w.SSMPDSia._state.inbox=[{id:'m3',tone:'custom',body:'شكرًا'}];w.SSMPDSia.open();assert.notEqual(p4.querySelector('[data-sia-art]').innerHTML,firstBird,'next bird design');

 // 5. owner (super admin): approvals, follow-ups, content, bird for everyone
 const ov={review:[{id:'r1',title:'تقرير مصروفات نوفمبر',who:'كريم',project:'الحسابات',sent_at:day(2)},{id:'r2',title:'جدول شيفتات يناير',who:'سامح',project:'الموارد البشرية',sent_at:day(1)}],
  follow:[{id:'f1',title:'مطابقة كشف البنك',who:'كريم',project:'الحسابات',days_late:4},{id:'f2',title:'عرض التأمين',who:'سامح',days_late:5}].concat(Array.from({length:40},(_,i)=>({id:'g'+i,title:'مهمة متابعة '+i,who:['كريم','منى','سامح'][i%3],project:['الحسابات','المشتريات','الاستقبال'][i%3],days_late:[1,2,3,8,10,15][i%6]}))),
  content:[{id:'c1',title:'ريل عروض الليزر',brand:'سونو',stage:'final_approval',has_design:true,updated_at:day(1)},{id:'c2',title:'بوست نصايح البشرة',brand:'د. دينا',stage:'initial_approval',has_design:false,updated_at:day(2)},{id:'c3',title:'كاروسيل',brand:'سونو',stage:'final_approval',has_design:false,updated_at:day(3)}]};
 t=mk({roles:['super_admin'],id:'u0',reviewFail:'r2',rpc:{sia_me:ME({name:'محمد',is_owner:true,can_bird:true,can_content:true}),sia_owner_overview:ov}});({w,D,calls,has}=t);
 await w.SSMPDSia.load();await sleep(20);assert.ok(has('sia_owner_overview'));c=card(D);assert.ok(c.querySelector('[data-sia-ot="ct"]'),'content tab for the owner');
 assert.equal(c.querySelectorAll('[data-sia-it]:checked').length,0,'nothing picked by default');assert.ok(c.querySelector('[data-sia-apall]').disabled);
 assert.equal(c.querySelectorAll('.sia-og').length,2,'grouped by project');assert.equal(c.querySelector('[data-sia-it]'),null,'groups start closed');
 click(D,'[data-sia-pall="ap"]');c=card(D);assert.ok(c.querySelector('[data-sia-pall]').checked,'اختار الكل');assert.match(c.querySelector('.sia-pcount').textContent,/2 من 2 مختارين/);
 click(D,'[data-sia-apall]');assert.match(card(D).textContent,/هعتمد المهام دي وأقفلها \(2\)/);assert.equal(card(D).querySelectorAll('.sia-psum span').length,2,'count per project');assert.ok(!has('task_review'),'nothing before أكّد');
 click(D,'[data-sia-back]');click(D,'[data-sia-pall="ap"]');assert.ok(card(D).querySelector('[data-sia-apall]').disabled,'اختار الكل again → none');
 click(D,'[data-sia-pt="ap"][data-sia-g="الموارد البشرية"]');c=card(D);assert.equal(c.querySelector('[data-sia-pt="ap"][data-sia-g="الموارد البشرية"]').getAttribute('aria-expanded'),'true','group opens');
 c.querySelector('[data-sia-it="ap"][data-sia-id="r2"]').click();c=card(D);assert.match(c.querySelector('[data-sia-apall]').textContent,/\(1\)/);
 assert.ok(c.querySelector('[data-sia-pall]').indeterminate,'some picked');assert.ok(c.querySelector('[data-sia-pg="ap"][data-sia-g="الموارد البشرية"]').checked,'group full');assert.match(c.querySelector('[data-sia-pt="ap"][data-sia-g="الموارد البشرية"] .sia-ogn').textContent,/1 من 1/);
 click(D,'[data-sia-pg="ap"][data-sia-g="الحسابات"]');c=card(D);assert.ok(c.querySelector('[data-sia-pall]').checked&&!c.querySelector('[data-sia-pall]').indeterminate,'both groups → all');
 click(D,'[data-sia-gby="ap:who"]');c=card(D);assert.ok(c.querySelector('[data-sia-pg="ap"][data-sia-g="كريم"]'),'by employee');assert.equal(c.querySelector('[data-sia-gby="ap:who"]').getAttribute('aria-pressed'),'true');
 click(D,'[data-sia-apall]');click(D,'[data-sia-odo="ap"]');await sleep(20);
 assert.ok(has('task_review',a=>a.id==='r1'&&a.ap===true));assert.match(card(D).textContent,/اتعتمدوا واتقفلوا \(1\)/);assert.match(card(D).textContent,/1 ما نفعوش: مش مسموح/);
 click(D,'[data-sia-oback]');c=card(D);c.querySelector('[data-sia-pg="ap"][data-sia-g="سامح"]')||assert.fail('r2 still there');assert.equal(c.querySelector('[data-sia-pg="ap"][data-sia-g="كريم"]'),null,'r1 gone');
 click(D,'[data-sia-retall]');assert.ok(card(D).querySelector('[data-sia-odo="ret"]').disabled,'return needs a note');const rn=card(D).querySelector('[data-sia-rnote]');rn.value='ناقص الأرقام';rn.dispatchEvent(new w.Event('input',{bubbles:true}));
 click(D,'[data-sia-odo="ret"]');await sleep(20);assert.ok(has('task_review',a=>a.id==='r2'&&a.ap===false&&/ناقص الأرقام/.test(a.note)&&/سيا/.test(a.note)));
 click(D,'[data-sia-oback]');click(D,'[data-sia-ot="fu"]');c=card(D);assert.ok(c.querySelector('[data-sia-fu]').disabled);assert.match(c.querySelector('.sia-pcount').textContent,/0 من 42 مختارين/,'a long list');
 click(D,'[data-sia-gby="fu:late"]');c=card(D);assert.deepEqual([...c.querySelectorAll('.sia-ogt b')].map(x=>x.textContent),['متأخرة أكتر من أسبوع','متأخرة من 3 لـ 7 أيام','متأخرة يوم أو اتنين'],'late groups in order');
 const wk=ov.follow.filter(x=>x.days_late>7).length;click(D,'[data-sia-pg="fu"][data-sia-g="متأخرة أكتر من أسبوع"]');assert.match(card(D).querySelector('[data-sia-fu]').textContent,new RegExp('\\('+wk+'\\)'),'a whole group at once');
 click(D,'[data-sia-pg="fu"][data-sia-g="متأخرة أكتر من أسبوع"]');assert.ok(card(D).querySelector('[data-sia-fu]').disabled,'group again → none');
 const pq=card(D).querySelector('[data-sia-pq="fu"]');pq.focus();pq.value='عرض التامين';pq.dispatchEvent(new w.Event('input',{bubbles:true}));c=card(D);
 assert.equal(c.querySelectorAll('[data-sia-it]').length,1,'search (أ/ا) finds one, its group open');assert.equal(D.activeElement,c.querySelector('[data-sia-pq]'),'typing keeps focus');
 click(D,'[data-sia-pall="fu"]');assert.match(card(D).querySelector('.sia-pcount').textContent,/1 من 42/,'اختار الكل = only what the search shows');assert.ok(card(D).querySelector('[data-sia-it="fu"][data-sia-id="f2"]').checked);
 const ft=card(D).querySelector('[data-sia-ftx]');ft.value='محتاج رد النهارده';ft.dispatchEvent(new w.Event('input',{bubbles:true}));click(D,'[data-sia-fu]');assert.match(card(D).textContent,/«محتاج رد النهارده»/);
 click(D,'[data-sia-odo="fu"]');await sleep(20);assert.ok(has('task_add_comment',a=>a.id==='f2'&&/محتاج رد النهارده/.test(a.body)&&/سجّلتها سيا بطلبي/.test(a.body)));assert.ok(!has('task_add_comment',a=>a.id==='f1'));
 click(D,'[data-sia-oback]');click(D,'[data-sia-ot="ct"]');c=card(D);
 assert.ok(c.querySelector('[data-sia-cap="0"]'),'approve shown for final with design');assert.equal(c.querySelector('[data-sia-cap="1"]'),null,'no approve at initial approval');assert.equal(c.querySelector('[data-sia-cap="2"]'),null,'no approve without a design');
 click(D,'[data-sia-cap="0"]');click(D,'[data-sia-cdone="0"]');await sleep(20);assert.ok(has('update_content',a=>a.id==='c1'&&a.p.stage==='ready_to_publish'));assert.ok(has('log_activity',a=>a.content_id==='c1'&&a.action==='اعتماد نهائي'&&a.actor_id==='u0'));
 click(D,'[data-sia-oback]');click(D,'[data-sia-ot="ct"]');click(D,'[data-sia-cans="0"]');click(D,'[data-sia-csend="0"]');assert.ok(!has('add_comment'),'empty reply not sent');
 card(D).querySelector('[data-sia-creply]').value='حط السعر القديم مشطوب';click(D,'[data-sia-csend="0"]');await sleep(20);assert.ok(has('add_comment',a=>a.content_id==='c2'&&a.body==='حط السعر القديم مشطوب'&&a.author_id==='u0'));
 click(D,'[data-sia-oback]');click(D,'[data-sia-ot="ct"]');click(D,'[data-sia-copen="0"]');assert.ok(has('switch_tab',a=>a==='review')&&calls.some(x=>x[0]==='switch_tab'&&x[1]==='review'),'افتحها');
 // a GM without content rights would not see the tab
 t=mk({roles:['super_admin'],id:'u0b',rpc:{sia_me:ME({is_owner:true,can_bird:true,can_content:false}),sia_owner_overview:{review:[],follow:[],content:[]}}});await t.w.SSMPDSia.load();await sleep(20);
 assert.equal(t.D.querySelector('[data-sia-pop]'),null,'owner with nothing waiting → no pop');t.D.querySelector('[data-sia-fab]').click();await sleep(20);assert.equal(card(t.D).querySelector('[data-sia-ot="ct"]'),null,'no content tab without rights');

 // 6. the bird for a department manager (team only)
 const ppl=[{person_id:'p4',admin_id:'u4',name:'نورا سمير',late_today:47,first_in_today:day(0),late_days:2,absent_days:0,no_punch_days:0,mistakes:1,overdue:2,oldest_days:9,ignored:4,ignored_at:day(0),red_reply:'كان عندي مشوار',red_reply_at:day(0),score:12},
  {person_id:'p7',admin_id:null,name:'عم سيد',late_today:0,late_days:0,absent_days:2,no_punch_days:3,last_punch:day(3),mistakes:0,overdue:0,ignored:0,score:6}].concat([1,2,3,4].map(i=>({person_id:'x'+i,admin_id:'ua'+i,name:'موظف '+i,late_today:0,late_days:0,absent_days:1,no_punch_days:0,mistakes:0,overdue:0,ignored:0,score:2})));
 t=mk({roles:['reception'],id:'u3',rpc:{sia_me:ME({name:'هالة',can_bird:true}),sia_bird_report:{scope:'team',people:ppl,sent:[{id:'s1',to:'نورا',tone:'red',body:'',at:day(1),seen_at:day(0),reply:'حاضر'}]}}});({w,D,calls,has}=t);
 await w.SSMPDSia.load();await sleep(10);assert.equal(D.querySelector('[data-sia-pop]'),null,'manager with nothing of her own → no pop');
 const bf=D.querySelector('[data-sia-bird-fab]');assert.ok(bf,'bird button for a department manager');assert.equal(D.querySelector('[data-sia-fab]'),null);
 bf.click();await sleep(10);c=card(D);assert.ok(D.querySelector('[data-sia-pop]').classList.contains('sia-tw'));assert.match(c.textContent,/عن فريقك بس/);
 assert.match(c.textContent,/نورا سمير: 47 دقيقة تأخير النهارده/);assert.match(c.textContent,/بقاله 3 أيام ما بصمش/);assert.match(c.textContent,/اللي بعتّه الأسبوع ده \(1\)/);assert.match(c.textContent,/وردّ: «حاضر»/);
 assert.equal(c.querySelectorAll('[data-sia-gi="عم سيد"] [data-sia-gm],[data-sia-gi="عم سيد"] [data-sia-gr]').length,0,'no send buttons for someone without a login');
 click(D,'[data-sia-gd="0"]');assert.ok(!c.querySelector('[data-sia-more="0"]').hidden);assert.match(c.querySelector('[data-sia-more="0"]').textContent,/الجني سأله 4 مرات وما ردّش/);assert.match(c.querySelector('[data-sia-more="0"]').textContent,/ردّ على الأحمر: «كان عندي مشوار»/);
 const q=c.querySelector('[data-sia-bq]');assert.ok(q,'search for a long list');q.value='سمير';q.dispatchEvent(new w.Event('input',{bubbles:true}));assert.equal([...c.querySelectorAll('[data-sia-gi]')].filter(x=>!x.hidden).length,1,'search by typing');
 q.value='';q.dispatchEvent(new w.Event('input',{bubbles:true}));
 click(D,'[data-sia-gr="0"]');assert.match(card(D).textContent,/الجني الأحمر هيطلع لـنورا سمير/);assert.ok(!has('sia_bird_send'),'nothing before ابعته');click(D,'[data-sia-back]');
 click(D,'[data-sia-gr="0"]');click(D,'[data-sia-bsend]');await sleep(10);assert.ok(has('sia_bird_send',a=>a.p_to==='u4'&&a.p_tone==='red'));click(D,'[data-sia-gback]');await sleep(10);
 click(D,'[data-sia-gm="0"]');c=card(D);assert.equal(c.querySelectorAll('[data-sia-bm]:not([data-sia-bm="c"])').length,14,'7 good + 7 strict ready lines');assert.match(c.textContent,/كلام حلو/);assert.match(c.textContent,/كلام شديد/);
 click(D,'[data-sia-bm="0"]');assert.match(card(D).textContent,/اسمك مش هيظهر/);click(D,'[data-sia-bsend]');await sleep(10);assert.ok(has('sia_bird_send',a=>a.p_to==='u4'&&a.p_tone==='good'&&/ابسط يا عم/.test(a.p_body)));
 click(D,'[data-sia-gback]');await sleep(10);click(D,'[data-sia-gm="0"]');click(D,'[data-sia-bm="7"]');click(D,'[data-sia-bsend]');await sleep(10);assert.ok(has('sia_bird_send',a=>a.p_tone==='strict'&&/التزم شوية/.test(a.p_body)));
 click(D,'[data-sia-gback]');await sleep(10);click(D,'[data-sia-gm="0"]');click(D,'[data-sia-bm="c"]');assert.match(card(D).textContent,/اكتب الرسالة الأول/);
 card(D).querySelector('[data-sia-btx]').value='برافو على الأسبوع ده';click(D,'[data-sia-bm="c"]');click(D,'[data-sia-bsend]');await sleep(10);assert.ok(has('sia_bird_send',a=>a.p_tone==='custom'&&a.p_body==='برافو على الأسبوع ده'));
 // a refusal from the server shows its words
 t=mk({roles:['reception'],id:'u3b',rpc:{sia_me:ME({can_bird:true}),sia_bird_report:{scope:'team',people:[ppl[0]],sent:[]},sia_bird_send:()=>Promise.resolve({data:null,error:{message:'الجني الأحمر مستنيه بالفعل'}})}});
 await t.w.SSMPDSia.load();t.D.querySelector('[data-sia-bird-fab]').click();await sleep(10);click(t.D,'[data-sia-gr="0"]');click(t.D,'[data-sia-bsend]');await sleep(10);assert.match(card(t.D).textContent,/الجني الأحمر مستنيه بالفعل/);

 // 7. «الغلطة على مين» in تصحيح الأخطاء
 const rows='<article class="cr-row" data-cr-row="e1"><p>غلطة 1</p><div class="cr-acts"></div></article><article class="cr-row" data-cr-row="e2"><p>غلطة 2</p></article>';
 t=mk({roles:['accountant'],id:'u5',mo:true,rpc:{sia_me:ME({}),sia_mistake_owner:a=>Promise.resolve({data:a.p_action==='get'?[{id:'e1',made_by:'u4',name:'نورا سمير'},{id:'e2',made_by:null,name:null}]:a.p_action==='people'?[{id:'u4',name:'نورا سمير'},{id:'u6',name:'منى'}]:{ok:true,name:'منى'},error:null})}});({w,D,calls,has}=t);
 D.getElementById('view-container').innerHTML=rows;await sleep(200);
 assert.ok(has('sia_mistake_owner',a=>a.p_action==='get'&&a.p.ids.join()==='e1,e2'));assert.match(D.querySelector('[data-cr-row="e1"] [data-sia-mo]').textContent,/الغلطة على: نورا سمير/);assert.match(D.querySelector('[data-cr-row="e2"] [data-sia-mo]').textContent,/مش محدد/);
 D.querySelector('[data-cr-row="e2"] [data-sia-mo-set]').click();await sleep(10);let pk=D.querySelector('.sia-mo-pop');assert.ok(pk.querySelector('[data-sia-mo-close]')&&pk.querySelector('[data-sia-mo-back]'),'✕ + →');
 const sq=pk.querySelector('[data-sia-mo-q]');sq.value='منى';sq.dispatchEvent(new w.Event('input',{bubbles:true}));assert.equal(pk.querySelectorAll('[data-sia-mo-who]:not([data-sia-mo-who=""])').length,1,'search');
 pk.querySelector('[data-sia-mo-who="u6"]').click();await sleep(10);assert.ok(has('sia_mistake_owner',a=>a.p_action==='set'&&a.p.id==='e2'&&a.p.admin_id==='u6'));assert.equal(D.querySelector('.sia-mo-pop'),null);
 assert.match(D.querySelector('[data-cr-row="e2"] [data-sia-mo]').textContent,/الغلطة على: منى/);
 D.querySelector('[data-cr-row="e1"] [data-sia-mo-set]').click();await sleep(10);D.querySelector('.sia-mo-pop [data-sia-mo-close]').click();assert.equal(D.querySelector('.sia-mo-pop'),null,'✕ closes');
 D.querySelector('[data-cr-row="e1"] [data-sia-mo-set]').click();await sleep(10);D.querySelector('.sia-mo-pop [data-sia-mo-who=""]').click();await sleep(10);assert.ok(has('sia_mistake_owner',a=>a.p_action==='set'&&a.p.id==='e1'&&a.p.admin_id===null));
 // reception: not one of the accounts → no call, nothing drawn
 t=mk({roles:['reception'],mo:true,rpc:{sia_me:ME({})}});t.D.getElementById('view-container').innerHTML=rows;await sleep(200);
 assert.ok(!t.has('sia_mistake_owner'));assert.equal(t.D.querySelector('[data-sia-mo]'),null);
 // server refuses (e.g. a role changed) → nothing drawn, no retry loop
 t=mk({roles:['accountant'],mo:true,rpc:{sia_me:ME({}),sia_mistake_owner:()=>Promise.resolve({data:null,error:{message:'الشاشة دي للحسابات بس'}})}});t.D.getElementById('view-container').innerHTML=rows;await sleep(200);
 assert.equal(t.D.querySelector('[data-sia-mo]'),null);t.D.getElementById('view-container').insertAdjacentHTML('beforeend','<article class="cr-row" data-cr-row="e3"></article>');await sleep(200);
 assert.equal(t.calls.filter(x=>x[0]==='sia_mistake_owner').length,1,'stops after a refusal');
 console.log('PASS sia genie dom');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
