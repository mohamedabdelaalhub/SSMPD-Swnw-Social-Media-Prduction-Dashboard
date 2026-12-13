/* RCM phase 1b — «تأمين — الموافقة مستنية» on the reception card (owner 2026-12-13 «ابدأ تنفيذ», mock-ups docs/RCM-PHASE1-MOCKS.md
   screens 1 + 2, server 20261213100000_rcm_approval_cases.sql → public.clinic_reception_approval).
   One window per booking (✕ + «رجوع» always): every approval case of the booking with its status badge, the 15-day counter from the day
   the service was performed (day 15 inclusive; grey 0–6, orange 7–11, red 12–15; after day 15 only the red bar «المهلة خلصت — الموافقة
   مش هتتقبل»; before the service «الخدمة لسه ماتنفّذتش — مفيش مهلة»), the temporary cash, who did what (role + name), and only the
   buttons the server accepts for this person:
     reception  — «علّم إيصال كدفع مؤقت» (a receipt of the same patient), «سجّل وصول الموافقة» (approval no + the APPROVED amount or the
                  coverage % + the approval photo), «طلب رد الفرق (تحويل بنكي)», «يفضل رصيد للمريض», «إلغاء الحالة».
     confirmer  — «تأكيد» / «رفض الموافقة» (accountant / financial manager / pre-authorisation officer) — NEVER the person who recorded
                  it (the line «لازم شخص تاني يراجع الموافقة دي» instead).
     customer service / nursing — the status and the counter only, no amounts (the server sends none).
   Hooks: SSMPDReceptionApproval.can(appointment, data) / .open(appointmentId, ctx) / .label(appointment). */
(function(w,d){'use strict';
var STATUS={cash_temporary:['دفع مؤقت — الموافقة مستنية','#F15A22'],recorded:['الموافقة اتسجّلت — مستنية تأكيد','#98A2B3'],
 confirmed:['اتأكدت — مستنية اعتماد المدير المالي','#98A2B3'],approved:['اتحوّلت للجهة','var(--c-positive,#00B0BD)'],rejected_cash:['الجهة رفضت — كاش','#D0402A'],
 late_rejected:['موافقة متأخرة — مرفوضة','#D0402A'],refund_requested:['طلب رد الفرق — مستني الاعتماد','#98A2B3'],refund_approved:['اتعتمد — مستني التحويل البنكي','#F15A22'],
 refunded:['اترد من البنك','var(--c-positive,#00B0BD)'],credit_kept:['الفرق رصيد للمريض','var(--c-positive,#00B0BD)'],cancelled:['اتلغت','#98A2B3']};
var CSS='.apc-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:2000;padding:12px}'+
 '.apc{background:#fff;border-radius:16px;width:min(520px,100%);max-height:92vh;overflow:auto;box-shadow:0 18px 48px rgba(0,0,0,.25);font-size:14px}'+
 '.apc-h{display:flex;align-items:center;gap:8px;padding:12px 14px;border-bottom:1px solid #E4E9F2;position:sticky;top:0;background:#fff;z-index:1}'+
 '.apc-h h3{margin:0;font-size:16px;flex:1;color:#16212E}.apc-x{border:0;background:#F1F4F9;border-radius:10px;width:36px;height:36px;font-size:18px;cursor:pointer}'+
 '.apc-b{padding:12px 14px;display:grid;gap:10px}.apc-card{border:1px solid #E4E9F2;border-radius:12px;padding:10px 12px;display:grid;gap:8px}'+
 '.apc-badge{display:inline-block;color:#fff;border-radius:999px;padding:3px 10px;font-size:12px;font-weight:700}'+
 '.apc-cnt{border-radius:10px;padding:7px 10px;font-size:13px;line-height:1.7}.apc-cnt.g{background:#F2F4F7;color:#475467}.apc-cnt.o{background:#FFF1EA;color:#B8430F}'+
 '.apc-cnt.r{background:#FDECEA;color:#B42318;font-weight:700}.apc-sum{display:grid;grid-template-columns:1fr auto;gap:4px 10px;background:#F6F8FC;border-radius:10px;padding:8px 10px;font-size:13px}'+
 '.apc-sum b{color:#0F369D}.apc-who{font-size:12px;color:#5b6577;line-height:1.7}.apc-acts{display:flex;flex-wrap:wrap;gap:8px}.apc-acts .btn{font-size:13px}'+
 '.apc-note{font-size:12.5px;color:#5b6577;margin:0;line-height:1.7}.apc-f{display:grid;gap:8px}.apc-f label{display:grid;gap:4px;font-size:13px}'+
 '.apc-f input,.apc-f select,.apc-f textarea{font:inherit;padding:8px 10px;border:1px solid #CBD5E1;border-radius:10px}.apc-err{color:#B42318;font-size:13px;margin:0}'+
 '.apc-seg{display:flex;gap:6px}.apc-seg label{display:flex;gap:4px;align-items:center;border:1.5px solid #CBD5E1;border-radius:999px;padding:4px 10px;font-size:12.5px;cursor:pointer}'+
 '.apc-f-foot{display:flex;gap:8px;justify-content:flex-start}.apc-head{display:flex;justify-content:space-between;align-items:center;gap:8px}'+
 '.apc [hidden]{display:none!important}.apc-no{color:#667085;font-size:12px}.apc-svc{font-size:14px;color:#16212E;line-height:1.7}';
function css(){if(d.getElementById('apc-css'))return;var s=d.createElement('style');s.id='apc-css';s.textContent=CSS;(d.head||d.documentElement).appendChild(s);}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return w.SSMPDMoney?w.SSMPDMoney.format(n,{unit:'ج.م'}):String(n);}
function day(iso){if(!iso)return '';try{return new Date(iso+'T12:00:00').toLocaleDateString('ar-EG-u-nu-latn',{day:'numeric',month:'long'});}catch(_){return iso;}}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function uuid(){return (w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():String(Date.now())+Math.random().toString(16).slice(2);}
function rpc(ws,action,payload,token){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));
 return Promise.resolve(c.rpc('clinic_reception_approval',{p_workspace:ws,p_action:action,p_payload:payload||{},p_token:token||null})).then(function(r){if(r&&r.error)throw r.error;return r&&r.data;});}
