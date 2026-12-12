/* «＋ خدمات متعددة» — pick many services (lab tests first) at once (owner 2026-12-02 «موافق على التحاليل مرة واحدة»).
   A checkbox list with type-to-search (Arabic/English/code), a basket with count + total + ✕ chips, one doctor for all,
   and «أضف الكل (N)». Each line is still its own server call (order_add), one after the other, with a result per line:
   nothing new on the server side, every rule (duplicate warning, closed visit, permissions) still applies per line.
   Used in two places: the visit detail window (next to «إضافة خدمة للزيارة», which stays) and the booking window
   (fills the «خدمة إضافية» rows, which walk-in adds to the same visit at arrival). Mockup: docs/ui-references/mockups/lab-multi-pick.html */
(function(){'use strict';
var LAB=/تحاليل|تحليل|معمل|مختبر|lab/i;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(ch){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch];});}
function money(v){var n=Number(v);return isFinite(n)?n.toLocaleString('en-US',{maximumFractionDigits:2})+' ج':'—';}
function norm(s){var S=window.SSMPDSelectSearch;if(S&&S.norm)return S.norm(String(s||''));return String(s||'').toLowerCase().replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[ً-ْ]/g,'').replace(/[٠-٩]/g,function(d){return String('٠١٢٣٤٥٦٧٨٩'.indexOf(d));});}
function isLab(s){return LAB.test(String(s&&s.department||''));}
function usable(list){return (list||[]).filter(function(s){return s&&s.id&&!s._sl&&!s.placeholder&&s.active!==false;});}
function sorted(list){return usable(list).slice().sort(function(a,b){var la=isLab(a)?0:1,lb=isLab(b)?0:1;if(la!==lb)return la-lb;return String(a.name||'').localeCompare(String(b.name||''),'ar');});}

