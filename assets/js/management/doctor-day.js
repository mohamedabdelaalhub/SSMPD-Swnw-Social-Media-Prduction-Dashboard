/* «عيادتي اليوم» — the signed-in doctor's day as cards (owner 2026-12-21: «ابني الشكل الأول الكروت»;
   mockup docs/ui-references/mockups/2026-12-21-doctor-day/, v1). Lazy-loaded by render-reports.js when a doctor opens «حالاتي اليوم».
   Talks only to public.doctor_day (list / patient / note_save / note_addendum / call / start / done) and patient_allergy_state — own appointments of today only, no prices,
   no phones. Prescription / lab / radiology reuse the archive forms (SSMPDRenderPatients.clinicalForms); the diagnosis uses the shared ICD-11 picker (SSMPDIcd11). ✕ / back on every screen. */
(function (w, d) {
  'use strict';
  if (w.SSMPDDoctorDay) return;
  var S = { root: null, data: null, timer: null, busy: {}, onBack: null };
  var LABEL = { booked: 'محجوز', waiting: 'في الانتظار', called: 'تم النداء', on_hold: 'انتظار تحليل/إجراء', in_visit: 'معي الآن', done: 'انتهى', no_show: 'لم يحضر' };
  // ICD-11 picker wording in فصحى on this screen (owner 2026-12-21); the archive forms keep their own wording
  var ICD_TX = { linked: '✓ مربوط بالكود', change: 'تغيير', none: 'لا يوجد كود مطابق — يمكنك متابعة الكتابة الحرة.',
    free: '✎ استخدم «{q}» كما هو، بدون كود', source: 'المصدر: ICD-11، منظمة الصحة العالمية — نسخة ', close: 'إغلاق الاقتراحات',
    loading: 'جارٍ تحميل قائمة الأكواد…', unavailable: 'قائمة الأكواد غير متاحة الآن — اكتب التشخيص كتابة حرة.' };
  var CHIP = { booked: 'mu', waiting: 'w', called: 'w', on_hold: 'w', in_visit: 'm', done: 'd', no_show: 'mu' };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(m, k) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m, k || 'success'); }
  function errText(e) { return (e && (e.message || e.details)) || 'حدثت مشكلة، حاول مرة أخرى'; }
  function rpc(action, payload) {
    var c = w.SSMPDDb && w.SSMPDDb.client;
    if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    var F = w.SSMPDDoctorFollowUps, C = w.SSMPDDoctorCare, p; try { p = F ? F.extend(action, payload) : payload; if (C) p = C.extend(action, p); } catch (e) { return Promise.reject(e); }   // «مواعيد المتابعة» and the plans leave with the sheet's own saves
    return Promise.resolve(c.rpc('doctor_day', { p_action: action, p_payload: p || {} })).then(function (r) { if (r && r.error) throw r.error; if (F) F.saved(p, r.data); if (C) C.saved(p, r.data); return r.data; });
  }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  // Arabic number agreement (owner 2026-12-21, فصحى): 0–1 دقيقة واحدة، 2 دقيقتين، 3–10 دقائق، 11+ دقيقة.
  function minutes(n) {
    n = Math.max(0, Math.round(Number(n) || 0));
    if (n <= 1) return 'دقيقة واحدة';
    if (n === 2) return 'دقيقتين';
    if (n <= 10) return n + ' دقائق';
    return n + ' دقيقة';
  }
  function todayText(day) {
    try { var dt = day ? new Date(day + 'T12:00:00') : new Date(); return dt.toLocaleDateString('ar-EG-u-nu-latn', { weekday: 'long', year: 'numeric', month: '2-digit', day: '2-digit' }); }
    catch (e) { return day || ''; }
  }

  function css() {
    if (d.getElementById('dd-style')) return;
    var s = d.createElement('style'); s.id = 'dd-style';
    s.textContent =
      '.dd{max-width:1100px;margin:0 auto;padding:4px 2px 24px;color:var(--c-dark,#16212E);font-family:"Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif}' +
      '.dd-top{display:flex;align-items:flex-start;justify-content:space-between;gap:10px;flex-wrap:wrap;margin-bottom:12px}' +
      '.dd-top h2{margin:0;font-size:20px}.dd-sub{color:var(--c-muted,#5b6577);font-size:13px;margin-top:2px}' +
      '.dd-acts{display:flex;gap:8px;align-items:center}' +
      '.dd-b{display:inline-flex;align-items:center;justify-content:center;gap:6px;min-height:44px;border:1px solid #D5DEEE;background:#fff;border-radius:12px;padding:8px 14px;font:inherit;font-size:14px;font-weight:700;color:var(--c-primary,#0F369D);cursor:pointer;white-space:nowrap}' +
      '.dd-b[hidden]{display:none}.dd-b:disabled{opacity:.55;cursor:default}.dd-b.pri{background:var(--c-primary,#0F369D);border-color:var(--c-primary,#0F369D);color:#fff}' +
      '.dd-b.al{background:var(--c-alert,#F15A22);border-color:var(--c-alert,#F15A22);color:#fff}.dd-b.ok{background:var(--c-positive,#00B0BD);border-color:var(--c-positive,#00B0BD);color:#fff}' +
      '.dd-cnt{display:grid;grid-template-columns:repeat(4,1fr);gap:8px;margin-bottom:6px;max-width:640px}' +
      '.dd-cnt div{background:#fff;border:1px solid #D5DEEE;border-radius:14px;padding:10px 6px;text-align:center}.dd-cnt b{display:block;font-size:22px}.dd-cnt span{font-size:12.5px;color:var(--c-muted,#5b6577)}' +
      '.dd-cnt .w b{color:var(--c-alert,#F15A22)}.dd-cnt .m b{color:var(--c-primary,#0F369D)}.dd-cnt .d b{color:var(--c-positive,#00B0BD)}' +
      '.dd-sec{font-size:13.5px;font-weight:700;margin:16px 0 8px;color:var(--c-muted,#5b6577)}' +
      '.dd-card{background:#fff;border:1px solid #D5DEEE;border-radius:16px;padding:12px;margin-bottom:10px;display:flex;gap:12px;align-items:center;cursor:pointer}' +
      '.dd-card.now{border:2px solid var(--c-primary,#0F369D);background:#F3F6FD}' +
      '.dd-tm{font-weight:700;font-size:15px;min-width:52px;text-align:center;direction:ltr}.dd-inf{flex:1;min-width:0}' +
      'body.dd-open .modal-backdrop{z-index:9995}' +   /* the archive forms (روشتة / تحاليل / أشعة) open above the sheet */
      '.dd-icd{display:inline-block;direction:ltr;font-size:12px;font-weight:700;color:#0F369D;background:#EEF3FC;border-radius:6px;padding:0 6px;margin-inline-start:4px}' +
      '.dd-nm{font-weight:700;font-size:15px}.dd-fno{color:var(--c-muted,#5b6577);font-weight:400;white-space:nowrap}.dd-sv{font-size:13px;color:var(--c-muted,#5b6577);margin-top:2px}' +
      '.dd-chips{display:flex;gap:6px;margin-top:6px;flex-wrap:wrap}' +
      '.dd-c{display:inline-block;border-radius:999px;padding:3px 10px;font-size:12px;font-weight:700;white-space:nowrap}' +
      '.dd-c.w{background:#FFF1EA;color:#B4400F}.dd-c.m{background:#EEF2FB;color:var(--c-primary,#0F369D)}.dd-c.d{background:var(--c-positive-tint,#E0F6F8);color:#00727B}.dd-c.mu{background:#F0F2F6;color:var(--c-muted,#5b6577)}' +
      '.dd-c.ok{background:var(--c-positive-tint,#E0F6F8);color:#00727B}.dd-c.no{background:#F0F2F6;color:var(--c-muted,#5b6577)}' +
      '.dd-empty{background:#fff;border:1px dashed #D5DEEE;border-radius:14px;padding:16px;text-align:center;color:var(--c-muted,#5b6577);font-size:14px}' +
      '.dd-shade{position:fixed;inset:0;background:rgba(22,33,46,.45);z-index:9990;display:flex;align-items:flex-end;justify-content:center}' +
      '.dd-sheet{background:#fff;width:100%;max-width:560px;max-height:92vh;overflow:auto;border-radius:20px 20px 0 0;padding:10px 16px 20px;box-shadow:0 -8px 30px rgba(0,0,0,.18)}' +
      '@media(max-width:640px){.dd-acts{display:grid;grid-template-columns:1fr 1fr;gap:8px;width:100%}.dd-cnt{max-width:none}.dd-card{flex-wrap:wrap}.dd-inf{flex:1 1 0;min-width:0}.dd-card>.dd-b{flex:1 0 100%}}@media(min-width:900px){.dd-shade{align-items:center}.dd-sheet{border-radius:18px;max-height:88vh}}' +
      '.dd-grab{width:42px;height:5px;border-radius:9px;background:#D5DBE6;margin:0 auto 10px}' +
      '.dd-row{display:flex;justify-content:space-between;align-items:flex-start;gap:10px}' +
      '.dd-x{width:40px;height:40px;border-radius:50%;border:1px solid #D5DEEE;display:grid;place-items:center;font-size:17px;background:#fff;cursor:pointer;flex:none;font-family:inherit;color:#16212E}' +
      '.dd-box{border:1px solid #D5DEEE;border-radius:14px;padding:10px 12px;margin-top:10px}.dd-box h3{font-size:14px;margin:0 0 6px}' +
      '.dd-box ul{margin:0;padding-inline-start:18px;font-size:13.5px;line-height:1.8}' +
      '.dd-flag{border-radius:12px;padding:8px 12px;font-size:13.5px;font-weight:700;margin-top:10px;background:#FDECE9;color:var(--c-negative,#D0402A)}.dd-flag.c{background:#FFF6E5;color:#8A5A00}.dd-flag.ok{background:var(--c-positive-tint,#E0F6F8);color:#00727B}' +
      '.dd-refused{margin-top:14px;font-size:14px;line-height:1.7}.dd-refused b{color:#B8410F}.dd-refused p{margin:2px 0 0}' +
      '.dd-past{border-top:1px solid #E3E9F4;padding:8px 0;font-size:13.5px;line-height:1.8}.dd-past p{margin:2px 0;white-space:pre-wrap;overflow-wrap:anywhere}.dd-past .dd-adn{border-inline-start:3px solid #BFCBE3;padding-inline-start:8px}.dd-adn small{display:block;color:#5b6577}.dd-past .dd-acts{margin-top:8px}' +
      '.dd-tiles{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin-top:6px}' +
      '.dd-tile{background:#F6F8FC;border:1px solid #D5DEEE;border-radius:12px;padding:7px;text-align:center}.dd-tile small{display:block;color:#5b6577;font-size:11px}.dd-tile b{display:block;font-size:16px;color:var(--c-primary,#0F369D)}.dd-tile em{font-style:normal;font-size:11px;color:#5b6577}' +
      '.dd-tile.wn{background:#FFF6E5;border-color:#F0C36A}.dd-tile.wn b,.dd-tile.wn em{color:#8A5A00}' +
      '.dd-lbl{display:block;font-size:12.5px;color:#5b6577;font-weight:700;margin:8px 0 4px}' +
      '.dd-ta,.dd-in{width:100%;box-sizing:border-box;border:1px solid #BFCBE3;border-radius:12px;padding:9px 10px;font:inherit;font-size:14px;background:#fff;color:#16212E}.dd-ta{min-height:70px;resize:vertical}' +
      '.dd-grid2{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:12px}.dd-grid2 .full{grid-column:1/-1}' +
      '.dd-note{font-size:12px;color:#5b6577;margin-top:8px;line-height:1.7}.dd-load{padding:24px;text-align:center;color:#5b6577}' +
      '.dd-dlg{background:#fff;border-radius:18px;padding:16px;width:min(440px,92vw);margin:auto;align-self:center}';
    d.head.appendChild(s);
  }

  // ------------------------------------------------------------------ list
  function card(r, firstWaiting) {
    var arrived = ['waiting', 'called', 'on_hold', 'in_visit'].indexOf(r.state) !== -1, act = '';
    if (r.state === 'waiting') act = '<button type="button" class="dd-b' + (firstWaiting ? ' al' : '') + '" data-dd-act="call" data-id="' + esc(r.appointment_id) + '">📢 نادِ المريض</button>';
    else if (r.state === 'called' || r.state === 'on_hold') act = '<button type="button" class="dd-b pri" data-dd-act="start" data-id="' + esc(r.appointment_id) + '">▶ ابدأ الكشف</button>';
    else if (r.state === 'in_visit') act = '<button type="button" class="dd-b ok" data-dd-act="done" data-id="' + esc(r.appointment_id) + '">✓ إنهاء الكشف</button>';
    return '<div class="dd-card' + (r.state === 'in_visit' ? ' now' : '') + '" data-dd-card="' + esc(r.appointment_id) + '" role="button" tabindex="0">' +
      '<div class="dd-tm">' + esc(r.time) + '</div><div class="dd-inf"><div class="dd-nm">' + esc(r.patient) + ' <span class="dd-fno">· ' + esc(r.file_no) + '</span></div>' +
      '<div class="dd-sv">' + esc(r.service || '') + (r.wait_min != null ? ' · ينتظر منذ ' + esc(minutes(r.wait_min)) : '') + '</div>' +
      '<div class="dd-chips"><span class="dd-c ' + (CHIP[r.state] || 'mu') + '">' + esc(LABEL[r.state] || r.state) + '</span>' +
      (arrived ? '<span class="dd-c ' + (r.triage === 'recorded' ? 'ok' : 'no') + '" data-dd-triage>' + (r.triage === 'recorded' ? 'تم الفحص ✓' : 'لم يُفحص بعد') + '</span>' : '') +
      '<span class="dd-c ' + (r.paid ? 'ok' : 'no') + '" data-dd-paid>' + (r.paid ? 'تم التحصيل ✓' : 'لم يُحصَّل') + '</span></div></div>' + act + '</div>';
  }
  function listHtml(v) {
    var rows = (v && v.rows) || [], t = (v && v.totals) || {}, g = { in_visit: [], waiting: [], booked: [], done: [] }, fw = true;
    rows.forEach(function (r) {
      var k = r.state === 'in_visit' ? 'in_visit' : (r.state === 'waiting' || r.state === 'called' || r.state === 'on_hold') ? 'waiting' : r.state === 'booked' ? 'booked' : 'done';
      g[k].push(r);
    });
    function sec(title, arr, empty) {
      return '<div class="dd-sec">' + title + '</div>' + (arr.length ? arr.map(function (r) { var h = card(r, fw && r.state === 'waiting'); if (r.state === 'waiting') fw = false; return h; }).join('') : '<div class="dd-empty">' + empty + '</div>');
    }
    var body = v && v.linked === false
      ? '<div class="dd-empty" data-dd-unlinked>حسابك غير مربوط باسمك كطبيب في الاستقبال بعد. تواصل مع الإدارة لربطه من «الموارد البشرية» (كود الطبيب)، وبعدها ستظهر حالاتك هنا.</div>'
      : '<div class="dd-cnt"><div><b>' + (t.booked || 0) + '</b><span>محجوز</span></div><div class="w"><b>' + (t.waiting || 0) + '</b><span>في الانتظار</span></div>' +
        '<div class="m"><b>' + (t.in_visit || 0) + '</b><span>معي الآن</span></div><div class="d"><b>' + (t.done || 0) + '</b><span>انتهى</span></div></div>' +
        sec('معي الآن', g.in_visit, 'لا يوجد مريض معك الآن') + sec('في الانتظار (بالترتيب)', g.waiting, 'لا يوجد أحد في الانتظار') +
        sec('محجوز ولم يصل', g.booked, 'لا توجد حجوزات أخرى اليوم') + sec('انتهى اليوم', g.done, 'لم ينتهِ أحد بعد');
    return '<div class="dd" data-dd><div class="dd-top"><div><h2>عيادتي اليوم</h2><div class="dd-sub">' + esc(v && v.doctor ? v.doctor + ' · ' : '') + esc(todayText(v && v.day)) + '</div></div>' +
      '<div class="dd-acts"><button type="button" class="dd-b" data-dd-refresh>⟳ تحديث</button>' +
      (S.onBack ? '<button type="button" class="dd-b" data-dd-back aria-label="العودة إلى كل التقارير">→ كل التقارير</button>' : '') + '</div></div>' + body + '</div>';
  }
  function paint() { if (S.root) { S.root.innerHTML = listHtml(S.data); wire(); } }
  function load() {
    return rpc('list').then(function (v) { S.data = v || {}; paint(); }).catch(function (e) {
      if (S.root) S.root.innerHTML = '<div class="dd"><div class="dd-empty" role="alert">' + esc(errText(e)) + '</div></div>';
    });
  }
  function rowOf(id) { return ((S.data && S.data.rows) || []).filter(function (r) { return r.appointment_id === id; })[0]; }

  // onRefused(v): the sheet's «إنهاء الكشف». The server saved what was written and refused only the end of the visit (v.ended === false, v.reason)
  function act(kind, id, extra, onRefused) {
    if (S.busy[id]) return Promise.resolve();
    S.busy[id] = true;
    return rpc(kind, Object.assign({ appointment_id: id, token: uuid() }, extra || {}, onRefused ? { keep: true } : {})).then(function (v) {
      if (v && v.ended === false) throw { message: v.reason, refused: v };
      // «إنهاء الكشف» with a note: the server saves both together; an older server ends the visit only, so the note is then saved on its own
      return kind === 'done' && extra && (extra.note || extra.diagnosis) && !(v && v.note_saved) ? rpc('note_save', Object.assign({ appointment_id: id }, extra)) : v;
    }).then(function () {
      toast(kind === 'call' ? 'تم نداء المريض على شاشة الانتظار' : kind === 'start' ? 'بدأ الكشف' : 'انتهى الكشف وتم إبلاغ الاستقبال');
      return load().then(function () { return true; });
    }).catch(function (e) {
      var m = errText(e), no = onRefused && e && e.refused;
      if (kind === 'done' && /مستلزم/.test(m) && !(extra && extra.missing_ack)) {
        return confirmBox('يوجد مستلزم ناقص على الزيارة', (no ? keptText(no) : '') + m + ' — إذا كنت متأكدًا من انتهاء الكشف، سيرى الاستقبال هذا التنبيه على الزيارة.', 'نعم، إنهاء الكشف').then(function (ok) {
          S.busy[id] = false; if (ok) return act('done', id, Object.assign({}, extra, { missing_ack: true }), onRefused); if (no) onRefused(no);
        });
      }
      if (no) onRefused(no); else toast(m, 'error');
    }).then(function (ok) { S.busy[id] = false; return ok === true; });   // true only when the server confirmed it
  }
  // the end of the visit was refused and the text is saved (owner 2026-12-25): said in the sheet, beside the button, until it is pressed again
  function keptText(v) { return v.follow_ups || v.care ? 'حُفظ ما كتبته. ' : v.note_saved ? 'حُفظت ملاحظاتك. ' : ''; }
  function refusedHtml(v) {
    var service = !v.closed && /نفذ الخدمات/.test(v.reason || '');
    return '<div class="dd-refused" role="alert" data-dd-refused><b>' + keptText(v) + 'لم يُنهَ الكشف' + (v.closed ? ' لأن الزيارة أُنهيت من قبل.' : service ? ' لأن الخدمة لم تُنفَّذ بعد.' : '.') + '</b>' +
      (v.closed ? '' : '<p>' + (v.reason ? 'السبب: ' + esc(v.reason) + (/[.!؟]$/.test(v.reason) ? '' : '.') : 'حدث عطل مؤقت.') + ' ' + (service ? 'بعد تنفيذ الخدمة' : 'بعد حل السبب') + ' اضغط «إنهاء الكشف» مرة أخرى.</p>') + '</div>';
  }
  // backLabel: the second button is an answer of its own ('no'), and ✕ / Esc / a click outside stay «false» = nothing chosen
  function confirmBox(title, text, okLabel, backLabel) {
    return new Promise(function (resolve) {
      var sh = d.createElement('div'); sh.className = 'dd-shade'; sh.setAttribute('data-dd-confirm', '');
      sh.innerHTML = '<div class="dd-dlg" role="dialog" aria-modal="true"><div class="dd-row"><b style="font-size:16px">' + esc(title) + '</b><button type="button" class="dd-x" data-dd-x aria-label="إغلاق">✕</button></div>' +
        '<p class="dd-note" style="font-size:14px;color:#16212E">' + esc(text) + '</p><div class="dd-grid2"><button type="button" class="dd-b ok" data-dd-yes>' + esc(okLabel) + '</button><button type="button" class="dd-b" data-dd-no>' + esc(backLabel || 'رجوع') + '</button></div></div>';
      d.body.appendChild(sh);
      function done(v) { sh.remove(); d.removeEventListener('keydown', onKey); resolve(v); }
      function onKey(e) { if (e.key === 'Escape') done(false); }
      d.addEventListener('keydown', onKey);
      sh.querySelector('[data-dd-yes]').onclick = function () { done(true); };
      sh.querySelector('[data-dd-no]').onclick = function () { done(backLabel ? 'no' : false); };
      sh.querySelector('[data-dd-x]').onclick = function () { done(false); };
      sh.onclick = function (e) { if (e.target === sh) done(false); };
    });
  }
  function wire() {
    var root = S.root; if (!root) return;
    var rf = root.querySelector('[data-dd-refresh]'); if (rf) rf.onclick = function () { load(); };
    var bk = root.querySelector('[data-dd-back]'); if (bk) bk.onclick = function () { stop(); if (S.onBack) S.onBack(); };
    root.querySelectorAll('[data-dd-act]').forEach(function (b) {
      b.onclick = function (e) {
        e.stopPropagation();
        var k = b.getAttribute('data-dd-act'), id = b.getAttribute('data-id');
        if (k === 'done') { confirmBox('إنهاء الكشف', 'سيتم إبلاغ الاستقبال بأن الزيارة جاهزة للتحصيل والإغلاق.', '✓ إنهاء الكشف').then(function (ok) { if (ok) act('done', id); }); return; }
        b.disabled = true; act(k, id).then(function () { b.disabled = false; });
      };
    });
    root.querySelectorAll('[data-dd-card]').forEach(function (c) {
      c.onclick = function () { openSheet(c.getAttribute('data-dd-card')); };
      c.onkeydown = function (e) { if (e.key === 'Enter') openSheet(c.getAttribute('data-dd-card')); };
    });
  }

  // ------------------------------------------------------------------ patient sheet
  function flags(t) {   // the same thresholds as «الفحص قبل الكشف» (patients/nursing-triage-strip.js)
    var f = {};
    if (t.bp_sys != null && t.bp_dia != null) { if (t.bp_sys >= 140 || t.bp_dia >= 90) f.bp = 'مرتفع'; else if (t.bp_sys < 90 || t.bp_dia < 60) f.bp = 'منخفض'; }
    if (t.pulse != null) { if (t.pulse > 100) f.pulse = 'سريع'; else if (t.pulse < 50) f.pulse = 'بطيء'; }
    if (t.spo2 != null && t.spo2 < 94) f.spo2 = 'منخفض';
    if (t.temp_c != null && Number(t.temp_c) >= 38) f.temp = 'مرتفعة';
    if (t.sugar_mgdl != null) { if (t.sugar_mgdl > 180) f.sugar = 'مرتفع'; else if (t.sugar_mgdl < 70) f.sugar = 'منخفض'; }
    return f;
  }
  function tile(label, val, unit, warn) { return '<div class="dd-tile' + (warn ? ' wn' : '') + '" ' + (warn ? 'data-dd-warn' : '') + '><small>' + label + '</small><b>' + esc(val) + '</b><em>' + esc(warn || unit) + '</em></div>'; }
  function triageHtml(t) {
    if (!t) return '';
    var f = flags(t), has = function (v) { return v != null && v !== ''; }, tiles = '';
    if (has(t.bp_sys) && has(t.bp_dia)) tiles += tile('ضغط الدم', t.bp_sys + '/' + t.bp_dia, '', f.bp);
    if (has(t.pulse)) tiles += tile('النبض', t.pulse, 'نبضة/د', f.pulse);
    if (has(t.temp_c)) tiles += tile('الحرارة', t.temp_c, '°م', f.temp);
    if (has(t.spo2)) tiles += tile('الأكسجين', t.spo2 + '%', '', f.spo2);
    if (has(t.sugar_mgdl)) tiles += tile('السكر', t.sugar_mgdl, 'مجم/دل', f.sugar);
    if (has(t.weight_kg)) tiles += tile('الوزن', t.weight_kg, 'كجم', '');
    return '<div class="dd-box" data-dd-triage-box><h3>الفحص قبل الكشف' + (t.status === 'draft' ? ' (مسودة)' : '') + '</h3>' + (tiles ? '<div class="dd-tiles">' + tiles + '</div>' : '') +
      (t.chief_complaint ? '<div class="dd-note" style="font-size:13.5px;color:#16212E"><b>الشكوى:</b> ' + esc(t.chief_complaint) + '</div>' : '') +
      (t.chronic_meds ? '<div class="dd-note"><b>أدوية مزمنة:</b> ' + esc(t.chronic_meds) + '</div>' : '') +
      (t.surgery_note ? '<div class="dd-note"><b>عمليات:</b> ' + esc(t.surgery_note) + '</div>' : '') +
      (t.nursing_note ? '<div class="dd-note"><b>ملاحظة التمريض:</b> ' + esc(t.nursing_note) + '</div>' : '') + '</div>';
  }
  // plans, requested services and the adherence to them (doctor-day-care.js, 20261224440000); an older server sends no care → nothing shows
  function care(sh, id, c) {
    if (!c || !w.SSMPDLazy) return;
    w.SSMPDLazy.script(['assets/js/management/doctor-day-care.js?v=h-2a87167ca727']).then(function () { if (sh.isConnected) w.SSMPDDoctorCare.attach(sh, id, c, rpc); }).catch(function () {
      var h = sh.querySelector('[data-dd-care-req]'); h.innerHTML = '<div class="dd-box" role="alert">تعذّر تحميل خطة العلاج. <button type="button" class="dd-b" data-dd-care-again>إعادة المحاولة</button></div>';
      h.querySelector('[data-dd-care-again]').onclick = function () { h.innerHTML = ''; care(sh, id, c); };
    });
  }
  // the allergy: the state every screen shows (patient_allergy_state). Until it arrives, or when it cannot be read, what the pre-examination says stays on screen.
  function allergyWas(p) { return (p.allergies ? '<div class="dd-flag">⚠ حساسية: ' + esc(p.allergies) + '</div>' : '') + (p.archive_patient_id ? '<div class="dd-note">جارٍ تحميل حالة الحساسية…</div>' : p.allergies ? '' : '<div class="dd-flag c">لم يُسأل المريض عن حساسية الأدوية.</div>'); }
  function allergyLoad(sh, p) {
    var box = sh.querySelector('[data-dd-allergy]'), c = w.SSMPDDb && w.SSMPDDb.client;
    if (!box || !p.archive_patient_id) return;
    box.innerHTML = allergyWas(p);
    new Promise(function (ok) { ok(c.rpc('patient_allergy_state', { p_patient: p.archive_patient_id })); }).then(function (r) {
      var a = r && !r.error && r.data; if (!a || !a.state || !a.text) throw 0;
      var warn = ['known', 'review', 'marked'].indexOf(a.state) !== -1;
      box.innerHTML = '<div class="dd-flag' + (warn ? '' : a.state === 'none' ? ' ok' : ' c') + '" data-dd-allergy-state="' + esc(a.state) + '">' + (a.state === 'known' ? '⚠ حساسية الأدوية — ' : warn ? '⚠ ' : '') + esc(a.text) + (a.review && a.state === 'known' ? ' كل خانات التاريخ الصحي معلَّمة: تحتاج إلى مراجعة.' : '') +
        (a.none && a.none.at ? ' <bdi>' + esc(a.none.at) + '</bdi>' : '') + '</div>';
      // the allergy has its own line, so it leaves the list of chronic diseases (nothing else does)
      var ch = sh.querySelector('[data-dd-chronic]'), rest = chronicOf(p, p.chronic || []).filter(function (x) { return (a.file_names || []).indexOf(x) === -1; });
      if (ch) { ch.hidden = !rest.length; ch.textContent = 'أمراض مزمنة: ' + conditions(rest); }
    }).catch(function () {
      box.innerHTML = (p.allergies ? '<div class="dd-flag">⚠ حساسية: ' + esc(p.allergies) + '</div>' : '') + '<div class="dd-flag c" role="alert" data-dd-allergy-state="failed">تعذّر تحميل حالة الحساسية. اسأل المريض. <button type="button" class="dd-b" data-dd-allergy-again>إعادة المحاولة</button></div>';
      box.querySelector('[data-dd-allergy-again]').onclick = function () { allergyLoad(sh, p); };
    });
  }
  // the file stores these as keys (patients/render-patients.js CHRONIC_CONDITIONS); any other name is shown as it was typed
  var CONDITION = { smoking: 'التدخين', blood_pressure: 'الضغط', diabetes: 'السكر', thyroid: 'الغدة الدرقية', kidney_disease: 'أمراض الكلى', tumors: 'أورام', drug_allergies: 'حساسية من الأدوية' };
  function conditions(list) { return list.map(function (x) { return Object.prototype.hasOwnProperty.call(CONDITION, x) ? CONDITION[x] : x; }).join(' · '); }
  // «التدخين» has its own line (server field `smoking`; an older server sends none and the list stays as before)
  function smokingLine(p) { return p.smoking && w.SSMPDSmoking ? w.SSMPDSmoking.line(p.smoking, true) : ''; }
  function chronicOf(p, list) { return smokingLine(p) ? list.filter(function (x) { return !w.SSMPDSmoking.isName(x); }) : list; }
  // the notes of earlier visits (read only) with their dated addenda; an old server sends none → no box
  function pastHtml(p) {
    if (!p.past_notes) return '';
    return '<div class="dd-box" data-dd-past><h3>ملاحظاتك في الزيارات السابقة</h3>' + (p.past_notes.length ? p.past_notes.map(function (n) {
      return '<div class="dd-past" data-dd-past-note="' + esc(n.appointment_id) + '"><b><bdi>' + esc(n.day) + '</bdi>' + (n.service ? ' — ' + esc(n.service) : '') + '</b>' + (n.note ? '<p>' + esc(n.note) + '</p>' : '') +
        (n.diagnosis ? '<p>التشخيص: ' + esc(n.diagnosis) + (n.diagnosis_icd_code ? ' <bdi class="dd-icd">' + esc(n.diagnosis_icd_code) + '</bdi>' : '') + '</p>' : '') +
        '<div data-dd-adds>' + (n.addenda || []).map(addHtml).join('') + '</div><button type="button" class="dd-b" data-dd-add>إضافة ملحق</button></div>';
    }).join('') : '<div class="dd-note">لا توجد ملاحظات سابقة لك على هذا المريض.</div>') + '</div>';
  }
  function addHtml(x) { return '<p class="dd-adn"><small>ملحق <bdi>' + esc(x.day) + '</bdi>' + (x.by ? '، ' + esc(x.by) : '') + '</small>' + esc(x.body) + '</p>'; }
  function wirePast(sh, id) {
    sh.querySelectorAll('[data-dd-past-note]').forEach(function (row) {
      var open = row.querySelector('[data-dd-add]');
      open.onclick = function () {
        var f = d.createElement('div'), tok = uuid(); open.hidden = true;
        f.innerHTML = '<label class="dd-lbl">الملحق (يُضاف بتاريخ اليوم، والملاحظة القديمة لا تتغيّر)<textarea class="dd-ta" data-dd-add-text maxlength="2000"></textarea></label><div class="dd-acts"><button type="button" class="dd-b pri" data-dd-add-save>حفظ الملحق</button><button type="button" class="dd-b" data-dd-add-x>إلغاء</button></div>';
        row.appendChild(f); var ta = f.querySelector('textarea'), sv = f.querySelector('[data-dd-add-save]'); ta.focus();
        function end() { f.remove(); open.hidden = false; }
        f.querySelector('[data-dd-add-x]').onclick = end;
        sv.onclick = function () {
          var body = ta.value.trim(); if (!body) { toast('اكتب الملحق', 'error'); return; }
          sv.disabled = true;
          rpc('note_addendum', { appointment_id: id, note_appointment_id: row.getAttribute('data-dd-past-note'), body: body, token: tok }).then(function (r) {
            if (!r || !r.ok) throw new Error('لم يؤكد الخادم الحفظ');
            row.querySelector('[data-dd-adds]').insertAdjacentHTML('beforeend', addHtml({ day: r.day, by: r.by, body: body })); end(); toast('تم حفظ الملحق');
          }).catch(function (e) { sv.disabled = false; toast('لم يُحفظ الملحق: ' + errText(e), 'error'); });
        };
      };
    });
  }
  function sheetHtml(p, r) {
    var st = r ? r.state : '', canDone = ['waiting', 'called', 'on_hold', 'in_visit'].indexOf(st) !== -1, forms = !!(p.archive_patient_id && w.SSMPDRenderPatients && w.SSMPDRenderPatients.clinicalForms);
    var n = p.note || {};
    return '<div class="dd-sheet" data-form-guard role="dialog" aria-modal="true" aria-label="ملف المريض"><div class="dd-grab"></div>' +
      '<div class="dd-row"><div><div class="dd-nm" style="font-size:17px">' + esc(p.patient) + ' <span class="dd-fno">· ' + esc(p.file_no) + '</span></div>' +
      '<div class="dd-sv">' + esc(r ? (r.service || '') + ' · ' + r.time : '') + (r ? ' <span class="dd-c ' + (CHIP[st] || 'mu') + '">' + esc(LABEL[st] || st) + '</span> <span class="dd-c ' + (r.paid ? 'ok' : 'no') + '">' + (r.paid ? 'تم التحصيل ✓' : 'لم يُحصَّل') + '</span>' : '') + '</div></div>' +
      '<button type="button" class="dd-x" data-dd-close aria-label="إغلاق">✕</button></div>' +
      triageHtml(p.triage) + '<div data-dd-payfirst></div>' +
      '<div data-dd-allergy>' + allergyWas(p) + '</div>' +
      (smokingLine(p) ? '<div class="dd-flag c" data-dd-smoking>' + esc(smokingLine(p)) + '</div>' : '') +
      (chronicOf(p, p.chronic || []).length ? '<div class="dd-flag c" data-dd-chronic>أمراض مزمنة: ' + esc(conditions(chronicOf(p, p.chronic))) + '</div>' : '') +
      '<div class="calm calm-one ddc" data-dd-care-adh></div><div class="dd-box" data-dd-adherence hidden></div>' +
      '<div class="dd-box"><h3>آخر الزيارات</h3>' + ((p.visits || []).length ? '<ul>' + p.visits.map(function (v) {
        return '<li>' + esc(v.day) + ' — ' + esc(v.service || '') + (v.doctor ? ' · ' + esc(v.doctor) : '') + (v.diagnosis ? ' · التشخيص: ' + esc(v.diagnosis) + (v.diagnosis_icd_code ? ' <bdi class="dd-icd">' + esc(v.diagnosis_icd_code) + '</bdi>' : '') : '') + '</li>';
      }).join('') + '</ul>' : '<div class="dd-note">أول زيارة.</div>') + '</div>' + pastHtml(p) +
      (p.archive_patient_id && w.SSMPDRenderPatients && w.SSMPDRenderPatients.openPatientById ? '<button type="button" class="dd-b" style="width:100%;margin-top:10px" data-dd-file>فتح الملف الطبي</button>' : '') +
      '<div class="dd-box"><h3>الملاحظات / التشخيص</h3><label class="dd-lbl" for="dd-note">الملاحظات</label><textarea class="dd-ta" id="dd-note" data-dd-note maxlength="2000" placeholder="اكتب الملاحظات…">' + esc(n.note || '') + '</textarea>' +
      '<label class="dd-lbl" for="dd-diag">التشخيص</label><input class="dd-in" id="dd-diag" data-dd-diag maxlength="500" placeholder="التشخيص" value="' + esc(n.diagnosis || '') + '">' +
      '<div class="dd-note">تُحفظ على زيارة اليوم وتظهر في «آخر الزيارات» في المرة القادمة.</div></div>' +
      '<div class="calm calm-one ddc" data-dd-care-plan></div><div class="calm calm-one ddc" data-dd-care-req></div><div class="calm calm-one ddc" data-dd-followups></div>' +
      '<div class="dd-grid2">' +
      (forms ? '<button type="button" class="dd-b full" data-dd-rx>💊 الروشتة</button><button type="button" class="dd-b" data-dd-lab>🧪 طلب تحاليل</button><button type="button" class="dd-b" data-dd-rad>🩻 طلب أشعة</button>' : '') +
      '<button type="button" class="dd-b full" data-dd-save>💾 حفظ الملاحظات</button>' +
      (canDone ? '<button type="button" class="dd-b ok full" data-dd-finish>✓ إنهاء الكشف وإبلاغ الاستقبال</button>' : '') + '</div>' +
      (canDone ? '<div class="dd-note">«إنهاء الكشف» يُبلغ الاستقبال بأن الزيارة جاهزة للتحصيل والإغلاق. لا تظهر الأسعار هنا.</div>' : '') + '</div>';
  }
  // the doctor's own latest prescription and the patient's adherence to it (owner 2026-12-22, 2026-12-23): hidden when there is nothing to show, or the server has no rx_adherence yet
  function adherence(box, patient) {
    if (!box || !patient.id || !w.SSMPDLazy || !w.SSMPDDb.rxAdherence) return;
    w.SSMPDLazy.css('assets/css/rx-form.css?v=h-0500b6695bbb').catch(function () {});
    w.SSMPDLazy.script(['assets/js/patients/patient-rx-adherence.js?v=h-9b596799689d']).then(function () { w.SSMPDRxAdherence.box(box, patient); }).catch(function () {});
  }
  // «مواعيد المتابعة» (doctor-day-followups.js); an older server sends no follow_ups → no box
  function followUps(host, id, f) {
    if (!host || !f || !w.SSMPDLazy) return;
    w.SSMPDLazy.script(['assets/js/management/doctor-day-followups.js?v=h-e3b21a608f6b']).then(function () { if (host.isConnected) w.SSMPDDoctorFollowUps.attach(host, id, f); }).catch(function () {
      host.innerHTML = '<div class="dd-box" role="alert">تعذّر تحميل مواعيد المتابعة. <button type="button" class="dd-b" data-dd-fu-again>إعادة المحاولة</button></div>';
      host.querySelector('[data-dd-fu-again]').onclick = function () { host.innerHTML = ''; followUps(host, id, f); };
    });
  }
  function openSheet(id) {
    css();
    var sh = d.createElement('div'); sh.className = 'dd-shade'; sh.setAttribute('data-dd-sheet', id);
    sh.innerHTML = '<div class="dd-sheet"><div class="dd-row"><div class="dd-load">جارٍ التحميل…</div><button type="button" class="dd-x" data-dd-close aria-label="إغلاق">✕</button></div></div>';
    d.body.appendChild(sh); d.body.classList.add('dd-open');
    function close() { sh.remove(); d.removeEventListener('keydown', onKey); if (!d.querySelector('[data-dd-sheet]')) d.body.classList.remove('dd-open'); }
    // what was typed and not saved: ✕, Esc and a click outside ask before it is thrown away; a drag that starts inside the sheet never closes it
    var kept = { note: '', diagnosis: '' }, inside = false;
    function typed() { var n = sh.querySelector('[data-dd-note]'), g = sh.querySelector('[data-dd-diag]'); return !!(n && g) && (n.value !== kept.note || g.value !== kept.diagnosis || !!(w.SSMPDDoctorCare && w.SSMPDDoctorCare.dirty(id))); }
    function leave() {
      if (!typed()) { close(); return; }
      if (d.querySelector('[data-dd-confirm]')) return;
      confirmBox('ملاحظات لم تُحفظ', 'إذا أغلقت الآن فستفقد ما كتبته في هذا الكشف.', 'متابعة الكتابة', 'إغلاق دون حفظ').then(function (v) { if (v === 'no') close(); });
    }
    function onKey(e) { if (e.key === 'Escape' && !d.querySelector('[data-dd-confirm],.modal-backdrop')) leave(); }
    function bindClose() { sh.querySelectorAll('[data-dd-close]').forEach(function (b) { b.onclick = leave; }); }
    d.addEventListener('keydown', onKey);
    sh.addEventListener('mousedown', function (e) { inside = e.target !== sh; });
    sh.onclick = function (e) { if (e.target === sh && !inside) leave(); };
    bindClose();
    rpc('patient', { appointment_id: id }).then(function (p) {
      if (!sh.isConnected) return;
      var r = rowOf(id);
      sh.innerHTML = sheetHtml(p || {}, r);
      bindClose(); kept = { note: sh.querySelector('[data-dd-note]').value, diagnosis: sh.querySelector('[data-dd-diag]').value };
      var patient = { id: p.archive_patient_id, full_name: p.full_name || p.patient };
      adherence(sh.querySelector('[data-dd-adherence]'), patient);
      // «السداد قبل الفحص» (owner 2026-12-29, pay-first.js): the tests of this visit that wait for their payment; no amount, nothing when the setting is off
      if (w.SSMPDLazy) w.SSMPDLazy.script(['assets/js/pay-first.js?v=h-f1419344ef25']).then(function () { return w.SSMPDPayFirst.attach(sh.querySelector('[data-dd-payfirst]'), { appointment_id: id }); }).catch(function () {});
      allergyLoad(sh, p || {}); wirePast(sh, id);
      // the whole file, read only (owner 2026-12-27 «الدكتور المعالج يقراه»); what was typed and not saved keeps the sheet open
      var file = sh.querySelector('[data-dd-file]');
      if (file) file.onclick = function () {
        if (typed()) { toast('احفظ الملاحظات أولًا، ثم افتح الملف الطبي', 'error'); return; }
        close(); w.SSMPDRenderPatients.openPatientById(p.archive_patient_id);
      };
      d.addEventListener('swnw:allergy-saved', function again(e) { if (!sh.isConnected) { d.removeEventListener('swnw:allergy-saved', again); return; } if (e.detail && e.detail.patient === p.archive_patient_id) allergyLoad(sh, p); });
      var icd = w.SSMPDIcd11 ? w.SSMPDIcd11.attach(sh.querySelector('[data-dd-diag]'), { code: (p.note && p.note.diagnosis_icd_code) || null, texts: ICD_TX }) : null;
      function notePayload() {
        return Object.assign({ appointment_id: id, note: sh.querySelector('[data-dd-note]').value, diagnosis: sh.querySelector('[data-dd-diag]').value }, icd ? icd.patch() : {});
      }
      followUps(sh.querySelector('[data-dd-followups]'), id, p && p.follow_ups); care(sh, id, p && p.care);
      var save = sh.querySelector('[data-dd-save]');
      save.onclick = function () {
        save.disabled = true; var sent = notePayload();
        rpc('note_save', sent)
          .then(function () { kept = { note: sent.note, diagnosis: sent.diagnosis }; toast('تم حفظ الملاحظات'); }).catch(function (e) { toast(errText(e), 'error'); }).then(function () { save.disabled = false; });
      };
      var lab = sh.querySelector('[data-dd-lab]'), rad = sh.querySelector('[data-dd-rad]'), F = w.SSMPDRenderPatients && w.SSMPDRenderPatients.clinicalForms;
      if (lab) lab.onclick = function () { F.labRequest(patient, null, function () { toast('تم حفظ طلب التحاليل'); if (w.SSMPDDoctorCare) w.SSMPDDoctorCare.sync(id); }); };
      if (rad) rad.onclick = function () { F.radiologyRequest(patient, null, function () { toast('تم حفظ طلب الأشعة'); if (w.SSMPDDoctorCare) w.SSMPDDoctorCare.sync(id); }); };
      var rx = sh.querySelector('[data-dd-rx]');
      if (rx) rx.onclick = function () { F.prescription(patient, null, function (r) { if (!(r && r.shown)) toast('تم حفظ الروشتة'); }); };
      var fin = sh.querySelector('[data-dd-finish]');
      if (fin) fin.onclick = function () {
        var bad = w.SSMPDDoctorCare && w.SSMPDDoctorCare.problem(id); if (bad) { toast(bad, 'error'); return; }   // an unfinished plan: said before the visit is closed
        confirmBox('إنهاء الكشف', 'سيتم إبلاغ الاستقبال بأن الزيارة جاهزة للتحصيل والإغلاق.', '✓ إنهاء الكشف').then(function (ok) {
          if (!ok) return;
          var note = sh.querySelector('[data-dd-note]').value, diag = sh.querySelector('[data-dd-diag]').value;
          // one call: what was written is saved, then the visit ends; when only the end is refused the text stays saved and the visit stays open
          fin.disabled = true;
          var was = sh.querySelector('[data-dd-refused]'); if (was) was.remove();
          return act('done', id, (note.trim() || diag.trim()) ? notePayload() : null, function (v) {
            if (!sh.isConnected) return; var g = fin.closest('.dd-grid2'); g.insertAdjacentHTML('beforebegin', refusedHtml(v)); g.previousElementSibling.scrollIntoView({ block: 'center' });
          }).then(function (done) { fin.disabled = false; if (done) close(); });
        });
      };
    }).catch(function (e) {
      if (!sh.isConnected) return;
      sh.innerHTML = '<div class="dd-sheet"><div class="dd-row"><div class="dd-empty" role="alert">' + esc(errText(e)) + '</div><button type="button" class="dd-x" data-dd-close aria-label="إغلاق">✕</button></div></div>';
      bindClose();
    });
  }

  function stop() { if (S.timer) { clearInterval(S.timer); S.timer = null; } }
  function render(container, opts) {
    css(); stop();
    S.root = container; S.onBack = (opts && opts.onBack) || null; S.data = null;
    container.innerHTML = '<div class="dd"><div class="dd-load">جارٍ التحميل…</div></div>';
    S.timer = setInterval(function () {
      if (!S.root || !S.root.isConnected || !S.root.querySelector('[data-dd]')) { stop(); return; }
      if (d.visibilityState === 'visible' && !d.querySelector('[data-dd-sheet],[data-dd-confirm]')) load();
    }, 45000);
    return load();
  }
  w.SSMPDDoctorDay = { render: render, open: openSheet, _minutes: function (n) { return minutes(n); }, _flags: flags };
})(window, document);
