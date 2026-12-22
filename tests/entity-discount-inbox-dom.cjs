// ci:fast
// «للمراجعة النهاردة»: a direct discount waiting for approval (20261222100000_entity_kinds) as the financial manager and the general manager:
// title / subject, «تفاصيل», «اعتماد» and «رفض» → contracting_entity_kinds_command, ✕ closes, the maker's own row has no buttons, English digits.
const {JSDOM}=require('jsdom'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const read=f=>fs.readFileSync(path.join(__dirname,'..',f),'utf8'),src=read('assets/js/today/today-review-inbox.js'),ID='6e5f0000-0000-4000-8000-0000000040ed',K='[data-tri-item="entity_discount:'+ID+'"]';
const row=o=>({source:'entity_discount',kind:'all',id:ID,entity:'شامل تجربة',entity_type:'مركز',percent:40,excluded:2,from:'2027-01-01',to:'2027-12-31',by:'مدير تعاقدات تجربة',at:new Date().toISOString(),reason:null,amount:null,mine:false,approve_blocked:null,note_required:false,rpc:'contracting_entity_kinds_command',action:'review',...o});
const tick=ms=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,o){const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://x.test/'});
 const w=dom.window,calls=[];w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show(){},error(){}};
 const data={visible:true,can_review:true,shifts:[],open_shifts:[],handovers:[],requests:[row(o)],counts:{requests:1,total:1}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);return Promise.resolve({data:n==='clinic_review_inbox'?data:{status:'active'},error:null});}}};
 w.eval(read('assets/js/money-format.js'));w.eval(src);await tick();
 for(const s of ['[data-tri-fold-toggle]','[data-tri-grp="requests"]']){const b=w.document.querySelector(s);if(b&&b.getAttribute('aria-expanded')==='false'){b.click();await tick();}}
 return {w,d:w.document,calls};}
async function submit(t,note){const f=t.d.querySelector('.tri-modal form');if(f.elements.note)f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();}
const last=t=>t.calls.filter(c=>c[0]==='contracting_entity_kinds_command').pop();
(async()=>{
 for(const role of ['financial_manager','general_manager']){
  let t=await run(role);const el=t.d.querySelector(K),tx=el&&el.textContent.replace(/[\u2066\u2069]/g,'');assert.ok(el,role+': listed');assert.doesNotMatch(t.d.body.textContent,/نوع طلب غير معروف/);assert.doesNotMatch(tx,/[٠-٩]/);
  assert.match(tx,/خصم جهة 40٪ — شامل تجربة/);assert.match(tx,/مركز · كل الخدمات ماعدا 2 · من 2027-01-01 لحد 2027-12-31/);
  el.querySelector('[data-tri-details]').click();assert.match(t.d.querySelector(K).textContent,/يظهر الخصم للاستقبال/);
  t.d.querySelector(K+' [data-tri-do="approve"]').click();t.d.querySelector('.tri-modal [data-tri-x]').click();assert.ok(!t.d.querySelector('.tri-modal'),'✕ closes');
  t.d.querySelector(K+' [data-tri-do="approve"]').click();await submit(t,'تمام');assert.deepEqual(last(t)[1],{p_action:'approve',p_payload:{term_id:ID,note:'تمام'}});
  t=await run(role);t.d.querySelector(K+' [data-tri-do="reject"]').click();await submit(t,'النسبة عالية');assert.deepEqual(last(t)[1],{p_action:'reject',p_payload:{term_id:ID,note:'النسبة عالية'}});}
 const own=(await run('contract_manager',{mine:true})).d.querySelector(K);if(own)assert.ok(!own.querySelector('[data-tri-do]'),'own row: no buttons');
 console.log('PASS entity discount in «للمراجعة النهاردة»: FM / GM approve + reject with note, details, ✕, own row, digits');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
