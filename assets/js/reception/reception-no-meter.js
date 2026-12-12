/* SSMPD — «جلسات ليزر من غير قراية عداد» (owner 2026-11-27 «موافق على النبضات من غير عداد مؤقتاً»; mig 20261127300000; help 346).
   «كمّل الناقص» (owner 2026-12-11 «عايز الاجراءات اللي ممكن اعملها في الحالة دي علشان اصلح الناقص», sample approved 2026-12-12;
   mig 20261212780000). A card on top of the reception screen:
   * the owner / managers (super admin, general manager, financial manager, workspace manager — the server decides): one small card per
     SESSION (the services executed together: same visit, device, employee and time — «تنفيذ الكل» saves one time), what is missing, and the actions
     «كمّل الناقص» (window: counter before / after or the right count only, optional device photo, reason), «كله تمام ✓», «الصورة»,
     «اطلب من <الموظف>» (a notice in the employee's 🔔). Undo toast after each action; «اللي اتراجعت (N)» lists who / when / what.
   * the employee a manager asked: only the sessions asked of them, with «كمّل الناقص».
   Only the device row changes; a per-pulse service with a different count goes to the accounts as «في غلطة» (server side).
   Mobile: one column of cards (no wide table). Search box when the list is long; ✕ hides the card for this visit of the page. */
(function(w,d){'use strict';
var hidden={},toastT=null;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function num(v){return Number(v||0).toLocaleString('en-US',{maximumFractionDigits:3});}
function when(v){try{return v?new Date(v).toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'long',hour:'numeric',minute:'2-digit'}):'';}catch(e){return '';}}
function day(v){try{return v?new Date(v).toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'long'}):'';}catch(e){return '';}}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(n,a){var cl=client();if(!cl)return Promise.reject(new Error('مفيش اتصال'));
 return Promise.resolve(cl.rpc(n,a||{})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'حصل خطأ');return r?r.data:null;});}
function first(n){return String(n||'').trim().split(/\s+/)[0]||'الموظف';}
function say(m,bad){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,bad?'error':'success');}

/* ---------- sessions: the services executed together ---------- */
function group(rows){var out=[],by={};
 rows.forEach(function(z){var st=z.review?'r:'+z.review.status:'open',k=[z.visit_id||z.order_id,z.device_id,z.by_id||z.by,String(z.at||''),st].join('|');
  var s=by[k];if(!s){s=by[k]={key:k,ids:[],rows:[],device:z.device,at:z.at,by:z.by,by_id:z.by_id,file_no:z.file_no,review:z.review||null,ask:z.ask||null,evidence:null,per_pulse:false,typed:0,billed:0};out.push(s);}
  s.ids.push(z.order_id);s.rows.push(z);s.typed+=Number(z.pulses||0);if(z.evidence&&!s.evidence)s.evidence=z.evidence;if(z.ask&&!s.ask)s.ask=z.ask;
  if(z.per_pulse){s.per_pulse=true;s.billed+=Number(z.billed||0);}
  if(z.review&&s.review){if(s.rows.length>1)s.review=Object.assign({},s.review,{pulses:Number(s.review.pulses||0)+Number(z.review.pulses||0)});if(z.review.report)s.review.report=true;}});
 return out;}
