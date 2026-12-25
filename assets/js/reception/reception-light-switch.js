/* «شاشة الاستقبال الخفيفة», step 4: the switch (mig 20261223340000). Off for everyone; the employees the owner names see one line with one button and move
   between the old and the light screen themselves. Asked once per signed-in account; no answer, a slow answer or an error = the old screen. */
(function(w){'use strict';
var asked=null,who='',allowed=false,saving=0;
function me(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;return a&&a.id||'';}
function db(){return w.SSMPDDb&&w.SSMPDDb.receptionLightScreen;}
function off(){allowed=false;w.SSMPDReceptionLight=false;}
function ready(){var id=me();if(!db()||!id){return Promise.resolve();}if(asked&&who===id)return asked;who=id;off();var done=false;
 asked=new Promise(function(ok){var t=setTimeout(function(){done=true;asked=null;ok();},2500);
  Promise.resolve().then(function(){return db()(null);}).then(function(r){clearTimeout(t);if(!done&&me()===id&&r){allowed=r.allowed===true;/* on without «allowed» = open for everyone: no trial line */w.SSMPDReceptionLight=r.on===true;}ok();},function(){clearTimeout(t);ok();});});return asked;}
function set(on,reload){var n=++saving;w.SSMPDReceptionLight=on;/* the screen changes at once; remembering the choice comes after */
 Promise.resolve(db()(on)).catch(function(){if(n===saving&&w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show('الشاشة اتغيّرت دلوقتي بس، والاختيار ما اتحفظش. لو فتحت البرنامج تاني، دوس الزرار تاني.','error');});return reload();}
function bar(host,reload){var old=host&&host.querySelector('[data-rx-light]');if(old)old.remove();if(!host||!allowed||who!==me())return;var on=w.SSMPDReceptionLight===true,b=document.createElement('div');b.setAttribute('data-rx-light','');
 b.style.cssText='display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;justify-content:space-between;margin:0 0 12px;padding:8px 14px;border-radius:12px;background:#F6F8FE;border:1px solid #D5DEF3;color:#16212E;font-size:14px;line-height:1.8';
 b.innerHTML='<span>'+(on?'أنت على <b>الشاشة الخفيفة</b> (تجربة).':'أنت على <b>الشاشة القديمة</b>.')+'</span><button type="button" class="btn" style="min-height:44px" data-rx-light-btn>'+(on?'ارجع للشاشة القديمة':'جرّب الشاشة الخفيفة')+'</button>';
 b.querySelector('button').onclick=function(){this.disabled=true;this.textContent='جاري التحميل…';set(!on,reload);};host.insertBefore(b,host.firstChild);}
w.SSMPDReceptionLightSwitch={ready:ready,bar:bar};
})(window);
