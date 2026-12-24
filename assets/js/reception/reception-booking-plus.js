/* Owner 2026-11-20 (reception request; mockup docs/ui-references/mockups/booking-qty-continuation-noanswer.html approved):
   «العدد» next to the service (e.g. 3 crowns → 3 on the bill) and «جلسة استكمال» linked to an earlier paid session of the
   same service (no new bill). Fields ride the booking payload as quantity / continuation_of; the server
   (clinic_reception_command, 20261120200000) validates them. The «لم يرد» button lives on the timeline card. */
(function(w){'use strict';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n,{unit:'ج.م'});}
function day(t){try{return new Date(t).toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'long'});}catch(_){return '';}}
function times(n){n=+n||0;return n===1?'مرة':n===2?'مرتين':n+' مرات';}
function candidates(ws,patient,service){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.resolve([]);
 return Promise.resolve(c.rpc('clinic_reception_continuation_candidates',{p_workspace:ws,p_patient:patient,p_service:service})).then(function(r){if(r.error)throw r.error;return r.data||[];});}
var nurseCache={},nurseNames={};
function nurses(ws){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.resolve([]);if(!nurseCache[ws])nurseCache[ws]=Promise.resolve(c.rpc('clinic_reception_nurses',{p_workspace:ws})).then(function(r){if(r.error)throw r.error;(r.data||[]).forEach(function(n){nurseNames[n.id]=n.name;});return r.data||[];}).catch(function(e){delete nurseCache[ws];throw e;});return nurseCache[ws];}
var MODES=[['doctor','الطبيب'],['nurse_alone','ممرض/ة لوحده'],['nurse_with_doctor','ممرض/ة مع طبيب']],TRAVEL=[30,60,90,120];
/* owner 2026-11-26: a «كشف منزلي» (clinic_reception.home_visit_split, listed in the snapshot) always goes with the doctor and books
   the visit + «وقت الطريق (رايح وجاي)» (default 60); the server refuses «ممرض/ة لوحده» and adds the travel to the slot */
