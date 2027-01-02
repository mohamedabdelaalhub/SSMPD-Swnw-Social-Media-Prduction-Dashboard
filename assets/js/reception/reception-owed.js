/* «الدفع قبل أو بعد الخدمة» (Dr. Dina «الدفع ميبقاش مربوط بإنهاء الخدمة»; mockup docs/ui-references/mockups/pay-before-after-service.html;
   owner 2026-12-03 «موافق، أوتوماتيك، وخدمة العملاء تتابع» + «مفيش حد، وتفضل رصيد له»). Server: public.clinic_reception_owed
   + the auto credit at «تنفيذ» (20261204090000_pay_before_after_service.sql).
   1) «💵 دفع مقدّم» on an open visit card → the normal «تسجيل تحصيل» for that patient, amount = the services not executed yet
      (after their discount). The money is the patient's credit and is used by itself when each service is executed.
   2) After «إنهاء الزيارة» (today board / visit card), if something is still owed: «الباقي على المريض» → «حصّل دلوقتي» (the normal
      «حصّل» of the visit) or «الباقي يتأجل» (هيدفع إمتى + مين من خدمة العملاء يتابع + ملاحظة). ✕ keeps it owed as before.
   3) «مبالغ على المرضى» mini card + sheet (reception workspace, live): search, الكل / النهارده / متأخرة / بتاعتي / اتدفعت,
      «حصّل» (only for who can collect: reception, GM, super admin, finance create), «سجّل تواصل», واتساب.
   Hooks: SSMPDOwed.decorate(context, section) · SSMPDOwed.afterClose({c, workspace, visit_id | appointment_id}) · SSMPDOwed.prepay(visitId, context). */
