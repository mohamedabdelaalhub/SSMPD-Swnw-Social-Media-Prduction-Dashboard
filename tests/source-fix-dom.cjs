// ci:fast
// «تصحيح المصدر» (source-fix.js) + the finance inbox decision (today-review-inbox.js, source 'source_fix'). Sample data only.
// Rule 9/10: every button is pressed with the role that uses it (reception requests, financial_manager decides); every window has ✕.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const read=f=>fs.readFileSync(path.join(__dirname,'..','assets','js',f),'utf8');
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
const WS='11111111-1111-4111-8111-111111111111',A1='aaaaaaaa-0000-4000-8000-000000000001',A2='aaaaaaaa-0000-4000-8000-000000000002',A3='aaaaaaaa-0000-4000-8000-000000000003';
function list(canRequest){return {from:'2026-11-01',to:'2026-12-02',can_request:canRequest,can_review:!canRequest,counts:{total:3,suggested:1,pending:1},rows:[
 {appointment_id:A1,visit_no:281,starts_at:'2026-12-01T09:00:00Z',patient:'مريض تجريبي',service:'كشف استشاري',doctor:'د. تجربة',amount:1000,suggestion:null,pending:null,void_pending:true},
 {appointment_id:A2,visit_no:266,starts_at:'2026-11-28T09:00:00Z',patient:'مريض تجريبي 2',service:'كشف',amount:600,suggestion:'vezeeta',suggestion_label:'فيزيتا',pending:null,void_pending:false},
 {appointment_id:A3,visit_no:240,starts_at:'2026-11-21T09:00:00Z',patient:'مريض تجريبي 3',service:'متابعة',amount:300,suggestion:null,pending:{id:'f9',source:'akshef',label:'اكشف'},void_pending:false}]};}
