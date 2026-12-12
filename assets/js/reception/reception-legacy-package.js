/* «باكج مدفوع قبل السيستم» (owner 2026-11-23 «طبقه» on docs/ui-references/mockups/legacy-package.html; server 20261123110000).
   1) Patient row «باكج مدفوع قبل السيستم» (reception, live): name, paid on (before today), services × sessions × amount, old receipt
      → 'legacy_package_request' (pending; no cash today).
   2) Approvals card on the reception screen for super admin / financial manager: «اعتمد» / «ارفض (بسبب)»
      → public.clinic_reception_legacy_package_review (never the requester).
   3) Visit card ⋯ «خصم من باكج المريض»: a not-yet-paid service of the visit (ordered, or executed and unpaid) uses a package session
      → 'order_use_package'; the patient pays 0.
   Hooks: SSMPDLegacyPackage.openRequest(patientId, c), approvals(host, c), canUse(ap, data), openUse(apId, c). */
(function(w){'use strict';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){if(window.SSMPDMoneyHidden&&!(Number(n)>0||Number(n)<0))return '—';return Number(n||0).toLocaleString('en-US',{minimumFractionDigits:0,maximumFractionDigits:2})+' ج.م';}
function num(n){return Number(n||0).toLocaleString('en-US',{maximumFractionDigits:0});}
function r2(n){return Math.round(n*100)/100;}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(n,a){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc(n,a)).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});}
function cairoDay(dt){return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(dt||new Date());}
function svcOptions(d){return (d.services||[]).filter(function(s){return s.active!==false;}).map(function(s){return '<option value="'+esc(s.id)+'" data-code="'+esc(s.code||'')+'">'+esc(s.name)+(s.department?' — '+esc(s.department):'')+'</option>';}).join('');}
function lineHtml(d){return '<div class="rlp-line" data-rlp-line><label class="rlp-f rlp-svc">الخدمة<select name="rlp_service" data-service-select required><option value="">اختار الخدمة</option>'+svcOptions(d)+'</select></label>'+
 '<label class="rlp-f">جلسات<input name="rlp_sessions" type="number" min="1" max="50" step="1" inputmode="numeric" dir="ltr" required></label>'+
 '<label class="rlp-f">قيمة الخدمة في الباكج<input name="rlp_amount" type="number" min="1" step="0.01" inputmode="decimal" dir="ltr" required></label>'+
 '<button type="button" class="btn rlp-x" data-rlp-del aria-label="شيل الخدمة">×</button></div>';}
