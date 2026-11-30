/* ===========================================================
   SSMPD — إعدادات المشروع
   ⚠️ لا تُعِد كتابة هذا الملف بالكامل بعد إدخال مفاتيح Supabase —
   عدّل سطراً بعينه فقط. الكتابة فوقه بالخطأ توقف الدخول للوحة.
   =========================================================== */
window.SSMPD_CONFIG = {

  // إيقاف مؤقت بأمر المالك 2026-11-28: «مساعد إنستنكت» و«مساعد الموظف» القديم. غيّر القيمة لـ false يرجعوا.
  flags: { legacyAssistantsOff: true },

  updateNoticeTrial: true,

  centerName: "مركز عيادات سونو التخصصية — فرع حدائق الأهرام",

  // مفاتيح Supabase — تُملأ بعد إنشاء المشروع (خطوة البنية التحتية)
  supabase: {
    url: "https://api.swnwclinics.com",   // self-hosted Supabase on our server since 2026-11-10 (was https://uuijfbpgvtdxgaosqpxo.supabase.co)
    anonKey: "sb_publishable_FB80ujYJoicE5K1kBCABbP_gSZFYFzk"
  },

  // جسر أرشيف Google Drive — رابط Web App بعد نشر السكريبت من حساب المركز
  driveBridge: {
    webAppUrl: "https://script.google.com/macros/s/AKfycbzEs73BE101-gIlSx_qwdF625nSalQ2i6mob7mGqH3oN4x40NlZoowjNta3KtKaXYjTYA/exec",
    rootFolderName: "أرشيف SSMPD"
  },

  // مصروفات الإعلانات الفعلية — Apps Script Web App (OAuth، حساب المركز)
  adsExpensesWebAppUrl: "https://script.google.com/macros/s/AKfycbzkks4u3SUsQBLtIzN5o091dBANRA7Or1xm5KCBfG8ms1NyOhRAUG6mtZCcz51jlJrM3g/exec",

  // بصمة الكاش — ترفع مع أي تعديل على JS/CSS
  cacheVersion: 47
};

// مراقب أخطاء خفيف: يسجل فقط الأخطاء الفعلية وآخر زر مرتبط بها، بدون أسرار.
(function loadSystemErrorMonitor(){
  if(window.__SWNWSystemErrorMonitor || document.querySelector('script[data-system-error-monitor]')) return;
  var script=document.createElement('script');
  script.src='assets/js/system-error-monitor.js?v=system-errors-20261120-2';
  script.async=false;
  script.dataset.systemErrorMonitor='1';
  document.head.appendChild(script);
})();

// مدخل خفيف وثابت لصفحة تشخيص النظام. لا يشغل أي فحوصات في الخلفية.
(function loadSystemDiagnosticsLauncher(){
  if(window.__SWNWSystemDiagnosticsLauncher || document.querySelector('script[data-system-diagnostics-launcher]')) return;
  var script=document.createElement('script');
  script.src='assets/js/system-diagnostics-launcher.js?v=no-idle-loop-20261126-1';
  script.async=false;
  script.dataset.systemDiagnosticsLauncher='1';
  document.head.appendChild(script);
})();

// حماية مبكرة ضد تقطيع الشبكة: config.js يتحمل قبل auth.js، لذلك نلف SSMPDAuth
// لحظة إنشائه. ده يضمن الـ retry حتى لو المتصفح ماسك نسخة أقدم من auth.js.
(function installAuthNetworkResilience(){
  var stored;
  function networkError(err){
    var m=String(err&&err.message||err||"");
    return /Failed to fetch|NetworkError|Load failed|fetch failed|network request failed/i.test(m);
  }
  function retry(work,left,delay){
    return Promise.resolve().then(work).catch(function(err){
      if(!networkError(err)||left<=1) throw err;
      return new Promise(function(resolve){setTimeout(resolve,delay);})
        .then(function(){return retry(work,left-1,Math.min(Math.round(delay*1.7),1400));});
    });
  }
  function wrap(auth){
    if(!auth||auth.__networkResilienceV1) return auth;
    ["signIn","signUp","getSession","loadCurrentAdmin","resetPasswordForEmail"].forEach(function(name){
      if(typeof auth[name]!=="function") return;
      var original=auth[name];
      auth[name]=function(){
        var self=this,args=arguments;
        return retry(function(){return original.apply(self,args);},2,450);
      };
    });
    auth.__networkResilienceV1=true;
    return auth;
  }
  try{
    Object.defineProperty(window,"SSMPDAuth",{
      configurable:true,
      get:function(){return stored;},
      set:function(value){
        stored=wrap(value);
        Object.defineProperty(window,"SSMPDAuth",{value:stored,writable:true,configurable:true});
      }
    });
  }catch(e){}
})();

