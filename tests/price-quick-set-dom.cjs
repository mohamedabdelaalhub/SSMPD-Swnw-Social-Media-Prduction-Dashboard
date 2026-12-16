// ci:fast
// «تعديل سعر سريع» screen layer (assets/js/contracts/price-quick-set.js), real Chromium. The RPCs are stubbed per role exactly as the
// server answers them (public.price_quick_context → {allowed:false} for anyone but a super admin; the server-side role check itself is
// in tests/price-quick-set-sql.cjs and the live dry-run). Checks: a super admin sees the button above the price lists (and the history);
// a reception / financial-manager login sees NO button; the window opens, has ✕ that closes it, the service picker is searchable by
// typing (rule 12), shows the current price, saves through price_quick_set with the right arguments and refreshes the history; the
// error from the server is shown inside the window; a non-center scope (a contract category) gets no button.
const {chromium}=require('playwright'),fs=require('fs'),assert=require('node:assert/strict');
// pick through the select's value + change, as select-search does after a typed choice
const pick=(p,v)=>p.evaluate(v=>{const s=document.querySelector('[data-qp-service]');s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},v);
const SRC=fs.readFileSync('assets/js/contracts/price-quick-set.js','utf8');
const MONEY=fs.readFileSync('assets/js/money-format.js','utf8');
const SEL=fs.existsSync('assets/js/select-search.js')?fs.readFileSync('assets/js/select-search.js','utf8'):'';
const services=Array.from({length:12},(_,i)=>({id:'s'+i,name:i===3?'إزالة زوائد جلدية كبيرة':'خدمة رقم '+i,code:'00000'+(10+i),category:'جلدية',price:100+i,discounted:i===5}));
function page(role){return `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main><div id="wrap"><div id="host"></div></div></main>
<script>window.__calls=[];window.__role=${JSON.stringify(role)};let hist=[];
window.SSMPDToast={show:(m)=>{window.__toast=m;}};
window.SSMPDWorkforceUtils={rpc:async(name,args)=>{window.__calls.push([name,args]);
  if(name==='price_quick_context')return window.__role==='super_admin'?{allowed:true,list_id:'L1',list_name:'قائمة أسعار سونو',today:'2026-12-16',services:${JSON.stringify(services)},history:hist}:{allowed:false};
  if(name==='price_quick_set'){if(window.__role!=='super_admin')throw new Error('تعديل السعر السريع للسوبر أدمن بس');if(args.p_price===1)throw new Error('السعر الجديد زي الحالي (1)');
    hist=[{at:'2026-12-16T10:00:00Z',by:'المالك',service:'إزالة زوائد جلدية كبيرة',old:103,new:args.p_price,reason:args.p_reason}];return {service_id:args.p_service,name:'إزالة زوائد جلدية كبيرة',old:103,new:args.p_price,item:'updated'};}
  throw new Error('unexpected '+name);}};
window.SSMPDContractPrices={render:function(el,scope){el.innerHTML='<p>قوائم الأسعار ('+scope+')</p>';},label:()=>'',can:()=>true};
</script></body></html>`;}
(async()=>{
  const b=await chromium.launch();
  try{
    // super admin
    let p=await b.newPage();await p.setContent(page('super_admin'));
    if(SEL)await p.addScriptTag({content:SEL});await p.addScriptTag({content:MONEY});await p.addScriptTag({content:SRC});
    await p.evaluate(()=>window.SSMPDContractPrices.render(document.getElementById('host'),'center'));
    await p.waitForSelector('[data-qp-open]');
    assert.equal(await p.textContent('[data-qp-open]'),'تعديل سعر سريع','super admin sees the button');
    assert.ok(await p.$('[data-qp-empty]'),'empty history shown');
    // re-render does not duplicate the bar
    await p.evaluate(()=>window.SSMPDContractPrices.render(document.getElementById('host'),'center'));await p.waitForTimeout(100);
    assert.equal(await p.$$eval('[data-quick-price]',x=>x.length),1,'one bar after a re-render');
    // ✕ closes
    await p.click('[data-qp-open]');await p.waitForSelector('[data-qp-form]');
    await p.click('header [data-qp-close]');assert.equal(await p.$('[data-qp-form]'),null,'✕ closes the window');
    // open, pick by typing, see current price, save
    await p.click('[data-qp-open]');await p.waitForSelector('[data-qp-form]');
    await pick(p,'s5');
    assert.match(await p.textContent('[data-qp-current]'),/خصم/,'a discounted line is flagged');
    const searchInput=await p.$('.wp-modal input[type=search], .wp-modal .ss-input, .wp-modal [data-ss-input]');
    if(searchInput){await searchInput.fill('زوائد');await p.waitForTimeout(150);
      const visible=await p.$$eval('.wp-modal select[data-qp-service] option',o=>o.filter(x=>!x.hidden&&x.style.display!=='none'&&x.value).map(x=>x.textContent));
      assert.ok(visible.some(t=>t.includes('زوائد')),'typing filters the service list (rule 12)');}
    else assert.ok(SEL==='','select-search present but no search box found');
    await pick(p,'s3');
    assert.match(await p.textContent('[data-qp-current]'),/103/,'current price shown');
    // server error stays inside the window
    await p.fill('[data-qp-price]','1');await p.click('[data-qp-save]');await p.waitForFunction(()=>document.querySelector('[data-qp-error]')?.textContent);
    assert.match(await p.textContent('[data-qp-error]'),/زي الحالي/,'server message shown in the window');
    await p.fill('[data-qp-price]','600');await p.fill('[data-qp-reason]','قرار المالك');await p.click('[data-qp-save]');
    await p.waitForFunction(()=>!document.querySelector('[data-qp-form]'));
    const set=await p.evaluate(()=>window.__calls.find(c=>c[0]==='price_quick_set'&&c[1].p_price===600));
    assert.deepEqual(set[1],{p_service:'s3',p_price:600,p_from:'2026-12-16',p_reason:'قرار المالك'},'price_quick_set arguments');
    await p.waitForSelector('[data-qp-history] li',{state:'attached'});
    assert.match(await p.textContent('[data-qp-history]'),/600/,'history refreshed');
    assert.match(await p.evaluate(()=>window.__toast),/600/,'toast');
    // a contract category scope: no button
    await p.evaluate(()=>{document.querySelectorAll('[data-quick-price]').forEach(x=>x.remove());const h=document.createElement('div');h.id='h2';document.querySelector('main').append(h);window.SSMPDContractPrices.render(h,'تأمين');});
    await p.waitForTimeout(150);assert.equal(await p.$('[data-quick-price]'),null,'no button on a contract scope');
    await p.close();
    // other roles: no button
    for(const role of ['reception','financial_manager','general_manager']){p=await b.newPage();await p.setContent(page(role));
      if(SEL)await p.addScriptTag({content:SEL});await p.addScriptTag({content:MONEY});await p.addScriptTag({content:SRC});
      await p.evaluate(()=>window.SSMPDContractPrices.render(document.getElementById('host'),'all'));await p.waitForTimeout(150);
      assert.equal(await p.$('[data-qp-open]'),null,role+' sees no button');
      assert.ok(await p.evaluate(()=>window.__calls.some(c=>c[0]==='price_quick_context')),role+': the server was asked');await p.close();}
    console.log('price-quick-set-dom: PASS');
  }finally{await b.close();}
})().catch(e=>{console.error(e);process.exit(1);});
