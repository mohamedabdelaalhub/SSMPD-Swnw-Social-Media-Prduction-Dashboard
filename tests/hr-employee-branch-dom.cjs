// ci:fast
// «الفرع الأساسي» card in the open employee file (assets/js/hr/hr-employee-branch.js, migration 20261210520000) — jsdom, rules 9 / 10:
//   - the card appears next to the file's facts with the branch name; «نقل لفرع تاني» only when the server says can_move;
//   - the move form lists only the other branches, has ✕ and «إلغاء» (both close it), needs a reason, and sends
//     hr_set_employee_branch(p_person, p_branch, p_reason) then reloads the card (new name + the log);
//   - a server refusal shows in the form and keeps it open; a refused read hides the card; a file without «تعديل الملف» gets no card.
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('./helpers/page-jsdom.cjs');
const SRC = fs.readFileSync('assets/js/hr/hr-employee-branch.js', 'utf8');
const SONO = 's-1', ZM = 'z-2', P = 'p-9';
(async () => {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { runScripts: 'outside-only', pretendToBeVisual: true });
  const w = dom.window, d = w.document, calls = [];
  let state = { branch_id: SONO, branch_name: 'الفرع الرئيسي - حدائق الأهرام', can_move: true, log: [],
    branches: [{ id: SONO, name: 'الفرع الرئيسي - حدائق الأهرام' }, { id: ZM, name: 'زمزم' }] }, refuseMove = false, refuseRead = false;
  const e = v => String(v == null ? '' : v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  w.SSMPDWorkforceUtils = {
    rpc: async (fn, args) => {
      calls.push([fn, args]);
      if (fn === 'hr_employee_branch') { if (refuseRead) throw Error('الموظف غير موجود'); return JSON.parse(JSON.stringify(state)); }
      if (fn === 'hr_set_employee_branch') {
        if (refuseMove) throw Error('ليس لديك صلاحية على هذا الفرع');
        state.log.unshift({ from: state.branch_name, to: 'زمزم', reason: args.p_reason, by: 'مدير مالي', at: '2026-12-10T10:00:00Z' });
        state.branch_id = args.p_branch; state.branch_name = 'زمزم'; return { person_id: args.p_person, branch_id: args.p_branch };
      }
      throw Error('unexpected ' + fn);
    },
    select: (n, l, rows, v) => '<label>' + e(l) + '<select name="' + n + '">' + rows.map(x => '<option value="' + e(x[0]) + '"' + (x[0] === v ? ' selected' : '') + '>' + e(x[1]) + '</option>').join('') + '</select></label>',
    // the same contract as workforce-prices.js modal(): ✕ + إلغاء close, submit → save(values), an error goes to role=alert and keeps it open
    modal: (title, html, save) => {
      const box = d.createElement('div'); box.className = 'wp-overlay';
      box.innerHTML = '<section class="wp-modal" role="dialog"><header><h2>' + e(title) + '</h2><button type="button" aria-label="إغلاق" data-close>×</button></header><form><div>' + html + '</div><p role="alert"></p><footer><button type="submit">حفظ</button><button type="button" data-close>إلغاء</button></footer></form></section>';
      d.body.append(box); const f = box.querySelector('form');
      box.querySelectorAll('[data-close]').forEach(n => n.onclick = () => box.remove());
      f.onsubmit = async ev => { ev.preventDefault(); if (!f.reportValidity()) return; try { await save(Object.fromEntries(new w.FormData(f)), f); box.remove(); } catch (err) { f.querySelector('[role=alert]').textContent = err.message; } };
    },
  };
  w.eval(SRC);
  const tick = () => new Promise(r => setTimeout(r, 20));
  const file = (withEdit) => { const s = d.createElement('section'); s.className = 'wp-detail'; s.innerHTML = '<div class="wp-actions"><h2>موظف</h2>' + (withEdit ? '<button data-wp="edit" data-id="' + P + '">تعديل الملف</button>' : '') + '</div><div class="wp-facts"><span>الفرع</span></div>'; d.body.append(s); return s; };
  let s = file(true); await tick();
  let card = s.querySelector('[data-heb-card="' + P + '"]');
  assert.ok(card, 'card added'); assert.equal(card.previousElementSibling.className, 'wp-facts', 'right after the facts');
  assert.equal(card.querySelector('[data-heb-name]').textContent, 'الفرع الرئيسي - حدائق الأهرام');
  const move = card.querySelector('[data-heb-move]'); assert.ok(move, 'move button for a mover');
  // ✕ closes
  move.click(); let m = d.querySelector('.wp-modal'); assert.ok(m, 'form opens');
  assert.deepEqual([...m.querySelectorAll('option')].map(o => o.value).join(), ZM, 'only the other branches');
  m.querySelector('[aria-label="إغلاق"]').click(); assert.equal(d.querySelector('.wp-modal'), null, '✕ closes');
  move.click(); d.querySelector('.wp-modal [data-close]:not([aria-label])').click(); assert.equal(d.querySelector('.wp-modal'), null, 'إلغاء closes');
  // reason required
  move.click(); m = d.querySelector('.wp-modal'); m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick();
  assert.equal(calls.filter(c => c[0] === 'hr_set_employee_branch').length, 0, 'no call without a reason');
  // server refusal stays open with the message
  refuseMove = true; m.querySelector('[data-heb-reason]').value = 'شغال في زمزم'; m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick();
  assert.equal(m.querySelector('[role=alert]').textContent, 'ليس لديك صلاحية على هذا الفرع'); assert.ok(m.isConnected);
  // success
  refuseMove = false; m.querySelector('form').dispatchEvent(new w.Event('submit', { cancelable: true })); await tick(); await tick();
  const sent = calls.filter(c => c[0] === 'hr_set_employee_branch').at(-1)[1];
  assert.deepEqual(JSON.parse(JSON.stringify(sent)), { p_person: P, p_branch: ZM, p_reason: 'شغال في زمزم' });
  assert.equal(d.querySelector('.wp-modal'), null, 'closed after saving');
  card = s.querySelector('[data-heb-card]');
  assert.equal(card.querySelector('[data-heb-name]').textContent, 'زمزم', 'reloaded'); assert.match(card.querySelector('.heb-log').textContent, /شغال في زمزم/);
  // can_move false → no button
  s.remove(); state.can_move = false; s = file(true); await tick();
  assert.ok(s.querySelector('[data-heb-card]')); assert.equal(s.querySelector('[data-heb-move]'), null, 'no move button without can_move');
  // a refused read hides the card; no edit button → no card
  s.remove(); refuseRead = true; s = file(true); await tick(); assert.equal(s.querySelector('[data-heb-card]').hidden, true);
  s.remove(); refuseRead = false; s = file(false); await tick(); assert.equal(s.querySelector('[data-heb-card]'), null);
  console.log('PASS hr employee branch card: branch shown next to the facts, move only with can_move, form with ✕ / إلغاء, reason required, refusal kept open, hr_set_employee_branch(person, branch, reason) then reload with the log, hidden when the read is refused.');
})().catch(e => { console.error(e); process.exit(1); });