(function(w,d){'use strict';
var CSS='.ow-card{display:grid;gap:10px}.ow-head{display:flex;flex-wrap:wrap;gap:8px;align-items:baseline;justify-content:space-between}.ow-head h4{margin:0;color:#0F369D;font-size:15px}'+
 '.ow-total{font-size:13px;color:#5b6577}.ow-total b{color:#D0402A}.ow-q{font:inherit;font-size:13px;padding:8px 10px;border:1px solid #CBD5E1;border-radius:10px;width:100%;box-sizing:border-box}'+
 '.ow-tabs{display:flex;flex-wrap:wrap;gap:6px}.ow-tab{font:inherit;font-size:12px;border:1px solid #CBD5E1;border-radius:999px;padding:4px 10px;background:#fff;color:#16212E;cursor:pointer}.ow-tab.on{background:#16212E;border-color:#16212E;color:#fff}'+
 '.ow-list{display:grid;gap:8px}.ow-row{border:1px solid #E3E9F4;border-radius:12px;padding:10px;display:grid;gap:6px;background:#fff}'+
 '.ow-top{display:flex;flex-wrap:wrap;gap:6px 10px;align-items:center;justify-content:space-between}.ow-name{font-weight:700}.ow-amt{color:#D0402A;font-weight:700;direction:ltr}'+
 '.ow-meta{font-size:12px;color:#5b6577;line-height:1.7}.ow-acts{display:flex;flex-wrap:wrap;gap:6px}.ow-acts .btn-orange{background:#F15A22;border-color:#F15A22;color:#fff}'+
 '.ow-chip{font-size:11px;border-radius:999px;padding:2px 8px;white-space:nowrap}.ow-chip.late{background:#FDECEA;color:#B23020}.ow-chip.today{background:#EAF0FF;color:#0F369D}.ow-chip.soon{background:#F6F8FC;color:#5b6577}.ow-chip.paid{background:#E5F7F8;color:var(--c-positive,#00B0BD)}'+
 '.ow-empty{font-size:13px;color:#5b6577;margin:0}.ow-sum{display:grid;grid-template-columns:1fr auto;gap:4px 10px;font-size:13px;background:#F6F8FC;border-radius:10px;padding:9px 11px;margin:0 0 8px}.ow-sum b{color:#D0402A}'+
 '.ow-seg{display:grid;grid-template-columns:1fr 1fr;gap:6px;margin:0 0 8px}.ow-seg button{font:inherit;font-size:13px;font-weight:700;border:1.5px solid #CBD5E1;border-radius:12px;padding:9px 6px;background:#fff;color:#16212E;cursor:pointer;line-height:1.5}'+
 '.ow-seg button small{display:block;font-weight:400;font-size:11px;color:#5b6577}.ow-seg button.on{border-color:#0F369D;background:#EAF0FF;color:#0F369D}.ow-defer[hidden]{display:none}.ow-note{font-size:12px;color:#5b6577;line-height:1.7;margin:4px 0 0}'+
 '.ow-pre{background:#FFF6E5;color:#8A5A00;border-radius:10px;padding:8px 10px;font-size:12.5px;line-height:1.7;margin:0 0 8px}';
function css(){if(d.getElementById('ow-css'))return;var s=d.createElement('style');s.id='ow-css';s.textContent=CSS;(d.head||d.documentElement).appendChild(s);}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function r2(n){return Math.round((Number(n)||0)*100)/100;}
function dayText(iso){if(!iso)return '';try{return new Date(String(iso).slice(0,10)+'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn',{day:'numeric',month:'numeric',year:'numeric',timeZone:'UTC'});}catch(_){return iso;}}
function cairoToday(){try{return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());}catch(_){return new Date().toISOString().slice(0,10);}}
function plusDays(iso,n){var t=new Date(iso+'T12:00:00Z');t.setUTCDate(t.getUTCDate()+n);return t.toISOString().slice(0,10);}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(ws,a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_reception_owed',{p_workspace:ws,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function msg(e){return (e&&(e.message||e.msg))||String(e||'حصل خطأ');}
/* same gate as today-operations.js can('collect') — customer service follows up but does not collect */
function rolesOf(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;var list=R&&R.rolesOf&&a?R.rolesOf(a):[];if(a&&a.role&&list.indexOf(a.role)<0)list=list.concat([a.role]);return list;}
function canCollect(){var mine=rolesOf(),a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;
 if(mine.some(function(r){return r==='super_admin'||r==='general_manager'||r==='reception';}))return true;
 return !!(a&&R&&R.isControlledFinance&&R.isControlledFinance(a)&&R.canModuleAction&&R.canModuleAction(a,'accounting','create'));}
function norm(v){var S=w.SSMPDSelectSearch;if(S&&S.norm)return S.norm(v);return String(v||'').toLowerCase().replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[ً-ْ]/g,'').trim();}

/* ── «حصّل» = the normal «حصّل» of the visit (all its open invoices, one receipt) ── */
function collectVisit(c,ids){
 ids=(ids||[]).filter(Boolean);var M=w.SSMPDReceptionModules;
 var known=ids.length&&c&&c.data&&(c.data.invoices||[]).some(function(x){return x.id===ids[0];});
 if(known&&M&&M.act){if(w.SSMPDCollectVisit)w.SSMPDCollectVisit.pending=ids.length>1?{fixed:ids[0],ids:ids}:null;if(M.act('collect-invoice',ids[0],c))return true;}
 if(w.SSMPDCollectVisit)w.SSMPDCollectVisit.pending=null;
 toast('افتح الزيارة من «الزيارات» ودوس «حصّل» من هناك','error');return false;}

/* ── «مبالغ على المرضى» ── */
var state={scope:'open',rows:[],counts:null,ws:null,ctx:null,q:'',open:false,err:null};
var SCOPES=[['open','الكل','open'],['today','النهارده','today'],['late','متأخرة','late'],['mine','بتاعتي','mine'],['paid','اتدفعت',null]];
function dueChip(r){if(state.scope==='paid')return '<span class="ow-chip paid">اتدفعت ✓</span>';var n=+r.days;
 if(n<0)return '<span class="ow-chip late">متأخر '+(-n)+' '+(-n===1?'يوم':'أيام')+'</span>';if(n===0)return '<span class="ow-chip today">النهارده</span>';return '<span class="ow-chip soon">هيدفع '+esc(dayText(r.due_on))+'</span>';}
var OUT={answered:'رد',no_answer:'مردّش',promised:'رد — هيدفع'};
function rowHtml(r){var col=canCollect()&&state.scope!=='paid'&&(r.invoice_ids||[]).length;
 var meta='من '+(+r.age_days||0)+' '+((+r.age_days||0)===1?'يوم':'أيام')+' · زيارة '+esc(r.visit_no)+' · المتابع: '+esc(r.follower_name||'—')+(r.last_outcome?' · آخر تواصل: '+esc(OUT[r.last_outcome]||r.last_outcome)+(r.contacts>1?' ('+r.contacts+' مرات)':''):' · لسه محدش كلّمه')+(r.note?' · «'+esc(r.note)+'»':'');
 var acts=(col?'<button type="button" class="btn btn-orange" data-ow="collect" data-id="'+esc(r.id)+'">حصّل</button>':'')+
  (state.scope!=='paid'?'<button type="button" class="btn" data-ow="contact" data-id="'+esc(r.id)+'">سجّل تواصل</button>':'')+
  (r.phone&&state.scope!=='paid'?'<a class="btn" target="_blank" rel="noopener" data-ow="wa" href="'+esc(waLink(r))+'">واتساب</a>':'');
 return '<div class="ow-row" data-ow-row="'+esc(r.id)+'"><div class="ow-top"><span class="ow-name">'+esc(r.patient_name)+(r.file_no?' <bdi dir="ltr">'+esc(r.file_no)+'</bdi>':'')+'</span>'+
  (state.scope==='paid'?'':'<span>عليه <span class="ow-amt">'+money(r.remaining)+'</span> ج.م</span>')+dueChip(r)+'</div><div class="ow-meta">'+meta+'</div>'+(acts?'<div class="ow-acts">'+acts+'</div>':'')+'</div>';}
function waLink(r){var ph=String(r.phone||'').replace(/[^0-9]/g,'');if(/^01[0125][0-9]{8}$/.test(ph))ph='2'+ph;
 var t='أهلاً '+String(r.patient_name||'').split(/\s+/)[0]+'، معاك مركز عيادات سونو التخصصية. حابين نفكّر حضرتك بالمبلغ الباقي من زيارتك ('+money(r.remaining)+' ج.م). تقدر تدفع في المركز أو تحويل إنستا باي، وأي سؤال إحنا معاك.';
 return 'https://wa.me/'+ph+'?text='+encodeURIComponent(t);}
function filtered(){var t=norm(state.q).split(' ').filter(Boolean);if(!t.length)return state.rows;
 return state.rows.filter(function(r){var k=norm([r.patient_name,r.file_no,r.phone,r.follower_name].join(' '));return t.every(function(x){return k.indexOf(x)>-1;});});}
function cardHtml(){var c=state.counts||{},rows=filtered();
 return '<section class="ow-card" data-ow-card aria-label="مبالغ على المرضى"><header class="ow-head"><h4>مبالغ على المرضى</h4><span class="ow-total">'+(+c.open||0)+' مريض · الإجمالي <b>'+money(c.total)+'</b> ج.م</span></header>'+
  '<input type="search" class="ow-q" data-ow-q value="'+esc(state.q)+'" placeholder="🔍 دوّر باسم المريض أو رقم الملف أو التليفون" aria-label="بحث في المبالغ على المرضى">'+
  '<div class="ow-tabs" role="tablist">'+SCOPES.map(function(s){var n=s[2]?(+c[s[2]]||0):null;return '<button type="button" role="tab" class="ow-tab'+(state.scope===s[0]?' on':'')+'" aria-selected="'+(state.scope===s[0])+'" data-ow-scope="'+s[0]+'">'+s[1]+(n!=null?' '+n:'')+'</button>';}).join('')+'</div>'+
  '<div class="ow-list">'+(state.err?'<p class="ow-empty">تعذر التحميل — <button type="button" class="btn" data-ow-retry>حاول تاني</button></p>':rows.length?rows.map(rowHtml).join(''):'<p class="ow-empty">'+(state.q?'مفيش نتيجة للبحث ده.':state.scope==='paid'?'مفيش مبالغ اتدفعت لسه.':'مفيش مبالغ مؤجلة على المرضى هنا.')+'</p>')+'</div></section>';}
function load(){if(!state.ws)return Promise.resolve();return rpc(state.ws,'list',{scope:state.scope}).then(function(r){state.err=null;state.rows=(r&&r.rows)||[];state.counts=(r&&r.counts)||{};render();}).catch(function(e){state.err=e;state.rows=[];render();});}
function render(){var host=state.ctx&&state.ctx.host;if(!host||!host.isConnected)return;css();
 var box=d.createElement('div');box.innerHTML=cardHtml();var card=box.firstChild,M=w.SSMPDMiniCards;
 if(M){var c=state.counts||{},el=M.slot(host,'owed',2);el.setAttribute('aria-label','مبالغ على المرضى — افتح التفاصيل');
  el.innerHTML='<h4>مبالغ على المرضى</h4><span class="go">افتح ‹</span><span class="nums"><span class="n late"><b>'+(+c.late||0)+'</b> متأخرة</span><span class="n wait"><b>'+(+c.today||0)+'</b> النهارده</span><span class="n"><b>'+(+c.open||0)+'</b> الكل</span></span>';
  el.onclick=function(){state.open=true;render();};
  if(state.open){var h=card.querySelector('.ow-head h4');if(h)h.remove();M.sheet('owed','مبالغ على المرضى',card,function(){state.open=false;});wire(card);}else M.sheet('owed',null,null);return;}
 var old=host.querySelector('[data-ow-card]');if(old)old.replaceWith(card);else host.prepend(card);wire(card);}
function find(id){return state.rows.filter(function(r){return r.id===id;})[0];}
function wire(card){
 var q=card.querySelector('[data-ow-q]');if(q)q.addEventListener('input',function(){state.q=q.value;var list=card.querySelector('.ow-list'),tmp=d.createElement('div');tmp.innerHTML=cardHtml();list.innerHTML=tmp.querySelector('.ow-list').innerHTML;});
 card.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('[data-ow],[data-ow-scope],[data-ow-retry]');if(!t)return;
  if(t.hasAttribute('data-ow-retry'))return load();
  if(t.hasAttribute('data-ow-scope')){state.scope=t.getAttribute('data-ow-scope');return load();}
  var a=t.getAttribute('data-ow'),r=find(t.getAttribute('data-id'));if(a==='wa'||!r)return;
  closeSheet();
  if(a==='collect')return collectVisit(state.ctx,r.invoice_ids);
  if(a==='contact')return contactModal(r);});}
