// «فصل الأرقام المالية» PR4 (owner answer 5: amounts follow the finance role, not the store-manager flag) — REAL render-inventory.js
// in a real browser for a store keeper WITHOUT a finance role: the server (20261205230000) sends can_manage:true, can_see_cost:false
// and no average / highest / movement cost, profit or invoice total. Was: Inventory screens as cards (help 380) in a real browser with the REAL render-inventory.js + accounts-cards.js: store keeper (can_manage + cost) vs a nurse who only receives (can_manage:false, can_see_cost:false).
// The nurse never sees a purchase price/average cost/stock value anywhere; the store keeper's cards carry them; the real buttons (تعديل / موافقة / رفض / مرحلة الطلب / إدخال الجرد (عدّ أعمى)) work from inside the cards; the original tables stay in the DOM.
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),http=require('http');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const page_html=(role)=>`<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/inventory.css"><link rel="stylesheet" href="/assets/css/accounts-cards.css"></head><body><div id="r"></div><script>
window.calls=[];var ROLE=${JSON.stringify(role)};var mgr=ROLE==='keeper';
var items=[];for(var k=1;k<=6;k++)items.push({id:'i'+k,sku:'S'+k,name:'صنف '+k,category:'مستلزمات',base_unit:'قطعة',units_per_pack:10,minimum_quantity:5,on_hand:k===1?3:50,available:50,current_average_cost:7.77,highest_purchase_cost:7.77,current_sale_price:11.5,markup_percent:48,track_lots:false});
var snap={items:items,requests:[{id:'r1',request_type:'purchase',status:'pending',requester_id:'other',requester_name:'مازن',supplier_name:'مورد النور',requested_at:new Date().toISOString(),lines:[{item_id:'i2',item_name:'صنف 2',quantity:20,package_cost:77.7,requested_unit_cost:7.77,received_quantity:0,fulfilled_quantity:0}]}],
movements:[],counts:[{id:'c1',title:'جرد نوفمبر',assignee_name:'ندى',assigned_to:'a1',due_at:new Date().toISOString(),status:'open',lines:[{counted_quantity:null,system_quantity:5}]}],alerts:[],schedules:[{id:'s1',title:'جرد دوري',assignee_name:'ندى',cadence_days:30,next_due_at:new Date().toISOString()}],lots:[],suppliers:[],supplier_invoices:mgr?[{supplier_name:'مورد النور',reference:'INV-1',invoice_date:'2026-11-24',invoice_total:7.77,document_url:null}]:[],
can_manage:mgr,can_see_cost:false,me:'a1'};
items.forEach(function(i){delete i.current_average_cost;delete i.highest_purchase_cost;i.reference_purchase_price=7;});snap.requests[0].lines.forEach(function(l){delete l.package_cost;delete l.requested_unit_cost;});snap.supplier_invoices.forEach(function(r){delete r.invoice_total;});
window.SSMPDAuth={currentAdmin:{id:'a1'}};window.SSMPDRoles={canModuleAction:function(){return true},canSeeTab:function(){return true}};
window.SSMPDDb={taskPeople:function(){return Promise.resolve([{id:'a1',name:'ندى'}])},client:{rpc:function(n,a){calls.push([n,a]);return Promise.resolve({data:n==='inventory_snapshot'?snap:(n==='inventory_request_detail'?{id:'r1aaaaaaaa',request_type:'purchase',status:'pending',requester_name:'مازن',supplier_name:'مورد',lines:[]}:null),error:null});}}};
</script><script src="/assets/js/inventory/inventory-batch-dates.js"></script><script src="/assets/js/inventory/inventory-tracking.js"></script><script src="/assets/js/finance/accounts-cards.js"></script><script src="/assets/js/inventory/render-inventory.js"></script><script>SSMPDRenderInventory.render(document.getElementById('r'))</script></body></html>`;
(async()=>{
const server=http.createServer((req,res)=>{const url=decodeURIComponent(req.url.split('?')[0]);if(url==='/k'){res.setHeader('content-type','text/html');return res.end(page_html('keeper'));}const f=path.join(root,url);if(!f.startsWith(root)||!fs.existsSync(f)||fs.statSync(f).isDirectory()){res.statusCode=404;return res.end('');}res.end(fs.readFileSync(f));}).listen(0);await new Promise(r=>server.on('listening',r));
const port=server.address().port,browser=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});
try{const page=await browser.newPage({viewport:{width:1280,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 const groups={overview:'overview',items:'stock',requests:'operations',counts:'stocktakes',reports:'reporting'};
 async function go(view){if(!await page.locator('[data-view="'+view+'"]').count())await page.click('[data-group="'+groups[view]+'"]');await page.click('[data-view="'+view+'"]');await page.waitForTimeout(80);}
 await page.goto('http://localhost:'+port+'/k');await page.waitForSelector('.inv-kpi');await page.waitForTimeout(80);
 const text=async()=>await page.locator('#r').textContent(),NOCOST=/متوسط التكلفة|7\.77|قيمة المخزون بالتكلفة|ربح مبيعات|سعر شراء|NaN/;
 assert.ok(await page.locator('.inv-kpi').count()>=3,'counts KPIs stay');assert.ok(!NOCOST.test(await text()),'overview: no stock value / realized profit');
 await go('items');assert.equal(await page.locator('[data-ac-card]').count(),6,'6 item cards');assert.ok(!NOCOST.test(await text()),'items: no average cost column');assert.match(await text(),/11\.5/,'sale price stays');
 await page.click('.ac-cards [data-edit-item="i1"]');assert.equal(await page.locator('.inv-modal').count(),1,'«تعديل» opens the item editor');
 assert.equal(await page.inputValue('.inv-modal [name="markup"]'),'48','markup (a percentage) still filled — not wiped on save');
 await page.click('.inv-modal [data-cancel]');assert.equal(await page.locator('.inv-modal').count(),0,'cancel closes the editor');
 assert.ok(await page.locator('.ac-cards [data-writeoff="i1"]').count()===1,'«تسجيل هالك» stays');
 await go('requests');assert.ok(await page.locator('[data-ac-card]').count()>=1,'request card');assert.ok(!NOCOST.test(await text()),'requests: no purchase price');
 const inv=await page.locator('tr',{hasText:'INV-1'}).first().textContent();assert.ok(inv.includes('—')&&!inv.includes('غير مسجل'),'supplier invoice total «—» (not «غير مسجل»)');
 await page.click('.ac-cards [data-review="r1"][data-approve="0"]');assert.equal(await page.locator('.inv-modal').count(),1,'«رفض» still opens');await page.click('.inv-modal [data-cancel]');
 await go('counts');await page.click('.ac-cards [data-enter-count="c1"]');assert.equal(await page.locator('.inv-modal').count(),1,'blind count opens');await page.click('.inv-modal [data-cancel]');
 assert.deepEqual(errors,[],'no page errors');await page.close();
console.log('money-scope-inventory-keeper-dom: ok');
}finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exit(1);});
