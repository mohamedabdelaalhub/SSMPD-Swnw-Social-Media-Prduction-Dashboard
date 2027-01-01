// ci:fast
// «عهدة المنصات — شروق شلتوت» (mig 20261207100000) — rules 9/10 with the real roles and the data the server returns:
//  reception drawer, every way of ending a shift: the envelope window before the count; «حطّيت الظرف على جنب» takes the share out
//    (clinic_finance_platform_custody 'hand'), then the count opens without it; nothing due → no extra step, no 'hand'.
//  Shorouk (holder, open custody shift): held per platform, «استلمت» → 'receive'; «ادفع للمنصة» → the existing month-end «طلب سداد» from her
//    custody shift (method cash, «كاش لمندوب — …» / «تحويل بنكي من العهدة — …»); «رجّع الزيادة للرئيسية» → 'return'.
//  FM: «الإعداد» → 'settings'. Accountant: read-only (no buttons). Every window has ✕ and «رجوع»; the page has «← رجوع».
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
const R=f=>fs.readFileSync(f,'utf8'),J=x=>JSON.parse(JSON.stringify(x)),tick=(ms=15)=>new Promise(r=>setTimeout(r,ms));
async function wait(fn){for(let n=0;n<200;n++){if(fn())return;await tick(10);}throw Error('wait failed');}
(async()=>{
 // ------------------------------------------------------------------ 1) the reception drawer's end of day
 // «الظرف قبل العدّ» (2026-12-25): the envelope window comes BEFORE the count, takes the share out ('hand'), and the count opens without it — all windows
 function desk({due=450,cash=5200,more=0,handTotal=null}={}){
  const dom=new JSDOM('<body></body>',{url:'https://x.test/',runScripts:'outside-only'}),w=dom.window,q=s=>w.document.querySelector(s);Object.defineProperty(w,'crypto',{value:webcrypto});
  const st={due,aside:0,cash,order:[],toasts:[],ended:null,failHand:false,handTotal};w.SSMPDToast={show:m=>st.toasts.push(m)};w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};
  w.SSMPDDb={financeTreasuryCommand:async(a,p)=>{st.order.push(a);st.ended=J(p);return {id:'t1'};},financeCloseShift:async(id,c)=>{st.order.push('close_shift');},bookingShift:async a=>{st.order.push('booking_'+a);},client:{rpc:async(fn,a)=>{
   if(fn==='clinic_finance_platform_custody'){
    if(a.p_action==='preview')return {data:{configured:true,shift_id:'s1',holder:'مسؤول تجريبي',cash:st.cash,total:st.due,lines:st.due?[{platform:'vezeeta',label:'فيزيتا',due:st.due-150},{platform:'akshef',label:'اكشف',due:150}]:[],mine_today:st.aside?[{id:'h0',total:st.aside,status:'in_transit'}]:[]}};
    if(a.p_action==='hand'){st.order.push('hand');if(st.failHand)return {error:{message:'النت اتقطع'}};const t=st.handTotal!=null?st.handTotal:Math.min(st.due,st.cash);st.aside+=t;st.cash-=t;st.due=0;st.handTotal=null;return {data:{handover:t?{id:'h1',total:t,lines:[{platform:'vezeeta',amount:t}]}:null}};}}
   if(a.p_action==='inbox')return {data:{incoming:[],outgoing:[]}};
   if(a.p_action==='options'){st.order.push('options');return {data:{shift:{id:'s1',register:'خزينة تجربة',cash:st.cash,available:st.cash},colleagues:[],main:{shift_id:'m1',register_id:'R-main',register:'الخزينة الرئيسية',name:'أمين تجربة'}}};}
   return {data:null};}}};
  w.eval(R('assets/js/finance/finance-platform-custody.js'));w.eval(R('assets/js/reception/peer-handover.js'));
  return {w,q,st,env:()=>q('[data-pcu-env]')};}
 const end=(e,v)=>{const f=e.q('[data-peer-form]');f.elements.to.value='main';f.elements.c200.value=v;f.dispatchEvent(new e.w.Event('input'));f.dispatchEvent(new e.w.Event('submit',{cancelable:true}));return f;};
 // a) «إنهاء ورديتي» picked inside the window: the envelope first, the count hidden until it is set aside; going back returns to «جزء من التحصيل»
 {const e=desk(),{w,q,st}=e;await w.SSMPDPeerHandover.openSend();await wait(()=>q('[data-peer-form]'));const f=q('[data-peer-form]'),radio=v=>f.querySelector('input[value='+v+']');
  radio('end').checked=true;f.dispatchEvent(new w.Event('change'));await wait(e.env);
  assert.equal(q('[data-peer-counts]').hidden,true,'no counting before the envelope');assert.match(e.env().textContent,/450/);assert.match(e.env().textContent,/فيزيتا300/);assert.match(e.env().textContent,/اكشف150/);
  assert.ok(q('[data-pcu-env-x]'),'✕');q('[data-pcu-env-x]').click();await tick();assert.equal(e.env(),null);assert.equal(radio('part').checked,true,'back to a part');assert.ok(!st.order.includes('hand'),'nothing left the drawer');
  radio('end').checked=true;f.dispatchEvent(new w.Event('change'));await wait(e.env);q('[data-pcu-env-back]').click();await tick();assert.equal(e.env(),null,'رجوع');
  radio('end').checked=true;f.dispatchEvent(new w.Event('change'));await wait(e.env);q('[data-pcu-env-ok]').click();await wait(()=>!q('[data-peer-counts]').hidden);await tick(30);
  assert.match(q('[data-pcu-aside]').textContent,/على جنب.*450/);assert.match(q('[data-peer-avail]').textContent,/4,750/,'the figure is without the envelope');
  end(e,'23');await wait(()=>st.order.includes('end_shift'));assert.equal(st.order.filter(x=>x==='hand').length,1);assert.ok(st.order.indexOf('hand')<st.order.indexOf('end_shift'));}
 // b) nothing due: no extra step
 {const e=desk({due:0}),{w,q,st}=e;await w.SSMPDPeerHandover.openSend({mode:'end',only:'main'});await wait(()=>q('[data-peer-form]'));assert.equal(e.env(),null);assert.equal(q('[data-peer-counts]').hidden,false);assert.equal(q('[data-pcu-aside]'),null);
  end(e,'26');await wait(()=>st.order.includes('end_shift'));assert.ok(!st.order.includes('hand'));}
 // c) «اقفل ورديتي»: the envelope before the chooser, whose figure is already without it; once only
 {const e=desk(),{w,q,st}=e;w.SSMPDPeerHandover.openChoice({end:true,shiftId:'s1'});await wait(e.env);assert.equal(q('[data-peer-choice]'),null);q('[data-pcu-env-ok]').click();await wait(()=>q('[data-peer-choice]'));
  assert.match(q('[data-peer-choice]').textContent,/4,750/);q('[data-peer-choice-main]').click();await wait(()=>q('[data-peer-form]'));assert.equal(e.env(),null,'not asked twice');assert.match(q('[data-pcu-aside]').textContent,/450/);
  // a visit finished while counting: the new share is set aside, and nothing is sent until the drawer is counted again
  st.due=200;end(e,'23');await wait(e.env);assert.ok(!st.order.includes('end_shift'));q('[data-pcu-env-ok]').click();await wait(()=>/عدّ الدرج تاني/.test(q('.peer-status').textContent));await tick(30);
  assert.ok(!st.order.includes('end_shift'),'not sent with the old count');assert.match(q('[data-pcu-aside]').textContent,/650/);assert.match(q('[data-peer-avail]').textContent,/4,550/);
  end(e,'22');await wait(()=>st.order.includes('end_shift'));assert.equal(st.ended.counts['200'],22);}
 // d) reopened after the envelope was set aside: its line is still there
 {const e=desk({due:0}),{w,q,st}=e;st.aside=450;await w.SSMPDPeerHandover.openSend({mode:'end',only:'main'});await wait(()=>q('[data-pcu-aside]'));assert.match(q('[data-pcu-aside]').textContent,/450/);}
 // e) never more than the cash in the drawer; an error keeps the window; a figure that moved is said before going on
 {const e=desk({due:450,cash:300}),{w,q,st}=e;let r=null;st.failHand=true;w.SSMPDPlatformShare.before('s1').then(x=>r=x);await wait(e.env);assert.match(q('.pcu-env-n').textContent,/300/);assert.ok(!/450/.test(e.env().textContent));
  q('[data-pcu-env-ok]').click();await wait(()=>!q('[data-pcu-env-err]').hidden);assert.match(q('[data-pcu-env-err]').textContent,/النت اتقطع/);assert.equal(r,null);
  st.failHand=false;st.handTotal=250;q('[data-pcu-env-ok]').click();await wait(()=>/المبلغ اتغيّر/.test(e.env().textContent));assert.match(q('.pcu-env-n').textContent,/250/);assert.equal(r,null);
  q('[data-pcu-env-ok]').click();await wait(()=>r);assert.deepEqual(J(r),{total:250,handed:250});assert.equal(st.order.filter(x=>x==='hand').length,2,'the last press takes nothing more');}
 // f) the accounts' count windows: «إنهاء الوردية وتسليم النقد» (had no line at all) and «جرد وتسليم الوردية» — expected cash without the envelope
 for(const [file,action,done] of [['accountant-workspace','treasury-end','end_shift'],['finance-advances','booking-close','booking_close']]){
  const e=desk(),{w,q,st}=e;w.SSMPDLedger={};w.SSMPDFinanceControls=w.SSMPDFinanceControls||{panel:()=>'',act:()=>false};let save=null;
  const h={field:(n,l)=>'<label>'+l+'<input name="'+n+'" value="0"></label>',select:()=>'',esc:x=>x,btn:()=>'',modal:(t,b,s)=>{save=s;const m=w.document.createElement('div');m.className='fc-modal';m.innerHTML='<form>'+b+'</form>';w.document.body.append(m);}};
  const row={id:'s1',status:'open',blind_off:true,expected:5200,cashier_id:'me'},d={me:'me',shifts:[row],registers:[]};w.SSMPDPeerHandover=null;w.eval(R('assets/js/finance/'+file+'.js'));
  w.SSMPDFinanceControls.act(action,'s1',d,h,true);await wait(e.env);assert.equal(q('.fc-modal'),null,file+': the envelope first');q('[data-pcu-env-back]').click();await tick();assert.equal(q('.fc-modal'),null,'رجوع opens nothing');
  w.SSMPDFinanceControls.act(action,'s1',d,h,true);await wait(e.env);q('[data-pcu-env-ok]').click();await wait(()=>q('.fc-modal'));await tick();
  assert.match(q('[data-fc-expect]').textContent,/4,750/,file+': expected without the envelope');assert.match(q('[data-pcu-aside]').textContent,/450/);assert.equal(row.expected,5200,'the snapshot itself is untouched');
  await save({c200:'23',note:''},'k');assert.ok(st.order.includes(done),st.order.join());assert.ok(st.order.indexOf('hand')<st.order.indexOf(done));}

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
  e.d.querySelector('[data-platform-custody] [data-pcu-pay="akshef"]').click();W=e.d.querySelector('[data-pcu-win]');assert.match(W.textContent,/يلزم اعتماد «مراجعة الفترة» أولًا/);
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
 {const e=env('financial_manager',{configured:false,me:{manager:true},can_settings:true,registers:[],people:[]});const box=await mount(e);assert.match(box.textContent,/العهدة لم تُحدد بعد/);assert.ok(box.querySelector('[data-pcu-settings]'));}
 console.log('platform custody dom: ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
