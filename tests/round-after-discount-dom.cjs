// ci:fast
// Before saving, the screens show the unit price after the discount as the server will save it (20261223110000); a saved line shows the granted percent.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM(`<!doctype html><body><form id="f"><select name="service_id"><option value="s">s</option><option value="p">p</option></select><input name="quantity" value="1"><footer></footer></form></body>`,{runScripts:'outside-only'}),w=dom.window,d=w.document;
w.SSMPDDb={client:{rpc:async n=>({data:n==='clinic_reception_quantity_caps'?{pulse_codes:['T-P'],pulse_max:9999,max:99}:null})}};
for(const f of ['reception-qty-cap','reception-look','reception-booking-discount'])w.eval(fs.readFileSync('assets/js/reception/'+f+'.js','utf8'));
(async()=>{
 const A=w.SSMPDQtyCap.afterDiscount;assert.equal(A('w','T-S',188,30),null,'codes not loaded: the caller shows the exact amount');await w.SSMPDQtyCap.load('w');
 for(const [c,p,k,x] of [['T-S',188,30,132],['T-S',350,15,298],['T-S',63,30,44],['T-S',30.5,10,27.5],['T-S',1.2,30,0.84],['T-S',60,0.5,60],['T-S',200,100,0],['T-S',200,0,200],['T-P',1.35,30,0.945],['T-P',0.5,30,0.35]])assert.equal(A('w',c,p,k),x,`${c} ${p}-${k}%`);
 // the discount box: price 188 at 30% → 132, × 3 → 396; 999 pulses stay exact
 const f=d.getElementById('f'),fire=(e,t)=>e.dispatchEvent(new w.Event(t,{bubbles:true}));
 w.SSMPDReceptionBookingDiscount.enhance(f,{workspace:'w',data:{services:[{id:'s',code:'T-S',name:'s',price:188},{id:'p',code:'T-P',name:'p',price:0.5}],patients:[],orders:[]}});
 const on=f.querySelector('[data-rbd-on]');on.checked=true;fire(on,'change');const kind=f.querySelector('input[name="discount_kind"][value="special"]');kind.checked=true;fire(kind,'change');
 const pct=f.elements.discount_percent,sum=()=>f.querySelector('[data-rbd-sum]').querySelector('b').textContent.replace(/,/g,'');pct.value='30';fire(pct,'input');await new Promise(r=>setTimeout(r,20));
 assert.match(sum(),/^132(\.00)? /);f.elements.quantity.value='3';fire(f.elements.quantity,'input');assert.match(sum(),/^396(\.00)? /);
 f.elements.service_id.value='p';fire(f.elements.service_id,'change');f.elements.quantity.value='999';fire(f.elements.quantity,'input');assert.match(sum(),/^349\.65 /);
 // a saved line: effective percent for the money, granted percent on the label
 const L=w.SSMPDReceptionLook,o={price:188,quantity:3,discount:100*(1-132/188),discount_granted:30};assert.equal(L.orderNet(o),396);assert.equal(L.orderPct(o),30);assert.equal(L.orderPct({price:188,quantity:1,discount:30}),30);
 console.log('PASS round after discount on screen');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
