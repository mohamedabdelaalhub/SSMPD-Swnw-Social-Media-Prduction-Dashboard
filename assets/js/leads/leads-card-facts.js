/* Lead cards say what happened (owner 2026-12-04 «ليه كل الحالات دي مش واضح حصل فيها ايه» → mockup
   docs/ui-references/mockups/lead-card-last-action.html → «موافق على شكل كارت الليد»).
   Every lead card / row that has a «فتح» button ([data-open="<lead id>"]) in «إدارة الليدز والتواصل» gets, from
   public.lead_card_facts (20261205340000, one call per screen):
     - «آخر محاولة: <نتيجة> — <ملاحظة قصيرة> · <امتى> · <مين>»  — or a red «⚠ محدش كلمه لسه — وصل من …» when nobody called yet;
     - chips: «المسؤول: …» (or «مش متوزّع»), «N محاولات», «وصل من …», and the follow-up: orange «⏰ المتابعة فاتت …» / teal «المتابعة: …»;
     - the card's top colour: red = nobody called (open lead), orange = follow-up passed, teal = on time.
   System lines («حجز: …», «حجز تلقائي…», «الاستقبال اتصل…», «تمت الخدمة…», messenger summaries) are not attempts (server side).
   Only ADDS lines; nothing moved or removed; «فتح» unchanged. Closed leads get the last-attempt line only (no red / overdue). */
