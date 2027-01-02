/* «متابعة مطلوبة» (owner 2026-11-21 «طبقه», mockup docs/ui-references/mockups/followups-*). A follow-up is a reminder, not an
   appointment: no slot is taken until reception books it. The card shows late + due today + due within 14 days («أسبوعين»).
   Server: public.clinic_reception_follow_ups (20261121120000); a booking for the same patient + doctor near the due date
   closes the follow-up as «اتحجزت» by itself (trigger). Hook: SSMPDFollowUps.decorate(context, section).
   «مواعيد المتابعة» (owner 2026-12-24, server 20261224360000): the dates the DOCTOR asked for live in the same list (tab «يحتاج متابعة»: late,
   or due within two weeks) and on the patient's card of today («الدكتور طالب متابعة» + «احجز» / «المريض مش عايز»). «احجز» = the usual booking window with
   the patient, doctor and day filled; the booking answers that date (hidden doctor_follow_up_id). Reception cannot move a doctor's date.
   Follow-up plans (owner 2026-12-24 «موافق على الخمسة», server 20261224440000): repeated visits, sessions, the automatic consultation and the services the doctor asked for are items of the
   same list. They are proposals: «أكّد الميعاد» opens the usual booking window, «غيّر الميعاد» moves the proposal. The items of one patient stand together. */
