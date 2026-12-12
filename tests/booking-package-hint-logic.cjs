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
// 3) wiring: hooked in «حجز موعد», placed in step 3 and kept in «حجز سريع»
{const ws=read('assets/js/reception/reception-workspace.js'),wz=read('assets/js/reception/reception-booking-wizard.js');
 assert.match(ws,/SSMPDPackageHint\.enhance\(form,\{data:data,appointment:appointment,sell:function\(pid,tid\)\{root\.remove\(\);act\('package_sell',''\)/);
 assert.match(wz,/\[3,lab\('service_id'\)\],\[3,q\('\[data-rph\]'\)\]/);assert.match(wz,/QUICK_UNITS=[^;]*q\('\[data-rph\]'\)/);
 assert.equal(JSON.parse(read('assets/index/reception-package-hint.js.json')).src,'assets/js/reception/reception-package-hint.js');}
console.log('PASS booking package hint logic: own package (active, not expired, same code, sessions left), cheaper package (sellable, single service, cheaper per session, price shown), hook + step 3 + quick booking');
