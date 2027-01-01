/* «خصم استثنائي + تنازل الطبيب عن أتعابه» (owner GO 2026-12-14; mig 20261214170000, RPC clinic_reception_line_relief).
   One window (calm style), tabs:
   * «خدمات الزيارات المفتوحة» — EVERY service line still «ordered» on an open visit (plus lines with a request in the last 3 days),
     searchable (name / file no / service / doctor). Each line always shows the two permanent buttons when the server would accept them
     for this person: «خصم استثنائي» (reception: above the normal ceiling, reason) and «تنازل الطبيب» (reception on the doctor's behalf,
     or the doctor himself). A line that cannot take them says why (insurance, another discount, package, offer, already executed).
   * «مستني قرار» — what this person may decide: the exceptional discount (≤ 50% GM / FM / super admin, > 50% super admin only, never
     the maker), the waiver (the doctor confirms from his own account; the super admin records the doctor's confirmation with a
     reference), the permanent contract waiver (accounts). The maker withdraws his own pending request here.
   * «تنازل دائم في العقد» (accounts) — request per doctor contract + service, approve / reject / end.
   * «كشف التنازلات» (accounts + the doctor himself) — waived lines with the doctor fee 0 and the flag.
   Entries: «إجراءات سريعة» → «خصم استثنائي أو تنازل طبيب» (reception-drawer.js), the strip «مستني قرارك» on the reception screen
   (for anyone with something to decide, e.g. the financial manager or the doctor), or SSMPDLineRelief.open(). ✕ / Esc close. */
(function(w,d){'use strict';
if(w.SSMPDLineRelief)return;
var RPC='clinic_reception_line_relief',state={L:null},strip={at:0,n:0,flight:null,hidden:false};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function num(n){return Number(n||0).toLocaleString('ar-EG-u-nu-latn',{maximumFractionDigits:2});}
function money(n){return num(n)+' ج.م';}
function day(v){var t=new Date(v);return isNaN(t)?'':new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'short'}).format(t);}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function uuid(){return w.crypto&&w.crypto.randomUUID?w.crypto.randomUUID():'10000000-1000-4000-8000-'+String(Date.now()).slice(-12).padStart(12,'0');}
function wsId(){var R=w.SSMPDReception,T=w.SSMPDTodayOps,c=T&&T.context?T.context():null;
 return (R&&R.workspace&&R.workspace())||(c&&(c.workspace||(c.data&&c.data.workspace&&c.data.workspace.id)))||null;}
function rpc(a,p,tok){var c=w.SSMPDDb&&w.SSMPDDb.client,ws=wsId();if(!c)return Promise.reject(new Error('تعذر الاتصال'));if(!ws)return Promise.reject(new Error('افتح «الاستقبال والخدمات» الأول'));
 return Promise.resolve(c.rpc(RPC,{p_workspace:ws,p_action:a,p_payload:p||{},p_token:tok||null})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return r?r.data:null;});}
var ST={pending:'مستني',approved:'اتطبّق',rejected:'اترفض',cancelled:'اتسحب',active:'ساري',ended:'انتهى'};
function chip(r){var k=r.kind==='discount'?'خصم استثنائي':'تنازل الطبيب';
 return '<span class="lr-chip st-'+esc(r.status)+'">'+k+(r.percent!=null?' '+num(r.percent)+'٪':'')+(r.confirm_mode==='term'?' (تنازل دائم في العقد)':'')+' — '+(r.status==='pending'?(r.kind==='waiver'?'مستني تأكيد الدكتور':(r.band==='owner'?'مستني السوبر أدمن':'مستني موافقة الإدارة')):ST[r.status]||r.status)+'</span>';}