(function(w,d){'use strict';
var WINDOW_DAYS=14,AFTER=[['weeks',2,'أسبوعين'],['months',1,'شهر'],['months',3,'٣ شهور'],['months',6,'٦ شهور'],['months',12,'سنة']];
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(ws,a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_reception_follow_ups',{p_workspace:ws,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function dayText(iso){try{return new Date(iso+'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn',{day:'numeric',month:'numeric',year:'numeric',timeZone:'UTC'});}catch(_){return iso;}}
function dueBadge(r){var n=+r.days;if(n<0)return ['late','متأخرة<br>'+days(-n)];if(n===0)return ['today','النهارده'];return ['soon','فاضل<br>'+days(n)];}
function days(n){return n===1?'يوم':n===2?'يومين':n+' '+(n>=3&&n<=10?'أيام':'يوم');}
function longDay(v,year){return new Date(v+'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn',Object.assign({weekday:'long',day:'numeric',month:'long',timeZone:'UTC'},year?{year:'numeric'}:{}));}
var state={scope:'waiting',rows:[],counts:null,ws:null,ctx:null};
var KIND={series:'زيارة متكررة',surgery:'إجراء جراحي',after_surgery:'متابعة بعد الإجراء',consult:'استشارة · تلقائي',physio:'علاج طبيعي',laser:'ليزر وتجميل',lab:'تحاليل',radiology:'أشعة',service:'خدمة طلبها الدكتور'};
function plan(r){return !!r.doctor_request&&!!r.kind&&r.kind!=='date';}
function tag(r){return KIND[r.kind]+(r.seq>0&&/^(series|physio|laser|service)$/.test(r.kind)&&r.total!==1?' · '+(r.kind==='series'?'':'جلسة ')+r.seq+(r.total?' من '+r.total:''):'');}
function request(r){return /^(lab|radiology|service)$/.test(r.kind||'');}
/* the owner's one look (2026-12-25, docs/SWNW-CALM-STYLE.md): one card with thin lines, status = a coloured word, the next step = a dark word with an arrow,
   everything else behind «المزيد», the lists behind «فلترة»; shared pieces: swnw-calm.css under .calm-one */
function tomorrow(){return new Date(Date.parse(new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date())+'T12:00:00Z')+864e5).toISOString().slice(0,10);}
function nameHtml(r){return '<h3 class="rfu-name">'+esc(r.patient_name)+(r.file_no?' <bdi dir="ltr">'+esc(r.file_no)+'</bdi>':'')+'</h3>';}
function word(a,id,label,x){return '<button type="button" class="calm-btn quiet" data-fu="'+a+'" data-id="'+esc(id)+'"'+(x||'')+'>'+label+'</button>';}
function more(h){return ['<button type="button" class="calm-btn quiet" data-fu="more" aria-expanded="false">المزيد</button>','<div class="rfu-act" hidden>'+h+'</div>'];}
function contact(r,all){return word('attempt',r.id,'اتصلت — مردتش',all?' data-all="'+esc(r.patient_id)+'"':'')+(r.phone?'<a class="calm-btn quiet" data-fu="call" href="tel:'+esc(String(r.phone).replace(/[^0-9+]/g,''))+'">اتصال</a><a class="calm-btn quiet" target="_blank" rel="noopener" data-fu="wa" href="'+esc(waLink(r))+'">ابعت تذكير واتساب</a>':'');}
/* the items of one patient stand together, contacted once; of one plan only the next session shows, the rest of the two weeks under it */
function listHtml(rows){var by={},order=[];if(state.scope!=='waiting')return rows.map(rowHtml).join('');rows.forEach(function(r){if(!by[r.patient_id]){by[r.patient_id]=[];order.push(r.patient_id);}by[r.patient_id].push(r);});
 return order.map(function(k){var l=by[k],seen={},rest={};if(l.length===1)return rowHtml(l[0]);
  l=l.filter(function(r){if(!r.plan_id)return true;if(!seen[r.plan_id]){seen[r.plan_id]=true;return true;}(rest[r.plan_id]=rest[r.plan_id]||[]).push(r);return false;});
  return '<div class="rfu-group" data-rfu-group="'+esc(k)+'"><div class="calm-lh">'+nameHtml(l[0])+more(contact(l[0],true)).join('')+'</div>'+l.map(function(r){var z=rest[r.plan_id];return rowHtml(r,true)+(z?'<details class="rfu-rest"'+(z.some(function(x){return x.id===state.move;})?' open':'')+'><summary>وكمان '+z.length+' من نفس الخطة</summary>'+z.map(function(x){return rowHtml(x,true);}).join('')+'</details>':'');}).join('')+'</div>';}).join('');}
function rowHtml(r,inGroup){inGroup=inGroup===true;var p=plan(r),open=r.status==='open',b=r.undated?['nodate','من غير ميعاد']:dueBadge(r),
  title=p?esc(tag(r))+(r.title?': '+esc(r.title):''):r.doctor_request?'طلب الدكتور':'متابعة',
  st=open?'<span class="rfu-due calm-word'+(b[0]==='late'||b[0]==='today'||r.undated?' wait':'')+'">'+b[1].replace('<br>',' ')+'</span>'+(p&&!r.undated?' <span class="calm-word wait">'+(r.needs_call?'مجاش 3 مرات، كلّم المريض':'محتاجة تأكيد')+'</span>':''):'<span class="calm-word'+(r.status==='booked'?' ok':'')+'">'+(r.status==='booked'?'اتحجزت ✓':'اتقفلت — '+esc(r.close_reason||''))+'</span>',
  meta=esc(r.doctor_name||'')+(r.service_name?' · '+esc(r.service_name):'')+(r.undated?' · طلبها يوم ':r.days<0&&open?' · كانت مستحقة ':' · ')+esc(dayText(r.due_date))+(r.note?' · «'+esc(r.note)+'»':'')+(r.moves&&!r.needs_call&&open?' · اتنقلت أسبوع'+(r.moves>1?' مرتين':'')+' علشان مجاش':'')+(r.attempts?' · اتصلنا '+r.attempts+' مرة':''),
  go=!p?'احجز دلوقتي':r.undated?'حدّد الميعاد':r.days<0||r.needs_call?'حدّد ميعاد جديد':'أكّد الميعاد';
 var m=open?more((p&&r.movable?word('move',r.id,'غيّر الميعاد'):'')+(inGroup?'':contact(r))+(r.doctor_request?'':word('postpone',r.id,'أجّل'))+word('close',r.id,r.doctor_request?'المريض مش عايز':'مش محتاجة')):[],mv=state.move===r.id;
 return '<div class="rfu-row '+(open?b[0]:'done')+' calm-row" data-rfu-item="'+esc(r.id)+'">'+(inGroup?'<h4>'+title+' '+st+'</h4>':'<div>'+nameHtml(r)+'<h4 class="rfu-sub">'+title+' '+st+'</h4></div>')+'<p>'+meta+'</p>'+(open?'<div class="calm-acts"><button type="button" class="calm-go" data-fu="book" data-id="'+esc(r.id)+'">'+go+'</button>'+(mv?'':m[0])+'</div>'+
  (mv?'<div class="rfu-move" data-rfu-move><label>اليوم المقترح الجديد<input class="calm-input" type="date" min="'+esc(tomorrow())+'" value="'+esc(r.days>0?r.due_date:tomorrow())+'"></label><button type="button" class="calm-go" data-fu="move-book" data-id="'+esc(r.id)+'">احجز في اليوم ده</button>'+word('move-save',r.id,'غيّر اليوم بس')+word('move',r.id,'رجوع')+'</div>':m[1]):'')+'</div>';}
function waLink(r){var ph=String(r.phone||'').replace(/[^0-9]/g,'');if(/^01[0125][0-9]{8}$/.test(ph))ph='2'+ph;
 var t=request(r)?'أهلاً '+(r.patient_name||'').split(/\s+/)[0]+'، بخصوص الخدمة اللي طلبها '+(r.doctor_name||'الدكتور')+' في مركز عيادات سونو التخصصية. تحب نحدد لك ميعاد؟':'أهلاً '+(r.patient_name||'').split(/\s+/)[0]+'، معاد متابعتك مع '+(r.doctor_name||'الدكتور')+' في مركز عيادات سونو التخصصية قرب ('+dayText(r.due_date)+'). تحب نحجزلك ميعاد؟';
 return 'https://wa.me/'+ph+'?text='+encodeURIComponent(t);}
function cardHtml(){var c=state.counts||{},tabs=[['waiting','يحتاج متابعة'+(c.waiting!=null?' ('+c.waiting+')':'')],['due','المستحقة والقريبة'],['late','متأخرة'],['all','كلها'],['booked','اتحجزت']];
 var X='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>',B='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg>',F='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 7h16M7 12h10M10 17h4"/></svg>',Q='<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/></svg>',now=tabs.filter(function(t){return t[0]===state.scope;})[0][1];
 return '<section class="rfu-card calm calm-one" data-rfu aria-label="متابعات مطلوبة"><header class="rfu-head calm-card calm-hero"><h4>متابعات مطلوبة</h4><small>محتاجة متابعة</small><b>'+(+c.waiting||0)+'</b><p class="rfu-count">'+(+c.late?'<em>'+c.late+' متأخرة</em>':'0 متأخرة')+' · '+(+c.today||0)+' النهارده · '+(+c.soon||0)+' خلال أسبوعين</p></header>'+
  '<div class="rfu-bar">'+(state.rows.length>8?'<label class="calm-search">'+Q+'<input data-rfu-q placeholder="ابحث في المتابعات بالاسم أو الملف" aria-label="بحث" value="'+esc(state.q||'')+'"></label>':'')+'<button type="button" class="calm-btn outline" data-fu="filter">'+F+'فلترة</button><button type="button" class="calm-btn outline" data-fu="new">+ متابعة جديدة</button></div>'+
  '<dialog class="calm-dlg" data-rfu-filter aria-labelledby="rfu-filter-t"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-fu="filter-close" aria-label="رجوع">'+B+'</button><h3 id="rfu-filter-t">اعرض</h3><button type="button" class="calm-icon-btn" data-fu="filter-close" aria-label="قفل">'+X+'</button></div><div class="calm-dlg-b rfu-tabs" role="tablist">'+tabs.map(function(t){return '<button type="button" role="tab" class="rfu-tab'+(state.scope===t[0]?' on':'')+'" aria-selected="'+(state.scope===t[0])+'" data-fu-scope="'+t[0]+'">'+t[1]+'</button>';}).join('')+'</div>'+(state.scope==='waiting'?'':'<div class="calm-dlg-f"><button type="button" class="calm-btn outline" data-fu-scope="waiting">امسح الفلتر</button></div>')+'</dialog>'+
  '<div class="rfu-list calm-card"><div class="calm-lh"><h3 data-rfu-now>'+now+'</h3></div>'+(state.rows.length?listHtml(state.rows)+'<p class="rfu-empty calm-empty" data-rfu-none hidden>مفيش مريض بالاسم أو الرقم ده.</p>':'<p class="rfu-empty calm-empty">'+(state.scope==='waiting'?'مفيش حاجة محتاجة متابعة دلوقتي.':state.scope==='due'?'مفيش متابعات مستحقة خلال أسبوعين.':'مفيش متابعات هنا.')+'</p>')+'</div>'+
  (state.scope==='waiting'?'<div class="rfu-list calm-card" data-rfu-old hidden></div>':'')+
  (state.scope==='waiting'?'<details class="rfu-how"><summary>إزاي؟</summary><p class="rfu-hint">هنا كل حاجة محتاجة ميعاد: متابعات الدكتور وجلسات الخطة والتحاليل والأشعة والخدمات اللي طلبها في المركز. الميعاد بيظهر قبل يومه بأسبوعين، والمتأخر فوق. ده اقتراح ومش حاجز وقت في جدول الدكتور: كلّم المريض وبعدها «أكّد الميعاد» واحجز. باقي المواعيد في «فلترة» ← «كلها».</p></details>':'')+'</section>';}
function load(){return rpc(state.ws,'list',{scope:state.scope}).then(function(r){state.rows=(r&&r.rows)||[];state.counts=(r&&r.counts)||{};render();}).catch(function(e){state.rows=[];render(e);});}
function render(err){var host=state.ctx&&state.ctx.host;if(!host||!host.isConnected)return;var old=host.querySelector('[data-rfu]');var box=d.createElement('div');box.innerHTML=cardHtml();var card=box.firstChild;if(err){card.querySelector('.rfu-list').outerHTML='<section class="calm-note no rfu-list" role="alert"><span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/></svg></span><h3>ما قدرناش نفتح <em>المتابعات</em></h3><p>النت اتقطع أو السيرفر مشغول. مفيش حاجة ضاعت.</p><div class="calm-acts"><button type="button" class="calm-go" data-fu-retry>جرّب تاني</button></div></section>';}
 /* owner 2026-11-21: a small card next to «تذكيرات غداً»; the full list opens in a sheet */
 var M=w.SSMPDMiniCards;if(M){var c=state.counts||{},el=M.slot(host,'rfu',1);el.setAttribute('aria-label','متابعات مطلوبة — افتح التفاصيل');
  el.innerHTML='<h4>متابعات مطلوبة</h4><span class="go">افتح ‹</span><span class="nums"><span class="n late"><b>'+(+c.late||0)+'</b> متأخرة</span><span class="n wait"><b>'+(+c.today||0)+'</b> النهارده</span><span class="n"><b>'+(+c.soon||0)+'</b> خلال أسبوعين</span>'+(c.waiting!=null?'<span class="n"><b>'+c.waiting+'</b> يحتاج متابعة</span>':'')+'</span>';
  el.onclick=function(){state.open=true;render();};if(old)old.remove();
  if(state.open){M.sheet('rfu','متابعات مطلوبة',card,function(){state.open=false;});wire(card);}else M.sheet('rfu',null,null);return;}
 if(old)old.replaceWith(card);else{var anchor=host.querySelector('[data-rse]')||host.querySelector('.rx-section,.rx-mode-card');if(anchor&&anchor.parentNode)anchor.parentNode.insertBefore(card,anchor.nextSibling);else host.prepend(card);}wire(card);}
function find(id){return state.rows.find(function(r){return r.id===id;});}
function act(a,p){return rpc(state.ws,a,p).then(function(){return load();});}
/* a long list: by name or file number, on what is already loaded */
function search(card){var q=String(state.q||'').trim().toLowerCase(),n=0;card.querySelectorAll('.rfu-list>.rfu-group,.rfu-list>.rfu-row').forEach(function(x){var h=x.querySelector('.rfu-name'),ok=!q||(h&&h.textContent.toLowerCase().indexOf(q)!==-1);x.hidden=!ok;if(ok)n++;});var e=card.querySelector('[data-rfu-none]');if(e)e.hidden=n>0;}
/* «مرضى سابقون» (20270103700000): laser and physiotherapy patients from before the plans; its own file, nothing shows while its switch is off or the file cannot be loaded */
function oldVisits(card){var h=card.querySelector('[data-rfu-old]');if(!h||!w.SSMPDLazy)return;w.SSMPDLazy.script(['assets/js/reception/reception-old-visits.js?v=h-aa5402ba16f4']).then(function(){if(h.isConnected)w.SSMPDOldVisits.mount(h,{ws:state.ws,context:state.ctx,close:function(){state.open=false;if(w.SSMPDMiniCards)w.SSMPDMiniCards.sheet('rfu',null,null);},
 book:function(r){bookNow({patient_id:r.patient_id,patient_name:r.patient_name,file_no:r.file_no,phone:r.phone,provider_id:r.provider_id,service_id:r.service_id,due_date:r.suggested,note:null});var f=d.querySelector('.rx-modal form'),st=f&&f.querySelector('[data-rx-status]');if(st)st.textContent='اليوم المقترح: '+longDay(r.suggested)+'. غيّره حسب ما يناسب المريض.';}});}).catch(function(){});}
function wire(card){oldVisits(card);var qi=card.querySelector('[data-rfu-q]');if(qi)qi.oninput=function(){state.q=this.value;search(card);};search(card);card.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('[data-fu],[data-fu-scope],[data-fu-retry]');if(!t)return;
 if(t.hasAttribute('data-fu-retry'))return load();
 if(t.hasAttribute('data-fu-scope')){state.scope=t.getAttribute('data-fu-scope');state.q='';return load();}
 var a=t.getAttribute('data-fu'),id=t.getAttribute('data-id'),r=find(id);if(a==='wa'||a==='call')return;
 if((a==='new'||a==='book')&&w.SSMPDMiniCards){state.open=false;w.SSMPDMiniCards.sheet('rfu',null,null);}
 if(a==='new')return newModal();
 if(a==='more'){var box=t.parentNode.classList.contains('calm-acts')?t.parentNode.nextElementSibling:t.nextElementSibling;box.hidden=!box.hidden;t.setAttribute('aria-expanded',String(!box.hidden));return;}
 if(a==='filter')return card.querySelector('[data-rfu-filter]').showModal();
 if(a==='filter-close')return card.querySelector('[data-rfu-filter]').close();
 if(a==='move'){state.move=state.move===id?null:id;return render();}
 if(a==='move-book'||a==='move-save'){var nd=t.closest('[data-rfu-move]').querySelector('input').value;if(!nd||nd<tomorrow())return toast('اختار يوم بعد النهارده','error');
  if(a==='move-save')return act('postpone',{id:id,due_date:nd}).then(function(){state.move=null;toast('اليوم اتغيّر، ولسه محتاج تأكيد');render();}).catch(function(x){toast(x.message,'error');});
  state.move=null;state.open=false;if(w.SSMPDMiniCards)w.SSMPDMiniCards.sheet('rfu',null,null);return bookNow(Object.assign({},r,{due_date:nd}));}
 if(a==='attempt'&&t.hasAttribute('data-all')){var all=state.rows.filter(function(x){return x.patient_id===t.getAttribute('data-all')&&x.status==='open';});t.disabled=true;return all.reduce(function(p,x){return p.then(function(){return rpc(state.ws,'attempt',{id:x.id,note:'مردش'});});},Promise.resolve()).then(function(){toast('اتسجّلت المحاولة');return load();}).catch(function(x){toast(x.message,'error');return load();});}
 if(a==='attempt')return act('attempt',{id:id,note:'مردش'}).then(function(){toast('اتسجّلت المحاولة');}).catch(function(x){toast(x.message,'error');});
 if(a==='postpone'){var v=w.prompt('التاريخ الجديد (YYYY-MM-DD)',r&&r.due_date);if(!v)return;return act('postpone',{id:id,due_date:v.trim()}).then(function(){toast('اتأجلت المتابعة');}).catch(function(x){toast(x.message,'error');});}
 if(a==='close'&&r&&r.doctor_request){if(w.SSMPDMiniCards){state.open=false;w.SSMPDMiniCards.sheet('rfu',null,null);}return decline(state.ctx,[r],load);}
 if(a==='close'){var why=w.prompt('ليه مش محتاجة؟ (مثلاً: اتحجز في مكان تاني، سافر)');if(!why)return;return act('close',{id:id,reason:why}).then(function(){toast('اتقفلت المتابعة');}).catch(function(x){toast(x.message,'error');});}
 if(a==='book'&&r)return bookNow(r);});}
