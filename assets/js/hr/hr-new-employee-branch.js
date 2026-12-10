/* «الفرع الأساسي» when registering a NEW employee / doctor file (owner 2026-12-10, via main chat 8: «وعند تسجيل موظف جديد نحط اوبشن
   الفروع بحيث اختار الفرع اللي هيبقي تابع ليه الموظف»; migration 20261210600000 on top of H1 20261210520000).
   workforce-prices.js puts field() in the new-file form, calls fill(form) once it is open, and save(...) instead of hr_save_employee
   when a branch was picked:
   - hr_new_employee_branches tells who may pick (owners / FM / HR manager) and which branches (theirs), default = their current branch;
     anyone else, or a server without the function, never sees the select → the form saves exactly as before;
   - hr_save_employee_in_branch creates the file in that branch in ONE step (audited in the file's «سجل النقل»); a new login made in the
     same step works in that branch too. An existing file is moved from its own «نقل لفرع تاني» (hr-employee-branch.js). */
(function (w) {
  'use strict';
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  async function call(fn, args) {
    var u = w.SSMPDWorkforceUtils; if (u && u.rpc) return u.rpc(fn, args);
    var r = await w.SSMPDDb.client.rpc(fn, args || {}); if (r.error) throw Error(r.error.message || 'تعذر الحفظ'); return r.data;
  }
  function field() {
    return '<label class="wp-field" data-hr-newbranch hidden>الفرع الأساسي (المرتب والحسابات)<select name="branch_pick" disabled aria-label="الفرع الأساسي للموظف الجديد">' +
      '<option value="">بيحمّل…</option></select><small data-hr-newbranch-hint>الفرع اللي الموظف تابع ليه ومرتبه عليه. تقدر تنقله بعدين من «نقل لفرع تاني» في ملفه.</small></label>';
  }
  function fill(form) {
    var box = form && form.querySelector('[data-hr-newbranch]'); if (!box) return Promise.resolve(null);
    var sel = box.querySelector('select');
    return call('hr_new_employee_branches', {}).then(function (r) {
      if (!box.isConnected || !r || !r.can_pick || !(r.branches || []).length) { box.remove(); return null; }
      sel.innerHTML = r.branches.map(function (b) { return '<option value="' + esc(b.id) + '"' + (b.id === r.default_branch_id ? ' selected' : '') + '>' + esc(b.name) + '</option>'; }).join('');
      sel.required = true; sel.disabled = r.branches.length < 2; box.hidden = false;
      // right under the free-text «الفرع» — inside the «الوظيفة والعمل» step when the form is split in steps (hr-navigation.js)
      var anchor = form.elements.branch && form.elements.branch.closest && form.elements.branch.closest('label'); if (anchor) anchor.after(box);
      if (r.branches.length < 2) { var keep = w.document.createElement('input'); keep.type = 'hidden'; keep.name = 'branch_pick'; keep.value = r.branches[0].id; box.append(keep); }
      return r;
    }).catch(function () { if (box.isConnected) box.remove(); return null; });
  }
  function save(payload, mode, role, requestId, branch) {
    return call('hr_save_employee_in_branch', { p_payload: payload, p_mode: mode, p_role: role || null, p_request_id: requestId, p_branch: branch });
  }
  w.SSMPDHRNewBranch = { field: field, fill: fill, save: save };
})(window);
