// Every tile and every «إجراءات سريعة» choice of the reception drawer on the HOME screen (owner 2026-12-02 «المالك زعلان جداً»), role
// reception, real Chromium, the real app shell + personal home + role-landing + reception-drawer and the REAL exported openers
// (drawer-requests, peer-handover, finance-shift-movements, fix-visit, reception-follow-up). Screens the drawer only navigates to
// (reception journey / appointments, booking cash) are reduced to the button they press, as in tests/reception-drawer.cjs.
// Each press must end in a window with a visible ✕, the target screen with its button pressed, or a clear message (toast).
// AUDIT=1 prints the table instead of asserting (used to record «before»).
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
window.SSMPDReception={render:r=>{const s=window.__rxSection||'';r.innerHTML='<div id="rx-page" data-section="'+s+'">'+(s==='appointments'?B('data-rse-spend','spend'):'')+(s==='journey'?(setTimeout(window.__todayStub,300),'')+'<details><summary>المزيد</summary>'+B('data-journey-action="quick_collect" data-id=""','quick_collect')+'</details>':'')+'</div>';},
 openSection:async k=>{window.__rxSection=k;document.querySelector('[data-goto="reception_services"]').click();return true;},openShiftOpen:async f=>{hits.push('openShiftOpen:'+f);return true;}};
/* «تشغيل اليوم» (today-operations.js) only exists after the reception journey renders — as in the app */
window.__todayStub=()=>{window.SSMPDTodayOps={ready:()=>true,context:()=>({workspace:'ws1',data:{workspace:{id:'ws1'},patients:[]}}),appointments:()=>[],actions:()=>[],day:()=>new Date().toISOString().slice(0,10),isTrial:()=>false,press:()=>Promise.resolve(),refresh:()=>Promise.resolve()};};
window.SSMPDBookingCash={render:r=>{r.innerHTML='<div id="bc-page">'+B('data-fin-action="advance-receive" data-id=""','advance-receive')+B('data-fin-action="treasury-end" data-id="s1"','treasury-end')+'<section data-bcv-advances>مقدمات الحجز</section></div>';}};

