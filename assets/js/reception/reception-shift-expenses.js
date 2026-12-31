/* «مصروفات الوردية» (owner 2026-11-20, mockup docs/ui-references/mockups/reception-petty-cash.html): every reception shift has
   a fixed spending allowance; the cashier pays small items (tissues, electricity card, water, internet…) from the open shift
   with the reason, amount and a photo of the receipt. Server: public.clinic_finance_shift_expense (20261120230000).
   Reception card: SSMPDShiftExpenses.decorate(context, section). Finance review tab: SSMPDFinanceControls layer 'shift-expenses'. */
(function(w,d){'use strict';
var BUCKET='shift-expense-receipts';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function hm(iso){try{return new Date(iso).toLocaleTimeString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit'});}catch(_){return '';}}
function dt(iso){try{return new Date(iso).toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'});}catch(_){return '';}}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_shift_expense',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
/* «اعتماد صرف» above the threshold (owner 2026-12-14, mig 20261214230000): a spend over status.approval_threshold (1000 by default, the owner's
   setting) is saved PENDING — nothing leaves the drawer until the financial manager / management approves it (never the requester). */
function apRpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_spend_approval',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
/* the server's threshold for THIS shift: the setting for a cashier; 0 for the main treasury / a financial manager / an accountant (owner 2026-12-14:
   «المدير المالي مالوش حد لكن لابد ليه من اعتماد اي صرف يطلع من عنده») — null when the server has no approval step */
function thrOf(s){var t=s&&s.approval_threshold;return t==null||t===''||isNaN(+t)?null:+t;}
function ruleHtml(t){if(t===0)return '<p class="rse-note rse-appr" data-wide data-rse-approval>أي صرف من هنا محتاج اعتماد صرف من شخص تاني (الخزينة الرئيسية والمدير المالي والمحاسب مالهمش حد للمبلغ، بس كل صرف بيتراجع قبل ما يطلع) — هيتبعت للمراجعة.</p>';return t>0?'<p class="rse-note rse-appr" data-wide data-rse-approval>أكتر من <b dir="ltr">'+money(t)+'</b> ج.م محتاج اعتماد صرف — هيتبعت للمراجعة (المدير المالي أو الإدارة)، والفلوس ما تخرجش من الدرج غير بعد الاعتماد.</p>':'';}
/* owner 2026-12-24 (mig 20261224140000): an expense I entered by mistake in my open shift — I undo it myself with a reason (finance/finance-self-fix.js) */
var UNDO=/^اتلغى من اللي سجّله — /;
function undone(x){return x.status==='rejected'&&UNDO.test(x.decision_note||'');}
function selfMine(c){var F=w.SSMPDFixVisitMoney;return F&&F.mine?F.mine(c.workspace).then(function(x){var o={};((x&&x.expenses)||[]).forEach(function(e){o[e.id]=e;});return o;},function(){return {};}):Promise.resolve({});}
function waitTag(x){if(x.status==='pending')return '<em class="rse-wait">مستني اعتماد الصرف</em>';if(x.status==='rejected')return '<em class="rse-bad">'+(undone(x)||/^ألغاه/.test(x.decision_note||'')?'اتلغى':'الصرف اترفض')+'</em>';return '';}
async function upload(file){var c=client();if(!c||!c.storage)throw new Error('تعذر رفع الإيصال');if(!file||!file.size)throw new Error('صوّر الإيصال الأول');if(file.size>8*1024*1024)throw new Error('الصورة أكبر من ٨ ميجا');
 var u=c.auth&&c.auth.getUser?await c.auth.getUser():null,uid=u&&u.data&&u.data.user&&u.data.user.id;if(!uid)throw new Error('سجل الدخول تاني');
 var ext=(String(file.name||'').split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'').slice(0,5)||'jpg',path=uid+'/'+((w.SSMPDUploadBox&&w.SSMPDUploadBox.key(file))||Date.now()+'-'+Math.random().toString(36).slice(2,8)+'.'+ext);
 var r=await c.storage.from(BUCKET).upload(path,file,{upsert:false,contentType:file.type||undefined});if(r&&r.error)throw r.error;return path;}
/* ---------- reception card ---------- */
/* 20261213930000 (owner 2026-12-13 «وردية مريم مفتوحة»): on an intermediate register (status.open_limits) there is no per-spend max and no
   shift allowance — the only limit is the shift's cash; the server still checks it and finance still reviews every spend. */
function openL(s){return !!(s&&s.open_limits);}
/* owner 2026-12-24 (mig 20261224130000): 1000 for the WHOLE shift without approval; the spend that goes beyond it is sent for approval, not refused.
   free_left = what may still leave without approval (null from an older server → the old limits) */
function hasFree(s){return !!(s&&s.free_left!=null&&thrOf(s)!==0);}
function freeOf(s){return openL(s)?Math.max(0,+s.free_left||0):Math.max(0,Math.min(+s.free_left||0,+s.max||0));}
function freeRule(s){return '<p class="rse-note rse-appr" data-wide data-rse-approval>باقي تصرفه في ورديتك من غير اعتماد: <b dir="ltr">'+money(freeOf(s))+'</b> ج.م. أكتر من كده بيتبعت للمراجعة (المدير المالي أو الإدارة)، والفلوس ما تخرجش من الدرج غير بعد الاعتماد.</p>';}
function cardHtml(s,mine){mine=mine||{};var left=openL(s)?Math.max(0,+s.cash||0):hasFree(s)?freeOf(s):Math.max(0,(+s.allowance||0)-(+s.spent||0)),can=hasFree(s)?(+s.cash||0)>0:left>0;
 return '<section class="rse-card" data-rse data-rht-reg="'+esc(s.register)+'" data-rht-allow="'+(+s.allowance||0)+'" data-rht-spent="'+(+s.spent||0)+'" data-rht-left="'+left+'" data-rht-can="'+(can?1:0)+'" aria-label="مصروفات الوردية"><div class="rse-head"><h4>مصروفات الوردية <small>— '+esc(s.register)+'</small></h4>'+
  '<button type="button" class="btn btn-primary" data-rse-spend'+(can?'':' disabled')+'>− صرف من مصروفات الوردية</button></div>'+
  (openL(s)?'<div class="rse-k" data-rse-open><div><span>هامش الوردية</span><b>مفتوح — في حدود نقدية الوردية</b></div><div><span>اتصرف</span><b dir="ltr">'+money(s.spent)+'</b></div><div><span>نقدية الوردية</span><b dir="ltr">'+money(left)+'</b></div></div>':
  '<div class="rse-k"><div><span>هامش الوردية</span><b dir="ltr">'+money(s.allowance)+'</b></div><div><span>اتصرف</span><b dir="ltr">'+money(s.spent)+'</b></div><div><span>باقي</span><b dir="ltr">'+money(left)+'</b></div></div>')+
  ((s.expenses||[]).length?'<ul class="rse-list">'+s.expenses.filter(function(x,i){return i<5||mine[x.id];}).map(function(x){return '<li><time dir="ltr">'+esc(hm(x.at))+'</time><span>'+esc(x.item)+(x.status==='pending'?' <button type="button" class="btn ghost rse-x" data-rse-cancel="'+esc(x.id)+'">إلغاء الطلب</button>':mine[x.id]?' <button type="button" class="btn ghost rse-x" data-rse-undo="'+esc(x.id)+'">إلغاء</button>':'')+(undone(x)?'<small class="rse-why">السبب: '+esc(x.decision_note.replace(UNDO,''))+'. المبلغ رجع لحساب الدرج.</small>':'')+'</span><b dir="ltr">'+money(x.amount)+'</b>'+(waitTag(x)||'')+(waitTag(x)?'':x.post_review==='rejected'?'<em class="rse-bad">مرفوض</em>':x.post_review==='ok'?'<em class="rse-ok">اتراجع</em>':'<em>مستني مراجعة</em>')+'</li>';}).join('')+'</ul>':'')+
  (+s.pending_total>0?'<p class="rse-note rse-appr" data-rse-pending>مستني اعتماد صرف: <b dir="ltr">'+money(s.pending_total)+'</b> جنيه — ما اتخصمش من الدرج لسه.</p>':'')+'</section>';}
/* the picker list (public.clinic_finance_shift_expense 'home_visits'): patient — file · services · nurse */
function homeVisits(sel){if(sel.__hv)return;sel.__hv=1;rpc('home_visits',{}).then(function(list){list=list||[];
  sel.innerHTML='<option value="">'+(list.length?'اختار الزيارة المنزلية':'مفيش زيارات منزلية مفتوحة النهارده')+'</option>'+list.map(function(x){
   return '<option value="'+esc(x.visit_id)+'">🏠 '+esc((x.patient||'')+(x.file_no?' — '+x.file_no:'')+(x.services?' · '+x.services:'')+(x.nurse?' · '+x.nurse:'')+(x.status==='completed'?' · خلصت':''))+'</option>';}).join('');
  if(w.SSMPDSelectSearch&&w.SSMPDSelectSearch.scan)try{w.SSMPDSelectSearch.scan(sel.parentNode);}catch(_){}},function(e){sel.__hv=0;sel.innerHTML='<option value="">تعذر تحميل الزيارات — جرّب تاني</option>';toast(e.message||'تعذر','error');});}
function spendModal(c,s,done){var left=hasFree(s)?freeOf(s):Math.max(0,(+s.allowance||0)-(+s.spent||0)),lim=openL(s)||hasFree(s)?Math.max(0,+s.cash||0):Math.min(+s.max||0,left,+s.cash||0);
 var body=(openL(s)?'<p class="rse-intro" data-wide data-rse-open>'+(thrOf(s)===0?'الخزينة الرئيسية':'خزينة وسيطة')+' — مفيش حد للمصروف الواحد ولا هامش للوردية؛ الحد الوحيد نقدية الوردية <b dir="ltr">'+money(s.cash)+'</b> جنيه</p>':
  '<p class="rse-intro" data-wide>باقي من مصروفات الوردية <b dir="ltr">'+money(left)+'</b> جنيه'+(hasFree(s)?'':' · حد المصروف الواحد <b dir="ltr">'+money(s.max)+'</b>')+' · نقدية الوردية <b dir="ltr">'+money(s.cash)+'</b></p>')+
  '<fieldset class="rse-items" data-wide><legend>البند</legend>'+(s.items||[]).map(function(it,i){return '<label class="rse-chip"><input type="radio" name="item" value="'+esc(it.key)+'"'+(i===0?' required':'')+'> '+esc(it.label)+'</label>';}).join('')+'</fieldset>'+
  /* «🏠 مواصلات زيارة منزلية» (mig 20261215900000): the home visit is required — today's open home visits (+ finished ≤ 12 h) */
  /* a maintenance invoice already recorded on a supplier is paid from there, not booked again as an expense (owner 2026-12-25) */
  '<p class="rse-note rse-sup" data-wide data-rse-supplier hidden role="status">لو الفاتورة متسجلة على مورد، ادفعها من فاتورة مورد</p>'+
  '<label data-wide data-rse-visit hidden>الزيارة المنزلية <em>(إجباري)</em><select name="visit_id" data-searchable aria-label="الزيارة المنزلية"><option value="">جاري تحميل الزيارات المنزلية…</option></select></label>'+
  c.field('amount','المبلغ (جنيه)','number','','required min="1" max="'+lim+'" step="0.01" inputmode="decimal"')+c.field('vendor','اشتريت من مين / المورد','text','','maxlength="120"')+
  '<label data-wide>السبب / التفاصيل<input name="reason" required minlength="3" maxlength="300" placeholder="مثلاً: ٢ كرتونة مناديل + صابون للحمام"></label>'+
  (w.SSMPDUploadBox?w.SSMPDUploadBox.html({name:'receipt',req:true,accept:'image/*,application/pdf',kind:'expense',label:'صورة الفاتورة أو الإيصال (إجباري)',take:'📷 صوّر الفاتورة',wrap:'data-wide data-rse-up data-ub-max="8388608" data-ub-need="صوّر الفاتورة أو الإيصال الأول"'}):
  '<label data-wide class="rse-up" data-rse-up>📷 صورة الفاتورة أو الإيصال (إجباري)<input type="file" name="receipt" accept="image/*,application/pdf" capture="environment" required></label>')+
  (hasFree(s)?freeRule(s):ruleHtml(thrOf(s)))+'<p class="rse-note rse-over" data-wide data-rse-over hidden role="status">المبلغ ده أكبر من اللي ينفع يتصرف من غير اعتماد — هيتبعت للمراجعة الأول ومش هيتخصم من الدرج دلوقتي.</p>'+
  '<p class="rse-note" data-wide data-rse-noreceipt hidden>البند ده من غير إيصال — اكتب في السبب لمين وليه (٥ حروف على الأقل)، والحسابات بتراجعه.</p>'+
  '<p class="rse-note" data-wide data-rse-hvnote hidden>البند ده <b>من غير إيصال</b> (توكتوك / ميكروباص) — اكتب في السبب المشوار ومين أخده. المبلغ بيتخصم من نقدية ورديتك ويتسجّل <b>تكلفة على الزيارة دي</b> (مش على المريض)، والحسابات بتراجعه زي أي مصروف وردية.</p>'+
  '<p class="rse-note" data-wide>المبلغ بيتخصم من نقدية ورديتك على طول، والحسابات بتراجعه بالإيصال.'+(openL(s)||hasFree(s)?'':' لو المبلغ أكبر من المسموح، اطلبه من الحسابات.')+'</p>';
 var m=c.modal('صرف من مصروفات الوردية',body,async function(v,key){var amt=+v.amount;if(!(amt>0))throw new Error('اكتب المبلغ');if(amt>lim)throw new Error(openL(s)||hasFree(s)?'المبلغ أكبر من نقدية الوردية ('+money(lim)+' جنيه)':'المبلغ أكبر من المسموح ('+money(lim)+' جنيه) — اطلبه من الحسابات');
   var it=(s.items||[]).filter(function(x){return x.key===v.item;})[0],nr=!!(it&&it.no_receipt);
   var nv=!!(it&&it.needs_visit);if(nv&&!v.visit_id)throw new Error('اختار الزيارة المنزلية');
   if(nr&&String(v.reason||'').trim().length<5)throw new Error(nv?'اكتب المشوار ومين أخده (٥ حروف على الأقل)':'اكتب السبب بالتفصيل (لمين وليه)');
   var path=nr?'':await upload(v.receipt),pl={shift_id:s.shift_id,item:v.item,amount:amt,vendor:v.vendor||'',reason:v.reason,receipt_path:path,token:key};if(nv)pl.visit_id=v.visit_id;return rpc('spend',pl);},function(r){if(r&&r.pending)toast('اتبعت للاعتماد — '+money(r.amount)+' جنيه مستني موافقة المدير المالي أو الإدارة');else toast('اتصرف '+money(r&&r.amount)+' جنيه من مصروفات الوردية');if(done)done();});
 /* «إكراميات» / «فلوس لله» (no_receipt): no photo field; the reason is the evidence */
 var f=(m&&m.querySelector&&m.querySelector('form'))||d.querySelector('.rx-modal form');
 /* upload-box.js names the photo مصروف-وردية_<item>_<amount>_<dd-mm>_<HH-MM> (owner 2026-11-28) */
 var ub=f&&f.querySelector('[data-rse-up][data-ub]');if(ub){ub.__ubMeta=function(){var k=(f.querySelector('input[name=item]:checked')||{}).value,it=(s.items||[]).filter(function(x){return x.key===k;})[0];return {label:it?it.label:'',fileNo:''};};if(w.SSMPDUploadBox)w.SSMPDUploadBox.bind(ub);}
 if(f&&f.querySelector('[data-rse-up]')){var sync=function(){var k=(f.querySelector('input[name=item]:checked')||{}).value,it=(s.items||[]).filter(function(x){return x.key===k;})[0],nr=!!(it&&it.no_receipt);
   var nv=!!(it&&it.needs_visit),vb=f.querySelector('[data-rse-visit]'),vs=vb&&vb.querySelector('select');
   var up=f.querySelector('[data-rse-up]'),inp=up.querySelector('input[name=receipt]')||up.querySelector('input');up.hidden=nr;up.style.display=nr?'none':'';inp.required=!nr;inp.disabled=nr;f.querySelector('[data-rse-noreceipt]').hidden=!nr||nv;
   f.querySelector('[data-rse-supplier]').hidden=k!=='maintenance';f.querySelector('[data-rse-hvnote]').hidden=!nv;if(vb){vb.hidden=!nv;vs.required=nv;vs.disabled=!nv;if(nv)homeVisits(vs);}};
  f.addEventListener('change',sync);sync();}
 var ov=f&&f.querySelector('[data-rse-over]');if(ov&&thrOf(s)!=null){var hint=function(){ov.hidden=!((+(f.elements.amount||{}).value||0)>(hasFree(s)?freeOf(s):thrOf(s)));};f.addEventListener('input',hint);f.addEventListener('change',hint);hint();}
 return m;}
function decorate(c,section){if(!c||!c.host||!c.data||!c.data.workspace||c.data.workspace.mode!=='live')return;if(section&&section!=='operations'&&section!=='appointments')return;
 var host=c.host;if(host.querySelector('[data-rse]'))return;
 rpc('status',{}).then(function(s){return s&&s.open&&(s.expenses||[]).length?selfMine(c).then(function(m){return [s,m];}):[s,{}];}).then(function(r){var s=r[0],mine=r[1];if(!s||!s.open||!(+s.allowance>0||openL(s))||!host.isConnected||host.querySelector('[data-rse]'))return;
  var anchor=host.querySelector('.rx-actions')||host.firstElementChild;var wrap=d.createElement('div');wrap.innerHTML=cardHtml(s,mine);var card=wrap.firstElementChild;
  var head=anchor&&anchor.closest('.rx-header');/* under the blue header, never in it (white text on white) */
  if(head&&head.parentNode)head.parentNode.insertBefore(card,head.nextSibling);else if(anchor&&anchor.parentNode)anchor.parentNode.insertBefore(card,anchor);else host.prepend(card);
  card.querySelector('[data-rse-spend]').onclick=function(){spendModal(c,s,function(){card.remove();decorate(c,section);});};
  card.querySelectorAll('[data-rse-undo]').forEach(function(b){b.onclick=function(){w.SSMPDFixVisitMoney.selfUi().then(function(u){u.expense(mine[b.getAttribute('data-rse-undo')],c.workspace,function(){card.remove();decorate(c,section);});},function(){toast('تعذر فتح الشاشة، جرّب تاني','error');});};});
  card.querySelectorAll('[data-rse-cancel]').forEach(function(b){b.onclick=function(){b.disabled=true;apRpc('cancel',{id:b.getAttribute('data-rse-cancel')}).then(function(){toast('اتلغى طلب الصرف');card.remove();decorate(c,section);},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});}).catch(function(){});}
/* ---------- finance review tab ---------- */
var state={from:'',to:'',only:'',setOpen:false};
/* help 299 (owner «طبقه» 2026-11-26, mockup docs/ui-references/mockups/shift-expenses-redesign.html): ONE period (the accounting shell's), numbers on top,
   status chips, one card per expense, a plain empty state, the limits behind a button, small sheets (✕) instead of window.prompt().
   Same RPC (clinic_finance_shift_expense list / review / set_limits) and the same payload keys; the status filter stays client-side. */
function shellPeriod(){var f=d.querySelector('.fc-filters');if(f&&f.elements&&f.elements.from&&f.elements.to&&f.elements.from.value&&f.elements.to.value)return {from:f.elements.from.value,to:f.elements.to.value};return {from:state.from,to:state.to};}
function chip(v,label,cur){return '<button type="button" class="rse-chip'+(cur===v?' on':'')+'" data-rse-only="'+v+'" aria-pressed="'+(cur===v?'true':'false')+'">'+label+'</button>';}
function keyOf(e){return e.status==='pending'?'approval':e.status==='rejected'?'declined':(e.post_review||'pending');}
function expenseCard(e,can){if(e.status==='pending'||e.status==='rejected')return approvalCard(e,can);var rv=e.post_review||'pending',stl=rv==='ok'?'<span class="rse-st ok">اتراجع ✓'+(e.reviewed_by?' — '+esc(e.reviewed_by):'')+'</span>':rv==='rejected'?'<span class="rse-st bad">مرفوض'+(e.review_note?' — «'+esc(e.review_note)+'»':'')+'</span>':'<span class="rse-st w">مستني مراجعة</span>';
 var act=(rv==='pending'&&can&&!e.own?'<button type="button" class="btn btn-primary" data-rse-ok="'+esc(e.id)+'">اتراجع ✓</button><button type="button" class="btn" data-rse-no="'+esc(e.id)+'" data-r="'+esc(e.reason||'')+'">رفض</button>':'')+(e.receipt&&e.receipt!=='no-receipt'?'<button type="button" class="btn" data-rse-file="'+esc(e.receipt)+'">الإيصال</button>':'');
 return '<article class="rse-ex"><div class="rse-ex-top"><b>'+esc(e.reason)+'</b><span class="rse-amt"><span dir="ltr">'+money(e.amount)+'</span> ج.م</span></div>'+(e.visit?'<small class="rse-hv" data-rse-hv>🏠 الزيارة: '+esc((e.visit.patient||'')+(e.visit.file_no?' — '+e.visit.file_no:''))+' · من غير إيصال</small>':'')+'<small>'+esc(e.register)+(e.by?' · '+esc(e.by):'')+' · <span dir="ltr">'+esc(dt(e.at))+'</span>'+(e.vendor?' · '+esc(e.vendor):'')+(e.receipt&&e.receipt!=='no-receipt'?'':' · من غير إيصال')+'</small>'+stl+(act?'<div class="rse-ex-act">'+act+'</div>':'')+'</article>';}
function approvalCard(e,can){var pend=e.status==='pending',cx=/^ألغاه/.test(e.decision_note||'')||undone(e),
  stl=pend?'<span class="rse-st w" data-rse-appr-st>مستني اعتماد الصرف — ما اتصرفش لسه</span>':'<span class="rse-st bad">'+(undone(e)?'اتلغى من اللي سجّله — «'+esc(e.decision_note.replace(UNDO,''))+'»، والمبلغ رجع لحساب الدرج':cx?'اتلغى من صاحب الطلب':'الصرف اترفض'+(e.decision_note?' — «'+esc(e.decision_note)+'»':''))+'</span>',
  act=(pend&&can&&!e.own?'<button type="button" class="btn btn-primary" data-rse-approve="'+esc(e.id)+'">اعتماد الصرف</button><button type="button" class="btn" data-rse-decline="'+esc(e.id)+'" data-r="'+esc(e.reason||'')+'">رفض</button>':'')+(e.receipt&&e.receipt!=='no-receipt'?'<button type="button" class="btn" data-rse-file="'+esc(e.receipt)+'">الإيصال</button>':'');
 return '<article class="rse-ex'+(pend?' rse-ex-wait':'')+'" data-rse-appr="'+esc(e.id)+'"><div class="rse-ex-top"><b>'+esc(e.reason)+'</b><span class="rse-amt"><span dir="ltr">'+money(e.amount)+'</span> ج.م</span></div>'+(e.visit?'<small class="rse-hv" data-rse-hv>🏠 الزيارة: '+esc((e.visit.patient||'')+(e.visit.file_no?' — '+e.visit.file_no:''))+' · من غير إيصال</small>':'')+'<small>'+esc(e.register)+(e.by?' · '+esc(e.by):'')+' · <span dir="ltr">'+esc(dt(e.at))+'</span>'+(e.vendor?' · '+esc(e.vendor):'')+'</small>'+stl+(act?'<div class="rse-ex-act">'+act+'</div>':'')+'</article>';}
function panelHtml(x){var can=!!x.can_review,all=x.expenses||[],list=all.filter(function(e){return !state.only||keyOf(e)===state.only;}),appr=all.filter(function(e){return e.status==='pending'&&(!can||!e.own);}).length,thr=+x.approval_threshold||0;
 var tot=all.reduce(function(a,e){return a+(e.status==='pending'||e.status==='rejected'?0:(+e.amount||0));},0),pend=all.filter(function(e){return keyOf(e)==='pending'&&(!can||!e.own);}).length,per=shellPeriod();
 var regs=(x.registers||[]).filter(function(r){return r.kind!=='main';});
 return '<p class="rse-period">الفترة: <b>من <bdi dir="ltr">'+esc(per.from||x.from||'')+'</bdi> إلى <bdi dir="ltr">'+esc(per.to||x.to||'')+'</bdi></b> — بتتغيّر من شريط الفترة اللي فوق</p>'+
  '<div class="rse-kpis"'+(thr?' data-n="4"':'')+'><div class="rse-kpi"><span>عدد المصروفات</span><b dir="ltr">'+all.length+'</b></div><div class="rse-kpi"><span>الإجمالي</span><b><bdi dir="ltr">'+money(tot)+'</bdi> ج.م</b></div><div class="rse-kpi'+(pend?' need':'')+'"><span>'+(can?'مستني مراجعتك':'مستني مراجعة')+'</span><b dir="ltr">'+pend+'</b></div>'+(thr?'<div class="rse-kpi'+(appr?' need':'')+'" data-rse-kpi-appr><span>مستني اعتماد صرف</span><b dir="ltr">'+appr+'</b></div>':'')+'</div>'+
  (thr?'<p class="rse-note rse-appr" data-rse-approval>أكتر من <b dir="ltr">'+money(thr)+'</b> ج.م من درج كاشير محتاج اعتماد صرف قبل ما يتصرف، وأي صرف من الخزينة الرئيسية أو من المدير المالي أو المحاسب محتاج اعتماد مهما كان المبلغ — بيظهر هنا وفي «طلبات مستنية موافقتك»، واللي طلبه ما يعتمدهوش.</p>':'')+
  '<p class="rse-note">مصروفات صغيرة صرفها الاستقبال من ورديته في حدود هامش الوردية، كل واحد بإيصاله. الرفض علامة للمتابعة بس ومش بيرجّع الفلوس.</p>'+
  '<div class="rse-chips" role="group" aria-label="الحالة">'+chip('','الكل',state.only)+(thr?chip('approval','مستني اعتماد صرف',state.only):'')+chip('pending','مستني مراجعة',state.only)+chip('ok','اتراجع',state.only)+chip('rejected','مرفوض',state.only)+(thr?chip('declined','الصرف اترفض',state.only):'')+'</div>'+
  (list.length?'<div class="rse-cards">'+list.map(function(e){return expenseCard(e,can);}).join('')+'</div>':'<div class="rse-empty"><b>'+(all.length?'مفيش مصروفات بالحالة دي':'مفيش مصروفات في الفترة دي')+'</b><span>'+(all.length?'جرّب حالة تانية من فوق.':'غيّر الفترة من الشريط اللي فوق لو عايز تشوف أيام تانية.')+'</span></div>')+
  (can?'<button type="button" class="rse-ah'+(state.setOpen?' open':'')+'" data-rse-set aria-expanded="'+(state.setOpen?'true':'false')+'"><b>هامش الصرف لكل خزينة</b><span aria-hidden="true">'+(state.setOpen?'⌃':'⌄')+'</span></button>'+
   '<div class="rse-set" data-rse-setbody'+(state.setOpen?'':' hidden')+'>'+regs.map(function(r){return '<div class="rse-srow"><span><b>'+esc(r.name)+'</b><small>هامش الوردية <span dir="ltr">'+money(r.allowance)+'</span> ج.م · حد المصروف الواحد <span dir="ltr">'+money(r.max)+'</span> ج.م</small></span><button type="button" class="btn" data-rse-lim="'+esc(r.id)+'" data-n="'+esc(r.name)+'" data-a="'+esc(r.allowance)+'" data-m="'+esc(r.max)+'">تعديل</button></div>';}).join('')+
   (thr?'<div class="rse-srow" data-rse-thr-row><span><b>حد اعتماد الصرف</b><small>أي مصروف أكبر من <span dir="ltr">'+money(thr)+'</span> ج.م بيستنى اعتماد صرف قبل ما يتصرف — من أي خزينة</small></span>'+(x.can_set_threshold?'<button type="button" class="btn" data-rse-thr="'+esc(thr)+'">تعديل</button>':'<small>بيعدّله المالك بس</small>')+'</div>':'')+
   '<p class="rse-note">الهامش = أقصى إجمالي للكاشير في الوردية الواحدة. صفر في أي رقم = كارت المصروفات مقفول للخزينة دي. التعديل بيسري على المصروفات الجاية.</p></div>':'');}
function paint(box){var x=box._x||{};box.innerHTML=panelHtml(x);wire(box,x);}
function load(box){box.setAttribute('aria-busy','true');var per=shellPeriod();state.from=per.from;state.to=per.to;return rpc('list',{from:state.from,to:state.to}).then(function(x){box.removeAttribute('aria-busy');box._x=x||{};paint(box);})
 .catch(function(e){box.removeAttribute('aria-busy');box.innerHTML='<p class="rse-bad" role="alert">'+esc(e&&e.message||'تعذر تحميل مصروفات الورديات')+'</p>';});}
function sheet(title,body,save,after){var FC=w.SSMPDFinanceCash,h=FC&&FC.helpers;if(h&&typeof h.modal==='function'){h.modal(title,body,save,after);return true;}return false;}
function wire(box,x){box.querySelectorAll('[data-rse-only]').forEach(function(b){b.onclick=function(){state.only=b.getAttribute('data-rse-only');paint(box);};});
 var sb=box.querySelector('[data-rse-set]');if(sb)sb.onclick=function(){state.setOpen=!state.setOpen;paint(box);};
 box.querySelectorAll('[data-rse-ok]').forEach(function(b){b.onclick=function(){b.disabled=true;rpc('review',{id:b.getAttribute('data-rse-ok'),ok:true}).then(function(){load(box);},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-rse-no]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-rse-no'),why=b.getAttribute('data-r')||'';
  if(sheet('رفض مصروف «'+why+'»','<label class="fc-field">سبب الرفض (٣ حروف على الأقل)<input name="note" type="text" required minlength="3" maxlength="300" autocomplete="off"></label><p class="rse-note">الرفض علامة للمتابعة بس — الفلوس والقيد مابيتغيروش.</p>',function(v){var n=String(v.note||'').trim();if(n.length<3)throw new Error('اكتب سبب الرفض (٣ حروف على الأقل)');return rpc('review',{id:id,ok:false,note:n});},function(){return load(box);}))return;
  var n=w.prompt('سبب الرفض؟');if(!n||n.trim().length<3)return;rpc('review',{id:id,ok:false,note:n.trim()}).then(function(){load(box);},function(e){toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-rse-approve]').forEach(function(b){b.onclick=function(){b.disabled=true;apRpc('approve',{id:b.getAttribute('data-rse-approve')}).then(function(){toast('اتعتمد الصرف — المبلغ اتخصم من الوردية');load(box);},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-rse-decline]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-rse-decline'),why=b.getAttribute('data-r')||'';
  if(sheet('رفض طلب صرف «'+why+'»','<label class="fc-field">سبب رفض الصرف (٣ حروف على الأقل)<input name="note" type="text" required minlength="3" maxlength="300" autocomplete="off"></label><p class="rse-note">الرفض بيقفل الطلب — مفيش فلوس اتصرفت، والكاشير بيشوف السبب.</p>',function(v){var n=String(v.note||'').trim();if(n.length<3)throw new Error('اكتب سبب الرفض (٣ حروف على الأقل)');return apRpc('reject',{id:id,note:n});},function(){return load(box);}))return;
  var n=w.prompt('سبب رفض الصرف؟');if(!n||n.trim().length<3)return;apRpc('reject',{id:id,note:n.trim()}).then(function(){load(box);},function(e){toast(e.message||'تعذر','error');});};});
 var tb=box.querySelector('[data-rse-thr]');if(tb)tb.onclick=function(){var t0=tb.getAttribute('data-rse-thr');
  if(sheet('حد اعتماد الصرف','<label class="fc-field">حد اعتماد الصرف (ج.م)<input name="threshold" type="number" min="1" step="0.01" inputmode="decimal" required value="'+esc(t0)+'"></label><p class="rse-note">أي مصروف وردية أكبر من الرقم ده بيستنى اعتماد المدير المالي أو الإدارة قبل ما يتصرف. اللي أقل منه أو قده بيتصرف على طول زي ما هو.</p>',function(v){return apRpc('set_threshold',{threshold:+v.threshold});},function(){toast('اتحفظ حد اعتماد الصرف');return load(box);}))return;
  var t=w.prompt('حد اعتماد الصرف (جنيه)؟',t0);if(t==null)return;apRpc('set_threshold',{threshold:+t}).then(function(){toast('اتحفظ');load(box);},function(e){toast(e.message||'تعذر','error');});};
 box.querySelectorAll('[data-rse-lim]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-rse-lim'),nm=b.getAttribute('data-n')||'',a0=b.getAttribute('data-a'),m0=b.getAttribute('data-m');
  if(sheet('تعديل هامش '+nm,'<label class="fc-field">هامش مصروفات الوردية (ج.م)<input name="allowance" type="number" min="0" step="0.01" inputmode="decimal" required value="'+esc(a0)+'"></label><label class="fc-field">حد المصروف الواحد (ج.م)<input name="max" type="number" min="0" step="0.01" inputmode="decimal" required value="'+esc(m0)+'"></label>',function(v){return rpc('set_limits',{register_id:id,allowance:+v.allowance,max:+v.max});},function(){toast('اتحفظ');return load(box);}))return;
  var a=w.prompt('هامش مصروفات الوردية (جنيه)؟',a0);if(a==null)return;var m=w.prompt('حد المصروف الواحد (جنيه)؟',m0);if(m==null)return;
  rpc('set_limits',{register_id:id,allowance:+a,max:+m}).then(function(){toast('اتحفظ');load(box);},function(e){toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-rse-file]').forEach(function(b){b.onclick=async function(){try{var c=client(),r=await c.storage.from(BUCKET).createSignedUrl(b.getAttribute('data-rse-file'),300);if(r.error)throw r.error;w.open(r.data.signedUrl,'_blank','noopener');}catch(e){toast(e.message||'تعذر فتح الإيصال','error');}};});}
var prior=w.SSMPDFinanceControls;
if(prior){var fill=function(){d.querySelectorAll('[data-shift-expenses]:not([data-ready])').forEach(function(b){b.setAttribute('data-ready','');load(b);});};
 w.SSMPDFinanceControls={panel:function(tab,dd,h){if(tab!=='shift-expenses')return prior.panel(tab,dd,h);setTimeout(fill,0);return '<div class="rse" data-shift-expenses><p class="rse-note">جاري التحميل…</p></div>';},act:prior.act,due:prior.due,ledger:prior.ledger};}
w.SSMPDShiftExpenses={decorate:decorate,load:load,state:state,_t:{cardHtml:cardHtml,panelHtml:panelHtml,approvalCard:approvalCard}};
})(window,document);
