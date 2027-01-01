/* «مرضى سابقون»: laser / cosmetic and physiotherapy patients from before the follow-up plans, with a suggested day and its reason (medical director 2026-12-24, owner 2027-01-01).
   Loaded by reception-follow-ups.js when the list «يحتاج متابعة» opens. Server: public.clinic_reception_old_visits (20270103700000), OFF until the manager turns it on.
   Nothing is booked, planned or sent from here by itself: «احجز» opens the usual booking window with the patient, doctor, service and day filled. */
(function(w,d){'use strict';
if(w.SSMPDOldVisits)return;
var S={ws:null,open:false,st:null,rows:null},CARE={laser:'ليزر وتجميل',physio:'علاج طبيعي'};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function rpc(a,p){return Promise.resolve(w.SSMPDDb.client.rpc('clinic_reception_old_visits',{p_workspace:S.ws,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function day(v,o){return new Date(v+'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn',Object.assign({timeZone:'UTC',day:'numeric',month:'numeric',year:'numeric'},o||{}));}
function longDay(v){return new Date(v+'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'UTC',weekday:'long',day:'numeric',month:'long'});}
function sessions(n){return n===1?'جلسة واحدة':n===2?'جلستان':n+(n>=3&&n<=10?' جلسات':' جلسة');}
function patients(n){return n===1?'مريض واحد':n===2?'مريضان':n+(n>=3&&n<=10?' مرضى':' مريضًا');}
/* why he is on the list, in one sentence */
function why(r){var a=[];
 if(r.left)a.push('باقٍ في الباقة '+sessions(r.left)+'، وتنتهي يوم '+day(r.expires_on));
 if(r.last_day)a.push('آخر جلسة يوم '+day(r.last_day)+(r.care==='laser'?'، والتالية بعد 21 يومًا':'، والمعتاد 3 جلسات في الأسبوع'));
 else a.push('لم تُسجَّل له جلسة بعد');
 return a.join('. ')+'.';}
function btn(a,r,t,c){return '<button type="button" class="'+(c||'calm-btn quiet')+'" data-ov="'+a+'" data-p="'+esc(r.patient_id)+'" data-c="'+r.care+'">'+t+'</button>';}
function row(r){var ends=r.expires_on&&r.expires_on<r.suggested,k=r.patient_id+r.care,ph=String(r.phone||'').replace(/[^0-9+]/g,'');
 return '<div class="rfu-row calm-row" data-ov-row="'+esc(k)+'"><div><h3 class="rfu-name">'+esc(r.patient_name)+(r.file_no?' <bdi dir="ltr">'+esc(r.file_no)+'</bdi>':'')+'</h3><h4 class="rfu-sub">'+
  (r.declined?'<span class="calm-word no">رفض الموعد</span>':'اليوم المقترح: <b>'+esc(longDay(r.suggested))+'</b>'+(ends?' <span class="calm-word wait">الباقة تنتهي قبله</span>':''))+'</h4></div>'+
  '<p>'+(r.declined?'السبب: '+esc(r.reason||''):esc(why(r)))+'<br>'+(r.doctor_name?esc(r.doctor_name):'الطبيب غير محدد، اختره عند الحجز')+(r.service_name?' · '+esc(r.service_name):'')+(r.attempts&&!r.declined?' · محاولات الاتصال: '+r.attempts:'')+'</p>'+
  '<div class="calm-acts">'+(r.declined?btn('restore',r,'أعده إلى القائمة'):btn('book',r,'احجز','calm-go')+'<button type="button" class="calm-btn quiet" data-ov="more" aria-expanded="false">المزيد</button>')+'</div>'+
  (r.declined?'':'<div class="rfu-act" hidden>'+(ph?'<a class="calm-btn quiet" href="tel:'+esc(ph)+'">اتصال</a>':'')+btn('attempt',r,'اتصلت ولم يرد')+btn('decline',r,'المريض لا يريد الموعد')+'</div>')+'</div>';}
function group(c){var all=S.rows.filter(function(r){return r.care===c;}),on=all.filter(function(r){return !r.declined;}),off=all.filter(function(r){return r.declined;});if(!all.length)return '';
 return '<div data-ov-group="'+c+'"><div class="calm-lh"><h3>'+CARE[c]+' ('+on.length+')</h3></div>'+on.map(row).join('')+(off.length?'<details class="rfu-rest"><summary>رفضوا الموعد ('+off.length+')</summary>'+off.map(row).join('')+'</details>':'')+'</div>';}
function how(){return '<details class="rfu-how"><summary>شرح</summary><p class="rfu-hint">مرضى الليزر والتجميل والعلاج الطبيعي السابقون الذين ليس لهم موعد قادم: من بقيت له جلسات في باقة سارية، أو حضر جلسة خلال آخر '+S.st.window_days+' يومًا. اليوم المقترح لا يحجز وقتًا، ولا تُرسل أي رسالة إلى المريض. اتصل به أولًا، ثم اضغط «احجز». بعد تنفيذ الجلسة يقترح البرنامج الجلسات التالية تلقائيًا.</p></details>';}
function html(){var s=S.st,n=(s.counts?+s.counts.laser.patients+ +s.counts.physio.patients:0);
 if(!s.on)return '<div class="calm-lh"><h3>مرضى سابقون</h3><span class="calm-word">متوقفة</span></div><p class="rfu-hint ov-pad">'+(n?patients(n)+' سيظهرون للاستقبال: '+s.counts.laser.patients+' ليزر وتجميل، و'+s.counts.physio.patients+' علاج طبيعي.':'لا يوجد مرضى سابقون يحتاجون موعدًا الآن.')+'</p><div class="calm-acts ov-pad"><button type="button" class="calm-go" data-ov="on">شغّل القائمة</button></div>'+how();
 if(!n&&!S.open)return '';
 return '<button type="button" class="calm-lh ov-head" data-ov="toggle" aria-expanded="'+S.open+'"><h3>مرضى سابقون يحتاجون موعدًا ('+n+')</h3><span>'+(S.open?'إخفاء':'عرض')+'</span></button>'+
  (!S.open?'':S.err?'<p class="rfu-empty calm-empty" role="alert">تعذّر فتح القائمة. <button type="button" class="calm-btn quiet" data-ov="again">إعادة المحاولة</button></p>':!S.rows?'<p class="rfu-empty calm-empty">جارٍ التحميل…</p>':
   (S.rows.length?group('laser')+group('physio'):'<p class="rfu-empty calm-empty">لا يوجد مرضى سابقون يحتاجون موعدًا الآن.</p>')+how()+(s.can_switch?'<div class="calm-acts ov-pad"><button type="button" class="calm-btn quiet" data-ov="off">أوقف القائمة</button></div>':''));}
/* x: {ws, context, book(row), close()} from reception-follow-ups.js */
function mount(el,x){if(S.ws!==x.ws)S={ws:x.ws,open:false,st:null,rows:null};
 function paint(){if(!el.isConnected)return;if(!S.st||!(S.st.on||S.st.can_switch)){el.hidden=true;return;}var h=html();el.hidden=!h;el.innerHTML=h;}
 function status(){return rpc('status').then(function(r){S.st=r;},function(){S.st=null;/* an older server, or no right: nothing shows */}).then(paint);}
 function list(){S.err=false;return rpc('list').then(function(r){S.rows=r.rows||[];},function(){S.rows=null;S.err=true;}).then(paint);}
 function again(){return Promise.all([status(),S.open?list():null]);}
 function send(a,p,ok,b){if(b)b.disabled=true;return rpc(a,p).then(function(){toast(ok);return again();}).catch(function(e){toast(e.message||'تعذّر الحفظ. حاول مرة أخرى.','error');return again();});}
 el.onclick=function(e){var t=e.target.closest&&e.target.closest('[data-ov]');if(!t)return;e.stopPropagation();
  var a=t.getAttribute('data-ov'),id=t.getAttribute('data-p'),c=t.getAttribute('data-c'),r=(S.rows||[]).find(function(y){return y.patient_id===id&&y.care===c;});
  if(a==='toggle'){S.open=!S.open;paint();return S.open?list():null;}
  if(a==='again')return list();
  if(a==='more'){var b=t.parentNode.nextElementSibling;b.hidden=!b.hidden;return t.setAttribute('aria-expanded',String(!b.hidden));}
  if(a==='on'||a==='off'){S.open=a==='on';return send('switch',{on:a==='on'},a==='on'?'القائمة تظهر الآن للاستقبال':'توقفت القائمة، وما سُجِّل فيها محفوظ',t);}
  if(!r)return;
  if(a==='book'){x.close();return x.book(r);}
  if(a==='attempt')return send('attempt',{patient_id:id,care:c},'سُجّلت محاولة الاتصال',t);
  if(a==='restore')return send('restore',{patient_id:id,care:c},'عاد المريض إلى القائمة',t);
  if(a==='decline'){x.close();x.context.modal('المريض لا يريد الموعد','<p data-wide>'+esc(r.patient_name)+' · '+CARE[c]+'</p><label data-wide>السبب<input name="reason" required minlength="3" maxlength="200" placeholder="مثال: يكمل العلاج في مكان آخر"></label>',function(v){return rpc('decline',{patient_id:id,care:c,reason:v.reason});},function(){toast('سُجّل الرفض');},{ok:'تسجيل'});}
 };
 paint();return again();}
w.SSMPDOldVisits={mount:mount,_t:{why:why,row:row}};
})(window,document);
