/* «عهدة درج الاستقبال المستديمة» — reception side (owner 2026-12-06, mockup docs/ui-references/mockups/reception-drawer-float.html;
   server public.clinic_finance_drawer_float, migration 20261206350000).
   A card on the reception operations screen: the float balance (cash + slips waiting for a refill = the fixed amount),
   «صرف» — ONE button that picks the source and SHOWS it before confirming (owner: the shift's own cash when it can pay,
   otherwise the float), «سلّم العهدة» (count the envelope by denomination → the next cashier confirms), «استلمت العهدة»
   when a handover is waiting for me, and «طلب تعويض». Hooks into the reception decorate chain like drawer-requests.js.
   The existing «مصروفات الوردية» card stays exactly as it is. */
(function(w,d){'use strict';
var BUCKET='shift-expense-receipts',DEN=['200','100','50','20','10','5','1'];
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function dt(iso){try{return new Date(iso).toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'});}catch(_){return '';}}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function call(fn,args){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc(fn,args)).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function rpc(a,p,token){return call('clinic_finance_drawer_float',{p_action:a,p:p||{},p_token:token||null});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function uuid(){return (w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():'10000000-1000-4000-8000-100000000000'.replace(/[018]/g,function(c){return (c^Math.random()*16>>c/4).toString(16);});}
async function upload(file){var c=client();if(!c||!c.storage)throw new Error('تعذر رفع الإيصال');if(!file||!file.size)throw new Error('صوّر الإيصال الأول');if(file.size>8*1024*1024)throw new Error('الصورة أكبر من ٨ ميجا');
 var u=c.auth&&c.auth.getUser?await c.auth.getUser():null,uid=u&&u.data&&u.data.user&&u.data.user.id;if(!uid)throw new Error('سجل الدخول تاني');
 var ext=(String(file.name||'').split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'').slice(0,5)||'jpg',path=uid+'/float-'+Date.now()+'-'+Math.random().toString(36).slice(2,8)+'.'+ext;
 var r=await c.storage.from(BUCKET).upload(path,file,{upsert:false,contentType:file.type||undefined});if(r&&r.error)throw r.error;return path;}

/* where a spend of `amt` will come from — the owner's rule, mirrored by the server */
function source(s,amt){var sh=s.shift||{},fl=s.float||{};amt=+amt||0;if(!(amt>0))return {k:'',msg:'اكتب المبلغ عشان نعرف هيتصرف منين'};
 /* owner 2026-12-24 (mig 20261224130000): 1000 for the whole shift — from the drawer and the float together — without approval; beyond it → approval */
 if(sh.free_left!=null&&+sh.approval_threshold!==0){var cash=+sh.cash||0,free=Math.max(0,+sh.free_left||0),fromShift=cash>=amt&&+sh.allowance>0,big=amt>Math.min(free,(fromShift?+sh.max:+fl.max)||0),
   w1='باقي من غير اعتماد في ورديتك '+money(free)+' ج.م — المبلغ ده هيتبعت للمراجعة';
  if(fromShift)return {k:'shift',msg:big?w1+'، ولما يتعتمد يتصرف من تحصيل ورديتك':'هيتصرف من: تحصيل ورديتك (متاح '+money(Math.min(free,cash))+')'};
  if(cash>=amt)return {k:'',msg:'كاش ورديتك يكفي — مصروفات الوردية مش مفعّلة للخزنة دي، كلّم الحسابات'};
  if(amt<=(+s.balance||0))return {k:'float',msg:'كاش الوردية ('+money(cash)+') مش كفاية — '+(big?w1+'، ولما يتعتمد يتصرف من العهدة':'هيتصرف من: العهدة')+' (متاح '+money(s.balance)+')'};
  return {k:'',msg:'الباقي في العهدة ('+money(s.balance)+') مش كفاية — اطلب تعويض'};}
 var left=Math.max(0,(+sh.allowance||0)-(+sh.spent||0)),shiftCan=Math.min(+sh.max||0,left,+sh.cash||0),
  thr=sh.approval_threshold==null||sh.approval_threshold===''?null:+sh.approval_threshold,over=thr!=null&&amt>thr,
  wait=thr===0?'كل صرف هنا محتاج اعتماد صرف — هيتبعت للمراجعة':'أكتر من '+money(thr)+' ج.م محتاج اعتماد صرف — هيتبعت للمراجعة';
 /* «اعتماد صرف» (owner 2026-12-14, mig 20261214230000): above the threshold the spend waits for approval — from the shift or from the float
    (the float is not refused any more: «ما يترفضش»); nothing leaves until the financial manager / management approves */
 if(sh.shift_id&&+sh.allowance>0&&amt<=shiftCan)return {k:'shift',msg:over?wait+'، ولما يتعتمد يتصرف من تحصيل ورديتك':'هيتصرف من: تحصيل ورديتك (متاح '+money(shiftCan)+')'};
 if((+sh.cash||0)>=amt)return {k:'',msg:'كاش ورديتك يكفي بس المبلغ أكبر من المسموح في «مصروفات الوردية» — اطلبه من الحسابات'};
 var flCan=over?(+s.balance||0):Math.min(+fl.max||0,+s.balance||0);
 if(amt<=flCan)return {k:'float',msg:over?'كاش الوردية ('+money(sh.cash)+') مش كفاية — '+wait+'، ولما يتعتمد يتصرف من العهدة (متاح '+money(s.balance)+')':'كاش الوردية ('+money(sh.cash)+') مش كفاية — هيتصرف من: العهدة (متاح '+money(s.balance)+')'};
 if(!over&&amt>(+fl.max||0))return {k:'',msg:'المبلغ أكبر من حد الصرف من العهدة ('+money(fl.max)+') — اطلبه من الحسابات'};
 return {k:'',msg:'الباقي في العهدة ('+money(s.balance)+') مش كفاية — اطلب تعويض'};}

function moveLine(x){var t=x.kind==='spend'?(x.item_label||'مصروف'):x.kind==='refill'?'تعويض':'تسليم العهدة',
  st=x.kind==='spend'?(x.post_review==='ok'?'اتراجع':x.post_review==='rejected'?'مرفوض':'مستني مراجعة'):x.kind==='refill'?({pending:'مستني الاعتماد',approved:'اتعوّض',rejected:'مرفوض'}[x.status]||x.status):({pending:'مستني التأكيد',received:'استلم '+(x.receiver_name||''),refused:'اترفض'}[x.status]||x.status),
  amt=x.kind==='spend'?'−'+money(x.amount):x.kind==='refill'?'+'+money(x.amount):money(x.amount);
 return '<li><span>'+esc(t)+'<small>'+esc(x.created_name||'')+' · <time dir="ltr">'+esc(dt(x.created_at))+'</time> · '+esc(st)+'</small></span><b dir="ltr">'+amt+'</b></li>';}

function cardHtml(s){var fl=s.float||{},bal=+s.balance||0,spent=+s.spent||0,inc=s.incoming,out=s.outgoing,pr=s.pending_refill;
 return '<section class="rdf-card" data-rdf aria-label="عهدة الدرج"><div class="rdf-head"><h4>'+esc(fl.name||'عهدة الدرج')+'</h4>'+
  '<button type="button" class="btn btn-primary" data-rdf-spend'+(s.can_spend?'':' disabled')+'>− صرف</button></div>'+
  (inc?'<div class="rdf-inc" data-rdf-incoming role="status"><span><b>'+esc(inc.created_name||'')+'</b> بيسلّمك العهدة: معدود <b dir="ltr">'+money(inc.amount)+'</b> · المفروض <b dir="ltr">'+money(inc.expected)+'</b>'+
   (Math.abs(+inc.amount-(+inc.expected))>0.005?' · <em class="rdf-bad">فرق '+money(+inc.amount-(+inc.expected))+'</em>':'')+'</span>'+
   '<button type="button" class="btn btn-primary" data-rdf-receive="'+esc(inc.id)+'">استلمت العهدة</button><button type="button" class="btn ghost" data-rdf-refuse="'+esc(inc.id)+'">رفض</button></div>':'')+
  '<div class="rdf-k"><div><span>كاش في العهدة</span><b dir="ltr">'+money(bal)+'</b></div><div><span>إيصالات مستنية تعويض</span><b dir="ltr">'+money(spent)+'</b></div><div><span>العهدة الثابتة</span><b dir="ltr">'+money(fl.target)+'</b></div></div>'+
  '<p class="rdf-note">العهدة في ظرف لوحدها — مش جزء من تحصيل ورديتك ولا بتتعد معاه.'+(fl.holder_name?' ماسكها دلوقتي: <b>'+esc(fl.holder_name)+'</b>.':'')+'</p>'+
  '<div class="rdf-btns">'+(s.can_count&&!out?'<button type="button" class="btn ghost" data-rdf-count>سلّم العهدة</button>':'')+
  (out?'<span class="rdf-wait">مستني '+esc(out.receiver_name||'')+' يأكد الاستلام</span>':'')+
  (pr?'<span class="rdf-wait">تعويض '+money(pr.amount)+' مستني الاعتماد</span>':(spent>0&&s.can_request_refill?'<button type="button" class="btn ghost" data-rdf-refill>طلب تعويض '+money(spent)+'</button>':''))+'</div>'+
  ((s.pending_spends||[]).length?'<p class="rdf-wait" data-rdf-pending>مستني اعتماد صرف: '+s.pending_spends.map(function(x){return esc(x.item||'')+' <b dir="ltr">'+money(x.amount)+'</b>';}).join(' · ')+' — ما اتصرفش من العهدة لسه.</p>':'')+
  ((s.moves||[]).length?'<ul class="rdf-list">'+s.moves.slice(0,5).map(moveLine).join('')+'</ul>':'')+'</section>';}

function spendModal(c,s,done){var fl=s.float||{};
 var body='<fieldset class="rse-items" data-wide><legend>البند</legend>'+(s.items||[]).map(function(it,i){return '<label class="rse-chip"><input type="radio" name="item" value="'+esc(it.key)+'"'+(i===0?' required':'')+'> '+esc(it.label)+'</label>';}).join('')+'</fieldset>'+
  c.field('amount','مبلغ الصرف (جنيه)','number','','required min="1" step="0.01" inputmode="decimal"')+
  '<label data-wide>سبب الصرف وتفاصيله<input name="reason" required minlength="3" maxlength="300" placeholder="مثلاً: كارت عداد الدور الأول خلص"></label>'+
  '<label data-wide class="rse-up" data-rdf-up>📷 صورة إيصال الصرف (إجباري)<input type="file" name="receipt" accept="image/*,application/pdf" capture="environment"></label>'+
  '<p class="rse-note" data-wide data-rdf-noreceipt hidden>البند ده من غير إيصال — اكتب في السبب لمين وليه (٥ حروف على الأقل).</p>'+
  '<p class="rdf-src" data-wide data-rdf-source role="status">اكتب المبلغ عشان نعرف هيتصرف منين</p>';
 var m=c.modal('صرف',body,async function(v,key){var amt=+v.amount,src=source(s,amt);if(!src.k)throw new Error(src.msg);
   var it=(s.items||[]).filter(function(x){return x.key===v.item;})[0],nr=!!(it&&it.no_receipt);
   if(nr&&String(v.reason||'').trim().length<5)throw new Error('اكتب السبب بالتفصيل (لمين وليه)');
   var path=nr?'':await upload(v.receipt),p={item:v.item,amount:amt,reason:v.reason,receipt_path:path};
   if(src.k==='shift')return call('clinic_finance_shift_expense',{p_action:'spend',p:Object.assign({shift_id:s.shift.shift_id,vendor:'',token:key},p)}).then(function(r){r=r||{};r._src='shift';return r;});
   return rpc('spend',p,key).then(function(r){r=r||{};r._src='float';return r;});},
  function(r){if(r&&r.pending)toast('اتبعت للاعتماد — '+money(r.amount)+' جنيه مستني موافقة المدير المالي أو الإدارة');else toast('اتصرف '+money(r&&r.amount)+' جنيه من '+(r&&r._src==='float'?'العهدة':'تحصيل ورديتك'));if(done)done();});
 var f=(m&&m.querySelector&&m.querySelector('form'))||d.querySelector('.rx-modal form');if(!f)return m;
 var sync=function(){var k=(f.querySelector('input[name=item]:checked')||{}).value,it=(s.items||[]).filter(function(x){return x.key===k;})[0],nr=!!(it&&it.no_receipt),up=f.querySelector('[data-rdf-up]'),inp=up.querySelector('input');
   up.hidden=nr;up.style.display=nr?'none':'';inp.required=!nr;inp.disabled=nr;f.querySelector('[data-rdf-noreceipt]').hidden=!nr;
   var src=source(s,(f.elements.amount||{}).value),out=f.querySelector('[data-rdf-source]');out.textContent=src.msg;out.setAttribute('data-k',src.k||'none');};
 f.addEventListener('change',sync);f.addEventListener('input',sync);sync();return m;}

function countModal(c,s,done){
 var body='<p class="rse-intro" data-wide>عدّ ظرف العهدة لوحده (مش تحصيل الوردية). المفروض يبقى فيه <b dir="ltr">'+money(s.balance)+'</b> كاش + إيصالات <b dir="ltr">'+money(s.spent)+'</b> = <b dir="ltr">'+money((s.float||{}).target)+'</b>.</p>'+
  '<div class="rdf-den" data-wide>'+DEN.map(function(k){return '<label><span dir="ltr">'+k+' ×</span><input name="d'+k+'" type="number" min="0" step="1" inputmode="numeric" value="0"></label>';}).join('')+'</div>'+
  '<p class="rdf-src" data-wide data-rdf-total role="status"></p>'+
  '<label data-wide>اللي هيستلم العهدة<select name="receiver" required><option value="">اختار</option>'+(s.receivers||[]).map(function(a){return '<option value="'+esc(a.id)+'">'+esc(a.name)+'</option>';}).join('')+'</select></label>'+
  '<label data-wide>ملاحظة<input name="note" maxlength="300"></label>';
 var m=c.modal('سلّم العهدة',body,function(v,key){var counts={};DEN.forEach(function(k){counts[k]=Math.max(0,parseInt(v['d'+k],10)||0);});if(!v.receiver)throw new Error('اختار اللي هيستلم');
   return rpc('count',{counts:counts,receiver_id:v.receiver,note:v.note||''},key);},
  function(r){toast(r&&Math.abs(+r.difference)>0.005?'اتسجّل التسليم — فيه فرق '+money(r.difference):'اتسجّل التسليم — مستني التأكيد');if(done)done();});
 var f=(m&&m.querySelector&&m.querySelector('form'))||d.querySelector('.rx-modal form');if(!f)return m;
 var sum=function(){var t=0;DEN.forEach(function(k){t+=(+k)*(Math.max(0,parseInt((f.elements['d'+k]||{}).value,10)||0));});var diff=t-(+s.balance||0),o=f.querySelector('[data-rdf-total]');
   o.textContent='المعدود '+money(t)+' · المفروض '+money(s.balance)+(Math.abs(diff)<0.005?' · مطابق ✓':' · فرق '+money(diff));o.setAttribute('data-k',Math.abs(diff)<0.005?'ok':'bad');};
 f.addEventListener('input',sum);sum();return m;}

function refillModal(c,s,done){var sh=s.shift||{},can=(+sh.cash||0)>=(+s.spent||0);
 var body='<p class="rse-intro" data-wide>التعويض = مجموع الإيصالات من آخر تعويض <b dir="ltr">'+money(s.spent)+'</b> جنيه، فالعهدة ترجع <b dir="ltr">'+money((s.float||{}).target)+'</b>. بيعتمده المدير المالي أو المحاسب (مش إنت).</p>'+
  '<fieldset data-wide><legend>منين</legend>'+
  '<label class="rse-chip"><input type="radio" name="source" value="shift"'+(can?' checked':' disabled')+'> من تحصيل ورديتك (متاح '+money(sh.cash)+')</label>'+
  '<label class="rse-chip"><input type="radio" name="source" value="main"'+(can?'':' checked')+'> من الخزينة الرئيسية</label></fieldset>'+
  '<label data-wide>ملاحظة<input name="note" maxlength="300"></label>';
 return c.modal('طلب تعويض العهدة',body,function(v,key){if(!v.source)throw new Error('اختار المصدر');return rpc('refill_request',{source:v.source,shift_id:v.source==='shift'?sh.shift_id:'',note:v.note||''},key);},
  function(r){toast('اتبعت طلب تعويض '+money(r&&r.amount)+' للاعتماد');if(done)done();});}

function wire(card,c,section,s){var redo=function(){card.remove();decorate(c,section);};
 var on=function(sel,fn){var el=card.querySelector(sel);if(el)el.onclick=function(){fn(el);};};
 on('[data-rdf-spend]',function(){spendModal(c,s,redo);});
 on('[data-rdf-count]',function(){countModal(c,s,redo);});
 on('[data-rdf-refill]',function(){refillModal(c,s,redo);});
 on('[data-rdf-receive]',function(el){el.disabled=true;rpc('receive',{id:el.getAttribute('data-rdf-receive')}).then(function(){toast('استلمت العهدة');redo();},function(e){el.disabled=false;toast(e.message||'تعذر','error');});});
 on('[data-rdf-refuse]',function(el){var why=w.prompt('سبب رفض الاستلام؟');if(!why||why.trim().length<3)return;rpc('refuse',{id:el.getAttribute('data-rdf-refuse'),note:why.trim()}).then(function(){toast('اترفض التسليم','warning');redo();},function(e){toast(e.message||'تعذر','error');});});}

function decorate(c,section){if(!c||!c.host||!c.data||!c.data.workspace||c.data.workspace.mode!=='live')return;if(section&&section!=='operations'&&section!=='appointments')return;
 var host=c.host;if(host.querySelector('[data-rdf]'))return;
 rpc('status',{}).then(function(s){if(!s||!s.float||!(s.shift||s.incoming)||!host.isConnected||host.querySelector('[data-rdf]'))return;
  var wrap=d.createElement('div');wrap.innerHTML=cardHtml(s);var card=wrap.firstElementChild;
  var after=host.querySelector('[data-rse]'),anchor=host.querySelector('.rx-actions')||host.firstElementChild;
  var at=after||anchor,head=at&&at.closest('.rx-header');if(head)after=null;/* .rx-actions sits inside the blue header: the white card goes under it, never in it */
  if(after&&after.parentNode)after.parentNode.insertBefore(card,after.nextSibling);else if(head&&head.parentNode)head.parentNode.insertBefore(card,head.nextSibling);else if(anchor&&anchor.parentNode)anchor.parentNode.insertBefore(card,anchor);else host.prepend(card);
  wire(card,c,section,s);}).catch(function(){});}
w.SSMPDDrawerFloat={decorate:decorate,source:source,cardHtml:cardHtml,spendModal:spendModal,countModal:countModal,refillModal:refillModal};
var se=w.SSMPDShiftExpenses;if(se&&se.decorate&&!se._rdf){var orig=se.decorate;se.decorate=function(c,section){orig(c,section);decorate(c,section);};se._rdf=true;}
})(window,document);