function close(){var b=d.querySelector('[data-lr]');if(b)b.remove();d.removeEventListener('keydown',onKey);}
function onKey(e){if(e.key==='Escape')close();}
function open(tab){close();var box=d.createElement('div');box.className='lr-backdrop';box.setAttribute('data-lr','');
 box.innerHTML='<section class="lr calm" role="dialog" aria-modal="true" aria-labelledby="lr-t" dir="rtl"><header class="lr-h"><div><h3 id="lr-t">خصم استثنائي وتنازل الطبيب</h3><p class="lr-sub">على خدمة واحدة قبل التحصيل — كل طلب بموافقة حد غير اللي طلبه</p></div><button type="button" class="lr-x" data-lr-close aria-label="إغلاق">✕</button></header>'+
  '<div class="lr-tabs" role="tablist" data-lr-tabs></div><div data-lr-body class="lr-body"><p class="lr-wait">جاري التحميل…</p></div></section>';
 d.body.appendChild(box);box.querySelector('[data-lr-close]').onclick=close;box.addEventListener('click',function(e){if(e.target===box)close();});d.addEventListener('keydown',onKey);
 rpc('lines').then(function(L){state.L=L;tabs(box,L,tab||'lines');},function(e){box.querySelector('[data-lr-body]').innerHTML='<p class="lr-err" role="alert">'+esc(e.message)+'</p>';});
 return true;}
function tabs(box,L,t){var list=[['lines','خدمات الزيارات المفتوحة'],['pending','مستني قرار']];if(L.finance)list.push(['terms','تنازل دائم في العقد']);if(L.money||L.doctor)list.push(['waived','كشف التنازلات']);
 var host=box.querySelector('[data-lr-tabs]');host.innerHTML=list.map(function(x){return '<button type="button" role="tab" data-lr-tab="'+x[0]+'">'+x[1]+'</button>';}).join('');
 function show(k){[].forEach.call(host.querySelectorAll('[data-lr-tab]'),function(b){b.setAttribute('aria-selected',b.getAttribute('data-lr-tab')===k?'true':'false');});
  var body=box.querySelector('[data-lr-body]');if(k==='pending')pending(body);else if(k==='terms')terms(body);else if(k==='waived')waived(body);else lines(body);}
 [].forEach.call(host.querySelectorAll('[data-lr-tab]'),function(b){b.onclick=function(){show(b.getAttribute('data-lr-tab'));};});
 show(list.some(function(x){return x[0]===t;})?t:'lines');}
function reload(body){return rpc('lines').then(function(L){state.L=L;lines(body);});}
/* ---------------- lines ---------------- */
function live(l,k){return (l.reliefs||[]).some(function(r){return r.kind===k&&(r.status==='pending'||r.status==='approved');});}
function canDisc(L,l){return !!L.can_request&&!l.block&&!live(l,'discount');}
/* 20261215150000: the waiver has its own block (an offer line takes the doctor waiver, not the exceptional discount) */
function wBlock(l){return Object.prototype.hasOwnProperty.call(l,'waiver_block')?l.waiver_block:l.block;}
function canWaive(L,l){return (!!L.can_request||!!l.is_doctor)&&!wBlock(l)&&!live(l,'waiver')&&!!l.waivable;}
function lineHtml(L,l){var acts=[],why=canWaive(L,l)?'':l.block;
 if(canDisc(L,l))acts.push('<button type="button" class="calm-btn lr-b" data-lr-disc="'+esc(l.order_id)+'">خصم استثنائي</button>');
 if(canWaive(L,l))acts.push('<button type="button" class="calm-btn lr-b" data-lr-waive="'+esc(l.order_id)+'">تنازل الطبيب</button>');
 if(!why&&!acts.length)why=live(l,'discount')&&live(l,'waiver')?'عليها الخصم الاستثنائي وتنازل الطبيب':live(l,'discount')?'عليها خصم استثنائي':live(l,'waiver')?'عليها تنازل الطبيب':!l.waivable?'مفيش أتعاب دكتور على الخدمة دي':'';
 return '<li class="lr-line" data-lr-line="'+esc(l.order_id)+'" data-lr-name="'+esc([l.patient,l.file_no,l.service,l.doctor].join(' '))+'"><div class="lr-l-h"><b>'+esc(l.patient)+'</b><span class="lr-ltr">'+esc(l.file_no||'')+'</span><span class="lr-price">'+money(l.gross)+(+l.discount>0?' — خصم '+num(l.discount)+'٪':'')+'</span></div>'+
  '<p class="lr-meta">'+esc(l.service)+' · '+esc(l.doctor||'')+(l.share&&+l.share.share>0?' · نصيب الدكتور تقريباً '+money(l.share.share):'')+'</p>'+
  ((l.reliefs||[]).length?'<p class="lr-chips">'+l.reliefs.map(chip).join(' ')+'</p>':'')+
  '<div class="lr-acts">'+acts.join('')+(why?'<span class="lr-why">'+esc(why)+'</span>':'')+'</div><div data-lr-form-host></div></li>';}
