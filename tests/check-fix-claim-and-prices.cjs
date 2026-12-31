// ci:fast
// The full check, two repairs on paper and screen: an insurer claim keeps the approval number apart from the card number, and the yearly price change
// shows the price the server will save (a laser pulse and a price under 1 pound to the piastre, the rest to the picked unit).
const fs=require('fs'),path=require('path'),vm=require('vm'),assert=require('node:assert/strict'),rd=f=>fs.readFileSync(path.join(__dirname,'..',f),'utf8');
const w={location:{href:'https://example.test/'}},ctx={window:w,URL,Intl};vm.createContext(ctx);
for(const f of ['assets/js/money-format.js','assets/js/swnw-print.js','assets/js/finance/entity-claims-print.js'])vm.runInContext(rd(f),ctx,{filename:f});
const D=w.SSMPDEntityDocuments,q=(n,x)=>({invoice_id:'i'+n,reference:'RX-'+n,patient_name:'مستفيد تجربة',member_reference:null,entity_name:'جهة تجربة',service_category:'قسم',service_name:'خدمة',service_date:'2026-12-01',total:500,patient_total:100,entity_total:400,claimed_amount:400,lines:[{kind:'service',name:'خدمة',quantity:1,gross:500,discount:0,net:500,patient:100,entity:400}],...x});
const b=lines=>({reference:'CLM-1',entity_name:'جهة تجربة',period_from:'2026-12-01',period_to:'2026-12-31',status:'submitted',lines});
const two=b([q(1,{authorization_ref:'L-1'}),q(2,{authorization_ref:'L-2',member_reference:'CARD-9'})]),rows=D.claimRows(two),html=D.html('batch',two);
assert.deepEqual([rows[0][2],rows[0][3],rows[1][2],rows[1][3]],['—','L-1','CARD-9','L-2'],'card and approval each in its own column');
const st=html.slice(html.indexOf('بيان المطالبة التفصيلي')),t=st.slice(st.indexOf('<table'),st.indexOf('</table>'));
assert.equal((t.match(/<th>/g)||[]).length,rows[0].length,'a heading over every column');assert.ok(t.includes('<th>رقم البطاقة التعريفية</th><th>رقم الموافقة</th>'));
const x=D.sheets('batch',two)[0].rows;assert.equal(x[0].length,x[1].length);assert.equal(x[1][x[0].indexOf('رقم الموافقة')],'L-1');assert.equal(x[1][x[0].indexOf('داخل المطالبة')],400);
const old=b([q(1,{member_reference:'CARD-1'})]);assert.ok(!D.html('batch',old).includes('رقم الموافقة'),'a claim with no approval number looks as before');assert.equal(D.claimRows(old)[0].length,11);assert.ok(!D.sheets('batch',old)[0].rows[0].includes('رقم الموافقة'));

const src=rd('assets/js/contracts/contract-price-workspace.js'),from=src.indexOf('function fine(i)'),to=src.indexOf('function annual(l)');assert.ok(from>0&&to>from);
const after=vm.runInNewContext('(function(data){'+src.slice(from,to)+'return after;})')({pulse_services:['p']}),p=(id,v)=>({service_id:id,fixed_price:v});
assert.equal(after(p('p',1.5),0.1,1),1.65);assert.equal(after(p('p',1.5),0.1,5),1.65);assert.equal(after(p('a',0.75),0.1,1),0.83);
assert.equal(after(p('a',333),0.1,1),366);assert.equal(after(p('a',333),0.1,5),365);assert.equal(after(p('a',275),0.1,1),303,'half goes up like the server');assert.equal(after(p('a',333),0.1,0.01),366.3);
console.log('PASS claim and yearly prices: approval number apart from the card on paper and Excel, old look with no approval; pulse 1.50 +10% = 1.65, 333 = 366.');
