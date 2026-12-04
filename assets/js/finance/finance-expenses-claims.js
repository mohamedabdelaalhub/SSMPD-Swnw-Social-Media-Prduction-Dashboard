/* «مصروفات ومطالبات» — accounting tab section 'expenses-claims' (owner-approved mockups 2026-12-01 ads-claims + claims-audit; place,
   name and access decided by the owner through main chat 7). Help 424. FINANCIAL MANAGER + SUPER ADMIN (the owner) only — the server
   refuses everyone else; the section is not even listed for them.
   Parts: tiles · «رصيد محمد» (statement + «سدّد لمحمد» → a «صرف للشريك» request approved by ANOTHER person) · «ترحيل السحوبات»
   («دفعة سحوبات» request → approval by another person) · «السحوبات» (filters + text search + «صنّف» for unknown vendors) ·
   «مطالبات الشركات» (open claims, «مراجعة الحالات» window: case by case vs reception, «أيوه هو ده» / «مش هو», Excel report,
   «سدّد المستحق» = the green first-visit commission only, approved by another person through the existing platform path).
   PR2: «إضافة سحبة من رسالة» (button on top + «⚡ إجراءات سريعة»): paste the SMS or upload / paste a screenshot → edge function ec-message
   reads every field (Claude) → review + edit → «سجّل» (a probable duplicate needs «سجّلها برضه»). «سحوبات من رسايل» lists what was
   saved; each opens a details window with every field, the full text, the file hash and «عرض الأصل» (until the retention deletes it).
   Server: public.clinic_finance_expenses_claims (20261201150000), public.clinic_finance_expenses_messages (20261201160000),
   edge functions ec-sync («↻ تحديث الآن») and ec-message. */
