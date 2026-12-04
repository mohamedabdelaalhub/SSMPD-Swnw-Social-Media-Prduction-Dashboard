/* «مين نفّذ الخدمة؟» (owner 2026-12-02 «موافق على مين نفّذ الخدمة», mockup docs/ui-references/mockups/nurse-performer.html,
   server 20261202110000). A required «مين نفّذ الخدمة؟» list in «تنفيذ» / «تنفيذ الكل» for NURSING services (department text has
   «تمريض»), optional elsewhere; a nurse / doctor assistant is picked by herself. The server decides too (performer_required).
   Visit detail shows «نفّذها»; «تعديل المنفّذ» (head nursing / management only) changes it with a reason (logged on the server). */
(function(w){'use strict';
var cache=null,names={};
function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(ch){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch];});}
/* nursing = the service's «nursing» flag from the server (seeded: departments with «تمريض» + nursing procedures under «الطوارئ»); department text only as a fallback */
/* an ER service («الطوارئ») done by the in-center «التمريض» provider is nursing too (owner 2026-12-03, server 20261203010000) */
function erNursing(o,c,sv){var d=c&&c.data||{},pr=o&&(d.providers||[]).find(function(x){return x.id===o.provider_id;}),dept=sv&&sv.department||o&&o.snapshot&&o.snapshot.department||'';return !!(pr&&pr.department==='التمريض'&&dept==='الطوارئ');}
function isNursing(o,c){var sv=c&&c.data&&(c.data.services||[]).find(function(x){return o&&x.id===o.service_id;});if(erNursing(o,c,sv))return true;if(sv&&typeof sv.nursing==='boolean')return sv.nursing;return /تمريض/.test(String(o&&o.snapshot&&o.snapshot.department||''));}
function rpc(n,a){var c=w.SSMPDDb&&w.SSMPDDb.client;if(!c)return Promise.reject(Error('مفيش اتصال'));return Promise.resolve(c.rpc(n,a)).then(function(r){if(r&&r.error)throw r.error;return r?r.data:null;});}
function list(c){if(!cache)cache=rpc('clinic_reception_performers',{p_workspace:c.workspace}).then(function(x){x=Array.isArray(x)?x:[];x.forEach(function(p){names[p.id]=p.name;});return x;}).catch(function(e){cache=null;throw e;});return cache;}
function name(id){return names[id]||'';}
/* the nurse chosen at booking (card «ممرض/ة: …»: appointments.nurse_admin_id when performer_mode is not 'doctor') for an order —
   preselected in «مين نفّذ الخدمة؟»; the server uses it too when nothing is sent (20261202260000) */
function bookingNurse(c,orders){var d=c&&c.data||{},out='';(Array.isArray(orders)?orders:[orders]).some(function(o){if(!o)return false;
 var v=(d.visits||[]).find(function(x){return x.id===o.visit_id;}),a=v&&(d.appointments||[]).find(function(x){return x.id===v.appointment_id;});
 if(a&&a.nurse_admin_id&&a.performer_mode&&a.performer_mode!=='doctor'){out=a.nurse_admin_id;return true;}return false;});return out;}
function canChange(){var a=w.SSMPDAuth&&w.SSMPDAuth.currentAdmin,R=w.SSMPDRoles;if(!a)return false;
 if(R&&R.hasAnyRole)return R.hasAnyRole(a,['head_nursing','super_admin','general_manager']);return ['head_nursing','super_admin','general_manager'].indexOf(a.role)>=0;}
