/* «زراير المريض» — phase 4: the nursing version (owner «موافق على زراير المريض» 2026-11-29, mockup docs/ui-references/mockups/patient-actions.html
   @4aab294e, section «٣) نسخة التمريض» + the usage data: nurses work from «المرضى» search, «مهامي» and supplies, not the card).
   Same sheet as patient-actions.js, no money at all. Three big buttons, each one an existing screen pressed for this patient:
   - «العلامات الحيوية» → the triage form of «تشغيل اليوم — التمريض» (nursing-day-ops.js openTriage → clinic_reception_nursing triage_get / triage_save,
     «اتقاس / رفض / متعملش», the vitals-kit deduction unchanged);
   - «تنفيذ» → «تنفيذ وتسجيل المستلزمات» (performer-supplies.js, clinic_reception_performer today / execute) showing this patient's services only,
     + «تفاصيل الزيارة» (the card's own button: «تنفيذ الكل», device, counter) when the card offers it to this role;
   - «صرف مستلزمات» → «صرف مستلزم إضافي لمريض» of «المخزون» (nursing-home.js act('patient') → inventory_dispense_patient), searched for this file.
   Reads only: clinic_reception_nursing('day') and clinic_reception_performer('today') — the same reads those screens make. No new action, no RPC.
   Entries: the one search / a card on «تشغيل اليوم» (patient-actions.js hands nurses over here), a patient file in «المرضى» («زراير المريض» in its
   header) and each patient of «تشغيل اليوم — التمريض» («المزيد», drawn there; the same window offers supplies() and device() below). A button shows only when this user can use it (rule 9). Nothing removed (rule 11). */
(function(w,d){'use strict';
if(w.SSMPDPatientActionsNursing)return;
var NURSE=['nursing','head_nursing','doctor_assistant'],OTHER=['reception','customer_service','super_admin','general_manager'];
var PERF=['nursing','head_nursing','doctor_assistant','sono_doctor','super_admin','general_manager'];
var ICON={vit:'<path d="M22 12h-4l-3 9L9 3l-3 9H2"/>',exec:'<path d="m5 12 5 5L20 7"/>',sup:'<path d="M21 8 12 3 3 8v8l9 5 9-5z"/><path d="M3 8l9 5 9-5M12 13v8"/>'};
function U(){return w.SSMPDPatientActions&&w.SSMPDPatientActions._ui;}
function admin(){return w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;}
function rolesOf(){var a=admin(),R=w.SSMPDRoles;return a?(R&&R.rolesOf?R.rolesOf(a):[a.role]):[];}
function hasAny(list){var a=admin(),mine=rolesOf();if(a&&list.indexOf(a.role)!==-1)return true;return list.some(function(r){return mine.indexOf(r)!==-1;});}
function mine(){return hasAny(NURSE)&&!hasAny(OTHER);}
function tab(t){var a=admin(),R=w.SSMPDRoles;return !!(a&&R&&R.canSeeTab&&R.canSeeTab(a,t));}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function svg(k){return '<svg viewBox="0 0 24 24" aria-hidden="true">'+ICON[k]+'</svg>';}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'info');}
function rpc(name,args){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc(name,args)).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});}
function poll(fn,ms){return new Promise(function(ok){var n=0,max=Math.ceil((ms||8000)/150);(function t(){var r=false;try{r=fn();}catch(e){r=false;}if(r){ok(r);return;}if(++n>max){ok(false);return;}setTimeout(t,150);})();});}

/* the live workspace: the board's own context, else the account's live reception workspace (same lookup as «افتح الحجز») */
var wsCache=null;
function workspace(){var T=w.SSMPDTodayOps,c=T&&T.context&&T.context();
 if(c&&c.workspace&&c.data&&c.data.workspace&&c.data.workspace.mode==='live')return Promise.resolve(c.workspace);
 if(wsCache)return Promise.resolve(wsCache);
 if(!w.SSMPDDb||!w.SSMPDDb.receptionWorkspaces)return Promise.reject(new Error('مساحة الاستقبال مش متاحة لحسابك'));
 return Promise.resolve(w.SSMPDDb.receptionWorkspaces()).then(function(list){var l=(list||[]).find(function(x){return x.mode==='live';});if(!l)throw new Error('مساحة الاستقبال مش متاحة لحسابك');wsCache=l.id;return l.id;});}