// الموديولات الإضافية لا نحمّلها على شاشة الدخول. ننتظر نجاح الدخول أولًا،
// وده يقلل طلبات الشبكة والـ observers وقت فتح الصفحة على الكمبيوتر والموبايل.
(function(){
  function afterAdminReady(fn){
    function check(){
      if(window.SSMPDAuth&&window.SSMPDAuth.currentAdmin){ fn(); return; }
      setTimeout(check,1500);
    }
    if(document.readyState==="complete") check();
    else window.addEventListener("load",check,{once:true});
  }
  function loadOnce(flag,src,dataKey){
    if(window[flag]||document.querySelector('script[data-post-login="'+dataKey+'"]')) return;
    var script=document.createElement("script");
    script.src=src; script.async=false; script.dataset.postLogin=dataKey;
    document.head.appendChild(script);
  }

  afterAdminReady(function(){
    loadOnce("__SSMPDHomeWelcomeRedesign","assets/js/home-welcome-redesign.js?v=home-welcome-20261025-2","home-welcome");
    loadOnce("__SSMPDPerformanceV2","assets/js/employee-performance.js?v=performance-v2-20261025-3","performance-v2");
    loadOnce("__SSMPDInsuranceContractsV1","assets/js/insurance-contracts.js?v=entity-claims-20261029-1","insurance");
    loadOnce("__SWNWTaskStageNavigation","assets/js/task-stage-navigation.js?v=task-stage-nav-20261108-1","task-stage-navigation");
    loadOnce("__SWNWLeadsArchiveGrantRuntimeV3","assets/js/leads-archive-permission-column.js?v=leads-grant-all-20261125-1","leads-archive-permission");
    loadOnce("__SWNWLeadsMissingDataEnhancement","assets/js/leads-missing-data-enhancement.js?v=english-digits-20261122-1","leads-missing-data");
    loadOnce("__SWNWContractServiceMapping","assets/js/contract-service-mapping.js?v=shared-tariffs-20261029-1","contract-service-mapping");
    loadOnce("__SWNWHRAccountLinkingFix","assets/js/hr-account-linking-fix.js?v=hr-account-link-20261102-1","hr-account-linking-fix");
    loadOnce("SWNJourneySandbox","assets/js/today-operations-sandbox.js?v=journey-sandbox-20261031-1","journey-sandbox");
    loadOnce("__SWNWTodayOperationsV1","assets/js/today-operations.js?v=open-under-name-20261130-1","today-operations");
    loadOnce("__SWNWTodayOperationsConsistency","assets/js/today-operations-consistency.js?v=dup-service-20261128-1","today-operations-consistency");
    loadOnce("__SWNWTodayOperationsDisplayV1","assets/js/today-operations-display.js?v=today-simplify-20261122-1","today-operations-display");
    loadOnce("__SWNWTodayOperationsUnifiedV1","assets/js/today-operations-unified.js?v=today-board-20261107-1","today-operations-unified");
    loadOnce("__SWNWTodayOperationsFinalizeV1","assets/js/today-operations-finalize.js?v=doctor-assistant-20261120-1","today-operations-finalize");
    loadOnce("__SWNWTodayOperationsQueueV1","assets/js/today-operations-queue.js?v=room-link-20261123-1","today-operations-queue");
    loadOnce("__SWNWNursingHomeV1","assets/js/nursing-home.js?v=patient-actions-20261129-5","nursing-home");
    loadOnce("__SWNWNursingDayOpsV1","assets/js/nursing-day-ops.js?v=patient-actions-20261129-5","nursing-day-ops");
    loadOnce("__SWNWPerformerSuppliesV1","assets/js/performer-supplies.js?v=patient-actions-20261129-5","performer-supplies");
    loadOnce("__SWNWNursingTriageStripV1","assets/js/nursing-triage-strip.js?v=assistant-nursing-20261120-1","nursing-triage-strip");
    loadOnce("__SWNWClinicalDraftsV1","assets/js/clinical-drafts.js?v=clinical-drafts-20261120-1","clinical-drafts");
  });
})();