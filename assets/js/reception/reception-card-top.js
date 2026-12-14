/* «الأكتر استخدام» on the reception booking card (owner «موافق، ابدأ بكارت الحجز في الريسبشن» 2026-12-03,
   mockup docs/ui-references/mockups/usage-ranked-buttons.html §2). Heatmap: «إجراءات أخرى» was opened 473 times in 3 weeks.
   The card's «⋯» menu is still built in reception-workspace.js with all its role/state gates; this file only MOVES up to
   three of the buttons that menu already produced out in front of it, by booking state. Nothing is added, removed or
   re-gated (rules 9 and 11): a button the menu would not show is never shown here. The rest stay in «⋯ المزيد» (owner 2026-12-04 «بدل الباقي خليها المزيد») with
   type-to-search (rule 12) and a ✕ close (rule 10).
   «عداد الضغطات» (owner «طبق عداد الضغطات» 2026-12-14, item 6): every press of a card button ([data-rx-action] out front or in
   «⋯ المزيد») is counted PER USER on this device (localStorage «ssmpd.rxCardUse.<admin id>», nothing sent anywhere). Once a user
   has pressed at least MIN_CLICKS card buttons, the 3 front buttons are HIS most-pressed ones among what the menu already shows
   (ties keep the state order above, then the menu order); the least-used stay in «⋯ المزيد». Still nothing is added, removed or
   re-gated — only the place changes. «⋯ المزيد» gets «رجّع الترتيب الأصلي» (clears his counts → the state order above). */
