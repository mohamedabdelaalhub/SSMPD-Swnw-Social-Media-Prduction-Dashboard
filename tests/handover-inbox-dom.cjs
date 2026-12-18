// ci:fast
// «تسليمات بانتظارك» (owner «موافق» 2026-12-18, build plan P2, blind receipt): Mariam (intermediate cashier, accountant role, live mode —
// no practice layer loaded) presses every button: the card on the intermediate page, «عُدّ واستلم» (sheet: counted, optional note, ✕, رجوع,
// confirm; no amount, no difference) / «استلمت 0»; the bell count + its window (✕); the global popup from peer-handover.js (لاحقًا / ✕).
// Feature detection: with inbox.caps.accept_counted the row is blind and «رفض» is hidden (owner order, hidden not deleted); on today's
// server the row keeps the amount, «استلمت» and «رفض» (reason required).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const tick=(ms=15)=>new Promise(r=>setTimeout(r,ms));
const ROWS=[{id:'h1',from_name:'زينة',from_register:'درج الاستقبال 1',to_register:'خزينة مريم',amount:4230,created_at:'2026-12-18T20:05:00Z',end_of_shift:true},
 {id:'h2',from_name:'مازن',from_register:'درج الاستقبال 2',to_register:'خزينة مريم',amount:5400,created_at:'2026-12-18T20:20:00Z'},
 {id:'h3',from_name:'منار',from_register:'درج الاستقبال 3',to_register:'خزينة مريم',amount:0,created_at:'2026-12-18T20:30:00Z',end_of_shift:true,note:'لم يكن هناك تحصيل'},
 {id:'h4',from_name:'دينا',from_register:'درج 4',to_register:'درج 9',amount:300}];   // a plain peer handover — not Mariam's card
