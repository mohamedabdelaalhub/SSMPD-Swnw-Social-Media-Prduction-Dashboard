// ci:fast
// Staff request #4: with the blind count on, the server withholds `available` from clinic_finance_peer_handover('options'); the sender's
// handover screens must say so in words instead of «0 ج.م», and must not put an empty/zero max on the amount box.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{
const d=new JSDOM('<body></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=d.window,errors=[];
Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
let masked=true;
w.SSMPDToast={show:()=>{}};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};
w.SSMPDMoney={format:(v,o)=>Number(v).toLocaleString('en-US')+' '+(o&&o.unit||'')};
w.SSMPDDb={client:{rpc:async(fn,a)=>{
 if(fn!=='clinic_finance_peer_handover')return {data:null};
 if(a.p_action==='inbox')return {data:{incoming:[],outgoing:[]}};
 if(a.p_action==='options')return {data:{shift:Object.assign({id:'s1',register:'خزينة منار'},masked?{}:{available:1200}),colleagues:[{shift_id:'s2',name:'مازن',register:'خزينة 2'}],main:null,main_pending:null}};
 return {data:null};}}};
w.eval(fs.readFileSync('assets/js/reception/peer-handover.js','utf8'));
const q=s=>w.document.querySelector(s),wait=async(fn,what)=>{for(let n=0;n<400;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('Wait failed: '+what)};
// choice screen
w.SSMPDPeerHandover.openChoice();await wait(()=>q('[data-peer-choice]'),'choice');
let t=q('[data-peer-choice] p').textContent;
assert.match(t,/العدّ الأعمى/);assert.doesNotMatch(t,/\b0 ج\.م|NaN|undefined/);
q('[data-peer-choice] [data-peer-x]').click();assert(!q('[data-peer-choice]'),'✕ closes');
// send screen
w.SSMPDPeerHandover.openSend({only:'peer'});await wait(()=>q('[data-peer-send]'),'send');
t=q('[data-peer-send] p').textContent;assert.match(t,/العدّ الأعمى/);assert.doesNotMatch(t,/\b0 ج\.م|NaN|undefined/);
assert(!q('[data-peer-send] input[name=amount]').hasAttribute('max'),'no max when the amount is hidden');
q('[data-peer-send] [data-peer-x]').click();
// not masked → the number still shows with its max
masked=false;w.SSMPDPeerHandover.openSend({only:'peer'});await wait(()=>q('[data-peer-send]'),'send2');
assert.match(q('[data-peer-send]').textContent,/1,200/);assert.equal(q('[data-peer-send] input[name=amount]').getAttribute('max'),'1200');
assert.deepEqual(errors,[]);
console.log('PASS peer-handover: masked «available» shows a blind-count message, no «0», no max; unmasked unchanged.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1)});
