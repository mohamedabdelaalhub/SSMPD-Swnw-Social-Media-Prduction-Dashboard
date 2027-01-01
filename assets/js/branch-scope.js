/* «كل شاشة تتبع الفرع المختار» (owner 2026-12-10: «فيه خلط بين الفروع … المفروض لما بختار فرع لوحده تظهرلي تفاصيله لوحده»).
   The top-bar branch picker (branch-selector.js → window.SSMPDBranches + «ssmpd:branch-change») now scopes the clinic screens:
   - «خدمات الإقامة الداخلية» is visible only when a branch that has inpatient is picked, or «كل الفروع» that includes one. The server says which
     (inpatient_branches, owner 2026-12-29: another hospital or another clinic may come); until it answers: any branch that is not the default or the group office;
   - the outpatient screens whose data lives in the default branch only (Sono, حدائق الأهرام): «خدمات العيادات الخارجية»,
     «خزينة الاستقبال والحجوزات», «أرشيف المرضى» — with another branch picked they show a clear empty state (never Sono's data);
     with «كل الفروع» they show the data with a small «بيانات فرع: …» line. Nothing is removed (rule 11): hidden per branch only.
   Display scoping only — no RPC, no write. Until the branch context is known the last one seen on this device is used; when the real
   one differs, «ssmpd:branch-change» redraws the shell (app.js). */
(function(w,d){'use strict';
var ZAMZAM='b0000000-0000-4000-8000-000000000002',KEY='ssmpd_branch_scope_v1';
/* «أرشيف المرضى» left this list on 2026-12-10 (A7): the server now keeps each branch's archive apart (20261210410000), so the archive screen
   shows the picked branch's own patients (Zamzam: its own, still empty, archive) instead of a blanket empty state. */
var OUTPATIENT={reception_services:'لسه مفيش عيادات خارجية مسجّلة لـ',booking_cash:'لسه مفيش خزينة استقبال وحجوزات مسجّلة لـ',
  /* owner 2026-12-10 «الحاجات دي كلها المفروض ما تظهرش في زمزم» («كل فرع لوحده ف الليدز والشات بوت والاسعار» + contracts): until each gets
     its own branch column on the server (plan B), their data is Sono's — another branch picked shows a clear empty state instead */
  leads:'لسه مفيش ليدز مسجّلة لـ',contracting_entities:'لسه مفيش جهات تعاقد مسجّلة لـ',price_lists:'لسه مفيش لوائح أسعار وخدمات مسجّلة لـ',clinic_info:'لسه مفيش بيانات شات بوت مسجّلة لـ'};
var LIMITED={inpatient_services:hasInpatient,hospital_support:function(id){return !!support&&support.some(function(b){return b.id===id;});},lab_radiology:hasLab},hospitals=null,asking=null,support=null,askingSupport=null,labs=null,askingLabs=false,cases=null,askingCases=null,bills=null,askingBills=null,claims=null,askingClaims=null,parts=null,askingParts=null;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function me(){var A=w.SSMPDAuth;return A&&A.currentAdmin||null;}
function ctx(){var B=w.SSMPDBranches;return B&&B.context?B.context():null;}
function summary(c){if(!c||!Array.isArray(c.branches)||!c.branches.length)return null;var list=c.branches,id=c.active_branch_id||null;
  if(!id&&list.length===1)id=list[0].id;
  var b=id?list.find(function(x){return x.id===id;}):null,def=list.find(function(x){return x.is_default;})||null;
  return {all:!id,id:id,name:b?b.name_ar:'كل الفروع',isDefault:!!(b&&b.is_default),ids:list.map(function(x){return x.id;}),defaultName:def?def.name_ar:'',other:list.filter(function(x){return !x.is_default&&(x.kind||'branch')==='branch';}).map(function(x){return x.id;})};}
function hasInpatient(id,s){return (hospitals?hospitals.map(function(b){return b.id;}):s.other||[]).indexOf(id)>=0;}
/* asked once, and only when a branch other than the default is on screen: nothing changes for the default branch. null = the server does not have it yet */
function inpatient(){if(asking)return asking;var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||typeof c.rpc!=='function')return Promise.resolve(null);
  asking=Promise.resolve(c.rpc('inpatient_branches')).then(function(r){if(!r||r.error||!Array.isArray(r.data)){asking=null;return null;}hospitals=r.data;return hospitals;},function(){asking=null;return null;});return asking;}
function askInpatient(){var s=current(),R=w.SSMPDRoles;if(hospitals||!s||s.isDefault||!R||!R.hasAnyRole(me()||{},['super_admin','general_manager']))return;var was=tabAllowed('inpatient_services');
  inpatient().then(function(l){if(l&&tabAllowed('inpatient_services')!==was){try{w.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:s.id,scope:true}}));}catch(e){}}});}
