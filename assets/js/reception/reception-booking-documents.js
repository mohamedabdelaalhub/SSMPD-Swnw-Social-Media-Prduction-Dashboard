/* «مستندات الحجز» (owner 2026-12-24; server 20270103410000_booking_documents.sql). Loaded by reception-booking-wizard.js only
   when its own switch is on for me and the workspace is live. Functions not on the server → nothing here shows and today's «مستندات المريض» box is all there is.
   - panel(form, ctx): step 2 of «حجز موعد» / «تعديل الحجز»: the papers this payer needs, by type, each with its state and its upload. Never stops a booking.
   - send(result): after the save, each chosen file goes up the existing way (db.uploadPatientFile → patient archive) and is linked to the booking with its type.
     Whatever fails, the booking stays saved; its papers window opens on what is missing.
   - decorate(ctx, section): «مستندات ناقصة» on the booking's card, and the requests waiting for a manager.
   - open(appointment): the papers of one booking: upload + link, confirm a file already in the archive, unlink with a reason, ask to come in without them,
     and the manager's answer with a written reason. What is needed / there / allowed is the server's answer. The server alone stops an arrival (switch on «refuse»); refused() knows its answer. */
(function(w,d){'use strict';
var FN='clinic_reception_booking_documents',LABEL={national_id:'صورة البطاقة',birth_certificate:'شهادة الميلاد',coverage_card:'كارنيه الجهة',approval_letter:'جواب الموافقة',coupon:'صورة الكوبون'},
    /* category + label of the existing upload; the labels are the ones the server reads back as a guess */
    UP={national_id:['id_document','صورة البطاقة أو تحقيق الشخصية أو شهادة الميلاد (أقل من 16 سنة)'],birth_certificate:['id_document','صورة شهادة ميلاد الطفل (أقل من 16 سنة) للموافقات'],
     coverage_card:['insurance','صورة كارنيه العلاج أو النقابة أو التأمين أو جهة التعاقد'],approval_letter:['insurance','صورة الموافقة أو خطاب التحمل'],coupon:['insurance','صورة الكوبون']},
    STATE={ok:['موجودة ✓','ok'],missing:['ناقصة','no'],rejected:['اترفضت في المراجعة','no'],expired:['الكارنيه منتهي','no'],other_entity:['لجهة تانية','no'],no_expiry:['محتاج تاريخ الانتهاء','no'],chosen:['هتترفع مع الحجز','go'],maybe:['لو مش في الملف','q']},
    MAX=15*1024*1024,ready={},states={},failed={},noReview={};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
function rpc(name,args){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c||!c.rpc)return Promise.reject(new Error('الاتصال مش جاهز'));return Promise.resolve(c.rpc(name,args)).then(function(r){if(r&&r.error)throw new Error(r.error.message||'تعذر الحفظ');return r?r.data:null;});}
function read(ws,id){return rpc(FN,{p_workspace:ws,p_appointment:id});}
function cmd(ws,action,p){return rpc(FN+'_command',{p_workspace:ws,p_action:action,p_payload:p}).then(function(r){return r;});}
/* a text the staff can read, whatever came back */
function say(e){var m=e&&e.message||'';return /[\u0600-\u06FF]/.test(m)?m:'الاتصال اتقطع — جرّب تاني';}
/* are the functions on this server? Asked once, with a booking that cannot exist: only the function itself can answer «الحجز مش موجود» */
function available(ws){if(!ws)return Promise.resolve(false);if(!ready[ws])ready[ws]=read(ws,'00000000-0000-0000-0000-000000000000').then(function(){return true;},function(e){var ok=/الحجز مش موجود/.test(e&&e.message||'');if(!ok)delete ready[ws];return ok;});return ready[ws];}
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'success');}
function names(list){return (list||[]).map(function(t){return LABEL[t]||t;}).join('، ');}
function child(p,day){if(!p||!p.birth_date)return false;var b=String(p.birth_date).slice(0,10);return b>(+String(day).slice(0,4)-16)+String(day).slice(4,10);}
function pick(type){return w.SSMPDUploadBox?w.SSMPDUploadBox.html({attr:'data-bdx-file aria-label="'+esc(LABEL[type])+'"',accept:'image/*,application/pdf',kind:'document',compact:true,take:'📷 صوّر',pick:'🖼 اختار ملف',wrap:'data-ub-label="'+esc(LABEL[type])+'" data-ub-max="'+MAX+'"'}):'<input type="file" data-bdx-file accept="image/*,application/pdf" aria-label="'+esc(LABEL[type])+'">';}
function expiry(v){return '<label class="bdx-exp">ينتهي في<input type="date" data-bdx-exp value="'+esc(v||'')+'"></label>';}
function chip(s){var x=STATE[s]||[s,'no'];return '<span class="bdx-chip is-'+x[1]+'" data-bdx-state="'+esc(s)+'">'+x[0]+'</span>';}
/* one file: up to the patient's archive, then linked to the booking */
function putOne(ws,apId,archive,type,file,exp){if(!archive)return Promise.reject(new Error('ملف المريض مش مربوط بأرشيف المرضى'));if(file.size>MAX)return Promise.reject(new Error('الملف أكبر من 15 ميجا'));
 var fd=new FormData();fd.append('patient_id',archive);fd.append('category',UP[type][0]);fd.append('other_description',UP[type][1]);fd.append('file',file);
 return Promise.resolve(w.SSMPDDb.uploadPatientFile(fd)).then(function(r){var id=r&&r.file&&r.file.id;if(!id)throw new Error('الملف ما اترفعش');return link(ws,apId,id,type,exp);});}
