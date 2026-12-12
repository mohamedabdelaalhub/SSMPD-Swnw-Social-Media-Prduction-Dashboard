// ci:fast
// «عهدة المنصات — شروق شلتوت» (mig 20261207100000) — rules 9/10 with the real roles and the data the server returns:
//  reception drawer, «سلّم آخر الوردية» to the main treasury: the platform-share banner on the count; on «سلّم» the share is taken out FIRST
//    (clinic_finance_platform_custody 'hand') and only then the existing end_shift; nothing due → no banner, no 'hand'.
//  Shorouk (holder, open custody shift): held per platform, «استلمت» → 'receive'; «ادفع للمنصة» → the existing month-end «طلب سداد» from her
//    custody shift (method cash, «كاش لمندوب — …» / «تحويل بنكي من العهدة — …»); «رجّع الزيادة للرئيسية» → 'return'.
//  FM: «الإعداد» → 'settings'. Accountant: read-only (no buttons). Every window has ✕ and «رجوع»; the page has «← رجوع».
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]})),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const R=f=>fs.readFileSync(f,'utf8'),J=x=>JSON.parse(JSON.stringify(x)),tick=(ms=15)=>new Promise(r=>setTimeout(r,ms));
async function wait(fn){for(let n=0;n<200;n++){if(fn())return;await tick(10);}throw Error('wait failed');}
(async()=>{
 // ------------------------------------------------------------------ 1) the reception drawer's end of day
 for(const due of [450,0]){
  const dom=new JSDOM('<body></body>',{url:'https://x.test/',runScripts:'outside-only'}),w=dom.window,q=s=>w.document.querySelector(s);Object.defineProperty(w,'crypto',{value:webcrypto});
  const order=[],toasts=[];w.SSMPDToast={show:m=>toasts.push(m)};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};
  w.SSMPDDb={financeTreasuryCommand:async(a,p)=>{order.push('end_shift');return {id:'t1'};},client:{rpc:async(fn,a)=>{
   if(fn==='clinic_finance_platform_custody'){order.push(a.p_action);
    if(a.p_action==='preview')return {data:{configured:true,shift_id:'s1',holder:'شروق شلتوت',total:due,lines:due?[{platform:'vezeeta',label:'فيزيتا',due:300},{platform:'akshef',label:'اكشف',due:150}]:[]}};
    if(a.p_action==='hand')return {data:{handover:{id:'h1',total:due},holder:'شروق شلتوت'}};}
   if(a.p_action==='inbox')return {data:{incoming:[],outgoing:[]}};
   if(a.p_action==='options')return {data:{shift:{id:'s1',register:'خزينة زينة',cash:5200,available:5200},colleagues:[],main:{shift_id:'m1',register_id:'R-main',register:'الخزينة الرئيسية',name:'محمود'}}};
   return {data:{}};}}};
  w.eval(R('assets/js/finance/finance-platform-custody.js'));w.eval(R('assets/js/reception/peer-handover.js'));
  await w.SSMPDPeerHandover.openSend();await wait(()=>q('[data-peer-form]'));const f=q('[data-peer-form]');
  f.elements.to.value='main';f.querySelector('input[value=end]').checked=true;f.dispatchEvent(new w.Event('change'));await tick(30);
  const host=f.querySelector('[data-pcu-host]');
  if(due){assert.equal(host.hidden,false,'banner shown');assert.match(host.textContent,/نسبة المنصات من درجك النهارده: 450/);assert.match(host.textContent,/فيزيتا 300 · اكشف 150/);assert.match(host.textContent,/شروق شلتوت/);}
  else assert.equal(host.hidden,true,'no banner when nothing is due');
  f.elements.c200.value='24';f.dispatchEvent(new w.Event('input'));f.dispatchEvent(new w.Event('submit',{cancelable:true}));await wait(()=>order.includes('end_shift'));
  if(due){assert.deepEqual(order.filter(x=>x!=='preview'),['hand','end_shift'],'the share leaves BEFORE the end-of-shift count');assert.ok(toasts.some(t=>/اتسلّم لعهدة شروق شلتوت 450/.test(t)),toasts.join('|'));}
  else assert.deepEqual(order.filter(x=>x!=='preview'),['end_shift'],'no hand when nothing is due');
 }

 // ------------------------------------------------------------------ 2) the custody screen
 const held=[{platform:'vezeeta',label:'فيزيتا',received:2100,in_transit:600,paid:0,pending_pay:0,returned:0,returning:0,held:2100,free:2100,due_after_audit:2000,computed:2000,handed:2100,excess:100},
  {platform:'akshef',label:'اكشف',received:1050,in_transit:150,paid:0,pending_pay:0,returned:0,returning:0,held:1050,free:1050,due_after_audit:0,computed:1050,handed:1050,excess:0}];
 function env(role,st){
  const dom=new JSDOM('<div id="host"></div>',{url:'https://x.test/',runScripts:'outside-only'}),w=dom.window,calls=[],seen={back:0};
  w.crypto={randomUUID:()=>'11111111-2222-4333-8444-555555555555'};w.SSMPDToast={show(){}};w.history.back=()=>{seen.back++;};
  w.SSMPDDb={client:{rpc:async(fn,a)=>{calls.push([fn,J(a)]);if(fn==='clinic_finance_platform_custody'&&a.p_action==='status')return {data:st};return {data:{status:'pending'}};}}};
  w.SSMPDFinanceControls={panel:()=>'<p>other</p>'};w.eval(R('assets/js/finance/finance-platform-custody.js'));
  return {w,d:w.document,calls,seen};}
 async function mount(e){const h=e.d.getElementById('host');h.innerHTML=e.w.SSMPDFinanceControls.panel('platform-custody',{},{});await tick(40);return h.querySelector('[data-platform-custody]');}
 const last=(e,fn,act)=>e.calls.filter(c=>c[0]===fn&&(!act||c[1].p_action===act)).pop();
 const base={configured:true,custody:{register_id:'RC',register:'عهدة المنصات',holder_id:'SHO',holder:'شروق شلتوت',start_date:'2026-12-08'},held,
  in_transit:[{id:'h1',total:600,at:'2026-12-08T20:05:00Z',from:'زينة',register:'خزينة زينة',lines:[{platform:'vezeeta',amount:450},{platform:'akshef',amount:150}]}],recent:[]};
 // Shorouk
 {const e=env('general_manager',{...base,me:{holder:true,manager:false},shift:{id:'CS',mine:true,cash:3150},can_receive:true,can_return:true,can_settings:false});const box=await mount(e);
  assert.ok(box.querySelector('[data-pcu-back]'));box.querySelector('[data-pcu-back]').click();assert.equal(e.seen.back,1,'← رجوع');
  assert.match(box.querySelector('.pcu-total').textContent,/3,150/);assert.equal(box.querySelectorAll('[data-pcu-plat]').length,2);
  assert.match(box.querySelector('[data-pcu-plat="vezeeta"]').textContent,/زيادة 100 عن المحسوب/);assert.ok(!box.querySelector('[data-pcu-settings]'),'holder: no setup');
  box.querySelector('[data-pcu-receive="h1"]').click();await tick(30);assert.deepEqual(last(e,'clinic_finance_platform_custody','receive')[1].p,{id:'h1'});
  // pay vezeeta: cap = min(free, due after audit) = 2000; bank way changes the label
  e.d.querySelector('[data-pcu-pay="vezeeta"]')||(await mount(e));const box2=e.d.querySelector('[data-platform-custody]');
  box2.querySelector('[data-pcu-pay="vezeeta"]').click();let W=e.d.querySelector('[data-pcu-win]');assert.ok(W.querySelector('[data-pcu-x]'),'✕');
  assert.equal(W.querySelector('[data-pcu-amt]').value,'2000');W.querySelector('[data-pcu-amt]').value='2500';W.querySelector('[data-pcu-ref]').value='أحمد — إيصال 7781';
  W.querySelector('[data-pcu-send]').click();await tick();assert.match(W.querySelector('[data-pcu-err]').textContent,/أكبر من 2,000/);
  W.querySelector('[data-pcu-amt]').value='2000';const bank=W.querySelector('[name=way][value=bank]');bank.checked=true;bank.dispatchEvent(new e.w.Event('change'));
  assert.equal(W.querySelector('[data-pcu-ref-l]').textContent,'رقم التحويل البنكي');W.querySelector('[data-pcu-ref]').value='TRX-55';W.querySelector('[data-pcu-send]').click();await tick(30);
  const sr=last(e,'clinic_finance_month_end');assert.equal(sr[1].p_action,'settle_request');
  assert.deepEqual({party:sr[1].p.party,amount:sr[1].p.amount,method:sr[1].p.method,shift_id:sr[1].p.shift_id,reference:sr[1].p.reference},{party:'vezeeta',amount:2000,method:'cash',shift_id:'CS',reference:'تحويل بنكي من العهدة — TRX-55'});
  assert.equal(e.d.querySelector('[data-pcu-win]'),null,'window closes');
  // akshef: nothing approved yet → the window says so; «رجوع» closes
  e.d.querySelector('[data-platform-custody] [data-pcu-pay="akshef"]').click();W=e.d.querySelector('[data-pcu-win]');assert.match(W.textContent,/مراجعة الفترة» لازم تتعتمد الأول/);
  W.querySelector('[data-pcu-cancel]').click();assert.equal(e.d.querySelector('[data-pcu-win]'),null,'رجوع');
  // return the excess
  e.d.querySelector('[data-platform-custody] [data-pcu-return="vezeeta"]').click();W=e.d.querySelector('[data-pcu-win]');assert.equal(W.querySelector('[data-pcu-amt]').value,'100','the excess is proposed');
  W.querySelector('[data-pcu-why]').value='تصحيح مصدر';W.querySelector('[data-pcu-send]').click();await tick(30);
  const rt=last(e,'clinic_finance_platform_custody','return');assert.deepEqual(rt[1].p,{platform:'vezeeta',amount:100,note:'تصحيح مصدر'});assert.ok(rt[1].p_token,'token');}
 // FM: setup
 {const e=env('financial_manager',{...base,me:{holder:false,manager:true},shift:{id:'CS',mine:false,cash:3150},can_receive:true,can_return:true,can_settings:true,
   registers:[{id:'RC',name:'عهدة المنصات'},{id:'R2',name:'خزينة تانية'}],people:[{id:'SHO',name:'شروق شلتوت'},{id:'FM',name:'محمود'}]});const box=await mount(e);
  assert.ok(!box.querySelector('[data-pcu-pay]'),'only the holder pays from her custody');
  box.querySelector('[data-pcu-settings]').click();const W=e.d.querySelector('[data-pcu-win]');assert.ok(W.querySelector('[data-pcu-x]'));
  assert.equal(W.querySelector('[data-pcu-reg]'),null,'no register picker (owner 2026-12-07)');assert.match(W.querySelector('[data-pcu-reg-auto]').textContent,/خزنة واحدة منفصلة اسمها «عهدة المنصات»/);
  W.querySelector('[data-pcu-start]').value='2026-12-08';W.querySelector('[data-pcu-send]').click();await tick(30);
  assert.deepEqual(last(e,'clinic_finance_platform_custody','settings')[1].p,{holder_id:'SHO',start_date:'2026-12-08'},'holder + start day only');}
 // accountant: read-only
 {const e=env('accountant',{...base,me:{holder:false,manager:false},shift:{id:'CS',mine:false,cash:3150},can_receive:false,can_return:false,can_settings:false});const box=await mount(e);
  assert.equal(box.querySelectorAll('[data-pcu-receive],[data-pcu-pay],[data-pcu-return],[data-pcu-settings]').length,0,'no buttons');}
 // not configured yet
 {const e=env('financial_manager',{configured:false,me:{manager:true},can_settings:true,registers:[],people:[]});const box=await mount(e);assert.match(box.textContent,/لسه ما اتحددتش/);assert.ok(box.querySelector('[data-pcu-settings]'));}
 console.log('platform custody dom: ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
