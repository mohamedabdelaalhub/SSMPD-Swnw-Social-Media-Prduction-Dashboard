/* «درجي» — reception daily drawer actions in one or two taps (owner «طبقه» 2026-11-26, mockup docs/ui-references/mockups/reception-drawer-actions.html).
   Shown to the reception role only (customer service has no drawer). Two places:
     * the reception home hero (role-landing.js «تشغيل اليوم») — a strip under today's numbers;
     * the top of «تشغيل اليوم» (today-operations.js) — a compact bar above the queue.
   No drawer balance anywhere (blind count). No new action: every button opens the EXISTING screen/form —
     direct calls where one is exported (SSMPDReception.openShiftOpen, SSMPDPeerHandover.openSend), otherwise it opens the
     existing tab/section and presses the same button there (data-fin-action="advance-receive" / "treasury-end",
     data-rse-spend, data-journey-action="quick_collect"). The only read is clinic_reception_shift_reminder (already called by
     reception-shift-reminder.js) to know whether the employee's own shift is open. */
(function(w,d){'use strict';
var CACHE_MS=30000,cache=null,flight=null;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function me(){return w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;}
function R(){return w.SSMPDRoles;}
function canTab(a,t){var r=R();return !!(r&&a&&r.canSeeTab&&r.canSeeTab(a,t));}
function isReception(a){var r=R();return !!(a&&r&&(r.hasAnyRole?r.hasAnyRole(a,['reception']):a.role==='reception'));}
function eligible(a){return isReception(a)&&canTab(a,'booking_cash');}
/* owner 2026-11-30 «ازاي سوبر ادمن ومالك ماليش صلاحية علي حاجة في الداشبورد»: the «⚡ إجراءات سريعة» sheet also serves the super admin
   and the general manager (server: clinic_reception.access gives both every capability on the live workspace, clinic_finance.booking_access
   / allowed() pass). The «درجي» strip and bar stay reception-only. A manager sees only what ends in a server success for HIM:
   always «مريض عايز يدفع» (bank / instapay / wallet need no drawer; cash or visa need his own open shift), «مريض جاي متابعة»,
   «في غلط في زيارة…», «مريض عايز فلوسه ترجع» (the advances list); the drawer rows (مصروف، مقدم، صرف، تسليم لزميل، اقفل ورديتي،
   تحصيلاتي) only while HE has his own open collection shift (clinic_finance_drawer_request 'status' → shift_id). «افتح ورديتي» is not
   offered to a manager: opening needs a collection register assigned to him (shift_assignment_guard). Proven per row by
   tests/quick-actions-super-admin-live-rollback.sql. */
function isManager(a){var r=R();return !!(a&&r&&(r.hasAnyRole?r.hasAnyRole(a,['super_admin','general_manager']):(a.role==='super_admin'||a.role==='general_manager')));}
function managerOnly(a){return isManager(a)&&!isReception(a)&&canTab(a,'booking_cash');}
function ecAllowed(){var E=w.SSMPDExpensesClaims;return !!(E&&E.allowed&&E.allowed()&&E.openCapture);}
/* «إضافة سحبة من رسالة» (help 424, owner 2026-12-01): the owner / super admin / financial manager get it here too; a financial manager
   who is not reception or a manager sees ONLY that row. */
function ecOnly(a){return !eligible(a)&&!managerOnly(a)&&ecAllowed();}
function sheetEligible(a){return eligible(a)||managerOnly(a)||ecOnly(a);}
var MGR_ALWAYS={offers:1,nyreport:1,collect:1,followup:1,custompkg:1,relief:1,opsok:1,swap:1,lateadd:1,fixvisit:1,refund:1,want:1,ecmsg:1},MGR_SHIFT={expense:1,advance:1,payout:1,peer:1,end:1,mydetail:1},mgr={at:0,shift:null,reg:null,flight:null};
/* owner 2026-11-30 (main custody PR): once a collection register is assigned to the manager (clinic_finance_main_custody 'status'
   → my_collection_register, a register of his with no open shift), «لسه ما فتحتش ورديتي» is offered too — opening is the existing path
   (clinic_finance_open_shift, proven for the super admin by tests/quick-actions-super-admin-live-rollback.sql step 7a). */
function managerShift(force){if(!force&&mgr.at>Date.now()-CACHE_MS)return Promise.resolve(mgr.shift);if(mgr.flight)return mgr.flight;
 var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.resolve(null);
 return mgr.flight=Promise.resolve(c.rpc('clinic_finance_drawer_request',{p_action:'status',p:{}})).then(function(r){return r&&!r.error&&r.data&&r.data.shift_id||null;}).catch(function(){return null;})
  .then(function(v){if(v)return {shift:v,reg:null};return Promise.resolve(c.rpc('clinic_finance_main_custody',{p_action:'status',p:{},p_token:null})).then(function(r){return {shift:null,reg:r&&!r.error&&r.data&&r.data.my_collection_register||null};}).catch(function(){return {shift:null,reg:null};});})
  .then(function(x){mgr={at:Date.now(),shift:x.shift,reg:x.reg,flight:null};return x.shift;});}
function managerCan(k,shift){return !!(MGR_ALWAYS[k]||(shift&&MGR_SHIFT[k])||(k==='open_shift'&&!shift&&mgr.reg));}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'info');}
function hhmm(v){var t=new Date(v);if(isNaN(t))return '';return new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'numeric',minute:'2-digit'}).format(t);}

