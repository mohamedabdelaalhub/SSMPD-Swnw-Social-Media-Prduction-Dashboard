/* SSMPD — قطاع أرشيف المرضى: ٤ شاشات داخلية (داشبورد عام / رفع ملفات / مراجعة قبل الاعتماد /
   تصفح وفلترة) — كل عملية بتعدّي من Supabase Edge Functions (db.js)، مفيش أي وصول مباشر لـ
   Drive من المتصفح ومفيش أي رابط مشاركة مباشر يوصل للموظف. */
(function () {
  "use strict";
  var T = window.SSMPDToast;
  /* Names pasted from WhatsApp / typed on some Arabic keyboards carry invisible marks (RLM/LRM, ZWNJ, bidi embeds, BOM),
     tatweel and harakat; the database accepts letters and spaces only and refused them as «اسم المريض مطلوب من كلمتين». */
  function cleanPatientName(v) {
    return String(v == null ? "" : v)
      .replace(/[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF\u061C\u0640]/g, "")
      .replace(/[\u064B-\u065F\u0670]/g, "")
      .replace(/[\s\u00A0]+/g, " ").trim();
  }

  var CATEGORIES = [
    { key: "id_document", label: "تحقيق شخصية" },
    { key: "insurance", label: "تأمين" },
    { key: "radiology", label: "أشعة" },
    { key: "lab_result", label: "تحاليل" },
    { key: "prescription", label: "وصفة طبية (روشتة)" },
    { key: "physical_therapy", label: "علاج طبيعي" },
    { key: "medical_report", label: "تقرير طبي" },
    { key: "eeg", label: "رسم مخ" },
    { key: "other", label: "أخرى" }
  ];
  var REVIEW_LABELS = { pending: "قيد المراجعة", approved: "معتمد", rejected: "مرفوض" };
  var REVIEW_PILL = { pending: "approval", approved: "approved", rejected: "revision" };

  // قائمة الأمراض المزمنة الثابتة من نماذج الفايلنج الورقية (كبار/اطفال/تجميل/كماوي) —
  // مخزنة jsonb في patient_medical_profile.chronic_conditions كـ [{name:key, has, medication}]
  var CHRONIC_CONDITIONS = [
    { key: "smoking", label: "التدخين" },
    { key: "blood_pressure", label: "الضغط" },
    { key: "diabetes", label: "السكر" },
    { key: "thyroid", label: "الغدة الدرقية" },
    { key: "kidney_disease", label: "أمراض الكلي" },
    { key: "tumors", label: "أورام" },
    { key: "drug_allergies", label: "حساسية من الأدوية" }
  ];

  function categoryLabel(key) {
    var c = CATEGORIES.filter(function (c) { return c.key === key; })[0];
    return c ? c.label : key;
  }
  /* «أرشيف المرضى لكل فرع» (2026-12-10): the branch badge an owner sees with «كل الفروع» (branch-scope.js) */
  function branchBadge(p) { var B = window.SSMPDBranchScope; return B && B.patientBadge ? B.patientBadge(p) : ''; }
  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }
  function patientNameLink(id, name) {
    if (!id) return escapeHtml(name || "—");
    return '<button type="button" class="patient-name-link" data-open="' + escapeHtml(id).replace(/"/g, "&quot;") + '">' + escapeHtml(name || "—") + '</button>';
  }
  function bindPatientLinks(view, container) {
    view.querySelectorAll("[data-open]").forEach(function (btn) {
      btn.onclick = function () { openPatientModal(view, container, btn.getAttribute("data-open")); };
    });
  }
  // Every form of the file (2026-12-31): ✕, Esc or a click outside asks before typed text is thrown away (patient-profile-ui.js guardForm)
  function guardForm(backdrop) {
    if (window.SSMPDPatientUI && window.SSMPDPatientUI.guardForm) { window.SSMPDPatientUI.guardForm(backdrop); return; }
    backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
    backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };
  }
  // one press = one save: the button is off until the save it started has answered
  function onSave(backdrop, sel, run) {
    var btn = backdrop.querySelector(sel);
    btn.onclick = function (e) {
      if (btn.disabled) return;
      var p = run.call(btn, e); if (!p || !p.then) return;
      btn.disabled = true;
      var free = function () { btn.disabled = false; };
      p.then(free, free);
    };
  }
  // which record this save is about: the opened row as it was read, or the one new row of this form (db.js saveRecord)
  function identify(patch, existing, backdrop) {
    if (existing) { patch.id = existing.id; patch.expected_updated_at = existing.updated_at; }
    else patch.new_id = backdrop.dataset.newId = backdrop.dataset.newId || (window.crypto && crypto.randomUUID ? crypto.randomUUID() : "");
    return patch;
  }
  // the doctor's account reads formal Arabic, everybody else the usual wording: one switch, SSMPDRoles.say (roles.js)
  function say(egyptian, formal) { var R = window.SSMPDRoles; return R && R.say ? R.say(egyptian, formal) : egyptian; }
  // a server message in a doctor's window: shown as it came when it is formal already, else a formal sentence (Roles.sayError)
  function sayErr(e) { var R = window.SSMPDRoles, m = String((e && e.message) || e || ''); return R && R.sayError ? R.sayError(m) : m; }

  function fmtBytes(n) {
    if (!n && n !== 0) return "—";
    if (n < 1024) return n + " بايت";
    if (n < 1024 * 1024) return (n / 1024).toFixed(1) + " ك.ب";
    return (n / (1024 * 1024)).toFixed(1) + " م.ب";
  }
  function fmtDate(iso) {
    if (!iso) return "—";
    // «17 أكتوبر 2026 · 4:15 م» — Arabic month names, English digits (owner rules 2026-11-21/22); no «12:00 ص» for date-only values
    try {
      var d = new Date(/^\d{4}-\d{2}-\d{2}$/.test(String(iso)) ? iso + "T00:00:00" : iso);
      if (isNaN(d)) return iso;
      var dayPart = d.toLocaleDateString("ar-EG-u-nu-latn", { day: "numeric", month: "long", year: "numeric" });
      if (/^\d{4}-\d{2}-\d{2}$/.test(String(iso)) || (d.getHours() === 0 && d.getMinutes() === 0)) return dayPart;
      return dayPart + " · " + d.toLocaleTimeString("ar-EG-u-nu-latn", { hour: "numeric", minute: "2-digit" });
    }
    catch (e) { return iso; }
  }
  function fmtFollowUpTime(value) {
    if (!value) return "";
    var parts = String(value).slice(0, 5).split(":");
    if (parts.length !== 2) return escapeHtml(value);
    var hour = Number(parts[0]);
    if (isNaN(hour)) return escapeHtml(value);
    return (hour % 12 || 12) + ":" + parts[1] + (hour >= 12 ? " مساءً" : " صباحًا");
  }
  function followUpDisplay(v) {
    if (!v || !v.follow_up_date) return "—";
    var when = fmtDate(v.follow_up_date) + (v.follow_up_time ? " — " + fmtFollowUpTime(v.follow_up_time) : "");
    if (v.follow_up_status === "no_show") return '<span style="color:var(--c-muted);">لم يتم الحضور</span>';
    if (v.follow_up_status === "attended") return '<span style="color:#177a56;">تم الحضور</span>';
    if (v.follow_up_status === "rescheduled") return '<span style="color:#a06400;">تم تأجيل الموعد<br><small>' + when + '</small></span>';
    return when;
  }
  function followUpMessage(date, time, reason, note) {
    var reasons = { emergency: "لظروف طارئة", clinic_delay: "لتأخر العيادة", doctor_schedule: "لتعديل جدول الطبيب", patient_request: "بناءً على طلبك" };
    var why = reason === "other" && note ? "بسبب " + note : (reasons[reason] || "لظروف طارئة");
    return "نعتذر عن تأجيل موعد المتابعة مع الطبيب " + why + ". الموعد الجديد يوم " + fmtDate(date) + (time ? " الساعة " + fmtFollowUpTime(time) : "") + ".";
  }
  function fmtNum(n) { return (n || 0).toLocaleString("en-US"); }

  var me = null; // window.SSMPDAuth.currentAdmin
  function canReview() { return !!(me && window.SSMPDRoles.canReviewArchive(me)); }
  function canUpload() { return !!(me && (me.has_archive_access || window.SSMPDRoles.hasRole(me, "super_admin"))); }
  // "طبيب سونو" (معاينة محالة فقط): عنده has_archive_view_only بس، من غير أرشيف كامل
  // ولا مراجعة — بيشوف شاشة مختلفة تماماً (طابور الإحالات) بدل الأرشيف العادي
  // Owner 2026-11-19: reception / customer service archive scope — view the whole file, edit basic data, upload ID/insurance
  // documents only; never delete, never touch medical records (enforced again in the database and the edge functions).
  function isArchiveReception() { return !!(me && me.has_archive_reception_access && !canUpload()); }
  function canBasicEdit() { return canUpload() || isArchiveReception(); }
  var RECEPTION_DOC_CATS = ["id_document", "insurance"];
  function isDoctorOnly() { return !!(me && me.has_archive_view_only && !canUpload() && !canReview()); }
  // مين يقدر يحيل مريض لطبيب سونو: التمريض، أو أي حد عنده أرشيف كامل، أو سوبر أدمن
  function canAssignDoctor() {
    return !!(me && (window.SSMPDRoles.hasRole(me, "nursing") || canUpload() || window.SSMPDRoles.hasRole(me, "super_admin")));
  }

  var SUB_SCREENS = [
    { key: "dashboard", label: "الداشبورد العام" },
    { key: "upload", label: "الاستقبال" },
    { key: "review", label: "مراجعة قبل الاعتماد" },
    { key: "browse", label: "تصفح وفلترة" }
  ];

  var state = {
    subTab: "dashboard",
    browseSearch: "", browsePage: 1, browsePageSize: 10,
    browseDateField: "created_at", browseDateFrom: "", browseDateTo: "",
    reviewFilter: "pending", reviewPage: 1,
    uploadPatient: null, uploadSearch: "", uploadResults: []
  };

  function visibleSubScreens() {
    return SUB_SCREENS.filter(function (s) {
      if (s.key === "upload") return canUpload();
      if (s.key === "review") return canReview();
      return true;
    });
  }

  function render(container) {
    if (container.querySelector(".pp-page")) return;
    me = window.SSMPDAuth.currentAdmin;
    if(window.SSMPDRoles.isPsychologySpecialist&&window.SSMPDRoles.isPsychologySpecialist(me)){window.SSMPDPsychology.render(container);return;}
    if (isDoctorOnly()) {
      renderDoctorQueue(container);
      if (window.SSMPDPatientUI) {
        window.SSMPDPatientUI.observeArchive(container);
        var doctorRoute = window.SSMPDPatientUI.route();
        if (doctorRoute) openPatientModal(null, container, doctorRoute.id);
      }
      return;
    }
    var subs = visibleSubScreens();
    if (subs.indexOf(state.subTab) === -1 && !subs.some(function (s) { return s.key === state.subTab; })) {
      state.subTab = subs[0] ? subs[0].key : "dashboard";
    }

    var html = '<div class="tabs" style="margin-bottom:16px;">' +
      subs.map(function (s) {
        return '<button class="tab-btn ' + (state.subTab === s.key ? "active" : "") + '" data-sub="' + s.key + '">' + s.label + '</button>';
      }).join("") + '</div>';
    if(window.SSMPDRoles.hasAnyRole&&window.SSMPDRoles.hasAnyRole(me,['general_manager','super_admin']))html+='<button class="btn" data-psych-requests>طلبات استعراض الأخصائيين</button>';
    html += '<div id="pt-sub-view"></div>';
    container.innerHTML = html;
    var requests=container.querySelector("[data-psych-requests]");if(requests)requests.onclick=function(){window.SSMPDPsychology.openRequests();};

    container.querySelectorAll("[data-sub]").forEach(function (btn) {
      btn.onclick = function () {
        state.subTab = btn.getAttribute("data-sub");
        render(container);
      };
    });

    var subView = document.getElementById("pt-sub-view");
    if (state.subTab === "dashboard") renderDashboard(subView, container);
    else if (state.subTab === "upload") renderUploadScreen(subView, container);
    else if (state.subTab === "review") renderReviewScreen(subView, container);
    else renderBrowseScreen(subView, container);
    if (window.SSMPDPatientUI) {
      window.SSMPDPatientUI.observeArchive(container);
      var profileRoute = window.SSMPDPatientUI.route();
      if (profileRoute) openPatientModal(subView, container, profileRoute.id);
    }
  }

  // ============ ١) الداشبورد العام ============
  function renderDashboard(view, container) {
    view.innerHTML = "<div class=\"loading\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</div>";
    window.SSMPDDb.getPatientArchiveStats().then(function (res) {
      var html = '<div class="kpi-grid">' +
        '<div class="kpi-card"><div class="label">إجمالي المرضى</div><div class="value">' + fmtNum(res.total_patients) + '</div></div>' +
        '<div class="kpi-card"><div class="label">إجمالي الملفات</div><div class="value">' + fmtNum(res.total_files) + '</div></div>' +
        '<div class="kpi-card"><div class="label">قيد المراجعة</div><div class="value small">' + fmtNum(res.pending_review) + '</div></div>' +
        '</div>';

      html += '<div class="section"><h3>آخر المرضى المُضافين</h3>';
      var patients = res.recent_patients || [];
      if (!patients.length) {
        html += '<p style="color:var(--c-muted);font-size:13px;">مفيش إضافات لسه.</p>';
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D9%83%D9%88%D8%AF%20%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6-->كود المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</th><th>أضاف المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->تاريخ</th></tr></thead><tbody>";
        patients.forEach(function (p) {
          html += '<tr><td>' + escapeHtml(p.patient_code || "—") + branchBadge(p) + '</td><td>' + patientNameLink(p.id, p.full_name) + '</td><td>' + escapeHtml(p.created_by_name || 'غير مسجل') + '</td>' +
            '<td>' + escapeHtml(p.phone || "—") + '</td><td style="font-size:11px;color:var(--c-muted);">' + fmtDate(p.created_at) + '</td></tr>';
        });
        html += '</tbody></table>';
      }
      html += '</div>';

      html += '<div class="section"><h3>آخر الملفات المرفوعة</h3>';
      var files = res.recent_files || [];
      if (!files.length) {
        html += '<p style="color:var(--c-muted);font-size:13px;">مفيش ملفات لسه.</p>';
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%84%D9%81-->الملف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%81%D8%A6%D8%A9-->الفئة</th><th>رافع الملف</th><th>حالة المراجعة</th><th> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->تاريخ</th></tr></thead><tbody>";
        files.forEach(function (f) {
          html += '<tr><td>' + escapeHtml(f.file_name) + '</td><td>' + categoryLabel(f.category) + '</td><td>' + escapeHtml(f.uploaded_by_name || 'غير مسجل') + '</td>' +
            '<td><span class="status-pill ' + (REVIEW_PILL[f.review_status] || "draft") + '">' + (REVIEW_LABELS[f.review_status] || f.review_status) + '</span></td>' +
            '<td style="font-size:11px;color:var(--c-muted);">' + fmtDate(f.uploaded_at) + '</td></tr>';
        });
        html += '</tbody></table>';
      }
      html += '</div>';

      view.innerHTML = html;
      if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(view, 'patients-dashboard');
      bindPatientLinks(view, container);
    }).catch(function (e) {
      view.innerHTML = '<div class="err-msg">خطأ: ' + sayErr(e) + '</div>';
    });
  }

  // ============ ٢) شاشة رفع ملف ============
  function renderUploadScreen(view, container) {
    var html = '<div class="section"><h3>اختيار المريض</h3>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:12px;">' +
      '<input id="up-search" placeholder="بحث بالاسم / الهاتف / كود المريض" value="' + escapeHtml(state.uploadSearch) + '" style="flex:1;min-width:220px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
      "<button class=\"btn ghost sm\" id=\"up-search-btn\"> <!--ssmpd-i18n:%D8%A8%D8%AD%D8%AB-->بحث</button>" +
      '<button class="btn sm" id="up-new-patient-btn">+ مريض جديد</button></div>' +
      '<div id="up-search-results"></div></div>';
    html += '<div id="up-form-wrap"></div>';
    view.innerHTML = html;

    document.getElementById("up-search-btn").onclick = doSearch;
    document.getElementById("up-search").onkeydown = function (e) { if (e.key === "Enter") doSearch(); };
    document.getElementById("up-new-patient-btn").onclick = function () { openNewPatientModal(container, function (patient) { selectPatientForUpload(patient); }); };

    function doSearch() {
      state.uploadSearch = document.getElementById("up-search").value.trim();
      var resBox = document.getElementById("up-search-results");
      resBox.innerHTML = '<div class="loading">بيدوّر…</div>';
      window.SSMPDDb.listPatientsArchive({ search: state.uploadSearch || undefined, page: 1, page_size: 10 })
        .then(function (res) {
          var patients = res.patients || [];
          if (!patients.length) { resBox.innerHTML = '<p style="font-size:12px;color:var(--c-muted);">مفيش نتائج.</p>'; return; }
          resBox.innerHTML = patients.map(function (p) {
            return '<button class="btn ghost sm" style="margin:2px;" data-pick="' + p.id + '" data-name="' + escapeHtml(p.full_name) + '" data-code="' + escapeHtml(p.patient_code || "") + '">' +
              escapeHtml(p.full_name) + ' (' + escapeHtml(p.patient_code || "—") + ')</button>';
          }).join("");
          resBox.querySelectorAll("[data-pick]").forEach(function (btn) {
            btn.onclick = function () { selectPatientForUpload({ id: btn.getAttribute("data-pick"), full_name: btn.getAttribute("data-name"), patient_code: btn.getAttribute("data-code") }); };
          });
        }).catch(function (e) { resBox.innerHTML = '<div class="err-msg">خطأ: ' + sayErr(e) + '</div>'; });
    }

    function selectPatientForUpload(patient) {
      state.uploadPatient = patient;
      var wrap = document.getElementById("up-form-wrap");
      var sentToNursing = !!patient.sent_to_nursing_at;
      wrap.innerHTML = '<div class="section"><h3>ملف جديد — ' + escapeHtml(patient.full_name) + ' (' + escapeHtml(patient.patient_code || "—") + ')</h3>' +
        (sentToNursing ? '<p style="font-size:12px;color:var(--c-primary,#0a7);margin:0 0 8px;">✓ اتبعت للتمريض (' + fmtDate(patient.sent_to_nursing_at) + ')</p>' : '') +
        '<div style="display:flex;gap:8px;flex-wrap:wrap;margin-bottom:12px;">' +
        '<button class="btn ghost sm" id="np-edit-btn">تعديل بيانات</button>' +
        '<button class="btn ghost sm" id="np-upload-btn">رفع مستندات</button>' +
        '<button class="btn ghost sm" id="np-nursing-btn">إرسال للتمريض</button>' +
        "<button class=\"btn ghost sm\" id=\"np-delete-btn\" style=\"color:var(--c-danger,#c33);\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" +
        '</div>' +
        '<div id="np-upload-form-wrap"></div>' +
        '<div id="np-action-status" style="font-size:12px;color:var(--c-muted);"></div></div>';

      var statusEl = document.getElementById("np-action-status");

      document.getElementById("np-edit-btn").onclick = function () {
        openEditPatientModal(patient, function () {
          selectPatientForUpload(patient);
        });
      };

      document.getElementById("np-upload-btn").onclick = function () {
        var formWrap = document.getElementById("np-upload-form-wrap");
        if (formWrap.innerHTML) { formWrap.innerHTML = ""; return; }
        renderUploadForm(formWrap, patient);
      };

      document.getElementById("np-nursing-btn").onclick = function () {
        statusEl.textContent = "بيتبعت…";
        window.SSMPDDb.sendPatientToNursing(patient.id).then(function (updated) {
          T.show("اتبعت للتمريض بنجاح");
          state.uploadPatient = updated || patient;
          statusEl.textContent = "";
          selectPatientForUpload(state.uploadPatient);
        }).catch(function (e) { statusEl.textContent = "خطأ: " + sayErr(e); });
      };

      document.getElementById("np-delete-btn").onclick = function () {
        askVoid("ملف المريض كله", patient.full_name).then(function (reason) {
        if (!reason) return;
        statusEl.textContent = say("بيتمسح…", "جارٍ الحذف…");
        return window.SSMPDDb.deletePatientRecord(patient.id, reason).then(function () {
          T.show(say("اتمسح الملف بنجاح", "حُذف الملف"));
          state.uploadPatient = null;
          wrap.innerHTML = "";
        }).catch(function (e) {
          var msg = e && e.message ? e.message : "";
          if (msg.indexOf("foreign key") !== -1 || msg.indexOf("violates") !== -1 || (e && e.code === "23503")) {
            statusEl.textContent = say("متقدرش تمسح المريض ده — ليه بيانات مرتبطة (زي عملاء محتملين/leads) لازم تتشال الأول.", "لا يمكن حذف هذا المريض، لأن له بيانات مرتبطة (مثل العملاء المحتملين) يجب إزالتها أولًا.");
          } else {
            statusEl.textContent = "خطأ: " + msg;
          }
        });
        });
      };
    }

    function renderUploadForm(wrap, patient) {
      wrap.innerHTML = '<div class="field" style="display:flex;gap:8px;flex-wrap:wrap;align-items:flex-end;margin-top:8px;">' +
        "<div style=\"flex:1;min-width:140px;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%81%D8%A6%D8%A9-->الفئة</label><select id=\"uf-category\">" +
        CATEGORIES.map(function (c) { return '<option value="' + c.key + '">' + c.label + '</option>'; }).join("") +
        '</select></div>' +
        "<div style=\"flex:2;min-width:180px;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%84%D9%81-->الملف</label><input type=\"file\" id=\"uf-file\"></div>" +
        "<div style=\"min-width:150px;\"><label> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A5%D8%B5%D8%AF%D8%A7%D8%B1%20%D8%A7%D9%84%D9%85%D8%B3%D8%AA%D9%86%D8%AF%20(%D8%A7%D8%AE%D8%AA%D9%8A%D8%A7%D8%B1%D9%8A)-->تاريخ إصدار المستند (اختياري)</label><input type=\"date\" id=\"uf-issued-at\"></div>" +
        "<button class=\"btn sm\" id=\"uf-btn\"> <!--ssmpd-i18n:%D8%B1%D9%81%D8%B9-->رفع</button></div>" +
        "<div class=\"field\" id=\"uf-other-wrap\"><label id=\"uf-other-label\"> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA%20%2F%20%D8%AA%D9%81%D8%A7%D8%B5%D9%8A%D9%84%20%D8%A7%D9%84%D9%85%D9%84%D9%81%20(%D8%A7%D8%AE%D8%AA%D9%8A%D8%A7%D8%B1%D9%8A)-->ملاحظات / تفاصيل الملف (اختياري)</label><input id=\"uf-other-desc\" placeholder=\"اكتب أي تفاصيل تخص الملف\"></div>" +
        '<div id="uf-status" style="font-size:12px;color:var(--c-muted);"></div>';

      var catSelect = document.getElementById("uf-category");
      var otherLabel = document.getElementById("uf-other-label");
      // كل الفئات بقى معاها بوكس تكست اختياري لملاحظات/تفاصيل الملف — فئة "أخرى"
      // بس اللي بتحتاجه إجباري (بيوضّح نوع الملف نفسه)
      function syncOther() { otherLabel.textContent = catSelect.value === "other" ? "وصف نوع الملف" : "ملاحظات / تفاصيل الملف (اختياري)"; }
      catSelect.onchange = syncOther;
      syncOther();

      document.getElementById("uf-btn").onclick = function () {
        var category = catSelect.value;
        var otherDesc = document.getElementById("uf-other-desc").value.trim();
        var file = document.getElementById("uf-file").files[0];
        var statusEl = document.getElementById("uf-status");
        if (!file) { statusEl.textContent = "اختار ملف الأول"; return; }
        if (category === "other" && !otherDesc) { statusEl.textContent = "اكتب وصف نوع الملف"; return; }
        var issuedAt = (document.getElementById("uf-issued-at") || {}).value || "";
        var fd = new FormData();
        fd.append("patient_id", patient.id);
        fd.append("category", category);
        if (otherDesc) fd.append("other_description", otherDesc);
        if (issuedAt) fd.append("issued_at", issuedAt);
        fd.append("file", file);
        statusEl.textContent = say("بيرفع…", "جارٍ الرفع…");
        window.SSMPDDb.uploadPatientFile(fd).then(function () {
          if (me) window.SSMPDDb.logUsageActivity(me.id, "رفع مستند مريض", file.name + " (" + categoryLabel(category) + ")", "patient", patient.id).catch(function () {});
          T.show(say("اترفع الملف بنجاح، وهيبقى قيد المراجعة لحد ما مسؤول تاني يعتمده", "رُفع الملف، وسيبقى قيد المراجعة حتى يعتمده مسؤول آخر"));
          wrap.innerHTML = "";
          renderUploadForm(wrap, patient);
        }).catch(function (e) { statusEl.textContent = "خطأ: " + sayErr(e); });
      };
    }
  }

  function openNewPatientModal(container, onCreated) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>مريض جديد</h3><button class="modal-close">×</button></div>' +
      '<div class="field"><label>الاسم بالكامل</label><input id="np-name"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%B1%D9%82%D9%85%20%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->رقم الهاتف</label><input id=\"np-phone\" placeholder=\"01xxxxxxxxx\"></div>" + phoneOwnerField("np", "", "") +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A8%D8%B1%D9%8A%D8%AF%20%D8%A7%D9%84%D8%A5%D9%84%D9%83%D8%AA%D8%B1%D9%88%D9%86%D9%8A-->البريد الإلكتروني</label><input id=\"np-email\" type=\"email\" placeholder=\"name@example.com\"></div>" +
      '<div class="field"><label>الرقم القومي (اختياري)</label><input id="np-nid" maxlength="14"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B3%D9%86-->السن</label><input id=\"np-age\" type=\"number\" min=\"0\"></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D9%88%D8%B9-->النوع</label><select id=\"np-gender\"><option value=\"\">—</option><option value=\"male\">ذكر</option><option value=\"female\">أنثى</option></select></div>" +
      '<div class="field"><label>الرقم الطبي (اختياري)</label><input id="np-mrn"></div>' +
      '<div class="field"><label>جهة التعاقد (اختياري)</label><select id="np-contract"><option value="">مريض مباشر — بدون جهة</option></select><small style="display:block;margin-top:4px;color:var(--c-muted);">الربط يحسب فواتير المريض القادمة ضمن العقد، بدون كشف أي بيانات طبية للجهة.</small></div>' +
      "<button class=\"btn block\" id=\"np-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    var known=document.createElement('div'),lookupVersion=0;known.setAttribute('data-known-patients','');backdrop.querySelector('[data-phone-owner]').after(known);wirePhoneOwner(backdrop);
    backdrop.querySelector('#np-phone').onchange=function(){var phone=this.value,n=++lookupVersion;known.replaceChildren();if(!window.SSMPDDb.psychologyLookup||phone.replace(/[^0-9٠-٩]/g,'').length<8)return;window.SSMPDDb.psychologyLookup(phone).then(function(rows){if(n!==lookupVersion||!backdrop.isConnected)return;markPhoneOwnerRequired(backdrop,rows.length>0);known.innerHTML=(rows.length?'<p>ملفات مسجلة بنفس التليفون — لو ده نفس المريض افتح ملفه، ولو شخص تاني اختار «صاحب الرقم» فوق</p>':'')+rows.map(function(p,i){return '<button class="btn ghost" type="button" data-known="'+i+'">'+escapeHtml(p.full_name)+' — '+escapeHtml(p.patient_code)+'</button>';}).join('');known.querySelectorAll('[data-known]').forEach(function(b){b.onclick=function(){var p=rows[+b.dataset.known];backdrop.remove();if(onCreated)onCreated(p);else window.SSMPDRenderPatients.openPatientById(p.id);};});}).catch(function(){known.textContent='تعذر فحص الملفات الحالية. نراجع التكرار أيضًا عند الحفظ.';});};

    // عقود نشطة فقط: المريض الجديد لا يُنسب لجهة منتهية أو تحت تفاوض.
    window.SSMPDDb.listActiveContracts().then(function (contracts) {
      var select = document.getElementById("np-contract");
      if (!select) return;
      (contracts || []).forEach(function (c) {
        var name = c.contracting_entities && c.contracting_entities.name;
        select.innerHTML += '<option value="' + c.id + '">' + escapeHtml(name || "جهة تعاقد") + '</option>';
      });
    }).catch(function () { /* المريض يبقى مباشرًا لو الموديول لم يُفعّل بعد */ });

    onSave(backdrop, "#np-save", function () {
      var full_name = cleanPatientName(document.getElementById("np-name").value);
      var phone = document.getElementById("np-phone").value.trim();
      var email = document.getElementById("np-email").value.trim().toLowerCase();
      var national_id = document.getElementById("np-nid").value.trim();
      var age = document.getElementById("np-age").value.trim();
      var gender = document.getElementById("np-gender").value;
      var medical_record_no = document.getElementById("np-mrn").value.trim();
      var contract_id = document.getElementById("np-contract").value || undefined;
      if(full_name.split(/\s+/).filter(Boolean).length<2){T.show("اكتب اسم المريض من كلمتين على الأقل","error");return;}
      if(!phone||phone.replace(/[^0-9٠-٩]/g,"").length<8){T.show("اكتب رقم تليفون المريض","error");return;}
      if(age===""||!Number.isInteger(Number(age))||Number(age)<0||Number(age)>130){T.show("اكتب السن من صفر إلى130 سنة","error");return;}
      var po=readPhoneOwner(backdrop),poBox=backdrop.querySelector('[data-phone-owner]');
      if(poBox&&poBox.dataset.required&&!po.phone_owner){markPhoneOwnerRequired(backdrop,true);T.show("الرقم ده عليه ملف تاني — اختار صاحب الرقم","error");return;}
      if(po.phone_owner==="other"&&!po.phone_owner_note){T.show(say("اكتب صاحب الرقم مين (مثلاً: الأخ)", "اكتب صلة صاحب الرقم بالمريض (مثلًا: الأخ)"),"error");return;}
      return window.SSMPDDb.createPatientArchive({
        phone_owner: po.phone_owner || undefined, phone_owner_note: po.phone_owner_note || undefined,
        full_name: full_name, phone: phone, email: email || undefined, national_id: national_id || undefined,
        age: age || undefined, gender: gender || undefined, medical_record_no: medical_record_no || undefined,
        contract_id: contract_id
      })
        .then(function (res) {
          var savedPatient = res.patient || res;
          T.show("اتضاف المريض بكود " + (savedPatient.patient_code || ""));
          backdrop.remove();
          var created = { id: savedPatient.id, full_name: full_name, patient_code: savedPatient.patient_code };
          if (onCreated) onCreated(created);
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // «صاحب الرقم» (owner 2026-11-21): who the phone belongs to — required when the phone is already on another file.
  var PHONE_OWNERS = [["self","نفس المريض"],["husband","الزوج"],["wife","الزوجة"],["mother","الأم"],["father","الأب"],["other","أخرى"]];
  var PHONE_OWNER_TAG = { husband: "رقم الزوج", wife: "رقم الزوجة", mother: "رقم الأم", father: "رقم الأب" };
  function phoneOwnerTag(p) {
    if (!p || !p.phone_owner || p.phone_owner === "self") return "";
    var t = p.phone_owner === "other" ? ("رقم " + (p.phone_owner_note || "قريب")) : PHONE_OWNER_TAG[p.phone_owner];
    return ' <span class="po-tag" data-phone-owner-tag>' + escapeHtml(t || "") + "</span>";
  }
  function phoneOwnerField(prefix, current, note) {
    return '<div class="field" data-phone-owner="' + prefix + '"><label>صاحب الرقم</label><div class="po-chips">' +
      PHONE_OWNERS.map(function (o) { return '<button type="button" class="po-chip' + (current === o[0] ? " on" : "") + '" data-po="' + o[0] + '" aria-pressed="' + (current === o[0]) + '">' + o[1] + "</button>"; }).join("") +
      '</div><input class="po-note" data-po-note maxlength="60" placeholder="مثلاً: الأخ، الجدة" value="' + escapeHtml(note || "") + '"' + (current === "other" ? "" : " hidden") + '>' +
      '<small class="po-hint" data-po-hint hidden>الرقم ده عليه ملف تاني — لازم تختار صاحب الرقم.</small></div>';
  }
  function wirePhoneOwner(root) {
    var box = root.querySelector("[data-phone-owner]"); if (!box) return;
    box.addEventListener("click", function (e) {
      var b = e.target.closest && e.target.closest("[data-po]"); if (!b) return;
      var on = !b.classList.contains("on");
      box.querySelectorAll("[data-po]").forEach(function (x) { x.classList.remove("on"); x.setAttribute("aria-pressed", "false"); });
      if (on) { b.classList.add("on"); b.setAttribute("aria-pressed", "true"); }
      box.querySelector("[data-po-note]").hidden = !(on && b.dataset.po === "other");
      box.querySelector("[data-po-hint]").hidden = true;
    });
  }
  function readPhoneOwner(root) {
    var box = root.querySelector("[data-phone-owner]"), on = box && box.querySelector("[data-po].on");
    var v = on ? on.dataset.po : "", note = v === "other" ? box.querySelector("[data-po-note]").value.trim() : "";
    return { phone_owner: v || null, phone_owner_note: note || null };
  }
  function markPhoneOwnerRequired(root, required) {
    var box = root.querySelector("[data-phone-owner]"); if (!box) return;
    box.dataset.required = required ? "1" : "";
    box.querySelector("[data-po-hint]").hidden = !required || !!box.querySelector("[data-po].on");
  }

  function openEditPatientModal(patient, onSaved) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>تعديل بيانات المريض</h3><button class="modal-close">×</button></div>' +
      '<div class="field"><label>الاسم بالكامل</label><input id="ep-name" value="' + escapeHtml(patient.full_name || "") + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%B1%D9%82%D9%85%20%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->رقم الهاتف</label><input id=\"ep-phone\" value=\"" + escapeHtml(patient.phone || "") + '"></div>' + phoneOwnerField("ep", patient.phone_owner || "", patient.phone_owner_note || "") +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A8%D8%B1%D9%8A%D8%AF%20%D8%A7%D9%84%D8%A5%D9%84%D9%83%D8%AA%D8%B1%D9%88%D9%86%D9%8A-->البريد الإلكتروني</label><input id=\"ep-email\" type=\"email\" value=\"" + escapeHtml(patient.email || "") + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B3%D9%86-->السن</label><input id=\"ep-age\" type=\"number\" min=\"0\" value=\"" + escapeHtml(patient.age != null ? String(patient.age) : "") + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D9%88%D8%B9-->النوع</label><select id=\"ep-gender\">" +
        '<option value="" ' + (!patient.gender ? "selected" : "") + '>—</option>' +
        '<option value="male" ' + (patient.gender === "male" ? "selected" : "") + '>ذكر</option>' +
        '<option value="female" ' + (patient.gender === "female" ? "selected" : "") + '>أنثى</option>' +
      '</select></div>' +
      '<div class="field"><label>الرقم الطبي</label><input id="ep-mrn" value="' + escapeHtml(patient.medical_record_no || "") + '"></div>' +
      '<div class="field"><label>تاريخ آخر زيارة</label><input id="ep-visit" type="date" value="' + escapeHtml(patient.last_visit_date || "") + '"></div>' +
      "<button class=\"btn block\" id=\"ep-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    wirePhoneOwner(backdrop);
    function readDetails() {
      var val = function (id) { return document.getElementById(id).value.trim(); };
      var age = val("ep-age"), po = readPhoneOwner(backdrop);
      return { full_name: cleanPatientName(val("ep-name")), phone: val("ep-phone") || null, email: val("ep-email").toLowerCase() || null,
        age: age ? Number(age) : null, gender: document.getElementById("ep-gender").value || null, medical_record_no: val("ep-mrn") || null,
        last_visit_date: document.getElementById("ep-visit").value || null, phone_owner: po.phone_owner, phone_owner_note: po.phone_owner_note };
    }
    var opened = readDetails();
    onSave(backdrop, "#ep-save", function () {
      var full_name = cleanPatientName(document.getElementById("ep-name").value);
      var phone = document.getElementById("ep-phone").value.trim();
      var email = document.getElementById("ep-email").value.trim().toLowerCase();
      var age = document.getElementById("ep-age").value.trim();
      var gender = document.getElementById("ep-gender").value;
      var medical_record_no = document.getElementById("ep-mrn").value.trim();
      var last_visit_date = document.getElementById("ep-visit").value;
      if(full_name.split(/\s+/).filter(Boolean).length<2){T.show("اكتب اسم المريض من كلمتين على الأقل","error");return;}
      var patch = {
        full_name: full_name,
        phone: phone || null,
        email: email || null,
        age: age ? Number(age) : null,
        gender: gender || null,
        medical_record_no: medical_record_no || null,
        last_visit_date: last_visit_date || null
      };
      var epo = readPhoneOwner(backdrop);
      if (epo.phone_owner === "other" && !epo.phone_owner_note) { T.show(say("اكتب صاحب الرقم مين (مثلاً: الأخ)", "اكتب صلة صاحب الرقم بالمريض (مثلًا: الأخ)"), "error"); return; }
      patch.phone_owner = epo.phone_owner; patch.phone_owner_note = epo.phone_owner_note;
      var now = readDetails();
      Object.keys(patch).forEach(function (k) { if (now[k] === opened[k]) delete patch[k]; });
      if ("phone" in patch || "phone_owner" in patch || "phone_owner_note" in patch) { patch.phone_owner = epo.phone_owner; patch.phone_owner_note = epo.phone_owner_note; }
      if (!Object.keys(patch).length) { T.show(say("مفيش تعديل يتحفظ", "لا يوجد تعديل لحفظه")); backdrop.remove(); return; }
      return window.SSMPDDb.updatePatientRecord(patient.id, patch)
        .then(function () {
          T.show(say("اتحدثت بيانات المريض", "حُدِّثت بيانات المريض"));
          backdrop.remove();
          if (onSaved) onSaved();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // ---------- تعديل التاريخ الصحي الثابت (الأمراض المزمنة/العمليات/تاريخ العائلة) ----------
  /* Patient safety (2026-12-23): the form is built on a FRESH read of the file — a failed read shows an error with «إعادة المحاولة», never an
     empty form that would erase the record. A box is ticked only for has === true; what the person did not touch is written back as it was,
     and rows the form does not show (other names, e.g. the nurse's) are kept. */
  function openEditMedicalProfileModal(patient, _shown, onSaved) {
    var wait = document.createElement("div");
    wait.className = "modal-backdrop";
    wait.innerHTML = '<div class="modal"><div class="modal-head"><h3>تعديل التاريخ الصحي</h3><button class="modal-close" aria-label="إغلاق">×</button></div><div data-mp-state></div></div>';
    document.body.appendChild(wait);
    wait.querySelector(".modal-close").onclick = function () { wait.remove(); };
    var box = wait.querySelector("[data-mp-state]");
    (function load() {
      box.innerHTML = '<p class="loading" role="status">' + say('بيحمّل التاريخ الصحي…', 'جارٍ تحميل التاريخ الصحي…') + '</p>';
      new Promise(function (ok) { ok(window.SSMPDDb.getPatientMedicalProfile(patient.id)); }).then(function (profile) {
        if (!wait.isConnected) return;
        wait.remove();
        medicalProfileForm(patient, profile, onSaved);
      }).catch(function () {
        if (!wait.isConnected) return;
        box.innerHTML = '<div class="err-msg" role="alert">تعذّر تحميل التاريخ الصحي. لم يتغيّر شيء في ملف المريض.</div><button type="button" class="btn block" data-mp-retry>إعادة المحاولة</button>';
        box.querySelector("[data-mp-retry]").onclick = load;
      });
    })();
  }

  function medicalProfileForm(patient, profile, onSaved) {
    profile = profile || {};
    var list = function (v) { return Array.isArray(v) ? v : []; };
    var chronicWas = list(profile.chronic_conditions), surgeriesWas = list(profile.surgeries), familyWas = list(profile.family_history);
    var chronicByKey = {};
    chronicWas.forEach(function (c) { if (c && (!chronicByKey[c.name] || c.has === true)) chronicByKey[c.name] = c; });
    var known = CHRONIC_CONDITIONS.map(function (cc) { return cc.key; });
    var SM = window.SSMPDSmoking, smokeWas = SM && SM.entry(chronicWas), readSmoke = null, smokeStart = "";
    var others = chronicWas.filter(function (c) { return c && c.has === true && known.indexOf(c.name) < 0 && !(SM && SM.isName(c.name)); }).map(function (c) { return c.name; });
    var shownSurgery = function (x) { return !!(x && x.has); };
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    var html = '<div class="modal"><div class="modal-head"><h3>تعديل التاريخ الصحي</h3><button class="modal-close">×</button></div>';
    html += '<p style="font-size:12px;color:var(--c-muted);margin:0 0 12px;">الطبيب والتخصص والقياسات تُسجّل داخل كل زيارة حتى يظل تاريخها دقيقًا.</p>';
    html += '<div class="field"><label>الأمراض المزمنة</label>';
    CHRONIC_CONDITIONS.forEach(function (cc) {
      if (SM && cc.key === "smoking") { html += '<div style="border:1px solid var(--c-border,#E9ECF1);border-radius:12px;padding:8px 10px;margin-bottom:8px;"><div style="font-size:12px;margin-bottom:6px;">' + cc.label + '</div><div data-mp-smoking></div></div>'; return; }
      var existing = chronicByKey[cc.key], has = !!existing && existing.has === true;
      html += '<div style="display:flex;align-items:center;gap:8px;margin-bottom:4px;">' +
        '<label style="display:flex;align-items:center;gap:4px;min-width:130px;font-size:12px;">' +
        '<input type="checkbox" data-chronic-check="' + cc.key + '" ' + (has ? "checked" : "") + '> ' + cc.label + '</label>' +
        '<input data-chronic-med="' + cc.key + '" placeholder="الدواء (اختياري)" style="flex:1;" value="' + escapeHtml(has ? existing.medication || "" : "") + '">' +
        '</div>';
    });
    if (others.length) html += '<p style="font-size:12px;color:var(--c-muted);margin:6px 0 0;" data-mp-others>مسجّل أيضًا (يبقى كما هو): ' + escapeHtml(others.join("، ")) + '</p>';
    html += '</div>';

    html += '<div class="field"><label>العمليات الجراحية</label><div data-surgeries-list></div>' +
      '<button type="button" class="btn ghost sm" data-add-surgery-row="1">+ إضافة عملية</button></div>';

    html += '<div class="field"><label>تاريخ مرضي بالعائلة</label><div data-family-list></div>' +
      "<button type=\"button\" class=\"btn ghost sm\" data-add-family-row=\"1\"> <!--ssmpd-i18n:%2B%20%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->+ إضافة</button></div>";

    html += "<button class=\"btn block\" id=\"mp-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    backdrop.innerHTML = html;
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    if (SM) { readSmoke = SM.fields(backdrop.querySelector("[data-mp-smoking]"), smokeWas); smokeStart = JSON.stringify(readSmoke()); }
    var surgeriesList = backdrop.querySelector("[data-surgeries-list]");
    var familyList = backdrop.querySelector("[data-family-list]");

    function addSurgeryRow(name, notes, was) {
      var row = document.createElement("div");
      row.__was = was || null;
      row.style.cssText = "display:flex;gap:6px;margin-bottom:4px;";
      row.innerHTML = '<input data-surgery-name placeholder="اسم العملية" style="flex:1;" value="' + escapeHtml(name || "") + '">' +
        "<input data-surgery-notes placeholder=\"ملاحظات\" data-i18n-placeholder=\"%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA\" data-i18n-placeholder=\"%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA\" style=\"flex:1;\" value=\"" + escapeHtml(notes || "") + '">' +
        "<button type=\"button\" class=\"btn danger sm\" data-remove-row=\"1\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>";
      row.querySelector("[data-remove-row]").onclick = function () { row.remove(); };
      surgeriesList.appendChild(row);
      row.__start = rowValues(row);
    }
    function addFamilyRow(disease, was) {
      var row = document.createElement("div");
      row.__was = was || null;
      row.style.cssText = "display:flex;gap:6px;margin-bottom:4px;";
      row.innerHTML = '<input data-family-disease placeholder="المرض" style="flex:1;" value="' + escapeHtml(disease || "") + '">' +
        "<button type=\"button\" class=\"btn danger sm\" data-remove-row=\"1\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>";
      row.querySelector("[data-remove-row]").onclick = function () { row.remove(); };
      familyList.appendChild(row);
      row.__start = rowValues(row);
    }
    function rowValues(row) { return JSON.stringify([].map.call(row.querySelectorAll("input"), function (i) { return i.value; })); }
    surgeriesWas.filter(shownSurgery).forEach(function (x) { addSurgeryRow(x.name, x.notes, x); });
    familyWas.filter(shownSurgery).forEach(function (x) { addFamilyRow(x.disease, x); });
    /* the saved list in its own order: hidden items as they were, shown ones as edited (or as they were when untouched), removed ones gone, new ones last */
    function merged(was, container, read) {
      var rows = [].slice.call(container.children), out = [];
      var value = function (row) { if (row.__was && rowValues(row) === row.__start) return row.__was; var v = read(row); return v ? Object.assign({}, row.__was || {}, v) : null; };
      was.forEach(function (x) {
        if (!shownSurgery(x)) { out.push(x); return; }
        var row = rows.filter(function (r) { return r.__was === x; })[0], v = row && value(row);
        if (v) out.push(v);
      });
      rows.forEach(function (r) { if (!r.__was) { var v = value(r); if (v) out.push(v); } });
      return out;
    }
    backdrop.querySelector("[data-add-surgery-row]").onclick = function () { addSurgeryRow("", ""); };
    backdrop.querySelector("[data-add-family-row]").onclick = function () { addFamilyRow(""); };

    onSave(backdrop, "#mp-save", function () {
      var state = function (key) {
        var on = backdrop.querySelector('[data-chronic-check="' + key + '"]').checked;
        return { has: on, medication: on ? backdrop.querySelector('[data-chronic-med="' + key + '"]').value.trim() : "" };
      };
      var chronic_conditions = chronicWas.map(function (c) {
        if (!c || known.indexOf(c.name) < 0 || chronicByKey[c.name] !== c || (SM && SM.isName(c.name))) return c;
        var now = state(c.name), was = c.has === true;
        if (now.has === was && (!was || now.medication === String(c.medication || "").trim())) return c;
        return Object.assign({}, c, now);
      });
      var smoke = readSmoke && readSmoke();
      if (smoke && JSON.stringify(smoke) !== smokeStart) {
        var bad = SM.problem(smoke); if (bad) { T.show(bad, "error"); return; }
        var entry = Object.assign({ medication: "" }, smokeWas || {}, smoke, { name: "smoking", has: smoke.status === "current", recorded_by: (me && me.id) || null, recorded_by_name: (me && me.name) || "", recorded_at: new Date().toISOString() });
        var at = chronic_conditions.indexOf(smokeWas);
        chronic_conditions = chronic_conditions.map(function (c, i) { return i === at ? entry : c; }).filter(function (c) { return c === entry || !(c && SM.isName(c.name)); });
        if (at < 0) chronic_conditions.push(entry);
      }
      known.forEach(function (key) { if (SM && key === "smoking") return; if (!chronicByKey[key]) { var now = state(key); if (now.has) chronic_conditions.push({ name: key, has: true, medication: now.medication }); } });
      var surgeriesOut = merged(surgeriesWas, surgeriesList, function (row) {
        var name = row.querySelector("[data-surgery-name]").value.trim();
        return name ? { name: name, notes: row.querySelector("[data-surgery-notes]").value.trim(), has: true } : null;
      });
      var familyOut = merged(familyWas, familyList, function (row) {
        var disease = row.querySelector("[data-family-disease]").value.trim();
        return disease ? { disease: disease, has: true } : null;
      });
      var patch = {
        chronic_conditions: chronic_conditions,
        surgeries: surgeriesOut,
        family_history: familyOut
      };
      if (JSON.stringify([chronic_conditions, surgeriesOut, familyOut]) === JSON.stringify([chronicWas, surgeriesWas, familyWas])) { T.show(say("مفيش تعديل يتحفظ", "لا يوجد تعديل لحفظه")); backdrop.remove(); return; }
      return window.SSMPDDb.savePatientMedicalProfile(patient.id, patch, me && me.id, profile.updated_at || null).then(function () {
        T.show(say("اتحدثت البيانات الطبية", "حُدِّثت البيانات الطبية"));
        backdrop.remove();
        if (onSaved) onSaved();
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // ---------- إضافة/تعديل زيارة في سجل الزيارات ----------
  // existingVisit فاضي = وضع "إضافة"، وموجود = وضع "تعديل" (بيتعبّى بالقيم الحالية)
  function openVisitFormModal(patient, existingVisit, onSaved) {
    var v = existingVisit || {};
    var isEdit = !!existingVisit;
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل الزيارة" : "زيارة جديدة") + '</h3><button class="modal-close">×</button></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%B2%D9%8A%D8%A7%D8%B1%D8%A9-->تاريخ الزيارة</label><input id=\"vs-date\" type=\"date\" value=\"" + (v.visit_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      '<div class="field"><label>رقم الزيارة</label><input id="vs-number" value="' + escapeHtml(v.visit_number || '') + '"></div>' +
      '<div class="field"><label>جهة التعاقد لهذه الزيارة</label><select id="vs-contract"><option value="">' + say('مريض مباشر — بدون جهة تعاقد', 'مريض مباشر، بدون جهة تعاقد') + '</option></select><p style="font-size:11px;color:var(--c-muted);margin:5px 0 0;">تظهر هنا العقود النشطة المرتبطة بالمريض فقط.</p></div>' +
      '<div class="field"><label>الشكوى</label><input id="vs-complaint" value="' + escapeHtml(v.complaint || '') + '"></div>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;">' +
      "<div class=\"field\" style=\"flex:1;min-width:170px;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8-->الطبيب</label><input id=\"vs-doctor\" value=\"" + escapeHtml(v.doctor_name || '') + '"></div>' +
      "<div class=\"field\" style=\"flex:1;min-width:170px;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</label><input id=\"vs-specialty\" value=\"" + escapeHtml(v.specialty || '') + '"></div>' +
      '</div>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;">' +
      '<div class="field" style="flex:1;min-width:110px;"><label>ضغط الدم</label><input id="vs-bp" value="' + escapeHtml(v.blood_pressure || '') + '"></div>' +
      '<div class="field" style="flex:1;min-width:110px;"><label>سكر الدم</label><input id="vs-sugar" value="' + escapeHtml(v.blood_sugar || '') + '"></div>' +
      '<div class="field" style="flex:1;min-width:110px;"><label>النبض</label><input id="vs-pulse" value="' + escapeHtml(v.pulse || '') + '"></div>' +
      '<div class="field" style="flex:1;min-width:110px;"><label>الوزن</label><input id="vs-weight" value="' + escapeHtml(v.weight || '') + '"></div>' +
      '<div class="field" style="flex:1;min-width:110px;"><label>نسبة الأكسجين</label><input id="vs-oxygen" value="' + escapeHtml(v.oxygen_percent || '') + '"></div>' +
      '</div>' +
      '<div class="field"><label>خطة الأدوية</label><p style="font-size:12px;color:var(--c-muted);margin:0 0 8px;">أضف الدواء ومواعيده ليظهر للمريض في جدول الجرعات.</p><div id="vs-medication-list"></div><button type="button" class="btn ghost sm" id="vs-add-medication">+ إضافة دواء</button></div>' +
      '<div class="field"><label>ملاحظات دوائية إضافية</label><input id="vs-meds" value="' + escapeHtml(v.medications || '') + '"></div>' +
      '<div class="field"><label>الأشعة</label><input id="vs-xrays" value="' + escapeHtml(v.xrays || '') + '"></div>' +
      '<div class="field"><label>التحاليل</label><input id="vs-labs" value="' + escapeHtml(v.labs || '') + '"></div>' +
      '<div class="field"><label>توصيات أخرى</label><input id="vs-other" value="' + escapeHtml(v.other_recommendations || '') + '"></div>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;">' +
      '<div class="field" style="flex:1;min-width:160px;"><label>تاريخ المتابعة</label><input id="vs-followup" type="date" value="' + (v.follow_up_date || '') + '"></div>' +
      '<div class="field" style="flex:1;min-width:130px;"><label>وقت المتابعة</label><input id="vs-followup-time" type="time" value="' + escapeHtml(v.follow_up_time ? String(v.follow_up_time).slice(0, 5) : '') + '"></div>' +
      '</div>' +
      '<div id="vs-reschedule-wrap" class="field" style="display:' + (isEdit && v.follow_up_date ? 'block' : 'none') + ';border:1px solid var(--c-border);border-radius:10px;padding:10px;">' +
      '<label>في حالة تأجيل الموعد، اختر السبب</label>' +
      '<select id="vs-reschedule-reason"><option value="">بدون تأجيل</option><option value="emergency">ظروف طارئة</option><option value="clinic_delay">تأخر العيادة</option><option value="doctor_schedule">تعديل جدول الطبيب</option><option value="patient_request">بناءً على طلب المريض</option><option value="other">سبب آخر</option></select>' +
      '<input id="vs-reschedule-note" placeholder="اكتب السبب الآخر" value="' + escapeHtml(v.follow_up_reschedule_note || '') + '" style="margin-top:8px;display:none;">' +
      '<p id="vs-reschedule-preview" style="display:none;margin:8px 0 0;font-size:12px;line-height:1.8;color:var(--c-muted);"></p></div>' +
      '<div class="field" style="border-top:1px solid var(--c-border);padding-top:10px;">' +
      '<label style="display:flex;align-items:center;gap:8px;font-weight:normal;"><input type="checkbox" id="vs-referred" ' + (v.referred_to_other_doctor ? "checked" : "") + '> محوّل لطبيب آخر</label>' +
      '<input id="vs-referred-doctor" placeholder="اسم الطبيب المحوّل له" value="' + escapeHtml(v.referred_doctor_name || '') + '" style="margin-top:8px;' + (v.referred_to_other_doctor ? "" : "display:none;") + '"></div>' +
      "<button class=\"btn block\" id=\"vs-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    var contractSelect = backdrop.querySelector("#vs-contract");
    if (v.contract_id) { var kept = document.createElement("option"); kept.value = v.contract_id; kept.textContent = "جهة التعاقد المسجّلة على الزيارة"; contractSelect.appendChild(kept); contractSelect.value = v.contract_id; }
    window.SSMPDDb.listContractsForPatientVisit(patient.id).then(function (contracts) {
      (contracts || []).forEach(function (contract) {
        var opt = document.createElement("option");
        opt.value = contract.contract_id;
        opt.textContent = contract.entity_name + " — حتى " + (contract.end_date || "مفتوح");
        var same = Array.from(contractSelect.options).filter(function (o) { return o.value === String(contract.contract_id); })[0];
        if (same) same.textContent = opt.textContent; else contractSelect.appendChild(opt);
      });
      if (isEdit) return;   // an old visit keeps what it has: never give it today's contract by itself
      var preferred = v.contract_id || ((contracts || []).filter(function (c) { return c.is_current_patient_contract; })[0] || {}).contract_id;
      if (preferred) contractSelect.value = preferred;
    }).catch(function () { /* عدم تعطيل الزيارة لو تحديث القاعدة لم يُشغّل بعد */ });

    var medicationList = backdrop.querySelector("#vs-medication-list");
    function addMedicationRow(m) {
      m = m || {};
      var row = document.createElement("div");
      row.className = "visit-medication-row";
      row.style.cssText = "border:1px solid var(--c-border);border-radius:10px;padding:8px;margin-bottom:8px;display:grid;gap:7px;";
      row.innerHTML = '<div style="display:flex;gap:7px;flex-wrap:wrap;"><input data-med-name placeholder="اسم الدواء" value="' + escapeHtml(m.medicine_name || '') + '" style="flex:2;min-width:150px;"><input data-med-strength placeholder="التركيز" value="' + escapeHtml(m.strength || '') + '" style="flex:1;min-width:100px;"><input data-med-dosage placeholder="الجرعة" value="' + escapeHtml(m.dosage || '') + '" style="flex:1;min-width:100px;"></div><div style="display:flex;gap:7px;flex-wrap:wrap;align-items:end;"><label style="flex:1;min-width:95px;font-size:12px;">كل <input data-med-every type="number" min="1" max="31" value="' + escapeHtml(m.frequency_hours || 8) + "\"></label><label style=\"flex:1;min-width:95px;font-size:12px;\">وحدة <select data-med-unit><option value=\"hours\">ساعة</option><option value=\"days\"> <!--ssmpd-i18n:%D9%8A%D9%88%D9%85-->يوم</option></select></label><label style=\"flex:1;min-width:95px;font-size:12px;\">لمدة <input data-med-duration type=\"number\" min=\"1\" max=\"365\" value=\"" + escapeHtml(m.duration_days || 1) + "\"> <!--ssmpd-i18n:%D9%8A%D9%88%D9%85--> يوم</label><label style=\"flex:1;min-width:125px;font-size:12px;\">البداية <input data-med-start-date type=\"date\" value=\"" + escapeHtml(m.start_date || (v.visit_date || new Date().toISOString().slice(0, 10))) + '"></label><label style="flex:1;min-width:100px;font-size:12px;">الساعة <input data-med-start-time type="time" value="' + escapeHtml(m.start_time ? String(m.start_time).slice(0, 5) : '08:00') + "\"></label><button type=\"button\" class=\"btn danger sm\" data-remove-med> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div><input data-med-instructions placeholder=\"تعليمات إضافية للمريض\" value=\"" + escapeHtml(m.instructions || '') + '">';
      row.querySelector("[data-med-unit]").value = m.frequency_hours && m.frequency_hours % 24 === 0 && m.frequency_hours >= 24 ? "days" : "hours";
      if (row.querySelector("[data-med-unit]").value === "days") row.querySelector("[data-med-every]").value = Math.max(1, Math.round((m.frequency_hours || 24) / 24));
      row.querySelector("[data-remove-med]").onclick = function () { row.remove(); };
      medicationList.appendChild(row);
    }
    function collectMedications() {
      var out = [], invalid = false;
      medicationList.querySelectorAll(".visit-medication-row").forEach(function (row) {
        var name = row.querySelector("[data-med-name]").value.trim();
        if (!name) return;
        var every = Number(row.querySelector("[data-med-every]").value), unit = row.querySelector("[data-med-unit]").value, duration = Number(row.querySelector("[data-med-duration]").value);
        var hours = unit === "days" ? every * 24 : every;
        if (!Number.isInteger(hours) || hours < 1 || hours > 336 || !Number.isInteger(duration) || duration < 1 || duration > 365) { invalid = true; return; }
        out.push({ medicine_name:name, strength:row.querySelector("[data-med-strength]").value.trim(), dosage:row.querySelector("[data-med-dosage]").value.trim(), frequency_hours:hours, duration_days:duration, start_date:row.querySelector("[data-med-start-date]").value || null, start_time:row.querySelector("[data-med-start-time]").value || null, instructions:row.querySelector("[data-med-instructions]").value.trim(), status:"active" });
      }); return { medications:out, invalid:invalid };
    }
    backdrop.querySelector("#vs-add-medication").onclick = function () { addMedicationRow(); };
    /* medicines of an existing visit: until they are on the screen, saving is refused (saving an empty list would erase them) */
    var medsOpened = null, medsFailed = false;
    function loadMedications() {
      medsFailed = false;
      var addMed = backdrop.querySelector("#vs-add-medication"); addMed.disabled = true;
      var note = document.createElement("p"); note.setAttribute("data-med-load", ""); note.setAttribute("role", "status"); note.style.cssText = "font-size:12px;color:var(--c-muted);margin:0 0 8px;"; note.textContent = say("بيحمّل أدوية الزيارة…", "جارٍ تحميل أدوية الزيارة…"); medicationList.prepend(note);
      new Promise(function (ok) { ok(window.SSMPDDb.listVisitMedications(v.id)); }).then(function (rows) {
        note.remove();
        (rows || []).filter(function (m) { return !m.dose_until; }).forEach(addMedicationRow);   // a stopped one stays on the server with its records
        medsOpened = JSON.stringify(collectMedications());
        addMed.disabled = false;
      }).catch(function () {
        medsFailed = true;
        note.className = "err-msg"; note.setAttribute("role", "alert"); note.style.cssText = ""; note.textContent = "تعذّر تحميل أدوية الزيارة. لا يمكن الحفظ قبل تحميلها. ";
        var retry = document.createElement("button"); retry.type = "button"; retry.className = "btn ghost sm"; retry.textContent = "إعادة المحاولة"; retry.setAttribute("data-med-retry", "");
        retry.onclick = function () { note.remove(); loadMedications(); };
        note.appendChild(retry);
      });
    }
    if (isEdit) {
      loadMedications();
      window.SSMPDDb.listVisitMedicationDoseCompletions(v.id).then(function (rows) { var taken=(rows||[]).filter(function(x){return x.status==="taken";}).length, missed=(rows||[]).filter(function(x){return x.status==="missed";}).length, report=document.createElement("p"); report.style.cssText="font-size:12px;color:var(--c-muted);margin:0 0 10px;"; report.textContent="التزام المريض المسجل: "+taken+" جرعة تم أخذها، "+missed+" جرعة لم تُؤخذ."; medicationList.parentNode.insertBefore(report,medicationList); }).catch(function(){});
    }

    var referredBox = document.getElementById("vs-referred");
    var referredDoctorInput = document.getElementById("vs-referred-doctor");
    referredBox.onchange = function () { referredDoctorInput.style.display = referredBox.checked ? "" : "none"; };
    var followUpDate = document.getElementById("vs-followup");
    var followUpTime = document.getElementById("vs-followup-time");
    var rescheduleWrap = document.getElementById("vs-reschedule-wrap");
    var rescheduleReason = document.getElementById("vs-reschedule-reason");
    var rescheduleNote = document.getElementById("vs-reschedule-note");
    var reschedulePreview = document.getElementById("vs-reschedule-preview");
    function updateRescheduleUi() {
      var oldTime = v.follow_up_time ? String(v.follow_up_time).slice(0, 5) : "";
      var changed = isEdit && !!v.follow_up_date && (followUpDate.value !== (v.follow_up_date || "") || followUpTime.value !== oldTime);
      rescheduleWrap.style.display = changed ? "block" : "none";
      rescheduleNote.style.display = rescheduleReason.value === "other" ? "" : "none";
      if (changed && rescheduleReason.value && followUpDate.value) {
        reschedulePreview.style.display = "block";
        reschedulePreview.textContent = followUpMessage(followUpDate.value, followUpTime.value, rescheduleReason.value, rescheduleNote.value.trim());
      } else reschedulePreview.style.display = "none";
    }
    followUpDate.onchange = updateRescheduleUi;
    followUpTime.onchange = updateRescheduleUi;
    rescheduleReason.onchange = updateRescheduleUi;
    rescheduleNote.oninput = updateRescheduleUi;

    var VISIT_INPUTS = { visit_date: "vs-date", visit_number: "vs-number", contract_id: "vs-contract", complaint: "vs-complaint", doctor_name: "vs-doctor", specialty: "vs-specialty",
      blood_pressure: "vs-bp", blood_sugar: "vs-sugar", pulse: "vs-pulse", weight: "vs-weight", oxygen_percent: "vs-oxygen", medications: "vs-meds", xrays: "vs-xrays", labs: "vs-labs", other_recommendations: "vs-other" };
    function visitInputs() {
      var out = {};
      Object.keys(VISIT_INPUTS).forEach(function (k) { out[k] = backdrop.querySelector("#" + VISIT_INPUTS[k]).value.trim(); });
      out.follow_up_date = followUpDate.value; out.follow_up_time = followUpTime.value;
      out.referred = referredBox.checked; out.referred_doctor_name = referredDoctorInput.value.trim();
      return out;
    }
    var visitOpened = visitInputs();

    onSave(backdrop, "#vs-save", function () {
      if (isEdit && medsOpened === null) { T.show(medsFailed ? say("أدوية الزيارة ما اتحمّلتش. دوس «إعادة المحاولة» الأول.", "لم تُحمَّل أدوية الزيارة. اضغط «إعادة المحاولة» أولًا.") : say("استنى تحميل أدوية الزيارة", "انتظر تحميل أدوية الزيارة"), "error"); return; }
      var medicationResult = collectMedications();
      var referred = referredBox.checked;
      var referredDoctorName = referredDoctorInput.value.trim();
      var newFollowUpDate = followUpDate.value || null;
      var newFollowUpTime = followUpTime.value || null;
      var oldFollowUpTime = v.follow_up_time ? String(v.follow_up_time).slice(0, 5) : null;
      var followupChanged = isEdit && !!v.follow_up_date && (newFollowUpDate !== (v.follow_up_date || null) || newFollowUpTime !== oldFollowUpTime);
      var reason = rescheduleReason.value || null;
      var reasonNote = rescheduleNote.value.trim() || null;
      if (referred && !referredDoctorName) { T.show("اكتب اسم الطبيب المحوّل له", "error"); return; }
      if (followupChanged && !reason) { T.show("اختر سبب تأجيل الموعد", "error"); return; }
      if (followupChanged && reason === "other" && !reasonNote) { T.show("اكتب سبب التأجيل", "error"); return; }
      if (medicationResult.invalid) { T.show("راجع دورية ومدة كل دواء", "error"); return; }
      var patch = {
        visit_date: document.getElementById("vs-date").value || new Date().toISOString().slice(0, 10),
        visit_number: document.getElementById("vs-number").value.trim() || null,
        contract_id: contractSelect.value || null,
        complaint: document.getElementById("vs-complaint").value.trim() || null,
        doctor_name: document.getElementById("vs-doctor").value.trim() || null,
        specialty: document.getElementById("vs-specialty").value.trim() || null,
        blood_pressure: document.getElementById("vs-bp").value.trim() || null,
        blood_sugar: document.getElementById("vs-sugar").value.trim() || null,
        pulse: document.getElementById("vs-pulse").value.trim() || null,
        weight: document.getElementById("vs-weight").value.trim() || null,
        oxygen_percent: document.getElementById("vs-oxygen").value.trim() || null,
        medications: document.getElementById("vs-meds").value.trim() || null,
        xrays: document.getElementById("vs-xrays").value.trim() || null,
        labs: document.getElementById("vs-labs").value.trim() || null,
        other_recommendations: document.getElementById("vs-other").value.trim() || null,
        follow_up_date: newFollowUpDate,
        follow_up_time: newFollowUpTime,
        referred_to_other_doctor: referred,
        referred_doctor_name: referred ? referredDoctorName : null
      };
      if (!newFollowUpDate) {
        patch.follow_up_status = null;
        patch.follow_up_reschedule_reason = null;
        patch.follow_up_reschedule_note = null;
        patch.follow_up_patient_message = null;
        patch.follow_up_rescheduled_at = null;
      } else if (followupChanged) {
        patch.follow_up_status = "rescheduled";
        patch.follow_up_reschedule_reason = reason;
        patch.follow_up_reschedule_note = reasonNote;
        patch.follow_up_patient_message = followUpMessage(newFollowUpDate, newFollowUpTime, reason, reasonNote);
        patch.follow_up_rescheduled_at = new Date().toISOString();
        patch.follow_up_status_at = new Date().toISOString();
      } else if (!isEdit || !v.follow_up_date) {
        patch.follow_up_status = "pending";
      }
      // لو "محوّل لطبيب آخر" اتفعّل جديد في الزيارة دي (مكانش مفعّل قبل كده) —
      // بنعمل ليد جديد بمصدر "تحويل من طبيب العيادة" عشان الريسبشن/خدمة
      // العملاء يحجزوا معاد جديد. لو الزيارة كانت أصلاً محوّلة (تعديل)، مش
      // بنكرر إنشاء الليد تاني.
      var shouldCreateReferralLead = referred && !(isEdit && v.referred_to_other_doctor);
      /* editing: write only what the person changed, so saving without a change leaves the record exactly as it was */
      var medsSame = isEdit && JSON.stringify(medicationResult) === medsOpened;
      if (isEdit) {
        var now = visitInputs(), same = function (k) { return now[k] === visitOpened[k]; };
        Object.keys(VISIT_INPUTS).forEach(function (k) { if (same(k)) delete patch[k]; });
        if (same("follow_up_date") && same("follow_up_time")) Object.keys(patch).forEach(function (k) { if (k.indexOf("follow_up_") === 0) delete patch[k]; });
        if (same("referred") && same("referred_doctor_name")) { delete patch.referred_to_other_doctor; delete patch.referred_doctor_name; }
        if (medsSame && !Object.keys(patch).length) { T.show(say("مفيش تعديل يتحفظ", "لا يوجد تعديل لحفظه")); backdrop.remove(); return; }
      }
      var req = !isEdit ? window.SSMPDDb.addPatientVisit(patient.id, identify(patch, null, backdrop), me && me.id) :
        Object.keys(patch).length ? window.SSMPDDb.updatePatientVisit(existingVisit.id, patch) : Promise.resolve(existingVisit);
      return req.then(function (savedVisit) {
        if (medsSame) return savedVisit;
        return window.SSMPDDb.setVisitMedications(savedVisit.id, medicationResult.medications).then(function () { return savedVisit; });
      }).then(function () {
        if (shouldCreateReferralLead) {
          return window.SSMPDDb.createDoctorReferralLead(patient.id, referredDoctorName).then(function () {
            T.show(isEdit ? say("اتحدثت الزيارة، واتعمل ليد تحويل جديد", "حُدِّثت الزيارة، وأُنشئ طلب تحويل جديد") : say("اتضافت الزيارة، واتعمل ليد تحويل جديد", "أُضيفت الزيارة، وأُنشئ طلب تحويل جديد"));
          }).catch(function () {
            T.show(isEdit ? say("اتحدثت الزيارة، بس فشل إنشاء ليد التحويل", "حُدِّثت الزيارة، لكن تعذّر إنشاء طلب التحويل") : say("اتضافت الزيارة، بس فشل إنشاء ليد التحويل", "أُضيفت الزيارة، لكن تعذّر إنشاء طلب التحويل"), "error");
          });
        }
        T.show(isEdit ? say("اتحدثت الزيارة", "حُدِّثت الزيارة") : say("اتضافت الزيارة", "أُضيفت الزيارة"));
      }).then(function () {
        backdrop.remove();
        if (onSaved) onSaved();
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // ---------- فورم "تقرير طبي" (إنشاء/تعديل) — نص حر، بيتطبع بشكل الفورم الرسمي ----------
  // «التقرير الطبي» v2 (owner 2026-12-15): the new form lives in patient-medical-report.js (doctor from the center's list, عربي / English /
  // الاتنين, approval). The old form below stays as the fallback while the server has no medical_report_context yet.
  function openMedicalReportFormModal(patient, existingReport, onSaved) {
    var MR = window.SSMPDMedicalReport;
    if (MR && MR.openForm) return MR.openForm(patient, existingReport, onSaved, { fallback: function () { legacyMedicalReportFormModal(patient, existingReport, onSaved); } });
    return legacyMedicalReportFormModal(patient, existingReport, onSaved);
  }
  function legacyMedicalReportFormModal(patient, existingReport, onSaved) {
    var r = existingReport || {};
    var isEdit = !!existingReport;
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل التقرير الطبي" : "تقرير طبي جديد") + '</h3><button class="modal-close">×</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:-6px 0 10px;">المريض: ' + escapeHtml(patient.full_name) + (patient.age != null ? (' — ' + patient.age + ' عام') : '') + '</p>' +
      '<div class="field"><label>تاريخ التقرير</label><input id="mr-date" type="date" value="' + (r.report_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      '<div class="field"><label>التخصص (اختياري — ' + say('لتمييز التقارير لو أكتر من تقرير لنفس المريض', 'لتمييز التقارير إذا تعددت للمريض نفسه') + ')</label><input id="mr-specialty" type="text" placeholder="مثال: عظام" value="' + escapeHtml(r.specialty || '') + '"></div>' +
      '<div class="field"><label>نص التقرير</label><textarea id="mr-body" rows="10" placeholder="' + say('اكتب نص التقرير كامل زي ما هيتطبع بالظبط...', 'اكتب نص التقرير كاملًا كما سيُطبع...') + '">' + escapeHtml(r.body_text || '') + '</textarea></div>' +
      '<p style="font-size:11px;color:var(--c-muted);">' + say('هيتطبع باسم', 'سيُطبع باسم') + ' "المدير الطبي: ' + escapeHtml(r.doctor_name || 'د.دينا حسني') + '" ' + say('تلقائي في نهاية التقرير.', 'تلقائيًا في نهاية التقرير.') + '</p>' +
      "<button class=\"btn block\" id=\"mr-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    onSave(backdrop, "#mr-save", function () {
      var body = document.getElementById("mr-body").value.trim();
      if (!body) { T.show(say("اكتب نص التقرير الأول", "اكتب نص التقرير أولًا"), "error"); return; }
      var patch = {
        report_date: document.getElementById("mr-date").value || new Date().toISOString().slice(0, 10),
        specialty: document.getElementById("mr-specialty").value.trim(),
        body_text: body,
        doctor_name: r.doctor_name || "د.دينا حسني"
      };
      identify(patch, existingReport, backdrop);
      return window.SSMPDDb.saveMedicalReport(patient.id, patch, me && me.id).then(function () {
        T.show(isEdit ? say("اتحدث التقرير", "حُدِّث التقرير") : say("اتحفظ التقرير", "حُفظ التقرير"));
        backdrop.remove();
        if (onSaved) onSaved();
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // ---------- كود ICD-11 على خانة التشخيص (المالك 2026-12-04) — icd11-picker.js ----------
  function attachIcd11(inputId, code) {
    var el = document.getElementById(inputId);
    return (el && window.SSMPDIcd11) ? window.SSMPDIcd11.attach(el, { code: code || null }) : null;
  }
  function icd11Patch(ctl) { return ctl ? ctl.patch() : {}; }
  function icd11Label(row) {
    return row && row.diagnosis_icd_code ? row.diagnosis_icd_code + " · " : "";
  }

  // ---------- فورم روشتة (Prescription) — إنشاء/تعديل، نفس نمط تقرير طبي ----------
  // «الروشتة» (owner 2026-12-22): the new form, saved screen and print live in patient-rx-form.js, loaded when opened. The old form below stays as the fallback
  // while the server has no rx_form_context yet (patient-rx-form.js calls it by itself then).
  function withRxForm() {
    window.SSMPDLazy.css("assets/css/rx-form.css?v=h-0500b6695bbb").catch(function () { /* the form works without its styles */ });
    return window.SSMPDLazy.script(["assets/js/patients/patient-rx-form.js?v=h-3f6716c46e05"]).then(function () { return window.SSMPDRxForm; });
  }
  function rxKit(fallback) { return { bg: PRINT_RX_FULL_URL, css: PRINT_FONT_FACE_CSS, wait: waitForImagesThenPrint, icd: attachIcd11, me: me, fallback: fallback }; }
  function openPrescriptionFormModal(patient, existingRx, onSaved) {
    me = me || window.SSMPDAuth.currentAdmin;   // from «عيادتي اليوم» this screen was never rendered: the prescription was saved without its author
    function old() { legacyPrescriptionFormModal(patient, existingRx, onSaved); }
    if (!window.SSMPDLazy || typeof window.SSMPDDb.rxFormContext !== "function") return old();
    return withRxForm().then(function (F) { F.open(patient, existingRx, onSaved, rxKit(old)); }).catch(function (e) { T.show(e && e.message || "تعذّر فتح الروشتة", "error"); });
  }
  // «أسماء الأدوية» (owner 2027-01-01): the manager approves the names the doctors typed; patient-rx-names.js, loaded when opened
  function canRxNames() { return !!window.SSMPDLazy && (window.SSMPDRoles.hasRole(me, "general_manager") || window.SSMPDRoles.hasRole(me, "super_admin")); }
  function openRxNames() {
    window.SSMPDLazy.css("assets/css/rx-names.css?v=h-959c054ddb2e").catch(function () { /* works without its styles */ });
    return window.SSMPDLazy.script(["assets/js/patients/patient-rx-names.js?v=h-4f87beafdd9d"]).then(function () { window.SSMPDRxNames.open(); }).catch(function (e) { T.show(e && e.message || "تعذّر فتح أسماء الأدوية", "error"); });
  }
  // «التزام المريض بالروشتة» (owner 2026-12-22): the doses the patient recorded in the portal
  function openRxAdherence(patient, rxId, onSaved) {
    window.SSMPDLazy.css("assets/css/rx-form.css?v=h-0500b6695bbb").catch(function () { /* works without its styles */ });
    return window.SSMPDLazy.script(["assets/js/patients/patient-rx-adherence.js?v=h-9b596799689d"]).then(function () { window.SSMPDRxAdherence.open(patient, { rx: rxId, onSaved: onSaved }); })
      .catch(function (e) { T.show(e && e.message || "تعذّر فتح الالتزام", "error"); });
  }
  function legacyPrescriptionFormModal(patient, existingRx, onSaved) {
    var r = existingRx || {};
    var isEdit = !!existingRx;
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل الروشتة" : "روشتة جديدة") + '</h3><button class="modal-close">×</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:-6px 0 10px;">المريض: ' + escapeHtml(patient.full_name) + (patient.age != null ? (' — ' + patient.age + ' عام') : '') + '</p>' +
      '<div class="field"><label>تاريخ الروشتة</label><input id="rx-date" type="date" value="' + (r.report_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8-->اسم الطبيب</label><input id=\"rx-doctor\" type=\"text\" placeholder=\"اسم الطبيب\" data-i18n-placeholder=\"%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8\" value=\"" + escapeHtml(r.doctor_name || '') + '"></div>' +
      '<div class="field"><label>التخصص (اختياري)</label><input id="rx-specialty" type="text" placeholder="مثال: عظام" value="' + escapeHtml(r.specialty || '') + '"></div>' +
      '<div class="field"><label>التشخيص (اختياري)</label><input id="rx-diagnosis" type="text" placeholder="التشخيص" value="' + escapeHtml(r.diagnosis || '') + '"></div>' +
      '<div class="field"><label>الروشتة</label><textarea id="rx-body" rows="10" placeholder="' + say('اكتب تفاصيل الروشتة كاملة زي ما هتتطبع بالظبط...', 'اكتب تفاصيل الروشتة كاملة كما ستُطبع...') + '">' + escapeHtml(r.rx_text || '') + '</textarea></div>' +
      "<button class=\"btn block\" id=\"rx-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);
    var rxIcd = attachIcd11("rx-diagnosis", r.diagnosis_icd_code);

    onSave(backdrop, "#rx-save", function () {
      var body = document.getElementById("rx-body").value.trim();
      if (!body) { T.show(say("اكتب تفاصيل الروشتة الأول", "اكتب تفاصيل الروشتة أولًا"), "error"); return; }
      var patch = {
        report_date: document.getElementById("rx-date").value || new Date().toISOString().slice(0, 10),
        doctor_name: document.getElementById("rx-doctor").value.trim(),
        specialty: document.getElementById("rx-specialty").value.trim(),
        diagnosis: document.getElementById("rx-diagnosis").value.trim(),
        rx_text: body
      };
      Object.assign(patch, icd11Patch(rxIcd));
      identify(patch, existingRx, backdrop);
      return window.SSMPDDb.savePrescription(patient.id, patch, me && me.id).then(function () {
        T.show(isEdit ? say("اتحدثت الروشتة", "حُدِّثت الروشتة") : say("اتحفظت الروشتة", "حُفظت الروشتة"));
        backdrop.remove();
        if (onSaved) onSaved();
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // ---------- طباعة الروشتة — نفس نموذج الروشتة الرسمي اللي بعته المستخدم
  //            بالحرف (صورة واحدة كاملة للصفحة — هيدر+خانات+علامة Rx+الرسمة
  //            الشفافة في النص+فوتر — بدل ما تتقص هيدر/فوتر منفصلين اللي كان
  //            بيسيب المنتصف فاضي من غير الرسمة). القيم/النص بتتحط كـlayer
  //            شفاف فوق الصورة مباشرة (مفيش أي بوكس أبيض بيغطي أي جزء منها) ----------
  function rxFieldValueHtml(topMm, leftMm, widthMm, value) {
    return '<div style="position:absolute;top:' + topMm + 'mm;left:' + leftMm + 'mm;width:' + widthMm + 'mm;font-size:15px;font-weight:700;color:#16212E;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">' + escapeHtml(value || "") + '</div>';
  }
  function printPrescription(patient, rx) {
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    if (!window.SSMPDLazy) return legacyPrintPrescription(patient, rx, win);
    return withRxForm().then(function (F) { return F.print(patient, rx, rxKit(), win); }).catch(function () { legacyPrintPrescription(patient, rx, win); });
  }
  function legacyPrintPrescription(patient, rx, win) {
    var rxParagraphs = (rx.rx_text || "").split(/\n{2,}/).map(function (p) {
      return '<p style="margin:0 0 16px;">' + escapeHtml(p).replace(/\n/g, "<br>") + '</p>';
    }).join("");
    var fields =
      rxFieldValueHtml(44.5, 10.7, 37.3, fmtDate(rx.report_date)) +
      rxFieldValueHtml(44.5, 96.8, 72, rx.doctor_name) +
      rxFieldValueHtml(54.7, 10.7, 37.3, rx.specialty) +
      rxFieldValueHtml(54.7, 96.8, 72, patient.full_name) +
      rxFieldValueHtml(64.4, 11.6, 148.3, icd11Label(rx) + (rx.diagnosis || ""));
    var body =
      '<div style="position:relative;width:210mm;min-height:297mm;margin:0 auto;">' +
      '<img src="' + PRINT_RX_FULL_URL + '" style="position:fixed;top:0;left:0;width:210mm;display:block;">' +
      fields +
      '<div dir="rtl" style="position:relative;padding:103mm 16mm 50mm;box-sizing:border-box;font-size:19px;line-height:2.2;">' + rxParagraphs + '</div>' +
      '</div>';
    win.document.open();
    win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>روشتة — ' + escapeHtml(patient.full_name) + '</title>' +
      '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:0;}body{margin:0;font-size:16px;}</style></head>' +
      '<body dir="rtl">' + body + '</body></html>');
    win.document.close();
    waitForImagesThenPrint(win, 3000);
  }

  // ---------- فورم طلب تحاليل (Lab Request) — تشيك ليست قابلة للطباعة ----------
  var LAB_CATEGORIES = [
    { key: "general_chemistry", label: "General Chemistry", items: ["Glucose FBS/2HPP", "Glucose T.Curve", "HbA1c", "Urea", "Creatinine", "Uric Acid", "eGFR", "Creat.Clearance", "Na, k", "Iron", "TIBC", "Calcium (T&I)", "Phosphor", "Chloride", "Magnesium", "AL.K.Phosphatase", "ALT", "AST", "GGT", "Bilirubin (T&D)", "T.Protein", "Albumin", "Cholestrol", "Triglycerides", "HDL-LDL Cholest", "Amylase", "Lipase"] },
    { key: "microbiology", label: "Microbiology", items: ["Urine ex.", "Stool ex.", "Culture", "ZN for TB", "Stool Occult Blood", "Semen Analaysis"] },
    { key: "cardiac_markers", label: "Cardiac Markers", items: ["CKMB", "CK Total", "Troponin", "LDH"] },
    { key: "blood_coagulation", label: "Blood & Coagulation", items: ["CBC", "ESR", "Retics", "Coombos Direct", "Coombos Indirect", "G6PD", "PT", "PTT"] },
    { key: "serology", label: "Serology", items: ["Herpes II Ab", "CMV M&G", "Toxo M&G", "Helicobacter Ab", "Helicobacter Ag", "Widal & Burcella"] },
    { key: "hormones", label: "Hormones", items: ["B-HCG (Blood)", "Progesterone", "Prolactin", "FSH", "LH", "Anti-Mullerian (AMH)", "E2", "Testosterone (F&T)", "Cortisol", "ACTH"] },
    { key: "tumour_markers", label: "Tumour Markers", items: ["PSA (T&F)", "CA 15.3", "CEA", "AFP", "CA 19.9", "CA 125"] },
    { key: "immunology", label: "Immunology", items: ["Rhumatoid", "Anti-CCP", "ASOT", "CRP", "C3, C4"] },
    { key: "thyroid_study", label: "Thyroid Study", items: ["T3 & T4", "Free T3 & T4", "TSH"] }
  ];

  function openLabRequestFormModal(patient, existingLr, onSaved) {
    me = me || window.SSMPDAuth.currentAdmin;   // opened from «عيادتي اليوم» without this screen: keep the author
    var r = existingLr || {};
    var isEdit = !!existingLr;
    var selected = {};
    (r.tests || []).forEach(function (t) { selected[t] = true; });
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    var html = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل طلب التحاليل" : "طلب تحاليل جديد") + '</h3><button class="modal-close">×</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:-6px 0 10px;">المريض: ' + escapeHtml(patient.full_name) + (patient.age != null ? (' — ' + patient.age + ' عام') : '') + '</p>' +
      '<div class="field"><label>تاريخ الطلب</label><input id="lr-date" type="date" value="' + (r.report_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8-->اسم الطبيب</label><input id=\"lr-doctor\" type=\"text\" placeholder=\"اسم الطبيب\" data-i18n-placeholder=\"%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8\" value=\"" + escapeHtml(r.doctor_name || '') + '"></div>' +
      '<div class="field"><label>التشخيص (اختياري)</label><input id="lr-diagnosis" type="text" placeholder="التشخيص" value="' + escapeHtml(r.diagnosis || '') + '"></div>';
    LAB_CATEGORIES.forEach(function (cat) {
      html += '<div style="margin-top:12px;"><b style="font-size:12px;color:#0F369D;">' + cat.label + '</b>' +
        '<div style="display:flex;flex-wrap:wrap;gap:6px 14px;margin-top:6px;">';
      cat.items.forEach(function (item) {
        var id = "lr-item-" + cat.key + "-" + cat.items.indexOf(item);
        html += '<label style="font-size:12px;display:flex;align-items:center;gap:4px;"><input type="checkbox" data-lr-item="' + escapeHtml(item) + '"' + (selected[item] ? ' checked' : '') + '> ' + escapeHtml(item) + '</label>';
      });
      html += '</div></div>';
    });
    html += '<div class="field" style="margin-top:12px;"><label>Others (اختياري)</label><textarea id="lr-others" rows="2" placeholder="' + say('تحاليل تانية غير موجودة في القائمة', 'تحاليل أخرى غير موجودة في القائمة') + '">' + escapeHtml(r.others_text || '') + '</textarea></div>' +
      "<button class=\"btn block\" id=\"lr-save\" style=\"margin-top:10px;\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    backdrop.innerHTML = html;
    document.body.appendChild(backdrop);
    guardForm(backdrop);
    var lrIcd = attachIcd11("lr-diagnosis", r.diagnosis_icd_code);

    onSave(backdrop, "#lr-save", function () {
      var tests = [];
      backdrop.querySelectorAll("[data-lr-item]").forEach(function (cb) {
        if (cb.checked) tests.push(cb.getAttribute("data-lr-item"));
      });
      var patch = {
        report_date: document.getElementById("lr-date").value || new Date().toISOString().slice(0, 10),
        doctor_name: document.getElementById("lr-doctor").value.trim(),
        diagnosis: document.getElementById("lr-diagnosis").value.trim(),
        tests: tests,
        others_text: document.getElementById("lr-others").value.trim()
      };
      Object.assign(patch, icd11Patch(lrIcd));
      identify(patch, existingLr, backdrop);
      return window.SSMPDDb.saveLabRequest(patient.id, patch, me && me.id).then(function () {
        T.show(isEdit ? say("اتحدث طلب التحاليل", "حُدِّث طلب التحاليل") : say("اتحفظ طلب التحاليل", "حُفظ طلب التحاليل"));
        backdrop.remove();
        if (onSaved) onSaved();
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // بيطبع البنود المختارة (اللي عليها تشيك) بس — مش القائمة كاملة — عشان
  // المحتوى يفضل قصير وميعديش صفحة واحدة (لو القائمة كاملة اتطبعت، البنود
  // بتفيض لصفحة تانية وبتتراكب مع صورة الهيدر المتكررة تلقائيًا فوق كل صفحة)
  function printLabRequest(patient, lr) {
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    var selected = {};
    (lr.tests || []).forEach(function (t) { selected[t] = true; });
    var catsHtml = "";
    LAB_CATEGORIES.forEach(function (cat) {
      var chosen = cat.items.filter(function (item) { return selected[item]; });
      if (!chosen.length) return;
      var itemsHtml = chosen.map(function (item) {
        return '<div style="font-size:12px;margin:0 0 3px;">☑ ' + escapeHtml(item) + '</div>';
      }).join("");
      catsHtml += '<div style="break-inside:avoid;margin-bottom:10px;">' +
        '<div style="font-size:12px;font-weight:700;background:#0F369D;color:#fff;padding:3px 8px;border-radius:4px;margin-bottom:4px;">' + cat.label + '</div>' +
        itemsHtml + '</div>';
    });
    var body =
      '<h1 style="font-size:26px;color:#0F369D;text-align:right;margin:0 0 4px;">Lab Request</h1>' +
      '<div style="border-bottom:1px solid #ccc;padding-bottom:10px;margin-bottom:16px;"></div>' +
      "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6%3A-->المريض:</b> " + escapeHtml(patient.full_name) + '</p>' +
      (patient.age != null ? "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D8%B1%3A-->العمر:</b> " + escapeHtml(String(patient.age)) + ' عام</p>' : '') +
      "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%3A-->التاريخ:</b> " + fmtDate(lr.report_date) + '</p>' +
      (lr.doctor_name ? "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8%3A-->الطبيب:</b> " + escapeHtml(lr.doctor_name) + '</p>' : '') +
      (lr.diagnosis ? '<p style="margin:0 0 16px;"><b>التشخيص:</b> ' + escapeHtml(lr.diagnosis) + (lr.diagnosis_icd_code ? ' <span dir="ltr">(ICD-11: ' + escapeHtml(lr.diagnosis_icd_code) + ')</span>' : '') + '</p>' : '<div style="margin-bottom:16px;"></div>') +
      (catsHtml ? '<div style="columns:2;column-gap:16px;direction:ltr;text-align:left;">' + catsHtml + '</div>' : '<p style="font-size:12px;color:#888;">' + say('مفيش تحاليل متعلّم عليها.', 'لا توجد تحاليل محددة.') + '</p>') +
      (lr.others_text ? '<div style="margin-top:14px;direction:rtl;text-align:right;"><b>Others:</b> ' + escapeHtml(lr.others_text) + '</div>' : '');
    win.document.open();
    win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>Lab Request — ' + escapeHtml(patient.full_name) + '</title>' +
      '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:0;}body{margin:0;font-size:14px;line-height:1.5;}</style></head>' +
      '<body>' + letterheadPageHtml("rtl", body, patient) + '</body></html>');
    win.document.close();
    waitForImagesThenPrint(win, 3000);
  }

  // ---------- فورم طلب أشعة (Radiology/Imaging Request) — تشيك ليست قابلة للطباعة ----------
  var RADIOLOGY_CATEGORIES = [
    { key: "mri", label: "MRI", items: ["Brain", "MRA Brain", "MRA Neck", "Soft Tissue Neck", "Cervical Spine", "Thoracic Spine", "Lumber Spine", "Abdomen", "MRA Abdomen", "Pelvis", "With contrast"], lrItems: ["Shoulder", "Elbow", "Wrist", "Hip", "Knee", "Ankle", "Arthrogram"] },
    { key: "ct", label: "CT", items: ["Brain", "Sinus", "Soft Tissue Neck", "Cervical Spine", "Thoracic Spine", "Lumber Spine", "Urogram", "Renal Stone", "Angio", "Chest", "Abdomen", "Pelvis", "Abdomen/Pelvis", "Chest/Abdomen/Pelvis", "Add 3D Images", "With Contrast"] },
    { key: "breast_imaging", label: "Breast Imaging", items: ["Screening Mammogram", "Diagnostic Mammogram", "Localization - Seed", "Localization - Wire", "Localization - Mammography", "Localization - Ultrasound", "Localization - MRI", "Localization - US Axillary Lymph node", "Biopsy - Mammography", "Biopsy - Ultrasound", "Biopsy - MRI", "Cyst Aspiration"] },
    { key: "ultrasound", label: "Ultrasound", items: ["Abdomen", "Pelvis", "OBST & GYN", "Scrotal", "Appendix", "Thyroid", "Lymph node Mapping"] },
    { key: "nuclear_medicine", label: "Nuclear Medicine", items: ["Cardiac - Myocardial Perfusion Imaging", "Cardiac - Treadmill", "Cardiac - Pharmacological", "Cardiac - MUGA", "Bone Scan - Whole Body", "Bone Scan - SPSCT", "Bone Scan - Multiple Area", "PET/CT - Skull Base To Mid Thigh", "PET/CT - Whole Body", "PET/CT - Brain"] },
    { key: "radiology", label: "Radiology", items: ["Esophagram", "Upper GIT", "Small Bowel Follow Through", "Barium Enema", "Abdomen Supine", "Abdomen Supine and Upright", "Pelvis", "Chest X-Ray", "Ribs", "Cervical Spine"], lrItems: ["Shoulder", "Humerus", "Elbow", "Forearm", "Wrist", "Hand", "Finger", "Femur", "Hip", "Knee", "Tibia/Fibula", "Ankle", "Foot", "Toe"] }
  ];

  function openRadiologyRequestFormModal(patient, existingRr, onSaved) {
    me = me || window.SSMPDAuth.currentAdmin;   // opened from «عيادتي اليوم» without this screen: keep the author
    var r = existingRr || {};
    var isEdit = !!existingRr;
    var selected = {};
    (r.items || []).forEach(function (t) { selected[t] = true; });
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    var html = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل طلب الأشعة" : "طلب أشعة جديد") + '</h3><button class="modal-close">×</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:-6px 0 10px;">المريض: ' + escapeHtml(patient.full_name) + (patient.age != null ? (' — ' + patient.age + ' عام') : '') + '</p>' +
      '<div class="field"><label>تاريخ الطلب</label><input id="rr-date" type="date" value="' + (r.report_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8-->اسم الطبيب</label><input id=\"rr-doctor\" type=\"text\" placeholder=\"اسم الطبيب\" data-i18n-placeholder=\"%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8\" value=\"" + escapeHtml(r.doctor_name || '') + '"></div>' +
      '<div class="field"><label>التشخيص المبدئي (اختياري)</label><input id="rr-diagnosis" type="text" placeholder="التشخيص" value="' + escapeHtml(r.diagnosis || '') + '"></div>';
    RADIOLOGY_CATEGORIES.forEach(function (cat) {
      html += '<div style="margin-top:12px;"><b style="font-size:12px;color:#0F369D;">' + cat.label + '</b>' +
        '<div style="display:flex;flex-wrap:wrap;gap:6px 14px;margin-top:6px;">';
      cat.items.forEach(function (item) {
        html += '<label style="font-size:12px;display:flex;align-items:center;gap:4px;"><input type="checkbox" data-rr-item="' + escapeHtml(item) + '"' + (selected[item] ? ' checked' : '') + '> ' + escapeHtml(item) + '</label>';
      });
      if (cat.lrItems) {
        cat.lrItems.forEach(function (item) {
          html += '<label style="font-size:12px;display:flex;align-items:center;gap:4px;background:#f2f2f2;border-radius:4px;padding:2px 6px;">' + escapeHtml(item) + ':' +
            '<span style="display:flex;align-items:center;gap:2px;"><input type="checkbox" data-rr-item="' + escapeHtml(item + " - L") + '"' + (selected[item + " - L"] ? ' checked' : '') + '> L</span>' +
            '<span style="display:flex;align-items:center;gap:2px;"><input type="checkbox" data-rr-item="' + escapeHtml(item + " - R") + '"' + (selected[item + " - R"] ? ' checked' : '') + '> R</span></label>';
        });
      }
      html += '</div></div>';
    });
    html += '<div class="field" style="margin-top:12px;"><label>Others (اختياري)</label><textarea id="rr-others" rows="2" placeholder="' + say('أشعة تانية غير موجودة في القائمة', 'أشعة أخرى غير موجودة في القائمة') + '">' + escapeHtml(r.others_text || '') + '</textarea></div>' +
      "<button class=\"btn block\" id=\"rr-save\" style=\"margin-top:10px;\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    backdrop.innerHTML = html;
    document.body.appendChild(backdrop);
    guardForm(backdrop);
    var rrIcd = attachIcd11("rr-diagnosis", r.diagnosis_icd_code);

    onSave(backdrop, "#rr-save", function () {
      var items = [];
      backdrop.querySelectorAll("[data-rr-item]").forEach(function (cb) {
        if (cb.checked) items.push(cb.getAttribute("data-rr-item"));
      });
      var patch = {
        report_date: document.getElementById("rr-date").value || new Date().toISOString().slice(0, 10),
        doctor_name: document.getElementById("rr-doctor").value.trim(),
        diagnosis: document.getElementById("rr-diagnosis").value.trim(),
        items: items,
        others_text: document.getElementById("rr-others").value.trim()
      };
      Object.assign(patch, icd11Patch(rrIcd));
      identify(patch, existingRr, backdrop);
      return window.SSMPDDb.saveRadiologyRequest(patient.id, patch, me && me.id).then(function () {
        T.show(isEdit ? say("اتحدث طلب الأشعة", "حُدِّث طلب الأشعة") : say("اتحفظ طلب الأشعة", "حُفظ طلب الأشعة"));
        backdrop.remove();
        if (onSaved) onSaved();
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // بيطبع البنود المختارة (اللي عليها تشيك) بس — نفس سبب طلب التحاليل بالظبط
  // (تفادي فيضان المحتوى لصفحة تانية وتراكبه مع الهيدر المتكرر)
  function printRadiologyRequest(patient, rr) {
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    var selected = {};
    (rr.items || []).forEach(function (t) { selected[t] = true; });
    var catsHtml = "";
    RADIOLOGY_CATEGORIES.forEach(function (cat) {
      var chosen = cat.items.filter(function (item) { return selected[item]; });
      var itemsHtml = chosen.map(function (item) {
        return '<div style="font-size:11px;margin:0 0 3px;">☑ ' + escapeHtml(item) + '</div>';
      }).join("");
      if (cat.lrItems) {
        itemsHtml += cat.lrItems.filter(function (item) {
          return selected[item + " - L"] || selected[item + " - R"];
        }).map(function (item) {
          var sides = [];
          if (selected[item + " - L"]) sides.push("L");
          if (selected[item + " - R"]) sides.push("R");
          return '<div style="font-size:11px;margin:0 0 3px;">☑ ' + escapeHtml(item) + ' (' + sides.join("، ") + ')</div>';
        }).join("");
      }
      if (!itemsHtml) return;
      catsHtml += '<div style="break-inside:avoid;margin-bottom:10px;">' +
        '<div style="font-size:12px;font-weight:700;background:#0F369D;color:#fff;padding:3px 8px;border-radius:4px;margin-bottom:4px;">' + cat.label + '</div>' +
        itemsHtml + '</div>';
    });
    var body =
      '<h1 style="font-size:24px;color:#0F369D;text-align:right;margin:0 0 4px;">Diagnostic Imaging Request</h1>' +
      '<div style="border-bottom:1px solid #ccc;padding-bottom:10px;margin-bottom:16px;"></div>' +
      "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6%3A-->المريض:</b> " + escapeHtml(patient.full_name) + '</p>' +
      (patient.age != null ? "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D8%B1%3A-->العمر:</b> " + escapeHtml(String(patient.age)) + ' عام</p>' : '') +
      "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%3A-->التاريخ:</b> " + fmtDate(rr.report_date) + '</p>' +
      (rr.doctor_name ? "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8%3A-->الطبيب:</b> " + escapeHtml(rr.doctor_name) + '</p>' : '') +
      (rr.diagnosis ? '<p style="margin:0 0 16px;"><b>التشخيص:</b> ' + escapeHtml(rr.diagnosis) + (rr.diagnosis_icd_code ? ' <span dir="ltr">(ICD-11: ' + escapeHtml(rr.diagnosis_icd_code) + ')</span>' : '') + '</p>' : '<div style="margin-bottom:16px;"></div>') +
      (catsHtml ? '<div style="columns:2;column-gap:16px;direction:ltr;text-align:left;">' + catsHtml + '</div>' : '<p style="font-size:12px;color:#888;">' + say('مفيش بنود أشعة متعلّم عليها.', 'لا توجد بنود أشعة محددة.') + '</p>') +
      (rr.others_text ? '<div style="margin-top:14px;direction:rtl;text-align:right;"><b>Others:</b> ' + escapeHtml(rr.others_text) + '</div>' : '');
    win.document.open();
    win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>Diagnostic Imaging Request — ' + escapeHtml(patient.full_name) + '</title>' +
      '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:0;}body{margin:0;font-size:14px;line-height:1.5;}</style></head>' +
      '<body>' + letterheadPageHtml("rtl", body, patient) + '</body></html>');
    win.document.close();
    waitForImagesThenPrint(win, 3000);
  }

  // ---------- فورم "تقييم تجربة المريض" — نفس نص/ترتيب استبيان "سعادة الزوار"
  //            الرسمي بالحرف (٦ أسئلة × مقياس ١-٥ + كومنت اختياري). تكراري لكل
  //            زيارة (مش upsert لصف واحد) — كل حفظ بيضيف تقييم جديد. الفورم ده
  //            مشترك بين ملف المريض (render-patients.js) وتاب "تقييمات العملاء"
  //            (render-leads.js) عن طريق window.SSMPDRenderPatients — نفس
  //            الفورم بالحرف زي ما طلب المستخدم، فرق الاستخدام بس إن خدمة
  //            العملاء بتدوّر على المريض الأول (search_patients_basic) قبل ما
  //            تفتحه ----------
  function openExperienceRatingFormModal(patient, onSaved) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    var scoreLabels = { 1: "غير راضٍ", 2: "2", 3: "3", 4: "4", 5: "راضٍ جدًا" };
    var html = '<div class="modal"><div class="modal-head"><h3>تقييم تجربة جديد</h3><button class="modal-close">×</button></div>' +
      '<p style="font-size:14px;font-weight:700;margin:-6px 0 2px;">' + escapeHtml(patient.full_name) + '</p>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:0 0 12px;line-height:1.7;">نسعى دائماً إلى تحسين جودة الخدمة إلى المستوى الذي تستحقونه.<br>هذا الاستبيان سوف يساعدنا في تحقيق ذلك.</p>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%B2%D9%8A%D8%A7%D8%B1%D8%A9-->تاريخ الزيارة</label><input id=\"er-date\" type=\"date\" value=\"" + new Date().toISOString().slice(0, 10) + '"></div>';
    window.SSMPDExperienceQuestions.forEach(function (q, i) {
      html += '<div style="margin-top:14px;">' +
        '<div style="font-size:13px;font-weight:700;margin-bottom:6px;">' + (i + 1) + '. ' + escapeHtml(q) + '</div>' +
        '<div style="display:flex;gap:22px;">' +
        [1, 2, 3, 4, 5].map(function (n) {
          return '<label style="font-size:12px;display:flex;flex-direction:column;align-items:center;gap:3px;width:34px;"><input type="radio" name="er-q' + i + '" value="' + n + '"><span>' + n + '</span>' +
            (n === 1 ? '<span style="font-size:10px;color:var(--c-muted);white-space:nowrap;">غير راضٍ</span>' : '') +
            (n === 5 ? '<span style="font-size:10px;color:var(--c-muted);white-space:nowrap;">راضٍ جدًا</span>' : '') +
            '</label>';
        }).join("") +
        '</div>' +
        '</div>';
    });
    html += '<div class="field" style="margin-top:14px;"><label>' + say('كومنت العميل (اختياري)', 'تعليق المريض (اختياري)') + '</label><textarea id="er-comment" rows="2" placeholder="أي ملاحظات من العميل"></textarea></div>' +
      '<button class="btn block" id="er-save" style="margin-top:12px;">حفظ التقييم</button></div>';
    backdrop.innerHTML = html;
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    onSave(backdrop, "#er-save", function () {
      var ratings = [];
      for (var i = 0; i < window.SSMPDExperienceQuestions.length; i++) {
        var checked = backdrop.querySelector('input[name="er-q' + i + '"]:checked');
        if (!checked) { T.show(say("جاوب على كل الأسئلة الأول", "أجب عن كل الأسئلة أولًا"), "error"); return; }
        ratings.push(Number(checked.value));
      }
      var patch = {
        visit_date: document.getElementById("er-date").value || new Date().toISOString().slice(0, 10),
        ratings: ratings,
        comment: document.getElementById("er-comment").value.trim()
      };
      var curAdmin = (window.SSMPDAuth && window.SSMPDAuth.currentAdmin) || me;
      return window.SSMPDDb.saveExperienceRating(patient.id, identify(patch, null, backdrop), curAdmin && curAdmin.id).then(function () {
        // البيانات اتحفظت خلاص في قاعدة البيانات — دلوقتي بس بنعرض رسالة شكر
        // ثم نقفل الشاشة تلقائيًا (أو المستخدم يقفلها بنفسه بالضغط على "إغلاق")
        backdrop.querySelector(".modal").innerHTML =
          '<div style="padding:40px 20px;text-align:center;">' +
          '<div style="font-size:40px;margin-bottom:14px;">🎉</div>' +
          '<h3 style="margin-bottom:8px;">نشكركم على تعاونكم معنا</h3>' +
          "<button class=\"btn\" id=\"er-close-thanks\" style=\"margin-top:16px;\"> <!--ssmpd-i18n:%D8%A5%D8%BA%D9%84%D8%A7%D9%82-->إغلاق</button></div>";
        var closed = false;
        var closeNow = function () {
          if (closed) return;
          closed = true;
          if (document.body.contains(backdrop)) backdrop.remove();
          if (onSaved) onSaved();
        };
        document.getElementById("er-close-thanks").onclick = closeNow;
        backdrop.onclick = function (e) { if (e.target === backdrop) closeNow(); };
        setTimeout(closeNow, 4000);
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  function experienceRatingAvg(r) {
    var arr = r.ratings || [];
    if (!arr.length) return null;
    return (arr.reduce(function (a, b) { return a + b; }, 0) / arr.length);
  }

  // ---------- فورم Echocardiography Report (إنشاء/تعديل) ----------
  var ECHO_DIMENSIONS = [
    { key: "lvedd", label: "LVEDD", ref: "3.5 -5.6 cm" },
    { key: "lvesd", label: "LVESD", ref: "" },
    { key: "lv_swt", label: "LV SWT", ref: "0.7 – 1.1 cm" },
    { key: "lv_pwt", label: "LV PWT", ref: "0.7 – 1.1 cm" },
    { key: "ef", label: "EF", ref: ">50%" },
    { key: "left_atrium", label: "Left Atrium", ref: "1.9 – 4.0 cm" },
    { key: "ao_root", label: "Ao Root", ref: "2.0 - 3.7 cm" },
    { key: "ao_excursion", label: "Ao Excursion", ref: "1.6 -2.6 cm" },
    { key: "rt_ventricle", label: "Rt. Ventricle", ref: "0.7 – 2.7 cm" },
    { key: "fs", label: "FS", ref: "25 – 45 %" }
  ];
  // صور الأشعة المرفقة بتقرير Echo — عدد غير محدود (مش سقف ثابت زي 2 أو 10)،
  // كل صورة بتترفع زي أي ملف مريض عادي (فئة "أشعة") وبتترتبط بالتقرير ده
  // تحديداً عن طريق صف ربط. الصور بتتحمّل من السيرفر مرة واحدة لما المودال
  // يتفتح — مفيش استعلام متكرر كل تفاعل.
  function renderEchoImagesList(container, images) {
    if (!images.length) {
      container.innerHTML = '<p style="font-size:12px;color:var(--c-muted);">' + say('مفيش صور مرفقة لسه.', 'لا توجد صور مرفقة بعد.') + '</p>';
      return;
    }
    var html = "";
    images.forEach(function (im) {
      var f = im.patient_files || {};
      html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
        '<div><b>' + escapeHtml(f.file_name || "—") + '</b><br>' +
        '<span style="color:var(--c-muted);">' + fmtBytes(f.file_size) + ' · ' + fmtDate(f.uploaded_at) + '</span></div>' +
        '<div style="display:flex;gap:6px;flex-shrink:0;">' +
        '<button class="btn ghost sm" data-echo-img-view="' + f.id + "\"> <!--ssmpd-i18n:%D8%B9%D8%B1%D8%B6-->عرض</button>" +
        '<button class="btn ghost sm" data-echo-img-dl="' + f.id + '" data-echo-img-name="' + escapeHtml(f.file_name || "") + "\"> <!--ssmpd-i18n:%D8%AA%D9%86%D8%B2%D9%8A%D9%84-->تنزيل</button>" +
        '<button class="btn danger sm" data-echo-img-del="' + f.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div></div>";
    });
    container.innerHTML = html;
    container.querySelectorAll("[data-echo-img-view]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-echo-img-view");
        var win = window.open("", "_blank");
        btn.disabled = true;
        window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
          var url = URL.createObjectURL(res.blob);
          if (win) win.location.href = url;
          else { var a = document.createElement("a"); a.href = url; a.target = "_blank"; a.click(); }
          btn.disabled = false;
          setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
        }).catch(function (e) {
          if (win) win.close();
          T.show("خطأ: " + sayErr(e), "error");
          btn.disabled = false;
        });
      };
    });
    container.querySelectorAll("[data-echo-img-dl]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-echo-img-dl");
        btn.disabled = true;
        window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
          var url = URL.createObjectURL(res.blob);
          var a = document.createElement("a");
          a.href = url; a.download = res.filename || btn.getAttribute("data-echo-img-name") || "image";
          document.body.appendChild(a); a.click(); a.remove();
          setTimeout(function () { URL.revokeObjectURL(url); }, 4000);
          btn.disabled = false;
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); btn.disabled = false; });
      };
    });
    container.querySelectorAll("[data-echo-img-del]").forEach(function (btn) {
      btn.onclick = function () {
        askVoid("الصورة", "").then(function (reason) {
          if (!reason) return;
          btn.disabled = true;
          return window.SSMPDDb.deletePatientFile(btn.getAttribute("data-echo-img-del"), reason).then(function () {
            T.show(say("اتحذفت الصورة", "حُذفت الصورة"));
            btn.closest("div[style*='justify-content:space-between']").remove();
          }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); btn.disabled = false; });
        });
      };
    });
  }

  function loadEchoImages(reportId, container) {
    container.innerHTML = "<p style=\"font-size:12px;color:var(--c-muted);\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</p>";
    window.SSMPDDb.listEchoReportImages(reportId).then(function (images) {
      renderEchoImagesList(container, images || []);
    }).catch(function (e) { container.innerHTML = '<p style="font-size:12px;color:var(--c-danger,#c0392b);">خطأ: ' + escapeHtml(sayErr(e)) + '</p>'; });
  }

  function openEchoReportFormModal(patient, existingReport, onSaved) {
    var r = existingReport || {};
    var dims = r.dimensions || {};
    var isEdit = !!existingReport;
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    var html = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل تقرير Echo" : "تقرير Echo جديد") + '</h3><button class="modal-close">×</button></div>' +
      '<div class="field"><label>' + say('الاسم زي ما هيتطبع', 'الاسم كما سيُطبع') + '</label><input id="er-name" value="' + escapeHtml(r.patient_label || patient.full_name || '') + '"></div>' +
      '<div style="display:flex;gap:8px;">' +
      "<div class=\"field\" style=\"flex:1;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</label><input id=\"er-date\" type=\"date\" value=\"" + (r.report_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      '<div class="field" style="flex:1;"><label>Referred By</label><input id="er-referred" value="' + escapeHtml(r.referred_by || '') + '"></div>' +
      '</div>' +
      '<div class="field"><label>Dimensions</label><div style="display:grid;grid-template-columns:1fr 1fr;gap:6px 14px;">';
    ECHO_DIMENSIONS.forEach(function (d) {
      html += '<div style="display:flex;align-items:center;gap:6px;font-size:12px;">' +
        '<span style="flex:0 0 90px;">' + d.label + (d.ref ? ' <span style="color:var(--c-muted);font-size:10px;">(' + d.ref + ')</span>' : '') + '</span>' +
        '<input data-echo-dim="' + d.key + '" value="' + escapeHtml(dims[d.key] || '') + '" style="flex:1;padding:4px 6px;"></div>';
    });
    html += '</div></div>' +
      '<div class="field"><label>Summary</label><textarea id="er-summary" rows="8" placeholder="سطر عادي = ' + say('عنوان بولد (➢)', 'عنوان بخط عريض (➢)') + '، وسطر يبدأ بـ - = تفصيل تحته (•)">' + escapeHtml(r.summary_text || '') + '</textarea></div>' +
      '<div class="field"><label>Conclusion</label><textarea id="er-conclusion" rows="4">' + escapeHtml(r.conclusion_text || '') + '</textarea></div>' +
      '<div class="field"><label>اسم الطبيب الموقّع</label><input id="er-doctor" value="' + escapeHtml(r.doctor_name || 'Dr. Haytham Shaaban (MSc)') + '"></div>' +
      '<div class="field" style="margin-top:6px;"><label>' + say('صور الأشعة المرفقة (عدد مفتوح — اختار كذا صورة مرة واحدة)', 'صور الأشعة المرفقة (يمكن اختيار أكثر من صورة معًا)') + '</label>' +
      (isEdit ?
        '<div style="display:flex;gap:8px;align-items:center;margin-bottom:8px;">' +
        '<input type="file" id="er-images-input" accept="image/*" multiple style="flex:1;">' +
        "<button class=\"btn ghost sm\" id=\"er-images-add\"> <!--ssmpd-i18n:%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->إضافة</button></div>" +
        '<div id="er-images-status" style="font-size:11px;color:var(--c-muted);margin-bottom:6px;"></div>' +
        '<div id="er-images-list"></div>'
        : '<p style="font-size:12px;color:var(--c-muted);">' + say('احفظ التقرير الأول، وبعدين هيظهر لك اختيار إضافة صور.', 'احفظ التقرير أولًا، ثم يظهر خيار إضافة الصور.') + '</p>') +
      '</div>' +
      "<button class=\"btn block\" id=\"er-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    backdrop.innerHTML = html;
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    if (isEdit) {
      loadEchoImages(existingReport.id, document.getElementById("er-images-list"));
      document.getElementById("er-images-add").onclick = function () {
        var input = document.getElementById("er-images-input");
        var files = Array.prototype.slice.call(input.files || []);
        if (!files.length) { T.show(say("اختار صورة أو أكتر الأول", "اختر صورة أو أكثر أولًا"), "error"); return; }
        var statusEl = document.getElementById("er-images-status");
        var addBtn = document.getElementById("er-images-add");
        addBtn.disabled = true;
        var done = 0;
        statusEl.textContent = say("بيرفع 0/", "جارٍ الرفع 0/") + files.length + "…";
        var chain = Promise.resolve();
        files.forEach(function (file) {
          chain = chain.then(function () {
            var fd = new FormData();
            fd.append("patient_id", patient.id);
            fd.append("category", "radiology");
            fd.append("other_description", "صورة مرفقة بتقرير Echo — " + (r.report_date || existingReport.report_date || ""));
            fd.append("file", file);
            return window.SSMPDDb.uploadPatientFile(fd).then(function (res) {
              return window.SSMPDDb.linkEchoReportImage(existingReport.id, res.file.id);
            }).then(function () {
              done++;
              statusEl.textContent = say("بيرفع", "جارٍ رفع") + " " + done + "/" + files.length + "…";
            });
          });
        });
        chain.then(function () {
          statusEl.textContent = "";
          addBtn.disabled = false;
          input.value = "";
          T.show(say("اتضافت الصور", "أُضيفت الصور"));
          loadEchoImages(existingReport.id, document.getElementById("er-images-list"));
        }).catch(function (e) {
          statusEl.textContent = "";
          addBtn.disabled = false;
          T.show("خطأ في رفع الصور: " + sayErr(e), "error");
          loadEchoImages(existingReport.id, document.getElementById("er-images-list"));
        });
      };
    }

    onSave(backdrop, "#er-save", function () {
      var newDims = {};
      backdrop.querySelectorAll("[data-echo-dim]").forEach(function (inp) {
        var v = inp.value.trim();
        if (v) newDims[inp.getAttribute("data-echo-dim")] = v;
      });
      var patch = {
        patient_label: document.getElementById("er-name").value.trim() || patient.full_name,
        report_date: document.getElementById("er-date").value || new Date().toISOString().slice(0, 10),
        referred_by: document.getElementById("er-referred").value.trim() || null,
        dimensions: newDims,
        summary_text: document.getElementById("er-summary").value.trim(),
        conclusion_text: document.getElementById("er-conclusion").value.trim(),
        doctor_name: document.getElementById("er-doctor").value.trim() || "Dr. Haytham Shaaban (MSc)"
      };
      identify(patch, existingReport, backdrop);
      return window.SSMPDDb.saveEchoReport(patient.id, patch, me && me.id).then(function (saved) {
        if (onSaved) onSaved();
        if (!isEdit) {
          // تقرير جديد: بدل ما نقفل المودال، نفتحه تاني في وضع التعديل فورًا
          // عشان يقدر يضيف صور من غير ما يدوّر على زرار "تعديل" تاني
          T.show(say("اتحفظ التقرير — تقدر تضيف صور دلوقتي", "حُفظ التقرير، ويمكنك الآن إضافة الصور"));
          backdrop.remove();
          openEchoReportFormModal(patient, saved, onSaved);
        } else {
          T.show(say("اتحدث التقرير", "حُدِّث التقرير"));
          backdrop.remove();
        }
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // ---------- جدول جلسات ديناميكي (إضافة/حذف صف) — مشترك بين تقرير الأسنان والعلاج الطبيعي ----------
  function addSessionRowHtml(rowHtml, container) {
    var row = document.createElement("div");
    row.innerHTML = rowHtml;
    row = row.firstElementChild;
    container.appendChild(row);
    row.querySelector("[data-remove-session]").onclick = function () { row.remove(); };
    return row;
  }

  // ---------- فورم "تقرير أسنان" (إنشاء/تعديل) ----------
  function dentalSessionRowHtml(s) {
    s = s || {};
    return '<div class="session-row" style="display:flex;gap:6px;margin-bottom:6px;align-items:center;">' +
      '<input type="date" data-sess-date value="' + escapeHtml(s.date || '') + '" style="flex:1;">' +
      '<input data-sess-tooth placeholder="رقم السن" value="' + escapeHtml(s.tooth || '') + '" style="flex:1;">' +
      '<input data-sess-service placeholder="' + say('الخدمة اللي اتعملت', 'الخدمة المُنفَّذة') + '" value="' + escapeHtml(s.service || '') + '" style="flex:2;">' +
      "<input data-sess-notes placeholder=\"ملاحظات\" data-i18n-placeholder=\"%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA\" data-i18n-placeholder=\"%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA\" value=\"" + escapeHtml(s.notes || '') + '" style="flex:2;">' +
      "<button type=\"button\" class=\"btn danger sm\" data-remove-session> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div>";
  }

  // صور أشعة الأسنان المرفقة بتقرير الأسنان — نفس نمط صور Echo تمامًا
  function renderDentalImagesList(container, images) {
    if (!images.length) {
      container.innerHTML = '<p style="font-size:12px;color:var(--c-muted);">' + say('مفيش صور مرفقة لسه.', 'لا توجد صور مرفقة بعد.') + '</p>';
      return;
    }
    var html = "";
    images.forEach(function (im) {
      var f = im.patient_files || {};
      html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
        '<div><b>' + escapeHtml(f.file_name || "—") + '</b><br>' +
        '<span style="color:var(--c-muted);">' + fmtBytes(f.file_size) + ' · ' + fmtDate(f.uploaded_at) + '</span></div>' +
        '<div style="display:flex;gap:6px;flex-shrink:0;">' +
        '<button class="btn ghost sm" data-dental-img-view="' + f.id + "\"> <!--ssmpd-i18n:%D8%B9%D8%B1%D8%B6-->عرض</button>" +
        '<button class="btn ghost sm" data-dental-img-dl="' + f.id + '" data-dental-img-name="' + escapeHtml(f.file_name || "") + "\"> <!--ssmpd-i18n:%D8%AA%D9%86%D8%B2%D9%8A%D9%84-->تنزيل</button>" +
        '<button class="btn danger sm" data-dental-img-del="' + f.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div></div>";
    });
    container.innerHTML = html;
    container.querySelectorAll("[data-dental-img-view]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-dental-img-view");
        var win = window.open("", "_blank");
        btn.disabled = true;
        window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
          var url = URL.createObjectURL(res.blob);
          if (win) win.location.href = url;
          else { var a = document.createElement("a"); a.href = url; a.target = "_blank"; a.click(); }
          btn.disabled = false;
          setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
        }).catch(function (e) {
          if (win) win.close();
          T.show("خطأ: " + sayErr(e), "error");
          btn.disabled = false;
        });
      };
    });
    container.querySelectorAll("[data-dental-img-dl]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-dental-img-dl");
        btn.disabled = true;
        window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
          var url = URL.createObjectURL(res.blob);
          var a = document.createElement("a");
          a.href = url; a.download = res.filename || btn.getAttribute("data-dental-img-name") || "image";
          document.body.appendChild(a); a.click(); a.remove();
          setTimeout(function () { URL.revokeObjectURL(url); }, 4000);
          btn.disabled = false;
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); btn.disabled = false; });
      };
    });
    container.querySelectorAll("[data-dental-img-del]").forEach(function (btn) {
      btn.onclick = function () {
        askVoid("الصورة", "").then(function (reason) {
          if (!reason) return;
          btn.disabled = true;
          return window.SSMPDDb.deletePatientFile(btn.getAttribute("data-dental-img-del"), reason).then(function () {
            T.show(say("اتحذفت الصورة", "حُذفت الصورة"));
            btn.closest("div[style*='justify-content:space-between']").remove();
          }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); btn.disabled = false; });
        });
      };
    });
  }

  function loadDentalImages(reportId, container) {
    container.innerHTML = "<p style=\"font-size:12px;color:var(--c-muted);\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</p>";
    window.SSMPDDb.listDentalReportImages(reportId).then(function (images) {
      renderDentalImagesList(container, images || []);
    }).catch(function (e) { container.innerHTML = '<p style="font-size:12px;color:var(--c-danger,#c0392b);">خطأ: ' + escapeHtml(sayErr(e)) + '</p>'; });
  }

  // صور مرفقة بتقرير العلاج الطبيعي — نفس نمط صور الأسنان/Echo تمامًا
  function renderPhysioImagesList(container, images) {
    if (!images.length) {
      container.innerHTML = '<p style="font-size:12px;color:var(--c-muted);">' + say('مفيش صور مرفقة لسه.', 'لا توجد صور مرفقة بعد.') + '</p>';
      return;
    }
    var html = "";
    images.forEach(function (im) {
      var f = im.patient_files || {};
      html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
        '<div><b>' + escapeHtml(f.file_name || "—") + '</b><br>' +
        '<span style="color:var(--c-muted);">' + fmtBytes(f.file_size) + ' · ' + fmtDate(f.uploaded_at) + '</span></div>' +
        '<div style="display:flex;gap:6px;flex-shrink:0;">' +
        '<button class="btn ghost sm" data-physio-img-view="' + f.id + "\"> <!--ssmpd-i18n:%D8%B9%D8%B1%D8%B6-->عرض</button>" +
        '<button class="btn ghost sm" data-physio-img-dl="' + f.id + '" data-physio-img-name="' + escapeHtml(f.file_name || "") + "\"> <!--ssmpd-i18n:%D8%AA%D9%86%D8%B2%D9%8A%D9%84-->تنزيل</button>" +
        '<button class="btn danger sm" data-physio-img-del="' + f.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div></div>";
    });
    container.innerHTML = html;
    container.querySelectorAll("[data-physio-img-view]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-physio-img-view");
        var win = window.open("", "_blank");
        btn.disabled = true;
        window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
          var url = URL.createObjectURL(res.blob);
          if (win) win.location.href = url;
          else { var a = document.createElement("a"); a.href = url; a.target = "_blank"; a.click(); }
          btn.disabled = false;
          setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
        }).catch(function (e) {
          if (win) win.close();
          T.show("خطأ: " + sayErr(e), "error");
          btn.disabled = false;
        });
      };
    });
    container.querySelectorAll("[data-physio-img-dl]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-physio-img-dl");
        btn.disabled = true;
        window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
          var url = URL.createObjectURL(res.blob);
          var a = document.createElement("a");
          a.href = url; a.download = res.filename || btn.getAttribute("data-physio-img-name") || "image";
          document.body.appendChild(a); a.click(); a.remove();
          setTimeout(function () { URL.revokeObjectURL(url); }, 4000);
          btn.disabled = false;
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); btn.disabled = false; });
      };
    });
    container.querySelectorAll("[data-physio-img-del]").forEach(function (btn) {
      btn.onclick = function () {
        askVoid("الصورة", "").then(function (reason) {
          if (!reason) return;
          btn.disabled = true;
          return window.SSMPDDb.deletePatientFile(btn.getAttribute("data-physio-img-del"), reason).then(function () {
            T.show(say("اتحذفت الصورة", "حُذفت الصورة"));
            btn.closest("div[style*='justify-content:space-between']").remove();
          }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); btn.disabled = false; });
        });
      };
    });
  }

  function loadPhysioImages(reportId, container) {
    container.innerHTML = "<p style=\"font-size:12px;color:var(--c-muted);\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</p>";
    window.SSMPDDb.listPhysioReportImages(reportId).then(function (images) {
      renderPhysioImagesList(container, images || []);
    }).catch(function (e) { container.innerHTML = '<p style="font-size:12px;color:var(--c-danger,#c0392b);">خطأ: ' + escapeHtml(sayErr(e)) + '</p>'; });
  }

  function openDentalReportFormModal(patient, existingReport, onSaved) {
    var r = existingReport || {};
    var isEdit = !!existingReport;
    var toothMarks = (r.tooth_marks || []).slice();
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل تقرير الأسنان" : "تقرير أسنان جديد") + '</h3><button class="modal-close">×</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:-6px 0 10px;">المريض: ' + escapeHtml(patient.full_name) + '</p>' +
      '<div style="display:flex;gap:8px;">' +
      "<div class=\"field\" style=\"flex:1;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</label><input id=\"dr-date\" type=\"date\" value=\"" + (r.report_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      "<div class=\"field\" style=\"flex:1;\"><label> <!--ssmpd-i18n:%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%B7%D8%A8%D9%8A%D8%A8-->اسم الطبيب</label><input id=\"dr-doctor\" value=\"" + escapeHtml(r.doctor_name || '') + '"></div>' +
      '</div>' +
      '<div class="field"><label>الشكوى (Chief Complaint)</label><textarea id="dr-complaint" rows="2">' + escapeHtml(r.chief_complaint || '') + '</textarea></div>' +
      '<div class="field"><label>الحالة المزمنة</label><input id="dr-chronic-cond" value="' + escapeHtml(r.chronic_condition || '') + '"></div>' +
      '<div class="field"><label>علاج الأسنان السابق</label><input id="dr-prev-treatment" value="' + escapeHtml(r.previous_treatment || '') + '"></div>' +
      '<div class="field"><label>خطة العلاج المقترحة</label><textarea id="dr-plan" rows="2">' + escapeHtml(r.treatment_plan || '') + '</textarea></div>' +
      '<div class="field"><label>التركيبة (ثابتة / متحركة)</label><input id="dr-prosthesis" value="' + escapeHtml(r.prosthesis_type || '') + '"></div>' +
      '<div class="field"><label>الأمراض المزمنة</label><input id="dr-illnesses" value="' + escapeHtml(r.chronic_illnesses || '') + '"></div>' +
      '<div class="field"><label>مخطط الأسنان (اضغط على السن لتحديد مكانه)</label>' +
      '<div id="td-canvas" style="position:relative;display:inline-block;border:1px solid var(--c-border);border-radius:8px;overflow:hidden;cursor:crosshair;">' +
      /* speed item 2 (owner 2026-12-16): same picture, lossless WebP (360 KB → 118 KB); the printed report keeps the PNG */
      '<img id="td-img" src="assets/img/dental-teeth-chart.webp" style="display:block;width:680px;max-width:100%;" draggable="false"></div>' +
      '<div id="td-list" style="margin-top:8px;"></div></div>' +
      '<div class="field" style="margin-top:6px;"><label>' + say('أشعة الأسنان المرفقة (عدد مفتوح — اختار كذا صورة مرة واحدة)', 'أشعة الأسنان المرفقة (يمكن اختيار أكثر من صورة معًا)') + '</label>' +
      (isEdit ?
        '<div style="display:flex;gap:8px;align-items:center;margin-bottom:8px;">' +
        '<input type="file" id="dr-images-input" accept="image/*" multiple style="flex:1;">' +
        "<button class=\"btn ghost sm\" id=\"dr-images-add\"> <!--ssmpd-i18n:%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->إضافة</button></div>" +
        '<div id="dr-images-status" style="font-size:11px;color:var(--c-muted);margin-bottom:6px;"></div>' +
        '<div id="dr-images-list"></div>'
        : '<p style="font-size:12px;color:var(--c-muted);">' + say('احفظ التقرير الأول، وبعدين هيظهر لك اختيار إضافة صور الأشعة.', 'احفظ التقرير أولًا، ثم يظهر خيار إضافة صور الأشعة.') + '</p>') +
      '</div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%AC%D8%AF%D9%88%D9%84%20%D8%A7%D9%84%D8%AC%D9%84%D8%B3%D8%A7%D8%AA-->جدول الجلسات</label><div id=\"dr-sessions\"></div>" +
      '<button type="button" class="btn ghost sm" id="dr-add-session">+ إضافة جلسة</button></div>' +
      "<button class=\"btn block\" id=\"dr-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    if (isEdit) {
      loadDentalImages(existingReport.id, document.getElementById("dr-images-list"));
      document.getElementById("dr-images-add").onclick = function () {
        var input = document.getElementById("dr-images-input");
        var files = Array.prototype.slice.call(input.files || []);
        if (!files.length) { T.show(say("اختار صورة أو أكتر الأول", "اختر صورة أو أكثر أولًا"), "error"); return; }
        var statusEl = document.getElementById("dr-images-status");
        var addBtn = document.getElementById("dr-images-add");
        addBtn.disabled = true;
        var done = 0;
        statusEl.textContent = say("بيرفع 0/", "جارٍ الرفع 0/") + files.length + "…";
        var chain = Promise.resolve();
        files.forEach(function (file) {
          chain = chain.then(function () {
            var fd = new FormData();
            fd.append("patient_id", patient.id);
            fd.append("category", "radiology");
            fd.append("other_description", "أشعة أسنان مرفقة بتقرير الأسنان — " + (r.report_date || existingReport.report_date || ""));
            fd.append("file", file);
            return window.SSMPDDb.uploadPatientFile(fd).then(function (res) {
              return window.SSMPDDb.linkDentalReportImage(existingReport.id, res.file.id);
            }).then(function () {
              done++;
              statusEl.textContent = say("بيرفع", "جارٍ رفع") + " " + done + "/" + files.length + "…";
            });
          });
        });
        chain.then(function () {
          statusEl.textContent = "";
          addBtn.disabled = false;
          input.value = "";
          T.show(say("اتضافت الصور", "أُضيفت الصور"));
          loadDentalImages(existingReport.id, document.getElementById("dr-images-list"));
        }).catch(function (e) {
          statusEl.textContent = "";
          addBtn.disabled = false;
          T.show("خطأ في رفع الصور: " + sayErr(e), "error");
          loadDentalImages(existingReport.id, document.getElementById("dr-images-list"));
        });
      };
    }

    var sessionsContainer = document.getElementById("dr-sessions");
    (r.sessions && r.sessions.length ? r.sessions : []).forEach(function (s) { addSessionRowHtml(dentalSessionRowHtml(s), sessionsContainer); });
    document.getElementById("dr-add-session").onclick = function () { addSessionRowHtml(dentalSessionRowHtml(), sessionsContainer); };

    // ---------- تحديد مكان السن: نفس نمط نقاط الألم في تقرير العلاج الطبيعي ----------
    var tdCanvas = document.getElementById("td-canvas");
    var tdList = document.getElementById("td-list");
    function renderToothMarks() {
      tdCanvas.querySelectorAll(".td-dot").forEach(function (d) { d.remove(); });
      toothMarks.forEach(function (p, i) {
        var dot = document.createElement("div");
        dot.className = "td-dot";
        dot.title = p.note || "";
        dot.style.cssText = "position:absolute;width:16px;height:16px;border-radius:50%;background:#0F369D;border:2px solid #fff;box-shadow:0 0 2px rgba(0,0,0,.5);transform:translate(-50%,-50%);cursor:pointer;left:" + p.x + "%;top:" + p.y + "%;";
        dot.setAttribute("data-td-idx", i);
        tdCanvas.appendChild(dot);
      });
      tdList.innerHTML = toothMarks.length ? toothMarks.map(function (p, i) {
        return '<div style="display:flex;gap:6px;align-items:center;margin-bottom:4px;">' +
          '<span style="font-size:11px;color:#0F369D;">● سن ' + (i + 1) + '</span>' +
          '<input data-td-note="' + i + '" placeholder="ملاحظة (اختياري)" value="' + escapeHtml(p.note || '') + '" style="flex:1;font-size:12px;padding:3px 6px;">' +
          '<button type="button" class="btn danger sm" data-td-remove="' + i + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div>";
      }).join("") : '<p style="font-size:11px;color:var(--c-muted);">' + say('مفيش أسنان متحددة لسه.', 'لم تُحدَّد أسنان بعد.') + '</p>';
      tdList.querySelectorAll("[data-td-remove]").forEach(function (btn) {
        btn.onclick = function () { toothMarks.splice(Number(btn.getAttribute("data-td-remove")), 1); renderToothMarks(); };
      });
      tdList.querySelectorAll("[data-td-note]").forEach(function (inp) {
        inp.oninput = function () { toothMarks[Number(inp.getAttribute("data-td-note"))].note = inp.value; };
      });
    }
    tdCanvas.onclick = function (e) {
      if (e.target !== tdCanvas && e.target.id !== "td-img") return;
      var rect = tdCanvas.getBoundingClientRect();
      var x = ((e.clientX - rect.left) / rect.width) * 100;
      var y = ((e.clientY - rect.top) / rect.height) * 100;
      toothMarks.push({ x: Math.round(x * 10) / 10, y: Math.round(y * 10) / 10, note: "" });
      renderToothMarks();
    };
    renderToothMarks();

    onSave(backdrop, "#dr-save", function () {
      var sessions = Array.prototype.slice.call(sessionsContainer.querySelectorAll(".session-row")).map(function (row) {
        return {
          date: row.querySelector("[data-sess-date]").value,
          tooth: row.querySelector("[data-sess-tooth]").value.trim(),
          service: row.querySelector("[data-sess-service]").value.trim(),
          notes: row.querySelector("[data-sess-notes]").value.trim()
        };
      }).filter(function (s) { return s.date || s.tooth || s.service || s.notes; });
      var patch = {
        report_date: document.getElementById("dr-date").value || new Date().toISOString().slice(0, 10),
        doctor_name: document.getElementById("dr-doctor").value.trim(),
        chief_complaint: document.getElementById("dr-complaint").value.trim(),
        chronic_condition: document.getElementById("dr-chronic-cond").value.trim(),
        previous_treatment: document.getElementById("dr-prev-treatment").value.trim(),
        treatment_plan: document.getElementById("dr-plan").value.trim(),
        prosthesis_type: document.getElementById("dr-prosthesis").value.trim(),
        chronic_illnesses: document.getElementById("dr-illnesses").value.trim(),
        tooth_marks: toothMarks,
        sessions: sessions
      };
      identify(patch, existingReport, backdrop);
      return window.SSMPDDb.saveDentalReport(patient.id, patch, me && me.id).then(function (saved) {
        if (onSaved) onSaved();
        if (!isEdit) {
          // تقرير جديد: بدل ما نقفل المودال، نفتحه تاني في وضع التعديل فورًا
          // عشان يقدر يضيف صور أشعة من غير ما يدوّر على زرار "تعديل" تاني
          T.show(say("اتحفظ التقرير — تقدر تضيف صور أشعة دلوقتي", "حُفظ التقرير، ويمكنك الآن إضافة صور الأشعة"));
          backdrop.remove();
          openDentalReportFormModal(patient, saved, onSaved);
        } else {
          T.show(say("اتحدث التقرير", "حُدِّث التقرير"));
          backdrop.remove();
        }
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // ---------- فورم "تقرير علاج طبيعي" (إنشاء/تعديل) ----------
  // قائمة الأجهزة دلوقتي قابلة للتعديل من لوحة التحكم (app_settings.physio_devices)
  // — الافتراضية هنا بس fallback لو الجدول لسه مش محدّث أو النداء فشل.
  var PHYSIO_TREATMENTS_DEFAULT = ["Cryo", "Tense", "RF", "Manual", "حجامة (Cupping)", "Recovery", "Laser", "Compression", "Ultra Sound", "Infra Red"];
  var PHYSIO_TREATMENTS = PHYSIO_TREATMENTS_DEFAULT.slice();

  function physioSessionRowHtml(s) {
    s = s || {};
    var treatments = s.treatments || [];
    var v = s.vitals || {};
    return '<div class="session-row" style="border:1px solid var(--c-border);border-radius:8px;padding:8px;margin-bottom:8px;">' +
      '<div style="display:flex;gap:6px;margin-bottom:6px;">' +
      '<input type="date" data-sess-date value="' + escapeHtml(s.date || '') + '" style="flex:1;">' +
      '<input data-sess-duration placeholder="المدة (Time)" value="' + escapeHtml(s.duration || '') + '" style="flex:1;">' +
      '<button type="button" class="btn danger sm" data-remove-session>حذف الجلسة</button></div>' +
      '<div style="display:flex;flex-wrap:wrap;gap:8px;font-size:12px;margin-bottom:6px;">' +
      PHYSIO_TREATMENTS.map(function (t) {
        return '<label style="display:flex;align-items:center;gap:3px;"><input type="checkbox" data-sess-treatment value="' + t + '"' + (treatments.indexOf(t) !== -1 ? " checked" : "") + '> ' + t + '</label>';
      }).join("") +
      '</div>' +
      '<div style="font-size:11px;color:var(--c-muted);margin-bottom:3px;">' + say('القياسات الحيوية وقت الجلسة دي:', 'القياسات الحيوية وقت هذه الجلسة:') + '</div>' +
      '<div style="display:grid;grid-template-columns:repeat(4,1fr);gap:6px;margin-bottom:6px;">' +
      '<input data-sess-weight placeholder="الوزن" value="' + escapeHtml(v.weight || '') + '">' +
      '<input data-sess-pulse placeholder="النبض" value="' + escapeHtml(v.pulse || '') + '">' +
      '<input data-sess-bp placeholder="ضغط الدم" value="' + escapeHtml(v.blood_pressure || '') + '">' +
      '<input data-sess-sugar placeholder="سكر الدم" value="' + escapeHtml(v.blood_sugar || '') + '"></div>' +
      "<input data-sess-notes placeholder=\"ملاحظات\" data-i18n-placeholder=\"%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA\" data-i18n-placeholder=\"%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA\" value=\"" + escapeHtml(s.notes || '') + '" style="width:100%;"></div>';
  }

  function openPhysioReportFormModal(patient, existingReport, onSaved) {
    window.SSMPDDb.getAppSettings().then(function (s) {
      if (s && s.physio_devices && s.physio_devices.length) PHYSIO_TREATMENTS = s.physio_devices;
    }).catch(function () {}).then(function () {
      _openPhysioReportFormModalImpl(patient, existingReport, onSaved);
    });
  }

  function _openPhysioReportFormModalImpl(patient, existingReport, onSaved) {
    var r = existingReport || {};
    var isEdit = !!existingReport;
    var painPoints = (r.pain_points || []).slice();
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل تقرير العلاج الطبيعي" : "تقرير علاج طبيعي جديد") + '</h3><button class="modal-close">×</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:-6px 0 10px;">المريض: ' + escapeHtml(patient.full_name) + '</p>' +
      '<div style="display:flex;gap:8px;">' +
      "<div class=\"field\" style=\"flex:1;\"><label> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%B2%D9%8A%D8%A7%D8%B1%D8%A9-->تاريخ الزيارة</label><input id=\"pr-date\" type=\"date\" value=\"" + (r.visit_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      "<div class=\"field\" style=\"flex:1;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</label><input id=\"pr-specialty\" value=\"" + escapeHtml(r.specialty || 'علاج طبيعي') + '"></div>' +
      '<div class="field" style="flex:1;"><label>الطبيب المعالج</label><input id="pr-doctor" value="' + escapeHtml(r.doctor_name || '') + '"></div>' +
      '</div>' +
      '<div class="field"><label>سبب الزيارة</label><textarea id="pr-reason" rows="2">' + escapeHtml(r.visit_reason || '') + '</textarea></div>' +
      '<p style="font-size:11px;color:var(--c-muted);margin:-4px 0 8px;">القياسات الحيوية (وزن/نبض/ضغط/سكر) ' + say('بقت خانة في كل جلسة جوه', 'أصبحت خانة في كل جلسة داخل') + ' "جدول الجلسات" ' + say('تحت، لأنها بتتغيّر من زيارة للتانية.', 'أدناه، لأنها تتغيّر من زيارة إلى أخرى.') + '</p>' +
      '<div class="field"><label>هل تعاني من أمراض مزمنة؟</label><textarea id="pr-chronic" rows="2" placeholder="ضغط/سكر/غدة درقية/كلى/أورام/تنفسية/أخرى...">' + escapeHtml(r.chronic_diseases || '') + '</textarea></div>' +
      '<div class="field"><label>العمليات الجراحية</label><input id="pr-surgeries" value="' + escapeHtml(r.surgeries || '') + '"></div>' +
      '<div class="field"><label>تاريخ مرضي بالعائلة</label><input id="pr-family" value="' + escapeHtml(r.family_history || '') + '"></div>' +
      '<div class="field"><label>نقاط الألم (اضغط على الرسم لتحديد مكان الألم)</label>' +
      '<div id="pp-canvas" style="position:relative;display:inline-block;border:1px solid var(--c-border);border-radius:8px;overflow:hidden;cursor:crosshair;">' +
      /* speed item 2 (owner 2026-12-16): same picture, lossless WebP (181 KB → 103 KB); the printed report keeps the PNG */
      '<img id="pp-img" src="assets/img/physio-body-diagram.webp" style="display:block;width:680px;max-width:100%;" draggable="false"></div>' +
      '<div id="pp-list" style="margin-top:8px;"></div></div>' +
      '<div class="field"><label>Diagnosis (تشخيص الحالة بشكل عام)</label><textarea id="pr-diagnosis" rows="2" placeholder="تشخيص الحالة العام — ' + say('منفصل عن تحديد نقط الـ area على الرسم', 'منفصل عن تحديد مواضع الألم على الرسم') + '">' + escapeHtml(r.diagnosis || '') + '</textarea></div>' +
      '<div class="field" style="margin-top:6px;"><label>' + say('صور أشعة/فحوصات مرفقة (عدد مفتوح — اختار كذا صورة مرة واحدة)', 'صور أشعة/فحوصات مرفقة (يمكن اختيار أكثر من صورة معًا)') + '</label>' +
      (isEdit ?
        '<div style="display:flex;gap:8px;align-items:center;margin-bottom:8px;">' +
        '<input type="file" id="pr-images-input" accept="image/*" multiple style="flex:1;">' +
        "<button class=\"btn ghost sm\" id=\"pr-images-add\"> <!--ssmpd-i18n:%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->إضافة</button></div>" +
        '<div id="pr-images-status" style="font-size:11px;color:var(--c-muted);margin-bottom:6px;"></div>' +
        '<div id="pr-images-list"></div>'
        : '<p style="font-size:12px;color:var(--c-muted);">' + say('احفظ التقرير الأول، وبعدين هيظهر لك اختيار إضافة الصور.', 'احفظ التقرير أولًا، ثم يظهر خيار إضافة الصور.') + '</p>') +
      '</div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%AC%D8%AF%D9%88%D9%84%20%D8%A7%D9%84%D8%AC%D9%84%D8%B3%D8%A7%D8%AA-->جدول الجلسات</label><div id=\"pr-sessions\"></div>" +
      '<button type="button" class="btn ghost sm" id="pr-add-session">+ إضافة جلسة</button></div>' +
      "<button class=\"btn block\" id=\"pr-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    if (isEdit) {
      loadPhysioImages(existingReport.id, document.getElementById("pr-images-list"));
      document.getElementById("pr-images-add").onclick = function () {
        var input = document.getElementById("pr-images-input");
        var files = Array.prototype.slice.call(input.files || []);
        if (!files.length) { T.show(say("اختار صورة أو أكتر الأول", "اختر صورة أو أكثر أولًا"), "error"); return; }
        var statusEl = document.getElementById("pr-images-status");
        var addBtn = document.getElementById("pr-images-add");
        addBtn.disabled = true;
        var done = 0;
        statusEl.textContent = say("بيرفع 0/", "جارٍ الرفع 0/") + files.length + "…";
        var chain = Promise.resolve();
        files.forEach(function (file) {
          chain = chain.then(function () {
            var fd = new FormData();
            fd.append("patient_id", patient.id);
            fd.append("category", "radiology");
            fd.append("other_description", "صور مرفقة بتقرير العلاج الطبيعي — " + (r.visit_date || existingReport.visit_date || ""));
            fd.append("file", file);
            return window.SSMPDDb.uploadPatientFile(fd).then(function (res) {
              return window.SSMPDDb.linkPhysioReportImage(existingReport.id, res.file.id);
            }).then(function () {
              done++;
              statusEl.textContent = say("بيرفع", "جارٍ رفع") + " " + done + "/" + files.length + "…";
            });
          });
        });
        chain.then(function () {
          statusEl.textContent = "";
          addBtn.disabled = false;
          input.value = "";
          T.show(say("اتضافت الصور", "أُضيفت الصور"));
          loadPhysioImages(existingReport.id, document.getElementById("pr-images-list"));
        }).catch(function (e) {
          statusEl.textContent = "";
          addBtn.disabled = false;
          T.show("خطأ في رفع الصور: " + sayErr(e), "error");
          loadPhysioImages(existingReport.id, document.getElementById("pr-images-list"));
        });
      };
    }

    var sessionsContainer = document.getElementById("pr-sessions");
    (r.sessions && r.sessions.length ? r.sessions : []).forEach(function (s) { addSessionRowHtml(physioSessionRowHtml(s), sessionsContainer); });
    document.getElementById("pr-add-session").onclick = function () { addSessionRowHtml(physioSessionRowHtml(), sessionsContainer); };

    // ---------- نقاط الألم: تحديد بالضغط على الرسم بدل صورة ثابتة غير تفاعلية ----------
    var ppCanvas = document.getElementById("pp-canvas");
    var ppList = document.getElementById("pp-list");
    function renderPainPoints() {
      ppCanvas.querySelectorAll(".pp-dot").forEach(function (d) { d.remove(); });
      painPoints.forEach(function (p, i) {
        var dot = document.createElement("div");
        dot.className = "pp-dot";
        dot.title = p.note || "";
        dot.textContent = String(i + 1);
        dot.style.cssText = "position:absolute;width:16px;height:16px;border-radius:50%;background:#D0402A;border:2px solid #fff;box-shadow:0 0 2px rgba(0,0,0,.5);transform:translate(-50%,-50%);cursor:pointer;left:" + p.x + "%;top:" + p.y + "%;display:flex;align-items:center;justify-content:center;font-size:10px;font-weight:700;color:#fff;line-height:1;";
        dot.setAttribute("data-pp-idx", i);
        ppCanvas.appendChild(dot);
      });
      ppList.innerHTML = painPoints.length ? painPoints.map(function (p, i) {
        return '<div style="display:flex;gap:6px;align-items:center;margin-bottom:4px;">' +
          '<span style="font-size:11px;color:var(--c-danger,#c0392b);">● نقطة ' + (i + 1) + '</span>' +
          '<input data-pp-note="' + i + '" placeholder="ملاحظة (اختياري)" value="' + escapeHtml(p.note || '') + '" style="flex:1;font-size:12px;padding:3px 6px;">' +
          '<button type="button" class="btn danger sm" data-pp-remove="' + i + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div>";
      }).join("") : '<p style="font-size:11px;color:var(--c-muted);">' + say('مفيش نقاط ألم متحددة لسه.', 'لم تُحدَّد نقاط ألم بعد.') + '</p>';
      ppList.querySelectorAll("[data-pp-remove]").forEach(function (btn) {
        btn.onclick = function () { painPoints.splice(Number(btn.getAttribute("data-pp-remove")), 1); renderPainPoints(); };
      });
      ppList.querySelectorAll("[data-pp-note]").forEach(function (inp) {
        inp.oninput = function () { painPoints[Number(inp.getAttribute("data-pp-note"))].note = inp.value; };
      });
    }
    ppCanvas.onclick = function (e) {
      if (e.target !== ppCanvas && e.target.id !== "pp-img") return; // كليك على نقطة موجودة مش هيضيف نقطة جديدة
      var rect = ppCanvas.getBoundingClientRect();
      var x = ((e.clientX - rect.left) / rect.width) * 100;
      var y = ((e.clientY - rect.top) / rect.height) * 100;
      painPoints.push({ x: Math.round(x * 10) / 10, y: Math.round(y * 10) / 10, note: "" });
      renderPainPoints();
    };
    renderPainPoints();

    onSave(backdrop, "#pr-save", function () {
      var sessions = Array.prototype.slice.call(sessionsContainer.querySelectorAll(".session-row")).map(function (row) {
        var treatments = Array.prototype.slice.call(row.querySelectorAll("[data-sess-treatment]:checked")).map(function (c) { return c.value; });
        var vitals = {
          weight: row.querySelector("[data-sess-weight]").value.trim(),
          pulse: row.querySelector("[data-sess-pulse]").value.trim(),
          blood_pressure: row.querySelector("[data-sess-bp]").value.trim(),
          blood_sugar: row.querySelector("[data-sess-sugar]").value.trim()
        };
        return {
          date: row.querySelector("[data-sess-date]").value,
          duration: row.querySelector("[data-sess-duration]").value.trim(),
          treatments: treatments,
          vitals: vitals,
          notes: row.querySelector("[data-sess-notes]").value.trim()
        };
      }).filter(function (s) {
        return s.date || s.duration || s.treatments.length || s.notes ||
          s.vitals.weight || s.vitals.pulse || s.vitals.blood_pressure || s.vitals.blood_sugar;
      });
      var patch = {
        visit_date: document.getElementById("pr-date").value || new Date().toISOString().slice(0, 10),
        specialty: document.getElementById("pr-specialty").value.trim() || "علاج طبيعي",
        doctor_name: document.getElementById("pr-doctor").value.trim(),
        visit_reason: document.getElementById("pr-reason").value.trim(),
        chronic_diseases: document.getElementById("pr-chronic").value.trim(),
        surgeries: document.getElementById("pr-surgeries").value.trim(),
        family_history: document.getElementById("pr-family").value.trim(),
        diagnosis: document.getElementById("pr-diagnosis").value.trim(),
        pain_points: painPoints,
        sessions: sessions
      };
      identify(patch, existingReport, backdrop);
      return window.SSMPDDb.savePhysioReport(patient.id, patch, me && me.id).then(function (saved) {
        if (onSaved) onSaved();
        if (!isEdit) {
          // تقرير جديد: بدل ما نقفل المودال، نفتحه تاني في وضع التعديل فورًا
          // عشان يقدر يضيف صور من غير ما يدوّر على زرار "تعديل" تاني
          T.show(say("اتحفظ التقرير — تقدر تضيف صور دلوقتي", "حُفظ التقرير، ويمكنك الآن إضافة الصور"));
          backdrop.remove();
          openPhysioReportFormModal(patient, saved, onSaved);
        } else {
          T.show(say("اتحدث التقرير", "حُدِّث التقرير"));
          backdrop.remove();
        }
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // بيستنى الصور تخلص تحميل فعلياً قبل ما يفتح مربع الطباعة (بدل تأخير ثابت
  // بس) — سبب معروف لظهور الصور فاضية/ناقصة في الطباعة لو المتصفح فتح مربع
  // الطباعة قبل ما الصورة تخلص تحميل من الـ blob URL. فيه سقف أقصى للانتظار
  // عشان النافذة متفضلش عالقة لو صورة فشلت تحميل.
  function waitForImagesThenPrint(win, maxWaitMs) {
    var done = false;
    function go() { if (done) return; done = true; win.focus(); win.print(); }
    var imgs = (win.document.images ? Array.prototype.slice.call(win.document.images) : []).filter(function (img) { return !img.complete; });
    if (!imgs.length) { setTimeout(go, 200); return; }
    var remaining = imgs.length;
    imgs.forEach(function (img) {
      img.addEventListener("load", function () { if (--remaining <= 0) go(); });
      img.addEventListener("error", function () { if (--remaining <= 0) go(); });
    });
    setTimeout(go, maxWaitMs || 3000);
  }

  // ---------- طباعة ملف/ملفات المريض دفعة واحدة (نافذة معاينة بتفتح مربع طباعة المتصفح تلقائي) ----------
  function printPatientFiles(fileList) {
    fileList = fileList || [];
    if (!fileList.length) { T.show(say("مفيش ملفات للطباعة", "لا توجد ملفات للطباعة"), "error"); return; }
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    win.document.write('<p style="font-family:sans-serif;padding:20px;">' + say('بيجهّز الملفات للطباعة…', 'جارٍ تجهيز الملفات للطباعة…') + '</p>');
    Promise.all(fileList.map(function (f) {
      return window.SSMPDDb.downloadPatientFile(f.id).then(function (res) {
        return { name: f.file_name, url: URL.createObjectURL(res.blob), type: res.blob.type || "", category: f.category, issuedAt: f.issued_at, uploadedAt: f.uploaded_at };
      });
    })).then(function (items) {
      var body = items.map(function (it) {
        var header = filePrintHeaderHtml(it);
        if (it.type === "application/pdf") {
          return '<div style="page-break-after:always;">' + header + '<embed src="' + it.url + '" type="application/pdf" style="width:100%;height:90vh;"></div>';
        }
        if (it.type.indexOf("image/") === 0) {
          return '<div style="page-break-after:always;text-align:center;padding:10px;">' + header + '<img src="' + it.url + '" style="max-width:100%;"></div>';
        }
        return '<div style="page-break-after:always;padding:20px;">' + header + '<p>تعذّرت معاينة الملف "' + escapeHtml(it.name) + '" — نوعه غير مدعوم للطباعة المباشرة.</p></div>';
      }).join("");
      win.document.open();
      win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>طباعة الملفات</title><style>' + PRINT_FONT_FACE_CSS + '</style></head><body style="margin:0;">' + body + printFooterHtml() + '</body></html>');
      win.document.close();
      waitForImagesThenPrint(win, 3000);
    }).catch(function (e) {
      T.show("خطأ: " + sayErr(e), "error");
      win.close();
    });
  }

  // ---------- خط وشعار المركز في صفحات الطباعة — نفس ملفات الهوية البصرية المستخدمة
  //            في الداشبورد نفسه (مفيش داعي المستخدم يبعتهم، موجودين بالفعل في الريبو)
  var PRINT_SITE_BASE = "https://mohamedabdelaalhub.github.io/SSMPD-Swnw-Social-Media-Prduction-Dashboard/";
  var PRINT_LOGO_URL = PRINT_SITE_BASE + "assets/img/logo.svg";
  // هيدر/فوتر فورم "التقرير الطبي"/Echo الرسمي — مقصوصين من نفس الفورم المطبوع
  // اللي المركز بيستخدمه فعلياً (بادج ورقي أزرق/برتقالي + QR)، عشان الطباعة
  // من الداشبورد تطلع بنفس الشكل بالظبط بدل ما حد يطبعها يدوي على الوورد
  var PRINT_LETTERHEAD_HEADER_URL = PRINT_SITE_BASE + "assets/img/report-letterhead-header.jpg";
  var PRINT_LETTERHEAD_FOOTER_URL = PRINT_SITE_BASE + "assets/img/report-letterhead-footer.jpg";
  // نموذج الروشتة الرسمي (خانات بالتنقيط + شعار RX) — نفس صورة النموذج اللي
  // بعتها المستخدم بالحرف (بدون أي تعديل)، القيم بتتحط فوقها في نفس أماكن
  // الخانات بالظبط (إحداثيات محسوبة من الصورة الأصلية)
  var PRINT_RX_FULL_URL = PRINT_SITE_BASE + "assets/img/prescription-full.jpg";
  var PRINT_FONT_FACE_CSS =
    "@font-face{font-family:'BigVesta Arabic';src:url('" + PRINT_SITE_BASE + "assets/fonts/BigVesta-Regular.woff2') format('woff2');font-weight:400;}" +
    "@font-face{font-family:'BigVesta Arabic';src:url('" + PRINT_SITE_BASE + "assets/fonts/BigVesta-Bold.woff2') format('woff2');font-weight:700;}" +
    "body{font-family:'BigVesta Arabic','Hiragino Kaku',system-ui,Tahoma,sans-serif;}";
  // فوتر ثابت (fixed) بيتكرر في أسفل كل صفحة مطبوعة — بديل عملي جوه محتوى الصفحة
  // نفسها لأن هيدر/فوتر المتصفح الافتراضي (اللي فيه "about:blank"/الرابط) إعداد
  // متصفح مش متاح التحكم فيه من الصفحة، فده تكملة داخل الصفحة مش استبدال له
  function printFooterHtml(patient) {
    return '<div style="position:fixed;bottom:0;left:0;right:0;text-align:center;font-size:10px;color:#888;padding:6px 0;border-top:1px solid #ddd;background:#fff;">' + (patient ? 'المريض: ' + escapeHtml(patient.full_name) + ' · رقم الملف: <span dir="ltr">' + escapeHtml(patient.patient_code || "—") + '</span> · ' : '') + 'التقرير صادر من مركز عيادات سونو التخصصية</div>';
  }

  function filePrintHeaderHtml(it) {
    var dateLabel = it.issuedAt ? ('تاريخ الإصدار: ' + fmtDate(it.issuedAt)) : ('تاريخ الرفع: ' + fmtDate(it.uploadedAt));
    return '<div style="padding:8px 14px;background:#f5f5f5;border-bottom:2px solid #0F369D;font-weight:700;font-size:13px;display:flex;justify-content:space-between;">' +
      '<span>' + escapeHtml(categoryLabel(it.category)) + '</span><span style="font-weight:400;">' + dateLabel + '</span></div>';
  }

  // إطار صفحة A4 بالهيدر/الفوتر الرسمي (نفس صورة الفورم المطبوع بتاع المركز)،
  // مشترك بين تقرير طبي وEcho — المحتوى بيتحط في المنطقة البيضا النص بينهم
  // الفوتر صورة رسمية جاهزة (بيانات التواصل + الأيقونات مرسومة جوه الصورة نفسها)
  function letterheadPageHtml(dir, bodyHtml, patient) {
    // الهيدر والفوتر الاتنين position:fixed (مش absolute) عشان يتكرروا
    // تلقائيًا أعلى/أسفل كل صفحة مطبوعة لو المحتوى طويل وامتد لأكتر من
    // صفحة، مهما كان عدد الصفحات (سلوك موثّق لعناصر fixed عند الطباعة في
    // Chrome). المحتوى جوه جدول: الـ thead والـ tfoot بيتكرروا في كل ورقة، فبيحجزوا
    // مكان الهيدر (56mm) والفوتر (58mm) في كل ورقة مش الأولى بس، واسم المريض
    // ورقم ملفه مكتوبين في كل ورقة (لو الورق اتلخبط، ما تروحش نتيجة مريض لغيره).
    return '<div style="position:relative;width:210mm;margin:0 auto;">' +
      '<img src="' + PRINT_LETTERHEAD_HEADER_URL + '" style="position:fixed;top:0;left:0;width:210mm;display:block;">' +
      '<img src="' + PRINT_LETTERHEAD_FOOTER_URL + '" style="position:fixed;bottom:0;left:0;width:210mm;display:block;">' +
      '<table data-print-pages style="position:relative;width:210mm;table-layout:fixed;border-collapse:collapse;"><thead><tr><td style="height:56mm;padding:0 15mm 2mm;vertical-align:bottom;">' + sheetOwnerHtml(dir, patient) + '</td></tr></thead>' +
      '<tbody><tr><td dir="' + dir + '" style="padding:0 15mm;line-height:1.7;' + (dir === "ltr" ? "text-align:left;" : "") + '">' + bodyHtml + '</td></tr></tbody>' +
      '<tfoot><tr><td style="height:58mm;padding:0;"></td></tr></tfoot></table>' +
      '</div>';
  }
  // whose sheet this is: written on every printed page
  function sheetOwnerHtml(dir, patient) {
    if (!patient) return "";
    var code = patient.patient_code ? '<span dir="ltr">' + escapeHtml(patient.patient_code) + '</span>' : "—";
    return '<div data-sheet-owner dir="' + dir + '" style="font-size:11px;line-height:1.5;font-weight:700;color:#16212E;' + (dir === "ltr" ? "text-align:left;" : "text-align:right;") + '">' +
      (dir === "ltr" ? "Patient: " : "المريض: ") + '<bdi>' + escapeHtml(patient.full_name) + '</bdi> · ' + (dir === "ltr" ? "File No.: " : "رقم الملف: ") + code + '</div>';
  }

  // صور الأشعة المرفقة بتقرير (Echo/أسنان) في صفحات طباعة منفصلة — شبكة
  // ٤ أو ٦ صور في الصفحة (يختارها المستخدم)، كل صورة كـdata URL (مفيش
  // اعتماد على blob: قد ميتفتحش صح في نافذة الطباعة المنفصلة)
  var XRAY_PER_PAGE_KEY = "ssmpd_xray_per_page";
  function promptXrayPerPage() {
    var def = localStorage.getItem(XRAY_PER_PAGE_KEY) || "4";
    var v = window.prompt(say("كام صورة أشعة في الصفحة الواحدة؟ اكتب 4 أو 6 (سيب الخانة فاضية عشان متطبعش الصور)", "كم صورة أشعة في الصفحة الواحدة؟ اكتب 4 أو 6 (اترك الخانة فارغة لعدم طباعة الصور)"), def);
    if (v === null || v.trim() === "") return 0;
    v = parseInt(v, 10);
    v = v >= 5 ? 6 : 4;
    localStorage.setItem(XRAY_PER_PAGE_KEY, String(v));
    return v;
  }
  function fetchImagesAsDataUrls(images) {
    return Promise.all(images.map(function (im) {
      var f = im.patient_files || {};
      return window.SSMPDDb.downloadPatientFile(f.id).then(function (res) {
        return new Promise(function (resolve) {
          var reader = new FileReader();
          reader.onload = function () { resolve(reader.result); };
          reader.onerror = function () { resolve(null); };
          reader.readAsDataURL(res.blob);
        });
      }).catch(function () { return null; });
    })).then(function (urls) { return urls.filter(Boolean); });
  }
  function buildXrayImagesPagesHtml(dataUrls, perPage, patient) {
    if (!dataUrls.length || !perPage) return "";
    var rows = Math.ceil(perPage / 2);
    var gapMM = 5;
    // المساحة المتاحة جوه هيدر/فوتر letterheadPageHtml هي 297 - 56 (بادينج
    // علوي) - 58 (بادينج سفلي) = 183mm، ناقص مساحة عنوان "صور الأشعة
    // المرفقة" وهامشه (~10mm) = ~171mm فعليًا. اتحط 168mm (هامش أمان 3mm)
    // بدل الرقم القديم (160mm) عشان الصور تاخد مساحة أكبر رأسيًا زي ما طلب
    // المستخدم، مع `overflow:hidden` كطبقة حماية تمنع أي فيضان بسيط يدفع
    // لصفحة تانية. هوامش الصفحة الجانبية هنا مخصوصة (8mm بدل 15mm الافتراضية
    // في letterheadPageHtml) عشان الصور تاخد عرض أكبر برضه.
    var gridAreaMM = 168;
    var sideMM = 8;
    var cellH = ((gridAreaMM - (rows - 1) * gapMM) / rows).toFixed(1);
    var pages = "";
    var chunkIndex = 0;
    for (var i = 0; i < dataUrls.length; i += perPage) {
      var chunk = dataUrls.slice(i, i + perPage);
      var cellsHtml = chunk.map(function (src) {
        return '<div style="height:' + cellH + 'mm;display:flex;align-items:center;justify-content:center;border:1px solid #ddd;border-radius:4px;overflow:hidden;">' +
          '<img src="' + src + '" style="max-width:100%;max-height:100%;object-fit:contain;"></div>';
      }).join("");
      var grid = '<div style="text-align:center;font-size:13px;font-weight:700;margin-bottom:5mm;">صور الأشعة المرفقة</div>' +
        '<div style="height:' + gridAreaMM + 'mm;overflow:hidden;display:grid;grid-template-columns:1fr 1fr;gap:' + gapMM + 'mm;">' + cellsHtml + '</div>';
      var page = '<div style="position:relative;width:210mm;min-height:297mm;margin:0 auto;">' +
        '<img src="' + PRINT_LETTERHEAD_HEADER_URL + '" style="position:fixed;top:0;left:0;width:210mm;display:block;">' +
        '<img src="' + PRINT_LETTERHEAD_FOOTER_URL + '" style="position:fixed;bottom:0;left:0;width:210mm;display:block;">' +
        '<div style="position:absolute;top:50mm;right:15mm;left:15mm;">' + sheetOwnerHtml("rtl", patient) + '</div>' +
        '<div dir="rtl" style="position:relative;padding:56mm ' + sideMM + 'mm 58mm;box-sizing:border-box;">' + grid + '</div>' +
        '</div>';
      // أول شنك صور مالوش page-break-before إجباري — بيتسيب يكمل تلقائي بعد
      // آخر التقرير (لو التقرير امتد لصفحة تانية زيادة عن المتوقع، إجبار فاصل
      // صفحة هنا كان بيسيب صفحة شبه فاضية (باقي التقرير القليل) قبل ما الصور
      // تبدأ في صفحة تالتة منفصلة). الشناكات اللي بعد كده (لو الصور كتير
      // ومحتاجة أكتر من صفحة) بتفضل كل واحدة في صفحة جديدة زي المتوقع.
      pages += '<div style="' + (chunkIndex > 0 ? "page-break-before:always;" : "") + 'page-break-inside:avoid;">' + page + '</div>';
      chunkIndex++;
    }
    return pages;
  }

  // ---------- طباعة "تقرير طبي" (نص حر) بشكل الفورم الرسمي ----------
  function printMedicalReport(patient, report) {
    var MR = window.SSMPDMedicalReport;
    if (MR && MR.printFromRow) return MR.printFromRow(patient, report); // v2: A4 letterhead on every page, waits for approval
    return legacyPrintMedicalReport(patient, report);
  }
  function legacyPrintMedicalReport(patient, report) {
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    var bodyParagraphs = (report.body_text || "").split(/\n{2,}/).map(function (p) {
      return '<p style="margin:0 0 14px;">' + escapeHtml(p).replace(/\n/g, "<br>") + '</p>';
    }).join("");
    var reportTitle = "تقرير طبي" + (report.specialty ? (" - " + report.specialty) : "");
    var body =
      '<h1 style="font-size:28px;color:#0F369D;text-align:right;margin:0 0 4px;">' + escapeHtml(reportTitle) + '</h1>' +
      '<div style="color:#F15A22;font-size:13px;text-align:right;border-bottom:1px solid #ccc;padding-bottom:10px;margin-bottom:22px;font-style:italic;">Medical Report</div>' +
      "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6%3A-->المريض:</b> " + escapeHtml(patient.full_name) + '</p>' +
      (patient.age != null ? "<p style=\"margin:0 0 4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%85%D8%B1%3A-->العمر:</b> " + escapeHtml(String(patient.age)) + ' عام</p>' : '') +
      "<p style=\"margin:0 0 22px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%3A-->التاريخ:</b> " + fmtDate(report.report_date) + '</p>' +
      bodyParagraphs +
      '<p style="margin:22px 0;">وتفضلوا بقبول فائق الاحترام والتقدير</p>' +
      '<div style="margin-top:50px;"><div>المدير الطبي:</div><div style="font-weight:700;margin-top:4px;">' + escapeHtml(report.doctor_name || "د.دينا حسني") + '</div></div>';
    win.document.open();
    win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>' + escapeHtml(reportTitle) + ' — ' + escapeHtml(patient.full_name) + '</title>' +
      '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:0;}body{margin:0;font-size:14px;line-height:1.9;}</style></head>' +
      '<body>' + letterheadPageHtml("rtl", body, patient) + '</body></html>');
    win.document.close();
    waitForImagesThenPrint(win, 3000);
  }

  // ---------- طباعة Echocardiography Report بشكل الفورم الرسمي ----------
  function printEchoReport(patient, report) {
    var perPage = promptXrayPerPage();
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    var dims = report.dimensions || {};
    var left = ["lvedd", "lvesd", "lv_swt", "lv_pwt", "ef"];
    var right = ["left_atrium", "ao_root", "ao_excursion", "rt_ventricle", "fs"];
    var byKey = {};
    ECHO_DIMENSIONS.forEach(function (d) { byKey[d.key] = d; });
    var rows = "";
    for (var i = 0; i < 5; i++) {
      var l = byKey[left[i]], rt = byKey[right[i]];
      rows += '<tr>' +
        '<td style="border:1px solid #999;padding:4px 8px;font-weight:700;">' + l.label + '</td>' +
        '<td style="border:1px solid #999;padding:4px 8px;text-align:center;">' + escapeHtml(dims[l.key] || "") + '</td>' +
        '<td style="border:1px solid #999;padding:4px 8px;font-style:italic;color:#333;background:#f2f2f2;">' + (l.ref || "") + '</td>' +
        '<td style="border:1px solid #999;padding:4px 8px;font-weight:700;">' + rt.label + '</td>' +
        '<td style="border:1px solid #999;padding:4px 8px;text-align:center;">' + escapeHtml(dims[rt.key] || "") + '</td>' +
        '<td style="border:1px solid #999;padding:4px 8px;font-style:italic;color:#333;background:#f2f2f2;">' + (rt.ref || "") + '</td>' +
        '</tr>';
    }
    function summaryLinesHtml(text) {
      return (text || "").split(/\n/).filter(function (l) { return l.trim(); }).map(function (l) {
        var trimmed = l.trim();
        var sub = /^-\s*/.test(trimmed);
        var t = escapeHtml(sub ? trimmed.replace(/^-\s*/, "") : trimmed);
        if (sub) {
          return '<div style="margin:0 0 4px 22px;">• ' + t + '</div>';
        }
        return '<div style="margin:0 0 4px;font-weight:700;">➢ ' + t + '</div>';
      }).join("");
    }
    function conclusionLinesHtml(text) {
      return (text || "").split(/\n/).filter(function (l) { return l.trim(); }).map(function (l) {
        return '<div style="margin:0 0 4px;font-weight:700;text-align:center;">' + escapeHtml(l.trim()) + '</div>';
      }).join("");
    }
    var body =
      '<h1 style="font-size:20px;text-align:center;text-decoration:underline;font-style:italic;margin:0 0 18px;">Echocardiography Report</h1>' +
      '<div style="display:flex;justify-content:space-between;font-size:13px;margin-bottom:4px;"><b>Name: ' + escapeHtml(report.patient_label || patient.full_name) + '</b><b>Date: ' + fmtDate(report.report_date) + '</b></div>' +
      (report.referred_by ? '<div style="font-size:13px;margin-bottom:10px;"><b>Referred By: ' + escapeHtml(report.referred_by) + '</b></div>' : '<div style="margin-bottom:10px;"></div>') +
      '<div style="text-align:center;text-decoration:underline;font-size:12px;margin-bottom:6px;">Dimensions:</div>' +
      '<table style="width:100%;border-collapse:collapse;font-size:12px;margin-bottom:16px;">' +
      '<tr><td style="border:1px solid #999;padding:4px 8px;font-style:italic;">Items</td><td style="border:1px solid #999;"></td><td style="border:1px solid #999;padding:4px 8px;font-style:italic;">Normal reference</td>' +
      '<td style="border:1px solid #999;padding:4px 8px;font-style:italic;">Items</td><td style="border:1px solid #999;"></td><td style="border:1px solid #999;padding:4px 8px;font-style:italic;">Normal reference</td></tr>' +
      rows + '</table>' +
      '<div style="text-align:center;text-decoration:underline;font-size:12px;margin-bottom:6px;">Summary</div>' +
      '<div style="font-size:12px;margin-bottom:16px;">' + summaryLinesHtml(report.summary_text) + '</div>' +
      '<div style="text-decoration:underline;font-size:12px;margin-bottom:6px;">Conclusion:</div>' +
      '<div style="font-size:12px;margin-bottom:30px;">' + conclusionLinesHtml(report.conclusion_text) + '</div>' +
      '<div style="text-align:center;font-weight:700;font-size:13px;">' + escapeHtml(report.doctor_name || "Dr. Haytham Shaaban (MSc)") + '</div>';
    var finishEcho = function (imagesHtml) {
      win.document.open();
      win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>Echocardiography Report — ' + escapeHtml(patient.full_name) + '</title>' +
        '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:0;}html,body{direction:ltr;text-align:left;}body{margin:0;font-family:Georgia,\'Times New Roman\',serif;}*{-webkit-print-color-adjust:exact;print-color-adjust:exact;}</style></head>' +
        '<body>' + letterheadPageHtml("ltr", body, patient) + imagesHtml + '</body></html>');
      win.document.close();
      waitForImagesThenPrint(win, 4000);
    };
    if (perPage) {
      window.SSMPDDb.listEchoReportImages(report.id).then(function (images) {
        return fetchImagesAsDataUrls(images || []);
      }).then(function (urls) {
        finishEcho(buildXrayImagesPagesHtml(urls, perPage, patient));
      }).catch(function () { finishEcho(""); });
    } else {
      finishEcho("");
    }
  }

  // ---------- طباعة "تقرير أسنان" بشكل الفورم الرسمي ----------
  function printDentalReport(patient, report) {
    var perPage = promptXrayPerPage();
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    var sessions = report.sessions || [];
    var rows = sessions.length ? sessions.map(function (s) {
      return '<tr>' +
        '<td style="border:1px solid #999;padding:5px 8px;">' + fmtDate(s.date) + '</td>' +
        '<td style="border:1px solid #999;padding:5px 8px;text-align:center;">' + escapeHtml(s.tooth || "") + '</td>' +
        '<td style="border:1px solid #999;padding:5px 8px;">' + escapeHtml(s.service || "") + '</td>' +
        '<td style="border:1px solid #999;padding:5px 8px;">' + escapeHtml(s.notes || "") + '</td></tr>';
    }).join("") : '<tr><td colspan="4" style="border:1px solid #999;padding:8px;text-align:center;color:#888;">لا توجد جلسات مسجّلة</td></tr>';
    var field = function (label, value) {
      return '<p style="margin:0 0 8px;font-size:13px;"><b>' + label + ': </b>' + escapeHtml(value || "—") + '</p>';
    };
    var toothMarks = report.tooth_marks || [];
    var toothMarksHtml = toothMarks.length ?
      '<div style="text-align:center;margin:16px 0;">' +
      '<div style="position:relative;display:inline-block;">' +
      '<img src="' + PRINT_SITE_BASE + 'assets/img/dental-teeth-chart.png" style="width:420px;display:block;">' +
      toothMarks.map(function (p) {
        return '<div style="position:absolute;width:14px;height:14px;border-radius:50%;background:#0F369D;-webkit-print-color-adjust:exact;print-color-adjust:exact;border:2px solid #fff;transform:translate(-50%,-50%);left:' + p.x + '%;top:' + p.y + '%;"></div>';
      }).join("") +
      '</div>' +
      (toothMarks.some(function (p) { return p.note; }) ?
        '<div style="text-align:right;font-size:11px;margin-top:6px;">' +
        toothMarks.filter(function (p) { return p.note; }).map(function (p, i) { return '<div>● ' + escapeHtml(p.note) + '</div>'; }).join("") +
        '</div>' : '') +
      '</div>' : '';
    var body =
      '<h1 style="font-size:24px;color:#0F369D;text-align:right;margin:0 0 4px;">تقرير أسنان</h1>' +
      '<div style="display:flex;justify-content:space-between;font-size:13px;margin-bottom:14px;color:#555;"><span>' + escapeHtml(patient.full_name) + '</span><span>' + fmtDate(report.report_date) + '</span></div>' +
      field("الشكوى", report.chief_complaint) +
      field("الحالة المزمنة", report.chronic_condition) +
      field("علاج الأسنان السابق", report.previous_treatment) +
      field("خطة العلاج المقترحة", report.treatment_plan) +
      field("التركيبة (ثابتة/متحركة)", report.prosthesis_type) +
      field("الأمراض المزمنة", report.chronic_illnesses) +
      toothMarksHtml +
      "<div style=\"text-align:center;text-decoration:underline;font-size:13px;margin:16px 0 8px;\"> <!--ssmpd-i18n:%D8%AC%D8%AF%D9%88%D9%84%20%D8%A7%D9%84%D8%AC%D9%84%D8%B3%D8%A7%D8%AA-->جدول الجلسات</div>" +
      '<table style="width:100%;border-collapse:collapse;font-size:12px;margin-bottom:20px;" dir="rtl">' +
      "<tr><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</th><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\">رقم السن</th><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AE%D8%AF%D9%85%D8%A9-->الخدمة</th><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA-->ملاحظات</th></tr>" +
      rows + '</table>' +
      '<p style="margin:24px 0 0;font-size:13px;">وتفضلوا بقبول فائق الاحترام والتقدير</p>' +
      (report.doctor_name ? '<p style="text-align:left;margin-top:24px;font-weight:700;font-size:13px;">' + escapeHtml(report.doctor_name) + '</p>' : '');
    var finishDental = function (imagesHtml) {
      win.document.open();
      win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>تقرير أسنان — ' + escapeHtml(patient.full_name) + '</title>' +
        '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:0;}body{margin:0;}*{-webkit-print-color-adjust:exact;print-color-adjust:exact;}tr,table{page-break-inside:avoid;}</style></head>' +
        '<body>' + letterheadPageHtml("rtl", body, patient) + imagesHtml + '</body></html>');
      win.document.close();
      waitForImagesThenPrint(win, 4000);
    };
    if (perPage) {
      window.SSMPDDb.listDentalReportImages(report.id).then(function (images) {
        return fetchImagesAsDataUrls(images || []);
      }).then(function (urls) {
        finishDental(buildXrayImagesPagesHtml(urls, perPage, patient));
      }).catch(function () { finishDental(""); });
    } else {
      finishDental("");
    }
  }

  // ---------- طباعة "تقرير علاج طبيعي" بشكل الفورم الرسمي ----------
  function printPhysioReport(patient, report) {
    var perPage = promptXrayPerPage();
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    var sessions = report.sessions || [];
    var painPoints = report.pain_points || [];
    var field = function (label, value) {
      return '<p style="margin:0 0 8px;font-size:13px;"><b>' + label + ': </b>' + escapeHtml(value || "—") + '</p>';
    };
    var vitalsStr = function (v) {
      v = v || {};
      var parts = [];
      if (v.weight) parts.push("و " + v.weight);
      if (v.pulse) parts.push("ن " + v.pulse);
      if (v.blood_pressure) parts.push("ض " + v.blood_pressure);
      if (v.blood_sugar) parts.push("س " + v.blood_sugar);
      return parts.length ? escapeHtml(parts.join(" · ")) : "—";
    };
    var rows = sessions.length ? sessions.map(function (s, i) {
      return '<tr>' +
        '<td style="border:1px solid #999;padding:4px 6px;text-align:center;">' + (i + 1) + '</td>' +
        '<td style="border:1px solid #999;padding:4px 6px;">' + fmtDate(s.date) + '</td>' +
        '<td style="border:1px solid #999;padding:4px 6px;">' + escapeHtml((s.treatments || []).join(", ")) + '</td>' +
        '<td style="border:1px solid #999;padding:4px 6px;text-align:center;">' + escapeHtml(s.duration || "") + '</td>' +
        '<td style="border:1px solid #999;padding:4px 6px;font-size:10px;">' + vitalsStr(s.vitals) + '</td>' +
        '<td style="border:1px solid #999;padding:4px 6px;">' + escapeHtml(s.notes || "") + '</td></tr>';
    }).join("") : '<tr><td colspan="6" style="border:1px solid #999;padding:8px;text-align:center;color:#888;">لا توجد جلسات مسجّلة</td></tr>';
    var painPointsHtml = painPoints.length ?
      '<div style="text-align:center;">' +
      '<div style="position:relative;display:inline-block;">' +
      '<img src="' + PRINT_SITE_BASE + 'assets/img/physio-body-diagram.png" style="width:210px;display:block;">' +
      painPoints.map(function (p, i) {
        return '<div style="position:absolute;width:14px;height:14px;border-radius:50%;background:#D0402A;-webkit-print-color-adjust:exact;print-color-adjust:exact;border:2px solid #fff;transform:translate(-50%,-50%);left:' + p.x + '%;top:' + p.y + '%;display:flex;align-items:center;justify-content:center;font-size:9px;font-weight:700;color:#fff;line-height:1;">' + (i + 1) + '</div>';
      }).join("") +
      '</div>' +
      '<div style="text-align:right;font-size:10px;margin-top:6px;">' +
      painPoints.map(function (p, i) { return '<div>● نقطة ' + (i + 1) + (p.note ? ': ' + escapeHtml(p.note) : '') + '</div>'; }).join("") +
      '</div>' +
      '</div>' : '';
    var sessionsTableHtml =
      "<div style=\"text-align:center;text-decoration:underline;font-size:13px;margin:0 0 8px;\"> <!--ssmpd-i18n:%D8%AC%D8%AF%D9%88%D9%84%20%D8%A7%D9%84%D8%AC%D9%84%D8%B3%D8%A7%D8%AA-->جدول الجلسات</div>" +
      '<table style="width:100%;border-collapse:collapse;font-size:11px;" dir="rtl">' +
      "<tr><th style=\"border:1px solid #999;padding:4px 6px;background:#f2f2f2;\">#</th><th style=\"border:1px solid #999;padding:4px 6px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</th><th style=\"border:1px solid #999;padding:4px 6px;background:#f2f2f2;\">نوع العلاج</th><th style=\"border:1px solid #999;padding:4px 6px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AF%D8%A9-->المدة</th><th style=\"border:1px solid #999;padding:4px 6px;background:#f2f2f2;\">القياسات الحيوية</th><th style=\"border:1px solid #999;padding:4px 6px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA-->ملاحظات</th></tr>" +
      rows + '</table>';
    var body =
      '<h1 style="font-size:24px;color:#0F369D;text-align:right;margin:0 0 4px;">تقرير علاج طبيعي</h1>' +
      '<div style="display:flex;justify-content:space-between;font-size:13px;margin-bottom:14px;color:#555;"><span>' + escapeHtml(patient.full_name) + '</span><span>' + fmtDate(report.visit_date) + '</span></div>' +
      field("التخصص", report.specialty) +
      field("الطبيب المعالج", report.doctor_name) +
      field("سبب الزيارة", report.visit_reason) +
      field("أمراض مزمنة", report.chronic_diseases) +
      field("العمليات الجراحية", report.surgeries) +
      field("تاريخ مرضي بالعائلة", report.family_history) +
      field("Diagnosis (تشخيص الحالة)", report.diagnosis) +
      '<div style="display:flex;gap:14px;align-items:flex-start;margin-top:12px;">' +
      '<div style="flex:1;min-width:0;">' + sessionsTableHtml + '</div>' +
      (painPointsHtml ? '<div style="flex:0 0 220px;">' + painPointsHtml + '</div>' : '') +
      '</div>';
    var finishPhysio = function (imagesHtml) {
      win.document.open();
      win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>تقرير علاج طبيعي — ' + escapeHtml(patient.full_name) + '</title>' +
        '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:0;}body{margin:0;}*{-webkit-print-color-adjust:exact;print-color-adjust:exact;}tr,table{page-break-inside:avoid;}</style></head>' +
        '<body>' + letterheadPageHtml("rtl", body, patient) + imagesHtml + '</body></html>');
      win.document.close();
      waitForImagesThenPrint(win, 4000);
    };
    if (perPage) {
      window.SSMPDDb.listPhysioReportImages(report.id).then(function (images) {
        return fetchImagesAsDataUrls(images || []);
      }).then(function (urls) {
        finishPhysio(buildXrayImagesPagesHtml(urls, perPage, patient));
      }).catch(function () { finishPhysio(""); });
    } else {
      finishPhysio("");
    }
  }

  // ================= التغذية: قوالب وجبات + زيارات + تتبع التزام =================
  function addMealRowHtml(m, container) {
    m = m || {};
    var row = document.createElement("div");
    row.innerHTML = '<div class="meal-row" style="border:1px solid var(--c-border);border-radius:8px;padding:8px;margin-bottom:8px;display:flex;gap:6px;flex-wrap:wrap;">' +
      '<input data-meal-name placeholder="اسم الوجبة (مثال: الإفطار)" value="' + escapeHtml(m.name || '') + '" style="flex:2;min-width:120px;">' +
      '<input data-meal-ingredients placeholder="المكونات (افصل بفاصلة)" value="' + escapeHtml((m.ingredients || []).join('، ')) + '" style="flex:3;min-width:180px;">' +
      '<input data-meal-calories type="number" placeholder="السعرات" value="' + escapeHtml(m.calories != null ? String(m.calories) : '') + '" style="flex:1;min-width:80px;">' +
      "<button type=\"button\" class=\"btn danger sm\" data-remove-meal> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div>";
    row = row.firstElementChild;
    row.setAttribute("data-meal-id", m.id || ("m_" + Date.now() + "_" + Math.random().toString(36).slice(2, 8)));
    container.appendChild(row);
    row.querySelector("[data-remove-meal]").onclick = function () { row.remove(); };
    return row;
  }

  function readMealRows(container) {
    return Array.prototype.slice.call(container.querySelectorAll(".meal-row")).map(function (row) {
      return {
        id: row.getAttribute("data-meal-id"),
        name: row.querySelector("[data-meal-name]").value.trim(),
        ingredients: row.querySelector("[data-meal-ingredients]").value.split(/[،,]/).map(function (s) { return s.trim(); }).filter(Boolean),
        calories: row.querySelector("[data-meal-calories]").value ? Number(row.querySelector("[data-meal-calories]").value) : null
      };
    }).filter(function (m) { return m.name; });
  }

  // ---------- إدارة قوالب الوجبات الجاهزة (منفصلة عن أي مريض) ----------
  function openNutritionTemplateFormModal(existingTemplate, onSaved) {
    var t = existingTemplate || {};
    var isEdit = !!existingTemplate;
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل قالب وجبات" : "قالب وجبات جديد") + '</h3><button class="modal-close">×</button></div>' +
      '<div class="field"><label>اسم الجدول</label><input id="nt-name" value="' + escapeHtml(t.name || '') + '"></div>' +
      '<div class="field"><label>التشخيص (' + say('الحالة اللي الجدول ده مناسب لها', 'الحالة التي يناسبها هذا الجدول') + ')</label><textarea id="nt-diagnosis" rows="2">' + escapeHtml(t.diagnosis_summary || '') + '</textarea></div>' +
      '<div class="field"><label>الوجبات</label><div id="nt-meals"></div>' +
      '<button type="button" class="btn ghost sm" id="nt-add-meal">+ إضافة وجبة</button></div>' +
      "<button class=\"btn block\" id=\"nt-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);
    var mealsContainer = document.getElementById("nt-meals");
    (t.meals && t.meals.length ? t.meals : []).forEach(function (m) { addMealRowHtml(m, mealsContainer); });
    document.getElementById("nt-add-meal").onclick = function () { addMealRowHtml(null, mealsContainer); };
    onSave(backdrop, "#nt-save", function () {
      var name = document.getElementById("nt-name").value.trim();
      if (!name) { T.show(say("اكتب اسم الجدول الأول", "اكتب اسم الجدول أولًا"), "error"); return; }
      var patch = { name: name, diagnosis_summary: document.getElementById("nt-diagnosis").value.trim(), meals: readMealRows(mealsContainer) };
      if (isEdit) patch.id = t.id;
      return window.SSMPDDb.saveNutritionTemplate(patch, me && me.id).then(function () {
        T.show(say("اتحفظ القالب", "حُفظ القالب"));
        backdrop.remove();
        if (onSaved) onSaved();
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  function openNutritionTemplateManagerModal(onChange) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>قوالب الوجبات الجاهزة</h3><button class="modal-close">×</button></div>' +
      '<button class="btn ghost sm" id="nt-new" style="margin-bottom:10px;">+ قالب جديد</button>' +
      "<div id=\"nt-list\"><div class=\"loading\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</div></div></div>";
    document.body.appendChild(backdrop);
    backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); if (onChange) onChange(); };
    backdrop.onclick = function (e) { if (e.target === backdrop) { backdrop.remove(); if (onChange) onChange(); } };
    function reload() {
      window.SSMPDDb.listNutritionTemplates().then(function (templates) {
        var listEl = document.getElementById("nt-list");
        if (!templates.length) { listEl.innerHTML = '<p style="font-size:12px;color:var(--c-muted);">' + say('مفيش قوالب محفوظة لسه.', 'لا توجد قوالب محفوظة بعد.') + '</p>'; return; }
        listEl.innerHTML = templates.map(function (t) {
          var creator = t.admins ? t.admins.name : "—";
          return '<div style="border-bottom:1px solid var(--c-border);padding:8px 0;font-size:12px;">' +
            '<div style="display:flex;justify-content:space-between;align-items:center;gap:8px;">' +
            '<b>' + escapeHtml(t.name) + '</b>' +
            '<button class="btn ghost sm" data-edit-template="' + t.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button></div>" +
            (t.diagnosis_summary ? '<div style="color:var(--c-muted);margin-top:2px;">' + escapeHtml(t.diagnosis_summary) + '</div>' : '') +
            '<div style="color:var(--c-muted);margin-top:4px;">منشئ الجدول: ' + escapeHtml(creator) + ' · عدد مرات الاستخدام: ' + (t.usage_count || 0) + '</div></div>';
        }).join("");
        listEl.querySelectorAll("[data-edit-template]").forEach(function (btn) {
          btn.onclick = function () {
            var t = templates.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-template"); })[0];
            if (t) openNutritionTemplateFormModal(t, reload);
          };
        });
      }).catch(function (e) { document.getElementById("nt-list").innerHTML = '<div class="err-msg">خطأ: ' + sayErr(e) + '</div>'; });
    }
    document.getElementById("nt-new").onclick = function () { openNutritionTemplateFormModal(null, reload); };
    reload();
  }

  // ---------- زيارة تغذية لمريض ----------
  // Staff reads remain under the existing dashboard RLS. Stop polling when the view closes.
  function watchNutritionStatus(el, visit) {
    var ui = window.SwnwNutritionView, version = 0;
    var today=ui.today(),defaultFrom=ui.shiftDay(today,-6);if(defaultFrom<visit.visit_date)defaultFrom=visit.visit_date;
    el.innerHTML = "<div class=\"nutrition-history-head\"><div><h5>سجل متابعة الوجبات</h5><p class=\"nutrition-date-note\">آخر الأيام أولًا. اضغط على «تم» لمعرفة وقت التأكيد ومن سجّله.</p></div><div class=\"nutrition-range\"><label> <!--ssmpd-i18n:%D9%85%D9%86-->من <input type=\"date\" data-from min=\""+escapeHtml(visit.visit_date)+'" max="'+today+'" value="'+defaultFrom+"\"></label><label> <!--ssmpd-i18n:%D8%A5%D9%84%D9%89-->إلى <input type=\"date\" data-to min=\""+escapeHtml(visit.visit_date)+'" max="'+today+'" value="'+today+'"></label><button type="button" class="btn ghost sm" data-last-week>آخر ٧ أيام</button></div></div><p class="nutrition-date-note">الجدول يجمع المتابعة اليومية والتأكيدات الأقدم حسب وقت تسجيلها بتوقيت القاهرة. عدم وجود تأكيد لا يعني أن المريض لم يتناول الوجبة.</p><div data-daily-status></div><details class="nutrition-legacy"><summary>تأكيدات أقدم بلا وقت مسجل</summary><p>لا يمكن وضع هذه التأكيدات في يوم محدد.</p><div data-legacy-status></div></details>';
    var from = el.querySelector('[data-from]'), to=el.querySelector('[data-to]'),target = el.querySelector('[data-daily-status]');
    function refresh() {
      if (!el.isConnected) return;
      var token = ++version;
      if (!from.value || !to.value || from.value < visit.visit_date || to.value > ui.today() || from.value > to.value) { target.textContent = 'اختر فترة صحيحة من تاريخ الزيارة حتى اليوم.'; return; }
      Promise.all([
        window.SSMPDDb.listNutritionDailyCompletionHistory(visit.id, from.value, to.value),
        window.SSMPDDb.listNutritionMealCompletions(visit.id).catch(function(){return [];})
      ]).then(function(results){
        var daily=results[0]||[],legacy=results[1]||[],dailyKeys=new Set(daily.map(function(r){return r.tracking_date+'|'+r.meal_id;}));
        var datedLegacy=legacy.filter(function(r){return r&&r.completed===true&&r.completed_at&&ui.cairoDay(r.completed_at);}).map(function(r){return {meal_id:r.meal_id,meal_name_snapshot:r.meal_name_snapshot||'',tracking_date:ui.cairoDay(r.completed_at),completed:true,completed_at:r.completed_at,recorded_by_admin_id:r.recorded_by_admin_id,recorded_by_account_id:r.recorded_by_account_id,legacy:true};}).filter(function(r){return r.tracking_date>=from.value&&r.tracking_date<=to.value&&!dailyKeys.has(r.tracking_date+'|'+r.meal_id);});
        var undatedLegacy=legacy.filter(function(r){return !(r&&r.completed===true&&r.completed_at&&ui.cairoDay(r.completed_at));});
        if(el.isConnected && token === version){
          target.innerHTML = ui.history(visit.meals, daily.concat(datedLegacy), from.value, to.value);
          el.querySelector('[data-legacy-status]').innerHTML=undatedLegacy.length?ui.status(visit.meals,undatedLegacy):'<p>لا توجد تأكيدات أقدم بلا وقت مسجل.</p>';
        }
      }).catch(function(){if(el.isConnected && token === version) target.textContent = 'تعذر تحميل سجل المتابعة. غيّر الفترة أو حاول مرة أخرى.';});
    }
    function changed(){target.textContent='جاري التحميل…';refresh();}
    from.onchange=changed;to.onchange=changed;
    el.querySelector('[data-last-week]').onclick=function(){to.value=ui.today();from.value=ui.shiftDay(to.value,-6);if(from.value<visit.visit_date)from.value=visit.visit_date;changed();};
    function poll(){if(!el.isConnected)return;if(!document.hidden && el.closest('details.nutrition-visit-card').open)refresh();setTimeout(poll,15000);}
    refresh();setTimeout(poll,15000);
  }

  function openNutritionVisitFormModal(patient, existingVisit, onSaved) {
    var v = existingVisit || {};
    var isEdit = !!existingVisit;
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل زيارة تغذية" : "زيارة تغذية جديدة") + '</h3><button class="modal-close">×</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);margin:-6px 0 10px;">المريض: ' + escapeHtml(patient.full_name) + '</p>' +
      '<div style="display:flex;gap:8px;">' +
      "<div class=\"field\" style=\"flex:1;\"><label> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%B2%D9%8A%D8%A7%D8%B1%D8%A9-->تاريخ الزيارة</label><input id=\"nv-date\" type=\"date\" value=\"" + (v.visit_date || new Date().toISOString().slice(0, 10)) + '"></div>' +
      '<div class="field" style="flex:1;"><label>التوقيت</label><input id="nv-time" type="time" value="' + escapeHtml(v.visit_time || '') + '"></div>' +
      '<div class="field" style="flex:1;"><label>الطبيب المعالج</label><input id="nv-doctor" value="' + escapeHtml(v.doctor_name || '') + '"></div>' +
      '</div>' +
      '<div style="display:flex;gap:8px;">' +
      '<div class="field" style="flex:1;"><label>الوزن</label><input id="nv-weight" value="' + escapeHtml(v.weight || '') + '"></div>' +
      '<div class="field" style="flex:1;"><label>نسبة الدهون</label><input id="nv-fat" value="' + escapeHtml(v.body_fat_percentage || '') + '"></div>' +
      '</div>' +
      '<div class="field"><label>الأدوية</label><input id="nv-meds" value="' + escapeHtml(v.medications || '') + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA-->ملاحظات</label><textarea id=\"nv-notes\" rows=\"2\">" + escapeHtml(v.notes || '') + '</textarea></div>' +
      '<div class="field"><label>جدول الوجبات (Daily Meals)</label>' +
      '<div style="display:flex;gap:8px;align-items:center;margin-bottom:8px;">' +
      '<select id="nv-template-pick" style="flex:1;"><option value="">— استخدام قالب محفوظ —</option></select>' +
      '<button type="button" class="btn ghost sm" id="nv-manage-templates">القوالب</button></div>' +
      (isEdit ? '<label class="nutrition-day">يوم المتابعة <input id="nv-tracking-day" type="date" min="'+escapeHtml(v.visit_date)+'" max="'+window.SwnwNutritionView.today()+'" value="'+window.SwnwNutritionView.today()+'"></label>' : '') +
      '<div id="nv-meals"></div>' +
      '<button type="button" class="btn ghost sm" id="nv-add-meal">+ إضافة وجبة</button>' +
      (v.template_name_snapshot ? '<div style="font-size:11px;color:var(--c-muted);margin-top:6px;">مبني على قالب: ' + escapeHtml(v.template_name_snapshot) + '</div>' : '') +
      '</div>' +
      '<div class="field" id="nv-files-field"><label>مستندات مرفقة</label>' +
      (isEdit ?
        '<div style="display:flex;gap:8px;align-items:center;margin-bottom:8px;">' +
        '<input type="file" id="nv-files-input" accept="image/*,application/pdf" multiple style="flex:1;">' +
        "<button class=\"btn ghost sm\" id=\"nv-files-add\"> <!--ssmpd-i18n:%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->إضافة</button></div>" +
        '<div id="nv-files-status" style="font-size:11px;color:var(--c-muted);margin-bottom:6px;"></div>' +
        '<div id="nv-files-list"></div>'
        : '<p style="font-size:12px;color:var(--c-muted);">' + say('احفظ الزيارة الأول، وبعدين هيظهر لك اختيار إضافة المستندات.', 'احفظ الزيارة أولًا، ثم يظهر خيار إضافة المستندات.') + '</p>') +
      '</div>' +
      "<button class=\"btn block\" id=\"nv-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div>";
    document.body.appendChild(backdrop);
    guardForm(backdrop);

    var mealsContainer = document.getElementById("nv-meals");
    var mealTemplateId = v.template_id || null;
    var mealTemplateName = v.template_name_snapshot || "";
    var completions = {}; // meal_id -> completion row
    var completionsLoaded = false, completionWrites = 0, completionVersion = 0, completionTimer;
    var trackingDay = backdrop.querySelector("#nv-tracking-day");

    function renderMeals(meals) {
      mealsContainer.innerHTML = "";
      (meals || []).forEach(function (m) { addMealRowHtml(m, mealsContainer); });
      if (isEdit) applyCompletionUi();
    }
    function applyCompletionUi() {
      mealsContainer.querySelectorAll(".meal-row").forEach(function (row) {
        var mid = row.getAttribute("data-meal-id");
        var previous = row.querySelector("[data-meal-done]");
        if (previous && previous.dataset.saving === "1") return;
        if (previous) previous.parentElement.remove();
        var c = completions[mid];
        var wrap = document.createElement("label");
        wrap.style.cssText = "display:flex;align-items:center;gap:4px;font-size:11px;flex-basis:100%;margin-top:4px;";
        wrap.innerHTML = '<input type="checkbox" data-meal-done' + (c && c.completed ? " checked" : "") + '> تم تأكيد تناولها' +
          (c && c.completed && c.completed_at ? ' <span style="color:var(--c-muted);">وقت التأكيد · ' + window.SwnwNutritionView.confirmed(c.completed_at) + '</span>' : '');
        row.appendChild(wrap);
        wrap.querySelector("[data-meal-done]").disabled = !completionsLoaded || !(v.meals || []).some(function(m){return m.id === mid;}) || !trackingDay.value || trackingDay.value < v.visit_date || trackingDay.value > window.SwnwNutritionView.today();
        wrap.querySelector("[data-meal-done]").onchange = function (e) {
          var checkbox = e.target, desired = checkbox.checked, prior = !!(completions[mid] && completions[mid].completed);
          checkbox.disabled = true; checkbox.dataset.saving = "1"; completionWrites++; completionVersion++; trackingDay.disabled = true;
          window.SSMPDDb.setNutritionDailyCompletion(existingVisit.id, mid, trackingDay.value, desired).then(function (row2) {
            completions[mid] = row2;
          }).catch(function (err) { T.show("خطأ: " + sayErr(err), "error"); checkbox.checked = prior; }).finally(function () { completionWrites--; trackingDay.disabled = completionWrites > 0; checkbox.disabled = false; delete checkbox.dataset.saving; applyCompletionUi(); });
        };
      });
    }
    function loadCompletions() {
      clearTimeout(completionTimer);
      if (!isEdit || !backdrop.isConnected) return;
      var readVersion = ++completionVersion;
      if (completionWrites || document.hidden) { completionTimer = setTimeout(loadCompletions, 15000); return; }
      window.SSMPDDb.listNutritionDailyCompletions(existingVisit.id, trackingDay.value).then(function (rows) {
        if (!backdrop.isConnected || completionWrites || readVersion !== completionVersion) return;
        completionsLoaded = true;
        completions = {};
        (rows || []).forEach(function (r) { completions[r.meal_id] = r; });
        applyCompletionUi();
      }).catch(function () { T.show("تعذر تحديث حالة الوجبات", "error"); }).finally(function () {
        if (backdrop.isConnected) { clearTimeout(completionTimer); completionTimer = setTimeout(loadCompletions, 15000); }
      });
    }

    renderMeals(v.meals || []);
    if(trackingDay) trackingDay.onchange = function(){ completionsLoaded=false; completions={}; applyCompletionUi(); loadCompletions(); };
    loadCompletions();
    document.getElementById("nv-add-meal").onclick = function () { addMealRowHtml(null, mealsContainer); };

    function loadTemplatesIntoSelect() {
      window.SSMPDDb.listNutritionTemplates().then(function (templates) {
        var sel = document.getElementById("nv-template-pick");
        var current = sel.value;
        sel.innerHTML = '<option value="">— استخدام قالب محفوظ —</option>' +
          templates.map(function (t) { return '<option value="' + t.id + '">' + escapeHtml(t.name) + '</option>'; }).join("");
        sel.value = current;
        sel.onchange = function () {
          if (!sel.value) return;
          var t = templates.filter(function (x) { return String(x.id) === sel.value; })[0];
          if (!t) return;
          mealTemplateId = t.id;
          mealTemplateName = t.name;
          renderMeals(t.meals || []);
          sel.value = "";
          T.show(say("اتنسخت وجبات القالب — تقدر تعدّل فيها قبل الحفظ", "نُسخت وجبات القالب، ويمكنك تعديلها قبل الحفظ"));
        };
      }).catch(function () {});
    }
    loadTemplatesIntoSelect();
    document.getElementById("nv-manage-templates").onclick = function () { openNutritionTemplateManagerModal(loadTemplatesIntoSelect); };

    if (isEdit) {
      window.SSMPDDb.listNutritionVisitFiles(existingVisit.id).then(function (files) { renderPhysioImagesList(document.getElementById("nv-files-list"), files || []); }).catch(function () {});
      document.getElementById("nv-files-add").onclick = function () {
        var input = document.getElementById("nv-files-input");
        var fileList = Array.prototype.slice.call(input.files || []);
        if (!fileList.length) { T.show(say("اختار مستند أو أكتر الأول", "اختر مستندًا أو أكثر أولًا"), "error"); return; }
        var statusEl = document.getElementById("nv-files-status");
        var addBtn = document.getElementById("nv-files-add");
        addBtn.disabled = true;
        var done = 0;
        statusEl.textContent = say("بيرفع 0/", "جارٍ الرفع 0/") + fileList.length + "…";
        var chain = Promise.resolve();
        fileList.forEach(function (file) {
          chain = chain.then(function () {
            var fd = new FormData();
            fd.append("patient_id", patient.id);
            fd.append("category", "other");
            fd.append("other_description", "مستند مرفق بزيارة تغذية — " + (v.visit_date || existingVisit.visit_date || ""));
            fd.append("file", file);
            return window.SSMPDDb.uploadPatientFile(fd).then(function (res) {
              return window.SSMPDDb.linkNutritionVisitFile(existingVisit.id, res.file.id);
            }).then(function () { done++; statusEl.textContent = say("بيرفع", "جارٍ رفع") + " " + done + "/" + fileList.length + "…"; });
          });
        });
        chain.then(function () {
          statusEl.textContent = ""; addBtn.disabled = false; input.value = "";
          T.show(say("اتضافت المستندات", "أُضيفت المستندات"));
          window.SSMPDDb.listNutritionVisitFiles(existingVisit.id).then(function (files) { renderPhysioImagesList(document.getElementById("nv-files-list"), files || []); });
        }).catch(function (e) {
          statusEl.textContent = ""; addBtn.disabled = false;
          T.show("خطأ في رفع المستندات: " + sayErr(e), "error");
        });
      };
    }

    onSave(backdrop, "#nv-save", function () {
      var patch = {
        visit_date: document.getElementById("nv-date").value || new Date().toISOString().slice(0, 10),
        visit_time: document.getElementById("nv-time").value || "",
        doctor_name: document.getElementById("nv-doctor").value.trim(),
        weight: document.getElementById("nv-weight").value.trim(),
        body_fat_percentage: document.getElementById("nv-fat").value.trim(),
        medications: document.getElementById("nv-meds").value.trim(),
        notes: document.getElementById("nv-notes").value.trim(),
        meals: readMealRows(mealsContainer),
        template_id: mealTemplateId,
        template_name_snapshot: mealTemplateName
      };
      identify(patch, existingVisit, backdrop);
      var isNewWithTemplate = !isEdit && mealTemplateId;
      return window.SSMPDDb.saveNutritionVisit(patient.id, patch, me && me.id).then(function (saved) {
        var after = function () {
          if (onSaved) onSaved();
          if (!isEdit) {
            T.show(say("اتحفظت الزيارة — تقدر تضيف مستندات دلوقتي", "حُفظت الزيارة، ويمكنك الآن إضافة المستندات"));
            backdrop.remove();
            openNutritionVisitFormModal(patient, saved, onSaved);
          } else {
            T.show(say("اتحدثت الزيارة", "حُدِّثت الزيارة"));
            backdrop.remove();
          }
        };
        if (isNewWithTemplate) {
          window.SSMPDDb.listNutritionTemplates().then(function (templates) {
            var t = templates.filter(function (x) { return x.id === mealTemplateId; })[0];
            if (t) return window.SSMPDDb.bumpNutritionTemplateUsage(t.id, t.usage_count);
          }).catch(function () {}).then(after);
        } else { after(); }
      }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  function printNutritionVisit(patient, visit) {
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    var meals = visit.meals || [];
    var field = function (label, value) { return '<p style="margin:0 0 8px;font-size:13px;"><b>' + label + ': </b>' + escapeHtml(value || "—") + '</p>'; };
    var mealsRows = meals.length ? meals.map(function (m) {
      return '<tr><td style="border:1px solid #999;padding:4px 6px;">' + escapeHtml(m.name || "") + '</td>' +
        '<td style="border:1px solid #999;padding:4px 6px;">' + escapeHtml((m.ingredients || []).join('، ')) + '</td>' +
        '<td style="border:1px solid #999;padding:4px 6px;text-align:center;">' + (m.calories != null ? m.calories : "—") + '</td></tr>';
    }).join("") : '<tr><td colspan="3" style="border:1px solid #999;padding:8px;text-align:center;color:#888;">لا توجد وجبات مسجّلة</td></tr>';
    var body =
      '<h1 style="font-size:24px;color:#0F369D;text-align:right;margin:0 0 4px;">تقرير تغذية</h1>' +
      '<div style="display:flex;justify-content:space-between;font-size:13px;margin-bottom:14px;color:#555;"><span>' + escapeHtml(patient.full_name) + '</span><span>' + fmtDate(visit.visit_date) + '</span></div>' +
      field("التوقيت", visit.visit_time) + field("الطبيب المعالج", visit.doctor_name) +
      field("الوزن", visit.weight) + field("نسبة الدهون", visit.body_fat_percentage) +
      field("الأدوية", visit.medications) + field("ملاحظات", visit.notes) +
      (visit.template_name_snapshot ? field("مبني على قالب", visit.template_name_snapshot) : "") +
      '<div style="text-align:center;text-decoration:underline;font-size:13px;margin:14px 0 8px;">جدول الوجبات (Daily Meals)</div>' +
      '<table style="width:100%;border-collapse:collapse;font-size:11px;" dir="rtl">' +
      '<tr><th style="border:1px solid #999;padding:4px 6px;background:#f2f2f2;">الوجبة</th><th style="border:1px solid #999;padding:4px 6px;background:#f2f2f2;">المكونات</th><th style="border:1px solid #999;padding:4px 6px;background:#f2f2f2;">السعرات</th></tr>' +
      mealsRows + '</table>';
    win.document.open();
    win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>تقرير تغذية — ' + escapeHtml(patient.full_name) + '</title>' +
      '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:0;}body{margin:0;}*{-webkit-print-color-adjust:exact;print-color-adjust:exact;}</style></head>' +
      '<body>' + letterheadPageHtml("rtl", body, patient) + '</body></html>');
    win.document.close();
    waitForImagesThenPrint(win, 3000);
  }

  // ---------- طباعة بروفايل المريض كامل: صفحة بيانات شخصية/طبية + كل المرفقات كصفحات داخلية ----------
  // the drug allergy as the patient file shows it (patient_allergy_state): not asked is not «none», and a failed read says so
  function allergyForPrint(patientId) {
    return Promise.resolve().then(function () { return window.SSMPDDb.patientAllergy(patientId); }).then(function (a) {
      if (!a || !a.state || !(a.text || a.text_file)) throw 0;
      return { alert: ["known", "review", "marked"].indexOf(a.state) >= 0, text: a.text || a.text_file };
    }).catch(function () { return { alert: true, text: "تعذّر تحميل حالة الحساسية. اسأل المريض." }; });
  }
  // a file that did not load whole is never printed: «غير مسجَّل» on paper would be read as «nothing»
  function filePrintable(patient) {
    var f = patient._failed || {};
    if (!f.profile && !f.visits) return true;
    T.show(say("جزء من الملف ما اتحمّلش، فالطباعة هتطلع ناقصة. دوس «حاول تاني» في الملف الأول", "لم يُحمَّل جزء من الملف، فستكون الطباعة ناقصة. اضغط «حاول مرة أخرى» في الملف أولًا"), "error");
    return false;
  }
  function buildProfileCoverHtml(patient, profile, visits, allergy) {
    visits = visits || [];
    var activeChronic = (profile && Array.isArray(profile.chronic_conditions)) ?
      profile.chronic_conditions.filter(function (c) { return c.has && !(window.SSMPDSmoking && window.SSMPDSmoking.isName(c.name)); }) : [];
    var smokingText = profile && window.SSMPDSmoking ? window.SSMPDSmoking.line(window.SSMPDSmoking.entry(profile.chronic_conditions), true) : '';
    var activeSurgeries = (profile && Array.isArray(profile.surgeries)) ?
      profile.surgeries.filter(function (s) { return s.has; }) : [];
    var activeFamily = (profile && Array.isArray(profile.family_history)) ?
      profile.family_history.filter(function (f) { return f.has; }) : [];

    var html = '<div style="page-break-after:always;padding:28px;direction:rtl;font-size:13px;line-height:1.9;">';
    html += '<div style="text-align:center;margin-bottom:10px;"><img src="' + PRINT_LOGO_URL + '" alt="مركز عيادات سونو التخصصية" style="height:64px;"></div>';
    html += '<h1 style="font-size:19px;margin-bottom:2px;text-align:center;">مركز عيادات سونو التخصصية</h1>';
    html += '<h2 style="font-size:15px;color:#444;margin-top:0;text-align:center;">ملف المريض — ' + escapeHtml(patient.full_name) +
      ' (' + escapeHtml(patient.patient_code || "") + ')</h2>';

    html += '<p data-print-allergy style="border:' + (allergy.alert ? '2px solid #D0402A' : '1px solid #ccc') + ';padding:8px 12px;font-size:14px;"><b>حساسية الأدوية: </b>' + escapeHtml(allergy.text) + '</p>';

    html += '<h3 style="font-size:14px;border-bottom:1px solid #ccc;padding-bottom:4px;">البيانات الشخصية</h3>';
    html += '<p>الهاتف: ' + escapeHtml(patient.phone || "—") + phoneOwnerTag(patient) + '<br>' +
      'السن: ' + escapeHtml(patient.age != null ? String(patient.age) : "—") + '<br>' +
      'النوع: ' + (patient.gender === "male" ? "ذكر" : patient.gender === "female" ? "أنثى" : "—") + '<br>' +
      'الرقم الطبي: ' + escapeHtml(patient.medical_record_no || "—") + '<br>' +
      'تاريخ آخر زيارة: ' + fmtDate(patient.last_visit_date) + '</p>';

    html += '<h3 style="font-size:14px;border-bottom:1px solid #ccc;padding-bottom:4px;">البيانات الطبية</h3>';
    if (!profile) {
      html += '<p>غير مسجَّلة.</p>';
    } else {
      html += '<p>الطبيب المعالج: ' + escapeHtml(profile.treating_doctor || "—") + '<br>' +
        'التخصص: ' + escapeHtml(profile.specialty || "—") + '<br>' +
        'ضغط الدم: ' + escapeHtml(profile.blood_pressure || "—") + ' · سكر الدم: ' + escapeHtml(profile.blood_sugar || "—") + '<br>' +
        'الوزن: ' + escapeHtml(profile.weight || "—") + ' · النبض: ' + escapeHtml(profile.pulse || "—") + ' · الأكسجين: ' + escapeHtml(profile.oxygen_percent || "—") + '</p>';
      if (smokingText) html += '<p><b>التدخين: </b>' + escapeHtml(smokingText) + '</p>';
      html += '<p><b>الأمراض المزمنة: </b>' + (activeChronic.length ? activeChronic.map(function (c) {
        var lbl = (CHRONIC_CONDITIONS.filter(function (x) { return x.key === c.name; })[0] || {}).label || c.name;
        return escapeHtml(lbl) + (c.medication ? ' (' + escapeHtml(c.medication) + ')' : '');
      }).join('، ') : 'غير مسجَّل') + '</p>';
      html += '<p><b>العمليات الجراحية: </b>' + (activeSurgeries.length ? activeSurgeries.map(function (s) {
        return escapeHtml(s.name || "") + (s.notes ? ' (' + escapeHtml(s.notes) + ')' : '');
      }).join('، ') : 'غير مسجَّل') + '</p>';
      html += '<p><b>تاريخ مرضي بالعائلة: </b>' + (activeFamily.length ? activeFamily.map(function (f) { return escapeHtml(f.disease || ""); }).join('، ') : 'غير مسجَّل') + '</p>';
    }

    html += '<h3 style="font-size:14px;border-bottom:1px solid #ccc;padding-bottom:4px;">سجل الزيارات (' + visits.length + ')</h3>';
    if (!visits.length) {
      html += '<p>' + say('مفيش زيارات مسجّلة.', 'لا توجد زيارات مسجَّلة.') + '</p>';
    } else {
      html += '<table style="width:100%;border-collapse:collapse;font-size:12px;"><thead><tr>' +
        "<th style=\"border:1px solid #ccc;padding:5px;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</th><th style=\"border:1px solid #ccc;padding:5px;\">الشكوى</th>" +
        "<th style=\"border:1px solid #ccc;padding:5px;\">خطة العلاج</th><th style=\"border:1px solid #ccc;padding:5px;\"> <!--ssmpd-i18n:%D9%85%D8%AA%D8%A7%D8%A8%D8%B9%D8%A9-->متابعة</th></tr></thead><tbody>";
      visits.forEach(function (v) {
        var plan = [v.medications ? 'أدوية: ' + v.medications : '', v.xrays ? 'أشعة: ' + v.xrays : '', v.labs ? 'تحاليل: ' + v.labs : '', v.other_recommendations || '']
          .filter(Boolean).join(' · ');
        html += '<tr><td style="border:1px solid #ccc;padding:5px;">' + fmtDate(v.visit_date) + '</td>' +
          '<td style="border:1px solid #ccc;padding:5px;">' + escapeHtml(v.complaint || '—') + '</td>' +
          '<td style="border:1px solid #ccc;padding:5px;">' + escapeHtml(plan || '—') + '</td>' +
          '<td style="border:1px solid #ccc;padding:5px;">' + (v.follow_up_date ? fmtDate(v.follow_up_date) : '—') + '</td></tr>';
      });
      html += '</tbody></table>';
    }
    html += '</div>';
    return html;
  }

  function printPatientProfile(patient, profile, visits, files) {
    if (!filePrintable(patient)) return;
    files = files || [];
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    win.document.write('<p style="font-family:sans-serif;padding:20px;">' + say('بيجهّز الملف للطباعة…', 'جارٍ تجهيز الملف للطباعة…') + '</p>');

    Promise.all([allergyForPrint(patient.id)].concat(files.map(function (f) {
      return window.SSMPDDb.downloadPatientFile(f.id).then(function (res) {
        return { name: f.file_name, url: URL.createObjectURL(res.blob), type: res.blob.type || "", category: f.category, issuedAt: f.issued_at, uploadedAt: f.uploaded_at };
      });
    }))).then(function (items) {
      var coverHtml = buildProfileCoverHtml(patient, profile, visits, items.shift());
      var filesBody = items.map(function (it) {
        var header = filePrintHeaderHtml(it);
        if (it.type === "application/pdf") {
          return '<div style="page-break-after:always;">' + header + '<embed src="' + it.url + '" type="application/pdf" style="width:100%;height:90vh;"></div>';
        }
        if (it.type.indexOf("image/") === 0) {
          return '<div style="page-break-after:always;text-align:center;padding:10px;">' + header + '<img src="' + it.url + '" style="max-width:100%;"></div>';
        }
        return '<div style="page-break-after:always;padding:20px;">' + header + '<p>تعذّرت معاينة الملف "' + escapeHtml(it.name) + '" — نوعه غير مدعوم للطباعة المباشرة.</p></div>';
      }).join("");
      win.document.open();
      win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>ملف المريض — ' + escapeHtml(patient.full_name) + '</title><style>' + PRINT_FONT_FACE_CSS + '</style></head><body style="margin:0;">' + coverHtml + filesBody + printFooterHtml(patient) + '</body></html>');
      win.document.close();
      waitForImagesThenPrint(win, 3000);
    }).catch(function (e) {
      T.show("خطأ: " + sayErr(e), "error");
      win.close();
    });
  }

  // ---------- طباعة البيانات الشخصية/الطبية فقط كتقرير نصي (بدون أي مرفقات/صور) ----------
  function printPatientProfileTextOnly(patient, profile, visits) {
    if (!filePrintable(patient)) return;
    var win = window.open("", "_blank");
    if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
    allergyForPrint(patient.id).then(function (allergy) {
      var coverHtml = buildProfileCoverHtml(patient, profile, visits, allergy);
      win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>بيانات المريض — ' + escapeHtml(patient.full_name) + '</title><style>' + PRINT_FONT_FACE_CSS + '</style></head><body style="margin:0;">' + coverHtml + printFooterHtml(patient) + '</body></html>');
      win.document.close();
      setTimeout(function () { win.focus(); win.print(); }, 400);
    });
  }

  // ---------- عرض تفاصيل زيارة (قراءة فقط) ----------
  // سجل التزام المريض بالجرعات (زي سجل متابعة الوجبات، بس للأدوية) — يظهر داخل تفاصيل الزيارة
  function medicationPlanDoseCount(m) {
    var hours = Number(m.frequency_hours), days = Number(m.duration_days);
    if (!hours || hours <= 0 || !days || days <= 0) return 0;
    return Math.floor((days * 24) / hours);
  }
  function watchMedicationStatus(el, visit) {
    el.innerHTML = '<h5 style="margin:16px 0 6px;">سجل الالتزام بالأدوية</h5>' +
      '<div class="medication-period" data-med-period style="display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin-bottom:10px;"></div>' +
      '<p style="font-size:11px;color:var(--c-muted);margin:0 0 8px;">آخر ١٠٠ جرعة سجّلها المريض من البوابة، الأحدث أولًا.</p><div data-med-log>جاري التحميل…</div>';
    var target = el.querySelector('[data-med-log]'), period = el.querySelector('[data-med-period]');
    var tile = function (label, value) { return '<div style="background:var(--c-bg-soft,#F6F8FB);border:1px solid var(--c-border,#E4E8F0);border-radius:10px;padding:8px 6px;text-align:center;"><b style="display:block;font-size:16px;">' + value + '</b><span style="display:block;margin-top:2px;color:var(--c-muted);font-size:11px;">' + label + '</span></div>'; };
    Promise.all([
      window.SSMPDDb.listVisitMedications(visit.id),
      window.SSMPDDb.listVisitMedicationDoseCompletions(visit.id),
      // taken ÷ doses whose time has come, counted on the server (owner 2026-12-22); null while the server has no rx_adherence yet
      window.SSMPDDb.rxAdherence ? window.SSMPDDb.rxAdherence(visit.patient_id, null, visit.id).catch(function () { return null; }) : null
    ]).then(function (res) {
      if (!el.isConnected) return;
      var meds = res[0] || [], rows = res[1] || [];
      var due = res[2] && res[2].drugs, takenRows = rows.filter(function (r) { return r.status === 'taken'; });
      if (due) {
        period.innerHTML = tile('نسبة الالتزام', due.due ? Math.round(due.taken / due.due * 100) + '%' : '—') + tile('أُخذت', due.taken) + tile('لم تُسجَّل', due.unrecorded);
        el.querySelector('p').insertAdjacentHTML('beforebegin', '<p data-med-due style="font-size:12px;color:var(--c-muted);margin:0 0 6px;">من ' + due.due + ' جرعة حان وقتها، وإجمالي جرعات العلاج ' + res[2].total + '. «لم تُسجَّل» لا تثبت أنها لم تؤخذ.</p>');
      } else {
        var total = meds.reduce(function (sum, m) { return sum + medicationPlanDoseCount(m); }, 0);
        period.innerHTML = tile('نسبة الالتزام', '—') + tile('تم أخذها', takenRows.length) + tile('إجمالي جرعات العلاج', total);
      }
      if (!rows.length) { target.innerHTML = '<p style="font-size:12px;color:var(--c-muted);">' + say('لسه مفيش أي جرعة مسجّلة من المريض.', 'لم يسجّل المريض أي جرعة بعد.') + '</p>'; return; }
      target.innerHTML = "<table class=\"simple\"><thead><tr><th>الدواء</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%88%D9%82%D8%AA-->الوقت</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th></tr></thead><tbody>" +
        rows.map(function (r) {
          var med = (r.patient_visit_medications && r.patient_visit_medications.medicine_name) || '—';
          var taken = r.status === 'taken';
          return '<tr><td>' + escapeHtml(med) + '</td><td>' + fmtDate(r.scheduled_date) + '</td><td>' + escapeHtml((r.scheduled_time || '').slice(0, 5)) + '</td>' +
            '<td style="color:' + (taken ? 'var(--c-positive)' : 'var(--c-negative,#D0402A)') + ';font-weight:700;">' + (taken ? 'تم أخذها' : 'لم تؤخذ') + '</td></tr>';
        }).join('') + '</tbody></table>';
    }).catch(function () { if (el.isConnected) target.textContent = 'تعذر تحميل سجل الأدوية.'; });
  }

  function openViewVisitModal(v) {
    var plan = [v.medications ? 'الأدوية: ' + v.medications : '', v.xrays ? 'الأشعة: ' + v.xrays : '', v.labs ? 'التحاليل: ' + v.labs : '', v.other_recommendations ? 'توصيات أخرى: ' + v.other_recommendations : '']
      .filter(Boolean).join('<br>');
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>تفاصيل الزيارة</h3><button class="modal-close">×</button></div>' +
      '<div style="font-size:13px;line-height:1.9;">' +
      "<p><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%3A-->التاريخ: </b>" + fmtDate(v.visit_date) + '</p>' +
      '<p><b>رقم الزيارة: </b>' + escapeHtml(v.visit_number || '—') + '</p>' +
      '<p><b>الشكوى: </b>' + escapeHtml(v.complaint || '—') + '</p>' +
      '<p><b>ضغط الدم: </b>' + escapeHtml(v.blood_pressure || '—') + ' &nbsp; <b>سكر الدم: </b>' + escapeHtml(v.blood_sugar || '—') + ' &nbsp; <b>النبض: </b>' + escapeHtml(v.pulse || '—') + '</p>' +
      '<p><b>خطة العلاج: </b><br>' + (plan || '—') + '</p>' +
      '<p><b>تاريخ المتابعة: </b>' + (v.follow_up_date ? fmtDate(v.follow_up_date) : '—') + '</p>' +
      (v.referred_to_other_doctor ? '<p style="color:var(--c-accent2, #F15A22);"><b>تم التحويل لطبيب آخر: </b>' + escapeHtml(v.referred_doctor_name || '—') + '</p>' : '') +
      '</div><div data-med-status></div></div>';
    document.body.appendChild(backdrop);
    backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
    backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };
    watchMedicationStatus(backdrop.querySelector('[data-med-status]'), v);
  }

  // ============ ٣) شاشة المراجعة ============
  function renderReviewScreen(view, container) {
    view.innerHTML = "<div class=\"loading\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</div>";
    window.SSMPDDb.listFilesForReview({ review_status: state.reviewFilter, page: state.reviewPage, page_size: 20 })
      .then(function (res) {
        var files = res.files || [];
        var total = res.total || 0;
        var totalPages = Math.max(1, Math.ceil(total / 20));

        var html = '<div class="section">';
        html += '<div style="display:flex;gap:8px;align-items:center;margin-bottom:14px;">' +
          '<select id="rv-filter">' +
          Object.keys(REVIEW_LABELS).map(function (k) { return '<option value="' + k + '" ' + (state.reviewFilter === k ? "selected" : "") + '>' + REVIEW_LABELS[k] + '</option>'; }).join("") +
          '</select></div>';

        if (!files.length) {
          html += '<p style="color:var(--c-muted);font-size:13px;">مفيش ملفات في الحالة دي.</p>';
        } else {
          html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6-->المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%84%D9%81-->الملف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%81%D8%A6%D8%A9-->الفئة</th><th>رافع الملف</th><th>تاريخ الرفع</th><th></th></tr></thead><tbody>";
          files.forEach(function (f) {
            html += '<tr><td>' + patientNameLink(f.patient_id, f.patients && f.patients.full_name) + '</td>' +
              '<td>' + escapeHtml(f.file_name) + (f.other_description ? ' — ' + escapeHtml(f.other_description) : '') + '</td>' +
              '<td>' + categoryLabel(f.category) + '</td>' +
              '<td style="font-size:13px;font-weight:600;">' + escapeHtml(f.uploaded_by_name || "غير مسجل") + '</td>' +
              '<td style="font-size:11px;color:var(--c-muted);">' + fmtDate(f.uploaded_at) + '</td>' +
              '<td>' + (state.reviewFilter === "pending" ?
                '<button class="btn ghost sm" data-view="' + f.id + "\"> <!--ssmpd-i18n:%D8%B9%D8%B1%D8%B6-->عرض</button> <button class=\"btn sm\" data-approve=\"" + f.id + "\"> <!--ssmpd-i18n:%D8%A7%D8%B9%D8%AA%D9%85%D8%A7%D8%AF-->اعتماد</button> <button class=\"btn danger sm\" data-reject=\"" + f.id + "\"> <!--ssmpd-i18n:%D8%B1%D9%81%D8%B6-->رفض</button>" :
                '<span class="status-pill ' + (REVIEW_PILL[f.review_status] || "draft") + '">' + (REVIEW_LABELS[f.review_status] || f.review_status) + '</span>') +
              '</td></tr>';
          });
          html += '</tbody></table>';
          html += '<div style="display:flex;gap:8px;align-items:center;justify-content:center;margin-top:14px;">' +
            '<button class="btn ghost sm" id="rv-prev" ' + (state.reviewPage <= 1 ? "disabled" : "") + "> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B3%D8%A7%D8%A8%D9%82-->السابق</button>" +
            '<span style="font-size:12px;color:var(--c-muted);">صفحة ' + state.reviewPage + ' من ' + totalPages + ' (' + total + ')</span>' +
            '<button class="btn ghost sm" id="rv-next" ' + (state.reviewPage >= totalPages ? "disabled" : "") + "> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D9%84%D9%8A-->التالي</button></div>";
        }
        html += '</div>';
        view.innerHTML = html;
        bindPatientLinks(view, container);

        document.getElementById("rv-filter").onchange = function () {
          state.reviewFilter = this.value; state.reviewPage = 1; renderReviewScreen(view, container);
        };
        var prevBtn = document.getElementById("rv-prev");
        var nextBtn = document.getElementById("rv-next");
        if (prevBtn) prevBtn.onclick = function () { if (state.reviewPage > 1) { state.reviewPage--; renderReviewScreen(view, container); } };
        if (nextBtn) nextBtn.onclick = function () { state.reviewPage++; renderReviewScreen(view, container); };

        view.querySelectorAll("[data-view]").forEach(function (btn) {
          btn.onclick = function () {
            var fileId = btn.getAttribute("data-view");
            // فتح تاب جديد فوراً (قبل الـ fetch) عشان متتحجبش من مانع النوافذ المنبثقة
            // في المتصفح — بعدين نحط رابط الملف فيها لما يوصل
            var win = window.open("", "_blank");
            btn.disabled = true;
            window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
              var url = URL.createObjectURL(res.blob);
              if (win) win.location.href = url;
              else { var a = document.createElement("a"); a.href = url; a.target = "_blank"; a.click(); }
              btn.disabled = false;
              setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
            }).catch(function (e) {
              if (win) win.close();
              T.show("خطأ: " + sayErr(e), "error");
              btn.disabled = false;
            });
          };
        });

        view.querySelectorAll("[data-approve]").forEach(function (btn) {
          btn.onclick = function () { doReview(btn.getAttribute("data-approve"), "approve"); };
        });
        view.querySelectorAll("[data-reject]").forEach(function (btn) {
          btn.onclick = function () {
            var fileId = btn.getAttribute("data-reject");
            var row = btn.closest("tr");
            if (row.querySelector(".rv-reject-inline")) return;
            var wrap = document.createElement("tr");
            wrap.className = "rv-reject-inline";
            var td = document.createElement("td");
            td.colSpan = 6;
            td.style.padding = "8px 4px";
            td.innerHTML = '<div style="display:flex;gap:8px;align-items:center;">' +
              '<input class="rv-reject-notes" placeholder="سبب الرفض (اختياري)" style="flex:1;padding:7px 10px;border-radius:8px;border:1px solid var(--c-border);">' +
              '<button class="btn danger sm rv-reject-confirm">تأكيد الرفض</button>' +
              "<button class=\"btn ghost sm rv-reject-cancel\"> <!--ssmpd-i18n:%D8%A5%D9%84%D8%BA%D8%A7%D8%A1-->إلغاء</button></div>";
            wrap.appendChild(td);
            row.parentNode.insertBefore(wrap, row.nextSibling);
            var notesInput = td.querySelector(".rv-reject-notes");
            notesInput.focus();
            td.querySelector(".rv-reject-cancel").onclick = function () { wrap.remove(); };
            td.querySelector(".rv-reject-confirm").onclick = function () {
              doReview(fileId, "reject", notesInput.value.trim());
            };
          };
        });

        function doReview(fileId, decision, notes) {
          window.SSMPDDb.reviewPatientFile({ file_id: fileId, decision: decision, notes: notes || undefined })
            .then(function () {
              T.show(decision === "approve" ? "تم اعتماد الملف" : "تم رفض الملف");
              renderReviewScreen(view, container);
            }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
        }
      }).catch(function (e) {
        view.innerHTML = '<div class="err-msg">خطأ: ' + sayErr(e) + '</div>';
      });
  }

  // ============ شاشة "طبيب سونو" — طابور الحالات المحالة له بس ============
  // «حالاتي» (owner 2026-12-27): the files of the patients this doctor treats, read only — patients/patient-my-files.js, loaded with this screen
  function myPatientFiles(container) {
    var host = container.querySelector('[data-my-files]');
    if (!host || !window.SSMPDLazy || typeof window.SSMPDDb.myPatientFiles !== 'function') return;
    window.SSMPDLazy.script(['assets/js/patients/patient-my-files.js?v=h-8f874ce105c2']).then(function () { if (host.isConnected) window.SSMPDMyPatientFiles.mount(host, function (id) { openPatientModal(container, container, id); }); }).catch(function () {});
  }
  function renderDoctorQueue(container) {
    container.innerHTML = "<div class=\"loading\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</div>";
    window.SSMPDDb.listMyDoctorAssignments(me.id).then(function (rows) {
      var html = '<h2 style="margin-bottom:16px;">' + say('الحالات المحالة لك', 'الحالات المحالة إليك') + '</h2>';
      html += '<div class="section">';
      if (!rows.length) {
        html += '<div class="empty-state">' + say('مفيش حالات محالة لك دلوقتي', 'لا توجد حالات محالة إليك الآن') + '</div>';
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D9%83%D9%88%D8%AF%20%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6-->كود المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th>وقت الإحالة</th><th></th></tr></thead><tbody>";
        rows.forEach(function (r) {
          var p = r.patients;
          if (!p) return;
          html += '<tr><td>' + escapeHtml(p.patient_code || "—") + '</td><td>' + escapeHtml(p.full_name) + '</td>' +
            '<td>' + escapeHtml(p.phone || "—") + '</td><td>' + fmtDate(r.assigned_at) + '</td>' +
            '<td style="display:flex;gap:6px;">' +
            '<button class="btn ghost sm" data-open="' + p.id + '">فتح الملفات</button>' +
            '<button class="btn sm" data-done="' + r.id + '">تم الكشف</button></td></tr>';
        });
        html += '</tbody></table>';
      }
      html += '</div><div data-my-files></div>';
      container.innerHTML = html;
      myPatientFiles(container);

      container.querySelectorAll("[data-open]").forEach(function (btn) {
        btn.onclick = function () { openPatientModal(container, container, btn.getAttribute("data-open")); };
      });
      container.querySelectorAll("[data-done]").forEach(function (btn) {
        btn.onclick = function () {
          btn.disabled = true;
          window.SSMPDDb.completeDoctorAssignment(btn.getAttribute("data-done")).then(function () {
            T.show("تم تسجيل الكشف");
            renderDoctorQueue(container);
          }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); btn.disabled = false; });
        };
      });
    }).catch(function (e) {
      container.innerHTML = '<div class="err-msg">خطأ: ' + sayErr(e) + '</div>';
    });
  }

  // ============ ٤) شاشة تصفح وفلترة ============
  // ---------- فلتر قائمة المرضى بفترة تاريخ (نفس الفلاتر بتاعة listPatientsArchive) ----------
  function browseDateFilterParams() {
    var p = {};
    if (state.browseDateFrom || state.browseDateTo) p.date_field = state.browseDateField;
    if (state.browseDateFrom) p.date_from = state.browseDateFrom;
    if (state.browseDateTo) p.date_to = state.browseDateTo;
    return p;
  }

  // ---------- تصدير قائمة المرضى المفلترة (Excel / PDF) — بيجيب كل النتائج المطابقة مش صفحة واحدة بس ----------
  function fetchAllFilteredPatients() {
    var params = Object.assign({ search: state.browseSearch || undefined, page: 1, page_size: 2000 }, browseDateFilterParams());
    return window.SSMPDDb.listPatientsArchive(params).then(function (res) { return res.patients || []; });
  }

  function exportBrowseExcel() {
    T.show("بيجهّز ملف Excel…");
    fetchAllFilteredPatients().then(function (patients) {
      if (!patients.length) { T.show("مفيش نتائج للتصدير", "error"); return; }
      /* item 17: Excel library on demand */
      return (window.SSMPDXlsx ? window.SSMPDXlsx.ready() : Promise.resolve()).then(function () { return patients; });
    }).then(function (patients) {
      if (!patients) return;
      var rows = patients.map(function (p) {
        return {
          "كود المريض": p.patient_code || "", "الاسم": p.full_name || "", "الهاتف": p.phone || "",
          "السن": p.age != null ? p.age : "", "النوع": p.gender === "male" ? "ذكر" : p.gender === "female" ? "أنثى" : "",
          "الرقم الطبي": p.medical_record_no || "", "تاريخ الإضافة": p.created_at ? p.created_at.slice(0, 10) : "",
          "آخر زيارة": p.last_visit_date || "", "الحالة": p.status === "archived" ? "مؤرشف" : "نشط"
        };
      });
      var ws = XLSX.utils.json_to_sheet(rows);
      var wb = XLSX.utils.book_new();
      XLSX.utils.book_append_sheet(wb, ws, "المرضى");
      XLSX.writeFile(wb, "قائمة_المرضى.xlsx");
    }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
  }

  function exportBrowsePdf() {
    T.show("بيجهّز ملف PDF…");
    fetchAllFilteredPatients().then(function (patients) {
      if (!patients.length) { T.show("مفيش نتائج للتصدير", "error"); return; }
      var win = window.open("", "_blank");
      if (!win) { T.show(say("المتصفح منع فتح نافذة الطباعة — سمح بالنوافذ المنبثقة وحاول تاني", "منع المتصفح فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى"), "error"); return; }
      var rows = patients.map(function (p) {
        return '<tr><td style="border:1px solid #999;padding:5px 8px;">' + escapeHtml(p.patient_code || "—") + '</td>' +
          '<td style="border:1px solid #999;padding:5px 8px;">' + escapeHtml(p.full_name || "") + '</td>' +
          '<td style="border:1px solid #999;padding:5px 8px;">' + escapeHtml(p.phone || "—") + '</td>' +
          '<td style="border:1px solid #999;padding:5px 8px;text-align:center;">' + escapeHtml(p.age != null ? String(p.age) : "—") + '</td>' +
          '<td style="border:1px solid #999;padding:5px 8px;">' + fmtDate(p.created_at) + '</td>' +
          '<td style="border:1px solid #999;padding:5px 8px;">' + fmtDate(p.last_visit_date) + '</td></tr>';
      }).join("");
      var body = '<h2 style="font-size:18px;color:#0F369D;margin:0 0 4px;">قائمة المرضى</h2>' +
        '<p style="font-size:12px;color:#666;margin:0 0 14px;">إجمالي: ' + patients.length + ' مريض' + (state.browseDateFrom || state.browseDateTo ? (' — فلتر تاريخ: ' + (state.browseDateFrom || "…") + ' إلى ' + (state.browseDateTo || "…")) : '') + '</p>' +
        '<table style="width:100%;border-collapse:collapse;font-size:12px;" dir="rtl">' +
        "<tr><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D9%83%D9%88%D8%AF%20%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6-->كود المريض</th><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</th><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B3%D9%86-->السن</th><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\"> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A7%D9%84%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->تاريخ الإضافة</th><th style=\"border:1px solid #999;padding:5px 8px;background:#f2f2f2;\">آخر زيارة</th></tr>" +
        rows + '</table>';
      win.document.open();
      win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>قائمة المرضى</title>' +
        '<style>' + PRINT_FONT_FACE_CSS + '@page{size:A4;margin:14mm;}body{margin:0;}</style></head><body>' + body + '</body></html>');
      win.document.close();
      waitForImagesThenPrint(win, 500);
    }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
  }

  function renderBrowseScreen(view, container) {
    view.innerHTML = "<div class=\"loading\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</div>";
    var canAssignPreload = canAssignDoctor();
    Promise.all([
      window.SSMPDDb.listPatientsArchive(Object.assign({ search: state.browseSearch || undefined, page: state.browsePage, page_size: state.browsePageSize }, browseDateFilterParams())),
      canAssignPreload ? window.SSMPDDb.listPendingDoctorAssignments().catch(function () { return []; }) : Promise.resolve([]),
      canAssignPreload ? window.SSMPDDb.listAdminsBasic().catch(function () { return []; }) : Promise.resolve([])
    ])
      .then(function (results) {
        var res = results[0];
        var pendingAssignments = results[1] || [];
        var adminsBasic = results[2] || [];
        var adminsByIdLocal = {}; adminsBasic.forEach(function (a) { adminsByIdLocal[a.id] = a; });
        var pendingByPatient = {};
        pendingAssignments.forEach(function (a) { pendingByPatient[a.patient_id] = a; });
        var patients = res.patients || [];
        var total = res.total || 0;
        var totalPages = Math.max(1, Math.ceil(total / state.browsePageSize));

        var html = '<div class="section">';
        html += '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:10px;">' +
          '<input id="pt-search" placeholder="بحث بالاسم / الهاتف / كود المريض" value="' + escapeHtml(state.browseSearch) + '" style="flex:1;min-width:220px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
          "<button class=\"btn ghost sm\" id=\"pt-search-btn\"> <!--ssmpd-i18n:%D8%A8%D8%AD%D8%AB-->بحث</button>" + (canRxNames() ? '<button class="btn ghost sm" id="pt-rx-names">أسماء الأدوية</button>' : '') + '</div>';
        html += '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin-bottom:14px;padding:10px;background:var(--c-bg-alt,#f7f8fa);border-radius:10px;">' +
          '<span style="font-size:12px;color:var(--c-muted);">فلترة بالتاريخ:</span>' +
          '<select id="pt-date-field" style="padding:6px 8px;border-radius:8px;border:1px solid var(--c-border);">' +
          '<option value="created_at"' + (state.browseDateField === "created_at" ? " selected" : "") + '>تاريخ إضافة المريض</option>' +
          '<option value="last_visit_date"' + (state.browseDateField === "last_visit_date" ? " selected" : "") + '>تاريخ آخر زيارة</option>' +
          '</select>' +
          "<span style=\"font-size:11px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D9%85%D9%86-->من</span><input id=\"pt-date-from\" type=\"date\" value=\"" + escapeHtml(state.browseDateFrom) + '" style="padding:6px 8px;border-radius:8px;border:1px solid var(--c-border);">' +
          "<span style=\"font-size:11px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D8%A5%D9%84%D9%89-->إلى</span><input id=\"pt-date-to\" type=\"date\" value=\"" + escapeHtml(state.browseDateTo) + '" style="padding:6px 8px;border-radius:8px;border:1px solid var(--c-border);">' +
          "<button class=\"btn ghost sm\" id=\"pt-date-apply\"> <!--ssmpd-i18n:%D8%AA%D8%B7%D8%A8%D9%8A%D9%82-->تطبيق</button>" +
          (state.browseDateFrom || state.browseDateTo ? "<button class=\"btn ghost sm\" id=\"pt-date-clear\"> <!--ssmpd-i18n:%D9%85%D8%B3%D8%AD%20%D8%A7%D9%84%D9%81%D9%84%D8%AA%D8%B1-->مسح الفلتر</button>" : '') +
          '<span style="flex:1;"></span>' +
          '<select id="pt-export-select" style="padding:6px 8px;border-radius:8px;border:1px solid var(--c-border);"><option value="">⬇ تصدير النتائج...</option><option value="excel">ملف Excel</option><option value="pdf">ملف PDF</option></select>' +
          '</div>';

        if (!patients.length) {
          html += "<p style=\"color:var(--c-muted);font-size:13px;\"> <!--ssmpd-i18n:%D9%85%D9%81%D9%8A%D8%B4%20%D9%85%D8%B1%D8%B6%D9%89%20%D9%85%D8%B7%D8%A7%D8%A8%D9%82%D9%8A%D9%86.-->مفيش مرضى مطابقين.</p>";
        } else {
          var canAssign = canAssignDoctor();
          var canEditBrowse = canBasicEdit();
          var canDeleteBrowse = window.SSMPDRoles.hasRole(me, "super_admin");
          html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D9%83%D9%88%D8%AF%20%D8%A7%D9%84%D9%85%D8%B1%D9%8A%D8%B6-->كود المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</th><th>أضاف المريض</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%A7%D8%AA%D9%81-->الهاتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B3%D9%86-->السن</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D9%88%D8%B9-->النوع</th><th>الرقم الطبي</th><th>آخر زيارة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th></th></tr></thead><tbody>";
          patients.forEach(function (p) {
            html += '<tr><td>' + escapeHtml(p.patient_code || "—") + branchBadge(p) + '</td><td>' + patientNameLink(p.id, p.full_name) + '</td><td>' + escapeHtml(p.created_by_name || 'غير مسجل') + '</td>' +
              '<td>' + escapeHtml(p.phone || "—") + '</td>' +
              '<td>' + escapeHtml(p.age != null ? String(p.age) : "—") + '</td>' +
              '<td>' + (p.gender === "male" ? "ذكر" : p.gender === "female" ? "أنثى" : "—") + '</td>' +
              '<td>' + escapeHtml(p.medical_record_no || "—") + '</td>' +
              '<td>' + fmtDate(p.last_visit_date) + '</td>' +
              '<td>' + (p.status === "archived" ? '<span class="status-pill draft">مؤرشف</span>' : "<span class=\"status-pill approved\"> <!--ssmpd-i18n:%D9%86%D8%B4%D8%B7-->نشط</span>") + '</td>' +
              '<td style="display:flex;gap:6px;align-items:center;flex-wrap:wrap;">' +
              (canAssign ? (function () {
                var pend = pendingByPatient[p.id];
                if (pend) {
                  var docName = (adminsByIdLocal[pend.doctor_id] || {}).name || "—";
                  return '<span class="status-pill approved" style="font-size:11px;">تم التحويل للطبيب ' + escapeHtml(docName) + '</span>';
                }
                return '<button class="btn ghost sm" data-assign="' + p.id + '" data-assign-name="' + escapeHtml(p.full_name) + '">تحويل لطبيب سونو</button>';
              })() : '') +
              '<button class="btn ghost sm" data-open="' + p.id + "\"> <!--ssmpd-i18n:%D9%81%D8%AA%D8%AD-->فتح</button>" +
              (canEditBrowse ? '<button class="btn ghost sm" data-edit="' + p.id + '">تعديل البيانات</button>' : '') +
              (canDeleteBrowse ? '<button class="btn ghost sm" data-delete-patient="' + p.id + '" data-delete-name="' + escapeHtml(p.full_name) + "\" style=\"color:var(--c-danger,#c33);\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') +
              '</td></tr>';
          });
          html += '</tbody></table>';
          html += '<div style="display:flex;gap:8px;align-items:center;justify-content:center;flex-wrap:wrap;margin-top:14px;">' +
            '<button class="btn ghost sm" id="pt-prev" ' + (state.browsePage <= 1 ? "disabled" : "") + "> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B3%D8%A7%D8%A8%D9%82-->السابق</button>" +
            '<span style="font-size:12px;color:var(--c-muted);">صفحة ' + state.browsePage + ' من ' + totalPages + ' (' + total + ' مريض)</span>' +
            '<button class="btn ghost sm" id="pt-next" ' + (state.browsePage >= totalPages ? "disabled" : "") + "> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D9%84%D9%8A-->التالي</button>" +
            '<span style="font-size:12px;color:var(--c-muted);margin-right:8px;">عدد لكل صفحة:</span>' +
            '<select id="pt-page-size" class="input" style="width:auto;padding:4px 8px;">' +
            [10, 30, 50, 100].map(function (n) {
              return '<option value="' + n + '" ' + (state.browsePageSize === n ? "selected" : "") + '>' + n + '</option>';
            }).join("") +
            '</select></div>';
        }
        html += '</div>';
        view.innerHTML = html;

        if (document.getElementById("pt-rx-names")) document.getElementById("pt-rx-names").onclick = openRxNames;
        document.getElementById("pt-search-btn").onclick = function () {
          state.browseSearch = document.getElementById("pt-search").value.trim();
          state.browsePage = 1;
          renderBrowseScreen(view, container);
        };
        document.getElementById("pt-search").onkeydown = function (e) { if (e.key === "Enter") document.getElementById("pt-search-btn").click(); };
        document.getElementById("pt-date-apply").onclick = function () {
          state.browseDateField = document.getElementById("pt-date-field").value;
          state.browseDateFrom = document.getElementById("pt-date-from").value;
          state.browseDateTo = document.getElementById("pt-date-to").value;
          state.browsePage = 1;
          renderBrowseScreen(view, container);
        };
        var dateClearBtn = document.getElementById("pt-date-clear");
        if (dateClearBtn) dateClearBtn.onclick = function () {
          state.browseDateFrom = ""; state.browseDateTo = ""; state.browsePage = 1;
          renderBrowseScreen(view, container);
        };
        document.getElementById("pt-export-select").onchange = function (e) {
          var v = e.target.value;
          e.target.value = "";
          if (v === "excel") exportBrowseExcel();
          else if (v === "pdf") exportBrowsePdf();
        };
        var prevBtn = document.getElementById("pt-prev");
        var nextBtn = document.getElementById("pt-next");
        if (prevBtn) prevBtn.onclick = function () { if (state.browsePage > 1) { state.browsePage--; renderBrowseScreen(view, container); } };
        if (nextBtn) nextBtn.onclick = function () { state.browsePage++; renderBrowseScreen(view, container); };
        var pageSizeSelect = document.getElementById("pt-page-size");
        if (pageSizeSelect) pageSizeSelect.onchange = function (e) {
          state.browsePageSize = Number(e.target.value) || 10;
          state.browsePage = 1;
          renderBrowseScreen(view, container);
        };

        view.querySelectorAll("[data-open]").forEach(function (btn) {
          btn.onclick = function () { openPatientModal(view, container, btn.getAttribute("data-open")); };
        });
        view.querySelectorAll("[data-edit]").forEach(function (btn) {
          btn.onclick = function () {
            var p = patients.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit"); })[0];
            if (p) openEditPatientModal(p, function () { renderBrowseScreen(view, container); });
          };
        });
        view.querySelectorAll("[data-assign]").forEach(function (btn) {
          btn.onclick = function () { openAssignDoctorModal(btn.getAttribute("data-assign"), btn.getAttribute("data-assign-name")); };
        });
        view.querySelectorAll("[data-delete-patient]").forEach(function (btn) {
          btn.onclick = function () {
            var pid = btn.getAttribute("data-delete-patient");
            var pname = btn.getAttribute("data-delete-name");
            if (!btn.dataset.ppDeleteApproved && !window.confirm("متأكد إنك عايز تمسح ملف \"" + pname + "\" نهائياً؟ الإجراء ده مش هيترجع.")) return;
            btn.disabled = true;
            window.SSMPDDb.deletePatientRecord(pid, btn.dataset.ppDeleteReason).then(function () {
              T.show(say("اتمسح الملف بنجاح", "حُذف الملف"));
              renderBrowseScreen(view, container);
            }).catch(function (e) {
              var msg = e && e.message ? e.message : "";
              if (msg.indexOf("foreign key") !== -1 || msg.indexOf("violates") !== -1 || (e && e.code === "23503")) {
                T.show(say("متقدرش تمسح المريض ده — ليه بيانات مرتبطة (زي عملاء محتملين/leads) لازم تتشال الأول.", "لا يمكن حذف هذا المريض، لأن له بيانات مرتبطة (مثل العملاء المحتملين) يجب إزالتها أولًا."), "error");
              } else {
                T.show("خطأ: " + msg, "error");
              }
              btn.disabled = false;
            });
          };
        });
        if (window.SSMPDAccountsCards) window.SSMPDAccountsCards.decorate(view, 'patients-browse');
      }).catch(function (e) {
        view.innerHTML = '<div class="err-msg">خطأ: ' + sayErr(e) + '</div>';
      });
  }

  // ---------- إحالة مريض لـ"طبيب سونو" ----------
  function openAssignDoctorModal(patientId, patientName) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = "<div class=\"modal\"><div class=\"loading\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</div></div>";
    document.body.appendChild(backdrop);
    backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };

    window.SSMPDDb.listActiveSonoDoctors().then(function (doctors) {
      var html = '<div class="modal"><div class="modal-head"><h3>تحويل "' + escapeHtml(patientName) + '" لطبيب سونو</h3>' +
        '<button class="modal-close">×</button></div>';
      if (!doctors.length) {
        html += '<p style="color:var(--c-muted);font-size:13px;">مفيش حالياً أي حساب مفعّل عليه دور "طبيب سونو". فعّله من شاشة المستخدمين والصلاحيات الأول.</p>';
      } else {
        html += '<div class="field"><label>اختر الطبيب</label><select id="ad-doctor">' +
          doctors.map(function (d) { return '<option value="' + d.id + '">' + escapeHtml(d.name || d.email) + '</option>'; }).join("") +
          '</select></div><button class="btn" id="ad-confirm">تحويل</button>';
      }
      html += '</div>';
      backdrop.innerHTML = html;
      backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
      var confirmBtn = document.getElementById("ad-confirm");
      if (confirmBtn) confirmBtn.onclick = function () {
        var doctorId = document.getElementById("ad-doctor").value;
        confirmBtn.disabled = true;
        window.SSMPDDb.assignPatientToDoctor(patientId, doctorId, me.id).then(function () {
          T.show("اتحوّلت الحالة للطبيب");
          backdrop.remove();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); confirmBtn.disabled = false; });
      };
    }).catch(function (e) {
      backdrop.querySelector(".modal").innerHTML = '<div class="err-msg">خطأ: ' + sayErr(e) + '</div>';
    });
  }

  function speechDateTimeLocal(value) {
    if (!value) return "";
    var d = new Date(value);
    if (isNaN(d.getTime())) return String(value).slice(0, 16);
    var pad = function (n) { return String(n).padStart(2, "0"); };
    return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()) + "T" + pad(d.getHours()) + ":" + pad(d.getMinutes());
  }
  function speechLabel(map, value) { return map[value] || "—"; }

  function openSpeechProfileFormModal(patient, profile, onSaved, saveNew) {
    profile = profile || {};
    var issueOptions = [["speech_delay","تأخر كلام"],["language_delay","لغة"],["pronunciation","نطق"],["stuttering","تلعثم"],["communication","تواصل"],["other","أخرى"]];
    var yesNo = function (name, value) { return '<div style="display:flex;gap:14px;"><label><input type="radio" name="' + name + '" value="yes" ' + (value === true ? "checked" : "") + '> نعم</label><label><input type="radio" name="' + name + '" value="no" ' + (value === false ? "checked" : "") + '> لا</label></div>'; };
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>التقييم الأولي للتخاطب</h3><button class="modal-close">×</button></div>' +
      '<div class="section" style="padding:10px 12px;margin-bottom:12px;"><p style="font-size:13px;margin:0;line-height:1.8;"><b>' + escapeHtml(patient.full_name) + '</b><br>السن: ' + escapeHtml(patient.age != null ? String(patient.age) : "—") + ' · النوع: ' + (patient.gender === "male" ? "ذكر" : patient.gender === "female" ? "أنثى" : "—") + '</p></div>' +
      '<div class="field"><label>تاريخ أول جلسة</label><input id="sp-first-session" type="date" value="' + escapeHtml(profile.first_session_date || "") + '"></div>' +
      '<div class="field"><label>سبب الحضور والشكوى الأساسية</label><textarea id="sp-complaint" rows="3">' + escapeHtml(profile.presenting_complaint || "") + '</textarea></div>' +
      '<div class="field"><label>متى بدأت المشكلة؟</label><input id="sp-started" value="' + escapeHtml(profile.problem_started || "") + '" placeholder="مثال: منذ عمر سنتين"></div>' +
      '<div class="field"><label>نوع المشكلة</label><div id="sp-issues" style="display:flex;gap:8px;flex-wrap:wrap;">' + issueOptions.map(function (x) { return '<label style="border:1px solid var(--c-border);border-radius:9px;padding:7px 9px;font-size:13px;"><input type="checkbox" value="' + x[0] + '" ' + ((profile.issue_types || []).indexOf(x[0]) > -1 ? "checked" : "") + '> ' + x[1] + '</label>'; }).join("") + '</div></div>' +
      '<div class="field" id="sp-other-wrap" style="display:' + ((profile.issue_types || []).indexOf("other") > -1 ? "block" : "none") + ';"><label>تفاصيل أخرى</label><input id="sp-other" value="' + escapeHtml(profile.issue_other || "") + '" placeholder="اكتب وصف المشكلة"></div>' +
      '<div class="field"><label>هل يوجد تاريخ زواج أقارب؟</label>' + yesNo("sp-consanguinity", profile.consanguinity) + '</div>' +
      '<div class="field"><label>هل يوجد أمراض أو اضطرابات وراثية بالعائلة؟</label>' + yesNo("sp-genetic", profile.genetic_family_history) + '<input id="sp-genetic-details" placeholder="اذكرها" value="' + escapeHtml(profile.genetic_family_history_details || "") + '" style="margin-top:8px;display:' + (profile.genetic_family_history === true ? "" : "none") + ';"></div>' +
      '<div class="field"><label>هل حدثت مشاكل أثناء الحمل أو الولادة؟</label>' + yesNo("sp-birth", profile.pregnancy_birth_issues) + '<input id="sp-birth-details" placeholder="اذكرها" value="' + escapeHtml(profile.pregnancy_birth_issues_details || "") + '" style="margin-top:8px;display:' + (profile.pregnancy_birth_issues === true ? "" : "none") + ';"></div>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;"><div class="field" style="flex:1;min-width:160px;"><label>تطور الكلام واللغة: أول كلمة</label><input id="sp-first-word" value="' + escapeHtml(profile.first_word || "") + '" placeholder="مثال: سنة ونصف"></div><div class="field" style="flex:1;min-width:160px;"><label>أول جملة</label><input id="sp-first-sentence" value="' + escapeHtml(profile.first_sentence || "") + '" placeholder="مثال: 3 سنوات"></div></div>' +
      '<div class="field"><label>هل سبق له جلسات تخاطب؟</label>' + yesNo("sp-previous", profile.previous_speech_therapy) + "<textarea id=\"sp-previous-result\" rows=\"2\" placeholder=\"النتيجة\" data-i18n-placeholder=\"%D8%A7%D9%84%D9%86%D8%AA%D9%8A%D8%AC%D8%A9\" data-i18n-placeholder=\"%D8%A7%D9%84%D9%86%D8%AA%D9%8A%D8%AC%D8%A9\" style=\"margin-top:8px;display:" + (profile.previous_speech_therapy === true ? "" : "none") + ';">' + escapeHtml(profile.previous_speech_therapy_result || "") + '</textarea></div>' +
      '<div class="field"><label>مستوى الفهم والكلام حاليًا</label><textarea id="sp-current-level" rows="3">' + escapeHtml(profile.current_understanding_speech || "") + '</textarea></div>' +
      '<div class="field"><label>الهدف من الجلسات</label><textarea id="sp-goal" rows="3">' + escapeHtml(profile.therapy_goal || "") + '</textarea></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA%20%D8%A7%D9%84%D8%A3%D8%AE%D8%B5%D8%A7%D8%A6%D9%8A-->ملاحظات الأخصائي</label><textarea id=\"sp-notes\" rows=\"3\">" + escapeHtml(profile.specialist_notes || "") + '</textarea></div>' +
      '<div class="field"><label>عدد الجلسات المخطط لها</label><input id="sp-planned-sessions" type="number" min="1" max="999" value="' + escapeHtml(profile.planned_sessions || "") + '" placeholder="مثال: 12"></div>' +
      (window.SSMPDChildAssessments ? window.SSMPDChildAssessments.formHtml('speech', profile.assessment_details || {}, patient, false) : '') +
      '<button class="btn block" id="sp-save-profile">حفظ التقييم</button></div>';
    document.body.appendChild(backdrop);
    if (window.SSMPDChildAssessments) window.SSMPDChildAssessments.wireForm(backdrop);
    if (window.SSMPDPatientUI) window.SSMPDPatientUI.organizeSpeechForm(backdrop);
    guardForm(backdrop);
    var issues = backdrop.querySelector("#sp-issues");
    issues.onchange = function () { backdrop.querySelector("#sp-other-wrap").style.display = Array.from(issues.querySelectorAll("input:checked")).some(function (x) { return x.value === "other"; }) ? "block" : "none"; };
    function conditional(name, target) { backdrop.querySelectorAll('input[name="' + name + '"]').forEach(function (x) { x.onchange = function () { backdrop.querySelector(target).style.display = x.value === "yes" ? "" : "none"; }; }); }
    conditional("sp-genetic", "#sp-genetic-details");
    conditional("sp-birth", "#sp-birth-details");
    conditional("sp-previous", "#sp-previous-result");
    function bool(name) { var x = backdrop.querySelector('input[name="' + name + '"]:checked'); return x ? x.value === "yes" : null; }
    onSave(backdrop, "#sp-save-profile", function () {
      var selected = Array.from(issues.querySelectorAll("input:checked")).map(function (x) { return x.value; });
      var planned = Number(backdrop.querySelector("#sp-planned-sessions").value || 0);
      if (planned && (!Number.isInteger(planned) || planned < 1 || planned > 999)) { T.show("راجع عدد الجلسات", "error"); return; }
      var genetic = bool("sp-genetic"), birth = bool("sp-birth"), previous = bool("sp-previous");
      var patch = { first_session_date:backdrop.querySelector("#sp-first-session").value || null, presenting_complaint:backdrop.querySelector("#sp-complaint").value.trim() || null, problem_started:backdrop.querySelector("#sp-started").value.trim() || null, issue_types:selected, issue_other:selected.indexOf("other") > -1 ? backdrop.querySelector("#sp-other").value.trim() || null : null, consanguinity:bool("sp-consanguinity"), genetic_family_history:genetic, genetic_family_history_details:genetic ? backdrop.querySelector("#sp-genetic-details").value.trim() || null : null, pregnancy_birth_issues:birth, pregnancy_birth_issues_details:birth ? backdrop.querySelector("#sp-birth-details").value.trim() || null : null, first_word:backdrop.querySelector("#sp-first-word").value.trim() || null, first_sentence:backdrop.querySelector("#sp-first-sentence").value.trim() || null, previous_speech_therapy:previous, previous_speech_therapy_result:previous ? backdrop.querySelector("#sp-previous-result").value.trim() || null : null, current_understanding_speech:backdrop.querySelector("#sp-current-level").value.trim() || null, therapy_goal:backdrop.querySelector("#sp-goal").value.trim() || null, specialist_notes:backdrop.querySelector("#sp-notes").value.trim() || null, planned_sessions:planned || null };
      if (window.SSMPDChildAssessments) patch.assessment_details = window.SSMPDChildAssessments.collect(backdrop, profile.assessment_details || {});
      patch.created_by = profile.created_by || (me && me.id);
      var saveBtn = backdrop.querySelector('#sp-save-profile'); saveBtn.disabled = true;
      return (saveNew ? saveNew(patch) : window.SSMPDDb.savePatientSpeechProfile(patient.id, patch, me && me.id, profile.updated_at || null)).then(function () { T.show("تم حفظ التقييم الأولي للتخاطب"); backdrop.remove(); onSaved(); }).catch(function (e) { saveBtn.disabled = false; T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  function openSpeechSessionFormModal(patient, sessions, existing, onSaved, saveNew) {
    var row = existing || {};
    var isEdit = !!existing;
    var nextNumber = sessions.length ? Math.max.apply(null, sessions.map(function (x) { return Number(x.session_number) || 0; })) + 1 : 1;
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (isEdit ? "تعديل جلسة التخاطب" : "جلسة تخاطب جديدة") + '</h3><button class="modal-close">×</button></div>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;"><div class="field" style="flex:1;min-width:150px;"><label>الجلسة</label><input id="ss-number" type="number" min="1" max="999" value="' + escapeHtml(row.session_number || nextNumber) + "\"></div><div class=\"field\" style=\"flex:1;min-width:180px;\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D9%88%D8%B9-->النوع</label><select id=\"ss-type\"><option value=\"assessment\">تقييم</option><option value=\"follow_up\"> <!--ssmpd-i18n:%D9%85%D8%AA%D8%A7%D8%A8%D8%B9%D8%A9-->متابعة</option></select></div></div>" +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;"><div class="field" style="flex:2;min-width:200px;"><label>موعد الجلسة</label><input id="ss-at" type="datetime-local" value="' + speechDateTimeLocal(row.session_at || new Date().toISOString()) + '"></div><div class="field" style="flex:1;min-width:150px;"><label>مدة الجلسة</label><select id="ss-duration"><option value="">غير محددة</option><option value="30">30 دقيقة</option><option value="45">45 دقيقة</option><option value="60">60 دقيقة</option><option value="90">90 دقيقة</option><option value="120">120 دقيقة</option></select></div></div>' +
      "<div class=\"field\"><label>مستوى الاستجابة</label><select id=\"ss-response\"><option value=\"\"> <!--ssmpd-i18n:%D8%BA%D9%8A%D8%B1%20%D9%85%D8%B3%D8%AC%D9%84-->غير مسجل</option><option value=\"excellent\">ممتاز</option><option value=\"good\">جيد</option><option value=\"average\"> <!--ssmpd-i18n:%D9%85%D8%AA%D9%88%D8%B3%D8%B7-->متوسط</option><option value=\"weak\">ضعيف</option></select></div>" +
      '<div class="field"><label>أهداف الجلسة</label><textarea id="ss-goals" rows="3" placeholder="الأهداف المطلوب العمل عليها">' + escapeHtml(row.goals || "") + '</textarea></div>' +
      '<div class="field"><label>ما تم التدريب عليه</label><textarea id="ss-training" rows="3" placeholder="التمارين والمهارات التي تم التدريب عليها">' + escapeHtml(row.training_done || "") + '</textarea></div>' +
      '<div class="field"><label>الواجب المنزلي</label><textarea id="ss-homework" rows="3" placeholder="ما يطبقه الطفل في المنزل">' + escapeHtml(row.homework || "") + '</textarea></div>' +
      "<div class=\"field\"><label>حضور الجلسة</label><div id=\"ss-attendance\" style=\"display:flex;gap:8px;flex-wrap:wrap;\"><label><input type=\"radio\" name=\"speech-attendance\" value=\"attended\"> <!--ssmpd-i18n:%D8%AD%D8%B6%D8%B1--> حضر</label><label><input type=\"radio\" name=\"speech-attendance\" value=\"absent\"> غاب</label><label><input type=\"radio\" name=\"speech-attendance\" value=\"excused\"> اعتذر</label></div></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA%20%D8%A7%D9%84%D8%A3%D8%AE%D8%B5%D8%A7%D8%A6%D9%8A-->ملاحظات الأخصائي</label><textarea id=\"ss-notes\" rows=\"3\" placeholder=\"ملاحظات الجلسة\">" + escapeHtml(row.specialist_notes || "") + '</textarea></div>' +
      '<div class="field"><label>موعد الجلسة القادمة</label><input id="ss-next" type="datetime-local" value="' + speechDateTimeLocal(row.next_session_at || "") + '"></div>' +
      '<button class="btn block" id="ss-save">حفظ الجلسة</button></div>';
    document.body.appendChild(backdrop);
    guardForm(backdrop);
    backdrop.querySelector("#ss-type").value = row.session_type || "follow_up";
    backdrop.querySelector("#ss-duration").value = row.duration_minutes || "";
    backdrop.querySelector("#ss-response").value = row.response_level || "";
    (backdrop.querySelector('input[name="speech-attendance"][value="' + (row.attendance_status || "attended") + '"]') || {}).checked = true;
    onSave(backdrop, "#ss-save", function () {
      var number = Number(backdrop.querySelector("#ss-number").value), at = backdrop.querySelector("#ss-at").value;
      if (!Number.isInteger(number) || number < 1 || number > 999 || !at) { T.show("اكتب رقم الجلسة وموعدها", "error"); return; }
      var patch = { session_number:number, session_type:backdrop.querySelector("#ss-type").value, session_at:new Date(at).toISOString(), duration_minutes:Number(backdrop.querySelector("#ss-duration").value) || null, response_level:backdrop.querySelector("#ss-response").value || null, goals:backdrop.querySelector("#ss-goals").value.trim() || null, training_done:backdrop.querySelector("#ss-training").value.trim() || null, homework:backdrop.querySelector("#ss-homework").value.trim() || null, attendance_status:(backdrop.querySelector('input[name="speech-attendance"]:checked') || {}).value || "attended", specialist_notes:backdrop.querySelector("#ss-notes").value.trim() || null, next_session_at:backdrop.querySelector("#ss-next").value ? new Date(backdrop.querySelector("#ss-next").value).toISOString() : null };
      var req = isEdit ? window.SSMPDDb.updatePatientSpeechSession(row.id, Object.assign(patch, { expected_updated_at: row.updated_at }), me && me.id) : saveNew ? saveNew(patch) : window.SSMPDDb.addPatientSpeechSession(patient.id, identify(patch, null, backdrop), me && me.id);
      return req.then(function () { T.show("تم حفظ جلسة التخاطب"); backdrop.remove(); onSaved(); }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  function openPsychologyProfileFormModal(patient, profile, onSaved, saveNew) {
    profile = profile || {};
    var issueOptions = [["anxiety","قلق"],["depression","اكتئاب"],["panic","نوبات هلع"],["relationships","علاقات"],["self_esteem","تقدير ذات"],["behavior","سلوك"],["other","أخرى"]];
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>التقييم النفسي الأولي</h3><button class="modal-close">×</button></div>' +
      '<div class="section" style="padding:10px 12px;margin-bottom:12px;"><p style="font-size:13px;margin:0;line-height:1.8;"><b>' + escapeHtml(patient.full_name) + '</b><br>السن: ' + escapeHtml(patient.age != null ? String(patient.age) : "—") + ' · النوع: ' + (patient.gender === "male" ? "ذكر" : patient.gender === "female" ? "أنثى" : "—") + '</p></div>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;"><div class="field" style="flex:1;min-width:160px;"><label>تاريخ أول جلسة</label><input id="pp-first-date" type="date" value="' + escapeHtml(profile.first_session_date || "") + '"></div><div class="field" style="flex:1;min-width:160px;"><label>نوع الجلسة</label><select id="pp-session-type"><option value="">اختر النوع</option><option value="individual">فردية</option><option value="family">أسرية</option><option value="couple">زوجية</option><option value="child">طفل</option></select></div></div>' +
      '<div class="field"><label>سبب الحجز</label><input id="pp-booking-reason" value="' + escapeHtml(profile.booking_reason || "") + '"></div>' +
      '<div class="field"><label>المشكلة الأساسية</label><div id="pp-issues" style="display:flex;gap:8px;flex-wrap:wrap;">' + issueOptions.map(function (x) { return '<label style="border:1px solid var(--c-border);border-radius:9px;padding:7px 9px;font-size:13px;"><input type="checkbox" value="' + x[0] + '" ' + ((profile.main_issues || []).indexOf(x[0]) > -1 ? "checked" : "") + '> ' + x[1] + '</label>'; }).join("") + '</div></div>' +
      '<div class="field" id="pp-other-wrap" style="display:' + ((profile.main_issues || []).indexOf("other") > -1 ? "block" : "none") + ';"><label>تفاصيل أخرى</label><input id="pp-other" value="' + escapeHtml(profile.main_issue_other || "") + '"></div>' +
      '<div class="field"><label>سبب الحضور والشكوى الأساسية</label><textarea id="pp-complaint" rows="3">' + escapeHtml(profile.presenting_complaint || "") + '</textarea></div>' +
      '<div class="field"><label>متى بدأت المشكلة؟</label><input id="pp-started" value="' + escapeHtml(profile.problem_started || "") + '" placeholder="مثال: منذ 6 أشهر"></div>' +
      '<div class="field"><label>الأعراض أو المشكلة الحالية</label><textarea id="pp-symptoms" rows="3">' + escapeHtml(profile.current_symptoms || "") + '</textarea></div>' +
      '<div class="field"><label>هل سبق علاج أو جلسات؟</label><div id="pp-previous-treatment" style="display:flex;gap:14px;"><label><input type="radio" name="previous-treatment" value="yes"> نعم</label><label><input type="radio" name="previous-treatment" value="no"> لا</label></div></div>' +
      '<div class="field"><label>أدوية نفسية سابقة أو حالية</label><div id="pp-med-list"></div><button type="button" class="btn ghost sm" id="pp-add-med">+ إضافة دواء</button></div>' +
      '<div class="field"><label>أهم الضغوط أو الظروف الحالية</label><textarea id="pp-stressors" rows="3">' + escapeHtml(profile.current_stressors || "") + '</textarea></div>' +
      "<div class=\"field\"><label>تأثير المشكلة على الحياة</label><select id=\"pp-impact\"><option value=\"\">غير محدد</option><option value=\"mild\">بسيط</option><option value=\"moderate\"> <!--ssmpd-i18n:%D9%85%D8%AA%D9%88%D8%B3%D8%B7-->متوسط</option><option value=\"severe\">شديد</option></select></div>" +
      '<div class="field"><label>الهدف من العلاج</label><textarea id="pp-goal" rows="3">' + escapeHtml(profile.treatment_goal || "") + '</textarea></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA%20%D8%A7%D9%84%D8%A3%D8%AE%D8%B5%D8%A7%D8%A6%D9%8A-->ملاحظات الأخصائي</label><textarea id=\"pp-notes\" rows=\"3\">" + escapeHtml(profile.specialist_notes || "") + '</textarea></div>' +
      '<button class="btn block" id="pp-save">حفظ التقييم</button></div>';
    document.body.appendChild(backdrop);
    guardForm(backdrop);
    backdrop.querySelector("#pp-session-type").value = profile.session_type || "";
    backdrop.querySelector("#pp-impact").value = profile.life_impact || "";
    var previous = profile.previous_treatment === true ? "yes" : profile.previous_treatment === false ? "no" : "";
    if (previous) (backdrop.querySelector('input[name="previous-treatment"][value="' + previous + '"]') || {}).checked = true;
    var issues = backdrop.querySelector("#pp-issues");
    issues.onchange = function () { backdrop.querySelector("#pp-other-wrap").style.display = Array.from(issues.querySelectorAll("input:checked")).some(function (x) { return x.value === "other"; }) ? "block" : "none"; };
    var medList = backdrop.querySelector("#pp-med-list");
    function addMed(m) {
      m = m || {};
      var x = document.createElement("div");
      x.className = "psych-med-row";
      x.style.cssText = "border:1px solid var(--c-border);border-radius:9px;padding:8px;margin-bottom:8px;display:grid;gap:7px;";
      x.innerHTML = '<div style="display:flex;gap:7px;flex-wrap:wrap;"><input data-pm-name placeholder="اسم الدواء" value="' + escapeHtml(m.name || "") + '" style="flex:1;min-width:130px;"><input data-pm-dose placeholder="الجرعة" value="' + escapeHtml(m.dosage || "") + "\" style=\"flex:1;min-width:100px;\"><input data-pm-duration placeholder=\"المدة\" data-i18n-placeholder=\"%D8%A7%D9%84%D9%85%D8%AF%D8%A9\" value=\"" + escapeHtml(m.duration || "") + '" style="flex:1;min-width:100px;"></div><div style="display:flex;gap:7px;flex-wrap:wrap;"><input data-pm-use placeholder="سبب الاستخدام" value="' + escapeHtml(m.use_reason || "") + '" style="flex:1;min-width:150px;"><input data-pm-stop placeholder="سبب التوقف" value="' + escapeHtml(m.stop_reason || "") + "\" style=\"flex:1;min-width:150px;\"><button type=\"button\" class=\"btn danger sm\" data-remove-psych-med> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div>";
      x.querySelector("[data-remove-psych-med]").onclick = function () { x.remove(); };
      medList.appendChild(x);
    }
    (profile.psychiatric_medications || []).forEach(addMed);
    backdrop.querySelector("#pp-add-med").onclick = function () { addMed(); };
    onSave(backdrop, "#pp-save", function () {
      var medications = Array.from(medList.querySelectorAll(".psych-med-row")).map(function (x) { return { name:x.querySelector("[data-pm-name]").value.trim(), dosage:x.querySelector("[data-pm-dose]").value.trim(), duration:x.querySelector("[data-pm-duration]").value.trim(), use_reason:x.querySelector("[data-pm-use]").value.trim(), stop_reason:x.querySelector("[data-pm-stop]").value.trim() }; }).filter(function (x) { return x.name || x.dosage || x.duration || x.use_reason || x.stop_reason; });
      var selected = Array.from(issues.querySelectorAll("input:checked")).map(function (x) { return x.value; });
      var previousValue = (backdrop.querySelector('input[name="previous-treatment"]:checked') || {}).value;
      var patch = { first_session_date:backdrop.querySelector("#pp-first-date").value || null, session_type:backdrop.querySelector("#pp-session-type").value || null, booking_reason:backdrop.querySelector("#pp-booking-reason").value.trim() || null, main_issues:selected, main_issue_other:selected.indexOf("other") > -1 ? backdrop.querySelector("#pp-other").value.trim() || null : null, presenting_complaint:backdrop.querySelector("#pp-complaint").value.trim() || null, problem_started:backdrop.querySelector("#pp-started").value.trim() || null, current_symptoms:backdrop.querySelector("#pp-symptoms").value.trim() || null, previous_treatment:previousValue === "yes" ? true : previousValue === "no" ? false : null, psychiatric_medications:medications, current_stressors:backdrop.querySelector("#pp-stressors").value.trim() || null, life_impact:backdrop.querySelector("#pp-impact").value || null, treatment_goal:backdrop.querySelector("#pp-goal").value.trim() || null, specialist_notes:backdrop.querySelector("#pp-notes").value.trim() || null };
      return (saveNew ? saveNew(patch) : window.SSMPDDb.savePatientPsychologyProfile(patient.id, patch, me && me.id, profile.updated_at || null)).then(function () { T.show("تم حفظ التقييم النفسي"); backdrop.remove(); onSaved(); }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  function openPsychologySessionFormModal(patient, sessions, existing, onSaved, saveNew) {
    var row = existing || {};
    var nextNumber = sessions.length ? Math.max.apply(null, sessions.map(function (x) { return Number(x.session_number) || 0; })) + 1 : 1;
    var interventionOptions = [["cbt","CBT"],["counseling","إرشاد"],["thought_restructuring","تعديل أفكار"],["skills","مهارات"],["other","أخرى"]];
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + (existing ? "تعديل جلسة نفسية" : "جلسة نفسية جديدة") + '</h3><button class="modal-close">×</button></div>' +
      '<div style="display:flex;gap:8px;flex-wrap:wrap;"><div class="field" style="flex:1;min-width:140px;"><label>رقم الجلسة</label><input id="ps-number" type="number" min="1" max="999" value="' + escapeHtml(row.session_number || nextNumber) + '"></div><div class="field" style="flex:2;min-width:200px;"><label>موعد الجلسة</label><input id="ps-at" type="datetime-local" value="' + speechDateTimeLocal(row.session_at || new Date().toISOString()) + '"></div></div>' +
      '<div class="field"><label>مدة الجلسة</label><select id="ps-duration"><option value="">غير محددة</option><option value="30">30 دقيقة</option><option value="45">45 دقيقة</option><option value="50">50 دقيقة</option><option value="60">60 دقيقة</option><option value="75">75 دقيقة</option><option value="90">90 دقيقة</option><option value="120">120 دقيقة</option></select></div>' +
      "<div class=\"field\"><label>مستوى التحسن</label><select id=\"ps-improvement\"><option value=\"\"> <!--ssmpd-i18n:%D8%BA%D9%8A%D8%B1%20%D9%85%D8%B3%D8%AC%D9%84-->غير مسجل</option><option value=\"none\">لا يوجد</option><option value=\"slight\">بسيط</option><option value=\"moderate\"> <!--ssmpd-i18n:%D9%85%D8%AA%D9%88%D8%B3%D8%B7-->متوسط</option><option value=\"good\">جيد</option><option value=\"major\">كبير</option></select></div>" +
      '<div class="field"><label>هدف الجلسة</label><textarea id="ps-goal" rows="3">' + escapeHtml(row.session_goal || "") + '</textarea></div>' +
      '<div class="field"><label>التدخل المستخدم</label><div id="ps-interventions" style="display:flex;gap:8px;flex-wrap:wrap;">' + interventionOptions.map(function (x) { return '<label style="border:1px solid var(--c-border);border-radius:9px;padding:7px 9px;font-size:13px;"><input type="checkbox" value="' + x[0] + '" ' + ((row.interventions || []).indexOf(x[0]) > -1 ? "checked" : "") + '> ' + x[1] + '</label>'; }).join("") + '</div></div>' +
      '<div class="field" id="ps-other-wrap" style="display:' + ((row.interventions || []).indexOf("other") > -1 ? "block" : "none") + ';"><label>تفاصيل تدخل آخر</label><input id="ps-other" value="' + escapeHtml(row.intervention_other || "") + '"></div>' +
      "<div class=\"field\"><label>التزام العميل</label><select id=\"ps-adherence\"><option value=\"\"> <!--ssmpd-i18n:%D8%BA%D9%8A%D8%B1%20%D9%85%D8%B3%D8%AC%D9%84-->غير مسجل</option><option value=\"good\">جيد</option><option value=\"average\"> <!--ssmpd-i18n:%D9%85%D8%AA%D9%88%D8%B3%D8%B7-->متوسط</option><option value=\"weak\">ضعيف</option></select></div>" +
      "<div class=\"field\"><label>حضور الجلسة</label><div id=\"ps-attendance\" style=\"display:flex;gap:14px;\"><label><input type=\"radio\" name=\"psych-attendance\" value=\"attended\"> <!--ssmpd-i18n:%D8%AD%D8%B6%D8%B1--> حضر</label><label><input type=\"radio\" name=\"psych-attendance\" value=\"absent\"> غاب</label><label><input type=\"radio\" name=\"psych-attendance\" value=\"excused\"> اعتذر</label></div></div>" +
      '<div class="field"><label>خطة الجلسة القادمة</label><textarea id="ps-next-plan" rows="3">' + escapeHtml(row.next_session_plan || "") + '</textarea></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA%20%D8%A7%D9%84%D8%A3%D8%AE%D8%B5%D8%A7%D8%A6%D9%8A-->ملاحظات الأخصائي</label><textarea id=\"ps-notes\" rows=\"3\">" + escapeHtml(row.specialist_notes || "") + '</textarea></div>' +
      '<button class="btn block" id="ps-save">حفظ الجلسة</button></div>';
    document.body.appendChild(backdrop);
    guardForm(backdrop);
    backdrop.querySelector("#ps-duration").value = row.duration_minutes || "";
    backdrop.querySelector("#ps-improvement").value = row.improvement_level || "";
    backdrop.querySelector("#ps-adherence").value = row.adherence_level || "";
    (backdrop.querySelector('input[name="psych-attendance"][value="' + (row.attendance_status || "attended") + '"]') || {}).checked = true;
    var interventions = backdrop.querySelector("#ps-interventions");
    interventions.onchange = function () { backdrop.querySelector("#ps-other-wrap").style.display = Array.from(interventions.querySelectorAll("input:checked")).some(function (x) { return x.value === "other"; }) ? "block" : "none"; };
    onSave(backdrop, "#ps-save", function () {
      var number = Number(backdrop.querySelector("#ps-number").value), at = backdrop.querySelector("#ps-at").value;
      if (!Number.isInteger(number) || number < 1 || number > 999 || !at) { T.show("اكتب رقم الجلسة وموعدها", "error"); return; }
      var selected = Array.from(interventions.querySelectorAll("input:checked")).map(function (x) { return x.value; });
      var patch = { session_number:number, session_at:new Date(at).toISOString(), duration_minutes:Number(backdrop.querySelector("#ps-duration").value) || null, improvement_level:backdrop.querySelector("#ps-improvement").value || null, session_goal:backdrop.querySelector("#ps-goal").value.trim() || null, interventions:selected, intervention_other:selected.indexOf("other") > -1 ? backdrop.querySelector("#ps-other").value.trim() || null : null, adherence_level:backdrop.querySelector("#ps-adherence").value || null, attendance_status:(backdrop.querySelector('input[name="psych-attendance"]:checked') || {}).value || "attended", next_session_plan:backdrop.querySelector("#ps-next-plan").value.trim() || null, specialist_notes:backdrop.querySelector("#ps-notes").value.trim() || null };
      var req = existing ? window.SSMPDDb.updatePatientPsychologySession(row.id, Object.assign(patch, { expected_updated_at: row.updated_at }), me && me.id) : saveNew ? saveNew(patch) : window.SSMPDDb.addPatientPsychologySession(patient.id, identify(patch, null, backdrop), me && me.id);
      return req.then(function () { T.show("تم حفظ الجلسة النفسية"); backdrop.remove(); onSaved(); }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
    });
  }

  // «الملف الطبي» (owner 2026-12-27): what this account may read here (public.patient_file_access); null = a server without it, and the screen stays as it was
  function fileAccess(patientId) {
    var f = window.SSMPDDb.patientFileAccess; if (typeof f !== "function") return Promise.resolve(null);
    return Promise.resolve(f(patientId)).then(function (a) { return a && typeof a.psychology === "boolean" ? a : null; }, function () { return null; });
  }
  function ownRow(rows, id) { return !!(me && rows.some(function (r) { return String(r.id) === id && r.created_by === me.id; })); }
  // a part this account may not read says so: never «مفيش», which would mean nothing is recorded
  function noAccessHtml(usual, formal) {   // both forms of the same part's name
    return '<div class="calm calm-one" data-no-access style="padding:0;max-width:none"><p><b>' + say('حسابك مالوش صلاحية يشوف ' + usual + '.', 'لا يملك حسابك صلاحية الاطلاع على ' + formal + '.') + '</b></p>' +
      '<details><summary style="cursor:pointer;min-height:44px;display:flex;align-items:center">' + say('إزاي؟', 'كيف؟') + '</summary><p>' + say('بيشوفها الدكتور أو الأخصائي المعالج في نفس القسم والإدارة ومسؤول الأرشيف. مش معنى كده إن مفيش حاجة مسجلة. مواعيد المريض وأسعاره ومدفوعاته زي ما هي في شاشة الاستقبال.',
        'يطّلع عليها الطبيب أو الأخصائي المعالج في القسم نفسه والإدارة ومسؤول الأرشيف. عدم ظهورها هنا لا يعني أنه لا يوجد شيء مسجَّل.') + '</p></details></div>';
  }

  // Every part of the file in one read (opening it and refreshing it). A part that did not load is named in `failed`, so the screen never says
  // «مفيش» for something it could not read. A part the server closes to this account (42501) stays as it was.
  var FILE_PARTS = [
    ["profile", "التاريخ الصحي", "getPatientMedicalProfile", null], ["visits", "الزيارات", "listPatientVisits"], ["reports", "التقارير الطبية", "listMedicalReports"],
    ["echo", "تقارير الإيكو", "listEchoReports"], ["dental", "تقارير الأسنان", "listDentalReports"], ["physio", "تقارير العلاج الطبيعي", "listPhysioReports"],
    ["prescriptions", "الروشتات", "listPrescriptions"], ["labs", "طلبات التحاليل", "listLabRequests"], ["radiology", "طلبات الأشعة", "listRadiologyRequests"],
    ["ratings", "تقييم التجربة", "listPatientExperienceRatings"], ["nutrition", "التغذية", "listNutritionVisits"], ["speech", null, "getPatientSpeechProfile"],
    ["speechSessions", "جلسات التخاطب", "listPatientSpeechSessions"], ["psychology", "التقييم النفسي", "getPatientPsychologyProfile", null], ["psychologySessions", "الجلسات النفسية", "listPatientPsychologySessions"]
  ];
  function readPatientFile(patientId) {
    var failed = {};
    return Promise.all([window.SSMPDDb.getPatientFiles(patientId)].concat(FILE_PARTS.map(function (part) {
      var read = window.SSMPDDb[part[2]](patientId);
      return part[1] ? read.catch(function (e) { if (!(e && e.code === "42501")) failed[part[0]] = part[1]; return part.length > 3 ? null : []; }) : read;
    }), [fileAccess(patientId)])).then(function (results) { results.failed = failed; return results; });
  }

  function openPatientModal(view, container, patientId) {
    if(window.SSMPDRoles.isPsychologySpecialist&&window.SSMPDRoles.isPsychologySpecialist(window.SSMPDAuth.currentAdmin)){window.SSMPDPsychology.openPatient(patientId);return;}
    me = window.SSMPDAuth.currentAdmin;
    var pendingPage = Array.from(document.querySelectorAll('[data-pp-loading-patient]')).find(function (el) { return el.dataset.ppLoadingPatient === String(patientId); });
    if (pendingPage) return;
    var currentPage = document.querySelector('.pp-page');
    if (currentPage && currentPage.dataset.ppPatientId === String(patientId)) return;
    if (currentPage && window.SSMPDPatientUI) window.SSMPDPatientUI.closePage(currentPage, false);
    if (window.__SWNWNursingOpenLogged === String(patientId)) { window.__SWNWNursingOpenLogged = null; }
    else if (window.SSMPDDb && window.SSMPDDb.client) { try { Promise.resolve(window.SSMPDDb.client.rpc('log_patient_file_open', { p_patient: patientId, p_source: 'archive' })).catch(function () {}); } catch (e) {} }
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.dataset.ppLoadingPatient = String(patientId);
    backdrop.innerHTML = "<div class=\"modal\"><div class=\"loading\"> " + say("<!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…", "جارٍ التحميل…") + "</div></div>";
    document.body.appendChild(backdrop);
    backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };

    function reload() {
      readPatientFile(patientId).then(function (results) {
        if (!backdrop.isConnected) return;
        delete backdrop.dataset.ppLoadingPatient;
        var res = results[0], profile = results[1], visits = results[2] || [];
        res.patient._access = results[16]; res.patient._failed = results.failed;
        renderPatientModal(backdrop, view, container, res.patient, res.files || [], profile, visits, results[3] || [], results[4] || [], results[5] || [], results[6] || [], results[7] || [], results[8] || [], results[9] || [], results[10] || [], results[11] || [], results[12] || null, results[13] || [], results[14] || null, results[15] || []);
      }).catch(function (e) {
        if (!backdrop.isConnected) return;
        delete backdrop.dataset.ppLoadingPatient;
        backdrop.querySelector(".modal").innerHTML = '<div class="err-msg">خطأ: ' + sayErr(e) + '</div>';
      });
    }
    reload();
  }

  // the one «delete» window with its reason (patient-profile-ui.js); resolves to the reason, or '' when cancelled
  function askVoid(label, patientName) {
    if (window.SSMPDPatientUI && window.SSMPDPatientUI.askReason) return window.SSMPDPatientUI.askReason(label, patientName);
    return Promise.resolve(String(window.prompt("اكتب سبب الحذف") || "").trim());
  }

  // سكشن مدموج: مستندات مرفوعة لفئة معيّنة (روشتة/تحاليل/أشعة) + قائمة
  // الفورمات المُنشأة من الداشبورد لنفس الفئة — نفس نمط سكشن "تقرير طبي" بالظبط،
  // عشان الفئة توصف في مكان واحد بدل ما تتكرر في السكشن العام وسكشن منفصل
  function mergedDocSectionHtml(catKey, catLabel, uploadedList, createdCount, canUp, newBtnAttr, createdList, createdEmptyNoun, createdItemHtml, canCreate, failed) {
    if (canCreate === undefined) canCreate = canUp; // افتراضيًا نفس صلاحية الرفع — إلا لو اتحدد صراحة (زي الروشتة للطبيب)
    var html = '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>' + catLabel + ' (' + (uploadedList.length + createdCount) + ')</span>' +
      '<span>' + (canUp ? '<button class="btn ghost sm" data-upload-cat="' + catKey + '">+ رفع مستند</button> ' : '') +
      (canCreate ? '<button class="btn ghost sm" ' + newBtnAttr + "> <!--ssmpd-i18n:%2B%20%D8%A5%D9%86%D8%B4%D8%A7%D8%A1%20%D8%AC%D8%AF%D9%8A%D8%AF-->+ إنشاء جديد</button>" : '') +
      (canUp ? '<input type="file" accept="image/*,application/pdf" data-file-input-cat="' + catKey + '" style="display:none;"></span>' : '</span>') +
      '</h3>';
    if (canUp) {
      html += '<div class="field" data-other-wrap-cat style="display:none;margin-bottom:8px;">' +
        "<label> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA%20%2F%20%D8%AA%D9%81%D8%A7%D8%B5%D9%8A%D9%84%20%D8%A7%D9%84%D9%85%D9%84%D9%81%20(%D8%A7%D8%AE%D8%AA%D9%8A%D8%A7%D8%B1%D9%8A)-->ملاحظات / تفاصيل الملف (اختياري)</label>" +
        '<input data-other-desc-cat placeholder="اكتب أي تفاصيل تخص الملف">' +
        "<label style=\"margin-top:6px;\"> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A5%D8%B5%D8%AF%D8%A7%D8%B1%20%D8%A7%D9%84%D9%85%D8%B3%D8%AA%D9%86%D8%AF%20(%D8%A7%D8%AE%D8%AA%D9%8A%D8%A7%D8%B1%D9%8A)-->تاريخ إصدار المستند (اختياري)</label>" +
        '<input type="date" data-issued-at-cat></div>';
    }
    html += '<div data-cat-status style="font-size:11px;color:var(--c-muted);margin-bottom:6px;"></div>';
    if (!uploadedList.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);">' + say('مفيش مستندات مرفوعة.', 'لا توجد مستندات مرفوعة.') + '</p>';
    } else {
      html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
        '<span style="font-size:12px;color:var(--c-muted);">' + uploadedList.length + ' مستند مرفوع</span>' +
        '<button class="btn ghost sm" data-toggle-files-cat="' + catKey + '">عرض المستندات ▾</button></div>' +
        '<div data-files-list-cat="' + catKey + '" style="display:none;margin-top:8px;">';
      uploadedList.forEach(function (f) {
        html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
          '<div><b>' + escapeHtml(f.file_name) + '</b>' + (f.other_description ? ' — ' + escapeHtml(f.other_description) : '') +
          ' <span class="status-pill ' + (REVIEW_PILL[f.review_status] || "draft") + '" style="font-size:10px;">' + (REVIEW_LABELS[f.review_status] || f.review_status) + '</span>' +
          '<br><span style="color:var(--c-muted);">' + fmtBytes(f.file_size) + ' · ' + fmtDate(f.uploaded_at) +
          (f.uploaded_by_name ? ' · رفعه: ' + escapeHtml(f.uploaded_by_name) : '') +
          (f.reviewed_by_name ? ' · راجعه: ' + escapeHtml(f.reviewed_by_name) : '') + '</span></div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          '<button class="btn ghost sm" data-view-file="' + f.id + "\"> <!--ssmpd-i18n:%D8%B9%D8%B1%D8%B6-->عرض</button>" +
          '<button class="btn ghost sm" data-dl="' + f.id + "\"> <!--ssmpd-i18n:%D8%AA%D9%86%D8%B2%D9%8A%D9%84-->تنزيل</button>" +
          '<button class="btn ghost sm" data-print-file="' + f.id + '">🖨 طباعة</button>' +
          (canUp ? '<button class="btn danger sm" data-del-file="' + f.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div></div>';
      });
      html += '</div>';
    }
    html += '<div style="margin-top:10px;padding-top:10px;border-top:1px dashed var(--c-border);">' +
      '<b style="font-size:12px;">' + catLabel + ' ' + say('المُنشأة من الداشبورد', 'المُنشأة من لوحة العمل') + ' (' + createdList.length + ')</b>';
    if (!createdList.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);margin-top:6px;">' + (failed ? say('ما اتحمّلتش — دوس «حاول تاني» فوق.', 'لم تُحمَّل. اضغط «حاول مرة أخرى» في الأعلى.') : say('مفيش ', 'لا توجد ') + createdEmptyNoun + say(' مُنشأة لسه.', ' مُنشأة بعد.')) + '</p>';
    } else {
      createdList.forEach(function (r) {
        html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' + createdItemHtml(r) + '</div>';
      });
    }
    html += '</div></div>';
    return html;
  }

  function renderPatientModal(backdrop, view, container, patient, files, profile, visits, reports, echoReports, dentalReports, physioReports, prescriptions, labRequests, radiologyRequests, experienceRatings, nutritionVisits, speechProfile, speechSessions, psychologyProfile, psychologySessions) {
    nutritionVisits = nutritionVisits || [];
    speechProfile = speechProfile || null;
    speechSessions = speechSessions || [];
    psychologyProfile = psychologyProfile || null;
    psychologySessions = psychologySessions || [];
    var byCategory = {};
    CATEGORIES.forEach(function (c) { byCategory[c.key] = []; });
    files.forEach(function (f) { (byCategory[f.category] || (byCategory[f.category] = [])).push(f); });
    profile = profile || null;
    visits = visits || [];
    reports = reports || [];
    echoReports = echoReports || [];
    dentalReports = dentalReports || [];
    physioReports = physioReports || [];
    prescriptions = prescriptions || [];
    labRequests = labRequests || [];
    radiologyRequests = radiologyRequests || [];
    experienceRatings = experienceRatings || [];

    var failed = patient._failed || {}, failedNames = Object.keys(failed).map(function (k) { return failed[k]; });
    // «مفيش …» only when the part was really read
    function none(key, usual, formal) { return failed[key] ? say('ما اتحمّلتش — دوس «حاول تاني» فوق.', 'لم تُحمَّل. اضغط «حاول مرة أخرى» في الأعلى.') : say(usual, formal); }

    var html = '<div class="modal"><div class="modal-head"><h3>' + escapeHtml(patient.full_name) +
      ' <span style="font-size:12px;color:var(--c-muted);">(' + escapeHtml(patient.patient_code || "") + ')</span></h3>' +
      '<button class="btn ghost sm" data-print-profile="1" style="margin-inline-end:8px;">🖨 ' + say('طباعة البروفايل', 'طباعة الملف كاملًا') + '</button>' +
      '<button class="btn ghost sm" data-print-profile-text="1" style="margin-inline-end:8px;">🖨 طباعة البيانات</button>' +
      '<button class="modal-close">×</button></div>';

    var canUp = canUpload();
    var canEditMedical = canUp; // البروفايل الطبي وبيانات المريض الأساسية — أرشيف كامل بس، الطبيب معاينة فقط
    // "طبيب سونو" (isDoctorOnly) بقى يقدر يضيف/يعدّل زيارة ويضيف روشتة (طلب المستخدم)،
    // لكن من غير حذف زيارة ومن غير لمس البيانات الأساسية/البروفايل الطبي — دول فاضلين canUp بس
    var access = patient._access || null, readOnlyFile = !!(access && access.read_only);   // the treating doctor reads; the server refuses his writes, so no write button shows
    var canDoctor = isDoctorOnly() && !readOnlyFile;
    var canToday = readOnlyFile && access.requests === true;   // his case of today: prescription and requests, as before
    var canVisitWrite = canUp || canDoctor;   // إضافة/تعديل زيارة
    var canVisitDelete = canUp;               // حذف زيارة — أرشيف كامل بس
    var canDeleteNutrition = !!(me && (me.role === "super_admin" || me.can_delete_nutrition_visits));
    var canRxWrite = canUp || canDoctor || canToday;      // إضافة روشتة (تعديل/حذف روشتة فاضلين أرشيف كامل بس تحت)
    // المالك 2026-12-04 «عايز الدكتور يكتب لمرضاه هو بس»: الطبيب المحال يكتب طلب تحاليل / طلب أشعة كمان
    // (السيرفر بيسمح لمريض عليه إحالة pending للطبيب ده بس — 20261204235000). من غير حذف ولا رفع مستند.
    var canRequestWrite = canUp || canDoctor || canToday;
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>البيانات الشخصية</span>' +
      (canBasicEdit() ? "<button class=\"btn ghost sm\" data-edit-personal=\"1\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" : '') +
      '</h3>' +
      '<p style="font-size:12px;color:var(--c-muted);line-height:1.9;">' +
      (readOnlyFile ? '' : 'الهاتف: ' + escapeHtml(patient.phone || "—") + phoneOwnerTag(patient) + '<br>') +
      'السن: ' + escapeHtml(patient.age != null ? String(patient.age) : "—") + '<br>' +
      'النوع: ' + (patient.gender === "male" ? "ذكر" : patient.gender === "female" ? "أنثى" : "—") + '<br>' +
      'الرقم الطبي: ' + escapeHtml(patient.medical_record_no || "—") + '<br>' +
      'تاريخ آخر زيارة: ' + fmtDate(patient.last_visit_date) +
      '</p></div>';

    // ---------- التاريخ الصحي الثابت ----------
    var activeChronic = (profile && Array.isArray(profile.chronic_conditions)) ?
      profile.chronic_conditions.filter(function (c) { return c.has && !(window.SSMPDSmoking && window.SSMPDSmoking.isName(c.name)); }) : [];
    var smokingText = profile && window.SSMPDSmoking ? window.SSMPDSmoking.line(window.SSMPDSmoking.entry(profile.chronic_conditions), true) : '';
    var activeSurgeries = (profile && Array.isArray(profile.surgeries)) ?
      profile.surgeries.filter(function (s) { return s.has; }) : [];
    var activeFamily = (profile && Array.isArray(profile.family_history)) ?
      profile.family_history.filter(function (f) { return f.has; }) : [];

    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>التاريخ الصحي الثابت</span>' +
      (canEditMedical ? "<button class=\"btn ghost sm\" data-edit-medical=\"1\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" : '') +
      '</h3>';
    if (!profile) {
      html += '<p style="font-size:12px;color:var(--c-muted);">' + none('profile', 'مفيش تاريخ صحي ثابت مسجّل لسه.', 'لا يوجد تاريخ صحي ثابت مسجَّل بعد.') + '</p>';
    } else {
      if (smokingText) html += '<p style="font-size:12px;margin-top:8px;"><b>التدخين: </b>' + escapeHtml(smokingText) + '</p>';
      html += '<p style="font-size:12px;margin-top:8px;"><b>الأمراض المزمنة: </b>' +
        (activeChronic.length ? activeChronic.map(function (c) {
          var lbl = (CHRONIC_CONDITIONS.filter(function (x) { return x.key === c.name; })[0] || {}).label || c.name;
          return escapeHtml(lbl) + (c.medication ? ' (' + escapeHtml(c.medication) + ')' : '');
        }).join('، ') : 'لا يوجد') + '</p>';
      html += '<p style="font-size:12px;margin-top:4px;"><b>العمليات الجراحية: </b>' +
        (activeSurgeries.length ? activeSurgeries.map(function (s) {
          return escapeHtml(s.name || "") + (s.notes ? ' (' + escapeHtml(s.notes) + ')' : '');
        }).join('، ') : 'لا يوجد') + '</p>';
      html += '<p style="font-size:12px;margin-top:4px;"><b>تاريخ مرضي بالعائلة: </b>' +
        (activeFamily.length ? activeFamily.map(function (f) { return escapeHtml(f.disease || ""); }).join('، ') : 'لا يوجد') + '</p>';
    }

    html += '</div><div class="section" data-visit-section style="padding:12px 14px;">';

    html += '<div style="margin-top:12px;display:flex;align-items:center;justify-content:space-between;">' +
      '<b style="font-size:12px;">سجل الزيارات (' + visits.length + ')</b>' +
      (canVisitWrite ? '<button class="btn ghost sm" data-add-visit="1">+ زيارة جديدة</button>' : '') + '</div>';
    if (!visits.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);margin-top:6px;">' + none('visits', 'مفيش زيارات مسجّلة.', 'لا توجد زيارات مسجَّلة.') + '</p>';
    } else {
      html += "<table class=\"simple\" style=\"margin-top:8px;font-size:12px;\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE-->التاريخ</th><th>رقم الزيارة</th><th>الشكوى</th><th>خطة العلاج</th><th> <!--ssmpd-i18n:%D9%85%D8%AA%D8%A7%D8%A8%D8%B9%D8%A9-->متابعة</th>" + (canVisitWrite ? '<th></th>' : '') + '</tr></thead><tbody>';
      visits.forEach(function (v) {
        var plan = [v.medications ? 'أدوية: ' + v.medications : '', v.xrays ? 'أشعة: ' + v.xrays : '', v.labs ? 'تحاليل: ' + v.labs : '', v.other_recommendations ? v.other_recommendations : '']
          .filter(Boolean).join(' · ');
        html += '<tr><td>' + fmtDate(v.visit_date) + '</td><td>' + escapeHtml(v.visit_number || '—') + '</td>' +
          '<td>' + escapeHtml(v.complaint || '—') + (v.referred_to_other_doctor ? '<br><span style="color:var(--c-accent2, #F15A22);">محوّل لـ' + escapeHtml(v.referred_doctor_name || 'طبيب آخر') + '</span>' : '') + '</td><td>' + escapeHtml(plan || '—') + '</td>' +
          '<td>' + followUpDisplay(v) + (v.follow_up_patient_message ? '<br><small style="color:var(--c-muted);">' + escapeHtml(v.follow_up_patient_message) + '</small>' : '') + '</td>' +
          (canVisitWrite ? '<td style="white-space:nowrap;">' +
            '<button class="btn ghost sm" data-view-visit="' + v.id + "\"> <!--ssmpd-i18n:%D8%B9%D8%B1%D8%B6-->عرض</button> " +
            '<button class="btn ghost sm" data-edit-visit="' + v.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button> " +
            (v.follow_up_date && v.follow_up_status !== 'attended' ? '<button class="btn ghost sm" data-followup-attended="' + v.id + '">تم الحضور</button> ' : '') +
            (v.follow_up_date && v.follow_up_status !== 'attended' && v.follow_up_status !== 'no_show' ? '<button class="btn ghost sm" data-followup-no-show="' + v.id + '">لم يتم الحضور</button> ' : '') +
            (canVisitDelete ? '<button class="btn danger sm" data-del-visit="' + v.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</td>' : '') + '</tr>';
      });
      html += '</tbody></table>';
    }
    /* owner 2026-12-04: reception visits with their source («من الليدز» / «من غير تواصل خدمة العملاء») — patient-reception-visits.js */
    html += '<div data-rx-history="' + escapeHtml(String(patient.id)) + '"></div>';
    html += '</div>';

    // psychology, speech therapy and behaviour modification close together for reception, customer service and nursing (20261227160000)
    var psychologyHidden = !!(access && !access.psychology), speechHidden = !!(access && access.speech === false);
    if (psychologyHidden) html += '<div class="section" data-psychology-hidden style="padding:12px 14px;"><h3 style="font-size:14px;margin-bottom:10px;"><span>الصحة النفسية</span>' + ((canUp || canReview()) && !(speechHidden && !access.behavior) ? '<button class="btn ghost sm" data-specialist-history>جلسات وتقييمات الأخصائيين</button>' : '') + '</h3>' + noAccessHtml('الجلسات النفسية', 'الجلسات النفسية') + '</div>';
    else {
    var psychologyIssueLabels = { anxiety:"قلق", depression:"اكتئاب", panic:"نوبات هلع", relationships:"علاقات", self_esteem:"تقدير ذات", behavior:"سلوك", other:"أخرى" };
    var psychologyAttendance = { attended:"حضر", absent:"غاب", excused:"اعتذر" };
    var psychologyImprovement = { none:"لا يوجد", slight:"بسيط", moderate:"متوسط", good:"جيد", major:"كبير" };
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:14px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;"><span>الصحة النفسية</span><button class="btn ghost sm" data-specialist-history>جلسات وتقييمات الأخصائيين</button>' + (canEditMedical ? '<span><button class="btn ghost sm" data-edit-psychology-profile="1">التقييم الأولي</button> <button class="btn ghost sm" data-add-psychology-session="1">+ جلسة جديدة</button></span>' : '') + '</h3>' +
      '<div style="font-size:12px;color:var(--c-muted);line-height:1.9;">تاريخ أول جلسة: ' + (psychologyProfile && psychologyProfile.first_session_date ? fmtDate(psychologyProfile.first_session_date) : "—") + '<br>نوع الجلسة: ' + (psychologyProfile && psychologyProfile.session_type ? ({individual:"فردية",family:"أسرية",couple:"زوجية",child:"طفل"}[psychologyProfile.session_type] || "—") : "—") + '<br>المشكلة الأساسية: ' + (psychologyProfile && psychologyProfile.main_issues && psychologyProfile.main_issues.length ? psychologyProfile.main_issues.map(function (x) { return psychologyIssueLabels[x] || x; }).join("، ") + (psychologyProfile.main_issue_other ? " (" + escapeHtml(psychologyProfile.main_issue_other) + ")" : "") : "—") + '<br>عدد الجلسات: ' + psychologySessions.length + '</div>';
    if (!psychologySessions.length) html += '<p style="font-size:12px;color:var(--c-muted);margin:10px 0 0;">' + none('psychologySessions', 'مفيش جلسات نفسية مسجلة.', 'لا توجد جلسات نفسية مسجَّلة.') + '</p>';
    else {
      html += "<table class=\"simple\" style=\"margin-top:10px;font-size:12px;\"><thead><tr><th>الجلسة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%88%D8%B9%D8%AF-->الموعد</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AF%D8%A9-->المدة</th><th>التحسن</th><th>الحضور</th><th>الخطة القادمة</th>" + (canEditMedical ? '<th></th>' : '') + '</tr></thead><tbody>';
      psychologySessions.forEach(function (x) { html += '<tr><td>' + x.session_number + '</td><td>' + fmtDate(x.session_at) + '</td><td>' + (x.duration_minutes ? x.duration_minutes + " دقيقة" : "—") + '</td><td>' + speechLabel(psychologyImprovement, x.improvement_level) + '</td><td>' + speechLabel(psychologyAttendance, x.attendance_status) + '</td><td>' + escapeHtml(x.next_session_plan || "—") + '</td>' + (canEditMedical ? '<td style="white-space:nowrap;"><button class="btn ghost sm" data-edit-psychology-session="' + x.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button> <button class=\"btn danger sm\" data-del-psychology-session=\"" + x.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></td>" : '') + '</tr>'; });
      html += '</tbody></table>';
    }
    html += '</div>';
    }

    if (speechHidden) html += '<div class="section" data-speech-hidden style="padding:12px 14px;"><h3 style="font-size:14px;margin-bottom:10px;"><span>التخاطب</span></h3>' + noAccessHtml('جلسات التخاطب', 'جلسات التخاطب') + '</div>';
    else {
    var speechIssueLabels = { speech_delay:"تأخر كلام", language_delay:"تأخر لغة", pronunciation:"نطق", stuttering:"تلعثم", communication:"اضطراب تواصل", other:"أخرى" };
    var speechAttendance = { attended:"حضر", absent:"غاب", excused:"اعتذر" };
    var speechResponse = { excellent:"ممتاز", good:"جيد", average:"متوسط", weak:"ضعيف" };
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:14px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;"><span>التخاطب</span><button class="btn ghost sm" data-view-speech-assessment>عرض استمارة التقييم</button>' + (canEditMedical ? '<span><button class="btn ghost sm" data-edit-speech-profile="1">التقييم الأولي</button> <button class="btn ghost sm" data-add-speech-session="1">+ جلسة جديدة</button></span>' : '') + '</h3>' +
      '<div style="font-size:12px;color:var(--c-muted);line-height:1.9;">تاريخ أول جلسة: ' + (speechProfile && speechProfile.first_session_date ? fmtDate(speechProfile.first_session_date) : "—") + '<br>نوع المشكلة: ' + (speechProfile && speechProfile.issue_types && speechProfile.issue_types.length ? speechProfile.issue_types.map(function (x) { return speechIssueLabels[x] || x; }).join("، ") + (speechProfile.issue_other ? " (" + escapeHtml(speechProfile.issue_other) + ")" : "") : "—") + '<br>عدد الجلسات: ' + speechSessions.length + (speechProfile && speechProfile.planned_sessions ? " من " + speechProfile.planned_sessions : "") + '</div>';
    if (!speechSessions.length) html += '<p style="font-size:12px;color:var(--c-muted);margin:10px 0 0;">' + none('speechSessions', 'مفيش جلسات تخاطب مسجلة.', 'لا توجد جلسات تخاطب مسجَّلة.') + '</p>';
    else {
      html += "<table class=\"simple\" style=\"margin-top:10px;font-size:12px;\"><thead><tr><th>الجلسة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%88%D8%B9%D8%AF-->الموعد</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D9%88%D8%B9-->النوع</th><th>الاستجابة</th><th>الحضور</th><th>الجلسة القادمة</th>" + (canEditMedical ? '<th></th>' : '') + '</tr></thead><tbody>';
      speechSessions.forEach(function (x) { html += '<tr><td>' + x.session_number + '</td><td>' + fmtDate(x.session_at) + '</td><td>' + (x.session_type === "assessment" ? "تقييم" : "متابعة") + '</td><td>' + speechLabel(speechResponse, x.response_level) + '</td><td>' + speechLabel(speechAttendance, x.attendance_status) + '</td><td>' + (x.next_session_at ? fmtDate(x.next_session_at) : "—") + '</td>' + (canEditMedical ? '<td style="white-space:nowrap;"><button class="btn ghost sm" data-edit-speech-session="' + x.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button> <button class=\"btn danger sm\" data-del-speech-session=\"" + x.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></td>" : '') + '</tr>'; });
      html += '</tbody></table>';
    }
    html += '</div>';
    }

    html += '<div data-development-assessments></div>';

    html += '<div class="section" style="padding:12px 14px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<b style="font-size:13px;">كل الملفات المرفوعة (' + files.length + ')</b>' +
      (files.length ? '<button class="btn ghost sm" data-print-all="1">🖨 طباعة كل الملفات</button>' : '') +
      '</div>';

    CATEGORIES.forEach(function (c) {
      // البنود دي بتتعرض جوه سكشن "التقارير الطبية" الموحّد تحت (مدموجة مع
      // التقارير/الفورمات المُنشأة من الداشبورد لنفس الفئة) بدل ما تتكرر هنا كمان
      if (c.key === "medical_report" || c.key === "prescription" || c.key === "lab_result" || c.key === "radiology") return;
      var list = byCategory[c.key] || [];
      html += '<div class="section" style="padding:12px 14px;">' +
        '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
        '<span>' + c.label + ' (' + list.length + ')</span>' +
        ((canUp || (isArchiveReception() && RECEPTION_DOC_CATS.indexOf(c.key) >= 0)) ? '<span><button class="btn ghost sm" data-upload-cat="' + c.key + '">+ رفع</button>' +
          (c.key === "medical_report" ? " <button class=\"btn ghost sm\" data-new-medical-report=\"1\"> <!--ssmpd-i18n:%2B%20%D8%A5%D9%86%D8%B4%D8%A7%D8%A1%20%D8%AC%D8%AF%D9%8A%D8%AF-->+ إنشاء جديد</button>" : '') +
          '<input type="file" accept="image/*,application/pdf" data-file-input-cat="' + c.key + '" style="display:none;"></span>' : '') +
        '</h3>';
      if (canUp) {
        html += '<div class="field" data-other-wrap-cat style="display:none;margin-bottom:8px;">' +
          '<label>' + (c.key === "other" ? "وصف نوع الملف" : "ملاحظات / تفاصيل الملف (اختياري)") + '</label>' +
          '<input data-other-desc-cat placeholder="' + (c.key === "other" ? "اكتب نوع الملف" : "اكتب أي تفاصيل تخص الملف") + '">' +
          "<label style=\"margin-top:6px;\"> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A5%D8%B5%D8%AF%D8%A7%D8%B1%20%D8%A7%D9%84%D9%85%D8%B3%D8%AA%D9%86%D8%AF%20(%D8%A7%D8%AE%D8%AA%D9%8A%D8%A7%D8%B1%D9%8A)-->تاريخ إصدار المستند (اختياري)</label>" +
          '<input type="date" data-issued-at-cat></div>';
      }
      html += '<div data-cat-status style="font-size:11px;color:var(--c-muted);margin-bottom:6px;"></div>';
      if (!list.length) {
        html += '<p style="font-size:12px;color:var(--c-muted);">' + say('مفيش ملفات.', 'لا توجد ملفات.') + '</p>';
      } else {
        html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
          '<span style="font-size:12px;color:var(--c-muted);">' + list.length + ' مستند مرفوع</span>' +
          '<button class="btn ghost sm" data-toggle-files-cat="' + c.key + '">عرض المستندات ▾</button></div>' +
          '<div data-files-list-cat="' + c.key + '" style="display:none;margin-top:8px;">';
        list.forEach(function (f) {
          html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
            '<div><b>' + escapeHtml(f.file_name) + '</b>' + (f.other_description ? ' — ' + escapeHtml(f.other_description) : '') +
            ' <span class="status-pill ' + (REVIEW_PILL[f.review_status] || "draft") + '" style="font-size:10px;">' + (REVIEW_LABELS[f.review_status] || f.review_status) + '</span>' +
            '<br><span style="color:var(--c-muted);">' + fmtBytes(f.file_size) + ' · ' + fmtDate(f.uploaded_at) +
            (f.uploaded_by_name ? ' · رفعه: ' + escapeHtml(f.uploaded_by_name) : '') +
            (f.reviewed_by_name ? ' · راجعه: ' + escapeHtml(f.reviewed_by_name) : '') + '</span></div>' +
            '<div style="display:flex;gap:6px;flex-shrink:0;">' +
            '<button class="btn ghost sm" data-view-file="' + f.id + "\"> <!--ssmpd-i18n:%D8%B9%D8%B1%D8%B6-->عرض</button>" +
            '<button class="btn ghost sm" data-dl="' + f.id + "\"> <!--ssmpd-i18n:%D8%AA%D9%86%D8%B2%D9%8A%D9%84-->تنزيل</button>" +
            '<button class="btn ghost sm" data-print-file="' + f.id + '">🖨 طباعة</button>' +
            (canUp ? '<button class="btn danger sm" data-del-file="' + f.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div></div>';
        });
        html += '</div>';
      }
      html += '</div>';
    });

    // ---------- سكشن موحّد "التقارير الطبية" (تقرير طبي + Echo + أسنان + علاج طبيعي) ----------
    html += '<div class="section" style="padding:12px 14px 4px;">' +
      '<h2 style="font-size:15px;margin:0;">📋 التقارير الطبية</h2>' +
      '<p style="font-size:11px;color:var(--c-muted);margin:4px 0 0;">كل التقارير الطبية القابلة للطباعة لهذا المريض في مكان واحد.</p></div>';

    // -- تقرير طبي (نص حر) --
    var mrCat = CATEGORIES.filter(function (x) { return x.key === "medical_report"; })[0];
    var mrList = byCategory.medical_report || [];
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>تقرير طبي (' + (mrList.length + reports.length) + ')</span>' +
      (canUp ? '<span><button class="btn ghost sm" data-upload-cat="medical_report">+ رفع مستند</button> ' +
        "<button class=\"btn ghost sm\" data-new-medical-report=\"1\"> <!--ssmpd-i18n:%2B%20%D8%A5%D9%86%D8%B4%D8%A7%D8%A1%20%D8%AC%D8%AF%D9%8A%D8%AF-->+ إنشاء جديد</button>" +
        '<input type="file" accept="image/*,application/pdf" data-file-input-cat="medical_report" style="display:none;"></span>' : '') +
      '</h3>';
    if (canUp) {
      html += '<div class="field" data-other-wrap-cat style="display:none;margin-bottom:8px;">' +
        "<label> <!--ssmpd-i18n:%D9%85%D9%84%D8%A7%D8%AD%D8%B8%D8%A7%D8%AA%20%2F%20%D8%AA%D9%81%D8%A7%D8%B5%D9%8A%D9%84%20%D8%A7%D9%84%D9%85%D9%84%D9%81%20(%D8%A7%D8%AE%D8%AA%D9%8A%D8%A7%D8%B1%D9%8A)-->ملاحظات / تفاصيل الملف (اختياري)</label>" +
        '<input data-other-desc-cat placeholder="اكتب أي تفاصيل تخص الملف">' +
        "<label style=\"margin-top:6px;\"> <!--ssmpd-i18n:%D8%AA%D8%A7%D8%B1%D9%8A%D8%AE%20%D8%A5%D8%B5%D8%AF%D8%A7%D8%B1%20%D8%A7%D9%84%D9%85%D8%B3%D8%AA%D9%86%D8%AF%20(%D8%A7%D8%AE%D8%AA%D9%8A%D8%A7%D8%B1%D9%8A)-->تاريخ إصدار المستند (اختياري)</label>" +
        '<input type="date" data-issued-at-cat></div>';
    }
    html += '<div data-cat-status style="font-size:11px;color:var(--c-muted);margin-bottom:6px;"></div>';
    if (!mrList.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);">' + say('مفيش مستندات مرفوعة.', 'لا توجد مستندات مرفوعة.') + '</p>';
    } else {
      mrList.forEach(function (f) {
        html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
          '<div><b>' + escapeHtml(f.file_name) + '</b>' + (f.other_description ? ' — ' + escapeHtml(f.other_description) : '') +
          ' <span class="status-pill ' + (REVIEW_PILL[f.review_status] || "draft") + '" style="font-size:10px;">' + (REVIEW_LABELS[f.review_status] || f.review_status) + '</span>' +
          '<br><span style="color:var(--c-muted);">' + fmtBytes(f.file_size) + ' · ' + fmtDate(f.uploaded_at) +
          (f.uploaded_by_name ? ' · رفعه: ' + escapeHtml(f.uploaded_by_name) : '') +
          (f.reviewed_by_name ? ' · راجعه: ' + escapeHtml(f.reviewed_by_name) : '') + '</span></div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          '<button class="btn ghost sm" data-view-file="' + f.id + "\"> <!--ssmpd-i18n:%D8%B9%D8%B1%D8%B6-->عرض</button>" +
          '<button class="btn ghost sm" data-dl="' + f.id + "\"> <!--ssmpd-i18n:%D8%AA%D9%86%D8%B2%D9%8A%D9%84-->تنزيل</button>" +
          '<button class="btn ghost sm" data-print-file="' + f.id + '">🖨 طباعة</button>' +
          (canUp ? '<button class="btn danger sm" data-del-file="' + f.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div></div>';
      });
    }
    html += '<div style="margin-top:10px;padding-top:10px;border-top:1px dashed var(--c-border);">' +
      '<b style="font-size:12px;">التقارير ' + say('المُنشأة من الداشبورد', 'المُنشأة من لوحة العمل') + ' (' + reports.length + ')</b>';
    if (!reports.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);margin-top:6px;">' + none('reports', 'مفيش تقارير مُنشأة لسه.', 'لا توجد تقارير مُنشأة بعد.') + '</p>';
    } else {
      reports.forEach(function (r) {
        html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
          '<div><b>' + escapeHtml("تقرير طبي" + (r.specialty ? (" - " + r.specialty) : "")) + '</b> — ' + fmtDate(r.report_date) +
          (r.status ? ' <span class="status-pill ' + (r.status === "pending" ? "approval" : "approved") + '" style="font-size:10px;">' + (r.status === "pending" ? say("مستني اعتماد", "بانتظار الاعتماد") : "معتمد") + '</span>' : '') +
          (r.doctor_name ? ' · ' + escapeHtml(r.doctor_name) : '') + '<br>' +
          '<span style="color:var(--c-muted);">' + escapeHtml((r.body_text || r.body_text_en || "").slice(0, 60)) + ((r.body_text || r.body_text_en || "").length > 60 ? "…" : "") + '</span></div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          '<button class="btn ghost sm" data-edit-medical-report="' + r.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" +
          '<button class="btn ghost sm" data-print-medical-report="' + r.id + '">🖨 طباعة</button>' +
          (window.SSMPDMedicalReport ? '<button class="btn ghost sm" data-pdf-medical-report="' + r.id + '">PDF</button>' : '') +
          (canUp ? '<button class="btn danger sm" data-del-medical-report="' + r.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div></div>';
      });
    }
    html += '</div></div>';

    // -- روشتة (مدموجة مع فئة رفع "وصفة طبية (روشتة)") --
    html += mergedDocSectionHtml("prescription", "روشتة", byCategory.prescription || [], prescriptions.length, canUp, 'data-new-prescription="1"',
      prescriptions, "روشتات", function (r) {
        return '<div><b>' + escapeHtml("روشتة" + (r.specialty ? (" - " + r.specialty) : "")) + '</b> — ' + fmtDate(r.report_date) +
          (r.doctor_name ? '<br><span style="color:var(--c-muted);">د. ' + escapeHtml(r.doctor_name) + '</span>' : '') + '</div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          (canRxWrite || (me && me.id && r.created_by === me.id) ? '<button class="btn ghost sm" data-edit-prescription="' + r.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" : '') +
          ((r.lines || []).length && window.SSMPDLazy ? '<button class="btn ghost sm" data-rx-adherence="' + r.id + '">الالتزام</button>' : '') +
          '<button class="btn ghost sm" data-print-prescription="' + r.id + '">🖨 طباعة</button>' +
          (canUp ? '<button class="btn danger sm" data-del-prescription="' + r.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div>';
      }, canRxWrite, failed.prescriptions);

    // -- طلب تحاليل (مدموجة مع فئة رفع "تحاليل") --
    html += mergedDocSectionHtml("lab_result", "تحاليل", byCategory.lab_result || [], labRequests.length, canUp, 'data-new-lab-request="1"',
      labRequests, "طلبات تحاليل", function (r) {
        return '<div><b>طلب تحاليل</b> — ' + fmtDate(r.report_date) + ' — ' + (r.tests || []).length + ' تحليل' +
          (r.doctor_name ? '<br><span style="color:var(--c-muted);">د. ' + escapeHtml(r.doctor_name) + '</span>' : '') + '</div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          '<button class="btn ghost sm" data-edit-lab-request="' + r.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" +
          '<button class="btn ghost sm" data-print-lab-request="' + r.id + '">🖨 طباعة</button>' +
          (canUp ? '<button class="btn danger sm" data-del-lab-request="' + r.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div>';
      }, canRequestWrite, failed.labs);

    // -- طلب أشعة (مدموجة مع فئة رفع "أشعة") --
    html += mergedDocSectionHtml("radiology", "أشعة", byCategory.radiology || [], radiologyRequests.length, canUp, 'data-new-radiology-request="1"',
      radiologyRequests, "طلبات أشعة", function (r) {
        return '<div><b>طلب أشعة</b> — ' + fmtDate(r.report_date) + ' — ' + (r.items || []).length + ' بند' +
          (r.doctor_name ? '<br><span style="color:var(--c-muted);">د. ' + escapeHtml(r.doctor_name) + '</span>' : '') + '</div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          '<button class="btn ghost sm" data-edit-radiology-request="' + r.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" +
          '<button class="btn ghost sm" data-print-radiology-request="' + r.id + '">🖨 طباعة</button>' +
          (canUp ? '<button class="btn danger sm" data-del-radiology-request="' + r.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div>';
      }, canRequestWrite, failed.radiology);

    // ---------- Echocardiography Report ----------
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>Echocardiography Report (' + echoReports.length + ')</span>' +
      (canUp ? "<button class=\"btn ghost sm\" data-new-echo-report=\"1\"> <!--ssmpd-i18n:%2B%20%D8%A5%D9%86%D8%B4%D8%A7%D8%A1%20%D8%AC%D8%AF%D9%8A%D8%AF-->+ إنشاء جديد</button>" : '') +
      '</h3>';
    if (!echoReports.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);">' + none('echo', 'مفيش تقارير Echo مُنشأة لسه.', 'لا توجد تقارير Echo مُنشأة بعد.') + '</p>';
    } else {
      echoReports.forEach(function (r) {
        html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
          '<div><b>' + escapeHtml(r.patient_label || patient.full_name) + '</b> — ' + fmtDate(r.report_date) +
          (r.conclusion_text ? '<br><span style="color:var(--c-muted);">' + escapeHtml(r.conclusion_text.slice(0, 60)) + (r.conclusion_text.length > 60 ? "…" : "") + '</span>' : '') + '</div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          '<button class="btn ghost sm" data-edit-echo-report="' + r.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" +
          '<button class="btn ghost sm" data-print-echo-report="' + r.id + '">🖨 طباعة</button>' +
          (canUp ? '<button class="btn danger sm" data-del-echo-report="' + r.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div></div>';
      });
    }
    html += '</div>';

    // ---------- تقرير أسنان ----------
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>تقرير أسنان (' + dentalReports.length + ')</span>' +
      (canUp ? "<button class=\"btn ghost sm\" data-new-dental-report=\"1\"> <!--ssmpd-i18n:%2B%20%D8%A5%D9%86%D8%B4%D8%A7%D8%A1%20%D8%AC%D8%AF%D9%8A%D8%AF-->+ إنشاء جديد</button>" : '') +
      '</h3>';
    if (!dentalReports.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);">' + none('dental', 'مفيش تقارير أسنان مُنشأة لسه.', 'لا توجد تقارير أسنان مُنشأة بعد.') + '</p>';
    } else {
      dentalReports.forEach(function (r) {
        html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
          '<div><b>تقرير أسنان</b> — ' + fmtDate(r.report_date) +
          (r.chief_complaint ? '<br><span style="color:var(--c-muted);">' + escapeHtml(r.chief_complaint.slice(0, 60)) + (r.chief_complaint.length > 60 ? "…" : "") + '</span>' : '') + '</div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          '<button class="btn ghost sm" data-edit-dental-report="' + r.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" +
          '<button class="btn ghost sm" data-print-dental-report="' + r.id + '">🖨 طباعة</button>' +
          (canUp ? '<button class="btn danger sm" data-del-dental-report="' + r.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div></div>';
      });
    }
    html += '</div>';

    // ---------- تقرير علاج طبيعي ----------
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>تقرير علاج طبيعي (' + physioReports.length + ')</span>' +
      (canUp ? "<button class=\"btn ghost sm\" data-new-physio-report=\"1\"> <!--ssmpd-i18n:%2B%20%D8%A5%D9%86%D8%B4%D8%A7%D8%A1%20%D8%AC%D8%AF%D9%8A%D8%AF-->+ إنشاء جديد</button>" : '') +
      '</h3>';
    if (!physioReports.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);">' + none('physio', 'مفيش تقارير علاج طبيعي مُنشأة لسه.', 'لا توجد تقارير علاج طبيعي مُنشأة بعد.') + '</p>';
    } else {
      physioReports.forEach(function (r) {
        html += '<div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
          '<div><b>تقرير علاج طبيعي</b> — ' + fmtDate(r.visit_date) +
          (r.visit_reason ? '<br><span style="color:var(--c-muted);">' + escapeHtml(r.visit_reason.slice(0, 60)) + (r.visit_reason.length > 60 ? "…" : "") + '</span>' : '') + '</div>' +
          '<div style="display:flex;gap:6px;flex-shrink:0;">' +
          '<button class="btn ghost sm" data-edit-physio-report="' + r.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button>" +
          '<button class="btn ghost sm" data-print-physio-report="' + r.id + '">🖨 طباعة</button>' +
          (canUp ? '<button class="btn danger sm" data-del-physio-report="' + r.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" : '') + '</div></div>';
      });
    }
    html += '</div>';

    // ---------- التغذية ----------
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>التغذية (' + nutritionVisits.length + ')</span>' +
      '<span style="display:flex;gap:6px;">' +
      (canUp ? '<button class="btn ghost sm" data-manage-nutrition-templates="1">قوالب الوجبات</button>' : '') +
      (canUp ? '<button class="btn ghost sm" data-new-nutrition-visit="1">+ زيارة جديدة</button>' : '') +
      '</span></h3>';
    if (!nutritionVisits.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);">' + none('nutrition', 'مفيش زيارات تغذية مُسجّلة لسه.', 'لا توجد زيارات تغذية مسجَّلة بعد.') + '</p>';
    } else {
      nutritionVisits.slice().sort(function(a,b){return String(b.visit_date).localeCompare(String(a.visit_date)) || String(b.created_at||'').localeCompare(String(a.created_at||''));}).forEach(function (r, i) {
        var ui = window.SwnwNutritionView;
        html += '<details class="nutrition-visit-card"'+(i===0?' open':'')+'><summary><div><h4>'+escapeHtml(r.template_name_snapshot || 'خطة التغذية')+'</h4><div class="nutrition-meta">'+ui.date(r.visit_date)+(r.visit_time?' · '+escapeHtml(r.visit_time):'')+'<br>'+escapeHtml(r.doctor_name ? 'الطبيب · '+r.doctor_name : 'الطبيب غير مسجل')+'</div></div></summary><div class="nutrition-visit-body"><div class="nutrition-actions">'+
          '<button class="btn ghost sm" data-edit-nutrition-visit="'+r.id+'">تعديل الزيارة</button>'+
          '<button class="btn ghost sm" data-print-nutrition-visit="'+r.id+'">طباعة الخطة</button>'+
          (canDeleteNutrition?'<details class="nutrition-more"><summary>خيارات</summary><button class="btn danger sm" data-del-nutrition-visit="'+r.id+'">حذف الزيارة</button></details>':'')+'</div>'+
          '<div data-nutrition-status="'+escapeHtml(r.id)+'"></div></div></details>';
      });
    }
    html += '</div>';

    // ---------- تقييم تجربة المريض ----------
    html += '<div class="section" style="padding:12px 14px;">' +
      '<h3 style="font-size:13px;margin-bottom:10px;display:flex;align-items:center;justify-content:space-between;gap:8px;">' +
      '<span>تقييم تجربة المريض (' + experienceRatings.length + ')</span>' +
      (canUp ? '<button class="btn ghost sm" data-new-experience-rating="1">+ تقييم جديد</button>' : '') +
      '</h3>';
    if (!experienceRatings.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);">' + none('ratings', 'مفيش تقييمات مُسجّلة لسه.', 'لا توجد تقييمات مسجَّلة بعد.') + '</p>';
    } else {
      experienceRatings.forEach(function (r) {
        var avg = experienceRatingAvg(r);
        html += '<div style="padding:6px 0;border-bottom:1px solid var(--c-border);font-size:12px;">' +
          '<b>' + fmtDate(r.visit_date) + '</b> — متوسط التقييم: <b>' + (avg != null ? avg.toFixed(1) : "—") + '/5</b>' +
          (r.comment ? '<br><span style="color:var(--c-muted);">💬 ' + escapeHtml(r.comment) + '</span>' : '') + '</div>';
      });
    }
    html += '</div>';

    backdrop.innerHTML = html;
    if (readOnlyFile) {   // read only: what he may not change has no button (rule 9)
      backdrop.dataset.ppReadOnly = '1';
      backdrop.querySelectorAll('[data-edit-prescription],[data-edit-lab-request],[data-edit-radiology-request],[data-edit-echo-report],[data-edit-dental-report],[data-edit-physio-report],[data-edit-nutrition-visit]').forEach(function (b) { if (!(canToday && b.hasAttribute('data-edit-prescription') && ownRow(prescriptions, b.getAttribute('data-edit-prescription')))) b.remove(); });
      // medical reports: «new» is the button at the top (only under his own name); «edit» only on a report the server lets him change
      backdrop.querySelectorAll('[data-new-medical-report]').forEach(function (b) { b.remove(); });
      var RM = window.SSMPDMedicalReport, reportEdits = Array.from(backdrop.querySelectorAll('[data-edit-medical-report]'));
      reportEdits.forEach(function (b) { b.style.display = 'none'; });
      if (RM && RM.loadContext && reportEdits.length) RM.loadContext().then(function (c) {
        reportEdits.forEach(function (b) {
          var r = reports.filter(function (x) { return String(x.id) === b.getAttribute('data-edit-medical-report'); })[0];
          if (RM.canEdit(c, r, me)) b.style.display = '';
        });
      }).catch(function () { /* unknown = no button */ });
    }
    if(window.SSMPDSharedReception)window.SSMPDSharedReception.append(backdrop.querySelector('.modal'),{context:'patient',id:patient.id});
    var history=backdrop.querySelector("[data-specialist-history]");if(history)history.onclick=function(){window.SSMPDPsychology.openPatient(patient.id);};
    if (window.SSMPDChildAssessments) {
      window.SSMPDChildAssessments.mount(backdrop.querySelector('[data-development-assessments]'), patient, canEditMedical, (speechProfile || {}).assessment_details || {},
        access ? { behavior: access.behavior ? '' : noAccessHtml('استمارات تعديل السلوك', 'استمارات تعديل السلوك'), skills: access.skills ? '' : noAccessHtml('استمارات تنمية المهارات', 'استمارات تنمية المهارات') } : null);
      var viewSpeech = backdrop.querySelector('[data-view-speech-assessment]'); if (viewSpeech) viewSpeech.onclick = function () { window.SSMPDChildAssessments.showSpeech(patient, speechProfile || {}); };
    }
    backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
    backdrop.querySelectorAll("[data-nutrition-status]").forEach(function (el) {
      var visit = nutritionVisits.find(function (v) { return String(v.id) === el.getAttribute("data-nutrition-status"); });
      if (visit) watchNutritionStatus(el, visit);
    });

    function reloadModal() {
      var refresh = window.SSMPDDb.refreshOverdueFollowups ? window.SSMPDDb.refreshOverdueFollowups().catch(function () { return 0; }) : Promise.resolve(0);
      return refresh.then(function () { return readPatientFile(patient.id); }).then(function (results) {
        results[0].patient._access = results[16]; results[0].patient._failed = results.failed;
        renderPatientModal(backdrop, view, container, results[0].patient, results[0].files || [], results[1], results[2] || [], results[3] || [], results[4] || [], results[5] || [], results[6] || [], results[7] || [], results[8] || [], results[9] || [], results[10] || [], results[11] || [], results[12] || null, results[13] || [], results[14] || null, results[15] || []);
      }).catch(function (e) { T.show("تعذر تحديث الملف: " + sayErr(e), "error"); });
    }

    var editPersonalBtn = backdrop.querySelector("[data-edit-personal]");
    if (editPersonalBtn) {
      editPersonalBtn.onclick = function () { openEditPatientModal(patient, reloadModal); };
    }
    var editMedicalBtn = backdrop.querySelector("[data-edit-medical]");
    if (editMedicalBtn) {
      editMedicalBtn.onclick = function () { openEditMedicalProfileModal(patient, profile, reloadModal); };
    }
    var addVisitBtn = backdrop.querySelector("[data-add-visit]");
    if (addVisitBtn) {
      addVisitBtn.onclick = function () { openVisitFormModal(patient, null, reloadModal); };
    }
    backdrop.querySelectorAll("[data-del-visit]").forEach(function (btn) {
      btn.onclick = function () {
        var visitId = btn.getAttribute("data-del-visit");
        if (!btn.dataset.ppDeleteApproved && !confirm("حذف الزيارة من ملف " + patient.full_name + "؟")) return;
        return window.SSMPDDb.deletePatientVisit(visitId, btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذفت الزيارة", "حُذفت الزيارة"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });
    backdrop.querySelectorAll("[data-followup-attended], [data-followup-no-show]").forEach(function (btn) {
      btn.onclick = function () {
        var status = btn.hasAttribute("data-followup-attended") ? "attended" : "no_show";
        var visitId = btn.getAttribute(status === "attended" ? "data-followup-attended" : "data-followup-no-show");
        window.SSMPDDb.updatePatientVisit(visitId, { follow_up_status: status, follow_up_status_at: new Date().toISOString() }).then(function () {
          T.show(status === "attended" ? "تم تأكيد حضور المتابعة" : "تم تسجيل عدم الحضور"); reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });
    backdrop.querySelectorAll("[data-view-visit]").forEach(function (btn) {
      btn.onclick = function () {
        var v = visits.filter(function (x) { return String(x.id) === btn.getAttribute("data-view-visit"); })[0];
        if (v) openViewVisitModal(v);
      };
    });
    backdrop.querySelectorAll("[data-edit-visit]").forEach(function (btn) {
      btn.onclick = function () {
        var v = visits.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-visit"); })[0];
        if (v) openVisitFormModal(patient, v, reloadModal);
      };
    });

    // ---------- طي/عرض قائمة مستندات كل تصنيف ----------
    backdrop.querySelectorAll("[data-toggle-files-cat]").forEach(function (btn) {
      btn.onclick = function () {
        var catKey = btn.getAttribute("data-toggle-files-cat");
        var list = btn.closest(".section").querySelector('[data-files-list-cat="' + catKey + '"]');
        if (!list) return;
        var open = list.style.display !== "none";
        list.style.display = open ? "none" : "block";
        btn.textContent = open ? "عرض المستندات ▾" : "إخفاء المستندات ▴";
      };
    });

    // ---------- زرار الرفع المستقل لكل تصنيف مستند ----------
    backdrop.querySelectorAll("[data-upload-cat]").forEach(function (btn) {
      var catKey = btn.getAttribute("data-upload-cat");
      var section = btn.closest(".section");
      var fileInput = section.querySelector('[data-file-input-cat="' + catKey + '"]');
      var otherWrap = section.querySelector("[data-other-wrap-cat]");
      var statusEl = section.querySelector("[data-cat-status]");

      btn.onclick = function () {
        if (otherWrap && otherWrap.style.display === "none") {
          otherWrap.style.display = "";
          return;
        }
        fileInput.click();
      };

      fileInput.onchange = function () {
        var file = fileInput.files[0];
        if (!file) return;
        var otherDesc = ((section.querySelector("[data-other-desc-cat]") || {}).value || "").trim();
        var issuedAt = ((section.querySelector("[data-issued-at-cat]") || {}).value || "").trim();
        if (catKey === "other" && !otherDesc) { statusEl.textContent = say("اكتب وصف نوع الملف الأول", "اكتب وصف نوع الملف أولًا"); fileInput.value = ""; return; }
        var fd = new FormData();
        fd.append("patient_id", patient.id);
        fd.append("category", catKey);
        if (otherDesc) fd.append("other_description", otherDesc);
        if (issuedAt) fd.append("issued_at", issuedAt);
        fd.append("file", file);
        statusEl.textContent = say("بيرفع…", "جارٍ الرفع…");
        btn.disabled = true;
        window.SSMPDDb.uploadPatientFile(fd).then(function () {
          if (me) window.SSMPDDb.logUsageActivity(me.id, "رفع مستند مريض", file.name + " (" + categoryLabel(catKey) + ")", "patient", patient.id).catch(function () {});
          T.show(say("اترفع الملف بنجاح، وهيبقى قيد المراجعة لحد ما مسؤول تاني يعتمده", "رُفع الملف، وسيبقى قيد المراجعة حتى يعتمده مسؤول آخر"));
          reloadModal();
        }).catch(function (e) {
          statusEl.textContent = "خطأ: " + sayErr(e);
          btn.disabled = false;
          fileInput.value = "";
        });
      };
    });

    var editPsychologyProfileBtn = backdrop.querySelector("[data-edit-psychology-profile]");
    if (editPsychologyProfileBtn) editPsychologyProfileBtn.onclick = function () { openPsychologyProfileFormModal(patient, psychologyProfile, reloadModal); };
    var addPsychologySessionBtn = backdrop.querySelector("[data-add-psychology-session]");
    if (addPsychologySessionBtn) addPsychologySessionBtn.onclick = function () { openPsychologySessionFormModal(patient, psychologySessions, null, reloadModal); };
    backdrop.querySelectorAll("[data-edit-psychology-session]").forEach(function (btn) {
      btn.onclick = function () { var row = psychologySessions.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-psychology-session"); })[0]; if (row) openPsychologySessionFormModal(patient, psychologySessions, row, reloadModal); };
    });
    backdrop.querySelectorAll("[data-del-psychology-session]").forEach(function (btn) {
      btn.onclick = function () { if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف الجلسة النفسية دي؟", "هل تريد حذف هذه الجلسة النفسية؟"))) return; return window.SSMPDDb.deletePatientPsychologySession(btn.getAttribute("data-del-psychology-session"), btn.dataset.ppDeleteReason).then(function () { T.show("تم حذف الجلسة"); reloadModal(); }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); }); };
    });

    var editSpeechProfileBtn = backdrop.querySelector("[data-edit-speech-profile]");
    if (editSpeechProfileBtn) editSpeechProfileBtn.onclick = function () { openSpeechProfileFormModal(patient, speechProfile, reloadModal); };
    var addSpeechSessionBtn = backdrop.querySelector("[data-add-speech-session]");
    if (addSpeechSessionBtn) addSpeechSessionBtn.onclick = function () { openSpeechSessionFormModal(patient, speechSessions, null, reloadModal); };
    backdrop.querySelectorAll("[data-edit-speech-session]").forEach(function (btn) {
      btn.onclick = function () { var row = speechSessions.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-speech-session"); })[0]; if (row) openSpeechSessionFormModal(patient, speechSessions, row, reloadModal); };
    });
    backdrop.querySelectorAll("[data-del-speech-session]").forEach(function (btn) {
      btn.onclick = function () { if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف جلسة التخاطب دي؟", "هل تريد حذف جلسة التخاطب هذه؟"))) return; return window.SSMPDDb.deletePatientSpeechSession(btn.getAttribute("data-del-speech-session"), btn.dataset.ppDeleteReason).then(function () { T.show("تم حذف الجلسة"); reloadModal(); }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); }); };
    });

    var printAllBtn = backdrop.querySelector("[data-print-all]");
    if (printAllBtn) {
      printAllBtn.onclick = function () { printPatientFiles(files); };
    }
    var printProfileBtn = backdrop.querySelector("[data-print-profile]");
    if (printProfileBtn) {
      printProfileBtn.onclick = function () { printPatientProfile(patient, profile, visits, files); };
    }
    var printProfileTextBtn = backdrop.querySelector("[data-print-profile-text]");
    if (printProfileTextBtn) {
      printProfileTextBtn.onclick = function () { printPatientProfileTextOnly(patient, profile, visits); };
    }

    // ---------- تقرير طبي (إنشاء/تعديل/طباعة/حذف) ----------
    var newMedicalReportBtn = backdrop.querySelector("[data-new-medical-report]");
    if (newMedicalReportBtn) {
      newMedicalReportBtn.onclick = function () { openMedicalReportFormModal(patient, null, reloadModal); };
    }
    backdrop.querySelectorAll("[data-edit-medical-report]").forEach(function (btn) {
      btn.onclick = function () {
        var r = reports.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-medical-report"); })[0];
        if (r) openMedicalReportFormModal(patient, r, reloadModal);
      };
    });
    backdrop.querySelectorAll("[data-print-medical-report]").forEach(function (btn) {
      btn.onclick = function () {
        var r = reports.filter(function (x) { return String(x.id) === btn.getAttribute("data-print-medical-report"); })[0];
        if (r) printMedicalReport(patient, r);
      };
    });
    backdrop.querySelectorAll("[data-pdf-medical-report]").forEach(function (btn) {
      btn.onclick = function () {
        var MR = window.SSMPDMedicalReport, r = reports.filter(function (x) { return String(x.id) === btn.getAttribute("data-pdf-medical-report"); })[0];
        if (!r || !MR) return;
        if (!MR.canPrint(MR.cachedCtx(), r)) { T.show(say("التقرير مستني اعتماد — الـ PDF بعد ما الطبيب صاحب التقرير أو المدير أو السوبر أدمن يعتمده", "التقرير بانتظار الاعتماد. يتاح ملف PDF بعد أن يعتمده الطبيب صاحب التقرير أو المدير أو السوبر أدمن"), "error"); return; }
        MR.pdfClick(btn, patient, r);
      };
    });
    backdrop.querySelectorAll("[data-del-medical-report]").forEach(function (btn) {
      btn.onclick = function () {
        if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف التقرير الطبي ده؟", "هل تريد حذف هذا التقرير الطبي؟"))) return;
        return window.SSMPDDb.deleteMedicalReport(btn.getAttribute("data-del-medical-report"), btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذف التقرير", "حُذف التقرير"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });

    // ---------- تقييم تجربة المريض (إنشاء بس — استبيان تكراري لكل زيارة) ----------
    var newExperienceRatingBtn = backdrop.querySelector("[data-new-experience-rating]");
    if (newExperienceRatingBtn) {
      newExperienceRatingBtn.onclick = function () { openExperienceRatingFormModal(patient, reloadModal); };
    }

    // ---------- روشتة (إنشاء/تعديل/طباعة/حذف) ----------
    var newPrescriptionBtn = backdrop.querySelector("[data-new-prescription]");
    if (newPrescriptionBtn) {
      newPrescriptionBtn.onclick = function () { openPrescriptionFormModal(patient, null, reloadModal); };
    }
    backdrop.querySelectorAll("[data-edit-prescription]").forEach(function (btn) {
      btn.onclick = function () {
        var r = prescriptions.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-prescription"); })[0];
        if (r) openPrescriptionFormModal(patient, r, reloadModal);
      };
    });
    backdrop.querySelectorAll("[data-rx-adherence]").forEach(function (btn) {
      btn.onclick = function () { openRxAdherence(patient, btn.getAttribute("data-rx-adherence"), reloadModal); };
    });
    backdrop.querySelectorAll("[data-print-prescription]").forEach(function (btn) {
      btn.onclick = function () {
        var r = prescriptions.filter(function (x) { return String(x.id) === btn.getAttribute("data-print-prescription"); })[0];
        if (r) printPrescription(patient, r);
      };
    });
    backdrop.querySelectorAll("[data-del-prescription]").forEach(function (btn) {
      btn.onclick = function () {
        if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف الروشتة دي؟", "هل تريد حذف هذه الروشتة؟"))) return;
        return window.SSMPDDb.deletePrescription(btn.getAttribute("data-del-prescription"), btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذفت الروشتة", "حُذفت الروشتة"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });

    // ---------- طلب تحاليل (إنشاء/تعديل/طباعة/حذف) ----------
    var newLabRequestBtn = backdrop.querySelector("[data-new-lab-request]");
    if (newLabRequestBtn) {
      newLabRequestBtn.onclick = function () { openLabRequestFormModal(patient, null, reloadModal); };
    }
    backdrop.querySelectorAll("[data-edit-lab-request]").forEach(function (btn) {
      btn.onclick = function () {
        var r = labRequests.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-lab-request"); })[0];
        if (r) openLabRequestFormModal(patient, r, reloadModal);
      };
    });
    backdrop.querySelectorAll("[data-print-lab-request]").forEach(function (btn) {
      btn.onclick = function () {
        var r = labRequests.filter(function (x) { return String(x.id) === btn.getAttribute("data-print-lab-request"); })[0];
        if (r) printLabRequest(patient, r);
      };
    });
    backdrop.querySelectorAll("[data-del-lab-request]").forEach(function (btn) {
      btn.onclick = function () {
        if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف طلب التحاليل ده؟", "هل تريد حذف طلب التحاليل هذا؟"))) return;
        return window.SSMPDDb.deleteLabRequest(btn.getAttribute("data-del-lab-request"), btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذف طلب التحاليل", "حُذف طلب التحاليل"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });

    // ---------- طلب أشعة (إنشاء/تعديل/طباعة/حذف) ----------
    var newRadiologyRequestBtn = backdrop.querySelector("[data-new-radiology-request]");
    if (newRadiologyRequestBtn) {
      newRadiologyRequestBtn.onclick = function () { openRadiologyRequestFormModal(patient, null, reloadModal); };
    }
    backdrop.querySelectorAll("[data-edit-radiology-request]").forEach(function (btn) {
      btn.onclick = function () {
        var r = radiologyRequests.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-radiology-request"); })[0];
        if (r) openRadiologyRequestFormModal(patient, r, reloadModal);
      };
    });
    backdrop.querySelectorAll("[data-print-radiology-request]").forEach(function (btn) {
      btn.onclick = function () {
        var r = radiologyRequests.filter(function (x) { return String(x.id) === btn.getAttribute("data-print-radiology-request"); })[0];
        if (r) printRadiologyRequest(patient, r);
      };
    });
    backdrop.querySelectorAll("[data-del-radiology-request]").forEach(function (btn) {
      btn.onclick = function () {
        if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف طلب الأشعة ده؟", "هل تريد حذف طلب الأشعة هذا؟"))) return;
        return window.SSMPDDb.deleteRadiologyRequest(btn.getAttribute("data-del-radiology-request"), btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذف طلب الأشعة", "حُذف طلب الأشعة"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });

    // ---------- Echocardiography Report (إنشاء/تعديل/طباعة/حذف) ----------
    var newEchoReportBtn = backdrop.querySelector("[data-new-echo-report]");
    if (newEchoReportBtn) {
      newEchoReportBtn.onclick = function () { openEchoReportFormModal(patient, null, reloadModal); };
    }
    backdrop.querySelectorAll("[data-edit-echo-report]").forEach(function (btn) {
      btn.onclick = function () {
        var r = echoReports.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-echo-report"); })[0];
        if (r) openEchoReportFormModal(patient, r, reloadModal);
      };
    });
    backdrop.querySelectorAll("[data-print-echo-report]").forEach(function (btn) {
      btn.onclick = function () {
        var r = echoReports.filter(function (x) { return String(x.id) === btn.getAttribute("data-print-echo-report"); })[0];
        if (r) printEchoReport(patient, r);
      };
    });
    backdrop.querySelectorAll("[data-del-echo-report]").forEach(function (btn) {
      btn.onclick = function () {
        if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف تقرير الـEcho ده؟", "هل تريد حذف تقرير Echo هذا؟"))) return;
        return window.SSMPDDb.deleteEchoReport(btn.getAttribute("data-del-echo-report"), btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذف التقرير", "حُذف التقرير"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });

    // ---------- تقرير أسنان (إنشاء/تعديل/طباعة/حذف) ----------
    var newDentalReportBtn = backdrop.querySelector("[data-new-dental-report]");
    if (newDentalReportBtn) {
      newDentalReportBtn.onclick = function () { openDentalReportFormModal(patient, null, reloadModal); };
    }
    backdrop.querySelectorAll("[data-edit-dental-report]").forEach(function (btn) {
      btn.onclick = function () {
        var r = dentalReports.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-dental-report"); })[0];
        if (r) openDentalReportFormModal(patient, r, reloadModal);
      };
    });
    backdrop.querySelectorAll("[data-print-dental-report]").forEach(function (btn) {
      btn.onclick = function () {
        var r = dentalReports.filter(function (x) { return String(x.id) === btn.getAttribute("data-print-dental-report"); })[0];
        if (r) printDentalReport(patient, r);
      };
    });
    backdrop.querySelectorAll("[data-del-dental-report]").forEach(function (btn) {
      btn.onclick = function () {
        if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف تقرير الأسنان ده؟", "هل تريد حذف تقرير الأسنان هذا؟"))) return;
        return window.SSMPDDb.deleteDentalReport(btn.getAttribute("data-del-dental-report"), btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذف التقرير", "حُذف التقرير"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });

    // ---------- تقرير علاج طبيعي (إنشاء/تعديل/طباعة/حذف) ----------
    var newPhysioReportBtn = backdrop.querySelector("[data-new-physio-report]");
    if (newPhysioReportBtn) {
      newPhysioReportBtn.onclick = function () { openPhysioReportFormModal(patient, null, reloadModal); };
    }
    backdrop.querySelectorAll("[data-edit-physio-report]").forEach(function (btn) {
      btn.onclick = function () {
        var r = physioReports.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-physio-report"); })[0];
        if (r) openPhysioReportFormModal(patient, r, reloadModal);
      };
    });
    backdrop.querySelectorAll("[data-print-physio-report]").forEach(function (btn) {
      btn.onclick = function () {
        var r = physioReports.filter(function (x) { return String(x.id) === btn.getAttribute("data-print-physio-report"); })[0];
        if (r) printPhysioReport(patient, r);
      };
    });
    backdrop.querySelectorAll("[data-del-physio-report]").forEach(function (btn) {
      btn.onclick = function () {
        if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف تقرير العلاج الطبيعي ده؟", "هل تريد حذف تقرير العلاج الطبيعي هذا؟"))) return;
        return window.SSMPDDb.deletePhysioReport(btn.getAttribute("data-del-physio-report"), btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذف التقرير", "حُذف التقرير"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });

    var newNutritionVisitBtn = backdrop.querySelector("[data-new-nutrition-visit]");
    if (newNutritionVisitBtn) {
      newNutritionVisitBtn.onclick = function () { openNutritionVisitFormModal(patient, null, reloadModal); };
    }
    var manageNutritionTemplatesBtn = backdrop.querySelector("[data-manage-nutrition-templates]");
    if (manageNutritionTemplatesBtn) {
      manageNutritionTemplatesBtn.onclick = function () { openNutritionTemplateManagerModal(); };
    }
    backdrop.querySelectorAll("[data-edit-nutrition-visit]").forEach(function (btn) {
      btn.onclick = function () {
        var r = nutritionVisits.filter(function (x) { return String(x.id) === btn.getAttribute("data-edit-nutrition-visit"); })[0];
        if (r) openNutritionVisitFormModal(patient, r, reloadModal);
      };
    });
    backdrop.querySelectorAll("[data-print-nutrition-visit]").forEach(function (btn) {
      btn.onclick = function () {
        var r = nutritionVisits.filter(function (x) { return String(x.id) === btn.getAttribute("data-print-nutrition-visit"); })[0];
        if (r) printNutritionVisit(patient, r);
      };
    });
    backdrop.querySelectorAll("[data-del-nutrition-visit]").forEach(function (btn) {
      btn.onclick = function () {
        if (!btn.dataset.ppDeleteApproved && !confirm(say("حذف زيارة التغذية دي؟", "هل تريد حذف زيارة التغذية هذه؟"))) return;
        return window.SSMPDDb.deleteNutritionVisit(btn.getAttribute("data-del-nutrition-visit"), btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذفت الزيارة", "حُذفت الزيارة"));
          reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });

    backdrop.querySelectorAll("[data-print-file]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-print-file");
        var f = files.filter(function (x) { return String(x.id) === fileId; })[0];
        if (f) printPatientFiles([f]);
      };
    });

    backdrop.querySelectorAll("[data-view-file]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-view-file");
        // فتح تاب جديد فوراً (قبل الـ fetch) عشان متتحجبش من مانع النوافذ المنبثقة
        var win = window.open("", "_blank");
        btn.disabled = true;
        window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
          var url = URL.createObjectURL(res.blob);
          if (win) win.location.href = url;
          else { var a = document.createElement("a"); a.href = url; a.target = "_blank"; a.click(); }
          btn.disabled = false;
          setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
        }).catch(function (e) {
          if (win) win.close();
          T.show("خطأ: " + sayErr(e), "error");
          btn.disabled = false;
        });
      };
    });

    backdrop.querySelectorAll("[data-dl]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-dl");
        btn.disabled = true;
        window.SSMPDDb.downloadPatientFile(fileId).then(function (res) {
          var url = URL.createObjectURL(res.blob);
          var a = document.createElement("a");
          a.href = url; a.download = res.filename;
          document.body.appendChild(a); a.click(); a.remove();
          setTimeout(function () { URL.revokeObjectURL(url); }, 4000);
          btn.disabled = false;
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); btn.disabled = false; });
      };
    });

    backdrop.querySelectorAll("[data-del-file]").forEach(function (btn) {
      btn.onclick = function () {
        var fileId = btn.getAttribute("data-del-file");
        if (!btn.dataset.ppDeleteApproved && !confirm("حذف المستند من ملف " + patient.full_name + "؟")) return;
        return window.SSMPDDb.deletePatientFile(fileId, btn.dataset.ppDeleteReason).then(function () {
          T.show(say("اتحذف الملف", "حُذف الملف")); return reloadModal();
        }).catch(function (e) { T.show("خطأ: " + sayErr(e), "error"); });
      };
    });
    if (window.SSMPDPatientUI) window.SSMPDPatientUI.mountPage(backdrop, container, {
      psychologyHidden:psychologyHidden, speechHidden:speechHidden, readOnly:readOnlyFile, patient:patient, profile:profile, files:files, visits:visits, reports:reports,
      speechProfile:speechProfile, speechSessions:speechSessions, psychologyProfile:psychologyProfile, psychologySessions:psychologySessions,
      echoReports:echoReports, dentalReports:dentalReports, physioReports:physioReports, nutritionVisits:nutritionVisits,
      prescriptions:prescriptions, labRequests:labRequests, radiologyRequests:radiologyRequests, failed:failed, reload:reloadModal
    });
    if (failedNames.length) {
      var note = document.createElement("div"), head = backdrop.querySelector(".modal-head");
      note.className = "section"; note.setAttribute("role", "alert"); note.dataset.fileFailed = "1";
      note.style.cssText = "margin-top:14px;padding:12px 14px;display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;";
      note.innerHTML = '<span><b style="color:var(--c-negative,#D0402A);">' + say('ما قدرناش نحمّل: ', 'تعذّر تحميل: ') + escapeHtml(failedNames.join("، ")) + '.</b> ' +
        say('ده مش معناه إن مفيش حاجة مسجّلة.', 'لا يعني ذلك أنه لا يوجد شيء مسجَّل.') + '</span><button type="button" class="btn sm" data-file-again>' + say('حاول تاني', 'حاول مرة أخرى') + '</button>';
      note.querySelector("[data-file-again]").onclick = function () { this.disabled = true; reloadModal(); };
      head.insertAdjacentElement("afterend", note);
    }

  }

  // بيستخدمها البحث الموحّد في الشريط العلوي (مرحلة ٦): بتحضّر شاشة "تصفح
  // وفلترة" بمصطلح البحث قبل أول رسم.
  function openSearch(term) {
    state.subTab = "browse";
    state.browseSearch = term;
  }

  window.SSMPDRenderPatients = {
    _cleanName: cleanPatientName,
    _phoneOwnerTag: phoneOwnerTag,
    // ICD-11 (2026-12-04): the diagnosis forms + their prints, for tests/icd11-diagnosis-dom.cjs
    clinicalForms: { prescription: openPrescriptionFormModal, labRequest: openLabRequestFormModal, radiologyRequest: openRadiologyRequestFormModal,
      printPrescription: printPrescription, printLabRequest: printLabRequest, printRadiologyRequest: printRadiologyRequest },
    // speed item 2 (2026-12-16): the dental / physio report forms, for tests/report-diagrams-webp-ui.cjs
    reportForms: { dental: openDentalReportFormModal, physio: openPhysioReportFormModal },
    specialistForms:{speechAssessment:openSpeechProfileFormModal,psychologyAssessment:openPsychologyProfileFormModal,speechSession:openSpeechSessionFormModal,psychologySession:openPsychologySessionFormModal},
    render: render, openSearch: openSearch, openCreate: function(onCreated) { openNewPatientModal(null,onCreated); },
    openPatientById: function (id) { openPatientModal(null, null, id); },
    // Owner 2026-11-17: «تعديل بيانات المريض» from the reception timeline menu, for any patient.
    openEditById: function (id, onSaved) {
      var c = window.SSMPDDb && window.SSMPDDb.client;
      if (!c || !id) { T.show(say("ملف المريض مش متاح", "ملف المريض غير متاح"), "error"); return; }
      Promise.resolve(c.from("patients").select("*").eq("id", id).single()).then(function (r) {
        if (r.error || !r.data) throw (r.error || new Error(say("ملف المريض مش متاح", "ملف المريض غير متاح")));
        openEditPatientModal(r.data, onSaved);
      }).catch(function (e) { T.show("تعذر فتح بيانات المريض: " + sayErr(e), "error"); });
    },
    openExperienceRatingFormModal: openExperienceRatingFormModal,
    experienceRatingAvg: experienceRatingAvg
  };
})();

