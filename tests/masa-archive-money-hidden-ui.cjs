// ci:fast
// أرشيف ماسا لخدمة العملاء: المبالغ مخفية (فصل الأرقام المالية 2026-12-01؛ تصليح 4 من تفصيص التقارير 2026-12-06).
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(__dirname+'/../assets/js/reception/masa-archive.js','utf8');
const tick=()=>new Promise(r=>setTimeout(r,20));
const results=[{source:'current',masa_patient_id:'P1',name:'أحمد محمد علي',phone:'01012345678',age:34,insurance_name:'تأمين مصر',is_blocked:false,is_deleted:false,dashboard_patient:{id:'dp1',patient_code:'P-2026-000001'}},{source:'old',masa_patient_id:'P2',name:'محمد أحمد علي',phone:'01119876543',age:null,is_blocked:true,is_deleted:true,dashboard_patient:null}];
const opened={ok:true,patient:{source:'current',masa_patient_id:'P1',name:'أحمد محمد علي',phone:'01012345678',phone2:'0122',age:34,birth_date:'1992-03-14',birth_date_flag:true,address:'حدائق الأهرام',job:'مهندس',insurance_name:'تأمين مصر',insurance_no:'4471920',relative_name:'منى',relative_phone:'0100',membership_no:'M-1',is_blocked:false,is_deleted:false,dashboard_patient:{id:'dp1',patient_code:'P-2026-000001'}},
 bookings:Array.from({length:8},(_,i)=>({official_booking_id:i,date:'2026-11-'+(20-i),time:'10:30',doctor_id:14,service:'كشف',state:i%2?'عدم حضور':'حضور'})),
 invoices:[{id:1,invoice_no:'INV-1',date:'2026-11-12',doctor_id:14,net:1500,discount:150,paid:1350,remaining:0,is_paid:true,deleted:false},{id:2,invoice_no:'INV-2',date:'2026-10-28',doctor_id:14,net:1250,discount:0,paid:0,remaining:1250,deleted:false}],
 receipts:[{id:1,receipt_no:'R-1',date:'2026-11-12',amount:1350,deleted:false,methods:['نقدي']}],same_phone_other_name:2,booking_states:{'حضور':4,'عدم حضور':4}};
// Customer service gets the file with money_hidden (server strips the amounts): no amount column, status words only.
const hiddenOpen=Object.assign({},opened,{money_hidden:true,
 invoices:[{id:1,invoice_no:'INV-1',date:'2026-11-12',doctor_id:14,is_paid:true,has_remaining:false,deleted:false},{id:2,invoice_no:'INV-2',date:'2026-10-28',doctor_id:14,is_paid:false,has_remaining:true,deleted:false}],
 receipts:[{id:1,receipt_no:'R-1',date:'2026-11-12',deleted:false,methods:['نقدي']}]});
(async()=>{const dom=new JSDOM('<div id="h"></div>',{url:'https://t.invalid',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,d=w.document,calls=[];
 w.SSMPDRoles={hasAnyRole:(a,r)=>r.includes(a.role)};w.SSMPDAuth={currentAdmin:{role:'customer_service'}};
 w.SSMPDGotoTab=()=>{};w.SSMPDRenderPatients={openPatientById:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,a.p]);return Promise.resolve({data:a.p.action==='search'?{ok:true,results}:hiddenOpen});}}};
 w.SSMPDReceptionModules={sections:()=>[],panel:s=>'base-'+s,act(){},bookingWire(){}};
 w.eval(src);const M=w.SSMPDReceptionModules;
 assert.ok(M.sections({data:{workspace:{mode:'live'}}}).some(r=>r[0]==='masa-archive'),'customer service sees the section');
 d.getElementById('h').innerHTML=M.panel('masa-archive');await tick();
 d.querySelector('[name=q]').value='0101234';d.querySelector('[data-ma-form]').dispatchEvent(new w.Event('submit',{bubbles:true,cancelable:true}));await tick();
 d.querySelector('[data-ma-open="0"]').click();await tick();
 const body=()=>d.body.textContent;
 assert.ok(d.querySelector('.ma.is-open'),'file opened');
 for(const h of ['الصافي','الخصم','المدفوع','المبلغ'])assert.ok(!body().includes(h),'no money header: '+h);
 assert.ok(!/1,?250|1,?350|1,?500/.test(body()),'no amount shown');
 assert.ok(body().includes('عليه متبقي'),'remaining shown as words');assert.ok(body().includes('متبقي')&&body().includes('مدفوعة'),'invoice status chips');
 assert.ok(body().includes('نقدي'),'receipt methods kept');
 d.querySelector('[data-ma-pop="inv"]').click();assert.ok(d.querySelector('.ma-modal'),'invoices popup opens');assert.ok(!d.querySelector('.ma-modal').textContent.includes('الصافي'));
 d.querySelector('[data-ma-x]').click();assert.equal(d.querySelector('.ma-modal'),null,'✕ closes the popup');
 d.querySelector('[data-ma-pop="rc"]').click();assert.ok(d.querySelector('.ma-modal'));assert.ok(!d.querySelector('.ma-modal').textContent.includes('المبلغ'));d.querySelector('[data-ma-x]').click();
 d.querySelector('[data-ma-close]').click();assert.ok(!d.querySelector('.ma.is-open'),'back to results');
 // nothing owed → «مفيش متبقي»
 hiddenOpen.invoices=[hiddenOpen.invoices[0]];d.querySelector('[data-ma-open="0"]').click();await tick();assert.ok(body().includes('مفيش متبقي'));
 console.log('PASS masa archive UI money hidden (customer service): no amounts, status words, popups and ✕ work.');w.close();
})().catch(e=>{console.error(e);process.exit(1);});
