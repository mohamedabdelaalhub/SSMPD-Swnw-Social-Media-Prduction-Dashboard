// ci:fast
// «بيع مستلزمات» from reception (owner 2026-12-11) — every button (rule 9) as the RECEPTION role on the LIVE workspace, with the
// real reception modal, the real «تشغيل اليوم» board and its tiles row:
//  1) tile «بيع مستلزمات» → window: patient typing search → pick → «تغيير المريض» → pick again; store; item + qty;
//     «+ صنف تاني» / «شيل»; total; without «المريض وافق على السعر» nothing is sent; «بيع وأضف للفاتورة» → sell with the
//     patient, store, lines at the sale price and a token → «اتباع ✓» → «حصّل دلوقتي» → reload + the normal collect-invoice;
//  2) the arrived card «⋯» → «بيع مستلزمات» → the card's patient (context with appointment_id), no «تغيير المريض»; ✕ closes, «إلغاء» closes;
//  3) «مبيعات المستلزمات وإرجاع» → list → «إرجاع» → «رجوع» → «إرجاع» → reason required → «رجّع وخصم من الفاتورة» → return; a paid
//     invoice shows no «إرجاع»; «إغلاق»;
//  4) not on an expected card; not for nursing; refused on the trial workspace.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const wait=(ms=20)=>new Promise(r=>setTimeout(r,ms));
function realModal(w){const src=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'),i=src.indexOf('function modal(title,body,save,onSaved,opts)'),j=src.indexOf('return root;}',i)+'return root;}'.length;
 w.eval('var host=null;function load(){} function friendly(e){return e;} function esc(v){return String(v==null?"":v).replace(/[&<>"\']/g,function(c){return {"&":"&amp;","<":"&lt;",">":"&gt;","\\"":"&quot;","\'":"&#39;"}[c];});}'+src.slice(i,j)+';window.__modal=modal;');return w.__modal;}
