/* «زراير المريض» — phase 1 (owner «موافق على زراير المريض» 2026-11-29, mockup docs/ui-references/mockups/patient-actions.html @4aab294e).
   One search above «تشغيل اليوم» (name / phone / file no.: today's bookings + the patient archive) and a tap on a patient card open the
   same panel: patient strip with facts the system already knows → the blue «الخطوة الجاية» bar → six big buttons → «كمان» → «⋯ المزيد».
   NO new action and NO RPC: every button is a button the system already has, pressed through its own handler —
   the card's buttons through SSMPDTodayOps.press (so a button is offered only when the card would show it to this role, rule 9),
   the bookings-section buttons through the reception context (c.book / c.act), the fix panel through SSMPDFixVisit.
   Role gates mirror today-operations.js can(): booking / cancel / package / confirm = reception, customer service, GM, super admin;
   collect = reception or controlled finance. Nursing sees the next step, «كمان» and «⋯» only. Nothing is removed: the card, its «⋯»,
   «إجراءات سريعة», «في غلط في زيارة» and the assistant stay as they are. */
(function(w,d){'use strict';
if(w.SSMPDPatientActions)return;
var LOW={hold:1,help:1,qr:1,priority:1,sandbox_feedback:1};/* < 5 clicks in 2 weeks (heatmap 14–29 Nov) → end of «⋯ المزيد» */
var STATUS={expected:'متوقع',on_the_way:'في الطريق',waiting:'في الانتظار',called:'اتنادى عليه',in_service:'جوه الكشف',on_hold:'انتظار نتيجة',completed:'خلّص',no_show:'لم يحضر',cancelled:'ملغي'};
var FLOW=[['arrive','وصل'],['call','نادي'],['consultation_start','بدأ الكشف'],['visit_complete','إنهاء الزيارة'],['collect_due','حصّل']];
var ICON={next:'<path d="M3 11v2a1 1 0 0 0 1 1h2l5 4V6L6 10H4a1 1 0 0 0-1 1zM16 9a4 4 0 0 1 0 6"/>',
 book:'<rect x="3" y="4" width="18" height="18" rx="2"/><path d="M16 2v4M8 2v4M3 10h18M12 13v6M9 16h6"/>',
 collect:'<rect x="2" y="6" width="20" height="12" rx="2"/><circle cx="12" cy="12" r="2.5"/>',
 fix:'<path d="M14.7 6.3a4 4 0 0 0-5.4 5.4L3 18v3h3l6.3-6.3a4 4 0 0 0 5.4-5.4l-2.5 2.5-2.4-.6-.6-2.4z"/>',
 resched:'<rect x="3" y="4" width="18" height="18" rx="2"/><path d="M16 2v4M8 2v4M3 10h18M12 14v3l2 1"/>',
 cancel:'<circle cx="12" cy="12" r="9"/><path d="m15 9-6 6M9 9l6 6"/>',
 pkg:'<path d="M21 8 12 3 3 8v8l9 5 9-5z"/><path d="M3 8l9 5 9-5M12 13v8"/>',
 search:'<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>'};
function svg(k){return '<svg viewBox="0 0 24 24" aria-hidden="true">'+ICON[k]+'</svg>';}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n,{unit:'ج.م'});}
function hhmm(v){var t=new Date(v);if(!v||isNaN(t))return '';return new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'numeric',minute:'2-digit'}).format(t);}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'info');}
function T(){return w.SSMPDTodayOps;}
function ctx(){return T()&&T().context&&T().context();}
function live(){var c=ctx();return !!(c&&c.data&&c.data.workspace&&c.data.workspace.mode==='live'&&!T().isTrial());}
function norm(v){v=String(v==null?'':v).trim().toLowerCase().replace(/[٠-٩]/g,function(n){return '٠١٢٣٤٥٦٧٨٩'.indexOf(n);});
 return v.replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[\u064B-\u065F\u0670\u0640]/g,'').replace(/\s+/g,' ');}
/* «⋯ المزيد» with type-to-search + ✕ (owner 2026-12-04 «موافق خانة بحث جوه «⋯ المزيد»», rules 10 and 12).
   items = [{label}], attr = the data-* attribute the caller binds (index into its own list). Only HIDES non-matching
   buttons while typing; nothing is removed or re-gated (rules 9 and 11). */
function restMenu(items,attr){if(!items||!items.length)return '';
 return '<details class="pa-rest" data-pa-rest-box><summary>⋯ المزيد</summary><div class="pa-rest-menu">'+
  '<p class="pa-rest-head"><input type="search" data-pa-rest-q placeholder="اكتب اسم الزرار…" aria-label="بحث في المزيد من زراير المريض" autocomplete="off"><button type="button" class="pa-rest-x" data-pa-rest-x aria-label="قفل">✕</button></p>'+
  items.map(function(x,i){return '<button type="button" class="pa-small" '+attr+'="'+i+'">'+esc(x.label)+'</button>';}).join('')+
  '<p class="pa-rest-none" data-pa-rest-none hidden>مفيش زرار بالاسم ده هنا.</p></div></details>';}
function restFilter(q){var box=q.closest('.pa-rest-menu');if(!box)return;var t=norm(q.value),n=0;
 box.querySelectorAll('.pa-small').forEach(function(b){var ok=!t||norm(b.textContent).indexOf(t)!==-1;b.hidden=!ok;if(ok)n++;});
 var none=box.querySelector('[data-pa-rest-none]');if(none)none.hidden=n>0;}
