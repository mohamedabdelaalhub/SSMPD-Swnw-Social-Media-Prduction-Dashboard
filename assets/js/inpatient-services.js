/* «خدمات الإقامة الداخلية» (owner 2026-12-09 «تمام كمل»): super_admin + general_manager only (roles.js), only for a branch the server says has inpatient (branch-scope.js).
   Opens the bed board (owner 2026-12-29, assets/js/inpatient-beds.js, loaded with the tab). The text of the coming steps stays: from «المزيد», and by itself when the
   server does not have the board yet. */
(function(w,d){'use strict';
var KIT=['assets/js/hospital/kit.js?v=h-93ad9f18e948','assets/js/hospital/shell.js?v=h-aadbad1af367'];
var PARTS=['لوحة الأسرّة','دخول جديد والحجز','ملف الحالة والحساب المفتوح','العمليات','الفاتورة وإذن الخروج','الموافقات والمطالبات'];
var CSS='.ips-wrap{max-width:760px;margin:16px auto;padding:0 16px;box-sizing:border-box}'+
'.ips-card{position:relative;background:var(--c-surface,#fff);border:1px solid rgba(15,54,157,.14);border-radius:16px;padding:22px 20px 20px;box-shadow:0 6px 22px rgba(22,33,46,.06)}'+
'.ips-head{display:flex;align-items:flex-start;justify-content:space-between;gap:12px}'+
'.ips-title{margin:0;font-size:1.25rem;line-height:1.5;color:#0F369D;overflow-wrap:anywhere}'+
'.ips-close{flex:0 0 auto;width:40px;height:40px;border-radius:50%;border:1px solid rgba(15,54,157,.2);background:#fff;color:#16212E;font-size:1.2rem;line-height:1;cursor:pointer}'+
'.ips-close:focus-visible{outline:2px solid #0F369D;outline-offset:2px}'+
'.ips-lead{margin:10px 0 16px;color:#16212E;line-height:1.8}'+
'.ips-sub{margin:0 0 8px;font-size:.95rem;color:#16212E;opacity:.75}'+
'.ips-parts{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:repeat(auto-fill,minmax(210px,1fr));gap:8px}'+
'.ips-parts li{padding:12px 14px;border-radius:12px;background:rgba(15,54,157,.05);color:#16212E;line-height:1.6;overflow-wrap:anywhere}'+
'.ips-parts li span{display:inline-block;min-width:22px;color:#0F369D;font-weight:700}'+
'.ips-pick{display:grid;gap:8px;margin-top:14px}.ips-pick button{min-height:48px;border:1px solid rgba(15,54,157,.2);border-radius:12px;background:#fff;color:#16212E;font:inherit;font-weight:700;text-align:start;padding:0 14px;cursor:pointer}';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function style(){if(d.getElementById('ips-style'))return;var s=d.createElement('style');s.id='ips-style';s.textContent=CSS;d.head.appendChild(s);}
function close(){var B=w.SSMPDBackNav;if(B&&B.canBack&&B.canBack()&&B.back())return;if(w.SSMPDGotoTab)w.SSMPDGotoTab('home');}
function branchName(){var s=w.SSMPDBranchScope&&w.SSMPDBranchScope.current();return s&&!s.all&&s.name?' — '+s.name:'';}
function text(container,back){if(!container)return;style();
 container.innerHTML='<section class="ips-wrap" data-inpatient-services><div class="ips-card">'+
  '<div class="ips-head"><h2 class="ips-title">خدمات الإقامة الداخلية'+esc(branchName())+'</h2>'+
  '<button type="button" class="ips-close" data-ips-close aria-label="قفل" title="قفل">✕</button></div>'+
  '<p class="ips-lead">الشاشة دي بتتجهز خطوة بخطوة. أول ما كل جزء يتعتمد هيظهر هنا.</p>'+
  '<p class="ips-sub">الأجزاء الجاية:</p><ol class="ips-parts">'+PARTS.map(function(p,i){return '<li><span>'+(i+1)+'.</span> '+esc(p)+'</li>';}).join('')+'</ol>'+
 '</div></section>';
 container.querySelector('[data-ips-close]').onclick=back||close;}
function render(container){if(!container)return;var c=w.SSMPDDb&&w.SSMPDDb.client,B=w.SSMPDBranchScope;
 if(!w.SSMPDLazy||!c||typeof c.rpc!=='function'||!B||!B.inpatient)return text(container);
 container.innerHTML='<div data-inpatient-services><p role="status" style="padding:24px 16px">جاري التحميل…</p></div>';var host=container.firstChild;
 return Promise.all([B.inpatient(),B.caseFiles?B.caseFiles():[],B.leaving?B.leaving():[],B.payerClaims?B.payerClaims():[]]).then(function(r){if(!host.isConnected)return;var s=B.current(),here=function(b){return !s||s.all||s.id===b.id;},list=(r[0]||[]).filter(here),files=(r[1]||[]).filter(here),bills=(r[2]||[]).filter(here),claims=(r[3]||[]).filter(here);
  /* a person of «حسابات المرضى» or the hospital's cash is not a manager: no bed board, the case files open at once */
  if(!list.length){var ways=[[caseFile,files[0]],[bill,bills[0]],[claim,claims[0]]].filter(function(x){return x[1];});if(ways.length>1)return doors(host,ways);if(ways.length)return ways[0][0](host,ways[0][1],null,close);}
  list.forEach(function(b){b.files=files.some(function(f){return f.id===b.id;});b.bills=bills.some(function(f){return f.id===b.id;});b.claims=claims.some(function(f){return f.id===b.id;});});
  if(!list.length)return text(container);if(list.length===1)return board(container,host,list[0]);
  host.innerHTML='<section class="ips-wrap"><div class="ips-card"><div class="ips-head"><h2 class="ips-title">اختر المستشفى</h2><button type="button" class="ips-close" data-ips-close aria-label="قفل" title="قفل">✕</button></div><div class="ips-pick">'+list.map(function(b,i){return '<button type="button" data-ips-branch="'+i+'">'+esc(b.name)+'</button>';}).join('')+'</div></div></section>';
  style();host.querySelector('[data-ips-close]').onclick=close;host.querySelectorAll('[data-ips-branch]').forEach(function(b){b.onclick=function(){board(container,host,list[+b.dataset.ipsBranch]);};});});}
function board(container,host,b){
 w.SSMPDLazy.css('assets/css/inpatient-beds.css?v=h-64cab09b1d62').catch(function(){});
 return w.SSMPDLazy.script('assets/js/inpatient-beds.js?v=h-4d31f68b4a33').then(function(){if(!host.isConnected)return;
  return w.SSMPDInpatientBeds.render(host,{branch:b.id,name:b.name,close:close,files:b.files?function(stay){caseFile(host,b,stay,function(){board(container,host,b);});}:null,bills:b.bills?function(stay){bill(host,b,stay,function(){board(container,host,b);});}:null,claims:b.claims?function(stay){claim(host,b,stay,function(){board(container,host,b);});}:null,text:function(){text(container,function(){render(container);});},fallback:function(){text(container);},operations:operations(container,b)});
 },function(){if(host.isConnected)text(container);});}
/* «ملفات الحالات والحساب المفتوح» (owner 2026-12-30): loaded only when opened. stay = open this patient's file at once */
function caseFile(host,b,stay,back,view){
 host.innerHTML='<p role="status" style="padding:24px 16px">جاري التحميل…</p>';css();w.SSMPDLazy.css('assets/css/case-file.css?v=h-72b6f7c80528').catch(function(){});
 return w.SSMPDLazy.script(['assets/js/hospital/kit.js?v=h-93ad9f18e948','assets/js/case-file.js?v=h-7ee14a2166eb']).then(function(){if(host.isConnected)w.SSMPDCaseFile.render(host,{branch:b.id,name:b.name,stay:stay,back:back,close:close});},
  function(e){if(!host.isConnected)return;if(w.SSMPDToast)w.SSMPDToast.error(e.message);back();});}
/* «الخروج والفاتورة» (owner 2027-01-01): loaded only when opened. stay = open this patient at once */
function bill(host,b,stay,back,view){
 host.innerHTML='<p role="status" style="padding:24px 16px">جاري التحميل…</p>';css();w.SSMPDLazy.css('assets/css/hospital-bill.css?v=1').catch(function(){});
 return w.SSMPDLazy.script([KIT[0],'assets/js/hospital-bill.js?v=1']).then(function(){if(host.isConnected)w.SSMPDHospitalBill.render(host,{branch:b.id,name:b.name,stay:stay,view:view,back:back,close:close});},
  function(e){if(!host.isConnected)return;if(w.SSMPDToast)w.SSMPDToast.error(e.message);back();});}
/* «الموافقات والمطالبات» (owner 2027-01-01): loaded only when opened. stay = open this patient's approval at once */
function claim(host,b,stay,back,view){
 host.innerHTML='<p role="status" style="padding:24px 16px">جاري التحميل…</p>';css();w.SSMPDLazy.css(['assets/css/hospital-bill.css?v=1','assets/css/hospital-claims.css?v=1']).catch(function(){});
 return w.SSMPDLazy.script([KIT[0],'assets/js/hospital-claims.js?v=1']).then(function(){if(host.isConnected)w.SSMPDHospitalClaims.render(host,{branch:b.id,name:b.name,stay:stay,view:view,back:back,close:close});},
  function(e){if(!host.isConnected)return;if(w.SSMPDToast)w.SSMPDToast.error(e.message);back();});}
/* a person who is not a manager and has more than one of the three (accounts, the cash, the office of approvals): choose one */
var DOOR=[[caseFile,'files','ملفات الحالات والحساب المفتوح','حساب كل مريض، وبنوده ودفعاته'],[bill,'bills','الخروج والفاتورة','أمر الخروج، والفاتورة، وإذن الخروج'],[claim,'claims','الموافقات والمطالبات','موافقة الجهة، والمطالبة بعد الخروج']];
function doors(host,ways){var again=function(){doors(host,ways);},B=w.SSMPDBranchScope,P=B&&B.financeParts&&B.financeParts();css();
 /* where the finance is in two parts, the same screens under «حسابات المرضى» (hospital-finance.js); a person who has none of them keeps the plain list */
 if(P&&P.items.length)return w.SSMPDLazy.script('assets/js/hospital-finance.js?v=1').then(function(){if(host.isConnected)w.SSMPDHospitalFinance.patients(host,{b:P,close:close});},function(){if(host.isConnected)plain(host,ways,again);});
 plain(host,ways,again);}
function plain(host,ways,again){
 host.innerHTML='<div class="calm calm-one ibd hsp" dir="rtl" data-inpatient-doors><div class="g"><header class="calm-top"><div class="tt"><h2>خدمات الإقامة الداخلية</h2><small><b>'+esc(ways[0][1].name)+'</b></small></div><button type="button" class="calm-icon-btn" data-ips-close aria-label="إغلاق"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg></button></header><section class="calm-card">'+
  DOOR.filter(function(x){return ways.some(function(y){return y[0]===x[0];});}).map(function(x){return '<button type="button" class="task" style="grid-template-columns:minmax(0,1fr) auto" data-ips-door="'+x[1]+'"><span><h4>'+x[2]+'</h4><small>'+x[3]+'</small></span><span class="calm-word" aria-hidden="true">←</span></button>';}).join('')+'</section></div></div>';
 host.querySelector('[data-ips-close]').onclick=close;ways.forEach(function(y){var x=DOOR.find(function(z){return z[0]===y[0];});host.querySelector('[data-ips-door='+x[1]+']').onclick=function(){y[0](host,y[1],null,again);};});}
/* «العمليات» of the same hospital: a service of its own (assets/js/hospital/operations.js). The bed board shows its door only when the server says this account may open it */
function operations(container,b){return function(){var B=w.SSMPDBranchScope;if(!B||!B.hospitalSupport)return Promise.resolve(null);
 return B.hospitalSupport().then(function(l){var h=(l||[]).find(function(x){return x.id===b.id;});if(!h||!h.services.some(function(s){return s.code==='operations';}))return null;
  return function(){return Promise.all([w.SSMPDLazy.script(KIT),css()]).then(function(){if(!container.isConnected)return;container.innerHTML='<div data-inpatient-services></div>';return w.SSMPDHospitalShell.open(container.firstChild,h,'operations',{close:close,from:function(){render(container);}});},function(e){if(w.SSMPDToast)w.SSMPDToast.error(e.message);});};});};}
/* one of the three screens from another place (hospital-finance.js): kind = files | bills | claims, view = the page it opens on */
function open(kind,host,b,view,back){var x=DOOR.find(function(z){return z[1]===kind;});return x[0](host,b,null,back,view);}
w.SSMPDInpatientServices={render:render,parts:PARTS.slice(),open:open};
/* «الخدمات المساندة» (owner 2026-12-29): a tab of its own, because the people who use it are not managers. Everything else is loaded when it opens (assets/js/hospital/). */
function css(){return Promise.all(['assets/css/inpatient-beds.css?v=h-64cab09b1d62','assets/css/hospital-support.css?v=h-0b038d182dbe'].map(function(f){return w.SSMPDLazy.css(f).catch(function(){});}));}
w.SSMPDHospitalSupport={
 watch:function(l){if(!w.SSMPDLazy||!l.some(function(b){return b.services.length;}))return;css();w.SSMPDLazy.script('assets/js/hospital/notices.js?v=h-517f00f118da').then(function(){w.SSMPDHospitalNotices.start(l);},function(){});},
 render:function(container){if(!container)return;var B=w.SSMPDBranchScope;container.innerHTML='<div data-hospital-support><p role="status" style="padding:24px 16px">جاري التحميل…</p></div>';var host=container.firstChild;
  function fail(){if(host.isConnected)host.innerHTML='<section class="ips-wrap"><div class="ips-card"><div class="ips-head"><h2 class="ips-title">الخدمات المساندة</h2><button type="button" class="ips-close" data-ips-close aria-label="قفل" title="قفل">✕</button></div><p class="ips-lead">لم تفتح الشاشة. تأكد من الاتصال، ثم حاول مرة أخرى.</p></div></section>';style();var x=host.querySelector('[data-ips-close]');if(x)x.onclick=close;}
  return Promise.all([B.hospitalSupport(),w.SSMPDLazy.script(KIT),css()]).then(function(r){if(!host.isConnected)return;var s=B.current(),l=(r[0]||[]).filter(function(b){return !s||s.all||s.id===b.id;});
   if(!l.length)return fail();if(l.length===1)return w.SSMPDHospitalShell.render(host,l[0],{close:close});
   host.innerHTML='<section class="ips-wrap"><div class="ips-card"><div class="ips-head"><h2 class="ips-title">اختر المستشفى</h2><button type="button" class="ips-close" data-ips-close aria-label="قفل" title="قفل">✕</button></div><div class="ips-pick">'+l.map(function(b,i){return '<button type="button" data-ips-branch="'+i+'">'+esc(b.name)+'</button>';}).join('')+'</div></div></section>';
   style();host.querySelector('[data-ips-close]').onclick=close;host.querySelectorAll('[data-ips-branch]').forEach(function(b){b.onclick=function(){w.SSMPDHospitalShell.render(host,l[+b.dataset.ipsBranch],{close:close});};});
  },fail);}};
/* «المعمل والأشعة» (request 98): only the door is here; the screen and each of its parts load when they open (assets/js/lab-rad.js) */
w.SSMPDLabRadiology={render:function(container){if(!container)return;var B=w.SSMPDBranchScope,s=B&&B.current(),list=(B&&B.labs?B.labs():[]).filter(function(b){return !s||s.all||s.id===b.id;});
 container.innerHTML='<div data-lab-radiology><p role="status" style="padding:24px 16px">جاري التحميل…</p></div>';var host=container.firstChild;if(!list.length)return close();
 w.SSMPDLazy.css(['assets/css/inpatient-beds.css?v=h-64cab09b1d62','assets/css/lab-rad.css?v=h-9210f71a03b1']).catch(function(){});
 return w.SSMPDLazy.script('assets/js/lab-rad.js?v=h-00ae9d9e05e9').then(function(){if(host.isConnected)w.SSMPDLabRad.render(host,{branches:list,close:close});},function(e){if(host.isConnected)host.firstChild.textContent=e.message;});}};
})(window,document);
