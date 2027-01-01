// The calm look of the accounts and stores screens that still had the old one (assets/js/finance/accounts-look.js). Real browser, real shell + CSS + screens,
// invented data, 1280 and 390. Every screen is opened twice, without the look and with it: the same buttons, fields, table cells and figures must be there;
// with it there is one head (back, title, period, refresh, «شرح»), no sideways scroll, and the section's own handlers still answer. SHOTS=<dir> writes PNGs.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.SHOTS,html=fs.readFileSync('index.html','utf8');
const CSS=[...html.matchAll(/assets\/css\/[^"?]+\.css/g)].map(x=>x[0]);
const MORE=['latin-digits','lazy-load','ui-motion','test-records','back-nav','swnw-print','reception-shared','reception-shift-expenses','upload-box','employee-debt','doctor-contracts-ui','doctor-contracts-v2','nav-state','select-search'];
const JS=[...html.matchAll(/assets\/js\/[^"?]+\.js/g)].map(x=>x[0]).filter(f=>/\/(finance|inventory)\//.test(f)||MORE.includes(path.basename(f,'.js')));
const LOOK='assets/js/finance/accounts-look.js',DONE=['requests','drawer-requests','insurance','platform-custody','supplies','inv:overview'];
/* what a screen holds, wherever it stands in the page: the head's own four controls are left out */
const read=()=>{const v=document.querySelector('.acs-main'),t=n=>n.textContent.replace(/\s+/g,' ').trim(),own=n=>n.closest('[data-ak-back],[data-ak-period],[data-ak-reload],[data-ak-how]');
 return {buttons:[...v.querySelectorAll('button,a,summary')].filter(n=>!own(n)).map(n=>t(n)+'|'+[...n.attributes].filter(a=>/^data-(?!ac-back|th)/.test(a.name)).map(a=>a.name+'='+a.value).join(',')).sort(),
  fields:[...v.querySelectorAll('input,select,textarea')].map(n=>(n.name||n.placeholder||n.type)+'='+n.value).sort(),cells:[...v.querySelectorAll('td,th,strong,h2,h3,h4,h5,.ac-tile b,.fc-section-hint')].map(t).sort()};};
async function open(browser,width,look){
 const page=await browser.newPage({viewport:{width,height:900},deviceScaleFactor:SHOTS?2:1}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',r=>{const u=new URL(r.request().url()),p=u.pathname.slice(1);if(u.host!=='look.test')return r.abort();if(!p)return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'+CSS.map(f=>'<link rel="stylesheet" href="/'+f+'">').join('')+'</head><body><main id="view-container" class="view" style="padding:12px"></main></body></html>'});
  if(p===LOOK&&!look)return r.fulfill({status:404,body:''});return fs.existsSync(p)?r.fulfill({path:p,contentType:p.endsWith('.css')?'text/css':p.endsWith('.js')?'application/javascript':'application/octet-stream'}):r.fulfill({status:404,body:''});});
 await page.goto('https://look.test/');await page.addScriptTag({path:'tests/helpers/accounts-look-fixture.js'});for(const f of JS)await page.addScriptTag({url:'/'+f});
 await page.evaluate(()=>SSMPDRenderAccounting.render(document.querySelector('#view-container')));await page.waitForSelector('.acs [data-acs-go]',{state:'attached'});
 if(look)await page.waitForFunction(()=>!!window.SSMPDAccountsLook);
 page.go=async id=>{await page.evaluate(i=>document.querySelector('[data-acs-go="'+i+'"]').click(),id);await page.still();};
 /* the sections ask the server one after the other: wait until the screen stops changing */
 page.still=async()=>{let was='',same=0;for(let i=0;i<60&&same<3;i++){await page.waitForTimeout(70);const t=await page.evaluate(()=>document.querySelector('.acs-main').innerHTML.replace(/ data-acs-[a-z]+(="[^"]*")?/g,''));same=t===was?same+1:0;was=t;}};
 page.errors=errors;return page;}
(async()=>{const browser=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});let n=0;
try{await Promise.all([1280,390].map(async width=>{const [was,now]=await Promise.all([open(browser,width,false),open(browser,width,true)]);
 await Promise.all([was.go('shifts'),now.go('shifts')]);await now.waitForSelector('[data-ak-head]');
 const on=await now.evaluate(()=>SSMPDAccountsLook.on),ids=(await now.$$eval('[data-acs-go]',x=>x.map(b=>b.dataset.acsGo))).filter(i=>on[i]&&!/^instapay/.test(i));for(const d of DONE)assert(!on[d],d+' has its own calm screen');
 for(const id of ids){await Promise.all([was.go(id),now.go(id)]);
  const views=/^inv:/.test(id)?await now.$$eval('.acs-tabs [data-view]',x=>x.map(b=>b.dataset.view)):[''];
  for(const v of views){if(v)await Promise.all([was,now].map(async p=>{await p.click('.acs-tabs [data-view="'+v+'"]');await p.still();}));
   const name=id+(v?' '+v:'')+' '+width;n++;
   assert.deepEqual(await now.evaluate(read),await was.evaluate(read),name+': the same buttons, fields and figures');
   const s=await now.evaluate(()=>({ak:document.querySelectorAll('.acs-main .ak,.acs-main.ak').length,heads:document.querySelectorAll('[data-ak-head]').length,olds:[...document.querySelectorAll('.acs-main .fc-section-head')].filter(x=>x.offsetParent&&!x.closest('.aco')).length,form:!!(document.querySelector('.fc-v2>.fc-filters')||{}).offsetParent,wide:document.scrollingElement.scrollWidth}));
   assert.equal(s.ak,1,name+': dressed');assert(s.wide<=width+1,name+': no sideways scroll');
   if(on[id]==='head'){assert.equal(s.heads,1,name+': one head');assert.equal(s.olds,0,name+': no old head');if(!/^inv:|services|packages/.test(id))assert(!s.form,name+': the period form opens from the head');
    const small=await now.evaluate(()=>[...document.querySelectorAll('[data-ak-head] button')].filter(b=>{const r=b.getBoundingClientRect();return r.height<43.5||r.width<43.5;}).map(b=>b.textContent+b.getBoundingClientRect().height));assert.deepEqual(small,[],name+': targets of 44');}
   if(SHOTS)for(const [p,d] of [[was,'before'],[now,'after']]){fs.mkdirSync(path.join(SHOTS,d),{recursive:true});await p.screenshot({path:path.join(SHOTS,d,(id+(v?'-'+v:'')).replace(':','-')+'-'+width+'.png'),fullPage:true});}}}
 // the head answers: «شرح», the period sheet, refresh, back; the moved button keeps its handler
 await now.go('invoices');await now.click('[data-ak-how]');assert.match(await now.textContent('.ak-how'),/سجل الخدمة بعد تنفيذها/);assert(await now.locator('.ak-how').isVisible());await now.click('[data-ak-how]');assert(!(await now.locator('.ak-how').isVisible()));
 await now.click('[data-ak-period]');assert(await now.locator('.fc-filters.fcl-sheet input[name="from"]').isVisible());await now.keyboard.press('Escape');assert.equal(await now.locator('.fcl-sheet').count(),0);
 await now.click('[data-ak-reload]');await now.waitForTimeout(150);assert.equal(await now.locator('[data-ak-head]').count(),1);assert.match(await now.textContent('[data-ak-status]'),/آخر إقفال/);
 await now.click('[data-ak-head] [data-fin-action="invoice"]');await now.waitForSelector('.fc-modal');await now.evaluate(()=>document.querySelectorAll('.fc-modal').forEach(m=>m.remove()));
 await now.go('payments');await now.click('[data-ak-back]');await now.waitForFunction(()=>document.querySelector('[data-fc-heading]').textContent==='الخدمات والفواتير');
 // a failed load is said in the head (the old form that said it is not on the screen)
 await now.evaluate(()=>{window.kept=SSMPDDb.financeSnapshot;SSMPDDb.financeSnapshot=()=>Promise.reject(Error('النت اتقطع'));});await now.click('[data-ak-reload]');await now.waitForFunction(()=>/النت اتقطع/.test(document.querySelector('[data-ak-status]').textContent));
 // a screen with a calm look of its own is left alone
 await now.evaluate(()=>{SSMPDDb.financeSnapshot=kept;});await now.go('requests');await now.waitForSelector('[data-rq] .calm-top');assert.equal(await now.locator('.ak,[data-ak-head]').count(),0);
 assert.deepEqual(now.errors,[]);await was.close();await now.close();}));
console.log('PASS accounts and stores calm look 1280/390: '+n+' screens, the same buttons, fields and figures as without it, one head, no sideways scroll.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