function lines(body){var L=state.L||{},all=L.lines||[];
 body.innerHTML='<label class="lr-search"><span class="lr-sr">دوّر</span><input type="search" class="calm-input" data-lr-q placeholder="دوّر باسم المريض أو رقم الملف أو الخدمة أو الدكتور" aria-label="دوّر"></label>'+
  (all.length?'<ul class="lr-list" data-lr-lines>'+all.map(function(l){return lineHtml(L,l);}).join('')+'</ul>':'<p class="lr-muted">مفيش خدمات مستنية تحصيل على زيارات مفتوحة دلوقتي.</p>');
 var q=body.querySelector('[data-lr-q]');q.oninput=function(){var v=norm(q.value);[].forEach.call(body.querySelectorAll('[data-lr-line]'),function(li){li.hidden=!!v&&norm(li.getAttribute('data-lr-name')).indexOf(v)<0;});};
 [].forEach.call(body.querySelectorAll('[data-lr-disc],[data-lr-waive]'),function(b){b.onclick=function(){var disc=b.hasAttribute('data-lr-disc'),id=b.getAttribute(disc?'data-lr-disc':'data-lr-waive');
  var l=all.filter(function(x){return x.order_id===id;})[0];form(body,b.closest('[data-lr-line]').querySelector('[data-lr-form-host]'),L,l,disc);};});}
function norm(s){return String(s||'').toLowerCase().replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[ً-ْ]/g,'').replace(/[٠-٩]/g,function(c){return String('٠١٢٣٤٥٦٧٨٩'.indexOf(c));}).trim();}
function form(body,host,L,l,disc){[].forEach.call(body.querySelectorAll('[data-lr-form-host]'),function(h){h.innerHTML='';});
 var cap=+L.cap||30,mx=+((L.limits||{}).manager_max||50),tok=uuid();
 host.innerHTML='<form class="lr-form" data-lr-form="'+(disc?'discount':'waiver')+'" autocomplete="off">'+
  (disc?'<label>نسبة الخصم الاستثنائي ٪<input class="calm-input" name="percent" type="number" min="'+(cap+0.01)+'" max="100" step="0.01" required inputmode="decimal"></label>':
   '<p class="lr-note">الدكتور بيتنازل عن نصيبه في الخدمة دي: المريض ياخد نصيب الدكتور خصم في سطر لوحده، وأتعاب الدكتور على الخدمة = صفر. '+(l.is_doctor?'إنت الدكتور — التنازل بيتطبّق على طول.':'بيتطبّق لما الدكتور يأكده من حسابه (أو السوبر أدمن يسجّل تأكيده).')+'</p>')+
  '<label>السبب<input class="calm-input" name="reason" minlength="5" maxlength="300" required placeholder="'+(disc?'مثلاً: حالة إنسانية — موافقة شفهية من المدير':'مثلاً: قريب الدكتور')+'"></label>'+
  (disc?'<p class="lr-sum" data-lr-sum>فوق '+num(cap)+'٪ لحد 100٪ — لحد '+num(mx)+'٪ بيوافق المدير العام أو المالي أو السوبر أدمن أو المدير المباشر، وفوقها السوبر أدمن بس.</p>':'')+
  '<div class="lr-acts"><button type="submit" class="calm-btn calm-btn-primary" data-lr-send>'+(disc?'ابعت للموافقة':(l.is_doctor?'أكّد تنازلي':'ابعت للدكتور يأكد'))+'</button><button type="button" class="calm-btn" data-lr-back>رجوع</button></div></form>';
 var f=host.querySelector('form'),sum=f.querySelector('[data-lr-sum]');
 if(sum)f.percent.oninput=function(){var p=+f.percent.value;if(!(p>cap&&p<=100)){sum.textContent='اكتب نسبة فوق '+num(cap)+'٪ لحد 100٪';return;}
  sum.textContent='الخصم '+money(Math.round(l.gross*p)/100)+' — المريض يدفع '+money(Math.round(l.gross*(100-p))/100)+' — '+(p>mx?'موافقة السوبر أدمن بس':'موافقة المدير العام أو المالي أو السوبر أدمن أو المدير المباشر');};
 f.querySelector('[data-lr-back]').onclick=function(){host.innerHTML='';};
 f.onsubmit=function(e){e.preventDefault();var btn=f.querySelector('[data-lr-send]');btn.disabled=true;
  var p={order_id:l.order_id,reason:f.reason.value.trim()};if(disc)p.percent=f.percent.value;
  rpc(disc?'discount_request':'waiver_request',p,tok).then(function(r){toast(disc?'الطلب اتبعت — مستني الموافقة':(r&&r.status==='approved'?'التنازل اتطبّق ✓':'الطلب اتبعت — مستني تأكيد الدكتور'));pokeStrip();return reload(body);},function(e2){btn.disabled=false;toast(e2.message,'error');});};
 (disc?f.percent:f.reason).focus();}
