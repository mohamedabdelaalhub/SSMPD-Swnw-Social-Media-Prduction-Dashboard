// ci:fast
// «رجوع فلوس المنصات» (20261224460000), live mode, real roles, invented data: the new first choice inside «قرّر» asks the server; the second person
// opens the calm window and approves or refuses; the person in charge of the custody has no approve button; «فروق الخزينة» has the line and the
// button for an old closed difference. Every button, ✕ and رجوع is pressed.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const root=path.join(__dirname,'..'),R=f=>fs.readFileSync(path.join(root,f),'utf8'),tick=ms=>new Promise(r=>setTimeout(r,ms||30)),now=new Date().toISOString();
const P={source:'platform_repair',kind:'platform_repair',amount:100,difference:101.25,remainder:1.25,shortage:0,finished:false,register:'درج تجريبي',cashier:'موظف تجريبي',by:'محاسب تجريبي',reason:'اتعدت مع الدرج',at:now,mine:false,approve_blocked:null,note_required:true};
const fixture=()=>({visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'أمين'},count:{last_count:{at:now,difference:0}}},shifts:[],open_shifts:[],handovers:[],requests:[
 {source:'cash_case',id:'c1',amount:101.25,difference:101.25,register:'درج تجريبي',by:'موظف تجريبي',at:now,mine:false,kinds:['surplus_income'],platform:{share:100,shortage:0,remainder:1.25}},
 {source:'cash_case',id:'c2',amount:20,difference:20,register:'درج تجريبي',by:'موظف تجريبي',at:now,mine:false,kinds:['surplus_income']},
 {...P,id:'r1'},{...P,id:'r2',finished:true,shortage:30,amount:50,difference:90,remainder:40},{...P,id:'r3',approve_blocked:'الفلوس رايحة لعهدتك، فلازم حد تاني يوافق'},{...P,id:'r4',mine:true}],counts:{requests:5,total:5}});
