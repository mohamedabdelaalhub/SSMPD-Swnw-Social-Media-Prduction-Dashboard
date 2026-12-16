/* «اشترينا من برا» — urgent purchase from an outside pharmacy (owner «طبّق» 2026-12-02, mockup docs/ui-references/mockups/pharmacy-buy.html;
   approval limit 500, «من جيب الموظف» stays). Server: public.clinic_reception_pharmacy_buy / clinic_reception_pharmacy_review
   (20261202130000).
   * Execute window (reception-services.js «تنفيذ»): SSMPDPharmacyBuy.attach(root, context, order) adds «🛒 اشترينا من برا (صيدلية)»
     (live workspace only). It opens «شراء من صيدلية خارجية» (✕ + «إلغاء»): item (type to search the store items, or a new name →
     temporary item), quantity, unit, actual buy price, sale price shown, store, pharmacy (previous names), paid from (my drawer / main
     treasury later / my pocket), invoice photo (the shared upload box; «من غير فاتورة» needs a reason). «سجّل الشراء وكمّل التنفيذ»
     records money + stock in ONE call, then puts the item line (item, quantity) into the open execute form so «تنفيذ» consumes it.
   * Finance review tab «مصروفات الورديات»: a «مشتريات الصيدليات» section (approve / reject with reason / fix a temporary item /
     monthly report by item / approval limit). */
(function(w,d){'use strict';
var BUCKET='shift-expense-receipts',PH_KEY='swnw-pharmacy-names';
var PAID=[['drawer','درج ورديتي (صرف من الدرج)'],['supplier','الخزنة الرئيسية — يتدفع للصيدلية بعدين'],['employee','من جيبي — يترد لي']];
var PAID_SHORT={drawer:'درج الوردية',supplier:'الخزنة الرئيسية (للصيدلية)',employee:'من جيب الموظف'};
var STATUS={posted:['مستني مراجعة','w'],needs_approval:['محتاج موافقة','need'],approved:['اتراجع ✓','ok'],rejected:['مرفوض','bad']};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function dt(iso){try{return new Date(iso).toLocaleString('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'});}catch(_){return '';}}
function latin(s){return String(s==null?'':s).replace(/[٠-٩]/g,function(c){return String(c.charCodeAt(0)-1632);}).replace(/[۰-۹]/g,function(c){return String(c.charCodeAt(0)-1776);});}
function norm(s){return latin(s).toLowerCase().replace(/[ً-ْـ]/g,'').replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/\s+/g,' ').trim();}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function rpc(n,a){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc(n,a)).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function uuid(){if(w.crypto&&w.crypto.randomUUID)return w.crypto.randomUUID();return 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g,function(){return (Math.random()*16|0).toString(16);});}
function names(){try{var x=JSON.parse(w.localStorage.getItem(PH_KEY)||'[]');return Array.isArray(x)?x.filter(function(s){return typeof s==='string';}).slice(0,20):[];}catch(_){return [];}}
function remember(n){try{var l=names().filter(function(x){return norm(x)!==norm(n);});l.unshift(n);w.localStorage.setItem(PH_KEY,JSON.stringify(l.slice(0,20)));}catch(_){}}
async function upload(file){var c=client();if(!c||!c.storage)throw new Error('تعذر رفع الفاتورة');if(!file||!file.size)throw new Error('صوّر فاتورة الصيدلية الأول');if(file.size>8*1024*1024)throw new Error('الصورة أكبر من 8 ميجا');
 var u=c.auth&&c.auth.getUser?await c.auth.getUser():null,uid=u&&u.data&&u.data.user&&u.data.user.id;if(!uid)throw new Error('سجل الدخول تاني');
 var ext=(String(file.name||'').split('.').pop()||'jpg').toLowerCase().replace(/[^a-z0-9]/g,'').slice(0,5)||'jpg',path=uid+'/'+((w.SSMPDUploadBox&&w.SSMPDUploadBox.key(file))||Date.now()+'-'+Math.random().toString(36).slice(2,8)+'.'+ext);
 var r=await c.storage.from(BUCKET).upload(path,file,{upsert:false,contentType:file.type||undefined});if(r&&r.error)throw r.error;return path;}
function live(c){return !!(c&&c.workspace&&c.data&&c.data.workspace&&c.data.workspace.mode==='live');}

