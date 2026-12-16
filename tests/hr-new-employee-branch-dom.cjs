// ci:fast
// «الفرع الأساسي» when registering a new employee (owner 2026-12-10 via main chat 8; migration 20261210600000; rules 9 / 10 / 11).
// The real workforce-prices.js form + hr-new-employee-branch.js against a mocked server that answers like hr_new_employee_branches /
// hr_save_employee_in_branch do for each role (the functions themselves: tests/hr-branch-new-employee-users-sql.cjs + live dry-run):
//   - owner: the select lists every branch, default = current branch; picks Zamzam → hr_save_employee_in_branch(p_branch = Zamzam),
//     no «branch_pick» leaks into the payload, the old hr_save_employee is NOT called;
//   - Sono-only HR manager: one branch, shown locked, saved with it;
//   - general manager (server: can_pick false) and a server without the function → no select, the form saves exactly as before;
//   - editing an existing file → no select (moving stays «نقل لفرع تاني» in the file);
//   - the server refuses → its message in the form, nothing closes; ✕ closes the form.
const fs = require('fs'), { JSDOM } = require('./helpers/page-jsdom.cjs'), assert = require('node:assert/strict'); const tick = () => new Promise(r => setTimeout(r, 15));
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002', GR = 'b0000000-0000-4000-8000-000000000003';
const ALL = [{ id: SONO, name: 'الفرع الرئيسي - حدائق الأهرام' }, { id: ZM, name: 'زمزم' }, { id: GR, name: 'إدارة المجموعة' }];
async function run(role, answer, refuse) {
  const dom = new JSDOM('<main></main>', { url: 'https://test.invalid', runScripts: 'outside-only' }), w = dom.window, d = w.document; const calls = [], old = [];
  w.SSMPDAuth = { currentAdmin: { id: 'me', role } }; w.SSMPDToast = { show: () => {} }; w.eval(fs.readFileSync('assets/js/roles.js', 'utf8'));
  const people = [{ id: 'p9', full_name: 'منى علي', code: 'EMP-000009', kind: 'employee', department: 'استقبال', status: 'active', phone: '01110000000', revision: 1 }];
  w.SSMPDDb = { client: { rpc: async (fn, a) => {
    calls.push([fn, a]);
    if (fn === 'hr_new_employee_branches') return answer === 'missing' ? { data: null, error: { message: 'Could not find the function public.hr_new_employee_branches' } } : { data: answer, error: null };
    if (fn === 'hr_save_employee_in_branch') return refuse ? { data: null, error: { message: refuse } } : { data: { person_id: 'new', status: 'linked', branch_id: a.p_branch }, error: null };
    return { data: { can_manage: true, people, accounts: [], documents: [], attendance: [], requests: [], doctor_keys: [], employee_keys: [] }, error: null };
  } }, hrSaveEmployee: async (...v) => { old.push(v); return { person_id: 'new' }; } };
  w.eval(fs.readFileSync('assets/js/hr/hr-new-employee-branch.js', 'utf8'));
  w.eval(fs.readFileSync('assets/js/hr/workforce-prices.js', 'utf8')); w.SSMPDHumanResources.render(d.querySelector('main')); await tick();
  return { w, d, calls, old, dom };
}
const open = async (d, w) => { d.querySelector('[data-wp=new]').click(); const f = d.querySelector('form'); f.elements.account_mode.value = 'none'; f.elements.account_mode.dispatchEvent(new w.Event('change')); await tick(); return f; };
const submit = async (f, w) => { f.dispatchEvent(new w.Event('submit', { bubbles: true, cancelable: true })); await tick(); };
(async () => {
  // owner
  let t = await run('super_admin', { can_pick: true, branches: ALL, default_branch_id: SONO });
  let f = await open(t.d, t.w), box = f.querySelector('[data-hr-newbranch]'), sel = f.elements.branch_pick;
  assert.equal(box.hidden, false, 'owner sees the select'); assert.equal(sel.disabled, false);
  assert.deepEqual([...sel.options].map(o => o.textContent), ALL.map(b => b.name)); assert.equal(sel.value, SONO, 'default = current branch');
  assert.match(box.textContent, /الفرع الأساسي \(المرتب والحسابات\)/);
  sel.value = ZM; f.elements.full_name.value = 'موظفة زمزم جديدة'; await submit(f, t.w);
  let c = t.calls.find(x => x[0] === 'hr_save_employee_in_branch'); assert(c, 'saved through hr_save_employee_in_branch');
  assert.equal(c[1].p_branch, ZM); assert.equal(c[1].p_mode, 'none'); assert.equal('branch_pick' in c[1].p_payload, false); assert.equal(c[1].p_payload.id, null);
  assert.equal(c[1].p_payload.full_name, 'موظفة زمزم جديدة'); assert.equal(t.old.length, 0, 'old path not used'); assert.equal(t.d.querySelector('.wp-overlay'), null, 'closed after save');
  // existing file → no select
  t.dom.window.close();
  // Sono-only HR manager
  t = await run('reception', { can_pick: true, branches: [ALL[0]], default_branch_id: SONO });
  f = await open(t.d, t.w); box = f.querySelector('[data-hr-newbranch]');
  assert.equal(box.hidden, false); assert.equal(f.querySelector('select[name=branch_pick]').disabled, true, 'one branch → locked');
  f.elements.full_name.value = 'موظف سونو'; await submit(f, t.w);
  c = t.calls.find(x => x[0] === 'hr_save_employee_in_branch'); assert.equal(c[1].p_branch, SONO, 'locked branch still sent'); assert.equal(t.old.length, 0);
  t.dom.window.close();
  // general manager (not a mover) and a server without the function → exactly as before
  for (const ans of [{ can_pick: false, branches: [], default_branch_id: null }, 'missing']) {
    t = await run('general_manager', ans);
    f = await open(t.d, t.w);
    assert.equal(f.querySelector('[data-hr-newbranch]'), null, 'no select');
    f.elements.full_name.value = 'موظف عادي'; await submit(f, t.w);
    assert.equal(t.old.length, 1, 'old hr_save_employee'); assert.equal('branch_pick' in t.old[0][0], false);
    assert.equal(t.calls.some(x => x[0] === 'hr_save_employee_in_branch'), false);
    t.dom.window.close();
  }
  // refused by the server → message in the form, stays open; ✕ closes
  t = await run('reception', { can_pick: true, branches: ALL.slice(0, 2), default_branch_id: SONO }, 'ليس لديك صلاحية على هذا الفرع');
  f = await open(t.d, t.w); f.elements.branch_pick.value = ZM; f.elements.full_name.value = 'محاولة'; await submit(f, t.w);
  assert.match(f.querySelector('[role=alert]').textContent, /ليس لديك صلاحية على هذا الفرع/); assert(t.d.querySelector('.wp-overlay'), 'stays open');
  const x = t.d.querySelector('.wp-modal header [data-close]'); assert(x && /×|✕/.test(x.textContent), '✕ on the form'); x.click(); assert.equal(t.d.querySelector('.wp-overlay'), null, '✕ closes');
  t.dom.window.close();
  // editing an existing file: the editor for p9 has no branch select (open it through the module's editor entry if present)
  const src = fs.readFileSync('assets/js/hr/workforce-prices.js', 'utf8');
  assert(src.includes("(!p.id&&w.SSMPDHRNewBranch?w.SSMPDHRNewBranch.field():'')"), 'select only for a new file');
  assert(src.includes("if(!p.id&&w.SSMPDHRNewBranch)w.SSMPDHRNewBranch.fill(f);"), 'filled only for a new file');
  assert(src.includes("field('branch','الفرع','text',p.branch)"), 'the free-text «الفرع» field is kept (rule 11)');
  console.log('PASS hr new employee branch DOM: owner picks any branch (default current) → hr_save_employee_in_branch; Sono-only HR locked on Sono; GM / server without the function → old hr_save_employee, no select; refusal shown, ✕ closes; existing files untouched; free-text «الفرع» kept.');
})().catch(e => { console.error(e); process.exitCode = 1; });
