/* SWNW Reception — «تشغيل اليوم — التمريض»: today's patients per nursing section, prep checklist, pre-visit triage,
   notices, and the nurses' presence board (from HR attendance) with automatic re-routing to general nursing. Talks only to the clinic_reception_nursing RPC. Skips trial mode.
   Supplies PR2 (2026-11-25): «تنفيذ وتسجيل المستلزمات» + «طقم الفيتلة» open from the header (performer-supplies.js); the triage
   form stores «اتقاس / رفض / متعملش» per vital and shows the vitals kit that «حفظ وإبلاغ الدكتور» consumes (cost only).
   Three steps (Dr. Dina 2026-12-28, docs/owner-decisions/01-look-and-use/2026-12-28-nursing-three-steps.md, look = docs/SWNW-CALM-STYLE.md, css
   nursing-day.css): the list, then one patient at a time: «الاستلام» (one more item of the prep list, prep_set) → «العلامات الحيوية» (prep + triage) →
   «المستلزمات» (the order form of performer-supplies.js for this patient, saved with «نفّذت ✓»). Same RPCs and payloads as before.
   The server refuses «إنهاء الكشف» while a service is not executed, so «the doctor finished» never reaches this screen by itself: step 3 waits
   while the patient waits, and opens when the patient is inside, when the service is of a nursing department, or on «الخدمة خلصت؟».
   One nurse per patient (owner 2027-01-01, mig 20261231990000): opening a patient (receive, check, supplies) asks the server to hold him first (grab → hold_take).
   Held by a colleague = not in this list, only «مع زملائك الآن: N»; «إرجاع إلى القائمة» lets him go; head nursing and managers see who holds him and can move him.
   A server without that file answers «إجراء غير معروف» → noHold, and the screen works as before. */