/* ---------- execute window: the button ---------- */
function attach(root,c,o){if(!root||root.__phb||!live(c)||!o)return;var form=root.querySelector('form');if(!form)return;root.__phb=true;
 var b=d.createElement('button');b.type='button';b.className='btn phb-open';b.setAttribute('data-phb-open','');b.textContent='🛒 اشترينا من برا (صيدلية)';
 b.title='الصنف مش موجود أو خلص؟ سجّل الشراء من الصيدلية والسيستم يستلمه في المخزن ويصرفه على المريض';
 b.onclick=function(){open(root,c,o);};
 var add=root.querySelector('[data-rx-add]');if(add&&add.parentNode)add.parentNode.appendChild(b);else form.insertBefore(b,form.querySelector('footer'));}

/* ---------- the purchase window ---------- */
function items(c){return ((c.data&&c.data.items)||[]).filter(function(i){return i&&i.id&&i.name&&i.active!==false;});}
function locations(c){return ((c.data&&c.data.locations)||[]).filter(function(l){return l&&l.id;});}
function photoBox(){return w.SSMPDUploadBox?w.SSMPDUploadBox.html({name:'receipt',req:true,accept:'image/*,application/pdf',kind:'pharmacy',label:'صورة فاتورة الصيدلية (إجباري)',take:'📷 صوّر الفاتورة',wrap:'data-phb-up data-ub-max="8388608" data-ub-need="صوّر فاتورة الصيدلية الأول"'}):
 '<label class="phb-wide" data-phb-up>📷 صورة فاتورة الصيدلية (إجباري)<input type="file" name="receipt" accept="image/*,application/pdf" capture="environment" required></label>';}
/* «اعتماد صرف» (owner 2026-12-14, mig 20261214230000): paid from the drawer above the person's threshold (1000 for a cashier, 0 for the financial
   manager / accountant) the stock is recorded at once but the drawer money waits for the financial manager / management's approval */
