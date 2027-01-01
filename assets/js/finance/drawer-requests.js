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
/* calm look (owner 2026-12-29 «التلاتة مناسبين», approved mockup). The words here are the accounting tab's own: the reception card above keeps its words */
var TST={pending:['بانتظار الموافقة الأولى','wait'],first_ok:['بانتظار المدير المالي','wait'],approved:['معتمد، بانتظار الصرف','ok'],paid:['مصروف',''],rejected:['مرفوض','no'],cancelled:['ملغى','']};
var IC={back:'<path d="M5 12h14M13 6l6 6-6 6"/>',x:'<path d="M6 6l12 12M18 6L6 18"/>',re:'<path d="M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7"/>',find:'<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>',filter:'<path d="M4 7h16M7 12h10M10 17h4"/>',clock:'<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>'};
function svg(k){return '<svg viewBox="0 0 24 24" aria-hidden="true">'+IC[k]+'</svg>';}
function ib(k,label,attr){return '<button type="button" class="calm-icon-btn" aria-label="'+label+'" '+attr+'>'+svg(k)+'</button>';}
function amt(v){return '<span class="n">'+money(v)+'</span> <span class="calm-u">ج.م</span>';}
function word(s){var b=TST[s]||[s,'wait'];return '<span class="calm-word '+b[1]+'">'+esc(b[0])+'</span>';}
function dlg(name,title,inner){return '<dialog class="calm-dlg" data-rdr-dlg="'+name+'" aria-label="'+title+'"><div class="calm-dlg-h">'+ib('back','رجوع','data-rdr-x')+'<h3>'+title+'</h3>'+ib('x','إغلاق','data-rdr-x')+'</div>'+inner+'</dialog>';}
function cardAttr(x){return ' data-rdr-card data-rdr-kind="'+esc(x.kind)+'" data-rdr-q="'+esc(cardKey(x))+'"';}
function facts(x){var sup=x.kind==='supplier',step={first:'الموافقة الأولى',final:'الموافقة الثانية (المدير المالي)'};
 return {line:esc(KIND[x.kind]||x.kind)+' · طلبها '+esc(x.by||'')+' · <bdi>'+esc(dt(x.at))+'</bdi>',
  why:'السبب: '+esc(x.reason)+(invText(x)?'<br><span data-rdr-invs>الفاتورة: '+esc(invText(x))+'</span>':''),
  bal:sup?['رصيد المورد',x.supplier_balance]:x.kind==='advance'?['رصيد السلف الحالي (قبل هذا الصرف)',x.employee_advance]:null,
  steps:sup?'':['first','final'].map(function(k){var done=k==='first'&&x.step==='final',t=step[k]+(done&&x.first_by?' ✓ '+esc(x.first_by):'');return x.step===k?'<b>'+t+'</b>':t;}).join(' ← ')+' ← الصرف'};}
function acts(x){return '<div class="calm-acts"><button type="button" class="calm-go" data-rdr-ok="'+esc(x.id)+'">موافقة</button><button type="button" class="calm-btn quiet" data-rdr-no="'+esc(x.id)+'">رفض</button>'+
  (x.evidence?'<button type="button" class="calm-btn quiet" data-rdr-file="'+esc(x.evidence)+'">صورة الفاتورة</button>':'')+'</div>';}
function inboxHtml(s){var inbox=s.inbox||[];if(!inbox.length)return '<section class="calm-card"><div class="calm-empty">لا توجد طلبات بانتظار موافقتك.</div></section>';
 var x=inbox[0],f=facts(x),first='<section class="calm-note wait"'+cardAttr(x)+'><span class="calm-cir">'+svg('clock')+'</span><h3>'+esc(who(x))+' <em>بانتظار موافقتك</em></h3><div class="calm-amt">'+amt(x.amount)+'</div><p>'+f.line+'<br>'+f.why+'</p>'+
  '<div class="fcl-kv">'+(f.bal?'<div><small>'+f.bal[0]+'</small>'+amt(f.bal[1])+'</div>':'')+(f.steps?'<div><small>الخطوات</small>'+f.steps+'</div>':'')+'</div>'+acts(x)+'</section>';
 if(inbox.length<2)return first;
 return first+'<section class="calm-card"><div class="calm-lh"><h3>التالي <span class="calm-u">'+(inbox.length-1)+'</span></h3></div>'+inbox.slice(1).map(function(x){var f=facts(x);
  return '<div class="calm-row"'+cardAttr(x)+'><h4>'+esc(who(x))+' <span class="calm-word wait">بانتظار موافقتك</span></h4><div class="calm-amt">'+amt(x.amount)+'</div><p>'+f.line+'<br>'+f.why+(f.bal?'<br>'+f.bal[0]+': '+money(f.bal[1])+' ج.م':'')+(f.steps?'<br>'+f.steps:'')+'</p>'+acts(x)+'</div>';}).join('')+'</section>';}