/* ---------- own shift state (read-only, the same RPC the safe button uses) ---------- */
function shiftState(force){if(!force&&cache&&cache.at>Date.now()-CACHE_MS)return Promise.resolve(cache.v);if(flight)return flight;
 var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.resolve(null);
 return flight=Promise.resolve(c.rpc('clinic_reception_shift_reminder')).then(function(r){return !r||r.error?null:r.data||null;}).catch(function(){return null;}).then(function(v){cache={at:Date.now(),v:v};flight=null;return v;});}
function isOpen(s){return !!(s&&(s.state==='open'||s.state==='close_due'));}

/* ---------- «سلّمت الفلوس» (owner 2026-12-23, simple-shifts.js — lazy) ----------
   Only while the server switch is ON. OFF, an error or a server without the function → null, and everything below stays as it was. */
var ss={at:0,v:null,flight:null};
/* back to OFF with money still on its way: only what is left to finish shows, never «سلّمت الفلوس» for the open shift */
function live(v){if(v.enabled===true)return v;return (v.uncounted||[]).length||(v.on_way||[]).length||(v.mine||[]).some(function(h){return h.status==='waiting';})?Object.assign({},v,{shift:null}):null;}
function simple(force){if(!force&&Date.now()<ss.at)return Promise.resolve(ss.v);if(ss.flight)return ss.flight;var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.resolve(null);
 return ss.flight=new Promise(function(ok){ok(c.rpc('clinic_finance_hand_in',{p_action:'state',p:{},p_token:null}));}).then(function(r){return r&&!r.error&&r.data?live(r.data):null;},function(){return null;})
  .then(function(v){ss={at:Date.now()+(v?CACHE_MS:300000),v:v,flight:null};return v;});}
function ssLoad(){if(w.SSMPDSimpleShifts)return Promise.resolve(w.SSMPDSimpleShifts);if(!w.SSMPDLazy)return Promise.reject(new Error('الشاشة ما اتحمّلتش. جرّب تاني.'));
 w.SSMPDLazy.css('assets/css/simple-shifts.css?v=h-da84e7695ed2').catch(function(){});return w.SSMPDLazy.script(['assets/js/reception/reception-simple-shifts.js?v=h-d5064334068d']).then(function(){return w.SSMPDSimpleShifts;});}
function redraw(){cache=null;ss.at=0;if(w.SSMPDShiftReplies)w.SSMPDShiftReplies.reset();if(w.SSMPDShiftReminder&&w.SSMPDShiftReminder.refresh)w.SSMPDShiftReminder.refresh();
 [['[data-rd-home-slot]',mountHome],['[data-rd-bar-slot]',mountBar]].forEach(function(x){var h=d.querySelector(x[0]);if(h)x[1](h);});}
function ssCard(host){return simple().then(function(v){if(!v||!(v.shift||(v.on_way||[]).length||(v.uncounted||[]).length||(v.advance&&Number(v.advance.carried)>0)||(v.mine||[]).some(function(h){return h.status==='waiting';})))return;return ssLoad().then(function(S){var box=host.isConnected&&host.querySelector('[data-rd-home]');if(!box)return;
  S.card(box,v,function(){run('end');},redraw);var st=box.querySelector('.rd-st:not([data-rd-transit])');if(v.shift&&st&&!st.querySelector('.rd-due'))st.hidden=true;});}).catch(function(){});}

/* «مرضى محتاجين رد» (owner 2026-12-24, reception-shift-replies.js — lazy, only while my shift is open): after the «ورديتك» card, so it can sit
   above «سلّمت الفلوس». Any failure → no card; the hand-over never waits for it. */
function replies(host,s){if(!isOpen(s)||!w.SSMPDLazy)return;(w.SSMPDShiftReplies?Promise.resolve():w.SSMPDLazy.script(['assets/js/reception/reception-shift-replies.js?v=h-380ed2d184da'])).then(function(){if(w.SSMPDShiftReplies)return w.SSMPDShiftReplies.mount(host);}).catch(function(){});}