(function(w,d){'use strict';
var SST={pending:['مستني الاعتماد','wait'],approved:['اتسجل','ok'],rejected:['اترفض','bad']};
var CLS={partner_card:['بطاقة محمد','me'],center_card:['بطاقة المركز','ct'],payment:['سداد','ok'],dashboard_payment:['سداد من الداشبورد','ok']};
var VER={first:['أول مرة ✓','ok'],repeat:['جه قبل كده','rep'],absent:['ما جاش','no'],review:['محتاج مراجعة','rev']};
var MET={cash:'كاش من الخزينة الرئيسية',bank:'تحويل بنكي'};
var MON=['يناير','فبراير','مارس','أبريل','مايو','يونيو','يوليو','أغسطس','سبتمبر','أكتوبر','نوفمبر','ديسمبر'];
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(v){return (+v||0).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});}
function neg(v){return '<span class="ec-neg" dir="ltr">('+money(v)+')</span>';}
function ym(v){if(!v)return '';var m=String(v).slice(0,7).split('-');return m.length===2?(MON[+m[1]-1]||m[1])+' '+m[0]:String(v);}
function day(v){return v?String(v).slice(0,10):'';}
function dt(v){if(!v)return '';var x=new Date(v);if(isNaN(x))return '';var t=x.toLocaleString('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hour12:false});return t.replace(',',' ·').replace(/\s+/g,' ');}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_expenses_claims',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function uuid(){return (w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g,function(){return (Math.random()*16|0).toString(16);});}
function badge(s){var b=SST[s]||[s,'wait'];return '<em class="ec-st '+b[1]+'">'+esc(b[0])+'</em>';}
function ld(v){return '<bdi dir="ltr">'+esc(v)+'</bdi>';}
function chip(t,k){return '<span class="ec-chip '+k+'">'+esc(t)+'</span>';}
function norm(s){return String(s==null?'':s).toLowerCase().replace(/[أإآٱ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[ً-ٰٟ]/g,'').replace(/[٠-٩]/g,function(c){return String(c.charCodeAt(0)-1632);});}
function allowedRoles(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;if(!a)return false;var rs=a.roles||[a.role];return rs.indexOf('financial_manager')>=0||rs.indexOf('super_admin')>=0;}

/* modal with ✕ (rule 10) */
function modal(title,body,save,ok,wide){if(d.querySelector('.ec-modal'))return null;var root=d.createElement('div');root.className='modal-backdrop ec-modal'+(wide?' ec-wide':'');
 root.innerHTML='<section class="modal" role="dialog" aria-modal="true" aria-label="'+esc(title)+'"><header class="modal-head"><h3>'+esc(title)+'</h3><button type="button" class="modal-close" data-ec-x aria-label="إغلاق">✕</button></header><form class="rx-form ec-form" novalidate>'+body+'<p role="status" class="ec-status" data-ec-status></p><footer>'+(save?'<button class="btn btn-primary" type="submit" data-ec-save>'+esc(ok||'حفظ')+'</button>':'')+'<button class="btn" type="button" data-ec-cancel>'+(save?'إلغاء':'قفل')+'</button></footer></form></section>';
 d.body.appendChild(root);var form=root.querySelector('form'),key=uuid(),busy=false,close=function(){root.remove();};
 root.querySelector('[data-ec-x]').onclick=close;root.querySelector('[data-ec-cancel]').onclick=close;
 root.addEventListener('keydown',function(e){if(e.key==='Escape')close();});
 form.onsubmit=async function(e){if(e&&e.preventDefault)e.preventDefault();if(!save||busy)return;if(form.reportValidity&&!form.reportValidity())return;var v={};Array.prototype.forEach.call(form.elements,function(x){if(x.name&&!x.disabled)v[x.name]=x.value;});
  busy=true;var st=root.querySelector('[data-ec-status]');st.textContent='';try{await save(v,key);close();}catch(err){st.textContent=(err&&err.message)||'تعذر الحفظ';}finally{busy=false;}};
 return root;}
function fld(n,t,type,val,extra){return '<label>'+esc(t)+'<input name="'+n+'" type="'+(type||'text')+'" value="'+esc(val==null?'':val)+'" '+(extra||'required')+'></label>';}

/* ---------- state ---------- */
var S={data:null,filter:'all',month:'',q:'',limit:200,claimFilter:'open'};

function tilesHtml(o){var p=o.partner||{},c=o.center||{},cl=(o.claims||[]).filter(openClaim),open=cl.reduce(function(t,x){return t+remaining(x);},0),near=cl.map(function(x){return x.due_date;}).filter(Boolean).sort()[0];
 return '<div class="ec-tiles">'+
  '<div class="ec-tile"><span>رصيد محمد عبدالعال عند المركز</span><b dir="ltr" data-ec-balance>'+money(p.balance)+'</b><small>'+(p.last_payment?'آخر سداد: <bdi dir="ltr">'+money(p.last_payment.amount)+'</bdi>'+(p.last_payment.day?' — '+ld(p.last_payment.day):''):'مفيش سداد لسه')+(+p.unwritten>0?' · منهم <bdi dir="ltr">'+money(p.unwritten)+'</bdi> اتسدّدوا ولسه ما اتكتبوش في الفايل':'')+'</small></div>'+
  '<div class="ec-tile t"><span>بطاقة المركز '+esc((o.settings||{}).center_card||'')+' — الشهر ده</span><b dir="ltr">'+money(c.month)+'</b><small>من أول ما بدأت'+(c.first_day?' ('+ld(c.first_day)+')':'')+': <bdi dir="ltr">'+money(c.all)+'</bdi></small></div>'+
  '<div class="ec-tile o"><span>مطالبات الشركات المفتوحة</span><b dir="ltr">'+money(open)+'</b><small>'+cl.length+' مطالبة'+(near?' — أقرب معاد '+ld(near):'')+'</small></div></div>';}
function syncHtml(o){var s=o.settings||{},ok=s.last_sync_ok,fc=s.file_closing,bal=(o.partner||{}).file_balance,match=fc!=null&&Math.round(+fc*100)===Math.round(+bal*100);
 return '<div class="ec-sync"><p>المصدر: فايل «SWNW_تقرير_فيسبوك_والسداد» — بيتقرا كل ساعة. آخر قراية: '+(s.last_sync_at?ld(dt(s.last_sync_at))+' '+(ok?chip('تمام','ok'):chip('فشلت','bad')):'لسه')+
  (s.last_sync_error&&!ok?'<br><small class="ec-err">'+esc(s.last_sync_error)+'</small>':'')+
  (fc!=null?'<br><small>رصيد الفايل في «الإقفال الشهري» ('+ld(s.file_closing_month||'')+'): <bdi dir="ltr">'+money(fc)+'</bdi> '+(match?chip('مطابق ✓','ok'):chip('مختلف — راجع الفايل','late'))+'</small>':'')+
  (+o.outbox_pending>0?'<br><small>'+(+o.outbox_pending)+' سطر مستني يتكتب في الفايل'+(s.sheet_write_ok_at?'':' (الكتابة في الفايل لسه ما اتفعّلتش)')+'</small>':'')+
  '</p><div class="ec-sync-btns"><button type="button" class="btn btn-primary" data-ec-msg>📩 إضافة سحبة من رسالة</button><button type="button" class="btn ghost" data-ec-sync>↻ تحديث الآن</button></div></div>';}

function statementHtml(o){var p=o.partner||{},st=o.statement||[],mv=o.partner_moves||[],me=o.me;
 var pend=mv.filter(function(m){return m.status==='pending';});
 return '<section class="ec-sec" data-ec-part="partner"><div class="ec-sh"><h3>رصيد محمد</h3><button type="button" class="btn btn-primary" data-ec-pay-partner>سدّد لمحمد</button></div>'+
  '<p class="ec-help">سحوبات بطاقات محمد (إعلانات واشتراكات) بتتحسب مصروف على المركز ودين للمركز لمحمد على «جاري الشريك — م. محمد». «سدّد لمحمد» بيعمل طلب «صرف للشريك»، وبيتسجل لما شخص تاني يعتمده، وبعدها سطر السداد بيتكتب في الفايل.</p>'+
  '<div class="table-wrap"><table class="data-table"><thead><tr><th>الشهر</th><th>سحوبات فيسبوك</th><th>اشتراكات ومصروفات</th><th>المسدد</th><th>الرصيد</th></tr></thead><tbody>'+
  (st.length?st.map(function(r){return '<tr><td>'+esc(ym(r.month))+'</td><td>'+(+r.fb?neg(r.fb):'0.00')+'</td><td>'+(+r.other?neg(r.other):'0.00')+'</td><td dir="ltr">'+money(r.paid)+'</td><td dir="ltr"><b>'+money(r.balance)+'</b></td></tr>';}).join(''):'<tr><td colspan="5">مفيش حركات لسه — دوس «↻ تحديث الآن»</td></tr>')+'</tbody></table></div>'+
  (+p.opening_before?'<p class="ec-note">قبل '+ld((o.settings||{}).posting_from)+' (يوم البدء): الرصيد <bdi dir="ltr">'+money(p.opening_before)+'</bdi> جاي من الفايل بس. لازم المحاسب يحطه في القيد الافتتاحي العام على «جاري الشريك — م. محمد» (مش بيتقيد لوحده).</p>':'')+
  (pend.length?'<h4>طلبات سداد مستنية الاعتماد</h4><ul class="ec-list">'+pend.map(function(m){return '<li><span><bdi dir="ltr">'+money(m.amount)+'</bdi> — '+esc(MET[m.method]||m.method)+(m.reference?' — '+esc(m.reference):'')+' <small>طلبه '+esc(m.by||'')+'</small></span>'+(m.mine?'<small>مستني شخص تاني يعتمده</small>':'<span><button type="button" class="btn btn-primary" data-ec-pp-ok="'+esc(m.id)+'">اعتمد</button> <button type="button" class="btn" data-ec-pp-no="'+esc(m.id)+'">ارفض</button></span>')+'</li>';}).join('')+'</ul>':'')+
  (mv.filter(function(m){return m.status!=='pending';}).length?'<details class="ec-more"><summary>آخر السدادات</summary><ul class="ec-list">'+mv.filter(function(m){return m.status!=='pending';}).slice(0,10).map(function(m){return '<li><span><bdi dir="ltr">'+money(m.amount)+'</bdi> — '+esc(dt(m.at))+'</span><span>'+badge(m.status)+(m.status==='approved'?' '+(m.written?chip('اتكتب في الفايل','ok'):chip('لسه ما اتكتبش في الفايل','late')):'')+'</span></li>';}).join('')+'</ul></details>':'')+
  '</section>';}

function postHtml(o){var p=o.post||{},s=o.settings||{},bs=p.batches||[];
 return '<section class="ec-sec" data-ec-part="post"><div class="ec-sh"><h3>ترحيل السحوبات للحسابات</h3>'+(+p.eligible>0?'<button type="button" class="btn btn-primary" data-ec-post>ابعت دفعة سحوبات للاعتماد ('+(+p.eligible)+')</button>':'')+'</div>'+
  '<p class="ec-help">السحوبات من '+ld(s.posting_from||'')+' بتتقيد في الحسابات على دفعات: حد بيبعت الدفعة وشخص تاني بيعتمدها. بطاقة المركز '+esc(s.center_card||'')+' من «'+esc(s.center_account_name||s.center_account||'')+'»، وبطاقات محمد على «جاري الشريك — م. محمد».</p>'+
  '<p>جاهز للترحيل: <b>'+(+p.eligible||0)+'</b> سحبة بإجمالي <bdi dir="ltr">'+money(p.eligible_total)+'</bdi></p>'+
  (+p.unclassified?'<p class="ec-note">'+(+p.unclassified)+' سحبة جهتها مش معروفة — «محتاج تصنيف». دوس «صنّف» جنبها في جدول السحوبات.</p>':'')+
  (+p.changed?'<p class="ec-note">'+(+p.changed)+' سحبة اتغيّرت في الفايل بعد ما اترحّلت — راجعها مع المحاسب (مش بتتعدّل لوحدها).</p>':'')+
  (+p.posted_missing?'<p class="ec-note">'+(+p.posted_missing)+' سحبة اترحّلت واتشالت من الفايل بعد كده — راجعها مع المحاسب.</p>':'')+
  (bs.length?'<ul class="ec-list">'+bs.map(function(b){return '<li><span>دفعة '+(+b.rows)+' سحبة — <bdi dir="ltr">'+money(b.total)+'</bdi> <small>(المركز <bdi dir="ltr">'+money(b.center_total)+'</bdi> · محمد <bdi dir="ltr">'+money(b.partner_total)+'</bdi>) — '+esc(b.by||'')+'</small></span>'+(b.mine?'<small>مستنية شخص تاني يعتمدها</small>':'<span><button type="button" class="btn btn-primary" data-ec-batch-ok="'+esc(b.id)+'">اعتمد</button> <button type="button" class="btn" data-ec-batch-no="'+esc(b.id)+'">ارفض</button></span>')+'</li>';}).join('')+'</ul>':'')+
  '</section>';}

function movementRows(o){var q=norm(S.q),cc=(o.settings||{}).center_card;
 return (o.movements||[]).filter(function(m){
  if(S.filter==='partner'&&m.class!=='partner_card')return false;
  if(S.filter==='center'&&m.class!=='center_card')return false;
  if(S.filter==='unclassified'&&!((m.class==='partner_card'||m.class==='center_card')&&!m.debit_account&&!m.posted))return false;
  if(S.filter==='payments'&&!(m.class==='payment'||m.class==='dashboard_payment'))return false;
  if(S.month&&m.month!==S.month)return false;
  if(q&&norm([m.vendor,m.description,m.op_code,m.card_last4,m.day,m.amount,m.notes].join(' ')).indexOf(q)<0)return false;
  return true;});}
function movementsHtml(o){var all=movementRows(o),rows=all.slice(0,S.limit),months=[];(o.movements||[]).forEach(function(m){if(m.month&&months.indexOf(m.month)<0)months.push(m.month);});months.sort().reverse();
 var from=(o.settings||{}).posting_from,acc={};(o.accounts||[]).forEach(function(a){acc[a.code]=a.name;});
 var F=[['all','الكل'],['partner','بطاقة محمد'],['center','بطاقة المركز'],['payments','السداد'],['unclassified','محتاج تصنيف']];
 return '<section class="ec-sec" data-ec-part="movements"><div class="ec-sh"><h3>السحوبات</h3></div>'+
  '<p class="ec-help">كل سطر من الفايل (سجل الحركات + الاشتراكات والمصروفات التانية). سحبة بطاقة المركز بيقابلها في الفايل سطر «سداد» آخر كوده ‎-C — ده مش بيظهر هنا ومش بيترحّل.</p>'+
  '<div class="ec-filters" role="group" aria-label="فلتر السحوبات">'+F.map(function(f){return '<button type="button" class="ec-f" data-ec-f="'+f[0]+'" aria-pressed="'+(S.filter===f[0])+'">'+f[1]+'</button>';}).join('')+
  '<select data-ec-month aria-label="شهر السحوبات"><option value="">كل الشهور</option>'+months.map(function(m){return '<option value="'+esc(m)+'"'+(S.month===m?' selected':'')+'>'+esc(ym(m))+'</option>';}).join('')+'</select>'+
  '<input type="search" data-ec-q placeholder="دوّر بالجهة أو الكود أو المبلغ…" value="'+esc(S.q)+'" aria-label="بحث في السحوبات"></div>'+
  '<div class="table-wrap"><table class="data-table ec-mv"><thead><tr><th>التاريخ</th><th>الجهة</th><th>البطاقة</th><th>القيمة</th><th>على مين</th><th>الحساب</th></tr></thead><tbody>'+
  (rows.length?rows.map(function(m){var c=CLS[m.class]||[m.class,'g'],isPay=m.class==='payment'||m.class==='dashboard_payment';
   var who=m.class==='center_card'?'مصروف المركز':m.class==='partner_card'?'دين للمركز لمحمد':'سداد لمحمد';
   var st=isPay?'':(m.posted?chip(m.changed?'اترحّل — اتغيّر في الفايل':'اترحّل','ok'):m.pending_batch?chip('في دفعة مستنية','late'):!m.debit_account?'<button type="button" class="btn sm" data-ec-classify="'+esc(m.vendor||'')+'">صنّف</button>':(m.day&&from&&m.day<from)?chip('قبل يوم البدء','g'):chip('جاهز','g'));
   return '<tr><td dir="ltr">'+esc(m.day||m.month||'')+'</td><td>'+esc(m.vendor||'')+'<br><small>'+esc(m.description||'')+(m.op_code?' · '+esc(m.op_code):'')+'</small></td><td>'+(m.card_last4?chip(c[0]+' '+m.card_last4,c[1]):chip(isPay?c[0]:'من غير رقم','g'))+'</td><td>'+(isPay?'<span class="ec-pos" dir="ltr">'+money(m.amount)+'</span>':neg(m.amount))+'</td><td>'+who+'</td><td>'+(m.debit_account?'<small>'+esc(acc[m.debit_account]||m.debit_account)+'</small><br>':'')+st+'</td></tr>';}).join(''):'<tr><td colspan="6">مفيش سطور بالفلتر ده</td></tr>')+
  '</tbody></table></div>'+(all.length>rows.length?'<button type="button" class="btn ghost" data-ec-more>اعرض أكتر ('+(all.length-rows.length)+')</button>':'')+'</section>';}

function remaining(c){var paid=Math.max(+c.file_paid||0,+c.our_paid||0);return Math.max((+c.amount||0)-paid,0);}
function openClaim(c){return remaining(c)>0.004&&!/^مسدد$/.test(String(c.file_status||'').trim());}
function claimsHtml(o){var cs=(o.claims||[]).filter(function(c){return S.claimFilter==='all'?true:S.claimFilter==='open'?openClaim(c):!openClaim(c);}),ps=(o.claim_payments||[]).filter(function(z){return z.status==='pending';});
 var F=[['open','المفتوحة'],['paid','المسددة'],['all','الكل']];
 return '<section class="ec-sec" data-ec-part="claims"><div class="ec-sh"><h3>مطالبات الشركات علينا</h3><div class="ec-filters" role="group" aria-label="فلتر المطالبات">'+F.map(function(f){return '<button type="button" class="ec-f" data-ec-cf="'+f[0]+'" aria-pressed="'+(S.claimFilter===f[0])+'">'+f[1]+'</button>';}).join('')+'</div></div>'+
  '<p class="ec-help">مطالبات CliniDo وفيزيتا واكشف بتبان التزام على المركز لحد ما تتسدّ. «مراجعة الحالات» بتقارن كل حالة في الفاتورة بزيارات الاستقبال (الاسم + الدكتور + اليوم). العمولة على أول زيارة للمريض في المركز بس، و«سدّد المستحق» بيسدّد الحالات الخضرا بس والباقي بيفضل «محل اعتراض».</p>'+
  '<div class="table-wrap"><table class="data-table"><thead><tr><th>الشركة</th><th>الشهر</th><th>رقم المطالبة</th><th>القيمة</th><th>الاستحقاق</th><th>الحالة</th><th></th></tr></thead><tbody>'+
  (cs.length?cs.map(function(c){var rem=remaining(c),late=c.due_date&&rem>0&&c.due_date<new Date().toISOString().slice(0,10);
   return '<tr><td><b>'+esc(c.platform)+'</b></td><td>'+esc(ym(c.month))+'</td><td>'+ld(c.claim_no)+'</td><td>'+ld(money(c.amount))+'</td><td>'+ld(c.due_date||'')+'</td><td>'+
    (rem<=0.004?chip('مسدد','ok'):(+c.our_paid>0?chip('مسدد جزئيًا — الباقي محل اعتراض','late'):chip(late?'متأخر':'غير مسدد','late')))+(+c.our_pending>0?' '+chip('سداد مستني الاعتماد','g'):'')+'</td>'+
    '<td><button type="button" class="btn'+(c.lines?' btn-primary':'')+'" data-ec-audit="'+esc(c.id)+'">'+(c.lines?'مراجعة الحالات':'التفاصيل')+'</button></td></tr>';}).join(''):'<tr><td colspan="7">مفيش مطالبات هنا</td></tr>')+
  '</tbody></table></div>'+
  (ps.length?'<h4>سداد مطالبات مستني الاعتماد</h4><ul class="ec-list">'+ps.map(function(z){return '<li><span>'+esc(z.claim_no)+' — <bdi dir="ltr">'+money(z.amount)+'</bdi> — '+esc(MET[z.method]||z.method)+' — '+esc(z.reference||'')+' <small>طلبه '+esc(z.by||'')+'</small></span>'+(z.mine?'<small>مستني شخص تاني يعتمده</small>':'<span><button type="button" class="btn btn-primary" data-ec-cp-ok="'+esc(z.id)+'">اعتمد وسدّد</button> <button type="button" class="btn" data-ec-cp-no="'+esc(z.id)+'">ارفض</button></span>')+'</li>';}).join('')+'</ul>':'')+
  '</section>';}

function panelHtml(o){return '<div class="ec" dir="rtl">'+syncHtml(o)+tilesHtml(o)+statementHtml(o)+postHtml(o)+movementsHtml(o)+messagesHtml()+claimsHtml(o)+gmailHtml()+reportsHtml()+'</div>';}

/* ---------- actions ---------- */
function rerender(box){if(!S.data)return;box.innerHTML=panelHtml(S.data);wire(box);}
function load(box){box.setAttribute('aria-busy','true');return rpc('overview').then(function(o){S.data=o||{};box.removeAttribute('aria-busy');rerender(box);loadMessages(box);loadGmail(box);loadReports(box);},function(e){box.removeAttribute('aria-busy');box.innerHTML='<p class="ec-err">'+esc(e&&e.message||'تعذر التحميل')+'</p>';});}
function sync(box,btn){var c=client();if(!c||!c.functions){toast('تعذر الاتصال','error');return;}btn.disabled=true;btn.textContent='بيقرا الفايل…';
 return Promise.resolve(c.functions.invoke('ec-sync',{body:{}})).then(function(r){if(r&&r.error)throw r.error;var x=r&&r.data||{};if(x.error)throw new Error(x.error);
  var rd=x.read||{};toast(rd.ok===false?'الفايل ما اتقراش: '+(rd.error||''):'اتقرا الفايل — جديد '+(+rd.new||0)+' · اتغيّر '+(+rd.changed||0),rd.ok===false?'error':'success');return load(box);},
  function(e){btn.disabled=false;btn.textContent='↻ تحديث الآن';toast((e&&e.message)||'تعذر التحديث','error');});}
function payPartner(box){var o=S.data||{},p=o.partner||{},max=Math.max((+p.balance||0)-(+p.pending||0),0);
 var body='<p class="rse-intro" data-wide>رصيد محمد عند المركز <b dir="ltr">'+money(p.balance)+'</b>'+(+p.pending?' — منهم <bdi dir="ltr">'+money(p.pending)+'</bdi> في طلبات مستنية':'')+'</p>'+
  fld('amount','المبلغ (جنيه)','number',max.toFixed(2),'required min="0.01" max="'+max.toFixed(2)+'" step="0.01" inputmode="decimal"')+
  '<label>هيتسدّد إزاي؟<select name="method" required data-ss-off><option value="bank">'+MET.bank+'</option><option value="cash"'+(o.main_shift?'':' disabled')+'>'+MET.cash+(o.main_shift?'':' (مفيش وردية مفتوحة)')+'</option></select></label>'+
  fld('reference','رقم التحويل / المرجع','text','','minlength="2" maxlength="120"')+fld('note','ملاحظة','text','','maxlength="200"')+
  '<p class="rse-note" data-wide>الطلب بيتسجل في «حساب الشريك» لما شخص تاني (المالك أو المدير المالي) يعتمده، وبعدها سطر «سداد» بيتكتب في الفايل لوحده.</p>';
 modal('سدّد لمحمد',body,async function(v,k){var amt=+v.amount;if(!(amt>0))throw new Error('اكتب المبلغ');if(amt>max+0.001)throw new Error('المبلغ أكبر من الرصيد');if(v.method==='bank'&&String(v.reference||'').trim().length<2)throw new Error('اكتب رقم التحويل');
  await rpc('pay_partner',{amount:amt,method:v.method,reference:v.reference||'',note:v.note||'',token:k});toast('الطلب اتبعت للاعتماد');load(box);},'ابعت للاعتماد');}
function classify(box,vendor){var o=S.data||{},accts=o.accounts||[];
 var body='<p class="rse-intro" data-wide>الجهة: <b>'+esc(vendor||'—')+'</b>. اختار حساب المصروف، والاختيار بيتحفظ لأي سحبة جاية من نفس الجهة.</p>'+
  '<label data-wide>حساب المصروف<select name="account" required><option value="">اختار…</option>'+accts.map(function(a){return '<option value="'+esc(a.code)+'">'+esc(a.name)+' ('+esc(a.code)+')</option>';}).join('')+'</select></label>'+
  fld('vendor','الكلمة اللي بتميّز الجهة','text',vendor,'required minlength="2" maxlength="60"');
 modal('صنّف الجهة',body,async function(v){if(!v.account)throw new Error('اختار الحساب');await rpc('classify',{vendor:v.vendor,account:v.account});toast('اتصنّفت');load(box);},'احفظ');}
function review(box,action,id,ok){var note='';if(!ok){note=w.prompt('سبب الرفض؟');if(!note||note.trim().length<3)return;}
 return rpc(action,{id:id,ok:ok,note:note.trim()}).then(function(){toast(ok?'اتعتمد':'اترفض');load(box);},function(e){toast((e&&e.message)||'تعذر','error');});}

/* ---------- «مراجعة الحالات» ---------- */
var A={filter:'all'};
function auditBody(a){var s=a.summary||{},c=a.claim||{},ls=a.lines||[],ex=a.not_in_claim||[];
 var F=[['all','الكل'],['first','أول مرة'],['repeat','جه قبل كده'],['absent','ما جاش'],['review','محتاج مراجعة'],['extra','مش في المطالبة']];
 var rows=A.filter==='extra'?'':ls.filter(function(l){return A.filter==='all'||l.verdict===A.filter;}).map(function(l){var v=VER[l.verdict]||[l.verdict,'g'],ap=l.appointment;
   var where=ap?(ld(dt(ap.at))+' · '+esc(ap.patient||'')+'<br><small>'+esc(ap.doctor||'')+(ap.visit_no?' · زيارة '+esc(ap.visit_no):'')+(ap.status?' · '+esc(ap.status):'')+'</small>'):'<span class="ec-neg">مفيش زيارة</span>';
   var act='';
   if(l.verdict==='review'&&ap)act=(/أرشيف/.test(l.note||'')?'<button type="button" class="btn sm btn-primary" data-ec-first="'+esc(l.line_id)+'" data-appt="'+esc(ap.id)+'">أيوه أول زيارة</button>':'<button type="button" class="btn sm btn-primary" data-ec-yes="'+esc(l.line_id)+'" data-appt="'+esc(ap.id)+'">أيوه هو ده</button>')+' <button type="button" class="btn sm" data-ec-no="'+esc(l.line_id)+'">مش هو</button>';
   else if(l.confirmed)act='<button type="button" class="btn sm ghost" data-ec-undo="'+esc(l.line_id)+'">إلغاء التأكيد</button>';
   return '<tr class="ec-v-'+esc(l.verdict)+'"><td>'+esc(l.patient)+'</td><td>'+esc(l.doctor)+'</td><td dir="ltr">'+esc(l.visit_date||'')+'</td><td>'+where+'</td><td>'+(l.first_at?'<bdi dir="ltr">'+esc(day(l.first_at))+'</bdi>':'')+'<br><small>'+esc(l.note||'')+(l.line_ok?'':' · في الفاتورة: لم تتم')+'</small></td><td>'+chip(v[0],v[1])+'</td><td dir="ltr">'+money(l.due)+(+l.due!==+l.commission&&l.line_ok?' <small>(مطلوب '+money(l.commission)+')</small>':'')+'</td><td>'+act+'</td></tr>';}).join('');
 var extra=(A.filter==='all'||A.filter==='extra')?ex.map(function(x){return '<tr class="ec-v-extra"><td>'+esc(x.patient)+' <small>(عندنا بس)</small></td><td>'+esc(x.doctor)+'</td><td>—</td><td><bdi dir="ltr">'+esc(dt(x.at))+'</bdi>'+(x.visit_no?'<br><small>زيارة '+esc(x.visit_no)+'</small>':'')+'</td><td>'+(x.first?'أول زيارة':'جه قبل كده')+'</td><td>'+chip('مش في المطالبة','ex')+'</td><td colspan="2"><small>ممكن تيجي في مطالبة الشهر الجاي</small></td></tr>';}).join(''):'';
 return '<div data-wide class="ec-audit">'+
  '<div class="ec-sum"><div><span>حالات في المطالبة</span><b>'+(+s.cases||0)+'</b></div><div class="ok"><span>جت فعلًا — أول مرة</span><b>'+(+s.first||0)+'</b></div><div class="rep"><span>جت قبل كده (مالهاش عمولة)</span><b>'+(+s.repeat||0)+'</b></div><div class="no"><span>ما جاتش عندنا</span><b>'+(+s.absent||0)+'</b></div><div class="rev"><span>محتاج مراجعة</span><b>'+(+s.review||0)+'</b></div><div class="ex"><span>جت من المنصة ومش في المطالبة</span><b>'+(+s.not_in_claim||0)+'</b></div></div>'+
  '<div class="ec-res"><div><span>قيمة المطالبة</span><b dir="ltr">'+money(c.amount)+'</b></div><div><span>المستحق فعلًا (أول مرة بس)</span><b class="ec-pos" dir="ltr">'+money(s.green)+'</b></div><div><span>الفرق محل اعتراض</span><b class="ec-late" dir="ltr">'+money(s.disputed)+'</b></div>'+(+c.our_paid?'<div><span>اتسدّد من الداشبورد</span><b dir="ltr">'+money(c.our_paid)+'</b></div>':'')+
  '<div class="ec-res-btns"><button type="button" class="btn" data-ec-xls>نزّل تقرير المطابقة (Excel)</button>'+(+s.payable_now>0?' <button type="button" class="btn btn-primary" data-ec-pay-claim>سدّد المستحق <bdi dir="ltr">'+money(s.payable_now)+'</bdi></button>':'')+'</div></div>'+
  (+s.review?'<p class="ec-note">فيه '+(+s.review)+' حالة «محتاج مراجعة» — مش بتتحسب في المستحق لحد ما تأكدها بضغطة.</p>':'')+
  '<div class="ec-filters" role="group" aria-label="فلتر الحالات">'+F.map(function(f){return '<button type="button" class="ec-f" data-ec-af="'+f[0]+'" aria-pressed="'+(A.filter===f[0])+'">'+f[1]+'</button>';}).join('')+'</div>'+
  '<div class="table-wrap"><table class="data-table ec-at"><thead><tr><th>المريض (في المطالبة)</th><th>الدكتور</th><th>ميعاد الحجز عندهم</th><th>جه عندنا امتى</th><th>أول زيارة للمركز</th><th>النتيجة</th><th>العمولة</th><th></th></tr></thead><tbody>'+(rows+extra||'<tr><td colspan="8">مفيش حالات بالفلتر ده</td></tr>')+'</tbody></table></div>'+
  (ls.length?'':'<p class="ec-note">مفيش تفاصيل للمطالبة دي في تاب «تفاصيل المطالبات» في الفايل — لازم الحالات تتكتب الأول (شات الإيميلات).</p>')+
  '<p class="ec-help">قاعدة العمولة: على أول زيارة للمريض في المركز بس. لو المريض جه قبل كده — من أي طريق — العمولة صفر. «سدّد المستحق» بيسدّد الحالات الخضرا بس، والفرق بيفضل «محل اعتراض» لحد ما الشركة ترد.</p></div>';}
function xls(a){var c=a.claim||{},rows=[['المريض (في المطالبة)','الدكتور','ميعاد الحجز عندهم','جه عندنا امتى','مريض الاستقبال','الدكتور عندنا','أول زيارة للمركز','النتيجة','ملاحظة','العمولة المطلوبة','المستحق']];
 (a.lines||[]).forEach(function(l){var ap=l.appointment||{};rows.push([l.patient,l.doctor,l.visit_date||'',ap.at?dt(ap.at):'',ap.patient||'',ap.doctor||'',l.first_at?day(l.first_at):'',(VER[l.verdict]||[l.verdict])[0],l.note||'',(+l.commission).toFixed(2),(+l.due).toFixed(2)]);});
 (a.not_in_claim||[]).forEach(function(x){rows.push(['','',  '',dt(x.at),x.patient,x.doctor,x.first?'أول زيارة':'جه قبل كده','مش في المطالبة','','','']);});
 var s=a.summary||{};rows.push([]);rows.push(['قيمة المطالبة',(+c.amount).toFixed(2)]);rows.push(['المستحق (أول مرة بس)',(+s.green).toFixed(2)]);rows.push(['محل اعتراض',(+s.disputed).toFixed(2)]);
 var csv='﻿'+rows.map(function(r){return r.map(function(v){return '"'+String(v==null?'':v).replace(/^[=+@-]/,"'$&").replace(/"/g,'""')+'"';}).join(',');}).join('\r\n');
 var a2=d.createElement('a');a2.href=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8'}));a2.download='مطابقة-'+(c.platform||'')+'-'+(c.claim_no||'')+'.csv';d.body.appendChild(a2);a2.click();setTimeout(function(){a2.remove();},0);return csv;}
function openAudit(box,id){A.filter='all';rpc('claim_audit',{id:id}).then(function(a){var c=a.claim||{};
  var root=modal('مراجعة المطالبة — '+(c.platform||'')+' · '+ym(c.month)+' · مطالبة '+(c.claim_no||''),auditBody(a),null,null,true);if(!root)return;
  var redraw=function(x){a=x||a;root.querySelector('.ec-audit').outerHTML=auditBody(a);wireAudit();};
  var again=function(){return rpc('claim_audit',{id:id}).then(redraw);};
  function wireAudit(){
   root.querySelectorAll('[data-ec-af]').forEach(function(b){b.onclick=function(){A.filter=b.getAttribute('data-ec-af');redraw();};});
   root.querySelectorAll('[data-ec-yes],[data-ec-first]').forEach(function(b){b.onclick=function(){b.disabled=true;rpc('claim_confirm',{line_id:b.getAttribute('data-ec-yes')||b.getAttribute('data-ec-first'),appointment_id:b.getAttribute('data-appt'),first_ok:b.hasAttribute('data-ec-first')}).then(again,function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
   root.querySelectorAll('[data-ec-no]').forEach(function(b){b.onclick=function(){b.disabled=true;rpc('claim_confirm',{line_id:b.getAttribute('data-ec-no'),appointment_id:null}).then(again,function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
   root.querySelectorAll('[data-ec-undo]').forEach(function(b){b.onclick=function(){b.disabled=true;rpc('claim_unconfirm',{line_id:b.getAttribute('data-ec-undo')}).then(again,function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
   var x=root.querySelector('[data-ec-xls]');if(x)x.onclick=function(){xls(a);};
   var pc=root.querySelector('[data-ec-pay-claim]');if(pc)pc.onclick=function(){root.remove();payClaim(box,a);};}
  wireAudit();
 },function(e){toast((e&&e.message)||'تعذر','error');});}
function payClaim(box,a){var c=a.claim||{},s=a.summary||{},o=S.data||{};
 var body='<p class="rse-intro" data-wide>'+esc(c.platform)+' — مطالبة '+esc(c.claim_no)+': هيتسدّد المستحق الأخضر بس <b dir="ltr">'+money(s.payable_now)+'</b> من <bdi dir="ltr">'+money(c.amount)+'</bdi>، والباقي <bdi dir="ltr">'+money(s.disputed)+'</bdi> بيفضل محل اعتراض.</p>'+
  '<label>هيتسدّد إزاي؟<select name="method" required data-ss-off><option value="bank">'+MET.bank+'</option><option value="cash"'+(o.main_shift?'':' disabled')+'>'+MET.cash+(o.main_shift?'':' (مفيش وردية مفتوحة)')+'</option></select></label>'+
  fld('reference','رقم التحويل / الإيصال','text','','required minlength="2" maxlength="120"')+fld('note','ملاحظة','text','','maxlength="200"')+
  '<p class="rse-note" data-wide>الطلب بيتسجل لما شخص تاني (المالك أو المدير المالي) يعتمده: وقتها بتتعمل مراجعة المنصة والسداد في «حسابات آخر الشهر»، وبعدها سطر المطالبة بيتحدّث في الفايل.</p>';
 modal('سدّد المستحق',body,async function(v,k){if(String(v.reference||'').trim().length<2)throw new Error('اكتب المرجع');await rpc('claim_pay_request',{id:c.id,method:v.method,reference:v.reference,note:v.note||'',token:k});toast('الطلب اتبعت للاعتماد');load(box);},'ابعت للاعتماد');}


/* ---------- PR2: «إضافة سحبة من رسالة» ---------- */
var M={list:null,err:''};
var FIELDS=[['date','التاريخ','date'],['time','الوقت','text'],['amount','المبلغ بالجنيه','text'],['currency','العملة','text'],['original_amount','المبلغ الأصلي (عملة تانية)','text'],
 ['exchange_rate','سعر الصرف','text'],['vendor','الجهة زي ما هي مكتوبة','text'],['card_last4','آخر 4 أرقام','text'],['card_type','نوع البطاقة','text'],['op_code','كود / رقم العملية','text'],
 ['available_balance','الرصيد المتاح أو الحد الباقي','text'],['bank_sender','البنك أو الراسل','text'],['description','البيان','text']];
function messagesHtml(){var xs=M.list&&M.list.captures||[];
 return '<section class="ec-sec" data-ec-part="messages"><div class="ec-sh"><h3>سحوبات من رسايل</h3><button type="button" class="btn" data-ec-msg2>📩 إضافة سحبة من رسالة</button></div>'+
  '<p class="ec-help">رسايل البنك أو صورها اللي اتسجلت من هنا. كل حقل في الرسالة بيتحفظ دايمًا ومعاه النص الكامل. الأصل (النص أو الصورة) بيتحفظ في أرشيف خاص وبيتمسح لوحده بعد '+(M.list?(+M.list.retention_days)+' يوم':'مدة الأرشيف')+(M.list&&M.list.can_edit_retention?' <button type="button" class="btn sm ghost" data-ec-retention>تغيير المدة</button>':'')+'. لو نفس السحبة جت بعدين من الفايل أو الإيميل مش بتتحسب مرتين.</p>'+
  (M.err?'<p class="ec-err">'+esc(M.err)+'</p>':'')+(M.list===null&&!M.err?'<p class="rse-note">جاري التحميل…</p>':'')+
  (xs.length?'<ul class="ec-list ec-msgs">'+xs.map(function(x){return '<li><button type="button" class="ec-msg-row" data-ec-cap="'+esc(x.id)+'"><span>'+ld(x.day||'')+' · '+esc(x.vendor||'')+'</span><span>'+neg(x.amount)+' '+(x.card_last4?chip('بطاقة '+x.card_last4,x.card_last4===((S.data||{}).settings||{}).center_card?'ct':'me'):chip('من غير رقم','g'))+(x.duplicate_confirmed?' '+chip('اتسجلت رغم التشابه','late'):'')+'</span></button></li>';}).join('')+'</ul>':(M.list?'<p class="ec-help">لسه مفيش رسايل اتسجلت.</p>':''))+'</section>';}
function mrpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_expenses_messages',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function fn(body){var c=client();if(!c||!c.functions)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.functions.invoke('ec-message',{body:body})).then(function(r){if(r&&r.error)throw r.error;var x=r&&r.data||{};if(x.error)throw new Error(x.error);return x;});}
function loadMessages(box){return mrpc('list').then(function(l){M.list=l||{captures:[]};M.err='';},function(e){M.err=(e&&e.message)||'تعذر تحميل الرسايل';}).then(function(){var sec=box&&box.querySelector('[data-ec-part="messages"]');if(sec){sec.outerHTML=messagesHtml();wireMessages(box);}});}
function fileB64(file){return new Promise(function(res,rej){var r=new FileReader();r.onload=function(){var v=String(r.result||'');res(v.slice(v.indexOf(',')+1));};r.onerror=function(){rej(new Error('تعذر قراية الصورة'));};r.readAsDataURL(file);});}
function openCapture(box){box=box||d.querySelector('[data-expenses-claims]');
 var body='<p class="rse-intro" data-wide>الزق نص رسالة البنك، أو ارفع صورة الرسالة (تقدر تصوّر أو تلزق أو تسحب الصورة). الشاشة هتقرا كل الحقول وتوريهالك تراجعها قبل ما تتسجل.</p>'+
  '<label data-wide>نص الرسالة<textarea name="text" rows="5" maxlength="20000" placeholder="مثال: تم خصم مبلغ … من بطاقتك المنتهية بـ …"></textarea></label>'+
  '<label data-wide>أو صورة الرسالة<input type="file" name="image" accept="image/jpeg,image/png,image/webp" data-max-mb="8"></label>';
 var root=modal('إضافة سحبة من رسالة',body,async function(v){var inp=root.querySelector('input[name=image]'),file=inp&&inp.files&&inp.files[0],text=String(v.text||'').trim(),req;
   if(file){if(!/^image\/(jpeg|png|webp)$/.test(file.type))throw new Error('الصورة لازم JPG أو PNG أو WEBP');if(file.size>8*1048576)throw new Error('الصورة لازم أقل من 8 ميجا');req={action:'extract',kind:'image',mime:file.type,image_base64:await fileB64(file)};}
   else if(text.length>=8)req={action:'extract',kind:'text',text:text};else throw new Error('الزق نص الرسالة أو اختار صورة');
   root.querySelector('[data-ec-save]').textContent='بيقرا الرسالة…';
   var x;try{x=await fn(req);}finally{var b=root.querySelector('[data-ec-save]');if(b)b.textContent='اقرا الرسالة';}
   setTimeout(function(){reviewCapture(box,x);},0);},'اقرا الرسالة');
 return root;}
function reviewCapture(box,x){var f=x.fields||{},confirm=false,saved=false;
 var warn=(f.is_transaction===false?'<p class="ec-note" data-wide>الرسالة دي شكلها مش عملية بطاقة — راجعها كويس قبل ما تسجّل.</p>':'')+(x.same_file_saved_before?'<p class="ec-note" data-wide>نفس الرسالة / الصورة دي اتسجلت قبل كده.</p>':'');
 var body=warn+FIELDS.map(function(q){return fld(q[0],q[1],q[2],q[0]==='currency'?(f.currency||'EGP'):f[q[0]],q[0]==='date'||q[0]==='amount'||q[0]==='vendor'?'required':'data-opt');}).join('')+
  '<label>نوع العملية<select name="direction" data-ss-off><option value="charge"'+(f.direction==='refund'?'':' selected')+'>سحبة / خصم</option><option value="refund"'+(f.direction==='refund'?' selected':'')+'>استرداد</option></select></label>'+
  '<details data-wide class="ec-raw"><summary>النص الكامل للرسالة</summary><pre dir="auto">'+esc(x.raw_text||'')+'</pre></details>'+
  '<p class="rse-note" data-wide>راجع كل حقل وعدّل لو فيه غلط. «سجّل» بيحفظ السحبة في «السحوبات» (مع كل الحقول والنص الكامل)، وبتترحّل مع أول «دفعة سحوبات» لو تاريخها من يوم البدء.</p>';
 var root=modal('راجع السحبة قبل ما تتسجل',body,async function(v){var r=await mrpc('save',{id:x.id,fields:v,confirm_duplicate:confirm});
   if(r&&r.ok===false&&r.duplicate){confirm=true;var b=root.querySelector('[data-ec-save]');if(b)b.textContent='سجّلها برضه';
    throw new Error('فيه سحبة شبهها متسجلة: '+r.duplicate.map(function(z){return (z.day||'')+' — '+money(z.amount)+' — '+(z.vendor||'')+(z.card?' ('+z.card+')':'')+' من '+({sheet:'الفايل',gmail:'الإيميل',message:'رسالة'}[z.source]||z.source);}).join(' · ')+'. لو متأكد إنها سحبة تانية دوس «سجّلها برضه».');}
   saved=true;toast('السحبة اتسجلت');if(box&&box.isConnected){load(box);}},'سجّل');
 if(!root)return;
 var disc=function(){if(!saved)mrpc('discard',{id:x.id}).catch(function(){});};
 root.querySelector('[data-ec-x]').addEventListener('click',disc);root.querySelector('[data-ec-cancel]').addEventListener('click',disc);
 return root;}
function captureDetails(box,id){var x=(M.list&&M.list.captures||[]).find(function(c){return c.id===id;});if(!x)return;
 var row=function(t,v){return v==null||v===''?'':'<div><span>'+esc(t)+'</span><b>'+esc(v)+'</b></div>';};
 var body='<div class="ec-kv" data-wide>'+row('التاريخ',x.day)+row('الوقت',x.time)+row('المبلغ',x.amount!=null?money(x.amount)+' '+(x.currency||''):'')+row('المبلغ الأصلي',x.original_amount!=null?money(x.original_amount):'')+row('سعر الصرف',x.exchange_rate)+
  row('الجهة',x.vendor)+row('آخر 4 أرقام',x.card_last4)+row('نوع البطاقة',x.card_type)+row('كود العملية',x.op_code)+row('الرصيد المتاح',x.available_balance!=null?money(x.available_balance):'')+row('البنك / الراسل',x.bank_sender)+
  row('النوع',x.direction==='refund'?'استرداد':'سحبة')+row('سجّلها',(x.by||'')+' — '+dt(x.saved_at))+row('الأصل',x.has_original?(x.kind==='image'?'صورة محفوظة':'نص محفوظ'):(x.original_deleted_at?'اتمسح '+dt(x.original_deleted_at):'—'))+'</div>'+
  '<p class="ec-help" data-wide>بصمة الملف الأصلي (SHA-256): <bdi dir="ltr" class="ec-hash">'+esc(x.sha256||'')+'</bdi></p>'+
  '<details data-wide class="ec-raw" open><summary>النص الكامل</summary><pre dir="auto">'+esc(x.raw_text||'')+'</pre></details>'+
  (x.has_original?'<p data-wide><button type="button" class="btn" data-ec-orig>عرض الأصل</button></p>':'');
 var root=modal('تفاصيل السحبة',body,null,null);if(!root)return;
 var ob=root.querySelector('[data-ec-orig]');if(ob)ob.onclick=function(){ob.disabled=true;fn({action:'original',id:id}).then(function(r){ob.disabled=false;if(r.url)w.open(r.url,'_blank','noopener');},function(e){ob.disabled=false;toast((e&&e.message)||'تعذر','error');});};}
function wireMessages(box){
 box.querySelectorAll('[data-ec-msg],[data-ec-msg2]').forEach(function(b){b.onclick=function(){openCapture(box);};});
 box.querySelectorAll('[data-ec-cap]').forEach(function(b){b.onclick=function(){captureDetails(box,b.getAttribute('data-ec-cap'));};});
 var rt=box.querySelector('[data-ec-retention]');if(rt)rt.onclick=function(){var n=w.prompt('الأصل يتمسح بعد كام يوم؟ (البيانات والنص الكامل بيفضلوا دايمًا)',String(M.list&&M.list.retention_days||180));if(!n)return;
  mrpc('retention',{days:+n}).then(function(){toast('اتغيّرت');loadMessages(box);},function(e){toast((e&&e.message)||'تعذر','error');});};
}

/* ---------- PR3: «الإيميلات المربوطة» (read only) ---------- */
var G={data:null,err:''};
var GK={personal:['إيميل محمد (الشخصي)','بيتقرا منه إيصالات Meta وجوجل بس'],center:['إيميل المركز','بيتقرا منه مطالبات المنصات بس (CliniDo وفيزيتا واكشف)']};
var GS={not_linked:['مش مربوط','g'],linked:['مربوط','ok'],paused:['واقف','late'],error:['فيه مشكلة','bad']};
var GKIND={card_charge:['إيصال سحبة','me'],claim:['مطالبة','late'],other:['مش إيصال','g'],error:['ما اتقراش','bad']};
function grpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_expenses_gmail',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function gfn(body){var c=client();if(!c||!c.functions)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.functions.invoke('ec-gmail',{body:body})).then(function(r){if(r&&r.error)throw r.error;var x=r&&r.data||{};if(x.error)throw new Error(x.error);return x;});}
function gmailHtml(){var g=G.data,acc=g&&g.accounts||[],ms=g&&g.messages||[],sa=g&&g.can_manage;
 return '<section class="ec-sec" data-ec-part="gmail"><div class="ec-sh"><h3>الإيميلات المربوطة</h3>'+(g?'<button type="button" class="btn ghost" data-ec-gsync>↻ اقرا الإيميلات دلوقتي</button>':'')+(sa?' <button type="button" class="btn ghost" data-ec-gclient>⚙ إعداد ربط جوجل</button>':'')+'</div>'+
  '<p class="ec-help">قراية بس: الداشبورد مش بيرد ولا بيمسح ولا بيبعت حاجة. من كل إيميل بيتقرا الجهات المحددة بس، والإيصال بيدخل «السحوبات» أو «مطالبات الشركات» لوحده من غير تكرار. الربط والجهات للمالك بس.</p>'+
  (G.err?'<p class="ec-err">'+esc(G.err)+'</p>':'')+(g===null&&!G.err?'<p class="rse-note">جاري التحميل…</p>':'')+
  (acc.length?'<div class="ec-gaccs">'+acc.map(function(a){var k=GK[a.kind]||[a.kind,''],st=GS[a.status]||[a.status,'g'];
   return '<div class="ec-gacc"><b>'+esc(k[0])+'</b> '+chip(st[0],st[1])+'<small>'+esc(k[1])+'</small>'+(a.email?'<small>'+ld(a.email)+'</small>':'')+
    '<small>الجهات: '+esc((a.senders||[]).join('، '))+'</small>'+(a.last_sync_at?'<small>آخر قراية: '+ld(dt(a.last_sync_at))+' · '+(+a.count||0)+' إيميل</small>':'')+(a.last_error?'<small class="ec-err">'+esc(a.last_error)+'</small>':'')+
    (sa?'<div class="ec-gbtns">'+(a.status==='not_linked'?'<button type="button" class="btn btn-primary sm" data-ec-glink="'+a.kind+'">اربط</button>':'<button type="button" class="btn sm" data-ec-glink="'+a.kind+'">اربط تاني</button> <button type="button" class="btn sm" data-ec-gpause="'+a.kind+'" data-on="'+(a.status==='paused'?'0':'1')+'">'+(a.status==='paused'?'كمّل القراية':'وقّف القراية')+'</button> <button type="button" class="btn sm" data-ec-gunlink="'+a.kind+'">افصل</button>')+
     ' <button type="button" class="btn sm ghost" data-ec-gsenders="'+a.kind+'">الجهات</button></div>':'')+'</div>';}).join('')+'</div>':'')+
  (ms.length?'<h4>آخر الإيميلات اللي اتقرت</h4><ul class="ec-list ec-msgs">'+ms.slice(0,60).map(function(m){var k=GKIND[m.kind]||[m.kind,'g'];return '<li><button type="button" class="ec-msg-row" data-ec-gmsg="'+esc(m.id)+'"><span>'+ld(dt(m.sent_at))+' · '+esc(m.subject||'(من غير عنوان)')+'<br><small><bdi dir="auto">'+esc(m.from||'')+'</bdi></small></span><span>'+chip(k[0],k[1])+(+m.rows?' '+chip((+m.rows)+' سطر','ok'):'')+'</span></button></li>';}).join('')+'</ul>':(g?'<p class="ec-help">لسه مفيش إيميلات اتقرت.</p>':''))+'</section>';}
function loadGmail(box){return grpc('list').then(function(x){G.data=x||{accounts:[],messages:[]};G.err='';},function(e){G.err=(e&&e.message)||'تعذر تحميل الإيميلات';}).then(function(){var sec=box&&box.querySelector('[data-ec-part="gmail"]');if(sec){sec.outerHTML=gmailHtml();wireGmail(box);}});}
function gmailMessage(box,id){grpc('message',{id:id}).then(function(m){var x=m.extracted||{},k=GKIND[m.kind]||[m.kind,'g'];var link=((G.data||{}).messages||[]).find(function(z){return z.id===id;});
  var body='<div class="ec-kv" data-wide><div><span>من</span><b>'+esc(m.from)+'</b></div><div><span>التاريخ</span><b>'+ld(dt(m.sent_at))+'</b></div><div><span>العنوان</span><b>'+esc(m.subject)+'</b></div><div><span>النوع</span><b>'+chip(k[0],k[1])+'</b></div></div>'+
   (x.summary?'<p class="ec-help" data-wide>'+esc(x.summary)+'</p>':'')+(m.error?'<p class="ec-err" data-wide>'+esc(m.error)+'</p>':'')+
   '<details data-wide class="ec-raw"><summary>نص الإيميل</summary><pre dir="auto">'+esc(m.raw_text||'')+'</pre></details>'+
   (link&&link.link?'<p data-wide><a class="btn" href="'+esc(link.link)+'" target="_blank" rel="noopener">افتح في جيميل</a></p>':'');
  modal('الإيميل',body,null,null);},function(e){toast((e&&e.message)||'تعذر','error');});}
function wireGmail(box){
 var gs=box.querySelector('[data-ec-gsync]');if(gs)gs.onclick=function(){gs.disabled=true;gs.textContent='بيقرا…';gfn({action:'sync_now'}).then(function(r){var n=(r.gmail||[]).reduce(function(t,a){return t+(+a.read||0);},0);toast('اتقرا '+n+' إيميل جديد');load(box);},function(e){gs.disabled=false;gs.textContent='↻ اقرا الإيميلات دلوقتي';toast((e&&e.message)||'تعذر','error');});};
 box.querySelectorAll('[data-ec-glink]').forEach(function(b){b.onclick=function(){b.disabled=true;gfn({action:'auth_url',kind:b.getAttribute('data-ec-glink'),redirect_uri:backUri()}).then(function(r){w.location.assign(r.url);},function(e){b.disabled=false;toast((e&&e.message)||'تعذر','error');});};});
 box.querySelectorAll('[data-ec-gpause]').forEach(function(b){b.onclick=function(){b.disabled=true;grpc('pause',{kind:b.getAttribute('data-ec-gpause'),on:b.getAttribute('data-on')==='1'}).then(function(){toast('اتغيّر');loadGmail(box);},function(e){b.disabled=false;toast((e&&e.message)||'تعذر','error');});};});
 box.querySelectorAll('[data-ec-gunlink]').forEach(function(b){b.onclick=function(){if(!w.confirm('افصل الإيميل؟ الداشبورد هيبطّل يقرا منه، واللي اتقرا قبل كده بيفضل.'))return;b.disabled=true;grpc('unlink',{kind:b.getAttribute('data-ec-gunlink')}).then(function(){toast('اتفصل');loadGmail(box);},function(e){b.disabled=false;toast((e&&e.message)||'تعذر','error');});};});
 box.querySelectorAll('[data-ec-gsenders]').forEach(function(b){b.onclick=function(){var k=b.getAttribute('data-ec-gsenders'),a=((G.data||{}).accounts||[]).find(function(x){return x.kind===k;})||{};
  modal('الجهات اللي بتتقرا — '+((GK[k]||[k])[0]),'<label data-wide>جهة في كل سطر (جزء من إيميل الراسل، زي facebookmail.com)<textarea name="senders" rows="7" required>'+esc((a.senders||[]).join('\n'))+'</textarea></label><p class="rse-note" data-wide>أي إيميل من جهة مش في القايمة دي مش بيتقرا خالص.</p>',
   async function(v){await grpc('senders',{kind:k,senders:String(v.senders||'').split(/\n+/).map(function(x){return x.trim();}).filter(Boolean)});toast('اتحفظت');loadGmail(box);},'احفظ');};});
 box.querySelectorAll('[data-ec-gmsg]').forEach(function(b){b.onclick=function(){gmailMessage(box,b.getAttribute('data-ec-gmsg'));};});
 var gc=box.querySelector('[data-ec-gclient]');if(gc)gc.onclick=function(){googleClientModal(box);};
}
/* «إعداد ربط جوجل» (main chat 7 / owner 2026-12-04): the owner pastes the Google Client ID / secret here and they go straight into the
   server vault (public.ec_google_client 'set', super admin, write-only). The screen only ever shows «مضبوط ✓» and the last change. */
function gcrpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('ec_google_client',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function googleClientModal(box){gcrpc('status').then(function(st){st=st||{};
  var ok=function(v){return v?chip('مضبوط ✓','ok'):chip('مش مضبوط','late');};
  var body='<p class="ec-help" data-wide>الصق هنا الـ Client ID والـ Client secret اللي جوجل طلّعهم (Google Cloud ← Credentials ← OAuth client). بيتحفظوا في خزنة السيرفر على طول ومحدش يقدر يشوفهم تاني — ولا حتى من هنا. صفحة الرجوع اللي تتكتب في جوجل: <bdi dir="ltr">'+esc(backUri())+'</bdi></p>'+
   '<div class="ec-kv" data-wide><div><span>Client ID</span><b>'+ok(st.client_id_set)+'</b></div><div><span>Client secret</span><b>'+ok(st.client_secret_set)+'</b></div>'+
   (st.updated_at?'<div><span>آخر تعديل</span><b>'+ld(dt(st.updated_at))+(st.updated_by?' · '+esc(st.updated_by):'')+'</b></div>':'')+'</div>'+
   '<label data-wide>Client ID<input name="client_id" dir="ltr" autocomplete="off" spellcheck="false" placeholder="'+(st.client_id_set?'مضبوط — سيبه فاضي لو مش هتغيّره':'….apps.googleusercontent.com')+'"></label>'+
   '<label data-wide>Client secret<input name="client_secret" type="password" dir="ltr" autocomplete="new-password" spellcheck="false" placeholder="'+(st.client_secret_set?'مضبوط — سيبه فاضي لو مش هتغيّره':'الصقه هنا')+'"></label>';
  modal('إعداد ربط جوجل',body,async function(v){await gcrpc('set',{client_id:String(v.client_id||'').trim(),client_secret:String(v.client_secret||'').trim()});toast('اتحفظ في خزنة السيرفر ✓','success');loadGmail(box);},'احفظ في الخزنة');
 },function(e){toast((e&&e.message)||'تعذر','error');});}
function backUri(){var l=w.location||{};return String(l.origin||'')+String(l.pathname||'/');}
(function finishFromGoogle(){var q;try{q=new URLSearchParams(String(w.location&&w.location.search||''));}catch(_){return;}
 var code=q.get('code'),state=q.get('state'),scope=String(q.get('scope')||''),err=q.get('error');if(!state||(scope.indexOf('gmail.readonly')<0&&!err))return;
 var clean=function(){try{w.history.replaceState(null,'',w.location.pathname+(w.location.hash||''));}catch(_){}};
 if(err||!code){clean();setTimeout(function(){toast('الربط اتلغى من صفحة جوجل','error');},1500);return;}
 var tries=0;(function go(){var c=client(),a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;if(!c||!a){if(++tries<40)return setTimeout(go,500);return;}
  clean();gfn({action:'finish',code:code,state:state,redirect_uri:backUri()}).then(function(r){toast(r.message||'اتربط ✓','success');},function(e){toast((e&&e.message)||'تعذر الربط','error');});})();})();
(function backFromGoogle(){var h=String(w.location&&w.location.hash||''),m=h.match(/ec-gmail=(ok|error)&msg=([^&]*)/);if(!m)return;
 setTimeout(function(){toast(decodeURIComponent(m[2]),m[1]==='ok'?'success':'error');try{w.history.replaceState(null,'',w.location.pathname+w.location.search);}catch(_){}},2500);})();

/* ---------- PR4: «التقارير اليومية» (owner / super admin only) ---------- */
var RP={data:null,err:''};
function isSA(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;if(!a)return false;return (a.roles||[a.role]).indexOf('super_admin')>=0;}
function rrpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_expenses_reports',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function hourLabel(h){h=+h;var x=h%12||12;return x+':00 '+(h<12?'الصبح':h<17?'الضهر':'بالليل');}
function reportsHtml(){if(!isSA())return '';var r=RP.data,rs=r&&r.reports||[];
 return '<section class="ec-sec" data-ec-part="reports"><div class="ec-sh"><h3>التقارير اليومية</h3>'+(r?'<div class="ec-sync-btns"><button type="button" class="btn ghost" data-ec-rnow>اعمل تقرير النهارده دلوقتي</button><button type="button" class="btn" data-ec-rtoggle data-on="'+(r.enabled?'0':'1')+'">'+(r.enabled?'وقّف التقرير':'شغّل التقرير')+'</button></div>':'')+'</div>'+
  '<p class="ec-help">كل يوم'+(r?' الساعة '+esc(hourLabel(r.hour)):'')+' السيرفر بيقرا إيميلات آخر 24 ساعة في الإيميلين المربوطين (قراية بس، من غير Spam والعروض والسوشيال) ويكتبلك تقرير: فواتير ومطالبات ومواعيد، رسايل محتاجة رد، تنبيهات Meta وجوجل، وأي حاجة عاجلة. الإيميلات نفسها مش بتتحفظ — التقرير بس. ليك انت بس.</p>'+
  (RP.err?'<p class="ec-err">'+esc(RP.err)+'</p>':'')+(r===null&&!RP.err?'<p class="rse-note">جاري التحميل…</p>':'')+
  (r?'<div class="ec-filters"><label>الساعة <select data-ec-rhour data-ss-off>'+Array.from({length:24},function(_,h){return '<option value="'+h+'"'+(h===+r.hour?' selected':'')+'>'+esc(hourLabel(h))+'</option>';}).join('')+'</select></label>'+(r.enabled?chip('شغّال','ok'):chip('واقف','late'))+(+r.linked?'':' '+chip('مفيش إيميل مربوط لسه','g'))+'</div>':'')+
  (rs.length?'<ul class="ec-list ec-msgs">'+rs.map(function(x){return '<li><button type="button" class="ec-msg-row" data-ec-report="'+esc(x.id)+'"><span>'+ld(x.day)+' · '+esc(x.summary||'')+'</span><span>'+chip((+x.items)+' بند',+x.items?'me':'g')+(x.error?' '+chip('فيه مشكلة','bad'):'')+'</span></button></li>';}).join('')+'</ul>':(r?'<p class="ec-help">لسه مفيش تقارير.</p>':''))+'</section>';}
function loadReports(box){if(!isSA())return Promise.resolve();return rrpc('list').then(function(x){RP.data=x;RP.err='';},function(e){RP.err=(e&&e.message)||'تعذر تحميل التقارير';}).then(function(){var sec=box&&box.querySelector('[data-ec-part="reports"]');if(sec){sec.outerHTML=reportsHtml();wireReports(box);}});}
function openReport(id){return rrpc('get',{id:id}).then(function(r){if(!r)throw new Error('التقرير مش موجود');
  var secs=(r.sections||[]).filter(function(x){return (x.items||[]).length;});
  var body='<p class="rse-intro" data-wide>'+ld(r.report_day)+' — '+esc(r.summary||'')+' <small>('+(+r.mail_count)+' إيميل اتقرا)</small></p>'+(r.error?'<p class="ec-err" data-wide>'+esc(r.error)+'</p>':'')+
   (secs.length?secs.map(function(x){return '<div data-wide class="ec-rsec"><h4>'+esc(x.title)+'</h4><ul class="ec-list">'+x.items.map(function(it){return '<li><span><b>'+esc(it.title)+'</b>'+(it.recorded?' '+chip('اتسجلت','ok'):'')+(it.due_date?' '+chip('الاستحقاق \u200E'+it.due_date+'\u200E','late'):'')+'<br><small>'+esc(it.detail||'')+'</small></span>'+(it.link?'<a class="btn sm" href="'+esc(it.link)+'" target="_blank" rel="noopener">افتح في جيميل</a>':'')+'</li>';}).join('')+'</ul></div>';}).join(''):'<p class="ec-help" data-wide>مفيش حاجة محتاجة انتباهك في التقرير ده.</p>');
  modal('التقرير اليومي — \u200E'+r.report_day+'\u200E',body,null,null,true);},function(e){toast((e&&e.message)||'تعذر','error');});}
function wireReports(box){
 var rn=box.querySelector('[data-ec-rnow]');if(rn)rn.onclick=function(){rn.disabled=true;rn.textContent='بيكتب التقرير…';gfn({action:'report_now'}).then(function(){toast('التقرير اتعمل');loadReports(box);},function(e){rn.disabled=false;rn.textContent='اعمل تقرير النهارده دلوقتي';toast((e&&e.message)||'تعذر','error');});};
 var rt=box.querySelector('[data-ec-rtoggle]');if(rt)rt.onclick=function(){rt.disabled=true;rrpc('settings',{enabled:rt.getAttribute('data-on')==='1'}).then(function(){toast('اتغيّر');loadReports(box);},function(e){rt.disabled=false;toast((e&&e.message)||'تعذر','error');});};
 var rh=box.querySelector('[data-ec-rhour]');if(rh)rh.onchange=function(){rrpc('settings',{hour:+rh.value}).then(function(){toast('الساعة اتغيّرت');loadReports(box);},function(e){toast((e&&e.message)||'تعذر','error');});};
 box.querySelectorAll('[data-ec-report]').forEach(function(b){b.onclick=function(){openReport(b.getAttribute('data-ec-report'));};});
}

function wire(box){
 var q=function(s){return box.querySelector(s);},all=function(s,f){box.querySelectorAll(s).forEach(f);};
 var sb=q('[data-ec-sync]');if(sb)sb.onclick=function(){sync(box,sb);};
 wireMessages(box);
 wireGmail(box);
 wireReports(box);
 var pp=q('[data-ec-pay-partner]');if(pp)pp.onclick=function(){payPartner(box);};
 all('[data-ec-pp-ok]',function(b){b.onclick=function(){b.disabled=true;review(box,'pay_partner_review',b.getAttribute('data-ec-pp-ok'),true);};});
 all('[data-ec-pp-no]',function(b){b.onclick=function(){review(box,'pay_partner_review',b.getAttribute('data-ec-pp-no'),false);};});
 var po=q('[data-ec-post]');if(po)po.onclick=function(){if(!w.confirm('ابعت '+((S.data.post||{}).eligible)+' سحبة للاعتماد بإجمالي '+money((S.data.post||{}).eligible_total)+'؟'))return;po.disabled=true;
  rpc('post_request',{token:uuid()}).then(function(){toast('الدفعة اتبعتت للاعتماد');load(box);},function(e){po.disabled=false;toast((e&&e.message)||'تعذر','error');});};
 all('[data-ec-batch-ok]',function(b){b.onclick=function(){b.disabled=true;review(box,'post_review',b.getAttribute('data-ec-batch-ok'),true);};});
 all('[data-ec-batch-no]',function(b){b.onclick=function(){review(box,'post_review',b.getAttribute('data-ec-batch-no'),false);};});
 all('[data-ec-f]',function(b){b.onclick=function(){S.filter=b.getAttribute('data-ec-f');S.limit=200;rerender(box);};});
 var mo=q('[data-ec-month]');if(mo)mo.onchange=function(){S.month=mo.value;S.limit=200;rerender(box);};
 var qs=q('[data-ec-q]');if(qs)qs.oninput=function(){S.q=qs.value;var pos=qs.selectionStart;rerender(box);var n=box.querySelector('[data-ec-q]');if(n){n.focus();try{n.setSelectionRange(pos,pos);}catch(_){}}};
 var more=q('[data-ec-more]');if(more)more.onclick=function(){S.limit+=200;rerender(box);};
 all('[data-ec-classify]',function(b){b.onclick=function(){classify(box,b.getAttribute('data-ec-classify'));};});
 all('[data-ec-cf]',function(b){b.onclick=function(){S.claimFilter=b.getAttribute('data-ec-cf');rerender(box);};});
 all('[data-ec-audit]',function(b){b.onclick=function(){openAudit(box,b.getAttribute('data-ec-audit'));};});
 all('[data-ec-cp-ok]',function(b){b.onclick=function(){b.disabled=true;review(box,'claim_pay_review',b.getAttribute('data-ec-cp-ok'),true);};});
 all('[data-ec-cp-no]',function(b){b.onclick=function(){review(box,'claim_pay_review',b.getAttribute('data-ec-cp-no'),false);};});
}
function fill(){var box=d.querySelector('[data-expenses-claims]');if(box)load(box);}
var prior=w.SSMPDFinanceControls;
if(prior&&prior.panel){w.SSMPDFinanceControls=Object.assign({},prior,{panel:function(tab,dd,h){if(tab!=='expenses-claims')return prior.panel(tab,dd,h);
 if(!allowedRoles())return '<p class="ec-err">«مصروفات ومطالبات» للمالك والمدير المالي والسوبر أدمن بس.</p>';
 setTimeout(fill,0);return '<div class="rse ec-host" data-expenses-claims><p class="rse-note">جاري التحميل…</p></div>';}});}
w.SSMPDExpensesClaims={load:load,allowed:allowedRoles,openCapture:function(){return openCapture();},openReport:openReport,_t:{panelHtml:panelHtml,auditBody:auditBody,xls:xls,state:S,messages:M}};
})(window,document);
