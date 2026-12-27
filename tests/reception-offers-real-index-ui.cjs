// ci:fast
// «العروض» on the REAL dashboard (index.html with every script and stylesheet, tests/helpers/real-home.cjs) at 390 and 1440.
// Reception (role reception): ⋯ «خصم على الحجز» (the real openForBooking, the modal markup of reception-workspace.js modal()) lazy-loads
// reception-offers.js once; the picker lists the server's offers, «من غير عرض» first; picking «عرض رأس السنة» shows the net and saves
// {discount_kind:'offer', discount_campaign} with no percent; the details sheet and «🏷 العروض» close with ✕; «عايز…» → «العروض» opens the
// page (no add / end for reception). Super admin: «العروض» → «+ إضافة عرض جديد» → the form → «حفظ العرض» → manage create; ✕ closes.
// Nothing wider than the screen; English digits; no page error. Fake server, sample data. SHOTS=<dir> saves the screenshots for the owner.
const path=require('path'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const {openRealHome}=require('./helpers/real-home.cjs');
const SHOTS=process.env.SHOTS;
function fake(manage){
 const NY={code:'new_year_2027',label:'عرض رأس السنة',description:'بمناسبة السنة الجديدة، خصم على خدمات الجلدية والتجميل ونحت وتنسيق القوام لكل المرضى.',percent:50,valid_from:'2026-12-19',valid_to:'2027-01-15',segment:'all',departments:['الجلدية والتجميل','نحت وتنسيق القوام'],excluded_count:3,service_count:0,price:1200,net:600,replaces_offer_price:false};
 const VIS={code:'offer_20261201_aaaaaa',label:'عرض عملاء الزيارات',description:'',percent:20,valid_from:'2026-12-01',valid_to:'2027-01-31',segment:'min_visits',segment_min_visits:10,departments:['الجلدية والتجميل','الأسنان','العظام'],excluded_count:0,service_count:0,price:1200,net:960,replaces_offer_price:false};
 const list={today:'2026-12-20',can_manage:manage,offers:[Object.assign({},NY,{status:'active',uses:148,services:[],providers:[],excluded:[{code:'ER',name:'كشف طوارئ جلدية'},{code:'SG',name:'جراحة جلدية'},{code:'RP',name:'تقرير طبي'}]}),
  Object.assign({},VIS,{status:'active',uses:37,services:[],providers:[]}),
  {code:'offer_20261214_dddddd',label:'اليوم العالمي للسكر',percent:30,valid_from:'2026-12-14',valid_to:'2026-12-22',segment:'visited_department',segment_department:'الغدد الصماء',status:'active',uses:12,departments:[],services:[{code:'E1',name:'كشف الغدد الصماء'},{code:'L1',name:'تحليل السكر التراكمي'}],providers:[],excluded_count:0,service_count:2},
  {code:'offer_20270201_bbbbbb',label:'اليوم العالمي للسرطان',percent:25,valid_from:'2027-02-01',valid_to:'2027-02-07',segment:'visited_department',segment_department:'أمراض الدم',status:'upcoming',uses:0,departments:['أمراض الدم'],services:[],providers:[],excluded_count:0,service_count:0},
  {code:'offer_20260520_cccccc',label:'يوم هاشيموتو',percent:30,valid_from:'2026-05-20',valid_to:'2026-05-31',segment:'visited_department',segment_department:'الغدد الصماء',status:'ended',uses:64,departments:[],services:[],providers:[{id:'d2',name:'د. الغدد'}],excluded_count:0,service_count:4}]};
 return {NY,VIS,list};}
const SVC=[{id:'s1',code:'DERM-CLEAN',name:'جلسة تنظيف بشرة عميق',department:'الجلدية والتجميل',price:1200,active:true},{id:'s2',code:'LAB-CBC',name:'تحليل صورة دم كاملة',department:'المعمل',price:280,active:true},
 {id:'s3',code:'ENDO-1',name:'كشف الغدد الصماء',department:'الغدد الصماء',price:400,active:true},{id:'s4',code:'HEM-1',name:'متابعة أمراض الدم',department:'أمراض الدم',price:450,active:true}];
async function install(page,manage){const F=fake(manage);
 await page.evaluate(({F,SVC})=>{window.__calls=[];const old=window.__fake.rpc;
  window.__fake.rpc=(n,a)=>{window.__calls.push([n,JSON.parse(JSON.stringify(a||{}))]);
   if(n==='clinic_reception_offers_list')return Promise.resolve({data:JSON.parse(JSON.stringify(F.list)),error:null});
   if(n==='clinic_reception_offers_for')return Promise.resolve({data:{day:a.p_day,price:1200,offer_price:false,base_price:null,visits:12,offers:a.p_service==='s1'?[F.NY,F.VIS]:[]},error:null});
   if(n==='clinic_reception_offers_manage')return Promise.resolve({data:Object.assign({code:'offer_new',status:'active'},a.p),error:null});
   return old(n,a);};
  window.SSMPDReception=window.SSMPDReception||{};window.SSMPDReception.ctx=Object.assign({},window.SSMPDReception.ctx||{},{workspace:'ws1',data:{services:SVC,providers:[{id:'d1',name:'د. سارة — الجلدية',department:'الجلدية والتجميل',active:true},{id:'d2',name:'د. الغدد',department:'الغدد الصماء',active:true}]}});
 },{F,SVC});}
const fits=async(page,label)=>{const s=await page.evaluate(()=>({w:innerWidth,d:document.documentElement.scrollWidth}));assert(s.d<=s.w+1,label+' wider than the screen '+JSON.stringify(s));};
const digits=async(page,sel,label)=>{const t=await page.locator(sel).first().innerText();assert(!/[٠-٩]/.test(t),label+': English digits only');return t;};
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});
 try{
  for(const width of [390,1440]){
   // ---------------- reception ----------------
   let {page,ctx,errors}=await openRealHome(browser,{width,approvals:0,notif:'0',role:'reception'});
   await install(page,false);
   await page.evaluate(()=>{const esc=s=>String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
    const data={workspace:{id:'ws1',mode:'live'},campaigns:[],patients:[{id:'p1',name:'مريضة تجربة'}],services:window.SSMPDReception.ctx.data.services,
     appointments:[{id:'a1',status:'booked',patient_id:'p1',provider_id:'d1',service_id:'s1',starts_at:new Date().toISOString(),payer_kind:'cash'}],visits:[],orders:[]};
    /* the same markup as reception-workspace.js modal() */
    const modal=(title,body,save)=>{const root=document.createElement('div');root.className='modal-backdrop rx-modal';root.innerHTML='<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3>'+esc(title)+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form">'+body+'<p role="status" data-rx-status></p><footer><button class="btn btn-primary" type="submit">حفظ الخصم</button><button class="btn" type="button" data-rx-cancel>إلغاء</button></footer></form></section>';
     document.body.appendChild(root);const form=root.querySelector('form');root.querySelector('.modal-close').onclick=()=>root.remove();
     form.onsubmit=async e=>{e.preventDefault();if(!form.reportValidity())return;const v={};new FormData(form).forEach((x,k)=>v[k]=x);await save(v,'k');root.remove();};return root;};
    window.__ctx={data,workspace:'ws1',modal,command:(a,p)=>{window.__calls.push(['command:'+a,p]);return Promise.resolve({});}};
    window.SSMPDReceptionBookingDiscount.openForBooking('a1',window.__ctx);});
   await page.waitForSelector('.rx-modal [data-rof] [data-rof-pick]',{timeout:20000});await page.waitForTimeout(300);
   assert.equal(await page.locator('script[src*="reception-offers.js"]').count(),1,'reception-offers.js lazy-loaded once');
   assert.deepEqual(await page.evaluate(()=>[...document.querySelectorAll('.rx-modal [data-rof-pick]')].map(r=>r.value)),['','new_year_2027','offer_20261201_aaaaaa']);
   assert.equal(await page.evaluate(()=>document.querySelector('.rx-modal [data-rof-pick]').checked),true,'«من غير عرض» first and default');
   await page.check('.rx-modal [data-rof-pick][value="new_year_2027"]');
   assert.equal(await page.evaluate(()=>document.querySelector('.rx-modal [data-rbd-on]').checked),false,'the other «خصم» box off');
   let t=await digits(page,'.rx-modal [data-rof]','picker');assert.match(t,/السعر بعد خصم 50٪/);assert.match(t,/نصيب الطبيب بيتحسب بعد الخصم/);
   await fits(page,'picker');
   // owner review 2026-12-20: «حفظ الخصم» / «إلغاء» come AFTER the offers and the «السعر بعد خصم» box (choose, then save)
   assert.deepEqual(await page.evaluate(()=>{const f=document.querySelector('.rx-modal form'),kids=[...f.children],i=e=>kids.indexOf(e.closest('.rx-form > *'));
     return [i(f.querySelector('[data-rof]'))<i(f.querySelector('[data-rbd]')),i(f.querySelector('[data-rbd]'))<i(f.querySelector('footer')),i(f.querySelector('[data-rof-sum]'))<i(f.querySelector('footer'))];}),[true,true,true],'the buttons are last');
   await page.locator('.rx-modal footer').scrollIntoViewIfNeeded();
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-reception-offers.png')});
   // details ✕
   await page.click('.rx-modal [data-rof-open="new_year_2027"]');await page.waitForSelector('.rof-details');await page.waitForFunction(()=>/كشف طوارئ جلدية/.test(document.querySelector('.rof-details').innerText));t=await digits(page,'.rof-details','details');assert.match(t,/50٪ من سعر القائمة/);assert.match(t,/كشف طوارئ جلدية/);
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-offer-details.png')});
   await page.click('.rof-details [data-rof-x]');assert.equal(await page.locator('.rof-details').count(),0,'✕ closes the details');
   // «🏷 العروض» ✕
   await page.click('.rx-modal [data-rof-today]');await page.waitForSelector('.rof-today .rof-card');t=await digits(page,'.rof-today','today');assert.match(t,/3 عروض شغالة/);
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-today-offers.png')});
   await page.click('.rof-today [data-rof-x]');assert.equal(await page.locator('.rof-today').count(),0);
   // save
   await page.click('.rx-modal button[type="submit"]');await page.waitForFunction(()=>window.__calls.some(c=>c[0]==='command:booking_discount'));
   assert.deepEqual(await page.evaluate(()=>window.__calls.filter(c=>c[0]==='command:booking_discount').pop()[1]),{id:'a1',discount_kind:'offer',discount_campaign:'new_year_2027'},'saves the offer code only (the server takes the percent)');
   // «عايز…» → «العروض» (the real sheet row), reception reads only
   await page.evaluate(()=>window.SSMPDReceptionDrawer.want());
   const row=page.locator('[data-rd-want] [data-rd-go="offers"]');
   assert.equal(await row.count(),1,'«عايز…» has the «العروض» row for reception');assert.match(await row.innerText(),/العروض/);await row.click();
   await page.waitForSelector('.rof-page .rof-card',{timeout:20000});t=await digits(page,'.rof-page','page');
   assert.equal(await page.locator('.rof-page [data-rof-add]').isVisible(),false,'reception: no «إضافة عرض جديد»');assert.equal(await page.locator('.rof-page [data-rof-end]').count(),0,'reception: no «إيقاف العرض»');
   assert.match(t,/الكل 5/);assert.match(t,/استخدم 148 مرة/);await fits(page,'offers page');
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-offers-tab-reception.png')});
   await page.click('.rof-page [data-rof-x]');assert.equal(await page.locator('.rof-page').count(),0,'✕ closes the page');
   assert.deepEqual(errors,[],'no page error (reception)');await ctx.close();
   // ---------------- super admin ----------------
   ({page,ctx,errors}=await openRealHome(browser,{width,approvals:0,notif:'0',role:'super_admin'}));
   await install(page,true);
   await page.evaluate(()=>window.SSMPDReceptionDrawer.want());await page.waitForSelector('[data-rd-want] [data-rd-go="offers"]',{timeout:15000});await page.click('[data-rd-want] [data-rd-go="offers"]');
   await page.waitForSelector('.rof-page .rof-card',{timeout:20000});
   assert.equal(await page.locator('.rof-page [data-rof-add]').isVisible(),true,'super admin: «إضافة عرض جديد»');
   assert.equal(await page.locator('.rof-page [data-rof-end]').count(),4,'«إيقاف العرض» on active / upcoming');
   await fits(page,'offers page (super admin)');
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-offers-tab.png')});
   await page.click('.rof-page [data-rof-add]');await page.waitForSelector('[data-rof-form]');
   await page.fill('[data-rof-form] [name="label"]','اليوم العالمي للسرطان');await page.fill('[data-rof-form] [name="description"]','بمناسبة اليوم العالمي للسرطان، خصم على متابعة أمراض الدم للمرضى اللي زاروا القسم قبل كده.');
   await page.fill('[data-rof-form] [name="percent"]','25');
   await page.selectOption('[data-rof-form] [data-rof-multi="departments"] [data-rof-sel]','أمراض الدم');
   await page.selectOption('[data-rof-form] [data-rof-multi="service_codes"] [data-rof-sel]','LAB-CBC');
   await page.selectOption('[data-rof-form] [name="segment_department"]','أمراض الدم');
   assert.equal(await page.evaluate(()=>document.querySelector('[data-rof-form] input[name="segment"]:checked').value),'visited_department');
   await fits(page,'add form');await digits(page,'[data-rof-form]','add form');
   if(SHOTS)await page.screenshot({path:path.join(SHOTS,width+'-add-offer.png'),fullPage:false});
   await page.click('[data-rof-form] [data-rof-save]');await page.waitForFunction(()=>window.__calls.some(c=>c[0]==='clinic_reception_offers_manage'));
   const p=await page.evaluate(()=>window.__calls.filter(c=>c[0]==='clinic_reception_offers_manage').pop()[1]);
   assert.equal(p.p_action,'create');assert.equal(p.p.label,'اليوم العالمي للسرطان');assert.equal(p.p.percent,25);assert.deepEqual(p.p.departments,['أمراض الدم']);assert.deepEqual(p.p.service_codes,['LAB-CBC']);
   assert.equal(p.p.segment,'visited_department');assert.equal(p.p.segment_department,'أمراض الدم');
   await page.waitForFunction(()=>!document.querySelector('[data-rof-form]'));
   await page.click('.rof-page [data-rof-x]');assert.equal(await page.locator('.rof-page').count(),0);
   assert.deepEqual(errors,[],'no page error (super admin)');await ctx.close();
  }
  console.log('PASS reception offers on the real index (390 + 1440): reception picker lazy-loaded once (none first, offer → net + doctor note, saves code only), details / today ✕, «عايز…» → «العروض» read-only; super admin add (form → manage create) and end buttons, ✕; fits; English digits; no page error');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1);});