d.addEventListener('input',function(e){var q=e.target&&e.target.closest&&e.target.closest('[data-pa-rest-q]');if(q)restFilter(q);});
d.addEventListener('keydown',function(e){var q=e.target&&e.target.closest&&e.target.closest('[data-pa-rest-q]');if(!q)return;
 if(e.key==='Escape'&&q.value){e.preventDefault();e.stopPropagation();q.value='';restFilter(q);}
 else if(e.key==='Enter'){var f=[].filter.call(q.closest('.pa-rest-menu').querySelectorAll('.pa-small'),function(b){return !b.hidden;});if(f.length===1){e.preventDefault();f[0].click();}}},true);
d.addEventListener('click',function(e){var x=e.target&&e.target.closest&&e.target.closest('[data-pa-rest-x]');if(!x)return;var det=x.closest('details'),q=det&&det.querySelector('[data-pa-rest-q]');if(q){q.value='';restFilter(q);}if(det)det.open=false;});
/* same gates as today-operations.js can() */
function roles(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,r=w.SSMPDRoles;return a?(r&&r.rolesOf?r.rolesOf(a):[a.role]):[];}
function hasRole(list){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,mine=roles();if(a&&list.indexOf(a.role)!==-1)return true;return list.some(function(r){return mine.indexOf(r)!==-1;});}
function financeAllowed(kind){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,r=w.SSMPDRoles;return !!(a&&r&&r.isControlledFinance&&r.isControlledFinance(a)&&r.canModuleAction&&r.canModuleAction(a,'accounting',kind));}
function can(kind){if(hasRole(['super_admin','general_manager']))return true;
 if(kind==='book')return hasRole(['reception','customer_service']);
 if(kind==='collect')return hasRole(['reception'])||financeAllowed('create');
 if(kind==='fix')return hasRole(['reception'])||financeAllowed('create');
 return false;}

/* ---------- model: what this patient can do now ---------- */
function raw(id){var c=ctx();return c&&c.data&&(c.data.appointments||[]).find(function(x){return x.id===id;});}
function journey(id){return (T().appointments()||[]).find(function(x){return x.id===id;});}
function activePackage(pid){var c=ctx();return !!(pid&&c&&c.data&&(c.data.packages||[]).some(function(k){return k.patient_id===pid&&k.status==='active';}));}
function model(id){
 var a=journey(id);if(!a)return null;var r=raw(id)||{},c=ctx(),acts=T().actions(id),by={};
 acts.forEach(function(x){if(!by[x.name])by[x.name]=x;});
 var next=acts.filter(function(x){return x.primary;})[0]||null;
 var LP=w.SSMPDLegacyPackage,pk=false;try{pk=!!(LP&&LP.canUse&&live()&&can('book')&&LP.canUse(r,c.data));}catch(e){pk=false;}
 var visitOrders=a.visit_id&&c&&c.data?(c.data.orders||[]).filter(function(o){return o.visit_id===a.visit_id&&o.status==='ordered';}):[];
 var cancels=[];
 if(by.no_show)cancels.push({k:'press',x:by.no_show,label:'لم يحضر',hint:'المريض ما جاش'});
 if(live()&&can('book')&&r.status==='booked')cancels.push({k:'act',act:'cancel',label:'إلغاء الحجز',hint:'بيتلغي علطول ومش بيترجّع'});
 if(by.visit_detail&&visitOrders.length)cancels.push({k:'press',x:by.visit_detail,label:'إلغاء خدمة لسه ماتنفذتش',hint:'من تفاصيل الزيارة'});
 if(by.visit_void)cancels.push({k:'press',x:by.visit_void,label:'الزيارة اتسجلت غلط',hint:'طلب للحسابات'});
 var fixable=!!(w.SSMPDFixVisit&&w.SSMPDFixVisit.openFor&&(by.change_service||by.visit_void||by.visit_reopen||by.visit_discount||by.booking_discount||by.collect_due));
 var due=a.can_view_finance&&Number(a.patient_due)>0;
 var paidVisit=!!(live()&&w.SSMPDFixVisitMoney&&a.can_view_finance&&Number(a.patient_paid)>0);
 var big=[
  {key:'book',icon:'book',label:'حجز / تسجيل',show:can('book')&&live(),on:!!r.patient_id,sub:r.patient_id?'حجز جديد لنفس الملف — من غير ملف مكرر':'افتح الحجز من «الحجز والاستقبال»'},
  {key:'collect',icon:'collect',label:'تحصيل',show:can('collect'),on:!!by.collect_due,x:by.collect_due,sub:by.collect_due?'عليه '+money(a.patient_due)+(credit(r.patient_id)>0?' · له رصيد '+money(credit(r.patient_id)):''):(due?'التحصيل بيظهر بعد «إنهاء الزيارة»':'مفيش مبلغ مستني'),hot:!!by.collect_due},
  {key:'fix',icon:'fix',label:'تصليح خدمة أو سعر',show:can('fix'),on:fixable||paidVisit,hot:paidVisit,sub:paidVisit?'اتحصّل — بيروح للمدير المالي أو الإدارة':fixable?'تغيير الخدمة أو الخصم':'مفيش تصليح متاح دلوقتي'},
  {key:'resched',icon:'resched',label:'تغيير ميعاد',show:can('book'),on:!!by.reschedule,x:by.reschedule,sub:by.reschedule?'الميعاد دلوقتي '+hhmm(a.starts_at):'الميعاد بيتغيّر قبل الوصول بس'},
  {key:'cancel',icon:'cancel',label:'إلغاء أو مجاش',show:can('book'),on:cancels.length>0,sub:cancels.length?cancels.map(function(o){return o.label;}).join(' · '):'مفيش حاجة تتلغي دلوقتي'},
  {key:'pkg',icon:'pkg',label:'جلسة من الباكج',show:can('book')&&live()&&(pk||activePackage(r.patient_id)),on:pk||activePackage(r.patient_id),sub:pkgSub(r.patient_id,pk)}
 ];
 var extra=[];
 if(by.visit_detail)extra.push({label:'تفاصيل الزيارة',x:by.visit_detail});
 var disc=by.visit_discount||by.booking_discount;if(disc)extra.push({label:'خصم على الزيارة',x:disc});
 if(by.visit_detail&&visitOrders.length)extra.push({label:'تنفيذ',x:by.visit_detail});
 if(live()&&can('book')&&r.status==='booked'&&!r.confirmed_at)extra.push({label:'تأكيد الحجز',act:'confirm'});
 /* «⋯ المزيد» = the card's own «⋯» menu, unchanged (rule 11), the rarely used last */
 var rest=acts.filter(function(x){return !x.primary;}).sort(function(p,q){return (LOW[p.name]?1:0)-(LOW[q.name]?1:0);});
 return {by:by,a:a,r:r,next:next,big:big.filter(function(b){return b.show;}),cancels:cancels,extra:extra,rest:rest,pk:pk,due:due};
}

