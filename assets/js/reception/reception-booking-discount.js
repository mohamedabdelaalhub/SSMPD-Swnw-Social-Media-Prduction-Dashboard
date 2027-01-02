/* Owner 2026-11-21 (mockup docs/ui-references/mockups/booking-discount.html «موافق»): optional «خصم» on a new booking.
   «خصم نقابة / نادي»: الجهة نقابة / نادي / أخرى + name, card number, card valid-until and a card photo — all required.
   «خصم خاص»: a reason. Fields ride the booking payload as discount_*; the photo is uploaded first to the private bucket
   'booking-discount-cards' (path <auth uid>/<workspace>/<random>) and only its path is sent. The server
   (clinic_reception_command, 20261121180000) validates, applies it at arrival (maximum 30%) and
   refuses any other discount on that visit. Hook: SSMPDReceptionBookingDiscount.enhance(form, {data, workspace}).
   Owner 2026-12-29 (20261228140000): «خصم خاص» of 31–50 % may be ASKED from the booking — the booking is saved with no discount and one approval
   (direct manager / financial manager / super admin / general manager) applies it at arrival; a booking with a live request shows it and may withdraw it. */
(function(w){'use strict';
var MAX=30,ASK=50,KMAX={syndicate:30,special:30,vezeeta:40,family:50,staff:40},REL=[['spouse','زوج / زوجة'],['child','ابن / بنت'],['parent','أب / أم'],['sibling','أخ / أخت']];   /* owner «خليه ٣٠٪» — the maximum; server: clinic_reception.booking_discount_max() */
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n,{unit:'ج.م',hideZero:true});}
function chips(name,opts,val){return '<div class="rbd-chips" role="radiogroup">'+opts.map(function(o){return '<label class="rbd-chip"><input type="radio" name="'+name+'" value="'+o[0]+'"'+(o[0]===val?' checked':'')+'><span>'+esc(o[1])+'</span></label>';}).join('')+'</div>';}
var ORG_LABEL={syndicate:'اسم النقابة',club:'اسم النادي',other:'اسم الجهة'};
/* net (optional) = quantity × the unit price after the discount (SSMPDQtyCap.afterDiscount), the way the server saves it */
function preview(price,pct,net){price=+price||0;pct=+pct||0;if(!(price>0)||!(pct>0)||pct>100)return null;var off=net!=null?Math.round((price-net)*100)/100:Math.round(price*pct)/100;return {price:price,off:off,net:Math.round((price-off)*100)/100};}
/* upload-box.js (owner 2026-11-28): clearing the real input also resets the photo box */
var AR_D='٠١٢٣٤٥٦٧٨٩';function latin(s){return String(s==null?'':s).replace(/[٠-٩]/g,function(c){return String(AR_D.indexOf(c));});}
function phone10(s){var d=latin(s).replace(/\D/g,'');return d.length>=10?d.slice(-10):'';}
function cairoToday(){try{return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}catch(_){return new Date().toISOString().slice(0,10);}}
function clr(i){i.value='';if(i.closest&&i.closest('[data-ub]'))i.dispatchEvent(new Event('change'));}
function uploadCard(ws,file){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||!c.storage)return Promise.reject(new Error('تعذر الاتصال'));
 return Promise.resolve(c.auth.getUser()).then(function(r){var u=r&&r.data&&r.data.user;if(!u)throw new Error('سجّل دخولك تاني');
  var ext=(String(file.name||'').split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'').slice(0,5)||'jpg',
      rnd=(w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():String(Date.now())+Math.random().toString(16).slice(2),
      path=u.id+'/'+ws+'/'+((w.SSMPDUploadBox&&w.SSMPDUploadBox.key(file))||rnd+'.'+ext);
  return Promise.resolve(c.storage.from('booking-discount-cards').upload(path,file,{upsert:false,contentType:file.type||undefined})).then(function(x){if(x&&x.error)throw x.error;return path;});});}
function isOfferService(id,d){var s=((d&&d.services)||[]).find(function(x){return x.id===id;});return !!(s&&s.pricing_evidence&&s.pricing_evidence.source==='offer');}
/* owner 2026-12-19 «خصم رأس السنة» (20261219500000): the snapshot's `campaigns` — chip only in the window (the VISIT day), Sono,
   the derm / cosmetics services the server lists (exclusions: emergency / surgery / chemo / home / reports) */