var cache={};
function cached(key,fn){var c=cache[key];if(c&&Date.now()-c.at<20000)return c.p;var p=fn();cache[key]={at:Date.now(),p:p};p.catch(function(){delete cache[key];});return p;}
function day(ws){return cached('day:'+ws,function(){return rpc('clinic_reception_nursing',{p_workspace:ws,p_action:'day',p_payload:{}});});}
function perfToday(ws){if(!w.SSMPDPerformerSupplies||!hasAny(PERF))return Promise.resolve(null);
 return cached('perf:'+ws,function(){return rpc('clinic_reception_performer',{p_workspace:ws,p_action:'today',p_payload:{}});}).catch(function(){return null;});}

var QS={expected:'لسه ماوصلش',on_the_way:'في الطريق',waiting:'وصل — مستني',called:'جاهز للدخول',in_service:'جوه الكشف',on_hold:'انتظار نتيجة',completed:'خلّص',done:'خلّص',no_show:'لم يحضر',cancelled:'ملغي'};
function group(a){var q=a.queue_status,s=a.status;if(s==='completed'||q==='done')return 'done';if(q==='in_service')return 'in';if(q==='called'||q==='waiting'||s==='arrived')return 'now';return 'later';}

/* ---------- the panel ---------- */
var cur=null,seq=0;
function open(id){var u=U();if(!u)return;var n=++seq;cur={id:id};u.setOpen(id);
 var jm=u.model(id),box=u.sheet().querySelector('[data-pa-box]');
 box.innerHTML=u.head(jm&&jm.a.patient_name||'المريض','بيجيب بيانات المريض…')+'<div class="pa-b"><p class="pa-note">بيجيب بيانات المريض…</p></div>';
 box.querySelector('[data-pa-close]').onclick=function(){w.SSMPDPatientActions.close();};
 workspace().then(function(ws){return Promise.all([ws,day(ws).catch(function(){return null;}),perfToday(ws)]);}).then(function(r){if(n!==seq)return;
  var ws=r[0],D=r[1]||{},a=(D.appointments||[]).find(function(x){return x.id===id;})||null;
  cur={id:id,ws:ws,a:a,jm:u.model(id),orders:r[2]&&r[2].orders?r[2].orders:null};return a?paint():withColleague({appointment_id:id},D).then(function(yes){if(n!==seq)return;cur.away=yes;paint();});})
 .catch(function(e){if(n!==seq)return;box.innerHTML=u.head('المريض','')+'<div class="pa-b"><p class="pa-note">'+esc((e&&e.message)||'تعذر تحميل بيانات المريض')+'</p></div>';box.querySelector('[data-pa-close]').onclick=function(){w.SSMPDPatientActions.close();};});}
/* held by a colleague (mig 20261231990000): he is not in this nurse's day; the server says so for the one patient asked about */
function withColleague(p,D){var n=D&&D.with_others;if(!n||!Object.keys(n).length)return Promise.resolve(false);
 return workspace().then(function(ws){return rpc('clinic_reception_nursing',{p_workspace:ws,p_action:'hold_find',p_payload:p});}).then(function(r){return !!(r&&r.found&&r.found.length);}).catch(function(){return false;});}
