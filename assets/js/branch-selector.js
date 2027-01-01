/* Zamzam step 1 — branch bar above «الخزينة والدورة المالية» (owner-approved mockup docs/hospital-zamzam/step1-branches/branch-selector.png).
   Owner / general manager: pills «كل الفروع · سونو حدائق الأهرام · زمزم · إدارة المجموعة» → public.set_active_branch (the branch new
   treasuries and documents without a register belong to) + «تقرير الفروع» (public.clinic_finance_branch_report). The branches are public.inventory_branches; CR / tax /
   licences come from the existing «بيانات الشركة والفروع» tab (org_company / org_documents). Staff with one branch: a locked badge only. Also feeds the printed facts band (swnw-print.js → printFacts). */
(function(){'use strict';
var ctx=null,loading=null,root=null,orig=null;
function db(){return window.SSMPDDb&&window.SSMPDDb.client;}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function rpc(name,args){var c=db();if(!c)return Promise.reject(new Error('مفيش اتصال'));return Promise.resolve(c.rpc(name,args||{})).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});}
function load(force){if(ctx&&!force)return Promise.resolve(ctx);if(loading&&!force)return loading;loading=rpc('branches_context').then(function(d){ctx=d;loading=null;return d;},function(e){loading=null;throw e;});return loading;}
function css(){if(document.getElementById('br-css'))return;var s=document.createElement('style');s.id='br-css';s.textContent=
'.br-bar{display:flex;align-items:center;gap:10px;flex-wrap:wrap;background:#fff;border:1px solid #dde3f0;border-radius:16px;padding:10px 14px;margin:0 0 16px}'+
'.br-bar .br-l{font-size:13px;color:#5b6577}.br-pills{display:flex;gap:8px;flex-wrap:wrap;flex:1 1 auto}'+
'.br-pill{border:1px solid #dde3f0;background:#fff;border-radius:999px;padding:7px 14px;font:inherit;font-size:14px;color:#16212E;cursor:pointer}'+
'.br-pill.on{background:#16212E;color:#fff;border-color:#16212E}.br-lock{display:inline-flex;gap:6px;padding:7px 14px;border-radius:999px;background:#e5f6f8;color:#00727a;font-size:14px}'+
'.br-act{border:1px solid #0F369D;color:#0F369D;background:#fff;border-radius:12px;padding:7px 12px;font:inherit;font-size:13px;cursor:pointer}'+
'.br-ov{position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:flex-start;justify-content:center;padding:24px 16px;z-index:9000;overflow:auto}'+
'.br-md{background:#fff;border-radius:16px;max-width:900px;width:100%;padding:20px;direction:rtl}.br-hd{display:flex;align-items:center;gap:10px;margin:0 0 12px}'+
'.br-hd h3{margin:0;flex:1;color:#0F369D;font-size:20px}.br-x{width:38px;height:38px;border-radius:50%;border:1px solid #dde3f0;background:#fff;font-size:18px;cursor:pointer}'+
'.br-k{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:12px;margin:0 0 12px}.br-k div{border:1px solid #dde3f0;border-radius:12px;padding:10px 12px}'+
'.br-k span{display:block;font-size:12px;color:#5b6577}.br-k b{font-size:20px;color:#0F369D;direction:ltr;display:block;text-align:right}.br-k b.neg{color:#D0402A}.br-k b.pos{color:var(--c-positive,#00B0BD)}'+
'.br-md table{width:100%;border-collapse:collapse;font-size:14px}.br-md th{background:#f4f6fb;color:#0F369D;text-align:right;padding:8px}.br-md td{padding:8px;border-top:1px solid #dde3f0}.br-md td.n{direction:ltr;text-align:left}.br-scroll{overflow-x:auto;max-width:100%;margin-bottom:12px}.br-md .br-tot td{background:#f4f6fb}.br-k .br-net{grid-column:1/-1;background:#0F369D;border-color:#0F369D}.br-k .br-net span{color:#dfe6fb}.br-k .br-net b{color:#fff}'+
'.br-f{display:grid;gap:10px}.br-f label{display:grid;gap:4px;font-size:13px;color:#5b6577}.br-f input{font:inherit;padding:8px 10px;border:1px solid #c7d0e6;border-radius:10px}'+
'.br-top{position:relative;display:inline-flex;align-items:center}.br-top-btn,.br-top-lock{display:inline-flex;align-items:center;gap:6px;max-width:42vw;border:1px solid #dde3f0;background:#fff;border-radius:999px;padding:6px 12px;font:inherit;font-size:13px;color:#16212E;white-space:nowrap}.br-top-btn{cursor:pointer}.br-top-btn span,.br-top-lock span{overflow:hidden;text-overflow:ellipsis}.br-top-lock{background:#F6F7F9;color:#4A5261}'+
'.br-menu{position:absolute;top:calc(100% + 6px);inset-inline-start:0;z-index:70;background:#fff;border:1px solid #dde3f0;border-radius:16px;box-shadow:0 12px 32px rgba(22,33,46,.12);padding:12px;min-width:220px;max-width:calc(100vw - 32px);display:grid;gap:6px}.br-menu-hd{display:flex;align-items:center;justify-content:space-between;gap:8px;font-size:13px;color:#4A5261}.br-menu .br-pill{text-align:start;width:100%}'+
/* owner 2026-12-20 «شوفلي لما بفتح الفروع بيبقى شكلها كدة»: the list opened behind the orange approvals banner (the header is z 30, the
   banner z 60) and ran off the left edge. While it is open the header is lifted above the banner; on phones it is a full-width sheet
   at the bottom with a dimmed page behind it (a tap there closes it); on wider screens the dropdown is kept inside the screen. */
'.topbar:has(.br-menu){z-index:1300!important}.br-menu-hd span{font-weight:700;color:#16212E;font-size:14px}.br-top:has(.br-menu){z-index:50}.br-menu .br-pill.on{background:#E8EEFB!important;border-color:#0F369D!important;color:#0F369D!important;font-weight:700}.br-menu .br-pill.on::after{content:"✓";margin-inline-start:8px}'+
'@media (max-width:768px){.br-top:has(.br-menu)::before{content:"";position:fixed;inset:0;background:rgba(22,33,46,.35);z-index:0}.br-top:has(.br-menu) .br-top-btn{position:relative;z-index:1}'+
'.br-menu{position:fixed!important;top:auto!important;bottom:0!important;left:0!important;right:0!important;inset-inline-start:0!important;width:auto!important;min-width:0!important;max-width:none!important;max-height:80dvh;overflow:auto;z-index:2;border-radius:20px 20px 0 0!important;padding:16px 16px calc(16px + env(safe-area-inset-bottom,0px))!important;gap:8px!important;box-shadow:0 -12px 32px rgba(22,33,46,.18)!important}'+
'.br-menu .br-pill{min-height:46px;font-size:15px;white-space:normal}.br-menu .br-x{width:40px;height:40px;border-radius:12px;border:1px solid #E6E8EE;background:#fff;font-size:16px;cursor:pointer}}'+
'@media (min-width:769px){.br-menu{min-width:280px!important}.br-menu .br-pill{white-space:nowrap}}'+
'.br-err{color:#D0402A;font-size:13px;min-height:1em}.br-save{background:#0F369D;color:#fff;border:0;border-radius:12px;padding:9px 16px;font:inherit;cursor:pointer}';
document.head.appendChild(s);}
function bar(){var el=document.createElement('div');el.className='br-bar';el.id='br-bar';
  if(!ctx||!ctx.branches||!ctx.branches.length){return null;}
  var h='<span class="br-l">الفرع:</span>';
  if(ctx.can_switch){h+='<div class="br-pills"><button type="button" class="br-pill'+(ctx.active_branch_id?'':' on')+'" data-br="">كل الفروع</button>'+ctx.branches.map(function(b){return '<button type="button" class="br-pill'+(ctx.active_branch_id===b.id?' on':'')+'" data-br="'+esc(b.id)+'">'+esc(b.name_ar)+'</button>';}).join('')+'</div>';}
  else{var b=ctx.branches[0];h+='<span class="br-lock">🔒 '+esc(b.name_ar)+'</span><span style="flex:1"></span>';}
  if(ctx.can_report)h+='<button type="button" class="br-act" data-br-report>تقرير الفروع</button>';
  el.innerHTML=h;
  el.querySelectorAll('[data-br]').forEach(function(btn){btn.onclick=function(){var v=btn.getAttribute('data-br')||null;btn.disabled=true;rpc('set_active_branch',{p_branch:v}).then(function(d){ctx=d;rerender();},function(e){btn.disabled=false;alert(e.message||'حصل خطأ');});};});
  var r=el.querySelector('[data-br-report]');if(r)r.onclick=report;
  return el;}