function splitOf(D,sid){return (D&&D.home_visit_split||[]).find(function(x){return x.service_id===sid;})||null;}
function performer(form,ctx,after){var ap=ctx.appointment||null,box=document.createElement('div');box.className='rbp-perf';box.setAttribute('data-wide','');box.setAttribute('data-rbp-perf','');
 box.innerHTML='<span class="rbp-lbl" id="rbp-perf-l">مين اللي هينفّذ؟</span><div class="rbp-seg" role="radiogroup" aria-labelledby="rbp-perf-l">'+MODES.map(function(m){return '<button type="button" role="radio" data-rbp-mode="'+m[0]+'" aria-checked="false">'+m[1]+'</button>';}).join('')+'</div><input type="hidden" name="performer_mode" value="doctor">'+
  '<label class="rbp-nurse" data-rbp-nurse hidden>الممرض/ة<select name="nurse_admin_id"><option value="">اختار الممرض/ة</option></select></label><p class="rbp-hint" data-rbp-nurse-hint hidden></p>'+
  '<p class="rbp-hint" data-rbp-split-note hidden>الكشف المنزلي لازم يكون معاه الطبيب — «ممرض/ة لوحده» مش متاحة للخدمة دي.</p>'+
  '<label class="rbp-nurse" data-rbp-travel hidden>وقت الطريق (رايح وجاي)<select name="travel_minutes" disabled>'+TRAVEL.map(function(n){return '<option value="'+n+'">'+n+' دقيقة</option>';}).join('')+'</select></label>';
 after.after(box);var hid=form.elements.performer_mode,sel=form.elements.nurse_admin_id,lab=box.querySelector('[data-rbp-nurse]'),hint=box.querySelector('[data-rbp-nurse-hint]'),want=ap&&ap.nurse_admin_id||'';
 function set(m){hid.value=m;box.querySelectorAll('[data-rbp-mode]').forEach(function(b){b.setAttribute('aria-checked',String(b.getAttribute('data-rbp-mode')===m));});var on=m!=='doctor';lab.hidden=!on;sel.required=on;if(!on)sel.value='';
  hint.hidden=m!=='nurse_alone';hint.textContent='الممرض/ة لوحده: اختار في «الطبيب» جدول «التمريض المنزلي» (أو جدول الزيارة)، والممرض/ة من هنا. الحجز بياخد وقت الممرض/ة فمينفعش يتحجز في زيارتين في نفس الوقت.';
  if(on&&sel.options.length<2)load();}
 function load(){sel.disabled=true;nurses(ctx.workspace).then(function(list){if(!form.isConnected)return;sel.innerHTML='<option value="">'+(list.length?'اختار الممرض/ة':'مفيش موظفين تمريض متسجلين')+'</option>'+list.map(function(n){return '<option value="'+esc(n.id)+'">'+esc(n.name)+(n.code?' — '+esc(n.code):'')+'</option>';}).join('');sel.disabled=false;if(want){sel.value=want;want='';}},function(e){sel.disabled=false;hint.hidden=false;hint.textContent=e&&e.message||'تعذر تحميل موظفين التمريض';});}
 box.querySelectorAll('[data-rbp-mode]').forEach(function(b){b.onclick=function(){set(b.getAttribute('data-rbp-mode'));};});
 set(ap&&ap.performer_mode&&ap.performer_mode!=='doctor'?ap.performer_mode:'doctor');
 /* owner 2026-11-23: «مين اللي هينفّذ؟» stays closed until «زيارة منزلية» is ticked (a booking already on a nurse keeps it open) */
 /* in-center nursing (a nursing service or a nursing schedule, e.g. «تعليق محلول») keeps it open too */
 var homeCb=form.elements.x_home,stick=!!(ap&&ap.performer_mode&&ap.performer_mode!=='doctor'),D=ctx.data||{};
 function nursing(){var sv=form.elements.service_id&&form.elements.service_id.value,pv=form.elements.provider_id&&form.elements.provider_id.value,
   s=(D.services||[]).find(function(x){return x.id===sv;}),p=(D.providers||[]).find(function(x){return x.id===pv;});
   return /تمريض/.test([s&&s.department,s&&s.name,p&&p.department,p&&p.name].join(' '));}
 var alone=box.querySelector('[data-rbp-mode="nurse_alone"]'),note=box.querySelector('[data-rbp-split-note]'),trl=box.querySelector('[data-rbp-travel]'),trs=trl.querySelector('select'),wasSplit=null;
 function split(){return splitOf(D,form.elements.service_id&&form.elements.service_id.value);}
 function splitGate(){var sp=split();alone.hidden=!!sp;alone.disabled=!!sp;note.hidden=!sp;trl.hidden=!sp;trs.disabled=!sp;
  if(sp&&hid.value==='nurse_alone')set('doctor');
  if(sp&&wasSplit!==sp.service_id){trs.value=String(ap&&ap.travel_minutes&&ap.service_id===sp.service_id?ap.travel_minutes:(sp.travel_minutes||60));}
  var changed=(wasSplit||'')!==(sp?sp.service_id:'');wasSplit=sp?sp.service_id:null;if(changed)form.dispatchEvent(new Event('rbp-travel'));}
 trs.addEventListener('change',function(){form.dispatchEvent(new Event('rbp-travel'));});
 function gate(){splitGate();if(!homeCb)return;var on=homeCb.checked||stick||nursing()||!!split();box.hidden=!on;if(!on&&hid.value!=='doctor')set('doctor');}
 if(homeCb){box.style.order='6';homeCb.addEventListener('change',gate);form.addEventListener('rxe-home',gate);}
 form.addEventListener('change',function(e){if(e.target&&(e.target.name==='service_id'||e.target.name==='provider_id'))gate();});gate();}
