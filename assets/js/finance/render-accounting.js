/* SSMPD — الحسابات (Accounting): تسعير الخدمات + الباكجز */
(function () {
  "use strict";

  var state = { subTab: "pricing", section: null, serviceFilter: "all", supplies: [], services: [], packages: [], loaded: false, pendingRepair: null };
  var me = null, navRestored = false, navFromState = false, overviewOff = false, shellInit = false;
  function saveNav(){if(window.SSMPDNavState)window.SSMPDNavState.set('accounting',{sub:state.subTab,section:state.section||''});}

  function esc(v){return String(v==null?'':v).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c];});}
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function fmt(n) { return num(n).toLocaleString("en-US", { maximumFractionDigits: 2 }); }
  function numSpan(n) { return '<span class="acc-num">' + fmt(n) + '</span>'; }
  function pill(cls, text) { return '<span class="acc-pill ' + cls + '">' + text + '</span>'; }

  function unitCost(supply) {
    var units = num(supply.units_per_package);
    if (!units) return 0;
    return num(supply.package_price) / units;
  }

  function supplyById(id) {
    return state.supplies.filter(function (s) { return s.id === id; })[0];
  }
  function serviceById(id) {
    return state.services.filter(function (s) { return s.id === id; })[0];
  }

  // تكلفة المستلزمات المستخدمة في خدمة معينة
  function serviceMaterialsCost(service) {
    var used = Array.isArray(service.supplies_used) ? service.supplies_used : [];
    return used.reduce(function (sum, u) {
      var s = supplyById(u.supply_id);
      if (!s) return sum;
      return sum + unitCost(s) * num(u.quantity);
    }, 0);
  }
  function serviceTotals(service) {
    var materialsCost = serviceMaterialsCost(service);
    var totalCost = num(service.base_price) + materialsCost;
    var margin = num(service.profit_margin_percent);
    var profitValue = totalCost * margin / 100;
    var finalPrice = totalCost + profitValue;
    return { materialsCost: materialsCost, totalCost: totalCost, margin: margin, profitValue: profitValue, finalPrice: finalPrice };
  }

  function packageSubtotal(pkg) {
    var included = Array.isArray(pkg.services_included) ? pkg.services_included : [];
    return included.reduce(function (sum, it) {
      var s = serviceById(it.service_id);
      if (!s) return sum;
      return sum + serviceTotals(s).finalPrice * num(it.quantity || 1);
    }, 0);
  }
  function packageTotals(pkg) {
    var subtotal = packageSubtotal(pkg);
    var margin = num(pkg.profit_margin_percent);
    var fixed = pkg.booking_fixed_price != null && pkg.booking_fixed_price !== "" && num(pkg.booking_fixed_price) > 0 ? num(pkg.booking_fixed_price) : null;
    // Fixed package price (owner 2026-11-25): the reception template carries exactly this number (mig 20261125120000).
    if (fixed != null) return { subtotal: subtotal, margin: subtotal > 0 ? (fixed - subtotal) / subtotal * 100 : 0, profitValue: fixed - subtotal, finalTotal: fixed, fixed: true };
    var profitValue = subtotal * margin / 100;
    var finalTotal = subtotal + profitValue;
    return { subtotal: subtotal, margin: margin, profitValue: profitValue, finalTotal: finalTotal, fixed: false };
  }

  function loadAll(cb) {
    Promise.all([
      window.SSMPDDb.listPricingSupplies(),
      window.SSMPDDb.listPricingServices(),
      window.SSMPDDb.listPricingPackages()
    ]).then(function (res) {
      state.supplies = res[0].data || res[0] || [];
      state.services = res[1].data || res[1] || [];
      state.packages = res[2].data || res[2] || [];
      state.loaded = true;
      cb();
    }).catch(function (e) {
      state.loaded = true;
      state.pendingRepair = null;
      window.SSMPDToast && window.SSMPDToast.error ? window.SSMPDToast.error("تعذر تحميل بيانات الحسابات") : null;
      cb();
    });
  }

  function applyPermissions(root){
    var R=window.SSMPDRoles,a=window.SSMPDAuth.currentAdmin;
    [['create','[id^="acc-add-"],#acc-import-supplies'],['update','[data-edit-supply],[data-edit-service],[data-edit-package]'],['delete','[data-del-supply],[data-del-service],[data-del-package]']].forEach(function(pair){if(!R.canModuleAction(a,'accounting',pair[0]))root.querySelectorAll(pair[1]).forEach(function(el){el.hidden=true;el.style.display="none";el.disabled=true;el.onclick=null;});});
  }
  function render(container) {
    if(!window.SSMPDRoles.canSeeTab(window.SSMPDAuth.currentAdmin,'accounting')){container.innerHTML='<p>ليس لديك صلاحية عرض الحسابات.</p>';return;}

    me = window.SSMPDAuth.currentAdmin;
    var canFinance = window.SSMPDRoles.canModuleAction(me,"accounting","view");
    var canInventory = window.SSMPDRoles.canSeeTab(me,"inventory") && !(me.inventory_assigned === false && me.inventory_supply_access === true);
    if (!canFinance) state.subTab = "inventory";
    if (state.subTab === "inventory" && !canInventory) state.subTab = "pricing";
    var subs = [
      { key: "pricing", label: "التسعير والخدمات والباكجز" },
      { key: "cash", label: "الخزينة والدورة المالية" },
      { key: "inventory", label: "المخازن والجرد" }
    ].filter(function(s) { return s.key === "inventory" ? canInventory : canFinance; });
    if(!navRestored){navRestored=true;var ns=window.SSMPDNavState&&window.SSMPDNavState.once('accounting');if(ns&&subs.some(function(s){return s.key===ns.sub;})&&!state.pendingRepair){navFromState=true;state.subTab=ns.sub;state.section=catalogSections.some(function(s){return s.key===ns.section;})?ns.section:null;}}
    saveNav();
    if (window.SSMPDAccountingShell) { renderShell(container, canFinance, canInventory); return; }
    var html = '<div class="tabs acc-catalog-nav" style="margin-bottom:16px;">' +
      subs.map(function (s) {
        return '<button class="tab-btn ' + (state.subTab === s.key ? "active" : "") + '" data-sub="' + s.key + '">' + s.label + '</button>';
      }).join("") + '</div>' +
      '<div id="acc-sub-view"></div>';
    container.innerHTML = html;
    container.querySelectorAll("[data-sub]").forEach(function (btn) {
      btn.onclick = function () {
        state.pendingRepair = null;
        state.subTab = btn.getAttribute("data-sub");
        render(container);
      };
    });
    var subView = document.getElementById("acc-sub-view");
    if (state.subTab === "inventory" && window.SSMPDRenderInventory) { window.SSMPDRenderInventory.render(subView, {embedded:true}); return; }
    if(state.subTab==='cash'&&window.SSMPDFinanceCash){window.SSMPDFinanceCash.render(subView);return;}
    if (!state.loaded) {
      subView.innerHTML = '<p>جاري التحميل...</p>';
      loadAll(function () { if (subView.isConnected && state.subTab === "pricing") renderSub(subView, container); });
    } else {
      renderSub(subView, container);
    }
  }

  /* Owner-approved unified shell (2026-11-18): side rail with every section; no sub-tabs, no section cards, no back buttons. */
  var shellApi = null, shellHost = null, shellCaps = { f: false, i: false };
  function overviewAllowed(canFinance) { return canFinance && !overviewOff && !!window.SSMPDAccountingOverview; }
  function shellAllowed(id, canFinance, canInventory) {
    var k = window.SSMPDAccountingShell.kind(id);
    if (k === "overview") return overviewAllowed(canFinance);
    if (k === "inventory") return canInventory && !!window.SSMPDRenderInventory;
    if (!canFinance) return false;
    if (k === "pricing") return true;
    return !!window.SSMPDFinanceCash && (!window.SSMPDFinanceCash.allows || window.SSMPDFinanceCash.allows(id));
  }
  function shellActive() {
    if (state.subTab === "overview") return "overview";
    if (state.subTab === "pricing") return state.section || "supplies";
    if (state.subTab === "cash") return (window.SSMPDFinanceCash.current && window.SSMPDFinanceCash.current()) || "";
    return "inv:" + ((window.SSMPDRenderInventory.group && window.SSMPDRenderInventory.group()) || "overview");
  }
  /* a hospital whose finance is in two parts (owner 2027-01-01): «الحسابات العامة» = these same sections under other headings, and beside them «حسابات المرضى». Loaded only there.
     The calm look of the accounts is waited for too: a hospital's colours are written on what is blue at the first drawing (branch-scope.js), and must not find the old blue band */
  var hospitalGroups = null;
  function renderShell(container, canFinance, canInventory) {
    if (hospitalGroups && container.hasAttribute('data-part-host')) return renderSections(container, canFinance, canInventory);   /* a section that draws itself again */
    var B = window.SSMPDBranchScope, parts = B && B.financeParts && B.financeParts(); hospitalGroups = null;
    if (!parts || !window.SSMPDLazy) return renderSections(container, canFinance, canInventory);
    container.innerHTML = '<p class="acs-loading" role="status">جاري التحميل…</p>';
    var whole = function () { if (container.isConnected) renderSections(container, canFinance, canInventory); };
    Promise.all([window.SSMPDLazy.script(['assets/js/hospital-finance.js?v=1', 'assets/js/finance/accounts-look.js?v=h-4be96f45bfbf']), window.SSMPDLazy.css(['assets/css/inpatient-beds.css?v=h-64cab09b1d62', 'assets/css/hospital-support.css?v=h-0b038d182dbe', 'assets/css/hospital-finance.css?v=1', 'assets/css/finance-calm-screens.css?v=h-ce5ff3198f64', 'assets/css/accounts-look.css?v=h-df7b8a2dd613'])]).then(function () {
      if (!container.isConnected) return; hospitalGroups = window.SSMPDHospitalFinance.groups(window.SSMPDAccountingShell.groups);
      window.SSMPDHospitalFinance.render(container, { b: parts, general: function (host) { renderSections(host, canFinance, canInventory); }, close: function () { if (window.SSMPDBackNav && window.SSMPDBackNav.canBack && window.SSMPDBackNav.canBack() && window.SSMPDBackNav.back()) return; window.SSMPDGotoTab('home'); } });
    }, whole);
  }
  function renderSections(container, canFinance, canInventory) {
    /* owner mockup: accounting opens on «نظرة عامة» unless the person was somewhere else before a refresh */
    if (!shellInit) { shellInit = true; if (!navFromState && !state.pendingRepair && overviewAllowed(canFinance)) state.subTab = "overview"; }
    if (state.subTab === "overview" && !overviewAllowed(canFinance)) state.subTab = canFinance ? "pricing" : "inventory";
    if (state.subTab === "pricing" && !state.section) state.section = "supplies";
    shellHost = container; shellCaps = { f: canFinance, i: canInventory };
    shellApi = window.SSMPDAccountingShell.mount(container, {
      active: shellActive(),
      groups: hospitalGroups,
      allowed: function (id) { return shellAllowed(id, canFinance, canInventory); },
      onSelect: function (id) { shellSelect(id); }
    });
    shellView();
  }
  function shellSelect(id) {
    var k = window.SSMPDAccountingShell.kind(id), view = shellApi.view;
    state.pendingRepair = null;
    if (k === "cash" && state.subTab === "cash" && view.querySelector(".fc-workspace")) { window.SSMPDFinanceCash.navigate(id); return; }
    if (k === "inventory" && state.subTab === "inventory" && window.SSMPDRenderInventory.go && view.querySelector(".inv-shell")) { window.SSMPDRenderInventory.go(id.slice(4)); return; }
    state.subTab = k;
    if (k === "pricing") state.section = id;
    if (k === "overview") state.subTab = "overview";
    if (k === "cash") window.SSMPDFinanceCash.openSection(id);
    if (k === "inventory" && window.SSMPDRenderInventory.go) window.SSMPDRenderInventory.go(id.slice(4), true);
    saveNav();
    shellView();
    window.scrollTo(0, 0);
  }
  function shellView() {
    var subView = shellApi.view;
    if (state.subTab === "overview") {
      var off = function () { overviewOff = true; state.subTab = "pricing"; state.section = "supplies"; saveNav(); shellApi.refresh(); shellApi.setActive("supplies"); shellView(); };
      /* «شغلي النهارده» (owner «طبقه» 2026-11-21): role tasks on top, the overview numbers under «تفاصيل أكتر» */
      if (window.SSMPDFinanceToday) {
        var goTo = function (id) { if (!shellApi.view.isConnected) return; shellApi.setActive(id); shellSelect(id); };
        window.SSMPDFinanceToday.mountAccounting(subView, { go: goTo, allowed: function (id) { return shellAllowed(id, shellCaps.f, shellCaps.i); } })
          .then(function (d) { if (!d) off(); }, function () { off(); });
        return;
      }
      window.SSMPDAccountingOverview.render(subView, {
        go: function (id) { if (!shellApi.view.isConnected) return; shellApi.setActive(id); shellSelect(id); },
        onUnavailable: off,
        /* clinic-wide numbers are for reviewers; someone with nothing to see goes straight to their sections */
        onReady: function (d) { if (d && d.can_review === false && !d.doctor_dues_now) off(); }
      });
      return;
    }
    if (state.subTab === "inventory") { window.SSMPDRenderInventory.render(subView, { embedded: true, shell: true }); return; }
    if (state.subTab === "cash") { window.SSMPDFinanceCash.render(subView); return; }
    if (!state.loaded) {
      subView.innerHTML = '<p class="acs-loading">جاري التحميل…</p>';
      loadAll(function () { if (subView.isConnected && state.subTab === "pricing") renderSub(subView, shellHost); });
    } else renderSub(subView, shellHost);
  }
  /* sections report what they show (treasury auto-opens a section, inventory moves between views) */
  document.addEventListener("ssmpd:accounting-active", function (e) {
    if (!shellApi || !shellHost || !shellHost.isConnected) return;
    var d = e.detail || {};
    if (d.refresh) shellApi.setBadges(d.badges || {});
    if (d.id) shellApi.setActive(d.id);
  });

  var catalogSections = [
    { key: "supplies", title: "المستلزمات والإضافات الطبية", description: "تكلفة العبوة والوحدة واستهلاك المستلزمات.", list: "supplies", unit: "مستلزم مسجل" },
    { key: "services", title: "الخدمات والتسعير", description: "تكلفة الخدمة والمستلزمات وهامش الربح والسعر النهائي.", list: "services", unit: "خدمة مسعرة" },
    { key: "packages", title: "الباكجز", description: "تجميع الخدمات وتسعير الباكج وهامش الربح.", list: "packages", unit: "باكج مجهز" }
  ];

  function renderCatalogIssues(root,container){
    if(!window.SSMPDDb.receptionCatalogIssues)return;
    var panel=document.createElement('section');panel.className='acc-card';root.appendChild(panel);
    window.SSMPDDb.receptionCatalogIssues().then(function(rows){if(!panel.isConnected)return;if(!rows.length){panel.remove();return;}
      panel.innerHTML='<h4>إعدادات خدمات الحجز تحتاج استكمال</h4>'+rows.map(function(x,i){return '<div class="field"><strong>'+esc(x.name)+'</strong><p>'+esc(x.detail)+'</p><button class="btn" type="button" data-catalog-fix="'+i+'">فتح الإعداد الأصلي</button></div>';}).join('');
      panel.querySelectorAll('[data-catalog-fix]').forEach(function(b){if(!window.SSMPDRoles.canModuleAction(me,'accounting','update')){b.hidden=true;return;}b.onclick=function(){var x=rows[+b.dataset.catalogFix],m=x.detail.match(/^اربط مستلزم (.+) بالصنف ووحدة المخزن من نموذج التسعير$/);if(x.kind==='contracts'){var nav=document.querySelector('[data-goto="contracting_entities"]');if(nav)nav.click();return;}window.SSMPDRenderAccounting.openSetupRepair(m?'supplies':x.kind,m?m[1]:x.name);render(container);};});
    }).catch(function(){if(panel.isConnected)panel.textContent='تعذر تحميل مراجعة إعدادات الحجز. أعد فتح القسم للمحاولة.';});
  }
  function renderSub(subView, container) {
    saveNav();
    var inShell = !!subView.closest(".acs");
    if (inShell && !catalogSections.some(function (s) { return s.key === state.section; })) state.section = "supplies";
    var section = catalogSections.filter(function (s) { return s.key === state.section; })[0];
    if (!section) {
      subView.innerHTML = '<div class="fc-group-intro"><h4>التسعير والخدمات والباكجز</h4><p>اختار القسم لعرض التفاصيل وإدارة الأسعار.</p></div><div class="fc-section-grid acc-catalog-grid">' +
        catalogSections.map(function (s) {
          return '<button type="button" class="fc-section-card" data-acc-section="' + s.key + '"><span class="fc-card-title">' + s.title +
            '</span><span class="fc-card-description">' + s.description + '</span><span class="fc-card-description">' +
            state[s.list].length + ' ' + s.unit + '</span><span class="fc-card-open">فتح القسم <span aria-hidden="true">←</span></span></button>';
        }).join("") + '</div>';
      subView.querySelectorAll("[data-acc-section]").forEach(function (button) {
        button.onclick = function () {
          state.section = button.getAttribute("data-acc-section");
          renderSub(subView, container);
          subView.querySelector("[data-acc-heading]").focus();
        };
      });
      renderCatalogIssues(subView,container);
      return;
    }
    subView.innerHTML = '<div class="fc-section-head">' + (inShell ? '' : '<button type="button" class="btn" data-acc-back>رجوع للأقسام</button>') + '<h4 tabindex="-1" data-acc-heading>' + section.title + '</h4>' + (inShell ? '<p class="fc-section-hint">' + section.description + '</p>' : '') + '</div><div data-acc-detail></div>';
    var detail = subView.querySelector("[data-acc-detail]");
    if (section.key === "packages") renderPackagesScreen(detail, container);
    else renderPricingScreen(detail, container);
    applyPermissions(detail);
    renderCatalogIssues(subView,container);
    var repair=state.pendingRepair;
    if(repair&&repair.section===state.section){
      state.pendingRepair=null;
      var matches=state[section.list].filter(function(row){return row.name===repair.name;});
      if(matches.length===1&&window.SSMPDRoles.canModuleAction(me,'accounting','update')){
        var back=function(){var nav=document.querySelector('[data-goto="reception_services"]');if(nav)nav.click();else render(container);};
        if(section.key==='supplies')openSupplyModal(matches[0],back);
        else if(section.key==='services')openServiceModal(matches[0],back);
        else if(section.key==='packages')openPackageModal(matches[0],back);
      }
    }
    if (inShell) return;
    subView.querySelector("[data-acc-back]").onclick = function () {
      state.section = null;
      renderSub(subView, container);
      subView.querySelector('[data-acc-section="' + section.key + '"]').focus();
    };
  }

  // ============ ١) تسعير الخدمات ============
  /* owner 2026-12-18 «حل سريع»: the pricing screens write the REAL shared catalogue (public.pricing_supplies / pricing_services /
     pricing_packages, incl. the package offer / booking fields) — four packages made «for practice» went live. A fixed warning at the top
     and next to every save button, and one confirm before every save / delete («حفظ على النظام الفعلي» / «رجوع» / ✕). Nothing disabled. */
  var LIVE_WARN = 'تنبيه: هذه الشاشة تعمل على البيانات الفعلية — أي حفظ هنا يظهر فورًا في النظام الحقيقي. للتجربة استخدم «ادخل وضع التجربة» من أعلى الشاشة.';
  function liveNote(where) {
    return '<p class="acc-live-warn" role="note" data-live-warn="' + where + '" style="margin:0 0 10px;padding:10px 12px;border-radius:12px;background:#FFF3EC;border:1px solid #F15A22;color:#8A3410;font-weight:700;line-height:1.8">' + LIVE_WARN + '</p>';
  }
  function liveSaveNote(backdrop, sel) {
    var b = backdrop && backdrop.querySelector(sel); if (!b || backdrop.querySelector('[data-live-warn="save"]')) return;
    var row = b.parentNode && b.parentNode !== backdrop ? b.parentNode : b; row.insertAdjacentHTML('beforebegin', liveNote('save'));
  }
  /* → Promise<boolean>; extra = the old question kept («تأكيد حذف …؟») */
  function liveConfirm(extra) {
    return new Promise(function (done) {
      var back = document.createElement('div'); back.className = 'modal-backdrop'; back.setAttribute('data-live-confirm', '');
      back.style.cssText = 'position:fixed;inset:0;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;z-index:100002;padding:16px';
      back.innerHTML = '<div role="alertdialog" aria-modal="true" aria-labelledby="live-c-t" style="background:#fff;border-radius:16px;max-width:420px;width:100%;padding:16px;display:grid;gap:12px">' +
        '<div style="display:flex;justify-content:space-between;align-items:center;gap:8px"><b id="live-c-t" style="color:#0F369D">تأكيد الحفظ على النظام الفعلي</b>' +
        '<button type="button" class="btn" data-live-x aria-label="إغلاق" style="width:40px;height:40px">✕</button></div>' +
        (extra ? '<p style="margin:0;font-weight:700" data-live-extra>' + extra + '</p>' : '') +
        '<p style="margin:0;line-height:1.8" data-live-msg>سيُحفظ هذا على النظام الفعلي. متابعة؟</p>' +
        '<div style="display:flex;gap:8px;flex-wrap:wrap"><button type="button" class="btn btn-primary" data-live-yes>حفظ على النظام الفعلي</button>' +
        '<button type="button" class="btn" data-live-no>رجوع</button></div></div>';
      document.body.appendChild(back);
      function finish(v) { document.removeEventListener('keydown', key, true); back.remove(); done(v); }
      function key(e) { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); finish(false); } }
      document.addEventListener('keydown', key, true);
      back.querySelector('[data-live-yes]').onclick = function () { finish(true); };
      back.querySelector('[data-live-no]').onclick = function () { finish(false); };
      back.querySelector('[data-live-x]').onclick = function () { finish(false); };
      back.addEventListener('click', function (e) { if (e.target === back) finish(false); });
      var no = back.querySelector('[data-live-no]'); if (no && no.focus) no.focus();
    });
  }
  /* «المستلزمات» calm look (owner 2026-12-29 «التلاتة مناسبين», approved mockup). Same table, ids, figures and number format; the head counts are
     the ones its cards head showed before. */
  var IC = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', more: '<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>', find: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/>',
    print: '<path d="M7 9V4h10v5M7 17H4v-7h16v7h-3M7 14h10v6H7z"/>', down: '<path d="M12 4v11M7 11l5 5 5-5M5 20h14"/>', up: '<path d="M12 16V5M7 9l5-5 5 5M5 20h14"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + IC[k] + '</svg>'; }
  function iconBtn(k, label, attr) { return '<button type="button" class="calm-icon-btn" aria-label="' + label + '" ' + attr + '>' + svg(k) + '</button>'; }
  function dialog(name, title, inner) { return '<dialog class="calm-dlg" data-sup-dlg="' + name + '" aria-label="' + title + '"><div class="calm-dlg-h">' + iconBtn('back', 'رجوع', 'data-sup-x') + '<h3>' + title + '</h3>' + iconBtn('x', 'إغلاق', 'data-sup-x') + '</div>' + inner + '</dialog>'; }
  function cash(n) { return numSpan(n) + ' <span class="calm-u">ج.م</span>'; }
  function suppliesHtml(inShell) {
    var list = state.supplies, types = {}, used = 0;
    list.forEach(function (s) { types[s.unit_type || "—"] = 1; if (num(s.consumption_per_patient) > 0) used++; });
    return '<div class="calm calm-one fcl" dir="rtl" data-fcl data-supplies-calm>' +
      '<header class="calm-top">' + (inShell ? iconBtn('back', 'رجوع', 'data-sup-back') : '') + '<div class="fcl-tt"><h2 tabindex="-1"' + (inShell ? ' data-acc-heading' : '') + '>المستلزمات والإضافات الطبية</h2><small>الحسابات › التسعير · التكلفة</small></div>' +
      '<div class="fcl-hx"><button type="button" class="calm-btn quiet" data-sup-open="how">شرح</button><button type="button" class="calm-btn primary" id="acc-add-supply">+ إضافة مستلزم</button></div>' + iconBtn('more', 'المزيد', 'data-sup-open="more"') + '</header>' +
      liveNote('top') +
      '<section class="calm-card calm-hero"><small>عدد المستلزمات</small><b>' + list.length + '</b><p></p><div class="calm-steps"><span><b>' + Object.keys(types).length + '</b>أنواع الوحدات</span><span><b>' + used + '</b>لها استهلاك افتراضي</span></div></section>' +
      (list.length ? '<label class="calm-search">' + svg('find') + '<input type="search" data-sup-q data-ac-search placeholder="ابحث باسم المستلزم" aria-label="بحث في المستلزمات" autocomplete="off"></label>' : '') +
      '<section class="calm-card"><div class="calm-lh"><h3>مستلزمات وإضافات طبية</h3></div>' +
      (list.length ?
        '<div class="fcl-tw"><table class="simple acc-table"><thead><tr>' +
        "<th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</th><th>نوع الوحدة</th><th>عدد الوحدات/عبوة</th><th>سعر العبوة</th>" +
        "<th> <!--ssmpd-i18n:%D8%AA%D9%83%D9%84%D9%81%D8%A9%20%D8%A7%D9%84%D9%88%D8%AD%D8%AF%D8%A9-->تكلفة الوحدة</th><th>استهلاك افتراضي/مريض</th><th></th></tr></thead><tbody>" +
        list.map(function (s) {
          return '<tr data-sup-row><td>' + s.name + '</td><td>' + (s.unit_type || "—") + '</td>' +
            '<td class="acc-col-num">' + numSpan(s.units_per_package) + '</td><td class="acc-col-num">' + cash(s.package_price) + '</td>' +
            '<td class="acc-col-num">' + cash(unitCost(s)) + '</td><td class="acc-col-num">' + numSpan(s.consumption_per_patient) + '</td>' +
            '<td class="fcl-acts"><button class="calm-btn quiet" data-edit-supply="' + s.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button> " +
            '<button class="calm-btn quiet" data-del-supply="' + s.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></td></tr>";
        }).join("") + '</tbody></table></div>'
        : '<div class="acc-empty calm-empty">لا توجد مستلزمات بعد. ابدأ بإضافة أول مستلزم لربطه بالخدمات.</div>') +
      '</section>' +
      dialog('how', 'شرح', '<div class="calm-dlg-b"><p>تكلفة العبوة والوحدة واستهلاك المستلزمات.</p><p>تكلفة الوحدة = سعر العبوة ÷ عدد الوحدات في العبوة.</p></div>') +
      dialog('more', 'المزيد', '<div class="fcl-mn"><button type="button" id="acc-print-supplies">' + svg('print') + 'طباعة</button><button type="button" id="acc-export-supplies">' + svg('down') + 'تنزيل Excel</button><button type="button" id="acc-import-supplies">' + svg('up') + 'رفع مستلزمات وأدوية Excel</button></div>') +
      '</div>';
  }
  function wireSupplies(root) {
    if (window.SSMPDLazy) window.SSMPDLazy.css('assets/css/finance-calm-screens.css?v=h-ce5ff3198f64').catch(function () {});
    function shut(x) { if (x.open && x.close) x.close(); else x.removeAttribute('open'); }
    root.querySelectorAll('[data-sup-open]').forEach(function (b) { b.onclick = function () { var x = root.querySelector('[data-sup-dlg="' + b.getAttribute('data-sup-open') + '"]'); if (x.showModal) x.showModal(); else x.setAttribute('open', ''); }; });
    root.querySelectorAll('[data-sup-x]').forEach(function (b) { b.onclick = function () { shut(b.closest('dialog')); }; });
    /* a press on «طباعة / Excel / رفع» closes the «المزيد» window first; the button's own handler follows */
    root.querySelectorAll('[data-sup-dlg="more"] .fcl-mn button').forEach(function (b) { b.addEventListener('click', function () { shut(b.closest('dialog')); }); });
    var back = root.querySelector('[data-sup-back]'); if (back) back.onclick = function () { if (window.SSMPDBackNav) window.SSMPDBackNav.back(); else window.history.back(); };
    var q = root.querySelector('[data-sup-q]');
    if (q) q.oninput = function () { var t = q.value.trim(); root.querySelectorAll('[data-sup-row]').forEach(function (r) { r.hidden = !!t && r.textContent.indexOf(t) < 0; }); };
    if (root.querySelector('[data-supplies-calm] [data-acc-heading]')) { var old = root.parentElement && root.parentElement.querySelector(':scope>.fc-section-head'); if (old) old.remove(); }
  }
  function renderPricingScreen(subView, container) {
    var html = "";
    var calmSupplies = state.section === "supplies";
    if (calmSupplies) html += suppliesHtml(!!subView.closest(".acs"));
    if (state.section === "services") {
    var uncategorized = state.services.filter(function(s){return !String(s.category || "").trim();});
    var visibleServices = state.serviceFilter === "uncategorized" ? uncategorized : state.services;
    html += '<div class="acc-card acc-revenue">' +
      '<div class="acc-card-head"><div><span class="acc-eyebrow">ضلع التسعير</span><h3>الخدمات والتسعير</h3></div>' +
      '<div class="acc-actions"><button class="btn" id="acc-print-services">🖨 طباعة</button> ' +
      '<button class="btn" id="acc-export-services">⬇ Excel</button> ' +
      '<button class="btn btn-primary" id="acc-add-service">+ إضافة خدمة</button></div></div>' +
      ('<div class="acc-actions" role="tablist" aria-label="تصنيف الخدمات"><button type="button" class="btn" role="tab" id="acc-services-all" aria-selected="'+(state.serviceFilter==='all')+'">كل الخدمات ('+state.services.length+')</button><button type="button" class="btn" role="tab" id="acc-services-uncategorized" aria-selected="'+(state.serviceFilter==='uncategorized')+'">خدمات بدون أقسام ('+uncategorized.length+')</button></div>') +
      (visibleServices.length ?
        '<div style="overflow-x:auto;"><table class="simple acc-table"><thead><tr>' +
        "<th> <!--ssmpd-i18n:%D8%A7%D9%84%D8%AE%D8%AF%D9%85%D8%A9-->الخدمة</th><th>سعر الخدمة</th><th>تكلفة المستلزمات</th><th> <!--ssmpd-i18n:%D8%A5%D8%AC%D9%85%D8%A7%D9%84%D9%8A%20%D8%A7%D9%84%D8%AA%D9%83%D9%84%D9%81%D8%A9-->إجمالي التكلفة</th>" +
        "<th>هامش الربح</th><th> <!--ssmpd-i18n:%D9%82%D9%8A%D9%85%D8%A9%20%D8%A7%D9%84%D8%B1%D8%A8%D8%AD-->قيمة الربح</th><th>السعر النهائي</th><th></th></tr></thead><tbody>" +
        visibleServices.map(function (s) {
          var t = serviceTotals(s);
          return '<tr><td>' + esc(s.name) + '<small style="display:block">'+esc(s.category || 'بدون قسم')+'</small></td><td class="acc-col-num">' + numSpan(s.base_price) + '</td><td class="acc-col-num">' + numSpan(t.materialsCost) + '</td>' +
            '<td class="acc-col-num">' + numSpan(t.totalCost) + '</td><td class="acc-col-num">' + pill("acc-margin", fmt(t.margin) + "%") + '</td>' +
            '<td class="acc-col-num">' + pill("acc-profit", fmt(t.profitValue)) + '</td>' +
            '<td class="acc-col-num">' + pill("acc-final", fmt(t.finalPrice)) + '</td>' +
            '<td><button class="btn-link" data-edit-service="' + s.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button> " +
            '<button class="btn-link" data-del-service="' + s.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></td></tr>";
        }).join("") + '</tbody></table></div>'
        : '<div class="acc-empty">لا توجد خدمات في هذا التاب</div>') +
      '</div>';

    }
    /* «المستلزمات» carries the warning inside its own screen and has its own head counts and search, so no cards layer on top */
    subView.innerHTML = (calmSupplies ? '' : liveNote('top')) + html;
    if (!calmSupplies) setTimeout(function () { if (window.SSMPDAccountsCards && subView.isConnected) window.SSMPDAccountsCards.decorate(subView, 'pricing-' + state.section); }, 0);
    else wireSupplies(subView);
    wirePricingScreen(subView, container);
  }

  function wirePricingScreen(subView, container) {
    function bind(id, handler) { var button = subView.querySelector("#" + id); if (button) button.onclick = handler; }
    var reload = function () { render(container); };
    bind("acc-import-supplies", function () { window.SSMPDInventoryCatalog.open({pricing:true,supplies:state.supplies,onSaved:function(){state.loaded=false;reload();}}); });
    bind("acc-add-supply", function () { openSupplyModal(null, reload); });
    subView.querySelectorAll("[data-edit-supply]").forEach(function (b) {
      b.onclick = function () { openSupplyModal(supplyById(b.getAttribute("data-edit-supply")), reload); };
    });
    subView.querySelectorAll("[data-del-supply]").forEach(function (b) {
      b.onclick = function () {
        liveConfirm("تأكيد حذف المستلزم؟").then(function (ok) { if (!ok) return;
        window.SSMPDDb.deletePricingSupply(b.getAttribute("data-del-supply")).then(function () {
          state.loaded = false; render(container);
        });
        });
      };
    });
    bind("acc-services-all", function(){state.serviceFilter="all";renderPricingScreen(subView,container);});
    bind("acc-services-uncategorized", function(){state.serviceFilter="uncategorized";renderPricingScreen(subView,container);});
    bind("acc-add-service", function () { openServiceModal(null, reload); });
    subView.querySelectorAll("[data-edit-service]").forEach(function (b) {
      b.onclick = function () { openServiceModal(serviceById(b.getAttribute("data-edit-service")), reload); };
    });
    subView.querySelectorAll("[data-del-service]").forEach(function (b) {
      b.onclick = function () {
        liveConfirm("تأكيد حذف الخدمة؟").then(function (ok) { if (!ok) return;
        window.SSMPDDb.deletePricingService(b.getAttribute("data-del-service")).then(function () {
          state.loaded = false; render(container);
        });
        });
      };
    });
    bind("acc-print-supplies", function () { printTable("مستلزمات/إضافات طبية", supTableRows()); });
    bind("acc-print-services", function () { printTable("الخدمات والتسعير", svcTableRows()); });
    bind("acc-export-supplies", function () { exportExcel("مستلزمات", supTableRows()); });
    bind("acc-export-services", function () { exportExcel("الخدمات", svcTableRows()); });
  }

  function supTableRows() {
    var rows = [["الاسم", "نوع الوحدة", "عدد الوحدات/عبوة", "سعر العبوة", "تكلفة الوحدة", "استهلاك افتراضي/مريض"]];
    state.supplies.forEach(function (s) {
      rows.push([s.name, s.unit_type || "", num(s.units_per_package), num(s.package_price), unitCost(s), num(s.consumption_per_patient)]);
    });
    return rows;
  }
  function svcTableRows() {
    var rows = [["الخدمة", "سعر الخدمة", "تكلفة المستلزمات", "إجمالي التكلفة", "هامش الربح %", "قيمة الربح", "السعر النهائي"]];
    state.services.forEach(function (s) {
      var t = serviceTotals(s);
      rows.push([s.name, num(s.base_price), t.materialsCost, t.totalCost, t.margin, t.profitValue, t.finalPrice]);
    });
    return rows;
  }
  function pkgTableRows() {
    var rows = [["الباكج", "طريقة السعر", "عدد الخدمات", "الإجمالي الفرعي", "نسبة الربح %", "قيمة الربح", "الإجمالي النهائي"]];
    state.packages.forEach(function (p) {
      var t = packageTotals(p);
      rows.push([p.name, t.fixed ? "ثابت" : "محسوب", (p.services_included || []).length, t.subtotal, t.fixed ? "—" : t.margin, t.fixed ? "—" : t.profitValue, t.finalTotal]);
    });
    return rows;
  }

  function printTable(title, rows) {
    var w = window.open("", "_blank");
    var html = '<html dir="rtl"><head><meta charset="utf-8"><title>' + title + '</title>' +
      '<style>body{font-family:Tahoma,sans-serif;padding:16px;}table{border-collapse:collapse;width:100%;}' +
      'td,th{border:1px solid #ccc;padding:6px 10px;text-align:right;font-size:13px;}th{background:#f0f0f0;}</style></head><body>' +
      '<h2>' + title + '</h2><table>' +
      rows.map(function (r, i) {
        return '<tr>' + r.map(function (c) { return (i === 0 ? '<th>' : '<td>') + c + (i === 0 ? '</th>' : '</td>'); }).join("") + '</tr>';
      }).join("") + '</table></body></html>';
    w.document.write(html);
    w.document.close();
    setTimeout(function () { w.print(); }, 300);
  }

  function exportExcel(name, rows) {
    /* item 17: Excel library on demand — load it, then run this again */
    if (!window.XLSX && window.SSMPDXlsx) { window.SSMPDXlsx.ready().then(function () { exportExcel(name, rows); }, function (e) { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error(e.message); }); return; }
    if (!window.XLSX) { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error("مكتبة Excel غير متاحة"); return; }
    var ws = window.XLSX.utils.aoa_to_sheet(rows);
    var wb = window.XLSX.utils.book_new();
    window.XLSX.utils.book_append_sheet(wb, ws, name.substring(0, 30));
    window.XLSX.writeFile(wb, name + ".xlsx");
  }

  // ---- مودال مستلزم ----
  function openSupplyModal(supply, onSaved) {
    supply = supply || {};
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal">' +
      '<h3>' + (supply.id ? "تعديل مستلزم" : "إضافة مستلزم") + '</h3>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D9%84%D8%A7%D8%B3%D9%85-->الاسم</label><input id=\"sp-name\" value=\"" + (supply.name || "") + '"></div>' +
      '<div class="field"><label>نوع الوحدة (علبة/زجاجة/عبوة...)</label><input id="sp-unit" value="' + (supply.unit_type || "") + '"></div>' +
      '<div class="field"><label>عدد الوحدات في العبوة</label><input id="sp-units" type="number" step="any" value="' + (supply.units_per_package != null ? supply.units_per_package : "") + '"></div>' +
      '<div class="field"><label>سعر العبوة</label><input id="sp-price" type="number" step="any" value="' + (supply.package_price != null ? supply.package_price : "") + '"></div>' +
      '<fieldset><legend>ربط المخزون</legend><div class="field"><label>الصنف من المخزن</label><select id="sp-inventory"><option value="">بدون ربط</option></select></div><div class="field"><label>كمية وحدة المخزن مقابل وحدة التسعير</label><input id="sp-inventory-quantity" type="number" min="0.0001" step="0.0001" value="'+esc(supply.inventory_quantity_per_unit)+'"></div><p>حدد التحويل حسب وحدة المخزن. لا يفترض النظام أن العبوة تساوي قطعة.</p><p data-inventory-error role="status"></p></fieldset>' +
      '<div class="field"><label>كمية الاستهلاك الافتراضية للمريض الواحد</label><input id="sp-consume" type="number" step="any" value="' + (supply.consumption_per_patient != null ? supply.consumption_per_patient : "") + '"></div>' +
      "<div style=\"margin-top:12px;\"><button class=\"btn btn-primary\" id=\"sp-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button> <button class=\"btn\" id=\"sp-cancel\"> <!--ssmpd-i18n:%D8%A5%D9%84%D8%BA%D8%A7%D8%A1-->إلغاء</button></div>" +
      '</div>';
    document.body.appendChild(backdrop);
    liveSaveNote(backdrop, '#sp-save');
    if(window.SSMPDDb.client){backdrop.querySelector('#sp-save').disabled=true;window.SSMPDDb.client.from('inventory_items').select('id,name,base_unit').eq('active',true).order('name').then(function(res){if(!backdrop.isConnected)return;if(res.error)throw res.error;backdrop.querySelector('#sp-save').disabled=false;backdrop.querySelector('#sp-inventory').innerHTML='<option value="">بدون ربط</option>'+(res.data||[]).map(function(i){return '<option value="'+esc(i.id)+'" '+(supply.inventory_item_id===i.id?'selected':'')+'>'+esc(i.name)+' — '+esc(i.base_unit)+'</option>';}).join('');}).catch(function(err){if(backdrop.isConnected){backdrop.querySelector('[data-inventory-error]').textContent=err.message;backdrop.querySelector('#sp-save').disabled=true;}});}
    document.getElementById("sp-cancel").onclick = function () { backdrop.remove(); };
    document.getElementById("sp-save").onclick = function () {
      var name = document.getElementById("sp-name").value.trim();
      if (!name) { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error("اكتب اسم المستلزم"); return; }
      var patch = {
        id: supply.id,
        name: name,
        unit_type: document.getElementById("sp-unit").value.trim(),
        units_per_package: num(document.getElementById("sp-units").value),
        package_price: num(document.getElementById("sp-price").value),
        consumption_per_patient: num(document.getElementById("sp-consume").value),
        inventory_item_id: backdrop.querySelector('#sp-inventory').value||null,
        inventory_quantity_per_unit: Number(backdrop.querySelector('#sp-inventory-quantity').value)||null
      };
      liveConfirm().then(function (ok) { if (!ok) return;
      window.SSMPDDb.savePricingSupply(patch, me && me.id).then(function () {
        backdrop.remove();
        state.loaded = false;
        onSaved();
      }).catch(function () { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error("تعذر الحفظ"); });
      });
    };
  }

  // ---- مودال خدمة (مع إضافات غير محدودة) ----
  function openServiceModal(service, onSaved) {
    service = service || {};
    var lines = (service.supplies_used || []).map(function(line){return Object.assign({},line);});
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal acc-service-modal" style="max-width:560px;">' +
      '<h3>' + (service.id ? "تعديل خدمة" : "إضافة خدمة") + '</h3>' +
      "<div class=\"field\"><label> <!--ssmpd-i18n:%D8%A7%D8%B3%D9%85%20%D8%A7%D9%84%D8%AE%D8%AF%D9%85%D8%A9-->اسم الخدمة</label><input id=\"sv-name\" value=\"" + esc(service.name) + '"></div>' +
      '<div class="field"><label for="sv-category">قسم الخدمة في سونو</label><input id="sv-category" list="sv-category-options" value="'+esc(service.category)+'"><datalist id="sv-category-options">'+Array.from(new Set(state.services.map(function(s){return String(s.category||"").trim();}).filter(Boolean))).sort().map(function(c){return '<option value="'+esc(c)+'"></option>';}).join('')+'</datalist></div>' +
      '<fieldset><legend>بيانات الطبيب من العقد</legend><div class="field"><label for="sv-contract">الطبيب وعقد الخدمة المعتمد</label><select id="sv-contract" disabled><option value="">جاري تحميل العقود</option></select></div><div id="sv-contract-detail" aria-live="polite"></div><button class="btn" id="sv-contract-retry" type="button" hidden>إعادة تحميل العقود</button></fieldset>' +
      '<div class="field"><label>سعر الخدمة (بدون مستلزمات)</label><input id="sv-price" type="number" min="0" step="any" value="' + (service.base_price != null ? service.base_price : "") + '"></div>' +
      '<div class="field"><label>هامش الربح %</label><input id="sv-margin" type="number" min="0" step="any" value="' + (service.profit_margin_percent != null ? service.profit_margin_percent : "") + '"></div>' +
      '<fieldset><legend>الحجز والخدمات</legend><label><input id="sv-booking" type="checkbox" '+(service.booking_enabled?'checked':'')+'> متاحة للحجز</label><div class="field"><label>كود الخدمة في عقد الطبيب</label><small>كود الخدمة مستقل عن كود الطبيب. يجب أن يطابق نطاق الخدمة في العقد.</small><input id="sv-code" value="'+esc(service.booking_code)+'"></div><div class="field"><label>القسم</label><input id="sv-department" value="'+esc(service.booking_department)+'"></div><div class="field"><label>مدة الخدمة بالدقائق</label><input id="sv-minutes" type="number" min="5" max="480" step="1" value="'+esc(service.booking_minutes)+'"></div><label><input id="sv-device" type="checkbox" '+(service.booking_requires_device?'checked':'')+'> تتطلب حجز جهاز</label></fieldset>' +
      '<h4>المستلزمات المستخدمة (غير محدودة)</h4>' +
      '<div id="sv-lines"></div>' +
      '<button class="btn" id="sv-add-line" type="button">+ إضافة مستلزم للخدمة</button>' +
      '<div id="sv-totals" style="margin-top:10px;font-size:13px;"></div><p id="sv-error" role="alert" hidden></p>' +
      "<div style=\"margin-top:12px;\"><button class=\"btn btn-primary\" id=\"sv-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button> <button class=\"btn\" id=\"sv-cancel\"> <!--ssmpd-i18n:%D8%A5%D9%84%D8%BA%D8%A7%D8%A1-->إلغاء</button></div>" +
      '</div>';
    document.body.appendChild(backdrop);
    liveSaveNote(backdrop, '#sv-save');

    var contractSelect = backdrop.querySelector('#sv-contract');
    var contractDetail = backdrop.querySelector('#sv-contract-detail');
    var contracts = [], saving = false, autoContractCode = null;
    function message(text) {
      var error = backdrop.querySelector('#sv-error');
      error.hidden = false; error.textContent = text; error.style.color = '#b42318';
      window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error(text);
    }
    function showContract() {
      var c = contracts.find(function(x){return x.id === contractSelect.value;});
      contractDetail.textContent = '';
      if (!c) return;
      var basis = {performed:'عند تنفيذ الخدمة',collected:'حسب التحصيل'};
      var scopes = {service:'الخدمة دون بنود المستلزمات',invoice:'إجمالي الفاتورة'};
      var deductions = {none:'بدون خصم مستلزمات',cost:'خصم تكلفة المستلزمات',sale:'خصم سعر بيع المستلزمات'};
      var deptScope = c.scope_kind === 'department' || String(c.service_scope||'').indexOf('قسم:') === 0, deptName = deptScope ? String(c.service_scope).slice(4) : '';
      var rows = [['الطبيب',c.doctor_name],['كود الطبيب',c.doctor_key],[deptScope ? 'نطاق العقد' : 'الخدمة في العقد', deptScope ? 'كل خدمات قسم '+deptName : c.service_scope],(c.fee_kind==='fixed'?['مبلغ ثابت لكل خدمة',String(c.fixed_amount)+' ج.م']:['نسبة الطبيب',String(c.rate)+'%']),['أساس الاستحقاق',basis[c.basis]],['وعاء النسبة',scopes[c.base_scope]],['خصم المستلزمات',deductions[c.deduction]],['فترة السريان',c.valid_from+' — '+c.valid_to],['مرجع العقد',c.reference]];
      contractDetail.innerHTML = '<p>بيانات معتمدة للعرض، تتحدث تلقائيًا باختيار العقد. نسبة الطبيب تختلف عن هامش ربح المركز.</p><dl>'+rows.map(function(r){return '<dt>'+esc(r[0])+'</dt><dd style="margin-inline-start:0;overflow-wrap:anywhere">'+esc(r[1])+'</dd>';}).join('')+'</dl>';
      var codeInput=backdrop.querySelector('#sv-code');
      if(!service.id && autoContractCode !== null && codeInput.value === autoContractCode)codeInput.value='';
      autoContractCode=null;
      if (deptScope) {
        var dn = document.createElement('p'); dn.textContent = 'عقد قسم: يسري على خدمات قسم «'+deptName+'» التي ليس للطبيب فيها عقد خدمة محددة. عقد الخدمة المحددة له الأولوية. لا يغيّر هذا الاختيار كود الخدمة.'; contractDetail.appendChild(dn);
        if (autoContractCode !== null && backdrop.querySelector('#sv-code').value === autoContractCode) backdrop.querySelector('#sv-code').value = '';
        autoContractCode = null; return;
      }
      var matches = state.services.filter(function(x){return x.booking_code === c.service_scope;});
      var nameMatches = state.services.filter(function(x){return x.name === c.service_scope;});
      var linked = matches.length === 1 ? matches[0] : (!matches.length && nameMatches.length === 1 ? nameMatches[0] : null);
      if (linked && linked.id !== service.id) {
        var note = document.createElement('p'); note.textContent = 'الخدمة موجودة بالفعل باسم «'+linked.name+'». افتحها لتعديل سجلها الأصلي بدل إنشاء نسخة أخرى.'; contractDetail.appendChild(note);
        var open = document.createElement('button'); open.type='button'; open.className='btn'; open.textContent='فتح الخدمة الموجودة'; open.onclick=function(){backdrop.remove();openServiceModal(linked,onSaved);}; contractDetail.appendChild(open);
      } else if (!linked && !service.id && !backdrop.querySelector('#sv-code').value.trim()) {
        backdrop.querySelector('#sv-code').value = c.service_scope; autoContractCode=c.service_scope;
      }
      if (linked && linked.booking_code !== c.service_scope) {
        var mismatch = document.createElement('p'); mismatch.textContent='نطاق العقد مسجل باسم الخدمة، بينما كودها هو «'+(linked.booking_code||'غير محدد')+'». يلزم توحيد نطاق العقد مع كود الخدمة من الأطباء والأتعاب وإعادة مراجعته قبل الربط للحجز.';contractDetail.appendChild(mismatch);
      }
      if (c.basis !== 'performed' || c.base_scope !== 'service' || !['none','cost'].includes(c.deduction)) {
        var warning=document.createElement('p');warning.textContent='هذا العقد لا يطابق شروط الحجز الحالية. راجع أساس الاستحقاق ووعاء النسبة وخصم المستلزمات في الأطباء والأتعاب. تظل الشروط المعتمدة كما هي حتى مراجعة عقد مناسب.';contractDetail.appendChild(warning);
      }
      var hint=document.createElement('p');hint.textContent='العقد لا يتضمن سعر الخدمة أو هامش ربح المركز أو مدة الحجز أو القسم. بيانات الخدمة المسجلة تظل مصدر هذه التفاصيل. اختيار العقد هنا لا يخصص الخدمة لطبيب واحد؛ استحقاق الطبيب يرتبط بالزيارة والخدمة المنفذة.';contractDetail.appendChild(hint);
    }
    function loadContracts() {
      var retry=backdrop.querySelector('#sv-contract-retry');retry.hidden=true;contractSelect.disabled=true;
      Promise.resolve().then(function(){return window.SSMPDDb.pricingDoctorContracts();}).then(function(result){
        if(!backdrop.isConnected)return;contracts=result.data||result||[];
        contractSelect.innerHTML='<option value="">اختياري — اختر الطبيب وعقد الخدمة</option>'+contracts.map(function(c){return '<option value="'+esc(c.id)+'">'+esc(c.doctor_name+' — '+(String(c.service_scope||'').indexOf('قسم:')===0?'كل خدمات قسم '+String(c.service_scope).slice(4):c.service_scope)+' — '+(c.fee_kind==='fixed'?c.fixed_amount+' ج.م ثابت':c.rate+'%'))+'</option>';}).join('');
        contractSelect.disabled=false;
        var related=contracts.filter(function(c){return service.id && (c.service_scope===service.booking_code||c.service_scope===service.name);});
        var deptRelated=contracts.filter(function(c){var dep=String(service.booking_department||service.category||'').trim();return service.id && dep && c.service_scope==='قسم:'+dep;});
        if(related.length===1){contractSelect.value=related[0].id;showContract();}
        else if(!related.length&&deptRelated.length===1){contractSelect.value=deptRelated[0].id;showContract();}
        else contractDetail.textContent=contracts.length?'اختر العقد لعرض بيانات الطبيب تلقائيًا.':'لا توجد عقود معتمدة وسارية الآن. راجع العقود في الحسابات ← الخزينة والدورة المالية ← الأطباء والأتعاب.';
      }).catch(function(){if(backdrop.isConnected){contractDetail.textContent='تعذر تحميل عقود الطبيب. أعد المحاولة؛ بيانات الخدمة التي أدخلتها ما زالت موجودة.';retry.hidden=false;}});
    }
    contractSelect.onchange=showContract;
    backdrop.querySelector('#sv-contract-retry').onclick=loadContracts;
    loadContracts();

    function supplyOptions(selected) {
      return "<option value=\"\"> <!--ssmpd-i18n:%E2%80%94%20%D8%A7%D8%AE%D8%AA%D8%B1%20%E2%80%94-->— اختر —</option>" + state.supplies.map(function (s) {
        return '<option value="' + s.id + '"' + (selected === s.id ? " selected" : "") + '>' + esc(s.name) + '</option>';
      }).join("");
    }
    function renderLines() {
      var el = document.getElementById("sv-lines");
      el.innerHTML = lines.map(function (l, i) {
        return '<div class="acc-line-row" data-line="' + i + '">' +
          '<select data-line-supply style="flex:2;">' + supplyOptions(l.supply_id) + '</select>' +
          "<input data-line-qty type=\"number\" step=\"any\" placeholder=\"الكمية\" data-i18n-placeholder=\"%D8%A7%D9%84%D9%83%D9%85%D9%8A%D8%A9\" data-i18n-placeholder=\"%D8%A7%D9%84%D9%83%D9%85%D9%8A%D8%A9\" value=\"" + (l.quantity != null ? l.quantity : "") + '" style="flex:1;">' +
          "<button class=\"btn-link\" data-line-del type=\"button\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div>";
      }).join("") || '<div class="acc-line-empty">لا يوجد مستلزمات مضافة لهذه الخدمة</div>';
      el.querySelectorAll("[data-line]").forEach(function (row) {
        var idx = Number(row.getAttribute("data-line"));
        row.querySelector("[data-line-supply]").onchange = function (e) { lines[idx].supply_id = e.target.value; updateTotals(); };
        row.querySelector("[data-line-qty]").oninput = function (e) { lines[idx].quantity = num(e.target.value); updateTotals(); };
        row.querySelector("[data-line-del]").onclick = function () { lines.splice(idx, 1); renderLines(); updateTotals(); };
      });
      updateTotals();
    }
    function updateTotals() {
      var tmp = { base_price: document.getElementById("sv-price").value, supplies_used: lines, profit_margin_percent: document.getElementById("sv-margin").value };
      var t = serviceTotals(tmp);
      document.getElementById("sv-totals").innerHTML = '<div class="acc-totals-strip">' +
        '<span>تكلفة المستلزمات: ' + numSpan(t.materialsCost) + '</span>' +
        '<span>إجمالي التكلفة: ' + numSpan(t.totalCost) + '</span>' +
        '<span>قيمة الربح: ' + numSpan(t.profitValue) + '</span>' +
        '<span class="acc-final-line">السعر النهائي: ' + numSpan(t.finalPrice) + '</span></div>';
    }
    document.getElementById("sv-add-line").onclick = function () { lines.push({ supply_id: "", quantity: 1 }); renderLines(); };
    document.getElementById("sv-price").oninput = updateTotals;
    document.getElementById("sv-margin").oninput = updateTotals;
    renderLines();

    document.getElementById("sv-cancel").onclick = function () { backdrop.remove(); };
    document.getElementById("sv-save").onclick = function () {
      if (saving) return;
      backdrop.querySelector('#sv-error').hidden = true;
      var name = document.getElementById("sv-name").value.trim();
      if (!name) { message('اكتب اسم الخدمة'); backdrop.querySelector('#sv-name').focus(); return; }
      var invalid = Array.from(backdrop.querySelectorAll('input[type="number"]')).find(function(el){return !el.checkValidity();});
      if (invalid) { message('راجع القيم الرقمية. مدة الخدمة عدد صحيح من 5 إلى 480 دقيقة، والسعر وهامش الربح لا يقلان عن صفر.'); invalid.reportValidity(); return; }
      var cleanLines = lines.filter(function (l) { return l.supply_id; });
      if (lines.some(function(l){return !l.supply_id || !Number.isFinite(Number(l.quantity)) || Number(l.quantity)<=0;})) {message('اختر الصنف واكتب كمية أكبر من صفر لكل مستلزم، أو احذف السطر غير المستخدم.');return;}
      var patch = {
        id: service.id,
        name: name,
        category: backdrop.querySelector("#sv-category").value.trim() || null,
        base_price: num(document.getElementById("sv-price").value),
        profit_margin_percent: num(document.getElementById("sv-margin").value),
        supplies_used: cleanLines,
        booking_enabled: backdrop.querySelector('#sv-booking').checked,
        booking_code: backdrop.querySelector('#sv-code').value.trim()||null,
        booking_department: backdrop.querySelector('#sv-department').value.trim()||null,
        booking_minutes: Number(backdrop.querySelector('#sv-minutes').value)||null,
        booking_requires_device: backdrop.querySelector('#sv-device').checked
      };
      if(patch.booking_enabled&&(!patch.booking_code||!patch.booking_department||!patch.booking_minutes)){message('أكمل كود وقسم ومدة الخدمة للحجز');return;}
      if(patch.booking_code && state.services.some(function(x){return x.id!==service.id && x.booking_code===patch.booking_code;})){message('كود الخدمة مستخدم بالفعل. افتح الخدمة المسجلة وعدّلها أو اختر كودًا مختلفًا للخدمة الجديدة.');return;}
      var saveButton=backdrop.querySelector('#sv-save'),saveLabel=saveButton.textContent;saving=true;saveButton.disabled=true;saveButton.textContent='جاري الحفظ…';
      liveConfirm().then(function(ok){if(!ok){saving=false;saveButton.disabled=false;saveButton.textContent=saveLabel;var stop=new Error('live-cancel');stop.liveCancel=true;throw stop;}return window.SSMPDDb.savePricingService(patch, me && me.id);}).then(function () {
        backdrop.remove();
        state.loaded = false;
        onSaved();
      }).catch(function (e) {
        if (e && e.liveCancel) return;
        var detail = e && e.message || '';
        if(e && e.code==='23505')detail='كود الخدمة مستخدم بالفعل. افتح الخدمة الأصلية أو اختر كودًا مختلفًا.';
        else if(e && e.code==='42501')detail='حسابك لا يملك صلاحية حفظ الخدمة. راجع صلاحية الإضافة أو التعديل في الحسابات مع مدير النظام.';
        else if(e && (e.code==='23514'||e.code==='22P02'))detail='راجع كود الخدمة والحقول الرقمية، وخاصة مدة الحجز الصحيحة من 5 إلى 480 دقيقة.';
        message('لم يتم حفظ الخدمة. '+(detail||'تعذر الاتصال بالخادم؛ أعد المحاولة.'));
      }).finally(function(){saving=false;saveButton.disabled=false;saveButton.textContent='حفظ';});
    };
  }

  // ============ ٢) الباكجز ============
  function renderPackagesScreen(subView, container) {
    /* owner 2026-12-18 «اخفي الباقات الأربعة»: a stopped package (active = false) is hidden, not deleted — folded under
       «عرض الباكدجات الموقوفة (N)»; one tap shows them with a «موقوف» mark. The numbers count the active ones only. */
    var allPackages = state.packages, stopped = allPackages.filter(function (p) { return p.active === false; });
    var activePackages = allPackages.filter(function (p) { return p.active !== false; });
    var totalValue = activePackages.reduce(function (s, p) { return s + packageTotals(p).finalTotal; }, 0);
    var calcPackages = activePackages.filter(function (p) { return !packageTotals(p).fixed; });
    var avgMargin = calcPackages.length ? calcPackages.reduce(function (s, p) { return s + num(p.profit_margin_percent); }, 0) / calcPackages.length : 0;

    var html = '<div class="kpi-grid" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin-bottom:18px;">' +
      '<div class="kpi-card"><div class="label">باكجات مُجهّزة</div><div class="value">' + activePackages.length + '</div></div>' +
      '<div class="kpi-card"><div class="label">متوسط نسبة الربح</div><div class="value small acc-num">' + fmt(avgMargin) + '%</div></div>' +
      '<div class="kpi-card"><div class="label">إجمالي قيمة الباكجات</div><div class="value small acc-num">' + fmt(totalValue) + '</div></div>' +
      '</div>';

    html += '<div class="acc-card acc-revenue">' +
      '<div class="acc-card-head"><div><span class="acc-eyebrow">تجميع خدمات</span><h3>الباكجز</h3></div>' +
      '<div class="acc-actions"><button class="btn" id="acc-print-packages">🖨 طباعة</button> ' +
      '<button class="btn" id="acc-export-packages">⬇ Excel</button> ' +
      '<button class="btn btn-primary" id="acc-add-package">+ إضافة باكج</button></div></div>' +
      (allPackages.length ?
        '<div style="overflow-x:auto;"><table class="simple acc-table"><thead><tr>' +
        '<th>الباكج</th><th>طريقة السعر</th><th>عدد الخدمات</th><th>الإجمالي الفرعي</th><th>نسبة الربح</th>' +
        "<th> <!--ssmpd-i18n:%D9%82%D9%8A%D9%85%D8%A9%20%D8%A7%D9%84%D8%B1%D8%A8%D8%AD-->قيمة الربح</th><th>الإجمالي النهائي</th><th></th></tr></thead><tbody>" +
        allPackages.map(function (p) {
          var t = packageTotals(p), off = p.active === false;
          return '<tr' + (off ? ' data-pkg-stopped hidden' : '') + '><td>' + p.name + (off ? ' <span class="acc-price-mode" data-pkg-off style="background:#FDECEA;color:#8E2A1B">موقوف</span>' : '') + '</td><td>' + (t.fixed ? '<span class="acc-price-mode is-fixed">ثابت</span>' : '<span class="acc-price-mode">محسوب</span>') + '</td><td class="acc-col-num">' + (p.services_included || []).length + '</td>' +
            '<td class="acc-col-num">' + numSpan(t.subtotal) + '</td><td class="acc-col-num">' + (t.fixed ? '—' : pill("acc-margin", fmt(t.margin) + "%")) + '</td>' +
            '<td class="acc-col-num">' + (t.fixed ? '—' : pill("acc-profit", fmt(t.profitValue))) + '</td>' +
            '<td class="acc-col-num">' + pill("acc-final", fmt(t.finalTotal)) + '</td>' +
            '<td><button class="btn-link" data-edit-package="' + p.id + "\"> <!--ssmpd-i18n:%D8%AA%D8%B9%D8%AF%D9%8A%D9%84-->تعديل</button> " +
            '<button class="btn-link" data-del-package="' + p.id + "\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></td></tr>";
        }).join("") + '</tbody></table></div>' +
        (stopped.length ? '<button type="button" class="btn" data-pkg-toggle aria-expanded="false" style="margin-top:8px">عرض الباكدجات الموقوفة (' + stopped.length + ')</button>' : '')
        : '<div class="acc-empty"><span class="acc-empty-icon">📦</span>لسه مفيش باكجات — جمّع أي مجموعة خدمات وحدد نسبة ربح الباكج نفسه</div>') +
      '</div>';
    subView.innerHTML = liveNote('top') + html;
    var pkgToggle = subView.querySelector('[data-pkg-toggle]');
    if (pkgToggle) pkgToggle.onclick = function () {
      var show = pkgToggle.getAttribute('aria-expanded') !== 'true';
      subView.querySelectorAll('[data-pkg-stopped]').forEach(function (r) { r.hidden = !show; });
      pkgToggle.setAttribute('aria-expanded', String(show));
      pkgToggle.textContent = (show ? 'إخفاء الباكدجات الموقوفة (' : 'عرض الباكدجات الموقوفة (') + stopped.length + ')';
    };
    setTimeout(function () { if (window.SSMPDAccountsCards && subView.isConnected) window.SSMPDAccountsCards.decorate(subView, 'pricing-packages'); }, 0);

    var reload = function () { render(container); };
    document.getElementById("acc-add-package").onclick = function () { openPackageModal(null, reload); };
    subView.querySelectorAll("[data-edit-package]").forEach(function (b) {
      b.onclick = function () { openPackageModal(packageById(b.getAttribute("data-edit-package")), reload); };
    });
    subView.querySelectorAll("[data-del-package]").forEach(function (b) {
      b.onclick = function () {
        liveConfirm("تأكيد حذف الباكج؟").then(function (ok) { if (!ok) return;
        window.SSMPDDb.deletePricingPackage(b.getAttribute("data-del-package")).then(function () {
          state.loaded = false; render(container);
        });
        });
      };
    });
    document.getElementById("acc-print-packages").onclick = function () { printTable("الباكجز", pkgTableRows()); };
    document.getElementById("acc-export-packages").onclick = function () { exportExcel("الباكجز", pkgTableRows()); };
  }

  function packageById(id) {
    return state.packages.filter(function (p) { return p.id === id; })[0];
  }

  function openPackageModal(pkg, onSaved) {
    pkg = pkg || {};
    var lines = (pkg.services_included || []).slice();
    var fixedMode = pkg.booking_fixed_price != null && num(pkg.booking_fixed_price) > 0;
    var backdrop = document.createElement("div");
    backdrop.className = "modal-backdrop";
    backdrop.innerHTML = '<div class="modal" style="max-width:560px;">' +
      '<h3>' + (pkg.id ? "تعديل باكج" : "إضافة باكج") + '</h3>' +
      '<div class="field"><label>اسم الباكج</label><input id="pk-name" value="' + (pkg.name || "") + '"></div>' +
      '<fieldset data-pk-price><legend>سعر الباكج</legend><div class="acc-price-seg" role="radiogroup"><button type="button" id="pk-mode-calc" role="radio">محسوب من الخدمات<small>إجمالي الخدمات + نسبة الربح</small></button><button type="button" id="pk-mode-fixed" role="radio">سعر ثابت<small>الرقم اللي هتكتبه</small></button></div>' +
      '<div class="field" id="pk-fixed-wrap"><label>سعر الباكج الثابت (ج.م)</label><input id="pk-fixed" type="number" min="1" step="0.01" value="' + esc(pkg.booking_fixed_price != null ? pkg.booking_fixed_price : "") + '"></div>' +
      '<div class="field"><label>نسبة الربح % (على إجمالي الباكج)</label><input id="pk-margin" type="number" step="any" value="' + (pkg.profit_margin_percent != null ? pkg.profit_margin_percent : "") + '"></div>' +
      '<p class="acc-price-note" id="pk-price-note"></p></fieldset>' +
      '<fieldset><legend>زيارات الباكج</legend><label><input id="pk-booking" type="checkbox" '+(pkg.booking_enabled?'checked':'')+'> متاح للتعاقد من الحجز</label><label><input id="pk-variable" type="checkbox" '+(pkg.booking_variable_visits?'checked':'')+'> عدد الزيارات تحدده المريضة عند التعاقد (الباكج يمثّل زيارة واحدة والسعر للزيارة)</label><label><input id="pk-conditional" type="checkbox" '+(pkg.conditional_offer?'checked':'')+'> عرض مشروط — الخصم بشرط إكمال الباكدج (عند الإلغاء الجلسات المستخدمة تتحسب بسعرها المنفرد، والشرط بيتطبع في عقد المريض)</label><div class="field"><label>عدد الزيارات</label><input id="pk-visits" type="number" min="1" max="365" value="'+esc(pkg.booking_visits||1)+'"></div><div class="field"><label>الصلاحية بالأيام</label><input id="pk-validity" type="number" min="1" max="3650" value="'+esc(pkg.booking_validity_days||(pkg.id?30:120))+'"> <span class="acc-days-presets"><button class="btn" type="button" data-pk-days="30">شهر (30 يوم)</button> <button class="btn" type="button" data-pk-days="90">3 شهور (90 يوم)</button> <button class="btn" type="button" id="pk-4m" data-pk-days="120">4 شهور (120 يوم)</button> <button class="btn" type="button" data-pk-days="150">5 شهور (150 يوم)</button></span></div><div class="field"><label>شروط التعاقد والمشمولات</label><textarea id="pk-terms">'+esc(pkg.booking_terms)+'</textarea></div></fieldset>' +
      '<fieldset data-pk-offer><legend>العرض ودفع الباكج</legend><div class="field"><label>يتباع من (اختياري)</label><input id="pk-sell-from" type="date" value="'+esc(pkg.booking_sell_from||"")+'"></div><div class="field"><label>يتباع لحد (اختياري)</label><input id="pk-sell-until" type="date" value="'+esc(pkg.booking_sell_until||"")+'"></div><div class="field"><label>أقل دفعة أولى % من قيمة الباكج</label><input id="pk-min-first" type="number" min="0" max="100" step="0.01" value="'+esc(pkg.id?(pkg.booking_min_first_percent==null?"":pkg.booking_min_first_percent):25)+'"></div><p style="font-size:12px;color:#5b6577;margin:0">بعد آخر يوم في العرض الباكج مش بيظهر في «تعاقد على باكج»، واللي اتباع بيفضل ساري مدته. المريض لازم يدفع النسبة دي قبل أول جلسة، وكل دفعة بعدها متقلش عن النسبة دي أو الباقي على الزيارات اللي فاضلة. سيبها فاضية = مفيش حد.</p></fieldset>' +
      '<h4>الخدمات المضمومة (غير محدودة)</h4>' +
      '<div id="pk-lines"></div>' +
      '<button class="btn" id="pk-add-line" type="button">+ إضافة خدمة للباكج</button>' +
      '<div id="pk-totals" style="margin-top:10px;font-size:13px;"></div>' +
      "<div style=\"margin-top:12px;\"><button class=\"btn btn-primary\" id=\"pk-save\"> <!--ssmpd-i18n:%D8%AD%D9%81%D8%B8-->حفظ</button> <button class=\"btn\" id=\"pk-cancel\"> <!--ssmpd-i18n:%D8%A5%D9%84%D8%BA%D8%A7%D8%A1-->إلغاء</button></div>" +
      '</div>';
    document.body.appendChild(backdrop);
    liveSaveNote(backdrop, '#pk-save');

    function serviceOptions(selected) {
      return "<option value=\"\"> <!--ssmpd-i18n:%E2%80%94%20%D8%A7%D8%AE%D8%AA%D8%B1%20%E2%80%94-->— اختر —</option>" + state.services.map(function (s) {
        return '<option value="' + s.id + '"' + (selected === s.id ? " selected" : "") + '>' + s.name + ' (' + fmt(serviceTotals(s).finalPrice) + ')</option>';
      }).join("");
    }
    function renderLines() {
      var el = document.getElementById("pk-lines");
      el.innerHTML = lines.map(function (l, i) {
        return '<div class="acc-line-row" data-line="' + i + '">' +
          '<label>رقم الزيارة<input data-line-visit type="number" min="1" step="1" value="'+esc(l.visit_no||1)+'"></label>'+
          '<select data-line-service style="flex:2;">' + serviceOptions(l.service_id) + '</select>' +
          "<input data-line-qty type=\"number\" step=\"any\" placeholder=\"الكمية\" data-i18n-placeholder=\"%D8%A7%D9%84%D9%83%D9%85%D9%8A%D8%A9\" data-i18n-placeholder=\"%D8%A7%D9%84%D9%83%D9%85%D9%8A%D8%A9\" value=\"" + (l.quantity != null ? l.quantity : 1) + '" style="flex:1;">' +
          "<button class=\"btn-link\" data-line-del type=\"button\"> <!--ssmpd-i18n:%D8%AD%D8%B0%D9%81-->حذف</button></div>";
      }).join("") || '<div class="acc-line-empty">لا يوجد خدمات مضافة لهذا الباكج</div>';
      el.querySelectorAll("[data-line]").forEach(function (row) {
        var idx = Number(row.getAttribute("data-line"));
        row.querySelector("[data-line-visit]").oninput = function(ev){ lines[idx].visit_no=Number(ev.target.value); };
        row.querySelector("[data-line-service]").onchange = function (e) { lines[idx].service_id = e.target.value; updateTotals(); };
        row.querySelector("[data-line-qty]").oninput = function (e) { lines[idx].quantity = num(e.target.value) || 1; updateTotals(); };
        row.querySelector("[data-line-del]").onclick = function () { lines.splice(idx, 1); renderLines(); updateTotals(); };
      });
      updateTotals();
    }
    function updateTotals() {
      var tmp = { services_included: lines, profit_margin_percent: document.getElementById("pk-margin").value, booking_fixed_price: fixedMode ? document.getElementById("pk-fixed").value : null };
      var t = packageTotals(tmp);
      if (t.fixed) {
        document.getElementById("pk-totals").innerHTML = '<div class="acc-totals-strip">' +
          '<span>الخدمات منفردة: ' + numSpan(t.subtotal) + '</span>' +
          '<span class="acc-final-line">سعر الباكج في الاستقبال: ' + numSpan(t.finalTotal) + '</span>' +
          (t.subtotal > t.finalTotal ? '<span class="acc-saving">المريض بيوفّر: ' + numSpan(t.subtotal - t.finalTotal) + '</span>' : '') + '</div>' +
          (t.finalTotal > t.subtotal ? '<p class="acc-fixed-warn" id="pk-fixed-warn">تنبيه: سعر الباكج أعلى من الخدمات منفردة بـ ' + fmt(t.finalTotal - t.subtotal) + ' ج.م — المريض هيدفع أكتر لو اشترى الباكج. اتأكد من الرقم قبل الحفظ.</p>' : '');
      } else {
        document.getElementById("pk-totals").innerHTML = '<div class="acc-totals-strip">' +
          '<span>الإجمالي الفرعي: ' + numSpan(t.subtotal) + '</span>' +
          '<span>قيمة الربح: ' + numSpan(t.profitValue) + '</span>' +
          '<span class="acc-final-line">الإجمالي النهائي: ' + numSpan(t.finalTotal) + '</span></div>';
      }
    }
    document.getElementById("pk-add-line").onclick = function () { lines.push({ service_id: "", quantity: 1 }); renderLines(); };
    (function () {
      var variable = document.getElementById("pk-variable"), visits = document.getElementById("pk-visits");
      function sync() { if (variable.checked) visits.value = 1; visits.disabled = variable.checked; }
      variable.onchange = sync; sync();
    })();
    backdrop.querySelectorAll("[data-pk-days]").forEach(function (b) { b.onclick = function () { document.getElementById("pk-validity").value = b.getAttribute("data-pk-days"); }; });
    function setPriceMode(fixed) {
      fixedMode = fixed;
      document.getElementById("pk-mode-fixed").className = fixed ? "on" : "";
      document.getElementById("pk-mode-calc").className = fixed ? "" : "on";
      document.getElementById("pk-mode-fixed").setAttribute("aria-checked", fixed ? "true" : "false");
      document.getElementById("pk-mode-calc").setAttribute("aria-checked", fixed ? "false" : "true");
      document.getElementById("pk-fixed-wrap").style.display = fixed ? "" : "none";
      document.getElementById("pk-margin").disabled = fixed;
      document.getElementById("pk-price-note").textContent = fixed
        ? "السعر الثابت هو اللي هيظهر في «تعاقد على باكج» في الاستقبال، ومش هيتغير لما سعر أي خدمة جوه الباكج يتغير. نسبة الربح مش مستخدمة."
        : "السعر بيتحسب من أسعار الخدمات + نسبة الربح، وبيتغير لوحده لما سعر أي خدمة يتغير (زي آخر أي عرض).";
      updateTotals();
    }
    document.getElementById("pk-mode-calc").onclick = function () { setPriceMode(false); };
    document.getElementById("pk-mode-fixed").onclick = function () { setPriceMode(true); if (!document.getElementById("pk-fixed").value) document.getElementById("pk-fixed").focus(); };
    document.getElementById("pk-fixed").oninput = updateTotals;
    document.getElementById("pk-margin").oninput = updateTotals;
    renderLines();
    setPriceMode(fixedMode);

    document.getElementById("pk-cancel").onclick = function () { backdrop.remove(); };
    document.getElementById("pk-save").onclick = function () {
      var name = document.getElementById("pk-name").value.trim();
      if (!name) { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error("اكتب اسم الباكج"); return; }
      var cleanLines = lines.filter(function (l) { return l.service_id; });
      var patch = {
        id: pkg.id,
        name: name,
        profit_margin_percent: num(document.getElementById("pk-margin").value),
        services_included: cleanLines.map(function(l){return Object.assign({},l,{visit_no:l.visit_no||1});}),
        booking_enabled: backdrop.querySelector('#pk-booking').checked,
        booking_visits: backdrop.querySelector('#pk-variable').checked?1:(Number(backdrop.querySelector('#pk-visits').value)||null),
        booking_variable_visits: backdrop.querySelector('#pk-variable').checked,
        conditional_offer: backdrop.querySelector('#pk-conditional').checked,
        booking_validity_days: Number(backdrop.querySelector('#pk-validity').value)||null,
        booking_terms: backdrop.querySelector('#pk-terms').value.trim(),
        booking_sell_from: backdrop.querySelector('#pk-sell-from').value || null,
        booking_sell_until: backdrop.querySelector('#pk-sell-until').value || null,
        booking_min_first_percent: backdrop.querySelector('#pk-min-first').value === '' ? null : Number(backdrop.querySelector('#pk-min-first').value),
        booking_fixed_price: fixedMode ? Number(document.getElementById("pk-fixed").value) : null
      };
      if (fixedMode && !(patch.booking_fixed_price > 0)) { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error("اكتب سعر الباكج الثابت (أكبر من صفر)"); return; }
      if (patch.booking_sell_from && patch.booking_sell_until && patch.booking_sell_from > patch.booking_sell_until) { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error("«يتباع لحد» لازم يكون بعد «يتباع من»"); return; }
      if (patch.booking_min_first_percent != null && !(patch.booking_min_first_percent >= 0 && patch.booking_min_first_percent <= 100)) { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error("أقل دفعة أولى بين 0 و100 ٪"); return; }
      liveConfirm().then(function (ok) { if (!ok) return;
      window.SSMPDDb.savePricingPackage(patch, me && me.id).then(function () {
        backdrop.remove();
        state.loaded = false;
        onSaved();
      }).catch(function () { window.SSMPDToast && window.SSMPDToast.error && window.SSMPDToast.error("تعذر الحفظ"); });
      });
    };
  }

  window.SSMPDRenderAccounting = { render: render, openSetupRepair: function(section,name){if(!['supplies','services','packages'].includes(section))return;navRestored=true;state.subTab='pricing';state.section=section;state.loaded=false;state.pendingRepair={section:section,name:name||null};}, selectSection: function(sub,section){navRestored=true;state.pendingRepair=null;state.subTab=sub;state.section=section||null;state.loaded=false;}, openCash: function(section,container) { navRestored=true;state.subTab = "cash"; if(window.SSMPDFinanceCash.openSection)window.SSMPDFinanceCash.openSection(section);render(container); }, openInventory: function() { navRestored=true;state.subTab = "inventory"; } };
})();


