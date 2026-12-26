// ci:fast
// Screens ask for the exact total, like the invoice (20261223100000, owner 2026-12-23): 335 pulses x 0.50 = 167.50, never 168 or 335.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM(`<!doctype html><body><form id="f"><select name="patient_id"><option value="p1">a</option></select><select name="package_id"><option value=""></option></select>
 <div class="rx-card"><div class="rx-combo-field"><label>x</label></div><select name="service_id"><option value="">-</option><option value="pulse">pulse</option></select></div></form></body>`,{runScripts:'outside-only'}),w=dom.window,d=w.document;
w.SSMPDQtyCap={max:()=>9999};w.SSMPDDb={client:{rpc:async()=>({data:[]})}};
for(const f of ['reception-look','reception-got-money','reception-booking-plus'])w.eval(fs.readFileSync('assets/js/reception/'+f+'.js','utf8'));
const o=(q,p,x)=>Object.assign({visit_id:'v',status:'ordered',price:p,quantity:q,discount:0},x),net=w.SSMPDReceptionLook.orderNet;
for(const [q,t] of [[335,167.5],[150,75],[999,499.5]])assert.equal(net(o(q,0.5)),t);
assert.equal(net(o(1,350,{discount:15})),297.5,'15% off 350 = 297.50 like the invoice');assert.equal(net(o(2,300)),600);
assert.equal(net(o(335,0.45,{entitlement_id:'e'})),150.75,'a package line keeps its value');
const owes=w.SSMPDGotMoney.owes({data:{visits:[{id:'v',patient_id:'p1'}],patients:[{id:'p1',credit:0}],invoices:[],orders:[o(335,0.5),o(151,0.5)]}},'v');
assert.deepEqual([owes.known,owes.total],[false,0],'the amount to collect is the server\'s (patient-pays-now-sql.cjs), never worked out here');
const f=d.getElementById('f'),fire=(e,t)=>e.dispatchEvent(new w.Event(t,{bubbles:true}));
w.SSMPDReceptionBookingPlus.enhance(f,{data:{services:[{id:'pulse',code:'T-P1',price:0.5}]},workspace:'w',mode:'live'});
f.elements.service_id.value='pulse';fire(f.elements.service_id,'change');f.elements.quantity.value='335';fire(f.elements.quantity,'change');
assert.match(d.querySelector('.rbp-total').textContent,/335 × 0\.50? .*الإجمالي 167\.50? /);
console.log('PASS pulse line totals on screen');process.exit(0);
