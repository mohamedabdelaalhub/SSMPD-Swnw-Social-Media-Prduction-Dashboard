/* «اعتماد التشغيل» (item 3, owner defaults relayed by main chat 2026-12-14; mig 20261214130000). Shorouk / Dina (whoever holds the
   right) approve «الزيارة اتسجلت غلط» (cancel after arrival) and «تعديل الزيارة» BEFORE the financial reviewer — the finance step is
   unchanged. Tabs: «مستني اعتماد التشغيل» (approvers: approve / reject + reason; their own requests are shown but cannot be decided)
   and «مين عنده الصلاحية» (super admin / GM: search + «إدّي الصلاحية» / «شيل الصلاحية»). RPC clinic_reception_ops_approval.
   Entry: «إجراءات سريعة» → «اعتماد التشغيل» (reception-drawer.js) — only for an approver or super admin / GM. ✕ / Esc close. */
(function(w,d){'use strict';
if(w.SSMPDOpsApproval)return;
var st={approver:false,checked:0,ws:null};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return w.SSMPDMoney?w.SSMPDMoney.format(n,{unit:'ج.م'}):String(n)+' ج.م';}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function when(s){var t=new Date(s);return isNaN(t)?'':new Intl.DateTimeFormat('ar-EG-u-nu-latn',{day:'numeric',month:'short',hour:'numeric',minute:'2-digit',timeZone:'Africa/Cairo'}).format(t);}
function norm(v){var f=w.SSMPDSelectSearch&&w.SSMPDSelectSearch.norm;return f?f(v):String(v||'').toLowerCase();}
function ws(){var R=w.SSMPDReception,T=w.SSMPDTodayOps,c=T&&T.context?T.context():null;return (R&&R.workspace&&R.workspace())||(c&&c.workspace)||null;}
function manager(){var R=w.SSMPDRoles,A=w.SSMPDAuth;return !!(R&&A&&A.currentAdmin&&R.hasAnyRole&&R.hasAnyRole(A.currentAdmin,['super_admin','general_manager']));}
function rpc(a,p){var c=w.SSMPDDb&&w.SSMPDDb.client,id=ws();if(!c)return Promise.reject(new Error('تعذر الاتصال'));if(!id)return Promise.reject(new Error('افتح «الاستقبال» الأول'));
 return Promise.resolve(c.rpc('clinic_reception_ops_approval',{p_workspace:id,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر');return r?r.data:null;});}
/* who sees the entry: super admin / GM always; others only after the server answered the queue for them (cached 5 minutes) */
function refresh(){var id=ws();if(!id||manager())return Promise.resolve(manager());if(st.ws===id&&Date.now()-st.checked<300000)return Promise.resolve(st.approver);
 st.ws=id;st.checked=Date.now();return rpc('queue').then(function(){st.approver=true;return true;},function(){st.approver=false;return false;});}
function can(){return manager()||st.approver;}
var CSS='.opa-b{position:fixed;inset:0;background:rgba(22,33,46,.45);display:grid;place-items:center;z-index:9999;padding:12px}'+
 '.opa{background:#fff;border-radius:18px;width:min(760px,100%);max-height:92vh;overflow:auto;padding:16px;display:grid;gap:12px;box-sizing:border-box}'+
 '.opa-h{display:flex;justify-content:space-between;align-items:center;gap:8px}.opa-h h3{margin:0;font-size:18px}.opa-x{min-width:40px;min-height:40px;border-radius:10px;border:1px solid #D5DEEE;background:#fff;font-size:16px;cursor:pointer}'+
 '.opa-tabs{display:flex;gap:6px;flex-wrap:wrap}.opa-tabs button,.opa-btn{min-height:40px;padding:6px 14px;border-radius:10px;border:1px solid #D5DEEE;background:#fff;color:#16212E;font:inherit;cursor:pointer}'+
 '.opa-tabs button[aria-selected=true],.opa-btn.pri{background:#0F369D;border-color:#0F369D;color:#fff}.opa-btn.no{border-color:#D0402A;color:#D0402A}'+
 '.opa-c{border:1px solid #DCE4F5;border-radius:14px;padding:12px;display:grid;gap:8px;min-width:0}.opa-c b{overflow-wrap:anywhere}.opa-m{color:#5b6577;font-size:13px;line-height:1.8;margin:0}'+
 '.opa-in{width:100%;min-height:40px;border-radius:10px;border:1px solid #D5DEEE;padding:6px 12px;font:inherit;box-sizing:border-box}.opa-row{display:flex;gap:8px;flex-wrap:wrap;align-items:center}'+
 '.opa-tag{font-size:12px;padding:2px 10px;border-radius:999px;background:#FFF1EA;color:#B5410F;justify-self:start}.opa-p{display:flex;justify-content:space-between;gap:8px;align-items:center;padding:8px 10px;border-radius:10px;background:#F5F7FB}';
function close(){var b=d.querySelector('[data-opa]');if(b)b.remove();d.removeEventListener('keydown',onKey);}
function onKey(e){if(e.key==='Escape')close();}
function open(tab){close();if(!d.getElementById('opa-css')){var s=d.createElement('style');s.id='opa-css';s.textContent=CSS;d.head.appendChild(s);}
 var v={tab:tab||(st.approver||!manager()?'queue':'people'),queue:null,people:null,q:'',err:''};
 var box=d.createElement('div');box.className='opa-b';box.setAttribute('data-opa','');
 box.innerHTML='<section class="opa" role="dialog" aria-modal="true" aria-labelledby="opa-t"><header class="opa-h"><h3 id="opa-t">اعتماد التشغيل</h3><button type="button" class="opa-x" data-opa-close aria-label="إغلاق">✕</button></header><div data-opa-body></div></section>';
 d.body.appendChild(box);box.querySelector('[data-opa-close]').onclick=close;box.addEventListener('click',function(e){if(e.target===box)close();});d.addEventListener('keydown',onKey);
 var body=box.querySelector('[data-opa-body]');
 function card(r){var what=r.visit_void?'الزيارة اتسجلت غلط (إلغاء بعد الحضور)':r.kind==='visit_edit'?'تعديل الزيارة':r.kind;
  return '<article class="opa-c" data-opa-req="'+esc(r.id)+'"><span class="opa-tag">'+esc(what)+'</span><b>'+esc(r.patient||'—')+(r.service?' · '+esc(r.service):'')+'</b>'+
   '<p class="opa-m">'+(Number(r.amount)>0?money(r.amount)+' · ':'')+'قدّمه '+esc(r.created_by||'')+' · '+esc(when(r.created_at))+'<br>السبب: '+esc(r.reason||'')+'</p>'+
   (r.mine?'<p class="opa-m">ده طلبك — حد تاني عنده الصلاحية يعتمده.</p>':'<input class="opa-in" data-opa-note placeholder="سبب القرار (مطلوب)" aria-label="سبب قرار اعتماد التشغيل"><div class="opa-row"><button type="button" class="opa-btn pri" data-opa="yes" data-id="'+esc(r.id)+'">اعتماد — يروح للحسابات</button><button type="button" class="opa-btn no" data-opa="no" data-id="'+esc(r.id)+'">رفض</button></div>')+'</article>';}
 function paint(){var h='<div class="opa-tabs" role="tablist">'+(st.approver||!manager()?'<button type="button" role="tab" data-opa="tab" data-t="queue" aria-selected="'+(v.tab==='queue')+'">مستني اعتماد التشغيل</button>':'')+(manager()?'<button type="button" role="tab" data-opa="tab" data-t="people" aria-selected="'+(v.tab==='people')+'">مين عنده الصلاحية</button>':'')+'</div>';
  if(v.err)h+='<p class="opa-m">'+esc(v.err)+'</p>';
  else if(v.tab==='queue'){h+='<p class="opa-m">«الزيارة اتسجلت غلط» و«تعديل الزيارة» بيعدّوا عليكم الأول، وبعد الاعتماد بيروحوا للحسابات زي ما هم. الرفض بيقفل الطلب.</p>';
   h+=v.queue==null?'<p class="opa-m">جاري التحميل…</p>':v.queue.length?v.queue.map(card).join(''):'<p class="opa-m">مفيش طلبات مستنية دلوقتي.</p>';}
  else{var t=norm(v.q).trim(),list=(v.people||[]).filter(function(p){return !t||norm(p.name).indexOf(t)>=0;});
   h+='<input type="search" class="opa-in" data-opa-q value="'+esc(v.q)+'" placeholder="اكتب اسم الموظف" aria-label="بحث عن موظف">';
   h+=v.people==null?'<p class="opa-m">جاري التحميل…</p>':list.map(function(p){return '<div class="opa-p" data-opa-person="'+esc(p.admin_id)+'"><span><b>'+esc(p.name)+'</b> <small class="opa-m">'+(p.ops?'عنده الصلاحية':'')+'</small></span>'+
    (p.ops?'<button type="button" class="opa-btn no" data-opa="revoke" data-id="'+esc(p.admin_id)+'">شيل الصلاحية</button>':'<button type="button" class="opa-btn pri" data-opa="grant" data-id="'+esc(p.admin_id)+'">إدّي الصلاحية</button>')+'</div>';}).join('');}
  body.innerHTML=h;}
 function load(){v.err='';var a=v.tab==='queue'?'queue':'approvers';return rpc(a).then(function(r){if(a==='queue'){v.queue=r||[];st.approver=true;}else v.people=r||[];paint();},function(e){v.err=e.message;paint();});}
 body.addEventListener('click',function(e){var b=e.target.closest('[data-opa]');if(!b)return;var k=b.dataset.opa;
  if(k==='tab'){v.tab=b.dataset.t;paint();load();return;}
  if(k==='grant'||k==='revoke'){b.disabled=true;rpc(k,{admin_id:b.dataset.id}).then(function(){toast(k==='grant'?'اتدّت الصلاحية':'اتشالت الصلاحية');return load();},function(e2){b.disabled=false;toast(e2.message,'error');});return;}
  if(k==='yes'||k==='no'){var c=b.closest('[data-opa-req]'),n=String((c.querySelector('[data-opa-note]')||{}).value||'').trim();if(n.length<3){toast('اكتب سبب القرار','error');return;}
   b.disabled=true;rpc('decide',{id:b.dataset.id,approve:k==='yes',note:n}).then(function(){toast(k==='yes'?'اتعتمد — راح للحسابات':'اترفض واتقفل الطلب');return load();},function(e2){b.disabled=false;toast(e2.message,'error');});}});
 body.addEventListener('input',function(e){if(e.target.matches('[data-opa-q]')){v.q=e.target.value;var pos=e.target.selectionStart;paint();var n=body.querySelector('[data-opa-q]');if(n){n.focus();try{n.setSelectionRange(pos,pos);}catch(_){}}}});
 paint();load();return true;}
w.SSMPDOpsApproval={open:open,can:can,refresh:refresh};
setTimeout(refresh,1500);
})(window,document);