function link(ws,apId,fileId,type,exp){var p={appointment_id:apId,file_id:fileId,type:type};if(type==='coverage_card'&&exp)p.card_expiry=exp;return cmd(ws,'link',p);}

/* ---------- step 2 ---------- */
/* what this payer needs, the same rule as the server's (which decides after the save) */
function needs(form,ctx){var i=form._rpkInfo?form._rpkInfo():{},E=form.elements,p=((ctx.data||{}).patients||[]).find(function(x){return x.id===(E.patient_id&&E.patient_id.value);}),day=E.day&&E.day.value||'',who=child(p,day)?'birth_certificate':'national_id';
 if(i.type!=='contract')return [];if(i.way==='letter')return [who,'coverage_card','approval_letter'];if(i.way==='coupon')return [who,'coverage_card','coupon'];
 if(i.way==='percent'){if(i.pend)return [who,'coverage_card'];if(+(E.payer_coverage_percent&&E.payer_coverage_percent.value)>0)return [who,'coverage_card','approval_letter'];}return [];}
function panel(form,ctx){if(!form||form.querySelector('[data-bdx]'))return null;var ws=ctx.workspace,ap=ctx.appointment||null,box=d.createElement('section'),drawn='',known={},knownFor='',keep={};
 box.className='bdx';box.setAttribute('data-bdx','');box.setAttribute('data-wide','');box.hidden=true;box.innerHTML='<h5 class="bw-sec">مستندات الجهة</h5><div data-bdx-rows></div>';
 var host=box.querySelector('[data-bdx-rows]'),foot=form.querySelector(':scope > footer');form.insertBefore(box,foot);
 function row(t){return box.querySelector('[data-bdx-row="'+t+'"]');}
 function fileOf(t){var r=row(t),i=r&&r.querySelector('[data-bdx-file]');return i&&i.files&&i.files[0]||null;}
 function expOf(t){var r=row(t),i=r&&r.querySelector('[data-bdx-exp]');return i&&i.value||'';}
 function state(t){if(fileOf(t))return 'chosen';var i=form._rpkInfo?form._rpkInfo():{};if(known[t]&&form.elements.patient_id.value===ap.patient_id&&(t==='national_id'||t==='birth_certificate'||i.way==='percent'||i.key===knownFor))return known[t];if(t==='approval_letter'&&form.elements.payer_proof_path&&!form.elements.payer_proof_path.matches(':disabled')&&form.elements.payer_proof_path.value)return 'ok';return t==='approval_letter'||t==='coupon'?'missing':'maybe';}
 function mark(){Array.prototype.forEach.call(host.children,function(r){var t=r.getAttribute('data-bdx-row'),c=r.querySelector('[data-bdx-state]'),s=state(t);if(c.getAttribute('data-bdx-state')!==s)c.outerHTML=chip(s);r.classList.toggle('is-ok',s==='ok'||s==='chosen');});}
 /* the rows of the types that stay are kept as they are: a chosen file is not lost by another change on the page */
 function paint(){var L=needs(form,ctx),i=form._rpkInfo?form._rpkInfo():{},key=(form.elements.patient_id&&form.elements.patient_id.value)+'|'+i.key;
  if(keep.key!==undefined&&keep.key!==key){host.innerHTML='';drawn='';}keep.key=key;
  if(L.join()!==drawn){drawn=L.join();Array.prototype.slice.call(host.children).forEach(function(r){if(L.indexOf(r.getAttribute('data-bdx-row'))<0)r.remove();});
   L.forEach(function(t,n){if(row(t))return;var r=d.createElement('div');r.className='bdx-row';r.setAttribute('data-bdx-row',t);r.innerHTML='<div class="bdx-h"><b>'+esc(LABEL[t])+'</b>'+chip('missing')+'</div>'+pick(t)+(t==='coverage_card'?expiry(''):'');host.insertBefore(r,host.children[n]||null);});}
  box.hidden=!L.length;mark();var t=form.querySelector('.bw-rxd-t b');if(t)t.textContent=L.length?'مستندات تانية':'مستندات المريض';}
 box.addEventListener('change',function(e){if(e.target.matches('[data-bdx-file],[data-bdx-exp]')){e.stopPropagation();mark();}});
 form.addEventListener('change',function(){setTimeout(function(){if(form.isConnected)paint();},0);});form.addEventListener('click',function(e){if(e.target.closest&&e.target.closest('[data-rpk]'))setTimeout(paint,0);});form.addEventListener('input',function(e){if(e.target.name==='payer_coverage_percent')paint();});
 /* an old booking: what the server already has for it */
 if(ap)read(ws,ap.id).then(function(s){knownFor=s.entity_id;(s.required||[]).forEach(function(x){known[x.type]=x.state;});if(form.isConnected)paint();}).catch(function(){});
 paint();
 var api={box:box,paint:paint,names:names,missing:function(){return needs(form,ctx).filter(function(t){var s=state(t);return s!=='ok'&&s!=='chosen';});},chosen:function(){return needs(form,ctx).filter(function(t){return !!fileOf(t);});},
  /* after the save: never rejects (the booking is there), answers the booking's result as it came */
  send:function(result){var L=needs(form,ctx),id=ap&&ap.id||result&&result.id;if(!L.length||!id)return result;var files=L.filter(fileOf).map(function(t){return {type:t,file:fileOf(t),exp:expOf(t)};}),bad={},st=form.querySelector('footer [type=submit]'),arch='';
   /* the server says which archive file is this patient's, and whether the ID it needs is a birth certificate */
   return read(ws,id).then(function(s){arch=s.archive_patient_id||'';var who=(s.required||[]).find(function(x){return x.type==='national_id'||x.type==='birth_certificate';});if(who)files.forEach(function(x){if(x.type==='national_id'||x.type==='birth_certificate')x.type=who.type;});},function(){}).then(function(){return files.reduce(function(q,x,n){return q.then(function(){if(st)st.textContent='بيرفع '+(n+1)+' من '+files.length+'…';return putOne(ws,id,arch,x.type,x.file,x.exp);}).catch(function(e){bad[x.type]={why:say(e),file:x.file,exp:x.exp};});},Promise.resolve());})
    .then(function(){delete states[id];return read(ws,id);}).then(function(s){states[id]=s;var miss=s.missing||[];
     if(Object.keys(bad).length){failed[id]=bad;openAfter(id,ctx);}else if(miss.length)toast('الحجز اتسجّل — مستندات ناقصة: '+names(miss),'error');else toast('الحجز اتسجّل ومستنداته كاملة ✓');return result;})
    .catch(function(){if(Object.keys(bad).length)failed[id]=bad;toast('الحجز اتسجّل، بس حالة المستندات ما اتعرفتش — افتحها من كارت الحجز','error');return result;});}};
 form._bwDocs=api;return api;}
