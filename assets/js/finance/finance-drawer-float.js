/* «عهدة درج الاستقبال» — accounting tab 'drawer-float' (owner 2026-12-06; server public.clinic_finance_drawer_float, mig 20261206350000).
   Layer on SSMPDFinanceControls (like finance-masa-payments.js): the tab returns a container and fills it.
   Tiles (fixed amount / cash in the float / slips waiting for a refill / holder + last count), the pending refill with
   «اعتماد» / «رفض» for the financial manager or the accountant (never the requester), «طلب تعويض» (source: an open reception
   collection shift, the main treasury, or an account), the spends with post-review «تمام» / «رفض» (finance reviewer, never the
   spender), the handovers with their differences, the movements report for a period + CSV, and the owner's setup. */
(function(w,d){'use strict';var prior=w.SSMPDFinanceControls;if(!prior||w.SSMPDFinanceDrawerFloat)return;
var state={from:'',to:'',data:null};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function dt(iso){try{return new Date(iso).toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'});}catch(_){return '';}}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function uuid(){return (w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():'10000000-1000-4000-8000-100000000000'.replace(/[018]/g,function(c){return (c^Math.random()*16>>c/4).toString(16);});}
function rpc(a,p,token){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_drawer_float',{p_action:a,p:p||{},p_token:token||null})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');else if(k==='error')w.alert(m);}
function today(){return new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'});}
var KIND={spend:'صرف',refill:'تعويض',count:'تسليم'};
function status(x){if(x.kind==='spend')return x.post_review==='ok'?['اتراجع','ok']:x.post_review==='rejected'?['مرفوض','bad']:['مستني مراجعة','warn'];
 if(x.kind==='refill')return x.status==='approved'?['اتعوّض','ok']:x.status==='rejected'?['مرفوض','bad']:['مستني الاعتماد','warn'];
 return x.status==='received'?['استلم '+(x.receiver_name||''),'ok']:x.status==='refused'?['اترفض','bad']:['مستني '+(x.receiver_name||''),'warn'];}
function detail(x){if(x.kind==='spend')return (x.item_label||'')+' — '+(x.reason||'');
 if(x.kind==='refill')return (x.source==='shift'?'من تحصيل '+(x.source_register||'وردية'):x.source==='main'?'من الخزينة الرئيسية':'من حساب '+(x.credit_account||''))+(x.reason?' — '+x.reason:'');
 var diff=(+x.amount)-(+x.expected);return 'معدود '+money(x.amount)+' · المفروض '+money(x.expected)+(Math.abs(diff)>0.005?' · فرق '+money(diff):' · مطابق');}
/* Swnw Calm look (owner 2026-12-13 «شكلها وحش — مش بالستايل الجديد»; docs/SWNW-CALM-STYLE.md): same data, same buttons, same RPCs —
   white tiles, the pending refill as one calm card with the only primary button, the movements in one card (period + table), setup in a card. */
var ICON={wallet:'<path d="M4 7h14a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H4z"/><path d="M4 7V6a2 2 0 0 1 2-2h10M16 13h2"/>',cash:'<rect x="3" y="6" width="18" height="12" rx="2"/><circle cx="12" cy="12" r="2.5"/>',clock:'<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',hand:'<path d="M4 14l4-4 3 3 5-5 4 4"/><path d="M4 19h16"/>',refill:'<path d="M4 12a8 8 0 0 1 13.7-5.6L20 9M20 4v5h-5"/>'};
function ico(k,c){return '<span class="calm-halo'+(c?' '+c:'')+'" aria-hidden="true"><svg viewBox="0 0 24 24">'+ICON[k]+'</svg></span>';}
/* «رقم رئيسي + أرقام مساعدة» (owner 2026-12-13 «ابني الخمسة», mock-ups docs/ui-references/mockups/20261213-kpi-hero @d605099): one hero number
   (the answer) + 4 supporting numbers that explain it (count behind it, split, rate). Swnw Calm; the supporting cells are centred (owner). */
function hk(o){var tot=(o.bar||[]).reduce(function(s,p){return s+Math.max(0,Number(p[1])||0);},0);
 var bar=tot>0?'<div class="hk-bar" role="img" aria-label="'+o.bar.map(function(p){return p[0]+' '+p[1];}).join('، ')+'">'+o.bar.map(function(p){var v=Math.max(0,Number(p[1])||0);return v?'<span style="width:'+(v*100/tot).toFixed(2)+'%;background:'+p[2]+'"></span>':'';}).join('')+'</div><div class="hk-key">'+o.bar.map(function(p){return '<span><i style="background:'+p[2]+'"></i>'+p[0]+' <bdi dir="ltr">'+Number(p[1]||0).toLocaleString('en-US')+'</bdi></span>';}).join('')+'</div>':'';
 return '<div class="calm-hk'+(o.cls?' '+o.cls:'')+'"'+(o.attr||'')+' style="--hk:'+(o.c||'#0F369D')+'"><div class="hk-main'+(o.mainCls?' '+o.mainCls:'')+(o.zero?' zero':'')+'"><span class="hk-l"><i></i>'+o.label+'</span><div class="hk-n"><b dir="ltr">'+o.n+'</b>'+(o.u?' <em>'+o.u+'</em>':'')+'</div>'+
  (o.chip?'<small class="hk-chip '+(o.chipc||'')+'">'+o.chip+'</small>':'')+bar+(o.foot?'<span class="hk-foot">'+o.foot+'</span>':'')+'</div><div class="hk-side">'+
  (o.side||[]).map(function(s){return '<div class="hk-s'+(s.cls?' '+s.cls:'')+(s.c?' '+s.c:'')+(s.zero?' zero':'')+'"'+(s.attr||'')+'><span class="hk-sl">'+s.l+'</span><b dir="ltr">'+s.n+(s.u?' <em>'+s.u+'</em>':'')+'</b><small>'+(s.s||'')+'</small></div>';}).join('')+'</div></div>';}
function amt(n){return '<b dir="ltr">'+money(n)+'</b><i>ج.م</i>';}
function html(s){var fl=s.float||{},me=s.me,moves=s.moves||[],pend=moves.filter(function(x){return x.kind==='refill'&&x.status==='pending';})[0],lc=s.last_count,waiting=moves.filter(function(x){return x.kind==='spend'&&x.post_review==='pending';}).length;
 var spends=moves.filter(function(x){return x.kind==='spend';}),spentSum=spends.reduce(function(t,x){return t+(+x.amount||0);},0),rej=spends.filter(function(x){return x.post_review==='rejected';}).length,tg=+fl.target||0,pct=tg?Math.round((+s.balance||0)*100/tg):0;
 var h='<div class="dfl calm" data-dfl-ready>'+hk({cls:'dfl-hk',c:'var(--c-positive,#00B0BD)',label:'كاش في العهدة دلوقتي',n:money(s.balance),u:'ج.م',zero:!(+s.balance),
   chip:'<bdi dir="ltr">'+pct+'%</bdi> من العهدة الثابتة',chipc:pct>=50?'ok':'warn',bar:[['في الدرج',+s.balance||0,'var(--c-positive,#00B0BD)'],['مستني تعويض',+s.spent||0,'#F15A22']],
   foot:(fl.holder_name?'مع '+esc(fl.holder_name):'لسه محدش استلمها')+' · العهدة الثابتة '+money(fl.target)+' ج.م',
   side:[{l:'العهدة الثابتة',n:money(fl.target),u:'ج.م',s:'حد الصرف '+money(fl.max)+' ج.م',cls:'dfl-s'},
    {l:'مستني تعويض',n:money(s.spent),u:'ج.م',s:waiting+' إيصال مستني مراجعة',c:+s.spent>0?'warn':'',zero:!(+s.spent),cls:'dfl-s'},
    {l:'آخر تسليم',n:lc?money(lc.amount):'—',u:lc?'ج.م':'',s:lc?esc(status(lc)[0])+' · '+esc(dt(lc.created_at)):'لسه مفيش تسليم',zero:!lc,cls:'dfl-s'},
    {l:'اتصرف من العهدة في الفترة',n:money(spentSum),u:'ج.م',s:spends.length+' إيصال'+(rej?' ('+rej+' مرفوض)':''),zero:!spentSum,cls:'dfl-s'}]});
 if(pend){var mine=pend.created_by===me;h+='<div class="dfl-pend" data-dfl-pending>'+ico('refill','orange')+'<div class="dfl-pend-t"><b>طلب تعويض '+money(pend.amount)+' ج.م</b><small>'+esc(detail(pend))+' · '+esc(pend.created_name||'')+' · '+esc(dt(pend.created_at))+'</small></div>'+
  (s.can_approve&&!mine?'<div class="dfl-pend-b"><button type="button" class="calm-btn primary" data-dfl-approve="'+esc(pend.id)+'">اعتماد التعويض</button><button type="button" class="calm-btn danger" data-dfl-reject="'+esc(pend.id)+'">رفض</button></div>':'<span class="dfl-muted">'+(mine?'طلبك — بيعتمده شخص تاني':'مستني المدير المالي أو المحاسب')+'</span>')+'</div>';}
 else if(+s.spent>0)h+='<div class="dfl-actions"><button type="button" class="calm-btn primary" data-dfl-refill>طلب تعويض '+money(s.spent)+' ج.م</button></div>';
 h+='<section class="dfl-card dfl-moves"><div class="dfl-card-h"><h4>الحركات <span>'+moves.length+'</span></h4>'+
  '<form class="dfl-period" data-dfl-period><label>من يوم<input class="calm-input" type="date" name="from" value="'+esc(s.from)+'" aria-label="حركات من يوم"></label><label>لحد يوم<input class="calm-input" type="date" name="to" value="'+esc(s.to)+'" aria-label="حركات لحد يوم"></label><button type="submit" class="calm-btn soft">عرض</button><button type="button" class="calm-btn outline" data-dfl-csv>تنزيل CSV</button></form></div>';
 h+=moves.length?'<div class="fc-table"><table class="simple dfl-table"><thead><tr><th>امتى</th><th>النوع</th><th>التفاصيل</th><th>مين</th><th>المبلغ</th><th>الحالة</th><th></th></tr></thead><tbody>'+moves.map(function(x){var st=status(x),act='';
   if(x.kind==='spend'&&x.post_review==='pending'&&s.can_review&&x.created_by!==me)act='<button type="button" class="calm-btn soft dfl-sm" data-dfl-ok="'+esc(x.id)+'">تمام</button><button type="button" class="calm-btn danger dfl-sm" data-dfl-bad="'+esc(x.id)+'">رفض</button>';
   if(x.kind==='spend'&&x.receipt_path)act+='<button type="button" class="calm-btn outline dfl-sm" data-dfl-receipt="'+esc(x.receipt_path)+'">الإيصال</button>';
   return '<tr data-dfl-row="'+esc(x.id)+'"><td class="dfl-when"><time dir="ltr">'+esc(dt(x.created_at))+'</time></td><td><span class="dfl-kind is-'+esc(x.kind)+'">'+esc(KIND[x.kind]||x.kind)+'</span></td><td class="dfl-det">'+esc(detail(x))+'</td><td class="dfl-who">'+esc(x.created_name||'')+'</td><td class="dfl-amt is-'+esc(x.kind)+'" dir="ltr">'+(x.kind==='spend'?'−':x.kind==='refill'?'+':'')+money(x.amount)+'</td><td><span class="dfl-st is-'+st[1]+'">'+esc(st[0])+'</span></td><td class="dfl-act">'+act+'</td></tr>';}).join('')+'</tbody></table></div>':'<p class="fc-empty">مفيش حركات في الفترة دي.</p>';
 h+='</section>';
 if(s.can_setup)h+='<form class="dfl-card dfl-setup" data-dfl-setup><b>إعداد العهدة (المالك)</b><label>مبلغ العهدة الثابت<input class="calm-input" type="number" name="target" min="1" step="1" value="'+esc(fl.target)+'"></label><label>حد الصرف من غير إذن<input class="calm-input" type="number" name="max" min="1" step="1" value="'+esc(fl.max)+'"></label><button type="submit" class="calm-btn outline">حفظ</button></form>';
 return h+'</div>';}
function modal(title,body,save){var root=d.createElement('div');root.className='modal-backdrop dfl-modal calm';root.innerHTML='<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3>'+esc(title)+'</h3><button type="button" class="modal-close" data-dfl-close aria-label="قفل">✕</button></header><form class="dfl-form">'+body+'<p class="dfl-err" role="alert"></p><footer><button type="submit" class="calm-btn primary">تأكيد</button><button type="button" class="calm-btn outline" data-dfl-close>إلغاء</button></footer></form></section>';
 d.body.appendChild(root);var close=function(){root.remove();};root.querySelectorAll('[data-dfl-close]').forEach(function(b){b.onclick=close;});
 var key=uuid(),f=root.querySelector('form');f.onsubmit=function(e){e.preventDefault();var v={};new FormData(f).forEach(function(val,k){v[k]=val;});var btn=f.querySelector('[type=submit]');btn.disabled=true;
   Promise.resolve().then(function(){return save(v,key);}).then(function(){close();},function(er){btn.disabled=false;f.querySelector('.dfl-err').textContent=er.message||'تعذر';});};return root;}
function refillModal(box,s){var sh=(s.shifts||[]).filter(function(x){return +x.cash>=+s.spent;});
 var body='<p>التعويض = <b dir="ltr">'+money(s.spent)+'</b> جنيه (مجموع الإيصالات من آخر تعويض)، فالعهدة ترجع <b dir="ltr">'+money((s.float||{}).target)+'</b>. بيعتمده شخص غيرك.</p>'+
  '<label>المصدر<select name="source" required><option value="shift">من تحصيل وردية مفتوحة</option><option value="main">من الخزينة الرئيسية</option><option value="account">من حساب (بنك / محافظ / جاري شريك)</option></select></label>'+
  '<label data-dfl-src="shift">الوردية<select name="shift_id"><option value="">اختار</option>'+sh.map(function(x){return '<option value="'+esc(x.id)+'">'+esc(x.register)+' — '+esc(x.cashier||'')+' (متاح '+money(x.cash)+')</option>';}).join('')+'</select></label>'+
  '<label data-dfl-src="account" hidden>الحساب<select name="account"><option value="">اختار</option>'+(s.accounts||[]).map(function(a){return '<option value="'+esc(a.code)+'">'+esc(a.name)+'</option>';}).join('')+'</select></label>'+
  '<label>ملاحظة<input name="note" maxlength="300"></label>';
 var root=modal('طلب تعويض العهدة',body,function(v,key){if(v.source==='shift'&&!v.shift_id)throw new Error('اختار الوردية');if(v.source==='account'&&!v.account)throw new Error('اختار الحساب');
   return rpc('refill_request',{source:v.source,shift_id:v.shift_id||'',account:v.account||'',note:v.note||''},key).then(function(r){toast('اتبعت طلب تعويض '+money(r&&r.amount));load(box);});});
 var f=root.querySelector('form'),sync=function(){var k=f.elements.source.value;f.querySelectorAll('[data-dfl-src]').forEach(function(l){l.hidden=l.getAttribute('data-dfl-src')!==k;});};f.elements.source.onchange=sync;sync();return root;}
function csv(s){var rows=[['التاريخ','النوع','التفاصيل','مين','المبلغ','الحالة']].concat((s.moves||[]).map(function(x){return [dt(x.created_at),KIND[x.kind]||x.kind,detail(x),x.created_name||'',(x.kind==='spend'?-1:1)*(+x.amount),status(x)[0]];}));
 var text='﻿'+rows.map(function(r){return r.map(function(c){c=String(c==null?'':c);return /[",\n]/.test(c)?'"'+c.replace(/"/g,'""')+'"':c;}).join(',');}).join('\n');
 var a=d.createElement('a');a.href=URL.createObjectURL(new Blob([text],{type:'text/csv;charset=utf-8'}));a.download='عهدة-الدرج_'+(s.from||'')+'_'+(s.to||'')+'.csv';d.body.appendChild(a);a.click();a.remove();return text;}
function wire(box,s){
 var q=function(sel){return box.querySelector(sel);},on=function(sel,fn){var el=q(sel);if(el)el.onclick=function(){fn(el);};};
 on('[data-dfl-refill]',function(){refillModal(box,s);});
 on('[data-dfl-approve]',function(el){if(!w.confirm('تعتمد تعويض العهدة؟ الفلوس هتتقيّد من المصدر للعهدة.'))return;el.disabled=true;rpc('refill_decide',{id:el.getAttribute('data-dfl-approve'),approve:true}).then(function(){toast('اتعوّضت العهدة');load(box);},function(e){el.disabled=false;toast(e.message||'تعذر','error');});});
 on('[data-dfl-reject]',function(el){var why=w.prompt('سبب الرفض؟');if(!why||why.trim().length<3)return;rpc('refill_decide',{id:el.getAttribute('data-dfl-reject'),approve:false,note:why.trim()}).then(function(){toast('اترفض الطلب','warning');load(box);},function(e){toast(e.message||'تعذر','error');});});
 box.querySelectorAll('[data-dfl-ok],[data-dfl-bad]').forEach(function(x){x.onclick=function(){var ok=x.hasAttribute('data-dfl-ok'),id=x.getAttribute(ok?'data-dfl-ok':'data-dfl-bad'),note='';if(!ok){note=w.prompt('سبب الرفض؟');if(!note||note.trim().length<3)return;}
   x.disabled=true;rpc('review',{id:id,decision:ok?'ok':'rejected',note:note}).then(function(){toast(ok?'اتراجع':'اترفض',ok?'success':'warning');load(box);},function(e){x.disabled=false;toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-dfl-receipt]').forEach(function(x){x.onclick=function(){var c=client();if(!c||!c.storage)return;Promise.resolve(c.storage.from('shift-expense-receipts').createSignedUrl(x.getAttribute('data-dfl-receipt'),120)).then(function(r){if(r&&r.error)throw r.error;w.open(r.data.signedUrl,'_blank','noopener');}).catch(function(e){toast(e.message||'تعذر فتح الصورة','error');});};});
 var pf=q('[data-dfl-period]');if(pf)pf.onsubmit=function(e){e.preventDefault();state.from=pf.elements.from.value;state.to=pf.elements.to.value;load(box);};
 on('[data-dfl-csv]',function(){csv(s);});
 var sf=q('[data-dfl-setup]');if(sf)sf.onsubmit=function(e){e.preventDefault();rpc('setup',{target:sf.elements.target.value,max:sf.elements.max.value}).then(function(){toast('اتحفظ');load(box);},function(er){toast(er.message||'تعذر','error');});};}
function load(box){return rpc('finance',{from:state.from||'',to:state.to||today()}).then(function(s){state.data=s;box.innerHTML=html(s);wire(box,s);return s;},function(e){box.innerHTML='<p class="fc-empty">'+esc(e.message||'تعذر التحميل')+'</p>';});}
function fill(){d.querySelectorAll('[data-drawer-float]:not([data-ready])').forEach(function(b){b.setAttribute('data-ready','');load(b);});}
function panel(tab,dd,h){if(tab!=='drawer-float')return prior.panel(tab,dd,h);setTimeout(fill,0);return '<div data-drawer-float><p class="fc-empty">جاري التحميل…</p></div>';}
w.SSMPDFinanceControls={panel:panel,act:prior.act,due:prior.due,ledger:prior.ledger};
w.SSMPDFinanceDrawerFloat={load:load,html:html,csv:csv,status:status};
})(window,document);
