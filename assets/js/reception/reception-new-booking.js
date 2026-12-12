/* «حجز جديد» in the bookings timeline (owner 2026-12-11, via the main chat: «بدل حجز موعد نخليه حجز جديد ولما يدوس عليه يطلعله حجز
   موعد/بيع مستلزمات … ولو اختار بيع مستلزمات يطلعله شاشة بيع المستلزم ويبقي عنده اوبشن يبيع اي مستلزم من اي مخزن وما يظهرش فيها بقا
   الطبيب والموعد … بيع المستلزم بيحصل فوري ويتحصل فوري»; sample approved «موافق، 1 ب و 2 أ»; mockup
   docs/ui-references/mockups/reception-new-booking-sale.html).
   - The timeline's header button reads «حجز جديد» for the roles that may sell supplies (SSMPDSupplySale.can()) in the LIVE workspace;
     a tap opens a small chooser: «حجز موعد» = the same booking window as before (untouched), «بيع مستلزمات» = the sale screen below.
     Everyone else, and the trial workspace, keep «حجز موعد» going straight to the booking window.
   - «بيع مستلزمات» (RPC public.clinic_reception_supply_sale, 20261211600000 + 20261211800000): the buyer (search by name / file /
     phone, or «ملف سريع» = name + phone (+ the age every new file needs) through the usual archive file + 'patient_attach'), the items from EVERY sale store (typing
     search, store and stock on each result), quantities, the payment method, «بيع وتحصيل». No doctor, no appointment, no cost price.
     «بيع وتحصيل» = ONE separate invoice ('sell'), then the usual «تسجيل تحصيل» window opens on that invoice with the method picked
     here (its review / proof / shift guards stay — owner 2026-11-27 «راجع وعدّل قبل ما الفلوس تتحرك»), then the receipt.
   - «مخازن البيع» (super_admin / general_manager, 'stores' / 'set_stores'): tick the stores reception may sell from.
   window.SSMPDNewBooking = {on(data), choose(), sale()}. */
