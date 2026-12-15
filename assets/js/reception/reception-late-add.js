/* «ضيف الخدمة اللي اتنست» (owner «أضيف خدمة اتاخدت واتنست تضاف على المريض» 2026-12-15; mig 20261215540000).
   The accountant files «خدمة اتاخدت ونُسيت» from «بلاغات الغلطات» → the financial manager approves (the owner when the visit is
   older than 30 days). Nothing is posted by the approval. Here the reception sees the approved ones and presses «افتح الزيارة وضيفها»
   → the visit re-opens and the service is added + executed from the patient's card the normal way (real price / discount / doctor fee /
   supplies); the request is «اتنفّذ» by itself when that service is executed.
   RPC clinic_reception_late_add (list / reopen). Entry: «إجراءات سريعة» → «ضيف الخدمة اللي اتنست». ✕ / Esc close (rule 10). */
(function(w,d){'use strict';
if(w.SSMPDLateAdd)return;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function norm(v){var f=w.SSMPDSelectSearch&&w.SSMPDSelectSearch.norm;return f?f(v):String(v||'').toLowerCase();}
function ws(){var R=w.SSMPDReception,T=w.SSMPDTodayOps,c=T&&T.context?T.context():null;return (R&&R.workspace&&R.workspace())||(c&&c.workspace)||null;}
function rpc(a,p){var c=w.SSMPDDb&&w.SSMPDDb.client,id=ws();if(!c)return Promise.reject(new Error('تعذر الاتصال'));if(!id)return Promise.reject(new Error('افتح «الاستقبال» الأول'));
 return Promise.resolve(c.rpc('clinic_reception_late_add',{p_workspace:id,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return r?r.data:null;});}
var ST={pending:'مستني اعتماد المدير المالي',rejected:'اترفض',approved:'اتعتمد — افتح الزيارة وضيفها',reopened:'الزيارة مفتوحة — ضيف الخدمة ونفّذها',done:'اتنفّذ ✓'};
var CSS='.lad-b{position:fixed;inset:0;background:rgba(22,33,46,.45);display:grid;place-items:center;z-index:9999;padding:12px}'+
 '.lad{background:#fff;border-radius:18px;width:min(720px,100%);max-height:92vh;overflow:auto;padding:16px;display:grid;gap:12px;box-sizing:border-box}'+
 '.lad-h{display:flex;justify-content:space-between;align-items:center;gap:8px}.lad-h h3{margin:0;font-size:18px}.lad-x{min-width:40px;min-height:40px;border-radius:10px;border:1px solid #D5DEEE;background:#fff;font-size:16px;cursor:pointer}'+
 '.lad-btn{min-height:40px;padding:6px 14px;border-radius:10px;border:1px solid #0F369D;background:#0F369D;color:#fff;font:inherit;cursor:pointer}.lad-btn:disabled{opacity:.5;cursor:default}'+
 '.lad-q{width:100%;min-height:40px;border-radius:10px;border:1px solid #D5DEEE;padding:6px 12px;font:inherit;box-sizing:border-box}'+
 '.lad-m{color:#5b6577;font-size:13px;line-height:1.8;margin:0}.lad-note{background:#FFF8E6;border-radius:12px;padding:10px 12px;font-size:13px;line-height:1.8;margin:0}'+
 '.lad-c{border:1px solid #DCE4F5;border-radius:14px;padding:12px;display:grid;gap:6px;min-width:0}.lad-c b{overflow-wrap:anywhere}.lad-tag{font-size:12px;padding:2px 10px;border-radius:999px;background:#EEF2FC;color:#0F369D;justify-self:start}';
function close(){var b=d.querySelector('[data-lad]');if(b)b.remove();d.removeEventListener('keydown',onKey);}
function onKey(e){if(e.key==='Escape')close();}
function open(){close();if(!d.getElementById('lad-css')){var s=d.createElement('style');s.id='lad-css';s.textContent=CSS;d.head.appendChild(s);}
 var v={list:null,q:''};
 var box=d.createElement('div');box.className='lad-b';box.setAttribute('data-lad','');
 box.innerHTML='<section class="lad" role="dialog" aria-modal="true" aria-labelledby="lad-t"><header class="lad-h"><h3 id="lad-t">ضيف الخدمة اللي اتنست</h3><button type="button" class="lad-x" data-lad-close aria-label="إغلاق">✕</button></header>'+
  '<p class="lad-note">دي خدمات المريض <b>عملها فعلاً واتنست</b> على زيارة خلصت — الحسابات طلبتها والمدير المالي اعتمدها. دوس «افتح الزيارة وضيفها»، وبعدين من كارت المريض «+ إضافة خدمة» ونفّذها عادي — السعر والخصم وأتعاب الدكتور بتتحسب وقت التنفيذ. الطلب بيخلص لوحده أول ما الخدمة تتنفّذ.</p>'+
  '<input type="search" class="lad-q" data-lad-q placeholder="دوّر باسم المريض أو رقم الملف أو الخدمة" aria-label="دوّر في الخدمات المنسية"><div data-lad-body></div></section>';
 d.body.appendChild(box);box.querySelector('[data-lad-close]').onclick=close;box.addEventListener('click',function(e){if(e.target===box)close();});d.addEventListener('keydown',onKey);
 var body=box.querySelector('[data-lad-body]'),q=box.querySelector('[data-lad-q]');
 function paint(){if(v.list==null){body.innerHTML='<p class="lad-m">جاري التحميل…</p>';return;}
  var k=norm(v.q),L=v.list.filter(function(x){return !k||norm([x.patient,x.file_no,x.service,x.provider].join(' ')).indexOf(k)>=0;});
  if(!L.length){body.innerHTML='<p class="lad-m">'+(v.list.length?'مفيش نتيجة.':'مفيش خدمات منسية مستنية.')+'</p>';return;}
  body.innerHTML=L.map(function(x){var go=x.status==='approved'||x.status==='reopened';
   return '<article class="lad-c" data-lad-item="'+esc(x.id)+'"><span class="lad-tag">'+esc(ST[x.status]||x.status)+'</span>'+
    '<b>'+esc(x.patient||'')+(x.file_no?' — '+esc(x.file_no):'')+' · '+esc(x.service||'')+(x.qty>1?' × '+esc(x.qty):'')+'</b>'+
    '<p class="lad-m">'+(x.provider?'الطبيب: '+esc(x.provider)+' · ':'')+esc(x.reason||'')+(x.review_note&&x.status==='rejected'?'<br>سبب الرفض: '+esc(x.review_note):'')+'</p>'+
    (go?'<div><button type="button" class="lad-btn" data-lad-go="'+esc(x.id)+'">'+(x.status==='reopened'?'الزيارة مفتوحة — افتحها تاني':'افتح الزيارة وضيفها')+'</button></div>':'')+'</article>';}).join('');}
 function load(){return rpc('list').then(function(r){v.list=r||[];paint();},function(e){v.list=[];paint();toast(e.message,'error');});}
 q.addEventListener('input',function(){v.q=q.value;paint();});
 body.addEventListener('click',function(e){var b=e.target.closest('[data-lad-go]');if(!b)return;var id=b.getAttribute('data-lad-go'),x=(v.list||[]).filter(function(y){return y.id===id;})[0]||{};b.disabled=true;
  rpc('reopen',{id:id}).then(function(r){toast('الزيارة اتفتحت — من كارت المريض دوس «+ إضافة خدمة» واختار «'+(x.service||'الخدمة')+'»'+(x.qty>1?' × '+x.qty:'')+(x.provider?' مع '+x.provider:'')+' ونفّذها. الطلب بيخلص بعد التنفيذ.');
   if(w.SSMPDReception&&w.SSMPDReception.refresh)try{w.SSMPDReception.refresh();}catch(_){}return load().then(function(){return r;});},function(e2){b.disabled=false;toast(e2.message,'error');});});
 paint();load();return true;}
w.SSMPDLateAdd={open:open};
})(window,document);
