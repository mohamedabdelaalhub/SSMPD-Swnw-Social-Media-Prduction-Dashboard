/* «التحصيل عند الوصول» + «تحصيل الفرق» + one combined receipt (owner 2026-12-04: «محتاج أن التحصيل يكون عند وصول المريض و يفتح
   تحصيل تانى لما المريض ينهى الإجراء عشان لو عمل خدمة تانى فى العيادة»; mockup docs/ui-references/mockups/collect-at-arrival.html;
   answers: «لا خلاص خليه يكتب السبب اجباري» · «خلّي زرار التحصيل ياخد الفلوس بس من غير تنفيذ» · إيصال واحد مجمّع · الأسباب مناسبة).
   Server: public.clinic_reception_arrival (20261205100000) on top of the auto credit at «تنفيذ» (20261204090000).
   1) after «وصل» (reception workspace / today board) → «تحصيل عند الوصول»: what the patient owes now (booked service after discount /
      contract share). «حصّل X» opens the normal «تسجيل تحصيل» for the patient (the money is his credit, used by itself at «تنفيذ» —
      nothing is executed early, the doctor fee is still booked at «تنفيذ»). «هيدفع بعدين» needs a reason (mandatory).
      ✕ only closes: nothing is recorded and the card stays «⚠ مستني تحصيل» with «حصّل» / «اكتب السبب».
   2) at the end, SSMPDOwed.afterClose opens the normal «حصّل» of the visit with the difference only (see reception-owed.js), and
      once it is collected — or if nothing is left — «اطبع إيصال الزيارة» prints ONE paper with every service and every payment
      (patient-invoice-print.js). Each payment stays its own record in the collector's own shift.
   Only for who can collect (reception, GM, super admin, finance create). Hooks: SSMPDArrivalCollect.onCommand(action, payload, c)
   (reception-workspace command()), .afterArrive({c, workspace, appointment_id}) (today board), .decorateBoard(root, c),
   .collectVisit(c, visitId) (the old card button, now money only), .printOffer(c, ws, visitId). */
