/* «جرد الخزينة الرئيسية» (owner 2026-11-22 «طبق جرد الخزينة الرئيسية، وخليه زرار او بوكس واضح وسهل الوصول ليه»; server
   20261122200000). A clear box on top of «الخزائن والورديات» (next to the main balance tile) and a task on «شغلي النهارده»:
     * custodian: big «جرد الخزينة الرئيسية» button → counts by denomination → the server closes the open main shift for review and
       opens a new one at once (the main treasury never stops); or «افتح الخزينة الرئيسية» when none is open;
     * everyone allowed to see it: last count (when / by whom / counted vs book / reviewed?), counts waiting for review;
     * reviewer (not the counter): «مراجعة» per waiting count; counts waiting > 24 hours are highlighted (nudge).
   No new money path: count = the existing close; open = the existing open; review = the existing review (maker ≠ checker). */
(function(w,d){
'use strict';
var DEN=['200','100','50','20','10','5','1','0.5','0.25'];
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(v){return window.SSMPDMoney.format(v,{locale:'ar-EG-u-nu-latn'});}
function stamp(v){if(!v)return '—';var t=new Date(v);if(isNaN(t))return '—';return t.toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'2-digit',month:'2-digit'})+' '+t.toLocaleTimeString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit'});}
function uuid(){if(w.crypto&&w.crypto.randomUUID)return w.crypto.randomUUID();return 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g,function(){return (Math.random()*16|0).toString(16);});}
function rpc(name,args){var db=w.SSMPDDb;if(!db||!db.client||typeof db.client.rpc!=='function')return Promise.reject(Error('تعذر الاتصال'));return Promise.resolve(db.client.rpc(name,args||{})).then(function(r){if(!r||r.error)throw (r&&r.error)||Error('تعذر التحميل');return r.data;});}
function errText(e){if(e&&e.hint==='open_main_shift'&&!/افتح وردية/.test(e.message||''))return 'افتح وردية الخزينة الرئيسية باسمك قبل الاستلام';var m=e&&(e.message||e.details)||'';return /[؀-ۿ]/.test(m)?m:'حصلت مشكلة ومقدرناش نكمل — جرّب تاني';}