/* ---------------- pending ---------------- */
function pending(body){body.innerHTML='<p class="lr-wait">جاري التحميل…</p>';
 rpc('pending').then(function(P){var items=P.items||[],tm=P.terms||[];
  if(!items.length&&!tm.length){body.innerHTML='<p class="lr-muted">مفيش حاجة مستنية قرارك ✓</p>';return;}
  body.innerHTML='<ul class="lr-list">'+items.map(function(it){var acts='';
    if(it.can_decide){var sa=it.kind==='waiver'&&!it.as_doctor;
     acts=(sa?'<input class="calm-input lr-ref" data-lr-ref="'+esc(it.id)+'" placeholder="مرجع تأكيد الدكتور (مكالمة / رسالة)" maxlength="300">':'')+
      '<input class="calm-input lr-ref" data-lr-note="'+esc(it.id)+'" placeholder="ملاحظة / سبب الرفض" maxlength="300">'+
      '<button type="button" class="calm-btn calm-btn-primary" data-lr-ok="'+esc(it.id)+'">'+(it.kind==='discount'?'موافقة':it.as_doctor?'أكّد التنازل':'سجّل تأكيد الدكتور')+'</button>'+
      '<button type="button" class="calm-btn" data-lr-no="'+esc(it.id)+'">رفض</button>';}
    if(it.mine)acts+='<button type="button" class="calm-btn" data-lr-cancel="'+esc(it.id)+'">اسحب الطلب</button>';
    return '<li class="lr-line"><div class="lr-l-h"><b>'+(it.kind==='discount'?'خصم استثنائي':'تنازل الطبيب')+(it.percent!=null?' '+num(it.percent)+'٪':'')+'</b>'+(it.amount!=null?'<span class="lr-price">'+money(it.amount)+'</span>':'')+'</div>'+
     '<p class="lr-meta">'+esc(it.patient)+' <span class="lr-ltr">'+esc(it.file_no||'')+'</span> · '+esc(it.service)+(it.doctor?' · '+esc(it.doctor):'')+(it.for_booking?' · حجز يوم <span class="lr-ltr">'+esc(it.visit_day||'')+'</span> · قبل الخصم '+money(it.price_before)+'، بعده '+money(it.price_after):'')+'</p><p class="lr-meta">السبب: '+esc(it.reason)+' — طلبه '+esc(it.created_by_name||'')+' '+esc(day(it.created_at))+'</p>'+
     (it.kind==='discount'?'<p class="lr-meta">'+(it.band==='owner'?'فوق 50٪ — السوبر أدمن بس':'حتى 50% — المدير العام أو المالي أو السوبر أدمن أو المدير المباشر')+'</p>':'')+'<div class="lr-acts">'+acts+'</div></li>';}).join('')+
   tm.map(function(t){var acts='';if(t.can_decide)acts='<input class="calm-input lr-ref" data-lr-tnote="'+esc(t.id)+'" placeholder="ملاحظة / سبب الرفض" maxlength="300"><button type="button" class="calm-btn calm-btn-primary" data-lr-tok="'+esc(t.id)+'">موافقة</button><button type="button" class="calm-btn" data-lr-tno="'+esc(t.id)+'">رفض</button>';
    if(t.mine)acts+='<button type="button" class="calm-btn" data-lr-tcancel="'+esc(t.id)+'">اسحب الطلب</button>';
    return '<li class="lr-line"><div class="lr-l-h"><b>تنازل دائم في العقد</b></div><p class="lr-meta">'+esc(t.doctor||t.doctor_key||'')+' · الخدمة '+esc(t.service_code)+' · من <span class="lr-ltr">'+esc(t.valid_from)+'</span></p><p class="lr-meta">السبب: '+esc(t.reason)+'</p><div class="lr-acts">'+acts+'</div></li>';}).join('')+'</ul>';
  function val(sel){var x=body.querySelector(sel);return x?x.value.trim():'';}
  function go(b,a,p,msg){b.disabled=true;rpc(a,p).then(function(){toast(msg);pokeStrip();pending(body);},function(e){b.disabled=false;toast(e.message,'error');});}
  [].forEach.call(body.querySelectorAll('[data-lr-ok],[data-lr-no]'),function(b){b.onclick=function(){var ok=b.hasAttribute('data-lr-ok'),id=b.getAttribute(ok?'data-lr-ok':'data-lr-no'),note=val('[data-lr-note="'+id+'"]');
   if(!ok&&note.length<3){toast('اكتب سبب الرفض في الخانة','error');return;}var p={id:id,approve:ok,note:note},ref=body.querySelector('[data-lr-ref="'+id+'"]');
   if(ok&&ref){if(ref.value.trim().length<5){toast('اكتب مرجع تأكيد الدكتور (5 حروف على الأقل)','error');return;}p.confirm_ref=ref.value.trim();}
   go(b,'decide',p,ok?'اتطبّق ✓':'اترفض');};});
  [].forEach.call(body.querySelectorAll('[data-lr-cancel]'),function(b){b.onclick=function(){go(b,'cancel',{id:b.getAttribute('data-lr-cancel')},'الطلب اتسحب');};});
  [].forEach.call(body.querySelectorAll('[data-lr-tok],[data-lr-tno]'),function(b){b.onclick=function(){var ok=b.hasAttribute('data-lr-tok'),id=b.getAttribute(ok?'data-lr-tok':'data-lr-tno'),note=val('[data-lr-tnote="'+id+'"]');
   if(!ok&&note.length<3){toast('اكتب سبب الرفض في الخانة','error');return;}go(b,'term_decide',{id:id,approve:ok,note:note},ok?'التنازل الدائم بقى ساري ✓':'اترفض');};});
  [].forEach.call(body.querySelectorAll('[data-lr-tcancel]'),function(b){b.onclick=function(){go(b,'term_cancel',{id:b.getAttribute('data-lr-tcancel')},'الطلب اتسحب');};});
 },function(e){body.innerHTML='<p class="lr-err" role="alert">'+esc(e.message)+'</p>';});}
