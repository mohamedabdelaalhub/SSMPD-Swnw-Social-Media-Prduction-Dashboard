// Owner 2026-12-29 «التلاتة مناسبين»: «طلبات الصرف», «طلبات صرف من الدرج» and «المستلزمات» in the calm look. Screen only — real browser, real shell +
// CSS, invented data, 1280 and 390: the same figures, every button of the old screen still there with its own handler, no sideways scroll.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const QA=process.env.MSC_QA;
const html=fs.readFileSync('index.html','utf8');
const CSS=[...html.matchAll(/assets\/css\/[^"?]+\.css/g)].map(x=>x[0]);
const WANT=['latin-digits','lazy-load','finance-controls','finance-bank','finance-business','finance-reports','finance-advances','finance-treasury','accounts-cards','drawer-requests','finance-cash','accounting-shell','render-accounting','reception-shared','money-format'];
const JS=[...html.matchAll(/assets\/js\/[^"?]+\.js/g)].map(x=>x[0]).filter(f=>WANT.includes(path.basename(f,'.js')));
const FIX=`window.fixture={can_create:true,can_review:true,me:'me',closed_through:null,registers:[],shifts:[],invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],suppliers:[],doctor_contracts:[],employment_contracts:[],
 disbursements:[{id:'r1',kind:'general_expense',category:'rent',amount:4200.5,details:{method:'bank',source:'recurring'},reference:'مستند 55',reason:'إيجار مخزن تجريبي',creator_name:'موظف تجريبي 3',created_by:'other',status:'pending',created_at:'2026-12-27T11:10:00Z'},
  {id:'r2',kind:'supplier_payment',amount:1850,details:{method:'cash'},reference:'مستند 41',reason:'مورد تجريبي 1: سداد فاتورة',creator_name:'موظف تجريبي 1',created_by:'me',status:'rejected',review_note:'الفاتورة مسددة من قبل',created_at:'2026-12-23T19:20:00Z'},
  {id:'r3',kind:'salary_payment',amount:3100,details:{method:'bank'},reference:'كشف 12',reason:'مرتب موظف تجريبي 5',creator_name:'موظف تجريبي 3',created_by:'other',status:'approved',review_note:'تمت المطابقة',created_at:'2026-12-20T14:00:00Z'}]};
const inbox=[{id:'d1',kind:'advance',subject_name:'موظفة تجريبية 1',amount:500,by:'موظف تجريبي 2',at:'2026-12-27T21:40:00Z',reason:'سلفة شخصية',step:'first',employee_advance:300},{id:'d2',kind:'supplier',supplier:'مورد تجريبي 1',amount:1240.5,by:'موظفة تجريبية 3',at:'2026-12-27T18:15:00Z',reason:'توريد مستلزمات',step:'supplier',supplier_balance:2680,evidence:'x/y.jpg'}];
window.items=inbox.map(x=>({...x,status:'pending'})).concat([{id:'d3',kind:'advance',subject_name:'موظف تجريبي 4',amount:400,approved_amount:500,pay_less_note:'طلب 400 فقط',by:'موظفة تجريبية 3',at:'2026-12-25T21:51:00Z',status:'paid'},{id:'d4',kind:'incentive',subject_name:'موظفة تجريبية 5',amount:150,by:'موظف تجريبي 2',at:'2026-12-24T19:05:00Z',status:'rejected',note:'غير مستحق'},{id:'d5',kind:'advance',subject_name:'موظف تجريبي 2',amount:200,by:'موظفة تجريبية 3',at:'2026-12-26T21:48:00Z',status:'approved'}]);
window.calls=[];window.SSMPDAuth={currentAdmin:{id:'me',role:'super_admin'}};window.SSMPDRoles={canSeeTab:()=>true,canModuleAction:()=>true,hasAnyRole:()=>false};window.SSMPDToast={show(){},error(){}};
const sup=[{id:'s1',name:'مستلزم تجريبي أ',unit_type:'قطعة',units_per_package:1,package_price:6,consumption_per_patient:10},{id:'s2',name:'مستلزم تجريبي ب',unit_type:'علبة',units_per_package:50,package_price:85.5,consumption_per_patient:2},{id:'s3',name:'مستلزم تجريبي ج باسم طويل للتأكد من عدم الخروج عن الشاشة',unit_type:'زجاجة',units_per_package:1,package_price:1400,consumption_per_patient:0}];
window.SSMPDDb={financeSnapshot:async()=>JSON.parse(JSON.stringify(fixture)),listPricingSupplies:async()=>sup,listPricingServices:async()=>[],listPricingPackages:async()=>[],pricingDoctorContracts:async()=>[],
 client:{from:()=>({select:()=>({eq:()=>({order:async()=>({data:[]})})})}),rpc:async(fn,a)=>{calls.push([fn,a]);const p=a&&a.p_action;return {data:fn!=='clinic_finance_drawer_request'?{}:p==='status'?{inbox}:p==='list'?{items}:p==='unlinked'?{items:[{},{}]}:{}};}}};
window.SSMPDRenderInventory={go(){},group(){return 'overview';},render(el){el.innerHTML='';}};`;
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{for(const width of [1280,390]){
 const page=await browser.newPage({viewport:{width,height:900},deviceScaleFactor:QA?2:1}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://msc.test/**',r=>{const p=new URL(r.request().url()).pathname.slice(1);if(!p)return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'+CSS.map(f=>'<link rel="stylesheet" href="/'+f+'">').join('')+'</head><body><main id="root" style="padding:12px"></main></body></html>'});
  return fs.existsSync(p)?r.fulfill({path:p,contentType:p.endsWith('.css')?'text/css':p.endsWith('.js')?'application/javascript':'application/octet-stream'}):r.fulfill({status:404,body:''});});
 await page.goto('https://msc.test/');await page.addScriptTag({content:FIX});for(const f of JS)await page.addScriptTag({url:'/'+f});
 await page.evaluate(()=>SSMPDRenderAccounting.render(document.querySelector('#root')));await page.waitForSelector('.acs [data-acs-go]',{state:'attached'});
 const go=async id=>{if(width<861){await page.click('[data-acs-open]');await page.waitForTimeout(450);}await page.click('[data-acs-go="'+id+'"]');};
 const noSideways=async what=>{const bad=await page.evaluate(()=>[...document.querySelectorAll('.fcl *')].filter(e=>{const r=e.getBoundingClientRect();return r.width&&!e.closest('dialog')&&!e.closest('thead')&&(r.left<-1||r.right>innerWidth+1);}).map(e=>e.tagName+'.'+e.className).slice(0,5));assert.deepEqual(bad,[],what+' '+width);assert(await page.evaluate(()=>document.scrollingElement.scrollWidth)<=width+1,what);};
 const shot=async n=>{await page.waitForTimeout(150);if(QA)await page.screenshot({path:QA+'/'+n+'-'+width+'.png',fullPage:true});};
 const text=s=>page.locator(s).first().textContent(),closeModals=()=>page.evaluate(()=>document.querySelectorAll('.fc-modal,.modal-backdrop').forEach(m=>(m.closest('.fc-overlay,.modal-backdrop')||m).remove()));
 // ---------- طلبات الصرف
 await go('requests');await page.waitForSelector('[data-rq] .calm-top');
 assert(!(await page.locator('.fc-filters').isVisible()));assert.equal(await page.locator('[data-fc-heading]:visible').count(),1);
 assert.equal(await page.locator('[data-rq] .fc-rq').count(),3);assert.match(await text('[data-rq] .fc-rq'),/مورد تجريبي 1.*مرفوض.*1,850.*الفاتورة مسددة من قبل.*طلب جديد/s,'rejected first');
 assert(await page.locator('[data-rq-hx] [data-fin-action="request"]').isVisible());assert.equal(await page.locator('[data-fin-action="disbursement-review"]:visible').count(),1);
 assert.match(await text('[data-rq] .fc-rq >> nth=1'),/4,200\.50.*من قالب/s);await noSideways('requests');await shot('requests');
 await page.click('[data-rq-filter="approved"]');assert.equal(await page.locator('.fc-rq:visible').count(),1);await page.fill('[data-rq-q]','لا يوجد');assert.equal(await page.locator('.fc-rq:visible').count(),0);await page.fill('[data-rq-q]','');await page.click('[data-rq-filter=""]');
 await page.click('[data-fin-action="disbursement-review"]');await page.waitForSelector('.fc-modal');await closeModals();await page.click('[data-rq-hx] [data-fin-action="request"]');await page.waitForSelector('.fc-modal select[name=kind]');await closeModals();
 await page.click('[data-rq-how]');assert.match(await text('[data-rq-dlg]'),/موافقة شخص آخر/);await page.click('[data-rq-x] >> nth=1');
 await page.click('[data-rq-period]');assert(await page.locator('.fc-filters.fcl-sheet input[name="from"]').isVisible());await page.keyboard.press('Escape');
 await page.click('[data-rq-reload]');await page.waitForSelector('[data-rq] .calm-top');
 // ---------- طلبات صرف من الدرج
 await go('drawer-requests');await page.waitForSelector('[data-drw] [data-rdr-old]');
 assert(!(await page.locator('.fc-section-head').isVisible()));assert(!(await page.locator('.fc-filters').isVisible()));
 assert.equal(await page.locator('[data-rdr-card]').count(),2);assert.equal(await page.locator('[data-rdr-row]').count(),5);assert.equal(await page.locator('.rdr-tile').count(),4);
 for(const s of ['[data-rdr-ok="d1"]','[data-rdr-no="d1"]','[data-rdr-ok="d2"]','[data-rdr-no="d2"]','[data-rdr-file]','[data-rdr-old]'])assert(await page.locator(s).isVisible(),s);
 assert.match(await text('[data-rdr-card] >> nth=0'),/500.*300/s);assert.match(await text('[data-rdr-card] >> nth=1'),/1,240\.50.*2,680/s);await noSideways('drawer');await shot('drawer');
 await page.click('[data-rdr-step="paid"]');assert.equal(await page.locator('[data-rdr-row]:visible').count(),1);await page.click('[data-rdr-step=""]');
 await page.click('[data-rdr-open="filter"]');await shot('drawer-filter');await page.click('[data-rdr-kindf="supplier"]');assert.equal(await page.locator('[data-rdr-row]:visible').count(),1);await page.click('[data-rdr-open="filter"]');await page.click('[data-rdr-kindf=""]');
 await page.click('[data-rdr-period]');assert(await page.locator('.fc-filters.fcl-sheet').isVisible());await page.keyboard.press('Escape');
 await page.click('[data-rdr-ok="d1"]');await page.waitForFunction(()=>calls.some(c=>c[1]&&c[1].p_action==='review'&&c[1].p.id==='d1'&&c[1].p.ok===true));
 // ---------- المستلزمات
 await go('supplies');await page.waitForSelector('[data-supplies-calm]');
 assert.equal(await page.locator('.fc-section-head').count(),0);assert.equal(await page.locator('[data-live-warn="top"]').count(),1);assert.match(await text('[data-supplies-calm] .calm-hero'),/عدد المستلزمات3/);
 assert.equal(await page.locator('[data-sup-row]').count(),3);assert.match(await text('[data-sup-row] >> nth=1'),/85\.5.*1\.71/s);
 assert.equal(await page.locator('[data-edit-supply]:visible').count(),3);assert.equal(await page.locator('[data-del-supply]:visible').count(),3);assert(await page.locator('#acc-add-supply').isVisible());await noSideways('supplies');await shot('supplies');
 await page.fill('[data-sup-q]','تجريبي ب');assert.equal(await page.locator('[data-sup-row]:visible').count(),1);await page.fill('[data-sup-q]','');
 await page.click('[data-sup-open="more"]');for(const i of ['#acc-print-supplies','#acc-export-supplies','#acc-import-supplies'])assert(await page.locator(i).isVisible(),i);await shot('supplies-more');await page.click('[data-sup-dlg="more"] [data-sup-x] >> nth=1');
 await page.click('[data-edit-supply="s1"]');await page.waitForSelector('#sp-save');await closeModals();
 assert.deepEqual(errors,[]);await page.close();}
console.log('PASS calm screens 1280/390: «طلبات الصرف», «طلبات صرف من الدرج», «المستلزمات» — same figures, every button with its handler, no sideways scroll.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
