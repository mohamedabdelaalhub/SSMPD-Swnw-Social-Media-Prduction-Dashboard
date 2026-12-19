// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — finance batch 2a (mig 20261219370000): supplier discount, drawer-float refill, platform
// audit, partner move, employee debt, debt reschedule, inter-branch move. The financial manager approves / rejects each from the inbox and
// each goes to its EXISTING RPC with the payload its own screen sends (keys ok / approve, p / p_payload, token); a blocked row shows only
// «رفض» and the reason; the maker's own row has no buttons; ✕ closes the window (rule 10); English digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){const b={at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:false};return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[],
 requests:[
  {...b,source:'supplier_discount',kind:'supplier_discount',id:'sd1',amount:450,supplier:'مورد الأدوية',month:'2026-11-01',percent:3},
  {...b,source:'float_refill',kind:'main',id:'fr1',amount:800,float:'عهدة درج الاستقبال',register:'الخزينة الرئيسية'},
  {...b,source:'float_refill',kind:'shift',id:'fr2',amount:300,float:'عهدة درج الاستقبال',register:'خزنة الاستقبال',approve_blocked:'رصيد العهدة اتغيّر من وقت الطلب — اعمل طلب جديد'},
  {...b,source:'platform_audit',kind:'platform_audit',id:'pa1',amount:1200,party:'فيزيتا',from_month:'2026-11-01',to_month:'2026-11-01',ours:1300,theirs:1200},
  {...b,source:'partner_move',kind:'withdrawal',id:'pm1',amount:5000,partner:'الشريك أ',method:'bank',reference:'TR-9'},
  {...b,source:'employee_debt',kind:'service',id:'ed1',amount:600,employee:'موظف تجريبي',months:3},
  {...b,source:'debt_change',kind:'postpone',id:'dc1',amount:600,employee:'موظف تجريبي'},
  {...b,source:'interbranch',kind:'interbranch',id:'ib1',amount:2000,from:'الفرع الأول',to:'الفرع الثاني',evidence:'إيصال 7'},
  {...b,source:'employee_debt',kind:'convert',id:'ed2',amount:100,employee:'موظف آخر',months:1,mine:true,by:'أنا'}],
 counts:{requests:8,total:8}};}
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];let current=data;
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:current,error:null});return Promise.resolve({data:{ok:true},error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls,set:v=>{current=v;}};
}
async function submit(t,note){const f=t.d.querySelector('.tri-modal form');f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();}
const item=(t,k)=>t.d.querySelector('[data-tri-item="'+k+'"]');
const last=(t,n)=>t.calls.filter(c=>c[0]===n).pop();
const EXP={
 'supplier_discount:sd1':[/خصم مورد شهري/,/مورد الأدوية · 2026-11 · 3%/,'clinic_finance_supplier_discount',(ok,n)=>({p_action:'review',p_payload:{id:'sd1',approve:ok,note:n}})],
 'float_refill:fr1':[/تزويد عهدة الدرج — من الخزينة الرئيسية/,/عهدة درج الاستقبال · الخزينة الرئيسية/,'clinic_finance_drawer_float',(ok,n)=>({p_action:'refill_decide',p:{id:'fr1',approve:ok,note:n},p_token:null})],
 'platform_audit:pa1':[/مراجعة منصة — فيزيتا/,/2026-11 · رقمنا 1,300 · رقمهم 1,200/,'clinic_finance_month_end',(ok,n)=>({p_action:'audit_review',p:{id:'pa1',ok,note:n}})],
 'partner_move:pm1':[/سحب شريك — الشريك أ/,/بنك · TR-9/,'clinic_finance_partner',(ok,n)=>({p_action:'review',p:{id:'pm1',ok,note:n}})],
 'employee_debt:ed1':[/على حساب الموظف/,/موظف تجريبي · 3 أقساط/,'clinic_finance_employee_debt',(ok,n)=>({p_action:'review',p:{id:'ed1',ok,note:n}})],
 'debt_change:dc1':[/تأجيل أقساط موظف/,/موظف تجريبي/,'clinic_finance_employee_debt_change',(ok,n)=>({p_action:'review',p:{id:'dc1',ok,note:n}})]};
(async()=>{
 let t=await run('financial_manager',fixture());
 const reqs=t.d.querySelector('[data-tri-grp-sec="requests"]');assert(reqs,'requests group');
 assert(!/نوع طلب غير معروف/.test(t.d.body.textContent));assert(!/[٠-٩]/.test(reqs.textContent),'English digits');
 for(const [k,[ti,su]] of Object.entries(EXP)){const el=item(t,k);assert(el,k+' listed');assert.match(el.textContent,ti,k+' title');assert.match(el.textContent,su,k+' subject');}
 assert.match(item(t,'interbranch:ib1').textContent,/تحويل بين الفروع/);assert.match(item(t,'interbranch:ib1').textContent,/الفرع الأول ← الفرع الثاني · إيصال 7/);
 const fr2=item(t,'float_refill:fr2');assert(!fr2.querySelector('[data-tri-do="approve"]'),'blocked: no approve');assert.match(fr2.querySelector('[data-tri-blocked]').textContent,/رصيد العهدة/);assert(fr2.querySelector('[data-tri-do="reject"]'));
 const ed2=item(t,'employee_debt:ed2');assert(!ed2.querySelector('[data-tri-do]')&&/لازم حد تاني/.test(ed2.textContent),'own row: no buttons');
 // ✕ (rule 10) + effect text
 item(t,'partner_move:pm1').querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/اللي هيحصل: عند الاعتماد يُقيَّد المبلغ على جاري الشريك/);
 t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 // approve each → its RPC
 for(const [k,[,,rpcName,args]] of Object.entries(EXP)){
  t=await run('financial_manager',fixture());item(t,k).querySelector('[data-tri-do="approve"]').click();await submit(t,'راجعت المستند');
  assert.deepEqual(last(t,rpcName)[1],args(true,'راجعت المستند'),k+' approve');
  t=await run('financial_manager',fixture());item(t,k).querySelector('[data-tri-do="reject"]').click();await submit(t,'ناقص مستند');
  assert.deepEqual(last(t,rpcName)[1],args(false,'ناقص مستند'),k+' reject');}
 // inter-branch: two actions + a token
 t=await run('financial_manager',fixture());item(t,'interbranch:ib1').querySelector('[data-tri-do="approve"]').click();await submit(t,'تمام');
 let c=last(t,'clinic_finance_interbranch')[1];assert.equal(c.p_action,'approve');assert.deepEqual(c.p_payload,{id:'ib1',note:'تمام'});assert.match(c.p_token,/^[0-9a-f-]{36}$/);
 t=await run('financial_manager',fixture());item(t,'interbranch:ib1').querySelector('[data-tri-do="reject"]').click();await submit(t,'مفيش إيصال');
 c=last(t,'clinic_finance_interbranch')[1];assert.equal(c.p_action,'reject');assert.deepEqual(c.p_payload,{id:'ib1',note:'مفيش إيصال'});
 // blocked refill: reject goes through
 t=await run('financial_manager',fixture());item(t,'float_refill:fr2').querySelector('[data-tri-do="reject"]').click();await submit(t,'الرصيد اتغير');
 assert.deepEqual(last(t,'clinic_finance_drawer_float')[1],{p_action:'refill_decide',p:{id:'fr2',approve:false,note:'الرصيد اتغير'},p_token:null});
 console.log('PASS inbox finance 2a: 7 sources titled, approve / reject to each existing RPC with its own payload, blocked → «رفض» only, own row, ✕, digits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