/* Zamzam step 1 / PR 3 (owner 2026-12-09 «كل واحد يشوف فرعه … الملاك والمدير المالي»): the branch picker in the app top bar, on every
   screen. sees_all (super_admin / financial_manager) → a button with the active branch and a small menu («كل الفروع» + each branch, ✕);
   a person with one branch → a locked badge. Choosing → public.set_active_branch, then the finance view re-renders and
   «ssmpd:branch-change» is dispatched. No app.js change: it is placed into .topbar-tools when the shell draws it. */
function nameOf(id){var b=(ctx&&ctx.branches||[]).find(function(x){return x.id===id;});return b?b.name_ar:'كل الفروع';}
function topPicker(){var tools=document.querySelector('.topbar .topbar-tools');if(!tools||!ctx||!ctx.branches||!ctx.branches.length)return;var old=document.getElementById('br-top');if(old)old.remove();
  var el=document.createElement('div');el.className='br-top';el.id='br-top';
  if(ctx.can_switch){el.innerHTML='<button type="button" class="br-top-btn" data-br-top aria-haspopup="menu" aria-expanded="false" title="الفرع"><span aria-hidden="true">📍</span><span>'+esc(nameOf(ctx.active_branch_id))+'</span><span aria-hidden="true">▾</span></button>';
    el.querySelector('[data-br-top]').onclick=function(){var m=el.querySelector('.br-menu');if(m){m.remove();this.setAttribute('aria-expanded','false');return;}openMenu(el,this);};}
  else el.innerHTML='<span class="br-top-lock" data-br-top-lock title="فرعك"><span aria-hidden="true">🔒</span><span>'+esc(ctx.branches[0].name_ar)+'</span></span>';
  tools.insertBefore(el,tools.firstChild);}