async function run(role){
 const w=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-toolbar"></div></div></div></section></body></html>',{runScripts:'outside-only',url:'https://x.test/',pretendToBeVisual:true}).window,calls=[],loaded=[],T={fail:null,list:[]};
 w.eval(R('assets/js/money-format.js'));w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:m=>{T.toast=m;},error(){}};
 w.SSMPDLazy={css:l=>{T.css=l[0];return Promise.resolve();},script(l){for(const u of l){const f=u.split('?')[0];if(!loaded.includes(f)){loaded.push(f);w.eval(R(f));}}return Promise.resolve();}};
 w.SSMPDDb={client:{rpc:(n,a)=>{a=JSON.parse(JSON.stringify(a||{}));calls.push([n,a]);if(n==='clinic_review_inbox')return Promise.resolve({data:fixture(),error:null});
  if(n==='clinic_finance_platform_repair'){if(a.p_action==='list')return Promise.resolve({data:T.list,error:null});if(T.fail){const e=T.fail;T.fail=null;return Promise.resolve({data:null,error:e});}return Promise.resolve({data:{id:'r9',status:'ok'},error:null});}return Promise.resolve({data:null,error:null});}}};
 return Object.assign(T,{w,d:w.document,calls,loaded,last:()=>calls.filter(c=>c[0]==='clinic_finance_platform_repair'&&c[1].p_action!=='list').pop()});
}
async function inbox(role){const t=await run(role);t.w.eval(R('assets/js/today/today-review-inbox.js'));await tick();const f=t.d.querySelector('[data-tri-fold-toggle]');if(f&&f.getAttribute('aria-expanded')==='false')f.click();const g=t.d.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 t.item=k=>t.d.querySelector('[data-tri-item="'+k+'"]');t.win=()=>t.d.querySelector('[data-ppr]');t.open=async id=>{t.item('platform_repair:'+id).querySelector('[data-tri-ppr]').click();await tick();return t.win();};return t;}
(async()=>{
 // 1) inside «قرّر»
 let t=await inbox('financial_manager');
 t.item('cash_case:c2').querySelector('[data-tri-case]').click();await tick();assert.equal(t.d.querySelector('[data-tcc-kind="platform"]'),null,'no platform money: no such choice');assert.equal(t.d.querySelector('[data-tcc-platform]'),null);t.d.querySelector('[data-tcc-x]').click();
 t.item('cash_case:c1').querySelector('[data-tri-case]').click();await tick();let s=t.d.querySelector('[data-tcc]');
 assert.match(s.querySelector('[data-tcc-platform]').textContent,/منها فلوس منصات محدش استلمها.*100/);
 assert.deepEqual([...s.querySelectorAll('[data-tcc-kind]')].map(b=>b.getAttribute('data-tcc-kind')),['platform','center_surplus','needs_review'],'the new choice comes first, the old two stay');
 s.querySelector('[data-tcc-kind="platform"]').click();let hint=s.querySelector('[data-tcc-hint]').textContent;assert.match(hint,/100.*ترجع لظرف المنصات ومش هتتسجّل إيراد، والباقي 1\.25.*يفضل لقرار لوحده\. بعد «تأكيد» يعتمدها شخص تاني\.$/);
 const f=s.querySelector('[data-tcc-form]'),submit=()=>f.dispatchEvent(new t.w.Event('submit',{bubbles:true,cancelable:true}));submit();assert.equal(t.last(),undefined,'no reason: nothing is sent');
 f.elements.note.value='الظرف اتعد مع الدرج';t.fail={message:'مفيش اتصال'};submit();await tick();const k1=t.last()[1];assert.match(s.querySelector('[data-tcc-err]').textContent,/مفيش اتصال/);submit();await tick();
 assert.deepEqual(t.last()[1],{p_action:'request',p:{id:'c1',note:'الظرف اتعد مع الدرج'},p_token:k1.p_token},'the second press carries the same key');assert.equal(t.calls.some(c=>c[0]==='clinic_finance_case_decide'),false,'no decision is recorded');assert.equal(t.d.querySelector('[data-tcc]'),null);assert.match(t.toast,/مستنية موافقة شخص تاني/);
 // 2) the second person
 t=await inbox('financial_manager');assert.match(t.item('platform_repair:r1').textContent,/رجوع فلوس المنصات/);assert.doesNotMatch(t.item('platform_repair:r1').textContent,/undefined|null/);
 assert.equal(t.item('platform_repair:r4').querySelector('.tri-ok'),null,'my own request: no button');
 const blocked=t.item('platform_repair:r3');assert.match(blocked.textContent,/لعهدتك/);assert.equal(blocked.querySelector('[data-tri-ppr],.tri-ok'),null,'the person in charge of the custody has no approve button');assert(blocked.querySelector('[data-tri-do="reject"]'));
 let m=await t.open('r1');assert.match(t.css,/^assets\/css\/platform-repair\.css\?v=/);assert.match(m.textContent,/الزيادة في وردية موظف تجريبي101\.25/);assert.match(m.textContent,/يفضل لقرار لوحده1\.25/);assert.match(m.textContent,/لازم 100 ج\.م تطلع من الخزنة وتتحط في ظرف المنصات/);assert.match(m.textContent,/الطلب من: محاسب تجريبي/);assert.equal(m.querySelectorAll('.calm-btn.primary').length,1);
 m.querySelector('[data-ppr-x]').click();assert.equal(t.win(),null,'✕ closes');assert.equal(t.last(),undefined);
 m=await t.open('r1');t.fail={message:'الأرقام اتغيّرت',hint:'stale'};const n=t.calls.filter(c=>c[0]==='clinic_review_inbox').length;m.querySelector('[data-ppr-ok]').click();await tick();assert.match(m.querySelector('[data-ppr-err]').textContent,/الأرقام اتغيّرت/);assert(t.calls.filter(c=>c[0]==='clinic_review_inbox').length>n,'stale figures: the list is read again');
 m.querySelector('[data-ppr-ok]').click();await tick();assert.deepEqual(t.last()[1],{p_action:'review',p:{id:'r1',approve:true,note:'',shortage:0},p_token:null});assert.equal(t.win(),null);assert.match(t.toast,/ظرف المنصات/);
 m=await t.open('r2');assert.match(m.textContent,/اتقفل قبل كده/);assert.match(m.textContent,/عجز قديم في نفس الدرج هيظهر30/);assert(m.querySelector('[data-ppr-short]'));const no=m.querySelector('[data-ppr-no]');assert.equal(m.querySelector('[data-ppr-note]').hidden,true);
 no.click();assert.equal(m.querySelector('[data-ppr-note]').hidden,false,'a refusal asks for its reason');const sent=t.calls.length;no.click();assert.equal(t.calls.length,sent,'no reason: nothing is sent');m.querySelector('input').value='الظرف مش موجود';no.click();await tick();
 assert.deepEqual(t.last()[1],{p_action:'review',p:{id:'r2',approve:false,note:'الظرف مش موجود',shortage:30},p_token:null});assert.equal(t.win(),null);
 // the blocked person can still refuse, from the usual window
 t=await inbox('financial_manager');t.item('platform_repair:r3').querySelector('[data-tri-do="reject"]').click();await tick();const box=[...t.d.querySelectorAll('.tri-modal')].pop(),inp=box.querySelector('textarea,input');inp.value='مش صح';inp.dispatchEvent(new t.w.Event('input',{bubbles:true}));
 const bf=box.querySelector('form');if(bf)bf.dispatchEvent(new t.w.Event('submit',{bubbles:true,cancelable:true}));else box.querySelector('.tri-no,.tri-ok').click();await tick();assert.equal(t.last()[1].p_action,'review');assert.equal(t.last()[1].p.approve,false);assert.equal(t.last()[1].p.id,'r3');
 // 3) «الحسابات ← فروق الخزينة»
 t=await run('financial_manager');t.w.eval(R('assets/js/finance/finance-controls.js'));const w=t.w,b=t.d.createElement('div');t.d.body.appendChild(b);
 const esc=v=>String(v==null?'':v),h={esc,money:v=>Number(v).toFixed(2),btn:(a,id,x)=>'<button type="button" class="btn ghost sm" data-fin-action="'+a+'" data-id="'+id+'">'+x+'</button>',table:()=>''};
 const C=(id,o)=>({id,register_name:'درج '+id,cashier_name:'موظف',cashier_id:'x',difference:90,status:'decided',decision:'correct_records',...o}),d={me:'a1',can_review:true,can_create:true,cash_cases:[C('A'),C('B',{decision:'no_employee_charge'}),C('D'),C('E'),C('F')]};
 const L=(id,o)=>({id,share:50,shortage:30,remainder:40,finished:true,difference:90,cashier:'موظف',mine:false,status:null,...o});t.list=[L('A'),L('B',{status:'pending',finished:false}),L('D',{status:'approved'}),L('E',{mine:true})];
 b.innerHTML=w.SSMPDFinanceControls.panel('cases',d,h);await w.SSMPDCaseSettleFill(b,'cases');await tick();const art=id=>b.querySelector('[data-cs-case="'+id+'"]'),line=id=>art(id).querySelector('[data-cs-ppr]');
 assert.equal(line('F'),null);assert.match(line('A').textContent,/منها فلوس منصات محدش استلمها: 50 ج\.م/);assert.match(line('B').textContent,/مستنية موافقة/);assert.equal(art('B').querySelector('[data-fin-action="case-settle"],[data-fin-action="case-reopen"]'),null,'nothing to settle or reopen while it waits');assert.match(line('D').textContent,/رجعت لظرف المنصات/);
 for(const id of['B','D','E'])assert.equal(line(id).querySelector('button'),null);assert(art('A').querySelector('[data-fin-action="case-reopen"]'));
 const go=async()=>{line('A').querySelector('[data-cs-ppr-go]').click();await tick();return t.d.querySelector('[data-ppr]');};
 m=await go();m.querySelector('[data-ppr-back]').click();assert.equal(t.d.querySelector('[data-ppr]'),null,'رجوع closes');m=await go();assert.match(m.textContent,/عجز قديم/);m.querySelector('[data-ppr-send]').click();assert.equal(t.last(),undefined);assert.match(m.querySelector('[data-ppr-err]').textContent,/اكتب السبب/);
 m.querySelector('input').value='ظرف قديم';m.querySelector('[data-ppr-send]').click();await tick();assert.deepEqual([t.last()[1].p_action,t.last()[1].p],['request',{id:'A',note:'ظرف قديم'}]);assert(t.last()[1].p_token);assert.match(line('A').textContent,/مستنية موافقة/);assert.equal(art('A').querySelector('[data-fin-action="case-reopen"]'),null);
 console.log('platform surplus repair (screens): ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