var SPEND_THR=null;function loadThr(cb){if(SPEND_THR!=null){cb();return;}rpc('clinic_finance_spend_approval',{p_action:'settings',p:{}}).then(function(r){if(r&&r.my_threshold!=null)SPEND_THR=+r.my_threshold;cb();},function(){});}
function open(root,c,o){if(d.querySelector('.phb-modal'))return null;
 var execLoc=root.querySelector('[name="location_id"]'),loc0=execLoc&&execLoc.value||'',key=uuid(),picked=null,busy=false;
 var ov=d.createElement('div');ov.className='phb-modal';
 ov.innerHTML='<section class="phb-box" role="dialog" aria-modal="true" aria-labelledby="phb-title"><header class="phb-head"><h3 id="phb-title">🛒 شراء من صيدلية خارجية</h3><button type="button" class="phb-x" data-phb-close aria-label="إغلاق">✕</button></header>'+
  '<form class="phb-form" novalidate><p class="phb-intro phb-wide">الصنف مش موجود أو خلص والمريض قدامك؟ سجّل اللي اشتريته هنا: السيستم بيسجّل الفلوس ويستلم الصنف في المخزن ويحطه في التنفيذ — والمخزن والحسابات يراجعوا بعدين.</p>'+
  '<div class="phb-wide phb-pick"><label>الصنف (اختار لو موجود أو اكتب اسمه)<input name="item_q" autocomplete="off" required minlength="2" maxlength="180" placeholder="اكتب أول حروف الصنف…" data-phb-q></label>'+
  '<div class="phb-sug" data-phb-sug role="listbox" aria-label="أصناف المخزن" hidden></div><p class="phb-hint" data-phb-itemnote></p></div>'+
  '<label>الكمية<input name="quantity" type="number" min="0.001" step="0.001" inputmode="decimal" required value="1"></label>'+
  '<label>الوحدة<input name="unit" maxlength="40" required placeholder="أمبول / علبة / قطعة" data-phb-unit></label>'+
  '<label>سعر الشراء الفعلي (للوحدة)<input name="unit_cost" type="number" min="0.01" step="0.01" inputmode="decimal" required></label>'+
  '<div class="phb-sale"><span>سعر البيع للمريض</span><b data-phb-sale>—</b></div>'+
  '<label class="phb-wide">مخزن الاستلام والصرف<select name="location_id" required data-ss-off><option value="">اختار المخزن</option>'+locations(c).map(function(l){return '<option value="'+esc(l.id)+'"'+(l.id===loc0?' selected':'')+'>'+esc(l.name)+'</option>';}).join('')+'</select></label>'+
  '<label class="phb-wide">الصيدلية<input name="pharmacy" list="phb-pharmacies" required minlength="2" maxlength="120" placeholder="اكتب أو اختار من اللي قبل كده" autocomplete="off"></label>'+
  '<datalist id="phb-pharmacies">'+names().map(function(n){return '<option value="'+esc(n)+'">';}).join('')+'</datalist>'+
  '<label class="phb-wide">اتدفع منين؟<select name="paid_from" required data-ss-off>'+PAID.map(function(p){return '<option value="'+p[0]+'">'+esc(p[1])+'</option>';}).join('')+'</select></label>'+
  '<div class="phb-wide" data-phb-photo>'+photoBox()+'</div>'+
  '<label class="phb-wide phb-chk"><input type="checkbox" name="no_receipt" value="1"> الصيدلية ما ادتناش فاتورة (اكتب السبب)</label>'+
  '<label class="phb-wide">ملاحظة / السبب<input name="note" maxlength="300" placeholder="مثلاً: الصنف خلص من فرعي مستلزمات تمريض" data-phb-note></label>'+
  '<p class="phb-total phb-wide" data-phb-total></p><p class="phb-err phb-wide" role="status" data-phb-status></p>'+
  '<footer class="phb-foot phb-wide"><button class="btn btn-primary" type="submit" data-phb-save>سجّل الشراء وكمّل التنفيذ</button><button class="btn" type="button" data-phb-cancel>إلغاء</button></footer></form></section>';
 d.body.appendChild(ov);var f=ov.querySelector('form'),q=f.elements.item_q,sug=ov.querySelector('[data-phb-sug]'),st=ov.querySelector('[data-phb-status]'),prev=d.activeElement;
 function close(){if(busy)return;ov.remove();if(prev&&prev.isConnected&&prev.focus)prev.focus();}
 ov.querySelector('[data-phb-close]').onclick=close;ov.querySelector('[data-phb-cancel]').onclick=close;
 ov.addEventListener('keydown',function(e){if(e.key==='Escape'){e.preventDefault();close();}});
 ov.addEventListener('click',function(e){if(e.target===ov)close();});
 var ub=ov.querySelector('[data-phb-up][data-ub]');if(ub&&w.SSMPDUploadBox){ub.__ubMeta=function(){return {label:(picked&&picked.name)||q.value||'',amount:String((+f.elements.quantity.value||0)*(+f.elements.unit_cost.value||0)||'')};};w.SSMPDUploadBox.bind(ub);}
 function paintItem(){var note=ov.querySelector('[data-phb-itemnote]'),sale=ov.querySelector('[data-phb-sale]'),unit=f.elements.unit;
  if(picked){unit.value=picked.unit||unit.value;unit.readOnly=true;sale.textContent=money(picked.sale_price)+' ج.م للوحدة'+(picked.patient_billable===false?' — في سعر الخدمة':'');note.textContent='✓ صنف من المخزن: '+picked.name;note.className='phb-hint ok';}
  else{unit.readOnly=false;sale.textContent='سعر الشراء + هامش الربح — بيتحسب مع الحفظ';note.textContent=q.value.trim().length>=2?'صنف جديد — هيتسجّل «صنف مؤقت» والمخزن يثبّته بعدين، والشغل ما بيقفش.':'';note.className='phb-hint';}
  total();}
 function total(){var t=(+f.elements.quantity.value||0)*(+f.elements.unit_cost.value||0),el=ov.querySelector('[data-phb-total]');
  el.innerHTML=t>0?'الإجمالي <b dir="ltr">'+money(Math.round(t*100)/100)+'</b> ج.م'+(t>500?' — <span class="phb-warn">فوق 500 ج.م: هيتسجّل ومحتاج موافقة</span>':'')+
   (f.elements.paid_from.value==='drawer'&&SPEND_THR!=null&&t>SPEND_THR?'<br><span class="phb-warn" data-phb-spend-wait>'+(SPEND_THR===0?'أي صرف من الدرج':'أكتر من '+money(SPEND_THR)+' ج.م من الدرج')+' محتاج اعتماد صرف — الصنف بيتسجّل دلوقتي، بس الفلوس ما تطلعش من الدرج غير بعد موافقة المدير المالي أو الإدارة.</span>':''):'';}
 function suggest(){var t=norm(q.value);picked=null;if(t.length<1){sug.hidden=true;sug.innerHTML='';paintItem();return;}
  var list=items(c).filter(function(i){return norm(i.name).indexOf(t)>=0||norm(i.code||'').indexOf(t)>=0;}).slice(0,8);
  var exact=items(c).filter(function(i){return norm(i.name)===t;})[0];if(exact)picked=exact;
  sug.innerHTML=list.map(function(i){return '<button type="button" role="option" data-phb-item="'+esc(i.id)+'"><b>'+esc(i.name)+'</b><small>'+esc(i.unit||'')+' · '+money(i.sale_price)+' ج.م</small></button>';}).join('')||'<p class="phb-none">مش في المخزن — هيتسجّل «صنف مؤقت» بالاسم ده</p>';
  sug.hidden=false;sug.querySelectorAll('[data-phb-item]').forEach(function(btn){btn.onclick=function(){var it=items(c).filter(function(i){return i.id===btn.getAttribute('data-phb-item');})[0];if(!it)return;picked=it;q.value=it.name;sug.hidden=true;paintItem();};});paintItem();}
 q.addEventListener('input',suggest);
 f.elements.quantity.addEventListener('input',total);f.elements.unit_cost.addEventListener('input',total);f.elements.paid_from.addEventListener('change',total);loadThr(total);
 var nr=f.elements.no_receipt;nr.addEventListener('change',function(){var on=nr.checked,box=ov.querySelector('[data-phb-photo]'),inp=box.querySelector('input[name=receipt]'),note=f.elements.note;
  box.hidden=on;if(inp){inp.required=!on;inp.disabled=on;}note.required=on;note.placeholder=on?'ليه مفيش فاتورة؟ (5 حروف على الأقل)':'مثلاً: الصنف خلص من فرعي مستلزمات تمريض';});
 f.addEventListener('submit',async function(e){e.preventDefault();if(busy)return;st.textContent='';
  var v=f.elements,qty=+latin(v.quantity.value),cost=+latin(v.unit_cost.value),ph=String(v.pharmacy.value||'').trim(),name=String(q.value||'').trim(),noRc=nr.checked,note=String(v.note.value||'').trim();
  var bad=!picked&&name.length<2?[q,'اكتب اسم الصنف أو اختاره من القايمة']:!(qty>0)?[v.quantity,'اكتب الكمية']:!picked&&!String(v.unit.value||'').trim()?[v.unit,'اكتب الوحدة']:
   !(cost>0)?[v.unit_cost,'اكتب سعر الشراء الفعلي']:!v.location_id.value?[v.location_id,'اختار المخزن']:ph.length<2?[v.pharmacy,'اكتب اسم الصيدلية']:
   noRc&&note.length<5?[v.note,'اكتب ليه مفيش فاتورة (5 حروف على الأقل)']:null;
  var file=!noRc&&v.receipt&&v.receipt.files&&v.receipt.files[0];if(!bad&&!noRc&&!file)bad=[v.receipt,'صوّر فاتورة الصيدلية الأول'];
  if(bad){st.textContent=bad[1];st.className='phb-err phb-wide';if(bad[0]&&bad[0].focus)try{bad[0].focus();}catch(_){}return;}
  busy=true;ov.querySelectorAll('button').forEach(function(b){b.disabled=true;});st.textContent='جاري التسجيل…';st.className='phb-wait phb-wide';
  try{var path=noRc?'':await upload(file);
   var p={order_id:o.id,location_id:v.location_id.value,quantity:qty,unit_cost:cost,pharmacy:ph,paid_from:v.paid_from.value,note:note};
   if(picked)p.item_id=picked.id;else{p.item_name=name;p.unit=String(v.unit.value||'').trim();}
   if(noRc)p.no_receipt=true;else p.receipt_path=path;
   var r=await rpc('clinic_reception_pharmacy_buy',{p_workspace:c.workspace,p_payload:p,p_token:key});
   remember(ph);busy=false;ov.remove();var msg=addLine(root,c,r,qty);
   toast('اتسجّل الشراء — '+(r.money_pending?'اعتماد صرف: الفلوس ما تطلعش من الدرج غير بعد موافقة المدير المالي أو الإدارة — ':r.status==='needs_approval'?'محتاج موافقة ('+(r.approval_reason||'')+') — ':'')+msg);
  }catch(err){busy=false;ov.querySelectorAll('button').forEach(function(b){b.disabled=false;});st.className='phb-err phb-wide';st.textContent=(err&&err.message)||'تعذر التسجيل';}});
 if(q.focus)q.focus();return ov;}

