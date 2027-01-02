/* SSMPD — الأدوار والصلاحيات (بتدعم أكتر من رول لنفس المستخدم — admin.roles) */
(function () {
  "use strict";

  var ROLES = {
    page_manager: "مسؤول المحتوى",
    designer: "مصمم جرافيك",
    approver: "مسؤول اعتماد",
    general_manager: "مدير عام",
    super_admin: "سوبر أدمن",
    reception: "استقبال",
    customer_service: "خدمة عملاء",
    nursing: "تمريض",
    head_nursing: "رئيس التمريض",
    doctor_assistant: "مساعد طبيب",
    sono_doctor: "طبيب سونو",
    psychology_specialist: "أخصائي نفسية",
    contract_manager: "مسؤول التعاقدات",
    accountant: "محاسب",
    financial_manager: "مدير مالي",
    ai_assistant: "مساعد إنستنكت (ذكاء اصطناعي)",
    // «الرد على التعليقات والرسائل فقط» (المالك 2026-12-18): يفتح شاشة التعليقات والرسائل بس — مفيش أي تاب محتوى تاني (migration 20261218430000)
    comments_replier: "الرد على التعليقات والرسائل فقط",
    // «مشرف النظام (اطّلاع فقط)» (المالك 2026-12-18): دور أساسي بس — يطّلع على الاستقبال والحجوزات والخزينة (لو «يرى الأرقام المالية») وطلبات التعديل،
    // ويتدرّب في وضع التجربة، ومايقدرش يحفظ أي حاجة على البيانات الحقيقية (السيرفر بيرفض: migration 20261218610000_system_supervisor)
    system_supervisor: "مشرف النظام (اطّلاع فقط)",
    // «مسئول الخزنة» (المالك 2026-12-18، الاختيار ب): دور إضافي فقط: يراجع ورديات تحصيل الاستقبال ومبالغ الوصول المردودة، ولا يُمنح كدور أساسي (migration 20270103306000)
    treasury_officer: "مسئول الخزنة"
  };
  // أدوار إضافية فقط: لا تظهر في اختيار الدور الأساسي
  var EXTRA_ONLY = ["treasury_officer"];
  // «مساعد إنستنكت» (المالك 2026-11-24): الاستقبال، خدمة العملاء، فريق المحتوى، الحسابات، الإدارة — وحساب إنستنكت نفسه
  var INSTINCT_ROLES = ["reception", "customer_service", "page_manager", "designer", "approver", "accountant", "financial_manager", "general_manager", "super_admin", "ai_assistant"];

  // كل تاب: مين يشوفه — المدير العام يشوف كل حاجة زي السوبر أدمن ما عدا تاب المستخدمين
  // تاب "النشر" يشوفه الكل ما عدا المصمم (مش شغلته)
  // تاب "أرشيف المرضى" مش مبني على الرول — أي رول عنده admins.has_archive_access=true
  // (أو سوبر أدمن) بيشوفه، فمتحط لوش هنا وبيتفحص بشكل خاص في canSeeTab
  var TAB_ACCESS = {
    human_resources: Object.keys(ROLES),
    training_evaluation: Object.keys(ROLES),
    // «دليل النظام» (المالك 2026-12-08): لكل الأدوار؛ السيرفر (RLS) بيقرر كل واحد يشوف أنهي دليل
    system_guides: Object.keys(ROLES),
    price_lists: ["super_admin","general_manager"],
    summary: ["page_manager", "designer", "approver", "general_manager", "super_admin"],
    production: ["page_manager", "general_manager", "super_admin"],
    review: ["approver", "general_manager", "super_admin"],
    design: ["designer", "general_manager", "super_admin"],
    publish: ["page_manager", "approver", "general_manager", "super_admin"],
    comments: ["page_manager", "approver", "general_manager", "super_admin", "comments_replier"],
    clinic_info: ["page_manager", "customer_service", "general_manager", "super_admin"],
    // بيانات الشركة والفروع (سجل تجاري/ضريبي/بنك/تراخيص) — السوبر أدمن بس (قرار المالك 2026-11-16)
    org_legal: ["super_admin"],
    // التقارير: كل الأدوار تدخل التاب، والسيرفر (report_catalog) هو اللي يقرر كل شخص يشوف أنهي تقرير
    reports: Object.keys(ROLES),
    performance: ["page_manager", "approver", "general_manager", "super_admin"],
    indicator_reports: ["general_manager", "super_admin"],
    staff_kpi: ["general_manager", "super_admin"],
    doctor_day: ["sono_doctor"],  // «عيادتي اليوم» — tab of its own, first in the menu (owner 2026-12-21)
    doctor_account: ["sono_doctor"],  // «حسابي» — the doctor's own account, read-only (owner 2026-12-21)
    my_kpi: ["page_manager", "designer", "approver", "reception", "customer_service", "general_manager", "nursing", "head_nursing", "sono_doctor", "doctor_assistant"],
    archive: ["page_manager", "designer", "approver", "general_manager", "super_admin"],
    leads: ["reception", "customer_service", "general_manager", "super_admin"],
    admin: ["super_admin"],
    metaads: ["page_manager", "approver", "general_manager", "super_admin"],
    mediabuyer: ["page_manager", "approver", "general_manager", "super_admin"],
    inpatient_services: ["super_admin", "general_manager"],
    hospital_support: Object.keys(ROLES),  // «الخدمات المساندة» (owner 2026-12-29): not a role — the server's «who does what» decides (branch-scope.js → hospital_home)
    reception_services: ["general_manager", "super_admin", "reception", "customer_service", "nursing", "sono_doctor", "accountant", "financial_manager", "doctor_assistant"],
    booking_cash: ["reception", "general_manager", "super_admin"],
    accounting: ["general_manager", "super_admin"],
    tasks: ["page_manager", "designer", "approver", "general_manager", "super_admin", "reception", "customer_service", "nursing", "head_nursing", "sono_doctor", "contract_manager", "doctor_assistant"],
    contracting_entities: ["contract_manager", "general_manager", "super_admin"],
    inventory: ["general_manager", "super_admin", "nursing", "reception", "sono_doctor"],
    instinct: INSTINCT_ROLES,
    // «المعمل والأشعة»: not a role. The server lists the branches where the module is on and this account has a duty (branch-scope.js, lab_rad_branches); nobody else sees it
    lab_radiology: Object.keys(ROLES)
  };

  // بياخد صف admin كامل أو رول كـ string لوحده (توافق مع كود/اختبارات قديمة)
  function normalizeAdmin(adminOrRole) {
    return (typeof adminOrRole === "string") ? { role: adminOrRole } : (adminOrRole || {});
  }

  var Roles = {
    ALL: ROLES,
    EXTRA_ONLY: EXTRA_ONLY,

    label: function (role) {
      return ROLES[role] || role;
    },

    // كل أدوار المستخدم الفعلية (الأساسي + الإضافية) — بتدعم admin.roles (مصفوفة،
    // من auth.js بعد الدخول) ولو مش موجودة بترجع [admin.role] بس (توافق قديم)
    rolesOf: function (adminOrRole) {
      var admin = normalizeAdmin(adminOrRole);
      if (Array.isArray(admin.roles) && admin.roles.length) return admin.roles;
      return admin.role ? [admin.role] : [];
    },

    hasRole: function (adminOrRole, role) {
      return Roles.rolesOf(adminOrRole).indexOf(role) !== -1;
    },

    hasAnyRole: function (adminOrRole, rolesList) {
      var mine = Roles.rolesOf(adminOrRole);
      return rolesList.some(function (r) { return mine.indexOf(r) !== -1; });
    },

    // «خلي الكلام لغة عربية فصحى فيما يخص الأطباء» (owner 2026-12-21, again 2026-12-27): the ONE switch for wording. A doctor's account reads the formal text,
    // everybody else the usual one. say(egyptian, formal) is asked each time the words are drawn. In English mode the usual text is kept, because the dictionary is keyed by it.
    isDoctorAccount: function (a) { a = normalizeAdmin(a); return Roles.hasRole(a, "sono_doctor") || (a.has_archive_view_only === true && !Roles.hasAnyRole(a, ["super_admin", "general_manager"])); },
    say: function (usual, formal) {
      var me = window.SSMPDAuth && window.SSMPDAuth.currentAdmin, L = window.SSMPDI18n;
      return me && Roles.isDoctorAccount(me) && !(L && L.getLanguage && L.getLanguage() === "en") ? formal : usual;
    },
    // a message that came from the server: a doctor gets a formal sentence when it is written in the usual wording or is not Arabic at all
    sayError: function (message) {
      var m = String(message || ""), usual = !/[ء-ي]/.test(m) || /(^|[^ء-ي])(مفيش|لسه|علشان|عشان|ده|دي|اللي|مش|بس|زي|دلوقتي|تاني|الأول|دوس|اختار|اتأكد|جرّب|ما[ء-ي]{3,}ش|م[ء-ي]{2,}ش|ات[ء-ي]{3,}ت|هي(?!ئ)[ء-ي]{3,}|هت[ء-ي]{3,}|بي(?!ان|ن|ت|وت|ئ)[ء-ي]{2,}|بت(?!اريخ|وقيت|أكيد)[ء-ي]{3,})(?![ء-ي])/.test(m);
      var out = usual ? Roles.say(m, "تعذّر إتمام العملية. حاول مرة أخرى، أو راجع الإدارة.") : m;
      if (out !== m && window.console) window.console.warn("server message:", m);   // the original text stays readable for support
      return out;
    },

    isControlledFinance: function (adminOrRole) {
      return Roles.hasAnyRole(adminOrRole, ["accountant", "financial_manager"]) && !Roles.hasAnyRole(adminOrRole, ["super_admin", "general_manager"]);
    },
    canModuleAction: function (adminOrRole, module, action) {
      var admin = normalizeAdmin(adminOrRole);
      if (Roles.isSupervisor(admin)) return module === 'accounting' && action === 'view' && admin.sup_money === true;
      if(module==='human_resources')return Roles.hasAnyRole(admin,['super_admin','general_manager'])||admin.has_hr_access===true;
      if(module==='price_lists')return Roles.hasAnyRole(admin,['super_admin','general_manager'])||admin.has_price_lists_access===true;
      if (Roles.isControlledFinance(admin)) {
        var rows=admin.module_permissions||[], row=rows.find(function(p){return p.module_key===module;});
        return !!row && row.can_view===true && (action==='view'||row['can_'+action]===true) && !(module==='tasks'&&action==='delete');
      }
      if(module==='accounting')return Roles.hasAnyRole(admin,["general_manager","super_admin"]);
      if(module==='inventory')return Roles.hasAnyRole(admin,["general_manager","super_admin"]) || (action==="view"||action==="create")&&Roles.hasAnyRole(admin,["nursing","reception","sono_doctor"]);
      if(module==='contracting_entities')return Roles.hasAnyRole(admin,action==='delete'?["general_manager","super_admin"]:["contract_manager","general_manager","super_admin"]);
      if(module==='tasks')return action!=='delete';
      return false;
    },

    // كل أسماء أدوار المستخدم مجمّعة لعرض بادچ الدور — "خدمة عملاء، استقبال" مثلاً
    labelAll: function (adminOrRole) {
      return Roles.rolesOf(adminOrRole).map(Roles.label).join("، ");
    },

    // بياخد صف admin كامل (مش بس الرول) عشان تاب "أرشيف المرضى" بيتفحص بصلاحية
    // has_archive_access المنفصلة عن الرول — لسه بيقبل الرول كـ string لوحده كمان
    // Select the specialty workspace only when no wider patient access was granted.
    isPsychologySpecialist: function(a) { a=normalizeAdmin(a); return Roles.hasRole(a,"psychology_specialist") && !Roles.hasAnyRole(a,["super_admin","general_manager","nursing","head_nursing"]) && !a.has_archive_access && !a.has_archive_view_only && !a.has_archive_review_access; },

    canReviewArchive: function(a) { a=normalizeAdmin(a); return a.active!==false && (!!a.has_archive_review_access || Roles.hasAnyRole(a,["super_admin","head_nursing"])); },

    // طلب #67 («شيل ده من شاشات التمريض ورئيس التمريض»): اللي أدواره تمريض / رئيس تمريض بس. أي دور تاني معاه = يشوف كارت الاستقبال زي ما هو. إخفاء بس.
    isNursingOnly: function (a) {
      a = normalizeAdmin(a);
      return Roles.hasAnyRole(a, ["nursing", "head_nursing"]) && Roles.rolesOf(a).every(function (r) { return r === "nursing" || r === "head_nursing"; }) && !Roles.isControlledFinance(a);
    },

    // التمريض ورئيس التمريض: «الاستقبال والخدمات» = لوحة «تشغيل اليوم» بس (من غير الحجز والخزينة).
    // المالك وافق وعمّمها 2026-11-08 (بعد معاينة على حساب التجربة).
    isNursingDayOnly: function (a) {
      a = normalizeAdmin(a);
      return Roles.hasAnyRole(a, ["nursing", "head_nursing", "doctor_assistant"]) && !Roles.hasAnyRole(a, ["super_admin", "general_manager", "reception", "customer_service", "accountant", "financial_manager", "sono_doctor"]);
    },

    // «طبيب سونو» لوحده (من غير استقبال/حسابات/إدارة/تمريض): يفتح على «عيادتي اليوم» ومش بيشوف «خدمات العيادات الخارجية»
    // (الخزينة والمصروفات وأرصدة المرضى وتليفوناتهم). المالك 2026-12-21 «ليه طبيب سونو ظاهرله دا؟». إخفاء بس — لو معاه دور تاني بيشوف شاشاته عادي.
    isDoctorDayOnly: function (a) {
      a = normalizeAdmin(a);
      return Roles.hasRole(a, "sono_doctor") && !Roles.hasAnyRole(a, ["super_admin", "general_manager", "reception", "customer_service", "accountant", "financial_manager", "nursing", "head_nursing", "doctor_assistant", "contract_manager"]);
    },

    // حساب إنستنكت (برنامج ذكاء اصطناعي): تاب «مساعد إنستنكت» بس — ومفيش أي موديول تاني (السيرفر بيقفله كمان)
    isInstinctOnly: function (a) { return Roles.hasRole(a, "ai_assistant"); },
    // «الرد على التعليقات والرسائل فقط»: صاحب الدور ده لوحده (من غير أي دور تاني) شاشته الوحيدة «التعليقات والرسائل» — مفيش رئيسية ولا أي تاب تاني.
    // لو معاه دور أساسي تاني (استقبال مثلاً) بيشوف شاشات الدور ده + التعليقات والرسائل.
    isCommentsOnly: function (a) {
      return Roles.hasRole(a, "comments_replier") && !Roles.hasAnyRole(a, Object.keys(ROLES).filter(function (k) { return k !== "comments_replier"; }));
    },

    // «مشرف النظام (اطّلاع فقط)»: دور أساسي لوحده (السيرفر بيمنع جمعه مع أي دور). الأرقام المالية بمفتاح sup_money من المالك.
    isSupervisor: function (a) { return Roles.hasRole(a, "system_supervisor"); },
    SUPERVISOR_TABS: ["reception_services", "booking_cash", "accounting", "system_guides"],

    canSeeTab: function (adminOrRole, tab) {
      var admin = normalizeAdmin(adminOrRole);
      /* Paused by owner order 2026-11-28 (flags.legacyAssistantsOff in config.js): set it to false to bring «مساعد إنستنكت» back. */
      if (tab === "instinct" && (window.SSMPD_CONFIG&&window.SSMPD_CONFIG.flags&&window.SSMPD_CONFIG.flags.legacyAssistantsOff===true)) return false;
      if (Roles.isInstinctOnly(admin)) return tab === "instinct" && admin.active !== false;
      if (Roles.isCommentsOnly(admin)) return tab === "comments" && admin.active !== false;
      if (Roles.isSupervisor(admin)) return admin.active !== false && Roles.SUPERVISOR_TABS.indexOf(tab) !== -1 && (tab !== "accounting" || admin.sup_money === true);
      /* «كل شاشة تتبع الفرع المختار» (owner 2026-12-10): a branch-limited tab (Zamzam «خدمات الإقامة الداخلية») only with that branch picked — branch-scope.js */
      if(window.SSMPDBranchScope&&!window.SSMPDBranchScope.tabAllowed(tab))return false;
      if(tab==='inpatient_services'&&window.SSMPDBranchScope&&(window.SSMPDBranchScope.hasCases&&window.SSMPDBranchScope.hasCases()||window.SSMPDBranchScope.hasLeaving&&window.SSMPDBranchScope.hasLeaving()))return admin.active!==false;  // «ملفات الحالات» (owner 2026-12-30): a duty the server knows, not a role
      if(tab==='questions_decisions')return admin.active!==false&&admin.questions_decider===true;  // one account, told by the server at sign-in (auth.js); not a role
      if(tab==='reception_services'&&Roles.isNursingDayOnly(admin))return true;
      if(tab==='reception_services'&&Roles.isDoctorDayOnly(admin))return false;
      if(tab==='human_resources')return admin.active!==false&&!!(admin.id||admin.role);
      if(tab==='training_evaluation')return admin.active!==false&&!!(admin.id||admin.role);
      if(tab==='system_guides')return admin.active!==false&&!!(admin.id||admin.role);
      if(tab==='price_lists')return admin.active!==false&&Roles.canModuleAction(admin,'price_lists','view');
      if(tab==="tasks" && Roles.hasRole(admin,"psychology_specialist"))return true;
      if(tab==="accounting")return Roles.canModuleAction(admin,"accounting","view") || Roles.canSeeTab(admin,"inventory") && !(admin.inventory_assigned===false && admin.inventory_supply_access===true);
      if(tab==="booking_cash" && Roles.isControlledFinance(admin))return Roles.canModuleAction(admin,"accounting","view");
      if(tab==='reception_services'&&Roles.isControlledFinance(admin)&&!Roles.hasAnyRole(admin,['super_admin','general_manager','reception','customer_service','nursing','doctor_assistant','sono_doctor']))return Roles.canModuleAction(admin,'accounting','view');
      if(tab==="home")return admin.active!==false && !!(admin.id||admin.role);
      if(tab==="inventory" && typeof admin.inventory_assigned==='boolean')return admin.inventory_assigned || admin.inventory_supply_access===true || Roles.hasAnyRole(admin,["super_admin","general_manager"]);
      if (Roles.isControlledFinance(admin) && ["accounting","contracting_entities","tasks"].includes(tab))return Roles.canModuleAction(admin,tab,'view');
      if (tab === "patients") {
        /* «المدير المالي ملوش علاقة ب ارشيف المرضي» (owner 2026-12-10, explicit order — rule 11): no patient archive for the financial manager
           (an owner who also holds the role keeps it); the server enforces the same (20261210410000_patients_branch_scope) */
        if (Roles.hasRole(admin, "financial_manager") && !Roles.hasRole(admin, "super_admin")) return false;
        return Roles.hasRole(admin,"psychology_specialist") || !!admin.has_archive_access || !!admin.has_archive_reception_access || !!admin.has_archive_view_only || !!admin.has_archive_review_access ||
          Roles.hasAnyRole(admin, ["super_admin","nursing","head_nursing"]);
      }
      var list = TAB_ACCESS[tab];
      return !!list && Roles.hasAnyRole(admin, list);
    },

    defaultTab: function (adminOrRole) {
      var admin = normalizeAdmin(adminOrRole);
      if (Roles.isInstinctOnly(admin)) return "instinct";
      if (Roles.isCommentsOnly(admin)) return "comments";
      if (Roles.isSupervisor(admin)) return "reception_services";
      if(Roles.isPsychologySpecialist(admin))return "home";
      if (Roles.isControlledFinance(admin)) {
        var tabs=["accounting","contracting_entities","tasks"];
        var permitted=tabs.find(function(tab){return Roles.canSeeTab(admin,tab);});
        if(permitted)return permitted;
        var other=Object.keys(TAB_ACCESS).find(function(tab){return Roles.canSeeTab(admin,tab);});return other||null;
      }
      if (Roles.hasRole(admin, "contract_manager")) return "contracting_entities";
      if (Roles.hasRole(admin, "reception") || Roles.hasRole(admin, "customer_service")) return "leads";
      if (Roles.hasAnyRole(admin, ["nursing","head_nursing"])) return Roles.isNursingDayOnly(admin) ? "reception_services" : "patients";
      if (Roles.hasRole(admin, "doctor_assistant")) return "reception_services";
      if (Roles.hasRole(admin, "sono_doctor")) return "doctor_day";  // «عيادتي اليوم» (owner 2026-12-21; was "patients", then "reports")
      if (Roles.hasRole(admin, "approver")) return "review";
      if (Roles.hasRole(admin, "designer")) return "design";
      if (Roles.hasRole(admin, "page_manager")) return "production";
      return "summary";
    },

    isSuperAdmin: function (adminOrRole) {
      return Roles.hasRole(adminOrRole, "super_admin");
    },

    // المدير العام له كل صلاحيات المحتوى زي السوبر أدمن، بس من غير إدارة المستخدمين
    canApprove: function (adminOrRole) {
      return Roles.hasAnyRole(adminOrRole, ["approver", "general_manager", "super_admin"]);
    },

    canDesign: function (adminOrRole) {
      return Roles.hasAnyRole(adminOrRole, ["designer", "general_manager", "super_admin"]);
    },

    canCreateAIDesign: function (adminOrRole) {
      return Roles.hasAnyRole(adminOrRole, ["page_manager", "designer", "approver", "general_manager", "super_admin"]);
    },

    canCreateContent: function (adminOrRole) {
      return Roles.hasAnyRole(adminOrRole, ["page_manager", "general_manager", "super_admin"]);
    },

    // اعتماد/رفض خطط ووكيل Media Buyer — مقصور على المدير العام/السوبر أدمن
    // بس (زي سياسة RLS "managers write media_buyer_plans/actions" بالظبط)
    canDeleteContractingEntity: function (adminOrRole) {
      return Roles.canModuleAction(adminOrRole,"contracting_entities","delete");
    },
    // تفعيل عقود الجهات واعتماد قوائم أسعارها — السوبر أدمن أو المدير المالي بس (المالك 2026-11-23)،
    // زي public.can_approve_contracts() في القاعدة. معتمد واحد كفاية.
    canApproveContracts: function (adminOrRole) {
      return Roles.hasAnyRole(adminOrRole, ["super_admin", "financial_manager"]);
    },

    canApproveMediaBuyer: function (adminOrRole) {
      return Roles.hasAnyRole(adminOrRole, ["general_manager", "super_admin"]);
    }
  };

  window.SSMPDRoles = Roles;
})();




