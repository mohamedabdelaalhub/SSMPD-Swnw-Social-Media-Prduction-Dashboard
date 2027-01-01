// ci:fast
// «رصيد افتتاحي للمخزون» (20261226160000), live mode, real roles, invented data: the button in «الأرصدة والتصحيحات» for both kinds of reader, the page's
// states, the request, the approval from the reviewer inbox, a changed figure, the refusal. Every button, ✕ and رجوع is pressed.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const root=path.join(__dirname,'..'),R=f=>fs.readFileSync(path.join(root,f),'utf8'),tick=ms=>new Promise(r=>setTimeout(r,ms||30)),now='2026-12-27T10:00:00Z';
const TODO={amount:40000,moves:65,no_cost:3,file_moves:5,file_amount:4000,mark:'m1',can_request:true,can_review:false,elsewhere:false,pending:null,done:[],stores:47500,moving:500,ledger:8000};
const PEND={id:'r1',amount:40000,moves:65,by:'محاسب تجريبي',at:now,mine:false,changed:false},DONE={...TODO,amount:0,moves:0,ledger:48000,done:[{id:'r1',amount:40000,moves:65,by:'محاسب تجريبي',approved_by:'مدير تجريبي',at:now,entry_no:1234,entry_id:'e1'}]};
const ROWS=[{item:'بيتادين',unit:'علبة',store:'مخزن أ',quantity:10,cost:60,value:600,at:now},{item:'شاش معقّم',unit:'قطعة',store:'مخزن ب',quantity:400,cost:5,value:2000,at:now}];
function run(role){
 const w=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-toolbar"></div></div></div></section></body></html>',{runScripts:'outside-only',url:'https://example.test/'}).window;
 const calls=[],loaded=[],T={state:TODO,toast:'',css:[]};w.eval(R('assets/js/money-format.js'));w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:m=>{T.toast=m;},error(){}};
 w.SSMPDLazy={css:l=>{T.css.push(l[0]);return Promise.resolve();},script(l){for(const u of l){const f=u.split('?')[0];if(!loaded.includes(f)){loaded.push(f);w.eval(R(f));}}return Promise.resolve();}};
 w.SSMPDDb={client:{rpc:(n,a)=>{a=JSON.parse(JSON.stringify(a||{}));calls.push([n,a]);if(n==='clinic_review_inbox')return Promise.resolve({data:{visible:true,can_review:true,shifts:[],open_shifts:[],handovers:[],requests:[
   {source:'stock_opening',kind:'stock_opening',id:'r1',amount:40000,count:65,by:'محاسب تجريبي',at:now,mine:false},{source:'stock_opening',kind:'stock_opening',id:'r2',amount:40000,count:65,by:'أنا',at:now,mine:true}],counts:{requests:1,total:1}},error:null});
  if(n==='clinic_finance_stock_opening'){if(T.fail&&(!T.fail.on||T.fail.on===a.p_action)){const e=T.fail;T.fail=null;return Promise.resolve({data:null,error:e});}
   if(a.p_action==='state')return Promise.resolve({data:JSON.parse(JSON.stringify(T.state)),error:null});if(a.p_action==='moves')return Promise.resolve({data:ROWS,error:null});return Promise.resolve({data:{id:'r1',status:'ok'},error:null});}return Promise.resolve({data:null,error:null});}}};
 return Object.assign(T,{w,d:w.document,calls,loaded,win:()=>w.document.querySelector('[data-sop]'),q:s=>w.document.querySelector('[data-sop] '+s),sent:()=>calls.filter(c=>c[0]==='clinic_finance_stock_opening'&&/request|review/.test(c[1].p_action)).map(c=>c[1])});
}
const noJunk=t=>assert.doesNotMatch(t.win().textContent,/undefined|null|NaN|[٠-٩]/);
(async()=>{
 // 1) the button, for who reviews the ledger and for who only reads it
 for(const can_review of[true,false]){const t=run(can_review?'financial_manager':'accountant'),w=t.w,b=t.d.createElement('div');t.d.body.appendChild(b);
  w.SSMPDFinanceControls={panel:()=>'',act:()=>false};w.eval(R('assets/js/finance/finance-reports.js'));w.eval(R('assets/js/finance/ledger-editor.js'));
  const esc=v=>String(v==null?'':v),h={esc,money:v=>Number(v).toFixed(2),btn:(a,id,x)=>'<button type="button" data-fin-action="'+a+'" data-id="'+id+'">'+x+'</button>',table:()=>''},d={me:'a1',can_review,can_create:true};
  b.innerHTML=w.SSMPDFinanceControls.panel('manual',d,h);const all=b.querySelectorAll('[data-fin-action="stock-opening"]');assert.equal(all.length,1,'one button');assert(b.querySelector('[data-fin-action="manual-new"]'),'the old button stays');
  assert.equal(w.SSMPDFinanceControls.act('stock-opening','',d,h),true);await tick();assert(t.win());assert.match(t.css[0],/^assets\/css\/stock-opening\.css\?v=/);}
 // 2) the one who asks
 let t=run('accountant');t.w.eval(R('assets/js/finance/finance-stock-opening.js'));const open=async(o)=>{t.w.SSMPDStockOpening.open(o);await tick();};
 await open();noJunk(t);let x=t.win().textContent;assert.match(x,/40,000/);assert.match(x,/لسه ما اتسجلش/);assert.match(x,/60 حركة · 36,000/);assert.match(x,/5 حركات · 4,000/);assert.match(x,/3 حركات من غير تكلفة/);assert.match(x,/أرصدة أول المدة/);
 assert.equal(t.win().querySelectorAll('.calm-btn.primary').length,1,'one filled button');t.q('[data-sop-x]').click();assert.equal(t.win(),null,'✕ closes');await open();t.q('[data-sop-back]').click();assert.equal(t.win(),null,'رجوع closes the page');
 await open();t.q('[data-sop-moves]').click();await tick();assert.match(t.q('h2').textContent,/حركات/);assert.equal(t.win().querySelectorAll('.sop-row').length,2);noJunk(t);const s=t.q('input[type=search]');s.value='معقم';s.dispatchEvent(new t.w.Event('input'));assert.equal(t.win().querySelectorAll('.sop-row').length,1);assert.match(t.q('.calm-lh').textContent,/1.*2,000/);
 s.value='لا يوجد';s.dispatchEvent(new t.w.Event('input'));assert.match(t.q('[data-sop-list]').textContent,/مفيش حركات/);t.q('[data-sop-back]').click();assert(t.q('[data-sop-ask]'),'رجوع from the list goes back to the page');
 t.fail={on:'request',message:'مفيش اتصال'};t.q('[data-sop-ask]').click();await tick();assert.match(t.q('[data-sop-err]').textContent,/مفيش اتصال/);const k=t.sent()[0].p_token;t.state={...TODO,pending:{...PEND,mine:true}};t.q('[data-sop-ask]').click();await tick();
 assert.deepEqual(t.sent().map(c=>[c.p_action,c.p,c.p_token]),[['request',{mark:'m1'},k],['request',{mark:'m1'},k]],'the second press carries the same key, and no amount is sent');assert.match(t.toast,/اتبعت/);
 assert.match(t.win().textContent,/مستني موافقة شخص تاني/);assert.equal(t.q('[data-sop-ok]'),null,'my own request: no approve');assert.equal(t.q('[data-sop-no]'),null);assert.equal(t.q('[data-sop-ask]'),null);t.q('[data-sop-x]').click();
 // a changed figure reloads with the server's words
 t.state=TODO;await open();t.fail={on:'request',hint:'stale',message:'الرقم اتغيّر'};t.state={...TODO,amount:41000,mark:'m2'};t.q('[data-sop-ask]').click();await tick();assert.match(t.q('[data-sop-err]').textContent,/الرقم اتغيّر/);assert.match(t.win().textContent,/41,000/);t.q('[data-sop-ask]').click();await tick();assert.equal(t.sent().pop().p.mark,'m2');t.q('[data-sop-x]').click();
 // who cannot ask, the general opening, nothing waiting, no connection
 t.state={...TODO,can_request:false,can_review:true};await open();assert.equal(t.q('[data-sop-ask]'),null);assert.match(t.win().textContent,/بييجي من المحاسب/);t.q('[data-sop-x]').click();t.state={...TODO,elsewhere:true};await open();assert.equal(t.q('[data-sop-ask]'),null);assert(t.q('[data-sop-elsewhere]'));t.q('[data-sop-x]').click();
 t.state={...TODO,amount:0,moves:0,file_moves:0,file_amount:0,no_cost:0};await open();assert.match(t.win().textContent,/مفيش رصيد افتتاحي مستني/);t.q('[data-sop-x]').click();t.fail={message:'الشبكة وقعت'};await open();assert.match(t.win().textContent,/الشبكة وقعت/);t.q('[data-sop-again]').click();await tick();assert(t.q('.calm-hero')||t.q('.calm-empty'));t.q('[data-sop-x]').click();
 // «اتسجل قبل كده»
 t.state=DONE;await open();noJunk(t);x=t.win().textContent;assert.match(x,/اتسجل قبل كده/);assert.match(x,/مدير تجريبي/);assert.match(x,/27\/12\/2026/);assert.match(x,/الفرقمفيش/);assert.equal(t.win().querySelectorAll('.primary').length,0);const l=t.q('[data-sop-lines]');assert.equal(l.hidden,true);t.q('[data-sop-entry]').click();assert.equal(l.hidden,false);assert.match(l.textContent,/1,234/);t.q('[data-sop-entry]').click();assert.equal(l.hidden,true);
 t.q('[data-sop-moves]').click();await tick();assert.deepEqual(t.calls.pop()[1].p,{id:'r1'});t.q('[data-sop-x]').click();t.state={...DONE,ledger:47000};await open();assert.match(t.win().textContent,/الفرق1,000/);t.q('[data-sop-x]').click();
 // 3) the second person, from the inbox
 t=run('general_manager');t.w.eval(R('assets/js/today/today-review-inbox.js'));await tick();const f=t.d.querySelector('[data-tri-fold-toggle]');if(f&&f.getAttribute('aria-expanded')==='false')f.click();const g=t.d.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 const item=id=>t.d.querySelector('[data-tri-item="stock_opening:'+id+'"]');assert.match(item('r1').textContent,/رصيد افتتاحي للمخزون/);assert.match(item('r1').textContent,/40,000/);assert.doesNotMatch(item('r1').textContent,/undefined|null/);assert.equal(item('r1').querySelector('[data-tri-do]'),null,'no quick approve');assert.equal(item('r2').querySelector('.tri-ok'),null,'my own request: no button');
 item('r1').querySelector('[data-tri-details]').click();assert.match(item('r1').textContent,/مرة واحدة/);t.state={...TODO,can_request:false,can_review:true,pending:PEND};
 const go=async()=>{item('r1').querySelector('[data-tri-sop]').click();await tick();};await go();noJunk(t);assert.match(t.win().textContent,/مستني موافقتك/);assert.equal(t.win().querySelectorAll('.primary').length,1);
 t.q('[data-sop-no]').click();assert.equal(t.q('[data-sop-note]').hidden,false,'a refusal asks for its reason');t.q('[data-sop-no]').click();assert.equal(t.sent().length,0);assert.match(t.q('[data-sop-err]').textContent,/سبب الرفض/);t.q('[data-sop-x]').click();
 t.state={...t.state,pending:{...PEND,changed:true}};await go();assert.equal(t.q('[data-sop-ok]'),null,'changed since: it can only be refused');t.q('[data-sop-no]').click();t.q('[name=sop_note]').value='الحركات اتغيّرت';t.q('[data-sop-no]').click();await tick();assert.deepEqual(t.sent().pop().p,{id:'r1',approve:false,note:'الحركات اتغيّرت'});t.q('[data-sop-x]').click();
 t=Object.assign(t,{state:{...TODO,can_request:false,can_review:true,pending:PEND}});t.w.SSMPDStockOpening.open();await tick();t.state=DONE;t.q('[data-sop-ok]').click();await tick();assert.deepEqual(t.sent().pop().p,{id:'r1',approve:true});assert.match(t.win().textContent,/اتسجل قبل كده/);t.q('[data-sop-back]').click();assert.equal(t.win(),null);
 console.log('stock opening (screens): ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
