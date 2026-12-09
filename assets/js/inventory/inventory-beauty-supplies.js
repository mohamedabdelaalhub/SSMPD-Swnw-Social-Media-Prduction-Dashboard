/* «خامات التجميل» — the beauty-session consumables card on the assigned doctor's personal home (owner 2026-12-09,
   docs/owner-decisions/02-work-and-accounts/2026-12-09-beauty-supplies-lenos.md). Swnw Calm.
   Each item (category «خامات التجميل», not billed to the patient) shows the ml left and two buttons:
     «قرب يخلص» → public.beauty_supplies_report(item,'low')   : one inventory alert + one purchase request for 1 pack (last supplier)
     «خلص»      → confirm window (✕) → beauty_supplies_report(item,'empty'): the remaining ml recorded as her consumption + the same
   The server refuses anyone but the assigned doctor or inventory staff; the card itself shows only when the server says «doctor».
   Read: public.beauty_supplies_card(). Mounted by personal-home.js into [data-beauty-supplies] (SSMPDBeautySupplies.mountHome). */
(function(w,d){'use strict';
if(w.SSMPDBeautySupplies)return;
var last=null,busy={};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function qn(n){return Number(n||0).toLocaleString('en-US',{maximumFractionDigits:1});}
function norm(s){return String(s||'').toLowerCase().replace(/[ً-ْـ]/g,'').replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[٠-٩]/g,function(c){return String('٠١٢٣٤٥٦٧٨٩'.indexOf(c));}).trim();}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(n,a){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc(n,a||{})).then(function(r){if(r&&r.error)throw r.error;return r&&r.data;});}
function state(i){var left=Number(i.remaining||0),min=Number(i.minimum||0);
 if(left<=0)return {cls:'red',txt:'خلص'};if(left<min)return {cls:'orange',txt:'تحت الحد'};if(i.request)return {cls:'blue',txt:'اتطلب'};return {cls:'green',txt:'متاح'};}
function row(i){var s=state(i),left=Number(i.remaining||0),pack=Number(i.pack||0),pct=pack>0?Math.max(0,Math.min(100,Math.round(left/pack*100))):0;
 return '<li class="bsc-row" data-bsc-row="'+esc(i.id)+'" data-bsc-name="'+esc(norm(i.name))+'">'+
  '<div class="bsc-main"><b class="bsc-name">'+esc(i.name)+'</b><span class="calm-status '+s.cls+'">'+s.txt+'</span></div>'+
  '<div class="bsc-left"><span class="bsc-ml" dir="ltr"><b>'+qn(left)+'</b> '+esc(i.unit||'ml')+'</span><span class="bsc-of">من <span dir="ltr">'+qn(pack)+' '+esc(i.unit||'ml')+'</span> في العبوة · الحد <span dir="ltr">'+qn(i.minimum)+' '+esc(i.unit||'ml')+'</span></span>'+
  '<span class="bsc-bar" aria-hidden="true"><i style="width:'+pct+'%"></i></span></div>'+
  (i.request?'<p class="bsc-note">فيه طلب شراء مفتوح'+(i.supplier?' من '+esc(i.supplier):'')+'</p>':'')+
  '<div class="bsc-acts"><button type="button" class="calm-btn soft" data-bsc-low="'+esc(i.id)+'">قرب يخلص</button>'+
  '<button type="button" class="calm-btn outline" data-bsc-empty="'+esc(i.id)+'"'+(left<=0?' disabled':'')+'>خلص</button></div></li>';}
function html(c){var items=c.items||[];
 return '<section class="ph-card calm bsc" data-bsc aria-label="خامات التجميل"><div class="bsc-head"><span class="calm-halo violet" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M9 3h6M10 3v4l-4 9a3 3 0 0 0 3 4h6a3 3 0 0 0 3-4l-4-9V3"/><path d="M7.5 14h9"/></svg></span>'+
  '<div><h2>خامات التجميل</h2><p>اللي فاضل من كل خامة. دوسي «قرب يخلص» أو «خلص» — بيوصل طلب شراء لشروق والحسابات.</p></div></div>'+
  (items.length>6?'<div class="calm-search bsc-search"><span aria-hidden="true">⌕</span><input type="search" data-bsc-q placeholder="دوّري باسم الخامة" aria-label="بحث في خامات التجميل"></div>':'')+
  (items.length?'<ul class="bsc-list">'+items.map(row).join('')+'</ul><p class="bsc-empty" data-bsc-none hidden>مفيش خامة بالاسم ده</p>':'<p class="bsc-empty">مفيش خامات تجميل متسجلة لسه</p>')+'</section>';}