const ST={register:{name:'خزينة مريم',cashier:'مريم'},me:{cashier:true,approver:false},shift:{id:'S',mine:true,cash:1000,opened_at:'2026-12-18T08:00:00Z'},alert_amount:3000,week:{},receipts:[],payouts:[],deposits:[],reminders:[]};
function page(caps){
 const w=new JSDOM('<header><span class="bell-host" style="position:relative"><button id="notif-bell-btn">🔔</button></span></header><div id="host"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document;
 Object.defineProperty(w,'crypto',{value:webcrypto});const calls=[],toasts=[];const strip=r=>{const{amount,...x}=r;return x;};   // #1564: the receiver's rows carry no amount
 let inbox={incoming:caps?ROWS.map(strip):ROWS.slice(),outgoing:[],caps:caps?{accept_counted:true,blind_receipt:true}:undefined};
 w.SSMPDAuth={currentAdmin:{id:'mariam',role:'accountant'}};w.SSMPDToast={show:m=>toasts.push(m)};
 w.SSMPDDb={client:{rpc:async(fn,a)=>{calls.push([fn,a]);
  if(fn==='clinic_finance_intermediate')return {data:ST};
  if(fn==='clinic_finance_intermediate_holder')return {data:{register:'خزينة مريم',holder:'مريم',open:true}};
  if(fn==='clinic_finance_peer_handover'){if(a.p_action==='inbox')return {data:inbox};
   if(a.p_action==='accept'||a.p_action==='reject'){assert.ok(a.p_token,'idempotency token');inbox={...inbox,incoming:inbox.incoming.filter(h=>h.id!==a.p_payload.id)};return {data:{id:a.p_payload.id,status:a.p_action}};}}
  return {data:null};}}};
 const loaded=[];w.SSMPDLazy={css(){return Promise.resolve();},script(list){for(const u of list){const f=u.split('?')[0];if(!loaded.includes(f)){loaded.push(f);w.eval(fs.readFileSync(f,'utf8'));}}return Promise.resolve();}};
 w.SSMPDFinanceControls={panel:()=>''};w.eval(fs.readFileSync('assets/js/finance/finance-intermediate.js','utf8'));
 return {setInbox:x=>{inbox=x;},w,d,calls,toasts,loaded,q:s=>d.querySelector(s),acc:()=>calls.filter(c=>c[0]==='clinic_finance_peer_handover'&&/accept|reject/.test(c[1].p_action)).map(c=>[c[1].p_action,c[1].p_payload.id,c[1].p_payload.counted,c[1].p_payload.note])};
}
(async()=>{
 /* ---- 1. server takes any count → blind receipt (owner «موافق» 2026-12-18): no amount, «عُدّ واستلم» + «استلمت 0», no «رفض» ---- */
 let P=page(true);const box=P.d.getElementById('host');await P.w.SSMPDFinanceIntermediate.load(box);await tick(40);
 assert.deepEqual(P.loaded,['assets/js/finance/finance-handover-inbox.js'],'component loads lazily with the page');
 let card=P.q('[data-hib-card]');assert.ok(card,'card on the intermediate page');
 assert.match(card.querySelector('h4').textContent,/تسليمات بانتظارك\s*3/,'count = Mariam\'s rows only (the plain peer row is not hers)');
 assert.equal(card.querySelectorAll('[data-hib-row]').length,3);assert.equal(card.querySelectorAll('[data-hib-reject]').length,0,'«رفض» hidden (owner 2026-12-18)');
 assert.ok(!card.querySelector('.hib-amt'),'blind: no sent amount');assert.ok(!/4,230|5,400|تسليم بصفر/.test(card.textContent),'no amount anywhere on the card');
 assert.equal(card.querySelectorAll('[data-hib-count]').length,3,'«عُدّ واستلم» on every row');assert.equal(card.querySelectorAll('[data-hib-zero]').length,3,'«استلمت 0» on every row');
 assert.ok(!card.querySelector('[data-hib-ok],[data-hib-diff]'));
 // «عُدّ واستلم»: ✕, رجوع, empty refused, then a count with no reason asked
 card.querySelector('[data-hib-row="h2"] [data-hib-count]').click();let sh=P.q('[data-hib-sheet]');assert.ok(sh,'sheet opens');assert.ok(!/5,400/.test(sh.textContent),'sheet is blind');
 sh.querySelector('.modal-close[data-hib-close]').click();assert.ok(!P.q('[data-hib-sheet]'),'✕ closes the sheet');
 card.querySelector('[data-hib-row="h2"] [data-hib-count]').click();sh=P.q('[data-hib-sheet]');sh.querySelector('footer [data-hib-close]').click();assert.ok(!P.q('[data-hib-sheet]'),'رجوع closes the sheet');
 card.querySelector('[data-hib-row="h2"] [data-hib-count]').click();sh=P.q('[data-hib-sheet]');
 sh.querySelector('form').dispatchEvent(new P.w.Event('submit',{cancelable:true}));await tick(20);assert.match(sh.querySelector('.int-err').textContent,/اكتب المبلغ المعدود/,'empty count refused');
 sh.querySelector('[data-hib-counted]').value='5350';sh.querySelector('[data-hib-confirm]').click();await tick(40);
 assert.deepEqual(P.acc().pop(),['accept','h2',5350,''],'counted sent, no reason required');assert.ok(!P.q('[data-hib-sheet]'),'sheet closes after confirm');
 let tt=P.toasts.pop();assert.match(tt,/تم تسجيل الاستلام من مازن — شكرًا/);assert.ok(!/فرق|عجز|زيادة/.test(tt),'no difference to the receiver');
 card=P.q('[data-hib-card]');assert.match(card.querySelector('h4').textContent,/2/,'card reloads: one fewer');
 // «استلمت 0»
 card.querySelector('[data-hib-row="h1"] [data-hib-zero]').click();await tick(40);assert.deepEqual(P.acc().pop(),['accept','h1',0,''],'«استلمت 0» sends counted 0');
 P.q('[data-hib-row="h3"] [data-hib-count]').click();sh=P.q('[data-hib-sheet]');sh.querySelector('[data-hib-counted]').value='0';sh.querySelector('form').elements.note.value='لم يكن هناك تحصيل';sh.querySelector('[data-hib-confirm]').click();await tick(40);
 assert.deepEqual(P.acc().pop(),['accept','h3',0,'لم يكن هناك تحصيل'],'optional note sent');
 assert.match(P.q('[data-hib-card]').textContent,/لا توجد تسليمات بانتظارك/);
 // the bell: count + window with ✕
 const HI=P.w.SSMPDHandoverInbox;P.setInbox({incoming:ROWS.slice(),caps:{accept_counted:true}});HI.feed({incoming:ROWS.slice(),caps:{accept_counted:true}});const b=P.q('[data-hib-bell]');assert.ok(b,'bell count');assert.equal(b.textContent,'3');
 b.click();await tick(40);const win=P.q('[data-hib-window]');assert.ok(win,'bell opens the window');assert.ok(win.querySelector('[data-hib-row]'),'same rows in the window');
 win.querySelector('.modal-close[data-hib-close]').click();assert.ok(!P.q('[data-hib-window]'),'✕ closes the window');
 HI.feed({incoming:[ROWS[3]]});assert.ok(!P.q('[data-hib-bell]'),'no count when nothing is Mariam\'s');
 HI.feed({incoming:[{...ROWS[3],to_intermediate:true},{...ROWS[0],to_intermediate:false}]});assert.equal(P.q('[data-hib-bell]').textContent,'1','#1564 to_intermediate wins over the name');
 // the global popup (peer-handover.js poll) → our popup, no «رفض»; «لاحقًا» and ✕ close it
 P.w.eval(fs.readFileSync('assets/js/reception/peer-handover.js','utf8'));
 P.calls.length=0;P.w.SSMPDDb.client.rpc=(orig=>async(fn,a)=>fn==='clinic_finance_peer_handover'&&a.p_action==='inbox'?{data:{incoming:[ROWS[1]],caps:{accept_counted:true}}}:orig(fn,a))(P.w.SSMPDDb.client.rpc);
 P.w.SSMPDPeerHandover.poll();await tick(60);let pop=P.q('[data-hib-popup]');assert.ok(pop,'intermediate handover → «تسليم بانتظار استلامك»');assert.ok(!P.q('[data-peer-in]'),'not the old popup');
 assert.ok(!pop.querySelector('[data-hib-reject]'),'no «رفض» in the popup');assert.ok(pop.querySelector('[data-hib-count]'));assert.ok(!/5,400/.test(pop.textContent),'popup blind');pop.querySelector('[data-hib-later]').click();assert.ok(!P.q('[data-hib-popup]'),'لاحقًا closes');
 /* ---- 2. server not updated yet: «رفض» kept, no difference button ---- */
 P=page(false);const box2=P.d.getElementById('host');await P.w.SSMPDFinanceIntermediate.load(box2);await tick(40);card=P.q('[data-hib-card]');
 assert.equal(card.querySelectorAll('[data-hib-count]').length,0,'old server: no blind count');assert.match(card.textContent,/4,230/,'old server: amount shown as today');assert.equal(card.querySelectorAll('[data-hib-ok]').length,2);assert.equal(card.querySelectorAll('[data-hib-reject]').length,2,'today\'s «رفض» stays until then');
 card.querySelector('[data-hib-row="h2"] [data-hib-reject]').click();let rs=P.q('[data-hib-reject-sheet]');assert.ok(rs);rs.querySelector('.modal-close').click();assert.ok(!P.q('[data-hib-reject-sheet]'),'✕ closes');
 card.querySelector('[data-hib-row="h2"] [data-hib-reject]').click();rs=P.q('[data-hib-reject-sheet]');const rf=rs.querySelector('form');rf.elements.note.value='x';rf.dispatchEvent(new P.w.Event('submit',{cancelable:true}));assert.match(rs.textContent,/اكتب سبب الرفض/);
 rf.elements.note.value='المبلغ ناقص';rs.querySelector('[data-hib-reject-go]').click();await tick(40);assert.deepEqual(P.acc().pop(),['reject','h2',undefined,'المبلغ ناقص']);
 /* ---- 3. not the cashier → no card ---- */
 P=page(true);ST.me={cashier:false,approver:true};await P.w.SSMPDFinanceIntermediate.load(P.d.getElementById('host'));await tick(30);assert.ok(!P.q('[data-hib-card]'),'approvers see no receive card');assert.deepEqual(P.loaded,[]);
 console.log('handover-inbox-dom: ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
