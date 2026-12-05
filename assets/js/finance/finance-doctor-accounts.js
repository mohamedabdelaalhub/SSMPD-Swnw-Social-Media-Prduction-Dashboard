/* «حساب الأطباء» tab + HR staff picker for the doctor contract form.
   - New finance tab "doctor-accounts" (registered in finance-cash.js, group "الصرف والمستحقات"): lists ONLY doctors that have an account, with balance / payable now / waiting for collection,
     a click opens the existing doctor statement (action "doctor-statement" of finance-doctors.js, nothing re-implemented here).
   - Contract form: «كود الطبيب الثابت» is no longer typed; a picker of HR staff fills code + name (manual entry stays as an explicit fallback for doctors that are not in HR).
   - "Doctors needing a contract": HR doctors with no pending/active contract, with a button that opens the contract form prefilled.
   Read-only: uses db.financeDoctorAccounts() / db.financeHrStaff() (migration 20261108270000, not applied until the owner approves). Chains onto SSMPDFinanceControls like finance-channels.js does. */
(function () {
  'use strict';
  var prior = window.SSMPDFinanceControls;
  if (!prior) return;
  var TTL = 30000, TAB = 'doctor-accounts';
  var cache = null, cacheAt = 0, loading = false /* in-flight promise or false */, filterKey = 'all', nameFilter = '', presetPerson = null;
  var STATUS = { active: 'نشط', on_leave: 'في إجازة', needs_setup: 'يحتاج إعداد', ended: 'منتهي' };
  var KIND = { doctor: 'طبيب', both: 'طبيب وموظف', employee: 'موظف', unclassified: 'غير مصنف' };

  function db() { return window.SSMPDDb; }
  function call(name) {
    var d = db();
    if (!d || typeof d[name] !== 'function') return Promise.resolve({ ok: false, missing: true });
    return Promise.resolve().then(function () { return d[name](); }).then(function (v) { return { ok: true, v: v || {} }; }, function (e) { return { ok: false, error: e }; });
  }
  function sig(c) { return JSON.stringify([c.acc.ok && c.acc.v.doctors, c.hr.ok && c.hr.v.people, c.acc.ok, c.hr.ok]); }

  /** Re-draw the finance section through the workspace's own navigation (buttons get bound by the workspace). Never while a dialog is open. */
  function redraw(tabId) {
    var cash = window.SSMPDFinanceCash;
    if (!cash || typeof cash.navigate !== 'function' || document.querySelector('.fc-modal')) return;
    if (!document.querySelector('[data-da-tab="' + tabId + '"]')) return;
    cash.navigate(tabId);
  }
  /** One request at a time; resolves with {changed}. */
  function fetchAll() {
    if (loading) return loading;
    loading = Promise.all([call('financeDoctorAccounts'), call('financeHrStaff')]).then(function (r) {
      var next = { acc: r[0], hr: r[1] }, changed = !cache || sig(next) !== sig(cache);
      cache = next; cacheAt = Date.now(); loading = false;
      paintBadges();
      return { changed: changed };
    }, function () { loading = false; return { changed: false }; });
    return loading;
  }
  function ensure(tabId, force) {
    if (loading) return;
    if (!force && cache && Date.now() - cacheAt < TTL) return;
    fetchAll().then(function (r) { if (r.changed || force) redraw(tabId); });
  }

  /* ---- notification badge: number of HR doctors without a contract.
     Loaded once when the finance entry first appears, then at most once per hour (HOUR timer below, nothing shorter, no realtime), and re-read after a contract is created (see act). */
  var HOUR = 60 * 60 * 1000, started = false;
  var BADGE_HOSTS = '#tabs-bar [data-tab="accounting"],[data-goto="accounting"],[data-fc-group="dues"],[data-fc-tab="doctor-accounts"]';
  function needCount() { return cache && cache.hr.ok ? doctorsNeedingContract().length : 0; }
  function paintBadges() {
    var n = needCount(), hosts = document.querySelectorAll(BADGE_HOSTS);
    [].forEach.call(hosts, function (host) {
      var b = host.querySelector(':scope > [data-da-badge]');
      if (!n) { if (b) b.remove(); return; }
      if (!b) {
        b = document.createElement('span'); b.setAttribute('data-da-badge', '');
        b.setAttribute('style', 'display:inline-block;background:#D0402A;color:#fff;border-radius:10px;font-size:11px;line-height:1.4;padding:0 6px;margin-inline-start:6px;font-weight:600');
        host.appendChild(b);
      }
      var t = n > 99 ? '99+' : String(n), label = n + ' طبيب في الموارد البشرية ملهمش عقد';
      if (b.textContent !== t) b.textContent = t;
      if (b.getAttribute('title') !== label) { b.setAttribute('title', label); b.setAttribute('aria-label', label); }
    });
  }
  var painting = false;
  function onDomChange() {
    if (painting) return; painting = true;
    Promise.resolve().then(function () {
      painting = false;
      if (!started && document.querySelector('#tabs-bar [data-tab="accounting"],[data-goto="accounting"]')) { started = true; fetchAll(); }
      paintBadges();
    });
  }
  if (typeof MutationObserver === 'function' && document.body) new MutationObserver(onDomChange).observe(document.body, { childList: true, subtree: true });
  setInterval(function () { if (started && document.querySelector('#tabs-bar [data-tab="accounting"],[data-goto="accounting"]')) fetchAll(); }, HOUR);
  onDomChange();

  /* doctors the owner flagged «تجريبي» are hidden from every list and count (owner «نخفيه من القوايم» 2026-11-30) */
  function testKeys() { return window.SSMPDDoctorTestKeys ? window.SSMPDDoctorTestKeys() : []; }
  function doctorsNeedingContract() {
    if (!cache || !cache.hr.ok) return [];
    var t = testKeys();
    return (cache.hr.v.people || []).filter(function (p) { return p.needs_contract && (p.kind === 'doctor' || p.kind === 'both') && t.indexOf(p.contract_key) < 0; });
  }
  function needsHtml(d, h) {
    var list = doctorsNeedingContract(), e = h.esc, b = h.btn;
    if (!list.length) return '';
    return '<div class="fc-da-needs" data-da-needs><h4>أطباء مسجلين في الموارد البشرية وملهمش عقد (' + list.length + ')</h4><p class="fc-note">الأطباء دول اتسجلوا في الموارد البشرية ولسه مفيش لهم عقد أتعاب. اضغط «إعداد عقد» يفتح نموذج العقد باسمهم وكودهم جاهزين، وتكمّل القسم والخدمات والنسبة.</p>' +
      h.table(['الطبيب', 'الكود في الموارد البشرية', 'القسم', 'الوظيفة', 'الحالة', 'الإجراء'], list.map(function (p) {
        return [e(p.full_name), e(p.contract_key), e(p.department || '—'), e(p.job_title || '—'), e(STATUS[p.status] || p.status), d.can_create ? b('doctor-contract-for', p.person_id, 'إعداد عقد') : 'تحتاج صلاحية الإنشاء'];
      })) + '</div>';
  }

  /* help 279 (owner «طبقه», mockup doctor-accounts-plain): three numbers per doctor, no code column, one statement button,
     «اصرف» (invoice-linked dues) and, in the row menu, «صرف من الرصيد» for opening / legacy balances that have no invoices
     (finance chat: the generic doctor_payout request is still needed for those). The name button stays first (applyFilter reads it). */
  function accountsRows(rows, h, d) {
    var e = h.esc, b = h.btn, m = h.money;
    return h.table(['الدكتور', 'يتصرف له دلوقتي', 'مستني فلوس', 'اتصرف له', ''], rows.map(function (r) {
      var legacy = !r.doctor_name || r.doctor_name === r.doctor_key, name = legacy ? 'حساب دكتور قديم' : r.doctor_name;
      var notes = [];
      if (legacy) notes.push('مفيش اسم محفوظ — رقمه القديم ' + r.doctor_key);
      if (!r.has_active_contract) notes.push('مفيش عقد معتمد');
      if (Number(r.pending_payouts)) notes.push('طلب صرف ' + m(r.pending_payouts) + ' مستني الاعتماد');
      var wait = '<span class="fc-da-wait">' + m(r.waiting) + '</span>' + (Number(r.waiting_invoices) ? '<small class="fc-sub">' + Number(r.waiting_invoices) + ' فاتورة</small>' : '');
      var acts = b('doctor-statement', r.doctor_key, 'كشف الحساب') + (d && d.can_create && Number(r.payable_now) > 0 ? ' ' + b('doctor-dues', r.doctor_key, 'اصرف') : '') +
        (d && d.can_create ? '<details class="fc-da-more"><summary aria-label="اختيارات تانية">⋯</summary>' + b('open-disbursement', 'doctor_payment', 'صرف من الرصيد (من غير فواتير)') + '<small class="fc-sub">للأرصدة القديمة والافتتاحية</small></details>' : '');
      return [b('doctor-statement', r.doctor_key, name).replace('btn ghost sm', 'fc-da-name') + (notes.length ? '<small class="fc-sub">' + e(notes.join(' · ')) + '</small>' : ''),
        '<strong class="fc-da-now">' + m(r.payable_now) + '</strong>', wait, m(r.paid_out), '<span class="fc-da-acts">' + acts + '</span>'];
    }));
  }
  function accountsPanel(d, h) {
    var e = h.esc, m = h.money, b = h.btn;
    ensure(TAB);
    var html = '<div data-da-tab="' + TAB + '"><details class="fc-explain"><summary>إزاي بتتحسب؟</summary><p>الأطباء اللي ليهم حساب فعلي بس (أتعاب مستحقة أو مصروفات أو رصيد افتتاحي أو رصيد غير صفر). اضغط على اسم الطبيب لفتح كشف حسابه بالتفصيل. «مستحق للصرف الآن» = الرصيد بعد خصم أتعاب الفواتير اللي لسه ماتسددتش بالكامل، وهو نفس الرقم في كشف الدكتور.</p></details><div class="fc-actions">' +
      b('doctor-accounts-refresh', '', 'تحديث') + '</div>';
    if (!cache) return html + '<p role="status">جاري تحميل حسابات الأطباء…</p></div>';
    if (!cache.acc.ok) {
      var em = String((cache.acc.error && cache.acc.error.message) || ''), denied = /صلاحية|permission|42501/i.test(em);
      return html + '<p role="alert">' + (denied ? e(em) : 'تعذر تحميل حسابات الأطباء. الميزة تحتاج تطبيق تحديث قاعدة البيانات أولًا.') + '</p></div>';
    }
    var tks = testKeys(), rows = (cache.acc.v.doctors || []).filter(function (r) { return tks.indexOf(r.doctor_key) < 0; }), now = rows.reduce(function (s, r) { return s + Number(r.payable_now || 0); }, 0), wait = rows.reduce(function (s, r) { return s + Number(r.waiting || 0); }, 0),
      owed = rows.filter(function (r) { return Number(r.payable_now) > 0; }).length;
    html += '<div class="fc-st-cards fc-da-kpis"><div class="fc-st-card"><span>أطباء ليهم حساب</span><strong>' + rows.length + '</strong><small>من غير الأرصدة الصفر</small></div><div class="fc-st-card ok"><span>يتصرف دلوقتي</span><strong>' + m(now) + '</strong><small>' + (owed === 1 ? 'طبيب واحد' : owed + ' أطباء') + '</small></div><div class="fc-st-card wait"><span>مستني فلوس المريض أو التأمين</span><strong>' + m(wait) + '</strong><small>أتعاب فواتير لسه ماتسددتش</small></div></div>';
    html += '<div class="fc-filter-bar">' + [['all', 'الكل (' + rows.length + ')'], ['owed', 'ليهم فلوس دلوقتي (' + owed + ')'], ['waiting', 'مستنيين تحصيل']].map(function (c) {
      return '<button type="button" class="btn ghost sm fc-chip' + (filterKey === c[0] ? ' active' : '') + '" data-da-filter="' + c[0] + '">' + e(c[1]) + '</button>';
    }).join(' ') + '<input type="search" class="fc-name-filter" data-da-name placeholder="ابحث باسم الدكتور" value="' + e(nameFilter) + '"></div>';
    html += '<div class="fc-da-table">' + (rows.length ? accountsRows(rows, h, d) : '<p>مفيش أطباء ليهم حساب لسه.</p>') + '</div>';
    /* owner 2026-11-18: the «ملهمش عقد» list lives in «عقود الأطباء والموظفين» only; here just a one-line pointer to it */
    /* owner 2026-11-30: the pointer names the doctors (first 3 + «+N») and opens «عقود الأطباء والموظفين» on «من غير عقد» */
    if (document.querySelector('.acs') && doctorsNeedingContract().length) html += (function (list) { var n = list.length, names = list.slice(0, 3).map(function (p) { return p.full_name; }).join('، ') + (n > 3 ? ' +' + (n - 3) : '');
      return '<p class="fc-note fc-da-pointer" data-da-pointer>' + (n === 1 ? 'طبيب واحد مسجل في الموارد البشرية وملوش عقد لسه: ' : n === 2 ? 'طبيبين مسجلين في الموارد البشرية وملهمش عقد لسه: ' : n + ' أطباء مسجلين في الموارد البشرية وملهمش عقد لسه: ') + '<b>' + e(names) + '</b> <button type="button" class="btn ghost sm" data-da-nocontract>افتح «من غير عقد» في عقود الأطباء والموظفين</button></p>'; })(doctorsNeedingContract());
    else html += needsHtml(d, h);
    Promise.resolve().then(applyFilter);
    return html + '</div>';
  }

  /* «حساب الأطباء» — new look (owner «موافق على تصميم Lovable، خلينا نجربه» 2026-11-30; mockups docs/ui-references/mockups/20261130/
     doctor-accounts-lovable-390.jpg + doctor-accounts-claude-mockup.png; help 417). Display only — same data, same actions, same RPCs:
     4 numbers (zero = grey), tabs with counts (الأطباء / القنوات والمنصات / مستحقات المنصات والجهات / فواتير بقناة حجز — the period lists
     moved here from «عقود الأطباء والموظفين» live in them, nothing removed), a quiet «ملهمش عقد» line with «اعمل عقد ←», chips + search, one row per
     doctor (a table on the computer, a card with a grey 3-number box on the phone); «اصرف» only when «يتصرف له دلوقتي» > 0. */
  var daTab = 'doctors';
  function deptOf() { var o = {}; (cache && cache.hr.ok ? cache.hr.v.people || [] : []).forEach(function (p) { if (p.contract_key) o[p.contract_key] = p.department || ''; }); return o; }
  function accountsPanelV2(d, h) {
    var e = h.esc, m = h.money, b = h.btn;
    ensure(TAB);
    var how = '<details class="fc-explain dav2-how" data-dav2-how><summary aria-label="إزاي بتتحسب؟" title="إزاي بتتحسب؟">؟</summary><div class="dav2-pop"><button type="button" class="dav2-x" data-dav2-x aria-label="اقفل الشرح">✕</button><p>الأطباء اللي ليهم حساب فعلي بس (أتعاب مستحقة أو مصروفات أو رصيد افتتاحي أو رصيد غير صفر). اضغط على اسم الطبيب لفتح كشف حسابه بالتفصيل. «مستحق للصرف الآن» = الرصيد بعد خصم أتعاب الفواتير اللي لسه ماتسددتش بالكامل، وهو نفس الرقم في كشف الدكتور.</p></div></details>';
    var html = '<div data-da-tab="' + TAB + '" class="dav2" data-dav2>' + how + '<p class="dav2-lead" data-dav2-lead>مين ليه مستحق دلوقتي، ومين مستني تحصيل، وكشف حساب كل دكتور.</p>' +
      '<span hidden>' + b('doctor-accounts-refresh', '', 'تحديث') + '</span>';
    if (!cache) return html + '<p role="status">جاري تحميل حسابات الأطباء…</p></div>';
    if (!cache.acc.ok) {
      var em = String((cache.acc.error && cache.acc.error.message) || ''), denied = /صلاحية|permission|42501/i.test(em);
      return html + '<p role="alert">' + (denied ? e(em) : 'تعذر تحميل حسابات الأطباء. الميزة تحتاج تطبيق تحديث قاعدة البيانات أولًا.') + '</p></div>';
    }
    var tks = testKeys(), rows = (cache.acc.v.doctors || []).filter(function (r) { return tks.indexOf(r.doctor_key) < 0; }), dept = deptOf();
    var sum = function (k) { return rows.reduce(function (s, r) { return s + Number(r[k] || 0); }, 0); }, now = sum('payable_now'), wait = sum('waiting'), paid = sum('paid_out'),
      owed = rows.filter(function (r) { return Number(r.payable_now) > 0; }).length, waitN = rows.filter(function (r) { return Number(r.waiting) > 0; }).length,
      waitInv = sum('waiting_invoices');
    var kpi = function (label, val, cls, sub, isMoney) { var z = !Number(val); return '<div class="dav2-kpi' + (z ? ' zero' : ' ' + cls) + '"><span>' + e(label) + '</span><b>' + (isMoney ? m(val) : e(val)) + '</b>' + (sub ? '<small>' + e(sub) + '</small>' : '') + '</div>'; };
    html += '<div class="dav2-kpis">' + kpi('أطباء ليهم حساب', rows.length, 'n', 'من غير الأرصدة الصفر') + kpi('يتصرف دلوقتي', now, 'ok', owed === 1 ? 'لطبيب واحد' : 'لـ ' + owed + ' أطباء', true) +
      kpi('مستني فلوس المريض أو التأمين', wait, 'wait', waitInv ? waitInv + ' فاتورة' : '', true) + kpi('اتصرف لهم', paid, 'n', 'إجمالي اللي اتصرف', true) + '</div>';
    var CH = window.SSMPDFinanceChannels, P = CH && CH.parts ? CH.parts(d, h) : null, K = window.SSMPDDoctorContractsKit;
    var tabs = [['doctors', 'الأطباء', rows.length]].concat(P ? [['rules', 'القنوات والمنصات', P.rules.n], ['payables', 'مستحقات المنصات والجهات', P.payables.n], ['allocations', 'فواتير بقناة حجز', P.allocations.n]] : []);
    if (!tabs.some(function (t) { return t[0] === daTab; })) daTab = 'doctors';
    html += '<div class="dav2-tabs" role="tablist" aria-label="أقسام حساب الأطباء">' + tabs.map(function (t) {
      return '<button type="button" role="tab" class="dav2-tab' + (t[2] ? '' : ' zero') + '" data-dav2-tab="' + t[0] + '" aria-selected="' + (daTab === t[0]) + '">' + e(t[1]) + ' <bdi>' + t[2] + '</bdi></button>'; }).join('') + '</div>';
    /* «الأطباء» */
    var need = doctorsNeedingContract(), names = need.slice(0, 3).map(function (p) { return p.full_name; }).join('، ') + (need.length > 3 ? ' +' + (need.length - 3) : '');
    var pane = need.length ? '<p class="dav2-need fc-da-pointer" data-da-pointer><span>⚠ ' + (need.length === 1 ? 'دكتور ملوش عقد: ' : need.length === 2 ? 'دكتورين ملهمش عقد: ' : need.length + ' دكاترة ملهمش عقد: ') + '<b>' + e(names) + '</b></span><button type="button" class="btn ghost sm dav2-need-b" data-da-nocontract>اعمل عقد ←</button></p>' : '';
    pane += '<div class="dav2-bar"><div class="dav2-chips">' + [['all', 'الكل', rows.length], ['owed', 'ليهم فلوس دلوقتي', owed], ['waiting', 'مستنيين تحصيل', waitN]].map(function (c) {
      return '<button type="button" class="dav2-chip fc-chip' + (filterKey === c[0] ? ' active' : '') + '" data-da-filter="' + c[0] + '" aria-pressed="' + (filterKey === c[0]) + '">' + e(c[1]) + ' <bdi>' + c[2] + '</bdi></button>'; }).join('') +
      '</div><input type="search" class="fc-name-filter dav2-q" data-da-name placeholder="ابحث باسم الدكتور" aria-label="ابحث باسم الدكتور" value="' + e(nameFilter) + '"></div>';
    pane += rows.length ? '<div class="dav2-list fc-da-table" data-dav2-list><div class="dav2-head" aria-hidden="true"><span>الدكتور</span><span>يتصرف له دلوقتي</span><span>مستني فلوس</span><span>اتصرف له</span><span></span></div>' + rows.map(function (r) {
      var legacy = !r.doctor_name || r.doctor_name === r.doctor_key, name = legacy ? 'حساب دكتور قديم' : r.doctor_name, notes = [];
      if (legacy) notes.push('مفيش اسم محفوظ — رقمه القديم ' + r.doctor_key); if (!r.has_active_contract) notes.push('مفيش عقد معتمد'); if (Number(r.pending_payouts)) notes.push('طلب صرف ' + m(r.pending_payouts) + ' مستني الاعتماد');
      var num = function (label, v, cls, sub) { return '<div class="dav2-num' + (Number(v) ? ' ' + cls : ' zero') + '"><span>' + label + '</span><b>' + m(v) + '</b>' + (sub ? '<small>' + sub + '</small>' : '') + '</div>'; };
      var acts = (d && d.can_create && Number(r.payable_now) > 0 ? b('doctor-dues', r.doctor_key, 'اصرف').replace('btn ghost sm', 'btn btn-primary sm dav2-pay') : '') + b('doctor-statement', r.doctor_key, '📄 كشف الحساب').replace('btn ghost sm', 'btn ghost sm dav2-stm') +
        (d && d.can_create ? '<details class="fc-da-more dav2-more"><summary aria-label="اختيارات تانية">⋯</summary><div>' + b('open-disbursement', 'doctor_payment', 'صرف من الرصيد (من غير فواتير)') + '<small class="fc-sub">للأرصدة القديمة والافتتاحية</small></div></details>' : '');
      return '<div class="dav2-row" data-da-key="' + e(r.doctor_key) + '"><div class="dav2-who">' + b('doctor-statement', r.doctor_key, name).replace('btn ghost sm', 'fc-da-name dav2-name') + '<small>' + e(dept[r.doctor_key] || '') + '</small>' + (notes.length ? '<small class="fc-sub">' + e(notes.join(' · ')) + '</small>' : '') + '</div>' +
        '<div class="dav2-nums">' + num('يتصرف له دلوقتي', r.payable_now, 'ok') + num('مستني فلوس', r.waiting, 'wait', Number(r.waiting_invoices) ? Number(r.waiting_invoices) + ' فاتورة' : '') + num('اتصرف له', r.paid_out, 'n') + '</div>' +
        '<div class="dav2-acts fc-da-acts">' + acts + '</div></div>';
    }).join('') + '</div><p class="dav2-foot" data-dav2-foot>عرض ' + rows.length + ' من ' + rows.length + ' دكتور</p>' : '<p>مفيش أطباء ليهم حساب لسه.</p>';
    pane += K && K.lowerSections ? '<section class="fc-da-period" data-da-period><h4 class="fc-da-period-h">رصيد الدكتور والفواتير والتسويات — لفترة «من / إلى»</h4>' + K.lowerSections(d, h) + '</section>' : '';
    if (!(document.querySelector('.acs') && need.length)) pane += needsHtml(d, h).replace('data-da-needs', 'data-da-needs hidden');
    html += '<div class="dav2-pane" role="tabpanel" data-dav2-pane="doctors"' + (daTab === 'doctors' ? '' : ' hidden') + '>' + pane + '</div>';
    if (P) ['rules', 'payables', 'allocations'].forEach(function (k) {
      /* the long explanation of each channel list goes into its own «؟» */
      var x = P[k].html.replace(/^<h4>([^<]*)<\/h4>(<p>([\s\S]*?)<\/p>)?/, function (_, t, p2, txt) { return '<div class="dav2-ph"><h4>' + t + '</h4>' + (txt ? '<details class="fc-explain dav2-how"><summary aria-label="شرح ' + t + '">؟</summary><div class="dav2-pop"><button type="button" class="dav2-x" data-dav2-x aria-label="اقفل الشرح">✕</button><p>' + txt + '</p></div></details>' : '') + '</div>'; });
      html += '<div class="dav2-pane" role="tabpanel" data-dav2-pane="' + k + '"' + (daTab === k ? '' : ' hidden') + '>' + x + '</div>';
    });
    Promise.resolve().then(applyFilter);
    return html + '</div>';
  }
  document.addEventListener('click', function (ev) {
    var t = ev.target && ev.target.closest && ev.target.closest('[data-dav2-tab]'); if (t) { daTab = t.getAttribute('data-dav2-tab');
      [].forEach.call(document.querySelectorAll('[data-dav2-tab]'), function (x) { x.setAttribute('aria-selected', String(x === t)); });
      [].forEach.call(document.querySelectorAll('[data-dav2-pane]'), function (p) { p.hidden = p.getAttribute('data-dav2-pane') !== daTab; }); return; }
    var x = ev.target && ev.target.closest && ev.target.closest('[data-dav2-x]'); if (x) { var dd = x.closest('details'); if (dd) dd.open = false; }
  });
  function applyFilter() {
    if (!cache || !cache.acc.ok) return;
    var by = {};
    (cache.acc.v.doctors || []).forEach(function (r) { by[r.doctor_key] = r; });
    var q = String(nameFilter || '').trim().toLowerCase();
    [].forEach.call(document.querySelectorAll('.fc-da-table tbody tr, .dav2-row'), function (tr) {
      var btn = tr.querySelector('[data-id]'), r = by[tr.getAttribute('data-da-key')] || (btn && by[btn.getAttribute('data-id')]);
      if (!r) return;
      var ok = filterKey === 'all' || (filterKey === 'owed' && Number(r.payable_now) > 0) || (filterKey === 'waiting' && Number(r.waiting) > 0);
      if (ok && q) ok = (String(r.doctor_name || '') + ' ' + r.doctor_key).toLowerCase().indexOf(q) >= 0;
      tr.hidden = !ok;
    });
    [].forEach.call(document.querySelectorAll('[data-da-filter]'), function (c) { var on = c.getAttribute('data-da-filter') === filterKey; c.classList.toggle('active', on); c.setAttribute('aria-pressed', String(on)); });
    var foot = document.querySelector('[data-dav2-foot]'); if (foot) { var all = document.querySelectorAll('.dav2-row'), vis = [].filter.call(all, function (x) { return !x.hidden; }).length; foot.textContent = 'عرض ' + vis + ' من ' + all.length + ' دكتور'; }
  }
  if (!window.__fcDoctorAccountsBound) {
    window.__fcDoctorAccountsBound = true;
    document.addEventListener('click', function (ev) {
      var c = ev.target && ev.target.closest && ev.target.closest('[data-da-filter]');
      if (c) { filterKey = c.getAttribute('data-da-filter'); applyFilter(); }
    });
    document.addEventListener('input', function (ev) {
      if (ev.target && ev.target.hasAttribute && ev.target.hasAttribute('data-da-name')) { nameFilter = ev.target.value; applyFilter(); }
    });
  }

  function panel(tab, d, h) {
    /* «عقود الأطباء والموظفين» new look: the period lists (balances, invoice fees, settlements) moved here from the contracts tab */
    if (tab === TAB && window.SSMPDDoctorContractsV2) return accountsPanelV2(d, h);
    if (tab === TAB) { var K = window.SSMPDDoctorContractsKit, extra = window.SSMPDDoctorContractsV2 && K && K.lowerSections ? '<section class="fc-da-period" data-da-period><h4 class="fc-da-period-h">لفترة «من / إلى» اللي فوق</h4>' + K.lowerSections(d, h) + (window.SSMPDFinanceChannels && window.SSMPDFinanceChannels.section ? window.SSMPDFinanceChannels.section(d, h) : '') + '</section>' : ''; return accountsPanel(d, h) + extra; }
    var html = prior.panel(tab, d, h);
    if (tab !== 'doctors') return html;
    ensure('doctors');
    /* the new «عقود الأطباء والموظفين» look lists the HR doctors without a contract at the top of its own list (orange), with «＋ إضافة عقد» */
    return '<div data-da-tab="doctors" hidden></div>' + (window.SSMPDDoctorContractsV2 ? '' : needsHtml(d, h)) + html;
  }

  /* ---- contract form: HR picker instead of a typed code ---- */
  function staffOptionLabel(p) {
    return p.full_name + ' — ' + p.contract_key + (p.department ? ' (' + p.department + ')' : '') + (p.needs_contract ? ' — بدون عقد' : ' — له عقد');
  }
  function enhanceContractForm(h) {
    var form = document.querySelector('.fc-modal form');
    if (!form || !form.elements.doctor_key || !form.elements.doctor_name || form.querySelector('[data-hr-picker]')) return;
    var keyIn = form.elements.doctor_key, nameIn = form.elements.doctor_name, keyLabel = keyIn.closest('label');
    var wrap = document.createElement('div');
    wrap.innerHTML = '<label class="fc-field">اختر الطبيب من الموارد البشرية<select data-hr-picker><option value="">جاري تحميل الموظفين…</option></select></label>' +
      '<label class="fc-check"><input type="checkbox" data-hr-all>عرض باقي الموظفين (ممرضين وغيرهم وغير المصنفين)</label><p class="fc-note" data-hr-note>الكود والاسم بيتملوا تلقائيًا من ملف الموظف في الموارد البشرية.</p>';
    keyLabel.before(wrap);
    var sel = wrap.querySelector('select'), all = wrap.querySelector('[data-hr-all]'), note = wrap.querySelector('[data-hr-note]'), people = [];
    function lock(on) { keyIn.readOnly = on; nameIn.readOnly = on; }
    function fill() {
      var keep = sel.value, list = people.filter(function (p) { return all.checked || p.kind === 'doctor' || p.kind === 'both'; });
      list.sort(function (a, b) { return (b.needs_contract ? 1 : 0) - (a.needs_contract ? 1 : 0) || String(a.full_name).localeCompare(String(b.full_name), 'ar'); });
      sel.innerHTML = '<option value="">اختر الطبيب</option>' + list.map(function (p) { return '<option value="' + h.esc(p.person_id) + '">' + h.esc(staffOptionLabel(p)) + '</option>'; }).join('') + '<option value="__manual">غير مسجل في الموارد البشرية — كتابة الكود والاسم يدويًا</option>';
      if (keep) sel.value = keep;
      pick();
    }
    function pick() {
      var p = people.filter(function (x) { return x.person_id === sel.value; })[0];
      if (p) { keyIn.value = p.contract_key; nameIn.value = p.full_name; lock(true); note.textContent = 'الكود ' + p.contract_key + (p.doctor_key ? ' (مربوط بالموارد البشرية)' : ' (كود الموظف في الموارد البشرية)') + (p.needs_contract ? '' : ' — للطبيب عقود موجودة بالفعل، العقد الجديد يتضاف عليها.'); }
      else if (sel.value === '__manual') { lock(false); note.textContent = 'اكتب كود الطبيب واسمه يدويًا. الأفضل تسجيله في الموارد البشرية أولًا.'; }
      else { keyIn.value = ''; nameIn.value = ''; lock(true); note.textContent = 'اختر الطبيب لتعبئة الكود والاسم.'; }
    }
    sel.onchange = pick; all.onchange = fill;
    lock(true);
    function ready() {
      if (!form.isConnected) return;
      if (!cache || !cache.hr.ok) { sel.innerHTML = '<option value="__manual">كتابة الكود والاسم يدويًا</option>'; sel.value = '__manual'; note.textContent = 'تعذر تحميل قائمة الموارد البشرية (الميزة تحتاج تطبيق تحديث قاعدة البيانات). اكتب الكود والاسم يدويًا.'; lock(false); return; }
      people = (cache.hr.v.people || []).filter(function (p) { return p.status !== 'ended'; });
      if (presetPerson) { var pp = people.filter(function (x) { return x.person_id === presetPerson; })[0]; if (pp && pp.kind !== 'doctor' && pp.kind !== 'both') all.checked = true; }
      fill();
      if (presetPerson) { sel.value = presetPerson; presetPerson = null; pick(); }
    }
    if (cache && Date.now() - cacheAt < TTL) ready();
    else fetchAll().then(ready, ready);
  }

  function act(action, id, d, h) {
    if (action === 'doctor-contract-for') { presetPerson = id; return act('doctor-contract', '', d, h); }
    if (action === 'doctor-contract') {
      var handled = prior.act(action, id, d, h);
      cacheAt = 0; // the HR "needs a contract" list must be re-read after a contract is saved
      if (handled) enhanceContractForm(h);
      return handled;
    }
    if (action === 'doctor-accounts-refresh') { ensure(TAB, true); return true; }
    return prior.act(action, id, d, h);
  }
  document.addEventListener('click', function (ev) {
    var b = ev.target && ev.target.closest && ev.target.closest('[data-da-nocontract]'); if (!b) return;
    var cash = window.SSMPDFinanceCash, V2 = window.SSMPDDoctorContractsV2;
    if (V2) V2.setFilter('nocontract', true);
    if (cash && cash.navigate) cash.navigate('doctors');
  });
  window.SSMPDDoctorAccounts = { refresh: function () { ensure(TAB, true); }, needing: doctorsNeedingContract, people: function () { return cache && cache.hr.ok ? (cache.hr.v.people || []).slice() : []; } };
  window.SSMPDFinanceControls = { panel: panel, act: act, due: prior.due };
})();
