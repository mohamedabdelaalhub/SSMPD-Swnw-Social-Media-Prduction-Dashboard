// «⚡ إجراءات سريعة» for the super admin / general manager (owner 2026-11-30 «ازاي سوبر ادمن ومالك ماليش صلاحية علي حاجة في الداشبورد»).
// Real Chromium, the real app shell + reception-drawer.js + quick-actions-fab.js, roles super_admin (no reception) / general_manager / accountant / reception.
// Server side proven per row by tests/quick-actions-super-admin-live-rollback.sql (hub dry-run as super admin bd5a528f on the live workspace).
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/personal-home.css"><link rel="stylesheet" href="/assets/css/role-landing.css"><link rel="stylesheet" href="/assets/css/reception-drawer.css"></head><body><div id="app-root"></div><script>
window.calls=[];window.hits=[];window.SHIFT={show:false,state:'open',opened_at:new Date(Date.now()-3*3600e3).toISOString()};window.SSMPDToast={show(m){hits.push('toast:'+m);},error(){}};window.SSMPDI18n={textHtml:s=>s,t:s=>s,buttonHtml:()=>''};window.SSMPD_CONFIG={centerName:'سونو'};
window.SSMPDAuth={currentAdmin:{id:'rx1',name:'استقبال',role:'reception'}};
window.SSMPDDb={unsubscribe(){},subscribeTable:()=>null,receptionWorkspaces:()=>Promise.resolve([{id:'live-ws',mode:'live'}]),client:{channel:()=>({on(){return this},subscribe(){return this}}),rpc:(n,a)=>{calls.push(n);
 if(n==='clinic_reception_shift_reminder')return Promise.resolve({data:SHIFT});
 if(n==='clinic_finance_drawer_request')return Promise.resolve({data:{shift_id:window.MGR_SHIFT||null,can_request:!!window.MGR_SHIFT}});
 if(n==='clinic_finance_main_custody')return Promise.resolve({data:{configured:true,my_collection_register:window.MGR_REG||null}});
 if(n==='clinic_reception_workspaces')return Promise.resolve({data:[{id:'live-ws',mode:'live'}]});
 if(n==='clinic_reception_journey_hub_snapshot')return Promise.resolve({data:{appointments:[]}});
 if(n==='personal_home_inbox')return Promise.resolve({data:{notices:[],unread:0,limited:false}});if(n==='personal_home_rating_queue')return Promise.resolve({data:[]});
 return Promise.resolve({data:{generated_at:new Date().toISOString(),tasks:null,content:null,supplies:[]}});}}};
/* the existing screens, reduced to the buttons the drawer presses */
const B=(attr,t)=>'<button type="button" '+attr+' onclick="hits.push(\\''+t+'\\')">'+t+'</button>';
window.SSMPDReception={render:r=>{const s=window.__rxSection||'';r.innerHTML='<div id="rx-page" data-section="'+s+'">'+(s==='appointments'?B('data-rse-spend','spend'):'')+(s==='journey'?'<details><summary>المزيد</summary>'+B('data-journey-action="quick_collect" data-id=""','quick_collect')+'</details>':'')+'</div>';},
 openSection:async k=>{window.__rxSection=k;document.querySelector('[data-goto="reception_services"]').click();return true;},openShiftOpen:async f=>{hits.push('openShiftOpen:'+f);return true;}};
