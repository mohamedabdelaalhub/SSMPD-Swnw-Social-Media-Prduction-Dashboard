// ci:fast
// «المخازن» (20270103210000), live mode, real roles, invented data: both ways in and who does not get them, the list with its comparison, a store's goods,
// print and Excel, adding, editing, stopping. Every button, ✕ and رجوع is pressed.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const root=path.join(__dirname,'..'),R=f=>fs.readFileSync(path.join(root,f),'utf8'),tick=ms=>new Promise(r=>setTimeout(r,ms||25));
const S=(id,name,value,more)=>({id,name,branch_id:'b1',branch:'فرع تجريبي',central:false,main:false,active:true,notes:'',value,items:3,...more});
const LIST={stores:[S('s0','المخزن الرئيسي',32000,{branch:null,branch_id:null,central:true,main:true,items:12}),S('s1','مخزن التمريض',9500,{items:5}),S('s2','مخزن المعمل',6000,{main:true,notes:'الدور التاني'}),S('s3','مخزن قديم',0,{active:false,items:0})],value:47500,all:true,moving:500,ledger:48000,can_save:true,can_stop:false,branches:[{id:'b1',name:'فرع تجريبي'},{id:'b2',name:'فرع تاني'}]};
const STOCK={id:'s1',name:'مخزن التمريض',branch:'فرع تجريبي',active:true,at:'2026-12-27T10:00:00Z',value:2370.5,items:2,rows:[{item:'بيتادين',code:'T1',unit:'علبة',expiry:'2027-03-01',quantity:10,cost:60,value:600},{item:'بيتادين',code:'T1',unit:'علبة',expiry:'2027-09-01',quantity:15,cost:60,value:900},{item:'شاش معقّم',code:'',unit:'قطعة',expiry:null,quantity:400.5,cost:2.17,value:870.5}]};
function run(role){
 const w=new JSDOM('<!doctype html><html><body><div id="inventory-page"></div><div id="h"></div></body></html>',{runScripts:'outside-only',url:'https://example.test/',pretendToBeVisual:true}).window,T={calls:[],loaded:[],toast:'',list:LIST,stock:STOCK,help:'',files:[]};
 w.eval(R('assets/js/money-format.js'));w.eval(R('assets/js/swnw-print.js'));w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:m=>{T.toast=m;}};w.SSMPDDashboardHelp={open:a=>{T.help=a;}};
 w.SSMPDLazy={css:()=>Promise.resolve(),script(l){for(const u of [].concat(l)){const f=u.split('?')[0];if(!T.loaded.includes(f)){T.loaded.push(f);w.eval(R(f));}}return Promise.resolve();}};
 w.SSMPDPrint.open=h=>{T.printed=h;};w.SSMPDXlsx={ready:()=>Promise.resolve({utils:{book_new:()=>({s:[]}),aoa_to_sheet:r=>({r}),book_append_sheet:(b,s,n)=>b.s.push([n,s.r])},writeFile:(b,f)=>T.files.push([f,b])})};
 w.SSMPDDb={client:{rpc:(n,a)=>{a=JSON.parse(JSON.stringify(a||{}));if(n!=='inventory_stores')return Promise.resolve({data:null,error:null});T.calls.push([a.p_action,a.p]);if(T.fail){const m=T.fail;T.fail=null;return Promise.resolve({data:null,error:{message:m}});}return Promise.resolve({data:JSON.parse(JSON.stringify(a.p_action==='list'?T.list:a.p_action==='stock'?T.stock:{id:'n',status:'ok'})),error:null});}}};
 return Object.assign(T,{w,d:w.document,win:()=>w.document.querySelector('[data-sto]'),q:s=>w.document.querySelector('[data-sto] '+s),all:s=>[...w.document.querySelectorAll('[data-sto] '+s)],text:()=>w.document.querySelector('[data-sto]').textContent,
  type(el,v){el.value=v;el.dispatchEvent(new w.Event('input'));},saved:()=>T.calls.filter(c=>c[0]==='save').map(c=>c[1])});
}
const clean=t=>assert.doesNotMatch(t.text(),/undefined|null|NaN|[٠-٩]/);
(async()=>{
 // 1) the ways in, by role
 for(const role of['accountant','financial_manager','general_manager','super_admin','reception']){const t=run(role),w=t.w,may=role!=='reception';let said=null;
  w.SSMPDFinanceControls={panel:()=>'',act:(...a)=>{said=a;return false;}};w.SSMPDLedgerEditor={ledger:()=>'<p>old</p>'};w.eval(R('assets/js/finance/finance-account-statements.js'));
  const h={esc:v=>String(v),btn:(a,id,x)=>'<button data-fin-action="'+a+'">'+x+'</button>',modal(){},field:()=>'',select:()=>''},d={me:'a1',can_create:true,finance_accounts:[{code:'1112',name:'بنك'},{code:'1131',name:'مخزون المستلزمات والأدوية'}],registers:[]};
  const host=t.d.getElementById('h');host.innerHTML=w.SSMPDLedgerEditor.ledger(d,h);assert.equal(!!host.querySelector('[data-fin-action="stores"]'),may,role);for(const a of['account-statement','treasury-statement','cash-vouchers'])assert(host.querySelector('[data-fin-action="'+a+'"]'),'the old button stays');
  if(may){assert.equal(w.SSMPDFinanceControls.act('stores','',d,h),true);await tick();assert(t.win());t.q('[data-sto-statement]').click();await tick();assert.equal(t.win(),null,'the page makes way');assert.equal(t.d.querySelector('.fas-filters [name=account]').value,'1131','the stock account is the one that opens');}}
 for(const role of['financial_manager','nurse']){const t=run(role),w=t.w,host=t.d.getElementById('h');let fresh=0;w.eval(R('assets/js/inventory/inventory-workspace.js'));
  const c={esc:v=>String(v==null?'':v),fmt:String,state:{view:'balances',filters:{},data:{me:'a1',location_id:'s1',can_see_cost:true,can_setup:true,locations:[{id:'s1',name:'مخزن أ',can_view:true},{id:'s2',name:'مخزن ب',can_view:true}],items:[]}},refresh(){fresh++;},fail(e){throw e;},navigate(){}};
  host.innerHTML=w.SSMPDInventoryWorkspace.header(c);assert(host.querySelector('[data-w-open-structure]'),'the old button stays');const b=host.querySelector('[data-w-stores]');assert.equal(!!b,role!=='nurse',role);
  if(b){w.SSMPDInventoryWorkspace.wire(c,host);b.click();await tick();assert(t.win());assert.equal(t.q('[data-sto-statement]'),null);t.q('[data-sto-edit="s1"]').click();t.q('.calm-dlg [type=submit]').click();await tick();assert.equal(fresh,1,'the inventory reads the new name');}}
 // 2) the list
 let t=run('financial_manager');t.w.eval(R('assets/js/inventory/inventory-stores.js'));const open=async o=>{t.w.SSMPDInventoryStores.open(o);await tick();};
 await open();clean(t);let x=t.text();assert.match(x,/48,000/);assert.match(x,/منها 500 ج\.م في الطريق/);assert.match(x,/لا يوجد فرق/);assert.equal(t.all('[data-sto-store]').length,4);assert.equal(t.all('.primary').length,1);assert.equal(t.q('[data-sto-statement]'),null,'from the inventory there is no accounts window to open');
 assert.match(t.q('[data-sto-store="s0"]').textContent,/المركز كله · المخزن المركزي · 12 صنف/);assert.match(t.q('[data-sto-store="s2"]').textContent,/يعمل.*رئيسي · 3 أصناف.*الدور التاني/s);assert.match(t.q('[data-sto-store="s3"]').textContent,/موقوف.*لا توجد أصناف/s);
 t.type(t.q('input[type=search]'),'التمريض');assert.equal(t.all('[data-sto-store]').length,1);t.type(t.q('input[type=search]'),'لا يوجد');assert.match(t.q('[data-sto-list]').textContent,/لا يوجد مخزن بهذا الاسم/);t.type(t.q('input[type=search]'),'');
 t.q('[data-sto-how]').click();assert.equal(t.help,'stores-screens');assert.equal(t.win(),null);await open();t.q('[data-sto-x]').click();assert.equal(t.win(),null);await open();t.q('[data-sto-back]').click();assert.equal(t.win(),null);
 t.list={...LIST,ledger:40000};await open();assert.match(t.text(),/الفرق 8,000/);t.q('[data-sto-x]').click();t.list=LIST;
 // 3) inside a store
 await open();t.q('[data-sto-open="s1"]').click();await tick();clean(t);assert.deepEqual(t.calls.at(-1),['stock',{id:'s1'}]);assert.equal(t.q('h2').textContent,'مخزن التمريض');assert.equal(t.all('tbody tr').length,3);assert.match(t.q('tfoot').textContent,/2,370\.5/);assert.match(t.q('tbody').textContent,/03\/2027/);
 t.type(t.q('input[type=search]'),'بيتادين');assert.equal(t.all('tbody tr').length,2);assert.match(t.q('tfoot').textContent,/1,500/);t.type(t.q('input[type=search]'),'زز');assert.match(t.q('[data-sto-goods]').textContent,/لا يوجد صنف/);
 t.q('[data-sto-print]').click();assert.match(t.printed,/رصيد مخزن التمريض/);assert.match(t.printed,/2,370\.50/);assert.equal((t.printed.match(/بيتادين/g)||[]).length,2);assert.match(t.printed,/شاش معقّم/,'the whole store prints, whatever is searched');assert.doesNotMatch(t.printed,/سونو|undefined|[٠-٩]/);
 t.q('[data-sto-excel]').click();await tick();const[f,b]=JSON.parse(JSON.stringify(t.files[0]));assert.equal(f,'رصيد مخزن التمريض.xlsx');assert.deepEqual(b.s[0][1][4],[1,'بيتادين','T1','علبة','03/2027',10,60,600]);assert.equal(b.s[0][1].at(-1).at(-1),2370.5);
 t.q('[data-sto-back]').click();assert(t.q('[data-sto-add]'),'رجوع goes back to the list');t.stock={...STOCK,rows:[],items:0,value:0};t.q('[data-sto-open="s3"]').click();await tick();assert.match(t.text(),/المخزن فارغ/);assert.equal(t.q('[data-sto-print]'),null);t.q('[data-sto-back]').click();
 t.fail='الشبكة وقعت';t.q('[data-sto-open="s1"]').click();await tick();assert.match(t.text(),/الشبكة وقعت/);t.stock=STOCK;t.q('[data-sto-again]').click();await tick();assert.equal(t.all('tbody tr').length,3);t.q('[data-sto-x]').click();
 // 4) adding: the financial manager
 let changed=0;await open({onChange(){changed++;}});const F=()=>t.d.querySelector('[data-sto] .calm-dlg'),el=k=>F().querySelector('[name='+k+']'),go=async()=>{F().querySelector('[type=submit]').click();await tick();},msg=()=>F().querySelector('[data-sto-ferr]').textContent;
 for(const b of['[data-sto-back]','[data-sto-fx]','[data-sto-cancel]']){t.q('[data-sto-add]').click();F().querySelector(b).click();assert.equal(F(),null,b);}
 t.q('[data-sto-add]').click();assert.equal(el('store_active'),null);await go();assert.match(msg(),/اسم المخزن/);el('store_name').value='مخزن العمليات';await go();assert.match(msg(),/الفرع/);el('store_branch').value='b1';el('store_kind').value='1';el('store_notes').value='جنب الأسانسير';
 t.fail='يوجد مخزن بنفس الاسم في هذا الفرع';await go();assert.match(msg(),/بنفس الاسم/);await go();assert.deepEqual(t.saved().at(-1),{name:'مخزن العمليات',notes:'جنب الأسانسير',branch:'b1',main:true});assert.equal(F(),null);assert.equal(changed,1);assert.match(t.toast,/تمت إضافة/);
 // editing: the financial manager changes the name and the notes only
 t.q('[data-sto-edit="s1"]').click();assert.equal(el('store_kind'),null);assert.equal(el('store_active'),null);assert.equal(el('store_branch'),null);el('store_name').value='مخزن التمريض الجديد';await go();assert.deepEqual(t.saved().at(-1),{id:'s1',name:'مخزن التمريض الجديد',notes:''});t.q('[data-sto-x]').click();
 // 5) stopping: the general manager; the central store has no such choice
 t=run('general_manager');t.w.eval(R('assets/js/inventory/inventory-stores.js'));t.list={...LIST,can_stop:true};await open();t.q('[data-sto-edit="s0"]').click();assert.equal(el('store_active'),null);F().querySelector('[data-sto-fx]').click();
 t.q('[data-sto-edit="s2"]').click();assert.equal(el('store_kind').value,'1');el('store_active').checked=false;t.fail='المخزن به بضاعة. انقلها إلى مخزن آخر أولًا';await go();assert.match(msg(),/بضاعة/,'the reason stays on the form');await go();assert.deepEqual(t.saved().at(-1),{id:'s2',name:'مخزن المعمل',notes:'الدور التاني',main:true,active:false});t.q('[data-sto-x]').click();
 // 6) an accountant: their stores, no comparison, no adding
 t=run('accountant');t.w.eval(R('assets/js/inventory/inventory-stores.js'));t.list={...LIST,stores:[LIST.stores[1]],value:9500,all:false,moving:null,ledger:null,can_save:false,branches:[]};await open({statement(){}});clean(t);assert.match(t.text(),/المسموح لك بعرضها/);assert.doesNotMatch(t.text(),/رقم المخزون في الحسابات/);assert.equal(t.q('[data-sto-add]'),null);assert.equal(t.q('[data-sto-edit]'),null);assert(t.q('[data-sto-open]'));
 console.log('stores screens (dom): ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
