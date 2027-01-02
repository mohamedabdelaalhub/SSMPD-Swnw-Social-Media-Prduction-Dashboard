/* «شاشة الاستقبال الخفيفة» (owner 2026-12-23 «موافق على الشكل، ابدأ البناء»), step 2. The opening can carry today only (clinic_reception_day → data.light);
   whatever needs more asks for it here first. The rule is one-way: a section or a button that is not listed below as «day is enough» gets the FULL data before
   it draws or opens, so a forgotten one is slower, never wrong. While it loads the screen says «جاري التحميل», never «مفيش» and never 0.
   OFF unless window.SSMPDReceptionLight === true (step 4 sets it); while off, nothing here runs. */
(function(w){'use strict';
/* the day data has every patient of the period with ALL his invoices and packages, and every service named in it */
var DAY_SECTIONS=['','appointments','visits','journey','nursing'];
var DAY_ACTIONS=['rv-redraw','rv-section','back','guide','reload','tl-day','booking-details','confirm','unconfirm','no_answer','arrive','cancel','visit-detail','visit-invoice-print','execute','execute_all','order_cancel','visit_close','shift_open','shift_close','edit-patient','payment-proof','referrer','doctor-grades','fix-setup','catalog-setup',
 /* the booking window decides by itself: a new booking works on the day data (reception-need-booking.js), any other loads the full data */'book','tl-book'];
var running=null,next=null;
function on(){return w.SSMPDReceptionLight===true;}
function heavySection(s){return DAY_SECTIONS.indexOf(s||'')<0;}
function heavyAction(a){return DAY_ACTIONS.indexOf(a)<0;}
function box(host,html,role){var old=host.querySelector('[data-rx-need]');if(old)old.remove();if(!html)return null;var b=document.createElement('section');b.setAttribute('data-rx-need','');b.setAttribute('role',role||'status');
 b.style.cssText='position:sticky;top:8px;z-index:30;display:flex;flex-wrap:wrap;gap:10px;align-items:center;justify-content:space-between;min-height:48px;padding:10px 14px;margin:0 0 12px;border-radius:12px;font-size:14px;line-height:1.8;color:#16212E;'+(role==='alert'?'background:#FDF4F2;border:1px solid #F3C6BD':'background:#F6F8FE;border:1px dashed #B9C6E6');
 b.innerHTML=html;host.insertBefore(b,host.firstChild);return b;}
/* o = {host, fetch: () → Promise (puts the full data in place; false = the screen moved on), done: () → draw / open}. The last request wins; one load at a time */
function full(o){next=o;box(o.host,'<span>جاري التحميل…</span>');if(running)return running;
 running=Promise.resolve().then(o.fetch).then(function(ok){running=null;var n=next;next=null;if(n&&n.host)box(n.host,'');if(ok!==false&&n)n.done();},function(){running=null;var n=next;next=null;if(!n||!n.host||!n.host.isConnected)return;
  var b=box(n.host,'<span>البيانات ما اتحمّلتش. مفيش حاجة اتسجّلت أو ضاعت.</span><button type="button" class="btn btn-primary" data-rx-need-retry>إعادة المحاولة</button>','alert');b.querySelector('button').onclick=function(){full(n);};});
 return running;}
/* for a window opened by its own button, not through the screen's act(): if (gate(c, again)) return; — c = the context it holds. False while the data is full */
function gate(c,again){var R=w.SSMPDReception,dt=c&&c.data;if(!dt||!dt.light||!R||!R.withFull)return false;
 R.withFull(function(){var now=R.ctx&&R.ctx();if(dt.light&&now&&now.data&&!now.data.light)refill(dt,now.data);if(!dt.light)again();});return true;}
/* the full rows go into the SAME object, so a window or a module that already holds it sees them too */
function refill(target,full){Object.keys(target).forEach(function(k){delete target[k];});Object.keys(full).forEach(function(k){target[k]=full[k];});return target;}
w.SSMPDReceptionNeed={gate:gate,refill:refill,on:on,heavySection:heavySection,heavyAction:heavyAction,full:full};
})(window);