function openMenu(el,btn){var m=document.createElement('div');m.className='br-menu';m.setAttribute('role','menu');
  m.setAttribute('aria-label','اختر الفرع');
  m.innerHTML='<div class="br-menu-hd"><span>اختر الفرع</span><button type="button" class="br-x" aria-label="إغلاق" title="إغلاق" data-br-menu-x>✕</button></div><button type="button" class="br-pill'+(ctx.active_branch_id?'':' on')+'" data-br-pick="">كل الفروع</button>'+
    ctx.branches.map(function(b){return '<button type="button" class="br-pill'+(ctx.active_branch_id===b.id?' on':'')+'" data-br-pick="'+esc(b.id)+'">'+esc(b.name_ar)+'</button>';}).join('');
  function close(){m.remove();btn.setAttribute('aria-expanded','false');document.removeEventListener('keydown',key);document.removeEventListener('click',outside,true);}function key(e){if(e.key==='Escape')close();}
  function outside(e){if(!m.isConnected){document.removeEventListener('click',outside,true);return;}if(m.contains(e.target)||btn.contains(e.target))return;close();}   /* a tap outside (on phones: the dimmed page) closes it */
  m.querySelector('[data-br-menu-x]').onclick=close;document.addEventListener('keydown',key);
  m.querySelectorAll('[data-br-pick]').forEach(function(x){x.onclick=function(){var v=x.getAttribute('data-br-pick')||null;x.disabled=true;rpc('set_active_branch',{p_branch:v}).then(function(d){ctx=d;close();topPicker();rerender();try{window.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:v}}));}catch(e){}},function(e){x.disabled=false;alert(e.message||'حصل خطأ');});};});
  el.appendChild(m);btn.setAttribute('aria-expanded','true');setTimeout(function(){if(m.isConnected)document.addEventListener('click',outside,true);},0);
  m.querySelectorAll('.br-pill.on').forEach(function(x){x.setAttribute('aria-current','true');});
  /* wider screens: keep the dropdown inside the screen (it is anchored to the button's start edge) */
  if(window.innerWidth>768){var r=m.getBoundingClientRect(),vw=document.documentElement.clientWidth;if(r.left<8||r.right>vw-8){var br=el.getBoundingClientRect(),want=Math.min(Math.max(8,r.left),vw-8-r.width);m.style.insetInlineStart='auto';m.style.left=(want-br.left)+'px';m.style.right='auto';}}
  var f=m.querySelector('.br-pill.on');if(f)f.focus();}