/* «المريض مش عايز»: which of the doctor's dates, and a short reason (the doctor sees it) */
function decline(c,rows,done){if(!c||typeof c.modal!=='function')return null;
 var root=c.modal('المريض مش عايز المتابعة','<div data-wide class="rfu-no">'+rows.map(function(r){return '<label class="rfu-nol"><input type="checkbox" data-fu-no="'+esc(r.id)+'" checked> '+(plan(r)?esc(tag(r))+(r.title?': '+esc(r.title):'')+(r.undated?'':' · '):'')+(r.undated?'':esc(longDay(r.due_date)))+'</label>';}).join('')+(rows.some(function(r){return r.in_plan&&r.kind!=='laser';})?'<label class="rfu-nol"><input type="checkbox" data-fu-plan> ومش عايز باقي الخطة</label>':'')+'</div><label data-wide>السبب<input name="reason" required minlength="3" maxlength="200" placeholder="مثلاً: هيتابع في مكان تاني"></label>',function(v){
   var ids=[].map.call(root.querySelectorAll('[data-fu-no]:checked'),function(x){return x.getAttribute('data-fu-no');}),ws=wsOf(c),rest=!!root.querySelector('[data-fu-plan]:checked');if(!ids.length)throw new Error('اختار الميعاد اللي المريض مش عايزه');
   return ids.reduce(function(p,id){return p.then(function(){return rpc(ws,'close',Object.assign({id:id,reason:v.reason},rest?{whole_plan:true}:{})).catch(function(e){if(!/اتقفلت/.test(e.message||''))throw e;});});},Promise.resolve());/* pressed again after a cut: the ones already closed are fine */},function(){toast('اتسجّل — والدكتور هيشوف السبب');if(done)done();},{ok:'سجّل'});return root;}