/* ---------- navigation helpers ---------- */
function gotoTab(t){if(w.SSMPDGotoTab)w.SSMPDGotoTab(t);else{var n=d.querySelector('[data-goto="'+t+'"]');if(n)n.click();}}
function visible(el){return !!(el&&el.isConnected&&!el.disabled&&(el.offsetParent!==null||el.getClientRects().length));}
/* wait for the existing button to appear on the opened screen, then press it */
function pressWhenReady(sel,label,ms,anyVis){var end=Date.now()+(ms||9000);return new Promise(function(ok){(function tick(){var el=[].slice.call(d.querySelectorAll(sel)).filter(function(x){return anyVis?x.isConnected&&!x.disabled:visible(x);})[0];
 if(el){el.click();ok(true);return;}if(Date.now()>end){toast('الشاشة اتفتحت — دوس «'+label+'» من هناك.');ok(false);return;}setTimeout(tick,150);})();});}
function openReception(section){var a=me();if(!canTab(a,'reception_services'))return Promise.resolve(false);
 return Promise.resolve(w.SSMPDReception&&w.SSMPDReception.openSection?w.SSMPDReception.openSection(section):gotoTab('reception_services')).catch(function(){gotoTab('reception_services');});}

var ACT={
 open_shift:function(){var api=w.SSMPDReception&&w.SSMPDReception.openShiftOpen;if(api)return Promise.resolve(api(true)).catch(function(e){toast(e&&e.message||'تعذر فتح شاشة الوردية','error');});gotoTab('booking_cash');return pressWhenReady('[data-fin-action="booking-open"]','فتح وردية استقبال');},
 collect:function(){var here=d.querySelector('[data-journey-action="quick_collect"]');if(here){here.click();return Promise.resolve(true);}
  return openReception('journey').then(function(){return pressWhenReady('[data-journey-action="quick_collect"]','تحصيل سريع',9000,true);});},
 expense:function(){var api=w.SSMPDShiftExpenses&&w.SSMPDShiftExpenses.openSpend;if(api)return Promise.resolve(api());
  var here=[].slice.call(d.querySelectorAll('[data-rse-spend]')).filter(visible)[0];if(here){here.click();return Promise.resolve(true);}
  return openReception('appointments').then(function(){return pressWhenReady('[data-rse-spend]','صرف من مصروفات الوردية');});},
 payout:function(){var api=payoutApi();if(api)return Promise.resolve(api());return Promise.resolve(false);},
 fixvisit:function(){var api=fixVisitApi();if(api)return Promise.resolve(api());return Promise.resolve(false);},
 /* «متابعة» (owner 2026-11-28, reception-follow-up.js): follow-up on a visit / package, included or with the fee */
 followup:function(){var F=w.SSMPDFollowUp;if(F&&F.open)return Promise.resolve(F.open());return Promise.resolve(false);},
 custompkg:function(){var K=w.SSMPDCustomPackage;if(K&&K.open)return Promise.resolve(K.open());return Promise.resolve(false);},
 /* «خصم استثنائي / تنازل الطبيب» (owner 2026-12-14, reception-line-relief.js) */
 relief:function(){var K=w.SSMPDLineRelief;if(K&&K.open)return Promise.resolve(K.open());return Promise.resolve(false);},
 /* «تقرير خصم رأس السنة» (owner 2026-12-19, reception-new-year-report.js — lazy): super admin / GM / FM only */
 nyreport:function(){var go=function(){var K=w.SSMPDNewYearReport;return K&&K.open?Promise.resolve(K.open()):Promise.resolve(false);};if(w.SSMPDNewYearReport||!w.SSMPDLazy)return go();
  return w.SSMPDLazy.script(['assets/js/reception/reception-new-year-report.js?v=h-7c1e16a6a425']).then(go,function(){toast('تعذر فتح التقرير — حدّث الصفحة.','error');return false;});},
 /* «العروض» (owner 2026-12-20, reception-offers.js — lazy): everyone reads; super admin / GM / FM add and end (server-checked) */
 offers:function(){var go=function(){var K=w.SSMPDReceptionOffers,R=w.SSMPDReception;return K&&K.openPage?Promise.resolve(K.openPage({workspace:R&&R.ctx&&R.ctx.workspace})):Promise.resolve(false);};if(w.SSMPDReceptionOffers||!w.SSMPDLazy)return go();
  w.SSMPDLazy.css('assets/css/reception-offers.css?v=h-90a5090b7cf5');return w.SSMPDLazy.script(['assets/js/reception/reception-offers.js?v=h-83373e9856b5']).then(go,function(){toast('تعذر فتح العروض — حدّث الصفحة.','error');return false;});},
 opsok:function(){var K=w.SSMPDOpsApproval;if(K&&K.open)return Promise.resolve(K.open());return Promise.resolve(false);},
 swap:function(){var K=w.SSMPDServiceSwap;if(K&&K.open)return Promise.resolve(K.open());return Promise.resolve(false);},
 lateadd:function(){var K=w.SSMPDLateAdd;if(K&&K.open)return Promise.resolve(K.open());return Promise.resolve(false);},
 advance:function(){gotoTab('booking_cash');return pressWhenReady('[data-fin-action="advance-receive"]','مقدم حجز جديد');},
 refund:function(){gotoTab('booking_cash');return pressWhenReady('[data-bcv-advances]','مقدمات الحجز',6000).then(function(){var s=d.querySelector('[data-bcv-advances]');if(s&&s.scrollIntoView)s.scrollIntoView({block:'start',behavior:'smooth'});});},
 peer:function(){var P=w.SSMPDPeerHandover;if(P&&P.openSend)return Promise.resolve(P.openSend());gotoTab('booking_cash');return pressWhenReady('[data-ft-peer]','سلّم كاش لزميل');},
 end:function(){var go=function(){gotoTab('booking_cash');return pressWhenReady('[data-fin-action="treasury-end"]','اقفل ورديتي وسلّم');};/* owner 2026-12-18: open visits with a waiting service are listed first — a warning, «متابعة إغلاق الوردية» goes on */return ovLoad().then(function(OV){return OV?OV.beforeEnd(go):go();});},
 want:function(){wantSheet();return Promise.resolve(true);},
 /* owner 2026-11-27 «فين الشاشة اللي بيشوف منها موظف الريسبشن التحصيل بتاعه بالتفصيل … ومفيش عنده اوبشن يشوف الحسابات»:
    the approved «حركات اليوم» for MY shift, in a sheet over the reception screen (no accounting tab needed) */
 mydetail:function(){return Promise.resolve(myDetailSheet());}
};
/* «اقفل ورديتي وسلّم»: «سلّمت الفلوس» while the switch is ON (open visits are still listed first), else ACT.end as it is */
function endShift(){return simple(true).then(function(v){if(!v||!v.shift)return ACT.end();
 var send=function(){return ssLoad().then(function(S){return S.openSend(v,redraw);}).catch(function(e){toast(e&&e.message||'الشاشة ما اتحمّلتش. جرّب تاني.','error');});};
 return ovLoad().then(function(OV){return OV?OV.beforeEnd(send):send();});});}
