// ci:fast
// «طلب تعديل» (owner approved building it 2026-12-15): the real assets/js/modification-request.js with a mocked server, per role (rule 9).
// Every button is clicked: the top-bar button (re-added after the shell is redrawn), ✕ / Esc / «إلغاء» / → back, the tabs, «ابعت الطلب»
// (too short → message, nothing saved; with a screenshot → upload into the employee's own folder then submit; e-mail sent / failed
// message), «شيل الصورة» (wrong type / too big refused), «طلباتي», «طلب تاني», the daily limit (submit disabled); managers only: «كل
// الطلبات» (employees never see it, even if they open it), status filters, typed search on > 9 items, «احفظ الحالة» (server refusal shown),
// «أعد الإرسال», «شوف السكرين شوت» (signed link). Patient-data warning always on the form; digits are English.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const SRC=fs.readFileSync('assets/js/modification-request.js','utf8');
const SHELL='<div class="app-shell"><div class="topbar"><div class="topbar-tools"><button id="dashboard-help-toggle">?</button></div></div><div class="tabs" id="tabs-bar"><button class="tab-btn" data-tab="home">الرئيسية</button><button class="tab-btn active" data-tab="reception_services">خدمات العيادات الخارجية</button></div></div>';
const ITEM=(n,o)=>Object.assign({id:'r'+n,number:n,created_by:'a3',created_by_name:n===5?'شروق':'مريم أحمد محمود',created_by_title:n===5?'':'موظفة استقبال',screen:'reception_services',screen_label:n===5?'التصميم':'خدمات العيادات الخارجية',branch_name:'سونو — حدائق الأهرام',
 body:'زرار الحفظ مش شغال '+n,image_path:n===1?'a3/00000000-0000-4000-8000-000000000901.png':null,status:'new',status_note:'',mail_status:n===2?'failed':'sent',mail_error:n===2?'EMAIL_NOT_CONFIGURED':null,created_at:'2026-12-15T10:0'+(n%10)+':00Z',history:[]},o||{});
