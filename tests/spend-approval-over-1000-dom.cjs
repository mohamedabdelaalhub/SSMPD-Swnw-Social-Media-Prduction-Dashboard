// ci:fast
// «اعتماد صرف» above 1000 (owner 2026-12-14, mig 20261214230000) — real Chromium at 1440 / 1024 / 390, the real reception modal
// (reception-workspace.js) and the real finance sheet (finance-cash.js), sample data only. Roles:
//   reception cashier : the card shows «مستني اعتماد الصرف» + «إلغاء الطلب»; the spend form shows the rule and the over-threshold hint;
//                       ✕ closes and sends nothing; a spend over the threshold calls 'spend' and says «اتبعت للاعتماد»; cancel → its RPC.
//   financial manager : «مصروفات الورديات» lists the pending spend (KPI + chip), «اعتماد الصرف» / «رفض» (sheet with ✕, reason) → the
//                       approval RPC; own pending has no buttons; the threshold is shown read-only.
//   super admin       : «تعديل» on «حد اعتماد الصرف» (sheet with ✕) → set_threshold.
//   accountant (view) : no decision buttons.
//   inbox (FM, jsdom) : the pending spend is titled «اعتماد صرف — مصروف وردية», its details show the effect + «شوف الإيصال», ✕ closes the
//                       decision window, «اعتماد» goes to the existing clinic_finance_review_request.
// Screenshots: SA_SHOTS=<dir> writes sa-<role>-<width>.png for docs / layout-check.
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const root=path.resolve(__dirname,'..');
const rw=fs.readFileSync(path.join(root,'assets/js/reception/reception-workspace.js'),'utf8');
const esc0=rw.slice(rw.indexOf('function esc(v)'),rw.indexOf('function parts(v)'));
const helpers=rw.slice(rw.indexOf('function field(name,title,type,value,extra)'),rw.indexOf('function guideKey()'));
const ST={open:true,open_limits:false,shift_id:'sh1',register:'خزينة الاستقبال',allowance:5000,max:2000,spent:1300,cash:8200,approval_threshold:1000,pending_total:1500,
 items:[{key:'hospitality',label:'ضيافة ومياه شرب'},{key:'maintenance',label:'صيانة'}],
 expenses:[{id:'q9',at:'2026-12-14T09:10:00Z',amount:1500,item:'صيانة',reason:'صيانة التكييف',status:'pending',post_review:null},
  {id:'q8',at:'2026-12-14T08:00:00Z',amount:300,item:'ضيافة ومياه شرب',reason:'مياه',status:'approved',post_review:'pending'},
  {id:'q7',at:'2026-12-14T07:30:00Z',amount:1200,item:'صيانة',reason:'كهربائي',status:'rejected',decision_note:'الإيصال مش واضح',post_review:null}]};
const LIST={can_review:true,approval_threshold:1000,can_set_threshold:false,from:'2026-12-01',to:'2026-12-14',registers:[{id:'r1',name:'خزينة الاستقبال',kind:'collection',allowance:5000,max:2000},{id:'m',name:'الخزينة الرئيسية',kind:'main',allowance:0,max:0}],
 expenses:[{id:'q9',reason:'صيانة — صيانة التكييف',amount:1500,at:'2026-12-14T09:10:00Z',register:'خزينة الاستقبال',by:'مازن',receipt:'u/9.jpg',status:'pending',post_review:null,own:false},
  {id:'q6',reason:'ضيافة — بوفيه اجتماع',amount:1100,at:'2026-12-14T09:00:00Z',register:'خزينة مريم',by:'محمود',receipt:'u/6.jpg',status:'pending',post_review:null,own:true},
  {id:'q8',reason:'ضيافة — مياه',amount:300,at:'2026-12-14T08:00:00Z',register:'خزينة الاستقبال',by:'مازن',receipt:'u/8.jpg',status:'approved',post_review:'pending',own:false},
  {id:'q7',reason:'صيانة — كهربائي',amount:1200,at:'2026-12-14T07:30:00Z',register:'خزينة الاستقبال',by:'مازن',receipt:'u/7.jpg',status:'rejected',decision_note:'الإيصال مش واضح',post_review:null,own:false}]};