function boot(role,canRequest){
 const dom=new JSDOM('<!doctype html><html><body><section class="rx-tl"><div class="rx-tl-head"><button type="button" class="btn" data-rx-action="book">حجز موعد</button></div>'+
  '<div class="rx-row"><button type="button" class="btn" data-rx-action="book" data-id="p1">حجز موعد</button></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[],toasts=[];
 w.SSMPDAuth={currentAdmin:{id:'u1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:m=>toasts.push(m),error:m=>toasts.push(m)};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);
  if(n==='clinic_reception_source_fix'&&a.p_action==='list')return Promise.resolve({data:list(canRequest),error:null});
  if(n==='clinic_reception_source_fix'&&a.p_action==='request'&&a.p_payload.reason==='server says no')return Promise.resolve({data:null,error:{message:'فيه طلب تصحيح مستني الاعتماد على نفس الزيارة'}});
  return Promise.resolve({data:{id:'f1',status:'pending'},error:null});}}};
 w.eval(read('source-fix.js'));
 return {w,d:w.document,calls,toasts};
}
(async()=>{
 // ---------- reception: entry button, list, filters, search, request ----------
 const t=boot('reception',true),d=t.d;await tick();
 const open=d.querySelectorAll('[data-sf-open]');assert.equal(open.length,1,'one entry button, next to the header «حجز موعد» only (not per patient)');
 assert.equal(open[0].previousElementSibling.getAttribute('data-rx-action'),'book');assert.match(open[0].textContent,/زيارات مصدرها غير معروف/);
 open[0].click();await tick();
 const m=d.querySelector('[data-sf-modal]');assert(m,'list window opens');
 assert.deepEqual(t.calls[0],['clinic_reception_source_fix',{p_workspace:null,p_action:'list',p_payload:{filter:'all',q:'',scope:'unknown'}}]);
 assert.deepEqual([...m.querySelectorAll('.sf-kpi b')].map(b=>b.textContent),['3','1','1'],'counts');
 assert(!/[٠-٩]/.test(m.textContent),'English digits only');
 const r1=m.querySelector(`[data-sf-row="${A1}"]`),r2=m.querySelector(`[data-sf-row="${A2}"]`),r3=m.querySelector(`[data-sf-row="${A3}"]`);
 assert.match(r1.textContent,/#281/);assert.match(r1.textContent,/1,000 جنيه/);assert.match(r1.textContent,/عليها طلب إلغاء مفتوح/);
 assert.equal(r1.querySelector('[data-sf-fix]').textContent,'تصحيح المصدر');
 assert.equal(r2.querySelector('[data-sf-fix]').textContent,'تصحيح ← فيزيتا','Masa suggestion on the button');assert.match(r2.textContent,/ماسا بتقول: فيزيتا/);
 assert(r3.querySelector('button[disabled]')&&r3.textContent.includes('اتبعت')&&r3.textContent.includes('مستني اعتماد: اكشف'),'pending → «اتبعت» disabled');
 // filters + typed search
 m.querySelector('[data-sf-filter="suggested"]').click();await tick();
 assert.deepEqual(t.calls.at(-1)[1].p_payload,{filter:'suggested',q:'',scope:'unknown'});assert.equal(m.querySelector('[data-sf-filter="suggested"]').getAttribute('aria-pressed'),'true');
 m.querySelector('[data-sf-filter="pending"]').click();await tick();assert.equal(t.calls.at(-1)[1].p_payload.filter,'pending');
 m.querySelector('[data-sf-filter="all"]').click();await tick();
 const qi=m.querySelector('[data-sf-q]');qi.value='10452';qi.dispatchEvent(new t.w.Event('input'));await tick(400);
 assert.deepEqual(t.calls.at(-1)[1].p_payload,{filter:'all',q:'10452',scope:'unknown'},'typed search sent');
 // request with the Masa suggestion preselected
 d.querySelector(`[data-sf-row="${A2}"] [data-sf-fix]`).click();
 let rq=d.querySelector('[data-sf-req]');assert(rq,'request window opens');
 assert.equal(rq.querySelector('[data-sf-src="vezeeta"]').getAttribute('aria-pressed'),'true','suggestion preselected');
 assert.match(rq.textContent,/الفاتورة والتحصيل زي ما هم/);
 rq.querySelector('[data-sf-req-close]').click();assert(!d.querySelector('[data-sf-req]'),'✕ closes the request window');assert(d.querySelector('[data-sf-modal]'),'list stays');
 d.querySelector(`[data-sf-row="${A2}"] [data-sf-fix]`).click();d.querySelector('[data-sf-req-back]').click();assert(!d.querySelector('[data-sf-req]'),'«رجوع» closes it');
 // the visit with an open cancel request: no source preset, the warning shows, both fields required
 d.querySelector(`[data-sf-row="${A1}"] [data-sf-fix]`).click();rq=d.querySelector('[data-sf-req]');
 assert.match(rq.textContent,/طلب إلغاء مفتوح/);assert(![...rq.querySelectorAll('[data-sf-src]')].some(b=>b.getAttribute('aria-pressed')==='true'),'no preset');
 const f=rq.querySelector('form'),err=rq.querySelector('[data-sf-req-err]'),n0=t.calls.length;
 f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));assert(!err.hidden&&/اختار المصدر الصح/.test(err.textContent));
 rq.querySelector('[data-sf-src="clinidu"]').click();assert.equal(f.elements.source.value,'clinidu');
 f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));assert(/اكتب السبب/.test(err.textContent));assert.equal(t.calls.length,n0,'nothing sent yet');
 f.elements.reason.value='server says no';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 assert.match(err.textContent,/مستني الاعتماد/,'server refusal shown');assert(d.querySelector('[data-sf-req]'),'window stays open');
 f.elements.reason.value='المريض قال إنه حجز من كلينيدو';f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();
 const req=t.calls.filter(c=>c[1].p_action==='request').at(-1)[1];
 assert.equal(req.p_payload.appointment_id,A1);assert.equal(req.p_payload.source,'clinidu');assert.equal(req.p_payload.reason,'المريض قال إنه حجز من كلينيدو');
 assert(!d.querySelector('[data-sf-req]'),'closed after sending');assert(t.toasts.includes('اتبعت طلب التصحيح للمدير المالي'));
 assert.equal(t.calls.at(-1)[1].p_action,'list','list reloaded');
 // Esc closes the list, ✕ closes it too
 d.dispatchEvent(new t.w.KeyboardEvent('keydown',{key:'Escape'}));assert(!d.querySelector('[data-sf-modal]'),'Esc closes');
 d.querySelector('[data-sf-open]').click();await tick();d.querySelector('[data-sf-close]').click();assert(!d.querySelector('[data-sf-modal]'),'✕ closes the list');
 // ---------- financial manager: sees the list but has no request button (can_request false) ----------
 const fm=boot('financial_manager',false);await tick();fm.d.querySelector('[data-sf-open]').click();await tick();
 assert.equal(fm.d.querySelectorAll('[data-sf-fix]').length,0,'no request button without the reception right');
 // ---------- a role without access: no entry button ----------
 const no=boot('designer',true);await tick();assert.equal(no.d.querySelectorAll('[data-sf-open]').length,0);
 // ---------- the finance inbox: source_fix item approve / reject through clinic_reception_source_fix ----------
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];const item=(id)=>({source:'source_fix',id,kind:'source_fix',workspace_id:WS,amount:1000,visit_no:281,patient:'مريض تجريبي',doctor:'د. تجربة',service:'كشف استشاري',
   from:'unknown',to:'clinidu',from_label:'غير معروف',to_label:'كلينيدو',void_pending:true,reason:'غير معروف ← كلينيدو — المريض قال كلينيدو',by:'مازن',at:new Date().toISOString(),mine:false,rpc:'clinic_reception_source_fix'});
 let cur={visible:true,can_review:true,treasury:null,shifts:[],open_shifts:[],handovers:[],requests:[item('s1'),item('s2')],counts:{requests:2,total:2}};
 w.SSMPDAuth={currentAdmin:{id:'fm',role:'financial_manager'}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:cur,error:null});return Promise.resolve({data:{status:'approved'},error:null});}}};
 w.eval(read('today/today-review-inbox.js'));await tick(80);const D=w.document;
 const grp=D.querySelector('[data-tri-grp="requests"]');if(grp&&grp.getAttribute('aria-expanded')!=='true')grp.click();
 const card=D.querySelector('[data-tri-item="source_fix:s1"]');assert(card,'source fix listed in the inbox');assert.match(card.textContent,/تصحيح مصدر الحجز: غير معروف ← كلينيدو/);assert.match(card.textContent,/زيارة 281/);
 D.querySelector('[data-tri-key="source_fix:s1"][data-tri-do="approve"]').click();
 const mod=D.querySelector('.tri-modal');assert.match(mod.textContent,/مصدر الحجز هو اللي بيتغيّر/);assert.match(mod.textContent,/أتعاب الدكتور بتتحسب تاني/);assert.match(mod.textContent,/طلب إلغاء مفتوح/);
 let fm2=mod.querySelector('form');fm2.elements.note.value='راجعت كشف كلينيدو';cur={...cur,requests:[item('s2')]};fm2.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick(80);
 let call=calls.find(c=>c[0]==='clinic_reception_source_fix');
 assert.deepEqual(call[1],{p_workspace:WS,p_action:'approve',p_payload:{id:'s1',note:'راجعت كشف كلينيدو'}});assert(!D.querySelector('[data-tri-item="source_fix:s1"]'),'decided item gone');
 D.querySelector('[data-tri-key="source_fix:s2"][data-tri-do="reject"]').click();fm2=D.querySelector('.tri-modal form');fm2.elements.note.value='مش في كشف المنصة';cur={...cur,requests:[]};
 fm2.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick(80);
 call=calls.filter(c=>c[0]==='clinic_reception_source_fix').at(-1);assert.deepEqual(call[1],{p_workspace:WS,p_action:'reject',p_payload:{id:'s2',note:'مش في كشف المنصة'}});
 console.log('PASS source fix DOM: entry button (header only), list counts / filters / typed search, Masa suggestion preselected, open-cancel warning, required source + reason, server refusal, ✕ / رجوع / Esc, finance has no request button, inbox approve / reject → clinic_reception_source_fix.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
