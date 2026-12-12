// ci:fast
// «خصم من المرتب / تغيير أقساط — مستني موافقتك» in the home «شغلي النهارده» card (role-landing.js, owner 2026-12-08).
// jsdom + the real roles.js / finance-today.js / role-landing.js, a fake server that copies the 'list' rule of
// clinic_finance_employee_debt(_change): inbox only for financial_manager / super_admin, never the requester's own.
// FM sees one line per request with name + amount; accountant and the requester see none; the accountant makes no debt read;
// «افتح الطلب» opens «طلبات صرف من الدرج» (cash / drawer-requests) and highlights the request's row.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');const root=path.resolve(__dirname,'..');
(async()=>{const dom=new JSDOM('<!doctype html><html dir="rtl"><body><div id="home"></div><main id="acc"></main></body></html>',{runScripts:'outside-only',url:'https://x.test/'});
 const w=dom.window,d=w.document,calls=[],tick=(ms)=>new Promise(r=>setTimeout(r,ms||10));
 const DEBTS=[{id:'d-1',by_id:'acc1',by:'محاسب',person_name:'سارة محمود',amount:1500,months:3,kind:'service',visit_no:'V-12',status:'pending'},
  {id:'d-2',by_id:'fm2',by:'مدير مالي 2',person_name:'كريم حسن',amount:420,months:1,kind:'convert',status:'pending'}];
 const CHANGES=[{id:'c-1',by_id:'acc1',by:'محاسب',person_name:'أحمد علي',amount:1200,kind:'postpone',reason:'ظروف عائلية',status:'pending'}];
 const reviewer=a=>['financial_manager','super_admin'].includes(a.role);
 const list=(rows,a)=>({can_review:reviewer(a),inbox:reviewer(a)?rows.filter(x=>x.status==='pending'&&x.by_id!==a.id).map(x=>Object.assign({},x,{mine:false})):[],items:rows.filter(x=>reviewer(a)||x.by_id===a.id).map(x=>Object.assign({},x,{mine:x.by_id===a.id}))});
 w.SSMPDToast={show(m){w.__toast=m;}};
 w.SSMPDDb={client:{rpc:(n,args)=>{calls.push([n,args]);const a=w.SSMPDAuth.currentAdmin;
  if(n==='clinic_finance_overview')return Promise.resolve({data:{can_review:reviewer(a),needs:[{kind:'handover',count:1}]}});
  if(n==='clinic_finance_employee_debt'&&args.p_action==='list')return Promise.resolve({data:list(DEBTS,a)});
  if(n==='clinic_finance_employee_debt_change'&&args.p_action==='list')return Promise.resolve({data:list(CHANGES,a)});
  return Promise.resolve({error:{message:'unexpected '+n}});}}};
 w.SSMPDRenderAccounting={selectSection:(s,sec)=>{w.__acc=[s,sec];}};w.SSMPDFinanceCash={openSection:id=>{w.__cash=id;}};
 w.SSMPDGotoTab=t=>{w.__tab=t;if(t==='accounting'){/* the real panel draws later; the row carries the request id on its «موافقة» button */
  setTimeout(()=>{d.getElementById('acc').innerHTML='<div data-employee-debts><h4>مستني موافقتك</h4><table><tbody><tr id="r1"><td>سارة</td><td><button data-emd-ok="d-1">موافقة</button></td></tr><tr id="r2"><td>أحمد</td><td><button data-emd-cok="c-1">موافقة</button></td></tr></tbody></table></div>';},30);}};
 for(const f of ['assets/js/roles.js','assets/js/finance/finance-today.js','assets/js/role-landing.js'])w.eval(fs.readFileSync(path.join(root,f),'utf8'));
 const acc=[{module_key:'accounting',can_view:true}];
 const as=async a=>{w.SSMPDAuth={currentAdmin:a};w.SSMPDRoleLanding.reset();calls.length=0;const host=d.getElementById('home');await w.SSMPDRoleLanding.mount(host,a);await tick();return host;};
 const lines=host=>[...host.querySelectorAll('[data-rl-debt-row] b')].map(b=>b.textContent);
 // financial manager: one line per request, own excluded by the server, sub counts them
 let host=await as({id:'fm1',name:'مدير مالي',role:'financial_manager',module_permissions:acc});
 assert.deepEqual(lines(host),['خصم من المرتب — سارة محمود — 1,500.00 ج.م — مستني موافقتك','خصم من المرتب — كريم حسن — 420.00 ج.م — مستني موافقتك','تغيير أقساط — أحمد علي — تأجيل قسط — مستني موافقتك']);
 assert.match(host.querySelector('.rl-sub').textContent,/4 حاجات مستنياك/,'1 handover + 3 requests');
 assert.ok(calls.some(c=>c[0]==='clinic_finance_employee_debt'&&c[1].p_action==='list'&&JSON.stringify(c[1].p)==='{}'));
 assert.ok(!calls.some(c=>/employee_debt/.test(c[0])&&c[1].p_action!=='list'),'reads only');
 assert.ok(/^[\x00-\x7F؀-ۿ\s—·.،]+$/.test(lines(host).join('')),'latin digits only');
 // «افتح الطلب» → cash / drawer-requests on the accounting tab, the row highlighted
 host.querySelector('[data-rl-debt="d-1"]').click();assert.deepEqual(w.__acc,['cash','drawer-requests']);assert.equal(w.__cash,'drawer-requests');assert.equal(w.__tab,'accounting');
 await tick(400);assert.ok(d.getElementById('r1').classList.contains('rl-focus'),'debt row highlighted');assert.ok(!d.getElementById('r2').classList.contains('rl-focus'));
 host=await as({id:'fm1',name:'مدير مالي',role:'financial_manager',module_permissions:acc});host.querySelector('[data-rl-debt="c-1"]').click();await tick(400);
 assert.ok(d.getElementById('r2').classList.contains('rl-focus'),'change row highlighted');assert.ok(!d.getElementById('r1').classList.contains('rl-focus'),'one highlight at a time');
 // a request decided meanwhile: the list shows and a plain message says so
 host=await as({id:'fm1',name:'مدير مالي',role:'financial_manager',module_permissions:acc});w.__toast='';w.SSMPDRoleLanding.openDebt('d-gone','debt');await tick(3200);assert.match(w.__toast,/اتقرر خلاص/);
 // the requester (fm2): own request not there
 host=await as({id:'fm2',name:'مدير مالي 2',role:'financial_manager',module_permissions:acc});
 assert.deepEqual(lines(host).map(t=>t.split(' — ')[1]),['سارة محمود','أحمد علي'],'fm2 never sees the request fm2 made');
 // super admin: sees them
 host=await as({id:'sa1',name:'المالك',role:'super_admin'});assert.equal(lines(host).length,3);
 // accountant (requester of d-1 and c-1, cannot approve): no line and not even the read
 host=await as({id:'acc1',name:'محاسب',role:'accountant',module_permissions:acc});assert.equal(host.querySelectorAll('[data-rl-debt-row]').length,0);
 assert.ok(!calls.some(c=>/employee_debt/.test(c[0])),'accountant: no employee debt read');
 // GM with accounting (not a reviewer on the server): no line, no read
 host=await as({id:'gm1',name:'مدير',role:'general_manager'});assert.equal(host.querySelectorAll('[data-rl-debt-row]').length,0);assert.ok(!calls.some(c=>/employee_debt/.test(c[0])));
 // a server that says can_review:false gives nothing even to an FM-looking account; a failed read hides only the lines
 const orig=w.SSMPDDb.client.rpc;w.SSMPDDb.client.rpc=(n,a)=>/employee_debt/.test(n)?Promise.resolve({data:{can_review:false,inbox:[{id:'x',person_name:'x',amount:1}]}}):orig(n,a);
 host=await as({id:'fm1',name:'مدير مالي',role:'financial_manager',module_permissions:acc});assert.equal(host.querySelectorAll('[data-rl-debt-row]').length,0);
 w.SSMPDDb.client.rpc=(n,a)=>/employee_debt/.test(n)?Promise.resolve({error:{message:'denied'}}):orig(n,a);
 host=await as({id:'fm1',name:'مدير مالي',role:'financial_manager',module_permissions:acc});assert.equal(host.querySelectorAll('[data-rl-debt-row]').length,0);assert.equal(host.querySelectorAll('.rl-row').length,1,'the other tasks stay');
 console.log('PASS role-landing employee debt (jsdom): FM/super admin see «خصم من المرتب / تغيير أقساط — مستني موافقتك» lines, requester and accountant/GM see none, «افتح الطلب» opens drawer-requests and highlights the row');
})().catch(e=>{console.error(e);process.exit(1);});