(function (w, d) {
  'use strict';
  if (w.SSMPDLeadCardFacts) return;
  var RESULT = { answered: 'رد', no_answer: 'مردش', busy: 'مشغول', call_back_later: 'يتكلم بعدين', other: 'تاني' };
  var CLOSED = { service_done: 1, rejected: 1, no_response: 1, invalid_number: 1 };
  var DAY = 86400000;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function cairoDay(t) { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(t); }
  function dayDiff(a, b) { return Math.round((Date.parse(cairoDay(a) + 'T00:00:00Z') - Date.parse(cairoDay(b) + 'T00:00:00Z')) / DAY); }
  function clock(t) { return t.toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' }); }
  function when(iso, now) {
    var t = new Date(iso); if (isNaN(t)) return '';
    var n = dayDiff(now, t);
    if (n === 0) return 'النهارده ' + clock(t);
    if (n === 1) return 'امبارح ' + clock(t);
    if (n < 7) return 'من ' + n + ' أيام';
    return t.toLocaleDateString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', day: 'numeric', month: 'short' });
  }
  function age(iso, now) {
    var t = new Date(iso); if (isNaN(t)) return '';
    var h = Math.floor((now - t) / 3600000);
    if (h < 1) return 'وصل من شوية';
    if (h < 24) return 'وصل من ' + h + (h <= 10 ? ' ساعات' : ' ساعة');
    var dd = Math.floor(h / 24);
    return 'وصل ' + (dd === 1 ? 'من يوم' : dd === 2 ? 'من يومين' : 'من ' + dd + (dd <= 10 ? ' أيام' : ' يوم'));
  }
  function dueChip(dateStr, now) {
    if (!dateStr) return '';
    var due = new Date(dateStr + 'T12:00:00Z'), n = dayDiff(due, now);
    if (n < 0) return '<span class="lcf-due" data-lcf-due="late">⏰ المتابعة فاتت ' + (n === -1 ? 'من يوم' : n === -2 ? 'من يومين' : 'من ' + (-n) + ' أيام') + '</span>';
    return '<span class="lcf-ok" data-lcf-due="ok">المتابعة: ' + (n === 0 ? 'النهارده' : n === 1 ? 'بكرة' : due.toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'short' })) + '</span>';
  }
  function html(f, now) {
    var open = !CLOSED[f.status], last;
    if (!f.attempts) last = open ? '<p class="lcf-never" data-lcf-never>⚠ محدش كلمه لسه — ' + esc(age(f.received_at, now)) + '</p>' : '';
    else last = '<p class="lcf-last" data-lcf-last>آخر محاولة: <em>' + esc(RESULT[f.last_result] || 'محاولة') + (f.last_note ? ' — ' + esc(f.last_note) : '') + '</em> · ' + esc(when(f.last_at, now)) + (f.last_by ? ' · ' + esc(f.last_by) : '') + '</p>';
    var chips = '<span>المسؤول: ' + esc(f.assigned_name || 'مش متوزّع') + '</span><span data-lcf-n>' + f.attempts + ' محاولات</span><span>' + esc(age(f.received_at, now)) + '</span>' + (open ? dueChip(f.next_follow_up, now) : '');
    return last + '<div class="lcf-meta" data-lcf-meta>' + chips + '</div>';
  }
  function tone(f, now) {
    if (CLOSED[f.status]) return null;
    if (!f.attempts) return 'bad';
    if (f.next_follow_up && dayDiff(new Date(f.next_follow_up + 'T12:00:00Z'), now) < 0) return 'wait';
    if (f.next_follow_up) return 'ok';
    return null;
  }
  function holders(root) {
    var out = {};
    root.querySelectorAll('[data-open]').forEach(function (b) {
      var id = b.getAttribute('data-open'); if (!/^[0-9a-f-]{36}$/i.test(id)) return;
      var host = b.closest('.ac-card') || b.closest('tr'); if (!host || host.querySelector('[data-lcf]')) return;
      (out[id] = out[id] || []).push(host);
    });
    return out;
  }
  function paint(map, facts, now) {
    facts.forEach(function (f) {
      (map[f.id] || []).forEach(function (host) {
        if (host.querySelector('[data-lcf]')) return;
        var box = d.createElement('div'); box.className = 'lcf'; box.setAttribute('data-lcf', f.id); box.innerHTML = html(f, now);
        if (host.tagName === 'TR') { var td = host.firstElementChild; if (td) td.appendChild(box); }
        else { var act = host.querySelector('[data-ac-act]'); host.insertBefore(box, act || null); }
        var t = tone(f, now); if (t) { host.setAttribute('data-tone', t); host.setAttribute('data-lcf-tone', t); }
        // the old «معاد متابعة —» field shows the real date when there is one
        if (f.next_follow_up) host.querySelectorAll('.ac-kv > div').forEach(function (kv) { var s = kv.querySelector('small'), b = kv.querySelector('b'); if (s && b && /معاد متابعة/.test(s.textContent) && b.textContent.trim() === '—') b.textContent = f.next_follow_up; });
      });
    });
  }
  var busy = false, timer = null;
  function run(root, now) {
    if (!root) return Promise.resolve(); now = now || new Date();
    var db = w.SSMPDDb && w.SSMPDDb.client; if (!db || !db.rpc || busy) return Promise.resolve();
    var map = holders(root), ids = Object.keys(map).slice(0, 200); if (!ids.length) return Promise.resolve();
    busy = true;
    return Promise.resolve(db.rpc('lead_card_facts', { p_ids: ids })).then(function (r) {
      busy = false; if (r && !r.error && Array.isArray(r.data)) paint(map, r.data, now);
    }, function () { busy = false; });
  }
  // only inside «إدارة الليدز والتواصل» (render-leads.js → #ld-sub-view); other screens use data-open for other things
  function scope() { return d.getElementById('ld-sub-view'); }
  if (w.MutationObserver) new MutationObserver(function (ms) {
    for (var i = 0; i < ms.length; i++) { var n = ms[i].target; if (n && n.closest && n.closest('[data-lcf]')) continue;
      clearTimeout(timer); timer = setTimeout(function () { var sc = scope(); if (sc) run(sc); }, 150); return; }
  }).observe(d.documentElement, { childList: true, subtree: true });
  w.SSMPDLeadCardFacts = { run: run, _t: { html: html, tone: tone, age: age, when: when, dueChip: dueChip } };
})(window, document);