var topTimer=null,topFor=null;function watchTop(){if(window.__brTopWatch||typeof MutationObserver==='undefined'||!document.body)return;window.__brTopWatch=true;
  /* speed (owner 2026-12-16, checklist item 3): re-read the context once per NEW top bar (a new shell / re-login), not on every page change.
     Before, when the picker had nothing to show (one branch or none) #br-top never appeared, so every burst of DOM changes called
     branches_context again (4-6 times on each screen open, and on and on while the page changed). A read already in flight is shared. */
  new MutationObserver(function(){if(topTimer)return;topTimer=setTimeout(function(){topTimer=null;var tools=document.querySelector('.topbar .topbar-tools');if(tools&&!document.getElementById('br-top')){if(tools===topFor){if(ctx)topPicker();return;}topFor=tools;css();(loading||load(true)).then(topPicker,function(){});}},60);}).observe(document.body,{childList:true,subtree:true});
  var t0=document.querySelector('.topbar .topbar-tools');if(t0){topFor=t0;css();load().then(topPicker,function(){});}}
function place(){if(!root||!root.parentNode)return;var old=document.getElementById('br-bar');if(old)old.remove();var el=bar();if(el)root.parentNode.insertBefore(el,root);}
function rerender(){place();if(document.getElementById('br-top'))topPicker();if(orig&&root&&root.isConnected)orig(root);}
function modal(title,body){var ov=document.createElement('div');ov.className='br-ov';ov.innerHTML='<div class="br-md" role="dialog" aria-label="'+esc(title)+'"><div class="br-hd"><h3>'+esc(title)+'</h3><button type="button" class="br-x" aria-label="قفل" data-br-close>✕</button></div><div class="br-bd">'+body+'</div></div>';
  function close(){ov.remove();document.removeEventListener('keydown',key);}function key(e){if(e.key==='Escape')close();}
  ov.querySelector('[data-br-close]').onclick=close;ov.onclick=function(e){if(e.target===ov)close();};document.addEventListener('keydown',key);document.body.appendChild(ov);return {el:ov,close:close};}
