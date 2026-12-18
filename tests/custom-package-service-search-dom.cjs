// ci:fast
// «باكج مخصوص لمريض» (owner 2026-12-18, Mariam): the service list gets the same «اكتب للبحث…» box as every big list (rule 12).
// Real browser, RECEPTION role, live workspace context, sample data only: types in the box (name, ا/أ + ة/ه variants, department),
// picks the found service, sends the request and checks the payload carries it; ✕ still closes. SHOTS=dir writes a 390 screenshot.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.SHOTS||'',ROOT=process.env.ROOT||'.';
(async()=>{const b=await chromium.launch({args:['--no-sandbox']});try{
for(const [width,height] of [[1280,900],[390,844]]){
 const p=await b.newPage({viewport:{width,height}}),errors=[];p.on('pageerror',e=>errors.push(e.message));
 await p.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="host"></main></body></html>'}));
 await p.goto('https://reception.test/');for(const c of ['styles','swnw-calm'])if(fs.existsSync(ROOT+'/assets/css/'+c+'.css'))await p.addStyleTag({path:ROOT+'/assets/css/'+c+'.css'});await p.evaluate(()=>document.body.classList.add('calm'));
 await p.evaluate(()=>{window.__calls=[];window.SSMPDToast={show:()=>{}};
  window.SSMPDAuth={currentAdmin:{id:'u3',role:'reception'}};window.SSMPDRoles={hasAnyRole:(a,l)=>l.indexOf('reception')>=0,hasRole:(a,r)=>r==='reception',rolesOf:()=>['reception'],canSeeTab:()=>true};
  const services=[];for(let i=1;i<=24;i++)services.push({id:'d'+i,name:'جلسة بشرة تجريبية '+i,department:'الجلدية',price:500+i,active:true});
  services.push({id:'L1',name:'ليزر إزالة شعر الوجه',department:'الليزر',price:1500,active:true},{id:'L2',name:'ليزر إزالة شعر الجسم كامل',department:'الليزر',price:4000,active:true},
   {id:'C1',name:'حقن نضارة البشرة',department:'التجميل',price:2500,active:true},{id:'X1',name:'تحليل دم',department:'التحاليل',price:200,active:true});
  window.SSMPDTodayOps={context:()=>({workspace:'ws1',data:{workspace:{id:'ws1',mode:'live'},patients:[{id:'pA',name:'مريضة تجربة',file_no:'P-2026-000555'}],providers:[{id:'d1',name:'د. تجريبي'}],services}}),ready:()=>true};
  window.SSMPDDb={client:{rpc:(n,a)=>{window.__calls.push([n,a.p_action,JSON.parse(JSON.stringify(a.p_payload))]);const ok=d=>Promise.resolve({data:d,error:null});
   if(a.p_action==='list')return ok({can_review:false,items:[]});if(a.p_action==='request')return ok({id:'q9',status:'pending'});return Promise.resolve({data:null,error:{message:'unexpected '+n}});}}};});
 for(const f of ['select-search','reception/reception-custom-package'])await p.addScriptTag({path:ROOT+'/assets/js/'+f+'.js'});
 await p.evaluate(()=>window.SSMPDCustomPackage.open());await p.waitForSelector('[data-cpk] [data-cpk-form]');
 const sel='[data-cpk] select[name=service_id]',vals=()=>p.locator(sel+' option').evaluateAll(o=>o.map(x=>x.value).filter(Boolean));
 assert.equal((await vals()).length,27,'cosmetic / derma / laser only (lab test not offered)');
 if(SHOTS&&width===390){await p.locator(sel).scrollIntoViewIfNeeded();await p.screenshot({path:SHOTS+'/'+(process.env.TAG||'after')+'-390.png'});}
 if(process.env.TAG==='before'){await p.close();continue;}
 const q=p.locator('[data-cpk] [data-ss-q]');assert.equal(await q.count(),1,'search box above the service list');
 await q.fill('ليزر');assert.deepEqual(await vals(),['L1','L2'],'by name / department');
 await q.fill('ازاله شعر الوجه');assert.deepEqual(await vals(),['L1'],'إ/ا + ة/ه variants');assert.equal(await p.locator(sel).inputValue(),'L1','one match chosen by itself');
 if(SHOTS&&width===390){await p.waitForTimeout(400);await p.screenshot({path:SHOTS+'/after-typed-390.png'});}
 await q.fill('');assert.equal((await vals()).length,27,'cleared → full list back');
 await q.fill('نضاره');assert.deepEqual(await vals(),['C1']);
 await p.selectOption('[data-cpk] select[name=patient_id]','pA');await p.selectOption('[data-cpk] select[name=provider_id]','d1');
 await p.fill('[data-cpk] input[name=price_per_visit]','2000');await p.fill('[data-cpk] input[name=note]','4 جلسات');
 await p.locator('[data-cpk] [type=submit]').click();await p.waitForFunction(()=>window.__calls.some(c=>c[1]==='request'));
 const rq=(await p.evaluate(()=>window.__calls)).find(c=>c[1]==='request')[2];assert.equal(rq.service_id,'C1','the searched service is sent');
 await p.locator('[data-cpk] [data-cpk-close]').click();assert.equal(await p.locator('[data-cpk-form]').count(),0,'✕ closes');
 assert.deepEqual(errors,[]);await p.close();}
console.log('custom-package-service-search-dom: OK');}finally{await b.close();}})().catch(e=>{console.error(e);process.exit(1);});