function mk(o){
 const dom=new JSDOM('<body><div id="app-root">'+SHELL+'</div></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,calls=[],opened=[];
 w.SSMPDAuth={currentAdmin:{id:o.id||'a3',name:o.name||'مريم أحمد',roles:o.roles}};w.SSMPDToast={show:()=>{}};
 w.SSMPDBranches={context:()=>({active_branch_id:'b1',branches:[{id:'b1',name_ar:'سونو — حدائق الأهرام'}]})};
 const ok=v=>Promise.resolve({data:v,error:null});
 const rpc=(n,a)=>{calls.push([n,a]);const f=(o.rpc||{})[n];if(f!==undefined)return typeof f==='function'?f(a):ok(f);return ok({});};
 const invoke=(name,{body})=>{calls.push(['fn:'+name,body]);return Promise.resolve(o.fn?o.fn(body):{data:{status:'sent'},error:null});};
 const storage={from:b=>({upload:(p,f,opt)=>{calls.push(['upload',{bucket:b,path:p,type:opt.contentType,upsert:opt.upsert}]);return Promise.resolve(o.upErr?{data:null,error:{message:o.upErr}}:{data:{path:p},error:null});},
  createSignedUrl:(p,s)=>{calls.push(['signed',{bucket:b,path:p,s}]);return Promise.resolve({data:{signedUrl:'https://api.test/sign/'+p},error:null});}})};
 w.SSMPDDb={client:{rpc,functions:{invoke},storage}};
 w.open=()=>{const win={location:{href:''},close(){}};opened.push(win);return win;};
 w.eval(SRC);
 const P=()=>w.document.querySelector('[data-mr-panel]');
 return {w,D:w.document,calls,opened,P,has:(n,p)=>calls.some(c=>c[0]===n&&(!p||p(c[1]||{}))),btn:s=>{const b=P().querySelector(s);assert.ok(b,'button '+s);b.click();}};
}
const MINE=(x)=>Object.assign({is_manager:false,used_today:2,daily_limit:20,items:[ITEM(1,{status:'done',status_note:'اتصلح ✓'})]},x||{});
const type=(w,el,v)=>{el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));};
const pick=(w,el,f)=>{Object.defineProperty(el,'files',{value:[f],configurable:true});el.dispatchEvent(new w.Event('change',{bubbles:true}));};
(async()=>{
 // 1. employee: top-bar button, form with the warning and the context, ✕ / Esc / إلغاء
 let submitted=null;
 let t=mk({roles:['reception'],rpc:{modification_request_mine:MINE(),modification_request_submit:a=>{submitted=a.p;return Promise.resolve({data:{id:'r9',number:9,used_today:3,daily_limit:20},error:null});}}});
 let {w,D,P,btn,has,calls}=t;await sleep(10);
 const b=D.querySelector('.topbar-tools #modreq-btn');assert.ok(b,'button in the top bar');assert.equal(b.getAttribute('aria-label'),'طلب تعديل');
 assert.equal(D.querySelector('.topbar-tools').firstElementChild,b,'first tool');
 b.click();await sleep(10);
 const pop=D.querySelector('[data-mr-pop]');assert.ok(!pop.hidden);
 assert.match(P().querySelector('.mr-warn').textContent,/ممنوع بيانات مرضى/);
 assert.match(P().textContent,/مريم أحمد/);assert.match(P().textContent,/خدمات العيادات الخارجية/);assert.match(P().textContent,/سونو — حدائق الأهرام/);
 assert.match(P().textContent,/فاضل لك 18 من 20 طلبات النهارده/);assert.doesNotMatch(P().textContent,/[٠-٩]/,'English digits');
 assert.equal(P().querySelector('[data-mr-go="all"]'),null,'employees: no «كل الطلبات»');
 btn('[data-mr-close]');assert.ok(pop.hidden,'✕ closes');
 b.click();await sleep(10);P().dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));assert.ok(pop.hidden,'Esc closes');
 b.click();await sleep(10);[...P().querySelectorAll('[data-mr-close]')].find(x=>/إلغاء/.test(x.textContent)).click();assert.ok(pop.hidden,'إلغاء closes');

 // too short → message, nothing saved
 b.click();await sleep(10);type(w,P().querySelector('[data-mr-body]'),'قصير');btn('[data-mr-act="submit"]');await sleep(5);
 assert.match(P().textContent,/10 حروف على الأقل/);assert.ok(!has('modification_request_submit'));
 // the screenshot: wrong type / too big refused; a good one, «شيل الصورة», pick again
 pick(w,P().querySelector('[data-mr-file]'),new w.File(['x'],'a.gif',{type:'image/gif'}));assert.match(P().textContent,/لازم تكون PNG أو JPG/);
 pick(w,P().querySelector('[data-mr-file]'),new w.File([new Uint8Array(2*1024*1024+1)],'big.png',{type:'image/png'}));assert.match(P().textContent,/أكبر من 2 ميجا/);
 pick(w,P().querySelector('[data-mr-file]'),new w.File(['png'],'shot.png',{type:'image/png'}));assert.match(P().textContent,/shot\.png/);
 btn('[data-mr-act="clear-img"]');assert.ok(P().querySelector('[data-mr-file]'),'removed');
 pick(w,P().querySelector('[data-mr-file]'),new w.File(['png'],'shot.png',{type:'image/png'}));
 assert.equal(P().querySelector('[data-mr-body]').value,'قصير','text kept while picking');
 type(w,P().querySelector('[data-mr-body]'),'زرار «احفظ» في الشاشة دي مش بيعمل حاجة');assert.match(P().querySelector('[data-mr-count]').textContent,/^3\d \/ 2,000$/);
 btn('[data-mr-act="submit"]');await sleep(20);
 const up=calls.find(c=>c[0]==='upload')[1];assert.equal(up.bucket,'modification-requests');assert.match(up.path,/^a3\/[0-9a-f-]{36}\.png$/);assert.equal(up.upsert,false);
 assert.equal(submitted.body,'زرار «احفظ» في الشاشة دي مش بيعمل حاجة');assert.equal(submitted.screen,'reception_services');assert.equal(submitted.screen_label,'خدمات العيادات الخارجية');assert.equal(submitted.image_path,up.path);
 assert.ok(!('created_by_name' in submitted)&&!('branch' in submitted),'name / branch / time come from the server');
 assert.ok(calls.findIndex(c=>c[0]==='upload')<calls.findIndex(c=>c[0]==='modification_request_submit'));
 assert.ok(has('fn:modification-request-notify',x=>x.id==='r9'),'e-mail after saving');
 assert.match(P().textContent,/طلبك اتسجّل — رقم #9/);assert.match(P().querySelector('[data-mr-mail]').textContent,/اتبعت إشعار للمراجعة ✓/);
 // «طلباتي» → → back; «طلب تاني»
 btn('.mr-done [data-mr-go="mine"]');await sleep(10);assert.match(P().textContent,/#1/);assert.match(P().textContent,/رد الإدارة: اتصلح ✓/);assert.match(P().textContent,/اتعمل/);
 btn('[data-mr-back]');await sleep(10);assert.match(P().textContent,/طلبك اتسجّل/,'→ back');
 btn('[data-mr-act="new"]');assert.equal(P().querySelector('[data-mr-body]').value,'','fresh form');assert.ok(P().querySelector('[data-mr-file]'));
 // shell redrawn → the button comes back
 D.getElementById('app-root').innerHTML=SHELL;await sleep(20);assert.ok(D.querySelector('.topbar-tools #modreq-btn'),'re-added after redraw');

 // 2. e-mail failed → still saved; upload refused → nothing submitted; server refusal (limit) shown; limit reached → disabled
 t=mk({roles:['reception'],rpc:{modification_request_mine:MINE(),modification_request_submit:{id:'r10',number:10,used_today:4,daily_limit:20}},fn:()=>({data:null,error:{message:'x'}})});
 await t.w.SSMPDModRequest.open();type(t.w,t.P().querySelector('[data-mr-body]'),'الطباعة بتطلع فاضية في الشاشة دي');t.btn('[data-mr-act="submit"]');await sleep(20);
 assert.match(t.P().textContent,/رقم #10/);assert.match(t.P().textContent,/الطلب محفوظ، بس الإشعار ما اتبعتش دلوقتي/);
 t=mk({roles:['reception'],upErr:'mime type not supported',rpc:{modification_request_mine:MINE()}});await t.w.SSMPDModRequest.open();
 type(t.w,t.P().querySelector('[data-mr-body]'),'الطباعة بتطلع فاضية في الشاشة دي');pick(t.w,t.P().querySelector('[data-mr-file]'),new t.w.File(['x'],'s.jpg',{type:'image/jpeg'}));
 t.btn('[data-mr-act="submit"]');await sleep(20);assert.match(t.P().textContent,/الصورة ما اترفعتش/);assert.ok(!t.has('modification_request_submit'));
 assert.match(t.calls.find(c=>c[0]==='upload')[1].path,/\.jpg$/);
 t=mk({roles:['reception'],rpc:{modification_request_mine:MINE(),modification_request_submit:()=>Promise.resolve({data:null,error:{message:'وصلت لحد 20 طلبات النهارده — ابعت الباقي بكرة'}})}});
 await t.w.SSMPDModRequest.open();type(t.w,t.P().querySelector('[data-mr-body]'),'الطباعة بتطلع فاضية في الشاشة دي');t.btn('[data-mr-act="submit"]');await sleep(20);
 assert.match(t.P().textContent,/وصلت لحد 20 طلبات النهارده/);assert.ok(!t.has('fn:modification-request-notify'));
 t=mk({roles:['reception'],rpc:{modification_request_mine:MINE({used_today:20})}});await t.w.SSMPDModRequest.open();
 assert.ok(t.P().querySelector('[data-mr-act="submit"]').disabled);assert.ok(t.P().querySelector('[data-mr-body]').disabled);assert.match(t.P().textContent,/وصلت لحد طلبات النهارده/);
 // an employee who opens «كل الطلبات» directly lands on the form, the list RPC is never called
 t=mk({roles:['reception'],rpc:{modification_request_mine:MINE()}});await t.w.SSMPDModRequest.open('all');await sleep(10);
 assert.ok(!t.has('modification_request_list'));assert.ok(t.P().querySelector('[data-mr-body]'));
 // empty «طلباتي»
 t=mk({roles:['designer'],rpc:{modification_request_mine:MINE({items:[]})}});await t.w.SSMPDModRequest.open('mine');await sleep(10);assert.match(t.P().textContent,/مفيش طلبات منك لسه/);

 // 3. managers (super admin, GM): «كل الطلبات», filters, search (> 9), status, resend, screenshot
 for(const roles of [['super_admin'],['general_manager']]){
  const items=Array.from({length:11},(_,i)=>ITEM(i+1));let status=null,requeued=null;
  t=mk({roles,id:'a1',name:'محمد',rpc:{modification_request_mine:MINE({is_manager:true,items:[]}),
   modification_request_list:a=>ok2({counts:{all:11,new:a.p_status==='done'?0:11,in_progress:0,done:a.p_status==='done'?1:0,rejected:0,mail_failed:1},items:a.p_status==='done'?[ITEM(3,{status:'done'})]:items}),
   modification_request_set_status:a=>{status=a;return a.p_status==='rejected'&&!a.p_note?Promise.resolve({data:null,error:{message:'اكتب سبب الرفض'}}):ok2({number:4,status:a.p_status});},
   modification_request_requeue:a=>{requeued=a.p_id;return ok2({number:2,mail_status:'pending'});}}});
  ({w,D,P,btn,has,calls}=t);
  await w.SSMPDModRequest.open();btn('[data-mr-go="all"]');await sleep(20);
  assert.ok(P().querySelector('[data-mr-back]')&&P().querySelector('[data-mr-close]'),'→ and ✕');
  assert.equal(P().querySelectorAll('[data-mr-item]').length,11);
  const who=P().querySelectorAll('[data-mr-item] .mr-who');assert.equal(who.length,11,'every request shows who sent it');
  assert.equal(who[0].textContent,'طلب من: مريم أحمد محمود — موظفة استقبال');assert.equal(who[4].textContent,'طلب من: شروق','no title → name only');assert.match(P().textContent,/1 طلب الإيميل بتاعه ما اتبعتش/);assert.doesNotMatch(P().textContent,/[٠-٩]/);
  const q=P().querySelector('[data-mr-q]');assert.ok(q,'search on a long list');type(w,q,'شروق');
  assert.equal([...P().querySelectorAll('[data-mr-item]')].filter(x=>!x.hidden).length,1);type(w,q,'موظفة استقبال');assert.equal([...P().querySelectorAll('[data-mr-item]')].filter(x=>!x.hidden).length,10,'search by job title');type(w,q,'#11');assert.equal([...P().querySelectorAll('[data-mr-item]')].filter(x=>!x.hidden).length,1);
  type(w,q,'مش موجود خالص');assert.ok(!P().querySelector('[data-mr-none]').hidden);type(w,q,'');
  // status: reject without a reason → the server's words; with a reason → saved
  let li=P().querySelectorAll('[data-mr-item]')[3];li.querySelector('[data-mr-status]').value='rejected';li.querySelector('[data-act],[data-mr-act="save"]').click();await sleep(10);
  assert.match(P().textContent,/اكتب سبب الرفض/);assert.equal(status.p_id,'r4');
  li=P().querySelectorAll('[data-mr-item]')[3];li.querySelector('[data-mr-status]').value='in_progress';li.querySelector('[data-mr-note]').value='شغالين عليه';li.querySelector('[data-mr-act="save"]').click();await sleep(10);
  assert.deepEqual(JSON.parse(JSON.stringify(status)),{p_id:'r4',p_status:'in_progress',p_note:'شغالين عليه'});assert.match(P().textContent,/اتحفظت حالة الطلب #4: قيد التنفيذ/);
  // resend only where not sent
  assert.equal(P().querySelectorAll('[data-mr-act="resend"]').length,1);btn('[data-mr-act="resend"]');await sleep(20);
  assert.equal(requeued,'r2');assert.ok(has('fn:modification-request-notify',x=>x.id==='r2'));assert.match(P().textContent,/الإيميل بتاع الطلب #2 اتبعت ✓/);
  // screenshot via a 5-minute signed link
  btn('[data-mr-act="img"]');await sleep(10);assert.ok(has('signed',x=>x.bucket==='modification-requests'&&x.path==='a3/00000000-0000-4000-8000-000000000901.png'&&x.s===300));
  assert.equal(t.opened[0].location.href,'https://api.test/sign/a3/00000000-0000-4000-8000-000000000901.png');
  // filter
  btn('[data-mr-filter="done"]');await sleep(10);assert.ok(has('modification_request_list',x=>x.p_status==='done'));assert.equal(P().querySelectorAll('[data-mr-item]').length,1);
  assert.equal(P().querySelector('[data-mr-q]'),null,'no search on a short list');
  btn('[data-mr-filter=""]');await sleep(10);assert.ok(has('modification_request_list',x=>x.p_status===null));
  btn('[data-mr-back]');await sleep(10);assert.ok(P().querySelector('[data-mr-body]'),'→ back to the form');
 }
 // 4. a refused list (server says no) → message, no list
 t=mk({roles:['general_manager'],rpc:{modification_request_mine:MINE({is_manager:true}),modification_request_list:()=>Promise.resolve({data:null,error:{message:'كل الطلبات للمالك والإدارة بس'}})}});
 await t.w.SSMPDModRequest.open('all');await sleep(10);assert.match(t.P().textContent,/كل الطلبات للمالك والإدارة بس/);assert.equal(t.P().querySelectorAll('[data-mr-item]').length,0);
 // nobody signed in: no button
 const dom=new JSDOM('<body><div id="app-root">'+SHELL+'</div></body>',{runScripts:'outside-only'});dom.window.eval(SRC);await sleep(10);assert.equal(dom.window.document.querySelector('#modreq-btn'),null);
 console.log('PASS modification request screen: top-bar button (kept after redraw), patient-data warning, context, ✕ / Esc / إلغاء / → back, validation, screenshot type/size/remove/upload to own folder, submit → e-mail sent / failed, daily limit, «طلباتي», managers only: list with the sender full name + job title, filters, search, status (refusal shown), resend, signed screenshot link');
})().catch(e=>{console.error(e);process.exit(1);});
function ok2(v){return Promise.resolve({data:v,error:null});}