/* «الخدمات المساندة» of a hospital (owner 2026-12-29): the server says which branches and services this account may open (hospital_home). Asked once, by any account,
   and only when a branch other than the default is on screen; no answer, or an empty one = the tab does not exist. */
function hospitalSupport(){if(askingSupport)return askingSupport;var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||typeof c.rpc!=='function')return Promise.resolve(null);
  askingSupport=Promise.resolve(c.rpc('hospital_home')).then(function(r){askingSupport=null;if(!r||r.error||!Array.isArray(r.data))return support;support=r.data;return support;},function(){askingSupport=null;return support;});return askingSupport;}
function askSupport(){var s=current();if(support||!s||s.isDefault||!me())return;hospitalSupport().then(function(l){if(!l||!l.length||!w.SSMPDHospitalSupport)return;w.SSMPDHospitalSupport.watch(l);
  if(tabAllowed('hospital_support')){try{w.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:s.id,scope:true}}));}catch(e){}}});}
/* «المعمل والأشعة»: the server alone says where it is on and for whom (lab_rad_branches). Until it answers, and when it is off, the tab does not exist */
function hasLab(id){return !!labs&&labs.some(function(b){return b.id===id;});}
function askLabs(){var c=w.SSMPDDb&&w.SSMPDDb.client;if(labs||askingLabs||!me()||!c||typeof c.rpc!=='function')return;askingLabs=true;
  Promise.resolve(c.rpc('lab_rad_branches')).then(function(r){askingLabs=false;if(!r||r.error||!Array.isArray(r.data))return;labs=r.data;var s=current();if(s&&tabAllowed('lab_radiology')){try{w.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:s.id,scope:true}}));}catch(e){}}},function(){askingLabs=false;});}
/* «ملفات الحالات» of a hospital (owner 2026-12-30): they open inside «خدمات الإقامة الداخلية». The server says where they are on and for whom (case_file_home); an account with a duty
   there gets the tab even when it is not a manager. Until it answers, and when it is off, nothing changes. */
function caseFiles(){if(askingCases)return askingCases;var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||typeof c.rpc!=='function')return Promise.resolve(cases||[]);
  askingCases=Promise.resolve(c.rpc('case_file_home')).then(function(r){askingCases=null;if(r&&!r.error&&Array.isArray(r.data))cases=r.data;return cases||[];},function(){askingCases=null;return cases||[];});return askingCases;}
function hasCases(){var s=current();return !!cases&&!!s&&cases.some(function(b){return s.all||s.id===b.id;});}
function askCases(){var s=current();if(cases||!s||s.isDefault||!me())return;caseFiles().then(function(l){var R=w.SSMPDRoles;if(!l.length||!hasCases()||R&&R.hasAnyRole(me()||{},['super_admin','general_manager']))return;/* a manager has the tab already */try{w.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:s.id,scope:true}}));}catch(e){}});}
/* «الخروج والفاتورة» of a hospital (owner 2027-01-01): the same way in as the case files (hospital_bill_home), with duties of its own: doctor, nursing, pharmacy, stores, reception, accounts, cash */
function leaving(){if(askingBills)return askingBills;var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||typeof c.rpc!=='function')return Promise.resolve(bills||[]);
  askingBills=Promise.resolve(c.rpc('hospital_bill_home')).then(function(r){askingBills=null;if(r&&!r.error&&Array.isArray(r.data))bills=r.data;return bills||[];},function(){askingBills=null;return bills||[];});return askingBills;}
function hasLeaving(){var s=current();return !!bills&&!!s&&bills.some(function(b){return s.all||s.id===b.id;});}
function askLeaving(){var s=current();if(bills||!s||s.isDefault||!me())return;leaving().then(function(l){var R=w.SSMPDRoles;if(!l.length||!hasLeaving()||R&&R.hasAnyRole(me()||{},['super_admin','general_manager']))return;try{w.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:s.id,scope:true}}));}catch(e){}});}
/* «الموافقات والمطالبات» of a hospital (owner 2027-01-01): the same way in (hospital_claims_home), for the office of medical approvals, patient accounts, the medical reviewer, the cash and who approves */
function payerClaims(){if(askingClaims)return askingClaims;var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||typeof c.rpc!=='function')return Promise.resolve(claims||[]);
  askingClaims=Promise.resolve(c.rpc('hospital_claims_home')).then(function(r){askingClaims=null;if(r&&!r.error&&Array.isArray(r.data))claims=r.data;return claims||[];},function(){askingClaims=null;return claims||[];});return askingClaims;}