function rolesOf(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;var l=R&&R.rolesOf&&a?R.rolesOf(a):[];if(a&&a.role&&l.indexOf(a.role)<0)l=l.concat([a.role]);return l;}
function has(r){return rolesOf().indexOf(r)>=0;}
function isReception(){return has('reception')||has('general_manager')||has('super_admin');}
function wsOf(c){return (c&&(c.workspace||(c.data&&c.data.workspace&&c.data.workspace.id)))||null;}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
/* the card item shows only on an insurance booking saved «الموافقة مستنية» (or one that already has a case) */
function can(ap){return !!ap&&ap.payer_kind==='contract'&&!!ap.payer_pending;}
function label(){return '📝 موافقة التأمين (دفع مؤقت)';}
/* the counter (owner q5/q8): days since the service, day 15 inclusive */
function counter(c){if(c.status==='late_rejected'||(c.deadline_passed&&['cash_temporary','recorded'].indexOf(c.status)>=0))
  return '<div class="apc-cnt r" data-apc-expired>المهلة خلصت — الموافقة مش هتتقبل'+(c.performed_on?'<br><small>عدّى 15 يوم على تنفيذ الخدمة (يوم '+esc(day(c.performed_on))+'). المريض بيفضل دافع كاش.</small>':'')+
   (c.late_auth_ref?'<br><small>رقم الموافقة المسجّل للمراجعة: <bdi dir="ltr">'+esc(c.late_auth_ref)+'</bdi></small>':'')+'</div>';
 if(['cash_temporary','recorded','confirmed'].indexOf(c.status)<0)return '';
 if(!c.performed_on)return '<div class="apc-cnt g" data-apc-cnt>الخدمة لسه ماتنفّذتش — مفيش مهلة</div>';
 var p=+c.days_passed,cls=p>=12?'r':p>=7?'o':'g';
 return '<div class="apc-cnt '+cls+'" data-apc-cnt="'+cls+'">عدّى '+p+' أيام من 15 — باقي '+Math.max(0,+c.days_left)+' أيام (آخر يوم لتسجيل الموافقة '+esc(day(c.deadline_on))+')</div>';}