function nyReportAllowed(){var a=me(),r=R();return !!(a&&r&&(r.hasAnyRole?r.hasAnyRole(a,['super_admin','general_manager','financial_manager']):/^(super_admin|general_manager|financial_manager)$/.test(a.role)));}
function myDetailApi(){var M=w.SSMPDShiftMovements;return M&&typeof M.mount==='function'&&w.SSMPDDb&&w.SSMPDDb.client?M:null;}
function myDetailSheet(){var M=myDetailApi();if(!M){toast('الشاشة دي مش متاحة دلوقتي — حدّث الصفحة.','error');return false;}
 var old=d.querySelector('[data-rd-mine]');if(old)old.remove();
 var m=d.createElement('div');m.className='rd-sheet rd-mine';m.setAttribute('data-rd-mine','');m.setAttribute('role','dialog');m.setAttribute('aria-modal','true');m.setAttribute('aria-label','تحصيلاتي بالتفصيل');
 m.innerHTML='<div class="rd-sheet-box rd-mine-box"><div class="rd-sheet-h"><b>تحصيلاتي بالتفصيل</b><small>ورديتك انت بس</small><button type="button" class="btn" data-rd-close aria-label="إغلاق">✕</button></div><div data-rd-mine-host></div></div>';
 d.body.appendChild(m);var close=function(){m.remove();};
 m.querySelector('[data-rd-close]').onclick=close;m.addEventListener('keydown',function(e){if(e.key==='Escape'&&!m.querySelector('[data-dm-ov]:not([hidden])')){close();}});
 try{M.mount(m.querySelector('[data-rd-mine-host]'),{});}catch(e){close();toast((e&&e.message)||'تعذر فتح تحصيلاتي','error');return false;}
 var x=m.querySelector('[data-rd-close]');if(x&&x.focus)x.focus();return true;}