/* from a patient file in «المرضى»: today's appointment of this archive patient in the nurse's sections */
function openArchive(archiveId){workspace().then(function(ws){return day(ws);}).then(function(D){
  var list=((D&&D.appointments)||[]).filter(function(x){return String(x.archive_patient_id)===String(archiveId)&&group(x)!=='done'&&x.status!=='cancelled';});
  var all=((D&&D.appointments)||[]).filter(function(x){return String(x.archive_patient_id)===String(archiveId);});
  var a=list[0]||all[0];if(!a){return withColleague({archive_patient_id:String(archiveId)},D).then(function(yes){toast(yes?'المريض مع زميلك الآن.':'المريض ده مالوش زيارة النهارده في قسمك','error');});}open(a.id);})
 .catch(function(e){toast((e&&e.message)||'تعذر فتح زراير المريض','error');});}

function pending(){if(!cur||!cur.orders||!cur.a)return null;return cur.orders.filter(function(o){return String(o.file_no||'')===String(cur.a.file_no||'')&&o.can_execute;});}
function paint(){var u=U(),box=d.querySelector('[data-pa-box]');if(!u||!box||!cur)return;var a=cur.a,jm=cur.jm,id=cur.id;
 var name=a&&a.patient_name||jm&&jm.a.patient_name||'المريض';
 var sub=[a&&a.file_no?'ملف '+a.file_no:jm&&jm.a.file_no?'ملف '+jm.a.file_no:'',a&&a.service||jm&&jm.a.service_name||'',a&&a.doctor||''].filter(Boolean).join(' · ');
 var facts=[],pend=pending();
 var qs=a?(a.status==='completed'?'completed':a.queue_status):jm&&jm.a.queue_status;if(qs&&QS[qs])facts.push(['neutral',QS[qs]+(a&&a.starts_at?' · '+u.hhmm(a.starts_at):'')]);
 var missing=!!(a&&a.triage!=='recorded'&&group(a)!=='done'&&group(a)!=='later');
 if(a){if(a.triage==='recorded')facts.push(['ok','الفحص اتسجل']);else if(a.triage==='draft')facts.push(['warn','فحص مسودة']);else if(missing)facts.push(['warn','الفحص ناقص']);}
 if(pend&&pend.length)facts.push(['pk',pend.length+(pend.length===1?' خدمة مستنية تنفيذ':' خدمات مستنية تنفيذ')]);
 var canVit=!!(a&&((w.SSMPDNursingDay&&w.SSMPDNursingDay.ready())||(tab('reception_services')&&w.SSMPDReception&&w.SSMPDReception.openSection)));
 var canExec=!!(cur.orders&&w.SSMPDPerformerSupplies);
 var big=[];
 if(canVit)big.push({k:'vit',icon:'vit',b:'العلامات الحيوية',s:a.triage==='recorded'?'اتسجلت — تقدر تعدّلها':a.triage==='draft'?'فيه مسودة — كمّلها':'الضغط والنبض والحرارة والوزن — وبلّغ الدكتور',main:missing});
 if(canExec)big.push({k:'exec',icon:'exec',b:'تنفيذ',s:pend&&pend.length?(pend.length===1?'خدمة مستنية — المستلزمات في نفس النافذة':pend.length+' خدمات مستنية — المستلزمات في نفس النافذة'):'مفيش خدمات مستنية للمريض ده دلوقتي',main:!missing&&!!(pend&&pend.length)});
 big.push({k:'sup',icon:'sup',b:'صرف مستلزمات',s:'مستلزم إضافي للمريض ده من مخزنك',hidden:true});
 var extra=[];if(a&&a.archive_patient_id&&tab('patients'))extra.push(['visits','زيارات المريض']);if(tab('tasks'))extra.push(['tasks','مهامي']);
 /* the approved nursing mockup has no next-step bar: the card's next step stays reachable as the first item of «⋯ المزيد» */
 var rest=(jm&&jm.next?[jm.next]:[]).concat(jm&&jm.rest?jm.rest:[]);
 box.innerHTML=u.head(name,sub)+'<div class="pa-b" data-pa-nurse>'+
  (facts.length?'<div class="pa-facts">'+facts.map(function(f){return '<span class="pa-f pa-f-'+f[0]+'">'+esc(f[1])+'</span>';}).join('')+'</div>':'')+
  '<div class="pa-acts pa-acts-n">'+big.map(function(b){return '<button type="button" class="pa-act'+(b.main?' is-main':'')+'" data-pa-n="'+b.k+'"'+(b.hidden?' hidden':'')+'><span class="pa-ic">'+svg(b.icon)+'</span><b>'+esc(b.b)+'</b><small>'+esc(b.s)+'</small></button>';}).join('')+'</div>'+
  ((extra.length||rest.length)?'<div class="pa-smalls">'+(extra.length?'<span class="pa-lbl">كمان</span>'+extra.map(function(x){return '<button type="button" class="pa-small" data-pa-nx="'+x[0]+'">'+esc(x[1])+'</button>';}).join(''):'')+
   (rest.length?(u.restMenu?u.restMenu(rest,'data-pa-nr'):''):'')+'</div>':'')+
  (!a?'<p class="pa-note">'+(cur.away?'المريض مع زميلك الآن. يظهر لك بعد حفظ الفحص أو إعادته إلى القائمة.':'المريض ده مش في أقسامك النهارده — العلامات الحيوية والتنفيذ بيظهروا لمرضى قسمك.')+'</p>':'')+'</div>';
 box.querySelector('[data-pa-close]').onclick=function(){w.SSMPDPatientActions.close();};
 box.querySelectorAll('[data-pa-n]').forEach(function(b){b.onclick=function(){var k=b.getAttribute('data-pa-n');if(k==='vit')vitals(id);else if(k==='exec')execWin();else if(k==='sup')supplies();};});
 box.querySelectorAll('[data-pa-nx]').forEach(function(b){b.onclick=function(){var k=b.getAttribute('data-pa-nx');if(k==='visits')visits(a.archive_patient_id);else{w.SSMPDPatientActions.close();if(w.SSMPDGotoTab)w.SSMPDGotoTab('tasks');}};});
 box.querySelectorAll('[data-pa-nr]').forEach(function(b){b.onclick=function(){u.press(rest[+b.getAttribute('data-pa-nr')]);};});
 /* «صرف مستلزمات» shows only when this user works in a store (the check nursing-home.js makes for its own buttons — rule 9) */
 var sb=box.querySelector('[data-pa-n="sup"]'),n=seq;
 if(sb&&w.SSMPDNursingHome&&w.SSMPDNursingHome.whenReady&&a)w.SSMPDNursingHome.whenReady(function(ok){if(n===seq&&ok&&sb.isConnected)sb.hidden=false;});
var f=box.querySelector('.pa-act.is-main')||box.querySelector('.pa-act:not([hidden])')||box.querySelector('[data-pa-close]');if(f)f.focus({preventScroll:true});}

