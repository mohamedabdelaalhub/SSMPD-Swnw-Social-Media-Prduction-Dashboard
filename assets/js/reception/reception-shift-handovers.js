/* «تسليمات هذه الوردية» + «أقفل الوردية / كمّل الوردية» (owner «موافق» 2026-12-18 on docs/ui-references/mockups/handed-shift-status.html
   @4c8f5eba, via main 10). Loaded with its screens (SSMPDLazy) — not in assets/index.
     load(ids)          : public.clinic_reception_shift_handovers(p_shifts) (20261218170000, read-only) → { finance shift id: entry };
                          ids null = my own shifts not yet reviewed. Resolves null when the server function is not there yet.
     block(entry)       : every handover of the shift (amount, receiver, status, difference) + ONE total line.
     toggle(entry)      : the same inside «▾ التسليمات (N) — الإجمالي X» (collapsed).
     afterSend(info)    : after a handover that did NOT end the shift — «تم إرسال التسليم» + «أقفل الوردية» / «كمّل الوردية»; ✕ = كمّل.
                          «أقفل» = public.clinic_finance_end_empty(shift, note) (Finance 5, #1560). Missing on the server → a clear note
                          + «سلّم» (the counted end-of-shift form). 'close_with_cash' → its message + «سلّم».
     decorateShifts(root): «الخزن والورديات» — an ENDED shift with a pending handover leaves «مفتوحة» for «تم التسليم — بانتظار الاستلام»
                          (own tile and group, no close button); a running shift gets «تسليم N بانتظار الاستلام»; each row its toggle.
   Formal Arabic wording (main 10). Money always through SSMPDMoney. */
