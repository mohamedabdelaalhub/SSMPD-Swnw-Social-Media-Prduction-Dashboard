// ci:fast
// «رصيد الطبيب بعد التسويات» in Swnw Calm (owner 2026-12-13 «الجدول طويل جداً»): same rows and numbers — totals, search (Arabic-friendly),
// chips, debts first then dues, zero balances one chip away (never dropped), the first 12 then «عرض الكل».
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<body><div id="b"></div></body>',{runScripts:'outside-only'}),w=dom.window,d=w.document;
w.SSMPDFinanceControls={panel(){return '';},act(){},due(){},ledger(){}};w.SSMPDMoney={format:n=>Number(n).toLocaleString('en-US',{maximumFractionDigits:2})};
w.eval(fs.readFileSync('assets/js/finance/finance-doctors.js','utf8'));
const esc=v=>String(v==null?'':v).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const h={esc,money:w.SSMPDMoney.format,btn:()=>'',table:()=>'<table></table>'};
const bal=[12450,8300,0,-1250,4500,0,22100,980,0,-3400,6700,1500,0,15250.5,0,2300,-450,7800,0,3100,0,9400,560,0,-120,4100,0,11200];
const rows=bal.map((b,i)=>({doctor_name:i===4?'د. كريم عادل':'د. طبيب '+(i+1),doctor_key:'DR-'+String(i+1).padStart(3,'0'),balance:b}));
(async()=>{
const b=d.getElementById('b');b.innerHTML=w.SSMPDDoctorContractsKit.lowerSections({can_review:true,doctor_balances:rows,doctor_allocations:[],doctor_payouts:[]},h);
await new Promise(r=>setTimeout(r,20));
const box=b.querySelector('[data-dbal]');assert.ok(box,'calm balances block');assert.ok(box.classList.contains('calm'),'uses the calm style');
assert.ok([...b.querySelectorAll('h4')].some(x=>x.textContent==='رصيد الطبيب بعد التسويات'),'title kept');
const all=[...box.querySelectorAll('[data-dbal-row]')];assert.equal(all.length,28,'every doctor kept (nothing dropped)');
const vis=()=>[...box.querySelectorAll('[data-dbal-row]')].filter(r=>!r.hidden);
const sum=box.querySelector('.dbal-hk').textContent;assert.match(box.querySelector('.dbal-hk .hk-n b').textContent,/^110,240\.5$/,'hero = sum of dues');assert.match(sum,/-5,220/,'sum of debts');assert.match(sum,/105,020\.5/,'net after debts');assert.equal(box.querySelectorAll('.dbal-hk .hk-s').length,4,'4 supporting numbers');assert.match(box.querySelector('.dbal-hk .hk-s.is-zero').textContent,/9/,'zero count');
// default: non-zero only, first 12, debts first (largest first)
assert.equal(vis().length,12,'first page of 12');assert.ok(vis().every(r=>r.dataset.k!=='zero'),'zeros hidden by default');
assert.equal(vis()[0].dataset.k,'neg');assert.match(vis()[0].textContent,/-3,400/,'largest debt first');
const more=box.querySelector('[data-dbal-more]');assert.equal(more.hidden,false);assert.equal(more.textContent,'عرض الكل (19)');
more.click();assert.equal(vis().length,19,'«عرض الكل» shows every non-zero balance');assert.equal(more.hidden,true);
// chips
const chip=f=>box.querySelector('[data-dbal-f="'+f+'"]');
chip('zero').click();assert.equal(vis().length,9);assert.ok(vis().every(r=>r.dataset.k==='zero'));assert.equal(chip('zero').getAttribute('aria-pressed'),'true');
chip('neg').click();assert.equal(vis().length,4);chip('pos').click();assert.equal(vis().length,12,'15 dues, paged');
chip('all').click();assert.equal(box.querySelector('[data-dbal-more]').textContent,'عرض الكل (28)');
// search: by code and by name with Arabic-friendly matching (ى/ي، أ/ا), shows every match
const q=box.querySelector('[data-dbal-q]');q.value='DR-014';q.dispatchEvent(new w.Event('input',{bubbles:true}));assert.equal(vis().length,1);assert.match(vis()[0].textContent,/15,250\.5/);
q.value='كريم عادل';q.dispatchEvent(new w.Event('input',{bubbles:true}));assert.equal(vis().length,1);
q.value='اسم مش موجود';q.dispatchEvent(new w.Event('input',{bubbles:true}));assert.equal(vis().length,0);assert.equal(box.querySelector('[data-dbal-none]').hidden,false,'empty message');
// empty list keeps a sentence
b.innerHTML=w.SSMPDDoctorContractsKit.lowerSections({can_review:true,doctor_balances:[],doctor_allocations:[{invoice_reference:'x',doctor_name:'x',terms:{basis:'performed'},original_base:1,original_deduction:0,earned:1}],doctor_payouts:[]},h);
assert.ok(!b.querySelector('[data-dbal-row]'));
console.log('doctor-balances-calm-dom: ok');})().catch(e=>{console.error(e);process.exit(1);});
