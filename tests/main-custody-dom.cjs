// «استلام عهدة الخزينة الرئيسية» on the main-treasury box (owner 2026-11-30, mockup main-custody-handover.html; mig 20261130320000).
// As the SUPER ADMIN (owner) while the financial manager holds the main treasury: «استلم العهدة منه» → count form with ✕ / «رجوع» (rule 10),
// live total + difference vs the book, reason required, submit sends clinic_finance_main_custody('take') with counts / reason / note / token;
// then, holding it, «استلم» on a reception handover sends clinic_finance_treasury_command('transfer_review'); the previous holder (FM) sees
// the banner and «تمام» sends 'seen'; an accountant (no custodian) sees no take button; the custody log shows both directions.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<div id="b"></div>',{runScripts:'outside-only',url:'https://x.test/'}),w=dom.window,doc=w.document,errors=[];w.addEventListener('error',e=>errors.push(e.message));
let calls=[],answer={};w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);let v=answer[n];if(typeof v==='function')v=v(a);return Promise.resolve(v instanceof Error?{error:v}:{data:v});}}};
w.eval(fs.readFileSync('assets/js/finance/main-treasury-count.js','utf8'));const M=w.SSMPDMainCount;
const tick=()=>new Promise(r=>setTimeout(r,5)),now=new Date().toISOString();
const count={configured:true,register_id:'R',register:'الخزينة الرئيسية',is_custodian:true,can_review:true,open_shift:{id:'S',opened_at:now,custodian:'أ/محمود',mine:false},
 last_count:null,pending_reviews:0,overdue_reviews:0,pending:[],can_count:false,can_open:false};
