// ci:fast
// «مصدر حجوزات ماسا» (owner 2026-12-01): source chip next to «من ماسا» on auto-booked Masa cards + «📊 حسب المصدر» window
// (✕ / Esc / backdrop close, today / 7 days / month, referral → doctors → patient names). Read only: the only RPCs are
// clinic_reception_auto_book 'list' (unchanged) and clinic_reception_masa_sources 'tags' / 'report'.
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');
(async()=>{
 const cards=['ap1','ap2','ap3','ap4'].map(a=>'<li><button data-tl-open="'+a+'">مريض</button><article data-tl-card="'+a+'"><header><h4>مريض '+a+'</h4></header></article></li>').join('');
 const dom=new JSDOM('<!doctype html><body><div id="host"><header class="rx-header"><div class="rx-actions"></div></header><div class="rx-actions" data-section-actions></div><ol>'+cards+'</ol></div></body>',{runScripts:'outside-only'});
 const w=dom.window,calls=[],T=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());
 const rows=[{id:'e1',source:'masa',state:'booked',day:T,appointment_id:'ap1'},{id:'e2',source:'masa',state:'booked',day:T,appointment_id:'ap2'},
  {id:'e3',source:'masa',state:'booked',day:T,appointment_id:'ap3'},{id:'e4',source:'whatsapp',state:'booked',day:T,appointment_id:'ap4'}];
 const tags=[{appointment_id:'ap1',kind:'vezeeta',method_id:6,method:'Vezeeta'},{appointment_id:'ap2',kind:'doctor_referral',method_id:20,method:'د. سامي'},
  {appointment_id:'ap3',kind:'unknown',method_id:99,method:'X'}];
 const at=h=>T+'T'+h+':00:00+02:00';
 const report={today:{total:5,groups:[{kind:'facebook',count:2,doctors:null},{kind:'doctor_referral',count:2,doctors:[{name:'د. سامي',count:1},{name:'',count:1}]},{kind:'unknown',count:1,doctors:null}],
   rows:[{id:'1',starts_at:at('10'),patient_name:'هبة',doctor_name:'أخصائي جلدية',kind:'facebook',method_id:1},{id:'2',starts_at:at('11'),patient_name:'منى',kind:'facebook',method_id:1},
     {id:'3',starts_at:at('12'),patient_name:'أحمد',kind:'doctor_referral',method_id:20,method:'د. سامي'},{id:'4',starts_at:at('13'),patient_name:'كريم',kind:'doctor_referral',method_id:3,method:'تحويلات اطباء'},
     {id:'5',starts_at:at('14'),patient_name:'سارة',kind:'unknown',method_id:99,method:'X'}]},
  week:{total:0,groups:[],rows:[]}};
 w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a))]);
   if(n==='clinic_reception_auto_book')return {data:{enabled:true,synced_at:new Date().toISOString(),rows},error:null};
   if(n==='clinic_reception_masa_sources'&&a.p_action==='tags')return {data:{tags},error:null};
   if(n==='clinic_reception_masa_sources'&&a.p_action==='report'){return {data:a.p_payload.from===T?report.today:report.week,error:null};}
   return {data:null,error:{message:'unexpected '+n}};}}};
 w.eval(fs.readFileSync('assets/js/reception/reception-auto-book.js','utf8'));w.eval(fs.readFileSync('assets/js/reception/masa-booking-source.js','utf8'));
 const host=w.document.getElementById('host'),c={host,workspace:'ws1',from:T,to:T,data:{workspace:{mode:'live'}},load:()=>Promise.resolve()};
 await w.SSMPDReceptionAutoBook.decorate(c,'appointments');await new Promise(r=>setTimeout(r,10));
 // chips
 const h4=a=>host.querySelector('[data-tl-card="'+a+'"] h4');
 assert.ok(h4('ap1').querySelector('.rx-ab-masa'),'«من ماسا» chip kept');
 let s=h4('ap1').querySelector('.rx-ms-tag');assert.equal(s.textContent,'فيزيتا');assert.ok(s.classList.contains('rx-ms-src'));assert.equal(s.previousSibling.previousSibling,h4('ap1').querySelector('.rx-ab-masa'),'right after «من ماسا»');
 s=h4('ap2').querySelector('.rx-ms-tag');assert.equal(s.textContent,'تحويل · د. سامي');assert.ok(s.classList.contains('rx-ms-ref'));
 assert.equal(h4('ap3').querySelector('.rx-ms-tag'),null,'unknown source: no chip');assert.ok(h4('ap3').querySelector('.rx-ab-masa'));
 assert.equal(h4('ap4').querySelector('.rx-ms-tag'),null,'whatsapp booking: no Masa source');
 assert.equal(host.querySelector('[data-tl-open="ap1"] .rx-ms-tag'),null,'not on the short timeline row (390px: the name would be squeezed)');
 const tc=calls.find(x=>x[0]==='clinic_reception_masa_sources');assert.equal(tc[1].p_action,'tags');assert.equal(tc[1].p_workspace,'ws1');
 // re-decorate does not duplicate
 await w.SSMPDReceptionAutoBook.decorate(c,'appointments');await new Promise(r=>setTimeout(r,10));
 assert.equal(h4('ap1').querySelectorAll('.rx-ms-tag').length,1);assert.equal(host.querySelectorAll('[data-ms-open]').length,1);
 // window
 const doc=w.document,btn=host.querySelector('.rx-ab-sync [data-ms-open]');assert.match(btn.textContent,/حسب المصدر/);
 btn.click();await new Promise(r=>setTimeout(r,10));let m=doc.querySelector('[data-ms-modal] .rx-ab-modal');assert.ok(m);
 assert.equal(calls.at(-1)[1].p_action,'report');assert.deepEqual(calls.at(-1)[1].p_payload,{from:T,to:T});
 assert.match(m.textContent,/حسب المصدر — حجوزات ماسا/);assert.match(m.textContent,/فيسبوك/);assert.match(m.textContent,/مش محدد/);assert.match(m.textContent,/5 حجز/);
 assert.equal(m.querySelector('[data-ms-range="today"]').getAttribute('aria-pressed'),'true');
 m.querySelector('[data-ms-g="facebook"]').click();assert.deepEqual([...m.querySelectorAll('[data-ms-names] b')].map(x=>x.textContent),['هبة','منى']);
 m.querySelector('[data-ms-g="doctor_referral"]').click();assert.equal(m.querySelector('[data-ms-names]'),null,'referral opens doctors first');
 assert.deepEqual([...m.querySelectorAll('[data-ms-d]')].map(x=>x.textContent.replace(/\d+$/,'')),['د. سامي','تحويلات اطباء (من غير اسم)']);
 m.querySelector('[data-ms-d="doc:د. سامي"]').click();assert.deepEqual([...m.querySelectorAll('[data-ms-names] b')].map(x=>x.textContent),['أحمد']);
 m.querySelector('[data-ms-d="doc:"]').click();assert.deepEqual([...m.querySelectorAll('[data-ms-names] b')].map(x=>x.textContent),['كريم']);
 m.querySelector('[data-ms-range="week"]').click();await new Promise(r=>setTimeout(r,10));
 const wk=calls.at(-1)[1].p_payload;assert.equal(wk.to,T);assert.equal((new Date(T)-new Date(wk.from))/864e5,6);assert.match(m.textContent,/مفيش حجوزات ماسا في الفترة دي/);
 m.querySelector('[data-ms-range="month"]').click();await new Promise(r=>setTimeout(r,10));assert.equal(calls.at(-1)[1].p_payload.from,T.slice(0,8)+'01');
 // ✕ closes; Esc closes; backdrop closes
 m.querySelector('[data-ms-close]').click();assert.equal(doc.querySelector('[data-ms-modal]'),null,'✕ closes');
 btn.click();await new Promise(r=>setTimeout(r,10));doc.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(doc.querySelector('[data-ms-modal]'),null,'Esc closes');
 btn.click();await new Promise(r=>setTimeout(r,10));const bd=doc.querySelector('[data-ms-modal]');bd.dispatchEvent(new w.MouseEvent('click',{bubbles:true}));assert.equal(doc.querySelector('[data-ms-modal]'),null,'backdrop closes');
 // only read RPCs
 assert.deepEqual([...new Set(calls.map(x=>x[0]+':'+x[1].p_action))].sort(),['clinic_reception_auto_book:list','clinic_reception_masa_sources:report','clinic_reception_masa_sources:tags']);
 const html=fs.readFileSync('index.html','utf8');assert.match(html,/masa-booking-source\.js\?v=[A-Za-z0-9._-]+/);
 assert.ok(html.indexOf('reception-auto-book.js')<html.indexOf('masa-booking-source.js'));
 console.log('masa booking source dom: ok');
})().catch(e=>{console.error(e);process.exit(1);});
