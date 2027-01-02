/* «مشرف النظام (اطّلاع فقط)»: one supervisor for each entity (owner 2026-12-29; help 'system-supervisor-access'). Server: public.system_supervisor_set(admin, branch),
   20270103530000: super admin only; without a branch it only answers the choices. Loaded by «المستخدمون والصلاحيات» (render-admin.js) when it is needed.
   - pick(admin) the window: choose exactly one entity, then the role is given (or the person is moved). → Promise<true | false>. Nothing is saved without its button.
   - fill(container) writes the entity's name in the supervisor's box, with «تغيير الكيان». */
(function (w, d) {
  'use strict';
  if (w.SSMPDSupervisorEntity) return;
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function say(e, t) { return /[\u0600-\u06ff]/.test(e && e.message || '') ? e.message : t; }
  function rpc(admin, branch) {
    var c = w.SSMPDDb && w.SSMPDDb.client; if (!c) return Promise.reject(new Error('تعذر الاتصال'));
    return Promise.resolve(c.rpc('system_supervisor_set', { p_admin: admin, p_branch: branch || null })).then(function (r) { if (r && r.error) throw r.error; return r.data || {}; });
  }
  function pick(a) {
    return new Promise(function (resolve) {
      var root = d.createElement('div'), from = d.activeElement, done = false, ended = false, set = '', busy = false; root.className = 'calm calm-one'; root.style.display = 'contents';
      root.innerHTML = '<dialog class="calm-dlg" data-sup-entity-dlg aria-labelledby="sup-ent-t"><div class="calm-dlg-h"><button type="button" class="calm-icon-btn" data-x aria-label="رجوع" title="رجوع"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12h14M13 6l6 6-6 6"/></svg></button><h3 id="sup-ent-t">كيان «مشرف النظام»</h3>' +
        '<button type="button" class="calm-icon-btn" data-x aria-label="إغلاق" title="إغلاق"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg></button></div><div class="calm-dlg-b"><p role="status">جارٍ التحميل…</p></div>' +
        '<div class="calm-dlg-f"><button type="button" class="calm-btn primary" data-save disabled>حفظ</button><button type="button" class="calm-btn outline" data-x>رجوع</button></div></dialog>';
      d.body.appendChild(root); var dlg = root.firstChild, body = dlg.querySelector('.calm-dlg-b'), go = dlg.querySelector('[data-save]');
      function end() { if (ended) return; ended = true; root.remove(); if (from && from.isConnected && from.focus) from.focus(); resolve(done); }
      function close() { if (dlg.open && dlg.close) dlg.close(); end(); }
      dlg.addEventListener('close', end); dlg.querySelectorAll('[data-x]').forEach(function (b) { b.onclick = close; });
      if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', ''); dlg.tabIndex = -1; dlg.focus();
      rpc(a.id).then(function (r) {
        if (!root.isConnected) return; var was = r.branch_id || '', mine = a.role === 'system_supervisor';
        body.innerHTML = '<p><b>' + esc(a.name || a.email) + '</b></p><p>يطّلع على كيان واحد فقط، ولا يظهر له الكيان الآخر.</p><fieldset style="border:0;margin:0;padding:0;min-width:0"><legend style="font-weight:700;padding:0">الكيان</legend>' + (r.branches || []).map(function (b) {
          return '<label style="display:flex;align-items:center;gap:10px;min-height:44px"><input type="radio" name="sup-entity" value="' + esc(b.id) + '" aria-label="كيان مشرف النظام: ' + esc(b.name) + '" style="width:20px;height:20px;margin:0"' + (mine && b.id === was ? ' checked' : '') + '><span>' + esc(b.name) + '</span></label>'; }).join('') + '</fieldset><p class="calm-word no" role="alert" data-err></p>';
        body.querySelectorAll('input').forEach(function (i) { i.onchange = function () { set = i.value; go.disabled = busy || (mine && set === was); body.querySelector('[data-err]').textContent = ''; }; });
      }).catch(function (e) { if (root.isConnected) body.innerHTML = '<p class="calm-word no" role="alert">' + esc(say(e, 'تعذر تحميل الكيانات. أغلق النافذة ثم أعد المحاولة.')) + '</p>'; });
      go.onclick = function () {
        if (busy || !set) return; busy = true; go.disabled = true;
        rpc(a.id, set).then(function () { done = true; close(); }).catch(function (e) { busy = false; go.disabled = false; body.querySelector('[data-err]').textContent = say(e, 'لم يُحفظ. تحقق من الاتصال ثم أعد المحاولة.'); });
      };
    });
  }
  function fill(container, people, again) {
    container.querySelectorAll('[data-sup-entity]').forEach(function (el) {
      var a = people.filter(function (x) { return x.id === el.dataset.supEntity; })[0]; if (!a) return;
      rpc(a.id).then(function (r) {
        if (!el.isConnected) return; var b = (r.branches || []).filter(function (x) { return x.id === r.branch_id; })[0];
        el.innerHTML = '<b>الكيان</b>: <span data-sup-entity-name>' + esc(b ? b.name : 'غير محدد، ولا يظهر له شيء') + '</span> <button type="button" class="btn sm ghost" data-sup-entity-go>تغيير الكيان</button>';
        el.querySelector('[data-sup-entity-go]').onclick = function () { pick(a).then(function (ok) { if (ok) again(); }); };
      }).catch(function () { if (el.isConnected) el.innerHTML = '<b>الكيان</b>: تعذر التحميل'; });
    });
  }
  w.SSMPDSupervisorEntity = { pick: pick, fill: fill };
})(window, document);
