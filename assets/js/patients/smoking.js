/* «التدخين» (request #54): one wording for every screen, the fields of the form, and the nurse's window. The file keeps it in
   patient_medical_profile.chronic_conditions as the entry 'smoking'; an old tick has no status and reads «الكمية مش مسجّلة». */
(function (w) {
  'use strict';
  var NAMES = ['smoking', 'التدخين'];
  var STATUS = [['current', 'مدخن'], ['quit', 'كان بيدخن وبطّل'], ['never', 'مش مدخن']];
  var KIND = [['cigarettes', 'سجاير', 'سيجارة'], ['shisha', 'شيشة', 'حجر شيشة'], ['vape', 'إلكترونية', 'مرة (إلكترونية)']];
  function ticked(e) { return !!e && ['true', 'yes', '1', 'نعم'].indexOf(String(e.has).toLowerCase()) >= 0; }
  function isName(n) { return NAMES.indexOf(n) >= 0; }
  /* the entry in force in a saved list: a ticked one first */
  function entry(list) {
    var all = (Array.isArray(list) ? list : []).filter(function (e) { return e && isName(e.name); });
    return all.filter(ticked)[0] || all[0] || null;
  }
  function unit(kind) { var k = KIND.filter(function (x) { return x[0] === kind; })[0]; return (k || KIND[0])[2]; }
  /* «مدخن — 20 سيجارة في اليوم»; '' = nobody asked (never read as «مش مدخن») */
  function line(e, years) {
    if (!e) return '';
    var s = e.status || (ticked(e) ? 'current' : ''), q = e.per_day ? e.per_day + ' ' + unit(e.kind) + ' في اليوم' : '';
    var since = years && e.since_years != null && s !== 'never' ? ' · من ' + e.since_years + ' سنة' : '';
    if (s === 'current') return 'مدخن — ' + (q || 'الكمية مش مسجّلة') + since;
    if (s === 'quit') return 'بطّل التدخين' + (q ? ' — كان ' + q : '') + (years && e.since_years != null ? ' · دخّن ' + e.since_years + ' سنة' : '');
    if (s === 'never') return 'مش مدخن';
    return '';
  }
  var CSS = '.smk-seg{display:flex;gap:6px}.smk-seg button{flex:1;min-height:48px;border:1px solid #E9ECF1;border-radius:12px;background:#fff;font:inherit;font-size:13px;color:#16212E;cursor:pointer;padding:6px 4px}' +
    '.smk-seg button[aria-pressed="true"]{border-color:#0F369D;background:#EEF2FB;color:#0F369D;font-weight:700}.smk-l{display:block;margin:10px 0 4px;font-size:13px;color:#6B7480}' +
    '.smk-in{width:100%;box-sizing:border-box;min-height:48px;border:1px solid #d7dbe2;border-radius:12px;padding:10px 12px;font:inherit}.smk-err{color:#D0402A;font-size:13px;margin-top:8px;min-height:1em}';
  function css() { if (document.querySelector('style[data-smk]')) return; var s = document.createElement('style'); s.setAttribute('data-smk', ''); s.textContent = CSS; document.head.appendChild(s); }
  /* the fields, inside `box`; returns read() → {status, per_day, kind, since_years} or null when nothing is chosen */
  function fields(box, e) {
    css();
    var v = { status: e ? (e.status || (ticked(e) ? 'current' : '')) : '', per_day: e && e.per_day != null ? String(e.per_day) : '', kind: (e && e.kind) || '', since_years: e && e.since_years != null ? String(e.since_years) : '' };
    var seg = function (name, list) { return '<div class="smk-seg" role="group">' + list.map(function (x) { var on = v[name] === x[0]; return '<button type="button" data-smk="' + name + '" data-v="' + x[0] + '" aria-pressed="' + on + '">' + (on ? '✓ ' : '') + x[1] + '</button>'; }).join('') + '</div>'; };
    var num = function (name, label) { return '<label class="smk-l">' + label + '<input class="smk-in" type="text" inputmode="numeric" maxlength="3" data-smk-in="' + name + '" value="' + v[name].replace(/\D/g, '') + '"></label>'; };
    function draw() {
      var on = v.status === 'current' || v.status === 'quit';
      box.innerHTML = seg('status', STATUS) + (on ? num('per_day', v.status === 'quit' ? 'كان كام في اليوم' : 'الكمية في اليوم (' + unit(v.kind) + ')') +
        '<span class="smk-l">النوع</span>' + seg('kind', KIND) + num('since_years', v.status === 'quit' ? 'دخّن كام سنة' : 'من كام سنة') : '');
    }
    box.onclick = function (ev) {
      var b = ev.target.closest('[data-smk]'); if (!b) return;
      var name = b.getAttribute('data-smk'), val = b.getAttribute('data-v');
      v[name] = name === 'kind' && v.kind === val ? '' : val; draw();
    };
    box.oninput = function (ev) {
      var name = ev.target.getAttribute && ev.target.getAttribute('data-smk-in'); if (!name) return;
      var latin = ev.target.value.replace(/[٠-٩]/g, function (d) { return String(d.charCodeAt(0) - 1632); }).replace(/\D/g, '');
      ev.target.value = latin; v[name] = latin;
    };
    draw();
    return function () {
      if (!v.status) return null;
      var on = v.status !== 'never';
      return { status: v.status, per_day: on && v.per_day ? Number(v.per_day) : null, kind: on && v.kind ? v.kind : null, since_years: on && v.since_years !== '' ? Number(v.since_years) : null };
    };
  }
  function problem(x) {
    if (!x) return 'اختر: مدخن / كان بيدخن وبطّل / مش مدخن';
    if (x.status === 'current' && !x.per_day) return 'اكتب الكمية في اليوم';
    if (x.per_day != null && (x.per_day < 1 || x.per_day > 200)) return 'الكمية في اليوم من 1 إلى 200';
    if (x.since_years != null && x.since_years > 100) return 'عدد السنين من 0 إلى 100';
    return '';
  }
  /* the nurse's window: opt = {name, entry, save(value) → Promise, saved(entry)} */
  function open(opt) {
    css();
    var old = document.querySelector('[data-smk-window]'); if (old) old.remove();
    var back = document.createElement('div'); back.className = 'nd-modal'; back.setAttribute('data-smk-window', ''); back.setAttribute('role', 'dialog'); back.setAttribute('aria-modal', 'true'); back.setAttribute('aria-label', 'التدخين');
    back.innerHTML = '<div dir="rtl"><div class="nd-hd" style="display:flex;align-items:center;gap:8px"><button type="button" class="nd-btn gh" data-smk-close aria-label="رجوع">→</button>' +
      '<h3 style="flex:1;margin:0;font-size:18px;color:#16212E">التدخين</h3><button type="button" class="nd-btn gh" data-smk-close aria-label="إغلاق">✕</button></div>' +
      '<div class="nd-sub" data-smk-name></div><div data-smk-fields style="margin-top:10px"></div><div class="smk-err" role="alert"></div>' +
      '<div class="nd-btns"><button type="button" class="nd-btn p" data-smk-save>حفظ</button></div></div>';
    back.querySelector('[data-smk-name]').textContent = opt.name || '';
    var read = fields(back.querySelector('[data-smk-fields]'), opt.entry), err = back.querySelector('.smk-err'), save = back.querySelector('[data-smk-save]');
    function close() { back.remove(); document.removeEventListener('keydown', key); }
    function key(e) { if (e.key === 'Escape') close(); }
    document.addEventListener('keydown', key);
    back.addEventListener('click', function (e) {
      if (e.target === back || e.target.closest('[data-smk-close]')) { close(); return; }
      if (!e.target.closest('[data-smk-save]')) return;
      var x = read(); err.textContent = problem(x); if (err.textContent) return;
      save.disabled = true;
      opt.save(x).then(function (r) { close(); if (opt.saved) opt.saved(r); }).catch(function (e2) { save.disabled = false; err.textContent = (e2 && e2.message) || 'تعذر الحفظ. أعد المحاولة.'; });
    });
    document.body.appendChild(back);
    return back;
  }
  w.SSMPDSmoking = { isName: isName, entry: entry, line: line, ticked: ticked, fields: fields, problem: problem, open: open };
})(window);
