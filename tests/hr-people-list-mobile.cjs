// ci:fast
// «شؤون الموظفين ← الموظفون والأطباء» phone-first layout (owner 2026-12-15 screenshot): real HR screen (hr-navigation + hr-people-list + select-search,
// every CSS file index.html loads, in order), HR manager, real browser at 390 / 1010 / 1280. Layout only — nothing removed (rule 11):
//   - title + breadcrumb are the first thing, the title has no focus box; tiles, then ONE toolbar;
//   - search + «إضافة موظف أو طبيب» (primary, filled) — full-width button under the search on a phone, beside it when there is room;
//   - filters on one grid: «القسم» (with its type-to-search box) as one wide cell, box and list side by side and the same height;
//     the other three selects on one line with equal tops; no horizontal overflow;
//   - every control still works with its own handler: typing in the search, typing in «القسم», each of the 4 filters, the chip ✕,
//     «خيارات متقدمة» (export / tasks / performance inside), «إضافة موظف أو طبيب» opens the new-file form (✕ closes it).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const people=[...['التمريض','الإدارة','المعمل','الأشعة','العلاج الطبيعي','الحسابات','خدمة العملاء'].map((d,i)=>({id:'q'+i,admin_id:null,full_name:'موظف تجربة '+(i+5),code:'EMP-'+(i+5),kind:'employee',department:d,status:'active',revision:1})),{id:'p1',admin_id:'hr',full_name:'منى أحمد السيد',code:'EMP-1',kind:'employee',department:'الاستقبال',status:'active',revision:2},{id:'p2',admin_id:'a2',full_name:'هالة مصطفى',code:'EMP-2',kind:'employee',status:'on_leave',revision:2},
 {id:'p3',admin_id:null,full_name:'أحمد علي',code:'EMP-3',kind:'employee',status:'needs_setup',revision:1},{id:'p4',admin_id:null,full_name:'ياسمين خالد',code:'EMP-4',kind:'employee',status:'ended',revision:1}];