function enhance(form,ctx){if(!form||form.querySelector('[data-rbp]'))return;var field=form.querySelector('.rx-combo-field');if(!field||!form.elements.service_id)return;
 var data=ctx.data||{},ap=ctx.appointment||null,live=ctx.mode!=='trial';
 var row=document.createElement('div');row.className='rbp-row';row.setAttribute('data-rbp','');row.setAttribute('data-wide','');field.parentNode.insertBefore(row,field);row.appendChild(field);
 var q=document.createElement('div');q.className='rbp-qty';q.innerHTML='<label for="rbp-q">عدد الخدمة</label><div class="rbp-step"><button type="button" data-rbp-step="1" aria-label="زوّد العدد">+</button><input id="rbp-q" name="quantity" type="number" inputmode="numeric" min="1" max="99" step="1" value="'+(ap&&ap.quantity>1?+ap.quantity:1)+'" required><button type="button" data-rbp-step="-1" aria-label="قلّل العدد">−</button></div>';row.appendChild(q);
 var total=document.createElement('p');total.className='rbp-total';total.setAttribute('data-wide','');total.setAttribute('role','status');total.hidden=true;row.after(total);
 var box=document.createElement('div');box.className='rbp-cont';box.setAttribute('data-wide','');
 box.innerHTML='<label class="rx-check rx-walkin rbp-cont-sw"><input type="checkbox" data-rbp-cont><span>جلسة استكمال لعلاج اتعمل قبل كده <small>(بتحجز وقت الدكتور من غير فاتورة جديدة — الخدمة اتحاسب عليها في الجلسة الأولى)</small></span></label><input type="hidden" name="continuation_of" value=""><div class="rbp-pick" data-rbp-pick hidden></div>';
 total.after(box);
 var input=q.querySelector('input'),cb=box.querySelector('[data-rbp-cont]'),hid=form.elements.continuation_of,pick=box.querySelector('[data-rbp-pick]'),want=ap&&ap.continuation_of||'',ver=0;
 if(!live){cb.disabled=true;box.hidden=true;}
 function svc(){return (data.services||[]).find(function(s){return s.id===form.elements.service_id.value;});}
 function pkg(){return !!(form.elements.package_id&&form.elements.package_id.value);}
 /* «عدد الخدمة» limit: 9999 for a laser pulse service, 99 otherwise (owner 2026-12-10, SSMPDQtyCap, mig 20261210990000) */
 function cap(){var s=svc(),C=w.SSMPDQtyCap;return Math.max(C&&C.max?C.max(ctx.workspace,s&&s.code):99,ap&&+ap.quantity>99&&s&&s.id===ap.service_id?+ap.quantity:0);}
 function qty(){var n=Math.floor(+input.value||1);return Math.min(cap(),Math.max(1,n));}
 function paint(){var p=pkg(),s=svc(),on=cb.checked;input.max=String(cap());q.hidden=p||on;box.hidden=p||!live;if(p||on){input.value=1;}
  var n=qty();total.hidden=!(s&&n>1&&!on&&!p);/* an entity patient on a contract price (the new booking order): the contract's price × the quantity, or that it has none; never the centre's */
  var c=!total.hidden&&form._rpkPrice?form._rpkPrice():null;if(c&&c.price==null){total.innerHTML='<span>'+n+' ×</span><b>'+(c.wait?'…':c.failed?'سعر العقد مش معروف':'مفيش سعر في العقد')+'</b>';return;}var unit=c?c.price:s?+s.price||0:0;
  if(!total.hidden)total.innerHTML='<span>'+n+' × '+esc(money(c?unit:s.price))+'</span><b>الإجمالي '+esc(money(Math.round(n*unit*100)/100))+'</b>';}
 function choose(id){hid.value=id||'';pick.querySelectorAll('[data-rbp-id]').forEach(function(b){b.setAttribute('aria-pressed',String(b.getAttribute('data-rbp-id')===hid.value));});}
 function load(){var v=++ver,pid=form.elements.patient_id&&form.elements.patient_id.value,sid=form.elements.service_id.value;hid.value='';
  if(!cb.checked){pick.hidden=true;pick.innerHTML='';return;}
  pick.hidden=false;if(!pid||!sid){pick.innerHTML='<p class="rbp-warn">اختار المريض والخدمة الأول علشان تظهر جلساته السابقة.</p>';return;}
  pick.innerHTML='<p class="rbp-hint">بيدوّر على الجلسات السابقة…</p>';
  candidates(ctx.workspace,pid,sid).then(function(list){if(v!==ver||!form.isConnected)return;
   if(!list.length){pick.innerHTML='<p class="rbp-warn">المريض مالوش جلسة سابقة للخدمة دي في آخر ٦ شهور — احجزها كخدمة عادية.</p>';cb.checked=false;want='';paint();return;}
   pick.innerHTML='<span class="rbp-hint">استكمال لأنهي جلسة؟</span>'+list.map(function(c){return '<button type="button" data-rbp-id="'+esc(c.id)+'" aria-pressed="false"><i aria-hidden="true"></i>'+esc(c.service)+' — '+esc(day(c.at))+(c.doctor?' مع '+esc(c.doctor):'')+' · اتدفع '+esc(money(c.amount))+'</button>';}).join('');
   pick.querySelectorAll('[data-rbp-id]').forEach(function(b){b.onclick=function(){choose(b.getAttribute('data-rbp-id'));};});
   choose(list.some(function(c){return c.id===want;})?want:list[0].id);},function(e){if(v===ver)pick.innerHTML='<p class="rbp-warn">'+esc(e&&e.message||'تعذر تحميل الجلسات السابقة')+'</p>';});}
 q.querySelectorAll('[data-rbp-step]').forEach(function(b){b.onclick=function(){input.value=Math.min(cap(),Math.max(1,qty()+(+b.getAttribute('data-rbp-step'))));paint();};});
 form.addEventListener('rbp-paint',paint);input.addEventListener('input',paint);input.addEventListener('change',function(){input.value=qty();paint();});
 cb.onchange=function(){paint();load();};
 if(w.SSMPDQtyCap&&w.SSMPDQtyCap.load)w.SSMPDQtyCap.load(ctx.workspace).then(function(){if(form.isConnected)paint();});
 form.elements.service_id.addEventListener('change',function(){paint();if(cb.checked)load();});
 if(form.elements.patient_id)form.elements.patient_id.addEventListener('change',function(){if(cb.checked)load();});
 if(form.elements.package_id)form.elements.package_id.addEventListener('change',paint);
 form.addEventListener('submit',function(e){if(cb.checked&&!hid.value){e.preventDefault();e.stopImmediatePropagation();pick.hidden=false;if(!pick.querySelector('.rbp-warn'))pick.insertAdjacentHTML('afterbegin','<p class="rbp-warn">اختار الجلسة الأولى اللي بتستكملها، أو اقفل «جلسة استكمال».</p>');}},true);
 if(live)performer(form,ctx,box);
 if(want){cb.checked=true;load();}paint();}
