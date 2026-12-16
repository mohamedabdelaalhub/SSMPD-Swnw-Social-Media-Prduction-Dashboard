// «اشترينا من برا» window in real Chromium (390 / 1280) with the real pharmacy-buy.js + upload-box.js + reception CSS:
// no sideways scroll, ✕ and the save button inside the screen, nothing clipped. Shots → docs/ui-references/shots/pharmacy-buy-{390,1280}.png.
// Skips without Chromium (PW_CHROMIUM).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');let pw;try{pw=require('./helpers/page-playwright.cjs');}catch(e){console.log('SKIP pharmacy-buy-browser: no playwright');process.exit(0);}
const exe=process.env.PW_CHROMIUM||'';if(exe&&!fs.existsSync(exe)){console.log('SKIP pharmacy-buy-browser: no chromium');process.exit(0);}
(async()=>{const b=await pw.chromium.launch(exe?{executablePath:exe}:{});const root=path.resolve('.');
 const css=['styles.css','reception-workspace.css','upload-box.css','pharmacy-buy.css'].filter(f=>fs.existsSync('assets/css/'+f)).map(f=>'<link rel="stylesheet" href="file://'+root+'/assets/css/'+f+'">').join('');
 const html='<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'+css+'</head><body>'+
  '<div class="modal-backdrop rx-modal"><section class="modal" role="dialog"><header class="modal-head"><h3>تنفيذ تعليق محلول وتأكيد الاستهلاك الفعلي</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form"><p>السعر المحفوظ 200.00 ج.م</p><div data-rx-lines></div><footer><button class="btn btn-primary" type="submit">حفظ</button></footer></form></section></div>'+
  '<script>window.SSMPDAuth={currentAdmin:{id:"m",role:"reception"}};window.SSMPDRoles={hasAnyRole:function(){return false;},rolesOf:function(){return ["reception"];}};window.SSMPDDb={client:{rpc:function(){return Promise.resolve({data:{},error:null});},auth:{getUser:function(){return Promise.resolve({data:{user:{id:"u"}}});}},storage:{from:function(){return {upload:function(){return Promise.resolve({data:{},error:null});}};}}}};</script>'+
  '<script src="file://'+root+'/assets/js/upload-box.js"></script><script src="file://'+root+'/assets/js/inventory/pharmacy-buy.js"></script></body></html>';
 const file=path.join(require('os').tmpdir(),'pharmacy-buy-browser.html');fs.writeFileSync(file,html);
 for(const W of [390,1280]){const p=await b.newPage({viewport:{width:W,height:W<500?844:800},deviceScaleFactor:2});const errs=[];p.on('pageerror',e=>errs.push(e.message));await p.goto('file://'+file);
  await p.evaluate(()=>{const c={workspace:'w',data:{workspace:{id:'w',mode:'live'},items:[{id:'i1',name:'كيتولاك امبول',unit:'أمبول',sale_price:20,patient_billable:true},{id:'i2',name:'جهاز وريدي',unit:'قطعة',sale_price:25,patient_billable:true}],locations:[{id:'l1',name:'فرعي مستلزمات تمريض'}]}};
   window.SSMPDPharmacyBuy.open(document.querySelector('.rx-modal'),c,{id:'o1',snapshot:{name:'تعليق محلول',department:'الطوارئ'}});});
  await p.waitForSelector('.phb-modal');
  const r=await p.evaluate(()=>{const m=document.querySelector('.phb-modal');const x=m.querySelector('[aria-label="إغلاق"],.phb-x,[data-phb-x]');const ok=m.querySelector('[type=submit]');const bx=e=>{const q=e.getBoundingClientRect();return {l:q.left,r:q.right};};
   return {sw:document.documentElement.scrollWidth,cw:document.documentElement.clientWidth,vw:innerWidth,x:x?bx(x):null,ok:ok?bx(ok):null};});
  assert.ok(r.sw<=r.cw,W+': no sideways scroll');assert.ok(r.x&&r.x.l>=0&&r.x.r<=r.vw,W+': ✕ inside');assert.ok(r.ok&&r.ok.l>=0&&r.ok.r<=r.vw,W+': save inside');
  await p.screenshot({path:'docs/ui-references/shots/pharmacy-buy-'+W+'.png',fullPage:true});assert.deepEqual(errs,[]);await p.close();}
 await b.close();console.log('PASS pharmacy-buy-browser: 390 + 1280 — no sideways scroll, ✕ and save inside; shots saved');
})().catch(e=>{console.error(e);process.exit(1);});
