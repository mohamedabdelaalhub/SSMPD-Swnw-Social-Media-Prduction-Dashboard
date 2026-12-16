// Inventory screens as cards (help 380) in a real browser with the REAL render-inventory.js + accounts-cards.js: store keeper (can_manage + cost) vs a nurse who only receives (can_manage:false, can_see_cost:false).
// The nurse never sees a purchase price/average cost/stock value anywhere; the store keeper's cards carry them; the real buttons (تعديل / موافقة / رفض / مرحلة الطلب / إدخال الجرد (عدّ أعمى)) work from inside the cards; the original tables stay in the DOM.
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),http=require('http');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const page_html=(role)=>`<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/inventory.css"><link rel="stylesheet" href="/assets/css/accounts-cards.css"></head><body><div id="r"></div><script>
window.calls=[];var ROLE=${JSON.stringify(role)};var mgr=ROLE==='keeper';
var items=[];for(var k=1;k<=6;k++)items.push({id:'i'+k,sku:'S'+k,name:'صنف '+k,category:'مستلزمات',base_unit:'قطعة',units_per_pack:10,minimum_quantity:5,on_hand:k===1?3:50,available:50,current_average_cost:7.77,highest_purchase_cost:7.77,current_sale_price:11.5,markup_percent:48,track_lots:false});
var snap={items:items,requests:[{id:'r1',request_type:'purchase',status:'pending',requester_id:'other',requester_name:'مازن',supplier_name:'مورد النور',requested_at:new Date().toISOString(),lines:[{item_id:'i2',item_name:'صنف 2',quantity:20,package_cost:77.7,requested_unit_cost:7.77,received_quantity:0,fulfilled_quantity:0}]}],
movements:[],counts:[{id:'c1',title:'جرد نوفمبر',assignee_name:'ندى',assigned_to:'a1',due_at:new Date().toISOString(),status:'open',lines:[{counted_quantity:null,system_quantity:5}]}],alerts:[],schedules:[{id:'s1',title:'جرد دوري',assignee_name:'ندى',cadence_days:30,next_due_at:new Date().toISOString()}],lots:[],suppliers:[],supplier_invoices:mgr?[{supplier_name:'مورد النور',reference:'INV-1',invoice_date:'2026-11-24',invoice_total:7.77,document_url:null}]:[],
can_manage:mgr,can_see_cost:mgr?undefined:false,me:'a1'};
window.SSMPDAuth={currentAdmin:{id:'a1'}};window.SSMPDRoles={canModuleAction:function(){return true},canSeeTab:function(){return true}};
window.SSMPDDb={taskPeople:function(){return Promise.resolve([{id:'a1',name:'ندى'}])},client:{rpc:function(n,a){calls.push([n,a]);return Promise.resolve({data:n==='inventory_snapshot'?snap:(n==='inventory_request_detail'?{id:'r1aaaaaaaa',request_type:'purchase',status:'pending',requester_name:'مازن',supplier_name:'مورد',lines:[]}:null),error:null});}}};
</script><script src="/assets/js/inventory/inventory-batch-dates.js"></script><script src="/assets/js/inventory/inventory-tracking.js"></script><script src="/assets/js/finance/accounts-cards.js"></script><script src="/assets/js/inventory/render-inventory.js"></script><script>SSMPDRenderInventory.render(document.getElementById('r'))</script></body></html>`;
(async()=>{
const server=http.createServer((req,res)=>{const url=decodeURIComponent(req.url.split('?')[0]);if(url==='/k'||url==='/n'){res.setHeader('content-type','text/html');return res.end(page_html(url==='/k'?'keeper':'nurse'));}const f=path.join(root,url);if(!f.startsWith(root)||!fs.existsSync(f)||fs.statSync(f).isDirectory()){res.statusCode=404;return res.end('');}res.end(fs.readFileSync(f));}).listen(0);await new Promise(r=>server.on('listening',r));
const port=server.address().port,browser=await chromium.launch({args:['--no-sandbox']});
try{for(const [who,path0] of [['keeper','/k'],['nurse','/n']]){const page=await browser.newPage({viewport:{width:1280,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 const groups={overview:'overview',items:'stock',requests:'operations',counts:'stocktakes',reports:'reporting'};
 async function go(view){if(view==='overview'){await page.click('[data-group="overview"]');return;}if(!await page.locator('[data-view="'+view+'"]').count())await page.click('[data-group="'+groups[view]+'"]');await page.click('[data-view="'+view+'"]');await page.waitForTimeout(80);}
 await page.goto('http://localhost:'+port+path0);await page.waitForSelector('.inv-kpi');await page.waitForTimeout(80);
 const text=async()=>await page.locator('#r').textContent(),NOCOST=/متوسط التكلفة|7\.77|قيمة المخزون بالتكلفة|ربح مبيعات|سعر شراء/;
 // overview: search box + cards over the summary table; the KPIs stay
 assert.ok(await page.locator('[data-ac-card]').count()>0,who+': overview cards');assert.ok(await page.locator('.inv-kpi').count()>=5,who+': KPIs untouched');
 // items
 await go('items');assert.ok(await page.locator('[data-ac-card]').count()===6,who+': 6 item cards');assert.ok(await page.locator('.ac-sum').count()===1);assert.equal(await page.locator('[data-inv-table]').first().isHidden(),true,'original table hidden');assert.ok(await page.locator('[data-inv-table]').count()>=1,'original table kept');
 if(who==='keeper'){assert.match(await text(),/7\.77/,'keeper sees the cost');await page.click('.ac-cards [data-edit-item="i1"]');assert.ok(await page.locator('.inv-modal').count()===1,'تعديل from the card opens the item editor');await page.click('.inv-modal [data-cancel]');
   assert.ok(await page.locator('.ac-cards [data-writeoff="i1"]').count()===1,'تسجيل هالك in the card');}
 else{assert.ok(!NOCOST.test(await text()),'nurse: no cost anywhere on items');assert.equal(await page.locator('[data-edit-item],[data-writeoff]').count(),0,'nurse: no edit/waste buttons');}
 // search by typing
 await page.fill('[data-ac-search]','صنف 3');assert.equal(await page.locator('[data-ac-card]:not([hidden])').count(),1,who+': search');await page.fill('[data-ac-search]','');
 // requests
 await go('requests');assert.ok(await page.locator('[data-ac-card]').count()>=1,who+': request card');
 if(who==='keeper'){assert.match(await text(),/سعر شراء/,'keeper sees the purchase price in the request line');
   await page.click('.ac-cards [data-open-request="r1"]');await page.waitForFunction(()=>calls.some(c=>c[0]==='inventory_request_detail'));
   await page.click('.modal-close');await page.click('.ac-cards [data-review="r1"][data-approve="0"]');assert.ok(await page.locator('.inv-modal').count()===1,'رفض opens the reason modal');await page.click('.inv-modal [data-cancel]');}
 else assert.ok(!NOCOST.test(await text()),'nurse: no purchase price on requests');
 // counts: blind count button works from the card
 await go('counts');assert.ok(await page.locator('[data-ac-card]').count()>=2,who+': count + schedule cards');await page.click('.ac-cards [data-enter-count="c1"]');assert.ok(await page.locator('.inv-modal').count()===1,who+': «إدخال الجرد (عدّ أعمى)» opens from the card');
 await page.click('.inv-modal [data-cancel]');
 if(who==='nurse')assert.ok(!NOCOST.test(await text()),'nurse: no cost on counts');
 assert.deepEqual(errors,[],who+': no page errors');await page.close();}
console.log('PASS inventory cards: overview/items/requests/counts for a store keeper (cost + buttons) and a receive-only nurse (no cost, no manage buttons).');
}finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exit(1);});
