/* «إهلاك الشهر» (owner 2026-12-22 «موافق ابدأ البناء», mockup on branch claude/month-depreciation-mockup): the whole month's
   depreciation as ONE request with ONE approval. Lazy-loaded (SSMPDLazy) from two places:
   - الحسابات ← الأصول والإهلاك ← «إهلاك الشهر» (finance-business.js) → open(): month, total, by type, late assets, «ابعت للاعتماد»;
   - «للمراجعة النهاردة» ← «افتح وراجع» (today-review-inbox.js) → review(id): the same summary with «اعتماد» / «رفض».
   Server: public.clinic_finance_month_depreciation (20261222180000) — it computes every number and enforces maker ≠ approver.
   Every sheet has ✕ (Esc and the backdrop also close) and an inner view has → back. */
(function (w, d) {
  'use strict';
  var MON = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
  var S = null; /* { box, body, title, month, data, done } */
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(n) { return w.SSMPDMoney ? w.SSMPDMoney.format(Number(n) || 0) : (Number(n) || 0).toFixed(2); }
  function money(n) { return '<bdi>' + num(n) + '</bdi> ج.م'; }
  function mon(m) { var p = String(m || '').split('-'); return (MON[Number(p[1]) - 1] || '') + ' ' + p[0]; }
  function cnt(n) { n = Number(n) || 0; return n === 1 ? 'أصل واحد' : n === 2 ? 'أصلين' : n + (n % 100 >= 3 && n % 100 <= 10 ? ' أصول' : ' أصل'); }
  function day(v) { return v ? new Date(v).toLocaleDateString('en-GB', { timeZone: 'Africa/Cairo' }) : ''; }
  function uuid() { return w.crypto && w.crypto.randomUUID ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function norm(s) { return String(s || '').toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (c) { return c.charCodeAt(0) - 1632; }); }
  function toast(t) { if (w.SSMPDToast && w.SSMPDToast.show) w.SSMPDToast.show(t); }
  function rpc(action, p) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('clinic_finance_month_depreciation', { p_action: action, p: p || {} })).then(function (r) { if (r && r.error) throw new Error(r.error.message || 'حصل خطأ'); return r ? r.data : null; });
  }
  function css() {
    if (d.getElementById('mdp-css')) return; var s = d.createElement('style'); s.id = 'mdp-css';
    s.textContent = '.mdp-back{position:fixed;inset:0;background:rgba(22,33,46,.45);z-index:9200;display:grid;place-items:center;padding:12px}.mdp{--l:#E1E5EC;--k:#F6F7F9;--i2:#4A5261;background:#fff;color:#16212E;border-radius:20px;width:100%;max-width:560px;max-height:calc(100dvh - 24px);overflow:auto;font-size:15px;line-height:1.65;font-variant-numeric:tabular-nums}.mdp *{box-sizing:border-box;min-width:0}.mdp [hidden]{display:none!important}' +
      '.mdp header{position:sticky;top:0;z-index:2;background:#fff;display:flex;align-items:center;gap:8px;padding:10px 14px;border-bottom:1px solid var(--l)}.mdp h3{flex:1;margin:0;font-size:17px;color:#0F369D}.mdp .x{width:44px;height:44px;flex:none;border:0;border-radius:12px;background:var(--k);color:#16212E;font:18px/1 system-ui;cursor:pointer}' +
      '.mdp-b{padding:14px;display:grid;gap:12px}.mdp-two{display:grid;gap:12px}.mdp-c{display:grid;gap:12px;align-content:start}.mdp p{margin:0}.mdp .b{min-height:44px;border-radius:12px;border:1px solid var(--l);background:#fff;color:#16212E;font:inherit;font-weight:700;padding:6px 16px;cursor:pointer}.mdp .p{background:#0F369D;border-color:#0F369D;color:#fff}.mdp .no{color:#D0402A;border-color:#F3C7BF}.mdp .b[disabled]{background:var(--k);color:#6b7480;border-color:var(--l);cursor:default}.mdp-acts{display:flex;gap:8px}.mdp-acts .b{flex:1}' +
      '.mdp-mon{display:flex;align-items:center;justify-content:space-between;gap:8px;width:100%;border:1.5px solid var(--l);border-radius:12px;min-height:48px;padding:4px 14px;background:#fff;color:inherit;font:inherit;cursor:pointer}.mdp-mon b{font-size:16px}.mdp-mon span{color:var(--i2);font-size:13px}.mdp-cal{border:1.5px solid var(--l);border-radius:12px;padding:10px;display:grid;gap:8px}.mdp-y{display:flex;align-items:center;justify-content:space-between}.mdp-g{display:grid;grid-template-columns:repeat(3,1fr);gap:6px}.mdp-g .b{padding:4px}.mdp-g .b.on{background:#0F369D;color:#fff}' +
      '.mdp-tot{background:#EEF2FB;border-radius:16px;padding:14px;display:flex;align-items:end;justify-content:space-between;gap:10px}.mdp-tot b{display:block;font-size:28px;line-height:1.2;color:#0F369D}.mdp-tot small{font-size:13px;color:var(--i2)}.mdp-tot strong{white-space:nowrap}' +
      '.mdp-r{display:grid;grid-template-columns:minmax(0,1fr) auto 14px;gap:0 10px;align-items:center;width:100%;min-height:52px;padding:6px 2px;border:0;border-bottom:1px solid var(--l);background:none;font:inherit;color:inherit;text-align:start}button.mdp-r{cursor:pointer}.mdp-r:last-child{border-bottom:0}.mdp-r b{line-height:1.4;overflow-wrap:anywhere}.mdp-r small,.mdp-s small{display:block;color:var(--i2);font-size:13px;line-height:1.4}.mdp-r i{font:20px/1 system-ui;color:#6b7480}.mdp-r i,.mdp-y .b{direction:ltr;unicode-bidi:isolate}.mdp-n{white-space:nowrap;font-weight:700}' +
      '.mdp-s{border-radius:14px;background:var(--k);padding:4px 12px}.mdp-s summary{min-height:44px;display:flex;align-items:center;gap:8px;font-weight:700;cursor:pointer;list-style:none}.mdp-s summary::-webkit-details-marker{display:none}.mdp-s summary::after{content:"⌄";margin-inline-start:auto;font:18px/1 system-ui}.mdp-s[open] summary::after{content:"⌃"}.mdp-s ul{list-style:none;margin:0;padding:0}.mdp-s li{padding:8px 0;border-top:1px solid var(--l);overflow-wrap:anywhere}.mdp-s .b{width:100%;margin:4px 0 10px}.mdp-s.late{background:#FEF1EB}.mdp-s.late li{border-color:#f7d5c5;display:flex;align-items:center;gap:8px;justify-content:space-between}.mdp-tag{background:#F15A22;color:#fff;border-radius:99px;padding:1px 10px;font-size:13px;font-weight:700;white-space:nowrap}' +
      '.mdp-how summary{color:#0F369D;font-weight:700;font-size:14px;min-height:44px;display:inline-flex;align-items:center;cursor:pointer;text-decoration:underline;text-underline-offset:4px;list-style:none}.mdp-how p{background:var(--k);border-radius:12px;padding:10px 12px;font-size:14px}.mdp-st{border-radius:14px;padding:11px 14px;font-weight:700;background:var(--k)}.mdp-st small{display:block;font-weight:400;font-size:14px;color:#16212E;overflow-wrap:anywhere}.mdp-st.o{background:#FEF1EB;color:#B8410F}.mdp-st.g{background:var(--c-positive-tint,#E3F6F8)}.mdp-st.r{background:#FBEDEA;color:#9d2b19}' +
      '.mdp-m{color:var(--i2);font-size:14px}.mdp-err{color:#B3261E;font-size:14px;font-weight:700}.mdp label{display:grid;gap:4px;font-weight:700;font-size:14px}.mdp label i{color:#D0402A;font-style:normal}.mdp input,.mdp textarea{font:inherit;font-size:16px;width:100%;border:1.5px solid var(--l);border-radius:12px;padding:10px 14px;min-height:46px;background:#fff;color:#16212E}.mdp :focus-visible{outline:3px solid #F15A22;outline-offset:2px}' +
      '@media(min-width:1000px){.mdp.wide{max-width:1040px}.mdp.wide .mdp-two{display:grid;grid-template-columns:1.35fr 1fr;gap:20px;align-items:start}.mdp.wide .mdp-b{padding:20px}}@media(max-width:600px){.mdp-back{padding:0;place-items:end stretch}.mdp{border-radius:20px 20px 0 0;max-height:94dvh}}';
    d.head.appendChild(s);
  }
  function close() { if (!S) return; var x = S; S = null; x.box.remove(); d.removeEventListener('keydown', onKey); if (x.from && x.from.focus) try { x.from.focus(); } catch (_) {} }
  function onKey(e) { if (e.key === 'Escape') close(); }
  function shell() {
    css(); close();
    var b = d.createElement('div'); b.className = 'mdp-back'; b.innerHTML = '<section class="mdp" role="dialog" aria-modal="true" aria-labelledby="mdp-t" tabindex="-1"></section>';
    d.body.appendChild(b); S = { box: b, el: b.firstChild, from: d.activeElement };
    b.addEventListener('click', function (e) { if (e.target === b) close(); }); d.addEventListener('keydown', onKey); return S;
  }
  /* title + body; back = the previous view (→), otherwise ✕ only; ✕ is always there */
  function view(title, html, back, wide) {
    if (!S) return null;
    S.el.className = 'mdp' + (wide ? ' wide' : '');
    S.el.innerHTML = '<header>' + (back ? '<button type="button" class="x" data-mdp-back aria-label="رجوع">→</button>' : '') + '<h3 id="mdp-t">' + esc(title) + '</h3><button type="button" class="x" data-mdp-x aria-label="قفل">✕</button></header><div class="mdp-b">' + html + '</div>';
    S.el.querySelector('[data-mdp-x]').onclick = close; if (back) S.el.querySelector('[data-mdp-back]').onclick = back;
    S.el.scrollTop = 0; try { S.el.focus(); } catch (_) {} return S.el;
  }
  function loading(title) { view(title, '<p class="mdp-m">جاري التحميل…</p>'); }
  function failed(title, e, again) {
    var el = view(title, '<p class="mdp-err" role="alert">' + esc((e && e.message) || 'حصل خطأ') + '</p><button type="button" class="b" data-mdp-again>جرّب تاني</button>'); if (el) el.querySelector('[data-mdp-again]').onclick = again;
  }
  function run(btn, job) { /* one press = one call; the server's message shows next to the button */
    var box = S && S.el.querySelector('[data-mdp-err]'), all = S ? S.el.querySelectorAll('.mdp-acts .b,[data-mdp-send]') : [], own = S;
    all.forEach(function (b) { b.disabled = true; }); if (box) box.hidden = true;
    return job().catch(function (e) { if (S !== own) return; all.forEach(function (b) { b.disabled = false; }); if (box) { box.hidden = false; box.textContent = (e && e.message) || 'حصل خطأ'; } });
  }

  /* ---------- pieces ---------- */
  function total(v) { return '<div class="mdp-tot"><div><small>إجمالي إهلاك الشهر</small><b>' + money(v.total) + '</b></div><strong>' + cnt(v.count) + '</strong></div>'; }
  function types(v) { var m = {}, l = []; (v.assets || []).forEach(function (a) { var t = m[a.type]; if (!t) { t = m[a.type] = { type: a.type, n: 0, c: 0, list: [] }; l.push(t); } t.n++; t.c += Math.round(Number(a.amount) * 100); t.list.push(a); }); return l.sort(function (a, b) { return b.c - a.c; }); }
  function typesHtml(v) { return '<div>' + types(v).map(function (t, i) { return '<button type="button" class="mdp-r" data-mdp-type="' + i + '"><span><b>' + esc(t.type) + '</b><small>' + cnt(t.n) + '</small></span><span class="mdp-n">' + money(t.c / 100) + '</span><i aria-hidden="true">‹</i></button>'; }).join('') + '</div>'; }
  function sec(cls, title, list, row, more, open) { return list && list.length ? '<details class="mdp-s ' + cls + '"' + (open ? ' open' : '') + '><summary>' + title + ' <span>' + list.length + '</span></summary><ul>' + list.map(row).join('') + '</ul>' + (more || '') + '</details>' : ''; }
  var WHY = { later: function (x) { return 'أول شهر جاي ليه ' + mon(x.month); }, single: function (x) { return 'إهلاك ' + mon(x.month) + ' متبعت لوحده ومستني الاعتماد'; }, zero: function () { return 'القسط الشهري أقل من قرش'; } };
  function sides(v, jump) {
    var first = v.late && v.late[0] && v.late[0].month;
    return sec('late', 'أصول متأخرة', v.late, function (x) { return '<li><span>' + esc(x.name) + '<small>إهلاك ' + mon(x.month) + ' لسه مانزلش</small></span><span class="mdp-tag">متأخر</span></li>'; }, jump ? '<button type="button" class="b" data-mdp-late="' + esc(first) + '">افتح ' + mon(first) + ' الأول</button>' : '', true) +
      sec('', 'مش هتتحسب الشهر ده', v.skipped, function (x) { return '<li>' + esc(x.name) + '<small>' + WHY[x.why](x) + '</small></li>'; }) +
      sec('', 'أصول خلص إهلاكها', v.finished, function (x) { return '<li>' + esc(x.name) + '<small>آخر شهر كان ' + mon(x.month) + '</small></li>'; }) +
      '<details class="mdp-how"><summary>إزاي؟</summary><p>كل أصل بيتحسب بنفس طريقته النهاردة: قسط ثابت كل شهر لحد ما يوصل لقيمته المتبقية. القيد: مدين 5221 مصروف الإهلاك، ودائن 1291 مجمع الإهلاك. يا كل الأصول تنزل مع بعض، يا مفيش حاجة تنزل. والشهر مايتكررش للأصل.</p></details>';
  }
  function err() { return '<p class="mdp-err" role="alert" data-mdp-err hidden></p>'; }
  function wireTypes(el, v, month, back) { el.querySelectorAll('[data-mdp-type]').forEach(function (b) { b.onclick = function () { typeView(types(v)[Number(b.getAttribute('data-mdp-type'))], month, back); }; }); }
  function typeView(t, month, back) {
    var el = view(t.type, '<div class="mdp-tot"><div><small>إهلاك ' + mon(month) + '</small><b>' + money(t.c / 100) + '</b></div><strong>' + cnt(t.n) + '</strong></div>' +
      (t.list.length > 8 ? '<input type="search" data-mdp-q placeholder="ابحث باسم الأصل" aria-label="ابحث باسم الأصل">' : '') +
      '<div>' + t.list.map(function (a) { return '<div class="mdp-r" data-mdp-a="' + esc(norm(a.name)) + '"><b>' + esc(a.name) + '</b><span class="mdp-n">' + money(a.amount) + '</span></div>'; }).join('') + '</div><p class="mdp-m" data-mdp-none hidden>مفيش أصل بالاسم ده</p>', back);
    var q = el && el.querySelector('[data-mdp-q]');
    if (q) q.oninput = function () { var k = norm(q.value.trim()), n = 0; el.querySelectorAll('[data-mdp-a]').forEach(function (r) { r.hidden = r.getAttribute('data-mdp-a').indexOf(k) < 0; if (!r.hidden) n++; }); el.querySelector('[data-mdp-none]').hidden = n > 0; };
  }

  /* ---------- the accountant's sheet ---------- */
  function monthRow(v) { return '<button type="button" class="mdp-mon" data-mdp-pick aria-expanded="false"><span>الشهر</span><b>' + mon(v.month) + (v.branch ? ' — ' + esc(v.branch) : '') + '</b><span>تغيير ⌄</span></button><div class="mdp-cal" data-mdp-cal hidden></div>'; }
  function wireMonth(el, v) {
    var b = el.querySelector('[data-mdp-pick]'), c = el.querySelector('[data-mdp-cal]'), y = Number(v.month.slice(0, 4)), max = v.current.slice(0, 7); if (!b) return;
    function draw() {
      c.innerHTML = '<div class="mdp-y"><button type="button" class="b" data-y="-1" aria-label="السنة اللي قبلها">›</button><b>' + y + '</b><button type="button" class="b" data-y="1" aria-label="السنة اللي بعدها"' + (y >= Number(max.slice(0, 4)) ? ' disabled' : '') + '>‹</button></div><div class="mdp-g">' +
        MON.map(function (n, i) { var k = y + '-' + ('0' + (i + 1)).slice(-2); return '<button type="button" class="b' + (k === v.month.slice(0, 7) ? ' on' : '') + '" data-m="' + k + '"' + (k > max ? ' disabled' : '') + '>' + n + '</button>'; }).join('') + '</div>';
      c.querySelectorAll('[data-y]').forEach(function (x) { x.onclick = function () { y += Number(x.getAttribute('data-y')); draw(); }; });
      c.querySelectorAll('[data-m]').forEach(function (x) { x.onclick = function () { load(x.getAttribute('data-m')); }; });
    }
    b.onclick = function () { c.hidden = !c.hidden; b.setAttribute('aria-expanded', String(!c.hidden)); if (!c.hidden) draw(); };
  }
  function load(month) {
    if (!S) return; var own = S; loading('إهلاك الشهر');
    rpc('preview', month ? { month: month } : {}).then(function (v) { if (S === own) sheet(v); }, function (e) { if (S === own) failed('إهلاك الشهر', e, function () { load(month); }); });
  }
  function sheet(v, again) {
    var last = v.batches[0], me = function () { sheet(v, true); };
    if (last && last.status === 'pending') return batch(last.id, { pick: v });
    var top = monthRow(v), el;
    if (last && last.status === 'rejected' && v.count && !again) {
      el = view('إهلاك ' + mon(v.month), top + '<div class="mdp-st r">اترفض<small>السبب: ' + esc(last.note) + '</small></div>' + (v.can_send ? '<button type="button" class="b p" data-mdp-redo>راجع وابعت تاني</button>' : ''));
      wireMonth(el, v); var r = el.querySelector('[data-mdp-redo]'); if (r) r.onclick = me; return;
    }
    if (!v.count) {
      var ok = v.batches.filter(function (b) { return b.status === 'approved'; })[0], done = v.posted.count > 0;
      el = view('إهلاك الشهر', '<div class="mdp-two"><div class="mdp-c">' + top + (done ? '<div class="mdp-st g">إهلاك ' + mon(v.month) + ' نزل قبل كده<small>' + cnt(v.posted.count) + '، ' + money(v.posted.total) + '. مش هينزل مرتين.</small></div>' + (ok ? '<button type="button" class="b" data-mdp-see>شوف التفاصيل</button>' : '')
        : '<div class="mdp-st">مفيش أصول عليها إهلاك في الشهر ده<small>' + ((v.late || []).length ? 'فيه أصول متأخرة لازم شهرها القديم يتعتمد الأول.' : 'كل الأصول خلصت أو لسه مابدأتش.') + '</small></div><button type="button" class="b" disabled>ابعت للاعتماد</button>') + '</div><div class="mdp-c">' + sides(v, true) + '</div></div>');
      wireMonth(el, v); wireLate(el); var s = el.querySelector('[data-mdp-see]'); if (s) s.onclick = function () { batch(ok.id, { back: function () { sheet(v); } }); }; return;
    }
    el = view('إهلاك الشهر', '<div class="mdp-two"><div class="mdp-c">' + top + total(v) + (v.posted.count ? '<p class="mdp-m">نزل قبل كده للشهر ده: ' + cnt(v.posted.count) + '.</p>' : '') + typesHtml(v) + '</div><div class="mdp-c">' + sides(v, true) + err() +
      (v.can_send ? '<button type="button" class="b p" data-mdp-send>ابعت للاعتماد</button>' : '') + '</div></div>', null, true);
    wireMonth(el, v); wireLate(el); wireTypes(el, v, v.month, me);
    var token = uuid(), send = el.querySelector('[data-mdp-send]'), own = S;
    if (send) send.onclick = function () { run(send, function () { return rpc('send', { month: v.month, token: token, total: v.total, count: v.count }).then(function () { toast('اتبعت إهلاك ' + mon(v.month) + ' للاعتماد ✓'); if (S === own) load(v.month); }); }); };
  }
  function wireLate(el) { var b = el.querySelector('[data-mdp-late]'); if (b) b.onclick = function () { load(b.getAttribute('data-mdp-late')); }; }

  /* ---------- one batch: the reviewer's sheet, and the maker's own view without buttons ---------- */
  function batch(id, o) {
    if (!S) return; o = o || {}; var own = S; loading('إهلاك الشهر');
    rpc('batch', { id: id }).then(function (v) { if (S === own) batchView(v, o); }, function (e) { if (S === own) failed('إهلاك الشهر', e, function () { batch(id, o); }); });
  }
  function batchView(v, o) {
    var t = 'إهلاك ' + mon(v.month), me = function () { batchView(v, o); }, st = '', acts = '';
    if (v.status === 'approved') st = '<div class="mdp-st g">اتعتمد ونزل في الدفاتر<small>اعتمده: ' + esc(v.reviewed_by) + '، ' + day(v.reviewed_at) + '</small></div>';
    else if (v.status === 'rejected') st = '<div class="mdp-st r">اترفض<small>السبب: ' + esc(v.note) + '</small></div>';
    else if (v.blocked) st = '<div class="mdp-st r">ماينفعش يتعتمد دلوقتي<small>' + esc(v.blocked) + '. مفيش أي أصل نزل من الطلب ده.</small></div>';
    else if (!v.can_decide) st = '<div class="mdp-st o">مستني الاعتماد<small>لازم حد تاني يعتمده.</small></div>';
    if (v.can_decide) acts = err() + '<div class="mdp-acts">' + (v.blocked ? '' : '<button type="button" class="b p" data-mdp-ok>اعتماد</button>') + '<button type="button" class="b no" data-mdp-no>' + (v.blocked ? 'ارفض عشان يتبعت من جديد' : 'رفض') + '</button></div>';
    var el = view(t, '<div class="mdp-two"><div class="mdp-c">' + (o.pick ? monthRow(o.pick) : '') + '<p class="mdp-m">بعته: ' + esc(v.by) + '، ' + day(v.at) + (v.branch && !o.pick ? ' — ' + esc(v.branch) : '') + '</p>' + st + total(v) + typesHtml(v) + '</div><div class="mdp-c">' + sides(v, !!o.pick) + acts + '</div></div>', o.back || null, true);
    if (!el) return; if (o.pick) { wireMonth(el, o.pick); wireLate(el); } wireTypes(el, v, v.month, me);
    var ok = el.querySelector('[data-mdp-ok]'), no = el.querySelector('[data-mdp-no]'), own = S;
    if (ok) ok.onclick = function () { run(ok, function () { return rpc('review', { id: v.id, approve: true }).then(function () { toast('اتعتمد ' + t + ' ونزل في الدفاتر ✓'); decided(own, v, o); }, function (e) { return rpc('batch', { id: v.id }).then(function (n) { if (n.blocked && S === own) { batchView(n, o); return; } throw e; }); }); }); };
    if (no) no.onclick = function () { rejectView(v, o, me); };
  }
  function rejectView(v, o, back) {
    var t = 'إهلاك ' + mon(v.month), el = view('رفض ' + t, '<label><span>سبب الرفض <i>*</i></span><textarea rows="3" maxlength="300" data-mdp-reason placeholder="اكتب السبب عشان المحاسب يعدّل"></textarea></label>' + err() + '<div class="mdp-acts"><button type="button" class="b no" data-mdp-go disabled>ارفض</button><button type="button" class="b" data-mdp-cancel>رجوع</button></div>', back);
    var r = el.querySelector('[data-mdp-reason]'), go = el.querySelector('[data-mdp-go]'), own = S;
    r.oninput = function () { go.disabled = r.value.trim().length < 3; }; el.querySelector('[data-mdp-cancel]').onclick = back; r.focus();
    go.onclick = function () { run(go, function () { return rpc('review', { id: v.id, approve: false, note: r.value.trim() }).then(function () { toast('اترفض ' + t + ' ✓'); decided(own, v, o); }); }); };
  }
  function decided(own, v, o) { if (o.done) o.done(); if (S !== own) return; if (o.done) close(); else load(v.month); }

  w.SSMPDMonthDepreciation = { open: function (month) { shell(); load(month); }, review: function (id, done) { shell(); batch(id, { done: done || function () {} }); }, close: close };
})(window, document);