function wsOf(c){return (c&&c.data&&c.data.workspace&&c.data.workspace.id)||(c&&c.workspace)||state.ws;}

// «احجز دلوقتي»: the normal booking form, prefilled with the patient + doctor (+ service); the trigger links the booking.
function bookNow(r,cx){if(request(r)||r.kind==='surgery')r=Object.assign({},r,{provider_id:null,service_id:null,visit_id:null,due_date:r.undated?'':r.due_date});var c=cx||state.ctx;if(!c||typeof c.book!=='function'){toast('افتح «حجز موعد» واختار المريض والدكتور','error');return;}
  if(w.SSMPDReceptionNeed&&w.SSMPDReceptionNeed.gate(c,function(){bookNow(r,cx);watch();}))return;/* light screen: the form is filled right after it opens, so the lists have to be there first */
 var D=c.data||{},today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 if(D.patients&&!D.patients.some(function(p){return p.id===r.patient_id;}))D.patients.push({id:r.patient_id,name:r.patient_name,file_no:r.file_no,phone:r.phone});
 c.book(r.patient_id);var f=d.querySelector('.rx-modal form');if(!f)return;
 function setSel(n,v){var el=f.elements[n];if(!el||!v)return;el.value=v;el.dispatchEvent(new Event('change',{bubbles:true}));}
 /* the doctors' list is empty until a service or a department is chosen → his department first */
 function fill(){var dp=f.querySelector('[data-rx-dept]'),pr=(D.providers||[]).find(function(p){return p.id===r.provider_id;});if(!f.elements.service_id||!f.elements.service_id.value){if(dp&&pr&&pr.department&&dp.value!==pr.department){dp.value=pr.department;dp.dispatchEvent(new Event('change',{bubbles:true}));}}
  if(r.provider_id&&f.elements.provider_id&&f.elements.provider_id.value!==r.provider_id)setSel('provider_id',r.provider_id);if(r.service_id&&f.elements.service_id.value!==r.service_id)setSel('service_id',r.service_id);
  if(f.elements.day&&r.due_date>=today&&f.elements.day.value!==r.due_date)setSel('day',r.due_date);}
 fill();setTimeout(function(){if(f.isConnected){fill();if(r.doctor_request)strip(f,r,c);}},0);
 if(r.doctor_request){var hid=d.createElement('input');hid.type='hidden';hid.name='doctor_follow_up_id';hid.value=r.id;f.appendChild(hid);}
 var st=f.querySelector('[data-rx-status]');if(st&&!r.doctor_request)st.textContent='حجز متابعة: '+(r.note||'')+' — اختار اليوم والساعة. المتابعة هتتقفل «اتحجزت» لوحدها.';}