/* the bought item goes into the open execute form */
function addLine(root,c,r,qty){if(!r||!r.item_id)return '';var list=(c.data&&c.data.items)||[];
 if(!list.some(function(i){return i.id===r.item_id;})&&c.data){c.data.items=list.concat([{id:r.item_id,name:r.item_name,unit:r.unit,sale_price:+r.sale_price||0,patient_billable:true}]);}
 var label=r.item_name+' — '+money(r.sale_price)+' — بيتحاسب على المريض',editor=root.querySelector('[data-rx-lines]');
 var loc=root.querySelector('[name="location_id"]');if(loc&&r.location_id){if(!Array.prototype.some.call(loc.options||[],function(x){return x.value===r.location_id;})){var lo=d.createElement('option');lo.value=r.location_id;lo.textContent='المخزن';loc.appendChild(lo);}loc.value=r.location_id;loc.dispatchEvent(new Event('change',{bubbles:true}));}
 if(!editor)return '';
 root.querySelectorAll('[data-rx-lines] select[data-field="item_id"]').forEach(function(s){if(!Array.prototype.some.call(s.options,function(x){return x.value===r.item_id;})){var op=d.createElement('option');op.value=r.item_id;op.textContent=label;s.appendChild(op);}});
 var same=Array.prototype.filter.call(editor.querySelectorAll('select[data-field="item_id"]'),function(s){return s.value===r.item_id;})[0];
 if(same){var qi=same.closest('.rx-line-editor').querySelector('[data-field="quantity"]');if(qi&&!(+qi.value>0)){qi.value=String(qty);qi.dispatchEvent(new Event('input',{bubbles:true}));}
  return '«'+r.item_name+'» موجود في المستلزمات — راجع الكمية وكمّل التنفيذ';}
 var empty=Array.prototype.filter.call(editor.querySelectorAll('select[data-field="item_id"]'),function(s){return !s.value;})[0];
 var row=empty&&empty.closest('.rx-line-editor');
 if(!row){var add=root.querySelector('[data-rx-add]');if(add)add.click();row=editor.lastElementChild;}
 if(!row)return '';var sel=row.querySelector('select[data-field="item_id"]'),qn=row.querySelector('[data-field="quantity"]');
 if(sel){if(!Array.prototype.some.call(sel.options,function(x){return x.value===r.item_id;})){var o2=d.createElement('option');o2.value=r.item_id;o2.textContent=label;sel.appendChild(o2);}sel.value=r.item_id;sel.dispatchEvent(new Event('change',{bubbles:true}));}
 if(qn){qn.value=String(qty);qn.dispatchEvent(new Event('input',{bubbles:true}));}
 row.setAttribute('data-phb-line','');return 'اتضاف «'+r.item_name+'» للمستلزمات — كمّل التنفيذ';}