const css='<link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/reception-workspace.css"><link rel="stylesheet" href="/assets/css/finance-cash.css"><link rel="stylesheet" href="/assets/css/reception-shift-expenses.css">';
const recHtml=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${css}</head><body><main style="padding:16px"><div id="host"><div class="rx-actions"></div></div></main><script>
window.ST=${JSON.stringify(ST)};window.calls=[];window.toasts=[];window.SSMPDToast={show(m){toasts.push(m);},error(m){toasts.push(m);}};window.SSMPDMoney={format:v=>Number(v||0).toLocaleString('en-US',{maximumFractionDigits:2})};
window.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,a.p_action,a.p]);if(n==='clinic_finance_shift_expense'&&a.p_action==='status')return {data:ST,error:null};if(a.p_action==='spend')return {data:{id:'q10',amount:a.p.amount,pending:a.p.amount>1000,threshold:1000},error:null};return {data:{ok:true,status:'cancelled'},error:null};},
 auth:{getUser:async()=>({data:{user:{id:'uid-c'}}})},storage:{from:()=>({upload:async p=>({data:{path:p},error:null})})}}};
${esc0}${helpers}
window.CTX={host:document.getElementById('host'),data:{workspace:{mode:'live'}},field:field,modal:modal};
</script><script src="/assets/js/reception/reception-shift-expenses.js"></script></body></html>`;
const finHtml=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${css}</head><body><form class="fc-filters"><input name="from" type="date" value="2026-12-01"><input name="to" type="date" value="2026-12-14"></form><div id="root" style="padding:16px"></div><script>
window.X=${JSON.stringify(LIST)};window.calls=[];window.SSMPDAuth={currentAdmin:{id:'fm'}};window.SSMPDToast={show(){},error(){}};
window.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,a.p_action,a.p]);if(a.p_action==='list')return {data:JSON.parse(JSON.stringify(X)),error:null};return {data:{ok:true},error:null};}}};
</script>${['finance/finance-controls','finance/finance-treasury','finance/ledger-editor','finance/accountant-workspace','finance/finance-statement-import','finance/finance-account-statements','finance/finance-labels','reception/reception-shift-expenses','finance/finance-cash'].map(f=>'<script src="/assets/js/'+f+'.js"></script>').join('')}</body></html>`;
(async()=>{const server=http.createServer((req,res)=>{const u=req.url.split('?')[0];if(u==='/rec'||u==='/fin'){res.setHeader('content-type','text/html; charset=utf-8');return res.end(u==='/rec'?recHtml:finHtml);}const p=path.join(root,u);if(!p.startsWith(root)||!fs.existsSync(p)){res.statusCode=404;return res.end();}res.end(fs.readFileSync(p));}).listen(0);
 const base='http://localhost:'+server.address().port,shots=process.env.SA_SHOTS,browser=await chromium.launch({args:['--no-sandbox']});
 const rcpt=path.join(root,'assets/img/mark.svg');
 try{for(const width of [1440,1024,390]){
  // ---------------- reception cashier
  let page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));await page.goto(base+'/rec');
  await page.evaluate(()=>SSMPDShiftExpenses.decorate(CTX,'operations'));await page.waitForSelector('[data-rse]');
  const card=page.locator('[data-rse]');assert.match(await card.innerText(),/مستني اعتماد الصرف/);assert.match(await card.innerText(),/مستني اعتماد صرف: 1,500/);assert.match(await card.innerText(),/الصرف اترفض/);
  assert.equal(await page.locator('[data-rse-cancel]').count(),1,'cancel only on the pending one');
  await page.click('[data-rse-spend]');await page.waitForSelector('.rx-modal');
  assert.match(await page.locator('.rx-modal [data-rse-approval]').innerText(),/أكتر من 1,000 ج\.م محتاج اعتماد صرف — هيتبعت للمراجعة/);
  assert.equal(await page.locator('[data-rse-over]').isHidden(),true);
  await page.fill('.rx-modal input[name=amount]','1500');assert.equal(await page.locator('[data-rse-over]').isVisible(),true,'over-threshold hint');
  await page.fill('.rx-modal input[name=amount]','900');assert.equal(await page.locator('[data-rse-over]').isHidden(),true);
  await page.fill('.rx-modal input[name=amount]','1500');
  if(shots)await page.screenshot({path:path.join(shots,'sa-reception-'+width+'.png'),fullPage:true});
  await page.click('.rx-modal .modal-close');assert.equal(await page.locator('.rx-modal').count(),0,'✕ closes');assert.equal(await page.evaluate(()=>calls.filter(c=>c[1]==='spend').length),0,'closing sends nothing');
  await page.click('[data-rse-spend]');await page.waitForSelector('.rx-modal');await page.check('.rx-modal input[name=item][value=maintenance]');
  await page.fill('.rx-modal input[name=amount]','1500');await page.fill('.rx-modal input[name=reason]','صيانة الموتور');await page.setInputFiles('.rx-modal input[name=receipt]',rcpt);
  await page.click('.rx-modal button[type=submit]');await page.waitForFunction(()=>calls.some(c=>c[1]==='spend'));
  const sp=await page.evaluate(()=>calls.find(c=>c[1]==='spend')[2]);assert.equal(sp.amount,1500);assert.equal(sp.shift_id,'sh1');assert.equal(sp.item,'maintenance');
  await page.waitForFunction(()=>toasts.length>0);assert.match(await page.evaluate(()=>toasts.join(' ')),/اتبعت للاعتماد/);
  await page.waitForSelector('[data-rse-cancel]');await page.click('[data-rse-cancel]');await page.waitForFunction(()=>calls.some(c=>c[0]==='clinic_finance_spend_approval'));
  assert.deepEqual(await page.evaluate(()=>calls.find(c=>c[0]==='clinic_finance_spend_approval').slice(1)),['cancel',{id:'q9'}]);
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no sideways scroll (reception)');assert.deepEqual(errors,[]);await page.close();

  // ---------------- financial manager / super admin / accountant
  page=await browser.newPage({viewport:{width,height:900}});errors=[];page.on('pageerror',e=>errors.push(e.message));await page.goto(base+'/fin');
  const draw=x=>page.evaluate(o=>{Object.assign(X,o||{});calls.length=0;SSMPDShiftExpenses.state.only='';SSMPDShiftExpenses.state.setOpen=false;document.getElementById('root').innerHTML=SSMPDFinanceControls.panel('shift-expenses',{},SSMPDFinanceCash.helpers);},x);
  const rpcs=a=>page.evaluate(x=>calls.filter(c=>c[1]===x),a);
  await draw();await page.waitForSelector('.rse-ex');
  assert.match(await page.locator('[data-rse-kpi-appr]').innerText(),/مستني اعتماد صرف[\s\S]*1/,'own pending not counted for me');
  assert.match(await page.locator('.rse [data-rse-approval]').innerText(),/أكتر من 1,000 ج\.م من درج كاشير محتاج اعتماد صرف[\s\S]*الخزينة الرئيسية أو من المدير المالي أو المحاسب محتاج اعتماد مهما كان المبلغ/);
  assert.equal(await page.locator('[data-rse-approve]').count(),1,'approve only on someone else\'s pending');assert.equal(await page.locator('[data-rse-decline]').count(),1);
  assert.equal(await page.locator('[data-rse-ok]').count(),1,'post-review «اتراجع» only on the posted one');
  await page.click('[data-rse-only="approval"]');assert.equal(await page.locator('.rse-ex').count(),2);await page.click('[data-rse-only="declined"]');assert.equal(await page.locator('.rse-ex').count(),1);await page.click('[data-rse-only=""]');
  if(shots)await page.screenshot({path:path.join(shots,'sa-finance-'+width+'.png'),fullPage:true});
  await page.click('[data-rse-approve]');await page.waitForFunction(()=>calls.some(c=>c[1]==='approve'));assert.deepEqual((await rpcs('approve'))[0].slice(0,3),['clinic_finance_spend_approval','approve',{id:'q9'}]);
  await draw();await page.waitForSelector('[data-rse-decline]');await page.click('[data-rse-decline]');await page.waitForSelector('.fc-modal');
  assert.equal(await page.locator('.fc-modal .modal-close').count(),1,'✕ on the reject sheet');await page.click('.fc-modal .modal-close');assert.equal(await page.locator('.fc-modal').count(),0);assert.equal((await rpcs('reject')).length,0,'closing sends nothing');
  await page.click('[data-rse-decline]');await page.waitForSelector('.fc-modal');await page.fill('.fc-modal input[name=note]','الإيصال مش واضح');await page.click('.fc-modal button[type=submit]');
  await page.waitForFunction(()=>calls.some(c=>c[1]==='reject'));assert.deepEqual((await rpcs('reject'))[0][2],{id:'q9',note:'الإيصال مش واضح'});
  // the threshold: read-only for the FM
  await draw();await page.click('[data-rse-set]');assert.match(await page.locator('[data-rse-thr-row]').innerText(),/بيعدّله المالك بس/);assert.equal(await page.locator('[data-rse-thr]').count(),0);
  // super admin: edits it through a sheet with ✕
  await draw({can_set_threshold:true});await page.click('[data-rse-set]');await page.click('[data-rse-thr]');await page.waitForSelector('.fc-modal');
  assert.match(await page.locator('.fc-modal').innerText(),/حد اعتماد الصرف \(ج\.م\)/);assert.equal(await page.inputValue('.fc-modal input[name=threshold]'),'1000');
  await page.click('.fc-modal .modal-close');assert.equal(await page.locator('.fc-modal').count(),0);assert.equal((await rpcs('set_threshold')).length,0);
  await page.click('[data-rse-thr]');await page.waitForSelector('.fc-modal');await page.fill('.fc-modal input[name=threshold]','1500');await page.click('.fc-modal button[type=submit]');
  await page.waitForFunction(()=>calls.some(c=>c[1]==='set_threshold'));assert.deepEqual((await rpcs('set_threshold'))[0].slice(0,3),['clinic_finance_spend_approval','set_threshold',{threshold:1500}]);
  // accountant (view only): no decisions
  await draw({can_review:false,can_set_threshold:false});await page.waitForSelector('.rse-ex');assert.equal(await page.locator('[data-rse-approve],[data-rse-decline],[data-rse-ok],[data-rse-thr]').count(),0);
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no sideways scroll (finance)');assert.deepEqual(errors,[]);await page.close();
 }
 // ---------------- the reviewers' inbox (FM)
 {const src=fs.readFileSync(path.join(root,'assets/js/today/today-review-inbox.js'),'utf8'),tick=ms=>new Promise(r=>setTimeout(r,ms||30));
  const data={visible:true,can_review:true,treasury:null,shifts:[],open_shifts:[],handovers:[],counts:{total:1},
   requests:[{source:'fin_request',id:'q9',kind:'expense',amount:1500,reason:'صيانة — صيانة التكييف',by:'مازن',mine:false,rpc:'clinic_finance_review_request',
    spend_approval:true,register:'خزينة الاستقبال',cashier:'مازن',item:'صيانة',receipt:'uid-c/9.jpg',threshold:1000}]};
  const dom=new JSDOM('<!doctype html><html><body><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
  const w=dom.window,d=w.document,calls=[],opened=[];w.open=u=>{opened.push(u);};
  w.SSMPDAuth={currentAdmin:{id:'fm',role:'financial_manager'}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
  w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);return Promise.resolve({data:n==='clinic_review_inbox'?data:'q9',error:null});},
   storage:{from:b=>({createSignedUrl:async(p,s)=>({data:{signedUrl:'https://files.test/'+b+'/'+p+'?t='+s},error:null})})}}};
  w.eval(src);await tick();const fold=d.querySelector('[data-tri-fold-toggle]');if(fold&&d.querySelector('[data-review-inbox]').hidden)fold.click();
  const it=d.querySelector('[data-tri-item="fin_request:q9"]');assert(it,'pending spend listed');assert.match(it.textContent,/اعتماد صرف — مصروف وردية: صيانة/);assert.match(it.textContent,/خزينة الاستقبال — مازن/);
  it.querySelector('[data-tri-details]').click();await tick();const it2=d.querySelector('[data-tri-item="fin_request:q9"]');assert.match(it2.textContent,/أكبر من حد اعتماد الصرف/);
  it2.querySelector('[data-tri-receipt]').click();await tick(60);assert.deepEqual(opened,['https://files.test/shift-expense-receipts/uid-c/9.jpg?t=300']);
  d.querySelector('[data-tri-key="fin_request:q9"][data-tri-do="approve"]').click();const m=d.querySelector('.tri-modal');assert.match(m.textContent,/المبلغ يتخصم من الدرج \/ الخزينة/);
  m.querySelector('[data-tri-x]').click();assert(!d.querySelector('.tri-modal'),'✕ closes the decision window');
  d.querySelector('[data-tri-key="fin_request:q9"][data-tri-do="approve"]').click();const f=d.querySelector('.tri-modal form');f.elements.note.value='الإيصال تمام';f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick(60);
  const c=calls.find(x=>x[0]==='clinic_finance_review_request');assert.deepEqual(c&&c[1],{p_id:'q9',p_approve:true,p_note:'الإيصال تمام'},'the existing review RPC (routed to the spend approval on the server)');
  dom.window.close();}
 // ---------------- main treasury / FM (threshold 0): every amount waits — the rule + the hint for any amount
 {const page=await browser.newPage({viewport:{width:390,height:900}});await page.goto(base+'/rec');
  await page.evaluate(()=>{ST.approval_threshold=0;ST.open_limits=true;ST.register='الخزينة الرئيسية';SSMPDShiftExpenses.decorate(CTX,'operations');});await page.waitForSelector('[data-rse]');
  await page.click('[data-rse-spend]');await page.waitForSelector('.rx-modal');assert.match(await page.locator('.rx-modal [data-rse-approval]').innerText(),/أي صرف من هنا محتاج اعتماد صرف من شخص تاني/);
  await page.fill('.rx-modal input[name=amount]','20');assert.equal(await page.locator('[data-rse-over]').isVisible(),true,'even 20 waits');
  if(shots)await page.screenshot({path:path.join(shots,'sa-main-390.png'),fullPage:true});
  await page.click('.rx-modal .modal-close');assert.equal(await page.locator('.rx-modal').count(),0);await page.close();}
 // ---------------- drawer float (reception): above the threshold → «هيتبعت للمراجعة», not refused; pharmacy review cards (jsdom)
 {const dom=new JSDOM('<!doctype html><body></body>',{runScripts:'outside-only'}),w=dom.window;w.SSMPDMoney={format:v=>Number(v||0).toLocaleString('en-US')};
  w.eval(fs.readFileSync(path.join(root,'assets/js/reception/reception-drawer-float.js'),'utf8'));
  const F=w.SSMPDDrawerFloat,base0={shift:{shift_id:'s',allowance:2000,max:1000,spent:0,cash:100,approval_threshold:1000},float:{max:300},balance:3000};
  let r=F.source(base0,200);assert.equal(r.k,'float');r=F.source(base0,500);assert.equal(r.k,'','between the float max and the threshold: as before');
  r=F.source(base0,1500);assert.equal(r.k,'float','above the threshold the float is NOT refused');assert.match(r.msg,/محتاج اعتماد صرف — هيتبعت للمراجعة/);
  r=F.source(Object.assign({},base0,{shift:Object.assign({},base0.shift,{cash:5000})}),1500);assert.equal(r.k,'','shift cash covers but over the per-spend max: as before');
  r=F.source(Object.assign({},base0,{balance:1000}),1500);assert.match(r.msg,/الباقي في العهدة/);
  assert.match(F.cardHtml({float:{name:'عهدة',target:1000},balance:900,spent:100,pending_spends:[{id:'x',item:'صيانة',amount:1500}],moves:[]}),/مستني اعتماد صرف: صيانة/);
  const P=new JSDOM('<!doctype html><body></body>',{runScripts:'outside-only'}),pw=P.window;pw.SSMPDMoney=w.SSMPDMoney;pw.eval(fs.readFileSync(path.join(root,'assets/js/inventory/pharmacy-buy.js'),'utf8'));
  const row={id:'p1',status:'needs_approval',money_pending:true,mine:false,item:'أمبول',quantity:1,unit_cost:1500,total:1500,paid_from:'drawer',receipt:'no-receipt',approval_reason:'اعتماد صرف — الفلوس لسه في الدرج'};
  let h=pw.SSMPDPharmacyBuy._t.reviewHtml({purchases:[row],limit:500,can_spend_approve:false});
  assert.doesNotMatch(h,/data-phb-ok/,'stock manager: no approve on drawer money');assert.match(h,/data-phb-fin-only/);assert.match(h,/مستني اعتماد الصرف — الفلوس لسه في الدرج/);assert.match(h,/data-phb-money-note/);
  h=pw.SSMPDPharmacyBuy._t.reviewHtml({purchases:[row],limit:500,can_spend_approve:true});assert.match(h,/data-phb-ok="p1"/,'finance reviewer: approve');
  h=pw.SSMPDPharmacyBuy._t.reviewHtml({purchases:[Object.assign({},row,{money_pending:false})],limit:500,can_spend_approve:false});assert.match(h,/data-phb-ok="p1"/,'other purchases unchanged for a stock manager');
  dom.window.close();P.window.close();}
 console.log('PASS spend approval over 1000 UI 1440/1024/390: reception rule + hint + pending card + cancel, ✕ sends nothing; FM approve/reject (sheet ✕), own pending without buttons, threshold read-only; super admin edits it; accountant no buttons; inbox title/details/receipt/✕/existing RPC');
 }finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exit(1);});
