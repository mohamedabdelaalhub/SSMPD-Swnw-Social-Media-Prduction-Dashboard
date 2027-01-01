// Owner 2026-12-29 «نفذ كل اللي وافقت عليه دينا»: «التأمين» and «عهدة المنصات» in the calm look. Screen only — real browser, real shell + CSS,
// invented data, 1280 and 390: the same figures, every button of the old screen still there with its own handler, no sideways scroll.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const QA=process.env.MSC_QA;
const html=fs.readFileSync('index.html','utf8');
const CSS=[...html.matchAll(/assets\/css\/[^"?]+\.css/g)].map(x=>x[0]);
const WANT=['latin-digits','lazy-load','finance-controls','finance-bank','finance-business','finance-reports','finance-advances','finance-treasury','accounts-cards','finance-platform-custody','finance-cash','accounting-shell','render-accounting','reception-shared','entity-claims'];
const JS=[...html.matchAll(/assets\/js\/[^"?]+\.js/g)].map(x=>x[0]).filter(f=>WANT.includes(path.basename(f,'.js')));
const FIX=`window.fixture={can_create:true,can_review:true,me:'me',closed_through:null,registers:[],shifts:[],invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],disbursements:[],suppliers:[],doctor_contracts:[],employment_contracts:[],
 insurance_claims:[{id:'k1',reference:'101',insurer:'شركة تجريبية 1',invoice_reference:'2001',amount:2400,due:2400,allowance:0},{id:'k2',reference:'102',insurer:'شركة تجريبية 2',invoice_reference:'2002',amount:1900,due:1900,allowance:200,last_classification:'credit_loss'},{id:'k3',reference:'103',insurer:'شركة تجريبية 1',invoice_reference:'2003',amount:1150,due:1000.5,allowance:0,last_classification:'contractual'}],
 insurance_actions:[{id:'a1',claim_reference:'102',kind:'credit_loss',amount:200,reference:'71',reason:'الشركة لسه ما ردتش',status:'pending',created_by:'other'},{id:'a2',claim_reference:'103',kind:'contractual',amount:150,reference:'68',reason:'فرق العقد',status:'approved',review_note:'مطابق للعقد',created_by:'me'}],
 insurance_aging:[{insurer:'شركة تجريبية 1',bucket:'0 - 30',claims:2,amount:3400.5},{insurer:'شركة تجريبية 2',bucket:'31 - 60',claims:1,amount:1900}],
 claim_tracking:[{id:'t1',reference:'102',insurer:'شركة تجريبية 2',due:1900,due_date:'2026-11-15',days_late:43,batch:'5',note:'اتبعتت تاني',next_date:'2026-12-30'},{id:'t2',reference:'101',insurer:'شركة تجريبية 1',due:2400,due_date:'2027-01-05',days_late:0,batch:'6',note:'',next_date:'2027-01-02'}]};
window.custody={configured:true,custody:{register:'عهدة المنصات',holder:'موظفة تجريبية',start_date:'2026-12-07'},me:{holder:true},shift:{id:'CS',mine:true},can_receive:true,can_return:true,can_settings:true,people:[{id:'p1',name:'موظفة تجريبية'}],
 held:[{platform:'vezeeta',label:'منصة تجريبية 1',held:400,free:300,received:600,in_transit:120,paid:200,due_after_audit:300,pending_pay:100,excess:0},{platform:'akshef',label:'منصة تجريبية 2',held:50.5,free:50.5,received:300,in_transit:60,paid:250,due_after_audit:0,pending_pay:0,excess:50.5}],
 in_transit:[{id:'h1',total:120,at:'2026-12-25T00:18:00Z',from:'موظف تجريبي',register:'خزينة تجريبية',lines:[{platform:'vezeeta',amount:120}]}],
 recent:[{kind:'in',from:'موظف تجريبي',at:'2026-12-24T23:55:00Z',amount:180},{kind:'pay',platform:'vezeeta',reference:'إيصال 41',status:'pending',at:'2026-12-23T14:10:00Z',amount:100},{kind:'out',platform:'akshef',status:'approved',at:'2026-12-18T17:00:00Z',amount:30}]};
window.calls=[];window.SSMPDAuth={currentAdmin:{id:'me',role:'accountant'}};window.SSMPDRoles={canSeeTab:()=>true,canModuleAction:()=>true,hasAnyRole:()=>false};window.SSMPDToast={show(){}};
window.SSMPDDb={financeSnapshot:async()=>JSON.parse(JSON.stringify(fixture)),listPricingSupplies:async()=>({data:[]}),listPricingServices:async()=>({data:[]}),listPricingPackages:async()=>({data:[]}),
 receptionSharedRecords:async()=>({from:'2026-12-01',to:'2026-12-28',live_enabled:true,notice:'سجلات الاستقبال المرتبطة.',appointments:[],invoices:[],payments:[],claims:[{entity_name:'شركة تجريبية 1',invoice_no:'7',amount:1150,paid:0,contractual:150,allowance:0,due:1000}]}),
 client:{rpc:async(fn,a)=>{calls.push([fn,a]);return {data:fn==='clinic_finance_platform_custody'&&a.p_action==='status'?custody:{}};}}};
window.SSMPDRenderInventory={go(){},group(){return 'overview';},render(el){el.innerHTML='';}};`;
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{for(const width of [1280,390]){
 const page=await browser.newPage({viewport:{width,height:900},deviceScaleFactor:QA?2:1}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://msc.test/**',r=>{const p=new URL(r.request().url()).pathname.slice(1);if(!p)return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'+CSS.map(f=>'<link rel="stylesheet" href="/'+f+'">').join('')+'</head><body><main id="root" style="padding:12px"></main></body></html>'});
  return fs.existsSync(p)?r.fulfill({path:p,contentType:p.endsWith('.css')?'text/css':p.endsWith('.js')?'application/javascript':'application/octet-stream'}):r.fulfill({status:404,body:''});});
 await page.goto('https://msc.test/');await page.addScriptTag({content:FIX});for(const f of JS)await page.addScriptTag({url:'/'+f});
 await page.evaluate(()=>SSMPDRenderAccounting.render(document.querySelector('#root')));await page.waitForSelector('.acs [data-acs-go]',{state:'attached'});
 const go=async id=>{if(width<861){await page.click('[data-acs-open]');await page.waitForTimeout(450);}await page.click('[data-acs-go="'+id+'"]');};
 const noSideways=async what=>{const bad=await page.evaluate(()=>[...document.querySelectorAll('.fcl *')].filter(e=>{const r=e.getBoundingClientRect();return r.width&&!e.closest('dialog')&&(r.left<-1||r.right>innerWidth+1);}).map(e=>e.tagName+'.'+e.className).slice(0,5));assert.deepEqual(bad,[],what+' '+width);assert(await page.evaluate(()=>document.scrollingElement.scrollWidth)<=width+1,what);};
 const shot=async n=>{if(QA)await page.screenshot({path:QA+'/'+n+'-'+width+'.png',fullPage:true});};
 const text=s=>page.locator(s).first().textContent();
 // ---------- التأمين
 await go('insurance');await page.waitForSelector('[data-ins] [data-ins-n="li"]:text("1")');
 assert(!(await page.locator('.fc-filters').isVisible()),'the period form gives way to the head');
 assert.match(await text('[data-ins] .calm-hero'),/5,300\.50/);assert.match(await text('[data-ins] .calm-hero'),/1 متأخرة.*1 معالجة قيد المراجعة.*200/s);
 for(const a of ['insurance-claim','insurance-action','entity-claims'])assert(await page.locator('[data-ins] [data-fin-action="'+a+'"]').isVisible(),a);
 assert.equal(await page.locator('[data-ins-s="cl"] .tb.cl:not(.hd)').count(),3);
 const c3=await text('[data-ins-s="cl"] .tb.cl:not(.hd) >> nth=2');for(const t of ['103','شركة تجريبية 1','فاتورة 2003','1,150','1,000.50','تخفيض تعاقدي'])assert(c3.includes(t),t);
 await noSideways('claims');await shot('insurance');
 await page.fill('[data-ins-q]','تجريبية 2');assert.equal(await page.locator('[data-ins-s="cl"] .tb.cl:not(.hd):visible').count(),1);await page.fill('[data-ins-q]','');
 await page.click('[data-ins-tab="ac"]');assert.equal(await page.locator('[data-ins-s="ac"] .calm-row').count(),2);assert.match(await text('[data-ins-s="ac"]'),/قرار المراجع: «مطابق للعقد»/);
 assert.equal(await page.locator('[data-ins-s="ac"] [data-fin-action="insurance-review"]').count(),1,'only the pending one of someone else');await noSideways('actions');await shot('insurance-actions');
 await page.click('[data-ins-s="ac"] [data-fin-action="insurance-review"]');await page.waitForSelector('.fc-modal');await page.keyboard.press('Escape');await page.evaluate(()=>document.querySelectorAll('.fc-modal').forEach(m=>(m.closest('.fc-overlay,.modal-backdrop')||m).remove()));
 await page.click('[data-ins-tab="ag"]');assert.match(await text('[data-ins-s="ag"]'),/3,400\.50/);assert.match(await text('[data-ins-s="ag"]'),/43 يوم/);assert.equal(await page.locator('[data-ins-s="ag"] [data-fin-action="claim-followup"]').count(),2);await noSideways('aging');await shot('insurance-aging');
 await page.click('[data-ins-s="ag"] [data-fin-action="claim-followup"] >> nth=0');await page.waitForSelector('.fc-modal');await page.evaluate(()=>document.querySelectorAll('.fc-modal').forEach(m=>(m.closest('.fc-overlay,.modal-backdrop')||m).remove()));
 await page.click('[data-ins-tab="li"]');assert(await page.locator('[data-ins-s="li"] [data-shared-refresh]').isVisible());assert.match(await text('[data-ins-s="li"]'),/RX-7/);await noSideways('linked');await shot('insurance-linked');
 await page.click('[data-ins-how]');assert.match(await text('[data-ins-dlg]'),/التصحيح يبقي المطالبة/);assert.match(await text('[data-ins-dlg]'),/التجميع يشمل كل المطالبات المفتوحة/);await page.click('[data-ins-x] >> nth=1');
 await page.click('[data-ins-period]');assert(await page.locator('.fc-filters.fcl-sheet input[name="from"]').isVisible());await shot('insurance-period');await page.keyboard.press('Escape');assert(!(await page.locator('.fc-filters').isVisible()));
 await page.click('[data-ins-period]');await page.mouse.click(5,5);assert.equal(await page.locator('.fcl-sheet,.fcl-sheet-h,.fc-modal').count(),0,'outside closes, nothing behind is pressed');
 await page.click('[data-ins-period]');await page.click('.fc-filters.fcl-sheet button[type="submit"]');await page.waitForSelector('[data-ins]');assert.equal(await page.locator('.fcl-sheet,.fcl-sheet-h').count(),0);
 assert.equal(await page.locator('[data-ins]').count(),1);
 // empty
 await page.evaluate(()=>{window.kept=fixture;window.fixture={...fixture,insurance_claims:[],insurance_actions:[],insurance_aging:[],claim_tracking:[]};});await page.click('[data-ins-reload]');await page.waitForSelector('[data-ins] .calm-empty >> nth=0',{state:'attached'});await page.click('[data-ins-tab="cl"]');await shot('insurance-empty');await page.evaluate(()=>{window.fixture=kept;});
 // ---------- عهدة المنصات
 await go('platform-custody');await page.waitForSelector('[data-pcu-ready]');await page.waitForTimeout(150);
 assert(!(await page.locator('.fc-filters').isVisible()));assert(!(await page.locator('.fc-section-head').isVisible()),'one head only');
 assert.match(await text('.pcu-total'),/450\.50.*120/s);assert.equal(await page.locator('[data-pcu-plat]').count(),2);
 const p2=await text('[data-pcu-plat="akshef"]');for(const t of ['زيادة 50.50 عن المحسوب','50.50','300','60','250'])assert(p2.includes(t),t);
 assert.equal(await page.locator('[data-pcu-pay]:visible').count(),2);assert.equal(await page.locator('[data-pcu-return]:visible').count(),2);assert.equal(await page.locator('[data-pcu-receive]:visible').count(),1);
 await noSideways('custody');await shot('custody');
 await page.click('[data-pcu-pay="vezeeta"]');await page.waitForSelector('[data-pcu-win]');await page.click('[data-pcu-x]');
 await page.click('[data-pcu-open="more"]');assert(await page.locator('[data-pcu-settings]').isVisible());await shot('custody-more');await page.click('[data-pcu-settings]');await page.waitForSelector('[data-pcu-win]');await page.click('[data-pcu-x]');
 await page.click('[data-pcu-open="more"]');await page.click('[data-pcu-period]');assert(await page.locator('.fc-filters.fcl-sheet').isVisible());await page.click('.fcl-sheet-h button >> nth=1');
 await page.click('[data-pcu-open="how"]');await page.click('[data-pcu-dlg="how"] [data-pcu-close] >> nth=0');
 // without a shift: the note, and its link opens «الخزائن والورديات»
 await page.evaluate(()=>{custody.shift=null;});await page.click('[data-pcu-reload]');await page.waitForSelector('[data-pcu-noshift]');await noSideways('custody no shift');await shot('custody-noshift');
 await page.click('[data-pcu-shifts]');await page.waitForFunction(()=>(document.querySelector('[data-fc-heading]')||{}).textContent==='الخزائن والورديات');assert(await page.locator('.fc-filters').isVisible(),'other sections keep their form');
 assert.deepEqual(errors,[]);await page.close();}
console.log('PASS calm money screens 1280/390: «التأمين» + «عهدة المنصات», same figures, every button with its handler, no sideways scroll.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
