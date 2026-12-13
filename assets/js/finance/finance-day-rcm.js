/* SSMPD — RCM phase 1e: «موافقات التأمين — دفع مؤقت» items inside «حركات اليوم» (design RCM-PHASE1-DESIGN §2 «التقرير اليومي/حركات
   اليوم»): «مدفوعات مؤقتة لحد الموافقة (مستنية)» (count + total), «أرصدة اتحوّلت لتأمين», «ردود فرق موافقة (تحويل بنكي)» (bank, not the
   drawer), «موافقات متأخرة — مرفوضة», and the open cases past day 7 / day 12 (🔔 accountant from day 7, financial manager from day 12).
   A layer on SSMPDShiftMovements.mount (after finance-day-movements.js): the existing screen is NOT changed — the card is added above it and
   reloads with the same shift / period the screen asks for. Data: public.clinic_rcm_day_summary (mig 20261213400000, read-only, the same
   shift selection as clinic_finance_day_movements; money_scope 'none' → counts only). Read-only card: no buttons. If the server has no
   such function yet, the card stays hidden. */
(function(){'use strict';
var SM=window.SSMPDShiftMovements;if(!SM||SM.__rcm)return;
var PREV=SM.mount;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function n(v){return Number(v||0);}
function cnt(v){return '<bdi dir="ltr">'+n(v).toLocaleString('en-US')+'</bdi>';}
function money(v){return window.SSMPDMoney&&window.SSMPDMoney.format?window.SSMPDMoney.format(n(v),{unit:'ج.م'}):'<bdi dir="ltr">'+n(v).toLocaleString('en-US',{maximumFractionDigits:2})+'</bdi> ج.م';}
function day(s){if(!s)return '';var p=String(s).split('-');return p.length===3?'<bdi dir="ltr">'+(+p[2])+'/'+(+p[1])+'</bdi>':esc(s);}
var CSS='.rcmd{border:1px solid #E4E9F2;border-radius:14px;background:#fff;padding:10px 12px;margin:0;display:grid;gap:8px;min-width:0}'+
 '.rcmd[hidden]{display:none!important}.rcmd-h{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:4px 10px}'+
 '.rcmd-h b{font-size:14px;color:#0F369D}.rcmd-h small{font-size:12px;color:#667085}'+
 '.rcmd-g{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:10px}'+
 '.rcmd-t{border:1px solid #E4E9F2;border-radius:10px;padding:8px 10px;display:grid;gap:2px;min-width:0;background:#F8FAFD}'+
 '.rcmd-t small{font-size:12px;color:#475467;line-height:1.4}.rcmd-t b{font-size:17px;color:#16212E;white-space:nowrap}.rcmd-t span{font-size:11.5px;color:#667085;line-height:1.4}'+
 '.rcmd-t.warn b{color:#F15A22}.rcmd-t.neg b{color:#D0402A}'+
 '.rcmd-a{display:flex;flex-wrap:wrap;gap:6px}.rcmd-c{font-size:12px;border-radius:10px;padding:3px 10px;background:#F2F4F7;color:#344054}'+
 '.rcmd-c.o{background:#FFF1EA;color:#B54708}.rcmd-c.r{background:#FDECEA;color:#B42318}'+
 '@media (max-width:720px){.rcmd-g{grid-template-columns:repeat(2,minmax(0,1fr))}.rcmd-t b{font-size:15px}}';
function style(){if(document.getElementById('rcmd-css'))return;var s=document.createElement('style');s.id='rcmd-css';s.textContent=CSS;document.head.appendChild(s);}
function tile(label,count,total,amounts,note,cls){return '<div class="rcmd-t'+(cls?' '+cls:'')+'"><small>'+label+'</small><b>'+(amounts&&total!=null?money(total):cnt(count)+' حالة')+'</b><span>'+
 (amounts&&total!=null?cnt(count)+' حالة'+(note?' · ':''):'')+(note||'')+'</span></div>';}
function html(d){var a=!!d.amounts,age=d.age||{},period=d.from===d.to?'يوم '+day(d.from):'من '+day(d.from)+' لـ '+day(d.to);
 return '<div class="rcmd-h"><b>موافقات التأمين — دفع مؤقت لحد الموافقة</b><small>'+period+(d.whole?' · كل الفرع':' · ورديتك')+'</small></div>'+
  '<div class="rcmd-g">'+
   tile('مدفوعات مؤقتة لحد الموافقة (مستنية)',d.pending&&d.pending.count,d.pending&&d.pending.total,a,'لحد دلوقتي','warn')+
   tile('أرصدة اتحوّلت لتأمين',d.converted&&d.converted.count,d.converted&&d.converted.total,a,'نصيب الجهة')+
   tile('ردود فرق موافقة (تحويل بنكي)',d.refunds&&d.refunds.count,d.refunds&&d.refunds.total,a,'من البنك مش الدرج')+
   tile('موافقات متأخرة — مرفوضة',d.late&&d.late.count,null,false,'الإجمالي المفتوح '+cnt(d.late&&d.late.open_total),'neg')+
  '</div>'+
  '<div class="rcmd-a"><span class="rcmd-c'+(n(age.d7)?' o':'')+'" data-rcmd-d7>🔔 عدّت 7 أيام من تنفيذ الخدمة: '+cnt(age.d7)+'</span>'+
  '<span class="rcmd-c'+(n(age.d12)?' r':'')+'" data-rcmd-d12>🔔 عدّت 12 يوم (المهلة 15): '+cnt(age.d12)+'</span></div>';}
function mount(host,opts){opts=opts||{};
 var base=opts.rpc||function(name,args){return window.SSMPDDb.client.rpc(name,args).then(function(r){if(r.error)throw r.error;return r.data;});};
 var card=null,want=null,seq=0;
 function load(a){want=a;if(!card)return;var my=++seq;
  Promise.resolve(base('clinic_rcm_day_summary',a)).then(function(d){if(my!==seq||!card)return;if(!d||!d.pending){card.hidden=true;return;}card.innerHTML=html(d);card.hidden=false;})
   .catch(function(){if(my===seq&&card)card.hidden=true;});}
 function rpc(name,args){var p=base(name,args);
  if(name==='clinic_finance_shift_movements'){args=args||{};load({p_shift:args.p_shift||null,p_from:args.p_from||null,p_to:args.p_to||null,p_cashier:args.p_cashier||null});}
  return p;}
 var handle=PREV(host,Object.assign({},opts,{rpc:rpc}));
 style();
 var wrap=host.querySelector('.dm-wrap')||host;
 card=document.createElement('section');card.className='rcmd';card.hidden=true;card.setAttribute('data-rcmd','');card.setAttribute('aria-label','موافقات التأمين — دفع مؤقت');
 wrap.insertBefore(card,wrap.firstChild);
 if(want)load(want);
 return Object.assign({},handle,{rcmCard:card});}
SM.mount=mount;SM.__rcm=true;SM.rcmHtml=html;
})();
