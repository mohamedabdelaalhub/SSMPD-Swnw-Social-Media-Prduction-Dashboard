// ci:fast
// Covers assets/js/today/today-operations.js, assets/js/today/today-operations-queue.js and assets/js/today/today-auto-bookings.js (loaded by the first).
// «تشغيل اليوم» shook / jumped while scrolling (owner 2026-12-10 «بترعش / مش ثابتة», Chrome on a Mac, desktop width).
// Causes found in a real browser:
//  1. the silent refresh every 60 s rewrote the whole board; while the board was empty the sticky-top measure forced a layout and the
//     browser clamped the page back to the TOP (scrollY → 0). The tiles row also vanished for ~60 ms (sticky top shrank and grew back).
//  2. the open side panel («الغرف والطابور») lost its ✕ for ~60 ms after each 10 s queue refresh (its header jumped).
//  3. when «حجوزات آلية» failed to load, every repaint re-ran the load — ~12 server calls and repaints a second, forever.
// Real Chromium, every stylesheet of index.html, the real today layers, a reception member, 1900×1000 + Chrome zoom 90%.
// The page clock is pinned to 12:00 Cairo of today (tests/helpers/fixed-day.cjs): with the real hour the board read differently just after
// midnight Cairo (every appointment still ahead) and «scrolled down first» failed on main's 2026-12-10 22:00 UTC run (issue #1373).
const day=require('./helpers/fixed-day.cjs');
const fs=require('fs'),os=require('os'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const ROOT=path.resolve(__dirname,'..');
const idx=fs.readFileSync(path.join(ROOT,'index.html'),'utf8');
const css=[...idx.matchAll(/href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]);
const LAYERS=['ui-motion','today/today-operations','today/today-operations-consistency','today/today-operations-display','today/today-operations-unified','today/today-operations-finalize','today/today-operations-queue'];
const W=1900,H=1000;
async function board(browser,{autoFails=false,zoom=1}={}){
 const p=await browser.newPage({viewport:{width:W,height:zoom<1?720:H},timezoneId:'Africa/Cairo'});const errs=[];p.on('pageerror',e=>errs.push(e.message));
 const file=path.join(fs.mkdtempSync(path.join(os.tmpdir(),'steady-')),'page.html');
 fs.writeFileSync(file,'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><base href="file://'+ROOT+'/">'+css.map(h=>'<link rel="stylesheet" href="'+h+'">').join('')+
  '</head><body class="calm"><header class="topbar" style="position:sticky;top:0;height:64px;background:#fff;z-index:30">Swnw</header><div id="view-container" style="padding:12px"><main id="host"></main></div></body></html>');
 await day.pinPage(p);await p.goto('file://'+file);
 await p.evaluate(autoFails=>{const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const at=h=>new Date(Date.UTC(+day.slice(0,4),+day.slice(5,7)-1,+day.slice(8,10),h-2,0)).toISOString(),qs=['completed','waiting','expected','in_service','completed'],apps=[];
  for(let i=0;i<90;i++)apps.push({id:'a'+i,patient_id:'p'+i,patient_name:'مريض تجريبي '+i,file_no:'F'+i,phone:'0100'+i,provider_id:'d'+(i%5),provider_name:'د. طبيب '+(i%5),department:'عيادة',service_name:'كشف',starts_at:at(9+Math.floor(i/7)),queue_status:qs[i%5],priority:0,wait_minutes:5,visit_id:i%5===0?'v'+i:null,can_view_finance:true,patient_due:0,patient_payable_total:300,due_invoices:[]});
  const snap={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[0,1,2,3,4].map(i=>({provider_id:'d'+i,status:'started'})),help_requests:[],events:[],outbox:[],appointments:apps};
  const queue={date:day,rooms:[1,2,3,4,5,6].map(i=>({id:'r'+i,label:'عيادة '+i,kind:'clinic',active:true,assignment:{provider_id:'d'+(i%5),doctor_name:'د. طبيب '+i}})),doctors:[0,1,2,3,4].map(i=>({provider_id:'d'+i,name:'د. طبيب '+i,room_label:'عيادة '+i,current_no:i+3,waiting_nos:[i+4,i+5,i+6]})),departments:[],dept_tickets:[],calls:[]};
  window.__calls={};const ok=d=>({data:JSON.parse(JSON.stringify(d)),error:null});
  window.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};window.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>false};
  window.SSMPDDb={client:{rpc:async(n,a)=>{window.__calls[n]=(window.__calls[n]||0)+1;
   if(n==='clinic_reception_journey_hub_snapshot')return ok(snap);
   if(n==='clinic_reception_queue')return ok(a.p_action==='state'?queue:{bookings:[]});
   if(n==='clinic_reception_auto_booking')return autoFails?{data:null,error:{message:'تعذر'}}:ok({bookings:[],can_manage:false});
   if(/fallback|auto_book/.test(n))return ok({bookings:[],rows:[]});
   return ok({});}}};
  window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};},autoFails);
 for(const f of LAYERS)await p.addScriptTag({path:path.join(ROOT,'assets/js/'+f+'.js')});
 await p.evaluate(()=>{const host=document.querySelector('#host');host.innerHTML=window.SSMPDReceptionModules.panel('journey',{host,workspace:'ws1',data:{invoices:[]},modal:()=>null,field:()=>'',select:()=>''});});
 for(let i=0;i<40&&!(await p.locator('.journey-hour .journey-chip').count());i++)await p.clock.runFor(100);
 await p.clock.runFor(1500);
 if(zoom!==1)await p.evaluate(z=>{document.documentElement.style.zoom=String(z);},zoom);
 await p.waitForTimeout(150);
 await p.evaluate(()=>{window.__ls=[];new PerformanceObserver(l=>{for(const e of l.getEntries())window.__ls.push(+e.value.toFixed(4));}).observe({type:'layout-shift'});});
 return {p,errs};}