/* ---------------- contract terms ---------------- */
function terms(body){body.innerHTML='<p class="lr-wait">جاري التحميل…</p>';
 rpc('terms').then(function(T){var tok=uuid();
  body.innerHTML='<form class="lr-form" data-lr-tform autocomplete="off"><p class="lr-note">الدكتور متنازل عن أتعابه على خدمة معيّنة بشكل دائم لصالح المريض: من يوم الموافقة كل خدمة من دي للدكتور ده المريض بياخد نصيب الدكتور خصم تلقائي (سطر «تنازل الطبيب»)، وأتعاب الدكتور عليها = صفر. الموافقة لحد غير اللي طلب.</p>'+
   '<label>عقد الدكتور<select name="contract_id" required><option value="">اختار العقد</option>'+(T.contracts||[]).map(function(k){return '<option value="'+esc(k.id)+'">'+esc(k.doctor||k.doctor_key)+' — '+esc(k.doctor_key)+' — '+num(k.rate)+'٪'+(k.scope?' ('+esc(k.scope)+')':'')+'</option>';}).join('')+'</select></label>'+
   '<label>الخدمة<select name="service_code" required><option value="">اختار الخدمة</option>'+(T.services||[]).slice().sort(function(a,b){return String(a.name).localeCompare(String(b.name),'ar');}).map(function(s){return '<option value="'+esc(s.code)+'">'+esc(s.name)+' — '+esc(s.code)+'</option>';}).join('')+'</select></label>'+
   '<label>يبدأ من<input class="calm-input" type="date" name="valid_from"></label><label>السبب<input class="calm-input" name="reason" minlength="5" maxlength="300" required placeholder="مثلاً: الدكتور شريك — الجلسات من غير أتعاب"></label>'+
   '<div class="lr-acts"><button type="submit" class="calm-btn calm-btn-primary" data-lr-tsend>ابعت للموافقة</button></div></form>'+
   '<ul class="lr-list">'+(T.terms||[]).map(function(t){return '<li class="lr-line"><div class="lr-l-h"><b>'+esc(t.doctor||t.doctor_key||'')+'</b><span class="lr-chip st-'+esc(t.status)+'">'+esc(ST[t.status]||t.status)+'</span></div><p class="lr-meta">'+esc(t.service||t.service_code)+' · من <span class="lr-ltr">'+esc(t.valid_from)+'</span>'+(t.ended_on?' لحد <span class="lr-ltr">'+esc(t.ended_on)+'</span>':'')+' · '+esc(t.reason)+'</p>'+
    (t.status==='active'&&T.can_decide?'<div class="lr-acts"><input class="calm-input lr-ref" data-lr-enote="'+esc(t.id)+'" placeholder="سبب الإنهاء" maxlength="300"><button type="button" class="calm-btn" data-lr-tend="'+esc(t.id)+'">إنهاء التنازل</button></div>':'')+'</li>';}).join('')+'</ul>';
  var f=body.querySelector('[data-lr-tform]');f.onsubmit=function(e){e.preventDefault();var b=f.querySelector('[data-lr-tsend]');b.disabled=true;
   rpc('term_request',{contract_id:f.contract_id.value,service_code:f.service_code.value,valid_from:f.valid_from.value||null,reason:f.reason.value.trim()},tok).then(function(){toast('الطلب اتبعت — مستني الموافقة');terms(body);},function(e2){b.disabled=false;toast(e2.message,'error');});};
  [].forEach.call(body.querySelectorAll('[data-lr-tend]'),function(b){b.onclick=function(){var id=b.getAttribute('data-lr-tend'),n=body.querySelector('[data-lr-enote="'+id+'"]').value.trim();if(n.length<3){toast('اكتب سبب الإنهاء','error');return;}
   b.disabled=true;rpc('term_end',{id:id,note:n}).then(function(){toast('التنازل الدائم انتهى من النهارده');terms(body);},function(e){b.disabled=false;toast(e.message,'error');});};});
 },function(e){body.innerHTML='<p class="lr-err" role="alert">'+esc(e.message)+'</p>';});}
