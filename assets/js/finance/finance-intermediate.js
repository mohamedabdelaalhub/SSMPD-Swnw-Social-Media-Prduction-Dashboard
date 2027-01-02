/* «الخزينة الوسيطة» — خزينة مريم — accounting tab 'intermediate' (owner 2026-12-06 «محمود والمدير العام وأنا بس، ونفّذ خزينة مريم»;
   mockup docs/ui-references/mockups/mariam-intermediate-treasury.html @f08ac3a5; server public.clinic_finance_intermediate, mig 20261206620000).
   Layer on SSMPDFinanceControls (like finance-drawer-float.js): the tab returns a container and fills it.
   - The cashier (Mariam, accountant login) on her open shift: tiles (cash now / received this week / paid / deposited), «كهربا» and
     «سداد منصة» requests from her shift (existing request paths, shift_id = hers), «صرف لطبيب» (opens «الأطباء والأتعاب»),
     «ورّد للبنك» (the existing deposit window, انستاباي أو إيداع نقدي), «سلّم للرئيسية» (the existing handover window), weekly report CSV.
   - The approvers (financial manager / general manager / owner) see the same page; approving stays in «للمراجعة النهاردة».
   - The owner: alert amount, WhatsApp numbers, approved Meta template, reviewers. Reminders show the WhatsApp status the agent acked
     («اتبعت» only when the outbox row is 'sent'). Every window has ✕ (rule 10); the page has ← رجوع. */