function pulses(n){return '<span class="rnm-pul" dir="ltr">'+num(n)+'<small>نبضة</small></span>';}
function openHtml(s,mgr,me){var miss=['قراية العداد'];if(!s.evidence)miss.push('صورة الجهاز');
 return '<article class="rnm-s" data-nm-session="'+esc(s.key)+'">'+
  '<div class="rnm-top"><b class="rnm-dev">'+esc(s.device)+'</b>'+pulses(s.typed)+'</div>'+
  '<ul class="rnm-sv">'+s.rows.map(function(z){return '<li data-no-meter-row><span>'+esc(z.service)+'</span>'+(s.rows.length>1?'<span dir="ltr">'+num(z.pulses)+'</span>':'')+'</li>';}).join('')+'</ul>'+
  '<div class="rnm-meta"><span>'+esc(s.by)+'</span><span>'+esc(when(s.at))+'</span>'+(s.file_no?'<span>ملف <bdi dir="ltr">'+esc(s.file_no)+'</bdi></span>':'')+(s.per_pulse?'<span>سعرها بالنبضة</span>':'')+'</div>'+
  '<div class="rnm-miss">ناقص: '+miss.map(function(m){return '<span>'+m+'</span>';}).join('')+'</div>'+
  (s.ask?'<p class="rnm-asked">اتطلب من '+esc(first(s.ask.to))+' · '+esc(when(s.ask.at))+'</p>':'')+
  '<div class="rnm-btns"><button type="button" class="btn btn-primary" data-nm-fix>كمّل الناقص</button>'+
  (mgr?'<button type="button" class="btn" data-nm-ok>كله تمام ✓</button>':'')+
  (s.evidence?'<button type="button" class="btn" data-no-meter-photo="'+esc(s.evidence)+'">الصورة</button>':'')+
  (mgr&&!s.ask&&s.by_id&&s.by_id!==me?'<button type="button" class="btn" data-nm-ask>اطلب من '+esc(first(s.by))+'</button>':'')+'</div></article>';}
function doneText(r){if(!r)return '';var t=r.status==='ok'?'كله تمام':r.mode==='meter'?'اتصلّحت بقراية العداد: '+num(r.pulses)+' نبضة':'اتصلّح العدد: '+num(r.pulses)+' نبضة';
 if(r.report)t+=' · راحت للحسابات في «طلبات مستنية موافقتك»';else if(r.report_note)t+=' · '+r.report_note;return t;}
function doneHtml(s,mgr,me){var r=s.review||{},undo=!r.report&&(mgr||r.by_id===me);
 return '<div class="rnm-done" data-nm-session="'+esc(s.key)+'"><span>✓ '+esc(s.device)+' · '+esc(day(s.at))+(s.file_no?' · ملف <bdi dir="ltr">'+esc(s.file_no)+'</bdi>':'')+
  ' — '+esc(doneText(r))+' ('+esc(first(r.by))+'، '+esc(day(r.at))+')</span>'+(undo?'<button type="button" class="rnm-link" data-nm-undo>تراجع</button>':'')+'</div>';}

