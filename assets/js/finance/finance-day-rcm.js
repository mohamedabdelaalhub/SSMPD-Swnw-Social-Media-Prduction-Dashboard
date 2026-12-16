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
var CSS='.calm-hk{display:grid;grid-template-columns:minmax(0,5fr) minmax(0,7fr);background:#fff;border-radius:20px;box-shadow:0 1px 2px rgba(22,33,46,.04),0 12px 32px rgba(22,33,46,.06);overflow:hidden;font-variant-numeric:tabular-nums;min-width:0} .calm-hk .hk-main{padding:20px;display:grid;gap:6px;align-content:start;border-inline-end:1px solid #E9ECF1;min-width:0} .calm-hk .hk-l{font-size:13px;color:#4A5261;display:flex;align-items:center;gap:8px}.calm-hk .hk-l i{width:8px;height:8px;border-radius:50%;background:var(--hk);flex:none} .calm-hk .hk-n{display:flex;align-items:baseline;gap:8px;min-width:0}.calm-hk .hk-n b{font-size:clamp(28px,3vw,40px);line-height:1.15;color:#16212E;font-weight:700;white-space:nowrap}.calm-hk .hk-n em{font-style:normal;font-size:14px;color:#8A919C} .calm-hk .hk-main.zero .hk-n b{color:#8A919C} .calm-hk .hk-chip{justify-self:start;display:inline-flex;gap:6px;align-items:center;min-height:26px;padding:2px 10px;border-radius:999px;font-size:12px;font-weight:700;background:#F6F7F9;color:#4A5261} .calm-hk .hk-chip.ok{background:#E0F5F7;color:#00737B}.calm-hk .hk-chip.warn{background:#FEF1EB;color:#B8410F}.calm-hk .hk-chip.bad{background:#FBEDEA;color:#D0402A} .calm-hk .hk-bar{display:flex;height:10px;border-radius:999px;overflow:hidden;background:#F1F3F6;margin-top:6px}.calm-hk .hk-bar span{display:block;height:100%} .calm-hk .hk-key{display:flex;flex-wrap:wrap;gap:4px 12px;font-size:12px;color:#4A5261}.calm-hk .hk-key span{display:inline-flex;align-items:center;gap:6px}.calm-hk .hk-key i{width:8px;height:8px;border-radius:2px;flex:none} .calm-hk .hk-foot{font-size:12px;color:#8A919C;line-height:1.6} .calm-hk .hk-side{display:grid;grid-template-columns:repeat(2,minmax(0,1fr))} .calm-hk .hk-s{padding:16px 20px;display:grid;gap:2px;align-content:center;justify-items:center;text-align:center;border-bottom:1px solid #F1F3F6;min-width:0} .calm-hk .hk-s:nth-child(odd){border-inline-end:1px solid #F1F3F6}.calm-hk .hk-s:nth-last-child(-n+2){border-bottom:0} .calm-hk .hk-sl{font-size:12px;color:#8A919C}.calm-hk .hk-s b{font-size:20px;color:#16212E;line-height:1.3;white-space:nowrap}.calm-hk .hk-s b em{font-style:normal;font-size:12px;color:#8A919C;font-weight:400;margin-inline-start:4px} .calm-hk .hk-s small{font-size:12px;color:#4A5261;line-height:1.6} .calm-hk .hk-s.pos b{color:var(--c-positive,#00B0BD)}.calm-hk .hk-s.neg b{color:#D0402A}.calm-hk .hk-s.warn b{color:#B8410F}.calm-hk .hk-s.zero b{color:#8A919C} @media (max-width:760px){.calm-hk{grid-template-columns:minmax(0,1fr)}.calm-hk .hk-main{border-inline-end:0;border-bottom:1px solid #E9ECF1;padding:16px}.calm-hk .hk-n b{font-size:32px}.calm-hk .hk-s{padding:12px}.calm-hk .hk-s b{font-size:17px}} .calm-hk .hk-side .hk-s{grid-column:auto} .calm-hk .hk-side .hk-s{grid-column:auto} .rcmd .calm-hk{box-shadow:none;border:1px solid #E9ECF1} .rcmd .hk-foot .rcmd-c{display:inline-block;margin:2px 0}'+'.rcmd{border:1px solid #E4E9F2;border-radius:14px;background:#fff;padding:10px 12px;margin:0;display:grid;gap:8px;min-width:0}'+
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
/* «رقم رئيسي + أرقام مساعدة» (owner 2026-12-13 «ابني الخمسة», mock-ups docs/ui-references/mockups/20261213-kpi-hero @d605099): one hero number
   (the answer) + 4 supporting numbers that explain it (count behind it, split, rate). Swnw Calm; the supporting cells are centred (owner). */
