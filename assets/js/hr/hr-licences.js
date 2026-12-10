/* «تراخيص الأطباء» (owner 2026-12-10, mockup #1352 approved «نموذج التراخيص موافق عليه»; migration 20261210950000).
   One type for now: «ترخيص مزاولة المهنة», required for doctors. HR alone enters it (the server decides: can_edit), never their own.
   The expiry date is OPTIONAL: a date copied from the real licence, or the box «الترخيص ده مش مكتوب عليه تاريخ انتهاء».
   Alerts: 30 days + 7 days before, red when expired — alerts only, nothing is blocked. The branch manager sees his branch's doctors.
   Pieces (all through public.hr_licences / hr_licence_notice; nothing is written from the browser except the licence photo):
   - card «ترخيص مزاولة المهنة» in an open doctor file (next to the file facts); in one's own file it is read-only («ترخيصي»);
   - the add / edit / renew window (✕, إلغاء, Esc) with an optional photo / PDF → private bucket «hr-licences»;
   - the HR section «التراخيص»: 4 counters, search by typing, branch + state filters, one row per doctor;
   - openNotice(id): the 🔔 notice opens a small window with the licence and «افتح شاشة التراخيص». */
(function (w, d) {
  'use strict';
  var BUCKET = 'hr-licences', SIGN_S = 120, MAX = 5 * 1024 * 1024, EXT = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'application/pdf': 'pdf' };
  var STATE = { valid: ['ساري', 'green'], no_expiry: ['من غير تاريخ انتهاء', ''], soon: ['', 'orange'], expired: ['', 'red'], missing: ['ناقص', ''] };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function bdi(v) { return '<bdi class="hl-ltr">' + esc(v) + '</bdi>'; }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  async function call(action, payload) {
    var r = await client().rpc('hr_licences', { p_action: action, p_payload: payload || {} });
    if (r.error) throw Error(r.error.message || 'تعذر الحفظ'); return r.data;
  }
  function chip(state, lic) {
    var s = STATE[state] || STATE.missing, t = s[0], n = lic && lic.days_left;
    if (state === 'soon') t = 'باقي ' + n + ' يوم';
    if (state === 'expired') t = 'منتهي من ' + Math.abs(n) + ' يوم';
    return '<span class="calm-status' + (s[1] ? ' ' + s[1] : '') + '" data-hl-state="' + esc(state) + '">' + esc(t) + '</span>';
  }
  function dates(l) {
    if (!l) return '';
    var out = 'رقم ' + bdi(l.number) + ' · ' + esc(l.issuer);
    if (l.issued_on) out += ' · من ' + bdi(l.issued_on);
    out += l.no_expiry ? ' · مفيش تاريخ انتهاء مكتوب على الترخيص' : (l.state === 'expired' ? ' · انتهى ' : ' · لحد ') + bdi(l.expires_on);
    return out;
  }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function viewPhoto(path) {
    return client().storage.from(BUCKET).createSignedUrl(path, SIGN_S).then(function (r) {
      if (r.error || !r.data) throw Error('الصورة مش متاحة');
      w.open(r.data.signedUrl || r.data.signedURL, '_blank', 'noopener');
    }).catch(function (e) { w.alert(e.message || 'الصورة مش متاحة'); });
  }

  // ---- window (✕ / إلغاء / Esc / outside click) ----
  function modal(title, body, onOpen) {
    var o = d.createElement('div'); o.className = 'hl-overlay calm'; o.setAttribute('data-hl-modal', '');
    o.innerHTML = '<div class="hl-modal" role="dialog" aria-modal="true" aria-label="' + esc(title) + '"><div class="hl-mh"><b>' + esc(title) + '</b>' +
      '<button type="button" class="hl-x" data-hl-close aria-label="إغلاق">✕</button></div>' + body + '</div>';
    function close() { d.removeEventListener('keydown', key); o.remove(); }
    function key(ev) { if (ev.key === 'Escape') close(); }
    o.addEventListener('click', function (ev) { if (ev.target === o || ev.target.closest('[data-hl-close]')) close(); });
    d.addEventListener('keydown', key); d.body.appendChild(o);
    if (onOpen) onOpen(o, close);
    return { el: o, close: close };
  }

  // ---- add / edit / renew ----
  function openForm(mode, person, name, lic, done) {
    var l = mode === 'edit' ? lic || {} : {}, title = (mode === 'renew' ? 'تجديد ترخيص — ' : mode === 'edit' ? 'تعديل ترخيص — ' : 'تسجيل ترخيص — ') + name;
    var body = '<form class="hl-form" novalidate>' +
      '<label class="w">نوع الترخيص<input class="calm-input" value="ترخيص مزاولة المهنة" readonly></label>' +
      '<label>الرقم<input class="calm-input" name="number" required maxlength="60" value="' + esc(l.number || '') + '" dir="ltr"></label>' +
      '<label>الجهة<input class="calm-input" name="issuer" maxlength="120" value="' + esc(l.issuer || 'وزارة الصحة') + '"></label>' +
      '<label>تاريخ الإصدار<input class="calm-input" type="date" name="issued_on" value="' + esc(l.issued_on || '') + '"></label>' +
      '<label>تاريخ الانتهاء <span class="hl-opt">(اختياري — من الترخيص نفسه)</span><input class="calm-input" type="date" name="expires_on" value="' + esc(l.expires_on || '') + '"' + (l.no_expiry ? ' disabled' : '') + '></label>' +
      '<label class="w hl-cb"><input type="checkbox" name="no_expiry"' + (l.no_expiry ? ' checked' : '') + '> الترخيص ده مش مكتوب عليه تاريخ انتهاء</label>' +
      '<label class="w">صورة الترخيص (صورة أو PDF، اختياري)<input class="calm-input" type="file" name="file" accept="image/jpeg,image/png,image/webp,application/pdf"></label>' +
      (mode === 'edit' && l.file_path ? '<p class="w hl-note">فيه صورة مرفوعة — لو مختارتش صورة جديدة هتفضل زي ما هي.</p>' : '') +
      '<label class="w">ملاحظة<input class="calm-input" name="note" maxlength="500" placeholder="اختياري" value="' + esc(l.note || '') + '"></label>' +
      '<p class="w hl-note">انقل تاريخ الانتهاء من الترخيص الحقيقي. لو مش مكتوب عليه تاريخ، علّم الخانة — ومفيش تنبيه عليه.</p>' +
      (mode === 'renew' ? '<p class="w hl-note">الترخيص القديم هيتحفظ في السجل، والجديد هيبقى هو الحالي.</p>' : '') +
      '<p class="w hl-err" data-hl-err role="alert" hidden></p>' +
      '<div class="w hl-acts"><button type="submit" class="calm-btn primary" data-hl-save>حفظ</button><button type="button" class="calm-btn quiet" data-hl-close>إلغاء</button></div></form>';
    return modal(title, body, function (o, close) {
      var f = o.querySelector('form'), exp = f.elements.expires_on, box = f.elements.no_expiry, err = o.querySelector('[data-hl-err]');
      box.onchange = function () { exp.disabled = box.checked; if (box.checked) exp.value = ''; };
      f.onsubmit = async function (ev) {
        ev.preventDefault(); err.hidden = true;
        var btn = f.querySelector('[data-hl-save]'), file = f.elements.file.files && f.elements.file.files[0], path = null;
        var payload = { person_id: person, number: f.elements.number.value.trim(), issuer: f.elements.issuer.value.trim(), issued_on: f.elements.issued_on.value,
          expires_on: box.checked ? '' : exp.value, no_expiry: box.checked, note: f.elements.note.value.trim() };
        if (lic && lic.id && mode !== 'add') payload.licence_id = lic.id;
        if (!payload.number) { err.textContent = 'اكتب رقم الترخيص'; err.hidden = false; return; }
        if (!payload.no_expiry && !payload.expires_on) { err.textContent = 'اكتب تاريخ الانتهاء من الترخيص، أو علّم «مش مكتوب عليه تاريخ انتهاء»'; err.hidden = false; return; }
        btn.disabled = true;
        try {
          if (file) {
            if (!EXT[file.type]) throw Error('الملف لازم يبقى صورة (JPG / PNG / WEBP) أو PDF');
            if (file.size > MAX) throw Error('الملف أكبر من 5 ميجا');
            path = person + '/' + uuid() + '.' + EXT[file.type];
            var up = await client().storage.from(BUCKET).upload(path, file, { contentType: file.type, upsert: false });
            if (up.error) throw Error('رفع الصورة ماتمش: ' + (up.error.message || ''));
            payload.file_path = path;
          } else if (mode === 'edit' && l.file_path) payload.file_path = l.file_path;
          var res = await call(mode === 'renew' ? 'renew' : 'save', payload);
          close(); if (done) done(res);
        } catch (e) { err.textContent = e.message || 'تعذر الحفظ'; err.hidden = false; btn.disabled = false; }
      };
    });
  }

  // ---- the card in a doctor file ----
  function drawCard(card, info, reload) {
    var l = info.licence, mine = !info.can_edit && card.getAttribute('data-hl-mine') === '1';
    var h = '<div class="hl-card-h"><b>' + (mine ? 'ترخيصي — ترخيص مزاولة المهنة' : 'ترخيص مزاولة المهنة') + '</b>' + chip(info.state, l) + '</div>';
    h += l ? '<p class="hl-line">' + dates(l) + (l.note ? ' · ' + esc(l.note) : '') + '</p>' : '<p class="hl-line">' + (mine ? 'ترخيصك مش متسجل لسه — ابعت صورته للموارد البشرية.' : 'لسه مش متسجل.') + '</p>';
    var acts = '';
    if (l && l.file_path) acts += '<button type="button" class="calm-btn quiet" data-hl-photo>عرض الصورة</button>';
    if (info.can_edit) acts += l ? '<button type="button" class="calm-btn soft" data-hl-renew>تجديد</button><button type="button" class="calm-btn outline" data-hl-edit>تعديل</button>'
      : '<button type="button" class="calm-btn primary" data-hl-add>+ تسجيل الترخيص</button>';
    if (acts) h += '<div class="hl-acts">' + acts + '</div>';
    if (mine && l) h += '<p class="hl-note">لو ترخيصك اتجدد، ابعت الصورة للموارد البشرية وهي هتسجله.</p>';
    var log = info.log || [], older = info.older || [];
    if (log.length) h += '<details class="hl-log"><summary>سجل التغييرات (' + log.length + ')</summary><ul>' + log.map(function (g) {
      return '<li>' + ({ add: 'تسجيل', edit: 'تعديل', renew: 'تجديد' }[g.action] || g.action) + ' — رقم ' + bdi(g.number) + ' · ' + (g.no_expiry ? 'من غير تاريخ انتهاء' : 'لحد ' + bdi(g.expires_on)) +
        ' <small>(' + esc(g.by) + '، ' + bdi(String(g.at || '').slice(0, 16).replace('T', ' ')) + ')</small></li>'; }).join('') + '</ul></details>';
    if (older.length) h += '<details class="hl-log"><summary>تراخيص قديمة (' + older.length + ')</summary><ul>' + older.map(function (o) { return '<li>' + dates(o) + '</li>'; }).join('') + '</ul></details>';
    card.innerHTML = h;
    var q = function (s) { return card.querySelector(s); };
    if (q('[data-hl-photo]')) q('[data-hl-photo]').onclick = function () { viewPhoto(l.file_path); };
    if (q('[data-hl-add]')) q('[data-hl-add]').onclick = function () { openForm('add', info.person_id, info.full_name, null, reload); };
    if (q('[data-hl-edit]')) q('[data-hl-edit]').onclick = function () { openForm('edit', info.person_id, info.full_name, l, reload); };
    if (q('[data-hl-renew]')) q('[data-hl-renew]').onclick = function () { openForm('renew', info.person_id, info.full_name, l, reload); };
  }
  async function loadCard(card, person) {
    var reload = function () { loadCard(card, person); };
    try {
      var info = person ? await call('person', { person_id: person }) : await call('mine', {});
      if (!card.isConnected) return;
      if (!info || !info.is_doctor) { card.remove(); return; }
      card.hidden = false; drawCard(card, info, reload);
    } catch (e) { card.remove(); }
  }
  function attach(detail) {
    var edit = detail.querySelector('[data-wp="edit"][data-id]'), facts = detail.querySelector('.wp-facts');
    if (!facts || !client()) return;
    var person = edit ? edit.getAttribute('data-id') : '', key = person || 'mine', old = detail.querySelector('[data-hl-card]');
    if (old && old.getAttribute('data-hl-card') === key) return;
    if (old) old.remove();
    var card = d.createElement('section'); card.className = 'hl-card calm'; card.hidden = true;
    card.setAttribute('data-hl-card', key); card.setAttribute('data-hl-mine', person ? '0' : '1');
    var after = detail.querySelector('[data-heb-card]') || facts; after.insertAdjacentElement('afterend', card);
    loadCard(card, person);
  }

  // ---- the HR section «التراخيص» ----
  function mount(shell, active) {
    if (!shell || !active) return;
    var host = d.createElement('div'); host.className = 'calm hl-board'; host.setAttribute('data-hl-board', ''); shell.append(host);
    var data = null, f = { q: '', branch: '', state: '' };
    function norm(s) { return String(s || '').toLowerCase().replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[ً-ْ]/g, ''); }
    function rows() {
      var q = norm(f.q);
      return (data.doctors || []).filter(function (x) {
        if (f.branch && x.branch_id !== f.branch) return false;
        if (f.state && (f.state === 'ok' ? ['valid', 'no_expiry'].indexOf(x.state) < 0 : x.state !== f.state)) return false;
        return !q || norm([x.full_name, x.code, x.department, x.licence && x.licence.number].join(' ')).indexOf(q) >= 0;
      });
    }
    function table() {
      var list = rows();
      if (!list.length) return '<p class="hl-empty">مفيش أطباء بالبحث ده.</p>';
      return '<div class="hl-tw"><table class="hl-t"><thead><tr><th>الطبيب</th><th>الفرع</th><th>رقم الترخيص</th><th>ينتهي</th><th>الحالة</th><th></th></tr></thead><tbody>' + list.map(function (x) {
        var l = x.licence, act = '';
        if (x.can_edit) act = !l ? '<button type="button" class="calm-btn outline" data-hl-act="add" data-id="' + esc(x.person_id) + '">تسجيل الترخيص</button>'
          : (x.state === 'expired' || x.state === 'soon' ? '<button type="button" class="calm-btn soft" data-hl-act="renew" data-id="' + esc(x.person_id) + '">تجديد</button>' : '') +
            '<button type="button" class="calm-btn outline" data-hl-act="edit" data-id="' + esc(x.person_id) + '">تعديل</button>';
        if (l && l.file_path) act += '<button type="button" class="calm-btn quiet" data-hl-act="photo" data-id="' + esc(x.person_id) + '">الصورة</button>';
        return '<tr data-hl-row="' + esc(x.person_id) + '"><td>' + esc(x.full_name) + (x.department ? ' · ' + esc(x.department) : '') + '</td><td data-l="الفرع">' + esc(x.branch_name) + '</td><td data-l="رقم الترخيص">' + (l ? bdi(l.number) : '—') + '</td>' +
          '<td data-l="ينتهي">' + (l && l.expires_on ? bdi(l.expires_on) : (l ? 'من غير تاريخ' : '—')) + '</td><td>' + chip(x.state, l) + '</td><td class="hl-acts">' + act + '</td></tr>';
      }).join('') + '</tbody></table></div>';
    }
    function paint() {
      var c = data.counts || {}, br = data.branches || [];
      host.innerHTML = '<p class="hl-intro">ترخيص مزاولة المهنة لكل الأطباء' + (data.all_branches ? ' في كل الفروع' : ' في فرعك') + '. ' + (data.can_edit ? 'الموارد البشرية بس هي اللي بتسجّل.' : 'للاطلاع بس — التسجيل من الموارد البشرية.') + '</p>' +
        '<div class="hl-kpis"><div class="hl-kpi"><b class="red">' + (c.expired || 0) + '</b><span>منتهي</span></div><div class="hl-kpi"><b class="orange">' + (c.soon || 0) + '</b><span>هينتهي خلال شهر</span></div>' +
        '<div class="hl-kpi"><b>' + (c.ok || 0) + '</b><span>ساري أو من غير تاريخ انتهاء</span></div><div class="hl-kpi"><b class="muted">' + (c.missing || 0) + '</b><span>طبيب من غير ترخيص متسجل</span></div></div>' +
        '<div class="hl-tools"><label class="hl-search"><svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/></svg><input type="search" data-hl-q placeholder="دوّر بالاسم أو الكود أو رقم الترخيص" value="' + esc(f.q) + '" aria-label="بحث"></label>' +
        (br.length > 1 ? '<select class="calm-input" data-hl-branch aria-label="الفرع" data-ss-off><option value="">كل الفروع</option>' + br.map(function (b) { return '<option value="' + esc(b.id) + '"' + (f.branch === b.id ? ' selected' : '') + '>' + esc(b.name) + '</option>'; }).join('') + '</select>' : '') +
        '<select class="calm-input" data-hl-state-f aria-label="الحالة" data-ss-off><option value="">كل الحالات</option>' + [['expired', 'منتهي'], ['soon', 'هينتهي خلال شهر'], ['ok', 'ساري'], ['no_expiry', 'من غير تاريخ انتهاء'], ['missing', 'ناقص']].map(function (o) {
          return '<option value="' + o[0] + '"' + (f.state === o[0] ? ' selected' : '') + '>' + o[1] + '</option>'; }).join('') + '</select></div>' +
        '<div data-hl-table>' + table() + '</div>';
      var qi = host.querySelector('[data-hl-q]');
      qi.oninput = function () { f.q = qi.value; host.querySelector('[data-hl-table]').innerHTML = table(); wire(); };
      var bs = host.querySelector('[data-hl-branch]'); if (bs) bs.onchange = function () { f.branch = bs.value; host.querySelector('[data-hl-table]').innerHTML = table(); wire(); };
      var ss = host.querySelector('[data-hl-state-f]'); ss.onchange = function () { f.state = ss.value; host.querySelector('[data-hl-table]').innerHTML = table(); wire(); };
      wire();
    }
    function wire() {
      host.querySelectorAll('[data-hl-act]').forEach(function (b) {
        b.onclick = function () {
          var x = data.doctors.find(function (y) { return y.person_id === b.getAttribute('data-id'); }); if (!x) return;
          if (b.getAttribute('data-hl-act') === 'photo') return viewPhoto(x.licence.file_path);
          openForm(b.getAttribute('data-hl-act'), x.person_id, x.full_name, x.licence, load);
        };
      });
    }
    async function load() {
      host.setAttribute('aria-busy', 'true');
      try { data = await call('board', {}); if (host.isConnected) paint(); }
      catch (e) { host.innerHTML = '<p class="hl-empty">' + esc(/hr_licences|schema cache|PGRST202/.test(e.message) ? 'شاشة التراخيص لسه مش متفعّلة على قاعدة البيانات' : e.message) + '</p>'; }
      host.removeAttribute('aria-busy');
    }
    load();
  }

  // ---- 🔔 notice ----
  async function openNotice(id, goBoard) {
    var r = await client().rpc('hr_licence_notice', { p_id: id });
    if (r.error || !r.data) { w.alert((r.error && r.error.message) || 'الإشعار مش متاح'); return; }
    var x = r.data, l = x.licence || {};
    var body = '<p class="hl-line"><b>' + esc(x.own ? 'ترخيصك' : x.full_name) + '</b> ' + chip(l.state, l) + '</p><p class="hl-line">' + dates(l) + '</p>' +
      (x.current ? '' : '<p class="hl-note">الترخيص ده اتجدد خلاص.</p>') +
      (x.own ? '<p class="hl-note">ابعت صورة الترخيص الجديد للموارد البشرية وهي هتسجله.</p>' : '<p class="hl-note">ده تنبيه بس — الجدولة شغالة عادي.</p>') +
      '<div class="hl-acts">' + (x.can_open_board && goBoard ? '<button type="button" class="calm-btn primary" data-hl-go>افتح شاشة التراخيص</button>' : '') +
      '<button type="button" class="calm-btn quiet" data-hl-close>قفل</button></div>';
    modal('ترخيص مزاولة المهنة', body, function (o, close) { var g = o.querySelector('[data-hl-go]'); if (g) g.onclick = function () { close(); goBoard(); }; });
  }

  function style() {
    if (d.getElementById('hl-style')) return;
    var st = d.createElement('style'); st.id = 'hl-style';
    st.textContent = '.hrn-row.is-red{border-inline-start:4px solid var(--calm-red,#D0402A)}.hl-ltr{direction:ltr;unicode-bidi:isolate;white-space:nowrap}' +
      '.hl-card{margin:10px 0;padding:12px 14px;border:1px solid var(--calm-line,#d8dee8);border-radius:12px;background:var(--calm-card,#fff)}' +
      '.hl-card-h{display:flex;flex-wrap:wrap;align-items:center;gap:8px 12px}.hl-line{margin:6px 0;font-size:13px;line-height:1.8;color:var(--calm-ink-2,#3b4656)}' +
      '.hl-acts{display:flex;flex-wrap:wrap;gap:8px;align-items:center}.hl-note{margin:6px 0;font-size:12px;line-height:1.8;color:var(--calm-ink-3,#5b6675)}' +
      '.hl-log{margin-top:6px;font-size:13px}.hl-log ul{margin:6px 0 0;padding-inline-start:18px}.hl-log li{margin:2px 0}' +
      '.hl-overlay{position:fixed;inset:0;z-index:2147482000;background:rgba(22,33,46,.45);display:flex;align-items:center;justify-content:center;padding:16px}' +
      '.hl-modal{background:#fff;border-radius:20px;max-width:560px;width:100%;max-height:calc(100vh - 32px);overflow:auto;padding:18px;box-sizing:border-box}' +
      '.hl-mh{display:flex;align-items:center;gap:10px;margin-bottom:12px}.hl-mh b{flex:1;font-size:16px}' +
      '.hl-x{width:40px;height:40px;border-radius:10px;border:1px solid var(--calm-line,#d8dee8);background:#fff;font-size:20px;line-height:1;cursor:pointer}' +
      '.hl-form{display:grid;grid-template-columns:1fr 1fr;gap:12px}.hl-form label{display:flex;flex-direction:column;gap:6px;font-size:12px;color:var(--calm-ink-2,#3b4656)}' +
      '.hl-form .w{grid-column:1/-1}.hl-form .hl-cb{flex-direction:row;align-items:center;gap:8px}.hl-opt{font-size:11px;color:var(--calm-ink-3,#5b6675)}' +
      '.hl-err{margin:0;color:var(--calm-red,#D0402A);font-size:13px}' +
      '.hl-kpis{display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin:8px 0}.hl-kpi{background:var(--calm-sunk,#f3f5f8);border-radius:12px;padding:12px}' +
      '.hl-kpi b{display:block;font-size:22px}.hl-kpi b.red{color:var(--calm-red,#D0402A)}.hl-kpi b.orange{color:var(--calm-orange-ink,#b4471a)}.hl-kpi b.muted{color:var(--calm-ink-3,#5b6675)}.hl-kpi span{font-size:12px;color:var(--calm-ink-3,#5b6675)}' +
      '.hl-tools{display:flex;flex-wrap:wrap;gap:8px;margin:12px 0}.hl-search{flex:1;min-width:200px;display:flex;align-items:center;gap:6px;border:1px solid var(--calm-line,#d8dee8);border-radius:999px;padding:0 12px;background:#fff}' +
      '.hl-search input{border:0;outline:0;flex:1;height:38px;background:none;font:inherit}.hl-tools select{width:auto}' +
      '.hl-tw{overflow-x:auto}.hl-t{width:100%;border-collapse:collapse;font-size:13px}.hl-t th{color:var(--calm-ink-3,#5b6675);font-weight:400;font-size:12px;text-align:right;padding:8px 6px;border-bottom:1px solid var(--calm-line,#d8dee8)}' +
      '.hl-t td{padding:8px 6px;border-bottom:1px solid var(--calm-line-2,#eef1f5)}.hl-intro{margin:4px 0;font-size:13px;color:var(--calm-ink-3,#5b6675)}.hl-empty{color:var(--calm-ink-3,#5b6675)}' +
      '@media (max-width:640px){.hl-kpis{grid-template-columns:1fr 1fr}.hl-form{grid-template-columns:1fr}.hl-t thead{display:none}.hl-t tr{display:block;padding:8px 0;border-bottom:1px solid var(--calm-line,#d8dee8)}.hl-t td{display:block;border:0;padding:3px 0}.hl-t td[data-l]::before{content:attr(data-l) ": ";color:var(--calm-ink-3,#5b6675);font-size:12px}.hl-t td:first-child{font-weight:700}}';
    d.head.appendChild(st);
  }
  function scan(root) { (root.querySelectorAll ? root : d).querySelectorAll('.wp-detail').forEach(attach); if (root.matches && root.matches('.wp-detail')) attach(root); }
  function start() {
    style(); scan(d);
    new MutationObserver(function (list) { list.forEach(function (m) { m.addedNodes.forEach(function (n) { if (n.nodeType === 1 && !(n.closest && n.closest('[data-hl-card],[data-hl-modal]'))) scan(n); }); }); })
      .observe(d.body, { childList: true, subtree: true });
  }
  w.SSMPDHrLicences = { attach: attach, mount: mount, openNotice: openNotice, openForm: openForm };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);