/* above the booking: what the doctor asked for; and «مريض جاي متابعة» for the same visit, so a free or a follow-up-fee visit is not booked as a full one */
function strip(f,r,c){var head=f.parentNode.querySelector('.modal-head');if(!head||f.parentNode.querySelector('[data-rfu-from]'))return;var b=d.createElement('div');b.className='rfu-from';b.setAttribute('data-rfu-from','');b.setAttribute('role','note');
 b.innerHTML='<b>'+(plan(r)?esc(tag(r))+(r.title?': '+esc(r.title):'')+' · '+esc(r.doctor_name||'الدكتور'):'متابعة طلبها '+esc(r.doctor_name||'الدكتور'))+(r.due_date?' · '+esc(longDay(r.due_date)):'')+'</b>'+(r.note?'<span>'+esc(r.note)+'</span>':'');head.after(b);
 var F=w.SSMPDFollowUp,cl=client();if(/^(physio|laser)$/.test(r.kind||''))return;if(!F||!F.open||!cl||!r.visit_id)return;
 Promise.resolve(cl.rpc('clinic_reception_follow_up',{p_workspace:wsOf(c),p_action:'sources',p_payload:{patient_id:r.patient_id}})).then(function(x){var s=x&&!x.error&&x.data;if(!s||!b.isConnected)return;
  var fr=(s.follow_ups||[]).find(function(y){return y.origin_visit_id===r.visit_id;}),v=(s.visits||[]).find(function(y){return y.visit_id===r.visit_id;}),o=fr||v;if(!o||o.has_service===false)return;
  var free=fr&&!fr.expired&&+fr.left>0&&(r.due_date<=fr.valid_until),bt=d.createElement('button');bt.type='button';bt.className='btn';bt.setAttribute('data-rfu-as','');
  bt.textContent=free?'احجزها متابعة مشمولة (0 ج.م)':'احجزها متابعة برسوم '+Number(s.fee||100).toLocaleString('en-US')+' ج.م';b.appendChild(bt);
  bt.onclick=function(){var x=f.parentNode.querySelector('.modal-close');if(x)x.click();F.open({patient_id:r.patient_id,visit_id:r.visit_id,day:r.due_date,request_id:r.id,context:c,done:function(){board.at=0;scan();if(state.ctx)load();}});};}).catch(function(){});}