/* ---------- panel ---------- */
var openId=null,lastFocus=null;
function close(){var m=d.querySelector('[data-pa]');if(m)m.remove();openId=null;d.removeEventListener('keydown',onKey);if(lastFocus&&lastFocus.focus&&lastFocus.isConnected)lastFocus.focus();}
function onKey(e){if(e.key==='Escape'){e.preventDefault();close();}}
function sheet(){var m=d.querySelector('[data-pa]');if(m)return m;lastFocus=d.activeElement;m=d.createElement('div');m.className='pa-sheet';m.setAttribute('data-pa','');m.setAttribute('role','dialog');m.setAttribute('aria-modal','true');m.setAttribute('aria-label','زراير المريض');
 m.innerHTML='<div class="pa-box" data-pa-box></div>';d.body.appendChild(m);m.addEventListener('click',function(e){if(e.target===m)close();});d.addEventListener('keydown',onKey);return m;}
function head(name,sub,initial){return '<div class="pa-h"><span class="pa-av" aria-hidden="true">'+esc(initial||String(name||'؟').trim().charAt(0)||'؟')+'</span><span class="pa-ht"><b>'+esc(name||'مريض')+'</b><small>'+esc(sub||'')+'</small></span><button type="button" class="pa-x" data-pa-close aria-label="إغلاق" title="إغلاق">✕</button></div>';}
function facts(m){var a=m.a,out=[];out.push([a.queue_status==='expected'||a.queue_status==='on_the_way'||a.queue_status==='cancelled'||a.queue_status==='no_show'?'neutral':'ok',STATUS[a.queue_status]||a.queue_status]);
 if(a.starts_at)out.push(['neutral',hhmm(a.starts_at)+(a.provider_name?' · '+a.provider_name:'')]);
 if(m.pk||activePackage(m.r.patient_id))out.push(['pk','عنده باكج نشط']);
 if(a.can_view_finance){if(Number(a.patient_due)>0)out.push(['warn','عليه '+money(a.patient_due)]);else if(Number(a.patient_paid)>0)out.push(['ok','اتحصّل '+money(a.patient_paid)]);}
 return '<div class="pa-facts">'+out.map(function(f){return '<span class="pa-f pa-f-'+f[0]+'">'+esc(f[1])+'</span>';}).join('')+'</div>';}
function nextBar(m){if(!m.next)return '';var i=FLOW.map(function(f){return f[0];}).indexOf(m.next.name);
 var flow=i<0?'':'<span class="pa-flow">'+FLOW.map(function(f,j){return j<i?f[1]+' ✓':j===i?'<em>'+f[1]+'</em>':f[1];}).join(' <i>←</i> ')+'</span>';
 /* «حصّل» with the panel's own amount (500 ج.م, not the card's 500.00 ج.م); every other label is the card's own */
 var label=m.next.name==='collect_due'&&m.a.can_view_finance&&Number(m.a.patient_due)>0?'حصّل '+money(m.a.patient_due):m.next.label;
 return '<button type="button" class="pa-next" data-pa-next><span class="pa-next-ic">'+svg('next')+'</span><span class="pa-next-t"><small>الخطوة الجاية</small><b>'+esc(label)+'</b></span>'+flow+'</button>';}
function bigBtns(m){return m.big.length?'<div class="pa-acts">'+m.big.map(function(b){return '<button type="button" class="pa-act'+(b.hot?' is-hot':'')+(b.on?'':' is-off')+'" data-pa-big="'+b.key+'"'+(b.on?'':' aria-disabled="true"')+'><span class="pa-ic">'+svg(b.icon)+'</span><b>'+esc(b.label)+'</b><small>'+esc(b.sub)+'</small></button>';}).join('')+'</div>':'';}
function smalls(m){var row=m.extra.map(function(x,i){return '<button type="button" class="pa-small" data-pa-extra="'+i+'">'+esc(x.label)+'</button>';}).join('');
 var rest=restMenu(m.rest,'data-pa-rest');
 return (row||rest)?'<div class="pa-smalls">'+(row?'<span class="pa-lbl">كمان</span>'+row:'')+rest+'</div>':'';}
