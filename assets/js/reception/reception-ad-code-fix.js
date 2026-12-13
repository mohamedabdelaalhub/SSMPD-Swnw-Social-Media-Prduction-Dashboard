/* «ربط الحجوزات بإعلان» — تعديل كود الإعلان بعد الحجز + إضافة «إعلان» وكود لحجز قديم (owner 2026-12-13 «موافق»).
   زرار «🔗 ربط بإعلان» جنب «حجز موعد» (الاستقبال / المدير العام / مدير النظام). النافذة: بحث بالكتابة + فترة + فلتر المصدر، قايمة حجوزات، اختيار،
   كود الإعلان، اختيار الليد (من غير ليد افتراضيًا)، سبب، «معاينة» إجبارية ثم «نفّذ».
   الاستقبال: حجز واحد من آخر 7 أيام. التعديل الجماعي والتواريخ القديمة: المدير العام / مدير النظام بس (السيرفر هو اللي بيفرض ده).
   ده بيغيّر المصدر والكود بس — الفلوس والفواتير والأتعاب زي ما هي. Server: public.clinic_reception_ad_code_fix (20261213960000). */
(function (w, d) {
  'use strict';
  if (w.SSMPDAdCodeFix) return;
  var ROLES = ['reception', 'general_manager', 'super_admin'];
  var SRC = { unknown: 'غير معروف', facebook: 'فيسبوك', instagram: 'إنستجرام', whatsapp: 'واتساب', phone: 'حجز تليفون', walk_in: 'حضور مباشر', referral: 'ترشيح', website: 'حجز من الموقع', ad: 'إعلان',
    vezeeta: 'فيزيتا', akshef: 'اكشف', clinidu: 'كلينيدو', kafaret: 'كفارة وسلامتك', doctor_referral: 'تحويل من دكتور', own_patient: 'مريض الدكتور نفسه', club: 'نادي', syndicate: 'نقابة' };
  var st = null, el = null;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { return Number(v || 0).toLocaleString('en-US'); }
  function dayOf(iso) { try { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(iso)); } catch (e) { return ''; } }
  function addDays(day, n) { var x = new Date(day + 'T12:00:00+02:00'); x.setDate(x.getDate() + n); return dayOf(x.toISOString()); }
  function roles() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; if (!a) return []; return w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role]; }
  function allowed() { var r = roles(); return ROLES.some(function (x) { return r.indexOf(x) !== -1; }); }
  function isManager() { var r = roles(); return r.indexOf('general_manager') !== -1 || r.indexOf('super_admin') !== -1; }
  function toast(m) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m); }
  function rpc(action, payload) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_ad_code_fix', { p_workspace: null, p_action: action, p_payload: payload || {} }))
      .then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r && r.data; });
  }
  function today() { return dayOf(new Date().toISOString()); }
  function periods() {
    var t = today(), p = [['week', 'آخر 7 أيام وجاي', addDays(t, -7), addDays(t, 60)]];
    if (isManager()) p.push(['m30', 'آخر 30 يوم', addDays(t, -30), t], ['m90', 'آخر 90 يوم', addDays(t, -90), t], ['all', 'كل التواريخ', '2020-01-01', addDays(t, 60)]);
    return p;
  }
  function load() {
    var pr = periods().filter(function (x) { return x[0] === st.period; })[0] || periods()[0];
    st.busy = true; st.err = ''; paint();
    return rpc('list', { from: pr[2], to: pr[3], q: st.q || undefined, source: st.source || undefined, no_code: st.noCode || undefined, limit: 300 }).then(function (r) { st.data = r; st.busy = false; paint(); },
      function (e) { st.data = null; st.busy = false; st.err = e && e.message || 'تعذر التحميل'; paint(); });
  }
  function rowHtml(r) {
    var on = !!st.sel[r.appointment_id], dis = !!r.blocked, code = r.code_typed ? (r.matched ? '<span class="adc-t ok">كود: <bdi dir="ltr">' + esc(r.code_typed) + '</bdi>' + (r.campaign_name ? ' — ' + esc(r.campaign_name) : '') + '</span>' : '<span class="adc-t bad">كود غير معروف: <bdi dir="ltr">' + esc(r.code_typed) + '</bdi></span>') : '';
    return '<label class="adc-row' + (dis ? ' is-off' : '') + '"><input type="' + (isManager() ? 'checkbox' : 'radio') + '" name="adc-pick" data-adc-pick="' + esc(r.appointment_id) + '"' + (on ? ' checked' : '') + (dis ? ' disabled' : '') + '>' +
      '<span class="adc-main"><b>' + esc(r.patient || '—') + '</b> <small>' + esc(r.file_no || '') + '</small><small>' + esc(dayOf(r.starts_at)) + (r.doctor ? ' · ' + esc(r.doctor) : '') + (r.service ? ' · ' + esc(r.service) : '') +
      ' · المصدر: <span class="adc-t">' + esc(SRC[r.source] || r.source) + '</span> ' + code + (dis ? ' <span class="adc-t off">' + esc(r.blocked) + '</span>' : '') + '</small></span>' +
      '<button type="button" class="adc-h" data-adc-hist="' + esc(r.appointment_id) + '" aria-label="سجل التعديلات">السجل</button></label>';
  }
  function previewHtml() {
    var p = st.preview; if (!p) return '';
    var c = p.counts || {}, skips = (p.rows || []).filter(function (x) { return x.action === 'skip'; });
    return '<div class="adc-prev" data-adc-prev><b>المعاينة (لسه ما اتغيّرش حاجة)</b><p>' + (p.matched ? 'الكود لقيناه: <b>' + esc(p.campaign_name || '') + '</b>' + (p.ambiguous ? ' (فيه أكتر من حملة بنفس الكود — اتاخدت آخر واحدة صرفت)' : '') : '<span class="adc-t bad">كود غير معروف</span> — الحجز هيتربط بالكود ده كـ«كود غير معروف» ومسؤول الإعلانات يراجعه') + '</p>' +
      '<p>' + num(c.change) + ' حجز هيتغيّر مصدره لـ«إعلان»' + (c.skip ? ' · ' + num(c.skip) + ' هيتخطّى' : '') + ' · ' + num(c.lead_link) + ' ربط بليد موجود · ' + num(c.lead_create) + ' ليد جديد · الفلوس والفواتير زي ما هي</p>' +
      (skips.length ? '<ul class="adc-skips">' + skips.slice(0, 8).map(function (x) { return '<li>' + esc(x.reason || '') + '</li>'; }).join('') + (skips.length > 8 ? '<li>… و' + num(skips.length - 8) + ' كمان</li>' : '') + '</ul>' : '') +
      '<div class="adc-prev-a"><button type="button" class="btn adc-b" data-adc-edit>رجوع للتعديل</button><button type="button" class="btn btn-primary adc-b" data-adc-apply' + (c.change ? '' : ' disabled') + '>نفّذ على ' + num(c.change) + ' حجز</button></div></div>';
  }
  function body() {
    var data = st.data, mgr = isManager();
    var list = st.busy && !data ? '<p class="adc-empty">جاري التحميل…</p>' : st.err ? '<p class="adc-err" role="alert">' + esc(st.err) + '</p>' :
      !data ? '' : (data.rows && data.rows.length ? '<div class="adc-rows">' + data.rows.map(rowHtml).join('') + '</div>' : '<p class="adc-empty">مفيش حجوزات بالشروط دي.</p>');
    var n = Object.keys(st.sel).length;
    return '<div class="adc-tools"><label class="adc-search"><svg class="adc-ico" viewBox="0 0 24 24" width="18" height="18" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/></svg><input type="search" data-adc-q value="' + esc(st.q) + '" placeholder="اسم المريض أو رقم الملف أو التليفون" aria-label="بحث"></label>' +
      '<div class="adc-seg" role="group" aria-label="الفترة">' + periods().map(function (p) { return '<button type="button" class="' + (st.period === p[0] ? 'on' : '') + '" aria-pressed="' + (st.period === p[0]) + '" data-adc-period="' + p[0] + '">' + p[1] + '</button>'; }).join('') + '</div>' +
      '<label class="adc-f">المصدر دلوقتي<select data-adc-source><option value="">الكل</option>' + ['unknown', 'facebook', 'instagram', 'whatsapp', 'phone', 'walk_in', 'referral', 'website', 'ad'].map(function (k) { return '<option value="' + k + '"' + (st.source === k ? ' selected' : '') + '>' + SRC[k] + '</option>'; }).join('') + '</select></label>' +
      '<label class="adc-chk"><input type="checkbox" data-adc-nocode' + (st.noCode ? ' checked' : '') + '> من غير كود أو كود غير معروف</label></div>' +
      '<p class="adc-note">' + (mgr ? 'اختار حجز أو أكتر (لحد 200)، اكتب الكود، وعاين قبل ما تنفّذ.' : 'اختار حجز واحد من آخر 7 أيام، اكتب الكود، وعاين قبل ما تنفّذ. التعديل على أكتر من حجز أو على حجوزات أقدم للمدير العام.') + '</p>' + list +
      '<div class="adc-form" data-adc-form><b>الكود الجديد' + (n ? ' (' + num(n) + ' حجز مختار)' : '') + '</b>' +
      '<label>كود الإعلان <b class="rx-req">*</b><input type="text" data-adc-code maxlength="80" dir="ltr" autocomplete="off" spellcheck="false" placeholder="PHY1" value="' + esc(st.code) + '"></label>' +
      '<div class="adc-lead" role="radiogroup" aria-label="الليد"><label><input type="radio" name="adc-lead" value="none"' + (st.lead === 'none' ? ' checked' : '') + '> من غير ليد (الافتراضي)</label>' +
      '<label><input type="radio" name="adc-lead" value="link"' + (st.lead === 'link' ? ' checked' : '') + '> اربط بليد موجود بنفس الرقم (لو مفيش، مايتعملش ليد)</label>' +
      '<label><input type="radio" name="adc-lead" value="create"' + (st.lead === 'create' ? ' checked' : '') + (n > 1 ? ' disabled' : '') + '> اعمل ليد (حجز واحد بس — لو فيه ليد مفتوح بيتربط بيه)</label></div>' +
      '<label>السبب <b class="rx-req">*</b><input type="text" data-adc-reason maxlength="200" placeholder="مثلاً: المريض قال إنه جاي من إعلان كذا" value="' + esc(st.reason) + '"></label>' +
      '<p class="adc-err" data-adc-msg role="alert" hidden></p><button type="button" class="btn btn-primary adc-b" data-adc-preview' + (n ? '' : ' disabled') + '>معاينة</button></div>' + previewHtml();
  }
  function paint() {
    if (!el) return;
    var keepQ = el.querySelector('[data-adc-q]'), pos = keepQ && d.activeElement === keepQ ? keepQ.selectionStart : null;
    el.querySelector('[data-adc-body]').innerHTML = body();
    wire();
    if (pos != null) { var q = el.querySelector('[data-adc-q]'); if (q) { q.focus(); try { q.setSelectionRange(pos, pos); } catch (e) { /* type=search */ } } }
  }
  function msg(t) { var m = el && el.querySelector('[data-adc-msg]'); if (m) { m.textContent = t; m.hidden = !t; } }
  function readForm() {
    var c = el.querySelector('[data-adc-code]'), r = el.querySelector('[data-adc-reason]'), l = el.querySelector('input[name="adc-lead"]:checked');
    st.code = c ? c.value : st.code; st.reason = r ? r.value : st.reason; st.lead = l ? l.value : st.lead;
  }
  function ids() { return Object.keys(st.sel); }
  function wire() {
    var q = el.querySelector('[data-adc-q]'); if (q) q.oninput = function () { st.q = q.value.trim(); clearTimeout(st.t); st.t = setTimeout(function () { if (st.q.length === 1) return; st.sel = {}; st.preview = null; load(); }, 350); };
    el.querySelectorAll('[data-adc-period]').forEach(function (b) { b.onclick = function () { readForm(); st.period = b.getAttribute('data-adc-period'); st.sel = {}; st.preview = null; load(); }; });
    var s = el.querySelector('[data-adc-source]'); if (s) s.onchange = function () { readForm(); st.source = s.value; st.sel = {}; st.preview = null; load(); };
    var nc = el.querySelector('[data-adc-nocode]'); if (nc) nc.onchange = function () { readForm(); st.noCode = nc.checked; st.sel = {}; st.preview = null; load(); };
    el.querySelectorAll('[data-adc-pick]').forEach(function (b) { b.onchange = function () { readForm(); var id = b.getAttribute('data-adc-pick'); if (!isManager()) st.sel = {}; if (b.checked) st.sel[id] = 1; else delete st.sel[id]; st.preview = null; if (ids().length > 1 && st.lead === 'create') st.lead = 'link'; paint(); }; });
    el.querySelectorAll('[data-adc-hist]').forEach(function (b) { b.onclick = function (e) { e.preventDefault(); e.stopPropagation(); history(b.getAttribute('data-adc-hist')); }; });
    var pv = el.querySelector('[data-adc-preview]'); if (pv) pv.onclick = function () {
      readForm(); msg('');
      if (!ids().length) return msg('اختار حجز الأول');
      if (!st.code.trim()) return msg('اكتب كود الإعلان');
      if (st.reason.trim().length < 3) return msg('اكتب السبب (3 حروف على الأقل)');
      pv.disabled = true;
      rpc('preview', { appointment_ids: ids(), code: st.code.trim(), lead_mode: st.lead }).then(function (p) { st.preview = p; paint(); var x = el.querySelector('[data-adc-prev]'); if (x && x.scrollIntoView) x.scrollIntoView({ block: 'nearest' }); },
        function (e) { pv.disabled = false; msg(e && e.message || 'حصل خطأ'); });
    };
    var ed = el.querySelector('[data-adc-edit]'); if (ed) ed.onclick = function () { st.preview = null; paint(); };
    var ap = el.querySelector('[data-adc-apply]'); if (ap) ap.onclick = function () {
      ap.disabled = true;
      rpc('apply', { appointment_ids: ids(), code: st.code.trim(), lead_mode: st.lead, reason: st.reason.trim(), token: st.preview && st.preview.token }).then(function (r) {
        var c = (r && r.counts) || {}; toast('اتغيّر ' + num(c.change) + ' حجز' + (c.skip ? ' (واتخطّى ' + num(c.skip) + ')' : '') + (c.lead_create ? ' — واتعمل ' + num(c.lead_create) + ' ليد' : ''));
        st.sel = {}; st.preview = null; st.code = ''; st.reason = ''; load();
      }, function (e) { ap.disabled = false; st.preview = /المعاينة/.test(e && e.message || '') ? null : st.preview; paint(); msg(e && e.message || 'حصل خطأ'); });
    };
  }
  function history(id) {
    rpc('history', { appointment_id: id }).then(function (r) {
      var rows = (r && r.rows) || [], h = d.createElement('div'); h.className = 'adc-hist'; h.setAttribute('role', 'dialog'); h.setAttribute('aria-modal', 'true'); h.setAttribute('aria-label', 'سجل التعديلات');
      h.innerHTML = '<div class="adc-hist-c"><div class="adc-hist-h"><b>سجل التعديلات</b><button type="button" class="adc-x" data-adc-hx aria-label="إغلاق" title="إغلاق">✕</button></div>' +
        (rows.length ? rows.map(function (x) { return '<div class="adc-hist-r"><small>' + esc(dayOf(x.at)) + ' · ' + esc(x.by || '—') + (x.bulk ? ' · جماعي' : '') + '</small><div>المصدر: ' + esc(SRC[x.old_source] || x.old_source || '—') + ' ← إعلان · الكود: <bdi dir="ltr">' + esc(x.old_code || '—') + '</bdi> ← <bdi dir="ltr">' + esc(x.new_code || '') + '</bdi>' + (x.matched ? '' : ' (غير معروف)') + '</div><small>السبب: ' + esc(x.reason) + '</small></div>'; }).join('') : '<p class="adc-empty">مفيش تعديلات على الحجز ده.</p>') + '</div>';
      h.addEventListener('click', function (e) { if (e.target === h || e.target.hasAttribute('data-adc-hx')) h.remove(); });
      el.appendChild(h); try { h.querySelector('[data-adc-hx]').focus(); } catch (e) { /* no focus */ }
    }, function (e) { toast(e && e.message || 'تعذر تحميل السجل'); });
  }
  function close() { if (el) { el.remove(); el = null; } d.removeEventListener('keydown', onKey, true); }
  function onKey(e) { if (e.key !== 'Escape' || !el) return; var h = el.querySelector('.adc-hist'); e.stopPropagation(); if (h) h.remove(); else close(); }
  function open() {
    if (!allowed() || el) return;
    st = { q: '', period: 'week', source: '', noCode: false, sel: {}, code: '', reason: '', lead: 'none', data: null, busy: false, err: '', preview: null, t: null };
    el = d.createElement('div'); el.className = 'adc-modal'; el.setAttribute('role', 'dialog'); el.setAttribute('aria-modal', 'true'); el.setAttribute('aria-label', 'ربط الحجوزات بإعلان'); el.dir = 'rtl';
    el.innerHTML = '<div class="adc-card"><div class="adc-head"><button type="button" class="adc-x" data-adc-back aria-label="رجوع" title="رجوع">→</button><h3>ربط الحجوزات بإعلان</h3><button type="button" class="adc-x" data-adc-close aria-label="إغلاق" title="إغلاق">✕</button></div>' +
      '<p class="adc-sub">بتغيّر مصدر الحجز لـ«إعلان» وكوده بس — الفلوس والفواتير والأتعاب زي ما هي.</p><div data-adc-body></div></div>';
    el.addEventListener('click', function (e) { if (e.target === el) close(); });
    el.querySelector('[data-adc-close]').onclick = close; el.querySelector('[data-adc-back]').onclick = close;
    d.body.appendChild(el); d.addEventListener('keydown', onKey, true); paint(); load();
  }
  function decorate() {
    if (!allowed()) return;
    d.querySelectorAll('[data-rx-action="book"]').forEach(function (b) {
      if (b.getAttribute('data-id') || b.closest('.rx-modal, .adc-modal, [data-sf-modal]') || !b.parentNode || b.parentNode.querySelector(':scope > [data-adc-open]')) return;
      var x = d.createElement('button'); x.type = 'button'; x.className = 'btn adc-open'; x.setAttribute('data-adc-open', ''); x.setAttribute('aria-label', 'ربط الحجوزات بإعلان'); x.title = 'ربط الحجوزات بإعلان';
      x.innerHTML = '<span aria-hidden="true">🔗</span><span class="adc-open-t"> ربط بإعلان</span>'; x.onclick = open; b.after(x);
    });
  }
  var obs = null;
  function start() { decorate(); if (obs || !w.MutationObserver) return; obs = new MutationObserver(function () { decorate(); }); obs.observe(d.documentElement, { childList: true, subtree: true }); }
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
  w.SSMPDAdCodeFix = { open: open, close: close, decorate: decorate };
})(window, document);