/* timeline card bits */
function cardBits(a,tlTime){a=a||{};var name='',line='';
 if(a.status==='booked'&&!a.confirmed_at&&+a.no_answer_count>0)name=' <span class="rbp-na">لم يرد · '+esc(times(a.no_answer_count))+(a.last_no_answer_at?' · آخر مرة '+esc(tlTime?tlTime(a.last_no_answer_at):''):'')+'</span>';
 if(+a.quantity>1)line+=' <b class="rbp-x">× '+(+a.quantity)+'</b>';
 if(a.continuation_of)line+=' <span class="rbp-cont-tag">استكمال</span>';
 if(a.nurse_admin_id&&a.performer_mode&&a.performer_mode!=='doctor')line+=' <span class="rbp-nurse-tag">🩺 '+(a.performer_mode==='nurse_alone'?'ممرض/ة':'مع ممرض/ة')+(nurseNames[a.nurse_admin_id]?': '+esc(nurseNames[a.nurse_admin_id]):'')+'</span>';
 if(+a.travel_minutes>0)line+=' <span class="rbp-nurse-tag">🚗 وقت الطريق '+(+a.travel_minutes)+' دقيقة</span>';
 return {name:name,line:line};}
w.SSMPDReceptionBookingPlus={enhance:enhance,cardBits:cardBits,nurses:nurses,_t:{times:times}};
})(window);
