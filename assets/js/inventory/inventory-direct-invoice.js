/* «فاتورة مورد مباشرة» (owner 2026-11-22, mockup docs/ui-references/mockups/inventory-supplies-flow.html): a supplier
   invoice without a prior purchase request, into a main store («رئيسي أسنان / مستلزمات / أدوية»). Saving adds the stock
   and records the amount on the supplier's account in one step (same receiving path as an approved request).
   Server: public.inventory_direct_invoice('context'|'save', payload) — 20261122270000.
   «فاتورة صيدلية بسعر البيع» (owner 2026-12-19 «موافق نبني خصم الصيدلية», mockup docs/ui-references/mockups/20261219-pharmacy-discount,
   server 20261219360000): a switch makes each line «سعر البيع للعبوة» + «نسبة الخصم %»; the cost per package = sale × (1 − %) is shown
   here and computed again by the server; after saving the item's patient price = the pharmacy price per piece and can never go above it.
   Opened from the «طلبات التوريد والصرف» card (render-inventory.js, [data-inv-direct-invoice]). After saving, the finance
   chat's tax box (SSMPDTaxStatus.box, doc kind 'purchase_invoice') is shown when that module is loaded. */
(function(w,d){'use strict';
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return window.SSMPDMoney.format(n);}
function client(){return w.SSMPDDb&&w.SSMPDDb.client;}
function uuid(){return w.crypto&&w.crypto.randomUUID?w.crypto.randomUUID():'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g,function(){return (Math.random()*16|0).toString(16);});}
function rpc(a,p){var c=client();if(!c)return Promise.reject(new Error('تعذر الاتصال'));return Promise.resolve(c.rpc('inventory_direct_invoice',{p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function today(){return new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'});}
function r2(n){return Math.round(Number(n)*100)/100;}
function phCss(){if(d.getElementById('idi-ph-css'))return;var s=d.createElement('style');s.id='idi-ph-css';
 s.textContent='.idi-ph-tog{display:flex;gap:8px;align-items:center;font-weight:700;margin:12px 0 0}.idi-ph-tog input{width:20px;height:20px}'+
  '.idi-ph-box{border:1px solid #F7C4AC;border-radius:10px;padding:10px 12px;background:#FDEEE7;font-size:13px;line-height:1.8;margin:10px 0}.idi-ph-box ul{margin:4px 0;padding-inline-start:18px}'+
  '.idi-ph-ok{color:var(--c-positive,#00B0BD);font-weight:700}.idi-ph-warn{color:#D0402A;font-weight:700}.idi-ph-calc{font-size:12px;color:#5B6573}.idi-tw{overflow-x:auto}';
 d.head.appendChild(s);}
function open(onDone,o){/* o.supplier_id: opened from that supplier's page */var M=w.SSMPDMiniCards;if(!M){toast('تعذر فتح الفاتورة','error');return;}
 var st={ctx:null,lines:[],token:uuid(),busy:false,ph:false};
 function lineCost(l){return st.ph?r2(l.sale*(1-l.pct/100)):Number(l.package_cost);}
 function item(id){return ((st.ctx&&st.ctx.items)||[]).filter(function(i){return i.id===id;})[0];}
 function total(){return st.lines.reduce(function(a,l){return a+Number(l.packs)*lineCost(l);},0);}
 function html(){var c=st.ctx||{suppliers:[],locations:[],items:[]};
  return '<div class="idi" data-idi><div class="idi-form">'+
   '<label>المورد<select name="supplier"><option value="">اختار المورد</option>'+c.suppliers.map(function(s){return '<option value="'+esc(s.id)+'">'+esc(s.name)+'</option>';}).join('')+'</select></label>'+
   '<label>رقم فاتورة المورد<input name="reference" maxlength="120"></label>'+
   '<label>تاريخ الفاتورة<input name="invoice_date" type="date" value="'+today()+'" max="'+today()+'"></label>'+
   '<label>يدخل على مخزن<select name="location">'+c.locations.map(function(l){return '<option value="'+esc(l.id)+'">'+esc(l.name)+'</option>';}).join('')+'</select></label>'+
   '<label style="grid-column:1/-1">رابط صورة الفاتورة (اختياري)<input name="document_url" type="url" maxlength="2000" dir="ltr"></label></div>'+
   '<label class="idi-ph-tog"><input type="checkbox" data-idi-pharmacy> فاتورة صيدلية بسعر البيع (الخصم مكتوب لكل صنف)</label>'+
   '<div class="idi-add"><select data-idi-item aria-label="الصنف"><option value="">اختار الصنف</option>'+c.items.map(function(i){return '<option value="'+esc(i.id)+'">'+esc(i.name)+'</option>';}).join('')+'</select>'+
   '<input data-idi-packs inputmode="decimal" placeholder="عدد العبوات" aria-label="عدد العبوات"><input data-idi-cost inputmode="decimal" placeholder="سعر العبوة" aria-label="سعر العبوة"><input data-idi-pct inputmode="decimal" placeholder="نسبة الخصم %" aria-label="نسبة الخصم %" hidden>'+
   '<input data-idi-lot placeholder="رقم التشغيلة" aria-label="رقم التشغيلة"><input data-idi-exp type="date" aria-label="الصلاحية"><button type="button" class="btn" data-idi-addline>+ صنف</button></div>'+
   '<p class="idi-note" data-idi-hint></p>'+
   '<div class="idi-tw"><table class="idi-t"><thead data-idi-head></thead><tbody data-idi-lines></tbody></table></div>'+
   '<div class="idi-total"><span>إجمالي الفاتورة <b dir="ltr" data-idi-total>0 ج.م</b> ← على حساب المورد</span><button type="button" class="btn btn-primary" data-idi-save>حفظ الفاتورة</button></div><div data-idi-phbox></div>'+
   '<p class="idi-note">الحفظ بيزوّد المخزن المختار ويسجل المبلغ على حساب المورد. السداد بيتم بعدين من الحسابات بعد المراجعة.</p><div data-idi-tax></div></div>';}
 function drawLines(card){
  card.querySelector('[data-idi-head]').innerHTML=st.ph?'<tr><th>الصنف</th><th>عدد العبوات</th><th>سعر البيع للعبوة</th><th>الخصم</th><th>التكلفة علينا</th><th>سعر المريض (للقطعة)</th><th>التشغيلة</th><th>الصلاحية</th><th>الإجمالي علينا</th><th></th></tr>'
   :'<tr><th>الصنف</th><th>عدد العبوات</th><th>قطع في العبوة</th><th>سعر العبوة</th><th>التشغيلة</th><th>الصلاحية</th><th>الإجمالي</th><th></th></tr>';
  card.querySelector('[data-idi-lines]').innerHTML=st.lines.map(function(l,ix){var i=item(l.item_id)||{},c=lineCost(l),x='<td><button type="button" class="rvu-x" data-idi-del="'+ix+'" aria-label="شيل">✕</button></td></tr>';
   if(st.ph)return '<tr><td>'+esc(i.name)+'</td><td dir="ltr">'+esc(l.packs)+'</td><td dir="ltr">'+money(l.sale)+'</td><td dir="ltr">'+esc(l.pct)+'%</td><td dir="ltr"><b>'+money(c)+'</b></td><td><span><b dir="ltr">'+money(r2(l.sale/Number(i.units_per_pack||1)))+'</b> ج.م لل'+esc(i.unit)+'</span></td><td>'+esc(l.lot_number)+'</td><td dir="ltr">'+esc(l.expiry_date||'')+'</td><td dir="ltr">'+money(l.packs*c)+'</td>'+x;
   return '<tr><td>'+esc(i.name)+'</td><td dir="ltr">'+esc(l.packs)+'</td><td dir="ltr">'+esc(i.units_per_pack)+' '+esc(i.unit)+'</td><td dir="ltr">'+money(l.package_cost)+'</td><td>'+esc(l.lot_number)+'</td><td dir="ltr">'+esc(l.expiry_date||'')+'</td><td dir="ltr">'+money(l.packs*l.package_cost)+'</td><td><button type="button" class="rvu-x" data-idi-del="'+ix+'" aria-label="شيل">✕</button></td></tr>';}).join('');
  card.querySelector('[data-idi-total]').textContent=money(total())+' ج.م';
  var sale=st.lines.reduce(function(a,l){return a+(st.ph?Number(l.packs)*Number(l.sale):0);},0),pb=card.querySelector('[data-idi-phbox]');
  pb.innerHTML=st.ph&&st.lines.length?'<div class="idi-ph-box" data-idi-ph-box><b>بعد الحفظ:</b><ul>'+
   '<li>المخزن والدفاتر بالتكلفة علينا (سعر البيع − الخصم) — إجمالي '+money(total())+' ج.م على حساب الصيدلية.</li>'+
   '<li>سعر الصنف للمريض = سعر الصيدلية للقطعة (سعر ثابت). <span class="idi-ph-ok">المكسب = الخصم: '+money(r2(sale-total()))+' ج.م</span></li>'+
   '<li>حد أقصى: <span class="idi-ph-warn">لا يُباع الصنف للمريض بأعلى من سعر الصيدلية</span> — أي تعديل لسعر أعلى يُرفض.</li>'+
   '<li>آخر الشهر: «كشف حساب المورد» للصيدلية يعرض كل الفواتير والمدفوع والمتبقي، والتسوية من «سداد مورد».</li></ul></div>':'';}
 function show(){phCss();var box=d.createElement('div');box.innerHTML=html();var card=box.firstChild;M.sheet('idi','فاتورة مورد مباشرة',card,function(){});drawLines(card);wire(card);if(o&&o.supplier_id){var ss=card.querySelector('[name="supplier"]');ss.value=o.supplier_id;ss.dispatchEvent(new Event('change',{bubbles:true}));}}
 function wire(card){var v=function(n){return card.querySelector('[name="'+n+'"]').value;};
  var costIn=card.querySelector('[data-idi-cost]'),pctIn=card.querySelector('[data-idi-pct]'),tog=card.querySelector('[data-idi-pharmacy]');
  function hint(){var i=item(card.querySelector('[data-idi-item]').value),h=card.querySelector('[data-idi-hint]');if(!i){h.textContent='';return;}
   var base='العبوة فيها '+i.units_per_pack+' '+i.unit+(i.track_lots?' — الصنف ده لازم رقم تشغيلة وصلاحية':''),sp=Number(costIn.value),pc=Number(pctIn.value||0);
   if(st.ph&&costIn.value!==''&&sp>0&&pc>=0&&pc<100)h.innerHTML=esc(base)+' — <b>التكلفة علينا للعبوة: '+money(r2(sp*(1-pc/100)))+'</b> <span class="idi-ph-calc">('+money(sp)+' × (1 − '+esc(pc)+'%))</span>';else h.textContent=base;}
  tog.onchange=function(){if(st.lines.length){tog.checked=st.ph;return toast('احذف الأصناف أولًا قبل تغيير نوع الفاتورة','error');}
   st.ph=tog.checked;costIn.placeholder=st.ph?'سعر البيع للعبوة':'سعر العبوة';costIn.setAttribute('aria-label',costIn.placeholder);pctIn.hidden=!st.ph;if(!st.ph)pctIn.value='';hint();drawLines(card);};
  costIn.oninput=hint;pctIn.oninput=hint;
  card.querySelector('[data-idi-item]').onchange=hint;
  card.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('[data-idi-addline],[data-idi-del],[data-idi-save]');if(!t)return;
   if(t.hasAttribute('data-idi-del')){st.lines.splice(+t.getAttribute('data-idi-del'),1);return drawLines(card);}
   if(t.hasAttribute('data-idi-addline')){var id=card.querySelector('[data-idi-item]').value,p=Number(card.querySelector('[data-idi-packs]').value),c=Number(card.querySelector('[data-idi-cost]').value),i=item(id);
    if(!i)return toast('اختار الصنف','error');if(!(p>0))return toast('اكتب عدد العبوات','error');if(!(c>=0)||card.querySelector('[data-idi-cost]').value==='')return toast(st.ph?'اكتب سعر البيع للعبوة':'اكتب سعر العبوة','error');
    var pc=Number(pctIn.value||0);if(st.ph&&!(c>0))return toast('اكتب سعر البيع للعبوة','error');if(st.ph&&!(pc>=0&&pc<100))return toast('يجب أن تكون نسبة الخصم من 0 إلى أقل من 100','error');
    var lot=card.querySelector('[data-idi-lot]').value.trim(),exp=card.querySelector('[data-idi-exp]').value||null,same=st.lines.filter(function(l){return l.item_id===id;});
    if(same.some(function(l){return l.lot_number.toLowerCase()===lot.toLowerCase()&&l.expiry_date===exp;}))return toast('الصنف موجود بنفس التشغيلة — شيله وضيفه بالكمية الكاملة، أو اكتب رقم التشغيلة التانية وصلاحيتها','error');
    if(same.length&&(Number(st.ph?same[0].sale:same[0].package_cost)!==c||(st.ph&&Number(same[0].pct)!==pc)))return toast('نفس الصنف في الفاتورة بسعر تاني — لازم السعر يبقى واحد في التشغيلتين','error');
    st.lines.push({item_id:id,packs:p,package_cost:st.ph?r2(c*(1-pc/100)):c,sale:st.ph?c:null,pct:st.ph?pc:null,lot_number:lot,expiry_date:exp});
    ['[data-idi-packs]','[data-idi-cost]','[data-idi-pct]','[data-idi-lot]','[data-idi-exp]'].forEach(function(s){card.querySelector(s).value='';});hint();return drawLines(card);}
   if(st.busy)return;if(!v('supplier'))return toast('اختار المورد','error');if(v('reference').trim().length<2)return toast('اكتب رقم فاتورة المورد','error');if(!st.lines.length)return toast('ضيف صنف واحد على الأقل','error');
   st.busy=true;t.disabled=true;
   rpc('save',{pharmacy:st.ph||undefined,supplier_id:v('supplier'),location_id:v('location'),reference:v('reference').trim(),invoice_date:v('invoice_date'),document_url:v('document_url').trim(),token:st.token,
    lines:st.lines.map(function(l){var i=item(l.item_id);var o={item_id:l.item_id,quantity:Math.round(l.packs*Number(i.units_per_pack)*1000)/1000,package_cost:l.package_cost,lot_number:l.lot_number,expiry_date:l.expiry_date};if(st.ph){o.sale_package_price=l.sale;o.discount_percent=l.pct;}return o;})})
   .then(function(r){if(r&&r.pharmacy)toast('سُجّلت فاتورة الصيدلية — '+money(r.total)+' ج.م على حساب '+(r.supplier||'الصيدلية')+'، وأصبح سعر الأصناف للمريض هو سعر الصيدلية');else toast('اتسجلت الفاتورة — '+money(r&&r.total)+' ج.م على حساب '+((r&&r.supplier)||'المورد')+' ودخلت «'+((r&&r.location)||'')+'»');
     card.querySelectorAll('input,select,[data-idi-addline],[data-idi-del]').forEach(function(el){el.disabled=true;});t.textContent='اتحفظت ✓';
     var tax=card.querySelector('[data-idi-tax]');if(w.SSMPDTaxStatus&&w.SSMPDTaxStatus.box&&r&&r.id)w.SSMPDTaxStatus.box(tax,'purchase_invoice',r.id,{});if(onDone)onDone(r);})
   .catch(function(x){st.busy=false;t.disabled=false;toast(/supplier_receipts_supplier_id_reference_key/.test(x&&x.message||'')?'رقم الفاتورة ده متسجل قبل كده لنفس المورد — راجع الفواتير':(x&&x.message)||'تعذر حفظ الفاتورة','error');});});}
 rpc('context',{}).then(function(c){st.ctx=c;if(!c.locations||!c.locations.length)return toast('مفيش مخزن رئيسي متاح','error');show();}).catch(function(x){toast((x&&x.message)||'تعذر فتح الفاتورة','error');});}
w.SSMPDInventoryDirectInvoice={open:open};
})(window,document);