/* the patient's card of today */
var board={at:0,map:{},ws:null,day:null,busy:false};
function mayAct(){var R=w.SSMPDRoles,a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;return !!(R&&a&&R.hasAnyRole&&R.hasAnyRole(a,['reception','customer_service','general_manager','super_admin']));}
function liveCtx(){var T=w.SSMPDTodayOps,c=T&&T.context&&T.context();if(!c&&w.SSMPDReception&&w.SSMPDReception.ctx)try{c=w.SSMPDReception.ctx();}catch(_){}c=c||state.ctx;return c&&!c.sandbox&&c.data&&c.data.workspace&&c.data.workspace.mode==='live'?c:null;}
function what(r){return plan(r)?tag(r)+(r.title?': '+r.title:'')+(r.undated?'':' · '+longDay(r.due_date)):longDay(r.due_date);}
function boxHtml(rows){var open=rows.filter(function(r){return r.status==='open';}),n=open.length;
 return '<b>'+(n?rows.some(request)?'الدكتور طالب '+(n===1?'خدمة':'حاجات محتاجة ميعاد'):'الدكتور طالب '+(n===1?'متابعة':n===2?'متابعتين':n+' متابعات'):'المتابعة')+'</b>'+rows.map(function(r){var at=r.booked_at&&new Date(r.booked_at);
  return '<div class="rfu-br"><span>'+esc(what(r))+'</span>'+(r.status==='open'?'<button type="button" class="calm-go" data-fub="book" data-id="'+esc(r.id)+'">احجز</button>':'<em class="calm-word '+(r.status==='booked'?'ok':'no')+'">'+(r.status==='booked'?'اتحجزت ✓'+(at?' '+esc(at.toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'numeric',hour:'numeric',minute:'2-digit'})):''):'المريض مش عايز')+'</em>')+'</div>';}).join('')+
  (rows[0]&&rows[0].note?'<small>'+esc(rows[0].note)+'</small>':'')+(n?'<button type="button" class="calm-btn quiet" data-fub="no">المريض مش عايز</button>':'');}
