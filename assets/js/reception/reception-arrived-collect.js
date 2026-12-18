/* «تحصيل» on the card of a patient who arrived (owner 2026-11-21: «اعمل زرار «تحصيل» على كارت المريض اللي حضر»).
   CHANGED by the owner 2026-12-04 («خلّي زرار التحصيل ياخد الفلوس بس من غير تنفيذ»): it no longer executes anything. Executed
   invoices still due → the normal visit «حصّل»; services not executed yet → «تسجيل تحصيل» for the patient as credit (used by itself
   at «تنفيذ», 20261204090000) — so the doctor fee is booked only at «تنفيذ».
   Hook: SSMPDArrivedCollect.run(appointmentId, getContext) — getContext() returns a fresh workspace context. */
(function(w){'use strict';
function toast(m,k){if(w.SSMPDToast&&w.SSMPDToast.show)w.SSMPDToast.show(m,k||'info');}
function uuid(){return w.crypto&&w.crypto.randomUUID?w.crypto.randomUUID():String(Date.now())+Math.random().toString(16).slice(2);}
function plan(d,appointmentId){var v=(d.visits||[]).find(function(x){return x.appointment_id===appointmentId;});if(!v)return {visit:null,pending:[],due:[]};
 return {visit:v,pending:(d.orders||[]).filter(function(o){return o.visit_id===v.id&&o.status==='ordered';}),
  due:(d.invoices||[]).filter(function(i){return i.visit_id===v.id&&(i.due!=null?Number(i.due)>0:!!i.unpaid);})};}
function names(orders){return orders.map(function(o){return (o.snapshot&&o.snapshot.name)||'خدمة';}).join('، ');}
async function run(appointmentId,getContext){
 var c=getContext(),p=plan(c.data,appointmentId);
 if(!p.visit){toast('الزيارة لسه مش ظاهرة — اعمل تحديث وجرب تاني','warning');return 'no_visit';}
 /* owner 2026-12-18 (variant A, mockup execute-before-collect.html): services still waiting → «نفِّذها أولاً» window first —
    «✓ نفّذ وحصّل» = the same «تنفيذ» / «تنفيذ الكل» window as «إنهاء الزيارة» (#1167), then the normal «حصّل» below; «رجوع» / ✕ = nothing.
    Advance money before the service stays on its own buttons (the «وصل» window, «💵 دفع مقدّم», «💵 كاش قبل الخدمة»). */
 var EV=w.SSMPDEmptyVisit;
 if(p.pending.length&&EV&&EV.askCollect&&EV.executeStep){
  var rows=p.pending.map(function(o){return {id:o.id,name:(o.snapshot&&o.snapshot.name)||'خدمة'};});
  if(await EV.askCollect(rows)!=='execute')return 'back';
  if(!await EV.executeStep(c,p.visit.id,rows))return 'not_executed';
  if(c.load)try{await c.load();}catch(e){}
  c=getContext();p=plan(c.data,appointmentId);if(!p.visit)return 'executed';}
 /* owner 2026-12-04 «خلّي زرار التحصيل ياخد الفلوس بس من غير تنفيذ»: nothing is executed here any more. Services not executed yet →
    the money is taken as the patient's credit («تحصيل عند الوصول», arrival-collect.js) and used by itself at «تنفيذ». */
 if(w.SSMPDArrivalCollect&&w.SSMPDArrivalCollect.collectVisit)return w.SSMPDArrivalCollect.collectVisit(c,p.visit.id);
 if(!p.due.length&&!p.pending.length){toast('الزيارة دي مسدّدة بالكامل ✓','success');return 'paid';}
 if(p.due.length){if(w.SSMPDReceptionModules)w.SSMPDReceptionModules.act('collect-invoice',p.due[0].id,c);return 'collect';}
 if(w.SSMPDReceptionModules)w.SSMPDReceptionModules.act('collect','',c);return 'credit';}
w.SSMPDArrivedCollect={run:run,plan:plan};
})(window);
