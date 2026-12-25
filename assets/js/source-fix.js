/* «تصحيح المصدر» + «زيارات مصدرها غير معروف» (owner 2026-12-02 «موافق على التصور، ابدأ نفّذ البند 2 و3»;
   mockup docs/ui-references/mockups/booking-source-required.html, cards 3 and 5).
   * زرار «🔎 زيارات مصدرها غير معروف» جنب «حجز موعد» في الاستقبال (الاستقبال / خدمة العملاء / المدير العام / السوبر أدمن / المدير المالي).
   * النافذة: عدادات + «الكل / فيه اقتراح من ماسا / مستني اعتماد» + بحث بالكتابة، وكل زيارة عليها «تصحيح المصدر»
     (أو «تصحيح ← فيزيتا» لما ماسا عارفة المصدر)، أو «اتبعت» لو فيه طلب مستني.
   * نافذة الطلب: المصدر الصح (إجباري) + السبب (إجباري) + «ده بيغيّر المصدر بس — الفلوس والأتعاب زي ما هم».
   * الاعتماد / الرفض من صندوق موافقات المدير المالي (today-review-inbox.js، source 'source_fix').
   Server: public.clinic_reception_source_fix (20261202210000).
   «صلّح تصحيح المصدر» (owner 2026-12-06, mig 20261206560000): «مصدرها غير معروف / أي زيارة» — «أي زيارة» lists a visit of ANY source
   (search by name / file / phone / visit no, 2 letters at least) with «المصدر دلوقتي»; after المدير المالي approves, an executed
   service's doctor fee is recalculated on the new source (a journal correction, never a hand edit). */
