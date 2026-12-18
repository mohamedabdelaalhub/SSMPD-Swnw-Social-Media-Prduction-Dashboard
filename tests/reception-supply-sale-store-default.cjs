// ci:fast
// Staff request #6: «بيع مستلزمات» opened on the FIRST store in the list even when it is empty (e.g. «رئيسي مستلزمات»), so every item
// of the store that has stock read «مش موجود في المخزن ده» — looked like the other store was zeroed after a sale.
// Now: the window opens on the store that has the most items in stock, and an item missing from the chosen store says where it is.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict');
const wait=(ms=20)=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 const dom=new JSDOM('<body></body>',{url:'https://board.test/',runScripts:'outside-only'}),w=dom.window,d=w.document,errors=[];
 w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>false};w.SSMPDToast={show:()=>{}};
 const CTX={patient:{id:'rp1',name:'مريض تجريبي',file_no:'1'},locations:[{id:'L0',name:'رئيسي مستلزمات'},{id:'L1',name:'فرعي مستلزمات تمريض'},{id:'L2',name:'رئيسي أدوية'}],
  items:[{id:'v',name:'جهاز وريد',unit:'قطعة',sale_price:10,stock:{L1:65}},{id:'s',name:'سرنجة 5 سم',unit:'قطعة',sale_price:2,stock:{L1:40}},{id:'k',name:'أمبول',unit:'أمبول',sale_price:30,stock:{L2:32}}]};
 w.SSMPDDb={client:{rpc:async(n,a)=>({data:JSON.parse(JSON.stringify(CTX)),error:null})}};
 w.SSMPDReceptionModules={sections:()=>[],panel:()=>''};
 w.eval(fs.readFileSync('assets/js/reception/reception-supply-sale.js','utf8'));
 const c={workspace:'ws',data:{workspace:{mode:'live'}},modal:(t,body)=>{const m=d.createElement('div');m.innerHTML='<div data-rx-status></div><button type="submit"></button><button data-rx-cancel></button>'+body;d.body.appendChild(m);return m;}};
 w.SSMPDSupplySale.open(c,{});await wait(60);
 const sel=d.querySelector('[data-ss-loc]');
 assert.equal(sel.value,'L1','opens on the store with the most items in stock, not the empty first one');
 const optTxt=[...d.querySelectorAll('[data-ss-item] option')].map(o=>o.textContent+'|'+o.disabled);
 assert(optTxt.some(t=>/جهاز وريد/.test(t)&&/false$/.test(t)),'an item in this store is selectable');
 const med=optTxt.find(t=>/أمبول/.test(t));assert.match(med,/رئيسي أدوية/);assert.match(med,/غيّر المخزن/);
 sel.value='L2';sel.dispatchEvent(new w.Event('change'));
 assert(/أمبول/.test([...d.querySelectorAll('[data-ss-item] option')].find(o=>/أمبول/.test(o.textContent)).textContent)&&![...d.querySelectorAll('[data-ss-item] option')].find(o=>/أمبول/.test(o.textContent)).disabled,'switching to the medicines store enables its items');
 assert.deepEqual(errors,[]);console.log('PASS supply sale: defaults to the store that has stock; items missing here name the store that has them.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
