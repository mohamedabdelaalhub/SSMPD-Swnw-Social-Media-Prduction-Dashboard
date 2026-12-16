// ci:fast
// «حجز جديد» → «حجز موعد» / «بيع مستلزمات» (owner 2026-12-11) — every button (rule 9) as the RECEPTION role on the LIVE workspace,
// and «مخازن البيع» as super_admin:
//  1) the timeline button reads «حجز جديد» (bookLabel) and a tap opens the chooser instead of the booking window; ✕ / Esc close it;
//     «حجز موعد» lets the SAME button through to the booking window (once); nursing / the trial workspace go straight to booking;
//  2) «بيع مستلزمات» → buyer typing search → pick → «تغيير»; «ملف سريع» (name two words, phone, age) → createPatientArchive + 'patient_attach' (with the phone);
//     item typing search across every sale store (store + stock + price on each hit) → + adds, − / + / ✕ on the line; payment chips;
//     nothing sold before «المشتري وافق على السعر» or over the stock; «بيع وتحصيل» → 'sell' with per-line store_id + the first store as
//     location_id → reload → the normal «تسجيل تحصيل» (collect-invoice) with the picked method preset → closing it → 'list' →
//     «اتحصّلت» → «اطبع الإيصال» (receipt-detail with the payment) → «بيع جديد»; «حصّل دلوقتي» when not collected;
//     «مبيعات المستلزمات وإرجاع» opens the sales list; back / ✕ close the screen;
//  3) the old server (no 'stores_admin' in context): a second store in one invoice is refused with a message;
//  4) super_admin: «مخازن البيع» → 'stores' → tick → «احفظ» → 'set_stores' → back to the sale; reception sees no «مخازن البيع».
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
const deq=(a,b,m)=>assert.deepEqual(JSON.parse(JSON.stringify(a)),b,m);// jsdom objects live in another realm
const wait=(ms=20)=>new Promise(r=>setTimeout(r,ms));
const entry=JSON.parse(fs.readFileSync('assets/index/reception-new-booking.js.json','utf8'));
assert.equal(entry.src,'assets/js/reception/reception-new-booking.js','the page loads the script (assets/index entry)');
assert.equal(entry.after,'reception-supply-sale.js','loads after «بيع مستلزمات»');
const wsSrc=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8');
assert.equal(wsSrc.split('data-rx-action="book">\'+bookLabel()+\'</button>').length-1,2,'both timeline headers use bookLabel()');
assert.match(wsSrc,/function bookLabel\(\)\{var N=window\.SSMPDNewBooking;return N&&N\.on&&N\.on\(data\)\?'حجز جديد':'حجز موعد';\}/);
assert.match(wsSrc,/window\.SSMPDReception=\{[^]*?ctx:function\(\)\{return workspace&&data\?context\(\):null;\}/,'SSMPDReception.ctx');
(async()=>{
 const LOCS=[{id:'L1',name:'فرعي مستلزمات تمريض'},{id:'L2',name:'رئيسي أدوية'}];
 const ITEMS=[{id:'g',name:'جوانتي لاتكس (زوج)',unit:'زوج',sale_price:10,stock:{L1:340}},{id:'s',name:'شاش معقم',unit:'قطعة',sale_price:5,stock:{L1:120,L2:4}},{id:'k',name:'كريم مهدئ',unit:'أنبوبة',sale_price:85,stock:{L2:2}}];
 const P1={id:'rp1',file_no:'10234',name:'سارة تجريبية',phone:'01000000004'};
 let server='new',due=0;
 const SALE={id:'S1',created_at:new Date().toISOString(),by:'منى — استقبال',patient_id:'rp1',file_no:'10234',patient:'سارة تجريبية',invoice_id:'INV9',invoice_no:1009,amount:105,due:105,location:'فرعي مستلزمات تمريض، رئيسي أدوية',note:'',
  lines:[{id:'LN1',item_id:'g',item:'جوانتي لاتكس (زوج)',quantity:2,sale_price:10,amount:20,location:'فرعي مستلزمات تمريض'},{id:'LN2',item_id:'k',item:'كريم مهدئ',quantity:1,sale_price:85,amount:85,location:'رئيسي أدوية'}]};
 const dom=new JSDOM('<main id="host"><section class="rx-tl"><button type="button" class="btn btn-primary rx-tl-book" data-rx-action="book">حجز جديد</button></section></main>',{url:'https://board.test/',runScripts:'outside-only',pretendToBeVisual:true});
 const w=dom.window,d=w.document,calls=[],errors=[],acts=[],toasts=[],books=[],made=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.alert=m=>errors.push('alert '+m);
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>[w.SSMPDAuth.currentAdmin.role]};w.SSMPDToast={show:(t,k)=>toasts.push([t,k])};
 w.SSMPDDb={client:{rpc:async(name,args)=>{calls.push([name,JSON.parse(JSON.stringify(args||{}))]);
   if(name!=='clinic_reception_supply_sale')return {data:null,error:{message:'unexpected '+name}};
   const a=args.p_action,p=args.p_payload||{},admin=['super_admin','general_manager'].includes(w.SSMPDAuth.currentAdmin.role);
   if(a==='context'){const c={patient:null,locations:LOCS,items:ITEMS};if(server==='new')c.stores_admin=admin;return {data:JSON.parse(JSON.stringify(c)),error:null};}
   if(a==='patients')return {data:/سار/.test(p.q)?[P1]:[],error:null};
   if(a==='sell')return {data:JSON.parse(JSON.stringify(SALE)),error:null};
   if(a==='list')return {data:[Object.assign(JSON.parse(JSON.stringify(SALE)),{due})],error:null};
   if(a==='stores'){if(!admin)return {data:null,error:{message:'تحديد مخازن البيع للإدارة بس'}};return {data:[{id:'L1',name:'فرعي مستلزمات تمريض',sellable:true},{id:'L2',name:'رئيسي أدوية',sellable:true},{id:'L3',name:'مخزن فندقة',sellable:false}],error:null};}
   if(a==='set_stores'){if(!admin)return {data:null,error:{message:'تحديد مخازن البيع للإدارة بس'}};return {data:[],error:null};}
   return {data:null,error:{message:'unexpected action '+a}};}},
  createPatientArchive:async(p)=>{made.push(['create',p]);return {id:'arch9',full_name:p.full_name,patient_code:'P-2026-000099'};},
  receptionCommand:async(ws,cmd,p,tok)=>{made.push(['attach',ws,cmd,p,!!tok]);return {id:'rp9'};}};
 /* the reception modal stand-in for «تسجيل تحصيل» / «الإيصال»: a real form with the same method select */
 w.SSMPDReceptionModules={panel:()=>'',act:(a,id,c)=>{acts.push([a,id,c&&c.workspace]);const m=d.createElement('div');m.className='rx-modal';
   m.innerHTML='<form><select name="method"><option value="cash">نقدي</option><option value="pos">فيزا</option><option value="instapay">إنستا باي</option><option value="bank">تحويل بنكي</option><option value="wallet">محفظة إلكترونية</option></select></form>';
   m.querySelector('select').addEventListener('change',e=>acts.push(['method',e.target.value]));d.body.appendChild(m);return true;}};
 let loads=0;const data={workspace:{mode:'live'},invoices:[],allocations:[]};
 /* the reception modal stand-in (title, body, a hidden submit, «إلغاء», status) for «مبيعات المستلزمات وإرجاع» */
 const modal=(title,body)=>{const m=d.createElement('div');m.className='rx-modal';m.innerHTML='<form><h2 id="rx-title"></h2><div data-b></div><p data-rx-status></p><button type="submit">حفظ</button><button type="button" data-rx-cancel>إلغاء</button></form>';
  m.querySelector('#rx-title').textContent=title;m.querySelector('[data-b]').innerHTML=body;m.querySelector('[data-rx-cancel]').onclick=()=>m.remove();d.body.appendChild(m);return m;};
 const ctx=()=>({workspace:'ws-live',data,modal,load:()=>{loads++;data.invoices=[{id:'INV9',due:105}];return Promise.resolve();},book:()=>books.push('ctx.book')});
 w.SSMPDReception={ctx};
 for(const f of ['reception-supply-sale','reception-new-booking'])w.eval(fs.readFileSync('assets/js/reception/'+f+'.js','utf8'));
 /* the workspace's own delegate (bubble phase) = the booking window */
 d.addEventListener('click',e=>{if(e.target.closest('[data-rx-action="book"]'))books.push('book');});
 const B=()=>d.querySelector('.rx-tl-book'),CH=()=>d.querySelector('[data-nb-chooser]'),S=()=>d.querySelector('[data-nb-sale]'),SQ=s=>S().querySelector(s);
 const until=async(f,what)=>{for(let i=0;i<400;i++){const v=f();if(v)return v;await wait(10);}throw new Error('timed out waiting for '+what);};
 const rpcs=a=>calls.filter(c=>c[1].p_action===a);
 const type=async(el,v,ms=20)=>{el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));await wait(ms);};

 // 1) the chooser
 assert.equal(w.SSMPDNewBooking.on(data),true,'reception + live → «حجز جديد»');
 assert.equal(w.SSMPDNewBooking.on({workspace:{mode:'trial'}}),false,'trial keeps «حجز موعد»');
 B().click();await wait();assert(CH(),'chooser opens');deq(books,[],'the booking window does not open behind it');
 assert.equal(CH().querySelector('h2').textContent,'حجز جديد');
 deq([...CH().querySelectorAll('[data-nb-pick] b')].map(x=>x.textContent),['حجز موعد','بيع مستلزمات']);
 CH().querySelector('[data-nb-close]').click();await wait();assert.equal(CH(),null,'✕ closes the chooser');
 B().click();await wait();CH().dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));await wait();assert.equal(CH(),null,'Esc closes');
 B().click();await wait();CH().querySelector('[data-nb-pick="book"]').click();await wait();
 assert.equal(CH(),null);deq(books,['book'],'«حجز موعد» = the same booking window, once');
 B().click();await wait();assert(CH(),'the chooser again next time');CH().querySelector('[data-nb-close]').click();await wait();
 w.SSMPDAuth.currentAdmin={id:'n1',role:'nursing'};B().click();await wait();assert.equal(CH(),null);deq(books,['book','book'],'nursing goes straight to booking');
 data.workspace.mode='trial';w.SSMPDAuth.currentAdmin={id:'u1',role:'reception'};B().click();await wait();assert.equal(CH(),null);deq(books,['book','book','book'],'trial goes straight to booking');
 data.workspace.mode='live';

 // 2) «بيع مستلزمات»
 B().click();await wait();CH().querySelector('[data-nb-pick="sale"]').click();
 await until(()=>S()&&SQ('[data-nb-q]'),'sale screen');assert.equal(CH(),null);
 deq(rpcs('context').pop()[1],{p_workspace:'ws-live',p_action:'context',p_payload:{}});
 assert.match(SQ('#nb-s-t').textContent,/بيع مستلزمات/);
 assert.equal(SQ('[data-nb-stores]'),null,'reception sees no «مخازن البيع»');
 assert.doesNotMatch(S().textContent,/الطبيب|الدكتور|الميعاد/,'no doctor, no appointment');
 // back = the chooser
 SQ('[data-nb-back]').click();await wait();assert.equal(S(),null);assert(CH(),'back returns to the chooser');
 CH().querySelector('[data-nb-pick="sale"]').click();await until(()=>S()&&SQ('[data-nb-q]'),'sale again');
 // buyer: search, pick, change
 await type(SQ('[data-nb-q]'),'سارة',320);await until(()=>SQ('[data-nb-who="rp1"]'),'buyer hit');
 deq(rpcs('patients').pop()[1].p_payload,{q:'سارة'});
 SQ('[data-nb-who="rp1"]').click();await wait();assert.match(SQ('[data-nb-buyer]').textContent,/سارة تجريبية[\s\S]*10234/);
 SQ('[data-nb-change]').click();await wait();assert(SQ('[data-nb-q]'),'«تغيير» brings the search back');
 // quick file
 assert.equal(SQ('[data-nb-quick-open]').textContent.trim(),'إنشاء ملف سريع بالاسم والتليفون');assert(SQ('[data-nb-quick-open]').parentNode.textContent.includes('عميل بدون ملف؟'));assert(S().textContent.includes('ابحث عن الصنف واضغط + للإضافة.'),'owner wording 2026-12-12');
 SQ('[data-nb-quick-open]').click();await wait();assert(SQ('[data-nb-quick]'));
 SQ('[data-nb-qcancel]').click();await wait();assert(SQ('[data-nb-q]'),'«رجوع للبحث»');
 SQ('[data-nb-quick-open]').click();await wait();
 SQ('[data-nb-qname]').value='أحمد';SQ('[data-nb-qphone]').value='01012345678';SQ('[data-nb-qage]').value='34';SQ('[data-nb-qsave]').click();await wait();
 assert.match(SQ('[data-nb-err]').textContent,/من كلمتين/);
 SQ('[data-nb-qname]').value='أحمد تجريبي';SQ('[data-nb-qphone]').value='12';SQ('[data-nb-qsave]').click();await wait();
 assert.match(SQ('[data-nb-err]').textContent,/رقم تليفون صحيح/);
 SQ('[data-nb-qphone]').value='01012345678';SQ('[data-nb-qage]').value='';SQ('[data-nb-qsave]').click();await wait();
 assert.match(SQ('[data-nb-err]').textContent,/سن المشتري/);assert.equal(made.length,0,'nothing made before the name, phone and age are right');
 SQ('[data-nb-qage]').value='٣٤';SQ('[data-nb-qsave]').click();
 await until(()=>SQ('[data-nb-buyer]'),'quick file buyer');
 deq(made,[['create',{full_name:'أحمد تجريبي',phone:'01012345678',age:34}],['attach','ws-live','patient_attach',{patient_id:'arch9',phone:'01012345678'},true]]);
 assert.match(SQ('[data-nb-buyer]').textContent,/أحمد تجريبي[\s\S]*P-2026-000099/);
 // items across every sale store
 await type(SQ('[data-nb-iq]'),'شاش');
 deq([...S().querySelectorAll('[data-nb-items] [data-nb-add]')].map(b=>b.dataset.nbLoc),['L1','L2'],'the item from each store with stock');
 assert.match(SQ('[data-nb-add="s"][data-nb-loc="L2"]').textContent,/رئيسي أدوية[\s\S]*4[\s\S]*5/);
 await type(SQ('[data-nb-iq]'),'جونتى');assert.equal(S().querySelectorAll('[data-nb-items] [data-nb-add]').length,0,'unknown text: nothing');
 await type(SQ('[data-nb-iq]'),'جوانتي');SQ('[data-nb-add="g"][data-nb-loc="L1"]').click();await wait();
 assert.equal(SQ('[data-nb-iq]').value,'','search clears after adding');
 SQ('[data-nb-line="0"] [data-nb-inc]').click();await wait();assert.equal(SQ('[data-nb-line="0"] [data-nb-n]').value,'2');
 await type(SQ('[data-nb-iq]'),'كريم');SQ('[data-nb-add="k"][data-nb-loc="L2"]').click();await wait();
 await type(SQ('[data-nb-iq]'),'شاش');SQ('[data-nb-add="s"][data-nb-loc="L1"]').click();await wait();
 assert.equal(S().querySelectorAll('[data-nb-line]').length,3);
 SQ('[data-nb-line="2"] [data-nb-drop]').click();await wait();assert.equal(S().querySelectorAll('[data-nb-line]').length,2,'✕ removes the line');
 SQ('[data-nb-line="1"] [data-nb-inc]').click();await wait();SQ('[data-nb-line="1"] [data-nb-inc]').click();await wait();
 assert.match(SQ('[data-nb-line="1"]').textContent,/المتاح 2 بس/,'over the stock is flagged');
 SQ('[data-nb-line="1"] [data-nb-dec]').click();await wait();SQ('[data-nb-line="1"] [data-nb-dec]').click();await wait();
 assert.equal(SQ('[data-nb-line="1"] [data-nb-n]').value,'1');
 assert.match(SQ('[data-nb-total]').textContent,/105/);assert.match(SQ('[data-nb-sell]').textContent,/بيع وتحصيل 105/);
 // payment chips
 assert.equal(SQ('[data-nb-method="cash"]').getAttribute('aria-pressed'),'true');
 SQ('[data-nb-method="pos"]').click();await wait();
 assert.equal(SQ('[data-nb-method="pos"]').getAttribute('aria-pressed'),'true');assert.equal(SQ('[data-nb-method="cash"]').getAttribute('aria-pressed'),'false');
 // guards
 SQ('[data-nb-sell]').click();await wait();assert.match(SQ('[data-nb-err]').textContent,/المشتري وافق على السعر/);assert.equal(rpcs('sell').length,0);
 SQ('[data-nb-ok]').checked=true;SQ('[data-nb-ok]').dispatchEvent(new w.Event('change',{bubbles:true}));
 SQ('[data-nb-sell]').click();
 const sell=await until(()=>rpcs('sell')[0],'sell');
 const pl=sell[1].p_payload;assert.equal(sell[1].p_workspace,'ws-live');assert(pl.token,'token');
 deq({patient_id:pl.patient_id,patient_confirmed:pl.patient_confirmed,location_id:pl.location_id,lines:pl.lines},{patient_id:'rp9',patient_confirmed:true,location_id:'L1',
  lines:[{item_id:'g',location_id:'L1',quantity:'2',sale_price:'10'},{item_id:'k',location_id:'L2',quantity:'1',sale_price:'85'}]},'one invoice, every line with its own store');
 // → the normal «تسجيل تحصيل» with the method picked here
 await until(()=>acts.find(a=>a[0]==='collect-invoice'),'collect');
 assert.equal(loads,1,'reload first so the new invoice is in the data');
 deq(acts.find(a=>a[0]==='collect-invoice'),['collect-invoice','INV9','ws-live']);
 assert.equal(d.querySelector('.rx-modal select').value,'pos');deq(acts.find(a=>a[0]==='method'),['method','pos'],'the method is preset');
 assert.equal(S().hidden,true,'the sale screen steps aside for the collect window');
 // collected → closed → list → «اتحصّلت» + «اطبع الإيصال»
 due=0;data.allocations=[{invoice_id:'INV9',payment_id:'PAY1'}];d.querySelector('.rx-modal').remove();
 await until(()=>!S().hidden&&SQ('[data-nb-done]')&&SQ('[data-nb-paid]')&&/اتحصّلت/.test(SQ('[data-nb-paid]').textContent),'collected');
 deq(rpcs('list').pop()[1].p_payload,{patient_id:'rp1'});
 assert.match(SQ('[data-nb-done]').textContent,/1009[\s\S]*جوانتي[\s\S]*فرعي مستلزمات تمريض[\s\S]*كريم[\s\S]*رئيسي أدوية/);
 SQ('[data-nb-receipt]').click();await wait();deq(acts.filter(a=>a[0]==='receipt-detail').pop(),['receipt-detail','PAY1','ws-live']);
 d.querySelector('.rx-modal').remove();await until(()=>!S().hidden,'back from the receipt');
 // «بيع جديد»
 SQ('[data-nb-again]').click();await until(()=>SQ('[data-nb-q]'),'a new sale');assert.equal(S().querySelectorAll('[data-nb-line]').length,0);
 // not collected → «حصّل دلوقتي»
 await type(SQ('[data-nb-q]'),'سارة',320);await until(()=>SQ('[data-nb-who="rp1"]'),'buyer');SQ('[data-nb-who="rp1"]').click();await wait();
 await type(SQ('[data-nb-iq]'),'جوانتي');SQ('[data-nb-add="g"][data-nb-loc="L1"]').click();await wait();
 SQ('[data-nb-ok]').checked=true;SQ('[data-nb-ok]').dispatchEvent(new w.Event('change',{bubbles:true}));
 due=105;const n0=acts.filter(a=>a[0]==='collect-invoice').length;SQ('[data-nb-sell]').click();
 await until(()=>acts.filter(a=>a[0]==='collect-invoice').length>n0,'collect 2');assert.equal(d.querySelector('.rx-modal select').value,'cash');
 d.querySelector('.rx-modal').remove();await until(()=>!S().hidden&&SQ('[data-nb-collect]'),'«حصّل دلوقتي»');
 assert.match(SQ('[data-nb-paid]').textContent,/لسه/);
 SQ('[data-nb-collect]').click();await until(()=>acts.filter(a=>a[0]==='collect-invoice').length>n0+1,'collect again');d.querySelector('.rx-modal').remove();
 await until(()=>!S().hidden,'back');
 SQ('[data-nb-close]').click();await wait();assert.equal(S(),null,'✕ closes the screen');

 // «مبيعات المستلزمات وإرجاع»
 B().click();await wait();CH().querySelector('[data-nb-pick="sale"]').click();await until(()=>S()&&SQ('[data-nb-history]'),'history');
 const l0=rpcs('list').length;SQ('[data-nb-history]').click();await until(()=>d.querySelector('.rx-modal')&&rpcs('list').length>l0,'sales list');
 assert.equal(S().hidden,true,'the sale screen steps aside for the sales list');deq(rpcs('list').pop()[1].p_payload,{},'no buyer yet: today');
 d.querySelector('.rx-modal [data-rx-cancel]').click();await until(()=>!S().hidden,'back from the sales list');
 S().dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));await wait();assert.equal(S(),null,'Esc closes the screen');
 d.querySelectorAll('.rx-modal').forEach(m=>m.remove());

 // 3) the old server: one store per invoice
 server='old';B().click();await wait();CH().querySelector('[data-nb-pick="sale"]').click();await until(()=>S()&&SQ('[data-nb-iq]'),'old server');
 await type(SQ('[data-nb-iq]'),'جوانتي');SQ('[data-nb-add="g"][data-nb-loc="L1"]').click();await wait();
 await type(SQ('[data-nb-iq]'),'كريم');SQ('[data-nb-add="k"][data-nb-loc="L2"]').click();await wait();
 assert.equal(S().querySelectorAll('[data-nb-line]').length,1);assert.match(SQ('[data-nb-err]').textContent,/أكتر من مخزن/);
 SQ('[data-nb-close]').click();await wait();server='new';

 // 4) super_admin: «مخازن البيع»
 w.SSMPDAuth.currentAdmin={id:'a1',role:'super_admin'};
 B().click();await wait();CH().querySelector('[data-nb-pick="sale"]').click();await until(()=>S()&&SQ('[data-nb-stores]'),'stores button');
 SQ('[data-nb-stores]').click();await until(()=>SQ('[data-nb-store="L3"]'),'stores list');
 assert.equal(SQ('[data-nb-store="L1"]').checked,true);assert.equal(SQ('[data-nb-store="L3"]').checked,false);
 SQ('[data-nb-back]').click();await wait();assert(SQ('[data-nb-iq]'),'back from the stores to the sale');
 SQ('[data-nb-stores]').click();await until(()=>SQ('[data-nb-store="L3"]'),'stores again');
 SQ('[data-nb-store="L2"]').checked=false;SQ('[data-nb-store="L3"]').checked=true;SQ('[data-nb-stores-save]').click();
 const set=await until(()=>rpcs('set_stores')[0],'set_stores');
 deq(set[1],{p_workspace:'ws-live',p_action:'set_stores',p_payload:{location_ids:['L1','L3']}});
 await until(()=>SQ('[data-nb-iq]'),'back to the sale after saving');assert.match(toasts.pop()[0],/اتحفظت مخازن البيع/);
 SQ('[data-nb-close]').click();await wait();assert.equal(S(),null);
 assert.equal(rpcs('stores').length,2);
 // reception cannot reach them (the server refuses too: tests/reception-sale-stores-sql.cjs)
 w.SSMPDAuth.currentAdmin={id:'u1',role:'reception'};

 deq(errors,[]);
 console.log('PASS «حجز جديد» (reception, live): chooser ✕ / Esc / «حجز موعد» (same booking window) / «بيع مستلزمات»; nursing + trial go straight to booking; sale: back / ✕ / Esc; buyer search + «تغيير» + «ملف سريع» (createPatientArchive + patient_attach); item search across stores, + / − / ✕, stock flag; payment chips; price OK required; «بيع وتحصيل» (sell, per-line store) → collect-invoice with the method → «اتحصّلت» → «اطبع الإيصال» (receipt-detail) → «بيع جديد»; «حصّل دلوقتي»; «مبيعات المستلزمات وإرجاع»; old server one store; super_admin «مخازن البيع» (stores / set_stores)');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
