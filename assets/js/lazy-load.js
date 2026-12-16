/* Load a screen's own files when the screen opens (owner 2026-12-16 «موافق على القاعدة»: a new feature's JS loads with its
   screen, not on the first open of the dashboard — docs/owner-decisions/01-look-and-use/2026-12-16-new-feature-js-lazy.md).
   Usage, in the code that opens the new screen:
     SSMPDLazy.script(['assets/js/<feature>-helpers.js' + V1, 'assets/js/<feature>.js' + V1])
       .then(function () { window.SSMPDMyFeature.render(host); });
     SSMPDLazy.css('assets/css/<feature>.css' + V1);
   where V1 stands for the literal text "?v=1" written right after the real file name, inside the same string
   (spelled out here only so the stamper doesn't read this comment as a reference to a real file): after every merge scripts/stamp-versions.py replaces the token with the file's content
   hash, so a changed file is downloaded again and an unchanged one comes from the browser cache.
   - files in the list load one after the other (later ones may use earlier ones); each file is fetched once per page, a second
     call for the same file (any ?v=) gets the same promise;
   - if a file can't load, the promise rejects with a plain Arabic message, the broken tag is removed, and the next call retries.
   Nothing here is fetched by itself: it only loads what a screen asks for. */
(function (w, d) {
  'use strict';
  if (w.SSMPDLazy) return;
  var done = {}, MSG = 'ملف الشاشة ما اتحمّلش. اتأكد إن النت شغال وجرّب تاني.';
  function key(url) { return String(url).split('?')[0].split('#')[0]; }
  function one(url, kind) {
    var k = kind + ':' + key(url);
    if (done[k]) return done[k];
    var sel = kind === 'css' ? 'link[rel="stylesheet"][href^="' + key(url) + '"]' : 'script[src^="' + key(url) + '"]';
    var have = d.querySelector(sel);
    if (have && have.getAttribute('data-lazy') !== 'loading') return (done[k] = Promise.resolve());   // already on the page
    done[k] = new Promise(function (ok, fail) {
      var el = kind === 'css' ? d.createElement('link') : d.createElement('script');
      if (kind === 'css') { el.rel = 'stylesheet'; el.href = url; } else { el.src = url; el.async = false; }
      el.setAttribute('data-lazy', 'loading');
      el.onload = function () { el.setAttribute('data-lazy', 'done'); ok(); };
      el.onerror = function () { delete done[k]; if (el.parentNode) el.parentNode.removeChild(el); fail(new Error(MSG)); };
      (d.head || d.documentElement).appendChild(el);
    });
    return done[k];
  }
  function chain(list, kind) {
    var urls = Array.isArray(list) ? list : [list];
    return urls.reduce(function (p, u) { return p.then(function () { return one(u, kind); }); }, Promise.resolve());
  }
  w.SSMPDLazy = { script: function (list) { return chain(list, 'js'); }, css: function (list) { return chain(list, 'css'); } };
})(window, document);