(function(w,d){'use strict';
var CSS='.ac-who{display:flex;flex-wrap:wrap;align-items:center;gap:6px 10px;background:#F6F8FC;border:1px solid #D5DEEE;border-radius:10px;padding:9px 11px;font-size:13px}.ac-who b{color:#0F369D}'+
 '.ac-sum{display:grid;grid-template-columns:1fr auto;gap:5px 10px;font-size:13px;background:#F6F8FC;border-radius:10px;padding:9px 11px;margin:0 0 8px}'+
 '.ac-sum b{color:#0F369D}.ac-sum .ok{color:var(--c-positive,#00B0BD);font-weight:700}.ac-sum hr{grid-column:1/-1;border:0;border-top:1px dashed #CBD5E1;margin:2px 0}'+
 '.ac-acts{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:0 0 8px}.ac-acts .btn-orange{background:#F15A22;border-color:#F15A22;color:#fff;font-weight:700}'+
 '.ac-link{background:none;border:0;color:#0F369D;text-decoration:underline;font:inherit;font-size:13px;cursor:pointer;padding:6px 4px}'+
 '.ac-reason{border:2px solid #F15A22;border-radius:12px;padding:10px;display:grid;gap:8px;margin:0 0 8px}.ac-reason[hidden]{display:none}.ac-reason legend{font-weight:700;font-size:13px}'+
 '.ac-chips{display:flex;flex-wrap:wrap;gap:6px}.ac-chips label{border:1.5px solid #CBD5E1;border-radius:999px;padding:5px 11px;font-size:12.5px;cursor:pointer}'+
 '.ac-chips label:has(input:checked){border-color:#0F369D;background:#EAF0FF;color:#0F369D;font-weight:700}.ac-chips input{margin:0 0 0 4px}'+
 '.ac-note{font-size:12px;color:#5b6577;line-height:1.7;margin:0}'+
 '.ac-card{display:flex;flex-wrap:wrap;gap:6px;align-items:center;width:100%;margin-top:4px}.ac-chip{font-size:11.5px;border-radius:999px;padding:3px 9px;background:#FFF1EA;color:#B8430F}'+
 '.ac-chip.warn{background:#FFE7DC;color:#B23020;font-weight:700}.ac-card .btn{font-size:12px;padding:4px 10px}.ac-card .btn-orange{background:#F15A22;border-color:#F15A22;color:#fff}';
function css(){if(d.getElementById('ac-css'))return;var s=d.createElement('style');s.id='ac-css';s.textContent=CSS;(d.head||d.documentElement).appendChild(s);}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(ws,a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_reception_arrival',{p_workspace:ws,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function rolesOf(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;var list=R&&R.rolesOf&&a?R.rolesOf(a):[];if(a&&a.role&&list.indexOf(a.role)<0)list=list.concat([a.role]);return list;}
function canCollect(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;
 if(rolesOf().some(function(r){return r==='super_admin'||r==='general_manager'||r==='reception';}))return true;
 return !!(a&&R&&R.isControlledFinance&&R.isControlledFinance(a)&&R.canModuleAction&&R.canModuleAction(a,'accounting','create'));}
function live(c){return !(c&&c.data&&c.data.workspace&&c.data.workspace.mode&&c.data.workspace.mode!=='live');}
function wsOf(c){return (c&&(c.workspace||(c.data&&c.data.workspace&&c.data.workspace.id)))||null;}
var REASONS=[['after_consult','هيدفع بعد الكشف'],['insurance_pending','مستني موافقة التأمين'],['in_a_hurry','مستعجل ودخل على طول'],['other','سبب تاني']];
function reasonText(code,text){if(code==='other')return text||'سبب تاني';var r=REASONS.filter(function(x){return x[0]===code;})[0];return r?r[1]:'';}
var state={printFor:null,board:{},boardAt:0,boardKey:'',mergeNext:null};
function waitNoModal(ms){var t0=Date.now();return new Promise(function(done){(function tick(){if(!d.querySelector('.rx-modal')||Date.now()-t0>(ms||4000))return done();setTimeout(tick,60);})();});}

/* the normal «تسجيل تحصيل» for the patient with no invoice → his credit (used by itself at «تنفيذ») */
function openCredit(c,info,title){var M=w.SSMPDReceptionModules;if(!M||!M.act||!M.act('collect','',c))return false;
 var root=d.querySelector('.rx-modal'),f=root&&root.querySelector('form');if(!f)return true;css();
 var h=root.querySelector('#rx-title');if(h)h.textContent=title||('تحصيل عند الوصول — '+(info.patient_name||''));
 var set=function(n,val){var el=f.elements[n];if(!el||val==null)return;el.value=String(val);el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));};
 set('patient_id',info.patient_id);if(+info.to_collect>0)set('amount',+info.to_collect);
 fixedPatient(f,info);
 var p=d.createElement('p');p.className='ac-note';p.setAttribute('data-ac-credit','');p.setAttribute('data-wide','');
 p.innerHTML='المبلغ ده بيتسجل <b>مدفوع مقدّم</b> للمريض، وبيتخصم لوحده من كل خدمة أول ما تتنفذ. مفيش خدمة بتتنفذ دلوقتي.';
 f.insertBefore(p,f.firstChild);return true;}
/* the visit goes with the payment (20261224340000): the server keeps the money for this visit; another patient chosen in the form → it ignores it */
function visitField(f,info){if(!f||!info||!info.visit_id||f.elements.visit_id)return;var i=d.createElement('input');i.type='hidden';i.name='visit_id';i.value=info.visit_id;f.appendChild(i);}
/* owner 2026-12-05 «دا يلخبط»: the patient is known from the visit → one fixed line «الفلوس دي هتتسجّل على ملف: الاسم · الكود» instead of the
   empty «اكتب للبحث…» box + list; «تغيير المريض» opens the same list (with its search) again. The field and its value stay in the form. */
function fixedPatient(f,info){visitField(f,info);var sel=f&&f.elements.patient_id;if(!sel||!sel.value)return;var lab=sel.closest('label');if(!lab||lab.querySelector('[data-ac-who]'))return;
 var opt=sel.options[sel.selectedIndex],txt=opt?String(opt.text||''):'',name=info.patient_name||txt.split(' — ').slice(1).join(' — ')||txt,code=info.file_no||txt.split(' — ')[0]||'';
 var row=d.createElement('div');row.className='ac-who';row.setAttribute('data-ac-who','');row.setAttribute('data-wide','');
 row.innerHTML='<span>الفلوس دي هتتسجّل على ملف:</span><b>'+esc(name)+(code?' · <span dir="ltr">'+esc(code)+'</span>':'')+'</b><button type="button" class="ac-link" data-ac-who-change>تغيير المريض</button>';
 lab.parentNode.insertBefore(row,lab);lab.hidden=true;
 var t=Array.prototype.filter.call(lab.childNodes,function(n){return n.nodeType===3&&String(n.nodeValue).trim();})[0];if(t)t.nodeValue='الفلوس دي هتتسجّل على ملف:';
 row.querySelector('[data-ac-who-change]').onclick=function(){row.hidden=true;lab.hidden=false;var q=lab.querySelector('[data-ss-q]');(q||sel).focus();};}
/* «على المريض» / «على الجهة» (owner 2026-12-24, reception-collect-share.js): a visit an entity pays part of opens the collect sheet with both
   shares; every other visit, or a server without the shares, keeps the form below */
function hasShare(info){return !!(info&&!info.money_hidden&&+info.payer_total>0);}
function shareSheet(){return w.SSMPDCollectShare?Promise.resolve(w.SSMPDCollectShare):w.SSMPDLazy?w.SSMPDLazy.script(['assets/js/reception/reception-collect-share.js?v=h-8ba6693a19d3']).then(function(){return w.SSMPDCollectShare;}):Promise.reject(new Error(''));}
function collectNow(c,info){if(!hasShare(info))return collectForm(c,info);
 return shareSheet().then(function(S){return S.open(c,info);}).then(function(r){return r||collectForm(c,info);},function(){return collectForm(c,info);});}
/* «حصّل» for a visit: executed invoices still due → the normal visit «حصّل» (all of them, one receipt); otherwise → credit */
function collectForm(c,info){var ids=(info.invoice_ids||[]).filter(Boolean),M=w.SSMPDReceptionModules;
 var known=ids.length&&(c.data&&c.data.invoices||[]).some(function(x){return x.id===ids[0];});
 if(known&&M&&M.act){if(w.SSMPDCollectVisit)w.SSMPDCollectVisit.pending=ids.length>1?{fixed:ids[0],ids:ids}:null;if(M.act('collect-invoice',ids[0],c))return 'collect';}
 if(w.SSMPDCollectVisit)w.SSMPDCollectVisit.pending=null;
 if(!ids.length&&openCredit(c,info))return 'credit';
 toast('افتح الزيارة ودوس «حصّل» من هناك','error');return 'none';}

/* «خدمة خارجية (مبلغ إضافي)»: the server counts it inside the first waiting service (external_extra); here it is a line of its own */
function parts(info){var out=[];(info.lines||[]).forEach(function(l){var x=+l.external_extra||0;if(!(x>0)){out.push(l);return;}out.push(Object.assign({},l,{patient:Math.round((+l.patient-x)*100)/100}));out.push({name:'خدمة خارجية (مبلغ إضافي)',patient:x});});return out;}
function linesHtml(info){var rows=parts(info).map(function(l){return '<span>'+esc(l.name||'خدمة')+(+l.discount>0?' (خصم '+money(l.discount)+'%)':'')+(l.covered?' — جهة / باكج':'')+'</span><span>'+money(l.patient)+'</span>';}).join('');
 var paid=+info.paid>0?'<span>اتدفع قبل كده</span><span class="ok">'+money(info.paid)+' ✓</span>':'';
 var credit=+info.credit>0?'<span>مدفوع مقدّم (رصيد)</span><span class="ok">'+money(info.credit)+' ✓</span>':'';
 return '<div class="ac-sum" data-wide><span>'+esc(info.patient_name||'المريض')+(info.file_no?' · '+esc(info.file_no):'')+'</span><span></span>'+rows+(hasShare(info)?'<span data-ac-payer>على الجهة</span><span>'+money(info.payer_total)+'</span>':'')+paid+credit+'<hr><span>المطلوب دلوقتي</span><b>'+money(info.to_collect)+' ج.م</b></div>';}
function reasonHtml(){return '<fieldset class="ac-reason" data-ac-reason hidden data-wide><legend>ليه مش هيدفع دلوقتي؟ (إجباري)</legend><div class="ac-chips">'+
 REASONS.map(function(r){return '<label><input type="radio" name="reason_code" value="'+r[0]+'">'+r[1]+'</label>';}).join('')+'</div>'+
 '<label>اكتب السبب (لو «سبب تاني»)<input name="reason_text" maxlength="300" placeholder="مثلاً: هيحوّل من موبايل ابنه"></label></fieldset>';}

/* «تحصيل عند الوصول» (also «اكتب السبب» on the card: reasonFirst) */
function openArrival(c,ws,info,reasonFirst){css();
 var body=linesHtml(info)+(reasonFirst?'':'<div class="ac-acts" data-wide><button type="button" class="btn btn-orange" data-ac="collect">حصّل '+money(info.to_collect)+'</button><button type="button" class="ac-link" data-ac="later">هيدفع بعدين</button></div>')+reasonHtml()+
  '<p class="ac-note" data-wide>لو قفلت النافذة من غير تحصيل ولا سبب، المريض بيفضل «مستني تحصيل» على كارته.</p>';
 var root=c.modal(reasonFirst?'اكتب سبب «هيدفع بعدين»':'تحصيل عند الوصول',body,function(v){
   if(!v.reason_code)throw new Error('اختار سبب «هيدفع بعدين»');if(v.reason_code==='other'&&String(v.reason_text||'').trim().length<3)throw new Error('اكتب السبب');
   return rpc(ws,'pay_later',{visit_id:info.visit_id,reason_code:v.reason_code,reason_text:String(v.reason_text||'').trim()||undefined});
  },function(){toast('اتسجّل: هيدفع بعدين — '+'السبب اتكتب');state.boardAt=0;},{ok:'كمّل من غير تحصيل',cancel:'رجوع'});
 if(!root)return null;
 var form=root.querySelector('form'),reason=root.querySelector('[data-ac-reason]'),ok=root.querySelector('footer [type=submit]');
 var showReason=function(on){reason.hidden=!on;if(ok)ok.hidden=!on;};showReason(!!reasonFirst);
 root.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-ac]');if(!b)return;var a=b.getAttribute('data-ac');
  if(a==='later'){showReason(true);var r=reason.querySelector('input');if(r)r.focus();}
  if(a==='collect'){root.remove();waitNoModal().then(function(){collectNow(c,info);});}});
 /* an employee / first-degree relative: «على حساب الموظف (يتخصم من المرتب)» on the visit (employee-debt.js, owner report 2026-12-08) */
 if(!reasonFirst&&w.SSMPDEmployeeDebt&&typeof w.SSMPDEmployeeDebt.arrival==='function')w.SSMPDEmployeeDebt.arrival(c,ws,info,root,function(){state.boardAt=0;});
 return root;}