/* the box */
function html(v){
 if(!v||!v.configured)return '';
 var lc=v.last_count,sh=v.open_shift,pend=Number(v.pending_reviews||0),late=Number(v.overdue_reviews||0),diff=lc?Number(lc.difference||0):0,h=custodyHtml(v.custody);
 h+='<div class="mc-head"><div><b>جرد الخزينة الرئيسية</b><small>'+(sh?'الخزينة مفتوحة من '+esc(stamp(sh.opened_at))+' — المسؤول: '+esc(sh.custodian):'الخزينة الرئيسية مقفولة دلوقتي')+'</small></div>';
 if(v.can_count)h+='<button type="button" class="btn btn-primary mc-big" data-mc-count>جرد الخزينة الرئيسية</button>';
 else if(v.can_open)h+='<button type="button" class="btn btn-primary mc-big" data-mc-open>افتح الخزينة الرئيسية</button>';
 h+='</div><div class="mc-facts">';
 h+='<div class="mc-fact"><span>آخر جرد</span><b>'+(lc?esc(stamp(lc.at)):'لسه مفيش')+'</b>'+(lc?'<small>'+esc(lc.by)+' — معدود '+money(lc.counted)+' · الدفتري '+money(lc.expected)+(diff?' · <span class="mc-diff">فرق '+money(diff)+'</span>':' · مطابق')+'</small>':'')+'</div>';
 h+='<div class="mc-fact'+(pend?' is-wait':'')+(late?' is-late':'')+'"><span>مستني مراجعة</span><b>'+pend+'</b><small>'+(late?late+' من أكتر من 24 ساعة':(pend?'المراجعة على شخص غير اللي عدّ':'كل الجرد اتراجع'))+'</small></div>';
 h+='</div>';
 if(v.can_count)h+='<p class="mc-hint">بتعدّ الفلوس فئة فئة وتدوس حفظ: الوردية القديمة بتتقفل وتروح للمراجعة، ووردية جديدة بتتفتح في نفس اللحظة — الخزينة ما بتقفش.</p>';
 var rev=(v.pending||[]).filter(function(p){return v.can_review&&!p.mine;});
 if(rev.length)h+='<div class="mc-pending"><b>جرد مستني مراجعتك</b>'+rev.map(function(p){var df=Number(p.counted)-Number(p.expected),old=Date.now()-new Date(p.closed_at).getTime()>864e5;
  return '<div class="mc-p'+(old?' is-late':'')+'"><span>'+esc(stamp(p.closed_at))+' — '+esc(p.by)+' — معدود '+money(p.counted)+' · الدفتري '+money(p.expected)+(df?' · فرق '+money(df):' · مطابق')+(old?' · مستني من أكتر من 24 ساعة':'')+'</span><button type="button" class="btn sm" data-mc-review="'+esc(p.id)+'">مراجعة</button></div>';}).join('')+'</div>';
 return h+'<div class="mc-form" data-mc-form hidden></div><p class="mc-status" data-mc-status role="status"></p>';
}
/* x = the book cash of the open main shift (owner 2026-12-23, 20270103800000), shown before counting with the live difference. An older server sends none */
function countForm(x){
 return '<form data-mc-count-form><p>عدّ الفلوس اللي في الخزينة الرئيسية واكتب عدد الأوراق أو القطع لكل فئة.</p><div class="mc-den">'+DEN.map(function(c){return '<label>فئة '+c+' جنيه<input type="number" name="c_'+c.replace('.','_')+'" value="0" min="0" max="9999999" step="1" autocomplete="off" inputmode="numeric"></label>';}).join('')+'</div>'+
  '<p class="mc-total">الإجمالي المعدود: <b data-mc-total>0.00</b> ج.م'+(x!=null?' · المفروض في الخزينة: <b data-mc-expected>'+money(x)+'</b> · الفرق: <b data-mc-diff>'+signed(-x)+'</b>':'')+'</p><label>ملاحظة (اختياري)<input name="note" maxlength="1000" placeholder="مثلاً: جرد آخر اليوم"></label>'+
  '<div class="mc-actions"><button type="submit" class="btn btn-primary">حفظ الجرد</button><button type="button" class="btn" data-mc-cancel>إلغاء</button></div></form>';
}
function reviewForm(id){return '<form data-mc-review-form data-id="'+esc(id)+'"><label>نتيجة المراجعة<input name="note" required minlength="3" maxlength="1000" placeholder="مثلاً: مطابقة بدون فرق"></label><div class="mc-actions"><button type="submit" class="btn btn-primary">حفظ المراجعة</button><button type="button" class="btn" data-mc-cancel>إلغاء</button></div></form>';}
/* «مراجعة» opens a clear window (owner bug 2026-12-07: «لا عارف دا ايه ولا بيفتح» — the inline form opened far below, out of sight):
   what this count is, in plain Arabic, what the review does and does not do, the result note, ✕ / «رجوع» / Esc. Same server call. */
function reviewWindow(p,onSave){
 var old=d.querySelector('[data-mc-rw]');if(old)old.remove();
 var df=Number(p.counted)-Number(p.expected),m=d.createElement('div');m.className='mc-rw-back';m.setAttribute('data-mc-rw','');m.setAttribute('role','dialog');m.setAttribute('aria-modal','true');m.setAttribute('aria-label','مراجعة جرد الخزينة الرئيسية');
 m.innerHTML='<div class="mc-rw"><div class="mc-rw-h"><b>مراجعة جرد الخزينة الرئيسية</b><button type="button" class="btn sm" data-mc-rw-x aria-label="قفل">✕</button></div>'+
  '<p class="mc-rw-what" data-mc-rw-what>ده جرد عمله <b>'+esc(p.by||'')+'</b> يوم '+esc(stamp(p.closed_at))+': عدّ في الخزينة الرئيسية <b>'+money(p.counted)+'</b> ج.م، والمفروض حسب الدفاتر <b>'+money(p.expected)+'</b> ج.م'+
  (df?' — يعني <b class="mc-diff">'+(df<0?'ناقص ':'زيادة ')+money(Math.abs(df))+'</b> ج.م.':' — مطابق.')+'</p>'+
  '<ul class="mc-rw-list"><li>المراجعة معناها إنك شفت الجرد ده واتأكدت منه، وبتكتب النتيجة. هي مش بتغيّر أي رقم ولا بتشيل الفرق.</li>'+
  (df?'<li>الفرق ده اتسجّل لوحده في «فروق الخزينة» وقت الجرد، وبيتقفل من هناك.</li><li>لو الجرد نفسه اتعمل غلط (رقم اتكتب غلط): اكتب كده هنا، وخلي اللي ماسك الخزينة يعيد «جرد الخزينة الرئيسية» بالرقم الصح.</li>':'')+
  '</ul><form data-mc-review-form data-id="'+esc(p.id)+'"><label>نتيجة المراجعة<input name="note" required minlength="3" maxlength="1000" placeholder="مثلاً: اتأكدت والفلوس ناقصة فعلاً / الرقم اتكتب غلط وهيتعاد الجرد"></label>'+
  '<p class="mc-rw-err" data-mc-rw-err role="alert"></p><div class="mc-actions"><button type="submit" class="btn btn-primary">اعتمد المراجعة</button><button type="button" class="btn" data-mc-rw-back>رجوع</button></div></form></div>';
 d.body.appendChild(m);
 function close(){m.remove();d.removeEventListener('keydown',key);}function key(e){if(e.key==='Escape')close();}
 m.querySelector('[data-mc-rw-x]').onclick=close;m.querySelector('[data-mc-rw-back]').onclick=close;m.addEventListener('click',function(e){if(e.target===m)close();});d.addEventListener('keydown',key);
 var f=m.querySelector('form'),inp=f.elements.note;try{inp.focus();}catch(_){}
 f.onsubmit=function(e){e.preventDefault();var note=String(inp.value||'').trim(),er=m.querySelector('[data-mc-rw-err]'),btn=f.querySelector('[type=submit]');
  if(note.length<3){er.textContent='اكتب نتيجة المراجعة (3 حروف على الأقل).';return;}btn.disabled=true;er.textContent='';
  onSave(note).then(function(){close();},function(x){btn.disabled=false;er.textContent=errText(x);});};
 return m;}