function hasClaims(){var s=current();return !!claims&&!!s&&claims.some(function(b){return s.all||s.id===b.id;});}
function askClaims(){var s=current();if(claims||!s||s.isDefault||!me())return;payerClaims().then(function(l){var R=w.SSMPDRoles;if(!l.length||!hasClaims()||R&&R.hasAnyRole(me()||{},['super_admin','general_manager']))return;try{w.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:s.id,scope:true}}));}catch(e){}});}
/* the finance of a hospital in two parts (owner 2027-01-01): the server says where the split is on, and which screens of «حسابات المرضى» this person may open (hospital_finance_home). No answer, or off = the accounts as they were */
function askParts(){var s=current(),c=w.SSMPDDb&&w.SSMPDDb.client;if(parts||askingParts||!s||s.isDefault||!me()||!c||typeof c.rpc!=='function')return;
  askingParts=Promise.resolve(c.rpc('hospital_finance_home')).then(function(r){askingParts=null;if(!r||r.error||!Array.isArray(r.data))return;parts=r.data;if(financeParts()){try{w.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:s.id,scope:true}}));}catch(e){}}},function(){askingParts=null;});}
/* the hospital picked now, if its finance is split: { id, name, items }. «كل الفروع» = never: the two hospitals' and clinics' numbers stay as they are there */
function financeParts(){var s=current();return s&&!s.all&&parts&&parts.find(function(b){return b.id===s.id;})||null;}
function remembered(){try{var r=JSON.parse(localStorage.getItem(KEY)||'null'),a=me();return r&&a&&r.owner===a.id?r.s:null;}catch(e){return null;}}
function remember(s){try{var a=me();if(a&&s)localStorage.setItem(KEY,JSON.stringify({owner:a.id,s:s}));}catch(e){}}
/* the selection now: the loaded context, else the last one on this device, else null (unknown → behave as before) */
function current(){return summary(ctx())||remembered();}
function sameView(a,b){return JSON.stringify(a&&[a.all,a.id,a.isDefault,a.ids,a.other])===JSON.stringify(b&&[b.all,b.id,b.isDefault,b.ids,b.other]);}
/* «ألوان زمزم» (owner 2026-12-10 «وعايز اميز شاشات زمزم بألوان زمزم»): body.branch-zamzam + the Zamzam name in the header while Zamzam is picked */
function isZamzam(){var s=current();return !!(s&&!s.all&&s.id===ZAMZAM);}
function brandName(){return isZamzam()?'مستشفى زمزم التخصصي — شبرا الخيمة':null;}
/* «الايقونات في زمزم بلاش الأزرق» (owner 2026-12-10): modules hard-code blue, so while Zamzam is picked every
   element (SVG parts included) whose computed stroke / fill / colour / background / border is blue (hue 200–250°, saturated — purple / teal / red / green untouched) gets the
   darker Zamzam teal inline (!important), marked data-zz-ic so switching back to Sono restores it. New icons are caught by a throttled
   MutationObserver that only runs while Zamzam is on. */
var PROPS=['stroke','fill','color','background-color','border-top-color','border-right-color','border-bottom-color','border-left-color','outline-color'];
function isBlue(v){var m=String(v).match(/rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?/);if(!m)return false;if(m[4]!=null&&+m[4]<0.05)return false;
  var r=m[1]/255,g=m[2]/255,b=m[3]/255,mx=Math.max(r,g,b),mn=Math.min(r,g,b),c=mx-mn;if(c<0.25||mx!==b)return false;
  var h=60*(((r-g)/c)+4);return h>=200&&h<=250;}
function blueGradient(v){if(!v||v==='none')return false;var all=String(v).match(/rgba?\([^)]*\)/g)||[];return all.some(isBlue);}
/* a blue colour → the same-alpha Zamzam teal: light blues → #037C84, dark blues → #026A71 (white text on both ≥ 4.98:1); a faint
   blue wash (alpha 0.06) stays a faint teal wash — never a solid fill */
