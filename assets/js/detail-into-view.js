/* «التفاصيل تظهر فوق» (owner 2026-12-15: «أي اسم أدوس عليه وليه تفاصيل ما يظهرش في آخر الصفحة، يظهر من فوق»).
   Screens that show a list and, next to it on a computer, the tapped item's details stack the details UNDER the whole list on a phone,
   so a tap seemed to do nothing. On a phone (≤860px) SSMPDDetailView.show(panel, {back}) brings the details to the top of the screen,
   moves focus there, and puts «→ رجوع للقايمة» above them, which takes you back to the item you tapped. On a computer it does nothing
   (the details are already beside the list). On a phone the panel keeps at least a screen of height, so it can reach the top even
   while its content is still loading. Display only: nothing is loaded, saved or removed.
   Used by: patient360.js, service-mapping-review.js, indicator-reports.js, hr-offboarding.js. */
(function(w,d){'use strict';
if(w.SSMPDDetailView)return;
function small(){try{return w.matchMedia('(max-width:860px)').matches;}catch(_){return false;}}
function css(){if(d.getElementById('ssmpd-dv-style'))return;var s=d.createElement('style');s.id='ssmpd-dv-style';
 s.textContent='.dv-back{display:flex;margin:4px 0 8px;scroll-margin-top:72px}.dv-back-btn{font:inherit;font-weight:700;font-size:14px;color:#0F369D;background:#EEF2FB;border:1px solid rgba(15,54,157,.18);border-radius:999px;min-height:40px;padding:6px 16px;cursor:pointer}'+
  '.dv-back-btn:focus-visible{outline:3px solid #F15A22;outline-offset:2px}[data-dv-panel]{scroll-margin-top:72px}[data-dv-panel]:focus{outline:none}@media(max-width:860px){[data-dv-panel]{min-height:calc(100vh - 120px)}}@media(min-width:861px){.dv-back{display:none}}';
 (d.head||d.documentElement).appendChild(s);}
function find(back){if(!back)return null;if(typeof back==='function')return back();return typeof back==='string'?d.querySelector(back):back;}
function show(panel,opts){opts=opts||{};if(!panel||!panel.parentNode||!small())return false;css();
 var bar=panel.previousElementSibling;
 if(!(bar&&bar.hasAttribute('data-dv-back'))){bar=d.createElement('div');bar.className='dv-back';bar.setAttribute('data-dv-back','');panel.parentNode.insertBefore(bar,panel);}
 bar.innerHTML='<button type="button" class="dv-back-btn" data-dv-back-btn>→ رجوع للقايمة</button>';
 bar.querySelector('button').onclick=function(){var t=find(opts.back);bar.remove();if(t){if(t.scrollIntoView)try{t.scrollIntoView({block:'center'});}catch(_){try{t.scrollIntoView();}catch(__){}}try{t.focus({preventScroll:true});}catch(_){}}};
 panel.setAttribute('data-dv-panel','');if(!panel.hasAttribute('tabindex'))panel.setAttribute('tabindex','-1');
 if(bar.scrollIntoView)try{bar.scrollIntoView({block:'start'});}catch(_){try{bar.scrollIntoView(true);}catch(__){}}
 try{panel.focus({preventScroll:true});}catch(_){}
 return true;}
w.SSMPDDetailView={show:show,small:small};
})(window,document);
