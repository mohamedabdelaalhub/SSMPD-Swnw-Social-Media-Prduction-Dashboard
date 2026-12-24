// ci:fast
// «تنبيه الباكج في الحجز» — the two rules of assets/js/reception/reception-package-hint.js, without a page (the real booking window,
// with the hook in assets/js/reception/reception-workspace.js and the step-3 placement in assets/js/reception/reception-booking-wizard.js,
// is clicked in tests/booking-package-hint-ui.cjs).
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),vm=require('vm');
const ROOT=path.resolve(__dirname,'..'),read=f=>fs.readFileSync(path.join(ROOT,f),'utf8');
const win={document:{}};vm.runInNewContext(read('assets/js/reception/reception-package-hint.js'),{window:win,Intl,Date,Number,String,isFinite});
const H=win.SSMPDPackageHint;assert.equal(typeof H.enhance,'function');assert.equal(typeof H.prefillSale,'function');
const svc={id:'s1',code:'0001321',name:'جلسة ليزر كانديلا 5000 نبضة',price:3000},today='2026-12-12';
const line=(visit_no,used,quantity,code)=>({visit_no,used,quantity,snapshot:{code:code||svc.code}});
// 1) the patient's own package: active, not expired, same code (owner 110), a session left
{const data={packages:[
  {id:'p-done',patient_id:'A',name:'خلصان',status:'active',lines:[line(1,1,1)]},
  {id:'p-exp',patient_id:'A',name:'منتهي',status:'active',expires_on:'2026-12-01',lines:[line(1,0,1)]},
  {id:'p-other',patient_id:'A',name:'خدمة تانية',status:'active',lines:[line(1,0,1,'X9')]},
  {id:'p-closed',patient_id:'A',name:'ملغي',status:'cancelled',lines:[line(1,0,1)]},
  {id:'p-b',patient_id:'B',name:'مريض تاني',status:'active',lines:[line(1,0,1)]},
  {id:'p-ok',patient_id:'A',name:'باكج ليزر كانديلا — 5000 نبضة',status:'active',expires_on:'2027-03-01',lines:[line(1,1,1),line(2,0,1),line(3,0,1)]}]};
 const own=H._ownPackages(data,'A',svc,today);assert.equal(own.length,1,'only the usable package');assert.equal(own[0].pkg.id,'p-ok');assert.equal(own[0].left,2);assert.equal(own[0].visit,2,'first open visit');
 assert.equal(H._ownPackages(data,'C',svc,today).length,0,'no package → nothing');}
// 2) a cheaper package to sell: sellable today, this service only, cheaper per session
{const tpl=(id,price,lines,x)=>Object.assign({id,name:id,price,lines},x||{});
 const data={templates:[
  tpl('mixed',1000,[{visit_no:1,service_id:'s1',quantity:1},{visit_no:2,service_id:'s2',quantity:1}]),
  tpl('dearer',7000,[{visit_no:1,service_id:'s1',quantity:2}]),
  tpl('future',1000,[{visit_no:1,service_id:'s1',quantity:1}],{sell_from:'2027-01-01'}),
  tpl('past',1000,[{visit_no:1,service_id:'s1',quantity:1}],{sell_until:'2026-11-30'}),
  tpl('variable',500,[{visit_no:1,service_id:'s1',quantity:1}],{variable_visits:true}),
  tpl('candela',2200,[{visit_no:1,service_snapshot:{code:'0001321'},service_id:'other-id',quantity:1}]),
  tpl('pair',4000,[{visit_no:1,service_id:'s1',quantity:1},{visit_no:2,service_id:'s1',quantity:1}])]};
 const c=H._cheaperTemplate(data,svc,today);assert.equal(c.tpl.id,'pair','cheapest per session (2,000 < 2,200)');assert.equal(c.qty,2);
 data.templates.pop();assert.equal(H._cheaperTemplate(data,svc,today).tpl.id,'candela','same code counts (owner 110)');
 assert.equal(H._cheaperTemplate(data,Object.assign({},svc,{price:null}),today),null,'no price shown to this role → no box');
 assert.equal(H._cheaperTemplate(data,Object.assign({},svc,{price:2000}),today),null,'not cheaper → no box');}
