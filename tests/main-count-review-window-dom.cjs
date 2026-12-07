// ci:fast
// Owner bug 2026-12-07 (screenshot, owner = super admin, «الخزائن والورديات» ← «جرد الخزينة الرئيسية»): «جرد مستني مراجعتك — Dr. Dina Hosni —
// معدود 2,400 · الدفتري 19,173 · فرق −16,773» + «مراجعة» — «لا عارف دا ايه ولا بيفتح». The button now opens a clear window: ✕, what the
// count is in plain Arabic (who counted, counted vs book, short by 16,773), what the review does NOT do (no number changes; the difference
// is already in «فروق الخزينة»), what to do when the count itself was wrong, the result note (required) and «اعتمد المراجعة» →
// clinic_finance_review_shift. Pressed as the super admin who did NOT count; «رجوع» / ✕ / Esc close without saving.
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]})),fs=require('fs'),assert=require('node:assert/strict');
const tick=()=>new Promise(r=>setTimeout(r,5));
(async()=>{
 const dom=new JSDOM('<div id="b"></div>',{runScripts:'outside-only',url:'https://x.test/'}),w=dom.window,doc=w.document,calls=[];
 const st={configured:true,register_id:'R',is_custodian:false,can_review:true,can_count:false,can_open:false,open_shift:{id:'S2',opened_at:'2026-12-06T23:00:30Z',custodian:'Dr. Dina Hosni',mine:false},
  last_count:{at:'2026-12-06T23:00:30Z',by:'Dr. Dina Hosni',counted:2400,expected:19173,difference:-16773},pending_reviews:1,overdue_reviews:0,
  pending:[{id:'d6c847cd',closed_at:'2026-12-06T23:00:30Z',counted:2400,expected:19173,mine:false,by:'Dr. Dina Hosni'}]};
 let fail=null;
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_finance_main_count_status')return Promise.resolve({data:st});
  if(n==='clinic_finance_main_custody')return Promise.resolve({data:{configured:false}});if(n==='clinic_finance_review_shift')return Promise.resolve(fail?{error:{message:fail}}:{data:a.p_shift});return Promise.resolve({data:null});}}};
 w.eval(fs.readFileSync('assets/js/finance/main-treasury-count.js','utf8'));
 const box=doc.getElementById('b');let done=0;await w.SSMPDMainCount.mount(box,{onDone:()=>done++});
 const b=box.querySelector('[data-mc-review="d6c847cd"]');assert.ok(b,'«مراجعة» for the owner (not the counter)');assert.equal(b.textContent,'مراجعة');
 b.click();let m=doc.querySelector('[data-mc-rw]');assert.ok(m,'opens a window');assert.equal(m.getAttribute('role'),'dialog');assert.equal(m.parentNode,doc.body,'on top of the page, not inside the box');
 const what=m.querySelector('[data-mc-rw-what]').textContent;assert.match(what,/Dr\. Dina Hosni/);assert.match(what,/2,400\.00/);assert.match(what,/19,173\.00/);assert.match(what,/ناقص 16,773\.00/);
 assert.match(m.textContent,/مش بتغيّر أي رقم ولا بتشيل الفرق/);assert.match(m.textContent,/فروق الخزينة/);assert.match(m.textContent,/يعيد «جرد الخزينة الرئيسية»/);
 // ✕ / رجوع / Esc close without saving
 m.querySelector('[data-mc-rw-x]').click();assert.equal(doc.querySelector('[data-mc-rw]'),null,'✕');b.click();doc.querySelector('[data-mc-rw-back]').click();assert.equal(doc.querySelector('[data-mc-rw]'),null,'رجوع');
 b.click();doc.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(doc.querySelector('[data-mc-rw]'),null,'Esc');
 assert.ok(!calls.some(c=>c[0]==='clinic_finance_review_shift'),'nothing saved');
 // note required; server error shown; then saves
 b.click();m=doc.querySelector('[data-mc-rw]');const f=m.querySelector('form');f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick();
 assert.match(m.querySelector('[data-mc-rw-err]').textContent,/اكتب نتيجة المراجعة/);assert.ok(!calls.some(c=>c[0]==='clinic_finance_review_shift'));
 f.elements.note.value='الرقم اتكتب غلط وهيتعاد الجرد';fail='لا يمكن مراجعة ورديتك بنفسك';f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick();
 assert.match(m.querySelector('[data-mc-rw-err]').textContent,/ورديتك بنفسك/);assert.equal(f.querySelector('[type=submit]').disabled,false);assert.ok(doc.querySelector('[data-mc-rw]'),'stays open on error');
 fail=null;f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick();
 const rv=calls.filter(c=>c[0]==='clinic_finance_review_shift').pop()[1];assert.equal(rv.p_shift,'d6c847cd');assert.equal(rv.p_note,'الرقم اتكتب غلط وهيتعاد الجرد');
 assert.equal(doc.querySelector('[data-mc-rw]'),null,'closes after saving');assert.equal(done,1,'box reloads');
 console.log('main count review window: ok');
})().catch(e=>{console.error(e);process.exit(1);});