function press(x){close();if(!T().press(x.name,x.id,x.v2))toast('تعذر فتح الإجراء — افتح «تشغيل اليوم» وجرّب تاني.','error');}
function act(name,id){var c=ctx();close();if(!c||!c.act){toast('افتح «خدمات العيادات الخارجية» وجرّب تاني.','error');return;}c.act(name,id);}
function render(id){/* phase 4: nursing roles get their own buttons (العلامات الحيوية / تنفيذ / صرف مستلزمات) — patient-actions-nursing.js */
 if(w.SSMPDPatientActionsNursing&&w.SSMPDPatientActionsNursing.mine()){w.SSMPDPatientActionsNursing.open(id);return;}
 var m=model(id);if(!m){close();toast('الحجز ده مش ظاهر في اليوم المعروض','error');return;}openId=id;
 var box=sheet().querySelector('[data-pa-box]');
 box.innerHTML=head(m.a.patient_name,[m.a.file_no?'ملف '+m.a.file_no:'',m.a.service_name].filter(Boolean).join(' · '))+'<div class="pa-b">'+facts(m)+nextBar(m)+bigBtns(m)+smalls(m)+
  (!m.next&&!m.big.some(function(b){return b.on;})&&!m.extra.length&&!m.rest.length?'<p class="pa-note">مفيش إجراء متاح ليك على المريض ده دلوقتي.</p>':'')+'</div>';
 box.querySelector('[data-pa-close]').onclick=close;
 var nb=box.querySelector('[data-pa-next]');if(nb)nb.onclick=function(){press(m.next);};
 box.querySelectorAll('[data-pa-big]').forEach(function(b){b.onclick=function(){var k=b.getAttribute('data-pa-big'),it=m.big.filter(function(x){return x.key===k;})[0];if(!it||!it.on)return;
  if(k==='resched')press(it.x);
  else if(k==='collect')collectWin(m,id,it.x);
  else if(k==='book'){var c=ctx();close();if(c&&c.book){c.book(m.r.patient_id);smartBooking(m.r.patient_id);}}
  else if(k==='fix')fixWin(m,id,by(m));
  else if(k==='pkg')pkgWin(m,id);
  else if(k==='cancel'){if(m.cancels.length===1)runCancel(m.cancels[0],id);else chooser(m,id);}};});
 box.querySelectorAll('[data-pa-extra]').forEach(function(b){b.onclick=function(){var x=m.extra[+b.getAttribute('data-pa-extra')];if(x.act)act(x.act,id);else press(x.x);};});
 box.querySelectorAll('[data-pa-rest]').forEach(function(b){b.onclick=function(){press(m.rest[+b.getAttribute('data-pa-rest')]);};});
 var f=box.querySelector('[data-pa-next]')||box.querySelector('.pa-act:not(.is-off)')||box.querySelector('[data-pa-close]');if(f)f.focus({preventScroll:true});}
function runCancel(o,id){if(o.k==='act')act(o.act,id);else press(o.x);}
function chooser(m,id){var box=d.querySelector('[data-pa-box]');if(!box)return;
 box.innerHTML=head(m.a.patient_name,'تلغي إيه؟')+'<div class="pa-b"><button type="button" class="pa-back" data-pa-back>→ رجوع</button>'+m.cancels.map(function(o,i){return '<button type="button" class="pa-choice" data-pa-c="'+i+'"><b>'+esc(o.label)+'</b><small>'+esc(o.hint)+'</small></button>';}).join('')+'</div>';
 box.querySelector('[data-pa-close]').onclick=close;box.querySelector('[data-pa-back]').onclick=function(){render(id);};
 box.querySelectorAll('[data-pa-c]').forEach(function(b){b.onclick=function(){runCancel(m.cancels[+b.getAttribute('data-pa-c')],id);};});
 box.querySelector('[data-pa-back]').focus({preventScroll:true});}
/* a patient from the archive with no booking on the day shown: only «حجز / تسجيل» (same path as «ملفات المرضى» → «اختيار نفس الملف») */
function renderPatient(p){var box=sheet().querySelector('[data-pa-box]'),ok=can('book')&&live();
 box.innerHTML=head(p.full_name,[p.patient_code?'ملف '+p.patient_code:'',p.phone||''].filter(Boolean).join(' · '))+'<div class="pa-b"><div class="pa-facts"><span class="pa-f pa-f-neutral">مفيش حجز في اليوم المعروض</span></div>'+
  (ok&&!String(p.phone||'').replace(/\D/g,'')?'<label class="pa-phone">الملف ده مالوش تليفون — اكتب رقم موبايل المريض (هيتسجّل في الاستقبال بس)<input type="tel" inputmode="tel" dir="ltr" maxlength="20" autocomplete="off" placeholder="01xxxxxxxxx" data-pa-phone aria-label="رقم موبايل المريض"></label>':'')+
  (ok?'<div class="pa-acts"><button type="button" class="pa-act" data-pa-bookp><span class="pa-ic">'+svg('book')+'</span><b>حجز / تسجيل</b><small>حجز جديد على نفس الملف — من غير ملف مكرر</small></button></div>':'<p class="pa-note">الحجز من الاستقبال.</p>')+'</div>';
 box.querySelector('[data-pa-close]').onclick=close;
 var b=box.querySelector('[data-pa-bookp]');if(b)b.onclick=function(){var c=ctx();if(!c)return;
  /* a file with no phone (2026-12-08): the mobile goes on the reception's copy only (patient_attach {phone}, mig 20261208140000) */
  var ph=box.querySelector('[data-pa-phone]');if(ph){var dg=String(ph.value||'').replace(/[٠-٩]/g,function(n){return '٠١٢٣٤٥٦٧٨٩'.indexOf(n);}).replace(/\D/g,'').replace(/^0020/,'0').replace(/^20(?=1\d{9}$)/,'0');
   if(!/^01[0125]\d{8}$/.test(dg)){toast('اكتب رقم موبايل صحيح (01xxxxxxxxx).','error');ph.focus();return;}(w.SSMPDAttachPhones=w.SSMPDAttachPhones||{})[p.id]=dg;}
  b.disabled=true;
  var known=(c.data.patients||[]).find(function(x){return x.archive_patient_id===p.id||x.id===p.id;});
  Promise.resolve(known?known.id:c.command('patient_attach',{patient_id:p.id},crypto.randomUUID()).then(function(linked){return Promise.resolve(c.load&&c.load()).then(function(){return linked.id;});}))
   .then(function(pid){close();(ctx()||c).book(pid);smartBooking(pid);}).catch(function(e){b.disabled=false;toast((e&&e.message)||'تعذر فتح الحجز','error');});};
 var f=box.querySelector('[data-pa-bookp]')||box.querySelector('[data-pa-close]');if(f)f.focus({preventScroll:true});}