function who(c){var x=[];if(c.recorded)x.push('سجّل: '+esc(c.recorded.role_label)+' — '+esc(c.recorded.name));if(c.confirmed)x.push('أكّد: '+esc(c.confirmed.role_label)+' — '+esc(c.confirmed.name));
 if(c.approved)x.push('اعتمد: '+esc(c.approved.role_label)+' — '+esc(c.approved.name));return x.length?'<p class="apc-who">'+x.join(' · ')+'</p>':'';}
function sum(c){if(c.temp_paid===undefined)return '';var r='<span>اللي دفعه مؤقتاً</span><b>'+money(c.temp_paid)+'</b>';
 if(c.patient_share!=null)r+='<span>سعر العقد</span><span>'+money(c.contract_amount)+'</span><span>حصة الجهة (الموافقة)</span><span>'+money(c.payer_share)+'</span><span>حصة المريض</span><span>'+money(c.patient_share)+'</span>'+
  (c.patient_owes>0?'<span>المريض عليه زيادة</span><b data-apc-owes>'+money(c.patient_owes)+'</b>':'<span>الفرق للمريض</span><b>'+money(Math.max(0,+c.difference_for_patient||0))+'</b>');
 if(['approved','refunded','credit_kept','refund_requested','refund_approved'].indexOf(c.status)>=0&&+c.credit_remaining>0)r+='<span>متاح للرد</span><b>'+money(c.credit_remaining)+'</b>';
 return '<div class="apc-sum">'+r+'</div>';}
function acts(c){var a=[],rec=isReception(),open=['cash_temporary','recorded','confirmed'].indexOf(c.status)>=0;
 if(rec&&c.status==='cash_temporary'&&!c.deadline_passed){a.push(['record','📝 سجّل وصول الموافقة','btn-primary']);a.push(['link','💵 علّم إيصال كدفع مؤقت','']);}
 if(c.status==='recorded'){if(c.can_confirm){a.push(['confirm','تأكيد','btn-primary']);a.push(['reject','رفض الموافقة','btn-danger']);}}
 if(rec&&['approved','refunded','credit_kept'].indexOf(c.status)>=0&&+c.credit_remaining>0){a.push(['refund','طلب رد الفرق (تحويل بنكي)','btn-primary']);if(c.status!=='credit_kept')a.push(['keep','يفضل رصيد للمريض','']);}
 if(rec&&(c.status==='cash_temporary'||c.status==='recorded')&&!c.deadline_passed)a.push(['cancel','إلغاء الحالة','']);
 var h=a.map(function(x){return '<button type="button" class="btn '+x[2]+'" data-apc="'+x[0]+'" data-id="'+esc(c.id)+'">'+esc(x[1])+'</button>';}).join('');
 if(c.status==='recorded'&&!c.can_confirm&&c.recorded&&c.recorded.me)h+='<p class="apc-note" data-apc-second>لازم شخص تاني يراجع الموافقة دي</p>';
 return h?'<div class="apc-acts">'+h+'</div>':'';}
function card(c){var s=STATUS[c.status]||[c.status,'#98A2B3'];
 return '<section class="apc-card" data-case="'+esc(c.id)+'"><div class="apc-head"><span class="apc-badge" style="background:'+s[1]+'">'+esc(s[0])+'</span><small class="apc-no">'+esc(c.case_no||'')+'</small></div>'+
  '<div class="apc-svc">'+(c.file_no?'ملف <bdi dir="ltr">'+esc(c.file_no)+'</bdi> · ':'')+'<b>'+esc(c.service||'الخدمة')+'</b>'+(c.entity_name?' · '+esc(c.entity_name):'')+'</div>'+counter(c)+sum(c)+who(c)+
  (c.closed_reason&&c.status!=='late_rejected'?'<p class="apc-note">السبب: '+esc(c.closed_reason)+'</p>':'')+acts(c)+'</section>';}
