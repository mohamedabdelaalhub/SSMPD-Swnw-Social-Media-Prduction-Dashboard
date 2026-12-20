// ci:fast
// «العروض» (owner 2026-12-20, mockup 2026-12-20-offers-tab, server 20261220130000) — rules 9 / 10 / 12, jsdom, LIVE workspace data shape.
// The real reception-booking-discount.js + reception-offers.js on a reception booking form whose submit handler is set BEFORE enhance
// (as reception-workspace.js modal() does). RPCs mocked by name with the server's shapes. Checks:
//  reception: the picker lists only the server's offers, «من غير عرض» by default (nothing sent), one choice → discount_kind=offer +
//  discount_campaign=<code> and NO percent sent, the other «خصم» box turned off (and turning it on clears the offer), net + «نصيب الطبيب
//  بيتحسب بعد الخصم», details sheet (✕ / Esc), «🏷 العروض» today sheet (✕), contract payer → note only, no offers → hidden, an offer booking
//  edited (pre-selected; «من غير عرض» sends discount_kind '' to clear it); «نفس خصم الزيارة» never offered for an offer visit.
//  the page: reception reads (tabs counts, no add / end); super admin adds (validation, departments / services chips via select + search
//  by typing, +10 visits, save → manage create payload) and ends (manage end); ✕ closes. Fake names / numbers only.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const SRC=fs.readFileSync('assets/js/reception/reception-booking-discount.js','utf8'),OFF=fs.readFileSync('assets/js/reception/reception-offers.js','utf8'),SS=fs.readFileSync('assets/js/select-search.js','utf8');
const NY={code:'new_year_2027',label:'عرض رأس السنة — الجلدية والتجميل',description:'بمناسبة السنة الجديدة',percent:50,valid_from:'2026-12-19',valid_to:'2027-01-15',segment:'all',
 departments:['الجلدية والتجميل','نحت وتنسيق القوام'],excluded_count:0,service_count:0,price:1200,net:600,replaces_offer_price:false};
const VIS={code:'offer_20261201_aaaaaa',label:'عرض عملاء الزيارات',description:'',percent:20,valid_from:'2026-12-01',valid_to:'2027-01-31',segment:'min_visits',segment_min_visits:10,
 departments:[],excluded_count:0,service_count:3,price:1200,net:960,replaces_offer_price:false};
const SVC=[{id:'s1',code:'PEEL',name:'جلسة تقشير كيميائي',department:'الجلدية والتجميل',price:1200},{id:'s2',code:'ENT',name:'كشف أنف وأذن',department:'أنف وأذن',price:350}]
 .concat(Array.from({length:10},(_,i)=>({id:'x'+i,code:'X'+i,name:'خدمة تجربة '+i,department:i<5?'المعمل':'الأسنان',price:100+i})));
const DATA={workspace:{id:'ws1',mode:'live'},campaigns:[],patients:[{id:'p1',name:'مريضة تجربة'}],services:SVC,providers:[{id:'d1',name:'د. تجربة',department:'الجلدية والتجميل'}]};
const LIST={today:'2026-12-20',can_manage:false,offers:[
 Object.assign({},NY,{status:'active',uses:148,services:[],providers:[],excluded:[{code:'ER',name:'طوارئ'}],excluded_count:1}),
 Object.assign({},VIS,{status:'active',uses:37,services:[],providers:[]}),
 {code:'offer_20270201_bbbbbb',label:'اليوم العالمي للسرطان',percent:25,valid_from:'2027-02-01',valid_to:'2027-02-07',segment:'visited_department',segment_department:'المعمل',status:'upcoming',uses:0,departments:['المعمل'],services:[],providers:[],excluded_count:0,service_count:0},
 {code:'offer_20260520_cccccc',label:'يوم هاشيموتو',percent:30,valid_from:'2026-05-20',valid_to:'2026-05-31',segment:'all',status:'ended',uses:64,departments:[],services:[{code:'X1',name:'خدمة تجربة 1'}],providers:[],excluded_count:0,service_count:1}]};