/* adds the field to an execute window. orders: one order or a list */
function attach(root,c,orders){if(!root)return null;var form=root.tagName==='FORM'?root:root.querySelector('form');if(!form||form.querySelector('[data-np-field]'))return null;
 orders=Array.isArray(orders)?orders:[orders];var need=orders.some(function(o){return isNursing(o,c);});
 var box=document.createElement('div');box.className='np-field'+(need?' np-need':'');box.setAttribute('data-np-field','');
 box.innerHTML='<label>مين نفّذ الخدمة؟'+(need?' <b>(إجباري — خدمة تمريض)</b>':' <small>(اختياري)</small>')+'<select name="performer_id"'+(need?' required':'')+'><option value="">'+(need?'اختار الممرض/ة':'— زي ما هو —')+'</option></select></label><p class="np-hint" data-np-hint role="status">بيتحسب في تارجت اللي نفّذ الخدمة فعلاً.</p>';
 var first=form.querySelector('p');if(first&&first.parentNode===form)first.insertAdjacentElement('afterend',box);else form.prepend(box);
 var sel=box.querySelector('select');
 list(c).then(function(ps){ps.forEach(function(p){var o=new Option(p.name+(p.section&&p.section!=='general'?' — '+p.section:'')+(p.me?' (أنا)':''),p.id);sel.add(o);});
  var bn=bookingNurse(c,orders);if(bn&&ps.some(function(p){return p.id===bn;})){sel.value=bn;box.querySelector('[data-np-hint]').textContent='الممرض/ة اللي اتحدد في الحجز — غيّره لو حد تاني نفّذ.';}
  var me=ps.find(function(p){return p.me;});if(me&&!sel.value)sel.value=me.id;
  if(!ps.length&&need)box.querySelector('[data-np-hint]').textContent='مفيش ممرضين متعرّفين في السيستم — كلّم الإدارة.';
  if(w.SSMPDSelectSearch&&w.SSMPDSelectSearch.enhance)try{w.SSMPDSelectSearch.enhance(sel);}catch(e){}})
 .catch(function(){box.querySelector('[data-np-hint]').textContent='تعذر تحميل قايمة التمريض — جرّب تاني.';});
 return box;}
/* «نفّذها» text for an order row */
function label(c,o){if(!o||!o.performed_by)return '';var n=name(o.performed_by)||(c&&c.lookup?c.lookup('actors',o.performed_by):'');if(!n||n==='—')n='ممرض/ة';
 return ' · نفّذها '+esc(n)+(canChange()?' <button type="button" class="btn np-change" data-np-change="'+esc(o.id)+'">تعديل المنفّذ</button>':'');}
function changeBtn(c,o){return o&&o.status==='completed'&&!o.performed_by&&canChange()?' <button type="button" class="btn np-change" data-np-change="'+esc(o.id)+'">تعديل المنفّذ</button>':'';}
/* «تعديل المنفّذ» window (head nursing / management) */
function change(c,orderId){if(!canChange())return null;var o=((c.data&&c.data.orders)||[]).find(function(x){return x.id===orderId;});
 var back=document.createElement('div');back.className='np-back';back.setAttribute('data-np-modal','');
 back.innerHTML='<section class="np-box" role="dialog" aria-modal="true" aria-labelledby="np-t"><header><h3 id="np-t">تعديل المنفّذ'+(o&&o.snapshot?' — '+esc(o.snapshot.name):'')+'</h3><button type="button" class="np-x" data-np-x aria-label="إغلاق">✕</button></header>'+
  '<form><label>مين نفّذ الخدمة فعلاً؟<select name="performer" required><option value="">اختار</option></select></label><label>السبب<input name="reason" required minlength="3" placeholder="مثلاً: الممرضة التانية هي اللي ركبت المحلول"></label><p class="np-err" data-np-err role="alert"></p>'+
  '<footer><button type="submit" class="btn btn-primary">حفظ</button><button type="button" class="btn" data-np-cancel>إلغاء</button></footer></form></section>';
 document.body.appendChild(back);var f=back.querySelector('form'),sel=f.elements.performer;
 function close(){back.remove();}back.querySelector('[data-np-x]').onclick=close;back.querySelector('[data-np-cancel]').onclick=close;
 back.addEventListener('keydown',function(e){if(e.key==='Escape'){e.stopPropagation();close();}});back.addEventListener('click',function(e){if(e.target===back)close();});
 list(c).then(function(ps){ps.forEach(function(p){sel.add(new Option(p.name,p.id));});if(o&&o.performed_by)sel.value=o.performed_by;});
 f.onsubmit=function(e){e.preventDefault();if(!f.reportValidity())return;var b=f.querySelector('[type=submit]');b.disabled=true;
  rpc('clinic_reception_set_performer',{p_workspace:c.workspace,p_order:orderId,p_performer:sel.value,p_reason:f.elements.reason.value}).then(function(){close();
   if(o)o.performed_by=sel.value;if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show('اتعدّل المنفّذ','success');if(c.load)Promise.resolve(c.load()).catch(function(){});})
  .catch(function(err){b.disabled=false;back.querySelector('[data-np-err]').textContent=(err&&err.message)||'تعذر الحفظ';});};
 setTimeout(function(){try{sel.focus();}catch(e){}},0);return back;}
