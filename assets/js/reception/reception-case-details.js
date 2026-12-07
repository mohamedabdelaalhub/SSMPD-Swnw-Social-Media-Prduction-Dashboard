/* «اسم الحالة» → تفاصيل الحجز (owner 2026-12-07, via main chat 7: «تفاصيل الحجز نقدر نفتحها من التحصيل… المفروض ادوس على اسم
   الحالة يطلع لي تفاصيلها»). Any element with data-case-open becomes a link that opens the EXISTING «تفاصيل الحجز» window
   (SSMPDReceptionSamePatient.details) for that case, with: patient, service, doctor, time, source, package + visit number, the
   invoice / paid / left, the referral, and who did each step and when.
   Where the links are:
     * «حساب الطبيب» (reception-doctor-payout.js) — every row of «التفاصيل»: data-case-invoice = the reception invoice id;
     * «التحصيل» in الخزينة اليومية (finance-cash.js) — the invoice cell: data-case-fin = the finance invoice id.
   Display only — reads that these roles already have: clinic_reception_workspaces, clinic_reception_snapshot (the day of the
   case, then the 14 days before it if not found) and clinic_reception_appointment_details. No write, no new server function. */
(function (w, d) {
  'use strict';
  var SOURCE = { unknown: 'غير معروف', whatsapp: 'واتساب', facebook: 'فيسبوك', instagram: 'إنستجرام', phone: 'تليفون', walk_in: 'حضور مباشر',
    website: 'الموقع', referral: 'ترشيح', doctor_referral: 'تحويل من دكتور', own_patient: 'مريض الدكتور نفسه', club: 'نادي', syndicate: 'نقابة' };
  var REF = { referral: 1, doctor_referral: 1 };
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function rpc(name, args) {
    var c = client(); if (!c) return Promise.reject(Error('الاتصال غير متاح'));
    return Promise.resolve(c.rpc(name, args)).then(function (r) { if (r && r.error) throw Error(r.error.message || 'تعذر التحميل'); return r ? r.data : null; });
  }
  function toast(m) { var T = w.SSMPDToast; if (T && typeof T.show === 'function') T.show(m, 'error'); }
  function money(v) { return Number(v || 0).toLocaleString('en-US', { minimumFractionDigits: 0, maximumFractionDigits: 2 }) + ' ج'; }
  function cairoDay(v) { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(v ? new Date(v) : new Date()); }
  function addDays(day, n) { var x = new Date(day + 'T12:00:00Z'); x.setUTCDate(x.getUTCDate() + n); return x.toISOString().slice(0, 10); }
  var wsPromise = null;
  function liveWorkspace(given) {
    if (given) return Promise.resolve(given);
    if (!wsPromise) wsPromise = rpc('clinic_reception_workspaces', {}).then(function (list) {
      var live = (Array.isArray(list) ? list : []).filter(function (x) { return x && x.mode === 'live'; })[0];
      if (!live) throw Error('مساحة الاستقبال مش متاحة'); return live.id; }).catch(function (e) { wsPromise = null; throw e; });
    return wsPromise;
  }
  function find(data, q) {
    var inv = (data.invoices || []).filter(function (i) {
      return (q.invoice && i.id === q.invoice) || (q.fin && i.finance_invoice_id === q.fin) || (q.no != null && String(i.invoice_no) === String(q.no));
    })[0];
    return inv || null;
  }
  function load(ws, q) {
    var day = cairoDay(q.at);
    return rpc('clinic_reception_snapshot', { p_workspace: ws, p_from: day, p_to: day }).then(function (s) {
      var inv = find(s || {}, q); if (inv) return { data: s, inv: inv };
      return rpc('clinic_reception_snapshot', { p_workspace: ws, p_from: addDays(day, -14), p_to: day }).then(function (s2) {
        var i2 = find(s2 || {}, q); if (!i2) throw Error('مش لاقي الحالة دي في الاستقبال'); return { data: s2, inv: i2 }; });
    });
  }
  function build(ws, got) {
    var s = got.data, inv = got.inv, by = function (list, id) { return (list || []).filter(function (x) { return x.id === id; })[0]; };
    var people = {}; (s.people || s.actors || []).forEach(function (p) { people[p.id] = p.name; });
    var name = function (id) { return id ? (people[id] || '') : ''; };
    var visit = by(s.visits, inv.visit_id) || {}, appt = visit.appointment_id ? by(s.appointments, visit.appointment_id) : null;
    var invs = (s.invoices || []).filter(function (i) { return visit.id ? i.visit_id === visit.id : i.id === inv.id; });
    var ids = {}; invs.forEach(function (i) { ids[i.id] = 1; });
    var allocs = (s.allocations || []).filter(function (a) { return ids[a.invoice_id]; });
    var pays = (s.payments || []).filter(function (p) { return allocs.some(function (a) { return a.payment_id === p.id; }); });
    var total = invs.reduce(function (t, i) { return t + Number(i.amount || 0); }, 0), left = invs.reduce(function (t, i) { return t + Number(i.due || 0); }, 0);
    var paid = allocs.length ? allocs.reduce(function (t, a) { return t + Number(a.amount || 0); }, 0) : Math.max(0, total - left);
    var orders = (s.orders || []).filter(function (o) { return o.visit_id === visit.id; });
    var pkg = appt && appt.package_id ? by(s.packages, appt.package_id) : null;
    var rx = invs.map(function (i) { return i.invoice_no != null ? 'RX-' + i.invoice_no : ''; }).filter(Boolean).join('، ');
    var extra = [
      ['الباكج', appt && appt.package_id ? ((pkg && (pkg.name || pkg.template_name)) || 'باكج') + (appt.package_visit_no ? ' · زيارة ' + appt.package_visit_no : '') : ''],
      ['الزيارة', visit.visit_no ? 'زيارة ' + visit.visit_no + (visit.status === 'open' ? ' · مفتوحة' : visit.closed_at ? ' · اتقفلت' : '') : ''],
      ['الفاتورة', (rx ? rx + ' · ' : '') + money(total)], ['المدفوع', money(paid)], ['الباقي', money(left)],
      ['الإحالة', appt && REF[appt.source] ? [SOURCE[appt.source], appt.source_evidence || appt.attribution || ''].filter(Boolean).join(' · ') : '']
    ];
    var steps = [];
    if (appt) {
      steps.push(['اتحجز', name(appt.created_by), appt.created_at]);
      if (appt.confirmed_at) steps.push(['اتأكد', name(appt.confirmed_by), appt.confirmed_at]);
      if (appt.discount_at) steps.push(['خصم' + (appt.discount_percent ? ' ' + appt.discount_percent + '%' : ''), name(appt.discount_by), appt.discount_at]);
    }
    if (visit.opened_at) steps.push(['وصل وفتح زيارة', name(visit.opened_by), visit.opened_at]);
    orders.forEach(function (o) { var n = (o.snapshot && o.snapshot.name) || ''; if (o.completed_at) steps.push(['اتنفذت' + (n ? ' — ' + n : ''), name(o.executed_by), o.completed_at]); });
    pays.forEach(function (p) { steps.push(['اتحصّل ' + money(p.amount) + (p.receipt_no ? ' · إيصال ' + p.receipt_no : ''), name(p.created_by), p.created_at]); });
    if (visit.closed_at) steps.push(['اتقفلت الزيارة', name(visit.closed_by), visit.closed_at]);
    steps.sort(function (a, b) { return new Date(a[2] || 0) - new Date(b[2] || 0); });
    var base = appt ? rpc('clinic_reception_appointment_details', { p_workspace: ws, p_id: appt.id }).catch(function () { return null; }) : Promise.resolve(null);
    return base.then(function (a) {
      var pat = by(s.patients, inv.patient_id || visit.patient_id) || {};
      a = a || {};
      return {
        patient: a.patient || pat.name, file_no: a.file_no || pat.file_no,
        service: a.service || (appt && appt.service_name) || (orders[0] && orders[0].snapshot && orders[0].snapshot.name) || inv.description,
        doctor: a.doctor || (appt && name(appt.provider_id)) || ((by(s.providers, (appt || orders[0] || {}).provider_id) || {}).name),
        starts_at: a.starts_at || (appt && appt.starts_at) || visit.opened_at, ends_at: a.ends_at || (appt && appt.ends_at),
        status: a.status || (appt && appt.status), confirmed: a.confirmed, source: a.source || (appt && appt.source),
        booked_by: a.booked_by, booked_at: a.booked_at, note: a.note, extra: extra, steps: steps
      };
    });
  }
  function open(q) {
    var SP = w.SSMPDReceptionSamePatient; if (!SP || !SP.details) return Promise.reject(Error('تفاصيل الحجز مش متاحة'));
    return liveWorkspace(q.workspace).then(function (ws) { return load(ws, q).then(function (got) { return build(ws, got); }); })
      .then(function (a) {
        var done = SP.details(a), all = d.querySelectorAll('.rx-sp-backdrop'), top = all[all.length - 1];
        if (top) top.classList.add('rx-case-top');   // above «حساب الطبيب» (.dp-backdrop 9100) and the finance windows
        return done;
      });
  }
  function link(attrs, text) { return '<button type="button" class="rx-case-link" data-case-open ' + attrs + ' title="افتح تفاصيل الحالة">' + text + '</button>'; }
  d.addEventListener('click', function (ev) {
    var b = ev.target && ev.target.closest && ev.target.closest('[data-case-open]'); if (!b) return;
    ev.preventDefault(); ev.stopPropagation(); if (b.disabled) return; b.disabled = true;
    open({ workspace: b.getAttribute('data-case-ws') || null, invoice: b.getAttribute('data-case-invoice') || null, fin: b.getAttribute('data-case-fin') || null,
      no: b.getAttribute('data-case-no') || null, at: b.getAttribute('data-case-at') || null })
      .catch(function (e) { toast((e && e.message) || 'تعذر فتح التفاصيل'); }).then(function () { b.disabled = false; });
  }, true);
  w.SSMPDCaseDetails = { open: open, link: link };
})(window, document);
