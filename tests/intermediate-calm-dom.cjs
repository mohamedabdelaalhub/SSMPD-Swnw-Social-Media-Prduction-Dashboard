// ci:fast
// «الخزينة الوسيطة» in Swnw Calm (owner 2026-12-13): calm root, white tiles with «ج.م», one primary button («سلّم للرئيسية» for the cashier),
// every list in its own card with a count, settings in a card, the windows in the calm look with ✕. Behaviour is covered by intermediate-treasury-dom.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');const tick=(ms=20)=>new Promise(r=>setTimeout(r,ms));
const st={register:{name:'خزينة مريم',cashier:'مريم'},me:{cashier:true,approver:false},shift:{id:'S',mine:true,cash:18450.5,opened_at:'2026-12-06T08:00:00Z'},alert_amount:3000,
 week:{received:42300,received_count:6,waiting_count:1,doctors:12600,electricity:1450,platforms:3200,suppliers:4800,deposited:15000,deposits_pending:2500},
 receipts:[{created_at:'2026-12-12T08:00:00Z',from_name:'دعاء',from_register:'خزينة 1',amount:12400,status:'accepted'}],payouts:[{at:'2026-12-12T09:00:00Z',kind:'electricity',details:'كارت الكهربا',by:'مريم',amount:1450,status:'pending'}],
 deposits:[{at:'2026-12-12T10:00:00Z',method:'instapay',account:'بنك مصر',reference:'IP-1',amount:15000,status:'confirmed'}],reminders:[],
 settings:{alert_amount:3000,templates:[],people:[{id:'A',name:'محمود',wa_id:''}]}};
const w=new JSDOM('<div id="host"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document;
w.SSMPDDb={client:{rpc:()=>Promise.resolve({data:st})}};w.SSMPDToast={show(){}};w.SSMPDMoney={format:n=>Number(n||0).toLocaleString('en-US')};
w.SSMPDFinanceControls={panel:()=>'',act(){},due(){},ledger(){}};w.eval(fs.readFileSync('assets/js/finance/finance-intermediate.js','utf8'));
(async()=>{const box=d.getElementById('host');await w.SSMPDFinanceIntermediate.load(box);
 assert.ok(box.querySelector('[data-int-ready]').classList.contains('calm'),'calm root');
 const hero=box.querySelector('.int-hk');assert.ok(hero,'hero block (owner 2026-12-13)');assert.equal(hero.querySelector('.hk-n b').textContent,'18,450.5','hero = cash in the treasury');assert.equal(hero.querySelector('.hk-n em').textContent,'ج.م');assert.match(hero.querySelector('.hk-chip').textContent,/صافي الأسبوع\s*\+5,250\s*ج\.م/,'net week = received − paid − deposited');assert.equal(hero.querySelectorAll('.hk-s').length,4,'4 supporting numbers');assert.match(hero.querySelector('.hk-key').textContent,/أطباء\s*12,600/,'spend split');
 assert.equal(box.querySelectorAll('.calm-btn.primary').length,1,'one primary button');assert.ok(box.querySelector('.calm-btn.primary[data-int-main]'),'primary = سلّم للرئيسية');
 const cards=[...box.querySelectorAll('section.int-card h4')].map(h=>h.textContent.replace(/\s+/g,' ').trim());
 assert.deepEqual(cards,['الاستلامات 1','المصروفات 1','التوريد للبنك 1','التذكيرات (التلات والأربعاء) 0'],'each list in a card with its count');
 assert.ok(box.querySelector('form.int-card[data-int-settings]'),'settings card');
 for(const a of ['csv','deposit','main','back','doctor','elec','supplier','platform'])assert.ok(box.querySelector('[data-int-'+a+']'),'button kept: '+a);
 box.querySelector('[data-int-elec]').click();const m=d.querySelector('.int-modal.calm');assert.ok(m,'calm window');assert.ok(m.querySelector('.calm-btn.primary[type=submit]'));
 m.querySelector('.modal-close[data-int-close]').click();assert.ok(!d.querySelector('.int-modal'),'✕ closes');
 console.log('intermediate-calm-dom: ok');})().catch(e=>{console.error(e);process.exit(1);});