function scan(force){var cards=d.querySelectorAll('.journey-card[data-appointment],[data-tl-card]');if(!cards.length||!mayAct())return;var c=liveCtx();if(!c)return;
 var ws=wsOf(c),T=w.SSMPDTodayOps,day=T&&T.context&&T.context()&&T.day?T.day():null;
 if(board.ws!==ws||board.day!==day||Date.now()-board.at>60000){if(board.busy)return;board.busy=true;
  rpc(ws,'board',day?{day:day}:{}).then(function(m){board.map=m||{};Object.keys(board.map).forEach(function(k){board.map[k].forEach(function(r){Object.assign(r,r.care||{});});});},function(){board.map={};}).then(function(){board.busy=false;board.at=Date.now();board.ws=ws;board.day=day;d.querySelectorAll('[data-fub-box],[data-fub-chip]').forEach(function(x){x.remove();});paint();});return;}
 paint();}
function paint(){d.querySelectorAll('.journey-card[data-appointment],[data-tl-card]').forEach(function(card){var id=card.getAttribute('data-appointment')||card.getAttribute('data-tl-card'),rows=Array.isArray(board.map[id])?board.map[id]:[];if(!rows.length||card.querySelector('[data-fub-box]'))return;
  var wait=rows.filter(function(r){return r.status==='open';}),host=card.querySelector('.journey-card-detail')||card,b=d.createElement('div');b.className='rfu-board calm calm-one';b.setAttribute('data-fub-box','');b.innerHTML=boxHtml(rows);host.appendChild(b);
  var chip=card.querySelector('.journey-chip');if(chip&&wait.length){var s=d.createElement('span');s.className='journey-chip-sub rfu-chip';s.setAttribute('data-fub-chip','');s.textContent='متابعة مستنية حجز';chip.appendChild(s);}
  b.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('[data-fub]');if(!t)return;e.stopPropagation();var c=liveCtx();if(!c)return;if(t.getAttribute('data-fub')==='no')return decline(c,wait,again);
   var r=rows.find(function(x){return x.id===t.getAttribute('data-id');});if(r){bookNow(r,c);watch();}});});}
