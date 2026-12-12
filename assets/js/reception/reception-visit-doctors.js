/* «إضافة خدمة إلى الزيارة» — the doctor list follows the service (owner 2026-12-12 «نفّذ», task «الزيارة اتسجلت غلط» + الأشعة).
   Before: every doctor of the clinic was listed with nothing chosen, so «أشعة أسنان» got «د. محمد رشاد» by mistake (visit 498).
   Now: once a service is chosen only the doctors who do it are listed (their القسم, a service scope such as أشعة الأسنان for dentists,
   a basic service for everyone), and the doctor already on this visit is chosen when he does it. Same field, same value sent. */
(function(){'use strict';
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function serves(d,p,dept){return !!(p&&dept&&(p.department===dept||((d.provider_departments||{})[p.id]||[]).indexOf(dept)>=0));}
function scoped(d,p,s){return ((d.provider_service_scopes||{})[p.id]||[]).indexOf(s.code)>=0;}
function basic(d,s){return (d.basic_service_ids||[]).indexOf(s.id)>=0;}
function restrictedOut(d,p,s){var r=(d.provider_restricted||{})[p.id],codes=r&&r[s.department];return !!(codes&&codes.indexOf(s.code)<0&&!basic(d,s));}
/* the doctors who do this service; an empty answer means «we can't tell» → everyone (never a dead end) */
function eligible(d,s){var all=(d.providers||[]).filter(function(p){return p.active!==false;});if(!s)return all;
 var out=basic(d,s)||!s.department?all:all.filter(function(p){return (serves(d,p,s.department)||scoped(d,p,s))&&!restrictedOut(d,p,s);});return out.length?out:all;}
/* the doctor already on the visit (its latest service that has one) */
function visitDoctor(d,visitId){var os=(d.orders||[]).filter(function(o){return o.visit_id===visitId&&o.provider_id;});return os.length?os[os.length-1].provider_id:'';}
function wire(root,ctx,visitId){var form=root&&root.querySelector('form'),d=ctx&&ctx.data;if(!form||!d)return;var svc=form.elements.service_id,doc=form.elements.provider_id;if(!svc||!doc||doc.hasAttribute('data-vad'))return;
 doc.setAttribute('data-vad','');var home=visitDoctor(d,visitId),hint=document.createElement('small');hint.className='vad-hint';hint.setAttribute('data-vad-hint','');var lab=doc.closest('label');if(lab)lab.appendChild(hint);
 function fill(){var s=(d.services||[]).find(function(x){return x.id===svc.value;}),list=eligible(d,s),prev=doc.value,ids=list.map(function(p){return p.id;});
  doc.innerHTML='<option value="">اختر الطبيب</option>'+list.map(function(p){return '<option value="'+esc(p.id)+'">'+esc(p.name)+'</option>';}).join('');
  doc.value=ids.indexOf(prev)>=0?prev:(s&&ids.indexOf(home)>=0?home:(s&&ids.length===1?ids[0]:''));
  hint.textContent=s?(list.length<(d.providers||[]).filter(function(p){return p.active!==false;}).length?'الدكاترة اللي بيعملوا «'+(s.name||'')+'» بس':''):'اختار الخدمة الأول، وقايمة الدكاترة هتبقى اللي بيعملوها بس';
  doc.dispatchEvent(new Event('change',{bubbles:true}));}
 svc.addEventListener('change',fill);fill();}
window.SSMPDVisitAddDoctors={wire:wire,eligible:eligible};
})();
