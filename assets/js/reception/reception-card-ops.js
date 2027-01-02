/* البند 7 — أزرار «تشغيل اليوم» جوه كارت الحجز (owner 2026-12-13, option «ب» via main chat 9; mockup
   docs/ui-references/mockups/shots/item-7). On an opened booking card of TODAY («الحجز والاستقبال» timeline, [data-tl-card]) the
   next step of the patient's journey shows as a row of buttons: «نادي» / «بدأ الكشف» / «إنهاء الزيارة» / «عودة للطبيب» / «طلب خدمة» /
   «حصّل». NO new action and NO RPC: the buttons are exactly the ones the «تشغيل اليوم» card shows THIS role (SSMPDTodayOps.actions,
   same gates), and pressing one runs the real card handler (SSMPDTodayOps.press) — same confirm windows, same supplies guard, same
   «WhatsApp once» call rule. «تشغيل اليوم» itself is untouched and stays where it is. When the board is not loaded yet it is loaded once,
   hidden, inside the reception host (its normal panel), so the handlers have their root; live workspaces only (never the trial). */
(function(w,d){'use strict';
var KEEP=['call','consultation_start','visit_complete','resume','request_service','collect_due'];
var waiting=null,timer=null;
function T(){return w.SSMPDTodayOps;}
function ctx(){try{return w.SSMPDReception&&w.SSMPDReception.ctx&&w.SSMPDReception.ctx();}catch(e){return null;}}
function live(c){return !!(c&&c.data&&c.data.workspace&&c.data.workspace.mode==='live');}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(ch){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch];});}
function cairoDay(){if(w.SSMPDBusinessDay&&w.SSMPDBusinessDay.today)return w.SSMPDBusinessDay.today();return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}
function ensure(){
 if(T()&&T().ready())return Promise.resolve(true);
 var c=ctx(),M=w.SSMPDReceptionModules;if(!c||!c.host||!live(c)||!T()||!M||typeof M.panel!=='function')return Promise.resolve(false);
 if(!c.host.querySelector('[data-journey-root]')){var h=d.createElement('div');h.hidden=true;h.setAttribute('data-bco-holder','');h.innerHTML=M.panel('journey',c);c.host.appendChild(h);}
 if(waiting)return waiting;
 waiting=new Promise(function(ok){var end=Date.now()+10000;(function tick(){if(T()&&T().ready()){waiting=null;ok(true);return;}if(Date.now()>end){waiting=null;ok(false);return;}setTimeout(tick,150);})();});
 return waiting;}
function todayAppointment(id){var list=T()&&T().appointments?T().appointments():[];return list.find(function(a){return a.id===id;})||null;}
function actionsFor(id){if(!T()||!T().actions)return [];return T().actions(id).filter(function(x){return KEEP.indexOf(x.name)>=0;});}
function sig(list){return list.map(function(x){return x.name+'|'+x.id+'|'+x.label;}).join('/');}
function rowHtml(list){return '<div class="bco-row" data-bco="'+esc(sig(list))+'" role="group" aria-label="من تشغيل اليوم"><span class="bco-tag">من «تشغيل اليوم»</span>'+list.map(function(x,i){
 return '<button type="button" class="btn rx-top-btn bco-btn'+(x.primary||i===0?' bco-main':'')+'" data-bco-press="'+esc(x.name)+'" data-bco-id="'+esc(x.id)+'" data-bco-v2="'+(x.v2?'1':'')+'">'+esc(x.label)+'</button>';}).join('')+'</div>';}
function paint(card){var id=card.getAttribute('data-tl-card'),old=card.querySelector('[data-bco]'),list=todayAppointment(id)?actionsFor(id):[],html=list.length?rowHtml(list):'',want=list.length?sig(list):'';
 /* repaint only on a change, so the page observer below never loops */
 if(old&&old.getAttribute('data-bco')===want)return;if(old)old.remove();if(!html)return;
 var foot=card.querySelector('footer');if(foot)foot.insertAdjacentHTML('beforebegin',html);}
function candidates(){var c=ctx();if(!c||!live(c)||!c.host)return [];var ap=(c.data&&c.data.appointments)||[],today=cairoDay();
 return [].slice.call(c.host.querySelectorAll('article[data-tl-card]:not([hidden])')).filter(function(card){var a=ap.find(function(x){return x.id===card.getAttribute('data-tl-card');});
  return a&&['arrived','completed'].indexOf(a.status)>=0&&String(a.starts_at||'').length&&new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(a.starts_at))===today;});}
function scan(){var cards=candidates();if(!cards.length)return;ensure().then(function(ok){if(!ok)return;candidates().forEach(paint);});}
function later(ms){clearTimeout(timer);timer=setTimeout(scan,ms||60);}
/* a command saved from the card itself (reception-workspace.js): the hidden board still had the old amount for up to a minute, so «تحصيل 425» stayed after the
   patient paid. The amount button goes at once and the row is drawn again from fresh data. The board's own screen refreshes itself: not touched. */
var MONEY=['visit_close','collect','collect_multi','collect_split','credit_apply','execute','order_add','order_cancel'];
function saved(action){if(MONEY.indexOf(action)<0||!T()||!T().reload||!d.querySelector('[data-bco-holder] [data-journey-root]'))return;
 var job=T().reload();if(/^(collect|credit)/.test(action))d.querySelectorAll('[data-bco-press="collect_due"]').forEach(function(b){b.remove();});
 Promise.resolve(job).then(function(){later(60);});}
d.addEventListener('click',function(e){
 var b=e.target.closest&&e.target.closest('[data-bco-press]');
 if(b){e.preventDefault();var done=T()&&T().press(b.getAttribute('data-bco-press'),b.getAttribute('data-bco-id'),!!b.getAttribute('data-bco-v2'));
  if(!done&&w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show('تعذر تنفيذ الإجراء — افتح «تشغيل اليوم» وجرّب تاني.','error');
  /* the board refreshes itself after the action; repaint this card's row from the fresh board */
  [1200,3000].forEach(function(ms){setTimeout(scan,ms);});return;}
 if(e.target.closest&&e.target.closest('[data-tl-open]'))later(60);
},false);
if(w.MutationObserver)new MutationObserver(function(recs){if(recs.some(function(r){return !(r.target.closest&&r.target.closest('[data-bco],[data-bco-holder]'));}))later(250);}).observe(d.documentElement,{childList:true,subtree:true});
w.SSMPDBookingCardOps={scan:scan,saved:saved,ensure:ensure,KEEP:KEEP.slice()};
})(window,document);
