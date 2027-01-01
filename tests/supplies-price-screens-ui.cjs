// ci:fast
// The three supplies price screens in a real browser with a stand-in server: the piece cost, what is sent, approve one /
// all with confirm, the box-price warning, ← and ✕, nothing before the migration, no sideways scroll at 390 / 360.
// SPR_SHOTS=<folder> also writes screenshots (invented data).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('playwright');
const root=path.resolve(__dirname,'..'),shots=process.env.SPR_SHOTS;
(async()=>{
 const css=[...fs.readFileSync(root+'/index.html','utf8').matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]).concat('assets/css/inventory-supplies-price.css');
 const html=`<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${css.map(c=>`<link rel="stylesheet" href="${c}">`).join('')}</head><body><nav id="tabs-bar"></nav><div><button type="button" data-inv-direct-invoice>فاتورة مورد مباشرة</button></div></body></html>`;
 const browser=await chromium.launch(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{});
 try{for(const width of [390,1280,360]){
  const page=await browser.newPage({viewport:{width,height:width>600?900:844},deviceScaleFactor:2}),errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.route('http://spr.test/**',r=>{const u=decodeURIComponent(new URL(r.request().url()).pathname);if(u==='/')return r.fulfill({contentType:'text/html; charset=utf-8',body:html});
   const f=path.join(root,u);return fs.existsSync(f)?r.fulfill({path:f}):r.fulfill({status:404,body:''});});
  await page.goto('http://spr.test/');
  const stub=missing=>page.evaluate(missing=>{window.calls=[];const list=[
    {id:'r1',item_id:'i1',name:'سرنجة تجريبية 5 سم',unit:'قطعة',per_big:100,quantity:500,created_at:'2026-12-29T09:00:00Z',by_name:'أمين مخزن تجريبي',current_price:5,cost:2.4,last_cost:2.4,dental:false,percent:150,suggested_price:6},
    {id:'r2',item_id:'i2',name:'كانيولا تجريبية',unit:'قطعة',quantity:200,created_at:'2026-12-29T09:00:00Z',by_name:'أمين مخزن تجريبي',current_price:0,cost:14,last_cost:14,dental:false,percent:100,suggested_price:28},
    {id:'r3',item_id:'i3',name:'جهاز قياس تجريبي',unit:'قطعة',quantity:4,created_at:'2026-12-28T09:00:00Z',by_name:'أمين مخزن تجريبي',current_price:350,cost:260,last_cost:260,dental:false,percent:40,suggested_price:364},
    {id:'r4',item_id:'i4',name:'قفاز تجريبي (سعر علبة)',unit:'قطعة',quantity:10,created_at:'2026-12-28T09:00:00Z',by_name:'أمين مخزن تجريبي',current_price:3,cost:120,last_cost:120,dental:false,percent:75,suggested_price:210}];
   window.SSMPDMoney||(window.SSMPDMoney=null);
   window.SSMPDDb={client:{rpc:(name,args)=>{window.calls.push([name,args]);
    if(missing)return Promise.resolve({error:{code:'PGRST202',message:'not found'}});
    if(name==='inventory_pricing_list')return Promise.resolve({data:[{id:'i1',sale_price:5,pricing_kind:'fixed'}]});
    if(name==='inventory_direct_invoice')return Promise.resolve({data:args.p_action==='context'?{suppliers:[{id:'s1',name:'مورد تجريبي'}],locations:[{id:'l1',name:'المخزن المركزي'}],items:[{id:'i1',name:'سرنجة تجريبية 5 سم',unit:'قطعة',units_per_pack:100,track_lots:false}]}:{}});
    if(args.p_action==='pack')return Promise.resolve({data:{saved:true}});
    if(args.p_action==='count')return Promise.resolve({data:{count:list.length}});
    if(args.p_action==='list')return Promise.resolve({data:JSON.parse(JSON.stringify(list))});
    for(const i of args.p_payload.items)list.splice(list.findIndex(r=>r.id===i.id),1);return Promise.resolve({data:{approved:args.p_payload.items.length}});}}};
   window.SSMPDAuth={currentAdmin:{id:'a1',role:'financial_manager'}};},missing);
  for(const f of ['assets/js/money-format.js','assets/js/toast.js'])await page.addScriptTag({url:'http://spr.test/'+f});
  await stub(true);await page.addScriptTag({url:'http://spr.test/assets/js/inventory/inventory-supplies-price.js'});await page.waitForTimeout(200);
  assert.equal(await page.locator('[data-spr-bar],[data-spr-purchase]').count(),0,'before the migration: nothing shown');
  await page.evaluate(()=>{delete window.SSMPDSupplyPrices;});await stub(false);await page.addScriptTag({url:'http://spr.test/assets/js/inventory/inventory-supplies-price.js?2'});
  await page.locator('[data-spr-bar]').waitFor();await page.evaluate(()=>document.fonts.ready);
  const shot=async n=>{const o=await page.evaluate(()=>{const dl=[...document.querySelectorAll('dialog[open]')].pop(),vw=document.documentElement.clientWidth;if(!dl)return[];
     return [...dl.querySelectorAll('*')].filter(e=>{const r=e.getBoundingClientRect();return r.width&&(r.left<-1||r.right>vw+1)}).map(e=>e.className||e.tagName)});assert.deepEqual(o,[],n+' '+width+': nothing outside the screen');
    if(shots&&width!==360)await page.screenshot({path:`${shots}/${n}-${width}.png`});};
  /* 1) purchase */
  await page.click('[data-spr-purchase]');await page.locator('[name=item]').fill('سرنجة تجريبية 5 سم');await page.locator('[name=item]').dispatchEvent('change');
  assert.equal(await page.inputValue('[name=per]'),'100');await page.fill('[name=boxes]','5');await page.fill('[name=price]','240');
  assert.equal(await page.textContent('[data-spr-piece]'),'2.40');await page.selectOption('[name=supplier]','s1');await page.fill('[name=reference]','تجربة-1');
  await shot('1-purchase-price');
  await page.click('[data-spr-save]');await page.waitForFunction(()=>window.calls.some(c=>c[1]&&c[1].p_action==='save'));
  const sent=await page.evaluate(()=>window.calls.find(c=>c[1]&&c[1].p_action==='save')[1].p_payload.lines[0]);
  assert.deepEqual([sent.quantity,sent.package_cost],[500,240]);
  await page.waitForFunction(()=>window.calls.some(c=>c[1]&&c[1].p_action==='pack'));assert.equal(await page.evaluate(()=>window.calls.find(c=>c[1]&&c[1].p_action==='pack')[1].p_payload.per_big),100,'box size recorded');
  await page.locator('dialog.spr-full [data-spr-close][aria-label="رجوع"]').click();assert.equal(await page.locator('dialog[open]').count(),0,'← closes');
  /* 2) alert */
  await page.click('[data-spr-open]');await page.locator('[data-spr-price]').waitFor();await shot('2-pricing-alert');
  await page.click('[data-spr-price]');await page.locator('[data-spr-item="r1"]').waitFor();
  /* 3) sale price */
  const first=page.locator('[data-spr-item="r1"]');
  assert.equal(await first.locator('[data-spr-val]').inputValue(),'150');assert.match(await page.textContent('[data-spr-item="r4"] [data-spr-warn]'),/للوحدة الكبيرة \(العلبة\) وسعر البيع للوحدة الصغيرة/);assert.match(await first.textContent(),/العلبة = 100/);
  await shot('3-sale-price');
  if(shots&&width!==360){await page.setViewportSize({width,height:width>600?1300:2700});await page.screenshot({path:`${shots}/3-sale-price-all-${width}.png`});await page.setViewportSize({width,height:width>600?900:844});}
  await first.locator('[data-spr-val]').fill('10');assert.match(await first.locator('[data-spr-res]').textContent(),/2\.75/);await first.locator('[data-spr-val]').fill('150');
  await first.locator('[data-spr-mode=fixed]').click();await page.locator('[data-spr-item="r1"] [data-spr-val]').fill('2');
  await page.locator('[data-spr-item="r1"] [data-spr-approve]').click();await page.locator('dialog.spr-win [data-spr-ok]').waitFor();
  assert.equal((await page.evaluate(()=>window.calls.filter(c=>c[1]&&c[1].p_action==='approve'))).length,0,'below cost asks first');
  await page.locator('dialog.spr-win [data-spr-close][aria-label="قفل"]').click();await page.locator('[data-spr-item="r1"] [data-spr-mode=percent]').click();
  await page.click('[data-spr-allbtn]');await page.locator('dialog.spr-win [data-spr-ok]').waitFor();await shot('3b-approve-all-confirm');
  await page.click('dialog.spr-win [data-spr-ok]');await page.waitForFunction(()=>window.calls.some(c=>c[1]&&c[1].p_action==='approve'));
  const items=await page.evaluate(()=>window.calls.find(c=>c[1]&&c[1].p_action==='approve')[1].p_payload.items);
  assert.deepEqual(items.map(i=>[i.id,i.mode,i.percent,i.cost]),[['r1','percent',150,2.4],['r2','percent',100,14],['r3','percent',40,260]],'the box-looking one is left out');
  await page.waitForFunction(()=>document.querySelectorAll('[data-spr-item]').length===1);
  await page.locator('dialog.spr-full [data-spr-close][aria-label="قفل"]').click();assert.equal(await page.locator('dialog[open]').count(),0,'✕ closes');
  assert.deepEqual(errors,[]);await page.close();
 }}finally{await browser.close();}
 console.log('PASS supplies price screens UI');
})().catch(e=>{console.error(e);process.exit(1);});
