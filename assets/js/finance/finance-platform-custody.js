/* «عهدة المنصات — شروق شلتوت» (owner 2026-12-07 «نفذ كل ده»; mockup docs/ui-references/mockups/platform-custody.html; server
   public.clinic_finance_platform_custody, mig 20261207100000).
   1) SSMPDPlatformShare — on the drawer's end-of-day screen («سلّم آخر الوردية» / «إنهاء الوردية» / «جرد وإغلاق الوردية»): one step
      BEFORE the count: the platform share is shown, «حطّيت الظرف على جنب» takes it out of the drawer (hand), then the count opens without it
      (the server also does it on the end paths, so nothing is ever missed).
   2) Accounting tab 'platform-custody' «عهدة المنصات»: held per platform (received / in transit / paid / excess), «استلمت» on each
      handover in transit (the holder, or the FM / super admin in her place), «ادفع للمنصة» from the custody (كاش لمندوب / تحويل بنكي +
      reference → the existing «طلب سداد», approved by the FM or a super admin, never by her), «رجّع الزيادة للرئيسية», and the setup
      (FM / super admin: register, holder, start day). Every window has ✕ and «رجوع»; the page has the back arrow (calm look, 2026-12-29). */
(function (w, d) {
  'use strict';
  var LABEL = { vezeeta: 'فيزيتا', clinidu: 'كلينيدو', akshef: 'اكشف', kafaret: 'كفارة وسلامتك' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { var n = Number(v); return isFinite(n) ? n : 0; }
  function money(n){return window.SSMPDMoney.format(num(n));}
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }); } catch (e) { return ''; } }
  function today() { return new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }); }
  function uuid() { return (w.crypto && w.crypto.randomUUID) ? w.crypto.randomUUID() : '10000000-1000-4000-8000-100000000000'.replace(/[018]/g, function (c) { return (c ^ Math.random() * 16 >> c / 4).toString(16); }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); else if (k === 'error') w.alert(m); }
  function call(fn, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc(fn, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'تعذر'); return r ? r.data : null; });
  }
  function rpc(a, p, t) { return call('clinic_finance_platform_custody', { p_action: a, p: p || {}, p_token: t || null }); }
  function pname(k) { return LABEL[k] || k; }

  /* ---------------- 1) the envelope, before the drawer's end-of-day count ---------------- */
  var moved = new WeakMap(), asking = null;
  function quiet(e) { if (!(e && e.cancelled)) toast((e && e.message) || 'حصل خطأ', 'error'); }
  /* what «hand» will take: the server's own order and cap (never more than the cash in the drawer) */
  function takes(x) {
    var out = { total: 0, lines: [], holder: x && x.holder }; if (!x || !x.configured || !x.shift_id) return out;
    var left = x.cash == null ? Infinity : num(x.cash);
    (x.lines || []).forEach(function (l) { var t = Math.min(num(l.due), left - out.total); if (t > 0) { out.total = Math.round((out.total + t) * 100) / 100; var k = l.label || pname(l.platform), had = out.lines.filter(function (y) { return y.name === k; })[0]; if (had) had.amount += t; else out.lines.push({ name: k, amount: t }); } });
    return out;
  }
  function ask(shiftId) { return Share.preview(shiftId); }
  /* one window (the calm look): the amount, its platforms, one button. ✕, «رجوع» and Esc leave everything as it was */
  function envelope(shiftId, due) {
    if (asking) return asking;
    asking = new Promise(function (ok, no) {
      var root = d.createElement('div'); root.className = 'calm calm-one pcu-env'; root.setAttribute('dir', 'rtl'); root.setAttribute('data-pcu-env', '');
      root.innerHTML = '<dialog class="calm-dlg" aria-labelledby="pcu-env-t"><div class="calm-dlg-h"><h3 id="pcu-env-t">قبل ما تعدّ الكاش</h3><button type="button" class="calm-icon-btn" data-pcu-env-x aria-label="إغلاق">✕</button></div><div class="calm-dlg-b" data-pcu-env-b></div>' +
        '<div class="calm-dlg-f"><button type="button" class="calm-btn primary" data-pcu-env-ok></button><button type="button" class="calm-btn quiet" data-pcu-env-back>رجوع</button></div></dialog>';
      d.body.appendChild(root);
      var dlg = root.querySelector('dialog'), go = root.querySelector('[data-pcu-env-ok]'), back = root.querySelector('[data-pcu-env-back]'), body = root.querySelector('[data-pcu-env-b]'), before = d.activeElement, busy = false, taken = null;
      function draw(v, text, label) {
        body.innerHTML = '<div class="pcu-env-n"><small>طلّع من الدرج فلوس المنصات</small><b>' + money(v.total) + ' <span class="calm-u">ج.م</span></b></div>' +
          (v.lines.length ? '<div class="pcu-env-l">' + v.lines.map(function (l) { return '<p><span>' + esc(l.name) + '</span><b>' + money(l.amount) + ' <span class="calm-u">ج.م</span></b></p>'; }).join('') + '</div>' : '') +
          '<p>' + esc(text) + '</p><p class="calm-word no" role="alert" data-pcu-env-err hidden></p>';
        go.textContent = label;
      }
      function end(fn, v) { if (dlg.open && dlg.close) dlg.close(); root.remove(); asking = null; if (before && before.isConnected && before.focus) before.focus(); fn(v); }
      function leave() { if (busy) return; if (taken != null) return end(ok, taken); var e = new Error('رجعت من غير ما تطلّع فلوس المنصات'); e.cancelled = true; end(no, e); }
      root.querySelector('[data-pcu-env-x]').onclick = leave; back.onclick = leave;
      dlg.addEventListener('cancel', function (e) { e.preventDefault(); leave(); });
      dlg.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); leave(); } });
      go.onclick = function () {
        if (busy) return; if (taken != null) return end(ok, taken);
        busy = true; go.disabled = true; back.disabled = true;
        Share.hand(shiftId).then(function (x) {
          busy = false; go.disabled = false; back.disabled = false;
          var h = x && x.handover, got = h ? num(h.total) : 0;
          if (Math.abs(got - due.total) < 0.005) { toast('ظرف المنصات اتسجّل: ' + money(got) + ' ج.م'); return end(ok, got); }
          /* the figure moved between showing it and pressing (a visit was finished or corrected): what left the drawer is what the envelope must hold */
          taken = got; back.hidden = true;
          draw({ total: got, lines: h && h.lines ? h.lines.map(function (l) { return { name: pname(l.platform), amount: num(l.amount) }; }) : [] }, got ? 'المبلغ اتغيّر وانت بتطلّعه. خلّي اللي في الظرف ' + money(got) + ' ج.م بالظبط.' : 'مفيش فلوس منصات على الدرج دلوقتي. رجّع اللي طلّعته للدرج.', got ? 'ظبطت الظرف' : 'رجّعتها للدرج');
        }, function (e) { busy = false; go.disabled = false; back.disabled = false; var el = body.querySelector('[data-pcu-env-err]'); el.hidden = false; el.textContent = (e && e.message) || 'ما اتسجّلش. جرّب تاني.'; });
      };
      draw(due, 'حطّها في ظرف لوحدها، واكتب عليه «منصات». بعدها هتعدّ الباقي في الدرج.', 'حطّيت الظرف على جنب');
      if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', ''); go.focus();
    });
    return asking;
  }
  var Share = {
    preview: function (shiftId) { return rpc('preview', shiftId ? { shift_id: shiftId } : {}); },
    hand: function (shiftId) { return rpc('hand', { shift_id: shiftId }); },
    /* «الظرف قبل العدّ» (owner's rule via the main chat, 2026-12-25): the platform share is shown, set aside and taken out of the drawer BEFORE any cash is
       counted. The old text above the count was read after counting, so the envelope was counted with the drawer and came out as a surplus.
       before(shiftId, row) → {total: in the envelope from this shift, handed: taken out just now} · {total: 0} when nothing is due · rejects with
       .cancelled when the person went back. «row» = the shift of the snapshot the count window reads its expected cash from: that figure was
       taken before the share left, so net(row) gives it without the envelope. */
    before: function (shiftId, row) {
      return ask(shiftId).then(function (x) {
        var due = takes(x), sh = x && x.shift_id, aside = ((x && x.mine_today) || []).reduce(function (n, h) { return n + (h.status === 'in_transit' ? num(h.total) : 0); }, 0);
        if (!due.total) return { total: aside, handed: 0 };
        return envelope(sh, due).then(function (got) {
          if (row) moved.set(row, num(moved.get(row)) + got);
          return { total: aside + got, handed: got };
        });
      });
    },
    net: function (row) { return Math.round((num(row && row.expected) - num(row && moved.get(row))) * 100) / 100; },
    line: function (total) { return num(total) > 0 ? '<p class="pcu-aside" data-pcu-aside><span>ظرف المنصات، على جنب. ما تعدّوش مع الدرج</span><b>' + money(total) + ' ج.م</b></p>' : ''; },
    /* the count windows of the accounts (h.modal): the envelope first, then the window, with its line above the count */
    modal: function (shiftId, row, open) {
      return Share.before(shiftId, row).then(function (env) { open(); Share.paint(d.querySelector('.fc-modal'), row, env); }, quiet);
    },
    paint: function (root, row, env) {
      if (!root) return;
      var old = root.querySelector('[data-pcu-aside]'), at = root.querySelector('.fc-counts'), ex = root.querySelector('[data-fc-expect] b'); if (old) old.remove();
      if (at && env && num(env.total) > 0) at.insertAdjacentHTML('beforebegin', Share.line(env.total));
      if (ex && row && num(moved.get(row))) ex.textContent = Share.net(row).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 }) + ' ج.م';
    },
    /* on «سلّم»: a visit finished while the cashier was counting can make a new share due. It is set aside too, and the drawer is counted again without it */
    again: function (shiftId, row, root) {
      return Share.before(shiftId, row).then(function (env) {
        if (!env.handed) return env;
        Share.paint(root, row, env); var e = new Error('طلعت فلوس منصات جديدة من الدرج. عدّ الدرج تاني من غير الظرف.'); e.env = env; throw e;
      }, function (e) { if (e && e.cancelled) e.message = 'طلّع فلوس المنصات في ظرف الأول، وبعدها كمّل.'; throw e; });
    }
  };
  w.SSMPDPlatformShare = Share;

  /* ---------------- 2) the custody screen ---------------- */
  var prior = w.SSMPDFinanceControls; if (!prior) return;
  function win(title) {
    var old = d.querySelector('[data-pcu-win]'); if (old) old.remove();
    var m = d.createElement('div'); m.className = 'pcu-modal'; m.setAttribute('data-pcu-win', ''); m.setAttribute('role', 'dialog'); m.setAttribute('aria-modal', 'true'); m.setAttribute('aria-label', title);
    m.innerHTML = '<div class="pcu-box"><div class="pcu-mh"><b>' + esc(title) + '</b><button type="button" class="pcu-x" data-pcu-x aria-label="قفل">✕</button></div><div data-pcu-body></div></div>';
    d.body.appendChild(m);
    function close() { m.remove(); d.removeEventListener('keydown', key); } function key(e) { if (e.key === 'Escape') close(); }
    m.querySelector('[data-pcu-x]').onclick = close; m.addEventListener('click', function (e) { if (e.target === m) close(); }); d.addEventListener('keydown', key);
    return { el: m, body: m.querySelector('[data-pcu-body]'), close: close };
  }
  function foot(btn) { return '<p class="pcu-err" data-pcu-err hidden></p><div class="pcu-foot">' + btn + '<button type="button" class="btn ghost" data-pcu-cancel>رجوع</button></div>'; }
  function fail(W, e) { var el = W.body.querySelector('[data-pcu-err]'); el.hidden = false; el.textContent = (e && e.message) || 'حدث خطأ'; }

  var IC = { back: '<path d="M5 12h14M13 6l6 6-6 6"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', re: '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7"/>', more: '<path d="M5 12h.01M12 12h.01M19 12h.01" stroke-width="2.6"/>',
    warn: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/>', box: '<path d="M4 8l8-4 8 4v8l-8 4-8-4zM4 8l8 4 8-4M12 12v8"/>', clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>' };
  function svg(k) { return '<svg viewBox="0 0 24 24" aria-hidden="true">' + IC[k] + '</svg>'; }
  function ib(k, label, attr) { return '<button type="button" class="calm-icon-btn" aria-label="' + label + '" ' + attr + '>' + svg(k) + '</button>'; }
  var U = '<span class="calm-u">ج.م</span>';
  function amt(v) { return '<span class="n">' + money(v) + '</span> ' + U; }
  function word(t, c) { return '<span class="calm-word' + (c ? ' ' + c : '') + '">' + t + '</span>'; }
  function day(v) { return String(v || '').split('-').reverse().join('/'); }
  function card(title, count, inner) { return '<section class="calm-card"><div class="calm-lh"><h3>' + title + (count != null ? ' <span class="calm-u">' + count + '</span>' : '') + '</h3></div>' + inner + '</section>'; }
  function dlg(name, title, inner) { return '<dialog class="calm-dlg" data-pcu-dlg="' + name + '" aria-label="' + title + '"><div class="calm-dlg-h">' + ib('back', 'رجوع', 'data-pcu-close') + '<h3>' + title + '</h3>' + ib('x', 'إغلاق', 'data-pcu-close') + '</div>' + inner + '</dialog>'; }
  function head(sub, tools) {
    return '<header class="calm-top">' + ib('back', 'رجوع', 'data-pcu-back') + '<div class="fcl-tt"><h2 tabindex="-1">عهدة المنصات</h2><small>الحسابات › المراجعة والتسويات' + (sub ? ' · ' + sub : '') + '</small></div>' + tools + '</header>';
  }
  var ROOT = '<div class="calm calm-one fcl pcu" dir="rtl" data-fcl';
  var COLS = [['الرصيد الحالي', 'held'], ['المستلم', 'received'], ['قيد التحويل', 'in_transit'], ['المسدد للمنصة', 'paid'], ['المستحق بعد «مراجعة الفترة»', 'due_after_audit']];

  function html(s) {
    var me = s.me || {}, held = s.held || [], tot = held.reduce(function (n, h) { return n + num(h.held); }, 0), c = s.custody || {};
    var sub = s.configured ? (c.register && c.register !== 'عهدة المنصات' ? esc(c.register) + ' · ' : '') + 'صاحب العهدة: ' + esc(c.holder) + ' · من ' + esc(day(c.start_date)) : 'لم تُحدد بعد';
    var settingsBtn = s.can_settings ? '<button type="button" data-pcu-settings>' + svg('box') + 'الإعداد: صاحب العهدة وتاريخ البداية</button>' : '';
    var h = ROOT + ' data-pcu-ready>' + head(sub, '<div class="fcl-hx">' + ib('re', 'تحديث', 'data-pcu-reload') + '<button type="button" class="calm-btn quiet" data-pcu-open="how">شرح</button></div>' + ib('more', 'المزيد', 'data-pcu-open="more"'));
    var dialogs = dlg('more', 'المزيد', '<div class="fcl-mn">' + (s.configured ? settingsBtn : '') + '<button type="button" data-pcu-period>' + svg('clock') + 'الفترة وآخر إقفال</button></div>') +
      dlg('how', 'شرح', '<div class="calm-dlg-b"><p>تُحوَّل نسبة المنصات من النقد في كل درج إلى العهدة في نهاية يوم الدرج.</p><p>«قيد التحويل»: مبالغ خرجت من الدرج ولم يتم استلامها بعد. ويلزم وجود وردية مفتوحة على العهدة للاستلام والسداد.</p><p>السداد للمنصة يعتمده المدير المالي أو المالك.</p></div>');
    if (!s.configured) return h + '<section class="calm-card"><div class="calm-empty"><b>العهدة لم تُحدد بعد</b>يحددها المدير المالي من «الإعداد».' + (s.can_settings ? '<div><button type="button" class="calm-go" data-pcu-settings>الإعداد</button></div>' : '') + '</div></section>' + dialogs + '</div>';
    if (!s.shift) h += '<section class="calm-note wait" data-pcu-noshift><span class="calm-cir">' + svg('warn') + '</span><h3>لا توجد وردية <em>مفتوحة على العهدة</em></h3><p>يلزم أن يفتح صاحب العهدة وردية من «الخزائن والورديات» للاستلام والسداد.</p><div class="calm-acts"><button type="button" class="calm-go" data-pcu-shifts hidden>الخزائن والورديات</button></div></section>';
    var tr = s.in_transit || [], road = tr.reduce(function (n, t) { return n + num(t.total); }, 0);
    h += '<section class="calm-card calm-hero pcu-total"><small>الرصيد الحالي</small><b>' + amt(tot) + '</b><p>قيد التحويل إلى العهدة <b><span class="n">' + money(road) + '</span> ج.م</b></p></section>';
    h += card('المنصات', null, '<div class="tb pl hd"><span>المنصة</span>' + COLS.map(function (x) { return '<span>' + x[0] + '</span>'; }).join('') + '<span></span></div>' + held.map(function (p) {
      var canPay = me.holder && s.shift && s.shift.mine && num(p.free) > 0;
      return '<div class="tb pl" data-pcu-plat="' + esc(p.platform) + '"><div class="fcl-nm">' + esc(p.label || pname(p.platform)) +
        (num(p.excess) > 0 ? ' ' + word('زيادة ' + money(p.excess) + ' عن المحسوب', 'wait') + '<small>ناتجة عن تصحيح المصدر، وتُرد إلى الخزينة الرئيسية آخر الشهر</small>' : '') +
        (num(p.pending_pay) > 0 ? '<small>سداد بانتظار الاعتماد: ' + money(p.pending_pay) + ' ج.م</small>' : '') + '</div>' +
        COLS.map(function (x, i) { return i ? '<div class="c" data-l="' + x[0] + '"><b>' + amt(p[x[1]]) + '</b></div>' : '<div class="c pr">' + amt(p[x[1]]) + '<small>' + x[0] + '</small></div>'; }).join('') +
        '<div class="ac">' + (canPay ? '<button type="button" class="calm-go" data-pcu-pay="' + esc(p.platform) + '">سداد للمنصة</button>' : '') +
        (s.can_return && num(p.free) > 0 ? '<button type="button" class="calm-btn quiet" data-pcu-return="' + esc(p.platform) + '">رد الزيادة للرئيسية</button>' : '') + '</div></div>';
    }).join(''));
    h += card('تحويلات قيد الاستلام', tr.length, tr.length ? tr.map(function (t) {
      return '<div class="calm-row" data-pcu-row="' + esc(t.id) + '"><h4>' + esc(t.from || '') + '</h4><div class="calm-amt">' + amt(t.total) + '</div><p>من ' + esc(t.register || '') + ' · ' + esc(when(t.at)) + '<br>' +
        (t.lines || []).map(function (l) { return esc(pname(l.platform)) + ': ' + money(l.amount) + ' ج.م'; }).join(' · ') + '</p>' +
        (s.can_receive ? '<div class="calm-acts"><button type="button" class="calm-go" data-pcu-receive="' + esc(t.id) + '">تأكيد الاستلام</button></div>' : '') + '</div>';
    }).join('') : '<div class="calm-empty">لا توجد تحويلات قيد الاستلام.</div>');
    var rc = (s.recent || []).slice(0, 30);
    if (rc.length) h += card('آخر الحركات', rc.length, rc.map(function (r) {
      var title, st = '', ref = '';
      if (r.kind === 'in') title = 'استلام من ' + esc(r.from || '');
      else if (r.kind === 'pay') { title = 'سداد ' + esc(pname(r.platform)); ref = r.reference ? ' · ' + esc(r.reference) : ''; st = word(esc({ pending: 'بانتظار الاعتماد', approved: 'معتمد', rejected: 'مرفوض' }[r.status] || r.status), { pending: 'wait', approved: 'ok', rejected: 'no' }[r.status]); }
      else { title = 'رد إلى الرئيسية: ' + esc(pname(r.platform)); st = word(esc({ pending: 'بانتظار الاستلام', approved: 'تم الاستلام' }[r.status] || r.status), { pending: 'wait', approved: 'ok' }[r.status]); }
      return '<div class="calm-row"><h4>' + title + ' ' + st + '</h4><div class="calm-amt">' + amt(r.amount) + '</div><p>' + esc(when(r.at)) + ref + '</p></div>';
    }).join(''));
    return h + dialogs + '</div>';
  }
  function looks() { return w.SSMPDLazy ? w.SSMPDLazy.css('assets/css/finance-calm-screens.css?v=h-ce5ff3198f64').catch(function () {}) : Promise.resolve(); }
  /* the head's own buttons: back, refresh, «إزاي؟», «⋯» */
  function frame(box) {
    box.querySelectorAll('[data-pcu-back]').forEach(function (b) { b.onclick = function () { w.history.back(); }; });
    function shut(x) { if (x.open && x.close) x.close(); else x.removeAttribute('open'); }
    box.querySelectorAll('[data-pcu-open]').forEach(function (b) { b.onclick = function () { var x = box.querySelector('[data-pcu-dlg="' + b.getAttribute('data-pcu-open') + '"]'); if (x.showModal) x.showModal(); else x.setAttribute('open', ''); }; });
    box.querySelectorAll('[data-pcu-close]').forEach(function (b) { b.onclick = function () { shut(b.closest('dialog')); }; });
    var again = box.querySelector('[data-pcu-reload]'); if (again) again.onclick = function () { var r = d.querySelector('[data-fc-reload]'); if (r) r.click(); else load(box); };
    var per = box.querySelector('[data-pcu-period]'), form = d.querySelector('.fc-filters');
    if (per) {
      if (w.SSMPDPeriodSheet && form) per.onclick = function () { shut(per.closest('dialog')); w.SSMPDPeriodSheet(); };
      else { per.remove(); if (!box.querySelector('.fcl-mn button')) box.querySelector('[data-pcu-open="more"]').remove(); }
    }
    /* «الخزائن والورديات» is the rail's own item: the link shows only to who has it */
    var go = box.querySelector('[data-pcu-shifts]'), item = d.querySelector('[data-acs-go="shifts"]');
    if (go && item) { go.hidden = false; go.onclick = function () { item.click(); }; }
  }
  function load(box) {
    var css = looks();
    return rpc('status', {}).then(function (s) { return css.then(function () { box.innerHTML = html(s || {}); wire(box, s || {}); return s; }); },
      function (e) { return css.then(function () { box.innerHTML = ROOT + '>' + head('', '') + '<section class="calm-card"><div class="calm-empty" role="alert">' + esc(e.message || 'تعذر التحميل') + '</div></section></div>'; frame(box); }); });
  }
  function wire(box, s) {
    frame(box);
    box.querySelectorAll('[data-pcu-receive]').forEach(function (b) { b.onclick = function () { b.disabled = true;
      rpc('receive', { id: b.getAttribute('data-pcu-receive') }).then(function () { toast('تم تسجيل الاستلام ✓'); load(box); }, function (e) { b.disabled = false; toast(e.message, 'error'); }); }; });
    box.querySelectorAll('[data-pcu-pay]').forEach(function (b) { b.onclick = function () { pay(box, s, b.getAttribute('data-pcu-pay')); }; });
    box.querySelectorAll('[data-pcu-return]').forEach(function (b) { b.onclick = function () { ret(box, s, b.getAttribute('data-pcu-return')); }; });
    box.querySelectorAll('[data-pcu-settings]').forEach(function (b) { b.onclick = function () { var x = b.closest('dialog'); if (x && x.open && x.close) x.close(); settings(box, s); }; });
  }
  function row(s, k) { return (s.held || []).filter(function (h) { return h.platform === k; })[0] || {}; }
  /* «ادفع للمنصة»: the existing month-end request, from the custody shift */
  function pay(box, s, k) {
    var p = row(s, k), max = Math.min(num(p.free), num(p.due_after_audit)), W = win('سداد ' + pname(k) + ' من العهدة');
    W.body.innerHTML = '<p class="pcu-note">رصيد العهدة لـ' + esc(pname(k)) + ' <b dir="ltr">' + money(p.free) + '</b> · المستحق بعد «مراجعة الفترة» <b dir="ltr">' + money(p.due_after_audit) + '</b></p>' +
      (max <= 0 ? '<p class="pcu-warn">لا يوجد مستحق معتمد لهذه المنصة بعد. يلزم اعتماد «مراجعة الفترة» أولًا من «حسابات آخر الشهر».</p>' : '') +
      '<fieldset class="pcu-way"><legend>طريقة السداد</legend><label><input type="radio" name="way" value="rep" checked> نقدًا لمندوب المنصة</label><label><input type="radio" name="way" value="bank"> تحويل بنكي لحساب المنصة</label></fieldset>' +
      '<label class="pcu-l">المبلغ (ج)<input class="pcu-in" type="number" data-pcu-amt min="0.01" step="0.01" inputmode="decimal" value="' + (max > 0 ? esc(max) : '') + '"></label>' +
      '<label class="pcu-l"><span data-pcu-ref-l>اسم المندوب ورقم إيصاله</span> <em>(مطلوب)</em><input class="pcu-in" type="text" data-pcu-ref maxlength="100" placeholder="مثال: أحمد — إيصال 7781"></label>' +
      '<p class="pcu-note">يعتمد الطلب المدير المالي أو المالك، ولا يعتمد صاحب الطلب طلبه. ما يزيد من المستحق على رصيد العهدة يُسدد من الخزينة الرئيسية أو البنك.</p>' +
      foot('<button type="button" class="btn" data-pcu-send>إرسال للاعتماد</button>');
    W.body.querySelector('[data-pcu-cancel]').onclick = W.close;
    W.body.querySelectorAll('[name=way]').forEach(function (r) { r.onchange = function () { W.body.querySelector('[data-pcu-ref-l]').textContent = r.value === 'bank' && r.checked ? 'رقم التحويل البنكي' : 'اسم المندوب ورقم إيصاله'; }; });
    var send = W.body.querySelector('[data-pcu-send]'), tok = uuid();
    send.onclick = function () {
      var amt = num(W.body.querySelector('[data-pcu-amt]').value), ref = String(W.body.querySelector('[data-pcu-ref]').value || '').trim(), way = (W.body.querySelector('[name=way]:checked') || {}).value;
      if (!(amt > 0)) return fail(W, { message: 'أدخل المبلغ' }); if (amt > max) return fail(W, { message: 'المبلغ أكبر من ' + money(max) });
      if (ref.length < 2) return fail(W, { message: way === 'bank' ? 'أدخل رقم التحويل' : 'أدخل اسم المندوب ورقم إيصاله' });
      send.disabled = true;
      call('clinic_finance_month_end', { p_action: 'settle_request', p: { party: k, month: today(), amount: amt, method: 'cash', shift_id: s.shift.id,
        reference: (way === 'bank' ? 'تحويل بنكي من العهدة — ' : 'كاش لمندوب — ') + ref, note: 'من عهدة المنصات', token: tok } })
        .then(function () { toast('تم الإرسال للاعتماد ✓'); W.close(); load(box); }, function (e) { send.disabled = false; fail(W, e); });
    };
  }
  /* «رجّع الزيادة للرئيسية» */
  function ret(box, s, k) {
    var p = row(s, k), W = win('رد زيادة ' + pname(k) + ' إلى الخزينة الرئيسية');
    W.body.innerHTML = '<p class="pcu-note">رصيد العهدة لـ' + esc(pname(k)) + ' <b dir="ltr">' + money(p.free) + '</b>' + (num(p.excess) > 0 ? ' — منها زيادة ' + money(p.excess) + ' عن المحسوب' : '') + '</p>' +
      '<label class="pcu-l">المبلغ (ج)<input class="pcu-in" type="number" data-pcu-amt min="0.01" step="0.01" inputmode="decimal" value="' + esc(num(p.excess) > 0 ? Math.min(num(p.excess), num(p.free)) : '') + '"></label>' +
      '<label class="pcu-l">السبب <em>(مطلوب)</em><input class="pcu-in" type="text" data-pcu-why maxlength="200" placeholder="مثال: خصم مراجعة الفترة / تصحيح مصدر"></label>' +
      '<p class="pcu-note">يُحوَّل المبلغ إلى الخزينة الرئيسية، ويؤكد المسؤول عنها استلامه.</p>' + foot('<button type="button" class="btn" data-pcu-send>رد للرئيسية</button>');
    W.body.querySelector('[data-pcu-cancel]').onclick = W.close;
    var send = W.body.querySelector('[data-pcu-send]'), tok = uuid();
    send.onclick = function () {
      var amt = num(W.body.querySelector('[data-pcu-amt]').value), why = String(W.body.querySelector('[data-pcu-why]').value || '').trim();
      if (!(amt > 0) || amt > num(p.free)) return fail(W, { message: 'يجب أن يكون المبلغ أكبر من صفر ولا يزيد على ' + money(p.free) });
      if (why.length < 3) return fail(W, { message: 'أدخل السبب' });
      send.disabled = true;
      rpc('return', { platform: k, amount: amt, note: why }, tok).then(function () { toast('تم الإرسال للخزينة الرئيسية ✓'); W.close(); load(box); }, function (e) { send.disabled = false; fail(W, e); });
    };
  }
  /* «الإعداد» (FM / super admin) */
  function settings(box, s) {
    var c = s.custody || {}, W = win('إعداد عهدة المنصات');
    /* owner 2026-12-07: no register picker — ONE separate register «عهدة المنصات»; the setup only changes who is in charge of it */
    W.body.innerHTML = '<div class="pcu-l">خزنة العهدة<p class="pcu-note" data-pcu-reg-auto>' +
        'خزنة واحدة منفصلة اسمها «عهدة المنصات»، ينشئها النظام أول مرة ولا تُربط بخزنة أي موظف. تغيير المسؤول يتم على الخزنة نفسها بعد إغلاق ورديته عليها.</p></div>' +
      '<label class="pcu-l">صاحب العهدة<select class="pcu-in" data-pcu-holder><option value="">— اختار الموظف —</option>' + (s.people || []).map(function (a) { return '<option value="' + esc(a.id) + '"' + (a.id === c.holder_id ? ' selected' : '') + '>' + esc(a.name) + '</option>'; }).join('') + '</select></label>' +
      '<label class="pcu-l">تاريخ البداية<input class="pcu-in" type="date" data-pcu-start value="' + esc(c.start_date || today()) + '"></label>' +
      '<p class="pcu-note">اعتبارًا من هذا التاريخ تُحوَّل نسبة المنصات من النقد في كل درج إلى العهدة في نهاية يوم الدرج.</p>' + foot('<button type="button" class="btn" data-pcu-send>حفظ</button>');
    W.body.querySelector('[data-pcu-cancel]').onclick = W.close;
    var send = W.body.querySelector('[data-pcu-send]');
    send.onclick = function () { if (!W.body.querySelector('[data-pcu-holder]').value) return fail(W, Error('اختار صاحب العهدة')); send.disabled = true;
      rpc('settings', { holder_id: W.body.querySelector('[data-pcu-holder]').value, start_date: W.body.querySelector('[data-pcu-start]').value })
        .then(function () { toast('تم الحفظ ✓'); W.close(); load(box); }, function (e) { send.disabled = false; fail(W, e); }); };
  }
  function fill() { d.querySelectorAll('[data-platform-custody]:not([data-ready])').forEach(function (b) { b.setAttribute('data-ready', ''); load(b); }); }
  function panel(tab, dd, h) { if (tab !== 'platform-custody') return prior.panel(tab, dd, h); setTimeout(fill, 0); return '<div data-platform-custody><p class="fc-empty">جاري التحميل…</p></div>'; }
  w.SSMPDFinanceControls = Object.assign({}, prior, { panel: panel });
  w.SSMPDPlatformCustody = { load: load, html: html };
})(window, document);