/* ---------- finance review: «مشتريات الصيدليات» ---------- */
var rstate={only:'open',report:false,month:''};
function card(x,info){var s=STATUS[x.status]||[x.status,'w'],open=x.status==='posted'||x.status==='needs_approval',canDo=!x.money_pending||info.can_spend_approve;
 if(x.money_pending)s=['مستني اعتماد الصرف — الفلوس لسه في الدرج','need'];
 var act=(open&&!x.mine&&canDo?'<button type="button" class="btn btn-primary" data-phb-ok="'+esc(x.id)+'">اعتماد</button><button type="button" class="btn" data-phb-no="'+esc(x.id)+'" data-n="'+esc(x.item)+'">رفض بسبب</button>':open&&!x.mine?'<span class="phb-hint" data-phb-fin-only>اعتماد الصرف للمدير المالي أو الإدارة بس</span>':'')+
  (x.temp&&info.can_fix?'<button type="button" class="btn" data-phb-fix="'+esc(x.inventory_item_id)+'" data-n="'+esc(x.item)+'">ثبّت الصنف</button>':'')+
  (x.receipt&&x.receipt!=='no-receipt'?'<button type="button" class="btn" data-phb-file="'+esc(x.receipt)+'">الفاتورة</button>':'');
 return '<article class="phb-row"><div class="phb-top"><b>'+esc(x.item)+(x.temp?' <span class="phb-chip">مؤقت</span>':'')+'</b><span dir="ltr" class="phb-amt">'+esc(x.quantity)+' × '+(x.unit_cost!=null?money(x.unit_cost):'—')+(x.total!=null?' = '+money(x.total):'')+'</span></div>'+
  '<small>'+esc(x.by||'')+' · <span dir="ltr">'+esc(dt(x.at))+'</span> · '+esc(x.pharmacy)+' · '+esc(PAID_SHORT[x.paid_from]||x.paid_from)+(x.service?' · '+esc(x.service):'')+(x.receipt==='no-receipt'?' · من غير فاتورة':'')+'</small>'+
  '<span class="phb-st '+s[1]+'">'+esc(s[0])+(x.status==='needs_approval'&&x.approval_reason?' — '+esc(x.approval_reason):'')+(x.review_note?' — «'+esc(x.review_note)+'»':'')+'</span>'+(act?'<div class="phb-act">'+act+'</div>':'')+'</article>';}