/* ---------- phase 2: «تحصيل» with the previous credit, «جلسة من الباكج», package visible in «حجز / تسجيل» ----------
   Still no new action: «حصّل» opens the existing «تسجيل تحصيل» (every invoice of the visit ticked, «راجع قبل ما تحصّل», method,
   the receipt image box, the excess question); «ادفع من رصيده» opens the existing «استخدام رصيد سابق للمريض» (credit_apply) for the
   first open invoice — PR #1006 prefills that window with this invoice and min(credit, due); «اخصم جلسة» = the existing use-package
   (order_use_package); «باكج مدفوع قبل السيستم» = the existing legacy-package request. */
function patientOf(pid){var c=ctx();return pid&&c&&c.data?(c.data.patients||[]).find(function(x){return x.id===pid;}):null;}
function credit(pid){var p=patientOf(pid);return p?Math.max(0,Number(p.credit)||0):0;}
function openInvoices(pid){var c=ctx();return pid&&c&&c.data?(c.data.invoices||[]).filter(function(i){return i.patient_id===pid&&Number(i.due)>0;}):[];}
function packagesOf(pid){var c=ctx();return pid&&c&&c.data?(c.data.packages||[]).filter(function(k){return k.patient_id===pid&&k.status==='active';}):[];}
function pkgDone(k){var nos=[];(k.lines||[]).forEach(function(l){if(nos.indexOf(l.visit_no)<0)nos.push(l.visit_no);});
 return nos.filter(function(n){return (k.lines||[]).filter(function(l){return l.visit_no===n;}).every(function(l){return +l.used>=+l.quantity;});}).length;}
function pkgSub(pid,pk){var ks=packagesOf(pid),k=ks[0];if(!k)return pk?'خصم جلسة النهارده من الباكج':'بيتفتح بعد الوصول';
 var tot=+k.visits||0,done=pkgDone(k);return (tot?'فاضل '+Math.max(0,tot-done)+' من '+tot:'باكج نشط')+(pk?' — خصم جلسة النهارده':' — الخصم بعد الوصول');}
function backTo(){return '<button type="button" class="pa-back" data-pa-back>→ رجوع</button>';}
function wireWin(box,id){box.querySelector('[data-pa-close]').onclick=close;var b=box.querySelector('[data-pa-back]');if(b){b.onclick=function(){render(id);};b.focus({preventScroll:true});}}
function collectWin(m,id,x){var pid=m.r.patient_id,cr=credit(pid),inv=openInvoices(pid);
 if(!(cr>0)||!inv.length||!can('collect')){press(x);return;}
 var box=d.querySelector('[data-pa-box]');if(!box)return;var tot=inv.reduce(function(t,i){return t+Number(i.due);},0),use=Math.min(cr,Number(inv[0].due)||0);
 box.innerHTML=head(m.a.patient_name,'تحصيل')+'<div class="pa-b" data-pa-win="collect">'+backTo()+
  '<div class="pa-lines">'+inv.map(function(i){return '<div class="pa-line"><span class="pa-tick" aria-hidden="true"></span><span class="pa-lt">'+esc(i.description||'فاتورة')+'</span><b class="pa-num">'+esc(money(i.due))+'</b></div>';}).join('')+'</div>'+
  '<div class="pa-total"><span>عليه دلوقتي</span><b>'+esc(money(tot))+'</b></div>'+
  '<div class="pa-auto pa-auto-ok">له رصيد سابق <b>'+esc(money(cr))+'</b> — تقدر تخصم منه الأول.</div>'+
  '<button type="button" class="pa-choice is-main" data-pa-credit><b>ادفع من رصيده — '+esc(money(use))+'</b><small>بيتخصم من رصيده على «'+esc(inv[0].description||'الفاتورة')+'»، ومفيش فلوس جديدة بتدخل الدرج</small></button>'+
  '<button type="button" class="pa-choice" data-pa-collect><b>حصّل '+esc(money(tot))+'</b><small>«تسجيل تحصيل»: كل الفواتير متعلّمة، والمراجعة قبل الحفظ، وصورة الإيصال لغير الكاش</small></button></div>';
 wireWin(box,id);
 box.querySelector('[data-pa-credit]').onclick=function(){act('credit_apply',inv[0].id);};
 box.querySelector('[data-pa-collect]').onclick=function(){press(x);};}