/* ---------- the card ---------- */
function card(host,c){if(!host||!c||!c.workspace||hidden[c.workspace])return Promise.resolve(null);if(!client())return Promise.resolve(null);
 return rpc('clinic_reception_no_meter_sessions',{p_workspace:c.workspace}).then(function(x){
  var old=host.querySelector('[data-no-meter-card]'),openMore=!!(old&&old.querySelector('[data-nm-old]:not([hidden])'));if(old)old.remove();
  if(!x||!host.isConnected)return null;var mgr=!!x.allowed,rows=mgr?(x.rows||[]):(x.asked||[]);if(!rows.length)return null;
  var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,me=x.me||(a&&a.id),ss=group(rows),open=ss.filter(function(s){return !s.review;}),done=ss.filter(function(s){return s.review;});
  var sec=d.createElement('section');sec.className='rnm-card';sec.setAttribute('data-no-meter-card','');sec.setAttribute('dir','rtl');
  var badge=open.length?(open.length===1?'جلسة واحدة محتاجة':open.length+' جلسات محتاجة')+' مراجعة'+(mgr?' · آخر 30 يوم':''):'مفيش حاجة مستنية';
  sec.innerHTML='<div class="rnm-h"><h3>'+(mgr?'جلسات ليزر من غير قراية عداد':'مطلوب منك تكمّل قراية العداد')+'<span class="rnm-badge">'+badge+'</span></h3>'+
    '<button type="button" class="btn rnm-x" data-no-meter-close aria-label="إخفاء لحد ما أفتح الصفحة تاني">✕</button></div>'+
   '<p class="rnm-note">'+(mgr?'الموظف كتب عدد النبضات بس، من غير قراية العداد. دوس «كمّل الناقص» وحط قراية العداد أو صورة شاشة الجهاز، أو «كله تمام ✓» لو الرقم مظبوط.'
     :'الإدارة طلبت منك تكمّل قراية العداد أو صورة شاشة الجهاز للجلسات دي. دوس «كمّل الناقص».')+'</p>'+
   (open.length>=9?'<input type="search" class="rnm-q" data-no-meter-q placeholder="دوّر بالجهاز أو الموظف أو الخدمة أو رقم الملف" aria-label="دوّر في جلسات من غير عداد">':'')+
   '<div class="rnm-list" data-nm-list>'+(open.length?open.map(function(s){return openHtml(s,mgr,me);}).join(''):'<div class="rnm-allok">كل الجلسات اتراجعت ✓</div>')+'</div>'+
   (done.length?'<button type="button" class="rnm-link" data-nm-more aria-expanded="'+openMore+'">اللي اتراجعت ('+done.length+')</button><div class="rnm-old" data-nm-old'+(openMore?'':' hidden')+'>'+done.map(function(s){return doneHtml(s,mgr,me);}).join('')+'</div>':'');
  var anchor=host.querySelector('.rx-header');if(anchor)anchor.after(sec);else host.prepend(sec);
  var byKey={};ss.forEach(function(s){byKey[s.key]=s;});
  function again(){return card(host,c);}
  sec.querySelector('[data-no-meter-close]').onclick=function(){hidden[c.workspace]=true;sec.remove();};
  var q=sec.querySelector('[data-no-meter-q]');if(q)q.oninput=function(){var t=q.value.trim();sec.querySelectorAll('[data-nm-list] [data-nm-session]').forEach(function(el){el.hidden=!!t&&el.textContent.indexOf(t)<0;});};
  sec.addEventListener('click',function(e){var b=e.target.closest('button');if(!b||!sec.contains(b))return;var box=b.closest('[data-nm-session]'),s=box&&byKey[box.getAttribute('data-nm-session')];
   if(b.hasAttribute('data-nm-more')){var o=sec.querySelector('[data-nm-old]');o.hidden=!o.hidden;b.setAttribute('aria-expanded',String(!o.hidden));return;}
   if(b.hasAttribute('data-no-meter-photo')){photo(b.getAttribute('data-no-meter-photo'));return;}
   if(!s)return;
   if(b.hasAttribute('data-nm-fix')){fixWindow(c,s,mgr,again);return;}
   if(b.hasAttribute('data-nm-ok')){act(b,c,'ok',s,'اتسجّل إن الجلسة دي تمام',again);return;}
   if(b.hasAttribute('data-nm-ask')){act(b,c,'ask',s,'اتبعت لـ '+first(s.by)+' في الإشعارات 🔔',again,true);return;}
   if(b.hasAttribute('data-nm-undo')){act(b,c,'undo',s,'رجّعت الجلسة لـ «محتاجة مراجعة»',again,true);return;}});
  return sec;}).catch(function(){return null;});}
function photo(p){var cl=client();if(!cl||!cl.storage)return;
 Promise.resolve(cl.storage.from('shift-expense-receipts').createSignedUrl(p,120)).then(function(r){if(r&&r.error)throw r.error;w.open(r.data.signedUrl,'_blank','noopener');})
  .catch(function(e){say((e&&e.message)||'مقدرتش أفتح الصورة',true);});}
function undoFn(c,s,again){return function(){return rpc('clinic_reception_no_meter_review',{p_workspace:c.workspace,p_action:'undo',p_payload:{order_ids:s.ids}}).then(again);};}
function act(b,c,a,s,msg,again,noUndo){b.disabled=true;
 return rpc('clinic_reception_no_meter_review',{p_workspace:c.workspace,p_action:a,p_payload:{order_ids:s.ids}}).then(function(){
  toast(msg,noUndo?null:undoFn(c,s,again));return again();})
  .catch(function(e){b.disabled=false;say(e.message||'حصل خطأ',true);});}
function toast(msg,undo){var t=d.querySelector('[data-nm-toast]');if(!t){t=d.createElement('div');t.className='rnm-toast';t.setAttribute('data-nm-toast','');t.setAttribute('role','status');d.body.appendChild(t);}
 t.innerHTML='<span>'+esc(msg)+'</span>'+(undo?'<button type="button" data-nm-toast-undo>تراجع</button>':'');t.hidden=false;clearTimeout(toastT);
 var u=t.querySelector('[data-nm-toast-undo]');if(u)u.onclick=function(){u.disabled=true;t.hidden=true;Promise.resolve(undo()).catch(function(e){say(e.message||'مقدرتش أتراجع',true);});};
 toastT=setTimeout(function(){t.hidden=true;},6000);}

