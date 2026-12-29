/* The typing sign in «أسئلة الدعم الفني» and «طلب تعديل» (owner 2026-12-29; help 'claude-asks'): three moving dots while support is really writing under MY question or request.
   - Never a guess: it shows what the server says now (support_typing_now, 20261229600000) and goes by itself when the server's time ends, also when the network is cut.
   - One small read each 5 seconds, only while one of the two windows shows a list and the page is seen. Closed window or hidden page: nothing at all. A server without it: asked once.
   - The windows call put(root) after they draw. A screen reader hears a change once, politely, from one place outside the redrawn list. */
(function (w, d) {
  'use strict';
  if (w.SSMPDTyping) return;
  var EVERY = 5000, SLOW = 20000, SAY = w.SSMPDModRequest.WORDS;
  var now = {} /* 'question:<id>' → { state, end } */, timer = 0, gone = 0, asking = false, off = false, last = 0, voice = null;
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function lists() { return [].filter.call(d.querySelectorAll('.mr-pop:not([hidden])'), function (p) { return p.querySelector('[data-ask-q],[data-ask-done],[data-itk^="request:"]'); }); }
  function keyOf(el) { return el.hasAttribute('data-itk') ? el.getAttribute('data-itk') : 'question:' + (el.getAttribute('data-ask-q') || el.getAttribute('data-ask-done')); }
  function sign(state) {
    var p = d.createElement('p'); p.className = 'sup-type'; p.setAttribute('data-sup-type', state);
    p.innerHTML = '<span>' + SAY[state] + '</span><i aria-hidden="true"><b></b><b></b><b></b></i>'; return p;
  }
  /* under the conversation, above the box */
  function put(root) {
    var t = Date.now(), all = [].slice.call(root.querySelectorAll('[data-ask-q],[data-ask-done],[data-itk^="request:"]')); if (root.matches('[data-itk^="request:"]')) all.push(root);
    all.forEach(function (el) {
      var x = now[keyOf(el)], state = x && x.end > t ? x.state : '', old = el.querySelector('[data-sup-type]'); if ((old ? old.getAttribute('data-sup-type') : '') === state) return;
      if (old) old.remove(); if (!state) return;
      var talk = el.querySelector('.ask-thread,.itk-m'), before = el.querySelector('.ask-sent,.ask-ch,textarea,[data-ask-more],[data-ask-remark-open],.itk-f');
      while (before && before.parentNode !== el) before = before.parentNode;
      if (talk) talk.after(sign(state)); else el.insertBefore(sign(state), before);
    });
    if (root.closest('.mr-pop')) start();
  }
  function everywhere() { lists().forEach(put); }
  function speak(text) {
    if (!voice) { voice = d.createElement('div'); voice.className = 'sup-voice'; voice.setAttribute('aria-live', 'polite'); voice.setAttribute('role', 'status'); d.body.appendChild(voice); }
    if (voice.textContent !== text) voice.textContent = text;
  }
  function take(r) {
    var t = Date.now(), next = {}, said = '';
    (r && r.items || []).forEach(function (i) { if (i.state !== 'typing' && i.state !== 'review' || !(i.left > 0)) return; var k = i.type + ':' + i.id; next[k] = { state: i.state, end: t + i.left * 1000 }; said = said || SAY[i.state]; });
    var over = Object.keys(now).some(function (k) { return !next[k] && now[k].end > t + 1500; });   /* gone before its time: the answer is there */
    now = next; speak(said); ended(); if (over && w.SSMPDModRequest.heard) w.SSMPDModRequest.heard();
  }
  /* draw, and again when the next one ends */
  function ended() {
    w.clearTimeout(gone); everywhere(); var t = Date.now(), ends = Object.keys(now).map(function (k) { return now[k].end; }).filter(function (e) { return e > t; });
    if (ends.length) gone = w.setTimeout(ended, Math.min.apply(null, ends) - t + 50); else speak('');
  }
  function ask() {
    timer = 0; if (off || asking || d.hidden || !lists().length || !client()) return; asking = true; last = Date.now(); var wait = EVERY, done = false;
    function end() { if (done) return; done = true; asking = false; w.clearTimeout(cut); if (!off && !timer) timer = w.setTimeout(ask, wait); }
    var cut = w.setTimeout(function () { wait = SLOW; end(); }, 10000);   /* an answer that never comes */
    Promise.resolve(client().rpc('support_typing_now')).then(function (r) { if (r.error) throw r.error; if (!done) take(r.data); }).catch(function (e) { if (e && (e.code === 'PGRST202' || /not find the function|function not found/i.test(e.message))) off = true; wait = SLOW; }).then(end);
  }
  function start() { if (off || timer || asking) return; timer = w.setTimeout(ask, Math.max(0, last + EVERY - Date.now())); }
  d.addEventListener('visibilitychange', function () { if (!d.hidden && lists().length) start(); });
  w.SSMPDTyping = { put: put };
})(window, document);
