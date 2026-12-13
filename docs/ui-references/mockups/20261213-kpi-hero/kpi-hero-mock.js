/* Mock only (screenshots for the owner): replaces a screen's tile row with «one hero number + supporting numbers» in Swnw Calm. */
(function(){
var css='.hk{display:grid;grid-template-columns:minmax(0,5fr) minmax(0,7fr);gap:0;background:#fff;border-radius:20px;box-shadow:0 1px 2px rgba(22,33,46,.04),0 12px 32px rgba(22,33,46,.06);overflow:hidden;font-variant-numeric:tabular-nums}'+
'.hk-main{padding:20px;display:grid;gap:6px;align-content:start;border-inline-end:1px solid #E9ECF1}'+
'.hk-l{font-size:13px;color:#4A5261;display:flex;align-items:center;gap:8px}.hk-l i{width:8px;height:8px;border-radius:50%;background:var(--hk,#0F369D)}'+
'.hk-n{display:flex;align-items:baseline;gap:8px}.hk-n b{font-size:40px;line-height:1.15;color:#16212E;font-weight:700}.hk-n em{font-style:normal;font-size:14px;color:#8A919C}'+
'.hk-chip{justify-self:start;display:inline-flex;gap:6px;align-items:center;height:26px;padding:0 10px;border-radius:999px;font-size:12px;font-weight:700;background:#F6F7F9;color:#4A5261}'+
'.hk-chip.ok{background:#E0F5F7;color:#00737B}.hk-chip.warn{background:#FEF1EB;color:#B8410F}.hk-chip.bad{background:#FBEDEA;color:#D0402A}'+
'.hk-bar{display:flex;height:10px;border-radius:999px;overflow:hidden;background:#F1F3F6;margin-top:6px}.hk-bar span{display:block;height:100%}'+
'.hk-key{display:flex;flex-wrap:wrap;gap:4px 12px;font-size:12px;color:#4A5261}.hk-key span{display:inline-flex;align-items:center;gap:6px}.hk-key i{width:8px;height:8px;border-radius:2px}'+
'.hk-foot{font-size:12px;color:#8A919C;line-height:1.6}'+
'.hk-side{display:grid;grid-template-columns:repeat(2,minmax(0,1fr))}'+
'.hk-s{padding:16px 20px;display:grid;gap:2px;align-content:center;justify-items:center;text-align:center;border-bottom:1px solid #F1F3F6}.hk-s:nth-child(odd){border-inline-end:1px solid #F1F3F6}.hk-s:nth-last-child(-n+2){border-bottom:0}'+
'.hk-s b{justify-content:center}.hk-s small{font-size:12px;color:#8A919C}.hk-s b{font-size:20px;color:#16212E;line-height:1.3}.hk-s b em{font-style:normal;font-size:12px;color:#8A919C;font-weight:400;margin-inline-start:4px}.hk-s span{font-size:12px;color:#4A5261;line-height:1.6}'+
'.hk-s.pos b{color:var(--c-positive,#00B0BD)}.hk-s.neg b{color:#D0402A}.hk-s.warn b{color:#B8410F}.hk-s.zero b{color:#8A919C}'+
'.hk-tag{position:absolute;top:-10px;inset-inline-start:16px;background:#16212E;color:#fff;font-size:11px;font-weight:700;border-radius:999px;padding:2px 10px;z-index:3}.hk-wrap{position:relative}'+
'.hk-day{display:grid;gap:8px}.hk-day-h{display:flex;flex-wrap:wrap;justify-content:space-between;gap:4px 10px;align-items:center}.hk-day-h b{font-size:14px;color:#0F369D}.hk-day-h small{font-size:12px;color:#8A919C}'+'@media (max-width:760px){.hk{grid-template-columns:1fr}.hk-main{border-inline-end:0;border-bottom:1px solid #E9ECF1;padding:16px}.hk-n b{font-size:32px}.hk-s{padding:12px 16px}.hk-s b{font-size:17px}}';
var st=document.createElement('style');st.textContent=css;document.head.appendChild(st);
function bar(parts){return '<div class="hk-bar">'+parts.map(function(p){return '<span style="width:'+p[1]+'%;background:'+p[2]+'"></span>';}).join('')+'</div><div class="hk-key">'+parts.map(function(p){return '<span><i style="background:'+p[2]+'"></i>'+p[0]+'</span>';}).join('')+'</div>';}
function hero(o){return '<div class="hk-wrap" data-hk><span class="hk-tag">تصوّر — رقم رئيسي + أرقام مساعدة</span><div class="hk" style="--hk:'+(o.c||'#0F369D')+'"><div class="hk-main"><span class="hk-l"><i></i>'+o.label+'</span><div class="hk-n"><b dir="ltr">'+o.n+'</b><em>'+(o.u||'ج.م')+'</em></div>'+(o.chip?'<span class="hk-chip '+(o.chipc||'')+'">'+o.chip+'</span>':'')+(o.bar?bar(o.bar):'')+(o.foot?'<span class="hk-foot">'+o.foot+'</span>':'')+'</div><div class="hk-side">'+
 o.side.map(function(s){return '<div class="hk-s '+(s.c||'')+'"><small>'+s.l+'</small><b dir="ltr">'+s.n+(s.u===''?'':'<em>'+(s.u||'ج.م')+'</em>')+'</b><span>'+s.s+'</span></div>';}).join('')+'</div></div></div>';}
var M={
 'doctor-accounts':['.dbal-sum',hero({label:'مستحق للأطباء (بعد التسويات)',n:'110,240.50',c:'var(--c-positive,#00B0BD)',chip:'الصافي بعد المديونيات 105,020.50 ج.م',chipc:'ok',
   bar:[['ليهم مستحق 15',56,'var(--c-positive,#00B0BD)'],['عليهم مديونية 4',14,'#D0402A'],['صفر 9',30,'#D0D5DD']],foot:'28 دكتور في الفترة',
   side:[{l:'عدد اللي ليهم مستحق',n:'15',u:'',s:'أكبر مستحق: 22,100 ج.م',c:'pos'},{l:'مديونية على أطباء',n:'-5,220',s:'4 أطباء — بتتخصم من أتعابهم الجاية',c:'neg'},{l:'متوسط المستحق للدكتور',n:'7,349',s:'المستحق ÷ 15'},{l:'رصيدهم صفر',n:'9',u:'',s:'تحت فلتر «صفر»',c:'zero'}]})],
 'drawer-float':['.dfl-tiles',hero({label:'كاش في العهدة دلوقتي',n:'3,120',c:'var(--c-positive,#00B0BD)',chip:'62% من العهدة الثابتة',chipc:'ok',
   bar:[['في الدرج 3,120',62,'var(--c-positive,#00B0BD)'],['مستني تعويض 1,880',38,'#F15A22']],foot:'مع دعاء إبراهيم · العهدة الثابتة 5,000 ج.م',
   side:[{l:'العهدة الثابتة',n:'5,000',s:'حد الصرف من غير إذن 500 ج.م'},{l:'مستني تعويض',n:'1,880',s:'1 إيصال مستني مراجعة',c:'warn'},{l:'آخر تسليم',n:'3,120',s:'مطابق · 12 ديسمبر'},{l:'اتصرف من العهدة في الفترة',n:'1,880',s:'4 إيصالات (1 مرفوض)'}]})],
 'intermediate':['.int-tiles',hero({label:'في الخزينة دلوقتي',n:'18,450.50',chip:'صافي الأسبوع +5,250 ج.م',chipc:'ok',
   bar:[['أطباء 12,600',57,'#0F369D'],['موردين 4,800',22,'#5B3E96'],['منصات 3,200',14,'#F15A22'],['مصروفات 1,450',7,'#98A2B3']],foot:'اتصرف الأسبوع ده 22,050 ج.م متوزّعة كده · وردية من الجمعة 4 ديسمبر',
   side:[{l:'استلمت الأسبوع ده',n:'42,300',s:'6 تسليم · مستني 1',c:'pos'},{l:'اتصرف الأسبوع ده',n:'22,050',s:'4 بنود — التفصيل في الشريط',c:'warn'},{l:'اتورّد للبنك',n:'15,000',s:'مستني تأكيد 2,500 ج.م'},{l:'صافي الأسبوع',n:'+5,250',s:'استلمت − اتصرف − اتورّد',c:'pos'}]})],
 'shifts':['.rcmd','<div class="hk-day"><div class="hk-day-h"><b>موافقات التأمين — دفع مؤقت لحد الموافقة</b><small>يوم 13/12 · كل الفرع</small></div>'+hero({label:'مدفوعات مؤقتة مستنية الموافقة',n:'21,000',c:'#F15A22',chip:'14 حالة لحد دلوقتي',chipc:'warn',
   bar:[['عدّت 7–11 يوم 2',50,'#F15A22'],['عدّت 12–15 يوم 2',50,'#D0402A']],foot:'الشريط = الحالات المفتوحة اللي عدّت 7 أيام من تنفيذ الخدمة (4) · 🔔 المحاسب من يوم 7 · المدير المالي من يوم 12 — المهلة 15 يوم',
   side:[{l:'أرصدة اتحوّلت لتأمين',n:'6,000',s:'5 حالات · نصيب الجهة',c:'pos'},{l:'ردود فرق موافقة',n:'1,650',s:'2 حالة · تحويل بنكي (مش من الدرج)'},{l:'عدّت 7 أيام — 🔔 المحاسب',n:'4',u:'',s:'منهم 2 عدّوا 12 يوم — 🔔 المدير المالي',c:'warn'},{l:'موافقات متأخرة — مرفوضة',n:'1',u:'',s:'الإجمالي المفتوح 2,200 ج.م',c:'neg'}]})+'</div>'],
 'approval-cases':['.fac-tiles',hero({label:'كاش مؤقت مستني الموافقة',n:'21,000',c:'#F15A22',chip:'14 حالة · أقدمها من 12 يوم',chipc:'warn',
   bar:[['مستني الموافقة 9',64,'#F15A22'],['مستنية تأكيد 3',21,'#98A2B3'],['عايزة تحويل 2',15,'#0F369D']],foot:'من يوم تنفيذ الخدمة: 0–7 يوم 6 · 8–12 يوم 5 · 13–15 يوم 3',
   side:[{l:'مستنية تأكيد',n:'3',u:'',s:'المحاسب يأكّد'},{l:'مستنية اعتماد المدير المالي',n:'2',u:'',s:'إجمالي الفرق 8,400 ج.م'},{l:'اعتمد وعايزة تحويل بنكي',n:'2',u:'',s:'1,650 ج.م للمرضى'},{l:'موافقات متأخرة',n:'1',u:'',s:'عدّى 15 يوم — مرفوضة',c:'neg'}]})]
};
window.__heroMock=function(sec){var m=M[sec];if(!m)return 'no-mock';var el=document.querySelector(m[0]);if(!el)return 'no-target '+m[0];var box=document.createElement('div');box.innerHTML=m[1];el.replaceWith(box.firstChild);return 'ok';};
})();
