/* «استهلاكي اليوم وأمس» (staff request 86, docs/SWNW-CALM-STYLE.md): what the signed-in nurse recorded today and yesterday, item by item, and her finished
   services that still have no supplies on them. Read only, no price: every figure comes from public.nursing_my_use (20261229840000), which answers with the
   caller's own rows and nobody else's. Opened from «المستلزمات والمخزن» (nursing-day-ops.js), loaded on the first press:
   SSMPDNursingMyUse.mount(el, { back: fn, record: fn }). The rows use assets/css/inventory-nursing-stores.css. */
(function (w, d) {
  'use strict';
  if (w.SSMPDNursingMyUse) return;
  var KIND = { issue: ['', 'صرف'], back: ['', 'رجع'], waste: ['wait', 'هالك'], expired: ['wait', 'هالك'] };
  var ICON = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', re: '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7"/>', bad: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>', box: '<path d="M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8"/>' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { return (Number(v) || 0).toLocaleString('en-US', { maximumFractionDigits: 3 }); }
  function clock(at) { return new Date(at).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }); }
  function date(iso) { var p = String(iso).split('-'); return p[2] + '/' + p[1]; }
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + ICON[k] + '</svg>'; }
  function icon(act, k, label) { return '<button type="button" class="calm-icon-btn" data-mu="' + act + '" aria-label="' + label + '">' + svg(k) + '</button>'; }
  function row(title, amount, line) { return '<div class="ns-r"><h4>' + title + '</h4><span class="q">' + amount + '</span>' + (line ? '<p>' + line + '</p>' : '') + '</div>'; }
  function card(id, title, count, body, side) { return '<section class="calm-card" data-box="' + id + '"><div class="calm-lh"><h3>' + title + ' <span class="calm-u">' + num(count) + '</span></h3>' + (side || '') + '</div>' + body + '</section>'; }

  function mount(el, o) {
    o = o || {};
    var data = null, error = '', on = 0, turn = 0, root = d.createElement('div');
    function load() {
      var t = ++turn, c = w.SSMPDDb && w.SSMPDDb.client; data = null; error = ''; paint();
      return Promise.resolve(c ? c.rpc('nursing_my_use') : { error: { message: '' } }).then(function (r) { if (r.error) throw r.error; return r.data; }).then(function (v) { if (t === turn) data = v; }, function (e) {
        if (t === turn) error = /[\u0600-\u06FF]/.test((e && e.message) || '') ? e.message : 'انقطع الاتصال أو لم يرد السيرفر. لم يتغيّر شيء.';
      }).then(function () { if (t === turn) paint(); });
    }
    function day(x) {
      var n = x.items.length, m = x.missing.length, name = on ? 'أمس' : 'اليوم';
      var out = '<section class="calm-card calm-hero"><small>أصناف سجّلتها ' + name + '</small><b>' + num(n) + '</b><p>' + (m ? '<em>' + num(m) + '</em> من ' + num(x.services) + ' خدمات بدون مستلزمات مسجلة' : x.services ? 'كل خدماتك مسجلة مستلزماتها' : 'لا توجد خدمات مكتملة باسمك') + '</p><div class="calm-steps">' +
        data.days.map(function (z, i) { return '<button type="button" data-mu="day" data-v="' + i + '" aria-pressed="' + (i === on) + '"' + (z.items.length ? '' : ' class="zero"') + '><b>' + num(z.items.length) + '</b>' + (i ? 'أمس' : 'اليوم') + ' ' + date(z.day) + '</button>'; }).join('') + '</div></section>';
      if (m) out += card('missing', 'خدمات بدون مستلزمات مسجلة', m, x.missing.map(function (s) { return row(esc(s.service), clock(s.at), s.file_no ? 'ملف <bdi dir="ltr">' + esc(s.file_no) + '</bdi>' : ''); }).join(''), o.record && !on ? '<button type="button" class="calm-go" data-mu="record">تسجيل المستلزمات</button>' : '');
      if (!n) return out + '<div class="calm-card calm-empty" data-empty><span class="calm-cir">' + svg('box') + '</span><b>لا يوجد استهلاك مسجل باسمك ' + name + '</b>تظهر هنا المستلزمات المسجلة باسمك.</div>';
      return out + card('items', 'الأصناف', n, x.items.map(function (i) { return row(esc(i.item), num(i.used) + ' ' + esc(i.unit), Number(i.wasted) ? '<span class="calm-word wait">هالك ' + num(i.wasted) + '</span>' : ''); }).join('')) +
        card('moves', 'بالوقت', x.moves.length, x.moves.map(function (v) { var k = KIND[v.kind] || ['', '']; return row(esc(v.item) + (v.kind === 'issue' ? '' : ' <span class="calm-word ' + k[0] + '">' + k[1] + '</span>'), num(v.quantity) + ' ' + esc(v.unit), clock(v.at) + ' · ' + esc(v.store)); }).join(''));
    }
    function paint() {
      root.innerHTML = '<header class="calm-top">' + icon('back', 'back', 'رجوع') + '<h2 tabindex="-1">استهلاكي اليوم وأمس</h2>' + icon('load', 're', 'تحديث') + icon('back', 'x', 'إغلاق') + '</header>' +
        (error ? '<section class="calm-note no" role="alert"><span class="calm-cir">' + svg('bad') + '</span><h3>تعذر فتح <em>الاستهلاك</em></h3><p>' + esc(error) + '</p><div class="calm-acts"><button type="button" class="calm-go" data-mu="load">إعادة المحاولة</button></div></section>'
          : !data ? '<div class="calm-card calm-empty" role="status">جاري التحميل…</div>' : day(data.days[on]));
    }
    root.className = 'calm calm-one ns'; root.dir = 'rtl'; root.setAttribute('data-mu-screen', ''); el.innerHTML = ''; el.classList.add('ns-host'); el.appendChild(root);
    root.addEventListener('click', function (e) {
      var b = e.target.closest('[data-mu]'); if (!b) return; var k = b.dataset.mu;
      if (k === 'back') { if (o.back) o.back(); } else if (k === 'load') load(); else if (k === 'day') { on = Number(b.dataset.v); paint(); } else if (k === 'record') o.record();
    });
    return load();
  }
  w.SSMPDNursingMyUse = { mount: mount };
})(window, document);