function teal(v){var m=String(v).match(/rgba?\((\d+),\s*(\d+),\s*(\d+)(?:,\s*([\d.]+))?/);if(!m)return v;var a=m[4]==null?1:+m[4],dark=(+m[1]*0.2126+(+m[2])*0.7152+(+m[3])*0.0722)<60;
  var c=dark?'2, 106, 113':'3, 124, 132';return a<1?'rgba('+c+', '+a+')':'rgb('+c+')';}
/* owner follow-up «بلاش الأزرق» (2026-12-10): not only icons — any element whose colour / background / border / gradient is blue
   (the home hero gradient, navy-blue card titles, hard-coded blue primary buttons) takes the Zamzam teal, alpha kept.
   Orange CTAs are not blue → untouched. */
function recolorEl(el){var cs=w.getComputedStyle(el),done=[];
  PROPS.forEach(function(p){var v=cs.getPropertyValue(p);if(isBlue(v)){el.style.setProperty(p,teal(v),'important');done.push(p);}});
  var bi=cs.getPropertyValue('background-image');if(blueGradient(bi)){el.style.setProperty('background-image',bi.replace(/rgba?\([^)]*\)/g,function(c){return isBlue(c)?teal(c):c;}),'important');done.push('background-image');}
  if(done.length)el.setAttribute('data-zz-ic',((el.getAttribute('data-zz-ic')||'')+' '+done.join(' ')).trim());}
function recolor(root){if(!isZamzam()||!root||!root.querySelectorAll)return;var list=[].slice.call(root.querySelectorAll('*'));if(root.nodeType===1&&root!==d.body)list.push(root);
  list.forEach(function(el){if(!el.hasAttribute('data-zz-ic'))recolorEl(el);});}
function uncolor(){d.querySelectorAll('[data-zz-ic]').forEach(function(el){el.getAttribute('data-zz-ic').split(' ').forEach(function(p){if(p)el.style.removeProperty(p);});el.removeAttribute('data-zz-ic');});}
var mo=null,moT=null,moQ=[];function watchIcons(on){if(!on){if(mo){mo.disconnect();mo=null;}uncolor();return;}
  if(!mo&&typeof MutationObserver!=='undefined'&&d.body){mo=new MutationObserver(function(ms){ms.forEach(function(m){if(m.type==='attributes'){if(m.target.nodeType===1)moQ.push(m.target);return;}[].forEach.call(m.addedNodes,function(n){if(n.nodeType===1)moQ.push(n);});});
    if(moT)return;moT=setTimeout(function(){moT=null;var q=moQ;moQ=[];q.forEach(function(n){if(!n.isConnected)return;recolorEl(n);recolor(n);});},120);});mo.observe(d.body,{childList:true,subtree:true,attributes:true,attributeFilter:['class','aria-current','aria-pressed','aria-selected']});}
  recolor(d.body);}
function theme(){if(!d.body)return;var z=isZamzam();d.body.classList.toggle('branch-zamzam',z);watchIcons(z);}
/* a branch-limited tab: shown only when that branch is picked, or «كل الفروع» includes it. Unknown selection → hidden. */
function tabAllowed(tab){var has=LIMITED[tab];if(!has)return true;var s=current();if(!s)return false;return s.all?s.ids.some(function(id){return has(id,s);}):has(s.id,s);}
/* an outpatient screen with another branch picked → the empty-state text; else null */
function blocked(tab){if(!OUTPATIENT[tab])return null;var s=current();if(!s||s.all||s.isDefault)return null;return {text:OUTPATIENT[tab]+s.name+'.',name:s.name,def:s.defaultName};}
function css(){if(d.getElementById('bsc-css'))return;var s=d.createElement('style');s.id='bsc-css';s.textContent=
 '.bsc-wrap{max-width:760px;margin:16px auto;padding:0 16px;box-sizing:border-box}'+
 '.bsc-card{background:#fff;border:1px solid rgba(15,54,157,.14);border-radius:16px;padding:20px;box-shadow:0 6px 22px rgba(22,33,46,.06)}'+
 '.bsc-head{display:flex;align-items:flex-start;justify-content:space-between;gap:12px}.bsc-card h2{margin:0;font-size:1.15rem;line-height:1.6;color:var(--c-primary,#0F369D);overflow-wrap:anywhere}'+
 '.bsc-x{flex:0 0 auto;width:40px;height:40px;border-radius:50%;border:1px solid rgba(15,54,157,.2);background:#fff;color:#16212E;font-size:1.2rem;line-height:1;cursor:pointer}'+
 '.bsc-card p{margin:10px 0 0;color:#16212E;line-height:1.8}.bsc-card .bsc-hint{color:#4A5261;font-size:.95rem}'+
 '.bsc-badge{display:inline-block;margin-inline-start:6px;padding:1px 8px;border-radius:999px;background:#E6F6F7;color:#026A71;font-size:11px;font-weight:700;vertical-align:middle}'+
 '.bsc-note{margin:8px 16px 0;padding:6px 12px;border-radius:999px;background:#F6F7F9;color:#4A5261;font-size:13px;display:inline-block}';d.head.appendChild(s);}
