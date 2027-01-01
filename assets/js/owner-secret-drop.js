/* «إدخال مفتاح سري» — the owner (super admin) drops a new API key into the server's Vault from the dashboard, so the key never travels in a
   chat or a repo (owner 2026-12-16 «احطه فين؟», main chat 9; migration 20261216600000, help 'owner-secret-drop').
   - A card «إدخال مفتاح سري» in «لوحة التحكم» (super admin only; also re-added when the panel is redrawn).
   - The window: one choice «مفتاح Anthropic (الذكاء الاصطناعي)», a password field (no reveal, autocomplete off), «حفظ».
   - The value is read from the field only at «حفظ», sent once to public.owner_secret_drop, and the field is cleared right after (and on
     close). The page never keeps it, never shows it and never logs it. The answer shows only the 8-character fingerprint.
   - ✕ / Esc / the back arrow / a click outside close the window (rule 10). Every refusal shows the server's words (rule 9). */
(function (w) {
  'use strict';
  if (w.SSMPDSecretDrop) return;
  var d = w.document;
  var NAMES = [['ANTHROPIC_API_KEY', 'مفتاح Anthropic (الذكاء الاصطناعي)'], ['META_APP_SECRET', 'المفتاح السري لتطبيق ميتا (فيسبوك)']];
  var HINTS = { ANTHROPIC_API_KEY: 'sk-ant-…', META_APP_SECRET: 'abcdef0123…' };
  var HELP = { ANTHROPIC_API_KEY: '', META_APP_SECRET: 'App Settings → Basic → App secret → Show (انسخ الـ 32 حرف كاملين).' };
  var S = { pop: null, busy: false };

  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function isSuper() {
    var a = admin(); if (!a) return false;
    if (w.SSMPDRoles && w.SSMPDRoles.hasAnyRole) return !!w.SSMPDRoles.hasAnyRole(a, ['super_admin']);
    return a.role === 'super_admin' || (Array.isArray(a.roles) && a.roles.indexOf('super_admin') >= 0);
  }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function css() {
    if (d.getElementById('sd-style')) return;
    var s = d.createElement('style'); s.id = 'sd-style';
    s.textContent = '.sd-pop{position:fixed;inset:0;z-index:1200;display:flex;align-items:center;justify-content:center;background:rgba(22,33,46,.45);padding:16px}' +
      '.sd-pop[hidden]{display:none}.sd-panel{background:#fff;border-radius:16px;max-width:460px;width:100%;padding:18px 18px 20px;box-shadow:0 12px 40px rgba(22,33,46,.25);color:#16212E}' +
      '.sd-head{display:flex;align-items:center;gap:8px;margin-bottom:12px}.sd-head h2{flex:1;margin:0;font-size:18px}' +
      '.sd-head button{font:inherit;min-width:40px;min-height:40px;border-radius:10px;border:1px solid #d5dbe5;background:#fff;cursor:pointer}' +
      '.sd-panel label{display:block;font-weight:700;font-size:14px;margin:12px 0 6px}.sd-panel select,.sd-panel input{font:inherit;width:100%;min-height:44px;padding:8px 12px;border:1px solid #c7d0dd;border-radius:10px;box-sizing:border-box;direction:ltr}' +
      '.sd-panel select{direction:rtl}.sd-note{font-size:13px;color:#526176;line-height:1.7;margin:10px 0 0}' +
      '.sd-save{font:inherit;font-weight:800;margin-top:16px;width:100%;min-height:46px;border:0;border-radius:12px;background:#0F369D;color:#fff;cursor:pointer}.sd-save[disabled]{opacity:.6;cursor:wait}' +
      '.sd-msg{margin-top:12px;font-size:14px;font-weight:700;min-height:1.4em}.sd-msg.ok{color:#00B0BD}.sd-msg.err{color:#D0402A}';
    d.head.appendChild(s);
  }
  function localCheck(v, name) {
    if (!v) return 'الصق المفتاح الأول';
    if (/\s/.test(v)) return 'المفتاح فيه مسافة أو سطر جديد — انسخه تاني من غير مسافات';
    if (name === 'META_APP_SECRET') {
      if (!/^[0-9a-f]{32}$/.test(v)) return 'المفتاح لازم يكون 32 حرف من أرقام وحروف إنجليزي صغيرة بس (0-9 و a-f) — انسخه كامل من صفحة ميتا';
      return '';
    }
    if (v.slice(0, 7) !== 'sk-ant-') return 'المفتاح لازم يبدأ بـ sk-ant-';
    if (v.length < 80 || v.length > 200) return 'طول المفتاح مش مظبوط — انسخه كامل من صفحة Anthropic';
    return '';
  }
  function field() { return S.pop && S.pop.querySelector('[data-sd-value]'); }
  function msg(text, kind) { var m = S.pop.querySelector('[data-sd-msg]'); m.textContent = text || ''; m.className = 'sd-msg' + (kind ? ' ' + kind : ''); }

  function hint() {
    if (!S.pop) return; var n = S.pop.querySelector('[data-sd-name]').value, f = field();
    f.placeholder = HINTS[n] || ''; var h = S.pop.querySelector('[data-sd-hint]'); h.textContent = HELP[n] || ''; h.hidden = !HELP[n];
  }
  function build() {
    if (S.pop && d.body.contains(S.pop)) return S.pop;
    css();
    var p = d.createElement('div'); p.className = 'sd-pop'; p.setAttribute('data-sd-pop', ''); p.hidden = true;
    var opts = NAMES.map(function (n) { return '<option value="' + n[0] + '">' + n[1] + '</option>'; }).join('');
    p.innerHTML = '<div class="sd-panel" role="dialog" aria-modal="true" aria-label="إدخال مفتاح سري" tabindex="-1">' +
      '<div class="sd-head"><button type="button" data-sd-back aria-label="رجوع">→</button><h2>إدخال مفتاح سري</h2>' +
      '<button type="button" data-sd-close aria-label="قفل">✕</button></div>' +
      '<label for="sd-name">نوع المفتاح</label><select id="sd-name" data-sd-name>' + opts + '</select>' +
      '<label for="sd-value">المفتاح</label><input id="sd-value" data-sd-value type="password" autocomplete="off" autocorrect="off" autocapitalize="off"' +
      ' spellcheck="false" data-lpignore="true" data-1p-ignore="true" placeholder="' + HINTS[NAMES[0][0]] + '">' +
      '<p class="sd-note" data-sd-hint></p>' +
      '<p class="sd-note">المفتاح بيتحفظ في خزنة السيرفر بس، ومحدش يقدر يشوفه تاني من الداشبورد. بعد الحفظ بتظهر «بصمة» من 8 حروف بس عشان نتأكد إنه وصل.</p>' +
      '<button type="button" class="sd-save" data-sd-save>حفظ</button><div class="sd-msg" data-sd-msg role="status" aria-live="polite"></div></div>';
    p.addEventListener('click', function (e) {
      if (e.target === p || e.target.closest('[data-sd-close]') || e.target.closest('[data-sd-back]')) { close(); return; }
      if (e.target.closest('[data-sd-save]')) save();
    });
    p.addEventListener('keydown', function (e) {
      if (e.key === 'Escape') { e.stopPropagation(); close(); }
      else if (e.key === 'Enter' && e.target.matches('[data-sd-value]')) { e.preventDefault(); save(); }
    });
    p.addEventListener('change', function (e) { if (e.target.matches('[data-sd-name]')) hint(); });
    d.body.appendChild(p); S.pop = p; hint(); return p;
  }
  function open() {
    if (!isSuper()) return false;
    var p = build(); p.hidden = false; msg(''); var f = field(); f.value = ''; hint();
    try { f.focus(); } catch (e) { /* jsdom */ }
    return true;
  }
  function close() { if (!S.pop) return; var f = field(); if (f) f.value = ''; S.pop.hidden = true; }
  function save() {
    if (S.busy || !S.pop) return;
    var f = field(), name = S.pop.querySelector('[data-sd-name]').value, problem = localCheck(f.value, name);
    if (problem) { msg(problem, 'err'); return; }
    var c = client(); if (!c || !c.rpc) { msg('مفيش اتصال بالسيرفر — جرّب تاني', 'err'); return; }
    var btn = S.pop.querySelector('[data-sd-save]'); S.busy = true; btn.disabled = true; msg('بيتحفظ…');
    var value = f.value; f.value = '';   // the field is emptied as soon as the value is sent
    c.rpc('owner_secret_drop', { p_name: name, p_value: value }).then(function (r) {
      value = null;
      if (r.error) throw new Error(r.error.message || 'حصل خطأ');
      var fp = r.data && r.data.fp ? String(r.data.fp) : '';
      if (!/^[0-9a-f]{8}$/.test(fp)) throw new Error('السيرفر ما ردّش بالبصمة — ما تعيدش، كلّم الشات الرئيسي');
      msg('اتحفظ — البصمة: ' + fp, 'ok');
    }).catch(function (e) { value = null; msg(String(e && e.message || 'حصل خطأ').replace(/sk-ant-\S*/g, '…'), 'err'); })
      .then(function () { S.busy = false; btn.disabled = false; });
  }

  /* the card in «لوحة التحكم» (management/admin-workspace.js draws .aw-home-grid) */
  function addCard() {
    if (!isSuper()) return;
    var grid = d.querySelector('.aw-home-grid');
    if (!grid || grid.querySelector('[data-secret-drop-card]')) return;
    var b = d.createElement('button'); b.type = 'button'; b.className = 'aw-section-card'; b.setAttribute('data-secret-drop-card', '');
    b.innerHTML = '<strong>إدخال مفتاح سري</strong><span>ابعت مفتاح جديد (زي مفتاح Anthropic أو مفتاح تطبيق ميتا) لخزنة السيرفر من غير شات.</span><small>فتح القسم</small>';
    b.addEventListener('click', open);
    grid.appendChild(b);
  }
  var queued = false;
  function watch() {
    addCard();
    if (!w.MutationObserver || !d.body) return;
    new w.MutationObserver(function () {
      if (queued) return; queued = true;
      (w.requestAnimationFrame || w.setTimeout)(function () { queued = false; addCard(); });
    }).observe(d.body, { childList: true, subtree: true });
  }
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', watch); else watch();
  w.SSMPDSecretDrop = { open: open, close: close, addCard: addCard };
})(window);
