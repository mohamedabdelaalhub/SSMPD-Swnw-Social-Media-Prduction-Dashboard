// «خصم من المرتب / تغيير أقساط — مستني موافقتك» in the home «شغلي النهارده» card (role-landing.js, owner 2026-12-08).
// Real Chromium at 1280 and 390, the real app shell + personal home + roles.js + role-landing.js + finance-today.js, and the REAL
// employee-debt.js panel inside «طلبات صرف من الدرج». A mocked backend copies the server rule of clinic_finance_employee_debt(_change):
// 'list' gives an inbox only to financial_manager / super_admin and never the requester's own; 'review' refuses everyone else.
//   * financial manager: the lines show; «افتح الطلب» opens the request highlighted; «موافقة» calls review {id, ok:true};
//     the change line opens its row; «رفض» asks the reason and calls the change review {id, ok:false, note};
//   * accountant (not FM): no line, no debt read;   * the requester (FM who asked): no line for own request.
// RL_SHOTS=<dir> saves the owner screenshots (deviceScaleFactor 2) and the card HTML for layout-check.
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/personal-home.css"><link rel="stylesheet" href="/assets/css/role-landing.css"></head><body><div id="app-root"></div><script>
window.calls=[];window.SSMPDToast={show(m){window.__toast=m;},error(m){window.__toast=m;}};window.SSMPDI18n={textHtml:s=>s,t:s=>s,buttonHtml:()=>''};window.SSMPD_CONFIG={centerName:'سونو'};
window.SSMPDAuth={currentAdmin:{id:'fm1',name:'مدير مالي',role:'financial_manager',module_permissions:[{module_key:'accounting',can_view:true}]}};
window.DEBTS=[{id:'d-1',by_id:'acc1',by:'محاسب',person_id:'p1',person_name:'سارة محمود',relation:'self',amount:1500,months:3,installment:500,first_month:'2027-01-01',kind:'service',visit_no:'V-12',reason:'كشف ابن الموظف',status:'pending',at:'2026-12-08T08:00:00Z'},
 {id:'d-2',by_id:'fm2',by:'مدير مالي 2',person_id:'p2',person_name:'كريم حسن',relation:'self',amount:420,months:1,installment:420,first_month:'2027-01-01',kind:'convert',reason:'اتسجل كاش بالغلط',status:'pending',at:'2026-12-08T09:00:00Z'}];
window.CHANGES=[{id:'c-1',by_id:'acc1',by:'محاسب',person_name:'أحمد علي',amount:1200,kind:'postpone',reason:'ظروف عائلية',status:'pending',before:[{month:'2027-01-01',amount:600},{month:'2027-02-01',amount:600}],after:[{month:'2027-02-01',amount:600},{month:'2027-03-01',amount:600}],at:'2026-12-08T10:00:00Z'}];
const reviewer=()=>['financial_manager','super_admin'].includes(SSMPDAuth.currentAdmin.role),me=()=>SSMPDAuth.currentAdmin.id;
const list=rows=>({can_review:reviewer(),can_request:reviewer(),inbox:reviewer()?rows.filter(x=>x.status==='pending'&&x.by_id!==me()).map(x=>Object.assign({},x,{mine:false})):[],items:rows.filter(x=>reviewer()||x.by_id===me()).map(x=>Object.assign({},x,{mine:x.by_id===me()})),balances:[]});
const review=(rows,p)=>{if(!reviewer())return {error:{message:'الموافقة للمدير المالي أو المالك بس'}};const x=rows.find(y=>y.id===p.id);if(x.by_id===me())return {error:{message:'الموافقة لازم من شخص غير اللي طلب'}};if(p.ok!==true&&p.ok!==false)return {error:{message:'حدد القرار'}};if(!p.ok&&!(p.note&&p.note.length>=3))return {error:{message:'اكتب سبب الرفض'}};x.status=p.ok?'approved':'rejected';x.note=p.note||null;return {data:x};};
window.SSMPDDb={unsubscribe(){},subscribeTable:()=>null,client:{channel:()=>({on(){return this},subscribe(){return this}}),rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);
 if(n==='clinic_finance_overview')return Promise.resolve({data:{can_review:reviewer(),needs:[{kind:'handover',count:2},{kind:'requests',count:1}]}});
 if(n==='clinic_finance_employee_debt')return Promise.resolve(a.p_action==='list'?{data:list(DEBTS)}:a.p_action==='review'?review(DEBTS,a.p):{error:{message:'?'}});
 if(n==='clinic_finance_employee_debt_change')return Promise.resolve(a.p_action==='list'?{data:list(CHANGES)}:a.p_action==='review'?review(CHANGES,a.p):{error:{message:'?'}});
 if(n==='personal_home_inbox')return Promise.resolve({data:{notices:[],unread:0,limited:false}});if(n==='personal_home_rating_queue')return Promise.resolve({data:[]});
 return Promise.resolve({data:{generated_at:new Date().toISOString(),tasks:null,content:null,supplies:[]}});}}};