/* 1) register */
function openRequest(patientId,c){var d=c.data||{},p=(d.patients||[]).find(function(x){return x.id===patientId;})||{};
 var yday=cairoDay(new Date(Date.now()-864e5));
 var body='<p class="rlp-note" data-wide>'+esc(p.name||'')+(p.file_no?' — '+esc(p.file_no):'')+'</p>'+
  '<label>اسم الباكج<input name="rlp_name" maxlength="120" required placeholder="مثلاً ليزر نص إيد + منطقة تانية"></label>'+
  '<label>دفع يوم<input name="rlp_paid_on" type="date" max="'+yday+'" required></label>'+
  '<div class="rlp-lines" data-wide data-rlp-lines>'+lineHtml(d)+'</div>'+
  '<button type="button" class="btn rlp-add" data-wide data-rlp-add>+ خدمة تانية</button>'+
  '<label data-wide>رقم الإيصال القديم أو صورته (لو موجود)<input name="rlp_receipt" maxlength="200"></label>'+
  /* owner 2026-11-27 «موافق على المدفوع والباقي في الباكج القديم» (mig 20261127290000, help 345) */
  '<label data-wide>المدفوع قبل كده في السيستم القديم (لو اتدفع كله سيبها فاضية)<input name="rlp_paid_before" type="number" min="0.01" step="0.01" inputmode="decimal" dir="ltr" placeholder="مثلاً 2000"></label>'+
  '<div class="rlp-sum" data-wide data-rlp-sum></div><p class="rlp-note" data-wide>المدفوع قبل كده مش بيدخل الخزينة النهارده. لو فيه باقي، بيبقى فاتورة على الباكج تتحصّل عادي («تحصيل») أو من «استخدام رصيد المريض». الطلب بيروح للسوبر أدمن أو المدير المالي يعتمده.</p>';
 var root=c.modal('باكج مدفوع قبل السيستم',body,function(){var f=root.querySelector('form'),lines=collect(f);
   if(!lines.length)throw new Error('اختار خدمة واحدة على الأقل');var total=r2(lines.reduce(function(t,l){return t+l.amount;},0));
   var pbv=String(f.elements.rlp_paid_before.value||'').trim(),pb=pbv===''?total:r2(+pbv);
   if(pbv!==''&&!(pb>0))throw new Error('المدفوع قبل كده لازم يبقى أكبر من صفر');if(pb>total)throw new Error('المدفوع قبل كده ('+money(pb)+') أكبر من قيمة الباكج ('+money(total)+')');
   var payload={patient_id:patientId,name:f.elements.rlp_name.value.trim(),paid_on:f.elements.rlp_paid_on.value,total:String(total),receipt_ref:f.elements.rlp_receipt.value.trim(),
     lines:lines.map(function(l){return {service_id:l.service_id,sessions:l.sessions,amount:String(l.amount)};})};
   if(pb<total)payload.paid_before=String(pb);
   return c.command('legacy_package_request',payload,crypto.randomUUID()).then(function(r){if(w.SSMPDToast)w.SSMPDToast.show('اتبعت للاعتماد ✓ — '+money(pb)+' مدفوع قبل التشغيل'+(pb<total?' · الباقي '+money(r2(total-pb))+' هيبقى فاتورة على الباكج':''));return r;});},null,{ok:'ابعت للاعتماد'});
 if(!root)return true;var f=root.querySelector('form'),box=f.querySelector('[data-rlp-lines]');
 function collect(form){return Array.prototype.map.call(form.querySelectorAll('[data-rlp-line]'),function(x){var s=x.querySelector('select'),n=+x.querySelector('[name=rlp_sessions]').value,a=+x.querySelector('[name=rlp_amount]').value;
   return {service_id:s.value,name:s.value?s.options[s.selectedIndex].textContent:'',sessions:n,amount:a};}).filter(function(l){return l.service_id&&l.sessions>0&&l.amount>0;});}
 function paint(){var ls=collect(f),tot=ls.reduce(function(t,l){return t+l.amount;},0),sum=f.querySelector('[data-rlp-sum]');
  var pbv=String(f.elements.rlp_paid_before.value||'').trim(),pb=pbv===''?tot:+pbv,rem=r2(tot-pb);
  sum.innerHTML=ls.length?'<span>قيمة الباكج</span><b>'+money(tot)+'</b>'+(pbv!==''?'<span>اتدفع قبل كده</span><b data-rlp-pb>'+money(pb)+'</b><span>الباقي (فاتورة على الباكج)</span><b data-rlp-rem class="'+(rem<0?'rlp-bad':'')+'">'+money(rem)+'</b>':'')+ls.map(function(l){return '<span>قيمة الجلسة — '+esc(l.name.split(' — ')[0])+'</span><span>'+money(r2(l.amount/l.sessions))+'</span>';}).join(''):'';
  box.querySelectorAll('[data-rlp-del]').forEach(function(b){b.hidden=box.children.length<2;});}
 f.querySelector('[data-rlp-add]').onclick=function(){box.insertAdjacentHTML('beforeend',lineHtml(d));paint();};
 box.addEventListener('click',function(e){var b=e.target.closest('[data-rlp-del]');if(b&&box.children.length>1){b.closest('[data-rlp-line]').remove();paint();}});
 f.addEventListener('input',paint);f.addEventListener('change',paint);paint();return true;}
/* 2) approvals card (super admin / financial manager) */
function approvals(host,c){if(!host||!c||!c.workspace)return;var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;
 var ok=a&&R&&(R.hasAnyRole?R.hasAnyRole(a,['super_admin','financial_manager']):(a.role==='super_admin'||a.role==='financial_manager'));if(!ok)return;
 rpc('clinic_reception_legacy_packages',{p_workspace:c.workspace,p_patient:null}).then(function(r){if(!host.isConnected)return;var old=host.querySelector('[data-rlp-approvals]');if(old)old.remove();
  var list=(r&&r.pending||[]).filter(function(x){return !x.mine;});if(!r||!r.can_review||!list.length)return;
  var sec=document.createElement('section');sec.className='rlp-appr';sec.setAttribute('data-rlp-approvals','');
  sec.innerHTML='<h3>باكجات مدفوعة قبل السيستم — مستنية اعتمادك</h3>'+list.map(function(x){return '<article class="rlp-req" data-rlp-req="'+esc(x.id)+'"><div><b>'+esc(x.patient)+'</b> — '+money(x.total)+(+x.remaining>0?' <span class="rlp-badge" data-rlp-split>اتدفع قبل كده '+money(x.paid_before)+' · الباقي '+money(x.remaining)+' فاتورة على الباكج</span>':'')+
   ' <span class="rlp-badge">مدفوع قبل التشغيل بتاريخ '+esc(String(x.paid_on).split('-').reverse().join('/'))+'</span><small>'+esc(x.name)+' · '+(x.lines||[]).map(function(l){return esc(l.name)+' '+l.sessions+' × '+money(l.per_session);}).join(' · ')+
   ' — سجّلته: '+esc(x.requester||'')+(x.receipt_ref?' · '+esc(x.receipt_ref):'')+'</small></div><div class="rlp-btns"><button type="button" class="btn btn-primary" data-rlp-ok>اعتمد</button><button type="button" class="btn rx-danger" data-rlp-no>ارفض (بسبب)</button></div></article>';}).join('');
  var anchor=host.querySelector('.rx-header');if(anchor)anchor.after(sec);else host.prepend(sec);
  sec.addEventListener('click',function(e){var art=e.target.closest('[data-rlp-req]');if(!art)return;var id=art.getAttribute('data-rlp-req'),approve=!!e.target.closest('[data-rlp-ok]'),reject=!!e.target.closest('[data-rlp-no]');if(!approve&&!reject)return;
   var note=null;if(reject){note=w.prompt('سبب الرفض');if(!note)return;}
   art.querySelectorAll('button').forEach(function(b){b.disabled=true;});
   rpc('clinic_reception_legacy_package_review',{p_id:id,p_approve:approve,p_note:note}).then(function(){if(w.SSMPDToast)w.SSMPDToast.show(approve?'اتعتمد الباكج ✓ — جلساته جاهزة':'اترفض الطلب');art.remove();if(!sec.querySelector('[data-rlp-req]'))sec.remove();try{w.document.dispatchEvent(new w.CustomEvent('swnw:approval-decided',{detail:{from:'legacy-package',source:'legacy_package'}}));}catch(_){}if(c.load)c.load();})
    .catch(function(err){art.querySelectorAll('button').forEach(function(b){b.disabled=false;});w.alert((err&&err.message)||'تعذر الحفظ');});});
 }).catch(function(){});}