/* the booking window closes and the screen reloads first */
function openAfter(id,ctx){var n=0;(function go(){if(d.querySelector('.rx-modal')&&n++<100)return setTimeout(go,60);open(id,ctx);})();}

/* ---------- the papers of one booking ---------- */
function open(apId,ctx){var old=d.querySelector('[data-bdx-modal]');if(old)old.remove();var ws=ctx.workspace,now=w.SSMPDReception&&w.SSMPDReception.ctx&&w.SSMPDReception.ctx(),data=now&&now.workspace===ws&&now.data||ctx.data||{},ap=(data.appointments||[]).find(function(a){return a.id===apId;})||{},pt=(data.patients||[]).find(function(p){return p.id===ap.patient_id;})||{},s=null,busy=false,back=d.activeElement;
 var m=d.createElement('div');m.className='modal-backdrop rx-modal bdx-modal';m.setAttribute('data-bdx-modal','');
 m.innerHTML='<section class="modal calm" role="dialog" aria-modal="true" aria-label="مستندات الحجز"><header class="modal-head"><h3>مستندات الحجز'+(pt.name?' — '+esc(pt.name):'')+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header>'+(pt.file_no?'<span hidden data-ub-file-no="'+esc(pt.file_no)+'"></span>':'')+'<div class="bdx-body" data-bdx-body><p class="bdx-quiet">جاري التحميل…</p></div></section>';
 d.body.appendChild(m);var body=m.querySelector('[data-bdx-body]');
 /* ✕ always closes: an upload that is going on goes on, and the card says how it ended */
 function close(){m.remove();if(back&&back.isConnected)try{back.focus();}catch(_){}decorateNow();}
 m.querySelector('.modal-close').onclick=close;m.addEventListener('keydown',function(e){if(e.key==='Escape'){e.preventDefault();close();}});m.querySelector('.modal-close').focus();
 function err(t){var e=body.querySelector('[data-bdx-err]');if(e){e.textContent=t||'';e.hidden=!t;if(t)e.scrollIntoView({block:'nearest'});}}
 function run(btn,work){if(busy)return;busy=true;err('');var L=body.querySelectorAll('button,input,textarea');L.forEach(function(b){b.disabled=true;});if(btn)btn.classList.add('is-busy');
  Promise.resolve().then(work).then(function(r){busy=false;s=r&&r.documents||s;states[apId]=s;if(!m.isConnected)return decorateNow();draw();},function(e){busy=false;if(!m.isConnected)return toast('المستندات: '+say(e),'error');L.forEach(function(b){b.disabled=false;});if(btn)btn.classList.remove('is-busy');err(say(e));});}
 function rowHtml(x){var f=(failed[apId]||{})[x.type],g=!x.ok&&s.can_link&&(s.unconfirmed||[]).find(function(u){return u.guess===x.type;}),card=x.type==='coverage_card';
  return '<article class="bdx-row'+(x.ok?' is-ok':'')+'" data-bdx-row="'+esc(x.type)+'"><div class="bdx-h"><b>'+esc(x.label)+'</b>'+(card&&x.card_expiry?'<small>لحد <bdi>'+esc(x.card_expiry)+'</bdi></small>':'')+chip(x.state)+'</div>'+
   (f?'<p class="bdx-fail" data-bdx-fail>ما اترفعتش: '+esc(f.why)+' <button type="button" class="btn" data-bdx-retry>جرّب تاني</button></p>':'')+
   (!x.ok&&s.can_link?(g?'<button type="button" class="btn bdx-use" data-bdx-use="'+esc(g.file_id)+'">موجودة في ملف المريض — أكّدها</button>':'')+pick(x.type)+(card?expiry(x.card_expiry):'')+'<button type="button" class="btn btn-primary bdx-up" data-bdx-up disabled>ارفع</button>':'')+
   (x.link_id&&x.source==='booking'&&s.can_link?'<details class="bdx-un"><summary>شيلها</summary><label>السبب<input type="text" maxlength="300" data-bdx-why></label><button type="button" class="btn" data-bdx-un="'+esc(x.link_id)+'">شيل</button></details>':'')+'</article>';}
 function exHtml(){var x=s.exception,h='';
  if(x&&x.status==='pending')h='<p class="bdx-quiet">مستني موافقة على الحضور من غير: '+esc(x.missing_labels)+' — '+esc(x.asked_by_name||'')+': '+esc(x.ask_reason)+'</p>'+(s.can_decide?'<label>سبب القرار<textarea rows="2" maxlength="500" data-bdx-dwhy></textarea></label><div class="bdx-acts"><button type="button" class="btn btn-primary" data-bdx-decide="true">موافق على الحضور</button><button type="button" class="btn" data-bdx-decide="false">رفض</button></div>':'');
  else if(s.excepted&&x)h='<p class="bdx-okline" data-bdx-allowed>مسموح بالحضور من غير المستندات — '+esc(x.decided_by_name||'')+': '+esc(x.decide_reason||'')+'</p>';
  else{if(x&&x.status==='refused')h='<p class="bdx-fail">اترفض — '+esc(x.decided_by_name||'')+': '+esc(x.decide_reason||'')+'</p>';
   if(s.can_ask)h+='<label>المريض هيحضر من غيرها؟ اكتب السبب<textarea rows="2" maxlength="500" data-bdx-awhy></textarea></label><div class="bdx-acts"><button type="button" class="btn" data-bdx-ask>اطلب موافقة المدير</button></div>';}
  return h?'<section class="bdx-ex">'+h+'</section>':'';}
 function draw(){var L=s.required||[];body.innerHTML=(L.length?'<p class="bdx-top '+(s.complete?'is-ok':'is-no')+'" data-bdx-top>'+(s.complete?'المستندات كاملة ✓':'مستندات ناقصة: '+esc(names(s.missing)))+'</p>'+(s.archive_linked?'':'<p class="bdx-fail">ملف المريض مش مربوط بأرشيف المرضى، فالمستندات مش هتترفع.</p>')+L.map(rowHtml).join(''):'<p class="bdx-quiet">الحجز ده مش محتاج مستندات.</p>')+exHtml()+'<p class="bdx-fail" data-bdx-err role="alert" hidden></p>';}
 body.addEventListener('change',function(e){if(e.target.matches('[data-bdx-file]')){var r=e.target.closest('[data-bdx-row]');r.querySelector('[data-bdx-up]').disabled=!(e.target.files&&e.target.files[0]);}});
 body.addEventListener('click',function(e){var b=e.target.closest('button');if(!b)return;var r=b.closest('[data-bdx-row]'),t=r&&r.getAttribute('data-bdx-row'),ex=r&&r.querySelector('[data-bdx-exp]'),exp=ex&&ex.value||'',arch=s&&s.archive_patient_id;
  function clean(x){if(failed[apId])delete failed[apId][t];return x;}
  if(b.hasAttribute('data-bdx-up')){var f=r.querySelector('[data-bdx-file]').files[0];if(f)run(b,function(){return putOne(ws,apId,arch,t,f,exp).then(clean);});}
  else if(b.hasAttribute('data-bdx-retry')){var o=failed[apId][t];run(b,function(){return putOne(ws,apId,arch,t,o.file,exp||o.exp).then(clean);});}
  else if(b.hasAttribute('data-bdx-use'))run(b,function(){return link(ws,apId,b.getAttribute('data-bdx-use'),t,exp).then(clean);});
  else if(b.hasAttribute('data-bdx-un'))run(b,function(){return cmd(ws,'unlink',{appointment_id:apId,link_id:b.getAttribute('data-bdx-un'),reason:r.querySelector('[data-bdx-why]').value});});
  else if(b.hasAttribute('data-bdx-ask'))run(b,function(){return cmd(ws,'exception_ask',{appointment_id:apId,reason:body.querySelector('[data-bdx-awhy]').value}).then(function(x){toast('اتبعت الطلب للمدير ✓');return x;});});
  else if(b.hasAttribute('data-bdx-decide'))run(b,function(){return cmd(ws,'exception_decide',{exception_id:s.exception.id,approve:b.getAttribute('data-bdx-decide')==='true',reason:body.querySelector('[data-bdx-dwhy]').value});});});
 read(ws,apId).then(function(x){s=x;states[apId]=x;draw();},function(e){body.innerHTML='<p class="bdx-fail">'+esc(say(e))+'</p>';});return m;}

