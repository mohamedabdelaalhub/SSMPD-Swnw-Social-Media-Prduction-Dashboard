/* «حجز موعد» بخطوات (owner 2026-12-06, approved mockup docs/ui-references/mockups/booking-wizard.html, «تمام للكل — طبق بالترتيب»).
   The long booking form is split into 4 steps — المريض / نوع الزيارة والدفع / الدكتور والخدمة والميعاد / مراجعة وتأكيد — with a progress bar
   (done steps clickable), «السابق», «التالي» (Enter = next), per-step validation, a summary that grows, «استكمل لاحقاً» (booking draft, see
   supabase/migrations/20261206230000_reception_booking_drafts.sql) and a one-line «حجز سريع» for a known patient who is here now.
   Presentation layer only: every field the booking form already has (from reception-workspace.js and every booking module) is MOVED into
   its step, never removed, and the save is the same form submit → the same clinic_reception_command book / walk_in with the same payload.
   Field map: docs/ui-references/mockups/booking-wizard-fields.md. */
(function(){'use strict';
var W=window,RPC='clinic_reception_booking_draft',pending=null,probes={};
var TITLES=['المريض','نوع الزيارة والدفع','الدكتور والخدمة والميعاد','مراجعة وتأكيد'];
var ICON={back:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg>',next:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19 12H5M11 18l-6-6 6-6"/></svg>',
 later:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 3h12v18l-6-4-6 4z"/></svg>',check:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12l5 5 9-10"/></svg>',
 bolt:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M13 2L4 14h7l-1 8 9-12h-7z"/></svg>',edit:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 20h4L19 9l-4-4L4 16z"/></svg>',
 x:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>'};
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function rpc(args){var c=W.SSMPDDb&&W.SSMPDDb.client;if(!c||!c.rpc)return Promise.reject(new Error('الاتصال مش جاهز'));return Promise.resolve(c.rpc(RPC,args)).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر الحفظ');return r?r.data:null;});}
function canDraft(ws){if(!ws)return Promise.resolve(false);if(!probes[ws])probes[ws]=rpc({p_workspace:ws,p_action:'list',p_payload:{}}).then(function(){return true;},function(){delete probes[ws];return false;});return probes[ws];}
function toast(title,sub){if(W.SSMPDToast&&typeof W.SSMPDToast.show==='function'){W.SSMPDToast.show(title+(sub?' — '+sub:''));return;}
 var t=document.createElement('div');t.className='bw-toast calm';t.setAttribute('role','status');t.innerHTML='<span class="bw-toast-h">'+ICON.check+'</span><div><b>'+esc(title)+'</b>'+(sub?'<small>'+esc(sub)+'</small>':'')+'</div><button type="button" class="bw-toast-x" data-bw-toast-x aria-label="قفل">'+ICON.x+'</button>';
 document.body.appendChild(t);t.querySelector('[data-bw-toast-x]').onclick=function(){t.remove();};setTimeout(function(){if(t.isConnected)t.remove();},6000);}
function when(iso){var d=new Date(iso);if(isNaN(d))return '';var t=new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'numeric',minute:'2-digit'}).format(d),dd=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(d),today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date()),y=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date(Date.now()-864e5));
 return (dd===today?'النهارده':dd===y?'امبارح':new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'long'}).format(d))+' '+t;}

/* which step every unit of the booking form belongs to (booking-wizard-fields.md). A finder returns an element; the element that is
   moved is its outermost box under the form / an old card / the old «خيارات متقدمة» body. */
function lab(n){return function(f){var e=f.elements[n];if(e&&e.length!==undefined&&!e.tagName)e=e[0];return e?(e.closest('label')||e):null;};}
function q(s){return function(f){return f.querySelector(s);};}
function btnBox(a){return function(f){var b=f.querySelector('[data-rx-action="'+a+'"]');return b&&(b.closest('.rx-actions')||b);};}
/* the booking's own guide note stands by itself: a direct child of the form or of its card. A note of the same class INSIDE another box
   («خدمة خارجية», «خدمة إضافية») is not it — taking one of those moved its whole row (the service!) into step 1. */
function guideNote(f){return f.querySelector(['','.rx-card > '].map(function(p){return ':scope > '+p+'.rx-guide-tip:not([data-rx-slot-hint])';}).join(','));}
var PLAN=[
 [1,guideNote],[1,q('.vzp')],[1,q('.rx-open-visit')],[1,btnBox('booking-patient-new')],[1,q('.rx-archive-search')],[1,lab('patient_id')],[1,q('[data-pvs]')],[1,q('[data-rxe-note]')],
 [1,q('[data-rx-src]')],[1,q('[data-rrf]')],[1,lab('source_evidence')],[1,lab('lead_id')],
 [2,lab('x_home')],[2,q('[data-rxe-home]')],[2,q('[data-rbp-perf]')],[2,q('[data-rpk]')],[2,lab('package_id')],[2,lab('package_visit_no')],[2,lab('package_sessions')],[2,q('[data-rbd]')],[2,q('details.rxd')],
 [3,q('[data-rx-dept]')],[3,q('[data-sl-pick]')],[3,q('[data-sl]')],[3,q('[data-rbp]')],[3,lab('service_id')],[3,q('[data-rph]')],[3,q('.rbp-total')],[3,q('.rbp-cont')],[3,q('[data-rx-external]')],[3,q('[data-rx-extras]')],[3,lab('provider_id')],[3,q('[data-dg-hint]')],
 [3,lab('device_id')],[3,lab('walk_in')],[3,lab('day')],[3,q('[data-rx-cap]')],[3,lab('starts_at')],[3,q('[data-rx-slot-hint]')],[3,q('[data-rx-custom-time]')],[3,q('[data-mt]')],
 [3,lab('duration_choice')],[3,q('[data-duration-custom]')],[3,q('.rxe-tnote')]];
var BY_NAME={patient_id:1,source:1,source_evidence:1,lead_id:1,patient_owner_provider_id:1,x_note:1,payer_kind:2,package_id:2,package_visit_no:2,package_sessions:2,discount_kind:2,x_home:2,performer_mode:2,nurse_admin_id:2,travel_minutes:2};
function nameStep(el){var ns=el.querySelectorAll?el.querySelectorAll('[name]'):[];if(el.name)ns=[el].concat(Array.prototype.slice.call(ns));for(var i=0;i<ns.length;i++){var n=ns[i].name;if(BY_NAME[n])return BY_NAME[n];if(/^(referrer_|payer_|discount_|rbd_)/.test(n))return n.indexOf('referrer_')===0?1:2;}return 3;}