const pend=[{id:'T1',amount:1250,at:now,from:'هبة',register:'خزينة استقبال 1',end_of_shift:true,mine:false}];
const log=[{at:now,counted:18320,difference:-130,reason:'vacation',note:'أجازة لحد الخميس',from:'أ/محمود',to:'محمد عبدالعال'}];
(async()=>{
 const box=doc.getElementById('b');
 // ---- super admin, the FM holds it
 answer.clinic_finance_main_count_status=count;
 answer.clinic_finance_main_custody=a=>a.p_action==='status'?{configured:true,is_custodian:true,holder:{id:'fm',mine:false,since:now,name:'أ/محمود',last_activity:now},can_take:true,expected:18450,pending:pend,taken_from_me:[],log:[]}:{};
 await M.mount(box,{});
 const take=box.querySelector('[data-mcu-take]');assert.ok(take,'«استلم العهدة منه» shown');assert.match(box.querySelector('[data-mcu-box]').textContent,/مع أ\/محمود/);
 assert.match(box.querySelector('[data-mcu-box]').textContent,/تسليمات مستنية استلام: 1/);
 assert.equal(box.querySelector('[data-mcu-receive]'),null,'cannot receive while the FM holds it');
 // ✕ closes the form (rule 10)
 take.click();assert.ok(box.querySelector('[data-mcu-take-form]'));box.querySelector('.mcu-x').click();assert.equal(box.querySelector('[data-mcu-take-form]'),null,'✕ closes');
 // «رجوع» closes too
 take.click();[...box.querySelectorAll('[data-mcu-take-form] [data-mc-cancel]')].pop().click();assert.equal(box.querySelector('[data-mcu-take-form]'),null,'رجوع closes');
 // count + reason + note → take
 take.click();const f=box.querySelector('[data-mcu-take-form]');assert.equal(f.querySelectorAll('.mc-den input').length,9);
 f.elements.c_200.value='60';f.elements.c_100.value='48';f.elements.c_50.value='22';f.elements.c_20.value='15';f.elements.c_10.value='12';
 f.dispatchEvent(new w.Event('input',{bubbles:true}));assert.equal(box.querySelector('[data-mc-total]').textContent,'18,320.00');assert.match(box.querySelector('[data-mcu-diff]').textContent,/−130\.00/);
 f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick();assert.match(box.querySelector('[data-mc-status]').textContent,/اختار سبب/,'reason required');
 assert.equal(calls.filter(c=>c[0]==='clinic_finance_main_custody'&&c[1].p_action==='take').length,0);
 f.querySelector('[name=reason][value=vacation]').checked=true;f.elements.note.value='أجازة لحد الخميس';
 answer.clinic_finance_main_custody=a=>a.p_action==='take'?{counted:18320,expected:18450,difference:-130,from:'أ/محمود'}:answer.__st;
 answer.__st={configured:true,is_custodian:true,holder:{id:'me',mine:true,since:now,name:'محمد عبدالعال',last_activity:now},can_take:false,expected:null,pending:pend,taken_from_me:[],log:log};
 f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick();await tick();
 const tk=calls.find(c=>c[0]==='clinic_finance_main_custody'&&c[1].p_action==='take');assert.ok(tk,'take sent');
 assert.equal(JSON.stringify(tk[1].p.counts),JSON.stringify({'200':60,'100':48,'50':22,'20':15,'10':12,'5':0,'1':0,'0.5':0,'0.25':0}));
 assert.equal(tk[1].p.reason,'vacation');assert.equal(tk[1].p.note,'أجازة لحد الخميس');assert.match(tk[1].p_token,/^[0-9a-f-]{36}$/);
 // holding it now: receive the reception handover + the log
 await tick();assert.equal(box.querySelector('[data-mcu-take]'),null);const rc=box.querySelector('[data-mcu-receive]');assert.ok(rc,'«استلم» on the pending handover');
 assert.match(box.querySelector('[data-mcu-pending]').textContent,/هبة — آخر الوردية/);assert.match(box.querySelector('[data-mcu-log]').textContent,/أ\/محمود ← محمد عبدالعال/);
 answer.clinic_finance_treasury_command={id:'T1',status:'approved'};rc.click();await tick();
 const tr=calls.find(c=>c[0]==='clinic_finance_treasury_command');assert.equal(tr[1].p_action,'transfer_review');assert.equal(tr[1].p_payload.id,'T1');assert.equal(tr[1].p_payload.approve,true);assert(tr[1].p_payload.note.length>=3);
 // ---- the FM back: banner until «تمام»
 answer.clinic_finance_main_count_status={...count,can_count:false,open_shift:{...count.open_shift,custodian:'محمد عبدالعال'}};
 answer.clinic_finance_main_custody=a=>a.p_action==='status'?{configured:true,is_custodian:true,holder:{id:'sa',mine:false,since:now,name:'محمد عبدالعال',last_activity:now},can_take:true,expected:18320,pending:[],
   taken_from_me:[{id:'L1',at:now,counted:18320,difference:-130,reason:'vacation',by:'محمد عبدالعال'}],log:log}:{ok:true};
 await M.mount(box,{});const bn=box.querySelector('[data-mcu-banner]');assert.ok(bn);assert.match(bn.textContent,/محمد عبدالعال استلم عهدة الخزينة الرئيسية منك/);assert.match(bn.textContent,/−130/);
 assert.ok(box.querySelector('[data-mcu-take]'),'FM takes it back the same way');
 box.querySelector('[data-mcu-seen]').click();await tick();assert.ok(calls.some(c=>c[0]==='clinic_finance_main_custody'&&c[1].p_action==='seen'));
 // ---- accountant: reviewer, not custodian → no take button
 answer.clinic_finance_main_count_status={...count,is_custodian:false};
 answer.clinic_finance_main_custody={configured:true,is_custodian:false,holder:{id:'fm',mine:false,since:now,name:'أ/محمود'},can_take:false,expected:null,pending:[],taken_from_me:[],log:log};
 await M.mount(box,{});assert.equal(box.querySelector('[data-mcu-take]'),null,'accountant: no take');
 // ---- «شغلي النهارده»: pending handovers while someone else holds it
 const ts=M.tasks({configured:true,pending:[],custody:{can_take:true,holder:{name:'أ/محمود'},pending:pend}});assert(ts.some(t=>/تسليمات مستنية والخزينة الرئيسية مع أ\/محمود/.test(t.title)));
 assert(!/[٠-٩]/.test(box.textContent),'English digits');assert.deepEqual(errors,[]);
 console.log('PASS main custody DOM (super admin / FM / accountant): «استلم العهدة منه» → count with ✕ + رجوع, live total and difference, reason required, take sent (counts/reason/note/token); holding it → «استلم» the reception handover (transfer_review); FM banner until «تمام» (seen) and takes it back; accountant no button; today task; log');
})().catch(e=>{console.error(e);process.exit(1);});