const item=o=>Object.assign({id:'i'+Math.random(),code:'CUS-000001',item_name:'لاب توب Dell',category:'device',description:'',serial_ref:'SN1',value:25000,status:'with_holder',holder_id:'p1',holder_name:'منى أحمد السيد',came_from_note:'المخزن',issued_on:'2026-10-01',returned_on:null,revision:2},o);
const custody={can_manage:true,can_view_all:true,today:'2026-11-25',people:[{id:'p1',code:'EMP-1',full_name:'منى أحمد السيد'}],items:[item({id:'i1'}),item({id:'i2',code:'CUS-000002',item_name:'مفتاح العيادة 3',value:0,status:'in_store',holder_id:null,holder_name:null,returned_on:'2026-10-05'}),item({id:'i3',code:'CUS-000003',item_name:'شاشة سامسونج',status:'lost',value:4000})],movements:[]};
const ins={can_manage:true,can_view_all:true,today:'2026-11-25',people:[{id:'p1',code:'EMP-1',full_name:'منى أحمد السيد'}],items:[
 {id:'a1',person_id:'p1',full_name:'منى أحمد السيد',code:'EMP-1',insurance_type:'social',insurance_number:'123',employee_deduction:200,center_share:300,status:'active',started_on:'2026-01-01',stopped_on:null,stop_reference:'',notification_deadline:null,revision:1},
 {id:'a2',person_id:'p4',full_name:'ياسمين خالد',code:'EMP-4',insurance_type:'social',insurance_number:'456',employee_deduction:100,center_share:150,status:'stopped',started_on:'2026-01-01',stopped_on:'2026-11-20',stop_reference:'',notification_deadline:'2026-11-30',revision:2}]};
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{for(const width of [390,1010,1280]){
 const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://hrl.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><main id="view-container" style="padding:10px"></main></body></html>'}));
 await page.route('**/*.woff2',r=>{const f='assets/fonts/'+path.basename(new URL(r.request().url()).pathname);return fs.existsSync(f)?r.fulfill({path:f,contentType:'font/woff2'}):r.abort();});
 await page.goto('https://hrl.test/');for(const f of (fs.readFileSync('index.html','utf8').match(/href="assets\/css\/[^"?]+/g)||[]).map(x=>x.slice(6)))await page.addStyleTag({content:fs.readFileSync(f,'utf8')});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'hr',role:'super_admin',has_hr_access:true}};window.SSMPDToast={show:function(){}};window.__calls=[];var people=${JSON.stringify(people)},custody=${JSON.stringify(custody)},ins=${JSON.stringify(ins)};
  window.SSMPDDb={client:{rpc:async function(fn,args){if(fn==='hr_workspace')return {data:{can_manage:true,people:people,requests:[],attendance:[],documents:[],accounts:[],doctor_keys:[],employee_keys:[]}};if(fn==='hr_custody_workspace')return {data:custody};if(fn==='hr_insurance_workspace')return {data:ins};
   if(/_command$/.test(fn)){window.__calls.push([fn,args]);return {data:'x'};}return {data:{rules:[],adjustments:[],devices:[],imports:[],services:[]}};}}};`});
 await page.addScriptTag({content:fs.readFileSync('assets/js/roles.js','utf8')});await page.addScriptTag({content:fs.readFileSync('assets/js/latin-digits.js','utf8')});await page.addScriptTag({content:fs.readFileSync('assets/js/select-search.js','utf8')});
 for(const f of ['hr/workforce-prices','hr/hr-payroll-workspace','hr/hr-custody','hr/hr-insurance','hr/hr-people-list','hr/hr-navigation'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await page.evaluate(()=>SSMPDHumanResources.render(document.getElementById('view-container')));await page.waitForSelector('[data-hr-group=money]');

 // ---- people list
 await page.click('[data-hr-group=people]');await page.click('[data-hr-open=people]');await page.waitForSelector('.wp-grid [data-wp="person"]:visible');
 // select-search.js adds the type-to-search box on the next animation frame (MutationObserver → requestAnimationFrame):
 // wait for it, or a busy CI runner reads the filters before it exists (#1487 run 2, 1 in 18 locally at 6 at once).
 await page.waitForSelector('[data-hpl-bar] .hpl-filters>label:has(select[name=hr_filter_department]) .sss-q');
 await page.evaluate(()=>{const h=document.querySelector('[data-hr-section=people] h2');h.focus();});
 const L=await page.evaluate(()=>{const r=s=>{const e=document.querySelector(s);if(!e)return null;const b=e.getBoundingClientRect();return {x:b.x,y:b.y,w:b.width,h:b.height,r:b.right,b:b.bottom};};
  const sh=document.querySelector('[data-hr-section=people]'),h2=sh.querySelector(':scope>h2'),cs=getComputedStyle(h2);
  const f=[...document.querySelectorAll('[data-hpl-bar] .hpl-filters>label')].map(l=>({k:l.querySelector('select').name,sel:l.querySelector('select').getBoundingClientRect(),q:l.querySelector('.sss-q')&&l.querySelector('.sss-q').getBoundingClientRect()}));
  return {h2:r('[data-hr-section=people]>h2'),crumb:r('[data-hr-section=people]>.hrn-crumb'),tiles:r('[data-hpl-tiles]'),bar:r('[data-hpl-bar]'),search:r('[data-hpl-bar] [name=search]'),add:r('[data-hpl-bar] [data-wp=new]'),
   addBg:getComputedStyle(document.querySelector('[data-hpl-bar] [data-wp=new]')).backgroundColor,outline:cs.outlineStyle,shadow:cs.boxShadow,focused:document.activeElement===h2,
   f:f.map(x=>({k:x.k,top:x.sel.top,h:x.sel.height,w:x.sel.width,qt:x.q&&x.q.top,qh:x.q&&x.q.height,ql:x.q&&x.q.left,sl:x.sel.left})),over:document.documentElement.scrollWidth-document.documentElement.clientWidth};});
 assert.ok(L.focused,'title focused like the real navigation does');assert.equal(L.outline,'none',width+': no focus box around the title');assert.equal(L.shadow,'none');
 assert.ok(L.crumb.b<=L.h2.y+1&&L.h2.b<=L.tiles.y,width+': breadcrumb, title, then tiles');assert.ok(L.tiles.b<=L.bar.y,width+': tiles above the toolbar');
 assert.equal(L.addBg,'rgb(15, 54, 157)',width+': add is the filled primary button');assert.ok(L.add.h>=44,'44px touch target');
 if(width<=460){assert.ok(L.add.y>=L.search.b-1&&Math.abs(L.add.w-L.search.w)<2,width+': add is full width under the search');}
 else{assert.ok(Math.abs(L.add.b-L.search.b)<2&&L.add.r<=L.search.x+1,width+': add beside the search, same bottom line');}
 const dep=L.f.find(x=>x.k==='hr_filter_department'),rest=L.f.filter(x=>x.k!=='hr_filter_department');
 assert.ok(dep.qt!=null,'the department filter has its type-to-search box');assert.ok(Math.abs(dep.qt-dep.top)<2&&Math.abs(dep.qh-dep.h)<2,width+': search box and list side by side, same height');
 if(width>=1010){assert.ok(rest.every(x=>Math.abs(x.top-dep.top)<2),width+': all filters on one line');}
 else{assert.ok(Math.abs(rest[0].top-rest[1].top)<2,width+': kind + branch share a line');assert.ok(rest.every(x=>x.top>dep.top),'department row first');}
 assert.ok(rest.every(x=>x.h>=44),'44px selects');assert.equal(L.over,0,width+': no sideways scroll');
 // every control still works
 const vis=()=>page.locator('.wp-grid [data-wp=person]:visible').count();const all=await vis();
 await page.fill('[data-hpl-bar] [name=search]','المعمل');await page.waitForTimeout(150);const afterSearch=await vis();assert.ok(afterSearch>=1&&afterSearch<all,'search filters the list ('+afterSearch+'/'+all+')');
 await page.fill('[data-hpl-bar] [name=search]','');await page.dispatchEvent('[data-hpl-bar] [name=search]','input');await page.waitForTimeout(150);
 await page.fill('[data-hpl-bar] .hpl-filters .sss-q','الاشعه');await page.waitForTimeout(100);
 const opts=await page.locator('[data-hpl-bar] select[name=hr_filter_department] option:not([hidden])').evaluateAll(a=>a.map(o=>o.textContent).filter(t=>t!=='الكل'));assert.ok(opts.includes('الأشعة'),'typing in «القسم» finds الأشعة (أ/ة folded): '+opts.join(','));
 await page.fill('[data-hpl-bar] .hpl-filters .sss-q','');
 for(const [name,val,expect] of [['hr_filter_department','الأشعة',1],['hr_filter_kind','employee',null],['hr_filter_status','ended',null]]){
  await page.selectOption('[data-hpl-bar] select[name='+name+']',val);await page.waitForTimeout(200);
  const n=await vis();if(expect!=null)assert.equal(n,expect,name+' filter');else assert.ok(n<=all,name+' filter');
  assert.ok(await page.locator('.hpl-chip').count()>=1,name+': chip shown');await page.locator('.hpl-chip').first().click();await page.waitForTimeout(200);
 }
 assert.equal(await vis(),all,'chips ✕ bring every row back');
 if(await page.locator('[data-hpl-bar] select[name=hr_filter_branch] option').count()>1){await page.selectOption('[data-hpl-bar] select[name=hr_filter_branch]',{index:1});await page.waitForTimeout(150);await page.locator('.hpl-clear').click();await page.waitForTimeout(150);}
 await page.locator('.hpl-adv>summary').click();for(const k of ['export','tasks','performance'])if(await page.locator('.hpl-advbody [data-wp='+k+']').count())assert.ok(await page.locator('.hpl-advbody [data-wp='+k+']').isVisible(),k+' visible under خيارات متقدمة');await page.locator('.hpl-adv>summary').click();
 await page.locator('[data-hpl-bar] [data-wp=new]').click();await page.waitForSelector('.wp-overlay [role=dialog], .wp-modal, [role=dialog]');
 const x=page.locator('.wp-overlay [data-close], [role=dialog] [data-close], [role=dialog] .modal-close').first();assert.ok(await x.isVisible(),'the new-file form has ✕');await x.click();await page.waitForTimeout(150);
 assert.equal(await page.locator('.wp-overlay').count(),0,'✕ closed it');
 if(process.env.SHOT_DIR)await page.screenshot({path:process.env.SHOT_DIR+'/hr-people-list-'+width+'.png',fullPage:true});
 assert.deepEqual(errors,[],'no page errors');
 await page.close();}}finally{await browser.close();}
 console.log('hr-people-list-mobile: PASS');})().catch(e=>{console.error(e);process.exit(1);});