function counts(form){var out={},t=0;DEN.forEach(function(c){var n=Math.max(0,Math.floor(Number(form.elements['c_'+c.replace('.','_')].value)||0));out[c]=n;t+=n*Number(c);});return {counts:out,total:Math.round(t*100)/100};}

/* «استلام عهدة الخزينة الرئيسية» (owner 2026-11-30, approved mockup main-custody-handover.html; server 20261130320000
   clinic_finance_main_custody): when the holder (usually the financial manager) is away, the owner / general manager counts the cash and
   takes custody — the holder's main shift is closed with that count and a new one opens in the taker's name; the holder takes it back the
   same way. The previous holder sees what happened until he presses «تمام». */
var REASON={vacation:'أجازة',absent:'مش موجود النهارده',return:'رجوع',other:'سبب تاني'};
function signed(n){n=Number(n||0);return '<bdi dir="ltr">'+(n<0?'−':'')+money(Math.abs(n))+'</bdi>';}
function blind(cu){return !!(cu&&cu.caps&&(cu.caps.blind_receipt===true||cu.caps.accept_counted===true));}
function custodyHtml(cu){
 if(!cu||!cu.configured)return '';var h='',ho=cu.holder,pend=cu.pending||[];
 (cu.taken_from_me||[]).forEach(function(t){h+='<div class="mcu-banner" data-mcu-banner><span><b>'+esc(t.by)+' استلم عهدة الخزينة الرئيسية منك</b><small>'+esc(stamp(t.at))+' · '+esc(REASON[t.reason]||'')+' · معدود '+money(t.counted)+(Number(t.difference)?' · فرق '+signed(t.difference)+' (اتسجّل في فروق الخزينة)':' · مطابق')+'</small></span><button type="button" class="btn sm" data-mcu-seen>تمام</button></div>';});
 if(cu.can_take&&ho)h+='<div class="mcu-take" data-mcu-box><div><b>الخزينة الرئيسية مع '+esc(ho.name)+'</b><small>من '+esc(stamp(ho.since))+' · آخر نشاط '+esc(stamp(ho.last_activity))+' · تسليمات مستنية استلام: '+pend.length+'</small></div><button type="button" class="btn mcu-btn" data-mcu-take>استلم العهدة منه</button></div>';
 var mine=ho&&ho.mine?pend.filter(function(t){return !t.mine;}):[],bl=blind(cu);
 /* P4 blind receipt (owner «موافق» 2026-12-18; server #1571): no sent amount, «عُدّ واستلم» + «استلمت 0», no «ارفض» (none here anyway) */
 if(mine.length)h+='<div class="mcu-pending" data-mcu-pending><b>تسليمات بانتظارك</b>'+mine.map(function(t){return '<div class="mc-p"><span>'+esc(t.from||'موظف')+' — '+(t.end_of_shift?'آخر الوردية':'جزء من الدرج')+'<small>'+esc(t.register||'')+' · '+esc(stamp(t.at))+'</small></span>'+
  (bl?'<span class="mcu-acts"><button type="button" class="btn btn-primary sm" data-mcu-count="'+esc(t.id)+'">عُدّ واستلم</button><button type="button" class="btn sm" data-mcu-zero="'+esc(t.id)+'">استلمت 0</button></span>'
   :'<b><bdi dir="ltr">'+money(t.amount)+'</bdi></b><button type="button" class="btn sm" data-mcu-receive="'+esc(t.id)+'">استلم</button>')+'</div>';}).join('')+
  (bl?'<p class="mc-hint">عُدّ المبلغ المُسلَّم واكتبه؛ يدخل الخزينة الرئيسية ما عددته، وتتولى المراجعة المالية أي فرق. «استلمت 0» إذا لم يصلك مبلغ فعليًا.</p>':'')+'</div>';
 if((cu.log||[]).length)h+='<details class="mcu-log" data-mcu-log><summary>سجل عهدة الخزينة الرئيسية ('+cu.log.length+')</summary><div class="mcu-rows">'+cu.log.map(function(l){return '<div class="mc-p"><span>'+esc(l.from)+' ← '+esc(l.to)+'<small>'+esc(stamp(l.at))+' · '+esc(REASON[l.reason]||'')+(l.note?' · '+esc(l.note):'')+'</small></span><b><bdi dir="ltr">'+money(l.counted)+'</bdi>'+(Number(l.difference)?' <span class="mc-diff">فرق '+signed(l.difference)+'</span>':'')+'</b></div>';}).join('')+'</div></details>';
 return h;
}
function takeForm(cu){var ho=cu.holder||{};
 return '<form data-mcu-take-form><div class="mcu-fh"><b>عدّ الفلوس اللي في الخزينة</b><button type="button" class="btn sm mcu-x" data-mc-cancel aria-label="قفل">✕</button></div>'+
  '<p>عدّ الفلوس اللي قدامك فعلاً فئة فئة. العدّ ده بيقفل وردية '+esc(ho.name||'المسؤول')+' ويفتح الخزينة باسمك.</p><div class="mc-den">'+DEN.map(function(c){return '<label>فئة '+c+' جنيه<input type="number" name="c_'+c.replace('.','_')+'" value="0" min="0" max="9999999" step="1" autocomplete="off" inputmode="numeric"></label>';}).join('')+'</div>'+
  '<p class="mc-total">اللي عدّيته: <b data-mc-total>0.00</b> ج.م'+(cu.expected!=null?' · المفروض في الخزينة: <b>'+money(cu.expected)+'</b> · الفرق: <b data-mcu-diff>'+signed(-cu.expected)+'</b>':'')+'</p>'+
  '<fieldset class="mcu-reasons"><legend>ليه بتستلم؟</legend>'+['vacation','absent','return','other'].map(function(k){return '<label><input type="radio" name="reason" value="'+k+'" required> '+REASON[k]+'</label>';}).join('')+'</fieldset>'+
  '<label>ملاحظة الاستلام<input name="note" maxlength="1000" placeholder="مثلاً: أجازة لحد الخميس"></label>'+
  '<div class="mc-actions"><button type="submit" class="btn btn-primary">استلمت العهدة</button><button type="button" class="btn" data-mc-cancel>رجوع</button></div></form>';}