/* ---------- «كمّل الناقص» window ---------- */
function uploadPhoto(file){var c=client();if(!c||!c.storage)return Promise.reject(new Error('مقدرتش أرفع الصورة — احفظ من غيرها'));
 return Promise.resolve(c.auth&&c.auth.getUser?c.auth.getUser():null).then(function(u){var uid=u&&u.data&&u.data.user&&u.data.user.id;if(!uid)throw new Error('سجّل الدخول تاني');
  var ext=(String(file.name||'').split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'').slice(0,5)||'jpg',pth=uid+'/laser-fix-'+Date.now()+'-'+Math.random().toString(36).slice(2,8)+'.'+ext;
  return Promise.resolve(c.storage.from('shift-expense-receipts').upload(pth,file,{upsert:false,contentType:file.type||undefined})).then(function(r){if(r&&r.error)throw r.error;return pth;});});}
function calcText(s,n,mgr){if(n==null)return ['','الموظف كتب '+num(s.typed)+' نبضة.'];
 if(!(n>0))return ['w','العداد بعد الجلسة لازم يبقى أكبر من قبلها.'];
 if(n===s.typed)return ['g','مطابق لعدد الموظف ('+num(n)+' نبضة). الجلسة هتبقى متصلّحة.'];
 var dd=n-s.typed,t='الرقم الصح '+num(n)+' نبضة والموظف كتب '+num(s.typed)+' — فرق '+(dd>0?'+':'−')+num(Math.abs(dd))+'.';
 t+=s.per_pulse?' الخدمة دي سعرها بالنبضة، والفاتورة اتعملت على '+num(s.billed)+' نبضة. الفاتورة مش هتتغير لوحدها، و'+(mgr?'هتظهر لك في «طلبات مستنية موافقتك» تقرر فيها.':'هتروح للحسابات يراجعوها.')
  :' الفاتورة وحساب الدكتور مش هيتغيروا؛ بيتصلّح بس عداد الجهاز وتقاريره.';
 return ['w',t];}
