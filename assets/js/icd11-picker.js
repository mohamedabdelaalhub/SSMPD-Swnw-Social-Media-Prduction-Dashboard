// SSMPDIcd11 — ICD-11 diagnosis autocomplete for free-text diagnosis inputs (owner 2026-12-04).
// The doctor types Arabic, English or part of a code; suggestions show code + Arabic + English titles.
// Picking one links the code (chip «✓ مربوط بالكود») and fills the text, which stays editable.
// Free text is always allowed. Search runs in the browser over a local copy of the WHO file
// (assets/data/icd11-mms-2026-01.json) — nothing the doctor types is sent anywhere.
// Source: ICD-11 MMS 2026-01, World Health Organization, CC BY-ND 3.0 IGO (titles unchanged).
(function () {
  "use strict";
  var RELEASE = "2026-01";
  var DATA_URL = "assets/data/icd11-mms-2026-01.json?v=h-5950dd954c9c";
  var LIMIT = 8;
  var items = null, keys = null, loading = null;

  function normalize(s) {
    return String(s || "")
      .replace(/[ً-ٰٟـ]/g, "")
      .replace(/[أإآٱ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي").replace(/ؤ/g, "و").replace(/ئ/g, "ي")
      .replace(/[٠-٩]/g, function (d) { return String(d.charCodeAt(0) - 0x0660); })
      .replace(/[۰-۹]/g, function (d) { return String(d.charCodeAt(0) - 0x06F0); })
      .toLowerCase().replace(/[^\p{L}\p{N}.]+/gu, " ").trim();
  }

  function setData(data) {
    items = (data && data.items) || [];
    keys = items.map(function (it) {
      return { code: it[0].toLowerCase(), ar: normalize(it[1]), en: normalize(it[2]) };
    });
    return items;
  }

  function load() {
    if (items) return Promise.resolve(items);
    if (loading) return loading;
    loading = fetch(DATA_URL, { credentials: "same-origin" })
      .then(function (r) { if (!r.ok) throw new Error("ICD-11 " + r.status); return r.json(); })
      .then(setData)
      .catch(function (e) { loading = null; throw e; });
    return loading;
  }

  function wordStart(text, tok) {
    if (text.indexOf(tok) === 0) return true;
    return text.indexOf(" " + tok) >= 0 || text.indexOf(" ال" + tok) >= 0 || text.indexOf("ال" + tok) === 0;
  }

  function search(query, limit) {
    if (!items) return [];
    // «السكري» must find «سكري»: drop a leading «ال» from query words (titles may lack it; «الدم» still contains «دم»)
    var q = normalize(query).split(" ").map(function (w) { return w.length >= 4 && w.indexOf("ال") === 0 ? w.slice(2) : w; }).join(" ");
    if (!q) return [];
    var toks = q.split(" ");
    var out = [];
    for (var i = 0; i < keys.length; i++) {
      var k = keys[i], score;
      if (k.code.indexOf(q) === 0) score = 0;
      else {
        var all = true, ws = true, hay = k.ar + " " + k.en;
        for (var t = 0; t < toks.length; t++) {
          if (hay.indexOf(toks[t]) < 0 && k.code.indexOf(toks[t]) !== 0) { all = false; break; }
          if (!wordStart(k.ar, toks[t]) && !wordStart(k.en, toks[t])) ws = false;
        }
        if (!all) continue;
        if (k.ar.indexOf(q) === 0 || k.en.indexOf(q) === 0) score = 1;
        else if (wordStart(k.ar, q) || wordStart(k.en, q)) score = 2;
        else score = ws ? 3 : 4;
      }
      out.push({ i: i, s: score, n: Math.min(k.ar.length || 999, k.en.length || 999) });
    }
    out.sort(function (a, b) {
      if (a.s !== b.s) return a.s - b.s;
      // code or title-start matches: WHO order (broad codes first); others: shortest title first
      if (a.s <= 1) return items[a.i][0].length - items[b.i][0].length || a.i - b.i;
      return a.n - b.n || a.i - b.i;
    });
    return out.slice(0, limit || LIMIT).map(function (o) {
      var it = items[o.i];
      return { code: it[0], title_ar: it[1], title_en: it[2] };
    });
  }

  function find(code) {
    if (!items || !code) return null;
    for (var i = 0; i < items.length; i++) if (items[i][0] === code) return { code: items[i][0], title_ar: items[i][1], title_en: items[i][2] };
    return null;
  }

  function esc(s) {
    return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  var CSS = ".icd-wrap{position:relative}.icd-sug[hidden],.icd-chip[hidden]{display:none!important}" +
    ".icd-sug{margin-top:6px;border:1px solid #D5DEEE;border-radius:10px;background:#fff;box-shadow:0 8px 24px rgba(22,33,46,.10);overflow:hidden;max-height:340px;overflow-y:auto}" +
    ".icd-row{display:grid;grid-template-columns:auto 1fr;gap:2px 12px;align-items:center;width:100%;padding:8px 12px;border:0;border-top:1px solid #EEF1F6;background:#fff;font:inherit;color:#16212E;text-align:right;cursor:pointer}" +
    ".icd-row:first-child{border-top:0}.icd-row.on,.icd-row:hover{background:#EEF3FC}" +
    ".icd-code{grid-row:span 2;direction:ltr;font-weight:700;color:#0F369D;background:#EEF3FC;border-radius:8px;padding:2px 8px;font-size:13px;min-width:64px;text-align:center}" +
    ".icd-row.on .icd-code,.icd-row:hover .icd-code{background:#fff}" +
    ".icd-ar{font-weight:700}.icd-en{direction:ltr;text-align:right;font-size:12px;color:#5B6676}" +
    ".icd-free{display:block;width:100%;padding:8px 12px;border:0;border-top:1px solid #EEF1F6;background:#FAFBFD;color:#5B6676;font:inherit;font-size:13px;text-align:right;cursor:pointer}" +
    ".icd-src{display:flex;align-items:center;gap:8px;font-size:11px;color:#8A94A6;padding:4px 12px;border-top:1px solid #EEF1F6}" +
    ".icd-src button{margin-inline-start:auto;border:0;background:none;font-size:14px;color:#5B6676;cursor:pointer;padding:2px 6px}" +
    ".icd-msg{padding:8px 12px;font-size:13px;color:#5B6676}" +
    ".icd-chip{display:inline-flex;align-items:center;gap:8px;flex-wrap:wrap;margin-top:6px;background:#E6F7F8;border:1px solid #B5E6EA;border-radius:10px;padding:5px 10px;font-size:13px}" +
    ".icd-chip .icd-code{grid-row:auto;background:#fff}.icd-ok{color:#007C85;font-size:12px;font-weight:700}" +
    ".icd-chip button{border:0;background:none;color:#5B6676;font:inherit;font-size:12px;text-decoration:underline;padding:0;cursor:pointer}";
  function injectCss() {
    if (document.getElementById("icd11-picker-css")) return;
    var st = document.createElement("style");
    st.id = "icd11-picker-css";
    st.textContent = CSS;
    document.head.appendChild(st);
  }

  // attach(input, {code, texts}) → controller {getCode(), getRelease(), setCode(code), destroy()}
  function attach(input, opts) {
    if (!input) return null;
    if (input._icd11) return input._icd11;
    opts = opts || {};
    injectCss();
    var wrap = document.createElement("div");
    wrap.className = "icd-wrap";
    input.parentNode.insertBefore(wrap, input);
    wrap.appendChild(input);
    var chip = document.createElement("div");
    chip.className = "icd-chip";
    chip.hidden = true;
    var list = document.createElement("div");
    list.className = "icd-sug";
    list.hidden = true;
    list.setAttribute("role", "listbox");
    wrap.appendChild(chip);
    wrap.appendChild(list);
    input.setAttribute("autocomplete", "off");
    input.setAttribute("data-icd11", "1");
    if (!input.placeholder || input.placeholder === "التشخيص") input.placeholder = "اكتب التشخيص أو الكود (عربي أو إنجليزي)";

    var code = opts.code || null, results = [], active = 0, timer = null;
    // optional wording (e.g. «عيادتي اليوم» is in فصحى, owner 2026-12-21); defaults = the archive forms' wording, unchanged
    var tx = Object.assign({
      linked: "✓ مربوط بالكود", change: "تغيير", none: "مفيش كود مطابق — تقدر تكمّل كتابة حرة.",
      free: "✎ استخدم «{q}» زي ما هو، من غير كود", source: "المصدر: ICD-11، منظمة الصحة العالمية — نسخة ",
      close: "قفل الاقتراحات", loading: "بيحمّل قايمة الأكواد…", unavailable: "قايمة الأكواد مش متاحة دلوقتي — اكتب التشخيص كتابة حرة."
    }, opts.texts || {});

    function renderChip() {
      if (!code) { chip.hidden = true; chip.innerHTML = ""; return; }
      var it = find(code);
      var title = it ? (it.title_ar || it.title_en) : "";
      chip.innerHTML = '<span class="icd-code">' + esc(code) + '</span>' + (title ? '<span class="icd-ar">' + esc(title) + '</span>' : '') +
        '<span class="icd-ok">' + esc(tx.linked) + '</span><button type="button" data-icd-change>' + esc(tx.change) + '</button>';
      chip.hidden = false;
      chip.querySelector("[data-icd-change]").onclick = function () {
        code = null; renderChip(); input.focus(); refresh();
      };
    }
    function close() { list.hidden = true; list.innerHTML = ""; results = []; }
    function pick(r) {
      code = r.code;
      var latin = /[a-z]/i.test(input.value) && !/[؀-ۿ]/.test(input.value);
      input.value = latin ? (r.title_en || r.title_ar) : (r.title_ar || r.title_en);
      close(); renderChip();
      input.dispatchEvent(new Event("change", { bubbles: true }));
    }
    function draw() {
      var q = input.value.trim();
      var html = results.map(function (r, i) {
        return '<button type="button" role="option" class="icd-row' + (i === active ? " on" : "") + '" data-icd-i="' + i + '">' +
          '<span class="icd-code">' + esc(r.code) + '</span><span class="icd-ar">' + esc(r.title_ar || r.title_en) + '</span>' +
          '<span class="icd-en">' + esc(r.title_ar ? r.title_en : "") + '</span></button>';
      }).join("");
      if (!results.length) html = '<div class="icd-msg">' + esc(tx.none) + '</div>';
      html += '<button type="button" class="icd-free" data-icd-free>' + esc(tx.free).replace("{q}", function () { return esc(q); }) + '</button>' +
        '<div class="icd-src">' + esc(tx.source) + RELEASE + '<button type="button" data-icd-close aria-label="' + esc(tx.close) + '">✕</button></div>';
      list.innerHTML = html;
      list.hidden = false;
      list.querySelectorAll("[data-icd-i]").forEach(function (b) {
        b.onmousedown = function (e) { e.preventDefault(); };
        b.onclick = function () { pick(results[+b.getAttribute("data-icd-i")]); };
      });
      list.querySelector("[data-icd-free]").onclick = close;
      list.querySelector("[data-icd-close]").onclick = close;
    }
    function refresh() {
      if (code) { close(); return; }
      var q = input.value.trim();
      if (q.length < 2) { close(); return; }
      if (!items) {
        list.innerHTML = '<div class="icd-msg">' + esc(tx.loading) + '</div>';
        list.hidden = false;
        load().then(refresh, function () {
          list.innerHTML = '<div class="icd-msg">' + esc(tx.unavailable) + '</div>';
        });
        return;
      }
      results = search(q, LIMIT);
      active = 0;
      draw();
    }
    input.addEventListener("input", function () {
      clearTimeout(timer);
      timer = setTimeout(refresh, 120);
    });
    input.addEventListener("focus", function () { load().then(renderChip, function () {}); });
    input.addEventListener("keydown", function (e) {
      if (list.hidden || !results.length) { if (e.key === "Escape" && !list.hidden) { e.stopPropagation(); close(); } return; }
      if (e.key === "ArrowDown") { e.preventDefault(); active = (active + 1) % results.length; draw(); }
      else if (e.key === "ArrowUp") { e.preventDefault(); active = (active - 1 + results.length) % results.length; draw(); }
      else if (e.key === "Enter") { e.preventDefault(); pick(results[active]); }
      else if (e.key === "Escape") { e.stopPropagation(); close(); }
    });
    input.addEventListener("blur", function () { setTimeout(function () { if (document.activeElement && list.contains(document.activeElement)) return; close(); }, 150); });

    if (code) { renderChip(); load().then(renderChip, function () {}); }

    var ctl = {
      getCode: function () { return code; },
      getRelease: function () { return code ? RELEASE : null; },
      setCode: function (c) { code = c || null; renderChip(); },
      // an emptied diagnosis drops the link: the code never stands without text
      patch: function () { var c = input.value.trim() ? code : null; return { diagnosis_icd_code: c, diagnosis_icd_release: c ? RELEASE : null }; }
    };
    input._icd11 = ctl;
    return ctl;
  }

  window.SSMPDIcd11 = { RELEASE: RELEASE, DATA_URL: DATA_URL, normalize: normalize, load: load, setData: setData, search: search, find: find, attach: attach };
})();
