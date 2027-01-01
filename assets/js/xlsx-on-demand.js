/* Excel library on demand (owner 2026-12-16, speed checklist item 17).
   SheetJS (xlsx.full.min.js, about 880 KB, about 280 KB gzipped) used to download on EVERY open of the dashboard, about a tenth of
   the first open on a phone, although only the Excel import/export buttons use it. Now:
     - nothing is downloaded while the dashboard opens, and nothing at all for anyone who never presses an Excel button;
     - the first Excel press (import or export) loads it (a short «بيجهّز ملف Excel…» shows) and then does its job; after that the
       browser keeps it, so later presses are immediate;
     - every Excel button calls SSMPDXlsx.ready() / then() first; if it can't load, the button's own error or CSV fallback is used.
   (Measured: the background fetch only moved the download after «ready» without saving data, so it is not used.)
   Same file, same version, same URL as before. Nothing else changes. */
(function (w, d) {
  'use strict';
  if (w.SSMPDXlsx) return;
  var SRC = 'https://cdnjs.cloudflare.com/ajax/libs/xlsx/0.18.5/xlsx.full.min.js';
  var MSG = 'مكتبة Excel ما اتحمّلتش. اتأكد إن النت شغال وجرّب تاني.';
  var pending = null;
  function have() { return !!(w.XLSX && w.XLSX.utils); }
  function ready() {
    if (have()) return Promise.resolve(w.XLSX);
    if (pending) return pending;
    pending = new Promise(function (ok, fail) {
      var tag = d.querySelector('script[src="' + SRC + '"]'), done = false, timer, poll;
      function finish(err) {
        if (done) return; done = true; clearTimeout(timer); clearInterval(poll);
        if (!err && have()) { pending = null; return ok(w.XLSX); }
        pending = null; if (tag && tag.parentNode && !have()) tag.parentNode.removeChild(tag);
        fail(new Error(MSG));
      }
      if (!tag) {
        tag = d.createElement('script'); tag.src = SRC; tag.async = true; (d.head || d.documentElement).appendChild(tag);
        if (w.SSMPDToast && w.SSMPDToast.show) try { w.SSMPDToast.show('بيجهّز ملف Excel…'); } catch (_) {}
      }
      tag.addEventListener('load', function () { finish(); });
      tag.addEventListener('error', function () { finish(true); });
      poll = setInterval(function () { if (have()) finish(); }, 200);   // a tag that was already loading / loaded
      timer = setTimeout(function () { finish(true); }, 45000);
    });
    return pending;
  }
  // for buttons that build the file right away: runs fn now when the library is there (same as before), otherwise after it loads
  function then(fn) { if (have()) { try { return Promise.resolve(fn(w.XLSX)); } catch (e) { return Promise.reject(e); } } return ready().then(fn); }
  w.SSMPDXlsx = { ready: ready, have: have, then: then, src: SRC };
})(window, document);