function pkgWin(m,id){var pid=m.r.patient_id,ks=packagesOf(pid),box=d.querySelector('[data-pa-box]');if(!box)return;
 var legacy=live()&&can('book')&&w.SSMPDLegacyPackage;
 box.innerHTML=head(m.a.patient_name,'جلسة من الباكج')+'<div class="pa-b" data-pa-win="pkg">'+backTo()+
  (ks.length?ks.map(function(k){var tot=+k.visits||0,done=pkgDone(k),dots='';for(var i=0;i<tot&&i<24;i++)dots+='<i class="'+(i<done?'used':i===done?'next':'')+'"></i>';
   return '<div class="pa-pkg"><b>'+esc(k.name||'باكج')+'</b>'+(tot?'<span class="pa-dots" role="img" aria-label="'+done+' جلسات اتاخدت من '+tot+'">'+dots+'</span><small>اتاخد '+done+' من '+tot+' · فاضل '+Math.max(0,tot-done)+'</small>':'')+(k.expires_on?'<small>ينتهي '+esc(k.expires_on)+'</small>':'')+'</div>';}).join(''):'<p class="pa-note">مفيش باكج نشط ظاهر للمريض ده.</p>')+
  (m.pk?'<div class="pa-auto pa-auto-ok">الخدمة اللي على الزيارة دي موجودة في باكجه — المريض مش هيدفع حاجة عنها.</div><button type="button" class="pa-choice is-main" data-pa-use><b>اخصم جلسة</b><small>بتختار الجلسة في النافذة اللي جاية</small></button>':
   '<div class="pa-auto">الخصم من الباكج بيتفتح بعد ما المريض يوصل وتتطلب الخدمة على الزيارة.</div>')+
  (legacy?'<button type="button" class="pa-choice" data-pa-legacy><b>باكج مدفوع قبل السيستم</b><small>اتدفع قبل الداشبورد ومش ظاهر؟ سجّله — بيروح للموافقة</small></button>':'')+'</div>';
 wireWin(box,id);
 var u=box.querySelector('[data-pa-use]');if(u)u.onclick=function(){act('use-package',id);};
 var l=box.querySelector('[data-pa-legacy]');if(l)l.onclick=function(){act('legacy-package',pid);};}
/* ---------- phase 3: «تصليح خدمة أو سعر» → «إيه اللي غلط؟» ----------
   Built on public.clinic_reception_receipt_fix_context (#1005, applied): what was collected, the user's own drawer (can it pay out?),
   the patient credit, a pending fix. Choices 1–3 open the reception chat's windows (fix-visit-money.js: receipt_amount_fix /
   credit_note [+ refund_now] or service_void / refund) — each files ONE request through clinic_reception_command('request') and waits
   for clinic_finance review (#1007: financial manager / GM / super admin only); reception never sees approve / reject here.
   Choice 4 has no server path yet (tagged «محتاج تنفيذ»). Before collection: the card's own «تغيير الخدمة» and «خصم على الزيارة». */
function by(m){return m.by||{};}
function fixWin(m,id,b){var c=ctx(),M=w.SSMPDFixVisitMoney,box=d.querySelector('[data-pa-box]');if(!box)return;
 if(!c||!c.workspace||!M||!live()){close();if(w.SSMPDFixVisit&&w.SSMPDFixVisit.openFor)w.SSMPDFixVisit.openFor(id);return;}
 box.innerHTML=head(m.a.patient_name,'تصليح خدمة أو سعر')+'<div class="pa-b" data-pa-win="fix">'+backTo()+'<p class="pa-note">بيجيب فلوس الزيارة…</p></div>';wireWin(box,id);
 var again=function(){if(openId===id)fixWin(model(id)||m,id,b);};
 M.context(id,c.workspace).then(function(x){paintFix(m,id,b,x||{},again);},function(){paintFix(m,id,b,{},again);});}
