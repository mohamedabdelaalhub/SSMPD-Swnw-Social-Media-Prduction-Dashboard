/* SSMPD — لوحة تحكم السوبر أدمن: المستخدمون والصلاحيات */
(function () {
  "use strict";
  var R = window.SSMPDRoles;

  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  // fallback لو app_settings.physio_devices لسه مش محدّث على القاعدة — نفس القائمة
  // الافتراضية المستخدمة في render-patients.js
  var PHYSIO_DEVICES_DEFAULT = ["Cryo", "Tense", "RF", "Manual", "حجامة (Cupping)", "Recovery", "Laser", "Compression", "Ultra Sound", "Infra Red"];

  function renderBrandLogos(host) {
    var brands = { sono: 'سونو', dr_dina: 'د. دينا' };
    var variants = { primary: 'للخلفيات الفاتحة — النسخة الأولى', alternate: 'للخلفيات الغامقة — النسخة الثانية' };
    var slots = [];
    Object.keys(brands).forEach(function (brand) { Object.keys(variants).forEach(function (variant) { slots.push({brand: brand, variant: variant, key: brand + '-' + variant}); }); });
    host.innerHTML = '<h3>لوجوهات البراندات</h3><p>احفظ نسختين لكل براند. الموظف يختار بين نسختي براند المحتوى، ورفع الصور متاح للسوبر أدمن.</p>' +
      slots.map(function (slot) {
        var brand = slot.brand, key = slot.key, label = brands[brand] + " — " + variants[slot.variant];
        return '<div style="display:inline-block;vertical-align:top;width:280px;margin:8px;padding:14px;border:1px solid var(--c-border);border-radius:10px;">' +
          '<h4>' + label + '</h4><img id="brand-preview-' + key + '" alt="لوجو ' + label + '" style="display:none;width:200px;height:130px;object-fit:contain;background:#fff;">' +
          '<p id="brand-state-' + key + '">جاري تحميل اللوجو</p>' +
          '<input id="brand-file-' + key + '" type="file" accept="image/png,image/jpeg,image/webp">' +
          '<button class="btn sm" id="brand-save-' + key + '" disabled>حفظ لوجو ' + label + '</button></div>';
      }).join('');
    window.SSMPDDb.listBrandLogos().then(function (rows) {
      if (!host.isConnected) return;
      slots.forEach(function (slot) {
        var brand = slot.brand, key = slot.key, label = brands[brand] + " — " + variants[slot.variant];
        var current = rows.filter(function (r) { return r.brand === brand && (r.variant || 'primary') === slot.variant; })[0];
        var img = host.querySelector('#brand-preview-' + key);
        img.style.background = slot.variant === 'alternate' ? '#202633' : '#fff';
        var state = host.querySelector('#brand-state-' + key);
        var input = host.querySelector('#brand-file-' + key);
        var button = host.querySelector('#brand-save-' + key);
        state.textContent = current ? 'اللوجو محفوظ' : 'لم يُحفظ لوجو لهذا البراند بعد';
        if (current) window.SSMPDDb.getBrandLogoUrl(current.storage_path).then(function (url) {
          if (!input.files.length) { img.src = url; img.style.display = 'block'; }
        }).catch(function () { state.textContent = 'تعذر تحميل معاينة اللوجو'; });
        input.onchange = function () {
          var file = input.files[0];
          button.disabled = !file;
          if (file) {
            var preview = URL.createObjectURL(file);
            img.onload = function () { URL.revokeObjectURL(preview); };
            img.src = preview; img.style.display = 'block';
            state.textContent = 'راجع الصورة ثم احفظها لبراند ' + label;
          }
        };
        button.onclick = function () {
          var file = input.files[0];
          if (!file || !confirm('اعتماد هذه الصورة كلوجو براند ' + label + ' للإنتاج القادم؟')) return;
          button.disabled = true; input.disabled = true;
          window.SSMPDDb.uploadBrandLogo(brand, slot.variant, file).then(function () { renderBrandLogos(host); }).catch(function (e) {
            state.textContent = e.message; button.disabled = false; input.disabled = false;
          });
        };
      });
    }).catch(function (e) { host.textContent = 'تعذر تحميل إعدادات البراندات: ' + e.message; });
  }

  /* «مشرف النظام (اطّلاع فقط)» (owner-approved mockup 2026-12-18, screen 1): base role only — no extra roles; the owner's two switches
     (sup_money / sup_patients, server-guarded: only the owner can change them) + the two fixed lines (HR never, edit requests read-only). */
  function supervisorBox(a) {
    function sw(key, title, note) {
      return '<label style="display:flex;gap:6px;align-items:flex-start;margin:4px 0;white-space:normal;max-width:300px;"><input type="checkbox" data-sup-switch="' + a.id + '" data-sup-key="' + key + '" ' + (a[key] ? 'checked' : '') + '>' +
        '<span><b>' + title + '</b><small style="display:block;font-size:11px;color:var(--c-muted);">' + note + '</small></span></label>';
    }
    return '<div data-supervisor-box style="border:1px solid var(--c-border);border-radius:10px;padding:8px;margin:4px 0;max-width:320px;">' +
      '<div data-sup-entity="' + a.id + '" style="font-size:12px;margin-bottom:6px;white-space:normal;"><b>الكيان</b>: …</div>' +
      '<small data-supervisor-note style="display:block;font-size:11px;color:var(--c-muted);white-space:normal;">يطّلع على شاشات الاستقبال والحجوزات والخزينة وطلبات التعديل كما يراها الموظفون، ويتدرّب في وضع التجربة، ولا يستطيع الحفظ أو التعديل أو التحصيل أو الاعتماد على البيانات الحقيقية.</small>' +
      '<small style="display:block;font-size:11px;color:var(--c-muted);white-space:normal;margin:4px 0;">🔒 هذا الدور لا يُجمع مع أي دور آخر، ولا يمكن منحه صلاحيات إضافية.</small>' +
      sw('sup_money', 'يرى الأرقام المالية', 'الخزينة وكشف الحساب والسندات لكيانه فقط.') +
      sw('sup_patients', 'يرى بيانات المرضى', 'عند الإيقاف تظهر أرقام الملفات والزيارات فقط، دون الأسماء والهواتف ومحتوى الملفات.') +
      '<div style="font-size:11px;margin:4px 0;white-space:normal;"><b>الموارد البشرية والرواتب</b> — غير متاح لهذا الدور.</div>' +
      '<div style="font-size:11px;margin:4px 0;white-space:normal;"><b>طلبات التعديل</b> — اطّلاع فقط: يرى جميع الطلبات وحالاتها، ويرسل طلباته الخاصة فقط.</div></div>';
  }

  function render(container) {
    container.innerHTML = "<div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";
    Promise.all([
      window.SSMPDDb.listAdmins(),
      window.SSMPDDb.getAppSettings().catch(function () { return null; })
    ]).then(function (res) {
      var admins = res[0], appSettings = res[1];
      var myId = window.SSMPDAuth.currentAdmin.id;
      var activeSupers = admins.filter(function (a) { return a.role === "super_admin" && a.active; });

      var html = '<h2 style="margin-bottom:16px;">المستخدمون والصلاحيات</h2>';
      html += '<div id="admin-design-budget" style="margin-bottom:16px;"></div>';
      html += '<div id="admin-claude-controls" style="margin-bottom:16px;"></div>';
      html += '<div class="section" id="admin-add-user"><h3>إضافة مستخدم جديد</h3>' +
        '<div style="display:flex;gap:8px;flex-wrap:wrap;">' +
        "<input id=\"new-email\" placeholder=\"البريد الإلكتروني\" data-i18n-placeholder=\"%D8%A7%D9%84%D8%A8%D8%B1%D9%8A%D8%AF%20%D8%A7%D9%84%D8%A5%D9%84%D9%83%D8%AA%D8%B1%D9%88%D9%86%D9%8A\" data-i18n-placeholder=\"%D8%A7%D9%84%D8%A8%D8%B1%D9%8A%D8%AF%20%D8%A7%D9%84%D8%A5%D9%84%D9%83%D8%AA%D8%B1%D9%88%D9%86%D9%8A\" style=\"flex:1;min-width:200px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);\">" +
        "<input id=\"new-name\" placeholder=\"الاسم\" data-i18n-placeholder=\"%D8%A7%D9%84%D8%A7%D8%B3%D9%85\" data-i18n-placeholder=\"%D8%A7%D9%84%D8%A7%D8%B3%D9%85\" style=\"flex:1;min-width:150px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);\">" +
        '<select id="new-role" style="padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
        Object.keys(R.ALL).filter(function (k) { return (R.EXTRA_ONLY || []).indexOf(k) === -1 && k !== "system_supervisor"; }).map(function (k) { return '<option value="' + k + '">' + R.label(k) + '</option>'; }).join("") +
        "</select><button class=\"btn\" id=\"add-admin-btn\"> <!--ssmpd-i18n:%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->إضافة</button></div>" +
        '<p style="font-size:11px;color:var(--c-muted);margin-top:8px;">هو اللي هيفتح رابط اللوحة ويعمل "حساب جديد" بنفس البريد ده وينشئ كلمة سره — إنت مش بتحط له كلمة سر.</p></div>';

      html += '<div class="section" id="admin-users"><h3>كل المستخدمين (' + admins.length + ')</h3>' +
        "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</th><th>البريد</th><th>الدور الأساسي</th><th>أدوار إضافية</th><th> <!--ssmpd-i18n:%D8%A3%D8%B1%D8%B4%D9%8A%D9%81%20%D8%A7%D9%84%D9%85%D8%B1%D8%B6%D9%89-->أرشيف المرضى</th><th>اعتماد ملفات المرضى</th><th>معاينة الأرشيف فقط</th><th>أرشيف — استقبال</th><th>تحقق هوية المرضى</th><th>حذف الليدز</th><th>حذف زيارات التغذية</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th></th></tr></thead><tbody>";

      admins.forEach(function (a) {
        var lastSuper = a.role === "super_admin" && a.active && activeSupers.length === 1;
        var extraRoles = a.extra_roles || [];
        var hasHeadNursingRole = a.role==="head_nursing" || extraRoles.indexOf("head_nursing")!==-1;
        var hasPsychologyRole = a.role==="psychology_specialist" || extraRoles.indexOf("psychology_specialist")!==-1;
        html += '<tr><td>' + escapeHtml(a.name || "—") + '</td><td>' + escapeHtml(a.email) + '</td>' +
          '<td><select data-role="' + a.id + '" ' + (lastSuper ? "disabled" : "") + '>' +
          Object.keys(R.ALL).filter(function (k) { return (R.EXTRA_ONLY || []).indexOf(k) === -1 || k === a.role; }).map(function (k) {
            return '<option value="' + k + '" ' + (k === a.role ? "selected" : "") + '>' + R.label(k) + '</option>';
          }).join("") + '</select>'+(hasPsychologyRole?'<p>الدور يتيح النفسية والتخاطب وتعديل السلوك. يمكنك إضافة أدوار وصلاحيات أخرى لهذا الحساب.</p>':'')+(hasHeadNursingRole?'<p>رئيس التمريض يراجع ملفات المرضى المرفوعة ويعتمدها أو يرفضها. أضفه كدور إضافي للاحتفاظ بصلاحيات الحساب الحالية.</p>':'')+'</td>' +
          '<td>'+[['has_hr_access','إدارة الموارد البشرية'],['has_price_lists_access','إدارة لوائح الأسعار'],['can_approve_doctor_payouts','اعتماد صرف حسابات الأطباء']].map(function(x){return '<label style="display:block"><input type="checkbox" data-workforce-grant="'+a.id+'" data-workforce-key="'+x[0]+'" '+((a[x[0]]||a.role==='super_admin'||a.role==='general_manager'||extraRoles.indexOf('super_admin')!==-1||extraRoles.indexOf('general_manager')!==-1)?'checked':'')+' '+((a.role==='super_admin'||a.role==='general_manager'||extraRoles.indexOf('super_admin')!==-1||extraRoles.indexOf('general_manager')!==-1)?'disabled':'')+'> '+x[1]+'</label>';}).join('') + (a.role === "system_supervisor" ? supervisorBox(a) : '') + Object.keys(R.ALL).filter(function (k) { return k !== a.role && k !== "system_supervisor" && a.role !== "system_supervisor"; }).map(function (k) {
            return '<label style="display:inline-flex;align-items:center;gap:3px;font-size:11px;margin-inline-end:8px;white-space:nowrap;">' +
              '<input type="checkbox" data-extra-role="' + a.id + '" data-extra-role-value="' + k + '" ' + (extraRoles.indexOf(k) !== -1 ? "checked" : "") + '>' + R.label(k) + '</label>' + (k === "treasury_officer" ? '<small data-treasury-officer-note style="display:block;font-size:11px;color:var(--c-muted);margin-bottom:4px;max-width:260px;white-space:normal;">تتيح مراجعة ورديات تحصيل الاستقبال المغلقة وإلغاءات الوصول التي نفّذها موظفون آخرون. لا تشمل الخزينة الرئيسية ولا خزينة الحسابات ولا ورديات المستخدم نفسه ولا الاعتماد أو الرفض.</small>' : '') + (k === "comments_replier" ? '<small data-comments-replier-note style="display:block;font-size:11px;color:var(--c-muted);margin-bottom:4px;max-width:260px;white-space:normal;">تتيح للمستخدم قراءة التعليقات والرسائل على صفحات السوشيال ميديا والرد عليها فقط. لا تفتح له باقي أقسام المحتوى (الجدولة والإنتاج والنشر والإعدادات والتشغيل التلقائي).</small>' : '');
          }).join("") + '</td>' +
          '<td style="text-align:center;"><input type="checkbox" data-archive="' + a.id + '" ' + (a.has_archive_access ? "checked" : "") + '></td>' +
          '<td style="text-align:center;"><input type="checkbox" data-archive-review="' + a.id + '" ' + ((a.has_archive_review_access || hasHeadNursingRole || (a.role==="super_admin" || extraRoles.indexOf("super_admin")!==-1)) ? "checked" : "") + ' '+((hasHeadNursingRole || (a.role==="super_admin" || extraRoles.indexOf("super_admin")!==-1))?'disabled':'')+'>' + ((hasHeadNursingRole || (a.role==="super_admin" || extraRoles.indexOf("super_admin")!==-1))?'<small>متاحة من الدور</small>':'')+'</td>' +
          '<td style="text-align:center;"><input type="checkbox" data-archive-view-only="' + a.id + '" ' + (a.has_archive_view_only ? "checked" : "") + '></td>' +
          '<td style="text-align:center;"><input type="checkbox" data-archive-reception="' + a.id + '" ' + (a.has_archive_reception_access ? "checked" : "") + ' aria-label="أرشيف — استقبال"></td>' +
          '<td style="text-align:center;"><input type="checkbox" data-verification-access="' + a.id + '" ' + (a.has_verification_management_access ? "checked" : "") + '></td>' +
          '<td style="text-align:center;"><input type="checkbox" data-delete-leads="' + a.id + '" ' + (a.can_delete_leads ? "checked" : "") + '></td>' +
          '<td style="text-align:center;"><input type="checkbox" data-delete-nutrition-visits="' + a.id + '" ' + (a.can_delete_nutrition_visits ? "checked" : "") + '></td>' +
          '<td>' + (a.user_id ? '<span class="status-pill approved">مفعّل</span>' : '<span class="status-pill draft">بانتظار إنشاء الحساب</span>') + '</td>' +
          '<td>' +
          ((a.role==='accountant'||a.role==='financial_manager'||extraRoles.indexOf('accountant')!==-1||extraRoles.indexOf('financial_manager')!==-1)?'<button class="btn ghost sm" data-finance-permissions="'+a.id+'">صلاحيات الأقسام</button> ':'') +
          '<button class="btn ghost sm" data-supply-permissions="'+a.id+'">طلب المستلزمات</button> '+
          '<button class="btn ghost sm" data-toggle="' + a.id + '" ' + (lastSuper ? "disabled" : "") + '>' + (a.active ? "إيقاف" : "تفعيل") + '</button> ' +
          '<button class="btn ghost sm" data-set-pass="' + a.id + '" ' + (a.user_id ? "" : "disabled") + "> <!--ssmpd-i18n:%D8%AA%D8%BA%D9%8A%D9%8A%D8%B1%20%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1-->تغيير كلمة السر</button> " +
          '<button class="btn danger sm" data-del="' + a.id + '" ' + (lastSuper || a.id === myId ? "disabled" : "") + "> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" +
          '</td></tr>';
      });
      html += '</tbody></table>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-top:8px;">"الدور الأساسي" بيتحكم في الشاشة الافتراضية وبادچ الدور. "أدوار إضافية" بتضيف صلاحيات دور تاني للمستخدم نفسه من غير ما تغيّر دوره الأساسي — مثلاً موظف خدمة عملاء تحب يبقى ليه كمان صلاحية الاستقبال أو إدارة المحتوى.</p>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-top:4px;">"أرشيف المرضى" صلاحية منفصلة عن الرول — أي مستخدم مفعّلة عنده بيقدر يوصل لتاب أرشيف المرضى مهما كان روله.</p>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-top:4px;">"أرشيف — استقبال" للاستقبال وخدمة العملاء: بيشوف ملف المريض كله، ويعدّل البيانات الأساسية، ويرفع البطاقة والتأمين بس. مايقدرش يمسح أي حاجة ولا يعدّل أي حاجة طبية، وكل فتح وتعديل ورفع بيتسجّل.</p>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-top:4px;">"معاينة الأرشيف فقط" لمين محتاج يتصفح ملفات المرضى بس (مثال: طبيب سونو) — بيقدر يشوف ويفتح الملفات، من غير رفع أو حذف أو مراجعة.</p>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-top:4px;">"تحقق هوية المرضى" صلاحية حساسة لمراجعة المستندات الرسمية واعتماد/رفض/إلغاء وصول بوابة المريض.</p>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-top:4px;">"حذف الليدز" صلاحية حذف نهائي لأي ليد من موديول إدارة الليدز — متاحة تلقائياً للسوبر أدمن، وممكن تتفعّل لأي مستخدم تاني هنا.</p><p style="font-size:11px;color:var(--c-muted);margin-top:4px;">"حذف زيارات التغذية" صلاحية حساسة: الحذف متاح للسوبر أدمن أو لمن تفعّل له هذا الخيار فقط.</p></div>';

      html += '<div class="section" id="admin-alerts"><h3>إعدادات التنبيهات (SLA)</h3>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-bottom:8px;">بعد كام ساعة تظهر تنبيهات "متأخر" في إدارة المحتوى وداشبورد الليدز والنظرة العامة — قابلة للتعديل بدل ما تكون ثابتة في الكود.</p>' +
        '<div style="display:flex;gap:10px;flex-wrap:wrap;align-items:flex-end;">' +
        '<div class="field" style="margin:0;"><label>مواد المحتوى (ساعة)</label><input type="number" min="1" id="sla-content-hours" value="' + ((appSettings && appSettings.content_sla_hours) || 48) + '" style="width:100px;"></div>' +
        '<div class="field" style="margin:0;"><label>ليدز جديدة من غير رد (ساعة)</label><input type="number" min="1" id="sla-leads-hours" value="' + ((appSettings && appSettings.leads_sla_hours) || 24) + '" style="width:100px;"></div>' +
        "<button class=\"btn sm\" id=\"sla-save-btn\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div></div>";

      html += '<div class="section" id="admin-autoschedule"><h3>الجدولة التلقائية لتاب النشر</h3>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-bottom:8px;">لو مفعّلة: أي مادة توصل "جاهزة للنشر" وليها صفحة ومنصات محددة بتتجدول تلقائيًا بعد فترة السماح دي، في أفضل وقت تفاعل معروف للصفحة (من تحليل الأداء). مفيش حاجة بتتنشر فورًا — بس تجدولة، زي بالظبط لو حد ضغط زرار "جدولة" بنفسه.</p>' +
        '<div style="display:flex;gap:10px;flex-wrap:wrap;align-items:center;">' +
        '<label style="display:inline-flex;align-items:center;gap:6px;font-weight:600;"><input type="checkbox" id="autosch-enabled"' + (appSettings && appSettings.auto_schedule_enabled ? ' checked' : '') + '> شغّالة</label>' +
        '<div class="field" style="margin:0;"><label>فترة السماح قبل الجدولة (دقيقة)</label><input type="number" min="5" id="autosch-grace" value="' + ((appSettings && appSettings.auto_schedule_grace_minutes) || 60) + '" style="width:100px;"></div>' +
        "<button class=\"btn sm\" id=\"autosch-save-btn\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div></div>";

      var physioDevices = (appSettings && appSettings.physio_devices && appSettings.physio_devices.length) ? appSettings.physio_devices : PHYSIO_DEVICES_DEFAULT;
      html += '<div class="section" id="admin-physio"><h3>أجهزة العلاج الطبيعي</h3>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-bottom:8px;">الأجهزة دي بتظهر كخانات اختيار في جلسات "تقرير علاج طبيعي" لأي مريض، وفي طباعة التقرير — إضافة/حذف جهاز هنا بيتحدّث في كل مكان تلقائياً.</p>' +
        '<div id="physio-devices-list" style="display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px;">' +
        physioDevices.map(function (d, i) {
          return '<span style="display:inline-flex;align-items:center;gap:6px;background:var(--c-bg-soft,#f2f2f2);border:1px solid var(--c-border);border-radius:16px;padding:4px 10px;font-size:12px;">' +
            escapeHtml(d) + '<button type="button" class="btn-link" data-remove-device="' + i + '" style="color:var(--c-danger,#D0402A);">×</button></span>';
        }).join("") + '</div>' +
        '<div style="display:flex;gap:8px;">' +
        '<input id="new-physio-device" placeholder="اسم الجهاز الجديد" style="flex:1;min-width:150px;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);">' +
        "<button class=\"btn ghost sm\" id=\"add-physio-device-btn\"> <!--ssmpd-i18n:%2B%20%D8%A5%D8%B6%D8%A7%D9%81%D8%A9-->+ إضافة</button>" +
        "<button class=\"btn sm\" id=\"physio-devices-save-btn\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button></div></div>";

      html += '<div class="section" id="admin-performance"><h3>أداء الموظفين</h3>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-bottom:8px;">ملخص إنتاجية كل موظف في موديول المحتوى (إنشاء/تصميم/نشر) في مكان واحد — بدل ما تتجمع يدوياً من شاشات متفرقة.</p>' +
        '<button class="btn ghost sm" id="perf-load-btn">تحميل تقرير الأداء</button>' +
        '<div id="perf-report-box" style="margin-top:12px;"></div></div>';

      html += '<div class="section" id="admin-usage"><h3>تقرير الاستخدام</h3>' +
        '<p style="font-size:11px;color:var(--c-muted);margin-bottom:8px;">كل مرة حد بيفتح الداشبورد بيتسجّل كجلسة (وقت الدخول/الخروج والمدة)، وكل عملية رفع/إنشاء مهمة (تصميم، مادة محتوى، مستند مريض، تقرير مؤشرات/إعلانات، إكسيل ليدز، فاتورة حجز) بتتسجّل باسمها في سجل الأنشطة.</p>' +
        '<button class="btn ghost sm" id="usage-load-btn">تحميل تقرير الاستخدام</button>' +
        '<div id="usage-report-box" style="margin-top:12px;"></div></div>';

      html += '<div class="section" id="brand-logo-settings"></div>';
      html += '<div class="section" id="admin-legal-docs"></div>';
      if (window.SSMPDRenderReports && window.SSMPDRoles && typeof window.SSMPDRoles.hasRole === 'function' && window.SSMPDRoles.hasRole(window.SSMPDAuth.currentAdmin, 'super_admin')) html += '<div class="section" id="admin-report-access"></div>';if (window.SSMPDRenderReports && window.SSMPDRenderReports.mountTargets && window.SSMPDRoles && typeof window.SSMPDRoles.hasRole === 'function' && window.SSMPDRoles.hasRole(window.SSMPDAuth.currentAdmin, 'super_admin')) html += '<div class="section" id="admin-report-targets"></div>';
      container.innerHTML = html;
      if(window.SSMPDAdminUsersBranches)window.SSMPDAdminUsersBranches.mount(container);
      if(window.SSMPDDesignBudget)window.SSMPDDesignBudget.mount(container.querySelector('#admin-design-budget'));
      if(window.SSMPDClaudeControls)window.SSMPDClaudeControls.mount(container.querySelector('#admin-claude-controls'));
      renderBrandLogos(container.querySelector('#brand-logo-settings'));
      if(window.SSMPDLegalDocs)window.SSMPDLegalDocs.mount(container.querySelector('#admin-legal-docs'));
      if(window.SSMPDRenderReports&&container.querySelector('#admin-report-access'))window.SSMPDRenderReports.mountAccess(container.querySelector('#admin-report-access'));if(window.SSMPDRenderReports&&window.SSMPDRenderReports.mountTargets&&container.querySelector('#admin-report-targets'))window.SSMPDRenderReports.mountTargets(container.querySelector('#admin-report-targets'));

      container.querySelectorAll('[data-supply-permissions]').forEach(function(b){b.onclick=function(){var a=admins.find(function(x){return x.id===b.dataset.supplyPermissions;});if(a)window.SSMPDSupplyRequests.openPermissions(a);};});
      container.querySelectorAll('[data-finance-permissions]').forEach(function(button){button.onclick=function(){var admin=admins.find(function(a){return a.id===button.dataset.financePermissions;});if(admin)window.SSMPDFinancePermissions.open(admin);};});
      document.getElementById("add-admin-btn").onclick = function () {
        var email = document.getElementById("new-email").value.trim();
        var name = document.getElementById("new-name").value.trim();
        var role = document.getElementById("new-role").value;
        if (!email) { alert("اكتب البريد"); return; }
        window.SSMPDDb.inviteAdmin(email, name, role).then(function () {
          render(container);
        }).catch(function (e) { alert("خطأ: " + e.message); });
      };

      container.querySelectorAll("[data-role]").forEach(function (sel) {
        sel.onchange = function () {
          /* «مشرف النظام»: one entity for each supervisor (owner 2026-12-29), chosen in its own window; the server gives both in one step */
          if (sel.value === "system_supervisor") { var one = admins.filter(function (x) { return x.id === sel.getAttribute("data-role"); })[0];
            window.SSMPDLazy.script('assets/js/system-supervisor-entity.js?v=h-da0825885ab4').then(function () { return window.SSMPDSupervisorEntity.pick(one); }).catch(function (e) { alert("خطأ: " + e.message); }).then(function () { render(container); }); return; }
          window.SSMPDDb.updateAdmin(sel.getAttribute("data-role"), { role: sel.value }).then(function(){render(container);}).catch(function (e) { alert("خطأ: " + e.message); render(container); });
        };
      });
      container.querySelectorAll("[data-extra-role]").forEach(function (cb) {
        cb.onchange = function () {
          var adminId = cb.getAttribute("data-extra-role");
          var role = cb.getAttribute("data-extra-role-value");
          var action = cb.checked
            ? window.SSMPDDb.addAdminExtraRole(adminId, role, myId)
            : window.SSMPDDb.removeAdminExtraRole(adminId, role);
          action.then(function () { render(container); }, function (e) { alert("خطأ: " + e.message); render(container); });
        };
      });
      container.querySelectorAll("[data-archive]").forEach(function (cb) {
        cb.onchange = function () {
          window.SSMPDDb.updateAdmin(cb.getAttribute("data-archive"), { has_archive_access: cb.checked })
            .catch(function (e) { alert("خطأ: " + e.message); render(container); });
        };
      });
      if (container.querySelector('[data-sup-entity]') && window.SSMPDLazy) window.SSMPDLazy.script('assets/js/system-supervisor-entity.js?v=h-da0825885ab4').then(function () { window.SSMPDSupervisorEntity.fill(container, admins, function () { render(container); }); }).catch(function () {});
      container.querySelectorAll('[data-sup-switch]').forEach(function(cb){cb.onchange=function(){var patch={};patch[cb.dataset.supKey]=cb.checked;cb.disabled=true;window.SSMPDDb.updateAdmin(cb.dataset.supSwitch,patch).then(function(){render(container);}).catch(function(err){alert('تعذر حفظ المفتاح: '+err.message);render(container);});};});
      container.querySelectorAll('[data-workforce-grant]').forEach(function(cb){cb.onchange=function(){var patch={};patch[cb.dataset.workforceKey]=cb.checked;cb.disabled=true;window.SSMPDDb.updateAdmin(cb.dataset.workforceGrant,patch).then(function(){render(container);}).catch(function(err){alert(err.message);render(container);});};});
      container.querySelectorAll("[data-archive-review]").forEach(function(cb){cb.onchange=function(){
        var desired=cb.checked;cb.disabled=true;
        window.SSMPDDb.updateAdmin(cb.getAttribute("data-archive-review"),{has_archive_review_access:desired}).then(function(){render(container);}).catch(function(e){alert("تعذر حفظ صلاحية الاعتماد: "+e.message);render(container);});
      };});
      container.querySelectorAll("[data-archive-view-only]").forEach(function (cb) {
        cb.onchange = function () {
          window.SSMPDDb.updateAdmin(cb.getAttribute("data-archive-view-only"), { has_archive_view_only: cb.checked })
            .catch(function (e) { alert("خطأ: " + e.message); render(container); });
        };
      });
      // Owner 2026-11-19: reception / customer service archive scope (view file, edit basic data, upload ID/insurance; no delete, no medical edits)
      container.querySelectorAll("[data-archive-reception]").forEach(function (cb) {
        cb.onchange = function () {
          window.SSMPDDb.updateAdmin(cb.getAttribute("data-archive-reception"), { has_archive_reception_access: cb.checked })
            .catch(function (e) { alert("خطأ: " + e.message); render(container); });
        };
      });
      container.querySelectorAll("[data-verification-access]").forEach(function (cb) {
        cb.onchange = function () {
          window.SSMPDDb.updateAdmin(cb.getAttribute("data-verification-access"), { has_verification_management_access: cb.checked })
            .catch(function (e) { alert("خطأ: " + e.message); render(container); });
        };
      });
      container.querySelectorAll("[data-delete-leads]").forEach(function (cb) {
        cb.onchange = function () {
          window.SSMPDDb.updateAdmin(cb.getAttribute("data-delete-leads"), { can_delete_leads: cb.checked })
            .catch(function (e) { alert("خطأ: " + e.message); render(container); });
        };
      });
      container.querySelectorAll("[data-delete-nutrition-visits]").forEach(function (cb) {
        cb.onchange = function () {
          window.SSMPDDb.updateAdmin(cb.getAttribute("data-delete-nutrition-visits"), { can_delete_nutrition_visits: cb.checked })
            .catch(function (e) { alert("خطأ: " + e.message); render(container); });
        };
      });
      container.querySelectorAll("[data-toggle]").forEach(function (btn) {
        btn.onclick = function () {
          var id = btn.getAttribute("data-toggle");
          var row = admins.filter(function (a) { return a.id === id; })[0];
          window.SSMPDDb.updateAdmin(id, { active: !row.active }).then(function () { render(container); })
            .catch(function (e) { alert("خطأ: " + e.message); });
        };
      });
      container.querySelectorAll("[data-set-pass]").forEach(function (btn) {
        btn.onclick = function () {
          var id = btn.getAttribute("data-set-pass");
          var row = admins.filter(function (a) { return a.id === id; })[0];
          openSetPasswordModal(row);
        };
      });
      container.querySelectorAll("[data-del]").forEach(function (btn) {
        btn.onclick = function () {
          if (!confirm("متأكد من حذف هذا المستخدم نهائياً؟")) return;
          window.SSMPDDb.deleteAdmin(btn.getAttribute("data-del")).then(function () { render(container); })
            .catch(function (e) {
              var msg = e && e.message ? e.message : "";
              if (msg.indexOf("foreign key") !== -1 || msg.indexOf("violates") !== -1 || (e && e.code === "23503")) {
                alert("متقدرش تمسح المستخدم ده نهائياً — ليه سجلات مرتبطة بيه (مواد محتوى/تعليقات/ملفات مرضى/ليدز... إلخ) لازم تتشال أو تتنقل الأول. استخدم زرار \"إيقاف\" بدل الحذف — بيمنعه من الدخول من غير ما يمسح تاريخه.");
              } else {
                alert("خطأ: " + msg);
              }
            });
        };
      });
      var autoschSaveBtn = document.getElementById("autosch-save-btn");
      if (autoschSaveBtn) {
        autoschSaveBtn.onclick = function () {
          var enabled = document.getElementById("autosch-enabled").checked;
          var grace = parseInt(document.getElementById("autosch-grace").value, 10);
          if (!grace || grace < 5) { alert("اكتب عدد دقايق صحيح (٥ على الأقل)."); return; }
          autoschSaveBtn.disabled = true; autoschSaveBtn.textContent = "بيحفظ…";
          window.SSMPDDb.updateAppSettings({ auto_schedule_enabled: enabled, auto_schedule_grace_minutes: grace, updated_by: myId })
            .then(function () { window.SSMPDToast.show("اتحفظ"); })
            .catch(function (e) { alert("خطأ: " + e.message); })
            .then(function () { autoschSaveBtn.disabled = false; autoschSaveBtn.textContent = "حفظ"; });
        };
      }
      var slaSaveBtn = document.getElementById("sla-save-btn");
      if (slaSaveBtn) {
        slaSaveBtn.onclick = function () {
          var c = parseInt(document.getElementById("sla-content-hours").value, 10);
          var l = parseInt(document.getElementById("sla-leads-hours").value, 10);
          if (!c || c < 1 || !l || l < 1) { alert("اكتب عدد ساعات صحيح لكل خانة."); return; }
          slaSaveBtn.disabled = true; slaSaveBtn.textContent = "بيحفظ…";
          window.SSMPDDb.updateAppSettings({ content_sla_hours: c, leads_sla_hours: l, updated_by: myId })
            .then(function () { window.SSMPDToast.show("اتحفظ"); })
            .catch(function (e) { alert("خطأ: " + e.message); })
            .then(function () { slaSaveBtn.disabled = false; slaSaveBtn.textContent = "حفظ"; });
        };
      }

      var deviceListState = physioDevices.slice();
      var deviceChipsBox = document.getElementById("physio-devices-list");
      function renderDeviceChips() {
        deviceChipsBox.innerHTML = deviceListState.map(function (d, i) {
          return '<span style="display:inline-flex;align-items:center;gap:6px;background:var(--c-bg-soft,#f2f2f2);border:1px solid var(--c-border);border-radius:16px;padding:4px 10px;font-size:12px;">' +
            escapeHtml(d) + '<button type="button" class="btn-link" data-remove-device="' + i + '" style="color:var(--c-danger,#D0402A);">×</button></span>';
        }).join("");
        deviceChipsBox.querySelectorAll("[data-remove-device]").forEach(function (btn) {
          btn.onclick = function () {
            deviceListState.splice(parseInt(btn.getAttribute("data-remove-device"), 10), 1);
            renderDeviceChips();
          };
        });
      }
      renderDeviceChips();
      document.getElementById("add-physio-device-btn").onclick = function () {
        var input = document.getElementById("new-physio-device");
        var val = input.value.trim();
        if (!val) return;
        if (deviceListState.indexOf(val) !== -1) { alert("الجهاز ده موجود بالفعل في القائمة."); return; }
        deviceListState.push(val);
        input.value = "";
        renderDeviceChips();
      };
      var devicesSaveBtn = document.getElementById("physio-devices-save-btn");
      devicesSaveBtn.onclick = function () {
        if (!deviceListState.length) { alert("لازم يفضل جهاز واحد على الأقل في القائمة."); return; }
        devicesSaveBtn.disabled = true; devicesSaveBtn.textContent = "بيحفظ…";
        window.SSMPDDb.updateAppSettings({ physio_devices: deviceListState, updated_by: myId })
          .then(function () { window.SSMPDToast.show("اتحفظت قائمة الأجهزة"); })
          .catch(function (e) { alert("خطأ: " + e.message); })
          .then(function () { devicesSaveBtn.disabled = false; devicesSaveBtn.textContent = "حفظ"; });
      };

      var perfBtn = document.getElementById("perf-load-btn");
      if (perfBtn) {
        perfBtn.onclick = function () {
          perfBtn.disabled = true;
          perfBtn.textContent = "بيحمّل…";
          var box = document.getElementById("perf-report-box");
          window.SSMPDDb.listContentItems().then(function (items) {
            var rows = computePerformanceRows(items || [], admins);
            box.innerHTML = '<div style="text-align:left;margin-bottom:6px;"><button class="btn ghost sm" id="perf-export-xlsx">⬇ تصدير Excel</button></div>' +
              renderPerformanceReportHtml(rows);
            var exBtn = document.getElementById("perf-export-xlsx");
            if (exBtn) exBtn.onclick = function () { exportPerformanceExcel(rows); };
          }).catch(function (e) {
            box.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>';
          }).then(function () { perfBtn.disabled = false; perfBtn.textContent = "تحميل تقرير الأداء"; });
        };
      }
      var usageBtn = document.getElementById("usage-load-btn");
      if (usageBtn) {
        usageBtn.onclick = function () {
          usageBtn.disabled = true;
          usageBtn.textContent = "بيحمّل…";
          var box = document.getElementById("usage-report-box");
          Promise.all([window.SSMPDDb.listLoginSessions(200), window.SSMPDDb.listUsageActivity(200)])
            .then(function (results) {
              box.innerHTML = renderUsageReportHtml(results[0] || [], results[1] || [], admins);
            })
            .catch(function (e) { box.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>'; })
            .then(function () { usageBtn.disabled = false; usageBtn.textContent = "تحميل تقرير الاستخدام"; });
        };
      }
      if(window.SSMPDAdminWorkspace)window.SSMPDAdminWorkspace.mount(container,admins);
    }).catch(function (e) {
      container.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>';
    });
  }

  function fmtDateTime(iso) {
    if (!iso) return "—";
    var d = new Date(iso);
    return d.toLocaleDateString("ar-EG-u-nu-latn") + " " + d.toLocaleTimeString("ar-EG-u-nu-latn", { hour: "2-digit", minute: "2-digit" });
  }

  function fmtDurationMins(startIso, endIso) {
    if (!startIso || !endIso) return "—";
    var mins = Math.round((new Date(endIso) - new Date(startIso)) / 60000);
    if (mins < 1) return "أقل من دقيقة";
    if (mins < 60) return mins + " دقيقة";
    return Math.floor(mins / 60) + " س " + (mins % 60) + " د";
  }

  // لوحة نشاط الفريق: ملخص ذكي فوق السجلات الخام — الأكثر نشاطاً، مين مبيدخلش
  // من فترة، ومتوسط وقت الجلسة لكل مستخدم. بيتحسب من نفس البيانات المُحمّلة
  // بالفعل (200 آخر جلسة/نشاط) — من غير أي نداء إضافي للسيرفر.
  function sessionDurationMins(s) {
    var end = s.logout_at || s.last_seen_at;
    if (!s.login_at || !end) return 0;
    var mins = (new Date(end) - new Date(s.login_at)) / 60000;
    return mins > 0 ? mins : 0;
  }

  function fmtMinsPlain(mins) {
    mins = Math.round(mins);
    if (mins < 1) return "أقل من دقيقة";
    if (mins < 60) return mins + " دقيقة";
    return Math.floor(mins / 60) + " س " + (mins % 60) + " د";
  }

  function renderUsageSummaryHtml(admins, sessions, activity) {
    var byAdmin = {};
    (admins || []).forEach(function (a) {
      byAdmin[a.id] = { admin: a, sessionsCount: 0, totalMins: 0, activityCount: 0, lastLoginAt: null };
    });
    sessions.forEach(function (s) {
      var row = byAdmin[s.admin_id];
      if (!row) return;
      row.sessionsCount++;
      row.totalMins += sessionDurationMins(s);
      if (!row.lastLoginAt || new Date(s.login_at) > new Date(row.lastLoginAt)) row.lastLoginAt = s.login_at;
    });
    activity.forEach(function (a) {
      var row = byAdmin[a.admin_id];
      if (row) row.activityCount++;
    });

    var rows = Object.keys(byAdmin).map(function (id) { return byAdmin[id]; })
      .filter(function (r) { return r.admin.active; });

    var mostActive = rows.slice().sort(function (a, b) { return b.totalMins - a.totalMins; }).filter(function (r) { return r.totalMins > 0; }).slice(0, 5);
    var neverLoggedIn = rows.filter(function (r) { return !r.lastLoginAt; });

    var html = '<h4 style="margin-bottom:8px;">لوحة نشاط الفريق</h4>';
    html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B3%D8%AA%D8%AE%D8%AF%D9%85-->المستخدم</th><th>عدد الجلسات</th><th>إجمالي وقت الاستخدام</th><th>متوسط الجلسة</th><th>عدد الأنشطة</th><th>آخر دخول</th></tr></thead><tbody>";
    if (!mostActive.length) {
      html += '<tr><td colspan="6" style="color:var(--c-muted);">مفيش بيانات كفاية للترتيب — حمّل التقرير الأول.</td></tr>';
    } else {
      mostActive.forEach(function (r) {
        var avg = r.sessionsCount ? r.totalMins / r.sessionsCount : 0;
        html += '<tr><td>' + escapeHtml(r.admin.name || r.admin.email) + '</td>' +
          '<td>' + r.sessionsCount + '</td>' +
          '<td>' + fmtMinsPlain(r.totalMins) + '</td>' +
          '<td>' + fmtMinsPlain(avg) + '</td>' +
          '<td>' + r.activityCount + '</td>' +
          '<td>' + fmtDateTime(r.lastLoginAt) + '</td></tr>';
      });
    }
    html += '</tbody></table>';

    if (neverLoggedIn.length) {
      html += '<p style="font-size:12px;color:var(--c-muted);margin-top:10px;">مستخدمين مفعّلين بس مسجّلش أي جلسة (ضمن آخر ٢٠٠ جلسة): ' +
        neverLoggedIn.map(function (r) { return escapeHtml(r.admin.name || r.admin.email); }).join("، ") + '</p>';
    }
    return html;
  }

  function renderUsageReportHtml(sessions, activity, admins) {
    var html = renderUsageSummaryHtml(admins || [], sessions, activity);
    html += '<h4 style="margin:16px 0 8px;">سجل الجلسات (' + sessions.length + ')</h4>' +
      "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B3%D8%AA%D8%AE%D8%AF%D9%85-->المستخدم</th><th>وقت الدخول</th><th>وقت الخروج</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AF%D8%A9-->المدة</th></tr></thead><tbody>";
    if (!sessions.length) {
      html += '<tr><td colspan="4" style="color:var(--c-muted);">مفيش جلسات مسجّلة.</td></tr>';
    } else {
      sessions.forEach(function (s) {
        var endRef = s.logout_at || s.last_seen_at;
        html += '<tr><td>' + escapeHtml((s.admins && s.admins.name) || "—") + '</td>' +
          '<td>' + fmtDateTime(s.login_at) + '</td>' +
          '<td>' + (s.logout_at ? fmtDateTime(s.logout_at) : '<span style="color:var(--c-muted);">جلسة مفتوحة</span>') + '</td>' +
          '<td>' + fmtDurationMins(s.login_at, endRef) + '</td></tr>';
      });
    }
    html += '</tbody></table>';

    html += '<h4 style="margin:16px 0 8px;">سجل الأنشطة المهمة (' + activity.length + ')</h4>' +
      "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%B3%D8%AA%D8%AE%D8%AF%D9%85-->المستخدم</th><th>النشاط</th><th>اسم التقرير/الملف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%88%D9%82%D8%AA-->الوقت</th></tr></thead><tbody>";
    if (!activity.length) {
      html += '<tr><td colspan="4" style="color:var(--c-muted);">مفيش أنشطة مسجّلة.</td></tr>';
    } else {
      activity.forEach(function (a) {
        html += '<tr><td>' + escapeHtml((a.admins && a.admins.name) || "—") + '</td>' +
          '<td>' + escapeHtml(a.action_type) + '</td>' +
          '<td>' + escapeHtml(a.report_name || "—") + '</td>' +
          '<td>' + fmtDateTime(a.created_at) + '</td></tr>';
      });
    }
    html += '</tbody></table>';
    return html;
  }

  // تقرير أداء موحّد — بيتحسب في المتصفح من نفس مصفوفة content_items اللي
  // بتتحمّل مرة واحدة عند الضغط على الزرار (نداء واحد للسيرفر بس، زي نمط
  // تقرير الاستخدام). بيغطي موديول المحتوى (إنشاء/تصميم/نشر) — موديول
  // الليدز عنده داشبورد دخل/أداء منفصل بالفعل (تاب "داشبورد الإدارة").
  function computePerformanceRows(items, admins) {
    var byAdmin = {};
    (admins || []).forEach(function (a) {
      if (!a.active) return;
      byAdmin[a.id] = { admin: a, created: 0, designed: 0, published: 0 };
    });
    items.forEach(function (it) {
      if (it.created_by && byAdmin[it.created_by]) byAdmin[it.created_by].created++;
      if (it.assigned_designer && byAdmin[it.assigned_designer] && it.design_received_at) byAdmin[it.assigned_designer].designed++;
      if (it.published_by && byAdmin[it.published_by]) byAdmin[it.published_by].published++;
    });

    return Object.keys(byAdmin).map(function (id) { return byAdmin[id]; })
      .filter(function (r) { return r.created || r.designed || r.published; })
      .sort(function (a, b) { return (b.created + b.designed + b.published) - (a.created + a.designed + a.published); });
  }

  // تصدير تقرير الأداء الموحّد كملف Excel — بيستخدم مكتبة SheetJS المُحمّلة
  // بالفعل في index.html لموديول الليدز، من غير أي مكتبة/نداء إضافي.
  function exportPerformanceExcel(rows) {
    /* item 17: Excel library on demand — load it, then run this again */
    if (typeof XLSX === "undefined" && window.SSMPDXlsx) { window.SSMPDXlsx.ready().then(function () { exportPerformanceExcel(rows); }, function (e) { alert(e.message); }); return; }
    if (typeof XLSX === "undefined") { alert("مكتبة الإكسيل لسه مش متحمّلة — جرب ريفريش للصفحة."); return; }
    var aoa = [["الموظف", "مواد أنشأها", "مواد صممها (استلمها)", "مواد نشرها"]];
    rows.forEach(function (r) { aoa.push([r.admin.name || r.admin.email, r.created, r.designed, r.published]); });
    var wb = XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(wb, XLSX.utils.aoa_to_sheet(aoa), "أداء الموظفين");
    XLSX.writeFile(wb, "تقرير_أداء_الموظفين_" + new Date().toISOString().slice(0, 10) + ".xlsx");
  }

  function renderPerformanceReportHtml(rows) {
    var html = "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D9%88%D8%B8%D9%81-->الموظف</th><th>مواد أنشأها</th><th>مواد صممها (استلمها)</th><th>مواد نشرها</th></tr></thead><tbody>";
    if (!rows.length) {
      html += '<tr><td colspan="4" style="color:var(--c-muted);">مفيش بيانات كفاية.</td></tr>';
    } else {
      rows.forEach(function (r) {
        html += '<tr><td>' + escapeHtml(r.admin.name || r.admin.email) + '</td>' +
          '<td>' + r.created + '</td><td>' + r.designed + '</td><td>' + r.published + '</td></tr>';
      });
    }
    html += '</tbody></table>' +
      '<p style="font-size:11px;color:var(--c-muted);margin-top:8px;">مؤشرات موديول الليدز (الدخل/الحجوزات حسب الموظف) موجودة في تاب "داشبورد الإدارة" داخل موديول إدارة الليدز.</p>';
    return html;
  }

  // مودال السوبر أدمن لتغيير كلمة سر مستخدم تاني مباشرة (بدون معرفة كلمة سره
  // القديمة) — عن طريق admin-set-password Edge Function (service role).
  function openSetPasswordModal(admin) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal" style="max-width:420px;">' +
      '<div class="modal-head"><h3>تغيير كلمة سر: ' + escapeHtml(admin.name || admin.email) + '</h3><button class="modal-close">×</button></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1%20%D8%A7%D9%84%D8%AC%D8%AF%D9%8A%D8%AF%D8%A9-->كلمة السر الجديدة</label><input id=\"sp-pass1\" type=\"password\" autocomplete=\"new-password\" autocapitalize=\"off\" autocorrect=\"off\" spellcheck=\"false\"></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%AA%D8%A3%D9%83%D9%8A%D8%AF%20%D9%83%D9%84%D9%85%D8%A9%20%D8%A7%D9%84%D8%B3%D8%B1-->تأكيد كلمة السر</label><input id=\"sp-pass2\" type=\"password\" autocomplete=\"new-password\" autocapitalize=\"off\" autocorrect=\"off\" spellcheck=\"false\"></div>" +
      "<button class=\"btn block\" id=\"sp-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button>" +
      '</div>';
    document.body.appendChild(backdrop);

    function close() { backdrop.remove(); }
    backdrop.querySelector(".modal-close").onclick = close;
    backdrop.addEventListener("click", function (e) { if (e.target === backdrop) close(); });

    backdrop.querySelector("#sp-save").onclick = function () {
      var p1 = document.getElementById("sp-pass1").value.trim();
      var p2 = document.getElementById("sp-pass2").value.trim();
      if (!p1 || p1.length < 6) { window.SSMPDToast.show("كلمة السر لازم تكون ٦ حروف/أرقام على الأقل", "error"); return; }
      if (p1 !== p2) { window.SSMPDToast.show("كلمة السر وتأكيدها مش متطابقين", "error"); return; }
      window.SSMPDDb.adminSetUserPassword(admin.id, p1).then(function () {
        window.SSMPDToast.show("اتغيّرت كلمة السر بنجاح");
        close();
      }).catch(function (e) { window.SSMPDToast.show("خطأ: " + e.message, "error"); });
    };
  }

  window.SSMPDRenderAdmin = { render: render };
})();






