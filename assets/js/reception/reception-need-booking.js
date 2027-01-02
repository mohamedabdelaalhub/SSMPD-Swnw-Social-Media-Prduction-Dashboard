/* «حجز موعد» on the light screen (owner 2026-12-23: «اختار طبيب ليه 10 خدمات، تتحدد 10 خدمات بتوعه بس يتحمله»), step 3 of docs in reception-need.js.
   A NEW booking on the live workspace opens on the day data and asks the server for what the employee chooses, when he chooses it:
     types a service     → the best matches (inside the chosen القسم, or the chosen doctor's own services)
     picks a service     → the doctors who do it + the packages for sale that hold it
     picks a doctor      → that doctor's services
     picks a patient     → his balance, invoices and packages; typing in «المريض» searches the server
   The window's own code is not copied: a choice is HELD until its rows are in the same lists the window already reads, then let through.
   One-way safety, as in reception-need.js: a button or a field that is not listed as «works on this» loads the FULL data first and then goes on, so a
   forgotten one is slower, never wrong. Nothing can be saved while something is still loading. Nothing here runs while the light screen is off. */
(function(w){'use strict';
var FIELDS=['day','starts_at','custom_time','source','source_evidence','duration_choice','duration_minutes','walk_in','lead_id','device_id','service_later','manual_time','manual_reason','manual_reason_kind','x_note','x_appointment_note','x_phone','patient_owner_provider_id','referrer_kind','referrer_provider_id','referrer_name','referrer_phone','referrer_clinic','referrer_specialty','external_service','external_extra','ad_code','make_lead'];
var BUTTONS='[type=submit],.modal-close,[data-rx-cancel],[data-rx-need-retry],.rx-combo-clear,[data-archive-search-btn],.rx-archive-search button,[data-archive-pick],[data-archive-change],[data-archive-phone-go],[data-archive-phone-back],[data-archive-today-open],[data-archive-today-close],[data-archive-today-pick],[data-rx-action],[data-rx-new-booking],'+
 '[data-rx-src-pick],[data-bw-back],[data-bw-quick],[data-bw-next],[data-bw-prev],[data-bw-go],[data-bw-edit],[data-bw-later],[data-bw-day],[data-bw-day-free],[data-bw-doc],[data-bw-slot],[data-bw-slots-all],[data-bw-slots-few],[data-bw-toast-x],[data-rph-skip],[data-pvs-more],[data-pvs-full]';
function db(){return w.SSMPDDb||{};}
function can(data,patientId,appointment,leadId){return !!(data&&data.light&&!appointment&&!leadId&&data.workspace&&data.workspace.mode==='live'&&db().receptionNeed&&db().receptionPatientsMoney&&(!patientId||(data.patients||[]).some(function(p){return p.id===patientId;})));}
function put(list,rows){(rows||[]).forEach(function(r){for(var i=0;i<list.length;i++)if(list[i].id===r.id){list[i]=r;return;}list.push(r);});}
function has(list,id){return (list||[]).some(function(x){return x.id===id;});}
/* the chosen doctor's own services, once they are here (a doctor the window picked by itself does not count); null = no limit */
function doctor(form){var p=form&&form.elements.provider_id;return p&&p.value&&p.value!==form.getAttribute('data-rx-auto-doc')?p.value:'';}
function only(form,data){var s=data&&data.light&&data.need;return s&&s.byDoctor[doctor(form)]||null;}
function total(form,data){var s=data&&data.light&&data.need;return s&&s.totals[doctor(form)]||0;}
function inDept(data,dept,id){var s=data&&data.light&&data.need;return !!(s&&s.byDept[dept]&&s.byDept[dept][id]);}
function doctors(data,service){var s=data&&data.light&&data.need;return s&&service&&s.doctors[service.id]||null;}
function waiting(form){return form.getAttribute('data-rx-need-wait')||'';}
var current=null;
function wire(root,form,api){var E=form.elements,D=function(){return api.data();},ws=api.workspace,known={},held=[],busy=0,open=true,full=false,seq=0,box=null,again=null;
 var need=D().need={byDoctor:{},totals:{},byDept:{},doctors:{}};(D().patients||[]).forEach(function(p){known[p.id]=1;});D().templates=D().templates||[];D().packages=D().packages||[];D().invoices=D().invoices||[];D().basic_service_ids=D().basic_service_ids||[];D().provider_service_scopes=D().provider_service_scopes||{};
 function alive(){return open&&root.isConnected;}
 function light(){return !!(D()&&D().light);}
 function say(html,role){if(box)box.remove();box=null;if(!html||!alive())return;box=document.createElement('div');box.setAttribute('data-rx-need-line','');box.setAttribute('role',role||'status');
  box.style.cssText='display:flex;flex-wrap:wrap;gap:10px;align-items:center;justify-content:space-between;min-height:44px;margin:0 16px 8px;padding:8px 14px;border-radius:12px;font-size:14px;line-height:1.8;color:#16212E;'+(role==='alert'?'background:#FDF4F2;border:1px solid #F3C6BD':'background:#F6F8FE;border:1px dashed #B9C6E6');
  box.innerHTML=html;var head=root.querySelector('.modal-head');if(head)head.after(box);else form.prepend(box);}
 function fail(retry){again=retry;say('<span>البيانات ما اتحمّلتش. اللي كتبته محفوظ.</span><button type="button" class="btn btn-primary" data-rx-need-retry>إعادة المحاولة</button>','alert');box.querySelector('button').onclick=function(){var r=again;again=null;say('');r();};}
 function ask(what,p){return Promise.resolve(db().receptionNeed(ws,what,p));}
 function option(sel,value,text){if(sel&&!Array.prototype.some.call(sel.options,function(o){return o.value===value;}))sel.add(new Option(text,value));}
 function name(id){var p=(D().patients||[]).find(function(x){return x.id===id;});return p?p.name:'—';}
 function packageOptions(){(D().packages||[]).forEach(function(p){if(p.status==='active')option(E.package_id,p.id,name(p.patient_id)+' — '+p.name);});}
 function patientOptions(rows){(rows||[]).forEach(function(p){option(E.patient_id,p.id,p.file_no+' — '+p.name);});}
 function departmentOptions(names,none){var sel=form.querySelector('[data-rx-dept]');if(!sel)return;var cur=sel.value,all=Array.prototype.map.call(sel.options,function(o){return o.value;}).filter(function(v){return v&&v!=='__none__';}),add=(names||[]).filter(function(n){return n&&all.indexOf(n)<0;}),no=none||Array.prototype.some.call(sel.options,function(o){return o.value==='__none__';});
  if(!add.length&&!none)return;all=all.concat(add).sort(function(a,b){return a.localeCompare(b,'ar');});while(sel.options.length>1)sel.remove(1);all.forEach(function(n){sel.add(new Option(n,n));});if(no)sel.add(new Option('خدمات بدون قسم','__none__'));sel.value=cur;}
 function services(r){put(D().services,r.services);(r.basic||[]).forEach(function(id){if(D().basic_service_ids.indexOf(id)<0)D().basic_service_ids.push(id);});}
 function redraw(){api.fill();}
 /* ---- held choices: let through one by one, in the order they were made ---- */
 function pass(ev){var t=ev.t;t._rxNeedPass=1;try{if(ev.click)t.click();else t.dispatchEvent(new Event(ev.type,{bubbles:ev.bubbles}));}finally{delete t._rxNeedPass;}}
 function run(){if(busy||!held.length||!alive())return;var ev=held[0];busy=1;if(ev.load!==needFull)say('<span>'+(ev.say||'جاري التحميل…')+'</span>');/* the full load says it itself */
  Promise.resolve().then(ev.load).then(function(){busy=0;if(!alive())return;held.shift();say('');if(!held.some(function(h){return h.t===ev.t&&!h.click;}))pass(ev);run();},function(){busy=0;if(alive())fail(run);});}
 function hold(e,load,words){e.stopImmediatePropagation();if(e.type==='click'||e.type==='submit')e.preventDefault();var t=e.type==='click'?e.target.closest('button'):e.target;
  /* the same field changed again while waiting: only its last value counts */
  held=held.filter(function(h,i){return (busy&&i===0)||h.t!==t||h.click;});held.push({t:t,type:e.type,click:e.type==='click',bubbles:e.bubbles,load:load,say:words});run();}
 /* ---- what each choice needs ---- */
 function needPatient(id){return Promise.resolve(db().receptionPatientsMoney(ws,{ids:[id]})).then(function(r){if(!r||!has(r.patients,id))throw new Error('patient');if(!light())return;put(D().patients,r.patients);put(D().invoices,r.invoices);put(D().packages,r.packages);known[id]=1;packageOptions();});}
 function needService(id){return Promise.all([ask('doctors',{service_id:id}),db().receptionPatientsMoney(ws,{service_id:id})]).then(function(r){if(!r[0]||!Array.isArray(r[0].doctors))throw new Error('doctors');if(!light())return;need.doctors[id]=r[0].doctors;put(D().templates,r[1]&&r[1].templates);
   /* a doctor of another department who does it: the window reads that from the doctors' lists */
   var s=D().services.find(function(x){return x.id===id;});if(s)r[0].doctors.forEach(function(d){var l=D().provider_service_scopes[d]=D().provider_service_scopes[d]||[],p=D().providers.find(function(x){return x.id===d;});if(p&&p.department!==s.department&&l.indexOf(s.code)<0)l.push(s.code);});});}
 function needDoctor(id){if(!id||need.byDoctor[id]||!light())return;var me=id;form.setAttribute('data-rx-need-wait','جاري تحميل خدمات الطبيب…');redraw();
  ask('services',{provider_id:id,limit:60}).then(function(r){if(!alive()||!light())return;services(r);var m=need.byDoctor[me]={};need.totals[me]=+r.total||0;r.services.forEach(function(s){m[s.id]=1;});form.removeAttribute('data-rx-need-wait');redraw();},function(){if(!alive())return;form.setAttribute('data-rx-need-wait','خدمات الطبيب ما اتحمّلتش. امسح الطبيب واختاره تاني.');redraw();});}
 function needFull(){return new Promise(function(ok,no){api.full(function(){afterFull();ok();},no);});}
 function afterFull(){if(full||light())return;full=true;form.removeAttribute('data-rx-need-wait');patientOptions(D().patients);packageOptions();departmentOptions((D().services||[]).concat(D().providers||[]).map(function(x){return x.department;}).filter(function(v,i,a){return v&&a.indexOf(v)===i;}),(D().services||[]).some(function(s){return !s.department;}));redraw();}
 /* ---- the gate: before every listener of the window ---- */
 function gate(e){if(!alive()||!light()){if(alive())afterFull();return;}var t=e.target;if(!t||t._rxNeedPass)return;
  if(e.type==='submit'){if(busy||held.length){e.preventDefault();e.stopImmediatePropagation();if(!again)say('<span>ثانية واحدة، البيانات لسه بتتحمّل. دوس حفظ تاني بعدها.</span>');}return;}
  if(e.type==='click'){var b=t.closest&&t.closest('button');if(!b||b._rxNeedPass||b.matches(BUTTONS)||b.closest('[role=listbox]'))return;hold(e,needFull);return;}
  if(t.closest&&t.closest('.rx-combo')&&t.type==='text')return;/* the typing box of a list, not a value */
  if(t===E.patient_id){if(t.value&&!known[t.value])hold(e,function(){return t.value&&!known[t.value]&&light()?needPatient(t.value):null;},'جاري تحميل بيانات المريض…');else if(held.length)hold(e,function(){});return;}
  if(t===E.service_id){var s=t.value&&(D().services||[]).find(function(x){return x.id===t.value;});/* a laser session that names its pulses: the package it may belong to is made of ANOTHER service (reception-package-hint.js), which one service's rows do not bring */
   var H=w.SSMPDPackageHint;if(s&&H&&H._namedPulses&&H._namedPulses(s.name)){hold(e,needFull);return;}
   if(s&&!s.placeholder&&!s._sl&&!need.doctors[t.value])hold(e,function(){return t.value&&!need.doctors[t.value]&&light()&&has(D().services,t.value)?needService(t.value):null;},'جاري تحميل الأطباء…');else if(held.length)hold(e,function(){});return;}
  if(t===E.provider_id||t.hasAttribute&&t.hasAttribute('data-rx-dept')){if(held.length)hold(e,function(){});return;}
  if(t.name==='payer_kind'&&t.value==='cash')return;
  if(!t.name||FIELDS.indexOf(t.name)<0)hold(e,needFull);}
 ['change','click','submit'].forEach(function(k){root.addEventListener(k,gate,true);});
 /* the doctor's list starts to load as soon as he is chosen; choosing him does not wait for it */
 E.provider_id.addEventListener('change',function(){if(light())setTimeout(function(){if(!alive()||!light())return;if(doctor(form))needDoctor(doctor(form));else{form.removeAttribute('data-rx-need-wait');redraw();}},0);});
 /* ---- typing ---- */
 var timer=null,patTimer=null;
 root.addEventListener('input',function(e){if(!alive()||!light())return;var t=e.target;
  if(t.id==='rx-svc-q'){var q=t.value.trim(),me=++seq;clearTimeout(timer);if(q.length<2){form.removeAttribute('data-rx-need-wait');return;}form.setAttribute('data-rx-need-wait','جاري البحث عن الخدمة…');
   timer=setTimeout(function(){var dept=(form.querySelector('[data-rx-dept]')||{}).value||'',doc=doctor(form),p={q:q,limit:40};if(doc)p.provider_id=doc;else if(dept&&dept!=='__none__')p.in_department=dept;
    ask('services',p).then(function(r){if(!alive()||!light()||me!==seq)return;services(r);if(doc){var m=need.byDoctor[doc]=need.byDoctor[doc]||{};r.services.forEach(function(s){m[s.id]=1;});}if(dept){var n=need.byDept[dept]=need.byDept[dept]||{};if(dept!=='__none__')r.services.forEach(function(s){n[s.id]=1;});}
     form.removeAttribute('data-rx-need-wait');redraw();},function(){if(!alive()||me!==seq)return;form.setAttribute('data-rx-need-wait','البحث ما كملش. اكتب الاسم تاني.');redraw();});},250);return;}
  var lab=E.patient_id.closest('label');if(lab&&lab.contains(t)&&t.closest('.rx-combo')){var pq=t.value.trim(),pm=++seq;clearTimeout(patTimer);if(pq.length<2){form.removeAttribute('data-rx-need-patient');return;}form.setAttribute('data-rx-need-patient','جاري البحث عن المريض…');
   patTimer=setTimeout(function(){ask('patients',{q:pq}).then(function(r){if(!alive()||!light()||pm!==seq)return;form.removeAttribute('data-rx-need-patient');(r.patients||[]).forEach(function(p){if(!has(D().patients,p.id))D().patients.push(p);});patientOptions(r.patients);t.dispatchEvent(new Event('rx-need-refresh'));},function(){if(alive()&&pm===seq){form.setAttribute('data-rx-need-patient','البحث ما كملش. اكتب الاسم تاني.');t.dispatchEvent(new Event('rx-need-refresh'));}});},250);}
 },true);
 (function names(){ask('departments',{}).then(function(r){if(alive()&&light())departmentOptions((r.departments||[]).map(function(x){return x.name;}),+r.no_department>0);}).catch(function(){if(alive()&&light())fail(names);});})();
 current={root:root,sync:function(){if(alive())afterFull();}};
 return current;}
/* a refresh behind the window brought the full data: its lists are the same objects, only the fixed choices need topping up */
function refreshed(){if(current&&current.root.isConnected)current.sync();}
w.SSMPDReceptionNeedBooking={can:can,wire:wire,only:only,total:total,inDept:inDept,doctors:doctors,waiting:waiting,refreshed:refreshed};
})(window);
