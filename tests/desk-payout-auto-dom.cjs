// ci:fast
// Owner 2026-12-24: reception pays the doctor without an approval when the amount is the system's own. jsdom with the REAL
// reception-doctor-payout.js as reception; the server answers as mig 20261224110000 does. Checks: the button sends exactly the amount it shows
// ('expected'), the automatic answer opens «سلّمت الفلوس للدكتور» without an approver's name, a changed / differing amount waits, a changed total reloads.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict'), { webcrypto } = require('node:crypto');
const tick = ms => new Promise(r => setTimeout(r, ms || 40));
const now = new Date().toISOString();
const CASES = [{ invoice_id: 'i1', reference: 'B-1', description: 'كشف', amount: 600, fee: 300, created_at: now }, { invoice_id: 'i2', reference: 'B-2', description: 'كشف', amount: 400, fee: 200.5, created_at: now }];
async function boot(mode) {
  const dom = new JSDOM('<!doctype html><html lang="ar" dir="rtl"><body></body></html>', { url: 'https://board.test/', runScripts: 'outside-only', pretendToBeVisual: true }), w = dom.window, calls = [];
  Object.defineProperty(w, 'crypto', { value: webcrypto }); w.confirm = () => true;
  const S = { state: 'ready', payable: 500.5, held: 0, paid_today: 0, payouts: [], pending: null, approved: null };
  w.SSMPDAuth = { currentAdmin: { id: 'u1', role: 'reception' } }; w.SSMPDRoles = { rolesOf: () => ['reception'], hasRole: (a, r) => r === 'reception', hasAnyRole: () => false };
  const row = () => Object.assign({ provider_id: 'd1', name: 'د. تجربة', linked: true, doctor_key: 'D' }, S);
  w.SSMPDDb = { client: { rpc: async (name, { p_action: a, p_payload: p }) => {
    calls.push([a, p]); const ok = data => ({ data: JSON.parse(JSON.stringify(data)), error: null });
    if (a === 'board') return ok({ approver: false, doctors: [row()] });
    if (a === 'detail') return ok(Object.assign(row(), { invoices: S.state === 'ready' ? CASES : [] }));
    if (a === 'handover') { S.payouts[0].handed_at = now; S.state = 'paid'; S.paid_today = S.payouts[0].gross; return ok(S.payouts[0]); }
    if (a !== 'request') return ok({ items: [] });
    if (mode === 'moved') { S.payable = 300; CASES.length = 1; return { data: null, error: { message: 'المبلغ اتغيّر من وقت ما فتحت الشاشة (كان 500.50 وبقى 300) — راجع الحالات واضغط تاني' } }; }
    const changed = (p.remove || []).length || p.gross, auto = !changed && mode !== 'figures';
    const q = { id: 'q1', gross: p.gross || p.expected, requested_by: 'موظف تجربة', created_at: now, invoices: CASES, doctor_name: 'د. تجربة', auto, status: auto ? 'approved' : 'pending', reviewed_by: auto ? 'السيستم — المبلغ مطابق' : null, reviewed_at: auto ? now : null, paid_from: auto ? mode === 'float' ? 'float' : 'shift' : null };
    S.payouts = [q]; S.state = auto ? 'approved' : 'pending'; S.pending = auto ? null : q; S.approved = auto ? q : null;
    return ok(Object.assign({}, q, auto ? {} : { auto_reason: changed ? 'edited' : 'figures' }));
  } } };
  for (const f of ['toast.js', 'reception/reception-doctor-payout.js']) w.eval(fs.readFileSync('assets/js/' + f, 'utf8'));
  w.SSMPDDoctorPayout.open('ws1', 'd1'); await tick(60);
  const q = s => w.document.querySelector(s);
  return { w, q, calls, toast: () => [...w.document.querySelectorAll('.toast')].map(x => x.textContent).join(' | '), sent: () => calls.filter(c => c[0] === 'request').map(c => c[1]) };
}
(async () => {
  // the system's amount: paid at once, straight to the hand-over
  let t = await boot('ok');
  assert.match(t.q('[data-dp-request]').textContent, /500\.5/); t.q('[data-dp-request]').click(); await tick(80);
  assert.equal(t.sent().length, 1); assert.equal(t.sent()[0].expected, 500.5, 'sends what the button shows'); assert(!('gross' in t.sent()[0]) && !('remove' in t.sent()[0]) && !t.sent()[0].note);
  assert.match(t.toast(), /المبلغ مطابق للسيستم — سلّم 500\.5.* للدكتور/); assert(!/اعتماد|العهدة/.test(t.toast()));
  const hand = [...t.w.document.querySelectorAll('[data-dp-modal] button')].find(b => /سلّمت الفلوس للدكتور/.test(b.textContent)); assert(hand, 'the hand-over button is there at once');
  assert(!t.q('[data-dp-request]')); assert.match(t.q('[data-dp-modal]').textContent, /صُرف تلقائي — مطابق للسيستم/); assert(!/اتعتمد/.test(t.q('[data-dp-modal]').textContent), 'nobody is shown as having approved');
  hand.click(); await tick(60); assert(t.calls.some(c => c[0] === 'handover' && c[1].id === 'q1'));
  assert(t.q('.dp-x'), '✕'); t.q('.dp-x').click(); assert(!t.q('[data-dp-modal]'));
  // paid from the envelope: says so
  t = await boot('float'); t.q('[data-dp-request]').click(); await tick(80); assert.match(t.toast(), /من ظرف العهدة/);
  // a case removed: the request waits and says why
  t = await boot('ok'); t.q('[data-dp-case="i2"] [data-dp-drop]').click(); const why = t.q('[data-dp-reason]'); why.value = 'تجربة'; why.oninput();
  assert.match(t.q('[data-dp-request]').textContent, /300/); t.q('[data-dp-request]').click(); await tick(80);
  assert.equal(t.sent()[0].expected, 300); assert.deepEqual([...t.sent()[0].remove], ['i2']); assert.match(t.toast(), /اتغيّر عن حساب السيستم — اتطلب الصرف وهو معلّق لحد الاعتماد/);
  // the two screens differ: waits
  t = await boot('figures'); t.q('[data-dp-request]').click(); await tick(80); assert.match(t.toast(), /رقم الدكتور في الحسابات مختلف عن الاستقبال/);
  // the total moved meanwhile: refused, and the window shows the new one
  t = await boot('moved'); t.q('[data-dp-request]').click(); await tick(80); assert.match(t.toast(), /المبلغ اتغيّر/); assert.match(t.q('[data-dp-request]').textContent, /300/);
  console.log('PASS desk-payout-auto-dom: matching amount paid at once and handed over, changed / differing amounts wait, a moved total reloads'); process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