/* opts: {title, services, providers?, provider?, providerNote?, okLabel?, onConfirm(picked, providerId, report) → Promise<boolean done>} */
function open(opts){
 var prev=document.querySelector('.mp-backdrop');if(prev)prev.remove();
 var all=sorted(opts.services),picked=[],busy=false,previous=document.activeElement,hasLab=all.some(isLab);
 var provs=opts.providers||null,labProv=provs&&provs.find(isLab);
 var root=document.createElement('div');root.className='mp-backdrop';
 root.innerHTML='<section class="mp" role="dialog" aria-modal="true" aria-labelledby="mp-title">'+
  '<header class="mp-head"><h3 id="mp-title">'+esc(opts.title||'اختيار خدمات متعددة')+'</h3><button type="button" class="mp-close" data-mp-close aria-label="إغلاق">✕</button></header>'+
  '<div class="mp-body"><div class="mp-pick">'+
   '<label class="mp-f">ابحث بالاسم أو الكود (عربي أو إنجليزي)<input type="search" data-mp-search autocomplete="off" placeholder="مثلاً: سكر، CBC، 1203"></label>'+
   (hasLab?'<div class="mp-filters" role="group" aria-label="القسم"><button type="button" class="mp-pill" data-mp-dept="lab" aria-pressed="true">التحاليل</button><button type="button" class="mp-pill" data-mp-dept="all" aria-pressed="false">كل الخدمات</button></div>':'')+
   '<p class="mp-count" data-mp-count role="status"></p><div class="mp-list" data-mp-list role="group" aria-label="الخدمات"></div></div>'+
  '<aside class="mp-side"><div class="mp-basket" aria-live="polite"><div class="mp-bh">🧺 المختار <span data-mp-n>0</span><b data-mp-total dir="ltr">0 ج</b></div><div class="mp-chips" data-mp-chips></div><p class="mp-empty" data-mp-empty>علّم على الخدمات من القايمة — تقدر تختار كذا واحدة مرة واحدة.</p></div>'+
   (provs?'<label class="mp-f">الطبيب / الجهة المنفذة (لكل المختار)<select data-mp-provider data-ss-off><option value="">اختر</option>'+provs.map(function(p){return '<option value="'+esc(p.id)+'">'+esc(p.name)+(p.department?' — '+esc(p.department):'')+'</option>';}).join('')+'</select></label>':'')+
   (opts.providerNote?'<p class="mp-note">'+esc(opts.providerNote)+'</p>':'')+
   '<ol class="mp-results" data-mp-results hidden></ol></aside></div>'+
  '<footer class="mp-foot"><button type="button" class="btn btn-primary" data-mp-ok disabled></button><button type="button" class="btn" data-mp-cancel>إلغاء</button></footer></section>';
 document.body.appendChild(root);
 var q=root.querySelector('[data-mp-search]'),listEl=root.querySelector('[data-mp-list]'),ok=root.querySelector('[data-mp-ok]'),provSel=root.querySelector('[data-mp-provider]'),dept=hasLab?'lab':'all';
 if(provSel){var want=opts.provider||(labProv&&labProv.id)||'';if(want)provSel.value=want;}
 function close(){if(busy)return;root.remove();if(previous&&previous.isConnected)try{previous.focus();}catch(e){}if(opts.onClose)opts.onClose();}
 function has(id){return picked.some(function(x){return x.id===id;});}
 function paintList(){var t=norm(q.value.trim()),rows=all.filter(function(s){if(dept==='lab'&&!t&&!isLab(s))return false;if(!t)return true;return norm([s.name,s.code,s.name_en,s.department].join(' ')).indexOf(t)>=0;});
  listEl.innerHTML=rows.length?rows.map(function(s){return '<label class="mp-it'+(has(s.id)?' is-on':'')+'"><input type="checkbox" data-mp-id="'+esc(s.id)+'"'+(has(s.id)?' checked':'')+'><span class="mp-nm">'+esc(s.name)+(s.code?' <i dir="ltr">'+esc(s.code)+'</i>':'')+(isLab(s)?'':'<small>'+esc(s.department||'')+'</small>')+'</span><b dir="ltr">'+esc(money(s.price))+'</b></label>';}).join(''):'<p class="mp-none">مفيش خدمة بالاسم ده'+(dept==='lab'&&!t?' في التحاليل':'')+'</p>';
  root.querySelector('[data-mp-count]').textContent=rows.length+' خدمة'+(t?' مطابقة':'');}
 function paintBasket(){var total=picked.reduce(function(a,s){return a+(Number(s.price)||0);},0);root.querySelector('[data-mp-n]').textContent=picked.length;root.querySelector('[data-mp-total]').textContent=money(total);
  root.querySelector('[data-mp-chips]').innerHTML=picked.map(function(s){return '<span class="mp-ch">'+esc(s.name)+'<button type="button" data-mp-drop="'+esc(s.id)+'" aria-label="شيل '+esc(s.name)+'">✕</button></span>';}).join('');
  root.querySelector('[data-mp-empty]').hidden=picked.length>0;ok.textContent=(opts.okLabel||'أضف الكل')+' ('+picked.length+')';ok.disabled=!picked.length||busy;}
 function toggle(id,on){var s=all.find(function(x){return x.id===id;});if(!s)return;if(on&&!has(id))picked.push(s);if(!on)picked=picked.filter(function(x){return x.id!==id;});paintBasket();var cb=listEl.querySelector('[data-mp-id="'+(window.CSS&&CSS.escape?CSS.escape(id):id)+'"]');if(cb){cb.checked=on;cb.closest('.mp-it').classList.toggle('is-on',on);}}
 listEl.addEventListener('change',function(e){var cb=e.target.closest('[data-mp-id]');if(cb)toggle(cb.dataset.mpId,cb.checked);});
 root.querySelector('[data-mp-chips]').addEventListener('click',function(e){var b=e.target.closest('[data-mp-drop]');if(b)toggle(b.dataset.mpDrop,false);});
 q.addEventListener('input',paintList);
 Array.prototype.forEach.call(root.querySelectorAll('[data-mp-dept]'),function(b){b.onclick=function(){dept=b.dataset.mpDept;Array.prototype.forEach.call(root.querySelectorAll('[data-mp-dept]'),function(x){x.setAttribute('aria-pressed',String(x===b));});paintList();};});
 root.querySelector('[data-mp-close]').onclick=close;root.querySelector('[data-mp-cancel]').onclick=close;
 root.addEventListener('click',function(e){if(e.target===root)close();});
 root.addEventListener('keydown',function(e){if(e.key==='Escape'){e.preventDefault();e.stopPropagation();close();}});
 var resEl=root.querySelector('[data-mp-results]');
 function report(s,good,msg){resEl.hidden=false;var li=document.createElement('li');li.className=good?'is-ok':'is-bad';li.textContent=(good?'✓ ':'✕ ')+s.name+(msg?' — '+msg:'');resEl.appendChild(li);if(good){picked=picked.filter(function(x){return x.id!==s.id;});paintBasket();paintList();}}
 ok.onclick=function(){if(busy||!picked.length)return;var pv=provSel?provSel.value:'';if(provSel&&!pv){provSel.focus();provSel.classList.add('mp-need');resEl.hidden=false;resEl.innerHTML='<li class="is-bad">اختار الطبيب أو الجهة المنفذة الأول</li>';return;}
  provSel&&provSel.classList.remove('mp-need');resEl.innerHTML='';busy=true;ok.disabled=true;ok.textContent='بيتضاف…';
  Promise.resolve(opts.onConfirm(picked.slice(),pv,report)).then(function(done){busy=false;if(done)close();else paintBasket();},function(err){busy=false;report({name:'تعذر الحفظ'},false,err&&err.message);paintBasket();});};
 paintList();paintBasket();setTimeout(function(){try{q.focus();}catch(e){}},0);return root;}

