/* SSMPD — البحث في كل المخازن (owner 2026-12-20 «وعايز هنا اوبشن البحث في كل المخازن والنتايج توضح في اي مخزن» → «موافق المخزن ب»).
   View-only: the store picker's first option «كل المخازن» opens this panel. One card per item = total + one chip per store with its
   quantity (orange at / below the item's minimum). Tapping a chip switches the screen to that store with the item searched.
   Data = the snapshot already loaded: `balances` (server-filtered by inventory_location_can(location,'view')), `locations` (can_view)
   and `items`. No new RPC, no write; issuing / counts / transfers stay on one chosen store as before.
   Lazy-loaded by inventory-workspace.js (SSMPDLazy). */
(function () {
  'use strict';
  var LIMIT = 60, styled = false;
  var CSS = '.ias-back{position:fixed;inset:0;z-index:1400;background:rgba(22,33,46,.45);display:flex;align-items:flex-start;justify-content:center;padding:24px 12px;overflow:auto}' +
    '.ias-panel{background:var(--c-bg,#F4F6FB);border-radius:18px;width:min(980px,100%);box-shadow:0 18px 50px rgba(16,30,60,.25);overflow:hidden}' +
    '.ias-head{display:flex;align-items:center;justify-content:space-between;gap:10px;background:#fff;padding:14px 16px;border-bottom:1px solid var(--c-border,#E3E8F2);position:sticky;top:0}' +
    '.ias-head h2{margin:0;font-size:17px}.ias-x{width:40px;height:40px;border-radius:50%;border:1px solid var(--c-border,#E3E8F2);background:#fff;font-size:17px;cursor:pointer;flex:none;color:var(--c-dark,#16212E)}' +
    '.ias-body{padding:14px 16px 18px}.ias-hint{font-size:13px;color:var(--c-muted,#6B7688);margin:0 0 10px;line-height:1.7}' +
    '.ias-q{width:100%;box-sizing:border-box;border:1px solid var(--c-border,#E3E8F2);border-radius:14px;padding:12px 14px;font:inherit;font-size:15px;background:#fff}' +
    '.ias-count{font-size:13px;color:var(--c-muted,#6B7688);margin:12px 2px 8px}' +
    '.ias-list{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));gap:10px}' +
    '.ias-card{background:#fff;border:1px solid var(--c-border,#E3E8F2);border-radius:16px;padding:12px 14px}' +
    '.ias-top{display:flex;justify-content:space-between;gap:10px;align-items:flex-start}.ias-nm{font-weight:700;font-size:15px}' +
    '.ias-tot{font-weight:700;white-space:nowrap}.ias-tot small{font-weight:400;color:var(--c-muted,#6B7688)}.ias-sub{font-size:12px;color:var(--c-muted,#6B7688);margin-top:3px}' +
    '.ias-chips{display:flex;flex-wrap:wrap;gap:6px;margin-top:10px}' +
    '.ias-chip{display:inline-flex;align-items:center;gap:6px;border-radius:999px;padding:6px 11px;font:inherit;font-size:13px;font-weight:700;background:#EEF2FB;color:var(--c-primary,#0F369D);border:1px solid #D6DFF5;cursor:pointer;white-space:nowrap;min-height:34px}' +
    '.ias-chip::before{content:"";width:8px;height:8px;border-radius:50%;background:currentColor}.ias-chip b{color:var(--c-dark,#16212E)}' +
    '.ias-chip.low{background:#FFF1EA;color:#B4400F;border-color:#FBD3BF}.ias-none{font-size:12.5px;color:var(--c-muted,#6B7688);margin-top:8px}' +
    '.ias-more{font-size:13px;color:var(--c-muted,#6B7688);margin-top:12px;text-align:center}' +
    '@media (max-width:768px){.ias-back{padding:0}.ias-panel{border-radius:0;min-height:100%}.ias-list{grid-template-columns:1fr}}';

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (ch) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]; }); }
  function num(v) { var x = Number(v); return isFinite(x) ? x : 0; }
  function fmt(v) { return num(v).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  /* Arabic-tolerant match (أ/إ/آ, ة/ه, ى/ي, diacritics, Arabic digits) — same spirit as select-search.js */
  function norm(v) {
    return String(v == null ? '' : v).toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي')
      .replace(/[٠-٩]/g, function (d) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(d); }).replace(/\s+/g, ' ').trim();
  }
  function rows(data) {
    var stores = (data.locations || []).filter(function (l) { return l.can_view !== false; }), byId = {};
    stores.forEach(function (l) { byId[l.id] = l; });
    var per = {};
    (data.balances || []).forEach(function (b) {
      if (!byId[b.location_id] || Math.abs(num(b.quantity)) < 0.0005) return;
      (per[b.item_id] = per[b.item_id] || []).push({ loc: byId[b.location_id], qty: num(b.quantity) });
    });
    return (data.items || []).map(function (i) {
      var at = (per[i.id] || []).sort(function (a, b) { return b.qty - a.qty; });
      return { item: i, at: at, total: at.reduce(function (s, a) { return s + a.qty; }, 0), key: norm((i.name || '') + ' ' + (i.sku || '')) };
    });
  }
  function card(r) {
    var i = r.item, min = num(i.minimum_quantity), unit = esc(i.base_unit || 'وحدة');
    var chips = r.at.map(function (a) {
      var low = min > 0 && a.qty <= min, name = a.loc.name || '—', full = (a.loc.branch_name ? a.loc.branch_name + ' / ' : '') + name;
      return '<button type="button" class="ias-chip' + (low ? ' low' : '') + '" data-ias-go="' + esc(a.loc.id) + '" data-ias-item="' + esc(i.id) + '" title="' + esc('فتح ' + full) + '" aria-label="' + esc(full + ': ' + fmt(a.qty) + ' ' + (i.base_unit || '') + (low ? ' — عند الحد الأدنى أو أقل' : '') + ' — فتح هذا المخزن') + '">' + esc(name) + ' <b>' + fmt(a.qty) + '</b></button>';
    }).join('');
    return '<article class="ias-card" data-ias-card="' + esc(i.id) + '"><div class="ias-top"><div><div class="ias-nm">' + esc(i.name) + '</div><div class="ias-sub">' + esc(i.sku || '—') + ' · ' +
      (r.at.length > 1 ? 'موجود في ' + r.at.length + ' مخازن' : r.at.length === 1 ? 'موجود في مخزن واحد' : 'غير متوفر في أي مخزن') + '</div></div><div class="ias-tot">' + fmt(r.total) + ' <small>' + unit + '</small></div></div>' +
      (chips ? '<div class="ias-chips">' + chips + '</div>' : '<div class="ias-none">لا يوجد رصيد لهذا الصنف في المخازن المتاحة لك.</div>') + '</article>';
  }
  function open(c, hooks) {
    if (!styled) { styled = true; var st = document.createElement('style'); st.setAttribute('data-ias-style', ''); st.textContent = CSS; document.head.appendChild(st); }
    var old = document.querySelector('.ias-back'); if (old) old.remove();
    var data = c.state.data || {}, all = rows(data), stores = (data.locations || []).filter(function (l) { return l.can_view !== false; }).length;
    var back = document.createElement('div'); back.className = 'ias-back'; back.setAttribute('data-ias', '');
    back.innerHTML = '<section class="ias-panel" role="dialog" aria-modal="true" aria-labelledby="ias-title" dir="rtl"><div class="ias-head"><h2 id="ias-title">البحث في كل المخازن</h2>' +
      '<button type="button" class="ias-x" data-ias-close aria-label="إغلاق" title="إغلاق">✕</button></div><div class="ias-body"><p class="ias-hint">يشمل البحث ' + stores + ' مخازن مسموحًا لك بها، وتوضح كل نتيجة كمية الصنف في كل مخزن. اضغط اسم المخزن لفتحه. الصرف والجرد والتحويل تتم من المخزن نفسه.</p>' +
      '<input type="search" class="ias-q" data-ias-q placeholder="اكتب اسم الصنف أو الكود" aria-label="بحث عن صنف في كل المخازن" autocomplete="off"><div class="ias-count" data-ias-count aria-live="polite"></div><div class="ias-list" data-ias-list></div><div class="ias-more" data-ias-more></div></div></section>';
    document.body.appendChild(back);
    var q = back.querySelector('[data-ias-q]'), list = back.querySelector('[data-ias-list]'), count = back.querySelector('[data-ias-count]'), more = back.querySelector('[data-ias-more]');
    function draw() {
      var t = norm(q.value), hit = all.filter(function (r) { return t ? r.key.indexOf(t) >= 0 : r.at.length > 0; });
      if (t) hit.sort(function (a, b) { return (b.at.length > 0) - (a.at.length > 0); });
      count.textContent = hit.length ? (hit.length + (hit.length === 1 ? ' صنف' : ' أصناف') + ' في كل المخازن') : (t ? 'لا توجد أصناف مطابقة' : 'لا توجد أرصدة في المخازن المتاحة لك');
      list.innerHTML = hit.slice(0, LIMIT).map(card).join('');
      more.textContent = hit.length > LIMIT ? 'يظهر أول ' + LIMIT + ' صنفًا — اكتب أكثر لتضييق النتائج' : '';
    }
    function close() { back.remove(); document.removeEventListener('keydown', key); }
    function key(e) { if (e.key === 'Escape') close(); }
    document.addEventListener('keydown', key);
    q.oninput = draw;
    back.addEventListener('click', function (e) {
      if (e.target === back || e.target.closest('[data-ias-close]')) { close(); return; }
      var go = e.target.closest('[data-ias-go]'); if (!go) return;
      var item = (data.items || []).find(function (i) { return i.id === go.getAttribute('data-ias-item'); });
      close(); if (hooks && hooks.select) hooks.select(go.getAttribute('data-ias-go'));
      c.state.page = {}; if (item) { c.state.itemQ = item.name || ''; c.state.itemCat = ''; c.state.itemStock = 'all'; }
      if (c.state.view !== 'items' && c.navigate) { c.state.view = 'items'; } c.refresh();
    });
    draw(); setTimeout(function () { q.focus(); }, 30);
    return back;
  }
  window.SSMPDInventoryAllStores = { open: open, rows: rows, norm: norm };
})();
