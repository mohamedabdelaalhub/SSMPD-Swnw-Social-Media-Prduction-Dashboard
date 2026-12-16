/* «تعديل سعر سريع» (owner 2026-12-16): super admin only — the server decides (public.price_quick_context → allowed). One center price
   changes now, without a new list version: public.price_quick_set. A small history of the last changes sits under the button. */
(function(w){'use strict';
var P=w.SSMPDContractPrices;if(!P||!P.render||P._quickPrice)return;
var orig=P.render;
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function rpc(name,args){var U=w.SSMPDWorkforceUtils;if(U&&U.rpc)return U.rpc(name,args||{});return w.SSMPDDb.client.rpc(name,args||{}).then(function(r){if(r.error)throw r.error;return r.data;});}
function money(n){return n==null||n===''?'—':Number(n).toLocaleString('en-US',{maximumFractionDigits:2})+' ج';}
function when(t){if(!t)return '';try{return new Date(t).toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'2-digit',month:'2-digit',hour:'2-digit',minute:'2-digit'});}catch(_e){return String(t).slice(0,16);}}
function history(ctx){var h=ctx.history||[];if(!h.length)return '<p class="muted" data-qp-empty>لسه مفيش تعديلات سريعة.</p>';
  return '<ul class="qp-history" data-qp-history>'+h.slice(0,10).map(function(x){return '<li><b>'+esc(x.service)+'</b>: '+money(x.old)+' ← '+money(x.new)+' <small>'+esc(when(x.at))+' · '+esc(x.by||'')+(x.reason?' · '+esc(x.reason):'')+'</small></li>';}).join('')+'</ul>';}
function bar(host,ctx){var b=document.createElement('section');b.className='section qp-bar';b.dataset.quickPrice='1';
  b.innerHTML='<div class="wp-actions"><button type="button" class="btn" data-qp-open>تعديل سعر سريع</button><small class="muted">بيغيّر سعر خدمة في «'+esc(ctx.list_name||'قائمة المركز')+'» من دلوقتي، من غير نسخة جديدة ولا اعتماد تاني.</small></div><details data-qp-log><summary>آخر التعديلات السريعة</summary>'+history(ctx)+'</details>';
  b.querySelector('[data-qp-open]').onclick=function(){open(ctx,b);};host.parentNode.insertBefore(b,host);return b;}
function open(ctx,barEl){var origin=document.activeElement,box=document.createElement('div');box.className='wp-overlay';
  var opts='<option value="">— اختار الخدمة —</option>'+(ctx.services||[]).map(function(s){return '<option value="'+esc(s.id)+'" data-price="'+esc(s.price)+'" data-discounted="'+(s.discounted?'1':'')+'">'+esc(s.name)+(s.code?' — '+esc(s.code):'')+(s.category?' ('+esc(s.category)+')':'')+'</option>';}).join('');
  box.innerHTML='<section class="wp-modal" role="dialog" aria-modal="true" aria-label="تعديل سعر سريع"><header><h2>تعديل سعر سريع</h2><button type="button" aria-label="إغلاق" data-qp-close>×</button></header><form data-qp-form><div class="wp-form">'
   +'<label>الخدمة<select name="service" required data-qp-service>'+opts+'</select></label>'
   +'<p data-qp-current>السعر الحالي: —</p>'
   +'<label>السعر الجديد<input name="price" type="number" min="0.01" step="0.01" inputmode="decimal" required data-qp-price></label>'
   +'<label>من تاريخ<input name="from" type="date" value="'+esc(ctx.today)+'" min="'+esc(ctx.today)+'" max="'+esc(ctx.today)+'" data-qp-from></label>'
   +'<small class="muted">بيشتغل من النهارده. الطلبات اللي اتسجلت قبل كده بتفضل بسعرها.</small>'
   +'<label>السبب (اختياري)<input name="reason" maxlength="300" data-qp-reason></label>'
   +'</div><p role="alert" data-qp-error></p><footer><button type="submit" class="btn" data-qp-save>حفظ السعر</button><button type="button" class="btn ghost" data-qp-close>إلغاء</button></footer></form></section>';
  document.body.append(box);var f=box.querySelector('form'),sel=f.querySelector('[data-qp-service]'),cur=f.querySelector('[data-qp-current]'),err=f.querySelector('[data-qp-error]'),busy=false;
  function close(){if(busy)return;box.remove();document.removeEventListener('keydown',onKey);if(origin&&origin.isConnected)origin.focus();}
  function onKey(ev){if(ev.key==='Escape')close();}document.addEventListener('keydown',onKey);
  box.querySelectorAll('[data-qp-close]').forEach(function(x){x.onclick=close;});box.addEventListener('mousedown',function(ev){if(ev.target===box)close();});
  sel.onchange=function(){var o=sel.selectedOptions[0];cur.textContent='السعر الحالي: '+(o&&o.value?money(o.dataset.price):'—')+(o&&o.dataset.discounted?' — عليها خصم في القائمة، عدّلها من القائمة نفسها':'');};
  if(w.SSMPDSelectSearch&&w.SSMPDSelectSearch.enhance)try{w.SSMPDSelectSearch.enhance(sel);}catch(_e){}
  f.onsubmit=async function(ev){ev.preventDefault();if(busy)return;err.textContent='';var o=sel.selectedOptions[0];if(!sel.value){err.textContent='اختار الخدمة';return;}
    var price=Number(f.price.value);if(!(price>0)){err.textContent='اكتب سعر صحيح';return;}
    busy=true;f.querySelector('[data-qp-save]').disabled=true;
    try{var r=await rpc('price_quick_set',{p_service:sel.value,p_price:price,p_from:f.from.value||null,p_reason:f.reason.value||null});
      busy=false;close();if(w.SSMPDToast)w.SSMPDToast.show('اتغيّر سعر «'+r.name+'» من '+money(r.old)+' لـ '+money(r.new),'success');
      var fresh=await rpc('price_quick_context');if(fresh&&fresh.allowed){var nb=bar(barEl,fresh);barEl.remove();void nb;}
    }catch(e2){busy=false;f.querySelector('[data-qp-save]').disabled=false;err.textContent=(e2&&e2.message)||'حصل خطأ';}};
  sel.focus();}
async function mount(el,scope){if(!el||!el.parentNode||(scope&&scope!=='center'&&scope!=='all'))return;
  var prev=el.parentNode.querySelector(':scope > [data-quick-price]');if(prev)prev.remove();
  try{var ctx=await rpc('price_quick_context');if(!ctx||!ctx.allowed||!el.isConnected)return;if(el.parentNode.querySelector(':scope > [data-quick-price]'))return;bar(el,ctx);}catch(_e){}}
P.render=function(el,scope){var r=orig.apply(this,arguments);mount(el,scope);return r;};
P._quickPrice={mount:mount,open:open};
})(window);
