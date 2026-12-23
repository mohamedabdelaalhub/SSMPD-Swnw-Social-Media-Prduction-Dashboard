/* «العروض» (owner 2026-12-20, mockup docs/ui-references/mockups/2026-12-20-offers-tab on claude/offers-tab-mockup; server 20261220130000).
   An offer = a FIXED discount % on some services for a period (from / to). The price list stays the only price; the offer never changes it.
   - attach(form, ctx, api): in the reception booking / «خصم على الحجز» / «خصم على الزيارة» forms, under the service — «العروض المتاحة على
     الخدمة دي» (clinic_reception_offers_for: only the offers this service / doctor / patient / visit day can take), ONE choice, default none,
     the net and «نصيب الطبيب بيتحسب بعد الخصم». A chosen offer sends discount_kind=offer + discount_campaign=<code>; the percent is the
     server's (never the client's). It turns the other «خصم» box off (one discount per line). Not on contract / insurance / union or packages.
   - openToday(ws): «عروض النهارده» sheet; openDetails(offer): the details sheet (✕).
   - openPage({workspace}): the «العروض» page — all / active / upcoming / ended, uses; super admin / GM / FM add («إضافة عرض جديد») and
     end («إيقاف العرض») through clinic_reception_offers_manage. Everyone else reads only.
   Lazy: loaded by reception-booking-discount.js (attach) and by «عايز…» → «العروض» in reception-drawer.js. */
