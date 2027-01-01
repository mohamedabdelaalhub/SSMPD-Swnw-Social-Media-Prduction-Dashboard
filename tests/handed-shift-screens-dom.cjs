// ci:fast
// «سلّم واقفل ورديتي» screens (owner «موافق» 2026-12-18 on docs/ui-references/mockups/handed-shift-status.html @4c8f5eba). A RECEPTION
// cashier, every new button clicked (rule 9), server answers shaped like public.clinic_reception_shift_handovers (20261218170000),
// clinic_reception_shift_reminder 'handed' (20261218120000) and Finance 5's clinic_finance_end_empty (#1560, feature-detected):
//   (1) a handover that does NOT end the shift → «تم إرسال التسليم» + «أقفل الوردية» / «كمّل الوردية»; ✕ / Esc / «كمّل» = keep; an
//       end-of-shift handover → no question;
//   (2) «أقفل الوردية» → end_empty(shift) → closed; server without it → a clear note + «سلّم» (counted end form); 'close_with_cash' → its
//       message + «سلّم» (part form);
//   (3) «درجي»: handed → «تم التسليم — بانتظار الاستلام» + «فتح وردية جديدة» (opens the shift form), never «اقفل»/«تسليم»; running →
//       «بانتظار الاستلام: Y (N تسليم)» + the handovers table with ONE total line;
//   (4) «الخزن والورديات»: an ended shift leaves «مفتوحة» for «تم التسليم — بانتظار الاستلام» (tile + group, no close button); a running one
//       gets «مفتوحة — تسليم N بانتظار الاستلام»; each row «▾ التسليمات (N) — الإجمالي X» opens the table. Sample data only.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const tick=ms=>new Promise(r=>setTimeout(r,ms||30));
const CASHIER=e=>Object.assign({},e,{net_difference:null,items:e.items.map(x=>{const y=Object.assign({},x);delete y.difference;return y;})});
const ENTRY_RUN={shift_id:'fs-1',ended:false,mine:true,items:[{kind:'peer',id:'h1',amount:3000,to:'مريم (الحسابات)',status:'accepted',difference:0},{kind:'peer',id:'h2',amount:5710,to:'مريم (الحسابات)',status:'pending',difference:null}],total:8710,net_difference:0,pending:5710,pending_count:1};
function boot(answers){
 const dom=new JSDOM('<!doctype html><html dir="rtl"><head></head><body><div id="home"></div><div id="bar"></div></body></html>',{url:'https://x.test/',runScripts:'outside-only'});
 const w=dom.window,calls=[],toasts=[],opened=[];Object.defineProperty(w,'crypto',{value:webcrypto});
 w.SSMPDToast={show:m=>toasts.push(m),error:m=>toasts.push(m)};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};
 w.SSMPDRoles={canSeeTab:()=>true,hasAnyRole:(a,l)=>l.indexOf(a.role)>=0,rolesOf:a=>[a.role]};w.SSMPDMoney={format:(v,o)=>Number(v).toFixed(2)+' '+o.unit};
 w.SSMPDReception={openShiftOpen:f=>{opened.push(f);return Promise.resolve(true);}};
 w.SSMPDLazy={script:list=>{list.forEach(u=>{const f=u.split('?')[0];calls.push(['lazy',f]);w.eval(fs.readFileSync(f,'utf8'));});return Promise.resolve();}};
 w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);const v=answers(n,a||{});return v&&v.error?{data:null,error:v.error}:{data:v,error:null};}}};
 return {w,d:w.document,calls,toasts,opened};
}
(async()=>{
 // (1) + (2) via the real handover window (peer-handover.js)
 for(const mode of ['part','end']){
  let endEmpty=null;const t=boot((n,a)=>{if(n==='clinic_finance_peer_handover'){if(a.p_action==='inbox')return {incoming:[],outgoing:[]};if(a.p_action==='options')return {shift:{id:'fs-1',register:'خزنة الاستقبال 1',cash:5710,available:5710},colleagues:[{shift_id:'s-m',name:'مريم (الحسابات)',register:'خزنة مريم — الحسابات',intermediate:true}]};if(a.p_action==='request')return {id:'h2',to_name:'مريم (الحسابات)',amount:a.p_payload.amount||5710};}
   if(n==='clinic_finance_end_empty'){endEmpty=JSON.parse(JSON.stringify(a));return {id:'fs-1',status:'open',handover_difference:0};}if(n==='clinic_reception_shift_reminder')return {state:'handed',receiver:'مريم (الحسابات)'};return {};});
  t.w.eval(fs.readFileSync('assets/js/reception/peer-handover.js','utf8'));const q=s=>t.d.querySelector(s);
  await t.w.SSMPDPeerHandover.openSend();await tick(60);const f=q('[data-peer-form]');f.elements.to.value='s-m';
  if(mode==='part'){f.elements.amount.value='5710';}else{f.querySelector('input[value=end]').checked=true;f.dispatchEvent(new t.w.Event('change'));f.elements.c100.value='57';f.elements.c10.value='1';f.dispatchEvent(new t.w.Event('input'));}
  f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick(120);
  if(mode==='end'){assert.equal(q('[data-shh-after]'),null,'end-of-shift handover → no question');continue;}
  let pop=q('[data-shh-after]');assert(pop,'the question after a handover that did not end the shift');assert.match(pop.textContent,/تم إرسال التسليم/);assert.match(pop.textContent,/5710\.00 ج\.م/);assert.match(pop.textContent,/مريم \(الحسابات\)/);assert.match(pop.textContent,/هل تريد إقفال الوردية الآن؟/);
  q('[data-shh-keep]').click();assert.equal(q('[data-shh-after]'),null,'«كمّل الوردية» keeps the shift');assert.equal(endEmpty,null);
  t.w.SSMPDShiftHandovers.afterSend({shiftId:'fs-1',toName:'مريم (الحسابات)',amount:5710});q('[data-shh-x]').click();assert.equal(q('[data-shh-after]'),null,'✕ = keep');
  t.w.SSMPDShiftHandovers.afterSend({shiftId:'fs-1',toName:'مريم (الحسابات)',amount:5710});q('[data-shh-after]').dispatchEvent(new t.w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));assert.equal(q('[data-shh-after]'),null,'Esc = keep');
  t.w.SSMPDShiftHandovers.afterSend({shiftId:'fs-1',toName:'مريم (الحسابات)',amount:5710});q('[data-shh-close-shift]').click();await tick(60);
  assert.deepEqual(endEmpty,{p_shift:'fs-1',p_note:'إقفال الوردية بعد التسليم'},'«أقفل الوردية» → end_empty');assert.equal(q('[data-shh-after]'),null);assert(t.toasts.some(x=>/تم إقفال الوردية/.test(x)));
 }
 // (2) server without end_empty → note + «سلّم» (counted end form); close_with_cash → message + «سلّم» (part form)
 for(const kind of ['missing','cash']){
  const t=boot(n=>n==='clinic_finance_end_empty'?{error:kind==='missing'?{code:'PGRST202',message:'Could not find the function public.clinic_finance_end_empty'}:{message:'في الدرج 200.00 — سلّمها الأول',hint:'close_with_cash'}}:{});
  t.w.eval(fs.readFileSync('assets/js/reception/reception-shift-handovers.js','utf8'));const reopened=[];
  t.w.SSMPDShiftHandovers.afterSend({shiftId:'fs-1',toName:'مريم',amount:100,reopen:e=>reopened.push(e)});t.d.querySelector('[data-shh-close-shift]').click();await tick(60);
  const st=t.d.querySelector('[data-shh-st]').textContent;assert.match(st,kind==='missing'?/غير متاح بعد/:/سلّمها الأول/);
  t.d.querySelector('[data-shh-hand]').click();assert.deepEqual(reopened,[kind==='missing'],'«سلّم» reopens the right form');assert.equal(t.d.querySelector('[data-shh-after]'),null);
 }
 // (3) «درجي»
 for(const state of ['handed','open']){
  const t=boot(n=>{if(n==='clinic_reception_shift_reminder')return state==='handed'?{state:'handed',receiver:'مريم (الحسابات)'}:{state:'open',opened_at:new Date().toISOString()};
   if(n==='clinic_reception_shift_handovers')return [CASHIER(state==='handed'?Object.assign({},ENTRY_RUN,{ended:true}):ENTRY_RUN)];return {};});
  t.w.eval(fs.readFileSync('assets/js/reception/reception-drawer.js','utf8'));const home=t.d.getElementById('home'),bar=t.d.getElementById('bar');
  await t.w.SSMPDReceptionDrawer.mountHome(home);await t.w.SSMPDReceptionDrawer.mountBar(bar);await tick(80);
  const tbl=home.querySelector('[data-shh]');assert(tbl,state+': handovers table');assert.equal(tbl.querySelectorAll('tbody tr').length,3,'2 rows + total');
  assert.match(tbl.querySelector('[data-shh-total]').textContent,/الإجمالي المسلَّم: 8710\.00 ج\.م/);assert.match(tbl.textContent,/بانتظار الاستلام/);
  assert.doesNotMatch(tbl.textContent,/الفرق/,'blind count: the cashier sees no difference / net difference');
  if(state==='handed'){
   assert.match(home.textContent,/تم التسليم — بانتظار الاستلام/);assert.match(home.textContent,/تم تسليم الوردية إلى مريم \(الحسابات\)/);assert.doesNotMatch(home.textContent+bar.textContent,/اقفل|ميعاد القفل/,'never «اقفل» again');
   assert.equal(home.querySelector('[data-rd="end"],[data-rd="peer"]'),null,'no «تسليم» tiles');assert.match(bar.textContent,/تم التسليم — بانتظار الاستلام/);
   home.querySelector('[data-rd="open_shift"]').click();await tick(30);assert.deepEqual(t.opened,[true],'«فتح وردية جديدة» opens the shift form');
  }else{assert.match(home.querySelector('[data-rd-transit]').textContent,/بانتظار الاستلام: 5710\.00 ج\.م \(1 تسليم\)/);}
 }
 // (4) «الخزن والورديات»
 {const t=boot(n=>n==='clinic_reception_shift_handovers'?[Object.assign({},ENTRY_RUN,{shift_id:'fs-A',ended:true}),Object.assign({},ENTRY_RUN,{shift_id:'fs-B'})]:{});
  t.w.eval(fs.readFileSync('assets/js/reception/reception-shifts-view.js','utf8'));
  const c={lookup:(k,id)=>id==='r1'?'خزنة الاستقبال 1':'خزنة الاستقبال 2',stamp:()=>'18/12 21:40'},b=(a,id,l)=>'<button data-rx-action="'+a+'" data-id="'+id+'">'+l+'</button>',e=v=>String(v),m=v=>Number(v).toFixed(2);
  const dd={shifts:[{id:'r-A',register_id:'r1',status:'open',finance_shift_id:'fs-A',opened_at:'2026-12-18T19:40:00Z'},{id:'r-B',register_id:'r2',status:'open',finance_shift_id:'fs-B',opened_at:'2026-12-18T12:00:00Z'}],can_manage:true};
  const host=t.d.createElement('div');host.innerHTML=t.w.SSMPDReceptionShiftsView.panel({c,d:dd,b,e,m});t.d.body.appendChild(host);
  t.w.SSMPDReceptionShiftsView.decorate({host});await tick(80);const root=host.querySelector('[data-rsv]');
  const A=root.querySelector('[data-rsv-fin="fs-A"]'),B=root.querySelector('[data-rsv-fin="fs-B"]');
  assert.equal(A.getAttribute('data-rsv-row'),'handed');assert.equal(A.closest('[data-rsv-group]').getAttribute('data-rsv-group'),'handed','moved to «تم التسليم — بانتظار الاستلام»');
  assert.match(A.closest('[data-rsv-group]').textContent,/تم التسليم — بانتظار الاستلام/);assert.equal(A.querySelector('[data-rx-action="shift_close"]'),null,'no close button on a handed shift');assert.match(A.textContent,/بانتظار تأكيد الاستلام/);
  assert.equal(root.querySelector('.rsv-tile[data-rsv-f="open"] b').textContent,'1','«ورديات مفتوحة» no longer counts it');assert.equal(root.querySelector('.rsv-tile[data-rsv-f="handed"] b').textContent,'1','own tile');
  assert.match(B.textContent,/مفتوحة — تسليم 1 بانتظار الاستلام/);assert(B.querySelector('[data-rx-action="shift_close"]'),'a running shift keeps its close button');
  const det=B.querySelector('[data-shh-more]');assert.match(det.querySelector('summary').textContent,/التسليمات \(2\) — الإجمالي 8710\.00 ج\.م/);assert.equal(det.open,false,'collapsed');
  det.querySelector('summary').click();assert.equal(det.open,true);assert(det.querySelector('[data-shh-total]'),'the total line');assert.match(det.textContent,/صافي الفرق: 0\.00 ج\.م/,'finance view keeps the difference');
  root.querySelector('.rsv-tile[data-rsv-f="handed"]').click();assert.equal(A.hidden,false);assert.equal(B.hidden,true,'tile filters to the handed ones');}
 console.log('PASS handed-shift screens (reception): «أقفل / كمّل» after a non-ending handover (✕/Esc/كمّل keep; أقفل → end_empty; missing → note + «سلّم» end form; close_with_cash → «سلّم» part form; end handover → no question); «درجي» handed + «فتح وردية جديدة», running transit line + table with one total (blind count: no difference for the cashier); «الخزن والورديات» handed group/tile, no close button, running chip, expandable table');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