function hk(o){var tot=(o.bar||[]).reduce(function(s,p){return s+Math.max(0,Number(p[1])||0);},0);
 var bar=tot>0?'<div class="hk-bar" role="img" aria-label="'+o.bar.map(function(p){return p[0]+' '+p[1];}).join('، ')+'">'+o.bar.map(function(p){var v=Math.max(0,Number(p[1])||0);return v?'<span style="width:'+(v*100/tot).toFixed(2)+'%;background:'+p[2]+'"></span>':'';}).join('')+'</div><div class="hk-key">'+o.bar.map(function(p){return '<span><i style="background:'+p[2]+'"></i>'+p[0]+' <bdi dir="ltr">'+Number(p[1]||0).toLocaleString('en-US')+'</bdi></span>';}).join('')+'</div>':'';
 return '<div class="calm-hk'+(o.cls?' '+o.cls:'')+'"'+(o.attr||'')+' style="--hk:'+(o.c||'#0F369D')+'"><div class="hk-main'+(o.mainCls?' '+o.mainCls:'')+(o.zero?' zero':'')+'"><span class="hk-l"><i></i>'+o.label+'</span><div class="hk-n"><b dir="ltr">'+o.n+'</b>'+(o.u?' <em>'+o.u+'</em>':'')+'</div>'+
  (o.chip?'<small class="hk-chip '+(o.chipc||'')+'">'+o.chip+'</small>':'')+bar+(o.foot?'<span class="hk-foot">'+o.foot+'</span>':'')+'</div><div class="hk-side">'+
  (o.side||[]).map(function(s){return '<div class="hk-s'+(s.cls?' '+s.cls:'')+(s.c?' '+s.c:'')+(s.zero?' zero':'')+'"'+(s.attr||'')+'><span class="hk-sl">'+s.l+'</span><b dir="ltr">'+s.n+(s.u?' <em>'+s.u+'</em>':'')+'</b><small>'+(s.s||'')+'</small></div>';}).join('')+'</div></div>';}
function strip(h){return String(h).replace(/\s*ج\.م\s*$/,'');}
/* owner 2026-12-13 «ابني الخمسة»: one hero number (pending temporary cash) + 4 supporting numbers. The bar covers ONLY the open cases past
   day 7 (age.d7 includes age.d12 — clinic_rcm_day_summary): «عدّت 7–11 يوم» = d7 − d12, «عدّت 12–15 يوم» = d12. Counts only when amounts=false. */
function html(d){var a=!!d.amounts,age=d.age||{},period=d.from===d.to?'يوم '+day(d.from):'من '+day(d.from)+' لـ '+day(d.to),P=d.pending||{},C=d.converted||{},R=d.refunds||{},L=d.late||{};
 var d7=n(age.d7),d12=n(age.d12),amt=function(o){return a&&o.total!=null;};
 var side=function(l,o,sub,c){return amt(o)?{l:l,n:strip(money(o.total)),u:'ج.م',s:cnt(o.count)+' حالة · '+sub,c:n(o.total)?c:'',zero:!n(o.total)}:{l:l,n:cnt(o.count),u:'حالة',s:sub,c:n(o.count)?c:'',zero:!n(o.count)};};
 return '<div class="rcmd-h"><b>موافقات التأمين — دفع مؤقت لحد الموافقة</b><small>'+period+(d.whole?' · كل الفرع':' · ورديتك')+'</small></div>'+
  hk({cls:'rcmd-hk',c:'#F15A22',label:'مدفوعات مؤقتة لحد الموافقة (مستنية)',n:amt(P)?strip(money(P.total)):cnt(P.count),u:amt(P)?'ج.م':'حالة',zero:!n(P.count),
   chip:(amt(P)?cnt(P.count)+' حالة ':'')+'لحد دلوقتي',chipc:n(P.count)?'warn':'',
   bar:d7?[['عدّت 7–11 يوم',Math.max(0,d7-d12),'#F15A22'],['عدّت 12–15 يوم',d12,'#D0402A']]:null,
   foot:(d7?'الشريط = الحالات المفتوحة اللي عدّت 7 أيام من تنفيذ الخدمة · ':'')+'<span class="rcmd-c'+(d7?' o':'')+'" data-rcmd-d7>🔔 عدّت 7 أيام من تنفيذ الخدمة: '+cnt(d7)+'</span> <span class="rcmd-c'+(d12?' r':'')+'" data-rcmd-d12>🔔 عدّت 12 يوم (المهلة 15): '+cnt(d12)+'</span>',
   side:[side('أرصدة اتحوّلت لتأمين',C,'نصيب الجهة','pos'),side('ردود فرق موافقة (تحويل بنكي)',R,'من البنك مش الدرج',''),
    {l:'عدّت 7 أيام — 🔔 المحاسب',n:cnt(d7),u:'حالة',s:'منهم '+cnt(d12)+' عدّوا 12 يوم — 🔔 المدير المالي',c:d7?'warn':'',zero:!d7},
    {l:'موافقات متأخرة — مرفوضة',n:cnt(L.count),u:'حالة',s:'الإجمالي المفتوح '+cnt(L.open_total),c:n(L.count)?'neg':'',zero:!n(L.count)}]});}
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
