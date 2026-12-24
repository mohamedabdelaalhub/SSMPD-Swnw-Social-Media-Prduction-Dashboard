/* Files with «طلب تعديل» and with an answer in «كلود بيسألك» (owner 2026-12-24; help 'modification-request'): up to 3 of PDF, Excel, Word, PNG / JPG, 10 MB each.
   - Loaded only when one of the two windows opens (modification-request.js → files()). A server without 20261224430000 → no button at all.
   - A file is read here before it is taken: its extension AND its first bytes / inside names must agree. Macro files and archives are refused.
     The bucket and the server function check type, size, count and folder again.
   - Look (owner 2026-12-25): one card, thin lines, a line icon in a white circle, the state as a coloured word; an error in plain words with the button that solves it.
   - A list = { items: [{ file, name, ext, path, fail }], bad: [{ name, why }] refused, wait, err }. A file that went up keeps its path, so pressing «ابعت» again does not send it twice.
   - Opening: a one-minute signed link that DOWNLOADS the file; nothing is ever shown inside the page. The original name is only a text (escaped). */
(function (w, d) {
  'use strict';
  if (w.SSMPDFiles) return;
  var BUCKET = 'modification-request-files', MAX = 10 * 1024 * 1024, COUNT = 3, OOXML = 'application/vnd.openxmlformats-officedocument.';
  var MIME = { pdf: 'application/pdf', xlsx: OOXML + 'spreadsheetml.sheet', xls: 'application/vnd.ms-excel', csv: 'text/csv', docx: OOXML + 'wordprocessingml.document', doc: 'application/msword', png: 'image/png', jpg: 'image/jpeg' };
  var M = { type: 'النوع ده مش مقبول. ابعت PDF أو Excel أو Word أو صورة PNG / JPG.', macro: 'الملف فيه ماكرو. احفظه Excel أو Word عادي وابعته.', zip: 'الملفات المضغوطة مش مقبولة. ابعت الملف نفسه.', size: 'أكبر من 10 ميجا.', empty: 'الملف فاضي.',
    inside: 'محتوى الملف مش زي نوعه أو عليه كلمة سر. افتحه واحفظه تاني وابعته.', read: 'مقدرتش أقرا الملف. اختاره تاني.' };
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function clean(n) { return String(n || '').replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]/g, '').trim() || 'ملف'; }
  function size(b) { return b < 1048576 ? Math.max(1, Math.round(b / 1024)) + ' KB' : (b / 1048576).toFixed(1) + ' MB'; }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }

  /* ---------- is it really what its name says? ---------- */
  function bytes(f) { return new Promise(function (ok, no) { var r = new w.FileReader(); r.onload = function () { ok(new Uint8Array(r.result)); }; r.onerror = function () { no(new Error(M.read)); }; r.readAsArrayBuffer(f); }); }
  function starts(b, a) { return a.every(function (x, i) { return b[i] === x; }); }
  function text(b, from, to) { var s = ''; for (var i = from; i < to; i += 8192) s += String.fromCharCode.apply(null, b.subarray(i, Math.min(to, i + 8192))); return s; }
  /* the names inside a docx / xlsx (a zip), from its own list at the end; null = not a whole zip */
  function zipNames(b) {
    function u16(i) { return b[i] | b[i + 1] << 8; } function u32(i) { return (u16(i) | u16(i + 2) << 16) >>> 0; }
    var e = b.length - 22, stop = Math.max(0, e - 65535), out = [];
    while (e >= stop && u32(e) !== 0x06054b50) e--;
    if (e < stop || e < 0) return null;
    for (var n = u16(e + 10), p = u32(e + 16); n > 0; n--) { if (p + 46 > b.length || u32(p) !== 0x02014b50) return null; var l = u16(p + 28); out.push(text(b, p + 46, Math.min(b.length, p + 46 + l))); p += 46 + l + u16(p + 30) + u16(p + 32); }
    return out;
  }
  function wide(s) { return s.split('').join('\0') + '\0'; }
  function problem(ext, b) {
    if (!b.length) return M.empty;
    if (ext === 'pdf') return text(b, 0, Math.min(1024, b.length)).indexOf('%PDF-') !== -1 ? '' : M.inside;
    if (ext === 'png') return starts(b, [137, 80, 78, 71, 13, 10, 26, 10]) ? '' : M.inside;
    if (ext === 'jpg') return starts(b, [255, 216, 255]) ? '' : M.inside;
    if (ext === 'csv') { var utf16 = starts(b, [255, 254]) || starts(b, [254, 255]); return !utf16 && b.indexOf(0) !== -1 || /^\s*(%PDF|<(!doctype|html|script|svg|\?xml))/i.test(text(b, 0, Math.min(512, b.length)).replace(/^\u00ef\u00bb\u00bf/, '').replace(/^\u00ff\u00fe|\0/g, '')) ? M.inside : ''; }
    if (ext === 'xlsx' || ext === 'docx') {
      var names = starts(b, [80, 75, 3, 4]) && zipNames(b); if (!names) return M.inside;
      if (names.some(function (n) { return /vbaproject|macrosheets\//i.test(n); })) return M.macro;
      return names.indexOf('[Content_Types].xml') !== -1 && names.some(function (n) { return n.indexOf(ext === 'xlsx' ? 'xl/' : 'word/') === 0; }) ? '' : M.inside;
    }
    if (!starts(b, [208, 207, 17, 224, 161, 177, 26, 225])) return M.inside;   /* xls / doc: the old Office container, its parts are named in UTF-16 */
    var s = text(b, 0, b.length); if (s.indexOf(wide('_VBA_PROJECT')) !== -1) return M.macro;
    return (ext === 'doc' ? s.indexOf(wide('WordDocument')) !== -1 : s.indexOf(wide('Workbook')) !== -1 || s.indexOf(wide('Book') + '\0\0') !== -1) ? '' : M.inside;
  }
  function check(f) {
    var ext = (/\.([^.]+)$/.exec(clean(f.name)) || [])[1]; ext = String(ext || '').trim().toLowerCase(); if (ext === 'jpeg') ext = 'jpg';
    var bad = /^(xlsm|xlsb|xltm|xlam|docm|dotm)$/.test(ext) ? M.macro : /^(zip|rar|7z|gz|tar|tgz|bz2|xz|cab|iso)$/.test(ext) ? M.zip : !Object.prototype.hasOwnProperty.call(MIME, ext) ? M.type : f.size > MAX ? M.size : '';
    return bad ? Promise.reject(new Error(bad)) : bytes(f).then(function (b) { bad = problem(ext, b); if (bad) throw new Error(bad); return ext; });
  }

  /* ---------- the chosen list ---------- */
  function list() { return { items: [], bad: [], wait: 0, err: '' }; }
  /* the window is drawn again after each step: bring this part back in sight once the page settled */
  function look(L) { w.setTimeout(function () { var h = d.querySelector('.mr-pop:not([hidden]) [data-rf="' + L.key + '"]'), e = h && (h.querySelector('.rf-err,.rf-fail,.rf-up') || h); if (e && e.scrollIntoView) e.scrollIntoView({ block: 'nearest' }); }, 150); }
  function pick(L, files, room, paint) {
    var all = [].slice.call(files || []); if (!all.length) return Promise.resolve(); L.err = ''; L.bad = []; L.wait++; paint();
    return all.reduce(function (p, f) {
      return p.then(function () {
        if (L.items.some(function (x) { return x.name === clean(f.name) && x.file.size === f.size; })) return;
        if (L.items.length >= room) { L.err = '3 ملفات بالكتير. شيل ملف علشان تضيف غيره.'; return; }
        return check(f).then(function (ext) { L.items.push({ file: f, name: clean(f.name), ext: ext, path: '', fail: false }); }, function (e) { L.bad.push({ name: clean(f.name), why: e.message }); });
      });
    }, Promise.resolve()).then(function () { L.wait--; paint(); look(L); });
  }
  function icon(p) { return '<span class="rf-ic" aria-hidden="true"><svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">' + p + '</svg></span>'; }
  var FILE = '<path d="M7 3h7l4 4v14H7z"></path><path d="M14 3v4h4"></path>', PLUS = '<path d="M12 6v12M6 12h12"></path>';
  function names(n, under) { return '<span class="rf-tx"><bdi>' + esc(n) + '</bdi><small>' + under + '</small></span>'; }
  function state(x, busy) { return x.fail && !busy ? '<span class="rf-st bad">ما اترفعش</span>' : x.path ? '<span class="rf-st ok">اترفع</span>' : '<span class="rf-st">' + (busy ? 'بيترفع' : 'مستني الإرسال') + '</span>'; }
  /* the picture box got files (dropped, pasted or chosen): the first picture is for it, everything else belongs to the list */
  function split(files) { var a = [].slice.call(files || []), pic = a.filter(function (f) { return /^image\//.test(f.type); })[0]; return { pic: pic || null, rest: a.filter(function (f) { return f !== pic; }) }; }
  /* key: tells the window which list it is; room: how many may still be added; o: { busy, off } */
  function html(L, key, room, o) {
    L.key = key; var k = esc(key), dis = o.busy || o.off || L.wait ? ' disabled' : '', add = L.items.length < room && !o.busy, failed = !o.busy && L.items.some(function (x) { return x.fail; });
    return '<div class="rf" data-rf="' + k + '">' + L.items.map(function (x, i) {
      return '<div class="rf-row">' + icon(FILE) + names(x.name, '<span dir="ltr">' + size(x.file.size) + '</span> · ' + state(x, o.busy)) + '<button type="button" class="rf-x" data-rf-x="' + i + '" data-rf-key="' + k + '" aria-label="شيل ' + esc(x.name) + '" title="شيل الملف"' + dis + '>✕</button></div>';
    }).join('') +
      (failed ? '<div class="rf-line rf-fail" role="alert"><span>كلامك وملفاتك لسه موجودين.</span><button type="button" class="rf-go" data-rf-retry="' + k + '">جرّب تاني</button></div>' : '') +
      (L.bad.length || L.err ? '<div class="rf-err" role="alert">' + L.bad.map(function (x) { return '<div class="rf-bad">' + icon(FILE) + names(x.name, '<span class="rf-st bad">مرفوض</span> · ' + esc(x.why)) + '</div>'; }).join('') +
        (L.err ? '<div class="rf-line"><span>' + esc(L.err) + '</span></div>' : '') + (L.bad.length && add ? '<div class="rf-line"><button type="button" class="rf-go" data-rf-again>اختار ملف تاني</button></div>' : '') + '</div>' : '') +
      (o.busy && L.items.length ? '<div class="rf-line rf-up" role="status"><progress max="100" value="0" aria-label="رفع الملفات"></progress><span class="rf-st" data-rf-pct>بيترفع…</span></div>' : '') +
      (add ? '<label class="rf-add" tabindex="0" role="button">' + icon(PLUS) + '<span class="rf-tx"><b>' + (L.wait ? 'بيتراجع…' : L.items.length ? 'ضيف ملف' : 'ضيف ملف (Excel أو PDF أو Word)') + '</b><small>' + (L.items.length ? 'PDF أو Excel أو Word أو صورة. ' : '') + '3 ملفات بالكتير، 10 ميجا للملف.</small></span><input type="file" multiple accept=".pdf,.xlsx,.xls,.csv,.docx,.doc,.png,.jpg,.jpeg" data-rf-file="' + k + '" aria-label="ضيف ملف"' + dis + '></label>' : '') + '</div>';
  }

  /* ---------- sending: one after the other; the bar counts the bytes of all of them ---------- */
  function upload(path, blob, onPct) {
    var D = w.SSMPDDb, c = client();
    if (D && D.uploadWithProgress && w.XMLHttpRequest) return D.uploadWithProgress(BUCKET, path, blob, { onProgress: onPct });
    if (!c || !c.storage) return Promise.reject(new Error('مفيش اتصال بالسيرفر'));
    return c.storage.from(BUCKET).upload(path, blob, { upsert: false, contentType: blob.type }).then(function (r) { if (r.error) throw r.error; });
  }
  function send(L, me, host) {
    L.err = ''; L.items.forEach(function (x) { x.fail = false; }); look(L); var total = L.items.reduce(function (n, x) { return n + x.file.size; }, 0) || 1, done = 0;
    function show(now) { var b = host && host.querySelector('.rf-up'); if (!b) return; var v = Math.min(100, Math.round((done + now) / total * 100)); b.firstChild.value = v; b.lastChild.textContent = 'بيترفع ' + v + '%'; }
    return L.items.reduce(function (p, x) {
      return p.then(function () {
        if (x.path && x.path.indexOf(me + '/') === 0) return; x.path = '';
        var path = me + '/' + uuid() + '.' + x.ext;   /* the blob carries the type we checked, not the one the device guessed */
        return upload(path, x.file.slice(0, x.file.size, MIME[x.ext]), function (v) { show(x.file.size * v / 100); }).then(function () { x.path = path; }, function () { x.fail = true; var e = new Error('الملف ما اترفعش'); e.shown = true; look(L); throw e; });
      }).then(function () { done += x.file.size; show(0); var st = host && host.querySelectorAll('.rf-row .rf-st')[L.items.indexOf(x)]; if (st) { st.className = 'rf-st ok'; st.textContent = 'اترفع'; } });
    }, Promise.resolve()).then(function () { return L.items.map(function (x) { return { path: x.path, name: x.name }; }); });
  }

  /* ---------- what was sent already ---------- */
  function read(all) {
    var c = client(); if (!c) return Promise.resolve(null);
    return Promise.resolve(c.rpc('modification_request_files', { p_all: !!all })).then(function (r) { return !r.error && r.data && r.data.items ? r.data : null; }, function () { return null; });
  }
  function sent(files) {
    return files && files.length ? '<div class="rf rf-sent">' + files.map(function (f) { return '<button type="button" class="rf-get" data-rf-open="' + esc(f.path) + '" data-rf-name="' + esc(f.name) + '">' + icon(FILE) + names(f.name, '<span dir="ltr">' + size(Number(f.size) || 0) + '</span><span class="rf-st bad" role="alert"></span>') + '</button>'; }).join('') + '</div>' : '';
  }
  function open(b) {
    var st = b.querySelector('.rf-st'); st.textContent = '';
    return Promise.resolve().then(function () { return client().storage.from(BUCKET).createSignedUrl(b.getAttribute('data-rf-open'), 60, { download: b.getAttribute('data-rf-name') }); }).then(function (r) {
      if (r.error || !r.data) throw new Error(); var a = d.createElement('a'); a.href = r.data.signedUrl; a.rel = 'noopener'; a.target = '_blank'; d.body.appendChild(a); a.click(); a.remove();
    }).catch(function () { st.textContent = ' · ما اتفتحش. دوس عليه تاني'; });
  }
  /* the input is hidden (so the page adds no second upload card; dropping and pasting on the button still work): the button opens it from the keyboard */
  d.addEventListener('keydown', function (e) { if ((e.key === 'Enter' || e.key === ' ') && e.target.matches && e.target.matches('.rf-add')) { e.preventDefault(); e.target.querySelector('input').click(); } });
  d.addEventListener('click', function (e) { var b = e.target.closest && e.target.closest('[data-rf-again]'); if (b) b.closest('.rf').querySelector('input').click(); });
  w.SSMPDFiles = { COUNT: COUNT, list: list, pick: pick, split: split, html: html, send: send, read: read, sent: sent, open: open, check: check };
})(window, document);
