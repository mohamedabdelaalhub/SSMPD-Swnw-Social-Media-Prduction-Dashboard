/* «مصروفات شهرية متكررة» — accounting tab 'recurring' under «الصرف والمستحقات» (owner 2026-12-09 «اعمل المصروف الشهري المتكرر»;
   server public.clinic_finance_recurring_expense + the daily pg_cron run, migration 20261209500000).
   A template = name, expense category, amount, day of month (1–28), bank / instapay, reference. Every month, once its day has come, the
   server makes ONE ordinary pending «مصاريف عمومية» request in «طلبات الصرف» in the name of the person who made the template
   («من قالب: …»). Nothing is paid by itself: it is approved from «طلبات الصرف» ← «راجع» by someone else.
   Manage (add / edit / pause / resume / delete): super admin, or the financial manager with the accounting update permission — the
   server decides (can_manage) and the buttons only show for them. The accountant and the general manager see the list read-only.
   Every window has ✕ (rule 10); the category list gets typing search when it is long (select-search.js, rule 12); digits 0-9 (rule 8). */
(function(w,d){'use strict';var prior=w.SSMPDFinanceControls;if(!prior||w.SSMPDFinanceRecurring)return;
var CAT=[['rent','الإيجار'],['electricity','الكهرباء'],['water','المياه'],['gas','الغاز'],['waste','النفايات'],['other','مصاريف عمومية أخرى (نت، تليفونات، …)']];
var METHOD={bank:'تحويل بنكي',instapay:'إنستا باي'};
var RST={pending:['مستني مراجعة','warn'],approved:['✓ اتعتمد','ok'],rejected:['✗ اترفض','bad']};
var state={snap:null,data:null};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return Number(n||0).toLocaleString('en-US',{minimumFractionDigits:0,maximumFractionDigits:2});}
function month(v){var t=new Date(String(v||'').slice(0,10)+'T12:00:00Z');return isNaN(t)?'':t.toLocaleDateString('ar-EG-u-nu-latn',{month:'long',year:'numeric',timeZone:'UTC'});}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_recurring_expense',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return r?r.data:null;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function cats(){var acc=((state.snap||{}).finance_accounts||[]).filter(function(a){return a.kind==='expense'&&!a.is_system&&a.is_postable!==false&&a.active!==false&&!a.archived;}).map(function(a){return ['account:'+a.code,a.name];});return CAT.concat(acc);}
function catName(k){var c=cats().filter(function(x){return x[0]===k;})[0];return c?c[1].replace(/ \(.*\)$/,''):k;}
function card(t,can){var runs=(t.runs||[]).slice(0,3);
 return '<article class="rec-card'+(t.active?'':' is-off')+'" data-rec="'+esc(t.id)+'"><div class="rec-top"><div class="rec-name"><b>'+esc(t.name)+'</b><small>'+esc(catName(t.category))+' · '+esc(METHOD[t.method]||t.method)+' · المرجع <bdi dir="ltr">'+esc(t.reference)+'</bdi></small></div>'+
  '<div class="rec-amt"><b dir="ltr">'+money(t.amount)+'</b><small>ج كل شهر</small></div></div>'+
  '<div class="rec-meta"><span class="rec-chip'+(t.active?' ok':' off')+'">'+(t.active?'شغال':'متوقف')+'</span><span>يوم <b dir="ltr">'+esc(t.day_of_month)+'</b> من كل شهر</span>'+
  (t.active?'<span>الطلب الجاي: '+esc(month(t.next_month))+'</span>':'')+'<span>باسم '+esc(t.owner_name||'')+'</span></div>'+
  (t.last_error?'<p class="rec-err" role="alert">آخر محاولة ماتمّتش: '+esc(t.last_error)+' — هتتعاد بكرة لوحدها.</p>':'')+
  (runs.length?'<ul class="rec-runs">'+runs.map(function(r){var st=RST[r.status]||[r.status||'—',''];return '<li><span>'+esc(month(r.month))+'</span><span class="rec-st is-'+st[1]+'">'+esc(st[0])+'</span></li>';}).join('')+'</ul>':'<p class="rec-none">لسه مااتعملش طلب من القالب ده.</p>')+
  (can?'<div class="rec-btns"><button type="button" class="btn ghost sm" data-rec-edit="'+esc(t.id)+'">تعديل</button>'+(t.active?'<button type="button" class="btn ghost sm" data-rec-pause="'+esc(t.id)+'">إيقاف</button>':'<button type="button" class="btn ghost sm" data-rec-resume="'+esc(t.id)+'">تشغيل</button>')+
   '<button type="button" class="btn ghost sm rec-del" data-rec-del="'+esc(t.id)+'">حذف</button></div>':'')+'</article>';}
function html(s){var can=!!s.can_manage,list=s.templates||[],on=list.filter(function(t){return t.active;}),tot=on.reduce(function(a,t){return a+Number(t.amount||0);},0);
 return '<div class="rec" data-rec-ready><p class="fc-rq-lead">إيجار، كهربا، نت… مصروف بيتكرر كل شهر: اعمله قالب مرة واحدة، وكل شهر في يومه بيتعمل لوحده <b>طلب صرف «مصاريف عمومية»</b> مستني المراجعة في «طلبات الصرف» (مكتوب فيه «من قالب»). <b>مفيش فلوس بتتحرك لوحدها</b>: شخص تاني غير صاحب القالب لازم يدوس «راجع» ويعتمد.</p>'+
  '<div class="fc-st-cards rec-kpis"><div class="fc-st-card"><span>قوالب شغالة</span><strong dir="ltr">'+on.length+'</strong><small>من '+list.length+'</small></div><div class="fc-st-card ok"><span>إجمالي الشهر</span><strong dir="ltr">'+money(tot)+'</strong><small>ج</small></div></div>'+
  (can?'<div class="fc-actions"><button type="button" class="btn btn-primary" data-rec-new>+ مصروف شهري جديد</button></div>':'<p class="rec-ro">عرض بس — الإضافة والتعديل للمدير المالي أو السوبر أدمن.</p>')+
  (list.length?'<div class="rec-list">'+list.map(function(t){return card(t,can);}).join('')+'</div>':'<div class="rec-empty"><b>لسه مفيش مصروفات شهرية متكررة</b><span>'+(can?'دوس «+ مصروف شهري جديد» وابدأ بالإيجار أو الكهربا.':'لما المدير المالي يضيف قالب هيظهر هنا.')+'</span></div>')+
  '<p class="fc-hint rec-foot">صاحب القالب مايقدرش يعتمد الطلب بتاعه: لو المدير المالي هو اللي عامل القالب، المدير العام أو السوبر أدمن بيعتمد. النقدي مش متاح هنا (محتاج وردية مفتوحة وقت الطلب).</p></div>';}
function form(t){t=t||{};
 var opt=function(list,v){return list.map(function(o){return '<option value="'+esc(o[0])+'"'+(o[0]===v?' selected':'')+'>'+esc(o[1])+'</option>';}).join('');};
 return '<label class="fc-field">اسم المصروف<input name="name" required minlength="2" maxlength="80" value="'+esc(t.name||'')+'" placeholder="مثلًا: إيجار المركز"></label>'+
  '<label class="fc-field">بند المصروف<select name="category" required><option value="">اختر</option>'+opt(cats(),t.category)+'</select></label>'+
  '<label class="fc-field">المبلغ بالجنيه<input name="amount" type="number" required min="0.01" step="0.01" inputmode="decimal" value="'+esc(t.amount||'')+'"></label>'+
  '<label class="fc-field">يوم الشهر (1 – 28)<input name="day_of_month" type="number" required min="1" max="28" step="1" inputmode="numeric" value="'+esc(t.day_of_month||'')+'"></label>'+
  '<label class="fc-field">طريقة السداد<select name="method" required><option value="">اختر</option>'+opt([['bank','تحويل بنكي'],['instapay','إنستا باي']],t.method)+'</select></label>'+
  '<label class="fc-field">المرجع الثابت<input name="reference" required minlength="2" maxlength="60" value="'+esc(t.reference||'')+'" placeholder="مثلًا: رقم العقد أو العداد" dir="auto"></label>'+
  '<label class="fc-field">البيان (اختياري)<input name="note" maxlength="300" value="'+esc(t.note||'')+'" placeholder="مثلًا: إيجار الدور الأول"></label>'+
  '<p class="fc-hint">كل شهر في اليوم ده بيتعمل طلب صرف مستني المراجعة باسمك. المرجع بيتكتب في الطلب ومعاه الشهر (زي RENT-'+esc(new Date().toISOString().slice(0,7))+').</p>';}
function edit(box,id){var H=w.SSMPDFinanceCash&&w.SSMPDFinanceCash.helpers;if(!H||!H.modal){toast('حدّث الصفحة','error');return;}
 var t=id?(state.data.templates||[]).filter(function(x){return x.id===id;})[0]:null;
 H.modal(t?'تعديل المصروف الشهري':'مصروف شهري جديد',form(t),function(v){var p={name:v.name,category:v.category,amount:Number(v.amount),day_of_month:Number(v.day_of_month),method:v.method,reference:v.reference,note:v.note||''};if(t)p.id=t.id;
   return rpc('save',p).then(function(){toast(t?'اتحفظ التعديل':'اتعمل القالب — أول طلب هيتعمل في يومه');});},function(){return load(box);});}
function confirmDel(box,id){var H=w.SSMPDFinanceCash&&w.SSMPDFinanceCash.helpers,t=(state.data.templates||[]).filter(function(x){return x.id===id;})[0]||{};
 H.modal('حذف المصروف الشهري','<p class="rec-q">تحذف قالب «'+esc(t.name)+'»؟ مش هيتعمل منه طلبات تاني. الطلبات اللي اتعملت قبل كده بتفضل في «طلبات الصرف» زي ما هي.</p>',function(){return rpc('delete',{id:id}).then(function(){toast('القالب اتحذف');});},function(){return load(box);});
 var f=d.querySelector('.fc-modal form [type=submit]');if(f)f.textContent='احذف';}
function wire(box){var on=function(sel,fn){box.querySelectorAll(sel).forEach(function(b){b.onclick=function(){fn(b);};});};
 on('[data-rec-new]',function(){edit(box,null);});
 on('[data-rec-edit]',function(b){edit(box,b.getAttribute('data-rec-edit'));});
 on('[data-rec-del]',function(b){confirmDel(box,b.getAttribute('data-rec-del'));});
 on('[data-rec-pause]',function(b){b.disabled=true;rpc('pause',{id:b.getAttribute('data-rec-pause')}).then(function(){toast('القالب وقف — مش هيتعمل منه طلبات لحد ما تشغّله');return load(box);},function(e){b.disabled=false;toast(e.message,'error');});});
 on('[data-rec-resume]',function(b){b.disabled=true;rpc('resume',{id:b.getAttribute('data-rec-resume')}).then(function(){toast('القالب اشتغل تاني');return load(box);},function(e){b.disabled=false;toast(e.message,'error');});});}
function load(box){return rpc('list',{}).then(function(s){state.data=s;box.innerHTML=html(s);wire(box);return s;},function(e){box.innerHTML='<p class="fc-empty">'+esc(e.message||'تعذر التحميل')+'</p>';});}
function fill(){d.querySelectorAll('[data-recurring]:not([data-ready])').forEach(function(b){b.setAttribute('data-ready','');load(b);});}
function panel(tab,dd,h){if(tab!=='recurring')return prior.panel(tab,dd,h);state.snap=dd||null;setTimeout(fill,0);return '<div data-recurring><p class="fc-empty">جاري التحميل…</p></div>';}
w.SSMPDFinanceControls=Object.assign({},prior,{panel:panel});
w.SSMPDFinanceRecurring={load:load,html:html};
})(window,document);
