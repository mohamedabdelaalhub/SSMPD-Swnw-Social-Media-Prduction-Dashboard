// ci:fast
// BLIND RECEIPT (owner decision, Finance 5 #1564): the receiver's inbox rows carry no amount and caps.blind_receipt — «فلان عايز
// يسلّمك — اعدّ اللي وصلك», the counted amount (required) + an optional note, «استلمت» sends accept {id, counted[, note]}, the answer
// says only «اتسجّل», no «رفض» (P6), «بعدين» and ✕ close; an older server (amount present, no caps) keeps the old dialog with
// the amount and «رفض». A RECEPTION receiver, every button clicked. Sample data only.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const tick=ms=>new Promise(r=>setTimeout(r,ms||30));
function boot(inbox){
 const dom=new JSDOM('<!doctype html><html dir="rtl"><body></body></html>',{url:'https://x.test/',runScripts:'outside-only'}),w=dom.window,calls=[],toasts=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.SSMPDToast={show:m=>toasts.push(m)};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDMoney={format:(v,o)=>Number(v).toFixed(2)+' '+o.unit};
 w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n!=='clinic_finance_peer_handover')return {data:[],error:null};
  if(a.p_action==='inbox')return {data:inbox,error:null};if(a.p_action==='accept')return {data:{id:a.p_payload.id,status:'accepted'},error:null};return {data:{},error:null};}}};
 w.eval(fs.readFileSync('assets/js/reception/peer-handover.js','utf8'));return {w,d:w.document,calls,toasts};
}
(async()=>{
 // blind
 {const t=boot({caps:{accept_counted:true,blind_receipt:true},incoming:[{id:'h1',from_name:'زينة',end_of_shift:true}],outgoing:[]});const q=s=>t.d.querySelector(s);
  t.w.SSMPDPeerHandover.poll();await tick(60);const box=q('[data-peer-in]');assert(box,'receipt window');
  assert.match(box.textContent,/زينة عايز يسلّمك \(نهاية ورديته\) — اعدّ اللي وصلك/);assert.doesNotMatch(box.textContent,/ج\.م|\d+\.\d{2}/,'no amount anywhere');
  assert.equal(q('[data-peer-reject]'),null,'no «رفض» (P6)');assert.match(box.textContent,/ملاحظة \(اختياري\)/);
  const f=box.querySelector('form');f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();assert.match(box.querySelector('.peer-status').textContent,/اكتب المبلغ اللي عدّيته/);
  assert.equal(t.calls.filter(c=>c[1].p_action==='accept').length,0,'nothing sent without a count');
  f.elements.counted.value='5700';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick(60);
  const acc=t.calls.find(c=>c[1].p_action==='accept');assert.deepEqual(acc[1].p_payload,{id:'h1',counted:5700},'accept {id, counted} — note optional');
  assert.equal(q('[data-peer-in]'),null);assert.deepEqual(t.toasts,['اتسجّل'],'only «اتسجّل», no amount / difference');}
 // blind: «بعدين» and ✕; note sent when written
 {const t=boot({caps:{blind_receipt:true},incoming:[{id:'h2',from_name:'مازن'}],outgoing:[]});const q=s=>t.d.querySelector(s);
  t.w.SSMPDPeerHandover.poll();await tick(60);q('[data-peer-later]').click();assert.equal(q('[data-peer-in]'),null,'«بعدين» closes');
  t.w.SSMPDPeerHandover.poll();await tick(60);assert.equal(q('[data-peer-in]'),null,'snoozed');
  const t2=boot({caps:{blind_receipt:true},incoming:[{id:'h3',from_name:'مازن'}],outgoing:[]});t2.w.SSMPDPeerHandover.poll();await tick(60);
  t2.d.querySelector('[data-peer-x]').click();assert.equal(t2.d.querySelector('[data-peer-in]'),null,'✕ closes');
  const t3=boot({caps:{blind_receipt:true},incoming:[{id:'h4',from_name:'مازن'}],outgoing:[]});t3.w.SSMPDPeerHandover.poll();await tick(60);
  const f=t3.d.querySelector('[data-peer-in] form');f.elements.counted.value='0';f.elements.note.value='الدرج فاضي';f.dispatchEvent(new t3.w.Event('submit',{cancelable:true}));await tick(60);
  assert.deepEqual(t3.calls.find(c=>c[1].p_action==='accept')[1].p_payload,{id:'h4',counted:0,note:'الدرج فاضي'},'0 counted + note');}
 // older server: amount + «رفض» unchanged
 {const t=boot({incoming:[{id:'h9',from_name:'دينا',amount:700}],outgoing:[]});t.w.SSMPDPeerHandover.poll();await tick(60);
  const box=t.d.querySelector('[data-peer-in]');assert.match(box.textContent,/700\.00 ج\.م/,'old dialog shows the amount');assert(t.d.querySelector('[data-peer-reject]'),'old dialog keeps «رفض»');assert.equal(t.d.querySelector('[data-peer-in-blind]'),null);}
 console.log('PASS blind receipt (reception receiver): no amount, «اعدّ اللي وصلك», counted required, note optional, accept {id, counted[, note]}, «اتسجّل» only, no «رفض», «بعدين» / ✕ close; older server keeps the old dialog');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