(function(w){'use strict';var d=w.document;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return w.SSMPDMoney?w.SSMPDMoney.format(n,{unit:'ج.م'}):(Math.round((+n||0)*100)/100).toLocaleString('en-US')+' ج.م';}
function num(n){return (Math.round((+n||0)*100)/100).toLocaleString('en-US');}
function day(v,year){var t=new Date(String(v).slice(0,10)+'T12:00:00Z');if(isNaN(t))return String(v||'');
 return new Intl.DateTimeFormat('ar-EG-u-nu-latn',year?{timeZone:'UTC',day:'numeric',month:'long',year:'numeric'}:{timeZone:'UTC',day:'numeric',month:'long'}).format(t);}
function cairoToday(){try{return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}catch(_){return new Date().toISOString().slice(0,10);}}
function addDays(s,n){var t=new Date(s+'T12:00:00Z');t.setUTCDate(t.getUTCDate()+n);return t.toISOString().slice(0,10);}
function rpc(name,args){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذر الاتصال'));
 return Promise.resolve(c.rpc(name,args)).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر الحفظ');return r?r.data:null;});}
function toast(m,k){if(w.SSMPDToast)w.SSMPDToast.show(m,k);}
function ctxNow(){var R=w.SSMPDReception;return (R&&R.ctx)||{};}
function segText(o){if(!o)return '';if(o.segment==='min_visits')return o.segment_min_visits+' زيارات فأكتر';if(o.segment==='visited_department')return 'زار قسم '+o.segment_department+' قبل كده';return 'كل المرضى';}
function scopeText(o){var p=[];if(o.departments&&o.departments.length)p.push(o.departments.join(' + '));
 if(o.providers&&o.providers.length)p.push('خدمات '+o.providers.map(function(x){return x.name;}).join(' و'));
 var n=o.services?o.services.length:+o.service_count||0;if(n)p.push(n===1&&o.services?o.services[0].name:n+' خدمة');
 var t=p.join(' + ')||'—',x=+o.excluded_count||0;return x?t+' (عدا '+x+')':t;}
function pctOf(o){var dp=o.dept_percents||{},ks=Object.keys(dp);if(!ks.length)return num(o.percent)+'٪';
 var vs={};ks.forEach(function(k){vs[+dp[k]]=1;});return num(o.percent)+'٪ (الأسنان '+Object.keys(vs).map(num).join('/')+'٪)';}
var STATUS={active:'شغال',upcoming:'قادم',ended:'انتهى'};
/* «سعر باقة» offers (20261220140000): a fixed price per package, chosen at «تعاقد باكج» */
function isPkg(o){return !!o&&o.kind==='package_price';}
function area(n){var t=String(n||''),i=t.lastIndexOf('— ');return i>=0?t.slice(i+2):t;}
function badge(o){return isPkg(o)?'سعر باقة':num(o.percent)+'٪';}
function pkgScope(o){var n=o.packages?o.packages.length:+o.package_count||0;return n+' باكدج';}

/* ---------- sheets (✕ always, Esc and a click outside close too) ---------- */
function sheet(title,html,cls){var m=d.createElement('div');m.className='rof-overlay';m.setAttribute('data-rof-overlay','');
 m.innerHTML='<div class="rof-sheet '+(cls||'')+'" role="dialog" aria-modal="true" aria-label="'+esc(title)+'"><div class="rof-sheet-h"><h3>'+esc(title)+'</h3><button type="button" class="rof-x" data-rof-x aria-label="إغلاق">✕</button></div><div class="rof-sheet-b">'+html+'</div></div>';
 d.body.appendChild(m);function close(){m.remove();d.removeEventListener('keydown',k);}function k(e){if(e.key==='Escape')close();}
 m.addEventListener('click',function(e){if(e.target===m)close();});m.querySelector('[data-rof-x]').onclick=close;d.addEventListener('keydown',k);m.close=close;return m;}
function openDetails(o,ws){if(!o)return null;var m=sheet(o.label,detailsHtml(o),'rof-details');
 /* the picker's row carries counts only: the full offer (service / excluded names, who added it) comes from the list */
 if(!o.excluded&&!o.services&&!o.packages){rpc('clinic_reception_offers_list',{p_workspace:ws||ctxNow().workspace||null}).then(function(r){var f=((r&&r.offers)||[]).find(function(x){return x.code===o.code;});
  if(f&&m.isConnected)m.querySelector('.rof-sheet-b').innerHTML=detailsHtml(f);}).catch(function(){});}
 return m;}
function detailsHtml(o){
 if(isPkg(o))return pkgDetailsHtml(o);
 var rows=[['الخصم','<b class="rof-hot">'+esc(pctOf(o))+' من سعر القائمة</b>'],['الخدمات',esc(scopeText(o))]];
 if(o.excluded&&o.excluded.length)rows.push(['مستثنى',esc(o.excluded.slice(0,12).map(function(x){return x.name;}).join('، ')+(o.excluded.length>12?' و'+(o.excluded.length-12)+' كمان':''))]);
 rows.push(['الفترة','من '+esc(day(o.valid_from,true))+' لحد '+esc(day(o.valid_to,true))],['المرضى',esc(segText(o))],['الشروط','نقدي بس · مايتجمعش مع خصم تاني على نفس الخدمة · مش على الباكدجات والتعاقد والتأمين']);
 if(o.created_by)rows.push(['أضافه',esc(o.created_by)]);
 return (o.description?'<p class="rof-desc">'+esc(o.description)+'</p>':'')+'<dl class="rof-dl">'+rows.map(function(r){return '<dt>'+r[0]+'</dt><dd>'+r[1]+'</dd>';}).join('')+'</dl>';}
function pkgDetailsHtml(o){
 var ps=o.packages||[],rows=[['السعر',ps.length?'<ul class="rof-pkgs">'+ps.map(function(x){return '<li><span>'+esc(area(x.name))+'</span><b class="rof-hot">'+esc(money(x.offer_price))+'</b><s>'+esc(money(x.list_price))+'</s></li>';}).join('')+'</ul>':esc(pkgScope(o))]];
 rows.push(['الفترة','من '+esc(day(o.valid_from,true))+' لحد '+esc(day(o.valid_to,true))],['المرضى',esc(segText(o))],['الشروط','بيتختار وقت «تعاقد باكج» · سعر الباكج في قايمة الأسعار زي ما هو · من غير جدول تقويم ولا زيارات متغيرة · الأقساط على سعر العرض']);
 if(o.created_by)rows.push(['أضافه',esc(o.created_by)]);
 return (o.description?'<p class="rof-desc">'+esc(o.description)+'</p>':'')+'<dl class="rof-dl">'+rows.map(function(r){return '<dt>'+r[0]+'</dt><dd>'+r[1]+'</dd>';}).join('')+'</dl>';}
function card(o,opts){opts=opts||{};return '<article class="rof-card" data-rof-card="'+esc(o.code)+'"><div class="rof-card-h"><div><button type="button" class="rof-link" data-rof-open="'+esc(o.code)+'">'+esc(o.label)+'</button>'+
 (opts.status?' <span class="rof-pill rof-'+esc(o.status)+'">'+esc(STATUS[o.status]||o.status)+'</span>':'')+'</div><b class="rof-pct">'+esc(badge(o))+'</b></div>'+
 '<p class="rof-meta"><span>'+(isPkg(o)?'📦 '+esc(pkgScope(o)):'🩺 '+esc(scopeText(o)))+'</span><span>📅 '+esc(day(o.valid_from))+' ← '+esc(day(o.valid_to))+'</span><span>👥 '+esc(segText(o))+'</span>'+(opts.uses?'<span>🔁 استخدم '+esc(num(o.uses||0))+' مرة</span>':'')+'</p>'+
 (opts.manage&&o.status!=='ended'?'<div class="rof-card-a"><button type="button" class="btn rof-end" data-rof-end="'+esc(o.code)+'">إيقاف العرض</button></div>':'')+'</article>';}
function openToday(ws){var m=sheet('عروض النهارده','<p class="rof-note">جاري التحميل…</p>','rof-today');
 rpc('clinic_reception_offers_list',{p_workspace:ws||null}).then(function(r){var all=(r&&r.offers)||[],act=all.filter(function(o){return o.status==='active';}),b=m.querySelector('.rof-sheet-b');
  b.innerHTML='<p class="rof-sub">'+esc(day(r.today,true))+' · '+act.length+' عروض شغالة</p>'+(act.length?act.map(function(o){return card(o);}).join(''):'<p class="rof-note">مفيش عروض شغالة النهارده.</p>');
  b.querySelectorAll('[data-rof-open]').forEach(function(x){x.onclick=function(){openDetails(all.find(function(o){return o.code===x.getAttribute('data-rof-open');}));};});})
 .catch(function(e){m.querySelector('.rof-sheet-b').innerHTML='<p class="rof-err">'+esc(e.message)+'</p>';});return m;}

/* ---------- the picker in a booking / discount form ---------- */
function attach(form,ctx,api){if(!form||form.querySelector('[data-rof]')||!form.elements.service_id)return null;api=api||{};ctx=ctx||{};
 var ws=ctx.workspace,ap=ctx.appointment||null,box=api.box||form.querySelector('[data-rbd]'),on=api.on||(box&&box.querySelector('[data-rbd-on]'));
 var sec=d.createElement('section');sec.className='rof';sec.setAttribute('data-rof','');sec.setAttribute('data-wide','');sec.hidden=true;
 sec.innerHTML='<div class="rof-h"><span class="rof-t">العروض المتاحة على الخدمة دي</span><button type="button" class="btn rof-today-b" data-rof-today>🏷 العروض</button></div>'+
  '<div class="rof-list" data-rof-list role="radiogroup" aria-label="العروض المتاحة"></div><p class="rof-note" data-rof-note></p><div class="rof-sum" data-rof-sum hidden></div>'+
  '<p class="rof-was" data-rof-was hidden></p><p class="rof-info" data-rof-payer hidden>ℹ️ العروض لا تُطبَّق على بنود التعاقد والتأمين والنقابة — السعر من قايمة التعاقد كما هو.</p>'+
  '<input type="hidden" name="discount_kind" value="offer" data-rof-kind disabled><input type="hidden" name="discount_campaign" value="" data-rof-code disabled>';
 var foot=form.querySelector(':scope > [data-rx-status]')||form.querySelector(':scope > footer');
 if(box&&box.parentNode)box.before(sec);else if(foot)foot.before(sec);else form.appendChild(sec);
 var list=sec.querySelector('[data-rof-list]'),note=sec.querySelector('[data-rof-note]'),sum=sec.querySelector('[data-rof-sum]'),was=sec.querySelector('[data-rof-was]'),payerNote=sec.querySelector('[data-rof-payer]'),
     kind=sec.querySelector('[data-rof-kind]'),code=sec.querySelector('[data-rof-code]'),data=null,key='',seq=0,timer=0,want=ap&&ap.discount_kind==='offer'?ap.discount_campaign||'':'',GRP='rof_pick_'+Math.random().toString(36).slice(2,8);
 sec.querySelector('[data-rof-today]').onclick=function(){openToday(ws);};
 function el(n){return form.elements[n];}
 function v(n){var e=el(n);return e&&e.value||'';}
 function payerBlocked(){var pk=form.getAttribute('data-payer');return !!(pk&&pk!=='cash')||(ap&&ap.payer_kind&&ap.payer_kind!=='cash'&&!form.getAttribute('data-payer'));}
 function visitDay(){return v('day')||(ap&&ap.starts_at&&!ctx.order?new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(ap.starts_at)):'')||cairoToday();}
 function provider(){return v('provider_id')||(ctx.order&&ctx.orderProvider)||(ap&&ap.provider_id)||'';}
 function patient(){return v('patient_id')||(ap&&ap.patient_id)||'';}
 function qty(){return Math.max(1,+v('quantity')||1);}
 function picked(){var r=sec.querySelector('input[data-rof-pick]:checked');return r&&r.value||'';}
 function offer(c){return data&&(data.offers||[]).find(function(o){return o.code===c;});}
 function sync(){var c=picked(),o=offer(c);kind.disabled=!o;code.disabled=!o;code.value=o?o.code:'';sec.classList.toggle('is-on',!!o);var clr=form.querySelector('[data-rbd-clear]');if(clr&&o)clr.disabled=true;
  list.querySelectorAll('.rof-opt').forEach(function(x){x.classList.toggle('is-on',!!x.querySelector('input:checked')&&!!x.querySelector('input').value);});
  if(o&&on&&on.checked){on.checked=false;on.dispatchEvent(new Event('change',{bubbles:true}));}
  var full=data?+(data.base_price!=null&&o&&o.replaces_offer_price?data.base_price:data.price)||0:0,q=qty();
  note.textContent=data&&data.offers&&data.offers.length?'اختيار عرض واحد بس — من غير اختيار يبقى السعر '+(data.offer_price?'سعر العرض الحالي':'كامل')+' ('+num(Math.round((+data.price||0)*q*100)/100)+' ج.م).':'';
  if(!o){sum.hidden=true;return;}var price=(+o.price||full)*q,un=o.unit_net!=null?+o.unit_net:null,off=un!=null?Math.round((price-un*q)*100)/100:Math.round(price*o.percent)/100,net=Math.round((price-off)*100)/100;sum.hidden=false;
  sum.innerHTML='<div class="rof-sum-1"><span>السعر بعد خصم '+esc(num(o.percent))+'٪</span><b>'+esc(money(net))+'</b></div><p>السعر الأصلي '+esc(money(price))+(o.replaces_offer_price?' (سعر الخدمة الأساسي بدل سعر العرض)':' من قايمة الأسعار')+' · الخصم '+esc(money(off))+' · نصيب الطبيب بيتحسب بعد الخصم</p>';}
 function draw(){var offs=(data&&data.offers)||[];if(!offs.length){list.innerHTML='';sec.hidden=!(ap&&ap.discount_kind==='offer');sync();return;}sec.hidden=false;
  var keep=picked()||want;if(keep&&!offer(keep))keep='';
  list.innerHTML='<label class="rof-opt rof-none"><input type="radio" form="rof-none" name="'+GRP+'" value="" data-rof-pick'+(keep?'':' checked')+'><span>من غير عرض</span></label>'+
   offs.map(function(o){var tag=o.segment==='min_visits'?'<span class="rof-tag">مؤهل: '+esc(num(data.visits||0))+' زيارة</span>':o.segment==='visited_department'?'<span class="rof-tag">مؤهل: زار '+esc(o.segment_department)+'</span>':'';
    return '<label class="rof-opt"><input type="radio" form="rof-none" name="'+GRP+'" value="'+esc(o.code)+'" data-rof-pick'+(keep===o.code?' checked':'')+'><span class="rof-opt-b"><button type="button" class="rof-link" data-rof-open="'+esc(o.code)+'">'+esc(o.label)+'</button>'+tag+
     '<small>من '+esc(day(o.valid_from))+' لحد '+esc(day(o.valid_to))+'</small></span><b class="rof-pct">خصم '+esc(num(o.percent))+'٪</b></label>';}).join('');
  list.querySelectorAll('[data-rof-open]').forEach(function(b){b.onclick=function(e){e.preventDefault();openDetails(offer(b.getAttribute('data-rof-open')),ws);};});
  list.querySelectorAll('[data-rof-pick]').forEach(function(r){r.addEventListener('change',function(){want=r.value;sync();});});
  sync();}
 function wasNote(){if(!(ap&&ap.discount_kind==='offer'))return;var o=offer(ap.discount_campaign);was.hidden=!!o;
  if(!o)was.textContent='الحجز عليه عرض «'+(ap.discount_label||ap.discount_campaign||'')+'» ومش متاح على الخدمة دي دلوقتي — لو حفظت من غير عرض هيتشال.';}
 function load(){var sid=v('service_id');if(form.elements.package_id&&form.elements.package_id.value||!sid){sec.hidden=true;data=null;list.innerHTML='';sync();return;}
  var blocked=payerBlocked();payerNote.hidden=!blocked;if(blocked){data=null;list.innerHTML='';sec.hidden=false;sec.querySelector('[data-rof-today]').hidden=false;note.textContent='';sync();return;}
  var k=[sid,provider(),patient(),visitDay()].join('|');if(k===key){sync();return;}key=k;var my=++seq;
  rpc('clinic_reception_offers_for',{p_workspace:ws,p_service:sid,p_provider:provider()||null,p_patient:patient()||null,p_day:visitDay()}).then(function(r){if(my!==seq)return;data=r||{offers:[]};draw();wasNote();})
   .catch(function(){if(my!==seq)return;data=null;key='';list.innerHTML='';sec.hidden=true;sync();});}
 function later(){clearTimeout(timer);timer=setTimeout(load,200);}
 form.addEventListener('change',function(e){if(e.target&&e.target.hasAttribute&&e.target.hasAttribute('data-rof-pick'))return;later();});
 form.addEventListener('input',function(e){if(e.target===el('quantity'))sync();});
 if(on)on.addEventListener('change',function(){if(on.checked&&picked()){var none=list.querySelector('[data-rof-pick][value=""]');if(none){none.checked=true;want='';sync();}}});
 load();
 return {reload:function(){key='';load();},picked:picked,section:sec};}

/* ---------- the «العروض» page ---------- */
/* ---------- the picker in «تعاقد باكج» (package-price offers) ---------- */
function attachPackage(root,ctx){var form=root&&(root.tagName==='FORM'?root:root.querySelector('form'))||root;var tpl=form&&form.querySelector('[name="template_id"]');
 if(!tpl||form.querySelector('[data-rof-pkg]'))return null;ctx=ctx||{};var ws=ctx.workspace||ctxNow().workspace,data=null,seq=0,key='';
 var sec=d.createElement('section');sec.className='rof rof-pkg';sec.setAttribute('data-rof-pkg','');sec.hidden=true;
 sec.innerHTML='<div class="rof-h"><b>🏷 عروض الباكج</b><span class="rof-sub">اختيار واحد — من غير اختيار يتباع بسعره</span></div><div class="rof-list" data-rof-pkg-list></div><div class="rof-sum" data-rof-pkg-sum hidden></div>';
 var anchor=tpl.closest('label')||tpl;anchor.parentNode.insertBefore(sec,anchor.nextSibling);
 var list=sec.querySelector('[data-rof-pkg-list]'),sum=sec.querySelector('[data-rof-pkg-sum]');
 function el(n){return form.elements[n];}
 function picked(){var r=sec.querySelector('input[name="package_offer"]:checked');return r&&r.value||'';}
 function offer(c){return data&&(data.offers||[]).find(function(o){return o.code===c;});}
 function sync(){var o=offer(picked());list.querySelectorAll('.rof-opt').forEach(function(x){x.classList.toggle('is-on',!!x.querySelector('input:checked')&&!!x.querySelector('input').value);});sec.classList.toggle('is-on',!!o);
  if(!o){sum.hidden=true;return;}sum.hidden=false;
  sum.innerHTML='<div class="rof-sum-1"><span>سعر الباكج بالعرض</span><b>'+esc(money(o.offer_price))+'</b></div><p>بدل '+esc(money(o.price))+' · توفير '+esc(money(o.saving))+' · الأقساط (لو فيه) لازم يكون مجموعها '+esc(money(o.offer_price))+' · نصيب الطبيب على سعر العرض</p>';}
 function draw(){var offs=(data&&data.offers)||[];if(!offs.length){list.innerHTML='';sec.hidden=true;sync();return;}sec.hidden=false;var keep=picked();if(keep&&!offer(keep))keep='';
  list.innerHTML='<label class="rof-opt rof-none"><input type="radio" name="package_offer" value="" data-rof-pkg-pick'+(keep?'':' checked')+'><span>من غير عرض — '+esc(money(data.price))+'</span></label>'+
   offs.map(function(o){return '<label class="rof-opt"><input type="radio" name="package_offer" value="'+esc(o.code)+'" data-rof-pkg-pick'+(keep===o.code?' checked':'')+'><span class="rof-opt-b"><button type="button" class="rof-link" data-rof-open="'+esc(o.code)+'">'+esc(o.label)+'</button>'+
    '<small>'+esc(money(o.offer_price))+' بدل '+esc(money(o.price))+' · لحد '+esc(day(o.valid_to))+'</small></span><b class="rof-pct">'+esc(money(o.offer_price))+'</b></label>';}).join('');
  list.querySelectorAll('[data-rof-open]').forEach(function(b){b.onclick=function(e){e.preventDefault();var o=offer(b.getAttribute('data-rof-open'));openDetails(o&&{code:o.code,kind:'package_price',label:o.label,description:o.description,valid_from:o.valid_from,valid_to:o.valid_to,segment:'all'},ws);};});
  list.querySelectorAll('[data-rof-pkg-pick]').forEach(function(r){r.addEventListener('change',sync);});sync();}
 function load(){var t=tpl.value,pt=el('patient_id')&&el('patient_id').value||'';if(!t||!ws){data=null;key='';draw();return;}var k=t+'|'+pt;if(k===key)return;key=k;var my=++seq;
  rpc('clinic_reception_package_offers_for',{p_workspace:ws,p_template:t,p_patient:pt||null}).then(function(r){if(my!==seq)return;data=r||{offers:[]};draw();})
   .catch(function(){if(my!==seq)return;data=null;key='';draw();});}
 tpl.addEventListener('change',load);if(el('patient_id'))el('patient_id').addEventListener('change',load);load();
 return {reload:function(){key='';load();},picked:picked,section:sec};}

function openPage(opts){opts=opts||{};var ws=opts.workspace||ctxNow().workspace||null,tab='all',res=null;
 var m=d.createElement('div');m.className='rof-overlay rof-page-o';m.setAttribute('data-rof-overlay','');
 m.innerHTML='<div class="rof-page" role="dialog" aria-modal="true" aria-label="العروض"><div class="rof-page-h"><h2>العروض</h2><span class="rof-page-a"><button type="button" class="btn btn-primary" data-rof-add hidden>+ إضافة عرض جديد</button><button type="button" class="rof-x" data-rof-x aria-label="إغلاق">✕</button></span></div>'+
  '<p class="rof-sub">العرض = نسبة خصم على خدمات لفترة محددة، أو سعر باقة ثابت على باكدجات معينة. الأسعار نفسها من قايمة الأسعار وماتتغيّرش.</p><div class="rof-tabs" role="tablist" data-rof-tabs></div><div data-rof-body><p class="rof-note">جاري التحميل…</p></div></div>';
 d.body.appendChild(m);function close(){m.remove();d.removeEventListener('keydown',k);}function k(e){if(e.key==='Escape'&&!d.querySelector('.rof-overlay:not(.rof-page-o)'))close();}
 m.querySelector('[data-rof-x]').onclick=close;d.addEventListener('keydown',k);
 var body=m.querySelector('[data-rof-body]'),tabs=m.querySelector('[data-rof-tabs]'),add=m.querySelector('[data-rof-add]');
 add.onclick=function(){openAdd(function(){load();});};
 function draw(){var all=(res&&res.offers)||[],n=function(s){return all.filter(function(o){return !s||o.status===s;}).length;};add.hidden=!(res&&res.can_manage);
  tabs.innerHTML=[['all','الكل'],['active','شغال'],['upcoming','قادم'],['ended','انتهى']].map(function(t){var key=t[0]==='all'?'':t[0];return '<button type="button" role="tab" class="rof-tab'+(tab===t[0]?' is-on':'')+'" aria-selected="'+(tab===t[0])+'" data-rof-tab="'+t[0]+'">'+t[1]+' '+n(key)+'</button>';}).join('');
  tabs.querySelectorAll('[data-rof-tab]').forEach(function(b){b.onclick=function(){tab=b.getAttribute('data-rof-tab');draw();};});
  var rows=all.filter(function(o){return tab==='all'||o.status===tab;});
  body.innerHTML=rows.length?'<div class="rof-grid">'+rows.map(function(o){return card(o,{status:true,uses:true,manage:res.can_manage});}).join('')+'</div>':'<p class="rof-note">مفيش عروض هنا.</p>';
  body.querySelectorAll('[data-rof-open]').forEach(function(x){x.onclick=function(){openDetails(all.find(function(o){return o.code===x.getAttribute('data-rof-open');}));};});
  body.querySelectorAll('[data-rof-end]').forEach(function(b){b.onclick=function(){var o=all.find(function(x){return x.code===b.getAttribute('data-rof-end');});if(!o)return;
   if(!w.confirm('إيقاف «'+o.label+'» من دلوقتي؟ الحجوزات اللي عليها العرض ومجتش لسه هيترفض العرض عليها وقت الحضور.'))return;b.disabled=true;
   rpc('clinic_reception_offers_manage',{p_action:'end',p:{code:o.code}}).then(function(){toast('اتوقف العرض ✓');load();}).catch(function(e){b.disabled=false;toast(e.message,'error');});};});}
 function load(){return rpc('clinic_reception_offers_list',{p_workspace:ws}).then(function(r){res=r||{offers:[]};draw();}).catch(function(e){body.innerHTML='<p class="rof-err">'+esc(e.message)+'</p>';});}
 load();m.close=close;m.reload=load;return m;}

/* ---------- «إضافة عرض جديد» (super admin / GM / FM; the server checks the role and every field) ---------- */
function picks(name,label,opts,hint){return '<div class="rof-f rof-multi" data-rof-multi="'+name+'"><span class="rof-l">'+esc(label)+'</span><div class="rof-chips" data-rof-chips></div>'+
 '<select data-rof-sel aria-label="'+esc(label)+'"><option value="">+ '+esc(hint)+'</option>'+opts.map(function(o){return '<option value="'+esc(o[0])+'">'+esc(o[1])+'</option>';}).join('')+'</select></div>';}
function openAdd(done){var c=ctxNow(),data=c.data||{},today=cairoToday();
 var svcs=(data.services||[]).filter(function(s){return s.active!==false;}),deps={};svcs.forEach(function(s){var x=String(s.department||'').trim();if(x)deps[x]=1;});
 var depList=Object.keys(deps).sort(function(a,b){return a.localeCompare(b,'ar');}).map(function(x){return [x,x];}),
     provs=(data.providers||[]).filter(function(p){return p.active!==false;}).map(function(p){return [p.id,p.name+(p.department?' — '+p.department:'')];}),
     sv=svcs.slice().sort(function(a,b){return String(a.name).localeCompare(String(b.name),'ar');}).map(function(s){return [s.code,s.name+' — '+s.code];});
 var m=sheet('إضافة عرض جديد','<form class="rof-form" data-rof-form novalidate>'+
  '<label class="rof-f"><span class="rof-l">اسم العرض</span><input name="label" required minlength="3" maxlength="80" placeholder="مثلاً اليوم العالمي للسكر"></label>'+
  '<label class="rof-f"><span class="rof-l">المناسبة / الوصف (بيظهر للاستقبال في تفاصيل العرض)</span><textarea name="description" rows="3" maxlength="500"></textarea></label>'+
  '<div class="rof-two"><label class="rof-f"><span class="rof-l">نسبة الخصم ٪</span><input name="percent" type="number" min="1" max="100" step="0.5" inputmode="decimal" dir="ltr" required></label>'+
  '<div class="rof-f"><span class="rof-l">الفترة</span><span class="rof-dates"><input name="valid_from" type="date" required value="'+today+'" min="'+today+'" aria-label="من"> ← <input name="valid_to" type="date" required value="'+addDays(today,7)+'" min="'+today+'" aria-label="إلى"></span></div></div>'+
  '<h4 class="rof-sec">الخدمات اللي عليها العرض</h4><p class="rof-note">أي خليط: أقسام كاملة / خدمات طبيب / خدمات بعينها</p>'+
  picks('departments','أقسام كاملة',depList,'اختار القسم')+picks('providers','خدمات طبيب',provs,'اختار الطبيب')+picks('service_codes','خدمات بعينها (بحث بالاسم أو الكود)',sv,'اختار الخدمة')+
  picks('excluded_codes','استثناءات (خدمات مش داخلة)',sv,'اختار الخدمة')+
  '<h4 class="rof-sec">المرضى</h4><div class="rof-seg">'+
   '<label class="rof-opt"><input type="radio" name="segment" value="all" checked><span>كل المرضى</span></label>'+
   '<label class="rof-opt"><input type="radio" name="segment" value="min_visits"><span>عدد الزيارات</span><span class="rof-mv"><button type="button" class="rof-chipb" data-rof-mv="5">+5</button><button type="button" class="rof-chipb" data-rof-mv="10">+10</button><button type="button" class="rof-chipb" data-rof-mv="20">+20</button><input name="segment_min_visits" type="number" min="1" max="1000" inputmode="numeric" dir="ltr" aria-label="عدد الزيارات" placeholder="عدد"></span></label>'+
   '<label class="rof-opt"><input type="radio" name="segment" value="visited_department"><span>زار قسم معين قبل كده</span><select name="segment_department" aria-label="القسم"><option value="">اختار القسم</option>'+depList.map(function(x){return '<option value="'+esc(x[0])+'">'+esc(x[1])+'</option>';}).join('')+'</select></label></div>'+
  '<p class="rof-info">ℹ️ الاستقبال هيشوف العرض للمرضى المؤهلين بس. لا يُطبَّق على التعاقد والتأمين والنقابة ولا على الباكدجات. النسبة ثابتة — الاستقبال مابيكتبهاش.</p>'+
  '<p class="rof-err" data-rof-ferr role="alert" hidden></p><div class="rof-actions"><button type="submit" class="btn btn-primary" data-rof-save>حفظ العرض</button><button type="button" class="btn" data-rof-cancel>إلغاء</button></div></form>','rof-add');
 var f=m.querySelector('form'),err=m.querySelector('[data-rof-ferr]'),sel={};
 m.querySelectorAll('[data-rof-multi]').forEach(function(box){var name=box.getAttribute('data-rof-multi'),s=box.querySelector('[data-rof-sel]'),ch=box.querySelector('[data-rof-chips]'),vals=[];sel[name]=vals;
  function drawC(){ch.innerHTML=vals.map(function(v){var o=[].find.call(s.options,function(x){return x.value===v;});return '<span class="rof-chip'+(name==='excluded_codes'?' is-ex':'')+'">'+esc(o?o.textContent:v)+'<button type="button" data-rof-rm="'+esc(v)+'" aria-label="شيل">✕</button></span>';}).join('');
   ch.querySelectorAll('[data-rof-rm]').forEach(function(b){b.onclick=function(){var i=vals.indexOf(b.getAttribute('data-rof-rm'));if(i>=0)vals.splice(i,1);drawC();};});}
  s.addEventListener('change',function(){if(s.value&&vals.indexOf(s.value)<0)vals.push(s.value);s.value='';drawC();});});
 m.querySelectorAll('[data-rof-mv]').forEach(function(b){b.onclick=function(){f.elements.segment_min_visits.value=b.getAttribute('data-rof-mv');f.querySelector('input[name="segment"][value="min_visits"]').checked=true;};});
 f.elements.segment_min_visits.addEventListener('input',function(){f.querySelector('input[name="segment"][value="min_visits"]').checked=true;});
 f.elements.segment_department.addEventListener('change',function(){if(f.elements.segment_department.value)f.querySelector('input[name="segment"][value="visited_department"]').checked=true;});
 m.querySelector('[data-rof-cancel]').onclick=function(){m.close();};
 f.addEventListener('submit',function(e){e.preventDefault();err.hidden=true;var E=f.elements,seg=(f.querySelector('input[name="segment"]:checked')||{}).value||'all',msg='';
  if(E.label.value.trim().length<3)msg='اكتب اسم العرض (3 حروف على الأقل)';
  else if(!(+E.percent.value>0&&+E.percent.value<=100))msg='نسبة الخصم من 1 لـ 100';
  else if(!E.valid_from.value||!E.valid_to.value||E.valid_to.value<E.valid_from.value)msg='راجع الفترة (من / إلى)';
  else if(!sel.departments.length&&!sel.providers.length&&!sel.service_codes.length)msg='اختار الخدمات اللي عليها العرض (قسم / طبيب / خدمات)';
  else if(seg==='min_visits'&&!(+E.segment_min_visits.value>=1))msg='اكتب عدد الزيارات';
  else if(seg==='visited_department'&&!E.segment_department.value)msg='اختار القسم';
  if(msg){err.textContent=msg;err.hidden=false;return;}
  var p={label:E.label.value.trim(),description:E.description.value.trim(),percent:+E.percent.value,valid_from:E.valid_from.value,valid_to:E.valid_to.value,
   departments:sel.departments.slice(),providers:sel.providers.slice(),service_codes:sel.service_codes.slice(),excluded_codes:sel.excluded_codes.slice(),segment:seg};
  if(seg==='min_visits')p.segment_min_visits=+E.segment_min_visits.value;if(seg==='visited_department')p.segment_department=E.segment_department.value;
  var b=m.querySelector('[data-rof-save]');b.disabled=true;
  rpc('clinic_reception_offers_manage',{p_action:'create',p:p}).then(function(r){toast('اتضاف العرض «'+((r&&r.label)||p.label)+'» ✓');m.close();if(done)done(r);})
   .catch(function(x){b.disabled=false;err.textContent=x.message;err.hidden=false;});});
 return m;}

w.SSMPDReceptionOffers={attach:attach,attachPackage:attachPackage,openPage:openPage,openToday:openToday,openDetails:openDetails,openAdd:openAdd,_t:{scopeText:scopeText,segText:segText}};
})(window);