function paintFix(m,id,b,x,again){var box=d.querySelector('[data-pa-box]');if(!box||openId!==id)return;var c=ctx(),M=w.SSMPDFixVisitMoney;
 var rc=x.receipts||[],paid=(x.invoices||[]).filter(function(i){return Number(i.paid)>0;}),cr=Math.max(0,Number(x.credit)||0),canPay=!!(x.my_shift_id&&x.my_shift_can_pay),pend=rc.some(function(r){return r.pending;});
 var strip=[];
 if(rc.length)strip.push(['warn',M.hasSelf&&M.hasSelf(x)?'الزيارة اتحصّل عليها: طريقة الدفع والمبلغ اللي زاد بتصلّحهم بنفسك، وأي تصليح تاني بيروح للمدير المالي أو الإدارة للموافقة.':'الزيارة اتحصّل عليها — أي تصليح فلوس بيروح للمدير المالي أو الإدارة للموافقة.']);
 else strip.push(['ok','لسه ماتحصّلش حاجة على الزيارة دي — التغيير بيتعمل علطول.']);
 if(rc.length&&!canPay)strip.push(['info',x.my_shift_id?'درجك «استلام فقط»: لو الخدمة أو السعر غلط، الفرق هيبقى رصيد للمريض مش كاش.':'مفيش وردية مفتوحة ليك: لو الخدمة أو السعر غلط، الفرق هيبقى رصيد للمريض مش كاش.']);
 if(pend)strip.push(['info','فيه طلب تصليح على إيصال من الزيارة دي مستني المراجعة.']);
 var TAG='<span class="pa-tag pa-tag-acc">بيروح للمدير المالي أو الإدارة</span>';
 var ch=[];
 if(rc.length){
  var recOnly=!!(w.SSMPDErrorReport&&w.SSMPDErrorReport.receptionOnly());/* owner 1أ (2026-12-06): «مبلغ الإيصال» is the accounts' now */
  var self=!!(M.hasSelf&&M.hasSelf(x)),NOW='<span class="pa-tag pa-tag-now">علطول</span>';/* owner 2026-12-24: my own receipt in my open shift */
  if(self)ch.push({k:'method',on:true,b:'طريقة الدفع غلط',s:'سجّلت كاش والمريض حوّل، أو العكس',tag:NOW});
  if(self)ch.push({k:'amount',on:true,b:'المبلغ اللي اتحصّل اتكتب غلط',s:'المريض دفع أكتر من المكتوب: يتصلّح فورًا. لو هيقل، بيتبعت للحسابات',tag:NOW});
  else if(!recOnly)ch.push({k:'amount',on:true,b:'المبلغ اللي اتحصّل اتكتب غلط',s:'كتبت في الإيصال رقم غير اللي المريض دفعه — شغال حتى من درج استلام فقط',tag:TAG});
  ch.push({k:'price',on:paid.length>0,b:'الخدمة اتسجلت غلط / بسعر غلط',s:paid.length?(canPay?'خدمة تانية أو سعر تاني — الفرق يرجع كاش أو يفضل رصيد':'خدمة تانية أو سعر تاني — الفرق يفضل رصيد للمريض'):'مفيش خدمة مدفوعة على الزيارة',tag:TAG});
  var why=!canPay?(x.my_shift_id?'مقفول: درجك استلام فقط':'مقفول: مفيش وردية مفتوحة ليك'):cr<=0?'مقفول: مفيش رصيد للمريض':'';
  ch.push({k:'refund',on:!why,b:'رجّعت فلوس لمريض',s:why?why+' — جرّب «الخدمة اتسجلت غلط»':'لحد رصيده '+money(cr)+' — من درجك',tag:why?'<span class="pa-tag">مقفول</span>':TAG});
  ch.push({k:'legacy',on:false,b:'تحصيل اتسجل لفلوس اتدفعت قبل الداشبورد',s:'زي باكج اتدفع قبل السيستم واتسجل تاني النهارده',tag:'<span class="pa-tag">محتاج تنفيذ</span>'});
 }
 var direct=[];if(b.change_service)direct.push({x:b.change_service,b:'غيّر الخدمة',s:'قبل التحصيل — بيتعمل علطول'});
 var disc=b.visit_discount||b.booking_discount;if(disc)direct.push({x:disc,b:'خصم على الزيارة',s:'بيقولك لو الخصم محتاج موافقة'});
 box.innerHTML=head(m.a.patient_name,'إيه اللي غلط؟')+'<div class="pa-b" data-pa-win="fix">'+backTo()+
  strip.map(function(t){return '<div class="pa-auto pa-auto-'+t[0]+'" data-pa-strip>'+esc(t[1])+'</div>';}).join('')+
  ch.map(function(o){return '<button type="button" class="pa-choice'+(o.on?'':' is-off')+'" data-pa-fix="'+o.k+'"'+(o.on?'':' aria-disabled="true"')+'><span class="pa-ct"><b>'+esc(o.b)+'</b><small>'+esc(o.s)+'</small></span>'+o.tag+'</button>';}).join('')+
  direct.map(function(o,i){return '<button type="button" class="pa-choice" data-pa-direct="'+i+'"><span class="pa-ct"><b>'+esc(o.b)+'</b><small>'+esc(o.s)+'</small></span><span class="pa-tag pa-tag-now">علطول</span></button>';}).join('')+
  (w.SSMPDErrorReport&&m.a&&m.a.visit_id?'<button type="button" class="pa-choice" data-pa-report><span class="pa-ct"><b>في غلطة — بلّغ الحسابات</b><small>خدمة أو دوا أو سعر أو مصدر غلط — الحسابات تعدّل والمدير المالي يعتمد</small></span><span class="pa-tag pa-tag-acc">بلاغ</span></button>':'')+
  (!ch.length&&!direct.length?'<p class="pa-note">مفيش تصليح متاح على الزيارة دي دلوقتي.</p>':'')+
  (w.SSMPDFixVisit&&w.SSMPDFixVisit.openFor?'<button type="button" class="pa-small pa-all" data-pa-fvall>كل التصليحات — «في غلط في زيارة أو حساب مريض»</button>':'')+'</div>';
 wireWin(box,id);
 box.querySelectorAll('[data-pa-fix]').forEach(function(el){el.onclick=function(){var k=el.getAttribute('data-pa-fix'),o=ch.filter(function(z){return z.k===k;})[0];if(!o||!o.on)return;M.choose(k,x,c.workspace,again);};});
 box.querySelectorAll('[data-pa-direct]').forEach(function(el){el.onclick=function(){press(direct[+el.getAttribute('data-pa-direct')].x);};});
 var all=box.querySelector('[data-pa-fvall]');if(all)all.onclick=function(){close();w.SSMPDFixVisit.openFor(id);};
 var rep=box.querySelector('[data-pa-report]');if(rep)rep.onclick=function(){close();w.SSMPDErrorReport.open(id,[m.a.patient_name,m.a.provider_name,m.a.service_name].filter(Boolean).join(' · '));};}

/* «حجز / تسجيل»: the patient's own active package is chosen and shown next to the service (not under «خيارات متقدمة»); the field is moved, not copied. */
function smartBooking(pid){var tries=0;(function look(){var f=null;d.querySelectorAll('.rx-modal form').forEach(function(x){if(x.elements&&x.elements.package_id)f=x;});
 if(!f){if(++tries<20)setTimeout(look,50);return;}
 var sel=f.elements.package_id,all=Array.prototype.map.call(sel.options,function(o){return {v:o.value,t:o.text};}),c=ctx();
 function owner(v){var k=c&&c.data&&(c.data.packages||[]).find(function(x){return x.id===v;});return k&&k.patient_id;}
 function paint(){var who=f.elements.patient_id&&f.elements.patient_id.value||pid,keep=sel.value,mine=all.filter(function(o){return !o.v||owner(o.v)===who;});
  sel.innerHTML=mine.map(function(o){return '<option value="'+esc(o.v)+'">'+esc(o.t)+'</option>';}).join('');
  var own=mine.filter(function(o){return o.v;});sel.value=own.some(function(o){return o.v===keep;})?keep:(own.length===1?own[0].v:'');
  var tip=f.querySelector('[data-pa-pkgtip]');if(tip)tip.textContent=own.length?'المريض عنده باكج — الحجز بيتسجّل عليه. لو الخدمة دي مش من الباكج اختار «خدمة منفردة».':'';
  sel.dispatchEvent(new Event('change',{bubbles:true}));}
 var lab=sel.closest('label'),adv=f.querySelector('details.rx-advanced');
 if(lab&&adv&&adv.contains(lab)){var vno=f.elements.package_visit_no&&f.elements.package_visit_no.closest('label');var tip=d.createElement('p');tip.className='rx-guide-tip pa-pkgtip';tip.setAttribute('data-pa-pkgtip','');tip.setAttribute('data-wide','');
  adv.before(tip);adv.before(lab);if(vno&&adv.contains(vno))adv.before(vno);}
 if(f.elements.patient_id)f.elements.patient_id.addEventListener('change',paint);paint();})();}