/* ---------------- statement of waived lines ---------------- */
function waived(body,from,to){body.innerHTML='<form class="lr-form lr-row" data-lr-wform><label>من<input class="calm-input" type="date" name="from" value="'+esc(from||'')+'"></label><label>لحد يوم<input class="calm-input" type="date" name="to" value="'+esc(to||'')+'"></label><div class="lr-acts"><button type="submit" class="calm-btn calm-btn-primary" data-lr-wgo>اعرض</button></div></form><div data-lr-wout><p class="lr-wait">جاري التحميل…</p></div>';
 var f=body.querySelector('[data-lr-wform]');f.onsubmit=function(e){e.preventDefault();waived(body,f.from.value,f.to.value);};
 rpc('waived_lines',{from:from||null,to:to||null}).then(function(W){var rows=W.lines||[],out=body.querySelector('[data-lr-wout]');
  if(!from)f.from.value=W.from;if(!to)f.to.value=W.to;
  out.innerHTML=rows.length?'<div class="lr-tw"><table class="lr-t"><thead><tr><th>التاريخ</th><th>المريض</th><th>الخدمة</th><th>الدكتور</th><th>السعر</th><th>اتنازل عن</th><th>أتعاب الدكتور</th><th>العلامة</th></tr></thead><tbody>'+
   rows.map(function(r){return '<tr><td>'+esc(day(r.at))+'</td><td>'+esc(r.patient)+' <span class="lr-ltr">'+esc(r.file_no||'')+'</span></td><td>'+esc(r.service)+'</td><td>'+esc(r.doctor)+'</td><td>'+money(r.gross)+'</td><td>'+(r.waived!=null?money(r.waived):'—')+'</td><td>'+money(r.doctor_fee)+'</td><td><span class="lr-chip st-approved">'+esc(r.flag)+'</span></td></tr>';}).join('')+'</tbody></table></div>':'<p class="lr-muted">مفيش تنازلات في الفترة دي.</p>';
 },function(e){body.querySelector('[data-lr-wout]').innerHTML='<p class="lr-err" role="alert">'+esc(e.message)+'</p>';});}
