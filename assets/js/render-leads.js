/* SSMPD — قطاع إدارة الليدز والتواصل مع العملاء: شاشات داخلية (استقبال / خدمة عملاء /
   داشبورد الإدارة / الحجوزات الفعلية / أرشيف الليدز / رفع إكسيل جماعي) — كل عملية حساسة
   بتعدّي من Supabase Edge Functions (db.js). */
(function () {
  "use strict";
  var T = window.SSMPDToast;

  var STATUS_LABELS = {
    new: "جديد", in_progress: "قيد المتابعة", booked: "تم الحجز",
    booked_on_system: "تم الحجز على سيستم المركز", service_done: "تم إجراء الخدمة",
    interested_undecided: "مهتم لسه مقررش", rejected: "مرفوض",
    no_response: "لا يوجد رد", invalid_number: "رقم غير صحيح", missing_data: "ناقص بيانات"
  };
  var STATUS_PILL_CLASS = {
    new: "received", in_progress: "approval", booked: "approved",
    booked_on_system: "approved", service_done: "approved",
    interested_undecided: "approval", rejected: "revision",
    no_response: "draft", invalid_number: "revision", missing_data: "draft"
  };
  // الليدز اللي في مرحلة "شغالة" مع الاستقبال (بعد ما خدمة العملاء تخلص وقبل ما
  // الخدمة تتم فعلياً) — رفع فاتورة الخدمة متاح خلالها (نفس ALLOWED_STATUSES_FOR_INVOICE
  // في lead-invoice-upload Edge Function)
  var INVOICE_ALLOWED_STATUSES = ["booked", "booked_on_system", "service_done"];
  // طلب الفريق: إضافة "تليفون"/"عيادة" كمصدر استلام ليد بجانب واتساب/ماسنجر
  var SOURCE_LABELS = { whatsapp: "واتساب", messenger: "ماسنجر", instagram: "إنستجرام", facebook_form: "فورم فيسبوك", phone: "تليفون", clinic: "عيادة", doctor_referral: "تحويل من طبيب العيادة" };
  // تصنيف مصدر اهتمام الليد: طبيعي (وصل من نفسه) مقابل إعلان مدفوع — مختلف عن
  // "source" (قناة التواصل واتساب/ماسنجر/تليفون/عيادة)، وطلب الفريق عرضه بشكل
  // واضح بالداشبورد. ("طبيعي" هو المصطلح التسويقي الصحيح المقابل لـ organic)
  var ACQUISITION_LABELS = { organic: "حالة المركز", ad: "إعلان" };
  var SERVICE_LABELS = {
    checkup: "كشف", consultation: "استشارة", radiology: "أشعة", lab: "تحاليل", nursing: "تمريض",
    physiotherapy: "علاج طبيعي", treatment: "علاج", dental: "أسنان", speech_therapy: "تخاطب",
    psychiatry: "نفسية", cosmetic_laser: "ليزر تجميل", emergency: "طوارئ", other: "أخرى"
  };
  var PRIORITY_LABELS = { high: "عالية", medium: "متوسطة", normal: "عادية" };
  var RESULT_LABELS = { answered: "تم الرد", no_answer: "لا يوجد رد", busy: "مشغول", call_back_later: "اتصال لاحقاً", other: "أخرى" };
  // "booked"/"booked_on_system" بقوا حالات "لسه شغالة" (مش مغلقة) بعد إضافة خطوة
  // الاستقبال — الإقفال الفعلي بقى بس عند "تم إجراء الخدمة" أو أي حالة رفض/عدم رد
  var CLOSED_STATUSES = ["service_done", "rejected", "no_response", "invalid_number"];

  // Name taken from the customer's Facebook/Instagram profile (Messenger bot): small tag so reception confirms it on the call.
  function nameHtml(l) {
    return escapeHtml(l.customer_name) + (l.customer_name_source === 'facebook' ? ' <span title="الاسم من فيسبوك — أكده في المكالمة" style="font-size:10px;background:#EAF0FF;color:#0F369D;padding:1px 6px;border-radius:8px;white-space:nowrap;">من فيسبوك</span>' : '');
  }
  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");
  }
  function fmtDate(iso) {
    if (!iso) return "—";
    try { return new Date(iso).toLocaleString("en-US", { day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }); }
    catch (e) { return iso; }
  }
  function fmtDateOnly(iso) {
    if (!iso) return "—";
    try { return new Date(iso).toLocaleDateString("en-US", { day: "2-digit", month: "2-digit", year: "numeric" }); }
    catch (e) { return iso; }
  }
  function fmtNum(n) { return (n || 0).toLocaleString("en-US"); }

  var me = null; // window.SSMPDAuth.currentAdmin
  function isManager() { return !!(me && window.SSMPDRoles.hasAnyRole(me, ["general_manager", "super_admin"])); }
  function isReception() { return !!(me && (window.SSMPDRoles.hasRole(me, "reception") || isManager())); }
  function isCS() { return !!(me && (window.SSMPDRoles.hasRole(me, "customer_service") || isManager())); }
  // صلاحية حذف الليد: سوبر أدمن دايماً، أو أي مستخدم مفعّلة له can_delete_leads
  // صراحة من لوحة "المستخدمون والصلاحيات" (نفس نمط has_archive_access)
  // owner 2026-11-25 «الليدز تشوف كلها»: an active admin with «أرشيف الليدز» (has_leads_archive_access) sees and works ALL
  // leads (server: leads-* edge functions + RLS 20261125150000) — so «أرشيف الليدز», «الحجوزات الفعلية» and «تحويلات الأطباء» show too
  function hasLeadsGrant() { return !!(me && me.active !== false && me.has_leads_archive_access === true); }
  function canDeleteLead() { return !!(me && (window.SSMPDRoles.isSuperAdmin(me) || me.can_delete_leads)); }

  var SUB_SCREENS = [
    { key: "reception", label: "الاستقبال" },
    { key: "cs", label: "خدمة العملاء" },
    { key: "experience_ratings", label: "تقييمات العملاء" },
    { key: "dashboard", label: "داشبورد الإدارة" },
    { key: "booked", label: "الحجوزات الفعلية" },
    { key: "archive", label: "أرشيف الليدز" },
    { key: "referrals", label: "تحويلات الأطباء" },
    { key: "missing_data", label: "عملاء ناقصين بيانات" },
    { key: "bulk", label: "رفع ملف إكسيل" }
  ];

  var state = {
    subTab: null,
    employees: [], employeesLoaded: false,
    cs: { status: "", search: "", openOnly: false, page: 1, pageSize: 20 },
    archive: { status: "", search: "", bookedBy: "", page: 1, pageSize: 20 },
    referrals: { status: "", search: "", bookedBy: "", page: 1, pageSize: 20 },
    booked: { search: "", bookedBy: "", page: 1, pageSize: 20 },
    bulk: { rows: [], fileName: "", result: null },
    dashboard: { from: "", to: "" },
    experience_ratings: { from: "", to: "", searchTerm: "", searchResults: [] }
  };

  function visibleSubScreens() {
    return SUB_SCREENS.filter(function (s) {
      if (s.key === "reception") return isReception() || isCS(); // owner 2026-11-24: customer service gets the intake form without the reception role (leads-create already allows customer_service)
      if (s.key === "cs") return isCS();
      if (s.key === "experience_ratings") return isCS() || isManager();
      if (s.key === "bulk") return isReception();
      if (s.key === "dashboard") return isManager() || isCS();
      if (s.key === "missing_data") return isReception() || isCS() || isManager();
      if (s.key === "archive" || s.key === "booked" || s.key === "referrals") return isManager() || hasLeadsGrant();
      return isManager();
    });
  }

  function ensureEmployees(cb) {
    if (state.employeesLoaded) { cb(); return; }
    window.SSMPDDb.listEmployees().then(function (res) {
      state.employees = res.employees || [];
      state.employeesLoaded = true;
      cb();
    }).catch(function () { state.employees = []; state.employeesLoaded = true; cb(); });
  }
  function employeeName(id) {
    if (!id) return "—";
    var e = state.employees.filter(function (x) { return x.id === id; })[0];
    return e ? e.name : "—";
  }

  function render(container) {
    me = window.SSMPDAuth.currentAdmin;
    var subs = visibleSubScreens();
    if (!state.subTab || !subs.some(function (s) { return s.key === state.subTab; })) {
      if (isReception() && !isManager()) state.subTab = "reception";
      else if (isCS() && !isManager()) state.subTab = "cs";
      else if (hasLeadsGrant() && !isManager()) state.subTab = "archive";
      else state.subTab = subs[0] ? subs[0].key : "dashboard";
    }

    var oldTabs = container.querySelector(".tabs"), keepScroll = oldTabs ? oldTabs.scrollLeft : null;
    var html = '<div class="tabs ac-wraptabs" style="margin-bottom:16px;">' +
      subs.map(function (s) {
        return '<button class="tab-btn ' + (state.subTab === s.key ? "active" : "") + '" data-sub="' + s.key + '">' + s.label + '</button>';
      }).join("") + '</div>';
    html += '<div id="ld-sub-view"></div>';
    container.innerHTML = html;
    // شريط التابات بيتعاد بناؤه مع كل ضغطة — نحافظ على مكان السكرول ونظهر التاب النشط (وإلا بيقفز ويبان كأنه رجّعك لتاب تاني، خصوصاً على الموبايل)
    var newTabs = container.querySelector(".tabs");
    if (newTabs) {
      if (keepScroll != null) newTabs.scrollLeft = keepScroll;
      var activeBtn = newTabs.querySelector(".tab-btn.active");
      if (activeBtn && activeBtn.scrollIntoView) { try { activeBtn.scrollIntoView({ block: "nearest", inline: "nearest" }); } catch (e) {} }
    }

    container.querySelectorAll("[data-sub]").forEach(function (btn) {
      btn.onclick = function () {
        state.subTab = btn.getAttribute("data-sub");
        render(container);
      };
    });

    var subView = document.getElementById("ld-sub-view");
    ensureEmployees(function () {
      if (state.subTab === "reception") renderReceptionScreen(subView, container);
      else if (state.subTab === "cs") renderCsScreen(subView, container);
      else if (state.subTab === "experience_ratings") renderExperienceRatingsScreen(subView, container);
      else if (state.subTab === "dashboard") renderDashboardScreen(subView, container);
      else if (state.subTab === "booked") renderBookedScreen(subView, container);
      else if (state.subTab === "archive") renderArchiveScreen(subView, container);
      else if (state.subTab === "referrals") renderReferralsScreen(subView, container);
      else if (state.subTab === "missing_data") renderMissingDataScreen(subView, container);
      else renderBulkScreen(subView, container);
      if (window.SSMPDLeadFunnel) { if (state.subTab === "dashboard" || state.subTab === "cs") window.SSMPDLeadFunnel.mount(subView); else window.SSMPDLeadFunnel.unmount(); }
    });
  }

  // ============ ١) شاشة الاستقبال ============
  function newLeadFormHtml() {
    return "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B9%D9%85%D9%8A%D9%84-->اسم العميل</label><input id=\"nl-name\"></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%B1%D9%82%D9%85%20%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->رقم الهاتف</label><input id=\"nl-phone\" placeholder=\"01xxxxxxxxx\"></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B5%D8%AF%D8%B1-->المصدر</label><select id=\"nl-source\">" +
      Object.keys(SOURCE_LABELS).filter(function (k) { return k !== "doctor_referral"; }).map(function (k) { return '<option value="' + k + '">' + SOURCE_LABELS[k] + '</option>'; }).join("") + '</select></div>' +
      '<div class="field"><label>نص الرسالة (اختياري)</label><textarea id="nl-message" rows="2"></textarea></div>' +
      "<div class=\"field\"><label>الخدمة المهتم بيها (اختياري)</label><select id=\"nl-service\"><option value=\"\"> <!--ssmpd-i18n:%E2%80%94%20%D8%A8%D8%AF%D9%88%D9%86%20%E2%80%94-->— بدون —</option>" +
      Object.keys(SERVICE_LABELS).map(function (k) { return '<option value="' + k + '">' + SERVICE_LABELS[k] + '</option>'; }).join("") + '</select></div>' +
      "<div class=\"field\"><label>مصدر الاهتمام (اختياري)</label><select id=\"nl-acquisition\"><option value=\"\"> <!--ssmpd-i18n:%E2%80%94%20%D8%A8%D8%AF%D9%88%D9%86%20%E2%80%94-->— بدون —</option>" +
      Object.keys(ACQUISITION_LABELS).map(function (k) { return '<option value="' + k + '">' + ACQUISITION_LABELS[k] + '</option>'; }).join("") + '</select></div>' +
      '<div id="nl-dup-box"></div>';
  }

  function renderReceptionScreen(view, container) {
    var html = '<div class="section"><h3>استقبال رسالة جديدة</h3>' + newLeadFormHtml() +
      '<button class="btn" id="nl-save">حفظ الليد</button></div>' +
      "<div class=\"section\"><h3>آخر الليدز المُضافة</h3><div id=\"nl-recent\"><div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div></div></div>";
    view.innerHTML = html;

    function loadRecent() {
      window.SSMPDDb.listLeads({ page: 1, page_size: 10 }).then(function (res) {
        var leads = res.leads || [];
        var box = document.getElementById("nl-recent");
        if (!leads.length) { box.innerHTML = '<p style="font-size:12px;color:var(--c-muted);">مفيش ليدز لسه.</p>'; return; }
        box.innerHTML = "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D9%8A%D9%84-->العميل</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B5%D8%AF%D8%B1-->المصدر</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->تاريخ</th></tr></thead><tbody>" +
          leads.map(function (l) {
            return '<tr><td>' + nameHtml(l) + '</td><td>' + escapeHtml(l.phone_raw || l.phone_normalized || "—") + '</td>' +
              '<td>' + (SOURCE_LABELS[l.source] || l.source) + '</td>' +
              '<td><span class="status-pill ' + (STATUS_PILL_CLASS[l.current_status] || "draft") + '">' + (STATUS_LABELS[l.current_status] || l.current_status) + '</span></td>' +
              '<td style="font-size:11px;color:var(--c-muted);">' + fmtDate(l.created_at) + '</td></tr>';
          }).join("") + '</tbody></table>';
        if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(box, 'leads-reception');
      }).catch(function (e) { document.getElementById("nl-recent").innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; });
    }
    loadRecent();

    function submit(extra) {
      var payload = {
        customer_name: document.getElementById("nl-name").value.trim(),
        phone: document.getElementById("nl-phone").value.trim(),
        source: document.getElementById("nl-source").value,
        message_text: document.getElementById("nl-message").value.trim() || undefined,
        interested_service: document.getElementById("nl-service").value || undefined,
        acquisition_type: document.getElementById("nl-acquisition").value || undefined
      };
      if (extra) Object.keys(extra).forEach(function (k) { payload[k] = extra[k]; });
      if (!payload.customer_name) { T.show("اكتب اسم العميل", "error"); return; }
      if (!payload.phone) { T.show("اكتب رقم الهاتف", "error"); return; }

      window.SSMPDDb.createLead(payload).then(function (res) {
        if (res.linked_to) { T.show("اترتبطت الرسالة بالليد الموجود"); }
        else { T.show("اتضاف الليد بنجاح"); }
        document.getElementById("nl-name").value = "";
        document.getElementById("nl-phone").value = "";
        document.getElementById("nl-message").value = "";
        document.getElementById("nl-service").value = "";
        document.getElementById("nl-acquisition").value = "";
        document.getElementById("nl-dup-box").innerHTML = "";
        loadRecent();
      }).catch(function (e) {
        if (e.status === 409 && e.data && e.data.duplicate) {
          var dup = e.data.duplicate;
          document.getElementById("nl-dup-box").innerHTML =
            '<div class="err-msg">فيه ليد مفتوح بالفعل بنفس الرقم: <b>' + escapeHtml(dup.customer_name) + '</b> — ' +
            (STATUS_LABELS[dup.current_status] || dup.current_status) + '</div>' +
            '<div style="display:flex;gap:8px;margin-bottom:14px;">' +
            '<button class="btn ghost sm" id="nl-link">ربط الرسالة بالليد ده</button>' +
            '<button class="btn danger sm" id="nl-force">تجاهل وإنشاء ليد جديد</button></div>';
          document.getElementById("nl-link").onclick = function () { submit({ link_to_lead_id: dup.id }); };
          document.getElementById("nl-force").onclick = function () { submit({ confirm_duplicate: true }); };
        } else {
          T.show("خطأ: " + e.message, "error");
        }
      });
    }
    document.getElementById("nl-save").onclick = function () { submit(); };
  }

  // ============ ٢) شاشة خدمة العملاء ============
  function renderCsScreen(view, container) {
    view.innerHTML = "<div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
    var s = state.cs;
    window.SSMPDDb.listLeads({
      status: s.status || undefined, search: s.search || undefined,
      open_only: s.openOnly ? "true" : undefined, page: s.page, page_size: s.pageSize
    }).then(function (res) {
      var leads = res.leads || [];
      var total = res.total || 0;
      var totalPages = Math.max(1, Math.ceil(total / s.pageSize));

      var html = '<div class="section">';
      html += '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:14px;">' +
        '<input id="cs-search" placeholder="بحث بالاسم / الهاتف" value="' + escapeHtml(s.search) + '" style="flex:1;min-width:200px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
        "<select id=\"cs-status\"><option value=\"\"> <!--ssmpd-i18n:%D9%83%D9%84%20%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A7%D8%AA-->كل الحالات</option>" +
        Object.keys(STATUS_LABELS).map(function (k) { return '<option value="' + k + '" ' + (s.status === k ? "selected" : "") + '>' + STATUS_LABELS[k] + '</option>'; }).join("") +
        '</select>' +
        '<label style="font-size:12px;display:flex;align-items:center;gap:4px;"><input type="checkbox" id="cs-open-only" ' + (s.openOnly ? "checked" : "") + '> المفتوحة بس</label>' +
        "<button class=\"btn ghost sm\" id=\"cs-search-btn\"> <!--ssmpd-i18n:%D8%A8%D8%AD%D8%AB-->بحث</button></div>";

      if (!leads.length) {
        html += "<p style=\"color:var(--c-muted);font-size:13px;\"> <!--ssmpd-i18n:%D9%85%D9%81%D9%8A%D8%B4%20%D9%84%D9%8A%D8%AF%D8%B2%20%D9%85%D8%B7%D8%A7%D8%A8%D9%82%D8%A9.-->مفيش ليدز مطابقة.</p>";
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D9%8A%D9%84-->العميل</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B5%D8%AF%D8%B1-->المصدر</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th>معاد متابعة</th><th></th></tr></thead><tbody>";
        leads.forEach(function (l) {
          html += '<tr><td>' + nameHtml(l) + '</td><td>' + escapeHtml(l.phone_raw || l.phone_normalized || "—") + '</td>' +
            '<td>' + (SOURCE_LABELS[l.source] || l.source) + '</td>' +
            '<td><span class="status-pill ' + (STATUS_PILL_CLASS[l.current_status] || "draft") + '">' + (STATUS_LABELS[l.current_status] || l.current_status) + '</span></td>' +
            '<td style="font-size:11px;color:var(--c-muted);">' + (l.next_follow_up_date ? fmtDateOnly(l.next_follow_up_date) : "—") + '</td>' +
            '<td><button class="btn ghost sm" data-open="' + l.id + "\"> <!--ssmpd-i18n:%D9%81%D8%AA%D8%AD-->فتح</button></td></tr>";
        });
        html += '</tbody></table>';
        html += pagerHtml("cs", s.page, totalPages, total, "ليد");
      }
      html += '</div>';
      view.innerHTML = html;

      document.getElementById("cs-search-btn").onclick = function () {
        s.search = document.getElementById("cs-search").value.trim();
        s.status = document.getElementById("cs-status").value;
        s.openOnly = document.getElementById("cs-open-only").checked;
        s.page = 1; renderCsScreen(view, container);
      };
      document.getElementById("cs-search").onkeydown = function (e) { if (e.key === "Enter") document.getElementById("cs-search-btn").click(); };
      wirePager(view, "cs", s, totalPages, function () { renderCsScreen(view, container); });
      view.querySelectorAll("[data-open]").forEach(function (btn) {
        btn.onclick = function () { openLeadModal(view, container, btn.getAttribute("data-open"), function () { renderCsScreen(view, container); }); };
      });
      if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(view, 'leads-cs');
    }).catch(function (e) { view.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; });
  }

  function pagerHtml(prefix, page, totalPages, total, unitLabel) {
    return '<div style="display:flex;gap:8px;align-items:center;justify-content:center;margin-top:14px;">' +
      '<button class="btn ghost sm" id="' + prefix + '-prev" ' + (page <= 1 ? "disabled" : "") + "> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B3%D8%A7%D8%A8%D9%82-->السابق</button>" +
      '<span style="font-size:12px;color:var(--c-muted);">صفحة ' + page + ' من ' + totalPages + ' (' + fmtNum(total) + ' ' + unitLabel + ')</span>' +
      '<button class="btn ghost sm" id="' + prefix + '-next" ' + (page >= totalPages ? "disabled" : "") + "> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D9%84%D9%8A-->التالي</button></div>";
  }
  function wirePager(view, prefix, s, totalPages, rerender) {
    var prevBtn = document.getElementById(prefix + "-prev");
    var nextBtn = document.getElementById(prefix + "-next");
    if (prevBtn) prevBtn.onclick = function () { if (s.page > 1) { s.page--; rerender(); } };
    if (nextBtn) nextBtn.onclick = function () { if (s.page < totalPages) { s.page++; rerender(); } };
  }

  // ============ تقييمات العملاء (تقييم تجربة المريض) ============
  // نفس الفورم المستخدم في بروفايل المريض (window.SSMPDRenderPatients.openExperienceRatingFormModal)
  // بيتفتح من هنا كمان علشان نضمن نفس الأسئلة بالظبط زي ما طلب الفريق.
  function renderExperienceRatingsScreen(view, container) {
    var s = state.experience_ratings;
    view.innerHTML = "<div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
    window.SSMPDDb.listAllExperienceRatings({}).then(function (all) {
      var todayStr = new Date().toISOString().slice(0, 10);
      var todayRatings = all.filter(function (r) { return r.visit_date === todayStr; });
      var overallAvgs = all.map(function (r) { return window.SSMPDRenderPatients.experienceRatingAvg(r); }).filter(function (v) { return v != null; });
      var overallAvg = overallAvgs.length ? (overallAvgs.reduce(function (a, b) { return a + b; }, 0) / overallAvgs.length) : null;

      var html = '<div class="section"><h3>+ تقييم جديد</h3>' +
        '<p style="font-size:12px;color:var(--c-muted);margin-bottom:8px;">دوّر بالاسم / رقم الهاتف / كود المريض علشان تفتح فورم تقييم تجربته.</p>' +
        '<div style="display:flex;gap:8px;flex-wrap:wrap;">' +
        '<input id="er-search" placeholder="بحث عن مريض…" value="' + escapeHtml(s.searchTerm) + '" style="flex:1;min-width:200px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
        "<button class=\"btn sm\" id=\"er-search-btn\"> <!--ssmpd-i18n:%D8%A8%D8%AD%D8%AB-->بحث</button></div>" +
        '<div id="er-search-results" style="margin-top:10px;"></div></div>';

      html += '<div class="kpi-grid">' +
        '<div class="kpi-card"><div class="label">إجمالي التقييمات</div><div class="value">' + fmtNum(all.length) + '</div></div>' +
        '<div class="kpi-card"><div class="label">تقييمات اليوم</div><div class="value">' + fmtNum(todayRatings.length) + '</div></div>' +
        '<div class="kpi-card"><div class="label">متوسط الرضا العام</div><div class="value small">' + (overallAvg == null ? "—" : overallAvg.toFixed(1) + " / 5") + '</div></div>' +
        '</div>';

      html += '<div class="section"><h3>تقييمات اليوم (' + fmtNum(todayRatings.length) + ')</h3>' +
        experienceRatingsTableHtml(todayRatings, "مفيش تقييمات النهاردة لسه.") + '</div>';

      html += '<div class="section"><h3>أرشيف التقييمات الكامل</h3>' +
        '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:flex-end;margin-bottom:12px;">' +
        "<div class=\"field\" style=\"margin:0;\"><label> <!--ssmpd-i18n:%D9%85%D9%86%20%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->من تاريخ</label><input type=\"date\" id=\"er-from\" value=\"" + escapeHtml(s.from) + '"></div>' +
        "<div class=\"field\" style=\"margin:0;\"><label> <!--ssmpd-i18n:%D8%A5%D9%84%D9%89%20%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->إلى تاريخ</label><input type=\"date\" id=\"er-to\" value=\"" + escapeHtml(s.to) + '"></div>' +
        "<button class=\"btn ghost sm\" id=\"er-filter-apply\"> <!--ssmpd-i18n:%D8%AA%D8%B7%D8%A8%D9%8A%D9%82-->تطبيق</button>" +
        (s.from || s.to ? "<button class=\"btn ghost sm\" id=\"er-filter-clear\"> <!--ssmpd-i18n:%D9%85%D8%B3%D8%AD%20%D8%A7%D9%84%D9%81%D9%84%D8%AA%D8%B1-->مسح الفلتر</button>" : '') +
        '<span style="flex:1;"></span>' +
        '<button class="btn ghost sm" id="er-export-xlsx">⬇ تصدير إكسيل</button>' +
        '<button class="btn ghost sm" id="er-export-pdf">🖨 تصدير PDF</button>' +
        '</div>' +
        experienceRatingsTableHtml(all, "مفيش تقييمات مطابقة للفلتر.") + '</div>';

      view.innerHTML = html;

      document.getElementById("er-search-btn").onclick = function () { runExperienceRatingsSearch(view); };
      document.getElementById("er-search").onkeydown = function (e) { if (e.key === "Enter") runExperienceRatingsSearch(view); };
      if (s.searchResults.length) renderExperienceSearchResults(view);

      document.getElementById("er-filter-apply").onclick = function () {
        s.from = document.getElementById("er-from").value;
        s.to = document.getElementById("er-to").value;
        renderExperienceRatingsScreen(view, container);
      };
      var clearBtn = document.getElementById("er-filter-clear");
      if (clearBtn) clearBtn.onclick = function () { s.from = ""; s.to = ""; renderExperienceRatingsScreen(view, container); };
      document.getElementById("er-export-xlsx").onclick = function () { exportExperienceRatingsExcel(all); };
      document.getElementById("er-export-pdf").onclick = function () { exportExperienceRatingsPdf(all); };
      if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(view, 'leads-ratings');
    }).catch(function (e) { view.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; });
  }

  function experienceRatingsTableHtml(rows, emptyMsg) {
    if (!rows.length) return '<p style="font-size:13px;color:var(--c-muted);">' + emptyMsg + '</p>';
    var html = "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6-->المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</th><th>متوسط التقييم</th><th> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA-->ملاحظات</th></tr></thead><tbody>";
    rows.forEach(function (r) {
      var avg = window.SSMPDRenderPatients.experienceRatingAvg(r);
      var p = r.patients || {};
      html += '<tr><td>' + escapeHtml(p.full_name || "—") + '</td><td>' + escapeHtml(p.phone || "—") + '</td>' +
        '<td style="font-size:11px;color:var(--c-muted);">' + fmtDateOnly(r.visit_date) + '</td>' +
        '<td>' + (avg == null ? "—" : avg.toFixed(1) + " / 5") + '</td>' +
        '<td style="font-size:12px;">' + (r.comment ? escapeHtml(r.comment) : "—") + '</td></tr>';
    });
    html += '</tbody></table>';
    return html;
  }

  function runExperienceRatingsSearch(view) {
    var s = state.experience_ratings;
    var term = document.getElementById("er-search").value.trim();
    s.searchTerm = term;
    if (!term) { s.searchResults = []; renderExperienceSearchResults(view); return; }
    window.SSMPDDb.searchPatientsBasic(term).then(function (rows) {
      s.searchResults = rows || [];
      renderExperienceSearchResults(view);
    }).catch(function (e) { T.show("خطأ في البحث: " + e.message, "error"); });
  }

  function renderExperienceSearchResults(view) {
    var s = state.experience_ratings;
    var box = document.getElementById("er-search-results");
    if (!box) return;
    if (s.searchTerm && !s.searchResults.length) {
      box.innerHTML = "<p style=\"font-size:12px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D9%85%D9%81%D9%8A%D8%B4%20%D9%85%D8%B1%D8%B6%D9%89%20%D9%85%D8%B7%D8%A7%D8%A8%D9%82%D9%8A%D9%86.-->مفيش مرضى مطابقين.</p>";
      return;
    }
    box.innerHTML = s.searchResults.map(function (p) {
      return '<div style="display:flex;justify-content:space-between;align-items:center;padding:8px 10px;border:1px solid var(--c-border);border-radius:8px;margin-bottom:6px;">' +
        '<span>' + escapeHtml(p.full_name) + ' <span style="color:var(--c-muted);font-size:11px;">' + escapeHtml(p.phone || "") + '</span></span>' +
        '<button class="btn sm" data-er-open="' + p.id + '">+ تقييم</button></div>';
    }).join("");
    box.querySelectorAll("[data-er-open]").forEach(function (btn) {
      btn.onclick = function () {
        var p = s.searchResults.filter(function (x) { return x.id === btn.getAttribute("data-er-open"); })[0];
        if (!p) return;
        window.SSMPDRenderPatients.openExperienceRatingFormModal(p, function () { renderExperienceRatingsScreen(view, view.parentNode); });
      };
    });
  }

  function exportExperienceRatingsExcel(rows) {
    logExport("ratings_xlsx", (rows || []).length, {}).catch(function () {});
    if (typeof XLSX === "undefined") { T.show("مكتبة الإكسيل لسه مش متحمّلة — جرب ريفريش للصفحة", "error"); return; }
    var questions = window.SSMPDExperienceQuestions || [];
    var header = ["المريض", "الهاتف", "التاريخ"].concat(questions).concat(["المتوسط", "ملاحظات"]);
    var aoa = [header];
    rows.forEach(function (r) {
      var p = r.patients || {};
      var avg = window.SSMPDRenderPatients.experienceRatingAvg(r);
      var ratings = r.ratings || [];
      var row = [p.full_name || "—", p.phone || "—", r.visit_date || "—"];
      questions.forEach(function (q, i) { row.push(ratings[i] != null ? ratings[i] : "—"); });
      row.push(avg == null ? "—" : avg.toFixed(1));
      row.push(r.comment || "");
      aoa.push(row);
    });
    var wb = XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(aoa), "تقييمات العملاء");
    XLSX.writeFile(wb, "تقييمات_تجربة_المريض_" + new Date().toISOString().slice(0, 10) + ".xlsx");
  }

  function exportExperienceRatingsPdf(rows) {
    logExport("ratings_pdf", (rows || []).length, {}).catch(function () {});
    var win = window.open("", "_blank");
    if (!win) { T.show("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "error"); return; }
    var html = '<!doctype html><html><head><meta charset="utf-8"><title>تقييمات تجربة المريض</title>' +
      '<style>body{font-family:sans-serif;padding:24px;direction:rtl;}table{width:100%;border-collapse:collapse;margin:12px 0 24px;}' +
      'td,th{border:1px solid #ccc;padding:6px 10px;text-align:right;font-size:12px;}h1{font-size:20px;}</style></head><body>';
    html += '<h1>تقييمات تجربة المريض — مركز عيادات سونو التخصصية</h1>';
    html += '<p>تاريخ التقرير: ' + new Date().toLocaleDateString("ar-EG-u-nu-latn") + ' — إجمالي التقييمات: ' + rows.length + '</p>';
    html += "<table><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6-->المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</th><th>المتوسط</th><th> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA-->ملاحظات</th></tr>";
    rows.forEach(function (r) {
      var p = r.patients || {};
      var avg = window.SSMPDRenderPatients.experienceRatingAvg(r);
      html += '<tr><td>' + escapeHtml(p.full_name || "—") + '</td><td>' + escapeHtml(p.phone || "—") + '</td>' +
        '<td>' + fmtDateOnly(r.visit_date) + '</td><td>' + (avg == null ? "—" : avg.toFixed(1) + " / 5") + '</td>' +
        '<td>' + (r.comment ? escapeHtml(r.comment) : "—") + '</td></tr>';
    });
    html += '</table></body></html>';
    win.document.write(html);
    win.document.close();
    setTimeout(function () { win.print(); }, 500);
  }

  // «محتاجة متابعة عاجلة» — ONE definition shared by «داشبورد الإدارة» and the «أرشيف الليدز» tiles (owner 2026-11-24: the numbers must match):
  // leads still «جديد» (no contact attempt yet) older than the SLA hours in app_settings (default 24), from the same 50-row list the dashboard always used.
  function loadOverdueLeads() {
    return Promise.all([
      window.SSMPDDb.listLeads({ status: "new", page_size: 50 }),
      window.SSMPDDb.getAppSettings().catch(function () { return null; })
    ]).then(function (r) {
      var newLeads = (r[0] && r[0].leads) || [], slaHours = (r[1] && r[1].leads_sla_hours) || 24, slaMs = slaHours * 3600000, nowTs = Date.now();
      return { slaHours: slaHours, leads: newLeads.filter(function (l) { return l.created_at && (nowTs - new Date(l.created_at).getTime()) > slaMs; }) };
    });
  }
  // Start of today in Cairo as a UTC instant (Egypt has summer time, so the offset is read, not assumed).
  function cairoDayStartIso(now) {
    now = now || new Date();
    var parts = {}; new Intl.DateTimeFormat("en-US", { timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23" }).formatToParts(now).forEach(function (x) { parts[x.type] = x.value; });
    var wall = Date.UTC(+parts.year, +parts.month - 1, +parts.day, +parts.hour % 24, +parts.minute, +parts.second), offset = wall - Math.floor(now.getTime() / 1000) * 1000;
    return new Date(Date.UTC(+parts.year, +parts.month - 1, +parts.day) - offset).toISOString();
  }

  // ============ ٣) داشبورد الإدارة ============
  // ============ حركة الموظفين على الليدز (owner 2026-11-25 «اي حركة بيعملها عندنا تقرير منها») — managers only ============
  var ACTIVITY_LABELS = { status: "تغيير حالة", booking: "حجز", attempt: "محاولة / مكالمة", field_edit: "تعديل بيانات", assignment: "إسناد",
    invoice: "فاتورة", complete_missing_data: "إكمال بيانات ناقصة", delete: "حذف ليد", export: "تصدير" };
  var ACTIVITY_COLS = ["status", "booking", "attempt", "field_edit", "assignment", "invoice", "complete_missing_data", "delete", "export"];
  function fmtDateTime(iso) { try { return new Date(iso).toLocaleString("en-GB", { timeZone: "Africa/Cairo", day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }); } catch (e) { return iso || ""; } }
  function activityRpc(name, args) {
    var c = window.SSMPDDb && window.SSMPDDb.client;
    if (!c || typeof c.rpc !== "function") return Promise.reject(new Error("تعذر الاتصال"));
    return Promise.resolve().then(function () { return c.rpc(name, args); }).then(function (r) { if (r && r.error) throw new Error(r.error.message || "خطأ"); return r ? r.data : null; });
  }
  function renderActivityReport(box, d) {
    if (!box) return;
    box.innerHTML = '<h3>حركة الموظفين على الليدز</h3><p class="loading">بيحمّل…</p>';
    activityRpc("leads_activity_report", { p_from: d.from || null, p_to: d.to || null }).then(function (res) {
      if (!box.isConnected) return;
      var rows = (res && res.rows) || [];
      var html = '<h3>حركة الموظفين على الليدز</h3><p style="font-size:12px;color:var(--c-muted);margin:0 0 8px;">كل حركة على أي ليد بتتسجّل باسم اللي عملها ووقتها' +
        (d.from || d.to ? "" : " — آخر 30 يوم (غيّر الفترة من فوق)") + '. دوس «تفاصيل» عشان تشوف حركات الموظف واحدة واحدة.</p>';
      if (!rows.length) { box.innerHTML = html + '<p style="font-size:13px;color:var(--c-muted);">مفيش حركة في الفترة دي.</p>'; return; }
      html += '<div style="overflow:auto"><table class="simple" data-activity-table><thead><tr><th>الموظف</th>' + ACTIVITY_COLS.map(function (k) { return "<th>" + ACTIVITY_LABELS[k] + "</th>"; }).join("") +
        '<th>الإجمالي</th><th>آخر حركة</th><th></th></tr></thead><tbody>' +
        rows.map(function (r) {
          return '<tr data-activity-row="' + escapeHtml(r.admin_id || "") + '"><td>' + escapeHtml(r.name) + (r.has_grant ? ' <span class="tag" title="عنده صلاحية أرشيف الليدز">أرشيف الليدز</span>' : "") + "</td>" +
            ACTIVITY_COLS.map(function (k) { return "<td>" + fmtNum(r[k]) + "</td>"; }).join("") + "<td><b>" + fmtNum(r.total) + "</b></td><td>" + escapeHtml(fmtDateTime(r.last_at)) + "</td>" +
            '<td>' + (r.admin_id ? '<button class="btn ghost sm" data-activity-open="' + escapeHtml(r.admin_id) + '" data-activity-name="' + escapeHtml(r.name) + '">تفاصيل</button>' : "") + "</td></tr>";
        }).join("") + "</tbody></table></div>";
      box.innerHTML = html;
      box.querySelectorAll("[data-activity-open]").forEach(function (b) {
        b.onclick = function () { openActivityFeed(b.getAttribute("data-activity-open"), b.getAttribute("data-activity-name"), d); };
      });
    }).catch(function (e) { if (box.isConnected) box.innerHTML = '<h3>حركة الموظفين على الليدز</h3><div class="err-msg">خطأ: ' + escapeHtml(e.message) + "</div>"; });
  }
  function openActivityFeed(adminId, name, d) {
    var bd = document.createElement("div"); bd.className = "modal-backdrop"; bd.setAttribute("data-activity-feed", "");
    bd.innerHTML = '<div class="modal" style="max-width:860px;"><h3>حركات ' + escapeHtml(name) + '</h3><div data-activity-feed-body><p class="loading">بيحمّل…</p></div>' +
      '<div style="text-align:left;margin-top:10px;"><button class="btn ghost sm" data-activity-close>قفل</button></div></div>';
    document.body.appendChild(bd);
    bd.onclick = function (e) { if (e.target === bd || e.target.closest("[data-activity-close]")) bd.remove(); };
    activityRpc("leads_activity_feed", { p_admin: adminId, p_from: d.from || null, p_to: d.to || null, p_limit: 300 }).then(function (list) {
      var body = bd.querySelector("[data-activity-feed-body]"); list = list || [];
      body.innerHTML = !list.length ? '<p style="color:var(--c-muted);">مفيش حركات.</p>' : '<div style="max-height:60vh;overflow:auto"><table class="simple"><thead><tr><th>الوقت</th><th>الحركة</th><th>العميل</th><th>التفاصيل</th></tr></thead><tbody>' +
        list.map(function (x) { return "<tr><td>" + escapeHtml(fmtDateTime(x.at)) + "</td><td>" + escapeHtml(ACTIVITY_LABELS[x.action] || x.action) + "</td><td>" + escapeHtml(x.customer_name || (x.action === "delete" || x.action === "export" ? "—" : "ليد اتحذف")) + "</td><td>" + escapeHtml(x.detail || "") + "</td></tr>"; }).join("") +
        "</tbody></table></div>";
    }).catch(function (e) { bd.querySelector("[data-activity-feed-body]").innerHTML = '<div class="err-msg">خطأ: ' + escapeHtml(e.message) + "</div>"; });
  }

  function renderDashboardScreen(view, container) {
    var d = state.dashboard;
    view.innerHTML = '<div class="section" style="display:flex;gap:8px;flex-wrap:wrap;align-items:flex-end;margin-bottom:14px;">' +
      "<div class=\"field\" style=\"margin:0;\"><label> <!--ssmpd-i18n:%D9%85%D9%86%20%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->من تاريخ</label><input type=\"date\" id=\"ld-dash-from\" value=\"" + escapeHtml(d.from) + '"></div>' +
      "<div class=\"field\" style=\"margin:0;\"><label> <!--ssmpd-i18n:%D8%A5%D9%84%D9%89%20%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->إلى تاريخ</label><input type=\"date\" id=\"ld-dash-to\" value=\"" + escapeHtml(d.to) + '"></div>' +
      "<button class=\"btn sm\" id=\"ld-dash-apply\"> <!--ssmpd-i18n:%D8%AA%D8%B7%D8%A8%D9%8A%D9%82-->تطبيق</button>" +
      (d.from || d.to ? "<button class=\"btn ghost sm\" id=\"ld-dash-clear\"> <!--ssmpd-i18n:%D9%85%D8%B3%D8%AD%20%D8%A7%D9%84%D9%81%D9%84%D8%AA%D8%B1-->مسح الفلتر</button>" : '') +
      '<span style="font-size:11px;color:var(--c-muted);">الفلتر بيأثر على: توزيع الحالة، تصنيف عضوي/إعلان، والدخل. أما "مفتوحة/مغلقة/تم الحجز" فبتفضل الحالة اللحظية دايماً.</span>' +
      "</div><div id=\"ld-dash-body\"><div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div></div>" + (isManager() ? '<div id="ld-activity" class="section"></div>' : "");

    document.getElementById("ld-dash-apply").onclick = function () {
      d.from = document.getElementById("ld-dash-from").value;
      d.to = document.getElementById("ld-dash-to").value;
      renderDashboardScreen(view, container);
    };
    var clearBtn = document.getElementById("ld-dash-clear");
    if (clearBtn) clearBtn.onclick = function () { d.from = ""; d.to = ""; renderDashboardScreen(view, container); };

    if (isManager()) renderActivityReport(document.getElementById("ld-activity"), d);
    var body = document.getElementById("ld-dash-body");
    Promise.all([
      window.SSMPDDb.getLeadsStats({ from: d.from, to: d.to }),
      loadOverdueLeads()
    ]).then(function (results) {
      var res = results[0];
      var slaHours = results[1].slaHours;
      var overdueLeads = results[1].leads;

      var html = '<div style="text-align:left;margin-bottom:10px;">' +
        '<button class="btn ghost sm" id="ld-export-xlsx">⬇ تصدير إكسيل</button> ' +
        '<button class="btn ghost sm" id="ld-export-pdf">🖨 تصدير PDF</button></div>';

      // تنبيه SLA: ليدز جديدة (لسه من غير أي محاولة تواصل — الحالة بترقّي
      // تلقائياً من "جديد" لـ"قيد المتابعة" عند أول محاولة) من غير رد
      // لأكتر من ٢٤ ساعة.
      if (overdueLeads.length) {
        html += '<div class="section" style="border-inline-start:3px solid var(--c-negative);">' +
          '<h3 style="color:var(--c-negative);">⚠ ليدز محتاجة متابعة عاجلة (' + overdueLeads.length + ')</h3>' +
          '<p style="font-size:12px;color:var(--c-muted);margin-bottom:8px;">جديدة من غير أي رد لأكتر من ' + slaHours + ' ساعة:</p>' +
          '<ul style="margin:0;padding-inline-start:18px;font-size:13px;">' +
          overdueLeads.map(function (l) { return '<li>' + (l.id ? '<button type="button" class="ld-urgent-open" data-ld-urgent="' + escapeHtml(l.id) + '" title="افتح الليد">' + escapeHtml(l.customer_name || l.phone_raw || "—") + '</button>' : escapeHtml(l.customer_name || l.phone_raw || "—")) + '</li>'; }).join("") +
          '</ul></div>';
      }

      // «فصل الأرقام المالية» (2026-12-01): the server sends income figures only to money roles; otherwise counts only
      var M = hasMoney(res);
      html += '<div class="kpi-grid">' +
        "<div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D9%84%D9%8A%D8%AF%D8%B2%20%D9%85%D9%81%D8%AA%D9%88%D8%AD%D8%A9-->ليدز مفتوحة</div><div class=\"value\">" + fmtNum(res.open) + '</div></div>' +
        "<div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D9%84%D9%8A%D8%AF%D8%B2%20%D9%85%D8%BA%D9%84%D9%82%D8%A9-->ليدز مغلقة</div><div class=\"value\">" + fmtNum(res.closed) + '</div></div>' +
        "<div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D8%AA%D9%85%20%D8%A7%D9%84%D8%AD%D8%AC%D8%B2-->تم الحجز</div><div class=\"value small\">" + fmtNum(res.booked) + '</div></div>' +
        (M ? "<div class=\"kpi-card\"><div class=\"label\">فواتير مسجّلة يدويًا</div><div class=\"value small\">" + fmtNum(res.total_income) + ' ج.م</div></div>'
           : '<div class="kpi-card" data-ld-money-hidden><div class="label">عدد الفواتير المسجّلة يدويًا</div><div class="value small">' + fmtNum(res.invoices_count) + '</div></div>') +
        '</div>';
      // «إيرادات العملاء المحتملين» أوتوماتيك من تحصيل الاستقبال (2026-11-29) — للمدير العام ومدير النظام فقط
      if (isManager() && window.SSMPDLeadRevenue) html += '<div id="ld-revenue" data-ld-revenue></div>';

      // تصنيف مصدر الليدز: عضوي مقابل إعلان — عرض بارز زي ما طلب الفريق
      var acq = res.by_acquisition_type || {};
      var acqTotal = (acq.organic || 0) + (acq.ad || 0) + (acq.unknown || 0);
      html += '<div class="kpi-grid" style="margin-top:10px;">' +
        '<div class="kpi-card"><div class="label">' + ACQUISITION_LABELS.organic + '</div><div class="value">' + fmtNum(acq.organic || 0) +
        (acqTotal ? ' <span style="font-size:12px;color:var(--c-muted);">(' + Math.round((acq.organic || 0) / acqTotal * 100) + '%)</span>' : '') + '</div></div>' +
        '<div class="kpi-card"><div class="label">' + ACQUISITION_LABELS.ad + '</div><div class="value">' + fmtNum(acq.ad || 0) +
        (acqTotal ? ' <span style="font-size:12px;color:var(--c-muted);">(' + Math.round((acq.ad || 0) / acqTotal * 100) + '%)</span>' : '') + '</div></div>' +
        '<div class="kpi-card"><div class="label">غير مصنّف</div><div class="value small">' + fmtNum(acq.unknown || 0) + '</div></div>' +
        '</div>';

      html += "<div class=\"section\"><h3> <!--ssmpd-i18n:%D8%AA%D9%88%D8%B2%D9%8A%D8%B9%20%D8%AD%D8%B3%D8%A8%20%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->توزيع حسب الحالة</h3>";
      var byStatus = res.by_status || {};
      var keys = Object.keys(STATUS_LABELS);
      html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D8%AF%D8%AF-->العدد</th></tr></thead><tbody>";
      keys.forEach(function (k) {
        html += '<tr><td><span class="status-pill ' + (STATUS_PILL_CLASS[k] || "draft") + '">' + STATUS_LABELS[k] + '</span></td><td>' + fmtNum(byStatus[k] || 0) + '</td></tr>';
      });
      html += '</tbody></table></div>';

      // الدخل من فواتير الليدز مجمّع حسب الموظف اللي أنهى الحجز (booked_by)
      html += '<div class="section"><h3>' + (M ? 'الدخل' : 'الفواتير') + ' حسب الموظف المسؤول عن إتمام الحجز</h3>';
      var byEmp = res.income_by_employee || [];
      if (!byEmp.length) {
        html += '<p style="font-size:13px;color:var(--c-muted);">مفيش فواتير مرفوعة ' + (d.from || d.to ? "في الفترة دي" : "لسه") + '.</p>';
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%88%D8%B8%D9%81-->الموظف</th><th> <!--ssmpd-i18n:%D8%B9%D8%AF%D8%AF%20%D8%A7%D9%84%D9%81%D9%88%D8%A7%D8%AA%D9%8A%D8%B1-->عدد الفواتير</th>" + (M ? '<th> <!--ssmpd-i18n:%D8%A5%D8%AC%D9%85%D8%A7%D9%84%D9%8A%20%D8%A7%D9%84%D8%AF%D8%AE%D9%84-->إجمالي الدخل</th>' : '') + "</tr></thead><tbody>";
        byEmp.forEach(function (e) {
          html += '<tr><td>' + escapeHtml(e.employee_name) + '</td><td>' + fmtNum(e.invoices_count) + '</td>' + (M ? '<td>' + fmtNum(e.total) + ' ج.م</td>' : '') + '</tr>';
        });
        html += '</tbody></table>';
      }
      html += '</div>';

      // الدخل نفسه مجمّع حسب "القسم المطلوب" (requested_department) بدل الموظف
      html += M ? "<div class=\"section\"><h3> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AF%D8%AE%D9%84%20%D8%AD%D8%B3%D8%A8%20%D8%A7%D9%84%D9%82%D8%B3%D9%85-->الدخل حسب القسم</h3>" : '<div class="section"><h3>الفواتير حسب القسم</h3>';
      var byDept = res.income_by_department || [];
      if (!byDept.length) {
        html += '<p style="font-size:13px;color:var(--c-muted);">مفيش فواتير مرفوعة ' + (d.from || d.to ? "في الفترة دي" : "لسه") + '.</p>';
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%82%D8%B3%D9%85-->القسم</th><th> <!--ssmpd-i18n:%D8%B9%D8%AF%D8%AF%20%D8%A7%D9%84%D9%81%D9%88%D8%A7%D8%AA%D9%8A%D8%B1-->عدد الفواتير</th>" + (M ? '<th> <!--ssmpd-i18n:%D8%A5%D8%AC%D9%85%D8%A7%D9%84%D9%8A%20%D8%A7%D9%84%D8%AF%D8%AE%D9%84-->إجمالي الدخل</th>' : '') + "</tr></thead><tbody>";
        byDept.forEach(function (r) {
          html += '<tr><td>' + escapeHtml(r.department) + '</td><td>' + fmtNum(r.invoices_count) + '</td>' + (M ? '<td>' + fmtNum(r.total) + ' ج.م</td>' : '') + '</tr>';
        });
        html += '</tbody></table>';
      }
      html += '</div>';

      body.innerHTML = html;
      // 2026-12-02: each name in «ليدز محتاجة متابعة عاجلة» opens its lead (same window as the urgent popup's «فتح»)
      body.querySelectorAll("[data-ld-urgent]").forEach(function (b) { b.onclick = function () { openLeadModal(view, container, b.getAttribute("data-ld-urgent"), function () { renderDashboardScreen(view, container); }); }; });
      var revBox = document.getElementById("ld-revenue");
      if (revBox) window.SSMPDLeadRevenue.mount(revBox, { from: d.from, to: d.to, manual: res.total_income });
      document.getElementById("ld-export-xlsx").onclick = function () { exportDashboardExcel(res, d); };
      document.getElementById("ld-export-pdf").onclick = function () { exportDashboardPdf(res, d); };
      if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(body, 'leads-dashboard');
    }).catch(function (e) { body.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; });
  }

  // «فصل الأرقام المالية» (owner 2026-12-01): leads-list?stats=1 carries income figures only for super / GM / financial manager /
  // accountant; for anyone else it sends money_hidden and the screens/exports show invoice counts only
  function hasMoney(res) { return !!res && !res.money_hidden && res.total_income != null; }

  // ---------- تصدير داشبورد الليدز: إكسيل (SheetJS) أو PDF (نافذة طباعة) ----------
  function exportDashboardExcel(res, d) {
    logExport("dashboard_xlsx", 0, { from: (d && d.from) || "", to: (d && d.to) || "" }).catch(function () {});
    if (typeof XLSX === "undefined") { T.show("مكتبة الإكسيل لسه مش متحمّلة — جرب ريفريش للصفحة", "error"); return; }
    var wb = XLSX.utils.book_new();
    var acq = res.by_acquisition_type || {}, M = hasMoney(res);
    var summary = [
      ["المؤشر", "القيمة"],
      ["ليدز مفتوحة", res.open || 0],
      ["ليدز مغلقة", res.closed || 0],
      ["تم الحجز", res.booked || 0],
      M ? ["فواتير مسجّلة يدويًا", res.total_income || 0] : ["عدد الفواتير المسجّلة يدويًا", res.invoices_count || 0],
      [ACQUISITION_LABELS.organic, acq.organic || 0],
      [ACQUISITION_LABELS.ad, acq.ad || 0],
      ["غير مصنّف", acq.unknown || 0]
    ];
    XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(summary), "ملخص");

    var statusRows = [["الحالة", "العدد"]];
    Object.keys(STATUS_LABELS).forEach(function (k) { statusRows.push([STATUS_LABELS[k], (res.by_status || {})[k] || 0]); });
    XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(statusRows), "توزيع الحالة");

    var empRows = [M ? ["الموظف", "عدد الفواتير", "إجمالي الدخل"] : ["الموظف", "عدد الفواتير"]];
    (res.income_by_employee || []).forEach(function (e) { empRows.push(M ? [e.employee_name, e.invoices_count, e.total] : [e.employee_name, e.invoices_count]); });
    XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(empRows), M ? "الدخل حسب الموظف" : "الفواتير حسب الموظف");

    var deptRows = [M ? ["القسم", "عدد الفواتير", "إجمالي الدخل"] : ["القسم", "عدد الفواتير"]];
    (res.income_by_department || []).forEach(function (r) { deptRows.push(M ? [r.department, r.invoices_count, r.total] : [r.department, r.invoices_count]); });
    XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(deptRows), M ? "الدخل حسب القسم" : "الفواتير حسب القسم");

    var revSheet = isManager() && window.SSMPDLeadRevenue && window.SSMPDLeadRevenue.sheet();
    if (revSheet) XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(revSheet), "إيرادات العملاء المحتملين");

    var fname = "تقرير_الليدز" + (d.from || d.to ? "_" + (d.from || "") + "_" + (d.to || "") : "") + ".xlsx";
    XLSX.writeFile(wb, fname);
  }

  function exportDashboardPdf(res, d) {
    logExport("dashboard_pdf", 0, { from: (d && d.from) || "", to: (d && d.to) || "" }).catch(function () {});
    var win = window.open("", "_blank");
    if (!win) { T.show("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "error"); return; }
    var acq = res.by_acquisition_type || {}, M = hasMoney(res);
    var html = '<!doctype html><html><head><meta charset="utf-8"><title>تقرير الليدز</title>' +
      '<style>body{font-family:sans-serif;padding:24px;direction:rtl;}table{width:100%;border-collapse:collapse;margin:12px 0 24px;}' +
      'td,th{border:1px solid #ccc;padding:6px 10px;text-align:right;font-size:13px;}h1{font-size:20px;}h2{font-size:15px;margin-top:20px;}</style></head><body>';
    html += '<h1>تقرير داشبورد الليدز — مركز عيادات سونو التخصصية</h1>';
    html += '<p>تاريخ التقرير: ' + new Date().toLocaleDateString("ar-EG-u-nu-latn") + (d.from || d.to ? ' — الفترة: ' + (d.from || "—") + ' إلى ' + (d.to || "—") : '') + '</p>';
    html += "<table><tr><td> <!--ssmpd-i18n:%D9%84%D9%8A%D8%AF%D8%B2%20%D9%85%D9%81%D8%AA%D9%88%D8%AD%D8%A9-->ليدز مفتوحة</td><td>" + (res.open || 0) + '</td></tr>' +
      "<tr><td> <!--ssmpd-i18n:%D9%84%D9%8A%D8%AF%D8%B2%20%D9%85%D8%BA%D9%84%D9%82%D8%A9-->ليدز مغلقة</td><td>" + (res.closed || 0) + '</td></tr>' +
      "<tr><td> <!--ssmpd-i18n:%D8%AA%D9%85%20%D8%A7%D9%84%D8%AD%D8%AC%D8%B2-->تم الحجز</td><td>" + (res.booked || 0) + '</td></tr>' +
      (M ? "<tr><td>فواتير مسجّلة يدويًا</td><td>" + (res.total_income || 0) + ' ج.م</td></tr>' : '<tr><td>عدد الفواتير المسجّلة يدويًا</td><td>' + (res.invoices_count || 0) + '</td></tr>') +
      '<tr><td>' + ACQUISITION_LABELS.organic + '</td><td>' + (acq.organic || 0) + '</td></tr>' +
      '<tr><td>' + ACQUISITION_LABELS.ad + '</td><td>' + (acq.ad || 0) + '</td></tr></table>';

    html += "<h2> <!--ssmpd-i18n:%D8%AA%D9%88%D8%B2%D9%8A%D8%B9%20%D8%AD%D8%B3%D8%A8%20%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->توزيع حسب الحالة</h2><table><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D8%AF%D8%AF-->العدد</th></tr>";
    Object.keys(STATUS_LABELS).forEach(function (k) { html += '<tr><td>' + STATUS_LABELS[k] + '</td><td>' + ((res.by_status || {})[k] || 0) + '</td></tr>'; });
    html += '</table>';

    html += "<h2>" + (M ? "الدخل" : "الفواتير") + " حسب الموظف</h2><table><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%88%D8%B8%D9%81-->الموظف</th><th> <!--ssmpd-i18n:%D8%B9%D8%AF%D8%AF%20%D8%A7%D9%84%D9%81%D9%88%D8%A7%D8%AA%D9%8A%D8%B1-->عدد الفواتير</th>" + (M ? '<th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D8%AC%D9%85%D8%A7%D9%84%D9%8A%20(%D8%AC.%D9%85)-->الإجمالي (ج.م)</th>' : '') + "</tr>";
    (res.income_by_employee || []).forEach(function (e) { html += '<tr><td>' + escapeHtml(e.employee_name) + '</td><td>' + e.invoices_count + '</td>' + (M ? '<td>' + e.total + '</td>' : '') + '</tr>'; });
    html += '</table>';

    html += (M ? "<h2> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AF%D8%AE%D9%84%20%D8%AD%D8%B3%D8%A8%20%D8%A7%D9%84%D9%82%D8%B3%D9%85-->الدخل حسب القسم</h2>" : "<h2>الفواتير حسب القسم</h2>") + "<table><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%82%D8%B3%D9%85-->القسم</th><th> <!--ssmpd-i18n:%D8%B9%D8%AF%D8%AF%20%D8%A7%D9%84%D9%81%D9%88%D8%A7%D8%AA%D9%8A%D8%B1-->عدد الفواتير</th>" + (M ? '<th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D8%AC%D9%85%D8%A7%D9%84%D9%8A%20(%D8%AC.%D9%85)-->الإجمالي (ج.م)</th>' : '') + "</tr>";
    (res.income_by_department || []).forEach(function (r) { html += '<tr><td>' + escapeHtml(r.department) + '</td><td>' + r.invoices_count + '</td>' + (M ? '<td>' + r.total + '</td>' : '') + '</tr>'; });
    html += '</table></body></html>';

    win.document.write(html);
    win.document.close();
    setTimeout(function () { win.print(); }, 500);
  }

  // ============ ٤) الحجوزات الفعلية ============
  function renderBookedScreen(view, container) {
    view.innerHTML = "<div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
    var s = state.booked;
    window.SSMPDDb.listLeads({
      status: "booked", search: s.search || undefined, booked_by: s.bookedBy || undefined,
      page: s.page, page_size: s.pageSize
    }).then(function (res) {
      var leads = res.leads || [];
      var total = res.total || 0;
      var totalPages = Math.max(1, Math.ceil(total / s.pageSize));

      var html = '<div class="section">';
      html += '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:14px;">' +
        '<input id="bk-search" placeholder="بحث بالاسم / الهاتف" value="' + escapeHtml(s.search) + '" style="flex:1;min-width:200px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
        "<select id=\"bk-employee\"><option value=\"\"> <!--ssmpd-i18n:%D9%83%D9%84%20%D8%A7%D9%84%D9%85%D9%88%D8%B8%D9%81%D9%8A%D9%86-->كل الموظفين</option>" +
        state.employees.map(function (e) { return '<option value="' + e.id + '" ' + (s.bookedBy === e.id ? "selected" : "") + '>' + escapeHtml(e.name) + '</option>'; }).join("") +
        '</select>' +
        "<button class=\"btn ghost sm\" id=\"bk-search-btn\"> <!--ssmpd-i18n:%D8%A8%D8%AD%D8%AB-->بحث</button></div>";

      if (!leads.length) {
        html += "<p style=\"color:var(--c-muted);font-size:13px;\"> <!--ssmpd-i18n:%D9%85%D9%81%D9%8A%D8%B4%20%D8%AD%D8%AC%D9%88%D8%B2%D8%A7%D8%AA%20%D9%85%D8%B7%D8%A7%D8%A8%D9%82%D8%A9.-->مفيش حجوزات مطابقة.</p>";
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D9%8A%D9%84-->العميل</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th>رقم الحجز</th><th> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%AD%D8%AC%D8%B2-->تاريخ الحجز</th><th>أنهى الحجز</th><th></th></tr></thead><tbody>";
        leads.forEach(function (l) {
          html += '<tr><td>' + nameHtml(l) + '</td><td>' + escapeHtml(l.phone_raw || l.phone_normalized || "—") + '</td>' +
            '<td>' + escapeHtml(l.booking_reference || "—") + '</td>' +
            '<td style="font-size:11px;color:var(--c-muted);">' + fmtDateOnly(l.booking_date) + '</td>' +
            '<td style="font-size:11px;">' + escapeHtml(employeeName(l.booked_by)) + '</td>' +
            '<td><button class="btn ghost sm" data-open="' + l.id + "\"> <!--ssmpd-i18n:%D9%81%D8%AA%D8%AD-->فتح</button></td></tr>";
        });
        html += '</tbody></table>';
        html += pagerHtml("bk", s.page, totalPages, total, "حجز");
      }
      html += '</div>';
      view.innerHTML = html;

      document.getElementById("bk-search-btn").onclick = function () {
        s.search = document.getElementById("bk-search").value.trim();
        s.bookedBy = document.getElementById("bk-employee").value;
        s.page = 1; renderBookedScreen(view, container);
      };
      document.getElementById("bk-search").onkeydown = function (e) { if (e.key === "Enter") document.getElementById("bk-search-btn").click(); };
      wirePager(view, "bk", s, totalPages, function () { renderBookedScreen(view, container); });
      view.querySelectorAll("[data-open]").forEach(function (btn) {
        btn.onclick = function () { openLeadModal(view, container, btn.getAttribute("data-open"), function () { renderBookedScreen(view, container); }); };
      });
      if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(view, 'leads-booked');
    }).catch(function (e) { view.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; });
  }

  // ليدز بتتسجل لوحدها (واتساب/ماسنجر/انستجرام/فورم فيسبوك) مالهاش موظف مسجّل: نكتب «تسجيل آلي» بدل «بدون مسجل».
  var AUTO_SOURCES = { whatsapp: 1, messenger: 1, instagram: 1, facebook_form: 1 };
  function registrarName(id, source) {
    if (!id) return AUTO_SOURCES[source] ? 'تسجيل آلي' : 'بدون مسجل';
    var person = (state.archiveRegistrars || state.employees).filter(function (e) { return e.id === id; })[0];
    return person ? person.name : 'حساب غير متاح (' + String(id).slice(0, 8) + ')';
  }
  function loadArchiveRegistrationStats(view, container, s, force) {
    var panel = view.querySelector('#ar-registration-stats');
    window.SSMPDDb.getLeadRegistrationStats({ date_from: s.dateFrom, date_to: s.dateTo }, state.employees, force).then(function (stats) {
      if (!view.isConnected || view.querySelector('#ar-registration-stats') !== panel) return;
      state.archiveRegistrars = stats.registrars;
      var select = view.querySelector('#ar-employee');
      if (select) {
        select.innerHTML = "<option value=\"\"> <!--ssmpd-i18n:%D9%83%D9%84%20%D8%A7%D9%84%D9%85%D9%88%D8%B8%D9%81%D9%8A%D9%86%20(%D9%85%D8%B3%D8%AC%D9%84%20%D8%A7%D9%84%D9%84%D9%8A%D8%AF)-->كل الموظفين (مسجل الليد)</option>" + stats.employees.map(function (e) {
          var id = e.employee_id || '__unrecorded__';
          return '<option value="' + escapeHtml(id) + '">' + escapeHtml(e.employee_name) + ' (' + fmtNum(e.count) + ')</option>';
        }).join('') + (stats.employees.some(function (e) { return !e.employee_id; }) ? '' : '<option value="__unrecorded__">تسجيل آلي / بدون مسجل (0)</option>');
        select.value = s.bookedBy;
      }
      view.querySelectorAll('[data-registrar]').forEach(function (cell) { cell.textContent = registrarName(cell.getAttribute('data-registrar'), cell.getAttribute('data-source')); });
      var period = s.dateFrom || s.dateTo ? 'الفترة ' + (s.dateFrom || 'البداية') + ' — ' + (s.dateTo || 'اليوم') : 'كل الفترات';
      // Owner 2026-11-24 («طبقه», mockup docs/ui-references/mockups/leads-archive-tiles.html): the staff table became one tile; three more tiles
      // (new today / open / urgent follow-up) sit next to it, and every tile opens its details in a popup.
      var L = function (ar) { return window.SSMPDI18n && window.SSMPDI18n.textHtml ? window.SSMPDI18n.textHtml(ar) : escapeHtml(ar); };
      var empTable;
      if (!stats.employees.length) empTable = '<p>لا توجد تسجيلات في هذه الفترة.</p>';
      else {
        empTable = '<p style="font-size:12px;color:var(--c-muted);margin-top:0;">كل ليد يُحسب مرة واحدة لمسجله، سواء إدخال يدوي أو رفع إكسيل. المؤشرات تشمل كل الحالات؛ فلتر الموظف والبحث يغيّران القائمة فقط.</p>';
        empTable += "<div style=\"overflow-x:auto;\"><table class=\"simple\"><thead><tr><th>" + L('الموظف') + "</th><th>الليدز المسجلة</th><th>نسبته من الإجمالي</th><th>آخر تسجيل</th><th></th></tr></thead><tbody>";
        stats.employees.forEach(function (e) {
          empTable += '<tr><td>' + escapeHtml(e.employee_name) + (e.employee_id && !e.active ? '<small style="display:block;color:var(--c-muted);">حساب غير نشط</small>' : '') + '</td><td>' + fmtNum(e.count) + '</td><td style="min-width:130px;">' + e.percentage.toFixed(1) + '%<div style="height:5px;background:var(--c-border);border-radius:9px;margin-top:4px;"><div style="height:100%;width:' + Math.max(1, e.percentage) + '%;background:var(--c-primary);border-radius:9px;"></div></div></td><td style="font-size:11px;color:var(--c-muted);">' + fmtDate(e.last_registered_at) + '</td><td><button class="btn ghost sm" data-registrar-filter="' + escapeHtml(e.employee_id || '__unrecorded__') + '">عرض الليدز</button></td></tr>';
        });
        empTable += '</tbody></table></div>';
      }
      var ICONS = {
        emp: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c.8-3.5 3.4-5.5 6.5-5.5s5.7 2 6.5 5.5"/><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18 14.8c1.9.7 3.1 2.5 3.5 5.2"/></svg>',
        today: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3.5" y="5" width="17" height="15" rx="3"/><path d="M8 3v4M16 3v4M3.5 10h17M12 13v4M10 15h4"/></svg>',
        open: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 6h16M4 12h16M4 18h10"/></svg>',
        urgent: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3 2.5 20h19z"/><path d="M12 10v4M12 17h.01"/></svg>'
      };
      var tile = function (k, value, label) { return '<button type="button" class="la-tile la-' + k + '" data-la-tile="' + k + '"><i>' + ICONS[k] + '</i><span class="la-txt"><b data-la-count="' + k + '">' + value + '</b><span>' + L(label) + '</span></span><em aria-hidden="true">‹</em></button>'; };
      var html = '<div class="la-head"><div><h3 style="margin:0;">' + L('ملخص الليدز') + '</h3><p style="font-size:12px;color:var(--c-muted);margin:4px 0 0;">' + escapeHtml(period) + ' · دوس على أي مربع يفتح التفاصيل</p></div><button class="btn ghost sm" id="ar-refresh-stats">' + L('تحديث') + '</button></div>' +
        '<div class="la-tiles">' + tile('emp', fmtNum(stats.total), 'تسجيل الليدز حسب الموظف') + tile('today', '…', 'ليدز جديدة النهارده') + tile('open', '…', 'ليدز مفتوحة') + tile('urgent', '…', 'محتاجة متابعة عاجلة') + '</div>';
      panel.innerHTML = html;
      panel.querySelector('#ar-refresh-stats').onclick = function () { renderArchiveScreen(view, container, true); };

      // live figures — same sources as «داشبورد الإدارة»
      var live = { today: null, open: null, urgent: null };
      var setCount = function (k, v) { var b = panel.querySelector('[data-la-count="' + k + '"]'); if (b) b.textContent = v; };
      window.SSMPDDb.listLeads({ date_from: cairoDayStartIso(), page_size: 50 }).then(function (r) { live.today = r || { leads: [], total: 0 }; setCount('today', fmtNum(live.today.total || 0)); }).catch(function () { setCount('today', '—'); });
      window.SSMPDDb.getLeadsStats({}).then(function (r) { live.open = (r && r.open) || 0; setCount('open', fmtNum(live.open)); }).catch(function () { setCount('open', '—'); });
      loadOverdueLeads().then(function (r) { live.urgent = r; setCount('urgent', fmtNum(r.leads.length)); }).catch(function () { setCount('urgent', '—'); });

      var leadRows = function (list, late) {
        if (!list.length) return '<p class="la-empty">مفيش ليدز هنا دلوقتي.</p>';
        return '<div class="la-list">' + list.map(function (l) {
          var hours = late && l.created_at ? Math.floor((Date.now() - new Date(l.created_at).getTime()) / 3600000) : 0;
          return '<div class="la-row"><div class="la-nm"><b>' + nameHtml(l) + '</b><small><span dir="ltr">' + escapeHtml(l.phone_raw || l.phone_normalized || '—') + '</span> · ' + fmtDate(l.created_at) + '</small></div>' +
            (late ? '<span class="status-pill revision">متأخر ' + hours + ' س</span>' : '<span class="status-pill ' + (STATUS_PILL_CLASS[l.current_status] || 'draft') + '">' + (STATUS_LABELS[l.current_status] || escapeHtml(l.current_status)) + '</span>') +
            '<button type="button" class="btn ghost sm" data-la-open="' + escapeHtml(l.id) + '">' + L('فتح') + '</button></div>';
        }).join('') + '</div>';
      };
      var more = function (shown, total) { return total > shown ? '<p class="la-empty">معروض أحدث ' + fmtNum(shown) + ' من ' + fmtNum(total) + ' — الباقي في قائمة الأرشيف تحت.</p>' : ''; };
      var popup = function (title, sub, body) {
        var old = document.querySelector('[data-la-popup]'); if (old) old.remove();
        var bd = document.createElement('div'); bd.className = 'modal-backdrop'; bd.setAttribute('data-la-popup', '1');
        bd.innerHTML = '<div class="modal la-pop" role="dialog" aria-modal="true" aria-label="' + escapeHtml(title) + '"><button type="button" class="la-x" data-la-close aria-label="إغلاق"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6 6 18"/></svg></button><header class="la-ph"><h3>' + escapeHtml(title) + '</h3><small>' + escapeHtml(sub) + '</small></header><div data-la-body>' + body + '</div></div>';
        document.body.appendChild(bd);
        var close = function () { bd.remove(); document.removeEventListener('keydown', onKey); };
        var onKey = function (e) { if (e.key === 'Escape') close(); };
        document.addEventListener('keydown', onKey);
        bd.onclick = function (e) {
          if (e.target === bd || e.target.closest('[data-la-close]')) { close(); return; }
          var o = e.target.closest('[data-la-open]');
          if (o) { close(); openLeadModal(view, container, o.getAttribute('data-la-open'), function () { renderArchiveScreen(view, container, true); }); return; }
          var f = e.target.closest('[data-registrar-filter]');
          if (f) { close(); s.bookedBy = f.getAttribute('data-registrar-filter'); s.search = ''; s.status = ''; s.page = 1; renderArchiveScreen(view, container); }
        };
        var x = bd.querySelector('[data-la-close]'); if (x) x.focus();
        return bd;
      };
      var waitMsg = '<p class="la-empty">لسه بيحمّل… جرّب تاني بعد ثانية.</p>';
      panel.querySelectorAll('[data-la-tile]').forEach(function (b) {
        b.onclick = function () {
          var k = b.getAttribute('data-la-tile');
          if (k === 'emp') { popup('تسجيل الليدز حسب الموظف', period + ' · إجمالي التسجيلات ' + fmtNum(stats.total), empTable); return; }
          if (k === 'today') { popup('ليدز جديدة النهارده', 'اتسجلت النهارده من 12:00 ص لحد دلوقتي' + (live.today ? ' · ' + fmtNum(live.today.total || 0) : ''), live.today ? leadRows(live.today.leads || [], false) + more((live.today.leads || []).length, live.today.total || 0) : waitMsg); return; }
          if (k === 'urgent') { popup('محتاجة متابعة عاجلة', live.urgent ? 'جديدة من غير أي رد لأكتر من ' + live.urgent.slaHours + ' ساعة · ' + fmtNum(live.urgent.leads.length) : '', live.urgent ? '<p class="la-hint">نفس قائمة التنبيه في «داشبورد الإدارة». أول محاولة تواصل بتشيل الليد من هنا تلقائياً.</p>' + leadRows(live.urgent.leads, true) : waitMsg); return; }
          var pop = popup('ليدز مفتوحة', 'نفس رقم «داشبورد الإدارة»' + (live.open != null ? ' · ' + fmtNum(live.open) : ''), '<p class="loading">بيحمّل…</p>');
          window.SSMPDDb.listLeads({ open_only: true, page_size: 50 }).then(function (r) {
            var body = pop.querySelector('[data-la-body]'); if (!body) return;
            body.innerHTML = leadRows((r && r.leads) || [], false) + more(((r && r.leads) || []).length, (r && r.total) || 0);
          }).catch(function (e) { var body = pop.querySelector('[data-la-body]'); if (body) body.innerHTML = '<p class="err-msg">تعذر التحميل: ' + escapeHtml(e.message) + '</p>'; });
        };
      });
    }).catch(function (error) {
      if (!view.isConnected || view.querySelector('#ar-registration-stats') !== panel) return;
      panel.innerHTML = "<h3> <!--ssmpd-i18n:%D8%AA%D8%B3%D8%AC%D9%8A%D9%84%20%D8%A7%D9%84%D9%84%D9%8A%D8%AF%D8%B2%20%D8%AD%D8%B3%D8%A8%20%D8%A7%D9%84%D9%85%D9%88%D8%B8%D9%81-->تسجيل الليدز حسب الموظف</h3><p class=\"err-msg\">تعذر تحميل المؤشرات: " + escapeHtml(error.message) + '</p><button class="btn ghost sm" id="ar-refresh-stats">إعادة المحاولة</button>';
      panel.querySelector('#ar-refresh-stats').onclick = function () { renderArchiveScreen(view, container, true); };
    });
  }

  // ============ ٥) أرشيف الليدز ============
  function renderArchiveScreen(view, container, forceStats) {
    view.innerHTML = "<div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
    var s = state.archive, request = state.archiveRequest = (state.archiveRequest || 0) + 1;
    window.SSMPDDb.listLeadArchive({
      status: s.status || undefined, search: s.search || undefined, received_by: s.bookedBy || undefined,
      date_from: s.dateFrom || undefined, date_to: s.dateTo || undefined,
      page: s.page, page_size: s.pageSize
    }).then(function (res) {
      if (state.archiveRequest !== request || !view.isConnected) return;
      var leads = res.leads || [];
      var total = res.total || 0;
      var totalPages = Math.max(1, Math.ceil(total / s.pageSize));

      var html = '<div id="ar-registration-stats" class="section"><p class="loading">جارٍ حساب تسجيلات الموظفين…</p></div><div class="section">';
      html += '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:14px;">' +
        '<input id="ar-search" placeholder="بحث بالاسم / الهاتف" value="' + escapeHtml(s.search) + '" style="flex:1;min-width:200px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
        "<select id=\"ar-status\"><option value=\"\"> <!--ssmpd-i18n:%D9%83%D9%84%20%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A7%D8%AA-->كل الحالات</option>" +
        Object.keys(STATUS_LABELS).map(function (k) { return '<option value="' + k + '" ' + (s.status === k ? "selected" : "") + '>' + STATUS_LABELS[k] + '</option>'; }).join("") +
        '</select>' +
        "<select id=\"ar-employee\"><option value=\"\"> <!--ssmpd-i18n:%D9%83%D9%84%20%D8%A7%D9%84%D9%85%D9%88%D8%B8%D9%81%D9%8A%D9%86%20(%D9%85%D8%B3%D8%AC%D9%84%20%D8%A7%D9%84%D9%84%D9%8A%D8%AF)-->كل الموظفين (مسجل الليد)</option>" +
        (state.archiveRegistrars || state.employees).map(function (e) { return '<option value="' + e.id + '" ' + (s.bookedBy === e.id ? "selected" : "") + '>' + escapeHtml(e.name) + '</option>'; }).join("") +
        '<option value="__unrecorded__" ' + (s.bookedBy === '__unrecorded__' ? 'selected' : '') + '>تسجيل آلي / بدون مسجل</option></select>' +
        "<label style=\"font-size:11px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D9%85%D9%86-->من <input type=\"date\" id=\"ar-date-from\" value=\"" + escapeHtml(s.dateFrom || "") + '" style="padding:6px 8px;border-radius:8px;border:1px solid var(--c-border);"></label>' +
        "<label style=\"font-size:11px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D8%A5%D9%84%D9%89-->إلى <input type=\"date\" id=\"ar-date-to\" value=\"" + escapeHtml(s.dateTo || "") + '" style="padding:6px 8px;border-radius:8px;border:1px solid var(--c-border);"></label>' +
        "<button class=\"btn ghost sm\" id=\"ar-search-btn\"> <!--ssmpd-i18n:%D8%A8%D8%AD%D8%AB-->بحث</button>" +
        (s.dateFrom || s.dateTo ? '<button class="btn ghost sm" id="ar-date-clear">✕ مسح الفترة</button>' : '') +
        '<button class="btn ghost sm" id="ar-export-xlsx">⬇ تصدير إكسيل (' + total + ')</button></div>';

      if (!leads.length) {
        html += "<p style=\"color:var(--c-muted);font-size:13px;\"> <!--ssmpd-i18n:%D9%85%D9%81%D9%8A%D8%B4%20%D9%84%D9%8A%D8%AF%D8%B2%20%D9%85%D8%B7%D8%A7%D8%A8%D9%82%D8%A9.-->مفيش ليدز مطابقة.</p>";
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D9%8A%D9%84-->العميل</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B5%D8%AF%D8%B1-->المصدر</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th>مسجل الليد</th><th> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->تاريخ الإضافة</th><th></th></tr></thead><tbody>";
        leads.forEach(function (l) {
          html += '<tr><td>' + nameHtml(l) + '</td><td>' + escapeHtml(l.phone_raw || l.phone_normalized || "—") + '</td>' +
            '<td>' + (SOURCE_LABELS[l.source] || l.source) + '</td>' +
            '<td><span class="status-pill ' + (STATUS_PILL_CLASS[l.current_status] || "draft") + '">' + (STATUS_LABELS[l.current_status] || l.current_status) + '</span></td>' +
            '<td data-registrar="' + escapeHtml(l.received_by || '') + '" data-source="' + escapeHtml(l.source || '') + '">' + escapeHtml(registrarName(l.received_by, l.source)) + '</td>' +
            '<td style="font-size:11px;color:var(--c-muted);">' + fmtDate(l.created_at) + '</td>' +
            '<td><button class="btn ghost sm" data-open="' + l.id + "\"> <!--ssmpd-i18n:%D9%81%D8%AA%D8%AD-->فتح</button></td></tr>";
        });
        html += '</tbody></table>';
        html += pagerHtml("ar", s.page, totalPages, total, "ليد");
      }
      html += '</div>';
      view.innerHTML = html;
      loadArchiveRegistrationStats(view, container, s, forceStats);

      var arApplyFilters = function () {
        s.search = document.getElementById("ar-search").value.trim();
        s.status = document.getElementById("ar-status").value;
        s.bookedBy = document.getElementById("ar-employee").value;
        s.dateFrom = document.getElementById("ar-date-from").value;
        s.dateTo = document.getElementById("ar-date-to").value;
        s.page = 1; renderArchiveScreen(view, container);
      };
      document.getElementById("ar-search-btn").onclick = arApplyFilters;
      document.getElementById("ar-search").onkeydown = function (e) { if (e.key === "Enter") arApplyFilters(); };
      // تطبيق فوري لأي فلتر (دروب داون/تاريخ) بمجرد اختياره، من غير الحاجة لدوس "بحث"
      document.getElementById("ar-status").onchange = arApplyFilters;
      document.getElementById("ar-employee").onchange = arApplyFilters;
      document.getElementById("ar-date-from").onchange = arApplyFilters;
      document.getElementById("ar-date-to").onchange = arApplyFilters;
      var dateClearBtn = document.getElementById("ar-date-clear");
      if (dateClearBtn) dateClearBtn.onclick = function () { s.dateFrom = ""; s.dateTo = ""; s.page = 1; renderArchiveScreen(view, container); };
      wirePager(view, "ar", s, totalPages, function () { renderArchiveScreen(view, container); });
      view.querySelectorAll("[data-open]").forEach(function (btn) {
        btn.onclick = function () { openLeadModal(view, container, btn.getAttribute("data-open"), function () { renderArchiveScreen(view, container); }); };
      });
      if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(view, 'leads-archive');
      var exportBtn = document.getElementById("ar-export-xlsx");
      if (exportBtn) exportBtn.onclick = function () {
        exportBtn.disabled = true; exportBtn.textContent = "بيجهّز…";
        exportLeadsArchiveExcel({ status: s.status || undefined, search: s.search || undefined, received_by: s.bookedBy || undefined, date_from: s.dateFrom || undefined, date_to: s.dateTo || undefined }, total)
          .then(function () { exportBtn.disabled = false; exportBtn.textContent = "⬇ تصدير إكسيل (" + total + ")"; })
          .catch(function (e) { T.show("خطأ: " + e.message, "error"); exportBtn.disabled = false; exportBtn.textContent = "⬇ تصدير إكسيل (" + total + ")"; });
      };
    }).catch(function (e) { if (state.archiveRequest !== request || !view.isConnected) return; view.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; });
  }

  // owner 2026-11-25: every leads export is logged with who + when (public.log_leads_export, 20261125150000) BEFORE the file is written
  function logExport(kind, rows, filters) {
    var c = window.SSMPDDb && window.SSMPDDb.client;
    if (!c || typeof c.rpc !== "function") return Promise.reject(new Error("تعذر تسجيل التصدير"));
    return Promise.resolve(c.rpc("log_leads_export", { p_kind: kind, p_rows: rows || 0, p_filters: filters || {} })).then(function (r) {
      if (r && r.error) throw new Error("تعذر تسجيل التصدير: " + (r.error.message || ""));
    });
  }
  // ---------- تصدير كل الليدز المطابقة لفلتر أرشيف الليدز (بيدور على كل الصفحات، ٥٠ في المرة) ----------
  function exportLeadsArchiveExcel(filters, total) {
    if (typeof XLSX === "undefined") { T.show("مكتبة الإكسيل لسه مش متحمّلة — جرب ريفريش للصفحة", "error"); return Promise.reject(new Error("XLSX غير متاحة")); }
    var pageSize = 50;
    var totalPages = Math.max(1, Math.ceil((total || 0) / pageSize));
    var pagePromises = [];
    for (var p = 1; p <= totalPages; p++) {
      pagePromises.push(window.SSMPDDb.listLeadArchive(Object.assign({}, filters, { page: p, page_size: pageSize })));
    }
    return Promise.all(pagePromises).then(function (results) {
      var allLeads = [];
      results.forEach(function (r) { allLeads = allLeads.concat(r.leads || []); });
      var rows = [["العميل", "الهاتف", "المصدر", "الحالة", "مسجل الليد", "تاريخ الإضافة", "رقم الحجز"]];
      allLeads.forEach(function (l) {
        rows.push([
          l.customer_name, l.phone_raw || l.phone_normalized || "", (SOURCE_LABELS[l.source] || l.source),
          (STATUS_LABELS[l.current_status] || l.current_status), registrarName(l.received_by, l.source), fmtDate(l.created_at), l.booking_reference || ""
        ]);
      });
      return logExport("archive", allLeads.length, filters).then(function () {
        var wb = XLSX.utils.book_new();
        XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(rows), "أرشيف الليدز");
        XLSX.writeFile(wb, "أرشيف_الليدز_" + new Date().toISOString().slice(0, 10) + ".xlsx");
      });
    });
  }

  // ============ تحويلات الأطباء (نفس تصميم أرشيف الليدز، مفلترة على
  //              مصدر "تحويل من طبيب العيادة" بس) ============
  function renderReferralsScreen(view, container) {
    view.innerHTML = "<div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
    var s = state.referrals;
    window.SSMPDDb.listLeads({
      status: s.status || undefined, search: s.search || undefined, source: "doctor_referral",
      assigned_to: s.bookedBy || undefined, page: s.page, page_size: s.pageSize
    }).then(function (res) {
      var leads = res.leads || [];
      var total = res.total || 0;
      var totalPages = Math.max(1, Math.ceil(total / s.pageSize));

      var html = '<div class="section">';
      html += '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:14px;">' +
        '<input id="rf-search" placeholder="بحث بالاسم / الهاتف" value="' + escapeHtml(s.search) + '" style="flex:1;min-width:200px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
        "<select id=\"rf-status\"><option value=\"\"> <!--ssmpd-i18n:%D9%83%D9%84%20%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A7%D8%AA-->كل الحالات</option>" +
        Object.keys(STATUS_LABELS).map(function (k) { return '<option value="' + k + '" ' + (s.status === k ? "selected" : "") + '>' + STATUS_LABELS[k] + '</option>'; }).join("") +
        '</select>' +
        '<select id="rf-employee"><option value="">كل الموظفين (آخر رد)</option>' +
        state.employees.map(function (e) { return '<option value="' + e.id + '" ' + (s.bookedBy === e.id ? "selected" : "") + '>' + escapeHtml(e.name) + '</option>'; }).join("") +
        '</select>' +
        "<button class=\"btn ghost sm\" id=\"rf-search-btn\"> <!--ssmpd-i18n:%D8%A8%D8%AD%D8%AB-->بحث</button></div>";

      if (!leads.length) {
        html += '<p style="color:var(--c-muted);font-size:13px;">مفيش تحويلات مطابقة.</p>';
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D9%8A%D9%84-->العميل</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th>تاريخ التحويل</th><th></th></tr></thead><tbody>";
        leads.forEach(function (l) {
          html += '<tr><td>' + nameHtml(l) + '</td><td>' + escapeHtml(l.phone_raw || l.phone_normalized || "—") + '</td>' +
            '<td><span class="status-pill ' + (STATUS_PILL_CLASS[l.current_status] || "draft") + '">' + (STATUS_LABELS[l.current_status] || l.current_status) + '</span></td>' +
            '<td style="font-size:11px;color:var(--c-muted);">' + fmtDate(l.created_at) + '</td>' +
            '<td><button class="btn ghost sm" data-open="' + l.id + "\"> <!--ssmpd-i18n:%D9%81%D8%AA%D8%AD-->فتح</button></td></tr>";
        });
        html += '</tbody></table>';
        html += pagerHtml("rf", s.page, totalPages, total, "تحويلة");
      }
      html += '</div>';
      view.innerHTML = html;

      document.getElementById("rf-search-btn").onclick = function () {
        s.search = document.getElementById("rf-search").value.trim();
        s.status = document.getElementById("rf-status").value;
        s.bookedBy = document.getElementById("rf-employee").value;
        s.page = 1; renderReferralsScreen(view, container);
      };
      document.getElementById("rf-search").onkeydown = function (e) { if (e.key === "Enter") document.getElementById("rf-search-btn").click(); };
      wirePager(view, "rf", s, totalPages, function () { renderReferralsScreen(view, container); });
      view.querySelectorAll("[data-open]").forEach(function (btn) {
        btn.onclick = function () { openLeadModal(view, container, btn.getAttribute("data-open"), function () { renderReferralsScreen(view, container); }); };
      });
      if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(view, 'leads-referrals');
    }).catch(function (e) { view.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; });
  }

  // ============ ٦) عملاء ناقصين بيانات (اسم أو تليفون ناقص وقت رفع الإكسيل) ============
  function renderMissingDataScreen(view, container) {
    view.innerHTML = "<div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
    var dayAgo = new Date(Date.now() - 24 * 3600 * 1000).toISOString();
    Promise.all([
      window.SSMPDDb.listLeads({ status: "missing_data", page_size: 50 }),
      window.SSMPDDb.listLeads({ completed_missing_data: 1, page_size: 1 })
    ]).then(function (res) {
      var pending = res[0].leads || [];
      var pendingTotal = res[0].total || 0;
      var completedTotal = res[1].total || 0;
      var newCount = pending.filter(function (l) { return l.created_at >= dayAgo; }).length;

      var html = '<div class="section"><h3>مؤشرات عملاء ناقصين بيانات</h3><div class="kpi-grid">';
      html += '<div class="kpi-card"><div class="label">عملاء جدد (آخر ٢٤ ساعة)</div><div class="value">' + newCount + '</div></div>';
      html += '<div class="kpi-card"><div class="label">إجمالي العملاء</div><div class="value">' + (pendingTotal + completedTotal) + '</div></div>';
      html += '<div class="kpi-card"><div class="label">تم استكمال بياناتهم</div><div class="value">' + completedTotal + '</div></div>';
      html += '<div class="kpi-card"><div class="label">لسه محتاجين استكمال</div><div class="value">' + pendingTotal + '</div></div>';
      html += '</div></div>';

      html += '<div class="section"><h3>قائمة الانتظار</h3>';
      if (!pending.length) {
        html += '<p style="color:var(--c-muted);font-size:13px;">مفيش عملاء ناقصين بيانات حالياً.</p>';
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B5%D8%AF%D8%B1-->المصدر</th><th> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->تاريخ الإضافة</th><th></th></tr></thead><tbody>";
        pending.forEach(function (l) {
          html += '<tr><td>' + nameHtml(l) + '</td><td>' + escapeHtml(l.phone_raw || l.phone_normalized || "—") + '</td>' +
            '<td>' + (SOURCE_LABELS[l.source] || l.source) + '</td>' +
            '<td style="font-size:11px;color:var(--c-muted);">' + fmtDate(l.created_at) + '</td>' +
            '<td><button class="btn ghost sm" data-complete="' + l.id + '">استكمال بيانات</button></td></tr>';
        });
        html += '</tbody></table>';
      }
      html += '</div>';
      view.innerHTML = html;

      view.querySelectorAll("[data-complete]").forEach(function (btn) {
        btn.onclick = function () {
          var id = btn.getAttribute("data-complete");
          var l = pending.filter(function (x) { return x.id === id; })[0];
          openCompleteMissingDataModal(l, function () { renderMissingDataScreen(view, container); });
        };
      });
      if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(view, 'leads-missing');
    }).catch(function (e) { view.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; });
  }

  function openCompleteMissingDataModal(lead, onSaved) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal" style="max-width:400px;"><div class="modal-head"><h3>استكمال بيانات العميل</h3>' +
      '<button class="modal-close">×</button></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B9%D9%85%D9%8A%D9%84-->اسم العميل</label><input id=\"cmd-name\" value=\"" + escapeHtml(lead.customer_name === "بدون اسم" ? "" : lead.customer_name) + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%B1%D9%82%D9%85%20%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->رقم الهاتف</label><input id=\"cmd-phone\" placeholder=\"01xxxxxxxxx\" value=\"" + escapeHtml(lead.phone_raw || "") + '"></div>' +
      "<div style=\"text-align:left;\"><button class=\"btn\" id=\"cmd-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div></div>";
    document.body.appendChild(backdrop);
    backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
    backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };

    document.getElementById("cmd-save").onclick = function () {
      var name = document.getElementById("cmd-name").value.trim();
      var phone = document.getElementById("cmd-phone").value.trim();
      if (!name) { T.show("اكتب اسم العميل", "error"); return; }
      if (!phone) { T.show("اكتب رقم الهاتف", "error"); return; }
      window.SSMPDDb.completeMissingDataLead(lead.id, name, phone).then(function () {
        T.show("اتحفظت بيانات العميل");
        backdrop.remove();
        onSaved();
      }).catch(function (e) { T.show("خطأ: " + e.message, "error"); });
    };
  }

  // ============ ٧) رفع ملف إكسيل جماعي ============
  function renderBulkScreen(view, container) {
    var html = '<div class="section"><h3>رفع مجموعة ليدز من ملف إكسيل</h3>' +
      '<p style="font-size:12px;color:var(--c-muted);margin-bottom:12px;">الأعمدة المتوقعة: اسم العميل، رقم الهاتف، المصدر (واتساب/ماسنجر)، الخدمة (اختياري)، ملاحظات (اختياري). أول صف لازم يكون عناوين الأعمدة.</p>' +
      '<div class="ac-drop"><input type="file" id="bk-file" accept=".xlsx,.xls,.csv"></div>' +
      '<div id="bk-preview" style="margin-top:14px;"></div></div>';
    view.innerHTML = html;

    document.getElementById("bk-file").onchange = function (e) {
      var file = e.target.files[0];
      if (!file) return;
      if (typeof XLSX === "undefined") {
        T.show("مكتبة قراءة الإكسيل لسه مش متحمّلة — جرب تعمل ريفريش للصفحة", "error");
        return;
      }
      var reader = new FileReader();
      reader.onload = function (ev) {
        try {
          var wb = XLSX.read(ev.target.result, { type: "array" });
          var sheet = wb.Sheets[wb.SheetNames[0]];
          var rows = XLSX.utils.sheet_to_json(sheet, { defval: "" });
          state.bulk.rows = rows;
          state.bulk.fileName = file.name;
          state.bulk.result = null;
          renderPreview();
        } catch (err) {
          T.show("تعذّر قراءة الملف: " + err.message, "error");
        }
      };
      reader.readAsArrayBuffer(file);
    };

    function renderPreview() {
      var box = document.getElementById("bk-preview");
      var rows = state.bulk.rows;
      if (!rows.length) { box.innerHTML = ""; return; }
      var cols = Object.keys(rows[0]);
      var html2 = '<p style="font-size:12px;">' + escapeHtml(state.bulk.fileName) + ' — ' + fmtNum(rows.length) + ' صف</p>';
      html2 += '<div class="section" style="max-height:260px;overflow:auto;"><table class="simple"><thead><tr>' +
        cols.map(function (c) { return '<th>' + escapeHtml(c) + '</th>'; }).join("") + '</tr></thead><tbody>' +
        rows.slice(0, 30).map(function (r) {
          return '<tr>' + cols.map(function (c) { return '<td>' + escapeHtml(r[c]) + '</td>'; }).join("") + '</tr>';
        }).join("") + '</tbody></table></div>';
      if (rows.length > 30) html2 += '<p style="font-size:11px;color:var(--c-muted);">وعرض أول ٣٠ صف بس — كل الصفوف هتترفع فعلياً.</p>';
      html2 += '<button class="btn" id="bk-submit" style="margin-top:10px;">رفع الكل (' + fmtNum(rows.length) + ' ليد)</button>';
      html2 += '<div id="bk-result" style="margin-top:14px;"></div>';
      box.innerHTML = html2;

      document.getElementById("bk-submit").onclick = function () {
        var btn = document.getElementById("bk-submit");
        btn.disabled = true; btn.textContent = "بيرفع…";
        window.SSMPDDb.bulkCreateLeads(rows).then(function (res) {
          var meBulk = window.SSMPDAuth.currentAdmin;
          window.SSMPDDb.logUsageActivity(meBulk.id, "رفع إكسيل ليدز جماعي", state.bulk.fileName + " (" + fmtNum(res.created_count) + " ليد)").catch(function () {});
          state.bulk.result = res;
          var resBox = document.getElementById("bk-result");
          var html3 = "<div class=\"section\"><h3> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D8%AA%D9%8A%D8%AC%D8%A9-->النتيجة</h3>" +
            '<p>تم إنشاء <b>' + fmtNum(res.created_count) + '</b> ليد، وتحويل <b>' + fmtNum(res.missing_data_count || 0) + '</b> صف ناقص بيانات لقائمة "عملاء ناقصين بيانات"، وتم تخطي <b>' + fmtNum(res.skipped_count) + '</b> صف.</p>';
          if (res.skipped && res.skipped.length) {
            html3 += '<table class="simple"><thead><tr><th>الصف</th><th>السبب</th></tr></thead><tbody>' +
              res.skipped.map(function (sk) { return '<tr><td>' + fmtNum(sk.row) + '</td><td>' + escapeHtml(sk.reason) + '</td></tr>'; }).join("") +
              '</tbody></table>';
          }
          html3 += '</div>';
          resBox.innerHTML = html3;
          if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(resBox, 'leads-bulk-result');
          if (window.SSMPDAccountsCards) {
            var rt = document.createElement('div'); rt.className = 'ac-sum'; rt.setAttribute('data-ac-layer', '');
            rt.innerHTML = [['تم إنشاء ليد', res.created_count, 't-green'], ['ناقص بيانات (اتحوّل لقائمة العملاء الناقصين)', res.missing_data_count || 0, 't-orange'], ['تم تخطي', (res.skipped || []).length, 't-red']].map(function (x) { return '<div class="ac-tile"><span class="ac-dot ' + x[2] + '"></span><small>' + x[0] + '</small><b dir="ltr">' + fmtNum(x[1]) + '</b></div>'; }).join('');
            resBox.insertBefore(rt, resBox.firstChild);
          }
          T.show("خلص الرفع الجماعي");
          btn.disabled = false; btn.textContent = "رفع الكل (" + fmtNum(rows.length) + " ليد)";
        }).catch(function (e) {
          T.show("خطأ: " + e.message, "error");
          btn.disabled = false; btn.textContent = "رفع الكل (" + fmtNum(rows.length) + " ليد)";
        });
      };
    }
    renderPreview();
  }

  // ============ رسالة افتتاحية جاهزة لموظف خدمة العملاء (ليدز الإعلانات) ============
  // نص جاهز يتعدّل ويتنسخ أو يتفتح في واتساب (بيجهّز الرسالة بس — الموظف هو اللي بيدوس إرسال هناك). مفيش حاجة بتتبعت من الداشبورد.
  var OPENER_LABELS = { laser: "ليزر", physio: "علاج طبيعي" };
  var OPENER_BODY = {
    laser: "معاك {staff} من مركز عيادات سونو التخصصية، فرع حدائق الأهرام.\nوصلنا طلب حضرتك على إعلان الليزر، وحابين نرتبلك موعد استشارة.\nإيه الوقت المناسب لحضرتك للزيارة أو للمكالمة؟ وأنهي منطقة جسم حضرتك مهتمة بيها؟",
    physio: "معاك {staff} من مركز عيادات سونو التخصصية، فرع حدائق الأهرام.\nشفنا استفسار حضرتك عن العلاج الطبيعي، وحابين نساعد حضرتك ونحجزلك كشف مع الدكتور المختص.\nإيه الوقت المناسب لحضرتك؟ ولو تحب تكتبلنا باختصار الشكوى اللي محتاجة علاج، يبقى أحسن."
  };
  function openerKind(lead) {
    var svc = lead.interested_service || "", msg = String(lead.message_text || "");
    if (svc === "cosmetic_laser" || /ليزر/.test(msg)) return "laser";
    if (svc === "physiotherapy" || /علاج طبيعي|علاج طبيعى/.test(msg)) return "physio";
    return lead.source === "facebook_form" ? "laser" : "physio"; // فورم الليزر على فيسبوك، وماسنجر للعلاج الطبيعي
  }
  function openerText(kind, lead, staffName) {
    var nm = String(lead.customer_name || "").trim();
    // اسم من فيسبوك أو اسم افتراضي: مش مؤكد، فمنكتبوش في الرسالة
    if (!nm || lead.customer_name_source === "facebook" || nm === "عميل ماسنجر") nm = "";
    var greet = "أهلاً بحضرتك" + (nm ? " " + nm : "") + (kind === "laser" ? " 🌸" : "،");
    return greet + "\n" + OPENER_BODY[kind].replace("{staff}", String(staffName || "").trim() || "[اسم الموظف]");
  }
  function staffNameNow() { var a = me || (window.SSMPDAuth && window.SSMPDAuth.currentAdmin) || {}; return a.name || ""; }
  function openerWaDigits(lead) {
    var d = String(lead.phone_normalized || lead.phone_raw || "").replace(/\D/g, "");
    if (/^01\d{9}$/.test(d)) d = "2" + d;
    return /^\d{8,15}$/.test(d) ? d : "";
  }
  function openerHtml(lead) {
    var kind = openerKind(lead), staff = staffNameNow();
    return '<div class="field" style="border-top:1px solid var(--c-border);padding-top:14px;" data-opener>' +
      '<label>رسالة افتتاحية جاهزة</label>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:8px;"><select id="op-kind">' +
      Object.keys(OPENER_LABELS).map(function (k) { return '<option value="' + k + '"' + (k === kind ? " selected" : "") + '>' + OPENER_LABELS[k] + '</option>'; }).join("") + '</select>' +
      '<small style="color:var(--c-muted);">عدّل الرسالة براحتك قبل ما تبعتها</small></div>' +
      '<textarea id="op-text" rows="6" style="width:100%;box-sizing:border-box;border-radius:10px;border:1px solid var(--c-border);padding:10px 12px;line-height:1.9;">' + escapeHtml(openerText(kind, lead, staff)) + '</textarea>' +
      (lead.customer_name_source === "facebook" ? '<p style="font-size:12px;color:var(--c-muted);margin:6px 0 0;">الاسم ده من فيسبوك ومش مكتوب في الرسالة — اسأل العميل عن اسمه.</p>' : '') +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:8px;"><button type="button" class="btn ghost sm" id="op-copy">انسخ الرسالة</button>' +
      '<button type="button" class="btn sm" id="op-wa"' + (openerWaDigits(lead) ? "" : " disabled") + '>افتح واتساب بالرسالة</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:6px 0 0;">فتح واتساب بيجهّز الرسالة بس — لازم تدوس إرسال هناك. الرد الحر على واتساب مسموح خلال 24 ساعة من آخر رسالة من العميل؛ لو ما كتبش، اتصل بيه أو ابعت من واتساب الأعمال على الموبايل.</p></div>';
  }
  function wireOpener(root, lead) {
    var box = root.querySelector("[data-opener]");
    if (!box) return;
    var kindSel = box.querySelector("#op-kind"), txt = box.querySelector("#op-text");
    kindSel.onchange = function () { txt.value = openerText(kindSel.value, lead, staffNameNow()); };
    box.querySelector("#op-copy").onclick = function () {
      var done = function () { if (T && T.show) T.show("اتنسخت الرسالة"); };
      if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(txt.value).then(done, function () { txt.select(); document.execCommand("copy"); done(); });
      else { txt.select(); document.execCommand("copy"); done(); }
    };
    box.querySelector("#op-wa").onclick = function () {
      var d = openerWaDigits(lead); if (!d) return;
      window.open("https://wa.me/" + d + "?text=" + encodeURIComponent(txt.value), "_blank", "noopener");
    };
  }

  // ============ مودال تفاصيل الليد (مشترك بين كل الشاشات) ============
  function openLeadModal(view, container, leadId, onChange) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = "<div class=\"modal\"><div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div></div>";
    document.body.appendChild(backdrop);
    backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };

    function reload() {
      window.SSMPDDb.client.from("leads").select("*").eq("id", leadId).single().then(function (res) {
        if (res.error) throw res.error;
        var lead = res.data;
        var calls = [window.SSMPDDb.listLeadAttempts(leadId), window.SSMPDDb.listLeadStatusLog(leadId)];
        if (INVOICE_ALLOWED_STATUSES.indexOf(lead.current_status) !== -1) calls.push(window.SSMPDDb.listLeadInvoices(leadId));
        return Promise.all(calls).then(function (r) {
          return { lead: lead, attempts: r[0] || [], statusLog: r[1] || [], invoices: r[2] || [] };
        });
      }).then(function (data) {
        renderLeadModal(backdrop, view, container, data, onChange);
      }).catch(function (e) {
        backdrop.querySelector(".modal").innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>';
      });
    }
    reload();

    function renderLeadModal(backdrop, view, container, data, onChange) {
      var lead = data.lead, attempts = data.attempts, statusLog = data.statusLog, invoices = data.invoices;
      var html = '<div class="modal"><div class="modal-head"><h3>' + nameHtml(lead) + '</h3>' +
        (canDeleteLead() ? '<button class="btn danger sm" id="lm-delete" style="margin-inline-end:8px;">حذف الليد</button>' : '') +
        '<button class="modal-close">×</button></div>';
      html += '<div class="status-pill ' + (STATUS_PILL_CLASS[lead.current_status] || "draft") + '" id="lm-pill" style="margin-bottom:12px;">' + (STATUS_LABELS[lead.current_status] || lead.current_status) + '</div>';
      html += '<p style="font-size:13px;line-height:1.9;">' +
        'الهاتف: <b>' + escapeHtml(lead.phone_raw || lead.phone_normalized || "—") + '</b><br>' +
        'المصدر: ' + (SOURCE_LABELS[lead.source] || lead.source) + '<br>' +
        'مريض: ' + (lead.patient_type === "existing" ? "قديم" : "جديد") + '<br>' +
        (lead.interested_service ? ('مهتم بـ: ' + (SERVICE_LABELS[lead.interested_service] || lead.interested_service) + '<br>') : '') +
        (lead.acquisition_type ? ('مصدر الاهتمام: ' + (ACQUISITION_LABELS[lead.acquisition_type] || lead.acquisition_type) + '<br>') : '') +
        ((lead.meta_ad_id || lead.meta_campaign_id) ? '<span id="lm-adinfo">الإعلان: <span style="color:var(--c-muted);">جاري التحميل…</span><br></span>' : '') +
        (lead.message_text ? ('الرسالة: ' + escapeHtml(lead.message_text) + '<br>') : '') +
        (lead.assigned_to ? ('مُسند لـ: ' + escapeHtml(employeeName(lead.assigned_to)) + '<br>') : '') +
        'تاريخ الاستلام: ' + fmtDate(lead.created_at) +
        '</p>';

      html += openerHtml(lead);

      // تحديث الحالة والأولوية وتفاصيل الحجز
      html += '<div class="field" style="display:flex;gap:8px;flex-wrap:wrap;align-items:flex-end;">' +
        "<div><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</label><select id=\"lm-status\">" +
        Object.keys(STATUS_LABELS).map(function (k) { return '<option value="' + k + '" ' + (k === lead.current_status ? "selected" : "") + '>' + STATUS_LABELS[k] + '</option>'; }).join("") +
        '</select></div>' +
        '<div><label>الأولوية</label><select id="lm-priority">' +
        Object.keys(PRIORITY_LABELS).map(function (k) { return '<option value="' + k + '" ' + (k === lead.priority ? "selected" : "") + '>' + PRIORITY_LABELS[k] + '</option>'; }).join("") +
        '</select></div>' +
        '<div id="lm-booking-wrap" style="display:' + (INVOICE_ALLOWED_STATUSES.indexOf(lead.current_status) !== -1 ? "flex" : "none") + ';gap:8px;">' +
        '<div><label>رقم/مرجع الحجز</label><input id="lm-booking" value="' + escapeHtml(lead.booking_reference || "") + '" style="width:140px;"></div>' +
        "<div><label> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%AD%D8%AC%D8%B2-->تاريخ الحجز</label><input id=\"lm-booking-date\" type=\"date\" value=\"" + (lead.booking_date || "") + '"></div></div>' +
        "<button class=\"btn ghost sm\" id=\"lm-save-status\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>" +
        '<div id="lm-status-err" class="err-msg" style="display:none;margin-bottom:10px;"></div>';

      // تسجيل محاولة تواصل جديدة
      html += '<div class="field" style="border-top:1px solid var(--c-border);padding-top:14px;">' +
        '<label>تسجيل محاولة تواصل</label>' +
        '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:flex-end;">' +
        '<select id="at-result">' + Object.keys(RESULT_LABELS).map(function (k) { return '<option value="' + k + '">' + RESULT_LABELS[k] + '</option>'; }).join("") + '</select>' +
        '<input id="at-notes" placeholder="ملاحظات (اختياري)" style="flex:1;min-width:160px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
        '<input id="at-followup" type="date" title="معاد متابعة جاي (اختياري)">' +
        '<button class="btn sm" id="at-save">تسجيل</button></div></div>';

      // سجل المحاولات (يوضّح الموظف اللي تعامل + حالة الليد وقت المحاولة)
      html += '<div style="border-top:1px solid var(--c-border);padding-top:14px;margin-top:6px;"><label style="font-size:12px;color:var(--c-muted);display:block;margin-bottom:8px;">سجل المحاولات (' + attempts.length + ')</label>';
      if (!attempts.length) {
        html += '<p style="font-size:12px;color:var(--c-muted);">مفيش محاولات مسجّلة لسه.</p>';
      } else {
        attempts.forEach(function (a) {
          html += '<div style="font-size:12px;padding:6px 0;border-bottom:1px solid var(--c-border);">' +
            '<b>' + (RESULT_LABELS[a.result] || a.result) + '</b> — ' + escapeHtml(employeeName(a.employee_id)) + ' — ' + fmtDate(a.attempt_date) +
            (a.status_at_attempt ? ('<br><span style="color:var(--c-muted);">حالة الليد وقتها: ' + (STATUS_LABELS[a.status_at_attempt] || a.status_at_attempt) + '</span>') : '') +
            (a.notes ? ('<br><span style="color:var(--c-muted);">' + escapeHtml(a.notes) + '</span>') : '') + '</div>';
        });
      }
      html += '</div>';

      // سجل تغييرات الحالة (Audit trail)
      html += '<div style="border-top:1px solid var(--c-border);padding-top:14px;margin-top:6px;"><label style="font-size:12px;color:var(--c-muted);display:block;margin-bottom:8px;">سجل تغييرات الحالة (' + statusLog.length + ')</label>';
      if (!statusLog.length) {
        html += '<p style="font-size:12px;color:var(--c-muted);">مفيش تغييرات مسجّلة لسه.</p>';
      } else {
        statusLog.forEach(function (l) {
          html += '<div style="font-size:12px;padding:4px 0;border-bottom:1px solid var(--c-border);color:var(--c-muted);">' +
            (l.old_status ? (STATUS_LABELS[l.old_status] || l.old_status) + ' ← ' : '') + '<b style="color:var(--c-dark);">' + (STATUS_LABELS[l.new_status] || l.new_status) + '</b>' +
            ' — ' + escapeHtml(employeeName(l.changed_by)) + ' — ' + fmtDate(l.changed_at) + '</div>';
        });
      }
      html += '</div>';

      // فاتورة الخدمة (متاحة من "تم الحجز" لحد "تم إجراء الخدمة") — رفعها هو نفسه
      // اللي بيعمل التحويل التلقائي لملف مريض في الأرشيف (مطابقة بالتليفون وإلا
      // إنشاء مريض جديد) وبيقفل الليد بـ"تم إجراء الخدمة" تلقائياً
      if (INVOICE_ALLOWED_STATUSES.indexOf(lead.current_status) !== -1) {
        html += '<div style="border-top:1px solid var(--c-border);padding-top:14px;margin-top:6px;"><label style="font-size:12px;color:var(--c-muted);display:block;margin-bottom:8px;">فاتورة الخدمة (' + invoices.length + ')</label>';
        if (lead.patient_id) {
          html += '<p style="font-size:12px;color:var(--c-muted);margin-bottom:8px;">✓ اتحوّل لملف مريض في الأرشيف (' + (lead.patient_type === "existing" ? "مريض قديم" : "مريض جديد") + ')</p>';
        }
        if (invoices.length) {
          invoices.forEach(function (inv) {
            html += '<div style="font-size:12px;padding:6px 0;border-bottom:1px solid var(--c-border);">' +
              (inv.amount != null ? '<b>' + fmtNum(inv.amount) + ' ج.م</b>' : '<b data-ld-inv-no-amount>فاتورة مرفوعة</b>') + (inv.service_name ? (' — ' + escapeHtml(inv.service_name)) : '') +
              '<br><span style="color:var(--c-muted);">' + fmtDate(inv.uploaded_at) + '</span></div>';
          });
        } else {
          html += '<p style="font-size:12px;color:var(--c-muted);">مفيش فاتورة مرفوعة لسه.</p>';
        }
        html += '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:flex-end;margin-top:8px;">' +
          "<div><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%A8%D9%84%D8%BA-->المبلغ</label><input id=\"iv-amount\" type=\"number\" min=\"0\" step=\"0.01\" style=\"width:100px;\"></div>" +
          "<div><label> <!--ssmpd-i18n:%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%AE%D8%AF%D9%85%D8%A9-->اسم الخدمة</label><input id=\"iv-service\" style=\"width:140px;\"></div>" +
          (!lead.patient_id ? '<div style="flex-basis:100%"><p>بيانات ملف المريض عند إنشائه لأول مرة</p><label>الاسم من كلمتين<input id="iv-patient-name" value="'+escapeHtml(lead.customer_name||'')+'"></label><label>التليفون<input id="iv-patient-phone" value="'+escapeHtml(lead.phone_raw||lead.phone_normalized||'')+'"></label><label>السن<input id="iv-patient-age" type="number" min="0" max="130" step="1"></label></div>' : '') +
          '<div><label>الملف (صورة / PDF / إكسيل)</label><input type="file" id="iv-file" accept="image/*,.pdf,.xlsx,.xls"></div>' +
          '<button class="btn sm" id="iv-save">رفع الفاتورة (وإقفال الخدمة)</button></div>' +
          '<div id="iv-status" style="font-size:12px;color:var(--c-muted);margin-top:6px;"></div></div>';
      }

      html += '</div>';
      backdrop.innerHTML = html;
      // الإعلان اللي جه منه الليد (اسم الإعلان والحملة والصفحة) — لو الاسم مش متاح لحسابك، بيظهر رقم الإعلان بس
      if (lead.meta_ad_id || lead.meta_campaign_id) {
        var adBox = backdrop.querySelector("#lm-adinfo");
        var adFallback = function () {
          if (adBox) adBox.innerHTML = 'الإعلان: ' + (lead.meta_ad_id ? ('رقم ' + escapeHtml(lead.meta_ad_id)) : ('حملة رقم ' + escapeHtml(lead.meta_campaign_id))) + '<br>';
        };
        Promise.resolve().then(function () { return window.SSMPDDb.getLeadAdInfo(lead.id); }).then(function (a) {
          if (!adBox) return;
          if (!a || (!a.matched_ad_name && !a.matched_campaign_name)) return adFallback();
          var page = a.matched_brand === "dr_dina" ? "د. دينا" : (a.matched_brand === "sono" ? "سونو" : "");
          adBox.innerHTML = 'الإعلان: <b>' + escapeHtml(a.matched_ad_name || ('رقم ' + (lead.meta_ad_id || '—'))) + '</b><br>' +
            (a.matched_campaign_name ? ('الحملة: ' + escapeHtml(a.matched_campaign_name) + '<br>') : '') +
            (page ? ('صفحة الإعلان: ' + page + '<br>') : '');
        }).catch(adFallback);
      }
      if(window.SSMPDSharedReception)window.SSMPDSharedReception.append(backdrop.querySelector('.modal'),{context:'lead',id:lead.id});if(window.SSMPDReception&&window.SSMPDRoles.canSeeTab(window.SSMPDAuth.currentAdmin,'reception_services')){var bookingButton=document.createElement('button');bookingButton.className='btn btn-primary';bookingButton.type='button';bookingButton.textContent='احجز للمريض';backdrop.querySelector('.modal').appendChild(bookingButton);bookingButton.onclick=async function(){bookingButton.disabled=true;try{await window.SSMPDReception.openForLead(lead.id);backdrop.remove();}catch(err){T.show(err.message,'error');}finally{bookingButton.disabled=false;}};}
      // «آخر حجز» من الاستقبال أوتوماتيك (2026-11-29) — إضافة بس، مفيش حاجة اتشالت
      if (window.SSMPDLeadLatestBooking) window.SSMPDLeadLatestBooking.mount(backdrop.querySelector('.modal'), lead, { close: function () { backdrop.remove(); } });
      backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
      wireOpener(backdrop, lead);

      var deleteBtn = document.getElementById("lm-delete");
      if (deleteBtn) {
        deleteBtn.onclick = function () {
          if (deleteBtn.textContent === "حذف الليد") { deleteBtn.textContent = "تأكيد الحذف؟"; return; }
          window.SSMPDDb.deleteLead(lead.id).then(function () {
            T.show("اتمسح الليد بنجاح");
            backdrop.remove();
            if (onChange) onChange();
          }).catch(function (e) { T.show("خطأ: " + e.message, "error"); });
        };
      }

      var statusSelect = document.getElementById("lm-status");
      var bookingWrap = document.getElementById("lm-booking-wrap");
      statusSelect.onchange = function () { bookingWrap.style.display = INVOICE_ALLOWED_STATUSES.indexOf(statusSelect.value) !== -1 ? "flex" : "none"; };

      document.getElementById("lm-save-status").onclick = function () {
        var errBox = document.getElementById("lm-status-err");
        errBox.style.display = "none";
        var payload = {
          lead_id: lead.id,
          current_status: statusSelect.value,
          priority: document.getElementById("lm-priority").value,
          booking_reference: document.getElementById("lm-booking") ? document.getElementById("lm-booking").value.trim() : "",
          booking_date: document.getElementById("lm-booking-date") ? document.getElementById("lm-booking-date").value : ""
        };
        window.SSMPDDb.updateLeadStatus(payload).then(function () {
          T.show("اتحدّثت بيانات الليد");
          // تصحيح باگ: بدل ما نقفل المودال، بنعيد تحميل بيانات الليد ونعيد رسم المودال
          // في مكانه عشان البادچ (status pill) يتحدّث فعلياً على الفور من غير قفل وفتح
          reload();
          if (onChange) onChange();
        }).catch(function (e) {
          errBox.textContent = "خطأ: " + e.message;
          errBox.style.display = "block";
        });
      };

      document.getElementById("at-save").onclick = function () {
        var payload = {
          lead_id: lead.id,
          result: document.getElementById("at-result").value,
          notes: document.getElementById("at-notes").value.trim() || undefined,
          next_follow_up_date: document.getElementById("at-followup").value || undefined
        };
        window.SSMPDDb.logLeadAttempt(payload).then(function () {
          T.show("اتسجّلت المحاولة");
          reload();
          if (onChange) onChange();
        }).catch(function (e) { T.show("خطأ: " + e.message, "error"); });
      };

      var ivSaveBtn = document.getElementById("iv-save");
      if (ivSaveBtn) {
        ivSaveBtn.onclick = function () {
          var amount = parseFloat(document.getElementById("iv-amount").value);
          var serviceName = document.getElementById("iv-service").value.trim();
          var file = document.getElementById("iv-file").files[0];
          var statusEl = document.getElementById("iv-status");
          if (!amount || amount <= 0) { statusEl.textContent = "اكتب مبلغ صحيح"; return; }
          if (!file) { statusEl.textContent = "اختار ملف الفاتورة"; return; }
          var fd = new FormData();
          ['name','phone','age'].forEach(function(k){var el=document.getElementById('iv-patient-'+k);if(el&&el.value.trim())fd.append('patient_'+k,el.value.trim());});
          fd.append("lead_id", lead.id);
          fd.append("amount", amount);
          if (serviceName) fd.append("service_name", serviceName);
          fd.append("file", file);
          statusEl.textContent = "بيرفع…";
          window.SSMPDDb.uploadLeadInvoice(fd).then(function () {
            window.SSMPDDb.logUsageActivity(window.SSMPDAuth.currentAdmin.id, "رفع فاتورة حجز", (lead.customer_name || "") + (serviceName ? " — " + serviceName : ""), "lead", lead.id).catch(function () {});
            T.show("اترفعت الفاتورة");
            reload();
          }).catch(function (e) { statusEl.textContent = "خطأ: " + e.message; });
        };
      }
    }
  }

  // بيستخدمها البحث الموحّد في الشريط العلوي (مرحلة ٦): بتحضّر شاشة أرشيف
  // الليدز بمصطلح البحث قبل أول رسم — لو "archive" مش متاحة لدور المستخدم،
  // الحارس جوه render() بيرجّعها تلقائياً لأول تاب مسموح له.
  function openSearch(term) {
    state.subTab = "archive";
    state.archive.search = term;
  }

  window.SSMPDRenderLeads = { nativeArchiveGrant: true, render: render, openSearch: openSearch, openLeadById: function (id) { openLeadModal(null, null, id, function () {}); } };
})();


