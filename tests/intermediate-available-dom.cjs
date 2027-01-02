// ci:fast
// P3 «المتاح للصرف» (owner «موافق» 2026-12-18, build plan P3, server Finance 6 #1569) on «الخزينة الوسيطة», live mode (no practice layer):
// Mariam (cashier) sees «المتاح للصرف» = shift.cash + in transit to her (count only, blind), from her, pending requests — never in_drawer;
// a reviewer also sees «في الخزينة الآن» and the incoming amount. «سلّم للرئيسية» opens the main-only handover with the P3 server.
// Refusal hints are shown in plain words. Old server: today's label and today's handover window.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');const tick=(ms=20)=>new Promise(r=>setTimeout(r,ms));
function page(st,rpcErr){const w=new JSDOM('<div id="host"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[],sends=[];
 w.SSMPDDb={client:{rpc:async(fn,a)=>{calls.push([fn,a]);if(fn==='clinic_finance_intermediate')return {data:st};if(rpcErr&&fn===rpcErr[0])return {error:rpcErr[1]};return {data:{}};}}};
 w.SSMPDToast={show(){}};w.SSMPDPeerHandover={openSend:o=>sends.push(o)};w.SSMPDFinanceControls={panel:()=>''};w.eval(fs.readFileSync('assets/js/finance/finance-charge-month.js','utf8'));w.eval(fs.readFileSync('assets/js/finance/finance-intermediate.js','utf8'));
 return {w,d,calls,sends,q:s=>d.querySelector(s)};}
const base={register:{name:'خزينة مريم',cashier:'مريم'},me:{cashier:true,approver:false},alert_amount:3000,week:{},receipts:[],payouts:[],deposits:[],reminders:[]};
(async()=>{
 // Mariam, P3 server
 let st={...base,shift:{id:'S',mine:true,cash:6200,pending_payouts:2500,in_transit_out:1300,incoming_count:2,opened_at:'2026-12-18T08:00:00Z'}};
 let P=page(st);await P.w.SSMPDFinanceIntermediate.load(P.d.getElementById('host'));
 assert.match(P.q('.int-hk .hk-l').textContent,/المتاح للصرف/);assert.equal(P.q('.int-hk .hk-n b').textContent,'6,200');
 const av=P.q('[data-int-avail]');assert.ok(av,'three lines');assert.match(P.q('[data-int-av-in]').textContent,/2 تسليمات/);assert.ok(!/ج\.م/.test(P.q('[data-int-av-in]').textContent),'blind: no incoming amount for Mariam');
 assert.match(P.q('[data-int-av-out]').textContent,/1,300/);assert.match(P.q('[data-int-av-pend]').textContent,/2,500/);assert.ok(!/في الخزينة الآن/.test(av.textContent),'no in_drawer for Mariam');
 P.q('[data-int-main]').click();assert.equal(JSON.stringify(P.sends.pop()),'{"only":"main"}','«سلّم للرئيسية» → main only');
 // refusal hint, in the expense window; ✕ closes
 P=page(st,['clinic_finance_request',{message:'x',hint:'pending_payouts'}]);await P.w.SSMPDFinanceIntermediate.load(P.d.getElementById('host'));
 P.q('[data-int-elec]').click();let m=P.q('.int-modal');assert.match(m.textContent,/المتاح للصرف من خزينتك/);const f=m.querySelector('form');f.elements.amount.value='100';f.elements.reason.value='كارت الكهرباء';f.elements.evidence.value='12';await tick();m.querySelector('[data-chm-q=for] button[data-m]').click();
 f.dispatchEvent(new P.w.Event('submit',{cancelable:true}));await tick(30);assert.match(m.querySelector('.int-err').textContent,/اعتمد أو ارفض الطلبات المنتظرة أولًا/);
 m.querySelector('.modal-close').click();assert.ok(!P.q('.int-modal'),'✕ closes');
 // reviewer sees in_drawer + incoming amount
 st={...base,me:{cashier:false,approver:true},shift:{id:'S',mine:false,cash:0,pending_payouts:2500,in_transit_out:0,incoming_count:1,incoming_amount:900,in_drawer:2100,available:-400,opened_at:'2026-12-18T08:00:00Z'}};
 P=page(st);await P.w.SSMPDFinanceIntermediate.load(P.d.getElementById('host'));
 assert.match(P.q('[data-int-avail]').textContent,/في الخزينة الآن\s*2,100/);assert.match(P.q('[data-int-av-in]').textContent,/1 تسليم · 900/);assert.equal(P.q('.int-hk .hk-n b').textContent,'0','floored at 0');
 // old server: today's label + today's handover window
 st={...base,shift:{id:'S',mine:true,cash:6200,opened_at:'2026-12-18T08:00:00Z'}};P=page(st);await P.w.SSMPDFinanceIntermediate.load(P.d.getElementById('host'));
 assert.match(P.q('.int-hk .hk-l').textContent,/في الخزينة دلوقتي/);assert.ok(!P.q('[data-int-avail]'));P.q('[data-int-main]').click();assert.equal(P.sends.pop(),undefined,'old server: same window as today');
 console.log('intermediate-available-dom: ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