/* ---------- the window */
function modal(title,body){css();var b=d.createElement('div');b.className='apc-back';b.setAttribute('data-apc-root','');
 b.innerHTML='<section class="apc" role="dialog" aria-modal="true" aria-label="'+esc(title)+'"><header class="apc-h"><h3>'+esc(title)+'</h3><button type="button" class="apc-x" aria-label="إغلاق" data-apc-close>✕</button></header><div class="apc-b">'+body+'</div></section>';
 function close(){b.remove();d.removeEventListener('keydown',key);}function key(e){if(e.key==='Escape')close();}
 b.addEventListener('click',function(e){if(e.target===b||e.target.closest('[data-apc-close]'))close();});d.addEventListener('keydown',key);d.body.appendChild(b);b._close=close;return b;}
function upload(ws,file){var c=client();if(!c||!c.storage)return Promise.reject(new Error('تعذر الاتصال'));
 return Promise.resolve(c.auth.getUser()).then(function(r){var u=r&&r.data&&r.data.user;if(!u)throw new Error('سجّل دخولك تاني');
  var ext=(String(file.name||'').split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'').slice(0,5)||'jpg',path=u.id+'/'+ws+'/'+uuid()+'.'+ext;
  return Promise.resolve(c.storage.from('booking-discount-cards').upload(path,file,{upsert:false,contentType:file.type||undefined})).then(function(x){if(x&&x.error)throw x.error;return path;});});}
function form(title,inner,okText,onOk,onBack){var root=modal(title,'<form class="apc-f" novalidate>'+inner+'<p class="apc-err" role="alert" data-apc-err></p><div class="apc-f-foot"><button class="btn btn-primary" type="submit" data-apc-ok>'+esc(okText)+'</button><button class="btn" type="button" data-apc-back>← رجوع</button></div></form>');
 var f=root.querySelector('form'),err=root.querySelector('[data-apc-err]'),busy=false;
 root.querySelector('[data-apc-back]').addEventListener('click',function(){root._close();if(onBack)onBack();});
 f.addEventListener('submit',function(e){e.preventDefault();if(busy)return;err.textContent='';busy=true;f.querySelector('[data-apc-ok]').disabled=true;
  Promise.resolve().then(function(){return onOk(f);}).then(function(){root._close();}).catch(function(x){err.textContent=(x&&x.message)||'ماتسجّلش — جرّب تاني';})
  .then(function(){busy=false;var ok=f.querySelector('[data-apc-ok]');if(ok)ok.disabled=false;});});
 return root;}