/* «وصل وحصّل» (owner 2026-12-18 «موافق», mockup docs/ui-references/mockups/three-press-visit.html p2, phase 1 — screen only):
   ONE press on the today board card runs the same 'arrive' command, then ONE window: the normal «تسجيل تحصيل» form of the patient
   (same fields, same c.command('collect') → credit used by itself at «تنفيذ») shown as «وصل وحصّل — ملف …» with the lines, the
   amount due now, the payment method as buttons and «✓ وصل وحصّل X». «وصل — سيدفع لاحقاً (مع ذكر السبب)» opens the mandatory
   reason inside the same window → the same 'pay_later'. ✕ / «رجوع» / Esc only close (the card stays «⚠ مستني تحصيل», as today). */
function canOffer(c){return !!c&&!c.sandbox&&canCollect()&&live(c);}
var METHODS=[['cash','نقدي'],['pos','فيزا'],['instapay','إنستا باي'],['wallet','محفظة']];
var MCSS='.ac-m-sum{display:grid;grid-template-columns:1fr auto;gap:0;font-size:13.5px;margin:0 0 10px}.ac-m-sum>span{padding:7px 0;border-bottom:1px dashed #E3E9F4}'+
 '.ac-m-sum .tot{font-weight:700;color:#16212E;border-bottom:0}.ac-m-sum .ok{color:var(--c-positive,#00B0BD);font-weight:700}'+
 '.ac-seg{display:flex;flex-wrap:wrap;gap:6px;margin:2px 0 8px}.ac-seg button{flex:1 1 20%;min-width:64px;border:1px solid #D5DEEE;border-radius:10px;background:#fff;padding:9px 4px;font:inherit;font-size:13px;cursor:pointer;color:#16212E}'+
 '.ac-seg button[aria-pressed=true]{border-color:#0F369D;background:#E8EEFC;color:#0F369D;font-weight:700}.ac-seg-l{font-size:13px;margin:0 0 4px}'+
 '.ac-merged footer{display:flex;flex-direction:column;gap:8px;align-items:stretch}.ac-merged footer>.btn,.ac-merged footer .ac-acts .btn{width:100%;justify-content:center;text-align:center}'+
 '.ac-merged footer .ac-acts{margin:0;display:grid;gap:8px}.ac-merged footer .ac-acts .ac-later{background:#fff;color:#0F369D;border:1px solid #D5DEEE;font-weight:700}'+
 '.ac-merged[data-ac-mode=later] footer [type=submit],.ac-merged[data-ac-mode=later] [data-ac-pay]{display:none}.ac-reason .ac-later-save{justify-self:start}';
