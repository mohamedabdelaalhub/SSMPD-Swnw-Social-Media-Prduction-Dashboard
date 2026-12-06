// ci:fast
// «عهدة درج الاستقبال» (mig 20261206350000) — rules 9/10 with the real role data (live workspace):
//  reception cashier: the card, «صرف» shows the SOURCE before confirming (shift cash first, the float only when the shift cannot pay),
//    the float path calls clinic_finance_drawer_float('spend') with a token, the shift path calls clinic_finance_shift_expense('spend');
//    «سلّم العهدة» counts by denomination + receiver → 'count'; «استلمت العهدة» → 'receive'; «طلب تعويض» → 'refill_request'.
//  financial manager: refill approve + spend review; accountant: refill approve only (no review buttons); the requester never approves.
//  Every window has ✕.
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]})),fs=require('fs'),assert=require('node:assert/strict');
const R=f=>fs.readFileSync(f,'utf8');const tick=(ms=20)=>new Promise(r=>setTimeout(r,ms));
const items=[{key:'electricity',label:'شحن كارت الكهرباء',account:'5219'},{key:'tips',label:'إكراميات',account:'5216',no_receipt:true}];
const status=(o={})=>Object.assign({float:{id:'F',name:'عهدة درج الاستقبال',target:1000,max:300,holder_id:'Z',holder_name:'زينة'},balance:800,spent:200,pending_refill:null,
 shift:{shift_id:'SZ',register:'خزينة زينة',cash:50,allowance:500,max:300,spent:0},items,incoming:null,outgoing:null,receivers:[{id:'M',name:'منار'}],
 moves:[{id:'m1',kind:'spend',item_label:'شحن كارت الكهرباء',amount:200,post_review:'pending',created_name:'زينة',created_at:'2026-12-06T10:00:00Z'}],can_spend:true,can_count:true,can_request_refill:true},o);