function listHtml(items){return items.length?items.map(function(x){var less=x.approved_amount!=null?'<br><span data-rdr-less>صُرف '+money(x.amount)+' من '+money(x.approved_amount)+' المعتمد، وأُلغي الباقي'+(x.pay_less_note?': '+esc(x.pay_less_note):'')+'</span>':'';
  return '<div class="calm-row" data-rdr-row data-rdr-st="'+esc(x.status)+'" data-rdr-kind="'+esc(x.kind)+'" data-rdr-q="'+esc(cardKey(x))+'"><h4>'+esc(who(x))+' '+word(x.status)+'</h4><div class="calm-amt">'+amt(x.amount)+'</div><p>'+esc(KIND[x.kind]||x.kind)+' · طلبها '+esc(x.by||'')+' · <bdi>'+esc(dt(x.at))+'</bdi>'+(invText(x)?'<br>'+esc(invText(x)):'')+(x.note?'<br>'+esc(x.note):'')+less+'</p></div>';}).join(''):'<div class="calm-empty">لا توجد طلبات.</div>';}
function screenHtml(s,l){var items=(l&&l.items)||[],n=(s.inbox||[]).length,form=d.querySelector('.fc-filters');
 var steps=[['','الكل'],['approved','معتمد، بانتظار الصرف'],['paid','مصروف'],['rejected cancelled','مرفوض / ملغى']].map(function(c,i){var k=items.filter(function(x){return !c[0]||c[0].split(' ').indexOf(x.status)>=0;}).length;return '<button type="button" class="rdr-tile'+(k?'':' zero')+'" data-rdr-step="'+c[0]+'" aria-pressed="'+(i===0)+'"><b>'+k+'</b>'+c[1]+'</button>';}).join('');
 var closed=form&&form.querySelector('[data-fc-status]');
 return '<div class="calm calm-one fcl" dir="rtl" data-fcl data-drw><header class="calm-top">'+ib('back','رجوع','data-rdr-back')+'<div class="fcl-tt"><h2 tabindex="-1" data-fc-heading>طلبات صرف من الدرج</h2><small><span class="fst-path">الحسابات › الصرف والمستحقات</span>'+(closed&&closed.textContent?' · '+esc(closed.textContent):'')+'</small></div>'+
  '<div class="fcl-hx">'+(form&&w.SSMPDPeriodSheet?'<button type="button" class="calm-btn quiet" data-rdr-period>الفترة</button>':'')+ib('re','تحديث','data-rdr-reload')+'<button type="button" class="calm-btn quiet" data-rdr-open="how">شرح</button></div></header>'+
  '<section class="calm-card calm-hero rdr-sum"><small>بانتظار موافقتك</small><b>'+n+' <span class="calm-u">'+(n>=3&&n<=10?'طلبات':'طلب')+'</span></b><p>تُصرف الأموال من درج الموظف الطالب بعد الموافقة فقط</p>'+(l?'<div class="calm-steps f4">'+steps+'</div>':'')+'</section>'+
  inboxHtml(s)+
  '<div class="fcl-bar"><label class="calm-search">'+svg('find')+'<input type="search" data-rdr-search placeholder="ابحث باسم الموظف أو المورد أو السبب…" aria-label="بحث في الطلبات" autocomplete="off"></label><button type="button" class="calm-btn outline" data-rdr-open="filter">'+svg('filter')+'تصفية</button></div>'+
  (l?'<section class="calm-card"><div class="calm-lh"><h3>الطلبات (آخر 30 يومًا) <span class="calm-u" data-rdr-cnt>'+items.length+'</span></h3></div>'+listHtml(items)+'<div data-rdr-old-slot></div></section>':'<div data-rdr-old-slot></div>')+
  dlg('how','شرح','<div class="calm-dlg-b"><p>طلبات الاستقبال للصرف من الدرج:</p><p>السلفة والحافز: موافقة أولى للمدير العام أو السوبر أدمن، وثانية للمدير المالي.</p><p>فاتورة المورد: المحاسب أو المدير المالي. قبل الموافقة سجّل البضاعة بأصنافها في المخزن، والصيانة أو الجهاز من «مصروف أو أصل ثابت» آجلًا على المورد، ويعتمده شخص آخر.</p><p>تُصرف الأموال من درج الموظف الطالب بعد الموافقة فقط.</p></div>')+
  dlg('filter','تصفية','<div class="fcl-mn">'+[['','الكل'],['advance','سلفة'],['incentive','حافز'],['supplier','مورد']].map(function(k,i){return '<button type="button" class="'+(i?'':'on')+'" data-rdr-kindf="'+k[0]+'">'+k[1]+'</button>';}).join('')+'</div>')+'</div>';}