function closeSheet(){state.open=false;if(w.SSMPDMiniCards)w.SSMPDMiniCards.sheet('owed',null,null);}
function contactModal(r){var c=state.ctx;if(!c||typeof c.modal!=='function')return;var today=cairoToday();
 var body='<p class="ow-sum" data-wide><span>'+esc(r.patient_name)+(r.file_no?' — '+esc(r.file_no):'')+'</span><b>عليه '+money(r.remaining)+' ج.م</b></p>'+
  '<fieldset><legend>نتيجة التواصل</legend><label><input type="radio" name="outcome" value="promised" checked> رد — هيدفع يوم…</label> <label><input type="radio" name="outcome" value="no_answer"> مردّش</label> <label><input type="radio" name="outcome" value="answered"> رد — من غير ميعاد</label></fieldset>'+
  '<label data-ow-when>هيدفع يوم<input type="date" name="promised_on" min="'+today+'" value="'+esc(r.due_on&&r.due_on>=today?r.due_on:plusDays(today,2))+'"></label>'+
  '<label>ملاحظة (اختياري)<input name="note" maxlength="300" placeholder="مثلاً: هيحوّل إنستا باي آخر الأسبوع"></label>';
 var root=c.modal('سجّل تواصل',body,function(v){var p={id:r.id,outcome:v.outcome||'promised',note:v.note||undefined};if(p.outcome==='promised'){if(!v.promised_on)throw new Error('اختار هيدفع يوم كام');p.promised_on=v.promised_on;}
   return rpc(state.ws,'contact',p);},function(){toast('اتسجّل التواصل');load();},{ok:'حفظ'});
 if(!root)return;var f=root.querySelector('form'),when=root.querySelector('[data-ow-when]');
 f.addEventListener('change',function(){var o=f.querySelector('[name=outcome]:checked');when.hidden=!(o&&o.value==='promised');});}