/* «طلب صرف من الدرج» belongs to the finance chat (P2); the button appears only once that screen exports an opener */
function payoutApi(){var P=w.SSMPDDrawerPayout;return P&&typeof P.open==='function'?P.open:null;}
/* «في غلط في زيارة أو حساب مريض» (fix-visit.js, help 295): the entry shows only when that panel is loaded */
function fixVisitApi(){var F=w.SSMPDFixVisit;return F&&typeof F.open==='function'?F.open:null;}
function run(k){if(k==='ecmsg'){if(ecAllowed())w.SSMPDExpensesClaims.openCapture();return;}var f=k==='end'?endShift:ACT[k];if(!f)return;var a=me();if(!eligible(a)){if(managerOnly(a)&&managerCan(k,mgr.shift))return Promise.resolve(f()).then(function(){mgr.at=0;});toast('الزرار ده لموظف الاستقبال بس.');return;}
 if(w.SSMPDRoleLanding&&w.SSMPDRoleLanding.count)w.SSMPDRoleLanding.count('booking_cash');
 Promise.resolve(f()).then(function(){cache=null;});}

/* ---------- drawing ---------- */
var TILES=[['collect','＋','حصّل من مريض','كشف أو خدمة'],['expense','−','مصروف من الوردية','اشتريت حاجة للعيادة'],['payout','↩','طلب صرف من الدرج','دكتور أو مورد أو استرداد'],
 ['advance','◷','مقدم حجز','مريض دافع عربون'],['peer','⇄','سلّم كاش لزميل','من غير ما تقفل'],['mydetail','☰','تحصيلاتي بالتفصيل','كل إيصال ومريض وخصم'],['end','✓','اقفل ورديتي وسلّم','العد بيتعمل هنا']];
function tiles(){return TILES.filter(function(t){return (t[0]!=='payout'||payoutApi())&&(t[0]!=='mydetail'||myDetailApi());});}
/* «تم التسليم — بانتظار الاستلام» (owner «موافق» 2026-12-18, mockup handed-shift-status.html; state 'handed' from 20261218120000):
   the handed shift is never shown as open and never asks «اقفل / تسليم» again; «فتح وردية جديدة» opens the next one as usual. */
function handedHtml(s){return '<div class="rd-closed is-handed" data-rd-handed><span><b>تم التسليم — بانتظار الاستلام</b><small>تم تسليم الوردية إلى '+esc(s.receiver||'المستلم')+' — بانتظار تأكيد الاستلام.</small></span><button type="button" class="btn rd-open" data-rd="open_shift">فتح وردية جديدة</button></div>';}
/* «تسليمات هذه الوردية» under the strip — every handover of my shift with ONE total line (reception-shift-handovers.js, loads with this card) */
function handovers(host,s){if(!host||!(isOpen(s)||(s&&s.state==='handed')))return;
 function go(){w.SSMPDShiftHandovers.load(null).then(function(m){if(!m||!host.isConnected)return;var want=s.state==='handed',e=null;
   Object.keys(m).forEach(function(k){var x=m[k];if(x&&!!x.ended===want&&(x.items||[]).length&&!e)e=x;});if(!e||host.querySelector('[data-shh]'))return;
   var card=host.querySelector('[data-rd-home],[data-rd-bar]');if(!card)return;var box=d.createElement('div');box.setAttribute('data-rd-shh','');
   box.innerHTML=(Number(e.pending)>0&&!want?'<p class="rd-st" data-rd-transit>بانتظار الاستلام: <b dir="ltr">'+esc(w.SSMPDMoney?w.SSMPDMoney.format(e.pending,{unit:'ج.م'}):e.pending+' ج.م')+'</b> ('+Number(e.pending_count)+' تسليم)</p>':'')+w.SSMPDShiftHandovers.block(e);
   (card.matches('[data-rd-bar]')?card.parentNode:card).appendChild(box);},function(){});}
 if(w.SSMPDShiftHandovers){go();return;}if(w.SSMPDLazy)w.SSMPDLazy.script(['assets/js/reception/reception-shift-handovers.js?v=h-efb90032ac95']).then(function(){if(w.SSMPDShiftHandovers)go();},function(){});}
