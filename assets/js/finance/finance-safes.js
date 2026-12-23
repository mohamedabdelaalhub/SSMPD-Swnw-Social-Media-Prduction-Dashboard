/* «الخزن»: the main and branch safes, counted once a week (owner 2026-12-23; the branch safe card of mockup 2026-12-23-simple-shifts/).
   Server: public.clinic_finance_safes(list | count | decide | book) — 20261223190000. Lazy: loaded with finance-money-holders.js, which shows the
   card; the 🔔 lines money_count / money_diff open one safe directly. Whoever counts sees the book balance first, with the live difference
   (owner 2026-12-23, 20261224000000); an older server sends no «expected», and then the count asks once more as before. */
(function (w, d) {
  'use strict';
  if (w.SSMPDSafes) return;
  var U = w.SSMPDSimpleShifts.ui, esc = U.esc;
  function call(action, p, token) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc('clinic_finance_safes', { p_action: action, p: p || {}, p_token: token || null })).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصلت مشكلة، جرّب تاني'); return r ? r.data : null; });
  }
  var ST = { matched: ['مطابق', 'g'], waiting: ['فرق مستني قرار', 'o'], main_waiting: ['مستني مراجعة', 'o'], booked: ['فرق اتسجّل', 'b'], again: ['مطلوب عدّ تاني', 'o'], replaced: ['اتعدّت بعده', 'b'], first: ['أول عدّة', 'b'], main: ['اتعدّت', 'b'] };
  function tag(k) { var t = ST[k]; return t ? '<span class="ss-tag ' + t[1] + '">' + t[0] + '</span>' : ''; }
  function tags(s) { return '<div class="ss-tags">' + (s.due ? '<span class="ss-tag o" data-sf-due>ميعاد العدّ</span>' : '') + (s.last_at && !(s.due && s.last_status === 'matched') ? tag(s.last_status) : '') + '</div>'; }
  function last(s) { return s.last_at ? 'آخر عدّ: ' + esc(U.when(s.last_at)) + (s.last_by ? '، ' + esc(s.last_by) : '') : 'لسه ما اتعدّتش'; }
  function signed(v) { return Number(v) < 0 ? 'ناقص ' + U.money(-v) : 'زيادة ' + U.money(v); }

  /* the card inside «مين لسه عنده فلوس». An older server has no such function: then no card */
  function card(host, onDone) {
    return call('list').then(function (v) {
      if (!host.isConnected || !v || !v.enabled || !v.safes.length) return;
      host.innerHTML = '<div class="ss-card" data-sf-card><h3>الخزن</h3>' + v.safes.map(function (s) {
        return '<div class="ss-hold" data-sf-safe="' + esc(s.id) + '"><div class="ss-row"><b>' + esc(s.name) + '</b><button type="button" class="ss-link" data-sf-open="' + esc(s.id) + '">' + (s.can_count ? 'عدّ الخزنة' : 'افتح') + '</button></div><p class="ss-mut">' + last(s) + '</p>' + tags(s) + '</div>';
      }).join('') + '</div>';
      host.querySelectorAll('[data-sf-open]').forEach(function (b) { b.onclick = function () { open(b.getAttribute('data-sf-open'), onDone); }; });
    }, function () {});
  }

  function open(id, onDone) {
    if (d.querySelector('[data-sf]')) return;
    var s = U.sheet('الخزنة', 'data-sf'), changed = false; s.onclose = function () { if (changed && onDone) onDone(); };
    function load() {
      s.body.innerHTML = '<p class="ss-mut">جاري التحميل…</p>';
      return call('list').then(function (v) {
        if (!s.root.isConnected) return; var z = v.safes.filter(function (x) { return x.id === id; })[0];
        if (!z) { s.body.innerHTML = '<p class="ss-mut" data-sf-none>الخزنة دي مش متاحة ليك.</p>'; return; }
        paint(z);
      }).catch(function (x) { if (!s.root.isConnected) return; s.body.innerHTML = '<p class="ss-err" role="alert">' + esc(x.message) + '</p><button type="button" class="ss-btn lt" data-sf-again>جرّب تاني</button>'; s.body.querySelector('[data-sf-again]').onclick = load; });
    }
    function paint(z) {
      var W = z.waiting; s.title(z.name);
      s.body.innerHTML = '<div class="ss-card">' + (z.balance == null || z.can_count && Number(z.expected) === Number(z.balance) ? '' : '<span class="ss-mut">الرصيد حسب الدفاتر</span><b class="ss-big" data-sf-balance>' + U.money(z.balance) + '</b>') +
          '<p class="ss-mut">' + last(z) + (z.holder ? '<br>ماسكها: ' + esc(z.holder) : '') + '</p>' + tags(z) + '</div>' +
        (z.last_status === 'main_waiting' ? '<p class="ss-mut" data-sf-main>آخر عدّ فيه فرق أو لسه ما اتراجعش. المراجعة من «الخزائن والورديات».</p>' : '') +
        (W ? '<form class="ss-card" data-sf-diff><h3>' + signed(W.difference) + '</h3><div class="ss-row"><span class="ss-mut">اتعدّ</span><b class="ss-nw">' + U.money(W.counted) + '</b></div><div class="ss-row"><span class="ss-mut">المفروض وقت العدّ</span><b class="ss-nw">' + U.money(W.expected) + '</b></div>' +
          (W.can_decide ? '<label class="ss-s">سبب القرار في العدّ<input type="text" data-sf-note maxlength="500" autocomplete="off"></label><p class="ss-err" data-ss-err role="alert" hidden></p><button type="submit" class="ss-btn">سجّل الفرق</button><button type="button" class="ss-btn lt" data-sf-recount>يتعدّ تاني</button>' : '<p class="ss-mut">القرار لشخص تاني من الإدارة.</p>') + '</form>' : '') +
        (z.can_count ? '<form class="ss-card" data-sf-count><div data-ss-counter></div><p class="ss-err" data-ss-err role="alert" hidden></p><div class="ss-sure" data-sf-sure hidden><p data-sf-sure-text></p><button type="button" class="ss-btn" data-sf-sure-go>أيوه، ده اللي في الخزنة</button><button type="button" class="ss-link" data-sf-sure-no>أعدّ تاني</button></div><button type="submit" class="ss-btn" data-sf-save>احفظ العدّ</button></form>' : '') +
        '<div data-sf-days></div><div class="ss-row"><button type="button" class="ss-link" data-sf-how>إزاي؟</button>' + (z.can_book ? '<button type="button" class="ss-link" data-sf-book>دفتر الأيام</button>' : '') + '</div>';
      s.body.querySelector('[data-sf-how]').onclick = function () { U.how('عدّ الخزنة كل أسبوع', ['الخزنة بتتعدّ مرة في الأسبوع، ومش محتاجة وردية تتقفل كل يوم.', 'فوق العدّ مكتوب «المفروض في الخزنة». اكتب اللي عدّيته إنت، والفرق بيظهر تحته. لو العدّ مختلف بيتسأل مرة واحدة.', z.main ? 'شخص تاني لازم يراجع كل عدّ للخزينة الرئيسية، حتى لو مطابق. المراجعة من «الخزائن والورديات».' : 'لو طلع مطابق خلاص، مش محتاج مراجعة. لو فيه فرق، شخص تاني بيقرر.', '«سجّل الفرق» بيخلي رصيد الدفاتر زي اللي اتعدّ، ومش بيخصم من حد. «يتعدّ تاني» مش بيغيّر أي رقم.', 'طلبات الصرف المستنية على الخزنة مش بتتأثر بالعدّ.']); };
      if (W && W.can_decide) decide(z, W); if (z.can_count) count(z);
      var b = s.body.querySelector('[data-sf-book]'); if (b) b.onclick = function () { days(z, b); };
    }
    function busy(f, on) { f.querySelectorAll('.ss-btn').forEach(function (b) { b.disabled = on; }); }
    function decide(z, W) {
      var f = s.body.querySelector('[data-sf-diff]'), note = f.querySelector('[data-sf-note]');
      function go(book) {
        if (note.value.trim().length < 3) { U.err(f, 'اكتب السبب'); note.focus(); return; }
        busy(f, true); U.err(f, '');
        call('decide', { id: W.id, book: book, note: note.value.trim() }).then(function () { changed = true; U.toast(book ? 'الفرق اتسجّل' : 'اتطلب عدّ تاني'); return load(); }, function (x) { busy(f, false); U.err(f, x.message); });
      }
      f.onsubmit = function (e) { e.preventDefault(); go(true); }; f.querySelector('[data-sf-recount]').onclick = function () { go(false); };
    }
    function count(z) {
      var f = s.body.querySelector('[data-sf-count]'), c = U.counter(f.querySelector('[data-ss-counter]'), 'الكاش اللي في الخزنة'), key = U.uuid(), sent = '', exp = U.target(f.querySelector('[data-ss-counter]'), c, z.expected, 'المفروض في الخزنة'), ask = f.querySelector('[data-sf-sure]'), go = f.querySelector('[data-sf-save]');
      function unask() { ask.hidden = true; go.hidden = false; }
      f.addEventListener('input', unask);
      ask.querySelector('[data-sf-sure-no]').onclick = function () { unask(); c.clear(); exp.paint(); }; ask.querySelector('[data-sf-sure-go]').onclick = function () { unask(); save(true); };
      if (z.main) { f.querySelector('[data-ss-den]').click(); f.querySelector('[data-ss-den]').hidden = true; }
      f.onsubmit = function (e) { e.preventDefault(); save(false); };
      function save(sure) {
        var v = c.value();
        /* the main is counted by denominations; an empty main is a typed 0 in any of them */
        if (!v && z.main && Array.prototype.some.call(f.querySelectorAll('[data-ss-n]'), function (i) { return i.value.trim() === '0'; })) v = { amount: 0, counts: null };
        if (!v) return U.err(f, z.main ? 'اكتب عدد الورق في كل فئة. لو الخزنة فاضية اكتب 0' : 'اكتب المبلغ اللي عدّيته. لو الخزنة فاضية اكتب 0');
        var p = { register_id: z.id, amount: v.amount }; if (v.counts) p.counts = v.counts;
        var x = exp.value(), g = exp.diff(v.amount);
        if (g && !sure) { U.err(f, ''); ask.querySelector('[data-sf-sure-text]').innerHTML = 'العدّ ' + U.gap(g) + '. لو متأكد هيتسجّل كده، وشخص تاني يراجعه.'; ask.hidden = false; go.hidden = true; ask.querySelector('[data-sf-sure-go]').focus(); return; }
        if (x !== null) { p.seen = x; if (g) p.sure = true; }
        if (sent && sent !== JSON.stringify(p)) key = U.uuid(); sent = JSON.stringify(p); busy(f, true); U.err(f, '');
        call('count', p, key).then(function (r) {
          key = U.uuid(); sent = '';
          if (r && r.status === 'recount') { busy(f, false); c.clear(); return U.err(f, 'العدّ مش مظبوط. عدّ تاني بالراحة واكتب اللي هيطلع معاك.'); }
          /* money moved on the safe while it was being counted: the new figure, and nothing was recorded */
          if (r && (r.status === 'changed' || r.status === 'differs')) { busy(f, false); exp.set(r.expected); return U.err(f, 'اتسجّلت حركة على الخزنة وإنت بتعدّ. المفروض دلوقتي ' + w.SSMPDMoney.format(r.expected) + ' ج.م. راجع العدّ واحفظ تاني.'); }
          changed = true; s.body.innerHTML = '<div class="ss-done" data-sf-done><i aria-hidden="true">✓</i><h3>العدّ اتحفظ</h3><p class="ss-mut">' + (z.main ? 'شخص تاني هيراجعه من «الخزائن والورديات». ' : '') + 'الميعاد الجاي بعد أسبوع.</p></div><button type="button" class="ss-btn" data-sf-ok>تمام</button>';
          var ok = s.body.querySelector('[data-sf-ok]'); ok.onclick = s.close; ok.focus();
        }, function (x) { busy(f, false); U.err(f, x.message); });
      }
    }
    function days(z, b) {
      b.disabled = true;
      call('book', { register_id: z.id }).then(function (v) {
        b.hidden = true;
        var day = function (x) { return new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'UTC', weekday: 'short', day: 'numeric', month: 'numeric' }).format(new Date(x + 'T12:00:00Z')); };
        var rows = v.days.filter(function (x, i) { return i === 0 || Number(x['in']) || Number(x.out); });
        s.body.querySelector('[data-sf-days]').innerHTML = '<div class="ss-card" data-sf-ledger><h3>دفتر آخر 14 يوم</h3><p class="ss-mut">أرقام الدفاتر، مش عدّ. اليوم بيبدأ الساعة 4 الفجر، والأيام اللي من غير حركة مش ظاهرة.</p>' +
          rows.map(function (x) { return '<div class="ss-hold"><div class="ss-row"><b>' + esc(day(x.day)) + '</b><b class="ss-nw">' + U.money(x.closing) + '</b></div><p class="ss-mut">دخل ' + U.money(x['in']) + '، خرج ' + U.money(x.out) + '</p></div>'; }).join('') + '</div>' +
          (v.counts.length ? '<div class="ss-card" data-sf-counts><h3>آخر مرات العدّ</h3>' + v.counts.map(function (x) { return '<div class="ss-hold"><div class="ss-row"><b>' + esc(x.by) + '</b><b class="ss-nw">' + U.money(x.counted) + '</b></div><p class="ss-mut">' + esc(U.when(x.at)) + (Number(x.difference) ? '، ' + signed(x.difference) : '') + (x.decided_by ? '<br>قرار ' + esc(x.decided_by) + ': ' + esc(x.note) : '') + '</p><div class="ss-tags">' + tag(x.status) + '</div></div>'; }).join('') + '</div>' : '');
      }, function (x) { b.disabled = false; U.toast(x.message, 'error'); });
    }
    load(); return s;
  }
  w.SSMPDSafes = { card: card, open: open };
})(window, document);
