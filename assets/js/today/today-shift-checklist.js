/* «مهام الشيفت اليومية» — phase 1 (owner 2026-12-18; mockup docs/ui-references/mockups/20261218-shift-checklist/, corrections:
   cutoff 16:00, «التجميل والليزر» is part of «حساب الأطباء»). Lazy-loaded by role-landing.js.
   * mountCard(host): the reception / customer-service card on the home — the list of the employee's shift (morning / evening by the
     owner-set cutoff), each row = task + state (✓ تلقائي / ✓ يدوي / لم يتم) + «افتح»; a manual task opens a small window
     «تمّت ✓» with an optional note (✕ / «رجوع»). Server: public.shift_checklist_mine() / shift_checklist_tick().
   * mountManager(host) + openFollowup(): «متابعة مهام الشيفتات» for super admin / general manager / owner — today and the last 7 days
     per employee, one employee's day (who / when / note), and «تعديل القوائم» (the lists are data: add, edit, move, hide, restore, and
     the morning / evening cutoff). Server: shift_checklist_followup() / shift_checklist_admin(). Every panel has ✕ or →. */
(function(w,d){'use strict';
var SRC={cases:'الحالات المسجّلة باسم الموظف',doctors_arrived:'حضور الأطباء أصحاب الحجوزات',confirm_today:'تأكيد حجوزات اليوم',confirm_tomorrow:'تأكيد حجوزات الغد',
 archive:'مستندات الأرشيف المرفوعة',usage_yesterday:'مستلزمات أمس غير المحتسبة على المريض',supplies_today:'مستلزمات اليوم المحتسبة على المريض',
 doctor_accounts:'طلب حساب الأطباء (يشمل التجميل والليزر)',platforms:'تسليم المنصات',day_closed:'تقفيل الوردية',social_replies:'الرد على التعليقات',promo:'قائمة الرسائل الدعائية اليومية اكتملت'};
var OPEN={journey:'تشغيل اليوم',appointments:'الحجز والاستقبال',patients:'ملفات المرضى',visits:'الزيارات والخدمات',operations:'التحصيل والمستلزمات',leads:'الليدز',comments:'التعليقات',archive:'أرشيف المرضى',accounting:'الحسابات',promo:'الرسائل الدعائية'};
var RX={journey:1,appointments:1,patients:1,visits:1,operations:1},TAB={leads:'leads',comments:'comments',archive:'patients',accounting:'accounting'};
var LIST={morning:'الصباحي',evening:'المسائي'},DAYS=['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'],SHORT=['أحد','اثنين','ثلاثاء','أربعاء','خميس','جمعة','سبت'];
/* the cutoff choices: every half hour 10:00 → 22:00, shown as «4:00 م» */
function cutOptions(cur){var o=[];for(var m=600;m<=1320;m+=30){var h=Math.floor(m/60),mm=m%60,v=(h<10?'0':'')+h+':'+(mm?'30':'00'),l=((h%12)||12)+':'+(mm?'30':'00')+' '+(h<12?'ص':'م');o.push('<option value="'+v+'"'+(v===cur?' selected':'')+'>'+l+'</option>');}return o.join('');}
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function me(){return w.SSMPDAuth&&w.SSMPDAuth.currentAdmin;}
function can(tab){var a=me();return !!(a&&w.SSMPDRoles&&w.SSMPDRoles.canSeeTab(a,tab));}
function any(list){var a=me(),R=w.SSMPDRoles;return !!(a&&R&&R.hasAnyRole&&R.hasAnyRole(a,list));}
function isManager(){return any(['super_admin','general_manager','owner']);}
function rpc(n,args){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(Error('الاتصال غير متاح'));return Promise.resolve(c.rpc(n,args||{})).then(function(r){if(!r)throw Error('تعذّر الاتصال');if(r.error){var e=Error(r.error.message||'تعذّر الحفظ');e.hint=r.error.hint;throw e;}return r.data;});}
function hm(t){if(!t)return '';var x=new Date(t);return isNaN(x)?'':new Intl.DateTimeFormat('ar-EG-u-nu-latn',{timeZone:'Africa/Cairo',hour:'numeric',minute:'2-digit'}).format(x);}
function dayName(s){var x=new Date(s+'T12:00:00Z');return isNaN(x)?s:new Intl.DateTimeFormat('ar-EG-u-nu-latn',{weekday:'long',day:'numeric',month:'long',timeZone:'UTC'}).format(x);}
function canOpen(k){if(k==='promo')return any(['reception','customer_service','super_admin','general_manager','owner']);return RX[k]?can('reception_services'):TAB[k]?can(TAB[k]):false;}
/* «الرسائل الدعائية» (phase 3) lives in its own lazily loaded file */
var PROMO_JS='assets/js/today/today-promo.js?v=h-eb8f186aa326';
function openPromo(onClose){var L=w.SSMPDLazy;return (w.SSMPDPromo?Promise.resolve():L?L.script([PROMO_JS]):Promise.reject(Error('تعذّر التحميل'))).then(function(){if(w.SSMPDPromo)w.SSMPDPromo.open({onClose:onClose});});}
function openTarget(k,onClose){if(k==='promo'){openPromo(onClose);return;}if(RX[k]&&w.SSMPDReception&&w.SSMPDReception.openSection){Promise.resolve(w.SSMPDReception.openSection(k)).catch(function(){if(w.SSMPDGotoTab)w.SSMPDGotoTab('reception_services');});return;}if(TAB[k]&&w.SSMPDGotoTab)w.SSMPDGotoTab(TAB[k]);}
function mark(s){return '<span class="sc-m sc-'+(s==='auto'?'auto':s==='manual'?'man':'no')+'" aria-hidden="true">'+(s==='none'?'':'✓')+'</span>';}
function stateWord(t){return t.state==='auto'?'تمّت — تلقائي':t.state==='manual'?'تمّت — يدوي':'لم تتم';}
function sub(t){if(t.mode==='manual')return t.state==='manual'?'علّمتها '+hm(t.at)+(t.note?' · '+t.note:''):'اضغط «تمّت» بعد إتمامها';return t.sub||'';}
/* owner 2026-12-19: every row says plainly whether the system marks it (from the data, no hand tick) or the employee does */
function kind(t){return t.mode==='auto'?'<span class="sc-kind sc-kind-auto" data-sc-kind="auto" title="يتعلّم وحده من البيانات المسجّلة، ولا يُعلَّم باليد">تلقائي</span>':'<span class="sc-kind sc-kind-man" data-sc-kind="manual" title="يعلّمه الموظف بزر «تمّت»">يُعلَّم يدويًا</span>';}

/* ---------- the employee's card ---------- */
function cardHtml(v){var pct=v.total?Math.round(100*v.done/v.total):0;
 return '<section class="rl-card sc-card" data-sc-card data-sc-list="'+esc(v.list)+'"><div class="sc-hd"><div><h3>مهام الشيفت '+esc(LIST[v.list]||'')+'</h3><p class="rl-sub">'+(v.opened_at?'من '+esc(hm(v.opened_at))+' · ':'لم تُفتح وردية بعد · ')+'<b data-sc-count>'+v.done+' من '+v.total+'</b></p></div><span class="sc-chip sc-'+esc(v.list)+'">'+esc(LIST[v.list]||'')+'</span></div>'+
  '<div class="sc-prog" role="progressbar" aria-valuemin="0" aria-valuemax="'+v.total+'" aria-valuenow="'+v.done+'"><i style="width:'+pct+'%"></i></div>'+
  '<ul class="sc-rows">'+v.tasks.map(function(t){return '<li class="sc-row" data-sc-row="'+esc(t.id)+'" data-sc-state="'+esc(t.state)+'">'+mark(t.state)+'<div class="sc-tx"><b>'+esc(t.title)+'</b><small>'+kind(t)+esc(sub(t))+'</small><span class="sc-sr">'+esc(stateWord(t))+'</span></div><div class="sc-acts">'+
   (t.mode==='manual'?(t.state==='manual'?'<button type="button" class="sc-go sc-ghost" data-sc-untick="'+esc(t.id)+'">تراجع</button>':'<button type="button" class="sc-go" data-sc-tick="'+esc(t.id)+'">تمّت</button>'):'')+
   (t.open&&canOpen(t.open)?'<button type="button" class="sc-go" data-sc-open="'+esc(t.open)+'" title="'+esc(OPEN[t.open]||'')+'">افتح</button>':'')+'</div></li>';}).join('')+'</ul>'+
  '<p class="sc-legend">«تلقائي» = يتعلّم وحده من البيانات المسجّلة ولا يُعلَّم باليد · «يُعلَّم يدويًا» = اضغط «تمّت» بعد إتمامها · ✓ أخضر = عرفه النظام · ✓ أزرق = علّمه الموظف · دائرة فارغة = لم يتم.</p><p class="sc-err" data-sc-err hidden></p></section>';}
function sheet(t,onDone){var box=d.createElement('div');box.className='sc-dim';box.setAttribute('data-sc-sheet','');
 box.innerHTML='<div class="sc-sheet" role="dialog" aria-modal="true" aria-label="'+esc(t.title)+'"><div class="sc-sh-hd"><b>'+esc(t.title)+'</b><button type="button" class="sc-x" data-sc-x aria-label="إغلاق">✕</button></div>'+
  '<p class="sc-note">لا يستطيع النظام معرفة هذه المهمة تلقائيًا. علّمها بعد إتمامها.</p><label class="sc-lbl">ملاحظة (اختيارية)<input type="text" maxlength="300" data-sc-note></label>'+
  '<button type="button" class="btn rl-main" data-sc-done>تمّت ✓</button><button type="button" class="btn" data-sc-back>رجوع</button><p class="sc-err" data-sc-serr hidden></p></div>';
 function close(){d.removeEventListener('keydown',key);box.remove();}function key(e){if(e.key==='Escape')close();}
 box.addEventListener('click',function(e){if(e.target===box)close();});box.querySelector('[data-sc-x]').onclick=close;box.querySelector('[data-sc-back]').onclick=close;
 box.querySelector('[data-sc-done]').onclick=function(){var b=this,er=box.querySelector('[data-sc-serr]');b.disabled=true;er.hidden=true;
  onDone(box.querySelector('[data-sc-note]').value).then(close,function(e){b.disabled=false;er.textContent=e.message;er.hidden=false;});};
 d.addEventListener('keydown',key);d.body.appendChild(box);var inp=box.querySelector('[data-sc-note]');if(inp.focus)inp.focus();return box;}
function mountCard(host){if(!host)return Promise.resolve();var serial=host.__sc=(host.__sc||0)+1;
 function draw(v){if(host.__sc!==serial||!host.isConnected)return;if(!v||!v.show){host.hidden=true;host.innerHTML='';return;}host.innerHTML=cardHtml(v);host.hidden=false;wire(v);}
 function fail(e){var er=host.querySelector('[data-sc-err]');if(er){er.textContent=e.message;er.hidden=false;}}
 function tick(id,done,note){return rpc('shift_checklist_tick',{p_task:id,p_done:done,p_note:note||null}).then(draw,function(e){if(e.hint==='stale')load();throw e;});}
 function wire(v){var byId={};v.tasks.forEach(function(t){byId[t.id]=t;});
  host.querySelectorAll('[data-sc-open]').forEach(function(b){b.onclick=function(){openTarget(b.dataset.scOpen,load);};});
  host.querySelectorAll('[data-sc-tick]').forEach(function(b){b.onclick=function(){sheet(byId[b.dataset.scTick],function(note){return tick(b.dataset.scTick,true,note);});};});
  host.querySelectorAll('[data-sc-untick]').forEach(function(b){b.onclick=function(){b.disabled=true;tick(b.dataset.scUntick,false).catch(function(e){b.disabled=false;fail(e);});};});}
 function load(){return rpc('shift_checklist_mine').then(draw,function(){draw(null);});}
 return load();}

/* ---------- managers: entry on the home ---------- */
function mountManager(host){if(!host||!isManager()){if(host){host.hidden=true;host.innerHTML='';}return;}
 host.innerHTML='<section class="rl-card sc-mgr" data-sc-mgr><h3>متابعة مهام الشيفتات</h3><p class="rl-sub">ما أنجزه كل موظف اليوم وآخر 7 أيام، وتعديل القوائم.</p><div class="rl-acts"><button type="button" class="btn rl-main" data-sc-follow>افتح المتابعة</button><button type="button" class="btn" data-sc-edit>تعديل القوائم</button><button type="button" class="btn" data-sc-promo>الرسائل الدعائية</button></div></section>';
 host.hidden=false;host.querySelector('[data-sc-follow]').onclick=function(){openFollowup();};host.querySelector('[data-sc-edit]').onclick=function(){openFollowup('edit');};host.querySelector('[data-sc-promo]').onclick=function(){openPromo(function(){promoWait(host);});};promoWait(host);}
/* the managers' card says so while the promotional text still waits for this month's offer («...») */
function promoWait(host){rpc('promo_admin',{p_action:'get',p:{}}).then(function(s){if(!host.isConnected)return;var old=host.querySelector('[data-sc-promo-wait]');if(old)old.remove();if(!s||s.ready)return;
 var n=d.createElement('p');n.className='pr-wait';n.setAttribute('data-sc-promo-wait','');n.textContent='نص الرسائل الدعائية ينتظر عرض هذا الشهر — لا يمكن الإرسال قبل كتابته. اضغط «الرسائل الدعائية» ثم «تعديل النص».';
 var acts=host.querySelector('[data-sc-mgr] .rl-acts');if(acts)acts.parentNode.insertBefore(n,acts);},function(){});}

/* ---------- managers: one full-screen panel with views (today / week / one day / lists / one task) ---------- */
function panel(){var old=d.querySelector('[data-sc-panel]');if(old)old.remove();var p=d.createElement('div');p.className='sc-panel';p.setAttribute('data-sc-panel','');p.setAttribute('role','dialog');p.setAttribute('aria-modal','true');
 p.innerHTML='<div class="sc-p-bar"><button type="button" class="sc-x" data-sc-pback aria-label="إغلاق">✕</button><h2 data-sc-ptitle>متابعة مهام الشيفتات</h2><span></span></div><div class="sc-p-body" data-sc-pbody></div>';
 d.body.appendChild(p);return p;}
function openFollowup(start){if(!isManager())return;var p=panel(),body=p.querySelector('[data-sc-pbody]'),title=p.querySelector('[data-sc-ptitle]'),back=p.querySelector('[data-sc-pback]'),stack=[],data=null,admin=null,tab='today',list='morning';
 function close(){d.removeEventListener('keydown',key);p.remove();}function key(e){if(e.key==='Escape')goBack();}d.addEventListener('keydown',key);
 function show(view,arg,push){if(push!==false&&stack.length===0||push)stack.push([view,arg]);back.textContent=stack.length>1?'→':'✕';back.setAttribute('aria-label',stack.length>1?'رجوع':'إغلاق');VIEWS[view](arg);}
 function goBack(){if(stack.length>1){stack.pop();var t=stack[stack.length-1];show(t[0],t[1],false);}else close();}
 back.onclick=goBack;
 function err(m){body.insertAdjacentHTML('beforeend','<p class="sc-err">'+esc(m)+'</p>');}
 function today(){return data&&data.today;}
 function loadFollow(){body.innerHTML='<p class="sc-note">جارِ التحميل…</p>';var t=w.SSMPDBusinessDay?w.SSMPDBusinessDay.today():new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());
  var f=new Date(t+'T12:00:00Z');f.setUTCDate(f.getUTCDate()-6);return rpc('shift_checklist_followup',{p_from:f.toISOString().slice(0,10),p_to:t}).then(function(r){data=r;},function(e){body.innerHTML='';err(e.message);throw e;});}
 function seg(){return '<div class="sc-seg" role="tablist"><button type="button" role="tab" data-sc-tab="today" class="'+(tab==='today'?'on':'')+'">اليوم</button><button type="button" role="tab" data-sc-tab="week" class="'+(tab==='week'?'on':'')+'">آخر 7 أيام</button></div>';}
 function rowsOf(day){return (data.rows||[]).filter(function(r){return r.day===day;});}
 function pct(r){return r.total?Math.round(100*r.done/r.total):0;}
 function level(r){var miss=r.total-r.done;return miss===0?'g':miss<=2?'y':'r';}
 var VIEWS={
  follow:function(){title.textContent='متابعة مهام الشيفتات';(data?Promise.resolve():loadFollow()).then(function(){
   var html=seg()+'<div class="rl-acts"><button type="button" class="btn" data-sc-edit>تعديل القوائم</button></div>';
   if(tab==='today'){var rs=rowsOf(today());html+=rs.length?rs.map(function(r){var miss=r.tasks.filter(function(t){return t.state==='none';}).map(function(t){return t.title;});
     return '<button type="button" class="sc-emp" data-sc-emp="'+esc(r.admin_id+'|'+r.day)+'"><span class="sc-hd"><b>'+esc(r.name)+' — '+esc(LIST[r.list]||'')+'</b><span class="sc-chip sc-'+level(r)+'">'+r.done+' من '+r.total+'</span></span><span class="sc-prog"><i style="width:'+pct(r)+'%"></i></span><small>'+(miss.length?'لم يتم: '+esc(miss.join(' · ')):'كل المهام تمّت')+'</small></button>';}).join(''):'<p class="sc-note">لم يفتح أحد وردية اليوم بعد.</p>';}
   else{var days=[];for(var i=6;i>=0;i--){var x=new Date(today()+'T12:00:00Z');x.setUTCDate(x.getUTCDate()-i);days.push(x.toISOString().slice(0,10));}
    var people={};(data.rows||[]).forEach(function(r){(people[r.admin_id]=people[r.admin_id]||{name:r.name,by:{}}).by[r.day]=r;});var ids=Object.keys(people);
    html+=ids.length?'<div class="sc-tbl-wrap"><table class="sc-tbl"><thead><tr><th>الموظف</th>'+days.map(function(s){return '<th>'+esc(SHORT[new Date(s+'T12:00:00Z').getUTCDay()])+'<small>'+esc(String(+s.slice(8)))+'</small></th>';}).join('')+'</tr></thead><tbody>'+
     ids.map(function(id){var pp=people[id];return '<tr><td>'+esc(pp.name)+'</td>'+days.map(function(s){var r=pp.by[s];return '<td>'+(r?'<button type="button" class="sc-dot sc-'+level(r)+'" data-sc-emp="'+esc(id+'|'+s)+'" aria-label="'+esc(dayName(s)+': '+r.done+' من '+r.total)+'"></button>':'<span class="sc-dot sc-n" aria-label="لا شيفت"></span>')+'</td>';}).join('')+'</tr>';}).join('')+'</tbody></table></div>'+
     '<p class="sc-note"><span class="sc-dot sc-g"></span> كل المهام · <span class="sc-dot sc-y"></span> ناقص 1–2 · <span class="sc-dot sc-r"></span> ناقص 3 أو أكثر · <span class="sc-dot sc-n"></span> لا شيفت</p>':'<p class="sc-note">لا توجد ورديات في آخر 7 أيام.</p>';}
   body.innerHTML=html;
   body.querySelectorAll('[data-sc-tab]').forEach(function(b){b.onclick=function(){tab=b.dataset.scTab;VIEWS.follow();};});
   body.querySelectorAll('[data-sc-emp]').forEach(function(b){b.onclick=function(){show('day',b.dataset.scEmp,true);};});
   body.querySelector('[data-sc-edit]').onclick=function(){show('lists',null,true);};}).catch(function(){});},
  day:function(key){var k=String(key).split('|'),r=(data.rows||[]).filter(function(x){return x.admin_id===k[0]&&x.day===k[1];})[0];title.textContent='تفاصيل اليوم';if(!r){body.innerHTML='<p class="sc-note">لا توجد بيانات.</p>';return;}
   body.innerHTML='<div class="sc-hd sc-box"><b>'+esc(r.name)+' — '+esc(dayName(r.day))+' — '+esc(LIST[r.list]||'')+'</b><span class="sc-chip sc-'+level(r)+'">'+r.done+' من '+r.total+'</span></div><ul class="sc-rows sc-box">'+
    r.tasks.map(function(t){return '<li class="sc-row">'+mark(t.state)+'<div class="sc-tx"><b>'+esc(t.title)+'</b><small>'+esc(t.mode==='manual'?(t.state==='manual'?'يدوي · '+hm(t.at)+(t.note?' · «'+t.note+'»':''):'لم يتم'):(t.sub||''))+'</small><span class="sc-sr">'+esc(stateWord(t))+'</span></div></li>';}).join('')+'</ul><p class="sc-note">«يدوي» يعرض وقت التعليم والملاحظة.</p>';},
  lists:function(){title.textContent='قوائم مهام الشيفت';body.innerHTML='<p class="sc-note">جارِ التحميل…</p>';rpc('shift_checklist_admin',{p_action:'list',p:{}}).then(function(a){admin=a;drawLists();},function(e){body.innerHTML='';err(e.message);});},
  task:function(id){var t=id&&admin.tasks.filter(function(x){return x.id===id;})[0]||{list:list,mode:'manual',title:'',weekdays:null};title.textContent=t.id?'تعديل مهمة':'مهمة جديدة';
   body.innerHTML='<form class="sc-form" data-sc-form><label class="sc-lbl">اسم المهمة<input name="title" required minlength="2" maxlength="120" value="'+esc(t.title)+'"></label>'+
    '<label class="sc-lbl">طريقة المتابعة<select name="mode"><option value="manual"'+(t.mode==='manual'?' selected':'')+'>يدوي — يعلّمها الموظف</option><option value="auto"'+(t.mode==='auto'?' selected':'')+'>تلقائي — يعرفها النظام</option></select></label>'+
    '<label class="sc-lbl" data-sc-src>يُعتبر تمّ عندما<select name="source"><option value="">اختر مصدرًا</option>'+Object.keys(SRC).map(function(k){return '<option value="'+k+'"'+(t.source===k?' selected':'')+'>'+esc(SRC[k])+'</option>';}).join('')+'</select></label>'+
    '<label class="sc-lbl">الشاشة التي يفتحها «افتح»<select name="open"><option value="">بدون</option>'+Object.keys(OPEN).map(function(k){return '<option value="'+k+'"'+(t.open===k?' selected':'')+'>'+esc(OPEN[k])+'</option>';}).join('')+'</select></label>'+
    '<fieldset class="sc-days"><legend>الأيام (بدون اختيار = كل يوم)</legend>'+DAYS.map(function(n,i){return '<label><input type="checkbox" name="day" value="'+i+'"'+(t.weekdays&&t.weekdays.indexOf(i)>=0?' checked':'')+'>'+esc(n)+'</label>';}).join('')+'</fieldset>'+
    '<button type="submit" class="btn rl-main" data-sc-save>حفظ</button><button type="button" class="btn" data-sc-cancel>رجوع</button>'+(t.id?'<button type="button" class="btn sc-ghost" data-sc-hide>إخفاء المهمة</button>':'')+
    '<p class="sc-note">إخفاء المهمة يوقفها من القوائم فورًا ولا يحذف سجلّها.</p><p class="sc-err" data-sc-ferr hidden></p></form>';
   var f=body.querySelector('[data-sc-form]'),src=body.querySelector('[data-sc-src]');function sync(){src.hidden=f.elements.mode.value!=='auto';}f.elements.mode.onchange=sync;sync();
   function fail(e){var x=body.querySelector('[data-sc-ferr]');x.textContent=e.message;x.hidden=false;}
   function act(action,payload){return rpc('shift_checklist_admin',{p_action:action,p:payload}).then(function(a){admin=a;data=null;goBack();},fail);}
   body.querySelector('[data-sc-cancel]').onclick=goBack;
   if(t.id)body.querySelector('[data-sc-hide]').onclick=function(){act('hide',{id:t.id});};
   f.addEventListener('submit',function(e){e.preventDefault();var mode=f.elements.mode.value,src2=f.elements.source.value;if(mode==='auto'&&!src2){fail(Error('اختر المصدر الذي يعرف منه النظام أن المهمة تمّت'));return;}
    var days=[].slice.call(f.querySelectorAll('input[name=day]:checked')).map(function(x){return +x.value;});
    act('save',{id:t.id||null,list:t.list||list,title:f.elements.title.value.trim(),mode:mode,source:mode==='auto'?src2:null,open:f.elements.open.value||null,weekdays:days.length&&days.length<7?days:null});});}
 };
 function drawLists(){var rows=admin.tasks.filter(function(t){return t.list===list;}).sort(function(a,b){return a.position-b.position;}),live=rows.filter(function(t){return !t.hidden;}),hid=rows.filter(function(t){return t.hidden;});
  body.innerHTML='<div class="sc-seg" role="tablist">'+Object.keys(LIST).map(function(k){return '<button type="button" role="tab" data-sc-list="'+k+'" class="'+(list===k?'on':'')+'">'+esc(LIST[k])+'</button>';}).join('')+'</div>'+
   '<ul class="sc-ed sc-box">'+live.map(function(t,i){return '<li data-sc-ed="'+esc(t.id)+'"><span class="sc-ed-n">'+esc(t.title)+(t.weekdays?'<small>'+esc(t.weekdays.map(function(x){return DAYS[x];}).join('، '))+'</small>':'')+'</span><span class="sc-chip '+(t.mode==='auto'?'sc-g':'sc-b')+'">'+(t.mode==='auto'?'تلقائي':'يدوي')+'</span>'+
    '<button type="button" class="sc-ic" data-sc-up="'+esc(t.id)+'" aria-label="لأعلى"'+(i===0?' disabled':'')+'>▲</button><button type="button" class="sc-ic" data-sc-down="'+esc(t.id)+'" aria-label="لأسفل"'+(i===live.length-1?' disabled':'')+'>▼</button><button type="button" class="sc-ic" data-sc-ed-open="'+esc(t.id)+'" aria-label="تعديل">✎</button></li>';}).join('')+'</ul>'+
   '<button type="button" class="btn" data-sc-add>+ أضف مهمة</button>'+
   (hid.length?'<details class="sc-box"><summary>مهام مخفية ('+hid.length+')</summary><ul class="sc-ed">'+hid.map(function(t){return '<li><span class="sc-ed-n">'+esc(t.title)+'</span><button type="button" class="btn" data-sc-restore="'+esc(t.id)+'">إرجاع</button></li>';}).join('')+'</ul></details>':'')+
   '<form class="sc-box sc-cut" data-sc-cut><label class="sc-lbl">بداية الشيفت المسائي — مَن يفتح ورديته بعدها يرى قائمة المسائي<select name="t" required>'+cutOptions(admin.evening_from)+'</select></label><button type="submit" class="btn">حفظ الفاصل</button></form><p class="sc-err" data-sc-lerr hidden></p>';
  function fail(e){var x=body.querySelector('[data-sc-lerr]');x.textContent=e.message;x.hidden=false;}
  function act(action,payload){return rpc('shift_checklist_admin',{p_action:action,p:payload}).then(function(a){admin=a;data=null;drawLists();},fail);}
  body.querySelectorAll('[data-sc-list]').forEach(function(b){b.onclick=function(){list=b.dataset.scList;drawLists();};});
  body.querySelectorAll('[data-sc-up]').forEach(function(b){b.onclick=function(){act('move',{id:b.dataset.scUp,dir:'up'});};});
  body.querySelectorAll('[data-sc-down]').forEach(function(b){b.onclick=function(){act('move',{id:b.dataset.scDown,dir:'down'});};});
  body.querySelectorAll('[data-sc-restore]').forEach(function(b){b.onclick=function(){act('restore',{id:b.dataset.scRestore});};});
  body.querySelectorAll('[data-sc-ed-open]').forEach(function(b){b.onclick=function(){show('task',b.dataset.scEdOpen,true);};});
  body.querySelector('[data-sc-add]').onclick=function(){show('task',null,true);};
  body.querySelector('[data-sc-cut]').addEventListener('submit',function(e){e.preventDefault();act('settings',{evening_from:e.target.elements.t.value});});}

 if(start==='edit'){stack.push(['lists',null]);VIEWS.lists();back.textContent='✕';}else show('follow');
 return p;}
w.SSMPDShiftChecklist={mountCard:mountCard,mountManager:mountManager,openFollowup:openFollowup,isManager:isManager};
})(window,document);