/* ---------- the booking cards + the requests waiting for a manager ---------- */
var last=null,turn=0;
function decorateNow(){if(last)decorate(last.ctx,last.section);}
function needy(a){return a.status==='booked'&&!a.package_id&&(a.payer_mode==='letter'||a.payer_mode==='coupon'||a.payer_kind==='contract'&&!a.payer_mode&&(a.payer_pending||+a.payer_coverage_percent>0));}
function badge(host,id,s){var c=host.querySelector('[data-tl-card="'+id+'"]');if(!c)return;var b=c.querySelector('[data-bdx-open]');if(!b){b=d.createElement('button');b.type='button';b.setAttribute('data-bdx-open',id);var l=c.querySelector('.rx-tl-line');if(l)l.after(b);else c.appendChild(b);}
 var no=(s.missing||[]).length;b.className='bdx-badge '+(no?s.excepted?'is-q':'is-no':'is-ok');b.textContent=!no?'المستندات كاملة ✓':s.excepted?'مسموح بالحضور من غير: '+names(s.missing):'مستندات ناقصة: '+names(s.missing);b.onclick=function(e){e.stopPropagation();open(id,last.ctx);};}
function decorate(ctx,section){last={ctx:ctx,section:section};var host=ctx&&ctx.host,ws=ctx&&ctx.workspace,my=++turn;if(!host||!host.isConnected||section!=='appointments')return;
 available(ws).then(function(ok){if(!ok||my!==turn||!host.isConnected)return;waiting(ctx,my);
  var list=((ctx.data||{}).appointments||[]).filter(function(a){return needy(a)&&host.querySelector('[data-tl-card="'+a.id+'"]');}).slice(0,60);list.forEach(function(a){if(states[a.id])badge(host,a.id,states[a.id]);});
  /* one by one: the cards fill in while the desk works */
  list.reduce(function(q,a){return q.then(function(){if(my!==turn||!host.isConnected)return;return read(ws,a.id).then(function(s){states[a.id]=s;if(my===turn)badge(host,a.id,s);},function(){});});},Promise.resolve());});}