// 2b) laser pulses (owner 2026-12-24): a session that names N pulses ↔ a package of that device's per-pulse service × N. Invented prices.
{const C='0001228',D='0001227',codes=[D,C],S=(id,code,name,price)=>({id,code,name,price});
 const list=[S('pc',C,'سعر النبضة الواحدة كانديلا',2),S('pd',D,'سعر النبضة الواحدة دايود',1),S('c1','0001317','جلسة ليزر إزالة الشعر  كانديلا( 1000نبضة)',900),
  S('c3','0001319','جلسة ليزر إزالة الشعر كانديلا (3,000 نبضة)',2500),S('d1','0001316','جلسة ليزر إزالة الشعر دايود ( ١٠٠٠ نبضة)',700),S('x1','X1','جلسة ليزر (1000 نبضة)',900),S('cd','X2','كانديلا + دايود 1000 نبضة',900)];
 const by=id=>list.find(x=>x.id===id),T=(id,price,lines,x)=>Object.assign({id,name:id,price,lines:lines.map(([service_id,quantity],i)=>({visit_no:i+1,service_id,quantity}))},x||{});
 const data={services:list,templates:[T('c1000',500,[['pc',1000]]),T('c3000',1400,[['pc',1000],['pc',2000]]),T('mix',100,[['pc',500],['pd',500]]),T('mix2',100,[['pc',1000],['c3',1]]),T('d5000',300,[['pd',5000]]),T('old',10,[['pc',1000]],{sell_until:'2026-01-01'})]};
 const pick=(id,cs)=>{const c=H._cheaperTemplate(data,by(id),today,cs||codes);return c&&c.tpl.id;};
 assert.equal(pick('c1'),'c1000');assert.equal(pick('c3'),'c3000','several lines, total 3,000');
 assert.equal(pick('d1'),null,'diode 1,000: only 5,000 is sold (other N) and candela is another device');
 data.templates.push(T('d1000',400,[['pd',1000]]));assert.equal(pick('d1'),'d1000','Arabic digits');
 assert.equal(pick('x1'),null,'no device in the name');assert.equal(pick('cd'),null,'two devices');assert.equal(pick('c1',[]),null,'the pulse list has not arrived');
 {const c=H._cheaperTemplate(data,by('c1'),today,codes);assert.equal(c.unit,500,'the whole package is one session');assert.equal(c.whole,true);assert.equal(c.qty,1000);}
 data.templates[0].price=900;assert.equal(pick('c1'),null,'same price → no box');
 for(const [n,v] of [['( 1000نبضة)',1000],['5,000 نبضة',5000],['١٠٠٠٠ نبضة',10000],['نبضة 3000',3000],['1000 أو 3000 نبضة و5000 نبضة',0],['جلسة ليزر',0],['سعر النبضة الواحدة',0]])assert.equal(H._namedPulses(n),v,n);
 // the patient's own pulse package
 const own=(id,l,cs)=>H._ownPackages({services:list,packages:[{id:'p',patient_id:'A',status:'active',lines:[Object.assign({visit_no:1,snapshot:{code:C,name:'سعر النبضة الواحدة كانديلا'},service_id:'pc'},l)]}]},'A',by(id),today,cs||codes)[0];
 {const o=own('c1',{id:'e',quantity:1000,used:320});assert.equal(o.left,680);assert.equal(o.pulses,true);assert.equal(o.line.service_id,'pc');}
 assert.equal(own('c1',{quantity:1000,used:1000}),undefined,'used up');assert.equal(own('d1',{quantity:1000,used:0}),undefined,'other device');
 assert.equal(own('c1',{quantity:1000,used:0},[]),undefined);assert.equal(own('pc',{quantity:1000,used:0}).pulses,true,'the per-pulse service itself reads pulses');}
// 3) wiring: hooked in «حجز موعد», placed in step 3 and kept in «حجز سريع»
{const ws=read('assets/js/reception/reception-workspace.js'),wz=read('assets/js/reception/reception-booking-wizard.js');
 assert.match(ws,/SSMPDPackageHint\.enhance\(form,\{data:data,appointment:appointment,sell:function\(pid,tid\)\{root\.remove\(\);act\('package_sell',''\)/);
 assert.match(wz,/\[3,lab\('service_id'\)\],\[3,q\('\[data-rph\]'\)\]/);assert.match(wz,/QUICK_UNITS=[^;]*q\('\[data-rph\]'\)/);
 const sv=read('assets/js/reception/reception-services.js'),rq=read('assets/js/today/today-operations-service-request-v3.js');
 assert.match(sv,/SSMPDPackageHint\.visit\(r,c,\{visit:id\}\)/);assert.match(sv,/SSMPDPackageHint\.visit\(sw,c,\{visit:ow\.visit_id\}\)/);assert.match(rq,/H\.visit\(root,cx,\{appointment:id\}\)/);assert.match(rq,/H\.linked\(root,cx,r,v\.service_id\)/);
 assert.equal(JSON.parse(read('assets/index/reception-package-hint.js.json')).src,'assets/js/reception/reception-package-hint.js');}
console.log('PASS booking package hint logic: own package (active, not expired, same code, sessions left), cheaper package (sellable, single service, cheaper per session, price shown), laser pulses (same device, exactly N, own pulse package), hooks + step 3 + quick booking');