function env(st){const w=new JSDOM('<div id="host"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[];
 w.crypto={randomUUID:()=>'11111111-2222-4333-8444-555555555555'};
 w.SSMPDDb={client:{rpc:(fn,a)=>{calls.push([fn,a]);let data=null;
   if(fn==='clinic_finance_drawer_float'&&a.p_action==='status')data=st;
   else if(fn==='clinic_finance_drawer_float'&&a.p_action==='spend')data={id:'x',amount:a.p.amount,balance:600};
   else if(fn==='clinic_finance_drawer_float'&&a.p_action==='count')data={id:'c',counted:800,expected:800,difference:0};
   else if(fn==='clinic_finance_drawer_float')data={id:'r',amount:200,status:'ok'};
   else if(fn==='clinic_finance_shift_expense')data={id:'s',amount:a.p.amount};
   return Promise.resolve({data});},
  storage:{from:()=>({upload:async p=>({data:{path:p}})})},auth:{getUser:async()=>({data:{user:{id:'UID'}}})}}};
 w.SSMPDToast={show(){}};w.prompt=()=>'سبب واضح';w.confirm=()=>true;
 // the reception modal contract (reception-workspace.js): ✕ close, save(values,key) then onSaved
 const ctx={host:d.getElementById('host'),data:{workspace:{mode:'live'}},
  field:(n,l,t,v,attrs)=>'<label>'+l+'<input name="'+n+'" type="'+t+'" value="'+(v||'')+'" '+(attrs||'')+'></label>',
  modal:(title,body,save,onSaved)=>{const root=d.createElement('div');root.className='modal-backdrop rx-modal';
   root.innerHTML='<section class="modal"><header><h3>'+title+'</h3><button type="button" class="modal-close" data-close>✕</button></header><form class="rx-form">'+body+'<p data-err></p><button type="submit">حفظ</button></form></section>';
   d.body.appendChild(root);root.querySelector('[data-close]').onclick=()=>root.remove();const f=root.querySelector('form');
   f.onsubmit=async e=>{e&&e.preventDefault&&e.preventDefault();const v={};[...f.elements].forEach(x=>{if(!x.name||x.disabled)return;if(x.type==='radio'&&!x.checked)return;v[x.name]=x.type==='file'?(x._file||null):x.value;});
    try{const r=await save(v,'99999999-8888-4777-8666-555555555555');root.remove();if(onSaved)await onSaved(r);}catch(er){f.querySelector('[data-err]').textContent=er.message;}};return root;}};
 w.SSMPDShiftExpenses={decorate(){}};
 w.eval(R('assets/js/reception/reception-drawer-float.js'));return {w,d,calls,ctx};}

(async()=>{
 // ---- reception cashier
 let {w,d,calls,ctx}=env(status());
 w.SSMPDShiftExpenses.decorate(ctx,'operations');await tick();
 const card=d.querySelector('[data-rdf]');assert.ok(card,'float card shown to the cashier');
 assert.match(card.textContent,/800/);assert.match(card.textContent,/200/);assert.match(card.textContent,/1,000/);
 assert.match(card.textContent,/مش جزء من تحصيل ورديتك/,'the card says the float is separate from the shift cash');
 // source rule
 const F=w.SSMPDDrawerFloat;
 assert.equal(F.source(status(),30).k,'shift','30 with 50 in the shift → shift');
 assert.equal(F.source(status(),200).k,'float','200 with 50 in the shift → float');
 assert.equal(F.source(status(),400).k,'','400 > float max → refused');
 assert.equal(F.source(status({balance:100}),200).k,'','float balance too low → refused');
 // «صرف» → float path
 card.querySelector('[data-rdf-spend]').click();let m=d.querySelector('.rx-modal');assert.ok(m&&m.querySelector('[data-close]'),'spend window has ✕');
 let f=m.querySelector('form');f.querySelector('input[name=item][value=electricity]').checked=true;f.elements.amount.value='200';f.elements.reason.value='كارت الدور الأول';
 f.dispatchEvent(new w.Event('input'));assert.match(f.querySelector('[data-rdf-source]').textContent,/العهدة/,'source shown before confirming: float');
 f.querySelector('input[name=receipt]')._file={size:10,name:'r.jpg',type:'image/jpeg'};
 await f.onsubmit();await tick();
 let sp=calls.find(c=>c[0]==='clinic_finance_drawer_float'&&c[1].p_action==='spend');assert.ok(sp,'float spend called');
 assert.equal(sp[1].p.amount,200);assert.equal(sp[1].p_token,'99999999-8888-4777-8666-555555555555');assert.match(sp[1].p.receipt_path,/^UID\/float-/);
 // «صرف» → shift path
 ({w,d,calls,ctx}=env(status()));w.SSMPDShiftExpenses.decorate(ctx,'operations');await tick();
 d.querySelector('[data-rdf-spend]').click();f=d.querySelector('.rx-modal form');f.querySelector('input[name=item][value=electricity]').checked=true;f.elements.amount.value='30';f.elements.reason.value='كارت';
 f.dispatchEvent(new w.Event('input'));assert.match(f.querySelector('[data-rdf-source]').textContent,/تحصيل ورديتك/,'source shown before confirming: shift');
 f.querySelector('input[name=receipt]')._file={size:10,name:'r.jpg'};await f.onsubmit();await tick();
 sp=calls.find(c=>c[0]==='clinic_finance_shift_expense');assert.ok(sp&&sp[1].p_action==='spend'&&sp[1].p.shift_id==='SZ'&&sp[1].p.amount===30,'shift expense path called');
 assert.ok(!calls.some(c=>c[0]==='clinic_finance_drawer_float'&&c[1].p_action==='spend'),'float not used when the shift can pay');
 // «سلّم العهدة»
 ({w,d,calls,ctx}=env(status()));w.SSMPDShiftExpenses.decorate(ctx,'operations');await tick();
 d.querySelector('[data-rdf-count]').click();m=d.querySelector('.rx-modal');assert.ok(m.querySelector('[data-close]'),'handover window has ✕');f=m.querySelector('form');
 f.elements.d200.value='4';f.dispatchEvent(new w.Event('input'));assert.match(f.querySelector('[data-rdf-total]').textContent,/مطابق/,'live total matches 800');
 f.elements.receiver.value='M';await f.onsubmit();await tick();
 const ct=calls.find(c=>c[1]&&c[1].p_action==='count');assert.ok(ct,'count called');assert.equal(ct[1].p.counts['200'],4);assert.equal(ct[1].p.receiver_id,'M');
 // «طلب تعويض»
 ({w,d,calls,ctx}=env(status({shift:{shift_id:'SZ',register:'خزينة زينة',cash:600,allowance:500,max:300,spent:0}})));w.SSMPDShiftExpenses.decorate(ctx,'operations');await tick();
 d.querySelector('[data-rdf-refill]').click();m=d.querySelector('.rx-modal');assert.ok(m.querySelector('[data-close]'),'refill window has ✕');await m.querySelector('form').onsubmit();await tick();
 const rq=calls.find(c=>c[1]&&c[1].p_action==='refill_request');assert.ok(rq&&rq[1].p.source==='shift'&&rq[1].p.shift_id==='SZ','refill request from own shift');
 // receiver: «استلمت العهدة»
 ({w,d,calls,ctx}=env(status({incoming:{id:'C1',created_name:'زينة',amount:800,expected:800},shift:null,can_spend:false,can_count:false})));w.SSMPDShiftExpenses.decorate(ctx,'operations');await tick();
 const rb=d.querySelector('[data-rdf-receive]');assert.ok(rb,'receiver sees «استلمت العهدة»');rb.click();await tick();
 assert.ok(calls.some(c=>c[1]&&c[1].p_action==='receive'&&c[1].p.id==='C1'),'receive called');

 // ---- accounting tab
 const fin=(role,me,pendBy)=>{const w=new JSDOM('<div id="b"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[];
  w.crypto={randomUUID:()=>'11111111-2222-4333-8444-555555555555'};w.confirm=()=>true;w.prompt=()=>'سبب واضح';w.SSMPDToast={show(){}};w.URL.createObjectURL=()=>'blob:x';w.HTMLAnchorElement.prototype.click=function(){};
  const data={float:{target:1000,max:300,holder_name:'زينة'},balance:800,spent:200,from:'2026-12-01',to:'2026-12-06',me,can_review:role==='fm',can_approve:true,can_setup:false,
   moves:[{id:'R1',kind:'refill',status:'pending',amount:200,source:'shift',source_register:'خزينة زينة',created_by:pendBy,created_name:'x',created_at:'2026-12-06T10:00:00Z'},
          {id:'S1',kind:'spend',post_review:'pending',amount:200,item_label:'كهرباء',reason:'كارت',created_by:'Z',created_name:'زينة',created_at:'2026-12-06T09:00:00Z',receipt_path:'UID/x.jpg'}],
   shifts:[{id:'SZ',register:'خزينة زينة',cashier:'زينة',cash:600}],accounts:[{code:'1112',name:'البنك'}]};
  w.SSMPDDb={client:{rpc:(fn,a)=>{calls.push([fn,a]);return Promise.resolve({data:a.p_action==='finance'?data:{ok:true}});}}};
  w.SSMPDFinanceControls={panel:t=>'other',act(){},due(){},ledger(){}};w.eval(R('assets/js/finance/finance-drawer-float.js'));return {w,d,calls};};
 for(const [role,me] of [['fm','FM'],['acc','ACC']]){
  const {w,d,calls}=fin(role,me,'Z');d.getElementById('b').innerHTML=w.SSMPDFinanceControls.panel('drawer-float',{});await tick(60);
  const B=d.getElementById('b');assert.ok(B.querySelector('[data-dfl-ready]'),role+': tab renders');
  assert.ok(B.querySelector('[data-dfl-approve]'),role+': «اعتماد التعويض» shown');
  assert.equal(!!B.querySelector('[data-dfl-ok]'),role==='fm',role+': spend review '+(role==='fm'?'shown':'hidden'));
  B.querySelector('[data-dfl-approve]').click();await tick();
  assert.ok(calls.some(c=>c[1].p_action==='refill_decide'&&c[1].p.id==='R1'&&c[1].p.approve===true),role+': approve calls refill_decide');
  if(role==='fm'){const {w:w2,d:d2,calls:c2}=fin('fm','FM','Z');d2.getElementById('b').innerHTML=w2.SSMPDFinanceControls.panel('drawer-float',{});await tick(60);
   d2.querySelector('[data-dfl-ok]').click();await tick();assert.ok(c2.some(c=>c[1].p_action==='review'&&c[1].p.decision==='ok'),'FM review calls review');
   const text=w2.SSMPDFinanceDrawerFloat.csv(w2.SSMPDFinanceDrawerFloat&&{moves:[{kind:'spend',amount:200,item_label:'كهرباء',reason:'x',created_name:'زينة',created_at:'2026-12-06T09:00:00Z',post_review:'ok'}],from:'a',to:'b'});
   assert.match(text,/كهرباء/);assert.match(text,/-200/);}
 }
 // the requester never approves
 {const {w,d}=fin('acc','ACC','ACC');d.getElementById('b').innerHTML=w.SSMPDFinanceControls.panel('drawer-float',{});await tick(60);
  assert.ok(!d.querySelector('[data-dfl-approve]'),'requester sees no approve');}
 // «طلب تعويض» from the accounting tab (no pending refill): window with ✕, source + shift posted
 {const {w,d,calls}=fin('fm','FM','Z');const S=w.SSMPDFinanceDrawerFloat;const B=d.getElementById('b');
  const s={float:{target:1000,max:300},balance:800,spent:200,me:'FM',can_review:true,can_approve:true,moves:[],shifts:[{id:'SZ',register:'خزينة زينة',cashier:'زينة',cash:600}],accounts:[{code:'1112',name:'البنك'}],from:'a',to:'b'};
  B.innerHTML=S.html(s);assert.ok(B.querySelector('[data-dfl-refill]'),'«طلب تعويض» shown when nothing is pending');
  w.SSMPDDb.client.rpc=(fn,a)=>{calls.push([fn,a]);return Promise.resolve({data:a.p_action==='finance'?s:{id:'R',amount:200}});};
  await S.load(B);B.querySelector('[data-dfl-refill]').click();const m=d.querySelector('.dfl-modal');assert.ok(m&&m.querySelector('[data-dfl-close]'),'refill window has ✕');
  const f=m.querySelector('form');f.elements.shift_id.value='SZ';f.onsubmit({preventDefault(){}});await tick(30);
  assert.ok(calls.some(c=>c[1].p_action==='refill_request'&&c[1].p.source==='shift'&&c[1].p.shift_id==='SZ'&&c[1].p_token),'refill_request posted with source + token');}
 console.log('PASS drawer float: cashier card + source shown + float/shift paths + handover + receive + refill; FM/accountant approve, FM-only review, requester blocked.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
