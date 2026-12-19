// ci:fast
// Owner 2026-12-18 «حل سريع» (four packages made «for practice» went live): every pricing screen that writes the REAL shared catalogue
// (المستلزمات / الخدمات / الباكجز — incl. the package offer / booking fields) shows the fixed warning at the top and next to every save
// button, and every save / delete asks «سيُحفظ هذا على النظام الفعلي. متابعة؟» first. Role super_admin (the pricing editor), sample data.
// Every button is pressed: «رجوع», ✕, Esc, a click outside → nothing sent; «حفظ على النظام الفعلي» → the same save / delete as before.
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');
const WARN='تنبيه: هذه الشاشة تعمل على البيانات الفعلية — أي حفظ هنا يظهر فورًا في النظام الحقيقي. للتجربة استخدم «ادخل وضع التجربة» من أعلى الشاشة.';
(async()=>{const dom=new JSDOM('<main id="view-container"></main>',{runScripts:'outside-only',url:'https://example.test'}),w=dom.window,doc=w.document;
 const calls=[];w.SSMPDAuth={currentAdmin:{id:'owner',role:'super_admin'}};w.SSMPDRoles={canSeeTab:()=>true,canModuleAction:()=>true};w.SSMPDToast={error:()=>{},show:()=>{}};
 const sup=[{id:'s1',name:'جوانتي تجربة',unit:'قطعة',unit_cost:5,consumption_per_patient:1}],svc=[{id:'v1',name:'خدمة تجربة',category:'التحاليل',base_price:100,supplies_used:[],profit_margin_percent:0,active:true}],
  pkg=[{id:'p1',name:'باكج تجربة',services_included:[{service_id:'v1',quantity:1,visit_no:1}],profit_margin_percent:0,booking_enabled:false,active:true},
       {id:'p2',name:'باكج موقوف تجربة',services_included:[{service_id:'v1',quantity:1,visit_no:1}],profit_margin_percent:0,booking_enabled:false,active:false}];
 w.SSMPDDb={listPricingSupplies:async()=>sup,listPricingServices:async()=>svc,listPricingPackages:async()=>pkg,pricingDoctorContracts:async()=>[],
  savePricingSupply:async p=>{calls.push(['save-supply',p.id]);return p;},savePricingService:async p=>{calls.push(['save-service',p.id]);return p;},savePricingPackage:async p=>{calls.push(['save-package',p.id]);return p;},
  deletePricingSupply:async id=>{calls.push(['del-supply',id]);},deletePricingService:async id=>{calls.push(['del-service',id]);},deletePricingPackage:async id=>{calls.push(['del-package',id]);}};
 w.confirm=()=>{throw new Error('native confirm must not be used');};
 w.eval(fs.readFileSync('assets/js/finance/render-accounting.js','utf8'));const settle=async()=>{for(let i=0;i<10;i++)await new Promise(r=>setTimeout(r,0));};
 const host=doc.querySelector('main'),q=s=>doc.querySelector(s),dlg=()=>q('[data-live-confirm]');
 w.SSMPDRenderAccounting.render(host);await settle();
 const ways=[['back',b=>b.querySelector('[data-live-no]').click()],['x',b=>b.querySelector('[data-live-x]').click()],['esc',()=>doc.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}))],['outside',b=>b.dispatchEvent(new w.MouseEvent('click',{bubbles:true}))]];
 for(const [sec,edit,save,del,kind] of [['supplies','[data-edit-supply="s1"]','#sp-save','[data-del-supply="s1"]','supply'],['services','[data-edit-service="v1"]','#sv-save','[data-del-service="v1"]','service'],['packages','[data-edit-package="p1"]','#pk-save','[data-del-package="p1"]','package']]){
  if(!q('[data-acc-section="'+sec+'"]')&&q('[data-acc-back]')){q('[data-acc-back]').click();await settle();}
  q('[data-acc-section="'+sec+'"]').click();await settle();
  const top=host.querySelector('[data-live-warn="top"]');assert(top,sec+': warning at the top');assert.equal(top.textContent,WARN);assert.equal(host.querySelectorAll('[data-live-warn="top"]').length,1);
  // save: warning next to the button, then the confirm; every way out sends nothing
  for(const [how,out] of ways){q(edit).click();await settle();const note=q('.modal-backdrop [data-live-warn="save"]')||q('[data-live-warn="save"]');assert(note,sec+': warning next to save');assert.equal(note.textContent,WARN);
   q(save).click();await settle();const b=dlg();assert(b,sec+' '+how+': confirm');assert.match(b.textContent,/سيُحفظ هذا على النظام الفعلي\. متابعة؟/);assert(b.querySelector('[data-live-x]'),'✕');
   out(b);await settle();assert.equal(dlg(),null);assert.equal(calls.length,0,sec+' '+how+': nothing saved');assert(q(save),sec+' '+how+': the form stays open');
   [...doc.querySelectorAll('.modal-backdrop')].filter(x=>!x.hasAttribute('data-live-confirm')).forEach(x=>x.remove());}
  q(edit).click();await settle();q(save).click();await settle();dlg().querySelector('[data-live-yes]').click();await settle();
  assert.deepEqual(calls.pop(),['save-'+kind,kind==='supply'?'s1':kind==='service'?'v1':'p1'],sec+': «حفظ على النظام الفعلي» saves');assert.equal(calls.length,0);
  if(!host.querySelector(del)){if(q('[data-acc-back]')){q('[data-acc-back]').click();await settle();}q('[data-acc-section="'+sec+'"]').click();await settle();}
  // delete: the old question is kept inside the same confirm
  host.querySelector(del).click();await settle();assert.match(dlg().textContent,/تأكيد حذف/);dlg().querySelector('[data-live-no]').click();await settle();assert.equal(calls.length,0,sec+': delete «رجوع»');
  host.querySelector(del).click();await settle();dlg().querySelector('[data-live-yes]').click();await settle();assert.deepEqual(calls.pop(),['del-'+kind,kind==='supply'?'s1':kind==='service'?'v1':'p1']);
 }
 // stopped packages (owner 2026-12-18 «اخفي الباقات»): hidden by default under «عرض الباكدجات الموقوفة (1)», one tap shows them with «موقوف»
 if(q('[data-acc-back]')){q('[data-acc-back]').click();await settle();}q('[data-acc-section="packages"]').click();await settle();
 const stoppedRow=()=>host.querySelector('[data-edit-package="p2"]').closest('tr');
 assert.equal(stoppedRow().hidden,true,'stopped package hidden');assert.equal(host.querySelector('[data-edit-package="p1"]').closest('tr').hidden,false);
 assert.equal(host.querySelector('.kpi-card .value').textContent,'1','count = active packages only');
 const tg=host.querySelector('[data-pkg-toggle]');assert.equal(tg.textContent,'عرض الباكدجات الموقوفة (1)');
 tg.click();assert.equal(stoppedRow().hidden,false);assert.match(stoppedRow().textContent,/موقوف/);assert.equal(tg.textContent,'إخفاء الباكدجات الموقوفة (1)');
 tg.click();assert.equal(stoppedRow().hidden,true,'hidden again');assert.equal(pkg.length,2,'nothing deleted');assert.equal(calls.length,0,'toggle sends nothing');
 dom.window.close();console.log('PASS pricing live warning (super_admin): fixed warning on المستلزمات / الخدمات / الباكجز and next to every save; save + delete confirm «حفظ على النظام الفعلي» (رجوع / ✕ / Esc / outside = nothing); same calls as before; stopped packages folded under «عرض الباكدجات الموقوفة»');
})().catch(e=>{console.error(e);process.exitCode=1;});
