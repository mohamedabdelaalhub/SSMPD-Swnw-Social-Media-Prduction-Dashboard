/* «الخروج بدري» — owner 2026-12-04 («موافق على شكل الخروج بدري», mockup docs/ui-references/mockups/hr-early-leave.html).
   Server: public.hr_early_leave(list / ack / mine / settings / settings_set) from 20261205130000; the permission request is the
   existing hr_command('request', kind 'permission'), reviewed by someone else in the HR requests review.
   - Home card (slot [data-early-leave]):
       owner / GM / super admin / HR → «N خرج(وا) بدري النهارده من غير إذن» + «شوف مين» (hidden when nobody);
       the employee → «خرجت بدري N دقيقة يوم … هتتخصم من مرتبك، إلا لو قدّمت طلب إذن واتوافق عليه» + «قدّم طلب إذن».
   - Manager window: last 7 days, search (Arabic letters folded), «اطّلعت» (hides the row for this viewer only, the deduction stays),
     settings (grace) under «خيارات متقدمة» for the owner only.
   - Employee window: own early leaves (31 days) with «قدّم طلب إذن» → reason (required) → «ابعت الطلب».
   Bell notices of type hr_early / hr_early_me open these windows (app.js openHomeTarget). Every window has ✕ and Esc. */
(function () {
  'use strict';
  var X = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><path d="m6 6 12 12M18 6 6 18"/></svg>';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function rpc(name, args) {
    var c = window.SSMPDDb && window.SSMPDDb.client;
    if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return c.rpc(name, args || {}).then(function (r) { if (r.error) throw r.error; return r.data; });
  }
  function el(action, payload) { return rpc('hr_early_leave', { p_action: action, p_payload: payload || {} }); }
  function msg(e) { return (e && (e.message || e.msg)) || String(e || ''); }
  function toast(t) { if (window.SSMPDToast && window.SSMPDToast.show) window.SSMPDToast.show(t); }
  function norm(t) { return String(t || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[ً-ْ]/g, '').replace(/[٠-٩]/g, function (d) { return String('٠١٢٣٤٥٦٧٨٩'.indexOf(d)); }); }
  function today() { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date()); }
  function addDays(d, n) { var t = new Date(d + 'T12:00:00Z'); t.setUTCDate(t.getUTCDate() + n); return t.toISOString().slice(0, 10); }
  function dayWords(d) { if (d === today()) return 'النهارده'; if (d === addDays(today(), -1)) return 'إمبارح'; var t = Date.parse(String(d).slice(0, 10) + 'T12:00:00Z'); return isNaN(t) ? String(d) : new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'UTC', weekday: 'long', day: 'numeric', month: 'numeric' }).format(new Date(t)); }
  function mins(n) { n = Number(n) || 0; return n + ' ' + (n >= 3 && n <= 10 ? 'دقايق' : 'دقيقة'); }

  function dialog(title, cls) {
    var d = document.createElement('dialog');
    d.className = 'el-dialog ' + (cls || ''); d.setAttribute('dir', 'rtl'); d.setAttribute('aria-label', title);
    d.innerHTML = '<header class="el-head"><h2>' + esc(title) + '</h2><button type="button" class="el-x" data-el-close aria-label="إغلاق">' + X + '</button></header><div class="el-body" data-el-body><p class="el-muted">بيحمّل…</p></div>';
    document.body.appendChild(d);
    d.querySelector('[data-el-close]').onclick = function () { d.close(); };
    d.addEventListener('close', function () { d.remove(); if (last.root && last.root.isConnected) mountHome(last.root, last.admin); });
    d.addEventListener('click', function (e) { if (e.target === d) { var r = d.getBoundingClientRect(); if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) d.close(); } });
    if (d.showModal) d.showModal(); else d.setAttribute('open', '');
    return d;
  }

  /* ---------- manager window ---------- */
  function rowHtml(r) {
    var chip = r.permitted ? '<span class="el-chip el-ok">عنده إذن</span>' : '<span class="el-chip el-late">هيتخصم ' + esc(r.deduct_min) + '</span>';
    var ack = r.permitted || r.acked ? (r.acked ? '<span class="el-chip el-grey">اطّلعت</span>' : '') : '<button type="button" class="el-btn el-ghost" data-el-ack="' + esc(r.person_id) + '" data-el-day="' + esc(r.day) + '">اطّلعت</button>';
    return '<div class="el-row" data-el-row data-el-search="' + esc(norm(r.full_name + ' ' + r.code + ' ' + r.department)) + '"><div class="el-who"><b>' + esc(r.full_name) + '</b><small>' +
      esc([r.department, 'ورديته لحد ' + r.exp_end, 'بصم انصراف ' + r.last_out].filter(Boolean).join(' · ')) + '</small></div><span class="el-big">' + esc(mins(r.early_min)) + '</span>' + chip + ack + '</div>';
  }
  function open(day) {
    var d = dialog('خرجوا بدري', 'el-board'), body = d.querySelector('[data-el-body]'), to = today(), from = addDays(to, -6);
    function load() {
      return el('list', { from: from, to: to }).then(function (L) {
        if (!d.isConnected) return;
        var rows = L.rows || [], days = {};
        rows.forEach(function (r) { (days[r.day] = days[r.day] || []).push(r); });
        var keys = Object.keys(days).sort().reverse();
        body.innerHTML = '<p class="el-hint">بيظهر هنا كل حد خرج قبل آخر ورديته بـ ' + esc(L.grace) + ' دقيقة أو أكتر (أقل من كده متسامح فيه). الخصم = الدقايق بعد أول ' + esc(L.grace) + ' دقيقة × سعر دقيقة التأخير، وبيتلغي لو الموظف قدّم «إذن» لليوم ده واتوافق عليه.</p>' +
          '<input type="search" class="el-search" data-el-search-input placeholder="دوّر بالاسم أو الكود" aria-label="دوّر بالاسم أو الكود">' +
          (keys.length ? keys.map(function (k) { return '<section class="el-day" data-el-dayblock="' + esc(k) + '"><h3>' + esc(dayWords(k)) + '</h3>' + days[k].map(rowHtml).join('') + '</section>'; }).join('')
            : '<p class="el-empty">مفيش حد خرج بدري آخر 7 أيام 👍</p>') +
          (L.can_settings ? '<details class="el-adv" data-el-adv><summary>خيارات متقدمة</summary><div data-el-settings><p class="el-muted">بيحمّل…</p></div></details>' : '');
        var q = body.querySelector('[data-el-search-input]');
        q.oninput = function () { var v = norm(q.value.trim()); body.querySelectorAll('[data-el-row]').forEach(function (r) { r.hidden = !!v && r.dataset.elSearch.indexOf(v) < 0; }); };
        body.querySelectorAll('[data-el-ack]').forEach(function (b) {
          b.onclick = function () { b.disabled = true; el('ack', { person_id: b.dataset.elAck, day: b.dataset.elDay }).then(load).catch(function (e) { b.disabled = false; toast(msg(e)); }); };
        });
        if (day && body.querySelector('[data-el-dayblock="' + day + '"]')) body.querySelector('[data-el-dayblock="' + day + '"]').scrollIntoView({ block: 'nearest' });
        var adv = body.querySelector('[data-el-adv]');
        if (adv) adv.addEventListener('toggle', function () { if (adv.open) settings(adv.querySelector('[data-el-settings]')); }, { once: true });
      }).catch(function (e) { if (d.isConnected) body.innerHTML = '<p class="el-error" role="alert">' + esc(msg(e)) + '</p>'; });
    }
    load();
    return d;
  }
  function settings(box) {
    el('settings').then(function (s) {
      box.innerHTML = '<label class="el-lbl">السماح (دقايق) — أقل من كده مش بيتخصم ولا بيطلع تنبيه<input type="number" min="0" max="120" step="1" inputmode="numeric" data-el-grace value="' + esc(s.grace_min) + '"></label>' +
        '<p class="el-muted">سعر الدقيقة = سعر دقيقة التأخير في قاعدة الأجر × ' + esc(Number(s.rate_factor)) + ' · بيبدأ الحساب من ' + esc(s.start_day) + '</p>' +
        '<p class="el-error" data-el-serr hidden></p><button type="button" class="el-btn" data-el-save>احفظ الإعدادات</button>';
      box.querySelector('[data-el-save]').onclick = function () {
        var b = this, err = box.querySelector('[data-el-serr]'); b.disabled = true; err.hidden = true;
        el('settings_set', { grace_min: Number(box.querySelector('[data-el-grace]').value) }).then(function () { b.disabled = false; toast('اتحفظت الإعدادات'); })
          .catch(function (e) { b.disabled = false; err.textContent = msg(e); err.hidden = false; });
      };
    }).catch(function (e) { box.innerHTML = '<p class="el-error">' + esc(msg(e)) + '</p>'; });
  }

  /* ---------- employee window ---------- */
  function openMine(day) {
    var d = dialog('خروجي بدري', 'el-mine'), body = d.querySelector('[data-el-body]');
    function load() {
      return el('mine').then(function (M) {
        if (!d.isConnected) return;
        var rows = M.rows || [];
        body.innerHTML = '<p class="el-hint">لو خرجت قبل آخر ورديتك بـ ' + esc(M.grace) + ' دقيقة أو أكتر، الدقايق اللي بعد أول ' + esc(M.grace) + ' بتتخصم من مرتبك بسعر دقيقة التأخير — إلا لو قدّمت «طلب إذن» لليوم ده واتوافق عليه.</p>' +
          (rows.length ? rows.map(function (r) {
            var state = r.permitted ? '<span class="el-chip el-ok">إذن معتمد — مفيش خصم</span>' : r.pending ? '<span class="el-chip el-grey">طلب الإذن مستني الموافقة</span>' : '<span class="el-chip el-late">هيتخصم ' + esc(mins(r.deduct_min)) + '</span>';
            var act = !r.permitted && !r.pending ? '<button type="button" class="el-btn" data-el-req="' + esc(r.day) + '" data-el-min="' + esc(r.early_min) + '">قدّم طلب إذن</button>' : '';
            return '<div class="el-row" data-el-mine="' + esc(r.day) + '"><div class="el-who"><b>' + esc(dayWords(r.day)) + '</b><small>ورديتك لحد ' + esc(r.exp_end) + ' · بصمت انصراف ' + esc(r.last_out) + '</small></div><span class="el-big">' + esc(mins(r.early_min)) + '</span>' + state + act +
              '<form class="el-form" data-el-form="' + esc(r.day) + '" hidden><label class="el-lbl">سبب الخروج بدري<textarea data-el-note rows="2" required minlength="3" maxlength="300"></textarea></label><p class="el-error" data-el-ferr hidden></p><div class="el-acts"><button type="submit" class="el-btn">ابعت الطلب</button><button type="button" class="el-btn el-ghost" data-el-cancel>إلغاء</button></div></form></div>';
          }).join('') : '<p class="el-empty">مفيش خروج بدري عليك 👍</p>');
        body.querySelectorAll('[data-el-req]').forEach(function (b) {
          var f = body.querySelector('[data-el-form="' + b.dataset.elReq + '"]');
          b.onclick = function () { f.hidden = false; b.hidden = true; f.querySelector('[data-el-note]').focus(); };
          f.querySelector('[data-el-cancel]').onclick = function () { f.hidden = true; b.hidden = false; };
          f.onsubmit = function (e) {
            e.preventDefault();
            var note = f.querySelector('[data-el-note]').value.trim(), err = f.querySelector('[data-el-ferr]'), s = f.querySelector('[type=submit]');
            if (note.length < 3) { err.textContent = 'اكتب السبب (3 حروف على الأقل)'; err.hidden = false; return; }
            s.disabled = true; err.hidden = true;
            rpc('hr_command', { p_action: 'request', p_payload: { person_id: M.person_id, kind: 'permission', from_date: b.dataset.elReq, to_date: b.dataset.elReq,
              units: Math.max(0.01, Math.round(Number(b.dataset.elMin) / 60 * 100) / 100), note: 'إذن خروج بدري: ' + note } })
              .then(function () { toast('اتبعت طلب الإذن — مستني الموافقة'); return load(); })
              .catch(function (e2) { s.disabled = false; err.textContent = msg(e2); err.hidden = false; });
          };
        });
        if (day && body.querySelector('[data-el-mine="' + day + '"]')) body.querySelector('[data-el-mine="' + day + '"]').scrollIntoView({ block: 'nearest' });
      }).catch(function (e) { if (d.isConnected) body.innerHTML = '<p class="el-error" role="alert">' + esc(msg(e)) + '</p>'; });
    }
    load();
    return d;
  }

  /* ---------- home card ---------- */
  var last = {};
  function mountHome(root, admin) {
    last = { root: root, admin: admin };
    var slot = root && root.querySelector('[data-early-leave]');
    if (!slot || !admin) return Promise.resolve();
    slot.hidden = true; slot.innerHTML = '';
    var t = today();
    return Promise.all([el('list', { from: t, to: t }).catch(function () { return null; }), el('mine').catch(function () { return null; })]).then(function (r) {
      if (!slot.isConnected) return;
      var L = r[0], M = r[1], html = '';
      var open1 = L && (L.rows || []).filter(function (x) { return !x.permitted && !x.acked; });
      if (open1 && open1.length) html += '<div class="el-card" data-el-home-mgr><span>🚪 <b>' + open1.length + '</b> ' + (open1.length === 1 ? 'خرج' : 'خرجوا') + ' بدري النهارده من غير إذن</span><button type="button" class="el-btn" data-el-open>شوف مين</button></div>';
      var mine = M && (M.rows || []).filter(function (x) { return !x.permitted && !x.pending; })[0];
      if (mine) html += '<div class="el-card" data-el-home-mine><span>خرجت بدري <b>' + esc(mins(mine.early_min)) + '</b> ' + esc(dayWords(mine.day)) + ' — هتتخصم من مرتبك، إلا لو قدّمت طلب إذن واتوافق عليه.</span><button type="button" class="el-btn" data-el-open-mine>قدّم طلب إذن</button></div>';
      if (!html) return;
      slot.innerHTML = '<section class="ph-card el-home">' + html + '</section>'; slot.hidden = false;
      var a = slot.querySelector('[data-el-open]'), b = slot.querySelector('[data-el-open-mine]');
      if (a) a.onclick = function () { open(t); };
      if (b) b.onclick = function () { openMine(mine.day); };
    });
  }

  window.SSMPDEarlyLeave = { open: open, openMine: openMine, mountHome: mountHome };
})();