function again(){board.at=0;scan();if(state.ctx)load();}
/* the booking window closed (saved or not) → read the dates again */
function watch(){var n=0;(function go(){if(!d.querySelector('.rx-modal'))return again();if(++n<3600)setTimeout(go,500);})();}
if(w.MutationObserver&&d.body){var pend=false;new MutationObserver(function(){if(pend)return;pend=true;setTimeout(function(){pend=false;scan();},300);}).observe(d.body,{childList:true,subtree:true});}

function newModal(){var c=state.ctx,data=c&&c.data;if(!data||typeof c.modal!=='function')return;if(window.SSMPDReceptionNeed&&window.SSMPDReceptionNeed.gate(c,function(){newModal();}))return;
 var today=(data.appointments||[]).filter(function(a){return a.status!=='cancelled';}).slice(0,200);
 var body='<label>من مواعيد النهارده (اختياري)<select name="from_appt"><option value="">—</option>'+today.map(function(a){var p=(data.patients||[]).find(function(x){return x.id===a.patient_id;}),pr=(data.providers||[]).find(function(x){return x.id===a.provider_id;});return '<option value="'+esc(a.id)+'">'+esc((p&&p.name)||'مريض')+' — '+esc((pr&&pr.name)||'')+'</option>';}).join('')+'</select></label>'+
  c.select('patient_id','المريض',(data.patients||[]).map(function(p){return [p.id,(p.name||'')+(p.file_no?' — '+p.file_no:'')];}))+
  c.select('provider_id','الطبيب',(data.providers||[]).filter(function(p){return p.active!==false;}).map(function(p){return [p.id,p.name+(p.department?' — '+p.department:'')];}))+
  '<fieldset class="rfu-after"><legend>المتابعة بعد</legend><div class="po-chips">'+AFTER.map(function(x,i){return '<button type="button" class="po-chip'+(i===2?' on':'')+'" data-after="'+x[0]+':'+x[1]+'" aria-pressed="'+(i===2)+'">'+x[2]+'</button>';}).join('')+'<button type="button" class="po-chip" data-after="date" aria-pressed="false">تاريخ…</button></div><input type="date" name="due_date" hidden></fieldset>'+
  '<label>ملاحظة للمتابعة (اختياري)<input name="note" maxlength="300" placeholder="مثلاً: إعادة تحليل سكر تراكمي قبل الكشف"></label>'+
  '<p class="rfu-hint">مفيش ميعاد بيتحجز دلوقتي ومفيش مكان بيتشغل في جدول الدكتور. هتظهر في «متابعات مطلوبة» قبل ميعادها بأسبوعين.</p>';
 var root=c.modal('متابعة مطلوبة',body,function(v){var on=root.querySelector('[data-after].on'),p={patient_id:v.patient_id,provider_id:v.provider_id,note:v.note||undefined,source_appointment_id:v.from_appt||undefined};
   if(!on)throw new Error('اختار المتابعة بعد قد إيه');var k=on.getAttribute('data-after');if(k==='date'){if(!v.due_date)throw new Error('اختار التاريخ');p.due_date=v.due_date;}else{var s=k.split(':');p[s[0]]=+s[1];}
   return rpc(state.ws,'create',p);},function(){toast('اتسجّلت المتابعة');load();});
 if(!root)return;var f=root.querySelector('form');
 f.elements.from_appt.onchange=function(){var a=(data.appointments||[]).find(function(x){return x.id===this.value;}.bind(this));if(!a)return;f.elements.patient_id.value=a.patient_id;f.elements.provider_id.value=a.provider_id;};
 root.querySelector('.rfu-after').addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-after]');if(!b)return;root.querySelectorAll('[data-after]').forEach(function(x){x.classList.toggle('on',x===b);x.setAttribute('aria-pressed',String(x===b));});f.elements.due_date.hidden=b.getAttribute('data-after')!=='date';});}
function decorate(c,section){if(!c||!c.host||!c.data||!c.data.workspace||c.data.workspace.mode!=='live')return;if(section&&section!=='operations'&&section!=='appointments')return;
 var R=w.SSMPDRoles,a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;if(R&&R.isNursingOnly&&a&&R.isNursingOnly(a))return;   // #67: hidden for nursing alone
 state.ctx=c;state.ws=c.data.workspace.id||c.workspace;render();load();}
w.SSMPDFollowUps={decorate:decorate,load:load,state:state,_t:{rowHtml:rowHtml,cardHtml:cardHtml,dueBadge:dueBadge,waLink:waLink,WINDOW_DAYS:WINDOW_DAYS}};
})(window,document);