function open(apId,ctx){ctx=ctx||{};var ws=wsOf(ctx),data=ctx.data||{},ap=(data.appointments||[]).find(function(x){return x.id===apId;})||{id:apId};
 var root=modal('موافقة التأمين — دفع مؤقت','<p class="apc-note" data-apc-loading>جاري التحميل…</p>');
 function reload(){return rpc(ws,'list',{appointment_id:apId}).then(function(r){paint((r&&r.rows)||[]);}).catch(function(e){root.querySelector('.apc-b').innerHTML='<p class="apc-err">ماتحمّلتش — جرّب تاني</p><div class="apc-acts"><button class="btn" type="button" data-apc-retry>جرّب تاني</button></div>';});}
 function paint(rows){var b=root.querySelector('.apc-b');
  b.innerHTML=rows.length?rows.map(card).join(''):'<p class="apc-note">مفيش حالة موافقة على الحجز ده.</p>'+(isReception()&&can(ap)?'<div class="apc-acts"><button type="button" class="btn btn-primary" data-apc="start">ابدأ «دفع مؤقت لحد الموافقة»</button></div>':'');
  b._rows=rows;}
 function find(id){return ((root.querySelector('.apc-b')._rows)||[]).find(function(x){return x.id===id;})||{};}
 function done(m){toast(m);if(ctx.refresh)Promise.resolve(ctx.refresh()).catch(function(){});return reload();}
 root.addEventListener('click',function(e){var t=e.target.closest('[data-apc],[data-apc-retry]');if(!t)return;
  if(t.hasAttribute('data-apc-retry')){reload();return;}
  var a=t.getAttribute('data-apc'),id=t.getAttribute('data-id'),c=find(id);
  if(a==='start'){t.disabled=true;rpc(ws,'start',{appointment_id:apId},uuid()).then(function(){return done('اتبدأت حالة دفع مؤقت ✓');}).catch(function(x){t.disabled=false;toast((x&&x.message)||'تعذر','error');});return;}
  if(a==='record')return recordForm(c);
  if(a==='link')return linkForm(c);
  if(a==='confirm'){t.disabled=true;rpc(ws,'confirm',{case_id:id},uuid()).then(function(){return done('✓ اتأكدت — راحت للمدير المالي للاعتماد');}).catch(function(x){t.disabled=false;toast((x&&x.message)||'تعذر','error');});return;}
  if(a==='reject')return reasonForm('رفض الموافقة','سبب الرفض (إجباري)','رفض الموافقة',function(r){return rpc(ws,'reject',{case_id:id,reason:r},uuid()).then(function(){return done('اترفضت — المريض بيفضل كاش');});});
  if(a==='cancel')return reasonForm('إلغاء الحالة','سبب الإلغاء (إجباري)','إلغاء الحالة',function(r){return rpc(ws,'cancel',{case_id:id,reason:r},uuid()).then(function(){return done('اتلغت الحالة');});});
  if(a==='keep'){t.disabled=true;rpc(ws,'keep_credit',{case_id:id},uuid()).then(function(){return done('✓ الفرق فاضل رصيد للمريض');}).catch(function(x){t.disabled=false;toast((x&&x.message)||'تعذر','error');});return;}
  if(a==='refund')return refundForm(c);});
 function reasonForm(title,lbl,ok,send){form(title,'<label>'+esc(lbl)+'<textarea name="reason" rows="2" maxlength="500" required></textarea></label>',ok,function(f){var r=(f.elements.reason.value||'').trim();if(r.length<3)throw new Error('اكتب السبب');return send(r);});}
 function recordForm(c){var root2=form('وصول موافقة الجهة',counter(c)+
   '<label>رقم موافقة التغطية<input name="auth_ref" maxlength="80" dir="ltr" required></label>'+
   '<div class="apc-seg" role="radiogroup" aria-label="الموافقة بالمبلغ ولا بالنسبة"><label><input type="radio" name="mode" value="amount" checked> الموافقة بالمبلغ</label><label><input type="radio" name="mode" value="pct"> الموافقة بالنسبة ٪</label></div>'+
   '<label data-apc-amount>المبلغ اللي الجهة وافقت عليه (ج.م) — من ورقة الموافقة<input name="approved_amount" type="number" min="0" step="0.01" inputmode="decimal" dir="ltr"></label>'+
   '<label data-apc-pct hidden>نسبة تحمّل الجهة ٪ (0–100)<input name="coverage_percent" type="number" min="0" max="100" step="0.5" inputmode="decimal" dir="ltr"></label>'+
   '<label>صورة الموافقة<input type="file" name="proof" accept="image/*,application/pdf" capture="environment"></label><input type="hidden" name="proof_path"><small class="apc-note" data-apc-up role="status"></small>'+
   '<p class="apc-note">لو الجهة وافقت على أقل من المتوقع، الفرق على المريض ويتحصّل عادي. لو المريض دفع زيادة، الزيادة بتتردّ له بطلب.</p>',
   'سجّل الموافقة',function(f){var E=f.elements,ref=(E.auth_ref.value||'').trim(),pct=E.mode.value==='pct';
    if(ref.length<2)throw new Error('رقم الموافقة قصير');
    if(!E.proof_path.value)throw new Error('ارفع صورة الموافقة');
    var p={case_id:c.id,auth_ref:ref,proof_path:E.proof_path.value};
    if(pct){var v=E.coverage_percent.value;if(v===''||+v<0||+v>100)throw new Error('نسبة الجهة لازم بين 0 و100');p.coverage_percent=v;}
    else{var m=E.approved_amount.value;if(m===''||+m<0)throw new Error('اكتب المبلغ اللي الجهة وافقت عليه');p.approved_amount=m;}
    return rpc(ws,'record',p,uuid()).then(function(r){return done(r&&r.status==='late_rejected'?'موافقة متأخرة — مرفوضة (عدّى 15 يوم)':'✓ اتسجّلت — مستنية تأكيد شخص تاني');});});
  var f=root2.querySelector('form'),up=f.querySelector('[data-apc-up]');
  f.addEventListener('change',function(e){if(e.target.name==='mode'){var pct=f.elements.mode.value==='pct';f.querySelector('[data-apc-pct]').hidden=!pct;f.querySelector('[data-apc-amount]').hidden=pct;}
   if(e.target.name==='proof'){var x=e.target.files&&e.target.files[0];f.elements.proof_path.value='';if(!x)return;if(x.size>8*1024*1024){up.textContent='الصورة أكبر من ٨ ميجا';return;}
    up.textContent='جاري رفع الصورة…';upload(ws,x).then(function(p){f.elements.proof_path.value=p;up.textContent='✓ الصورة جاهزة';}).catch(function(z){up.textContent='الرفع ما نجحش: '+((z&&z.message)||'حاول تاني');});}});}
 function linkForm(c){var pays=((data.payments)||[]).filter(function(p){return p.patient_id===c.patient_id;}).sort(function(a,b){return String(b.created_at).localeCompare(String(a.created_at));}).slice(0,60);
  if(!pays.length){toast('مفيش إيصالات للمريض ده — حصّل الأول من «تحصيل» وبعدين علّمه مؤقت','error');return;}
  form('علّم إيصال كدفع مؤقت','<p class="apc-note">ده مبلغ مؤقت. لما موافقة الجهة توصل بيتحاسب الفرق ويتردّ بطلب.</p><label>الإيصال<select name="payment_id" required>'+
   pays.map(function(p){return '<option value="'+esc(p.id)+'">'+esc((p.receipt_no?'إيصال '+p.receipt_no+' — ':'')+money(p.amount)+' — '+String(p.created_at||'').slice(0,10))+'</option>';}).join('')+'</select></label>',
   'علّمه مؤقت',function(f){return rpc(ws,'link_payment',{case_id:c.id,payment_id:f.elements.payment_id.value},uuid()).then(function(){return done('✓ الإيصال اتعلّم «دفع مؤقت»');});});}
 function refundForm(c){form('طلب رد الفرق — تحويل بنكي','<p class="apc-note">الرد بيتم بتحويل بنكي بس (من غير درج ولا إنستا باي). المدير المالي بيعتمد، والمحاسب بيحوّل ويسجّل رقم التحويل.</p>'+
   '<label>مبلغ الرد (لحد '+esc(money(c.credit_remaining))+')<input name="amount" type="number" min="0.01" step="0.01" max="'+esc(c.credit_remaining)+'" value="'+esc(c.credit_remaining)+'" inputmode="decimal" dir="ltr" required></label>'+
   '<p class="apc-note">طريقة الرد: <b>تحويل بنكي</b></p>','ابعت الطلب',function(f){var v=+f.elements.amount.value;if(!(v>0))throw new Error('اكتب مبلغ الرد');if(v>+c.credit_remaining)throw new Error('المبلغ أكبر من الفرق المتاح');
    return rpc(ws,'request_refund',{case_id:c.id,amount:v},uuid()).then(function(){return done('✓ طلب الرد راح للمدير المالي');});});}
 reload();return root;}
w.SSMPDReceptionApproval={can:can,open:open,label:label,counter:counter,STATUS:STATUS};
})(window,document);
