// ci:fast
// 20261213930000 (owner 2026-12-13 «وردية مريم مفتوحة»): on an INTERMEDIATE register (status.open_limits) the «مصروفات الوردية» card
// says «مفتوح — في حدود نقدية الوردية», the spend form's only limit is the shift cash (no per-spend max, no allowance) and the card shows
// even when both limits are 0. A collection drawer is unchanged. Role: reception (Mariam).
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');
(async()=>{
 const run=async status=>{const dom=new JSDOM('<!doctype html><body><div id="host"><div class="rx-actions"></div></div></body>',{runScripts:'outside-only'});
  const w=dom.window,d=w.document,calls=[],tick=()=>new Promise(r=>setTimeout(r,5));let saveFn=null;
  w.SSMPDToast={show:()=>{}};
  w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push(JSON.parse(JSON.stringify(a)));return {data:a.p_action==='status'?status:{id:'q1',amount:a.p.amount,left:null}};},
   auth:{getUser:async()=>({data:{user:{id:'uid-m'}}})},storage:{from:()=>({upload:async p=>({data:{path:p}})})}}};
  w.eval(fs.readFileSync('assets/js/reception/reception-shift-expenses.js','utf8'));
  const ctx={host:d.getElementById('host'),data:{workspace:{mode:'live'}},field:(n,t,type,v,extra)=>'<label>'+t+'<input name="'+n+'" type="'+(type||'text')+'" '+(extra||'')+'></label>',
   modal:(t,body,save)=>{const r=d.createElement('div');r.className='rx-modal';r.innerHTML='<h3>'+t+'</h3><form class="rx-form">'+body+'</form>';d.body.appendChild(r);saveFn=save;return r;}};
  w.SSMPDShiftExpenses.decorate(ctx,'operations');await tick();return {w,d,calls,card:d.querySelector('[data-rse]'),save:()=>saveFn};};
 const items=[{key:'cleaning',label:'مناديل ومستلزمات نظافة'}];
 // Mariam: limits 0 / 0 but open → card shown, open wording, max = cash
 let x=await run({open:true,open_limits:true,shift_id:'shm',register:'خزينة مريم',allowance:0,max:0,spent:3100,cash:7400,items,expenses:[]});
 assert.ok(x.card,'card shown on the intermediate register even with limits 0');assert.ok(x.card.querySelector('[data-rse-open]'));assert.match(x.card.textContent,/مفتوح — في حدود نقدية الوردية/);
 assert.equal(x.card.getAttribute('data-rht-left'),'7400');assert.ok(!x.card.querySelector('[data-rse-spend]').disabled);
 x.card.querySelector('[data-rse-spend]').click();const m=x.d.querySelector('.rx-modal');assert.ok(m.querySelector('[data-rse-open]'));assert.match(m.textContent,/مفيش حد للمصروف الواحد/);
 assert.equal(m.querySelector('[name=amount]').getAttribute('max'),'7400');
 await assert.rejects(()=>x.save()({item:'cleaning',amount:'7401',reason:'مصروف',receipt:{name:'r.jpg',size:10}},'k1'),/أكبر من نقدية الوردية/);
 await x.save()({item:'cleaning',amount:'5000',reason:'مصروف كبير',receipt:{name:'r.jpg',size:10,type:'image/jpeg'}},'k2');
 const sp=x.calls.find(c=>c.p_action==='spend').p;assert.equal(sp.amount,5000);assert.equal(sp.shift_id,'shm');
 // a collection drawer: unchanged (allowance/max apply, no open wording)
 x=await run({open:true,open_limits:false,shift_id:'sh1',register:'خزينة الاستقبال',allowance:2000,max:1000,spent:500,cash:4000,items,expenses:[]});
 assert.ok(!x.card.querySelector('[data-rse-open]'));assert.match(x.card.textContent,/1,?500/);
 x.card.querySelector('[data-rse-spend]').click();assert.equal(x.d.querySelector('.rx-modal [name=amount]').getAttribute('max'),'1000');
 await assert.rejects(()=>x.save()({item:'cleaning',amount:'1001',reason:'مصروف',receipt:{name:'r.jpg',size:10}},'k3'),/أكبر من المسموح \(1,?000/);
 // a drawer with limits 0 still shows no card
 x=await run({open:true,open_limits:false,shift_id:'sh2',register:'درج',allowance:0,max:0,spent:0,cash:100,items,expenses:[]});assert.equal(x.card,null);
 console.log('PASS intermediate open shift expense (reception/Mariam): open card + wording, cash-only max, spend sent; drawer unchanged; limits-0 drawer hidden');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