/* 3) visit ⋯ «خصم من باكج المريض» */
function eligibleOrders(ap,d){var v=((d&&d.visits)||[]).find(function(x){return x.appointment_id===ap.id;});if(!v)return [];
 var inv=d.invoices||[],disc=d.discounts||[];
 return (d.orders||[]).filter(function(o){if(o.visit_id!==v.id||o.entitlement_id)return false;if(o.status==='ordered')return !(+o.discount>0)&&!disc.some(function(r){return r.order_id===o.id&&(r.status==='pending'||r.status==='approved');});
  if(o.status!=='completed')return false;var i=inv.find(function(x){return x.order_id===o.id;});return !!i&&(i.due==null?!!i.unpaid:+i.due>0&&+i.due===+i.amount-(+i.credit_amount||0)-(+i.payer_amount||0));});}
function canUse(ap,d){if(!ap||(ap.status!=='arrived'&&ap.status!=='completed'))return false;
 var pk=(d.packages||[]).some(function(k){return k.patient_id===ap.patient_id&&k.status==='active';});return pk&&eligibleOrders(ap,d).length>0;}
function openUse(apId,c){var d=c.data||{},ap=(d.appointments||[]).find(function(x){return x.id===apId;});if(!ap)return false;
 var orders=eligibleOrders(ap,d);if(!orders.length)throw new Error('مفيش خدمة على الزيارة تتخصم من باكج');
 return rpc('clinic_reception_legacy_packages',{p_workspace:c.workspace,p_patient:ap.patient_id}).then(function(r){var sess=(r&&r.sessions)||[];
  var pairs=[];orders.forEach(function(o){sess.filter(function(s){return s.service_id===o.service_id||(!!s.code&&s.code===((o.snapshot&&o.snapshot.code)||''));})/* same service across price versions = same code (mig 20261205480000) */.forEach(function(s){pairs.push({o:o,s:s});});});
  if(!pairs.length)return mismatch(c,ap,orders,sess,d);
  var name=function(o){return (o.snapshot&&o.snapshot.name)||((d.services||[]).find(function(x){return x.id===o.service_id;})||{}).name||'خدمة';};
  var body=pairs.map(function(x,i){return '<label class="rlp-ent'+(i?'':' on')+'"><input type="radio" name="rlp_pick" value="'+i+'"'+(i?'':' checked')+' required><span><b>'+esc(name(x.o))+'</b> — '+money(x.o.price*(x.o.quantity||1))+(x.o.status==='completed'?' (اتنفذت ولسه متدفعتش)':'')+
   '<small>'+esc(x.s.package)+' · '+(x.s.pulses?'فاضل '+num(x.s.remaining)+' نبضة من '+num(x.s.quantity)+' (بيتخصم اللي اتضرب فعلاً من عداد الجهاز)':'فاضل '+x.s.left+' من '+x.s.of+' · قيمة الجلسة '+money(x.s.value))+'</small></span>'+(x.s.legacy_paid_on?'<em class="rlp-badge">مدفوع قبل التشغيل</em>':'')+'</label>';}).join('')+
   '<div class="rlp-sum" data-wide><span>المريض يدفع</span><b>0 ج.م</b></div>';
  c.modal('خصم من باكج المريض',body,function(v){var x=pairs[+v.rlp_pick];
   return c.command('order_use_package',{order_id:x.o.id,entitlement_id:x.s.entitlement_id},crypto.randomUUID()).then(function(res){if(w.SSMPDToast)w.SSMPDToast.show(res&&res.pulses?'اتربطت بنبضات الباكج ✓ — فاضل '+num(res.remaining)+' نبضة. عند «تنفيذ» اكتب قراءة العداد قبل وبعد':'الجلسة اتخصمت من الباكج ✓ — فاضل '+(res&&res.left)+' من '+x.s.of);return res;});},null,{ok:'خصم من الباكج'});
 }).catch(function(e){w.alert((e&&e.message)||e);});}