function custodyRpc(a,p,t){return rpc('clinic_finance_main_custody',{p_action:a,p:p||{},p_token:t||null});}
function mount(box,o){
 o=o||{};if(!box)return Promise.resolve(null);
 return rpc('clinic_finance_main_count_status').then(function(v){
  return custodyRpc('status').then(function(cu){v.custody=cu;return v;},function(){return v;});
 }).then(function(v){
  if(!box.isConnected)return v;if(!v||!v.configured||(!v.is_custodian&&!v.can_review&&!(v.custody&&(v.custody.taken_from_me||[]).length))){box.innerHTML='';box.hidden=true;return v;}
  box.hidden=false;box.innerHTML=html(v);wire(box,v,o);if(M.autoOpen&&v.can_count){M.autoOpen=false;var b=box.querySelector('[data-mc-count]');if(b)b.click();if(box.scrollIntoView)box.scrollIntoView({behavior:'smooth',block:'start'});}return v;
 }).catch(function(){box.innerHTML='';box.hidden=true;return null;});
}
function wire(box,v,o){
 var panel=box.querySelector('[data-mc-form]'),status=box.querySelector('[data-mc-status]');
 function done(msg){status.textContent=msg;panel.hidden=true;panel.innerHTML='';if(o.onDone)o.onDone();else mount(box,o);}
 function cancel(){panel.hidden=true;panel.innerHTML='';}
 var c=box.querySelector('[data-mc-count]');if(c)c.onclick=function(){panel.innerHTML=countForm(v.expected);panel.hidden=false;var f=panel.querySelector('form'),tot=panel.querySelector('[data-mc-total]'),key=uuid();
  var dif=panel.querySelector('[data-mc-diff]');f.addEventListener('input',function(){var t=counts(f).total;tot.textContent=money(t);if(dif)dif.innerHTML=signed(t-Number(v.expected));});panel.querySelector('[data-mc-cancel]').onclick=cancel;
  var first=f.querySelector('input');if(first&&first.focus)first.focus();
  f.onsubmit=function(e){e.preventDefault();var x=counts(f),btn=f.querySelector('[type=submit]');btn.disabled=true;status.textContent='جاري حفظ الجرد…';
   rpc('clinic_finance_main_count',{p_counts:x.counts,p_note:f.elements.note.value||'',p_token:key}).then(function(r){var df=Number(r.difference||0);
    done('اتحفظ الجرد: معدود '+money(r.counted)+' · الدفتري '+money(r.expected)+(df?' · فرق '+money(df)+' (اتسجّل في فروق الخزينة)':' · مطابق')+'. الوردية القديمة راحت للمراجعة ووردية جديدة اتفتحت.');})
   .catch(function(e){btn.disabled=false;status.textContent=errText(e);});};};
 var op=box.querySelector('[data-mc-open]');if(op)op.onclick=function(){op.disabled=true;status.textContent='جاري فتح الخزينة الرئيسية…';
  rpc('clinic_finance_open_shift',{p_register:v.register_id,p_token:uuid()}).then(function(){done('الخزينة الرئيسية اتفتحت.');}).catch(function(e){op.disabled=false;status.textContent=errText(e);});};
 var cu=v.custody||{},tk=box.querySelector('[data-mcu-take]');
 if(tk)tk.onclick=function(){panel.innerHTML=takeForm(cu);panel.hidden=false;var f=panel.querySelector('form'),tot=panel.querySelector('[data-mc-total]'),dif=panel.querySelector('[data-mcu-diff]'),key=uuid();
  panel.querySelectorAll('[data-mc-cancel]').forEach(function(x){x.onclick=cancel;});
  f.addEventListener('input',function(){var t=counts(f).total;tot.textContent=money(t);if(dif)dif.innerHTML=signed(t-Number(cu.expected||0));});
  var first=f.querySelector('input[type=number]');if(first&&first.focus)first.focus();
  f.onsubmit=function(e){e.preventDefault();var x=counts(f),rs=f.querySelector('[name=reason]:checked'),btn=f.querySelector('[type=submit]');
   if(!rs){status.textContent='اختار سبب الاستلام.';return;}btn.disabled=true;status.textContent='جاري استلام العهدة…';
   custodyRpc('take',{counts:x.counts,reason:rs.value,note:f.elements.note.value||''},key).then(function(r){var df=Number(r.difference||0);
    try{document.dispatchEvent(new CustomEvent('swnw:approval-decided',{detail:{from:'main-custody',source:'shift'}}));}catch(_){}
    done('الخزينة الرئيسية بقت معاك. معدود '+money(r.counted)+' · المفروض '+money(r.expected)+(df?' · فرق '+money(df)+' (اتسجّل في فروق الخزينة)':' · مطابق')+'. وردية '+(r.from||'المسؤول')+' راحت للمراجعة.');})
   .catch(function(e){btn.disabled=false;status.textContent=errText(e);});};};
 box.querySelectorAll('[data-mcu-receive]').forEach(function(b){b.onclick=function(){b.disabled=true;status.textContent='جاري الاستلام…';
  rpc('clinic_finance_treasury_command',{p_action:'transfer_review',p_payload:{id:b.getAttribute('data-mcu-receive'),approve:true,note:'استلمت المبلغ في الخزينة الرئيسية'},p_token:uuid()})
   .then(function(){try{document.dispatchEvent(new CustomEvent('swnw:approval-decided',{detail:{from:'main-custody',source:'transfer'}}));}catch(_){}done('اتسجّل الاستلام.');}).catch(function(e){b.disabled=false;status.textContent=errText(e);});};});
 function receive(id,counted,note){return rpc('clinic_finance_treasury_command',{p_action:'transfer_review',p_payload:{id:id,approve:true,counted:counted,note:note||''},p_token:uuid()})
   .then(function(){try{document.dispatchEvent(new CustomEvent('swnw:approval-decided',{detail:{from:'main-custody',source:'transfer'}}));}catch(_){}});}
 function lazy(){return w.SSMPDLazy?(w.SSMPDLazy.css('assets/css/handover-inbox.css?v=h-76ea0e94e269'),w.SSMPDLazy.script(['assets/js/finance/finance-handover-inbox.js?v=h-1bb1b0fe1a4a'])):Promise.resolve();}
 box.querySelectorAll('[data-mcu-count]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-mcu-count'),t=(cu.pending||[]).filter(function(x){return String(x.id)===id;})[0]||{};
  lazy().then(function(){w.SSMPDHandoverInbox.countSheet({title:'استلام تسليم '+(t.from||''),explain:'يدخل الخزينة الرئيسية المبلغ الذي عددته.',submit:function(v,note){return receive(id,v,note).catch(function(e){var x=Error(errText(e));x.hint=e&&e.hint;throw x;});},onError:function(er,el,root){var ob=box.querySelector('[data-mc-open]');if(ob)w.SSMPDHandoverInbox.openShiftButton(el,root,function(){ob.click();},er);},onDone:function(){done('تم تسجيل الاستلام — شكرًا.');}});},function(e){status.textContent=errText(e);});};});
 box.querySelectorAll('[data-mcu-zero]').forEach(function(b){b.onclick=function(){b.disabled=true;status.textContent='جاري الاستلام…';
  receive(b.getAttribute('data-mcu-zero'),0,'').then(function(){done('تم تسجيل الاستلام — شكرًا.');},function(e){b.disabled=false;status.textContent=errText(e);});};});
 var sn=box.querySelector('[data-mcu-seen]');if(sn)sn.onclick=function(){sn.disabled=true;custodyRpc('seen').then(function(){done('');}).catch(function(e){sn.disabled=false;status.textContent=errText(e);});};
 box.querySelectorAll('[data-mc-review]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-mc-review'),p=(v.pending||[]).filter(function(x){return String(x.id)===id;})[0]||{id:id};
  reviewWindow(p,function(note){return rpc('clinic_finance_review_shift',{p_shift:id,p_note:note}).then(function(){try{document.dispatchEvent(new CustomEvent('swnw:approval-decided',{detail:{from:'main-count',source:'shift'}}));}catch(_){}done('اتسجّلت المراجعة.');});});};});
}

