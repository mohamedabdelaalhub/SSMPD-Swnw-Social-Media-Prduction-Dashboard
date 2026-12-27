/* «حالاتي»: the files of the patients the signed-in doctor treats (owner 2026-12-27 «الملف الطبي: الدكتور المعالج يقراه»; docs/SWNW-CALM-STYLE.md).
   Loaded by render-patients.js with the doctor's screen. Reads public.my_patient_files only: names, file numbers and the last visit, no phones. Opening a file is read only. */
(function (w, d) {
  'use strict';
  if (w.SSMPDMyPatientFiles) return;
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function day(v) { var t = v ? new Date(v + 'T12:00:00') : null; return t && !isNaN(t) ? t.toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'long', year: 'numeric' }) : ''; }
  function mount(host, open) {
    var seq = 0, timer = null;
    host.innerHTML = '<section class="calm calm-one" data-mpf style="padding-inline:0"><header class="calm-top"><h2>حالاتي</h2><button type="button" class="calm-btn quiet" data-mpf-how aria-expanded="false">كيف؟</button></header>' +
      '<p data-mpf-help hidden>تظهر هنا ملفات المرضى الذين حضروا إليك، أو لهم موعد معك اليوم، أو نُفِّذت لهم خدمة باسمك. الملف للاطلاع فقط.</p>' +
      '<label class="calm-search"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="6.5"/><path d="M16 16l4 4"/></svg><input data-mpf-q placeholder="ابحث بالاسم أو رقم الملف" aria-label="بحث في حالاتي"></label>' +
      '<div data-mpf-list role="status"></div></section>';
    var list = host.querySelector('[data-mpf-list]'), q = host.querySelector('[data-mpf-q]'), how = host.querySelector('[data-mpf-how]'), help = host.querySelector('[data-mpf-help]');
    how.onclick = function () { help.hidden = !help.hidden; how.setAttribute('aria-expanded', String(!help.hidden)); };
    function load() {
      var n = ++seq, term = q.value.trim();
      if (!list.innerHTML) list.innerHTML = '<div class="calm-card calm-empty">جارٍ التحميل…</div>';
      return Promise.resolve(w.SSMPDDb.myPatientFiles(term)).then(function (rows) {
        if (n !== seq || !host.isConnected) return;
        rows = Array.isArray(rows) ? rows : [];
        list.innerHTML = '<section class="calm-card">' + (rows.length ? rows.map(function (r) {
          return '<div class="calm-row"><h4>' + esc(r.name) + '</h4><p>رقم الملف <bdi>' + esc(r.code || '—') + '</bdi>' + (r.last ? ' · آخر زيارة ' + esc(day(r.last)) : '') + '</p>' +
            '<div class="calm-acts"><button type="button" class="calm-go" data-mpf-open="' + esc(r.id) + '">افتح الملف</button></div></div>';
        }).join('') + (rows.length >= 50 ? '<p class="calm-empty">يظهر أحدث 50 مريضًا. ابحث بالاسم للوصول إلى غيرهم.</p>' : '')
          : '<div class="calm-empty"><b>' + (term ? 'لا يوجد مريض بهذا الاسم ضمن حالاتك' : 'لا توجد حالات بعد') + '</b>' + (term ? '' : 'يظهر المريض هنا بعد أول زيارة معك.') + '</div>') + '</section>';
        list.querySelectorAll('[data-mpf-open]').forEach(function (b) { b.onclick = function () { open(b.getAttribute('data-mpf-open')); }; });
      }).catch(function (e) {
        if (n !== seq || !host.isConnected) return;
        if (w.console) w.console.warn('my_patient_files', e);
        if (e && (e.code === 'PGRST202' || /could not find the function/i.test(String(e.message || '')))) { host.innerHTML = ''; return; }   // the server does not have the list yet
        list.innerHTML = '<section class="calm-note no" role="alert"><span class="calm-cir"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8.5"/><path d="M12 7.5v5M12 16h.01"/></svg></span><h3>تعذّر تحميل <em>حالاتك</em></h3><p>تأكد من الاتصال بالإنترنت.</p><div class="calm-acts"><button type="button" class="calm-go" data-mpf-again>حاول مرة أخرى</button></div></section>';
        list.querySelector('[data-mpf-again]').onclick = function () { list.innerHTML = ''; load(); };
      });
    }
    q.oninput = function () { clearTimeout(timer); timer = setTimeout(load, 250); };
    return load();
  }
  w.SSMPDMyPatientFiles = { mount: mount };
})(window, document);
