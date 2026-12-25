/* «مواعيد المتابعة» in the doctor's sheet of «عيادتي اليوم» (staff request 26; owner 2026-12-24 «موافق علي مواعيد المتابعة»; server 20261224360000).
   Under the notes: after a week / two weeks / a month / 3 months / a chosen date, several dates, one optional reason or instruction (reception sees it).
   Nothing is saved here: the dates leave with the sheet's own «حفظ الملاحظات» and «إنهاء الكشف» (doctor-day.js rpc() calls extend / saved), only when they were
   changed. A date reception has booked, or closed, can no longer be changed. Earlier dates of the same patient show their booking.
   Lazy: loaded by doctor-day.js when the server sent `follow_ups`. */
(function (w, d) {
  'use strict';
  if (w.SSMPDDoctorFollowUps) return;
  var open = {}, AFTER = [['w', 1, 'بعد أسبوع'], ['w', 2, 'بعد أسبوعين'], ['m', 1, 'بعد شهر'], ['m', 3, 'بعد 3 أشهر']];
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(m, k) { if (w.SSMPDToast) w.SSMPDToast.show(m, k || 'success'); }
  function iso(t) { return t.toISOString().slice(0, 10); }
  function after(today, unit, n) {   // the last day of a shorter month: 30 Nov + 3 months = 28 Feb
    var t = new Date(today + 'T12:00:00Z'), day = t.getUTCDate();
    if (unit === 'w') { t.setUTCDate(day + 7 * n); return iso(t); }
    t.setUTCDate(1); t.setUTCMonth(t.getUTCMonth() + n);
    t.setUTCDate(Math.min(day, new Date(Date.UTC(t.getUTCFullYear(), t.getUTCMonth() + 1, 0)).getUTCDate())); return iso(t);
  }
  function dayText(v) { return new Date(v + 'T12:00:00Z').toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'UTC', weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' }); }
  function hour(v) { var p = String(v || '').split(':'), h = +p[0]; return p.length < 2 ? '' : (h % 12 || 12) + ':' + p[1] + (h >= 12 ? ' مساءً' : ' صباحًا'); }
  function state(x) {
    if (x.status === 'booked') return ['ok', 'حُجزت' + (x.booked_day ? (x.booked_day !== x.date ? ' ' + dayText(x.booked_day) : '') + '، ' + hour(x.booked_time) : '') + (x.booking === 'no_show' ? '، ولم يحضر المريض' : '')];
    return ['no', x.status === 'closed' ? 'لم تُحجز: ' + (x.close_reason || 'أُغلقت') : 'لم تُحجز'];
  }
  function css() {
    if (d.getElementById('ddf-style')) return; var s = d.createElement('style'); s.id = 'ddf-style';
    s.textContent = '.ddf-chips{display:flex;flex-wrap:wrap;gap:8px}.ddf .ddf-c{min-height:44px;border:1px solid #C5D0E6;background:#fff;border-radius:12px;padding:6px 12px;font:inherit;font-size:14px;font-weight:700;color:#0F369D;cursor:pointer}' +
      '.ddf-pick{display:flex;gap:8px;margin-top:8px}.ddf-pick[hidden]{display:none}.ddf-pick input{flex:1;min-width:0}.ddf-r{display:flex;justify-content:space-between;align-items:center;gap:8px;background:#F4F7FC;border-radius:12px;padding:4px 12px;min-height:48px;margin-top:8px;font-size:14.5px}' +
      '.ddf-r>span{min-width:0}.ddf-r small{display:block;font-size:12.5px;color:#5b6577;overflow-wrap:anywhere}.ddf-r .ddf-x{border:0;background:none;min-height:44px;min-width:44px;font:inherit;font-size:13px;font-weight:700;color:#B3261E;cursor:pointer}.ddf-s{flex:none;max-width:60%;border-radius:999px;padding:3px 10px;font-size:12px;font-weight:700}' +
      '.ddf-s.ok{background:#E0F6F8;color:#00727B}.ddf-s.no{background:#FFF1EA;color:#B4400F}.ddf .dd-in{margin-top:8px}.ddf-past{margin-top:10px}.ddf-past summary{cursor:pointer;min-height:44px;display:flex;align-items:center;color:#0F369D;font-weight:700;font-size:13.5px}';
    d.head.appendChild(s);
  }
  function line(x) { var s = state(x); return '<div class="ddf-r"><span>' + esc(dayText(x.date)) + (x.reason ? '<small>' + esc(x.reason) + '</small>' : '') + '</span><b class="ddf-s ' + s[0] + '">' + esc(s[1]) + '</b></div>'; }
  function load(st, f) {
    st.today = f.today; st.items = (f.visit || []).filter(function (x) { return x.status === 'open'; }).map(function (x) { return { id: x.id, date: x.date }; });
    st.fixed = (f.visit || []).filter(function (x) { return x.status !== 'open'; }); st.past = f.past || [];
    var first = (f.visit || []).filter(function (x) { return x.status === 'open' && x.reason; })[0]; st.reason = first ? first.reason : ''; st.dirty = false;
  }
  function draw(st) {
    var h = st.host; if (!h.isConnected) return;
    st.items.sort(function (a, b) { return a.date < b.date ? -1 : 1; });
    h.innerHTML = '<div class="dd-box ddf"><h3>مواعيد المتابعة</h3><div class="ddf-chips">' + AFTER.map(function (x, i) { return '<button type="button" class="ddf-c" data-ddf-after="' + i + '">' + x[2] + '</button>'; }).join('') +
      '<button type="button" class="ddf-c" data-ddf-date aria-expanded="' + !!st.pick + '">اختيار تاريخ</button></div><div class="ddf-pick"' + (st.pick ? '' : ' hidden') + '><input type="date" class="dd-in" style="margin:0" data-ddf-day aria-label="تاريخ المتابعة" min="' + after(st.today, 'w', 0) + '"><button type="button" class="ddf-c" data-ddf-add>إضافة</button></div>' +
      st.fixed.map(line).join('') + st.items.map(function (x, i) { return '<div class="ddf-r" data-ddf-row="' + esc(x.date) + '"><span>' + esc(dayText(x.date)) + '</span><button type="button" class="ddf-x" data-ddf-del="' + i + '" aria-label="حذف ' + esc(dayText(x.date)) + '">حذف</button></div>'; }).join('') +
      '<input class="dd-in" data-ddf-reason maxlength="300" placeholder="سبب المتابعة أو تعليمات (اختياري)" aria-label="سبب المتابعة أو تعليمات" value="' + esc(st.reason) + '">' +
      '<div class="dd-note">يظهر السبب للاستقبال عند الحجز.' + (st.dirty ? ' <b data-ddf-dirty>تُحفظ المواعيد مع «حفظ الملاحظات» أو «إنهاء الكشف».</b>' : '') + '</div>' +
      (st.past.length ? '<details class="ddf-past" data-ddf-past><summary>متابعات سابقة (' + st.past.length + ')</summary>' + st.past.map(line).join('') + '</details>' : '') + '</div>';
    function add(day) {
      if (!day) { toast('اختر التاريخ', 'error'); return; }
      if (day <= st.today) { toast('اختر يومًا بعد اليوم', 'error'); return; }
      if (st.items.concat(st.fixed.filter(function (x) { return x.status === 'booked'; })).some(function (x) { return x.date === day; })) { toast('هذا الموعد مضاف بالفعل', 'error'); return; }
      if (st.items.length >= 12) { toast('أقصى عدد لمواعيد المتابعة 12', 'error'); return; }
      st.items.push({ date: day }); st.pick = false; st.dirty = true; draw(st);
    }
    h.querySelectorAll('[data-ddf-after]').forEach(function (b) { b.onclick = function () { var x = AFTER[+b.getAttribute('data-ddf-after')]; add(after(st.today, x[0], x[1])); }; });
    h.querySelector('[data-ddf-date]').onclick = function () { st.pick = !st.pick; draw(st); if (st.pick) h.querySelector('[data-ddf-day]').focus(); };
    h.querySelector('[data-ddf-add]').onclick = function () { add(h.querySelector('[data-ddf-day]').value); };
    h.querySelectorAll('[data-ddf-del]').forEach(function (b) { b.onclick = function () { st.items.splice(+b.getAttribute('data-ddf-del'), 1); st.dirty = true; draw(st); }; });
    h.querySelector('[data-ddf-reason]').oninput = function () { st.reason = this.value; st.dirty = true; };
  }
  w.SSMPDDoctorFollowUps = {
    attach: function (host, id, f) { css(); var st = open[id] = { host: host }; load(st, f); draw(st); },
    // the sheet's own saves carry the dates when they were changed
    extend: function (action, p) {
      var st = p && open[p.appointment_id];
      if ((action !== 'note_save' && action !== 'done') || !st || !st.host.isConnected || !st.dirty) return p;
      st.sent = JSON.stringify([st.items, st.reason]);
      return Object.assign({}, p, { follow_ups: { items: st.items.map(function (x) { return x.id ? { id: x.id, date: x.date } : { date: x.date }; }), reason: st.reason.trim() } });
    },
    saved: function (p, r) {
      var st = p && p.follow_ups && open[p.appointment_id]; if (!st) return;
      if (!r || !r.follow_ups) { toast('لم تُحفظ مواعيد المتابعة. أعد المحاولة.', 'error'); return; }
      if (st.sent !== JSON.stringify([st.items, st.reason])) return;   // changed again while saving: still to be saved
      load(st, r.follow_ups); draw(st);
    },
    _after: after
  };
})(window, document);