const look=p=>p.evaluate(()=>{const t=document.querySelector('.journey-top'),pn=document.querySelector('[data-tds-panel~="rooms"]'),r=document.querySelector('[data-journey-root]');
 return {y:Math.round(scrollY),top:Math.round(t.getBoundingClientRect().height),open:r.dataset.tdsOpen||'',x:!!(pn&&pn.querySelector('[data-tds-close]')),panelTop:pn?Math.round(pn.scrollTop):null};});
(async()=>{const browser=await chromium.launch();try{
 for(const zoom of [1,0.9]){
  // 1. page scroll survives the 60 s refresh; the sticky top never shrinks
  {const {p,errs}=await board(browser,{zoom});await p.mouse.move(W-300,H/2);for(let i=0;i<4;i++){await p.mouse.wheel(0,120);await p.clock.runFor(50);}
   await p.evaluate(()=>scrollTo(0,Math.min(480,document.documentElement.scrollHeight-innerHeight-20)));await p.clock.runFor(100);
   await p.waitForTimeout(100);await p.evaluate(()=>{window.__ls=[];});
   const start=await look(p);assert(start.y>50,'scrolled down first @'+zoom+' y='+start.y);
   await p.clock.runFor(59000);const seen=new Set();for(let i=0;i<300;i++){await p.clock.runFor(10);const s=await look(p);seen.add(s.y+'/'+s.top);}
   assert.equal(await p.evaluate(()=>window.__calls.clinic_reception_journey_hub_snapshot),2,'the 60 s refresh ran @'+zoom);
   assert.deepEqual([...seen],[start.y+'/'+start.top],'page stays where it was and the sticky top keeps its height through the refresh @'+zoom);
   assert.deepEqual(await p.evaluate(()=>window.__ls),[],'no layout shift @'+zoom);assert.deepEqual(errs,[]);await p.close();}
  // 2. with «الغرف والطابور» open: the panel keeps its ✕ and scroll through the 10 s queue refreshes and the 60 s board refresh
  {const {p,errs}=await board(browser,{zoom});await p.locator('[data-tds-tile="rooms"]').click();await p.clock.runFor(300);
   await p.mouse.move(200,H/2);for(let i=0;i<5;i++){await p.mouse.wheel(0,120);await p.clock.runFor(50);}
   for(let i=0;i<20;i++){await p.clock.runFor(100);await p.waitForTimeout(20);}
   const start=await look(p);assert.equal(start.open,'rooms');assert(start.x,'✕ on the panel (rule 10)');assert(start.panelTop>100,'panel scrolled by the wheel @'+zoom);assert.equal(start.y,0,'wheel over the panel never scrolls the page behind it');
   await p.evaluate(()=>{window.__ls=[];});const seen=new Set();for(let i=0;i<650;i++){await p.clock.runFor(100);const s=await look(p);seen.add(JSON.stringify(s));}
   assert((await p.evaluate(()=>window.__calls.clinic_reception_queue))>=12,'queue refreshed while open');
   assert.deepEqual([...seen],[JSON.stringify(start)],'panel stays open, scrolled, with its ✕, page unmoved @'+zoom);
   assert.deepEqual(await p.evaluate(()=>window.__ls),[],'no layout shift with the panel open @'+zoom);
   await p.locator('[data-tds-panel~="rooms"] [data-tds-close]').click();await p.clock.runFor(200);assert.equal((await look(p)).open,'','✕ closes the panel');
   assert.deepEqual(errs,[]);await p.close();}
 }
 // 3. «حجوزات آلية» failing to load does not hammer the server / repaint in a loop; the 60 s timer still retries
 {const {p,errs}=await board(browser,{autoFails:true});const n0=await p.evaluate(()=>window.__calls.clinic_reception_auto_booking);
  const m=await p.evaluate(()=>{window.__m=0;new MutationObserver(l=>{window.__m+=l.length;}).observe(document.body,{childList:true,subtree:true});});
  await p.clock.runFor(5000);assert.equal(await p.evaluate(()=>window.__calls.clinic_reception_auto_booking),n0,'no reload loop after an error');
  assert.equal(await p.evaluate(()=>window.__m),0,'no repaint loop after an error');
  await p.clock.runFor(60000);assert(await p.evaluate(()=>window.__calls.clinic_reception_auto_booking)>n0,'the 60 s timer still retries');
  assert.ok(await p.locator('[data-tds-panel~="auto"] .journey-error, [data-tds-panel~="auto"]').count(),'auto panel still there');
  assert.deepEqual(errs,[]);await p.close();}
}finally{await browser.close();}
 console.log('PASS «تشغيل اليوم» steady at 1900px (zoom 100% + 90%): the 60 s refresh keeps the page where it was (was: back to the top) and the tiles row in place; the open «الغرف والطابور» panel keeps its ✕ and scroll through refreshes, ✕ closes it; a failed «حجوزات آلية» load no longer reloads ~12×/s.');
})().catch(e=>{console.error(e);process.exit(1);});
