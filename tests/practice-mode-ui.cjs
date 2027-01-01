// ci:fast
// «وضع التجربة» P2 — practice-mode.js in a real browser with the REAL reception screen (reception-workspace.js) on the real server
// functions (PGlite, a trial workspace standing for the training space; the training RPC itself is proven on live by
// tests/practice-training-space-live-rollback.sql and tests/practice-mode-journey-live-rollback.sql):
//   • flag OFF (default): no «تجربة» button, nothing changes;
//   • flag ON: «تجربة» in the header → clinic_reception_training('open') → orange banner, every other module / tab / bell / search /
//     menu hidden, the reception screen opens on the TRAINING workspace (its snapshot is the one loaded);
//   • the app replacing the view (a tab switch) brings the reception screen back; a reload keeps practice mode;
//   • «🗑️ مسح الداتا كلها» for everyone (confirm, ✕ / «لأ، رجوع» send nothing) calls 'wipe'; «🧹 تنظيف نظام التجربة كله» only for super admin /
//     general manager, locked until «امسح» is typed, calls 'reset'; a reload re-checks the space with 'open';
//   • «✕ اخرج من التجربة» (rule 10) leaves: no banner, tabs back; no horizontal overflow at 390.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const CSS=['styles','reception-workspace','practice-mode'].map(f=>fs.readFileSync('assets/css/'+f+'.css','utf8')).join('\n');
const JS=['assets/js/reception/reception-workspace.js','assets/js/practice-mode.js'].map(f=>fs.readFileSync(f,'utf8'));
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 const {rpc}=await boot();const W=await rpc('clinic_reception_bootstrap');const calls=[];
 for(const [width,role,flag] of [[1280,'reception',false],[1280,'designer',true],[390,'general_manager',true]]){
  calls.length=0;const ctx=await browser.newContext({viewport:{width,height:900}}),page=await ctx.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.exposeFunction('pmRpc',async(n,a)=>{calls.push(n+':'+(a&&a.p_action||''));if(n==='clinic_reception_training')return {workspace_id:W,training:true,reset:a.p_action==='reset'};
   if(n==='clinic_reception_snapshot'&&a.p_workspace!==W)throw Error('a non-training workspace was loaded');return rpc(n,a);});
  await ctx.addInitScript(`window.SSMPD_PRACTICE_MODE=${flag};window.SSMPDAuth={currentAdmin:{id:'u-${role}',role:'${role}'}};
   window.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['${role}'],hasRole:(a,r)=>r==='${role}',hasAnyRole:(a,l)=>l.indexOf('${role}')>=0};
   window.SSMPDDb={client:{rpc:(n,a)=>pmRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}}))},
    receptionWorkspaces:()=>Promise.resolve([{id:'00000000-0000-4000-8000-00000000live',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('x'),
    receptionSnapshot:(w,f,t)=>pmRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>pmRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`);
  const html=`<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>${CSS}</style>
   <div id="root"><div class="app-shell"><div class="topbar"><div class="brand">سونو</div><div class="topbar-tools"><button id="global-search-toggle" class="btn ghost sm header-icon">بحث</button><button id="notif-bell-btn" class="btn ghost sm header-icon">🔔</button><button id="menu-toggle-btn" class="btn ghost sm">☰</button></div></div>
   <div class="tabs" id="tabs-bar"><button class="tab-btn" data-tab="accounting">الحسابات</button></div><div id="view-container"><p id="home-page">الرئيسية</p></div></div></div>
   ${JS.map(s=>'<script>'+s.replace(/<\/script/g,'<\\/script')+'<\/script>').join('')}</html>`;
  await page.route('https://practice.test/',r=>r.fulfill({contentType:'text/html',body:html}));await page.goto('https://practice.test/');
  if(!flag){await page.waitForTimeout(300);assert.equal(await page.locator('[data-practice-toggle]').count(),0,'flag off: no button');assert.equal(await page.locator('#home-page').count(),1);await ctx.close();continue;}
  const skipGuide=async()=>{await page.waitForTimeout(250);const g=page.locator('[data-guide-skip]');if(await g.count()&&await g.first().isVisible())await g.first().click();};
  const btn=page.locator('[data-practice-toggle]');await btn.waitFor();assert.equal(await btn.textContent(),'ادخل وضع التجربة');
  await btn.click();await page.waitForSelector('[data-practice-banner]');await page.waitForSelector('[data-rx-section],.rx-tl-week',{timeout:10000});await skipGuide();
  assert(calls.includes('clinic_reception_training:open'),'open called');
  assert.equal(await page.locator('body.practice-on').count(),1);
  await page.evaluate(()=>{for(const a of ['data-qa-fab','data-sa-fab']){const b=document.createElement('button');b.setAttribute(a,'');b.textContent=a;document.body.append(b);}});
  for(const sel of ['#tabs-bar','#notif-bell-btn','#global-search-toggle','#menu-toggle-btn','[data-practice-toggle]','[data-qa-fab]','[data-sa-fab]'])assert.equal(await page.locator(sel).isVisible(),false,sel+' hidden');
  assert.equal(await page.locator('[data-practice-view]').getAttribute('data-practice-view'),W,'reception on the training workspace');
  assert.match(await page.locator('[data-practice-banner]').textContent(),/وضع التجربة/);
  // the app swaps the view (tab switch) → the reception screen comes back
  await page.evaluate(()=>{const v=document.getElementById('view-container'),f=v.cloneNode(false);f.removeAttribute('data-practice-view');f.innerHTML='<p id="other">تاب تاني</p>';v.replaceWith(f);});
  await page.waitForFunction(()=>document.getElementById('view-container').getAttribute('data-practice-view'));await page.waitForSelector('[data-rx-section],.rx-tl-week');
  // reload keeps practice mode
  await page.reload();await page.waitForSelector('[data-practice-banner]');await page.waitForSelector('[data-rx-section],.rx-tl-week',{timeout:10000});await skipGuide();
  assert(calls.filter(c=>c==='clinic_reception_training:open').length>=2,'a reload re-checks the space with open');
  // «🗑️ مسح الداتا كلها» — every employee; nothing is sent before «أيوه امسح»; ✕ and «لأ، رجوع» close
  const wipe=page.locator('[data-practice-wipe]');assert.match(await wipe.textContent(),/مسح الداتا كلها/);
  await wipe.click();await page.waitForSelector('[data-practice-dlg="wipe"]');assert.match(await page.locator('[data-practice-dlg]').textContent(),/زمايلك/);
  await page.locator('[data-practice-dlg-no]').click();assert.equal(await page.locator('[data-practice-dlg]').count(),0,'لأ، رجوع closes');
  await wipe.click();await page.locator('[data-practice-dlg-x]').click();assert.equal(await page.locator('[data-practice-dlg]').count(),0,'✕ closes');
  assert(!calls.includes('clinic_reception_training:wipe'),'nothing wiped before the yes');
  await wipe.click();await page.locator('[data-practice-dlg-yes]').click();await page.waitForFunction(()=>/اتمسحت ✓/.test(document.querySelector('[data-practice-msg]').textContent));
  assert(calls.includes('clinic_reception_training:wipe'));assert.equal(await page.locator('[data-practice-dlg]').count(),0);await page.waitForSelector('[data-rx-section],.rx-tl-week');
  const reset=page.locator('[data-practice-reset]');
  if(role==='general_manager'){assert.match(await reset.textContent(),/تنظيف نظام التجربة كله/);await reset.click();const yes=page.locator('[data-practice-dlg-yes]');
   assert.equal(await yes.isDisabled(),true,'locked until «امسح» is typed');await page.locator('[data-practice-dlg-word]').fill('امسحي');assert.equal(await yes.isDisabled(),true);
   const ov=await page.evaluate(()=>document.documentElement.scrollWidth-window.innerWidth);assert(ov<=1,'confirm fits at '+width);await page.screenshot({path:`/tmp/practice-clean-${width}.png`});
   await page.locator('[data-practice-dlg-x]').click();assert(!calls.includes('clinic_reception_training:reset'),'✕ sends nothing');
   await reset.click();await page.locator('[data-practice-dlg-word]').fill('امسح');assert.equal(await yes.isDisabled(),false);await yes.click();
   await page.waitForFunction(()=>/اتنضف نظام التجربة كله/.test(document.querySelector('[data-practice-msg]').textContent));assert(calls.includes('clinic_reception_training:reset'));}
  else assert.equal(await reset.count(),0,'clean-all is for managers only');
  const over=await page.evaluate(()=>document.documentElement.scrollWidth-window.innerWidth);assert(over<=1,'no horizontal overflow at '+width+': '+over);
  const b=await page.locator('[data-practice-banner]').boundingBox();assert(b.width<=width+1);
  await page.screenshot({path:`/tmp/practice-${width}.png`});
  // ✕ leaves
  await page.locator('[data-practice-exit]').click();await page.waitForSelector('#home-page',{timeout:10000});await page.waitForTimeout(300);assert.equal(await page.locator('[data-practice-banner]').count(),0,'left');assert.equal(await page.locator('#tabs-bar').isVisible(),true,'tabs back');
  assert.equal(await page.locator('#home-page').count(),1,'normal screen back');
  assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[],'no page errors');await ctx.close();
 }
 console.log('PASS «وضع التجربة» P2: flag off = nothing; «تجربة» opens the training space with the orange banner and every other module hidden; survives a tab switch and a reload; wipe = everyone with a confirm; clean-all = managers, typed «امسح»; ✕ leaves; 390 fits');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