function enhance(root,form,ctx){
 if(!root||!form||form.querySelector('[data-bw]'))return null;ctx=ctx||{};
 /* owner 2026-12-07 «شيل بوكس البحث تحت المريض»: «المريض» is already a searching combo with ✕ — no extra «اكتب للبحث…» box from select-search.js
    under it (it attaches on the next frame; this runs before). The archive search above stays. */
 if(form.elements.patient_id&&form.elements.patient_id.tagName==='SELECT')form.elements.patient_id.setAttribute('data-ss-off','');
 var modal=root.querySelector('.modal'),head=root.querySelector('.modal-head'),footer=form.querySelector(':scope > footer'),submit=footer&&footer.querySelector('[type=submit]'),status=form.querySelector('[data-rx-status]');
 if(!modal||!head||!footer||!submit)return null;
 var live=ctx.mode==='live',step=1,seen=1,quick=false,draftId=null,busy=false,submitting=false,pkgOn=false,pkgReady=false,polishReady=false;
 root.classList.add('bw-on');modal.classList.add('calm','bw-modal');
 /* header: back arrow at the far right (owner 2026-11-30 «الرجوع يمين»), title + «الخطوة N من 4», ✕ stays at the far left */
 var h3=head.querySelector('h3'),back=document.createElement('button');back.type='button';back.className='bw-back';back.setAttribute('data-bw-back','');back.innerHTML=ICON.back;
 head.insertBefore(back,head.firstChild);var sub=document.createElement('small');sub.className='bw-sub';sub.setAttribute('data-bw-sub','');h3.after(sub);
 if(live&&!ctx.leadId){var qb=document.createElement('button');qb.type='button';qb.className='bw-quick-btn';qb.setAttribute('data-bw-quick','');qb.innerHTML=ICON.bolt+'<span>حجز سريع</span>';sub.after(qb);qb.onclick=function(){setQuick(!quick);};}
 /* shell */
 var box=document.createElement('div');box.className='bw';box.setAttribute('data-bw','');
 box.innerHTML='<nav class="bw-steps" aria-label="خطوات الحجز">'+TITLES.map(function(t,i){return '<button type="button" class="bw-st" data-bw-go="'+(i+1)+'"><i aria-hidden="true"></i><b><span class="bw-n">'+(i+1)+'</span><span class="bw-t">'+esc(t)+'</span></b></button>';}).join('')+'</nav>'+
  '<div class="bw-quick-note" data-bw-quick-note hidden>'+ICON.bolt+'<span><b>حجز سريع</b> — مريض معروف جه دلوقتي: المريض، الخدمة والدكتور، الدفع، وأول وقت فاضي مع الدكتور. المصدر «حضور مباشر».</span></div>'+
  '<div class="bw-body"><div class="bw-main">'+[1,2,3,4].map(function(n){return '<section class="bw-pane" data-bw-pane="'+n+'"'+(n>1?' hidden':'')+'><h4 class="bw-pane-h">'+esc(TITLES[n-1])+'</h4>'+(n===4?'<div data-bw-review></div>':'')+'</section>';}).join('')+
  '<p class="bw-err" data-bw-err role="alert" hidden></p></div><aside class="bw-sum" data-bw-sum aria-label="ملخص الحجز"></aside></div>';
 form.insertBefore(box,form.firstChild);
 var panes={},main=box.querySelector('.bw-main');[1,2,3,4].forEach(function(n){panes[n]=box.querySelector('[data-bw-pane="'+n+'"]');});
 var errBox=box.querySelector('[data-bw-err]'),sumBox=box.querySelector('[data-bw-sum]');
 /* footer: «السابق» · «استكمل لاحقاً» · «التالي» ; the real submit becomes «سجّل الحجز» and shows on step 4 only; «إلغاء» stays */
 var nav=document.createElement('div');nav.className='bw-nav';nav.innerHTML='<button type="button" class="btn bw-prev" data-bw-prev>السابق</button><button type="button" class="btn bw-later" data-bw-later hidden>'+ICON.later+'<span>استكمل لاحقاً</span></button><span class="bw-hint" aria-hidden="true"><kbd>Enter</kbd> = التالي</span><span class="bw-grow"></span><button type="button" class="btn bw-next" data-bw-next></button>';
 footer.classList.add('bw-foot');footer.insertBefore(nav,footer.firstChild);var cancel=footer.querySelector('[data-rx-cancel]');if(cancel){cancel.classList.add('bw-cancel');nav.insertBefore(cancel,nav.querySelector('.bw-grow'));}
 submit.classList.add('bw-submit');submit.textContent='سجّل الحجز';nav.appendChild(submit);
 var prevB=nav.querySelector('[data-bw-prev]'),nextB=nav.querySelector('[data-bw-next]'),laterB=nav.querySelector('[data-bw-later]');
 if(!ctx.leadId)canDraft(ctx.workspace).then(function(ok){if(ok&&root.isConnected)laterB.hidden=false;});

 /* move every unit into its step */
 function isBoundary(p){return p===form||p===main||(p.classList&&(p.classList.contains('rx-card')||p.classList.contains('rx-advanced-body')||p.classList.contains('bw-pane')));}
 function unit(el){while(el&&el.parentNode&&!isBoundary(el.parentNode))el=el.parentNode;return el&&el.parentNode?el:null;}
 function stepOf(u){for(var i=0;i<PLAN.length;i++){var e=PLAN[i][1](form);if(e&&unit(e)===u)return PLAN[i][0];}return null;}
 var QUICK_UNITS=function(){return [q('.rx-archive-search')(form),lab('patient_id')(form),q('[data-rpk]')(form),q('[data-rx-dept]')(form),q('[data-rbp]')(form)||lab('service_id')(form),q('[data-rph]')(form),lab('provider_id')(form)].map(unit).filter(Boolean);};
 /* a unit is moved only when it is not in its step yet (never re-appended: a focused field keeps its focus), in plan order */
 function put(u,n,idx){var dest=panes[n];u.setAttribute('data-bw-i',String(idx));if(u.parentNode===dest)return;var before=null;Array.prototype.some.call(dest.children,function(c){var i=c.getAttribute('data-bw-i');if(i!==null&&+i>idx){before=c;return true;}return false;});dest.insertBefore(u,before);}
 function place(){var seenU=[];PLAN.forEach(function(p,i){var e=p[1](form),u=e&&unit(e);if(!u||u===box||seenU.indexOf(u)>=0)return;seenU.push(u);put(u,p[0],i);});
  /* anything a module added that the plan does not know: by its field names (rule 11 — never dropped) */
  Array.prototype.slice.call(form.children).concat(Array.prototype.slice.call(form.querySelectorAll('.rx-card > *, .rx-advanced-body > *'))).forEach(function(c){
   if(c===box||c===footer||c===status||c.tagName==='H4'||c.tagName==='SUMMARY'||c.hasAttribute('data-rxe')||c.classList.contains('rx-card')||(c.tagName==='DETAILS'&&c.classList.contains('rx-advanced')&&!c.classList.contains('rxd')))return;
   if(c.tagName==='SPAN'&&c.hidden)return;if(seenU.indexOf(c)>=0)return;if(!c.querySelector('[name]')&&!c.name&&!c.textContent.trim())return;put(c,nameStep(c),999);});
  form.querySelectorAll('.rx-card').forEach(function(c){c.hidden=!Array.prototype.some.call(c.children,function(x){return x.tagName!=='H4';});});
  form.querySelectorAll('details.rx-advanced:not(.rxd)').forEach(function(d){var b=d.querySelector('.rx-advanced-body');d.hidden=!b||!b.children.length;});
  /* «حجز سريع»: only the marked units show; anything a module (re)inserts stays hidden by CSS from the start, so nothing jumps under the pointer */
  form.querySelectorAll('[data-bw-keep]').forEach(function(c){c.removeAttribute('data-bw-keep');});if(quick)QUICK_UNITS().forEach(function(c){c.setAttribute('data-bw-keep','');});if(pkgReady)pkgTile();if(polishReady)polish();}
 place();
 var mo=new MutationObserver(function(ms){if(pkgReady&&form.querySelector("[data-rpk] label.rpk-opt")&&!form.querySelector("[data-bw-pkg]"))pkgTile();if(ms.some(function(m){return Array.prototype.some.call(m.addedNodes,function(n){return n.nodeType===1&&((quick&&n.parentNode&&n.parentNode.hasAttribute&&n.parentNode.hasAttribute('data-bw-pane'))||(!(n.closest&&n.closest('[data-bw-pane]'))&&n!==box&&!(n.closest&&n.closest('.bw-nav'))));});}))place();});
 mo.observe(form,{childList:true,subtree:true});

 /* starts_at as time chips (the select stays the field the save reads) */
 /* at most 24 chips from the chosen / nearest time on; «كل المواعيد (N)» shows the full list (the select) instead */
 var allSlots=false;
 function chips(){var sel=form.elements.starts_at;if(!sel||!sel.options)return;var l=sel.closest('label');if(!l)return;var wrap=l.querySelector('[data-bw-slots]');
  var opts=Array.prototype.filter.call(sel.options,function(o){return o.value&&o.value!=='__custom__';}),custom=Array.prototype.find.call(sel.options,function(o){return o.value==='__custom__';});
  if(!wrap){wrap=document.createElement('div');wrap.className='bw-slots';wrap.setAttribute('data-bw-slots','');wrap.setAttribute('role','group');wrap.setAttribute('aria-label','المواعيد المتاحة');l.appendChild(wrap);}
  var use=opts.length>0&&!allSlots;l.classList.toggle('bw-has-slots',use);if(!use){wrap.innerHTML=opts.length?'<button type="button" class="bw-slot bw-slot-more" data-bw-slots-few>المواعيد كأزرار</button>':'';return;}
  var at=Math.max(0,opts.findIndex(function(o){return o.value===sel.value;})),from=opts.length>24?Math.min(at,opts.length-23):0,show=opts.slice(from,from+(opts.length>24?23:24));
  function chip(o){var t=o.textContent.replace(/\s*—.*$/,'').replace(/\(.*?\)/g,'').trim(),sug=/أقرب ميعاد/.test(o.textContent);return '<button type="button" class="bw-slot'+(o.value===sel.value?' on':'')+(sug?' sug':'')+'" data-bw-slot="'+esc(o.value)+'" aria-pressed="'+(o.value===sel.value)+'">'+esc(t)+'</button>';}
  wrap.innerHTML=show.map(chip).join('')+(custom?'<button type="button" class="bw-slot'+(sel.value==='__custom__'?' on':'')+'" data-bw-slot="__custom__" aria-pressed="'+(sel.value==='__custom__')+'">وقت تاني…</button>':'')+(opts.length>show.length?'<button type="button" class="bw-slot bw-slot-more" data-bw-slots-all>كل المواعيد ('+opts.length+')</button>':'');}
 var so=form.elements.starts_at;if(so){new MutationObserver(chips).observe(so,{childList:true});so.addEventListener('change',chips);chips();}
 form.addEventListener('click',function(e){var m=e.target.closest&&e.target.closest('[data-bw-slots-all],[data-bw-slots-few]');if(m){allSlots=m.hasAttribute('data-bw-slots-all');chips();return;}var b=e.target.closest&&e.target.closest('[data-bw-slot]');if(!b)return;var sel=form.elements.starts_at;sel.value=b.getAttribute('data-bw-slot');sel.dispatchEvent(new Event('change',{bubbles:true}));});

 /* the day as 7 chips of its week (سبت…جمعة, today marked) bound to the date field; «تاريخ تاني…» opens the date field itself */
 var WD=['سبت','أحد','اتنين','تلات','أربع','خميس','جمعة'];
 function ymd(d){return d.toISOString().slice(0,10);}
 function todayCairo(){return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());}
 function dayChips(){var inp=form.elements.day;if(!inp||inp.type!=='date')return;var l=inp.closest('label');if(!l)return;var wrap=l.querySelector('[data-bw-days]');
  if(!wrap){wrap=document.createElement('div');wrap.className='bw-days';wrap.setAttribute('data-bw-days','');wrap.setAttribute('role','group');wrap.setAttribute('aria-label','أيام الأسبوع');l.appendChild(wrap);l.classList.add('bw-has-days');}
  var cur=inp.value||todayCairo(),t=todayCairo(),c=new Date(cur+'T00:00:00Z');if(isNaN(c))return;var start=new Date(c.getTime()-((c.getUTCDay()+1)%7)*864e5);
  var html='';for(var i=0;i<7;i++){var d=new Date(start.getTime()+i*864e5),v=ymd(d),off=(inp.min&&v<inp.min)||(inp.max&&v>inp.max)||v<t;
   html+='<button type="button" class="bw-day'+(v===cur?' on':'')+(v===t?' today':'')+'" data-bw-day="'+v+'" aria-pressed="'+(v===cur)+'"'+(off?' disabled':'')+'><span>'+WD[i]+'</span><b class="bw-num">'+d.getUTCDate()+'</b>'+(v===t?'<small>النهارده</small>':'')+'</button>';}
  var free=l.classList.contains('bw-day-free');
  wrap.innerHTML=html+'<button type="button" class="bw-day bw-day-more'+(free?' on':'')+'" data-bw-day-free aria-pressed="'+free+'"><span>تاريخ</span><b>تاني…</b></button>';}
 /* the doctor's day load (reception-day-capacity.js text) as a bar under the days — the same words, no second number */
 function capBar(){var cap=form.querySelector('[data-rx-cap]'),l=form.elements.day&&form.elements.day.closest('label');if(!l)return;var bar=l.querySelector('[data-bw-capbar]');
  var txt=cap&&!cap.hidden?cap.textContent.trim():'',m=txt.match(/(\d+)\s*من\s*(\d+)/);
  if(!m){if(bar)bar.hidden=true;panes[3].classList.remove('bw-capbar-on');return;}
  if(!bar){bar=document.createElement('div');bar.className='bw-capbar';bar.setAttribute('data-bw-capbar','');bar.setAttribute('role','status');l.appendChild(bar);}
  var pct=Math.min(100,Math.round(100*(+m[1])/Math.max(1,+m[2])));bar.hidden=false;
  bar.innerHTML='<span>'+esc(txt.replace(/^المحجوز عند الدكتور في اليوم ده:\s*/,'يوم الدكتور: المحجوز '))+'</span><i aria-hidden="true"><b style="width:'+pct+'%"'+(pct>=100?' class="full"':'')+'></b></i>';panes[3].classList.add('bw-capbar-on');}
 form.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-bw-day],[data-bw-day-free]');if(!b)return;var inp=form.elements.day,l=inp.closest('label');
  if(b.hasAttribute('data-bw-day-free')){l.classList.toggle('bw-day-free');dayChips();if(l.classList.contains('bw-day-free')){try{inp.focus();if(inp.showPicker)inp.showPicker();}catch(_){}}return;}
  if(inp.value!==b.getAttribute('data-bw-day')){inp.value=b.getAttribute('data-bw-day');inp.dispatchEvent(new Event('input',{bubbles:true}));inp.dispatchEvent(new Event('change',{bubbles:true}));}dayChips();});
 if(form.elements.day){form.elements.day.addEventListener('change',dayChips);form.elements.day.addEventListener('input',dayChips);dayChips();}
 var capEl=form.querySelector('[data-rx-cap]');if(capEl){new MutationObserver(capBar).observe(capEl,{childList:true,characterData:true,subtree:true,attributes:true,attributeFilter:['hidden']});capBar();}
 /* «باكج» as the 4th tile of «طريقة الدفع» (mockup). It opens the package fields that already exist (package_id / package_visit_no — the same
    fields, the same values sent). What happens with the payment type is exactly today's rule (reception-payer-kind.js): once a package is
    chosen the payment type is not used (its choices are disabled, nothing is sent for it) — the package is the payment. Picking كاش / تأمين /
    نقابة again clears the package in the same click. The package's first open visit fills the service (reception-services.js). */
 function pkgUnits(){return [lab('package_id')(form),lab('package_visit_no')(form),lab('package_sessions')(form)].map(function(x){return x&&unit(x);}).filter(Boolean);}
 function pkgTile(){var rpk=form.querySelector('[data-rpk]'),first=rpk&&rpk.querySelector('label.rpk-opt'),pk=form.elements.package_id;if(!first||!pk)return;var grid=first.parentNode,tile=grid.querySelector('[data-bw-pkg]');
  if(!tile){tile=document.createElement('button');tile.type='button';tile.className='rpk-opt bw-pkg-tile';tile.setAttribute('data-bw-pkg','');tile.innerHTML='<span>باكج<small>الزيارة من باكج المريض</small></span>';grid.appendChild(tile);grid.classList.add('bw-pkg-grid');}
  var note=rpk.querySelector('[data-bw-pkg-note]');if(!note){note=document.createElement('p');note.className='bw-pkg-note';note.setAttribute('data-bw-pkg-note','');note.textContent='الحجز من باكج: اختار الباكج ورقم الزيارة تحت — الخدمة بتتحدد من زيارة الباكج، والباكج هو طريقة الدفع (مش محتاج كاش / تأمين / نقابة). لو اخترت كاش / تأمين / نقابة الباكج بيتشال.';grid.after(note);}
  if(pk.value)pkgOn=true;pk.required=pkgOn;rpk.classList.toggle('bw-pkg-mode',pkgOn);tile.classList.toggle('is-on',pkgOn);tile.setAttribute('aria-pressed',String(pkgOn));note.hidden=!pkgOn;
  pkgUnits().forEach(function(u){u.classList.toggle('bw-pkg-hide',!pkgOn);});}
 form.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('[data-bw-pkg]');if(!t)return;pkgOn=!pkgOn;var pk=form.elements.package_id;
  if(!pkgOn&&pk&&pk.value){pk.value='';pk.dispatchEvent(new Event('change',{bubbles:true}));var vn=form.elements.package_visit_no;if(vn){vn.value='';vn.dispatchEvent(new Event('change',{bubbles:true}));}}
  pkgTile();if(pkgOn&&pk){try{pk.focus();}catch(_){}}});
 /* كاش / تأمين / نقابة while in package mode: the SAME click leaves package mode — the package is cleared (today's payer module enables its
    choices again right away) and the clicked choice is picked; the package fields fold away after the click (nothing moves under the pointer) */
 form.addEventListener('click',function(e){if(!pkgOn)return;var l=e.target.closest&&e.target.closest('[data-rpk] label.rpk-opt');if(!l)return;pkgOn=false;var pk=form.elements.package_id;
  if(pk&&pk.value){pk.value='';pk.dispatchEvent(new Event('change',{bubbles:true}));var vn=form.elements.package_visit_no;if(vn){vn.value='';vn.dispatchEvent(new Event('change',{bubbles:true}));}}
  var r=l.querySelector('input[type=radio]');if(r&&!r.disabled&&!r.checked){r.checked=true;r.dispatchEvent(new Event('change',{bubbles:true}));}
  setTimeout(pkgTile,0);},true);
 pkgReady=true;pkgTile();

 /* ── polish (coordinator review of the approved mockup) — every control below drives the EXISTING field; same values sent ── */
 var HALO={center:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 21V8l8-5 8 5v13"/><path d="M9 21v-6h6v6"/><path d="M12 8v4M10 10h4"/></svg>',
  home:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 11l9-7 9 7"/><path d="M5 10v10h14V10"/><path d="M10 20v-5h4v5"/></svg>',
  doc:'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 3h7l5 5v13H7z"/><path d="M14 3v5h5"/></svg>',
  multi:'<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="4" y="4" width="7" height="7" rx="1.5"/><rect x="13" y="4" width="7" height="7" rx="1.5"/><rect x="4" y="13" width="7" height="7" rx="1.5"/><path d="M14 16.5l2 2 4-4"/></svg>'};
 /* 1) «مكان الخدمة»: two big cards bound to the existing x_home checkbox (its sub-fields stay right under them) */
 function placeCards(){var cb=form.elements.x_home;if(!cb||cb.type!=='checkbox')return;var lab0=cb.closest('label');var box2=form.querySelector('[data-bw-place]');
  if(!box2){box2=document.createElement('div');box2.className='bw-place';box2.setAttribute('data-bw-place','');box2.setAttribute('data-wide','');
   box2.innerHTML='<h5 class="bw-sec">مكان الخدمة <b class="bw-req">*</b></h5><div class="bw-tiles" role="radiogroup" aria-label="مكان الخدمة"><button type="button" class="bw-tile" role="radio" data-bw-home="0"><span class="bw-halo">'+HALO.center+'</span><span><b>في المركز</b><small>المريض جاي العيادة</small></span></button><button type="button" class="bw-tile" role="radio" data-bw-home="1"><span class="bw-halo">'+HALO.home+'</span><span><b>زيارة منزلية</b><small>بيتحدد مين هيروح، والعنوان، ووقت الطريق</small></span></button></div>';
   put(box2,2,10.5);}
  if(lab0)lab0.classList.add('bw-home-src');
  box2.querySelectorAll('[data-bw-home]').forEach(function(b){var on=(b.getAttribute('data-bw-home')==='1')===cb.checked;b.classList.toggle('on',on);b.setAttribute('aria-checked',String(on));b.disabled=cb.disabled;});}
 form.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-bw-home]');if(!b)return;var cb=form.elements.x_home,want=b.getAttribute('data-bw-home')==='1';if(cb&&!cb.disabled&&cb.checked!==want){cb.checked=want;cb.dispatchEvent(new Event('change',{bubbles:true}));}placeCards();});
 /* 2) «خصم»: one chips row (مفيش خصم + the existing discount_kind choices) bound to the existing switch + discount_kind radios */
 function discChips(){var rbd=form.querySelector('[data-rbd]'),sw=rbd&&rbd.querySelector('[data-rbd-on]');if(!sw)return;var row=rbd.querySelector('[data-bw-disc]');
  var radios=Array.prototype.slice.call(rbd.querySelectorAll('input[name="discount_kind"]'));
  if(!row){row=document.createElement('div');row.className='bw-disc';row.setAttribute('data-bw-disc','');rbd.insertBefore(row,rbd.firstChild);rbd.classList.add('bw-disc-on');}
  var cur=sw.checked?((radios.find(function(r){return r.checked;})||{}).value||''):'';
  row.innerHTML='<h5 class="bw-sec">خصم <small>— اختياري</small></h5><div class="bw-chips" role="radiogroup" aria-label="الخصم">'+[['','مفيش خصم']].concat(radios.map(function(r){var t=r.closest('label');return [r.value,(t&&t.textContent||r.value).trim()];})).map(function(c){var on=c[0]===cur;return '<button type="button" class="bw-chip'+(on?' on':'')+'" role="radio" aria-checked="'+on+'" data-bw-disc-v="'+esc(c[0])+'">'+esc(c[1])+'</button>';}).join('')+'</div>';}
 form.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-bw-disc-v]');if(!b)return;var rbd=form.querySelector('[data-rbd]'),sw=rbd.querySelector('[data-rbd-on]'),v=b.getAttribute('data-bw-disc-v');
  if(!v){if(sw.checked){sw.checked=false;sw.dispatchEvent(new Event('change',{bubbles:true}));}}
  else{if(!sw.checked){sw.checked=true;sw.dispatchEvent(new Event('change',{bubbles:true}));}var r=rbd.querySelector('input[name="discount_kind"][value="'+v+'"]');if(r&&!r.checked){r.checked=true;r.dispatchEvent(new Event('change',{bubbles:true}));}}
  discChips();});
 /* 4) doctors as cards (name + grade) when the list is short; the searchable list stays for long lists (rule 12) */
 function docCards(){var sel=form.elements.provider_id;if(!sel)return;var l=sel.closest('label');if(!l)return;var wrap=l.querySelector('[data-bw-docs]');
  var opts=Array.prototype.filter.call(sel.options,function(o){return o.value&&!o.disabled;});
  if(!wrap){wrap=document.createElement('div');wrap.className='bw-docs';wrap.setAttribute('data-bw-docs','');wrap.setAttribute('role','radiogroup');wrap.setAttribute('aria-label','الطبيب');l.appendChild(wrap);}
  var use=opts.length>0&&opts.length<=8;l.classList.toggle('bw-has-docs',use);if(!use){wrap.innerHTML='';return;}
  wrap.innerHTML=opts.map(function(o){var parts=o.textContent.split(' — '),name=parts[0].trim(),extra=parts.slice(1).join(' — ').trim(),on=o.value===sel.value;
   return '<button type="button" class="bw-doc'+(on?' on':'')+'" role="radio" aria-checked="'+on+'" data-bw-doc="'+esc(o.value)+'"><span class="bw-av" aria-hidden="true">'+esc(name.replace(/^د\.\s*/,'').charAt(0))+'</span><span class="bw-doc-n"><b>'+esc(name)+'</b>'+(extra?'<small>'+esc(extra)+'</small>':'')+'</span></button>';}).join('');}
 form.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-bw-doc]');if(!b)return;var sel=form.elements.provider_id,v=b.getAttribute('data-bw-doc');if(sel.value!==v){sel.value=v;sel.dispatchEvent(new Event('change',{bubbles:true}));}docCards();});
 if(form.elements.provider_id){new MutationObserver(docCards).observe(form.elements.provider_id,{childList:true,subtree:true,characterData:true});form.elements.provider_id.addEventListener('change',docCards);}
 /* 5) the permanent patient note: one line «+ ملاحظة دائمة للمريض» that opens it (open by itself when it already has text) */
 function noteRow(){var n=form.querySelector('[data-rxe-note]');if(!n)return;var ta=n.querySelector('textarea');var b=form.querySelector('[data-bw-note]');
  if(!b){b=document.createElement('button');b.type='button';b.className='bw-addline';b.setAttribute('data-bw-note','');b.innerHTML='<span aria-hidden="true">+</span> ملاحظة دائمة للمريض <small>(اختياري)</small>';}
  if(b.nextSibling!==n)n.parentNode.insertBefore(b,n);if(n.getAttribute('data-bw-i'))b.setAttribute('data-bw-i',String(+n.getAttribute('data-bw-i')-0.5));
  var open=n.classList.contains('bw-note-open')||!!(ta&&ta.value.trim());n.classList.toggle('bw-note-open',open);b.hidden=open;}
 form.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-bw-note]');if(!b)return;var n=form.querySelector('[data-rxe-note]');n.classList.add('bw-note-open');noteRow();var ta=n.querySelector('textarea');if(ta)try{ta.focus();}catch(_){}});
 function polish(){placeCards();discChips();docCards();noteRow();var mp=form.querySelector('[data-mp-booking]');if(mp&&!mp.querySelector('svg')){mp.classList.add('bw-quiet');mp.innerHTML=HALO.multi+'<span>'+esc(mp.textContent.replace(/^[☑\s]+/,''))+'</span>';}var ad=form.querySelector('[data-rx-add-extra]');if(ad)ad.classList.add('bw-quiet');
  var rxd=form.querySelector('details.rxd');if(rxd&&!rxd.querySelector('[data-bw-docbtn]')){var sm=rxd.querySelector('summary');if(sm){var t=sm.textContent;sm.innerHTML='<span class="bw-halo sm">'+HALO.doc+'</span><span class="bw-rxd-t"><b>مستندات المريض</b><small>اختياري — '+esc(t.replace(/^.*?—\s*/,''))+'</small></span><span class="bw-out" data-bw-docbtn>اختار ملف</span>';}}}
 form.addEventListener('change',function(e){var n=e.target&&e.target.name;if(n==='x_home')placeCards();if(n==='discount_kind'||(e.target&&e.target.hasAttribute&&e.target.hasAttribute('data-rbd-on')))discChips();});
 polishReady=true;polish();

 /* validation of one step: the browser's own field rules + the required «مصدر الحجز» */
 function fieldsOf(n){return Array.prototype.filter.call(form.elements,function(el){return el.closest('[data-bw-pane]')===panes[n]&&!(quick&&!el.closest('[data-bw-keep]'));});}
 function visible(el){return !!(el.getClientRects&&el.getClientRects().length);}
 function bad(msg){errBox.textContent=msg;errBox.hidden=!msg;if(errHome&&errBox.parentNode!==errHome)errHome.appendChild(errBox);}
 /* the missing field by its own name, right under it and in view: the line used to stand at the foot of the window, below the screen, with words glued
    from the field's choices («كاشالمريض بيدفع — …»), so «التالي» looked dead (screen check 2026-12-31) */
 var errHome=errBox.parentNode;
 function badAt(el){var v=el.validity||{},list=el.getAttribute('role')==='combobox',miss=v.valueMissing||list,own=!el.name&&el.id&&form.querySelector('label[for="'+el.id+'"]'),name=(own?own.textContent.trim():label(el))||'الخانة دي',
   near=el.closest('.rx-combo-field,label,fieldset');
  if(el.type==='radio'){var all=form.querySelectorAll('input[name="'+el.name+'"]'),last=all[all.length-1];near=el;while(near!==form&&!near.contains(last))near=near.parentElement;}   /* under the whole group of choices */
  bad(name+' — '+(list||miss&&el.tagName==='SELECT'?'لازم تختار من القايمة':miss?(el.type==='radio'?'لازم تختار واحد من الاختيارات':/^(date|time)$/.test(el.type)?'لازم تختار هنا':'لازم تكتب هنا'):(el.validationMessage||'كمّل الخانة دي')));
  while(near&&!visible(near)&&near!==form)near=near.parentElement;if(near&&near!==form&&!near.hasAttribute('data-bw-pane'))near.after(errBox);
  try{if(visible(el)&&!list)el.focus({preventScroll:true});var r=errBox.getBoundingClientRect(),at=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);if(!at||!errBox.contains(at))errBox.scrollIntoView({block:'center'});}catch(_){}}   /* a search list does not pop open by itself; the page moves only when the line is out of sight */
 function check(n,report){bad('');var list=fieldsOf(n);for(var i=0;i<list.length;i++){var el=list[i];if(pkgOn&&el.name==='payer_kind')continue;if(el.willValidate&&!el.checkValidity()){if(report)badAt(el);return false;}}
  if(n===1&&form.elements.source&&!quick){var v=form.elements.source.value,src=form.querySelector('[data-rx-src]');if(!v||v==='unknown'){if(report&&src){src.classList.add('is-bad');var er=src.querySelector('[data-rx-src-err]');if(er)er.hidden=false;try{src.scrollIntoView({block:'center'});}catch(_){}bad('اختار مصدر الحجز الأول — المريض جه منين؟');}return false;}
   if(v==='doctor_referral'){var rk=form.querySelector('input[name="referrer_kind"]:checked');if(!rk||!rk.value){if(report)bad('اختار الدكتور المحوِّل — من المركز أو من بره');return false;}}}
  return true;}
 function stepWithInvalid(){for(var n=1;n<=3;n++)if(!check(n,false))return n;return 0;}

 /* summary + review */
 function txt(el){if(!el)return '';if(el.tagName==='SELECT'){var o=el.selectedOptions&&el.selectedOptions[0];return o&&el.value?o.textContent.trim():'';}return (el.value||'').trim();}
 function optText(r){var l=r.closest('label');if(!l)return r.value;var c=l.cloneNode(true);c.querySelectorAll('small,input,.rpk-opt-note').forEach(function(x){x.remove();});var b=c.querySelector('b,strong');return ((b||c).textContent||r.value).replace(/\s+/g,' ').trim();}
 function radioText(n){var r=form.querySelector('input[name="'+n+'"]:checked');if(!r||!r.value)return '';return optText(r);}
 function svc(){var id=form.elements.service_id&&form.elements.service_id.value,d=ctx.data||{};return (d.services||[]).find(function(s){return s.id===id;});}
 function money(n){return window.SSMPDMoney.format(n,{unit:'ج.م'});}
 function when3(){var f=form.elements;if(f.walk_in&&f.walk_in.checked)return 'حضور دلوقتي — أول وقت فاضي';var d=f.day&&f.day.value,t=f.starts_at&&f.starts_at.value==='__custom__'?(f.custom_time&&f.custom_time.value):txt(f.starts_at);if(!d)return '';var dd=new Date(d+'T12:00:00Z');return new Intl.DateTimeFormat('ar-EG-u-nu-latn',{weekday:'long',day:'numeric',month:'long',timeZone:'UTC'}).format(dd)+(t?' · '+String(t).replace(/\s*—.*$/,''):'');}
 function rows(){var f=form.elements,s=svc(),home=f.x_home&&f.x_home.checked;return [
  [1,'المريض',txt(f.patient_id)],[1,'المصدر',txt(f.source)],
  [2,'الزيارة',(home?'زيارة منزلية':'في المركز')+(pkgOn&&f.package_id&&f.package_id.value?' · باكج':radioText('payer_kind')?' · '+radioText('payer_kind'):'')],
  [3,'الخدمة',s?s.name:txt(f.service_id)],[3,'الدكتور',txt(f.provider_id)],[3,'الميعاد',when3()]];}
 function paintSum(){var r=rows(),s=svc();sumBox.innerHTML='<h5>ملخص الحجز</h5><dl>'+r.map(function(x){return '<div class="'+(x[2]?'':'is-empty')+'"><dt>'+esc(x[1])+'</dt><dd>'+(x[2]?esc(x[2]):'—')+'</dd></div>';}).join('')+'</dl>'+(s&&s.price!=null?'<p class="bw-sum-price"><span>سعر الخدمة</span><b class="bw-num">'+esc(money(s.price))+'</b></p>':'');}
 var NAME_LABEL={payer_kind:'طريقة الدفع',payer_mode:'الزيارة بتتحسب',payer_entity_id:'الجهة',discount_kind:'الخصم',referrer_kind:'الطبيب المحوِّل',performer_mode:'مين هينفّذ',source:'مصدر الحجز',patient_id:'المريض',service_id:'الخدمة',provider_id:'الطبيب',day:'تاريخ الحجز',starts_at:'الوقت',walk_in:'حضور بدون ميعاد',x_home:'زيارة منزلية',manual_time:'ميعاد يدوي',manual_reason_kind:'سبب الميعاد اليدوي',duration_choice:'مدة الجلسة',quantity:'عدد الخدمة',source_evidence:'مصدر المعلومة',lead_id:'الليد المرتبط',device_id:'الجهاز المحجوز',package_id:'الباكج',package_visit_no:'رقم زيارة الباكج',continuation_of:'جلسة استكمال',custom_time:'الوقت اللي تختاره'};
 function label(el){if(NAME_LABEL[el.name])return NAME_LABEL[el.name];var l=el.closest('label');if(l){var t='';l.childNodes.forEach(function(n){if(n.nodeType===3)t+=n.textContent;else if(n.tagName==='SPAN'||n.tagName==='B'||n.tagName==='SMALL'&&!t)t+=n.textContent;});t=t.replace(/\*/g,'').replace(/\s+/g,' ').trim();if(t)return t;}var fs=el.closest('fieldset');if(fs&&fs.querySelector('legend'))return fs.querySelector('legend').textContent.replace(/\*.*$/,'').trim();return el.getAttribute('aria-label')||el.name;}
 function shown(el){var v;if(el.type==='hidden'||el.type==='file'||el.disabled||el.name==='custom_time'&&!(form.elements.starts_at&&form.elements.starts_at.value==='__custom__'))return '';
  for(var pp=el.parentElement;pp&&!pp.hasAttribute('data-bw-pane');pp=pp.parentElement)if(pp.hidden&&!pp.classList.contains('rx-src-sel'))return '';
  if(el.type==='radio'){if(!el.checked||!el.value)return '';v=optText(el);}
  else if(el.type==='checkbox'){if(!el.checked)return '';v='نعم';}else if(el.tagName==='SELECT'){v=txt(el);}else v=(el.value||'').trim();
  return v||'';}
 function review(){var html='';[1,2,3].forEach(function(n){var items=[],dup={};fieldsOf(n).forEach(function(el){if(!el.name||dup[el.name])return;var v=shown(el);if(!v)return;dup[el.name]=1;items.push('<div><dt>'+esc(label(el))+'</dt><dd>'+esc(v)+'</dd></div>');});
   html+='<section class="bw-rv"><header><h5>'+esc(TITLES[n-1])+'</h5><button type="button" class="btn bw-edit" data-bw-edit="'+n+'">'+ICON.edit+'<span>تعديل</span></button></header><dl>'+(items.join('')||'<div><dd class="bw-muted">مفيش بيانات</dd></div>')+'</dl></section>';});
  var s=svc(),money2=form.querySelectorAll('[data-rpk-csum]:not([hidden]),[data-rpk-usum]:not([hidden]),[data-rpk-xsum]:not([hidden]),[data-rbd-ask]:not([hidden]),.rbp-total:not([hidden])');
  html+='<section class="bw-rv bw-money"><header><h5>الحساب</h5></header><dl>'+(s&&s.price!=null?'<div><dt>سعر الخدمة</dt><dd class="bw-num">'+esc(money(s.price))+'</dd></div>':'')+Array.prototype.map.call(money2,function(m){return '<div><dd>'+esc(m.textContent.replace(/\s+/g,' ').trim())+'</dd></div>';}).join('')+'</dl></section>';
  panes[4].querySelector('[data-bw-review]').innerHTML=html;}

 function paint(){[1,2,3,4].forEach(function(n){panes[n].hidden=quick?n===4:n!==step;});
  box.querySelectorAll('[data-bw-go]').forEach(function(b){var n=+b.getAttribute('data-bw-go');b.classList.toggle('on',n===step);b.classList.toggle('done',n<step||n<=seen&&n!==step&&check(n,false));b.setAttribute('aria-current',n===step?'step':'false');b.disabled=quick||(n>seen&&n!==step+1);});
  box.querySelector('.bw-steps').hidden=quick;box.classList.toggle('is-quick',quick);box.querySelector('[data-bw-quick-note]').hidden=!quick;var qb=head.querySelector('[data-bw-quick]');if(qb){qb.classList.toggle('on',quick);qb.setAttribute('aria-pressed',String(quick));qb.querySelector('span').textContent=quick?'رجوع للحجز بالخطوات':'حجز سريع';}
  sub.textContent=quick?'حجز سريع — مريض موجود دلوقتي':'الخطوة '+step+' من 4 — '+TITLES[step-1];
  prevB.hidden=quick||step===1;nextB.hidden=quick||step===4;submit.hidden=!(quick||step===4);submit.textContent=quick?'احجز دلوقتي':'سجّل الحجز';
  nextB.innerHTML='<span>التالي — '+esc(TITLES[step]||'')+'</span>'+ICON.next;laterB.disabled=busy;
  if(step===4&&!quick)review();paintSum();}
 function go(n,validate){if(n<1||n>4||n===step)return;if(validate&&n>step){for(var k=step;k<n;k++)if(!check(k,true)){if(k!==step){step=k;paint();check(k,true);}return;}}bad('');step=n;seen=Math.max(seen,n);paint();/* focus the step title (a search list must not pop open by itself) */var hh=panes[n].querySelector('.bw-pane-h');if(hh){hh.tabIndex=-1;try{hh.focus({preventScroll:true});}catch(_){}}try{modal.scrollTop=0;box.scrollTop=0;}catch(_){}}
 function next(){go(step+1,true);}
 function setQuick(on){quick=!!on;var f=form.elements;if(quick){if(f.walk_in&&!f.walk_in.checked){f.walk_in.checked=true;f.walk_in.dispatchEvent(new Event('change',{bubbles:true}));}if(f.source&&f.source.value!=='walk_in'){f.source.value='walk_in';f.source.dispatchEvent(new Event('change',{bubbles:true}));}}
  else if(f.walk_in&&f.walk_in.checked){f.walk_in.checked=false;f.walk_in.dispatchEvent(new Event('change',{bubbles:true}));}
  bad('');place();paint();}
 back.onclick=function(){if(quick)return setQuick(false);if(step>1)go(step-1);else{var c=root.querySelector('.modal-close');if(c)c.click();}};
 back.setAttribute('aria-label','رجوع');
 prevB.onclick=function(){go(step-1);};nextB.onclick=next;
 box.querySelector('.bw-steps').addEventListener('click',function(e){var b=e.target.closest('[data-bw-go]');if(b&&!b.disabled)go(+b.getAttribute('data-bw-go'),true);});
 panes[4].addEventListener('click',function(e){var b=e.target.closest('[data-bw-edit]');if(b)go(+b.getAttribute('data-bw-edit'));});
 form.addEventListener('change',function(){paintSum();if(errBox.textContent)bad('');});form.addEventListener('input',function(){paintSum();});
 /* Enter = «التالي» on steps 1–3 (a field that uses Enter itself — search lists — keeps it) */
 form.addEventListener('keydown',function(e){if(e.key!=='Enter'||e.defaultPrevented||quick||step===4||e.isComposing)return;var t=e.target;if(!t||t.tagName==='TEXTAREA'||t.tagName==='BUTTON'||t.type==='submit')return;if(!t.closest('[data-bw-pane]'))return;e.preventDefault();next();});
 /* «سجّل الحجز»: a step that is still missing something opens instead of saving */
 /* the browser checks the form BEFORE «submit» fires: a missing field on a hidden step used to block the save with no message at all
    (owner bug 2026-12-17). So the check runs on the click itself, and any field the browser still refuses opens its step with a message. */
 var invArmed=false;submit.addEventListener('click',function(e){var n=stepWithInvalid();if(!n){invArmed=true;setTimeout(function(){invArmed=false;},0);return;}e.preventDefault();e.stopImmediatePropagation();if(!quick){step=n;seen=Math.max(seen,n);paint();}check(n,true);},true);
 var invShown=false;form.addEventListener('invalid',function(e){if(!invArmed||invShown)return;invShown=true;setTimeout(function(){invShown=false;},0);var el=e.target,p=el.closest&&el.closest('[data-bw-pane]'),n=p?+p.getAttribute('data-bw-pane'):0;
  if(n&&!quick&&n!==step){step=n;seen=Math.max(seen,n);paint();}if(visible(el))return;badAt(el);},true);
 root.addEventListener('submit',function(e){var n=stepWithInvalid();if(n){if(!quick){step=n;seen=Math.max(seen,n);paint();}check(n,true);e.preventDefault();e.stopImmediatePropagation();return;}submitting=true;},true);
 if(status)new MutationObserver(function(){if(status.textContent.trim()){submitting=false;}}).observe(status,{childList:true,characterData:true,subtree:true});
 /* saved (the modal goes away only after a successful save): its draft is done */
 new MutationObserver(function(ms,o){if(root.isConnected)return;o.disconnect();mo.disconnect();if(submitting&&draftId)rpc({p_workspace:ctx.workspace,p_action:'delete',p_payload:{id:draftId}}).then(refreshCards,refreshCards);}).observe(root.parentNode||document.body,{childList:true});

 /* «استكمل لاحقاً» */
 function values(){var o={};Array.prototype.forEach.call(form.elements,function(el){if(!el.name||el.type==='file'||el.disabled)return;if((el.type==='radio'||el.type==='checkbox')&&!el.checked)return;if(el.type==='checkbox'){o[el.name]=true;return;}if(o[el.name]!==undefined)return;o[el.name]=el.value;});return o;}
 function patientLabel(){var p=form.elements.patient_id,t=txt(p);if(t)return t;var s=form.querySelector('.rx-archive-search input');return s&&s.value.trim()?s.value.trim():'مريض جديد';}
 laterB.onclick=function(){if(busy)return;busy=true;laterB.disabled=true;var pid=form.elements.patient_id&&form.elements.patient_id.value||null;
  rpc({p_workspace:ctx.workspace,p_action:'save',p_payload:{id:draftId,patient_id:/^[0-9a-f-]{36}$/i.test(pid||'')?pid:null,patient_label:patientLabel(),step:step,values:values()}}).then(function(r){
   draftId=r&&r.id||draftId;submitting=false;toast('اتحفظت مسودة الحجز','تلاقيها في «حجوزات مش مكتملة» — المسودة مش بتحجز الميعاد، وبتتمسح بعد 24 ساعة');var c=root.querySelector('.modal-close');busy=false;if(c)c.click();refreshCards();
  },function(e){busy=false;laterB.disabled=false;bad('المسودة ما اتحفظتش: '+(e&&e.message||e));});};

 /* continue a draft: put its values back (dependent lists fill one after the other), then open its step */
 function applyDraft(d){draftId=d.id;var v=d.values||{},ORDER=['patient_id','source','patient_owner_provider_id','referrer_kind','x_home','payer_kind','department','service_id','provider_id','walk_in','day','starts_at'];
  var names=Object.keys(v).sort(function(a,b){var ia=ORDER.indexOf(a),ib=ORDER.indexOf(b);return (ia<0?99:ia)-(ib<0?99:ib);});
  function setOne(n){var el=form.elements[n],val=v[n];if(!el)return false;if(el.length!==undefined&&!el.tagName){var hit=Array.prototype.find.call(el,function(x){return x.value===String(val);});if(hit&&!hit.checked){hit.checked=true;hit.dispatchEvent(new Event('change',{bubbles:true}));}return !!hit;}
   if(el.type==='checkbox'){if(!!val!==el.checked){el.checked=!!val;el.dispatchEvent(new Event('change',{bubbles:true}));}return true;}
   if(el.tagName==='SELECT'&&!Array.prototype.some.call(el.options,function(o){return o.value===String(val);}))return false;
   if(el.value!==String(val)){el.value=String(val);el.dispatchEvent(new Event('change',{bubbles:true}));el.dispatchEvent(new Event('input',{bubbles:true}));}return true;}
  var dept=form.querySelector('[data-rx-dept]');if(dept&&v.service_id){var s=((ctx.data||{}).services||[]).find(function(x){return x.id===v.service_id;});if(s&&s.department&&Array.prototype.some.call(dept.options,function(o){return o.value===s.department;})){dept.value=s.department;dept.dispatchEvent(new Event('change',{bubbles:true}));}}
  var left=names.slice(),pass=0;(function run(){left=left.filter(function(n){return !setOne(n);});pass++;if(left.length&&(pass<6||form._rpkWait&&pass<40))return setTimeout(run,80);step=Math.min(Math.max(+d.step||1,1),4);seen=step;paint();})();}
 if(pending&&pending.patient_id===(ctx.patientId||null)){var d=pending;pending=null;setTimeout(function(){applyDraft(d);},0);}
 else if(pending&&!pending.patient_id&&!ctx.patientId){var d2=pending;pending=null;setTimeout(function(){applyDraft(d2);},0);}
 paint();
 return {go:go,step:function(){return step;},quick:setQuick};
}

