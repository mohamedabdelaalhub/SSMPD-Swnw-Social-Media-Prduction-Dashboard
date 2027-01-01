// ci:fast
// 20261213920000 (owner 2026-12-13): an EMPTY drawer ends its shift to Mariam's INTERMEDIATE treasury with 0 + a reason through the peer
// request (no money moves; Mariam confirms 0). A plain colleague is still refused; main zero path unchanged. Roles: reception (sender), Mariam (receiver).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{
const d=new JSDOM('<body></body>',{url:'https://x.test/',runScripts:'outside-only'}),w=d.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
const calls=[],tcalls=[],toasts=[];let incoming=[];
w.SSMPDToast={show:m=>toasts.push(m)};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};
w.SSMPDDb={financeTreasuryCommand:async(a,p,k)=>{tcalls.push([a,p,k]);return {shift_id:'s1',counted:0,expected:0,status:'submitted'};},client:{rpc:async(fn,a)=>{calls.push([a.p_action,JSON.parse(JSON.stringify(a.p_payload))]);
 if(a.p_action==='inbox')return {data:{incoming:incoming,outgoing:[]}};
 if(a.p_action==='options')return {data:{shift:{id:'s1',register:'خزينة منار',cash:0,available:0},colleagues:[{shift_id:'s2',name:'مازن',register:'خزينة مازن',intermediate:false},{shift_id:'sm',name:'مريم',register:'خزينة مريم',intermediate:true}],main:{shift_id:'m1',register_id:'R-main',register:'الخزينة الرئيسية',name:'محمود'}}};
 if(a.p_action==='request')return {data:{id:'h1',to_name:'مريم',amount:0,end_of_shift:true,status:'pending'}};
 if(a.p_action==='accept')return {data:{id:'h1',status:'accepted'}};
 return {data:null};}}};
w.eval(fs.readFileSync('assets/js/reception/peer-handover.js','utf8'));
const q=s=>w.document.querySelector(s),wait=async fn=>{for(let n=0;n<200;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('Wait failed')};
const st=()=>q('[data-peer-send] .peer-status').textContent,submit=f=>f.dispatchEvent(new w.Event('submit',{cancelable:true}));
await w.SSMPDPeerHandover.openSend({});await wait(()=>q('[data-peer-form]'));const f=q('[data-peer-form]');
// the intermediate register is labelled in the list
const opt=[...f.elements.to.options].find(o=>o.value==='sm');assert.match(opt.textContent,/الخزنة الوسيطة/);assert(opt.hasAttribute('data-peer-inter'));
assert(!/الخزنة الوسيطة/.test([...f.elements.to.options].find(o=>o.value==='s2').textContent));
f.querySelector('input[value=end]').checked=true;
// 1. plain colleague + 0 → hint hidden, refused, nothing sent
f.elements.to.value='s2';f.dispatchEvent(new w.Event('change'));assert.equal(f.querySelector('[data-peer-zero]').hidden,true);
f.elements.note.value='الدرج فاضي النهارده';submit(f);await wait(()=>/الخزينة الوسيطة/.test(st()));assert(!calls.some(c=>c[0]==='request'));
// 2. Mariam + 0 → hint shown, note label says required; no reason → refused
f.elements.to.value='sm';f.dispatchEvent(new w.Event('change'));assert.equal(f.querySelector('[data-peer-zero]').hidden,false);assert.match(f.querySelector('[data-peer-note-label]').textContent,/إجباري/);
f.elements.note.value='';submit(f);await wait(()=>/اكتب السبب/.test(st()));assert(!calls.some(c=>c[0]==='request'));
// 3. Mariam + 0 + reason → the peer request with end_shift and all-zero counts (NOT the main end_shift)
f.elements.note.value='مفيش تحصيل في الوردية';submit(f);await wait(()=>calls.some(c=>c[0]==='request'));
const r=calls.find(c=>c[0]==='request')[1];assert.equal(r.to_shift,'sm');assert.equal(r.end_shift,true);assert(Object.values(r.counts).every(v=>v===0));assert.match(r.note,/مفيش تحصيل/);
assert.equal(tcalls.length,0,'main end_shift not used');
await wait(()=>!q('[data-peer-send]'));assert.match(toasts.pop(),/بصفر.*مفيش فلوس بتتنقل/);
// 4. Mariam's side: the incoming card says the drawer is empty; ✕ closes; «استلمت» with 0 sends accept counted 0
w.SSMPDAuth.currentAdmin={id:'mariam',role:'reception'};incoming=[{id:'h1',from_name:'منار',amount:0,end_of_shift:true,note:'مفيش تحصيل في الوردية'}];
w.SSMPDPeerHandover.poll(true);await wait(()=>q('[data-peer-in]'));assert(q('[data-peer-in] [data-peer-in-zero]'),'zero note on the incoming card');
q('[data-peer-in] [data-peer-x]').click();assert(!q('[data-peer-in]'),'✕ closes');
w.SSMPDPeerHandover.poll(true);await wait(()=>q('[data-peer-in]'));const fi=q('[data-peer-in] form');fi.elements.counted.value='0';submit(fi);
await wait(()=>calls.some(c=>c[0]==='accept'));const ac=calls.find(c=>c[0]==='accept')[1];assert.equal(ac.id,'h1');assert.equal(ac.counted,0);
await wait(()=>!q('[data-peer-in]'));
assert.deepEqual(errors,[]);console.log('PASS intermediate zero handover (reception → Mariam): labelled option, refused to a plain colleague, reason required, peer request with 0, incoming zero note, ✕, accept counted 0');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
