// ci:fast
// Browser check (Chromium, mocked RPC): «فاتورة صيدلية بسعر البيع» on the direct supplier invoice sheet (owner 2026-12-19 «موافق نبني خصم الصيدلية»).
// The server side (cost = sale × (1 − pct), fixed patient price = pharmacy price per piece, ceiling) is proved in tests/pharmacy-discount-sql.cjs.
const {chromium}=require('./helpers/page-playwright.cjs'),assert=require('node:assert/strict'),path=require('path');
const root=path.resolve(__dirname,'..'),out=process.env.SHOTS||'';
const ctx={suppliers:[{id:'s1',name:'صيدليات خارجية'}],locations:[{id:'L1',name:'رئيسي أدوية',central:true}],
 items:[{id:'i1',name:'دواء تجريبي أ',unit:'قرص',units_per_pack:20,track_lots:false},{id:'i2',name:'دواء تجريبي ب',unit:'أمبول',units_per_pack:5,track_lots:false}]};
(async()=>{const b=await chromium.launch({args:['--no-sandbox']});
for(const width of [1280,390]){const p=await b.newPage({viewport:{width,height:900}});
 await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="host"></main></body></html>');
 for(const f of ['assets/css/styles.css','assets/css/reception-minicards.css','assets/css/inventory-look.css','assets/css/reception-visit-usage.css'])await p.addStyleTag({path:path.join(root,f)});
 await p.evaluate(ctx=>{window.__calls=[];window.SSMPDToast={show:(m,k)=>window.__calls.push(['toast',m,k])};
  window.SSMPDDb={client:{rpc:(n,a)=>{window.__calls.push([n,JSON.parse(JSON.stringify(a))]);
   if(n==='inventory_direct_invoice')return Promise.resolve({data:a.p_action==='context'?ctx:{id:'r1',total:1160,supplier:'صيدليات خارجية',location:'رئيسي أدوية',pharmacy:true,sale_total:1400,items:2}});
   return Promise.resolve({data:null});}}};},ctx);
 for(const f of ['assets/js/reception/reception-minicards.js','assets/js/inventory/inventory-look.js','assets/js/inventory/inventory-direct-invoice.js'])await p.addScriptTag({path:path.join(root,f)});
 await p.evaluate(()=>window.SSMPDInventoryDirectInvoice.open());await p.waitForSelector('[data-idi]');
 assert.ok(await p.isHidden('[data-idi-pct]'),'discount field hidden for an ordinary invoice');
 await p.selectOption('[data-idi] [name="supplier"]','s1');await p.fill('[data-idi] [name="reference"]','PH-1');
 await p.check('[data-idi-pharmacy]');assert.ok(await p.isVisible('[data-idi-pct]'),'discount field shown');
 assert.equal(await p.getAttribute('[data-idi-cost]','placeholder'),'سعر البيع للعبوة');
 assert.match(await p.textContent('[data-idi-head]'),/سعر البيع للعبوة[\s\S]*الخصم[\s\S]*التكلفة علينا[\s\S]*سعر المريض/);
 // line 1: 10 packs × 100 sale, 20% off → cost 80/pack, patient price 5/piece
 await p.selectOption('[data-idi-item]','i1');await p.fill('[data-idi-packs]','10');await p.fill('[data-idi-cost]','100');await p.fill('[data-idi-pct]','20');
 assert.match(await p.textContent('[data-idi-hint]'),/التكلفة علينا للعبوة: 80/);
 await p.click('[data-idi-addline]');
 // bad discount refused
 await p.selectOption('[data-idi-item]','i2');await p.fill('[data-idi-packs]','4');await p.fill('[data-idi-cost]','100');await p.fill('[data-idi-pct]','100');await p.click('[data-idi-addline]');
 assert.match((await p.evaluate(()=>window.__calls)).filter(c=>c[0]==='toast').pop()[1],/نسبة الخصم/);
 await p.fill('[data-idi-pct]','10');await p.click('[data-idi-addline]');
 assert.equal(await p.locator('[data-idi-lines] tr').count(),2);
 assert.equal((await p.textContent('[data-idi-total]')).trim(),'1,160 ج.م','800 + 360');
 const box=await p.textContent('[data-idi-ph-box]');assert.match(box,/المكسب = الخصم: 240/);assert.match(box,/لا يُباع الصنف للمريض بأعلى من سعر الصيدلية/);
 assert.match(await p.textContent('[data-idi-lines]'),/5 ج.م للقرص/,'patient price per piece 100/20');
 // switching type with lines is refused
 await p.uncheck('[data-idi-pharmacy]').catch(()=>{});assert.ok(await p.isChecked('[data-idi-pharmacy]'),'type kept while lines exist');
 assert.ok(await p.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth+1),'no page overflow at '+width);
 if(out)await p.screenshot({path:path.join(out,'pharmacy-invoice-'+width+'.png'),fullPage:true});
 // delete a line, then save
 await p.click('[data-idi-del="1"]');assert.equal(await p.locator('[data-idi-lines] tr').count(),1);
 await p.selectOption('[data-idi-item]','i2');await p.fill('[data-idi-packs]','4');await p.fill('[data-idi-cost]','100');await p.fill('[data-idi-pct]','10');await p.click('[data-idi-addline]');
 await p.click('[data-idi-save]');await p.waitForTimeout(100);
 const calls=await p.evaluate(()=>window.__calls),pay=calls.find(c=>c[0]==='inventory_direct_invoice'&&c[1].p_action==='save')[1].p_payload;
 assert.equal(pay.pharmacy,true);assert.equal(pay.supplier_id,'s1');assert.equal(pay.lines.length,2);
 assert.deepEqual(pay.lines.map(l=>[l.item_id,l.quantity,l.package_cost,l.sale_package_price,l.discount_percent]),[['i1',200,80,100,20],['i2',20,90,100,10]]);
 assert.match(calls.filter(c=>c[0]==='toast').pop()[1],/سُجّلت فاتورة الصيدلية/);
 // rule 10: ✕ closes the sheet
 if(await p.isVisible('[data-rx-sheet="idi"] [data-rx-sheet-close]')){await p.click('[data-rx-sheet="idi"] [data-rx-sheet-close]');}
 else{await p.evaluate(()=>window.SSMPDInventoryDirectInvoice.open());await p.click('[data-rx-sheet="idi"] [data-rx-sheet-close]');}
 assert.equal(await p.locator('[data-rx-sheet="idi"]').count(),0,'✕ closes');
 await p.close();}
await b.close();console.log('PASS pharmacy-discount UI: switch, per-line sale + discount, cost/patient price, profit box, refusals, payload, ✕, 1280/390.');process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