/* «العلامات الحيوية»: the nursing screen's own triage form for this appointment */
function vitals(id){w.SSMPDPatientActions.close();var N=w.SSMPDNursingDay;
 if(N&&N.ready()&&N.has(id)&&N.triage(id))return;
 if(!(w.SSMPDReception&&w.SSMPDReception.openSection)){toast('افتح «تشغيل اليوم — التمريض» وجرّب تاني','error');return;}
 Promise.resolve(w.SSMPDReception.openSection('nursing')).then(function(){return poll(function(){var M=w.SSMPDNursingDay;return M&&M.ready()&&M.has(id)&&M.triage(id);},9000);})
  .then(function(ok){if(!ok)toast('المريض ده مش ظاهر في «تشغيل اليوم — التمريض» دلوقتي','error');}).catch(function(e){toast((e&&e.message)||'تعذر فتح الفحص','error');});}
/* «تنفيذ»: «تنفيذ وتسجيل المستلزمات» for this patient only, inside the sheet (✕ + رجوع); the card's «تفاصيل الزيارة» for device / counter / «تنفيذ الكل» */
function execWin(){var u=U(),box=d.querySelector('[data-pa-box]');if(!u||!box||!cur||!cur.a)return;var a=cur.a,jm=cur.jm,det=jm&&jm.by&&jm.by.visit_detail;
 box.innerHTML=u.head(a.patient_name,'تنفيذ')+'<div class="pa-b" data-pa-win="exec"><button type="button" class="pa-back" data-pa-back>→ رجوع</button>'+
  (det?'<button type="button" class="pa-choice" data-pa-detail><b>بالجهاز والعداد — «تنفيذ الكل»</b><small>الليزر وأي خدمة محتاجة جهاز: آخر قراءة للعداد من أي موظف، أو عدد النبضات</small></button>':'')+
  '<div data-pa-perf></div></div>';
 box.querySelector('[data-pa-close]').onclick=function(){w.SSMPDPatientActions.close();};
 var back=function(){paint();};box.querySelector('[data-pa-back]').onclick=back;box.querySelector('[data-pa-back]').focus({preventScroll:true});
 var dt=box.querySelector('[data-pa-detail]');if(dt)dt.onclick=function(){u.press(det);};
 w.SSMPDPerformerSupplies.mount(box.querySelector('[data-pa-perf]'),{workspace:cur.ws,file:a.file_no});/* our «رجوع» above; no second one inside */}