/* ---------- one search above «تشغيل اليوم» ---------- */
var q='',timer=null,rev=0,archive=[];
function todayHits(){var v=norm(q);if(v.length<2)return [];return (T().appointments()||[]).filter(function(a){return [a.patient_name,a.phone,a.file_no].some(function(x){return norm(x).indexOf(v)!==-1;});}).slice(0,8);}
function paintResults(bar){var list=bar.querySelector('[data-pa-results]');if(!list)return;var t=todayHits(),seen={};t.forEach(function(a){if(a.file_no)seen[String(a.file_no)]=1;});
 var arch=archive.filter(function(p){return !seen[String(p.patient_code||'')];}).slice(0,6);
 if(norm(q).length<2){list.hidden=true;list.innerHTML='';return;}
 list.hidden=false;
 list.innerHTML=(t.length||arch.length)?t.map(function(a){return '<button type="button" class="pa-res" data-pa-open="'+esc(a.id)+'"><span class="pa-av" aria-hidden="true">'+esc(String(a.patient_name||'؟').trim().charAt(0))+'</span><span class="pa-ht"><b>'+esc(a.patient_name)+'</b><small>'+esc([a.file_no?'ملف '+a.file_no:'',a.phone||'',hhmm(a.starts_at),STATUS[a.queue_status]||''].filter(Boolean).join(' · '))+'</small></span></button>';}).join('')+
  arch.map(function(p,i){return '<button type="button" class="pa-res" data-pa-arch="'+i+'"><span class="pa-av" aria-hidden="true">'+esc(String(p.full_name||'؟').trim().charAt(0))+'</span><span class="pa-ht"><b>'+esc(p.full_name)+'</b><small>'+esc([p.patient_code?'ملف '+p.patient_code:'',p.phone||'','من الأرشيف'].filter(Boolean).join(' · '))+'</small></span></button>';}).join('')
  :'<p class="pa-note">مفيش مريض بالاسم ده. جرّب جزء تاني من الاسم أو رقم التليفون.</p>';
 list.querySelectorAll('[data-pa-open]').forEach(function(b){b.onclick=function(){render(b.getAttribute('data-pa-open'));};});
 list.querySelectorAll('[data-pa-arch]').forEach(function(b){b.onclick=function(){renderPatient(arch[+b.getAttribute('data-pa-arch')]);};});}
function searchArchive(bar){var n=++rev,v=q.trim();archive=[];paintResults(bar);if(norm(v).length<2||!w.SSMPDDb)return;var c=ctx();
 timer=setTimeout(function(){var p=live()&&w.SSMPDDb.receptionDirectory?w.SSMPDDb.receptionDirectory(c.workspace,v):(w.SSMPDDb.searchPatientsBasic?w.SSMPDDb.searchPatientsBasic(v):null);
  if(!p)return;Promise.resolve(p).then(function(rows){if(n!==rev)return;archive=rows||[];paintResults(bar);}).catch(function(){});},300);}
function mountBar(shell){if(shell.querySelector('[data-pa-bar]'))return;var bar=d.createElement('div');bar.className='pa-bar';bar.setAttribute('data-pa-bar','');
 bar.innerHTML='<label class="pa-search">'+svg('search')+'<input type="search" data-pa-q autocomplete="off" maxlength="100" placeholder="دوّر على مريض بالاسم أو التليفون أو رقم الملف" aria-label="دوّر على مريض بالاسم أو التليفون أو رقم الملف"></label><div class="pa-results" data-pa-results hidden></div>';
 shell.insertBefore(bar,shell.firstChild);var input=bar.querySelector('[data-pa-q]');input.value=q;
 input.addEventListener('input',function(){q=input.value;clearTimeout(timer);searchArchive(bar);});
 input.addEventListener('keydown',function(e){if(e.key==='Enter'){var f=bar.querySelector('.pa-res');if(f){e.preventDefault();f.click();}}else if(e.key==='Escape'){input.value='';q='';paintResults(bar);}});}
function scan(){if(!T())return;d.querySelectorAll('.journey-shell').forEach(function(s){if(!T().isTrial())mountBar(s);});}
/* tapping a patient card: the card still opens as before, and the panel opens next to it */
d.addEventListener('click',function(e){var o=e.target.closest&&e.target.closest('[data-journey-open]');if(!o||!T()||T().isTrial())return;var id=o.getAttribute('data-journey-open');
 setTimeout(function(){var card=o.closest('.journey-card');if(card&&card.classList.contains('is-open'))render(id);},0);});
if(w.MutationObserver)new MutationObserver(function(){scan();}).observe(d.documentElement,{childList:true,subtree:true});
w.SSMPDPatientActions={open:render,openPatient:renderPatient,close:close,_t:{model:model,can:can,norm:norm},
 /* shared with patient-actions-nursing.js (phase 4): same sheet, header, next-step bar, «⋯ المزيد» and card press */
 _ui:{sheet:sheet,head:head,restMenu:restMenu,nextBar:nextBar,press:press,esc:esc,svg:svg,hhmm:hhmm,toast:toast,status:STATUS,model:function(id){try{return T()&&T().appointments().length?model(id):null;}catch(e){return null;}},setOpen:function(id){openId=id;}}};
})(window,document);
