/* «طريقة الدفع» with entity kinds (owner 2026-12-21 «موافق على التصورين، ابدأ البناء»; server 20261222100000_entity_kinds.sql).
   Loaded with the booking / visit payment form by reception-payer-kind.js. When public.clinic_reception_entity_options answers
   ready = true the four choices are: كاش / جهة تعاقد / خصم مباشر / كارت خصم, and a contracted entity asks «الزيارة دي هتتحسب إزاي؟»:
     كاش بخصم الجهة (entity_cash) · بجواب موافقة (letter) · كوبون (coupon, consultation only).
   Not ready (no kinds yet) → the older panels stay exactly as they are.
   The percent is shown from the server and never sent. The older panels stay one tap away: «مش في القايمة؟» (union with a card photo,
   30%) and «الموافقة لسه ما وصلتش / نسبة تحمّل» (temporary cash, coverage %).
   Owner 2026-12-21: no explanation text on the screen — one result line + «إزاي؟» which opens the help article.
   A letter whose total differs from the contract's own price shows one line (contract price, letter total, difference), only then.
   Warn or block is the server's switch: clinic_reception.letter_total_check() → letter_check (20261224180000). Owner 2026-12-24: block, and the line says what
   to do. A service the contract itself excludes (contract_excluded) takes no letter and no coupon. */
