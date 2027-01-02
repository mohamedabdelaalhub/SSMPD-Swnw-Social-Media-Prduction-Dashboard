/* «شغلي النهارده» (owner «طبقه» 2026-11-21, mockup docs/ui-references/mockups/finance-simple-roles.html).
   The finance area opens on a few big, clear tasks for the person's role instead of a crowded screen; everything else stays one click
   away under «تفاصيل أكتر» (the overview numbers) and in the side rail. No new permissions and no new data: the counts come from the
   existing clinic_finance_overview() (needs), and every button opens a section or modal that already exists.
     * reviewer (financial manager / GM / owner): استلم كاش من الخزن — اعتمادات مستنياك — فروق الخزينة — مراجعة الورديات — ملخص اليوم
     * finance staff without review (accountant): طلبات الصرف — سند قبض / صرف — كشف الخزينة — حساب دكتور أو مورد
     * cashier (reception «خزينة الاستقبال»): سلّم كاش لزميل أو للرئيسية — اقفل ورديتي وسلّم الكاش — مقدمات الحجز */
(function(w,d){
'use strict';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function n(v){var x=Number(v);return isNaN(x)?0:x;}
/* help 277 (owner «طبقه» 2026-11-25, mockup finance-today-plain): what waits for me in one row of equal cards (buttons on one line),
   the everyday tasks in a calmer row under «كل يوم»; no card opens a screen that lacks what the card promises. */
function card(i,t,hot){return '<div class="ft-task'+(hot?' is-hot':'')+(t.calm?' is-calm':'')+'"><b><span>'+esc(t.title)+'</span>'+(t.count?'<span class="ft-badge">'+esc(t.count)+'</span>':'')+'</b><span class="ft-sub">'+esc(t.sub)+'</span>'+
 '<button type="button" class="btn'+(hot&&i===1?' btn-primary':'')+'" '+t.attr+'>'+esc(t.btn)+'</button></div>';}
function band(title,sub,tasks){var hot=tasks.filter(function(t){return n(t.count)>0;}),calm=tasks.filter(function(t){return !(n(t.count)>0);});
 var grid=function(list,cls,isHot){return '<div class="ft-tasks'+(cls?' '+cls:'')+'" data-cols="'+Math.min(4,list.length)+'">'+list.map(function(t,i){return card(i+1,t,isHot);}).join('')+'</div>';};
 return '<section class="ft" dir="rtl" data-ft><div class="ft-head"><b>'+esc(title)+'</b>'+(sub?'<small>'+esc(sub)+'</small>':'')+'</div>'+
  (hot.length>1?grid(hot,'',true)+(calm.length?'<p class="ft-group">كل يوم</p>'+grid(calm.map(function(t){return Object.assign({},t,{calm:true});}),'ft-calm',false):''):'<div class="ft-tasks" data-cols="'+Math.min(4,tasks.length)+'">'+tasks.map(function(t,i){return card(i+1,t,n(t.count)>0);}).join('')+'</div>')+'</section>';}
function need(dd,kind){var x=(dd.needs||[]).filter(function(v){return v.kind===kind;})[0];return x?n(x.count):0;}

/* reviewer / accountant tasks from the overview payload; `allowed(id)` hides a task whose section this person cannot open */
/* The overview counts spend / correction requests only. The orange bar also counts refunds, discounts, leaves…: when it holds more, the card shows
   the bar's number and opens the same window, so the page never says «nothing waiting» under a bar that says 5. */
function waitingApprovals(){var b=w.SSMPDApprovalsBanner;return b&&b.count?n(b.count()):0;}
function financeTasks(dd,allowed){
 var ok=function(id){return !allowed||allowed(id);},t=[],req=need(dd,'requests'),apb=waitingApprovals(),inWindow='data-ft-approvals';
 if(dd.can_review){
  t.push({title:'استلم كاش',count:need(dd,'handover'),sub:'خزن التحصيل اللي طلبت التسليم — عدّ الفلوس واعتمد.',btn:'استلم',attr:'data-ft-go="shifts"'});
  t.push({title:'اعتمادات مستنياك',count:Math.max(req,apb),sub:'صرف وتصحيح وإلغاء خدمة — كل اللي محتاج موافقة تانية.',btn:'اعتمد',attr:apb>req?inWindow:'data-ft-go="requests"'});
  t.push({title:'فروق الخزينة',count:need(dd,'cash_cases'),sub:'وردية اتقفلت بفرق في الجرد — قرّر من غير خصم تلقائي.',btn:'راجع الفروق',attr:'data-ft-go="cases"'});
  t.push({title:'ورديات للمراجعة',count:need(dd,'shift_review'),sub:'ورديات اتقفلت ومستنية مراجعة شخص تاني.',btn:'راجع',attr:'data-ft-go="shifts"'});
  t.push({title:'ملخص اليوم',count:0,sub:'التحصيل والصرف والكاش في الخزن والبنك.',btn:'افتح الملخص',attr:'data-ft-more-open'});
 }else{
  if(apb)t.push({title:'اعتمادات مستنياك',count:apb,sub:'طلبات محتاجة قرارك.',btn:'اعتمد',attr:inWindow});
  t.push({title:'طلبات الصرف',count:need(dd,'requests'),sub:'سجّل طلب صرف أو تابع طلباتك واللي اترفض منها.',btn:'افتح طلباتي',attr:'data-ft-go="requests"'});
  /* «سند قبض / سند صرف» is added by mountAccounting only for the main-treasury custodian with an open shift; «كشف الخزينة» is reviewer-only on the server */
  t.push({title:'حساب دكتور',count:0,sub:'له كام، اتصرف له كام، والباقي.',btn:'اختار الدكتور',attr:'data-ft-go="doctor-accounts"'});
  t.push({title:'حساب مورد',count:0,sub:'عليه كام، اتدفع كام، والباقي.',btn:'اختار المورد',attr:'data-ft-go="suppliers"'});
 }
 return t.filter(function(x){var m=/data-ft-go="([^"]+)"/.exec(x.attr);return !m||ok(m[1]);});
}

function moneyScreen(){w.SSMPDLazy.css('assets/css/simple-shifts.css?v=h-e38a7da63bed').catch(function(){});return w.SSMPDLazy.script(['assets/js/reception/reception-simple-shifts.js?v=h-42d72b61cc8d','assets/js/finance/finance-safes.js?v=h-0cfe9c821044','assets/js/finance/finance-money-holders.js?v=h-5dfc30779d1c']).then(function(){return w.SSMPDMoneyHolders;});}
function wireApprovals(host){host.querySelectorAll('[data-ft-approvals]').forEach(function(b){b.onclick=function(){w.SSMPDApprovalsBanner.open();};});}
var repaint=null;d.addEventListener('ssmpd:approvals-count',function(){if(repaint)repaint();});
/* Accounting home: band on top, the existing overview under «تفاصيل أكتر» (rendered the first time it is opened). */
function mountAccounting(host,o){
 o=o||{};var db=w.SSMPDDb;if(!db||!db.client)return Promise.resolve(null);
 host.innerHTML='<div data-ft-band><p class="ft-loading">جاري تجهيز شغلك…</p></div><details class="ft-more" data-ft-more><summary>تفاصيل أكتر — الأرقام والرسوم</summary><div data-ft-overview></div></details>';
 var more=host.querySelector('[data-ft-more]'),drawn=false,key='ssmpd_ft_more_'+((w.SSMPDAuth&&w.SSMPDAuth.currentAdmin&&w.SSMPDAuth.currentAdmin.id)||'x');
 function draw(){if(drawn||!w.SSMPDAccountingOverview)return;drawn=true;w.SSMPDAccountingOverview.render(host.querySelector('[data-ft-overview]'),{go:o.go,onUnavailable:function(){},onReady:function(){}});}
 more.addEventListener('toggle',function(){try{localStorage.setItem(key,more.open?'1':'0');}catch(_){}if(more.open)draw();});
 return Promise.resolve(db.client.rpc('clinic_finance_overview')).then(function(r){
  if(!r||r.error)throw (r&&r.error)||Error('no data');if(!host.isConnected)return r.data;var dd=r.data||{};
  var day=new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',weekday:'long',day:'numeric',month:'long'}).format(new Date());
  var mainT=[],moneyT=[],paint=function(extra){if(extra)mainT=extra;host.querySelector('[data-ft-band]').innerHTML=band('اللي مستنيك النهارده',day,mainT.concat(moneyT,financeTasks(dd,o.allowed)));
   host.querySelectorAll('[data-ft-go]').forEach(function(b){b.onclick=function(){if(o.go)o.go(b.getAttribute('data-ft-go'));};});
   wireApprovals(host);
   host.querySelectorAll('[data-ft-main-count]').forEach(function(b){b.onclick=function(){if(w.SSMPDMainCount)w.SSMPDMainCount.autoOpen=true;if(o.go)o.go('shifts');};});
   host.querySelectorAll('[data-ft-money]').forEach(function(b){b.onclick=function(){moneyScreen().then(function(m){if(b.getAttribute('data-ft-money')==='setup')m.openSetup();else m.open();},function(){if(w.SSMPDToast)w.SSMPDToast.show('الشاشة ما اتحمّلتش. جرّب تاني.','error');});};});
   var mo=host.querySelector('[data-ft-more-open]');if(mo)mo.onclick=function(){more.open=true;draw();more.scrollIntoView({behavior:'smooth',block:'start'});};};
  paint([]);repaint=function(){if(host.isConnected)paint();};
  /* «مين لسه عنده فلوس» (owner 2026-12-23, 20261223180000): a card once simple shifts are ON; while OFF only the super admin sees it, for the settings */
  if(dd.can_review&&w.SSMPDLazy)Promise.resolve(db.client.rpc('clinic_finance_money_holders',{p_action:'list',p:{}})).then(function(m){var v=m&&!m.error&&m.data;if(!v||!host.isConnected||!(v.enabled||v.can_setup||(v.items||[]).length))return;
   moneyT=[v.enabled||(v.items||[]).length?{title:'مين لسه عنده فلوس',count:n(v.late),sub:n(v.late)?'فلوس عدّى ميعاد استلامها ولسه ما وصلتش خزنة الفرع.':'الكاش اللي لسه ما وصلش خزنة الفرع، بالاسم.',btn:'شوف مين',attr:'data-ft-money="list"'}:{title:'الورديات البسيطة',count:0,sub:'لسه مقفولة. اختار مين بيستلم الفلوس في كل فرع قبل ما تتشغّل.',btn:'الإعداد',attr:'data-ft-money="setup"'}];paint();}).catch(function(){});
  /* «جرد الخزينة الرئيسية» (20261122200000): the custodian's count task first; reviewers get a hot task for counts waiting > 24h */
  if(w.SSMPDMainCount&&(!o.allowed||o.allowed('shifts')))w.SSMPDMainCount.status().then(function(v){var t=w.SSMPDMainCount.tasks(v);if(v&&v.can_count)t.push({title:'سند قبض / سند صرف',count:0,sub:'للفلوس اللي داخلة أو خارجة من الخزينة الرئيسية ومش تبع مريض (زي فاتورة كهربا كاش). بيتسجّل بعد موافقة شخص تاني.',btn:'السندات',attr:'data-ft-go="shifts"'});if(t.length&&host.isConnected)paint(t);}).catch(function(){});
  if(!dd.can_review)more.remove();else{var keep=null;try{keep=localStorage.getItem(key);}catch(_){}if(keep==='1'){more.open=true;draw();}}
  return dd;});
}

/* Cashier band for «خزينة الاستقبال ومقدمات الحجز». Buttons reuse the existing actions: the peer/main handover modal and «إنهاء الوردية». */
function cashierHtml(data){
 var me=data&&data.me,own=((data&&(data.active_shifts||data.shifts))||[]).filter(function(s){return s.cashier_id===me&&!s.is_main&&s.status==='open';})[0];
 if(!own)return band('شغلي النهارده','مفيش وردية مفتوحة باسمك — افتح ورديتك الأول علشان تحصّل وتسلّم.',[]);
 var t=[];
 if(!own.ended_at){
  t.push({title:'سلّم كاش لزميل أو للرئيسية',count:0,sub:'جزء من الكاش وأنت مكمّل، أو كله وأنت ماشي.',btn:'تسليم',attr:'data-ft-peer'});
  t.push({title:'اقفل ورديتي وسلّم الكاش',count:0,sub:'عدّ الفلوس فئة فئة، والطلب بيروح للرئيسية لوحده.',btn:'اقفل الوردية',attr:'data-fin-action="treasury-end" data-id="'+esc(own.id)+'"'});
 }else t.push({title:'ورديتك خلصت',count:1,sub:'مستني المسؤول عن الخزينة الرئيسية يعدّ ويعتمد الاستلام.',btn:'شوف التسليم',attr:'data-ft-scroll="handover"'});
 t.push({title:'مقدمات الحجز',count:0,sub:'إثبات الفيزا والتحويلات وطلبات المقدمات.',btn:'افتح',attr:'data-ft-scroll="advances"'});
 return band('شغلي النهارده',(own.register_name||'')+(own.ended_at?' — انتهت وبانتظار الاستلام':' — الوردية مفتوحة'),t);
}
function wireCashier(host){
 var p=host.querySelector('[data-ft-peer]');if(p)p.onclick=function(){if(w.SSMPDPeerHandover)w.SSMPDPeerHandover.openSend();};
 host.querySelectorAll('[data-ft-scroll]').forEach(function(b){b.onclick=function(){var k=b.getAttribute('data-ft-scroll'),re=k==='handover'?/تسليم التحصيل/:/المقدمات|مقدمات/;
  var hit=[].filter.call(host.querySelectorAll('h3,h4'),function(x){return re.test(x.textContent);})[0];if(hit&&hit.scrollIntoView)hit.scrollIntoView({behavior:'smooth',block:'start'});};});
}

/* Finance branch separation PR A (owner 2026-12-10): the «النهارده» band re-asks the server when the top-bar branch changes. */
var lastMount=null,mount0=mountAccounting;mountAccounting=function(host,o){lastMount={host:host,o:o};return mount0(host,o);};
if(!w.__ftBranchHook){w.__ftBranchHook=true;w.addEventListener('ssmpd:branch-change',function(){var l=lastMount;if(l&&l.host&&l.host.isConnected)mountAccounting(l.host,l.o);});}
w.SSMPDFinanceToday={mountAccounting:mountAccounting,financeTasks:financeTasks,moneyScreen:moneyScreen,cashierHtml:cashierHtml,wireCashier:wireCashier};
})(window,document);
