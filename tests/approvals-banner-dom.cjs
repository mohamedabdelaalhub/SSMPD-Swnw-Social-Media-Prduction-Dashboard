// ci:fast
// «طلبات مستنية موافقتك» (owner 2026-12-02 «موافق على شريط الموافقات بالصوت»): real roles. Financial manager and the reviewer
// (accountant) see the sticky bar under the tabs on ANY screen, the orange count on the bell and the window (✕ / Esc / outside);
// «اعتماد» / «رفض» go to the EXISTING RPCs with a mandatory note and the item disappears; own requests show without «اعتماد»;
// a new request (count goes up) plays «notify» once + a toast, a refresh with the same count is silent; reception and customer
// service see nothing. Sample data only.
const fs=require('fs'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const inbox=fs.readFileSync('assets/js/today/today-review-inbox.js','utf8'),banner=fs.readFileSync('assets/js/approvals-banner.js','utf8');
const WS='11111111-1111-4111-8111-111111111111',ago=m=>new Date(Date.now()-m*60000).toISOString();
const fixture=()=>({visible:true,can_review:true,treasury:{configured:false},shifts:[],open_shifts:[],handovers:[],
 requests:[{source:'rx_request',id:'q1',kind:'service_void',visit_void:true,amount:1000,reason:'المريض ما دخلش',by:'منار',at:ago(120),mine:false,visit_no:281,patient:'مريض تجريبي',rpc:'clinic_reception_command',action:'request_review',workspace_id:WS},
  {source:'rx_discount',id:'q2',percent:30,amount:150,by:'مازن',at:ago(40),mine:false,patient:'مريض تجريبي',service:'فراكشنال',rpc:'clinic_reception_command',action:'discount_review',workspace_id:WS},
  {source:'rx_request',id:'q4',kind:'refund',amount:50,reason:'طلبي',by:'أنا',at:ago(5),mine:true,rpc:'clinic_reception_command',action:'request_review',workspace_id:WS}],counts:{total:3}});
const tick=ms=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><header><div style="position:relative"><button id="notif-bell-btn">🔔</button></div></header><div id="tabs-bar"><button class="tab-btn" data-tab="leads">الليدز</button></div><main><h2>شاشة الليدز</h2></main></body></html>',{runScripts:'outside-only',url:'https://ssmpd.test/'});
 const w=dom.window,calls=[],sounds=[],toasts=[];let current=data;
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:(m,k)=>toasts.push([m,k]),error:()=>{}};
 w.SSMPDMotion={sound:{notify:()=>sounds.push('notify')}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:current,error:null});return Promise.resolve({data:'ok',error:null});}}};
 w.eval(inbox);w.eval(banner);await tick(80);w.SSMPDApprovalsBanner.tick();
 return {w,d:w.document,calls,sounds,toasts,set:v=>{current=v;}};
}
(async()=>{
 for(const role of ['financial_manager','accountant']){
  const t=await run(role,fixture()),d=t.d;
  // bar under the tabs on a non-reception screen
  const bar=d.querySelector('[data-apb-bar]');assert.ok(bar,role+': bar shown');assert.equal(bar.previousElementSibling.id,'tabs-bar','under the tabs');
  const FM=role==='financial_manager',N=FM?'2':'1';
  assert.equal(bar.querySelector('.apb-n').textContent,N,'only what this role can decide (own request and, for the reviewer, finance-only kinds not counted)');assert.match(bar.textContent,FM?/طلبين مستنيين موافقتك/:/طلب مستني موافقتك/);assert.match(bar.textContent,FM?/أقدمها من ساعتين/:/أقدمها من 40 دقيقة/);
  // bell count, the bell itself untouched
  const bb=d.querySelector('[data-apb-bell]');assert.ok(bb&&bb.textContent===N,role+': bell count');assert.equal(bb.parentNode,d.getElementById('notif-bell-btn').parentNode);
  // window from the bar: cards, ✕
  bar.querySelector('[data-apb-open]').click();await tick();let m=d.querySelector('[data-apb-modal]');assert.ok(m,'window opens');
  assert.match(m.querySelector('[data-apb-title]').textContent,new RegExp('طلبات مستنية موافقتك \\('+N+'\\)'));
  assert.equal(m.querySelectorAll('[data-apb-item]').length,3);assert.match(m.textContent,FM?/طلبك — لازم حد تاني يعتمده/:/للمدير المالي أو الإدارة بس/);
  m.querySelector('[data-apb-close]').click();assert.equal(d.querySelector('[data-apb-modal]'),null,'✕ closes');
  // window from the bell; Esc closes
  bb.click();await tick();assert.ok(d.querySelector('[data-apb-modal]'));d.dispatchEvent(new t.w.KeyboardEvent('keydown',{key:'Escape'}));assert.equal(d.querySelector('[data-apb-modal]'),null,'Esc closes');
  // approve q1 with a note → the EXISTING rpc
  bar.querySelector('[data-apb-open]').click();await tick();m=d.querySelector('[data-apb-modal]');
  const A=FM?'q1':'q2';const ok=[...m.querySelectorAll('[data-tri-do="approve"]')].find(b=>new RegExp(A).test(b.getAttribute('data-tri-key')));ok.click();await tick();
  let f=d.querySelector('.tri-modal form');f.elements.note.value='x';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();assert.ok(d.querySelector('.tri-modal [data-tri-err]:not([hidden])'),'note required');
  t.set(Object.assign(fixture(),{requests:fixture().requests.filter(r=>r.id!==A)}));
  f.elements.note.value='راجعت الزيارة';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick(80);
  const call=t.calls.find(c=>c[0]==='clinic_reception_command'&&JSON.stringify(c[1]).includes('"'+A+'"'));assert.ok(call,'approve sent to clinic_reception_command');assert.ok(JSON.stringify(call[1]).includes('true'),'approve=true');
  t.w.SSMPDApprovalsBanner.tick();await tick();assert.equal(m.querySelectorAll('[data-apb-item]').length,2,'decided item gone from the window');
  if(FM){assert.equal(d.querySelector('[data-apb-bar] .apb-n').textContent,'1','count went down');
  // reject q2 with a note
  const no=[...m.querySelectorAll('[data-tri-do="reject"]')].find(b=>/q2/.test(b.getAttribute('data-tri-key')));no.click();await tick();
  f=d.querySelector('.tri-modal form');t.set(Object.assign(fixture(),{requests:fixture().requests.filter(r=>r.id==='q4')}));f.elements.note.value='الخصم كبير';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick(80);
  const rj=t.calls.find(c=>c[0]==='clinic_reception_command'&&JSON.stringify(c[1]).includes('"q2"'));assert.ok(rj,'reject sent');assert.ok(JSON.stringify(rj[1]).includes('false'),'approve=false');}
  t.w.SSMPDApprovalsBanner.tick();await tick();assert.equal(d.querySelector('[data-apb-bar]'),null,'bar gone at 0 (own request only)');assert.equal(d.querySelector('[data-apb-bell]'),null,'bell count gone');
  // sound: only when the count goes UP; same count again = silent
  const before=t.sounds.length;t.set(fixture());await t.w.SSMPDReviewInbox.load(true);t.w.SSMPDApprovalsBanner.tick();
  assert.equal(t.sounds.length,before+1,'notify once on new requests');assert.ok(t.toasts.some(x=>/مستنية موافقتك|مستني موافقتك/.test(x[0])));
  await t.w.SSMPDReviewInbox.load(true);t.w.SSMPDApprovalsBanner.tick();t.w.SSMPDApprovalsBanner.tick();assert.equal(t.sounds.length,before+1,'refresh with the same count is silent');
  t.w.SSMPDApprovalsBanner.stop();t.w.SSMPDReviewInbox.stop();
 }
 for(const role of ['reception','customer_service']){
  const t=await run(role,fixture());assert.equal(t.d.querySelector('[data-apb-bar]'),null,role+': no bar');assert.equal(t.d.querySelector('[data-apb-bell]'),null,role+': no bell count');assert.equal(t.sounds.length,0);
  t.w.SSMPDApprovalsBanner.stop();t.w.SSMPDReviewInbox.stop();
 }
 const html=fs.readFileSync('index.html','utf8');assert.ok(html.indexOf('today-review-inbox.js')<html.indexOf('approvals-banner.js'),'loaded after the inbox');
 console.log('PASS approvals banner: financial manager + reviewer see bar/bell/window (✕, Esc), approve/reject via the existing RPCs with a note, count drops, bar gone at 0, «notify» only when the count rises; reception / customer service see nothing.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