window.SSMPDBookingCash={render:r=>{r.innerHTML='<div id="bc-page">'+B('data-fin-action="advance-receive" data-id=""','advance-receive')+B('data-fin-action="treasury-end" data-id="s1"','treasury-end')+'<section data-bcv-advances>مقدمات الحجز</section></div>';}};
window.SSMPDPeerHandover={openSend:()=>{hits.push('peer.openSend');}};
</script><script src="/assets/js/roles.js"></script><script src="/assets/js/ui-titles.js"></script><script src="/assets/js/finance/finance-today.js"></script><script src="/assets/js/role-landing.js"></script><script src="/assets/js/reception/reception-drawer.js"></script><script src="/assets/js/quick-actions-fab.js"></script><script src="/assets/js/personal-home.js"></script><script src="/assets/js/app.js"></script><script>__homeApp.shell();</script></body></html>`;
(async()=>{const server=http.createServer((req,res)=>{const u=req.url.split('?')[0];if(u==='/'){res.setHeader('content-type','text/html; charset=utf-8');return res.end(html);}const p=path.join(root,u);if(!p.startsWith(root)||!fs.existsSync(p)){res.statusCode=404;return res.end();}res.setHeader('content-type',p.endsWith('.css')?'text/css; charset=utf-8':'text/javascript; charset=utf-8');let s=fs.readFileSync(p,'utf8');if(u==='/assets/js/app.js')s=s.slice(0,s.indexOf('  // ---------- تشغيل ----------'))+'window.__homeApp={shell:renderShell,go:switchTab};})();';res.end(s);}).listen(0);
const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});
const SA={id:'sa1',name:'المالك',role:'super_admin'},GM={id:'gm1',name:'المدير العام',role:'general_manager'},ACC={id:'ac1',name:'محاسب',role:'accountant'},RX={id:'rx1',name:'استقبال',role:'reception'};
const as=async(page,admin,shift,reg)=>{await page.evaluate(([a,s,g])=>{SSMPDAuth.currentAdmin=a;window.MGR_SHIFT=s;window.MGR_REG=g||null;SSMPDReceptionDrawer.reset();hits=[];calls.length=0;window.__rxSection='';document.querySelectorAll('[data-rd-want]').forEach(x=>x.remove());SSMPDQuickFab.sync();},[admin,shift,reg]);};
const sheet=async page=>{await page.click('[data-qa-fab]');await page.waitForSelector('[data-rd-want] [data-rd-go]');return page.$$eval('[data-rd-want] [data-rd-go]:not([hidden])',x=>x.map(e=>e.getAttribute('data-rd-go')));};
try{for(const width of [1280,390]){const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.goto('http://localhost:'+server.address().port);await page.waitForSelector('.personal-home');
 // accountant: no button
 await as(page,ACC,null);assert.equal(await page.locator('[data-qa-fab]').count(),0,'accountant: no quick actions');
 // super admin (no reception role), live, NO own shift
 await as(page,SA,null);await page.waitForSelector('[data-qa-fab]');
 await page.evaluate(()=>{const h=document.querySelector('[data-rd-home]');return h&&SSMPDReceptionDrawer.mountHome(h.parentElement);});
 assert.equal(await page.locator('[data-rd-home]').count(),0,'«درجي» strip stays reception-only (re-drawn as the super admin)');
 let rows=await sheet(page);
 assert.deepEqual(rows,['collect','refund'].concat(rows.filter(k=>k==='followup'||k==='fixvisit'||k==='offers'||k==='nyreport')),'no drawer: only rows that work without a drawer');
 assert(rows.includes('nyreport'),'«تقرير خصم رأس السنة» (20261219500000, a read — no drawer needed) for the super admin');
 for(const k of ['expense','advance','payout','peer','end','mydetail','open_shift'])assert(!rows.includes(k),'hidden without own shift: '+k);
 assert((await page.evaluate(()=>calls)).includes('clinic_finance_drawer_request'),'own shift read from the server');
 assert(await page.locator('[data-rd-mgr-note]').isVisible(),'note: drawer rows need your own shift');
 // ✕ closes (rule 10)
 await page.click('[data-rd-want] [data-rd-close]');assert.equal(await page.locator('[data-rd-want]').count(),0,'✕ closes');
 // «مريض عايز يدفع» → the existing quick collect form
 await sheet(page);await page.click('[data-rd-want] [data-rd-go="collect"]');await page.waitForFunction(()=>hits.includes('quick_collect'),null,{timeout:8000});
 // «مريض عايز فلوسه ترجع» → advances list
 await as(page,SA,null);await sheet(page);await page.click('[data-rd-want] [data-rd-go="refund"]');await page.waitForSelector('#bc-page [data-bcv-advances]');
 // super admin WITH his own open shift: drawer rows shown and pressing them reaches the existing buttons
 await as(page,SA,'s-own');rows=await sheet(page);
 for(const k of ['collect','expense','advance','peer','end','refund'])assert(rows.includes(k),'with own shift: '+k);
 assert(!rows.includes('open_shift'),'«افتح ورديتي» never offered to a manager');
 assert.equal(await page.locator('[data-rd-mgr-note]').count(),0,'no note when the shift is open');
 await page.click('[data-rd-want] [data-rd-go="advance"]');await page.waitForFunction(()=>hits.includes('advance-receive'),null,{timeout:8000});
 await as(page,SA,'s-own');await sheet(page);await page.click('[data-rd-want] [data-rd-go="end"]');await page.waitForFunction(()=>hits.includes('treasury-end'),null,{timeout:8000});
 await as(page,SA,'s-own');await sheet(page);await page.click('[data-rd-want] [data-rd-go="peer"]');await page.waitForFunction(()=>hits.includes('peer.openSend'),null,{timeout:8000});
 await as(page,SA,'s-own');await sheet(page);await page.click('[data-rd-want] [data-rd-go="expense"]');await page.waitForFunction(()=>hits.includes('spend'),null,{timeout:8000});
 // search box works for the manager too
 await as(page,SA,'s-own');await sheet(page);await page.fill('[data-rd-want] .rd-sheet-q','عربون');
 assert.deepEqual(await page.$$eval('[data-rd-want] [data-rd-go]:not([hidden])',x=>x.map(e=>e.getAttribute('data-rd-go'))),['advance']);
 await page.keyboard.press('Escape');
 // main custody PR: a collection register assigned to the super admin and no open shift → «لسه ما فتحتش ورديتي» offered, note names it
 await as(page,SA,null,{id:'r-own',name:'خزينة تحصيل — المالك'});rows=await sheet(page);assert(rows.includes('open_shift'),'«افتح ورديتي» once a register is his');
 assert.match(await page.locator('[data-rd-mgr-note]').innerText(),/خزينة تحصيل — المالك/);
 await page.click('[data-rd-want] [data-rd-go="open_shift"]');await page.waitForFunction(()=>hits.some(h=>/^openShiftOpen/.test(h)),null,{timeout:8000});
 // general manager: same as the super admin
 await as(page,GM,null);await page.waitForSelector('[data-qa-fab]');rows=await sheet(page);assert(rows.includes('collect')&&!rows.includes('end'),'GM like SA');
 await page.click('[data-rd-want] [data-rd-close]');
 // reception unchanged: full sheet incl. «افتح ورديتي», no manager note, no drawer-status read
 await as(page,RX,null);await page.waitForSelector('[data-qa-fab]');rows=await sheet(page);
 for(const k of ['collect','expense','advance','refund','peer','end','open_shift'])assert(rows.includes(k),'reception keeps: '+k);assert(!rows.includes('nyreport'),'«تقرير خصم رأس السنة» is not a reception row');
 assert.equal(await page.locator('[data-rd-mgr-note]').count(),0);assert(!(await page.evaluate(()=>calls)).includes('clinic_finance_drawer_request'));
 const ov=await page.evaluate(()=>document.documentElement.scrollWidth-innerWidth);assert(ov<=1,'overflow '+width+': '+ov);
 assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS quick actions for super admin / GM 1280/390: «⚡ إجراءات سريعة» shown (accountant: no), «درجي» strip stays reception-only; no own shift → only collect / refund / follow-up / fix-visit + note; own shift → drawer rows reach the existing buttons (advance / end / peer / expense); «افتح ورديتي» only once a collection register is his; ✕ + search; reception unchanged');
}finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exitCode=1;});