(function (w, d) {
  'use strict';
  if (w.SSMPDSourceFix) return;
  var ROLES = ['reception', 'customer_service', 'super_admin', 'general_manager', 'financial_manager'];
  var SOURCES = [['vezeeta', 'فيزيتا', 1], ['akshef', 'اكشف', 1], ['clinidu', 'كلينيدو', 1], ['kafaret', 'كفارة وسلامتك', 1], ['facebook', 'فيسبوك'], ['instagram', 'إنستجرام'],
    ['whatsapp', 'واتساب'], ['phone', 'حجز تليفون'], ['walk_in', 'حضور مباشر'], ['referral', 'ترشيح'], ['doctor_referral', 'تحويل من دكتور'], ['website', 'حجز من الموقع'], ['club', 'نادي'], ['syndicate', 'نقابة']];
  var FILTERS = [['all', 'الكل'], ['suggested', 'فيه اقتراح من ماسا'], ['pending', 'مستني اعتماد']];
  var SCOPES = [['unknown', 'مصدرها غير معروف'], ['all', 'أي زيارة']];
  var st = { el: null, data: null, filter: 'all', scope: 'unknown', q: '', busy: false, err: '', focus: null, timer: null };

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { return Number(v || 0).toLocaleString('en-US', { maximumFractionDigits: 2 }); }
  function day(iso) { try { return new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date(iso)); } catch (e) { return ''; } }
  function label(k) { var o = SOURCES.find(function (x) { return x[0] === k; }); return o ? o[1] : k; }
  function roles() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; if (!a) return []; return w.SSMPDRoles && w.SSMPDRoles.rolesOf ? w.SSMPDRoles.rolesOf(a) : [a.role]; }
  /* owner 2026-12-06 (1أ, mig 20261206700000): a reception-only login no longer files «تصحيح المصدر» — it reports with «في غلطة» */
  function allowed() { var r = roles(); if (w.SSMPDErrorReport && w.SSMPDErrorReport.receptionOnly()) return false; return ROLES.some(function (x) { return r.indexOf(x) !== -1; }); }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : String(Date.now()); }
  function rpc(action, payload) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c || typeof c.rpc !== 'function') return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_reception_source_fix', { p_workspace: null, p_action: action, p_payload: payload || {} }))
      .then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r && r.data; });
  }
  function toast(m) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(m); }

  /* ---------- the list (card 5) ---------- */
  function rowHtml(r) {
    var can = st.data && st.data.can_request, btn;
    if (r.pending) btn = '<button type="button" class="btn sf-b" disabled>اتبعت</button>';
    else if (!can) btn = '';
    else btn = '<button type="button" class="btn sf-b" data-sf-fix="' + esc(r.appointment_id) + '"' + (r.suggestion ? ' data-sf-suggest="' + esc(r.suggestion) + '"' : '') + '>' +
      (r.suggestion ? 'تصحيح ← ' + esc(r.suggestion_label || label(r.suggestion)) : 'تصحيح المصدر') + '</button>';
    var meta = [day(r.starts_at), num(r.amount) + ' جنيه'];
    return '<div class="sf-row" data-sf-row="' + esc(r.appointment_id) + '"><span class="sf-no">#' + esc(r.visit_no) + '</span><div class="sf-main"><b>' + esc(r.patient || '—') + '</b>' +
      (r.service ? ' · ' + esc(r.service) : '') + (r.doctor ? ' · ' + esc(r.doctor) : '') + '<small>' + meta.map(esc).join(' · ') +
      (r.source ? ' · المصدر دلوقتي: <span class="sf-t" data-sf-cur>' + esc(r.source_label || label(r.source)) + '</span>' : '') +
      (r.suggestion ? ' · ماسا بتقول: <span class="sf-t sf-plat">' + esc(r.suggestion_label || label(r.suggestion)) + '</span>' : '') +
      (r.pending ? ' · <span class="sf-t sf-wait">مستني اعتماد: ' + esc(r.pending.label || label(r.pending.source)) + '</span>' : '') +
      (r.void_pending ? ' · <span class="sf-t sf-void">عليها طلب إلغاء مفتوح</span>' : '') + '</small></div>' + btn + '</div>';
  }
  function body() {
    if (st.busy && !st.data) return '<p class="sf-empty">جاري التحميل…</p>';
    if (st.err) return '<p class="sf-err" role="alert">' + esc(st.err) + '</p>';
    var dd = st.data; if (!dd) return '<p class="sf-empty">تعذر التحميل — جرّب تاني.</p>';
    if (dd.need_q) return '<p class="sf-empty" data-sf-need-q>اكتب اسم المريض أو رقم الملف أو التليفون أو رقم الزيارة (حرفين على الأقل) علشان تلاقي الزيارة.</p>';
    var c = dd.counts || {}, all = st.scope === 'all';
    return '<div class="sf-kpis"><div class="sf-kpi"><small>' + (all ? 'زيارات لقيتها' : 'زيارات مصدرها غير معروف') + '</small><b>' + num(c.total) + '</b></div><div class="sf-kpi"><small>' + (all ? 'ماسا بتقول مصدر تاني' : 'منها ماسا عارفة مصدرها') + '</small><b>' + num(c.suggested) +
      '</b></div><div class="sf-kpi"><small>طلبات مستنية الاعتماد</small><b>' + num(c.pending) + '</b></div></div>' +
      (dd.rows && dd.rows.length ? '<div class="sf-rows">' + dd.rows.map(rowHtml).join('') + '</div>' : '<p class="sf-empty">مفيش زيارات هنا.</p>') +
      '<p class="sf-note">من ' + esc(dd.from) + ' لحد ' + esc(dd.to) + '. المدير المالي هو اللي بيعتمد التصحيح، ولو الخدمة اتنفذت أتعاب الدكتور بتتحسب تاني على المصدر الجديد.' + ((dd.rows || []).length >= (all ? 200 : 500) ? ' القايمة بتوري أول ' + (all ? 200 : 500) + '.' : '') + '</p>';
  }
  function draw() {
    if (!st.el) return;
    st.el.querySelector('[data-sf-body]').innerHTML = body();
    st.el.querySelectorAll('[data-sf-filter]').forEach(function (b) { var on = b.getAttribute('data-sf-filter') === st.filter; b.classList.toggle('is-on', on); b.setAttribute('aria-pressed', String(on)); });
    st.el.querySelectorAll('[data-sf-scope]').forEach(function (b) { var on = b.getAttribute('data-sf-scope') === st.scope; b.classList.toggle('is-on', on); b.setAttribute('aria-pressed', String(on)); });
    var t = st.el.querySelector('#sf-title'); if (t) t.textContent = st.scope === 'all' ? 'تصحيح مصدر أي زيارة' : 'زيارات مصدرها غير معروف';
    st.el.querySelectorAll('[data-sf-fix]').forEach(function (b) { b.onclick = function () { request(b.getAttribute('data-sf-fix'), b.getAttribute('data-sf-suggest') || ''); }; });
  }
  function load() {
    st.busy = true; st.err = ''; draw();
    return rpc('list', { filter: st.filter, q: st.q, scope: st.scope }).then(function (v) { st.data = v; }, function (e) { st.data = null; st.err = e && e.message || 'تعذر التحميل'; })
      .then(function () { st.busy = false; draw(); });
  }
  function onKey(e) { if (e.key === 'Escape') { if (d.querySelector('[data-sf-req]')) closeReq(); else close(); } }
  function close() { closeReq(); if (!st.el) return; st.el.remove(); st.el = null; d.removeEventListener('keydown', onKey); if (st.focus && st.focus.focus) try { st.focus.focus(); } catch (e) {} }
  function open() {
    close(); st.filter = 'all'; st.scope = 'unknown'; st.q = ''; st.data = null; st.focus = d.activeElement;
    var el = d.createElement('div'); el.className = 'sf-backdrop'; el.setAttribute('data-sf-modal', '');
    el.innerHTML = '<div class="sf-modal" role="dialog" aria-modal="true" aria-labelledby="sf-title"><div class="sf-head"><h3 id="sf-title">زيارات مصدرها غير معروف</h3>' +
      '<button type="button" class="sf-x" data-sf-close aria-label="قفل">✕</button></div>' +
      '<div class="sf-tools"><div class="sf-pills" role="group" aria-label="أنهي زيارات">' + SCOPES.map(function (f) { return '<button type="button" class="sf-pill" data-sf-scope="' + f[0] + '">' + f[1] + '</button>'; }).join('') + '</div>' +
      '<div class="sf-pills" role="group" aria-label="فلتر">' + FILTERS.map(function (f) { return '<button type="button" class="sf-pill" data-sf-filter="' + f[0] + '">' + f[1] + '</button>'; }).join('') +
      '</div><input type="search" class="sf-q" data-sf-q placeholder="ابحث باسم المريض أو رقم الملف أو التليفون أو رقم الزيارة أو الدكتور" aria-label="بحث"></div><div data-sf-body></div></div>';
    el.addEventListener('click', function (e) { if (e.target === el) close(); });
    el.querySelector('[data-sf-close]').onclick = close;
    el.querySelectorAll('[data-sf-filter]').forEach(function (b) { b.onclick = function () { st.filter = b.getAttribute('data-sf-filter'); load(); }; });
    el.querySelectorAll('[data-sf-scope]').forEach(function (b) { b.onclick = function () { st.scope = b.getAttribute('data-sf-scope'); load(); }; });
    var qi = el.querySelector('[data-sf-q]'); qi.oninput = function () { clearTimeout(st.timer); st.timer = setTimeout(function () { st.q = qi.value.trim(); load(); }, 300); };
    d.body.appendChild(el); st.el = el; d.addEventListener('keydown', onKey); el.querySelector('[data-sf-close]').focus();
    return load();
  }

  /* ---------- the request (card 3) ---------- */
  function closeReq() { var r = d.querySelector('[data-sf-req]'); if (r) r.remove(); }
  /* own = {label}: a reception-only login correcting the visit it opened in its own open shift (owner 2026-12-24, mig 20261224170000), opened from
     «في غلطة» ← «مصدر غلط». Corrected at once when the doctor's fee stays the same; a fee that would change goes to المدير المالي first. */
  function direct(appointmentId) { return rpc('direct_check', { appointment_id: appointmentId }).then(function (x) { return !!(x && x.direct); }, function () { return false; }); }
  function request(appointmentId, suggest, own) {
    closeReq();
    var row = own ? {} : st.data && (st.data.rows || []).find(function (x) { return x.appointment_id === appointmentId; }) || {};
    var el = d.createElement('div'); el.className = 'sf-backdrop sf-req-back'; el.setAttribute('data-sf-req', '');
    el.innerHTML = '<form class="sf-modal sf-req" role="dialog" aria-modal="true" aria-labelledby="sf-req-title"><div class="sf-head"><h3 id="sf-req-title">تصحيح المصدر</h3>' +
      '<button type="button" class="sf-x" data-sf-req-close aria-label="قفل">✕</button></div>' +
      (own ? '<div class="sf-row"><div class="sf-main"><b>' + esc(own.label || '') + '</b></div></div>' : '<div class="sf-row"><span class="sf-no">#' + esc(row.visit_no) + '</span><div class="sf-main"><b>' + esc(row.patient || '') + '</b>' + (row.service ? ' · ' + esc(row.service) : '') +
      '<small>' + esc(day(row.starts_at)) + ' · ' + num(row.amount) + ' جنيه · المصدر دلوقتي: <span class="sf-t">' + esc(row.source_label || (row.source ? label(row.source) : 'غير معروف')) + '</span></small></div></div>') +
      (row.void_pending ? '<p class="sf-warn">على الزيارة دي طلب إلغاء مفتوح. لو السبب إن المريض جه من منصة، صحّح المصدر هنا واطلب من المدير المالي يرفض طلب الإلغاء.</p>' : '') +
      '<fieldset class="sf-src"><legend>المصدر الصح <b class="sf-req-star">*</b></legend><input type="hidden" name="source" value="' + esc(suggest) + '"><div class="sf-grid">' +
      SOURCES.map(function (o) { return '<button type="button" class="sf-sb' + (o[2] ? ' is-plat' : '') + '" data-sf-src="' + o[0] + '" aria-pressed="false">' + esc(o[1]) + '</button>'; }).join('') + '</div></fieldset>' +
      /* owner 2026-12-10 «نضيف في تصحيح المصدر خانة حالة الطبيب» (mig 20261210900000): «تحويل من دكتور» needs the doctor whose case it is */
      '<label class="sf-lab" data-sf-case hidden><span>الدكتور صاحب الحالة <b class="sf-req-star">*</b></span><select name="case_provider_id" data-sf-case-doc data-searchable aria-label="الدكتور صاحب الحالة"><option value="">اختار الدكتور</option></select>' +
      '<small class="sf-case-hint">لو هو نفس الدكتور اللي عمل الخدمة، أتعابه بتتحسب بنسبة «مريض الدكتور نفسه» اللي في عقده.</small></label>' +
      '<label class="sf-lab"><span>السبب <b class="sf-req-star">*</b></span><textarea name="reason" rows="2" maxlength="300" placeholder="مثلاً: المريض قال إنه حجز من كلينيدو، والحجز اتسجل غلط"></textarea></label>' +
      '<p class="sf-safe">' + (own ? '✓ الفاتورة والتحصيل زي ما هم. المصدر بيتصلّح فورًا والمدير المالي يراجعه بعدين. لو التصليح هيغيّر أتعاب الدكتور، بيتبعت للمدير المالي يوافق الأول.' : '✓ الفاتورة والتحصيل زي ما هم — مش محتاج تلغي الزيارة. لو الخدمة اتنفذت، أتعاب الدكتور هتتحسب تاني على المصدر الجديد لما المدير المالي يعتمد (قيد تصحيح لوحده، من غير تعديل بالإيد).') + '</p>' +
      '<p class="sf-err" data-sf-req-err role="alert" hidden></p>' +
      '<div class="sf-acts"><button type="button" class="btn" data-sf-req-back>رجوع</button><button type="submit" class="btn btn-primary" data-sf-send>' + (own ? 'صلّح دلوقتي' : 'ابعت للمدير المالي') + '</button></div></form>';
    var f = el.querySelector('form'), src = f.elements.source, err = el.querySelector('[data-sf-req-err]');
    var caseBox = f.querySelector('[data-sf-case]'), caseSel = f.querySelector('[data-sf-case-doc]'), docsLoaded = false;
    function loadDocs() {
      if (docsLoaded) return; docsLoaded = true;
      rpc('case_doctors', {}).then(function (x) {
        caseSel.innerHTML = '<option value="">اختار الدكتور</option>' + ((x && x.doctors) || []).map(function (o) { return '<option value="' + esc(o.id) + '">' + esc(o.name) + (o.department ? ' — ' + esc(o.department) : '') + '</option>'; }).join('');
        if (w.SSMPDSelectSearch && w.SSMPDSelectSearch.scan) try { w.SSMPDSelectSearch.scan(caseBox); } catch (_) {}
      }, function (x) { docsLoaded = false; err.textContent = x && x.message || 'تعذر تحميل الدكاترة'; err.hidden = false; });
    }
    function paint() { f.querySelectorAll('[data-sf-src]').forEach(function (b) { var on = b.getAttribute('data-sf-src') === src.value; b.classList.toggle('is-on', on); b.setAttribute('aria-pressed', String(on)); });
      caseBox.hidden = src.value !== 'doctor_referral'; if (!caseBox.hidden) loadDocs(); }
    f.querySelectorAll('[data-sf-src]').forEach(function (b) { b.onclick = function () { src.value = b.getAttribute('data-sf-src'); paint(); }; });
    paint();
    el.querySelector('[data-sf-req-close]').onclick = closeReq; el.querySelector('[data-sf-req-back]').onclick = closeReq;
    el.addEventListener('click', function (e) { if (e.target === el) closeReq(); });
    f.onsubmit = function (e) {
      e.preventDefault(); err.hidden = true;
      var reason = String(f.elements.reason.value || '').trim();
      if (!src.value) { err.textContent = 'اختار المصدر الصح'; err.hidden = false; return; }
      if (reason.length < (own ? 5 : 3)) { err.textContent = own ? 'اكتب السبب (5 حروف على الأقل)' : 'اكتب السبب (٣ حروف على الأقل)'; err.hidden = false; return; }
      if (src.value === 'doctor_referral' && !caseSel.value) { err.textContent = 'اختار الدكتور صاحب الحالة'; err.hidden = false; return; }
      var sb = f.querySelector('[data-sf-send]'); sb.disabled = true;
      var pl = { appointment_id: appointmentId, source: src.value, reason: reason, token: uuid() };
      if (src.value === 'doctor_referral') pl.case_provider_id = caseSel.value;
      rpc('request', pl)
        .then(function (r) {
          closeReq();
          if (own) { toast(r && r.direct ? 'المصدر اتصلّح ✓' : 'أتعاب الدكتور هتتغيّر' + (r && r.new_fee != null ? ' من ' + num(r.old_fee) + ' لـ ' + num(r.new_fee) + ' جنيه' : '') + '، فالتصليح اتبعت للمدير المالي يوافق عليه'); return null; }
          toast('اتبعت طلب التصحيح للمدير المالي'); return load(); },
          function (x) { err.textContent = x && x.message || 'حصل خطأ'; err.hidden = false; sb.disabled = false; });
    };
    d.body.appendChild(el); try { el.querySelector('[data-sf-src]').focus(); } catch (e) {}
    return el;
  }

  /* ---------- the entry button next to «حجز موعد» ---------- */
  function decorate() {
    if (!allowed()) return;
    d.querySelectorAll('[data-rx-action="book"]').forEach(function (b) {
      if (b.getAttribute('data-id') || b.closest('.rx-modal, [data-sf-modal]') || !b.parentNode || b.parentNode.querySelector(':scope > [data-sf-open]')) return;
      var x = d.createElement('button'); x.type = 'button'; x.className = 'btn sf-open'; x.setAttribute('data-sf-open', ''); x.setAttribute('aria-label', 'زيارات مصدرها غير معروف'); x.title = 'زيارات مصدرها غير معروف';
      /* owner 2026-12-06 «الزرار دا مبوظ عرض الشاشة علي الموبايل»: on a narrow screen only 🔎 shows (source-fix.css), the name stays in aria-label / title */
      x.innerHTML = '<span class="sf-open-i" aria-hidden="true">🔎</span><span class="sf-open-t"> زيارات مصدرها غير معروف</span>';
      x.onclick = open; b.after(x);
    });
  }
  var obs = null;
  function start() { decorate(); if (obs || !w.MutationObserver) return; obs = new MutationObserver(function () { decorate(); }); obs.observe(d.documentElement, { childList: true, subtree: true }); }
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
  w.SSMPDSourceFix = { open: open, close: close, request: request, direct: direct, decorate: decorate, sources: SOURCES };
})(window, document);
