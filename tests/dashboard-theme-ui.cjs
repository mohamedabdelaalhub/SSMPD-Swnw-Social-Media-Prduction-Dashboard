/* Real renderers with the existing smoke test's in-memory fixture. No live API. */
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const ROOT=path.resolve(__dirname,'..'),html=fs.readFileSync(path.join(ROOT,'index.html'),'utf8');
const smoke=fs.readFileSync(path.join(ROOT,'test/smoke.js'),'utf8');
const start=smoke.indexOf('const now ='),end=smoke.indexOf('// ---------- jsdom ----------');
assert(start>=0&&end>start,'smoke fixture boundaries');
const mocks=smoke.slice(start,end);
const scripts=[...html.matchAll(/<script[^>]+src="([^"]+)"/g)].map(m=>m[1].split('?')[0]).filter(f=>!f.startsWith('http'));
const styles=[...html.matchAll(/<link[^>]+href="([^"]+\.css)[^"]*"/g)].map(m=>m[1]);
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{
 for(const width of [1600,1280,1000,390,320]){
  const page=await browser.newPage({viewport:{width,height:960}}),errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',r=>{const u=new URL(r.request().url()),f=path.resolve(ROOT,'.'+decodeURIComponent(u.pathname));
   if(u.hostname==='theme.test'&&f.startsWith(ROOT+path.sep)&&fs.existsSync(f)&&fs.statSync(f).isFile())return r.fulfill({path:f});
   return r.fulfill({contentType:'application/json',body:'{}'});
  });
  await page.goto('https://theme.test/');
  await page.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>');
  await page.addScriptTag({content:mocks+`;window.supabase={createClient:()=>fakeClient};window.__fixture={TABLES,ME};TABLES.content_items[0].title="تمارين لتخفيف آلام الرقبة والظهر في المنزل";TABLES.content_items[0].content_format="video";`});
  // The one-time «ملحوظة عن استخدام الداشبورد» notice (usage-heatmap.js) is a modal that would cover the clicks below; acknowledge it like a returning user.
  await page.evaluate(()=>{const me=window.__fixture&&window.__fixture.ME;if(me&&me.id)localStorage.setItem('ssmpd_usage_notice_v1_'+me.id,'test');});
  // Load the production cascade, including the new theme; retain the late psychology sheet.
  for(const f of styles)if(!f.endsWith('dashboard-theme.css'))await page.addStyleTag({url:'https://theme.test/'+f});
  for(const f of scripts)await page.addScriptTag({url:'https://theme.test/'+f});
  await page.evaluate(()=>document.dispatchEvent(new Event('DOMContentLoaded',{bubbles:true})));
  await page.waitForSelector('#view-container');
  await page.evaluate(()=>document.querySelector('#user-dropdown [data-goto="summary"]').click());
  await page.waitForSelector('.sv-k');// «الملخص العام» v2 (owner 2026-11-18): tiles instead of the old kpi-card grids
  // The theme must not change texts, form state, destinations or hidden controls.
  const snapshot=()=>page.evaluate(()=>({
   text:document.querySelector('#view-container').textContent,
   controls:[...document.querySelectorAll('input,select,textarea,button,a')].map(e=>({tag:e.tagName,id:e.id,value:e.value,checked:e.checked,disabled:e.disabled,hidden:e.hidden,href:e.getAttribute('href'),display:getComputedStyle(e).display==='none'}))
  }));
  // The summary keeps adding widgets after the first KPI card appears; wait until the set of controls stops changing so "before" is a stable baseline.
  // Compare the whole snapshot (not just the count) and require several identical reads in a row, so a slow CI machine cannot add a late widget between "before" and "after".
  for(let last='',same=0,i=0;i<80&&same<4;i++){const cur=JSON.stringify(await snapshot());same=cur===last?same+1:0;last=cur;await page.waitForTimeout(300);}
  const before=await snapshot();await page.addStyleTag({url:'https://theme.test/assets/css/dashboard-theme.css'});
  assert.deepEqual(await snapshot(),before,'theme preserves content, form state, targets and visibility');
  assert.equal(await page.locator('#view-container>h2').count(),0,'no hero banner on the summary (owner-approved mockup)');
  const overflow=()=>page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1);
  assert(await overflow(),'summary fits viewport '+width);
  if(process.env.RECEPTION_QA)await page.screenshot({path:path.join(process.env.RECEPTION_QA,'theme-summary-'+width+'.png'),fullPage:true});
  const tileRows=await page.$$eval('.sv-k',k=>{const r={};k.forEach(x=>{const t=Math.round(x.getBoundingClientRect().top);r[t]=(r[t]||0)+1;});return Object.values(r);});
  assert.equal(new Set(tileRows).size,1,'summary tiles in balanced rows (never 3+1): '+tileRows);
  await page.evaluate(()=>{SSMPDDb.listMetaAdPerformance=async()=>Array.from({length:110},(_,i)=>({ad_id:'ad-'+i,campaign_id:'campaign-'+(i%93),account_name:'حساب اختبار',campaign_name:'حملة اختبار',spend:i?0:122112.13,reach:i?0:2226133,impressions:i?0:3217179,clicks:i?0:60064,msg_conv:i?0:6917,leads:i?0:90}));SSMPDDb.listMetaSpecialtyPerformance=async()=>[];SSMPDDb.listMetaCreativePerformance=async()=>[];SSMPDDb.listMetaLeadAttribution=async()=>[];SSMPDDb.listContentMetaPerformance=async()=>[];document.querySelector('#tabs-bar [data-tab="metaads"]').click();});
  await page.waitForSelector('#ma-kpis .kpi-card');
  assert.equal(await page.locator('#ma-kpis .kpi-card').count(),10);
  assert.equal(await page.locator('#ma-kpis .value').first().textContent(),'122,112.13 ج.م');
  /* owner 2026-12-06 (metaads calm v2, supersedes the 2026-11-29 4-group grid): 4 headline numbers always + the other 6 behind «كل الأرقام (10)» */
  await page.locator('#ma-kpis [data-ma-kpis-more]').click();await page.waitForSelector('#ma-kpis-more:not([hidden])');
  const metrics=await page.locator('#ma-kpis').evaluate(e=>({head:e.querySelectorAll('.mxc-kpi-row:not(.six) .kpi-card').length,more:e.querySelectorAll('#ma-kpis-more .kpi-card').length,headTops:new Set([...e.querySelectorAll('.mxc-kpi-row:not(.six) .kpi-card')].map(c=>Math.round(c.getBoundingClientRect().top))).size,overflow:[...e.querySelectorAll('.value')].some(v=>v.scrollWidth>v.clientWidth+1),bad:[...e.querySelectorAll('.value')].filter(v=>v.scrollWidth>v.clientWidth+1).map(v=>v.textContent+':'+v.scrollWidth+'/'+v.clientWidth),digitWrap:[...e.querySelectorAll('.value')].some(v=>{const t=v.firstChild,m=t&&t.textContent.match(/[0-9][0-9,.]*/);if(!m)return false;const r=document.createRange();r.setStart(t,m.index);r.setEnd(t,m.index+m[0].length);return r.getClientRects().length>1;})}));
  assert.equal(metrics.head,4);assert.equal(metrics.more,6);if(width>1100)assert.equal(metrics.headTops,1,'4 headline numbers on one line on desktop');assert.equal(metrics.overflow,false,"metric values fit @"+width+" "+JSON.stringify(metrics.bad));assert.equal(metrics.digitWrap,false,'numbers never split across lines');assert(await overflow());
  if(process.env.RECEPTION_QA)await page.locator('#ma-kpis').screenshot({path:path.join(process.env.RECEPTION_QA,'theme-meta-metrics-'+width+'.png')});
  await page.evaluate(()=>document.querySelector('#tabs-bar [data-tab="review"]').click());
  await page.waitForSelector('[data-id="c1"]');
  assert(await overflow(),'review fits viewport '+width);
  await page.locator('[data-id="c1"]').first().click();
  await page.waitForSelector('.content-review-modal');
  assert(await page.locator('.content-review-modal>.modal-head').evaluate(e=>getComputedStyle(e).backgroundImage.includes('linear-gradient')));
  assert.equal(await page.locator('.content-review-modal [data-delete-item]').count(),1);
  assert(await page.locator('.content-review-modal .modal-close').isVisible());
  const statusColors=await page.locator('.content-review-modal .status-pill').first().evaluate(e=>[getComputedStyle(e).color,getComputedStyle(e).backgroundColor]);
  const theme=page.locator('link[href$="dashboard-theme.css"]');await theme.evaluate(e=>e.disabled=true);
  assert.deepEqual(await page.locator('.content-review-modal .status-pill').first().evaluate(e=>[getComputedStyle(e).color,getComputedStyle(e).backgroundColor]),statusColors,'status meanings/colors retained');
  await theme.evaluate(e=>e.disabled=false);
  const box=await page.locator('.content-review-modal').boundingBox();assert(box.x>=0&&box.x+box.width<=width+1,'modal fits '+width);
  assert(await page.locator('.content-review-modal').evaluate(e=>e.scrollWidth<=e.clientWidth+1),'modal contents fit '+width);
  if(process.env.RECEPTION_QA)await page.screenshot({path:path.join(process.env.RECEPTION_QA,'theme-review-dialog-'+width+'.png'),fullPage:true});
  await page.locator('.content-review-modal .modal-close').click();assert.equal(await page.locator('.content-review-modal').count(),0);
  await page.locator('#user-menu-btn').click();
  await page.locator('.nav-menu-search input').fill('الحسابات');assert(await page.locator('#user-dropdown [data-goto="accounting"]').isVisible());
  const menu=await page.locator('#user-dropdown').boundingBox();assert(menu.x>=0&&menu.x+menu.width<=width+1&&menu.y+menu.height<=960+1,'menu fits '+width);
  if(process.env.RECEPTION_QA)await page.screenshot({path:path.join(process.env.RECEPTION_QA,'theme-menu-'+width+'.png'),fullPage:true});
  await page.keyboard.press('Escape');assert.equal(await page.locator('#user-dropdown').isVisible(),false);
  await page.evaluate(()=>document.querySelector('#user-dropdown [data-goto="accounting"]').click());
  await page.waitForSelector('.acs [data-acs-go]',{state:'attached'});// accounting opens in the unified side-rail shell (owner 2026-11-18)
  assert.equal(await page.locator('.acc-catalog-nav').count(),0,'no sub-tab bar inside the shell');
  assert(await overflow(),'accounting fits '+width);
  if(process.env.RECEPTION_QA)await page.screenshot({path:path.join(process.env.RECEPTION_QA,'theme-accounting-'+width+'.png'),fullPage:true});
  // Shared screen primitives used by non-social modules and long native form values.
  await page.evaluate(()=>{document.querySelector('#view-container').innerHTML=`<div class="rx-shell"><header class="rx-header"><div><h2>خدمات العيادات الخارجية</h2><p>متابعة الحجز والتحصيل</p></div><button class="btn" id="theme-action">تحديث</button></header><div class="tabs"><button class="tab-btn active">الحجوزات</button><button class="tab-btn">الحسابات</button></div><div class="section"><form class="rx-form"><label>اسم المريض<input value="قيمة اختبار" required></label><label>للعرض<input value="ثابت" readonly></label><label>غير متاح<select disabled><option>غير نشط</option></select></label><input type="checkbox" checked><button hidden>مخفي</button><button class="btn" type="button" id="theme-event">فتح</button></form></div></div>`;window.themeClicks=0;document.querySelector('#theme-event').onclick=()=>window.themeClicks++;});
  await page.locator('#theme-event').click();assert.equal(await page.evaluate(()=>themeClicks),1);
  assert.equal(await page.locator('input[readonly]').inputValue(),'ثابت');assert(await page.locator('select[disabled]').isDisabled());assert.equal(await page.locator('#view-container button[hidden]').isVisible(),false);assert(await page.locator('input[type=checkbox]').isChecked());assert(await overflow(),'shared primitives fit '+width);
  if(process.env.RECEPTION_QA)await page.screenshot({path:path.join(process.env.RECEPTION_QA,'theme-reception-'+width+'.png'),fullPage:true});
  await page.emulateMedia({media:'print'});assert.equal(await page.locator('.rx-header').evaluate(e=>getComputedStyle(e).backgroundImage),'none','screen theme excluded from print');
  assert.deepEqual(errors,[]);await page.close();
 }
 console.log('PASS dashboard theme: real summary/review/dialog at 1600/1280/1000/390/320; balanced 6/10 metric grids, equal heights, intact long numbers/currency; unchanged texts, form state, visibility and targets; native disabled/readonly/checked controls; click and close handlers; no overflow/runtime errors; print excluded.');
 }finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1)});