function find(id){return ((last&&last.data&&last.data.items)||[]).filter(function(i){return i.id===id;})[0];}
function report(id,action,btn){if(busy[id])return Promise.resolve();busy[id]=true;if(btn)btn.disabled=true;
 return rpc('beauty_supplies_report',{p_item:id,p_action:action}).then(function(r){var i=find(id)||{};
   var msg=action==='empty'?'اتسجل إن «'+(i.name||'')+'» خلص'+(Number(r&&r.consumed)>0?' ('+qn(r.consumed)+' '+(i.unit||'ml')+' استهلاك)':''):'اتبلّغ إن «'+(i.name||'')+'» قرب يخلص';
   msg+=r&&r.request_created?' — واتعمل طلب شراء عبوة'+(r.supplier?' من '+r.supplier:''):r&&r.request_id?' — طلب الشراء موجود بالفعل':' — مفيش مورد سابق، المخزن هيطلبه';
   toast(msg,'success');busy[id]=false;return refresh();})
  .catch(function(e){busy[id]=false;if(btn)btn.disabled=false;toast((e&&e.message)||'تعذر التسجيل','error');});}
function confirmEmpty(id,btn){var i=find(id);if(!i)return;var old=d.querySelector('[data-bsc-confirm]');if(old)old.remove();
 var back=d.createElement('div');back.className='bsc-back calm';back.setAttribute('data-bsc-confirm','');
 back.innerHTML='<div class="bsc-dialog calm-card" role="dialog" aria-modal="true" aria-labelledby="bsc-dt"><span class="bsc-grip" aria-hidden="true"></span>'+
  '<button type="button" class="calm-icon-btn bsc-x" data-bsc-close aria-label="إغلاق">✕</button>'+
  '<span class="calm-halo orange" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M12 8v5M12 16.5v.5"/><circle cx="12" cy="12" r="9"/></svg></span>'+
  '<h3 id="bsc-dt">«'+esc(i.name)+'» خلص؟</h3><p>الباقي <b dir="ltr">'+qn(i.remaining)+' '+esc(i.unit||'ml')+'</b> هيتسجل استهلاك باسمك، وبيتعمل طلب شراء عبوة جديدة'+(i.supplier?' من '+esc(i.supplier):'')+' لو مفيش طلب مفتوح.</p>'+
  '<div class="bsc-dacts"><button type="button" class="calm-btn quiet" data-bsc-close>رجوع</button><button type="button" class="calm-btn primary" data-bsc-yes>أيوه خلص</button></div></div>';
 function close(){back.remove();d.removeEventListener('keydown',key);if(btn&&btn.isConnected)btn.focus();}
 function key(e){if(e.key==='Escape')close();}
 back.addEventListener('click',function(e){if(e.target===back||e.target.closest('[data-bsc-close]'))return close();
  var y=e.target.closest('[data-bsc-yes]');if(y){y.disabled=true;report(id,'empty',btn).then(close);}});
 d.addEventListener('keydown',key);d.body.appendChild(back);var x=back.querySelector('[data-bsc-yes]');if(x)x.focus();}
function wire(slot){slot.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('[data-bsc-low],[data-bsc-empty]');if(!t)return;
  if(t.hasAttribute('data-bsc-low'))report(t.getAttribute('data-bsc-low'),'low',t);else confirmEmpty(t.getAttribute('data-bsc-empty'),t);});
 slot.addEventListener('input',function(e){if(!e.target.matches('[data-bsc-q]'))return;var q=norm(e.target.value),any=false;
  slot.querySelectorAll('[data-bsc-row]').forEach(function(r){var ok=!q||r.getAttribute('data-bsc-name').indexOf(q)>=0;r.hidden=!ok;if(ok)any=true;});
  var none=slot.querySelector('[data-bsc-none]');if(none)none.hidden=any;});}
function draw(slot,c){var q=slot.querySelector('[data-bsc-q]'),qv=q?q.value:'';slot.innerHTML=html(c);slot.hidden=false;
 if(!slot.__bscWired){wire(slot);slot.__bscWired=true;}
 var nq=slot.querySelector('[data-bsc-q]');if(nq&&qv){nq.value=qv;nq.dispatchEvent(new Event('input',{bubbles:true}));}}
function load(slot,admin){return rpc('beauty_supplies_card').then(function(c){if(!slot.isConnected||!last||last.slot!==slot||last.admin!==admin)return;
   if(!c||!c.allowed||!c.doctor){slot.hidden=true;slot.innerHTML='';return;}last.data=c;draw(slot,c);})
  .catch(function(){if(slot.isConnected){slot.hidden=true;slot.innerHTML='';}});}
function refresh(){if(!last||!last.slot||!last.slot.isConnected)return Promise.resolve();return load(last.slot,last.admin);}
function mountHome(root,admin){var slot=root&&root.querySelector('[data-beauty-supplies]');if(!slot||!admin)return Promise.resolve();
 slot.hidden=true;slot.innerHTML='';last={slot:slot,admin:admin,data:null};return load(slot,admin);}
w.SSMPDBeautySupplies={mountHome:mountHome,refresh:refresh};
})(window,document);
