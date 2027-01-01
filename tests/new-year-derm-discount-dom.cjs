// ci:fast
// «خصم رأس السنة» للجلدية والتجميل (owner 2026-12-19, mockup new-year-derm-discount p1–p6, 20261219500000) — rule 9 / 10 / 12, jsdom,
// LIVE workspace data shape, reception role (the discount box is the reception booking form's). The real reception-booking-discount.js
// on a form whose submit handler is set BEFORE enhance (as reception-workspace.js modal() does). Fake date = the form's visit day.
// Checks: chip shown / enabled only for the server-listed derm services, disabled with the note on another clinic, gone outside the
// window (2027-01-16); presets 25 / 30 / 40 / 50 each pressed; cap 50 (51 warns); the confirmation window — ✕ / «→ رجوع» / «رجوع» each
// go back without saving, «تأكيد الخصم» saves once with new_year 40; the Candela choice card (exactly one selected, offer ↔ base + %);
// existing kinds unchanged (5 kinds, special 30, vezeeta 40); «⋯» gates; the usage report window (✕). Fake names / numbers only.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const SRC=fs.readFileSync('assets/js/reception/reception-booking-discount.js','utf8');
const CAMP={code:'new_year_2027',kind:'new_year',label:'خصم رأس السنة',workspace:'sono',valid_from:'2026-12-19',valid_to:'2027-01-15',max:50,presets:[25,30,40,50],may_replace_offer:true,
 departments:['الجلدية والتجميل','جلديه وتجميل','نحت وتنسيق القوام'],service_ids:['s1','s3'],offer_base:{s3:1500}};
const DATA={workspace:{id:'ws1',mode:'live'},campaigns:[CAMP],patients:[{id:'p1',name:'مريضة تجربة'}],
 services:[{id:'s1',name:'جلسة تقشير كيميائي',department:'الجلدية والتجميل',price:1200},{id:'s2',name:'كشف أنف وأذن',department:'أنف وأذن',price:350},
  {id:'s3',name:'ليزر كانديلا — الإبط',department:'الجلدية والتجميل',price:1000,pricing_evidence:{source:'offer',reason:'عرض ديسمبر لكانديلا'}},{id:'s4',name:'كشف طوارئ جلدية',department:'الجلدية والتجميل',price:500}]};