function norm(v){return String(v||'').replace(/[ً-ٰٟـ]/g,'').replace(/[أإآٱ]/g,'ا').replace(/ى/g,'ي').replace(/ة/g,'ه').toLowerCase();}
function applyFilter(box){var q=norm((box.querySelector('[data-rdr-search]')||{}).value||'').trim(),kb=box.querySelector('[data-rdr-kindf].on'),k=kb?kb.getAttribute('data-rdr-kindf'):'',sb=box.querySelector('[data-rdr-step][aria-pressed=true]'),st=sb?sb.getAttribute('data-rdr-step'):'',n=0;
 box.querySelectorAll('[data-rdr-card],[data-rdr-row]').forEach(function(el){var row=el.hasAttribute('data-rdr-row'),ok=(!k||el.getAttribute('data-rdr-kind')===k)&&(!q||norm(el.getAttribute('data-rdr-q')).indexOf(q)>=0)&&(!row||!st||st.split(' ').indexOf(el.getAttribute('data-rdr-st'))>=0);el.hidden=!ok;if(ok&&row)n++;});
 var c=box.querySelector('[data-rdr-cnt]');if(c)c.textContent=n;}
function load(box){box.setAttribute('aria-busy','true');
 return rpc('status',{}).then(function(s){return rpc('list',{from:state.from||null,to:state.to||null}).then(function(l){return [s,l];},function(){return [s,null];});}).then(function(r){var s=r[0]||{},l=r[1];
   box.removeAttribute('aria-busy');box.innerHTML=screenHtml(s,l);box._s=s;wire(box);oldSlot(box);},
  function(e){box.removeAttribute('aria-busy');box.innerHTML='<p class="fc-note">'+esc(e.message||'تعذر التحميل')+'</p>';});}
/* «سداد من الدرج مش مربوط بفاتورة»: the button shows only while there is something to link (accounts only: others get nothing) */
function oldSlot(box){var slot=box.querySelector('[data-rdr-old-slot]');rpc('unlinked',{}).then(function(r){var n=((r&&r.items)||[]).length;if(!n||!slot.isConnected)return;
 slot.innerHTML='<div class="fcl-ft"><button type="button" class="calm-go" data-rdr-old>ربط سداد الدرج غير المربوط بفاتورة <b>('+n+')</b></button></div>';
 slot.querySelector('button').onclick=function(){invoices().then(function(I){I.old({linked:function(){load(box);}});},function(e){toast(e.message,'error');});};},function(){});}
