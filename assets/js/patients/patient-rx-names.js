/* «أسماء الأدوية» (owner 2027-01-01): the manager approves once the medicine names our doctors typed in prescriptions; while the list is on, the search box of the prescription form
   (patient-rx-form.js) shows them. Names only: no dose, no alternative, no interaction. Loaded with its button in render-patients.js. Server: public.rx_drug_names_op (20270103710000). */
(function(w,d){'use strict';
if(w.SSMPDRxNames)return;
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function rpc(a,p){return Promise.resolve(w.SSMPDDb.client.rpc('rx_drug_names_op',{p_action:a,p_payload:p||{}})).then(function(r){if(r&&r.error)throw r.error;return r.data;});}
function toast(m,k){if(w.SSMPDToast)w.SSMPDToast.show(m,k||'success');}
function times(n){return n===1?'روشتة واحدة':n===2?'روشتتان':n+(n>=3&&n<=10?' روشتات':' روشتة');}
function open(){
 var b=d.createElement('div'),S={data:null,edit:null,q:'',err:false};b.className='modal-backdrop rxn-back';
 b.innerHTML='<div class="modal calm calm-one rxn" role="dialog" aria-modal="true" aria-label="أسماء الأدوية"></div>';d.body.appendChild(b);var box=b.firstChild;
 function close(){d.removeEventListener('keydown',key,true);b.remove();}
 function key(e){var m=d.querySelectorAll('.modal-backdrop');if(e.key==='Escape'&&m[m.length-1]===b){e.preventDefault();e.stopPropagation();close();}}
 function btn(a,k,t,c){return '<button type="button" class="'+(c||'calm-btn quiet')+'" data-rxn="'+a+'" data-key="'+esc(k)+'">'+t+'</button>';}
 function form(k,x){return '<form class="rxn-form" data-rxn-form="'+esc(k)+'"><label>اسم الدواء<input class="calm-input" name="name" dir="auto" required minlength="2" maxlength="200" placeholder="الاسم والتركيز كما يظهر للطبيب" value="'+esc(x.name||'')+'"></label><label>الاسم بالعربية (اختياري)<input class="calm-input" name="name_ar" maxlength="200" placeholder="الاسم التجاري بالعربية" value="'+esc(x.name_ar||'')+'"></label>'+
  '<label>الشكل (اختياري)<input class="calm-input" name="form" maxlength="100" placeholder="مثال: أقراص أو شراب" value="'+esc(x.form||'')+'"></label><div class="calm-acts"><button type="submit" class="calm-go">اعتمد الاسم</button>'+btn('cancel',k,'رجوع')+'</div></form>';}
 function row(x,wait){var off=x.status==='hidden';return '<div class="calm-row" data-rxn-row="'+esc(x.key)+'"><h4><bdi>'+esc(x.name)+'</bdi>'+(off?' <span class="calm-word">مخفي</span>':'')+'</h4><p>'+(wait?'مكتوب في '+times(+x.count):esc([x.name_ar,x.form].filter(Boolean).join('، ')))+'</p>'+
  (S.edit===x.key?form(x.key,x):'<div class="calm-acts">'+btn('edit',x.key,wait?'راجع واعتمد':off?'اعتمده':'تعديل','calm-go')+(off?btn('undo',x.key,'ألغِ الإخفاء'):btn('hide',x.key,'لا تعرضه'))+'</div>')+'</div>';}
 function match(x){var q=S.q.trim().toLowerCase();return !q||(x.name+' '+(x.name_ar||'')).toLowerCase().indexOf(q)!==-1;}
 function list(l,wait,none){var z=l.filter(match);return z.length?z.map(function(x){return row(x,wait);}).join(''):'<p class="calm-empty rxn-pad">'+(S.q?'لا يوجد اسم مطابق.':none)+'</p>';}
 function lists(){var D=S.data;return '<section class="calm-card"><div class="calm-lh"><h3>تنتظر المراجعة ('+D.waiting.length+')</h3></div>'+list(D.waiting,true,'لا توجد أسماء تنتظر المراجعة.')+'</section>'+
  '<section class="calm-card"><div class="calm-lh"><h3>الأسماء المعتمدة والمخفية ('+D.decided.length+')</h3></div>'+list(D.decided,false,'لم يُعتمد أي اسم بعد.')+'</section>';}
 function paint(){var D=S.data,X='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>',top='<div class="calm-top"><h2>أسماء الأدوية</h2><button type="button" class="calm-icon-btn" data-rxn="close" aria-label="إغلاق">'+X+'</button></div>';
  if(!D){box.innerHTML=top+'<p class="calm-empty" '+(S.err?'role="alert"':'')+'>'+(S.err?'تعذّر فتح القائمة. '+btn('again','','إعادة المحاولة'):'جارٍ التحميل…')+'</p>';return;}
  box.innerHTML=top+'<section class="calm-card"><div class="calm-lh"><h3>البحث بالاسم في الروشتة</h3><span class="calm-word'+(D.on?' ok':'')+'">'+(D.on?'يعمل':'متوقف')+'</span></div><p class="rxn-pad">'+(D.on?'الأسماء المعتمدة تظهر للطبيب أثناء الكتابة.':'لا يظهر شيء للطبيب حتى تشغّله.')+'</p><div class="calm-acts rxn-pad">'+btn(D.on?'off':'on','',D.on?'أوقفه':'شغّله',D.on?'calm-btn quiet':'calm-go')+'</div>'+
   '<details class="rxn-pad rxn-how"><summary>شرح</summary><p>هذه الأسماء كتبها أطباء المركز في الروشتات. راجع الاسم وصحّح كتابته ثم اعتمده. القائمة أسماء فقط: لا تقترح جرعة ولا بديلًا، ولا تفحص تعارض الأدوية. يمكن للطبيب دائمًا أن يكتب أي دواء يدويًا، واعتماد اسم لا يغيّر أي روشتة سابقة.</p></details></section>'+
   '<div class="rxn-bar"><label class="calm-search"><input data-rxn-q placeholder="ابحث في أسماء الأدوية" aria-label="بحث" value="'+esc(S.q)+'"></label>'+btn('new','','+ إضافة اسم','calm-btn outline')+'</div>'+(S.edit==='+'?'<section class="calm-card rxn-new">'+form('+',{})+'</section>':'')+'<div data-rxn-lists>'+lists()+'</div>';
  var i=box.querySelector('[data-rxn-form] input');if(i)i.focus();}
 function load(){S.err=false;return rpc('review').then(function(r){S.data=r;},function(){S.data=null;S.err=true;}).then(function(){if(b.isConnected)paint();});}
 function send(a,p,ok){return rpc(a,p).then(function(){S.edit=null;toast(ok);return load();}).catch(function(e){toast(e.message||'تعذّر الحفظ. حاول مرة أخرى.','error');box.querySelectorAll('button').forEach(function(x){x.disabled=false;});});}
 box.addEventListener('input',function(e){if(e.target.hasAttribute('data-rxn-q')){S.q=e.target.value;box.querySelector('[data-rxn-lists]').innerHTML=lists();}});
 box.addEventListener('submit',function(e){e.preventDefault();var f=e.target,k=f.getAttribute('data-rxn-form'),p={name:f.elements.name.value.trim(),name_ar:f.elements.name_ar.value.trim(),form:f.elements.form.value.trim()};if(k!=='+')p.key=k;f.querySelector('[type=submit]').disabled=true;send(k==='+'?'add':'approve',p,'اعتُمد الاسم');});
 box.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('[data-rxn]');if(!t)return;var a=t.getAttribute('data-rxn'),k=t.getAttribute('data-key'),x=S.data&&S.data.waiting.concat(S.data.decided).find(function(y){return y.key===k;});
  if(a==='close')return close();if(a==='again')return load();if(a==='edit'){S.edit=k;return paint();}if(a==='new'){S.edit='+';return paint();}if(a==='cancel'){S.edit=null;return paint();}
  t.disabled=true;if(a==='on'||a==='off')return send('switch',{on:a==='on'},a==='on'?'البحث يعمل الآن في الروشتة':'توقف البحث في الروشتة');
  if(a==='hide')return send('hide',{key:k,name:x&&x.name},'لن يظهر هذا الاسم');if(a==='undo')return send('undo',{key:k},'عاد الاسم إلى المراجعة');});
 b.addEventListener('click',function(e){if(e.target===b)close();});d.addEventListener('keydown',key,true);paint();return load();}
w.SSMPDRxNames={open:open};
})(window,document);
