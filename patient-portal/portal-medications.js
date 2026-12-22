// «الوصفات والأدوية»: the patient's plan by day — medicines (from the prescription and from the visit), exercises, and the meals of the current nutrition
// plan — and what he recorded. The server decides everything (which file, which dose is due, until when); this screen only shows and sends.
(function(){
"use strict";
var root=document.getElementById("portal-root"),cfg=window.SSMPD_CONFIG&&window.SSMPD_CONFIG.supabase;
if(!root||!cfg||!window.supabase)return;
var client=((window.SSMPDPortalClient)||window.supabase.createClient(cfg.url,cfg.anonKey,{auth:{persistSession:true,autoRefreshToken:true,storageKey:"swnw-patient-portal-auth"}}));
var WEEK=["الأحد","الاثنين","الثلاثاء","الأربعاء","الخميس","الجمعة","السبت"];
var ERR={DOSE_CLOSED:"انتهى وقت تسجيل هذه الجرعة.",DOSE_NOT_DUE:"لم يحن موعد هذه الجرعة بعد.",DOSE_NOT_AVAILABLE:"تغيّر جدول هذا الدواء. حدّث الصفحة.",NO_APPROVED_MEDICAL_ACCESS:"هذه الجرعة غير متاحة لحسابك."};
function esc(v){return String(v==null?"":v).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;");}
function invoke(fn,body){return client.functions.invoke(fn,{body:body}).then(function(r){
  if(r.data&&!r.error&&!r.data.error)return r.data;
  var c=r.error&&r.error.context;
  return Promise.resolve(r.data&&r.data.error?r.data:c&&c.json?c.json().catch(function(){return{};}):{}).then(function(x){var e=new Error("request failed");e.code=x&&x.error;throw e;});
});}
function time(v){var p=String(v||"").split(":"),h=Number(p[0]);return p.length>1?(h%12||12)+":"+p[1]+(h>=12?" مساءً":" صباحًا"):"";}
function shift(d,n){var x=new Date(d+"T00:00:00Z");x.setUTCDate(x.getUTCDate()+n);return x.toISOString().slice(0,10);}
function weekday(d){return WEEK[new Date(d+"T00:00:00Z").getUTCDay()];}
function dm(d){return Number(d.slice(8,10))+"/"+Number(d.slice(5,7));}
function dmy(d){return d.slice(8,10)+"/"+d.slice(5,7)+"/"+d.slice(0,4);}
function state(x){return x.status||(x.due?"late":"next");}
function setActive(){root.querySelectorAll(".profile-tabs button").forEach(function(b){b.classList.toggle("active",b.getAttribute("data-medical-tab")==="prescriptions");});}

var plan=null,person=null,day=null,meals={},view=null,seq=0;
function alive(v){return v===view&&v.isConnected;}
function me(){return (plan.patients||[]).filter(function(p){return p.id===person;})[0]||null;}

function open(){
  var c=root.querySelector(".profile-content");if(!c)return;setActive();
  c.innerHTML='<section class="portal-medical-view medication-view"><p class="medication-status" role="status">جاري تحميل خطة العلاج…</p></section>';
  view=c.firstElementChild;plan=null;day=null;meals={};load();
}
// a later answer always wins, so two quick presses never show an older state
function load(){
  var v=view,n=++seq;
  return invoke("patient-portal-medications",{op:"plan"}).then(function(data){
    if(!alive(v)||n!==seq)return;
    plan=data;var ps=plan.patients||[];
    if(!me()){var first=ps.filter(function(p){return p.doses.length;})[0]||ps[0];person=first?first.id:null;}
    if(!day||day>shift(plan.today,2))day=plan.today;
    draw();
  }).catch(function(){
    if(!alive(v)||n!==seq)return;
    if(plan)return say("تعذر تحديث الخطة. اضغط «تحديث».");
    v.innerHTML='<div class="medication-empty" role="alert">تعذر تحميل خطة العلاج.<button type="button" class="med-btn" data-refresh>إعادة المحاولة</button></div>';
  });
}
function say(t){var s=view&&view.querySelector("[data-status]");if(s)s.textContent=t;}

function tag(b){return JSON.stringify(b.dataset);}   // the same button after a redraw
function doseRow(x,label){
  var s=state(x),id=' data-src="'+esc(x.src)+'" data-item="'+esc(x.item)+'" data-key="'+esc(x.key)+'"',ex=x.kind==="exercise",act;
  if(!x.due)act='<div class="med-note">'+(ex?"لم يحن موعده بعد.":"لم يحن موعدها بعد.")+'</div>';
  else if(!x.open)act='<div class="med-note">'+(ex?(s==="taken"?"سجّلت أنه تم.":"لم يُسجَّل، وانتهى وقت تسجيله."):s==="taken"?"سجّلت أنك أخذتها.":s==="missed"?"سجّلت أنك لم تأخذها.":"انتهى وقت التسجيل. سيرى طبيبك أنها لم تُسجَّل. إن كنت أخذتها فأخبره في الزيارة.")+'</div>';
  else if(ex)act='<button type="button" class="med-btn'+(s==="taken"?" yes":"")+'" data-set="taken" aria-pressed="'+(s==="taken")+'"'+id+'>'+(s==="taken"?"تم ✓":"تم")+'</button>';
  else act='<div class="med-two"><button type="button" class="med-btn'+(s==="taken"?" yes":"")+'" data-set="taken" aria-pressed="'+(s==="taken")+'"'+id+'>أخذتها</button><button type="button" class="med-btn'+(s==="missed"?" nay":"")+'" data-set="missed" aria-pressed="'+(s==="missed")+'"'+id+'>لم آخذها</button></div>'+
    (s==="late"?'<div class="med-note">يمكنك التسجيل حتى نهاية يوم '+weekday(shift(x.date,1))+' '+dm(shift(x.date,1))+'.</div>':'');
  return '<article class="med-dose" data-state="'+s+'"><div><b><bdi>'+esc(label||x.name)+'</bdi></b><p>'+esc([x.info,x.note].filter(Boolean).join("، "))+'</p></div>'+act+'</article>';
}
function head(icon,title,sub,side){return '<div class="slot-head"><i aria-hidden="true">'+icon+'</i><div><h3>'+title+'</h3><small>'+sub+'</small></div>'+(side?'<span class="slot-side">الطبيب: '+esc(side)+'</span>':'')+'</div>';}
function slot(t,rows){
  var s=rows.map(state),late=s.indexOf("late")>=0,all=s.every(function(v){return v==="taken";}),c=late?"late":all?"taken":"";
  var sub=late?(rows[0].open?"فات وقتها ولم تُسجَّل":"لم تُسجَّل"):all?"تم أخذها":s.indexOf("missed")>=0?"سجّلت أنك لم تأخذها":"الجرعة القادمة";
  return '<section class="medication-slot'+(c?" slot-"+c:"")+'">'+head(late?"!":all?"✓":"◷",esc(time(t)),sub,rows.every(function(x){return x.doctor===rows[0].doctor;})?rows[0].doctor:"")+rows.map(function(x){return doseRow(x);}).join("")+'</section>';
}
function strip(p){
  var first=p.first_day&&p.first_day<plan.today?p.first_day:plan.today,d=shift(plan.today,-30),out="";if(first>d)d=first;
  for(;d<=shift(plan.today,2);d=shift(d,1)){
    var open_=p.doses.some(function(x){return x.date===d&&x.kind==="drug"&&state(x)==="late";});
    out+='<button type="button" data-day="'+d+'" class="'+(d===day?"on":"")+'" aria-pressed="'+(d===day)+'" aria-label="'+weekday(d)+" "+dm(d)+(open_?"، فيه جرعات لم تُسجَّل":"")+'">'+(d===plan.today?"اليوم":weekday(d).replace(/^ال/,""))+'<b>'+Number(d.slice(8))+'</b><i class="'+(open_?"u":"")+'"></i></button>';
  }
  return '<div class="med-strip" data-strip>'+out+'</div>';
}
function draw(){
  var p=me(),ps=plan.patients||[],at=document.activeElement,focus=at&&view.contains(at)&&at.tagName==="BUTTON"?tag(at):"";
  var old=view.querySelector("[data-strip]"),left=old?old.scrollLeft:null;
  if(!p){view.innerHTML='<div class="medication-empty">لا توجد سجلات طبية معتمدة على الحساب.</div>';return;}
  var xs=p.doses.filter(function(x){return x.date===day;}),drugs=xs.filter(function(x){return x.kind==="drug";}),exs=xs.filter(function(x){return x.kind==="exercise";}),t=p.totals,ended=p.finished&&t.total&&p.last_dose,by={};
  drugs.forEach(function(x){(by[x.time]=by[x.time]||[]).push(x);});
  var h='<header class="medication-page-head"><div><span>خطة العلاج</span><h2>'+(day===plan.today?"خطة اليوم":"خطة "+weekday(day)+" "+dm(day))+'</h2></div><div><button type="button" class="med-btn" data-sheet>الروشتة</button><button type="button" class="med-btn" data-refresh aria-label="تحديث">↻</button></div></header>';
  if(ps.length>1)h+='<div class="med-people" role="group" aria-label="اختر الملف">'+ps.map(function(q){return '<button type="button" class="med-btn'+(q.id===person?" on":"")+'" data-person="'+esc(q.id)+'" aria-pressed="'+(q.id===person)+'">'+esc(q.name||"ملف")+'</button>';}).join("")+'</div>';
  h+=strip(p);
  if(t.total){
    h+='<div class="medication-period"><div class="period-tile"><b>'+t.total+'</b><span>إجمالي جرعات العلاج</span></div><div class="period-tile"><b>'+t.taken+'</b><span>تم أخذها</span></div><div class="period-tile"><b>'+t.unrecorded+'</b><span>لم تُسجَّل</span></div></div>'+
      '<p class="med-rate">'+(t.due?'نسبة الالتزام: '+Math.round(t.taken/t.due*100)+'% من الجرعات التي حان وقتها.':'لم يحن وقت أي جرعة بعد.')+'</p>';
  }
  if(ended)h+='<section class="medication-slot slot-taken">'+head("✓","انتهت مدة العلاج","آخر جرعة: "+dmy(p.last_dose))+'<div class="med-note">يمكنك مراجعة الأيام السابقة. لا تكرر الدواء إلا بعد سؤال طبيبك.</div></section>';
  (p.stopped||[]).forEach(function(s){h+='<section class="medication-slot"><b><bdi>'+esc(s.name)+'</bdi></b><div class="med-note">أوقف طبيبك هذا '+(s.kind==="exercise"?"التمرين":"الدواء")+' يوم '+dm(s.on)+'. لا توجد '+(s.kind==="exercise"?"مرات":"جرعات")+' قادمة، وسجلّك السابق محفوظ.</div></section>';});
  h+=Object.keys(by).sort().map(function(k){return slot(k,by[k]);}).join("");
  if(!drugs.length&&!(ended&&day>=plan.today))h+='<div class="medication-empty">لا توجد جرعات في هذا اليوم.</div>';
  if(exs.length)h+='<section class="medication-slot">'+head("↻","التمارين","في أي وقت خلال اليوم")+exs.map(function(x){return doseRow(x,x.name+(x.of>1?"، المرة "+x.occ+" من "+x.of:""));}).join("")+'</section>';
  h+='<div data-meals></div><p class="medication-status" data-status role="status"></p><details class="med-how"><summary>كيف؟</summary><div class="med-note">سجّل ما أخذته ليراه طبيبك. يمكنك تسجيل جرعة فاتت حتى نهاية اليوم التالي، والضغط مرة ثانية على الزر يلغي التسجيل. لا تغيّر الجرعة إلا بعد سؤال طبيبك.</div></details>';
  view.innerHTML=h;
  var s=view.querySelector("[data-strip]"),on=s.querySelector(".on");
  if(left!==null)s.scrollLeft=left;else if(on&&s.scrollWidth>s.clientWidth)s.scrollLeft+=on.getBoundingClientRect().left-s.getBoundingClientRect().left-s.clientWidth/2;
  if(focus){var same=Array.prototype.filter.call(view.querySelectorAll("button"),function(b){return tag(b)===focus;})[0];if(same)same.focus({preventScroll:true});}
  loadMeals();
}

// ---- meals: the existing nutrition plan and its own function; the newest plan that started on or before the day
function loadMeals(){
  var ask=day>plan.today?plan.today:day,k=person+"|"+ask;
  if(meals[k])return drawMeals(meals[k]);
  var v=view,who=person;
  (function next(offset){
    return invoke("patient-portal-nutrition",{op:"daily_overview",offset:offset,tracking_date:ask}).then(function(d){
      var hit=(d.visits||[]).filter(function(x){return x.patient_id===who&&x.visit_date<=ask;})[0];
      return hit||d.next_offset===null||d.next_offset===undefined?hit||null:next(d.next_offset);
    });
  })(0).then(function(x){meals[k]=x||{meals:[]};}).catch(function(){if(alive(v)&&who===person)drawMeals(null);throw 0;}).then(function(){
    if(alive(v)&&k===person+"|"+(day>plan.today?plan.today:day))drawMeals(meals[k]);
  }).catch(function(){});
}
function drawMeals(x){
  var box=view.querySelector("[data-meals]");if(!box)return;
  if(!x){box.innerHTML='<div class="med-note">تعذر تحميل الوجبات. اضغط «تحديث».</div>';return;}
  var list=(Array.isArray(x.meals)?x.meals:[]).filter(function(m){return m&&typeof m.id==="string"&&m.id;});
  if(!list.length){box.innerHTML="";return;}
  var done={};(x.completions||[]).forEach(function(c){done[c.meal_id]=c.completed===true;});
  box.innerHTML='<section class="medication-slot">'+head("☰","الوجبات","من خطة التغذية الحالية")+list.map(function(m){
    return '<article class="med-dose"><div><b>'+esc(m.name||"وجبة")+'</b><p>'+esc(Array.isArray(m.ingredients)?m.ingredients.join("، "):"")+'</p></div>'+(day>plan.today?'<div class="med-note">لم يحن موعدها بعد.</div>':'<button type="button" class="med-btn'+(done[m.id]?" yes":"")+'" data-meal="'+esc(m.id)+'" aria-pressed="'+!!done[m.id]+'">'+(done[m.id]?"تناولت الوجبة ✓":"تناولت الوجبة")+'</button>')+'</article>';
  }).join("")+'</section>';
}

// ---- the prescription sheets as text (the same records as before), with a way back
function sheets(){
  var v=view;v.innerHTML='<header class="medication-page-head"><h2>الروشتات</h2><button type="button" class="med-btn" data-back aria-label="رجوع">←</button></header><p class="medication-status" role="status">جاري التحميل…</p><div data-list></div>';
  invoke("patient-portal-medical-data",{op:"overview"}).then(function(d){
    var list=alive(v)&&v.querySelector("[data-list]");if(!list)return;
    var r=(d.records||[]).filter(function(x){return x.patient&&x.patient.id===person;})[0],rx=r&&r.prescriptions||[];
    v.querySelector(".medication-status").textContent="";
    list.innerHTML=rx.length?rx.map(function(x){return '<section class="medication-slot med-sheet"><div class="slot-head"><div><h3>'+esc(x.doctor_name||"روشتة طبية")+'</h3><small>'+esc([x.specialty,x.report_date?dmy(x.report_date):""].filter(Boolean).join("، "))+'</small></div></div>'+(x.diagnosis?'<p>التشخيص: '+esc(x.diagnosis)+'</p>':'')+'<div class="med-sheet-text">'+esc(x.rx_text||"—")+'</div></section>';}).join(""):'<div class="medication-empty">لا توجد روشتات مسجلة حتى الآن.</div>';
  }).catch(function(){var s=alive(v)&&v.querySelector("[data-list]")&&v.querySelector(".medication-status");if(s)s.textContent="تعذر تحميل الروشتات. ارجع وحاول مرة أخرى.";});
}

function press(b){
  var d=b.dataset,v=view,group=b.parentNode.querySelectorAll("button");
  if(d.day){day=d.day;return draw();}
  if(d.person){person=d.person;day=plan.today;view.innerHTML="";return draw();}
  if("sheet"in d)return sheets();
  if("back"in d)return draw();
  if("refresh"in d){if(!plan)return open();meals={};say("جاري التحديث…");return load();}
  var on=b.getAttribute("aria-pressed")==="true";
  if(d.set){
    group.forEach(function(x){x.disabled=true;});say("جاري الحفظ…");
    return invoke("patient-portal-medications",{op:"record",source:d.src,item:d.item,key:d.key,status:on?"clear":d.set}).then(function(){if(alive(v))return load();}).catch(function(e){
      if(!alive(v))return;var msg=ERR[e.code]||"تعذر الحفظ. حاول مرة أخرى.";
      group.forEach(function(x){x.disabled=false;});note(b,msg);say("");if(ERR[e.code])load().then(function(){if(alive(v))say(msg);});
    });
  }
  if(d.meal){
    var ask=day,k=person+"|"+ask,x=meals[k];b.disabled=true;say("جاري الحفظ…");
    return invoke("patient-portal-nutrition",{op:"set_daily_completion",visit_id:x.id,meal_id:d.meal,tracking_date:ask,completed:!on}).then(function(r){
      x.completions=(x.completions||[]).filter(function(c){return c.meal_id!==d.meal;}).concat(r.completion);
      if(alive(v)&&k===person+"|"+day){drawMeals(x);say("");}
    }).catch(function(){if(alive(v)){b.disabled=false;say("");note(b,"تعذر الحفظ. حاول مرة أخرى.");}});
  }
}
function note(b,t){var a=b.closest("article");if(!a)return;var n=a.querySelector("[data-err]");if(!n){n=document.createElement("div");n.className="med-note med-err";n.setAttribute("data-err","");n.setAttribute("role","alert");a.appendChild(n);}n.textContent=t;}

root.addEventListener("click",function(e){
  var b=e.target.closest('.profile-tabs [data-medical-tab="prescriptions"]');
  if(b){e.preventDefault();e.stopImmediatePropagation();open();return;}
  b=view&&view.contains(e.target)&&e.target.closest("button");if(b&&!b.disabled)press(b);
},true);
})();
