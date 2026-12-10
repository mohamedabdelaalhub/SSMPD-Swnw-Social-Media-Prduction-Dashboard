/* «الفرع الأساسي» of an employee / doctor file (HR branch link H1, migration 20261210520000; owner 2026-12-10: the owners, the financial
   manager AND the HR manager may move a person between branches, audited; one primary branch per person — his whole salary is on it).
   Adds ONE small card next to the file's facts («.wp-facts») in the open person file — no existing HR file is edited:
   - the branch name, and «نقل لفرع تاني» only when the server says can_move (hr_employee_branch);
   - the move form: the branches the server lists + a required reason → hr_set_employee_branch; ✕ / إلغاء / Esc close it;
   - «سجل النقل»: who moved, from → to, why, when.
   The person id comes from the file's own «تعديل الملف» button (data-wp="edit"); a file without it (a person reading their own) shows nothing. */
(function (w, d) {
  'use strict';
  function U() { return w.SSMPDWorkforceUtils; }
  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function when(v) { try { return new Date(v).toLocaleString('ar-EG-u-nu-latn', { dateStyle: 'medium', timeStyle: 'short' }); } catch (e) { return String(v || '').slice(0, 16); } }
  async function call(fn, args) {
    if (U() && U().rpc) return U().rpc(fn, args);
    var r = await w.SSMPDDb.client.rpc(fn, args || {}); if (r.error) throw Error(r.error.message || 'تعذر الحفظ'); return r.data;
  }

  function draw(card, person, info) {
    var log = info.log || [];
    card.innerHTML = '<div class="heb-row"><span class="heb-label">الفرع الأساسي (المرتب والحسابات)</span><strong data-heb-name>' + esc(info.branch_name || '—') + '</strong>' +
      (info.can_move ? '<button type="button" class="btn ghost" data-heb-move>نقل لفرع تاني</button>' : '') + '</div>' +
      (log.length ? '<details class="heb-log"><summary>سجل النقل (' + log.length + ')</summary><ul>' + log.map(function (l) {
        return '<li>' + esc(l.from) + ' ← ' + esc(l.to) + ' — ' + esc(l.reason) + ' <small>(' + esc(l.by || '') + '، ' + esc(when(l.at)) + ')</small></li>';
      }).join('') + '</ul></details>' : '');
    var b = card.querySelector('[data-heb-move]');
    if (b) b.onclick = function () { openMove(card, person, info); };
  }

  function openMove(card, person, info) {
    var u = U(), rows = (info.branches || []).filter(function (x) { return x.id !== info.branch_id; }).map(function (x) { return [x.id, x.name]; });
    if (!u || !u.modal) return;
    if (!rows.length) { w.alert('مفيش فرع تاني متاح لك'); return; }
    u.modal('نقل الموظف لفرع تاني',
      u.select('branch', 'الفرع الجديد', rows, rows[0][0]) +
      '<label class="wp-field wp-wide">سبب النقل<textarea name="reason" required minlength="3" maxlength="500" data-heb-reason></textarea></label>' +
      '<p class="wp-wide">الفرع الحالي: <b>' + esc(info.branch_name) + '</b>. مرتب الموظف كله هيتحسب على الفرع الجديد، والنقل بيتسجل باسمك.</p>',
      async function (v) {
        await call('hr_set_employee_branch', { p_person: person, p_branch: v.branch, p_reason: String(v.reason || '').trim() });
        await load(card, person);
      });
  }

  async function load(card, person) {
    card.setAttribute('aria-busy', 'true');
    try { draw(card, person, await call('hr_employee_branch', { p_person: person })); }
    catch (err) { card.innerHTML = ''; card.hidden = true; }
    finally { card.removeAttribute('aria-busy'); }
  }

  function attach(detail) {
    var edit = detail.querySelector('[data-wp="edit"][data-id]'), facts = detail.querySelector('.wp-facts');
    if (!edit || !facts || !edit.getAttribute('data-id')) return;
    var person = edit.getAttribute('data-id'), old = detail.querySelector('[data-heb-card]');
    if (old && old.getAttribute('data-heb-card') === person) return;
    if (old) old.remove();
    var card = d.createElement('section'); card.className = 'heb-card'; card.setAttribute('data-heb-card', person);
    facts.insertAdjacentElement('afterend', card);
    load(card, person);
  }

  function scan(root) { (root.querySelectorAll ? root : d).querySelectorAll('.wp-detail').forEach(attach); if (root.matches && root.matches('.wp-detail')) attach(root); }
  function style() {
    if (d.getElementById('heb-style')) return;
    var st = d.createElement('style'); st.id = 'heb-style';
    st.textContent = '.heb-card{margin:10px 0;padding:10px 12px;border:1px solid var(--c-line,#d8dee8);border-radius:12px;background:var(--c-surface,#fff)}' +
      '.heb-row{display:flex;flex-wrap:wrap;align-items:center;gap:8px 12px}.heb-label{color:var(--c-muted,#5b6675);font-size:.9em}' +
      '.heb-log{margin-top:6px}.heb-log ul{margin:6px 0 0;padding-inline-start:18px}.heb-log li{margin:2px 0}';
    d.head.appendChild(st);
  }
  function start() {
    style();
    scan(d);
    new MutationObserver(function (list) { list.forEach(function (m) { m.addedNodes.forEach(function (n) { if (n.nodeType === 1) scan(n); }); }); })
      .observe(d.body, { childList: true, subtree: true });
  }
  w.SSMPDHrEmployeeBranch = { attach: attach };
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
})(window, document);