/* «صرف مستلزمات»: «صرف مستلزم إضافي لمريض» of «المخزون», searched for this file (the user still picks the item and confirms) */
function supplies(x){var a=x||cur&&cur.a;if(w.SSMPDPatientActions)w.SSMPDPatientActions.close();if(!w.SSMPDNursingHome)return;w.SSMPDNursingHome.act('patient');
 if(!a||!a.file_no)return;poll(function(){var s=d.querySelector('[name="supply_search"]'),go=d.querySelector('[data-supply-search]');if(!s||!go)return false;s.value=a.file_no;s.dispatchEvent(new Event('input',{bubbles:true}));go.click();return true;},9000);}
/* «تنفيذ بالجهاز والعداد» from the nursing screen: the card's own «تفاصيل الزيارة», when the board offers it to this role */
function device(id,go){var u=U(),m=u&&u.model(id),x=m&&m.by&&m.by.visit_detail;if(x&&go)u.press(x);return !!x;}
/* «زيارات المريض»: the patient file, «الزيارات والمتابعات» tab */
function visits(pid){w.SSMPDPatientActions.close();var page=d.querySelector('.pp-page');
 if(page&&String(page.dataset.ppPatientId)===String(pid)){var t=page.querySelector('[data-pp-tab="visits"]');if(t){t.click();return;}}
 if(w.SSMPDGotoTab)w.SSMPDGotoTab('patients');setTimeout(function(){location.hash='#patient='+encodeURIComponent(pid)+'&section=visits';},60);}

/* ---------- entries for nursing: a patient file in «المرضى» (the button in «تشغيل اليوم — التمريض» is drawn by nursing-day-ops.js) ---------- */
function decorate(){if(!mine()||!U())return;
 d.querySelectorAll('.pp-page .pp-header').forEach(function(h){if(h.querySelector('[data-pa-pp]'))return;var page=h.closest('.pp-page');if(!page||!page.dataset.ppPatientId)return;
  var b=d.createElement('button');b.type='button';b.className='btn sm';b.setAttribute('data-pa-pp','');b.textContent='زراير المريض';b.title='العلامات الحيوية والتنفيذ وصرف المستلزمات';
  b.onclick=function(){openArchive(page.dataset.ppPatientId);};var x=h.querySelector('.modal-close');if(x)h.insertBefore(b,x);else h.appendChild(b);});}
d.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-pa-nd]');if(!b)return;e.preventDefault();open(b.getAttribute('data-pa-nd'));});
if(w.MutationObserver)new MutationObserver(function(){decorate();}).observe(d.documentElement,{childList:true,subtree:true});
w.SSMPDPatientActionsNursing={mine:mine,supplies:supplies,device:device,open:open,openArchive:openArchive,_t:{group:group,clear:function(){cache={};wsCache=null;}}};
})(window,document);