function decorate(c,section){if(!c||!c.host||!c.data||!c.data.workspace||c.data.workspace.mode!=='live')return;if(section&&section!=='operations'&&section!=='appointments')return;
 var R=w.SSMPDRoles,a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;if(R&&R.isNursingOnly&&a&&R.isNursingOnly(a))return;   // #67: hidden for nursing alone
 state.ctx=c;state.ws=c.data.workspace.id||c.workspace;render();load();}

/* ── after «إنهاء الزيارة»: «الباقي على المريض» ── */
function afterClose(o){o=o||{};var c=o.c,ws=o.workspace||(c&&c.workspace);if(!c||!ws||typeof c.modal!=='function')return Promise.resolve(null);
 if(c.data&&c.data.workspace&&c.data.workspace.mode&&c.data.workspace.mode!=='live')return Promise.resolve(null);
 var key=o.visit_id?{visit_id:o.visit_id}:{appointment_id:o.appointment_id};
 return rpc(ws,'visit_due',key).then(function(v){var AC=w.SSMPDArrivalCollect;
  if(!v||!(+v.due>0)){if(v&&v.visit_id&&AC&&canCollect())return paidOffer(c,ws,v);return null;}
  /* owner 2026-12-04 «يفتح تحصيل تانى لما المريض ينهى الإجراء»: whoever can collect gets «تحصيل الفرق» straight away — the normal visit
     «حصّل» with the difference only; «الباقي يتأجل» is a link inside it; once paid, ONE combined receipt (arrival-collect.js) */
  if(canCollect()&&(v.invoice_ids||[]).length)return diffCollect(c,ws,v);
  return rpc(ws,'followers',{}).catch(function(){return {rows:[]};}).then(function(fl){return openOwed(c,ws,v,(fl&&fl.rows)||[]);});
 }).catch(function(){return null;});}
