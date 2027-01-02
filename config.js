/* ===========================================================
   SSMPD — إعدادات المشروع
   ⚠️ لا تُعِد كتابة هذا الملف بالكامل بعد إدخال مفاتيح Supabase —
   عدّل سطراً بعينه فقط. الكتابة فوقه بالخطأ توقف الدخول للوحة.
   =========================================================== */
window.SSMPD_CONFIG = {

  // إيقاف مؤقت بأمر المالك 2026-11-28: «مساعد إنستنكت» و«مساعد الموظف» القديم. غيّر القيمة لـ false يرجعوا.
  flags: { legacyAssistantsOff: true },

  // شاشات مستنية كلمة المدير الطبي (المرضى والاستقبال) أو المدير المالي (ورق الفواتير). false = زي النهارده بالظبط، وtrue = الشكل الجديد.
  switches: { phoneBackInside: false, askBeforeClosing: false, receptionPatientSearch: false, receiptSign: false, hideZeroDiscount: false },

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
  script.src='assets/js/system-error-monitor.js?v=h-f80515b2bbb2';
  script.async=false;
  script.dataset.systemErrorMonitor='1';
  document.head.appendChild(script);
})();

// مدخل خفيف وثابت لصفحة تشخيص النظام. لا يشغل أي فحوصات في الخلفية.
(function loadSystemDiagnosticsLauncher(){
  if(window.__SWNWSystemDiagnosticsLauncher || document.querySelector('script[data-system-diagnostics-launcher]')) return;
  var script=document.createElement('script');
  script.src='assets/js/system-diagnostics-launcher.js?v=h-96e909fe1dc4';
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
    loadOnce("__SSMPDHomeWelcomeRedesign","assets/js/home-welcome-redesign.js?v=h-26aa34339be2","home-welcome");
    loadOnce("__SSMPDPerformanceV2","assets/js/hr/employee-performance.js?v=h-fd15a29fd973","performance-v2");
    loadOnce("__SSMPDInsuranceContractsV1","assets/js/finance/insurance-contracts.js?v=h-6422441ee050","insurance");
    loadOnce("__SWNWTaskStageNavigation","assets/js/content/task-stage-navigation.js?v=h-3bf05a082b48","task-stage-navigation");
    loadOnce("__SWNWLeadsArchiveGrantRuntimeV3","assets/js/leads/leads-archive-permission-column.js?v=h-cc50a72973d4","leads-archive-permission");
    loadOnce("__SWNWLeadsMissingDataEnhancement","assets/js/leads/leads-missing-data-enhancement.js?v=h-13797fb3e9bf","leads-missing-data");
    loadOnce("__SWNWContractServiceMapping","assets/js/contracts/contract-service-mapping.js?v=h-678f4a33e4e5","contract-service-mapping");
    loadOnce("__SWNWHRAccountLinkingFix","assets/js/hr/hr-account-linking-fix.js?v=h-f4312119b1d4","hr-account-linking-fix");
    loadOnce("SWNJourneySandbox","assets/js/today/today-operations-sandbox.js?v=h-7bc7b3809a20","journey-sandbox");
    loadOnce("__SWNWTodayOperationsV1","assets/js/today/today-operations.js?v=h-0984d77e4441","today-operations");
    loadOnce("__SWNWTodayOperationsConsistency","assets/js/today/today-operations-consistency.js?v=h-72b1e75b14dc","today-operations-consistency");
    loadOnce("__SWNWTodayOperationsDisplayV1","assets/js/today/today-operations-display.js?v=h-22e43812329c","today-operations-display");
    loadOnce("__SWNWTodayOperationsUnifiedV1","assets/js/today/today-operations-unified.js?v=h-552984c0a669","today-operations-unified");
    loadOnce("__SWNWTodayOperationsFinalizeV1","assets/js/today/today-operations-finalize.js?v=h-f625eb77dd41","today-operations-finalize");
    loadOnce("__SWNWTodayOperationsQueueV1","assets/js/today/today-operations-queue.js?v=h-228b8b22e268","today-operations-queue");
    loadOnce("__SWNWNursingHomeV1","assets/js/patients/nursing-home.js?v=h-84144a58614f","nursing-home");
    loadOnce("__SWNWNursingDayOpsV1","assets/js/patients/nursing-day-ops.js?v=h-03b9e3c68f86","nursing-day-ops");
    loadOnce("__SWNWPerformerSuppliesV1","assets/js/inventory/performer-supplies.js?v=h-43e48364bc7d","performer-supplies");
    loadOnce("__SWNWNursingTriageStripV1","assets/js/patients/nursing-triage-strip.js?v=h-8f556e17366d","nursing-triage-strip");
    loadOnce("__SWNWClinicalDraftsV1","assets/js/patients/clinical-drafts.js?v=h-93bd476f540f","clinical-drafts");
  });
})();