function tileHtml(t){return '<button type="button" class="rd-t'+(t[0]==='end'?' is-end':'')+'" data-rd="'+t[0]+'"><i aria-hidden="true">'+t[1]+'</i><span>'+esc(t[2])+'</span><small>'+esc(t[3])+'</small></button>';}
function strip(s){
 if(s&&s.state==='handed')return handedHtml(s);
 if(s&&s.state==='need_open'&&ss.v)return '<div class="rd-closed" data-rd-auto><span><b>ورديتك هتتفتح لوحدها</b><small>مع أول دفعة كاش أو فيزا. مش محتاج تفتحها بنفسك.</small></span><button type="button" class="btn" data-rd="open_shift">افتحها دلوقتي</button></div><div class="rd-tiles">'+tiles().filter(function(t){return t[0]==='collect';}).map(tileHtml).join('')+'</div>';
 if(s&&s.state==='need_open')return '<div class="rd-closed"><span><b>مفيش وردية مفتوحة ليك</b><small>لازم تفتح ورديتك قبل أي تحصيل أو مصروف.</small></span><button type="button" class="btn rd-open" data-rd="open_shift">افتح ورديتي</button></div>';
 if(s&&s.state==='hidden'&&s.why==='closed')return '<div class="rd-closed is-done"><span><b>ورديتك اتقفلت النهارده ✓</b><small>لو هتشتغل تاني افتح وردية جديدة.</small></span><button type="button" class="btn" data-rd="open_shift">افتح وردية</button></div>';
 var st=isOpen(s)?'ورديتك مفتوحة من '+hhmm(s.opened_at)+(s.state==='close_due'?' — <b class="rd-due">ميعاد القفل جه</b>':''):'';
 return (st?'<p class="rd-st">'+st+'</p>':'')+'<div class="rd-tiles">'+tiles().map(tileHtml).join('')+'</div>';}
function wire(host){host.querySelectorAll('[data-rd]').forEach(function(b){b.onclick=function(e){e.preventDefault();run(b.getAttribute('data-rd'));};});ovLoad().then(function(OV){if(OV)OV.banner(host);});}
/* «زيارات مفتوحة منذ أمس» (owner 2026-12-18, reception-open-visits.js — loaded with this screen; any failure → nothing shown) */
function ovLoad(){if(w.SSMPDOpenVisits)return Promise.resolve(w.SSMPDOpenVisits);if(!w.SSMPDLazy)return Promise.resolve(null);return w.SSMPDLazy.script(['assets/js/reception/reception-open-visits.js?v=h-d465afe2a9cb']).then(function(){return w.SSMPDOpenVisits||null;},function(){return null;});}

/* «هتتفتح لوحدها» needs the switch, which may answer after the first paint. OFF → nothing is repainted. */
function autoText(s,draw){return s&&s.state==='need_open'&&!ss.v?simple().then(function(v){if(v)draw(s);}):undefined;}

/* home hero strip */
function mountHome(host){var a=me();if(!host)return Promise.resolve();if(!eligible(a)){host.hidden=true;host.innerHTML='';return Promise.resolve();}
 var serial=(host.__rd=(host.__rd||0)+1);host.hidden=false;
 function draw(s){if(host.__rd!==serial||!host.isConnected)return;host.innerHTML='<section class="rd-card" data-rd-home aria-label="درجي"><div class="rd-h"><b>درجي</b><button type="button" class="rd-want" data-rd="want">إجراءات سريعة</button></div>'+strip(s)+'</section>';wire(host);handovers(host,s);ssCard(host).then(function(){replies(host,s);});}
 draw(cache&&cache.v);return shiftState().then(function(s){draw(s);return autoText(s,draw);});}

/* «تشغيل اليوم» bar */
function mountBar(host){var a=me();if(!host)return Promise.resolve();if(!eligible(a)){host.innerHTML='';host.hidden=true;return Promise.resolve();}
 var serial=(host.__rd=(host.__rd||0)+1);host.hidden=false;
 function draw(s){if(host.__rd!==serial||!host.isConnected)return;
  if(s&&s.state==='handed'){host.innerHTML='<div class="rd-bar is-closed" data-rd-bar><b>درجي</b><span class="rd-chip" data-rd-handed>تم التسليم — بانتظار الاستلام</span><button type="button" class="btn rd-open" data-rd="open_shift">فتح وردية جديدة</button></div>';wire(host);handovers(host,s);return;}
  if(s&&s.state==='need_open'){host.innerHTML='<div class="rd-bar is-closed" data-rd-bar><b>درجي</b>'+(ss.v?'<span class="rd-chip" data-rd-auto>هتتفتح مع أول دفعة</span><button type="button" class="btn" data-rd="collect">＋ حصّل</button><button type="button" class="btn" data-rd="open_shift">افتحها دلوقتي</button>':'<span class="rd-chip warn">مفيش وردية مفتوحة</span><button type="button" class="btn rd-open" data-rd="open_shift">افتح ورديتي</button>')+'</div>';wire(host);return;}
  var chip=isOpen(s)?'<span class="rd-chip'+(s.state==='close_due'?' warn':' ok')+'">'+(s.state==='close_due'?'ميعاد القفل جه':'مفتوحة من '+esc(hhmm(s.opened_at)))+'</span>':'';
  var more=[payoutApi()?['payout','طلب صرف من الدرج']:null,['peer','سلّم كاش لزميل'],['refund','رجّع مقدم لمريض'],['want','إجراءات سريعة']].filter(Boolean);
  host.innerHTML='<div class="rd-bar" data-rd-bar><b>درجي</b>'+chip+'<button type="button" class="btn" data-rd="collect">＋ حصّل</button><button type="button" class="btn" data-rd="expense">− مصروف</button><button type="button" class="btn" data-rd="advance">◷ مقدم</button>'+(myDetailApi()?'<button type="button" class="btn rd-mineb" data-rd="mydetail">☰ تحصيلاتي</button>':'')+
   '<details class="rd-more"><summary class="btn" aria-label="حركات تانية">⋯</summary><div>'+more.map(function(m){return '<button type="button" class="btn" data-rd="'+m[0]+'">'+esc(m[1])+'</button>';}).join('')+'</div></details>'+
   '<button type="button" class="btn rd-endb" data-rd="end">اقفل وسلّم</button></div>';wire(host);handovers(host,s);}
 draw(cache&&cache.v);return shiftState().then(function(s){draw(s);return autoText(s,draw);});}