function reviewHtml(x){var all=x.purchases||[],open=all.filter(function(p){return p.status==='posted'||p.status==='needs_approval';}),need=all.filter(function(p){return p.status==='needs_approval';}).length;
 var list=rstate.only==='open'?open:rstate.only==='temp'?all.filter(function(p){return p.temp;}):all;
 return '<div class="phb-rhead"><h4>مشتريات الصيدليات <small>— «اشترينا من برا»</small></h4><button type="button" class="btn" data-phb-report>📊 تقرير الشهر</button></div>'+
  '<div class="rse-kpis"><div class="rse-kpi'+(open.length?' need':'')+'"><span>مستني مراجعة</span><b dir="ltr">'+open.length+'</b></div><div class="rse-kpi'+(need?' need':'')+'"><span>محتاج موافقة</span><b dir="ltr">'+need+'</b></div><div class="rse-kpi"><span>أصناف مؤقتة</span><b dir="ltr">'+(x.temp_items||[]).length+'</b></div></div>'+
  '<p class="rse-note">الصنف اتشرى من صيدلية برا واتصرف على المريض. أي شراء فوق <b dir="ltr">'+money(x.limit)+'</b> ج.م أو من غير فاتورة محتاج موافقة. الرفض علامة للمتابعة بس ومش بيرجّع الفلوس.'+(x.can_limit?' <button type="button" class="phb-link" data-phb-limit="'+esc(x.limit)+'">تعديل الحد</button>':'')+'</p>'+
  (all.some(function(p){return p.money_pending;})?'<p class="rse-note rse-appr" data-phb-money-note>شراء من الدرج فوق حد اعتماد الصرف: الصنف اتسجّل بس الفلوس لسه في الدرج — «اعتماد» (للمدير المالي أو الإدارة) بيخصمها من الدرج، و«رفض» بيسجّل الشراء على «صيدليات خارجية» ويتدفع من الخزنة الرئيسية بعدين.</p>':'')+
  '<div class="rse-chips" role="group" aria-label="الحالة">'+[['open','مستني مراجعة'],['temp','أصناف مؤقتة'],['all','الكل']].map(function(k){return '<button type="button" class="rse-chip'+(rstate.only===k[0]?' on':'')+'" data-phb-only="'+k[0]+'" aria-pressed="'+(rstate.only===k[0])+'">'+k[1]+'</button>';}).join('')+'</div>'+
  (list.length?'<div class="phb-rows">'+list.map(function(p){return card(p,x);}).join('')+'</div>':'<div class="rse-empty"><b>مفيش مشتريات هنا</b><span>أي شراء من صيدلية برا من نافذة التنفيذ بيظهر هنا للمراجعة.</span></div>')+
  '<div data-phb-reportbox'+(rstate.report?'':' hidden')+'></div>';}
