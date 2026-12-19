// ci:fast
// «هدية من شركة (بدون مقابل)» in a REAL browser (jsdom does not cascade author CSS against [hidden]): the real finance-asset-choice.js +
// finance-cash.css; the gift rows (donor, typed name, value hint, letter ref) show only for a gift, the typed name only for a company
// not in the list, «مصروف» is locked, and every other funding looks as before. Fake data, RPC stubbed (the real one is pressed in
// tests/asset-gift-dom.cjs). DOC_QA=1 saves the owner's screenshots (desktop + mobile).
const {chromium}=require('playwright'),fs=require('fs'),assert=require('node:assert/strict');
const OUT='docs/ui-references/mockups/20261219-asset-gift/';
(async()=>{
  const b=await chromium.launch();
  for(const vp of [{n:'desktop',width:1280,height:900},{n:'mobile',width:390,height:1700}]){
    const p=await b.newPage({viewport:{width:vp.width,height:vp.height},deviceScaleFactor:process.env.DOC_QA?2:1});
    const errs=[];p.on('pageerror',e=>errs.push(e.message));
    await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><style>'+fs.readFileSync('assets/css/finance-cash.css','utf8')+'</style></head><body></body></html>');
    await p.evaluate(()=>{window.SSMPDDb={client:{rpc:async()=>({error:null,data:{can_create:true,suppliers:[{id:'s1',name:'شركة النور للأجهزة الطبية'},{id:'s2',name:'مؤسسة الأمل للتوريدات'}],
      types:[{id:'t1',name:'جهاز رسم قلب',life_years:6}],expense_accounts:[{code:'05040201',name:'مصاريف مستلزمات طبية'}]}})}};});
    for(const f of ['finance-supplier-invoices','finance-asset-choice'])await p.addScriptTag({content:fs.readFileSync('assets/js/finance/'+f+'.js','utf8')});
    await p.evaluate(()=>{window.SSMPDAssetChoice.setData({active_shifts:[{id:'sh1',register_name:'خزينة تجريبية'}]});window.SSMPDAssetChoice.open();});
    await p.waitForSelector('.asch-back [data-fund]');
    const shown=sel=>p.$eval('.asch-back '+sel,e=>getComputedStyle(e).display!=='none'&&e.getBoundingClientRect().height>0);
    const set=(sel,v)=>p.$eval('.asch-back '+sel,(e,v)=>{e.value=v;e.dispatchEvent(new Event('input'));e.dispatchEvent(new Event('change'));},v);
    for(const f of ['supplier','cash','bank']){await set('[data-fund]',f);
      for(const g of ['[data-donor]','[data-donor-name]','[data-gref]','small[data-row="gift"]']) assert.equal(await shown(g),false,f+': '+g+' hidden');
      assert.equal(await p.$eval('.asch-back [data-ch="expense"]',e=>e.disabled),false);}
    await p.click('.asch-back [data-ch="expense"]');await set('[data-fund]','gift');
    assert.equal(await shown('[data-part="expense"]'),false,'a gift switches back to asset');assert.equal(await shown('.asch-rate'),true);
    assert.equal(await p.$eval('.asch-back [data-ch="expense"]',e=>e.disabled),true);
    for(const g of ['[data-donor]','[data-gref]','small[data-row="gift"]']) assert.equal(await shown(g),true,'gift: '+g+' shown');
    assert.equal(await shown('[data-donor-name]'),false);assert.equal(await shown('[data-row="supplier"]'),false);assert.equal(await shown('[data-row="cash"]'),false);
    await set('[data-donor]','');assert.equal(await shown('[data-donor-name]'),true,'company not in the list → type its name');
    await set('[data-donor]','s1');await set('[data-name]','جهاز رسم قلب (ECG)');await set('[data-cost]','45000');await set('[data-gref]','خطاب 2026/118');await set('[data-type]','t1');
    assert.match(await p.$eval('.asch-back [data-post]',e=>e.textContent),/Cr أصول مهداة/);
    if(process.env.DOC_QA){fs.mkdirSync(OUT,{recursive:true});await p.locator('.asch-back .sinv').screenshot({path:OUT+'asset-gift-built-'+vp.n+'.png'});}
    await p.click('.asch-back [data-asch-close]');assert.equal(await p.$('.asch-back'),null,'✕ closes');
    assert.deepEqual(errs,[]);await p.close();
  }
  await b.close();console.log('asset-gift-ui: OK');
})().catch(e=>{console.error(e);process.exit(1);});
