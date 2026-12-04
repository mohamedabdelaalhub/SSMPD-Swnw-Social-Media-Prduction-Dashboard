/* «ربط الليدز بالحجز» (owner 2026-11-29: «رقم الحجز الاخير بتاع الليد ده يظهر له اوتوماتيك، ما يقعدش يدور عليه عند الريسبشن»).
   In the lead file: card «آخر حجز» — booking number, service, doctor, day, time, status — from public.lead_latest_booking(p_lead)
   (same visibility as the leads list: the assigned customer service employee, reception, managers, the leads-archive grant).
   «عرض الحجز» (was «افتح الحجز»; renamed with the owner's clear-labels decision 2026-11-29) opens the reception bookings on that day with the booking open; shown only to a role that sees «reception_services».
   When the lead's «تم الحجز على سيستم المركز» came from a reception booking (no one pressed anything in the leads) a badge
   «اتسجّلت أوتوماتيك من حجز الاستقبال» sits next to the status. The manual status select and «احجز للمريض» stay as they are.
   2026-11-30 (owner: the lead becomes the booking, not the other way round): only bookings made FROM the lead are linked; the
   status form's booking number is filled from the linked booking.
   Hook: SSMPDLeadLatestBooking.mount(modalEl, lead, {close}) from render-leads.js. All digits are Western (0-9). */
(function (w) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function dayText(d) {
    var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(d || ''));
    if (!m) return d || '—';
    return new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])).toLocaleDateString('ar-EG-u-nu-latn', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });
  }
  function timeText(t) {
    var m = /^(\d{2}):(\d{2})$/.exec(String(t || ''));
    if (!m) return t || '—';
    var h = +m[1];
    return (h % 12 || 12) + ':' + m[2] + (h < 12 ? ' ص' : ' م');
  }
  function canOpen() {
    var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin;
    return !!(a && w.SSMPDRoles && w.SSMPDRoles.canSeeTab(a, 'reception_services') && w.SSMPDReception && typeof w.SSMPDReception.openAppointment === 'function');
  }
  function row(label, value) { return '<div class="ld-lb-row"><span>' + label + '</span><b>' + esc(value) + '</b></div>'; }
  function draw(box, b, lead, opts) {
    if (!b || !b.found) {
      box.innerHTML = '<h4>آخر حجز</h4><p class="ld-lb-empty">لا يوجد حجز مرتبط بهذا العميل حتى الآن. للحجز استخدم «احجز للمريض» من ملف العميل، فيصل الحجز إلى الاستقبال مرتبطًا بالعميل ويظهر هنا تلقائيًا.</p>';
      return;
    }
    box.innerHTML = '<h4>آخر حجز</h4>' +
      '<div class="ld-lb-grid">' + row('رقم الحجز', b.number) + row('الخدمة', b.service || '—') + row('الدكتور', b.doctor || '—') +
      row('اليوم', dayText(b.day)) + row('الساعة', timeText(b.time)) +
      '<div class="ld-lb-row"><span>الحالة</span><b class="ld-lb-st st-' + esc(b.status) + '">' + esc(b.status_label || b.status) + '</b></div></div>' +
      (b.linked ? '<span class="ld-lb-tag" data-ld-lb-how>' + (b.auto ? 'تم الربط تلقائيًا — نفس ملف المريض' : 'تم الحجز من ملف العميل') + '</span>' : '') +
      '<div class="ld-lb-grid" data-ld-lb-money hidden></div>' +
      (canOpen() ? '<button type="button" class="btn btn-primary sm" data-ld-lb-open>عرض الحجز</button>' : '');
    var btn = box.querySelector('[data-ld-lb-open]');
    if (btn) btn.onclick = async function () {
      btn.disabled = true;
      try {
        await w.SSMPDReception.openAppointment(b.appointment_id, b.day);
        if (opts && typeof opts.close === 'function') opts.close();
      } catch (err) {
        if (w.SSMPDToast) w.SSMPDToast.show(err.message || 'مش قادر أفتح الحجز', 'error');
      } finally { btn.disabled = false; }
    };
  }
  // the booking number / date the status form asks for: filled from the linked booking — the employee never looks it up (2026-11-30)
  function fillRef(modal, b) {
    if (!b || !b.found || !b.linked) return;
    var ref = modal.querySelector('#lm-booking'), day = modal.querySelector('#lm-booking-date');
    if (ref && !ref.value) ref.value = b.number || '';
    if (day && !day.value && b.day) day.value = b.day;
  }
  function badge(modal, b, lead) {
    var old = modal.querySelector('[data-ld-lb-auto]');
    if (old) old.remove();
    if (!b || !b.found || !b.auto || !b.linked || lead.current_status !== 'booked_on_system') return;
    var sel = modal.querySelector('#lm-status');
    if (!sel || !sel.parentNode) return;
    var s = document.createElement('span');
    s.className = 'ld-lb-auto';
    s.setAttribute('data-ld-lb-auto', '');
    s.textContent = 'اتسجّلت أوتوماتيك من حجز الاستقبال';
    sel.parentNode.appendChild(s);
  }
  // «إجمالي المحصّل من العميل» (2026-11-29): what reception collected from this lead's visits — public.lead_collected; no doctor / net figures
  async function money(box, client, lead) {
    var holder = box.querySelector('[data-ld-lb-money]');
    if (!holder) return;
    var r = await client.rpc('lead_collected', { p_lead: lead.id });
    if (!box.isConnected || r.error || !r.data) return;
    // «فصل الأرقام المالية» (2026-12-01): a role outside the money roles gets the visit count only (money_hidden)
    if (r.data.money_hidden || r.data.collected == null) {
      holder.innerHTML = row('عدد الزيارات', String(r.data.visits || 0));
    } else {
      var amount = Number(r.data.collected || 0).toLocaleString('en-US', { maximumFractionDigits: 2 });
      holder.innerHTML = row('إجمالي المحصّل من العميل', amount + ' ج.م') + row('عدد الزيارات', String(r.data.visits || 0)) +
        row('تاريخ آخر تحصيل', r.data.last_collected_at || '—');
    }
    holder.hidden = false;
  }
  async function mount(modal, lead, opts) {
    if (!modal || !lead || !lead.id) return null;
    var client = w.SSMPDDb && w.SSMPDDb.client;
    if (!client || !client.rpc) return null;
    var old = modal.querySelector('[data-ld-last-booking]');
    if (old) old.remove();
    var box = document.createElement('section');
    box.className = 'ld-lb';
    box.setAttribute('data-ld-last-booking', '');
    box.innerHTML = '<h4>آخر حجز</h4><p class="ld-lb-empty">جاري التحميل…</p>';
    var anchor = modal.querySelector('#lm-status-err');
    if (anchor && anchor.parentNode) anchor.parentNode.insertBefore(box, anchor.nextSibling); else modal.appendChild(box);
    var res = await client.rpc('lead_latest_booking', { p_lead: lead.id });
    if (!box.isConnected) return null;
    if (res.error) {
      // before the migration is applied, or no permission: say it plainly, nothing else changes
      box.innerHTML = '<h4>آخر حجز</h4><p class="ld-lb-empty">آخر حجز مش متاح دلوقتي.</p>';
      return null;
    }
    draw(box, res.data, lead, opts);
    badge(modal, res.data, lead);
    fillRef(modal, res.data);
    if (res.data && res.data.found) money(box, client, lead);
    return res.data;
  }
  w.SSMPDLeadLatestBooking = { mount: mount, _dayText: dayText, _timeText: timeText };
})(window);