function reportHtml(r){var rows=r.rows||[],max=rows.reduce(function(a,x){return Math.max(a,+x.quantity||0);},0)||1;
 return '<section class="phb-report" aria-label="تقرير الشهر"><div class="phb-rhead"><h4>اشترينا إيه من برا؟</h4><button type="button" class="phb-x" data-phb-report-close aria-label="إغلاق التقرير">✕</button></div>'+
  '<label class="phb-month">الشهر<input type="month" data-phb-month value="'+esc(r.month)+'"></label>'+
  (rows.length?'<div class="rse-tw"><table class="rse-t"><thead><tr><th>الصنف</th><th>مرات</th><th>كمية</th>'+(r.can_cost?'<th>إجمالي</th>':'')+'<th></th></tr></thead><tbody>'+rows.map(function(x){return '<tr><td>'+esc(x.item)+(x.temp?' <span class="phb-chip">مؤقت</span>':'')+'</td><td dir="ltr">'+esc(x.times)+'</td><td dir="ltr">'+esc(money(x.quantity))+' '+esc(x.unit||'')+'</td>'+(r.can_cost?'<td dir="ltr">'+money(x.total)+'</td>':'')+'<td class="phb-bar-c"><div class="phb-bar" style="width:'+Math.max(3,Math.round((+x.quantity||0)/max*100))+'%"></div></td></tr>';}).join('')+'</tbody></table></div>'+
  (r.can_cost?'<p class="rse-note">الإجمالي <b dir="ltr">'+money(r.total)+'</b> ج.م — الأكتر تكرار فوق: اقتراح «نزّله في المخزن» مع حد أدنى.</p>':''):'<div class="rse-empty"><b>مفيش مشتريات من برا في الشهر ده</b></div>')+'</section>';}
function sheet(title,body,save,after){var FC=w.SSMPDFinanceCash,h=FC&&FC.helpers;if(h&&typeof h.modal==='function'){h.modal(title,body,save,after);return true;}return false;}
function review(a,p){return rpc('clinic_reception_pharmacy_review',{p_workspace:null,p_action:a,p_payload:p||{}});}
function loadReport(box){var rb=box.querySelector('[data-phb-reportbox]');if(!rb)return Promise.resolve();rb.hidden=false;rb.innerHTML='<p class="rse-note">جاري التحميل…</p>';
 return review('report',rstate.month?{month:rstate.month}:{}).then(function(r){rstate.month=r.month;rb.innerHTML=reportHtml(r);
  rb.querySelector('[data-phb-report-close]').onclick=function(){rstate.report=false;rb.hidden=true;rb.innerHTML='';};
  var mi=rb.querySelector('[data-phb-month]');if(mi)mi.onchange=function(){rstate.month=mi.value;loadReport(box);};},function(e){rb.innerHTML='<p class="rse-bad" role="alert">'+esc(e.message||'تعذر تحميل التقرير')+'</p>';});}
function loadReview(box){box.setAttribute('aria-busy','true');return review('list').then(function(x){box.removeAttribute('aria-busy');box._x=x||{};paintReview(box);},
 function(e){box.removeAttribute('aria-busy');if(e&&(e.code==='42501'||/لمسؤول المخزن/.test(e.message||'')))box.remove();else box.innerHTML='<p class="rse-bad" role="alert">'+esc(e&&e.message||'تعذر تحميل مشتريات الصيدليات')+'</p>';});}