/* Visit detail window: one order_add per line, one after the other, then reload. */
function visit(c,visitId){
 var v=(c.data.visits||[]).find(function(x){return x.id===visitId;}),okN=0;
 return open({title:'إضافة خدمات متعددة للزيارة'+(v&&v.visit_no?' '+v.visit_no:''),services:c.data.services,providers:c.data.providers,okLabel:'أضف الكل',
  onConfirm:function(list,provider,report){var bad=0;return list.reduce(function(p,s){return p.then(function(){return Promise.resolve(c.command('order_add',{visit_id:visitId,service_id:s.id,provider_id:provider,quantity:1},crypto.randomUUID())).then(function(){okN++;report(s,true);},function(e){bad++;report(s,false,(e&&e.message)||'اترفضت');});});},Promise.resolve()).then(function(){
   if(!bad&&window.SSMPDToast&&window.SSMPDToast.show)window.SSMPDToast.show('اتضاف '+okN+' على الزيارة','success');return !bad;});},
  /* the visit window closed when this opened: after any added line, reload and reopen it with the new services */
  onClose:function(){if(!okN||!c.load)return;Promise.resolve(c.load()).then(function(){if(c.act&&!document.querySelector('.rx-modal'))c.act('visit-detail',visitId);}).catch(function(){});}});}

/* Booking window: adds one «خدمة إضافية» row per pick (walk-in → added to the same visit at arrival). */
function booking(form){var add=form&&form.querySelector('[data-rx-add-extra]');if(!add||form.querySelector('[data-mp-booking]'))return;var data=arguments[1]&&arguments[1].data||{};
 var b=document.createElement('button');b.type='button';b.className='btn ghost';b.setAttribute('data-mp-booking','');b.textContent='☑ اختر كذا خدمة مرة واحدة';add.insertAdjacentElement('afterend',b);
 b.onclick=function(){open({title:'اختيار خدمات إضافية للحجز',services:data.services,okLabel:'ضيفهم للحجز',providerNote:'كل خدمة هتتضاف كسطر «خدمة إضافية» — تقدر تغيّر الطبيب في أي سطر بعدها. لو «بدون ميعاد» هتتضاف على نفس الزيارة أول ما تسجّل الحضور.',
  onConfirm:function(list,_p,report){list.forEach(function(s){add.click();var rows=form.querySelectorAll('[data-rx-extra]'),row=rows[rows.length-1],sel=row&&row.querySelector('[data-x-service]');if(!sel){report(s,false,'تعذر إضافة السطر');return;}sel.value=s.id;sel.dispatchEvent(new Event('change',{bubbles:true}));report(s,sel.value===s.id);});return true;}});};}

window.SSMPDMultiPick={open:open,visit:visit,booking:booking,isLab:isLab};
})();
