// «طلب صرف من الدرج» from the reception drawer on the HOME screen (owner 2026-12-02, reception screenshot: the tile did nothing outside the
// reception operations section). Real Chromium, the real app shell + personal home + role-landing + reception-drawer + drawer-requests,
// role reception: the tile opens the request window by itself (status RPC), ✕ closes it, a filled request sends clinic_finance_drawer_request
// 'request'; without an open shift the tile says «افتح ورديتك الأول» and no window opens.
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/personal-home.css"><link rel="stylesheet" href="/assets/css/role-landing.css"><link rel="stylesheet" href="/assets/css/reception-drawer.css"><link rel="stylesheet" href="/assets/css/reception-shift-expenses.css"></head><body><div id="app-root"></div><script>
window.calls=[];window.hits=[];window.SHIFT={show:false,state:'open',opened_at:new Date(Date.now()-3*3600e3).toISOString()};window.SSMPDToast={show(m){hits.push('toast:'+m);},error(){}};window.SSMPDI18n={textHtml:s=>s,t:s=>s,buttonHtml:()=>''};window.SSMPD_CONFIG={centerName:'سونو'};
window.SSMPDAuth={currentAdmin:{id:'rx1',name:'استقبال',role:'reception'}};
window.SSMPDDb={unsubscribe(){},subscribeTable:()=>null,receptionWorkspaces:()=>Promise.resolve([{id:'live-ws',mode:'live'}]),client:{channel:()=>({on(){return this},subscribe(){return this}}),rpc:(n,a)=>{calls.push(n);
 if(n==='clinic_reception_shift_reminder')return Promise.resolve({data:SHIFT});
 if(n==='clinic_reception_workspaces')return Promise.resolve({data:[{id:'live-ws',mode:'live'}]});
 if(n==='clinic_reception_journey_hub_snapshot')return Promise.resolve({data:{appointments:[]}});
 if(n==='personal_home_inbox')return Promise.resolve({data:{notices:[],unread:0,limited:false}});if(n==='personal_home_rating_queue')return Promise.resolve({data:[]});
 if(n==='clinic_finance_drawer_request'){calls.push('drawer:'+a.p_action+':'+JSON.stringify(a.p));if(a.p_action==='status')return Promise.resolve({data:window.DRW});if(a.p_action==='request')return Promise.resolve({data:{id:'r1'}});}
 return Promise.resolve({data:{generated_at:new Date().toISOString(),tasks:null,content:null,supplies:[]}});}}};
window.DRW={shift_id:'s1',can_request:true,cash:500,employees:[{subject:'e1',name:'موظف تجريبي'}],suppliers:[{id:'v1',name:'مورد تجريبي'}],mine:[]};
/* the existing screens, reduced to the buttons the drawer presses */
const B=(attr,t)=>'<button type="button" '+attr+' onclick="hits.push(\\''+t+'\\')">'+t+'</button>';
window.SSMPDReception={render:r=>{const s=window.__rxSection||'';r.innerHTML='<div id="rx-page" data-section="'+s+'">'+(s==='appointments'?B('data-rse-spend','spend'):'')+(s==='journey'?'<details><summary>المزيد</summary>'+B('data-journey-action="quick_collect" data-id=""','quick_collect')+'</details>':'')+'</div>';},
 openSection:async k=>{window.__rxSection=k;document.querySelector('[data-goto="reception_services"]').click();return true;},openShiftOpen:async f=>{hits.push('openShiftOpen:'+f);return true;}};