function close(){var B=w.SSMPDBackNav;if(B&&B.canBack&&B.canBack()&&B.back())return;if(w.SSMPDGotoTab)w.SSMPDGotoTab('home');}
function empty(container,tab,b){css();var title=(w.SSMPDUITitles&&w.SSMPDUITitles.label?w.SSMPDUITitles.label(tab,me()):'')||'';
  container.innerHTML='<section class="bsc-wrap" data-branch-empty="'+esc(tab)+'"><div class="bsc-card"><div class="bsc-head"><h2>'+esc(title)+' — '+esc(b.name)+'</h2>'+
   '<button type="button" class="bsc-x" data-bsc-close aria-label="قفل" title="قفل">✕</button></div><p>'+esc(b.text)+'</p>'+
   (b.def?'<p class="bsc-hint">بيانات «'+esc(b.def)+'» بتظهر لما تختاره من «الفرع» فوق.</p>':'')+'</div></section>';
  container.querySelector('[data-bsc-close]').onclick=close;}
function wrap(obj,tab){if(!obj||typeof obj.render!=='function'||obj.render.__branchScope)return;var orig=obj.render;
  obj.render=function(container){var self=this,args=arguments,s=current();
    var b=blocked(tab);if(b){empty(container,tab,b);return;}
    if(container&&container.closest&&container.closest('[data-branch-host]'))return orig.apply(self,args);/* an in-place refresh (today-operations-display) */
    if(s&&s.all&&s.ids.length>1&&s.defaultName){css();container.innerHTML='<div class="bsc-note" data-branch-note>📍 بيانات فرع: '+esc(s.defaultName)+'</div><div data-branch-host></div>';
      return orig.apply(self,[container.querySelector('[data-branch-host]')].concat([].slice.call(args,1)));}
    return orig.apply(self,args);};obj.render.__branchScope=true;}
function wrapAll(){wrap(w.SSMPDReception,'reception_services');wrap(w.SSMPDBookingCash,'booking_cash');wrap(w.SSMPDRenderLeads,'leads');wrap(w.SSMPDRenderContractingEntities,'contracting_entities');wrap(w.SSMPDPriceLists,'price_lists');wrap(w.SSMPDRenderClinicInfo,'clinic_info');}
/* the owner with «كل الفروع» sees both archives: a small badge with the branch of every patient that is not the default branch */
function patientBadge(p){var c=ctx(),s=current();if(!p||!c||!s||!s.all||!p.branch_id)return '';var b=(c.branches||[]).find(function(x){return x.id===p.branch_id;});
  if(!b||b.is_default)return '';return ' <span class="bsc-badge" data-branch-badge title="الفرع">'+esc(b.name_ar)+'</span>';}
/* when the real context arrives (or changes elsewhere) and the view it implies differs from what the screen was drawn with → redraw */
var shown=null;function settle(){var s=summary(ctx());if(!s)return;var before=shown||remembered();remember(s);shown=s;askInpatient();askSupport();askLabs();askCases();askLeaving();askClaims();askParts();
  theme();if(!sameView(before,s)){try{w.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:s.id,scope:true}}));}catch(e){}}}
function start(){wrapAll();theme();var B=w.SSMPDBranches;if(!B||!B.load||!me())return;B.load().then(settle,function(){});}
w.addEventListener('ssmpd:branch-change',function(e){if(e&&e.detail&&e.detail.scope)return;var s=summary(ctx());if(s){remember(s);shown=s;askInpatient();askSupport();askLabs();askCases();askLeaving();askClaims();askParts();}theme();});
wrapAll();if(d.body)theme();else d.addEventListener('DOMContentLoaded',theme);
w.SSMPDBranchScope={inpatient:inpatient,hospitalSupport:hospitalSupport,caseFiles:caseFiles,hasCases:hasCases,leaving:leaving,hasLeaving:hasLeaving,payerClaims:payerClaims,hasClaims:hasClaims,financeParts:financeParts,labs:function(){return labs||[];},patientBadge:patientBadge,isBlue:isBlue,blueGradient:blueGradient,recolor:recolor,brandName:brandName,isZamzam:isZamzam,theme:theme,current:current,tabAllowed:tabAllowed,blocked:blocked,start:start,wrapAll:wrapAll,ZAMZAM:ZAMZAM};
})(window,document);
