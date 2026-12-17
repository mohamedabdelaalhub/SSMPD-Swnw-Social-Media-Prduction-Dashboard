// «خدمات مفتوحة عندك» in real Chromium at 390 px (owner 2026-12-17, mockup #1542): no sideways scroll, ✕ visible, every button clicked.
const {chromium}=require('playwright'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:390,height:780}});const errs=[];p.on('pageerror',e=>errs.push(e.message));
 await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body></body></html>');
 await p.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-got-money.js','utf8')});
 await p.evaluate(()=>{window.SSMPDAuth={currentAdmin:{id:'me'}};const t=new Date(Date.now()-3600e3).toISOString();
  window.__c={data:{visits:[{id:'v1',patient_id:'p1',status:'open',opened_by:'me',opened_at:t},{id:'v2',patient_id:'p2',status:'open',opened_by:'me',opened_at:t}],
   orders:[{id:'o1',visit_id:'v1',status:'ordered',price:450,quantity:1,discount:0,snapshot:{name:'جلسة ليزر طويلة الاسم جدا لاختبار الالتفاف'}},{id:'o2',visit_id:'v2',status:'ordered',price:320,quantity:1,discount:0,snapshot:{name:'حقنة + محلول'}}],
   invoices:[],patients:[{id:'p1',file_no:'1042',credit:0},{id:'p2',file_no:'2210',credit:0}],payments:[],shifts:[{status:'open',cashier_id:'me',opened_at:new Date(Date.now()-5*3600e3).toISOString()}]}};
  window.__went=0;window.SSMPDGotMoney.beforeHandover(()=>window.__went++,window.__c);});
 assert.equal(await p.locator('[data-gm-row]').count(),2);
 const sw=await p.evaluate(()=>document.documentElement.scrollWidth);assert(sw<=390,'no sideways scroll: '+sw);
 assert(await p.locator('[data-gm-close]').isVisible(),'✕ visible');
 await p.click('[data-gm-not="v1"]');assert.match(await p.textContent('[data-gm-row="v1"] .gm-ans'),/ماتدفعتش لسه/);
 await p.click('[data-gm-go]');assert.equal(await p.evaluate(()=>window.__went),1);
 await p.evaluate(()=>window.SSMPDGotMoney.beforeHandover(()=>window.__went++,window.__c));await p.click('[data-gm-close]');assert.equal(await p.locator('[data-gm-open]').count(),0);
 await p.evaluate(()=>{window.__c.data.open_services_block=true;window.SSMPDGotMoney.beforeHandover(()=>window.__went++,window.__c);});
 assert(await p.isDisabled('[data-gm-go]'));await p.click('[data-gm-not="v1"]');await p.click('[data-gm-not="v2"]');assert(!(await p.isDisabled('[data-gm-go]')));
 await p.click('[data-gm-go]');assert.equal(await p.evaluate(()=>window.__went),2);
 assert.deepEqual(errs,[]);await b.close();console.log('PASS got-money Chromium 390: list fits, ✕, «ماتدفعتش لسه», «كمّل التسليم» soft and hard.');
})().catch(e=>{console.error(e);process.exit(1);});