(function (w, d) {
  'use strict';
  var ST = { pending: ['بانتظار الاستلام', 'wait'], accepted: ['تم الاستلام', 'ok'], approved: ['تم الاستلام', 'ok'], rejected: ['مرفوض — عاد إلى الدرج', 'bad'], cancelled: ['ملغي', 'off'] };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function money(v) { return w.SSMPDMoney && w.SSMPDMoney.format ? w.SSMPDMoney.format(v, { unit: 'ج.م' }) : (Math.round(Number(v || 0) * 100) / 100).toFixed(2) + ' ج.م'; }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(n, a) {
    var c = client(); if (!c) return Promise.reject(new Error('الاتصال غير جاهز'));
    return Promise.resolve(c.rpc(n, a || {})).then(function (r) { if (r && r.error) { var e = new Error(r.error.message || 'حدث خطأ'); e.hint = r.error.hint; e.code = r.error.code; throw e; } return r ? r.data : null; });
  }
  function missing(e) { return !!e && (e.code === 'PGRST202' || e.code === '42883' || /does not exist|Could not find the function/i.test(e.message || '')); }
  function style() {
    if (d.getElementById('shh-style')) return;
    var s = d.createElement('style'); s.id = 'shh-style';
    s.textContent = '.shh{border:1px solid #E3E9F5;border-radius:12px;padding:10px;display:grid;gap:6px;margin-top:8px;background:#fff}' +
      '.shh table{width:100%;border-collapse:collapse;font-size:12.5px}.shh td,.shh th{padding:6px 5px;border-bottom:1px solid #EEF2FC;text-align:right;vertical-align:top}.shh th{color:#5b6577;font-weight:600}' +
      '.shh tr.shh-total td{font-weight:700;background:#F6F8FD}.shh-chip{display:inline-block;border-radius:999px;padding:2px 9px;font-size:11.5px;font-weight:700}' +
      '.shh-chip.wait{background:#EEF2FC;color:var(--c-primary,#0F369D)}.shh-chip.ok{background:#E3F7F9;color:#00646C}.shh-chip.bad{background:#FDECEA;color:#8F1F12}.shh-chip.off{background:#F1F3F7;color:#5b6577}' +
      'details.shh-more{margin-top:6px}details.shh-more>summary{cursor:pointer;font-size:12.5px;font-weight:700;color:var(--c-primary,#0F369D);list-style:none}details.shh-more>summary::-webkit-details-marker{display:none}' +
      '.shh-back{position:fixed;inset:0;z-index:1000;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;padding:16px}' +
      '.shh-box{background:#fff;border-radius:16px;padding:16px;width:100%;max-width:440px;display:grid;gap:10px;position:relative;box-shadow:0 8px 30px rgba(22,33,46,.18)}' +
      '.shh-box h3{margin:0;font-size:16px;padding-inline-end:40px}.shh-box p{margin:0;font-size:14px;line-height:1.8}.shh-x{position:absolute;top:10px;inset-inline-end:10px;width:36px;height:36px;border-radius:10px;border:1px solid #D5DEEE;background:#fff}' +
      '.shh-acts{display:flex;gap:8px;flex-wrap:wrap}.shh-acts .btn{flex:1 1 140px;min-height:42px}.shh-st:empty{display:none}.shh-st{color:var(--c-negative,#D0402A);font-weight:700}' +
      '.rsv-row .shh-chip{justify-self:start;margin-top:4px}';
    d.head.appendChild(s);
  }

  function load(ids) {
    var list = ids === null ? null : (ids || []).filter(function (x, i, a) { return x && a.indexOf(x) === i; });
    if (list && !list.length) return Promise.resolve({});
    return rpc('clinic_reception_shift_handovers', { p_shifts: list }).then(function (rows) {
      var m = {}; (rows || []).forEach(function (e) { if (e && e.shift_id) m[e.shift_id] = e; }); return m;
    }, function (e) { if (missing(e)) return null; throw e; });
  }
  function diffCell(x) {
    if ((x.status !== 'accepted' && x.status !== 'approved') || x.difference == null) return x.status === 'pending' ? 'يظهر بعد العدّ' : '—';
    var n = Number(x.difference); return '<span dir="ltr">' + esc(money(n)) + '</span> — ' + (n === 0 ? 'مطابق' : n > 0 ? 'زيادة' : 'عجز');
  }
  /* blind count (owner 2026-12-18 «سيب العدّ الأعمى زي ما هو»): the server leaves out the difference / net difference for the cashier
     before review (net_difference null) — then there is no difference column and no «صافي الفرق» at all */
  function table(e) {
    var items = e.items || [], diff = e.net_difference != null, n = diff ? 5 : 4;
    return '<table><thead><tr><th>#</th><th>المبلغ</th><th>إلى</th><th>الحالة</th>' + (diff ? '<th>الفرق عند العدّ</th>' : '') + '</tr></thead><tbody>' +
      items.map(function (x, i) { var st = ST[x.status] || [x.status, 'off']; return '<tr data-shh-row="' + esc(x.status) + '"><td>' + (i + 1) + '</td><td dir="ltr">' + esc(money(x.amount)) + '</td><td>' + esc(x.to || '') + '</td><td><span class="shh-chip ' + st[1] + '">' + esc(st[0]) + '</span></td>' + (diff ? '<td>' + diffCell(x) + '</td>' : '') + '</tr>'; }).join('') +
      '<tr class="shh-total" data-shh-total><td colspan="2">الإجمالي المسلَّم: <span dir="ltr">' + esc(money(e.total)) + '</span></td><td colspan="' + (n - 2) + '">' +
      [diff ? 'صافي الفرق: <span dir="ltr">' + esc(money(e.net_difference)) + '</span>' : '', Number(e.pending) > 0 ? 'بانتظار الاستلام: <span dir="ltr">' + esc(money(e.pending)) + '</span>' : ''].filter(Boolean).join(' · ') + '</td></tr></tbody></table>';
  }
  function block(e) { style(); if (!e || !(e.items || []).length) return ''; return '<div class="shh" data-shh><b>تسليمات هذه الوردية</b>' + table(e) + '</div>'; }
  function toggle(e) {
    style(); if (!e || !(e.items || []).length) return '';
    return '<details class="shh-more" data-shh-more><summary>▾ التسليمات (' + e.items.length + ') — الإجمالي <span dir="ltr">' + esc(money(e.total)) + '</span></summary><div class="shh">' + table(e) + '</div></details>';
  }

  function afterSend(info) {
    style(); info = info || {};
    var old = d.querySelector('[data-shh-after]'); if (old) old.remove();
    var back = d.createElement('div'); back.className = 'shh-back'; back.setAttribute('data-shh-after', '');
    back.innerHTML = '<div class="shh-box" role="dialog" aria-modal="true" aria-labelledby="shh-t"><button type="button" class="shh-x" data-shh-x aria-label="إغلاق">✕</button>' +
      '<h3 id="shh-t">تم إرسال التسليم</h3><p>تم إرسال <b dir="ltr">' + esc(money(info.amount)) + '</b> إلى <b>' + esc(info.toName || 'المستلم') + '</b> — بانتظار تأكيد الاستلام.</p>' +
      '<p><b>هل تريد إقفال الوردية الآن؟</b></p><p class="shh-st" data-shh-st role="alert"></p>' +
      '<div class="shh-acts"><button type="button" class="btn btn-primary" data-shh-close-shift>أقفل الوردية</button><button type="button" class="btn" data-shh-keep>كمّل الوردية</button></div></div>';
    d.body.appendChild(back);
    var st = back.querySelector('[data-shh-st]'), closeB = back.querySelector('[data-shh-close-shift]');
    function keep() { back.remove(); if (info.onKeep) info.onKeep(); }
    function handBtn(end) {
      var acts = back.querySelector('.shh-acts'); if (acts.querySelector('[data-shh-hand]')) return;
      var b = d.createElement('button'); b.type = 'button'; b.className = 'btn btn-primary'; b.setAttribute('data-shh-hand', ''); b.textContent = 'سلّم';
      b.onclick = function () { back.remove(); if (info.reopen) info.reopen(end); }; acts.insertBefore(b, acts.firstChild);
    }
    back.querySelector('[data-shh-x]').onclick = keep; back.querySelector('[data-shh-keep]').onclick = keep;
    back.addEventListener('keydown', function (e) { if (e.key === 'Escape') keep(); });
    closeB.onclick = function () {
      closeB.disabled = true; st.textContent = '';
      rpc('clinic_finance_end_empty', { p_shift: info.shiftId, p_note: 'إقفال الوردية بعد التسليم' }).then(function () {
        back.remove(); if (w.SSMPDToast) w.SSMPDToast.show('تم إقفال الوردية — بانتظار تأكيد الاستلام');
        if (w.SSMPDShiftReminder) w.SSMPDShiftReminder.refresh(); if (info.onClosed) info.onClosed();
      }, function (e) {
        closeB.disabled = false;
        if (missing(e)) { st.textContent = 'إقفال الوردية بعد التسليم غير متاح بعد. لإقفالها الآن: «سلّم» ثم اختر «إنهاء ورديتي وتسليم كل الكاش» بالعدّ.'; handBtn(true); return; }
        st.textContent = e.message || 'تعذّر إقفال الوردية';
        if (e.hint === 'close_with_cash' || /سلّمها الأول|في الدرج/.test(e.message || '')) handBtn(false);
      });
    };
    closeB.focus();
    return back;
  }

  function decorateShifts(root) {
    if (!root || root.__shh) return Promise.resolve(); root.__shh = true; style();
    var rows = [].slice.call(root.querySelectorAll('[data-rsv-fin]')); if (!rows.length) return Promise.resolve();
    return load(rows.map(function (r) { return r.getAttribute('data-rsv-fin'); })).then(function (m) {
      if (!m || !root.isConnected) return;
      var moved = 0;
      rows.forEach(function (r) {
        var e = m[r.getAttribute('data-rsv-fin')]; if (!e) return;
        if (e.ended && r.getAttribute('data-rsv-row') === 'open') {
          moved++; r.setAttribute('data-rsv-row', 'handed');
          var sub = r.querySelector('.rsv-who small'); if (sub) sub.textContent = Number(e.pending_count) > 0 ? 'تم التسليم — بانتظار الاستلام' : 'تم التسليم';
          var act = r.querySelector('.rsv-act'); if (act) act.innerHTML = '<span class="shh-chip ' + (Number(e.pending_count) > 0 ? 'wait">بانتظار تأكيد الاستلام' : 'ok">تم الاستلام') + '</span>';
          var g = root.querySelector('[data-rsv-group="handed"]');
          if (!g) { g = d.createElement('div'); g.className = 'rsv-card rsv-group'; g.setAttribute('data-rsv-group', 'handed'); g.innerHTML = '<div class="rsv-gh"><h4>تم التسليم — بانتظار الاستلام</h4><small data-shh-gn></small></div>';
            var og = root.querySelector('[data-rsv-group="open"]'); if (og) og.after(g); else (root.querySelector('[data-rsv-group]') || root.lastChild).before(g); }
          g.appendChild(r); g.querySelector('[data-shh-gn]').textContent = g.querySelectorAll('[data-rsv-row]').length + ' وردية';
        } else if (!e.ended && Number(e.pending_count) > 0 && !r.querySelector('[data-shh-pend]')) {
          var who = r.querySelector('.rsv-who'); if (who) who.insertAdjacentHTML('beforeend', '<span class="shh-chip wait" data-shh-pend>مفتوحة — تسليم ' + Number(e.pending_count) + ' بانتظار الاستلام</span>');
        }
        if ((e.items || []).length && !r.querySelector('[data-shh-more]')) { var who2 = r.querySelector('.rsv-who'); if (who2) who2.insertAdjacentHTML('beforeend', toggle(e)); }
      });
      var og2 = root.querySelector('[data-rsv-group="open"]'); if (og2) { var left = og2.querySelectorAll('[data-rsv-row]').length; if (!left) og2.remove(); else { var sm = og2.querySelector('.rsv-gh small'); if (sm) sm.textContent = left + ' وردية'; } }
      if (moved) {
        var t = root.querySelector('.rsv-tile[data-rsv-f="open"] b'); if (t) t.textContent = String(Math.max(0, Number(t.textContent) - moved));
        var tiles = root.querySelector('.rsv-tiles');
        if (tiles && !tiles.querySelector('[data-rsv-f="handed"]')) tiles.insertAdjacentHTML('beforeend', '<button type="button" class="rsv-card rsv-tile blue" data-rsv-f="handed"><span class="rsv-ico i2" aria-hidden="true">⇄</span><small>بانتظار الاستلام</small><b>' + moved + '</b></button>');
      }
    }).catch(function () {});
  }

  w.SSMPDShiftHandovers = { load: load, block: block, toggle: toggle, afterSend: afterSend, decorateShifts: decorateShifts, _missing: missing };
})(window, document);
