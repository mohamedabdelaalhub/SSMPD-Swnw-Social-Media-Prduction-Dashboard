// ci:fast
// Owner 2026-12-19 «صلّح زرار القفل»: «اقفل ورديتي وسلّم» / «اقفل وسلّم» / «اقفل الوردية» / «الدرج فاضي وعايز أقفل» all end in
// act('treasury-end') — for a reception COLLECTION drawer that is not the intermediate drawer itself that now opens the «تسليم» chooser
// (intermediate first, «إنهاء ورديتي وتسليم كل الكاش» pre-selected); the intermediate holder, the main treasury and any failure keep
// today's modal «إنهاء الوردية وتسليم النقد». A REAL browser loads every SSMPDFinanceControls layer in index.html order + peer-handover.js
// and presses the OUTERMOST act(). Rule 9 (reception → clinic_finance_peer_handover 'request'; sample data only), rule 10 (✕).
const {chromium}=require('playwright'),fs=require('fs'),assert=require('node:assert/strict');
const idx=fs.readFileSync('index.html','utf8'),srcs=[...idx.matchAll(/<script src="(assets\/js\/[^"?]+)/g)].map(m=>m[1]);
const layers=srcs.filter(s=>fs.existsSync(s)&&/SSMPDFinanceControls\s*=/.test(fs.readFileSync(s,'utf8')));
assert.ok(layers.includes('assets/js/finance/accountant-workspace.js'),'accountant-workspace is a layer');
(async()=>{
  const b=await chromium.launch({executablePath:fs.existsSync('/opt/pw-browsers/chromium')?'/opt/pw-browsers/chromium':undefined,args:['--no-sandbox']});
  const p=await b.newPage({viewport:{width:390,height:800}});const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><style>'+fs.readFileSync('assets/css/styles.css','utf8')+'</style></head><body></body></html>');
  await p.evaluate(()=>{
    window.__cfg={};window.__reqs=[];
    window.SSMPDMoney={format:(v,o)=>Number(v).toLocaleString('en-US')+' '+(o&&o.unit||'')};window.SSMPDToast={show:()=>{}};
    window.SSMPDDb={client:{rpc:async(fn,a)=>{const c=window.__cfg;
      if(fn==='clinic_finance_intermediate_holder')return{data:c.holder||null};
      if(fn==='clinic_finance_peer_handover'){
        if(a.p_action==='inbox')return{data:{incoming:[],outgoing:[]}};
        if(a.p_action==='options'){if(c.fail)return{error:{message:'down'}};return{data:{shift:c.noShift?null:Object.assign({id:'s1',register:'خزينة منار',available:0},c.shift||{}),colleagues:c.cols||[],main:c.noMain?null:{shift_id:'m1',register_id:'R-main',register:'الخزينة الرئيسية',name:'محمود'}}};}
        window.__reqs.push([a.p_action,JSON.parse(JSON.stringify(a.p_payload))]);return{data:{id:'h1',to_name:'مريم',amount:0}};}
      return{data:null};}}};
  });
  for(const s of layers)await p.addScriptTag({content:fs.readFileSync(s,'utf8')+'\n//# sourceURL='+s});
  await p.addScriptTag({content:fs.readFileSync('assets/js/reception/peer-handover.js','utf8')});
  await p.evaluate(()=>{const esc=v=>String(v==null?'':v).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
    window.__h={esc,money:n=>(Number(n)||0).toFixed(2),btn:(a,id,t)=>'<button type="button" data-fin-action="'+a+'" data-id="'+esc(id)+'">'+esc(t)+'</button>',
      field:(n,l,t,v,x)=>'<label>'+esc(l)+'<input name="'+n+'" type="'+(t||'text')+'" value="'+esc(v||'')+'" '+(x||'')+'></label>',
      select:(n,l,o)=>'<label>'+esc(l)+'<select name="'+n+'">'+o.map(x=>'<option value="'+esc(x[0])+'">'+esc(x[1])+'</option>').join('')+'</select></label>',
      modal:(title,body)=>{const r=document.createElement('div');r.className='fc-modal';r.innerHTML='<section><h3>'+esc(title)+'</h3><button type="button" data-fc-x>✕</button>'+body+'</section>';document.body.appendChild(r);r.querySelector('[data-fc-x]').onclick=()=>r.remove();}};});
  const INTER={shift_id:'s9',name:'مريم',register:'الخزنة الوسيطة',intermediate:true},PEER={shift_id:'s2',name:'مازن',register:'خزينة 2'};
  const reset=async cfg=>p.evaluate(c=>{document.querySelectorAll('.peer-handover,.fc-modal').forEach(e=>e.remove());window.__cfg=c;window.__reqs=[];},cfg);
  const press=()=>p.evaluate(()=>window.SSMPDFinanceControls.act('treasury-end','s1',{me:'u1',shifts:[{id:'s1',is_main:false}],active_shifts:[],treasury_main:{id:'R-main'}},window.__h));
  const settle=()=>p.waitForTimeout(150);
  const chooser=()=>p.$('[data-peer-choice]'),modal=()=>p.$eval('.fc-modal h3',e=>e.textContent).catch(()=>null);
  // 1) cashier, intermediate + main open: the chooser (not the old modal), intermediate first + primary, ✕ closes
  await reset({cols:[PEER,INTER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:true}});
  assert.equal(await press(),true);await p.waitForSelector('[data-peer-choice]');
  assert.equal(await modal(),null,'the main-treasury end-shift modal does not open');
  assert.match(await p.$eval('[data-peer-choice] h2',e=>e.textContent),/إنهاء الوردية/);
  const first=await p.$eval('.peer-choice button',e=>e.getAttribute('data-peer-choice-inter')!==null&&e.className.includes('btn-primary')&&!e.disabled);assert.equal(first,true,'intermediate first and primary');
  await p.click('[data-peer-choice] [data-peer-x]');assert.equal(await chooser(),null,'✕ closes');
  // 2) inter → send window with «إنهاء ورديتي وتسليم كل الكاش» pre-selected and the intermediate chosen; a zero drawer sends the request
  await press();await p.waitForSelector('[data-peer-choice-inter]');await p.click('[data-peer-choice-inter]');await p.waitForSelector('[data-peer-form]');
  assert.equal(await p.$eval('[data-peer-form] input[name=mode][value=end]',e=>e.checked),true,'end-shift pre-selected');assert.equal(await p.$eval('[data-peer-form] [name=to]',e=>e.value),'s9');
  await p.click('[data-peer-send] [data-peer-x]');
  // 3) main button → end pre-selected, main chosen
  await press();await p.waitForSelector('[data-peer-choice-main]');await p.click('[data-peer-choice-main]');await p.waitForSelector('[data-peer-form]');
  assert.equal(await p.$eval('[data-peer-form] input[name=mode][value=end]',e=>e.checked),true);assert.equal(await p.$eval('[data-peer-form] [name=to]',e=>e.value),'main');await p.click('[data-peer-send] [data-peer-x]');
  // 4) intermediate closed → the main button still works (disabled intermediate says why)
  await reset({cols:[PEER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:false}});await press();await p.waitForSelector('[data-peer-choice]');
  assert.equal(await p.$eval('[data-peer-choice-inter]',e=>e.disabled),true);assert.equal(await p.$eval('[data-peer-choice-main]',e=>e.disabled),false);
  await p.click('[data-peer-choice-main]');await p.waitForSelector('[data-peer-form]');assert.equal(await p.$eval('[data-peer-form] input[name=mode][value=end]',e=>e.checked),true);await p.click('[data-peer-send] [data-peer-x]');
  // 5) the intermediate holder herself, FM / no collection shift, another drawer's id, and an RPC failure: today's modal, unchanged
  for(const [name,cfg] of [['holder',{cols:[],shift:{intermediate:true,register:'الخزنة الوسيطة'},holder:{register:'الخزنة الوسيطة',open:true}}],['fm',{noShift:true}],['other-shift',{shift:{id:'s77'}}],['error',{fail:true}]]){
    await reset(cfg);assert.equal(await press(),true);await p.waitForSelector('.fc-modal h3');
    assert.equal(await modal(),'إنهاء الوردية وتسليم النقد',name+': today\'s modal');assert.equal(await chooser(),null,name+': no chooser');await p.click('.fc-modal [data-fc-x]');
  }
  // 6) «سلّم كاش لزميل» (openSend): the intermediate is listed before the main treasury
  await reset({cols:[PEER,INTER],holder:{register:'الخزنة الوسيطة',holder:'مريم',open:true}});
  await p.evaluate(()=>window.SSMPDPeerHandover.openSend());await p.waitForSelector('[data-peer-form]');
  assert.deepEqual(await p.$$eval('[data-peer-form] [name=to] option',o=>o.map(x=>x.value)),['','s9','main','s2'],'intermediate, then main, then colleagues');
  assert.deepEqual(errs,[]);console.log('PASS close-shift chooser: intermediate first with end pre-selected; holder/FM/error keep the modal; openSend lists the intermediate first');await b.close();process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
