/* «بيع مستلزمات» من الاستقبال (owner 2026-12-11: sample approved, financial review, «ابدأ»).
   Selling supplies to a patient WITHOUT a service, from «تشغيل اليوم» (tile «بيع مستلزمات» + «⋯» on an arrived patient's card).
   RPC public.clinic_reception_supply_sale (20261211600000), reception 'execute' access, live workspace only:
   - context  → the supplies-map stores, items with a sale price and their stock per store (+ the card's patient);
   - patients → typing search (name / file no / phone);
   - sell     → ONE separate invoice on the patient's file (no doctor order, no visit, so no doctor fee / referral / share moves),
                stock out FEFO from the chosen store, collected later with the normal «تحصيل» (button «حصّل دلوقتي» here);
   - list / return → «مبيعات المستلزمات»: «إرجاع» of the part that is not paid yet, with a reason (stock back to the same lots).
   window.SSMPDSupplySale = {can(), open(c, {appointment}), sales(c, {patient_id})}. */
(function(w,d){'use strict';
if(w.SSMPDSupplySale)return;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n,{hideZero:true});}
function qty(n){return Number(n||0).toLocaleString('en-US',{maximumFractionDigits:3});}
function when(t){if(!t)return '';try{return new Date(t).toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'2-digit',month:'2-digit',hour:'2-digit',minute:'2-digit'});}catch(e){return String(t);}}
function uuid(){return w.crypto&&w.crypto.randomUUID?w.crypto.randomUUID():'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g,function(){return (Math.random()*16|0).toString(16);});}
function rpc(action,ws,payload){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(new Error('تعذر الاتصال'));
 return Promise.resolve(c.rpc('clinic_reception_supply_sale',{p_workspace:ws,p_action:action,p_payload:payload||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function msg(e){return (e&&(e.message||e.hint))||'تعذر تنفيذ الإجراء';}
function toast(t,kind){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(t,kind);}
function rolesOf(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;var list=R&&R.rolesOf?R.rolesOf(a)||[]:[];if(a&&a.role)list=list.concat([a.role]);return list;}
function can(){return rolesOf().some(function(r){return r==='reception'||r==='super_admin'||r==='general_manager';});}

/* the freshest reception context (c.data is a snapshot: after c.load() the new invoice is only in the next one) */
var latest=null;
function install(){var base=w.SSMPDReceptionModules;if(!base){setTimeout(install,150);return;}if(base.__ssSaleWrapped)return;
 var wrapped={};Object.keys(base).forEach(function(k){wrapped[k]=base[k];});
 wrapped.panel=function(section,c){if(c&&c.modal)latest=c;return base.panel?base.panel(section,c):'';};wrapped.__ssSaleWrapped=true;w.SSMPDReceptionModules=wrapped;}
install();

function css(){if(d.getElementById('ss-sale-css'))return;var s=d.createElement('style');s.id='ss-sale-css';s.textContent=
 '.ss-sale{display:grid;gap:10px}.ss-sale label{display:grid;gap:4px}.ss-pat{border:1px solid #D5DEEE;border-radius:12px;padding:8px 10px;display:flex;gap:8px;align-items:center;justify-content:space-between;flex-wrap:wrap}'+
 '.ss-hits{display:grid;gap:4px;max-height:220px;overflow:auto}.ss-hits button{text-align:start}.ss-lines{width:100%;border-collapse:collapse}.ss-lines th,.ss-lines td{padding:4px;border-bottom:1px solid #E6ECF5;text-align:start;vertical-align:middle}'+
 '.ss-lines input[type=number]{width:80px}.ss-lines select{min-width:160px;max-width:100%}.ss-total{font-weight:700;font-size:1.05em}.ss-bad{color:#B42318}.ss-ok{color:#067647}.ss-note{color:#475467;font-size:.92em}'+
 '.ss-check{display:flex!important;gap:8px;align-items:center}.ss-sale-row{border:1px solid #D5DEEE;border-radius:12px;padding:8px 10px;display:grid;gap:6px}.ss-ret{display:grid;gap:6px;border-top:1px dashed #D5DEEE;padding-top:6px}'+
 '@media (max-width:640px){.ss-lines thead{display:none}.ss-lines tr{display:grid;grid-template-columns:1fr 1fr;gap:4px;border-bottom:1px solid #E6ECF5;padding:6px 0}.ss-lines td{border:0}.ss-lines td:first-child{grid-column:1/-1}}';
 d.head.appendChild(s);}

/* ── «بيع مستلزمات» ── */
function open(c,o){o=o||{};c=c||latest;
 if(!can()){toast('بيع المستلزمات للاستقبال والإدارة بس','error');return null;}
 if(!c||!c.modal||!c.workspace){toast('افتح «تشغيل اليوم» الأول','error');return null;}
 if(c.sandbox||(c.data&&c.data.workspace&&c.data.workspace.mode&&c.data.workspace.mode!=='live')){toast('بيع المستلزمات في المساحة الفعلية بس','error');return null;}
 css();var appt=o.appointment||null,st={ctx:null,patient:null,lines:[],hits:[],q:'',seq:0};
 var m=c.modal('بيع مستلزمات','<div class="ss-sale" data-ss-root><p>جاري التحميل…</p></div>',save,done,{ok:'بيع وأضف للفاتورة',cancel:'إلغاء'});
 if(!m)return null;
 var root=m.querySelector('[data-ss-root]'),status=m.querySelector('[data-rx-status]'),submit=m.querySelector('[type="submit"]');submit.disabled=true;
 function say(t,bad){status.textContent=t||'';status.className=bad?'ss-bad':'';}
 rpc('context',c.workspace,appt?{appointment_id:appt.id}:{}).then(function(r){st.ctx=r||{};st.patient=r&&r.patient||null;
  if(!(st.ctx.locations||[]).length){root.innerHTML='<p class="ss-bad" data-ss-empty>مفيش مخزن مستلزمات متاح للاستقبال. اطلب من الإدارة تحدد مخازن صرف المستلزمات.</p>';return;}
  st.lines=[{item_id:'',quantity:'1'}];draw();submit.disabled=false;}).catch(function(e){root.innerHTML='';say(msg(e),true);});
 function loc(){var el=root.querySelector('[data-ss-loc]');return el?el.value:'';}
 function item(id){return (st.ctx.items||[]).find(function(i){return i.id===id;});}
 function avail(it,l){return Number(((it&&it.stock)||{})[l]||0);}
 /* request #6: no hunting between stores. Open on the store last sold from (this device) or the one with the most items in stock — never an empty one;
    an item that is in another store stays selectable and moves the store for the user (or says why it cannot). */
 var lsKey='ssmpd_supply_sale_loc_'+c.workspace;
 function inStock(l){return (st.ctx.items||[]).filter(function(t){return avail(t,l)>0;}).length;}
 function bestLoc(){var best='',top=0;(st.ctx.locations||[]).forEach(function(l){var n=inStock(l.id);if(n>top){top=n;best=l.id;}});return best||((st.ctx.locations||[])[0]||{}).id||'';}
 function startLoc(){var last='';try{last=w.localStorage.getItem(lsKey)||'';}catch(e){}
  var ok=last&&(st.ctx.locations||[]).some(function(l){return l.id===last;})&&inStock(last)>0;return ok?last:bestLoc();}
 function storesWith(t,except){return (st.ctx.locations||[]).filter(function(x){return x.id!==except&&avail(t,x.id)>0;});}
 function names(a){return a.map(function(x){return '«'+x.name+'»';}).join('، ');}
 /* the user picked item i: if it is not in the chosen store, move the store when the rest of the basket is there too, else explain */
 function autoStore(i){var it=item(st.lines[i].item_id);st.hint='';if(!it)return;var l=loc();if(avail(it,l)>0)return;
  var cands=storesWith(it,l);if(!cands.length)return;
  var others=st.lines.filter(function(x,k){return k!==i&&x.item_id;}).map(function(x){return item(x.item_id);}).filter(Boolean);
  var ok=cands.filter(function(x){return others.every(function(o){return avail(o,x.id)>0;});})[0];
  if(ok){var sel=root.querySelector('[data-ss-loc]');if(sel)sel.value=ok.id;st.hint='تم تغيير المخزن إلى «'+ok.name+'» لأن الصنف موجود فيه.';}
  else st.hint='الصنف «'+it.name+'» موجود في '+names(cands)+' ولا يمكن بيعه مع باقي الأصناف في عملية واحدة؛ يُباع في عملية منفصلة.';}
 function total(){return st.lines.reduce(function(a,x){var it=item(x.item_id);return a+(it?Math.round(Number(x.quantity||0)*Number(it.sale_price)*100)/100:0);},0);}
 function patientHtml(){
  if(st.patient)return '<div class="ss-pat" data-ss-patient><span><strong>'+esc(st.patient.name)+'</strong> — ملف <bdi dir="ltr">'+esc(st.patient.file_no)+'</bdi></span>'+
   (appt?'':'<button type="button" class="btn" data-ss-change>تغيير المريض</button>')+'</div>';
  return '<label>المريض<input type="search" data-ss-q placeholder="اسم المريض أو رقم ملفه أو تليفونه" autocomplete="off" value="'+esc(st.q)+'"></label><div class="ss-hits" data-ss-hits>'+
   st.hits.map(function(p){return '<button type="button" class="btn" data-ss-pick="'+esc(p.id)+'">'+esc(p.name)+' — ملف <bdi dir="ltr">'+esc(p.file_no)+'</bdi>'+(p.phone?' · <bdi dir="ltr">'+esc(p.phone)+'</bdi>':'')+'</button>';}).join('')+'</div>';}
 function linesHtml(){var l=loc()||startLoc();
  return st.lines.map(function(x,i){var it=item(x.item_id),price=it?Number(it.sale_price):0,a=it?avail(it,l):null;
   return '<tr data-ss-line="'+i+'"><td><select data-ss-item required aria-label="الصنف"><option value="">اختار الصنف</option>'+(st.ctx.items||[]).map(function(t){var n=avail(t,l);
     return '<option value="'+esc(t.id)+'"'+(t.id===x.item_id?' selected':'')+(n>0||storesWith(t,l).length||t.id===x.item_id?'':' disabled')+'>'+esc(t.name)+' — '+money(t.sale_price)+' ج.م'+(n>0?'':storesWith(t,l).length?' — موجود في '+names(storesWith(t,l)):' (غير متوفر في أي مخزن)')+'</option>';}).join('')+'</select></td>'+
    '<td><input type="number" data-ss-qty min="0.001" step="0.001" inputmode="decimal" required value="'+esc(x.quantity)+'" aria-label="الكمية"></td>'+
    '<td dir="ltr">'+(it?money(price):'—')+'</td><td dir="ltr" data-ss-amount>'+(it?money(Math.round(Number(x.quantity||0)*price*100)/100):'—')+'</td>'+
    '<td dir="ltr"'+(it&&Number(x.quantity)>a?' class="ss-bad"':'')+'>'+(it?qty(a):'—')+'</td>'+
    '<td>'+(st.lines.length>1?'<button type="button" class="btn" data-ss-drop="'+i+'" aria-label="شيل الصنف">شيل</button>':'')+'</td></tr>';}).join('');}
 function draw(){var keepLoc=loc()||startLoc(),note=(root.querySelector('[data-ss-note]')||{}).value||'',ok=!!(root.querySelector('[data-ss-ok]')||{}).checked;
  var locs=st.ctx.locations||[];
  root.innerHTML=patientHtml()+
   '<label>المخزن اللي هيتصرف منه<select data-ss-loc required>'+locs.map(function(l){return '<option value="'+esc(l.id)+'"'+(l.id===keepLoc?' selected':'')+'>'+esc(l.name)+'</option>';}).join('')+'</select></label><p class="ss-note" data-ss-hint role="status">'+esc(st.hint||'')+'</p>'+
   '<table class="ss-lines"><thead><tr><th>الصنف</th><th>الكمية</th><th>سعر الوحدة</th><th>الإجمالي</th><th>المتاح</th><th></th></tr></thead><tbody data-ss-lines>'+linesHtml()+'</tbody></table>'+
   '<div><button type="button" class="btn" data-ss-add>+ صنف تاني</button></div>'+
   '<p class="ss-total" data-ss-total>الإجمالي على فاتورة المستلزمات: <bdi dir="ltr">'+money(total())+'</bdi> ج.م</p>'+
   '<p class="ss-note">بتتعمل فاتورة لوحدها على ملف المريض (من غير دكتور ولا خدمة) وتتحصّل من «تحصيل» العادي.</p>'+
   '<label>ملاحظة (اختياري)<input data-ss-note maxlength="300" value="'+esc(note)+'"></label>'+
   '<label class="ss-check"><input type="checkbox" data-ss-ok required'+(ok?' checked':'')+'> المريض وافق على السعر</label>'+
   '<div><button type="button" class="btn" data-ss-history>مبيعات المستلزمات وإرجاع</button></div>';
  wire();}
 function wire(){
  var q=root.querySelector('[data-ss-q]');
  if(q){q.oninput=function(){st.q=q.value;var v=q.value.trim(),n=++st.seq;if(v.length<2){st.hits=[];paintHits();return;}
    setTimeout(function(){if(n!==st.seq)return;rpc('patients',c.workspace,{q:v}).then(function(r){if(n!==st.seq)return;st.hits=r||[];paintHits();if(!st.hits.length)say('مفيش مريض بالبحث ده');else say('');}).catch(function(e){say(msg(e),true);});},250);};
   if(!st.patient)setTimeout(function(){if(q.isConnected)q.focus();},0);}
  wireHits();
  var ch=root.querySelector('[data-ss-change]');if(ch)ch.onclick=function(){st.patient=null;st.hits=[];st.q='';draw();};
  root.querySelector('[data-ss-loc]').onchange=function(){st.hint='';paintLines();};
  root.querySelector('[data-ss-add]').onclick=function(){st.lines.push({item_id:'',quantity:'1'});paintLines();};
  root.querySelector('[data-ss-history]').onclick=function(){var ctxNow=c,pid=st.patient&&st.patient.id;m.querySelector('[data-rx-cancel]').click();setTimeout(function(){sales(ctxNow,{patient_id:pid});},0);};
  wireLines();}
 function paintHits(){var box=root.querySelector('[data-ss-hits]');if(!box)return;box.innerHTML=st.hits.map(function(p){return '<button type="button" class="btn" data-ss-pick="'+esc(p.id)+'">'+esc(p.name)+' — ملف <bdi dir="ltr">'+esc(p.file_no)+'</bdi>'+(p.phone?' · <bdi dir="ltr">'+esc(p.phone)+'</bdi>':'')+'</button>';}).join('');wireHits();}
 function wireHits(){root.querySelectorAll('[data-ss-pick]').forEach(function(b){b.onclick=function(){st.patient=st.hits.find(function(p){return p.id===b.dataset.ssPick;})||null;say('');draw();};});}
 function paintLines(){var hn=root.querySelector('[data-ss-hint]');if(hn)hn.textContent=st.hint||'';var tb=root.querySelector('[data-ss-lines]');tb.innerHTML=linesHtml();root.querySelector('[data-ss-total]').innerHTML='الإجمالي على فاتورة المستلزمات: <bdi dir="ltr">'+money(total())+'</bdi> ج.م';wireLines();}
 function wireLines(){root.querySelectorAll('[data-ss-line]').forEach(function(tr){var i=Number(tr.dataset.ssLine);
  tr.querySelector('[data-ss-item]').onchange=function(e){st.lines[i].item_id=e.target.value;autoStore(i);paintLines();};
  tr.querySelector('[data-ss-qty]').oninput=function(e){st.lines[i].quantity=e.target.value;var it=item(st.lines[i].item_id);
   tr.querySelector('[data-ss-amount]').textContent=it?money(Math.round(Number(e.target.value||0)*Number(it.sale_price)*100)/100):'—';
   root.querySelector('[data-ss-total]').innerHTML='الإجمالي على فاتورة المستلزمات: <bdi dir="ltr">'+money(total())+'</bdi> ج.م';};
  var dr=tr.querySelector('[data-ss-drop]');if(dr)dr.onclick=function(){st.lines.splice(i,1);paintLines();};});}
 function save(values,key){
  if(!st.ctx)return Promise.reject(new Error('استنى لحد ما الشباك يحمّل'));
  if(!st.patient)return Promise.reject(new Error('اختار المريض الأول'));
  var l=loc(),lines=st.lines.filter(function(x){return x.item_id;});
  if(!lines.length)return Promise.reject(new Error('اختار صنف واحد على الأقل'));
  var seen={};for(var i=0;i<lines.length;i++){var it=item(lines[i].item_id);if(seen[it.id])return Promise.reject(new Error('الصنف «'+it.name+'» متكرر — زوّد الكمية بدل ما تكرره'));seen[it.id]=1;
   if(!(Number(lines[i].quantity)>0))return Promise.reject(new Error('اكتب كمية «'+it.name+'»'));
   if(Number(lines[i].quantity)>avail(it,l))return Promise.reject(new Error('رصيد «'+it.name+'» في المخزن ده '+qty(avail(it,l))+' بس'));}
  try{w.localStorage.setItem(lsKey,l);}catch(e){}
  return rpc('sell',c.workspace,{token:key,patient_id:st.patient.id,location_id:l,patient_confirmed:!!(root.querySelector('[data-ss-ok]')||{}).checked,
   appointment_id:appt?appt.id:null,note:((root.querySelector('[data-ss-note]')||{}).value||'').trim(),
   lines:lines.map(function(x){return {item_id:x.item_id,quantity:String(x.quantity),sale_price:String(item(x.item_id).sale_price)};})}).catch(function(e){throw new Error(msg(e));});}
 function done(sale){return result(c,sale);}
 return m;}

/* after the sale: the invoice and «حصّل دلوقتي» */
function result(c,sale){
 var canCollect=can();
 var m=c.modal('اتباع ✓','<div class="ss-sale" data-ss-result><p class="ss-ok">اتعملت فاتورة مستلزمات رقم <bdi dir="ltr">'+esc(sale.invoice_no)+'</bdi> على ملف '+esc(sale.patient)+' بـ <bdi dir="ltr">'+money(sale.amount)+'</bdi> ج.م.</p>'+
  '<ul>'+(sale.lines||[]).map(function(x){return '<li>'+esc(x.item)+' × <bdi dir="ltr">'+qty(x.quantity)+'</bdi> = <bdi dir="ltr">'+money(x.amount)+'</bdi> ج.م</li>';}).join('')+'</ul>'+
  '<p class="ss-note">لسه متحصّلتش. ممكن تحصّلها دلوقتي أو بعدين من «تحصيل».</p></div>',
  function(){return Promise.resolve(true);},function(){return collect(c,sale);},{ok:canCollect?'حصّل دلوقتي':'تمام',cancel:'إغلاق'});
 if(m)m.querySelector('[data-rx-cancel]').addEventListener('click',function(){if(c.load)c.load();});
 return m;}
function collect(c,sale){
 return Promise.resolve(c.load?c.load():null).catch(function(){}).then(function(){
  var cx=latest||c,M=w.SSMPDReceptionModules,known=cx&&cx.data&&(cx.data.invoices||[]).some(function(x){return x.id===sale.invoice_id;});
  if(known&&M&&M.act){if(w.SSMPDCollectVisit)w.SSMPDCollectVisit.pending=null;if(M.act('collect-invoice',sale.invoice_id,cx))return;}
  toast('الفاتورة رقم '+sale.invoice_no+' اتعملت — حصّلها من «تحصيل» في ملف المريض','error');});}

/* ── «مبيعات المستلزمات» + «إرجاع» (the part that is not paid yet) ── */
function sales(c,o){o=o||{};c=c||latest;
 if(!c||!c.modal||!c.workspace){toast('افتح «تشغيل اليوم» الأول','error');return null;}
 css();var st={rows:null,open:null,busy:false};
 var m=c.modal(o.patient_id?'مبيعات المستلزمات للمريض':'مبيعات المستلزمات النهارده','<div class="ss-sale" data-ss-list><p>جاري التحميل…</p></div>',function(){return Promise.resolve();},function(){});
 if(!m)return null;m.querySelector('[type="submit"]').hidden=true;var cancel=m.querySelector('[data-rx-cancel]');cancel.textContent='إغلاق';
 cancel.addEventListener('click',function(){if(c.load)c.load();});
 var root=m.querySelector('[data-ss-list]'),status=m.querySelector('[data-rx-status]');
 function say(t,bad){status.textContent=t||'';status.className=bad?'ss-bad':'ss-ok';}
 function load(){return rpc('list',c.workspace,o.patient_id?{patient_id:o.patient_id}:{}).then(function(r){st.rows=r||[];draw();}).catch(function(e){root.innerHTML='';say(msg(e),true);});}
 function left(x){return Number(x.quantity)-Number(x.returned_qty||0);}
 function draw(){
  if(!st.rows.length){root.innerHTML='<p data-ss-none>مفيش بيع مستلزمات '+(o.patient_id?'على المريض ده':'النهارده')+'.</p>';return;}
  root.innerHTML=st.rows.map(function(s){var due=Number(s.due);
   return '<section class="ss-sale-row" data-ss-sale="'+esc(s.id)+'"><div><strong>'+esc(s.patient)+'</strong> — ملف <bdi dir="ltr">'+esc(s.file_no)+'</bdi> · فاتورة <bdi dir="ltr">'+esc(s.invoice_no)+'</bdi> · '+esc(when(s.created_at))+' · '+esc(s.by||'')+'</div>'+
    '<div>الفاتورة <bdi dir="ltr">'+money(s.amount)+'</bdi> ج.م — الباقي عليها <bdi dir="ltr">'+money(due)+'</bdi> ج.م · '+esc(s.location||'')+'</div>'+
    (s.lines||[]).map(function(x){var can2=left(x)>0&&due>0;
     return '<div data-ss-line-row="'+esc(x.id)+'">'+esc(x.item)+' × <bdi dir="ltr">'+qty(x.quantity)+'</bdi> = <bdi dir="ltr">'+money(x.amount)+'</bdi> ج.م'+
      (Number(x.returned_qty)>0?' <span class="ss-note">(اترجع <bdi dir="ltr">'+qty(x.returned_qty)+'</bdi>)</span>':'')+
      (can2?' <button type="button" class="btn" data-ss-return="'+esc(x.id)+'">إرجاع</button>':'')+
      (st.open===x.id?retForm(x,due):'')+'</div>';}).join('')+
    (due<=0?'<p class="ss-note">الفاتورة اتدفعت — المرتجع بعد الدفع من «إشعار دائن / استرداد» في الحسابات.</p>':'')+'</section>';}).join('');
  wire();}
 function retForm(x,due){return '<div class="ss-ret" data-ss-ret-form><label>الكمية اللي هترجع (لحد <bdi dir="ltr">'+qty(left(x))+'</bdi>)<input type="number" data-ss-ret-qty min="0.001" step="0.001" max="'+esc(left(x))+'" value="'+esc(left(x))+'"></label>'+
  '<label>السبب<input data-ss-ret-reason maxlength="300" placeholder="ليه اترجع؟"></label><p class="ss-note">بيرجع للمخزن نفسه وبيتخصم من الفاتورة — للجزء اللي لسه متدفعش بس (<bdi dir="ltr">'+money(due)+'</bdi> ج.م).</p>'+
  '<div><button type="button" class="btn btn-primary" data-ss-ret-go>رجّع وخصم من الفاتورة</button> <button type="button" class="btn" data-ss-ret-close>رجوع</button></div></div>';}
 function wire(){
  root.querySelectorAll('[data-ss-return]').forEach(function(b){b.onclick=function(){st.open=b.dataset.ssReturn;say('');draw();var r=root.querySelector('[data-ss-ret-reason]');if(r)r.focus();};});
  var cl=root.querySelector('[data-ss-ret-close]');if(cl)cl.onclick=function(){st.open=null;draw();};
  var go=root.querySelector('[data-ss-ret-go]');if(go)go.onclick=function(){if(st.busy)return;
   var qn=root.querySelector('[data-ss-ret-qty]').value,reason=root.querySelector('[data-ss-ret-reason]').value.trim();
   if(!(Number(qn)>0))return say('اكتب الكمية',true);if(reason.length<3)return say('اكتب سبب المرتجع',true);
   st.busy=true;go.disabled=true;rpc('return',c.workspace,{token:uuid(),line_id:st.open,quantity:String(qn),reason:reason}).then(function(r){
    st.open=null;say('اترجع — الفاتورة بقت '+money(r&&r.amount)+' ج.م');return load();}).catch(function(e){say(msg(e),true);}).then(function(){st.busy=false;if(go.isConnected)go.disabled=false;});};}
 load();return m;}

w.SSMPDSupplySale={can:can,open:open,sales:sales};
})(window,document);