function mcss(){css();if(d.getElementById('ac-m-css'))return;var s=d.createElement('style');s.id='ac-m-css';s.textContent=MCSS;(d.head||d.documentElement).appendChild(s);}
function mergedSum(info){var rows=parts(info).map(function(l){return '<span>'+esc(l.name||'خدمة')+(+l.discount>0?' (خصم '+money(l.discount)+'%)':'')+(l.covered?' — جهة / باقة':'')+'</span><span class="num">'+money(l.patient)+' ج.م</span>';}).join('');
 if(hasShare(info))rows+='<span data-ac-payer>على الجهة</span><span class="num">'+money(info.payer_total)+' ج.م</span>';
 if(+info.paid>0)rows+='<span>مدفوع سابقاً</span><span class="ok">'+money(info.paid)+' ج.م ✓</span>';
 if(+info.credit>0)rows+='<span>رصيد مدفوع مقدّماً</span><span class="ok">'+money(info.credit)+' ج.م ✓</span>';
 return '<div class="ac-m-sum" data-ac-merged-sum data-wide>'+rows+'<span class="tot">المطلوب الآن</span><span class="tot num" data-ac-due>'+money(info.to_collect)+' ج.م</span></div>';}
function openMerged(c,ws,info){var M=w.SSMPDReceptionModules;if(!M||!M.act||!M.act('collect','',c))return null;
 var root=d.querySelector('.rx-modal'),f=root&&root.querySelector('form');if(!f)return root;mcss();root.classList.add('ac-merged');root.setAttribute('data-ac-merged','');
 var h=root.querySelector('#rx-title');if(h)h.innerHTML='وصل وحصّل — ملف <bdi style="white-space:nowrap">'+esc(info.file_no||info.patient_name||'')+'</bdi>';
 var set=function(n,val){var el=f.elements[n];if(!el||val==null)return;el.value=String(val);el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));};
 set('patient_id',info.patient_id);set('amount',+info.to_collect);fixedPatient(f,info);
 var top=d.createElement('div');top.setAttribute('data-wide','');top.innerHTML=mergedSum(info);var sum=top.firstChild;f.insertBefore(sum,f.firstChild);
 var who=f.querySelector('[data-ac-who]');if(who)f.insertBefore(who,sum.nextSibling);
 [].forEach.call(f.querySelectorAll(':scope>p'),function(p){if(/^التحصيل العام يضيف رصيد/.test(p.textContent))p.hidden=true;});
 /* payment method as buttons; the form's own «طريقة السداد» select stays the value (and keeps «بنك» etc.) */
 var sel=f.elements.method;if(sel&&sel.tagName==='SELECT'){var lab=sel.closest('label'),seg=d.createElement('div');seg.setAttribute('data-ac-pay','');seg.setAttribute('data-wide','');
  seg.innerHTML='<p class="ac-seg-l">طريقة الدفع</p><div class="ac-seg" role="group" aria-label="طريقة الدفع">'+METHODS.filter(function(m){return [].some.call(sel.options,function(o){return o.value===m[0];});}).map(function(m){return '<button type="button" data-ac-method="'+m[0]+'" aria-pressed="'+(sel.value===m[0])+'">'+m[1]+'</button>';}).join('')+'</div>';
  var amt=f.elements.amount&&f.elements.amount.closest('label'),at=amt||lab;if(at)at.parentNode.insertBefore(seg,at);else f.insertBefore(seg,f.firstChild.nextSibling);if(lab)lab.hidden=true;
  if(!sel.value&&[].some.call(sel.options,function(o){return o.value==='cash';}))set('method','cash');
  seg.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-ac-method]');if(!b)return;set('method',b.getAttribute('data-ac-method'));});
  sel.addEventListener('change',function(){[].forEach.call(seg.querySelectorAll('[data-ac-method]'),function(b){b.setAttribute('aria-pressed',String(b.getAttribute('data-ac-method')===sel.value));});if(lab)lab.hidden=METHODS.some(function(m){return m[0]===sel.value;});});}
 ['amount','reference','shift_id','proof_file'].forEach(function(n){var el=f.elements[n],l=el&&el.closest&&el.closest('label');if(l)l.setAttribute('data-ac-pay','');});
 var note=d.createElement('p');note.className='ac-note';note.setAttribute('data-ac-credit','');note.setAttribute('data-wide','');
 note.innerHTML='يُسجَّل حضور المريض ويُصدر إيصال باسمه الآن. يُحفظ المبلغ <b>رصيداً مدفوعاً مقدّماً</b> للمريض، ويُخصم تلقائياً من الخدمة عند تسجيلها، ولا تُنفَّذ أي خدمة الآن.';
 var foot=root.querySelector('footer'),ok=foot&&foot.querySelector('[type=submit]'),back=root.querySelector('[data-rx-cancel]');
 f.insertBefore(note,foot||null);
 var rs=d.createElement('div');rs.innerHTML=reasonHtml().replace(/<input /g,'<input form="ac-reason-off" ').replace('ليه مش هيدفع دلوقتي؟ (إجباري)','لماذا لن يدفع الآن؟ (إجباري)').replace('اكتب السبب (لو «سبب تاني»)','السبب (عند اختيار «سبب تاني»)').replace('</fieldset>','<button type="button" class="btn btn-primary ac-later-save" data-ac-merged-act="later-save">تأكيد: وصل — سيدفع لاحقاً</button></fieldset>');
 var reason=rs.firstChild;f.insertBefore(reason,note);
 var label=function(){var v=+(f.elements.amount&&f.elements.amount.value)||0;if(ok)ok.textContent='✓ وصل وحصّل '+money(v)+' ج.م';};label();if(f.elements.amount)f.elements.amount.addEventListener('input',label);
 if(back)back.textContent='رجوع';
 var acts=d.createElement('div');acts.className='ac-acts';acts.innerHTML='<button type="button" class="btn ac-later" data-ac-merged-act="later">وصل — سيدفع لاحقاً (مع ذكر السبب)</button>';
 if(foot)foot.insertBefore(acts,back||null);
 root.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-ac-merged-act]');if(!b)return;var a=b.getAttribute('data-ac-merged-act');
  if(a==='later'){var on=root.getAttribute('data-ac-mode')!=='later';if(on)root.setAttribute('data-ac-mode','later');else root.removeAttribute('data-ac-mode');reason.hidden=!on;
   b.textContent=on?'العودة إلى التحصيل':'وصل — سيدفع لاحقاً (مع ذكر السبب)';if(on){var r=reason.querySelector('input');if(r)r.focus();}return;}
  if(a==='later-save'){var st=root.querySelector('[data-rx-status]'),code=(reason.querySelector('[name=reason_code]:checked')||{}).value,text=String((reason.querySelector('[name=reason_text]')||{}).value||'').trim();
   var fail=function(m){if(st)st.textContent=m;else toast(m,'error');};
   if(!code)return fail('اختر سبب «سيدفع لاحقاً»');if(code==='other'&&text.length<3)return fail('اكتب السبب');
   b.disabled=true;rpc(ws,'pay_later',{visit_id:info.visit_id,reason_code:code,reason_text:text||undefined}).then(function(){root.remove();toast('تم تسجيل الحضور — سيدفع لاحقاً، والسبب مسجَّل');state.boardAt=0;},function(err){b.disabled=false;fail((err&&err.message)||'تعذر الحفظ');});}});
 if(w.SSMPDEmployeeDebt&&typeof w.SSMPDEmployeeDebt.arrival==='function')w.SSMPDEmployeeDebt.arrival(c,ws,info,root,function(){state.boardAt=0;});
 return root;}

