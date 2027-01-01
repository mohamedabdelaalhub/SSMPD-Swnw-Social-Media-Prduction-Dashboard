/* SSMPD — شاشة إنتاج المحتوى (موظف الصفحات) */
(function () {
  "use strict";
  var W = window.SSMPDWorkflow;
  var C = window.SSMPDComments;

  function escapeHtml(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  function stagePillClass(stage) {
    if (stage === "published") return "published";
    if (stage === "needs_revision") return "revision";
    if (stage === "scheduled") return "received";
    if (stage === "ready_to_publish") return "approved";
    if (stage === "idea_selection") return "draft";
    return "approval";
  }

  function structuredFieldsHtml() {
    return '<details style="margin-top:12px;"><summary style="cursor:pointer;font-weight:700;">بيانات التنفيذ / الفيديو (اختياري)</summary>' +
      '<div style="margin-top:10px;">' +
      '<div style="margin-bottom:12px;"><button class="btn ghost" id="cf-import-agent" type="button">✨ استيراد نتيجة الوكيل</button></div>' +
      '<div class="field"><label>Hook</label><textarea id="cf-hook" placeholder="الجملة الافتتاحية"></textarea></div>' +
      '<div class="field"><label>Angle</label><input id="cf-angle" placeholder="مثال: Medical authority + patient safety"></div>' +
      '<div class="field"><label>سكريبت / Voice-over</label><textarea id="cf-script" placeholder="النص اللي هيتقال في الفيديو"></textarea></div>' +
      '<div class="field"><label>كابشن النشر</label><textarea id="cf-caption" placeholder="Caption"></textarea></div>' +
      '<div class="field"><label>نوع CTA</label><input id="cf-cta-type" placeholder="مثال: save_share / whatsapp / book"></div>' +
      '<div class="field"><label>نص CTA</label><input id="cf-cta-text" placeholder="الجملة النهائية"></div>' +
      '<div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;">' +
        '<div class="field"><label>أقل مدة (ث)</label><input id="cf-duration-min" type="number" min="0" step="1"></div>' +
        '<div class="field"><label>أقصى مدة (ث)</label><input id="cf-duration-max" type="number" min="0" step="1"></div>' +
      '</div>' +
      '<div class="field"><label>Video Template</label><input id="cf-video-template" placeholder="مثال: medical_educational"></div>' +
      '<div class="field"><label>سبب الفرضية / Evidence note</label><textarea id="cf-hypothesis" placeholder="ليه الفكرة تستحق الاختبار"></textarea></div>' +
      '<div class="field"><label>الناتج الخام من الوكيل (اختياري)</label><textarea id="cf-agent-raw" placeholder="احتفظ بالرد الكامل للرجوع إليه لاحقًا"></textarea></div>' +
      '</div></details>';
  }

  function intOrNull(id) {
    var el = document.getElementById(id);
    if (!el || el.value === "") return null;
    var n = parseInt(el.value, 10);
    return isNaN(n) ? null : n;
  }

  function valueOrNull(id) {
    var el = document.getElementById(id);
    if (!el) return null;
    var v = String(el.value || "").trim();
    return v || null;
  }


  function cleanAgentBlock(s) {
    return String(s || "")
      .replace(/\r/g, "")
      .replace(/^\`\`\`[^\n]*$/gim, "")
      .replace(/^\`\`\`$/gim, "")
      .replace(/^\s*svg\s*$/gim, "")
      .replace(/^[\s\n]+|[\s\n]+$/g, "");
  }

  function stripMd(s) {
    return cleanAgentBlock(s)
      .replace(/^\s*[-*]\s+/gm, "")
      .replace(/\*\*/g, "")
      .trim();
  }

  function normalizeImportedIdea(x, idx) {
    x = x || {};
    if (window.SSMPDDigits) x = window.SSMPDDigits.deep(x);
    // المصادر الطبية (اختيارية — الردود القديمة من غيرها تفضل شغالة)
    if (window.SSMPDSources && (x.sources !== undefined || x.cover_source_text !== undefined)) x = Object.assign({}, x, { sources: window.SSMPDSources.clean(x.sources), cover_source_text: window.SSMPDSources.cleanCover(x.cover_source_text) });
    var fmtRaw = String(x.format || x.content_format || "");
    var fmtKey = x.formatKey || x.content_format || "";
    if (!fmtKey) {
      if (/reel|فيديو|video/i.test(fmtRaw)) fmtKey = "video";
      else if (/كاروسيل|carousel/i.test(fmtRaw)) fmtKey = "carousel";
      else if (/صورة|بوست|image/i.test(fmtRaw)) fmtKey = "image_post";
      else if (/رابط|link/i.test(fmtRaw)) fmtKey = "link_post";
    }
    var dMin = x.durationMin != null ? x.durationMin : x.duration_min_seconds;
    var dMax = x.durationMax != null ? x.durationMax : x.duration_max_seconds;
    dMin = dMin == null || dMin === "" ? null : parseInt(dMin, 10);
    dMax = dMax == null || dMax === "" ? null : parseInt(dMax, 10);
    if (isNaN(dMin)) dMin = null;
    if (isNaN(dMax)) dMax = null;

    var cta = stripMd(x.cta || x.cta_text || "");
    var template = stripMd(x.videoTemplate || x.video_template || "");
    if (!template && fmtKey === "video") template = "medical_educational";

    return {
      raw: x,
      number: String(x.number || x.idea_number || idx + 1),
      title: stripMd(x.title || ""),
      idea: stripMd(x.idea || x.description || ""),
      hook: stripMd(x.hook || x.hook_text || ""),
      angle: stripMd(x.angle || x.content_angle || ""),
      format: stripMd(fmtRaw),
      formatKey: fmtKey,
      script: stripMd(x.script || x.script_text || x.voice_over || ""),
      caption: stripMd(x.caption || x.caption_text || ""),
      cta: cta,
      ctaType: stripMd(x.ctaType || x.cta_type || "") || inferCtaType(cta),
      why: stripMd(x.why || x.hypothesis_reason || x.evidence_note || ""),
      durationMin: dMin,
      durationMax: dMax,
      videoTemplate: template
    };
  }

  function parseStructuredAgentJson(raw) {
    var source = String(raw || "");
    var marker = source.match(/SSMPD_STRUCTURED_JSON\s*([\s\S]*?)(?:SSMPD_STRUCTURED_JSON_END|$)/i);
    if (!marker) {try{var direct=JSON.parse(source.trim().replace(/^```(?:json)?\s*/i,"").replace(/\s*```$/,""));var directIdeas=Array.isArray(direct)?direct:Array.isArray(direct.ideas)?direct.ideas:direct.title?[direct]:[];return directIdeas.map(normalizeImportedIdea);}catch(ignore){return [];}}
    var chunk = marker[1]
      .replace(/^\s*\`\`\`(?:json)?\s*/i, "")
      .replace(/\s*\`\`\`\s*$/i, "")
      .trim();
    var firstObj = chunk.indexOf("{");
    var firstArr = chunk.indexOf("[");
    var first = firstObj < 0 ? firstArr : (firstArr < 0 ? firstObj : Math.min(firstObj, firstArr));
    var lastObj = chunk.lastIndexOf("}");
    var lastArr = chunk.lastIndexOf("]");
    var last = Math.max(lastObj, lastArr);
    if (first < 0 || last < first) return [];
    try {
      var parsed = JSON.parse(chunk.slice(first, last + 1));
      var ideas = Array.isArray(parsed) ? parsed : (Array.isArray(parsed.ideas) ? parsed.ideas : []);
      return ideas.map(normalizeImportedIdea).filter(function (x) {
        return x.title || x.idea || x.hook || x.script;
      });
    } catch (e) {
      return [];
    }
  }

  var AGENT_LABELS = [
    { key: "idea", re: /^(?:الفكرة|وصف\s*الفكرة)\s*:?\s*(.*)$/i },
    { key: "hook", re: /^(?:الـ\s*)?Hook(?:\s+المقترح)?\s*:?\s*(.*)$/i },
    { key: "angle", re: /^(?:(?:الـ\s*)?Angle(?:\s+المقترح)?|الزاوية(?:\s+المقترحة)?)\s*:?\s*(.*)$/i },
    { key: "format", re: /^(?:الشكل(?:\s+المقترح)?|Format|الشكل\s+الموصى\s+به)\s*:?\s*(.*)$/i },
    { key: "script", re: /^(?:سكريبت(?:\s*\/\s*(?:نص\s*كامل|Voice-?over))?|السكريبت(?:\s*\/\s*(?:النص\s*الكامل|Voice-?over))?|النص\s*الكامل|Script(?:\s*\/\s*Voice-?over)?|Voice-?over)\s*:?\s*(.*)$/i },
    { key: "caption", re: /^(?:كابشن(?:\s+النشر)?|الكابشن(?:\s+للنشر)?|Caption)\s*:?\s*(.*)$/i },
    { key: "cta", re: /^(?:(?:الـ\s*)?CTA(?:\s+المقترح)?|دعوة\s+الإجراء)\s*:?\s*(.*)$/i },
    { key: "why", re: /^(?:لماذا\s+تصلح\s+للاختبار|لماذا\s+هذه\s+(?:الفكرة|الفرضية)(?:\s+مناسبة\s+للاختبار)?|ليه\s+(?:الفكرة|الفرضية|كل\s+فكرة)(?:\s+مناسبة\s+للاختبار)?|سبب\s+الفرضية|Evidence\s*note)(?:\?|؟)?\s*:?\s*(.*)$/i }
  ];

  function identifyAgentLabel(line) {
    var clean = String(line || "")
      .replace(/^\s*#{1,6}\s*/, "")
      .replace(/\*\*/g, "")
      .replace(/^\s*[-*]\s*/, "")
      .trim();
    for (var i = 0; i < AGENT_LABELS.length; i++) {
      var m = clean.match(AGENT_LABELS[i].re);
      if (m) return { key: AGENT_LABELS[i].key, value: stripMd(m[1] || "") };
    }
    return null;
  }

  function parseAgentSections(block) {
    var values = { idea: "", hook: "", angle: "", format: "", script: "", caption: "", cta: "", why: "" };
    var current = "";
    var buf = [];

    function flush() {
      if (!current) { buf = []; return; }
      var v = stripMd(buf.join("\n"));
      if (v) values[current] = values[current] ? (values[current] + "\n" + v).trim() : v;
      buf = [];
    }

    String(block || "").split("\n").forEach(function (line) {
      var found = identifyAgentLabel(line);
      if (found) {
        flush();
        current = found.key;
        if (found.value) buf.push(found.value);
      } else if (current) {
        buf.push(line);
      }
    });
    flush();
    return values;
  }

  function inferCtaType(cta) {
    var s = String(cta || "").toLowerCase();
    if (!s) return "";
    if (/طوارئ|الطوارئ|توج.?ه.*طوارئ|اذهب.*طوارئ|emergency|urgent/.test(s)) return "emergency_action";
    if (/احفظ|احتفظ|شارك|share|save/.test(s)) return "save_share";
    if (/واتساب|whatsapp/.test(s)) return "whatsapp";
    if (/احجز|حجز|book/.test(s)) return "book";
    if (/رسالة|message/.test(s)) return "message";
    if (/اتصل|call/.test(s)) return "call";
    return "custom";
  }

  function parseDuration(text) {
    var s = String(text || "");
    var range = s.match(/(\d{1,3})\s*(?:-|–|—|إلى|الى)\s*(\d{1,3})\s*(?:ث|ثانية|ثواني)/);
    if (range) return { min: parseInt(range[1], 10), max: parseInt(range[2], 10) };
    var one = s.match(/(\d{1,3})\s*(?:ث|ثانية|ثواني)/);
    if (one) {
      var n = parseInt(one[1], 10);
      return { min: n, max: n };
    }
    return { min: null, max: null };
  }

  function parseAgentHypotheses(raw) {
    var structured = parseStructuredAgentJson(raw);
    if (structured.length) return structured;

    var text = cleanAgentBlock(raw);
    if (!text) return [];

    var headingRe = /(?:^|\n)\s*(?:#{1,6}\s*)?(?:\*\*)?(?:الفرضية|الفكرة)\s*(\d+)\s*(?:[:：]|—|–|-)\s*(?:\*\*)?([^\n]+)/gim;
    var matches = [], m;
    while ((m = headingRe.exec(text))) {
      matches.push({
        index: m.index,
        end: headingRe.lastIndex,
        number: m[1],
        title: stripMd(m[2]).replace(/^[«"']|[»"']$/g, "")
      });
    }

    if (!matches.length) matches.push({ index: 0, end: 0, number: "1", title: "" });

    var out = [];
    matches.forEach(function (h, idx) {
      var start = h.end;
      var end = idx + 1 < matches.length ? matches[idx + 1].index : text.length;
      var block = text.slice(start, end);
      var values = parseAgentSections(block);

      // Legacy fallback: بعض الردود تحط السكريبت بعد "الشكل المقترح" مباشرة
      // من غير عنوان "سكريبت". ناخد الجزء بين الشكل والكابشن فقط.
      if (!values.script) {
        var lines = block.split("\n");
        var collecting = false, scriptLines = [];
        for (var i = 0; i < lines.length; i++) {
          var lab = identifyAgentLabel(lines[i]);
          if (lab && lab.key === "format") { collecting = true; continue; }
          if (collecting && lab && (lab.key === "caption" || lab.key === "cta" || lab.key === "why")) break;
          if (collecting && !lab) scriptLines.push(lines[i]);
        }
        values.script = stripMd(scriptLines.join("\n")
          .replace(/^\s*Reel[^\n]*$/gim, "")
          .replace(/^\s*فيديو[^\n]*$/gim, ""));
      }

      var duration = parseDuration(values.format + "\n" + block);
      var fmtKey = /reel|فيديو|video/i.test(values.format) ? "video" :
        (/كاروسيل|carousel/i.test(values.format) ? "carousel" :
        (/صورة|بوست|image/i.test(values.format) ? "image_post" :
        (/رابط|link/i.test(values.format) ? "link_post" : "")));
      var title = h.title || values.hook || values.idea.split("\n")[0] || ("فكرة " + h.number);

      out.push(normalizeImportedIdea({
        number: h.number,
        title: title,
        idea: values.idea,
        hook: values.hook,
        angle: values.angle,
        format: values.format,
        content_format: fmtKey,
        script: values.script,
        caption: values.caption,
        cta: values.cta,
        cta_type: inferCtaType(values.cta),
        hypothesis_reason: values.why,
        duration_min_seconds: duration.min,
        duration_max_seconds: duration.max,
        video_template: fmtKey === "video" ? "medical_educational" : ""
      }, idx));
    });

    return out.filter(function (x) { return x.title || x.idea || x.hook || x.script; });
  }

  function importMissingFields(h) {
    var missing = [];
    var selectedFmtEl = document.getElementById("ci-format");
    var effectiveFormat = h.formatKey || (selectedFmtEl ? selectedFmtEl.value : "");
    if (!h.title) missing.push("Title");
    if (!h.idea) missing.push("Idea");
    if (!h.hook) missing.push("Hook");
    if (!h.angle) missing.push("Angle");
    if (!effectiveFormat) missing.push("Format");
    if (!h.caption) missing.push("Caption");
    if (!h.cta) missing.push("CTA");
    if (!h.why) missing.push("Hypothesis Reason");
    if (effectiveFormat === "video") {
      if (!h.script) missing.push("السكريبت");
      if (h.durationMin == null || h.durationMax == null) missing.push("المدة");
      if (!h.videoTemplate) missing.push("قالب الإنتاج");
    }
    return { missing: missing, effectiveFormat: effectiveFormat };
  }

function openAgentImportModal(parentBackdrop) {
    var importBackdrop = document.createElement("div");
    importBackdrop.className = "modal-backdrop";
    importBackdrop.style.zIndex = "9999";
    importBackdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>✨ استيراد نتيجة الوكيل</h3>' +
      '<button class="modal-close">×</button></div>' +
      '<p style="font-size:12px;color:var(--c-muted);">الصق رد الوكيل كاملًا كما هو. هنقسّمه لفرضيات وتختار واحدة لملء الحقول تلقائيًا.</p>' +
      '<div class="field"><textarea id="agent-import-text" style="min-height:260px;" placeholder="الصق هنا رد الوكيل الكامل..."></textarea></div>' +
      '<div style="text-align:left;margin-bottom:12px;"><button class="btn" id="agent-import-parse">تحليل الرد</button></div>' +
      '<div id="agent-import-results"></div></div>';
    document.body.appendChild(importBackdrop);

    function close() { importBackdrop.remove(); }
    importBackdrop.querySelector(".modal-close").onclick = close;
    importBackdrop.onclick = function (e) { if (e.target === importBackdrop) close(); };

    document.getElementById("agent-import-parse").onclick = function () {
      var raw = document.getElementById("agent-import-text").value;
      var hypotheses = parseAgentHypotheses(raw);
      var slot = document.getElementById("agent-import-results");
      if (!hypotheses.length) {
        slot.innerHTML = '<div class="err-msg">مقدرتش أتعرف على أفكار واضحة. جرّب لصق الرد كاملًا من أول "الفكرة 1" أو "الفرضية 1".</div>';
        return;
      }

      slot.innerHTML = hypotheses.map(function (h, i) {
        var validation = importMissingFields(h);
        var missing = validation.missing;
        var status = missing.length
          ? '<div style="font-size:11px;color:var(--c-negative);margin:6px 0;">⚠️ ناقص: ' + escapeHtml(missing.join("، ")) + ' — لا يمكن اعتماد الفكرة قبل اكتمالها.</div>'
          : '<div style="font-size:11px;color:var(--c-positive);margin:6px 0;">✅ كل الحقول المطلوبة مكتملة</div>';
        return '<div class="section" style="margin-bottom:10px;">' +
          '<h4 style="margin:0 0 6px;">فكرة ' + escapeHtml(h.number) + ': ' + escapeHtml(h.title) + '</h4>' +
          (h.hook ? '<div style="font-size:12px;margin-bottom:4px;"><b>Hook:</b> ' + escapeHtml(h.hook) + '</div>' : '') +
          (h.angle ? '<div style="font-size:12px;margin-bottom:4px;"><b>Angle:</b> ' + escapeHtml(h.angle) + '</div>' : '') +
          (h.script ? '<div style="font-size:12px;margin-bottom:4px;"><b>Script:</b> ' + escapeHtml(h.script.slice(0, 180)) + (h.script.length > 180 ? "…" : "") + '</div>' : '') +
          (h.caption ? '<div style="font-size:12px;margin-bottom:4px;"><b>Caption:</b> ' + escapeHtml(h.caption.slice(0, 120)) + (h.caption.length > 120 ? "…" : "") + '</div>' : '') +
          (h.cta ? '<div style="font-size:12px;margin-bottom:4px;"><b>CTA:</b> ' + escapeHtml(h.cta) + '</div>' : '') +
          ((h.raw && h.raw.sources && h.raw.sources.length) ? '<div style="font-size:12px;margin-bottom:4px;"><b>المصدر الطبي:</b> ' + escapeHtml(window.SSMPDSources.primary(h.raw.sources).name || "—") + (window.SSMPDSources.primary(h.raw.sources).title ? " — " + escapeHtml(window.SSMPDSources.primary(h.raw.sources).title) : "") + (h.raw.cover_source_text ? ' <span style="color:var(--c-muted);">(على التصميم: ' + escapeHtml(h.raw.cover_source_text) + ')</span>' : '') + '</div>' : '') +
          (h.format ? "<div style=\"font-size:12px;margin-bottom:4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B4%D9%83%D9%84%3A-->الشكل:</b> " + escapeHtml(h.format) + '</div>' : '') +
          ((h.durationMin != null || h.durationMax != null) ? "<div style=\"font-size:12px;margin-bottom:4px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AF%D8%A9%3A-->المدة:</b> " + escapeHtml((h.durationMin == null ? "—" : h.durationMin) + "–" + (h.durationMax == null ? "—" : h.durationMax) + " ث") + '</div>' : '') +
          (Array.isArray(h.raw&&h.raw.carousel_copy)?window.SSMPDCarouselContent.copyHtml(h.raw.carousel_copy):'') +
          status +
          (missing.length
            ? '<button class="btn ghost sm" type="button" disabled style="opacity:.55;cursor:not-allowed;">⚠️ الفكرة غير مكتملة</button>'
            : '<button class="btn sm" data-agent-pick="' + i + '">✅ اعتماد هذه الفكرة</button>') +
          '</div>';
      }).join("");

      slot.querySelectorAll("[data-agent-pick]").forEach(function (btn) {
        btn.onclick = function () {
          var h = hypotheses[parseInt(btn.getAttribute("data-agent-pick"), 10)];
          var dailyImport;
          try{dailyImport=window.SSMPDDailyClinics.checkImport(h.raw);}catch(e){alert(e.message);return;}
          document.getElementById("cf-title").value = h.title || "";
          document.getElementById("cf-body").value = h.idea || h.hook || "";
          document.getElementById("cf-hook").value = h.hook || "";
          document.getElementById("cf-angle").value = h.angle || "";
          document.getElementById("cf-script").value = h.script || "";
          document.getElementById("cf-caption").value = h.caption || "";
          document.getElementById("cf-cta-type").value = h.ctaType || "";
          document.getElementById("cf-cta-text").value = h.cta || "";
          document.getElementById("cf-duration-min").value = h.durationMin == null ? "" : h.durationMin;
          document.getElementById("cf-duration-max").value = h.durationMax == null ? "" : h.durationMax;
          document.getElementById("cf-video-template").value = h.videoTemplate || "";
          document.getElementById("cf-hypothesis").value = h.why || "";
          document.getElementById("cf-agent-raw").value = h.raw ? JSON.stringify(Object.assign({},h.raw,{original_agent_output:raw})) : raw;

          if(dailyImport)window.SSMPDDailyClinics.hydrate(dailyImport);
          if(!dailyImport&&h.raw&&h.raw.dina_brief)window.SSMPDDinaContent.hydrate(h.raw.dina_brief);
          if(!dailyImport&&h.raw&&h.raw.doctor_brief)window.SSMPDDoctorContent.hydrate(h.raw.doctor_brief);
          if(!dailyImport&&h.raw&&h.raw.before_after_brief)window.SSMPDBeforeAfterContent.hydrate(h.raw.before_after_brief);
          if(!dailyImport&&h.formatKey==="carousel"){var carouselBrief=h.raw&&h.raw.carousel_brief||{slides_count:Array.isArray(h.raw&&h.raw.carousel_copy)?h.raw.carousel_copy.length:6,style:"tips",notes:""};window.SSMPDCarouselContent.hydrate(carouselBrief,h.raw&&h.raw.carousel_copy);var selectedRaw=window.SSMPDCarouselContent.metadata(h.raw,carouselBrief);document.getElementById("cf-agent-raw").value=JSON.stringify(Object.assign({},selectedRaw,{original_agent_output:raw}));}
          var fmt = document.getElementById("ci-format");
          if (fmt && h.formatKey) fmt.value = h.formatKey;

          if (window.SSMPDToast) window.SSMPDToast.show("تم ملء بيانات الفكرة من رد الوكيل", "success");
          close();
        };
      });
    };
  }

  function structuredDetailsHtml(item) {
    var rows = [];
    function add(label, value) {
      if (value == null || value === "") return;
      rows.push('<div style="margin-bottom:8px;"><b>' + escapeHtml(label) + ':</b><div style="white-space:pre-wrap;">' + escapeHtml(value) + '</div></div>');
    }
    add("Hook", item.hook_text);
    add("Angle", item.content_angle === "character_reel" ? "ريل شخصيات كارتونية" : item.content_angle);
    add("Script / Voice-over", item.script_text);
    add("Caption", item.caption_text);
    add("CTA Type", item.cta_type);
    add("CTA", item.cta_text);
    if (item.target_duration_min_seconds != null || item.target_duration_max_seconds != null) {
      var d = (item.target_duration_min_seconds != null ? item.target_duration_min_seconds : "—") +
        "–" + (item.target_duration_max_seconds != null ? item.target_duration_max_seconds : "—") + " ثانية";
      add("المدة المستهدفة", d);
    }
    add("Video Template", item.video_template);
    add("سبب الفرضية", item.hypothesis_reason);
    if (!rows.length) return "";
    return '<details style="margin:12px 0;"><summary style="cursor:pointer;font-weight:700;">بيانات التنفيذ المنظمة</summary><div style="margin-top:10px;">' + rows.join("") + '</div></details>';
  }

  function videoAssetTypeLabel(type) {
    var labels = {
      image: "صورة",
      video: "فيديو",
      voiceover: "Voice-over",
      music: "موسيقى"
    };
    return labels[type] || type || "—";
  }

  function videoMediaModeLabel(mode) {
    var labels = {
      image_storyboard: "صور مرتبطة بمقاطع السكريبت",
      uploaded_only: "المواد المرفوعة فقط",
      uploaded_plus_auto: "استخدم المرفوع وكمل الناقص تلقائيًا",
      auto: "إنتاج تلقائي بالكامل"
    };
    return labels[mode] || labels.uploaded_plus_auto;
  }

  function formatBytes(bytes) {
    var n = Number(bytes || 0);
    if (n < 1024) return n + " B";
    if (n < 1024 * 1024) return (n / 1024).toFixed(1) + " KB";
    return (n / 1024 / 1024).toFixed(1) + " MB";
  }

  function videoJobStatusLabel(status) {
    var labels = {
      pending: "في انتظار عامل الفيديو",
      preparing: "تجهيز المواد",
      rendering: "جاري الرندر",
      uploading: "جاري رفع الفيديو",
      ready: "الفيديو جاهز",
      failed: "فشل الإنتاج",
      cancelled: "ملغي"
    };
    return labels[status] || status || "—";
  }

  function videoJobMissingFields(item) {
    var missing = [];
    if (item.content_format !== "video") missing.push("نوع المادة: فيديو");
    if (!item.script_text) missing.push("السكريبت");
    if (item.target_duration_min_seconds == null || item.target_duration_max_seconds == null) missing.push("المدة");
    if (!item.video_template) missing.push("قالب الإنتاج");
    return missing;
  }

  function brandLogoOptionsHtml(item, logos) {
    var selected = (item.cover_settings || {}).logo_variant || 'primary';
    var labels = { primary: 'النسخة الأولى', alternate: 'النسخة الثانية' };
    return '<div style="display:flex;gap:12px;flex-wrap:wrap;">' + Object.keys(labels).map(function (variant) {
      var logo = logos.filter(function (r) { return r.brand === item.brand && (r.variant || 'primary') === variant; })[0];
      return '<label style="display:block;padding:10px;border:1px solid var(--c-border);border-radius:8px;">' +
        '<input type="radio" name="brand-logo-variant" value="' + variant + '"' + (selected === variant ? ' checked' : '') + (logo ? '' : ' disabled') + '> ' + labels[variant] +
        (logo ? '<img data-brand-logo-variant="' + variant + '" alt="' + labels[variant] + '" style="display:block;width:150px;height:100px;object-fit:contain;background:#eee;">' : '<p>لم تُرفع هذه النسخة بعد</p>') + '</label>';
    }).join('') + '</div>';
  }

  function coverSettingsHtml(item, brandLogos) {
    var c = item.cover_settings || {};
    var brandName = item.brand === 'sono' ? 'سونو' : (item.brand === 'dr_dina' ? 'د. دينا' : 'غير محدد');
    return '<details style="margin:12px 0;"><summary>اقتراحات كفر الفيديو</summary>' +
      '<label style="display:block;margin:12px 0;"><input type="checkbox" id="cover-enabled"' + (c.enabled ? ' checked' : '') + '> جهّز 5 كفرات للاختيار منها</label>' +
      '<div class="field"><label for="cover-title">عنوان الكفر</label><input id="cover-title" maxlength="80" value="' + escapeHtml(c.title || item.title || '') + '"></div>' +
      '<div class="field"><label for="cover-position">مكان العنوان</label><select id="cover-position"><option value="bottom"' + (c.position !== 'top' ? ' selected' : '') + '>أسفل الصورة</option><option value="top"' + (c.position === 'top' ? ' selected' : '') + '>أعلى الصورة</option></select></div>' +
      '<div class="field"><label>لوجو البراند — ' + escapeHtml(brandName) + '</label>' +
      brandLogoOptionsHtml(item, brandLogos) + '</div>' +
      '<p>العنوان ومكانه يُستخدمان مع الإنتاج القادم. اختيار اللوجو يقتصر على نسختي هذا البراند.</p>' +
      '<button class="btn sm" id="save-cover-settings">حفظ إعدادات الكفر</button><span id="cover-settings-feedback" role="status"></span></details>';
  }

  function loadCoverChoices(host, job, refresh) {
    window.SSMPDDb.listVideoCoverCandidates(job.id).then(function (rows) {
      if (!host.isConnected || !rows.length) return;
      host.innerHTML = '<h4>اختار كفر الفيديو</h4><p>الكفر المختار محفوظ على Google Drive. تقدر تغيّره من هنا.</p>' +
        '<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(145px,1fr));gap:12px;">' + rows.map(function (c) {
          return '<div><img data-cover-preview="' + escapeHtml(c.id) + '" alt="اقتراح الكفر ' + c.candidate_index + '" style="width:100%;aspect-ratio:9/16;object-fit:contain;background:#132636;border-radius:8px;">' +
            '<button class="btn sm" style="width:100%;margin-top:6px;" data-select-cover="' + escapeHtml(c.id) + '"' + (job.selected_cover_id === c.id ? ' disabled' : '') + '>' +
            (job.selected_cover_id === c.id ? 'الكفر المختار' : 'اختيار الكفر ' + c.candidate_index) + '</button></div>';
        }).join('') + '</div><p data-cover-feedback role="status"></p>';
      rows.forEach(function (c) {
        window.SSMPDDb.getVideoAssetSignedUrl(c.storage_path).then(function (url) {
          var img = host.querySelector('[data-cover-preview="' + c.id + '"]');
          if (img && url) img.src = url;
        }).catch(function () { host.querySelector('[data-cover-feedback]').textContent = 'تعذر تحميل إحدى المعاينات. أعد فتح المادة.'; });
      });
      host.querySelectorAll('[data-select-cover]').forEach(function (btn) {
        btn.onclick = function () {
          host.querySelectorAll('[data-select-cover]').forEach(function (b) { b.disabled = true; });
          window.SSMPDDb.selectVideoCover(job.id, btn.getAttribute('data-select-cover')).then(refresh).catch(function (e) {
            host.querySelector('[data-cover-feedback]').textContent = e.message;
            host.querySelectorAll('[data-select-cover]').forEach(function (b) { b.disabled = b.getAttribute('data-select-cover') === job.selected_cover_id; });
          });
        };
      });
    }).catch(function (e) { if (host.isConnected) host.textContent = 'تعذر تحميل اقتراحات الكفر: ' + e.message; });
  }

  function watchVideoWorker(slot, item) {
    var host = slot.querySelector('[data-worker-live]');
    var stopped = false, timer = null;
    var observer = new MutationObserver(function () {
      if (!slot.isConnected || !host.isConnected) { stopped = true; clearTimeout(timer); observer.disconnect(); }
    });
    observer.observe(document.body, { childList: true, subtree: true });
    async function refresh() {
      try {
        var result = await Promise.all([
          window.SSMPDDb.listVideoJobsForContent(item.id),
          window.SSMPDDb.listVideoWorkerHeartbeats().catch(function () { return null; })
        ]);
        if (stopped || !host.isConnected) return;
        var job = (result[0] || [])[0], workers = result[1];
        var active = (workers || []).filter(function (w) { return Date.now() - new Date(w.last_seen_at).getTime() <= 120000; });
        var text = workers === null ? 'تعذر قراءة اتصال العامل. راجع تحديث قاعدة بيانات العامل.' :
          !active.length ? 'لا توجد نبضة اتصال حديثة من عامل الماك. شغّل العامل واترك الماك متصلًا بالإنترنت.' :
          active.some(function (w) { return w.status === 'working'; }) ? 'العامل متصل وينفذ مهمة.' :
          active.every(function (w) { return w.status === 'error'; }) ? 'العامل متصل وأبلغ عن خطأ. راجع شاشة العامل على الماك.' : 'العامل متصل.';
        if (job) text += ' حالة المهمة — ' + videoJobStatusLabel(job.status) + '.';
        if (job && job.status === 'pending') text += ' المهمة محفوظة. تحديث الحالة لا ينشئ طلبًا جديدًا.';
        if (job && job.status === 'pending' && active.length && Date.now() - new Date(job.created_at).getTime() > 120000) text += ' لو ظل الانتظار، نحتاج شاشة العامل لمعرفة سبب عدم استلام المهمة.';
        if (job && job.status === 'ready') text += ' اضغط تحديث العرض لفتح الناتج.';
        host.textContent = text;
      } catch (e) { if (host.isConnected) host.textContent = 'تعذر تحديث حالة المهمة. جرّب تحديث العرض.'; }
      finally { if (!stopped && host.isConnected) timer = setTimeout(refresh, 15000); }
    }
    refresh();
  }

  function renderVideoJobSection(slot, item) {
    if (!slot || item.content_format !== "video") return;

    slot.innerHTML = '<div class="section"><h4 style="margin:0;">🎬 إنتاج الفيديو</h4><div class="loading" style="margin-top:8px;">بيحمّل حالة الإنتاج…</div></div>';

    Promise.all([
      window.SSMPDDb.listVideoJobsForContent(item.id),
      window.SSMPDDb.listVideoAssetsForContent(item.id),
      window.SSMPDDb.listBrandLogos(),
      window.SSMPDDb.listVideoWorkerHeartbeats().catch(function () { return []; })
    ]).then(function (res) {
      var jobs = res[0] || [];
      var assets = res[1] || [];
      var brandLogos = (res[2] || []).filter(function (b) { return b.brand === item.brand; });
      var workers = res[3] || [];
      var latest = jobs.length ? jobs[0] : null;
      var missing = videoJobMissingFields(item);
      var mediaMode = item.video_media_mode || "uploaded_plus_auto";
      var musicMood = item.video_music_mood || "calm";
      var storyboardEditor = null;
      var studioEditor = null;
      var html = '<div class="section"><h4 style="margin:0 0 8px;">🎬 إنتاج الفيديو</h4>';
      var latestWorker = workers.length ? workers[0] : null;
      var workerSeenAt = latestWorker && latestWorker.last_seen_at ? new Date(latestWorker.last_seen_at) : null;
      var workerOnline = workerSeenAt && (Date.now() - workerSeenAt.getTime() <= 2 * 60 * 1000);
      if (latestWorker) {
        html += '<div style="border:1px solid ' + (workerOnline ? '#9fd5b1' : 'var(--c-border)') + ';border-radius:10px;padding:9px 10px;margin-bottom:12px;font-size:12px;">' +
          '<b>عامل الفيديو:</b> ' + (workerOnline ? 'متصل' : 'غير متصل') +
          ' <span style="color:var(--c-muted);">آخر نشاط: ' + escapeHtml(workerSeenAt.toLocaleString("ar-EG-u-nu-latn")) + '</span>' +
          (latestWorker.status ? ' <span style="color:var(--c-muted);">(' + escapeHtml(latestWorker.status === "working" ? "ينتج فيديو" : latestWorker.status === "error" ? "تحتاج مراجعة" : "في الانتظار") + ')</span>' : '') +
          '</div>';
      } else {
        html += '<div style="border:1px solid var(--c-border);border-radius:10px;padding:9px 10px;margin-bottom:12px;font-size:12px;color:var(--c-muted);">عامل الفيديو لم يسجل نشاطًا بعد.</div>';
      }

      html += '<div style="border:1px solid var(--c-border);border-radius:10px;padding:10px;margin-bottom:12px;">' +
        '<div style="font-weight:700;margin-bottom:8px;">📦 مواد الإنتاج <span style="font-size:11px;color:var(--c-muted);font-weight:400;">(اختياري)</span></div>' +
        '<div style="font-size:11px;color:var(--c-muted);margin-bottom:8px;">' + (mediaMode === 'studio_storyboard' ? 'اختر ملفًا أو مصدر توليد لكل مشهد بالأسفل. يمكن رفع تصوير الفريق هنا أو داخل المشهد. هذا المسار يحتاج تفعيل الاستوديو وتحديث العامل.' : mediaMode === 'image_storyboard' ? 'صور المشاهد تُرفع بجوار كل مقطع بالأسفل. يمكنك إضافة تعليق صوتي أو موسيقى هنا.' : 'ارفع صور/فيديو/Voice-over/موسيقى. النظام يعطيها الأولوية، ولو ناقص مواد يكمل تلقائيًا حسب الوضع المختار.') + '</div>' +
        '<div style="display:flex;gap:8px;flex-wrap:wrap;align-items:end;margin-bottom:8px;">' +
          '<div class="field" style="margin:0;min-width:220px;"><label>طريقة الإنتاج</label>' +
            '<select id="video-media-mode">' +
              '<option value="studio_storyboard"' + (mediaMode === 'studio_storyboard' ? ' selected' : '') + '>مونتاج تصوير الفريق + مشاهد مولدة</option>' +
              '<option value="image_storyboard"' + (mediaMode === 'image_storyboard' ? ' selected' : '') + '>فيديو من صور — صورة لكل مقطع</option>' +
              '<option value="uploaded_plus_auto"' + (mediaMode === "uploaded_plus_auto" ? " selected" : "") + '>المرفوع + لقطات من مكتبة الوسائط</option>' +
              '<option value="uploaded_only"' + (mediaMode === "uploaded_only" ? " selected" : "") + '>مونتاج تلقائي من الملفات المرفوعة فقط</option>' +
              '<option value="auto"' + (mediaMode === "auto" ? " selected" : "") + '>مونتاج تلقائي من مكتبة الوسائط</option>' +
            '</select>' +
          '</div>' +
          '<div class="field" style="margin:0;min-width:170px;"><label>موسيقى الفيديو</label>' +
            '<select id="video-music-mood">' +
              '<option value="calm"' + (musicMood === "calm" ? " selected" : "") + '>هادئة</option>' +
              '<option value="upbeat"' + (musicMood === "upbeat" ? " selected" : "") + '>حماسية</option>' +
              '<option value="serious"' + (musicMood === "serious" ? " selected" : "") + '>جادة</option>' +
            '</select>' +
          '</div>' +
          '<div class="field" style="margin:0;min-width:150px;"><label>نوع الملف</label>' +
            '<select id="video-asset-type">' +
              "<option value=\"image\"> <!--ssmpd-i18n:%D8%B5%D9%88%D8%B1%D8%A9-->صورة</option>" +
              "<option value=\"video\"> <!--ssmpd-i18n:%D9%81%D9%8A%D8%AF%D9%8A%D9%88-->فيديو</option>" +
              '<option value="voiceover">تعليق صوتي جاهز</option>' +
              '<option value="music">موسيقى</option>' +
            '</select>' +
          '</div>' +
          '<div class="field" style="margin:0;min-width:220px;flex:1;"><label>اختيار الملفات</label>' +
            '<input id="video-asset-files" type="file" multiple accept="image/*,video/*,audio/*">' +
          '</div>' +
          '<button class="btn sm" id="upload-video-assets-btn">⬆️ رفع</button>' +
        '</div>';

      if (!assets.length) {
        html += '<div style="font-size:11px;color:var(--c-muted);">لا توجد مواد مرفوعة لهذا الفيديو حتى الآن.</div>';
      } else {
        html += '<div style="display:flex;flex-direction:column;gap:6px;">';
        assets.forEach(function (a) {
          html += '<div style="display:flex;align-items:center;gap:8px;padding:7px 8px;border:1px solid var(--c-border);border-radius:8px;">' +
            '<span style="font-size:11px;font-weight:700;min-width:72px;">' + escapeHtml(a.asset_role === "legacy_logo" ? "لوجو سابق — مستبعد" : videoAssetTypeLabel(a.asset_type)) + '</span>' +
            '<span style="font-size:12px;flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;">' + escapeHtml(a.file_name) + '</span>' +
            '<span style="font-size:10px;color:var(--c-muted);">' + escapeHtml(formatBytes(a.file_size)) + '</span>' +
            '<button class="btn ghost sm" data-open-video-asset="' + escapeHtml(a.id) + "\"> <!--ssmpd-i18n:%D9%81%D8%AA%D8%AD-->فتح</button>" +
            '<button class="btn ghost sm" data-delete-video-asset="' + escapeHtml(a.id) + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button>" +
          '</div>';
        });
        html += '</div>';
      }
      html += '</div>';

      if (['image_storyboard','studio_storyboard'].includes(mediaMode)) html += '<div id="video-storyboard-slot"></div>';
      html += coverSettingsHtml(item, brandLogos);

      if (!latest) {
        html += '<div style="font-size:12px;color:var(--c-muted);margin-bottom:8px;">حوّل المسودة إلى Video Job مستقل ليقرأه عامل الفيديو على الماك لاحقًا.</div>';
        if (missing.length) {
          html += '<div class="err-msg">⚠️ لا يمكن إنشاء Video Job قبل اكتمال: ' + escapeHtml(missing.join("، ")) + '</div>';
        } else {
          html += '<div style="font-size:12px;margin-bottom:10px;"><b>القالب:</b> ' + escapeHtml(item.video_template) +
            " &nbsp; <b> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AF%D8%A9%3A-->المدة:</b> " + escapeHtml(item.target_duration_min_seconds + "–" + item.target_duration_max_seconds + " ث") + '</div>' +
            '<button class="btn sm" id="create-video-job-btn">إنتاج الفيديو</button>';
        }
      } else {
        var fallbackProgress = { pending: 0, preparing: 15, rendering: 55, uploading: 85, ready: 100 };
        var progressValue = latest.progress_percent == null ? (fallbackProgress[latest.status] || 0) : Math.max(0, Math.min(100, Number(latest.progress_percent)));
        var progressLabel = latest.progress_stage || (latest.status === "preparing" ? "تجهيز الملفات" : latest.status === "rendering" ? "إنتاج الفيديو والصوت" : latest.status === "uploading" ? "حفظ الفيديو والأغلفة" : latest.status === "ready" ? "اكتمل" : "في الانتظار");
        html += "<div style=\"font-size:12px;margin-bottom:6px;\"><b> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9%3A-->الحالة:</b> " + escapeHtml(videoJobStatusLabel(latest.status)) + '</div>' +
          '<div style="margin:8px 0 10px;"><div style="display:flex;justify-content:space-between;font-size:11px;margin-bottom:5px;"><span>' + escapeHtml(progressLabel) + '</span><b>' + progressValue + '%</b></div>' +
          '<div style="height:8px;background:#e7ebf3;border-radius:999px;overflow:hidden;"><div style="width:' + progressValue + '%;height:100%;background:#1746a2;border-radius:999px;transition:width .35s ease;"></div></div></div>' +
          '<div style="font-size:12px;margin-bottom:6px;"><b>القالب:</b> ' + escapeHtml(latest.video_template || "—") +
          " &nbsp; <b> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%AF%D8%A9%3A-->المدة:</b> " + escapeHtml((latest.duration_min_seconds == null ? "—" : latest.duration_min_seconds) + "–" +
          (latest.duration_max_seconds == null ? "—" : latest.duration_max_seconds) + " ث") + '</div>' +
          '<div style="font-size:11px;color:var(--c-muted);margin-bottom:8px;">تم إنشاء الـJob: ' +
          escapeHtml(new Date(latest.created_at).toLocaleString("ar-EG-u-nu-latn")) + '</div>';

        if (latest.status === "ready" && (latest.drive_video_url || latest.output_video_url)) {
          html += '<a class="btn sm" target="_blank" href="' + escapeHtml(latest.drive_video_url || latest.output_video_url) + '">▶️ فتح الفيديو النهائي</a>';
          if (latest.drive_folder_url) html += ' <a class="btn ghost sm" target="_blank" rel="noopener" href="' + escapeHtml(latest.drive_folder_url) + '">أرشيف Google Drive</a>';
          if (latest.cover_url) html += ' <a class="btn ghost sm" target="_blank" rel="noopener" href="' + escapeHtml(latest.cover_url) + '">فتح الغلاف</a>';
          if (!missing.length) {
            html += ' <button class="btn ghost sm" id="create-video-job-btn">🔁 إعادة إنتاج الفيديو</button>';
          }
        } else if (latest.status === "failed") {
          html += '<div class="err-msg">' + (latest.archive_status === "failed" ? "اكتمل الرندر وتعطلت الأرشفة" : "فشل الإنتاج") +
            (latest.error_message ? ': ' + escapeHtml(latest.error_message) : '') + '</div>';
          if (!missing.length) html += '<button class="btn sm" id="create-video-job-btn">🔁 إنشاء محاولة جديدة</button>';
        } else if (latest.status === "pending" && !missing.length) {
          html += '<p>بعد حفظ الإعدادات أو رفع المواد، حدّث المهمة لتستخدمها عند التشغيل.</p><button class="btn sm" id="create-video-job-btn">تحديث مهمة الانتظار</button>';
        } else if (latest.status === "cancelled" && !missing.length) {
          html += '<button class="btn sm" id="create-video-job-btn">🔁 إنشاء Video Job جديد</button>';
        } else {
          var progressText = latest.status === "preparing" ? "العامل يجهّز ملفات الفيديو الآن." :
            latest.status === "rendering" ? "جاري إنتاج الفيديو الآن." :
            latest.status === "uploading" ? "جاري حفظ الفيديو والأغلفة الآن." :
            "جاري تنفيذ الفيديو.";
          html += '<div style="font-size:12px;color:var(--c-muted);">' + progressText + '</div>';
        }
      }

      html += '</div>';
      html += '<div class="section"><p data-worker-live role="status">جاري فحص اتصال عامل الفيديو…</p><button class="btn ghost sm" data-refresh-video>تحديث العرض</button></div>';
      html += '<div id="video-cover-choices"></div>';
      slot.innerHTML = html;
      slot.querySelector('[data-refresh-video]').onclick = function () { renderVideoJobSection(slot, item); };
      watchVideoWorker(slot, item);
      if (mediaMode === 'studio_storyboard') {
        storyboardEditor = window.SSMPDStudioStoryboard.mount(slot.querySelector('#video-storyboard-slot'), item, assets, function (ready) { var button = slot.querySelector('#create-video-job-btn'); if (button) button.disabled = !ready || !!(studioEditor && studioEditor.isDirty()); });
      }
      if (mediaMode === 'image_storyboard') {
        storyboardEditor = window.SSMPDVideoStoryboard.mount(slot.querySelector('#video-storyboard-slot'), item, assets, function (ready) {
          var button = slot.querySelector('#create-video-job-btn'); if (button) button.disabled = !ready || !!(studioEditor && studioEditor.isDirty());
        });
        var typeSelect = slot.querySelector('#video-asset-type');
        typeSelect.querySelector('option[value="image"]').remove();
        typeSelect.querySelector('option[value="video"]').remove();
        slot.querySelector('#video-asset-files').accept = 'audio/*';
      }
      if (latest && latest.status === "ready" && latest.cover_settings && latest.cover_settings.enabled) {
        loadCoverChoices(slot.querySelector('#video-cover-choices'), latest, function () { renderVideoJobSection(slot, item); });
      }
      brandLogos.forEach(function (logo) {
        window.SSMPDDb.getBrandLogoUrl(logo.storage_path).then(function (url) {
          var img = slot.querySelector('[data-brand-logo-variant="' + (logo.variant || 'primary') + '"]');
          if (img) img.src = url;
        }).catch(function () {});
      });
      var saveCover = slot.querySelector('#save-cover-settings');
      saveCover.onclick = function () {
        var settings = {
          enabled: slot.querySelector('#cover-enabled').checked,
          title: slot.querySelector('#cover-title').value.trim(),
          position: slot.querySelector('#cover-position').value,
          logo_variant: (slot.querySelector('[name="brand-logo-variant"]:checked') || {}).value || 'primary'
        };
        var feedback = slot.querySelector('#cover-settings-feedback');
        if (settings.enabled && (!settings.title || !brandLogos.some(function (b) { return (b.variant || 'primary') === settings.logo_variant; }))) {
          feedback.textContent = 'اكتب العنوان واختر نسخة لوجو محفوظة لهذا البراند.'; return;
        }
        saveCover.disabled = true;
        var createJobButton = slot.querySelector('#create-video-job-btn');
        if (createJobButton) createJobButton.disabled = true;
        // Keep the rest of cover_settings: this used to erase the reel cover (cover_image_url) that was already saved.
        settings = Object.assign({}, item.cover_settings || {}, settings);
        window.SSMPDDb.updateContentItem(item.id, { cover_settings: settings }).then(function () {
          item.cover_settings = settings;
          feedback.textContent = 'تم حفظ إعدادات الكفر للإنتاج القادم.';
        }).catch(function (e) { feedback.textContent = e.message; }).then(function () {
          saveCover.disabled = false;
          if (createJobButton) createJobButton.disabled = !!(studioEditor && studioEditor.isDirty()) || (storyboardEditor ? !storyboardEditor.ready() : false);
        });
      };

      var mediaModeSelect = slot.querySelector("#video-media-mode");
      if (mediaModeSelect) {
        mediaModeSelect.onchange = function () {
          var mode = mediaModeSelect.value;
          mediaModeSelect.disabled = true;
          var changeMode;
          try {
            var boardApi = mode === 'studio_storyboard' ? window.SSMPDStudioStoryboard : window.SSMPDVideoStoryboard;
            var version = mode === 'studio_storyboard' ? 2 : 1;
            changeMode = ['image_storyboard','studio_storyboard'].includes(mode)
              ? window.SSMPDDb.saveVideoStoryboard(item.id, item.video_storyboard && item.video_storyboard.version === version && item.video_storyboard.source_script === item.script_text ? item.video_storyboard : boardApi.split(item))
              : window.SSMPDDb.updateContentItem(item.id, { video_media_mode: mode });
          } catch (e) { mediaModeSelect.disabled = false; mediaModeSelect.value = mediaMode; alert(e.message); return; }
          changeMode.then(function (updated) {
            if (updated.video_storyboard) item.video_storyboard = updated.video_storyboard;
            item.video_media_mode = mode;
            mediaModeSelect.disabled = false;
            renderVideoJobSection(slot, item);
          }).catch(function (e) {
            mediaModeSelect.disabled = false; mediaModeSelect.value = mediaMode;
            alert("خطأ: " + e.message);
          });
        };
      }

      var musicMoodSelect = slot.querySelector("#video-music-mood");
      if (musicMoodSelect) {
        musicMoodSelect.onchange = function () {
          var mood = musicMoodSelect.value;
          musicMoodSelect.disabled = true;
          window.SSMPDDb.updateContentItem(item.id, { video_music_mood: mood }).then(function () {
            item.video_music_mood = mood;
            musicMoodSelect.disabled = false;
            if (window.SSMPDToast) window.SSMPDToast.show("تم حفظ نوع موسيقى الفيديو", "success");
          }).catch(function (e) {
            musicMoodSelect.disabled = false;
            alert("خطأ: " + e.message);
          });
        };
      }

      var uploadBtn = slot.querySelector("#upload-video-assets-btn");
      if (uploadBtn) {
        uploadBtn.onclick = function () {
          var typeEl = slot.querySelector("#video-asset-type");
          var filesEl = slot.querySelector("#video-asset-files");
          var files = Array.prototype.slice.call((filesEl && filesEl.files) || []);
          var assetType = typeEl ? typeEl.value : "image";
          if (!files.length) { alert("اختار ملف واحد على الأقل"); return; }

          for (var i = 0; i < files.length; i++) {
            if (files[i].size > 50 * 1024 * 1024) {
              alert("الملف " + files[i].name + " أكبر من 50MB");
              return;
            }
            if ((assetType === "image" && files[i].type.indexOf("image/") !== 0) ||
                (assetType === "video" && files[i].type.indexOf("video/") !== 0) ||
                ((assetType === "voiceover" || assetType === "music") && files[i].type.indexOf("audio/") !== 0)) {
              alert("نوع الملف لا يطابق الاختيار: " + files[i].name);
              return;
            }
          }

          var me = window.SSMPDAuth.currentAdmin;
          uploadBtn.disabled = true;
          uploadBtn.textContent = "جاري الرفع…";

          var chain = Promise.resolve();
          files.forEach(function (file) {
            chain = chain.then(function () {
              return window.SSMPDDb.uploadVideoAsset(item.id, me.id, assetType, file);
            });
          });

          chain.then(function () {
            if (window.SSMPDToast) window.SSMPDToast.show("تم رفع مواد الإنتاج", "success");
            renderVideoJobSection(slot, item);
          }).catch(function (e) {
            uploadBtn.disabled = false;
            uploadBtn.textContent = "⬆️ رفع";
            alert("خطأ في الرفع: " + e.message);
          });
        };
      }

      slot.querySelectorAll("[data-open-video-asset]").forEach(function (btn) {
        btn.onclick = function () {
          var id = btn.getAttribute("data-open-video-asset");
          var asset = assets.filter(function (a) { return a.id === id; })[0];
          if (!asset) return;
          window.SSMPDDb.getVideoAssetSignedUrl(asset.storage_path).then(function (url) {
            if (url) window.open(url, "_blank");
          }).catch(function (e) { alert("خطأ: " + e.message); });
        };
      });

      slot.querySelectorAll("[data-delete-video-asset]").forEach(function (btn) {
        btn.onclick = function () {
          var id = btn.getAttribute("data-delete-video-asset");
          var asset = assets.filter(function (a) { return a.id === id; })[0];
          if (!asset) return;
          if (!confirm("حذف " + asset.file_name + "؟")) return;
          btn.disabled = true;
          window.SSMPDDb.deleteVideoAsset(asset).then(function () {
            renderVideoJobSection(slot, item);
          }).catch(function (e) {
            btn.disabled = false;
            alert("خطأ: " + e.message);
          });
        };
      });

      var createBtn = slot.querySelector("#create-video-job-btn");
      if (createBtn) {
        createBtn.onclick = function () {
          if (createBtn.disabled) return;
          if (studioEditor && studioEditor.isDirty()) { alert('احفظ السكريبت قبل الإنتاج.'); return; }
          if (storyboardEditor && !storyboardEditor.ready()) { alert('أكمل صور المشاهد واحفظ التعديلات قبل الإنتاج.'); return; }
          createBtn.disabled = true;
          var generated = ((item.video_storyboard || {}).scenes || []).filter(function (scene) { return item.video_media_mode === 'studio_storyboard' && ['ai_image','ai_video'].includes(scene.source); });
          if (generated.length && !window.confirm('هذه المهمة ستولد ' + generated.filter(function(s){return s.source==='ai_image';}).length + ' صور و' + generated.filter(function(s){return s.source==='ai_video';}).length + ' مقاطع باستخدام رصيد خدمة التوليد على العامل. إرسال المهمة؟')) { createBtn.disabled = false; return; }
          createBtn.textContent = "جاري إرسال مهمة الإنتاج…";
          window.SSMPDDb.createVideoJob(item.id).then(function () {
            if (window.SSMPDToast) window.SSMPDToast.show("تم إنشاء Video Job — جاهز لطابور عامل الفيديو", "success");
            renderVideoJobSection(slot, item);
          }).catch(function (e) {
            createBtn.disabled = storyboardEditor ? !storyboardEditor.ready() : false;
            createBtn.textContent = "🎬 إنشاء Video Job";
            alert("خطأ: " + e.message);
          });
        };
      }
      if (window.SSMPDVideoStudio) studioEditor = window.SSMPDVideoStudio.enhance(slot, item, assets, jobs, function () { renderVideoJobSection(slot, item); }, function () { return storyboardEditor && storyboardEditor.isDirty && storyboardEditor.isDirty(); });
    }).catch(function (e) {
      slot.innerHTML = '<div class="err-msg">تعذر تحميل Video Jobs: ' + escapeHtml(e.message) + '</div>';
    });
  }

  function render(container) {
    var me = window.SSMPDAuth.currentAdmin;
    container.innerHTML = "<div class=\"loading\"> <!--ssmpd-i18n:%D8%A8%D9%8A%D8%AD%D9%85%D9%91%D9%84%E2%80%A6-->بيحمّل…</div>";

    Promise.all([
      window.SSMPDDb.listContentItems({ createdBy: me.id }),
      window.SSMPDDb.listAllComments(),
      window.SSMPDDb.listMyCommentReads(me.id)
    ]).then(function (res) {
      var items = res[0];
      var stats = C.computeCommentStats(res[1], res[2], me.id);

      var html = '<div style="display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap;margin-bottom:16px;">' +
        "<h2> <!--ssmpd-i18n:%D8%A5%D9%86%D8%AA%D8%A7%D8%AC%20%D8%A7%D9%84%D9%85%D8%AD%D8%AA%D9%88%D9%89-->إنتاج المحتوى</h2><div style=\"display:flex;gap:8px;flex-wrap:wrap;\"><button class=\"btn ghost\" id=\"idea-bank-btn\"> <!--ssmpd-i18n:%D8%A8%D9%86%D9%83%20%D8%A7%D9%84%D8%A3%D9%81%D9%83%D8%A7%D8%B1-->بنك الأفكار</button><button class=\"btn\" id=\"new-content-btn\">+ فكرة/محتوى جديد</button></div></div>";

      html += '<div class="section"><h3>كل المواد بتاعتي (' + items.length + ')</h3>';
      if (!items.length) {
        html += '<div class="empty-state">لسه مفيش محتوى — ابدأ بفكرة جديدة</div>';
      } else {
        html += "<table class=\"simple\"><thead><tr><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%86%D9%88%D8%A7%D9%86-->العنوان</th><th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AD%D8%A7%D9%84%D8%A9-->الحالة</th><th>آخر تحديث</th><th></th></tr></thead><tbody>";
        items.forEach(function (i) {
          var titleOpenAttr = i.stage === "published" ? 'data-published-open="' + i.id + '"' : 'data-open="' + i.id + '"';
          html += '<tr><td>' + W.contentFormatBadgeHtml(i) + '<span class="link-open" ' + titleOpenAttr + '>' + escapeHtml(i.title) + '</span>' + W.brandBadgeHtml(i.brand) + W.specialtyBadgeHtml(i.specialty) + '</td>' +
            '<td><span class="status-pill ' + stagePillClass(i.stage) + '">' + W.stageLabel(i.stage) + '</span></td>' +
            '<td>' + new Date(i.updated_at).toLocaleDateString("ar-EG-u-nu-latn") + '</td>' +
            '<td><button class="btn ghost sm" data-open="' + i.id + "\"> <!--ssmpd-i18n:%D9%81%D8%AA%D8%AD-->فتح</button> " + C.commentButtonHtml(i.id, stats) + '</td></tr>';
        });
        html += '</tbody></table>';
      }
      html += '</div>';

      container.innerHTML = html;
      if (window.SSMPDOpsPanels && window.SSMPDOpsPanels.weeklyPlanBar) window.SSMPDOpsPanels.weeklyPlanBar(container);

      document.getElementById("new-content-btn").onclick = openCreateModal;
      document.getElementById("idea-bank-btn").onclick = function () {
        if (window.SSMPDContentAI) window.SSMPDContentAI.openIdeaBank();
      };
      container.querySelectorAll("[data-published-open]").forEach(function (btn) {
        btn.onclick = function () {
          var id = btn.getAttribute("data-published-open");
          var item = items.filter(function (x) { return x.id === id; })[0];
          if (!item) return;
          W.openPublishedPostOptions(item, function () { openViewModal(id); });
        };
      });
      container.querySelectorAll("[data-open]").forEach(function (btn) {
        btn.onclick = function () { openViewModal(btn.getAttribute("data-open")); };
      });
      container.querySelectorAll("[data-comment]").forEach(function (btn) {
        btn.onclick = function () { openViewModal(btn.getAttribute("data-comment")); };
      });
    }).catch(function (e) {
      container.innerHTML = '<div class="err-msg">خطأ: ' + e.message + '</div>';
    });
  }

  function openCreateModal() {
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>فكرة/محتوى جديد</h3>' +
      '<button class="modal-close">×</button></div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%B9%D9%86%D9%88%D8%A7%D9%86-->العنوان</label><input id=\"cf-title\" placeholder=\"عنوان المحتوى\"></div>" +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D9%85%D8%A7%D8%AF%D8%A9%20%D8%AF%D9%8A%20%D9%84%D8%B5%D9%81%D8%AD%D8%A9-->المادة دي لصفحة</label>" + W.brandSelectHtml("cf-brand", "") + '</div>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AA%D8%AE%D8%B5%D8%B5-->التخصص</label>" + W.specialtySelectHtml("cf-specialty", "") + '</div>' +
      '<div class="field"><label>نص المحتوى</label><textarea id="cf-body" placeholder="اكتب الفكرة والنص..."></textarea></div>' +
      (window.SSMPDDesignInputs ? window.SSMPDDesignInputs.createHtml() : '') +
      window.SSMPDDoctorContent.html() + window.SSMPDDinaContent.html() + window.SSMPDBeforeAfterContent.html() + window.SSMPDCarouselContent.html() + window.SSMPDDailyClinics.html() +
      W.contentIntelligencePanelHtml() +
      '<div class="content-ai-actions"><button type="button" class="btn" id="cf-ai-generate">توليد ٣ أفكار بالذكاء الاصطناعي</button><button type="button" class="btn ghost" id="cf-ai-import">استيراد رد الوكيل يدويًا</button></div>' +
      structuredFieldsHtml() +
      '<div style="text-align:left;margin-top:10px;"><button class="btn" id="cf-submit">إرسال للاعتماد الأولي</button> ' +
      '<button class="btn ghost" id="cf-draft">حفظ كمسودة</button></div></div>';
    document.body.appendChild(backdrop);
    backdrop.querySelector(".modal-close").onclick = function () { if(!submitting)backdrop.remove(); };
    backdrop.onclick = function (e) { if (e.target === backdrop&&!submitting) backdrop.remove(); };

    W.wireContentIntelligence(backdrop, function () { return document.getElementById("cf-specialty").value; });
    window.SSMPDDoctorContent.wire(backdrop); window.SSMPDDinaContent.wire(backdrop); window.SSMPDBeforeAfterContent.wire(backdrop); window.SSMPDCarouselContent.wire(backdrop); window.SSMPDDailyClinics.wire(backdrop);
    var importAgentBtn = document.getElementById("cf-import-agent");
    if (importAgentBtn) importAgentBtn.onclick = function () { openAgentImportModal(backdrop); };
    document.getElementById("cf-ai-generate").onclick = function () {
      if (window.SSMPDContentAI) window.SSMPDContentAI.openGenerator();
    };
    document.getElementById("cf-ai-import").onclick = function () { openAgentImportModal(backdrop); };
    document.getElementById("cf-specialty").addEventListener("change", function () {
      W.refreshContentIntelligence(backdrop, function () { return document.getElementById("cf-specialty").value; });
    });

    var dailyCreated=null, dailySaved=false, submitting=false;
    async function submit(stage) {
      if(submitting)return;
      var title = document.getElementById("cf-title").value.trim();
      var body = document.getElementById("cf-body").value.trim();
      var brand = document.getElementById("cf-brand").value;
      var specialty = document.getElementById("cf-specialty").value;
      var advertisingObjective = valueOrNull("ci-objective");
      var contentFormat = valueOrNull("ci-format");
      var topicService = valueOrNull("ci-topic");
      var durationMin = intOrNull("cf-duration-min");
      var durationMax = intOrNull("cf-duration-max");
      if (durationMin != null && durationMax != null && durationMax < durationMin) {
        alert("أقصى مدة لازم تكون أكبر من أو تساوي أقل مدة");
        return;
      }
      if (!title) { alert("اكتب عنوان الأول"); return; }
      if (!brand) { alert("اختر المادة دي لصفحة سونو ولا د.دينا"); return; }
      var doctorBrief;try{doctorBrief=window.SSMPDDoctorContent.current(true);}catch(e){alert(e.message);return;}
      if(doctorBrief)contentFormat="image_post";
      var agentRaw=valueOrNull("cf-agent-raw");
      if(doctorBrief)agentRaw=JSON.stringify(window.SSMPDDoctorContent.metadata(agentRaw,doctorBrief));
      else if(agentRaw){try{var plainRaw=JSON.parse(agentRaw);if(plainRaw.content_kind==="doctor_intro"){delete plainRaw.content_kind;delete plainRaw.doctor_brief;agentRaw=JSON.stringify(plainRaw);}}catch(e){}}
      var dinaBrief;try{dinaBrief=window.SSMPDDinaContent.current(true);}catch(e){alert(e.message);return;}
      if(dinaBrief){contentFormat="image_post";agentRaw=JSON.stringify(window.SSMPDDinaContent.metadata(agentRaw,dinaBrief));}
      else if(agentRaw){try{var nonDinaRaw=JSON.parse(agentRaw);if(nonDinaRaw.dina_brief){delete nonDinaRaw.dina_brief;agentRaw=JSON.stringify(nonDinaRaw);}}catch(ignore){}}
      var baBrief;try{baBrief=window.SSMPDBeforeAfterContent.current(true);}catch(e){alert(e.message);return;}
      if(baBrief){contentFormat="image_post";agentRaw=JSON.stringify(window.SSMPDBeforeAfterContent.metadata(agentRaw,baBrief));}
      else if(agentRaw){try{var rawBA=JSON.parse(agentRaw);delete rawBA.before_after_brief;if(rawBA.content_kind==="before_after")delete rawBA.content_kind;agentRaw=JSON.stringify(rawBA);}catch(ignore){}}
      var carouselBrief;try{carouselBrief=window.SSMPDCarouselContent.current(true);}catch(e){alert(e.message);return;}
      if(carouselBrief&&dinaBrief){alert("اختار كاروسيل أو قالب من قوالب د. دينا، مش الاتنين.");return;}
      if(carouselBrief){contentFormat="carousel";agentRaw=JSON.stringify(window.SSMPDCarouselContent.metadata(agentRaw,carouselBrief));}
      var dailyBrief, dailyPrepared;
      var inputsError = window.SSMPDDesignInputs ? window.SSMPDDesignInputs.pendingError(backdrop) : "";
      if (inputsError) { alert(inputsError); return; }
      var claudeChoice = window.SSMPDDesignInputs ? window.SSMPDDesignInputs.createChoice(backdrop) : { direct: false, kind: "" };
      if (claudeChoice.direct && contentFormat === "video") { alert("تصميم Claude المباشر للبوست والكاروسيل بس. شيل العلامة أو غيّر نوع المحتوى."); return; }
      submitting=true;backdrop.querySelectorAll('#cf-submit,#cf-draft').forEach(function(b){b.disabled=true;});backdrop.querySelector('.modal').inert=true;
      try{dailyBrief=window.SSMPDDailyClinics.current(true);if(dailyBrief){dailyPrepared=await window.SSMPDDailyClinics.prepare();dailyBrief=dailyPrepared.brief;contentFormat="image_post";agentRaw=JSON.stringify(window.SSMPDDailyClinics.metadata(agentRaw,dailyBrief));}else if(agentRaw){var nonDaily;try{nonDaily=JSON.parse(agentRaw);}catch(ignore){}if(nonDaily&&nonDaily.content_kind==='daily_clinics'){delete nonDaily.content_kind;delete nonDaily.daily_clinics_brief;agentRaw=JSON.stringify(nonDaily);}}}catch(e){submitting=false;backdrop.querySelector('.modal').inert=false;backdrop.querySelectorAll('#cf-submit,#cf-draft').forEach(function(b){b.disabled=false;});alert(e.message);return;}
      if(dailyBrief&&!body)body=window.SSMPDDailyClinics.description(dailyBrief);
      var me = window.SSMPDAuth.currentAdmin;
      (dailyCreated?Promise.resolve(dailyCreated):window.SSMPDDb.createContentItem({
        title: title,
        body: body,
        stage: dailyBrief?"idea_selection":stage,
        created_by: me.id,
        brand: brand,
        specialty: specialty || null,
        advertising_objective: advertisingObjective,
        content_format: contentFormat,
        topic_service: topicService,
        hook_text: valueOrNull("cf-hook"),
        content_angle: valueOrNull("cf-angle"),
        script_text: valueOrNull("cf-script"),
        caption_text: valueOrNull("cf-caption") || (dailyBrief?"مواعيد العيادات اليومية بمركز عيادات سونو التخصصية.\nتفاصيل الأطباء والمواعيد موضحة في التصميم.":null),
        cta_type: valueOrNull("cf-cta-type"),
        cta_text: valueOrNull("cf-cta-text"),
        target_duration_min_seconds: durationMin,
        target_duration_max_seconds: durationMax,
        video_template: valueOrNull("cf-video-template"),
        hypothesis_reason: valueOrNull("cf-hypothesis"),
        agent_raw_output: agentRaw
      }))
        .then(async function (row) {
          if(dailyBrief){
            dailyCreated=row;
            if(!dailySaved){
              var saved=await window.SSMPDDailyClinics.attach(row,dailyPrepared,null);
              Object.assign(row,saved.item);dailySaved=true;
            }
            if(stage!==row.stage)Object.assign(row,await window.SSMPDDb.updateContentItem(row.id,{stage:stage}));
          }
          if (window.SSMPDDesignInputs && contentFormat !== "video") {
            var failedInputs = await window.SSMPDDesignInputs.uploadPending(backdrop, row.id, me.id).catch(function () { return ["المرفقات"]; });
            if (failedInputs.length) alert("المادة اتحفظت، بس المرفقات دي ما اترفعتش: " + failedInputs.join("، ") + ". افتح المادة وارفعها من صندوق «مرفقات لتصميم Claude».");
          }
          // تصميم Claude مباشرة: عند «إرسال» (مش مسودة) ولغير الفيديو ولغير قالب العيادات اليومية اللي ليه تصميمه
          if (claudeChoice.direct && stage === "initial_approval" && contentFormat !== "video" && !dailyBrief) {
            try {
              var claudeNote = (window.SSMPDCarouselContent && window.SSMPDCarouselContent.designNote(row)) || (claudeChoice.kind === "offer" ? JSON.stringify({ task: "offer" }) : null);
              await window.SSMPDDb.requestClaudeDesignDirect(row.id, "photo", claudeNote);
              window.SSMPDDb.logActivity({ content_id: row.id, actor_id: me.id, action: "طلب تصميم Claude مباشر", from_stage: stage, to_stage: "in_design" }).catch(function () {});
              if (window.SSMPDToast) window.SSMPDToast.show("المادة راحت لـ Claude للتصميم — هتظهر في الاعتماد النهائي", "success");
            } catch (e) {
              alert("المادة اتحفظت واتبعتت للاعتماد الأولي العادي، بس طلب تصميم Claude المباشر ما اتسجلش: " + e.message);
            }
          }
          window.SSMPDDrive.logIdea(row.id, title).catch(function () {});
          window.SSMPDDb.logUsageActivity(me.id, "إنشاء مادة محتوى", title, "content", row.id).catch(function () {});
          return window.SSMPDDb.logActivity({ content_id: row.id, actor_id: me.id, action: "إنشاء", from_stage: null, to_stage: stage });
        }).then(function () {
          backdrop.remove();
          render(document.getElementById("view-container"));
        }).catch(function (e) {
          if(dailyCreated){backdrop.querySelector('#daily-clinics-fields').inert=true;backdrop.querySelectorAll('input,select,textarea').forEach(function(el){el.disabled=true;});}
          alert((dailyCreated?"تم إنشاء المسودة، لكن لم تكتمل العملية. أعد الضغط للحفظ على نفس المسودة دون تكرارها، أو افتحها من قائمة المحتوى. ":"خطأ: ")+e.message);
        }).finally(function(){submitting=false;backdrop.querySelector('.modal').inert=false;backdrop.querySelectorAll('#cf-submit,#cf-draft').forEach(function(b){b.disabled=false;});});
    }
    document.getElementById("cf-submit").onclick = function () { submit("initial_approval"); };
    document.getElementById("cf-draft").onclick = function () { submit("idea_selection"); };
  }

  function openViewModal(id) {
    window.SSMPDDb.getContentItem(id).then(function (item) {
      var me = window.SSMPDAuth.currentAdmin;
      var backdrop = document.createElement("div");
      backdrop.className = "modal-backdrop";
      backdrop.innerHTML = '<div class="modal"><div class="modal-head"><h3>' + escapeHtml(item.title) + W.brandBadgeHtml(item.brand) + W.specialtyBadgeHtml(item.specialty) + '</h3>' +
        '<button class="modal-close">×</button></div>' +
      W.contentFormatDetailsHtml(item) +
        '<div class="status-pill ' + stagePillClass(item.stage) + '" style="margin-bottom:12px;">' + W.stageLabel(item.stage) + '</div>' +
        '<p style="white-space:pre-wrap;">' + escapeHtml(item.body || "") + '</p>' +
        structuredDetailsHtml(item) +
        (window.SSMPDSources ? window.SSMPDSources.sectionHtml(item) : '') +
        (item.content_format === "video" ? '<div id="video-job-slot"></div>' : '<div id="design-job-slot"></div>' + (window.SSMPDDesignInputs ? window.SSMPDDesignInputs.html(item) : '')) +
        (item.design_file_url ? '<p><a href="' + item.design_file_url + '" target="_blank" class="btn ghost sm">فتح ملف التصميم</a></p>' : '') +
        '<div style="margin:10px 0;">' + W.itemActionsHtml(item, me) + '</div>' +
        W.draftSubmissionHtml(item, me) +
        W.metaLinksSectionHtml(item) +
        '<div id="comments-slot"></div></div>';
      document.body.appendChild(backdrop);
      backdrop.querySelector(".modal-close").onclick = function () { backdrop.remove(); };
      backdrop.onclick = function (e) { if (e.target === backdrop) backdrop.remove(); };
      W.wireItemActions(backdrop, item, function () { render(document.getElementById("view-container")); });
      W.wireMetaLinksSection(backdrop, item, me);
      if (window.SSMPDSources) window.SSMPDSources.wireSection(backdrop, item, me);
      W.wireDraftSubmission(backdrop, item, function () { backdrop.remove(); render(document.getElementById("view-container")); });
      renderVideoJobSection(backdrop.querySelector("#video-job-slot"), item);
      window.SSMPDDesignStudio.mount(backdrop.querySelector("#design-job-slot"), item);
      if (window.SSMPDDesignInputs) window.SSMPDDesignInputs.wire(backdrop, item);

      window.SSMPDDb.listAdminsBasic().then(function (admins) {
        var map = {}; admins.forEach(function (a) { map[a.id] = a; });
        window.SSMPDComments.render(document.getElementById("comments-slot"), item.id, map);
      });
    });
  }

  window.SSMPDRenderProduction = { render: render, renderVideoJobSection: renderVideoJobSection, parseAgentHypotheses: parseAgentHypotheses };
})();







