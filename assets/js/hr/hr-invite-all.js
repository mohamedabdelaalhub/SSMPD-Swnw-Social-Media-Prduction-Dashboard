/* «دعوات الدخول» — send every waiting invitation from the top of the people list (owner 2026-12-23 «نبعت لكل الاطباء الباقيين»).
   Uses only what the person file already uses: hrAccountStatus(person) then staffAccountInvite(job). One after the other; only
   «pending» / «failed» are sent (never «sent», «sending» or «delivery_unknown»), and each one is re-checked right before it is sent.
   Statuses are read lazily (4 at a time) and kept for the session. Leaving the screen stops after the current one. */
(function (w, d) {
  'use strict';
  var WAIT = { pending: 1, failed: 1 }, cache = {}, scan = null, box = null, owner = null, people = [], run = null, step = 'idle';
  function me() { var a = w.SSMPDAuth && w.SSMPDAuth.currentAdmin; return a ? a.id : null; }
  function el(tag, cls, text) { var n = d.createElement(tag); if (cls) n.className = cls; if (text != null) n.textContent = text; return n; }
  function btn(label, cls, fn) { var b = el('button', 'btn ' + cls, label); b.type = 'button'; b.onclick = fn; return b; }
  function read(id) { return w.SSMPDDb.hrAccountStatus(id).then(function (j) { cache[id] = j || null; return cache[id]; }); }
  function waiting() { return people.filter(function (p) { var j = cache[p.id]; return j && WAIT[j.status]; }); }
  function load() {
    if (scan) return scan;
    var who = owner, todo = people.filter(function (p) { return cache[p.id] === undefined; }), i = 0;
    function next() { if (who !== me() || i >= todo.length) return Promise.resolve(); var p = todo[i++]; return read(p.id).catch(function () { /* unknown: not offered, read again next time */ }).then(next); }
    scan = Promise.all([next(), next(), next(), next()]).then(function () { scan = null; });
    return scan;
  }
  function names(list) { var ul = el('ul', 'hia-names'); list.forEach(function (t) { ul.appendChild(el('li', '', t)); }); return ul; }
  function draw() {
    if (!box) return;
    box.textContent = ''; box.hidden = false;
    var list = waiting();
    if (step === 'sending') {
      var p = el('p', 'hia-title', 'بيتبعت ' + Math.min(run.done + 1, run.total) + ' من ' + run.total + (run.name ? ' — ' + run.name : '')); p.setAttribute('role', 'status'); box.appendChild(p);
      var bar = el('progress', 'hia-progress'); bar.max = run.total; bar.value = run.done; box.appendChild(bar);
      var stop = btn(run.stop ? 'هيقف بعد الحالية…' : 'إيقاف بعد الحالية', 'ghost', function () { run.stop = true; draw(); }); stop.disabled = run.stop; stop.setAttribute('data-hia', 'stop'); box.appendChild(stop);
      return;
    }
    if (step === 'result') {
      var head = el('div', 'hia-row'); head.appendChild(el('p', 'hia-title', 'اتبعت ' + run.sent.length + ' · ما اتبعتش ' + run.failed.length + (run.left ? ' · فاضل ' + run.left : ''))); head.firstChild.setAttribute('role', 'status');
      var x = btn('✕', 'ghost hia-x', function () { step = 'idle'; run = null; draw(); }); x.setAttribute('aria-label', 'إغلاق'); x.setAttribute('data-hia', 'close'); head.appendChild(x); box.appendChild(head);
      if (run.sent.length) { box.appendChild(el('p', 'hia-ok', 'اتبعتت:')); box.appendChild(names(run.sent)); }
      if (run.failed.length) { box.appendChild(el('p', 'hia-bad', 'ما اتبعتتش:')); box.appendChild(names(run.failed)); }
      return;
    }
    if (!list.length) { box.hidden = true; return; }
    var row = el('div', 'hia-row'), title = el('p', 'hia-title', list.length + ' دعوة دخول لسه ما اتبعتتش'); row.appendChild(title);
    if (step === 'confirm') {
      title.textContent = 'هتتبعت ' + list.length + ' دعوة دخول على الإيميل، واحدة ورا التانية. متأكد؟';
      var yes = btn('أيوه، ابعت', 'btn-primary', send), no = btn('رجوع', 'ghost', function () { step = 'idle'; draw(); }); yes.setAttribute('data-hia', 'yes'); no.setAttribute('data-hia', 'back');
      var acts = el('div', 'hia-acts'); acts.appendChild(yes); acts.appendChild(no); row.appendChild(acts);
    } else { var all = btn('ابعتهم كلهم', 'btn-primary', function () { step = 'confirm'; draw(); }); all.setAttribute('data-hia', 'all'); row.appendChild(all); }
    box.appendChild(row);
    var det = el('details', 'hia-who'); det.appendChild(el('summary', '', 'مين دول؟')); det.appendChild(names(list.map(function (p) { return p.full_name + (cache[p.id].status === 'failed' ? ' — المحاولة اللي فاتت ما نجحتش' : ''); }))); box.appendChild(det);
  }
  function send() {
    var queue = waiting(), who = owner; if (!queue.length || step === 'sending') return;
    step = 'sending'; run = { total: queue.length, done: 0, sent: [], failed: [], left: 0, stop: false, name: '' };
    var r = run;
    function note(p, why) { r.failed.push(p.full_name + (why ? ' — ' + why : '')); }
    function one(i) {
      if (i >= queue.length || r.stop || who !== me() || !box.isConnected) { r.left = queue.length - i; return Promise.resolve(); }
      var p = queue[i]; r.name = p.full_name; draw();
      return read(p.id).then(function (job) {
        if (!job || !WAIT[job.status]) { if (job && job.status === 'sent') r.sent.push(p.full_name); else note(p, 'الحالة اتغيّرت؛ راجع ملفه'); return null; }
        return w.SSMPDDb.staffAccountInvite(job.job_id).then(function (res) {
          var s = res && res.status; if (s === 'sent') { cache[p.id] = { job_id: job.job_id, status: 'sent' }; r.sent.push(p.full_name); return null; }
          note(p, 'الإرسال غير مؤكد؛ راجع ملفه'); return read(p.id);
        });
      }).catch(function (e) { note(p, (e && e.message) || 'تعذر الإرسال'); delete cache[p.id]; return read(p.id).catch(function () {}); })
        .then(function () { r.done++; return one(i + 1); });
    }
    one(0).then(function () { if (who !== me() || run !== r) return; step = 'result'; draw(); });
  }
  /* host: an empty node at the top of the people list; the same box is moved there on every redraw */
  function mount(host, data) {
    if (!host || !data || !data.can_manage) return;
    if (owner !== me()) { owner = me(); cache = {}; scan = null; run = null; step = 'idle'; box = null; }
    people = (data.people || []).filter(function (p) { return p.admin_id && p.status !== 'ended'; });
    if (!box) { box = el('section', 'hpl-card hia'); box.setAttribute('data-hia-box', ''); box.setAttribute('aria-label', 'دعوات الدخول'); box.hidden = true; }
    host.appendChild(box);
    if (step !== 'idle') { draw(); return; }
    draw(); load().then(function () { if (step === 'idle') draw(); });
  }
  w.SSMPDHrInviteAll = { mount: mount };
})(window, document);