</script><script src="/assets/js/roles.js"></script><script src="/assets/js/ui-titles.js"></script><script src="/assets/js/finance/finance-today.js"></script><script src="/assets/js/role-landing.js"></script><script src="/assets/js/finance/drawer-requests.js"></script><script src="/assets/js/reception/peer-handover.js"></script><script src="/assets/js/finance/finance-shift-movements.js"></script><script src="/assets/js/reception/fix-visit.js"></script><script src="/assets/js/reception/reception-follow-up.js"></script><script src="/assets/js/reception/reception-offers.js"></script><script src="/assets/js/reception/reception-drawer.js"></script><script src="/assets/js/personal-home.js"></script><script src="/assets/js/app.js"></script><script>__homeApp.shell();</script></body></html>`;
(async()=>{const server=http.createServer((req,res)=>{const u=req.url.split('?')[0];if(u==='/'){res.setHeader('content-type','text/html; charset=utf-8');return res.end(html);}const p=path.join(root,u);if(!p.startsWith(root)||!fs.existsSync(p)){res.statusCode=404;return res.end();}res.setHeader('content-type',p.endsWith('.css')?'text/css; charset=utf-8':'text/javascript; charset=utf-8');let s=fs.readFileSync(p,'utf8');if(u==='/assets/js/app.js')s=s.slice(0,s.indexOf('  // ---------- تشغيل ----------'))+'window.__homeApp={shell:renderShell,go:switchTab};})();';res.end(s);}).listen(0);
const browser=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});
const RX={id:'rx1',name:'استقبال',role:'reception'},OPEN={show:false,state:'open',opened_at:new Date(Date.now()-3*3600e3).toISOString()};
const page=await browser.newPage({viewport:{width:1280,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
await page.goto('http://localhost:'+server.address().port);await page.waitForSelector('.personal-home');
const home=async()=>{await page.evaluate(([a,s])=>{document.querySelectorAll('[class*=backdrop],.rd-sheet,.rof-overlay,[data-rd-mine],[data-peer-send],[data-fu],[data-fv]').forEach(x=>x.remove());SHIFT=s;SSMPDAuth.currentAdmin=a;SSMPDRoleLanding.reset();SSMPDReceptionDrawer.reset();hits=[];window.__rxSection='';delete window.SSMPDTodayOps;__homeApp.shell();__homeApp.go('home');},[RX,OPEN]);await page.waitForSelector('[data-rd-home] .rd-t');};
// outcome after a press: a dialog with a visible ✕, the target button pressed, or a toast
const outcome=async()=>{for(let i=0;i<70;i++){const r=await page.evaluate(()=>{const dlg=[...document.querySelectorAll('[role=dialog],[aria-modal=true],[class*=backdrop],.rd-sheet')].filter(x=>x.isConnected&&x.getClientRects().length&&!x.matches('[data-rd-want]'));
   const x=dlg.map(d=>d.querySelector('.modal-close,[data-rd-close],[aria-label="إغلاق"],[aria-label="اقفل"],button[class*=close]')).find(b=>b&&b.getClientRects().length);const lbl=(dlg.find(d=>d.getAttribute('aria-label'))||dlg[0]||{getAttribute:()=>''}).getAttribute('aria-label');
   const pressed=hits.filter(h=>!h.startsWith('toast:'));const t=hits.filter(h=>h.startsWith('toast:'));
   if(dlg.length&&x)return 'نافذة فيها ✕'+(lbl?' ('+lbl+')':'');if(dlg.length)return 'نافذة من غير ✕ ظاهر';
   if(pressed.length)return 'فتح الشاشة ودَس «'+pressed[0]+'»';if(t.length)return 'رسالة: '+t[0].slice(6);const adv=document.querySelector('#bc-page [data-bcv-advances]');if(adv&&adv.getClientRects().length)return 'فتح «مقدمات الحجز» في درج الحجز';return '';});if(r)return r;await page.waitForTimeout(150);}return 'ولا حاجة';};
const rows=[];
const tiles=await (async()=>{await home();return page.$$eval('[data-rd-home] .rd-t',x=>x.map(e=>[e.getAttribute('data-rd'),e.querySelector('span').textContent]));})();
for(const [k,label] of tiles){await home();await page.click('[data-rd-home] [data-rd="'+k+'"]');rows.push(['تايل «'+label+'»',k,await outcome()]);}
await home();const want=await (async()=>{await page.click('[data-rd-home] [data-rd="want"]');await page.waitForSelector('[data-rd-want]');const r=await page.$$eval('[data-rd-want] [data-rd-go]',x=>x.map(e=>[e.getAttribute('data-rd-go'),(e.querySelector('b,strong')||e).childNodes[0].textContent.trim().slice(0,40)]));
  rows.push(['«إجراءات سريعة»','want',await page.locator('[data-rd-want] [data-rd-close]').isVisible()?'نافذة فيها ✕ (إجراءات سريعة)':'ولا حاجة']);await page.click('[data-rd-want] [data-rd-close]');return r;})();
for(const [k,label] of want){await home();await page.click('[data-rd-home] [data-rd="want"]');await page.waitForSelector('[data-rd-want]');await page.click('[data-rd-want] [data-rd-go="'+k+'"]>>nth=0');rows.push(['إجراءات سريعة: «'+label+'»',k,await outcome()]);}
if(process.env.AUDIT){console.log(JSON.stringify(rows));}
else{for(const r of rows){assert.notEqual(r[2],'ولا حاجة',r[0]+' does nothing');assert.notEqual(r[2],'نافذة من غير ✕ ظاهر',r[0]+': window without ✕');}for(const k of ['followup','fixvisit'])assert.ok(rows.filter(r=>r[1]===k).every(r=>r[2].startsWith('نافذة فيها ✕')),k+' opens its window from home');assert.ok(rows.find(r=>r[1]==='payout'),'«طلب صرف من الدرج» present');assert.deepEqual(errors,[]);
 console.log('drawer-every-tile-ui: ok — '+rows.length+' presses');for(const r of rows)console.log(' ',r[0],'→',r[2]);}
await browser.close();server.close();})().catch(e=>{console.error(e);process.exit(1);});