function afterArrive(o){o=o||{};var c=o.c,ws=o.workspace||wsOf(c);
 var merged=!!o.merged||!!(o.appointment_id&&state.mergeNext===o.appointment_id);if(merged)state.mergeNext=null;
 if(!c||!ws||typeof c.modal!=='function'||!canCollect()||!live(c))return Promise.resolve(null);
 var key=o.visit_id?{visit_id:o.visit_id}:{appointment_id:o.appointment_id};
 return waitNoModal().then(function(){return rpc(ws,'due',key);}).then(function(info){state.boardAt=0;if(!info||!info.visit_id||!(+info.to_collect>0)||info.employee_debt){if(merged&&info&&info.visit_id&&!info.employee_debt)toast('تم تسجيل الحضور — لا يوجد مبلغ مطلوب الآن');return null;}
  return waitNoModal().then(function(){return merged?(openMerged(c,ws,info)||openArrival(c,ws,info,false)):openArrival(c,ws,info,false);});}).catch(function(){return null;});}

/* the old «تحصيل» button on the arrived card — money only, no «تنفيذ» (owner: «خلّي زرار التحصيل ياخد الفلوس بس من غير تنفيذ») */
function collectVisit(c,visitId){var ws=wsOf(c);if(!ws)return Promise.resolve('none');
 return rpc(ws,'due',{visit_id:visitId}).then(function(info){if(!info||!(+info.to_collect>0)&&!(hasShare(info)&&(info.lines||[]).some(function(l){return l.status==='ordered';}))){toast('الزيارة دي مسدّدة بالكامل ✓','success');return 'paid';}return collectNow(c,info);});}