function paidOffer(c,ws,v){var AC=w.SSMPDArrivalCollect,cl=client();if(!AC||!AC.printOffer||!cl)return null;
 return Promise.resolve(cl.rpc('clinic_reception_arrival',{p_workspace:ws,p_action:'due',p_payload:{visit_id:v.visit_id}}))
  .then(function(r){var info=r&&r.data;if(info&&+info.paid>0)return AC.printOffer(c,ws,v.visit_id);return null;}).catch(function(){return null;});}
/* R4 (Finance 6 #1573): visit_due.due already leaves out cash held before the service; held_by names who holds it — shown, never
   asked again. A server without it sends no held_by → nothing extra. */
function heldLine(v){var hb=(v&&v.held_by)||[];if(!(+(v&&v.held)>0)||!hb.length)return '';
 return '<p class="ow-note" data-ow-held>'+hb.filter(function(h){return +h.amount>0;}).map(function(h){return 'ومع '+esc(h.holder_name||'زميل')+' <b>'+money(h.amount)+' ج.م</b> كاش قبل الخدمة (محسوب، مش هيتطلب تاني)';}).join('<br>')+'</p>';}
/* c.data is the screen as it was when «إنهاء الزيارة» was pressed; the cash taken before the service became a receipt after that. The collection reads the
   screen's data, so it is loaded again first, or «حصّل» opens on the whole invoice (N-F05). */