(function(w,d){'use strict';
if(w.SSMPDNewBooking)return;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return Number(n||0).toLocaleString('en-US',{maximumFractionDigits:2});}
function qty(n){return Number(n||0).toLocaleString('en-US',{maximumFractionDigits:3});}
function uuid(){return w.crypto&&w.crypto.randomUUID?w.crypto.randomUUID():'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g,function(){return (Math.random()*16|0).toString(16);});}
function norm(s){return String(s||'').toLowerCase().replace(/[ً-ْـ]/g,'').replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي')
 .replace(/[٠-٩]/g,function(c){return String(c.charCodeAt(0)-0x660);}).trim();}
function msg(e){return (e&&(e.message||e.hint))||'تعذر تنفيذ الإجراء';}
function toast(t,kind){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(t,kind);}
function rpc(action,ws,payload){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذر الاتصال'));
 return Promise.resolve(c.rpc('clinic_reception_supply_sale',{p_workspace:ws,p_action:action,p_payload:payload||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function ctxNow(){var R=w.SSMPDReception;return R&&R.ctx?R.ctx():null;}
function on(data){var S=w.SSMPDSupplySale;data=data||((ctxNow()||{}).data);
 return !!(S&&S.can&&S.can()&&data&&data.workspace&&data.workspace.mode==='live');}
var ICON={x:'<path d="M6 6l12 12M18 6L6 18"/>',back:'<path d="M9 6l6 6-6 6"/>',cal:'<rect x="4" y="5" width="16" height="15" rx="2"/><path d="M8 3v4M16 3v4M4 10h16"/>',
 bag:'<path d="M6 8h12l-1 12H7L6 8z"/><path d="M9 8a3 3 0 0 1 6 0"/>',plus:'<path d="M12 5v14M5 12h14"/>',minus:'<path d="M5 12h14"/>',
 search:'<circle cx="11" cy="11" r="6"/><path d="M20 20l-4-4"/>',user:'<circle cx="12" cy="8" r="4"/><path d="M4 20c1.5-4 4.5-6 8-6s6.5 2 8 6"/>',
 ok:'<path d="M5 12l5 5 9-10"/>',gear:'<circle cx="12" cy="12" r="3"/><path d="M12 3v3M12 18v3M3 12h3M18 12h3M5.6 5.6l2.1 2.1M16.3 16.3l2.1 2.1M5.6 18.4l2.1-2.1M16.3 7.7l2.1-2.1"/>'};
function ic(n){return '<svg viewBox="0 0 24 24" aria-hidden="true">'+ICON[n]+'</svg>';}

function css(){if(d.getElementById('nb-css'))return;var s=d.createElement('style');s.id='nb-css';s.textContent=
 '.nb-ov{position:fixed;inset:0;z-index:1200;display:flex;align-items:flex-end;justify-content:center;background:rgba(22,33,46,.32);'+
 '--nb-blue:#0F369D;--nb-tint:#EEF2FB;--nb-ink:#16212E;--nb-ink2:#4A5261;--nb-ink3:#8A919C;--nb-line:#E9ECF1;--nb-sunk:#F6F7F9;--nb-red:#D0402A;'+
 'font-family:"Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif;color:var(--nb-ink)}'+
 '.nb-ov[hidden]{display:none}.nb-ov svg{width:18px;height:18px;flex:none;fill:none;stroke:currentColor;stroke-width:1.75;stroke-linecap:round;stroke-linejoin:round}'+
 '.nb-ov .num{direction:ltr;unicode-bidi:isolate;white-space:nowrap}'+
 '.nb-sheet{background:#fff;border-radius:20px;box-shadow:0 -12px 40px rgba(22,33,46,.18);padding:16px;margin:16px;width:min(480px,calc(100% - 32px));display:flex;flex-direction:column;gap:12px}'+
 '.nb-h{display:flex;align-items:center;gap:12px}.nb-h h2{flex:1;font-size:16px;margin:0;line-height:1.4}.nb-h small{display:block;font-size:12px;color:var(--nb-ink3);font-weight:400}'+
 '.nb-ib{width:40px;height:40px;border-radius:12px;display:inline-grid;place-items:center;background:var(--nb-sunk);color:var(--nb-ink2);border:0;cursor:pointer}'+
 '.nb-choice{display:flex;align-items:center;gap:12px;padding:16px;border-radius:14px;border:1px solid var(--nb-line);background:#fff;text-align:start;width:100%;cursor:pointer;font:inherit;color:inherit}'+
 '.nb-choice:focus-visible,.nb-ov button:focus-visible,.nb-ov input:focus-visible{outline:2px solid var(--nb-blue);outline-offset:2px}'+
 '.nb-halo{width:44px;height:44px;border-radius:50%;display:grid;place-items:center;background:var(--nb-tint);color:var(--nb-blue);flex:none}'+
 '.nb-halo.pos{background:color-mix(in srgb,var(--c-positive) 12%,#fff);color:var(--c-positive)}'+
 '.nb-choice b{display:block;font-size:16px}.nb-choice small{display:block;color:var(--nb-ink2);font-size:13px;line-height:1.5}'+
 '.nb-full{position:fixed;inset:0;z-index:1200;background:#EEF0F3;display:flex;flex-direction:column;font-family:"Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif;color:var(--nb-ink);'+
 '--nb-blue:#0F369D;--nb-tint:#EEF2FB;--nb-ink:#16212E;--nb-ink2:#4A5261;--nb-ink3:#8A919C;--nb-line:#E9ECF1;--nb-sunk:#F6F7F9;--nb-red:#D0402A}'+
 '.nb-full[hidden]{display:none}.nb-full svg{width:18px;height:18px;flex:none;fill:none;stroke:currentColor;stroke-width:1.75;stroke-linecap:round;stroke-linejoin:round}'+
 '.nb-full .num{direction:ltr;unicode-bidi:isolate;white-space:nowrap}'+
 '.nb-bar{display:flex;align-items:center;gap:12px;padding:12px 16px;background:#fff;border-bottom:1px solid var(--nb-line)}.nb-bar h2{flex:1;font-size:16px;margin:0;line-height:1.4}'+
 '.nb-bar small{display:block;font-size:12px;color:var(--nb-ink3);font-weight:400}'+
 '.nb-body{flex:1;overflow:auto;padding:16px;display:flex;flex-direction:column;gap:16px;width:100%;max-width:640px;margin:0 auto;box-sizing:border-box}'+
 '.nb-card{background:#fff;border-radius:20px;box-shadow:0 1px 2px rgba(22,33,46,.04),0 12px 32px rgba(22,33,46,.06);padding:16px;display:flex;flex-direction:column;gap:12px}'+
 '.nb-card h3{font-size:14px;margin:0;display:flex;align-items:center;gap:8px}.nb-step{width:24px;height:24px;border-radius:50%;background:var(--nb-tint);color:var(--nb-blue);display:inline-grid;place-items:center;font-size:12px}'+
 '.nb-card h3 .nb-gear{margin-inline-start:auto}'+
 '.nb-btn{display:inline-flex;align-items:center;justify-content:center;gap:8px;min-height:40px;padding:0 16px;border-radius:12px;font:inherit;font-size:14px;font-weight:700;white-space:nowrap;border:1px solid transparent;cursor:pointer}'+
 '.nb-btn.primary{background:var(--nb-blue);color:#fff}.nb-btn.outline{background:#fff;border-color:var(--nb-line);color:var(--nb-ink)}.nb-btn.soft{background:var(--nb-tint);color:var(--nb-blue)}'+
 '.nb-btn.quiet{background:none;color:var(--nb-blue);padding:0;min-height:32px}.nb-btn.big{min-height:52px;border-radius:999px;font-size:16px;width:100%}.nb-btn[disabled]{opacity:.55;cursor:default}'+
 '.nb-search{display:flex;align-items:center;gap:8px;min-height:44px;padding:0 12px;border-radius:12px;background:var(--nb-sunk);color:var(--nb-ink3)}'+
 '.nb-search input{flex:1;min-width:0;border:0;background:none;font:inherit;font-size:14px;color:var(--nb-ink);min-height:40px}.nb-search input:focus{outline:none}'+
 '.nb-buyer{display:flex;align-items:center;gap:12px;padding:12px;border-radius:14px;background:var(--nb-sunk)}'+
 '.nb-av{width:40px;height:40px;border-radius:50%;background:var(--nb-tint);color:var(--nb-blue);display:grid;place-items:center;font-weight:700;flex:none}'+
 '.nb-buyer div{flex:1;min-width:0}.nb-buyer b{display:block}.nb-buyer small,.nb-res small,.nb-line small{font-size:12px;color:var(--nb-ink3)}'+
 '.nb-res{display:flex;flex-direction:column;border:1px solid var(--nb-line);border-radius:14px;overflow:hidden}.nb-res:empty{display:none}'+
 '.nb-r{display:flex;align-items:center;gap:8px;padding:12px;border:0;border-bottom:1px solid #F1F3F6;background:#fff;font:inherit;color:inherit;text-align:start;width:100%;cursor:pointer}'+
 '.nb-r:last-child{border-bottom:0}.nb-r div{flex:1;min-width:0}.nb-r b{display:block;font-size:13px}'+
 '.nb-store{display:inline-block;font-size:12px;padding:0 8px;border-radius:999px;background:var(--nb-tint);color:var(--nb-blue);font-weight:700}'+
 '.nb-price{font-weight:700;font-size:13px}.nb-add{width:32px;height:32px;border-radius:50%;background:var(--nb-blue);color:#fff;display:grid;place-items:center;flex:none}.nb-add svg{width:16px;height:16px}'+
 '.nb-line{display:flex;align-items:center;gap:8px;padding:12px;border-radius:14px;background:var(--nb-sunk)}.nb-line>div{flex:1;min-width:0}.nb-line b{display:block;font-size:13px}'+
 '.nb-qty{display:inline-flex;align-items:center;border:1px solid var(--nb-line);border-radius:999px;background:#fff;min-height:32px}'+
 '.nb-qty button{width:30px;height:30px;display:grid;place-items:center;color:var(--nb-ink2);background:none;border:0;cursor:pointer}.nb-qty button svg{width:14px;height:14px}'+
 '.nb-qty input{width:44px;border:0;text-align:center;font:inherit;font-weight:700;font-size:13px;background:none;direction:ltr}'+
 '.nb-ltot{font-weight:700;font-size:13px;min-width:56px;text-align:end}.nb-x{width:32px;height:32px;border-radius:10px;display:grid;place-items:center;background:none;border:0;color:var(--nb-ink3);cursor:pointer}'+
 '.nb-pays{display:flex;gap:8px;flex-wrap:wrap}.nb-pay{min-height:40px;padding:0 16px;border-radius:999px;border:1px solid var(--nb-line);background:#fff;font:inherit;font-weight:700;font-size:13px;cursor:pointer}'+
 '.nb-pay[aria-pressed="true"]{background:var(--nb-blue);border-color:var(--nb-blue);color:#fff}'+
 '.nb-tot{display:flex;align-items:center;justify-content:space-between;font-weight:700;font-size:16px}.nb-note{font-size:13px;color:var(--nb-ink2);margin:0}'+
 '.nb-check{display:flex;gap:8px;align-items:center;font-size:13px}.nb-err{color:var(--nb-red);font-size:13px;margin:0}.nb-err:empty{display:none}'+
 '.nb-form{display:grid;gap:8px}.nb-form label{display:grid;gap:4px;font-size:13px;color:var(--nb-ink2)}'+
 '.nb-form input{min-height:40px;border:1px solid var(--nb-line);border-radius:12px;padding:0 12px;font:inherit;color:var(--nb-ink)}'+
 '.nb-done{align-items:center;text-align:center}.nb-big{width:64px;height:64px;border-radius:50%;display:grid;place-items:center;background:color-mix(in srgb,var(--c-positive) 12%,#fff);color:var(--c-positive)}'+
 '.nb-big svg{width:32px;height:32px}.nb-rows{width:100%;display:flex;flex-direction:column;gap:8px;text-align:start}'+
 '.nb-rows>div{display:flex;justify-content:space-between;gap:8px;font-size:13px}.nb-rows>div>span{color:var(--nb-ink2)}'+
 '.nb-acts{display:flex;flex-direction:column;gap:8px;width:100%}.nb-ok{color:var(--c-positive);font-weight:700}.nb-warn{color:#B8410F;font-weight:700}'+
 '.nb-stores{display:flex;flex-direction:column;gap:8px}.nb-stores label{display:flex;align-items:center;gap:8px;padding:12px;border-radius:12px;background:var(--nb-sunk)}';
 d.head.appendChild(s);}

/* ── focus trap + Esc for an overlay ── */
function trap(root,onEsc){root.addEventListener('keydown',function(e){if(e.key==='Escape'){e.preventDefault();onEsc();return;}
 if(e.key!=='Tab')return;var f=[].filter.call(root.querySelectorAll('button,input,select,[tabindex]'),function(x){return !x.disabled&&x.offsetParent!==null;});if(!f.length)return;
 var a=f[0],b=f[f.length-1];if(e.shiftKey&&d.activeElement===a){e.preventDefault();b.focus();}else if(!e.shiftKey&&d.activeElement===b){e.preventDefault();a.focus();}});}

/* ── the chooser ── */
var pass=false;
function choose(btn){css();var back=d.activeElement;
 var ov=d.createElement('div');ov.className='nb-ov';ov.setAttribute('data-nb-chooser','');
 ov.innerHTML='<div class="nb-sheet" role="dialog" aria-modal="true" aria-labelledby="nb-ch-t"><div class="nb-h"><h2 id="nb-ch-t">حجز جديد</h2>'+
  '<button type="button" class="nb-ib" data-nb-close aria-label="إغلاق">'+ic('x')+'</button></div>'+
  '<button type="button" class="nb-choice" data-nb-pick="book"><span class="nb-halo">'+ic('cal')+'</span><span><b>حجز موعد</b><small>دكتور وخدمة وميعاد — زي الحجز العادي</small></span></button>'+
  '<button type="button" class="nb-choice" data-nb-pick="sale"><span class="nb-halo pos">'+ic('bag')+'</span><span><b>بيع مستلزمات</b><small>بيع فوري من المخزن وتحصيل على طول، من غير دكتور ولا ميعاد</small></span></button></div>';
 function close(){ov.remove();if(back&&back.focus&&back.isConnected)back.focus();}
 ov.addEventListener('click',function(e){if(e.target===ov)close();});
 ov.querySelector('[data-nb-close]').onclick=close;
 ov.querySelector('[data-nb-pick="book"]').onclick=function(){ov.remove();pass=true;if(btn&&btn.isConnected)btn.click();else{var c=ctxNow();if(c&&c.book)c.book();}pass=false;};
 ov.querySelector('[data-nb-pick="sale"]').onclick=function(){ov.remove();sale({back:function(){choose(btn);}});};
 trap(ov,close);d.body.appendChild(ov);ov.querySelector('[data-nb-pick="book"]').focus();return ov;}

d.addEventListener('click',function(e){var b=e.target&&e.target.closest&&e.target.closest('.rx-tl-book[data-rx-action="book"]');
 if(!b||pass||!on())return;e.preventDefault();e.stopPropagation();if(e.stopImmediatePropagation)e.stopImmediatePropagation();choose(b);},true);

/* ── «بيع مستلزمات»: the immediate sale ── */
var METHODS=[['cash','كاش'],['pos','فيزا'],['instapay','إنستاباي'],['wallet','محفظة']];
function sale(o){o=o||{};var c=ctxNow();
 if(!w.SSMPDSupplySale||!w.SSMPDSupplySale.can()){toast('بيع المستلزمات للاستقبال والإدارة بس','error');return null;}
 if(!c||!c.workspace||!on(c.data)){toast('بيع المستلزمات في المساحة الفعلية بس — افتح الاستقبال الأول','error');return null;}
 css();var ws=c.workspace,back=d.activeElement;
 var st={ctx:null,buyer:null,hits:[],q:'',iq:'',seq:0,lines:[],method:'cash',ok:false,quick:false,busy:false,token:null,sale:null,paid:false,payment:null,stores:null};
 var ov=d.createElement('div');ov.className='nb-full';ov.setAttribute('data-nb-sale','');ov.setAttribute('role','dialog');ov.setAttribute('aria-modal','true');ov.setAttribute('aria-labelledby','nb-s-t');
 d.body.appendChild(ov);trap(ov,function(){if(st.stores)closeStores();else close();});
 function close(){ov.remove();if(c.load&&st.sale)c.load();if(back&&back.focus&&back.isConnected)back.focus();}
 function bar(title,sub,backFn){return '<div class="nb-bar">'+(backFn?'<button type="button" class="nb-ib" data-nb-back aria-label="رجوع">'+ic('back')+'</button>':'')+
  '<h2 id="nb-s-t">'+esc(title)+(sub?'<small>'+esc(sub)+'</small>':'')+'</h2><button type="button" class="nb-ib" data-nb-close aria-label="إغلاق">'+ic('x')+'</button></div>';}
 function wireBar(backFn){ov.querySelector('[data-nb-close]').onclick=close;var b=ov.querySelector('[data-nb-back]');if(b)b.onclick=backFn;}
 function err(t){var e=ov.querySelector('[data-nb-err]');if(e)e.textContent=t||'';}
 function item(id){return (st.ctx.items||[]).find(function(i){return i.id===id;});}
 function store(id){return (st.ctx.locations||[]).find(function(l){return l.id===id;})||{};}
 function avail(it,l){return Number(((it&&it.stock)||{})[l]||0);}
 function total(){return st.lines.reduce(function(a,x){var it=item(x.item_id);return a+(it?Math.round(Number(x.quantity||0)*Number(it.sale_price)*100)/100:0);},0);}
 /* the server before 20261211800000 sells every line from ONE store */
 function multi(){return !!(st.ctx&&Object.prototype.hasOwnProperty.call(st.ctx,'stores_admin'));}

 ov.innerHTML=bar('بيع مستلزمات','بيع فوري من مخازن البيع',o.back)+'<div class="nb-body"><p class="nb-note">جاري التحميل…</p></div>';
 wireBar(function(){ov.remove();if(o.back)o.back();});
 function loadCtx(){return rpc('context',ws,{}).then(function(r){st.ctx=r||{};draw();}).catch(function(e){ov.querySelector('.nb-body').innerHTML='<p class="nb-err">'+esc(msg(e))+'</p>';});}
 loadCtx();

 function buyerHtml(){
  if(st.buyer)return '<div class="nb-buyer" data-nb-buyer><span class="nb-av">'+esc((st.buyer.name||'؟').trim().charAt(0))+'</span><div><b>'+esc(st.buyer.name)+'</b><small>ملف <span class="num">'+esc(st.buyer.file_no||'')+'</span>'+
   (st.buyer.phone?' · <span class="num">'+esc(st.buyer.phone)+'</span>':'')+'</small></div><button type="button" class="nb-btn quiet" data-nb-change>تغيير</button></div>';
  if(st.quick)return '<div class="nb-form" data-nb-quick><label>اسم المشتري<input data-nb-qname maxlength="120" autocomplete="off"></label>'+
   '<label>تليفون المشتري<input data-nb-qphone inputmode="tel" dir="ltr" maxlength="20" autocomplete="off"></label>'+
   '<label>سن المشتري<input data-nb-qage inputmode="numeric" dir="ltr" maxlength="3" autocomplete="off"></label>'+
   '<div class="nb-pays"><button type="button" class="nb-btn primary" data-nb-qsave>اعمل الملف</button><button type="button" class="nb-btn outline" data-nb-qcancel>رجوع للبحث</button></div></div>';
  return '<label class="nb-search">'+ic('search')+'<input type="search" data-nb-q placeholder="اسم المشتري أو رقم ملفه أو تليفونه" autocomplete="off" aria-label="ابحث عن المشتري" value="'+esc(st.q)+'"></label>'+
   '<div class="nb-res" data-nb-hits></div><p class="nb-note">عميل بدون ملف؟ <button type="button" class="nb-btn quiet" data-nb-quick-open>إنشاء ملف سريع بالاسم والتليفون</button></p>';}
 function results(){var t=norm(st.iq);if(t.length<1)return [];var out=[];
  (st.ctx.items||[]).forEach(function(it){if(norm(it.name).indexOf(t)<0)return;(st.ctx.locations||[]).forEach(function(l){var n=avail(it,l.id);if(n>0)out.push({it:it,l:l,n:n});});});
  return out.slice(0,30);}
 function hitsHtml(){return results().map(function(r){return '<button type="button" class="nb-r" data-nb-add="'+esc(r.it.id)+'" data-nb-loc="'+esc(r.l.id)+'"><div><b>'+esc(r.it.name)+'</b>'+
  '<small><span class="nb-store">'+esc(r.l.name)+'</span> · متاح <span class="num">'+qty(r.n)+'</span></small></div><span class="nb-price"><span class="num">'+money(r.it.sale_price)+'</span> ج</span>'+
  '<span class="nb-add" aria-hidden="true">'+ic('plus')+'</span></button>';}).join('');}
 function linesHtml(){if(!st.lines.length)return '<p class="nb-note" data-nb-empty>ابحث عن الصنف واضغط + للإضافة.</p>';
  return st.lines.map(function(x,i){var it=item(x.item_id)||{},a=avail(it,x.location_id),over=Number(x.quantity)>a;
   return '<div class="nb-line" data-nb-line="'+i+'"><div><b>'+esc(it.name)+'</b><small>'+esc(store(x.location_id).name||'')+' · <span class="num">'+money(it.sale_price)+'</span> ج للواحدة'+
    (over?' · <span class="nb-warn">المتاح <span class="num">'+qty(a)+'</span> بس</span>':'')+'</small></div>'+
    '<span class="nb-qty"><button type="button" data-nb-dec aria-label="قلّل">'+ic('minus')+'</button><input data-nb-n inputmode="decimal" aria-label="كمية الصنف" value="'+esc(x.quantity)+'">'+
    '<button type="button" data-nb-inc aria-label="زوّد">'+ic('plus')+'</button></span>'+
    '<span class="nb-ltot"><span class="num">'+money(Math.round(Number(x.quantity||0)*Number(it.sale_price||0)*100)/100)+'</span> ج</span>'+
    '<button type="button" class="nb-x" data-nb-drop aria-label="شيل الصنف">'+ic('x')+'</button></div>';}).join('');}
 function draw(){
  if(!(st.ctx.locations||[]).length){ov.querySelector('.nb-body').innerHTML='<div class="nb-card"><p class="nb-err" data-nb-nostore>مفيش مخزن بيع متحدد. اطلب من الإدارة تعلّم المخازن اللي «يتباع منها».</p>'+
   (st.ctx.stores_admin?'<button type="button" class="nb-btn soft" data-nb-stores>'+ic('gear')+' مخازن البيع</button>':'')+'</div>';wire();return;}
  ov.querySelector('.nb-body').innerHTML=
   '<section class="nb-card"><h3><span class="nb-step">1</span>المشتري</h3><div data-nb-buyer-box>'+buyerHtml()+'</div></section>'+
   '<section class="nb-card"><h3><span class="nb-step">2</span>الأصناف'+(st.ctx.stores_admin?'<button type="button" class="nb-btn quiet nb-gear" data-nb-stores>'+ic('gear')+' مخازن البيع</button>':'')+'</h3>'+
   '<label class="nb-search">'+ic('search')+'<input type="search" data-nb-iq placeholder="اكتب اسم الصنف — من كل مخازن البيع" autocomplete="off" aria-label="ابحث عن الصنف" value="'+esc(st.iq)+'"></label>'+
   '<div class="nb-res" data-nb-items>'+hitsHtml()+'</div><div data-nb-lines style="display:flex;flex-direction:column;gap:8px">'+linesHtml()+'</div></section>'+
   '<section class="nb-card"><h3><span class="nb-step">3</span>الدفع</h3><div class="nb-pays" role="group" aria-label="طريقة الدفع">'+
   METHODS.map(function(m){return '<button type="button" class="nb-pay" data-nb-method="'+m[0]+'" aria-pressed="'+(st.method===m[0])+'">'+m[1]+'</button>';}).join('')+'</div>'+
   '<p class="nb-note">الكاش والفيزا على ورديتك المفتوحة. هتراجع المبلغ في شباك التحصيل قبل ما الفلوس تتسجل.</p>'+
   '<label class="nb-check"><input type="checkbox" data-nb-ok'+(st.ok?' checked':'')+'> المشتري وافق على السعر</label>'+
   '<div class="nb-tot"><span>الإجمالي</span><span data-nb-total><span class="num">'+money(total())+'</span> ج</span></div></section>'+
   '<p class="nb-err" data-nb-err role="alert"></p>'+
   '<button type="button" class="nb-btn primary big" data-nb-sell>بيع وتحصيل <span class="num" data-nb-sell-n>'+money(total())+'</span> ج</button>'+
   '<button type="button" class="nb-btn quiet" data-nb-history>مبيعات المستلزمات وإرجاع</button>';
  wire();}
 function paintTotals(){var t=money(total());var a=ov.querySelector('[data-nb-total]');if(a)a.innerHTML='<span class="num">'+t+'</span> ج';var b=ov.querySelector('[data-nb-sell-n]');if(b)b.textContent=t;}
 function paintLines(){var box=ov.querySelector('[data-nb-lines]');if(box){box.innerHTML=linesHtml();wireLines();}paintTotals();}
 function paintBuyer(){var box=ov.querySelector('[data-nb-buyer-box]');if(box){box.innerHTML=buyerHtml();wireBuyer();}}
 function paintHits(){var box=ov.querySelector('[data-nb-hits]');if(!box)return;box.innerHTML=st.hits.map(function(p){return '<button type="button" class="nb-r" data-nb-who="'+esc(p.id)+'"><span class="nb-av">'+ic('user')+'</span><div><b>'+esc(p.name)+'</b>'+
  '<small>ملف <span class="num">'+esc(p.file_no)+'</span>'+(p.phone?' · <span class="num">'+esc(p.phone)+'</span>':'')+'</small></div></button>';}).join('');
  box.querySelectorAll('[data-nb-who]').forEach(function(b){b.onclick=function(){st.buyer=st.hits.find(function(p){return p.id===b.dataset.nbWho;})||null;st.hits=[];err('');paintBuyer();};});}
 function wireBuyer(){var q=ov.querySelector('[data-nb-q]');
  if(q)q.oninput=function(){st.q=q.value;var v=q.value.trim(),n=++st.seq;if(v.length<2){st.hits=[];paintHits();return;}
   setTimeout(function(){if(n!==st.seq)return;rpc('patients',ws,{q:v}).then(function(r){if(n!==st.seq)return;st.hits=r||[];paintHits();err(st.hits.length?'':'مفيش ملف بالبحث ده — اعمل «ملف سريع»');}).catch(function(e){err(msg(e));});},250);};
  var ch=ov.querySelector('[data-nb-change]');if(ch)ch.onclick=function(){st.buyer=null;st.q='';st.hits=[];paintBuyer();var x=ov.querySelector('[data-nb-q]');if(x)x.focus();};
  var qo=ov.querySelector('[data-nb-quick-open]');if(qo)qo.onclick=function(){st.quick=true;paintBuyer();var x=ov.querySelector('[data-nb-qname]');if(x){x.value=/\d/.test(st.q)?'':st.q;x.focus();}};
  var qc=ov.querySelector('[data-nb-qcancel]');if(qc)qc.onclick=function(){st.quick=false;paintBuyer();};
  var qs=ov.querySelector('[data-nb-qsave]');if(qs)qs.onclick=function(){if(st.busy)return;var name=ov.querySelector('[data-nb-qname]').value.trim().replace(/\s+/g,' '),phone=ov.querySelector('[data-nb-qphone]').value.trim().replace(/[\u0660-\u0669]/g,function(c){return String(c.charCodeAt(0)-0x660);}),
    ageTxt=ov.querySelector('[data-nb-qage]').value.trim().replace(/[\u0660-\u0669]/g,function(c){return String(c.charCodeAt(0)-0x660);}),age=Number(ageTxt);
   /* the same rules as every new file (patients-create): two-word name, a real phone, age 0–130 */
   if(name.split(' ').length<2){err('اكتب اسم المشتري من كلمتين على الأقل');return;}if(!/^\+?[\d\s-]{8,20}$/.test(phone)){err('اكتب رقم تليفون صحيح');return;}
   if(!/^\d{1,3}$/.test(ageTxt)||age>130){err('اكتب سن المشتري (من 0 لـ 130)');return;}
   var Db=w.SSMPDDb;if(!Db||!Db.createPatientArchive||!Db.receptionCommand){err('تعذر عمل الملف من هنا');return;}
   st.busy=true;qs.disabled=true;err('');
   /* the booking screen's own path (owner 2026-12-08): patients-create (name + mobile, same rights and phone checks), then attach */
   Promise.resolve(Db.createPatientArchive({full_name:name,phone:phone,age:age})).then(function(made){var np=made&&(made.patient||made.data||made);if(!np||!np.id)throw new Error((made&&made.error)||'مقدرتش أعمل الملف');
    return Promise.resolve(Db.receptionCommand(ws,'patient_attach',{patient_id:np.id,phone:phone},uuid())).then(function(linked){var id=linked&&(linked.id||(linked.data&&linked.data.id));if(!id)throw new Error('الملف اتعمل بس ماتربطش بالاستقبال — دوّر عليه بالاسم');
     st.buyer={id:id,name:np.full_name||name,file_no:np.patient_code||'',phone:phone};st.quick=false;paintBuyer();toast('اتعمل ملف '+name);});})
   .catch(function(e){var t=msg(e);err(/ملف تاني/.test(t)?'الرقم ده عليه ملف — ارجع للبحث واكتب التليفون واختار صاحبه':t);}).then(function(){st.busy=false;if(qs.isConnected)qs.disabled=false;});};}
 function addLine(itemId,locId){var it=item(itemId);if(!it)return;
  if(!multi()&&st.lines.length&&st.lines[0].location_id!==locId){err('البيع من أكتر من مخزن في نفس الفاتورة لسه مش متاح — بيع ده في فاتورة لوحده');return;}
  var ex=st.lines.find(function(x){return x.item_id===itemId&&x.location_id===locId;});
  if(ex){var nq=Number(ex.quantity||0)+1;if(nq>avail(it,locId)){err('المتاح من «'+it.name+'» في المخزن ده '+qty(avail(it,locId))+' بس');return;}ex.quantity=String(nq);}
  else st.lines.push({item_id:itemId,location_id:locId,quantity:'1'});
  err('');st.iq='';var iq=ov.querySelector('[data-nb-iq]');if(iq)iq.value='';var box=ov.querySelector('[data-nb-items]');if(box)box.innerHTML='';paintLines();}
 function wireLines(){ov.querySelectorAll('[data-nb-line]').forEach(function(row){var i=Number(row.dataset.nbLine),x=st.lines[i];
  function set(v){x.quantity=String(v);paintLines();}
  row.querySelector('[data-nb-dec]').onclick=function(){var v=Number(x.quantity||0)-1;if(v<=0){st.lines.splice(i,1);paintLines();}else set(v);};
  row.querySelector('[data-nb-inc]').onclick=function(){set(Number(x.quantity||0)+1);};
  row.querySelector('[data-nb-n]').onchange=function(e){var v=e.target.value.replace(/[٠-٩]/g,function(c){return String(c.charCodeAt(0)-0x660);});set(Number(v)>0?v:'1');};
  row.querySelector('[data-nb-drop]').onclick=function(){st.lines.splice(i,1);paintLines();};});}
 function wire(){
  wireBuyer();wireLines();
  var iq=ov.querySelector('[data-nb-iq]');if(iq)iq.oninput=function(){st.iq=iq.value;var box=ov.querySelector('[data-nb-items]');box.innerHTML=hitsHtml();
   if(st.iq.trim()&&!box.children.length)box.innerHTML='<p class="nb-note" style="padding:12px">مفيش صنف بالاسم ده في مخازن البيع</p>';
   box.querySelectorAll('[data-nb-add]').forEach(function(b){b.onclick=function(){addLine(b.dataset.nbAdd,b.dataset.nbLoc);};});};
  ov.querySelectorAll('[data-nb-method]').forEach(function(b){b.onclick=function(){st.method=b.dataset.nbMethod;ov.querySelectorAll('[data-nb-method]').forEach(function(x){x.setAttribute('aria-pressed',String(x===b));});};});
  var ok=ov.querySelector('[data-nb-ok]');if(ok)ok.onchange=function(){st.ok=ok.checked;};
  var sb=ov.querySelector('[data-nb-sell]');if(sb)sb.onclick=sell;
  var hs=ov.querySelector('[data-nb-history]');if(hs)hs.onclick=function(){var cx=ctxNow()||c;ov.hidden=true;var m=w.SSMPDSupplySale.sales(cx,st.buyer?{patient_id:st.buyer.id}:{});whenClosed(m,function(){ov.hidden=false;});};
  ov.querySelectorAll('[data-nb-stores]').forEach(function(b){b.onclick=openStores;});}

 function sell(){if(st.busy)return;
  if(!st.buyer){err('اختار المشتري أو اعمل له ملف سريع');return;}
  var lines=st.lines.filter(function(x){return Number(x.quantity)>0;});if(!lines.length){err('ضيف صنف واحد على الأقل');return;}
  for(var i=0;i<lines.length;i++){var it=item(lines[i].item_id);if(Number(lines[i].quantity)>avail(it,lines[i].location_id)){err('المتاح من «'+it.name+'» في '+(store(lines[i].location_id).name||'المخزن')+' '+qty(avail(it,lines[i].location_id))+' بس');return;}}
  if(!st.ok){err('علّم «المشتري وافق على السعر»');return;}
  st.busy=true;var sb=ov.querySelector('[data-nb-sell]');sb.disabled=true;err('');st.token=st.token||uuid();
  rpc('sell',ws,{token:st.token,patient_id:st.buyer.id,patient_confirmed:true,location_id:lines[0].location_id,
   lines:lines.map(function(x){return {item_id:x.item_id,location_id:x.location_id,quantity:String(x.quantity),sale_price:String(item(x.item_id).sale_price)};})})
  .then(function(r){st.sale=r;st.token=null;done();collect();})
  .catch(function(e){err(msg(e));if(sb.isConnected)sb.disabled=false;}).then(function(){st.busy=false;});}

 /* after the sale: the usual «تسجيل تحصيل» window on that invoice, with the method picked here */
 function collect(){var M=w.SSMPDReceptionModules;
  return Promise.resolve(c.load?c.load():null).catch(function(){}).then(function(){var cx=ctxNow()||c,known=cx&&cx.data&&(cx.data.invoices||[]).some(function(x){return x.id===st.sale.invoice_id;});
   if(!(known&&M&&M.act)){toast('الفاتورة رقم '+st.sale.invoice_no+' اتعملت — حصّلها من «تحصيل» في ملف المشتري','error');return;}
   if(w.SSMPDCollectVisit)w.SSMPDCollectVisit.pending=null;
   ov.hidden=true;M.act('collect-invoice',st.sale.invoice_id,cx);
   var m=d.querySelector('.rx-modal');if(!m){ov.hidden=false;return;}
   var f=m.querySelector('form'),el=f&&f.elements.method;
   if(el){try{el.value=st.method;}catch(_){}var list=el.length&&!el.tagName?[].slice.call(el):[el];list.forEach(function(x){x.dispatchEvent(new Event('change',{bubbles:true}));});}
   whenClosed(m,function(){ov.hidden=false;refresh();});});}
 function whenClosed(m,fn){if(!m){fn();return;}var mo=new MutationObserver(function(){if(!m.isConnected){mo.disconnect();fn();}});mo.observe(d.body,{childList:true,subtree:true});}
 function refresh(){return rpc('list',ws,{patient_id:st.sale.patient_id}).then(function(rows){var s=(rows||[]).find(function(x){return x.id===st.sale.id;});if(s)st.sale=s;
  st.paid=Number(st.sale.due)<=0;var cx=ctxNow()||c,al=((cx&&cx.data&&cx.data.allocations)||[]).filter(function(a){return a.invoice_id===st.sale.invoice_id;});
  st.payment=al.length?al[al.length-1].payment_id:null;done();}).catch(function(){done();});}
 function done(){var s=st.sale;
  ov.innerHTML=bar('اتباع','فاتورة مستلزمات لوحدها',null)+'<div class="nb-body"><div class="nb-card nb-done" data-nb-done>'+
   '<span class="nb-big">'+ic('ok')+'</span><h3 style="font-size:18px">'+(st.paid?'اتباع واتحصّل':'اتعملت الفاتورة')+'</h3>'+
   '<p class="nb-note">فاتورة رقم <span class="num">'+esc(s.invoice_no)+'</span> على ملف '+esc(s.patient)+'</p>'+
   '<div class="nb-rows">'+(s.lines||[]).map(function(x){return '<div><span>'+esc(x.item)+' × <span class="num">'+qty(x.quantity)+'</span>'+(x.location?' · '+esc(x.location):'')+'</span><b><span class="num">'+money(x.amount)+'</span> ج</b></div>';}).join('')+
   '<div><span>الإجمالي</span><b><span class="num">'+money(s.amount)+'</span> ج</b></div>'+
   '<div><span>التحصيل</span><b class="'+(st.paid?'nb-ok':'nb-warn')+'" data-nb-paid>'+(st.paid?'اتحصّلت':'لسه — الباقي <span class="num">'+money(s.due)+'</span> ج')+'</b></div></div>'+
   '<div class="nb-acts">'+(st.paid?(st.payment?'<button type="button" class="nb-btn primary big" data-nb-receipt>اطبع الإيصال</button>':''):'<button type="button" class="nb-btn primary big" data-nb-collect>حصّل دلوقتي</button>')+
   '<button type="button" class="nb-btn outline" data-nb-again>بيع جديد</button></div>'+
   '<p class="nb-note">لو المشتري رجّع حاجة قبل ما يدفع: من «مبيعات المستلزمات وإرجاع». بعد الدفع: طلب مرتجع للحسابات.</p></div></div>';
  wireBar(null);
  var cb=ov.querySelector('[data-nb-collect]');if(cb)cb.onclick=collect;
  var rb=ov.querySelector('[data-nb-receipt]');if(rb)rb.onclick=function(){var M=w.SSMPDReceptionModules,cx=ctxNow()||c;if(M&&M.act){ov.hidden=true;M.act('receipt-detail',st.payment,cx);whenClosed(d.querySelector('.rx-modal'),function(){ov.hidden=false;});}};
  ov.querySelector('[data-nb-again]').onclick=function(){st.sale=null;st.paid=false;st.payment=null;st.lines=[];st.buyer=null;st.q='';st.iq='';st.ok=false;st.method='cash';
   ov.innerHTML=bar('بيع مستلزمات','بيع فوري من مخازن البيع',null)+'<div class="nb-body"><p class="nb-note">جاري التحميل…</p></div>';wireBar(null);loadCtx();};}

 /* «مخازن البيع» (super_admin / general_manager) */
 function openStores(){st.stores=[];var keep=ov.innerHTML;
  ov.innerHTML=bar('مخازن البيع','علّم المخازن اللي الاستقبال يبيع منها',closeStores)+'<div class="nb-body"><div class="nb-card" data-nb-stores-box><p class="nb-note">جاري التحميل…</p></div></div>';
  wireBar(closeStores);ov.__keep=keep;
  rpc('stores',ws,{}).then(function(rows){st.stores=rows||[];var box=ov.querySelector('[data-nb-stores-box]');if(!box)return;
   box.innerHTML='<div class="nb-stores">'+st.stores.map(function(s){return '<label><input type="checkbox" data-nb-store="'+esc(s.id)+'"'+(s.sellable?' checked':'')+'> '+esc(s.name)+'</label>';}).join('')+'</div>'+
    '<p class="nb-note">الاستقبال هيشوف أصناف المخازن المعلّمة بس. المخازن اللي مش معلّمة مش هيتباع منها.</p><p class="nb-err" data-nb-err role="alert"></p>'+
    '<button type="button" class="nb-btn primary big" data-nb-stores-save>احفظ</button>';
   box.querySelector('[data-nb-stores-save]').onclick=function(e){var b=e.currentTarget;b.disabled=true;
    var ids=[].map.call(box.querySelectorAll('[data-nb-store]:checked'),function(x){return x.dataset.nbStore;});
    rpc('set_stores',ws,{location_ids:ids}).then(function(){toast('اتحفظت مخازن البيع');st.stores=null;st.lines=[];
     ov.innerHTML=bar('بيع مستلزمات','بيع فوري من مخازن البيع',o.back)+'<div class="nb-body"><p class="nb-note">جاري التحميل…</p></div>';wireBar(function(){ov.remove();if(o.back)o.back();});loadCtx();})
    .catch(function(e2){err(msg(e2));b.disabled=false;});};})
  .catch(function(e){var box=ov.querySelector('[data-nb-stores-box]');if(box)box.innerHTML='<p class="nb-err">'+esc(msg(e))+'</p>';});}
 function closeStores(){st.stores=null;ov.innerHTML=ov.__keep||'';wireBar(function(){ov.remove();if(o.back)o.back();});if(st.ctx)draw();}

 setTimeout(function(){var x=ov.querySelector('[data-nb-close]');if(x)x.focus();},0);
 return ov;}

w.SSMPDNewBooking={on:on,choose:choose,sale:sale};
})(window,document);
