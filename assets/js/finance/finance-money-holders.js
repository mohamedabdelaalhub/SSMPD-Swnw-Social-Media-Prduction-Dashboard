/* «مين لسه عنده فلوس» + «إعداد الورديات البسيطة» (owner 2026-12-23; mockup docs/ui-references/mockups/2026-12-23-simple-shifts/, screen owner).
   Server: public.clinic_finance_money_holders(list | remind | options) — 20261223180000; saving goes through clinic_finance_hand_in('settings_save').
   Lazy: finance-today.js (card) and app.js (🔔 types money_late / money_ask) load it after simple-shifts.css + reception-simple-shifts.js.
   Whoever counts the money gets no amounts from the server; the screen says so instead of showing a zero. */
(function (w, d) {
  'use strict';
  if (w.SSMPDMoneyHolders) return;
  var U = w.SSMPDSimpleShifts.ui, esc = U.esc, open = null;
  function rpc(fn, args) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('الاتصال مش جاهز'));
    return Promise.resolve(c.rpc(fn, args)).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصلت مشكلة، جرّب تاني'); return r ? r.data : null; });
  }
  function call(action, p) { return rpc('clinic_finance_money_holders', { p_action: action, p: p || {} }); }
  function amt(v) { return v === null || v === undefined ? '<span class="ss-mut ss-nw">مخفي</span>' : '<b class="ss-nw ss-amt">' + U.money(v) + '</b>'; }
  function line(i) {
    var at = esc(U.when(i.at)), to = esc(i.to_name || 'المستلم');
    if (i.kind === 'uncounted') return 'وردية ' + at + ' اتقفلت من غير عدّ.' + (i.amount === null ? '' : ' المبلغ من الإيصالات.');
    if (i.kind === 'blocked') return 'وردية ' + at + ' لسه مفتوحة: ' + esc(i.why || 'محتاجة تسليم');
    if (i.kind === 'remainder') return 'فرق في فلوس اتسلّمت لزميل. هيتحسب في ورديته الجاية.';
    if (i.kind === 'platform') return 'نسبة المنصات خرجت من الدرج ' + at + '، و' + to + ' لسه ما أكّدش.';
    return 'التسليم كان ' + at + '، و' + to + ' لسه ما أكّدش.';
  }
  function row(i) {
    var two = i.to_name && i.kind !== 'remainder';
    return '<div class="ss-hold" data-mh-item="' + esc(i.id) + '"><div class="ss-row"><b>' + esc(i.name) + (two ? ' ← ' + esc(i.to_name) : '') + '</b>' + amt(i.amount) + '</div><p class="ss-mut">' + line(i) + '</p>' +
      (i.late || i.reminded_at ? '<div class="ss-tags">' + (i.late ? '<span class="ss-tag o">متأخر</span>' : '') + (i.reminded_at ? '<span class="ss-tag b">اتبعت تذكير ' + esc(U.when(i.reminded_at)) + '</span>' : '') + '</div>' : '') + '</div>';
  }
  function stale(v) { return v.enabled && v.can_setup && (!v.auto_close_ran_at || Date.now() - new Date(v.auto_close_ran_at) > 27 * 3600e3); }

  function paint(s, v) {
    var ask = v.items.filter(function (i) { return i.kind !== 'remainder'; }), hid = v.items.concat(v.working).some(function (i) { return i.amount === null; });
    s.body.innerHTML = (v.enabled ? '' : '<div class="ss-sure" data-mh-off><p>' + (v.items.length ? 'الورديات البسيطة مقفولة. الفلوس دي من قبل ما تتقفل، ولسه مستنية.' : 'الورديات البسيطة لسه مقفولة. الشاشة دي هتتملي بعد ما تتشغّل.') + '</p></div>') +
      (stale(v) ? '<div class="ss-sure" data-mh-stale><p>قفل الساعة 4 الفجر ' + (v.auto_close_ran_at ? 'آخر مرة اشتغل ' + esc(U.when(v.auto_close_ran_at)) : 'لسه ما اشتغلش') + '. الورديات المنسية هتفضل مفتوحة لحد ما يشتغل.</p></div>' : '') +
      '<div class="ss-card" data-mh-total><span class="ss-mut">كاش لسه ما وصلش خزنة الفرع</span><div class="ss-row">' +
        (v.total === null ? '<span data-mh-hidden>المجموع مخفي</span>' : '<b class="ss-big">' + U.money(v.total) + '</b>') + (v.late ? '<span class="ss-tag o" data-mh-late>' + esc(v.late) + ' متأخر</span>' : '') + '</div>' +
        (v.people ? '<span class="ss-mut">مع ' + esc(v.people) + '</span>' : '') + (hid ? '<p class="ss-mut">المبالغ اللي إنت بتعدّها مخفية عنك لحد ما تعدّها.</p>' : '') + '</div>' +
      '<div class="ss-card"><h3>محتاج متابعة</h3>' + (v.items.length ? v.items.map(row).join('') : '<p class="ss-mut" data-mh-empty>مفيش فلوس مستنية حد.</p>') +
        (ask.length ? '<button type="button" class="ss-btn lt" data-mh-remind>فكّرهم</button><p class="ss-err" data-ss-err role="alert" hidden></p>' : '') + '</div>' +
      (v.working.length ? '<div class="ss-card"><h3>شغّالين دلوقتي</h3>' + v.working.map(function (i) { return '<div class="ss-row" data-mh-work><b>' + esc(i.name) + '</b>' + amt(i.amount) + '</div>'; }).join('') + '</div>' : '') +
      /* pre-service cash after its shift closed (20261223220000): on a name, outside the total, never late */
      ((v.advances || []).length ? '<div class="ss-card" data-mh-advances><h3>كاش قبل الخدمة</h3><p class="ss-mut">الوردية اتقفلت والفلوس لسه باسم الموظف. مش داخلة في المجموع، لأنها بترجع للمريض أو بتتحوّل لإيصال.</p>' + v.advances.map(function (a) { return '<div class="ss-hold"><div class="ss-row"><b>' + esc(a.name) + '</b>' + amt(a.amount) + '</div><p class="ss-mut">من وردية اتقفلت ' + esc(U.when(a.at)) + '</p></div>'; }).join('') + '</div>' : '') +
      '<div data-mh-safes></div>' +
      (v.differences ? '<div class="ss-card" data-mh-diff><div class="ss-row"><span>فروق محتاجة قرار أو تسوية</span><b>' + esc(v.differences) + '</b></div></div>' : '') +
      '<div class="ss-row"><button type="button" class="ss-link" data-mh-how>إزاي؟</button>' + (v.can_setup ? '<button type="button" class="ss-link" data-mh-setup>الإعدادات</button>' : '') + '</div>';
    w.SSMPDSafes.card(s.body.querySelector('[data-mh-safes]'), function () { load(s); });
    var b = s.body.querySelector('[data-mh-remind]'), st = s.body.querySelector('[data-mh-setup]');
    if (b) b.onclick = function () {
      b.disabled = true;
      call('remind').then(function (r) { var n = (r && r.reminded) || []; U.toast(n.length ? 'اتبعت تذكير لـ' + n.join(' و') : 'مفيش تذكير جديد: اتبعت من أقل من ساعة، أو اللي مستنيين دورك إنت', n.length ? 'success' : 'info'); return load(s); })
        .catch(function (x) { b.disabled = false; U.err(s.body, x.message); });
    };
    s.body.querySelector('[data-mh-how]').onclick = function () { U.how('إزاي الشاشة دي بتشتغل؟', ['كل فلوس ليها اسم لحد ما تتستلم. أول ما المستلم يأكد، بتختفي من هنا.', 'آخر ميعاد للاستلام تاني يوم الضهر. بعده بيظهر «متأخر» ويوصل للمالك تنبيه في الجرس.', '«فكّرهم» بيبعت تذكير في الجرس للي الفلوس مستنياه، مرة واحدة كل ساعة ومن غير مبلغ.', '«شغّالين دلوقتي» ورديات مفتوحة عادي، ومش محتاجة حاجة منك.']); };
    if (st) st.onclick = function () { openSetup(function () { load(s); }); };
  }
  function load(s) { return call('list').then(function (v) { if (s.root.isConnected) paint(s, v); }); }
  function openList() {
    if (open) return open;
    var s = open = U.sheet('مين لسه عنده فلوس', 'data-mh'); s.onclose = function () { open = null; };
    s.body.innerHTML = '<p class="ss-mut">جاري التحميل…</p>';
    load(s).catch(function (x) { s.body.innerHTML = '<p class="ss-err" role="alert">' + esc(x.message) + '</p><button type="button" class="ss-btn lt" data-mh-again>جرّب تاني</button>'; s.body.querySelector('[data-mh-again]').onclick = function () { s.close(); openList(); }; });
    return s;
  }

  /* ---------- settings (super admin): receiver + deputy per branch, the deadline. The ON switch is in its own sheet (finance-simple-switch.js) ---------- */
  function options(list, sel, none) { return '<option value="">' + none + '</option>' + list.map(function (x) { return '<option value="' + esc(x.id) + '"' + (x.id === sel ? ' selected' : '') + '>' + esc(x.name) + '</option>'; }).join(''); }
  function regs(b, admin) { return admin ? (b.registers || []).filter(function (r) { return r.main || r.admin_id === admin; }) : []; }
  function openSetup(onSaved) {
    if (d.querySelector('[data-mh-set]')) return;
    var s = U.sheet('إعداد الورديات البسيطة', 'data-mh-set'); s.body.innerHTML = '<p class="ss-mut">جاري التحميل…</p>';
    call('options').then(function (v) {
      s.body.innerHTML = '<p class="ss-mut">' + (v.enabled ? 'الورديات البسيطة شغّالة. أي تغيير هنا بيمشي على التسليم الجاي.' : 'لسه مقفولة. اللي بتحفظه هنا ما بيغيّرش حاجة لحد ما تتشغّل.') + '</p>' +
        v.branches.map(function (b, i) {
          var c = b.current || {};
          return '<form class="ss-card" data-mh-branch="' + i + '"><h3>' + esc(b.name) + '</h3>' +
            '<label class="ss-s">مين بيستلم الفلوس؟<select data-mh-a="receiver">' + options(v.people, c.receiver_admin, 'اختار') + '</select></label><label class="ss-s">بتدخل أنهي خزنة؟<select data-mh-r="receiver">' + options(regs(b, c.receiver_admin), c.receiver_register, 'اختار') + '</select></label>' +
            '<label class="ss-s">مين النايب لو مش موجود؟<select data-mh-a="deputy">' + options(v.people, c.deputy_admin, 'من غير نايب') + '</select></label><label class="ss-s" data-mh-dr>خزنة النايب<select data-mh-r="deputy">' + options(regs(b, c.deputy_admin), c.deputy_register, 'اختار') + '</select></label>' +
            '<p class="ss-err" data-ss-err role="alert" hidden></p><button type="submit" class="ss-btn">احفظ</button></form>';
        }).join('') + (v.branches.length ? '' : '<p class="ss-mut">مفيش فرع فيه درج استقبال.</p>') +
        '<form class="ss-card" data-mh-time><label class="ss-s">آخر ميعاد للاستلام تاني يوم<input type="time" data-mh-deadline value="' + esc(v.deadline_time) + '" required></label><p class="ss-err" data-ss-err role="alert" hidden></p><button type="submit" class="ss-btn lt">احفظ الميعاد</button></form>' +
        '<div class="ss-card"><h3>التشغيل</h3><p class="ss-mut">' + (v.enabled ? 'شغّالة. من هنا ترجع للنظام القديم.' : 'قايمة سريعة باللي محتاج يخلص، وبعدها زرار التشغيل.') + '</p><button type="button" class="ss-btn lt" data-mh-switch>' + (v.enabled ? 'شوف الحالة' : 'افتح قايمة التشغيل') + '</button></div>';
      s.body.querySelector('[data-mh-switch]').onclick = function () {
        w.SSMPDLazy.script(['assets/js/finance/finance-simple-switch.js?v=h-ef5f969c5848']).then(function () { w.SSMPDSimpleSwitch.open(function () { s.close(); if (onSaved) onSaved(); openSetup(onSaved); }); }, function () { U.toast('الشاشة ما اتحمّلتش. جرّب تاني.', 'error'); });
      };
      function save(f, p, msg) {
        var btn = f.querySelector('[type=submit]'); btn.disabled = true; U.err(f, '');
        rpc('clinic_finance_hand_in', { p_action: 'settings_save', p: p, p_token: U.uuid() }).then(function () { btn.disabled = false; U.toast(msg); if (onSaved) onSaved(); }, function (x) { btn.disabled = false; U.err(f, x.message); });
      }
      s.body.querySelectorAll('[data-mh-branch]').forEach(function (f) {
        var b = v.branches[Number(f.getAttribute('data-mh-branch'))], el = function (k, w2) { return f.querySelector('[data-mh-' + k + '="' + w2 + '"]'); };
        function dep() { f.querySelector('[data-mh-dr]').hidden = !el('a', 'deputy').value; }
        ['receiver', 'deputy'].forEach(function (k) { el('a', k).addEventListener('change', function () { var l = regs(b, el('a', k).value); el('r', k).innerHTML = options(l, l.length === 1 ? l[0].id : '', 'اختار'); U.err(f, ''); dep(); }); }); dep();
        f.onsubmit = function (e) {
          e.preventDefault(); var g = function (k, w2) { return el(k, w2).value; };
          if (!g('a', 'receiver') || !g('r', 'receiver')) return U.err(f, 'اختار مين بيستلم وبتدخل أنهي خزنة');
          if (g('a', 'deputy') && !g('r', 'deputy')) return U.err(f, 'اختار خزنة النايب');
          if (g('a', 'deputy') === g('a', 'receiver')) return U.err(f, 'النايب لازم يكون شخص تاني');
          var p = { branch_id: b.id, receiver_admin: g('a', 'receiver'), receiver_register: g('r', 'receiver') };
          if (g('a', 'deputy')) { p.deputy_admin = g('a', 'deputy'); p.deputy_register = g('r', 'deputy'); }
          save(f, p, 'اتحفظ');
        };
      });
      var t = s.body.querySelector('[data-mh-time]'); t.onsubmit = function (e) { e.preventDefault(); save(t, { deadline_time: t.querySelector('input').value }, 'الميعاد اتحفظ'); };
    }).catch(function (x) { s.body.innerHTML = '<p class="ss-err" role="alert">' + esc(x.message) + '</p>'; });
    return s;
  }

  /* the 🔔: a late line opens the list; a reminder opens the thing it asks for */
  function openNotice(type, kind, go) {
    if (type === 'money_late') return openList();
    if (type === 'money_count' || type === 'money_diff') return w.SSMPDSafes.open(kind);
    if (kind === 'platform') return go('accounting');
    if (kind === 'blocked') return go('home');
    return rpc('clinic_finance_hand_in', { p_action: kind === 'uncounted' ? 'state' : 'inbox', p: {}, p_token: null }).then(function (r) {
      var S = w.SSMPDSimpleShifts, u = ((r && r.uncounted) || [])[0], list = (r && r.incoming) || [];
      if (u) S.openLate(r, u, function () { go('home'); });
      else if (list.length) { S.feed(list); S.openInbox(); }
      else U.toast('خلصت خلاص، مفيش حاجة مستنياك', 'info');
    }).catch(function (x) { U.toast(x.message, 'error'); });
  }
  w.SSMPDMoneyHolders = { open: openList, openSetup: openSetup, openNotice: openNotice };
})(window, document);