function wire(box){
 var sb=box.querySelector('[data-rdr-search]');if(sb)sb.oninput=function(){applyFilter(box);};
 function shut(x){if(x.open&&x.close)x.close();else x.removeAttribute('open');}
 box.querySelectorAll('[data-rdr-open]').forEach(function(b){b.onclick=function(){var x=box.querySelector('[data-rdr-dlg="'+b.getAttribute('data-rdr-open')+'"]');if(x.showModal)x.showModal();else x.setAttribute('open','');};});
 box.querySelectorAll('[data-rdr-x]').forEach(function(b){b.onclick=function(){shut(b.closest('dialog'));};});
 box.querySelectorAll('[data-rdr-kindf]').forEach(function(b){b.onclick=function(){box.querySelectorAll('[data-rdr-kindf]').forEach(function(x){x.classList.remove('on');});b.classList.add('on');var f=box.querySelector('[data-rdr-open="filter"]');if(f)f.classList.toggle('on',!!b.getAttribute('data-rdr-kindf'));applyFilter(box);shut(b.closest('dialog'));};});
 box.querySelectorAll('[data-rdr-step]').forEach(function(b){b.onclick=function(){box.querySelectorAll('[data-rdr-step]').forEach(function(x){x.setAttribute('aria-pressed',String(x===b));});applyFilter(box);};});
 var bk=box.querySelector('[data-rdr-back]');if(bk)bk.onclick=function(){if(w.SSMPDBackNav)w.SSMPDBackNav.back();else w.history.back();};
 var re=box.querySelector('[data-rdr-reload]');if(re)re.onclick=function(){load(box);};
 var per=box.querySelector('[data-rdr-period]');if(per)per.onclick=function(){w.SSMPDPeriodSheet();};
 box.querySelectorAll('[data-rdr-ok]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-rdr-ok'),x=((box._s||{}).inbox||[]).find(function(y){return y.id===id;});
  if(x&&x.kind==='supplier'){invoices().then(function(I){I.approve(x,{done:function(){toast('تمت الموافقة ✓');load(box);decided();},reject:function(){var no=box.querySelector('[data-rdr-no="'+id+'"]');if(no)no.click();}});},function(e){toast(e.message,'error');});return;}
  b.disabled=true;rpc('review',{id:id,ok:true}).then(function(){toast('تمت الموافقة ✓');load(box);decided();},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-rdr-no]').forEach(function(b){b.onclick=function(){var n=w.prompt('سبب الرفض؟');if(!n||n.trim().length<3)return;b.disabled=true;rpc('review',{id:b.getAttribute('data-rdr-no'),ok:false,note:n.trim()}).then(function(){toast('تم الرفض');load(box);decided();},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-rdr-file]').forEach(function(b){b.onclick=function(){var c=client();if(!c||!c.storage)return;Promise.resolve(c.storage.from(BUCKET).createSignedUrl(b.getAttribute('data-rdr-file'),300)).then(function(r){if(r&&r.data&&r.data.signedUrl)w.open(r.data.signedUrl,'_blank','noopener');else toast('تعذر فتح الفاتورة','error');});};});}
function fill(){var box=d.querySelector('[data-drawer-requests]');if(box)load(box);}
/* 2026-11-29: a decision here refreshes the «طلبات مستنية موافقة» inbox; a decision there refreshes this list (no manual refresh) */
function decided(){try{d.dispatchEvent(new w.CustomEvent('swnw:approval-decided',{detail:{from:'drawer-requests',source:'drawer_request'}}));}catch(_){}}
d.addEventListener('swnw:approval-decided',function(e){if(e&&e.detail&&e.detail.from!=='drawer-requests')fill();});
var prior=w.SSMPDFinanceControls;
if(prior&&prior.panel){w.SSMPDFinanceControls=Object.assign({},prior,{panel:function(tab,dd,h){if(tab!=='drawer-requests')return prior.panel(tab,dd,h);setTimeout(fill,0);return '<div class="rse rdr" data-drawer-requests><p class="rse-note">جاري التحميل…</p></div>';}});}
w.SSMPDDrawerRequests={decorate:decorate,load:load,state:state,_t:{cardHtml:cardHtml,inboxHtml:inboxHtml,listHtml:listHtml,screenHtml:screenHtml,payModal:payModal}};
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
