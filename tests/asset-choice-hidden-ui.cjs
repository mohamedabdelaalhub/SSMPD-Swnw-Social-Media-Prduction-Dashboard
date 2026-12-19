// ci:fast
// «مصروف أو أصل ثابت» display bug (found 2026-12-19 while rendering the asset-credit mockup): the screen's own CSS
// (.asch-g2 label{display:grid}, .asch-g2{display:grid}) beat the [hidden] attribute, so on live the «الوردية النقدية» field showed for
// «آجل على المورد» and the «العمر بالسنين / سبب التعديل» row showed before «تعديل المعدل» was ticked. A REAL browser (jsdom does not
// cascade author CSS against [hidden]) renders the real finance-asset-choice.js and checks the computed display of each row as the
// accountant switches «اتدفع منين» and ticks «تعديل المعدل». Fake data; the RPC is stubbed here (the real one is pressed in
// tests/asset-credit-pointer-dom.cjs and tests/asset-or-expense-dom.cjs).
const {chromium}=require('playwright'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{
  const b=await chromium.launch();const p=await b.newPage({viewport:{width:1280,height:900}});
  const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><style>'+fs.readFileSync('assets/css/finance-cash.css','utf8')+'</style></head><body></body></html>');
  await p.evaluate(()=>{window.SSMPDDb={client:{rpc:async()=>({error:null,data:{can_create:true,suppliers:[{id:'s1',name:'مورد تجريبي'}],
    types:[{id:'t1',name:'جهاز تجريبي',life_years:5}],expense_accounts:[{code:'05040201',name:'مصاريف مستلزمات طبية'}]}})}};});
  for(const f of ['finance-supplier-invoices','finance-asset-choice'])await p.addScriptTag({content:fs.readFileSync('assets/js/finance/'+f+'.js','utf8')});
  await p.evaluate(()=>{window.SSMPDAssetChoice.setData({active_shifts:[{id:'sh1',register_name:'خزينة تجريبية'}]});window.SSMPDAssetChoice.open();});
  await p.waitForSelector('.asch-back [data-fund]');
  const shown=sel=>p.$eval('.asch-back '+sel,e=>getComputedStyle(e).display!=='none'&&e.getBoundingClientRect().height>0);
  const fund=v=>p.$eval('.asch-back [data-fund]',(e,v)=>{e.value=v;e.dispatchEvent(new Event('change'));},v);
  assert.equal(await p.$eval('.asch-back [data-fund]',e=>e.value),'supplier');
  assert.equal(await shown('[data-row="cash"]'),false,'«الوردية النقدية» hidden for «آجل على المورد»');
  assert.equal(await shown('[data-row="supplier"]'),true,'supplier row shown');
  assert.equal(await shown('[data-editrow]'),false,'«العمر بالسنين / سبب التعديل» hidden before «تعديل المعدل»');
  await fund('cash');assert.equal(await shown('[data-row="cash"]'),true,'cash → shift row shown');assert.equal(await shown('[data-row="supplier"]'),false,'cash → supplier rows hidden');
  await fund('bank');assert.equal(await shown('[data-row="cash"]'),false);assert.equal(await shown('[data-row="supplier"]'),false);
  await p.check('.asch-back [data-edit]');assert.equal(await shown('[data-editrow]'),true,'ticked → edit row shown');
  await p.uncheck('.asch-back [data-edit]');assert.equal(await shown('[data-editrow]'),false);
  await p.click('.asch-back [data-ch="expense"]');assert.equal(await shown('[data-part="expense"]'),true);assert.equal(await shown('.asch-rate'),false,'expense → no rate box');
  await p.click('.asch-back [data-asch-close]');assert.equal(await p.$('.asch-back'),null,'✕ closes');
  assert.deepEqual(errs,[]);await b.close();
  console.log('asset-choice-hidden-ui: OK');
})().catch(e=>{console.error(e);process.exit(1);});