/* owner 2026-12-05 «توضيح للموظف وتوجيه للإجراء السليم بشكل مباشر» (was an alert «المريض مالوش جلسات باكج للخدمات دي»):
   say WHY and WHAT TO DO. A package line on the same service (same code, or the same name) but another price version → the package was
   sold at an older price: «احجز الجلسة من الباكج» opens «حجز / تسجيل» with the package chosen (that booking carries the package's own
   service), and says to cancel the added order with «إلغاء الطلب». Nothing on the patient's packages → «هتتحصّل عادي». ✕ / «تمام». */
function mismatch(c,ap,orders,sess,d){
 var svc=function(id){return (d.services||[]).find(function(x){return x.id===id;})||{};},nm=function(o){return (o.snapshot&&o.snapshot.name)||svc(o.service_id).name||'خدمة';};
 var code=function(o){return (o.snapshot&&o.snapshot.code)||svc(o.service_id).code||'';};
 var same=[];orders.forEach(function(o){sess.forEach(function(s){var sc=s.code||svc(s.service_id).code||'';if((sc&&sc===code(o))||(s.service&&s.service===nm(o)))same.push({o:o,s:s});});});
 var e=esc,body,opts,save;
 if(same.length){var x=same[0];
  body='<div class="rlp-why" data-rlp-why data-wide><p><b>ليه مش بتتخصم؟</b> الخدمة اللي على الزيارة «'+e(nm(x.o))+'» ('+money(x.o.price*(x.o.quantity||1))+') هي نفس خدمة الباكج، بس اتضافت بسعرها الجديد. الباكج «'+e(x.s.package)+'» اتباع على سعر قديم (قيمة الجلسة '+money(x.s.value)+')، فالسيستم مش بيخصمها من على الطلب ده.</p>'+
   '<p><b>اعمل كده:</b></p><ol><li>دوس «احجز الجلسة من الباكج» ← الحجز بيفتح والباكج متختار، اختار الدكتور والوقت ← «حفظ» ← «وصل».</li><li>الطلب اللي اتضاف هنا: من «تفاصيل الزيارة» ← ⋯ جنبه ← «إلغاء الطلب» واكتب السبب.</li></ol>'+
   '<p class="rlp-left">فاضل في الباكج: '+e(x.s.left)+' من '+e(x.s.of)+'</p></div>';
  opts={ok:'احجز الجلسة من الباكج',cancel:'تمام'};
  save=function(){if(!c.book)return Promise.reject(new Error('افتح «حجز / تسجيل» واختار الباكج من «الباكج إن وجد»'));
   return Promise.resolve(true).then(function(){setTimeout(function(){c.book(ap.patient_id);var n=0;(function pick(){var m=document.querySelector('.rx-modal [name="package_id"]');
    if(!m){if(++n<40)setTimeout(pick,100);return;}m.value=x.s.package_id;m.dispatchEvent(new Event('change',{bubbles:true}));})();},80);return true;});};}
 else{
  body='<div class="rlp-why" data-rlp-why data-wide><p><b>الخدمة دي مش في باكج المريض — هتتحصّل عادي.</b></p><p>'+orders.map(function(o){return '«'+e(nm(o))+'»';}).join('، ')+' مش من خدمات الباكج'+(sess.length?' (الباكج فيه: '+Array.from(new Set(sess.map(function(s){return s.service;}))).map(e).join('، ')+')':'')+'.</p></div>';
  opts={ok:'تمام',cancel:'رجوع'};save=function(){return Promise.resolve(true);};}
 var root=c.modal(same.length?'الجلسة دي مش بتتخصم من الباكج كده':'مش من الباكج',body,save,null,opts);
 if(root&&!same.length){var cn=root.querySelector('[data-rx-cancel]');if(cn)cn.hidden=true;}
 return root;}
w.SSMPDLegacyPackage={openRequest:openRequest,approvals:approvals,canUse:canUse,openUse:openUse,_mismatch:mismatch};
})(window);
