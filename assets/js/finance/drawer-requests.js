/* «طلب صرف من الدرج» (owner 2026-11-26 «كمل باقي المراحل كلها» — daily-movements map phase 2).
   Reception card (next to «مصروفات الوردية»): ask for an employee advance, a staff incentive or a supplier invoice; after the
   approvals the SAME cashier presses «اتصرف» and it is paid from his own open shift. Finance tab «طلبات صرف من الدرج»
   (SSMPDFinanceControls layer 'drawer-requests'): the approvals inbox for GM / super admin (first), FM (second) and accountant /
   FM (supplier invoices), plus the period list. Server: public.clinic_finance_drawer_request (20261126100000). */
(function(w,d){'use strict';
var BUCKET='shift-expense-receipts';
var KIND={advance:'سلفة موظف',incentive:'حافز / باقي نسبة',supplier:'فاتورة مورد'};
var ST={pending:['مستني الموافقة الأولى','wait'],first_ok:['مستني أ/محمود','wait'],approved:['اتوافق — اصرف','ok'],paid:['اتصرف','done'],rejected:['اترفض','bad'],cancelled:['اتلغى','done']};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(v){return window.SSMPDMoney.format(v);}
function dt(v){if(!v)return '';var x=new Date(v);return isNaN(x)?'':x.toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'2-digit',month:'2-digit',hour:'2-digit',minute:'2-digit'});}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('clinic_finance_drawer_request',{p_action:a,p:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
async function upload(file){var c=client();if(!c||!c.storage)throw new Error('تعذر رفع الفاتورة');if(!file||!file.size)throw new Error('صوّر فاتورة المورد الأول');if(file.size>8*1024*1024)throw new Error('الصورة أكبر من ٨ ميجا');
 var u=c.auth&&c.auth.getUser?await c.auth.getUser():null,uid=u&&u.data&&u.data.user&&u.data.user.id;if(!uid)throw new Error('سجل الدخول تاني');
 var ext=(String(file.name||'').split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'').slice(0,5)||'jpg',path=uid+'/drw-'+Date.now()+'-'+Math.random().toString(36).slice(2,8)+'.'+ext;
 var r=await c.storage.from(BUCKET).upload(path,file,{upsert:false,contentType:file.type||undefined});if(r&&r.error)throw r.error;return path;}
/* the invoice(s) a supplier payment settles (owner 2026-12-24, finance-drawer-invoices.js): loaded when first needed */
function invoices(){if(w.SSMPDDrawerInvoices)return Promise.resolve(w.SSMPDDrawerInvoices);if(!w.SSMPDLazy)return Promise.reject(new Error('حدّث الصفحة وجرّب تاني'));
 return w.SSMPDLazy.script(['assets/js/finance/finance-drawer-invoices.js?v=h-cc3f317dc975']).then(function(){return w.SSMPDDrawerInvoices;});}
function invText(x){return (x.invoices||[]).map(function(i){return (i.kind==='opening'?'رصيد افتتاحي':i.kind==='charge'||i.kind==='reception'||i.kind==='refund'?(i.title||i.reference):(i.title?i.title+' — ':'')+'فاتورة '+(i.reference||'من غير رقم'))+' ('+money(i.amount)+' ج.م)';}).join('، ');}
function who(x){return x.kind==='supplier'?(x.supplier||''):(x.subject_name||x.subject||'');}
function lessNote(x){return x&&x.approved_amount!=null?'<small data-rdr-less>اتصرف '+money(x.amount)+' من '+money(x.approved_amount)+' المعتمد — الباقي اتلغى'+(x.pay_less_note?': '+esc(x.pay_less_note):'')+'</small>':'';}
function badge(s){var b=ST[s]||[s,'wait'];return '<em class="rdr-st '+b[1]+'">'+esc(b[0])+'</em>';}
/* ---------- reception card ---------- */
function cardHtml(s){var mine=s.mine||[],pend=mine.filter(function(x){return x.status==='pending'||x.status==='first_ok';}).length,appr=mine.filter(function(x){return x.status==='approved';}).length;
 return '<section class="rse-card rdr-card" data-rdr data-rht-pending="'+pend+'" data-rht-approved="'+appr+'" data-rht-total="'+mine.length+'" data-rht-can="'+(s.can_request?1:0)+'" aria-label="طلب صرف من الدرج"><div class="rse-head"><h4>طلب صرف من الدرج <small>— سلفة · حافز · فاتورة مورد</small></h4>'+
  '<button type="button" class="btn" data-rdr-new'+(s.can_request?'':' disabled')+'>+ طلب صرف من الدرج</button></div>'+
  '<p class="rse-note">الفلوس مابتطلعش من الدرج غير بعد الموافقة. بعد ما يتوافق، دوس «اتصرف» وسلّم الفلوس.</p>'+
  (mine.length?'<ul class="rse-list rdr-list">'+mine.map(function(x){var act='';
    if(x.status==='approved')act='<button type="button" class="btn btn-primary" data-rdr-pay="'+esc(x.id)+'">اتصرف</button>';
    else if(x.status==='pending'||x.status==='first_ok')act='<button type="button" class="btn ghost" data-rdr-cancel="'+esc(x.id)+'">الغي</button>';
    return '<li><span>'+esc(KIND[x.kind]||x.kind)+' — '+esc(who(x))+'</span><b dir="ltr">'+money(x.amount)+'</b>'+badge(x.status)+(x.status==='rejected'&&x.note?'<small>'+esc(x.note)+'</small>':'')+lessNote(x)+act+'</li>';}).join('')+'</ul>':'')+'</section>';}
function newModal(c,s,done){
 var emp=(s.employees||[]).map(function(e){return [e.subject,e.name];}),sup=(s.suppliers||[]).map(function(x){return [x.id,x.name];});
 var body='<fieldset class="rse-items" data-wide><legend>نوع الصرف</legend>'+['advance','incentive','supplier'].map(function(k,i){return '<label class="rse-chip"><input type="radio" name="kind" value="'+k+'"'+(i===0?' checked required':'')+'> '+esc(KIND[k])+'</label>';}).join('')+'</fieldset>'+
  '<div data-rdr-emp data-wide>'+c.select('subject','الموظف',emp)+'</div>'+
  '<div data-rdr-sup data-wide hidden>'+c.select('supplier_id','المورد / الصيدلية',sup)+'<label class="rse-up">📷 صورة فاتورة المورد (إجباري)<input type="file" name="invoice" accept="image/*,application/pdf" capture="environment" required></label>'+
  '<p class="rse-note">المحاسب بيسجل الفاتورة الأول وبعدين يوافق: الأصناف في المخزن، والصيانة أو الجهاز على حساب المورد.</p></div>'+
  c.field('amount','المبلغ (جنيه)','number','','required min="1" max="100000" step="0.01" inputmode="decimal"')+
  '<div data-rdr-invbox data-wide hidden></div>'+
  '<label data-wide>السبب<input name="reason" required minlength="3" maxlength="300" placeholder="مثلاً: سلفة شخصية — تتخصم من مرتب الشهر"></label>'+
  '<p class="rse-note" data-wide data-rdr-flow>السلفة والحافز: د. دينا أو محمد عبدالعال يوافق الأول، وبعدها أ/محمود. فاتورة المورد: المحاسب. كاش درجك دلوقتي <b dir="ltr">'+money(s.cash)+'</b> جنيه.</p>';
 var pick=null,root=c.modal('طلب صرف من الدرج',body,async function(v,key){var amt=+v.amount;if(!(amt>0))throw new Error('اكتب المبلغ');
   var p={kind:v.kind,amount:amt,reason:v.reason,token:key};
   if(v.kind==='supplier'){p.supplier_id=v.supplier_id;var inv=pick?pick.value():null;if(inv)p.invoices=inv;p.evidence=await upload(root.querySelector('[name=invoice]').files[0]);}else p.subject=v.subject;
   return rpc('request',p);},function(){toast('الطلب اتبعت للموافقة');if(done)done();},{ok:'ابعت للموافقة'});
 if(!root)return null;
 var sync=function(){var k=(root.querySelector('[name=kind]:checked')||{}).value,isSup=k==='supplier';
  var e=root.querySelector('[data-rdr-emp]'),u=root.querySelector('[data-rdr-sup]');e.hidden=isSup;u.hidden=!isSup;
  e.querySelectorAll('select,input').forEach(function(x){x.disabled=isSup;});u.querySelectorAll('select,input').forEach(function(x){x.disabled=!isSup;});setPick();};
 /* «الفاتورة»: the open invoices of the chosen supplier; optional here, «لسه ما اتسجلتش» is the default */
 var ib=root.querySelector('[data-rdr-invbox]'),ss=root.querySelector('[name=supplier_id]'),am=root.querySelector('[name=amount]'),turn=0;
 function setPick(){var id=!ss.disabled&&ss.value||'',my=++turn;if(id&&pick&&pick._for===id){ib.hidden=false;return;}if(pick){pick.destroy();pick=null;}ib.hidden=!id;if(!id)return;
  invoices().then(function(I){if(my!==turn||!root.isConnected)return;pick=I.box(ib,{supplier_id:id,later:true,amount:function(){return am.value;}});pick._for=id;},function(){if(my===turn)ib.hidden=true;});}
 ss.addEventListener('change',setPick);am.addEventListener('input',function(){if(pick)pick.refresh();});
 root.querySelectorAll('[name=kind]').forEach(function(r){r.onchange=sync;});sync();return root;}
/* «اتصرف» → «راجع قبل ما تصرف» (owner 2026-11-27, mig 20261127140000, help 329): the whole request before the money leaves the drawer,
   and «اصرف أقل» with a reason — the rest is cancelled (owner Q2); never more than approved. Falls back to the old confirm without c.modal. */
function payModal(c,s,x,done){
 var amt=+x.amount||0,cash=s.cash!=null?+s.cash:null;
 if(!c||typeof c.modal!=='function'){if(!w.confirm('هتصرف '+money(amt)+' جنيه من درجك ('+(KIND[x.kind]||'')+' — '+who(x)+'). سلّم الفلوس بعد التأكيد.'))return null;
  rpc('pay',{id:x.id}).then(function(){toast('اتصرف '+money(amt)+' جنيه واتخصم من ورديتك');done();},function(e){toast(e.message||'تعذر','error');});return null;}
 var kv=[['النوع',KIND[x.kind]||x.kind],['لمين',who(x)],['المبلغ المعتمد',money(amt)+' جنيه'],['السبب',x.reason]].concat(invText(x)?[['بيسدد',invText(x)]]:[],[['طلبه',(x.by||'')+(x.at?' · '+dt(x.at):'')]]);
 if(x.kind==='advance'&&x.employee_advance!=null)kv.push(['رصيد سلفه دلوقتي (قبل الصرف ده)',money(x.employee_advance)+' جنيه']);
 var flow=[x.first_by?'✓ وافق: '+x.first_by+(x.first_at?' '+dt(x.first_at):''):null,x.approved_by?'✓ وافق: '+x.approved_by+(x.approved_at?' '+dt(x.approved_at):''):null].filter(Boolean);
 var body='<section class="rbm-box" data-wide data-rdr-review><h4>تفاصيل الطلب</h4><div class="rdr-kv">'+kv.map(function(k){return '<span>'+esc(k[0])+'</span><b>'+esc(k[1])+'</b>';}).join('')+'</div>'+
  (flow.length?'<div class="rdr-flow">'+flow.map(function(f){return '<span>'+esc(f)+'</span>';}).join('')+'</div>':'')+
  (x.kind==='supplier'&&x.evidence?'<button type="button" class="rbm-e" data-rdr-evidence>📷 صورة فاتورة المورد</button>':'')+
  (cash!=null?'<div class="rbm-tot"><span>كاش درجك دلوقتي <b dir="ltr">'+money(cash)+'</b></span><span>بعد الصرف <b class="big" dir="ltr" data-rdr-after>'+money(cash-amt)+'</b></span></div>':'')+
  '<div class="rdr-less"><b>هتصرف أقل من '+money(amt)+'؟</b>'+c.field('amount','المبلغ اللي هيتصرف (جنيه)','number',String(amt),'required min="0.01" max="'+amt+'" step="0.01" inputmode="decimal"')+
  '<label>ملاحظة / السبب (إجباري لو المبلغ أقل)<input name="note" maxlength="300" placeholder="مثلاً: الموظف طلب 400 بس"></label>'+
  '<p class="rbm-hint">مينفعش أكتر من المعتمد. لو صرفت أقل، الباقي بيتلغي، ولو محتاجه يتعمل طلب جديد.</p></div></section>';
 var root=c.modal('هتصرف من درجك — راجع الأول',body,function(v){var a=Math.round((+v.amount||0)*100)/100,note=String(v.note||'').trim();
   if(!(a>0))throw new Error('اكتب المبلغ');if(a>amt)throw new Error('مينفعش تصرف أكتر من المعتمد ('+money(amt)+')');
   var p={id:x.id};if(a<amt){if(note.length<3)throw new Error('اكتب ليه هتصرف أقل من المعتمد');p.amount=a;p.note=note;}
   return rpc('pay',p).then(function(r){return r||{amount:a};});},
  function(r){toast('اتصرف '+money((r&&r.amount)||amt)+' جنيه واتخصم من ورديتك'+(r&&r.cancelled_rest>0?' — والباقي '+money(r.cancelled_rest)+' اتلغى':''));done();},{ok:'اتصرف — سلّم الفلوس'});
 if(!root)return null;
 var f=root.querySelector('[name=amount]'),after=root.querySelector('[data-rdr-after]'),ok=root.querySelector('button[type=submit]');
 if(f)f.oninput=function(){var a=+f.value||0;if(after&&cash!=null)after.textContent=money(cash-a);if(ok)ok.textContent='اتصرف '+money(a)+' — سلّم الفلوس';};
 if(f&&!f.value)f.value=String(amt);if(f&&ok)ok.textContent='اتصرف '+money(amt)+' — سلّم الفلوس';
 var ev=root.querySelector('[data-rdr-evidence]');if(ev)ev.onclick=function(){var cl=client();if(!cl||!cl.storage)return;
  Promise.resolve(cl.storage.from(BUCKET).createSignedUrl(x.evidence,120)).then(function(r){if(r&&r.error)throw r.error;w.open(r.data.signedUrl,'_blank','noopener');}).catch(function(e){toast(e.message||'تعذر فتح الصورة','error');});};
 return root;}
function wireCard(card,c,section){
 var redo=function(){card.remove();decorate(c,section);};
 var nb=card.querySelector('[data-rdr-new]');if(nb)nb.onclick=function(){rpc('status',{}).then(function(s){newModal(c,s,redo);},function(e){toast(e.message||'تعذر','error');});};
 card.querySelectorAll('[data-rdr-pay]').forEach(function(b){b.onclick=function(){var x=(card._s.mine||[]).find(function(y){return y.id===b.getAttribute('data-rdr-pay');})||{};
   payModal(c,card._s||{},x,redo);};});
 card.querySelectorAll('[data-rdr-cancel]').forEach(function(b){b.onclick=function(){if(!w.confirm('تلغي الطلب؟'))return;b.disabled=true;
   rpc('cancel',{id:b.getAttribute('data-rdr-cancel')}).then(function(){toast('الطلب اتلغى');redo();},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});}
function decorate(c,section){if(!c||!c.host||!c.data||!c.data.workspace||c.data.workspace.mode!=='live')return;if(section&&section!=='operations'&&section!=='appointments')return;
 var host=c.host;if(host.querySelector('[data-rdr]'))return;
 rpc('status',{}).then(function(s){if(!s||!s.shift_id||!host.isConnected||host.querySelector('[data-rdr]'))return;
  var wrap=d.createElement('div');wrap.innerHTML=cardHtml(s);var card=wrap.firstElementChild;card._s=s;
  var after=host.querySelector('[data-rse]'),anchor=host.querySelector('.rx-actions')||host.firstElementChild;
  if(after&&after.parentNode)after.parentNode.insertBefore(card,after.nextSibling);else if(anchor&&anchor.parentNode)anchor.parentNode.insertBefore(card,anchor);else host.prepend(card);
  wireCard(card,c,section);}).catch(function(){});}
/* hook into the reception decorate chain without touching reception-workspace.js */
var se=w.SSMPDShiftExpenses;if(se&&se.decorate&&!se._rdr){var orig=se.decorate;se.decorate=function(c,section){orig(c,section);decorate(c,section);};se._rdr=true;}
/* ---------- finance tab ---------- */
var state={from:'',to:''};
function ini(n){return esc(String(n||'؟').trim().charAt(0)||'؟');}
function cardKey(x){return [KIND[x.kind]||'',who(x),x.by||'',x.reason||'',x.note||''].join(' ');}
function inboxHtml(s){var inbox=s.inbox||[];
 var step={first:'الموافقة الأولى',final:'الموافقة التانية (أ/محمود)',supplier:'فاتورة مورد'};
 var flow=['الموافقة الأولى','الموافقة التانية (أ/محمود)','اتصرف'];
 return '<section class="rdr-grp"><div class="rdr-sec"><h4 class="fc-st-h">مستني موافقتك ('+inbox.length+')</h4></div>'+(inbox.length?'<div class="rdr-cards">'+
  inbox.map(function(x){var sup=x.kind==='supplier',bal=sup?'<div class="rdr-adv"><span>رصيد المورد</span><b dir="ltr">'+money(x.supplier_balance)+'</b></div>':x.kind==='advance'?'<div class="rdr-adv"><span>رصيد سلفه دلوقتي (قبل الصرف ده)</span><b dir="ltr">'+money(x.employee_advance)+'</b></div>':'';
   var steps=sup?'':'<div class="rdr-steps">'+flow.map(function(n,i){var on=(x.step==='first'&&i===0)||(x.step==='final'&&i===1);var dn=(x.step==='final'&&i===0);return '<i class="'+(on?'on':dn?'dn':'')+'">'+n+(dn&&x.first_by?' ✓ '+esc(x.first_by):'')+'</i>';}).join(' ← ')+'</div>';
   return '<article class="rdr-c rdr-k-'+esc(x.kind)+'" data-rdr-card data-rdr-kind="'+esc(x.kind)+'" data-rdr-q="'+esc(cardKey(x))+'"><div class="rdr-top"><span class="rdr-av">'+ini(who(x))+'</span><div class="rdr-nm"><b>'+esc(who(x))+'</b><small>'+esc(KIND[x.kind]||x.kind)+' · طلبها '+esc(x.by||'')+' · <span dir="ltr">'+esc(dt(x.at))+'</span></small></div><div class="rdr-amt" dir="ltr">'+money(x.amount)+'<small> جنيه</small></div></div>'+
    '<div class="rdr-why">'+esc(x.reason)+(invText(x)?'<br><small data-rdr-invs>الفاتورة: '+esc(invText(x))+'</small>':'')+'</div><div class="rdr-chips"><span class="rdr-chip k-'+esc(x.kind)+'">'+esc(KIND[x.kind]||x.kind)+'</span>'+(step[x.step]?'<span class="rdr-chip">'+esc(step[x.step])+'</span>':'')+'</div>'+steps+bal+
    (x.evidence?'<button type="button" class="btn ghost rdr-inv" data-rdr-file="'+esc(x.evidence)+'">📷 الفاتورة</button>':'')+
    '<div class="rdr-act"><button type="button" class="btn rdr-ok" data-rdr-ok="'+esc(x.id)+'">موافقة</button><button type="button" class="btn rdr-no" data-rdr-no="'+esc(x.id)+'">رفض</button></div></article>';}).join('')+'</div>':'<p class="fc-note">مفيش طلبات مستنياك.</p>')+'</section>';}
function listHtml(items){return '<section class="rdr-grp"><div class="rdr-sec"><h4 class="fc-st-h">كل الطلبات في الفترة ('+items.length+')</h4></div>'+(items.length?'<div class="rdr-rows">'+
  items.map(function(x){return '<div class="rdr-row" data-rdr-row data-rdr-kind="'+esc(x.kind)+'" data-rdr-q="'+esc(cardKey(x))+'"><span dir="ltr">'+esc(dt(x.at))+'</span><span><b>'+esc(who(x))+'</b><small>'+esc(KIND[x.kind]||x.kind)+' · طلبه '+esc(x.by||'')+'</small></span><b dir="ltr">'+money(x.amount)+'</b><span>'+badge(x.status)+(invText(x)?'<small>'+esc(invText(x))+'</small>':'')+(x.note?'<small>'+esc(x.note)+'</small>':'')+(x.approved_amount!=null?lessNote(x):'')+'</span></div>';}).join('')+'</div>':'<p class="fc-note">مفيش طلبات في الفترة دي.</p>')+'</section>';}
function tilesHtml(s,l){var items=(l&&l.items)||[],n=function(st){return items.filter(function(x){return st.indexOf(x.status)>=0;}).length;};
 function tile(c,lab,v){return '<div class="rdr-tile"><span class="rdr-ti '+c+'"></span><small>'+lab+'</small><b dir="ltr">'+v+'</b></div>';}
 return '<div class="rdr-sum">'+tile('t-wait','مستني موافقتك',(s.inbox||[]).length)+(l?tile('t-ok','اتوافق — مستني الصرف',n(['approved']))+tile('t-done','اتصرف في الفترة',n(['paid']))+tile('t-bad','اترفض / اتلغى',n(['rejected','cancelled'])):'')+'</div>';}
function toolsHtml(){return '<div class="rdr-tools">'+(w.SSMPDBackNav?'<button type="button" class="btn rdr-back" data-rdr-back aria-label="رجوع">→</button>':'')+'<input type="search" data-rdr-search placeholder="ابحث باسم الموظف أو المورد أو السبب…" aria-label="بحث في الطلبات" autocomplete="off"><span class="rdr-kinds"><button type="button" class="btn on" data-rdr-kindf="">الكل</button><button type="button" class="btn" data-rdr-kindf="advance">سلفة</button><button type="button" class="btn" data-rdr-kindf="incentive">حافز</button><button type="button" class="btn" data-rdr-kindf="supplier">مورد</button></span></div>';}
function norm(v){return String(v||'').replace(/[ً-ٰٟـ]/g,'').replace(/[أإآٱ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه').toLowerCase();}
function applyFilter(box){var q=norm((box.querySelector('[data-rdr-search]')||{}).value||'').trim(),kb=box.querySelector('[data-rdr-kindf].on'),k=kb?kb.getAttribute('data-rdr-kindf'):'';
 box.querySelectorAll('[data-rdr-card],[data-rdr-row]').forEach(function(el){var ok=(!k||el.getAttribute('data-rdr-kind')===k)&&(!q||norm(el.getAttribute('data-rdr-q')).indexOf(q)>=0);el.hidden=!ok;});}
function load(box){box.setAttribute('aria-busy','true');
 return rpc('status',{}).then(function(s){return rpc('list',{from:state.from||null,to:state.to||null}).then(function(l){return [s,l];},function(){return [s,null];});}).then(function(r){var s=r[0]||{},l=r[1];
   box.removeAttribute('aria-busy');box.innerHTML='<p class="fc-note">طلبات الاستقبال للصرف من الدرج: السلفة والحافز (موافقة أولى للمدير العام أو السوبر أدمن، وتانية للمدير المالي)، وفاتورة المورد (المحاسب أو المدير المالي — قبل الموافقة سجّل البضاعة بأصنافها في المخزن، والصيانة أو الجهاز من «مصروف أو أصل ثابت» آجل على المورد واعتمده من شخص تاني). الفلوس بتطلع من درج الموظف اللي طلب بعد الموافقة بس.</p>'+tilesHtml(s,l)+toolsHtml()+'<div data-rdr-old-slot></div>'+inboxHtml(s)+(l?listHtml(l.items||[]):'');box._s=s;wire(box);oldSlot(box);},
  function(e){box.removeAttribute('aria-busy');box.innerHTML='<p class="fc-note">'+esc(e.message||'تعذر التحميل')+'</p>';});}
/* «سداد من الدرج مش مربوط بفاتورة»: the button shows only while there is something to link (accounts only: others get nothing) */
function oldSlot(box){var slot=box.querySelector('[data-rdr-old-slot]');rpc('unlinked',{}).then(function(r){var n=((r&&r.items)||[]).length;if(!n||!slot.isConnected)return;
 slot.innerHTML='<button type="button" class="dri-go rdr-old" data-rdr-old>سداد من الدرج مش مربوط بفاتورة <b>('+n+')</b> ←</button>';
 slot.firstChild.onclick=function(){invoices().then(function(I){I.old({linked:function(){load(box);}});},function(e){toast(e.message,'error');});};},function(){});}
function wire(box){
 var sb=box.querySelector('[data-rdr-search]');if(sb)sb.oninput=function(){applyFilter(box);};
 box.querySelectorAll('[data-rdr-kindf]').forEach(function(b){b.onclick=function(){box.querySelectorAll('[data-rdr-kindf]').forEach(function(x){x.classList.remove('on');});b.classList.add('on');applyFilter(box);};});
 var bk=box.querySelector('[data-rdr-back]');if(bk)bk.onclick=function(){if(w.SSMPDBackNav)w.SSMPDBackNav.back();};
 box.querySelectorAll('[data-rdr-ok]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-rdr-ok'),x=((box._s||{}).inbox||[]).find(function(y){return y.id===id;});
  if(x&&x.kind==='supplier'){invoices().then(function(I){I.approve(x,{done:function(){toast('اتوافق ✓');load(box);decided();},reject:function(){var no=box.querySelector('[data-rdr-no="'+id+'"]');if(no)no.click();}});},function(e){toast(e.message,'error');});return;}
  b.disabled=true;rpc('review',{id:id,ok:true}).then(function(){toast('اتوافق ✓');load(box);decided();},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-rdr-no]').forEach(function(b){b.onclick=function(){var n=w.prompt('سبب الرفض؟');if(!n||n.trim().length<3)return;b.disabled=true;rpc('review',{id:b.getAttribute('data-rdr-no'),ok:false,note:n.trim()}).then(function(){toast('اترفض');load(box);decided();},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-rdr-file]').forEach(function(b){b.onclick=function(){var c=client();if(!c||!c.storage)return;Promise.resolve(c.storage.from(BUCKET).createSignedUrl(b.getAttribute('data-rdr-file'),300)).then(function(r){if(r&&r.data&&r.data.signedUrl)w.open(r.data.signedUrl,'_blank','noopener');else toast('تعذر فتح الفاتورة','error');});};});}
function fill(){var box=d.querySelector('[data-drawer-requests]');if(box)load(box);}
/* 2026-11-29: a decision here refreshes the «طلبات مستنية موافقة» inbox; a decision there refreshes this list (no manual refresh) */
function decided(){try{d.dispatchEvent(new w.CustomEvent('swnw:approval-decided',{detail:{from:'drawer-requests',source:'drawer_request'}}));}catch(_){}}
d.addEventListener('swnw:approval-decided',function(e){if(e&&e.detail&&e.detail.from!=='drawer-requests')fill();});
var prior=w.SSMPDFinanceControls;
if(prior&&prior.panel){w.SSMPDFinanceControls=Object.assign({},prior,{panel:function(tab,dd,h){if(tab!=='drawer-requests')return prior.panel(tab,dd,h);setTimeout(fill,0);return '<div class="rse rdr" data-drawer-requests><p class="rse-note">جاري التحميل…</p></div>';}});}
w.SSMPDDrawerRequests={decorate:decorate,load:load,state:state,_t:{cardHtml:cardHtml,inboxHtml:inboxHtml,listHtml:listHtml,payModal:payModal}};
/* one-tap opener for the reception «درجي» strip (UX #881 feature-detects this name): clicks the card's «+ طلب صرف من الدرج» */
/* «طلب صرف من الدرج» from the drawer tile on ANY screen (owner 2026-12-02, reception screenshot: the tile did nothing outside the
   reception operations section, because the card it pressed was not on the page). The request window now opens by itself; a cashier
   without an open shift is told why. A mini form context (modal / field / select) with the same contract as the reception one. */
function miniCtx(){
 var field=function(name,title,type,value,extra){return '<label>'+esc(title)+'<input name="'+name+'" type="'+(type||'text')+'" value="'+esc(value==null?'':value)+'" '+(extra||'required')+'></label>';};
 var select=function(name,title,rows,chosen){return '<label>'+esc(title)+'<select name="'+name+'" required><option value="">اختر</option>'+(rows||[]).map(function(r){return '<option value="'+esc(r[0])+'"'+(r[0]===chosen?' selected':'')+'>'+esc(r[1])+'</option>';}).join('')+'</select></label>';};
 var modal=function(title,body,save,onSaved,opts){opts=opts||{};if(d.querySelector('.rx-modal'))return null;var root=d.createElement('div');root.className='modal-backdrop rx-modal rdr-modal';
  root.innerHTML='<section class="modal" role="dialog" aria-modal="true" aria-label="'+esc(title)+'"><header class="modal-head"><h3>'+esc(title)+'</h3><button type="button" class="modal-close" aria-label="إغلاق">✕</button></header><form class="rx-form">'+body+'<p role="status" data-rx-status></p><footer><button class="btn btn-primary" type="submit">'+esc(opts.ok||'حفظ')+'</button><button class="btn" type="button" data-rx-cancel>'+esc(opts.cancel||'إلغاء')+'</button></footer></form></section>';
  d.body.appendChild(root);var form=root.querySelector('form'),st=root.querySelector('[data-rx-status]'),busy=false,key=(w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():String(Date.now())+Math.random().toString(16).slice(2);
  var close=function(){root.remove();d.removeEventListener('keydown',esc_);};var esc_=function(e){if(e.key==='Escape'&&!busy)close();};d.addEventListener('keydown',esc_);
  root.querySelector('.modal-close').onclick=function(){if(!busy)close();};root.querySelector('[data-rx-cancel]').onclick=function(){if(!busy)close();};
  root.addEventListener('click',function(e){if(e.target===root&&!busy)close();});
  form.onsubmit=async function(e){e.preventDefault();if(busy)return;if(form.reportValidity&&!form.reportValidity())return;var v={};
   [].slice.call(form.elements).forEach(function(x){if(!x.name||x.disabled||x.type==='file')return;if((x.type==='radio'||x.type==='checkbox')&&!x.checked)return;v[x.name]=x.value;});
   busy=true;st.textContent='جاري الإرسال…';form.querySelectorAll('button').forEach(function(b){b.disabled=true;});
   try{await save(v,key);close();if(onSaved)onSaved();}catch(err){busy=false;st.textContent=(err&&err.message)||'تعذر';form.querySelectorAll('button').forEach(function(b){b.disabled=false;});}};
  var first=root.querySelector('input,select');if(first&&first.focus)first.focus();return root;};
 return {modal:modal,field:field,select:select,esc:esc};}
function openPayout(){
 var b=d.querySelector('[data-rdr-new]');
 if(b&&!b.disabled){b.click();return true;}   // the reception card is on screen: same as before (sync true)
 return rpc('status',{}).then(function(s){
   if(!s||!s.shift_id){toast('افتح ورديتك الأول، وبعدها تقدر تطلب صرف من الدرج.','error');return false;}
   if(!s.can_request){toast('مش متاح تطلب صرف من الدرج من ورديتك دلوقتي.','error');return false;}
   return !!newModal(miniCtx(),s,null);
 },function(e){toast((e&&e.message)||'تعذر فتح طلب الصرف','error');return false;});}
w.SSMPDDrawerPayout={open:openPayout,_t:{miniCtx:miniCtx}};
})(window,document);