window.SSMPDBookingCash={render:r=>{r.innerHTML='<div id="bc-page">'+B('data-fin-action="advance-receive" data-id=""','advance-receive')+B('data-fin-action="treasury-end" data-id="s1"','treasury-end')+'<section data-bcv-advances>مقدمات الحجز</section></div>';}};
window.SSMPDPeerHandover={openSend:()=>{hits.push('peer.openSend');}};
</script><script src="/assets/js/roles.js"></script><script src="/assets/js/ui-titles.js"></script><script src="/assets/js/finance/finance-today.js"></script><script src="/assets/js/role-landing.js"></script><script src="/assets/js/finance/drawer-requests.js"></script><script src="/assets/js/reception/reception-drawer.js"></script><script src="/assets/js/personal-home.js"></script><script src="/assets/js/app.js"></script><script>__homeApp.shell();</script></body></html>`;
(async()=>{const server=http.createServer((req,res)=>{const u=req.url.split('?')[0];if(u==='/'){res.setHeader('content-type','text/html; charset=utf-8');return res.end(html);}const p=path.join(root,u);if(!p.startsWith(root)||!fs.existsSync(p)){res.statusCode=404;return res.end();}res.setHeader('content-type',p.endsWith('.css')?'text/css; charset=utf-8':'text/javascript; charset=utf-8');let s=fs.readFileSync(p,'utf8');if(u==='/assets/js/app.js')s=s.slice(0,s.indexOf('  // ---------- تشغيل ----------'))+'window.__homeApp={shell:renderShell,go:switchTab};})();';res.end(s);}).listen(0);
const browser=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});
const RX={id:'rx1',name:'استقبال',role:'reception'},OPEN={show:false,state:'open',opened_at:new Date(Date.now()-3*3600e3).toISOString()};
const home=async(page)=>{await page.evaluate(([a,s])=>{SHIFT=s;SSMPDAuth.currentAdmin=a;SSMPDRoleLanding.reset();SSMPDReceptionDrawer.reset();hits=[];calls=[];__homeApp.shell();__homeApp.go('home');},[RX,OPEN]);await page.waitForSelector('[data-rd-home] .rd-t');};
try{for(const width of [1280,390]){const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));await page.goto('http://localhost:'+server.address().port);await page.waitForSelector('.personal-home');
 await home(page);assert.equal(await page.locator('[data-rdr-new]').count(),0,'no reception card on the home screen');
 // 1) the tile opens the request window by itself
 await page.click('[data-rd="payout"]');await page.waitForSelector('.rdr-modal');
 assert.ok((await page.evaluate(()=>calls)).some(c=>c.startsWith('drawer:status')),'status RPC');
 assert.match(await page.textContent('.rdr-modal'),/نوع الصرف/);assert.match(await page.textContent('.rdr-modal'),/500\.00/);
 // ✕ closes (rule 10)
 assert.ok(await page.locator('.rdr-modal .modal-close').isVisible(),'✕ visible');await page.click('.rdr-modal .modal-close');assert.equal(await page.locator('.rdr-modal').count(),0,'✕ closes');
 // 2) a filled request is sent
 await page.click('[data-rd="payout"]');await page.waitForSelector('.rdr-modal');
 await page.selectOption('.rdr-modal [name=subject]','e1');await page.fill('.rdr-modal [name=amount]','250');await page.fill('.rdr-modal [name=reason]','سلفة شخصية');
 await page.click('.rdr-modal button[type=submit]');await page.waitForFunction(()=>!document.querySelector('.rdr-modal'));
 const req=(await page.evaluate(()=>calls)).find(c=>c.startsWith('drawer:request:'));assert.ok(req,'request RPC sent');const p=JSON.parse(req.slice('drawer:request:'.length));
 assert.deepEqual([p.kind,p.amount,p.subject,p.reason],['advance',250,'e1','سلفة شخصية']);assert.ok(p.token,'idempotency key');
 assert.ok((await page.evaluate(()=>hits)).includes('toast:الطلب اتبعت للموافقة'));
 // 3) no open shift: the reason, no window
 await page.evaluate(()=>{DRW={shift_id:null,can_request:false};});await page.click('[data-rd="payout"]');
 await page.waitForFunction(()=>hits.some(h=>h.includes('افتح ورديتك الأول')));assert.equal(await page.locator('.rdr-modal').count(),0,'no window without a shift');
 await page.evaluate(()=>{DRW={shift_id:'s1',can_request:true,cash:500,employees:[{subject:'e1',name:'موظف تجريبي'}],suppliers:[],mine:[]};});
 assert.deepEqual(errors,[]);await page.close();}
 console.log('drawer-payout-anywhere-ui: ok');
}finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exit(1);});