/* «إجراءات سريعة» — plain sentences that open the action directly */
var WANT=[['collect','مريض عايز يدفع','كشف، خدمة، أو باقي فاتورة'],['expense','اشتريت حاجة للعيادة من الدرج','مياه، أدوات نظافة، صيانة، إكراميات…'],['advance','مريض بيحجز ودافع عربون','مقدم حجز'],
 ['refund','مريض عايز فلوسه ترجع','استرداد مقدم الحجز'],['payout','حد طالب فلوس من الدرج','دكتور أو مورد أو سلفة'],['peer','هسلّم كاش لزميل','والوردية تفضل مفتوحة'],
 ['end','خلصت ورديتي','العد والتسليم في خطوة واحدة'],['end','الدرج فاضي وعايز أقفل','بصفر وبسبب مكتوب'],['followup','مريض جاي متابعة','على زيارة أو باقة — مشمولة أو برسوم 100'],['custompkg','باكج مخصوص لمريض','باقتراح الطبيب — بموافقة الإدارة'],['relief','خصم استثنائي أو تنازل طبيب','فوق الخصم العادي — بموافقة الإدارة أو تأكيد الدكتور'],['opsok','اعتماد التشغيل','الإلغاء بعد الحضور وتعديل الزيارة — قبل الحسابات'],['swap','تبديل خدمة بعد التنفيذ','الخدمة اتسجلت غلط — بموافقة التشغيل والحسابات'],['lateadd','ضيف الخدمة اللي اتنست','خدمة المريض عملها واتنست — بعد اعتماد الحسابات'],['fixvisit','في غلط في زيارة أو حساب مريض','الخدمة، الحجز، الخصم، التحصيل اللي مش ظاهر'],['mydetail','عايز أشوف اللي حصّلته بالتفصيل','كل إيصال ومريض وخصم في ورديتي'],['offers','العروض','عروض الخصم الشغالة والقادمة — والإدارة تضيف عرض جديد'],['nyreport','تقرير خصم رأس السنة','الجلدية والتجميل — العدد والإجمالي وكل كاشير'],['open_shift','لسه ما فتحتش ورديتي','افتح وردية النهارده'],['ecmsg','إضافة سحبة من رسالة','الزق رسالة البنك أو صورتها — للمالك والمدير المالي']];
function wantSheet(){var a=me();if(ecOnly(a))return drawWant(function(x){return x[0]==='ecmsg';},true);if(!eligible(a)&&managerOnly(a))return managerShift(true).then(function(sh){drawWant(function(x){return managerCan(x[0],sh);},sh);});drawWant(null);}
/* «حالات طارئة لم تُسدَّد» (owner 2026-12-29, pay-first.js): first in the list for the management, only while there is one in the branch he works in. «كل الفروع»: no figure, choose a branch */
function emergencyRow(m){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||!w.SSMPDLazy||!nyReportAllowed())return;var B=w.SSMPDBranches;Promise.resolve(B&&B.load?B.load():null).then(function(x){var l=x&&x.branches||[],id=x&&x.active_branch_id||(l.length===1?l[0].id:null);return c.rpc('clinic_reception_pay_first',{p_action:'emergencies',p_payload:id?{branch_id:id}:{}});}).then(function(r){
 var D=r&&!r.error&&r.data||{},n=+D.count||(D.pick&&D.any?-1:0),list=m.querySelector('.rd-sheet-list');if(!n||!list||!m.isConnected)return;var b=d.createElement('button');b.type='button';b.setAttribute('data-pf-emergencies','');
 b.innerHTML='<span>حالات طارئة لم تُسدَّد'+(n>0?' ('+n+')':'')+'<small>'+(n>0?esc(D.branch&&D.branch.name||'')+' · نُفِّذت قبل السداد والمبلغ ما زال على المريض':'اختر الفرع أولًا لعرضها')+'</small></span><em>←</em>';b.onclick=function(){m.remove();w.SSMPDLazy.script(['assets/js/pay-first.js?v=h-f1419344ef25']).then(function(){return w.SSMPDPayFirst.list();}).catch(function(e){toast(e.message,'error');});};list.prepend(b);}).catch(function(){});}
