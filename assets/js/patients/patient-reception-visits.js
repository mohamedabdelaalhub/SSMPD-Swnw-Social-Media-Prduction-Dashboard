/* Patient file «الزيارات والمتابعات» → «زيارات الاستقبال» with each booking's source (owner 2026-12-04, old leads):
   «من الليدز · <موظف خدمة العملاء>» only when the booking was made from the lead (or auto-linked AFTER a real customer-service
   contact); every other booking (فيزيتا، الموقع، حضور مباشر، القديم) = «من غير تواصل خدمة العملاء».
   Reads public.patient_reception_visits (20261205290000), read-only, same readers as the visit history. render-patients.js leaves
   <div data-rx-history="patient id"> at the end of the visits section; this file fills it. Nothing is written. */
(function(w,d){'use strict';
if(w.SSMPDPatientReceptionVisits)return;
var STATUS={booked:'محجوز',arrived:'حضر',completed:'اتعملت',no_show:'لم يحضر'},SHOW=5;
// the doctor's account reads formal Arabic, everybody else the usual wording: one switch, SSMPDRoles.say (roles.js)
function say(egyptian, formal) { var R = window.SSMPDRoles; return R && R.say ? R.say(egyptian, formal) : egyptian; }
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function when(iso){var t=new Date(iso);if(isNaN(t))return '—';
 return t.toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'short',year:'numeric'})+' · '+t.toLocaleTimeString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'numeric',minute:'2-digit'});}
function tag(r){return r.lead_sourced?'<span class="prv-src prv-lead" data-prv-src="lead">' + say('من الليدز ·', 'من العملاء المحتملين ·') + ' '+esc(r.agent||'خدمة العملاء')+'</span>':'<span class="prv-src prv-nocs" data-prv-src="no_cs">' + say('من غير تواصل خدمة العملاء', 'دون تواصل من خدمة العملاء') + '</span>';}
function row(r,i){return '<li class="prv-row" data-prv-row'+(i>=SHOW?' data-prv-extra hidden':'')+'><b>'+esc(when(r.starts_at))+'</b><span>'+esc([r.doctor,r.service].filter(Boolean).join(' · '))+'</span>'+
 '<span class="prv-st">'+esc(r.status==='completed'?say('اتعملت','تمت'):STATUS[r.status]||r.status||'')+(r.visit_no?' · زيارة '+esc(r.visit_no):'')+'</span>'+tag(r)+'</li>';}
function paint(host,rows){
 if(!rows.length){host.innerHTML='<section class="prv" data-prv><h3>زيارات الاستقبال</h3><p class="prv-empty">' + say('مفيش حجوزات استقبال على الملف ده.', 'لا توجد حجوزات استقبال على هذا الملف.') + '</p></section>';return;}
 var lead=rows.filter(function(r){return r.lead_sourced;}).length;
 host.innerHTML='<section class="prv" data-prv><h3>زيارات الاستقبال <small>('+rows.length+(lead?' · '+lead+' ' + say('من الليدز', 'من العملاء المحتملين'):'')+')</small></h3><ul class="prv-list">'+rows.map(row).join('')+'</ul>'+
  (rows.length>SHOW?'<button type="button" class="btn ghost sm" data-prv-all>عرض الكل ('+rows.length+')</button>':'')+'</section>';
 var all=host.querySelector('[data-prv-all]');if(all)all.onclick=function(){var open=all.getAttribute('data-open')!=='1';all.setAttribute('data-open',open?'1':'');
  host.querySelectorAll('[data-prv-extra]').forEach(function(li){li.hidden=!open;});all.textContent=open?'إظهار آخر '+SHOW+say(' بس',' فقط'):'عرض الكل ('+rows.length+')';};}
function load(host){var id=host.getAttribute('data-rx-history');host.setAttribute('data-rx-loaded','1');
 var db=w.SSMPDDb&&w.SSMPDDb.client;if(!id||!db||!db.rpc)return Promise.resolve();
 return Promise.resolve(db.rpc('patient_reception_visits',{p_patient:id})).then(function(r){
  if(!r||r.error||!Array.isArray(r.data)){host.hidden=true;return;}paint(host,r.data);},function(){host.hidden=true;});}
function scan(){d.querySelectorAll('[data-rx-history]:not([data-rx-loaded])').forEach(load);}
if(w.MutationObserver)new MutationObserver(scan).observe(d.documentElement,{childList:true,subtree:true});
w.SSMPDPatientReceptionVisits={scan:scan,load:load};
})(window,document);