function boot(opts){opts=opts||{};
 const dom=new JSDOM('<!doctype html><html dir="rtl"><body><form class="rx-form"'+(opts.payer?' data-payer="'+opts.payer+'"':'')+'><input name="patient_id" value="p1"><div class="rx-combo-field"></div><select name="service_id">'+SVC.map(s=>'<option value="'+s.id+'"'+(s.id===(opts.svc||'s1')?' selected':'')+'>'+s.name+'</option>').join('')+'</select><select name="provider_id"><option value="d1" selected>د. تجربة</option></select><input name="day" value="2026-12-20"><input name="quantity" value="1"><select name="package_id"><option value="" selected></option></select>'+(opts.payer?'<div data-rpk></div>':'')+(opts.clear?'':'')+'<button type="submit">حفظ</button></form></body></html>',{runScripts:'outside-only',pretendToBeVisual:true});
 const w=dom.window,d=w.document,calls=[],toasts=[];w.confirm=()=>true;w.SSMPDToast={show:(m,k)=>toasts.push([m,k||''])};
 const list=opts.list||LIST;
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a))]);
  if(n==='clinic_reception_offers_for')return Promise.resolve({data:{day:a.p_day,price:(SVC.find(s=>s.id===a.p_service)||{}).price,offer_price:false,base_price:null,visits:12,offers:a.p_service==='s1'?[NY,VIS]:[]}});
  if(n==='clinic_reception_offers_list')return Promise.resolve({data:list});
  if(n==='clinic_reception_offers_manage')return a.p_action==='create'&&!a.p.label.includes('تجربة')?Promise.resolve({error:{message:'x'}}):Promise.resolve({data:Object.assign({code:'offer_new',status:'active'},a.p)});
  return Promise.resolve({data:null});}}};
 w.SSMPDReception={ctx:{workspace:'ws1',data:DATA}};
 w.eval(SS);w.eval(SRC);w.eval(OFF);
 const form=d.querySelector('form'),saved=[];form.onsubmit=function(e){e.preventDefault();const v={};new w.FormData(form).forEach((x,k)=>v[k]=x);saved.push(v);};
 return {w,d,form,saved,calls,toasts};}