function fixWindow(c,s,mgr,again){var prev=d.querySelector('[data-nm-fx]');if(prev)prev.remove();var mode='meter',back=d.activeElement;
 var box=d.createElement('div');box.className='rnm-modal';box.setAttribute('data-nm-fx','');box.setAttribute('dir','rtl');
 var up=w.SSMPDUploadBox?w.SSMPDUploadBox.html({kind:'document',label:'صورة شاشة الجهاز (اختياري)',attr:'data-nm-photo',accept:'image/*',live:false,compact:true,take:'📷 صوّر',pick:'🖼 اختار'}):
  '<label class="rnm-l">صورة شاشة الجهاز (اختياري)<input type="file" accept="image/*" capture="environment" data-nm-photo></label>';
 box.innerHTML='<form class="rnm-sheet" role="dialog" aria-modal="true" aria-labelledby="rnm-fx-t" novalidate>'+
  '<div class="rnm-mh"><b id="rnm-fx-t">كمّل الناقص — '+esc(s.device)+' · '+esc(when(s.at))+'</b><button type="button" class="btn rnm-x" data-nm-fx-close aria-label="إغلاق">✕</button></div>'+
  '<div class="rnm-seg" role="group" aria-label="عندك إيه"><button type="button" data-nm-mode="meter" aria-pressed="true" class="is-on">عندي قراية العداد</button><button type="button" data-nm-mode="count" aria-pressed="false">عندي العدد بس</button></div>'+
  '<div class="rnm-two" data-nm-w="meter"><label class="rnm-l">العداد قبل الجلسة<input type="number" min="0" step="any" inputmode="decimal" name="meter_before" placeholder="مثلاً 120450"></label>'+
   '<label class="rnm-l">العداد بعد الجلسة<input type="number" min="0" step="any" inputmode="decimal" name="meter_after" placeholder="مثلاً 120574"></label></div>'+
  '<div data-nm-w="count" hidden><label class="rnm-l">عدد النبضات الصح'+(s.rows.length>1?' للجلسة كلها':'')+'<input type="number" min="1" step="any" inputmode="decimal" name="pulses"></label></div>'+
  '<div class="rnm-calc" data-nm-calc aria-live="polite"></div>'+up+
  '<label class="rnm-l">السبب<textarea name="reason" rows="2" maxlength="300" required placeholder="مثلاً: قريت العداد من سجل الجهاز"></textarea></label>'+
  '<p class="rnm-err" data-nm-err role="alert" hidden></p>'+
  '<button type="submit" class="btn btn-primary rnm-save" data-nm-save>احفظ التصليح</button></form>';
 d.body.appendChild(box);var f=box.querySelector('form'),calc=box.querySelector('[data-nm-calc]'),err=box.querySelector('[data-nm-err]');
 function val(nm){var v=f.elements[nm].value;return v===''?null:Number(v);}
 function total(){if(mode==='meter'){var b=val('meter_before'),a=val('meter_after');return b==null||a==null?null:Math.round((a-b)*1000)/1000;}return val('pulses');}
 function paint(){var x=calcText(s,total(),mgr);calc.className='rnm-calc'+(x[0]?' is-'+x[0]:'');calc.textContent=x[1];}
 function setMode(m){mode=m;box.querySelectorAll('[data-nm-mode]').forEach(function(b){var on=b.getAttribute('data-nm-mode')===m;b.classList.toggle('is-on',on);b.setAttribute('aria-pressed',String(on));});
  box.querySelectorAll('[data-nm-w]').forEach(function(x){x.hidden=x.getAttribute('data-nm-w')!==m;});paint();}
 function close(){d.removeEventListener('keydown',onKey);box.remove();if(back&&back.focus&&back.isConnected)back.focus();}
 function onKey(e){if(e.key==='Escape')close();}
 d.addEventListener('keydown',onKey);
 box.addEventListener('click',function(e){if(e.target===box){close();return;}var m=e.target.closest('[data-nm-mode]');if(m)setMode(m.getAttribute('data-nm-mode'));if(e.target.closest('[data-nm-fx-close]'))close();});
 f.addEventListener('input',paint);
 f.addEventListener('submit',function(e){e.preventDefault();err.hidden=true;var n=total(),why=f.elements.reason.value.trim(),p={order_ids:s.ids,mode:mode,reason:why};
  function bad(m){err.textContent=m;err.hidden=false;}
  if(mode==='meter'){if(val('meter_before')==null||val('meter_after')==null)return bad('اكتب العداد قبل الجلسة وبعدها');if(!(n>0))return bad('العداد بعد الجلسة لازم يبقى أكبر من قبلها');
   p.meter_before=val('meter_before');p.meter_after=val('meter_after');}
  else{if(!(n>0))return bad('اكتب عدد النبضات الصح');p.pulses=n;}
  if(why.length<3)return bad('اكتب السبب');
  var inp=box.querySelector('[data-nm-photo]'),file=inp&&inp.files&&inp.files[0],save=box.querySelector('[data-nm-save]');save.disabled=true;save.textContent='بيتحفظ…';
  (file?uploadPhoto(file).then(function(pth){p.evidence=pth;}):Promise.resolve()).then(function(){
   return rpc('clinic_reception_no_meter_review',{p_workspace:c.workspace,p_action:'fix',p_payload:p});}).then(function(r){close();
   var m='اتصلّحت الجلسة: '+num(r&&r.pulses)+' نبضة';if(r&&r.reports)m+=' · الفاتورة راحت للحسابات للمراجعة';else if(r&&r.report_note)m+=' · '+r.report_note;
   toast(m,r&&r.reports?null:undoFn(c,s,again));return again();})
   .catch(function(e2){save.disabled=false;save.textContent='احفظ التصليح';bad(e2.message||'حصل خطأ');});});
 setMode('meter');var fst=f.elements.meter_before;if(fst&&fst.focus)fst.focus();return box;}
w.SSMPDNoMeter={card:card,_t:{reset:function(){hidden={};},group:group,calcText:calcText}};
})(window,document);