function paintReview(box){var x=box._x||{};box.innerHTML=reviewHtml(x);
 box.querySelectorAll('[data-phb-only]').forEach(function(b){b.onclick=function(){rstate.only=b.getAttribute('data-phb-only');paintReview(box);};});
 box.querySelector('[data-phb-report]').onclick=function(){rstate.report=true;loadReport(box);};if(rstate.report)loadReport(box);
 box.querySelectorAll('[data-phb-ok]').forEach(function(b){b.onclick=function(){b.disabled=true;review('approve',{id:b.getAttribute('data-phb-ok')}).then(function(){toast('اتعتمد');loadReview(box);},function(e){b.disabled=false;toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-phb-no]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-phb-no');
  if(sheet('رفض شراء «'+(b.getAttribute('data-n')||'')+'»','<label class="fc-field">سبب الرفض (3 حروف على الأقل)<input name="note" type="text" required minlength="3" maxlength="300" autocomplete="off"></label><p class="rse-note">الرفض علامة للمتابعة بس — الفلوس والمخزن مابيتغيروش.</p>',
   function(v){var n=String(v.note||'').trim();if(n.length<3)throw new Error('اكتب سبب الرفض');return review('reject',{id:id,note:n});},function(){return loadReview(box);}))return;
  var n=w.prompt('سبب الرفض؟');if(!n||n.trim().length<3)return;review('reject',{id:id,note:n.trim()}).then(function(){loadReview(box);},function(e){toast(e.message||'تعذر','error');});};});
 box.querySelectorAll('[data-phb-fix]').forEach(function(b){b.onclick=function(){var id=b.getAttribute('data-phb-fix'),nm=b.getAttribute('data-n')||'';
  var body='<label class="fc-field">اسم الصنف<input name="name" required minlength="2" maxlength="180" value="'+esc(nm)+'"></label><label class="fc-field">الفئة<input name="category" required minlength="2" maxlength="80" placeholder="أدوية / مستلزمات"></label>'+
   '<label class="fc-field">سعر بيع ثابت (اختياري)<input name="fixed_sale_price" type="number" min="0" step="0.01" inputmode="decimal"></label><label class="fc-field">أو هامش الربح % (اختياري)<input name="markup_percent" type="number" min="0" max="1000" step="0.01" inputmode="decimal"></label>';
  var save=function(v){return review('fix_item',{item_id:id,name:String(v.name||'').trim(),category:String(v.category||'').trim(),fixed_sale_price:v.fixed_sale_price||'',markup_percent:v.markup_percent||''});};
  if(sheet('ثبّت الصنف «'+nm+'»',body,save,function(){toast('اتثبّت الصنف');return loadReview(box);}))return;
  var cat=w.prompt('الفئة؟');if(!cat)return;save({name:nm,category:cat}).then(function(){loadReview(box);},function(e){toast(e.message||'تعذر','error');});};});
 var lb=box.querySelector('[data-phb-limit]');if(lb)lb.onclick=function(){var l0=lb.getAttribute('data-phb-limit');var save=function(v){return review('set_limit',{limit:+v.limit});};
  if(sheet('حد موافقة مشتريات الصيدليات','<label class="fc-field">الحد (ج.م) — أي شراء أكبر منه محتاج موافقة<input name="limit" type="number" min="0" step="1" required value="'+esc(l0)+'"></label>',save,function(){toast('اتحفظ');return loadReview(box);}))return;
  var a=w.prompt('الحد بالجنيه؟',l0);if(a==null)return;save({limit:a}).then(function(){loadReview(box);},function(e){toast(e.message||'تعذر','error');});};
 box.querySelectorAll('[data-phb-file]').forEach(function(b){b.onclick=async function(){try{var c=client(),r=await c.storage.from(BUCKET).createSignedUrl(b.getAttribute('data-phb-file'),300);if(r.error)throw r.error;w.open(r.data.signedUrl,'_blank','noopener');}catch(e){toast(e.message||'تعذر فتح الفاتورة','error');}};});}
var prior=w.SSMPDFinanceControls;
if(prior){var fill=function(){d.querySelectorAll('[data-phb-review]:not([data-ready])').forEach(function(b){b.setAttribute('data-ready','');loadReview(b);});};
 var wrapped={};Object.keys(prior).forEach(function(k){wrapped[k]=prior[k];});
 wrapped.panel=function(tab,dd,h){var html=prior.panel(tab,dd,h);if(tab!=='shift-expenses')return html;setTimeout(fill,0);return html+'<section class="phb-review" data-phb-review aria-label="مشتريات الصيدليات"><p class="rse-note">جاري التحميل…</p></section>';};
 w.SSMPDFinanceControls=wrapped;}
w.SSMPDPharmacyBuy={attach:attach,open:open,addLine:addLine,loadReview:loadReview,_t:{norm:norm,reviewHtml:reviewHtml,reportHtml:reportHtml,state:rstate}};
})(window,document);
