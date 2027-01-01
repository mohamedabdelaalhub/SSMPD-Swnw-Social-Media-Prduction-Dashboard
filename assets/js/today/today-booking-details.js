/* «تفاصيل» الحجز في «تشغيل اليوم» (owner 2026-12-10, main chat): every appointment card gets a «تفاصيل» button that opens ONE window
   (✕ + «إغلاق») with all the booking details, before and after collection:
     الحجز (time, doctor, status, where it came from, who booked it and when, arrival, referring doctor, package, discount kind)
     المريض (name, file no, phone — the same fields the board shows)
     الخدمات والتحصيل (price, discount, due; collected, remaining and every receipt with its method — money roles only)
     التوزيع (doctor % + amount, centre % + amount — super admin / GM / financial manager / accountant only; «تقديري» before execution)
   Every number comes from public.clinic_reception_booking_details (mig 20261210700000); the browser only formats it. What a role must
   not see is not sent by the server at all (money_hidden / shares_hidden). Read-only. */
(function(){
'use strict';
if(window.SSMPDTodayBookingDetails)return;
var SRC={unknown:'مباشر (مش متسجل المصدر)',walk_in:'حضور مباشر',phone:'تليفون',whatsapp:'واتساب',messenger:'ماسنجر',facebook:'فيسبوك',instagram:'إنستجرام',
 website:'الموقع',portal:'بوابة المرضى',patient_portal:'بوابة المرضى',meta_form:'فورم ميتا',referral:'ترشيح',doctor_referral:'تحويل من دكتور',
 own_patient:'مريض الدكتور نفسه',agent:'وكيل الحجز الآلي',fallback:'حجز احتياطي (وقت ما ماسا كان واقف)',masa_import:'ماسا (مستورد)',other:'تاني',tiktok:'تيك توك',google:'جوجل',vezeeta:'فيزيتا',masa:'ماسا',lead:'الليدز'};
var STATUS={booked:'محجوز',arrived:'وصل',completed:'خلص',cancelled:'ملغي',no_show:'لم يحضر'};
var SV={booked:'محجوزة (لسه موصلش)',ordered:'لسه متنفذتش',completed:'اتنفذت',cancelled:'اتلغت'};
var METHOD={cash:'نقدي',pos:'فيزا',bank:'تحويل بنكي',instapay:'إنستا باي',wallet:'محفظة'};
var ALLOC={package:'من رصيد الباكج',credit:'من رصيد المريض'};
var EV={'patient.on_the_way':'المريض في الطريق','patient.arrived':'وصل المريض','queue.called':'اتنادى','consultation.started':'بدأ الكشف','consultation.on_hold':'انتظار تحليل أو إجراء',
 'consultation.review':'رجع للدكتور','visit.completed':'خلصت الزيارة','appointment.no_show':'لم يحضر','appointment.no_show_undone':'رجع محجوز (ماجاش اتسجّلت بالغلط)','appointment.cancelled':'اتلغى الحجز','appointment.rescheduled':'اتغيّر الميعاد',
 'queue.priority_changed':'اتغيّرت الأولوية','patient.help_requested':'طلب مساعدة','lab.requested':'اتطلب تحليل','imaging.requested':'اتطلبت أشعة'};
var EV_SRC={dashboard:'من الداشبورد',qr:'من كود QR',patient_portal:'من المريض (الموبايل)',whatsapp:'من الواتساب',system:'من النظام'};
var MSG={confirmation:'تأكيد الحجز',reminder:'تذكير',cancellation:'إلغاء',reschedule:'تغيير الميعاد',journey_arrived:'وصولك اتسجّل',queue_called:'دورك الآن',doctor_delay:'تأخير الدكتور',feedback_request:'طلب تقييم',help_ack:'رد على طلب مساعدة',followup_reminder:'تذكير بالمتابعة',result_ready:'النتيجة جاهزة',followup_booking_offer:'عرض حجز متابعة',doctor_booking:'حجز جديد (للدكتور)',doctor_arrival:'وصول (للدكتور)',money_returned:'رجوع فلوس'};
var MSG_ST={draft:'متجهزة (لسه ما اتبعتتش)',approved:'اتوافق عليها',cancelled:'اتلغت',sent:'اتبعتت',delivered:'وصلت'};
var REQ={refund:'استرداد فلوس',credit_note:'إشعار دائن (تخفيض)',service_void:'إلغاء خدمة اتدخلت غلط'};
var REQ_ST={pending:'مستني المراجعة',approved:'اتعتمد',rejected:'اترفض'};
var FU_ST={open:'مفتوحة',booked:'اتحجزت',closed:'اتقفلت'};
var KIND={staff:'خصم العاملين بالمركز',vezeeta:'فيزيتا',family:'كارت العيلة',syndicate:'نقابة / جهة',special:'خاص',entity:'خصم جهة'};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function n(v){return Number(v||0);}
function money(v){return window.SSMPDMoney.format(n(v),{unit:'ج.م'});}
function pct(v){return v==null?'—':n(v).toLocaleString('en-US',{maximumFractionDigits:2})+'%';}
function when(v){if(!v)return '';var d=new Date(v);return d.toLocaleDateString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'short'})+' · '+d.toLocaleTimeString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit'});}
function row(k,v){return v==null||v===''?'':'<div class="bd-kv"><span>'+esc(k)+'</span><b>'+v+'</b></div>';}
/* a field that exists before collection too: empty → «لسه» (owner 2026-12-10) */
function rowL(k,v){return '<div class="bd-kv"><span>'+esc(k)+'</span><b>'+(v==null||v===''?'<span class="bd-not">لسه</span>':v)+'</b></div>';}
function css(){if(document.getElementById('swnw-booking-details-style'))return;var s=document.createElement('style');s.id='swnw-booking-details-style';s.textContent=
 '.bd-win{display:grid;gap:12px;min-width:0}.bd-sec{background:#fff;border:1px solid #E3E8F2;border-radius:14px;padding:10px 12px;display:grid;gap:6px;min-width:0}'+
 '.bd-sec h4{margin:0 0 2px;font-size:14px;color:#0F369D}.bd-kv{display:flex;justify-content:space-between;gap:12px;font-size:13px;line-height:1.7;min-width:0}'+
 '.bd-kv span{color:#5b6577}.bd-kv b{color:#16212E;font-weight:700;text-align:end;overflow-wrap:anywhere;font-variant-numeric:tabular-nums}'+
 '.bd-svc{border-top:1px dashed #E3E8F2;padding-top:6px;display:grid;gap:4px}.bd-svc:first-of-type{border-top:0;padding-top:0}'+
 '.bd-svc-h{display:flex;justify-content:space-between;gap:8px;font-weight:700;font-size:13.5px;color:#16212E}.bd-svc-h small{font-weight:400;color:#5b6577}'+
 '.bd-rc{list-style:none;margin:2px 0 0;padding:0;display:grid;gap:4px}.bd-rc li{display:flex;flex-wrap:wrap;justify-content:space-between;gap:4px 10px;background:#F6F8FD;border-radius:10px;padding:5px 9px;font-size:12.5px}'+
 '.bd-rc li b{font-variant-numeric:tabular-nums}.bd-tag{display:inline-block;border-radius:99px;padding:1px 8px;font-size:11.5px;font-weight:700;background:#FFF3E9;color:#8A3A12}'+
 '.bd-not{color:#8a93a3;font-weight:400}.bd-hist{list-style:none;margin:0;padding:0;display:grid;gap:4px}.bd-hist li{display:flex;flex-wrap:wrap;justify-content:space-between;gap:2px 10px;font-size:12.5px;border-inline-start:3px solid #D5DEEE;padding:2px 8px}.bd-hist li.is-mist{opacity:.55;text-decoration:line-through}'+
 '.bd-ok{color:var(--c-positive)}.bd-due{color:#F15A22}.bd-note{font-size:12.5px;color:#5b6577;margin:0}.bd-tot{border-top:1px solid #E3E8F2;padding-top:6px}'+
 '.bd-foot{display:flex;gap:8px;flex-wrap:wrap}.bd-foot .btn{flex:1 1 140px;min-height:44px}'+
 '.bd-split{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}.bd-split>div{border-radius:12px;padding:8px 10px;background:#F6F8FD;display:grid;gap:2px;min-width:0}'+
 '.bd-split small{color:#5b6577;font-size:12px}.bd-split b{font-size:15px;color:#0F369D;font-variant-numeric:tabular-nums}.bd-split .bd-c b{color:#16212E}';
 document.head.appendChild(s);}
function bookingSec(d){var b=d.booking||{},r=b.referrer,src=SRC[String(b.source||'unknown')]||b.source||'—';
 if(b.attribution&&b.attribution.channel_name)src+=' · '+esc(b.attribution.channel_name);
 return '<section class="bd-sec" data-bd-sec="booking"><h4>الحجز</h4>'+row('الميعاد',esc(when(b.starts_at)))+row('الدكتور',esc(b.provider||''))+row('الحالة',esc(STATUS[b.status]||b.status||''))+
  row('الحجز جه منين',esc(src))+row('سجّله',esc(b.booked_by||'')+(b.booked_at?' · '+esc(when(b.booked_at)):''))+(b.arrived_at?row('وصل',esc(when(b.arrived_at))):'')+
  (r?row('الطبيب المحوِّل',esc(r.name||'')+(r.kind==='internal'?' (من جوه المركز)':' (من بره المركز)')+(r.specialty?' · '+esc(r.specialty):'')):'')+
  (b.package?row('باكج','أيوه — الزيارة من باكج'):'')+(b.discount_kind?row('نوع الخصم',esc(KIND[b.discount_kind]||b.discount_kind)):'')+(b.cancel_reason?row('سبب الإلغاء',esc(b.cancel_reason)):'')+
  (d.visit_no!=null?row('رقم الزيارة',esc(d.visit_no)):'')+'</section>';}
function patientSec(d){var p=d.patient||{};return '<section class="bd-sec" data-bd-sec="patient"><h4>المريض</h4>'+row('الاسم',esc(p.name||''))+row('رقم الملف',esc(p.file_no||''))+(p.phone?row('التليفون','<bdi dir="ltr">'+esc(p.phone)+'</bdi>'):'')+'</section>';}
function receipts(s){var l=s.receipts||[];if(!l.length)return n(s.collected)>0?'':'<p class="bd-note">لسه متحصّلش حاجة.</p>';
 return '<ul class="bd-rc">'+l.map(function(r){var how=r.source&&r.source!=='payment'?ALLOC[r.source]||r.source:(METHOD[r.method]||r.method||'');
  return '<li data-bd-receipt><span>'+esc(how)+(r.receipt_no?' · إيصال <bdi dir="ltr">'+esc(r.receipt_no)+'</bdi>':'')+(r.register?' · '+esc(r.register):'')+'</span><b>'+money(r.amount)+'</b><span>'+esc(when(r.at))+(r.by?' · '+esc(r.by):'')+'</span></li>';}).join('')+'</ul>';}
function servicesSec(d){var l=d.services||[],t=d.totals;
 var h='<section class="bd-sec" data-bd-sec="services"><h4>الخدمات والتحصيل</h4>'+(l.length?l.map(function(s){
  return '<div class="bd-svc"><div class="bd-svc-h"><span>'+esc(s.name||'خدمة')+(n(s.quantity)>1?' × '+esc(n(s.quantity)):'')+'</span><small>'+esc(SV[s.status]||s.status||'')+'</small></div>'+
   row('السعر',money(s.gross))+(n(s.discount)>0?row('الخصم',pct(s.discount_percent)+' · <bdi dir="ltr">−'+esc(n(s.discount).toLocaleString('en-US',{maximumFractionDigits:2}))+'</bdi> ج.م'):'')+row('المطلوب',money(s.due))+(s.discount_approved_by?row('اعتمد الخصم',esc(s.discount_approved_by)):'')+(s.status!=='booked'?rowL('اتطلبت',s.ordered_at?esc(when(s.ordered_at))+(s.ordered_by?' · '+esc(s.ordered_by):''):'')+rowL('اتنفذت',s.completed_at?esc(when(s.completed_at))+(s.executed_by?' · '+esc(s.executed_by):''):''):'')+
   (d.money_hidden?'':row('اتحصّل','<span class="bd-ok">'+money(s.collected)+'</span>')+(s.remaining!=null?row('الباقي','<span class="'+(n(s.remaining)>0?'bd-due':'bd-ok')+'">'+money(s.remaining)+'</span>'):'')+receipts(s))+'</div>';}).join(''):'<p class="bd-note">مفيش خدمات على الحجز ده.</p>');
 if(t)h+='<div class="bd-tot">'+row('إجمالي المطلوب',money(t.due))+row('إجمالي المتحصّل','<span class="bd-ok">'+money(t.collected)+'</span>')+row('الباقي على المريض','<span class="'+(n(t.remaining)>0?'bd-due':'bd-ok')+'">'+money(t.remaining)+'</span>')+'</div>';
 if(d.money_hidden)h+='<p class="bd-note" data-bd-money-hidden>المبالغ المتحصّلة مش ظاهرة لصلاحيتك.</p>';
 return h+'</section>';}
function sharesSec(d){if(d.shares_hidden)return '';var l=(d.services||[]).filter(function(s){return s.status!=='cancelled';}),t=d.share_totals||{};
 return '<section class="bd-sec" data-bd-sec="shares"><h4>التوزيع بين الدكتور والمركز'+(t.estimated?' <span class="bd-tag">تقديري — بيتثبت بعد تنفيذ الخدمة</span>':'')+'</h4>'+
  l.map(function(s){if(s.no_agreement)return '<div class="bd-svc"><div class="bd-svc-h"><span>'+esc(s.name||'خدمة')+'</span></div><p class="bd-note">مفيش اتفاق نشط للدكتور على الخدمة دي.</p></div>';
   return '<div class="bd-svc"><div class="bd-svc-h"><span>'+esc(s.name||'خدمة')+'</span>'+(s.estimated?'<small>تقديري</small>':'<small>متسجّل</small>')+'</div>'+
    '<div class="bd-split"><div class="bd-d"><small>نصيب الدكتور · '+pct(s.doctor_percent)+'</small><b>'+money(s.doctor_amount)+'</b></div><div class="bd-c"><small>نصيب المركز · '+pct(s.center_percent)+'</small><b>'+money(s.center_amount)+'</b></div></div></div>';}).join('')+
  (l.length>1?'<div class="bd-tot">'+row('إجمالي نصيب الدكتور',money(t.doctor_amount))+row('إجمالي نصيب المركز',money(t.center_amount))+'</div>':'')+'</section>';}
function placeSec(d){var p=d.place||{},t=d.times||{};
 return '<section class="bd-sec" data-bd-sec="place"><h4>المكان والمواعيد</h4>'+row('القسم',esc(p.department||''))+row('الفرع',esc(p.branch||''))+rowL('الغرفة',p.room?esc(p.room):'')+
  rowL('اتحجز',esc(when(t.booked_at)))+rowL('وصل',esc(when(t.arrived_at)))+rowL('دخل الطابور',esc(when(t.queued_at)))+rowL('اتنادى',esc(when(t.called_at)))+
  rowL('بدأ الكشف',esc(when(t.started_at)))+rowL('خلص',esc(when(t.ended_at||t.visit_closed_at)))+(t.priority>0?row('الأولوية',esc(t.priority)+(t.priority_reason?' · '+esc(t.priority_reason):'')):'')+'</section>';}
function historySec(d){var l=d.history||[];
 return '<section class="bd-sec" data-bd-sec="history"><h4>سجل الحالة</h4>'+(l.length?'<ol class="bd-hist">'+l.map(function(e){
  return '<li'+(e.mistaken?' class="is-mist" title="اتسجل بالغلط"':'')+'><span>'+esc(EV[e.type]||e.type||'')+(e.source?' · '+esc(EV_SRC[e.source]||e.source):'')+(e.by?' · '+esc(e.by):'')+'</span><b>'+esc(when(e.at))+'</b></li>';}).join('')+'</ol>':'<p class="bd-note">لسه مفيش أحداث.</p>')+'</section>';}
function notesSec(d){var x=d.notes||{},has=x.booking_note||x.patient_note||x.cancel_reason||x.visit_close_note||x.home_visit;if(!has)return '';
 return '<section class="bd-sec" data-bd-sec="notes"><h4>ملاحظات</h4>'+(x.home_visit?row('زيارة منزلية','أيوه'):'')+row('ملاحظة الحجز',esc(x.booking_note||''))+row('ملاحظة دايمة على المريض',esc(x.patient_note||''))+
  row('سبب الإلغاء',esc(x.cancel_reason||''))+row('ملاحظة قفل الزيارة',esc(x.visit_close_note||''))+'</section>';}
function moneyMoreSec(d){if(d.money_hidden)return '';var r=d.refunds||[],ins=d.insurance||[];
 return '<section class="bd-sec" data-bd-sec="refunds"><h4>المرتجعات والتأمين</h4>'+(r.length?r.map(function(q){return '<div class="bd-svc"><div class="bd-svc-h"><span>'+esc(REQ[q.kind]||q.kind)+'</span><small>'+esc(REQ_ST[q.status]||q.status)+'</small></div>'+row('المبلغ',money(q.amount))+row('السبب',esc(q.reason||''))+row('طلبه',esc(q.by||'')+(q.at?' · '+esc(when(q.at)):''))+(q.reviewed_by&&q.status!=='pending'?row('راجعه',esc(q.reviewed_by)):'')+'</div>';}).join(''):rowL('مرتجعات',''))+
  (ins.length?ins.map(function(x){return '<div class="bd-svc"><div class="bd-svc-h"><span>'+esc(x.service||'خدمة')+'</span><small>'+esc(x.entity||'')+'</small></div>'+(n(x.payer_amount)>0?row('على الشركة / التأمين',money(x.payer_amount)):'')+(x.claim_amount!=null?row('المطالبة',money(x.claim_amount)+(x.claim_status?' · '+esc(x.claim_status):'')):'')+(x.claim_paid!=null?row('اتحصّل من الشركة',money(x.claim_paid)):'')+(n(x.credit_amount)>0?row('من رصيد المريض',money(x.credit_amount)):'')+'</div>';}).join(''):rowL('تأمين / شركة',''))+'</section>';}
function messagesSec(d){var m=d.messages||[],f=d.follow_ups||[],l=d.linked||{};
 return '<section class="bd-sec" data-bd-sec="messages"><h4>الرسايل والمتابعة</h4>'+(m.length?'<ul class="bd-rc">'+m.map(function(x){var t=x.delivered_at||x.sent_at||x.approved_at||x.created_at;
   return '<li data-bd-msg><span>'+esc(MSG[x.kind]||x.kind)+' · '+esc(x.delivered_at?'وصلت':MSG_ST[x.status]||x.status)+(x.error_code?' · <span class="bd-due">خطأ <bdi dir="ltr">'+esc(x.error_code)+'</bdi></span>':'')+'</span><b>'+esc(when(t))+'</b></li>';}).join('')+'</ul>':rowL('رسايل واتساب / تذكير',''))+
  (f.length?f.map(function(x){return row('متابعة '+esc(x.due_date||''),esc(FU_ST[x.status]||x.status)+(x.service?' · '+esc(x.service):'')+(x.note?' · '+esc(x.note):''));}).join(''):rowL('متابعة بعد الزيارة',''))+
  (l.package?row('باكج',l.package_visit_no!=null?'زيارة رقم '+esc(l.package_visit_no):'أيوه'):'')+'</section>';}
function html(d){return '<div class="bd-win" data-bd-win data-wide>'+bookingSec(d)+patientSec(d)+placeSec(d)+historySec(d)+servicesSec(d)+moneyMoreSec(d)+sharesSec(d)+notesSec(d)+messagesSec(d)+'</div>';}
function footer(m,c,id,a,d,opts){var f=m.querySelector('form footer');if(!f)return;opts=opts||{};var act=d.actions||{},T=window.SSMPDTodayOps,ER=window.SSMPDErrorReport,h='';
 /* «تعديل»: the caller's own edit (reception card → its «تعديل الحجز»), else the day board's reschedule */
 var edit=opts.onEdit||(T&&T.press?function(){T.press('reschedule',id,true);}:null);
 if(act.edit&&edit)h+='<button type="button" class="btn btn-primary" data-bd-edit>تعديل</button>';
 if(act.report&&ER&&ER.open)h+='<button type="button" class="btn btn-primary" data-bd-report>طلب إصلاح</button>';
 if(!h)return;var row=document.createElement('div');row.className='bd-foot';row.innerHTML=h;f.insertBefore(row,f.firstChild);
 var close=function(){m.remove();};
 var e=row.querySelector('[data-bd-edit]');if(e)e.onclick=function(){close();edit();};
 var r=row.querySelector('[data-bd-report]');if(r)r.onclick=function(){close();ER.open(id,[a&&a.patient_name,a&&a.provider_name,a&&a.service_name].filter(Boolean).join(' · '),{onBack:function(){open(c,id,a,opts);}});};}
function open(c,id,a,opts){
 if(!c||!c.workspace||!id)return null;css();
 var m=c.modal('تفاصيل الحجز'+(a&&a.patient_name?' — '+a.patient_name:''),'<div class="bd-win" data-bd-win data-wide><p class="journey-loading" data-bd-loading>جاري تحميل التفاصيل…</p></div>',function(){return Promise.resolve();});
 if(!m)return null;var sub=m.querySelector('[type="submit"]');if(sub)sub.hidden=true;
 /* owner 2026-12-10: the bottom «إغلاق» is replaced by «تعديل» (before the visit) / «طلب إصلاح» (after it); ✕ on top closes */
 var cancel=m.querySelector('[data-rx-cancel]');if(cancel)cancel.hidden=true;
 m.dataset.bdModal=id;
 window.SSMPDDb.client.rpc('clinic_reception_booking_details',{p_workspace:c.workspace,p_appointment:id}).then(function(r){if(r.error)throw r.error;
  var box=m.querySelector('[data-bd-win]');if(box&&m.isConnected){box.outerHTML=html(r.data||{});footer(m,c,id,a,r.data||{},opts);}
 }).catch(function(e){var box=m.querySelector('[data-bd-win]');var msg=String((e&&e.message)||'');if(box&&m.isConnected)box.innerHTML='<p class="bd-note" data-bd-error>'+esc(/[؀-ۿ]/.test(msg)?msg:'تعذر تحميل التفاصيل، حاول تاني')+'</p>';});
 return m;}
/* ---- owner 2026-12-10 «أي مريض جي من ماسا ولا فيزيتا ولا الموقع ولا من أي داهية أقدر أشوف تفاصيله، مفيهاش خيار وفقوس» ----
   Every booking row, whatever its source and whatever list draws it, gets the same «تفاصيل» link (rowLink). On click:
     1. the row already knows its reception appointment (appointment_id) → the full window above (same RPC, same role gates);
     2. a Masa / WhatsApp / website mirror row (customer_booking_id) → the EXISTING public.clinic_reception_booking_actions 'state'
        (access 'view') says which appointment it became → the full window;
     3. not an appointment yet (or the lookup is refused) → a window from the row the list already shows (no new read): the real
        source name, patient, doctor, day / time, status and notes, and «لسه» for the visit, collection and split.
   Nothing here writes anything. */
var ROWS={},rowSeq=0;
function rowLink(row){if(!row)return '';var k='r'+(++rowSeq);ROWS[k]=row;return '<button type="button" class="journey-details-link" data-bd-row="'+k+'">تفاصيل</button>';}
function rpcC(){return window.SSMPDDb&&window.SSMPDDb.client;}
function ownModal(title,body){/* same markup / close behaviour as the reception modal (✕ on top, Esc, click outside) */
 var old=document.querySelector('.rx-modal[data-bd-local]');if(old)old.remove();css();var r=document.createElement('div');r.className='modal-backdrop rx-modal';r.setAttribute('data-bd-local','');
 r.innerHTML='<section class="modal" role="dialog" aria-modal="true" aria-labelledby="bd-local-title"><header class="modal-head"><h3 id="bd-local-title">'+esc(title)+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form" onsubmit="return false">'+body+'<footer></footer></form></section>';
 document.body.appendChild(r);var close=function(){r.remove();document.removeEventListener('keydown',key);},key=function(e){if(e.key==='Escape')close();};
 r.querySelector('.modal-close').onclick=close;r.addEventListener('click',function(e){if(e.target===r)close();});document.addEventListener('keydown',key);return r;}
function rowHtml(x){var src=x.source_label||SRC[String(x.source||'')]||x.source||'—';
 return '<div class="bd-win" data-bd-win data-bd-local-win data-wide>'+
  '<section class="bd-sec" data-bd-sec="booking"><h4>الحجز</h4>'+rowL('الميعاد',esc([x.date,x.time].filter(Boolean).join(' · ')))+row('الدكتور',esc(x.doctor||''))+row('القسم',esc(x.department||''))+row('الخدمة',esc(x.service||''))+
   rowL('الحالة',esc(x.status_label||''))+row('الحجز جه منين',esc(src))+(x.reference?row('رقم الحجز','<bdi dir="ltr">'+esc(x.reference)+'</bdi>'):'')+(x.created_at?row('اتسجل',esc(when(x.created_at))):'')+(x.payment?row('طريقة الدفع',esc(x.payment)):'')+(x.approval_no?row('رقم الموافقة','<bdi dir="ltr">'+esc(x.approval_no)+'</bdi>'):'')+'</section>'+
  '<section class="bd-sec" data-bd-sec="patient"><h4>المريض</h4>'+row('الاسم',esc(x.patient||''))+(x.phone?row('التليفون','<bdi dir="ltr">'+esc(x.phone)+'</bdi>'):'')+(x.age!=null&&x.age!==''?row('السن',esc(x.age)+' سنة'):'')+'</section>'+
  '<section class="bd-sec" data-bd-sec="visit"><h4>الزيارة والتحصيل</h4>'+rowL('وصل','')+rowL('اتحصّل','')+'<p class="bd-note">الحجز ده لسه ما بقاش موعد في الداشبورد — أول ما يتسجل وصوله التفاصيل الكاملة (التحصيل والتوزيع) بتظهر هنا.</p></section>'+
  ((x.notes||[]).filter(Boolean).length?'<section class="bd-sec" data-bd-sec="notes"><h4>ملاحظات</h4>'+x.notes.filter(Boolean).map(function(t){return '<p class="bd-note">'+esc(t)+'</p>';}).join('')+'</section>':'')+'</div>';}
function openRow(x,opts){opts=opts||{};if(!x)return null;
 /* the workspace: the row's own, else the open reception / day board one */
 if(!x.workspace){var oc=opts.ctx||(window.SSMPDTodayOps&&window.SSMPDTodayOps.context&&window.SSMPDTodayOps.context())||null;if(oc&&oc.workspace)x.workspace=oc.workspace;else if(window.SSMPDReception&&window.SSMPDReception.workspace)x.workspace=typeof window.SSMPDReception.workspace==='function'?window.SSMPDReception.workspace():window.SSMPDReception.workspace;}
 var full=function(apId){var c=opts.ctx||(window.SSMPDTodayOps&&window.SSMPDTodayOps.context&&window.SSMPDTodayOps.context())||null,ws=x.workspace||(c&&c.workspace);
  if(!ws)return local();c=c&&c.modal?Object.assign({},c,{workspace:ws}):{workspace:ws,modal:function(t,b){return ownModal(t,b);}};
  return open(c,apId,{patient_name:x.patient,provider_name:x.doctor,service_name:x.service},opts);};
 var local=function(){return ownModal('تفاصيل الحجز'+(x.patient?' — '+x.patient:''),rowHtml(x));};
 if(x.appointment_id)return full(x.appointment_id);
 var cl=rpcC();
 if(x.customer_booking_id&&x.workspace&&cl){var m=ownModal('تفاصيل الحجز'+(x.patient?' — '+x.patient:''),'<div class="bd-win" data-bd-win><p class="journey-loading">جاري تحميل التفاصيل…</p></div>');
  Promise.resolve(cl.rpc('clinic_reception_booking_actions',{p_workspace:x.workspace,p_action:'state',p_payload:{ids:[x.customer_booking_id]}})).then(function(r){
   var id=r&&!r.error&&r.data&&(r.data.rows||[])[0]&&r.data.rows[0].appointment_id;m.remove();if(id)full(id);else local();
  },function(){m.remove();local();});return m;}
 return local();}
document.addEventListener('click',function(e){var b=e.target&&e.target.closest&&e.target.closest('[data-bd-row]');if(!b)return;e.preventDefault();e.stopPropagation();openRow(ROWS[b.getAttribute('data-bd-row')]);},true);
window.SSMPDTodayBookingDetails={open:open,html:html,rowLink:rowLink,openRow:openRow};
(function linkCss(){if(document.getElementById('swnw-booking-details-link'))return;var s=document.createElement('style');s.id='swnw-booking-details-link';
 s.textContent='.rx-tl-details{margin:6px 0 0}.rx-tl-details .journey-details-link,.journey-details-link{font:inherit;font-size:13px;font-weight:700;color:#0F369D;background:#EEF2FB;border:1px solid rgba(15,54,157,.18);border-radius:999px;padding:4px 14px;min-height:32px;cursor:pointer;line-height:1.4}.journey-details-link:hover{background:#E1E8F8}.journey-details-link:focus-visible{outline:3px solid rgba(15,54,157,.35);outline-offset:2px}';
 (document.head||document.documentElement).appendChild(s);})();
})();