/* «حجوزات مش مكتملة» on the reception screen (timeline section) — every reception member of the workspace sees every draft */
var cardCtx=null;
function refreshCards(){if(cardCtx)decorate(cardCtx.ctx,cardCtx.section);}
function decorate(ctx,section){cardCtx={ctx:ctx,section:section};var host=ctx&&ctx.host;if(!host||!host.isConnected)return;var old=host.querySelector('[data-bw-drafts]');
 if(section!=='appointments'||!ctx.workspace){if(old)old.remove();return;}
 canDraft(ctx.workspace).then(function(ok){if(!ok){var o=host.querySelector('[data-bw-drafts]');if(o)o.remove();return null;}return rpc({p_workspace:ctx.workspace,p_action:'list',p_payload:{}});}).then(function(list){
  if(!list)return;var o=host.querySelector('[data-bw-drafts]');if(!list.length){if(o)o.remove();return;}
  var card=o||document.createElement('section');card.className='bw-drafts calm';card.setAttribute('data-bw-drafts','');
  card.innerHTML='<header class="bw-dr-head"><span class="calm-status orange">مسودات</span><h3>حجوزات مش مكتملة <span class="bw-num">('+list.length+')</span></h3><span class="bw-grow"></span><small>بتتمسح لوحدها بعد 24 ساعة</small></header>'+
   '<p class="bw-dr-note">المسودة <b>مش بتحجز الميعاد</b> — الميعاد بيتحجز بس لما حد يدوس «سجّل الحجز». ظاهرة لكل موظفي الاستقبال علشان اللي بعدك في الوردية يقدر يكمّلها.</p>'+
   '<div class="bw-dr-list">'+list.map(function(d){var lbl=d.patient_label||'مريض جديد';return '<article class="bw-dr-row" data-bw-draft="'+esc(d.id)+'"><span class="bw-dr-av" aria-hidden="true">'+esc(lbl.trim().charAt(0))+'</span>'+
    '<div class="bw-dr-who"><b>'+esc(lbl)+'</b><small><span class="bw-mini" aria-hidden="true">'+[1,2,3,4].map(function(n){return '<i'+(n<=d.step?' class="on"':'')+'></i>';}).join('')+'</span> وقفت عند الخطوة '+d.step+' من 4 — '+esc(TITLES[d.step-1])+'</small></div>'+
    '<div class="bw-dr-by"><b>'+esc(d.created_by_name||'—')+'</b><small>'+esc(when(d.updated_at||d.created_at))+'</small></div>'+
    '<div class="bw-dr-acts"><button type="button" class="btn bw-dr-go" data-bw-draft-go="'+esc(d.id)+'">كمّل</button><button type="button" class="bw-dr-x" data-bw-draft-x="'+esc(d.id)+'" aria-label="امسح مسودة '+esc(lbl)+'">'+ICON.x+'</button></div></article>';}).join('')+'</div>';
  if(!o){var tl=host.querySelector('[data-tl]')||host.querySelector('.rx-tl');if(tl)tl.before(card);else host.appendChild(card);}
  card.onclick=function(e){var g=e.target.closest('[data-bw-draft-go]'),x=e.target.closest('[data-bw-draft-x]');
   if(g){var d=list.find(function(r){return r.id===g.getAttribute('data-bw-draft-go');});if(!d)return;pending=d;if(typeof ctx.book==='function')ctx.book(d.patient_id||undefined);return;}
   if(x){var dd=list.find(function(r){return r.id===x.getAttribute('data-bw-draft-x');});if(!dd)return;if(!W.confirm('تمسح مسودة حجز «'+(dd.patient_label||'مريض جديد')+'»؟ مفيش حجز هيتلغي — المسودة بس.'))return;
    rpc({p_workspace:ctx.workspace,p_action:'delete',p_payload:{id:dd.id}}).then(refreshCards,function(err){W.alert('ما اتمسحتش: '+(err&&err.message||err));});}};
 }).catch(function(){});}

W.SSMPDBookingWizard={enhance:enhance,decorate:decorate,_setPending:function(d){pending=d;}};
})();
