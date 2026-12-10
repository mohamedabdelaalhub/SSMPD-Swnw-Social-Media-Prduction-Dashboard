/* «المستخدمون والصلاحيات» — one button per branch (owner 2026-12-10, via main chat 8: «وكمان عايز تصنيف الفروع في المستخدمين بحيث يبقي
   كل فرع ليه زرار جواه الموظفين»; migration 20261210600000, public.admin_users_branches — super_admin only, like the screen).
   In «لوحة التحكم ← المستخدمون والصلاحيات» the people cards (management/admin-workspace.js) call attach({host, people, state, paint}):
   the buttons go above the cards and the branch joins the cards' own filter (search + account state). Without that workspace
   (render-admin.js alone) mount(container) does the same on the plain table. Nothing is removed or changed (rule 11):
   - a row of buttons above the table: «كل الفروع (N)» (the full list, as before — the default) + «<branch> (n)» for each active branch;
     a button shows only the logins that work in that branch (admin_branches, else the default branch — the same rule the server uses);
     owners / financial managers (see every branch) appear under every branch, tagged «كل الفروع»;
   - each row gets a small branch tag under the name; if the login's HR file is on another branch it says so (fix from the file or here);
   - the chosen button is remembered on this device only. If the server can't answer, nothing is added and the table stays as it is. */
