// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — finance batch 3 (mig 20261219390000): price list, custom package, exceptional discount /
// doctor waiver on a line, permanent waiver term. The approver approves / rejects each and it goes to its EXISTING RPC with the payload its
// own screen sends (workspace of the row; decision active|rejected + review_note for price lists); a super-admin approval of a doctor waiver
// asks for the doctor's confirmation reference (5+ characters) and sends it as confirm_ref; blocked → «رفض» only; own row no buttons; no
// amount on list / term rows; ✕ (rule 10); English digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){const b={at:now(),by:'المحاسب',mine:false,approve_blocked:null,note_required:true};return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[],
 requests:[
  {...b,source:'price_list',kind:'offer',id:'pl1',amount:null,name:'عروض رأس السنة',version:1,valid_from:'2026-12-19',valid_to:'2027-01-15',items:1100,mine:false},
  {...b,source:'price_list',kind:'center',id:'pl2',amount:null,name:'لائحة جهة',version:2,contract:true,entity:'شركة تجريبية',valid_from:'2027-01-01',valid_to:'2027-12-31',items:40,approve_blocked:'دفعات استيراد لسه مسودة — ضمها أو استبعدها من شاشة اللائحة الأول'},
  {...b,source:'custom_package',kind:'custom_package',id:'cp1',workspace_id:'ws1',amount:2400,service:'ليزر إزالة شعر',doctor:'د. تجريبي',visits:6,price_per_visit:400,list_price:500,off_percent:20,upfront_discount:0,file_no:'F-12'},
  {...b,source:'line_relief',kind:'discount',id:'lr1',workspace_id:'ws1',amount:150,percent:30,gross:500,service:'كشف جلدية',file_no:'F-12'},
  {...b,source:'line_relief',kind:'waiver',id:'lr2',workspace_id:'ws1',amount:100,percent:20,gross:500,service:'كشف جلدية',doctor:'د. تجريبي',confirm_ref_required:true},
  {...b,source:'waiver_term',kind:'waiver_term',id:'wt1',workspace_id:'wslive',amount:null,doctor:'د. تجريبي',service:'كشف متابعة',valid_from:'2027-01-01'},
  {...b,source:'custom_package',kind:'custom_package',id:'cp2',workspace_id:'ws1',amount:900,service:'تقشير',doctor:'د. آخر',visits:3,price_per_visit:300,list_price:300,off_percent:0,upfront_discount:0,mine:true,by:'أنا'}],
 counts:{requests:6,total:6}};}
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
 'price_list:pl1':[/اعتماد عرض أسعار — عروض رأس السنة/,/إصدار 1 · 2026-12-19 ← 2027-01-15 · 1100 بند/,'price_lists_command',(ok,n,c)=>assert.deepEqual(c,{p_action:'review',p_payload:{id:'pl1',decision:ok?'active':'rejected',review_note:n}})],
 'custom_package:cp1':[/باكج مخصوص — ليزر إزالة شعر/,/د. تجريبي · 6 زيارة × 400 · خصم 20% · ملف F-12/,'clinic_reception_custom_package',(ok,n,c)=>assert.deepEqual(c,{p_workspace:'ws1',p_action:'review',p_payload:{id:'cp1',approve:ok,note:n}})],
 'line_relief:lr1':[/خصم استثنائي 30%/,/كشف جلدية · ملف F-12 · قيمة الخدمة 500/,'clinic_reception_line_relief',(ok,n,c)=>assert.deepEqual(c,{p_workspace:'ws1',p_action:'decide',p_payload:{id:'lr1',approve:ok,note:n},p_token:null})],
 'waiver_term:wt1':[/تنازل دائم في عقد طبيب — د. تجريبي/,/كشف متابعة · من 2027-01-01/,'clinic_reception_line_relief',(ok,n,c)=>assert.deepEqual(c,{p_workspace:'wslive',p_action:'term_decide',p_payload:{id:'wt1',approve:ok,note:n},p_token:null})]};
