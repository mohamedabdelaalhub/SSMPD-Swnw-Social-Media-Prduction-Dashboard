// ci:fast
// «زيارات مفتوحة بها خدمات لم تُنفَّذ» + «مفتوحة منذ أمس» (owner 2026-12-18, part b; mockup docs/ui-references/mockups/execute-before-collect.html).
// jsdom, role reception, live workspace, sample data only (file / visit numbers, staff names). Every button is pressed:
//  • «درجي» → «اقفل ورديتي وسلّم» (ACT.end): list first — ✕ / «رجوع» / Esc / outside = nothing goes on; «متابعة إغلاق الوردية» = the usual
//    end-of-shift screen; empty list or a read error → straight on (never blocks);
//  • red «⚠ زيارات مفتوحة منذ أمس (N)» in «درجي» only for visits from an earlier work day → the list without «متابعة»;
//  • per row «نفّذ» / «إنهاء» → SSMPDReception.openAppointment(appointment, its own day) (where the usual buttons live).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<!doctype html><body><div id="h"><section data-rd-home><b>درجي</b></section></div></body>',{runScripts:'outside-only'}),w=dom.window,d=w.document;
const tick=(ms=15)=>new Promise(r=>setTimeout(r,ms));
let rows=[],fail=false,rpcs=[],opened=[];
w.SSMPDAuth={currentAdmin:{id:'r1',role:'reception'}};w.SSMPDToast={show:()=>{}};
w.SSMPDReception={workspace:()=>'ws-live',openAppointment:(id,day)=>{opened.push([id,day]);return Promise.resolve(true);}};
w.SSMPDDb={client:{rpc:(n,a)=>{rpcs.push([n,a]);return Promise.resolve(fail?{data:null,error:{message:'x'}}:{data:rows,error:null});}}};
w.eval(fs.readFileSync('assets/js/reception/reception-open-visits.js','utf8'));
const OV=w.SSMPDOpenVisits;
const R=[{visit_id:'v639',visit_no:639,appointment_id:'a639',file_no:'P-2026-000123',services:[{id:'o1',name:'حقنة عضل'}],opened_at:'2026-12-17T22:12:00Z',work_day:'2026-12-17',before_today:true,age_days:1,opened_by:'موظفة استقبال 1'},
 {visit_id:'v655',visit_no:655,appointment_id:'a655',file_no:'P-2026-000456',services:[{id:'o2',name:'كشف جلدية'},{id:'o3',name:'تحليل'}],opened_at:'2026-12-18T14:40:00Z',work_day:'2026-12-18',before_today:false,age_days:0,opened_by:'موظف 2'}];
