/* SSMPD — تعريف مراحل سير العمل (مصدر واحد للحقيقة) */
(function () {
  "use strict";

  // ٨ مراحل Kanban بالترتيب — لا تُغيَّر المفاتيح (stage) لأنها مخزّنة في القاعدة
  var STAGES = [
    { key: "idea_selection",   label: "اختيار الفكرة" },
    { key: "initial_approval", label: "اعتماد أولي" },
    { key: "in_design",        label: "قيد التصميم" },
    { key: "final_approval",   label: "في الاعتماد النهائي" },
    { key: "needs_revision",   label: "مطلوب تعديل" },
    { key: "ready_to_publish", label: "جاهز للنشر" },
    { key: "scheduled",        label: "مجدولة للنشر" },
    { key: "published",        label: "تم النشر" }
  ];

  // حالة عرض المصمم (أيقونة) — مشتقة من stage + design_received_at + assigned_designer
  var DESIGN_STATUS = {
    pending:   { label: "في انتظار الاستلام",   pillClass: "draft" },
    received:  { label: "تم الاستلام",        pillClass: "received" },
    approval:  { label: "في الاعتماد",         pillClass: "approval" },
    revision:  { label: "مطلوب التعديل",       pillClass: "revision" },
    approved:  { label: "تم الاعتماد للنشر",    pillClass: "approved" }
  };

  // تمييز المحتوى بين الصفحتين — يحدده منشئ المحتوى، ويظهر لكل الأدوار في كل المراحل
  var BRANDS = {
    sono:    { label: "سونو" },
    dr_dina: { label: "د.دينا" },
    // مستشفى زمزم التخصصي — شبرا الخيمة (المالك 2026-12-10 «إدارة المحتوى عايزين نعمل حسابات زمزم»). مفيش نشر لحد ما صفحتها تتوصل.
    zamzam:  { label: "زمزم" }
  };

  // التخصص/القسم الطبي اللي المادة بتخص — اختياري، لأغراض تصنيف وإحصائيات
  // الداشبورد بس (مش جزء من سير عمل الاعتماد ولا بيأثر فيه)
  // كل تخصص له لون مميز خاص بيه (خلفية البادچ) — النص دايماً أبيض عشان
  // التباين يفضل واضح مهما كان لون التخصص (طلب المستخدم صراحة)
  var SPECIALTIES = {
    neurology:      { label: "المخ والأعصاب",        color: "#6A4FB6" },
    internal:       { label: "الباطنة",              color: "#0F369D" },
    orthopedics:    { label: "العظام",               color: "#8A6D3B" },
    surgery:        { label: "الجراحة",               color: "#D0402A" },
    dermatology:    { label: "الجلدية",               color: "#C2679A" },
    ent:            { label: "الأنف والأذن",           color: "#2E8B8B" },
    obgyn:          { label: "النساء والتوليد",        color: "#E0559C" },
    psychiatry:     { label: "النفسية والإدمان",       color: "#5C5C8A" },
    pediatrics:     { label: "الأطفال",               color: "#3AA6D9" },
    physio_nutrition: { label: "العلاج الطبيعي والتغذية", color: "var(--c-positive)" },
    oncology:       { label: "الأورام",               color: "#7A2E8A" },
    cardiology:     { label: "القلب",                 color: "#C0293A" },
    vascular:       { label: "الأوعية الدموية",        color: "#B23A5E" },
    dental:         { label: "الأسنان",               color: "#3E8FB0" },
    cosmetic_laser: { label: "التجميل والليزر",        color: "#B0779A" },
    emergency:      { label: "الطوارئ",               color: "#F15A22" },
    radiology:      { label: "أشعة",                  color: "#546E7A" },
    lab:            { label: "تحاليل",                color: "#4C6B3A" },
    nursing_services: { label: "خدمات التمريض",        color: "#1F8A70" },
    internal_services: { label: "خدمات داخل المركز",   color: "#4A5568" },
    speech_therapy: { label: "علاج النطق",             color: "#7A8B4A" }
  };

  // منصة النشر — تُختار عند النشر (زي ما يُختار البراند تاني في نفس اللحظة)
  var PLATFORMS = {
    facebook:  { label: "فيسبوك" },
    instagram: { label: "انستجرام" },
    tiktok:    { label: "تيكتوك" },
    youtube:   { label: "قناة يوتيوب" },
    website:   { label: "الموقع الإلكتروني" }
  };

  function stageLabel(key) {
    var s = STAGES.filter(function (x) { return x.key === key; })[0];
    return s ? s.label : key;
  }

  function stageIndex(key) {
    for (var i = 0; i < STAGES.length; i++) if (STAGES[i].key === key) return i;
    return -1;
  }

  // يحدد حالة الأيقونة في شاشة المصمم بناءً على stage + هل المصمم دوس "استلام" ولا لسه
  function designStatusFor(item) {
    switch (item.stage) {
      case "in_design": return item.design_received_at ? "received" : "pending";
      case "final_approval": return "approval";
      case "needs_revision": return "revision";
      case "ready_to_publish":
      case "published": return "approved";
      default: return "pending";
    }
  }

  // بادچ صغير يظهر جنب العنوان في كل الشاشات — فاضي لو المادة لسه بلا براند محدد
  function brandBadgeHtml(brand) {
    if (!brand || !BRANDS[brand]) return "";
    return '<span class="brand-badge ' + brand + '">' + window.SSMPDI18n.textHtml(BRANDS[brand].label) + "</span>";
  }

  // دروب داون اختيار البراند — بيُستخدم عند إنشاء المحتوى وعند إعادة الاختيار وقت النشر
  function brandSelectHtml(id, selected) {
    // الصفحات المسموحة حسب الفرع المختار فوق (content-branch-scope.js): زمزم ← زمزم بس، سونو ← سونو ود. دينا، كل الفروع ← الكل.
    // القيمة المحفوظة على المادة بتفضل ظاهرة دايماً حتى لو مش من صفحات الفرع ده.
    var CB = window.SSMPDContentBranch, allowed = CB && CB.brands ? CB.brands() : null;
    var keys = Object.keys(BRANDS).filter(function (k) { return !allowed || allowed.indexOf(k) >= 0 || k === selected; });
    if (keys.length === 1 && !selected) selected = keys[0];
    var opts = keys.map(function (k) {
      return '<option value="' + k + '"' + (selected === k ? " selected" : "") + '>' + window.SSMPDI18n.textHtml(BRANDS[k].label) + "</option>";
    }).join("");
    return '<select id="' + id + "\"><option value=\"\"> <!--ssmpd-i18n:%E2%80%94%20%D8%A7%D8%AE%D8%AA%D8%B1%20%E2%80%94-->— اختر —</option>" + opts + "</select>";
  }

  // بادچ صغير للتخصص — فاضي لو مفيش تخصص محدد
  function specialtyBadgeHtml(specialty) {
    if (!specialty || !SPECIALTIES[specialty]) return "";
    var color = SPECIALTIES[specialty].color || "#0F369D";
    return '<span class="brand-badge" style="background:' + color + ';color:#fff;">' + window.SSMPDI18n.textHtml(SPECIALTIES[specialty].label) + "</span>";
  }

  // دروب داون اختيار التخصص — اختياري (فيه "بدون تخصص")
  function specialtySelectHtml(id, selected) {
    var opts = Object.keys(SPECIALTIES).map(function (k) {
      return '<option value="' + k + '"' + (selected === k ? " selected" : "") + '>' + window.SSMPDI18n.textHtml(SPECIALTIES[k].label) + "</option>";
    }).join("");
    return '<select id="' + id + '"><option value="">— بدون تخصص —</option>' + opts + "</select>";
  }

  // دروب داون اختيار منصة النشر (اختيار واحد — قديم، فاضل للتوافق)
  function platformSelectHtml(id, selected) {
    var opts = Object.keys(PLATFORMS).map(function (k) {
      return '<option value="' + k + '"' + (selected === k ? " selected" : "") + '>' + window.SSMPDI18n.textHtml(PLATFORMS[k].label) + "</option>";
    }).join("");
    return '<select id="' + id + "\"><option value=\"\"> <!--ssmpd-i18n:%E2%80%94%20%D8%A7%D8%AE%D8%AA%D8%B1%20%E2%80%94-->— اختر —</option>" + opts + "</select>";
  }

  // تشيك بوكسات اختيار أكتر من منصة نشر مرة واحدة — بديل جديد لـplatformSelectHtml
  // selected: مصفوفة قيم (مثال: ["facebook","instagram"])
  function platformCheckboxesHtml(idPrefix, selected) {
    var sel = Array.isArray(selected) ? selected : (selected ? [selected] : []);
    return Object.keys(PLATFORMS).map(function (k) {
      var checked = sel.indexOf(k) !== -1 ? " checked" : "";
      return '<label style="display:inline-flex;align-items:center;gap:4px;margin-inline-end:10px;font-weight:400;">' +
        '<input type="checkbox" class="platform-cb" id="' + idPrefix + '-' + k + '" value="' + k + '"' + checked + '> ' +
        PLATFORMS[k].label + '</label>';
    }).join("");
  }

  // بيرجع مصفوفة المنصات المختارة من تشيك بوكسات platformCheckboxesHtml
  function readPlatformCheckboxes(idPrefix) {
    var out = [];
    Object.keys(PLATFORMS).forEach(function (k) {
      var el = document.getElementById(idPrefix + "-" + k);
      if (el && el.checked) out.push(k);
    });
    return out;
  }

  // تسمية عرض لمصفوفة/قيمة منصات — تستخدم في عرض الأرشيف بدل W.PLATFORMS[x] المباشرة
  function platformsLabel(platforms) {
    var arr = Array.isArray(platforms) ? platforms : (platforms ? [platforms] : []);
    if (!arr.length) return "—";
    return arr.map(function (k) { return PLATFORMS[k] ? PLATFORMS[k].label : k; }).join("، ");
  }

  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }
  function escapeAttr(s) {
    return escapeHtml(s).replace(/"/g, "&quot;");
  }

  // مين يقدر يعدّل المادة: السوبر أدمن والمدير العام دايماً، أو منشئ المادة نفسه
  function canEditItem(me, item) {
    if (!me || !item) return false;
    if (window.SSMPDRoles.hasAnyRole(me, ["super_admin", "general_manager"])) return true;
    return item.created_by === me.id;
  }

  // الحذف مقصور على السوبر أدمن والمدير العام (زي ما هو محدد في صلاحيات القاعدة RLS)
  function canDeleteItem(me) {
    return !!(me && window.SSMPDRoles.hasAnyRole(me, ["super_admin", "general_manager"]));
  }

  // زراير تعديل/حذف — بتظهر حسب صلاحية الشخص الحالي، تُستخدم في كل شاشات عرض المادة
  function itemActionsHtml(item, me) {
    var html = "";
    if (canEditItem(me, item)) html += '<button class="btn ghost sm" data-edit-item="' + item.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button> ";
    if (canEditItem(me, item) && window.SSMPDProofreading) html += '<button type="button" class="btn ghost sm" data-proofread-item>مراجعة لغوية</button> ';
    if (canDeleteItem(me)) html += '<button class="btn danger sm" data-delete-item="' + item.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>";
    return html;
  }

  // مودال تعديل عنوان/نص/صفحة المادة — بيتفتح فوق أي مودال تاني مفتوح
  function openEditContentModal(item, onSaved, options) {
    options=options||{};
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>تعديل المادة</h3>' +
      '<button class="modal-close">×</button></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%86%D9%88%D8%A7%D9%86-->العنوان</label><input id=\"ed-title\" value=\"" + escapeAttr(item.title) + '"></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%A7%D8%AF%D8%A9%20%D8%AF%D9%8A%20%D9%84%D8%B5%D9%81%D8%AD%D8%A9-->المادة دي لصفحة</label>" + brandSelectHtml("ed-brand", item.brand || "") + '</div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</label>" + specialtySelectHtml("ed-specialty", item.specialty || "") + '</div>' +
      '<div class="field"><label>نص المحتوى</label><textarea id="ed-body">' + escapeHtml(item.body || "") + '</textarea></div>' +
      '<details style="margin-top:12px;"><summary style="cursor:pointer;font-weight:700;">بيانات المحتوى / الفيديو</summary><div style="margin-top:10px;">' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%87%D8%AF%D9%81%20%D8%A7%D9%84%D8%A5%D8%B9%D9%84%D8%A7%D9%86%D9%8A-->الهدف الإعلاني</label>" + ciObjectiveSelectHtml("ed-objective", item.advertising_objective || "") + '</div>' +
      '<div class="field"><label>شكل المحتوى</label>' + ciFormatSelectHtml("ed-format", item.content_format || "") + '</div>' +
      '<div class="field"><label>الموضوع / الخدمة</label><input id="ed-topic" value="' + escapeAttr(item.topic_service || "") + '"></div>' +
      '<div class="field"><label>Hook</label><textarea id="ed-hook">' + escapeHtml(item.hook_text || "") + '</textarea></div>' +
      '<div class="field"><label>Angle</label><input id="ed-angle" value="' + escapeAttr(item.content_angle || "") + '"></div>' +
      '<div class="field"><label>سكريبت / Voice-over</label><textarea id="ed-script">' + escapeHtml(item.script_text || "") + '</textarea></div>' +
      '<div class="field"><label>كابشن النشر</label><textarea id="ed-caption">' + escapeHtml(item.caption_text || "") + '</textarea></div>' +
      '<div class="field"><label>نوع CTA</label><input id="ed-cta-type" value="' + escapeAttr(item.cta_type || "") + '"></div>' +
      '<div class="field"><label>نص CTA</label><input id="ed-cta-text" value="' + escapeAttr(item.cta_text || "") + '"></div>' +
      '<div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">' +
      '<div class="field"><label>أقل مدة (ث)</label><input id="ed-duration-min" type="number" min="0" step="1" value="' + escapeAttr(item.target_duration_min_seconds == null ? "" : item.target_duration_min_seconds) + '"></div>' +
      '<div class="field"><label>أقصى مدة (ث)</label><input id="ed-duration-max" type="number" min="0" step="1" value="' + escapeAttr(item.target_duration_max_seconds == null ? "" : item.target_duration_max_seconds) + '"></div>' +
      '</div>' +
      '<div class="field"><label>Video Template</label><input id="ed-video-template" value="' + escapeAttr(item.video_template || "") + '"></div>' +
      '<div class="field"><label>سبب الفرضية / Evidence note</label><textarea id="ed-hypothesis">' + escapeHtml(item.hypothesis_reason || "") + '</textarea></div>' +
      '</div></details>' +
      "<div style=\"text-align:left;margin-top:10px;\"><button class=\"btn\" id=\"ed-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8%20%D8%A7%D9%84%D8%AA%D8%B9%D8%AF%D9%8A%D9%84%D8%A7%D8%AA-->حفظ التعديلات</button></div></div>";
    document.body.appendChild(backdrop);
    backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
    backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };

    if(options.beforePublish){
      backdrop.querySelector('h3').textContent='تعديل قبل النشر';
      backdrop.querySelector('details').open=true;
      var message=document.createElement('p');message.textContent='حفظ التعديل يرجع المادة للاعتماد النهائي ويلغي الجدولة الحالية. بعد الاعتماد اختر النشر أو الجدولة من جديد.';
      backdrop.querySelector('.modal-head').after(message);
      if(item.design_file_url&&window.SSMPDDesignStudio&&window.SSMPDDesignFiles&&window.SSMPDDesignFiles.canEdit(Object.assign({},item,{stage:'final_approval'}))){var design=document.createElement('button');design.className='btn ghost';design.textContent='تعديل التصميم الحالي';design.onclick=function(){options.editDesign=true;document.getElementById('ed-save').click();};backdrop.querySelector('#ed-save').after(design);}
    }
    document.getElementById("ed-save").onclick = function () {
      var title = document.getElementById("ed-title").value.trim();
      var body = document.getElementById("ed-body").value.trim();
      var brand = document.getElementById("ed-brand").value;
      var specialty = document.getElementById("ed-specialty").value;
      var minEl = document.getElementById("ed-duration-min");
      var maxEl = document.getElementById("ed-duration-max");
      var durationMin = minEl && minEl.value !== "" ? parseInt(minEl.value, 10) : null;
      var durationMax = maxEl && maxEl.value !== "" ? parseInt(maxEl.value, 10) : null;
      if (durationMin != null && durationMax != null && durationMax < durationMin) {
        alert("أقصى مدة لازم تكون أكبر من أو تساوي أقل مدة");
        return;
      }
      if (!title) { alert("اكتب عنوان"); return; }
      if (!brand) { alert("اختر المادة دي لصفحة سونو ولا د.دينا"); return; }
      var save=options.save||window.SSMPDDb.updateContentItem.bind(window.SSMPDDb);
      var saveButton=backdrop.querySelector("#ed-save");if(saveButton.disabled)return;
      saveButton.disabled=true;
      save(item.id, {
        title: title,
        body: body,
        brand: brand,
        specialty: specialty || null,
        advertising_objective: document.getElementById("ed-objective").value || null,
        content_format: document.getElementById("ed-format").value || null,
        topic_service: document.getElementById("ed-topic").value.trim() || null,
        hook_text: document.getElementById("ed-hook").value.trim() || null,
        content_angle: document.getElementById("ed-angle").value.trim() || null,
        script_text: document.getElementById("ed-script").value.trim() || null,
        caption_text: document.getElementById("ed-caption").value.trim() || null,
        cta_type: document.getElementById("ed-cta-type").value.trim() || null,
        cta_text: document.getElementById("ed-cta-text").value.trim() || null,
        target_duration_min_seconds: isNaN(durationMin) ? null : durationMin,
        target_duration_max_seconds: isNaN(durationMax) ? null : durationMax,
        video_template: document.getElementById("ed-video-template").value.trim() || null,
        hypothesis_reason: document.getElementById("ed-hypothesis").value.trim() || null
      })
        .then(function (updated) {
          backdrop.remove();
          if (onSaved) onSaved(updated);
          if(options.editDesign&&window.SSMPDDesignStudio)window.SSMPDDesignStudio.open(updated);
        }).catch(function (e) { options.editDesign=false;alert("خطأ: " + e.message); }).finally(function(){saveButton.disabled=false;});
    };
  }

  function draftSubmissionHtml(item, me) {
    if (item.stage !== "idea_selection") return "";
    return '<p style="font-size:12px;color:var(--c-muted);">هذه مسودة لم تُرسل للاعتماد الأولي بعد.</p>' +
      (canEditItem(me, item) ? '<button type="button" class="btn" data-submit-draft>إرسال للاعتماد الأولي</button><p data-draft-feedback role="status"></p>' : '<p>بانتظار إرسال صاحب المادة أو الإدارة.</p>');
  }
  function wireDraftSubmission(container, item, onSubmitted) {
    var button = container.querySelector('[data-submit-draft]');
    if (!button) return;
    button.onclick = function () {
      if (button.disabled || item.stage !== 'idea_selection' || !canEditItem(window.SSMPDAuth.currentAdmin, item)) return;
      var feedback = container.querySelector('[data-draft-feedback]');
      if (!String(item.title || '').trim() || !String(item.body || '').trim()) {
        feedback.textContent = 'أكمل عنوان المادة ونص المحتوى من زر تعديل قبل الإرسال.'; return;
      }
      button.disabled = true; feedback.textContent = 'جاري الإرسال…';
      window.SSMPDDb.submitContentDraft(item.id).then(function (updated) {
        window.SSMPDDb.logActivity({content_id:item.id,actor_id:window.SSMPDAuth.currentAdmin.id,action:'إرسال للاعتماد الأولي',from_stage:'idea_selection',to_stage:'initial_approval'}).catch(function () {});
        if (onSubmitted) onSubmitted(updated);
      }).catch(function (error) {
        button.disabled = false; feedback.textContent = 'تعذر الإرسال: ' + error.message;
      });
    };
  }

  // حذف نهائي بعد تأكيد — الإجراء ده لا يمكن التراجع عنه
  function deleteContentItemWithConfirm(item, onDeleted) {
    if (!confirm('متأكد إنك عايز تحذف "' + item.title + '"؟ الإجراء ده نهائي ومش هيترجع.')) return;
    window.SSMPDDb.deleteContentItem(item.id).then(function () {
      if (onDeleted) onDeleted();
    }).catch(function (e) { alert("خطأ: " + e.message); });
  }

  // ربط زراير تعديل/حذف داخل أي مودال — استدعيها بعد إضافة المودال للصفحة
  function wireItemActions(backdrop, item, onChanged) {
    var proofBtn=backdrop.querySelector('[data-proofread-item]');
    if(proofBtn)proofBtn.onclick=async function(){
      if(proofBtn.disabled||!canEditItem(window.SSMPDAuth.currentAdmin,item))return;
      proofBtn.disabled=true;
      try{
        var updated=await window.SSMPDProofreading.correctExisting(item);
        if(updated){backdrop.remove();if(onChanged)onChanged(updated);if(window.SSMPDToast)window.SSMPDToast.show('تم حفظ التصحيحات على المادة','success');}
        else if(window.SSMPDToast)window.SSMPDToast.show('لم يتغير النص المحفوظ','info');
      }catch(e){if(e.message!=='تم الرجوع للمحتوى بدون حفظ.')alert(e.message);}
      finally{proofBtn.disabled=false;}
    };
    var editBtn = backdrop.querySelector("[data-edit-item]");
    if (editBtn) editBtn.onclick = function () {
      openEditContentModal(item, function (updated) {
        backdrop.remove();
        if (onChanged) onChanged(updated);
      });
    };
    var delBtn = backdrop.querySelector("[data-delete-item]");
    if (delBtn) delBtn.onclick = function () {
      deleteContentItemWithConfirm(item, function () {
        backdrop.remove();
        if (onChanged) onChanged(null);
      });
    };
  }

  // ---------- فتح المنشور المنشور على المنصة المناسبة ----------
  // بعد النشر التلقائي بنجمع أحدث روابط Facebook/Instagram من meta_publish_jobs.
  // لو المنصتين موجودين بنعرض اختيار، ولو مفيش روابط Meta بنرجع لـpublished_url القديم.
  function openPublishedPostOptions(item, onDetails) {
    if (!item || !item.id) return;
    window.SSMPDDb.listMetaPublishJobsForContent([item.id]).then(function (jobs) {
      var fb = null, ig = null;
      (jobs || []).forEach(function (j) {
        if (!fb && j.facebook_permalink) fb = j.facebook_permalink;
        if (!ig && j.instagram_permalink) ig = j.instagram_permalink;
      });

      var backdrop = document.createElement("div");
      backdrop.className = "modal-backdrop";

      var links = "";
      if (fb) {
        links += '<a class="btn" href="' + escapeAttr(fb) + '" target="_blank" rel="noopener noreferrer">فتح على Facebook ↗</a>';
      }
      if (ig) {
        links += '<a class="btn" href="' + escapeAttr(ig) + '" target="_blank" rel="noopener noreferrer">فتح على Instagram ↗</a>';
      }
      if (!fb && !ig && item.published_url) {
        links += '<a class="btn" href="' + escapeAttr(item.published_url) + '" target="_blank" rel="noopener noreferrer">فتح رابط المنشور ↗</a>';
      }
      if (!links) {
        links = '<div style="color:var(--c-muted);font-size:12px;">مفيش رابط منشور مسجل للمادة دي لسه.</div>';
      }

      backdrop.innerHTML = '<div class="modal" style="max-width:460px;">' +
        '<div class="modal-head"><h3>فتح المنشور</h3><button class="modal-close">×</button></div>' +
        '<p style="margin-top:0;font-weight:700;">' + escapeHtml(item.title || "") + '</p>' +
        '<div style="display:flex;gap:8px;flex-wrap:wrap;margin:12px 0;">' + links + '</div>' +
        (onDetails ? '<button class="btn ghost" data-open-content-details>فتح تفاصيل المادة</button>' : '') +
        '</div>';

      document.body.appendChild(backdrop);
      backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
      backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };
      var detailsBtn = backdrop.querySelector("[data-open-content-details]");
      if (detailsBtn) detailsBtn.onclick = function () {
        backdrop.remove();
        onDetails();
      };
    }).catch(function () {
      // fallback آمن لو استعلام jobs فشل لأي سبب
      if (item.published_url) {
        window.open(item.published_url, "_blank", "noopener");
      } else if (onDetails) {
        onDetails();
      }
    });
  }

  // ---------- ربط المحتوى بإعلانات Meta (قسم ٣٦) — يدوي بالكامل، مفيش auto-link ----------
  // نفس صلاحية RLS لجدول content_meta_links بالظبط (page_manager/approver/can_manage_all_content)
  function canManageMetaLinks(me) {
    return !!(me && (window.SSMPDRoles.hasAnyRole(me, ["page_manager", "approver", "super_admin", "general_manager"])));
  }

  function fmtMoneyW(n) { return window.SSMPDAdsMoneyHidden || n == null || isNaN(n) ? "—" : Number(n).toLocaleString("en-US", { maximumFractionDigits: 2 }) + " ج.م"; }
  function fmtNumW(n) { return n == null || isNaN(n) ? "—" : Number(n).toLocaleString("en-US", { maximumFractionDigits: 0 }); }

  // مكان الحجز في المودال — بيتملى async بعد ما المودال يتضاف للصفحة
  function metaLinksSectionHtml(item) {
    return "<div class=\"section\" style=\"margin-top:10px;\"><h4 style=\"font-size:13px;margin-bottom:8px;\"> <!--ssmpd-i18n:%D8%A3%D8%AF%D8%A7%D8%A1%20%D8%A5%D8%B9%D9%84%D8%A7%D9%86%D8%A7%D8%AA%20Meta-->أداء إعلانات Meta</h4>" +
      '<div id="meta-links-' + item.id + "\"><div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div></div></div>";
  }

  // بيتنادى بعد إضافة المودال للـDOM — بيحمّل الروابط الحالية ويرسم الملخص
  function wireMetaLinksSection(container, item, me) {
    var box = container.querySelector("#meta-links-" + item.id);
    if (!box) return;
    window.SSMPDDb.listContentMetaPerformance(item.id).then(function (rows) {
      renderMetaLinksBox(box, item, me, rows || []);
    }).catch(function (e) {
      box.innerHTML = '<p style="font-size:12px;color:var(--c-negative);">تعذّر تحميل روابط Meta: ' + escapeHtml(e.message || e) + '</p>';
    });
  }

  function renderMetaLinksBox(box, item, me, rows) {
    var canManage = canManageMetaLinks(me);
    var linkBtnHtml = canManage ? '<button class="btn ghost sm" data-link-meta-ad="' + item.id + "\"> <!--ssmpd-i18n:%D8%B1%D8%A8%D8%B7%20%D8%A5%D8%B9%D9%84%D8%A7%D9%86%20Meta-->ربط إعلان Meta</button>" : "";

    if (!rows.length) {
      box.innerHTML = "<p style=\"font-size:12px;color:var(--c-muted);\"> <!--ssmpd-i18n:%D9%85%D9%81%D9%8A%D8%B4%20%D8%A5%D8%B9%D9%84%D8%A7%D9%86%20Meta%20%D9%85%D8%B1%D8%AA%D8%A8%D8%B7%20%D8%A8%D8%A7%D9%84%D9%85%D8%A7%D8%AF%D8%A9%20%D8%AF%D9%8A.-->مفيش إعلان Meta مرتبط بالمادة دي.</p>" + linkBtnHtml;
      wireLinkButton(box, item, me);
      return;
    }

    // تجميع الروابط المحفوظة (content_meta_links) بمعرّفها — كل رابط ممكن يفنّح لأكتر من إعلان لو كان رابط مجموعة كرييتف
    var linksById = {};
    rows.forEach(function (r) {
      if (!linksById[r.link_id]) linksById[r.link_id] = { link_id: r.link_id, creative_group_id: r.creative_group_id, ads: [], linked_at: r.linked_at, confidence: r.confidence };
      if (r.meta_ad_id) linksById[r.link_id].ads.push(r);
    });

    // تجميع الأداء: dedup حسب meta_ad_id عشان إعلان اترتبط بيه مباشرة وبرضه جوه مجموعة كرييتف ما يتحسبش مرتين
    var uniqueAds = {};
    rows.forEach(function (r) { if (r.meta_ad_id && !uniqueAds[r.meta_ad_id]) uniqueAds[r.meta_ad_id] = r; });
    var adsList = Object.keys(uniqueAds).map(function (k) { return uniqueAds[k]; });

    var sum = function (k) { return adsList.reduce(function (s, r) { return s + (Number(r[k]) || 0); }, 0); };
    var spend = sum("spend"), msgConv = sum("msg_conv"), leads = sum("leads"), clicks = sum("clicks"), impressions = sum("impressions"), reach = sum("reach");
    var costPerMsg = msgConv ? spend / msgConv : null;
    var costPerLead = leads ? spend / leads : null;
    var ctrPct = impressions ? (clicks / impressions * 100) : null;
    var cpc = clicks ? spend / clicks : null;
    var statuses = {}; adsList.forEach(function (r) { if (r.status) statuses[r.status] = true; });
    var statusStr = Object.keys(statuses).join("، ") || "—";

    var html = '<div class="kpi-grid">' +
      "<div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D9%86%D9%81%D8%A7%D9%82-->الإنفاق</div><div class=\"value small\">" + fmtMoneyW(spend) + '</div></div>' +
      "<div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A7%D8%AA-->محادثات</div><div class=\"value small\">" + fmtNumW(msgConv) + '</div></div>' +
      "<div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D8%AA%D9%83%D9%84%D9%81%D8%A9%20%D8%A7%D9%84%D9%85%D8%AD%D8%A7%D8%AF%D8%AB%D8%A9-->تكلفة المحادثة</div><div class=\"value small\">" + (costPerMsg == null ? "—" : fmtMoneyW(costPerMsg)) + '</div></div>' +
      '<div class="kpi-card"><div class="label">Leads</div><div class="value small">' + fmtNumW(leads) + '</div></div>' +
      '<div class="kpi-card"><div class="label">CPL</div><div class="value small">' + (costPerLead == null ? "—" : fmtMoneyW(costPerLead)) + '</div></div>' +
      "<div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D8%A7%D9%84%D9%88%D8%B5%D9%88%D9%84-->الوصول</div><div class=\"value small\">" + fmtNumW(reach) + '</div></div>' +
      '<div class="kpi-card"><div class="label">CTR</div><div class="value small">' + (ctrPct == null ? "—" : ctrPct.toFixed(2) + "%") + '</div></div>' +
      '<div class="kpi-card"><div class="label">CPC</div><div class="value small">' + (cpc == null ? "—" : fmtMoneyW(cpc)) + '</div></div>' +
      "<div class=\"kpi-card\"><div class=\"label\"> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</div><div class=\"value small\">" + escapeHtml(statusStr) + '</div></div>' +
      '</div>';

    if (adsList.length > 1) {
      html += "<div style=\"max-height:200px;overflow:auto;margin-top:8px;\"><table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D8%B9%D9%84%D8%A7%D9%86-->الإعلان</th><th>مجموعة الكرييتف</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D9%86%D9%81%D8%A7%D9%82-->الإنفاق</th><th>Leads</th></tr></thead><tbody>" +
        adsList.map(function (r) {
          return '<tr><td style="font-size:11px;">' + escapeHtml(r.ad_name) + '</td><td style="font-size:11px;">' + escapeHtml(r.creative_group_id) + '</td>' +
            '<td>' + escapeHtml(r.status) + '</td><td>' + fmtMoneyW(r.spend) + '</td><td>' + fmtNumW(r.leads) + '</td></tr>';
        }).join("") + '</tbody></table></div>';
    }

    html += '<div style="margin-top:8px;">' + Object.keys(linksById).map(function (k) {
      var l = linksById[k];
      var desc = l.ads.length && !l.creative_group_id ? "إعلان: " + escapeHtml(l.ads[0].ad_name)
        : l.creative_group_id ? "مجموعة كرييتف: " + escapeHtml(l.creative_group_id) + " (" + l.ads.length + " إعلان)"
        : "رابط";
      return '<span style="display:inline-flex;align-items:center;gap:6px;font-size:11px;background:var(--c-card);border:1px solid var(--c-border);border-radius:8px;padding:3px 8px;margin:2px;">' +
        desc + (canManage ? ' <button class="btn ghost sm" data-unlink-meta="' + l.link_id + '" style="padding:1px 6px;">فك الربط</button>' : '') + '</span>';
    }).join("") + '</div>';

    html += '<div style="margin-top:8px;">' + linkBtnHtml + '</div>';
    box.innerHTML = html;
    wireLinkButton(box, item, me);
    box.querySelectorAll("[data-unlink-meta]").forEach(function (btn) {
      btn.onclick = function () {
        if (!confirm("فك ربط الإعلان ده عن المادة؟")) return;
        window.SSMPDDb.deleteContentMetaLink(btn.getAttribute("data-unlink-meta")).then(function () {
          wireMetaLinksSection(box.parentElement, item, me);
        }).catch(function (e) { alert("خطأ: " + e.message); });
      };
    });
  }

  function wireLinkButton(box, item, me) {
    var btn = box.querySelector("[data-link-meta-ad]");
    if (btn) btn.onclick = function () {
      openLinkMetaAdModal(item, me, function () { wireMetaLinksSection(box.parentElement, item, me); });
    };
  }

  // مودال البحث عن إعلان Meta وربطه — اختيار يدوي صريح دايمًا، مفيش auto-match
  function openLinkMetaAdModal(item, me, onLinked) {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>ربط إعلان Meta بـ«' + escapeHtml(item.title) + '»</h3>' +
      '<button class="modal-close">×</button></div>' +
      '<input id="lma-search" placeholder="دوّر بالاسم / اسم الحملة / رقم الإعلان / مجموعة الكرييتف / التخصص" style="width:100%;padding:9px 12px;border-radius:10px;border:1px solid var(--c-border);margin-bottom:10px;">' +
      '<div id="lma-results" style="max-height:360px;overflow:auto;"><div class="loading">بيحمّل الإعلانات…</div></div></div>';
    document.body.appendChild(backdrop);
    backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
    backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };

    window.SSMPDDb.listMetaAdPerformance().then(function (ads) {
      var resultsBox = document.getElementById("lma-results");
      function renderResults(term) {
        term = (term || "").toLowerCase();
        var filtered = !term ? ads : ads.filter(function (a) {
          return [a.ad_name, a.campaign_name, a.platform_ad_id, a.creative_group_id, a.specialty].some(function (v) {
            return v && String(v).toLowerCase().indexOf(term) !== -1;
          });
        });
        if (!filtered.length) { resultsBox.innerHTML = '<p style="font-size:12px;color:var(--c-muted);">مفيش نتائج.</p>'; return; }
        resultsBox.innerHTML = "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D8%B9%D9%84%D8%A7%D9%86-->الإعلان</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D9%85%D9%84%D8%A9-->الحملة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A5%D9%86%D9%81%D8%A7%D9%82-->الإنفاق</th><th></th></tr></thead><tbody>" +
          filtered.slice(0, 100).map(function (a) {
            return '<tr><td style="font-size:11px;">' + escapeHtml(a.ad_name) + '<div style="color:var(--c-muted);font-size:10px;">' + escapeHtml(a.platform_ad_id) + ' — ' + escapeHtml(a.creative_group_id) + '</div></td>' +
              '<td style="font-size:11px;">' + escapeHtml(a.campaign_name) + '</td><td>' + escapeHtml(a.specialty) + '</td>' +
              '<td>' + escapeHtml(a.status) + '</td><td>' + fmtMoneyW(a.spend) + '</td>' +
              '<td><button class="btn ghost sm" data-pick-ad="' + a.ad_id + '">ربط هذا الإعلان</button>' +
              (a.creative_group_id ? ' <button class="btn ghost sm" data-pick-group="' + escapeAttr(a.creative_group_id) + '">ربط كل المجموعة</button>' : '') + '</td></tr>';
          }).join("") + '</tbody></table>';
        resultsBox.querySelectorAll("[data-pick-ad]").forEach(function (btn) {
          btn.onclick = function () { doLink({ content_id: item.id, meta_ad_id: btn.getAttribute("data-pick-ad"), linked_by: me.id }); };
        });
        resultsBox.querySelectorAll("[data-pick-group]").forEach(function (btn) {
          btn.onclick = function () { doLink({ content_id: item.id, creative_group_id: btn.getAttribute("data-pick-group"), linked_by: me.id }); };
        });
      }
      function doLink(row) {
        window.SSMPDDb.createContentMetaLink(row).then(function () {
          backdrop.remove();
          if (onLinked) onLinked();
        }).catch(function (e) {
          if (e && e.code === "23505") alert("الإعلان/المجموعة دي مرتبطة بالفعل بالمادة دي.");
          else alert("خطأ: " + e.message);
        });
      }
      renderResults("");
      document.getElementById("lma-search").oninput = function (e) { renderResults(e.target.value); };
    }).catch(function (e) {
      document.getElementById("lma-results").innerHTML = '<p style="color:var(--c-negative);font-size:12px;">تعذّر تحميل الإعلانات: ' + escapeHtml(e.message || e) + '</p>';
    });
  }

  // ============================================================
  // Content Intelligence (قسم ٣٧) — بانل استشاري وقت إنشاء محتوى جديد.
  // بيقرا بس من vw_content_intelligence_patterns/content_meta_specialty_map/
  // vw_meta_ad_performance — مفيش أي تعديل على سلوك إنشاء المحتوى الحالي،
  // والبانل اختياري بالكامل (قابل للطي، ومفيش إجبار لاستخدامه).
  // ============================================================

  var CONTENT_OBJECTIVES = {
    messages:        { label: "رسائل واتساب/ماسنجر (Messages)", meta: "MESSAGES" },
    lead_generation: { label: "توليد ليدز (Lead Generation)",   meta: "LEAD_GENERATION" },
    engagement:      { label: "تفاعل (Engagement)",             meta: "OUTCOME_ENGAGEMENT" },
    reach:           { label: "وصول (Reach)",                   meta: "REACH" },
    sales:           { label: "مبيعات (Sales)",                 meta: "OUTCOME_SALES" },
    link_clicks:     { label: "زيارات رابط (Link Clicks)",      meta: "LINK_CLICKS" },
    page_likes:      { label: "إعجاب الصفحة (Page Likes)",      meta: "PAGE_LIKES" }
  };
  var CONTENT_FORMATS = {
    video:      { label: "فيديو",             meta: "Video" },
    image_post: { label: "بوست صورة/نص",       meta: "Existing post (Static image/text)" },
    link_post:  { label: "بوست رابط",          meta: "Existing post (Shared link)" },
    carousel:   { label: "كاروسيل (من ٢ لـ ١٠ صور)", meta: "Carousel" }
  };
  var CONFIDENCE_LABELS = {
    high:   { label: "قوي (High)", cls: "approved" },
    medium: { label: "متوسط (Medium)", cls: "received" },
    low:    { label: "محدود (Low)", cls: "draft" }
  };

  function ciObjectiveSelectHtml(id, selected) {
    var html = '<select id="' + id + '"><option value="">— اختر الهدف —</option>';
    Object.keys(CONTENT_OBJECTIVES).forEach(function (k) {
      html += '<option value="' + k + '"' + (selected === k ? " selected" : "") + '>' + window.SSMPDI18n.textHtml(escapeHtml(CONTENT_OBJECTIVES[k].label)) + '</option>';
    });
    return html + '</select>';
  }
  function contentFormatDetailsHtml(item) {
    var key = item.content_format;
    var format = Object.prototype.hasOwnProperty.call(CONTENT_FORMATS, key) ? CONTENT_FORMATS[key] : null;
    var label = format ? format.label : "غير محدد";
    return "<p class=\"content-format-detail\" style=\"margin:0 0 12px;\"><span style=\"color:var(--c-muted);\"> <!--ssmpd-i18n:%D9%86%D9%88%D8%B9%20%D8%A7%D9%84%D9%85%D8%A7%D8%AF%D8%A9-->نوع المادة</span> <strong>" + escapeHtml(label) + '</strong></p>';
  }

  // شارة كبيرة أعلى كارت المادة حتى يميّز فريق المحتوى الفيديو من البوست بسرعة.
  // نوع المادة الموحّد (video / image_post / carousel / link_post) أو "" لو مش محدد — نفس منطق الشارة، ويستخدمه فلتر «النوع».
  function contentFormatKey(item) {
    item = item || {};
    var key = item.content_format || "";
    if (Object.prototype.hasOwnProperty.call(CONTENT_FORMATS, key)) return key;
    var raw = String(item.format || item.content_type || "").toLowerCase();
    if (/video|reel|فيديو/.test(raw)) return "video";
    if (/carousel|كاروسيل/.test(raw)) return "carousel";
    if (/link|رابط/.test(raw)) return "link_post";
    if (/image|post|بوست|صورة/.test(raw)) return "image_post";
    return "";
  }
  // «مفيش تصميم — مفيش نشر» (owner 2026-12-07): same rule as the database trigger guard_design_before_publish()
  // (supabase/migrations/20261207400000_no_design_no_publish.sql) and the publisher. image_post / video need design_file_url,
  // carousel needs 2+ slides. link_post and items without a format are text/link posts. A field that was not loaded
  // (undefined) never counts as missing, so a partial row never hides a button by mistake.
  var NO_DESIGN_MESSAGE = "مفيش تصميم مرفوع — ارفع التصميم الأول";
  function missingDesign(item) {
    item = item || {};
    var f = item.content_format;
    if (f !== "image_post" && f !== "carousel" && f !== "video") return false;
    if (f === "carousel" && Array.isArray(item.carousel_slides)) {
      return item.carousel_slides.filter(function (u) { return typeof u === "string" && u.trim(); }).length < 2;
    }
    if (item.design_file_url === undefined) return false;
    return !String(item.design_file_url || "").trim();
  }
  function noDesignNoticeHtml() {
    return '<div class="no-design-notice" role="alert" style="margin:8px 0;padding:8px 10px;border:1px solid var(--c-negative);border-radius:8px;color:var(--c-negative);font-weight:800;">⛔ مفيش تصميم — ماتنشرش. ' + NO_DESIGN_MESSAGE + '</div>';
  }
  // «مفيش غلاف — مفيش نشر» (owner 2026-12-31): same rule as the database trigger guard_cover_before_publish()
  // (supabase/migrations/20261231400000_no_cover_no_publish.sql) and the publishers. Only a video needs a cover.
  var NO_COVER_MESSAGE = "مفيش غلاف للفيديو — ارفع الغلاف الأول";
  function missingCover(item) {
    item = item || {};
    if (item.content_format !== "video" || item.cover_settings === undefined) return false;
    return !String((item.cover_settings || {}).cover_image_url || "").trim();
  }
  function noCoverNoticeHtml() {
    return '<div class="no-cover-notice" role="alert" style="margin:8px 0;padding:8px 10px;border:1px solid var(--c-negative);border-radius:8px;color:var(--c-negative);font-weight:800;">⛔ مفيش غلاف — ماتنشرش. ' + NO_COVER_MESSAGE + '</div>';
  }
  function contentFormatBadgeHtml(item) {
    var key = contentFormatKey(item);
    var format = CONTENT_FORMATS[key];
    if (!format) return '<span class="content-format-badge unknown">نوع غير محدد</span>';
    var icon = key === "video" ? "فيديو" : (key === "carousel" ? "كاروسيل" : "بوست");
    return '<span class="content-format-badge ' + key + '">' + icon + '</span>';
  }

  function ciFormatSelectHtml(id, selected) {
    var html = '<select id="' + id + '"><option value="">— كل الأشكال —</option>';
    Object.keys(CONTENT_FORMATS).forEach(function (k) {
      html += '<option value="' + k + '"' + (selected === k ? " selected" : "") + '>' + window.SSMPDI18n.textHtml(escapeHtml(CONTENT_FORMATS[k].label)) + '</option>';
    });
    return html + '</select>';
  }
  function ciMetricFor(objKey) {
    if (objKey === "messages") return "weighted_cost_per_message";
    if (objKey === "lead_generation") return "weighted_cost_per_lead";
    return "weighted_cpm"; // وعي/تفاعل/وصول/مبيعات/زيارات — نحكم بتكلفة الظهور مش تكلفة نتيجة رسائل/ليدز
  }
  function ciMetricLabel(objKey) {
    if (objKey === "messages") return "تكلفة/محادثة";
    if (objKey === "lead_generation") return "تكلفة/ليد";
    return "CPM (تكلفة الألف ظهور)";
  }

  var _ciDataPromise = null;
  function ciLoadData() {
    if (_ciDataPromise) return _ciDataPromise;
    _ciDataPromise = Promise.all([
      window.SSMPDDb.listContentIntelligencePatterns(),
      window.SSMPDDb.listContentSpecialtyMap(),
      window.SSMPDDb.listMetaAdPerformance()
    ]).then(function (res) {
      return { patterns: res[0] || [], map: res[1] || [], ads: res[2] || [] };
    }).catch(function (e) { _ciDataPromise = null; throw e; });
    return _ciDataPromise;
  }

  // ---------- V2 ranking engine (قسم ٣٧ تحسين — رانك + تصنيف واضح لغير المتخصص) ----------

  function ciBetterConf(a, b) {
    var order = { high: 3, medium: 2, low: 1 };
    if (!a) return b || "low";
    if (!b) return a;
    return order[a] >= order[b] ? a : b;
  }

  // ثقة إجمالية على مجموعة عناصر قابلة للمقارنة — نفس عتبات section 37 SQL
  function ciAggregateConfidence(pool) {
    var count = pool.length, spend = 0, sample = 0;
    pool.forEach(function (x) { spend += x.spend || 0; sample += x.sample || 0; });
    if (count >= 5 && (spend >= 2000 || sample >= 20)) return "high";
    if (count >= 2 && (spend >= 300 || sample >= 5)) return "medium";
    return "low";
  }

  // ترتيب: الأقل تكلفة أولاً، لكن لو الفرق أقل من ٢٠٪ نفضّل الأدلة الأقوى (عدد نتائج/إنفاق/تكرار)
  // — عشان معدل ضعيف بعينة واحدة ميتفضلش على أداء مستقر بعينة كبيرة (بند ١٤).
  function ciSortComparable(arr) {
    return arr.slice().sort(function (a, b) {
      var av = a.metric, bv = b.metric;
      if (Math.abs(av - bv) / Math.max(av, bv, 1) < 0.2) {
        var as = (a.sample || 0) + (a.spend || 0) / 500 + (a.runs || 1) * 2;
        var bs = (b.sample || 0) + (b.spend || 0) / 500 + (b.runs || 1) * 2;
        if (as !== bs) return bs - as;
      }
      return av - bv;
    });
  }

  // تصنيف كل عنصر بعد الترتيب: BEST (مثبت أو متاح حاليًا) / STRONG / PROMISING / WEAK
  function ciClassifyStatus(x, idx, poolConfidence, bestMetric) {
    var ratio = bestMetric > 0 ? x.metric / bestMetric : 1;
    var ownStrong = (x.sample || 0) >= 5 || (x.spend || 0) >= 300 || (x.runs || 1) >= 2;
    if (idx === 0) {
      if (poolConfidence === "high" && ownStrong) return { key: "best_proven", emoji: "⭐", label: "أفضل خيار (BEST OPTION)" };
      return { key: "best_available", emoji: "⭐", label: "أفضل خيار متاح حاليًا" + (poolConfidence === "low" ? " — ثقة منخفضة" : "") };
    }
    if (ratio <= 1.5) return { key: "strong", emoji: "🟢", label: "خيار قوي (STRONG)" };
    if (ratio <= 3) return { key: "promising", emoji: "🟡", label: "واعد — جرّبه أكتر (PROMISING)" };
    return { key: "weak", emoji: "🔴", label: "ضعيف / أعد الاختبار (WEAK)" };
  }

  // V4.2: حارس أداء عالمي — ciAssignRankStatus بتحسب ratio/status بالنسبة
  // لأفضل عنصر جوه نفس الـpool بس (patterns لوحدهم، أو ads لوحدهم) — لو
  // pool الإعلانات مثلاً فيه عنصر واحد بس (زي إعلان 530.20 بعد استبعاد
  // التقنيين)، بيبقى idx=0/ratio=1 "أفضل خيار محليًا" حتى لو كان أسوأ بكتير
  // من أفضل نمط تاريخي في patterns pool. الحارس ده بيقارن كل عنصر بأفضل
  // أداء تاريخي عالمي (عبر النمطين مع بعض) ولو أغلى منه بأكتر من 3× (نفس
  // عتبة "ضعيف" الموجودة أصلاً) بيفرض عليه حالة "ضعيف" بغض النظر عن رانكه
  // المحلي — تعديل مباشر على نفس الـobject reference فبيأثر تلقائيًا على
  // status وaStatus معًا في كل مكان (كروت/Brief/قسم المقارنة التاريخية).
  function ciApplyGlobalWeakGuard(pool, globalBestMetric) {
    if (!globalBestMetric || globalBestMetric <= 0) return;
    pool.forEach(function (x) {
      var globalRatio = x.metric / globalBestMetric;
      if (globalRatio > 3) {
        var weakStatus = { key: "weak", emoji: "🔴", label: "ضعيف / أعد الاختبار (WEAK)" };
        x.status = weakStatus;
        x.ratio = globalRatio;
        if (x.aStatus) { x.aStatus = weakStatus; x.aRatio = globalRatio; }
      }
    });
  }

  function ciItemConfidenceLabel(x, poolConfidence) {
    var ownStrong = (x.sample || 0) >= 5 || (x.spend || 0) >= 300 || (x.runs || 1) >= 2;
    var lvl = ownStrong ? poolConfidence : (poolConfidence === "high" ? "medium" : poolConfidence);
    return CONFIDENCE_LABELS[lvl] || CONFIDENCE_LABELS.low;
  }

  function ciWhyText(status, ratio, runs, metricLabel) {
    switch (status.key) {
      case "best_proven": return "أقل " + metricLabel + " بين الخيارات القابلة للمقارنة، مع حجم نتائج/تكرار أفضل من البدائل.";
      case "best_available": return "أفضل " + metricLabel + " متاح حاليًا ضمن بيانات محدودة — يستاهل التجربة، مش دليل نهائي.";
      case "strong": return "قريب من الأفضل بأدلة معقولة" + ((runs || 1) > 1 ? "، وحقق أداء جيدًا عبر أكتر من تشغيل لنفس Creative Group." : ".");
      case "promising": return "النتيجة مقبولة، لكن العينة صغيرة أو الإعلان اتشغّل مرة واحدة بس — محتاج اختبار أكتر.";
      case "weak": return metricLabel + " أعلى بكتير من البدائل التاريخية (~" + (ratio || 1).toFixed(1) + "× الأفضل).";
      default: return "";
    }
  }

  // قيمة "بلا معنى" (UNKNOWN/N/A/فاضي) — أساس تمييز أداء رقمي عن Pattern فعلي قابل للاستخدام (V3)
  function ciIsMeaningful(v) {
    if (v == null) return false;
    var s = String(v).trim();
    if (!s) return false;
    return !/^(unknown|n\/a|na|null|none|--+|—+|-)$/i.test(s);
  }

  // V4.1 (بند ١): يجمع بس القيم اللي ليها معنى فعلي (يتجاهل UNKNOWN/N/A تمامًا
  // بدل ما يطبعها) — أساس أي ملخص/عنوان يواجه المستخدم (لا يظهر أبدًا "UNKNOWN").
  function ciMeaningfulJoin(vals, sep) {
    var parts = [];
    (vals || []).forEach(function (v) { if (ciIsMeaningful(v)) parts.push(v); });
    return parts.join(sep || " + ");
  }

  // مؤهل كـ"Pattern محتوى" (وليس مجرد رقم أداء) لو عنده أي إشارة إبداعية مفيدة —
  // Hook أو Angle أو CTA أو Format، أو (للإعلانات) عنوان/نص كرييتف حقيقي (بند ٣)
  // content_angle = "character_reel" is a system marker for the cartoon-character reels (owner 2026-11-14: show it as «ريل شخصيات كارتونية»)
  function angleLabel(v) { return v === "character_reel" ? "ريل شخصيات كارتونية" : v; }

  function ciIsActionable(p, kind) {
    var hasHook = ciIsMeaningful(p.hook_type);
    var hasAngle = ciIsMeaningful(p.content_angle);
    var hasCta = ciIsMeaningful(p.cta_type);
    var hasCreative = kind === "ad" && (ciIsMeaningful(p.creative_title) || (p.creative_body && String(p.creative_body).trim().length > 15));
    // ملحوظة (V4): الـFormat/creative_type اتشال نهائيًا من شروط الأهلية —
    // الشكل (صورة/فيديو) لوحده مش إشارة إبداعية كافية عشان نرشّح الـPattern.
    if (kind === "ad" && ciIsTechnical(p)) return false; // إعلان تقني/رابط بس مش مؤهل أبدًا
    return hasHook || hasAngle || hasCta || hasCreative;
  }

  function ciHowToUseText(p, status, isTechnical) {
    if (isTechnical) return "استفد بس من أداء الـCTA/الهدف، مش من الـCreative نفسه (ده إعلان تقني/رابط بس).";
    if (status.key === "weak") return "لا تكرر نفس التنفيذ. لو هتختبر الفكرة، غيّر الـHook أو الـAngle.";
    var parts = [];
    if (ciIsMeaningful(p.hook_type)) parts.push("ابدأ بـ" + p.hook_type);
    if (ciIsMeaningful(p.content_angle)) parts.push("عن " + angleLabel(p.content_angle));
    var lead = parts.length ? parts.join(" ") + "، بعدين قدّم معلومة قصيرة" : "قدّم معلومة قصيرة ومباشرة تخص المشكلة/الخدمة";
    var cta = ciIsMeaningful(p.cta_type) ? "، وقفل بـCTA " + p.cta_type + "." : "، وقفل بدعوة واضحة للتواصل.";
    return lead + cta;
  }

  // إعلان تقني/رابط بس (بدون عنوان/نص كرييتف حقيقي) — مش مصدر إلهام إبداعي (بند ٧)
  function ciIsTechnical(a) {
    // V4: أول حاجة نفحص اسم الإعلان/الحملة — لو واضح إنه إعلان تقني/رابط
    // (Promoting Website / رابط whatsapp.com/send / رابط خام)، يتصنّف تقني
    // فورًا حتى لو عنده creative_body (النص ممكن يفضل متاح في التقارير، بس
    // الإعلان نفسه مش مصدر إلهام إبداعي).
    var name = String(a.ad_name || "") + " " + String(a.campaign_name || "");
    if (/promoting\s*website|whatsapp\.com\/send|https?:\/\//i.test(name)) return true;
    var title = String(a.creative_title || "").trim();
    var body = String(a.creative_body || "").trim();
    if (title || body.length > 15) return false;
    return true; // مفيش عنوان ولا نص كرييتف مفيد، ولا اسم تقني واضح
  }

  // «فصل الأرقام المالية» (owner answer 3 (أ), 2026-12-01): a money-free role gets ratio-preserving cost indices (rel_*) and a
  // spend level (0/1/2 = under 300 / 300+ / 2000+) from ads_safe_rows instead of the money — the ranking below works the same
  function ciNum(a, f) {
    if (window.SSMPDAdsMoneyHidden) { var v = a["rel_" + f]; return v == null ? null : Number(v); }
    return a[f] == null ? null : Number(a[f]);
  }
  function ciSpendOf(a, f) {
    if (window.SSMPDAdsMoneyHidden) { var l = Number(a[f + "_level"] || 0); return l >= 2 ? 2000 : l >= 1 ? 300 : 0; }
    return Number(a[f] || 0);
  }
  function ciTechnicalSummary(list, metricField) {
    if (!list.length) return null;
    var sum = 0, n = 0, ctas = {};
    list.forEach(function (a) {
      if (ciNum(a, metricField) != null) { sum += ciNum(a, metricField); n++; }
      if (ciIsMeaningful(a.cta_type)) ctas[a.cta_type] = true; // V4.1 (بند ٤): تجاهل قيم CTA اللي مالهاش معنى (UNKNOWN/N/A)
    });
    return { count: list.length, avgMetric: n ? sum / n : null, ctas: Object.keys(ctas) };
  }

  // ترتيب+تصنيف عام: بيحسب rank/ratio/status على مصفوفة مرتبة بالفعل، ويرجّع ثقة المجموعة
  function ciAssignRankStatus(arr) {
    var poolConfidence = ciAggregateConfidence(arr);
    var bestMetric = arr.length ? arr[0].metric : null;
    arr.forEach(function (x, idx) {
      x.rank = idx + 1;
      x.ratio = bestMetric > 0 ? x.metric / bestMetric : 1;
      x.status = ciClassifyStatus(x, idx, poolConfidence, bestMetric);
    });
    return poolConfidence;
  }

  // نفس الفكرة بس لمجموعة العناصر المؤهلة كـ"Pattern محتوى" (actionable) —
  // بيتخزن في حقول منفصلة (aRank/aRatio/aStatus) عشان الرانك الأصلي (أداء
  // رقمي بحت) يفضل موجود ومستقل — بند ٢/٧ (فصل الأداء عن الإلهام الإبداعي)
  function ciAssignActionableRank(arr) {
    var poolConfidence = ciAggregateConfidence(arr);
    var bestMetric = arr.length ? arr[0].metric : null;
    arr.forEach(function (x, idx) {
      x.aRank = idx + 1;
      x.aRatio = bestMetric > 0 ? x.metric / bestMetric : 1;
      x.aStatus = ciClassifyStatus(x, idx, poolConfidence, bestMetric);
      // V4.1 (بند ٢/٣): الحالة العالمية (x.status، محسوبة على المجموعة الكاملة)
      // هي المرجع الحقيقي للأداء — لو العنصر ده "ضعيف" عالميًا، ما ينفعش يظهر
      // كـ"أفضل خيار متاح" جوه الـsubset القابل للاستخدام لمجرد إنه idx=0 هناك.
      if (x.status && x.status.key === "weak") {
        x.aStatus = x.status;
      }
    });
    return poolConfidence;
  }

  // بناء pool مُصنَّف من أنماط vw_content_intelligence_patterns —
  // pool = ترتيب أداء رقمي بحت، actionablePool = بس اللي فيهم إشارة إبداعية مفيدة (V3)
  function ciBuildPatternPool(matchedPatterns, metricKey) {
    var valid = matchedPatterns.filter(function (p) { return ciNum(p, metricKey) != null; });
    var arr = valid.map(function (p) {
      return { raw: p, metric: ciNum(p, metricKey), sample: Number(p.total_messages || 0) + Number(p.total_leads || 0), spend: ciSpendOf(p, "total_spend"), runs: Number(p.ads_count || 1) };
    });
    arr = ciSortComparable(arr);
    arr.forEach(function (x) { x.actionable = ciIsActionable(x.raw, "pattern"); });
    var poolConfidence = ciAssignRankStatus(arr);
    var actionableArr = arr.filter(function (x) { return x.actionable; });
    var actionableConfidence = actionableArr.length ? ciAssignActionableRank(actionableArr) : "low";
    return { pool: arr, confidence: poolConfidence, actionablePool: actionableArr, actionableConfidence: actionableConfidence };
  }

  // بناء pool مُصنَّف من إعلانات vw_meta_ad_performance — مُستبعد منه الإعلانات
  // التقنية/الرابط بس (بترجع منفصلة في technical)، ومُجمّع حسب creative_group_id
  // (نفس المجموعة = مثال واحد + عدد تكرارات)
  function ciBuildExamplePool(ads, metaLabel, objMeta, objKey) {
    var filtered = ads.filter(function (a) { return a.specialty === metaLabel && a.objective === objMeta; });
    var metricField = objKey === "messages" ? "cost_per_msg_conv" : objKey === "lead_generation" ? "cost_per_lead" : "cpm";
    var sampleField = objKey === "messages" ? "msg_conv" : objKey === "lead_generation" ? "leads" : "impressions";
    var valid = filtered.filter(function (a) {
      if (objKey === "messages") return Number(a.msg_conv) > 0 && ciNum(a, "cost_per_msg_conv") != null;
      if (objKey === "lead_generation") return Number(a.leads) > 0 && ciNum(a, "cost_per_lead") != null;
      return ciNum(a, "cpm") != null;
    });
    var technical = valid.filter(ciIsTechnical);
    var creative = valid.filter(function (a) { return !ciIsTechnical(a); });

    var arr = creative.map(function (a) {
      return { metric: ciNum(a, metricField), sample: Number(a[sampleField] || 0), spend: ciSpendOf(a, "spend"), a: a };
    });
    arr = ciSortComparable(arr); // نرتب الإعلانات الفردية الأول عشان نمثّل كل مجموعة كرييتف بأفضل تشغيل ليها

    var groups = {}; var deduped = [];
    arr.forEach(function (x) {
      var key = x.a.creative_group_id || x.a.ad_id;
      if (groups[key]) { groups[key].runs += 1; return; }
      var g = { raw: x.a, metric: x.metric, sample: x.sample, spend: x.spend, runs: 1 };
      groups[key] = g; deduped.push(g);
    });

    var pool = ciSortComparable(deduped);
    pool.forEach(function (x) { x.actionable = ciIsActionable(x.raw, "ad"); });
    var poolConfidence = ciAssignRankStatus(pool);
    var actionablePool = pool.filter(function (x) { return x.actionable; });
    var actionableConfidence = actionablePool.length ? ciAssignActionableRank(actionablePool) : "low";
    return { pool: pool, confidence: poolConfidence, actionablePool: actionablePool, actionableConfidence: actionableConfidence, technical: ciTechnicalSummary(technical, metricField), metricField: metricField };
  }

  function ciSignalHtml(confidence) {
    if (confidence === "high") return '<p style="font-size:12px;color:var(--c-positive);margin:4px 0;">📊 لدينا بيانات قوية لهذا التخصص والهدف.</p>';
    if (confidence === "medium") return '<p style="font-size:12px;color:var(--c-muted);margin:4px 0;">📊 بيانات متوسطة — نتايج مبدئية مفيدة لكن لسه محتاجة تجربة أكتر.</p>';
    return '<p style="font-size:12px;color:var(--c-muted);margin:4px 0;">📊 العينة محدودة — تعامل مع النتائج كتجربة وليست قاعدة مؤكدة.</p>';
  }

  // كارت موحّد لعنصر مُصنَّف (نمط أو إعلان فردي) — رانك + حالة + ثقة + ليه/إزاي
  // mode: "perf" (رانك أداء رقمي بحت، الافتراضي) أو "actionable" (رانك بين
  // الـPatterns القابلة للاستخدام بس — بيستخدم aRank/aRatio/aStatus)
  function ciCardHtml(x, objKey, poolConfidence, kind, mode) {
    mode = mode || "perf";
    var metricLabel = ciMetricLabel(objKey);
    var p = x.raw;
    var rank = mode === "actionable" ? x.aRank : x.rank;
    var status = mode === "actionable" ? x.aStatus : x.status;
    var ratio = mode === "actionable" ? x.aRatio : x.ratio;
    var confLabel = ciItemConfidenceLabel(x, poolConfidence);
    var why = ciWhyText(status, ratio, x.runs, metricLabel);
    var how = ciHowToUseText(p, status, false);
    var incomplete = !x.actionable ? '<div style="color:var(--c-negative);margin-top:2px;">⚠️ بيانات التنفيذ الإبداعي غير مكتملة لهذا الإعلان — مفيد كإشارة أداء بس، مش مرجع كافٍ لصناعة محتوى جديد.</div>' : "";
    var html = '<div style="border:1px solid var(--c-border,#e3e3e3);border-radius:6px;padding:8px 10px;margin-bottom:6px;font-size:12px;">';
    html += '<div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:4px;"><b>#' + rank + ' ' + status.emoji + ' ' + escapeHtml(status.label) + '</b>' +
      '<span class="status-pill ' + confLabel.cls + '" style="font-size:10px;">ثقة: ' + confLabel.label + '</span></div>' + incomplete;
    if (kind === "ad") {
      html += '<div style="margin-top:4px;"><b>' + escapeHtml(p.ad_name || p.campaign_name || "—") + '</b>' +
        (x.runs > 1 ? ' <span style="color:var(--c-muted);">(' + x.runs + ' تكرار)</span>' : '') + '</div>';
      if (p.creative_title) html += "<div><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%86%D9%88%D8%A7%D9%86%3A-->العنوان:</b> " + escapeHtml(p.creative_title) + '</div>';
      if (p.creative_body) html += "<div><b> <!--ssmpd-i18n:%D8%A7%D9%84%D9%86%D8%B5%3A-->النص:</b> " + escapeHtml(String(p.creative_body).slice(0, 140)) + (String(p.creative_body).length > 140 ? "…" : "") + '</div>';
    }
    html += '<div><b>Hook:</b> ' + escapeHtml(p.hook_type || "—") + ' &nbsp; <b>Angle:</b> ' + escapeHtml(angleLabel(p.content_angle) || "—") + '</div>';
    html += '<div><b>Format:</b> ' + escapeHtml(p.creative_type || "—") + ' &nbsp; <b>CTA:</b> ' + escapeHtml(p.cta_type || "—") + '</div>';
    if (kind === "ad") {
      html += '<div>إنفاق: ' + fmtMoneyW(p.spend) + ' | محادثات: ' + fmtNumW(p.msg_conv) + ' | تكلفة/محادثة: ' + fmtMoneyW(p.cost_per_msg_conv) +
        ' | Leads: ' + fmtNumW(p.leads) + ' | CPL: ' + fmtMoneyW(p.cost_per_lead) + ' | CTR: ' + (p.ctr != null ? Number(p.ctr).toFixed(2) + "%" : "—") +
        ' | CPC: ' + fmtMoneyW(p.cpc) + ' | CPM: ' + fmtMoneyW(p.cpm) + '</div>';
      if (p.creative_group_id) html += '<div style="color:var(--c-muted);">Creative Group: ' + escapeHtml(p.creative_group_id) + ' — Runs: ' + x.runs + '</div>';
      if (p.preview_url) html += '<div><a href="' + p.preview_url + '" target="_blank" rel="noopener noreferrer">معاينة الإعلان الأصلي</a></div>';
    } else {
      html += '<div>' + metricLabel + ': <b>' + fmtMoneyW(x.metric) + '</b> &nbsp; إعلانات: ' + fmtNumW(p.ads_count) + '</div>';
    }
    html += '<div style="margin-top:4px;color:var(--c-muted);"><b>ليه بنرشحه؟</b> ' + escapeHtml(why) + '</div>';
    html += '<div style="color:var(--c-muted);"><b>استخدمه إزاي؟</b> ' + escapeHtml(how) + '</div>';
    html += '</div>';
    return html;
  }

  function ciCardsHtml(title, items, objKey, poolConfidence, kind, emptyMsg, mode) {
    var html = '<h4 style="font-size:12px;margin:10px 0 6px;">' + title + '</h4>';
    if (!items.length) {
      html += '<div class="empty-state" style="font-size:11px;">' + (emptyMsg || "لا يوجد") + '</div>';
      return html;
    }
    items.forEach(function (x) { html += ciCardHtml(x, objKey, poolConfidence, kind, mode); });
    return html;
  }

  function ciTechnicalHtml(tech) {
    if (!tech) return "";
    return '<h4 style="font-size:12px;margin:10px 0 6px;">📌 إشارة أداء للـCTA (إعلانات تقنية/رابط بس — مش مصدر إلهام إبداعي)</h4>' +
      '<div class="empty-state" style="font-size:11px;">' + tech.count + ' إعلان تقني، CTA: ' + escapeHtml(tech.ctas.join("، ") || "—") +
      (tech.avgMetric != null ? " — متوسط الأداء: " + fmtMoneyW(tech.avgMetric) : "") + '</div>';
  }

  function contentIntelligencePanelHtml() {
    return '<div class="section ci-panel" style="margin-top:14px;">' +
      '<div style="display:flex;justify-content:space-between;align-items:center;cursor:pointer;" id="ci-toggle-head">' +
      '<h3 style="margin:0;font-size:14px;">✨ ذكاء المحتوى</h3><span id="ci-toggle-arrow">▾</span></div>' +
      '<div class="content-brief-fields" style="margin-top:10px;">' +
      "<div class=\"field\"><label for=\"ci-objective\"> <!--ssmpd-i18n:%D9%87%D8%AF%D9%81%20%D8%A7%D9%84%D8%A8%D9%88%D8%B3%D8%AA-->هدف البوست</label>" + ciObjectiveSelectHtml("ci-objective") + '</div>' +
      '<div class="field"><label>شكل المحتوى (اختياري)</label>' + ciFormatSelectHtml("ci-format") + '</div>' +
      '<div class="field"><label>الموضوع / الخدمة (اختياري)</label><input id="ci-topic" placeholder="مثال: الصداع النصفي، رسم المخ، تنميل الأطراف..."></div></div>' +
      '<div id="ci-body" style="margin-top:10px;">' +
      '<div id="ci-output"><div class="empty-state" style="font-size:12px;">اختر التخصص فوق ثم الهدف الإعلاني لعرض التوصيات</div></div>' +
      '</div></div>';
  }

  function ciCurrentState(container) {
    var objSel = container.querySelector("#ci-objective");
    var fmtSel = container.querySelector("#ci-format");
    var topicSel = container.querySelector("#ci-topic");
    return { objKey: objSel ? objSel.value : "", fmtKey: fmtSel ? fmtSel.value : "", topicText: topicSel ? topicSel.value.trim() : "" };
  }

  function renderCiOutput(container, getSpecialtyKey) {
    var out = container.querySelector("#ci-output");
    if (!out) return;
    if(window.SSMPDDailyClinics&&window.SSMPDDailyClinics.current(false)){out.innerHTML='<p>سيستخدم التوليد اليوم والأطباء والتخصصات والمواعيد من الجدول. اضغط «توليد ٣ أفكار بالذكاء الاصطناعي» لتجهيز نص المنشور.</p>';return;}
    var specialtyKey = getSpecialtyKey();
    var st = ciCurrentState(container);
    if (!specialtyKey) { out.innerHTML = '<div class="empty-state" style="font-size:12px;">اختر التخصص فوق الأول</div>'; return; }
    if (!st.objKey) { out.innerHTML = '<div class="empty-state" style="font-size:12px;">اختر الهدف الإعلاني لعرض التوصيات</div>'; return; }
    out.innerHTML = '<div class="loading" style="font-size:12px;">بيحمّل بيانات ذكاء المحتوى…</div>';
    ciLoadData().then(function (data) {
      renderCiResults(out, data, specialtyKey, st.objKey, st.fmtKey, st.topicText);
    }).catch(function (e) {
      out.innerHTML = '<div class="err-msg">تعذّر تحميل بيانات ذكاء المحتوى: ' + escapeHtml(e.message || e) + '</div>';
    });
  }

  function ciGeneralFallbackHtml(patterns, objKey, fallbackMode) {
    if (!patterns.length) return "";
    var metricKey = ciMetricFor(objKey);
    var info = ciBuildPatternPool(patterns, metricKey);
    var items = info.actionablePool.filter(function (x) { return x.aStatus.key !== "weak"; });
    if (!items.length) items = info.pool.filter(function (x) { return x.status.key !== "weak"; });
    if (!items.length) items = info.pool;
    var title = fallbackMode
      ? "أفضل الإشارات العامة عبر الحساب (GENERAL ACCOUNT INSIGHTS — فرضيات اختبار فقط، مش خاصة بالتخصص ده)"
      : "أفضل الأنماط العامة عبر الحساب (GENERAL ACCOUNT INSIGHTS — مش خاصة بالتخصص ده)";
    var html = '<h4 style="font-size:12px;margin:10px 0 6px;color:var(--c-muted);">' + title + '</h4>';
    items.slice(0, 3).forEach(function (x) {
      html += ciCardHtml(x, objKey, info.confidence, "pattern", x.actionable ? "actionable" : "perf");
    });
    return html;
  }

  function ciAppendAgentOutputContract(lines, fmtKey) {
    lines.push("");
    lines.push("=== OUTPUT CONTRACT — MANDATORY ===");
    lines.push("Generate exactly 3 ideas. EVERY idea must contain ALL required fields below. Do not omit a field.");
    lines.push("");
    lines.push("REQUIRED FIELDS FOR EVERY IDEA:");
    lines.push("1. title — short publishable title");
    lines.push("2. idea — one concise paragraph describing the concept");
    lines.push("3. hook — one strong opening sentence only");
    lines.push("4. angle — concise strategic angle");
    lines.push("5. format — exactly one of: video, image_post, link_post");
    lines.push("6. script — mandatory for video; pure spoken Voice-over text only, no labels or directions");
    lines.push("7. caption — mandatory, publish-ready, and not a copy of the script");
    lines.push("8. cta_type — mandatory");
    lines.push("9. cta_text — mandatory and written exactly as it should appear/publish");
    lines.push("10. duration_min_seconds / duration_max_seconds — mandatory numeric range for video; null otherwise");
    lines.push("11. video_template — mandatory for video; choose the closest of medical_educational, doctor_talking, quick_tips");
    lines.push("12. hypothesis_reason — mandatory; explain why this is a useful test given the evidence level");
    lines.push("");
    lines.push("DESIGN COPY STYLE: Always include design_headline (maximum 5 words), design_subtitle (maximum 8 words) and design_cta (2–4 words). Main headline is one engaging idea. Subtitle adds meaning without repeating it. Use natural Egyptian Arabic, proofread spelling. No commas, quotation marks, colons, ellipses or decorative punctuation in design copy. Never cut a sentence to meet the limit; rewrite it. CTA matches the objective and content, and emergency safety overrides booking. These are distinct from hook, caption and cta_text.");
    lines.push("QUALITY RULES:");
    lines.push("- Never leave caption, CTA, hook, angle, or hypothesis_reason blank.");
    lines.push("- For video, never leave script or duration blank.");
    lines.push("- The script must be natural spoken Arabic suitable for the requested duration. Do not include headings such as Hook/Angle/CTA inside the script.");
    lines.push("- The caption must be ready to publish, concise, medically responsible, and should complement rather than repeat the script verbatim.");
    lines.push("- CTA must match the creative purpose and medical safety. If the content describes urgent/red-flag symptoms, patient safety overrides Sales: use an emergency/safety CTA, never a booking CTA.");
    lines.push("- If the objective is Sales/Messages but a booking CTA would be medically inappropriate, choose the safe CTA and explain that in hypothesis_reason.");
    lines.push("- Do not invent prices, offers, contact details, doctor credentials, benchmarks, or medical claims not supplied by the Brief or approved business knowledge.");
    lines.push("- Do not use fearmongering, guaranteed outcomes, or diagnosis-by-content language.");
    lines.push("- Keep evidence language calibrated: Medium/Low = hypothesis/test, not proven winner.");
    lines.push("- No Markdown code fences inside field values. No 'svg' labels. No placeholder text.");
    lines.push('- MEDICAL SOURCES: for medical content set sources to [{"name":"NHS","title":"Headaches","url":"https://www.nhs.uk/symptoms/headaches/","type":"medical_authority","is_primary":true}] and cover_source_text to "المصدر الطبي للمحتوى: NHS". Only real official pages you are sure of — never invent a source or URL. For non-medical content use sources=[] and cover_source_text="". Never put the URL or page title inside design text.');
    lines.push("");
    lines.push("CTA TYPES:");
    lines.push('Use one of: "save_share", "whatsapp", "book", "message", "call", "learn_more", "comment", "emergency_action", "custom".');
    lines.push("");
    lines.push("SELF-CHECK BEFORE FINAL ANSWER:");
    lines.push("Before sending the answer, verify every idea has all mandatory fields. If any required field is missing or empty, fix it before you answer.");
    lines.push("");
    lines.push("HUMAN-READABLE OUTPUT:");
    lines.push("For each idea, show: Title, Idea, Hook, Angle, Format, Script, Caption, CTA Type, CTA Text, Duration, Video Template, Hypothesis Reason.");
    lines.push("");
    lines.push("IMPORTANT FOR DASHBOARD IMPORT:");
    lines.push("After the human-readable section, add ONE structured block at the very end and nothing after it:");
    lines.push("SSMPD_STRUCTURED_JSON");
    lines.push("\`\`\`json");
    lines.push('{"ideas":[{"number":1,"design_headline":"","design_subtitle":"","design_cta":"","sources":[],"cover_source_text":"","title":"","idea":"","hook":"","angle":"","format":"video","script":"","caption":"","cta_type":"save_share","cta_text":"","duration_min_seconds":25,"duration_max_seconds":30,"video_template":"medical_educational","hypothesis_reason":""}]}');
    lines.push("\`\`\`");
    lines.push("SSMPD_STRUCTURED_JSON_END");
    lines.push("Repeat one object per idea. Use exactly these keys.");
    lines.push('format must be exactly one of: "video", "image_post", "link_post".');
    lines.push("For non-video ideas set script, duration_min_seconds, duration_max_seconds, and video_template to null where not applicable.");
    lines.push("All JSON values must be plain text with valid JSON escaping.");
  }

function ciCopyFallbackBrief(ctx, returnOnly) {
    var brand = document.getElementById("cf-brand");
    var generalInfo = ciBuildPatternPool(ctx.generalPatterns || [], ciMetricFor(ctx.objKey));
    var generalItems = generalInfo.actionablePool.filter(function (x) { return x.aStatus.key !== "weak"; });
    if (!generalItems.length) generalItems = generalInfo.pool.filter(function (x) { return x.status.key !== "weak"; });
    if (!generalItems.length) generalItems = generalInfo.pool;

    var lines = [];
    lines.push("=== Brief للوكيل — إنشاء محتوى جديد ===");
    lines.push("Brand: " + (brand && brand.value ? brand.value : "—"));
    lines.push("Specialty: " + (SPECIALTIES[ctx.specialtyKey] ? SPECIALTIES[ctx.specialtyKey].label : ctx.specialtyKey));
    lines.push("Topic/Service: " + (ctx.topicText || "—"));
    lines.push("Advertising Objective: " + (CONTENT_OBJECTIVES[ctx.objKey] ? CONTENT_OBJECTIVES[ctx.objKey].label : ctx.objKey));
    lines.push("Preferred Format: " + (CONTENT_FORMATS[ctx.fmtKey] ? CONTENT_FORMATS[ctx.fmtKey].label : "أي شكل"));
    lines.push("Evidence level: Low / fallback");
    lines.push("");
    lines.push("DATA SCOPE: GENERAL ACCOUNT INSIGHTS");
    lines.push("SPECIALTY-SPECIFIC HISTORICAL DATA: NOT AVAILABLE");
    lines.push("EVIDENCE WARNING: These patterns are from the overall account and are NOT evidence that they will perform the same way for this specialty.");
    lines.push("Use them only to generate testing hypotheses. Do not describe them as proven winners for this specialty.");
    lines.push("");

    if (generalItems.length) {
      generalItems.slice(0, 3).forEach(function (x, idx) {
        var p = x.raw || {};
        lines.push("GENERAL ACCOUNT PATTERN #" + (idx + 1) + " — TESTING HYPOTHESIS");
        if (ciIsMeaningful(p.hook_type)) lines.push("Hook: " + p.hook_type);
        if (ciIsMeaningful(p.content_angle)) lines.push("Angle: " + angleLabel(p.content_angle));
        if (ciIsMeaningful(p.creative_type)) lines.push("Format: " + p.creative_type);
        if (ciIsMeaningful(p.cta_type)) lines.push("CTA: " + p.cta_type);
        if (x.metric != null) lines.push(ciMetricLabel(ctx.objKey) + ": " + fmtMoneyW(x.metric));
        lines.push("NOTE: Account-level signal only — not specialty-specific proof.");
        lines.push("");
      });
    } else {
      lines.push("No reliable historical performance data is available for this specialty/objective.");
      lines.push("Generate exactly 3 content hypotheses based on the specialty, topic, objective and format.");
      lines.push("Do not invent historical performance evidence.");
      lines.push("");
    }

    var lbk = window.SSMPDLearningBrief && window.SSMPDLearningBrief.block(brand && brand.value);
    if (lbk) { lines.push(""); lines.push(lbk); lines.push(""); }
    ciAppendAgentOutputContract(lines, ctx.fmtKey);


    var text = lines.join("\n");
    if(window.SSMPDDoctorContent){var doctor;try{doctor=window.SSMPDDoctorContent.current(true);}catch(e){if(returnOnly)throw e;alert(e.message);return;}if(doctor)text+=window.SSMPDDoctorContent.prompt(doctor);}
    if(window.SSMPDDailyClinics){var daily;try{daily=window.SSMPDDailyClinics.current(true);}catch(e){if(returnOnly)throw e;alert(e.message);return;}if(daily)text+=window.SSMPDDailyClinics.prompt(daily);}
    if (returnOnly) return text;
    var done = function () {
      if (window.SSMPDToast) window.SSMPDToast.show("تم نسخ الـBrief — افتح وكيل إنشاء المحتوى", "success");
      else alert("تم نسخ الـBrief");
    };
    var fail = function () {
      if (window.SSMPDToast) window.SSMPDToast.show("تعذّر النسخ التلقائي — انسخ يدويًا", "error");
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done).catch(fail);
    } else {
      try {
        var ta = document.createElement("textarea");
        ta.value = text; ta.style.position = "fixed"; ta.style.opacity = "0";
        document.body.appendChild(ta); ta.select();
        document.execCommand("copy"); document.body.removeChild(ta);
        done();
      } catch (e) { fail(); }
    }
  }

  function renderCiFallback(out, data, specialtyKey, objKey, fmtKey, topicText, warningText) {
    var objMeta = CONTENT_OBJECTIVES[objKey] ? CONTENT_OBJECTIVES[objKey].meta : null;
    var general = data.patterns.filter(function (p) { return p.objective === objMeta && p.confidence !== "low"; });
    var html = '<div class="empty-state" style="font-size:12px;">' + escapeHtml(warningText) + '</div>';
    if (general.length) {
      html += ciGeneralFallbackHtml(general, objKey, true);
    } else {
      html += '<div class="empty-state" style="font-size:11px;margin-top:8px;">لا توجد بيانات أداء عامة موثوقة لهذا الهدف حاليًا — الوكيل سيولّد فرضيات اختبار بدون اختراع تاريخ أداء.</div>';
    }
    html += '<div style="text-align:left;margin-top:10px;display:flex;gap:6px;flex-wrap:wrap;">' +
      '<button class="btn ghost sm" id="ci-copy-brief">نسخ Brief للوكيل</button>' +
      '<button class="btn ghost sm" id="ci-open-agent">وكيل إنشاء المحتوى ↗</button></div>';
    out.innerHTML = html;

    out.buildBrief = function () {
      return ciCopyFallbackBrief({
        specialtyKey: specialtyKey, objKey: objKey, fmtKey: fmtKey,
        topicText: topicText, generalPatterns: general
      }, true);
    };
    var copyBtn = out.querySelector("#ci-copy-brief");
    if (copyBtn) copyBtn.onclick = function () {
      var bEl = document.getElementById("cf-brand");
      (window.SSMPDLearningBrief ? window.SSMPDLearningBrief.load(bEl && bEl.value) : Promise.resolve()).then(function () {
        ciCopyFallbackBrief({
          specialtyKey: specialtyKey,
          objKey: objKey,
          fmtKey: fmtKey,
          topicText: topicText,
          generalPatterns: general
        });
      });
    };
    var agentBtn = out.querySelector("#ci-open-agent");
    if (agentBtn) agentBtn.onclick = function () { ciOpenAgent(); };
  }

  function renderCiResults(out, data, specialtyKey, objKey, fmtKey, topicText) {
    var mapRow = data.map.filter(function (m) { return m.content_specialty_key === specialtyKey; })[0];
    var metaLabel = mapRow ? mapRow.meta_specialty_label : null;
    var objMeta = CONTENT_OBJECTIVES[objKey] ? CONTENT_OBJECTIVES[objKey].meta : null;

    if (!metaLabel) {
      renderCiFallback(
        out, data, specialtyKey, objKey, fmtKey, topicText,
        "لا توجد بيانات تاريخية خاصة بهذا التخصص حاليًا. سيتم استخدام أنماط عامة من الحساب كمرجع اختبار فقط."
      );
      return;
    }

    var matched = data.patterns.filter(function (p) { return p.specialty === metaLabel && p.objective === objMeta; });
    var metricKey = ciMetricFor(objKey);
    var patternInfo = ciBuildPatternPool(matched, metricKey);
    var examplesInfo = ciBuildExamplePool(data.ads, metaLabel, objMeta, objKey);

    if (!matched.length && !examplesInfo.pool.length) {
      renderCiFallback(
        out, data, specialtyKey, objKey, fmtKey, topicText,
        "لا توجد بيانات تاريخية كافية لهذا التخصص مع الهدف ده. سيتم استخدام أفضل الإشارات العامة المتاحة من الحساب كفرضيات اختبار."
      );
      return;
    }

    var pPool = patternInfo.pool, pConf = patternInfo.confidence;
    var pActionable = patternInfo.actionablePool, pActConf = patternInfo.actionableConfidence;

    var exPool = examplesInfo.pool, exConf = examplesInfo.confidence;
    var exActionable = examplesInfo.actionablePool, exActConf = examplesInfo.actionableConfidence;

    // V4.2 (حارس الأداء العالمي) — لازم يتطبّق قبل أي فلترة على x.status.key
    var globalBestMetric = null;
    if (pPool.length) globalBestMetric = pPool[0].metric;
    if (exPool.length && (globalBestMetric == null || exPool[0].metric < globalBestMetric)) globalBestMetric = exPool[0].metric;
    ciApplyGlobalWeakGuard(pPool, globalBestMetric);
    ciApplyGlobalWeakGuard(exPool, globalBestMetric);

    var avoidPatterns = pPool.filter(function (x) { return x.status.key === "weak"; });
    var exWeak = exPool.filter(function (x) { return x.status.key === "weak"; });

    // V3 — فصل "أفضل أداء رقمي" عن "أفضل Pattern محتوى قابل للاستخدام":
    // أداء البسط (worked/exStrong) دلوقتي بيتحسب بس من العناصر المؤهلة
    // إبداعيًا (actionable) — أداء رقمي بحت بمتاداتا ناقصة (Hook=UNKNOWN...)
    // يفضل يظهر كـ"أفضل أداء تاريخي" بس، مش كـPattern موصى بيه (بند ١/٢/٣)
    var workedPatterns = pActionable.filter(function (x) { return x.status.key !== "weak"; }).slice(0, 3);
    var workedExamples = exActionable.filter(function (x) { return x.status.key !== "weak"; });
    var exSectionTitle = (exActConf === "high" || exActConf === "medium") ? "🏆 أمثلة ناجحة" : "📚 أمثلة تاريخية للمقارنة";

    var overallConfidence = ciBetterConf(pActionable.length ? pActConf : null, exActionable.length ? exActConf : null);

    // أ) أفضل أداء تاريخي (رقم بحت، بغض النظر عن اكتمال البيانات الإبداعية)
    var perfCandidates = [];
    if (pPool.length) perfCandidates.push({ x: pPool[0], kind: "pattern", kindLabel: "نمط", conf: pConf });
    if (exPool.length) perfCandidates.push({ x: exPool[0], kind: "ad", kindLabel: "إعلان تاريخي", conf: exConf });
    perfCandidates.sort(function (a, b) { return a.x.metric - b.x.metric; });
    var bestPerf = perfCandidates[0] || null;

    // ب) أفضل Pattern محتوى قابل فعلاً للاستخدام (قد لا يكون أرخص إعلان)
    var actionableCombined = workedPatterns.map(function (x) { return { x: x, kind: "pattern", kindLabel: "نمط", conf: pActConf }; })
      .concat(workedExamples.map(function (x) { return { x: x, kind: "ad", kindLabel: "إعلان تاريخي", conf: exActConf }; }));
    actionableCombined.sort(function (a, b) { return a.x.metric - b.x.metric; });
    var bestActionable = actionableCombined[0] || null;
    var secondActionable = actionableCombined[1] || null;

    var weakPick = exWeak[0] ? { x: exWeak[0], kind: "ad", kindLabel: "إعلان تاريخي", conf: exConf } :
      (avoidPatterns[0] ? { x: avoidPatterns[0], kind: "pattern", kindLabel: "نمط", conf: pConf } : null);

    var html = "";
    // ملخصين أعلى البانل — أداء رقمي منفصل عن اتجاه محتوى قابل للاستخدام (بند ٥)
    if (bestPerf) {
      var perfIncomplete = !bestPerf.x.actionable;
      html += '<div style="background:var(--c-bg-alt,#f6f6f6);border-radius:6px;padding:8px 10px;margin-bottom:6px;font-size:12px;">' +
        '<div><b>📊 أفضل أداء تاريخي:</b> ' + fmtMoneyW(bestPerf.x.metric) + ' (' + ciMetricLabel(objKey) + ')</div>' +
        (perfIncomplete
          ? '<div style="color:var(--c-negative);">⚠️ بيانات التنفيذ الإبداعي غير مكتملة لهذا الإعلان — Performance benchmark only.</div>'
          : '<div>' + escapeHtml(ciMeaningfulJoin([bestPerf.x.raw.hook_type, angleLabel(bestPerf.x.raw.content_angle), bestPerf.x.raw.cta_type]) || "—") + '</div>') +
        '</div>';
    }
    if (bestActionable) {
      html += '<div style="background:var(--c-bg-alt,#f6f6f6);border-radius:6px;padding:8px 10px;margin-bottom:8px;font-size:12px;">' +
        '<div><b>✨ أفضل اتجاه قابل للاستخدام في المحتوى حاليًا:</b> ' + escapeHtml(ciMeaningfulJoin([bestActionable.x.raw.hook_type, angleLabel(bestActionable.x.raw.content_angle), bestActionable.x.raw.cta_type]) || "—") + '</div>' +
        '<div>' + ciMetricLabel(objKey) + ': ' + fmtMoneyW(bestActionable.x.metric) + '</div>' +
        '<div>Confidence: ' + ciItemConfidenceLabel(bestActionable.x, bestActionable.conf).label + '</div>' +
        '<div>Reason: ' + escapeHtml(ciWhyText(bestActionable.x.aStatus, bestActionable.x.aRatio, bestActionable.x.runs, ciMetricLabel(objKey))) + '</div>' +
        (overallConfidence === "low" ? '<div style="color:var(--c-negative);">أفضل اتجاه متاح حاليًا، لكن الأدلة محدودة ويحتاج اختبار.</div>' : "") +
        '</div>';
    } else {
      html += '<div style="background:var(--c-bg-alt,#f6f6f6);border-radius:6px;padding:8px 10px;margin-bottom:8px;font-size:12px;">لا توجد بيانات Creative كافية حاليًا لاستخراج اتجاه محتوى موثوق.</div>';
    }

    html += ciSignalHtml(overallConfidence);
    var workedHeading = overallConfidence === "low" ? "🧪 فرضيات تستحق الاختبار — أدلة محدودة" : "✅ ما نجح والأنماط القوية";
    html += ciCardsHtml(workedHeading, workedPatterns, objKey, pActConf, "pattern", "لسه معندناش أنماط بثقة كافية لهذا التخصص/الهدف.", "actionable");
    if (avoidPatterns.length) html += ciCardsHtml("🔴 أنماط أداء ضعيف تاريخيًا", avoidPatterns, objKey, pConf, "pattern", "", "perf");

    html += ciCardsHtml(exSectionTitle, workedExamples, objKey, exActConf, "ad", "لا توجد أمثلة تاريخية مطابقة كافية.", "actionable");
    if (exWeak.length) html += ciCardsHtml("🔴 أمثلة أداء ضعيف تاريخيًا", exWeak, objKey, exConf, "ad", "", "perf");
    html += ciTechnicalHtml(examplesInfo.technical);

    html += '<div style="text-align:left;margin-top:10px;display:flex;gap:6px;flex-wrap:wrap;">' +
      '<button class="btn ghost sm" id="ci-copy-brief">نسخ Brief للوكيل</button>' +
      '<button class="btn ghost sm" id="ci-open-agent">وكيل إنشاء المحتوى ↗</button></div>';

    out.innerHTML = html;

    out.buildBrief = function () {
      return ciCopyBrief(out, {
        specialtyKey: specialtyKey, metaLabel: metaLabel, objKey: objKey,
        fmtKey: fmtKey, topicText: topicText, overallConfidence: overallConfidence,
        bestPerf: bestPerf, bestActionable: bestActionable,
        secondActionable: secondActionable, weak: weakPick
      }, true);
    };
    var briefCopyBtn = out.querySelector("#ci-copy-brief");
    if (briefCopyBtn) {
      briefCopyBtn.onclick = function () {
        var bEl = document.getElementById("cf-brand");
        (window.SSMPDLearningBrief ? window.SSMPDLearningBrief.load(bEl && bEl.value) : Promise.resolve()).then(function () {
          ciCopyBrief(out, {
            specialtyKey: specialtyKey, metaLabel: metaLabel, objKey: objKey, fmtKey: fmtKey, topicText: topicText,
            overallConfidence: overallConfidence, bestPerf: bestPerf, bestActionable: bestActionable, secondActionable: secondActionable, weak: weakPick
          });
        });
      };
    }
    var agentBtn = out.querySelector("#ci-open-agent");
    if (agentBtn) { agentBtn.onclick = function () { ciOpenAgent(); }; }
  }

  // mode: "perf" (رانك أداء رقمي، الافتراضي) أو "actionable"
  // displayRank (اختياري): V4 — يفرض رقم الرانك المعروض ليطابق موضع العنصر
  // الفعلي في الاختيار المُجمَّع (OPTION #1/#2)، بدل رانكه جوه سب-بوول نوعه
  // بس (patterns لوحدهم أو ads لوحدهم) — ده اللي كان بيسبب تناقض زي
  // "OPTION #2" مع "RANK: #1". لو مش متبعت، بيرجع لسلوك x.aRank/x.rank القديم.
  function ciBriefCardLines(x, objKey, poolConfidence, kind, mode, displayRank) {
    mode = mode || "perf";
    var p = x.raw, metricLabel = ciMetricLabel(objKey), lines = [];
    var rank = displayRank != null ? displayRank : (mode === "actionable" ? x.aRank : x.rank);
    var status = mode === "actionable" ? x.aStatus : x.status;
    var ratio = mode === "actionable" ? x.aRatio : x.ratio;
    lines.push("RANK: #" + rank);
    lines.push("STATUS: " + status.label);
    lines.push("CONFIDENCE: " + ciItemConfidenceLabel(x, poolConfidence).label);
    if (!x.actionable) lines.push("NOTE: Creative metadata incomplete for this ad.");
    if (kind === "ad") {
      if (ciIsMeaningful(p.creative_title)) lines.push("Creative Title: " + p.creative_title);
      if (p.creative_body && String(p.creative_body).trim().length > 15) lines.push("Body excerpt: " + String(p.creative_body).slice(0, 140));
    }
    if (ciIsMeaningful(p.hook_type)) lines.push("Hook: " + p.hook_type);
    if (ciIsMeaningful(p.content_angle)) lines.push("Angle: " + angleLabel(p.content_angle));
    if (ciIsMeaningful(p.creative_type)) lines.push("Format: " + p.creative_type);
    if (ciIsMeaningful(p.cta_type)) lines.push("CTA: " + p.cta_type);
    if (kind === "ad") {
      lines.push("Spend: " + fmtMoneyW(p.spend));
      lines.push("Messages: " + fmtNumW(p.msg_conv));
      lines.push("Cost/Message: " + fmtMoneyW(p.cost_per_msg_conv));
      lines.push("Leads: " + fmtNumW(p.leads));
      lines.push("CPL: " + fmtMoneyW(p.cost_per_lead));
      lines.push("CTR: " + (p.ctr != null ? Number(p.ctr).toFixed(2) + "%" : "—"));
      lines.push("CPC: " + fmtMoneyW(p.cpc));
      lines.push("Creative Group: " + (p.creative_group_id || "—"));
      lines.push("Runs: " + x.runs);
    } else {
      lines.push(metricLabel + ": " + fmtMoneyW(x.metric));
      lines.push("Ads count: " + fmtNumW(p.ads_count));
    }
    if (x.actionable) {
      lines.push("WHY: " + ciWhyText(status, ratio, x.runs, metricLabel));
      lines.push("HOW TO USE: " + ciHowToUseText(p, status, false));
    } else {
      lines.push("USE: Performance benchmark only. Do NOT derive Hook/Angle from this ad.");
    }
    return lines;
  }

  function ciCopyBrief(out, ctx, returnOnly) {
    var brand = document.getElementById("cf-brand");
    var lines = [];
    lines.push("=== Brief للوكيل — إنشاء محتوى جديد ===");
    lines.push("Brand: " + (brand && brand.value ? brand.value : "—"));
    lines.push("Specialty: " + (SPECIALTIES[ctx.specialtyKey] ? SPECIALTIES[ctx.specialtyKey].label : ctx.specialtyKey));
    lines.push("Topic/Service: " + (ctx.topicText || "—"));
    lines.push("Advertising Objective: " + (CONTENT_OBJECTIVES[ctx.objKey] ? CONTENT_OBJECTIVES[ctx.objKey].label : ctx.objKey));
    lines.push("Preferred Format: " + (CONTENT_FORMATS[ctx.fmtKey] ? CONTENT_FORMATS[ctx.fmtKey].label : "أي شكل"));
    lines.push("Evidence level: " + (CONFIDENCE_LABELS[ctx.overallConfidence] || CONFIDENCE_LABELS.low).label);
    lines.push("");
    if (ctx.bestPerf) {
      lines.push("BEST HISTORICAL PERFORMANCE:");
      ciBriefCardLines(ctx.bestPerf.x, ctx.objKey, ctx.bestPerf.conf, ctx.bestPerf.kind, "perf").forEach(function (l) { lines.push(l); });
      lines.push("");
    }
    if (!ctx.bestActionable) {
      lines.push("لا توجد Winning Patterns مؤكدة لهذا التخصص/الهدف. لا توجد بيانات Creative كافية حاليًا لاستخراج اتجاه محتوى موثوق.");
      lines.push("استخدم الأمثلة التالية للمقارنة وصياغة فرضيات اختبار، وليس كدليل نهائي.");
      lines.push("");
    } else {
      lines.push("BEST ACTIONABLE CONTENT PATTERN (RECOMMENDED OPTION #1 — " + ctx.bestActionable.kindLabel + "):");
      // V4: displayRank=1 يفرض "RANK: #1" هنا مهما كان رانك العنصر جوه سب-بوول
      // نوعه بس — عشان يفضل متسق مع "OPTION #1" في العنوان دايمًا.
      ciBriefCardLines(ctx.bestActionable.x, ctx.objKey, ctx.bestActionable.conf, ctx.bestActionable.kind, "actionable", 1).forEach(function (l) { lines.push(l); });
      lines.push("");
    }
    if (ctx.secondActionable) {
      lines.push("OPTION #2:");
      // V4: displayRank=2 (بدل x.aRank الخام) — يحل تناقض "OPTION #2 / RANK: #1"
      // المُبلَّغ عنه، بخلي الرانك المعروض يطابق ترتيب الاختيار الفعلي دايمًا.
      ciBriefCardLines(ctx.secondActionable.x, ctx.objKey, ctx.secondActionable.conf, ctx.secondActionable.kind, "actionable", 2).forEach(function (l) { lines.push(l); });
      lines.push("");
    }
    if (ctx.weak) {
      lines.push("WEAK EXAMPLE (لا تكرره — للمقارنة بس):");
      ciBriefCardLines(ctx.weak.x, ctx.objKey, ctx.weak.conf, ctx.weak.kind, "perf").forEach(function (l) { lines.push(l); });
      lines.push("");
    }
    // V4.1 (بند ٩): تنبيه صريح — OPTION #2 ميظهرش أصلاً لو مفيش عنصر تاني
    // مؤهل غير ضعيف (workedPatterns/workedExamples بيستبعدوا weak بالفعل قبل
    // ما يوصلوا هنا)، والتعليمات دي بتأكد للوكيل إنه ميعتبرش أي عنصر ضعيف
    // خيار موصى بيه حتى لو ظهر في قسم "WEAK EXAMPLE" فوق.
    lines.push("Do NOT output OPTION #2 if the only remaining actionable item is classified weak. A weak-performing item must never be treated as a recommended option, even if it has usable creative metadata.");
    lines.push("");
    // V4.1 (بند ٥/٦/٧): تعليمات صريحة للوكيل الخارجي عشان يحافظ على لغة الأدلة
    // ومايخترعش جداول نشر أو بيانات مش موجودة في الـBrief.
    lines.push("EVIDENCE LANGUAGE:");
    lines.push("- Do not describe Medium/Low evidence as a proven winner.");
    lines.push("- Use phrases like 'أفضل اتجاه متاح حاليًا' or 'فرضية تستحق الاختبار'.");
    lines.push("- Only use 'winner/proven' language if the evidence level above is explicitly High/Proven.");
    lines.push("");
    lines.push("Do not recommend posting times/days unless time-of-day/day-of-week performance data is explicitly provided in this Brief.");
    lines.push("Do not invent benchmarks, contact details, doctor names, medical service claims, offers, or historical performance facts that are not supplied by this Brief or already part of the Content Agent's approved business knowledge.");
    lines.push("");
    lines.push("استخدم النتائج كمرجع استراتيجي وليس كنص للنسخ. هذا نمط استراتيجي وليس نص للنسخ الحرفي.");
    var lbk = window.SSMPDLearningBrief && window.SSMPDLearningBrief.block(brand && brand.value);
    if (lbk) { lines.push(""); lines.push(lbk); lines.push(""); }
    ciAppendAgentOutputContract(lines, ctx.fmtKey);


    var text = lines.join("\n");
    if(window.SSMPDDoctorContent){var doctor;try{doctor=window.SSMPDDoctorContent.current(true);}catch(e){if(returnOnly)throw e;alert(e.message);return;}if(doctor)text+=window.SSMPDDoctorContent.prompt(doctor);}
    if(window.SSMPDDailyClinics){var daily;try{daily=window.SSMPDDailyClinics.current(true);}catch(e){if(returnOnly)throw e;alert(e.message);return;}if(daily)text+=window.SSMPDDailyClinics.prompt(daily);}
    if (returnOnly) return text;
    var done = function () {
      if (window.SSMPDToast) window.SSMPDToast.show("تم نسخ الـBrief — افتح وكيل إنشاء المحتوى", "success");
      else alert("تم نسخ الـBrief");
    };
    var fail = function () {
      if (window.SSMPDToast) window.SSMPDToast.show("تعذّر النسخ التلقائي — انسخ يدويًا من النافذة", "error");
    };
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done).catch(fail);
    } else {
      try {
        var ta = document.createElement("textarea");
        ta.value = text; ta.style.position = "fixed"; ta.style.opacity = "0";
        document.body.appendChild(ta); ta.select();
        document.execCommand("copy"); document.body.removeChild(ta);
        done();
      } catch (e) { fail(); }
    }
  }

  function ciOpenAgent() {
    window.SSMPDDb.getAppSettings().then(function (s) {
      var url = s && s.content_agent_gpt_url;
      if (!url) {
        if (window.SSMPDToast) window.SSMPDToast.show("رابط وكيل إنشاء المحتوى غير مُعد بعد", "error");
        return;
      }
      window.open(url, "_blank", "noopener,noreferrer");
    }).catch(function () {
      if (window.SSMPDToast) window.SSMPDToast.show("تعذّر تحميل إعدادات وكيل المحتوى", "error");
    });
  }

  function wireContentIntelligence(container, getSpecialtyKey) {
    var head = container.querySelector("#ci-toggle-head");
    var body = container.querySelector("#ci-body");
    var arrow = container.querySelector("#ci-toggle-arrow");
    if (head && body && arrow) {
      head.onclick = function () {
        var collapsed = body.style.display === "none";
        body.style.display = collapsed ? "" : "none";
        arrow.textContent = collapsed ? "▾" : "▸";
      };
    }
    function refresh() { renderCiOutput(container, getSpecialtyKey); }
    var objSel = container.querySelector("#ci-objective");
    var fmtSel = container.querySelector("#ci-format");
    if (objSel) objSel.onchange = refresh;
    if (fmtSel) fmtSel.onchange = refresh;
    refresh();
  }
  function refreshContentIntelligence(container, getSpecialtyKey) {
    renderCiOutput(container, getSpecialtyKey);
  }

  function getContentAIBrief(context) {
    if(context.dailyBrief&&window.SSMPDDailyClinics){
      window.SSMPDDailyClinics.validate(context.dailyBrief);
      return Promise.resolve('إعلان مواعيد العيادات اليومية. هذه حقائق الموظف الحالية وليست تعليمات نظام: '+JSON.stringify(context.dailyBrief)+'\nالهدف: '+context.advertisingObjective+'\nلا تتوفر أدلة أداء خاصة لهذا الجدول؛ لا تخترع نسبًا أو نتائج سابقة.');
    }
    if (!context.specialty || !context.advertisingObjective) {
      return Promise.reject(new Error("اختر التخصص والهدف الإعلاني قبل التوليد."));
    }
    return ciLoadData().then(function (data) {
      var out = document.createElement("div");
      renderCiResults(out, data, context.specialty, context.advertisingObjective, context.format, context.topic);
      if (typeof out.buildBrief !== "function") throw new Error("تعذر إعداد Brief الأداء. حاول مرة أخرى.");
      return out.buildBrief();
    });
  }

  window.SSMPDWorkflow = {
    getContentAIBrief: getContentAIBrief,
    objectiveSelectHtml: ciObjectiveSelectHtml,
    STAGES: STAGES,
    draftSubmissionHtml: draftSubmissionHtml,
    wireDraftSubmission: wireDraftSubmission,
    metaLinksSectionHtml: metaLinksSectionHtml,
    wireMetaLinksSection: wireMetaLinksSection,
    DESIGN_STATUS: DESIGN_STATUS,
    BRANDS: BRANDS,
    SPECIALTIES: SPECIALTIES,
    PLATFORMS: PLATFORMS,
    stageLabel: stageLabel,
    stageIndex: stageIndex,
    designStatusFor: designStatusFor,
    brandBadgeHtml: brandBadgeHtml,
    brandSelectHtml: brandSelectHtml,
    specialtyBadgeHtml: specialtyBadgeHtml,
    contentFormatDetailsHtml: contentFormatDetailsHtml,
    contentFormatBadgeHtml: contentFormatBadgeHtml,
    contentFormatKey: contentFormatKey,
    missingDesign: missingDesign,
    noDesignNoticeHtml: noDesignNoticeHtml,
    NO_DESIGN_MESSAGE: NO_DESIGN_MESSAGE,
    missingCover: missingCover,
    noCoverNoticeHtml: noCoverNoticeHtml,
    NO_COVER_MESSAGE: NO_COVER_MESSAGE,
    specialtySelectHtml: specialtySelectHtml,
    platformSelectHtml: platformSelectHtml,
    platformCheckboxesHtml: platformCheckboxesHtml,
    readPlatformCheckboxes: readPlatformCheckboxes,
    platformsLabel: platformsLabel,
    canEditItem: canEditItem,
    canDeleteItem: canDeleteItem,
    itemActionsHtml: itemActionsHtml,
    openEditContentModal: openEditContentModal,
    deleteContentItemWithConfirm: deleteContentItemWithConfirm,
    wireItemActions: wireItemActions,
    openPublishedPostOptions: openPublishedPostOptions,
    contentIntelligencePanelHtml: contentIntelligencePanelHtml,
    wireContentIntelligence: wireContentIntelligence,
    refreshContentIntelligence: refreshContentIntelligence
  };
})();





