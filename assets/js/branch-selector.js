/* Zamzam step 1 — branch bar above «الخزينة والدورة المالية» (owner-approved mockup docs/hospital-zamzam/step1-branches/branch-selector.png).
   Owner / general manager: pills «كل الفروع · سونو حدائق الأهرام · زمزم · إدارة المجموعة» → public.set_active_branch (the branch new
   treasuries and documents without a register belong to) + «تقرير الفروع» (public.clinic_finance_branch_report) + «بيانات الشركة والفروع»
   (public.branches_admin). Staff with one branch: a locked badge only. Also feeds the printed facts band (swnw-print.js → printFacts). */
(function(){'use strict';
var ctx=null,loading=null,root=null,orig=null;
function db(){return window.SSMPDDb&&window.SSMPDDb.client;}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return Number(n||0).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});}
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
'.br-md table{width:100%;border-collapse:collapse;font-size:14px}.br-md th{background:#f4f6fb;color:#0F369D;text-align:right;padding:8px}.br-md td{padding:8px;border-top:1px solid #dde3f0}.br-md td.n{direction:ltr;text-align:left}'+
'.br-f{display:grid;gap:10px}.br-f label{display:grid;gap:4px;font-size:13px;color:#5b6577}.br-f input{font:inherit;padding:8px 10px;border:1px solid #c7d0e6;border-radius:10px}'+
'.br-err{color:#D0402A;font-size:13px;min-height:1em}.br-save{background:#0F369D;color:#fff;border:0;border-radius:12px;padding:9px 16px;font:inherit;cursor:pointer}';
document.head.appendChild(s);}
function bar(){var el=document.createElement('div');el.className='br-bar';el.id='br-bar';
  if(!ctx||!ctx.branches||!ctx.branches.length){return null;}
  var h='<span class="br-l">الفرع:</span>';
  if(ctx.can_switch){h+='<div class="br-pills"><button type="button" class="br-pill'+(ctx.active_branch_id?'':' on')+'" data-br="">كل الفروع</button>'+ctx.branches.map(function(b){return '<button type="button" class="br-pill'+(ctx.active_branch_id===b.id?' on':'')+'" data-br="'+esc(b.id)+'">'+esc(b.name_ar)+'</button>';}).join('')+'</div>';}
  else{var b=ctx.branches[0];h+='<span class="br-lock">🔒 '+esc(b.name_ar)+'</span><span style="flex:1"></span>';}
  if(ctx.can_report)h+='<button type="button" class="br-act" data-br-report>تقرير الفروع</button>';
  if(ctx.sees_all)h+='<button type="button" class="br-act" data-br-company>بيانات الشركة والفروع</button>';
  el.innerHTML=h;
  el.querySelectorAll('[data-br]').forEach(function(btn){btn.onclick=function(){var v=btn.getAttribute('data-br')||null;btn.disabled=true;rpc('set_active_branch',{p_branch:v}).then(function(d){ctx=d;rerender();},function(e){btn.disabled=false;alert(e.message||'حصل خطأ');});};});
  var r=el.querySelector('[data-br-report]');if(r)r.onclick=report;var c=el.querySelector('[data-br-company]');if(c)c.onclick=company;
  return el;}
function place(){if(!root||!root.parentNode)return;var old=document.getElementById('br-bar');if(old)old.remove();var el=bar();if(el)root.parentNode.insertBefore(el,root);}
function rerender(){place();if(orig&&root&&root.isConnected)orig(root);}
function modal(title,body){var ov=document.createElement('div');ov.className='br-ov';ov.innerHTML='<div class="br-md" role="dialog" aria-label="'+esc(title)+'"><div class="br-hd"><h3>'+esc(title)+'</h3><button type="button" class="br-x" aria-label="قفل" data-br-close>✕</button></div><div class="br-bd">'+body+'</div></div>';
  function close(){ov.remove();document.removeEventListener('keydown',key);}function key(e){if(e.key==='Escape')close();}
  ov.querySelector('[data-br-close]').onclick=close;ov.onclick=function(e){if(e.target===ov)close();};document.addEventListener('keydown',key);document.body.appendChild(ov);return {el:ov,close:close};}
