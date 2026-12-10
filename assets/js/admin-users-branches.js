/* «المستخدمون والصلاحيات» — one button per branch (owner 2026-12-10, via main chat 8: «وكمان عايز تصنيف الفروع في المستخدمين بحيث يبقي
   كل فرع ليه زرار جواه الموظفين»; migration 20261210600000, public.admin_users_branches — super_admin only, like the screen).
   render-admin.js calls mount(container) after drawing; nothing in the users table is removed or changed (rule 11):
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
      '.aub-tag{display:block;min-width:9.5em;margin-top:4px;font-size:11px;font-weight:700;line-height:1.5;color:#526176}.aub-tag.aub-all{color:#0F369D}.aub-tag.aub-warn{color:#F15A22}.aub-empty{font-size:13px;color:#65748a;padding:10px 0}';
    d.head.append(s);
  }
  function call() {
    if (w.SSMPDWorkforceUtils && w.SSMPDWorkforceUtils.rpc) return w.SSMPDWorkforceUtils.rpc('admin_users_branches', {});
    return w.SSMPDDb.client.rpc('admin_users_branches', {}).then(function (r) { if (r.error) throw Error(r.error.message); return r.data; });
  }
  function mount(container) {
    var sec = container && container.querySelector('#admin-users'), table = sec && sec.querySelector('table');
    if (!table || sec.querySelector('[data-aub-bar]')) return Promise.resolve(null);
    return call().then(function (r) {
      if (!table.isConnected || !r || !(r.branches || []).length) return null;
      css();
      var names = {}; r.branches.forEach(function (b) { names[b.id] = b.name; });
      var byAdmin = {}; (r.rows || []).forEach(function (x) { byAdmin[x.admin_id] = x; });
      var rows = Array.prototype.slice.call(table.querySelectorAll('tr')).filter(function (tr) { return tr.querySelector('[data-role]'); });
      var info = rows.map(function (tr) {
        var id = tr.querySelector('[data-role]').getAttribute('data-role'), x = byAdmin[id] || { branch_ids: [r.default_branch_id], sees_all: false };
        var ids = x.sees_all ? r.branches.map(function (b) { return b.id; }) : (x.branch_ids || [r.default_branch_id]);
        var cell = tr.querySelector('td'), tag = d.createElement('small');
        tag.className = 'aub-tag' + (x.sees_all ? ' aub-all' : ''); tag.dataset.aubTag = '';
        tag.textContent = x.sees_all ? 'كل الفروع' : ids.map(function (b) { return names[b] || '—'; }).join(' · ');
        if (cell) cell.append(tag);
        if (!x.sees_all && x.person_branch_id && ids.indexOf(x.person_branch_id) < 0) {
          var warn = d.createElement('small'); warn.className = 'aub-tag aub-warn'; warn.dataset.aubWarn = '';
          warn.textContent = 'ملفه في الموارد البشرية على ' + (names[x.person_branch_id] || 'فرع تاني');
          if (cell) cell.append(warn);
        }
        tr.dataset.aubBranches = ids.join(' ');
        return { tr: tr, ids: ids };
      });
      var bar = d.createElement('div'); bar.className = 'aub-bar'; bar.dataset.aubBar = ''; bar.setAttribute('role', 'group'); bar.setAttribute('aria-label', 'المستخدمين حسب الفرع');
      var btns = [['', 'كل الفروع', info.length]].concat(r.branches.map(function (b) { return [b.id, b.name, info.filter(function (i) { return i.ids.indexOf(b.id) >= 0; }).length]; }));
      bar.innerHTML = btns.map(function (b) { return '<button type="button" data-aub-branch="' + esc(b[0]) + '" aria-pressed="false">' + esc(b[1]) + '<b>' + b[2] + '</b></button>'; }).join('');
      var empty = d.createElement('p'); empty.className = 'aub-empty'; empty.dataset.aubEmpty = ''; empty.hidden = true; empty.textContent = 'مفيش مستخدمين على الفرع ده لسه.';
      table.parentNode.insertBefore(bar, table); table.parentNode.insertBefore(empty, table);
      function pick(id) {
        if (id && !names[id]) id = '';
        bar.querySelectorAll('[data-aub-branch]').forEach(function (b) { b.setAttribute('aria-pressed', String(b.dataset.aubBranch === id)); });
        var shown = 0;
        info.forEach(function (i) { var on = !id || i.ids.indexOf(id) >= 0; i.tr.hidden = !on; if (on) shown++; });
        empty.hidden = shown > 0;
        try { w.localStorage.setItem(KEY, id); } catch (e) { /* private window */ }
      }
      bar.addEventListener('click', function (e) { var b = e.target.closest('[data-aub-branch]'); if (b) pick(b.dataset.aubBranch); });
      var saved = ''; try { saved = w.localStorage.getItem(KEY) || ''; } catch (e) { saved = ''; }
      pick(saved);
      return r;
    }).catch(function () { return null; });
  }
  w.SSMPDAdminUsersBranches = { mount: mount };
})(window, document);
