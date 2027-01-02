/* SSMPD — نقطة البداية: الدخول، الشِل العام، التنقّل بين الشاشات */
(function () {
  "use strict";

  var R = window.SSMPDRoles;
  var currentTab = null;
  var realtimeChannel = null;
  var commentsChannel = null;
  var leadsChannel = null;
  var kudosChannel = null;
  var pollTimer = null;
  var usageSessionId = null;
  var usageHeartbeatTimer = null;

  var RENDERERS = {
    human_resources: window.SSMPDHumanResources,
    training_evaluation: window.SSMPDTrainingEvaluation,
    system_guides: window.SSMPDSystemGuides,
    price_lists: window.SSMPDPriceLists,
    home: window.SSMPDPersonalHome,
    summary: window.SSMPDRenderSummary,
    production: window.SSMPDRenderProduction,
    review: window.SSMPDRenderReview,
    design: window.SSMPDRenderDesign,
    publish: window.SSMPDRenderPublish,
    comments: window.SSMPDRenderComments,
    clinic_info: window.SSMPDRenderClinicInfo,
    org_legal: window.SSMPDRenderOrgLegal,
    reports: window.SSMPDRenderReports,
    // «عيادتي اليوم» (owner 2026-12-21): its own tab; the cards file stays lazy (assets/js/management/doctor-day.js)
    doctor_day: { render: function (c) { var go = function () { window.SSMPDDoctorDay.render(c, { onBack: function () { switchTab("reports"); } }); }; if (window.SSMPDDoctorDay) { go(); return; } c.innerHTML = '<div class="section">جارٍ التحميل…</div>'; Promise.resolve(window.SSMPDLazy ? window.SSMPDLazy.script(["assets/js/management/doctor-day.js?v=h-34b684b4233d"]) : null).then(function () { if (c.isConnected && window.SSMPDDoctorDay) go(); }).catch(function () { c.innerHTML = '<div class="section">تعذر تحميل الشاشة. أعد المحاولة.</div>'; }); } },
    // «حسابي» (owner 2026-12-21 «وحسابي كمان علشان يعرف حسابه»): the doctor's own account, lazy (assets/js/management/doctor-account.js)
    doctor_account: { render: function (c) { var go = function () { window.SSMPDDoctorAccount.render(c, { onBack: function () { switchTab("doctor_day"); } }); }; if (window.SSMPDDoctorAccount) { go(); return; } c.innerHTML = '<div class="section">جارٍ التحميل…</div>'; Promise.resolve(window.SSMPDLazy ? window.SSMPDLazy.script(["assets/js/management/doctor-account.js?v=h-dfa202407a4b"]) : null).then(function () { if (c.isConnected && window.SSMPDDoctorAccount) go(); }).catch(function () { c.innerHTML = '<div class="section">تعذر تحميل الشاشة. أعد المحاولة.</div>'; }); } },
    // «الأسئلة والقرارات» (owner 2026-12-26): one account only (roles.js); its files load with it
    questions_decisions: { render: function (c) { var go = function () { window.SSMPDDecisions.render(c); }; if (window.SSMPDDecisions) { go(); return; } c.innerHTML = '<div class="section">جارٍ التحميل…</div>'; Promise.resolve(window.SSMPDLazy ? Promise.all([window.SSMPDLazy.css("assets/css/questions-decisions.css?v=h-687d8f58db50"), window.SSMPDLazy.script("assets/js/questions-decisions.js?v=h-e40dfdf41dcf")]) : null).then(function () { if (c.isConnected && window.SSMPDDecisions) go(); }).catch(function () { c.innerHTML = '<div class="section">تعذر تحميل الشاشة. أعد المحاولة.</div>'; }); } },
    performance: window.SSMPDRenderPerformance,
    indicator_reports: window.SSMPDIndicatorReports,
    staff_kpi: window.SSMPDRenderStaffKpi,
    my_kpi: window.SSMPDRenderMyKpi,
    archive: window.SSMPDRenderArchive,
    patients: window.SSMPDRenderPatients,
    leads: window.SSMPDRenderLeads,
    contracting_entities: window.SSMPDRenderContractingEntities,
    admin: window.SSMPDRenderAdmin,
    metaads: window.SSMPDRenderMetaAds,
    mediabuyer: window.SSMPDRenderMediaBuyer,
    reception_services: window.SSMPDReception,
    inpatient_services: window.SSMPDInpatientServices,
    hospital_support: window.SSMPDHospitalSupport,
    lab_radiology: window.SSMPDLabRadiology,
    booking_cash: window.SSMPDBookingCash,
    accounting: window.SSMPDRenderAccounting,
    tasks: window.SSMPDRenderTasks,
    inventory: window.SSMPDRenderInventory,
    instinct: window.SSMPDInstinct
  };
  var TAB_LABELS = {
    human_resources: "الموارد البشرية",
    training_evaluation: "التدريب والتقييم",
    system_guides: "دليل النظام",
    price_lists: "الخدمات ولوائح الأسعار",
    home: "الرئيسية الشخصية",
    doctor_day: "عيادتي اليوم",
    doctor_account: "حسابي",
    summary: "الملخص العام",
    production: "إنتاج المحتوى",
    review: "إدارة المحتوى",
    design: "شاشة التصميم",
    publish: "النشر",
    comments: "التعليقات",
    clinic_info: "تحديث بيانات الشات بوت",
    org_legal: "بيانات الشركة والفروع",
    reports: "التقارير",
    performance: "أداء البوستات",
    indicator_reports: "تقارير المؤشرات والإجراءات",
    staff_kpi: "أداء الفريق",
    my_kpi: "أدائي",
    archive: "الأرشيف",
    patients: "أرشيف المرضى",
    leads: "إدارة الليدز والتواصل",
    contracting_entities: "جهات التعاقد",
    admin: "لوحة التحكم",
    metaads: "إعلانات Meta Ads",
    mediabuyer: "وكيل الإعلانات",
    reception_services: "خدمات العيادات الخارجية",
    inpatient_services: "خدمات الإقامة الداخلية",
    hospital_support: "الخدمات المساندة",
    lab_radiology: "المعمل والأشعة",
    booking_cash: "خزينة الاستقبال والحجوزات",
    accounting: "الحسابات",
    tasks: "المهام",
    inventory: "المخزن والجرد",
    instinct: "مساعد إنستنكت",
    questions_decisions: "الأسئلة والقرارات"
  };
  if(window.SSMPDUITitles)TAB_LABELS=window.SSMPDUITitles.tabs;

  function root() { return document.getElementById("app-root"); }

  function showAuthScreen(mode, errorMsg) {
    mode = mode || "login";
    if(window.SSMPDI18n&&window.SSMPDI18n.setPageTitle)window.SSMPDI18n.setPageTitle("");
    var html = '<div class="auth-screen"><div class="auth-box">' +
      '<img class="logo" src="assets/img/logo.svg" alt="Swnw">' +
      "<h1> <!--ssmpd-i18n:%D9%84%D9%88%D8%AD%D8%A9%20%D8%A5%D9%86%D8%AA%D8%A7%D8%AC%20%D8%A7%D9%84%D9%85%D8%AD%D8%AA%D9%88%D9%89-->لوحة إنتاج المحتوى</h1><p class=\"sub\">" + window.SSMPD_CONFIG.centerName + '</p>' +
      (errorMsg ? '<div class="err-msg">' + errorMsg + '</div>' : '') +
      /* a real form: Enter in any field presses the button, and the browser's password saver knows it */
      "<form id=\"auth-form\" novalidate><div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A8%D8%B1%D9%8A%D8%AF%20%D8%A7%D9%84%D8%A5%D9%84%D9%83%D8%AA%D8%B1%D9%88%D9%86%D9%8A-->البريد الإلكتروني</label><input id=\"auth-email\" type=\"email\" autocomplete=\"username\" autocapitalize=\"off\" autocorrect=\"off\" spellcheck=\"false\"></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1-->كلمة السر</label><input id=\"auth-pass\" type=\"password\" autocomplete=\"current-password\" autocapitalize=\"off\" autocorrect=\"off\" spellcheck=\"false\"></div>";

    if (mode === "signup") {
      html += "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</label><input id=\"auth-name\"></div>" +
        "<button type=\"submit\" class=\"btn block\" id=\"auth-submit\"> <!--ssmpd-i18n:%D8%A5%D9%86%D8%B4%D8%A7%D8%A1%20%D8%A7%D9%84%D8%AD%D8%B3%D8%A7%D8%A8-->إنشاء الحساب</button></form>" +
        "<p style=\"margin-top:14px;font-size:12px;\"><a href=\"#\" id=\"switch-mode\"> <!--ssmpd-i18n:%D8%B9%D9%86%D8%AF%D9%83%20%D8%AD%D8%B3%D8%A7%D8%A8%D8%9F%20%D8%B3%D8%AC%D9%91%D9%84%20%D8%A7%D9%84%D8%AF%D8%AE%D9%88%D9%84-->عندك حساب؟ سجّل الدخول</a></p>";
    } else {
      html += "<button type=\"submit\" class=\"btn block\" id=\"auth-submit\"> <!--ssmpd-i18n:%D8%AF%D8%AE%D9%88%D9%84-->دخول</button></form>" +
        "<p style=\"margin-top:14px;font-size:12px;\"><a href=\"#\" id=\"forgot-pass\"> <!--ssmpd-i18n:%D9%86%D8%B3%D9%8A%D8%AA%20%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1%D8%9F-->نسيت كلمة السر؟</a></p>" +
        "<p style=\"margin-top:6px;font-size:12px;\"><a href=\"#\" id=\"switch-mode\"> <!--ssmpd-i18n:%D8%AD%D8%B3%D8%A7%D8%A8%20%D8%AC%D8%AF%D9%8A%D8%AF%D8%9F%20%D8%A7%D8%B6%D8%BA%D8%B7%20%D9%87%D9%86%D8%A7%20(%D9%84%D9%88%20%D8%A7%D8%AA%D8%B6%D9%81%D8%AA%20%D9%85%D9%86%20%D8%A7%D9%84%D8%A3%D8%AF%D9%85%D9%86)-->حساب جديد؟ اضغط هنا (لو اتضفت من الأدمن)</a></p>";
    }
    html += "</div><footer style=\"text-align:center;font-size:11px;color:var(--c-muted);padding:14px 0;\"> <!--ssmpd-i18n:%C2%A9%20%D8%AC%D9%85%D9%8A%D8%B9%20%D8%A7%D9%84%D8%AD%D9%82%D9%88%D9%82%20%D9%85%D8%AD%D9%81%D9%88%D8%B8%D8%A9%20%D9%84%D8%B4%D8%B1%D9%83%D8%A9%20%D8%AF%D8%A7%D8%B1%20%D8%A7%D9%84%D9%86%D9%82%D8%A7%D9%87%D8%A9%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A9-->© جميع الحقوق محفوظة لشركة دار النقاهة الطبية</footer></div>";
    root().innerHTML = html;
    if (!root().querySelector("[data-language-switch]")) root().querySelector(".auth-box").insertAdjacentHTML("afterbegin",window.SSMPDI18n.buttonHtml());

    document.getElementById("switch-mode").onclick = function (e) {
      e.preventDefault();
      showAuthScreen(mode === "login" ? "signup" : "login");
    };

    var forgotLink = document.getElementById("forgot-pass");
    if (forgotLink) {
      forgotLink.onclick = function (e) {
        e.preventDefault();
        openForgotPasswordModal();
      };
    }

    var sending = false;
    document.getElementById("auth-form").onsubmit = function (e) { e.preventDefault(); };  // Enter clicks «دخول» itself
    document.getElementById("auth-submit").onclick = function () {
      if (sending) return;
      var email = document.getElementById("auth-email").value.trim();
      // تريم زي الإيميل بالظبط — بيمنع مسافة/سطر جديد مخفي (شائع لو الباسورد
      // اتنسخ من رسالة واتساب/ماسنجر) يسبب "الباسورد غلط" وهو أصلاً صح
      var pass = document.getElementById("auth-pass").value.trim();
      if (!email || !pass) { showAuthScreen(mode, "اكتب البريد وكلمة السر"); return; }

      sending = true;
      var action;
      if (mode === "signup") {
        var name = document.getElementById("auth-name").value.trim();
        action = window.SSMPDAuth.signUp(email, pass, name);
      } else {
        action = window.SSMPDAuth.signIn(email, pass);
      }

      action.then(function () { try{sessionStorage.removeItem(ACTIVE_TAB_KEY);}catch(e){} if(window.SSMPDNavState)window.SSMPDNavState.clear();
        // «جلستك انتهت — سجّل دخولك تاني» → «سجّل دخول» (db.js): back to the same screen — only for the same member (the owner check in boot)
        try{var rl=JSON.parse(sessionStorage.getItem('ssmpd_relogin')||'null');sessionStorage.removeItem('ssmpd_relogin');if(rl&&rl.tab&&rl.owner){sessionStorage.setItem(ACTIVE_TAB_KEY,rl.tab);sessionStorage.setItem('ssmpd_active_tab_owner',rl.owner);}}catch(e){}
        return bootAfterAuth(); })
        .catch(function (err) {
          showAuthScreen(mode, translateAuthError(err));
        });
    };
  }

  function translateAuthError(err) {
    var m = String(err && err.message || err);
    if (m === "NOT_INVITED") return "هذا البريد غير مُضاف من مدير المركز. اطلب من السوبر أدمن يضيفك أولاً.";
    if (m === "INACTIVE") return "حسابك موقوف حالياً. تواصل مع مدير المركز.";
    if (/Invalid login credentials/i.test(m)) return "البريد أو كلمة السر غلط.";
    if (/Email not confirmed/i.test(m)) return "البريد لسه محتاج تأكيد.";
    if (/already (been )?registered|already exists/i.test(m)) return "الإيميل ده عليه حساب دخول بالفعل (ممكن يكون حساب في بوابة المرضى). لو حسابك، ادخل من «عندك حساب؟ سجّل الدخول» بنفس الباسورد أو استخدم «نسيت كلمة السر؟». لو ده إيميل بوابة مرضى، اطلب من المدير يضيفك بإيميل تاني.";
    if (/captcha/i.test(m)) return "تحقق الأمان ما اكتملش. حدّث الصفحة وجرّب تاني، ولو استمر جرّب متصفح Chrome.";
    return m;
  }

  // supabase-js reports PASSWORD_RECOVERY only after getSession() has already resolved, so detect a
  // reset link from the URL itself while the scripts load (the hash is still present at this point).
  var recoveryMode = /(^|[#&?])type=recovery(&|$)/.test(String(window.location.hash || "") + "&" + String(window.location.search || ""));
  // لوحة مؤشرات الاستثمار (/sono-dashboard/) مالهاش صفحة دخول: لو مفيش جلسة بتحوّل هنا بـ ?next=/sono-dashboard/…
  // وبعد الدخول (أو لو الجلسة موجودة) نرجّع المستخدم لها — بس لمسار جوه /sono-dashboard/ على نفس الموقع.
  // الرجوع قبل تحميل صف admins هنا: اللوحة ليها جدول صلاحيات خاص (legacy_dashboard.admins، فيه مستثمرين مش موظفين هنا)،
  // واللوحة هي اللي بتقرر مين يدخل — فمش لازم نقفل الجلسة لحساب مالوش صف في الداشبورد الرئيسي.
  function returnToSubDashboard() {
    try {
      var next = new URLSearchParams(location.search).get("next") || "";
      if (!/^\/sono-dashboard\/[^\\]*$/.test(next) || /\/\/|\.\./.test(next)) return false;
      var base = location.pathname.replace(/\/[^\/]*$/, "");
      location.replace(base + next);
      return true;
    } catch (e) { return false; }
  }

  function bootAfterAuth() {
    return window.SSMPDAuth.getSession().then(function (session) {
      if (!session) { showAuthScreen("login"); return; }
      window.SSMPDAuth.currentUser = session.user;
      if (returnToSubDashboard()) return;
      return window.SSMPDAuth.loadCurrentAdmin(session.user.id, session.user.email).then(function () {
        renderShell();
        if (window.SSMPDBranchScope) window.SSMPDBranchScope.start();
        startUsageSession();
      });
    }).catch(function (err) {
      if (window.console) console.error("dashboard boot failed", err);
      if (recoveryMode) return; // never drop a recovery session before the new password is saved
      window.SSMPDAuth.signOut();
      showAuthScreen("login", translateAuthError(err));
    });
  }

  // ---------- تقرير الاستخدام: جلسة واحدة = من تحميل الداشبورد لحد الخروج/آخر نبضة ----------
  // (تقرير الاستخدام نفسه بيتعرض في لوحة التحكم — render-admin.js)
  function startUsageSession() {
    var admin = window.SSMPDAuth.currentAdmin;
    if (!admin || !admin.id) return;
    window.SSMPDDb.startLoginSession(admin.id).then(function (row) {
      usageSessionId = row.id;
      if (usageHeartbeatTimer) clearInterval(usageHeartbeatTimer);
      usageHeartbeatTimer = setInterval(function () {
        if (usageSessionId) window.SSMPDDb.touchLoginSession(usageSessionId).catch(function () {});
      }, 120000);
    }).catch(function () {});
  }

  var ACTIVE_TAB_KEY = "ssmpd_active_tab";

  function renderShell() {
    if(window.SSMPDDashboardHelp)window.SSMPDDashboardHelp.dispose();
    var admin = window.SSMPDAuth.currentAdmin;
    var tabs = Object.keys(TAB_LABELS).filter(function (t) { return R.canSeeTab(admin, t); });
    var displayName = escapeHtml(admin.name || admin.email);
    var roleLabel = window.SSMPDUITitles?window.SSMPDUITitles.chips(admin):R.rolesOf(admin).map(function(role){return '<span class="role-badge account-role-chip">'+window.SSMPDI18n.textHtml(R.ALL[role]||role)+'</span>';}).join('');
    var accountHtml=window.SSMPDUITitles?window.SSMPDUITitles.identity(admin):'<div class="header-account"><b>'+displayName+'</b></div>';

    // قائمة منسدلة موحّدة (أيقونة بجانب الاسم) — بالترتيب اللي طلبه المستخدم بالظبط:
    // الاسم، ثم الدور، ثم إنتاج المحتوى، ثم أرشيف المرضى، ثم إدارة الليدز والتواصل، ثم تغيير كلمة السر،
    // ثم لوحة التحكم (لو سوبر أدمن)، ثم خروج
    // ملحوظة مهمة: "أرشيف المرضى" و"إدارة الليدز" و"لوحة التحكم" بقوا تابات
    // القائمة المنسدلة فقط — اتشالوا من شريط التابات العادي (وقائمة الموبايل
    // القديمة) عشان ميبقوش متكررين في مكانين، ويبانوا بس في المكان اللي
    // المستخدم طلبه (جوه القائمة المنسدلة).
    var mainSuiteTabs = tabs.filter(function (t) { return ["human_resources", "training_evaluation", "system_guides", "price_lists", "home", "doctor_day", "doctor_account", "reception_services", "inpatient_services", "hospital_support", "lab_radiology", "booking_cash", "patients", "leads", "contracting_entities", "clinic_info", "org_legal", "reports", "admin", "accounting", "tasks", "inventory", "staff_kpi", "my_kpi", "indicator_reports", "instinct", "questions_decisions"].indexOf(t) === -1; });

    function tabButtonsHtml() {
      return mainSuiteTabs.map(function (t) { return '<button class="tab-btn" data-tab="' + t + '">' + window.SSMPDI18n.textHtml(TAB_LABELS[t]) + '</button>'; }).join("");
    }
    var ddItems = tabs.indexOf('doctor_day') !== -1 ? '<button class="ud-item" data-goto="doctor_day">عيادتي اليوم</button>' : '';
    if (tabs.indexOf('doctor_account') !== -1) ddItems += '<button class="ud-item" data-goto="doctor_account">حسابي</button>';  // «حسابي» right after it (owner 2026-12-21)  // first for a doctor (owner 2026-12-21)
    if (tabs.indexOf('home') !== -1) ddItems += '<button class="ud-item" data-goto="home">الرئيسية الشخصية</button>';
    if (tabs.indexOf('questions_decisions') !== -1) ddItems += '<button class="ud-item" data-goto="questions_decisions">الأسئلة والقرارات</button>';
    if(tabs.indexOf('human_resources')!==-1)ddItems+='<button class="ud-item" data-goto="human_resources">الموارد البشرية</button>';
    if(tabs.indexOf('training_evaluation')!==-1)ddItems+='<button class="ud-item" data-goto="training_evaluation">التدريب والتقييم</button>';
    if(tabs.indexOf('system_guides')!==-1)ddItems+='<button class="ud-item" data-goto="system_guides">دليل النظام</button>';
    if(tabs.indexOf('price_lists')!==-1&&tabs.indexOf('contracting_entities')===-1)ddItems+='<button class="ud-item" data-goto="price_lists">جهات التعاقد ولوائح الأسعار</button>';
    if (mainSuiteTabs.length) ddItems += '<button class="ud-item" data-goto="'+mainSuiteTabs[0]+'">'+window.SSMPDI18n.textHtml(R.isControlledFinance(admin)?TAB_LABELS[mainSuiteTabs[0]]:'إنتاج المحتوى')+'</button>';
    if (tabs.indexOf("patients") !== -1) ddItems += "<button class=\"ud-item\" data-goto=\"patients\"> <!--ssmpd-i18n:%D8%A3%D8%B1%D8%B4%D9%8A%D9%81%20%D8%A7%D9%84%D9%85%D8%B1%D8%B6%D9%89-->أرشيف المرضى</button>";
    if (tabs.indexOf("leads") !== -1) ddItems += "<button class=\"ud-item\" data-goto=\"leads\"> <!--ssmpd-i18n:%D8%A5%D8%AF%D8%A7%D8%B1%D8%A9%20%D8%A7%D9%84%D9%84%D9%8A%D8%AF%D8%B2%20%D9%88%D8%A7%D9%84%D8%AA%D9%88%D8%A7%D8%B5%D9%84-->إدارة الليدز والتواصل</button>";
    if (tabs.indexOf("tasks") !== -1) ddItems += '<button class="ud-item" data-goto="tasks">المهام</button>';
    if (tabs.indexOf("instinct") !== -1) ddItems += '<button class="ud-item" data-goto="instinct">مساعد إنستنكت</button>';
    if (tabs.indexOf("indicator_reports") !== -1) ddItems += '<button class="ud-item" data-goto="indicator_reports">تقارير المؤشرات والإجراءات</button>';
    if (tabs.indexOf("staff_kpi") !== -1) ddItems += '<button class="ud-item" data-goto="staff_kpi">أداء الفريق</button>';
    if (tabs.indexOf("my_kpi") !== -1) ddItems += '<button class="ud-item" data-goto="my_kpi">أدائي</button>';
    if (tabs.indexOf("inventory") !== -1 && admin.inventory_assigned===false && admin.inventory_supply_access) ddItems += '<button class="ud-item" data-goto="inventory">'+(admin.inventory_assigned===false&&admin.inventory_supply_access?'طلب مستلزمات':'المخزن والجرد')+'</button>';
    if (tabs.indexOf("contracting_entities") !== -1) ddItems += "<button class=\"ud-item\" data-goto=\"contracting_entities\"> <!--ssmpd-i18n:%D8%AC%D9%87%D8%A7%D8%AA%20%D8%A7%D9%84%D8%AA%D8%B9%D8%A7%D9%82%D8%AF-->جهات التعاقد</button>";
    if (tabs.indexOf("clinic_info") !== -1) ddItems += '<button class="ud-item" data-goto="clinic_info">' + window.SSMPDI18n.textHtml(TAB_LABELS.clinic_info) + "</button>";
    if (tabs.indexOf("org_legal") !== -1) ddItems += '<button class="ud-item" data-goto="org_legal">' + window.SSMPDI18n.textHtml(TAB_LABELS.org_legal) + "</button>";
    if (tabs.indexOf("reports") !== -1) ddItems += '<button class="ud-item" data-goto="reports">' + window.SSMPDI18n.textHtml(TAB_LABELS.reports) + "</button>";
    if (tabs.indexOf("accounting") !== -1) ddItems += "<button class=\"ud-item\" data-goto=\"accounting\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%B3%D8%A7%D8%A8%D8%A7%D8%AA-->الحسابات</button>";
    if (tabs.indexOf("reception_services") !== -1) ddItems += '<button class="ud-item" data-goto="reception_services">خدمات العيادات الخارجية</button>';
    if (tabs.indexOf("inpatient_services") !== -1) ddItems += '<button class="ud-item" data-goto="inpatient_services">خدمات الإقامة الداخلية</button>';
    if (tabs.indexOf("hospital_support") !== -1) ddItems += '<button class="ud-item" data-goto="hospital_support">الخدمات المساندة</button>';
    if (tabs.indexOf("lab_radiology") !== -1) ddItems += '<button class="ud-item" data-goto="lab_radiology">المعمل والأشعة</button>';
    if (tabs.indexOf("booking_cash") !== -1) ddItems += '<button class="ud-item" data-goto="booking_cash">خزينة الاستقبال والحجوزات</button>';
    // لوحة مؤشرات الاستثمار (sono-dashboard): بقت على سيرفرنا جوه الداشبورد (/sono-dashboard/) وبتستخدم نفس جلسة الدخول — تاب جديد، للسوبر أدمن والمدير العام بس
    if (R.isSuperAdmin(admin) || admin.role === "general_manager") {
      ddItems += '<a class="ud-item" href="sono-dashboard/" target="_blank" rel="noopener" style="display:block;text-decoration:none;color:inherit;">' + window.SSMPDI18n.textHtml("لوحة مؤشرات الاستثمار") + ' ↗</a>';
    }
    if ((admin.has_verification_management_access || R.isSuperAdmin(admin)) && window.SSMPDRenderPatientVerification) {
      ddItems += "<button class=\"ud-item\" id=\"ud-patient-verification\"> <!--ssmpd-i18n:%D8%B7%D9%84%D8%A8%D8%A7%D8%AA%20%D8%AA%D8%AD%D9%82%D9%82%20%D9%87%D9%88%D9%8A%D8%A9%20%D8%A7%D9%84%D9%85%D8%B1%D8%B6%D9%89-->طلبات تحقق هوية المرضى</button>";
    }
    ddItems += "<button class=\"ud-item\" id=\"ud-change-pass\"> <!--ssmpd-i18n:%D8%AA%D8%BA%D9%8A%D9%8A%D8%B1%20%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1-->تغيير كلمة السر</button>";
    if (tabs.indexOf("admin") !== -1) ddItems += "<button class=\"ud-item\" data-goto=\"admin\"> <!--ssmpd-i18n:%D9%84%D9%88%D8%AD%D8%A9%20%D8%A7%D9%84%D8%AA%D8%AD%D9%83%D9%85-->لوحة التحكم</button>";

    // شريط تابات عادي على الشاشات الكبيرة + زرار قائمة منسدلة (اسم + سهم) يظهر بدل الشريط على الموبايل/التابلت
    // ترتيب محتوى القائمة المنسدلة زي ما طلب المستخدم بالظبط: الاسم، ثم الدور، ثم قائمة التابات، ثم خروج
    var html = '<div class="app-shell"><div class="topbar">' +
      "<div class=\"brand\"><img src=\"assets/img/mark.svg\" alt=\"\"><span id=\"brand-section-name\"> <!--ssmpd-i18n:%D9%85%D8%B1%D9%83%D8%B2%20%D8%B9%D9%8A%D8%A7%D8%AF%D8%A7%D8%AA%20%D8%B3%D9%88%D9%86%D9%88%20%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5%D9%8A%D8%A9-->مركز عيادات سونو التخصصية</span></div>" +
      '<div class="topbar-tools"><button id="dashboard-help-toggle" class="btn ghost sm header-icon" type="button" aria-label="مساعدة الداشبورد" title="مساعدة الداشبورد" aria-expanded="false"><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><circle cx="12" cy="12" r="9"></circle><path d="M9.5 9a2.5 2.5 0 0 1 5 0c0 2-2.5 2-2.5 4"></path><path d="M12 16h.01"></path></svg></button><div class="global-search">' +
      '<button id="global-search-toggle" class="btn ghost sm header-icon" type="button" aria-label="بحث" data-i18n-aria-label="%D8%A8%D8%AD%D8%AB" title="بحث" data-i18n-title="%D8%A8%D8%AD%D8%AB" aria-expanded="false" aria-controls="global-search-panel"><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"></circle><path d="m16 16 4.5 4.5"></path></svg><span class="gs-label">ابحث في الأقسام…</span></button>' +
      '<div id="global-search-panel" class="global-search-panel" role="search" hidden><button type="button" class="gs-close" id="global-search-close" aria-label="إغلاق البحث" title="إغلاق">×</button><label for="global-search-input" data-i18n-text="%D8%A8%D8%AD%D8%AB%20%D9%81%D9%8A%20%D8%A7%D9%84%D8%A3%D9%82%D8%B3%D8%A7%D9%85%20%D8%A7%D9%84%D9%85%D8%AA%D8%A7%D8%AD%D8%A9%20%D9%84%D9%83">بحث في الأقسام المتاحة لك</label>' +
      '<input id="global-search-input" type="search" placeholder="اكتب حرفين على الأقل…" data-i18n-placeholder="%D8%A7%D9%83%D8%AA%D8%A8%20%D8%AD%D8%B1%D9%81%D9%8A%D9%86%20%D8%B9%D9%84%D9%89%20%D8%A7%D9%84%D8%A3%D9%82%D9%84%E2%80%A6" aria-label="البحث في الداشبورد" data-i18n-aria-label="%D8%A7%D9%84%D8%A8%D8%AD%D8%AB%20%D9%81%D9%8A%20%D8%A7%D9%84%D8%AF%D8%A7%D8%B4%D8%A8%D9%88%D8%B1%D8%AF" autocomplete="off" aria-controls="global-search-results">' +
      '<div id="global-search-results" aria-live="polite" hidden></div></div></div>' +
      '<button class="btn ghost sm header-icon" id="kudos-send-btn" type="button" title="ابعت شكر" data-i18n-title="%D8%A7%D8%A8%D8%B9%D8%AA%20%D8%B4%D9%83%D8%B1" aria-label="ابعت شكر" data-i18n-aria-label="%D8%A7%D8%A8%D8%B9%D8%AA%20%D8%B4%D9%83%D8%B1" hidden><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.5A4 4 0 0 1 19 10c0 5.5-7 10-7 10z"></path></svg></button>' +
      '<div style="position:relative;">' +
      "<button class=\"btn ghost sm header-icon\" id=\"notif-bell-btn\" type=\"button\" title=\"الإشعارات\" data-i18n-title=\"%D8%A7%D9%84%D8%A5%D8%B4%D8%B9%D8%A7%D8%B1%D8%A7%D8%AA\" data-i18n-title=\"%D8%A7%D9%84%D8%A5%D8%B4%D8%B9%D8%A7%D8%B1%D8%A7%D8%AA\" hidden style=\"position:relative;\"><svg viewBox='0 0 24 24' width='22' height='22' fill='none' stroke='currentColor' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round' aria-hidden='true'><path d='M6 17V11a6 6 0 0 1 12 0v6l1.5 2h-15z'></path><path d='M10 21h4'></path></svg>" +
      '<span id="notif-badge" hidden style="position:absolute;top:-6px;left:-6px;background:#D0402A;color:#fff;border-radius:10px;font-size:10px;padding:1px 5px;line-height:1.4;">0</span></button>' +
      '<div id="notif-panel" hidden style="position:absolute;top:100%;left:0;width:300px;background:var(--c-card);border:1px solid var(--c-border);border-radius:10px;margin-top:4px;max-height:360px;overflow:auto;z-index:60;box-shadow:0 6px 18px rgba(0,0,0,.12);"></div>' +
      '</div>' +
      window.SSMPDI18n.buttonHtml() + '<div class="who">' +
      "<button class=\"user-menu-icon\" id=\"user-menu-btn\" type=\"button\" title=\"القائمة\" data-i18n-title=\"%D8%A7%D9%84%D9%82%D8%A7%D8%A6%D9%85%D8%A9\" data-i18n-title=\"%D8%A7%D9%84%D9%82%D8%A7%D8%A6%D9%85%D8%A9\" aria-label=\"القائمة\" data-i18n-aria-label=\"%D8%A7%D9%84%D9%82%D8%A7%D8%A6%D9%85%D8%A9\" data-i18n-aria-label=\"%D8%A7%D9%84%D9%82%D8%A7%D8%A6%D9%85%D8%A9\"><svg class='um-user' viewBox='0 0 24 24' width='22' height='22' fill='none' stroke='currentColor' stroke-width='1.8' stroke-linecap='round' aria-hidden='true'><circle cx='12' cy='8' r='4'></circle><path d='M4.5 20a7.5 7.5 0 0 1 15 0'></path></svg><svg class='um-chev' viewBox='0 0 24 24' width='20' height='20' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round' aria-hidden='true'><path d='m6 9 6 6 6-6'></path></svg></button>" +
      " <button class=\"btn ghost sm\" id=\"logout-btn\"> <!--ssmpd-i18n:%D8%AE%D8%B1%D9%88%D8%AC-->خروج</button></div>" +
      '</div>'+accountHtml+'<button class="menu-toggle" id="menu-toggle-btn" type="button"><b>' + displayName + '</b><span class="mt-arrow">▾</span></button>' +
      '</div>' +
      '<div class="user-dropdown" id="user-dropdown">' +
      '<div class="mm-name">' + displayName + '</div>' +
      '<div class="mm-role">' + roleLabel + '</div>' +
      '<div class="ud-items">' + ddItems + '</div>' +
      '<div class="hdr-extra"><button type="button" class="hdr-extra-row hdr-help-row" id="hdr-help-row"><svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9"></circle><path d="M9.5 9a2.5 2.5 0 0 1 5 0c0 2-2.5 2-2.5 4"></path><path d="M12 16h.01"></path></svg><span>مساعدة الداشبورد</span></button><button type="button" class="hdr-extra-row" id="hdr-kudos-row" hidden><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.5A4 4 0 0 1 19 10c0 5.5-7 10-7 10z"></path></svg><span>ابعت شكر لزميل</span></button><button type="button" class="hdr-extra-row" id="hdr-lang-row"><svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="9"></circle><path d="M3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18"></path></svg><span class="hdr-lang-label">اللغة</span><em data-language-switch dir="auto">EN</em></button></div>' +
            "<button class=\"btn ghost sm mm-logout\" id=\"logout-btn-dropdown\"> <!--ssmpd-i18n:%D8%AE%D8%B1%D9%88%D8%AC-->خروج</button>" +
      '</div>' +
      '<div class="tabs" id="tabs-bar">' + tabButtonsHtml() + '</div>' +
      '<div id="inventory-navigation" hidden></div>' +
      '<div class="mobile-menu" id="mobile-menu">' +
      '<div class="mm-name">' + displayName + '</div>' +
      '<div class="mm-role">' + roleLabel + '</div>' +
      '<div class="mm-tabs">' + tabButtonsHtml() + '</div>' +
      "<button class=\"btn ghost sm mm-logout\" id=\"logout-btn-mobile\"> <!--ssmpd-i18n:%D8%AE%D8%B1%D9%88%D8%AC-->خروج</button>" +
      '</div>' +
      '<nav class="dd-quickbar" id="dd-quickbar" hidden aria-label="اختصارات الطبيب"></nav>' +   // «زرار واضح جدا» للطبيب (owner 2026-12-21)
      '<main class="view" id="view-container"></main>' +
      "<footer style=\"text-align:center;font-size:11px;color:var(--c-muted);padding:14px 0;\"> <!--ssmpd-i18n:%C2%A9%20%D8%AC%D9%85%D9%8A%D8%B9%20%D8%A7%D9%84%D8%AD%D9%82%D9%88%D9%82%20%D9%85%D8%AD%D9%81%D9%88%D8%B8%D8%A9%20%D9%84%D8%B4%D8%B1%D9%83%D8%A9%20%D8%AF%D8%A7%D8%B1%20%D8%A7%D9%84%D9%86%D9%82%D8%A7%D9%87%D8%A9%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A9-->© جميع الحقوق محفوظة لشركة دار النقاهة الطبية</footer></div>";
    root().innerHTML = html;
    if(window.SSMPDUpdateNotice)window.SSMPDUpdateNotice.configure({tab:function(){return currentTab;},allowed:function(tab){var a=window.SSMPDAuth.currentAdmin;return !!a&&R.canSeeTab(a,tab);},refresh:refreshOpenView});
    if(window.SSMPDStaffProfile&&window.SSMPDStaffProfile.mountHeader)window.SSMPDStaffProfile.mountHeader(root().querySelector(".header-account"),admin);

    var mobileMenu = document.getElementById("mobile-menu");
    var menuToggleBtn = document.getElementById("menu-toggle-btn");
    var userDropdown = document.getElementById("user-dropdown");
    var userMenuBtn = document.getElementById("user-menu-btn");

    function doLogout() {
      if(window.SSMPDDashboardHelp)window.SSMPDDashboardHelp.dispose();
      if(window.SSMPDStaffAssistant)window.SSMPDStaffAssistant.dispose();
      if(window.SSMPDPersonalHome)window.SSMPDPersonalHome.stop();
      try { sessionStorage.removeItem(ACTIVE_TAB_KEY); } catch (e) {}
      if(window.SSMPDNavState)window.SSMPDNavState.clear();
      if (usageHeartbeatTimer) { clearInterval(usageHeartbeatTimer); usageHeartbeatTimer = null; }
      var finish = function () { window.SSMPDAuth.signOut().then(function () { location.reload(); }); };
      if (usageSessionId) { window.SSMPDDb.endLoginSession(usageSessionId).then(finish, finish); } else { finish(); }
    }
    document.getElementById("logout-btn").onclick = doLogout;
    document.getElementById("logout-btn-mobile").onclick = doLogout;
    document.getElementById("logout-btn-dropdown").onclick = doLogout;
    var helpRow = document.getElementById("hdr-help-row");
    if (helpRow) helpRow.onclick = function () { var m = document.getElementById("user-dropdown"); if (m) m.classList.remove("open"); document.body.classList.remove("nav-menu-open"); var hb = document.getElementById("dashboard-help-toggle"); if (hb) hb.click(); };
    var langRow = document.getElementById("hdr-lang-row");
    if (langRow) langRow.onclick = function (e) { if (e.target.closest("[data-language-switch]")) return; var sw = document.querySelector(".topbar [data-language-switch]"); if (sw) sw.click(); };

    menuToggleBtn.onclick = function (e) {
      e.stopPropagation();
      mobileMenu.classList.toggle("open");
    };
    userMenuBtn.onclick = function (e) {
      e.stopPropagation();
      userDropdown.classList.toggle("open");
    };
    document.addEventListener("click", function (e) {
      if (mobileMenu.classList.contains("open") && !mobileMenu.contains(e.target) && e.target !== menuToggleBtn && !menuToggleBtn.contains(e.target)) {
        mobileMenu.classList.remove("open");
      }
      if (userDropdown.classList.contains("open") && !userDropdown.contains(e.target) && e.target !== userMenuBtn && !userMenuBtn.contains(e.target)) {
        userDropdown.classList.remove("open");
      }
    });

    var patientVerificationBtn = document.getElementById("ud-patient-verification");
    if (patientVerificationBtn) {
      patientVerificationBtn.onclick = function () {
        userDropdown.classList.remove("open");
        window.SSMPDRenderPatientVerification.open();
      };
    }

    document.getElementById("ud-change-pass").onclick = function () {
      userDropdown.classList.remove("open");
      openChangePasswordModal();
    };
    // Owner 2026-11-17: tapping your name or photo in the header opens «الرئيسية الشخصية».
    (function(){var acc=root().querySelector(".header-account");if(!acc||tabs.indexOf("home")===-1)return;
      acc.setAttribute("role","button");acc.tabIndex=0;acc.classList.add("is-home-link");acc.title="الرئيسية الشخصية";acc.setAttribute("aria-label","الرئيسية الشخصية — "+(admin.name||admin.email||""));
      var go=function(e){var hit=e&&e.target&&e.target.closest&&e.target.closest("button,a,input,select,[data-staff-photo]");if(hit&&hit!==acc&&acc.contains(hit))return;switchTab("home");};
      acc.addEventListener("click",go);acc.addEventListener("keydown",function(e){if(e.key==="Enter"||e.key===" "){e.preventDefault();go(e);}});})();
    userDropdown.querySelectorAll("[data-goto]").forEach(function (btn) {
      var key=btn.getAttribute("data-goto");
      if(window.SSMPDUITitles&&!(key===mainSuiteTabs[0]&&!R.isControlledFinance(admin)))btn.innerHTML=window.SSMPDI18n.textHtml(window.SSMPDUITitles.label(key,admin));
      btn.onclick = function () {
        switchTab(btn.getAttribute("data-goto"));
        userDropdown.classList.remove("open");
      };
    });

    document.querySelectorAll(".tab-btn").forEach(function (btn) {
      btn.onclick = function () {
        switchTab(btn.getAttribute("data-tab"));
        mobileMenu.classList.remove("open");
      };
    });

    if(window.SSMPDNavigationUI)window.SSMPDNavigationUI.mount();
    setupGlobalSearch(admin, tabs);
    if(window.SSMPDDashboardHelp)window.SSMPDDashboardHelp.mount({tab:function(){return currentTab;},tabs:function(){var a=window.SSMPDAuth.currentAdmin;return a?Object.keys(TAB_LABELS).filter(function(t){return R.canSeeTab(a,t);}):[];},navigate:switchTab});
    setupNotifications(admin);
    setupKudos(admin);
    /* «مشرف النظام (اطّلاع فقط)» (owner 2026-12-18): his screen layer loads only for him (lazy — nobody else downloads it) */
    if (R.isSupervisor && R.isSupervisor(admin) && window.SSMPDLazy) window.SSMPDLazy.script('assets/js/system-supervisor.js?v=h-684872b8c36f').then(function () { if (window.SSMPDSupervisor) window.SSMPDSupervisor.mount(admin); }).catch(function () {});

    // نرجّع آخر تاب كان مفتوح (لو لسه موجود ومسموح للدور ده) بدل ما نرجع دايماً للشاشة الافتراضية
    // — كده الريفريش/رجوع للصفحة (F5) ما يرجعش المستخدم للرئيسية من غير داعي
    var savedTab = null;
    try { savedTab = sessionStorage.getItem(ACTIVE_TAB_KEY); } catch (e) {}
    var preferred=R.defaultTab(admin);if(tabs.indexOf('home')!==-1&&!(R.isDoctorDayOnly&&R.isDoctorDayOnly(admin)))preferred='home';/* a doctor alone opens «عيادتي اليوم» (owner 2026-12-21) */
    try{if(sessionStorage.getItem('ssmpd_active_tab_owner')!==admin.id)savedTab=null;}catch(e){}
    var startTab = (savedTab && tabs.indexOf(savedTab) !== -1) ? savedTab : (tabs.indexOf(preferred)!==-1?preferred:tabs[0]);
    if (/^#instinct\b/.test(String(window.location.hash || "")) && tabs.indexOf("instinct") !== -1) startTab = "instinct";
    if (window.SSMPDPatientUI && window.SSMPDPatientUI.route() && tabs.indexOf('patients') !== -1) startTab = 'patients';
    switchTab(startTab);
    setupRealtime();
  }

  // ---------- مركز إشعارات الأدمن/الإدارة (بجانب اسم المستخدم) ----------
  // بيعيد استخدام activity_log/usage_activity_log الموجودين — مفيش تسجيل
  // أحداث جديد، بس جدول notification_reads لتخزين "آخر وقت اطّلاع" لكل مستخدم
  // (نفس نمط comment_reads). ظاهر بس للمدير العام/السوبر أدمن زي ما طلب المستخدم.
  function notifEscHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }
  function notifRelTime(iso) {
    var diffMin = Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 60000));
    if (diffMin < 1) return "الآن";
    if (diffMin < 60) return "من " + diffMin + " دقيقة";
    var h = Math.round(diffMin / 60);
    if (h < 24) return "من " + h + " ساعة";
    return "من " + Math.round(h / 24) + " يوم";
  }
  function canSeeNotifications(admin) {
    return !!admin && (R.isSuperAdmin(admin) || R.hasRole(admin, "general_manager"));
  }
  function notifDefaultSince() {
    return new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
  }
  function notifMapItems(res) {
    var items = (res[0] || []).map(function (r) {
      var ci = r.content_items || {};
      return { at: r.created_at, text: ((r.admins && r.admins.name) || "مستخدم") + " — " + r.action,
        contentId: r.content_id, title: ci.title || "", format: ci.content_format || "", brand: ci.brand || "",
        fromStage: r.from_stage || "", toStage: r.to_stage || "", itemStage: ci.stage || "", action: r.action };
    }).concat((res[1] || []).map(function (r) {
      return { at: r.created_at, text: ((r.admins && r.admins.name) || "مستخدم") + " — " + r.action_type + (r.report_name ? ": " + r.report_name : ""),
        entityType: r.entity_type || "", entityId: r.entity_id || "", action: r.action_type };
    })).concat((res[2] || []).map(function (r) {
      return { at: r.created_at, text: r.message || "إشعار مهمة", entityType: "task", entityId: r.task_id || "", notifId: r.id, action: "task", read: !!r.read_at };
    }));
    items.sort(function (a, b) { return new Date(b.at) - new Date(a.at); });
    return items;
  }
  // إشعارات المهام (تعليق جديد/إسناد/قرب موعد) — بتظهر في الجرس العام من أي تاب
  function notifTaskItems(sinceIso) {
    if (!window.SSMPDDb.taskListNotifications) return Promise.resolve([]);
    return window.SSMPDDb.taskListNotifications().then(function (rows) {
      return (rows || []).filter(function (r) { return !r.read_at && (!sinceIso || new Date(r.created_at) > new Date(sinceIso)); });
    }).catch(function () { return []; });
  }
  // إشعارات بعد وقت معيّن (badge/وضع "أيام")
  function fetchNotifItems(sinceIso, limit) {
    return Promise.all([
      window.SSMPDDb.listRecentContentActivity(sinceIso, limit).catch(function () { return []; }),
      window.SSMPDDb.listUsageActivitySince(sinceIso, limit).catch(function () { return []; }),
      notifTaskItems(sinceIso)
    ]).then(notifMapItems);
  }
  // آخر عدد إشعارات من غير فلترة تاريخ (الجرس/وضع "عدد") — بتفضل موجودة حتى لو
  // اتشافت قبل كده، وبس بتاخد شكل باهت (نفس طلب المستخدم)
  function fetchNotifItemsRecent(limit) {
    return Promise.all([
      window.SSMPDDb.listContentActivityRecent(limit).catch(function () { return []; }),
      window.SSMPDDb.listUsageActivity(limit).catch(function () { return []; }),
      notifTaskItems("")
    ]).then(function (res) {
      var items = notifMapItems(res);
      return items.slice(0, limit);
    });
  }
  // أي تاب يخص الإجراء ده: الجدولة/النشر ← النشر، التصميم ← التصميم، النشر الفعلي ← الأرشيف، طلب التعديل ← إدارة المحتوى، الإنشاء ← إنتاج المحتوى
  var NOTIF_FORMATS = { video: "فيديو", image_post: "بوست صورة", carousel: "كاروسيل", link_post: "بوست رابط" };
  var NOTIF_BRANDS = { sono: "سونو", dr_dina: "د. دينا" };
  function notifTargetTab(it) {
    var a = String(it.action || ""), want;
    if (/جدول|ميعاد|مجدول/.test(a)) want = "publish";
    else if (/^نشر/.test(a)) want = "archive";
    else if (/تصميم|كاروسيل|جهة التنفيذ|نسخة/.test(a)) want = "design";
    else if (/طلب تعديل/.test(a)) want = "review";
    else if (/إنشاء/.test(a)) want = "production";
    else if (it.toStage === "in_design") want = "design";
    else if (it.toStage === "ready_to_publish" || it.toStage === "scheduled") want = "publish";
    else if (it.toStage === "published") want = "archive";
    else want = "review";
    var chain = [want, "review", "production"];
    for (var i = 0; i < chain.length; i++) if (document.querySelector('#tabs-bar [data-tab="' + chain[i] + '"]')) return chain[i];
    return "";
  }
  function notifItemHtml(it, seenBefore) {
    var unread = new Date(it.at) > new Date(seenBefore);
    var W = window.SSMPDWorkflow;
    var target = it.contentId ? notifTargetTab(it) : "";
    var detail = "";
    if (it.contentId) {
      var meta = [NOTIF_FORMATS[it.format], NOTIF_BRANDS[it.brand]].filter(Boolean).join(" · ");
      detail += '<div style="margin-top:3px;color:var(--c-dark);">📄 ' + (it.title ? "«" + notifEscHtml(it.title) + "»" : "مادة محذوفة") + (meta ? ' <span style="color:var(--c-muted);">· ' + notifEscHtml(meta) + "</span>" : "") + "</div>";
      if (it.fromStage || it.toStage) {
        var from = it.fromStage ? W.stageLabel(it.fromStage) : "", to = it.toStage ? W.stageLabel(it.toStage) : "";
        detail += '<div style="color:var(--c-muted);margin-top:2px;">المرحلة: ' + notifEscHtml(from && to ? from + " ← " + to : (to || from)) + "</div>";
      }
      if (target && it.title) detail += '<div style="color:var(--c-primary);font-size:11px;margin-top:2px;">📍 يفتح في: ' + notifEscHtml(TAB_LABELS[target]) + "</div>";
    }
    var entity = !it.contentId && it.entityType && it.entityId ? it.entityType : "";
    if (entity === "content") { target = notifTargetTab(it); }
    if (it.entityType === "task" && it.entityId) entity = "task";
    var clickable = (target && it.title) || (entity === "content" && target) || entity === "lead" || entity === "patient" || entity === "task";
    var openAttrs = "";
    if (clickable) {
      if (entity === "lead" || entity === "patient" || entity === "task") openAttrs = ' data-notif-entity="' + entity + '" data-notif-eid="' + notifEscHtml(it.entityId) + '"' + (it.notifId ? ' data-notif-nid="' + notifEscHtml(it.notifId) + '"' : "") + ' role="button" tabindex="0"';
      else openAttrs = ' data-notif-cid="' + notifEscHtml(it.contentId || it.entityId) + '" data-notif-tab="' + target + '" role="button" tabindex="0"';
      if (entity) detail += '<div style="color:var(--c-primary);font-size:11px;margin-top:2px;">📍 يفتح: ' + (entity === "lead" ? "بطاقة الليد" : entity === "patient" ? "ملف المريض" : entity === "task" ? "المهمة" : notifEscHtml(TAB_LABELS[target])) + "</div>";
    }
    return '<div' + openAttrs +
      ' style="padding:8px 10px;border-bottom:1px solid var(--c-border);font-size:12px;' + (unread ? "" : "opacity:.5;") + (clickable ? "cursor:pointer;" : "") + '">' + notifEscHtml(it.text) + detail +
      '<div style="color:var(--c-muted);font-size:10px;margin-top:2px;">' + notifRelTime(it.at) + "</div></div>";
  }
  // بيفتح الشاشة المناسبة وبعدها المادة نفسها. لو المادة مش ظاهرة في قايمة التاب ده (اتنقلت مرحلة مثلاً) بنفتحها من إدارة المحتوى.
  function openNotifTarget(contentId, tab) {
    if (tab === "review" || !tab) { window.SSMPDGotoContent(contentId); return; }
    var selector = ["data-open", "data-open-pub", "data-published-open"].map(function (attr) { return '#view-container [' + attr + '="' + contentId + '"]'; }).join(",");
    switchTab(tab);
    var tries = 0, timer = setInterval(function () {
      var el = document.querySelector(selector);
      if (el) { clearInterval(timer); el.click(); return; }
      if (++tries > 20) { clearInterval(timer); window.SSMPDGotoContent(contentId); }
    }, 200);
  }
  function openTaskFromNotif(taskId, notifId) {
    if (notifId && window.SSMPDDb.taskMarkNotificationRead) window.SSMPDDb.taskMarkNotificationRead(notifId).catch(function () {}).then(refreshNotifBadge);
    switchTab("tasks");
    var tries = 0, timer = setInterval(function () {
      var R = window.SSMPDRenderTasks;
      if (R && R.focus && R.focus(taskId)) { clearInterval(timer); return; }
      if (++tries > 30) clearInterval(timer);
    }, 250);
  }
  function wireNotifItems(root, onClose) {
    root.querySelectorAll("[data-notif-cid],[data-notif-entity]").forEach(function (el) {
      function go() {
        if (onClose) onClose();
        var ent = el.getAttribute("data-notif-entity"), eid = el.getAttribute("data-notif-eid");
        if (ent === "task") { openTaskFromNotif(eid, el.getAttribute("data-notif-nid")); return; }
        if (ent === "lead" && window.SSMPDRenderLeads && window.SSMPDRenderLeads.openLeadById) { window.SSMPDRenderLeads.openLeadById(eid); return; }
        if (ent === "patient" && window.SSMPDRenderPatients && window.SSMPDRenderPatients.openPatientById) { window.SSMPDRenderPatients.openPatientById(eid); return; }
        openNotifTarget(el.getAttribute("data-notif-cid"), el.getAttribute("data-notif-tab"));
      }
      el.onclick = go;
      el.onkeydown = function (e) { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); go(); } };
    });
  }
  function refreshNotifBadge(payload) {
    if(window.SSMPDPersonalHome){window.SSMPDPersonalHome.refreshNotifications(payload&&payload.eventType?payload:undefined);return;}
    var admin = window.SSMPDAuth.currentAdmin;
    var badge = document.getElementById("notif-badge");
    var bellBtn = document.getElementById("notif-bell-btn");
    if (!bellBtn || !canSeeNotifications(admin)) return;
    bellBtn.hidden = false;
    window.SSMPDDb.getNotificationLastSeen(admin.id).then(function (row) {
      var since = (row && row.last_seen_at) || notifDefaultSince();
      return fetchNotifItems(since, 21);
    }).then(function (items) {
      if (!badge) return;
      if (items.length) { badge.hidden = false; badge.textContent = items.length > 20 ? "20+" : String(items.length); }
      else { badge.hidden = true; }
    }).catch(function () {});
  }
  // الإشعارات بتفضل ظاهرة في القايمة دايماً (مش بتختفي لما تتفتح) — بس اللي
  // اتشاف قبل كده بيبقى شكله باهت (opacity) عن اللي لسه جديد، زي ما طلب المستخدم
  function openNotifPanel() {
    var admin = window.SSMPDAuth.currentAdmin;
    var panel = document.getElementById("notif-panel");
    if (!panel || !admin) return;
    panel.innerHTML = "<div style=\"padding:12px;font-size:12px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
    window.SSMPDDb.getNotificationLastSeen(admin.id).then(function (row) {
      var seenBefore = (row && row.last_seen_at) || notifDefaultSince();
      return fetchNotifItemsRecent(20).then(function (items) { return { items: items, seenBefore: seenBefore }; });
    }).then(function (res) {
      var items = res.items;
      var body = !items.length
        ? "<div style=\"padding:14px;font-size:12px;color:var(--c-muted);text-align:center;\"> <!--ssmpd-i18n:%D9%85%D9%81%D9%8A%D8%B4%20%D8%A5%D8%B4%D8%B9%D8%A7%D8%B1%D8%A7%D8%AA-->مفيش إشعارات</div>"
        : items.map(function (it) { return notifItemHtml(it, res.seenBefore); }).join("");
      panel.innerHTML = "<div style=\"padding:6px 10px;font-weight:bold;font-size:12px;border-bottom:1px solid var(--c-border);\"> <!--ssmpd-i18n:%D8%A2%D8%AE%D8%B1%20%D8%A7%D9%84%D8%A3%D9%86%D8%B4%D8%B7%D8%A9-->آخر الأنشطة</div>" + body +
        "<button type=\"button\" id=\"notif-see-all-btn\" style=\"display:block;width:100%;text-align:center;padding:9px;border:none;background:none;color:var(--c-primary,#0F369D);font-size:12px;cursor:pointer;\"> <!--ssmpd-i18n:%D9%83%D9%84%20%D8%A7%D9%84%D8%A5%D8%B4%D8%B9%D8%A7%D8%B1%D8%A7%D8%AA-->كل الإشعارات</button>";
      wireNotifItems(panel, function () { panel.hidden = true; });
      var seeAllBtn = document.getElementById("notif-see-all-btn");
      if (seeAllBtn) seeAllBtn.onclick = function () { panel.hidden = true; openNotifFullPage(); };
      return window.SSMPDDb.markNotificationsSeen(admin.id);
    }).catch(function () {
      panel.innerHTML = "<div style=\"padding:10px;font-size:12px;color:#D0402A;\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%B0%D9%91%D8%B1%20%D8%AA%D8%AD%D9%85%D9%8A%D9%84%20%D8%A7%D9%84%D8%A5%D8%B4%D8%B9%D8%A7%D8%B1%D8%A7%D8%AA-->تعذّر تحميل الإشعارات</div>";
    });
  }

  // صفحة "كل الإشعارات" — قايمة أطول + التحكم في دورية العرض (عدد أو أيام) بيحددها المستخدم بنفسه
  function openNotifFullPage() {
    var admin = window.SSMPDAuth.currentAdmin;
    if (!admin) return;
    var old = document.getElementById("notif-fullpage-backdrop");
    if (old) old.remove();
    var backdrop = document.createElement("div");
    backdrop.id = "notif-fullpage-backdrop";
    backdrop.style.cssText = "position:fixed;inset:0;background:rgba(0,0,0,.4);z-index:200;display:flex;align-items:center;justify-content:center;";
    backdrop.innerHTML = '<div style="background:var(--c-card);border-radius:12px;width:420px;max-width:92vw;max-height:82vh;display:flex;flex-direction:column;overflow:hidden;">' +
      "<div style=\"padding:10px 14px;border-bottom:1px solid var(--c-border);display:flex;justify-content:space-between;align-items:center;\"><b style=\"font-size:13px;\"> <!--ssmpd-i18n:%D9%83%D9%84%20%D8%A7%D9%84%D8%A5%D8%B4%D8%B9%D8%A7%D8%B1%D8%A7%D8%AA-->كل الإشعارات</b><button type=\"button\" id=\"notif-fp-close\" style=\"border:none;background:none;font-size:18px;cursor:pointer;\">×</button></div>" +
      '<div id="notif-fp-settings" style="padding:10px 14px;border-bottom:1px solid var(--c-border);font-size:12px;"></div>' +
      '<div id="notif-fp-list" style="overflow:auto;flex:1;"></div>' +
      '</div>';
    document.body.appendChild(backdrop);
    backdrop.addEventListener("click", function (e) { if (e.target === backdrop) backdrop.remove(); });
    document.getElementById("notif-fp-close").onclick = function () { backdrop.remove(); };

    function loadList(settings) {
      var listEl = document.getElementById("notif-fp-list");
      if (!listEl) return;
      listEl.innerHTML = "<div style=\"padding:14px;font-size:12px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
      var seenBefore = settings.last_seen_at || notifDefaultSince();
      var p = settings.clear_mode === "days"
        ? fetchNotifItems(new Date(Date.now() - settings.clear_value * 86400000).toISOString(), 300)
        : fetchNotifItemsRecent(settings.clear_value);
      p.then(function (items) {
        listEl.innerHTML = items.length
          ? items.map(function (it) { return notifItemHtml(it, seenBefore); }).join("")
          : "<div style=\"padding:14px;font-size:12px;color:var(--c-muted);text-align:center;\"> <!--ssmpd-i18n:%D9%85%D9%81%D9%8A%D8%B4%20%D8%A5%D8%B4%D8%B9%D8%A7%D8%B1%D8%A7%D8%AA-->مفيش إشعارات</div>";
        wireNotifItems(listEl, function () { backdrop.remove(); });
        window.SSMPDDb.markNotificationsSeen(admin.id).catch(function () {});
      }).catch(function () {
        listEl.innerHTML = "<div style=\"padding:10px;font-size:12px;color:#D0402A;\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%B0%D9%91%D8%B1%20%D8%A7%D9%84%D8%AA%D8%AD%D9%85%D9%8A%D9%84-->تعذّر التحميل</div>";
      });
    }

    function renderSettings(settings) {
      var box = document.getElementById("notif-fp-settings");
      if (!box) return;
      box.innerHTML = 'اعرض آخر: ' +
        '<label style="margin-inline-start:6px;"><input type="radio" name="notif-clear-mode" value="count"' + (settings.clear_mode !== "days" ? " checked" : "") + "> <!--ssmpd-i18n:%D8%B9%D8%AF%D8%AF--> عدد</label>" +
        '<label style="margin-inline-start:10px;"><input type="radio" name="notif-clear-mode" value="days"' + (settings.clear_mode === "days" ? " checked" : "") + "> <!--ssmpd-i18n:%D9%8A%D9%88%D9%85--> يوم</label>" +
        '<input type="number" min="1" id="notif-clear-value" value="' + (settings.clear_value || 50) + '" style="width:70px;margin-inline-start:10px;padding:3px 6px;border:1px solid var(--c-border);border-radius:6px;">' +
        "<button type=\"button\" id=\"notif-clear-save\" class=\"btn ghost sm\" style=\"margin-inline-start:8px;\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button>";
      document.getElementById("notif-clear-save").onclick = function () {
        var mode = box.querySelector('input[name="notif-clear-mode"]:checked').value;
        var val = parseInt(document.getElementById("notif-clear-value").value, 10) || 50;
        window.SSMPDDb.updateNotificationSettings(admin.id, { clear_mode: mode, clear_value: val }).then(function () {
          settings.clear_mode = mode; settings.clear_value = val;
          loadList(settings);
        }).catch(function () {});
      };
    }

    window.SSMPDDb.getNotificationSettings(admin.id).then(function (row) {
      var settings = row || { last_seen_at: null, clear_mode: "count", clear_value: 50 };
      renderSettings(settings);
      loadList(settings);
    }).catch(function () {
      renderSettings({ clear_mode: "count", clear_value: 50 });
      loadList({ clear_mode: "count", clear_value: 50, last_seen_at: null });
    });
  }
  function setupNotifications(admin) {
    if(window.SSMPDPersonalHome){window.SSMPDPersonalHome.mountNotifications(admin,{open:openHomeTarget,legacyActivity:canSeeNotifications(admin)?openNotifPanel:null});return;}
    var bellBtn = document.getElementById("notif-bell-btn");
    var panel = document.getElementById("notif-panel");
    if (!bellBtn || !panel || !canSeeNotifications(admin)) return;
    bellBtn.hidden = false;
    refreshNotifBadge();
    bellBtn.onclick = function (e) {
      e.stopPropagation();
      var opening = panel.hidden;
      panel.hidden = !opening;
      if (opening) openNotifPanel();
    };
    document.addEventListener("click", function (e) {
      if (!panel.hidden && !panel.contains(e.target) && e.target !== bellBtn && !bellBtn.contains(e.target)) panel.hidden = true;
    });
  }

  // بحث موحّد: وجهات محلية حسب الصلاحيات، ثم البحث القائم في المحتوى/الليدز/
  // أرشيف المرضى — كل واحد بس لو الدور عنده وصول للتاب المقابل (تكلفة صفر
  // على أي حد مش هيستخدمه). Ctrl+K/⌘K يفوكّس الحقل، Enter يبحث، Escape يقفل.
  function setupGlobalSearch(admin, tabs) {
    if(setupGlobalSearch.dispose)setupGlobalSearch.dispose();
    var input=document.getElementById('global-search-input'),toggle=document.getElementById('global-search-toggle'),panel=document.getElementById('global-search-panel'),resultsBox=document.getElementById('global-search-results'),revision=0,timer;
    if(!input||!toggle||!panel||!resultsBox)return;
    var navigationOnly=R.isControlledFinance(admin);
    var canPatients = !navigationOnly && !R.isPsychologySpecialist(admin) && tabs.indexOf("patients") !== -1;
    // the reception works with patients inside «خدمات العيادات» and has no archive tab: the box says «ابحث عن مريض» to them, so it searches with
    // the reception's own search (clinic_reception_directory: name, phone, file number; the server checks the right to book)
    var SW = (window.SSMPD_CONFIG || {}).switches || {}, deskPatients = !!SW.receptionPatientSearch && !navigationOnly && !canPatients && !R.isPsychologySpecialist(admin) && tabs.indexOf("reception_services") !== -1 && !!window.SSMPDDb.receptionDirectory, deskSpace = null;
    document.documentElement.setAttribute('data-gs-patients', canPatients || deskPatients ? '1' : '0');  // header-layout.js words the box by it
    function deskSearch(term) {
      var P = window.SSMPDReceptionPatientSearch;
      deskSpace = deskSpace || window.SSMPDDb.receptionWorkspaces().then(function (l) { return (l || []).find(function (x) { return x.mode === 'live'; }) || null; });
      return deskSpace.then(function (s) { return s ? window.SSMPDDb.receptionDirectory(s.id, P && P.normalize ? P.normalize(term) : term) : []; }).catch(function () { deskSpace = null; return []; });
    }
    function openDeskPatient(code) {
      if (!window.SSMPDReception || !window.SSMPDReception.openSection) { switchTab('reception_services'); return; }
      Promise.resolve(window.SSMPDReception.openSection('patients')).then(function () {
        var n = 0; (function fill() { var i = document.querySelector('#view-container [data-archive-search]'); if (i) { i.value = code; i.dispatchEvent(new Event('input', { bubbles: true })); i.scrollIntoView({ block: 'center' }); return; } if (++n < 100) setTimeout(fill, 100); })();
      }).catch(function () { switchTab('reception_services'); });
    }
    function closePanel(focus){clearTimeout(timer);revision++;panel.hidden=true;toggle.setAttribute('aria-expanded','false');hideResults();if(focus)toggle.focus();}
    function openPanel(){var tbar=document.querySelector('.topbar');if(tbar)panel.style.setProperty('--gs-top',Math.round(tbar.getBoundingClientRect().bottom+8)+'px');/* mobile header B: the panel opens under the real (two-row) bar */panel.hidden=false;toggle.setAttribute('aria-expanded','true');input.focus();input.select();if(input.value.trim().length>=2)runSearch(input.value);}
    toggle.onclick=function(){if(panel.hidden)openPanel();else closePanel(true);};
    var gsClose=document.getElementById('global-search-close');if(gsClose)gsClose.onclick=function(){closePanel(true);};

    function escapeHtml(s) {
      return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
    }
    function hideResults() { resultsBox.hidden = true; resultsBox.innerHTML = ""; }
    function itemBtn(type, id, label) {
      return '<button type="button" class="gsearch-item" data-type="' + type + '" data-id="' + (id || "") + '" ' +
        'style="display:block;width:100%;text-align:right;padding:7px 10px;border:none;background:none;font-size:12px;cursor:pointer;">' +
        escapeHtml(label) + '</button>';
    }

    function runSearch(term) {
      term = term.trim();
      var request=++revision;
      if (term.length < 2) { hideResults(); return; }
      var canContent = !navigationOnly && (tabs.indexOf("review") !== -1 || tabs.indexOf("production") !== -1);
      var canLeads = !navigationOnly && tabs.indexOf("leads") !== -1;

      var destinations=window.SSMPDSearchDestinations?window.SSMPDSearchDestinations.find(term,admin,tabs):[];
      var navigationHtml=destinations.length?'<div class="gsearch-group">'+window.SSMPDI18n.textHtml('الأقسام والخدمات')+'</div>'+destinations.map(function(r){return itemBtn('destination',r.id,r.label).replace('</button>','<small class="gsearch-path">'+escapeHtml(r.path)+'</small></button>');}).join(''):'';
      function bindResults(){resultsBox.querySelectorAll('.gsearch-item').forEach(function(btn){btn.onclick=function(){var type=btn.getAttribute('data-type'),id=btn.getAttribute('data-id');closePanel(true);input.value='';if(type==='destination'){window.SSMPDSearchDestinations.open(id,admin,tabs,switchTab);}else if(type==='content'){window.SSMPDPendingOpenContentId=id;switchTab(tabs.indexOf('review')!==-1?'review':'production');}else if(type==='leads'){window.SSMPDRenderLeads.openSearch(term);switchTab('leads');}else if(type==='patients'){window.SSMPDRenderPatients.openSearch(term);switchTab('patients');}else if(type==='desk'){openDeskPatient(id||term);}};});}
      resultsBox.innerHTML=navigationHtml+'<p class="gsearch-status">'+window.SSMPDI18n.textHtml('جاري البحث…')+'</p>';resultsBox.hidden=false;bindResults();
      Promise.all([
        canContent ? window.SSMPDDb.searchContentItems(term) : Promise.resolve([]),
        canLeads ? window.SSMPDDb.listLeads({ search: term, page_size: 6 }) : Promise.resolve(null),
        canPatients ? window.SSMPDDb.listPatientsArchive({ search: term, page_size: 6 }) : Promise.resolve(null),
        deskPatients ? deskSearch(term) : Promise.resolve([])
      ]).then(function (res) {
        if(request!==revision||!input.isConnected||panel.hidden)return;
        var contentItems = res[0] || [];
        var leadsItems = (res[1] && res[1].leads) || [];
        var patientsItems = (res[2] && res[2].patients) || [];

        var html = navigationHtml;
        if (contentItems.length) {
          html += '<div style="padding:6px 10px;font-size:11px;color:var(--c-muted);">المحتوى</div>';
          contentItems.forEach(function (i) { html += itemBtn("content", i.id, i.title); });
        }
        if (leadsItems.length) {
          html += '<div style="padding:6px 10px;font-size:11px;color:var(--c-muted);">الليدز</div>';
          leadsItems.forEach(function (l) { html += itemBtn("leads", "", l.customer_name || l.phone_raw || "—"); });
        }
        if (patientsItems.length) {
          html += "<div style=\"padding:6px 10px;font-size:11px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D8%A3%D8%B1%D8%B4%D9%8A%D9%81%20%D8%A7%D9%84%D9%85%D8%B1%D8%B6%D9%89-->أرشيف المرضى</div>";
          patientsItems.forEach(function (p) { html += itemBtn("patients", "", p.full_name || p.phone || "—"); });
        }
        var deskItems = (res[3] || []).slice(0, 6);
        if (deskItems.length) {
          html += "<div style=\"padding:6px 10px;font-size:11px;color:var(--c-muted);\">ملفات المرضى</div>";
          deskItems.forEach(function (p) { html += itemBtn("desk", /^[\w-]+$/.test(p.patient_code || "") ? p.patient_code : "", [p.full_name || "—", p.patient_code, p.phone ? "تليفون آخره " + String(p.phone).slice(-4) : ""].filter(Boolean).join(" — ")); });
        }
        if (!html) html = '<div style="padding:10px;font-size:12px;color:var(--c-muted);">مفيش نتائج</div>';
        resultsBox.innerHTML = html;
        resultsBox.hidden = false;

        bindResults();
      }).catch(function () {if(request!==revision||!input.isConnected||panel.hidden)return;resultsBox.innerHTML=navigationHtml+'<p class="gsearch-status">'+window.SSMPDI18n.textHtml('تعذر البحث. حاول مرة أخرى.')+'</p>';resultsBox.hidden=false;bindResults();});
    }

    // تنقّل بالكيبورد (↑/↓) بين نتائج البحث + Enter لاختيار النتيجة المظلّلة
    function moveActive(dir) {
      var items = resultsBox.querySelectorAll(".gsearch-item");
      if (!items.length) return;
      var cur = -1;
      items.forEach(function (b, i) { if (b.classList.contains("active")) cur = i; });
      items.forEach(function (b) { b.classList.remove("active"); b.style.background = "none"; });
      var next = cur + dir;
      if (next < 0) next = items.length - 1;
      if (next >= items.length) next = 0;
      items[next].classList.add("active");
      items[next].style.background = "var(--c-bg, rgba(0,0,0,.05))";
      items[next].scrollIntoView({ block: "nearest" });
    }
    input.addEventListener("keydown", function (e) {
      if (e.key === "Enter") {
        var active = resultsBox.querySelector(".gsearch-item.active");
        if (active && !resultsBox.hidden) { e.preventDefault(); active.click(); return; }
        e.preventDefault(); clearTimeout(timer);runSearch(input.value);
      } else if (e.key === "Escape") {e.preventDefault();closePanel(true);}
      else if (e.key === "ArrowDown") { if (!resultsBox.hidden) { e.preventDefault(); moveActive(1); } }
      else if (e.key === "ArrowUp") { if (!resultsBox.hidden) { e.preventDefault(); moveActive(-1); } }
    });
    input.addEventListener('input',function(){clearTimeout(timer);revision++;hideResults();if(input.value.trim().length>=2)timer=setTimeout(function(){runSearch(input.value);},300);});
    function outside(e){if(!toggle.isConnected)return;if(!panel.contains(e.target)&&!toggle.contains(e.target))closePanel(false);}
    function shortcut(e){if(!toggle.isConnected)return;var mod=e.ctrlKey||e.metaKey;if(mod&&e.key.toLowerCase()==='k'){e.preventDefault();openPanel();}else if(e.key==='Escape'&&!panel.hidden)closePanel(true);}
    document.addEventListener('click',outside);document.addEventListener('keydown',shortcut);
    setupGlobalSearch.dispose=function(){clearTimeout(timer);revision++;document.removeEventListener('click',outside);document.removeEventListener('keydown',shortcut);};
  }

  // مودال "نسيت كلمة السر؟" — بدون أي اعتماد على إيميل Supabase (القرار:
  // التحكم بالكامل عن طريق السوبر أدمن، مش عن طريق خدمة إيميل خارجية).
  // بيوضح للموظف إنه يتواصل مع السوبر أدمن، اللي عنده زرار "تغيير كلمة
  // السر" مباشر لأي مستخدم من لوحة "المستخدمون والصلاحيات" (`?v=35`).
  function openForgotPasswordModal() {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal" style="max-width:420px;">' +
      "<div class=\"modal-head\"><h3> <!--ssmpd-i18n:%D9%86%D8%B3%D9%8A%D8%AA%20%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1%D8%9F-->نسيت كلمة السر؟</h3><button class=\"modal-close\">×</button></div>" +
      '<p style="font-size:13px;color:var(--c-text);line-height:1.7;">كلمة السر بتتغيّر بس عن طريق السوبر أدمن — تواصل معاه وهيغيّرها لك مباشرة من لوحة التحكم.</p>' +
      '<button class="btn block" id="fp-ok">تمام</button>' +
      '</div>';
    document.body.appendChild(backdrop);

    function close() { backdrop.remove(); }
    backdrop.querySelector(".modal-close").onclick = close;
    backdrop.querySelector("#fp-ok").onclick = close;
    backdrop.addEventListener("click", function (e) { if (e.target === backdrop) close(); });
  }

  function openChangePasswordModal() {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal" style="max-width:420px;">' +
      "<div class=\"modal-head\"><h3> <!--ssmpd-i18n:%D8%AA%D8%BA%D9%8A%D9%8A%D8%B1%20%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1-->تغيير كلمة السر</h3><button class=\"modal-close\">×</button></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1%20%D8%A7%D9%84%D8%AC%D8%AF%D9%8A%D8%AF%D8%A9-->كلمة السر الجديدة</label><input id=\"cp-pass1\" type=\"password\" autocomplete=\"new-password\" autocapitalize=\"off\" autocorrect=\"off\" spellcheck=\"false\"></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%AA%D8%A3%D9%83%D9%8A%D8%AF%20%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1-->تأكيد كلمة السر</label><input id=\"cp-pass2\" type=\"password\" autocomplete=\"new-password\" autocapitalize=\"off\" autocorrect=\"off\" spellcheck=\"false\"></div>" +
      "<button class=\"btn block\" id=\"cp-save\" style=\"margin-top:10px;\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button>" +
      '</div>';
    document.body.appendChild(backdrop);

    function close() { backdrop.remove(); }
    backdrop.querySelector(".modal-close").onclick = close;
    backdrop.addEventListener("click", function (e) { if (e.target === backdrop) close(); });

    backdrop.querySelector("#cp-save").onclick = function () {
      var p1 = document.getElementById("cp-pass1").value.trim();
      var p2 = document.getElementById("cp-pass2").value.trim();
      if (!p1 || p1.length < 6) { window.SSMPDToast.show("كلمة السر لازم تكون ٦ حروف/أرقام على الأقل", "error"); return; }
      if (p1 !== p2) { window.SSMPDToast.show("كلمة السر وتأكيدها مش متطابقين", "error"); return; }
      window.SSMPDAuth.changePassword(p1).then(function () {
        window.SSMPDToast.show("اتغيّرت كلمة السر بنجاح");
        close();
        if (recoveryMode) { recoveryMode = false; bootAfterAuth(); }
      }).catch(function (err) {
        var m = String(err && err.message ? err.message : err);
        if (/session missing|session_not_found|not authenticated|JWT/i.test(m)) {
          // Expired/used reset link: no recovery session exists. Say so in Arabic and offer a new link.
          window.SSMPDToast.show("رابط تغيير كلمة السر انتهى أو اتستخدم قبل كده. اطلب رابط جديد من «نسيت كلمة السر؟» وافتحه خلال ساعة.", "error");
          close();
          if (typeof showAuthScreen === "function") showAuthScreen("login");
          return;
        }
        window.SSMPDToast.show("خطأ: " + m, "error");
      });
    };
  }

  function switchTab(tab) {
    var activeAdmin=window.SSMPDAuth.currentAdmin,titleTab=tab;
    if(tab==="inventory" && !(activeAdmin.inventory_assigned===false && activeAdmin.inventory_supply_access)){window.SSMPDRenderAccounting.openInventory();tab="accounting";}
    if(!tab || !R.canSeeTab(activeAdmin,tab)){var slot=document.getElementById('view-container');if(slot)slot.innerHTML='<div class="section"><h3>لم تُحدد صلاحيات أقسام لهذا الحساب</h3><p>السوبر أدمن يحدد الأقسام المتاحة من لوحة التحكم.</p></div>';return;}

    if (tab !== 'patients' && window.SSMPDPatientUI) window.SSMPDPatientUI.clearRoute();
    removeRefreshNotice();
    var otherTab = currentTab !== tab;
    currentTab = tab;
    if(window.SSMPDNavigationUI)window.SSMPDNavigationUI.setCurrent(titleTab);
    if(window.SSMPDBackNav)window.SSMPDBackNav.record(titleTab);
    try { sessionStorage.setItem(ACTIVE_TAB_KEY, tab);sessionStorage.setItem('ssmpd_active_tab_owner',activeAdmin.id); } catch (e) {}
    document.querySelectorAll(".tab-btn").forEach(function (b) {
      b.classList.toggle("active", b.getAttribute("data-tab") === tab);
    });

    // اسم الشعار بيتغيّر حسب السكشن المفتوح دلوقتي: اسم المركز + اسم السكشن
    var brandName = document.getElementById("brand-section-name");
    if(window.SSMPDI18n&&window.SSMPDI18n.setPageTitle)window.SSMPDI18n.setPageTitle(window.SSMPDUITitles?window.SSMPDUITitles.label(titleTab,activeAdmin):TAB_LABELS[titleTab]);
    if (brandName) {
      brandName.innerHTML = window.SSMPDUITitles?window.SSMPDUITitles.brand(titleTab,activeAdmin): window.SSMPDI18n.textHtml("مركز عيادات سونو التخصصية") + (TAB_LABELS[tab] ? '<span class="brand-sep">|</span><span class="brand-section">' + window.SSMPDI18n.textHtml(tab==='inventory'&&window.SSMPDAuth.currentAdmin.inventory_assigned===false&&window.SSMPDAuth.currentAdmin.inventory_supply_access?'طلب مستلزمات':TAB_LABELS[tab]) + "</span>" : "");
    }

    // فصل بصري: تابات السويت الرئيسي (SSMPD) بتتخفي تماماً لما نكون جوه موديول
    // منفصل (أرشيف المرضى / الليدز / لوحة التحكم) عشان ميظهرش هيدر حاجتين مع بعض
    var isSeparateModule = ["human_resources", "training_evaluation", "system_guides", "price_lists", "home", "doctor_day", "doctor_account", "reception_services", "inpatient_services", "hospital_support", "lab_radiology", "booking_cash", "patients", "leads", "contracting_entities", "clinic_info", "org_legal", "reports", "admin", "accounting", "tasks", "inventory", "staff_kpi", "my_kpi", "indicator_reports", "instinct", "questions_decisions"].indexOf(tab) !== -1;
    var tabsBar = document.getElementById("tabs-bar");
    if (tabsBar) tabsBar.style.display = isSeparateModule ? "none" : "";
    var mmTabs = document.querySelector("#mobile-menu .mm-tabs");
    if (mmTabs) mmTabs.style.display = isSeparateModule ? "none" : "";

    var inventoryNavigation = document.getElementById("inventory-navigation");
    if (inventoryNavigation) { inventoryNavigation.innerHTML = ""; inventoryNavigation.hidden = true; }

    drawDoctorBar(tab, activeAdmin);
    var renderer = RENDERERS[tab];
    var previousView=document.getElementById('view-container');
    if(renderer && previousView){var freshView=previousView.cloneNode(false);previousView.replaceWith(freshView);renderer.render(freshView);}
    // a new screen opens from its top; the old place comes back only with the back arrow (back-nav.js)
    if (otherTab && window.scrollY > 0) window.scrollTo(0, 0);
  }

  // «عيادتي اليوم» as a big, obvious button at the top of EVERY screen a doctor opens (owner 2026-12-21: «زرار واضح جدا في شاشات الطبيب»)
  function drawDoctorBar(tab, admin) {
    var bar = document.getElementById('dd-quickbar');
    if (!bar) return;
    var show = !!admin && R.hasRole(admin, 'sono_doctor') && R.canSeeTab(admin, 'doctor_day');
    bar.hidden = !show;
    if (!show) { bar.innerHTML = ''; return; }
    // + «💼 حسابي» beside it (owner 2026-12-21: «وحسابي كمان علشان يعرف حسابه»)
    var items = [['doctor_day', '🩺', 'عيادتي اليوم']];
    if (R.canSeeTab(admin, 'doctor_account')) items.push(['doctor_account', '💼', 'حسابي']);
    bar.innerHTML = items.map(function (it) {
      var on = tab === it[0];
      return '<button type="button" class="dd-qb' + (on ? ' on' : '') + '" data-dd-quick="' + it[0] + '"' + (on ? ' aria-current="page"' : '') + '>' +
        '<span class="dd-qb-ic" aria-hidden="true">' + it[1] + '</span><span class="dd-qb-t">' + it[2] + '</span>' + (on ? '' : '<span class="dd-qb-go" aria-hidden="true">←</span>') + '</button>';
    }).join('');
    Array.prototype.forEach.call(bar.querySelectorAll('[data-dd-quick]'), function (b) {
      var t = b.getAttribute('data-dd-quick');
      b.onclick = function () { if (tab !== t) switchTab(t); };
    });
  }

  window.addEventListener('popstate', function () {
    if (!window.SSMPDPatientUI || !window.SSMPDAuth.currentAdmin) return;
    var route = window.SSMPDPatientUI.route(), page = document.querySelector('.pp-page');
    if (!route) { if (page) window.SSMPDPatientUI.closePage(page, false); return; }
    if (!R.canSeeTab(window.SSMPDAuth.currentAdmin, 'patients')) return;
    if (page) window.SSMPDPatientUI.closePage(page, false);
    switchTab('patients');
  });

  function openHomeTarget(type,id){
    var admin=window.SSMPDAuth.currentAdmin;
    if(type==='tab'){if(R.canSeeTab(admin,id))switchTab(id);return;}
    if(type==='task'){if(R.canSeeTab(admin,'tasks'))openTaskFromNotif(id,null);return;}
    if(type==='kpi'){if(R.canSeeTab(admin,'staff_kpi'))switchTab('staff_kpi');return;}
    if(type==='meeting'){if(window.SSMPDMeetings&&window.SSMPDMeetings.openInvite)window.SSMPDMeetings.openInvite(id);return;}  // «الاجتماعات» الدعوة والتذكير (owner 2026-12-15)
    if(type==='rq_decision'){if(window.SSMPDRequestDecisions)window.SSMPDRequestDecisions.open(id);return;}  // «طلبك اتقبل / اترفض» (owner 2026-12-05)
    if(type==='sys_alert'){if(window.SSMPDSystemAlerts)window.SSMPDSystemAlerts.open(id);return;}  // «تنبيه النظام» — الربط مع ماسا (owner 2026-12-09)
    if(type==='purchase_cycle'){if(window.SSMPDApprovalsBanner&&window.SSMPDApprovalsBanner.purchase)window.SSMPDApprovalsBanner.purchase(id);return;}  // «دورة الشراء» (draft 2026-12-31)
    if(type==='claude_ask'){if(window.SSMPDModRequest&&window.SSMPDModRequest.ask)window.SSMPDModRequest.ask('mine');return;}  // «كلود بيسألك» — تذكير (owner 2026-12-24)
    if(type==='modreq_msg'){if(window.SSMPDModRequest&&window.SSMPDModRequest.openAt)window.SSMPDModRequest.openAt(id);return;}  // a new comment under «طلب تعديل» (owner 2026-12-26)
    if(type==='claude_decisions'){if(!R.canSeeTab(admin,'questions_decisions'))return;var ready=!!window.SSMPDDecisions;switchTab('questions_decisions');if(id){if(ready)window.SSMPDDecisions.open(id);else var qd=0,qt=setInterval(function(){if(window.SSMPDDecisions&&document.querySelector('.qd')){clearInterval(qt);window.SSMPDDecisions.open(id);}else if(++qd>50)clearInterval(qt);},100);}return;}  // «الأسئلة والقرارات»: the owner's morning line, or a comment (owner 2026-12-26)
    if(type==='ho_ask'){if(window.SSMPDShiftGuard&&window.SSMPDShiftGuard.openAsk)window.SSMPDShiftGuard.openAsk(id);return;}  // «اطلب تسليم الوردية» (owner 2026-12-12)
    if(/^money_(late|ask|count|diff)$/.test(type)){if(window.SSMPDFinanceToday&&window.SSMPDFinanceToday.moneyScreen)window.SSMPDFinanceToday.moneyScreen().then(function(m){m.openNotice(type,id,function(t){if(R.canSeeTab(admin,t)||t==='home')switchTab(t);});}).catch(function(){});return;}  // «مين لسه عنده فلوس» (owner 2026-12-23)
    if(type==='hr_licence'){if(window.SSMPDHrLicences)window.SSMPDHrLicences.openNotice(id,R.canSeeTab(admin,'human_resources')?function(){if(window.SSMPDNavState)window.SSMPDNavState.set('hr',{section:'licences'});switchTab('human_resources');}:null);return;}  // «تراخيص الأطباء» (owner 2026-12-10)
    if(type==='hr_early'){if(window.SSMPDEarlyLeave)window.SSMPDEarlyLeave.open(id);return;}
    if(type==='hr_early_me'){if(window.SSMPDEarlyLeave)window.SSMPDEarlyLeave.openMine(id);return;}
    if(type==='ec_daily_report'){if(window.SSMPDExpensesClaims&&window.SSMPDExpensesClaims.openReport&&R.hasAnyRole(admin,['super_admin']))window.SSMPDExpensesClaims.openReport(id);return;}  // «التقرير اليومي من الإيميلين» (help 424)
    if(type==='inventory_request'){
      if(!R.canSeeTab(admin,'accounting')||!R.canSeeTab(admin,'inventory')||!String(id||'').match(/^[0-9a-f-]{36}$/i))return;
      window.SSMPDPendingInventoryRequest=id;if(window.SSMPDInventoryWorkspace)window.SSMPDInventoryWorkspace.select('00000000-0000-4000-8000-000000000001');
      window.SSMPDRenderAccounting.openInventory();switchTab('accounting');return;
    }
    if(type==='supply'){
      if(!R.canSeeTab(admin,'inventory'))return;
      window.SSMPDPendingInventoryView='supplies';switchTab('inventory');return;
    }
    if(type==='content'){
      if(R.canSeeTab(admin,'review')){window.SSMPDGotoContent(id);return;}
      var tab=R.canSeeTab(admin,'design')?'design':R.canSeeTab(admin,'publish')?'publish':'production';
      if(!R.canSeeTab(admin,tab))return;
      switchTab(tab);var tries=0,timer=setInterval(function(){var el=document.querySelector('#view-container [data-open="'+id+'"],#view-container [data-open-pub="'+id+'"]');if(el){clearInterval(timer);el.click();}else if(++tries>20)clearInterval(timer);},200);
    }
  }

  // جسر تنقّل بسيط للربط العكسي (تاب Meta Ads → فتح المادة المرتبطة) — بيستخدم
  // نفس آلية البحث الموحّد أعلاه (SSMPDPendingOpenContentId + تاب المراجعة)
  // «كل شاشة تتبع الفرع المختار» (owner 2026-12-10): another branch picked in the top bar → the tabs and the open screen follow it
  window.addEventListener("ssmpd:branch-change", function () { if (window.SSMPDAuth && window.SSMPDAuth.currentAdmin && document.querySelector(".app-shell")) renderShell(); });
  window.SSMPDGotoTab = function(tab){var a=window.SSMPDAuth.currentAdmin;if(a&&R.canSeeTab(a,tab))switchTab(tab);};
  window.SSMPDOpenTask = function(id){if(R.canSeeTab(window.SSMPDAuth.currentAdmin,'tasks'))openTaskFromNotif(id,null);};
  window.SSMPDGotoContent = function (contentId) {
    window.SSMPDPendingOpenContentId = contentId;
    switchTab("review");
  };

  var editedFields = new WeakSet();
  function rememberEdit(event) {
    var view=document.getElementById('view-container'),field=event.target;
    if(view && view.contains(field) && field.matches('input,textarea,select,[contenteditable="true"]'))editedFields.add(field);
  }
  document.addEventListener('input',rememberEdit,true);
  document.addEventListener('change',rememberEdit,true);
  function isUserEditing() {
    var view=document.getElementById('view-container');if(!view)return false;
    var active=document.activeElement;
    if(active && view.contains(active) && active.matches('input,textarea,select,[contenteditable="true"]'))return true;
    return Array.from(view.querySelectorAll('input,textarea,select,[contenteditable="true"]')).some(function(field){return editedFields.has(field) || (field.type==='file' && field.files && field.files.length);}) || !!view.querySelector('.confirm-pending');
  }

  // Realtime must never replace a screen which the user is reading or editing.
  // Keep notifications live, and let the user decide when to redraw the current view.
  function removeRefreshNotice() {
    if(window.SSMPDUpdateNotice)window.SSMPDUpdateNotice.clear();
    var notice = document.getElementById('ssmpd-refresh-notice');
    if (notice) notice.remove();
  }
  function showRefreshNotice() {
    if (!currentTab || document.getElementById('ssmpd-refresh-notice')) return;
    var notice = document.createElement('div');
    notice.id = 'ssmpd-refresh-notice';notice.setAttribute('role','status');
    notice.style.cssText='position:fixed;bottom:18px;left:18px;z-index:90;display:flex;gap:10px;align-items:center;max-width:calc(100vw - 36px);padding:10px 12px;background:#fff;border:1px solid #cdd6e3;border-radius:10px;box-shadow:0 4px 20px #16212e22;font-size:12px;direction:rtl';
    notice.innerHTML="<span> <!--ssmpd-i18n:%D9%88%D8%B5%D9%84%D8%AA%20%D8%AA%D8%AD%D8%AF%D9%8A%D8%AB%D8%A7%D8%AA%20%D9%84%D9%84%D8%A8%D9%8A%D8%A7%D9%86%D8%A7%D8%AA-->وصلت تحديثات للبيانات</span><button type=\"button\" class=\"btn ghost sm\" style=\"padding:6px 10px;min-height:34px;\"> <!--ssmpd-i18n:%D8%AA%D8%AD%D8%AF%D9%8A%D8%AB%20%D8%A7%D9%84%D8%B4%D8%A7%D8%B4%D8%A9-->تحديث الشاشة</button>";
    notice.querySelector('button').onclick=refreshOpenView;
    document.body.appendChild(notice);
  }
  function refreshOpenView() {
      var dialogs=Array.from(document.querySelectorAll('.modal-backdrop,.modal-overlay,.modal,[role="dialog"],dialog[open]')).some(function(el){return !el.hidden && getComputedStyle(el).display!=='none' && getComputedStyle(el).visibility!=='hidden';});
      if(dialogs){window.SSMPDToast.show('احفظ المدخلات واقفل النافذة قبل تحديث الشاشة.','info');return;}
      if(isUserEditing() && !window.confirm('تحديث الشاشة قد يمسح مدخلات لم تحفظها. هل حفظت البيانات وتريد المتابعة؟'))return;
      var tab=currentTab,view=document.getElementById('view-container'),renderer=RENDERERS[tab];
      if(!view||!renderer)return;
      var x=window.scrollX,y=window.scrollY;
      var nested=Array.from(view.querySelectorAll('[id]')).filter(function(el){return el.scrollTop||el.scrollLeft;}).map(function(el){return {id:el.id,top:el.scrollTop,left:el.scrollLeft};});
      var previousView=view;view=previousView.cloneNode(false);previousView.replaceWith(view);
      var timer,deadline,observer=new MutationObserver(function(){clearTimeout(timer);timer=setTimeout(restore,120);});
      function restore(){
        if(currentTab!==tab||!view.isConnected){finish();return;}
        if(view.querySelector('.loading'))return;
        nested.forEach(function(pos){var el=document.getElementById(pos.id);if(el&&view.contains(el)){el.scrollTop=pos.top;el.scrollLeft=pos.left;}});
        window.scrollTo(x,y);finish();
      }
      function finish(){observer.disconnect();clearTimeout(timer);clearTimeout(deadline);}
      observer.observe(view,{childList:true,subtree:true});deadline=setTimeout(finish,10000);
      removeRefreshNotice();renderer.render(view);timer=setTimeout(restore,120);
  }
  function refreshCurrentTab(payload) {
    // The 45-second fallback refreshes notification counts only.
    // A real database event adds a notice without touching inputs, tabs or scroll.
    if(payload && payload.eventType){if(window.SSMPDUpdateNotice&&window.SSMPDUpdateNotice.enabled()){window.SSMPDUpdateNotice.receive(payload);}else showRefreshNotice();}
    refreshNotifBadge(payload);
  }

  // ---------- لوحة الشكر (Kudos) ----------
  // بعت شكر مقصور على المدير العام/السوبر أدمن (نفس دائرة صلاحية الإشعارات) —
  // الصلاحية الحقيقية متفروضة في RLS (can_manage_all_content)، ده بس إخفاء واجهة.
  function canSendKudos(admin) {
    return canSeeNotifications(admin);
  }
  function setupKudos(admin) {
    var btn = document.getElementById("kudos-send-btn");
    if (!btn) return;
    if (!canSendKudos(admin)) return;
    btn.hidden = false;
    btn.onclick = openSendKudosModal;
    var kr = document.getElementById("hdr-kudos-row");
    if (kr) { kr.hidden = false; kr.onclick = function () { var m = document.getElementById("user-dropdown"); if (m) m.classList.remove("open"); document.body.classList.remove("nav-menu-open"); openSendKudosModal(); }; }
  }
  function openSendKudosModal() {
    var admin = window.SSMPDAuth.currentAdmin;
    window.SSMPDDb.listAdminsBasic().then(function (admins) {
      var others = (admins || []).filter(function (a) { return a.id !== admin.id && a.active; });
      var backdrop = document.createElement("div");
      backdrop.className = "modal-backdrop";
      backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>🎉 ابعت شكر لموظف</h3><button class="modal-close">×</button></div>' +
        "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%88%D8%B8%D9%81-->الموظف</label><select id=\"kudos-to\"><option value=\"\"> <!--ssmpd-i18n:%E2%80%94%20%D8%A7%D8%AE%D8%AA%D8%B1%20%E2%80%94-->— اختر —</option>" +
        others.map(function (a) { return '<option value="' + a.id + '">' + escapeHtml(a.name) + '</option>'; }).join("") + '</select></div>' +
        '<div class="field"><label>رسالة الشكر</label><textarea id="kudos-msg" placeholder="مثال: شكراً على المجهود الرائع في حملة الأسبوع ده!"></textarea></div>' +
        '<div style="text-align:left;margin-top:10px;display:flex;gap:8px;justify-content:space-between;align-items:center;">' +
        '<a href="#" id="kudos-view-history" style="font-size:12px;">📜 آخر الشكر</a>' +
        '<span style="display:flex;gap:8px;">' +
        '<button class="btn ghost" id="kudos-preview">👁 معاينة</button>' +
        '<button class="btn" id="kudos-save">ابعت الشكر</button></span></div>' +
        '<div id="kudos-history-box" hidden style="margin-top:12px;max-height:220px;overflow:auto;border-top:1px solid var(--c-border);padding-top:10px;"></div></div>';
      document.body.appendChild(backdrop);
      backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
      backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };
      document.getElementById("kudos-view-history").onclick = function (e) {
        e.preventDefault();
        var box = document.getElementById("kudos-history-box");
        box.hidden = !box.hidden;
        if (box.hidden) return;
        box.innerHTML = "<div style=\"font-size:12px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
        window.SSMPDDb.listRecentKudos(15).then(function (rows) {
          box.innerHTML = (rows || []).length ? rows.map(function (r) {
            return '<div style="padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
              '<b>' + escapeHtml((r.to_admin && r.to_admin.name) || "—") + '</b>' +
              ' — ' + escapeHtml(r.message) +
              '<div style="color:var(--c-muted);font-size:10px;margin-top:2px;">بواسطة ' + escapeHtml((r.from_admin && r.from_admin.name) || "—") + '</div></div>';
          }).join("") : '<div style="font-size:12px;color:var(--c-muted);">مفيش شكر اتبعت لسه</div>';
        }).catch(function () { box.innerHTML = "<div style=\"font-size:12px;color:#D0402A;\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%B0%D9%91%D8%B1%20%D8%A7%D9%84%D8%AA%D8%AD%D9%85%D9%8A%D9%84-->تعذّر التحميل</div>"; });
      };
      document.getElementById("kudos-preview").onclick = function () {
        var toSel = document.getElementById("kudos-to");
        var toName = toSel.selectedIndex > 0 ? toSel.options[toSel.selectedIndex].text : "موظف";
        var msg = document.getElementById("kudos-msg").value.trim();
        if (!msg) { alert("اكتب رسالة الشكر الأول عشان تعاينها"); return; }
        // معاينة محلية بس — من غير أي حفظ في القاعدة ولا ظهور عند حد تاني
        renderKudosBannerEl(toName, admin.name || admin.email, msg, true);
      };
      document.getElementById("kudos-save").onclick = function () {
        var to = document.getElementById("kudos-to").value;
        var msg = document.getElementById("kudos-msg").value.trim();
        if (!to) { alert("اختر الموظف"); return; }
        if (!msg) { alert("اكتب رسالة الشكر"); return; }
        window.SSMPDDb.sendKudos(admin.id, to, msg).then(function () {
          backdrop.remove();
        }).catch(function (e) { alert("خطأ: " + e.message); });
      };
    });
  }
  // البانر الفعلي — مشترك بين المعاينة المحلية (isPreview=true) والبانر الحقيقي
  // اللي بيوصل لايف لكل الناس عن طريق Realtime. المعاينة معلّم عليها بوضوح
  // "معاينة" عشان محدش يلخبط بينها وبين شكر حقيقي اتبعت فعلاً.
  function renderKudosBannerEl(toName, fromName, message, isPreview) {
    var el = document.createElement("div");
    el.style.cssText = "position:fixed;top:16px;left:50%;transform:translateX(-50%);z-index:500;" +
      "background:linear-gradient(90deg,#F5B301,#F15A22);color:#fff;padding:14px 22px;border-radius:14px;" +
      "box-shadow:0 8px 24px rgba(0,0,0,.25);font-size:14px;text-align:center;max-width:90vw;" +
      (isPreview ? "outline:2px dashed #fff;outline-offset:3px;" : "");
    el.innerHTML = (isPreview ? '<div style="font-size:10px;opacity:.85;margin-bottom:2px;">👁 معاينة — الشكل ده لسه ماوصلش لحد</div>' : "") +
      '🎉 <b>' + escapeHtml(toName) + '</b> استلم شكر من ' + escapeHtml(fromName) +
      '<div style="font-size:12px;margin-top:4px;opacity:.95;">' + escapeHtml(message) + '</div>';
    document.body.appendChild(el);
    setTimeout(function () { el.remove(); }, 8000);
  }
  // بانر الشكر الحقيقي — بيظهر لايف لكل الناس (كل الشاشات) لما حد يبعت شكر
  // فعلي جديد، وبيختفي تلقائي (بيوصل من Realtime subscription على جدول kudos)
  function showKudosBanner(row) {
    window.SSMPDDb.listAdminsBasic().then(function (admins) {
      var map = {}; (admins || []).forEach(function (a) { map[a.id] = a.name; });
      renderKudosBannerEl(map[row.given_to] || "موظف", map[row.given_by] || "الإدارة", row.message, false);
    }).catch(function () {});
  }

  function setupRealtime() {
    if (realtimeChannel) window.SSMPDDb.unsubscribe(realtimeChannel);
    if (commentsChannel) window.SSMPDDb.unsubscribe(commentsChannel);
    if (leadsChannel) window.SSMPDDb.unsubscribe(leadsChannel);
    if (kudosChannel) window.SSMPDDb.unsubscribe(kudosChannel);
    realtimeChannel = window.SSMPDDb.subscribeTable("content_items", function(payload){refreshCurrentTab(Object.assign({},payload,{table:"content_items"}));});
    commentsChannel = window.SSMPDDb.subscribeTable("comments", function(payload){refreshCurrentTab(Object.assign({},payload,{table:"comments"}));});
    leadsChannel = window.SSMPDDb.subscribeTable("leads", function(payload){refreshCurrentTab(Object.assign({},payload,{table:"leads"}));});
    // لوحة الشكر: بانر ظاهر لايف لكل الناس (مش بس اللي بعتها) لما حد يبعت شكر جديد
    kudosChannel = window.SSMPDDb.subscribeTable("kudos", function (payload) {
      if (payload.eventType === "INSERT") showKudosBanner(payload.new);
    });

    // نسخة احتياطية: ريفريش تلقائي دوري لو الاتصال اللحظي (WebSocket) انقطع أو اتأخر
    if (pollTimer) clearInterval(pollTimer);
    pollTimer = setInterval(function () { if (!document.hidden) refreshCurrentTab(); }, 45000);
  }

  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  // ---------- تشغيل ----------
  document.addEventListener("DOMContentLoaded", function () {
    // لينك "نسيت كلمة السر" بيرجّع المستخدم هنا بجلسة مؤقتة تلقائية —
    // Supabase بيطلق الحدث ده، فبنفتحله مودال "تغيير كلمة السر" مباشرة
    window.SSMPDAuth.onAuthChange(function (event) {
      if (event === "PASSWORD_RECOVERY") { recoveryMode = true; openChangePasswordModal(); }
    });
    window.SSMPDAuth.getSession().then(function (session) {
      // A reset link gives a short recovery session: keep it for the password change only and do not
      // boot the dashboard yet (a boot failure there used to sign the session out ~3 s later, so
      // saving the new password failed with "Auth session missing!"). Boot after the password is saved.
      if (session && recoveryMode) { showAuthScreen("login"); return; }
      if (session) return bootAfterAuth().then(function(){
        var welcome=new URL(window.location.href);if(welcome.searchParams.get('staff_welcome')==='1'){welcome.searchParams.delete('staff_welcome');history.replaceState(null,'',welcome.pathname+welcome.search+welcome.hash);if(window.SSMPDAuth.currentAdmin&&!document.getElementById('cp-save'))openChangePasswordModal();}
      });
      showAuthScreen("login");
    });
  });
})();




