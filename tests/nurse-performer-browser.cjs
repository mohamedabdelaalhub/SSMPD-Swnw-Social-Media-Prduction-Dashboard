// «مين نفّذ الخدمة؟» in real Chromium (390 / 1280): the real nurse-performer.js + the real reception CSS inside the reception
// execute window shape; no sideways scroll, the required field and ✕ visible, the change window fits. Shots → docs/ui-references/shots/.
// Skips without Chromium (PW_CHROMIUM).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');let pw;try{pw=require('./helpers/page-playwright.cjs');}catch(e){console.log('SKIP nurse-performer-browser: no playwright');process.exit(0);}
const exe=process.env.PW_CHROMIUM||'';if(exe&&!fs.existsSync(exe)){console.log('SKIP nurse-performer-browser: no chromium');process.exit(0);}
(async()=>{const b=await pw.chromium.launch(exe?{executablePath:exe}:{});const root=path.resolve('.');
 const css=['styles.css','reception-workspace.css','nurse-performer.css'].map(f=>'<link rel="stylesheet" href="file://'+root+'/assets/css/'+f+'">').join('');
 const html='<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'+css+'</head><body>'+
  '<div class="modal-backdrop rx-modal"><section class="modal" role="dialog"><header class="modal-head"><h3>تنفيذ تعليق محلول وتأكيد الاستهلاك الفعلي</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header>'+
  '<form class="rx-form"><p>السعر المحفوظ 200.00 ج.م؛ المشمول لا يضاف لسعر الخدمة مرة أخرى.</p><label>الطبيب المنفذ<select><option>وحدة التمريض</option></select></label><label>مخزن الصرف<select><option>فرعي مستلزمات تمريض</option></select></label><footer><button class="btn btn-primary" type="submit">حفظ</button><button class="btn" type="button">إلغاء</button></footer></form></section></div>'+
  '<script>window.SSMPDDb={client:{rpc:function(n){return Promise.resolve({data:n==="clinic_reception_performers"?[{id:"a",name:"ممرضة 1",section:"general",me:false},{id:"b",name:"ممرض 2",section:"general",me:false},{id:"c",name:"رئيسة التمريض",section:"general",me:false}]:{},error:null});}}};window.SSMPDAuth={currentAdmin:{id:"h",role:"head_nursing"}};</script>'+
  '<script src="file://'+root+'/assets/js/patients/nurse-performer.js"></script></body></html>';
 const file=path.join(require('os').tmpdir(),'nurse-performer-browser.html');fs.writeFileSync(file,html);
 for(const W of [390,1280]){const p=await b.newPage({viewport:{width:W,height:W<500?844:800},deviceScaleFactor:2});const errs=[];p.on('pageerror',e=>errs.push(e.message));await p.goto('file://'+file);
  await p.evaluate(()=>window.SSMPDNursePerformer.attach(document.querySelector('.rx-modal'),{workspace:'w'},{snapshot:{department:'التمريض'}}));
  await p.waitForSelector('[data-np-field] option[value="a"]',{state:'attached'});
  const r=await p.evaluate(()=>{const box=s=>{const e=document.querySelector(s).getBoundingClientRect();return {l:e.left,r:e.right,t:e.top,b:e.bottom};};return {sw:document.documentElement.scrollWidth,cw:document.documentElement.clientWidth,f:box('[data-np-field]'),x:box('.modal-close'),vw:innerWidth,req:document.querySelector('[data-np-field] select').required};});
  assert.ok(r.sw<=r.cw,W+': no sideways scroll');assert.ok(r.req,'required');for(const k of ['f','x'])assert.ok(r[k].l>=0&&r[k].r<=r.vw,W+': '+k+' inside');
  await p.screenshot({path:'docs/ui-references/shots/nurse-performer-execute-'+W+'.png'});
  await p.evaluate(()=>{document.querySelector('.rx-modal').remove();window.SSMPDNursePerformer.change({workspace:'w',data:{orders:[{id:'o1',status:'completed',performed_by:'a',snapshot:{name:'تعليق محلول'}}]}},'o1');});
  await p.waitForSelector('[data-np-modal] option[value="c"]',{state:'attached'});
  const r2=await p.evaluate(()=>{const e=document.querySelector('.np-box').getBoundingClientRect();return {l:e.left,r:e.right,vw:innerWidth,sw:document.documentElement.scrollWidth,cw:document.documentElement.clientWidth};});
  assert.ok(r2.sw<=r2.cw&&r2.l>=0&&r2.r<=r2.vw,W+': change window fits');await p.screenshot({path:'docs/ui-references/shots/nurse-performer-change-'+W+'.png'});
  await p.click('[data-np-x]');assert.equal(await p.$('[data-np-modal]'),null,'✕ closes');assert.deepEqual(errs,[]);await p.close();}
 await b.close();console.log('PASS nurse-performer-browser: 390 + 1280 — required field + ✕ inside, change window fits, ✕ closes; shots saved');
})().catch(e=>{console.error(e);process.exit(1);});