window.SSMPDFinanceControls={panel:()=>''};window.SSMPDFinanceCash={openSection:id=>{window.__cash=id;}};
window.SSMPDRenderAccounting={selectSection:(sub,sec)=>{window.__acc=[sub,sec];},render:r=>{const s=window.__acc||[];r.innerHTML='<div id="acc-page" data-sub="'+(s[0]||'')+'" data-section="'+(s[1]||'')+'"><h2>الحسابات</h2><div style="height:1400px">طلبات صرف من الدرج</div>'+(s[1]==='drawer-requests'?SSMPDFinanceControls.panel('drawer-requests',{},{}):'')+'</div>';}};
</script><script src="/assets/js/roles.js"></script><script src="/assets/js/ui-titles.js"></script><script src="/assets/js/finance/finance-today.js"></script><script src="/assets/js/hr/employee-debt.js"></script><script src="/assets/js/role-landing.js"></script><script src="/assets/js/personal-home.js"></script><script src="/assets/js/app.js"></script><script>__homeApp.shell();</script></body></html>`;
(async()=>{const server=http.createServer((req,res)=>{const u=req.url.split('?')[0];if(u==='/'){res.setHeader('content-type','text/html; charset=utf-8');return res.end(html);}const p=path.join(root,u);if(!p.startsWith(root)||!fs.existsSync(p)){res.statusCode=404;return res.end();}res.setHeader('content-type',p.endsWith('.css')?'text/css; charset=utf-8':/\.(woff2?)$/.test(p)?'font/woff2':'text/javascript; charset=utf-8');let s=fs.readFileSync(p,u.endsWith('.woff2')?null:'utf8');if(u==='/assets/js/app.js')s=s.slice(0,s.indexOf('  // ---------- تشغيل ----------'))+'window.__homeApp={shell:renderShell,go:switchTab};})();';res.end(s);}).listen(0);
const browser=await chromium.launch({args:['--no-sandbox']});const shots=process.env.RL_SHOTS;
const FM={id:'fm1',name:'مدير مالي',role:'financial_manager',module_permissions:[{module_key:'accounting',can_view:true}]};
const as=async(page,admin)=>{await page.evaluate(a=>{SSMPDAuth.currentAdmin=a;SSMPDRoleLanding.reset();window.__acc=null;window.calls.length=0;__homeApp.shell();__homeApp.go('home');},admin);await page.waitForSelector('.personal-home');await page.waitForSelector('[data-rl-kind="finance"] .rl-sub');await page.waitForFunction(()=>/مستنياك/.test(document.querySelector('[data-rl-kind="finance"] .rl-sub').textContent));};
const lines=page=>page.$$eval('[data-rl-debt-row] b',x=>x.map(e=>e.textContent));
try{for(const width of [1280,390]){const page=await browser.newPage({viewport:{width,height:900},deviceScaleFactor:shots?2:1}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.goto('http://localhost:'+server.address().port);await page.waitForSelector('.personal-home');
 await page.evaluate(()=>{DEBTS.forEach(x=>{x.status='pending';x.note=null;});CHANGES.forEach(x=>{x.status='pending';x.note=null;});});
 // financial manager: each request is its own clear line
 await as(page,FM);await page.waitForSelector('[data-rl-debt-row]');
 assert.deepEqual(await lines(page),['خصم من المرتب — سارة محمود — 1,500.00 ج.م — مستني موافقتك','خصم من المرتب — كريم حسن — 420.00 ج.م — مستني موافقتك','تغيير أقساط — أحمد علي — تأجيل قسط — مستني موافقتك']);
 assert.match(await page.textContent('[data-rl-kind="finance"] .rl-sub'),/6 حاجات مستنياك/);
 const size=await page.evaluate(()=>({w:innerWidth,s:document.documentElement.scrollWidth}));assert(size.s<=size.w+1,'no sideways scroll');
 if(shots){const card=page.locator('[data-rl-kind="finance"]');const bb=await card.evaluate(e=>{const r=e.getBoundingClientRect();return {x:r.left+scrollX,y:r.top+scrollY,width:r.width,height:r.height};});await page.screenshot({path:path.join(shots,'employee-debt-today-'+width+'.png'),fullPage:true,clip:{x:Math.max(0,bb.x-8),y:Math.max(0,bb.y-8),width:Math.min(width,bb.width+16),height:bb.height+16}});
  fs.writeFileSync(path.join(shots,'employee-debt-today-'+width+'.html'),(await page.content()).replace(/<script[\s\S]*?<\/script>/g,'').replace(/(href|src)="\/?assets/g,'$1="'+root+'/assets'));}
 // «افتح الطلب» → «طلبات صرف من الدرج» on that request, highlighted and in view
 await page.click('[data-rl-debt="d-1"]');await page.waitForSelector('#acc-page[data-sub="cash"][data-section="drawer-requests"]');assert.equal(await page.evaluate(()=>window.__cash),'drawer-requests');
 await page.waitForSelector('tr.rl-focus [data-emd-ok="d-1"]');await page.waitForTimeout(700);
 assert.equal(await page.$eval('tr.rl-focus',r=>{const b=r.getBoundingClientRect();return b.top>=0&&b.bottom<=innerHeight;}),true,'the request row is on screen');
 assert.equal(await page.locator('tr.rl-focus').count(),1);
 // «موافقة» on that row (the existing employee-debt.js button) → the right RPC and payload
 await page.click('tr.rl-focus [data-emd-ok="d-1"]');await page.waitForFunction(()=>!document.querySelector('[data-emd-ok="d-1"]'));
 assert.deepEqual((await page.evaluate(()=>calls)).filter(c=>c[1].p_action==='review'),[['clinic_finance_employee_debt',{p_action:'review',p:{id:'d-1',ok:true}}]]);
 assert.equal(await page.evaluate(()=>DEBTS[0].status),'approved');
 // back home: the approved one is gone; the change line opens its row; «رفض» asks the reason
 await as(page,FM);await page.waitForSelector('[data-rl-debt-row]');assert.equal((await lines(page)).length,2);
 await page.click('[data-rl-debt="c-1"]');await page.waitForSelector('tr.rl-focus [data-emd-cno="c-1"]');
 page.once('dialog',dlg=>dlg.accept('الموظف طلب يدفع كاش'));await page.click('tr.rl-focus [data-emd-cno="c-1"]');await page.waitForFunction(()=>!document.querySelector('[data-emd-cno="c-1"]'));
 assert.deepEqual((await page.evaluate(()=>calls)).filter(c=>c[1].p_action==='review'),[['clinic_finance_employee_debt_change',{p_action:'review',p:{id:'c-1',ok:false,note:'الموظف طلب يدفع كاش'}}]]);
 // the requester (fm2 asked for d-2, which is all that is left): no line
 await as(page,{id:'fm2',name:'مدير مالي 2',role:'financial_manager',module_permissions:[{module_key:'accounting',can_view:true}]});await page.waitForTimeout(300);
 assert.equal(await page.locator('[data-rl-debt-row]').count(),0,'the requester never sees own request');
 // accountant (not FM): no line, no debt read at all
 await page.evaluate(()=>{DEBTS.forEach(x=>{x.status='pending';});});
 await as(page,{id:'acc2',name:'محاسب 2',role:'accountant',module_permissions:[{module_key:'accounting',can_view:true}]});await page.waitForTimeout(300);
 assert.equal(await page.locator('[data-rl-debt-row]').count(),0);assert.equal((await page.evaluate(()=>calls)).filter(c=>/employee_debt/.test(c[0])).length,0);
 assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS role-landing employee debt 1280/390: FM sees «خصم من المرتب / تغيير أقساط — مستني موافقتك» lines, «افتح الطلب» opens «طلبات صرف من الدرج» highlighted, «موافقة» → clinic_finance_employee_debt review {id,ok:true}, «رفض» → change review {id,ok:false,note}; requester and accountant see nothing; mocked RPCs');
}finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exit(1)});
