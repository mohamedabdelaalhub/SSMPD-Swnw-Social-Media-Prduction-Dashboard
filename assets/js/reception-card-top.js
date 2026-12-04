/* «الأكتر استخدام» on the reception booking card (owner «موافق، ابدأ بكارت الحجز في الريسبشن» 2026-12-03,
   mockup docs/ui-references/mockups/usage-ranked-buttons.html §2). Heatmap: «إجراءات أخرى» was opened 473 times in 3 weeks.
   The card's «⋯» menu is still built in reception-workspace.js with all its role/state gates; this file only MOVES up to
   three of the buttons that menu already produced out in front of it, by booking state. Nothing is added, removed or
   re-gated (rules 9 and 11): a button the menu would not show is never shown here. The rest stay in «⋯ المزيد» (owner 2026-12-04 «بدل الباقي خليها المزيد») with
   type-to-search (rule 12) and a ✕ close (rule 10). */
(function(w,d){'use strict';
if(w.SSMPDRxCardTop)return;
/* first match wins, max 3 — order per state from the approved mockup table */
var ORDER={
 unconfirmed:['confirm','reschedule','edit-patient'],
 confirmed:['reschedule','booking-discount','edit-patient'],
 visit:['arrived-collect','visit-discount','edit-patient']
};
var MAX=3,BTN=/<button type="button" class="btn[^"]*" data-rx-action="([^"]+)"[^>]*>[\s\S]*?<\/button>/g;
function state(a){if(!a)return null;if(a.status==='booked')return a.confirmed_at?'confirmed':'unconfirmed';if(a.status==='arrived'||a.status==='completed')return 'visit';return null;}
function norm(v){return String(v==null?'':v).trim().toLowerCase().replace(/[٠-٩]/g,function(n){return '٠١٢٣٤٥٦٧٨٩'.indexOf(n);}).replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/[ً-ْ]/g,'');}
/* more = the full '<details class="rx-tl-more">…<div>BUTTONS</div></details>' string from reception-workspace.js */
function split(more,a){
 var open='<div>',close='</div></details>',i=more.indexOf(open),j=more.lastIndexOf(close);
 if(i<0||j<i)return {top:'',more:more};
 var inner=more.slice(i+open.length,j),list=[],m;BTN.lastIndex=0;
 while((m=BTN.exec(inner)))list.push({action:m[1],html:m[0]});
 var order=ORDER[state(a)]||[],top=[],used={};
 order.forEach(function(k){if(top.length>=MAX)return;for(var n=0;n<list.length;n++){if(!used[n]&&list[n].action===k){used[n]=1;top.push(list[n].html.replace('class="btn"','class="btn rx-top-btn"'));break;}}});
 var rest=list.filter(function(x,n){return !used[n];}).map(function(x){return x.html;});
 var menu='<details class="rx-tl-more rx-tl-rest"><summary aria-label="إجراءات أخرى"><span aria-hidden="true">⋯</span><span class="rx-rest-word">المزيد</span>'+(rest.length?'<span class="rx-rest-n">'+rest.length+'</span>':'')+'</summary><div>'
  +'<p class="rx-rest-head"><input type="search" data-rx-rest-q placeholder="اكتب اسم الزرار…" aria-label="بحث في المزيد من الإجراءات" autocomplete="off"><button type="button" class="rx-rest-x" data-rx-rest-x aria-label="قفل">✕</button></p>'
  +rest.join('')+'<p class="rx-rest-none" data-rx-rest-none hidden>مفيش إجراء بالاسم ده هنا.</p></div></details>';
 return {top:top.join(''),more:menu};
}
d.addEventListener('input',function(e){var q=e.target&&e.target.closest&&e.target.closest('[data-rx-rest-q]');if(!q)return;var box=q.closest('.rx-tl-rest>div'),t=norm(q.value),n=0;
 box.querySelectorAll('[data-rx-action]').forEach(function(b){var ok=!t||norm(b.textContent).indexOf(t)!==-1;b.hidden=!ok;if(ok)n++;});box.querySelector('[data-rx-rest-none]').hidden=n>0;});
d.addEventListener('click',function(e){var x=e.target&&e.target.closest&&e.target.closest('[data-rx-rest-x]');if(!x)return;var det=x.closest('details'),q=det.querySelector('[data-rx-rest-q]');q.value='';q.dispatchEvent(new Event('input',{bubbles:true}));det.open=false;});
d.addEventListener('toggle',function(e){var det=e.target;if(det&&det.classList&&det.classList.contains('rx-tl-rest')&&det.open){var q=det.querySelector('[data-rx-rest-q]');if(q&&w.matchMedia&&w.matchMedia('(hover:hover)').matches)q.focus();}},true);
w.SSMPDRxCardTop={split:split,ORDER:ORDER,state:state};
})(window,document);