const tick=(n)=>new Promise(r=>setTimeout(r,n||260));
const fire=(w,el,t)=>el.dispatchEvent(new w.Event(t||'change',{bubbles:true}));
(async()=>{
 // ---------- reception: the picker on a cash booking ----------
 let B=boot();const {w,d,form}=B;
 w.SSMPDReceptionBookingDiscount.enhance(form,{data:DATA,workspace:'ws1'});await tick();
 const sec=form.querySelector('[data-rof]');assert.ok(sec,'picker attached');assert.equal(sec.hidden,false,'shown when the service has offers');
 const fc=B.calls.find(c=>c[0]==='clinic_reception_offers_for');assert.deepEqual(fc[1],{p_workspace:'ws1',p_service:'s1',p_provider:'d1',p_patient:'p1',p_day:'2026-12-20'},'picker asks the server for this service / doctor / patient / day');
 assert.equal(sec.compareDocumentPosition(form.querySelector('[data-rbd]'))&w.Node.DOCUMENT_POSITION_FOLLOWING,w.Node.DOCUMENT_POSITION_FOLLOWING,'picker sits above the «خصم» box');
 const radios=()=>[...sec.querySelectorAll('[data-rof-pick]')];
 assert.deepEqual(radios().map(r=>r.value),['','new_year_2027','offer_20261201_aaaaaa']);assert.equal(radios()[0].checked,true,'«من غير عرض» by default');
 assert.match(sec.textContent,/خصم 50٪/);assert.match(sec.textContent,/مؤهل: 12 زيارة/);assert.match(sec.textContent,/من 19 ديسمبر لحد 15 يناير/);assert.doesNotMatch(sec.textContent,/[٠-٩]/,'English digits only');
 assert.match(sec.querySelector('[data-rof-note]').textContent,/اختيار عرض واحد بس — من غير اختيار يبقى السعر كامل \(1,200 ج\.م\)/);
 form.requestSubmit();assert.equal(B.saved.length,1);assert.equal(B.saved[0].discount_kind,undefined,'no offer, no discount box → nothing sent');assert.equal(B.saved[0].discount_campaign,undefined);
 // the other box on, then an offer: the box turns off, only the offer goes
 const on=form.querySelector('[data-rbd-on]');on.checked=true;fire(w,on);
 radios()[1].checked=true;fire(w,radios()[1]);
 assert.equal(on.checked,false,'picking an offer turns the other «خصم» box off');
 const sum=sec.querySelector('[data-rof-sum]');assert.equal(sum.hidden,false);assert.match(sum.textContent,/السعر بعد خصم 50٪/);assert.match(sum.textContent,/600/);assert.match(sum.textContent,/نصيب الطبيب بيتحسب بعد الخصم/);
 form.requestSubmit();let v=B.saved.at(-1);assert.equal(v.discount_kind,'offer');assert.equal(v.discount_campaign,'new_year_2027');assert.equal(v.discount_percent,undefined,'the percent is never sent (the server takes the offer\'s)');
 form.elements.quantity.value='2';fire(w,form.elements.quantity,'input');assert.match(sum.textContent,/1,200/,'net × quantity');form.elements.quantity.value='1';fire(w,form.elements.quantity,'input');
 // turning the other box on clears the offer
 on.checked=true;fire(w,on);assert.equal(radios()[0].checked,true,'the «خصم» box on → «من غير عرض»');assert.equal(sum.hidden,true);
 {const sp=form.querySelector('input[name="discount_kind"][value="special"]');sp.checked=true;fire(w,sp);form.elements.discount_percent.value='10';form.elements.discount_reason.value='تجربة';}
 const n0=B.saved.length;form.requestSubmit();assert.equal(B.saved.length,n0+1,'submitted');v=B.saved.at(-1);assert.equal(v.discount_kind,'special','the other box\'s kind');assert.equal(v.discount_campaign,undefined,'no offer code');
 on.checked=false;fire(w,on);
 // details sheet: ✕ and Esc (rule 10)
 sec.querySelector('[data-rof-open="new_year_2027"]').click();let sh=d.querySelector('.rof-details');assert.ok(sh,'details open');assert.match(sh.textContent,/50٪ من سعر القائمة/);assert.match(sh.textContent,/الجلدية والتجميل \+ نحت وتنسيق القوام/);assert.match(sh.textContent,/كل المرضى/);assert.match(sh.textContent,/نقدي بس/);
 sh.querySelector('[data-rof-x]').click();assert.equal(d.querySelector('.rof-details'),null,'✕ closes the details');
 sec.querySelector('[data-rof-open="offer_20261201_aaaaaa"]').click();assert.match(d.querySelector('.rof-details').textContent,/10 زيارات فأكتر/);
 d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(d.querySelector('.rof-details'),null,'Esc closes too');
 // «🏷 العروض»: today's active offers, ✕
 sec.querySelector('[data-rof-today]').click();await tick(30);sh=d.querySelector('.rof-today');assert.ok(sh);assert.match(sh.textContent,/2 عروض شغالة/);assert.equal(sh.querySelectorAll('.rof-card').length,2,'active only');
 assert.doesNotMatch(sh.textContent,/اليوم العالمي للسرطان|هاشيموتو/);sh.querySelector('[data-rof-x]').click();assert.equal(d.querySelector('.rof-today'),null);
 // another service with no offer → the picker hides
 form.elements.service_id.value='s2';fire(w,form.elements.service_id);await tick();assert.equal(sec.hidden,true,'no offers → hidden');
 form.elements.service_id.value='s1';fire(w,form.elements.service_id);await tick();assert.equal(sec.hidden,false);
 // ---------- contract payer: the note only ----------
 B=boot({payer:'contract'});B.w.SSMPDReceptionBookingDiscount.enhance(B.form,{data:DATA,workspace:'ws1'});await tick();
 let s2=B.form.querySelector('[data-rof]');assert.equal(s2.querySelector('[data-rof-payer]').hidden,false,'contract payer: «العروض لا تُطبَّق…»');assert.equal(s2.querySelectorAll('[data-rof-pick]').length,0,'no offers on a contract line');
 assert.equal(B.calls.filter(c=>c[0]==='clinic_reception_offers_for').length,0,'no picker call for a contract payer');
 // ---------- editing an offer booking: pre-selected; «من غير عرض» clears it ----------
 B=boot();const ap={id:'a1',status:'booked',patient_id:'p1',provider_id:'d1',service_id:'s1',starts_at:'2026-12-20T10:00:00Z',discount_kind:'offer',discount_campaign:'offer_20261201_aaaaaa',discount_percent:20,discount_label:'عرض عملاء الزيارات 20٪'};
 B.form.insertAdjacentHTML('afterbegin','');B.w.SSMPDReceptionBookingDiscount.enhance(B.form,{data:DATA,workspace:'ws1',appointment:ap});await tick();
 let s3=B.form.querySelector('[data-rof]'),r3=[...s3.querySelectorAll('[data-rof-pick]')];assert.equal(r3.find(r=>r.checked).value,'offer_20261201_aaaaaa','the booking\'s offer pre-selected');
 assert.equal(B.form.querySelector('[data-rbd-on]').checked,false,'the other box is not pre-ticked for an offer booking');
 const clear=B.form.querySelector('[data-rbd-clear]');assert.ok(clear);assert.equal(clear.disabled,true,'the clear field off while an offer is picked');
 B.form.requestSubmit();v=B.saved.at(-1);assert.equal(v.discount_kind,'offer');assert.equal(v.discount_campaign,'offer_20261201_aaaaaa');
 r3[0].checked=true;fire(B.w,r3[0]);assert.equal(clear.disabled,false,'«من غير عرض» → the clear field on');B.form.requestSubmit();v=B.saved.at(-1);assert.equal(v.discount_kind,'','sends discount_kind \'\' (the server removes the offer)');assert.equal(v.discount_campaign,undefined);
 // «نفس خصم الزيارة» never for an offer visit
 const RD=B.w.SSMPDReceptionBookingDiscount;assert.equal(RD.canSame({id:'a2',status:'arrived',discount_kind:'offer'},{visits:[{id:'v',appointment_id:'a2'}],orders:[],discounts:[]}),false);
 // ---------- the page: reception reads ----------
 B=boot();let P=B.w.SSMPDReceptionOffers.openPage({workspace:'ws1'});await tick(30);
 assert.deepEqual(B.calls.at(-1),['clinic_reception_offers_list',{p_workspace:'ws1'}]);
 assert.equal(P.querySelector('[data-rof-add]').hidden,true,'reception: no «إضافة عرض جديد»');assert.equal(P.querySelectorAll('[data-rof-end]').length,0,'reception: no «إيقاف العرض»');
 assert.deepEqual([...P.querySelectorAll('[data-rof-tab]')].map(b=>b.textContent),['الكل 4','شغال 2','قادم 1','انتهى 1']);
 assert.equal(P.querySelectorAll('.rof-card').length,4);assert.match(P.textContent,/استخدم 148 مرة/);assert.match(P.textContent,/\(عدا 1\)/);assert.match(P.textContent,/زار قسم المعمل قبل كده/);
 P.querySelector('[data-rof-tab="upcoming"]').click();assert.equal(P.querySelectorAll('.rof-card').length,1);assert.match(P.textContent,/اليوم العالمي للسرطان/);
 P.querySelector('[data-rof-tab="ended"]').click();assert.match(P.querySelector('.rof-card').textContent,/انتهى/);
 P.querySelector('[data-rof-open]').click();assert.ok(B.d.querySelector('.rof-details'));B.d.querySelector('.rof-details [data-rof-x]').click();
 P.querySelector('[data-rof-x]').click();assert.equal(B.d.querySelector('.rof-page'),null,'✕ closes the page');
 // ---------- the page: super admin adds and ends ----------
 B=boot({list:Object.assign({},LIST,{can_manage:true})});P=B.w.SSMPDReceptionOffers.openPage({workspace:'ws1'});await tick(30);
 const add=P.querySelector('[data-rof-add]');assert.equal(add.hidden,false,'super admin: «إضافة عرض جديد»');assert.equal(P.querySelectorAll('[data-rof-end]').length,3,'«إيقاف العرض» on active / upcoming only');
 add.click();const F=B.d.querySelector('[data-rof-form]');assert.ok(F,'add form');const E=F.elements,err=F.querySelector('[data-rof-ferr]');
 F.requestSubmit();assert.equal(err.hidden,false);assert.match(err.textContent,/اسم العرض/);
 E.label.value='يوم تجربة السكر';E.description.value='بمناسبة اليوم العالمي للسكر';E.percent.value='30';F.requestSubmit();assert.match(err.textContent,/اختار الخدمات/);
 // departments + specific services: picked from searchable selects (rule 12: type to search)
 const ms=n=>F.querySelector('[data-rof-multi="'+n+'"]'),pick=(n,val)=>{const s=ms(n).querySelector('[data-rof-sel]');s.value=val;fire(B.w,s);};
 await tick(30);const svcSel=ms('service_codes').querySelector('[data-rof-sel]'),q=svcSel.parentNode.querySelector('[data-ss-q]')||ms('service_codes').querySelector('[data-ss-q]');
 assert.ok(q,'the services list (12 + options) has the typing search');q.value='تجربة 7';fire(B.w,q,'input');
 assert.deepEqual([...svcSel.options].filter(o=>!o.hidden&&o.value).map(o=>o.value),['X7'],'typing filters the services');
 assert.equal(ms('service_codes').querySelectorAll('[data-rof-rm="X7"]').length,1,'one match → picked as a chip');ms('service_codes').querySelector('[data-rof-rm="X7"]').click();q.value='';fire(B.w,q,'input');
 pick('departments','المعمل');pick('service_codes','ENT');pick('excluded_codes','X1');
 assert.deepEqual([...ms('departments').querySelectorAll('.rof-chip')].map(c=>c.textContent.replace('✕','')),['المعمل']);assert.equal(ms('excluded_codes').querySelector('.rof-chip.is-ex')!==null,true);
 ms('service_codes').querySelector('[data-rof-rm="ENT"]').click();assert.equal(ms('service_codes').querySelectorAll('.rof-chip').length,0,'✕ on a chip removes it');pick('service_codes','ENT');
 F.querySelector('[data-rof-mv="10"]').click();assert.equal(E.segment_min_visits.value,'10');assert.equal(F.querySelector('input[name="segment"]:checked').value,'min_visits');
 E.valid_from.value='2026-12-21';E.valid_to.value='2026-12-20';F.requestSubmit();assert.match(err.textContent,/راجع الفترة/);E.valid_to.value='2026-12-28';
 F.requestSubmit();await tick(30);
 const mc=B.calls.filter(c=>c[0]==='clinic_reception_offers_manage');assert.equal(mc.length,1);
 assert.deepEqual(mc[0][1],{p_action:'create',p:{label:'يوم تجربة السكر',description:'بمناسبة اليوم العالمي للسكر',percent:30,valid_from:'2026-12-21',valid_to:'2026-12-28',departments:['المعمل'],providers:[],service_codes:['ENT'],excluded_codes:['X1'],segment:'min_visits',segment_min_visits:10}});
 assert.equal(B.d.querySelector('[data-rof-form]'),null,'saved → the form closes');assert.match(B.toasts.at(-1)[0],/اتضاف العرض/);
 assert.equal(B.calls.filter(c=>c[0]==='clinic_reception_offers_list').length,2,'the page reloads');
 // server refusal is shown in the form
 P.querySelector('[data-rof-add]').click();const F2=B.d.querySelector('[data-rof-form]');F2.elements.label.value='عرض مرفوض';F2.elements.percent.value='10';const s=F2.querySelector('[data-rof-multi="departments"] [data-rof-sel]');s.value='المعمل';fire(B.w,s);
 F2.requestSubmit();await tick(30);assert.equal(F2.querySelector('[data-rof-ferr]').hidden,false,'server error shown');F2.querySelector('[data-rof-cancel]').click();assert.equal(B.d.querySelector('[data-rof-form]'),null,'«إلغاء» closes');
 // end
 P.querySelector('[data-rof-end="new_year_2027"]').click();await tick(30);
 assert.deepEqual(B.calls.filter(c=>c[0]==='clinic_reception_offers_manage').at(-1)[1],{p_action:'end',p:{code:'new_year_2027'}});assert.match(B.toasts.at(-1)[0],/اتوقف العرض/);
 P.querySelector('[data-rof-x]').click();assert.equal(B.d.querySelector('.rof-page'),null);
 console.log('PASS reception offers DOM: picker (server offers only, none by default, one choice → kind offer + code and no percent, other box off ↔ on clears, net + doctor note, ×qty), details ✕/Esc, today sheet ✕, contract payer note, no offers → hidden, offer booking edit (pre-selected, none → clear), no «نفس خصم الزيارة» on offers; page tabs + counts (reception reads only), super admin add (validation, searchable selects, chips, +10, payload) / refusal shown / end, ✕ everywhere');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
