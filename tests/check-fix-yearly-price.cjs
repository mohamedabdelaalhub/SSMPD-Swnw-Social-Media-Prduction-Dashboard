// ci:fast
// The full check: the yearly price change shows the price the server will save (a laser pulse and a price under 1 pound to the piastre, the rest to the picked unit).
const fs=require('fs'),path=require('path'),vm=require('vm'),assert=require('node:assert/strict'),rd=f=>fs.readFileSync(path.join(__dirname,'..',f),'utf8');
const src=rd('assets/js/contracts/contract-price-workspace.js'),from=src.indexOf('function fine(i)'),to=src.indexOf('function annual(l)');assert.ok(from>0&&to>from);
const after=vm.runInNewContext('(function(data){'+src.slice(from,to)+'return after;})')({pulse_services:['p']}),p=(id,v)=>({service_id:id,fixed_price:v});
assert.equal(after(p('p',1.5),0.1,1),1.65);assert.equal(after(p('p',1.5),0.1,5),1.65);assert.equal(after(p('a',0.75),0.1,1),0.83);
assert.equal(after(p('a',333),0.1,1),366);assert.equal(after(p('a',333),0.1,5),365);assert.equal(after(p('a',275),0.1,1),303,'half goes up like the server');assert.equal(after(p('a',333),0.1,0.01),366.3);
console.log('PASS yearly prices: pulse 1.50 +10% = 1.65, 333 = 366.');