function page(day,svc){const dom=new JSDOM('<!doctype html><body><form class="rx-form"><input name="patient_id" value="p1"><div class="rx-combo-field"></div><select name="service_id">'+DATA.services.map(s=>'<option value="'+s.id+'"'+(s.id===svc?' selected':'')+'>'+s.name+'</option>').join('')+'</select><input name="day" value="'+day+'"><select name="package_id"><option value="" selected></option></select><footer><button type="submit">حفظ الحجز</button></footer></form></body>',{runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,d=w.document;
 w.SSMPDDb={client:{rpc:()=>Promise.resolve({data:null})}};w.eval(SRC);
 const form=d.querySelector('form'),saved=[];form.onsubmit=function(e){e.preventDefault();const v={};new w.FormData(form).forEach((x,k)=>v[k]=x);saved.push(v);};
 w.SSMPDReceptionBookingDiscount.enhance(form,{data:DATA,workspace:'ws1'});
 const fire=(el,t)=>el.dispatchEvent(new w.Event(t||'change',{bubbles:true})),on=form.querySelector('[data-rbd-on]');on.checked=true;fire(on);
 const chip=()=>form.querySelector('input[name="discount_kind"][value="new_year"]');
 return {w,d,form,saved,fire,on,chip,kinds:()=>[...form.querySelectorAll('input[name="discount_kind"]')].filter(x=>!x.closest('label').hidden).map(x=>x.value),
  pick:k=>{const x=form.querySelector('input[name="discount_kind"][value="'+k+'"]');x.checked=true;fire(x);},submit:()=>form.requestSubmit()};}
(async()=>{
 // 1) derm service in the window: chip visible + enabled; presets; cap 50; summary
 let P=page('2026-12-27','s1');assert.ok(P.chip(),'chip rendered');assert.equal(P.chip().closest('label').hidden,false);assert.equal(P.chip().disabled,false);
 assert.match(P.chip().closest('label').textContent,/خصم رأس السنة/);
 assert.deepEqual(P.kinds(),['new_year','syndicate','vezeeta','family','staff','special']);
 assert.equal(P.form.querySelector('[data-rbd-ny-presets]').hidden,true,'presets only for new_year');
 P.pick('new_year');assert.equal(P.form.querySelector('[data-rbd-ny-presets]').hidden,false);assert.equal(P.form.querySelector('[data-rbd-ny-hint]').hidden,false);
 assert.match(P.form.querySelector('[data-rbd-ny-hint]').textContent,/حتى 50٪ — الجلدية والتجميل فقط حتى 15 يناير/);
 assert.equal(P.form.elements.discount_percent.max,'50');
 for(const v of ['25','30','40','50']){P.form.querySelector('[data-rbd-ny-p="'+v+'"]').click();assert.equal(P.form.elements.discount_percent.value,v);
  assert.deepEqual([...P.form.querySelectorAll('[data-rbd-ny-p]')].filter(b=>b.getAttribute('aria-pressed')==='true').map(b=>b.getAttribute('data-rbd-ny-p')),[v]);}
 P.form.elements.discount_percent.value='51';P.fire(P.form.elements.discount_percent,'input');assert.equal(P.form.querySelector('[data-rbd-warn]').hidden,false);assert.match(P.form.querySelector('[data-rbd-warn]').textContent,/أقصى خصم رأس السنة 50٪/);
 P.form.querySelector('[data-rbd-ny-p="40"]').click();const sum=P.form.querySelector('[data-rbd-sum]');
 assert.equal(sum.hidden,false);assert.match(sum.textContent,/1,200/);assert.match(sum.textContent,/480/);assert.match(sum.textContent,/720/);assert.match(sum.textContent,/خصم رأس السنة \(40٪\)/);
 assert.doesNotMatch(P.form.innerHTML,/[٠-٩]{2}٪|[٠-٩],[٠-٩]/,'new amounts in English digits');
 // 2) the confirmation window: ✕ / header رجوع / footer رجوع go back (nothing saved); تأكيد الخصم saves once
 const conf=()=>P.d.querySelector('[data-rbd-ny-confirm]');
 P.submit();assert.ok(conf(),'confirmation shown');assert.equal(P.saved.length,0);
 const t=conf().textContent;assert.match(t,/تأكد من نسبة خصم رأس السنة في الجلدية والتجميل/);assert.match(t,/40%/);assert.match(t,/مريضة تجربة/);assert.match(t,/جلسة تقشير كيميائي/);assert.match(t,/الجلدية والتجميل/);assert.match(t,/1,200/);assert.match(t,/480/);assert.match(t,/720/);
 assert.ok(conf().querySelector('[data-rbd-ny-x]').textContent.trim()==='×'&&conf().querySelector('[data-rbd-ny-back]').textContent.includes('رجوع'),'✕ and ← رجوع visible (rule 10)');
 conf().querySelector('[data-rbd-ny-x]').click();assert.equal(conf(),null);assert.equal(P.saved.length,0,'✕ → back, nothing saved');assert.equal(P.form.elements.discount_percent.value,'40','same data');
 P.submit();conf().querySelector('[data-rbd-ny-back]').click();assert.equal(conf(),null);assert.equal(P.saved.length,0,'← رجوع → back');
 P.submit();conf().querySelector('[data-rbd-ny-cancel]').click();assert.equal(conf(),null);assert.equal(P.saved.length,0,'رجوع → back');
 P.submit();const esc=new P.w.KeyboardEvent('keydown',{key:'Escape',bubbles:true});conf().dispatchEvent(esc);assert.equal(conf(),null,'Esc too');
 P.submit();conf().querySelector('[data-rbd-ny-go]').click();assert.equal(conf(),null);assert.equal(P.saved.length,1,'تأكيد الخصم → saved once');
 assert.equal(P.saved[0].discount_kind,'new_year');assert.equal(P.saved[0].discount_percent,'40');
 P.submit();assert.ok(conf(),'asked again on the next save (once per save)');conf().querySelector('[data-rbd-ny-x]').click();
 // other kinds never ask
 P.pick('special');P.form.elements.discount_percent.value='20';P.form.elements.discount_reason.value='تجربة';P.submit();assert.equal(conf(),null);assert.equal(P.saved.length,2);assert.equal(P.saved[1].discount_kind,'special');
 // 3) another clinic: chip disabled + the note; excluded derm service (emergency) the same
 for(const sv of ['s2','s4']){const Q=page('2026-12-27',sv);assert.equal(Q.chip().closest('label').hidden,false);assert.equal(Q.chip().disabled,true);assert.ok(Q.chip().closest('label').classList.contains('is-off'));
  assert.equal(Q.form.querySelector('[data-rbd-ny-off]').hidden,false);assert.match(Q.form.querySelector('[data-rbd-ny-off]').textContent,/متاح للجلدية والتجميل ونحت وتنسيق القوام فقط/);
  assert.equal(Q.form.elements.discount_percent.max,'30','30 there');}
 // switching the service from derm to another clinic drops the chip choice
 const S=page('2026-12-27','s1');S.pick('new_year');S.form.elements.service_id.value='s2';S.fire(S.form.elements.service_id);assert.equal(S.chip().checked,false);assert.equal(S.chip().disabled,true);
 // 4) after the window (fake date 2027-01-16): the chip is gone; the existing kinds exactly as before
 const A=page('2027-01-16','s1');assert.equal(A.chip().closest('label').hidden,true);assert.deepEqual(A.kinds(),['syndicate','vezeeta','family','staff','special']);
 A.pick('special');assert.equal(A.form.elements.discount_percent.max,'50','up to 30 applied, 31–50 asked for approval (owner 2026-12-29, 20261228140000)');A.pick('vezeeta');assert.equal(A.form.elements.discount_percent.value,'40');assert.equal(A.form.elements.discount_percent.readOnly,true);
 A.pick('staff');assert.equal(A.form.elements.discount_percent.max,'40');A.pick('family');assert.equal(A.form.elements.discount_percent.readOnly,true);
 // no campaigns at all (old snapshot) → no chip
 {const dom=new JSDOM('<form><select name="service_id"><option value="s1" selected>x</option></select><input name="day" value="2026-12-27"></form>',{runScripts:'outside-only'});dom.window.eval(SRC);
  dom.window.SSMPDReceptionBookingDiscount.enhance(dom.window.document.querySelector('form'),{data:{services:DATA.services},workspace:'ws1'});assert.equal(dom.window.document.querySelector('input[value="new_year"]'),null);}
 // 5) Candela offer line: the choice card — exactly one selected; offer price alone or base + % (never both)
 const C=page('2026-12-27','s3');const card=C.form.querySelector('[data-rbd-ny-choice]');
 assert.equal(card.hidden,false);assert.equal(C.on.closest('label').hidden,true,'no plain «خصم» switch on an offer line');assert.equal(C.form.querySelector('[data-rbd-offer]').hidden,true);
 const sel=()=>[...card.querySelectorAll('[data-rbd-ny-pick]')].filter(b=>b.getAttribute('aria-checked')==='true').map(b=>b.getAttribute('data-rbd-ny-pick'));
 assert.deepEqual(sel(),['offer'],'the offer price by default');assert.equal(C.on.checked,false);assert.match(card.textContent,/سعر عرض النبضات/);assert.match(card.textContent,/1,000/);
 card.querySelector('[data-rbd-ny-pick="new_year"]').click();assert.deepEqual(sel(),['new_year']);assert.equal(C.on.checked,true);assert.equal(C.chip().checked,true);
 C.form.querySelector('[data-rbd-ny-p="40"]').click();assert.match(card.textContent,/900/);assert.match(card.querySelector('[data-rbd-ny-diff]').textContent,/خصم رأس السنة أوفر للمريض بـ 100/);
 assert.match(C.form.querySelector('[data-rbd-sum]').textContent,/1,500/,'the % on the BASE price');assert.match(C.form.querySelector('[data-rbd-sum]').textContent,/900/);
 C.form.querySelector('[data-rbd-ny-p="25"]').click();assert.match(card.querySelector('[data-rbd-ny-diff]').textContent,/سعر عرض النبضات أوفر بـ 125/);assert.deepEqual(sel(),['new_year']);
 C.submit();assert.ok(C.d.querySelector('[data-rbd-ny-confirm]'));assert.match(C.d.querySelector('[data-rbd-ny-confirm]').textContent,/1,500/);C.d.querySelector('[data-rbd-ny-go]').click();
 assert.equal(C.saved.length,1);assert.equal(C.saved[0].discount_kind,'new_year');assert.equal(C.saved[0].discount_percent,'25');
 card.querySelector('[data-rbd-ny-pick="offer"]').click();assert.deepEqual(sel(),['offer']);assert.equal(C.on.checked,false);
 C.submit();assert.equal(C.d.querySelector('[data-rbd-ny-confirm]'),null);assert.equal(C.saved.length,2);assert.equal(C.saved[1].discount_kind,undefined,'offer price: no discount sent');
 // the same offer service outside the window: the old «السعر ده عرض» lock, no card
 const C2=page('2027-01-16','s3');assert.equal(C2.form.querySelector('[data-rbd-ny-choice]').hidden,true);assert.equal(C2.form.querySelector('[data-rbd-offer]').hidden,false);assert.equal(C2.on.disabled,true);
 // 6) «⋯» gates
 const B=new JSDOM('<body></body>',{runScripts:'outside-only'}).window;B.eval(SRC);const X=B.SSMPDReceptionBookingDiscount;
 assert.equal(X.canBooking({status:'booked',service_id:'s3',starts_at:'2026-12-27T10:00:00Z'},DATA),true,'offer derm in the window → «خصم على الحجز»');
 assert.equal(X.canBooking({status:'booked',service_id:'s3',starts_at:'2027-01-16T10:00:00Z'},DATA),false);
 assert.equal(X.canBooking({status:'booked',service_id:'s2',starts_at:'2027-01-16T10:00:00Z'},DATA),true,'other services unchanged');
 const vd={...DATA,visits:[{id:'v1',appointment_id:'a1'}],orders:[{id:'o1',visit_id:'v1',status:'ordered',service_id:'s1',price:1200,discount:40},{id:'o2',visit_id:'v1',status:'ordered',service_id:'s2',price:350,discount:0}],discounts:[{order_id:'o1',status:'approved',percent:40}]};
 assert.equal(X.canSame({id:'a1',status:'arrived',discount_kind:'new_year'},vd),false,'«نفس خصم الزيارة» never copies new_year');
 assert.equal(X.canSame({id:'a1',status:'arrived',discount_kind:'special'},vd),true,'… other kinds unchanged');
 // 7) the usage report window (super admin / GM / FM): numbers, ✕ closes
 const R=new JSDOM('<!doctype html><body></body>',{runScripts:'outside-only'}).window;
 R.SSMPDDb={client:{rpc:(n,a)=>{assert.equal(n,'clinic_reception_report_campaign_discounts');assert.equal(a.p_code,'new_year_2027');return Promise.resolve({data:{code:'new_year_2027',label:'خصم رأس السنة',workspace:'sono',valid_from:'2026-12-19',valid_to:'2027-01-15',max:50,count:74,total_discount:38640,avg_percent:36,replaced_offer:15,
  by_department:[{department:'الجلدية والتجميل',replaced:false,n:41,amount:19420},{department:'الجلدية والتجميل',replaced:true,n:15,amount:6920}],by_cashier:[{cashier:'كاشير تجربة',n:33,avg_percent:34,at_max:4}]}});}}};
 R.eval(fs.readFileSync('assets/js/reception/reception-new-year-report.js','utf8'));await R.SSMPDNewYearReport.open();
 const rep=R.document.querySelector('[data-nyr]');assert.ok(rep);assert.match(rep.querySelector('[data-nyr-total]').textContent,/38,640/);assert.match(rep.querySelector('[data-nyr-count]').textContent,/74/);assert.match(rep.querySelector('[data-nyr-avg]').textContent,/36%/);
 assert.match(rep.textContent,/\(بدل عرض النبضات\)/);assert.match(rep.textContent,/كاشير تجربة/);assert.match(rep.textContent,/19 ديسمبر 2026/);
 rep.querySelector('[data-nyr-close]').click();assert.equal(R.document.querySelector('[data-nyr]'),null,'✕ closes');
 // the drawer tile: managers only
 const drw=fs.readFileSync('assets/js/reception/reception-drawer.js','utf8');assert.match(drw,/\['nyreport','تقرير خصم رأس السنة'/);assert.match(drw,/reception-new-year-report\.js\?v=[^']+'/);
 assert.match(drw,/nyReportAllowed\(\)\{[^}]*'super_admin','general_manager','financial_manager'/);
 // the paper: «منه: خصم رأس السنة 40٪»
 const inv=fs.readFileSync('assets/js/reception/patient-invoice-print.js','utf8');assert.match(inv,/campaignLines\(d\.campaign_lines\)/);
 console.log('new-year-derm-discount-dom: ok');
})().catch(e=>{console.error(e);process.exit(1);});