function waiting(ctx,my){var ws=ctx.workspace,host=ctx.host;if(noReview[ws])return;
 rpc(FN+'_waiting',{p_workspace:ws}).then(function(r){if(my!==turn||!host.isConnected)return;var rows=r&&r.rows||[],o=host.querySelector('[data-bdx-waiting]');if(!rows.length){if(o)o.remove();return;}
  var c=o||d.createElement('section');c.className='bdx-wait calm';c.setAttribute('data-bdx-waiting','');c.innerHTML='<h3>حضور من غير مستندات <span>('+rows.length+')</span></h3>'+rows.map(function(x){return '<article><div><b>'+esc(x.patient&&x.patient.name||'')+'</b><small>'+esc(x.missing_labels)+' — '+esc(x.asked_by_name||'')+': '+esc(x.ask_reason)+'</small></div><button type="button" class="btn" data-bdx-see="'+esc(x.appointment_id)+'">'+(x.can_decide?'راجع':'افتح')+'</button></article>';}).join('');
  if(!o){var tl=host.querySelector('[data-tl]')||host.querySelector('.rx-tl');if(tl)tl.before(c);else host.appendChild(c);}
  c.onclick=function(e){var b=e.target.closest('[data-bdx-see]');if(b)open(b.getAttribute('data-bdx-see'),ctx);};}).catch(function(e){if(/صلاحية/.test(e&&e.message||''))noReview[ws]=1;});}
/* the server's own refusal of an arrival; the message goes through some screens without its hint */
function refused(e){return !!e&&(e.hint==='booking_documents'||/^ناقص: .*موافقة المدير على الحضور/.test(e.message||''));}
w.SSMPDBookingDocs={available:available,refused:refused,panel:panel,open:open,decorate:decorate};
})(window,document);