function drawWant(only,mgrShift){var old=d.querySelector('[data-rd-want]');if(old)old.remove();
 var m=d.createElement('div');m.className='rd-sheet';m.setAttribute('data-rd-want','');m.setAttribute('role','dialog');m.setAttribute('aria-modal','true');m.setAttribute('aria-label','إجراءات سريعة');
 var rows=WANT.filter(function(x){return (x[0]!=='ecmsg'||ecAllowed())&&(x[0]!=='payout'||payoutApi())&&(x[0]!=='fixvisit'||fixVisitApi())&&(x[0]!=='followup'||(w.SSMPDFollowUp&&w.SSMPDFollowUp.open))&&(x[0]!=='custompkg'||(w.SSMPDCustomPackage&&w.SSMPDCustomPackage.open))&&(x[0]!=='relief'||(w.SSMPDLineRelief&&w.SSMPDLineRelief.open))&&(x[0]!=='opsok'||(w.SSMPDOpsApproval&&w.SSMPDOpsApproval.can()))&&(x[0]!=='swap'||(w.SSMPDServiceSwap&&w.SSMPDServiceSwap.open))&&(x[0]!=='lateadd'||(w.SSMPDLateAdd&&w.SSMPDLateAdd.open))&&(x[0]!=='mydetail'||myDetailApi())&&(x[0]!=='nyreport'||nyReportAllowed())&&(!only||only(x));});
 m.innerHTML='<div class="rd-sheet-box"><div class="rd-sheet-h"><b>إجراءات سريعة</b><button type="button" class="btn" data-rd-close aria-label="إغلاق">✕</button></div>'+(only&&!mgrShift?'<p class="rd-sheet-note" data-rd-mgr-note>'+(mgr.reg?'عندك «'+esc(mgr.reg.name)+'» — افتح ورديتك عليها علشان يظهرلك المصروف والمقدم والصرف والتسليم والقفل.':'مفيش وردية مفتوحة باسمك — اللي محتاج درج (مصروف، مقدم، صرف، تسليم، قفل) بيظهر هنا لما تفتح وردية على خزينة متخصصة ليك.')+'</p>':'')+'<input type="search" class="rd-sheet-q" placeholder="اكتب اللي عايزه… مثلاً: مصروف" aria-label="دوّر"><div class="rd-sheet-list">'+
  rows.map(function(x){return '<button type="button" data-rd-go="'+x[0]+'"><span>'+esc(x[1])+'<small>'+esc(x[2])+'</small></span><em>←</em></button>';}).join('')+'</div></div>';
 d.body.appendChild(m);emergencyRow(m);var close=function(){m.remove();};
 m.addEventListener('click',function(e){if(e.target===m)close();});m.querySelector('[data-rd-close]').onclick=close;
 m.querySelectorAll('[data-rd-go]').forEach(function(b){b.onclick=function(){close();run(b.getAttribute('data-rd-go'));};});
 var q=m.querySelector('.rd-sheet-q');q.oninput=function(){var v=q.value.trim();m.querySelectorAll('[data-rd-go]').forEach(function(b){b.hidden=!!v&&b.textContent.indexOf(v)<0;});};
 d.addEventListener('keydown',function k(e){if(e.key==='Escape'){close();d.removeEventListener('keydown',k);}});}

w.SSMPDReceptionDrawer={mountHome:mountHome,mountBar:mountBar,run:run,eligible:eligible,sheetEligible:sheetEligible,want:wantSheet,simpleOn:function(){return !!(ss.v&&ss.v.shift);},simpleEnabled:function(){return !!ss.v;},simpleState:function(){return simple();},shiftOpened:function(){toast('ورديتك اتفتحت لوحدها');redraw();},reset:function(){cache=null;flight=null;ss={at:0,v:null,flight:null};mgr={at:0,shift:null,reg:null,flight:null};},_t:{strip:strip,ACT:ACT}};
})(window,document);
