/* «الروشتة» — the doctor's form, the saved screen, stop / edit, and the print (owner 2026-12-22, mockup version 2; part B).
   Loaded with its screen (SSMPDLazy) by patients/render-patients.js; the old free-text form there stays as the fallback while the server has no rx_form_context.
     • header (patient, doctor, specialty, date) fills itself; the doctor is the server's answer or is chosen — never guessed. The diagnosis is typed (ICD-11).
     • the system never writes, completes or suggests a dose, a time, a day or an alternative; recorded allergy text is shown as written, nothing is matched against it; the doctor records it from here (a drug, or none after asking).
     • a medicine with all its times is followed in the portal; «عند اللزوم» or an incomplete one is printed only, and its line says so. Numbers after saving come from the server.
     • an edit starts from the next dose; «إيقاف الدواء» saves at once and needs no other change on the screen.
   MEDICINE LIST: no outside list. The names the manager approved (rx_drug_names_op, 20270103710000, patient-rx-names.js) are read when the form opens and put in
   window.SSMPDRxDrugs = { items: [{ name, name_ar, form }] }: the search box appears by itself. Off, empty or not read = no search box, only «إضافة دواء». */
(function (w, d) {
  'use strict';
  if (w.SSMPDRxForm) return;
  var FREQ = [['d1', 'مرة يوميًا', 1], ['d2', 'مرتان يوميًا', 2], ['d3', '3 مرات يوميًا', 3], ['h12', 'كل 12 ساعة', 1], ['h8', 'كل 8 ساعات', 1], ['h6', 'كل 6 ساعات', 1], ['prn', 'عند اللزوم', 0]];
  var KEYS = ['id', 'kind', 'name', 'name_ar', 'form', 'manual', 'dose', 'how', 'freq', 'days', 'note', 'start', 'times', 'stopped', 'stop_reason'];

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function toast(m, k) { if (w.SSMPDToast) w.SSMPDToast.show(m, k); }
  function pad(n) { return (n < 10 ? '0' : '') + n; }
  function uuid() {
    if (w.crypto && w.crypto.randomUUID) return w.crypto.randomUUID();
    var b = w.crypto.getRandomValues(new Uint8Array(16)); b[6] = b[6] & 15 | 64; b[8] = b[8] & 63 | 128;
    return Array.prototype.map.call(b, function (x) { return (x < 16 ? '0' : '') + x.toString(16); }).join('').replace(/^(.{8})(.{4})(.{4})(.{4})/, '$1-$2-$3-$4-');
  }
  function freq(f) { return FREQ.filter(function (x) { return x[0] === f; })[0]; }
  function norm(s) { return String(s || '').toLowerCase().replace(/[ً-ْـ]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).trim(); }
  function digits(s) { return String(s || '').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }).trim(); }
  function same(a, b) { return JSON.stringify(a) === JSON.stringify(b); }

  // ------------------------------------------------------------------ dates: Cairo wall-clock text 'YYYY-MM-DDTHH:MM', from the server's clock
  function addDays(day, n) { var x = new Date(day + 'T00:00:00Z'); x.setUTCDate(x.getUTCDate() + n); return x.toISOString().slice(0, 10); }
  function plusMinute(at) { var x = new Date(at + ':00Z'); x.setUTCMinutes(x.getUTCMinutes() + 1); return x.toISOString().slice(0, 16); }
  function dmy(day) { var p = String(day || '').slice(0, 10).split('-'); return p.length === 3 ? p[2] + '/' + p[1] + '/' + p[0] : ''; }
  function clock(t) { var h = +t.slice(0, 2); return (h % 12 || 12) + ':' + t.slice(3, 5) + ' ' + (h >= 12 ? 'مساءً' : 'صباحًا'); }
  function dayWord(day, now) { var t = now.slice(0, 10); return day === t ? 'اليوم' : day === addDays(t, 1) ? 'غدًا' : day === addDays(t, 2) ? 'بعد غد' : dmy(day); }
  function when(at, now) { return dayWord(at.slice(0, 10), now) + ' ' + clock(at.slice(11)); }
  function daysWord(n) { n = +n; return n === 1 ? 'لمدة يوم واحد' : n === 2 ? 'لمدة يومين' : n <= 10 ? 'لمدة ' + n + ' أيام' : 'لمدة ' + n + ' يومًا'; }
  function doses(n) { var r = n % 100; return n === 1 ? 'جرعة واحدة' : n === 2 ? 'جرعتان' : r >= 3 && r <= 10 ? n + ' جرعات' : n + ' جرعة'; }

  // ------------------------------------------------------------------ one line
  function line(kind, o) { return Object.assign({ id: uuid(), kind: kind, name: '', name_ar: '', form: '', dose: '', how: '', freq: '', days: '', note: '', start: '', times: [] }, kind === 'drug' ? { manual: true } : {}, o || {}); }
  function slots(l) { var f = freq(l.freq); return l.kind === 'drug' && f ? f[2] : 0; }
  function times(l) { var a = []; for (var i = 0; i < slots(l); i++) a.push(l.times[i] || ''); return a; }
  function clean(l) {   // exactly what the server stores for this line
    var o = { id: l.id, kind: l.kind, name: String(l.name || '').trim(), freq: l.freq || '' };
    ['name_ar', 'form', 'dose', 'how', 'note'].forEach(function (k) { var v = String(l[k] || '').trim(); if (v) o[k] = v; });
    if (l.kind === 'drug') { o.manual = l.manual !== false; if (slots(l)) { if (l.start) o.start = l.start; o.times = times(l); } }
    if (digits(l.days)) o.days = +digits(l.days);
    if (!o.freq) delete o.freq;
    return o;
  }
  function daysBad(l) { var v = digits(l.days); return v !== '' && !(/^[0-9]{1,3}$/.test(v) && +v >= 1 && +v <= 365); }
  function repeated(l) { var t = times(l).filter(Boolean); return t.some(function (x, i) { return t.indexOf(x) !== i; }); }
  function missing(l) {   // null = «عند اللزوم»; [] = complete
    if (l.freq === 'prn') return null;
    var m = [];
    if (!freq(l.freq)) m.push('عدد المرات');
    if (!digits(l.days)) m.push('عدد الأيام');
    if (l.kind === 'drug') {
      if (slots(l) && !l.start) m.push('يوم البداية');
      if (slots(l) && times(l).indexOf('') !== -1) m.push(l.freq[0] === 'h' ? 'وقت أول جرعة' : 'مواعيد الجرعات');
    }
    return m;
  }
  function tracked(l) { var m = missing(l); return !l.stopped && !!m && !m.length && !daysBad(l) && !repeated(l); }
  function clocks(l) {   // every clock time of a day
    if (l.freq[0] !== 'h') return times(l).slice().sort();
    var step = +l.freq.slice(1), a = [], h = +l.times[0].slice(0, 2), i;
    for (i = 0; i < 24 / step; i++) a.push(pad((h + i * step) % 24) + l.times[0].slice(2));
    return a.sort();
  }
  function count(l) { return clocks(l).length * +digits(l.days); }
  function first(l, now) {
    var cut = plusMinute(now), day = l.start > cut.slice(0, 10) ? l.start : cut.slice(0, 10), t = clocks(l);
    var a = t.map(function (x) { return day + 'T' + x; }).filter(function (x) { return x >= cut; })[0];
    return a || addDays(day, 1) + 'T' + t[0];
  }
  function use(l) { return [l.dose, l.how, freq(l.freq) && freq(l.freq)[1], digits(l.days) && !daysBad(l) && daysWord(digits(l.days)), l.note].filter(Boolean).join('، '); }
  function sched(l) { var c = clean(l); return [c.freq, c.days, c.start, c.times]; }

  // ------------------------------------------------------------------ print: the official form on EVERY page, the text window 103mm → 246mm of each page
  var PAGE_CSS = '.rxp{position:relative;width:210mm;height:297mm;overflow:hidden;background:#fff;color:#16212E;direction:rtl;font-family:"BigVesta Arabic","Hiragino Kaku",system-ui,Tahoma,sans-serif;font-size:16px}' +
    '.rxp *{box-sizing:border-box}.rxp>img{position:absolute;top:0;left:0;width:210mm;display:block}.rxp .f{position:absolute;font-size:15px;line-height:1.3;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}' +
    '.rxp .t{position:absolute;top:103mm;left:16mm;width:178mm;height:143mm}.rxp .n{position:absolute;top:247mm;left:16mm;font-size:12px}' +
    '.rxp .m{display:flex;gap:3mm;padding-bottom:2.4mm;font-size:18.6px;line-height:1.5}.rxp .m b{display:block}.rxp .m small{display:block;font-size:16px}.rxp .m>div{min-width:0;overflow-wrap:anywhere}' +
    '.rxp .x{font-size:17px;line-height:1.6;overflow-wrap:anywhere;min-height:8px}.rxp .top{border-top:1px solid #b9c2d3;padding-top:2mm;margin-top:2mm}.rxp .t>.top:first-child{border:0;margin:0;padding:0}.rxp .old{font-size:19px;line-height:2.2;min-height:16px}';
  function pageHtml(p, rx, kit, inner, no, of) {
    function f(top, left, width, v) { return '<div class="f" style="top:' + top + 'mm;left:' + left + 'mm;width:' + width + 'mm">' + esc(v) + '</div>'; }
    return '<div class="rxp"><img src="' + esc(kit.bg) + '" alt="">' + f(44.5, 10.7, 37.3, dmy(rx.report_date)) + f(44.5, 96.8, 72, rx.doctor_name) + f(54.7, 10.7, 37.3, rx.specialty) + f(54.7, 96.8, 72, p.full_name) +
      f(64.4, 11.6, 148.3, (rx.diagnosis_icd_code ? rx.diagnosis_icd_code + ' · ' : '') + (rx.diagnosis || '')) + '<div class="t">' + inner + '</div>' + (of > 1 ? '<div class="n">صفحة ' + no + ' من ' + of + '</div>' : '') + '</div>';
  }
  function blocks(rx) {   // {h: html} never cut; {c: class, s: text} may be cut between words
    var out = [], ls = (rx.lines || []).filter(function (l) { return !l.stopped; });
    if (!(rx.lines || []).length && rx.rx_free_text == null) {
      String(rx.rx_text || '').split('\n').forEach(function (s) { out.push({ c: 'x old', s: s }); }); return out;
    }
    ls.filter(function (l) { return l.kind !== 'exercise'; }).forEach(function (l, i) {
      out.push({ h: '<div class="m"><b>' + (i + 1) + ')</b><div><b><bdi>' + esc(l.name) + '</bdi>' + (l.form ? '، ' + esc(l.form) : '') + '</b><small>' + esc(use(l)) + '</small></div></div>' });
    });
    ls.filter(function (l) { return l.kind === 'exercise'; }).forEach(function (l, i) {
      out.push({ h: (i ? '<div class="x">' : '<div class="x top"><b>التمارين</b><br>') + esc([l.name, use(l)].filter(Boolean).join('، ')) + '</div>' });
    });
    if (rx.rx_free_text) rx.rx_free_text.split('\n').forEach(function (s, i) { out.push({ c: i || !out.length ? 'x' : 'x top', s: s }); });
    return out;
  }
  function paginate(p, rx, kit) {   // measured on a hidden copy of the page → the finished pages' html
    var host = d.createElement('div'); host.setAttribute('aria-hidden', 'true'); host.style.cssText = 'position:absolute;left:-9999px;top:0;width:210mm;visibility:hidden';
    host.innerHTML = '<style>' + PAGE_CSS + '</style><div class="rxp"><div class="t"></div></div>'; d.body.appendChild(host);
    var t = host.querySelector('.t'), max = t.clientHeight, pages = [], cur = '';
    function html(b, s) { return b.h || '<div class="' + b.c + '">' + esc(s == null ? b.s : s) + '</div>'; }
    function fits(x) { t.innerHTML = x; return t.scrollHeight <= max + 1; }
    function next() { pages.push(cur); cur = ''; }
    blocks(rx).forEach(function (b) {
      if (fits(cur + html(b))) { cur += html(b); return; }
      if (b.h) { if (cur) next(); cur = html(b); return; }
      var rest = b.s.split(' ');
      while (rest.length) {
        var lo = 0, hi = rest.length;
        while (lo < hi) { var mid = (lo + hi + 1) >> 1; if (fits(cur + html(b, rest.slice(0, mid).join(' ')))) lo = mid; else hi = mid - 1; }
        if (!lo && !cur) lo = 1;                         // one word taller than a page cannot happen, but never loop
        if (lo) { cur += html(b, rest.slice(0, lo).join(' ')); rest = rest.slice(lo); }
        if (rest.length) next();
      }
    });
    if (cur || !pages.length) next();
    host.remove();
    return pages.map(function (x, i) { return pageHtml(p, rx, kit, x, i + 1, pages.length); });
  }
  function fonts() {
    var f = d.fonts && d.fonts.load ? Promise.all([d.fonts.load('400 18px "BigVesta Arabic"', 'أ'), d.fonts.load('700 18px "BigVesta Arabic"', 'أ')]).catch(function () {}) : Promise.resolve();
    return Promise.race([f, new Promise(function (r) { setTimeout(r, 3000); })]);
  }
  function print(p, rx, kit, win) {
    win = win || w.open('', '_blank');
    if (!win) { toast('المتصفح منع فتح نافذة الطباعة. اسمح بالنوافذ المنبثقة ثم حاول مرة أخرى.', 'error'); return Promise.resolve(false); }
    return fonts().then(function () {
      var pages = paginate(p, rx, kit);
      win.document.open();
      win.document.write('<!doctype html><html><head><meta charset="utf-8"><title>روشتة — ' + esc(p.full_name) + '</title><style>' + kit.css + '@page{size:A4;margin:0}body{margin:0}' + PAGE_CSS +
        '.rxp{margin:0 auto;break-after:page}.rxp:last-child{break-after:auto}</style></head><body dir="rtl">' + pages.join('') + '</body></html>');
      win.document.close();
      kit.wait(win, 3000);
      return true;
    });
  }

  // ------------------------------------------------------------------ window
  function shell(title) {
    var b = d.createElement('div'); b.className = 'modal-backdrop rxf-back';
    b.innerHTML = '<div class="rxf" role="dialog" aria-modal="true"><div class="rxf-hd"><h3></h3><button type="button" data-rxf-x>✕</button></div><div class="rxf-body"></div></div>';
    d.body.appendChild(b);
    var s = { el: b, body: b.querySelector('.rxf-body'), guard: null, back: null };
    s.title = function (t, back) {
      b.querySelector('h3').textContent = t; b.querySelector('.rxf').setAttribute('aria-label', t); s.back = back || null;
      var x = b.querySelector('[data-rxf-x]'); x.textContent = back ? '→' : '✕'; x.setAttribute('aria-label', back ? 'رجوع' : 'إغلاق');
    };
    s.show = function (t, html, back) { s.title(t, back); s.body.innerHTML = html; b.querySelector('.rxf').scrollTop = 0; };
    s.close = function () { d.removeEventListener('keydown', key, true); b.remove(); if (s.onclose) s.onclose(); };
    function leave() { if (s.back) s.back(); else if (!s.guard || s.guard()) s.close(); }
    function key(e) { var m = d.querySelectorAll('.modal-backdrop'); if (e.key === 'Escape' && m[m.length - 1] === b) { e.preventDefault(); e.stopPropagation(); leave(); } }
    d.addEventListener('keydown', key, true);
    b.querySelector('[data-rxf-x]').onclick = leave;
    b.addEventListener('click', function (e) { if (e.target === b) leave(); });
    s.title(title); return s;
  }
  function how(t) { return '<details class="rxf-how"><summary>كيف؟</summary><div class="rxf-note">' + t + '</div></details>'; }
  function noServer(e) { return !!e && (e.code === 'PGRST202' || e.code === '42883' || /rx_form_context/.test(e.message || '') && /find|exist/.test(e.message)); }

  // kit: {bg, css, wait, icd, fallback, me} from render-patients.js
  function open(p, rx, onSaved, kit) {
    var s = shell(rx ? 'تعديل الروشتة' : 'روشتة جديدة'), saved = false, newId = w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : '', DB = w.SSMPDDb;   // newId: one new prescription per open window, also when the answer is lost and it is saved again
    s.onclose = function () { if (saved && onSaved) onSaved({ shown: true }); };
    function load(id) { return Promise.resolve(DB.rxFormContext(p.id, id)).then(function (c) { if (c && c.now) c.t0 = Date.now(); return c; }); }
    function names() {   // never holds the form: after 1.5 seconds it opens without the search box
      var c = DB.client; if (!c || !c.rpc) return null;
      return Promise.race([Promise.resolve(c.rpc('rx_drug_names_op', { p_action: 'suggest', p_payload: {} })).then(function (r) { if (r && !r.error && r.data) w.SSMPDRxDrugs = { items: r.data.on && r.data.items || [] }; }).catch(function () {}), new Promise(function (ok) { setTimeout(ok, 1500); })]);
    }
    function start() {
      s.body.innerHTML = '<div class="rxf-note" data-rxf-wait>جارٍ التحميل…</div>';
      Promise.all([load(rx && rx.id), names()]).then(function (r) {
        var c = r[0];
        if (!c || !c.now) throw { code: 'PGRST202' };
        form(c);
      }).catch(function (e) {
        if (!d.body.contains(s.el)) return;
        if (noServer(e) && !(rx && (rx.lines || []).length)) { s.close(); kit.fallback(); return; }
        s.body.innerHTML = '<div class="rxf-wn">تعذّر فتح الروشتة<small>' + esc(e && e.message || 'تأكد من الاتصال بالإنترنت.') + '</small></div><button type="button" class="rxf-b p" data-rxf-again>إعادة المحاولة</button>';
        s.body.querySelector('[data-rxf-again]').onclick = start;
      });
    }

    // ---------------------------------------------------------------- the form
    function form(c, keep) {
      var edit = !!rx, items = {}, base = {}, busy = false, icd;
      function now() { return new Date(Date.parse(c.now + ':00Z') + Date.now() - c.t0).toISOString().slice(0, 16); }
      ((c.rx && c.rx.items) || []).forEach(function (i) { items[i.line_id] = i; });
      ((rx && rx.lines) || []).forEach(function (l) { base[l.id] = l; });
      var st = keep || {
        lines: ((rx && rx.lines) || []).filter(function (l) { return l.kind !== 'exercise'; }).map(function (l) { return line('drug', l); }),
        exs: ((rx && rx.lines) || []).filter(function (l) { return l.kind === 'exercise'; }).map(function (l) { return line('exercise', l); }),
        free: rx ? (rx.rx_free_text != null ? rx.rx_free_text : rx.rx_text || '') : '', diagnosis: rx ? rx.diagnosis || '' : '', code: rx ? rx.diagnosis_icd_code : null,
        doctor: rx ? rx.doctor_name || '' : c.doctor ? c.doctor.name : '', specialty: rx ? rx.specialty || '' : c.doctor ? c.doctor.specialty || '' : '',
        date: rx ? String(rx.report_date).slice(0, 10) : c.now.slice(0, 10), open: null, undo: null, q: '', dirty: false
      };
      if (st.head == null) st.head = !st.doctor;
      var list = ((w.SSMPDRxDrugs && w.SSMPDRxDrugs.items) || []);

      s.show(edit ? 'تعديل الروشتة' : 'روشتة جديدة',
        '<div data-rxf-ask hidden></div>' + (edit ? '<div class="rxf-note">التعديل يبدأ من الجرعة القادمة. ما سُجِّل من قبل يبقى كما هو.</div>' : '') + '<div data-rxf-head></div><div data-rxf-allergy-box></div>' +
        '<label>التشخيص<input id="rx-diagnosis" maxlength="500" placeholder="اكتب التشخيص" value="' + esc(st.diagnosis) + '"></label>' +
        '<section class="rxf-box" data-rxf-drugs></section><section class="rxf-box" data-rxf-exs></section>' + food(c) +
        '<label>نص حر (يُطبع في آخر الروشتة)<textarea id="rx-body" rows="3" maxlength="5000">' + esc(st.free) + '</textarea></label>' +
        '<button type="button" class="rxf-b p" id="rx-save">' + (edit ? 'حفظ التعديل' : 'حفظ') + '</button>');
      var $ = function (q) { return s.body.querySelector(q); };
      icd = kit.icd ? kit.icd('rx-diagnosis', st.code) : null;
      s.guard = function () { if (busy) return false; if (!st.dirty) return true; ask('لم تُحفظ الروشتة بعد.', 'إغلاق بدون حفظ', 'متابعة الكتابة', s.close); return false; };
      head(); allergy($('[data-rxf-allergy-box]'), p.id); drugs(); exs();

      function ask(text, yes, no, go) {
        var a = $('[data-rxf-ask]'); a.hidden = false; a.className = 'rxf-wn';
        a.innerHTML = esc(text) + '<div class="rxf-acts"><button type="button" class="rxf-b del" data-rxf-yes>' + yes + '</button><button type="button" class="rxf-b" data-rxf-no>' + no + '</button></div>';
        a.querySelector('[data-rxf-yes]').onclick = go; a.querySelector('[data-rxf-no]').onclick = function () { a.hidden = true; a.innerHTML = ''; };
        s.el.querySelector('.rxf').scrollTop = 0; a.querySelector('[data-rxf-no]').focus();
      }
      function head() {
        var h = $('[data-rxf-head]'), src = !rx && c.doctor && st.doctor === c.doctor.name && c.doctor.source === 'visit' ? ' (من زيارة اليوم)' : '';
        if (!st.head) {
          h.innerHTML = '<div class="rxf-auto"><b>المريض: ' + esc(p.full_name) + '</b><span>' + esc([st.doctor, st.specialty].filter(Boolean).join('، ')) + esc(src) + '</span><span>' + dmy(st.date) + '</span><small>' +
            (rx ? '' : 'تُملأ تلقائيًا') + ' <button type="button" class="rxf-link" data-rxf-change>تغيير</button></small></div>';
          h.querySelector('[data-rxf-change]').onclick = function () { st.head = true; head(); };
          return;
        }
        var known = c.doctors.some(function (x) { return x.name === st.doctor; }), free = !c.doctors.length || (st.doctor && !known) || st.typed;
        h.innerHTML = '<div class="rxf-box"><b>المريض: ' + esc(p.full_name) + '</b>' + (c.doctors.length ? '<label>الطبيب<select id="rx-doctor-pick" data-searchable><option value="">اختر الطبيب</option>' + c.doctors.map(function (x, i) {
          return '<option value="' + i + '"' + (!free && x.name === st.doctor ? ' selected' : '') + '>' + esc(x.name) + (x.specialty ? '، ' + esc(x.specialty) : '') + '</option>'; }).join('') + '<option value="other"' + (free ? ' selected' : '') + '>طبيب آخر (اكتب الاسم)</option></select></label>' : '') +
          (free ? '<label>اسم الطبيب<input id="rx-doctor" maxlength="200" value="' + esc(st.doctor) + '"></label>' : '') +
          '<div class="rxf-two"><label>التخصص<input id="rx-specialty" maxlength="200" value="' + esc(st.specialty) + '"></label><label>التاريخ<input id="rx-date" type="date" value="' + esc(st.date) + '"></label></div></div>';
        var pick = h.querySelector('#rx-doctor-pick'), nm = h.querySelector('#rx-doctor');
        if (pick) pick.onchange = function () { var x = c.doctors[pick.value]; st.dirty = true; st.typed = pick.value === 'other'; st.doctor = x ? x.name : ''; st.specialty = x ? x.specialty || '' : st.specialty; head(); };
        if (nm) nm.oninput = function () { st.doctor = nm.value; st.typed = true; st.dirty = true; };
        h.querySelector('#rx-specialty').oninput = function (e) { st.specialty = e.target.value; st.dirty = true; };
        h.querySelector('#rx-date').oninput = function (e) { st.date = e.target.value; st.dirty = true; };
      }

      function status(l) {   // what will happen to this line, in the line itself
        var no = '<div class="rxf-tr n">', ok = '<div class="rxf-tr y">', m = missing(l), it = items[l.id];
        if (daysBad(l)) return no + 'عدد الأيام من 1 إلى 365.</div>';
        if (repeated(l)) return no + 'مواعيد الجرعات مكررة.</div>';
        if (m === null) return no + 'عند اللزوم: تُطبع، ولا تُتابَع في البوابة.</div>';
        if (m.length) return no + 'تُطبع، ولن تُتابَع في البوابة. ينقصها: ' + m.join('، ') + '.</div>';
        if (it) {
          if (!same(sched(l), sched(line(l.kind, base[l.id])))) return ok + 'المواعيد الجديدة تبدأ من الجرعة القادمة.</div>';
          return ok + (!it.left ? 'انتهت مدته.' : l.kind === 'exercise' ? 'تُتابَع في البوابة.' : 'تُتابَع في البوابة: باقي ' + doses(it.left) + '، القادمة ' + when(it.next, now()) + '.') + '</div>';
        }
        return ok + (l.kind === 'exercise' ? 'تُتابَع في البوابة: ' + freq(l.freq)[1] + '، من غدًا.' : 'تُتابَع في البوابة: ' + doses(count(l)) + '، أولها ' + when(first(l, now()), now()) + '.') + '</div>';
      }
      function inp(k, l, label, ph, x) { return '<label>' + label + '<input data-k="' + k + '" value="' + esc(l[k]) + '" placeholder="' + (ph || '') + '" ' + (x || 'maxlength="200"') + '></label>'; }
      function pick(k, l, label, opts) { return '<label>' + label + '<select data-k="' + k + '"><option value="">اختر</option>' + opts.map(function (o) { return '<option value="' + o[0] + '"' + (o[0] === l[k] ? ' selected' : '') + '>' + o[1] + '</option>'; }).join('') + '</select></label>'; }
      function starts(l) { var t = now().slice(0, 10), a = [0, 1, 2].map(function (n) { return addDays(t, n); }); if (l.start && a.indexOf(l.start) === -1) a.unshift(l.start); return a.map(function (x) { return [x, dayWord(x, now())]; }); }
      function stoppable(l) { return items[l.id] && items[l.id].left > 0; }
      function row(l, i, all) {
        if (l.stopped) return '<div class="rxf-ln off"><b class="rxf-nm"><bdi>' + esc(l.name) + '</bdi></b><span class="rxf-use">أُوقف ' + (l.stopped_at ? 'في ' + dmy(l.stopped_at) : '') + (l.stop_reason ? '. السبب: ' + esc(l.stop_reason) : '') + '</span></div>';
        var o = st.open === l.id, ex = l.kind === 'exercise', f = freq(l.freq), u = use(l), n = all.filter(function (x) { return !x.stopped; }).indexOf(l);
        var typed = ex || l.manual !== false, bare = ex ? 'تمرين بدون اسم' : 'دواء بدون اسم';
        return '<div class="rxf-ln" data-line="' + l.id + '"><div class="rxf-lh"><span class="rxf-num">' + (n + 1) + '</span><div>' +
          (o && typed ? inp('name', l, ex ? 'اسم التمرين' : 'اسم الدواء', ex ? 'اكتب التمرين' : 'اكتب الاسم والتركيز') : '<b class="rxf-nm"><bdi>' + (esc(l.name) || bare) + '</bdi></b>') +
          (typed ? (list.length && !ex ? '<span class="rxf-tag">مكتوب يدويًا</span>' : '') : '<span class="rxf-use">' + esc([l.name_ar, l.form].filter(Boolean).join('، ')) + '</span>') +
          (o ? '' : '<span class="rxf-use' + (u ? '' : ' miss') + '">' + (esc(u) || (ex ? 'لم تُكتب التفاصيل' : 'لم تُكتب طريقة الاستخدام')) + '</span>') + '</div></div>' +
          (o ? '<div class="rxf-two">' + (ex ? inp('how', l, 'التكرار أو الدقائق', 'اكتب العدد') : inp('dose', l, 'الجرعة', 'اكتب الجرعة')) + pick('freq', l, 'عدد المرات', ex ? FREQ.slice(0, 3) : FREQ) +
            inp('days', l, 'عدد الأيام', '', 'inputmode="numeric" maxlength="3"') + inp('note', l, 'ملاحظة', 'اختياري') + '</div>' +
            (slots(l) ? '<div class="rxf-times">' + pick('start', l, 'يبدأ', starts(l)) + times(l).map(function (t, j) { return '<label>' + (l.freq[0] === 'h' ? 'أول جرعة' : f[2] > 1 ? 'الموعد ' + (j + 1) : 'الموعد') + '<input type="time" data-t="' + j + '" value="' + esc(t) + '"></label>'; }).join('') + '</div>' : '') : '') +
          '<div data-tr>' + status(l) + '</div><div class="rxf-tl"><button type="button" class="rxf-b" data-act="open">' + (o ? 'تم' : 'تعديل') + '</button>' +
          '<button type="button" class="rxf-b" data-act="up" aria-label="تحريك لأعلى"' + (i ? '' : ' disabled') + '>↑</button><button type="button" class="rxf-b" data-act="down" aria-label="تحريك لأسفل"' + (i < all.length - 1 ? '' : ' disabled') + '>↓</button>' +
          (stoppable(l) ? '<button type="button" class="rxf-b del" data-act="stop">' + (ex ? 'إيقاف التمرين' : 'إيقاف الدواء') + '</button>' : '<button type="button" class="rxf-b del" data-act="del">إزالة</button>') + '</div></div>';
      }
      function undo(kind) { return st.undo && st.undo.l.kind === kind ? '<div class="rxf-undo"><span>أُزيل: <bdi>' + (esc(st.undo.l.name) || 'سطر بدون اسم') + '</bdi></span><button type="button" class="rxf-b" data-rxf-undo>تراجع</button></div>' : ''; }
      function drugs() {
        var box = $('[data-rxf-drugs]'), n = st.lines.filter(function (l) { return !l.stopped; }).length;
        box.innerHTML = '<h4>الأدوية <span>' + (n || '') + '</span></h4>' + (list.length ? '<input data-q type="search" aria-label="ابحث عن دواء" placeholder="ابحث بالاسم التجاري (عربي أو إنجليزي)" value="' + esc(st.q) + '"><div data-r></div>' : '') +
          st.lines.map(row).join('') + undo('drug') + '<button type="button" class="rxf-b man" data-add>' + (list.length ? 'الدواء غير موجود؟ اكتبه يدويًا' : 'إضافة دواء') + '</button>' +
          how('الطبيب يحدد الجرعة والمواعيد كلها، والنظام لا يقترح شيئًا. الدواء المكتمل المواعيد يظهر في بوابة المريض ليسجّل جرعاته، والباقي يُطبع فقط. إيقاف الدواء يُحفظ فورًا ولا يمسّ ما سُجِّل من قبل.');
        wire(box, 'lines', 'drug', drugs);
        var q = box.querySelector('[data-q]'); if (q) { q.oninput = function () { st.q = q.value; found(box); }; found(box); }
      }
      function found(box) {
        var q = norm(st.q), r = box.querySelector('[data-r]'); if (q.length < 2) { r.innerHTML = ''; return; }
        var hit = list.filter(function (x) { var t = norm(x.name + ' ' + (x.name_ar || '')); return q.split(/\s+/).every(function (a) { return t.indexOf(a) !== -1; }); }).slice(0, 8);
        r.innerHTML = hit.length ? '<div class="rxf-res">' + hit.map(function (x, i) { return '<button type="button" data-hit="' + i + '"><span><b><bdi>' + esc(x.name) + '</bdi></b><small>' + esc([x.name_ar, x.form].filter(Boolean).join('، ')) + '</small></span><i>+</i></button>'; }).join('') + '</div>' : '<div class="rxf-note">لا يوجد دواء بهذا الاسم في القائمة.</div>';
        r.querySelectorAll('[data-hit]').forEach(function (b) { b.onclick = function () { var x = hit[b.getAttribute('data-hit')]; add('lines', line('drug', { name: x.name, name_ar: x.name_ar || '', form: x.form || '', manual: false }), drugs); }; });
      }
      function exs() {
        var box = $('[data-rxf-exs]'), n = st.exs.filter(function (l) { return !l.stopped; }).length;
        box.innerHTML = '<h4>التمارين <span>' + (n || '') + '</span></h4>' + st.exs.map(row).join('') + undo('exercise') + '<button type="button" class="rxf-b man" data-add>إضافة تمرين</button>';
        wire(box, 'exs', 'exercise', exs);
      }
      function add(key, l, draw) { st[key].push(l); st.q = ''; st.open = l.id; st.undo = null; st.dirty = true; draw(); var x = s.body.querySelector('[data-line="' + l.id + '"] input'); if (x) x.focus(); }
      function wire(box, key, kind, draw) {
        box.querySelector('[data-add]').onclick = function () { add(key, line(kind, kind === 'drug' && st.q ? { name: st.q.trim() } : {}), draw); };
        var un = box.querySelector('[data-rxf-undo]'); if (un) un.onclick = function () { st[key].splice(st.undo.i, 0, st.undo.l); st.undo = null; draw(); };
        box.querySelectorAll('[data-line]').forEach(function (el) {
          var all = st[key], l = all.filter(function (x) { return x.id === el.getAttribute('data-line'); })[0], i = all.indexOf(l);
          el.querySelectorAll('[data-k],[data-t]').forEach(function (f) {
            f.oninput = f.onchange = function () {
              var k = f.getAttribute('data-k'), t = f.getAttribute('data-t'); st.dirty = true;
              if (t != null) { l.times = times(l); l.times[t] = f.value.slice(0, 5); } else if (l[k] === f.value) return; else l[k] = f.value;
              if (k === 'freq') { l.times = times(l); draw(); var n = s.body.querySelector('[data-line="' + l.id + '"] [data-k="freq"]'); if (n) n.focus(); return; }
              el.querySelector('[data-tr]').innerHTML = status(l);
            };
          });
          el.querySelectorAll('[data-act]').forEach(function (b) {
            b.onclick = function () {
              var a = b.getAttribute('data-act');
              if (a === 'open') st.open = st.open === l.id ? null : l.id;
              else if (a === 'stop') { stop(l); return; }
              else if (a === 'del') { all.splice(i, 1); st.undo = { l: l, i: i }; st.dirty = true; }
              else { var j = i + (a === 'up' ? -1 : 1); all[i] = all[j]; all[j] = l; st.dirty = true; }
              draw();
            };
          });
        });
      }

      // -------------------------------------------------------------- keep what is typed while another screen of this window is open
      function hold() { st.diagnosis = $('#rx-diagnosis').value; st.free = $('#rx-body').value; if (icd) { var x = icd.patch(); st.code = x.diagnosis_icd_code || null; } return st; }
      s.body.oninput = function (e) { if (e.target.id === 'rx-diagnosis' || e.target.id === 'rx-body') st.dirty = true; };

      function stop(l) {
        var b = base[l.id], ex = l.kind === 'exercise', what = ex ? 'التمرين' : 'الدواء', it = items[l.id]; hold();
        function back() { form(c, st); }
        s.show('إيقاف ' + (ex ? 'تمرين' : 'دواء'), '<b class="rxf-nm"><bdi>' + esc(b.name) + '</bdi></b><p>' + (ex ? 'سيتوقف من اليوم.' : 'سيتوقف من الجرعة القادمة: ' + when(it.next, now()) + '.') + ' ما سُجِّل من قبل يبقى كما هو.</p>' +
          '<label>سبب الإيقاف (اختياري)<input id="rx-stop-why" maxlength="300" placeholder="يراه الفريق فقط"></label><div data-rxf-err></div><div class="rxf-acts"><button type="button" class="rxf-b del" data-rxf-stop>إيقاف ' + what + '</button><button type="button" class="rxf-b" data-rxf-back>رجوع</button></div>', back);
        s.body.querySelector('[data-rxf-back]').onclick = back;
        s.body.querySelector('[data-rxf-stop]').onclick = function (e) {
          var btn = e.currentTarget, why = s.body.querySelector('#rx-stop-why').value.trim(); if (btn.disabled) return; btn.disabled = true;
          // only this change is sent: the saved lines as they are, with this one stopped
          write({ id: rx.id, expected_updated_at: rx.updated_at, lines: rx.lines.map(function (x) { return x.id === l.id ? Object.assign({}, x, { stopped: true, stop_reason: why }) : x; }) }).then(function (row) {
            saved = true; var fresh = row.lines.filter(function (x) { return x.id === l.id; })[0], k = ex ? 'exs' : 'lines';
            rx = Object.assign({}, rx, row); st[k] = st[k].map(function (x) { return x.id === l.id ? line(l.kind, fresh) : x; }); st.open = null;
            toast('أُوقف ' + what + '.');
            return load(rx.id).catch(function () { return c; }).then(function (n) { form(n && n.now ? n : c, st); });
          }).catch(function (er) { btn.disabled = false; err(er); });
        };
      }
      function err(e) { var x = s.body.querySelector('[data-rxf-err]'); var m = 'لم يُحفظ. ' + (e && e.message || 'تأكد من الاتصال بالإنترنت ثم أعد المحاولة.'); if (x) x.innerHTML = '<div class="rxf-wn">' + esc(m) + '</div>'; else toast(m, 'error'); }

      function check() {
        var bad = null, all = st.lines.concat(st.exs).filter(function (l) { return !l.stopped; });
        all.forEach(function (l) {
          if (bad) return;
          var what = l.kind === 'drug' ? 'الدواء' : 'التمرين';
          if (!String(l.name).trim()) bad = [l, 'اكتب اسم ' + what + ' أو أزل السطر.']; else if (daysBad(l)) bad = [l, l.name + ': عدد الأيام من 1 إلى 365.']; else if (repeated(l)) bad = [l, l.name + ': مواعيد الجرعات مكررة.'];
        });
        if (bad) { st.open = bad[0].id; (bad[0].kind === 'drug' ? drugs : exs)(); toast(bad[1], 'error'); var x = s.body.querySelector('[data-line="' + bad[0].id + '"]'); if (x && x.scrollIntoView) x.scrollIntoView({ block: 'center' }); return false; }
        if (!String(st.doctor).trim()) { st.head = true; head(); toast('اختر الطبيب.', 'error'); var h = $('#rx-doctor-pick') || $('#rx-doctor'); if (h) h.focus(); return false; }
        if (!all.length && !st.free.trim() && !st.lines.length && !st.exs.length) { toast('أضف دواءً أو تمرينًا، أو اكتب نص الروشتة.', 'error'); return false; }
        return true;
      }
      function changed() {   // saved, still running, and its schedule is different now
        return st.lines.concat(st.exs).filter(function (l) { return stoppable(l) && !l.stopped && !same(sched(l), sched(line(l.kind, base[l.id]))); });
      }
      function timesText(l) { var m = missing(l); if (m === null || m.length) return 'تُطبع فقط، بلا متابعة'; return l.kind === 'exercise' ? use(Object.assign({}, l, { how: '', note: '' })) : clocks(l).map(clock).join(' و') + '، ' + daysWord(digits(l.days)); }
      function patch() {
        return Object.assign({ report_date: st.date || c.now.slice(0, 10), doctor_name: st.doctor.trim(), specialty: st.specialty.trim(), diagnosis: st.diagnosis.trim(), rx_free_text: st.free.trim(),
          lines: st.lines.concat(st.exs).map(function (l) { return l.stopped ? KEYS.reduce(function (o, k) { if (l[k] != null) o[k] = l[k]; return o; }, {}) : clean(l); }) }, st.icd || {}, rx ? { id: rx.id, expected_updated_at: rx.updated_at } : { new_id: newId });
      }
      $('#rx-save').onclick = function () {
        var al = $('[data-al-drug]'); if (al && al.value.trim()) { toast('احفظ الحساسية أولًا، أو اضغط «إلغاء» بجانبها', 'error'); al.focus(); return; }
        if (busy) return; hold(); var was = !!rx; if (icd) st.icd = icd.patch(); if (!check()) return;
        var ch = changed(); if (!ch.length) { send($('#rx-save'), was); return; }
        function back() { form(c, st); }
        s.show('تعديل الروشتة', '<div class="rxf-note">التعديل يبدأ من الجرعة القادمة. ما سُجِّل من قبل يبقى على المواعيد القديمة.</div>' + ch.map(function (l) {
          return '<div class="rxf-ln"><b class="rxf-nm"><bdi>' + esc(l.name) + '</bdi></b><div class="rxf-kv"><div><span>حتى ' + when(now(), now()) + '</span><b>' + esc(timesText(line(l.kind, base[l.id]))) + '</b></div><div><span>بعد الحفظ</span><b>' + esc(timesText(l)) + '</b></div></div></div>';
        }).join('') + '<div data-rxf-err></div><div class="rxf-acts"><button type="button" class="rxf-b p" data-rxf-ok>حفظ التعديل</button><button type="button" class="rxf-b" data-rxf-back>رجوع</button></div>', back);
        s.body.querySelector('[data-rxf-back]').onclick = back; s.body.querySelector('[data-rxf-ok]').onclick = function (e) { send(e.currentTarget, was); };
      };
      function send(btn, was) {
        busy = true; btn.disabled = true; btn.setAttribute('aria-busy', 'true'); s.el.querySelector('[data-rxf-x]').disabled = true;
        function free() { busy = false; btn.disabled = false; btn.removeAttribute('aria-busy'); s.el.querySelector('[data-rxf-x]').disabled = false; }
        write(patch()).then(function (row) {
          free(); saved = true; rx = Object.assign({}, rx || {}, row); s.guard = null;
          return load(rx.id).catch(function () { return null; }).then(function (n) { done(n && n.now ? n : null, was); });
        }).catch(function (e) { free(); err(e); });
      }
    }
    function write(x) { return Promise.resolve(DB.savePrescription(p.id, x, kit.me && kit.me.id)).then(function (r) { if (!r || !r.id) throw Error('لم يرد الخادم. أعد فتح الروشتة للتأكد.'); return r; }); }

    // ---------------------------------------------------------------- after saving
    function done(c, was) {
      var ls = (rx.lines || []).filter(function (l) { return !l.stopped; }), it = {}, off, kv = '';
      ((c && c.rx && c.rx.items) || []).forEach(function (i) { it[i.line_id] = i; });
      off = c ? ls.filter(function (l) { return !it[l.id]; }) : [];
      ls.forEach(function (l) {
        var i = it[l.id]; if (!i) return;
        kv += '<div><span><bdi>' + esc(l.name) + '</bdi></span><b>' + (l.kind === 'exercise' ? esc(freq(l.freq)[1]) + (i.next ? '، من ' + dayWord(i.next.slice(0, 10), c.now) : '') : i.left ? (was ? 'باقي ' : '') + doses(i.left) + (was ? '، القادمة ' : '، أولها ') + when(i.next, c.now) : 'انتهت مدته') + '</b></div>';
      });
      if (c && c.nutrition && c.portal_active) kv += '<div><span>الوجبات</span><b>من خطة التغذية الحالية</b></div>';
      var top = !c ? '<div class="rxf-wn">الروشتة محفوظة، وتعذّر عرض حالتها في البوابة<small>تأكد من الاتصال بالإنترنت، ثم افتحها من ملف المريض.</small></div>'
        : !c.portal_active ? '<div class="rxf-wn">المريض ليس له حساب مفعَّل في البوابة<small>الروشتة محفوظة ويمكن طباعتها، ولن تُسجَّل الجرعات. يمكن للاستقبال تفعيل الحساب.</small></div>'
        : c.rx && c.rx.portal_status === 'approved' ? '<div class="rxf-okb">تظهر للمريض في البوابة الآن<small>في «الوصفات والأدوية».</small></div>'
        : '<div class="rxf-wn">الروشتة لا تظهر للمريض في البوابة<small>ظهورها موقوف من ملف المريض.</small></div>';
      s.show('حُفظت الروشتة', top + (kv ? '<div class="rxf-kv">' + kv + '</div>' : '') + (off.length ? '<div class="rxf-wn">تُطبع فقط، بلا متابعة<small>' + off.map(function (l) { return '<bdi>' + esc(l.name) + '</bdi>'; }).join('، ') + '</small></div>' : '') +
        '<div class="rxf-acts"><button type="button" class="rxf-b p" data-rxf-print>طباعة</button>' + (c && c.rx && c.rx.can_edit ? '<button type="button" class="rxf-b" data-rxf-edit>تعديل</button>' : '') + '</div>');
      s.body.querySelector('[data-rxf-print]').onclick = function () { preview(function () { done(c, was); }); };
      var e = s.body.querySelector('[data-rxf-edit]'); if (e) e.onclick = start;
    }
    function preview(back) {
      s.show('معاينة الطباعة', '<style>' + PAGE_CSS + '</style><div class="rxf-pv" data-rxf-pv><div class="rxf-note">جارٍ التحميل…</div></div><button type="button" class="rxf-b p" data-rxf-go>طباعة</button>', back);
      var box = s.body.querySelector('[data-rxf-pv]');
      s.body.querySelector('[data-rxf-go]').onclick = function () { print(p, rx, kit); };
      fonts().then(function () {
        if (!d.body.contains(box)) return;
        box.innerHTML = paginate(p, rx, kit).map(function (h) { return '<div class="rxf-pg">' + h + '</div>'; }).join('');
        box.querySelectorAll('.rxf-pg').forEach(function (g) { var x = g.firstChild, k = g.clientWidth / (x.offsetWidth || 1); if (k) { x.style.transform = 'scale(' + k + ')'; x.style.transformOrigin = 'top left'; } });
      });
    }
    start();
    return s;
  }
  // The allergy state comes from ONE server function (patient_allergy_state, 20261224320000), wording included; a failed read never looks like «no allergy».
  function allergy(host, pid) {
    var CLS = { known: 'rxf-al', review: 'rxf-al', marked: 'rxf-al', none: 'rxf-okb', not_asked: 'rxf-wn' };
    function src(x) {
      return (x.from === 'doctor' ? 'سجّله ' + (x.by || 'الطبيب') + ' في ' + dmy(x.at) + ': ' : x.from === 'triage' ? 'المسجَّل في الفحص قبل الكشف ' + dmy(x.at) + ': ' : 'المسجَّل في الملف: ') + x.text;
    }
    function load() {
      host.innerHTML = '<div class="rxf-note" data-rxf-allergy="loading">جارٍ تحميل حالة الحساسية…</div>';
      new Promise(function (ok) { ok(w.SSMPDDb.patientAllergy(pid)); }).then(function (a) { if (!a || !CLS[a.state]) throw 0; draw(a); }).catch(function () {
        host.innerHTML = '<div class="rxf-wn" role="alert" data-rxf-allergy="failed">تعذّر تحميل حالة الحساسية<small>اسأل المريض عن حساسية الأدوية قبل كتابة الروشتة.</small><div class="rxf-acts"><button type="button" class="rxf-b" data-al-again>إعادة المحاولة</button></div></div>';
        host.querySelector('[data-al-again]').onclick = load;
      });
    }
    function draw(a, mode, val) {   // mode: null | 'edit' | 'sure'
      var n = a.none || {}, small = a.items.map(src);
      if (a.review && a.state === 'known') small.push('كل خانات التاريخ الصحي معلَّمة في الملف: تحتاج إلى مراجعة.');
      if (a.state === 'none') { small.push(n.from === 'doctor' ? 'سأله ' + (n.by || 'الطبيب') + ' في ' + dmy(n.at) : 'مكتوب في الفحص قبل الكشف ' + dmy(n.at)); if ((n.before || []).length) small.push('كان مسجَّلًا قبل ذلك: ' + n.before.join('، ')); }
      host.innerHTML = '<div class="' + CLS[a.state] + '" data-rxf-allergy="' + a.state + '">' + esc(a.text) + (small.length ? '<small>' + small.map(esc).join('<br>') + '</small>' : '') +
        (!a.can_record ? '' : mode === 'edit' ? '<div class="rxf-al-ed"><label>اسم الدواء<input data-al-drug maxlength="200" placeholder="اكتب اسم الدواء" value="' + esc(val || '') + '"></label><button type="button" class="rxf-b p" data-al-save>حفظ الحساسية</button>' +
            '<button type="button" class="rxf-b" data-al-none>لا حساسية، سألتُ المريض</button><button type="button" class="rxf-b" data-al-back>إلغاء</button></div>'
          : mode === 'sure' ? '<small role="alert"><b>مسجَّل من قبل: ' + esc((a.confirm || []).join('، ')) + '.</b> هل أكّد المريض أنه لا يعاني من حساسية أدوية؟</small><div class="rxf-acts"><button type="button" class="rxf-b del" data-al-sure>نعم، لا حساسية</button><button type="button" class="rxf-b" data-al-back>رجوع</button></div>'
          : '<div class="rxf-acts"><button type="button" class="rxf-b" data-al-edit>تسجيل الحساسية</button></div>') + '</div>';
      function on(k, f) { var b = host.querySelector('[data-al-' + k + ']'); if (b) b.onclick = f; }
      function send(state, sure) {
        var i = host.querySelector('[data-al-drug]'), v = i ? i.value.trim() : '', bs = host.querySelectorAll('button');
        if (state === 'drug' && !v) { toast('اكتب اسم الدواء', 'error'); i.focus(); return; }
        if (state === 'none' && v) { toast('امسح اسم الدواء أولًا، أو اضغط «حفظ الحساسية»', 'error'); i.focus(); return; }
        bs.forEach(function (b) { b.disabled = true; });
        new Promise(function (ok) { ok(w.SSMPDDb.recordPatientAllergy(pid, state, v, sure)); }).then(function (r) {
          if (!r || !CLS[r.state]) throw new Error('لم يؤكد الخادم الحفظ');
          if (r.confirm) { draw(r, 'sure'); return; }
          draw(r); toast('سُجّلت حالة الحساسية'); d.dispatchEvent(new w.CustomEvent('swnw:allergy-saved', { detail: { patient: pid } }));
        }).catch(function (e) { bs.forEach(function (b) { b.disabled = false; }); toast('لم تُحفظ الحساسية: ' + (e && e.message || 'حاول مرة أخرى'), 'error'); });   // what was typed stays
      }
      on('edit', function () { draw(a, 'edit'); host.querySelector('[data-al-drug]').focus(); }); on('back', function () { draw(a); });
      on('save', function () { send('drug'); }); on('none', function () { send('none'); }); on('sure', function () { send('none', true); });
    }
    load();
  }
  function food(c) {
    var n = c.nutrition; if (!n) return '';
    return '<section class="rxf-box"><h4>التغذية</h4><p>' + (n.name ? esc(n.name) : 'خطة تغذية') + '، من زيارة ' + dmy(n.date) + '.' + (c.portal_active ? ' تظهر للمريض مع الروشتة.' : '') + '</p><details class="rxf-food"><summary class="rxf-b">فتح خطة التغذية</summary>' +
      n.meals.map(function (m) { var g = Array.isArray(m.ingredients) ? m.ingredients.map(function (x) { return typeof x === 'object' && x ? x.name || '' : x; }).filter(Boolean).join('، ') : m.ingredients || ''; return '<div class="rxf-meal"><b>' + esc(m.name) + '</b><span>' + esc(g) + '</span></div>'; }).join('') + '</details></section>';
  }
  w.SSMPDRxForm = { open: open, print: print, paginate: paginate, use: use };
})(window, document);
