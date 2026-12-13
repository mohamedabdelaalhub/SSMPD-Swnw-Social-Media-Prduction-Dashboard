/* RCM phase 1c + 1d — «موافقات التأمين والأعمار» in «الحسابات» (owner 2026-12-13, mock-ups docs/RCM-PHASE1-MOCKS.md screens 3 + 4,
   decisions 2026-12-13-rcm-p1-q1…q11; server 20261213100000: public.clinic_finance_approval_cases, public.clinic_reception_approval,
   public.clinic_finance_patient_bank_command). Accounting tab 'approval-cases' (layer on SSMPDFinanceControls, like finance-drawer-float.js).
   ONE screen, role-aware (the server refuses everything else anyway):
     tiles (temporary cash waiting, waiting confirmation, waiting approval, waiting bank transfer, late approvals), a search box
     (file no / entity / approval no / service), chips: «مستنية اعتمادك» (FM / super) · 0–7 · 8–12 · 13–15 · أكتر من 15 · اتقفلت;
     every row: file no (never the name), service, entity, status badge, the day counter + bucket, 🔔 from day 7 (accountant) / day 12 (FM),
     the temporary cash, ROLE + NAME of who recorded / confirmed / approved.
     • «تأكيد» / «رفض» — accountant / FM / pre-auth officer, never the recorder.
     • «تفاصيل» → the approval data, the calculation step by step, the posting in plain words, the doctor note, the patient's bank account
       MASKED. «اعتماد» / «رفض» (reason) for the financial manager / super admin. A request the FM himself confirmed shows in his list
       read-only, WITHOUT a details button, with «محوّل للسوبر أدمن لأنك أنت اللي أكّدت» (owner 2026-12-13).
     • «سجّل التحويل البنكي» (refund approved) → the saved account (searchable, masked: bank + ****last4 + relationship) or «حساب جديد»
       (holder / bank / account no / IBAN checked / relationship — mandatory, not family-only) which waits for a second person; amount
       read-only; transfer reference + date; the line «المستفيد لازم يكون متضاف في تطبيق البنك — المدير المالي بيضيفه أول مرة» (flow A, q11).
     • «طباعة إشعار الرد» on the official paper (swnw-print.js, rule 7) — «حساب ينتهي بـ ****1234» only.
     • «حسابات المرضى البنكية»: pending accounts «اعتماد» / «رفض» (another person), «إظهار» the full number = financial manager / super
       admin only (reason, logged) — the accountant sees it masked (q9).
   ✕ / «← رجوع» in every window (rule 10); Latin digits (rule 8); the account picker has a typed search (rule 12). */
