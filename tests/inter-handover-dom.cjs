// ci:fast
// «سلّم للخزينة الوسيطة» (owner 2026-12-19): every reception drawer, zero included, is handed to the INTERMEDIATE drawer — the first, primary
// button of «تسليم». Rule 9 (reception role, clinic_finance_peer_handover 'request'), rule 10 (✕). Sample data only.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const wait=(ms=20)=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 const dom=new JSDOM('<body></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,d=w.document,errors=[],reqs=[],toasts=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDToast={show:t=>toasts.push(t)};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDMoney={format:(v,o)=>Number(v).toLocaleString('en-US')+' '+(o&&o.unit||'')};
 let cfg={};
 w.SSMPDDb={client:{rpc:async(fn,a)=>{
  if(fn==='clinic_finance_intermediate_holder')return {data:cfg.holder||null};
  if(a.p_action==='inbox')return {data:{incoming:[],outgoing:[]}};
  if(a.p_action==='options')return {data:{shift:Object.assign({id:'s1',register:'خزينة منار',available:0},cfg.shift||{}),colleagues:cfg.cols,intermediate:cfg.intermediate||undefined,main:{shift_id:'m1',register_id:'R-main',register:'الخزينة الرئيسية',name:'محمود'},main_pending:null}};
  if(a.p_action==='request'){reqs.push(JSON.parse(JSON.stringify(a.p_payload)));return {data:{id:'h1',to_name:'مريم',amount:0}};}
  return {data:null};}}};
 w.eval(fs.readFileSync('assets/js/reception/peer-handover.js','utf8'));
 const q=s=>d.querySelector(s),open=async()=>{d.body.innerHTML='';w.SSMPDPeerHandover.openChoice();await wait(60);};
 const INTER={shift_id:'s9',name:'مريم',register:'الخزنة الوسيطة',intermediate:true},PEER={shift_id:'s2',name:'مازن',register:'خزينة 2'};
 // 1) an intermediate shift is open → first + primary; main secondary; peer unchanged
 cfg={cols:[PEER,INTER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:true}};await open();
 const btns=[...q('[data-peer-choice] .peer-choice').querySelectorAll('button')];
 assert.equal(btns[0].getAttribute('data-peer-choice-inter')!==null,true,'the intermediate button is first');assert.match(btns[0].textContent,/^سلّم للخزينة الوسيطة — مريم$/);assert(btns[0].classList.contains('btn-primary')&&!btns[0].disabled);
 const main=q('[data-peer-choice-main]');assert(!main.classList.contains('btn-primary')&&!main.disabled,'main stays, as a secondary button');assert.equal(q('[data-peer-choice-peer]').textContent,'تسليم التحصيل لزميل');assert(!q('[data-peer-choice-peer]').disabled);
 // ✕ closes (rule 10)
 q('[data-peer-choice] [data-peer-x]').click();assert(!q('[data-peer-choice]'),'✕ closes the choice');
 // 2) zero end to the intermediate: the reason is prefilled, no denomination forced, request sent
 await open();q('[data-peer-choice-inter]').click();await wait(80);
 assert(q('[data-peer-send]'),'the send window opens');assert.match(q('[data-peer-send] h2').textContent,/تسليم للخزينة الوسيطة/);
 const f=q('[data-peer-form]');assert.equal(f.elements.to.value,'s9','the intermediate is preselected');assert.equal(f.elements.to.options.length,2,'only the intermediate (and the empty prompt) in the list');
 const endR=f.querySelector('input[name=mode][value=end]');endR.checked=true;endR.dispatchEvent(new w.Event('change',{bubbles:true}));
 assert.equal(f.elements.note.value,'لا يوجد تحصيل اليوم','reason prefilled');assert.match(q('[data-peer-note-label]').textContent,/تلقائيًا/);
 f.dispatchEvent(new w.Event('submit',{cancelable:true}));await wait(60);
 assert.equal(reqs.length,1,'one request');assert.equal(reqs[0].to_shift,'s9');assert.equal(reqs[0].end_shift,true);assert.equal(reqs[0].note,'لا يوجد تحصيل اليوم');assert(Object.values(reqs[0].counts).every(v=>v===0),'all denominations 0');
 // 3) no intermediate shift open → disabled + the line; main is the primary fallback
 cfg={cols:[PEER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:false}};await open();
 assert(q('[data-peer-choice-inter]').disabled);assert.match(q('[data-peer-choice-inter-why]').textContent,/الخزينة الوسيطة غير متاحة الآن — مريم لم تفتح ورديتها أو أنهتها — سلّم للخزينة الرئيسية\./);assert.match(q('[data-peer-choice-inter-why]').textContent,/مريم/);
 assert(q('[data-peer-choice-main]').classList.contains('btn-primary'),'main is the primary fallback');
 // 3b) the server tells when her shift ended (future field last_ended_at) → «أنهت ورديتها اليوم الساعة HH:MM»; null → never opened
 cfg={cols:[PEER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:false,last_ended_at:new Date().toISOString()}};await open();
 assert.match(q('[data-peer-choice-inter-why]').textContent,/الخزينة الوسيطة أُنهيت ورديتها اليوم — \d\d:\d\d \(بتوقيت القاهرة\) — سلّم للخزينة الرئيسية\./);assert(q('[data-peer-choice-inter]').disabled);
 cfg={cols:[PEER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:false,last_ended_at:null}};await open();assert.match(q('[data-peer-choice-inter-why]').textContent,/الخزينة الوسيطة لم تُفتح بعد — سلّم للخزينة الرئيسية\./);
 // 3c) server 20261219 (PR #1630): options.intermediate.always_target → enabled even with no open shift; request goes with to_register, end of shift only
 cfg={cols:[PEER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:false,last_ended_at:null},intermediate:{register_id:'RI',register:'الخزنة الوسيطة',holder:'مريم',open:false,shift_id:null,always_target:true}};await open();
 assert(!q('[data-peer-choice-inter]').disabled,'always_target → enabled');assert.match(q('[data-peer-choice-inter]').textContent,/سلّم للخزينة الوسيطة — مريم/);assert.match(q('[data-peer-choice-inter-why]').textContent,/ورديتها مغلقة الآن/);
 reqs.length=0;q('[data-peer-choice-inter]').click();await wait(80);let f2=q('[data-peer-form]');assert.equal(f2.elements.to.value,'inter');assert(f2.querySelector('input[name=mode][value=part]').disabled,'partial hand-over is not offered to a closed shift');assert(f2.querySelector('input[name=mode][value=end]').checked);
 f2.dispatchEvent(new w.Event('input',{bubbles:true}));assert.equal(f2.elements.note.value,'لا يوجد تحصيل اليوم');
 f2.dispatchEvent(new w.Event('submit',{cancelable:true}));await wait(60);assert.equal(reqs.length,1);assert.equal(reqs[0].to_register,'RI');assert.equal('to_shift' in reqs[0],false);assert.equal(reqs[0].end_shift,true);
 // self:true → the holder herself: no intermediate button
 cfg={cols:[PEER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:true},intermediate:{register_id:'RI',register:'الخزنة الوسيطة',holder:'مريم',open:true,self:true,always_target:true}};await open();assert(!q('[data-peer-choice-inter]'));
 // 4) the intermediate holder herself keeps today's layout (main first, no intermediate button)
 cfg={shift:{register:'الخزنة الوسيطة'},cols:[PEER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:true}};await open();
 assert(!q('[data-peer-choice-inter]'),'no intermediate button for its own holder');assert.equal(q('.peer-choice button').getAttribute('data-peer-choice-main')!==null,true,'main first');assert(q('[data-peer-choice-main]').classList.contains('btn-primary'));
 // 5) an older server without the holder RPC and no intermediate colleague → unchanged layout
 cfg={cols:[PEER],holder:null};await open();assert(!q('[data-peer-choice-inter]'));assert(q('[data-peer-choice-main]').classList.contains('btn-primary'));
 assert.deepEqual(errors,[]);console.log('PASS «سلّم للخزينة الوسيطة»: first + primary, main secondary, zero end sends the prefilled reason, disabled with the reason when closed, holder keeps main first, ✕ closes.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
