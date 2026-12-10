/* «إدارة المحتوى تتبع الفرع» (owner 2026-12-10, screenshot of «إدارة المحتوى» with زمزم picked showing Sono items:
   «الحاجات دي كلها المفروض ما تظهرش في زمزم. وإدارة المحتوى عايزين نعمل حسابات زمزم»).
   The top-bar branch picker (branch-selector.js / branch-scope.js) now scopes the CONTENT items everywhere they are listed
   (SSMPDDb.listContentItems: إنتاج المحتوى، إدارة المحتوى، التصميم، النشر، الأرشيف، and the summaries):
     - زمزم picked            → only items of the Zamzam page (brand 'zamzam');
     - the default branch (سونو حدائق الأهرام) → Sono + Dr. Dina + untagged items (exactly what it showed before: no Zamzam item existed);
     - «كل الفروع»            → everything;
     - any other branch       → nothing (that branch has no page).
   Unknown selection (context not loaded yet) → unchanged.
   While زمزم is picked the five content screens show one line on top: the Zamzam page is not connected yet, so no publishing.
   The publish screen never offers «جدولة» / «نشر السوشيال الآن» for a Zamzam item (the server refuses it too:
   migration 20261210500000). Display / filter only — no new write. */
(function (w, d) {
  "use strict";
  var DEFAULT_BRANDS = ["sono", "dr_dina"];
  var TABS = { production: "SSMPDRenderProduction", review: "SSMPDRenderReview", design: "SSMPDRenderDesign", publish: "SSMPDRenderPublish", archive: "SSMPDRenderArchive" };

  function esc(v) { return String(v == null ? "" : v).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function scope() { var S = w.SSMPDBranchScope; return S && S.current ? S.current() : null; }
  function zamzamId() { var S = w.SSMPDBranchScope; return S && S.ZAMZAM; }

  // the pages (brands) of the picked branch; null = no filter
  function brands() {
    var s = scope();
    if (!s || s.all) return null;
    if (s.id === zamzamId()) return ["zamzam"];
    if (s.isDefault) return DEFAULT_BRANDS.slice();
    return [];
  }
  function itemAllowed(item, list) {
    if (!list) return true;
    var b = item && item.brand ? item.brand : null;
    if (!b) return list.indexOf("sono") >= 0;  // untagged items have always belonged to the default branch
    return list.indexOf(b) >= 0;
  }
  function filter(items) {
    var list = brands();
    if (!list || !Array.isArray(items)) return items;
    return items.filter(function (i) { return itemAllowed(i, list); });
  }
  function isZamzam() { var s = scope(); return !!(s && !s.all && s.id === zamzamId()); }

  // 1) every content list follows the branch
  function wrapDb() {
    var db = w.SSMPDDb;
    if (!db || typeof db.listContentItems !== "function" || db.listContentItems.__branch) return;
    var orig = db.listContentItems;
    db.listContentItems = function () { return Promise.resolve(orig.apply(db, arguments)).then(filter); };
    db.listContentItems.__branch = true;
  }

  // 2) the Zamzam line on top of the content screens
  function noteHtml() {
    return '<div class="czz-note" role="note" data-czz-note><span class="czz-ic" aria-hidden="true"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 8v5M12 16.5v.5"/></svg></span>' +
      '<div><b>محتوى صفحة زمزم</b><p>هنا مواد صفحة «مستشفى زمزم التخصصي» بس — مواد سونو ود. دينا بتظهر لما تختار «سونو» من «الفرع» فوق. ' +
      'صفحة زمزم على فيسبوك وإنستجرام لسه مش متوصلة، فمفيش جدولة ولا نشر لحد ما تتوصل.</p></div></div>';
  }
  function wrapTab(tab, name) {
    var obj = w[name];
    if (!obj || typeof obj.render !== "function" || obj.__czz) return;
    var orig = obj.render; obj.__czz = true;
    obj.render = function (container) {
      if (container && container.__czzNoteMo) { container.__czzNoteMo.disconnect(); container.__czzNoteMo = null; }
      var out = orig.apply(this, arguments);
      if (isZamzam() && container && container.insertAdjacentHTML) {
        // the screens redraw their container after loading → keep the line on top while Zamzam stays picked
        var put = function () {
          if (!isZamzam()) { if (container.__czzNoteMo) { container.__czzNoteMo.disconnect(); container.__czzNoteMo = null; } return; }
          if (!container.querySelector(":scope > [data-czz-note]")) container.insertAdjacentHTML("afterbegin", noteHtml());
        };
        put();
        Promise.resolve(out).then(put, function () {});
        if (typeof MutationObserver !== "undefined") { container.__czzNoteMo = new MutationObserver(put); container.__czzNoteMo.observe(container, { childList: true }); }
      }
      return out;
    };
  }

  // 3) no publishing for a Zamzam item in «النشر»
  function lockPublish(root) {
    (root || d).querySelectorAll("[data-schedule],[data-publish-now]").forEach(function (btn) {
      var id = btn.getAttribute("data-schedule") || btn.getAttribute("data-publish-now");
      var sel = d.getElementById("pb-brand-" + id);
      var brand = sel ? sel.value : "";
      var row = btn.parentElement;
      if (brand !== "zamzam") {  // switched back to Sono / Dr. Dina on the card → the buttons come back
        if (btn.hasAttribute("data-czz-locked")) { btn.removeAttribute("data-czz-locked"); btn.hidden = false; var n = row && row.querySelector("[data-czz-pub]"); if (n) n.remove(); }
        return;
      }
      if (btn.hasAttribute("data-czz-locked")) return;
      btn.setAttribute("data-czz-locked", "");
      btn.hidden = true;
      if (row && !row.querySelector("[data-czz-pub]")) row.insertAdjacentHTML("beforeend", '<span class="czz-pub" data-czz-pub>صفحة زمزم لسه مش متوصلة — مفيش جدولة ولا نشر لحد ما تتوصل.</span>');
    });
  }
  function wrapPublish() {
    var obj = w.SSMPDRenderPublish;
    if (!obj || typeof obj.render !== "function" || obj.__czzPub) return;
    var orig = obj.render; obj.__czzPub = true;
    obj.render = function (container) {
      var out = orig.apply(this, arguments);
      var run = function () { lockPublish(container); };
      Promise.resolve(out).then(run, function () {});
      if (container && !container.__czzChange) {
        container.__czzChange = true;
        container.addEventListener("change", function (e) { if (e.target && /^pb-brand-/.test(e.target.id || "")) lockPublish(container); });
      }
      if (typeof MutationObserver !== "undefined" && container && !container.__czzMo) {
        container.__czzMo = new MutationObserver(function () { lockPublish(container); });
        container.__czzMo.observe(container, { childList: true, subtree: true });
      }
      run();
      return out;
    };
  }

  function wrapAll() { wrapDb(); Object.keys(TABS).forEach(function (t) { wrapTab(t, TABS[t]); }); wrapPublish(); }
  wrapAll();
  w.SSMPDContentBranch = { brands: brands, filter: filter, itemAllowed: itemAllowed, isZamzam: isZamzam, lockPublish: lockPublish, wrapAll: wrapAll, _esc: esc };
})(window, document);
