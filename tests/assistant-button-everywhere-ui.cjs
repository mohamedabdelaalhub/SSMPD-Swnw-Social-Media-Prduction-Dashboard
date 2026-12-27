// «✦ مساعد الاستقبال» on EVERY tab (owner 2026-12-08 via main chat 7: «خلي زرار المساعد يظهر في كل الشاشات» — he looked for it on
// «دليل النظام» and it was not there: it showed on «الرئيسية» / «الحجز والاستقبال» / «الخزنة والتحصيل» only). Covers
// assets/js/reception/reception-assistant.js (sync / close) with the real shelf assets/js/floating-dock.js.
// The REAL app (index.html's scripts and styles in order, app.js + roles.js) on the smoke test's in-memory fixture, as RECEPTION and as
// SUPER ADMIN, 1280 + 1024 + 390 (no fake .tab-btn — the current shell navigates by [data-goto] / the search): every tab the role can open (its own tab buttons) → the button is shown, sits in the shelf without touching
// any other floating button (⚡ / ؟ / ✦ اسأل المساعد / …) and inside the screen; pressing it opens the panel (✕ closes it, the button is
// back). A role outside the assistant's roles (designer) never sees it. Shots of «دليل النظام» with RECEPTION_QA=<dir>.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const ROOT=path.resolve(__dirname,'..'),html=fs.readFileSync(path.join(ROOT,'index.html'),'utf8');
const smoke=fs.readFileSync(path.join(ROOT,'test/smoke.js'),'utf8');
const start=smoke.indexOf('const now ='),end=smoke.indexOf('// ---------- jsdom ----------');
assert(start>=0&&end>start,'smoke fixture boundaries');
const mocks=smoke.slice(start,end);
const scripts=[...html.matchAll(/<script[^>]+src="([^"]+)"/g)].map(m=>m[1].split('?')[0]).filter(f=>!f.startsWith('http'));
const styles=[...html.matchAll(/<link[^>]+href="([^"]+\.css)[^"]*"/g)].map(m=>m[1]);
const SHOTS=process.env.RECEPTION_QA;
async function app(browser,width,role){
 const page=await browser.newPage({viewport:{width,height:width<500?844:900},deviceScaleFactor:SHOTS?2:1,timezoneId:'Africa/Cairo'}),errors=[];
 page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',r=>{const u=new URL(r.request().url()),f=path.resolve(ROOT,'.'+decodeURIComponent(u.pathname));
  if(u.hostname==='rxa.test'&&f.startsWith(ROOT+path.sep)&&fs.existsSync(f)&&fs.statSync(f).isFile())return r.fulfill({path:f});
  return r.fulfill({contentType:'application/json',body:'{}'});
 });
 await page.goto('https://rxa.test/');
 await page.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div id="app-root"></div></body></html>');
 await page.addScriptTag({content:mocks+`;ME.role=${JSON.stringify(role)};window.supabase={createClient:()=>fakeClient};window.__fixture={TABLES,ME};`});
 await page.evaluate(()=>{const me=window.__fixture.ME;localStorage.setItem('ssmpd_usage_notice_v1_'+me.id,'test');});
 for(const f of styles)await page.addStyleTag({url:'https://rxa.test/'+f});
 for(const f of scripts)await page.addScriptTag({url:'https://rxa.test/'+f});
 await page.evaluate(()=>document.dispatchEvent(new Event('DOMContentLoaded',{bubbles:true})));
 await page.waitForSelector('#view-container');
 await page.addStyleTag({content:'*{animation:none!important;transition:none!important}'});
 return {page,errors};
}
// the shelf, as the user sees it: every floating button that is on screen
// on phones (≤768px, owner 2026-12-20) the shelf is folded into «الأدوات»: open its list first, like the user does
const shelf=page=>page.evaluate(()=>{
 if(window.SSMPDFloatingDock&&innerWidth<=768)window.SSMPDFloatingDock.open();
 const vis=e=>e&&!e.hidden&&e.getClientRects().length&&getComputedStyle(e).visibility!=='hidden'&&getComputedStyle(e).display!=='none';
 // the shelf's own fixed order, bottom → top (floating-dock.js ITEMS)
 const ORDER=['#ssmpd-scroll-top','[data-qa-fab]','[data-sa-fab]','[data-rxa-fab]','.ssmpd-aa-launch','[data-chat-launcher]','[data-shift-fab]','[data-dp-badge]','.ssmpd-ea-launch'];
 const items=[...document.querySelectorAll('.fd-item')].filter(vis).map(e=>{const r=e.getBoundingClientRect();return {tip:e.getAttribute('data-fd-tip')||e.className,rank:ORDER.findIndex(q=>e.matches(q)),l:r.left,t:r.top,r:r.right,b:r.bottom};});
 const fab=document.querySelector('[data-rxa-fab]');
 return {items,fab:fab&&vis(fab)?(()=>{const r=fab.getBoundingClientRect();return {l:r.left,t:r.top,r:r.right,b:r.bottom,text:fab.innerText.trim(),label:fab.getAttribute('aria-label'),icon:vis(fab.querySelector('svg')),tip:fab.getAttribute('data-fd-tip')};})():null,W:innerWidth,H:innerHeight};
});
const hit=(a,b)=>a.l<b.r-0.5&&b.l<a.r-0.5&&a.t<b.b-0.5&&b.t<a.b-0.5;
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});let tabsSeen={};try{
 for(const role of (process.env.ROLES||'reception,super_admin').split(','))for(const width of [1280,1024,390]){
  const {page,errors}=await app(browser,width,role);
  // every screen the role can open = its own navigation entries (app.js renders only what roles.js allows)
  const tabs=await page.$$eval('[data-goto]',b=>[...new Set(b.map(x=>x.getAttribute('data-goto')))]);
  assert(tabs.length>=3,role+': the role has tabs: '+tabs);
  assert(tabs.includes('system_guides'),role+': «دليل النظام» is one of them');
  tabsSeen[role]=tabs.length;
  for(const tab of tabs){
   await page.evaluate(t=>document.querySelector('[data-goto="'+t+'"]').click(),tab);
   await page.waitForTimeout(250);
   // the modals a screen may open by itself (none expected) would hide the whole shelf — close them like a user would
   await page.evaluate(()=>{const x=document.querySelector('.modal-backdrop [data-close],.modal-backdrop .modal-close');if(x)x.click();});
   let s=null;for(let i=0;i<25;i++){await page.waitForTimeout(120);s=await shelf(page);if(s.fab)break;}
   assert(s.fab,`${role} ${width} «${tab}»: «✦ مساعد الاستقبال» is shown`);
   assert.equal(s.fab.label,'✦ مساعد الاستقبال — حجز وتحصيل',`${role} ${width} «${tab}»: its name (aria-label / tooltip)`);
   assert(s.fab.icon,`${role} ${width} «${tab}»: its own calendar-✦ icon`);
   assert.equal(s.fab.tip,'✦ مساعد الاستقبال — حجز وتحصيل',`${role} ${width} «${tab}»: the shelf's tooltip / long press shows the name`);
   assert(s.fab.l>=0&&s.fab.t>=0&&s.fab.r<=s.W&&s.fab.b<=s.H,`${role} ${width} «${tab}»: inside the screen ${JSON.stringify(s.fab)}`);
   for(let i=0;i<s.items.length;i++)for(let j=i+1;j<s.items.length;j++)
    assert(!hit(s.items[i],s.items[j]),`${role} ${width} «${tab}»: «${s.items[i].tip}» and «${s.items[j].tip}» overlap`);
   assert(s.items.some(x=>/مساعد الاستقبال/.test(x.tip)),`${role} ${width} «${tab}»: the button is in the shelf`);
   // fixed order: ⚡ at the bottom, then ؟ «اسأل المساعد», then «✦ مساعد الاستقبال» (its own calendar icon — never mixed up with سيا's ✦), then سيا …
   const up=[...s.items].sort((a,b)=>b.t-a.t).map(x=>x.rank);
   assert.deepEqual(up,[...up].sort((a,b)=>a-b),`${role} ${width} «${tab}»: the shelf keeps its order ${JSON.stringify(s.items.map(x=>x.tip))}`);
   // a circle like its neighbours (owner 2026-12-08 «خليه زي اخواته»): the same width and height as every other shelf button
   const others=s.items.filter(x=>!/مساعد الاستقبال/.test(x.tip));
   for(const o of others)assert(Math.abs((o.r-o.l)-(s.fab.r-s.fab.l))<1&&Math.abs((o.b-o.t)-(s.fab.b-s.fab.t))<1,`${role} ${width} «${tab}»: same size as «${o.tip}» (${o.r-o.l} vs ${s.fab.r-s.fab.l})`);
   assert(Math.abs((s.fab.r-s.fab.l)-46)<1,`${role} ${width} «${tab}»: a 46px circle`);
  }
  // pressed on a tab it never was on before (the owner's): the panel opens; ✕ closes it and the button is back
  await page.evaluate(()=>document.querySelector('[data-goto="system_guides"]').click());
  await page.waitForSelector('.sg-wrap,.sg-list,[data-sg-list],#view-container :is(h1,h2,h3)',{timeout:8000}).catch(()=>{});
  await page.waitForTimeout(400);
  if(SHOTS){fs.mkdirSync(SHOTS,{recursive:true});await page.screenshot({path:path.join(SHOTS,`assistant-everywhere-guides-${role}-${width}.png`)});}
  // the smoke fixture has no reception workspace: the assistant's own two calls answer like the live server for this member
  await page.evaluate(()=>{const c=window.SSMPDDb.client,rpc=c.rpc.bind(c);window.SSMPDDb.receptionWorkspaces=async()=>[{id:'71000000-0000-4000-8000-000000000001',mode:'live'}];
   c.rpc=(n,a)=>n==='clinic_reception_assistant'?Promise.resolve({data:a.p_action==='can'?{book:true,collect:true,cancel:true,reschedule:true}:{},error:null}):rpc(n,a);});
  await page.evaluate(()=>{if(window.SSMPDFloatingDock&&innerWidth<=768)window.SSMPDFloatingDock.open();});
  await page.click('[data-rxa-fab]');
  await page.waitForSelector('[data-rxa-panel]:not([hidden])',{timeout:5000});
  assert(await page.isVisible('[data-rxa-input]'),`${role} ${width}: the panel opened on «دليل النظام»`);
  await page.waitForTimeout(300);
  assert(!/مش متاحة|حصلت مشكلة/.test(await page.textContent('[data-rxa-log]')),`${role} ${width}: the panel opened clean`);
  if(SHOTS)await page.screenshot({path:path.join(SHOTS,`assistant-everywhere-guides-open-${role}-${width}.png`)});
  await page.click('[data-rxa-close]');
  await page.waitForSelector('[data-rxa-panel]',{state:'hidden',timeout:5000});
  assert((await shelf(page)).fab,`${role} ${width}: ✕ closed it and the button is back`);
  assert.deepEqual(errors.filter(e=>/rxa|reception-assistant|floating-dock/i.test(e)),[],'no errors from the assistant or the shelf');
  await page.close();
 }
 // a role outside the assistant's roles never sees it
 {const {page}=await app(browser,1280,'designer');await page.waitForTimeout(600);
  assert.equal((await shelf(page)).fab,null,'designer: no «✦ مساعد الاستقبال»');await page.close();}
}finally{await browser.close();}
console.log('PASS «✦ مساعد الاستقبال» on every tab (reception '+tabsSeen.reception+' tabs, super admin '+tabsSeen.super_admin+' tabs, 1280 + 1024 + 390): shown as a 46px circle like its neighbours (calendar-✦ icon, name in the tooltip), in the shelf in its fixed order without touching any other floating button, inside the screen; pressed on «دليل النظام» → the panel opens, ✕ closes it; designer never sees it.');
})().catch(e=>{console.error(e);process.exit(1);});