function fresh(c){return Promise.resolve(c&&typeof c.load==='function'?c.load():null).catch(function(){}).then(function(){var R=w.SSMPDReception,x=R&&typeof R.ctx==='function'?R.ctx():null;return x&&x.data&&x.workspace===c.workspace?x:c;});}
function diffCollect(c,ws,v){var AC=w.SSMPDArrivalCollect;if(AC&&AC.expectPrint)AC.expectPrint(ws,v.visit_id,v.patient_id);
 var wait=function(){var t0=Date.now();return new Promise(function(done){(function t(){if(!d.querySelector('.rx-modal')||Date.now()-t0>4000)return done();setTimeout(t,60);})();});};
 return Promise.all([fresh(c),wait()]).then(function(r){c=r[0];return wait();}).then(function(){if(!collectVisit(c,v.invoice_ids))return null;
  var root=d.querySelector('.rx-modal'),f=root&&root.querySelector('form');if(!f)return root;css();
  var h=root.querySelector('#rx-title');if(h)h.textContent='تحصيل الفرق — '+(v.patient_name||'');
  var p=d.createElement('div');p.className='ow-diff';p.setAttribute('data-ow-diff','');p.setAttribute('data-wide','');
  p.innerHTML='<p class="ow-note">الزيارة اتقفلت. المبلغ ده هو <b>الفرق بس</b> (اللي اتضاف جوه العيادة ومتدفعش): <b>'+money(v.due)+' ج.م</b>. بعد التحصيل بيطلع إيصال واحد للزيارة كلها.</p>'+heldLine(v)+'<button type="button" class="btn" data-ow-later>الباقي يتأجل</button>';
  f.insertBefore(p,f.firstChild);
  /* cash of this visit still with a colleague is counted already, so it is not asked for again */
  var am=f.elements.amount;if(am&&+am.value>+v.due){am.value=String(v.due);am.dispatchEvent(new Event('input',{bubbles:true}));}
  p.querySelector('[data-ow-later]').onclick=function(){root.remove();if(AC)AC.state.printFor=null;
   wait().then(function(){return rpc(ws,'followers',{}).catch(function(){return {rows:[]};});}).then(function(fl){openOwed(c,ws,v,(fl&&fl.rows)||[]);});};
  return root;});}
function openOwed(c,ws,v,followers){css();var today=cairoToday(),fu=v.follow_up||{},col=canCollect()&&(v.invoice_ids||[]).length;
 var opts='<option value="">اختار من خدمة العملاء</option>'+followers.map(function(f){return '<option value="'+esc(f.id)+'"'+(fu.follower_id===f.id?' selected':'')+'>'+esc(f.name)+'</option>';}).join('');
 var body='<div class="ow-sum" data-wide><span>'+esc(v.patient_name||'المريض')+' — الزيارة اتقفلت</span><span></span><span>الباقي على المريض</span><b>'+money(v.due)+' ج.م</b></div>'+heldLine(v)+
  '<div class="ow-seg" role="group" aria-label="الباقي يتحصّل إزاي" data-wide>'+(col?'<button type="button" data-ow-choice="collect" aria-pressed="false">حصّل دلوقتي<small>نفس «حصّل» العادي</small></button>':'')+
  '<button type="button" data-ow-choice="defer" class="on" aria-pressed="true">الباقي يتأجل<small>«على المريض» وخدمة العملاء تكلّمه</small></button></div>'+
  '<div class="ow-defer" data-ow-defer data-wide><label>هيدفع إمتى (تقريبًا)<input type="date" name="due_on" min="'+today+'" value="'+esc(fu.due_on||plusDays(today,3))+'"></label>'+
  '<label>مين يتابع (خدمة العملاء)<select name="follower_id" data-searchable>'+opts+'</select></label>'+
  '<label>ملاحظة (اختياري)<input name="note" maxlength="300" placeholder="مثلاً: هيحوّل إنستا باي آخر الأسبوع"></label>'+
  '<p class="ow-note">مفيش فلوس بتتحرك والوردية مش بتتأثر. المبلغ بيفضل على المريض وبيظهر في «مبالغ على المرضى» لحد ما يتحصّل.</p></div>';
 var choice='defer',root=c.modal('الباقي على المريض',body,function(x){
   if(choice==='collect')return Promise.resolve({collect:true});
   if(!x.due_on)throw new Error('اختار هيدفع إمتى');if(!x.follower_id)throw new Error('اختار مين من خدمة العملاء يتابع');
   return rpc(ws,'defer',{visit_id:v.visit_id,due_on:x.due_on,follower_id:x.follower_id,note:x.note||undefined}).catch(function(e){
     if(e&&e.hint==='held_covers')throw new Error('الكاش اللي اتحصّل قبل الخدمة بيغطي الباقي — مفيش حاجة تتأجل.');throw e;});
  },function(r){if(r&&r.collect){fresh(c).then(function(x){collectVisit(x,v.invoice_ids);});return;}toast('اتسجّل — هيظهر في «مبالغ على المرضى»');if(state.ctx&&state.ws)load();},{ok:'حفظ',cancel:'بعدين'});
 if(!root)return null;
 var seg=root.querySelector('.ow-seg'),def=root.querySelector('[data-ow-defer]'),ok=root.querySelector('footer [type=submit]');
 seg.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-ow-choice]');if(!b)return;choice=b.getAttribute('data-ow-choice');
  seg.querySelectorAll('[data-ow-choice]').forEach(function(x){x.classList.toggle('on',x===b);x.setAttribute('aria-pressed',String(x===b));});
  def.hidden=choice!=='defer';if(ok)ok.textContent=choice==='collect'?'افتح التحصيل':'حفظ';});
 if(w.SSMPDSelectSearch&&w.SSMPDSelectSearch.scan)try{w.SSMPDSelectSearch.scan(root);}catch(_){}
 return root;}

