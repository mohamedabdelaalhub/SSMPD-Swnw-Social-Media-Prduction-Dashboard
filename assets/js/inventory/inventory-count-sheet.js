/* «ورقة جرد» (request #49, owner 2026-12-26): a paper / Excel sheet to count one store or every store the person may view.
   Read only: it calls the existing inventory_workspace_snapshot once per store (same rights as the screen). No prices or costs.
   The system balance is offered only for stores the person manages (the built-in count session is blind for everyone else). */
(function (w) {
  'use strict';
  var styled = false;
  var CSS = '.ics-back{position:fixed;inset:0;z-index:60;background:rgba(22,33,46,.45);display:flex;align-items:flex-end;justify-content:center}' +
    '.ics-panel{background:#fff;color:#16212E;width:100%;max-width:520px;max-height:92vh;overflow:auto;border-radius:24px 24px 0 0;padding:14px 16px 18px}' +
    '@media(min-width:700px){.ics-back{align-items:center}.ics-panel{border-radius:24px}}' +
    '.ics-head{display:flex;align-items:center;gap:8px}.ics-head h2{flex:1;margin:0;font-size:1.1rem}' +
    '.ics-icon{min-width:44px;min-height:44px;border:0;background:none;font:inherit;font-size:1.25rem;color:#4A5261;cursor:pointer}' +
    '.ics-lb{margin:8px 0;color:#6B7480;font-size:.85rem}.ics-stores{display:flex;flex-direction:column;gap:8px}' +
    '.ics-store{min-height:48px;text-align:start;border:1px solid #E9ECF1;border-radius:12px;background:#fff;padding:10px 14px;font:inherit;color:inherit;cursor:pointer}' +
    '.ics-store[aria-pressed="true"]{border-color:#0F369D;background:#EEF2FB;color:#0F369D;font-weight:700}' +
    '.ics-check{display:flex;gap:10px;align-items:center;min-height:44px;margin-top:8px}.ics-check input{width:22px;height:22px;accent-color:#0F369D}' +
    '.ics-note{margin:8px 0;color:#6B7480;font-size:.85rem}.ics-go{display:block;width:100%;min-height:48px;margin-top:10px;border-radius:12px;font:inherit;font-weight:700;cursor:pointer;border:1px solid #E9ECF1;background:#fff;color:inherit}' +
    '.ics-go.ics-main{background:#0F369D;border-color:#0F369D;color:#fff}.ics-go:disabled{opacity:.5;cursor:default}';

  function num(v) { var x = Number(v); return isFinite(x) ? x : 0; }
  function qty(v) { return num(v).toLocaleString('en-US', { maximumFractionDigits: 3, useGrouping: false }); }
  function expiry(d) { var m = /^(\d{4})-(\d{2})-(\d{2})/.exec(d || ''); return m ? m[3] + '/' + m[2] + '/' + m[1] : '—'; }
  function storeName(l) { return (l.branch_name ? l.branch_name + ' / ' : '') + l.name; }
  function byName(a, b) { return String(a.name).localeCompare(String(b.name), 'ar') || String(a.expiry || '9999').localeCompare(String(b.expiry || '9999')); }

  /* rows of one store: one line per item and expiry date; stock that has no lot gets its own «—» line */
  function storeRows(snap, id) {
    var items = {}; (snap.items || []).forEach(function (i) { items[i.id] = i; });
    var lots = {}; (snap.lots || []).forEach(function (l) {
      if (num(l.remaining) === 0) return;
      var per = lots[l.item_id] || (lots[l.item_id] = {}), k = l.expiry_date || '';
      per[k] = num(per[k]) + num(l.remaining);
    });
    var out = [];
    (snap.balances || []).forEach(function (b) {
      var i = items[b.item_id]; if (b.location_id !== id || !i) return;
      var total = num(b.quantity), per = lots[b.item_id] || {}, inLots = 0;
      var line = function (date, q) { out.push({ name: i.name || '', code: i.sku || '—', unit: i.base_unit || '—', expiry: date, quantity: q }); };
      Object.keys(per).forEach(function (k) { inLots += per[k]; line(k, per[k]); });
      var rest = Math.round((total - inLots) * 1000) / 1000;
      if (rest !== 0) line('', rest);
    });
    return out.sort(byName);
  }
  /* items with no stock in any of the viewable stores */
  function emptyItems(snaps, stores) {
    var seen = {}, has = {}, ids = {};
    stores.forEach(function (s) { ids[s.id] = 1; });
    snaps.forEach(function (snap) {
      (snap.balances || []).forEach(function (b) { if (ids[b.location_id] && num(b.quantity) !== 0) has[b.item_id] = 1; });
      (snap.items || []).forEach(function (i) { if (i.active !== false) seen[i.id] = i; });
    });
    return Object.keys(seen).filter(function (k) { return !has[k]; }).map(function (k) { return { name: seen[k].name || '', code: seen[k].sku || '—', unit: seen[k].base_unit || '—' }; }).sort(byName);
  }

  function head(balance) { return ['م', 'الصنف', 'الكود', 'الوحدة', 'الصلاحية'].concat(balance ? ['رصيد السيستم'] : [], ['العدّ الفعلي', 'الفرق', 'ملاحظات']); }
  function cells(r, n, balance) { return [n + 1, r.name, r.code, r.unit, expiry(r.expiry)].concat(balance ? [qty(r.quantity)] : [], ['', '', '']); }

    var ONLY = 'تشمل المخازن المسموح لك بها فقط';
  function included(sheet) { return 'المخازن في هذه الورقة: ' + sheet.stores.map(function (s) { return s.name; }).join('، ') + (sheet.limited ? ' — ' + ONLY : ''); }
  function emptyTitle(sheet) { return sheet.limited ? 'أصناف ليس لها رصيد في المخازن المذكورة' : 'أصناف ليس لها رصيد في أي مخزن'; }

  /* sheet = {title, limited, stores:[{name,balance,rows}], empty:[]|null} */
  function printHtml(sheet) {
    var P = w.SSMPDPrint, e = P.esc;
    var widths = function (balance) { return (balance ? [5, 22, 11, 9, 13, 11, 10, 7, 12] : [5, 31, 11, 9, 13, 12, 7, 12]).map(function (x) { return '<col style="width:' + x + '%">'; }).join(''); };
    var body = P.title(sheet.title) + P.meta([['تاريخ الطباعة', P.stamp(new Date()), 1]]) + '<p class="note">' + e(included(sheet)) + '</p>' + sheet.stores.map(function (s) {
      var h = head(s.balance);
      return '<table class="t" style="table-layout:fixed;overflow-wrap:anywhere"><colgroup>' + widths(s.balance) + '</colgroup><thead><tr><th colspan="' + h.length + '">' + e(s.name) + '</th></tr><tr>' +
        h.map(function (t) { return '<th>' + e(t) + '</th>'; }).join('') + '</tr></thead><tbody>' +
        (s.rows.length ? s.rows.map(function (r, n) { return '<tr>' + cells(r, n, s.balance).map(function (c, k) { return '<td' + (k === 1 ? ' class="n"' : '') + '>' + (k === 2 || k === 4 ? '<bdi class="ltr">' + e(c) + '</bdi>' : e(c)) + '</td>'; }).join('') + '</tr>'; }).join('')
          : '<tr><td colspan="' + h.length + '">لا توجد أرصدة في هذا المخزن</td></tr>') + '</tbody></table>';
    }).join('') +
      (sheet.empty && sheet.empty.length ? '<h3 class="sec">' + e(emptyTitle(sheet)) + '</h3>' + P.table(['م', 'الصنف', 'الكود', 'الوحدة', 'العدّ الفعلي', 'ملاحظات'],
        sheet.empty.map(function (r, n) { return '<tr><td>' + (n + 1) + '</td><td class="n">' + e(r.name) + '</td><td><bdi class="ltr">' + e(r.code) + '</bdi></td><td>' + e(r.unit) + '</td><td></td><td></td></tr>'; })) : '') +
      P.sig([['اسم القائم بالجرد', ''], ['التاريخ', ''], ['التوقيع', '']]);
    return P.documentHtml(sheet.title, P.flow(body));
  }

  function workbook(XLSX, sheet) {
    var wb = XLSX.utils.book_new(), used = {};
    function add(name, rows) {
      var base = String(name).replace(/[\[\]:*?\/\\]/g, ' ').trim().slice(0, 28) || 'مخزن', n = base, k = 2;
      while (used[n]) n = base + ' ' + k++;
      used[n] = 1;
      var ws = XLSX.utils.aoa_to_sheet(rows); ws['!cols'] = rows[rows.length - 1].map(function (_, i) { return { wch: i === 1 ? 36 : 13 }; });
      XLSX.utils.book_append_sheet(wb, ws, n);
    }
    var stamp = w.SSMPDPrint ? w.SSMPDPrint.stamp(new Date()) : new Date().toLocaleDateString('en-GB');
    sheet.stores.forEach(function (s) {
      add(s.name.split(' / ').pop(), [[sheet.title], [s.name], ['تاريخ التنزيل', stamp]].concat(sheet.limited ? [[ONLY]] : [], [head(s.balance)], s.rows.map(function (r, n) { return cells(r, n, s.balance); })));
    });
    if (sheet.empty && sheet.empty.length) add('بدون رصيد', [[emptyTitle(sheet)], ['م', 'الصنف', 'الكود', 'الوحدة', 'العدّ الفعلي', 'ملاحظات']].concat(sheet.empty.map(function (r, n) { return [n + 1, r.name, r.code, r.unit, '', '']; })));
    wb.Workbook = { Views: [{ RTL: true }] };
    return wb;
  }

  function open(c) {
    if (!styled) { styled = true; var st = document.createElement('style'); st.setAttribute('data-ics-style', ''); st.textContent = CSS; document.head.appendChild(st); }
    var old = document.querySelector('.ics-back'); if (old) old.remove();
    var stores = (c.state.data.locations || []).filter(function (l) { return l.can_view !== false; });
    /* only store managers of the whole branch (can_setup) are sure to get every active store; others get their own stores */
    var limited = !c.state.data.can_setup || stores.length < (c.state.data.locations || []).length;
    var allText = limited ? 'كل المخازن المسموح لك بها' : 'كل المخازن';
    var chosen = '', showBalance = true, snaps = null, failed = '';
    var back = document.createElement('div'); back.className = 'ics-back';
    back.innerHTML = '<section class="ics-panel" role="dialog" aria-modal="true" aria-labelledby="ics-title" dir="rtl"><div class="ics-head">' +
      '<button type="button" class="ics-icon" data-ics-close aria-label="رجوع" title="رجوع">→</button><h2 id="ics-title">ورقة جرد</h2>' +
      '<button type="button" class="ics-icon" data-ics-close aria-label="إغلاق" title="إغلاق">✕</button></div><div data-ics-body></div></section>';
    document.body.appendChild(back);
    var body = back.querySelector('[data-ics-body]');

    function picked() { return stores.filter(function (s) { return !chosen || s.id === chosen; }); }
    function sheet() {
      var list = picked();
      return {
        title: 'ورقة جرد — ' + (chosen ? list[0].name : allText), limited: limited,
        stores: list.map(function (s) { var snap = snaps[s.id]; return { name: storeName(s), balance: showBalance && !!snap.can_manage, rows: storeRows(snap, s.id) }; }),
        empty: chosen ? null : emptyItems(stores.map(function (s) { return snaps[s.id]; }), stores)
      };
    }
    function draw() {
      var option = function (id, text) { return '<button type="button" class="ics-store" data-ics-store="' + c.esc(id) + '" aria-pressed="' + (chosen === id) + '">' + (chosen === id ? '✓ ' : '') + c.esc(text) + '</button>'; };
      var canBalance = !!snaps && picked().some(function (s) { return snaps[s.id].can_manage; });
      var lines = snaps ? sheet().stores.reduce(function (a, s) { return a + s.rows.length; }, 0) : 0, count = picked().length;
      body.innerHTML = '<p class="ics-lb">المخزن</p><div class="ics-stores">' + (stores.length > 1 ? option('', allText) : '') + stores.map(function (s) { return option(s.id, storeName(s)); }).join('') + '</div>' +
        (canBalance ? '<label class="ics-check"><input type="checkbox" data-ics-balance' + (showBalance ? ' checked' : '') + '>إظهار رصيد السيستم في الورقة</label>' : '') +
        '<p class="ics-note" role="status">' + c.esc(failed || (snaps ? (count === 1 ? 'مخزن واحد' : 'عدد المخازن ' + count) + ' · عدد السطور ' + lines + ' · من غير أسعار' + (limited ? ' · ' + ONLY : '') : 'جارٍ تجهيز الأرصدة…')) + '</p>' +
        (failed ? '<button type="button" class="ics-go" data-ics-retry>إعادة المحاولة</button>' : '') +
        '<button type="button" class="ics-go ics-main" data-ics-print' + (snaps ? '' : ' disabled') + '>طباعة / PDF</button>' +
        '<button type="button" class="ics-go" data-ics-excel' + (snaps ? '' : ' disabled') + '>تنزيل Excel</button>';
    }
    function load() {
      failed = ''; snaps = null; draw();
      Promise.all(stores.map(function (s) { return c.rpc('inventory_workspace_snapshot', { p_location: s.id }); })).then(function (all) {
        var map = {}; all.forEach(function (snap, i) { if (!snap) throw Error('empty'); map[stores[i].id] = snap; });
        snaps = map; draw();
      }).catch(function () { failed = 'تعذر تحميل أرصدة المخازن. أعد المحاولة.'; draw(); });
    }
    function close() { back.remove(); document.removeEventListener('keydown', key); }
    function key(e) { if (e.key === 'Escape') close(); }
    function print() {
      try { w.SSMPDPrint.open(printHtml(sheet())); } catch (e) { c.fail(e); }
    }
    function excel() {
      var data = sheet();
      w.SSMPDXlsx.ready().then(function (XLSX) { XLSX.writeFile(workbook(XLSX, data), data.title.replace(/[\/\\:*?"<>|]/g, ' ') + '.xlsx'); }).catch(c.fail);
    }
    document.addEventListener('keydown', key);
    back.addEventListener('click', function (e) {
      if (e.target === back || e.target.closest('[data-ics-close]')) { close(); return; }
      var s = e.target.closest('[data-ics-store]'); if (s) { chosen = s.getAttribute('data-ics-store'); draw(); return; }
      if (e.target.closest('[data-ics-retry]')) { load(); return; }
      if (e.target.closest('[data-ics-print]')) { print(); return; }
      if (e.target.closest('[data-ics-excel]')) excel();
    });
    back.addEventListener('change', function (e) { if (e.target.matches('[data-ics-balance]')) { showBalance = e.target.checked; draw(); } });
    if (stores.length === 1) chosen = stores[0].id;
    load();
    return back;
  }
  w.SSMPDInventoryCountSheet = { open: open, storeRows: storeRows, emptyItems: emptyItems, printHtml: printHtml, workbook: workbook };
})(window);