function nyCamp(d,sid,day){var cs=(d&&d.campaigns)||[];for(var i=0;i<cs.length;i++){var c=cs[i];if(!c||c.kind!=='new_year')continue;if(day&&(day<String(c.valid_from)||day>String(c.valid_to)))continue;if(sid&&(c.service_ids||[]).indexOf(sid)<0)continue;return c;}return null;}
/* an offer (20261220130000) that may replace an offer price on this service, from the snapshot's campaigns */
function offerCamp(d,sid,day){var cs=(d&&d.campaigns)||[];for(var i=0;i<cs.length;i++){var c=cs[i];if(!c||c.kind!=='offer'||!c.may_replace_offer)continue;if(day&&(day<String(c.valid_from)||day>String(c.valid_to)))continue;if(!sid||(c.offer_base&&c.offer_base[sid]!=null))return c;}return null;}
function campFor(d,sid,day){return nyCamp(d,sid,day)||offerCamp(d,sid,day);}
function nyFmt(v){var d=new Date(String(v)+'T12:00:00Z');if(isNaN(d))return String(v||'');return new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'UTC',day:'numeric',month:'long'}).format(d);}
function isOfferOrder(o,d){var ev=o&&o.snapshot&&o.snapshot.pricing_evidence;return ev?ev.source==='offer':isOfferService(o&&o.service_id,d);}
function enhance(form,ctx){if(!form||form.querySelector('[data-rbd]')||!form.elements.service_id)return;
 var data=(ctx&&ctx.data)||{},ws=ctx&&ctx.workspace;
 var box=document.createElement('section');box.className='rbd';box.setAttribute('data-rbd','');box.setAttribute('data-wide','');
 var payer=!!form.querySelector('[data-rpk]');
 box.innerHTML='<label class="rbd-sw"><input type="checkbox" data-rbd-on><span>'+(payer?'خصم إضافي (فيزيتا شامل / كارت العيلة / العاملين / خاص)':'خصم (نقابة / نادي / فيزيتا / كارت العيلة / العاملين / خاص)')+' <small>(اختياري)</small></span></label>'+(ctx&&ctx.appointment&&!ctx.order?'<input type="hidden" name="discount_kind" value="" data-rbd-clear disabled>':'')+
  '<fieldset class="rbd-body" data-rbd-body hidden disabled>'+
   '<div class="rbd-row"><span class="rbd-l">نوع الخصم</span>'+chips('discount_kind',(nyCamp(data)?[['new_year','🎉 خصم رأس السنة']]:[]).concat(payer?[]:[['syndicate','خصم نقابة / نادي']]).concat([['vezeeta','فيزيتا شامل'],['family','كارت العيلة'],['staff','خصم العاملين بالمركز'],['special','خصم خاص']]),payer?'vezeeta':'syndicate')+'</div>'+
   '<div data-rbd-syn>'+
    '<div class="rbd-row" data-rbd-org><span class="rbd-l">الجهة</span>'+chips('discount_org_type',[['syndicate','نقابة'],['club','نادي'],['other','أخرى']],'syndicate')+'</div>'+
    '<label class="rbd-row" data-rbd-orgn><span class="rbd-l" data-rbd-orgl>اسم النقابة</span><input name="discount_org_name" maxlength="120" required placeholder="مثلاً نقابة المهندسين"></label>'+
    '<div class="rbd-two"><label class="rbd-row"><span class="rbd-l" data-rbd-cardl>رقم الكارنيه</span><input name="discount_card_no" maxlength="60" required inputmode="numeric" dir="ltr"></label>'+
    '<label class="rbd-row"><span class="rbd-l" data-rbd-expl>الكارنيه ساري لحد</span><input name="discount_card_expiry" type="date" required></label></div>'+
    '<div class="rbd-row"><span class="rbd-l" data-rbd-filel>صورة الكارنيه</span>'+(w.SSMPDUploadBox?w.SSMPDUploadBox.html({accept:'image/*,application/pdf',attr:'data-rbd-file',kind:'discount',compact:true,live:false,take:'📷 صوّر الكارنيه',wrap:'data-ub-label="كارنيه" data-ub-max="8388608"'}):'<input type="file" accept="image/*,application/pdf" capture="environment" data-rbd-file>')+'<input type="hidden" name="discount_card_path" required><small class="rbd-up" data-rbd-up role="status"></small></div>'+
   '</div>'+
   /* owner 2026-12-04: «فيزيتا شامل» has NO card — the only proof is the Vezeeta SMS pasted here (book / walk-in / edit / «خصم على الحجز» / «خصم على الزيارة») */
   '<div class="rbd-vz" data-rbd-vz hidden><label class="rbd-row"><span class="rbd-l">الصق رسالة فيزيتا (SMS)</span><textarea name="discount_proof_text" data-rbd-proof rows="3" dir="ltr" maxlength="1000" required disabled placeholder="Dear Doctor … You received a new Shamel booking …"></textarea></label>'+
    '<div class="rbd-vz-out" data-rbd-vz-out role="status" aria-live="polite"></div><p class="rbd-note" data-rbd-vz-legacy hidden>الخصم ده متسجّل قبل كده بكارت فيزيتا ✓ وهيفضل زي ما هو. لو عايز تغيّر الإثبات، الصق رسالة فيزيتا.</p></div>'+
   '<p class="rbd-ok" data-rbd-proofnote hidden>الإثبات: رسالة فيزيتا الملصوقة ✓ (من غير كارت)</p>'+
   '<div class="rbd-fam" data-rbd-fam hidden></div>'+
   '<div class="rbd-staff" data-rbd-staff hidden><label class="rbd-row"><span class="rbd-l">الموظف (المريض نفسه أو قريبه من الدرجة الأولى)</span><select name="discount_staff_id" required data-rbd-staff-sel><option value="">جاري التحميل…</option></select></label><p class="rbd-note" data-rbd-staff-note></p></div>'+
   '<label class="rbd-row" data-rbd-reason hidden><span class="rbd-l">سبب الخصم</span><input name="discount_reason" maxlength="300" placeholder="مثلاً قريب موظف"></label>'+
   '<p class="rbd-note rbd-ny-off" data-rbd-ny-off hidden></p>'+
   '<div class="rbd-row rbd-ny-presets" data-rbd-ny-presets hidden><span class="rbd-l">نسبة الخصم ٪</span><span class="rbd-chips">'+((nyCamp(data)||{}).presets||[25,30,40,50]).map(function(v){return '<button type="button" class="rbd-chip rbd-ny-p" data-rbd-ny-p="'+esc(+v)+'" aria-pressed="false">'+esc(+v)+'</button>';}).join('')+'</span></div>'+
   '<label class="rbd-row rbd-pct"><span class="rbd-l">نسبة الخصم</span><span class="rbd-pctin"><input name="discount_percent" type="number" min="1" max="'+MAX+'" step="0.5" inputmode="decimal" required dir="ltr"> ٪</span></label>'+
   '<p class="rbd-ny-hint" data-rbd-ny-hint hidden></p>'+
   '<div class="rbd-sum" data-rbd-sum hidden></div><div class="rbd-ask" data-rbd-ask aria-live="polite" hidden></div><p class="rbd-warn" data-rbd-warn hidden></p>'+
   '<p class="rbd-note" data-rbd-note></p>'+
  '</fieldset>';
 var anchor=form.querySelector('.rbp-cont')||form.querySelector('[data-rbp]')||form.querySelector('.rx-combo-field');
 /* no service field to sit under (⋯ «خصم على الحجز» / «خصم على الزيارة»): above the status line + «حفظ الخصم» / «إلغاء» (owner review 2026-12-20: buttons last) */
 var foot=form.querySelector(':scope > [data-rx-status]')||form.querySelector(':scope > footer');
 if(anchor&&anchor.parentNode)anchor.after(box);else if(foot)foot.before(box);else form.appendChild(box);
 var on=box.querySelector('[data-rbd-on]'),body=box.querySelector('[data-rbd-body]'),syn=box.querySelector('[data-rbd-syn]'),reason=box.querySelector('[data-rbd-reason]'),
     pct=form.elements.discount_percent,sum=box.querySelector('[data-rbd-sum]'),warn=box.querySelector('[data-rbd-warn]'),file=box.querySelector('[data-rbd-file]'),up=box.querySelector('[data-rbd-up]'),
     orgl=box.querySelector('[data-rbd-orgl]'),exp=form.elements.discount_card_expiry,path=form.elements.discount_card_path,
     proofEl=box.querySelector('[data-rbd-proof]'),vzBox=box.querySelector('[data-rbd-vz]'),vzOut=box.querySelector('[data-rbd-vz-out]'),vzLegacy=box.querySelector('[data-rbd-vz-legacy]'),legacyVz=false;
 /* the pasted Vezeeta SMS: same reader as «لصق رسالة فيزيتا» (reception-vezeeta-paste.js); the server re-checks it (vezeeta_sms_ok) */
 function vzCheck(){var t=proofEl.value.trim(),P=w.SSMPDVezeetaPaste,err='',warn='',r=null;vzLegacy.hidden=!(legacyVz&&!t);
  if(!t){proofEl.setCustomValidity(legacyVz?'':'الصق رسالة فيزيتا (SMS) — «فيزيتا شامل» مالوش كارت');vzOut.innerHTML='';return false;}
  if(P&&typeof P.parse==='function'){try{r=P.parse(t,cairoToday());}catch(_){r=null;}}
  var dg=latin(t).replace(/\D/g,''),pt=(data.patients||[]).find(function(x){return x.id===patientId();}),ph=pt&&phone10(pt.phone);
  if(t.length<20)err='الصق رسالة فيزيتا كاملة';
  else if(!(r?r.shamel:/shamel/i.test(t)))err='الرسالة دي مش «فيزيتا شامل» — رسالة الشامل فيها كلمة Shamel';
  else if(!/hadayek/i.test(t))err='الرسالة دي لفرع تاني — مش بتتحجز هنا';
  else if(ph&&dg.indexOf(ph)<0)warn='رقم تليفون المريض في الملف مش هو اللي في الرسالة — اتأكد إنك اخترت ملف المريض الصح';
  proofEl.setCustomValidity(err);
  vzOut.innerHTML=err?'<p class="rbd-warn" data-rbd-vz-err>'+esc(err)+'</p>':'<p class="rbd-ok" data-rbd-vz-ok>✓ رسالة «فيزيتا شامل»'+(r&&r.patient?' — '+esc(r.patient):'')+(r&&r.phone?' — <span dir="ltr">'+esc(r.phone)+'</span>':'')+(r&&r.doctor?' — د. '+esc(r.doctor):'')+(r&&r.day?' — '+esc(r.day):'')+'</p>'+(warn?'<p class="rbd-warn" data-rbd-vz-warn>'+esc(warn)+'</p>':'');
  return !err;}
 /* 31–50 %: asked, never applied by itself. Not on an arrived visit — there «خصم استثنائي» does it */
 var canAsk=!(ctx&&ctx.order),askBox=box.querySelector('[data-rbd-ask]');
 function asking(){return on.checked&&!body.disabled&&canAsk&&val('discount_kind')==='special'&&+pct.value>MAX&&+pct.value<=ASK;}
 function val(n){var r=box.querySelector('input[name="'+n+'"]:checked');return r?r.value:'';}
 function pkg(){return !!(form.elements.package_id&&form.elements.package_id.value);}
 function svc(){return (data.services||[]).find(function(s){return s.id===form.elements.service_id.value;});}
 var famBox=box.querySelector('[data-rbd-fam]'),note=box.querySelector('[data-rbd-note]'),famFor='',famData=null;
 function rpc(a,p){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_reception_family',{p_workspace:ws,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});}
 function patientId(){return form.elements.patient_id&&form.elements.patient_id.value||'';}
 /* 20261126170000 «خصم العاملين بالمركز»: only an ACTIVE employee whose HR phone is the patient's phone (server clinic_reception_staff_discount) */
 var staffBox=box.querySelector('[data-rbd-staff]'),staffSel=box.querySelector('[data-rbd-staff-sel]'),staffNote=box.querySelector('[data-rbd-staff-note]'),staffFor='';
 function loadStaff(force){var pid=patientId();if(!pid){staffFor='';staffSel.innerHTML='<option value="">اختار المريض الأول</option>';staffNote.textContent='';return;}if(!force&&staffFor===pid)return;staffFor=pid;
  staffSel.innerHTML='<option value="">جاري التحميل…</option>';var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c){staffNote.textContent='تعذر الاتصال';return;}
  var keep=(ctx&&ctx.appointment&&ctx.appointment.discount_staff_id)||'';
  Promise.resolve(c.rpc('clinic_reception_staff_discount',{p_workspace:ws,p_patient:pid,p_day:(form.elements.day&&form.elements.day.value)||null})).then(function(r){if(r&&r.error)throw r.error;if(staffFor!==pid)return;var l=(r&&r.data&&r.data.staff)||[];
   staffSel.innerHTML=l.length?l.map(function(x){return '<option value="'+esc(x.id)+'"'+(x.id===keep||l.length===1?' selected':'')+'>'+esc(x.name+' — '+x.code+(x.relation&&x.relation!=='self'?' (المريض '+relName(x.relation)+' الموظف)':' (المريض نفسه)'))+'</option>';}).join(''):'<option value="">مفيش موظف مطابق</option>';
   staffNote.textContent=l.length?'الموظف شغال في الموارد البشرية — والمريض هو نفسه (نفس رقم التليفون) أو قريبه من الدرجة الأولى مربوط في «أفراد العيلة».':'المريض مش متسجّل كموظف شغال بنفس رقم التليفون، ومش مربوط في «أفراد العيلة» بموظف شغال — خصم العاملين للموظف وقرايبه من الدرجة الأولى بس. لو قريب موظف: اربطه من «كارت العيلة» ← «+ اربطه بقريب».';staffNote.className=l.length?'rbd-ok':'rbd-warn';paint();})
   .catch(function(e){staffSel.innerHTML='<option value="">—</option>';staffNote.className='rbd-warn';staffNote.textContent=(e&&e.message)||'تعذر تحميل الموظفين';});}
 function loadFam(force){var pid=patientId();if(!pid){famData=null;famFor='';drawFam();return;}if(!force&&famFor===pid)return;famFor=pid;famData=null;famBox.innerHTML='<p class="rbd-note">جاري حساب خصم العيلة…</p>';
  rpc('list',{patient_id:pid}).then(function(d){if(famFor!==pid)return;famData=d;drawFam();paint();loadLegacy(pid);}).catch(function(e){famBox.innerHTML='<p class="rbd-warn">'+esc((e&&e.message)||'تعذر تحميل العيلة')+'</p>';});}
 /* 20261125140000: family-card visits from the OLD system — counted only after approval (clinic_reception_family_legacy) */
 function lrpc(a,p){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_reception_family_legacy',{p_workspace:ws,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});}
 function loadLegacy(pid){lrpc('status',{patient_id:pid}).then(function(l){if(famFor!==pid||!famData)return;famData.legacy=l;drawFam();}).catch(function(){});}
 function legacyHtml(l){if(!l)return '';var es=l.entries||[],ap=es.find(function(e){return e.status==='approved';}),pe=es.find(function(e){return e.status==='pending';}),last=es[0];
  var who=function(e){var ab=(e.approved_by||[]).filter(Boolean);return [e.created_by?'سجّلها '+esc(e.created_by):'',ab.length?'اعتمدها '+esc(ab.join(' و ')):''].filter(Boolean).join(' · ');};
  return '<div class="rbd-legacy" data-rbd-legacy><div class="rbd-l">زيارات كارت العيلة السابقة (السيستم القديم)</div>'+
   (ap?'<p class="rbd-ok" data-rbd-legacy-approved>✓ '+esc(ap.visits)+' زيارة معتمدة'+(ap.patient_id!==famFor?' (على ملف '+esc(ap.patient)+')':'')+' — بتتحسب في خطوة الخصم'+(who(ap)?'. '+who(ap):'')+'</p>':'')+
   (pe?'<p class="rbd-note" data-rbd-legacy-pending>⏳ '+esc(pe.visits)+' زيارة مستنية الاعتماد (السوبر أدمن أو المدير المالي)'+(l.required>1?' — محتاجة '+esc(l.required)+' اعتمادات':'')+(who(pe)?' — '+who(pe):'')+'. مش بتتحسب لحد ما تتعتمد.</p>':'')+
   (last&&last.status==='rejected'?'<p class="rbd-warn" data-rbd-legacy-rejected>✗ آخر طلب ('+esc(last.visits)+' زيارة) اترفض: '+esc(last.review_note||'')+'</p>':'')+
   (!ap&&!pe&&!(last&&last.status==='rejected')?'<p class="rbd-note">مفيش زيارات قديمة متسجّلة للعيلة دي.</p>':'')+
   (l.can_request?'<button type="button" class="btn" data-rbd-legacy-open>'+(ap?'تعديل الزيارات السابقة':'+ زيارات كارت العيلة السابقة (السيستم القديم)')+'</button><div class="rbd-linkbox" data-rbd-legacy-box hidden></div>':'')+'</div>';}
 function openLegacy(){var lb=famBox.querySelector('[data-rbd-legacy-box]'),pid=famFor;lb.hidden=false;
  /* owner 2026-12-13 (reception meeting, option «الحل التالت»): a family that started on the old system tells its CURRENT percent —
     the screen turns it into the old-visit count the server already understands (next visit = that percent), the family-card
     image becomes required, and it still goes to the same approvers (clinic_reception_family_legacy 'request'); nothing is applied
     before approval. Typing the count directly stays as it was. */
  var l0=(famData&&famData.legacy)||{},apv=((l0.entries||[]).find(function(e){return e.status==='approved';})||{}).visits||0,newUsed=Math.max(0,(+l0.used||0)-(+apv||0));
  lb.innerHTML='<div class="rbd-row" data-rbd-lg-pcts><span class="rbd-l">العيلة وصلت لنسبة كام بكارت العيلة قبل السيستم؟ <small>(الزيارة الجاية بالنسبة دي بعد الاعتماد — صورة الكارت إجباري)</small></span><span class="rbd-chips">'+[20,30,40,50].map(function(p){return '<button type="button" class="rbd-chip" data-rbd-lg-pct="'+p+'" aria-pressed="false">'+p+'٪</button>';}).join('')+'</span><small class="rbd-note" data-rbd-lg-pct-note></small></div>'+
   '<label class="rbd-row"><span class="rbd-l">عدد زيارات كارت العيلة اللي العيلة خدتها على السيستم القديم</span><input type="number" min="0" max="500" step="1" inputmode="numeric" data-rbd-lg-n></label>'+
   '<label class="rbd-row"><span class="rbd-l">السبب</span><input type="text" maxlength="300" data-rbd-lg-why placeholder="مثلاً: العيلة كانت ماشية بكارت العيلة قبل الداشبورد"></label>'+
   '<div class="rbd-row"><span class="rbd-l">الإثبات: مستند…</span>'+(w.SSMPDUploadBox?w.SSMPDUploadBox.html({accept:'image/*,application/pdf',attr:'data-rbd-lg-f',kind:'discount',compact:true,live:false,take:'📷 صوّر المستند',wrap:'data-ub-label="مستند" data-ub-max="8388608"'}):'<input type="file" accept="image/*,application/pdf" capture="environment" data-rbd-lg-f>')+'<small class="rbd-up" data-rbd-lg-up role="status"></small></div>'+
   '<label class="rbd-row"><span class="rbd-l">…أو ملاحظة (مثلاً: دفتر الاستقبال صفحة كام)</span><input type="text" maxlength="500" data-rbd-lg-note></label>'+
   '<button type="button" class="btn btn-primary" data-rbd-lg-go>ابعت للاعتماد</button>';
  var proof='',f=lb.querySelector('[data-rbd-lg-f]'),upl=lb.querySelector('[data-rbd-lg-up]'),pct=0,pctN=null,nIn=lb.querySelector('[data-rbd-lg-n]'),pNote=lb.querySelector('[data-rbd-lg-pct-note]');
  lb.querySelectorAll('[data-rbd-lg-pct]').forEach(function(b){b.onclick=function(){pct=+b.getAttribute('data-rbd-lg-pct');
   /* next percent = 10 × ((old + new-system family visits) mod 5 + 1) → old visits that make the NEXT visit «pct» */
   pctN=((pct/10-1-newUsed)%5+5)%5;nIn.value=String(pctN);
   lb.querySelectorAll('[data-rbd-lg-pct]').forEach(function(x){x.setAttribute('aria-pressed',String(x===b));});
   var why=lb.querySelector('[data-rbd-lg-why]');if(!why.value.trim())why.value='العيلة كانت ماشية بكارت العيلة قبل السيستم ووصلت '+pct+'٪';
   pNote.textContent='= '+pctN+' زيارة قديمة'+(newUsed?' (+ '+newUsed+' زيارة على السيستم الجديد)':'')+' → الزيارة الجاية بخصم '+pct+'٪ بعد الاعتماد. ارفع صورة كارت العيلة تحت.';};});
  nIn.addEventListener('input',function(){if(pctN!==null&&nIn.value.trim()!==String(pctN)){pct=0;pctN=null;pNote.textContent='';lb.querySelectorAll('[data-rbd-lg-pct]').forEach(function(x){x.setAttribute('aria-pressed','false');});}});
  f.addEventListener('change',function(e){e.stopPropagation();var x=f.files&&f.files[0];proof='';if(!x)return;if(x.size>8*1024*1024){upl.textContent='الملف أكبر من ٨ ميجا';clr(f);return;}upl.textContent='جاري الرفع…';uploadCard(ws,x).then(function(p){proof=p;upl.textContent='اترفع ✓';}).catch(function(err){upl.textContent='الرفع ما نجحش: '+((err&&err.message)||'حاول تاني');clr(f);});});
  lb.querySelector('[data-rbd-lg-go]').onclick=function(){var n=lb.querySelector('[data-rbd-lg-n]').value.trim(),why=lb.querySelector('[data-rbd-lg-why]').value.trim(),nt=lb.querySelector('[data-rbd-lg-note]').value.trim();
   if(!/^[0-9]+$/.test(n)){upl.textContent='اكتب عدد الزيارات (رقم صحيح 0 أو أكتر)';return;}if(why.length<3){upl.textContent='اكتب السبب';return;}if(pct&&!proof){upl.textContent='ارفع صورة كارت العيلة — إجباري لما تختار النسبة';return;}if(!proof&&nt.length<5){upl.textContent='ارفع مستند أو اكتب ملاحظة الإثبات';return;}
   var bt=this;bt.disabled=true;lrpc('request',{patient_id:pid,visits:n,reason:why,proof_path:proof,proof_note:nt}).then(function(l){if(famData){famData.legacy=l;drawFam();}if(w.SSMPDToast)w.SSMPDToast.show('اتبعت للاعتماد ✓ — الزيارات القديمة بتتحسب بعد الاعتماد');})
    .catch(function(err){bt.disabled=false;upl.textContent=(err&&err.message)||'تعذر الحفظ';});};}
 function relName(k){var r=REL.find(function(x){return x[0]===k;});return r?r[1]:'';}
 function drawFam(){if(!famData){if(!patientId())famBox.innerHTML='<p class="rbd-note">اختار المريض الأول.</p>';return;}var d=famData,step=d.visit_no||1;
  famBox.innerHTML='<div class="rbd-famhead">'+(d.members.length?'العيلة: '+(d.members.length+1)+' ملفات':'المريض لوحده (صاحب الكارت)')+' — الزيارة دي رقم <b>'+step+'</b> بخصم كارت العيلة</div>'+
   '<div class="rbd-steps">'+[10,20,30,40,50].map(function(v,i){return '<span class="rbd-st'+(i+1<step?' done':i+1===step?' now':'')+'">'+v+'٪</span>';}).join('')+'</div>'+
   (d.members.length?'<ul class="rbd-list">'+d.members.map(function(m){return '<li>'+esc(m.name)+(m.via==='link'?' — '+esc(relName(m.relation))+' — مستند ✓':' — نفس رقم التليفون')+'</li>';}).join('')+'</ul>':'')+
   (d.visits.length?'<ul class="rbd-list rbd-muted">'+d.visits.slice(-4).map(function(v){return '<li>'+esc(v.day)+' — '+esc(v.name)+' — '+esc(+v.percent)+'٪</li>';}).join('')+'</ul>':'')+
   (d.linked?'<p class="rbd-ok">✓ المريض مربوط بالعيلة ومستند القرابة متسجّل.</p>':'<p class="rbd-note">لو المريض قريب لحد عنده كارت العيلة: اربطه الأول.</p>')+
   legacyHtml(d.legacy)+'<button type="button" class="btn" data-rbd-link>+ اربطه بقريب</button><div class="rbd-linkbox" data-rbd-linkbox hidden></div>';
  famBox.querySelector('[data-rbd-link]').onclick=openLink;var lo=famBox.querySelector('[data-rbd-legacy-open]');if(lo)lo.onclick=openLegacy;}
 function openLink(){var lb=famBox.querySelector('[data-rbd-linkbox]'),pid=patientId();lb.hidden=false;
  lb.innerHTML='<label class="rbd-row"><span class="rbd-l">القريب</span><select data-rbd-rel-p><option value="">اختار الملف</option>'+(data.patients||[]).filter(function(p){return p.id!==pid;}).map(function(p){return '<option value="'+esc(p.id)+'">'+esc((p.file_no?p.file_no+' — ':'')+p.name+(p.phone?' — '+p.phone:''))+'</option>';}).join('')+'</select></label>'+
   '<div class="rbd-row"><span class="rbd-l">صلة القرابة</span>'+chips('rbd_relation',REL,'spouse')+'</div>'+
   '<div class="rbd-row"><span class="rbd-l">مستند إثبات القرابة (إجباري)</span>'+(w.SSMPDUploadBox?w.SSMPDUploadBox.html({accept:'image/*,application/pdf',attr:'data-rbd-rel-f',kind:'relation',compact:true,live:false,take:'📷 صوّر المستند',wrap:'data-ub-label="" data-ub-max="8388608"'}):'<input type="file" accept="image/*,application/pdf" capture="environment" data-rbd-rel-f>')+'<small class="rbd-up" data-rbd-rel-up role="status"></small></div>'+
   '<button type="button" class="btn btn-primary" data-rbd-rel-go>اربط</button>';
  ['[data-rbd-rel-p]','[data-rbd-rel-f]'].forEach(function(q){var el=lb.querySelector(q);if(el){el.name='';}});
  lb.querySelectorAll('input[name="rbd_relation"]').forEach(function(r){r.removeAttribute('required');});
  var proof='',f=lb.querySelector('[data-rbd-rel-f]'),upl=lb.querySelector('[data-rbd-rel-up]');
  f.addEventListener('change',function(e){e.stopPropagation();var x=f.files&&f.files[0];proof='';if(!x)return;if(x.size>8*1024*1024){upl.textContent='الملف أكبر من ٨ ميجا';clr(f);return;}upl.textContent='جاري الرفع…';uploadCard(ws,x).then(function(p){proof=p;upl.textContent='اترفع ✓';}).catch(function(err){upl.textContent='الرفع ما نجحش: '+((err&&err.message)||'حاول تاني');clr(f);});});
  lb.querySelector('[data-rbd-rel-go]').onclick=function(){var rid=lb.querySelector('[data-rbd-rel-p]').value,rel=(lb.querySelector('input[name="rbd_relation"]:checked')||{}).value;
   if(!rid){upl.textContent='اختار القريب';return;}if(!proof){upl.textContent='ارفع مستند إثبات القرابة';return;}var bt=this;bt.disabled=true;
   rpc('link',{patient_id:pid,relative_id:rid,relation:rel,proof_path:proof}).then(function(){loadFam(true);}).catch(function(err){bt.disabled=false;upl.textContent=(err&&err.message)||'تعذر الربط';});};}
 /* the discount (a pasted «فيزيتا شامل» message fills it before anyone picked who pays) waits while «المريض بيدفع» is not picked, and comes back with it;
    when another payer or a package is picked it is off, and the screen says so — it used to go for good without a word (check L-F02) */
 var kept=false,told=false;
 function keep(p,pk){var picked=pkg()||(pk&&pk!=='none');if(p&&on.checked){on.checked=false;kept=true;}else if(!p&&kept){kept=told=false;if(!on.disabled&&!on.checked)on.checked=true;syncClear();}
  if(p&&kept&&picked&&!told){told=true;if(w.SSMPDToast)w.SSMPDToast.show('الخصم اتشال من الحجز ده: بيتطبق مع «المريض بيدفع» بس'+(pkg()?'، ومن غير باكج':'')+'. لو رجعت لها هيرجع لوحده.','warning');}}
 function paint(){var pk=form.getAttribute('data-payer'),p=pkg()||(payer&&pk!=='cash');box.hidden=p;keep(p,pk);body.hidden=!on.checked;body.disabled=!on.checked;
  nyPaint();var kind=val('discount_kind')||(payer?'vezeeta':'syndicate'),isSyn=kind==='syndicate',isVz=kind==='vezeeta',isFam=kind==='family',isNy=kind==='new_year',card=isSyn||isVz,mx=isNy?(+(nyNow()||{}).max||50):kind==='special'&&canAsk?ASK:(KMAX[kind]||MAX);
  var isStaff=kind==='staff',proof=isVz&&vzCheck();card=isSyn;proofEl.disabled=!on.checked||!isVz;proofEl.required=isVz&&!legacyVz;vzBox.hidden=!isVz;box.querySelector('[data-rbd-proofnote]').hidden=!proof;syn.hidden=!card;reason.hidden=kind!=='special';famBox.hidden=!isFam;staffBox.hidden=!isStaff;staffSel.disabled=!on.checked||!isStaff;if(on.checked&&isStaff)loadStaff(false);
  Array.prototype.forEach.call(syn.querySelectorAll('input'),function(i){i.disabled=!on.checked||!card;});
  ['[data-rbd-org]','[data-rbd-orgn]'].forEach(function(q){var el=box.querySelector(q);el.hidden=!isSyn;el.querySelectorAll('input').forEach(function(i){i.disabled=!on.checked||!isSyn;});});
  var ri=reason.querySelector('input');ri.disabled=!on.checked||kind!=='special';ri.required=kind==='special';var ask=asking();ri.setCustomValidity(ask&&ri.value.trim()&&ri.value.trim().length<5?'اكتب سبب الخصم (5 أحرف على الأقل)':'');
  pct.max=String(mx);pct.readOnly=isVz||isFam;
  if(isVz)pct.value='40';else if(isFam){if(on.checked)loadFam(false);pct.value=famData?String(famData.next_percent):'';}
  orgl.textContent=ORG_LABEL[val('discount_org_type')]||'اسم الجهة';
  var day=form.elements.day&&form.elements.day.value;if(day)exp.min=day;
  var s=svc(),q=Math.max(1,+(form.elements.quantity&&form.elements.quantity.value)||1),pr=preview(nyPrice(s)*q,pct.value,netOf(s,nyPrice(s),q));
  sum.hidden=!(on.checked&&pr)||ask;askBox.hidden=!(ask&&pr);askBox.innerHTML=ask&&pr?'<b class="rbd-ask-w">يحتاج إلى موافقة</b> <p>يُحفظ الحجز الآن بالسعر الأصلي <b>'+money(pr.price)+'</b>، ويُرسل طلب خصم '+esc(+pct.value)+'% للموافقة. بعد الموافقة يدفع المريض <b>'+money(pr.net)+'</b>.</p> <p class="rbd-ask-m">تكفي موافقة واحدة: المدير المباشر أو المدير المالي أو السوبر أدمن أو المدير العام.</p>':'';if(pr&&!ask){var who=isSyn?(form.elements.discount_org_name.value.trim()||''):isVz?'فيزيتا شامل':isFam?'كارت العيلة'+(famData?' — الزيارة '+famData.visit_no:''):isStaff?'العاملين بالمركز':isNy?'خصم رأس السنة':'خصم خاص';
   sum.innerHTML='<span>السعر</span><s>'+money(pr.price)+'</s><span>'+(isNy?'خصم رأس السنة ('+esc(+pct.value)+'٪)':'الخصم ('+esc(+pct.value)+'٪'+(who?' — '+esc(who):'')+')')+'</span><span>− '+money(pr.off)+'</span><span>المريض يدفع</span><b>'+money(pr.net)+'</b>'+(isStaff?'<small data-rbd-staff-sup>لو في سعر الخدمة مستلزمات، الخصم على جزء الخدمة بس — المبلغ النهائي بيظهر بعد الحفظ.</small>':'');}
  note.textContent=isNy?'خصم رأس السنة: النسبة من 1 لحد '+mx+'٪ على الخدمة دي بس، بتتطبّق من غير مراجعة لما المريض يوصل، ونصيب الطبيب بيتحسب على السعر بعد الخصم. قبل الحفظ هتطلع رسالة تأكيد.':isStaff?'خصم العاملين بالمركز للموظف الشغال وقرايبه من الدرجة الأولى (زوج/زوجة، ابن/بنت، أب/أم، أخ/أخت) المربوطين في «أفراد العيلة». اكتب النسبة لحد ٤٠٪، وبتتطبّق من غير مراجعة على سعر الخدمة بس — المستلزمات اللي في سعر الخدمة بسعرها الكامل. مفيش خصم تاني على نفس الزيارة.':isVz?'«فيزيتا شامل» مالوش كارت — الإثبات هو رسالة فيزيتا (SMS) اللي فيها Shamel ورقم تليفون المريض وفرع حدائق الأهرام. النسبة ثابتة ٤٠٪، بتتطبّق لما المريض يوصل. مفيش خصم تاني على نفس الزيارة.':isFam?'السيستم بيحسب النسبة: ١٠٪ أول زيارة وتزيد ١٠٪ كل زيارة للمريض أو أي حد من عيلته لحد ٥٠٪، وبعدها ترجع ١٠٪. بتتحسب لما المريض يوصل.':kind==='special'&&canAsk?'حتى 30% يُطبَّق مباشرة عند وصول المريض. من 31% إلى 50% يلزم سبب واضح وموافقة واحدة. يُسمح بخصم واحد لكل زيارة، ولا يُجمع مع عرض أو سعر تعاقد.':'الخصم بيتطبّق على الخدمة لما المريض يوصل. أقصى خصم ٣٠٪. الحجز اللي عليه الخصم ده مايتعملوش أي خصم تاني ولا سعر تعاقد.';
  var big=on.checked&&!isVz&&!isFam&&+pct.value>mx;warn.hidden=!big;if(big)warn.textContent=isNy?'أقصى خصم رأس السنة '+mx+'٪ — قلّل النسبة.':isStaff?'أقصى خصم للعاملين بالمركز ٤٠٪ — قلّل النسبة.':kind==='special'&&canAsk?'أقصى نسبة يمكن طلبها من الحجز 50%. النسبة الأعلى تُطلب بعد وصول المريض من «خصم استثنائي».':'أقصى خصم على الحجز ٣٠٪ — قلّل النسبة.';if(clear)syncClear();}
 if(form.elements.patient_id)form.elements.patient_id.addEventListener('change',function(){famFor='';staffFor='';if(val('discount_kind')==='staff'&&on.checked)loadStaff(true);if(val('discount_kind')==='family'&&on.checked)loadFam(true);});
 file.addEventListener('change',function(){var f=file.files&&file.files[0];path.value='';if(!f)return;if(f.size>8*1024*1024){up.textContent='الصورة أكبر من ٨ ميجا — صوّرها تاني';clr(file);return;}
  up.textContent='جاري رفع الصورة…';uploadCard(ws,f).then(function(p){path.value=p;up.textContent='اترفعت ✓';}).catch(function(e){up.textContent='الرفع ما نجحش: '+((e&&e.message)||'حاول تاني');clr(file);});});
 path.addEventListener('invalid',function(){up.textContent='ارفع صورة الكارنيه';});
 /* owner 2026-11-23 (20261123060000): editing a booking shows its discount; unticking it sends discount_kind '' (clears it) */
 var ap=ctx&&ctx.appointment,clear=box.querySelector('[data-rbd-clear]');
 if(ap&&ap.discount_kind&&ap.discount_kind!=='offer'&&ap.discount_kind!=='entity'&&!(payer&&ap.discount_kind==='syndicate')){on.checked=true;var setR=function(n,v){var x=box.querySelector('input[name="'+n+'"][value="'+v+'"]');if(x)x.checked=true;};setR('discount_kind',ap.discount_kind);if(ap.discount_org_type)setR('discount_org_type',ap.discount_org_type);
  [['discount_org_name',ap.discount_org_name],['discount_card_no',ap.discount_card_no],['discount_card_expiry',ap.discount_card_expiry],['discount_card_path',ap.discount_card_path],['discount_reason',ap.discount_reason],['discount_percent',ap.discount_percent!=null?String(+ap.discount_percent):'']].forEach(function(x){var el=form.elements[x[0]];if(el&&x[1]!=null&&el.type!=='radio')el.value=x[1];});
  if(ap.discount_card_path)up.textContent='صورة الكارت متسجّلة ✓ (ارفع تاني لو اتغيّرت)';
  if(ap.discount_kind==='vezeeta'){if(ap.discount_proof_text)proofEl.value=ap.discount_proof_text;else legacyVz=true;}}
 /* «مصدر الحجز: نقابة / نادي» is only where the booking came from — the price changes from the discount box */
 var src=form.elements.source,srcHint=null;if(src&&src.closest){srcHint=document.createElement('small');srcHint.className='rbd-srchint';srcHint.setAttribute('data-rbd-srchint','');srcHint.textContent=payer?'ده مصدر الحجز بس — خصم النقابة / النادي من «طريقة الدفع» فوق':'ده مصدر الحجز بس — الخصم من خانة «خصم» تحت';srcHint.hidden=true;(src.closest('label')||src).after(srcHint);
  var hint=function(){srcHint.hidden=!(src.value==='syndicate'||src.value==='club');};src.addEventListener('change',hint);hint();}
 /* a booking that already has a live request: shown here with «سحب الطلب»; no other discount beside it (one discount per visit) */
 if(ap&&!ctx.order&&ap.id){var live=document.createElement('section');live.className='rbd-live';live.setAttribute('data-rbd-live','');live.setAttribute('data-wide','');live.hidden=true;box.before(live);
  var ask1=function(a,p){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذّر الاتصال. حاول مرة أخرى.'));return Promise.resolve(c.rpc('clinic_reception_line_relief',{p_workspace:ws,p_action:a,p_payload:p,p_token:null})).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});};
  var showLive=function(){return ask1('booking',{appointment_id:ap.id}).then(function(d){var r=d&&d.relief;if(!form.isConnected)return;if(!r||!r.for_booking||['pending','approved','rejected'].indexOf(r.status)<0){live.hidden=true;box.classList.remove('is-held');return;}
   var held=r.status!=='rejected';box.classList.toggle('is-held',held);if(held&&on.checked){on.checked=false;paint();syncClear();}
   live.innerHTML='<div class="rbd-live-h"><b>طلب خصم '+esc(+r.percent)+'%</b><span class="rbd-live-w st-'+esc(r.status)+'">'+(r.status==='pending'?'في انتظار الموافقة':r.status==='approved'?'تمت الموافقة':'لم تتم الموافقة')+'</span></div>'+
    '<p>السعر قبل الخصم <b>'+money(r.price_before)+'</b> · بعد الخصم <b>'+money(r.price_after)+'</b></p><p class="rbd-ask-m">السبب: '+esc(r.reason)+' · أرسله '+esc(r.created_by_name||'')+(r.decided_by_name?' · القرار: '+esc(r.decided_by_name):'')+(r.decision_note?' · '+esc(r.decision_note):'')+'</p>'+
    (r.status==='pending'?'<p class="rbd-ask-m">الحجز محفوظ بالسعر الأصلي إلى أن تتم الموافقة.</p>':r.status==='approved'?'<p class="rbd-ask-m">يُطبَّق الخصم تلقائيًا عند تسجيل وصول المريض.</p>':'')+
    (r.can_withdraw?'<button type="button" class="btn" data-rbd-withdraw>'+(r.status==='approved'?'إلغاء الخصم المعتمد':'سحب الطلب')+'</button>':'');live.hidden=false;
   var wb=live.querySelector('[data-rbd-withdraw]');if(wb)wb.onclick=function(){wb.disabled=true;ask1('cancel',{id:r.id}).then(function(){if(w.SSMPDToast)w.SSMPDToast.show('سُحب طلب الخصم. الحجز بالسعر الأصلي.');return showLive();}).catch(function(e){wb.disabled=false;if(w.SSMPDToast)w.SSMPDToast.show((e&&e.message)||'تعذّر سحب الطلب','error');});};
  }).catch(function(){live.hidden=true;});};
  showLive();}
 function syncClear(){if(clear)clear.disabled=on.checked||!(ap&&ap.discount_kind)||!!form.querySelector('[data-rof-kind]:not([disabled])');}
 /* ---- «خصم رأس السنة» (owner 2026-12-19, mockup new-year-derm-discount p1–p4): chip, presets, hint, choice card, confirmation ---- */
 function nyDay(){return (form.elements.day&&form.elements.day.value)||cairoToday();}
 function nySid(){return form.elements.service_id&&form.elements.service_id.value;}
 function nyNow(){return nyCamp(data,nySid(),nyDay());}
 function netOf(s,price,q){var C=w.SSMPDQtyCap,u=C&&C.afterDiscount&&s?C.afterDiscount(ctx&&ctx.workspace,s.code,price,pct.value):null;return u==null?null:u*q;}
 function nyBase(s){var c=nyNow();return s&&c&&c.offer_base&&c.offer_base[s.id]!=null?+c.offer_base[s.id]:null;}
 function nyOrderPrice(){var o=ctx&&ctx.order,sel=form.elements.order_id;if(!o||!sel)return null;var oid=sel.value,ord=(data.orders||[]).find(function(x){return x.id===oid;});return ord?+ord.price:null;}
 function nyPrice(s){var base=s&&val('discount_kind')==='new_year'&&offerNow()?nyBase(s):null;if(base!=null)return base;var op=nyOrderPrice();return op!=null?op:(s?+s.price:0);}
 var nyChip=box.querySelector('input[name="discount_kind"][value="new_year"]'),nyOff=box.querySelector('[data-rbd-ny-off]'),nyPre=box.querySelector('[data-rbd-ny-presets]'),nyHint=box.querySelector('[data-rbd-ny-hint]');
 function nyPaint(){if(!nyChip)return;var open=!!nyCamp(data,null,nyDay()),ok=!!nyNow(),lab=nyChip.closest('label');lab.hidden=!open;nyChip.disabled=!ok;lab.classList.toggle('is-off',open&&!ok);
  if(nyChip.checked&&!ok){nyChip.checked=false;var first=box.querySelector('input[name="discount_kind"]:not([value="new_year"])');if(first)first.checked=true;}
  var c=nyCamp(data,null,nyDay())||{};nyOff.hidden=!(open&&!ok&&on.checked);nyOff.textContent='«خصم رأس السنة» متاح للجلدية والتجميل ونحت وتنسيق القوام فقط. هذه الخدمة ليست ضمن العرض.';
  var isNy=nyChip.checked;nyPre.hidden=!isNy;nyHint.hidden=!isNy;nyHint.textContent='حتى '+(+c.max||50)+'٪ — الجلدية والتجميل فقط حتى '+nyFmt(c.valid_to)+'. لا يُجمع مع أي خصم آخر أو تأمين أو تعاقد أو باقة.';
  box.querySelectorAll('[data-rbd-ny-p]').forEach(function(b){b.setAttribute('aria-pressed',String(isNy&&String(+pct.value)===b.getAttribute('data-rbd-ny-p')));});
  var kr=box.querySelector('.rbd-row .rbd-chips[role="radiogroup"]');if(kr)kr.closest('.rbd-row').hidden=!!(offerNow()&&nyNow());}
 box.querySelectorAll('[data-rbd-ny-p]').forEach(function(b){b.addEventListener('click',function(){pct.value=b.getAttribute('data-rbd-ny-p');pct.dispatchEvent(new Event('input',{bubbles:true}));if(!choice.hidden)drawChoice();});});
 /* a Candela line on an offer price: ONE of the offer price or «خصم رأس السنة» on the base price — never both (p4) */
 var choice=document.createElement('div');choice.className='rbd-ny-choice';choice.setAttribute('data-rbd-ny-choice','');choice.hidden=true;box.insertBefore(choice,box.firstChild);var pick='offer';
 function drawChoice(){var s=svc(),c=nyNow();if(!s||!c){choice.hidden=true;return;}var q=Math.max(1,+(form.elements.quantity&&form.elements.quantity.value)||1),offerP=Math.round((nyOrderPrice()!=null?nyOrderPrice():+s.price)*q*100)/100,base=nyBase(s),p=+pct.value||0;
  var nyPr=base!=null&&p>0?preview(base*q,p,netOf(s,base,q)):null,nyNet=nyPr?nyPr.net:null,ev=s.pricing_evidence||{};
  choice.innerHTML='<div class="rbd-l">اختار عرض واحد</div>'+
   '<button type="button" class="rbd-ny-card'+(pick==='offer'?' is-on':'')+'" role="radio" aria-checked="'+(pick==='offer')+'" data-rbd-ny-pick="offer"><span class="rbd-ny-dot"></span><span class="rbd-ny-t">سعر عرض النبضات<small>'+esc(ev.reason||'سعر العرض')+' — سعر ثابت</small></span><b>'+money(offerP)+'</b></button>'+
   '<button type="button" class="rbd-ny-card'+(pick==='new_year'?' is-on':'')+'" role="radio" aria-checked="'+(pick==='new_year')+'" data-rbd-ny-pick="new_year"'+(base==null?' disabled':'')+'><span class="rbd-ny-dot"></span><span class="rbd-ny-t">خصم رأس السنة<small>'+(base==null?'مفيش سعر أساسي للخدمة دي':(p?p+'٪ من '+money(base*q)+' ← '+money(nyNet):'اختار النسبة')+' · النسبة لحد '+(+c.max)+'٪')+'</small></span><b>'+(nyNet!=null?money(nyNet):'—')+'</b></button>'+
   (nyNet!=null?'<p class="rbd-ny-diff" data-rbd-ny-diff>'+(nyNet<offerP?'الفرق: خصم رأس السنة أوفر للمريض بـ '+money(offerP-nyNet):nyNet>offerP?'سعر عرض النبضات أوفر بـ '+money(nyNet-offerP):'نفس السعر')+'</p>':'')+
   '<p class="rbd-note">لا يمكن اختيار الاتنين معاً. لو اخترت «خصم رأس السنة» السعر يرجع للأساسي'+(base!=null?' ('+money(base*q)+')':'')+' والنسبة تتحسب عليه، وتطلع رسالة التأكيد.</p>';
  choice.querySelectorAll('[data-rbd-ny-pick]').forEach(function(b){b.onclick=function(){if(b.disabled)return;pick=b.getAttribute('data-rbd-ny-pick');
   if(pick==='new_year'){on.disabled=false;on.checked=true;nyChip.checked=true;if(!pct.value)pct.value=String((c.presets||[40])[2]||40);}else{on.checked=false;}
   on.dispatchEvent(new Event('change',{bubbles:true}));drawChoice();};});}
 /* «تأكد من نسبة خصم رأس السنة» once per save (owner answer 5); «رجوع» / ✕ go back to the same form with the same data */
 var nyOk=false;
 function nyConfirm(go){var s=svc()||{},c=nyNow()||{},q=Math.max(1,+(form.elements.quantity&&form.elements.quantity.value)||1),pr=preview(nyPrice(s)*q,pct.value,netOf(s,nyPrice(s),q))||{price:0,off:0,net:0},pt=(data.patients||[]).find(function(x){return x.id===patientId();})||{};
  var ov=document.createElement('div');ov.className='modal-backdrop rbd-ny-confirm';ov.setAttribute('data-rbd-ny-confirm','');
  ov.innerHTML='<section class="modal" role="dialog" aria-modal="true" aria-labelledby="rbd-ny-title"><header class="modal-head"><button type="button" class="btn rbd-ny-back" data-rbd-ny-back>→ رجوع</button><h3 id="rbd-ny-title">تأكد من نسبة خصم رأس السنة في الجلدية والتجميل</h3><button type="button" class="modal-close" data-rbd-ny-x aria-label="إغلاق">×</button></header>'+
   '<div class="rbd-ny-body"><div class="rbd-ny-big" dir="ltr">'+esc(+pct.value)+'%</div><dl class="rbd-ny-kv">'+
   (pt.name?'<dt>المريض</dt><dd>'+esc(pt.name)+'</dd>':'')+'<dt>الخدمة</dt><dd>'+esc(s.name||'')+'</dd><dt>القسم</dt><dd>'+esc(s.department||'')+'</dd>'+
   '<dt>السعر</dt><dd>'+money(pr.price)+'</dd><dt>الخصم</dt><dd>− '+money(pr.off)+'</dd><dt>المريض يدفع</dt><dd class="rbd-ny-net">'+money(pr.net)+'</dd></dl>'+
   '<p class="rbd-note">يُسجَّل باسم «'+esc(c.label||'خصم رأس السنة')+'» وباسمك. نصيب الطبيب يُحسب على السعر بعد الخصم.</p>'+
   '<footer><button type="button" class="btn btn-primary rbd-ny-go" data-rbd-ny-go>تأكيد الخصم</button><button type="button" class="btn" data-rbd-ny-cancel>رجوع</button></footer></div></section>';
  document.body.appendChild(ov);var back=function(){ov.remove();pct.focus();};
  ov.querySelector('[data-rbd-ny-x]').onclick=back;ov.querySelector('[data-rbd-ny-back]').onclick=back;ov.querySelector('[data-rbd-ny-cancel]').onclick=back;
  ov.onkeydown=function(e){if(e.key==='Escape'){e.preventDefault();e.stopPropagation();back();}};
  ov.querySelector('[data-rbd-ny-go]').onclick=function(){ov.remove();nyOk=true;go();};ov.querySelector('[data-rbd-ny-go]').focus();}
 function nyNeeds(){return on.checked&&!body.disabled&&val('discount_kind')==='new_year'&&!nyOk;}
 function nyResubmit(){if(typeof form.requestSubmit==='function')form.requestSubmit();else form.dispatchEvent(new Event('submit',{cancelable:true,bubbles:true}));}
 var origSubmit=form.onsubmit;
 if(typeof origSubmit==='function'){form.onsubmit=function(e){if(nyNeeds()&&form.checkValidity()){e.preventDefault();nyConfirm(nyResubmit);return false;}var r=origSubmit.call(this,e);nyOk=false;return r;};}
 else form.addEventListener('submit',function(e){if(nyNeeds()&&form.checkValidity()){e.preventDefault();e.stopImmediatePropagation();nyConfirm(nyResubmit);}else nyOk=false;},true);
 /* owner 2026-11-24 «العروض ملهاش اي خصومات تانية»: an offer-priced service takes no other discount (server 20261123200000) */
 var offerNote=document.createElement('p');offerNote.className='rbd-offer';offerNote.setAttribute('data-rbd-offer','');offerNote.textContent='السعر ده عرض — مفيش خصم تاني عليه';offerNote.hidden=true;box.appendChild(offerNote);
 function offerNow(){var o=ctx&&ctx.order;if(o)return isOfferOrder(o,data);return isOfferService(form.elements.service_id&&form.elements.service_id.value,data);}
 function offerGate(){var off=offerNow(),ch=off&&!!nyNow();offerNote.hidden=!off||ch;choice.hidden=!ch;on.closest('label').hidden=ch;if(ch){var want=pick==='new_year';on.disabled=false;if(on.checked!==want){on.checked=want;if(want&&nyChip)nyChip.checked=true;paint();syncClear();}drawChoice();return;}if(off&&on.checked){on.checked=false;paint();syncClear();}on.disabled=off;on.closest('label').classList.toggle('is-off',off);}
 if(w.SSMPDQtyCap&&w.SSMPDQtyCap.load&&ws)w.SSMPDQtyCap.load(ws).then(function(){if(form.isConnected)paint();});/* the pulse codes, for netOf */
 form.addEventListener('input',paint);form.addEventListener('change',paint);on.addEventListener('change',function(){paint();syncClear();});form.addEventListener('change',offerGate);paint();syncClear();offerGate();offersAttach(form,ctx,{box:box,on:on});}
/* «العروض» (owner 2026-12-20, 20261220130000): the offers picker under the service — lazy reception-offers.js */
function offersAttach(form,ctx,api){var go=function(){var K=w.SSMPDReceptionOffers;if(K&&K.attach)K.attach(form,ctx,api);};if(w.SSMPDReceptionOffers||!w.SSMPDLazy)return go();
 w.SSMPDLazy.css('assets/css/reception-offers.css?v=h-90a5090b7cf5');w.SSMPDLazy.script(['assets/js/reception/reception-offers.js?v=h-83373e9856b5']).then(go,function(){});}
/* «⋯ ← خصم» on a booked card (booking_discount) and on an arrived card while the service is still «ordered» (order_discount).
   c = the reception context {data, workspace, modal, command}. */
function dayOf(iso){try{return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(iso));}catch(_){return '';}}
var ASKED='أُرسل طلب الخصم للموافقة. الحجز محفوظ بالسعر الأصلي.';
function isAsk(p){return !!p&&p.discount_kind==='special'&&+p.discount_percent>MAX;}
function openForBooking(apId,c){var d=c.data||{},ap=(d.appointments||[]).find(function(x){return x.id===apId;});if(!ap)return false;
 if(ap.status!=='booked')throw new Error('الخصم على الحجز قبل الوصول بس — بعد الوصول استخدم «خصم على الزيارة»');
 if(ap.package_id)throw new Error('حجز الباكج بسعره المتعاقد عليه — مينفعش عليه خصم');
 var root=c.modal(ap.discount_kind?'تعديل / شيل الخصم':'خصم على الحجز','<input type="hidden" name="service_id" value="'+esc(ap.service_id)+'"><input type="hidden" name="patient_id" value="'+esc(ap.patient_id)+'"><input type="hidden" name="day" value="'+esc(dayOf(ap.starts_at))+'"><p class="rbd-note">'+esc((d.patients||[]).filter(function(p){return p.id===ap.patient_id;}).map(function(p){return p.name;})[0]||'')+'</p>',
  function(v){var p={id:ap.id};Object.keys(v).forEach(function(k){if(/^discount_/.test(k))p[k]=v[k];});if(!('discount_kind' in p)){if(!ap.discount_kind)throw new Error('علّم «خصم» واختار نوعه');p.discount_kind='';}
   return c.command('booking_discount',p,crypto.randomUUID()).then(function(r){if(w.SSMPDToast)w.SSMPDToast.show(isAsk(p)?ASKED:p.discount_kind?'اتسجّل الخصم على الحجز ✓ — بيتطبّق لما المريض يوصل':'اتشال الخصم من الحجز');return r;});},null,{ok:'حفظ الخصم'});
 if(!root)return true;var form=root.querySelector('form');enhance(form,{data:d,workspace:c.workspace,appointment:ap});
 var on=form.querySelector('[data-rbd-on]');if(!ap.discount_kind&&on){on.checked=true;on.dispatchEvent(new Event('change',{bubbles:true}));}return true;}
function openForVisit(apId,c){var d=c.data||{},ap=(d.appointments||[]).find(function(x){return x.id===apId;});if(!ap)return false;
 var visit=(d.visits||[]).find(function(v){return v.appointment_id===ap.id;});
 var today=dayOf(new Date().toISOString()),orders=visit?(d.orders||[]).filter(function(o){return o.visit_id===visit.id&&o.status==='ordered'&&!o.entitlement_id&&!(+o.discount>0)&&(!isOfferOrder(o,d)||!!campFor(d,o.service_id,today));}):[];if(visit&&!orders.length&&(d.orders||[]).some(function(o){return o.visit_id===visit.id&&o.status==='ordered'&&isOfferOrder(o,d);}))throw new Error('السعر ده عرض — مفيش خصم تاني عليه');
 if(ap.discount_kind)throw new Error('الزيارة دي عليها خصم بالفعل — خصم واحد بس لكل زيارة');
 if(!orders.length)throw new Error('مفيش خدمة لسه متنفذتش على الزيارة دي — الخصم قبل التحصيل بس');
 var svcName=function(o){return (o.snapshot&&o.snapshot.name)||((d.services||[]).find(function(s){return s.id===o.service_id;})||{}).name||'خدمة';};
 var root=c.modal('خصم على الزيارة (قبل التحصيل)','<label>الخدمة<select name="order_id" required>'+orders.map(function(o){return '<option value="'+esc(o.id)+'" data-svc="'+esc(o.service_id)+'" data-prov="'+esc(o.provider_id||'')+'">'+esc(svcName(o))+' — '+money(o.price*(o.quantity||1))+'</option>';}).join('')+'</select></label><input type="hidden" name="service_id" value="'+esc(orders[0].service_id)+'"><input type="hidden" name="provider_id" value="'+esc(orders[0].provider_id||'')+'"><input type="hidden" name="patient_id" value="'+esc(ap.patient_id)+'"><input type="hidden" name="day" value="'+esc(dayOf(new Date().toISOString()))+'">',
  function(v){if(!v.discount_kind)throw new Error('علّم «خصم» واختار نوعه');var p={order_id:v.order_id};Object.keys(v).forEach(function(k){if(/^discount_/.test(k))p[k]=v[k];});
   return c.command('order_discount',p,crypto.randomUUID()).then(function(r){if(w.SSMPDToast)w.SSMPDToast.show('اتسجّل الخصم ✓ — المريض يدفع '+money(r&&r.net));return r;});},null,{ok:'حفظ الخصم'});
 if(!root)return true;var form=root.querySelector('form'),sel=form.elements.order_id;sel.addEventListener('change',function(){form.elements.service_id.value=sel.options[sel.selectedIndex].getAttribute('data-svc');form.elements.provider_id.value=sel.options[sel.selectedIndex].getAttribute('data-prov')||'';form.dispatchEvent(new Event('change'));});
 enhance(form,{data:d,workspace:c.workspace,appointment:ap,order:true});var on=form.querySelector('[data-rbd-on]');if(on){on.checked=true;on.dispatchEvent(new Event('change',{bubbles:true}));}return true;}
/* which ⋯ item a card gets (shown only when the server would accept it) */
function canBooking(ap,d){return !!ap&&ap.status==='booked'&&!ap.package_id&&(!(d&&isOfferService(ap.service_id,d))||!!campFor(d,ap.service_id,dayOf(ap.starts_at)));}
function canVisit(ap,d){if(!ap||ap.discount_kind||(ap.status!=='arrived'))return false;var v=((d&&d.visits)||[]).find(function(x){return x.appointment_id===ap.id;});var today=dayOf(new Date().toISOString());return !!v&&((d.orders||[]).some(function(o){return o.visit_id===v.id&&o.status==='ordered'&&!o.entitlement_id&&!(+o.discount>0)&&(!isOfferOrder(o,d)||!!campFor(d,o.service_id,today));}));}
/* owner case 2026-11-23 (20261123130000): «نفس خصم الزيارة» — the visit's approved discount on every other ordered service */
function sameInfo(ap,d){if(!ap||ap.status!=='arrived'||ap.discount_kind==='new_year'||ap.discount_kind==='offer'||ap.discount_kind==='entity')return null;var v=((d&&d.visits)||[]).find(function(x){return x.appointment_id===ap.id;});if(!v)return null;
 var ords=(d.orders||[]).filter(function(o){return o.visit_id===v.id&&o.status!=='cancelled';}),ids=ords.map(function(o){return o.id;}),reqs=(d.discounts||[]);
 var appr=reqs.filter(function(r){return ids.indexOf(r.order_id)>=0&&r.status==='approved'&&+r.percent>0;}).sort(function(a,b){return b.percent-a.percent;})[0];if(!appr)return null;
 var todo=ords.filter(function(o){return o.status==='ordered'&&!o.entitlement_id&&!(+o.discount>0)&&!isOfferOrder(o,d)&&!reqs.some(function(r){return r.order_id===o.id&&(r.status==='pending'||r.status==='approved');});});
 return todo.length?{visit_id:v.id,percent:+appr.percent,count:todo.length}:null;}
function canSame(ap,d){return !!sameInfo(ap,d);}
function sameLabel(ap,d){var i=sameInfo(ap,d);return i?'نفس خصم الزيارة ('+i.percent+'٪) على باقي الخدمات':'';}
function applySame(apId,c){var d=c.data||{},ap=(d.appointments||[]).find(function(x){return x.id===apId;}),i=sameInfo(ap,d);if(!i)throw new Error('مفيش خدمات محتاجة نفس الخصم');
 return c.command('visit_same_discount',{visit_id:i.visit_id},crypto.randomUUID()).then(function(r){if(w.SSMPDToast)w.SSMPDToast.show('اتطبّق نفس خصم الزيارة '+(r&&r.percent)+'٪ على '+(r&&r.services)+' خدمة ✓');if(c.load)c.load();return r;});}
w.SSMPDReceptionBookingDiscount={nyCamp:nyCamp,canSame:canSame,sameLabel:sameLabel,applySame:applySame,enhance:enhance,preview:preview,MAX:MAX,ASKED:ASKED,isAsk:isAsk,openForBooking:openForBooking,openForVisit:openForVisit,canBooking:canBooking,canVisit:canVisit};
})(window);