(function(w,d){'use strict';var prior=w.SSMPDFinanceControls;if(!prior||w.SSMPDFinanceIntermediate)return;
var PLAT=[['vezeeta','فيزيتا'],['clinidu','كلينيدو'],['akshef','اكشف'],['kafaret','كفارة وسلامتك']];
var KIND={doctor:'أطباء',electricity:'كهربا',platform:'منصات',supplier:'موردين',general_expense:'مصروف',expense:'نثريات',refund:'استرداد'};
var CAT=[['electricity','الكهرباء'],['water','المياه'],['gas','الغاز'],['waste','النفايات'],['rent','الإيجار'],['other','مصاريف عمومية أخرى (نت، تليفونات، …)']];
var ST={pending:['مستني اعتماد','warn'],approved:['اتعتمد','ok'],rejected:['اترفض','bad'],accepted:['استلمت','ok'],cancelled:['اتلغى','bad'],confirmed:['اتأكد','ok'],not_received:['ما وصلش','bad']};
var WA={sent:['اتبعت على الواتساب','ok'],queued:['في الطابور — لسه ما اتبعتش','warn'],leased:['الوكيل بيبعته دلوقتي','warn'],failed:['ما اتبعتش','bad'],window_closed:['ما اتبعتش — محتاج قالب معتمد','bad'],unknown:['حالة الواتساب مش معروفة','warn']};
var state={data:null,cache:null};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function dt(iso){try{return new Date(iso).toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',weekday:'short',day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'});}catch(_){return '';}}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function uuid(){return (w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():'10000000-1000-4000-8000-100000000000'.replace(/[018]/g,function(c){return (c^Math.random()*16>>c/4).toString(16);});}
/* P3 refusals (server hints, Finance 6 #1569): over «المتاح للصرف» / requests still waiting */
var HINT={pending_payouts:'اعتمد أو ارفض الطلبات المنتظرة أولًا.',intermediate_available:'المبلغ أكبر من «المتاح للصرف» في خزينتك.'};
function call(fn,args){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc(fn,args)).then(function(r){if(r&&r.error){var hm=HINT[r.error.hint];var er=new Error(hm?hm+(r.error.message&&r.error.message!==hm?' '+r.error.message:''):(r.error.message||'تعذر'));er.hint=r.error.hint;throw er;}return r?r.data:null;});}
function rpc(a,p,token){return call('clinic_finance_intermediate',{p_action:a,p:p||{},p_token:token||null});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');else if(k==='error')w.alert(m);}
function today(){return new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'});}
function st(s){var b=ST[s]||[s,'warn'];return '<span class="int-st is-'+b[1]+'">'+esc(b[0])+'</span>';}
function goTab(id){var b=d.querySelector('[data-fc-tab="'+id+'"]');if(b){b.click();return true;}return false;}
/* Swnw Calm look (owner 2026-12-13 «محتاجة تتظبط بالستايل الجديد»; docs/SWNW-CALM-STYLE.md): same data, buttons and RPCs — white tiles with a halo
   icon and «ج.م», one primary button («سلّم للرئيسية»), every list in its own card with a count, settings in a card. */
var ICON={safe:'<rect x="4" y="4" width="16" height="16" rx="2"/><circle cx="12" cy="12" r="3"/><path d="M12 9v-1M15 12h1"/>',in:'<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',out:'<path d="M12 20V9M7 14l5-5 5 5M5 4h14"/>',bank:'<path d="M3 10l9-5 9 5M5 10v8M9.5 10v8M14.5 10v8M19 10v8M3 20h18"/>'};
function tile(label,val,sub,ic,c){return '<div class="int-tile"><span class="calm-halo'+(c?' '+c:'')+'" aria-hidden="true"><svg viewBox="0 0 24 24">'+ICON[ic]+'</svg></span><small>'+esc(label)+'</small><div class="int-num"><b dir="ltr">'+val+'</b>'+(val==='—'?'':'<i>ج.م</i>')+'</div><span>'+sub+'</span></div>';}
/* «رقم رئيسي + أرقام مساعدة» (owner 2026-12-13 «ابني الخمسة», mock-ups docs/ui-references/mockups/20261213-kpi-hero @d605099): one hero number
   (the answer) + 4 supporting numbers that explain it (count behind it, split, rate). Swnw Calm; the supporting cells are centred (owner). */
function hk(o){var tot=(o.bar||[]).reduce(function(s,p){return s+Math.max(0,Number(p[1])||0);},0);
 var bar=tot>0?'<div class="hk-bar" role="img" aria-label="'+o.bar.map(function(p){return p[0]+' '+p[1];}).join('، ')+'">'+o.bar.map(function(p){var v=Math.max(0,Number(p[1])||0);return v?'<span style="width:'+(v*100/tot).toFixed(2)+'%;background:'+p[2]+'"></span>':'';}).join('')+'</div><div class="hk-key">'+o.bar.map(function(p){return '<span><i style="background:'+p[2]+'"></i>'+p[0]+' <bdi dir="ltr">'+Number(p[1]||0).toLocaleString('en-US')+'</bdi></span>';}).join('')+'</div>':'';
 return '<div class="calm-hk'+(o.cls?' '+o.cls:'')+'"'+(o.attr||'')+' style="--hk:'+(o.c||'#0F369D')+'"><div class="hk-main'+(o.mainCls?' '+o.mainCls:'')+(o.zero?' zero':'')+'"><span class="hk-l"><i></i>'+o.label+'</span><div class="hk-n"><b dir="ltr">'+o.n+'</b>'+(o.u?' <em>'+o.u+'</em>':'')+'</div>'+
  (o.chip?'<small class="hk-chip '+(o.chipc||'')+'">'+o.chip+'</small>':'')+bar+(o.foot?'<span class="hk-foot">'+o.foot+'</span>':'')+'</div><div class="hk-side">'+
  (o.side||[]).map(function(s){return '<div class="hk-s'+(s.cls?' '+s.cls:'')+(s.c?' '+s.c:'')+(s.zero?' zero':'')+'"'+(s.attr||'')+'><span class="hk-sl">'+s.l+'</span><b dir="ltr">'+s.n+(s.u?' <em>'+s.u+'</em>':'')+'</b><small>'+(s.s||'')+'</small></div>';}).join('')+'</div></div>';}
function card(title,n,body,attr){return '<section class="int-card"'+(attr||'')+'><h4>'+esc(title)+(n==null?'':' <span>'+n+'</span>')+'</h4>'+body+'</section>';}
function html(s){var me=s.me||{},wk=s.week||{},sh=s.shift,cashier=!!(me.cashier&&sh&&sh.mine),paid=(+wk.doctors||0)+(+wk.electricity||0)+(+wk.platforms||0)+(+wk.suppliers||0)+(+wk.other_paid||0);
 var h='<div class="int calm" data-int-ready><div class="int-head"><div><h3>'+esc((s.register||{}).name||'الخزينة الوسيطة')+'</h3><small>خزينة وسيطة تحت الرئيسية · أمينتها '+esc((s.register||{}).cashier||'')+'</small></div>'+
  '<div class="int-btns">'+(cashier?'<button type="button" class="calm-btn primary" data-int-main>سلّم للرئيسية</button><button type="button" class="calm-btn outline" data-int-deposit>ورّد للبنك</button>':'')+'<button type="button" class="calm-btn outline" data-int-csv>⬇ التقرير الأسبوعي</button>'+
  '<button type="button" class="calm-btn outline int-back" data-int-back aria-label="رجوع">← رجوع</button></div></div>';
 if(me.cashier&&!sh)h+='<div class="int-note is-warn" data-int-noshift><span>مفيش وردية مفتوحة على خزنتك — الاستلام من زمايلك والصرف محتاجين وردية مفتوحة طول الأسبوع.</span><button type="button" class="calm-btn primary" data-int-open>افتح ورديتك</button></div>';
 var net=(+wk.received||0)-paid-(+wk.deposited||0),sg=function(v){return (v>0?'+':v<0?'−':'')+money(Math.abs(v));};
 var av=!!(sh&&sh.pending_payouts!=null);   // P3 server (#1569): shift.cash = «المتاح للصرف»
 h+=hk({cls:'int-hk',c:'#0F369D',label:av?'المتاح للصرف':'في الخزينة دلوقتي',n:sh?money(sh.cash):'—',u:sh?'ج.م':'',zero:!sh,
   chip:'صافي الأسبوع <bdi dir="ltr">'+sg(net)+'</bdi> ج.م',chipc:net>=0?'ok':'warn',
   bar:[['أطباء',+wk.doctors||0,'#0F369D'],['موردين',+wk.suppliers||0,'#5B3E96'],['منصات',+wk.platforms||0,'#F15A22'],['مصروفات',(+wk.electricity||0)+(+wk.other_paid||0),'#98A2B3']],
   foot:'اتصرف الأسبوع ده '+money(paid)+' ج.م'+(paid?' متوزّعة كده':'')+' · '+(sh?'وردية من '+esc(dt(sh.opened_at)):'مفيش وردية مفتوحة'),
   side:[{l:'استلمت الأسبوع ده',n:money(wk.received),u:'ج.م',s:esc(wk.received_count||0)+' تسليم'+(+wk.waiting_count?' · مستني '+esc(wk.waiting_count):''),c:'pos',zero:!(+wk.received),cls:'int-s'},
    {l:'اتصرف الأسبوع ده',n:money(paid),u:'ج.م',s:'أطباء '+money(wk.doctors)+' · مصروفات '+money(wk.electricity)+' · موردين '+money(wk.suppliers)+' · منصات '+money(wk.platforms),c:'warn',zero:!paid,cls:'int-s'},
    {l:'اتورّد للبنك',n:money(wk.deposited),u:'ج.م',s:(+wk.deposits_pending?'مستني تأكيد '+money(wk.deposits_pending):'التسليم للرئيسية الأربعاء'),zero:!(+wk.deposited),cls:'int-s'},
    {l:'صافي الأسبوع',n:sg(net),u:'ج.م',s:'استلمت − اتصرف − اتورّد',c:net>=0?'pos':'neg',zero:!net,cls:'int-s'}]});
 /* P3 (owner «موافق» 2026-12-18): what makes «المتاح للصرف» — in transit to me (count only: blind receipt), in transit from me, pending requests;
    «في الخزينة الآن» only when the server sends it (reviewers — blind count for the cashier) */
 if(av)h+='<div class="int-avail" data-int-avail>'+(sh.in_drawer!=null?'<div><span>في الخزينة الآن</span><b dir="ltr">'+money(sh.in_drawer)+' ج.م</b></div>':'')+
  '<div data-int-av-in><span>في الطريق إليك</span><b>'+(+sh.incoming_count?esc(sh.incoming_count)+(+sh.incoming_count===1?' تسليم':' تسليمات')+(sh.incoming_amount!=null?' · <bdi dir="ltr">'+money(sh.incoming_amount)+'</bdi> ج.م':''):'لا يوجد')+'</b></div>'+
  '<div data-int-av-out><span>في الطريق منك</span><b dir="ltr">'+money(sh.in_transit_out)+' ج.م</b></div>'+
  '<div data-int-av-pend><span>طلبات صرف معلّقة</span><b dir="ltr">'+money(sh.pending_payouts)+' ج.م</b></div>'+
  '<small>المتاح للصرف = ما في الخزينة − ما في الطريق منك − طلبات الصرف المعلّقة؛ لا يقل عن صفر.</small></div>';
 /* «تسليمات بانتظارك» (owner «موافق» 2026-12-18, build plan P2) — filled by the lazily loaded finance-handover-inbox.js */
 if(me.cashier)h+='<div data-int-inbox></div>';
 if(cashier)h+='<div class="int-pay"><b>صرف من خزنتي</b><div class="int-pay-b"><button type="button" class="calm-btn soft" data-int-doctor>صرف لطبيب</button><button type="button" class="calm-btn soft" data-int-elec>مصروف</button><button type="button" class="calm-btn soft" data-int-supplier>سداد مورد</button><button type="button" class="calm-btn soft" data-int-platform>سداد منصة</button></div>'+
  '<small>أي مصروف بطلب (مصروفات، موردين، معمل، أسنان، ليزر، سوشيال، نسب، أطباء، منصات) يتصرف من خزنتك: الحد هو الكاش اللي في الخزينة بس، وكل صرفة بيعتمدها محمود أو المدير العام أو المالك. فوق '+money(s.alert_amount)+' بيوصلهم تنبيه (من غير منع). من الشاشات التانية اختاري ورديتك كمصدر الكاش.</small></div>';
 else if(me.approver)h+='<p class="int-note">اعتماد صرف وتوريدات الخزينة دي من «للمراجعة النهاردة» — للمدير المالي والمدير العام والمالك بس، ومش لطالب الصرف.</p>';
 var rc=s.receipts||[];h+=card('الاستلامات',rc.length,(rc.length?'<div class="fc-table"><table class="simple int-table" data-int-receipts><thead><tr><th>امتى</th><th>من</th><th>المبلغ</th><th>الحالة</th></tr></thead><tbody>'+rc.map(function(x){return '<tr><td>'+esc(dt(x.created_at))+'</td><td>'+esc(x.from_name||'')+' — '+esc(x.from_register||'')+(x.end_of_shift?' · نهاية الوردية':'')+'</td><td dir="ltr">'+money(x.amount)+'</td><td>'+st(x.status)+'</td></tr>';}).join('')+'</tbody></table></div>':'<p class="fc-empty">لسه مفيش استلامات.</p>'));
 var po=s.payouts||[];h+=card('المصروفات',po.length,(po.length?'<div class="fc-table"><table class="simple int-table" data-int-payouts><thead><tr><th>امتى</th><th>البند</th><th>التفاصيل</th><th>المبلغ</th><th>الاعتماد</th></tr></thead><tbody>'+po.map(function(x){return '<tr><td>'+esc(dt(x.at))+'</td><td>'+esc(KIND[x.kind]||x.kind)+'</td><td>'+esc(x.details||'')+' · '+esc(x.by||'')+'</td><td dir="ltr">'+money(x.amount)+(x.over_alert?' <span class="int-st is-warn">فوق حد التنبيه</span>':'')+'</td><td>'+st(x.status)+(x.reviewed_by?' <small>'+esc(x.reviewed_by)+'</small>':'')+'</td></tr>';}).join('')+'</tbody></table></div>':'<p class="fc-empty">لسه مفيش مصروفات.</p>'));
 var dp=s.deposits||[];h+=card('التوريد للبنك',dp.length,(dp.length?'<div class="fc-table"><table class="simple int-table" data-int-deposits><thead><tr><th>امتى</th><th>الطريقة</th><th>الحساب / الرقم</th><th>المبلغ</th><th>الحالة</th></tr></thead><tbody>'+dp.map(function(x){return '<tr><td>'+esc(dt(x.at))+'</td><td>'+(x.method==='bank_cash'?'إيداع نقدي في البنك':'انستاباي')+'</td><td>'+esc(x.account||'')+' · '+esc(x.reference||'')+'</td><td dir="ltr">'+money(x.amount)+'</td><td>'+st(x.status)+'</td></tr>';}).join('')+'</tbody></table></div>':'<p class="fc-empty">لسه مفيش توريدات.</p>'));
 var rm=s.reminders||[];h+=card('التذكيرات (التلات والأربعاء)',rm.length,(rm.length?'<ul class="int-rem" data-int-reminders>'+rm.map(function(x){var lab=x.kind==='alert'?'تنبيه مبلغ كبير':x.kind==='float_tuesday'?'ملخص العهدة — التلات':'مراجعة الأربعاء';
   return '<li><b>'+esc(lab)+' · '+esc(x.for_date)+'</b><span>'+esc(x.message)+'</span><span class="int-who">'+(x.recipients||[]).map(function(r){var wa=r.wa_status?(WA[r.wa_status]||[r.wa_status,'warn']):null;
     return '<em>'+esc(r.name||'')+': على الداشبورد'+(wa?' · <span class="int-st is-'+wa[1]+'">'+esc(wa[0])+'</span>'+(r.wa_status!=='sent'&&r.wa_error?' <small>'+esc(r.wa_error)+'</small>':''):'')+'</em>';}).join('')+'</span></li>';}).join('')+'</ul>':'<p class="fc-empty">أول تذكير يوصل التلات الجاي الساعة 9 الصبح.</p>'));
 if(s.settings)h+=settingsHtml(s);
 return h+'</div>';}
function settingsHtml(s){var g=s.settings;
 return '<form class="int-set int-card" data-int-settings><b>إعدادات الخزينة الوسيطة (المالك)</b>'+
  '<label>تنبيه لو الصرفة فوق (ج)<input type="number" name="alert_amount" min="1" step="1" value="'+esc(g.alert_amount)+'"></label>'+
  '<label>قالب واتساب معتمد (لما الرسالة العادية متتبعتش بعد 24 ساعة)<select name="wa_template"><option value="">من غير قالب</option>'+(g.templates||[]).map(function(t){return '<option value="'+esc(t.name)+'|'+esc(t.language)+'"'+(t.name===g.wa_template?' selected':'')+'>'+esc(t.name)+' ('+esc(t.language)+')</option>';}).join('')+'</select></label>'+
  '<div class="int-people">'+(g.people||[]).map(function(p){return '<label class="int-person"><span>'+esc(p.name)+(p.cashier?' · أمينة الخزينة':'')+'</span><input name="wa_'+esc(p.id)+'" inputmode="tel" placeholder="2010xxxxxxxx" value="'+esc(p.wa_id||'')+'" data-int-wa="'+esc(p.id)+'">'+
    (p.cashier?'':'<span class="int-chk"><input type="checkbox" data-int-rev="'+esc(p.id)+'"'+(p.reviewer?' checked':'')+'> يوصله تذكير التلات والأربعاء</span>')+'</label>';}).join('')+'</div>'+
  '<small>الرسالة على الواتساب بتتبعت من رقم المركز عن طريق الوكيل، وبتظهر «اتبعت» بس لما الوكيل يأكد. ولو الشخص ما بعتش للمركز في آخر 24 ساعة، ميتا بتطلب قالب معتمد.</small>'+
  '<button type="submit" class="calm-btn outline">حفظ الإعدادات</button></form>';}
function modal(title,body,save,label){var root=d.createElement('div');root.className='modal-backdrop int-modal calm';root.innerHTML='<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3>'+esc(title)+'</h3><button type="button" class="modal-close" data-int-close aria-label="قفل">✕</button></header><form class="int-form">'+body+'<p class="int-err" role="alert"></p><footer><button type="submit" class="calm-btn primary">'+esc(label||'ابعت للاعتماد')+'</button><button type="button" class="calm-btn outline" data-int-close>رجوع</button></footer></form></section>';
 d.body.appendChild(root);var close=function(){root.remove();d.removeEventListener('keydown',onKey);};function onKey(e){if(e.key==='Escape')close();}d.addEventListener('keydown',onKey);
 root.querySelectorAll('[data-int-close]').forEach(function(b){b.onclick=close;});
 var key=uuid(),f=root.querySelector('form');f.onsubmit=function(e){e.preventDefault();var v={};new FormData(f).forEach(function(val,k){v[k]=val;});var btn=f.querySelector('[type=submit]');btn.disabled=true;
   Promise.resolve().then(function(){return save(v,key);}).then(function(){close();},function(er){btn.disabled=false;f.querySelector('.int-err').textContent=er.message||'تعذر';});};return root;}
/* owner 2027-01-01: «عن شهر» and «يتخصم من إيراد شهر» (finance-charge-month.js) */
function elecModal(box,s){var months=null,root=modal('مصروف — من خزنتي','<p>'+(s.shift.pending_payouts!=null?'المتاح للصرف من خزينتك':'من الكاش اللي في خزنتك')+' (<b dir="ltr">'+money(s.shift.cash)+'</b>). الصرف بيحصل لما محمود أو المدير العام أو المالك يعتمد.</p>'+
  '<label>المبلغ<input name="amount" type="number" min="0.01" step="0.01" max="'+esc(s.shift.cash)+'" required inputmode="decimal"></label>'+
  '<label>البند<select name="category" required>'+CAT.map(function(c){return '<option value="'+c[0]+'">'+esc(c[1])+'</option>';}).join('')+'</select></label>'+
  '<label>البيان<input name="reason" required minlength="3" maxlength="300" placeholder="مثلاً: شحن كارت الكهربا / فاتورة النت"></label>'+
  '<div data-chm-slot></div><label>رقم الإيصال / الكارت<input name="evidence" required minlength="2" maxlength="200"></label>',
  function(v,key){var amt=+v.amount;if(!(amt>0))throw new Error('اكتب المبلغ');if(amt>+s.shift.cash)throw new Error('المبلغ أكبر من الكاش اللي في الخزينة');
   if(!w.SSMPDChargeMonth)throw new Error('اختيار الشهر ما اتحمّلش. حدّث الصفحة وجرّب تاني.');
   return call('clinic_finance_request',{p_payload:Object.assign({kind:'general_expense',category:v.category||'electricity',method:'cash',shift_id:s.shift.id,amount:amt,reason:(v.reason||'').trim(),evidence:(v.evidence||'').trim()},w.SSMPDChargeMonth.payload(months)),p_token:key}).then(function(){toast('اتبعت طلب المصروف للاعتماد');load(box);});});
 var slot=root.querySelector('[data-chm-slot]'),inp=root.querySelector('[name=amount]');
 (w.SSMPDChargeMonth?Promise.resolve():w.SSMPDLazy?w.SSMPDLazy.script(['assets/js/finance/finance-charge-month.js?v=h-b20d88fabca2']):Promise.reject(new Error('حدّث الصفحة وجرّب تاني'))).then(function(){months=w.SSMPDChargeMonth.mount(slot,{multi:true,paid:'الفلوس بتخرج من خزنتك يوم الموافقة زي ما هي.',amount:function(){return inp.value;}});inp.addEventListener('input',months.refresh);},function(e){slot.textContent=e.message;});return root;}
function platformModal(box,s){var m=today().slice(0,7)+'-01';return modal('سداد منصة — من خزنتي','<p>بعد اعتماد «مراجعة الفترة» بس — المبلغ مايعدّيش المستحق المعتمد للمنصة. الصرف بيحصل لما شخص تاني يعتمد.</p>'+
  '<label>المنصة<select name="party" required>'+PLAT.map(function(p){return '<option value="'+p[0]+'">'+esc(p[1])+'</option>';}).join('')+'</select></label>'+
  '<label>الشهر<input name="month" type="month" required value="'+esc(m.slice(0,7))+'"></label>'+
  '<label>المبلغ<input name="amount" type="number" min="0.01" step="0.01" max="'+esc(s.shift.cash)+'" required inputmode="decimal"></label>'+
  '<label>المرجع (رقم الفاتورة / الإيصال)<input name="reference" required minlength="2" maxlength="120"></label><label>ملاحظة<input name="note" maxlength="300"></label>',
  function(v,key){var amt=+v.amount;if(!(amt>0))throw new Error('اكتب المبلغ');if(amt>+s.shift.cash)throw new Error('المبلغ أكبر من الكاش اللي في الخزينة');
   return call('clinic_finance_month_end',{p_action:'settle_request',p:{party:v.party,month:(v.month||m.slice(0,7))+'-01',amount:amt,method:'cash',shift_id:s.shift.id,reference:(v.reference||'').trim(),note:v.note||'',token:key}}).then(function(){toast('اتبعت طلب سداد المنصة للاعتماد');load(box);});});}
function csv(r){var rows=[['التاريخ','النوع','البيان','وارد','منصرف','مين']].concat((r.rows||[]).map(function(x){return [dt(x.at),x.source,x.description||'',+x['in']||0,+x.out||0,x.by||''];}));
 var text='﻿'+rows.map(function(x){return x.map(function(c){c=String(c==null?'':c);return /[",\n]/.test(c)?'"'+c.replace(/"/g,'""')+'"':c;}).join(',');}).join('\n');
 var a=d.createElement('a');a.href=URL.createObjectURL(new Blob([text],{type:'text/csv;charset=utf-8'}));a.download='الخزينة-الوسيطة_'+r.from+'_'+r.to+'.csv';d.body.appendChild(a);a.click();a.remove();return text;}
function wire(box,s){var q=function(sel){return box.querySelector(sel);},on=function(sel,fn){var el=q(sel);if(el)el.onclick=function(){fn(el);};};
 on('[data-int-back]',function(){if (w.SSMPDBackNav) w.SSMPDBackNav.back(); else w.history.back();});
 on('[data-int-open]',function(){if(!goTab('shifts'))toast('افتح «الخزائن والورديات» وافتح وردية على خزنتك','warning');});
 on('[data-int-csv]',function(el){el.disabled=true;rpc('report',{}).then(function(r){csv(r);el.disabled=false;},function(e){el.disabled=false;toast(e.message||'تعذر','error');});});
 on('[data-int-deposit]',function(){if(w.SSMPDInstapay&&w.SSMPDInstapay.cashier)w.SSMPDInstapay.cashier({onDone:function(){load(box);},onClose:function(){load(box);}});else toast('شاشة التوريد مش محمّلة — حدّث الصفحة','error');});
 on('[data-int-main]',function(){if(w.SSMPDPeerHandover&&w.SSMPDPeerHandover.openSend)w.SSMPDPeerHandover.openSend(s.shift&&s.shift.pending_payouts!=null?{only:'main'}:undefined);else toast('شاشة التسليم مش محمّلة — حدّث الصفحة','error');});
 on('[data-int-elec]',function(){elecModal(box,s);});
 var ib=q('[data-int-inbox]');if(ib&&w.SSMPDLazy){w.SSMPDLazy.css('assets/css/handover-inbox.css?v=h-76ea0e94e269');w.SSMPDLazy.script(['assets/js/finance/finance-handover-inbox.js?v=h-1bb1b0fe1a4a']).then(function(){if(w.SSMPDHandoverInbox)w.SSMPDHandoverInbox.mount(ib,function(){load(box);});},function(e){ib.innerHTML='<p class="fc-empty">'+esc(e.message)+'</p>';});}
 on('[data-int-platform]',function(){platformModal(box,s);});
 on('[data-int-supplier]',function(){if(goTab('suppliers'))toast('اعمل السداد من هنا (نقدي) واختار ورديتك «'+((s.register||{}).name||'')+'» كمصدر الكاش');else toast('افتح «الموردون والمرتجعات»','warning');});
 on('[data-int-doctor]',function(){if(goTab('doctors'))toast('اعمل الصرف من هنا واختار ورديتك «'+((s.register||{}).name||'')+'» كمصدر الكاش');else toast('افتح «الأطباء والأتعاب»','warning');});
 var sf=q('[data-int-settings]');if(sf)sf.onsubmit=function(e){e.preventDefault();var t=(sf.elements.wa_template.value||'').split('|');
   var contacts=[].map.call(sf.querySelectorAll('[data-int-wa]'),function(i){return {admin_id:i.getAttribute('data-int-wa'),wa_id:i.value.trim()};});
   var rev=[].filter.call(sf.querySelectorAll('[data-int-rev]'),function(c){return c.checked;}).map(function(c){return c.getAttribute('data-int-rev');});
   var btn=sf.querySelector('[type=submit]');btn.disabled=true;
   rpc('settings',{alert_amount:sf.elements.alert_amount.value,wa_template:t[0]||'',wa_template_language:t[1]||'',contacts:contacts,reviewer_ids:rev}).then(function(){toast('اتحفظ');load(box);},function(er){btn.disabled=false;toast(er.message||'تعذر','error');});};}
function load(box){return rpc('status',{}).then(function(s){state.data=s;state.cache=s;box.innerHTML=html(s);wire(box,s);return s;},function(e){box.innerHTML='<p class="fc-empty">'+esc(e.message||'تعذر التحميل')+'</p>';});}
// for «طلب سداد» in «حسابات آخر الشهر»: the caller's own open intermediate shift (or null)
function myShift(){return (state.cache?Promise.resolve(state.cache):rpc('status',{}).then(function(s){state.cache=s;return s;})).then(function(s){return s&&s.shift&&s.shift.mine?{id:s.shift.id,name:(s.register||{}).name,cash:s.shift.cash}:null;},function(){return null;});}
function fill(){d.querySelectorAll('[data-intermediate]:not([data-ready])').forEach(function(b){b.setAttribute('data-ready','');load(b);});}
function panel(tab,dd,h){if(tab!=='intermediate')return prior.panel(tab,dd,h);setTimeout(fill,0);return '<div data-intermediate><p class="fc-empty">جاري التحميل…</p></div>';}
w.SSMPDFinanceControls=Object.assign({},prior,{panel:panel});
w.SSMPDFinanceIntermediate={load:load,html:html,csv:csv,myShift:myShift,reset:function(){state.cache=null;}};
})(window,document);