assert.ok(fs.existsSync('assets/index/reception-supply-sale.js.json'),'the page loads the script (assets/index entry)');
assert.equal(JSON.parse(fs.readFileSync('assets/index/reception-supply-sale.js.json','utf8')).src,'assets/js/reception/reception-supply-sale.js');
(async()=>{
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const ap=(id,name,q,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'0100'+id,provider_id:'d1',provider_name:'د. جلدية تجريبية',department:'جلدية',service_name:'كشف',starts_at:new Date().toISOString(),queue_status:q,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_paid:0,patient_payable_total:0,due_invoices:[]},extra||{});
 const model={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[ap('4','سارة تجريبية','in_service',{visit_id:'v4'}),ap('7','هاني جاي','expected')]};
 const P1={id:'rp1',file_no:'10234',name:'سارة تجريبية',phone:'01000000004'},P2={id:'rp2',file_no:'10877',name:'سامي تجريبي',phone:''};
 const CTX={patient:null,locations:[{id:'L1',name:'فرعي مستلزمات تمريض'},{id:'L2',name:'رئيسي أدوية'}],
  items:[{id:'g',name:'جوانتي لاتكس (زوج)',unit:'زوج',sale_price:10,stock:{L1:340}},{id:'s',name:'شاش معقم',unit:'قطعة',sale_price:5,stock:{L1:120,L2:4}},{id:'k',name:'كريم مهدئ',unit:'أنبوبة',sale_price:85,stock:{L2:2}}]};
 const SALE={id:'S1',created_at:new Date().toISOString(),by:'منى — استقبال',patient_id:'rp1',file_no:'10234',patient:'سارة تجريبية',invoice_id:'INV9',invoice_no:1009,amount:35,due:35,location:'فرعي مستلزمات تمريض',note:'',
  lines:[{id:'LN1',item_id:'g',item:'جوانتي لاتكس (زوج)',quantity:2,sale_price:10,amount:20,returned_qty:0,returned_amount:0},{id:'LN2',item_id:'s',item:'شاش معقم',quantity:3,sale_price:5,amount:15,returned_qty:0,returned_amount:0}]};
 const PAID={...SALE,id:'S0',invoice_id:'INV8',invoice_no:1008,due:0,lines:[{...SALE.lines[0],id:'LN0'}]};
 const dom=new JSDOM('<main id="host"></main>',{url:'https://board.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,calls=[],errors=[],acts=[],toasts=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.alert=m=>errors.push('alert '+m);
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>false};w.SSMPDToast={show:(t,k)=>toasts.push([t,k])};
 w.SSMPDDb={client:{rpc:async(name,args)=>{calls.push([name,JSON.parse(JSON.stringify(args||{}))]);
  if(name==='clinic_reception_journey_hub_snapshot')return {data:JSON.parse(JSON.stringify(model)),error:null};
  if(name==='clinic_reception_supply_sale'){const a=args.p_action,p=args.p_payload||{};
   if(a==='context')return {data:Object.assign(JSON.parse(JSON.stringify(CTX)),p.appointment_id==='4'?{patient:P1}:{}),error:null};
   if(a==='patients')return {data:/سا/.test(p.q)?[P1,P2]:[],error:null};
   if(a==='sell')return {data:JSON.parse(JSON.stringify(SALE)),error:null};
   if(a==='list')return {data:[JSON.parse(JSON.stringify(SALE)),JSON.parse(JSON.stringify(PAID))],error:null};
   if(a==='return')return {data:Object.assign(JSON.parse(JSON.stringify(SALE)),{amount:25,due:25}),error:null};}
  return {data:null,error:{message:'unexpected '+name}};}}};
 w.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:(a,id,c)=>{acts.push([a,id,c&&c.workspace]);return true;},bookingFields:()=>'',bookingWire:()=>{}};
 for(const f of ['today/today-operations','today/today-shortcuts','reception/reception-supply-sale'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const modal=realModal(w),host=w.document.querySelector('#host');let loads=0;
 const ctx={host,workspace:'ws-live',data:{workspace:{mode:'live'},invoices:[]},modal,field:()=>'',select:()=>'',load:()=>{loads++;ctx.data.invoices=[{id:'INV9',due:35}];return Promise.resolve();}};
 host.innerHTML=w.SSMPDReceptionModules.panel('journey',ctx);
 const q=s=>host.querySelector(s),M=()=>w.document.querySelector('.rx-modal'),MQ=s=>M().querySelector(s);
 const until=async(f,what)=>{for(let i=0;i<400;i++){const v=f();if(v)return v;await wait(10);}throw new Error('timed out waiting for '+what);};
 const submit=async()=>{const f=MQ('form');f.requestSubmit?f.requestSubmit():f.dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await wait(40);};
 const sale=()=>calls.filter(c=>c[0]==='clinic_reception_supply_sale');
 await until(()=>q('.journey-board'),'board');
 // 4) not on the expected card
 assert.equal(q('[data-journey-action="supply_sale"][data-id="7"]'),null,'no sale before the patient arrives');

 // 1) the tile
 const tile=await until(()=>q('[data-tds-tiles] [data-journey-action="supply_sale"]'),'tile «بيع مستلزمات»');
 assert.match(tile.textContent,/بيع مستلزمات/);
 tile.click();await until(()=>M()&&MQ('[data-ss-q]'),'sale window');
 assert.equal(M().querySelector('#rx-title').textContent,'بيع مستلزمات');
 assert.deepEqual(sale()[0][1],{p_workspace:'ws-live',p_action:'context',p_payload:{}});
 assert.equal(MQ('[type="submit"]').textContent,'بيع وأضف للفاتورة');
 const type=async(el,v)=>{el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));await wait(320);};
 await type(MQ('[data-ss-q]'),'سا');await until(()=>MQ('[data-ss-pick="rp2"]'),'search hits');
 assert.deepEqual(sale().pop()[1].p_payload,{q:'سا'});
 MQ('[data-ss-pick="rp2"]').click();await wait();assert.match(MQ('[data-ss-patient]').textContent,/سامي تجريبي — ملف 10877/);
 MQ('[data-ss-change]').click();await wait();assert(MQ('[data-ss-q]'),'«تغيير المريض» brings the search back');
 await type(MQ('[data-ss-q]'),'سارة');MQ('[data-ss-pick="rp1"]').click();await wait();assert.match(MQ('[data-ss-patient]').textContent,/سارة تجريبية — ملف 10234/);
 const loc=MQ('[data-ss-loc]');assert.deepEqual([...loc.options].map(o=>o.textContent),['فرعي مستلزمات تمريض','رئيسي أدوية']);
 assert.equal(MQ('[data-ss-line="0"] [data-ss-item] option[value="k"]').disabled,false,'an item that is in another store stays pickable (it moves the store — tests/reception-supply-sale-store-default.cjs)');assert.match(MQ('[data-ss-line="0"] [data-ss-item] option[value="k"]').textContent,/موجود في «رئيسي أدوية»/);
 const pick=(i,id,n)=>{const tr=MQ('[data-ss-line="'+i+'"]'),s=tr.querySelector('[data-ss-item]');s.value=id;s.dispatchEvent(new w.Event('change',{bubbles:true}));const qn=MQ('[data-ss-line="'+i+'"] [data-ss-qty]');qn.value=n;qn.dispatchEvent(new w.Event('input',{bubbles:true}));};
 pick(0,'g','2');MQ('[data-ss-add]').click();await wait();pick(1,'s','3');
 assert.match(MQ('[data-ss-total]').textContent,/35/);
 MQ('[data-ss-add]').click();await wait();assert.equal(M().querySelectorAll('[data-ss-line]').length,3);
 MQ('[data-ss-drop="2"]').click();await wait();assert.equal(M().querySelectorAll('[data-ss-line]').length,2,'«شيل» removes the row');
 assert.match(MQ('[data-ss-line="0"]').textContent,/10[\s\S]*20[\s\S]*340/);
 await submit();assert.equal(sale().filter(c=>c[1].p_action==='sell').length,0,'nothing sold before «المريض وافق على السعر»');
 MQ('[data-ss-note]').value='طلبتها بعد الكشف';MQ('[data-ss-ok]').checked=true;await submit();
 const sell=await until(()=>sale().find(c=>c[1].p_action==='sell'),'sell');
 const pl=sell[1].p_payload;assert.equal(sell[1].p_workspace,'ws-live');assert(pl.token,'token');
 assert.deepEqual({patient_id:pl.patient_id,location_id:pl.location_id,patient_confirmed:pl.patient_confirmed,appointment_id:pl.appointment_id,note:pl.note,lines:pl.lines},
  {patient_id:'rp1',location_id:'L1',patient_confirmed:true,appointment_id:null,note:'طلبتها بعد الكشف',lines:[{item_id:'g',quantity:'2',sale_price:'10'},{item_id:'s',quantity:'3',sale_price:'5'}]});
 await until(()=>M()&&MQ('[data-ss-result]'),'result');
 assert.match(MQ('[data-ss-result]').textContent,/فاتورة مستلزمات رقم 1009 على ملف سارة تجريبية بـ 35 ج.م/);
 assert.equal(MQ('[type="submit"]').textContent,'حصّل دلوقتي');
 await submit();await until(()=>acts.length,'collect');
 assert.equal(loads,1,'reload first so the new invoice is in the data');
 assert.deepEqual(acts[0],['collect-invoice','INV9','ws-live'],'the normal «تسجيل تحصيل» on the supplies invoice');
 assert.equal(M(),null);

 // 2) the arrived card «⋯» → the card's patient; ✕ and «إلغاء»
 const cardBtn=await until(()=>q('[data-journey-action="supply_sale"][data-id="4"]'),'card button');
 cardBtn.click();await until(()=>M()&&MQ('[data-ss-patient]'),'card sale window');
 assert.deepEqual(sale().pop()[1].p_payload,{appointment_id:'4'});
 assert.match(MQ('[data-ss-patient]').textContent,/سارة تجريبية/);assert.equal(MQ('[data-ss-change]'),null,'the card patient is fixed');
 MQ('.modal-close').click();await wait();assert.equal(M(),null,'✕ closes');
 cardBtn.click();await until(()=>M()&&MQ('[data-ss-patient]'),'again');
 MQ('[data-rx-cancel]').click();await wait();assert.equal(M(),null,'«إلغاء» closes');
 const n0=sale().filter(c=>c[1].p_action==='sell').length;assert.equal(n0,1,'closing sells nothing');

 // 3) «مبيعات المستلزمات وإرجاع»
 cardBtn.click();await until(()=>M()&&MQ('[data-ss-history]'),'history button');
 MQ('[data-ss-history]').click();await until(()=>M()&&MQ('[data-ss-sale="S1"]'),'list');
 assert.deepEqual(sale().filter(c=>c[1].p_action==='list').pop()[1].p_payload,{patient_id:'rp1'});
 assert.equal(MQ('[data-ss-sale="S0"] [data-ss-return]'),null,'a paid invoice: no «إرجاع»');assert.match(MQ('[data-ss-sale="S0"]').textContent,/إشعار دائن/);
 MQ('[data-ss-return="LN1"]').click();await wait();assert(MQ('[data-ss-ret-form]'));
 MQ('[data-ss-ret-close]').click();await wait();assert.equal(MQ('[data-ss-ret-form]'),null,'«رجوع» closes the return form');
 MQ('[data-ss-return="LN1"]').click();await wait();
 MQ('[data-ss-ret-qty]').value='1';MQ('[data-ss-ret-go]').click();await wait();
 assert.match(MQ('[data-rx-status]').textContent,/اكتب سبب المرتجع/);assert.equal(sale().filter(c=>c[1].p_action==='return').length,0);
 MQ('[data-ss-ret-reason]').value='المريضة رجّعتها';MQ('[data-ss-ret-go]').click();
 const ret=await until(()=>sale().find(c=>c[1].p_action==='return'),'return');
 assert.deepEqual({line_id:ret[1].p_payload.line_id,quantity:ret[1].p_payload.quantity,reason:ret[1].p_payload.reason},{line_id:'LN1',quantity:'1',reason:'المريضة رجّعتها'});assert(ret[1].p_payload.token);
 await until(()=>/اترجع — الفاتورة بقت 25/.test(MQ('[data-rx-status]').textContent),'return done');
 assert.equal(MQ('[data-rx-cancel]').textContent,'إغلاق');MQ('[data-rx-cancel]').click();await wait();assert.equal(M(),null,'«إغلاق» closes');
 const ml=w.SSMPDSupplySale.sales(ctx,{});await until(()=>MQ('[data-ss-sale]'),'today list');MQ('.modal-close').click();await wait();assert.equal(M(),null,'✕ closes the list');
 assert.deepEqual(sale().filter(c=>c[1].p_action==='list').pop()[1].p_payload,{},'today');

 // 4) trial workspace refused; nursing sees no button
 assert.equal(w.SSMPDSupplySale.open(Object.assign({},ctx,{data:{workspace:{mode:'trial'}}}),{}),null);assert.equal(M(),null);
 assert.match(toasts.pop()[0],/المساحة الفعلية بس/);
 w.SSMPDAuth.currentAdmin={id:'u2',role:'nursing'};w.SSMPDRoles.rolesOf=()=>['nursing'];
 assert.equal(w.SSMPDSupplySale.can(),false);assert.equal(w.SSMPDSupplySale.open(ctx,{}),null);
 assert.deepEqual(errors,[]);
 console.log('PASS reception supply sale buttons (reception, live): tile + card «⋯» → patient search / «تغيير المريض» → store, items, «+ صنف تاني» / «شيل», total → patient OK required → «بيع وأضف للفاتورة» (sell) → «حصّل دلوقتي» (reload + collect-invoice); ✕ / «إلغاء» close; «مبيعات المستلزمات وإرجاع» → «إرجاع» / «رجوع» / reason required / «رجّع وخصم من الفاتورة» (return) / «إغلاق»; paid invoice no return; trial + nursing refused');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