function cairoToday(){return new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'});}
/* Zamzam step 1 / PR 2 (mockup b): «حسب البند» — every income / expense account of the period per branch + المجمّع (consolidated) */
function pivot(d){var bs=d.branches||[],acc=d.accounts||[];if(bs.length<2||!acc.length)return '';var rows={},order=[];
  acc.forEach(function(a){if(!rows[a.code]){rows[a.code]={code:a.code,name:a.name,kind:a.kind,by:{}};order.push(a.code);}rows[a.code].by[a.branch_id]=(rows[a.code].by[a.branch_id]||0)+Number(a.amount||0);});
  order.sort(function(x,y){var a=rows[x],b=rows[y];return (a.kind===b.kind?0:a.kind==='income'?-1:1)||(x<y?-1:x>y?1:0);});
  var sign=function(r,v){return r.kind==='income'?v:-v;},tot={},all=0;
  var body=order.map(function(c){var r=rows[c],sum=0;var cells=bs.map(function(b){var v=sign(r,r.by[b.id]||0);sum+=v;tot[b.id]=(tot[b.id]||0)+v;return '<td class="n">'+money(v)+'</td>';}).join('');all+=sum;
    return '<tr><td>'+esc(r.name)+' <small style="color:#8a919c">'+esc(r.code)+'</small></td>'+cells+'<td class="n">'+money(sum)+'</td></tr>';}).join('');
  return '<h4 style="color:#0F369D;margin:16px 0 6px">حسب البند</h4><div class="br-scroll"><table data-br-pivot><tr><th>البند</th>'+bs.map(function(b){return '<th>'+esc(b.name_ar)+'</th>';}).join('')+'<th>المجمّع</th></tr>'+body+
    '<tr class="br-tot"><td><b>الصافي</b></td>'+bs.map(function(b){return '<td class="n"><b>'+money(tot[b.id]||0)+'</b></td>';}).join('')+'<td class="n"><b>'+money(all)+'</b></td></tr></table></div>';}
function report(){var to=cairoToday(),from=to.slice(0,8)+'01',m=modal('تقرير الفروع','<p style="color:#5b6577">جاري التحميل...</p>');
  rpc('clinic_finance_branch_report',{p_from:from,p_to:to,p_branch:ctx&&ctx.active_branch_id||null}).then(function(d){var name={};(ctx.branches||[]).forEach(function(b){name[b.id]=b.name_ar;});
    var h='<p style="color:#5b6577;margin:0 0 10px">من <bdi dir="ltr">'+esc(from)+'</bdi> إلى <bdi dir="ltr">'+esc(to)+'</bdi></p><div class="br-k">'+(d.branches||[]).map(function(b){return '<div><span>'+esc(b.name_ar)+' — '+(b.kind==='group_office'?'مصروفات':'الربح')+'</span>'+(b.kind==='group_office'?'<b class="neg">'+money(b.expense)+'</b>':'<b class="'+(b.profit<0?'neg':'')+'">'+money(b.profit)+'</b>')+'</div>';}).join('')+
      (d.company?'<div class="br-net"><span>صافي المجموعة (صافي ربح الشركة) = سونو + زمزم − الإدارة</span><b class="pos">'+money(d.company.income-d.company.expense)+'</b></div>':'')+'</div>'+pivot(d)+
      '<table><tr><th>الفرع</th><th>الإيرادات</th><th>المصروفات</th><th>الحساب الجاري بين الفروع</th></tr>'+(d.branches||[]).map(function(b){return '<tr><td>'+esc(b.name_ar)+'</td><td class="n">'+money(b.income)+'</td><td class="n">'+money(b.expense)+'</td><td class="n">'+money(b.interbranch_balance)+'</td></tr>';}).join('')+'</table>'+
      '<h4 style="color:#0F369D;margin:16px 0 6px">الخزن</h4><table><tr><th>الخزنة</th><th>الفرع</th></tr>'+(d.treasuries||[]).map(function(t){return '<tr><td>'+esc(t.name)+(t.treasury_kind==='main'?' <small style="color:#F15A22">رئيسية</small>':'')+'</td><td>'+esc(name[t.branch_id]||'')+'</td></tr>';}).join('')+'</table>'+
      (d.company?'<p style="color:#5b6577;font-size:13px">صافي ربح الشركة = ربح الفروع − مصروفات إدارة المجموعة. الحساب الجاري بين الفروع مجموعه على الشركة: '+money(d.company.interbranch_total)+(Number(d.company.interbranch_total||0)===0?' — بيتلغي في المجمّع ✓':' — لازم يبقى صفر في المجمّع؛ راجع حركات 1180')+'</p>':'');
    m.el.querySelector('.br-bd').innerHTML=h;},function(e){m.el.querySelector('.br-bd').innerHTML='<p class="br-err">'+esc(e.message||'حصل خطأ')+'</p>';});}
function printFacts(){if(!ctx)load().catch(function(){});if(!ctx||!ctx.company||!String(ctx.company.commercial_register||'').trim())return null;var id=ctx.active_branch_id,b=(ctx.branches||[]).find(function(x){return x.id===id;})||(ctx.branches||[]).find(function(x){return x.is_default;})||(ctx.branches||[])[0];if(!b)return null;
  return {branch:b.name_ar,cr:ctx.company.commercial_register,tax:ctx.company.tax_number,license:b.license_no,licenseLabel:b.license_label};}
function hook(){var F=window.SSMPDFinanceCash;if(!F||F.__branches)return;orig=F.render;F.__branches=true;F.render=function(r){root=r;var out=orig.apply(this,arguments);css();load().then(place,function(){});return out;};}
hook();if(db())load().catch(function(){});if(document.body)watchTop();else document.addEventListener('DOMContentLoaded',watchTop);
/* the same pick from another place (the quiet line of «أسئلة الدعم الفني»): the server first, then the bar and every screen; null = «كل الفروع» */
function pick(v){return rpc('set_active_branch',{p_branch:v||null}).then(function(d){ctx=d;topPicker();rerender();try{window.dispatchEvent(new CustomEvent('ssmpd:branch-change',{detail:{branch:v||null}}));}catch(e){}return d;});}
window.SSMPDBranches={load:load,pick:pick,context:function(){return ctx;},printFacts:printFacts,hook:hook,topPicker:topPicker};
})();