/* ── «💵 دفع مقدّم» on an open visit ── */
function pending(c,visitId){return ((c&&c.data&&c.data.orders)||[]).filter(function(o){return o.visit_id===visitId&&o.status==='ordered';});}
function canPrepay(c,v){return !!(v&&v.status==='open'&&canCollect()&&pending(c,v.id).length);}
/* the amount is the server's answer for this visit (visit_pays_now, 20261224350000), asked at the press; no price formula here.
   info = that answer when the caller already has it (SSMPDGotMoney); an entity's visit opens the sheet with both shares (owner 2026-12-24) */
function prepay(visitId,c,info){
 if(!info){var cl=client();if(!cl){toast('تعذر الاتصال','error');return false;}
  Promise.resolve(cl.rpc('clinic_reception_arrival',{p_workspace:c.workspace||((c.data||{}).workspace||{}).id,p_action:'due',p_payload:{visit_id:visitId}})).then(function(r){if(r&&r.error)throw r.error;
   if(!r||!r.data||!r.data.visit_id)throw new Error('الزيارة مش موجودة');var G=w.SSMPDGotMoney;if(+r.data.payer_total>0&&G&&G.open)return G.open(visitId,c);prepay(visitId,c,r.data);}).catch(function(e){toast('المبلغ ما اتحمّلش — جرّب تاني ('+msg(e)+')','error');});
  return true;}
 var v=((c&&c.data&&c.data.visits)||[]).filter(function(x){return x.id===visitId;})[0],M=w.SSMPDReceptionModules;
 if(!v||!M||!M.act){toast('افتح الزيارة تاني وجرّب','error');return false;}
 var now=info.pays_now||{},amt=r2(now.advance!=null?now.advance:info.to_collect),waiting=r2(now.waiting!=null?now.waiting:amt);if(!M.act('collect','',c))return false;
 var root=d.querySelector('.rx-modal'),f=root&&root.querySelector('form');if(!f)return true;css();
 var h=root.querySelector('#rx-title');if(h)h.textContent='دفع مقدّم — زيارة '+(v.visit_no||'');
 var set=function(n,val){var el=f.elements[n];if(!el||val==null)return;el.value=String(val);el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));};
 set('patient_id',v.patient_id);if(amt>0)set('amount',amt);
 if(!f.elements.visit_id){var vi=d.createElement('input');vi.type='hidden';vi.name='visit_id';vi.value=visitId;f.appendChild(vi);}   // the payment names its visit (20261224340000)
 var p=d.createElement('p');p.className='ow-pre';p.setAttribute('data-ow-prepay','');p.setAttribute('data-wide','');
 p.innerHTML='المبلغ ده هيتسجل <b>مدفوع مقدّم</b> للمريض (رصيد ليه)، ويتخصم لوحده أول ما كل خدمة تتنفذ. الخدمات اللي لسه متنفذتش: <b>'+money(waiting)+' ج.م</b> — تقدر تكتب مبلغ أقل لو هيدفع جزء.';
 f.insertBefore(p,f.firstChild);return true;}

w.SSMPDOwed={diffCollect:diffCollect,decorate:decorate,load:load,afterClose:afterClose,prepay:prepay,canPrepay:canPrepay,state:state,
 _t:{rowHtml:rowHtml,cardHtml:cardHtml,canCollect:canCollect,waLink:waLink,filtered:filtered,collectVisit:collectVisit}};
})(window,document);