function cairoToday(){return new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'});}
function report(){var to=cairoToday(),from=to.slice(0,8)+'01',m=modal('تقرير الفروع','<p style="color:#5b6577">جاري التحميل...</p>');
  rpc('clinic_finance_branch_report',{p_from:from,p_to:to,p_branch:ctx&&ctx.active_branch_id||null}).then(function(d){var name={};(ctx.branches||[]).forEach(function(b){name[b.id]=b.name_ar;});
    var h='<p style="color:#5b6577;margin:0 0 10px">من <bdi dir="ltr">'+esc(from)+'</bdi> إلى <bdi dir="ltr">'+esc(to)+'</bdi></p><div class="br-k">'+(d.branches||[]).map(function(b){return '<div><span>'+esc(b.name_ar)+' — '+(b.kind==='group_office'?'مصروفات':'الربح')+'</span>'+(b.kind==='group_office'?'<b class="neg">'+money(b.expense)+'</b>':'<b class="'+(b.profit<0?'neg':'')+'">'+money(b.profit)+'</b>')+'</div>';}).join('')+
      (d.company?'<div><span>صافي ربح الشركة</span><b class="pos">'+money(d.company.income-d.company.expense)+'</b></div>':'')+'</div>'+
      '<table><tr><th>الفرع</th><th>الإيرادات</th><th>المصروفات</th><th>الحساب الجاري بين الفروع</th></tr>'+(d.branches||[]).map(function(b){return '<tr><td>'+esc(b.name_ar)+'</td><td class="n">'+money(b.income)+'</td><td class="n">'+money(b.expense)+'</td><td class="n">'+money(b.interbranch_balance)+'</td></tr>';}).join('')+'</table>'+
      '<h4 style="color:#0F369D;margin:16px 0 6px">الخزن</h4><table><tr><th>الخزنة</th><th>الفرع</th></tr>'+(d.treasuries||[]).map(function(t){return '<tr><td>'+esc(t.name)+(t.treasury_kind==='main'?' <small style="color:#F15A22">رئيسية</small>':'')+'</td><td>'+esc(name[t.branch_id]||'')+'</td></tr>';}).join('')+'</table>'+
      (d.company?'<p style="color:#5b6577;font-size:13px">صافي ربح الشركة = ربح الفروع − مصروفات إدارة المجموعة. الحساب الجاري بين الفروع مجموعه على الشركة: '+money(d.company.interbranch_total)+'</p>':'');
    m.el.querySelector('.br-bd').innerHTML=h;},function(e){m.el.querySelector('.br-bd').innerHTML='<p class="br-err">'+esc(e.message||'حصل خطأ')+'</p>';});}
function company(){var c=ctx.company||{},h='<div class="br-f"><label>السجل التجاري<input data-f="cr" value="'+esc(c.commercial_register)+'" inputmode="numeric"></label><label>الرقم الضريبي<input data-f="tax" value="'+esc(c.tax_number)+'"></label>'+
  ctx.branches.map(function(b){return '<label>'+esc(b.license_label)+' — '+esc(b.name_ar)+'<input data-lic="'+esc(b.id)+'" value="'+esc(b.license_no)+'"></label>';}).join('')+
  '<p style="color:#5b6577;font-size:13px;margin:0">البيانات دي بتظهر في راس الفواتير والإيصالات أول ما السجل التجاري يتكتب.</p><div class="br-err" data-err></div><div><button type="button" class="br-save" data-save>حفظ</button></div></div>',m=modal('بيانات الشركة والفروع',h);
  m.el.querySelector('[data-save]').onclick=function(){var btn=this,err=m.el.querySelector('[data-err]');btn.disabled=true;err.textContent='';
    var jobs=[rpc('branches_admin',{p_action:'update_company',p_payload:{commercial_register:m.el.querySelector('[data-f="cr"]').value.trim(),tax_number:m.el.querySelector('[data-f="tax"]').value.trim()}})];
    m.el.querySelectorAll('[data-lic]').forEach(function(i){jobs.push(rpc('branches_admin',{p_action:'update_branch',p_payload:{branch_id:i.getAttribute('data-lic'),license_no:i.value.trim()}}));});
    Promise.all(jobs).then(function(){return load(true);}).then(function(){m.close();place();},function(e){btn.disabled=false;err.textContent=e.message||'حصل خطأ';});};}
function printFacts(){if(!ctx)load().catch(function(){});if(!ctx||!ctx.company||!String(ctx.company.commercial_register||'').trim())return null;var id=ctx.active_branch_id,b=(ctx.branches||[]).find(function(x){return x.id===id;})||(ctx.branches||[]).find(function(x){return x.is_default;})||(ctx.branches||[])[0];if(!b)return null;
  return {branch:b.name_ar,cr:ctx.company.commercial_register,tax:ctx.company.tax_number,license:b.license_no,licenseLabel:b.license_label};}
function hook(){var F=window.SSMPDFinanceCash;if(!F||F.__branches)return;orig=F.render;F.__branches=true;F.render=function(r){root=r;var out=orig.apply(this,arguments);css();load().then(place,function(){});return out;};}
hook();if(db())load().catch(function(){});
window.SSMPDBranches={load:load,context:function(){return ctx;},printFacts:printFacts,hook:hook};
})();
