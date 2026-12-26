// ci:fast
// «الورديات» opened while the connection object exists but has no rpc yet: every button on the screen still works. main-treasury-count.js threw while the
// screen was being drawn, so no button after it was bound; finance-interbranch-moves.js threw beside it. Both parts come by themselves on the next draw. Invented data.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const wait=ms=>new Promise(r=>setTimeout(r,ms));
const shifts=[{id:'s1',register_name:'خزينة تجربة',cashier_name:'موظف تجربة',opened_at:'2026-11-27T08:00:00Z',status:'open',is_main:false,counted:null,expected:null,difference:null,cashier_id:'me'},
 {id:'s2',register_name:'خزينة تجربة 2',cashier_name:'موظف تجربة 2',opened_at:'2026-11-26T08:00:00Z',status:'submitted',is_main:false,ended_at:'2026-11-26T20:00:00Z',counted:10,expected:10,difference:0,cashier_id:'x'}];
const snap={can_create:true,can_review:true,me:'me',shifts,invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],cases:[],cash_cases:[],claims:[],insurance:[],
 registers:[{id:'r1',name:'خزينة تجربة',account_code:'9001'}],finance_accounts:[{code:'5210',name:'مصروف تجربة',active:true,is_postable:true}]};
(async()=>{
 const dom=new JSDOM('<!doctype html><body><main id="root"></main></body>',{runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,asked=[],errors=[];
 w.addEventListener('error',e=>errors.push(e.message));w.SSMPDToast={show(){}};
 const client={};w.SSMPDDb={financeSnapshot:async()=>JSON.parse(JSON.stringify(snap)),client};
 for(const f of ['finance-controls.js','main-treasury-count.js','finance-cash.js','finance-interbranch-moves.js'])w.eval(fs.readFileSync('assets/js/finance/'+f,'utf8'));
 const F=w.SSMPDFinanceCash,root=w.document.getElementById('root');F.render(root);await wait(30);F.navigate('shifts');await wait(60);
 const press=(a,id)=>{const b=root.querySelector('[data-fin-action="'+a+'"][data-id="'+id+'"]');assert(b,'button '+a);b.click();const m=w.document.querySelector('.fc-modal');assert(m,a+' opens its window');m.querySelector('.modal-close').click();assert(!w.document.querySelector('.fc-modal'),'✕ closes it');};
 press('close','s1');press('review-shift','s2');assert.deepEqual(errors,[]);
 // the connection is ready: the inter-branch part loads
 client.rpc=async(name,args)=>{asked.push(name);return name==='branches_context'?{data:{branches:[{id:'b1',name_ar:'فرع أ'},{id:'b2',name_ar:'فرع ب'}]},error:null}:name==='clinic_finance_interbranch'?{data:{moves:[]},error:null}:{data:null,error:{message:'no'}};};
 F.navigate('shifts');await wait(80);assert(asked.includes('clinic_finance_interbranch'));press('close','s1');press('review-shift','s2');assert.deepEqual(errors,[]);
 console.log('PASS shifts screen, connection not ready: buttons work, the inter-branch part comes with the connection.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