/* ---------------- the strip «مستني قرارك» on the reception screen ---------------- */
function count(){if(strip.flight)return strip.flight;if(Date.now()-strip.at<60000)return Promise.resolve(strip.n);
 return strip.flight=rpc('pending').then(function(P){return (P.items||[]).filter(function(i){return i.can_decide;}).length+(P.terms||[]).filter(function(t){return t.can_decide;}).length;},function(){return 0;})
  .then(function(n){strip={at:Date.now(),n:n,flight:null,hidden:strip.hidden};paintStrip();return n;});}
function pokeStrip(){strip.at=0;count();}
function paintStrip(){var anchor=d.querySelector('.fc-section-grid,.fc-section-head'),el=d.querySelector('[data-lr-strip]');
 if(!anchor||!strip.n||strip.hidden){if(el)el.remove();return;}
 var html='<span class="lr-dot" aria-hidden="true"></span><b>'+num(strip.n)+'</b> طلب خصم استثنائي / تنازل طبيب مستني قرارك<button type="button" class="calm-btn calm-btn-primary" data-lr-strip-open>افتح</button><button type="button" class="lr-x" data-lr-strip-x aria-label="إخفاء">✕</button>';
 if(!el){el=d.createElement('div');el.className='lr-strip calm';el.setAttribute('data-lr-strip','');el.setAttribute('dir','rtl');anchor.parentNode.insertBefore(el,anchor);}
 if(el.__h!==html){el.__h=html;el.innerHTML=html;el.querySelector('[data-lr-strip-open]').onclick=function(){open('pending');};el.querySelector('[data-lr-strip-x]').onclick=function(){strip.hidden=true;el.remove();};}}
