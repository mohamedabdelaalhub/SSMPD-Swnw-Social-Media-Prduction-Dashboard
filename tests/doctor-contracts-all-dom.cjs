// «عقود الأطباء» shows every contract (20261130300000): the snapshot caps doctor_contracts at 500; the screen swaps in
// clinic_finance_doctor_contracts_all (540 on live) and the «الكل» chip + the total line use the server's counts. Older server → as before.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const mk=(i,status)=>({id:'c'+i,doctor_key:'EMP-'+String(1+(i%60)).padStart(3,'0'),doctor_name:'د. طبيب '+(1+(i%60)),service_scope:'S'+i,valid_from:'2026-01-01',valid_to:'2026-12-31',rate:40,base_scope:'service',deduction:'none',basis:'performed',status,created_by:'maker',created_at:new Date(Date.UTC(2026,0,1)+i*36e5).toISOString()});
const all=[...Array(540).keys()].map(i=>mk(i,'active'));all.push(Object.assign(mk(540,'rejected'),{doctor_key:'EMP-999',doctor_name:'د. مرفوض'}));
const newest500=all.slice().sort((a,b)=>b.created_at.localeCompare(a.created_at)).slice(0,500);
async function boot(withRpc){const w=new JSDOM('<!doctype html><body><main id="root"></main></body>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://x.test/'}).window,calls=[];
 w.SSMPDToast={show(){}};w.SSMPDAuth={currentAdmin:{id:'fm',role:'financial_manager'}};
 w.SSMPDDb={financeSnapshot:async()=>({today:'2026-11-30',me:'fm',can_create:true,can_review:true,doctor_contracts:JSON.parse(JSON.stringify(newest500)),invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],registers:[],shifts:[],doctor_allocations:[],doctor_payouts:[],doctor_balances:[],stock_catalog:[]}),
  financeContractServices:async()=>[],financeContractDepartments:async()=>[],financeFixedFeeEnabled:async()=>true,financeLinesEnabled:async()=>true,client:{rpc:async()=>({data:null})}};
 if(withRpc)w.SSMPDDb.financeDoctorContractsAll=async()=>{calls.push('all');return {contracts:JSON.parse(JSON.stringify(all)),total:541,by_status:{active:540,rejected:1},doctors:61,truncated:false};};
 for(const f of ['finance/finance-cash','finance/finance-controls','finance/finance-doctors'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const root=w.document.getElementById('root');w.SSMPDFinanceCash.render(root);await new Promise(r=>setTimeout(r,40));w.SSMPDFinanceCash.navigate('doctors');await new Promise(r=>setTimeout(r,150));return {w,root,calls};}
(async()=>{
 let {root,calls}=await boot(true);assert.deepEqual(calls,['all'],'full list requested once');
 const chip=k=>root.querySelector('[data-fc-filter="'+k+'"]').textContent;
 assert.match(chip('all'),/\(541\)/,'«الكل» = server total, not 500');assert.match(chip('live'),/\(540\)/,'live counted on the full list');
 assert.equal(root.querySelector('[data-dc-total]').textContent,'541 عقد لـ 61 دكتور');
 const keys=new Set([...root.querySelectorAll('.fc-doctor-group')].map(g=>g.dataset.dcKey));assert.equal(keys.size,61,'every doctor has a group (incl. the oldest ones)');
 for(const k of new Set(all.map(c=>c.doctor_key)))assert.ok(keys.has(k),'doctor shown: '+k);
 assert.equal(root.querySelectorAll('.fc-doctor-group tbody tr').length>=541,true,'every contract has a row');
 // older server: snapshot list (500) as before, no total line
 ({root,calls}=await boot(false));assert.match(root.querySelector('[data-fc-filter="all"]').textContent,/\(500\)/);assert.equal(root.querySelector('[data-dc-total]'),null);
 console.log('PASS doctor contracts all: full list swapped in (541 incl. rejected for a reviewer), «الكل»/«سارية» counts from it + server total line, every doctor shown; older server keeps the 500 list.');
})().catch(e=>{console.error(e);process.exit(1);});
