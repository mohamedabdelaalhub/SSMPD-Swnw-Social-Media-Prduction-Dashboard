// ci:fast
// «سلّم كاش لزميل» — which «مريم»? (owner bug 2026-12-18, via main 10: two staff named Mariam; the end-of-shift cash went to the reception
// Mariam because the accountant Mariam's intermediate treasury had no open shift and was not in the list). A RECEPTION cashier:
//   (1) the intermediate treasury is FIRST and named «★ <register> (الخزنة الوسيطة) — <holder>»; colleagues show «<name> — <register>»;
//   (2) its holder with no open shift → «… لازم تفتح ورديتها الأول» line (public.clinic_finance_intermediate_holder, read-only);
//   (3) END of shift to a plain colleague asks «متأكد؟ دي مش الخزنة الوسيطة» first — «لأ، رجوع» sends nothing, «أيوه سلّم له» sends the
//       same 'request'; a part handover or the intermediate itself does not ask; changing the recipient drops the question. ✕ closes.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const MARIAM_R={shift_id:'s-rec',name:'مريم هشام هاشم',register:'خزنة استقبال 2'},MARIAM_A={shift_id:'s-acc',name:'Mariam Hisham',register:'خزنة مريم — الحسابات',intermediate:true};
async function boot(colleagues,holder){
 const d=new JSDOM('<body></body>',{url:'https://x.test/',runScripts:'outside-only'}),w=d.window;Object.defineProperty(w,'crypto',{value:webcrypto});
 const calls=[],toasts=[];w.SSMPDToast={show:m=>toasts.push(m)};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDMoney={format:(v,o)=>String(v)+' '+o.unit};
 w.SSMPDDb={client:{rpc:async(fn,a)=>{calls.push([fn,a.p_action,a.p_payload]);
  if(fn==='clinic_finance_intermediate_holder')return holder===undefined?{data:null,error:{message:'function does not exist'}}:{data:holder};
  if(a.p_action==='inbox')return {data:{incoming:[],outgoing:[]}};
  if(a.p_action==='options')return {data:{shift:{id:'s1',register:'خزنة زينة',cash:5710,available:5710},colleagues}};
  if(a.p_action==='request')return {data:{id:'h1',to_name:'x',amount:5710}};return {data:{}};}}};
 w.eval(fs.readFileSync('assets/js/reception/peer-handover.js','utf8'));
 const q=s=>w.document.querySelector(s),wait=async fn=>{for(let n=0;n<200;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('wait failed');};
 await w.SSMPDPeerHandover.openSend({});await wait(()=>q('[data-peer-form]')||q('[data-peer-send]'));return {w,q,wait,calls,toasts};
}
const sent=t=>t.calls.filter(c=>c[1]==='request');
(async()=>{
 // (1) + (3): both Mariams open
 {const t=await boot([MARIAM_R,MARIAM_A]),{q,w,wait}=t,f=q('[data-peer-form]'),o=[...f.elements.to.options].filter(x=>x.value);
  assert.equal(o[0].value,'s-acc','intermediate first');assert.equal(o[0].textContent,'★ خزنة مريم — الحسابات (الخزنة الوسيطة) — Mariam Hisham');
  assert.equal(o[1].textContent,'مريم هشام هاشم — خزنة استقبال 2','colleague with their register');assert.equal(q('[data-peer-inter-off]'),null,'no «open first» line when she is open');
  const end=()=>{f.querySelector('input[value=end]').checked=true;f.dispatchEvent(new w.Event('change'));f.elements.c100.value='57';f.elements.c10.value='1';f.dispatchEvent(new w.Event('input'));};
  f.elements.to.value='s-rec';f.dispatchEvent(new w.Event('change',{bubbles:true}));end();f.dispatchEvent(new w.Event('submit',{cancelable:true}));await wait(()=>q('[data-peer-confirm]'));
  assert.match(q('[data-peer-confirm]').textContent,/متأكد؟ دي مش الخزنة الوسيطة/);assert.match(q('[data-peer-confirm]').textContent,/مريم هشام هاشم/);assert.equal(sent(t).length,0,'nothing sent before the answer');
  q('[data-peer-confirm-no]').click();assert.equal(q('[data-peer-confirm]'),null);assert.equal(sent(t).length,0,'«لأ، رجوع» sends nothing');
  f.dispatchEvent(new w.Event('submit',{cancelable:true}));await wait(()=>q('[data-peer-confirm]'));
  f.elements.to.value='s-acc';f.elements.to.dispatchEvent(new w.Event('change',{bubbles:true}));assert.equal(q('[data-peer-confirm]'),null,'changing the recipient drops the question');
  f.dispatchEvent(new w.Event('submit',{cancelable:true}));await wait(()=>sent(t).length===1);assert.equal(sent(t)[0][2].to_shift,'s-acc','intermediate: no question');assert.equal(sent(t)[0][2].end_shift,true);}
 // (3) yes → same request to the colleague; a PART handover to a colleague does not ask
 {const t=await boot([MARIAM_R,MARIAM_A]),{q,w,wait}=t,f=q('[data-peer-form]');
  f.elements.to.value='s-rec';f.querySelector('input[value=end]').checked=true;f.dispatchEvent(new w.Event('change'));f.elements.c100.value='10';f.dispatchEvent(new w.Event('input'));
  f.dispatchEvent(new w.Event('submit',{cancelable:true}));await wait(()=>q('[data-peer-confirm]'));q('[data-peer-confirm-yes]').click();await wait(()=>sent(t).length===1);
  assert.equal(sent(t)[0][2].to_shift,'s-rec');assert.equal(sent(t)[0][2].end_shift,true);
  const t2=await boot([MARIAM_R,MARIAM_A]),f2=t2.q('[data-peer-form]');f2.elements.to.value='s-rec';f2.elements.amount.value='500';f2.dispatchEvent(new t2.w.Event('submit',{cancelable:true}));
  await t2.wait(()=>sent(t2).length===1);assert.equal(t2.q('[data-peer-confirm]'),null,'a part handover does not ask');}
 // (2) the accountant Mariam has no open shift → the line, not hidden silently; ✕ closes
 {const t=await boot([MARIAM_R],{register:'خزنة مريم — الحسابات',holder:'Mariam Hisham',open:false}),{q}=t;
  const l=q('[data-peer-inter-off]');assert(l,'«open first» line');assert.match(l.textContent,/«خزنة مريم — الحسابات» \(الخزنة الوسيطة — Mariam Hisham\)/);assert.match(l.textContent,/لازم تفتح ورديتها الأول/);
  assert.equal(t.calls.filter(c=>c[0]==='clinic_finance_intermediate_holder').length,1);q('[data-peer-x]').click();assert.equal(q('[data-peer-send]'),null,'✕ closes');}
 // an older server without the function: no line, the window still works
 {const t=await boot([MARIAM_R]);assert.equal(t.q('[data-peer-inter-off]'),null);assert(t.q('[data-peer-form]'));}
 console.log('PASS which Mariam (reception): intermediate first + named, colleagues with their register; «لازم تفتح ورديتها الأول» when she is closed; end of shift to a plain colleague asks first (رجوع sends nothing, أيوه sends the same request), part / intermediate do not; ✕');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
