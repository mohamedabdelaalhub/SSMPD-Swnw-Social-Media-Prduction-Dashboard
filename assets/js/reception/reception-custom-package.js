/* «طلب باكج مخصوص» (owner 2026-12-13 «ابني طلب باكج الدكتور»; mig 20261213990000). One window, two tabs:
   * «طلب جديد» (reception with «book», or the doctor): patient · doctor who proposed it · ONE cosmetic / derma / laser service · visits ·
     price per visit (50..100% of the catalog price, shown live) · validity · note → clinic_reception_custom_package('request').
   * «الطلبات»: pending + last 60 days. A manager (super admin / GM / FM, never the requester) «وافق» / «ارفض» (reason); the requester
     «اسحب الطلب». Approved = a private package for that patient, sold from «تعاقد باكج» as usual (the server refuses other patients).
   Entry: «إجراءات سريعة» → «باكج مخصوص لمريض» (reception-drawer.js) or SSMPDCustomPackage.open(). ✕ / Esc close. */
(function(w,d){'use strict';
var DEPT=/(تجميل|جلد|ليزر|بشرة|cosmetic|derma|laser)/i;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return w.SSMPDMoney?w.SSMPDMoney.format(n,{unit:'ج.م',locale:'ar-EG-u-nu-latn'}):String(n);}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function uuid(){return w.crypto&&w.crypto.randomUUID?w.crypto.randomUUID():'10000000-1000-4000-8000-'+String(Date.now()).slice(-12).padStart(12,'0');}
function ctx(){var T=w.SSMPDTodayOps;return T&&T.context?T.context():null;}
function wsId(c){c=c||ctx();return c&&(c.workspace||(c.data&&c.data.workspace&&c.data.workspace.id))||null;}
function rpc(a,p){var c=w.SSMPDDb&&w.SSMPDDb.client,ws=wsId();if(!c)return Promise.reject(new Error('تعذر الاتصال'));if(!ws)return Promise.reject(new Error('افتح «تشغيل اليوم» الأول'));
 return Promise.resolve(c.rpc('clinic_reception_custom_package',{p_workspace:ws,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return r?r.data:null;});}
function close(){var b=d.querySelector('[data-cpk]');if(b)b.remove();d.removeEventListener('keydown',onKey);}
function onKey(e){if(e.key==='Escape')close();}
var ST={pending:'مستني موافقة',approved:'اتوافق — يتباع من «تعاقد باكج»',rejected:'اترفض',withdrawn:'اتسحب'};
function open(tab){close();var c=ctx(),data=(c&&c.data)||{};if(window.SSMPDReceptionNeed&&window.SSMPDReceptionNeed.gate(c,function(){open(tab);}))return;
 var box=d.createElement('div');box.className='cpk-backdrop';box.setAttribute('data-cpk','');
 box.innerHTML='<section class="cpk" role="dialog" aria-modal="true" aria-labelledby="cpk-t"><header class="cpk-h"><h3 id="cpk-t">باكج مخصوص لمريض</h3><button type="button" class="cpk-x" data-cpk-close aria-label="إغلاق">✕</button></header>'+
  '<div class="cpk-tabs" role="tablist"><button type="button" role="tab" data-cpk-tab="new">طلب جديد</button><button type="button" role="tab" data-cpk-tab="list">الطلبات</button></div><div data-cpk-body></div></section>';
 d.body.appendChild(box);box.querySelector('[data-cpk-close]').onclick=close;box.addEventListener('click',function(e){if(e.target===box)close();});d.addEventListener('keydown',onKey);
 function show(t){[].forEach.call(box.querySelectorAll('[data-cpk-tab]'),function(b){b.setAttribute('aria-selected',b.getAttribute('data-cpk-tab')===t?'true':'false');});
  var body=box.querySelector('[data-cpk-body]');if(t==='new')newForm(body,data,function(){show('list');});else list(body);}
 [].forEach.call(box.querySelectorAll('[data-cpk-tab]'),function(b){b.onclick=function(){show(b.getAttribute('data-cpk-tab'));};});
 show(tab||'new');return true;}
function newForm(body,data,done){
 var svcs=(data.services||[]).filter(function(s){return s.active!==false&&+s.price>0&&!s.placeholder&&DEPT.test(s.department||'');});
 body.innerHTML='<form class="cpk-form" data-cpk-form autocomplete="off">'+
  '<label>المريض<select name="patient_id" required><option value="">اختار المريض</option>'+(data.patients||[]).map(function(p){return '<option value="'+esc(p.id)+'">'+esc(p.name)+' — '+esc(p.file_no||'')+'</option>';}).join('')+'</select></label>'+
  '<label>الطبيب اللي اقترح الباكج<select name="provider_id" required><option value="">اختار الطبيب</option>'+(data.providers||[]).map(function(p){return '<option value="'+esc(p.id)+'">'+esc(p.name)+'</option>';}).join('')+'</select></label>'+
  '<label>الخدمة (تجميل / جلدية / ليزر)<select name="service_id" required data-searchable><option value="">اختار الخدمة</option>'+svcs.map(function(s){return '<option value="'+esc(s.id)+'" data-price="'+(+s.price)+'">'+esc(s.name)+' — '+esc(s.department||'')+'</option>';}).join('')+'</select></label>'+
  '<div class="cpk-row"><label>عدد الزيارات<input name="visits" type="number" min="1" max="50" step="1" required value="6"></label><label>سعر الزيارة (ج.م)<input name="price_per_visit" type="number" min="1" step="0.01" required></label><label>المدة بالأيام<input name="validity_days" type="number" min="7" max="730" step="1" value="120" required></label></div>'+
  '<div class="cpk-row"><label>دفعة مقدّمة (٪ من الإجمالي — اختياري)<input name="first_percent" type="number" min="1" max="100" step="1" placeholder="مثلاً 100"></label><label>خصم لو دفع مقدّم (٪ — اختياري)<input name="upfront_discount" type="number" min="0" max="20" step="0.5" value="0"></label></div>'+
  '<p class="cpk-sum" data-cpk-sum>اختار الخدمة علشان يظهر السعر المسموح.</p>'+
  '<label>ملاحظة (تعليمات الطبيب)<input name="note" maxlength="500" placeholder="مثلاً: د. … قال 6 جلسات كل أسبوعين"></label>'+
  '<p class="cpk-err" data-cpk-err role="alert" hidden></p><div class="cpk-acts"><button type="submit" class="btn btn-primary">ابعت الطلب للإدارة</button><button type="button" class="btn" data-cpk-cancel>إلغاء</button></div></form>';
 var f=body.querySelector('form'),sum=f.querySelector('[data-cpk-sum]'),err=f.querySelector('[data-cpk-err]'),token=uuid();
 f.querySelector('[data-cpk-cancel]').onclick=close;
 function list(){var o=f.elements.service_id.selectedOptions[0];return o?+o.getAttribute('data-price')||0:0;}
 var quoted={key:'',total:null},qt=0;
 function askTotal(key,ppv,n,ud){clearTimeout(qt);qt=setTimeout(function(){rpc('quote',{price_per_visit:ppv,visits:n,upfront_discount:ud}).then(function(r){quoted={key:key,total:r&&r.total!=null?+r.total:null};if(f.isConnected&&quoted.total!=null)sync();},function(){/* the next change asks again; the saved request is priced by the server anyway */});},250);}
 function sync(){var lp=list(),ppv=+f.elements.price_per_visit.value||0,n=+f.elements.visits.value||0;if(!lp){sum.textContent='اختار الخدمة علشان يظهر السعر المسموح.';return;}
  f.elements.price_per_visit.min=String(Math.round(lp*50)/100);f.elements.price_per_visit.max=String(lp);if(!f.elements.price_per_visit.value)f.elements.price_per_visit.value=String(lp);ppv=+f.elements.price_per_visit.value||0;
  var off=lp?Math.round(1000-1000*ppv/lp)/10:0,ud=+f.elements.upfront_discount.value||0,fp=+f.elements.first_percent.value||0,key=[ppv,n,ud].join('|');
  if(ppv>0&&n>0&&key!==quoted.key)askTotal(key,ppv,n,ud);var tot=quoted.key===key?quoted.total:null;   // the total is the server's (custom_package_total)
  sum.innerHTML='سعر الخدمة '+money(lp)+' · المسموح للزيارة من '+money(Math.round(lp*50)/100)+' لحد '+money(lp)+'<br><b data-cpk-total>الإجمالي '+(tot==null?'…':money(tot))+'</b> · خصم الزيارة '+off+'٪'+(ud>0?' · خصم الدفع المقدّم '+ud+'٪ (بشرط دفعة مقدّمة '+(fp||'—')+'٪)':'')+(fp&&!ud?' · دفعة مقدّمة '+fp+'٪':'');}
 f.addEventListener('input',sync);f.addEventListener('change',sync);
 f.onsubmit=function(e){e.preventDefault();err.hidden=true;var v={};new FormData(f).forEach(function(x,k){v[k]=x;});
  var b=f.querySelector('[type=submit]');b.disabled=true;
  ((+v.upfront_discount||0)>0&&!(+v.first_percent)?Promise.reject(new Error('خصم الدفع المقدّم لازم معاه نسبة الدفعة المقدّمة')):rpc('request',{patient_id:v.patient_id,provider_id:v.provider_id,service_id:v.service_id,visits:+v.visits,price_per_visit:+v.price_per_visit,validity_days:+v.validity_days,first_percent:+v.first_percent||null,upfront_discount:+v.upfront_discount||0,note:v.note||'',token:token}))
   .then(function(){toast('الطلب اتبعت للإدارة — مستني الموافقة');done();},function(x){b.disabled=false;err.textContent=x.message;err.hidden=false;});};}
function list(body){body.innerHTML='<p class="cpk-note">بنجيب الطلبات…</p>';
 rpc('list').then(function(r){var it=(r&&r.items)||[];
  body.innerHTML=it.length?'<div class="cpk-list">'+it.map(function(x){
   var act=x.status!=='pending'?'':(r.can_review&&!x.mine?'<button type="button" class="btn btn-primary" data-cpk-ok="'+esc(x.id)+'">وافق</button> <button type="button" class="btn" data-cpk-no="'+esc(x.id)+'">ارفض</button>':
    (x.mine?'<button type="button" class="btn" data-cpk-wd="'+esc(x.id)+'">اسحب الطلب</button>':'<small>الموافقة للإدارة</small>'));
   return '<article class="cpk-it st-'+esc(x.status)+'"><div class="cpk-it-h"><b>'+esc(x.patient)+'</b> <bdi dir="ltr">'+esc(x.file_no||'')+'</bdi><span class="cpk-st">'+esc(ST[x.status]||x.status)+'</span></div>'+
    '<p>'+esc(x.service)+' · '+esc(x.visits)+' زيارة × '+money(x.price_per_visit)+' = <b>'+money(x.total)+'</b> <small>(سعر الخدمة '+money(x.list_price)+' · خصم '+esc(x.off_percent)+'٪'+(+x.upfront_discount>0?' · خصم دفع مقدّم '+esc(x.upfront_discount)+'٪ بشرط '+esc(x.first_percent)+'٪ مقدّم':(x.first_percent?' · دفعة مقدّمة '+esc(x.first_percent)+'٪':''))+' · '+esc(x.validity_days)+' يوم)</small></p>'+
    '<p class="cpk-meta">اقترحه '+esc(x.doctor)+' · طلبه '+esc(x.requested_by||'')+(x.note?' · '+esc(x.note):'')+(x.review_note?' · رد الإدارة: '+esc(x.review_note):'')+'</p><div class="cpk-acts">'+act+'</div></article>';}).join('')+'</div>':'<p class="cpk-note">مفيش طلبات.</p>';
  [].forEach.call(body.querySelectorAll('[data-cpk-ok],[data-cpk-no],[data-cpk-wd]'),function(b){b.onclick=function(){var ok=b.hasAttribute('data-cpk-ok'),wd=b.hasAttribute('data-cpk-wd'),id=b.getAttribute(ok?'data-cpk-ok':wd?'data-cpk-wd':'data-cpk-no'),note='';
    if(!ok&&!wd){note=w.prompt('سبب الرفض؟')||'';if(note.trim().length<3){toast('اكتب سبب الرفض','error');return;}}
    b.disabled=true;rpc(wd?'withdraw':'review',wd?{id:id}:{id:id,approve:ok,note:note}).then(function(){toast(ok?'اتوافق — الباكج بقى متاح للمريض في «تعاقد باكج»':wd?'الطلب اتسحب':'الطلب اترفض');list(body);},function(e){b.disabled=false;toast(e.message,'error');});};});
 },function(e){body.innerHTML='<p class="cpk-err" role="alert">'+esc(e.message)+'</p>';});}
var css='.cpk-backdrop{position:fixed;inset:0;background:rgba(22,33,46,.45);display:grid;place-items:center;z-index:1000;padding:16px}.cpk{background:#fff;border-radius:18px;width:min(720px,100%);max-height:92vh;overflow:auto;padding:16px;display:grid;gap:12px}'+
 '.cpk-h{display:flex;justify-content:space-between;align-items:center;gap:8px}.cpk-h h3{margin:0;font-size:18px;color:#0F369D}.cpk-x{border:1px solid #CBD5EA;background:#fff;border-radius:10px;min-width:40px;min-height:40px;font-size:16px;cursor:pointer}'+
 '.cpk-tabs{display:flex;gap:8px;flex-wrap:wrap}.cpk-tabs button{border:1.5px solid #CBD5EA;background:#fff;border-radius:999px;padding:6px 14px;font:inherit;cursor:pointer}.cpk-tabs button[aria-selected=true]{background:#0F369D;border-color:#0F369D;color:#fff}'+
 '.cpk-form{display:grid;gap:10px}.cpk-form label{display:grid;gap:4px;font-size:13px}.cpk-form select,.cpk-form input{font:inherit;padding:9px 10px;border:1px solid #CBD5EA;border-radius:10px;min-width:0;width:100%}'+
 '.cpk-row{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px}@media (max-width:520px){.cpk-row{grid-template-columns:1fr 1fr}}'+
 '.cpk-sum{margin:0;padding:10px 12px;border-radius:12px;background:#F4F7FC;font-size:13px;line-height:1.8}.cpk-err{margin:0;color:#D0402A;font-size:13px}.cpk-note{margin:0;color:#5b6577}'+
 '.cpk-acts{display:flex;gap:8px;flex-wrap:wrap}.cpk-list{display:grid;gap:8px}.cpk-it{border:1px solid #DCE4F5;border-radius:14px;padding:10px 12px;display:grid;gap:6px}.cpk-it p{margin:0;font-size:13px;line-height:1.8}'+
 '.cpk-it-h{display:flex;gap:8px;align-items:center;flex-wrap:wrap}.cpk-st{margin-inline-start:auto;font-size:12px;padding:2px 10px;border-radius:999px;background:#EEF2FC;color:#0F369D}.st-approved .cpk-st{background:#E6F7F8;color:#007C85}.st-rejected .cpk-st{background:#FDECEA;color:#D0402A}.cpk-meta{color:#5b6577}';
(function(){if(d.getElementById('cpk-css'))return;var s=d.createElement('style');s.id='cpk-css';s.textContent=css;d.head.appendChild(s);})();
w.SSMPDCustomPackage={open:open,close:close};
})(window,document);
