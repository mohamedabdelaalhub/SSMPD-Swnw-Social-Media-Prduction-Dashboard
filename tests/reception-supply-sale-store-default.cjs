// ci:fast
// Staff request #6: «بيع مستلزمات» opened on the FIRST store in the list even when it is empty (e.g. «رئيسي مستلزمات»), so every item
// of the store that has stock read «مش موجود في المخزن ده» — looked like the other store was zeroed after a sale.
// Now (main chat 10): opens on the last store used / the one with stock, picking an item from another store moves the store (or explains).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict');
const wait=(ms=20)=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 const dom=new JSDOM('<body></body>',{url:'https://board.test/',runScripts:'outside-only'}),w=dom.window,d=w.document,errors=[];
 w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>false};w.SSMPDToast={show:()=>{}};
 const CTX={patient:{id:'rp1',name:'مريض تجريبي',file_no:'1'},locations:[{id:'L0',name:'رئيسي مستلزمات'},{id:'L1',name:'فرعي مستلزمات تمريض'},{id:'L2',name:'رئيسي أدوية'}],
  items:[{id:'v',name:'جهاز وريد',unit:'قطعة',sale_price:10,stock:{L1:65}},{id:'s',name:'سرنجة 5 سم',unit:'قطعة',sale_price:2,stock:{L1:40}},{id:'k',name:'أمبول',unit:'أمبول',sale_price:30,stock:{L2:32}},{id:'z',name:'صنف بدون رصيد',unit:'قطعة',sale_price:1,stock:{}}]};
 w.SSMPDDb={client:{rpc:async(n,a)=>({data:JSON.parse(JSON.stringify(CTX)),error:null})}};
 w.SSMPDReceptionModules={sections:()=>[],panel:()=>''};
 w.eval(fs.readFileSync('assets/js/reception/reception-supply-sale.js','utf8'));
 const c={workspace:'ws',data:{workspace:{mode:'live'}},modal:(t,body)=>{const m=d.createElement('div');m.innerHTML='<div data-rx-status></div><button type="submit"></button><button data-rx-cancel></button>'+body;d.body.appendChild(m);return m;}};
 const open=async()=>{w.SSMPDSupplySale.open(c,{});await wait(60);};
 
 const pick=(row,id)=>{const s=d.querySelectorAll('[data-ss-item]')[row];s.value=id;s.dispatchEvent(new w.Event('change'));};
 const close=()=>{d.body.innerHTML='';};
 // 1) default is never the empty first store
 await open();let sel=d.querySelector('[data-ss-loc]');assert.notEqual(sel.value,'L0','never the empty store');assert.equal(sel.value,'L1','store with most items in stock');
 // an item in another store is NOT disabled, and says where it is
 const med=[...d.querySelectorAll('[data-ss-item] option')].find(o=>/أمبول/.test(o.textContent));assert(!med.disabled,'item that exists elsewhere stays selectable');assert.match(med.textContent,/رئيسي أدوية/);
 const none=[...d.querySelectorAll('[data-ss-item] option')].find(o=>/بدون رصيد/.test(o.textContent));assert(none.disabled&&/غير متوفر في أي مخزن/.test(none.textContent),'no stock anywhere → disabled');
 // 2) empty basket + a medicine picked while on the supplies store → the store switches, with a formal line
 pick(0,'k');assert.equal(d.querySelector('[data-ss-loc]').value,'L2');assert.match(d.querySelector('[data-ss-hint]').textContent,/تم تغيير المخزن إلى «رئيسي أدوية» لأن الصنف موجود فيه/);
 // 3) mixed basket: supplies line, then a medicine → the store stays, the hint says separate sale
 close();await open();d.querySelector('[data-ss-loc]').value='L1';d.querySelector('[data-ss-loc]').dispatchEvent(new w.Event('change'));pick(0,'v');
 d.querySelector('[data-ss-add]').click();pick(1,'k');assert.equal(d.querySelector('[data-ss-loc]').value,'L1','mixed basket keeps the store');assert.match(d.querySelector('[data-ss-hint]').textContent,/رئيسي أدوية.*عملية منفصلة/);
 // 4) the last store sold from is remembered (and ignored when it has no stock)
 w.localStorage.setItem('ssmpd_supply_sale_loc_ws','L2');close();await open();assert.equal(d.querySelector('[data-ss-loc]').value,'L2','last store used on this device');
 w.localStorage.setItem('ssmpd_supply_sale_loc_ws','L0');close();await open();assert.equal(d.querySelector('[data-ss-loc]').value,'L1','an empty remembered store is ignored');
 assert.deepEqual(errors,[]);console.log('PASS supply sale: no empty default, items elsewhere auto-switch the store (or explain), no-stock items disabled, last store remembered.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
