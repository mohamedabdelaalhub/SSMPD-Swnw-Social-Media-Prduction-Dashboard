/* «الأنواع والخصومات» (owner 2026-12-21 «موافق على التصورين، ابدأ البناء»; server 20261222100000_entity_kinds.sql), a section of جهات التعاقد.
   Tabs: جهات تعاقد / خصم مباشر / شركاء بكاش باك / كروت خصم / مقفولة. Search by name or other name, type chips, add / edit a discount,
   approve / reject / stop it, close / reopen an entity (closed = hidden from reception, never deleted). A button shows only where the server
   accepts it (can_edit, can_decide). Older contracts are not listed here: they stay in the entity's own file. */
(function(w){'use strict';
var TABS=[['contracted','جهات تعاقد'],['direct_discount','خصم مباشر'],['cashback_partner','شركاء بكاش باك'],['discount_card','كروت خصم'],['closed','مقفولة']],
    TYPES=[['union','نقابة'],['club','نادي'],['nursery','حضانة'],['school','مدرسة'],['center','مركز']],SCOPES={all:'كل الخدمات',consultation:'الكشف',other:'باقي الخدمات (غير الكشف)'};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function norm(v){return String(v||'').toLowerCase().replace(/[ً-ٰٟـ]/g,'').replace(/[أإآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').replace(/\s+/g,' ').trim();}
function day(v){return v?String(v).slice(0,10).replace(/-/g,'/'):'';}
function today(){return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}
function rpc(n,a){return Promise.resolve(w.SSMPDDb.client.rpc(n,a||{})).then(function(r){if(r&&r.error)throw r.error;return r&&r.data;});}
function toast(t){if(w.SSMPDToast)w.SSMPDToast.show(t);}
/* a sheet with ✕, Esc and «رجوع»; onsave returns a promise */
function sheet(title,html,ok,onsave){var prev=document.activeElement,m=document.createElement('div');m.className='ek-back';m.dir='rtl';
 m.innerHTML='<form class="ek-sheet" role="dialog" aria-modal="true" aria-label="'+esc(title)+'"><header><h3>'+esc(title)+'</h3><button type="button" class="ek-x" data-ek-close aria-label="إغلاق">✕</button></header><div class="ek-body">'+html+'</div><p class="ek-err" role="alert" hidden></p><footer><button type="submit" class="btn btn-primary">'+esc(ok)+'</button><button type="button" class="btn ghost" data-ek-close>رجوع</button></footer></form>';
 function close(){document.removeEventListener('keydown',key,true);m.remove();try{prev&&prev.focus();}catch(_){}}
 function key(e){if(e.key==='Escape'){e.stopPropagation();close();}}
 document.addEventListener('keydown',key,true);m.addEventListener('click',function(e){if(e.target===m||e.target.closest('[data-ek-close]'))close();});document.body.appendChild(m);
 var f=m.querySelector('form'),er=m.querySelector('.ek-err'),busy=false;
 f.addEventListener('submit',function(e){e.preventDefault();if(busy)return;busy=true;er.hidden=true;var b=f.querySelector('[type=submit]');b.disabled=true;
  Promise.resolve().then(function(){return onsave(f);}).then(function(r){close();toast((r&&r.message)||'اتحفظ ✓');},function(x){busy=false;b.disabled=false;er.hidden=false;er.textContent=(x&&x.message)||'ما اتحفظش — جرّب تاني';});});
 var first=f.querySelector('input:not([type=radio]):not([type=hidden]),textarea');if(first)first.focus();return f;}
function chips(name,opts,val,extra){return '<div class="ek-chips" role="radiogroup">'+opts.map(function(o){return '<label class="ek-chip"><input type="radio" name="'+name+'" value="'+esc(o[0])+'"'+(String(o[0])===String(val)?' checked':'')+(extra||'')+'><span>'+esc(o[1])+'</span></label>';}).join('')+'</div>';}
function render(host){var st=host._ek=host._ek||{tab:'direct_discount',q:'',type:''},data=null;
 function load(){return rpc('contracting_entity_kinds').then(function(d){data=d;if(host.isConnected)draw();}).catch(function(e){host.innerHTML='<p class="wn-empty">'+esc(/schema cache|does not exist/i.test(e.message||'')?'القسم ده لسه ما اتفعّلش على السيرفر':e.message||'تعذر التحميل')+'</p>';});}
 function cmd(a,p){return rpc('contracting_entity_kinds_command',{p_action:a,p_payload:p}).then(function(r){return load().then(function(){return r;});});}
 function find(id){return data.entities.find(function(e){return e.id===id;});}
 function svcText(t){var n=(t.excluded||[]).length;return SCOPES[t.scope]+(n?' ماعدا '+n+(n===1?' خدمة':' خدمات'):'');}
 function state(t){return t.status==='pending'?['wait',(+t.percent>30?'فوق 30٪ — ':'')+'مستني اعتماد']:t.from>today()?['wait','يبدأ '+day(t.from)]:t.to&&t.to<today()?['off','خلص '+day(t.to)]:['on','شغال'];}
 function termBtns(e,t){var h='';if(data.can_edit&&e.kind!=='closed')h+='<button type="button" class="btn ghost" data-ek-edit="'+esc(t.id)+'">تعديل</button>';
  if(t.can_decide)h+='<button type="button" class="btn btn-primary" data-ek-approve="'+esc(t.id)+'">اعتماد</button><button type="button" class="btn ghost" data-ek-reject="'+esc(t.id)+'">رفض</button>';
  if(t.status==='active'&&data.can_decide_30&&e.kind!=='closed')h+='<button type="button" class="btn ghost" data-ek-stop="'+esc(t.id)+'">إيقاف</button>';return h;}
 function row(e){var cont=(e.contracts||[])[0],now=(e.contracts||[]).some(function(c){return c.status==='active';}),T=e.terms||[];
  var other=(e.aliases||[]).concat(e.merged_names||[]).filter(function(x,i,a){return a.indexOf(x)===i&&x!==e.name;});
  return '<article class="ek-row" data-ek-row="'+esc(e.id)+'"><div class="ek-name"><b>'+esc(e.name)+'</b><small>'+esc([e.type_label!=='جهة'?e.type_label:'',e.kind==='contracted'?(now?'العقد ساري':cont?'العقد مش متفعّل':'من غير عقد'):''].filter(Boolean).join(' · '))+'</small>'+(other.length?'<small>يُعرف أيضًا باسم: '+esc(other.join('، '))+'</small>':'')+'</div>'+
   '<div class="ek-terms">'+(T.length?T.map(function(t){var s=state(t);return '<div class="ek-term"><b class="ek-pct">'+esc(+t.percent)+'٪</b><span>'+esc(svcText(t))+'<small dir="ltr">'+esc(day(t.from)+' –'+(t.to?' '+day(t.to):' …'))+'</small></span><span class="ek-pill '+s[0]+'">'+esc(s[1])+'</span><span class="ek-acts">'+termBtns(e,t)+'</span></div>';}).join(''):'<span class="ek-none">'+(e.kind==='contracted'?'مفيش خصم كاش — بجواب موافقة أو كوبون':'مفيش خصم')+'</span>')+'</div>'+
   '<div class="ek-acts">'+(data.can_edit?(e.kind==='closed'?'<button type="button" class="btn ghost" data-ek-reopen>رجّع الجهة</button>':e.kind?((!T.length||e.kind==='contracted'&&T.length<2&&T[0].scope!=='all')?'<button type="button" class="btn ghost" data-ek-addterm>+ خصم</button>':'')+'<button type="button" class="btn ghost" data-ek-shut>قفل</button>':''):'')+'</div></article>';}
 function rows(){var q=norm(st.q);return data.entities.filter(function(e){return (e.kind||'none')===st.tab&&(!st.type||e.type===st.type)&&(!q||norm([e.name].concat(e.aliases||[],e.merged_names||[]).join(' ')).indexOf(q)>=0);});}
 function list(){var L=rows();host.querySelector('[data-ek-list]').innerHTML=L.length?L.map(row).join(''):'<p class="wn-empty">مفيش جهات هنا'+(st.q||st.type?' بالبحث ده':'')+'</p>';}
 function draw(){var n=function(k){return data.entities.filter(function(e){return (e.kind||'none')===k;}).length;},tabs=TABS.concat(n('none')?[['none','نوعها مش متحدد']]:[]);if(!tabs.some(function(t){return t[0]===st.tab;}))st.tab='direct_discount';
  host.innerHTML='<div class="ek"><nav class="ek-tabs" aria-label="أنواع الجهات">'+tabs.map(function(t){return '<button type="button" data-ek-tab="'+t[0]+'" aria-pressed="'+(st.tab===t[0])+'">'+t[1]+' <small>'+n(t[0])+'</small></button>';}).join('')+'</nav>'+
   '<div class="ek-tools"><input type="search" data-ek-q placeholder="ابحث باسم الجهة…" aria-label="ابحث باسم الجهة" value="'+esc(st.q)+'">'+(st.tab==='direct_discount'?'<div class="ek-chips">'+[['','الكل']].concat(TYPES).map(function(t){return '<button type="button" class="ek-chip'+(st.type===t[0]?' on':'')+'" data-ek-type="'+t[0]+'" aria-pressed="'+(st.type===t[0])+'"><span>'+t[1]+'</span></button>';}).join('')+'</div>':'')+
   (data.can_edit?'<button type="button" class="btn btn-primary" data-ek-new>+ إضافة خصم مباشر</button>':'')+(w.SSMPDDashboardHelp?'<button type="button" class="ek-link" data-ek-how>إزاي؟</button>':'')+'</div><div data-ek-list></div></div>';list();}
 /* add (e = null) / edit a discount */
 function form(e,t){var direct=!e,ex=(t&&t.excluded||[]).slice(),scoped=e&&e.kind==='contracted',have=(e&&e.terms||[]).map(function(x){return x.scope;});
  var f=sheet(e?'خصم '+e.name:'إضافة خصم مباشر',
   (direct?'<label class="ek-f">اسم الجهة <i>*</i><input name="name" required minlength="2" maxlength="120"></label><div class="ek-f"><span>النوع <i>*</i></span>'+chips('type',TYPES,'',' required')+'</div>':'')+
   '<label class="ek-f">نسبة الخصم من قايمة سونو ٪ <i>*</i><input name="percent" type="number" min="1" max="50" step="0.5" inputmode="decimal" dir="ltr" required value="'+esc(t?+t.percent:'')+'"></label><div class="ek-chips">'+[20,30,40,50].map(function(p){return '<button type="button" class="ek-chip" data-ek-p="'+p+'"><span>'+p+'٪</span></button>';}).join('')+'</div><p class="ek-line" data-ek-line role="status"></p>'+
   (scoped&&!t?'<div class="ek-f"><span>على إيه؟ <i>*</i></span>'+chips('scope',[['all',SCOPES.all],['consultation','الكشف بس'],['other',SCOPES.other]].filter(function(s){return have.indexOf(s[0])<0&&(s[0]!=='all'||!have.length);}),have.length?'':'all',' required')+'</div>':'<input type="hidden" name="scope" value="'+esc(t?t.scope:'all')+'">')+
   '<div class="ek-f"><span>الخدمات</span>'+chips('svc',[['all','كل الخدمات'],['except','كل الخدمات ماعدا…']],ex.length?'except':'all')+'</div><div class="ek-ex" data-ek-ex><input type="search" data-ek-exq placeholder="اكتب اسم الخدمة أو كودها…" aria-label="خدمة مستثناة"><div class="ek-exr" data-ek-exr></div><div class="ek-chips" data-ek-exl></div></div>'+
   '<div class="ek-two"><label class="ek-f">الخصم من <i>*</i><input name="from" type="date" required value="'+esc(t?String(t.from).slice(0,10):today())+'"></label><label class="ek-f">الخصم لحد<input name="to" type="date" value="'+esc(t&&t.to?String(t.to).slice(0,10):'')+'"></label></div><label class="ek-f">ملاحظات<textarea name="notes" rows="2" maxlength="500">'+esc(t&&t.notes||'')+'</textarea></label>','حفظ',
   function(F){var E=F.elements,x=E.svc.value==='except';if(x&&!ex.length)throw new Error('اختار الخدمات المستثناة، أو خليها «كل الخدمات»');
    var p={percent:E.percent.value,scope:E.scope.value,excluded:x?ex:[],from:E.from.value,to:E.to.value,notes:E.notes.value};if(e)p.id=e.id;else{p.name=E.name.value;p.type=E.type.value;}
    return cmd('save_discount',p).then(function(r){if(!e){st.tab='direct_discount';st.type='';st.q='';draw();}return r;});});
  var E=f.elements,line=f.querySelector('[data-ek-line]'),exb=f.querySelector('[data-ek-ex]'),exq=f.querySelector('[data-ek-exq]'),exr=f.querySelector('[data-ek-exr]'),exl=f.querySelector('[data-ek-exl]');
  function sname(c){var s=(data.services||[]).find(function(x){return x.code===c;});return s?s.name:c;}
  function paint(){var p=+E.percent.value;f.querySelectorAll('[data-ek-p]').forEach(function(b){b.classList.toggle('on',+b.dataset.ekP===p);});var ok=p>30?data.can_decide_50:data.can_decide_30;
   line.textContent=!(p>0)?'':p>50?'أقصى نسبة 50٪':ok?'هيشتغل في الاستقبال بعد الحفظ':'هيستنى اعتماد '+(p>30?'المدير العام أو السوبر أدمن':'المدير المالي');
   exb.hidden=E.svc.value!=='except';exl.innerHTML=ex.map(function(c){return '<button type="button" class="ek-chip on" data-ek-del="'+esc(c)+'" aria-label="شيل '+esc(sname(c))+'"><span>'+esc(sname(c))+' ✕</span></button>';}).join('');
   var q=norm(exq.value);exr.innerHTML=q.length<2?'':(data.services||[]).filter(function(s){return ex.indexOf(s.code)<0&&norm(s.name+' '+s.code).indexOf(q)>=0;}).slice(0,12).map(function(s){return '<button type="button" data-ek-ad="'+esc(s.code)+'">'+esc(s.name)+' <small dir="ltr">'+esc(s.code)+'</small></button>';}).join('')||'<small>مفيش خدمة بالاسم ده</small>';}
  f.addEventListener('input',paint);f.addEventListener('change',function(ev){if(ev.target!==exq)paint();});   /* leaving the search box must not redraw the results under the pointer */
  exq.addEventListener('keydown',function(ev){if(ev.key==='Enter'){ev.preventDefault();var b=exr.querySelector('button');if(b)b.click();}});
  f.addEventListener('click',function(ev){var b=ev.target.closest('button');if(!b)return;if(b.dataset.ekP){E.percent.value=b.dataset.ekP;paint();}else if(b.dataset.ekAd){ex.push(b.dataset.ekAd);exq.value='';paint();exq.focus();}else if(b.dataset.ekDel){ex=ex.filter(function(c){return c!==b.dataset.ekDel;});paint();}});paint();}
 function why(title,ok,a,p){sheet(title,'<label class="ek-f">السبب <i>*</i><textarea name="note" rows="3" required minlength="3" maxlength="300"></textarea></label>',ok,function(F){p.note=F.elements.note.value;return cmd(a,p);});}
 host.oninput=function(e){if(e.target.hasAttribute('data-ek-q')){st.q=e.target.value;list();}};
 host.onclick=function(e){var b=e.target.closest('button');if(!b||!data)return;var r=b.closest('[data-ek-row]'),en=r&&find(r.dataset.ekRow),d=b.dataset,term=function(id){return en.terms.find(function(t){return t.id===id;});};
  if(d.ekTab){st.tab=d.ekTab;st.type='';draw();}else if('ekType' in d){st.type=d.ekType;draw();}
  else if('ekNew' in d)form(null,null);else if('ekHow' in d)w.SSMPDDashboardHelp.open('entity-kinds-discounts');
  else if(d.ekEdit)form(en,term(d.ekEdit));else if('ekAddterm' in d)form(en,null);
  else if(d.ekApprove)sheet('اعتماد خصم '+en.name,'<p class="ek-big">'+esc(+term(d.ekApprove).percent)+'٪ — '+esc(svcText(term(d.ekApprove)))+'</p>','اعتماد',function(){return cmd('approve',{term_id:d.ekApprove});});
  else if(d.ekReject)why('رفض خصم '+en.name,'رفض','reject',{term_id:d.ekReject});else if(d.ekStop)why('إيقاف خصم '+en.name,'إيقاف','stop',{term_id:d.ekStop});
  else if('ekShut' in d)sheet('قفل '+en.name,'<p class="ek-big">هتختفي من الاستقبال، وكل بياناتها محفوظة.</p>','قفل الجهة',function(){return cmd('close',{id:en.id});});
  else if('ekReopen' in d)sheet('رجوع '+en.name,'<p class="ek-big">هترجع تظهر في الاستقبال.</p>','رجّع الجهة',function(){return cmd('reopen',{id:en.id});});};
 host.innerHTML='<p role="status">جاري التحميل…</p>';return load();}
w.SSMPDEntityKinds={render:render};
})(window);