/* one combined receipt at the end */
function printOffer(c,ws,visitId){if(!c||typeof c.modal!=='function'||!w.SSMPDPatientInvoicePrint)return null;
 return waitNoModal().then(function(){var root=c.modal('الزيارة مسدّدة ✓','<p class="ac-note" data-wide>اطبع للمريض إيصال واحد للزيارة فيه كل الخدمات وكل اللي اتدفع (كل دفعة بوقتها وطريقتها ورقمها).</p>',
  function(){return w.SSMPDPatientInvoicePrint.print(ws,visitId);},null,{ok:'اطبع إيصال الزيارة',cancel:'مش دلوقتي'});
  if(root)root.setAttribute('data-ac-print','');return root;});}
function expectPrint(ws,visitId,patientId){state.printFor={ws:ws,visit_id:visitId,patient_id:patientId,at:Date.now()};}

/* reception-workspace command() calls this after every successful command */
function onCommand(action,payload,c){payload=payload||{};
 if(action==='arrive'&&payload.id)return afterArrive({c:c,appointment_id:payload.id});
 if((action==='collect'||action==='collect_multi')&&state.printFor&&payload.patient_id===state.printFor.patient_id&&Date.now()-state.printFor.at<30*60000){
  var p=state.printFor,ws=p.ws||wsOf(c);return rpc(ws,'due',{visit_id:p.visit_id}).then(function(info){if(info&&+info.to_collect<=0){state.printFor=null;return printOffer(c,ws,p.visit_id);}return null;}).catch(function(){return null;});}
 return null;}

