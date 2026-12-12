// «＋ خدمات متعددة» in real Chromium at 390 and 1280: no sideways scroll, ✕ and «أضف الكل» inside the screen, the list scrolls,
// ticking works by tapping. Shots → docs/ui-references/shots/lab-multi-{390,1280}.png. Skips when no Chromium (PW_CHROMIUM).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');let pw;try{pw=require('./helpers/page-playwright.cjs');}catch(e){console.log('SKIP lab-multi-browser: no playwright');process.exit(0);}
const exe=process.env.PW_CHROMIUM||'';if(exe&&!fs.existsSync(exe)){console.log('SKIP lab-multi-browser: no chromium');process.exit(0);}
(async()=>{const b=await pw.chromium.launch(exe?{executablePath:exe}:{});const root=path.resolve('.');
 const LAB=['صورة دم كاملة CBC','سكر صائم','سكر فاطر','وظائف كبد','وظائف كلى','دهون ثلاثية','كوليسترول','غدة درقية TSH','فيتامين د','هيموجلوبين سكري','حمض البوليك','تحليل بول كامل'];
 const html='<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="file://'+root+'/assets/css/styles.css"><link rel="stylesheet" href="file://'+root+'/assets/css/multi-service-pick.css"></head><body><main style="padding:16px">الاستقبال</main><script src="file://'+root+'/assets/js/select-search.js"></script><script src="file://'+root+'/assets/js/reception/multi-service-pick.js"></script></body></html>';
 const file=path.join(require('os').tmpdir(),'lab-multi-browser.html');fs.writeFileSync(file,html);
 for(const W of [390,1280]){const p=await b.newPage({viewport:{width:W,height:W<500?844:800},deviceScaleFactor:2});const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.goto('file://'+file);
  await p.evaluate(L=>{window.SSMPDMultiPick.open({title:'إضافة خدمات متعددة للزيارة V-1',services:L.map((n,i)=>({id:'s'+i,code:'L'+String(i+1).padStart(2,'0'),name:n,department:'التحاليل',price:[150,40,40,220,200,90,80,180,450,160,70,60][i]})).concat([{id:'x1',code:'X1',name:'كشف باطنة',department:'الباطنة',price:300}]),providers:[{id:'dr',name:'د. باطنة',department:'الباطنة'},{id:'lab',name:'معمل التحاليل',department:'التحاليل'}],onConfirm:()=>Promise.resolve(false)});},LAB);
  for(const i of [0,1,3,4,7,8,9,11,2,5])await p.click('.mp-it:has([data-mp-id="s'+i+'"])');
  const r=await p.evaluate(()=>{const box=s=>{const e=document.querySelector(s).getBoundingClientRect();return {l:e.left,r:e.right,t:e.top,b:e.bottom};};return {sw:document.documentElement.scrollWidth,cw:document.documentElement.clientWidth,x:box('[data-mp-close]'),ok:box('[data-mp-ok]'),okText:document.querySelector('[data-mp-ok]').textContent,n:document.querySelector('[data-mp-n]').textContent,vh:innerHeight,vw:innerWidth,list:(e=>e.scrollHeight>e.clientHeight)(document.querySelector('.mp-list')),clipped:[...document.querySelectorAll('.mp-nm,.mp-ch,.mp-bh,.mp-head h3')].filter(e=>e.scrollWidth>e.clientWidth+1).length};});
  assert.ok(r.sw<=r.cw,W+': no sideways scroll ('+r.sw+'>'+r.cw+')');
  for(const k of ['x','ok']){assert.ok(r[k].l>=0&&r[k].r<=r.vw&&r[k].t>=0&&r[k].b<=r.vh,W+': '+k+' inside the screen '+JSON.stringify(r[k]));}
  assert.equal(r.n,'10');assert.equal(r.okText,'أضف الكل (10)');assert.equal(r.clipped,0,W+': no clipped text');assert.ok(r.list,W+': the list scrolls inside the window');
  await p.screenshot({path:'docs/ui-references/shots/lab-multi-'+W+'.png'});
  await p.click('[data-mp-close]');assert.equal(await p.$('.mp-backdrop'),null,W+': ✕ closes');assert.deepEqual(errs,[]);await p.close();}
 await b.close();console.log('PASS lab-multi-browser: 390 + 1280 — no sideways scroll, ✕ and «أضف الكل (10)» on screen, list scrolls, nothing clipped, ✕ closes; shots saved');
})().catch(e=>{console.error(e);process.exit(1);});