/* «شغلي النهارده» task(s) from the same status: custodian → the count task; reviewer → counts waiting (hot after 24h) */
function tasks(v){
 var t=[];if(!v||!v.configured)return t;var pend=Number(v.pending_reviews||0),late=Number(v.overdue_reviews||0),lc=v.last_count;
 if(v.can_count||v.can_open)t.push({title:'جرد الخزينة الرئيسية',count:0,sub:(lc?'آخر جرد '+stamp(lc.at):'لسه مفيش جرد')+(pend?' · '+pend+' مستني مراجعة':''),btn:v.can_open?'افتح الخزينة':'اعمل الجرد',attr:'data-ft-main-count'});
 var cu=v.custody;if(cu&&cu.can_take&&(cu.pending||[]).length)t.push({title:'تسليمات مستنية والخزينة الرئيسية مع '+((cu.holder&&cu.holder.name)||'زميل'),count:cu.pending.length,sub:'لو مش موجود: «استلم العهدة منه» وبعدين استلم التسليمات.',btn:'افتح',attr:'data-ft-main-count'});
 var forMe=(v.pending||[]).filter(function(p){return v.can_review&&!p.mine;}).length;
 if(forMe&&late)t.push({title:'جرد الرئيسية مستني مراجعتك',count:late,sub:'فيه جرد مستني من أكتر من 24 ساعة — راجعه قبل قفل الشهر.',btn:'راجع',attr:'data-ft-main-count'});
 return t;
}
var M={mount:mount,html:html,tasks:tasks,custodyHtml:custodyHtml,reviewWindow:reviewWindow,status:function(){return rpc('clinic_finance_main_count_status');},autoOpen:false,DEN:DEN};
w.SSMPDMainCount=M;
})(window,document);