(function(){
'use strict';
if(window.__SWNWNursingDayOpsV1)return;
window.__SWNWNursingDayOpsV1=true;
var unlinked=null,ctx=null,data=null,notes=null,settings=null,staff=null,settingsTried=false,sel=null,view=null,form=null,loading=false,busy=false,timer=null,modalId=null;
/* did: recorded now but kept «ordered» until the visit is finished (the answer says deferred) */
var did={},perf=null,perfAt=0,perfOff=false,cur=null,q0='',only=0,doneOpen=false,from=null,failed='',winEl=null,noHold=false,found=null,findT=null;
var RECEIVED='استلام المريض',STEP=['الاستلام','العلامات الحيوية','المستلزمات'];
var SEC=[['physio','علاج طبيعي'],['dental','أسنان'],['general','تمريض عام']];
var PREP={dental:['كرسي الأسنان جاهز','أدوات التعقيم جاهزة','الأشعة السابقة على الشاشة'],physio:['سرير الجلسة جاهز','الأجهزة جاهزة','شرح الجلسة للمريض'],general:['جهاز الضغط والميزان جاهزين','ملف المريض مفتوح']};
var CHRONIC=['سكر','ضغط','قلب','ربو','غدة'];
var VIT=[['bp','ضغط الدم',['bp_sys','bp_dia']],['pulse','النبض',['pulse']],['temp','الحرارة',['temp_c']],['spo2','الأكسجين',['spo2']],['weight','الوزن',['weight_kg']],['sugar','سكر الدم',['sugar_mgdl']]];
var VS=[['measured','اتقاس'],['refused','رفض'],['not_done','متعملش']];
var RANGES=[['bp_sys','ضغط الدم الانقباضي',40,300],['bp_dia','ضغط الدم الانبساطي',20,200],['pulse','النبض',20,250],['temp_c','الحرارة',30,45],['spo2','نسبة الأكسجين',50,100],['weight_kg','الوزن',1,400],['sugar_mgdl','سكر الدم',10,1000]];
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function tm(v){return v?new Date(v).toLocaleTimeString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit'}):'—';}
function toast(msg,kind){if(window.SSMPDToast&&window.SSMPDToast.show)window.SSMPDToast.show(msg,kind||'success');}
function ws(){return ctx&&ctx.workspace;}
function trial(){return !!(ctx&&ctx.data&&ctx.data.workspace&&ctx.data.workspace.mode==='trial');}
function q(action,payload){return window.SSMPDDb.client.rpc('clinic_reception_nursing',{p_workspace:ws(),p_action:action,p_payload:payload||{}}).then(function(r){if(r.error)throw r.error;return r.data;});}
function secLabel(k){var r=SEC.filter(function(x){return x[0]===k;})[0];return r?r[1]:k;}
function root(){return document.querySelector('[data-nd-root]');}
function appt(id){return ((data&&data.appointments)||[]).filter(function(a){return a.id===id;})[0];}
function ago(v){if(!v)return '';var m=Math.max(0,Math.round((Date.now()-new Date(v).getTime())/60000));if(m<1)return 'من دلوقتي';if(m<60)return 'من '+m+' دقيقة';var h=Math.round(m/60);return 'من '+h+' ساعة';}
/* ---------------- who is with the patient now */
function mine(a){return !!(a&&a.held&&a.held.mine);}
function others(a){return !!(a&&a.held&&!a.held.mine);}
function away(k){return Number(data&&data.with_others&&data.with_others[k])||0;}
function taken(e){return !!(e&&e.hint==='nursing_hold');}
/* ok(h) after the server gave him to this nurse; h.by = a manager looks at a patient somebody else holds (read only). Lost: the message, and a fresh list */
function grab(id,stage,ok){if(busy)return;if(noHold){ok({});return;}busy=true;lock(true);
 q('hold_take',{appointment_id:id,stage:stage}).then(function(h){h=h||{};var a=appt(id);if(a&&h.held)a.held={mine:true,stage:stage};busy=false;lock(false);ok(h);},function(e){busy=false;lock(false);if(/إجراء غير معروف/.test((e&&e.message)||'')){noHold=true;ok({});return;}
  lost(e,'تعذر فتح المريض');});}
function lost(e,t){toast((e&&e.message)||t,'error');if(taken(e)){closeWin();if(view==='steps')toList();refresh(true);}}
/* «إرجاع إلى القائمة»: what was typed and not saved is asked about first, never dropped silently */
function dirty(id){if(!form||form.a.id!==id||view!=='steps'||!root().querySelector('[data-nd-form]')||form.snap==null)return false;syncText();return JSON.stringify(readForm())!==form.snap;}
function giveBack(id){if(dirty(id)){win('إرجاع إلى القائمة','<div class="calm-dlg-b"><p>لديك بيانات لم تُحفظ في فحص هذا المريض.</p></div>',btn('give_draft','حفظ مسودة ثم إرجاع','primary',id)+btn('give_now','إرجاع بدون حفظ','outline',id));return;}giveNow(id);}
function giveNow(id){if(busy)return;busy=true;lock(true);q('hold_return',{appointment_id:id}).then(function(){busy=false;lock(false);toast('عاد المريض إلى القائمة، ويظهر الآن لزملائك.');if(cur&&cur.id===id)toList();return refresh(true);},function(e){busy=false;lock(false);lost(e,'تعذر إرجاع المريض');});}
function here(n){return n.state==='present'||n.state==='unmapped'||n.state==='no_hr'||n.state==='off'&&!!n.punch_in;}
/* head nursing and managers: who holds him, return, or move to a nurse who is here and serves his section */
function seeHeld(id){var a=appt(id);if(others(a))openHeld(a);else refresh(true).then(function(){openHeld(appt(id));});}
function openHeld(a){if(!others(a))return;var h=a.held,to=((staff&&staff.nurses)||[]).filter(function(n){return n.admin_id!==h.nurse_id&&here(n)&&(n.section===a.section||n.section==='general');});
 win('المريض مع '+h.by,'<div class="calm-dlg-b"><div><h4>'+esc(a.patient_name)+'</h4><p class="nd-mut">'+dot(['مع '+esc(h.by),esc(ago(h.at)),h.stage==='supplies'?'المستلزمات':'الفحص قبل الكشف'])+'</p></div></div><div class="nd-menu">'+
  line2(at('give_now',a.id),'إرجاع إلى القائمة','يظهر لكل تمريض القسم، والمسودة المحفوظة تبقى')+
  (to.length?'<p class="nd-line">نقل إلى ممرض حاضر</p>'+to.map(function(n){return line2(at('move',a.id,' data-to="'+esc(n.admin_id)+'"'),esc(n.name),esc(secLabel(n.section)));}).join(''):'<p class="nd-line">لا يوجد ممرض آخر حاضر في هذا القسم الآن.</p>')+'</div>');}
function moveTo(id,who){if(busy)return;busy=true;q('hold_move',{appointment_id:id,to:who}).then(function(){busy=false;toast('تم نقل المريض.');return refresh(true);},function(e){busy=false;toast((e&&e.message)||'تعذر نقل المريض','error');});}
/* a name that is not in the list may be with a colleague: the server says so, nothing opens */
function askFound(again){clearTimeout(findT);var t=q0.trim();if(norm(t).length<2||noHold||!away(sel)){found=null;return;}if(!again&&found&&found.q===t)return;findT=setTimeout(function(){q('hold_find',{q:t}).then(function(r){if(q0.trim()!==t)return;found={q:t,rows:((r&&r.found)||[]).filter(function(x){return x.section===sel;})};paintFind();},function(){});},250);}
function foundHtml(){return found&&q0&&found.q===q0.trim()?found.rows.map(function(x){return '<div class="nd-go2 flat" data-nd-away><span><b>'+esc(x.patient_name)+' <span class="calm-word">مع زميلك الآن</span></b><small>'+(x.file_no?'ملف <bdi dir="ltr">'+esc(x.file_no)+'</bdi> · ':'')+'يظهر هنا بعد حفظ الفحص أو إعادته إلى القائمة</small></span></div>';}).join(''):'';}
function paintFind(){var r=root(),b=r&&r.querySelector('[data-nd-q]');if(!b||view)return;var on=document.activeElement===b,p=b.selectionStart;paint();var n=r.querySelector('[data-nd-q]');if(on&&n){n.focus();try{n.setSelectionRange(p,p);}catch(_){}}}
/* ---------------- pieces of the one look (swnw-calm.css) */
var IC={back:'<path d="M5 12h14M13 6l6 6-6 6"/>',x:'<path d="M6 6l12 12M18 6L6 18"/>',more:'<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>',clock:'<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',ok:'<path d="M5 12l5 5 9-10"/>',find:'<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>',user:'<circle cx="12" cy="8" r="3.5"/><path d="M5 20c0-4 3-6 7-6s7 2 7 6"/>',bad:'<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>'};
function svg(k){return '<svg viewBox="0 0 24 24" aria-hidden="true">'+IC[k]+'</svg>';}
function at(k,id,more){return ' data-nd="'+k+'"'+(id!=null?' data-id="'+esc(id)+'"':'')+(more||'');}
function icon(k,ic,label,id){return '<button type="button" class="calm-icon-btn"'+at(k,id)+' aria-label="'+label+'">'+svg(ic)+'</button>';}
function btn(k,text,cls,id,more){return '<button type="button" class="calm-btn '+(cls||'outline')+'"'+at(k,id,more)+'>'+text+'</button>';}
function go(k,text,id,more){return '<button type="button" class="calm-go"'+at(k,id,more)+'>'+text+'</button>';}
function how(k){return btn('how','شرح','quiet',null,' data-v="'+k+'"');}
function line2(attrs,title,small,act,cls){return '<button type="button" class="nd-go2'+(cls?' '+cls:'')+'"'+attrs+'><span><b>'+title+'</b>'+(small?'<small>'+small+'</small>':'')+'</span>'+(act||'')+'</button>';}
function cardBox(title,n,body,side,attrs){return '<section class="calm-card"'+(attrs||'')+'><div class="calm-lh"><h3>'+title+(n!=null?' <span class="calm-u">'+n+'</span>':'')+'</h3>'+(side||'')+'</div>'+body+'</section>';}
function note(cls,ic,title,text,acts){return '<section class="calm-note '+cls+'" role="'+(cls==='no'?'alert':'status')+'"><span class="calm-cir">'+svg(ic)+'</span><h3>'+title+'</h3><p>'+text+'</p>'+(acts?'<div class="calm-acts">'+acts+'</div>':'')+'</section>';}
function top(title,sub,extra,back){return '<header class="calm-top">'+icon(back||'home','back','رجوع')+'<div class="ttl"><h2>'+title+'</h2>'+(sub?'<small>'+sub+'</small>':'')+'</div>'+(extra||'')+'</header>';}
function subTop(title,sub){return top(title,sub,icon('home','x','قفل'));}
function css(){if(window.SSMPDLazy)window.SSMPDLazy.css('assets/css/nursing-day.css?v=h-628200fafc60').catch(function(){});}
function dot(l){return l.filter(Boolean).join(' · ');}
/* ---------------- windows: outside the screen, so the 15-second refresh never closes one */
function closeWin(){modalId=null;var h=winEl;winEl=null;if(h)h.remove();}
function win(title,body,foot){closeWin();var h=document.createElement('div');winEl=h;h.className='calm calm-one nd nd-win';h.dir='rtl';
 h.innerHTML='<dialog class="calm-dlg" aria-label="'+esc(title)+'"><div class="calm-dlg-h">'+icon('close','back','رجوع')+'<h3>'+esc(title)+'</h3>'+icon('close','x','قفل')+'</div>'+body+(foot?'<div class="calm-dlg-f">'+foot+'</div>':'')+'</dialog>';
 document.body.appendChild(h);var g=h.firstChild;g.addEventListener('close',function(){if(winEl===h)closeWin();});
 h.addEventListener('click',function(e){if(e.target===g){closeWin();return;}if(e.target.closest('[data-pa-nd]')){closeWin();return;}var b=e.target.closest('[data-nd]');if(!b)return;if(b.dataset.nd!=='prep')closeWin();if(b.dataset.nd!=='close')act(b);});
 if(g.showModal)g.showModal();else g.setAttribute('open','');return h;}
var HOW={list:['يمر كل مريض بثلاث خطوات: الاستلام، ثم التجهيز والعلامات الحيوية، ثم المستلزمات.','تفتح الخطوة الحالية تلقائيًا. في الشريط الصغير تحت الاسم: الغامق تم، والأزرق الخطوة الحالية.','اضغط على رقم أي خطوة لعرض مرضاها فقط، واضغط مرة أخرى لعرض الكل.','عند فتح مريض يصبح معك وحدك ولا يظهر لزملائك، حتى تحفظ الفحص أو تضغط «إرجاع إلى القائمة». يعود تلقائيًا بعد 15 دقيقة بدون حفظ.','يظهر مرضى القسم لليوم فقط، ويُسجَّل فتح كل ملف باسمك.'],
 kit:['يُخصم مع «حفظ وإبلاغ الدكتور»، ولا يُضاف إلى فاتورة المريض.','القياس المرفوض أو الذي لم يتم لا يُخصم له شيء.','رئيسة التمريض تحدد الطقم من «المستلزمات والمخزن».'],
 supplies:['ما هو «في سعر الخدمة» يُخصم من المخزن كتكلفة فقط.','ما «يُحاسب» أو يزيد عن المقرر يُضاف إلى فاتورة المريض قبل التحصيل، ويلزم موافقة المريض على الزيادة.','«نفّذت ✓» يسجل الخدمة ومستلزماتها معًا.'],
 wait:['تُسجَّل المستلزمات مع تنفيذ الخدمة، وتفتح هذه الخطوة تلقائيًا عند دخول المريض للكشف.','الخدمة التي ينفذها التمريض تُسجَّل مباشرة.','إذا تمت الخدمة والمريض ما زال في الانتظار، اضغط «تسجيل المستلزمات».']};
function openHow(k){win('شرح','<div class="calm-dlg-b"><ul class="nd-how">'+HOW[k].map(function(x){return '<li>'+x+'</li>';}).join('')+'</ul></div>');}
/* «مستلزمات المريض» (request 63, mig 20270103110000): offered only while the server says the switch is on; asked once */
var psup=null;function askPsup(){if(psup)return;psup={};window.SSMPDDb.client.rpc('nurse_supplies',{p_workspace:ws(),p_action:'state',p:{}}).then(function(r){if(r&&!r.error&&r.data){psup=r.data;if(psup.on||psup.parked)paintIfIdle();psupLink();}},function(){});}
function parkedLink(r){var f=psup&&psup.parked&&r.querySelector('.calm-card');if(f)f.insertAdjacentHTML('beforeend',line2(at('parked'),'أصناف بلا سعر',psup.parked+' سجّلها التمريض ولم تُضَف إلى حساب'));}
function psupLink(){var r=root(),f=r&&view==='steps'&&cur&&cur.step===3&&psup&&psup.on&&psup.record&&(cur.a.status==='arrived')&&!r.querySelector('[data-nd="psup"]')&&r.querySelector('.nd-foot,[data-nd-sup]');if(f)f.insertAdjacentHTML('beforebegin','<section class="calm-card">'+line2(at('psup',cur.id),'مستلزمات المريض','سجّل ما استخدمته الآن ليصل إلى الاستقبال')+'</section>');}
var STORES={stmoves:'moves',stwaste:'waste',stexpiry:'expiry'};
function isNurse(){var R=window.SSMPDRoles,A=window.SSMPDAuth;return !!(R&&A&&A.currentAdmin&&R.hasAnyRole&&R.hasAnyRole(A.currentAdmin,['nursing','head_nursing']));}
function kitManager(){var R=window.SSMPDRoles,A=window.SSMPDAuth;return !!(R&&A&&A.currentAdmin&&R.hasAnyRole&&R.hasAnyRole(A.currentAdmin,['head_nursing','super_admin','general_manager']));}
/* ---------------- where each patient stands */
function secRows(k){return ((data&&data.appointments)||[]).filter(function(a){return a.section===k;});}
function group(a){var qs=a.queue_status,s=a.status;if(s==='completed'||qs==='done')return 'done';if(qs==='in_service')return 'in';if(qs==='called'||qs==='waiting'||s==='arrived')return 'now';return 'later';}
function prepItems(a){return PREP[a.section]||PREP.general;}
function prepDone(a){var it=prepItems(a);return (a.prep||[]).filter(function(x){return it.indexOf(x)>=0;}).length;}
function received(a){return (a.prep||[]).indexOf(RECEIVED)>=0||a.triage==='recorded'||a.triage==='draft';}
/* the services of this appointment in the caller's departments (the «تنفيذ وتسجيل المستلزمات» list); null = not known */
function ordersOf(a){return perf&&perf.orders?perf.orders.filter(function(o){return mineOf(a,o);}):null;}
function mineOf(a,o){return !!a.file_no&&String(o.file_no||'')===String(a.file_no)&&(!o.starts_at||!a.starts_at||+new Date(o.starts_at)===+new Date(a.starts_at));}
function waits(o){return !!o.can_execute&&!did[o.id];}
function pending(a){return (ordersOf(a)||[]).filter(waits);}
function supplied(a){var l=ordersOf(a);return !!(l&&l.length&&!l.some(waits));}
function byNurse(o){return /تمريض/.test(o.department||'');}
/* 0 = not here yet or finished · 1 · 2 · 3 · 4 = the nurse's part is done, the visit is still open */
function stepOf(a){var g=group(a);if(g==='later'||g==='done')return 0;if(g==='in')return supplied(a)?4:3;if(!received(a))return 1;if(a.triage!=='recorded')return 2;return supplied(a)?4:3;}
function hot(a){return a.queue_status==='called'&&a.triage!=='recorded';}
function word(a){var g=group(a);if(g==='done')return ['تم','ok'];if(mine(a)&&!hot(a))return ['معك الآن','ok'];if(others(a))return ['مع '+esc(a.held.by),''];if(a.status==='no_show'||a.queue_status==='no_show')return ['لم يحضر',''];if(g==='later')return ['لم يصل بعد',''];if(stepOf(a)===4)return ['تمت الخطوات','ok'];if(g==='in')return ['داخل الكشف','ok'];
 if(a.queue_status==='called')return ['تم النداء عليه',hot(a)?'wait':'ok'];if(a.queue_status==='on_hold')return ['بانتظار نتيجة',''];if(a.triage==='draft')return ['فحص مسودة','wait'];if(a.triage==='recorded')return ['بانتظار الدكتور',''];return ['وصل',''];}
function mini(a){var s=stepOf(a);return s?'<span class="nd-mini" aria-hidden="true">'+[1,2,3].map(function(i){return '<i class="'+(i<s?'d':i===s?'o':'')+'"></i>';}).join('')+'</span>':'';}
function turn(a){return mine(a)?0:others(a)?2:1;}
function ranked(l){return l.slice().sort(function(a,b){return turn(a)-turn(b)||(hot(b)-hot(a))||stepOf(a)-stepOf(b)||(a.ticket_no==null?1e6:a.ticket_no)-(b.ticket_no==null?1e6:b.ticket_no)||String(a.starts_at).localeCompare(String(b.starts_at));});}
function goText(a){var s=stepOf(a);return others(a)?'إرجاع أو نقل':s===1?'استلام':s===2?(a.triage==='draft'||hot(a)?'استكمال الفحص':'تسجيل الفحص'):s===4?'عرض الخطوات':group(a)==='in'?'تسجيل المستلزمات':'عرض الخطوة 3';}
function count(k){return ((data&&data.appointments)||[]).filter(function(a){return a.section===k;}).length;}
function facts(a){var p=paidMark(a);return factsText(a)+(p?'<br>'+p:'');}
function factsText(a){var g=group(a),s=stepOf(a),l=ordersOf(a);return dot([esc(tm(a.starts_at)),esc(a.service||''),esc(a.doctor||''),g==='in'&&a.triage!=='recorded'?'<em>الفحص غير مكتمل</em>':'',s===3&&g==='now'?'تم تسجيل الفحص':'',g==='in'&&s===3?(l&&l.length?'المستلزمات لم تُسجَّل':l?'لا توجد خدمات لقسمك':''):'',g==='later'?'التجهيز '+prepDone(a)+' من '+prepItems(a).length:'',mine(a)&&hot(a)?'<span class="calm-word ok">معك الآن</span>':''])+(a.taken_by?'<br>مع التمريض العام · '+esc(a.taken_by):'');}
/* «تم التحصيل» (Dr. Dina 2026-12-28, 20261228160000): yes or no only, never an amount; nothing when the server says nothing (no visit yet, or no such key) */
function paidMark(a){return a.paid===true?'<span class="calm-word ok" data-nd-paid="1">تم التحصيل</span>':a.paid===false?'<span class="calm-word wait" data-nd-paid="0">مبالغ غير محصّلة</span>':'';}
function tags(a){return ' data-nd-card="'+esc(a.id)+'" data-nd-group="'+group(a)+'" data-nd-step="'+stepOf(a)+'"';}
function acts(a,more){return go(others(a)?'held':'open',goText(a),a.id)+(mine(a)?btn('give','إرجاع إلى القائمة','quiet',a.id):'')+more;}
function row(a){var w=word(a),done=group(a)==='done';return '<div class="calm-row nd-pc"'+tags(a)+'><h4>'+esc(a.patient_name)+' <span class="calm-word '+w[1]+'">'+w[0]+'</span></h4><div class="calm-amt">'+(a.ticket_no!=null?'<span class="calm-u">رقم</span> '+esc(a.ticket_no):'')+'</div><p>'+mini(a)+facts(a)+'</p><div class="calm-acts">'+(done?go('open_file','افتح الملف',a.id)+moreBtn(a):acts(a,moreBtn(a)))+'</div></div>';}
function moreBtn(a){return btn('more','المزيد','quiet',a.id,' aria-label="المزيد — '+esc(a.patient_name)+'"');}
function draftName(a){return a.section==='dental'?'مسودة جلسة الأسنان':a.section==='physio'?'مسودة جلسة العلاج الطبيعي':'';}
/* «المزيد» of one patient: every action the «⋯» menu had, and the two that were one window further */
function openMore(a){if(!a)return;var N=window.SSMPDPatientActionsNursing,id=' data-id="'+esc(a.id)+'"',nd=function(k,t,s,x){return line2(at(k,a.id,x),t,s);};
 var h=win('المزيد — '+a.patient_name,'<div class="nd-menu">'+(N&&N.mine()&&window.SSMPDPatientActions?line2(' data-pa-nd="'+esc(a.id)+'"','زراير المريض','العلامات الحيوية والتنفيذ وصرف المستلزمات'):'')+(mine(a)?nd('give','إرجاع إلى القائمة','يظهر لزملائك، وما حُفظ يبقى'):others(a)?nd('held','المريض مع '+esc(a.held.by),'إرجاع إلى القائمة أو نقل إلى ممرض آخر'):'')+
  nd('open_file','افتح الملف','يُسجَّل فتح كل ملف')+nd('triage','الفحص قبل الكشف','العلامات الحيوية وأسئلة المريض')+nd('details','التجهيز والتفاصيل','قائمة التجهيز وتفاصيل الحجز')+(draftName(a)?nd('draft',draftName(a),'تُحفظ لمراجعة الدكتور'):'')+
  nd('extra','صرف مستلزم إضافي','إضافة على الخدمة من مخزنك',' hidden')+(N&&N.device&&N.device(a.id)?nd('device','تنفيذ بالجهاز والعداد','الليزر والخدمات التي تتطلب جهازًا'):'')+'</div>');
 var H=window.SSMPDNursingHome,x=h.querySelector('[data-nd="extra"]');if(H&&H.whenReady&&N&&N.supplies)H.whenReady(function(ok){if(ok&&x.isConnected)x.hidden=false;});}
function openDraftFor(a){var D=window.SWNWClinicalDrafts;if(!D){toast('تعذر فتح المسودة','error');return;}if(!a||(a.section!=='dental'&&a.section!=='physio'))return;D.open({kind:a.section,appointmentId:a.id,patientId:a.archive_patient_id,patientLabel:a.patient_name+(a.service?' — '+a.service:'')});}
function notesHtml(){var items=(notes&&notes.items)||[];
 return subTop('التنبيهات',esc((notes&&notes.unread)||0)+' تنبيهات جديدة')+'<section class="calm-card" data-nd-notes>'+(items.length?items.slice(0,30).map(function(n){return line2(at('note',n.id,' data-appt="'+esc(n.appointment_id||'')+'" data-kind="'+esc(n.kind||'')+'"'),esc(n.title)+(n.read?'':' <span class="calm-word wait">جديد</span>'),'من الاستقبال · '+esc(ago(n.created_at)));}).join(''):'<p class="nd-line">لا توجد تنبيهات</p>')+'</section>';}
function storesHtml(){var P=window.SSMPDPerformerSupplies,H=window.SSMPDNursingHome,b=(P?line2(at('performer'),'تنفيذ وتسجيل المستلزمات','كل خدمات القسم اليوم'):'')+(P&&kitManager()?line2(at('kit'),'طقم الفيتلة','مستلزمات قياس العلامات الحيوية'):'')+(P&&window.SSMPDOpenPack?line2(at('openpack'),'العبوة المفتوحة','المتبقي في العبوات والهالك منها'):'')+(window.SSMPDLazy&&isNurse()?line2(at('nurwaste'),'تسجيل هالك القسم','صنف تالف أو منتهي الصلاحية من مخزن قسمك'):'')+(window.SSMPDLazy?line2(at('myuse'),'استهلاكي اليوم وأمس','ما سجّلته من مستلزمات، والخدمات التي لم تُسجَّل بعد'):'');
 return subTop('المستلزمات والمخزن','')+(b?'<section class="calm-card">'+b+'</section>':'')+(H?H.html({performer:!!P,kit:kitManager(),triage:true,stores:kitManager()&&!!window.SSMPDLazy}):'');}
function secs(){return data.sections||[];}
function match(a){var t=norm(q0);return (!only||stepOf(a)===only)&&(!t||norm(a.patient_name+' '+(a.file_no||'')).indexOf(t)>=0);}
function norm(v){return String(v||'').toLowerCase().replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[٠-٩]/g,function(c){return c.charCodeAt(0)-1632;}).trim();}
function dayText(){try{return new Date(data.date+'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn',{weekday:'long',timeZone:'UTC'})+' '+data.date.slice(8)+'/'+data.date.slice(5,7);}catch(e){return data.date||'';}}
function gaps(){return ['physio','dental'].filter(function(k){return staff&&staff.covered&&staff.covered[k]===false;});}
function listHtml(){var S=secs();if(!sel||S.indexOf(sel)<0)sel=S[0]||null;
 var rows=secRows(sel),n=function(g){return rows.filter(function(a){return group(a)===g;});},now=n('now'),inn=n('in'),here=ranked(now.concat(inn)),miss=now.filter(function(a){return a.triage!=='recorded';}).length;
 var list=here.filter(match),free=!only&&!q0,first=free?list[0]:null,rest=first?list.slice(1):list,later=n('later').filter(function(a){return !only&&match(a);}),done=n('done').filter(function(a){return !only&&match(a);});
 var withN=rows.filter(others).length,hero='<section class="calm-card calm-hero" data-nd-stats><small>المرضى الحاليون</small><b>'+here.length+'</b><p>'+dot([now.length+' في الانتظار',inn.length+' داخل الكشف',n('later').length+' لاحقًا',miss?'<em>'+miss+' فحصهم غير مكتمل</em>':''])+(away(sel)?'<br><span data-nd-with>مع زملائك الآن: '+away(sel)+'</span>':withN?'<br><span data-nd-with>مع التمريض الآن: '+withN+'</span>':'')+'</p><div class="calm-steps">'+['الاستلام','العلامات','المستلزمات'].map(function(t,i){var c=here.filter(function(a){return stepOf(a)===i+1;}).length;return '<button type="button"'+at('only',null,' data-v="'+(i+1)+'"')+' aria-pressed="'+(only===i+1)+'"'+(c?'':' class="zero"')+'><b>'+c+'</b>'+t+'</button>';}).join('')+'</div></section>';
 var lead=first?'<div class="nd-lead nd-pc"'+tags(first)+'>'+note(hot(first)?'wait':'',hot(first)?'clock':'user',esc(first.patient_name)+(hot(first)?' <em>تم النداء عليه</em>':' <span class="calm-word'+(mine(first)?' ok':'')+'">'+word(first)[0]+'</span>'),dot([first.ticket_no!=null?'رقم '+esc(first.ticket_no):'',stepOf(first)<4?'الخطوة '+stepOf(first)+' من 3'+(hot(first)?'، والفحص غير مكتمل':''):'',facts(first)]),acts(first,moreBtn(first)))+'</div>':'';
 var find=rows.length||away(sel)?'<label class="calm-search">'+svg('find')+'<input type="search" data-nd-q value="'+esc(q0)+'" placeholder="ابحث باسم المريض أو رقم الملف" aria-label="ابحث باسم المريض أو رقم الملف"></label>':'';
 var fh=foundHtml(),main=!rows.length&&!away(sel)?'<div class="calm-card calm-empty"><span class="calm-cir">'+svg('user')+'</span><b>لا يوجد مرضى في القسم اليوم</b>تظهر الحجوزات هنا عند تسجيلها.</div>':
  rest.length||!free?cardBox(only?'خطوة '+STEP[only-1]:q0?'نتيجة البحث':'التالي',rest.length+(fh?found.rows.length:0),rest.length||fh?rest.map(row).join('')+fh:'<p class="nd-line">'+(only?'لا يوجد مرضى في هذه الخطوة حاليًا.':later.length||done.length?'لا يوجد مريض حالي بهذا الاسم أو الرقم.':'لا يوجد مريض بهذا الاسم أو الرقم.')+'</p>',only?btn('only','عرض الكل','quiet',null,' data-v="0"'):how('list'),' data-nd-list'):
  !here.length?'<div class="calm-card calm-empty"><b>'+(away(sel)?'كل المرضى مع زملائك الآن':'لا يوجد مرضى في الانتظار حاليًا')+'</b>'+(away(sel)?'يظهر المريض هنا بعد حفظ فحصه أو إعادته إلى القائمة.':'يظهر المريض هنا عند تسجيل وصوله.')+'</div>':'';
 var side=later.length||done.length?'<section class="calm-card">'+(later.length?'<div class="calm-lh"><h3>مواعيد لاحقة <span class="calm-u">'+later.length+'</span></h3></div>'+later.map(function(a){return line2(at('details',a.id,tags(a)),esc(a.patient_name)+(a.held||word(a)[0]==='لم يحضر'?' <span class="calm-word '+word(a)[1]+'">'+word(a)[0]+'</span>':''),facts(a),'تجهيز الحجز','nd-pc');}).join(''):'')+
  (done.length?line2(at('done',null,' aria-expanded="'+(doneOpen||!!q0)+'"'),'زيارات مكتملة',done.length===1?'مريض واحد':done.length===2?'مريضين':done.length+(done.length<=10?' مرضى':' مريض'))+(doneOpen||q0?'<div class="nd-done">'+done.map(row).join('')+'</div>':''):'')+'</section>':'';
 var g=gaps(),un=(notes&&notes.unread)||0,P=window.SSMPDPerformerSupplies||window.SSMPDNursingHome;
 var work=cardBox('مهام اليوم الأخرى',null,line2(at('notes'),'التنبيهات',un?'<em>'+(un===1?'تنبيه جديد':un===2?'تنبيهان جديدان':un+' تنبيهات جديدة')+'</em> من الاستقبال':'لا توجد تنبيهات جديدة')+
  (P?line2(at('tools'),'المستلزمات والمخزن',kitManager()?'الصرف والجرد وطقم الفيتلة ومتابعة المخازن':'الصرف والجرد والعبوة المفتوحة'):'')+
  (staff&&staff.nurses||unlinked&&unlinked.length?line2(at('staff'),'تمريض اليوم',(g.length?'<em>'+g.map(secLabel).join(' و')+': لا يوجد تمريض حاضر، والحالات لدى التمريض العام</em>':'الحضور من البصمة'+(settings&&settings.nurses?'، وتغيير القسم':''))+(unlinked&&unlinked.length?'<br>'+unlinked.length+' من الأطباء بدون حساب مرتبط':'')):''));
 return top('تشغيل اليوم — التمريض','اليوم: '+esc(dayText()),sel?(S.length>1?btn('secs',esc(secLabel(sel)),'outline',null,' aria-label="القسم: '+esc(secLabel(sel))+' — تغيير القسم"'):'<span class="calm-word">'+esc(secLabel(sel))+'</span>'):'','leave')+'<div class="nd-lay"><div>'+hero+lead+find+main+'</div><div>'+side+work+'</div></div>';}
function openSecs(){win('القسم','<div class="nd-menu">'+secs().map(function(k){return line2(at('tab',null,' data-sec="'+k+'" aria-pressed="'+(k===sel)+'"'),esc(secLabel(k))+(k===sel?' <span class="calm-word ok">المعروض</span>':''),count(k)+' مريض اليوم'+(data.my_section===k?' · قسمك':''));}).join('')+'</div>');}
var STATE={present:['حاضر','g'],absent:['غايب','r'],out:['خرج','r'],upcoming:['ورديته لسه مابدأتش',''],leave:['إجازة',''],off:['مش في جدول النهارده',''],unmapped:['مالوش بصمة متربطة','a'],no_hr:['مش متسجل في الموارد البشرية','a']};
var SECTXT={physio:'العلاج الطبيعي',dental:'الأسنان'};
function cases(n){return n===1?'حالة واحدة':n===2?'حالتين':n+' حالات';}
function why(n){var s=n.state;if(s==='absent')return 'غايب النهارده لحد دلوقتي'+(n.exp_start?' (ورديته من '+tm(n.exp_start)+')':'');if(s==='upcoming')return 'ورديته لسه مابدأتش'+(n.exp_start?' (من '+tm(n.exp_start)+')':'');if(s==='leave')return 'إجازة النهارده';if(s==='off')return n.punch_in?'بصم '+tm(n.punch_in)+' ومفيش له وردية النهارده':'مش في جدول النهارده';if(s==='out')return 'خرج الساعة '+tm(n.last_out);if(s==='unmapped')return 'مالوش بصمة متربطة في الموارد البشرية';if(s==='no_hr')return 'مش متسجل في الموارد البشرية';return '';}
function routeNotes(){var h='',ns=staff.nurses||[];['physio','dental'].forEach(function(k){if(!staff.covered||staff.covered[k]!==false)return;var who=ns.filter(function(n){return n.section===k;});
  h+='<div class="nd-rt" data-nd-route="'+k+'"><span>'+(who.length?who.map(function(n){return '<b>'+esc(n.name)+'</b> ('+esc(secLabel(k))+') '+esc(why(n));}).join('، و')+'، فحالات '+SECTXT[k]+' اتحولت للتمريض العام.':'مفيش تمريض '+esc(secLabel(k))+' متسجل، فحالات '+SECTXT[k]+' مع التمريض العام.')+'</span></div>';});
 ns.forEach(function(n){if(n.section==='general'||n.state!=='present')return;var late=n.late_min>0,ret=n.returned||0,kept=n.kept||0;if(!late&&!ret&&!kept)return;
  h+='<div class="nd-rt" data-nd-back="'+esc(n.admin_id)+'"><span><b>'+esc(n.name)+'</b> ('+esc(secLabel(n.section))+') بصم '+tm(n.first_in)+(late?' — متأخر '+n.late_min+' دقيقة':'')+'.'+(ret?' رجعله '+cases(ret)+' محدش بدأ فيها.':'')+(kept?' '+cases(kept)+' فضلوا مع التمريض العام لأنهم بدأوا فيهم.':'')+'</span></div>';});
 return h;}
/* «اعمل وردية النهارده» (owner 2026-11-27, mockup docs/ui-references/mockups/hr-flex-shifts.html): someone who clocked in with no shift today
   gets a one-day shift from HR or the direct manager (hr_day_shift quick_save; the server decides can_quick). */
function cairoDay(){if(window.SSMPDBusinessDay)return window.SSMPDBusinessDay.today();/* «يوم العمل» 20261127340000 */return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}
function hhmm(v){var t=v?new Date(v):new Date();var p=new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit',hour12:false}).format(t).split(':');var m=+p[0]*60+(+p[1]);m=Math.floor(m/30)*30;return [m,String(Math.floor(m/60)).padStart(2,'0')+':'+String(m%60).padStart(2,'0')];}
function openQuick(b){var st=hhmm(b.dataset.in),en=Math.min(st[0]+480,1439),ens=String(Math.floor(en/60)).padStart(2,'0')+':'+String(en%60).padStart(2,'0');
 var m=win('وردية النهارده — '+b.dataset.name,'<div class="calm-dlg-b"><div class="nd-two"><label>الوردية من الساعة<input class="calm-input" type="time" name="q_start" value="'+st[1]+'"></label><label>الوردية لحد الساعة<input class="calm-input" type="time" name="q_end" value="'+ens+'"></label></div>'+
  '<label>سبب الوردية (اختياري)<input class="calm-input" name="q_note" maxlength="300" placeholder="مثلاً: تغطية عيادة الأسنان"></label><p class="nd-mut">لهذا اليوم فقط، وتُحسب كأي وردية: البصمة والتأخير وتشغيل اليوم والمرتب.</p><p class="nd-err" role="alert" data-q-err></p></div>',
  '<button type="button" class="calm-btn primary" data-q="save">احفظ وردية النهارده</button>'+btn('close','إلغاء'));m.dataset.ndQuick=b.dataset.id;
 m.addEventListener('click',function(e){var x=e.target.closest('[data-q]');if(!x)return;
  if(x.disabled)return;x.disabled=true;var v=function(n){return m.querySelector('[name='+n+']').value;};
  window.SSMPDDb.client.rpc('hr_day_shift',{p_action:'quick_save',p_payload:{person_id:b.dataset.id,day:cairoDay(),start:v('q_start'),end:v('q_end'),note:v('q_note')}}).then(function(r){if(r.error)throw r.error;
   toast('اتحفظت وردية النهارده لـ '+b.dataset.name);if(winEl===m)closeWin();return loadStaff();}).catch(function(err){x.disabled=false;m.querySelector('[data-q-err]').textContent=(err&&err.message)||'تعذر الحفظ';});});
 var f=m.querySelector('[name=q_start]');if(f)f.focus();}
function staffHtml(){var W={g:'ok',r:'no',a:'wait'};
 var warn=(unlinked&&unlinked.length)?cardBox('أطباء أسنان وعلاج طبيعي بدون حساب مرتبط',unlinked.length,'<p class="nd-line">يُحوَّل الاعتماد لطبيب القسم أو الإدارة: '+unlinked.map(function(d){return esc(d.name);}).join('، ')+'</p>','',' data-nd-unlinked'):'';
 var head=subTop('تمريض اليوم',staff&&staff.now?'من البصمة · آخر تحديث '+tm(staff.now):'');if(!staff||!staff.nurses)return head+(warn||'<p class="calm-card calm-empty">لا توجد بيانات حضور حاليًا</p>');
 var rows=staff.nurses.map(function(n){var st=STATE[n.state]||[n.state||'—',''],chip=st[0]+(n.state==='present'&&n.late_min>0?' · متأخر '+n.late_min+' د':'');if(n.state==='present'&&n.late_min>0)st=['','a'];if(n.state==='off'&&n.punch_in){st=['','a'];chip='حاضر من '+tm(n.punch_in)+' — مفيش وردية النهارده';}
  var when=n.first_in?'بصم '+tm(n.first_in):(n.state==='absent'?'مابصمش':'');if(n.exp_start&&n.state!=='leave')when+=(when?' · ':'')+'وردية '+tm(n.exp_start)+'–'+tm(n.exp_end);if(n.state==='leave')when='إجازة معتمدة من الموارد البشرية';
  return '<div class="nd-nr" data-nd-nurse="'+esc(n.admin_id)+'" data-state="'+esc(n.state)+'"><h4>'+esc(n.name)+' <span class="calm-word '+(W[st[1]]||'')+'">'+esc(chip)+'</span></h4><p>'+dot([esc(secLabel(n.section)),esc(when)])+'</p>'+(n.state==='off'&&n.can_quick&&n.person_id?go('quick','اعمل وردية النهارده',n.person_id,' data-name="'+esc(n.name)+'" data-in="'+esc(n.punch_in||'')+'"'):'')+'</div>';}).join('');
 var ex=(settings&&settings.nurses)?'<section class="calm-card nd-pad" data-nd-ex><h3>تغيير قسم ممرض</h3><p class="nd-mut">للمدير فقط، عند عمل ممرض في قسم غير قسمه في الموارد البشرية. يستمر التغيير حتى إعادته إلى «زي الموارد البشرية».</p>'+
  settings.nurses.map(function(n){var ov=n.override||'';return '<label class="nd-exr"><span>'+esc(n.name)+'</span><select class="calm-input" data-nd-ov="'+esc(n.admin_id)+'" aria-label="قسم '+esc(n.name)+'"><option value="">زي الموارد البشرية</option>'+SEC.map(function(s){return '<option value="'+s[0]+'"'+(ov===s[0]?' selected':'')+'>'+s[1]+'</option>';}).join('')+'</select></label>';}).join('')+'</section>':'';
 var routes=routeNotes();return head+warn+(routes?'<section class="calm-card nd-pad">'+routes+'</section>':'')+'<section class="calm-card" data-nd-staff>'+rows+
 '<p class="nd-line">الحضور من جهاز البصمة وجدول الورديات، والقسم من الوظيفة في الموارد البشرية. عند بصمة ممرض القسم تعود إليه تلقائيًا الحالات التي لم يبدأ فيها أحد.</p></section>'+ex;}
function shell(h){return '<div class="calm calm-one nd" dir="rtl">'+h+'</div>';}
function toList(){view=null;form=null;cur=null;from=null;paint();up();}
function up(){var r=root(),t=r&&r.querySelector('.calm-top');if(t&&t.getBoundingClientRect().top<0&&t.scrollIntoView)t.scrollIntoView();}
function paint(){var r=root();if(!r)return;if(view==='steps'&&cur){paintSteps(r);return;}
 if(view==='notes'||view==='staff'||view==='stores'){r.innerHTML=shell(!data?'':view==='notes'?notesHtml():view==='staff'?staffHtml():storesHtml());if(view==='stores')parkedLink(r);return;}
 var home=function(){view=from;from=null;paint();refresh(true);};
 if(view==='openpack'){/* «العبوة المفتوحة» (mig 20261214120000, inventory-open-pack.js) */if(r.querySelector('[data-nd-sub="openpack"]'))return;r.innerHTML='<div data-nd-sub="openpack"></div>';var eo=r.querySelector('[data-nd-sub]');
  if(window.SSMPDOpenPack)window.SSMPDOpenPack.mount(eo,{workspace:ws(),back:home});else home();return;}
 if(view==='myuse'){/* «استهلاكي اليوم وأمس» (request 86, mig 20261229840000): the nurse's own rows, loaded on the first press */
  if(r.querySelector('[data-nd-sub="myuse"]'))return;r.innerHTML='<div data-nd-sub="myuse"></div>';var em=r.querySelector('[data-nd-sub]');
  window.SSMPDLazy.css('assets/css/inventory-nursing-stores.css?v=h-e52957fc3cfa').catch(function(){});
  window.SSMPDLazy.script(['assets/js/patients/nursing-my-use.js?v=h-2c193ef1e98b']).then(function(){if(em.isConnected)window.SSMPDNursingMyUse.mount(em,{back:home,record:window.SSMPDPerformerSupplies?function(){view='performer';paint();}:null});})
   .catch(function(e){if(!em.isConnected)return;toast((e&&e.message)||'تعذر فتح الشاشة','error');home();});return;}
 if(view==='nurwaste'){/* «تسجيل هالك القسم» (request 63, mig 20270103100000): nursing and head nursing, loaded on the first press */
  if(r.querySelector('[data-nd-sub="nurwaste"]'))return;r.innerHTML='<div data-nd-sub="nurwaste"></div>';var ew=r.querySelector('[data-nd-sub]');
  window.SSMPDLazy.css('assets/css/inventory-nursing-stores.css?v=h-e52957fc3cfa').catch(function(){});
  window.SSMPDLazy.script(['assets/js/inventory/inventory-nurse-waste.js?v=h-9a564ad3ab5d']).then(function(){if(ew.isConnected)window.SSMPDNurseWaste.mount(ew,{back:home});})
   .catch(function(e){if(!ew.isConnected)return;toast((e&&e.message)||'تعذر فتح الشاشة','error');home();});return;}
 if(STORES[view]){/* «حركة المخازن»، «الهالك»، «صلاحية الأدوية» (request 63, mig 20261227190000): head nursing and the managers, loaded on the first press */
  if(r.querySelector('[data-nd-sub="'+view+'"]'))return;var which=view;r.innerHTML='<div data-nd-sub="'+which+'"></div>';var es=r.querySelector('[data-nd-sub]');
  window.SSMPDLazy.css('assets/css/inventory-nursing-stores.css?v=h-e52957fc3cfa').catch(function(){});
  window.SSMPDLazy.script(['assets/js/inventory/inventory-nursing-stores.js?v=h-e31ecafe8ad6']).then(function(){if(es.isConnected)window.SSMPDNursingStores.mount(es,STORES[which],{back:home});})
   .catch(function(e){if(!es.isConnected)return;toast((e&&e.message)||'تعذر فتح الشاشة','error');home();});return;}
 if(view==='psup'||view==='parked'){if(r.querySelector('[data-nd-sub="'+view+'"]'))return;var pk=view==='parked',pid=cur&&cur.id;r.innerHTML='<div data-nd-sub="'+view+'"></div>';var ep=r.querySelector('[data-nd-sub]'),bk=pk?home:function(){view='steps';r.innerHTML='';paint();up();refresh(true);};
  Promise.all([window.SSMPDLazy.css('assets/css/nurse-supplies.css?v=h-ec0293dbf514').catch(function(){}),window.SSMPDLazy.script(['assets/js/patients/nursing-patient-supplies.js?v=h-d759941b09f7'])]).then(function(){if(ep.isConnected)window.SSMPDNursePatientSupplies[pk?'parked':'mount'](ep,{workspace:ws(),id:pid,back:bk});})
   .catch(function(e){if(!ep.isConnected)return;toast((e&&e.message)||'تعذر فتح الشاشة','error');bk();});return;}
 if(view==='performer'||view==='kit'){if(r.querySelector('[data-nd-sub="'+view+'"]'))return;var P=window.SSMPDPerformerSupplies;r.innerHTML='<div data-nd-sub="'+view+'"></div>';var el=r.querySelector('[data-nd-sub]');
  if(P)P[view==='kit'?'mountKit':'mount'](el,{workspace:ws(),back:function(){perfAt=0;home();}});else home();return;}
 r.innerHTML=shell(data?listHtml():failed?top('تشغيل اليوم — التمريض','','','leave')+note('no','bad','تعذر فتح <em>تشغيل اليوم</em>',esc(failed),go('retry','إعادة المحاولة')):'<p class="calm-card calm-empty" role="status">جاري التحميل…</p>');}
/* ---------------- one patient, three steps */
function stepBar(a,on){var ok=[received(a),a.triage==='recorded',supplied(a)];return '<nav class="nd-stp" aria-label="خطوات المريض">'+STEP.map(function(t,i){var c=i+1===on?'on':ok[i]?'done':'';return '<button type="button" class="'+c+'"'+at('step',null,' data-v="'+(i+1)+'"')+(c==='on'?' aria-current="step"':'')+'><i></i><b><span class="n">'+(c==='done'?svg('ok'):i+1)+'</span>'+t+'</b></button>';}).join('')+'</nav>';}
function frame(a,on,sub,body){return shell(top(esc(a.patient_name),sub,icon('more','more','المزيد',a.id)+icon('list','x','قفل'),'back')+stepBar(a,on)+body);}
function sub(a,n){return dot([n+' من 3',a.ticket_no!=null?'رقم '+esc(a.ticket_no):'',esc(a.service||'')]);}
function foot(h){return '<div class="nd-foot">'+h+'</div>';}
/* entering a patient from the list or «المريض التالي»: hold first, then the step */
function enter(id,n){var a=appt(id);if(!a||busy)return;if(n===2){openTriage(id);return;}if(n===3&&!perf&&!perfOff&&!noHold&&window.SSMPDPerformerSupplies){busy=true;loadPerf(true).then(function(){busy=false;if(perf)enter(id,3);else openAt(id,3);});return;}if(n===3&&!supplyNow(a)){openAt(id,3);return;}grab(id,n===3?'supplies':'check',function(h){if(h.by){seeHeld(id);return;}openAt(id,n);});}
function openAt(id,n){var a=appt(id);if(!a||busy)return;if(n===2){openTriage(id);return;}if(!cur||cur.id!==id){cur={id:id,a:a,trail:[]};form=null;}else if(view==='steps'){syncText();cur.trail.push(cur.step);}cur.step=n;view='steps';if(root())root().innerHTML='';paint();up();if(n===3)step3Read();}
/* the form reads the services itself; without a form (waiting, done, nothing asked for) they are read here */
function step3Read(){var r=root();if(r&&!r.querySelector('[data-nd-sup]'))loadPerf(true);}
function paintSteps(r){var a=appt(cur.id)||cur.a;cur.a=a;
 if(cur.step===2&&form){r.innerHTML=frame(a,2,sub(a,2),triageHtml());if(form.ro)r.querySelectorAll('[data-nd-prep] input,[data-nd-form] :is(input,textarea,select,.nd-seg button,.nd-chs button,[data-nd-smoking] button)').forEach(function(x){x.disabled=true;});else if(form.snap==null)form.snap=JSON.stringify(readForm());return;}
 if(cur.step===1){r.innerHTML=frame(a,1,'الخطوة 1 من 3',receiveHtml(a));return;}
 paintSupplies(r,a);psupLink();}
function receiveHtml(a){var g=group(a),w=word(a),ok=received(a),mark=(a.prep||[]).indexOf(RECEIVED)>=0;
 return '<section class="calm-card nd-pad"><h3>استلام المريض</h3><p class="nd-mut">'+(ok?'تم استلام المريض.':g==='later'?'لم يصل المريض بعد. يُسجَّل الوصول من الاستقبال أولًا.':'تأكد من هوية المريض ثم أكّد الاستلام.')+'</p><dl class="nd-kv">'+
  [['رقم الدور',a.ticket_no!=null?esc(a.ticket_no):''],['رقم الملف',a.file_no?'<bdi dir="ltr">'+esc(a.file_no)+'</bdi>':''],['الميعاد',esc(tm(a.starts_at))],['الخدمة',esc(a.service||'')],['الدكتور',esc(a.doctor||'')],['القسم',esc(secLabel(a.section))],['الحالة','<span class="calm-word '+w[1]+'">'+w[0]+'</span>'],['التحصيل',paidMark(a)],['مع التمريض العام',esc(a.taken_by||'')]].map(function(x){return x[1]?'<dt>'+x[0]+'</dt><dd>'+x[1]+'</dd>':'';}).join('')+'</dl></section>'+
  '<section class="calm-card">'+line2(at('open_file',a.id),'افتح الملف','يُسجَّل فتح كل ملف')+'</section>'+
  foot(ok?btn('step','متابعة إلى العلامات الحيوية','primary',null,' data-v="2"')+(mine(a)?btn('give','إرجاع إلى القائمة','outline',a.id):mark&&noHold?btn('unreceive','إلغاء الاستلام','outline',a.id):''):'<button type="button" class="calm-btn primary"'+at('receive',a.id)+(g==='later'?' disabled':'')+'>تأكيد استلام المريض</button>'+(mine(a)?btn('give','إرجاع إلى القائمة','outline',a.id):'')+'<p class="nd-mut">تفتح بعدها خطوة العلامات الحيوية تلقائيًا</p>');}
function setReceived(id,on){var a=appt(id);if(!a||busy)return;busy=true;lock(true);
 q('prep_set',{appointment_id:id,item:RECEIVED,done:on}).then(function(){a.prep=(a.prep||[]).filter(function(x){return x!==RECEIVED;});if(on)a.prep.push(RECEIVED);busy=false;if(on)openAt(id,2);else paint();},function(e){busy=false;lock(false);lost(e,'تعذر حفظ الاستلام');});}
/* step 3: waiting · the form · nothing asked for · done. The form is opened by a press only, with the patient held (enter / force / after this nurse's own save):
   a page left on the waiting note never takes a patient by itself when he goes in */
function supplyNow(a){var p=pending(a);return !!p.length&&(group(a)==='in'||p.some(byNurse));}
function supplyBtn(a){return foot(btn('force','تسجيل المستلزمات','primary')+btn('step','رجوع للعلامات','outline',null,' data-v="2"')+btn('list','رجوع للقائمة'));}
function paintSupplies(r,a){var g=group(a),l=ordersOf(a),pend=pending(a),own=pend.filter(byNurse),open=!l||g==='in'||cur.force,held=noHold||mine(a),P=window.SSMPDPerformerSupplies,key=a.id+(open?'|all':'|own');
 if(!P){r.innerHTML=frame(a,3,sub(a,3),note('no','bad','تعذر فتح هذه الخطوة','حدّث الصفحة ثم أعد المحاولة.',go('list','رجوع للقائمة')));return;}
 if(l&&!pend.length){r.innerHTML=l.length?doneHtml(a):frame(a,3,sub(a,3),note('','clock','لا توجد خدمات لقسمك','لا توجد خدمة مطلوبة من قسمك لهذا المريض حاليًا. تظهر الخدمة هنا إذا أضافها الاستقبال.',go('next','المريض التالي'))+foot(btn('step','رجوع للعلامات','outline',null,' data-v="2"')+btn('list','رجوع للقائمة')));return;}
 if(!open&&!own.length){r.innerHTML=frame(a,3,sub(a,3),note('','clock','المريض بانتظار الدكتور',(a.triage==='recorded'?'تم حفظ الفحص وهو ظاهر للدكتور. ':'لم يُسجَّل الفحص بعد. ')+'تُسجَّل المستلزمات مع تنفيذ الخدمة، ويبقى المريض في القائمة حتى تسجيلها.',go('next','المريض التالي'))+pend.map(function(o){return '<section class="calm-card nd-pad"><div class="nd-sel"><h3>تجهيز: '+esc(o.name)+'</h3>'+how('wait')+'</div>'+((o.bom||[]).length?o.bom.map(function(b){return '<div class="nd-ln"><span>'+esc(b.item)+'</span><b>'+esc(Number(b.quantity))+'</b></div>';}).join(''):'<p class="nd-mut">لا توجد مستلزمات محددة لهذه الخدمة.</p>')+'</section>';}).join('')+
  '<section class="calm-card">'+line2(at('force'),'هل تمت الخدمة؟','مثل خدمة ينفذها التمريض','تسجيل المستلزمات')+'</section>'+foot(btn('step','رجوع للعلامات','outline',null,' data-v="2"')+btn('list','رجوع للقائمة')));return;}
 var had=r.querySelector('[data-nd-sup]');if(had&&had.dataset.ndSup===key)return;
 if(!held){r.innerHTML=frame(a,3,sub(a,3),note(g==='in'?'wait':'','user',others(a)?'المريض مع '+esc(a.held.by)+' الآن':g==='in'?'المريض داخل الكشف <em>والمستلزمات لم تُسجَّل</em>':l?'خدمة ينفذها التمريض':'المستلزمات',others(a)?'يمكنك إرجاعه إلى القائمة أو نقله من «المزيد».':'اضغط «تسجيل المستلزمات» ليصبح المريض معك.')+(others(a)?foot(btn('list','رجوع للقائمة')):supplyBtn(a)));return;}
 r.innerHTML=frame(a,3,sub(a,3),(g==='in'?note('wait','user','المريض داخل الكشف <em>والمستلزمات لم تُسجَّل</em>',(a.triage==='recorded'?'':'لم يُسجَّل الفحص بعد. ')+'بعد انتهاء الخدمة سجّل ما تم صرفه. لا تُنهى الزيارة قبل تنفيذ الخدمة.',go('next','المريض التالي')):'')+'<div data-nd-sup="'+esc(key)+'"></div>'+(mine(a)?'<section class="calm-card">'+line2(at('give',a.id),'إرجاع إلى القائمة','يظهر لزملائك، وما سُجِّل يبقى')+'</section>':''));
 var el=r.querySelector('[data-nd-sup]'),id=a.id;
 P.mount(el,{workspace:ws(),step:{match:function(o){return mineOf(a,o)&&!did[o.id]&&(open||byNurse(o));},loaded:function(d){perf=d;perfAt=Date.now();},saved:function(x){if(x.deferred)did[x.id]=1;if(cur)(cur.saved=cur.saved||[]).push(x);},later:toList,how:function(){openHow('supplies');},
  none:function(){var x=appt(id);if(x&&mine(x))x.held=null;if(el.isConnected&&cur&&cur.id===id){root().innerHTML='';paint();up();}}}});}
function doneHtml(a){var ok=a.triage==='recorded',sv=cur.saved||[],n=next(true);
 return frame(a,0,'تمت الخطوات',note(ok?'ok':'wait','ok',ok?'تمت خطوات التمريض <em>'+esc(a.patient_name)+'</em>':'تم تسجيل المستلزمات <em>والفحص غير مسجل</em>',ok?'تم تنفيذ خدمات القسم، ويمكن للاستقبال استكمال الزيارة.':'لم تُسجَّل العلامات الحيوية لهذا المريض بعد.',ok?(n?go('next','المريض التالي'):''):go('step','تسجيل الفحص',null,' data-v="2"'))+
  '<section class="calm-card">'+line2(at('step',null,' data-v="1"'),'الاستلام',received(a)?'تم':'غير مؤكد','عرض')+line2(at('step',null,' data-v="2"'),'العلامات الحيوية',ok?'مسجلة وظاهرة للدكتور':'لم تُسجَّل بعد',ok?'تعديل':'تسجيل')+
  (sv.length?sv.map(function(x){return x.text;}):(ordersOf(a)||[]).map(function(o){return esc(o.name)+': تم التنفيذ';})).map(function(t){return '<div class="nd-go2 flat"><span><b>المستلزمات</b><small>'+t+'</small></span></div>';}).join('')+'</section>'+foot(btn('list','رجوع للقائمة')));}
function next(peek){var l=ranked(secRows(sel).filter(function(a){var s=stepOf(a);return !others(a)&&(!cur||a.id!==cur.id)&&(s===1||s===2||s===3&&group(a)==='in');})),a=l[0];if(peek)return a;if(!a){toast('لا يوجد مريض آخر في الانتظار');toList();return;}cur=null;form=null;enter(a.id,stepOf(a));}
function back(){var c=cur;if(!c||!c.trail.length){toList();return;}var n=c.trail.pop();syncText();if(n===2&&!form){openTriage(c.id,true);return;}c.step=n;root().innerHTML='';paint();up();if(n===3)step3Read();}
/* ---------------- triage form */
function val(v){return v==null?'':esc(v);}
function yesno(name,label,noteName,notePh){var v=form.t[name];return '<div class="nd-fld in"><span>'+label+'</span><div class="nd-seg" role="group" aria-label="'+label+'" data-nd-yn="'+name+'"><button type="button" data-nd="yn" data-name="'+name+'" data-v="1" aria-pressed="'+(v===true)+'">نعم</button><button type="button" data-nd="yn" data-name="'+name+'" data-v="0" aria-pressed="'+(v===false)+'">لا</button></div>'+(v===true?'<input class="calm-input" name="'+noteName+'" value="'+val(form.t[noteName])+'" placeholder="'+notePh+'" aria-label="'+notePh+'" maxlength="500">':'')+'</div>';}
/* the server writes «متعملش» on every vital nobody touched, so on a check with nothing in it that word is not her answer */
function blank(p){return !RANGES.some(function(r){return p[r[0]]!=null&&p[r[0]]!=='';})&&!['chronic_other','chronic_meds','surgery_note','allergies','chief_complaint','nursing_note'].some(function(k){return String(p[k]||'').trim();})&&!(p.chronic_diseases||[]).length&&p.on_chronic_meds==null&&p.recent_surgery==null;}
function unsaid(p){for(var i=0;i<VIT.length;i++){var v=VIT[i],bp=v[0]==='bp';if(p.vital_states[v[0]]==='measured'&&v[2].some(function(n){return p[n]==null;}))return (bp?'اكتب رقمين ضغط الدم، الانقباضي والانبساطي':'اكتب رقم '+v[1])+'، أو اختار «رفض» أو «متعملش».';}
 return blank(p)&&!Object.keys(p.vital_states).length?'لسه ما كتبتش أي قياس أو إجابة. اكتب القياسات، أو اختار «رفض» أو «متعملش».':'';}
function saveRecorded(){if(busy||!form)return;syncText();var m=unsaid(readForm());if(m)toast(m,'error');else saveTriage('recorded');}
function vsOf(k){var st=form.vs&&form.vs[k];if(form.blank==null)form.blank=blank(form.t);if(st==='not_done'&&form.blank&&!(form.said||{})[k])st='';if(st)return st;var f=VIT.filter(function(x){return x[0]===k;})[0][2];return f.some(function(n){return form.t[n]!=null&&String(form.t[n])!=='';})?'measured':'';}
function vin(name,label,ph,step,off){return '<input class="calm-input" type="number" inputmode="decimal" step="'+(step||'1')+'" name="'+name+'" value="'+(off?'':val(form.t[name]))+'" aria-label="'+label+'" placeholder="'+ph+'"'+(off?' disabled':'')+'>';}
function vitalRow(v){var k=v[0],st=vsOf(k),off=st==='refused'||st==='not_done',inp;
 if(k==='bp')inp='<div class="v">'+vin('bp_sys','ضغط الدم الانقباضي','انقباضي','1',off)+'<b>/</b>'+vin('bp_dia','ضغط الدم الانبساطي','انبساطي','1',off)+'</div>';
 else{var m={pulse:['النبض','نبضة/د','1'],temp:['الحرارة','°م','0.1'],spo2:['نسبة الأكسجين','٪','1'],weight:['الوزن','كجم','0.1'],sugar:['سكر الدم','mg/dL','1']}[k];inp='<div class="v">'+vin(v[2][0],m[0]+' ('+m[1]+')','',m[2],off)+'<span>'+m[1]+'</span></div>';}
 return '<div class="nd-vit" data-nd-vital="'+k+'" data-state="'+(st||'')+'"><b>'+v[1]+'</b><div class="nd-seg" role="group" aria-label="حالة '+v[1]+'">'+VS.map(function(x){return '<button type="button" data-nd="vs" data-k="'+k+'" data-v="'+x[0]+'"'+(x[0]==='measured'?'':' class="off"')+' aria-pressed="'+(st===x[0])+'">'+x[1]+'</button>';}).join('')+'</div>'+inp+'</div>';}
function kitBox(){var K=form.kit;if(!K||!K.kit||!K.kit.length)return '';var L=K.locations||[],done=(K.consumed||[]).map(function(c){return c.vital;});
 var from_=L.length>1?'<select class="calm-input" data-nd-kitloc aria-label="المخزن اللي هيتخصم منه">'+L.map(function(l){return '<option value="'+esc(l.id)+'"'+(l.id===form.kitLoc?' selected':'')+'>'+esc(l.name)+'</option>';}).join('')+'</select>':'<b>'+esc(L[0]?L[0].name:'مخزن القسم')+'</b>';
 var rows=VIT.map(function(v){var ls=K.kit.filter(function(x){return x.vital===v[0];});if(!ls.length)return '';var st=vsOf(v[0]),txt=v[1]+': '+ls.map(function(x){return x.item;}).join(' + '),n=ls.map(function(x){return String(Number(x.quantity));}).join(' + ');
  return '<div class="nd-ln" data-nd-kitrow="'+v[0]+'"><span>'+esc(txt)+'</span>'+(st==='measured'?done.indexOf(v[0])>=0?'<span class="nd-mut">تم الخصم</span>':'<b dir="ltr">'+esc(n)+'</b>':'<span class="nd-mut">'+(st==='refused'?'لا يُخصم: رفض':st==='not_done'?'لا يُخصم: لم يتم':'عند القياس')+'</span>')+'</div>';}).join('');
 return '<section class="calm-card nd-pad" data-nd-kit><div class="nd-sel"><h3>مستلزمات القياس</h3>'+how('kit')+'</div><div class="nd-sel"><span class="nd-mut">تُخصم من</span>'+from_+'</div>'+rows+'<p class="nd-mut">لا تُضاف إلى فاتورة المريض</p></section>';}
/* «التدخين» (request #54): read and saved through nursing_smoking (today's visits of her sections only); not for this account, or no function on the server → no card */
function smokingCard(){var S=window.SSMPDSmoking,sm=form.smoke;if(!S||!sm)return '';
 return '<div class="nd-fld in" data-nd-smoking><span>التدخين</span>'+btn(sm.error?'smoking_retry':'smoking',sm.error?'إعادة المحاولة':sm.entry?'تعديل':'تسجيل')+'<b>'+esc(sm.error||S.line(sm.entry,true)||'لم يُسأل المريض')+'</b></div>';}
function smokingRpc(id,value){return window.SSMPDDb.client.rpc('nursing_smoking',value?{p_appointment:id,p_value:value}:{p_appointment:id}).then(function(r){if(r.error)throw r.error;return r.data||{};});}
function loadSmoking(f){if(!window.SSMPDSmoking)return;Promise.resolve().then(function(){return smokingRpc(f.a.id);}).then(function(r){f.smoke={entry:r.smoking||null};}).catch(function(e){f.smoke=e&&(e.code==='PGRST202'||e.code==='42883'||e.code==='42501')?null:{error:'تعذر تحميل التدخين: '+((e&&e.message)||'أعد المحاولة')};}).then(function(){if(form===f&&view==='steps'&&f.smoke){syncText();paint();}});}
function openSmoking(){var f=form;window.SSMPDSmoking.open({name:f.a.patient_name,entry:f.smoke&&f.smoke.entry,save:function(x){return smokingRpc(f.a.id,x);},saved:function(r){f.smoke={entry:r.smoking||null};toast('اتسجل التدخين');if(form===f&&view==='steps'){syncText();paint();}}});}
function prepHtml(a,t){var it=prepItems(a),d=a.prep||[];return '<h3>'+t+' <span class="calm-u" data-nd-prepn>'+prepDone(a)+' من '+it.length+'</span></h3>'+it.map(function(i){return '<label class="nd-ck"><input type="checkbox"'+at('prep',a.id,' data-item="'+esc(i)+'"')+(d.indexOf(i)>=0?' checked':'')+'>'+esc(i)+'</label>';}).join('');}
function area(name,label){return '<label class="nd-fld"><span>'+label+'</span><textarea class="nd-txt" name="'+name+'" maxlength="800">'+val(form.t[name])+'</textarea></label>';}
function triageHtml(){var a=appt(form.a.id)||form.a,t=form.t,dis=t.chronic_diseases||[],other=form.otherOn||!!t.chronic_other;
 return '<section class="calm-card nd-pad" data-nd-prep>'+prepHtml(a,'التجهيز')+'</section>'+
 '<form data-nd-form novalidate class="nd-form"><section class="calm-card nd-pad" data-nd-vitals><h3>العلامات الحيوية</h3>'+(form.note?'<p class="nd-err" role="alert" data-nd-newer>'+esc(form.note)+'</p>':'')+VIT.map(vitalRow).join('')+'</section>'+kitBox()+
 '<section class="calm-card nd-pad"><h3>أسئلة المريض</h3><div class="nd-fld"><span>أمراض مزمنة</span><div class="nd-chs">'+CHRONIC.map(function(c){return '<button type="button" data-nd="chronic" data-name="'+c+'" aria-pressed="'+(dis.indexOf(c)>=0)+'">'+c+'</button>';}).join('')+'<button type="button" data-nd="other" aria-pressed="'+other+'">أخرى</button></div>'+
 (other?'<input class="calm-input" name="chronic_other" maxlength="300" value="'+val(t.chronic_other)+'" placeholder="اكتب المرض" aria-label="لو أخرى، اكتب هنا">':'')+'</div>'+
 '<label class="nd-fld"><span>حساسية</span><input class="calm-input" name="allergies" maxlength="300" value="'+val(t.allergies)+'"></label>'+
 yesno('on_chronic_meds','بياخد أدوية بصفة مستمرة؟','chronic_meds','اكتب الأدوية')+yesno('recent_surgery','عمل عمليات مؤخرًا؟','surgery_note','اكتب العملية')+smokingCard()+
 area('chief_complaint','الشكوى الرئيسية')+area('nursing_note','ملاحظات التمريض')+'</section>'+
 (form.ro?foot('<p class="nd-mut">المريض مع '+esc(form.ro)+' الآن، والعرض للقراءة فقط.</p>'+(others(a)?btn('held','إرجاع أو نقل','outline',a.id):'')):foot(btn('save_rec','حفظ وإبلاغ الدكتور','primary')+btn('save_draft','حفظ مسودة')+(mine(a)?btn('give','إرجاع إلى القائمة','outline',a.id):'')+'<p class="nd-mut">يظهر للدكتور قبل دخول المريض</p>'))+'</form>';}
/* two nurses on one check (mig 20261231950000): the server keeps what was recorded after this form was opened and lists it; two different readings are not
   saved: it answers with the current check holding what she typed, and the form goes on from there. Both are said in the window of this screen: a toast is gone in 4 seconds */
var KEPT={bp:'الضغط',pulse:'النبض',temp:'الحرارة',spo2:'الأكسجين',weight:'الوزن',sugar:'السكر',allergies:'الحساسية',chronic_diseases:'الأمراض المزمنة',chronic_other:'أمراض أخرى',on_chronic_meds:'الأدوية المستمرة',recent_surgery:'العمليات',chronic_meds:'الأدوية المستمرة',surgery_note:'العمليات',chief_complaint:'الشكوى',nursing_note:'ملاحظات التمريض'};
function keptList(res){var v=(res&&res.kept_values)||{},l=[];((res&&res.kept)||[]).forEach(function(k){var n=KEPT[k];if(!n)return;if(v[k])n+=': '+v[k];if(l.indexOf(n)<0)l.push(n);});return l;}
function say(title,text,list,go){win(title,'<div class="calm-dlg-b"><p>'+esc(text)+'</p>'+(list.length?'<ul>'+list.map(function(x){return '<li>'+esc(x)+'</li>';}).join('')+'</ul>':'')+'</div>',btn('close',go,'primary'));}
function takeNewer(res){var t=JSON.parse(JSON.stringify(res.triage||{}));form.t=t;form.rev=Number(res.revision)||0;form.vs=t.vital_states||{};form.otherOn=!!t.chronic_other;form.note=res.message;paint();up();say('لم يُحفظ الفحص',res.message,[],'راجع الفحص');}
function readForm(){var f=root().querySelector('[data-nd-form]'),e=f.elements,t=form.t,out={appointment_id:form.a.id,base_revision:form.rev,form_key:form.key};
 function n(k){var v=e[k]?String(e[k].value).trim():'';return v===''?null:Number(v);}
 function s(k){var v=e[k]?String(e[k].value).trim():'';return v===''?null:v;}
 RANGES.forEach(function(r){out[r[0]]=n(r[0]);});
 out.chronic_diseases=(t.chronic_diseases||[]).filter(function(c){return CHRONIC.indexOf(c)>=0;});
 out.chronic_other=form.otherOn||t.chronic_other?s('chronic_other'):null;if(!form.otherOn)out.chronic_other=null;
 out.on_chronic_meds=t.on_chronic_meds==null?null:t.on_chronic_meds;out.chronic_meds=out.on_chronic_meds?s('chronic_meds'):null;
 out.recent_surgery=t.recent_surgery==null?null:t.recent_surgery;out.surgery_note=out.recent_surgery?s('surgery_note'):null;
 out.allergies=s('allergies');out.chief_complaint=s('chief_complaint');out.nursing_note=s('nursing_note');
 var said=form.said||{};out.vital_states={};   // «متعملش» is sent only when she pressed it now: a vital nobody touched is not an answer
 VIT.forEach(function(v){var st=form.vs&&form.vs[v[0]];if(!st)st=v[2].some(function(n){return out[n]!=null;})?'measured':'not_done';if(st!=='not_done'||said[v[0]])out.vital_states[v[0]]=st;if(st!=='measured')v[2].forEach(function(n){out[n]=null;});});
 if(form.kit&&form.kit.locations&&form.kit.locations.length)out.kit_location_id=form.kitLoc||form.kit.locations[0].id;return out;}
function syncText(){var f=root()&&root().querySelector('[data-nd-form]');if(!f||!form)return;var e=f.elements,t=form.t;['chronic_other','chronic_meds','surgery_note','allergies','chief_complaint','nursing_note','bp_sys','bp_dia','pulse','temp_c','spo2','weight_kg','sugar_mgdl'].forEach(function(k){if(e[k])t[k]=e[k].value;});}
function validate(p){for(var i=0;i<RANGES.length;i++){var r=RANGES[i],v=p[r[0]];if(v!=null&&(isNaN(v)||v<r[2]||v>r[3])){toast(r[1]+' لازم يكون بين '+r[2]+' و'+r[3],'error');return false;}}return true;}
function saveTriage(status,then){if(busy||!form)return;syncText();var p=readForm();if(!validate(p))return;p.status=status;busy=true;lock(true);
 q('triage_save',p).then(function(res){if(res&&res.ok===false){busy=false;if(form)takeNewer(res);return;}var kp=keptList(res),wv=res&&res.vitals&&res.vitals.warnings||[];if(!kp.length)toast(status==='draft'?'اتحفظت المسودة':'اتحفظ الفحص واتبلّغ الدكتور');if(wv.length)toast('الفحص اتحفظ، بس مستلزمات الفيتلة متخصمتش: '+wv.map(function(x){return x.message;}).join(' — '),'warning');var id=form.a.id,a=appt(id);if(a){a.triage=(res&&res.status)||status;if(status==='recorded')a.held=null;}form=null;busy=false;if(kp.length)say('تم حفظ الفحص','سُجّلت بيانات لهذا المريض بعد فتحك للنموذج، وبقيت مع ما كتبته. افتح الفحص وراجعها:',kp,'حسنًا');if(then){toList();giveNow(id);return;}if(status==='draft'||!cur){toList();return refresh(true);}if(!a||group(a)==='later'||group(a)==='done'){toList();return refresh(true);}cur.trail=[];cur.step=3;var c0=cur,on=function(){if(cur!==c0)return;root().innerHTML='';paint();up();step3Read();return refresh(true);};if(noHold||!supplyNow(a))return on();grab(id,'supplies',on);}).catch(function(e){busy=false;lock(false);toast((e&&e.message)||'تعذر حفظ الفحص','error');});}
function lock(on){var r=root();if(r)r.querySelectorAll('button').forEach(function(b){b.disabled=on;});}
function openTriage(id,isBack){var a=appt(id);if(!a||busy)return;closeWin();if(form&&form.a.id===id&&cur&&cur.id===id){if(view==='steps'&&!isBack)cur.trail.push(cur.step);cur.step=2;view='steps';paint();up();return;}grab(id,'check',function(h){busy=true;lock(true);q('triage_get',{appointment_id:id}).then(function(r){var t=(r&&r.triage)||{};t=JSON.parse(JSON.stringify(t));if(t.chronic_diseases&&t.chronic_diseases.length===undefined)t.chronic_diseases=[];form={a:a,t:t,ro:h.by||'',rev:Number(t.revision)||0,key:Date.now().toString(36)+Math.random().toString(36).slice(2),otherOn:!!t.chronic_other,vs:JSON.parse(JSON.stringify(t.vital_states||{})),kit:(r&&r.vitals_kit)||null};form.kitLoc=form.kit&&form.kit.locations&&form.kit.locations[0]?form.kit.locations[0].id:null;if(!cur||cur.id!==id)cur={id:id,trail:[]};else if(view==='steps'&&!isBack)cur.trail.push(cur.step);cur.a=a;cur.step=2;view='steps';busy=false;lock(false);paint();window.scrollTo&&window.scrollTo(0,0);loadSmoking(form);}).catch(function(e){busy=false;lock(false);toast((e&&e.message)||'تعذر فتح الفحص','error');});});}
/* ---------------- details window */
function openDetails(id,title){var a=appt(id);
 if(!a){var h0=win('تفاصيل الحجز','<div class="calm-dlg-b"><p>'+esc(title||'الحجز غير ظاهر في أقسامك اليوم')+'</p></div>');h0.dataset.ndModal=id;
  if(!noHold&&id&&SEC.some(function(x){return away(x[0]);}))q('hold_find',{appointment_id:id}).then(function(r){if(winEl===h0&&r&&r.found&&r.found.length)h0.querySelector('.calm-dlg-b').insertAdjacentHTML('beforeend','<p class="nd-mut" data-nd-away>المريض مع زميلك الآن.</p>');},function(){});return;}
 var h=win('تفاصيل الحجز','<div class="calm-dlg-b"><div><h4>'+esc(a.patient_name)+' <span class="calm-word '+word(a)[1]+'">'+word(a)[0]+'</span></h4><p class="nd-mut">'+dot([tm(a.starts_at),esc(a.service||''),esc(a.doctor||''),esc(secLabel(a.section)),a.file_no?'ملف <bdi dir="ltr">'+esc(a.file_no)+'</bdi>':''])+(a.taken_by?'<br>مع التمريض العام · '+esc(a.taken_by):'')+'</p></div><div class="nd-prep">'+prepHtml(a,'قائمة التجهيز')+'<p class="nd-err" role="alert" data-nd-err></p></div></div>',
  btn('open_file','افتح الملف','outline',a.id)+btn('triage','الفحص قبل الكشف','outline',a.id)+btn('more','المزيد','quiet',a.id));h.dataset.ndModal=id;modalId=id;}
function togglePrep(box){var a=appt(box.dataset.id);if(!a)return;var item=box.dataset.item,on=box.checked,p=box.closest('.nd-prep,[data-nd-prep]'),err=p&&p.querySelector('[data-nd-err]');box.disabled=true;if(err)err.textContent='';
 q('prep_set',{appointment_id:a.id,item:item,done:on}).then(function(){a.prep=(a.prep||[]).filter(function(x){return x!==item;});if(on)a.prep.push(item);var n=p&&p.querySelector('[data-nd-prepn]');if(n)n.textContent=prepDone(a)+' من '+prepItems(a).length;paintIfIdle();},function(e){var m=(e&&e.message)||'تعذر حفظ التجهيز';box.checked=!on;if(err)err.textContent=m;else toast(m,'error');}).then(function(){box.disabled=false;});}
/* ---------------- open patient file */
function goPatient(pid){var nav=document.querySelector('[data-goto="patients"]');if(nav)nav.click();var R=window.SSMPDRenderPatients;if(R&&R.openPatientById)setTimeout(function(){R.openPatientById(pid);},nav?60:0);}
function openFile(id){var a=appt(id);if(!a||!a.archive_patient_id){toast('الملف مش مربوط بالأرشيف','error');return;}if(busy)return;busy=true;
 q('open_file',{patient_id:a.archive_patient_id,appointment_id:a.id}).then(function(){window.__SWNWNursingOpenLogged=String(a.archive_patient_id);closeWin();goPatient(a.archive_patient_id);}).catch(function(e){toast((e&&e.message)||'تعذر فتح الملف','error');}).then(function(){busy=false;});}
/* ---------------- notifications */
function openNote(b){var id=b.dataset.id,aid=b.dataset.appt,dr=b.dataset.kind==='draft_returned'&&appt(aid);q('notifications_read',{ids:[id]}).catch(function(){}).then(function(){if(notes){(notes.items||[]).forEach(function(n){if(n.id===id&&!n.read){n.read=true;notes.unread=Math.max(0,(notes.unread||1)-1);}});}paint();});
 if(dr&&(dr.section==='dental'||dr.section==='physio')){openDraftFor(dr);return;}
 var title=((notes&&notes.items)||[]).filter(function(n){return n.id===id;})[0];openDetails(aid,title&&title.title);}
/* ---------------- settings */
function saveOverride(sel){if(busy)return;busy=true;sel.disabled=true;
 q('settings_save',{admin_id:sel.dataset.ndOv,section_override:sel.value||null}).then(function(){toast('اتحفظ');busy=false;return Promise.all([loadSettings(),load(),loadStaff()]);}).catch(function(e){busy=false;sel.disabled=false;toast((e&&e.message)||'تعذر الحفظ','error');});}
function loadSettings(){return q('settings_get').then(function(r){settings=r&&r.nurses?r:null;if(!settings)return;return q('unlinked_doctors').then(function(u){unlinked=(u&&u.doctors)||[];}).catch(function(){unlinked=null;}).then(function(){paintIfIdle();});}).catch(function(){settings=null;});}
/* ---------------- loading */
/* the refresh never touches what somebody is typing or a step that is open; a waiting step 3 moves on when the patient goes in */
function paintIfIdle(){var r=root();if(!r)return;if(view==='steps'&&cur&&cur.step===3){if(!r.querySelector('[data-nd-sup]'))paint();return;}if(view&&view!=='notes'&&view!=='staff')return;var a=document.activeElement;if(a&&r.contains(a)&&a.matches&&a.matches('select,input'))return;paint();}
function load(){return q('day',{}).then(function(d){data=d;failed='';if(q0&&!view)askFound(true);paintIfIdle();});}
/* which services are still to be recorded: once when the screen opens, when step 3 opens, and after each save (the form reads it itself); never on a timer */
function loadPerf(force){if(!window.SSMPDPerformerSupplies||perfOff||(!force&&perfAt))return Promise.resolve();perfAt=Date.now();return window.SSMPDDb.client.rpc('clinic_reception_performer',{p_workspace:ws(),p_action:'today',p_payload:{}}).then(function(r){if(r.error)throw r.error;perf=r.data||null;paintIfIdle();}).catch(function(e){if(e&&e.code==='42501')perfOff=true;perf=null;});}
function loadStaff(){return q('staff_today',{}).then(function(r){staff=r&&r.nurses?r:null;paintIfIdle();}).catch(function(){staff=null;});}
function loadNotes(){askPsup();return q('notifications',{}).then(function(n){notes=n;paintIfIdle();});}
function refresh(force){if(!ctx||!ws()||trial()||!root()||(document.hidden&&!force))return Promise.resolve();if(loading)return Promise.resolve();loading=true;
 return Promise.all([load(),loadNotes().catch(function(){}),loadStaff(),loadPerf()]).then(function(){if(force){syncText();paint();}}).catch(function(e){if(!data){failed=/[\u0600-\u06FF]/.test((e&&e.message)||'')?e.message:'انقطع الاتصال أو لم يستجب الخادم.';paint();}if(force||!data)toast((e&&e.message)||'تعذر تحميل تشغيل اليوم','error');}).then(function(){loading=false;});}
function onClick(e){var b=e.target.closest('[data-nd]');if(b)act(b);}
function act(b){if(busy&&!/^(tab|chronic|other|yn|vs)$/.test(b.dataset.nd))return;var k=b.dataset.nd,id=b.dataset.id,v=Number(b.dataset.v);
 if(k==='open'){var a0=appt(id);if(a0){cur=null;form=null;enter(id,stepOf(a0)===4?3:stepOf(a0)||1);}}
 else if(k==='step'){if(v===2)openTriage(cur.id);else if(v!==cur.step||!root().querySelector('.nd-stp .on'))openAt(cur.id,v);}
 else if(k==='only'){only=only===v?0:v;paint();}
 else if(k==='more')openMore(appt(id));
 else if(k==='secs')openSecs();
 else if(k==='tab'){sel=b.dataset.sec;only=0;q0='';found=null;paint();}
 else if(k==='done'){doneOpen=!doneOpen;paint();}
 else if(k==='how')openHow(b.dataset.v);
 else if(k==='receive')setReceived(id,true);
 else if(k==='unreceive')setReceived(id,false);
 else if(k==='force'){var c0=cur;grab(cur.id,'supplies',function(h){if(cur!==c0)return;if(h.by){seeHeld(c0.id);return;}cur.force=true;paint();up();});}
 else if(k==='give')giveBack(id);
 else if(k==='give_now')giveNow(id);
 else if(k==='give_draft')saveTriage('draft',true);
 else if(k==='held')openHeld(appt(id));
 else if(k==='move')moveTo(id,b.dataset.to);
 else if(k==='next')next();
 else if(k==='back')back();
 else if(k==='list'){toList();refresh(true);}
 else if(k==='home')toList();
 else if(k==='leave')leave();
 else if(k==='retry'){failed='';paint();refresh(true);}
 else if(k==='notes'||k==='staff'){view=k;paint();up();}
 else if(k==='tools'){view='stores';paint();up();}
 else if(k==='psup'){view='psup';paint();up();}
 else if(k==='parked'){from=view;view='parked';paint();up();}
 else if(k==='open_file')openFile(id);
 else if(k==='triage')openTriage(id);
 else if(k==='vs'&&form&&!(form.said||{})[b.dataset.k]){(form.said=form.said||{})[b.dataset.k]=1;act(b);}   // pressed by her now: an answer, then as below
 else if(k==='details')openDetails(id);
 else if(k==='prep')togglePrep(b);
 else if(k==='extra')window.SSMPDPatientActionsNursing.supplies(appt(id));
 else if(k==='device')window.SSMPDPatientActionsNursing.device(id,true);
 else if(k==='draft')openDraftFor(appt(id));
 else if(k==='quick')openQuick(b);
 else if(k==='note')openNote(b);
 else if(k==='smoking')openSmoking();
 else if(k==='smoking_retry')loadSmoking(form);
 else if(k==='save_draft')saveTriage('draft');
 else if(k==='save_rec')saveRecorded();
 else if(k==='chronic'){syncText();var d=form.t.chronic_diseases=form.t.chronic_diseases||[],i=d.indexOf(b.dataset.name);if(i>=0)d.splice(i,1);else d.push(b.dataset.name);paint();}
 else if(k==='other'){syncText();form.otherOn=!form.otherOn;paint();}
 else if(k==='yn'){syncText();form.t[b.dataset.name]=b.dataset.v==='1';paint();}
 else if(k==='vs'){syncText();form.vs=form.vs||{};form.vs[b.dataset.k]=b.dataset.v;if(b.dataset.v!=='measured')VIT.filter(function(x){return x[0]===b.dataset.k;})[0][2].forEach(function(n){form.t[n]='';});paint();}
 else if(k==='performer'||k==='kit'||k==='openpack'||k==='myuse'||k==='nurwaste'){from=view;view=k;form=null;paint();}
 else if(k==='nh'&&STORES[b.dataset.act]){from=view;view=b.dataset.act;form=null;paint();}
 else if(k==='nh'&&b.dataset.act==='vitals'){var w=ranked(secRows(sel).filter(function(a){return group(a)==='now';}));w=w.filter(function(a){return a.triage!=='recorded';})[0]||w[0];if(w)openTriage(w.id);else toast('لا يوجد مريض في الانتظار حاليًا','error');}
 else if(k==='nh'&&window.SSMPDNursingHome)window.SSMPDNursingHome.act(b.dataset.act,root());}
/* back from the list: the sections of «خدمات العيادات الخارجية» when this account has them, else the home page */
function leave(){var b=document.querySelector('.fc-section-head [data-rx-action="back"]');if(b)b.click();else if(window.SSMPDGotoTab)window.SSMPDGotoTab('home');}
function mount(){var r=root();if(!r||trial())return;css();if(!r.__ndWired){r.__ndWired=true;r.addEventListener('click',onClick);r.addEventListener('change',function(e){var t=e.target;if(t&&t.matches&&t.matches('select[data-nd-ov]'))saveOverride(t);if(t&&t.matches&&t.matches('select[data-nd-kitloc]')&&form)form.kitLoc=t.value;});
  r.addEventListener('input',function(e){var t=e.target;if(!t.matches('[data-nd-q]'))return;q0=t.value;var p=t.selectionStart;askFound();paint();var n=r.querySelector('[data-nd-q]');if(n){n.focus();try{n.setSelectionRange(p,p);}catch(_){}}});r.addEventListener('submit',function(e){e.preventDefault();});}
 if(!r.firstChild)paint();
 if(!settingsTried){settingsTried=true;loadSettings();}
 refresh(true);if(!timer)timer=setInterval(function(){if(!root()){clearInterval(timer);timer=null;return;}refresh(false);},15000);}
function isNurseUser(){var R=window.SSMPDRoles,A=window.SSMPDAuth;if(!R||!A||!A.currentAdmin||!R.hasAnyRole)return false;return R.hasAnyRole(A.currentAdmin,['nursing','head_nursing','doctor_assistant','super_admin','general_manager']);}
function install(){var base=window.SSMPDReceptionModules;if(!base){setTimeout(install,120);return;}if(base.__swnwNursingWrapped)return;
 var wrapped={};Object.keys(base).forEach(function(k){wrapped[k]=base[k];});
 wrapped.sections=function(c){var rows=base.sections?base.sections(c):[];var t=c&&c.data&&c.data.workspace&&c.data.workspace.mode==='trial';if(!t&&isNurseUser()&&!rows.some(function(x){return x[0]==='nursing';}))rows=rows.concat([['nursing','تشغيل اليوم — التمريض','مرضى قسمك لليوم، الفحص قبل الكشف، وتجهيز الحجز']]);return rows;};
 wrapped.panel=function(section,c){if(section==='nursing'){if(!ctx||ctx.workspace!==c.workspace){data=null;notes=null;perf=null;perfAt=0;view=null;form=null;cur=null;}ctx=c;if(trial())return '';setTimeout(mount,0);return '<div data-nd-root></div>';}return base.panel?base.panel(section,c):'';};
 wrapped.__swnwNursingWrapped=true;window.SSMPDReceptionModules=wrapped;}
install();
document.addEventListener('keydown',function(e){if(e.key==='Escape'&&winEl)closeWin();});
window.__SWNWNursingTest={refresh:refresh,setContext:function(c){ctx=c;}};
/* «زراير المريض» phase 4 (nursing, owner 2026-11-29): open this screen's own triage form for one appointment — same openTriage → triage_get / triage_save. */
window.SSMPDNursingDay={ready:function(){return !!(root()&&data);},has:function(id){return !!appt(id);},triage:function(id){var a=appt(id);if(!root()||!data||!a||busy)return false;if(a.section)sel=a.section;cur=null;form=null;openTriage(id);return true;},section:function(){return sel?secLabel(sel):'';}};
})();