(function(w,d){'use strict';
if(w.SSMPDRxCardTop)return;
/* first match wins, max 3 — order per state from the approved mockup table */
var ORDER={
 unconfirmed:['confirm','reschedule','edit-patient'],
 confirmed:['reschedule','booking-discount','edit-patient'],
 visit:['arrived-collect','visit-discount','edit-patient']
};
var MIN_CLICKS=10;
function me(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;return a&&a.id?String(a.id):'';}
function useKey(){var id=me();return id?'ssmpd.rxCardUse.'+id:'';}
function uses(){var k=useKey();if(!k)return {};try{var v=JSON.parse(w.localStorage.getItem(k)||'{}');return v&&typeof v==='object'?v:{};}catch(e){return {};}}
function total(u){var n=0;for(var k in u)if(Object.prototype.hasOwnProperty.call(u,k))n+=Number(u[k])||0;return n;}
function bump(action){var k=useKey();if(!k||!action)return;var u=uses();u[action]=(Number(u[action])||0)+1;try{w.localStorage.setItem(k,JSON.stringify(u));}catch(e){}}
function resetUse(){var k=useKey();if(!k)return;try{w.localStorage.removeItem(k);}catch(e){}}
function personal(){return total(uses())>=MIN_CLICKS;}
var MAX=3,BTN=/<button type="button" class="btn[^"]*" data-rx-action="([^"]+)"[^>]*>[\s\S]*?<\/button>/g;
function state(a){if(!a)return null;if(a.status==='booked')return a.confirmed_at?'confirmed':'unconfirmed';if(a.status==='arrived'||a.status==='completed')return 'visit';return null;}
function norm(v){return String(v==null?'':v).trim().toLowerCase().replace(/[٠-٩]/g,function(n){return '٠١٢٣٤٥٦٧٨٩'.indexOf(n);}).replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[ً-ْ]/g,'');}
/* more = the full '<details class="rx-tl-more">…<div>BUTTONS</div></details>' string from reception-workspace.js */
function split(more,a){
 var open='<div>',close='</div></details>',i=more.indexOf(open),j=more.lastIndexOf(close);
 if(i<0||j<i)return {top:'',more:more};
 var inner=more.slice(i+open.length,j),list=[],m;BTN.lastIndex=0;
 while((m=BTN.exec(inner)))list.push({action:m[1],html:m[0]});
 var order=ORDER[state(a)]||[],top=[],used={},mine=personal();
 if(mine){var u=uses(),rank=list.map(function(x,n){var o=order.indexOf(x.action);return {n:n,c:Number(u[x.action])||0,o:o<0?99:o};});
  rank.sort(function(p,q){return q.c-p.c||p.o-q.o||p.n-q.n;});order=rank.map(function(r){return list[r.n].action;});}
 order.forEach(function(k){if(top.length>=MAX)return;for(var n=0;n<list.length;n++){if(!used[n]&&list[n].action===k){used[n]=1;top.push(list[n].html.replace(/class="btn([^"]*)"/,function(m,c){return /(^|\s)rx-top-btn(\s|$)/.test(c)?m:'class="btn'+c+' rx-top-btn"';}));break;}}});
 var rest=list.filter(function(x,n){return !used[n];}).map(function(x){return x.html;});
 var menu='<details class="rx-tl-more rx-tl-rest"><summary aria-label="إجراءات أخرى"><span aria-hidden="true">⋯</span><span class="rx-rest-word">المزيد</span>'+(rest.length?'<span class="rx-rest-n">'+rest.length+'</span>':'')+'</summary><div>'
  +'<p class="rx-rest-head"><input type="search" data-rx-rest-q placeholder="اكتب اسم الزرار…" aria-label="بحث في المزيد من الإجراءات" autocomplete="off"><button type="button" class="rx-rest-x" data-rx-rest-x aria-label="قفل">✕</button></p>'
  +(mine?'<p class="rx-rest-mine" data-rx-rest-mine>الزراير اللي قدام مترتبة حسب استخدامك <button type="button" class="rx-rest-reset" data-rx-rest-reset>رجّع الترتيب الأصلي</button></p>':'')
  +rest.join('')+'<p class="rx-rest-none" data-rx-rest-none hidden>مفيش إجراء بالاسم ده هنا.</p>'+'</div></details>';
 return {top:top.join(''),more:menu};
}
d.addEventListener('input',function(e){var q=e.target&&e.target.closest&&e.target.closest('[data-rx-rest-q]');if(!q)return;var box=q.closest('.rx-tl-rest>div'),t=norm(q.value),n=0;
 box.querySelectorAll('[data-rx-action]').forEach(function(b){var ok=!t||norm(b.textContent).indexOf(t)!==-1;b.hidden=!ok;if(ok)n++;});box.querySelector('[data-rx-rest-none]').hidden=n>0;});
d.addEventListener('click',function(e){var x=e.target&&e.target.closest&&e.target.closest('[data-rx-rest-x]');if(!x)return;var det=x.closest('details'),q=det.querySelector('[data-rx-rest-q]');q.value='';q.dispatchEvent(new Event('input',{bubbles:true}));det.open=false;});
d.addEventListener('toggle',function(e){var det=e.target;if(det&&det.classList&&det.classList.contains('rx-tl-rest')&&det.open){var q=det.querySelector('[data-rx-rest-q]');if(q&&w.matchMedia&&w.matchMedia('(hover:hover)').matches)q.focus();}},true);
/* count a press of a card button (front or «⋯ المزيد»); capture so it is counted even when the handler re-renders the card */
d.addEventListener('click',function(e){var b=e.target&&e.target.closest&&e.target.closest('.rx-top-btn[data-rx-action],.rx-tl-rest [data-rx-action]');if(b&&!b.disabled)bump(b.getAttribute('data-rx-action'));},true);
d.addEventListener('click',function(e){var r=e.target&&e.target.closest&&e.target.closest('[data-rx-rest-reset]');if(!r)return;e.preventDefault();resetUse();
 var det=r.closest('details');if(det)det.open=false;if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show('رجع الترتيب الأصلي للزراير');
 try{var c=w.SSMPDReception&&w.SSMPDReception.ctx&&w.SSMPDReception.ctx();var f=c&&(c.refresh||c.load);if(f)f();}catch(_){}});
w.SSMPDRxCardTop={split:split,ORDER:ORDER,state:state,uses:uses,reset:resetUse,MIN_CLICKS:MIN_CLICKS};
})(window,document);