/* today board: «⚠ مستني تحصيل» / «مدفعش عند الوصول — السبب» on arrived cards */
function decorateBoard(root,c){if(!root||!c||!canCollect()||!live(c))return;var ws=wsOf(c);if(!ws)return;css();
 var cards=[].slice.call(root.querySelectorAll('.journey-card[data-appointment]')).filter(function(card){return card.querySelector('.journey-badge-waiting,.journey-badge-called,.journey-badge-in_service,.journey-badge-on_hold');});
 var ids=cards.map(function(x){return x.dataset.appointment;}),key=ids.join(',');
 var paint=function(){cards.forEach(function(card){var r=state.board[card.dataset.appointment],old=card.querySelector('[data-ac-card]');
  var sig=r?r.state+'|'+(r.reason_code||'')+'|'+(r.reason_text||'')+'|'+((r.employee_debt&&r.employee_debt.status)||''):'';if(old&&old.getAttribute('data-sig')===sig)return;if(old)old.remove();
  /* «حضر ودفع» (three-press visit, owner 2026-12-18): the arrival money is in → the card's state chip; «ينتظر الطبيب» while not yet inside */
  var chip=card.querySelector('[data-ac-state]'),paid=!!(r&&r.state==='paid'),waitDoc=!!card.querySelector('.journey-badge-waiting,.journey-badge-called');
  if(chip&&(!paid||chip.getAttribute('data-wait')!==String(waitDoc))){chip.remove();chip=null;}
  if(paid&&!chip){var hd=card.querySelector('.journey-card-detail header')||card.querySelector('header');if(hd){chip=d.createElement('span');chip.className='journey-state journey-state-paid';chip.setAttribute('data-ac-state','paid');chip.setAttribute('data-wait',String(waitDoc));
   chip.textContent='حضر ودفع'+(waitDoc?' · ينتظر الطبيب':'');var bd=hd.querySelector('.journey-badge');if(bd)bd.parentNode.insertBefore(chip,bd.nextSibling);else hd.appendChild(chip);}}
  if(!r||r.state==='paid')return;var box=d.createElement('div');box.className='ac-card';box.setAttribute('data-ac-card','');box.setAttribute('data-sig',sig);
  box.innerHTML=r.state==='employee'?'<span class="ac-chip" data-ac-employee>على حساب الموظف — '+esc((r.employee_debt&&r.employee_debt.person_name)||'')+' — '+(r.employee_debt&&r.employee_debt.status==='approved'?'اتعتمد':'مستني الموافقة')+'</span>'
   :r.state==='waiting'?'<span class="ac-chip warn">⚠ مستني تحصيل — لسه محدش كتب سبب</span><button type="button" class="btn btn-orange" data-ac-board="collect" data-id="'+esc(r.visit_id)+'">حصّل</button><button type="button" class="btn" data-ac-board="reason" data-id="'+esc(r.visit_id)+'">اكتب السبب</button>'
   :'<span class="ac-chip">مدفعش عند الوصول — '+esc(reasonText(r.reason_code,r.reason_text))+'</span><button type="button" class="btn btn-orange" data-ac-board="collect" data-id="'+esc(r.visit_id)+'">حصّل</button>';
  (card.querySelector('.journey-card-actions')||card).appendChild(box);});};
 if(!ids.length)return;
 if(key===state.boardKey&&Date.now()-state.boardAt<15000){paint();return;}
 state.boardKey=key;state.boardAt=Date.now();
 rpc(ws,'board',{appointment_ids:ids}).then(function(r){state.board={};((r&&r.rows)||[]).forEach(function(x){state.board[x.appointment_id]=x;});paint();}).catch(function(){});
 if(!root.__acWired){root.__acWired=true;root.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-ac-board]');if(!b)return;e.preventDefault();e.stopPropagation();
  var vid=b.getAttribute('data-id'),a=b.getAttribute('data-ac-board'),cx=root.__acCtx||c,wsx=wsOf(cx);
  rpc(wsx,'due',{visit_id:vid}).then(function(info){if(!info||!(+info.to_collect>0)){toast('الزيارة دي مسدّدة بالكامل ✓');state.boardAt=0;return;}
   if(a==='reason')return openArrival(cx,wsx,info,true);return collectNow(cx,info);}).catch(function(err){toast((err&&err.message)||'تعذر','error');});},true);}
 root.__acCtx=c;}

w.SSMPDArrivalCollect={afterArrive:afterArrive,canOffer:canOffer,openMerged:openMerged,onCommand:onCommand,decorateBoard:decorateBoard,collectVisit:collectVisit,/* «تحصيل» of a service that waits for its payment (pay-first.js) */openCredit:openCredit,printOffer:printOffer,expectPrint:expectPrint,state:state,
 _t:{REASONS:REASONS,reasonText:reasonText,collectNow:collectNow,collectForm:collectForm,openArrival:openArrival,canCollect:canCollect}};
w.SSMPDArrivalCollect._t.linesHtml=linesHtml;
})(window,document);
