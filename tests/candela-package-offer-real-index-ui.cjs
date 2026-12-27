// ci:fast
// «عروض الباكج» (20261220140000, «وايت فرايداي — كانديلا») on the REAL dashboard (index.html with every script and stylesheet,
// tests/helpers/real-home.cjs) at 390 and 1440, role reception. «تعاقد باكج» is the real reception-services act('package_sell') with the
// modal markup of reception-workspace.js modal(): choosing «ليزر كانديلا 3 جلسات — البطن» lazy-loads reception-offers.js once and shows
// «من غير عرض» (default) + «وايت فرايداي — كانديلا 3 جلسات» 1180 instead of 1200; picking it shows the price / saving; the offer name opens
// the details sheet (the 12 areas, ✕ closes); «حفظ» sends package_sell {patient_id, template_id, offer}; a package with no offer shows no
// picker and saves without «offer»; «من غير عرض» saves without «offer». «العروض» (the page) shows the package offer card «سعر باقة».
// Nothing wider than the screen; English digits; no page error. Fake server, sample data. SHOTS=<dir> saves the screenshots for the owner.
const path=require('path'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const {openRealHome}=require('./helpers/real-home.cjs');
const SHOTS=process.env.SHOTS;
const AREAS=[['البطن',1180,1200],['البكيني',480,500],['البكيني ولاين البكيني وتحت الإبط',750,900],['الجسم كامل بالبطن والضهر',6350,6500],['الجسم كامل بدون البطن والضهر',4850,5000],
 ['المؤخرة',1080,1100],['الموستاج',120,150],['الوجه',380,385],['اليدين بالكامل',1270,1300],['تحت الإبط',380,385],['نصف الرجلين',1270,1300],['نصف اليدين',980,1000]];
const PKG={code:'candela_white_friday_2026',kind:'package_price',label:'وايت فرايداي — كانديلا 3 جلسات',description:'سعر الوايت فرايداي على باكجات ليزر كانديلا 3 جلسات (12 منطقة) — سعر الباكج الأساسي في قايمة الأسعار زي ما هو، والعرض اختيار وقت التعاقد.',
 percent:null,valid_from:'2026-12-20',valid_to:'2027-01-15',status:'active',segment:'all',uses:4,package_count:12,departments:[],services:[],providers:[],excluded:[],excluded_count:0,service_count:0,
 packages:AREAS.map(a=>({name:'ليزر كانديلا 3 جلسات — '+a[0],offer_price:a[1],list_price:a[2]}))};
const NY={code:'new_year_2027',label:'عرض رأس السنة',description:'',percent:50,valid_from:'2026-12-19',valid_to:'2027-01-15',segment:'all',status:'active',uses:148,departments:['الجلدية والتجميل'],services:[],providers:[],excluded:[],excluded_count:0,service_count:0};
async function install(page){
 await page.evaluate(({PKG,NY})=>{window.__calls=[];const old=window.__fake.rpc;
  window.__fake.rpc=(n,a)=>{window.__calls.push([n,JSON.parse(JSON.stringify(a||{}))]);
   if(n==='clinic_reception_offers_list')return Promise.resolve({data:{today:'2026-12-20',can_manage:false,offers:[JSON.parse(JSON.stringify(NY)),JSON.parse(JSON.stringify(PKG))]},error:null});
   if(n==='clinic_reception_package_offers_for')return Promise.resolve({data:{day:'2026-12-20',price:a.p_template==='t1'?1200:3000,offers:a.p_template==='t1'?[{code:PKG.code,label:PKG.label,description:PKG.description,valid_from:PKG.valid_from,valid_to:PKG.valid_to,price:1200,offer_price:1180,saving:20}]:[]},error:null});
   return old?old(n,a):Promise.resolve({data:null,error:null});};},{PKG,NY});}
async function fits(page,label){const over=await page.evaluate(()=>[...document.querySelectorAll('.rx-modal *,.rof-overlay *')].filter(e=>{const r=e.getBoundingClientRect();return r.width>0&&(r.right>innerWidth+1||r.left<-1);}).map(e=>e.className||e.tagName).slice(0,5));
 assert.deepEqual(over,[],label+': nothing wider than the screen');}
const digits=async(page,sel,label)=>{const t=await page.locator(sel).first().innerText();assert(!/[٠-٩]/.test(t),label+': English digits only');return t;};
async function openSell(page){
 await page.evaluate(()=>{const esc=s=>String(s==null?'':s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
  const field=(name,title,type,value,extra)=>'<label>'+esc(title)+'<input name="'+name+'" type="'+(type||'text')+'" value="'+esc(value==null?'':value)+'" '+(extra||'required')+'></label>';
  const select=(name,title,rows,chosen)=>'<label>'+esc(title)+'<select name="'+name+'" required><option value="">اختر</option>'+rows.map(r=>'<option value="'+esc(r[0])+'" '+(r[0]===chosen?'selected':'')+'>'+esc(r[1])+'</option>').join('')+'</select></label>';
  /* the same markup as reception-workspace.js modal() */
  const modal=(title,body,save)=>{if(document.querySelector('.rx-modal'))return null;const root=document.createElement('div');root.className='modal-backdrop rx-modal';root.innerHTML='<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3>'+esc(title)+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form">'+body+'<p role="status" data-rx-status></p><footer><button class="btn btn-primary" type="submit">حفظ</button><button class="btn" type="button" data-rx-cancel>إلغاء</button></footer></form></section>';
   document.body.appendChild(root);const form=root.querySelector('form');root.querySelector('.modal-close').onclick=()=>root.remove();root.querySelector('[data-rx-cancel]').onclick=()=>root.remove();
   form.onsubmit=async e=>{e.preventDefault();if(!form.reportValidity())return;const v={};new FormData(form).forEach((x,k)=>v[k]=x);try{await save(v,'k');root.remove();}catch(err){root.querySelector('[data-rx-status]').textContent=err.message;}};return root;};
  const data={workspace:{id:'ws1',mode:'live'},patients:[{id:'p1',file_no:'F-100',name:'مريضة تجربة'}],
   templates:[{id:'t1',name:'ليزر كانديلا 3 جلسات — البطن',price:1200,visits:3,variable_visits:false},{id:'t2',name:'باكج تقشير 3 جلسات',price:3000,visits:3,variable_visits:false}]};
  window.__c={data,workspace:'ws1',modal,esc,field,select,money:n=>Number(n).toLocaleString('en-US')+' ج.م',btn:()=>'',
   command:(a,p)=>{window.__calls.push(['command:'+a,p]);return Promise.resolve({id:'k1'});}};
  window.SSMPDReceptionModules.act('package_sell','',window.__c);});
 await page.waitForSelector('.rx-modal [name="template_id"]');}
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});
 try{
  for(const width of [390,1440]){
   let {page,ctx,errors}=await openRealHome(browser,{width,approvals:0,notif:'0',role:'reception'});
   await install(page);
   // ---- «تعاقد باكج» with the offer ----
   await openSell(page);
   await page.selectOption('.rx-modal [name="patient_id"]','p1');await page.selectOption('.rx-modal [name="template_id"]','t1');
   await page.waitForSelector('.rx-modal [data-rof-pkg] [data-rof-pkg-pick]',{timeout:20000});await page.waitForTimeout(200);
   assert.equal(await page.locator('script[src*="reception-offers.js"]').count(),1,'reception-offers.js lazy-loaded once');
   assert.deepEqual(await page.evaluate(()=>window.__calls.filter(c=>c[0]==='clinic_reception_package_offers_for').pop()[1]),{p_workspace:'ws1',p_template:'t1',p_patient:'p1'});
   assert.deepEqual(await page.evaluate(()=>[...document.querySelectorAll('.rx-modal [data-rof-pkg-pick]')].map(r=>r.value)),['','candela_white_friday_2026']);
   assert.equal(await page.evaluate(()=>document.querySelector('.rx-modal [data-rof-pkg-pick]').checked),true,'«من غير عرض» first and default');
   let t=await digits(page,'.rx-modal [data-rof-pkg]','picker');assert.match(t,/1,180 ج\.م بدل 1,200 ج\.م/);
   await page.check('.rx-modal [data-rof-pkg-pick][value="candela_white_friday_2026"]');
   t=await digits(page,'.rx-modal [data-rof-pkg]','picker on');assert.match(t,/سعر الباكج بالعرض/);assert.match(t,/توفير 20 ج\.م/);assert.match(t,/مجموعها 1,180 ج\.م/);
   await fits(page,'package picker');
   await page.locator('.rx-modal [data-rof-pkg]').scrollIntoViewIfNeeded();
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-package-offer-picker.png')});
   // details: the 12 areas, ✕
   await page.click('.rx-modal [data-rof-pkg] [data-rof-open="candela_white_friday_2026"]');await page.waitForSelector('.rof-details');
   await page.waitForFunction(()=>document.querySelectorAll('.rof-details .rof-pkgs li').length===12);
   t=await digits(page,'.rof-details','details');assert.match(t,/نصف اليدين/);assert.match(t,/980 ج\.م/);assert.match(t,/بيتختار وقت «تعاقد باكج»/);
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-package-offer-details.png')});
   await page.click('.rof-details [data-rof-x]');assert.equal(await page.locator('.rof-details').count(),0,'✕ closes the details');
   await page.click('.rx-modal button[type="submit"]');await page.waitForFunction(()=>window.__calls.some(c=>c[0]==='command:package_sell'));
   assert.deepEqual(await page.evaluate(()=>window.__calls.filter(c=>c[0]==='command:package_sell').pop()[1]),{patient_id:'p1',template_id:'t1',offer:'candela_white_friday_2026'},'sends the offer code');
   assert.equal(await page.locator('.rx-modal').count(),0,'saved and closed');
   // ---- «من غير عرض» → no «offer» ----
   await openSell(page);await page.selectOption('.rx-modal [name="patient_id"]','p1');await page.selectOption('.rx-modal [name="template_id"]','t1');
   await page.waitForSelector('.rx-modal [data-rof-pkg] [data-rof-pkg-pick]');await page.click('.rx-modal button[type="submit"]');
   await page.waitForFunction(()=>window.__calls.filter(c=>c[0]==='command:package_sell').length===2);
   assert.deepEqual(await page.evaluate(()=>window.__calls.filter(c=>c[0]==='command:package_sell').pop()[1]),{patient_id:'p1',template_id:'t1'},'no offer picked → no «offer»');
   // ---- a package with no offer: no picker; the ✕ of the form closes it ----
   await openSell(page);await page.selectOption('.rx-modal [name="patient_id"]','p1');await page.selectOption('.rx-modal [name="template_id"]','t2');
   await page.waitForFunction(()=>window.__calls.some(c=>c[0]==='clinic_reception_package_offers_for'&&c[1].p_template==='t2'));await page.waitForTimeout(200);
   assert.equal(await page.locator('.rx-modal [data-rof-pkg]').isVisible(),false,'no offer → no picker');
   await page.click('.rx-modal .modal-close');assert.equal(await page.locator('.rx-modal').count(),0,'✕ closes the form');
   // ---- «العروض»: the package offer card ----
   await page.evaluate(()=>window.SSMPDReceptionOffers.openPage({workspace:'ws1'}));await page.waitForSelector('.rof-page [data-rof-card="candela_white_friday_2026"]');
   t=await digits(page,'.rof-page [data-rof-card="candela_white_friday_2026"]','card');assert.match(t,/سعر باقة/);assert.match(t,/12 باكدج/);assert.match(t,/استخدم 4 مرة/);
   await fits(page,'offers page');
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-offers-page-package.png')});
   await page.click('.rof-page [data-rof-x]');assert.equal(await page.locator('.rof-page').count(),0,'✕ closes the page');
   assert.deepEqual(errors,[],'no page error');await ctx.close();
  }
  console.log('PASS Candela package offer on the real index.html at 390/1440: «تعاقد باكج» lazy-loads the picker once, «من غير عرض» default, the offer 1180 instead of 1200 with the saving + installments note, details (12 areas) ✕, «حفظ» sends {offer}, none picked → no offer, a package with no offer → no picker, ✕ closes the form, «العروض» card «سعر باقة», fits, English digits, no page error');
 }catch(e){console.error(e);process.exitCode=1;}finally{await browser.close();process.exit(process.exitCode||0);}
})();
