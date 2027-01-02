/* One back arrow for every main screen (owner 2026-11-26 «وفي كل الشاشات الرئيسية كذلك», mockup docs/ui-references/mockups/accounting-back-arrow.html, help 298).
   Client-only session history: app.js switchTab() calls SSMPDBackNav.record(tab); the arrow goes back to the previous main screen via
   SSMPDGotoTab. A screen with its own sub-history (the accounting shell sections) registers it with setLocal({canBack, back}) and the
   same arrow steps through it first. Always present (rule 10), greyed when there is nowhere to go. No RPC, no storage. */
(function(w,d){'use strict';
var stack=[],cur='',going=false,local=null,MAX=30,places={},pressing=false;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
/* ---- in-page back (owner 2026-11-27, rule 10): the arrow also steps back INSIDE a screen — it closes the open popup, or presses the screen's own
   «العودة إلى …» / «رجوع …» button — before it goes to the previous main screen. Nothing to register per screen: any such button is found automatically. */
var LINK_RE=/^[\s←→‹›«»]*(العودة(\s|$)|رجوع\s*$|رجوع\s+إلى\s|رجوع\s+(للأقسام|للنتايج|للقايمة|للقائمة|للقوائم|للتفاصيل|للصفحة|للسابق))/,OVERLAY='.modal-backdrop,.rx-modal,.wp-overlay,dialog[open],[role="dialog"]',CLOSE='[data-close],[data-rht-x],[data-hra-close],.modal-close,[data-x],button[aria-label="إغلاق"],button[aria-label="قفل"],button[aria-label="اقفل"],button[aria-label="قفل المحادثة"],button[aria-label="قفل المساعد"],button[aria-label="قفل التفاصيل"],button[aria-label="اقفل التفاصيل"],button[aria-label="إغلاق التفاصيل"],button[aria-label="إغلاق التقرير"],button[aria-label="إغلاق التعديل"],button[aria-label="إغلاق الإعدادات"],button[aria-label="إغلاق المساعدة"],button[aria-label="قفل الدليل"],button[aria-label="قفل الفهرس"]',EXPLICIT='[data-back],[data-detail-back] button,[data-rx-action="back"],#ce-back,.back-link';
function shown(el){return !!(el&&el.isConnected&&!el.hidden&&!el.disabled&&el.getClientRects().length);}
function viewEl(){return d.getElementById('view-container')||d.body;}
function overlayClose(){var o=d.querySelectorAll(OVERLAY),i,c,k;for(i=o.length-1;i>=0;i--){if(!shown(o[i]))continue;c=o[i].querySelectorAll(CLOSE);for(k=0;k<c.length;k++)if(shown(c[k]))return c[k];}return null;}
function isLink(el){var t=(el.textContent||'').trim();return t.length<60&&LINK_RE.test(t);}
function pageBack(){var v=viewEl(),found=null,list,i;
 list=v.querySelectorAll(EXPLICIT);for(i=0;i<list.length;i++){if(shown(list[i])){found=found||list[i];}}
 var all=v.querySelectorAll('button,a');for(i=0;i<all.length;i++){var el=all[i];if(el.id==='back-nav-btn'||el.hasAttribute('data-acs-back')||el.closest(OVERLAY))continue;if(isLink(el)){if(!el.classList.contains('bn-link')&&!el.classList.contains('modal-close'))el.classList.add('bn-link');if(!found&&shown(el))found=el;}}
 return found;}
/* a window over the screen that has no ✕ we know: the browser's Back must not change the screen behind it */
function blocked(){return [].some.call(d.querySelectorAll('.modal-backdrop,.rx-modal,.wp-overlay,dialog[open],[aria-modal="true"]'),shown);}
function target(){return overlayClose()||pageBack();}
function canBack(){return !!((local&&local.canBack&&local.canBack())||target()||stack.length);}
function button(){var b=d.getElementById('back-nav-btn');if(b)return b;var tools=d.querySelector('.topbar-tools');if(!tools)return null;
 b=d.createElement('button');b.type='button';b.id='back-nav-btn';b.className='btn ghost sm header-icon back-nav-btn';b.setAttribute('aria-label','رجوع للصفحة السابقة');b.title='رجوع';
 b.innerHTML='<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M19 12H5M11 6l-6 6 6 6"/></svg>';
 b.onclick=function(){back();};tools.appendChild(b);return b;}
function paint(){var b=button(),ok=canBack();if(b){b.disabled=!ok;b.title=ok?'رجوع':'مفيش صفحة سابقة';}var s=d.querySelector('[data-acs-back]');if(s)s.disabled=!ok;}
var obs=[],queued=false;
function later(){if(queued)return;queued=true;(w.requestAnimationFrame||setTimeout)(function(){queued=false;paint();});}
function watch(){obs.forEach(function(o){o.disconnect();});obs=[];if(!w.MutationObserver)return;[viewEl(),d.body].forEach(function(n){if(!n)return;var o=new w.MutationObserver(later);o.observe(n,{childList:true,subtree:n!==d.body});obs.push(o);});}
function record(tab){if(!tab)return;d.body.classList.toggle('bn-in-acs',tab==='accounting');
 if(tab!==cur&&cur)places[cur]=w.scrollY||0;
 if(tab!==cur&&!going){if(cur){stack.push(cur);if(stack.length>MAX)stack.shift();if(pos)step();}local=null;}
 else if(tab!==cur){local=null;}
 cur=tab;watch();paint();}
function back(byBrowser){if(!(!pressing&&overlayClose())&&local&&local.canBack&&local.canBack()){/* an open window closes before the section behind it steps back */local.back();paint();return true;}
 /* a screen's own «رجوع» may call back() itself: then go on to the previous screen, never press the same button again */
 var t=pressing?null:target();if(t&&w.SSMPDUnsavedText&&w.SSMPDUnsavedText.stops(t))return true;/* typed text in the window: it asks first */if(t){pressing=true;try{t.click();}finally{pressing=false;}later();return true;}
 var prev=stack.pop();if(!prev){paint();return false;}
 if(!byBrowser&&pos>1){pos--;skip++;w.history.back();}
 going=true;try{if(w.SSMPDGotoTab)w.SSMPDGotoTab(prev);}finally{going=false;}putBack(prev,places[prev]);paint();return true;}
/* back to a screen = back to the place the person left in it. The screen loads its data first, so wait for it to be tall enough; any touch stops it. */
function putBack(tab,y){if(!(y>0))return;var n=0,off=false,stop=function(){off=true;};['wheel','touchstart','pointerdown','keydown'].forEach(function(e){d.addEventListener(e,stop,{once:true,passive:true,capture:true});});
 (function go(){if(off||cur!==tab)return;if(d.documentElement.scrollHeight-w.innerHeight>=y){w.scrollTo(0,y);return;}if(++n<25)setTimeout(go,120);})();}
/* ---- the phone's / browser's own Back (screen check 2026-12-31): it left the dashboard from any screen. Each main screen is now one step in the
   browser history (state.ssmpdNav), over one guard step added at the first touch, so Back does exactly what the arrow does: closes the open window,
   steps back inside the screen, then the previous screen; on the last screen a second press leaves. A step with the same number belongs to a screen
   that keeps its own history (the patient's page, the tasks) and is left to it. */
var pos=0,skip=0;
function on(){var c=w.SSMPD_CONFIG;return !!(c&&c.switches&&c.switches.phoneBackInside);}   // config.js: off = the phone's Back as it was
function step(){try{if(!pos)w.history.replaceState(Object.assign({},w.history.state,{ssmpdNav:0}),'');w.history.pushState(Object.assign({},w.history.state,{ssmpdNav:pos+1}),'');pos++;}catch(e){}}
['pointerdown','keydown'].forEach(function(e){d.addEventListener(e,function(){if(cur&&!pos&&on())step();},true);});
/* a link that sets the address («ملف المريض» from the nursing day, a patient link pasted in the bar) also fires popstate, with a step that has no number:
   it goes forward, so it takes the number of the screen it was opened from and is never read as Back */
w.addEventListener('popstate',function(e){if(pos&&!skip&&!(e.state&&'ssmpdNav' in e.state)){try{w.history.replaceState(Object.assign({},e.state,{ssmpdNav:pos}),'');}catch(x){}return;}
 var k=(e.state&&e.state.ssmpdNav)||0;if(skip){skip--;return;}if(!cur||k>=pos){pos=k;return;}
 var n=stack.length,hid=!overlayClose()&&blocked(),did;
 if(hid){d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));did=true;if(blocked()&&w.SSMPDToast)w.SSMPDToast.show('اقفل النافذة المفتوحة الأول','info');}
 else did=back(true);
 if(did&&stack.length===n){skip++;w.history.go(pos-k);return;}
 if(!did){if(k){skip++;w.history.go(-k);k=0;}if(w.SSMPDToast)w.SSMPDToast.show('دوس رجوع مرة كمان لو عايز تخرج من السيستم','info');}
 pos=k;});
w.SSMPDBackNav={record:record,back:function(){return back();},canBack:canBack,setLocal:function(l){local=l||null;paint();},repaint:paint,_t:{stack:function(){return stack.slice();},current:function(){return cur;}}};
})(window,document);