var obs=null;function watch(){if(obs||!w.MutationObserver)return;obs=new MutationObserver(function(){if(d.querySelector('.fc-section-grid,.fc-section-head')&&wsId()){if(Date.now()-strip.at>60000)count();else paintStrip();}});obs.observe(d.documentElement,{childList:true,subtree:true});}
var css='.lr-backdrop{position:fixed;inset:0;background:rgba(22,33,46,.45);display:grid;place-items:center;z-index:1000;padding:16px}'+
 '.lr{background:var(--calm-surface,#fff);border-radius:20px;width:min(860px,100%);max-height:92vh;overflow:auto;padding:16px;display:grid;gap:12px;box-shadow:var(--calm-shadow);color:var(--calm-ink,#16212E);box-sizing:border-box}'+
 '.lr-h{display:flex;justify-content:space-between;align-items:flex-start;gap:8px}.lr-h h3{margin:0;font-size:20px;color:var(--calm-blue,#0F369D)}.lr-sub{margin:4px 0 0;font-size:13px;color:var(--calm-ink-2,#4A5261)}'+
 '.lr-x{border:1px solid var(--calm-line,#E9ECF1);background:#fff;border-radius:12px;min-width:40px;min-height:40px;font-size:16px;cursor:pointer;color:var(--calm-ink,#16212E)}'+
 '.lr-tabs{display:flex;gap:8px;flex-wrap:wrap}.lr-tabs button{border:1px solid var(--calm-line,#E9ECF1);background:#fff;border-radius:999px;padding:6px 14px;font:inherit;font-size:13px;cursor:pointer}.lr-tabs button[aria-selected=true]{background:var(--calm-blue,#0F369D);border-color:var(--calm-blue,#0F369D);color:#fff}'+
 '.lr-body{display:grid;gap:10px;min-width:0}.lr-search{display:block}.lr-sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0)}.lr .calm-input,.lr select{font:inherit;font-size:14px;padding:9px 10px;border:1px solid var(--calm-line,#E9ECF1);border-radius:12px;min-width:0;width:100%;box-sizing:border-box;background:#fff}'+
 '.lr-list{list-style:none;margin:0;padding:0;display:grid;gap:8px}.lr-line{background:var(--calm-sunk,#F6F7F9);border-radius:14px;padding:10px 12px;display:grid;gap:6px;min-width:0}.lr-line[hidden]{display:none}'+
 '.lr-l-h{display:flex;gap:8px;align-items:center;flex-wrap:wrap}.lr-price{margin-inline-start:auto;font-size:13px;color:var(--calm-ink-2,#4A5261)}.lr-meta,.lr-chips{margin:0;font-size:13px;color:var(--calm-ink-2,#4A5261);line-height:1.7;overflow-wrap:anywhere}.lr-ltr{direction:ltr;unicode-bidi:isolate;font-size:12px;color:var(--calm-ink-3,#8A919C)}'+
 '.lr-acts{display:flex;gap:8px;flex-wrap:wrap;align-items:center}.lr-acts .lr-ref{flex:1 1 180px;width:auto}.lr-why{font-size:12px;color:var(--calm-ink-3,#8A919C)}'+
 '.lr .calm-btn{font:inherit;font-size:13px;border-radius:12px;padding:8px 14px;border:1px solid var(--calm-line,#E9ECF1);background:#fff;color:var(--calm-ink,#16212E);cursor:pointer;min-height:40px}.lr .calm-btn-primary{background:var(--calm-blue,#0F369D);border-color:var(--calm-blue,#0F369D);color:#fff}.lr .lr-b{background:var(--calm-blue-tint,#EEF2FB);border-color:var(--calm-blue-soft,#D9E2F6);color:var(--calm-blue,#0F369D)}'+
 '.lr-chip{display:inline-block;font-size:12px;padding:2px 10px;border-radius:999px;background:var(--calm-orange-tint,#FEF1EB);color:var(--calm-orange-ink,#B8410F)}.lr-chip.st-approved,.lr-chip.st-active{background:var(--calm-green-tint,#E6F7F8);color:var(--calm-ink,#16212E)}.lr-chip.st-rejected,.lr-chip.st-cancelled,.lr-chip.st-ended{background:#fff;color:var(--calm-ink-3,#8A919C);border:1px solid var(--calm-line,#E9ECF1)}'+
 '.lr-form{display:grid;gap:10px;background:#fff;border-radius:14px;padding:10px;min-width:0}.lr-form label{display:grid;gap:4px;font-size:13px}.lr-row{grid-template-columns:repeat(3,minmax(0,1fr));align-items:end}@media (max-width:560px){.lr-row{grid-template-columns:1fr 1fr}}'+
 '.lr-sum,.lr-note{margin:0;padding:10px 12px;border-radius:12px;background:var(--calm-blue-tint,#EEF2FB);font-size:13px;line-height:1.8}.lr-err{margin:0;color:var(--calm-red,#D0402A);font-size:13px}.lr-muted,.lr-wait{margin:0;color:var(--calm-ink-3,#8A919C);font-size:13px}'+
 '.lr-tw{overflow-x:auto;max-width:100%}.lr-t{width:100%;border-collapse:collapse;font-size:13px;min-width:640px}.lr-t th,.lr-t td{padding:8px;border-bottom:1px solid var(--calm-line,#E9ECF1);text-align:start;white-space:nowrap}.lr-t th{color:var(--calm-ink-2,#4A5261);font-weight:600}'+
 '.lr-strip{display:flex;align-items:center;gap:10px;flex-wrap:wrap;background:var(--calm-orange-tint,#FEF1EB);border-radius:14px;padding:8px 12px;margin:0 0 10px;font-size:13px}.lr-strip .calm-btn{font:inherit;font-size:13px;border-radius:12px;padding:6px 14px;border:0;background:var(--calm-blue,#0F369D);color:#fff;cursor:pointer;margin-inline-start:auto}.lr-dot{width:10px;height:10px;border-radius:50%;background:var(--calm-orange,#F15A22)}'+
 '@media (max-width:560px){.lr-backdrop{place-items:end center;padding:0}.lr{border-radius:20px 20px 0 0;max-height:94vh}}@media (prefers-reduced-motion:reduce){.lr *{transition:none!important}}';
(function(){if(d.getElementById('lr-css'))return;var s=d.createElement('style');s.id='lr-css';s.textContent=css;d.head.appendChild(s);})();
watch();
w.SSMPDLineRelief={open:open,close:close,pending:count,refresh:pokeStrip};
})(window,document);