var ctx=null;function bind(c){ctx=c;}
/* safety net: any other path that executes a nursing service (e.g. «تحصيل» on the arrived card, «تشغيل اليوم») gets the server's
   performer_required → the same question in a small window, then the command is sent again with the nurse */
function ask(ws,p){var pre='';if(ctx&&p){var ids=Array.isArray(p.orders)?p.orders.map(function(x){return x&&x.id;}):[p.id];pre=bookingNurse(ctx,((ctx.data&&ctx.data.orders)||[]).filter(function(o){return ids.indexOf(o.id)>=0;}));}
 return new Promise(function(done){var back=document.createElement('div');back.className='np-back';back.setAttribute('data-np-ask','');
 back.innerHTML='<section class="np-box" role="dialog" aria-modal="true" aria-labelledby="np-a"><header><h3 id="np-a">مين نفّذ الخدمة؟</h3><button type="button" class="np-x" data-np-x aria-label="إغلاق">✕</button></header>'+
  '<form><p class="np-hint">دي خدمة تمريض — اختار الممرض/ة اللي نفّذها علشان تتحسب في التارجت بتاعه.</p><label>الممرض/ة<select name="performer" required><option value="">اختار</option></select></label><footer><button type="submit" class="btn btn-primary">كمّل التنفيذ</button><button type="button" class="btn" data-np-cancel>إلغاء</button></footer></form></section>';
 document.body.appendChild(back);var f=back.querySelector('form'),sel=f.elements.performer;function end(v){back.remove();done(v);}
 back.querySelector('[data-np-x]').onclick=function(){end(null);};back.querySelector('[data-np-cancel]').onclick=function(){end(null);};
 back.addEventListener('keydown',function(e){if(e.key==='Escape'){e.stopPropagation();end(null);}});
 list({workspace:ws}).then(function(ps){ps.forEach(function(p){sel.add(new Option(p.name+(p.me?' (أنا)':''),p.id));});if(pre&&ps.some(function(x){return x.id===pre;}))sel.value=pre;});
 f.onsubmit=function(e){e.preventDefault();if(f.reportValidity())end(sel.value);};});}
function wrapDb(){var D=w.SSMPDDb;if(!D||typeof D.receptionCommand!=='function'||D.__npWrapped)return !!(D&&D.__npWrapped);var orig=D.receptionCommand;D.__npWrapped=true;
 D.receptionCommand=function(ws,a,p,t){var args=arguments;return Promise.resolve(orig.apply(D,args)).catch(function(e){
  if(!(e&&e.hint==='performer_required')||(a!=='execute'&&a!=='execute_many')||!p||p.performer_id)throw e;
  return ask(ws,p).then(function(pid){if(!pid){var x=new Error('ما اتنفذتش — لازم تختار مين نفّذ الخدمة');x.hint='performer_required';throw x;}
   var q={};Object.keys(p).forEach(function(k){q[k]=p[k];});q.performer_id=pid;return orig.call(D,ws,a,q,(w.crypto&&w.crypto.randomUUID)?w.crypto.randomUUID():t);});});};return true;}
if(!wrapDb()){var tries=0,iv=setInterval(function(){if(wrapDb()||++tries>100)clearInterval(iv);},100);}
document.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-np-change]');if(!b||!ctx)return;e.preventDefault();e.stopPropagation();change(ctx,b.getAttribute('data-np-change'));},true);
w.SSMPDNursePerformer={ask:ask,bookingNurse:bookingNurse,wrapDb:wrapDb,attach:attach,label:label,changeBtn:changeBtn,change:change,bind:bind,isNursing:isNursing,erNursing:erNursing,list:list,name:name,canChange:canChange,_reset:function(){cache=null;names={};}};
})(window);
