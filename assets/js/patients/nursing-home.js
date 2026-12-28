/* «شغل اليوم — التمريض»: the buttons a nurse / storekeeper uses every day, visible on the nursing screen (owner «جميل طبقه» 2026-11-28,
   mockup docs/ui-references/mockups/nursing-home.html, Sonu Glass). No section tree: each button lands straight on its action.
   Nothing new on the server: every button reuses an existing flow (rule 11) and appears ONLY when this role can use it (rule 9):
   - «استهلاك الزيارة / طقم الفيتلة / العلامات الحيوية»: the nursing screen's own buttons and triage (clicked for you);
   - «صرف داخلي من مخزني / فتحت عبوة جديدة / صرف مستلزم إضافي / طلب توريد / تحويل واستلام / جرد / رصيد مخزني / سجل الحركات»:
     open the matching view of «المخزون» directly (inventory_consume_at kind issue, as the usage form does). «فتحت عبوة جديدة» pre-fills quantity 1 and the
     purpose «فتح عبوة جديدة — <القسم>». No cost price is shown by this panel. */
(function (w, d) {
  'use strict';
  if (w.__SWNWNursingHomeV1) return; w.__SWNWNursingHomeV1 = true;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function invOk() { var R = w.SSMPDRoles, a = admin(); return !!(R && a && R.canSeeTab && R.canSeeTab(a, 'inventory') && (!R.canModuleAction || R.canModuleAction(a, 'inventory', 'create')) && w.SSMPDRenderInventory && w.SSMPDRenderInventory.go); }
  /* rule 9: the inventory buttons appear only when THIS user works in a store: the inventory snapshot says can_receive / can_manage for their own location
     (inventory_location_staff row, the same test the usage form of the inventory screen makes). A nurse without a store never sees them. */
  var store = { id: null, ok: null, manage: false, loc: null, at: 0, busy: false }, last = {};
  function snapshot() { var db = w.SSMPDDb, c = db && db.client; return c && c.rpc ? c.rpc('inventory_workspace_snapshot', { p_location: null }) : Promise.reject(new Error('no db')); }
  function ensure() {
    var a = admin(), id = a && a.id; if (!id || !invOk()) return;
    if (store.id === id && store.ok !== null && Date.now() - store.at < 60000) return; if (store.busy) return;
    store.busy = true;
    snapshot().then(function (r) { var dd = (r && r.data !== undefined ? r.data : r) || {}; store = { id: id, ok: !!(dd.can_receive || dd.can_manage), manage: !!dd.can_manage, loc: dd.location_id || null, at: Date.now(), busy: false }; refresh(); })
      .catch(function () { store = { id: id, ok: false, manage: false, loc: null, at: Date.now(), busy: false }; refresh(); });
  }
  /* first match wins: nurses' daily work first (main-chat heatmap: tasks, patient search/visits, «تنفيذ»), «صرف مستلزمات» pinned (owner table 2026-12-03) */
  var TOP = ['vitals', 'visit', 'patient', 'issue', 'nurwaste'], PIN = { patient: 1 };
  function norm(v) { return String(v == null ? '' : v).trim().toLowerCase().replace(/[٠-٩]/g, function (n) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(n); }).replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[\u064B-\u0652]/g, ''); }
  function filter(box) { var q = box.querySelector('[data-nh-more-q]'), t = norm(q && q.value), n = 0; box.querySelectorAll('[data-nh-action]').forEach(function (b) { var ok = !t || norm(b.textContent).indexOf(t) !== -1; b.hidden = !ok; if (ok) n++; }); box.querySelectorAll('[data-nh-grp]').forEach(function (g) { g.hidden = !g.querySelector('[data-nh-action]:not([hidden])'); }); var none = box.querySelector('[data-nh-more-none]'); if (none) none.hidden = n > 0; }
  d.addEventListener('input', function (e) { var q = e.target && e.target.closest && e.target.closest('[data-nh-more-q]'); if (q) filter(q.closest('[data-nh-more]')); });
  d.addEventListener('click', function (e) { var x = e.target && e.target.closest && e.target.closest('[data-nh-more-x]'); if (!x) return; var box = x.closest('[data-nh-more]'); box.querySelector('[data-nh-more-q]').value = ''; filter(box); box.open = false; });
  /* the store check lands after the first paint: keep «⋯ المزيد» open and its search when the panel repaints */
  function refresh() { var host = d.querySelector('[data-nh]'); if (!host) return; var old = host.querySelector('[data-nh-more]'), open = !!(old && old.open), q = old ? old.querySelector('[data-nh-more-q]').value : ''; host.innerHTML = inner(last); var box = host.querySelector('[data-nh-more]'); if (box && open) { box.open = true; box.querySelector('[data-nh-more-q]').value = q; filter(box); } }
  function manageOk() { var a = admin(); return !!(a && store.id === a.id && store.manage === true); }
  function storeOk() { var a = admin(); return !!(a && store.id === a.id && store.ok === true); }
  var ICON = { i1: '#EAF0FF|#0F369D', i2: '#FFF1E8|#F15A22', i3: 'var(--c-positive-tint)|var(--c-positive)', i4: '#EEE9FB|#5B3FB5' };
  function btn(key, cls, ico, glyph, title, hint, pri) { return '<button type="button" class="nh-act' + (pri ? ' pri' : '') + '" data-nd="nh" data-act="' + key + '" data-nh-action="' + key + '"><span class="nh-ico ' + ico + '" aria-hidden="true">' + glyph + '</span><b>' + esc(title) + '</b><small>' + esc(hint) + '</small></button>'; }
  function inner(o) {
    o = o || {};
    var inv = invOk() && storeOk(), g1 = '', g2 = '';
    if (o.performer) g1 += btn('visit', '', 'i1', '＋', 'استهلاك الزيارة', 'سجّل المستلزمات اللي اتصرفت على زيارة المريض', true);
    if (inv) {
      g1 += btn('issue', '', 'i3', '↗', 'صرف داخلي من مخزني', 'صرف صنف من مخزنك لاستخدام داخلي', true);
      g1 += btn('pack', '', 'i3', '◨', 'فتحت عبوة جديدة', 'اختار الصنف والكمية 1 والغرض بيتكتب لوحده', true);
      g1 += btn('patient', '', 'i1', '✚', 'صرف مستلزم إضافي لمريض', 'مستلزم زيادة على الخدمة');
      if (manageOk()) g1 += btn('waste', '', 'i2', '✕', 'تسجيل هالك', 'صنف اتلف أو انتهت صلاحيته (من مخزنك، بسبب)');
    }
    /* 2026-12-28: a nurse records waste herself (inventory-nurse-waste.js); nursing-day-ops.js opens it. The storekeeper's «تسجيل هالك» above stays as it is */
    if (o.waste) g1 += btn('nurwaste', '', 'i2', '✕', 'تسجيل هالك القسم', 'صنف تالف أو منتهي الصلاحية من مخزن قسمك');
    if (o.kit) g1 += btn('kit', '', 'i4', '♥', 'طقم الفيتلة', 'مستلزمات قياس العلامات الحيوية');
    if (inv) {
      g2 += btn('request', '', 'i1', '▦', 'طلب توريد', 'اطلب أصناف ناقصة');
      g2 += btn('transfer', '', 'i4', '⇄', 'تحويل / استلام من مخزن', 'حوّل لمخزن تاني أو استلم تحويل واصل');
      g2 += btn('count', '', 'i3', '✓', 'جرد', 'عدّ الأصناف وسجّل الفرق');
      g2 += btn('balance', '', 'i1', '▤', 'رصيد مخزني', 'الكمية المتاحة والصلاحيات');
      g2 += btn('moves', '', 'i1', '≡', 'سجل الحركات', 'كل الصرف والاستلام');
    }
    /* request 63 (2026-12-27): three read-only screens for the head nurse and the managers; nursing-day-ops.js opens them */
    var g4 = !o.stores ? '' : btn('stmoves', '', 'i1', '⇅', 'حركة المخازن', 'اتصرف إيه، ومين لسه ما سجلش') + btn('stwaste', '', 'i2', '✕', 'الهالك', 'الصنف والسبب ومين سجله') + btn('stexpiry', '', 'i3', '◷', 'صلاحية الأدوية', 'اللي انتهى، واللي هينتهي خلال 3 شهور');
    var g3 = o.triage ? btn('vitals', '', 'i3', '♥', 'العلامات الحيوية', 'قياس وتسجيل وإبلاغ الدكتور لأول مريض مستني', true) : '';
    function grp(t, sub, b, attr) { return b ? '<section class="nh-grp"' + (attr || ' data-nh-grp') + '><div class="nh-gh"><h4>' + t + '</h4><small>' + sub + '</small></div><div class="nh-btns">' + b + '</div></section>' : ''; }
    /* «الأكتر استخدام» + «⋯ المزيد» (owner «أيوه، ابدأ في شاشات التمريض» 2026-12-04, mockup usage-ranked-buttons.html §1/§5):
       the same buttons, same gates; up to 4 out front in TOP order, 📌 = pinned by the owner's table; the rest stay one tap away. */
    var all = { g1: g1, g2: g2, g3: g3 }, top = [], RX = /<button type="button" class="nh-act[^"]*" data-nd="nh" data-act="([a-z]+)"[\s\S]*?<\/button>/g;
    TOP.forEach(function (k) { if (top.length >= 4) return; for (var g in all) { RX.lastIndex = 0; var m; while ((m = RX.exec(all[g]))) { if (m[1] === k) { all[g] = all[g].replace(m[0], ''); top.push(PIN[k] ? m[0].replace('<b>', '<b><span class="nh-pin" title="مثبّت">📌</span>') : m[0]); return; } } } });
    var rest = (all.g1 + all.g2 + all.g3).match(/data-nd="nh"/g), n = rest ? rest.length : 0;
    var more = grp('الصرف والاستهلاك', 'اللي بتعمله كل يوم', all.g1) + grp('المخزن والتوريد', 'مخزنك', all.g2) + grp('المريض', 'قبل الدكتور', all.g3);
    var watch = grp('متابعة المخازن', 'لرئيس التمريض والإدارة', g4, ' data-nh-stores');
    if (!top.length) return watch + more;
    return grp('الأكتر استخدام', 'شغل كل يوم', top.join(''), ' data-nh-top') + watch + (n ? '<details class="nh-more" data-nh-more><summary><span aria-hidden="true">⋯</span> المزيد <span class="nh-more-n">' + n + '</span></summary><div class="nh-more-body"><p class="nh-more-head"><input type="search" data-nh-more-q placeholder="اكتب اسم الزرار…" aria-label="بحث في المزيد من أزرار شغل اليوم" autocomplete="off"><button type="button" class="nh-more-x" data-nh-more-x aria-label="قفل">✕</button></p>' + more + '<p class="nh-more-none" data-nh-more-none hidden>مفيش زرار بالاسم ده هنا.</p></div></details>' : '');
  }
  function html(o) { last = o || {}; ensure(); return '<div class="nh" data-nh>' + inner(last) + '</div>'; }
  function gotoInventory(view, after) {
    var nav = d.querySelector('[data-goto=inventory]'); if (!nav) return false;
    nav.click(); setTimeout(function () { w.SSMPDRenderInventory.go(view); if (after) waitFor(after); }, 60); return true;
  }
  var waiter = null;
  function waitFor(fn) { if (waiter) clearInterval(waiter); var n = 0; waiter = setInterval(function () { if (fn() || ++n > 40) { clearInterval(waiter); waiter = null; } }, 150); }
  function section() { var a = d.querySelector('[data-nd-root] .nd-tab.on,[data-nd-root] [data-nd=tab].on,[data-nd-root] [aria-selected=true]'); return a ? a.textContent.trim() : ''; }
  function act(name, root) {
    root = root || d;
    if (name === 'visit') { var p = root.querySelector('[data-nd=performer]'); if (p) p.click(); return; }
    if (name === 'kit') { var k = root.querySelector('[data-nd=kit]'); if (k) k.click(); return; }
    if (name === 'vitals') { var t = root.querySelector('[data-nd=triage]'); if (t) t.click(); else if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show('مفيش مريض مستني دلوقتي', 'error'); return; }
    var map = { issue: 'usage', pack: 'usage', patient: 'usage', waste: 'items', request: 'requests', transfer: 'transfers', count: 'counts', balance: 'balances', moves: 'movements' };
    if (!map[name]) return;
    if (!storeOk() || (name === 'waste' && !manageOk())) return;
    if (store.loc && w.SSMPDInventoryWorkspace && w.SSMPDInventoryWorkspace.select) w.SSMPDInventoryWorkspace.select(store.loc);
    if (waiter) { clearInterval(waiter); waiter = null; }
    var after = name === 'pack' ? function () { var f = d.querySelector('[data-w-usage]'); if (!f) return false; var q = f.querySelector('[name=quantity]'), n = f.querySelector('[name=note]'), sec = section(); if (q) q.value = '1'; if (n) n.value = 'فتح عبوة جديدة' + (sec ? ' — ' + sec : ''); var it = f.querySelector('[name=item]'); if (it && it.focus) it.focus();
      /* «العبوة المفتوحة» (mig 20261214120000): an item counted per patient must not be issued whole here too (double count) */
      if (!f.querySelector('[data-op-warn]')) f.insertAdjacentHTML('afterbegin', '<p class="nd-sub" data-op-warn style="margin:0 0 8px;color:#B5410F">لو الصنف ده متعلّم «بالعبوة المفتوحة» متفتحهوش من هنا — بيتسجل مع كل مريض من «تنفيذ وتسجيل المستلزمات» (قليل / متوسط / كتير) والعبوة بتتفتح لوحدها.</p>');
      return true; }
      : name === 'patient' ? function () { var b = d.querySelector('[data-w-usage-patient]'); if (!b) return false; b.click(); return true; }
      : name === 'waste' ? function () { var b = d.querySelector('[data-writeoff]'); if (!b) return false; b.click(); return true; } : null;
    gotoInventory(map[name], after);
  }
  /* «زراير المريض» phase 4: tells whether this user works in a store (same check as the buttons above) before offering «صرف مستلزمات» */
  function whenReady(cb) { if (!invOk()) { cb(false); return; } ensure(); var n = 0; (function t() { var a = admin(); if (a && store.id === a.id && store.ok !== null && !store.busy) { cb(store.ok === true); return; } if (++n > 40) { cb(false); return; } setTimeout(t, 150); })(); }
  w.SSMPDNursingHome = { html: html, act: act, whenReady: whenReady, _inv: invOk, _store: function () { return store; } };
})(window, document);
