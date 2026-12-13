/* «خدمات سابقة» at booking (meeting 2026-12-13, owner «كمل على كله بالترتيب»; mig 20261213940000): as soon as a patient is chosen in
   «حجز موعد», a small strip lists the patient's last executed services — service name · visit date · doctor name ONLY (no medical record,
   no prices, no notes) — from public.clinic_reception_previous_services. Read-only; nothing is sent with the booking.
   Hook: SSMPDPrevServices.enhance(form, {workspace}). The strip folds to 3 rows with «عرض الكل». */
(function(w,d){'use strict';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function day(s){var t=new Date(String(s)+'T12:00:00Z');return isNaN(t)?esc(s):new Intl.DateTimeFormat('ar-EG-u-nu-latn',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'}).format(t);}
function rpc(ws,pid){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||!c.rpc)return Promise.resolve([]);
 return Promise.resolve(c.rpc('clinic_reception_previous_services',{p_workspace:ws,p_patient:pid})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return (r&&r.data)||[];});}
function render(box,list,all){
 if(!list.length){box.innerHTML='<p class="pvs-empty">مفيش خدمات سابقة للمريض ده.</p>';return;}
 var rows=all?list:list.slice(0,3);
 box.innerHTML='<p class="pvs-h">خدمات سابقة <small>(الخدمة · التاريخ · الطبيب)</small></p><ul class="pvs-list">'+rows.map(function(x){
   return '<li><b>'+esc(x.service)+'</b><span dir="ltr">'+day(x.date)+'</span><span>'+esc(x.doctor)+'</span></li>';}).join('')+'</ul>'+
  (list.length>3?'<button type="button" class="pvs-more" data-pvs-more>'+(all?'عرض أقل':'عرض الكل ('+list.length+')')+'</button>':'');
 var m=box.querySelector('[data-pvs-more]');if(m)m.onclick=function(){render(box,list,!all);};}
function enhance(form,ctx){var ws=ctx&&ctx.workspace,sel=form&&form.elements&&form.elements.patient_id;
 if(!sel||!ws||form.querySelector('[data-pvs]'))return;
 var box=d.createElement('div');box.className='pvs';box.setAttribute('data-pvs','');box.setAttribute('data-wide','');box.hidden=true;box.setAttribute('aria-live','polite');
 var lab=sel.closest('label')||sel;lab.after(box);var seq=0;
 function load(){var pid=sel.value,me=++seq;if(!pid){box.hidden=true;box.innerHTML='';return;}
  box.hidden=false;box.innerHTML='<p class="pvs-empty">بنجيب الخدمات السابقة…</p>';
  rpc(ws,pid).then(function(list){if(me!==seq)return;render(box,list,false);},function(){if(me!==seq)return;box.hidden=true;box.innerHTML='';});}
 sel.addEventListener('change',load);if(sel.value)load();}
w.SSMPDPrevServices={enhance:enhance};
})(window,document);
