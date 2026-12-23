/* «تشغيل الورديات البسيطة»: what to look at before turning on, and the ON / OFF button (owner 2026-12-23). Super admin only, checked by the server.
   Server: public.clinic_finance_simple_shifts_switch(check | on | off) — 20261223200000. Lazy: finance-money-holders.js loads it from the settings sheet.
   The list is worked out from the live state each time it opens; nothing here repairs or moves anything. */
(function (w, d) {
  'use strict';
  if (w.SSMPDSimpleSwitch) return;
  var U = w.SSMPDSimpleShifts.ui, esc = U.esc;
  function call(action) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc('clinic_finance_simple_shifts_switch', { p_action: action })).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصلت مشكلة، جرّب تاني'); return r ? r.data : null; });
  }
  /* key → [title, what it means]. A key this file doesn't know is still shown, by its names */
  var TXT = {
    no_receiver: ['مفيش مستلم للفلوس', 'اختار مين بيستلم من «إعداد الورديات البسيطة»، واتأكد إن حسابه شغّال.'],
    no_deputy: ['مفيش نايب للمستلم', 'لو المستلم غايب، الفلوس هتستنى لحد ما يرجع.'],
    many_drawers: ['أكتر من درج باسم نفس الموظف', 'لازم يفتح ورديته بنفسه ويختار الدرج، ومش هتتفتح لوحدها.'],
    inactive: ['وردية مفتوحة باسم حد حسابه مقفول', 'لازم حد من الإدارة يقفلها من «الخزائن والورديات».'],
    old_open: ['ورديات قديمة لسه مفتوحة', 'الأفضل تتعدّ وتتسلّم قبل التشغيل. لو فضلت، هتتقفل من غير عدّ وتفضل باسم صاحبها.'],
    old_end: ['ورديات خلصت ومستنية استلام', 'يتأكد استلامها بالطريقة القديمة الأول.'],
    opening: ['رصيد أول الوردية مستني موافقة', 'وافق عليه أو ارفضه. الوردية مش هتتقفل قبلها.'],
    no_drawer: ['موظفين استقبال من غير درج', 'مش هيقدروا يحصّلوا كاش أو فيزا. لو ده مقصود، مفيش حاجة مطلوبة.']
  };
  function line(c) {
    var t = TXT[c.key] || [c.key, ''];
    return '<div class="ss-hold" data-sw-check="' + esc(c.key) + '"><div class="ss-row"><b>' + esc(t[0]) + '</b><span class="ss-tag ' + (c.level === 'stop' ? 'o' : 'b') + '">' + esc(c.n) + '</span></div><p class="ss-mut">' + esc((c.names || []).join('، ')) + '</p>' + (t[1] ? '<p class="ss-mut">' + esc(t[1]) + '</p>' : '') + '</div>';
  }
  function group(title, rows) { return rows.length ? '<div class="ss-card"><h3>' + title + '</h3>' + rows.join('') + '</div>' : ''; }
  function sure(text, yes) {
    return '<div class="ss-sure" data-sw-sure hidden><p>' + text + '</p><button type="button" class="ss-btn" data-sw-yes>' + yes + '</button><button type="button" class="ss-link" data-sw-no>رجوع</button></div>';
  }

  function open(onChange) {
    if (d.querySelector('[data-sw]')) return;
    var s = U.sheet('تشغيل الورديات البسيطة', 'data-sw'), changed = false; s.onclose = function () { if (changed && onChange) onChange(); };
    function load() {
      s.body.innerHTML = '<p class="ss-mut">جاري التحميل…</p>';
      return call('check').then(function (v) { if (s.root.isConnected) paint(v); }).catch(function (x) {
        if (!s.root.isConnected) return; s.body.innerHTML = '<p class="ss-err" role="alert">' + esc(x.message) + '</p><button type="button" class="ss-btn lt" data-sw-again>جرّب تاني</button>'; s.body.querySelector('[data-sw-again]').onclick = load; });
    }
    function paint(v) {
      var by = function (l) { return v.checks.filter(function (c) { return c.level === l; }).map(line); }, stop = by('stop'), warn = by('warn'), safes = v.checks.filter(function (c) { return c.key === 'safes'; })[0], left = v.left || {}, odd = Number(v.unknown_on_way) || 0;
      if (odd) warn.push('<div class="ss-hold" data-sw-check="unknown"><div class="ss-row"><b>فلوس «في الطريق» من غير اسم</b><b class="ss-nw">' + U.money(odd) + '</b></div><p class="ss-mut">الحسابات تراجع حساب 1119. التشغيل مش بيغيّر المبلغ ده.</p></div>');
      var flight = [[left.on_way, 'فلوس في الطريق هتتستلم عادي'], [left.uncounted, 'ورديات من غير عدّ هتفضل عند أصحابها لحد ما تتعدّ'], [left.safe_differences, 'فروق عدّ خزن مش هتظهر لحد ما تتشغّل تاني']].filter(function (x) { return Number(x[0]) > 0; });
      s.body.innerHTML = '<div class="ss-card" data-sw-state><div class="ss-row"><h3>' + (v.enabled ? 'شغّالة' : 'مقفولة') + '</h3><span class="ss-tag ' + (v.enabled ? 'g' : 'b') + '">' + (v.enabled ? 'من ' + esc(U.when(v.changed_at)) : 'النظام القديم شغّال') + '</span></div>' +
          (v.enabled && !v.blind ? '<p class="ss-mut" data-sw-blind>المبلغ ظاهر للمستلم قبل ما يعدّ. حد وقّف «العدّ الأعمى» بعد التشغيل.</p>' : '') +
          (v.enabled && !v.auto_close_ran_at ? '<p class="ss-mut" data-sw-job>قفل الساعة 4 الفجر لسه ما اشتغلش. الوردية المنسية بتتقفل مع أول دفعة لصاحبها.</p>' : '') + '</div>' +
        group('لازم يخلص الأول', stop) + group(v.enabled ? 'محتاج متابعة' : 'راجعه قبل التشغيل', warn) +
        (v.enabled ? '' : (stop.length || warn.length ? '' : '<p class="ss-mut" data-sw-ready>كله تمام. ممكن تشغّلها.</p>') +
          '<div class="ss-card"><h3>أول ما تتشغّل</h3><ul class="ss-how"><li>الكاشير يعدّ ويدوس «سلّمت الفلوس»، وورديته تتقفل في ساعتها.</li><li>الكاشير بيشوف «المفروض في الدرج» وهو بيعدّ. المستلم بيعدّ من غير ما يشوفه.</li>' + (safes ? '<li>الخزن هيتطلب عدّها أول مرة: ' + esc(safes.names.join('، ')) + '.</li>' : '') + '</ul></div>') +
        '<p class="ss-err" data-ss-err role="alert" hidden></p>' +
        (v.enabled ? '<button type="button" class="ss-btn lt" data-sw-go="off">ارجع للنظام القديم</button>' + sure('هنرجع للنظام القديم لكل الفروع. مفيش فلوس بتتغيّر.' + (flight.length ? '<br>' + flight.map(function (x) { return esc(x[1]) + ':&nbsp;<b>' + esc(x[0]) + '</b>'; }).join('<br>') : ''), 'أيوه، ارجع للقديم')
          : '<button type="button" class="ss-btn" data-sw-go="on"' + (v.can_turn_on ? '' : ' disabled') + '>شغّل الورديات البسيطة</button>' + sure('هتتشغّل لكل الفروع دلوقتي.' + (warn.length ? ' لسه فيه حاجات محتاجة مراجعة فوق.' : '') + ' تقدر ترجع للنظام القديم في أي وقت.', 'أيوه، شغّلها')) +
        '<button type="button" class="ss-link" data-sw-how>إزاي؟</button>';
      var go = s.body.querySelector('[data-sw-go]'), box = s.body.querySelector('[data-sw-sure]'), yes = box.querySelector('[data-sw-yes]');
      go.onclick = function () { box.hidden = false; go.hidden = true; yes.focus(); };
      box.querySelector('[data-sw-no]').onclick = function () { box.hidden = true; go.hidden = false; go.focus(); };
      yes.onclick = function () {
        var to = go.getAttribute('data-sw-go'); yes.disabled = true; U.err(s.body, '');
        call(to).then(function (r) { changed = true; U.toast(to === 'on' ? 'الورديات البسيطة اشتغلت' : 'رجعنا للنظام القديم'); if (s.root.isConnected) paint(r); }, function (x) { yes.disabled = false; U.err(s.body, x.message); });
      };
      s.body.querySelector('[data-sw-how]').onclick = function () { U.how('التشغيل والرجوع', ['القايمة بتتحسب من اللي موجود دلوقتي كل مرة تفتحها. مش بتقفل ولا بتنقل حاجة لوحدها.', '«لازم يخلص الأول» بيمنع التشغيل. الباقي بينبّهك بس.', 'الرجوع للنظام القديم مش بيغيّر أي مبلغ. الفلوس اللي في الطريق بتتستلم عادي.', 'قفل الساعة 4 الفجر بيتعمل لوحده بعد التشغيل، وبموافقة منفصلة.']); };
    }
    load(); return s;
  }
  w.SSMPDSimpleSwitch = { open: open };
})(window, document);
