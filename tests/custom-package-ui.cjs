// 20261213990000 «طلب باكج مخصوص»: real browser, RECEPTION (request, withdraw) and a MANAGER (approve / reject), live workspace context.
// Every button is clicked: «إجراءات سريعة» → «باكج مخصوص لمريض», tabs, «ابعت الطلب للإدارة» (payload checked, price range + total shown),
// «وافق», «ارفض» (reason), «اسحب الطلب», ✕ / Esc. SHOTS=dir writes 1440/1024/390.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.SHOTS||'';
(async()=>{const b=await chromium.launch({args:['--no-sandbox']});try{
for(const [width,height] of (SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,900],[390,844]]))for(const role of ['reception','general_manager']){
 const p=await b.newPage({viewport:{width,height}}),errors=[];p.on('pageerror',e=>errors.push(e.message));
 await p.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="host"></main></body></html>'}));
 await p.goto('https://reception.test/');for(const c of ['styles','swnw-calm'])if(fs.existsSync('assets/css/'+c+'.css'))await p.addStyleTag({path:'assets/css/'+c+'.css'});await p.evaluate(()=>document.body.classList.add('calm'));
 await p.evaluate(role=>{window.__calls=[];window.__toasts=[];window.SSMPDToast={show:(m,k)=>window.__toasts.push([m,k])};window.prompt=()=>'السعر قليل';
  window.SSMPDAuth={currentAdmin:{id:role==='reception'?'u3':'u1',role}};window.SSMPDRoles={hasAnyRole:(a,l)=>l.indexOf(role)>=0,hasRole:(a,r)=>r===role,rolesOf:()=>[role],canSeeTab:()=>true};
  window.SSMPDTodayOps={context:()=>({workspace:'ws1',data:{workspace:{id:'ws1',mode:'live'},patients:[{id:'pA',name:'مريضة تجربة',file_no:'P-2026-000555'},{id:'pB',name:'مريضة تانية',file_no:'P-2026-000556'}],
   providers:[{id:'d1',name:'د. تجريبي'}],services:[{id:'s1',name:'جلسة نضارة',department:'الجلدية',price:1000,active:true},{id:'s2',name:'تحليل',department:'التحاليل',price:200,active:true},{id:'s3',name:'ليزر وجه',department:'الليزر',price:1500,active:true}]}}),ready:()=>true};
  const items=[{id:'q1',status:'pending',patient:'مريضة تجربة',file_no:'P-2026-000555',patient_id:'pA',doctor:'د. تجريبي',service:'جلسة نضارة',visits:6,price_per_visit:800,list_price:1000,total:4800,off_percent:20,validity_days:120,note:'6 جلسات',requested_by:'نهى',mine:role==='reception'},
   {id:'q2',status:'pending',patient:'مريضة تانية',file_no:'P-2026-000556',patient_id:'pB',doctor:'د. تجريبي',service:'ليزر وجه',visits:4,price_per_visit:1200,list_price:1500,total:4800,off_percent:20,validity_days:90,note:'',requested_by:'نهى',mine:role==='reception'},
   {id:'q3',status:'approved',patient:'مريضة تجربة',file_no:'P-2026-000555',patient_id:'pA',doctor:'د. تجريبي',service:'جلسة نضارة',visits:3,price_per_visit:900,list_price:1000,total:2700,off_percent:10,validity_days:120,note:'',requested_by:'نهى',mine:false,review_note:'تمام'}];
  window.SSMPDDb={client:{rpc:(n,a)=>{window.__calls.push([n,a.p_action,JSON.parse(JSON.stringify(a.p_payload))]);const ok=d=>Promise.resolve({data:d,error:null});
   if(a.p_action==='list')return ok({can_review:role!=='reception',items});if(a.p_action==='quote'){const q=a.p_payload;return ok({total:Math.round(q.price_per_visit*q.visits*(100-q.upfront_discount))/100});}if(a.p_action==='request')return ok({id:'q9',status:'pending'});if(a.p_action==='review'||a.p_action==='withdraw')return ok({id:a.p_payload.id,status:'x'});
   if(n==='clinic_finance_main_custody')return ok({});return Promise.resolve({data:null,error:{message:'unexpected '+n}});}}};},role);
 for(const f of ['reception/reception-drawer','reception/reception-custom-package'])await p.addScriptTag({path:'assets/js/'+f+'.js'});
 if(role==='reception'){await p.evaluate(()=>window.SSMPDReceptionDrawer.want());const it=p.locator('[data-rd-go="custompkg"]');assert.match(await it.textContent(),/باكج مخصوص لمريض/);await it.click();}
 else await p.evaluate(()=>window.SSMPDCustomPackage.open());
 await p.waitForSelector('[data-cpk] [data-cpk-form]');assert.equal(await p.locator('[data-cpk] [data-cpk-close]').count(),1,'✕');
 // only cosmetic / derma / laser services offered
 assert.deepEqual(await p.locator('[data-cpk] select[name=service_id] option').evaluateAll(o=>o.map(x=>x.value).filter(Boolean)),['s1','s3']);
 if(role==='reception'){
  await p.selectOption('[data-cpk] select[name=patient_id]','pA');await p.selectOption('[data-cpk] select[name=provider_id]','d1');await p.selectOption('[data-cpk] select[name=service_id]','s1');
  await p.fill('[data-cpk] input[name=price_per_visit]','800');await p.fill('[data-cpk] input[name=first_percent]','100');await p.fill('[data-cpk] input[name=upfront_discount]','10');await p.fill('[data-cpk] input[name=note]','د. تجريبي: 6 جلسات');
  await p.waitForFunction(()=>/\d/.test((document.querySelector('[data-cpk-total]')||{}).textContent||''));   // the total comes from the server
  const sum=await p.textContent('[data-cpk-sum]');assert.match(sum,/500/);assert.match(sum,/4,320/);assert.match(sum,/خصم الدفع المقدّم 10٪/);assert.match(sum,/20٪/);
  if(SHOTS)await p.screenshot({path:SHOTS+'/new-'+width+'.png'});
  await p.locator('[data-cpk] [type=submit]').click();await p.waitForFunction(()=>window.__calls.some(c=>c[1]==='request'));
  const rq=(await p.evaluate(()=>window.__calls)).find(c=>c[1]==='request')[2];assert.deepEqual({...rq,token:'t'},{patient_id:'pA',provider_id:'d1',service_id:'s1',visits:6,price_per_visit:800,validity_days:120,first_percent:100,upfront_discount:10,note:'د. تجريبي: 6 جلسات',token:'t'});
  await p.waitForSelector('[data-cpk-wd="q1"]');assert.equal(await p.locator('[data-cpk-ok]').count(),0,'reception cannot approve');
  await p.locator('[data-cpk-wd="q1"]').click();await p.waitForFunction(()=>window.__calls.some(c=>c[1]==='withdraw'));
 }else{
  await p.locator('[data-cpk-tab="list"]').click();await p.waitForSelector('[data-cpk-ok="q1"]');if(SHOTS)await p.screenshot({path:SHOTS+'/list-'+width+'.png'});
  await p.locator('[data-cpk-ok="q1"]').click();await p.waitForFunction(()=>window.__calls.some(c=>c[1]==='review'&&c[2].approve===true));
  await p.waitForSelector('[data-cpk-no="q2"]');await p.locator('[data-cpk-no="q2"]').click();await p.waitForFunction(()=>window.__calls.some(c=>c[1]==='review'&&c[2].approve===false&&c[2].note==='السعر قليل'));
 }
 assert.equal(await p.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow');
 await p.locator('[data-cpk] [data-cpk-close]').click();assert.equal(await p.locator('[data-cpk]').count(),0,'✕ closes');
 await p.evaluate(()=>window.SSMPDCustomPackage.open('list'));await p.waitForSelector('[data-cpk]');await p.keyboard.press('Escape');assert.equal(await p.locator('[data-cpk]').count(),0,'Esc closes');
 assert.deepEqual(errors,[]);await p.close();}
 console.log('PASS «طلب باكج مخصوص» (reception request + withdraw, manager approve / reject with reason; derma/cosmetic/laser only; price range + total; ✕ / Esc; no overflow)');
}finally{await b.close();}})().catch(e=>{console.error(e);process.exit(1);});
