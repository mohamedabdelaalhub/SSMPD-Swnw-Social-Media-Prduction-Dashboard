// «مصدر حجوزات ماسا» (المالك 2026-12-01 «موافق على تصور المصدر» — docs/ui-references/mockups/masa-booking-source.html):
//  * شارة المصدر جنب «من ماسا» على كارت كل موعد اتعمل لوحده من ماسا (فيسبوك / تليفون / فيزيتا … — تحويل الدكتور باسمه).
//  * زرار «📊 حسب المصدر» في شريط الحجز التلقائي: نافذة قراءة بس (النهارده / آخر 7 أيام / الشهر ده)، عدد حجوزات ماسا لكل مصدر،
//    «تحويل دكتور» بيتفتح بأسماء الدكاترة، والدوس على أي سطر يوري حجوزاته.
// القراءة كلها من public.clinic_reception_masa_sources (صلاحية «عرض» في مساحة الاستقبال). مفيش أي كتابة هنا.
(function(){'use strict';
  var KIND={facebook:'فيسبوك',doctor_referral:'تحويل دكتور',phone:'تليفون',vezeeta:'فيزيتا',whatsapp:'واتساب',clinic:'العيادة',clinido:'كلينيدو',clinidu:'كلينيدو',akshef:'اكشف',website:'الموقع',social:'سوشيال ميديا',unknown:'مش محدد'};
  function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
  function rpc(ws,action,payload){var c=window.SSMPDDb&&window.SSMPDDb.client;if(!c||typeof c.rpc!=='function')return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_masa_sources',{p_workspace:ws,p_action:action,p_payload:payload||{}})).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر التحميل');return r&&r.data;});}
  function cairo(d){return new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(d||new Date());}
  function addDays(iso,n){var d=new Date(iso+'T12:00:00Z');d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10);}
  function isDoc(t){return t.kind==='doctor_referral'&&t.method_id>=14&&t.method_id<=56&&t.method;}
  function label(t){if(isDoc(t))return 'تحويل · '+t.method;return KIND[t.kind]||'';}
  /* the source chip: after the existing «من ماسا» chip on the appointment card (not on the short timeline row: at 390px a
     second chip squeezes the patient's name) */
  function paintTags(host,tags){(tags||[]).forEach(function(t){var txt=label(t);if(!t.appointment_id||!txt||t.kind==='unknown')return;
    host.querySelectorAll('[data-tl-card="'+t.appointment_id+'"] h4').forEach(function(el){
      if(el.querySelector('.rx-ms-tag'))return;var s=document.createElement('span');s.className='rx-ab-tag rx-ms-tag '+(t.kind==='doctor_referral'?'rx-ms-ref':'rx-ms-src');
      s.setAttribute('data-ms-kind',t.kind);s.textContent=txt;if(t.method)s.title='في ماسا: '+t.method;var m=el.querySelector('.rx-ab-masa');
      if(m&&m.parentNode===el){el.insertBefore(s,m.nextSibling);el.insertBefore(document.createTextNode(' '),s);}else{el.appendChild(document.createTextNode(' '));el.appendChild(s);}});});}
  var st={ws:null,range:'today',data:null,open:'',el:null,focus:null,busy:0};
  function period(k){var t=cairo();if(k==='week')return {from:addDays(t,-6),to:t};if(k==='month')return {from:t.slice(0,8)+'01',to:t};return {from:t,to:t};}
  function hm(iso){try{return new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit',hour12:false}).format(new Date(iso));}catch(e){return '';}}
  function dm(iso){try{return new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',day:'2-digit',month:'2-digit'}).format(new Date(iso));}catch(e){return '';}}
  function rowsOf(key){var d=st.data||{};return (d.rows||[]).filter(function(r){if(key.indexOf('doc:')===0)return r.kind==='doctor_referral'&&((r.method_id>=14&&r.method_id<=56&&r.method)||'')===key.slice(4);return r.kind===key;});}
  function list(key){if(!rowsOf(key).length)return '<p class="rx-ms-empty rx-ms-names" data-ms-names="'+esc(key)+'">الأسماء مش ظاهرة هنا — القايمة بتوري أول 500 حجز بس.</p>';return '<ul class="rx-ms-names" data-ms-names="'+esc(key)+'">'+rowsOf(key).map(function(r){return '<li><b>'+esc(r.patient_name||'—')+'</b><small>'+esc(dm(r.starts_at)+' · '+hm(r.starts_at)+(r.doctor_name?' · '+r.doctor_name:''))+'</small></li>';}).join('')+'</ul>';}
  function body(){var d=st.data;if(st.busy)return '<p class="rx-ms-empty">جاري التحميل…</p>';if(!d)return '<p class="rx-ms-empty">تعذر التحميل — جرّب تاني.</p>';
    if(!d.total)return '<p class="rx-ms-empty">مفيش حجوزات ماسا في الفترة دي.</p>';var max=Math.max.apply(null,d.groups.map(function(g){return g.count;}));
    return '<div class="rx-ms-rows">'+d.groups.map(function(g){var on=st.open===g.kind,docs=g.kind==='doctor_referral'&&(g.doctors||[]).length;
      return '<button type="button" class="rx-ms-row'+(on?' is-on':'')+(g.kind==='unknown'?' is-unk':'')+'" data-ms-g="'+esc(g.kind)+'" aria-expanded="'+on+'"><span class="rx-ms-k">'+esc(KIND[g.kind]||g.kind)+(docs?' ▾':'')+'</span><span class="rx-ms-bar"><i style="width:'+Math.max(4,Math.round(g.count*100/max))+'%"></i></span><span class="rx-ms-n">'+g.count+'</span></button>'+
        (on?(docs?'<div class="rx-ms-docs">'+g.doctors.map(function(x){var k='doc:'+(x.name||'');return '<button type="button" class="rx-ms-doc'+(st.open2===k?' is-on':'')+'" data-ms-d="'+esc(k)+'"><span>'+esc(x.name||'تحويلات اطباء (من غير اسم)')+'</span><span class="rx-ms-n">'+x.count+'</span></button>'+(st.open2===k?list(k):'');}).join('')+'</div>':list(g.kind)):'');}).join('')+'</div>'+
      '<p class="rx-ms-note">بيعدّ حجوزات ماسا اللي اتسجلت (مش الملغية): '+d.total+' حجز.'+(d.rows.length<d.total?' القايمة بتوري أول '+d.rows.length+'.':'')+'</p>';}
  function draw(){if(!st.el)return;st.el.querySelector('[data-ms-body]').innerHTML=body();st.el.querySelectorAll('[data-ms-range]').forEach(function(b){var on=b.getAttribute('data-ms-range')===st.range;b.classList.toggle('is-on',on);b.setAttribute('aria-pressed',on);});
    st.el.querySelectorAll('[data-ms-g]').forEach(function(b){b.onclick=function(){var k=b.getAttribute('data-ms-g');st.open=st.open===k?'':k;st.open2='';draw();};});
    st.el.querySelectorAll('[data-ms-d]').forEach(function(b){b.onclick=function(){var k=b.getAttribute('data-ms-d');st.open2=st.open2===k?'':k;draw();};});}
  function fetch(){st.busy++;draw();var p=period(st.range),me=st.range;return rpc(st.ws,'report',p).then(function(d){if(me===st.range)st.data=d;},function(){if(me===st.range)st.data=null;}).then(function(){st.busy--;draw();});}
  function close(){if(!st.el)return;st.el.remove();st.el=null;document.removeEventListener('keydown',onKey);if(st.focus&&st.focus.focus)try{st.focus.focus();}catch(e){}}
  function onKey(e){if(e.key==='Escape')close();}
  function open(ws){close();st.ws=ws;st.range='today';st.open='';st.open2='';st.data=null;st.focus=document.activeElement;var el=document.createElement('div');el.className='rx-ab-backdrop';el.setAttribute('data-ms-modal','');
    el.innerHTML='<div class="rx-ab-modal rx-ms-modal" role="dialog" aria-modal="true" aria-label="حجوزات ماسا حسب المصدر"><div class="rx-ab-mh"><h3>📊 حسب المصدر — حجوزات ماسا</h3><button type="button" class="btn rx-ab-x" data-ms-close aria-label="إغلاق">✕</button></div>'+
      '<div class="rx-ms-pills" role="group" aria-label="الفترة">'+[['today','النهارده'],['week','آخر 7 أيام'],['month','الشهر ده']].map(function(x){return '<button type="button" class="rx-ms-pill" data-ms-range="'+x[0]+'">'+x[1]+'</button>';}).join('')+'</div><div data-ms-body></div></div>';
    el.addEventListener('click',function(e){if(e.target===el)close();});el.querySelector('[data-ms-close]').onclick=close;
    el.querySelectorAll('[data-ms-range]').forEach(function(b){b.onclick=function(){st.range=b.getAttribute('data-ms-range');st.open='';st.open2='';st.data=null;fetch();};});
    document.body.appendChild(el);st.el=el;document.addEventListener('keydown',onKey);el.querySelector('[data-ms-close]').focus();return fetch();}
  /* called by reception-auto-book.js after it paints the sync strip and the «من ماسا» chips */
  function decorate(box,c,rows){if(!box||!c||!c.workspace)return;var sync=box.querySelector('.rx-ab-sync');
    if(sync&&!sync.querySelector('[data-ms-open]')){var b=document.createElement('button');b.type='button';b.className='btn rx-ms-open';b.setAttribute('data-ms-open','');b.textContent='📊 حسب المصدر';b.onclick=function(){open(c.workspace);};sync.appendChild(b);}
    if(!(rows||[]).some(function(r){return r.source==='masa'&&r.appointment_id;}))return Promise.resolve();
    var t=cairo();return rpc(c.workspace,'tags',{from:addDays(t,-14),to:addDays(t,47)}).then(function(d){paintTags(c.host,d&&d.tags);}).catch(function(){});}
  window.SSMPDMasaSource={decorate:decorate,open:open,close:close,labels:KIND,label:label};
})();
