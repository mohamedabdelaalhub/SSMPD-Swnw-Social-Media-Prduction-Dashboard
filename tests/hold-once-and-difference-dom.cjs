// ci:fast
// N-F04: «استلمت الكاش» pressed again before the window is drawn again takes the cash once (and a refused save unlocks it). N-F05: «تحصيل الفرق» reads the
// reception data again after the cash taken before the service became a receipt, and never asks for more than the difference. Invented data.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),sleep=ms=>new Promise(r=>setTimeout(r,ms)),R=f=>fs.readFileSync('assets/js/reception/'+f,'utf8');
(async()=>{
 const dom=new JSDOM('<body><div id="host"></div></body>',{runScripts:'outside-only',url:'https://x.test/'}),w=dom.window,d=w.document;let held=[],takes=[],gate=null,fail=false,due={due:400,held:0,held_by:[]};
 w.SSMPDToast={show(){}};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception']};
 w.SSMPDDb={client:{rpc:async(fn,a)=>{const p=a.p_payload;if(fn==='clinic_reception_holds'){
   if(a.p_action==='take'){takes.push(a.p_token);if(fail)return {error:{message:'الشبكة قطعت'}};held.push({id:'h'+held.length,amount:p.amount,status:'pending',holder_id:'me',holder_name:'أنا',created_at:'2027-01-01T08:00:00Z',visit_status:'open'});return {data:{ok:true}};}
   if(a.p_action==='list'){if(gate)await gate;return {data:{rows:held,mine:0,can_take:true,shift_id:'s1'}};}
   if(a.p_action==='convert')return {data:{converted:200,rest:0}};return {data:{live:true,take:true,mine:0}};}
  if(a.p_action==='visit_due')return {data:{visit_id:'v1',patient_id:'p1',patient_name:'مريض تجريبي',invoice_ids:['i1'],...due}};return {data:{rows:[]}};}}};
 const snap=x=>({workspace:{id:'ws',mode:'live'},visits:[{id:'v1',patient_id:'p1',status:'open'}],invoices:[{id:'i1',due:x}]});
 let opened=[];w.SSMPDReceptionModules={act:(a,id,c)=>{const v=c.data.invoices[0].due;opened.push(v);const m=d.createElement('div');m.className='rx-modal';m.innerHTML='<h3 id="rx-title"></h3><form><input name="amount" value="'+v+'"></form>';d.body.append(m);m.querySelector('input').addEventListener('input',()=>opened.push('typed '+m.querySelector('input').value));return true;}};w.SSMPDCollectVisit={pending:null};
 let now=snap(600);const ctx=()=>({host:d.getElementById('host'),workspace:'ws',data:now,lookup:()=>'مريض تجريبي',modal(){},load:async()=>{await sleep(20);now=snap(400);}});w.SSMPDReception={ctx};
 w.eval(R('reception-owed.js'));w.eval(R('reception-pre-service-holds.js'));const c=ctx();
 // the double press
 w.SSMPDPreServiceHolds.open('v1',{...c,load:async()=>{}});await sleep(20);let f=d.querySelector('[data-ph-take]');const press=()=>f.dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));
 f.elements.amount.value='200';fail=true;press();await sleep(20);assert.equal(f.querySelector('[data-ph-err]').textContent,'الشبكة قطعت');assert.equal(f.querySelector('[type=submit]').disabled,false,'a refused save can be sent again');
 fail=false;let open;gate=new Promise(r=>open=r);press();assert.equal(f.querySelector('[type=submit]').disabled,true);await sleep(20);press();await sleep(20);assert.equal(held.length,1,'the same cash is taken once');assert.equal(takes[0],takes[1],'the repeat of a refused save keeps its key');
 open();gate=null;await sleep(20);f=d.querySelector('[data-ph-take]');assert.equal(f.elements.amount.value,'');f.elements.amount.value='50';press();await sleep(20);assert.equal(held.length,2,'another amount after the window is drawn again');assert.notEqual(takes[2],takes[1]);
 d.querySelectorAll('[data-ph]').forEach(x=>x.remove());
 // the difference: the data in hand still says 600
 await w.SSMPDOwed.afterClose({c,workspace:'ws',visit_id:'v1'});await sleep(120);assert.deepEqual(opened,[400],'the data is read again first');d.querySelector('.rx-modal').remove();
 // cash that a colleague holds is counted, not asked for
 opened=[];due={due:250,held:150,held_by:[{holder_name:'زميلة',amount:150}]};await w.SSMPDOwed.afterClose({c,workspace:'ws',visit_id:'v1'});await sleep(120);assert.deepEqual(opened,[400,'typed 250']);
 console.log('PASS cash before the service is taken once, and «تحصيل الفرق» asks for the difference');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