(function(w){'use strict';
var MODES=[['entity_cash','كاش بخصم الجهة','من غير موافقة'],['letter','بجواب موافقة','جزء على الجهة'],['coupon','كوبون','للكشف بس']],
    KINDS={contract:['contracted'],direct:['direct_discount','cashback_partner'],card:['discount_card']},
    HELP={contract:'reception-entity-three-ways',direct:'reception-direct-discount',card:'reception-discount-card'},
    CARD={direct:'رقم الكارنيه / العضوية',card:'رقم الكارت',entity_cash:'رقم الكارنيه'};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function money(n){return w.SSMPDMoney.format(n,{unit:'ج.م',hideZero:true});}
function pctText(n){return String(+n)+'٪';}
function r2(n){return Math.round(n*100)/100;}
/* what an entity gives: the percent on the chosen service, or (no service yet) its active percents */
function offerText(e,service){if(service)return e.percent!=null?pctText(e.percent):e.reason==='excluded'?'الخدمة دي مستثناة':'مش متفعّل';
 var p=e.percents||[];if(!p.length)return 'مش متفعّل';var by={};p.forEach(function(x){by[x.scope]=x.percent;});
 if(by.consultation!=null||by.other!=null){var out=[];var c=by.consultation!=null?by.consultation:by.all,o=by.other!=null?by.other:by.all;if(c!=null)out.push(pctText(c)+' كشف');if(o!=null)out.push(pctText(o)+' باقي الخدمات');return out.join(' / ');}
 return pctText(by.all);}
function req(t){return t+' <b class="rpk-req">*</b>';}
function field(label,input){return '<label class="rbd-row"><span class="rbd-l">'+label+'</span>'+input+'</label>';}
function attach(form,api){var box=api.box,ap=api.appointment||null,E=form.elements,data=null,key='',dataKey='',seq=0,legacy={contract:false,union:false},ready=false,drawn='',lastE='',forced=false;
 if(ap&&!ap.payer_mode){if(ap.payer_kind==='contract')legacy.contract=true;if(api.current==='union')legacy.union=true;}
 var seg=box.querySelector('.rpk-seg'),cOpt=box.querySelector('input[name="payer_kind"][value="contract"]'),uOpt=box.querySelector('input[name="payer_kind"][value="union"]'),dOpt=null;
 var host=document.createElement('div');host.className='rpk-x';host.setAttribute('data-rpk-x','');host.hidden=true;
 host.innerHTML='<fieldset class="rpk-body" data-x-body disabled>'+
   '<label class="rbd-row"><span class="rbd-l">الجهة <b class="rpk-req">*</b></span><select name="payer_entity_id" required data-searchable data-x-e><option value="">اختار الجهة</option></select></label>'+
   '<div class="rpk-x-chips" data-x-chips role="group" aria-label="الجهات" hidden></div>'+
   '<div data-x-ways hidden><p class="rbd-l rpk-title">الزيارة دي هتتحسب إزاي؟ <b class="rpk-req">*</b></p><div class="rpk-seg rpk-seg3" role="radiogroup" aria-label="الزيارة دي هتتحسب إزاي؟">'+
    MODES.map(function(m){return '<label class="rpk-opt"><input type="radio" name="payer_mode" value="'+m[0]+'" required><span>'+m[1]+'<small>'+m[2]+'</small></span></label>';}).join('')+'</div></div>'+
   '<div hidden><input type="radio" name="payer_mode" value="direct"><input type="radio" name="payer_mode" value="card"></div>'+
   '<fieldset class="rpk-body" data-x-member hidden disabled><div class="rbd-two">'+field('<span data-x-cardl>رقم الكارنيه</span> <b class="rpk-req">*</b>','<input name="payer_member_no" maxlength="60" minlength="2" required dir="ltr" autocomplete="off">')+
     field('ساري لحد','<input name="payer_member_until" type="date">')+'</div></fieldset>'+
   /* one set of fields for the letter and the coupon: same names, the labels follow the choice */
   '<fieldset class="rpk-body" data-x-doc hidden disabled><div class="rbd-two">'+field('<span data-x-nol></span> <b class="rpk-req">*</b>','<input name="payer_doc_no" maxlength="60" minlength="2" required dir="ltr" autocomplete="off">')+
     '<label class="rbd-row" data-x-letter><span class="rbd-l">'+req('الموافقة سارية لحد')+'</span><input name="payer_valid_until" type="date" required></label>'+
     '<label class="rbd-row" data-x-letter><span class="rbd-l">'+req('إجمالي الجواب')+'</span><input name="payer_total" type="number" min="0.01" step="0.01" inputmode="decimal" required dir="ltr"></label>'+
     field('<span data-x-claiml></span> <b class="rpk-req">*</b>','<input name="payer_claim" type="number" min="0.01" step="0.01" inputmode="decimal" required dir="ltr">')+'</div></fieldset>'+
   field('ملاحظة (اختياري)','<input name="payer_note" maxlength="300" autocomplete="off">')+
   '<p class="rpk-x-err" data-x-err role="alert" hidden></p>'+
   '<p class="rpk-x-diff" data-x-diff aria-live="polite" hidden></p>'+
   '<div class="rbd-sum" data-rpk-xsum aria-live="polite" hidden></div>'+
  '</fieldset><div class="rpk-x-links"><button type="button" class="rpk-x-link" data-x-how>إزاي؟</button><button type="button" class="rpk-x-link" data-x-old></button></div>';
 box.appendChild(host);
 function $(s){return host.querySelector(s);}
 var body=$('[data-x-body]'),sel=$('[data-x-e]'),chips=$('[data-x-chips]'),ways=$('[data-x-ways]'),mem=$('[data-x-member]'),doc=$('[data-x-doc]'),letterOnly=host.querySelectorAll('[data-x-letter]'),err=$('[data-x-err]'),diff=$('[data-x-diff]'),sum=$('[data-rpk-xsum]'),old=$('[data-x-old]'),claimL=$('[data-x-claiml]');
 /* the new booking order (owner 2026-12-24): the letter's total + share, their message and the result line stand under the service */
 var M=api.money||null,mf=null,merr=null;if(M){mf=document.createElement('fieldset');mf.className='rpk-body';mf.setAttribute('data-x-money','');mf.hidden=mf.disabled=true;var two=document.createElement('div');two.className='rbd-two';[E.payer_total,E.payer_claim].forEach(function(i){two.appendChild(i.closest('label'));});mf.appendChild(two);
  merr=document.createElement('p');merr.className='rpk-x-err';merr.setAttribute('data-x-merr','');merr.setAttribute('role','alert');merr.hidden=true;[mf,merr,diff,sum].forEach(function(x){M.appendChild(x);});}
 function modeEl(v){return host.querySelector('input[name="payer_mode"][value="'+v+'"]');}
 function mode(){var r=host.querySelector('input[name="payer_mode"]:checked');return r?r.value:'';}
 function kindEl(){return box.querySelector('input[name="payer_kind"]:checked');}
 /* contract | direct | card | '' (cash / nothing / package / the older panel) */
 function group(){if(!ready||api.pkg())return '';var k=kindEl();if(!k)return '';if(k===cOpt)return 'contract';if(k===dOpt)return 'card';return k===uOpt?'direct':'';}
 function active(){var g=group();return g&&!legacy[g==='contract'?'contract':'union']||g==='card'?g:'';}
 function list(g){return ((data&&data.entities)||[]).filter(function(e){return KINDS[g].indexOf(e.kind)>=0;});}
 function entity(){return data&&(data.entities||[]).find(function(e){return e.id===sel.value;})||null;}
 function fill(g){var L=list(g),sv=E.service_id.value,keep=sel.value||lastE||(ap&&ap.payer_entity_id)||'',k=g+'|'+key+'|'+L.length;if(k===drawn)return;drawn=k;
  sel.innerHTML='<option value="">اختار الجهة</option>'+L.map(function(e){var t=g==='contract'?(e.percent!=null||(e.percents||[]).length?' — '+offerText(e,sv):''):' — '+offerText(e,sv)+(g==='direct'?' · '+e.type_label:'');
   return '<option value="'+esc(e.id)+'" data-alias="'+esc((e.aliases||[]).join(' '))+'">'+esc(e.name+t)+'</option>';}).join('');
  if(keep&&L.some(function(e){return e.id===keep;}))sel.value=keep;
  var few=L.length>0&&L.length<=6;sel.closest('label').classList.toggle('rpk-x-sr',few);if(few)sel.setAttribute('data-ss-off','');else sel.removeAttribute('data-ss-off');chips.hidden=!few;
  chips.innerHTML=few?L.map(function(e){return '<button type="button" class="rpk-x-chip" data-x-pick="'+esc(e.id)+'">'+esc(e.name)+(g==='contract'?'':' — '+esc(offerText(e,sv)))+'</button>';}).join(''):'';}
 function excluded(e){return !!(e&&e.contract_excluded&&E.service_id.value&&dataKey===want());}
 /* which ways this entity has for this service */
 function wayOff(m,e){if(!e)return '';if(m==='entity_cash'){if(api.offerPriced())return 'السعر عرض';return (E.service_id.value?e.percent==null:!(e.percents||[]).length)?(e.reason==='excluded'?'الخدمة مستثناة':'مفيش خصم متفعّل'):'';}
  if(!e.contract_id)return 'العقد مش متفعّل';if(excluded(e))return 'مش متعاقد عليها';if(m==='coupon'&&E.service_id.value&&!data.consultation)return 'للكشف بس';return '';}
 function problem(g,e,m){if(!list(g).length)return 'مفيش جهات متفعّلة هنا — كلّم الحسابات';if(!e)return '';
  if(g==='contract'){if(excluded(e)&&(m!=='entity_cash'||wayOff(m,e))&&(m||MODES.every(function(x){return wayOff(x[0],e);})))return 'الخدمة دي مش متعاقد عليها مع الجهة';
   if(MODES.every(function(x){return wayOff(x[0],e);}))return 'عقد '+e.name+' مش متفعّل — كلّم الحسابات';var off=m&&wayOff(m,e);if(off)return MODES.filter(function(x){return x[0]===m;})[0][1]+': '+off;}
  else if(E.service_id.value?e.percent==null:!(e.percents||[]).length)return e.reason==='excluded'?'الخدمة دي مستثناة من خصم '+e.name:'خصم '+e.name+' مش متفعّل — كلّم الحسابات';
  if((m==='letter'||m==='coupon')&&api.qty()!==1)return 'الجواب / الكوبون لخدمة واحدة — خلي العدد 1';
  return '';}
 function rows(L){return L.map(function(x,i){return '<span>'+esc(x[0])+'</span>'+(i===L.length-1?'<b>'+x[1]+'</b>':x[2]?'<s>'+x[1]+'</s>':'<span>'+x[1]+'</span>');}).join('');}
 function want(){return (E.service_id.value||'')+'|'+api.day();}
 /* the letter's total against the contract's own price of this service and day; '' = the same, no contract price, or not asked */
 function differs(e,m){var c=e&&e.contract_price!=null?+e.contract_price:0,t=+E.payer_total.value;
  if(!data||m!=='letter'||!E.service_id.value||dataKey!==want()||!(data.letter_check==='warn'||data.letter_check==='block')||!(c>0)||!(t>0)||(M?c===t:r2(c)===r2(t)))return '';/* one unit against one letter, as the server compares: the quantity is not in it */
  return 'سعر العقد '+money(c)+' · إجمالي الجواب '+money(t)+' · الفرق '+money(r2(Math.abs(t-c)))+(data.letter_check==='block'?' — لو ده المكتوب في الجواب، صوّره وبلّغ مديرك':'');}
 function total(e,m){var s=api.svc(),base=s?+s.price*api.qty():0,h='';
  if(m==='letter'){var t=+E.payer_total.value,c=+E.payer_claim.value;if(t>0&&c>0&&c<=t)h=rows([['إجمالي الجواب',money(t)],['على '+e.name,money(c)],['المريض يدفع',money(r2(t-c))]]);}
  else if(m==='coupon'){var p=+(e.coupon_total!=null?e.coupon_total:0),v=+E.payer_claim.value;if(p>0&&v>0&&v<=p)h=rows([['الكشف',money(p)],['على '+e.name,money(v)],['المريض يدفع',money(r2(p-v))]]);}
  else if(m&&base>0&&e.percent!=null){var C=w.SSMPDQtyCap,un=C&&C.afterDiscount?C.afterDiscount(api.workspace,s.code,s.price,e.percent):null,off=un!=null?r2(base-un*api.qty()):r2(base*e.percent/100);h=rows([['السعر',money(base),1],['خصم '+pctText(e.percent)+' — '+e.name,'− '+money(off)],['المريض يدفع',money(r2(base-off))]]);}
  return h;}
 function paint(){var g=active(),gg=group(),show=!!g;if(!ready)return;
  host.hidden=!gg;body.hidden=!show;body.disabled=!show;
  old.hidden=gg==='card'||!gg;old.textContent=show?(g==='contract'?'الموافقة لسه ما وصلتش / نسبة تحمّل':'مش في القايمة؟'):(gg==='contract'?'رجوع: خصم / جواب / كوبون':'رجوع لقايمة الجهات');
  $('[data-x-how]').hidden=!show||!w.SSMPDDashboardHelp;
  if(!show){sel.setCustomValidity('');E.payer_total.setCustomValidity('');if(M){mf.hidden=mf.disabled=merr.hidden=diff.hidden=sum.hidden=true;}return;}
  fill(g);var e=entity();lastE=sel.value;
  chips.querySelectorAll('[data-x-pick]').forEach(function(b){var on=b.getAttribute('data-x-pick')===sel.value;b.classList.toggle('on',on);b.setAttribute('aria-pressed',String(on));});
  ways.hidden=g!=='contract'||!e;
  if(g!=='contract'){var me=modeEl(g);if(!me.checked)me.checked=true;}
  else{if(mode()==='direct'||mode()==='card')modeEl(mode()).checked=false;
   MODES.forEach(function(x){var r=modeEl(x[0]),why=wayOff(x[0],e);r.disabled=!!why&&!r.checked;r.closest('label').classList.toggle('rpk-off',!!why);r.closest('label').querySelector('small').textContent=why||x[2];});}
  var m=mode(),memOn=m==='direct'||m==='card'||m==='entity_cash';
  mem.hidden=mem.disabled=!memOn;var letter=m==='letter',docOn=letter||m==='coupon';doc.hidden=doc.disabled=!docOn;if(M)mf.hidden=mf.disabled=!docOn;
  letterOnly.forEach(function(l){l.hidden=!letter;l.querySelector('input').disabled=!letter;});$('[data-x-nol]').textContent=letter?'رقم الموافقة':'رقم الكوبون';claimL.textContent=letter?'تحمل الجهة':'قيمة الكوبون';
  if(memOn)$('[data-x-cardl]').textContent=CARD[m];
  var d=api.day();if(d){E.payer_member_until.min=d;E.payer_valid_until.min=d;}
  var cl=E.payer_claim,t=letter?+E.payer_total.value:m==='coupon'&&e?+e.coupon_total:0,big=docOn&&t>0&&+cl.value>t?(letter?'تحمل الجهة أكبر من إجمالي الجواب':'قيمة الكوبون أكبر من سعر الكشف'):'';cl.setCustomValidity(big);
  var p=problem(g,e,m)||big;
  sel.setCustomValidity(problem(g,e,m));err.hidden=!p;err.textContent=p;if(M){var pr=problem(g,e,m);err.hidden=!pr;err.textContent=pr;merr.hidden=!(big||pr&&E.service_id.value);merr.textContent=pr||big;}
  var df=differs(e,m);diff.hidden=!df;diff.textContent=df;var stop=df&&data.letter_check==='block';diff.classList.toggle('is-block',!!stop);E.payer_total.setCustomValidity(stop?df:'');
  var h=!p&&e&&m?total(e,m):'';sum.hidden=!h;sum.innerHTML=h;}
 function relabel(o,t,s){var sp=o.closest('label').querySelector('span');sp.innerHTML=esc(t)+'<small>'+esc(s)+'</small>';}
 function setup(){if(ready)return;ready=true;box.classList.add('rpk-kinds');
  relabel(cOpt,'جهة تعاقد','خصم / موافقة / كوبون');relabel(uOpt,'خصم مباشر','نقابة / نادي / حضانة / مدرسة');
  var l=document.createElement('label');l.className='rpk-opt';l.innerHTML='<input type="radio" name="payer_kind" value="union" required data-rpk-card><span>كارت خصم<small>'+esc(list('card').map(function(e){return e.name;}).slice(0,2).join(' / ')||'كروت الخصم')+'</small></span>';
  uOpt.closest('label').after(l);dOpt=l.querySelector('input');seg.classList.add('rpk-seg4');
  if(uOpt.disabled){dOpt.disabled=true;if(uOpt.closest('label').classList.contains('rpk-off'))l.classList.add('rpk-off');}
  if(ap&&ap.payer_mode&&!forced)prefill();api.paint();}
 function prefill(){forced=true;var m=ap.payer_mode;if(m==='card'&&!dOpt.disabled)dOpt.checked=true;lastE=ap.payer_entity_id||'';if(modeEl(m))modeEl(m).checked=true;E.payer_note.value=ap.payer_note||'';
  if(m==='letter'||m==='coupon'){E.payer_doc_no.value=ap.payer_coupon_no||'';E.payer_claim.value=ap.payer_claim!=null?String(+ap.payer_claim):'';
   if(m==='letter'){E.payer_total.value=ap.payer_price!=null?String(+ap.payer_price):'';E.payer_valid_until.value=ap.payer_doc_until||'';}}
  else{E.payer_member_no.value=ap.discount_card_no||'';E.payer_member_until.value=ap.discount_card_expiry||'';}}
 function load(){var k=want();if(k===key)return Promise.resolve();key=k;var my=++seq;
  return Promise.resolve(w.SSMPDDb.client.rpc('clinic_reception_entity_options',{p_workspace:api.workspace,p_service:E.service_id.value||null,p_day:api.day()||null})).then(function(r){
   if(my!==seq)return;if(r&&r.error)throw r.error;data=r&&r.data;if(!data||!data.ready)return;dataKey=k;drawn='';if(!ready)setup();else api.paint();if(api.loaded)api.loaded();})
  .catch(function(){if(my===seq)key='';});}   /* the function is not on the server yet, or no connection: the older panels stay */
 host.addEventListener('click',function(ev){var b=ev.target.closest('button');if(!b)return;
  if(b.hasAttribute('data-x-pick')){sel.value=b.getAttribute('data-x-pick');sel.dispatchEvent(new Event('change',{bubbles:true}));}
  else if(b.hasAttribute('data-x-how')){if(w.SSMPDDashboardHelp)w.SSMPDDashboardHelp.open(HELP[active()||'contract']);}
  else if(b.hasAttribute('data-x-old')){var g=group()==='contract'?'contract':'union';legacy[g]=!legacy[g];api.paint();}});
 sel.addEventListener('change',function(){var e=entity();if(active()==='contract'&&e){var want=e.default_mode&&!wayOff(e.default_mode,e)?e.default_mode:'';if(want&&(!mode()||wayOff(mode(),e))){modeEl(want).checked=true;}else if(mode()&&wayOff(mode(),e))modeEl(mode()).checked=false;}});
 box.addEventListener('change',function(ev){var t=ev.target;
  if(t.name==='payer_kind'){sel.value='';lastE='';drawn='';E.payer_member_no.value='';E.payer_member_until.value='';}
  /* a draft put back: the stored way decides between «خصم مباشر» and «كارت خصم» */
  if(t.name==='payer_mode'&&t.checked&&t.value==='card'&&dOpt&&!dOpt.checked){dOpt.checked=true;drawn='';}});
 form.addEventListener('change',function(ev){if(ev.target===E.service_id||ev.target===E.day)load();});
 return {load:load,paint:paint,handles:function(){return !!active();},ready:function(){return ready;},
  group:active,entity:entity,mode:mode,fresh:function(){return dataKey===want();},excluded:function(){return excluded(entity());},typeOf:function(contractId){var e=contractId&&data&&(data.entities||[]).find(function(x){return x.contract_id===contractId;});return e?e.type:'';}};}
/* the toast after a save */
function doneText(p,r){var pay=r&&r.patient_share!=null?' — المريض يدفع '+money(r.patient_share):'';
 return ({direct:'اتسجّل الخصم المباشر',card:'اتسجّل كارت الخصم',entity_cash:'اتسجّل خصم الجهة',letter:'اتسجّل جواب الموافقة',coupon:'اتسجّل الكوبون'}[p.payer_mode]||'اتسجّلت طريقة الدفع')+' ✓'+pay;}
w.SSMPDReceptionEntityPayer={attach:attach,doneText:doneText,offerText:offerText};
})(window);