const box=()=>d.querySelector('[data-ov]');
(async()=>{
 // 1) shift close with open visits: list (end mode); each way out without «متابعة» sends nothing on
 rows=R;for(const how of ['x','back','esc','outside']){OV.reset();let went=0;await OV.beforeEnd(()=>{went++;});const b=box();assert(b,'list opens');assert.equal(b.getAttribute('data-ov'),'end');
  assert.match(b.textContent,/زيارات مفتوحة بها خدمات لم تُنفَّذ \(2\)/);assert.equal(b.querySelectorAll('[data-ov-row]').length,2);assert(b.querySelector('[data-ov-x]'),'✕');
  const t=b.querySelector('[data-ov-row="v639"]').textContent;assert.match(t,/حقنة عضل/);assert.match(t,/P-2026-000123/);assert.match(t,/زيارة 639/);assert.match(t,/موظفة استقبال 1/);assert.match(t,/مفتوحة منذ أمس/);
  assert(!b.querySelector('[data-ov-row="v655"] [data-ov-old]'),'today\'s visit: no «منذ أمس»');assert.match(b.querySelector('[data-ov-row="v655"]').textContent,/كشف جلدية، تحليل/);
  assert(!/[٠-٩]/.test(b.textContent),'English digits');
  if(how==='x')b.querySelector('[data-ov-x]').click();else if(how==='back')b.querySelector('[data-ov-back]').click();
  else if(how==='esc')d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));else b.dispatchEvent(new w.MouseEvent('click',{bubbles:true}));
  assert.equal(box(),null,how);assert.equal(went,0,how+': shift close does not go on');}
 assert.equal(JSON.stringify(rpcs[0]),JSON.stringify(['clinic_reception_open_waiting_visits',{p_workspace:'ws-live'}]));
 // 2) «متابعة إغلاق الوردية» → the usual end-of-shift screen
 {OV.reset();let went=0;await OV.beforeEnd(()=>{went++;});box().querySelector('[data-ov-continue]').click();assert.equal(went,1);assert.equal(box(),null);}
 // 3) «نفّذ» / «إنهاء» → open that visit on its own day
 for(const k of ['exec','finish']){opened=[];OV.reset();await OV.beforeEnd(()=>{});box().querySelector('[data-ov-row="v639"] [data-ov-go="'+k+'"]').click();await tick();
  assert.deepEqual(opened,[['a639','2026-12-17']],k);assert.equal(box(),null);}
 // 4) nothing open / read error → straight on, no window
 rows=[];OV.reset();{let went=0;await OV.beforeEnd(()=>{went++;});assert.equal(went,1);assert.equal(box(),null);}
 fail=true;OV.reset();{let went=0;await OV.beforeEnd(()=>{went++;});assert.equal(went,1,'read error never blocks');assert.equal(box(),null);}fail=false;
 // 5) banner in «درجي»: only when a visit is from an earlier work day; opens the list without «متابعة»
 const host=d.getElementById('h');rows=[R[1]];OV.reset();assert.equal(await OV.banner(host),null,'only today\'s → no banner');assert.equal(host.querySelector('[data-ov-banner]'),null);
 rows=R;OV.reset();const bn=await OV.banner(host);assert(bn&&host.querySelector('[data-rd-home] [data-ov-banner]'),'banner inside the drawer card');assert.match(bn.textContent,/زيارات مفتوحة منذ أمس \(1\)/);
 bn.click();assert.equal(box().getAttribute('data-ov'),'list');assert.equal(box().querySelector('[data-ov-continue]'),null,'no «متابعة» outside shift close');box().querySelector('[data-ov-x]').click();
 await OV.banner(host);assert.equal(host.querySelectorAll('[data-ov-banner]').length,1,'redraw keeps one banner');
 // 5b) old leftovers (> 2 work days): folded under «عرض الأقدم (N)»; alone they neither stop the shift close nor light the banner
 const OLD={visit_id:'v500',visit_no:500,appointment_id:'a500',file_no:'P-2026-000777',services:[{id:'o9',name:'جلسة قديمة'}],opened_at:'2026-11-20T10:00:00Z',work_day:'2026-11-20',before_today:true,age_days:28,opened_by:'موظف 3'};
 rows=[R[0],OLD];OV.reset();{await OV.beforeEnd(()=>{});const b=box();assert.match(b.querySelector('[data-ov-count]').textContent,/\(1\)/,'count = recent only');
  const more=b.querySelector('[data-ov-more]');assert.match(more.textContent,/عرض الأقدم \(1\)/);assert(b.querySelector('[data-ov-older]').hidden,'older folded');
  more.click();assert(!b.querySelector('[data-ov-older]').hidden);assert.match(more.textContent,/إخفاء الأقدم/);assert.match(b.querySelector('[data-ov-row="v500"]').textContent,/مفتوحة منذ 28 أيام/);
  b.querySelector('[data-ov-row="v500"] [data-ov-go="exec"]').click();await tick();assert.deepEqual(opened.pop(),['a500','2026-11-20'],'older row still opens its visit');}
 rows=[OLD];OV.reset();{let went=0;await OV.beforeEnd(()=>{went++;});assert.equal(went,1,'only old leftovers → straight on');assert.equal(box(),null);}
 const host2=d.createElement('div');host2.innerHTML='<section data-rd-home></section>';d.body.appendChild(host2);OV.reset();assert.equal(await OV.banner(host2),null,'no banner for old leftovers only');
 // 6) the drawer wires it: ACT.end goes through beforeEnd; every draw calls banner (lazy, ?v=1)
 const src=fs.readFileSync('assets/js/reception/reception-drawer.js','utf8');
 assert(/end:function\(\)\{var go=function\(\)\{gotoTab\('booking_cash'\);return pressWhenReady\('\[data-fin-action="treasury-end"\]','اقفل ورديتي وسلّم'\);\};.*return ovLoad\(\)\.then\(function\(OV\)\{return OV\?OV\.beforeEnd\(go\):go\(\);\}\);\},/.test(src),'«اقفل ورديتي وسلّم» → list → the same end');
 assert(/ovLoad\(\)\.then\(function\(OV\)\{if\(OV\)OV\.banner\(host\);\}\);\}/.test(src),'every drawer draw adds the banner');
 assert(/SSMPDLazy\.script\(\['assets\/js\/reception\/reception-open-visits\.js\?v=[^']+'\]\)/.test(src),'lazy-loaded (any ?v= stamp — stamped after merge)');
 console.log('PASS open waiting visits (reception, live): shift close lists them first (✕ / رجوع / Esc / outside stay; «متابعة إغلاق الوردية» goes on; empty / error → straight on); «نفّذ» / «إنهاء» open the visit on its day; «مفتوحة منذ أمس» banner in «درجي» only for older days');
})().catch(e=>{console.error(e);process.exit(1);});