(function (w, d) {
  'use strict';
  var KEY = 'ssmpd-admin-users-branch';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function css() {
    if (d.getElementById('aub-style')) return;
    var s = d.createElement('style'); s.id = 'aub-style';
    s.textContent = '.aub-bar{display:flex;flex-wrap:wrap;gap:8px;margin:4px 0 12px}.aub-bar button{font:inherit;font-size:13px;font-weight:700;min-height:40px;padding:6px 14px;border-radius:999px;border:1px solid #d5deec;background:#fff;color:#16212E;cursor:pointer}' +
      '.aub-bar button[aria-pressed=true]{background:#0F369D;border-color:#0F369D;color:#fff}.aub-bar button:focus-visible{outline:2px solid #0F369D;outline-offset:2px}.aub-bar b{font-weight:800;margin-inline-start:4px}' +
      '.aub-tag{display:block;min-width:9.5em;margin-top:4px;font-size:11px;font-weight:700;line-height:1.5;color:#526176}.aub-tag.aub-all{color:#0F369D}.aub-tag.aub-warn{color:#F15A22}';
    d.head.append(s);
  }
  var data = null; // {def, names, byAdmin} — last answer of admin_users_branches
  function idsOf(id) {
    if (!data) return [];
    var x = data.byAdmin[id] || { branch_ids: [data.def], sees_all: false };
    return x.sees_all ? data.branches.map(function (b) { return b.id; }) : (x.branch_ids || [data.def]);
  }
  function inBranch(id, branch) { return !data || !branch || !data.names[branch] || idsOf(id).indexOf(branch) >= 0; }
  function remember(id) { try { w.localStorage.setItem(KEY, id || ''); } catch (e) { /* private window */ } }
  function saved() { try { return w.localStorage.getItem(KEY) || ''; } catch (e) { return ''; } }
  function load(r) {
    var names = {}; (r.branches || []).forEach(function (b) { names[b.id] = b.name; });
    var byAdmin = {}; (r.rows || []).forEach(function (x) { byAdmin[x.admin_id] = x; });
    data = { def: r.default_branch_id, names: names, byAdmin: byAdmin, branches: r.branches || [] };
  }
  function tags(id) {
    var x = data.byAdmin[id] || {}, ids = idsOf(id), out = [];
    var t = d.createElement('small'); t.className = 'aub-tag' + (x.sees_all ? ' aub-all' : ''); t.dataset.aubTag = '';
    t.textContent = x.sees_all ? 'كل الفروع' : ids.map(function (b) { return data.names[b] || '—'; }).join(' · '); out.push(t);
    if (!x.sees_all && x.person_branch_id && ids.indexOf(x.person_branch_id) < 0) {
      var wn = d.createElement('small'); wn.className = 'aub-tag aub-warn'; wn.dataset.aubWarn = '';
      wn.textContent = 'ملفه في الموارد البشرية على ' + (data.names[x.person_branch_id] || 'فرع تاني'); out.push(wn);
    }
    return out;
  }
  function bar(ids, current) {
    var b = d.createElement('div'); b.className = 'aub-bar'; b.dataset.aubBar = ''; b.setAttribute('role', 'group'); b.setAttribute('aria-label', 'المستخدمين حسب الفرع');
    var btns = [['', 'كل الفروع', ids.length]].concat(data.branches.map(function (x) { return [x.id, x.name, ids.filter(function (i) { return inBranch(i, x.id); }).length]; }));
    b.innerHTML = btns.map(function (x) { return '<button type="button" data-aub-branch="' + esc(x[0]) + '" aria-pressed="' + String(x[0] === current) + '">' + esc(x[1]) + '<b>' + x[2] + '</b></button>'; }).join('');
    return b;
  }
  function press(b, id) { b.querySelectorAll('[data-aub-branch]').forEach(function (x) { x.setAttribute('aria-pressed', String(x.dataset.aubBranch === id)); }); }
  // the people cards of «لوحة التحكم ← المستخدمون والصلاحيات» (management/admin-workspace.js)
  function attach(o) {
    if (!o || !o.host || o.host.querySelector('[data-aub-bar]')) return Promise.resolve(null);
    return call().then(function (r) {
      if (!o.host.isConnected || !r || !(r.branches || []).length) return null;
      css(); load(r);
      var ids = Object.keys(o.people || {});
      ids.forEach(function (id) { var info = o.people[id].card && o.people[id].card.querySelector('.aw-person-info'); if (info && !info.querySelector('[data-aub-tag]')) tags(id).forEach(function (t) { info.append(t); }); });
      var cur = o.state.branch != null ? o.state.branch : saved(); if (cur && !data.names[cur]) cur = '';
      var b = bar(ids, cur); o.host.append(b);
      function pick(id) { o.state.branch = id; press(b, id); remember(id); o.paint(); }
      b.addEventListener('click', function (e) { var x = e.target.closest('[data-aub-branch]'); if (x) pick(x.dataset.aubBranch); });
      pick(cur);
      return r;
    }).catch(function () { return null; });
  }
  function call() {
    if (w.SSMPDWorkforceUtils && w.SSMPDWorkforceUtils.rpc) return w.SSMPDWorkforceUtils.rpc('admin_users_branches', {});
    return w.SSMPDDb.client.rpc('admin_users_branches', {}).then(function (r) { if (r.error) throw Error(r.error.message); return r.data; });
  }
  // the plain table (render-admin.js without the workspace)
  function mount(container) {
    var sec = container && container.querySelector('#admin-users'), table = sec && sec.querySelector('table');
    if (!table || sec.querySelector('[data-aub-bar]')) return Promise.resolve(null);
    return call().then(function (r) {
      if (!table.isConnected || !r || !(r.branches || []).length) return null;
      css(); load(r);
      var info = Array.prototype.slice.call(table.querySelectorAll('tr')).filter(function (tr) { return tr.querySelector('[data-role]'); }).map(function (tr) {
        var id = tr.querySelector('[data-role]').getAttribute('data-role'), cell = tr.querySelector('td');
        if (cell) tags(id).forEach(function (t) { cell.append(t); });
        return { tr: tr, id: id };
      });
      var cur = saved(); if (cur && !data.names[cur]) cur = '';
      var b = bar(info.map(function (i) { return i.id; }), cur);
      table.parentNode.insertBefore(b, table);
      function pick(id) { press(b, id); info.forEach(function (i) { i.tr.hidden = !inBranch(i.id, id); }); remember(id); }
      b.addEventListener('click', function (e) { var x = e.target.closest('[data-aub-branch]'); if (x) pick(x.dataset.aubBranch); });
      pick(cur);
      return r;
    }).catch(function () { return null; });
  }
  w.SSMPDAdminUsersBranches = { mount: mount, attach: attach, inBranch: inBranch };
})(window, document);
