/* «خدمات سابقة» at booking (meeting 2026-12-13, owner «كمل على كله بالترتيب»; mig 20261213970000): as soon as a patient is chosen in
   «حجز موعد», a small strip lists the patient's last executed services — service name · visit date · doctor name ONLY (no medical record,
   no prices, no notes) — from public.clinic_reception_previous_services. Read-only; nothing is sent with the booking.
   Hook: SSMPDPrevServices.enhance(form, {workspace}). The strip folds to 3 rows with «عرض الكل».
   «تفاصيل» (owner 2026-12-13, mig 20261214110000): super admin / financial manager / GM only — the FULL row (list price, discount, paid +
   methods, payer, doctor fee, collected / due) from public.clinic_reception_previous_services_full, which refuses everyone else on the server. */
(function(w,d){'use strict';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function day(s){var t=new Date(String(s)+'T12:00:00Z');return isNaN(t)?esc(s):new Intl.DateTimeFormat('ar-EG-u-nu-latn',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'}).format(t);}
function rpc(ws,pid){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||!c.rpc)return Promise.resolve([]);
 return Promise.resolve(c.rpc('clinic_reception_previous_services',{p_workspace:ws,p_patient:pid})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return (r&&r.data)||[];});}
var MONEY_ROLES=['super_admin','financial_manager','general_manager'];
function canFull(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;if(!a)return false;var R=w.SSMPDRoles;
 if(R&&typeof R.hasAnyRole==='function')return !!R.hasAnyRole(a,MONEY_ROLES);return MONEY_ROLES.indexOf(a.role)>=0;}
function rpcFull(ws,pid){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||!c.rpc)return Promise.resolve([]);
 return Promise.resolve(c.rpc('clinic_reception_previous_services_full',{p_workspace:ws,p_patient:pid})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return (r&&r.data)||[];});}
function money(n){n=Number(n)||0;return w.SSMPDMoney&&w.SSMPDMoney.format?w.SSMPDMoney.format(n,{unit:'ج.م'}):new Intl.NumberFormat('en-US',{maximumFractionDigits:2}).format(n)+' ج.م';}
var METHOD={cash:'كاش',pos:'فيزا',bank:'تحويل بنكي',instapay:'إنستاباي',wallet:'محفظة'},KIND={syndicate:'نقابة / نادي',special:'خاص',entity:'خصم جهة'};
function payerText(x){if(x.payer==='package')return 'باكج'+(x.package_visit_no?' — زيارة '+x.package_visit_no:'');if(x.payer==='entity')return 'جهة / تأمين ('+money(x.payer_amount)+')';return 'كاش';}
function fullRow(x){var disc=Number(x.discount_amount)>0?money(x.discount_amount)+(Number(x.discount_percent)>0?' ('+Number(x.discount_percent)+'%)':'')+(x.discount_kind?' — '+(KIND[x.discount_kind]||x.discount_kind):''):'مفيش';
 var methods=String(x.methods||'').split('، ').filter(Boolean).map(function(m){return METHOD[m]||m;}).join('، ');
 return '<dl class="pvs-full">'+[['السعر',money(x.list_price)],['الخصم',disc],['دفع',money(x.paid)+(methods?' — '+methods:'')+(Number(x.credit_used)>0?' + رصيد '+money(x.credit_used):'')],
  ['الدافع',payerText(x)],['أتعاب الطبيب',money(x.doctor_fee)],['الحالة',x.due==null?'—':(x.collected?'اتحصّل':'باقي '+money(x.due))]].map(function(r){return '<div><dt>'+r[0]+'</dt><dd>'+esc(r[1])+'</dd></div>';}).join('')+'</dl>';}
function render(box,list,all){
 if(!list.length){box.innerHTML='<p class="pvs-empty">مفيش خدمات سابقة للمريض ده.</p>';return;}
 var rows=all?list:list.slice(0,3);
 box.innerHTML='<p class="pvs-h">خدمات سابقة <small>(الخدمة · التاريخ · الطبيب)</small></p><ul class="pvs-list">'+rows.map(function(x){
   return '<li><b>'+esc(x.service)+'</b><span dir="ltr">'+day(x.date)+'</span><span>'+esc(x.doctor)+'</span>'+(box._full&&box._full[i0(list,x)]?fullRow(box._full[i0(list,x)]):'')+'</li>';}).join('')+'</ul>'+
  '<div class="pvs-acts">'+(list.length>3?'<button type="button" class="pvs-more" data-pvs-more>'+(all?'عرض أقل':'عرض الكل ('+list.length+')')+'</button>':'')+
  (canFull()?'<button type="button" class="pvs-more" data-pvs-full aria-pressed="'+(box._full?'true':'false')+'">'+(box._full?'إخفاء التفاصيل':'تفاصيل')+'</button>':'')+'</div>';
 var m=box.querySelector('[data-pvs-more]');if(m)m.onclick=function(){render(box,list,!all);};
 var f=box.querySelector('[data-pvs-full]');if(f)f.onclick=function(){if(box._full){box._full=null;render(box,list,all);return;}
  f.disabled=true;f.textContent='بنجيب التفاصيل…';rpcFull(box._ws,box._pid).then(function(full){box._full=full;render(box,list,all);},function(e){f.disabled=false;f.textContent='تفاصيل';
   if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(e.message||'تعذر جلب التفاصيل','error');});};}
function i0(list,x){return list.indexOf(x);}
function enhance(form,ctx){var ws=ctx&&ctx.workspace,sel=form&&form.elements&&form.elements.patient_id;
 if(!sel||!ws||form.querySelector('[data-pvs]'))return;
 var box=d.createElement('div');box.className='pvs';box.setAttribute('data-pvs','');box.setAttribute('data-wide','');box.hidden=true;box.setAttribute('aria-live','polite');
 var lab=sel.closest('label')||sel;lab.after(box);var seq=0;
 function load(){var pid=sel.value,me=++seq;if(!pid){box.hidden=true;box.innerHTML='';return;}
  box.hidden=false;box._full=null;box._ws=ws;box._pid=pid;box.innerHTML='<p class="pvs-empty">بنجيب الخدمات السابقة…</p>';
  rpc(ws,pid).then(function(list){if(me!==seq)return;render(box,list,false);},function(){if(me!==seq)return;box.hidden=true;box.innerHTML='';});}
 sel.addEventListener('change',load);if(sel.value)load();}
w.SSMPDPrevServices={enhance:enhance};
})(window,document);
