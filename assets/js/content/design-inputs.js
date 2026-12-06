/* SSMPD — ملفات مرفقة بطلب تصميم Claude Creative:
   «صور أو فيديو تتستخدم في التصميم» + «مثال للشكل المطلوب». الموظف يرفعها وهو بيعمل المحتوى،
   وClaude بيقراها مع الطلب (جدول claude_design_inputs + bucket video-inputs).
   المالك 2026-12-06: الخانتين بيقبلوا فيديو كمان (MP4/MOV) لحد 50MB ودقيقة، برفع فيه شريط تقدّم وإلغاء و«جرّب تاني»،
   والفيديو بيشتغل في نافذة. مسار الفيديو فيه «-video-» علشان مهمة Claude تعرف تتجاهله. التصور:
   docs/ui-references/mockups/video-attachments.html */
(function () {
  "use strict";
  var KINDS = { use: "صور أو فيديو تتستخدم في التصميم", reference: "مثال للشكل المطلوب" };
  var IMG_MAX = 20 * 1024 * 1024, VID_MAX = 50 * 1024 * 1024, VID_SEC = 60, WARN_AT = 25 * 1024 * 1024;
  var MAX = IMG_MAX; // kept for any old caller
  var ACCEPT = "image/jpeg,image/png,image/webp,video/mp4,video/quicktime,video/x-m4v,video/webm,.mp4,.mov,.m4v,.webm";
  var HINT = "صور JPG أو PNG أو WebP لحد 20MB · فيديو MP4 أو MOV لحد 50MB ومدته لحد دقيقة";
  var I = {
    x: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M18 6 6 18M6 6l12 12"/></svg>',
    up: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 16V4M6 10l6-6 6 6M4 20h16"/></svg>',
    spark: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3v4M12 17v4M3 12h4M17 12h4M6 6l2.5 2.5M15.5 15.5 18 18M6 18l2.5-2.5M15.5 8.5 18 6"/></svg>',
    play: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 4.5v15l12-7.5z"/></svg>',
    img: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="2"/><path d="m21 16-5-5-9 9"/></svg>',
    wifi: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M2 9a15 15 0 0 1 20 0M5 13a10 10 0 0 1 14 0M8.5 16.5a5 5 0 0 1 7 0"/><circle cx="12" cy="20" r="1"/></svg>',
    warn: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 3 2 20h20zM12 10v4M12 17h.01"/></svg>',
    retry: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 12a8 8 0 1 0 2.4-5.7L4 8.5M4 4v4.5h4.5"/></svg>',
    check: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="m5 12 5 5 9-10"/></svg>',
    out: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg>'
  };
  function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
  function num(t) { return '<span class="ci-num">' + esc(t) + "</span>"; }
  function extOf(name) { var m = /\.([a-z0-9]{2,5})$/i.exec(String(name || "")); return m ? m[1].toLowerCase() : ""; }
  // الاسم العربي في <bdi> والامتداد شارة صغيرة لوحده — مفيش انقلاب «jpg.صورة».
  function fname(name) {
    var s = String(name || ""), e = extOf(s), base = e ? s.slice(0, -(e.length + 1)) : s;
    return '<span class="ci-name"><bdi>' + esc(base || s) + "</bdi>" + (e ? '<span class="ci-ext">' + esc(e) + "</span>" : "") + "</span>";
  }
  function isVideo(file) {
    var t = (file && file.type) || "";
    return /^video\//.test(t) || (!t && /^(mp4|mov|m4v|webm)$/.test(extOf(file && file.name)));
  }
  function isVideoRow(r) { return /-video-/.test(String(r && r.storage_path || "")) || /^(mp4|mov|m4v|webm)$/.test(extOf(r && (r.file_name || r.storage_path))); }
  function mb(bytes) {
    var n = Number(bytes) || 0;
    return n >= 1024 * 1024 ? (n / 1024 / 1024).toLocaleString("en-US", { maximumFractionDigits: 1 }) + " MB" : Math.max(1, Math.round(n / 1024)).toLocaleString("en-US") + " KB";
  }
  function dur(sec) { if (!(sec > 0)) return ""; var s = Math.round(sec); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); }
  // مدة الفيديو من الـmetadata في المتصفح قبل الرفع. لو المتصفح مقدرش يقراها (نوع ترميز مش مدعوم) بنكمّل من غير مدة.
  function probe(file) {
    return new Promise(function (resolve) {
      if (!window.URL || !URL.createObjectURL) return resolve(null);
      var v = document.createElement("video"), url = URL.createObjectURL(file), done = false;
      function end(d) { if (done) return; done = true; try { v.removeAttribute("src"); v.load(); } catch (e) {} URL.revokeObjectURL(url); resolve(d); }
      v.preload = "metadata"; v.muted = true;
      v.onloadedmetadata = function () { end(isFinite(v.duration) ? v.duration : null); };
      v.onerror = function () { end(null); };
      setTimeout(function () { end(null); }, 8000);
      v.src = url;
    });
  }
  // بيرجّع {file, video, duration, error}
  function check(file) {
    var video = isVideo(file);
    if (!video && !/^image\/(jpeg|png|webp)$/.test(file.type || "")) return Promise.resolve({ file: file, error: "الملف «" + file.name + "» مش صورة ولا فيديو. المسموح: صور JPG أو PNG أو WebP، وفيديو MP4 أو MOV." });
    if (!video) return Promise.resolve(file.size > IMG_MAX ? { file: file, error: "الصورة «" + file.name + "» أكبر من 20MB." } : { file: file, video: false });
    if (file.size > VID_MAX) return Promise.resolve({ file: file, error: "الفيديو «" + file.name + "» حجمه " + mb(file.size) + " — الحد 50MB. قصّره أو صدّره بجودة أقل." });
    return probe(file).then(function (d) {
      if (d && d > VID_SEC + 0.5) return { file: file, error: "الفيديو «" + file.name + "» مدته " + dur(d) + " — الحد دقيقة. قصّره وارفعه تاني." };
      return { file: file, video: true, duration: d };
    });
  }
  // نوع الملف لازم يكون معروف علشان الـbucket يقبله (بعض الموبايلات بتبعت MOV من غير نوع).
  function typed(file) {
    if (file.type || !isVideo(file)) return file;
    var t = { mp4: "video/mp4", mov: "video/quicktime", m4v: "video/x-m4v", webm: "video/webm" }[extOf(file.name)];
    try { return new File([file], file.name, { type: t }); } catch (e) { return file; }
  }
  // تصغير الصورة في المتصفح قبل الرفع (أقصى ضلع 1800px) عشان التخزين يفضل خفيف. أي فشل = نرفع الأصل. الفيديو بيترفع زي ما هو.
  function shrink(file) {
    if (isVideo(file)) return Promise.resolve(typed(file));
    if (file.size <= 600 * 1024 || !window.URL || !document.createElement("canvas").toBlob) return Promise.resolve(file);
    return new Promise(function (resolve) {
      var img = new Image(), url = URL.createObjectURL(file);
      img.onerror = function () { URL.revokeObjectURL(url); resolve(file); };
      img.onload = function () {
        URL.revokeObjectURL(url);
        var scale = Math.min(1, 1800 / Math.max(img.naturalWidth, img.naturalHeight));
        var c = document.createElement("canvas");
        c.width = Math.round(img.naturalWidth * scale); c.height = Math.round(img.naturalHeight * scale);
        var ctx = c.getContext("2d");
        if (!ctx) return resolve(file);
        ctx.drawImage(img, 0, 0, c.width, c.height);
        var png = file.type === "image/png"; // PNG بيفضل PNG عشان الشفافية (لوجوهات)
        c.toBlob(function (blob) {
          if (!blob || blob.size >= file.size) return resolve(file);
          var name = png ? file.name : String(file.name || "image").replace(/\.[^.]+$/, "") + ".jpg";
          try { resolve(new File([blob], name, { type: png ? "image/png" : "image/jpeg" })); } catch (e) { resolve(file); }
        }, png ? "image/png" : "image/jpeg", 0.85);
      };
      img.src = url;
    });
  }

  // ---------- tiles ----------
  function thumbHtml(video, durSec, src) {
    if (!video) return '<div class="ci-thumb">' + (src ? '<img alt="" src="' + esc(src) + '">' : I.img) + "</div>";
    return '<div class="ci-thumb vid">' + (src ? '<video muted playsinline preload="metadata" src="' + esc(src) + '#t=0.1"></video>' : "") +
      '<span class="ci-play">' + I.play + "</span>" + (durSec ? '<span class="ci-dur ci-num">' + dur(durSec) + "</span>" : "") + "</div>";
  }
  function warnPill(size, video) { return video && size > WARN_AT ? '<span class="ci-pill orange" data-ci-warn>' + I.wifi + "الفيديو كبير — يفضّل واي فاي</span>" : ""; }
  // بلاطة ملف لسه مارفعناهوش (نموذج الإنشاء)
  function pendingTile(p, i) {
    return '<div class="ci-tile" data-ci-pending-tile="' + i + '">' + thumbHtml(p.video, p.duration, p.preview) +
      '<div class="ci-main">' + fname(p.file.name) + '<div class="ci-bar" data-ci-bar hidden><i></i></div>' +
      '<span class="ci-meta" data-ci-meta>' + num(mb(p.file.size)) + " · هيترفع مع حفظ المادة</span>" +
      (warnPill(p.file.size, p.video) ? '<span class="ci-act">' + warnPill(p.file.size, p.video) + "</span>" : "") + "</div>" +
      '<button type="button" class="ci-x" data-ci-remove="' + i + '" aria-label="شيل الملف">' + I.x + "</button></div>";
  }
  // بلاطة رفع شغّال / وقف (صندوق المادة المتسجلة)
  function upTile(u) {
    var body = fname(u.file.name);
    if (u.state === "fail") {
      body += '<span class="ci-meta">' + num(mb(u.file.size)) + '</span><span class="ci-act"><span class="ci-pill red">' + I.warn + esc(u.reason || "الرفع وقف — النت قطع") + "</span>" +
        '<button type="button" class="ci-sbtn soft" data-ci-retry="' + u.id + '">' + I.retry + "جرّب تاني</button></span>";
      return '<div class="ci-tile" data-ci-up="' + u.id + '">' + thumbHtml(u.video, u.duration, u.preview) + '<div class="ci-main">' + body + "</div>" +
        '<button type="button" class="ci-x" data-ci-dismiss="' + u.id + '" aria-label="شيل الملف">' + I.x + "</button></div>";
    }
    body += '<div class="ci-bar"><i style="width:' + (u.pct || 0) + '%"></i></div><span class="ci-meta">' + num((u.pct || 0) + "%") + " · " + num(mb(u.file.size)) + "</span>" +
      (warnPill(u.file.size, u.video) ? '<span class="ci-act">' + warnPill(u.file.size, u.video) + "</span>" : "");
    return '<div class="ci-tile" data-ci-up="' + u.id + '">' + thumbHtml(u.video, u.duration, u.preview) + '<div class="ci-main">' + body + "</div>" +
      '<button type="button" class="ci-x" data-ci-cancel="' + u.id + '" aria-label="إلغاء الرفع">' + I.x + "</button></div>";
  }
  function preview(p) { try { p.preview = URL.createObjectURL(p.file); } catch (e) { p.preview = ""; } return p; }

  // ---------- player ----------
  function openPlayer(name, url, video) {
    var scrim = document.createElement("div");
    scrim.className = "ci-scrim"; scrim.setAttribute("data-ci-player", "");
    scrim.innerHTML = '<div class="ci-player" role="dialog" aria-modal="true" aria-label="' + esc(name) + '">' +
      '<div class="ci-p-head"><b>' + fname(name) + '</b><button type="button" class="ci-x" data-ci-player-close aria-label="قفل">' + I.x + "</button></div>" +
      (video ? '<video controls playsinline preload="metadata" src="' + esc(url) + '"></video>' : '<img alt="" src="' + esc(url) + '">') +
      '<div class="ci-p-foot"><a class="ci-sbtn soft" data-ci-player-tab href="' + esc(url) + '" target="_blank" rel="noopener">' + I.out + "فتح في تاب جديد</a></div></div>";
    function close() { try { var v = scrim.querySelector("video"); if (v) v.pause(); } catch (e) {} scrim.remove(); document.removeEventListener("keydown", onKey, true); }
    function onKey(e) { if (e.key === "Escape") { e.stopPropagation(); close(); } }
    scrim.addEventListener("click", function (e) { if (e.target === scrim) close(); });
    scrim.querySelector("[data-ci-player-close]").onclick = close;
    document.addEventListener("keydown", onKey, true);
    document.body.appendChild(scrim);
    scrim.querySelector("[data-ci-player-close]").focus();
    return scrim;
  }

  // ---------- box on a saved item ----------
  function zonesHtml(prefix, idSuffix, attr) {
    return '<div class="ci-zones">' + Object.keys(KINDS).map(function (kind) {
      return '<div class="ci-zone"><b>' + KINDS[kind] + "</b>" +
        '<label class="ci-drop" for="' + prefix + kind + idSuffix + '"><span class="ci-halo">' + I.up + "</span><span><strong>اختار صور أو فيديو</strong><span>دوس هنا أو اسحب الملفات</span></span>" +
        '<input id="' + prefix + kind + idSuffix + '" type="file" multiple accept="' + ACCEPT + '" ' + attr + '="' + kind + '" aria-label="' + KINDS[kind] + '"></label>' +
        '<div class="ci-tiles" data-ci-tiles="' + kind + '"></div></div>';
    }).join("") + "</div>";
  }
  function html(item) {
    if (!item || item.content_format === "video") return "";
    return '<div class="ci-box claude-inputs" data-claude-inputs="' + esc(item.id) + '">' +
      '<div class="ci-h"><span class="ci-halo">' + I.spark + "</span><div><b>مرفقات لتصميم Claude</b>" +
      "<p>اختياري: صور أو فيديو عايزها تظهر في التصميم (منتج، جهاز، صورة من المركز)، ومثال للشكل اللي عايزه. دوس على الفيديو يشتغل هنا من غير ما تنزّله.</p></div></div>" +
      zonesHtml("ci-", "-" + esc(item.id), "data-ci-kind") +
      '<p class="ci-hint">' + HINT + "</p>" +
      '<div class="ci-errs" data-ci-errs></div>' +
      '<p data-ci-status role="status" class="ci-sub"></p></div>';
  }
  function wire(root, item) {
    var box = root && root.querySelector('[data-claude-inputs="' + item.id + '"]');
    if (!box) return;
    var status = box.querySelector("[data-ci-status]"), errs = box.querySelector("[data-ci-errs]");
    var me = (window.SSMPDAuth.currentAdmin || {});
    var rows = [], ups = [], seq = 0, urls = {};
    function showErrors(list) { errs.innerHTML = list.map(function (m) { return '<p class="ci-note err" role="alert">' + I.warn + "<span>" + esc(m) + "</span></p>"; }).join(""); }
    function signed(r) {
      if (urls[r.id]) return Promise.resolve(urls[r.id]);
      return window.SSMPDDb.getVideoAssetSignedUrl(r.storage_path).then(function (u) { urls[r.id] = u; return u; });
    }
    function savedTile(r) {
      var video = isVideoRow(r), canDel = r.created_by === me.id || me.role === "super_admin";
      return '<div class="ci-tile" data-ci-row="' + esc(r.id) + '">' + thumbHtml(video, r._dur, urls[r.id]) +
        '<div class="ci-main">' + fname(r.file_name) + '<span class="ci-act">' +
        '<button type="button" class="ci-sbtn soft" data-ci-open="' + esc(r.id) + '">' + (video ? I.play + "شغّل" : "فتح") + "</button>" +
        (canDel ? '<button type="button" class="ci-sbtn danger" data-ci-del="' + esc(r.id) + '">حذف</button>' : "") + "</span></div></div>";
    }
    function paint() {
      Object.keys(KINDS).forEach(function (kind) {
        var t = box.querySelector('[data-ci-tiles="' + kind + '"]');
        t.innerHTML = rows.filter(function (r) { return r.kind === kind; }).map(savedTile).join("") +
          ups.filter(function (u) { return u.kind === kind; }).map(upTile).join("");
      });
      // Unknown kinds (old rows) still show, under the first zone.
      var other = rows.filter(function (r) { return !KINDS[r.kind]; });
      if (other.length) box.querySelector('[data-ci-tiles="use"]').insertAdjacentHTML("beforeend", other.map(savedTile).join(""));
      box.querySelectorAll("[data-ci-row] video").forEach(function (v) {
        v.onloadedmetadata = function () { var id = v.closest("[data-ci-row]").getAttribute("data-ci-row"), r = rows.filter(function (x) { return x.id === id; })[0]; if (r && !r._dur && isFinite(v.duration)) { r._dur = v.duration; var d = v.parentNode.querySelector(".ci-dur"); if (!d) v.parentNode.insertAdjacentHTML("beforeend", '<span class="ci-dur ci-num">' + dur(v.duration) + "</span>"); } };
      });
      box.querySelectorAll("[data-ci-open]").forEach(function (b) {
        b.onclick = function () {
          var r = rows.filter(function (x) { return x.id === b.getAttribute("data-ci-open"); })[0];
          signed(r).then(function (url) { openPlayer(r.file_name, url, isVideoRow(r)); }, function (e) { status.textContent = "خطأ: " + e.message; });
        };
      });
      box.querySelectorAll("[data-ci-del]").forEach(function (b) {
        b.onclick = function () {
          var r = rows.filter(function (x) { return x.id === b.getAttribute("data-ci-del"); })[0];
          b.disabled = true;
          window.SSMPDDb.deleteClaudeDesignInput(r).then(refresh, function (e) { b.disabled = false; status.textContent = "خطأ: " + e.message; });
        };
      });
      box.querySelectorAll("[data-ci-cancel]").forEach(function (b) {
        b.onclick = function () { var u = find(b.getAttribute("data-ci-cancel")); if (u && u.ctrl) u.ctrl.abort(); };
      });
      box.querySelectorAll("[data-ci-retry]").forEach(function (b) {
        b.onclick = function () { var u = find(b.getAttribute("data-ci-retry")); if (u) start(u); };
      });
      box.querySelectorAll("[data-ci-dismiss]").forEach(function (b) {
        b.onclick = function () { var u = find(b.getAttribute("data-ci-dismiss")); ups = ups.filter(function (x) { return x !== u; }); paint(); };
      });
    }
    function find(id) { return ups.filter(function (u) { return String(u.id) === String(id); })[0]; }
    function refresh() {
      return window.SSMPDDb.listClaudeDesignInputs(item.id).then(function (list) {
        rows = list || [];
        paint();
        rows.forEach(function (r) { if (!urls[r.id]) signed(r).then(function () { paint(); }, function () {}); });
      }, function (e) {
        status.textContent = /claude_design_inputs/.test(e.message || "") ? "شغّل تحديث قاعدة البيانات الخاص بمرفقات تصميم Claude أولاً." : "خطأ: " + e.message;
      });
    }
    function setPct(u, pct) {
      u.pct = pct;
      var t = box.querySelector('[data-ci-up="' + u.id + '"]');
      if (!t) return;
      var bar = t.querySelector(".ci-bar i"), meta = t.querySelector(".ci-meta");
      if (bar) bar.style.width = pct + "%";
      if (meta) meta.innerHTML = num(pct + "%") + " · " + num(mb(u.file.size));
    }
    function start(u) {
      u.state = "up"; u.pct = 0; u.reason = "";
      u.ctrl = window.AbortController ? new AbortController() : null;
      paint();
      return shrink(u.file).then(function (small) {
        return window.SSMPDDb.uploadClaudeDesignInput(item.id, me.id, u.kind, small, { onProgress: function (p) { setPct(u, p); }, signal: u.ctrl && u.ctrl.signal });
      }).then(function () {
        ups = ups.filter(function (x) { return x !== u; });
        status.textContent = "تم الرفع ✅";
        return refresh();
      }, function (e) {
        if (e && e.name === "AbortError") { ups = ups.filter(function (x) { return x !== u; }); status.textContent = "اتلغى رفع «" + u.file.name + "»."; paint(); return; }
        var net = /network|fetch|النت/i.test((e && e.message) || "") || !(e && e.message);
        u.state = "fail"; u.reason = net ? "الرفع وقف — النت قطع" : "الرفع ما كملش";
        status.textContent = net ? "النت قطع أثناء رفع «" + u.file.name + "» — دوس «جرّب تاني»." : "خطأ في الرفع: " + e.message;
        paint();
      });
    }
    box.querySelectorAll("[data-ci-kind]").forEach(function (input) {
      input.onchange = function () {
        var files = Array.prototype.slice.call(input.files || []), kind = input.getAttribute("data-ci-kind");
        input.value = "";
        if (!files.length) return;
        Promise.all(files.map(check)).then(function (res) {
          showErrors(res.filter(function (r) { return r.error; }).map(function (r) { return r.error; }));
          var ok = res.filter(function (r) { return !r.error; });
          if (!ok.length) return;
          status.textContent = "جاري الرفع…";
          var chain = Promise.resolve();
          ok.forEach(function (r) {
            var u = preview({ id: "u" + (++seq), kind: kind, file: r.file, video: r.video, duration: r.duration, state: "up", pct: 0 });
            ups.push(u);
            chain = chain.then(function () { return start(u); });
          });
          paint();
          return chain;
        });
      };
    });
    refresh();
  }

  // ---------- «مادة جديدة»: الملفات بتفضل في المتصفح وتترفع أول ما المادة تتسجل ----------
  function createHtml() {
    return '<div class="ci-box" data-claude-inputs-new>' +
      '<div class="ci-h"><span class="ci-halo">' + I.spark + "</span><div><b>تصميم Claude</b><p>مرفقات اختيارية — بتترفع مع حفظ المادة</p></div></div>" +
      '<label class="ci-direct"><input type="checkbox" id="cf-claude-direct"> Claude يصمم المادة دي على طول (بوست أو كاروسيل)</label>' +
      '<p class="ci-sub">لو اخترت ده، المادة تروح لـ Claude أول ما تبعتها، والتصميم يظهر في الاعتماد النهائي.</p>' +
      '<div class="field" style="margin:0;max-width:320px;"><label for="cf-claude-kind">نوع التصميم</label>' +
      '<select id="cf-claude-kind"><option value="">عادي — القوالب المعتمدة</option><option value="offer">عرض / حملة / تصميم حر بمثال</option></select></div>' +
      zonesHtml("cf-ci-", "", "data-ci-new") +
      '<p class="ci-hint">' + HINT + "</p>" +
      '<div class="ci-errs" data-ci-errs></div></div>';
  }
  function stateOf(box) {
    if (box.__ci) return box.__ci;
    var st = box.__ci = { pending: [], invalid: [], checking: 0 };
    st.paint = function () {
      Object.keys(KINDS).forEach(function (kind) {
        var t = box.querySelector('[data-ci-tiles="' + kind + '"]');
        t.innerHTML = st.pending.map(function (p, i) { return p.kind === kind ? pendingTile(p, i) : ""; }).join("");
      });
      box.querySelector("[data-ci-errs]").innerHTML = st.invalid.map(function (m) { return '<p class="ci-note err" role="alert">' + I.warn + "<span>" + esc(m) + "</span></p>"; }).join("");
      box.querySelectorAll("[data-ci-remove]").forEach(function (b) {
        b.onclick = function () { var p = st.pending[Number(b.getAttribute("data-ci-remove"))]; st.pending = st.pending.filter(function (x) { return x !== p; }); st.paint(); };
      });
    };
    return st;
  }
  function state(root) {
    var box = root && root.querySelector("[data-claude-inputs-new]");
    return box ? stateOf(box) : null;
  }
  // خانات «مادة جديدة» بتتربط بـlistener واحد على المستند (النموذج بيترسم من render-production من غير ما يحتاج ينادي حاجة).
  document.addEventListener("change", function (e) {
    var input = e.target;
    if (!input || !input.matches || !input.matches("[data-ci-new]")) return;
    var box = input.closest("[data-claude-inputs-new]");
    if (!box) return;
    var st = stateOf(box), files = Array.prototype.slice.call(input.files || []), kind = input.getAttribute("data-ci-new");
    input.value = "";
    if (!files.length) return;
    st.checking++;
    Promise.all(files.map(check)).then(function (res) {
      st.invalid = res.filter(function (r) { return r.error; }).map(function (r) { return r.error; });
      res.filter(function (r) { return !r.error; }).forEach(function (r) { st.pending.push(preview({ kind: kind, file: r.file, video: r.video, duration: r.duration })); });
      st.checking--; st.paint();
    });
  });
  // بيتنادى من render-production بعد ما النموذج يترسم (وكمان أول ما pendingFiles/uploadPending يتنادوا).
  function wireCreate(root) { state(root); }
  function pendingFiles(root) {
    var st = state(root);
    return st ? st.pending.slice() : [];
  }
  // بيتنادى قبل الحفظ: يرجّع رسالة خطأ لو فيه ملف مرفوض أو لسه بنفحصه، وإلا "".
  function pendingError(root) {
    var st = state(root);
    if (!st) return "";
    if (st.checking) return "استنى ثانية — لسه بنفحص المرفقات.";
    var bad = pendingFiles(root).filter(function (x) { return x.video ? x.file.size > VID_MAX : (x.file.size > IMG_MAX || !/^image\/(jpeg|png|webp)$/.test(x.file.type)); })[0];
    return bad ? "المرفق " + bad.file.name + " مش مسموح (صور لحد 20MB، فيديو MP4/MOV لحد 50MB ودقيقة)." : "";
  }
  // بيتنادى بعد إنشاء المادة. بيرجّع أسماء الملفات اللي فشل رفعها (المادة نفسها اتحفظت خلاص).
  function uploadPending(root, contentId, adminId) {
    var st = state(root), failed = [], chain = Promise.resolve();
    if (!st) return Promise.resolve(failed);
    var box = root.querySelector("[data-claude-inputs-new]");
    st.pending.forEach(function (x, i) {
      chain = chain.then(function () {
        var tile = box.querySelector('[data-ci-pending-tile="' + i + '"]'), bar = tile && tile.querySelector("[data-ci-bar]"), meta = tile && tile.querySelector("[data-ci-meta]");
        if (bar) bar.hidden = false;
        var progress = function (p) { if (bar) bar.firstChild.style.width = p + "%"; if (meta) meta.innerHTML = num(p + "%") + " · " + num(mb(x.file.size)); };
        return shrink(x.file).then(function (small) { return window.SSMPDDb.uploadClaudeDesignInput(contentId, adminId, x.kind, small, { onProgress: progress }); })
          .then(function () { if (meta) meta.innerHTML = '<span class="ci-ok">' + I.check + "اترفع</span> · " + num(mb(x.file.size)); },
            function () { failed.push(x.file.name); if (meta) meta.innerHTML = '<span class="ci-pill red">' + I.warn + "الرفع وقف</span>"; });
      });
    });
    return chain.then(function () { return failed; });
  }
  // اختيارات «تصميم Claude» في نموذج الإنشاء: { direct: bool, kind: ""|"offer" }
  function createChoice(root) {
    var d = root && root.querySelector("#cf-claude-direct"), k = root && root.querySelector("#cf-claude-kind");
    return { direct: !!(d && d.checked), kind: k ? k.value : "" };
  }
  window.SSMPDDesignInputs = {
    html: html, wire: wire, createHtml: createHtml, createChoice: createChoice, pendingError: pendingError, uploadPending: uploadPending,
    wireCreate: wireCreate, isVideo: isVideo, isVideoRow: isVideoRow, check: check, openPlayer: openPlayer,
    limits: { image: IMG_MAX, video: VID_MAX, seconds: VID_SEC, warn: WARN_AT, max: MAX }
  };
})();