(function(w,d){'use strict';var prior=w.SSMPDFinanceControls;if(w.SSMPDFinanceApprovalCases)return;
var STATUS={cash_temporary:['دفع مؤقت — الموافقة مستنية','#F15A22'],recorded:['الموافقة اتسجّلت — مستنية تأكيد','#98A2B3'],confirmed:['اتأكدت — مستنية اعتماد المدير المالي','#98A2B3'],
 approved:['اتحوّلت للجهة','var(--c-positive,#00B0BD)'],rejected_cash:['الجهة رفضت — كاش','#D0402A'],late_rejected:['موافقة متأخرة — مرفوضة','#D0402A'],
 refund_requested:['طلب رد الفرق — مستني الاعتماد','#98A2B3'],refund_approved:['اتعتمد — مستني التحويل البنكي','#F15A22'],refunded:['اترد من البنك','var(--c-positive,#00B0BD)'],
 credit_kept:['الفرق رصيد للمريض','var(--c-positive,#00B0BD)'],cancelled:['اتلغت','#98A2B3']};
var REL=[['self','نفسه'],['spouse','زوج / زوجة'],['parent','أب / أم'],['child','ابن / بنت'],['sibling','أخ / أخت'],['relative','قريب'],['friend','صديق'],['employer','صاحب العمل'],['sponsor','كفيل'],['other','أخرى (اكتبها)']];
var OPEN=['cash_temporary','recorded','confirmed','refund_requested','refund_approved'],CLOSED=['rejected_cash','late_rejected','refunded','credit_kept','cancelled','approved'];
var HK_CSS='.calm-hk .hk-side .hk-s{grid-column:auto} .calm-hk{display:grid;grid-template-columns:minmax(0,5fr) minmax(0,7fr);background:#fff;border-radius:20px;box-shadow:0 1px 2px rgba(22,33,46,.04),0 12px 32px rgba(22,33,46,.06);overflow:hidden;font-variant-numeric:tabular-nums;min-width:0} .calm-hk .hk-main{padding:20px;display:grid;gap:6px;align-content:start;border-inline-end:1px solid #E9ECF1;min-width:0} .calm-hk .hk-l{font-size:13px;color:#4A5261;display:flex;align-items:center;gap:8px}.calm-hk .hk-l i{width:8px;height:8px;border-radius:50%;background:var(--hk);flex:none} .calm-hk .hk-n{display:flex;align-items:baseline;gap:8px;min-width:0}.calm-hk .hk-n b{font-size:clamp(28px,3vw,40px);line-height:1.15;color:#16212E;font-weight:700;white-space:nowrap}.calm-hk .hk-n em{font-style:normal;font-size:14px;color:#8A919C} .calm-hk .hk-main.zero .hk-n b{color:#8A919C} .calm-hk .hk-chip{justify-self:start;display:inline-flex;gap:6px;align-items:center;min-height:26px;padding:2px 10px;border-radius:999px;font-size:12px;font-weight:700;background:#F6F7F9;color:#4A5261} .calm-hk .hk-chip.ok{background:#E0F5F7;color:#00737B}.calm-hk .hk-chip.warn{background:#FEF1EB;color:#B8410F}.calm-hk .hk-chip.bad{background:#FBEDEA;color:#D0402A} .calm-hk .hk-bar{display:flex;height:10px;border-radius:999px;overflow:hidden;background:#F1F3F6;margin-top:6px}.calm-hk .hk-bar span{display:block;height:100%} .calm-hk .hk-key{display:flex;flex-wrap:wrap;gap:4px 12px;font-size:12px;color:#4A5261}.calm-hk .hk-key span{display:inline-flex;align-items:center;gap:6px}.calm-hk .hk-key i{width:8px;height:8px;border-radius:2px;flex:none} .calm-hk .hk-foot{font-size:12px;color:#8A919C;line-height:1.6} .calm-hk .hk-side{display:grid;grid-template-columns:repeat(2,minmax(0,1fr))} .calm-hk .hk-s{padding:16px 20px;display:grid;gap:2px;align-content:center;justify-items:center;text-align:center;border-bottom:1px solid #F1F3F6;min-width:0} .calm-hk .hk-s:nth-child(odd){border-inline-end:1px solid #F1F3F6}.calm-hk .hk-s:nth-last-child(-n+2){border-bottom:0} .calm-hk .hk-sl{font-size:12px;color:#8A919C}.calm-hk .hk-s b{font-size:20px;color:#16212E;line-height:1.3;white-space:nowrap}.calm-hk .hk-s b em{font-style:normal;font-size:12px;color:#8A919C;font-weight:400;margin-inline-start:4px} .calm-hk .hk-s small{font-size:12px;color:#4A5261;line-height:1.6} .calm-hk .hk-s.pos b{color:var(--c-positive,#00B0BD)}.calm-hk .hk-s.neg b{color:#D0402A}.calm-hk .hk-s.warn b{color:#B8410F}.calm-hk .hk-s.zero b{color:#8A919C} @media (max-width:760px){.calm-hk{grid-template-columns:minmax(0,1fr)}.calm-hk .hk-main{border-inline-end:0;border-bottom:1px solid #E9ECF1;padding:16px}.calm-hk .hk-n b{font-size:32px}.calm-hk .hk-s{padding:12px}.calm-hk .hk-s b{font-size:17px}}';
var CSS=HK_CSS+'.fac{display:grid;gap:10px;min-width:0}.fac{gap:14px}.fac-kpis.dav2-kpis{grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:14px}.fac-kpi{min-width:0}.fac-kpi b{font-size:24px;white-space:nowrap}.fac-kpi:first-child b{font-size:22px}.fac-kpi.neg b{color:#D0402A}.fac-kpi small bdi{font-weight:700}'+
 '@media (max-width:760px){.fac-kpis.dav2-kpis{grid-template-columns:repeat(2,minmax(0,1fr))}.fac-kpi:last-child{grid-column:1/-1}.fac-kpi b{font-size:20px}.fac-kpi:first-child b{font-size:19px}}'+
 '.fac-bar.dav2-bar input{flex:1 1 220px}.fac-chips.dav2-chips{flex-wrap:wrap}@media (max-width:760px){.fac-chips.dav2-chips{flex-wrap:wrap}}'+
 '.fac-empty-card{background:#fff;border:1px solid #e6eaf2;border-radius:16px;padding:28px 16px;display:grid;justify-items:center;gap:6px;text-align:center}.fac-empty-card b{font-size:16px;color:#16212E}.fac-empty-card small{font-size:13px;color:#6b7587;max-width:460px;line-height:1.7}'+
 '.fc-filters.fc-fac-off{display:none!important}.fac[data-none] .fac-bar,.fac[data-none] .fac-chips{display:none!important}'+
 '.fac-empty-ic{width:44px;height:44px;border-radius:50%;display:grid;place-items:center;background:#EAF0FF;color:#0F369D;margin-bottom:4px}'+
 '.fac-list{display:grid;gap:14px}.fac-row{border:1px solid #e6eaf2;border-radius:16px;padding:14px 16px;background:#fff;display:grid;gap:8px}.fac-row p,.fac-row .fac-who{margin:0}.fac-row>div:nth-child(2){font-size:14px}.fac-row .fac-acts{padding-top:4px}.fac-row-h{display:flex;flex-wrap:wrap;gap:6px 10px;align-items:center;justify-content:space-between}'+
 '.fac-badge{display:inline-block;color:#fff;border-radius:999px;padding:3px 10px;font-size:12px;font-weight:700}.fac-cnt{font-size:12.5px;border-radius:999px;padding:2px 9px;background:#F2F4F7;color:#475467}.fac-cnt.o{background:#FFF1EA;color:#B8430F}.fac-cnt.r{background:#FDECEA;color:#B42318;font-weight:700}'+
 '.fac-who{font-size:12px;color:#5b6577;line-height:1.7}.fac-acts{display:flex;flex-wrap:wrap;gap:8px}.fac-acts .btn{font-size:13px}.fac-note{font-size:12.5px;color:#5b6577;margin:0;line-height:1.7}.fac-ro{font-size:12.5px;color:#B8430F;margin:0}'+
 '.fac-empty{padding:18px;text-align:center;color:#5b6577;background:#F6F8FC;border-radius:12px}.fac-h3{margin:8px 0 0;font-size:15px}'+
 '.facm-back{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:2100;padding:12px}.facm{background:#fff;border-radius:16px;width:min(560px,100%);max-height:92vh;overflow:auto;box-shadow:0 18px 48px rgba(0,0,0,.25)}'+
 '.facm-h{display:flex;align-items:center;gap:8px;padding:12px 14px;border-bottom:1px solid #E4E9F2;position:sticky;top:0;background:#fff;z-index:1}.facm-h h3{margin:0;font-size:16px;flex:1}.facm-x{border:0;background:#F1F4F9;border-radius:10px;width:36px;height:36px;font-size:18px;cursor:pointer}'+
 '.facm-b{padding:12px 14px;display:grid;gap:10px}.facm-sec{border:1px solid #E4E9F2;border-radius:12px;padding:10px 12px;display:grid;gap:6px}.facm-sec h4{margin:0;font-size:14px;color:#0F369D}.facm-kv{display:grid;grid-template-columns:1fr auto;gap:4px 10px;font-size:13px}'+
 '.facm-f{display:grid;gap:8px;min-width:0}.facm-f label{display:grid;gap:4px;font-size:13px;min-width:0}.facm-f input,.facm-f select,.facm-f textarea{width:100%;box-sizing:border-box;min-width:0}.facm,.facm-b{min-width:0;overflow-x:hidden}.fac-row bdi,.fac-note bdi{white-space:nowrap}.facm-f input,.facm-f select,.facm-f textarea{font:inherit;padding:8px 10px;border:1px solid #CBD5E1;border-radius:10px}.facm-err{color:#B42318;font-size:13px;margin:0}.facm-foot{display:flex;flex-wrap:wrap;gap:8px}'+
 '.facm [hidden],.fac [hidden]{display:none!important}.facm-lock{font-size:12px;background:#F2F4F7;border-radius:8px;padding:6px 9px;color:#475467}';
var state={rows:[],summary:{},chip:'all',q:'',me:null};
function css(){if(d.getElementById('fac-css'))return;var s=d.createElement('style');s.id='fac-css';s.textContent=CSS;(d.head||d.documentElement).appendChild(s);}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return w.SSMPDMoney?w.SSMPDMoney.format(n,{unit:'ج.م'}):String(n);}
function day(iso){if(!iso)return '';try{return new Date(String(iso).length===10?iso+'T12:00:00':iso).toLocaleDateString('ar-EG-u-nu-latn',{day:'numeric',month:'long'});}catch(_){return iso;}}
function today(){try{return new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'});}catch(_){return new Date().toISOString().slice(0,10);}}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function uuid(){return (w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():String(Date.now())+Math.random().toString(16).slice(2);}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function call(fn,args){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc(fn,args)).then(function(r){if(r&&r.error)throw r.error;return r&&r.data;});}
function rolesOf(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;var l=R&&R.rolesOf&&a?R.rolesOf(a):[];if(a&&a.role&&l.indexOf(a.role)<0)l=l.concat([a.role]);return l;}
function has(r){return rolesOf().indexOf(r)>=0;}
function isFM(){return has('financial_manager');}function isSuper(){return has('super_admin');}function isAcc(){return has('accountant');}
function canDecide(){return isFM()||isSuper();}
function canBank(){return isAcc()||isFM()||isSuper();}
function canReveal(){return isFM()||isSuper();}
function allowed(){return isAcc()||isFM()||isSuper()||has('general_manager')||has('rcm_preauth_officer');}
function decide(ws,payload){return call('clinic_reception_approval',{p_workspace:ws,p_action:'decide',p_payload:payload,p_token:uuid()});}
function act(ws,action,payload){return call('clinic_reception_approval',{p_workspace:ws,p_action:action,p_payload:payload,p_token:uuid()});}
function bank(action,payload){return call('clinic_finance_patient_bank_command',{p_action:action,p_payload:payload||{}});}
/* ---------- the list */
function cnt(r){if(!r.performed_on)return '';var p=+r.days_passed,cls=p>=12?'r':p>=7?'o':'';var bell=(isAcc()&&r.alert_accountant)||((isFM()||isSuper())&&r.alert_fm)?' 🔔':'';
 if(r.status==='late_rejected'||(r.deadline_passed&&['cash_temporary','recorded'].indexOf(r.status)>=0))return '<span class="fac-cnt r" data-fac-cnt="r">المهلة خلصت'+bell+'</span>';
 if(OPEN.slice(0,3).indexOf(r.status)<0)return '<span class="fac-cnt"><bdi dir="ltr">'+esc(String(r.bucket||'').replace('-','–'))+'</bdi> يوم</span>';
 return '<span class="fac-cnt '+cls+'" data-fac-cnt="'+(cls||'g')+'">باقي '+Math.max(0,+r.days_left)+' يوم (<bdi dir="ltr">'+esc(String(r.bucket||'').replace('-','–'))+'</bdi>)'+bell+'</span>';}
function who(r){var x=[];if(r.recorded)x.push('سجّل: '+esc(r.recorded.role_label)+' — '+esc(r.recorded.name));if(r.confirmed)x.push('أكّد: '+esc(r.confirmed.role_label)+' — '+esc(r.confirmed.name));
 if(r.approved)x.push('اعتمد: '+esc(r.approved.role_label)+' — '+esc(r.approved.name));if(r.last_refund&&r.last_refund.requested_by)x.push('طلب الرد: استقبال — '+esc(r.last_refund.requested_by));
 return x.length?'<p class="fac-who">'+x.join(' · ')+'</p>':'';}
function pendingForMe(r){return !!r.pending_request&&!r.hide_details&&!(r.recorded&&r.recorded.me)&&!(r.confirmed&&r.confirmed.me)&&(r.routed_to_super?isSuper():canDecide());}
function rowActs(r){var a=[];
 if(r.status==='recorded'&&r.can_confirm)a.push('<button type="button" class="btn btn-primary" data-fac="confirm" data-id="'+esc(r.id)+'">تأكيد الموافقة</button><button type="button" class="btn" data-fac="reject" data-id="'+esc(r.id)+'">رفض</button>');
 if(r.status==='recorded'&&!r.can_confirm&&r.recorded&&r.recorded.me)a.push('<p class="fac-note">لازم شخص تاني يراجع الموافقة دي</p>');
 if(!r.hide_details)a.push('<button type="button" class="btn" data-fac="details" data-id="'+esc(r.id)+'">تفاصيل</button>');
 if(r.status==='refund_approved'&&canBank()&&!(r.last_refund&&r.last_refund.approved_by_me))a.push('<button type="button" class="btn btn-primary" data-fac="transfer" data-id="'+esc(r.id)+'">سجّل التحويل البنكي</button>');
 if(r.last_refund&&r.last_refund.status==='paid')a.push('<button type="button" class="btn" data-fac="print" data-id="'+esc(r.id)+'">طباعة إشعار الرد</button>');
 return a.length?'<div class="fac-acts">'+a.join('')+'</div>':'';}
function row(r){var s=STATUS[r.status]||[r.status,'#98A2B3'];var kindTag=r.pending_request?(r.pending_request.kind==='approval_refund'?' · <b>رد الفرق</b>':' · <b>اعتماد تحويل</b>'):'';
 return '<article class="fac-row" data-fac-row="'+esc(r.id)+'"><div class="fac-row-h"><span class="fac-badge" style="background:'+s[1]+'">'+esc(s[0])+'</span>'+cnt(r)+'</div>'+
  '<div>ملف <bdi dir="ltr">'+esc(r.file_no||'—')+'</bdi> · <b>'+esc(r.service||'')+'</b> · '+esc(r.entity_name||'')+kindTag+' <small class="fac-note"><bdi dir="ltr">'+esc(r.case_no||'')+'</bdi></small></div>'+
  (r.temp_paid!=null?'<div class="fac-note">المدفوع مؤقتاً '+money(r.temp_paid)+(r.patient_share!=null?' · حصة المريض '+money(r.patient_share):'')+(+r.credit_remaining>0?' · متاح للرد '+money(r.credit_remaining):'')+
   (r.last_refund&&['pending','approved'].indexOf(r.last_refund.status)>=0?' · طلب رد '+money(r.last_refund.amount):'')+'</div>':'')+
  who(r)+(r.fm_readonly_note?'<p class="fac-ro" data-fac-routed>'+esc(r.fm_readonly_note)+'</p>':'')+rowActs(r)+'</article>';}
function filtered(){var q=norm(state.q);return state.rows.filter(function(r){
  if(state.chip==='mine'&&!pendingForMe(r))return false;
  if(state.chip==='closed'&&CLOSED.indexOf(r.status)<0)return false;
  if(['0-7','8-12','13-15','15+'].indexOf(state.chip)>=0&&r.bucket!==state.chip)return false;
  if(!q)return true;return norm([r.file_no,r.entity_name,r.auth_ref,r.service,r.case_no].join(' ')).indexOf(q)>=0;});}
function norm(v){return String(v||'').replace(/[ً-ٰٟ]/g,'').replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[٠-٩]/g,function(c){return '٠١٢٣٤٥٦٧٨٩'.indexOf(c);}).toLowerCase().trim();}
/* owner 2026-12-13 (live screenshots): the «حساب الأطباء» look (dav2-kpi: label, big number, small line) — the amount alone in the big line so
   it never leaves the tile, the count under it; zero = grey. */
/* «رقم رئيسي + أرقام مساعدة» (owner 2026-12-13 «ابني الخمسة», mock-ups docs/ui-references/mockups/20261213-kpi-hero @d605099): one hero number
   (the answer) + 4 supporting numbers that explain it (count behind it, split, rate). Swnw Calm; the supporting cells are centred (owner). */
function hk(o){var tot=(o.bar||[]).reduce(function(s,p){return s+Math.max(0,Number(p[1])||0);},0);
 var bar=tot>0?'<div class="hk-bar" role="img" aria-label="'+o.bar.map(function(p){return p[0]+' '+p[1];}).join('، ')+'">'+o.bar.map(function(p){var v=Math.max(0,Number(p[1])||0);return v?'<span style="width:'+(v*100/tot).toFixed(2)+'%;background:'+p[2]+'"></span>':'';}).join('')+'</div><div class="hk-key">'+o.bar.map(function(p){return '<span><i style="background:'+p[2]+'"></i>'+p[0]+' <bdi dir="ltr">'+Number(p[1]||0).toLocaleString('en-US')+'</bdi></span>';}).join('')+'</div>':'';
 return '<div class="calm-hk'+(o.cls?' '+o.cls:'')+'"'+(o.attr||'')+' style="--hk:'+(o.c||'#0F369D')+'"><div class="hk-main'+(o.mainCls?' '+o.mainCls:'')+(o.zero?' zero':'')+'"><span class="hk-l"><i></i>'+o.label+'</span><div class="hk-n"><b dir="ltr">'+o.n+'</b>'+(o.u?' <em>'+o.u+'</em>':'')+'</div>'+
  (o.chip?'<small class="hk-chip '+(o.chipc||'')+'">'+o.chip+'</small>':'')+bar+(o.foot?'<span class="hk-foot">'+o.foot+'</span>':'')+'</div><div class="hk-side">'+
  (o.side||[]).map(function(s){return '<div class="hk-s'+(s.cls?' '+s.cls:'')+(s.c?' '+s.c:'')+(s.zero?' zero':'')+'"'+(s.attr||'')+'><span class="hk-sl">'+s.l+'</span><b dir="ltr">'+s.n+(s.u?' <em>'+s.u+'</em>':'')+'</b><small>'+(s.s||'')+'</small></div>';}).join('')+'</div></div>';}
function chipCount(k){var keep=state.chip,q=state.q;state.chip=k;state.q='';var v=filtered().length;state.chip=keep;state.q=q;return v;}
function oldestDays(){var t=new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'}),best=null;(state.rows||[]).forEach(function(r){if(r.status!=='cash_temporary'||!r.performed_on)return;var d=Math.round((Date.parse(t)-Date.parse(String(r.performed_on).slice(0,10)))/864e5);if(d>=0&&(best===null||d>best))best=d;});return best;}
function tiles(s){var n=function(v){return Number(v||0);},cnt=function(v){return '<bdi dir="ltr">'+n(v).toLocaleString('en-US')+'</bdi>';},old=oldestDays();
 var B=function(x){return '<bdi dir="ltr">'+x+'</bdi>';},b07=chipCount('0-7'),b812=chipCount('8-12'),b1315=chipCount('13-15');
 var side=function(l,v,sub,c){return {l:l,n:cnt(v),s:sub,c:n(v)?c:'',zero:!n(v),cls:'fac-kpi'+(n(v)?'':' zero')};};
 return hk({cls:'fac-tiles fac-hk',mainCls:'fac-kpi fac-hero'+(n(s.temp_waiting_count)?' wait':' zero'),zero:!n(s.temp_waiting_count),c:'#F15A22',label:'كاش مؤقت مستني الموافقة',n:esc(money(n(s.temp_waiting_total))).replace(/\s*ج\.م$/,''),u:'ج.م',
   chip:cnt(s.temp_waiting_count)+' حالة'+(old!==null&&n(s.temp_waiting_count)?' · أقدمها من '+cnt(old)+' يوم':''),chipc:n(s.temp_waiting_count)?'warn':'',
   bar:[['مستني الموافقة',n(s.temp_waiting_count),'#F15A22'],['مستنية تأكيد',n(s.waiting_confirm),'#98A2B3'],['مستنية اعتماد',n(s.waiting_approval),'#5B3E96'],['عايزة تحويل',n(s.waiting_transfer),'#0F369D']],
   foot:'من يوم تنفيذ الخدمة: '+B('0–7')+' يوم '+cnt(b07)+' · '+B('8–12')+' يوم '+cnt(b812)+' · '+B('13–15')+' يوم '+cnt(b1315),
   side:[side('مستنية تأكيد',s.waiting_confirm,'المحاسب يأكّد','warn'),side('مستنية اعتماد',s.waiting_approval,'المدير المالي',''),side('عايزة تحويل بنكي',s.waiting_transfer,'رد فرق اتعتمد','warn'),side('موافقات متأخرة',s.late_rejected,'بعد 15 يوم — مرفوضة','neg')]});}
function chips(){var B=function(x){return '<bdi dir="ltr">'+x+'</bdi>';},c=[['all','الكل'],['0-7',B('0–7')+' يوم'],['8-12',B('8–12')+' يوم'],['13-15',B('13–15')+' يوم (قرّبت تنتهي)'],['15+','أكتر من 15 يوم'],['closed','اتقفلت']];if(canDecide())c.splice(1,0,['mine','مستنية اعتمادك']);
 var keep=state.chip,q=state.q,num=function(k){state.chip=k;state.q='';var v=filtered().length;state.chip=keep;state.q=q;return v;};
 return '<div class="dav2-chips fac-chips" role="group" aria-label="فلترة">'+c.map(function(x){return '<button type="button" class="dav2-chip fc-chip'+(state.chip===x[0]?' active':'')+'" data-fac-chip="'+x[0]+'" aria-pressed="'+(state.chip===x[0])+'">'+x[1]+' <bdi dir="ltr">'+num(x[0])+'</bdi></button>';}).join('')+'</div>';}
function paintList(box){var l=box.querySelector('[data-fac-list]'),rows=filtered();l.innerHTML=rows.length?rows.map(row).join(''):empty();
 box.querySelectorAll('[data-fac-chip]').forEach(function(b){var on=b.getAttribute('data-fac-chip')===state.chip;b.setAttribute('aria-pressed',String(on));b.classList.toggle('active',on);});}
/* empty state (owner «لازم يبان مقصود»): one quiet card — none at all / none in this filter / no search result */
function empty(){var none=!state.rows.length,t=none?'مفيش موافقات تأمين مستنية':state.q?'مفيش نتيجة للبحث ده':'مفيش حالات في الفلتر ده',
  s=none?'أي حجز تأمين الاستقبال بيعلّم عليه «الموافقة لسه ما وصلتش» هيظهر هنا بالأيام من يوم تنفيذ الخدمة.':state.q?'جرّب رقم الملف أو اسم الجهة أو رقم الموافقة بشكل تاني.':'اختار «الكل» عشان تشوف كل الحالات.';
 return '<div class="fac-empty-card" data-fac-empty><span class="fac-empty-ic" aria-hidden="true"><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"><path d="M9 12l2 2 4-4"/><circle cx="12" cy="12" r="9"/></svg></span><b>'+t+'</b><small>'+s+'</small></div>';}
function html(){return '<section class="fac" data-fac dir="rtl"'+(state.rows.length?'':' data-none')+'><div data-fac-tiles>'+tiles(state.summary)+'</div>'+
  '<div class="dav2-bar fac-bar"><input type="search" class="dav2-q" data-fac-q placeholder="ملف، جهة، أو رقم موافقة…" aria-label="بحث" value="'+esc(state.q)+'"><button type="button" class="btn ghost sm" data-fac-reload>تحديث</button>'+(canBank()?'<button type="button" class="btn ghost sm" data-fac-accounts>حسابات المرضى البنكية</button>':'')+'</div>'+
  chips()+'<div class="fac-list" data-fac-list></div></section>';}
/* the shell header: the screen's one line under the title (like «عقود الأطباء والموظفين»); the period bar is hidden for this live list (finance-cash.js periodFor) */
function head(box){var ws=box.closest('.fc-workspace')||d,hd=ws.querySelector('.fc-section-head')||d.querySelector('.fc-section-head'),f=ws.querySelector('.fc-filters')||d.querySelector('.fc-filters'),body=box.closest('[data-fc-body]');
 if(f){f.hidden=true;f.classList.add('fc-fac-off');}
 if(body)body.querySelectorAll(':scope>.fc-limit,:scope>.fst-pager').forEach(function(n){n.hidden=true;});
 if(!hd||hd.querySelector('[data-fac-hint]'))return;
 var p=d.createElement('p');p.className='fc-section-hint';p.setAttribute('data-fac-hint','');p.textContent='كل حالة المريض دفع فيها كاش مؤقت لحد ما موافقة التأمين توصل — الأيام بتتحسب من يوم تنفيذ الخدمة، والمهلة 15 يوم.';
 var old=hd.querySelector('.fc-section-hint:not([data-fac-hint])');if(old)old.hidden=true;hd.appendChild(p);}
function load(box){css();box.innerHTML='<p class="fac-empty">جاري التحميل…</p>';
 return call('clinic_finance_approval_cases',{p_branch:null,p_status:null}).then(function(r){state.rows=(r&&r.rows)||[];state.summary=(r&&r.summary)||{};state.me=r&&r.me;
  box.innerHTML=html();paintList(box);wire(box);head(box);}).catch(function(e){box.innerHTML='<p class="fac-empty">ماتحمّلتش — جرّب تاني<br><button type="button" class="btn" data-fac-retry>جرّب تاني</button></p>';
  box.querySelector('[data-fac-retry]').onclick=function(){load(box);};});}
function find(id){return state.rows.find(function(x){return x.id===id;})||{};}
function wire(box){var q=box.querySelector('[data-fac-q]');q.addEventListener('input',function(){state.q=q.value;paintList(box);});
 box.querySelector('[data-fac-reload]').onclick=function(){load(box);};
 var acb=box.querySelector('[data-fac-accounts]');if(acb)acb.onclick=function(){accountsWindow();};
 if(box._facWired)return;box._facWired=true;
 box.addEventListener('click',function(e){var c=e.target.closest('[data-fac-chip]');if(c){state.chip=c.getAttribute('data-fac-chip');paintList(box);return;}
  var b=e.target.closest('[data-fac]');if(!b)return;var r=find(b.getAttribute('data-id')),a=b.getAttribute('data-fac'),again=function(){return load(box);};
  if(a==='confirm'){b.disabled=true;act(r.workspace_id,'confirm',{case_id:r.id}).then(function(){toast('✓ اتأكدت — راحت للمدير المالي للاعتماد');again();}).catch(function(x){b.disabled=false;toast((x&&x.message)||'تعذر','error');});}
  else if(a==='reject')reasonForm('رفض الموافقة','سبب الرفض (إجباري)','رفض',function(why){return act(r.workspace_id,'reject',{case_id:r.id,reason:why}).then(function(){toast('اترفضت — المريض بيفضل كاش','warning');again();});});
  else if(a==='details')details(r,again);
  else if(a==='transfer')transfer(r,again);
  else if(a==='print')printNotice(r);});}
/* ---------- windows */
function modal(title,body){css();var b=d.createElement('div');b.className='facm-back';b.setAttribute('data-facm','');
 b.innerHTML='<section class="facm" role="dialog" aria-modal="true" aria-label="'+esc(title)+'"><header class="facm-h"><h3>'+esc(title)+'</h3><button type="button" class="facm-x" aria-label="إغلاق" data-facm-close>✕</button></header><div class="facm-b">'+body+'</div></section>';
 function close(){b.remove();d.removeEventListener('keydown',key);}function key(e){if(e.key==='Escape')close();}
 b.addEventListener('click',function(e){if(e.target===b||e.target.closest('[data-facm-close]')||e.target.closest('[data-facm-back]'))close();});d.addEventListener('keydown',key);d.body.appendChild(b);b._close=close;return b;}
function form(title,inner,ok,send){var m=modal(title,'<form class="facm-f" novalidate>'+inner+'<p class="facm-err" role="alert" data-facm-err></p><div class="facm-foot"><button type="submit" class="btn btn-primary" data-facm-ok>'+esc(ok)+'</button><button type="button" class="btn" data-facm-back>← رجوع</button></div></form>');
 var f=m.querySelector('form'),err=m.querySelector('[data-facm-err]'),busy=false;
 f.addEventListener('submit',function(e){e.preventDefault();if(busy)return;busy=true;err.textContent='';var okb=f.querySelector('[data-facm-ok]');okb.disabled=true;
  Promise.resolve().then(function(){return send(f);}).then(function(res){if(res!==false)m._close();}).catch(function(x){err.textContent=(x&&x.message)||'ماتسجّلش — جرّب تاني';}).then(function(){busy=false;okb.disabled=false;});});return m;}
function reasonForm(title,lbl,ok,send){form(title,'<label>'+esc(lbl)+'<textarea name="why" rows="2" maxlength="500"></textarea></label>',ok,function(f){var why=(f.elements.why.value||'').trim();if(why.length<3)throw new Error('اكتب السبب');return send(why);});}
function kv(rows){return '<div class="facm-kv">'+rows.map(function(x){return '<span>'+esc(x[0])+'</span><b>'+x[1]+'</b>';}).join('')+'</div>';}
function details(r,again){var isRefund=r.pending_request&&r.pending_request.kind==='approval_refund',lr=r.last_refund||{};
 var title=isRefund?'طلب رد فرق الموافقة':r.pending_request?'طلب اعتماد تحويل موافقة':'تفاصيل الموافقة';
 var calc=[['سعر الكاش',money(r.cash_amount)],['سعر العقد',money(r.contract_amount)],['حصة الجهة (الموافقة)',money(r.payer_share)],['حصة المريض',money(r.patient_share)],
  ['فرق السعر (تخفيض تعاقدي)',money(Math.max(0,+r.contractual_diff||0))],['المدفوع مؤقتاً',money(r.temp_paid)]];
 if(+r.contractual_diff<0)calc.push(['سعر العقد أعلى من الكاش — على المريض',money(-r.contractual_diff)]);
 calc.push(r.patient_owes>0?['المريض عليه زيادة',money(r.patient_owes)]:['الفرق للمريض',money(Math.max(0,+r.difference_for_patient||0))]);
 if(r.conversion_mode)calc.push(['متاح للرد',money(r.credit_remaining)]);
 var acct=r.bank_account?esc(r.bank_account.bank_name)+' — صاحب الحساب '+esc(r.bank_account.holder_hint)+' — ينتهي بـ <bdi dir="ltr">****'+esc(r.bank_account.last4)+'</bdi>':'مفيش حساب محفوظ لسه';
 var body='<section class="facm-sec"><h4>بيانات الموافقة</h4>'+kv([['ملف','<bdi dir="ltr">'+esc(r.file_no||'—')+'</bdi>'],['الخدمة',esc(r.service||'')],['الجهة',esc(r.entity_name||'')],['رقم الموافقة','<bdi dir="ltr">'+esc(r.auth_ref||'—')+'</bdi>'],
   ['نسبة الجهة',r.coverage_percent!=null?esc(r.coverage_percent)+'٪':'—'],['صورة الموافقة',r.has_proof?'مرفقة':'—'],['يوم تنفيذ الخدمة',r.performed_on?esc(day(r.performed_on)):'لسه']])+who(r)+'</section>'+
  '<section class="facm-sec"><h4>الحسبة خطوة بخطوة</h4>'+kv(calc)+'</section>'+
  '<section class="facm-sec"><h4>أثر القيد</h4><p class="fac-note">'+(isRefund?'هيتسجّل: رد من حساب البنك للمريض (رصيد المريض بيقل، والبنك بيقل) يوم ما المحاسب يسجّل رقم التحويل.':
   'هيتسجّل: حصة الجهة كمطالبة على الجهة، وفرق السعر تخفيض تعاقدي، واللي المريض دفعه زيادة بيبقى رصيد له يقدر يطلب ردّه.')+'</p></section>'+
  (isRefund?'':'<section class="facm-sec"><h4>نصيب الدكتور</h4><p class="fac-note">هيتحسب على سعر العقد؛ لو الدكتور اتصرف له أكتر هيتسجّل دين عليه وبيتخصم من أتعابه الجاية.</p></section>')+
  (isRefund?'<section class="facm-sec"><h4>طريقة الرد</h4><p class="fac-note">تحويل بنكي بس — مبلغ '+money(lr.amount)+'</p><p class="fac-note">حساب المريض: '+acct+'</p></section>':'');
 var mine=pendingForMe(r),routed=r.routed_to_super&&!isSuper();
 body+='<div class="facm-foot">'+(mine&&!routed?'<button type="button" class="btn btn-primary" data-facm-approve>اعتماد</button><button type="button" class="btn" data-facm-reject>رفض</button>':'')+
  (r.pending_request&&!mine?'<p class="fac-note">'+((r.recorded&&r.recorded.me)||(r.confirmed&&r.confirmed.me)?'لازم شخص تاني يعتمد':routed?'الاعتماد للسوبر أدمن':'الاعتماد للمدير المالي')+'</p>':'')+'<button type="button" class="btn" data-facm-back>← رجوع</button></div>';
 var m=modal(title,body),ap=m.querySelector('[data-facm-approve]'),rj=m.querySelector('[data-facm-reject]');
 if(ap)ap.onclick=function(){ap.disabled=true;decide(r.workspace_id,{request_id:r.pending_request.id,approve:true}).then(function(){m._close();toast(isRefund?'✓ اتعتمد — هيتحوّل للمحاسب للتحويل البنكي':'✓ اتعتمد التحويل');again();}).catch(function(x){ap.disabled=false;toast((x&&x.message)||'تعذر','error');});};
 if(rj)rj.onclick=function(){m._close();reasonForm('رفض الطلب','سبب الرفض (إجباري)','رفض',function(why){return decide(r.workspace_id,{request_id:r.pending_request.id,approve:false,note:why}).then(function(){toast('اترفض — رجع للاستقبال بالسبب','warning');again();});});};}
function relOptions(){return REL.map(function(x){return '<option value="'+x[0]+'">'+esc(x[1])+'</option>';}).join('');}
function relLabel(k,note){var x=REL.find(function(y){return y[0]===k;});return k==='other'?(note||'أخرى'):x?x[1]:'';}
function transfer(r,again){var lr=r.last_refund||{};
 var m=form('تسجيل رد الفرق — تحويل بنكي','<p class="fac-note">التحويل بيتم من تطبيق البنك برّه الداشبورد، وهنا بتسجّل رقمه بس. <b>المستفيد لازم يكون متضاف في تطبيق البنك — المدير المالي بيضيفه أول مرة.</b></p>'+
   '<label>استخدم الحساب المحفوظ<select name="bank_account_id" data-fac-acc required><option value="">جاري التحميل…</option></select></label>'+
   '<button type="button" class="btn" data-fac-newacc>+ حساب جديد للمريض</button>'+
   '<label>المبلغ<input value="'+esc(money(lr.amount))+'" readonly></label>'+
   '<label>رقم عملية التحويل<input name="reference" maxlength="80" dir="ltr" required></label>'+
   '<label>تاريخ التحويل<input name="transferred_on" type="date" value="'+today()+'" max="'+today()+'" required></label>'+
   '<p class="facm-lock">🔒 بيانات حساب المريض حساسة — بتتشفّر، وبتظهر هنا مخفية (آخر 4 أرقام بس)، وكل «إظهار» بيتسجّل.</p>',
  'سجّل التحويل',function(f){var E=f.elements,ref=(E.reference.value||'').trim();if(!E.bank_account_id.value)throw new Error('اختار حساب المريض');if(ref.length<2)throw new Error('اكتب رقم عملية التحويل');
   if(E.transferred_on.value>today())throw new Error('تاريخ التحويل مينفعش يبقى في المستقبل');
   return act(r.workspace_id,'pay_refund',{refund_id:lr.id,bank_account_id:E.bank_account_id.value,reference:ref,transferred_on:E.transferred_on.value}).then(function(){toast('✓ اترد — رقم العملية '+ref);again();});});
 var sel=m.querySelector('[data-fac-acc]');
 function fill(pick){bank('search',{patient_id:r.patient_id}).then(function(x){var rows=(x&&x.rows)||[];
   sel.innerHTML='<option value="">اختار</option>'+rows.map(function(a){return '<option value="'+esc(a.id)+'"'+(a.status!=='active'?' disabled':'')+'>'+esc(a.bank_name+' — ينتهي بـ ****'+a.last4+' — '+relLabel(a.relationship,a.relationship_note)+' — ملف '+(a.file_no||'')+(a.status!=='active'?' (مستني اعتماد شخص تاني)':''))+'</option>';}).join('');
   var act1=rows.filter(function(a){return a.status==='active';});if(pick)sel.value=pick;else if(act1.length===1)sel.value=act1[0].id;
   if(!rows.length)sel.innerHTML='<option value="">مفيش حساب محفوظ — ضيف حساب جديد</option>';})
  .catch(function(e){sel.innerHTML='<option value="">'+esc((e&&e.message)||'تعذر تحميل الحسابات')+'</option>';});}
 fill();m.querySelector('[data-fac-newacc]').onclick=function(){newAccount(r.patient_id,function(id){fill(id);});};}
function newAccount(patientId,done){var m=form('حساب بنكي جديد للمريض','<label>اسم صاحب الحساب<input name="holder_name" maxlength="120" required></label><label>اسم البنك<input name="bank_name" maxlength="120" list="fac-banks" required></label>'+
   '<datalist id="fac-banks"><option value="البنك الأهلي المصري"><option value="بنك مصر"><option value="بنك القاهرة"><option value="البنك التجاري الدولي CIB"><option value="بنك الإسكندرية"><option value="بنك قطر الوطني QNB"><option value="بنك أبوظبي الأول"><option value="البنك العربي الأفريقي"></datalist>'+
   '<label>رقم الحساب<input name="account_no" inputmode="numeric" dir="ltr" maxlength="40" required></label><label>IBAN<input name="iban" dir="ltr" maxlength="40" placeholder="EG.." required></label>'+
   '<label>صاحب الحساب يبقى إيه للمريض<select name="relationship" required><option value="">اختار</option>'+relOptions()+'</select></label><label data-fac-relnote hidden>اكتب الصلة<input name="relationship_note" maxlength="120"></label>'+
   '<p class="facm-lock">🔒 بيانات حساسة — بتتشفّر وكل «إظهار» بيتسجّل. الحساب الجديد بيستنى اعتماد شخص تاني قبل ما يتحوّل عليه.</p>','احفظ الحساب',function(f){var E=f.elements;
   if(!E.relationship.value)throw new Error('اختار صاحب الحساب يبقى إيه للمريض');
   var iban=(E.iban.value||'').toUpperCase().replace(/[\s-]/g,'');if(!ibanOk(iban))throw new Error('الـIBAN غلط — راجع الأرقام');
   return bank('propose',{patient_id:patientId,holder_name:E.holder_name.value,bank_name:E.bank_name.value,account_no:E.account_no.value,iban:iban,relationship:E.relationship.value,relationship_note:E.relationship_note.value}).then(function(a){toast(a&&a.message||'اتحفظ — مستني اعتماد شخص تاني');if(done)done(a&&a.id);});});
 var f=m.querySelector('form');f.elements.relationship.addEventListener('change',function(){f.querySelector('[data-fac-relnote]').hidden=f.elements.relationship.value!=='other';});}
/* client-side IBAN check (same rule as the server: shape, EG length 29, mod-97) */
function ibanOk(v){if(!/^[A-Z]{2}[0-9]{2}[A-Z0-9]{10,30}$/.test(v))return false;if(v.slice(0,2)==='EG'&&v.length!==29)return false;var r=v.slice(4)+v.slice(0,4),m=0;
 for(var i=0;i<r.length;i++){var ch=r[i];m=/[0-9]/.test(ch)?(m*10+(+ch))%97:(m*100+ch.charCodeAt(0)-55)%97;}return m===1;}
function accountsWindow(){var m=modal('حسابات المرضى البنكية','<input type="search" data-fac-aq placeholder="اكتب رقم الملف أو اسم البنك…" aria-label="بحث"><div data-fac-alist><p class="fac-empty">جاري التحميل…</p></div><div class="facm-foot"><button type="button" class="btn" data-facm-back>← رجوع</button></div>');
 var list=m.querySelector('[data-fac-alist]'),q=m.querySelector('[data-fac-aq]'),t=null;
 function paint(){bank('search',{q:q.value}).then(function(x){var rows=(x&&x.rows)||[];
   list.innerHTML=rows.length?rows.map(function(a){return '<article class="fac-row" data-fac-acct="'+esc(a.id)+'"><div class="fac-row-h"><b>'+esc(a.bank_name)+' — ينتهي بـ <bdi dir="ltr">****'+esc(a.last4)+'</bdi></b><span class="fac-cnt'+(a.status==='active'?'':' o')+'">'+(a.status==='active'?'متفعّل':'مستني اعتماد شخص تاني')+'</span></div>'+
     '<div class="fac-note">ملف <bdi dir="ltr">'+esc(a.file_no||'')+'</bdi> · صاحب الحساب '+esc(a.holder_hint)+' · '+esc(relLabel(a.relationship,a.relationship_note))+(a.shared_with_files?' · نفس الحساب على '+a.shared_with_files+' ملف تاني':'')+'</div>'+
     '<p class="fac-who">أضافه: '+esc(a.created_by)+(a.approved_by?' · اعتمده: '+esc(a.approved_by):'')+'</p><div class="fac-acts">'+
     (a.status==='pending'&&!a.created_by_me?'<button type="button" class="btn btn-primary" data-fac-aok="'+esc(a.id)+'">اعتماد الحساب</button><button type="button" class="btn" data-fac-ano="'+esc(a.id)+'">رفض</button>':'')+
     (a.status==='pending'&&a.created_by_me?'<p class="fac-note">لازم شخص تاني يعتمد الحساب</p>':'')+
     (canReveal()?'<button type="button" class="btn" data-fac-reveal="'+esc(a.id)+'">إظهار</button>':'')+'</div></article>';}).join(''):'<p class="fac-empty">مفيش حسابات محفوظة</p>';})
  .catch(function(e){list.innerHTML='<p class="fac-empty">'+esc((e&&e.message)||'تعذر')+'</p>';});}
 q.addEventListener('input',function(){clearTimeout(t);t=setTimeout(paint,250);});
 list.addEventListener('click',function(e){var ok=e.target.closest('[data-fac-aok]'),no=e.target.closest('[data-fac-ano]'),rv=e.target.closest('[data-fac-reveal]');
  if(ok){ok.disabled=true;bank('approve',{id:ok.getAttribute('data-fac-aok')}).then(function(){toast('✓ الحساب اتفعّل');paint();}).catch(function(x){ok.disabled=false;toast((x&&x.message)||'تعذر','error');});}
  if(no){var id=no.getAttribute('data-fac-ano');reasonForm('رفض الحساب','السبب','رفض',function(why){return bank('reject',{id:id,reason:why}).then(function(){toast('اترفض الحساب','warning');paint();});});}
  if(rv){var rid=rv.getAttribute('data-fac-reveal');reasonForm('إظهار رقم الحساب كامل','السبب (بيتسجّل — مثلاً: إضافة المستفيد في تطبيق البنك)','إظهار',function(why){return bank('reveal',{id:rid,reason:why}).then(function(a){
    modal('رقم الحساب كامل','<p class="facm-lock">🔒 الإظهار ده اتسجّل باسمك. ما تنسخش البيانات في أي مكان غير تطبيق البنك.</p>'+kv([['صاحب الحساب',esc(a.holder_name)],['البنك',esc(a.bank_name)],['رقم الحساب','<bdi dir="ltr">'+esc(a.account_no)+'</bdi>'],['IBAN','<bdi dir="ltr">'+esc(a.iban)+'</bdi>']])+'<div class="facm-foot"><button type="button" class="btn" data-facm-back>← رجوع</button></div>');});});}});
 paint();return m;}
function printNotice(r){var P=w.SSMPDPrint,lr=r.last_refund||{};if(!P){toast('حدّث الصفحة وجرّب تاني','error');return;}var win=w.open('','_blank');if(!win){toast('اسمح بفتح نافذة الطباعة','error');return;}
 var body=P.title('إشعار رد فرق موافقة','رقم العملية',lr.reference||'—')+P.meta([['رقم الملف',r.file_no,1],['الخدمة',r.service],['الجهة',r.entity_name],['تاريخ التحويل',P.day(lr.transferred_on),1],['الحالة',r.case_no,1]])+
  '<div class="sum"><div class="box"><h4>بيانات الرد</h4>'+P.kv('المبلغ المردود',P.money(lr.amount)+' ج.م','big')+P.kv('المبلغ بالحروف',P.esc(P.words(lr.amount)))+P.kv('طريقة الرد','تحويل بنكي')+
  P.kv('الحساب','حساب ينتهي بـ <span class="ltr">****'+P.esc(lr.bank_last4||'')+'</span>')+P.kv('رقم عملية التحويل','<span class="ltr">'+P.esc(lr.reference||'—')+'</span>')+'</div></div>'+
  P.sig([['توقيع المحاسب',''],['توقيع المريض','الاسم والتوقيع'],['ختم المركز','']]);
 P.open(P.documentHtml('إشعار رد '+(lr.reference||''),P.page(body)),win);}
/* ---------- the accounting tab */
function fill(){d.querySelectorAll('[data-fac-host]:not([data-ready])').forEach(function(b){b.setAttribute('data-ready','');load(b);});}
function panel(tab,dd,h){if(tab!=='approval-cases')return prior?prior.panel(tab,dd,h):'';setTimeout(fill,0);return '<div data-fac-host><p class="fac-empty">جاري التحميل…</p></div>';}
if(prior)w.SSMPDFinanceControls={panel:panel,act:prior.act,due:prior.due,ledger:prior.ledger};
w.SSMPDFinanceApprovalCases={allowed:allowed,load:load,ibanOk:ibanOk,STATUS:STATUS};
})(window,document);
