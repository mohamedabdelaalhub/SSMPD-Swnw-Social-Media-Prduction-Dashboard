/* «العبوة المفتوحة» (owner 2026-12-13 via main chat 9, mig 20261214120000): the nurse records dental consumption by hand per visit, packs
   are counted at store level. This screen: «الأصناف» (head nursing / super admin / GM): which items are counted by the open pack and the
   three quick amounts (قليل / متوسط / كتير) — search by typing (rule 12); «العبوات المفتوحة» (anyone who records supplies): every open
   pack (how much is left, how many patients) and the last 30 days of closed ones; «اتبهدلت / انتهت» closes an open pack with a reason
   and reminds to file the remainder in the inventory «تسجيل هالك». RPC clinic_reception_open_pack (items / set / packs / close_waste).
   Entry: «العبوة المفتوحة» in «تشغيل اليوم — التمريض» (nursing-day-ops.js) through SSMPDOpenPack.mount(el, {workspace, back}). */
(function(w,d){'use strict';
if(w.SSMPDOpenPack)return;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function rpc(ws,a,p){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذر الاتصال'));
 return Promise.resolve(c.rpc('clinic_reception_open_pack',{p_workspace:ws,p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function msg(e){return (e&&(e.message||e.hint))||'تعذر تنفيذ الإجراء';}
function qn(n){n=Number(n)||0;return String(Math.round(n*1000)/1000);}
function when(s){var t=new Date(s);return isNaN(t)?'':new Intl.DateTimeFormat('ar-EG-u-nu-latn',{day:'numeric',month:'short',hour:'numeric',minute:'2-digit',timeZone:'Africa/Cairo'}).format(t);}
function norm(v){var f=w.SSMPDSelectSearch&&w.SSMPDSelectSearch.norm;return f?f(v):String(v||'').toLowerCase();}
function editor(){var R=w.SSMPDRoles,A=w.SSMPDAuth;return !!(R&&A&&A.currentAdmin&&R.hasAnyRole&&R.hasAnyRole(A.currentAdmin,['head_nursing','super_admin','general_manager']));}
var CSS='.op{display:grid;gap:12px}.op-bar{display:flex;justify-content:space-between;align-items:center;gap:8px}.op-bar b{font-size:16px}'+
 '.op-tabs{display:flex;gap:6px;flex-wrap:wrap}.op-tabs button,.op-b{min-height:38px;padding:6px 14px;border-radius:10px;border:1px solid #D5DEEE;background:#fff;color:#16212E;font:inherit;cursor:pointer}'+
 '.op-tabs button[aria-selected=true]{background:#0F369D;border-color:#0F369D;color:#fff}.op-b.pri{background:#0F369D;border-color:#0F369D;color:#fff}.op-b.warn{border-color:#F15A22;color:#B5410F}'+
 '.op-in{width:100%;min-height:40px;padding:6px 12px;border-radius:10px;border:1px solid #D5DEEE;font:inherit;box-sizing:border-box}'+
 '.op-row{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:8px;align-items:center;padding:10px;border-radius:12px;background:#F5F7FB;min-width:0}'+
 '.op-row b{overflow-wrap:anywhere}.op-row small{color:#5b6577}.op-nums{grid-column:1/-1;display:flex;gap:6px;flex-wrap:wrap;align-items:center}.op-nums label{display:flex;gap:4px;align-items:center;font-size:13px}'+
 '.op-nums input{width:72px;min-height:36px;border-radius:8px;border:1px solid #D5DEEE;padding:2px 6px;font:inherit}.op-note{margin:0;color:#5b6577;font-size:13px;line-height:1.8}'+
 '.op-tag{font-size:12px;padding:2px 10px;border-radius:999px;background:#E6F7F8;color:#007C85}.op-tag.off{background:#EEF2F8;color:#5b6577}.op-tag.w{background:#FFF1EA;color:#B5410F}';
function mount(el,o){o=o||{};var ws=o.workspace,st={tab:editor()?'items':'packs',items:null,packs:null,q:'',edit:{},waste:null,busy:false};
 if(!d.getElementById('op-css')){var s=d.createElement('style');s.id='op-css';s.textContent=CSS;d.head.appendChild(s);}
 function itemsHtml(){if(!st.items)return '<p class="op-note">جاري التحميل…</p>';var t=norm(st.q).trim();
  var list=st.items.filter(function(i){return !t||norm(i.name).indexOf(t)>=0;}).slice(0,60);
  return '<input type="search" class="op-in" data-op-q value="'+esc(st.q)+'" placeholder="اكتب اسم الصنف" aria-label="بحث عن صنف">'+
   '<p class="op-note">علّم الأصناف اللي بتتفتح وتتصرف على كذا مريض. الممرضة بتختار قليل / متوسط / كتير مع كل مريض، والتكلفة بس بتتخصم (مش على فاتورة المريض).</p>'+
   (list.length?list.map(function(i){var e=st.edit[i.item_id]||i;return '<div class="op-row" data-op-item="'+esc(i.item_id)+'"><span><b>'+esc(i.name)+'</b> <small>'+esc(i.unit||'')+'</small></span>'+
    (i.billable?'<span class="op-tag w">بيتحاسب عليه المريض</span>':'<span class="op-tag'+(i.enabled?'':' off')+'">'+(i.enabled?'بالعبوة المفتوحة':'عادي')+'</span>')+
    (i.billable?'':'<div class="op-nums"><label>قليل <input type="number" step="0.01" min="0.01" max="1" data-op-n="small" value="'+qn(e.small)+'" aria-label="قليل — '+esc(i.name)+'"></label><label>متوسط <input type="number" step="0.01" min="0.01" max="1" data-op-n="medium" value="'+qn(e.medium)+'" aria-label="متوسط — '+esc(i.name)+'"></label><label>كتير <input type="number" step="0.01" min="0.01" max="1" data-op-n="large" value="'+qn(e.large)+'" aria-label="كتير — '+esc(i.name)+'"></label>'+
     '<button type="button" class="op-b pri" data-op="save" data-id="'+esc(i.item_id)+'">'+(i.enabled?'حفظ':'شغّل العبوة المفتوحة')+'</button>'+(i.enabled?'<button type="button" class="op-b" data-op="off" data-id="'+esc(i.item_id)+'">رجّعه عادي</button>':'')+'</div>')+'</div>';}).join(''):'<p class="op-note">مفيش صنف بالاسم ده.</p>');}
 function packsHtml(){if(!st.packs)return '<p class="op-note">جاري التحميل…</p>';if(!st.packs.length)return '<p class="op-note">مفيش عبوات مفتوحة دلوقتي.</p>';
  return st.packs.map(function(k){var open=!k.closed_at;return '<div class="op-row" data-op-pack="'+esc(k.id)+'"><span><b>'+esc(k.item)+'</b> <small>'+esc(k.location)+' · اتفتحت '+esc(when(k.opened_at))+' · '+esc(k.opened_by||'')+' · '+k.patients+' مريض</small></span>'+
   (open?'<span class="op-tag">فاضل تقريباً '+qn(k.left)+'</span>':'<span class="op-tag '+(k.close_kind==='waste'?'w':'off')+'">'+(k.close_kind==='waste'?'اتبهدلت — '+esc(k.close_reason||''):'خلصت')+'</span>')+
   (open?(st.waste===k.id?'<div class="op-nums"><input class="op-in" data-op-why value="" placeholder="السبب (اتبهدلت / انتهت صلاحيتها …)" aria-label="سبب الهالك"><button type="button" class="op-b warn" data-op="waste_go" data-id="'+esc(k.id)+'">اقفلها هالك</button><button type="button" class="op-b" data-op="waste_back">رجوع</button></div>':
    '<div class="op-nums"><button type="button" class="op-b warn" data-op="waste" data-id="'+esc(k.id)+'">اتبهدلت / انتهت</button></div>'):'')+'</div>';}).join('');}
 function paint(){el.innerHTML='<div class="op"><div class="op-bar"><b>العبوة المفتوحة</b><button type="button" class="op-b" data-op="back" aria-label="رجوع">→ رجوع</button></div>'+
  '<div class="op-tabs" role="tablist">'+(editor()?'<button type="button" role="tab" data-op="tab" data-t="items" aria-selected="'+(st.tab==='items')+'">الأصناف</button>':'')+'<button type="button" role="tab" data-op="tab" data-t="packs" aria-selected="'+(st.tab==='packs')+'">العبوات المفتوحة</button></div>'+
  (st.tab==='items'?itemsHtml():packsHtml())+'</div>';}
 function load(){var a=st.tab==='items'?'items':'packs';return rpc(ws,a).then(function(r){st[a]=r||[];paint();}).catch(function(e){el.innerHTML='<div class="op"><div class="op-bar"><b>العبوة المفتوحة</b><button type="button" class="op-b" data-op="back">→ رجوع</button></div><p class="op-note">'+esc(msg(e))+'</p></div>';});}
 function vals(id){var r=el.querySelector('[data-op-item="'+id+'"]'),g=function(k){var x=r&&r.querySelector('[data-op-n="'+k+'"]');return x?Number(x.value):null;};return {small:g('small'),medium:g('medium'),large:g('large')};}
 el.addEventListener('click',function(e){var b=e.target.closest('[data-op]');if(!b||!el.contains(b))return;var k=b.dataset.op;
  if(k==='back'){if(o.back)o.back();return;}
  if(st.busy)return;
  if(k==='tab'){st.tab=b.dataset.t;st.waste=null;paint();load();return;}
  if(k==='save'||k==='off'){var v=vals(b.dataset.id);st.busy=true;b.disabled=true;
   rpc(ws,'set',{item_id:b.dataset.id,enabled:k==='save',small:v.small,medium:v.medium,large:v.large}).then(function(){st.busy=false;toast(k==='save'?'اتحفظ — الصنف بيتسجل بالعبوة المفتوحة':'الصنف رجع عادي');return load();})
    .catch(function(e2){st.busy=false;b.disabled=false;toast(msg(e2),'error');});return;}
  if(k==='waste'){st.waste=b.dataset.id;paint();var i=el.querySelector('[data-op-why]');if(i)i.focus();return;}
  if(k==='waste_back'){st.waste=null;paint();return;}
  if(k==='waste_go'){var why=String((el.querySelector('[data-op-why]')||{}).value||'').trim();if(why.length<3){toast('اكتب السبب','error');return;}st.busy=true;
   rpc(ws,'close_waste',{pack_id:b.dataset.id,reason:why}).then(function(r){st.busy=false;st.waste=null;toast('العبوة اتقفلت هالك — سجّل الباقي ('+qn(r&&r.left)+') من «تسجيل هالك» في المخزن');return load();})
    .catch(function(e2){st.busy=false;toast(msg(e2),'error');});}});
 el.addEventListener('input',function(e){var t=e.target;if(t.matches('[data-op-q]')){st.q=t.value;var pos=t.selectionStart;paint();var n=el.querySelector('[data-op-q]');if(n){n.focus();try{n.setSelectionRange(pos,pos);}catch(_){}}}
  else if(t.matches('[data-op-n]')){var row=t.closest('[data-op-item]'),id=row&&row.dataset.opItem;if(id){var it=(st.items||[]).filter(function(x){return x.item_id===id;})[0]||{};st.edit[id]=Object.assign({small:it.small,medium:it.medium,large:it.large},st.edit[id]||{});st.edit[id][t.dataset.opN]=t.value;}}});
 paint();return load();}
w.SSMPDOpenPack={mount:mount};
})(window,document);