(async()=>{
 let t=await run('super_admin',fixture());
 const reqs=t.d.querySelector('[data-tri-grp-sec="requests"]');assert(reqs,'requests group');
 assert(!/نوع طلب غير معروف/.test(t.d.body.textContent));assert(!/[٠-٩]/.test(reqs.textContent),'English digits');
 for(const [k,[ti,su]] of Object.entries(EXP)){const el=item(t,k);assert(el,k+' listed');assert.match(el.textContent,ti,k+' title');assert.match(el.textContent,su,k+' subject');}
 assert(!item(t,'price_list:pl1').querySelector('.tri-amt'),'list row: no amount');assert(!item(t,'waiver_term:wt1').querySelector('.tri-amt'),'term row: no amount');
 const pl2=item(t,'price_list:pl2');assert.match(pl2.textContent,/اعتماد لائحة جهة — لائحة جهة/);assert.match(pl2.textContent,/شركة تجريبية/);
 assert(!pl2.querySelector('[data-tri-do="approve"]'));assert.match(pl2.querySelector('[data-tri-blocked]').textContent,/دفعات استيراد/);assert(pl2.querySelector('[data-tri-do="reject"]'));
 const own=item(t,'custom_package:cp2');assert(!own.querySelector('[data-tri-do]')&&/لازم حد تاني/.test(own.textContent),'own row: no buttons');
 item(t,'price_list:pl1').querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/اللي هيحصل: عند الاعتماد تصبح اللائحة سارية/);
 assert(!t.d.querySelector('.tri-modal [data-tri-confirm-ref]'),'no confirm-ref field on other rows');
 t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 for(const [k,[,,rpcName,check]] of Object.entries(EXP)){
  t=await run('super_admin',fixture());item(t,k).querySelector('[data-tri-do="approve"]').click();await submit(t,'راجعت البنود');check(true,'راجعت البنود',last(t,rpcName)[1]);
  t=await run('super_admin',fixture());item(t,k).querySelector('[data-tri-do="reject"]').click();await submit(t,'ناقص مستند');check(false,'ناقص مستند',last(t,rpcName)[1]);}
 // doctor waiver approved by the super admin: the confirmation reference is asked, refused under 5 characters, then sent as confirm_ref
 t=await run('super_admin',fixture());item(t,'line_relief:lr2').querySelector('[data-tri-do="approve"]').click();
 const ref=t.d.querySelector('.tri-modal [data-tri-confirm-ref]');assert(ref,'confirm-ref field shown');assert.match(t.d.querySelector('.tri-modal').textContent,/مرجع تأكيد الطبيب/);
 ref.value='123';ref.dispatchEvent(new t.w.Event('input'));await submit(t,'الطبيب وافق');
 assert(!last(t,'clinic_reception_line_relief'),'short reference: nothing sent');assert.match(t.d.querySelector('.tri-modal [data-tri-err]').textContent,/مرجع تأكيد الطبيب/);
 ref.value='WA-2026-55';ref.dispatchEvent(new t.w.Event('input'));t.d.querySelector('.tri-modal form').dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 assert.deepEqual(last(t,'clinic_reception_line_relief')[1],{p_workspace:'ws1',p_action:'decide',p_payload:{id:'lr2',approve:true,note:'الطبيب وافق',confirm_ref:'WA-2026-55'},p_token:null});
 // rejecting the waiver needs no reference
 t=await run('super_admin',fixture());item(t,'line_relief:lr2').querySelector('[data-tri-do="reject"]').click();assert(!t.d.querySelector('.tri-modal [data-tri-confirm-ref]'));await submit(t,'الطبيب لم يؤكد');
 assert.deepEqual(last(t,'clinic_reception_line_relief')[1],{p_workspace:'ws1',p_action:'decide',p_payload:{id:'lr2',approve:false,note:'الطبيب لم يؤكد'},p_token:null});
 console.log('PASS inbox finance 3: price list / custom package / line relief / waiver term titled, approve / reject to each existing RPC with its own payload, confirm_ref for a super-admin doctor waiver, blocked → «رفض» only, own row, no amount on list rows, ✕, digits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
