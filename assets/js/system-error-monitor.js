/* SWNW — lightweight client-side error monitor for System Diagnostics */
(function () {
  "use strict";
  if (window.__SWNWSystemErrorMonitor) return;
  window.__SWNWSystemErrorMonitor = true;

  var STORAGE_KEY = "swnw_system_errors_v1";
  var MAX_ITEMS = 24;
  var STATUS_WINDOW = 30 * 60 * 1000;          // التنبيه يفضل ظاهر نص ساعة بس
  var TRANSIENT_WINDOW = 3 * 60 * 1000;        // 401/403 قريب من انقطاع/عطل خادم = مؤقت مش صلاحية
  var KEEP_RESOLVED = 6 * 60 * 60 * 1000;      // المحلول بيتمسح من السجل بعد ٦ ساعات
  var lastTransientAt = 0;
  // owner 2026-12-20 «تشخيص النظام اوكي مفيش مشكلة»: background usage tracking (ui_usage_track) failing on a weak network is a side
  // request, not a fault — it stays in the diagnostics list (transient + side) but never turns the indicator orange/red.
  var SIDE_CALL = /\/rest\/v1\/rpc\/ui_usage_track/;
  function isSideCall(x){return !!(x&&x.endpoint&&SIDE_CALL.test(String(x.endpoint)));}
  var lastAction = null, lastFingerprint = "", lastFingerprintAt = 0;
  var foregroundRequestVersion = 0, errorVersion = 0, probeTimer = null, probeObserver = null;

  function cleanText(value, max) {
    var s = String(value == null ? "" : value);
    s = s.replace(/eyJ[A-Za-z0-9_\-.]{20,}/g, "[token-hidden]");
    s = s.replace(/([?&](?:apikey|api_key|token|access_token|refresh_token|key|secret)=)[^&#\s]+/ig, "$1[hidden]");
    s = s.replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/ig, "[email-hidden]");
    s = s.replace(/\b[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\b/ig, "[id-hidden]");
    s = s.replace(/\+?\d[\d\s().-]{7,}\d/g, "[number-hidden]");
    s = s.replace(/https?:\/\/([^\s/?#]+)([^\s?#]*)[^\s]*/ig, function (_, host, path) { return "https://" + host + (path || ""); });
    return s.replace(/\s+/g, " ").trim().slice(0, max || 260);
  }
  function isSuperAdmin() { var a=window.SSMPDAuth&&window.SSMPDAuth.currentAdmin; if(!a)return false; if(a.role==="super_admin")return true; return Array.isArray(a.roles)&&a.roles.indexOf("super_admin")!==-1; }
  function prune(items){var now=Date.now();return items.filter(function(x){var t=x.ts?new Date(x.ts).getTime():now;if(x.resolved)return now-t<KEEP_RESOLVED;if(x.transient&&now-t>(isSideCall(x)?60*60*1000:TRANSIENT_WINDOW))return false;return now-t<24*60*60*1000;});}
  function load() { try { var x=JSON.parse(localStorage.getItem(STORAGE_KEY)||"[]"); return Array.isArray(x)?prune(x):[]; } catch (_) { return []; } }
  function save(items) { try { localStorage.setItem(STORAGE_KEY, JSON.stringify(items.slice(0,MAX_ITEMS))); } catch (_) {} emitStatus(); }
  function currentPage() { var n=document.querySelector("#view-container h1,#view-container h2,main h1,main h2"); return cleanText(n?n.textContent:document.title,90)||"الداشبورد"; }
  function classify(message, meta) {
    var m=String(message||""), lower=m.toLowerCase(), status=meta&&meta.status;
    if(isSideCall(meta)) return {severity:"orange",transient:true,side:true,title:"طلب جانبي (تسجيل الاستخدام) — ليس عطلًا",simple:"الداشبورد يسجّل في الخلفية أي الشاشات تُستخدم أكثر، وهذا التسجيل لم يصل بسبب ضعف الشبكة لحظتها. عملك نفسه لم يتأثر.",solution:"لا يلزم أي إجراء. التسجيل يُعاد تلقائيًا، وهذا السطر لا يغيّر لون مؤشر التشخيص."};
    if((status===401||status===403)&&meta&&meta.transient) return {severity:"orange",transient:true,title:"انقطاع مؤقت في الخدمة",simple:"الخادم كان بيتحدّث أو الاتصال اتقطع لحظات، فطلب واحد اترفض. دي مش مشكلة صلاحية في حسابك.",solution:"مفيش حاجة مطلوبة. لو الصفحة ناقصة حاجة حدّثها. التنبيه ده بيختفي لوحده."};
    if(status) lower="";   // لما يكون فيه كود HTTP نعتمد عليه هو بس، مش على نص الرسالة
    if(/failed to fetch|networkerror|network request failed|load failed|fetch failed/.test(lower)) return {severity:"red",title:"مشكلة اتصال",simple:"الجهاز لم يستطع الوصول إلى الخدمة المطلوبة.",solution:"افتح تشخيص النظام. جرّب شبكة أخرى أو أوقف VPN/Content Filter ثم أعد المحاولة."};
    if(/timeout|timed out|aborterror/.test(lower)) return {severity:"red",title:"الاتصال استغرق وقتًا طويلًا",simple:"الطلب لم يكتمل في الوقت المتوقع.",solution:"أعد المحاولة مرة واحدة. لو تكرر، شغّل تشخيص النظام وافحص الشبكة والخدمة المتأثرة."};
    if(status===401||/unauthorized|jwt expired|session.*expired|invalid.*token/.test(lower)) return {severity:"orange",title:"الجلسة تحتاج تجديد",simple:"الجلسة الحالية لم تعد صالحة لتنفيذ العملية.",solution:"حدّث الصفحة وسجّل الدخول من جديد، ثم أعد نفس الخطوة."};
    if(status===403||/forbidden|permission denied|row.level security|access denied/.test(lower)) return {severity:"orange",title:"صلاحية غير كافية",simple:"الحساب الحالي لا يملك الصلاحية المطلوبة لهذه العملية.",solution:"اطلب من المسؤول منح الصلاحية المناسبة، ثم أعد نفس الخطوة. عند نجاحها يعود المؤشر للأخضر."};
    if(status===404||/not found|does not exist/.test(lower)) return {severity:"orange",title:"العنصر غير موجود",simple:"البيانات أو المسار المطلوب غير موجود أو لم يتم تحميله.",solution:"حدّث الصفحة وابحث عن العنصر من جديد. لو استمر، أرسل تقرير التشخيص."};
    if(status===409||/duplicate|unique constraint|already exists/.test(lower)) return {severity:"orange",title:"بيانات مكررة",simple:"النظام رفض إنشاء سجل مكرر.",solution:"ابحث عن السجل الموجود وعدّله بدل إنشاء نسخة جديدة."};
    if(status===429||/rate limit|too many requests/.test(lower)) return {severity:"orange",title:"طلبات كثيرة في وقت قصير",simple:"الخدمة طلبت تقليل عدد المحاولات مؤقتًا.",solution:"انتظر قليلًا ثم أعد المحاولة مرة واحدة."};
    if((status&&status>=500)||/internal server|service unavailable|bad gateway|gateway timeout/.test(lower)) return {severity:"red",title:"عطل مؤقت بالخادم",simple:"الخادم استقبل الطلب لكنه لم يستطع إكماله.",solution:"أعد المحاولة بعد تحديث الصفحة. لو تكرر، شغّل تشخيص النظام."};
    if(/cannot read|undefined|null is not|is not a function|typeerror|referenceerror/.test(lower)) return {severity:"red",title:"خطأ في واجهة الداشبورد",simple:"جزء من الواجهة واجه خطأ برمجيًا أثناء التنفيذ.",solution:"حدّث الصفحة وجرب نفس الخطوة. لو تكرر بنفس الزر، أرسل تقرير التشخيص."};
    if(meta&&meta.kind==="noop") return {severity:"orange",title:"الزر لم يستجب",simple:"تم الضغط على الزر لكن لم يظهر تنفيذ أو طلب شبكة خلال الوقت المتوقع.",solution:"جرّب الزر مرة أخرى. لو ظل بلا استجابة افتح تشخيص النظام؛ قد تكون صلاحية أو خطأ في الواجهة."};
    return {severity:"orange",title:"العملية لم تكتمل",simple:"حدث خطأ أثناء تنفيذ العملية.",solution:"أعد المحاولة مرة واحدة. لو تكرر افتح تشخيص النظام وأرسل التقرير."};
  }
  function activeItems() { var now=Date.now(); return load().filter(function(x){return !x.resolved&&!x.transient&&!isSideCall(x)&&(!x.ts||now-new Date(x.ts).getTime()<STATUS_WINDOW);}); }
  function status() { var items=activeItems(); if(items.some(function(x){return x.severity==="red";}))return{level:"red",count:items.length}; if(items.length)return{level:"orange",count:items.length}; return{level:"green",count:0}; }
  function emitStatus(){try{window.dispatchEvent(new CustomEvent("swnw:diagnostic-status",{detail:status()}));}catch(_){}}
  function showHint(entry){var old=document.getElementById("swnw-error-diagnostic-hint");if(old)old.remove();var box=document.createElement("button");box.id="swnw-error-diagnostic-hint";box.type="button";box.textContent=(entry.severity==="red"?"🔴 ":"🟠 ")+entry.title+" — عرض الحل";box.style.cssText="position:fixed;z-index:2147483000;left:16px;bottom:16px;max-width:min(420px,calc(100vw - 32px));padding:11px 14px;border:1px solid #f0b4ae;border-radius:12px;background:#fff7f6;color:#8f261d;font:700 13px/1.4 -apple-system,BlinkMacSystemFont,'Segoe UI',Tahoma,Arial,sans-serif;box-shadow:0 8px 24px rgba(0,0,0,.12);cursor:pointer;";box.onclick=function(){window.open("connection-test.html#recent-errors","_blank","noopener,noreferrer");};document.body.appendChild(box);setTimeout(function(){if(box.isConnected)box.remove();},9000);}
  function record(kind,message,meta){var safe=cleanText(message,320);if(!safe)return;meta=meta||{};if(meta.endpoint&&/\/rest\/v1\/(login_sessions|usage_activity)|\/api\/digital-team\//.test(String(meta.endpoint)))return;  /* الفريق الرقمي بيعرض حالته في لوحته هو */meta.kind=meta.kind||kind;var now0=Date.now(),isTransientCause=kind==="network"||(meta.status&&meta.status>=500)||/failed to fetch|networkerror|network request failed|load failed|timeout|aborterror/i.test(safe);if(isTransientCause){lastTransientAt=now0;markRecentAuthAsTransient();}if((meta.status===401||meta.status===403)&&now0-lastTransientAt<TRANSIENT_WINDOW)meta.transient=true;var cls=classify(safe,meta),action=lastAction&&Date.now()-lastAction.ts<12000?lastAction.label:"",fp=kind+"|"+safe+"|"+action+"|"+(meta.status||""),now=Date.now();if(fp===lastFingerprint&&now-lastFingerprintAt<5000)return;lastFingerprint=fp;lastFingerprintAt=now;errorVersion++;var entry={id:"e"+now+Math.random().toString(36).slice(2,7),ts:new Date(now).toISOString(),kind:cleanText(kind,40),severity:cls.severity,title:cls.title,simple:cls.simple,solution:cls.solution,action:cleanText(action,100),page:currentPage(),technical:safe+(meta.endpoint?" — "+cleanText(String(meta.endpoint).replace(/^https?:\/\/[^/]+/,""),120):""),transient:!!cls.transient,side:!!cls.side,status:meta.status||null,endpoint:meta.endpoint?cleanText(meta.endpoint,160):"",resolved:false,resolvedAt:null};var items=load();items.unshift(entry);save(items);if(document.body&&isSuperAdmin()&&!entry.transient)showHint(entry);try{window.dispatchEvent(new CustomEvent("swnw:diagnostic-error",{detail:entry}));}catch(_){}}
  // لو حصل انقطاع/عطل خادم، أي 401/403 قبله بدقايق كان غالبًا بسببه — نعيد تصنيفه بدل «صلاحية غير كافية»
  function markRecentAuthAsTransient(){var items=load(),changed=false,now=Date.now();items.forEach(function(x){if(!x.resolved&&!x.transient&&(x.status===401||x.status===403)&&x.ts&&now-new Date(x.ts).getTime()<TRANSIENT_WINDOW){var c=classify("",{status:x.status,transient:true});x.transient=true;x.title=c.title;x.simple=c.simple;x.solution=c.solution;changed=true;}});if(changed)save(items);}
  function resolveWhere(predicate){var items=load(),changed=false,now=new Date().toISOString();items.forEach(function(x){if(!x.resolved&&predicate(x)){x.resolved=true;x.resolvedAt=now;changed=true;}});if(changed)save(items);}
  function resolveEndpoint(endpoint){if(endpoint)resolveWhere(function(x){return x.endpoint===endpoint;});}
  function resolveAction(action){if(action)resolveWhere(function(x){return x.action===action;});}
  function actionLabel(el){if(!el)return"";return cleanText(el.getAttribute("aria-label")||el.getAttribute("title")||el.textContent||el.value||"",100);}
  function startActionProbe(target,action){
    if(probeTimer)clearTimeout(probeTimer);if(probeObserver)probeObserver.disconnect();
    var changed=false,r0=foregroundRequestVersion,e0=errorVersion,root=document.getElementById("app-root")||document.body;
    probeObserver=new MutationObserver(function(){changed=true;});
    if(root)probeObserver.observe(root,{childList:true,subtree:true,attributes:true,attributeFilter:["class","hidden","disabled","aria-expanded"]});
    probeTimer=setTimeout(function(){if(probeObserver)probeObserver.disconnect();probeObserver=null;probeTimer=null;if(errorVersion!==e0)return;if(foregroundRequestVersion!==r0||changed){resolveAction(action);return;}if(target.isConnected&&!target.disabled)record("noop","No visible response after action: "+action,{kind:"noop"});},3200);
  }

  document.addEventListener("click",function(event){var target=event.target&&event.target.closest?event.target.closest("button,[role='button'],input[type='submit'],a"):null;if(!target)return;if(target.closest("#swnw-error-diagnostic-hint")||target.id==="system-diagnostics-toggle")return;var label=actionLabel(target);if(!label)return;lastAction={label:label,ts:Date.now()};if(target.tagName==="A"&&target.getAttribute("href"))return;startActionProbe(target,label);},true);
  window.addEventListener("error",function(event){var m=event&&(event.message||(event.error&&event.error.message));if(m)record("javascript",m,{});});
  window.addEventListener("unhandledrejection",function(event){var r=event&&event.reason;record("promise",r&&r.message?r.message:r,{});});

  /* background «warm-up» probes (HEAD/OPTIONS to an edge function) are not user operations: a non-2xx answer must never reach staff */
  function isWarmProbe(method,endpoint){return /^(HEAD|OPTIONS)$/i.test(String(method||""))&&/\/functions\/v1\//.test(String(endpoint||""));}
  if(window.fetch&&!window.fetch.__swnwErrorMonitorWrapped){var nativeFetch=window.fetch;var wrapped=function(input,init){var method=(init&&init.method)||"GET",endpoint="",actionAtRequest=lastAction&&Date.now()-lastAction.ts<1200?lastAction.label:"";if(actionAtRequest)foregroundRequestVersion++;try{var u=new URL(typeof input==="string"?input:input.url,location.href);endpoint=u.origin+u.pathname;}catch(_){}return nativeFetch.apply(this,arguments).then(function(res){if(res&&res.ok){resolveEndpoint(endpoint);if(lastTransientAt)resolveWhere(function(x){return x.transient;});if(actionAtRequest)resolveAction(actionAtRequest);}else if(res&&res.status>=400&&!isWarmProbe(method,endpoint))record("http","HTTP "+res.status+" أثناء "+method,{status:res.status,endpoint:endpoint});return res;}).catch(function(err){record("network",err&&err.message?err.message:err,{endpoint:endpoint});throw err;});};wrapped.__swnwErrorMonitorWrapped=true;window.fetch=wrapped;}
  function patchToast(){var T=window.SSMPDToast;if(!T||typeof T.show!=="function"||T.show.__swnwErrorMonitorWrapped)return false;var original=T.show,wrapped=function(message,type){if(String(type||"").toLowerCase()==="error")record("toast",message,{});return original.apply(this,arguments);};wrapped.__swnwErrorMonitorWrapped=true;T.show=wrapped;return true;}
  var tries=0;(function waitToast(){tries++;if(patchToast()||tries>=24)return;setTimeout(waitToast,250);})();
  window.addEventListener("storage",function(e){if(e.key===STORAGE_KEY)emitStatus();});
  window.SWNWErrorMonitor={getRecent:load,getActive:activeItems,getStatus:status,isSuperAdmin:isSuperAdmin,clear:function(){try{localStorage.removeItem(STORAGE_KEY);}catch(_){}emitStatus();},resolveEndpoint:resolveEndpoint,resolveAction:resolveAction,resolveWhere:resolveWhere,record:record,storageKey:STORAGE_KEY};emitStatus();
})();
