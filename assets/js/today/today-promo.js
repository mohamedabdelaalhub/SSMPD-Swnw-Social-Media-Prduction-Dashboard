/* «الرسائل الدعائية» — shift checklist phase 3 (owner 2026-12-18 «موافق» on the text and the daily count; mockup pages 5–6).
   Loaded lazily by today-shift-checklist.js («افتح» on the morning task, or «الرسائل الدعائية» on the managers' card).
   A full-screen panel with ✕: today's list of patient files (count = numbers ÷ 26 working days, so a number is reached about once a
   month and never more), the ready text, and per file:
     «واتساب»          opens wa.me with the ready text on the clinic phone — the system sends NOTHING, no paid templates
     «اتبعتت ✓»        records the send (public.promo_mark(id,'sent')); the server refuses a number messaged in the last 30 days
     «لا يريد رسائل»   asks once more, then the number never comes back (promo_mark(id,'optout'))
     «تراجع»           undo of the employee's own send today
   Owner / GM / super admin also see «تعديل النص» (promo_admin('text')) and the counts (promo_admin('get')).
   While the text still holds «...» the list is read-only. Numbers are 0-9 (ar-EG-u-nu-latn). */
(function(w,d){'use strict';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function num(n){return Number(n||0).toLocaleString('ar-EG-u-nu-latn');}
function hm(t){if(!t)return '';var x=new Date(t);return isNaN(x)?'':new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'numeric',minute:'2-digit'}).format(x);}
function month(t){if(!t)return '';var x=new Date(t);return isNaN(x)?'':new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',month:'long',year:'numeric'}).format(x);}
function rpc(n,args){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(Error('الاتصال غير متاح'));return Promise.resolve(c.rpc(n,args||{})).then(function(r){if(!r)throw Error('تعذّر الاتصال');if(r.error){var e=Error(r.error.message||'تعذّر الحفظ');e.hint=r.error.hint;throw e;}return r.data;});}
function waLink(phone,text){return /^201[0-9]{9}$/.test(String(phone||''))?'https://wa.me/'+phone+'?text='+encodeURIComponent(text||''):'';}

function open(opts){opts=opts||{};var old=d.querySelector('[data-pr-panel]');if(old)old.remove();
 var p=d.createElement('div');p.className='sc-panel';p.setAttribute('data-pr-panel','');p.setAttribute('role','dialog');p.setAttribute('aria-modal','true');
 p.innerHTML='<div class="sc-p-bar"><button type="button" class="sc-x" data-pr-x aria-label="إغلاق">✕</button><h2>الرسائل الدعائية</h2><span></span></div><div class="sc-p-body" data-pr-body><p class="sc-note">جارٍ التحميل…</p></div>';
 d.body.appendChild(p);var body=p.querySelector('[data-pr-body]'),v=null,editing=false,asking=null,stats=null;
 function close(){d.removeEventListener('keydown',key);p.remove();if(opts.onClose)opts.onClose();}
 function key(e){if(e.key!=='Escape')return;if(asking){asking=null;draw();return;}if(editing){editing=false;draw();return;}close();}
 d.addEventListener('keydown',key);p.querySelector('[data-pr-x]').onclick=close;
 function err(m){var e=body.querySelector('[data-pr-err]');if(e){e.textContent=m;e.hidden=false;}}
 function load(){return rpc('promo_today').then(function(r){v=r;draw();if(v.manager)rpc('promo_admin',{p_action:'get',p:{}}).then(function(s){stats=s;draw();},function(){});},
  function(e){body.innerHTML='<p class="sc-err" data-pr-err>'+esc(e.message)+'</p><button type="button" class="btn" data-pr-close2>رجوع</button>';body.querySelector('[data-pr-close2]').onclick=close;});}
 function act(id,action,btn){if(btn)btn.disabled=true;return rpc('promo_mark',{p_patient:id,p_action:action}).then(function(r){v=r;asking=null;draw();},
  function(e){if(btn)btn.disabled=false;if(e.hint==='stale'){load().then(function(){err(e.message);});return;}err(e.message);});}
 function rowHtml(r){var last=r.last_visit?'آخر زيارة: '+month(r.last_visit):'لا توجد زيارة مسجّلة';
  var head='<div class="sc-tx"><b><span dir="ltr" class="pr-no">'+esc(r.file_no)+'</span> · '+esc(r.name)+'</b><small>'+(r.sent?'اتبعتت '+esc(hm(r.sent_at)):esc(last))+'</small></div>';
  if(r.sent)return '<li class="sc-row" data-pr-row="'+esc(r.id)+'" data-pr-sent-row>'+'<span class="sc-m sc-man" aria-hidden="true">✓</span>'+head+'<div class="sc-acts">'+(r.mine?'<button type="button" class="sc-go sc-ghost" data-pr-undo="'+esc(r.id)+'">تراجع</button>':'')+'</div></li>';
  if(asking===r.id)return '<li class="sc-row pr-ask" data-pr-row="'+esc(r.id)+'"><div class="sc-tx"><b>'+esc(r.file_no)+' — المريض لا يريد رسائل؟</b><small>لن تصل هذا الرقم أي رسالة دعائية بعد ذلك.</small></div><div class="sc-acts"><button type="button" class="sc-go" data-pr-out-ok="'+esc(r.id)+'">تأكيد</button><button type="button" class="sc-go sc-ghost" data-pr-out-no>رجوع</button></div></li>';
  var link=v.ready?waLink(r.phone,v.text):'';
  return '<li class="sc-row" data-pr-row="'+esc(r.id)+'"><span class="sc-m sc-no" aria-hidden="true"></span>'+head+'<div class="sc-acts pr-acts">'+
   (link?'<a class="sc-go pr-wa" data-pr-wa href="'+esc(link)+'" target="_blank" rel="noopener">واتساب</a><button type="button" class="sc-go" data-pr-sent="'+esc(r.id)+'">اتبعتت ✓</button>':'')+
   '<button type="button" class="sc-go sc-ghost" data-pr-out="'+esc(r.id)+'">لا يريد رسائل</button></div></li>';}
 function draw(){if(!v)return;var left=Math.max((v.n||0)-(v.sent||0),0),pct=v.n?Math.round(100*Math.min(v.sent,v.n)/v.n):0;
  var h='<section class="sc-box" data-pr-sum><div class="sc-hd"><b>قائمة اليوم — '+num(v.n)+' '+(v.n===1?'رقم':'أرقام')+'</b><span class="sc-chip sc-b">الحصة اليومية</span></div>'+
   '<div class="sc-prog" role="progressbar" aria-valuemin="0" aria-valuemax="'+num(v.n)+'" aria-valuenow="'+num(v.sent)+'"><i style="width:'+pct+'%"></i></div>'+
   '<p class="sc-note" data-pr-count>تمّ '+num(v.sent)+' · المتبقي '+num(left)+'</p>'+
   (v.ready?'':'<p class="pr-wait" data-pr-wait>نص الرسالة لم يكتمل بعد'+(v.manager?' — اكتب عرض هذا الشهر من «تعديل النص».':' — في انتظار المدير.')+'</p>')+'</section>';
  if(editing)h+='<section class="sc-form" data-pr-form><label class="sc-lbl">نص الرسالة الشهرية<textarea data-pr-text maxlength="1000" rows="5">'+esc(v.text)+'</textarea></label>'+
   '<p class="sc-note">اكتب العرض مكان «...». يُرسَل يدويًا من هاتف المركز، ولا تُستخدم قوالب مدفوعة.</p>'+
   '<div class="rl-acts"><button type="button" class="btn rl-main" data-pr-save>حفظ</button><button type="button" class="btn" data-pr-cancel>رجوع</button></div></section>';
  else h+='<section class="sc-box" data-pr-msg><div class="sc-hd"><b>النص الجاهز</b>'+(v.manager?'<button type="button" class="sc-go" data-pr-edit>تعديل النص</button>':'')+'</div><p class="pr-text">'+esc(v.text)+'</p>'+
   (v.manager&&stats?'<p class="sc-note" data-pr-stats>الأرقام المستهدفة '+num(stats.base)+' · رفضوا الرسائل '+num(stats.optouts)+' · أُرسل خلال 30 يومًا '+num(stats.sent_30)+'</p>':'')+'</section>';
  var rows=v.rows||[];
  h+='<section class="sc-box pr-list">'+(rows.length?'<ul class="sc-rows" data-pr-rows>'+rows.map(rowHtml).join('')+'</ul>':'<p class="sc-note" data-pr-empty>لا توجد أرقام في قائمة اليوم.</p>')+'</section>'+
   '<p class="sc-note">«واتساب» يفتح رسالة جاهزة من هاتف المركز ولا يرسل شيئًا بنفسه؛ اضغط «اتبعتت ✓» بعد الإرسال. لا يصل الرقم أكثر من رسالة كل 30 يومًا.</p>'+
   '<p class="sc-err" data-pr-err hidden></p><div class="rl-acts"><button type="button" class="btn" data-pr-back>رجوع</button></div>';
  body.innerHTML=h;wire();}
 function wire(){body.querySelector('[data-pr-back]').onclick=close;
  body.querySelectorAll('[data-pr-sent]').forEach(function(b){b.onclick=function(){act(b.dataset.prSent,'sent',b);};});
  body.querySelectorAll('[data-pr-undo]').forEach(function(b){b.onclick=function(){act(b.dataset.prUndo,'undo',b);};});
  body.querySelectorAll('[data-pr-out]').forEach(function(b){b.onclick=function(){asking=b.dataset.prOut;draw();};});
  body.querySelectorAll('[data-pr-out-ok]').forEach(function(b){b.onclick=function(){act(b.dataset.prOutOk,'optout',b);};});
  body.querySelectorAll('[data-pr-out-no]').forEach(function(b){b.onclick=function(){asking=null;draw();};});
  var ed=body.querySelector('[data-pr-edit]');if(ed)ed.onclick=function(){editing=true;draw();var t=body.querySelector('[data-pr-text]');if(t&&t.focus)t.focus();};
  var cn=body.querySelector('[data-pr-cancel]');if(cn)cn.onclick=function(){editing=false;draw();};
  var sv=body.querySelector('[data-pr-save]');if(sv)sv.onclick=function(){var b=this;b.disabled=true;
   rpc('promo_admin',{p_action:'text',p:{text:body.querySelector('[data-pr-text]').value}}).then(function(s){stats=s;editing=false;return load();},function(e){b.disabled=false;err(e.message);});};}
 load();return p;}
w.SSMPDPromo={open:open};
})(window,document);
