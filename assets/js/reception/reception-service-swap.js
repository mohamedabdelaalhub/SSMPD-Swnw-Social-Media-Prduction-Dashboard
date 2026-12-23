/* «تبديل خدمة بعد التنفيذ» (item 3 part 2, option A — owner «نفذ الباقي بالترتيب» 2026-12-14; mig 20261214140000).
   Tab «طلب تبديل»: pick a patient of today (search by name / file / phone), the executed service, the NEW service (search, any price,
   optional doctor) and the reason → ONE request. It passes «اعتماد التشغيل» then the accounts; on approval the old service is cancelled
   through the existing «إلغاء خدمة اتدخلت بالغلط» (what the patient paid becomes his credit).
   Tab «طلباتي»: each swap's state; an approved one shows «نفّذ الخدمة الجديدة» → the visit re-opens and the reception adds + executes the
   new service the normal way (its real price / doctor / supplies), the credit is used at collection. THE SWAP IS DONE ONLY THEN.
   RPC clinic_reception_service_swap (orders / request / list / reopen). Entry: «إجراءات سريعة» → «تبديل خدمة بعد التنفيذ». ✕ / Esc close. */
(function(w,d){'use strict';
if(w.SSMPDServiceSwap)return;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return w.SSMPDMoney?w.SSMPDMoney.format(n,{unit:'ج.م'}):String(n)+' ج.م';}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function norm(v){var f=w.SSMPDSelectSearch&&w.SSMPDSelectSearch.norm;return f?f(v):String(v||'').toLowerCase();}
function uuid(){return w.crypto&&w.crypto.randomUUID?w.crypto.randomUUID():'20000000-2000-4000-8000-'+String(Date.now()).slice(-12).padStart(12,'0');}
function rctx(){try{return w.SSMPDReception&&w.SSMPDReception.ctx?w.SSMPDReception.ctx():null;}catch(e){return null;}}
function ws(){var R=w.SSMPDReception,T=w.SSMPDTodayOps,c=T&&T.context?T.context():null;return (R&&R.workspace&&R.workspace())||(c&&c.workspace)||null;}
function rpc(a,p){var c=w.SSMPDDb&&w.SSMPDDb.client,id=ws();if(!c)return Promise.reject(new Error('تعذر الاتصال'));if(!id)return Promise.reject(new Error('افتح «الاستقبال» الأول'));
 return Promise.resolve(c.rpc('clinic_reception_service_swap',{p_workspace:id,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return r?r.data:null;});}
function visits(){var T=w.SSMPDTodayOps;var list=T&&T.appointments?T.appointments():[];return list.filter(function(a){return a.visit_id&&a.queue_status==='completed';});}
function services(){var c=rctx(),c2=w.SSMPDTodayOps&&w.SSMPDTodayOps.context?w.SSMPDTodayOps.context():null,dt=(c&&c.data)||(c2&&c2.data)||{};return (dt.services||[]).filter(function(s){return s.active!==false;});}
function providers(){var c=rctx(),c2=w.SSMPDTodayOps&&w.SSMPDTodayOps.context?w.SSMPDTodayOps.context():null,dt=(c&&c.data)||(c2&&c2.data)||{};return dt.providers||[];}
var ST={pending:'مستني الاعتماد',rejected:'اترفض',voided:'اتعتمد — نفّذ الخدمة الجديدة',reopened:'الزيارة مفتوحة — نفّذ الخدمة الجديدة',done:'اتنفّذ — التبديل خلص'};
var CSS='.ssw-b{position:fixed;inset:0;background:rgba(22,33,46,.45);display:grid;place-items:center;z-index:9999;padding:12px}'+
 '.ssw{background:#fff;border-radius:18px;width:min(760px,100%);max-height:92vh;overflow:auto;padding:16px;display:grid;gap:12px;box-sizing:border-box}'+
 '.ssw-h{display:flex;justify-content:space-between;align-items:center;gap:8px}.ssw-h h3{margin:0;font-size:18px}.ssw-x{min-width:40px;min-height:40px;border-radius:10px;border:1px solid #D5DEEE;background:#fff;font-size:16px;cursor:pointer}'+
 '.ssw-tabs{display:flex;gap:6px;flex-wrap:wrap}.ssw-tabs button,.ssw-btn{min-height:40px;padding:6px 14px;border-radius:10px;border:1px solid #D5DEEE;background:#fff;color:#16212E;font:inherit;cursor:pointer}'+
 '.ssw-tabs button[aria-selected=true],.ssw-btn.pri{background:#0F369D;border-color:#0F369D;color:#fff}.ssw-btn:disabled{opacity:.5;cursor:default}'+
 '.ssw label{display:grid;gap:4px;font-size:13px;font-weight:600}.ssw-in,.ssw select{width:100%;min-height:40px;border-radius:10px;border:1px solid #D5DEEE;padding:6px 12px;font:inherit;box-sizing:border-box;background:#fff}'+
 '.ssw-m{color:#5b6577;font-size:13px;line-height:1.8;margin:0}.ssw-note{background:#FFF8E6;border-radius:12px;padding:10px 12px;font-size:13px;line-height:1.8;margin:0}'+
 '.ssw-c{border:1px solid #DCE4F5;border-radius:14px;padding:12px;display:grid;gap:6px;min-width:0}.ssw-c b{overflow-wrap:anywhere}.ssw-tag{font-size:12px;padding:2px 10px;border-radius:999px;background:#EEF2FC;color:#0F369D;justify-self:start}';
function close(){var b=d.querySelector('[data-ssw]');if(b)b.remove();d.removeEventListener('keydown',onKey);}
function onKey(e){if(e.key==='Escape')close();}
function open(tab){close();if(window.SSMPDReceptionNeed&&window.SSMPDReceptionNeed.gate(rctx(),function(){open(tab);}))return;if(!d.getElementById('ssw-css')){var s=d.createElement('style');s.id='ssw-css';s.textContent=CSS;d.head.appendChild(s);}
 var v={tab:tab||'new',visit:'',orders:null,order:'',service:'',provider:'',reason:'',list:null,busy:false,tok:uuid()};
 var box=d.createElement('div');box.className='ssw-b';box.setAttribute('data-ssw','');
 box.innerHTML='<section class="ssw" role="dialog" aria-modal="true" aria-labelledby="ssw-t"><header class="ssw-h"><h3 id="ssw-t">تبديل خدمة بعد التنفيذ</h3><button type="button" class="ssw-x" data-ssw-close aria-label="إغلاق">✕</button></header><div data-ssw-body></div></section>';
 d.body.appendChild(box);box.querySelector('[data-ssw-close]').onclick=close;box.addEventListener('click',function(e){if(e.target===box)close();});d.addEventListener('keydown',onKey);
 var body=box.querySelector('[data-ssw-body]');
 function newHtml(){var V=visits(),S=services(),P=providers(),o=(v.orders||[]).filter(function(x){return x.order_id===v.order;})[0];
  var h='<p class="ssw-note"><b>ده للزيارة اللي خلصت بس (بعد «انهاء»).</b> التبديل بيعدّي على «اعتماد التشغيل» والحسابات. بعد الاعتماد الخدمة القديمة بتتلغي واللي المريض دفعه بيبقى رصيد ليه، ورصيده بيتخصم لوحده أول ما الخدمة الجديدة تتنفّذ، و<b>التبديل بيخلص لما تنفّذ الخدمة الجديدة</b> من «طلباتي» ← «نفّذ الخدمة الجديدة».</p>';
  h+='<label>المريض (زيارة خلصت النهارده)<select data-ssw-f="visit"><option value="">اختار المريض</option>'+V.map(function(a){return '<option value="'+esc(a.visit_id)+'"'+(a.visit_id===v.visit?' selected':'')+'>'+esc(a.patient_name+' — '+(a.file_no||'')+(a.phone?' — '+a.phone:''))+'</option>';}).join('')+'</select></label>';
  if(v.visit){h+='<label>الخدمة اللي اتنفذت<select data-ssw-f="order"><option value="">اختار الخدمة</option>'+(v.orders||[]).map(function(x){return '<option value="'+esc(x.order_id)+'"'+(x.order_id===v.order?' selected':'')+(x.why_not?' disabled':'')+'>'+esc(x.service+(x.amount!=null?' — '+money(x.amount):'')+(x.why_not?' ('+x.why_not+')':''))+'</option>';}).join('')+'</select></label>';
   if(v.orders&&!v.orders.length)h+='<p class="ssw-m">مفيش خدمة منفذة في الزيارة دي.</p>';}
  if(o){h+='<label>تتبدّل بـ (الخدمة اللي اتعملت فعلاً)<select data-ssw-f="service"><option value="">اختار الخدمة الجديدة</option>'+S.filter(function(s){return s.id!==o.service_id;}).map(function(s){return '<option value="'+esc(s.id)+'"'+(s.id===v.service?' selected':'')+'>'+esc(s.name+(s.price!=null?' — '+money(s.price):''))+'</option>';}).join('')+'</select></label>';
   h+='<label>الطبيب (اختياري — لو اتغيّر)<select data-ssw-f="provider"><option value="">زي ما هو</option>'+P.map(function(p){return '<option value="'+esc(p.id)+'"'+(p.id===v.provider?' selected':'')+'>'+esc(p.name)+'</option>';}).join('')+'</select></label>';
   h+='<label>السبب<input class="ssw-in" data-ssw-f="reason" value="'+esc(v.reason)+'" placeholder="مثلاً: الدكتور عمل حشو عادي مش حشو عصب"></label>';
   h+='<div><button type="button" class="ssw-btn pri" data-ssw="send"'+(v.busy?' disabled':'')+'>ابعت طلب التبديل</button></div>';}
  return h;}
 function listHtml(){if(v.list==null)return '<p class="ssw-m">جاري التحميل…</p>';if(!v.list.length)return '<p class="ssw-m">مفيش طلبات تبديل.</p>';
  return v.list.map(function(x){var go=x.status==='voided'||x.status==='reopened';return '<article class="ssw-c" data-ssw-item="'+esc(x.id)+'"><span class="ssw-tag">'+esc(ST[x.status]||x.status)+(x.status==='pending'&&x.ops_status==='pending'?' (التشغيل)':'')+'</span>'+
   '<b>'+esc(x.patient||'')+' · '+esc(x.old_service||'')+' ← '+esc(x.new_service||'')+'</b><p class="ssw-m">'+esc(x.reason||'')+(x.review_note&&x.status==='rejected'?'<br>سبب الرفض: '+esc(x.review_note):'')+'</p>'+
   (go?'<div><button type="button" class="ssw-btn pri" data-ssw="reopen" data-id="'+esc(x.id)+'">نفّذ الخدمة الجديدة</button></div>':'')+'</article>';}).join('');}
 function paint(){body.innerHTML='<div class="ssw-tabs" role="tablist"><button type="button" role="tab" data-ssw="tab" data-t="new" aria-selected="'+(v.tab==='new')+'">طلب تبديل</button><button type="button" role="tab" data-ssw="tab" data-t="list" aria-selected="'+(v.tab==='list')+'">طلباتي</button></div>'+(v.tab==='new'?newHtml():listHtml());}
 function loadList(){return rpc('list').then(function(r){v.list=r||[];paint();},function(e){v.list=[];paint();toast(e.message,'error');});}
 body.addEventListener('change',function(e){var t=e.target,f=t.dataset&&t.dataset.sswF;if(!f)return;v[f]=t.value;if(f==='reason'||f==='provider')return;/* no repaint: it would swallow the click that blurred the field */
  if(f==='visit'){v.order='';v.service='';v.orders=null;paint();if(v.visit)rpc('orders',{visit_id:v.visit}).then(function(r){v.orders=r||[];paint();},function(e2){toast(e2.message,'error');});return;}
  if(f==='order'){v.service='';}paint();});
 body.addEventListener('input',function(e){if(e.target.dataset&&e.target.dataset.sswF==='reason')v.reason=e.target.value;});
 body.addEventListener('click',function(e){var b=e.target.closest('[data-ssw]');if(!b)return;var k=b.dataset.ssw;
  if(k==='tab'){v.tab=b.dataset.t;paint();if(v.tab==='list')loadList();return;}
  if(k==='send'){if(!v.order||!v.service){toast('اختار الخدمة اللي اتنفذت والخدمة الجديدة','error');return;}if(String(v.reason).trim().length<5){toast('اكتب السبب','error');return;}
   v.busy=true;paint();rpc('request',{order_id:v.order,service_id:v.service,provider_id:v.provider||null,reason:String(v.reason).trim(),token:v.tok})
    .then(function(){toast('اتبعت طلب التبديل — مستني الاعتماد');v.busy=false;v.tok=uuid();v.visit='';v.order='';v.service='';v.reason='';v.orders=null;v.tab='list';paint();loadList();},function(e2){v.busy=false;paint();toast(e2.message,'error');});return;}
  if(k==='reopen'){b.disabled=true;rpc('reopen',{id:b.dataset.id}).then(function(r){var x=(v.list||[]).filter(function(y){return y.id===b.dataset.id;})[0]||{};
    toast('الزيارة اتفتحت — من كارت المريض دوس «+ إضافة خدمة» واختار «'+(x.new_service||'الخدمة الجديدة')+'» ونفّذها — رصيد المريض بيتخصم أول ما تتنفّذ. التبديل بيخلص بعد التنفيذ.');return loadList().then(function(){return r;});},function(e2){b.disabled=false;toast(e2.message,'error');});}});
 paint();if(v.tab==='list')loadList();return true;}
w.SSMPDServiceSwap={open:open};
})(window,document);
