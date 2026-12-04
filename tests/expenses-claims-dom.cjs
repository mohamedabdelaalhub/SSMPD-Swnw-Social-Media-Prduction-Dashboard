// «مصروفات ومطالبات» screen (20261201150000, help 424) — every button pressed by its real role (rule 9) with a fake server per role,
// fake names only. FM asks (pay Mohamed, posting batch, claim payment), the super admin (owner) approves — never his own; reception
// and accountant never see the section. Every window has ✕ (rule 10); the long lists have typing search (rule 12); digits Latin (rule 8).
const fs = require('fs'), assert = require('node:assert/strict'), { JSDOM } = require('jsdom');
(async () => {
  const dom = new JSDOM('<!doctype html><body><main id="fin"></main></body>', { runScripts: 'outside-only', url: 'https://x.test/' });
  const w = dom.window, d = w.document, calls = [], tick = () => new Promise(r => setTimeout(r, 5));
  let role = 'financial_manager', me = 'fm';
  const admin = () => ({ id: me, role, roles: [role] });
  w.SSMPDAuth = { get currentAdmin() { return admin(); } };
  const moves = [], batches = [], cpays = [], links = {};
  const line = (id, patient, verdict, extra) => Object.assign({ line_id: id, patient, doctor: 'د. دكتور أول', visit_date: '2026-11-04', commission: 250, due: verdict === 'first' ? 250 : 0, line_ok: true, verdict, note: '' }, extra || {});
  const audit = () => {
    const ls = [line('l1', 'مريض تجريبي أول', 'first', { appointment: { id: 'ap1', at: '2026-11-04T14:00:00Z', patient: 'مريض تجريبي أول', doctor: 'دكتور أول', visit_no: 11 } }),
      line('l2', 'مريض تجريبي تاني', 'repeat', { first_at: '2026-10-01T14:00:00Z', note: 'أول زيارة 2026-10-01 من طريق تاني', appointment: { id: 'ap2', at: '2026-11-09T10:00:00Z', patient: 'مريض تجريبي تاني', doctor: 'دكتور أول' } }),
      links.l3 ? line('l3', 'مريضه تجريبيه تالته', links.l3 === 'none' ? 'absent' : 'first', { confirmed: true, appointment: links.l3 === 'none' ? null : { id: 'ap3', at: '2026-11-12T17:00:00Z', patient: 'مريضة سامي', doctor: 'دكتور تاني' } })
        : line('l3', 'مريضه تجريبيه تالته', 'review', { note: 'الاسم مختلف شوية', appointment: { id: 'ap3', at: '2026-11-12T17:00:00Z', patient: 'مريضة سامي', doctor: 'دكتور تاني' } }),
      line('l4', 'مريض تجريبي رابع', 'absent', { note: 'مفيش حجز بالاسم ده في اليوم ده' })];
    const green = ls.reduce((t, l) => t + l.due, 0), paid = cpays.filter(z => z.status === 'approved').reduce((t, z) => t + z.amount, 0);
    return { claim: { id: 'c1', platform: 'CliniDo', party: 'clinidu', month: '2026-11-01', claim_no: '900001', amount: 1000, our_paid: paid, our_pending: 0 }, lines: ls,
      not_in_claim: [{ appointment: 'ap6', at: '2026-11-26T15:00:00Z', patient: 'مريض تجريبي سادس', doctor: 'دكتور تاني', first: true, visit_no: 16 }],
      summary: { cases: 4, first: ls.filter(l => l.verdict === 'first').length, repeat: 1, absent: ls.filter(l => l.verdict === 'absent').length, review: ls.filter(l => l.verdict === 'review').length,
        not_in_claim: 1, claimed: 1000, green, disputed: 1000 - green, payable_now: Math.max(green - paid, 0) } };
  };
  const mv = (i, o) => Object.assign({ id: 'r' + i, source: 'sheet', tab: 'oe', day: '2026-12-0' + i, month: '2026-12', kind: 'charge', amount: 100 * i, vendor: 'Vendor ' + i, description: 'اشتراك', op_code: '', card_last4: '1403', class: 'partner_card', debit_account: '050502', credit_account: '3312', posted: false, changed: false, pending_batch: false }, o);
  const movements = [mv(1, { vendor: 'Facebook', tab: 'tx', debit_account: '05050801', op_code: 'AAAA1111' }), mv(2, { vendor: 'Claude.ai' }), mv(3, { vendor: 'Mystery Shop', debit_account: null }),
    mv(4, { card_last4: '4650', class: 'center_card', vendor: 'Facebook', tab: 'tx', credit_account: '0102010304', debit_account: '05050801' }),
    mv(5, { kind: 'payment', class: 'payment', vendor: '', description: 'سداد', amount: 500, day: null, month: '2026-11', card_last4: '', debit_account: null, credit_account: null })]
    .concat(Array.from({ length: 230 }, (_, i) => mv(6, { id: 'x' + i, day: '2026-11-15', month: '2026-11', vendor: 'Google One', debit_account: '050502', posted: true })));
  const overview = () => ({ me, can_request: true, can_review: true, main_shift: true,
    settings: { posting_from: '2026-12-06', center_card: '4650', center_account: '0102010304', center_account_name: 'الفيزا', last_sync_at: '2026-12-01T13:00:00Z', last_sync_ok: true,
      last_sync_counts: {}, sheet_write_ok_at: null, file_closing: 55441.11, file_closing_month: '2026-12' },
    partner: { file_balance: 55441.11, unwritten: moves.filter(m => m.status === 'approved').reduce((t, m) => t + m.amount, 0), balance: 55441.11 - moves.filter(m => m.status === 'approved').reduce((t, m) => t + m.amount, 0),
      pending: moves.filter(m => m.status === 'pending').reduce((t, m) => t + m.amount, 0), opening_before: 55441.11, last_payment: { day: '2026-11-21', amount: 2268.05 } },
    center: { month: 0, all: 2268.05, first_day: '2026-11-21' },
    statement: [{ month: '2026-10', fb: 0, other: 5440.05, paid: 50000, balance: 29847.34 }, { month: '2026-11', fb: 0, other: 25593.77, paid: 0, balance: 55441.11 }],
    movements, accounts: Array.from({ length: 12 }, (_, i) => ({ code: '0505' + String(i + 1).padStart(2, '0'), name: 'حساب مصروف ' + (i + 1) })),
    post: { eligible: 3, eligible_total: 1100, unclassified: 1, changed: 0, posted_missing: 0, batches: batches.filter(b => b.status === 'pending').map(b => Object.assign({}, b, { mine: b.by === me })) },
    partner_moves: moves.map(m => Object.assign({}, m, { mine: m.by === me })),
    claims: [{ id: 'c1', party: 'clinidu', platform: 'CliniDo', month: '2026-11-01', claim_no: '900001', due_date: '2026-12-08', amount: 1000, file_paid: 0, lines: 4, our_paid: 0, our_pending: 0 },
      { id: 'c2', party: 'vezeeta', platform: 'فيزيتا', month: '2026-10-01', claim_no: '800001', due_date: '2026-11-08', amount: 300, file_paid: 300, file_status: 'مسدد', lines: 0, our_paid: 0, our_pending: 0 }],
    claim_payments: cpays.map(z => Object.assign({}, z, { mine: z.by === me })), outbox_pending: 1 });
  const ALLOWED = ['financial_manager', 'super_admin'];
  const caps = [], mcalls = []; let retention = 180;
  const rcalls = [], rset = { enabled: true, hour: 9 };
  const rep1 = { id: 'rp1', report_day: '2026-12-01', mail_count: 4, summary: 'فاتورة CliniDo ورسالة محتاجة رد', error: null,
    sections: [{ key: 'money', title: 'فواتير وسحوبات ومطالبات', items: [{ title: 'فاتورة CliniDo 900001', detail: '2,525 — الاستحقاق 8 ديسمبر', due_date: '2026-12-08', recorded: false, link: 'https://mail.google.com/r1' }] },
      { key: 'reply', title: 'محتاجة رد أو قرار منك', items: [] }] };
  const rserver = (a, p) => { if (role !== 'super_admin') { const e = new Error('للمالك بس'); e.code = '42501'; throw e; }
    if (a === 'list') return { enabled: rset.enabled, hour: rset.hour, linked: 1, reports: [{ id: 'rp1', day: '2026-12-01', mails: 4, items: 1, summary: rep1.summary }] };
    if (a === 'get') return rep1;
    if (a === 'settings') { if (p.enabled !== undefined) rset.enabled = p.enabled; if (p.hour !== undefined) rset.hour = p.hour; return rset; }
    throw new Error('unknown ' + a); };
  const gcalls = [], gacc = [{ id: 'ga1', kind: 'personal', email: 'owner@example.com', senders: ['facebookmail.com'], status: 'linked', last_sync_at: '2026-12-01T12:00:00Z', count: 3 },
    { id: 'ga2', kind: 'center', email: null, senders: ['clinido'], status: 'not_linked', count: 0 }];
  const gmsgs = [{ id: 'gm1', kind: 'card_charge', account: 'personal', from: 'Meta', subject: 'Your receipt', sent_at: '2026-12-01T10:00:00Z', rows: 1, link: 'https://mail.google.com/x' },
    { id: 'gm2', kind: 'claim', account: 'center', from: 'CliniDo', subject: 'Invoice 900001', sent_at: '2026-12-01T09:00:00Z', rows: 5, link: 'https://mail.google.com/y' }];
  const gserver = (a, p) => {
    if (!ALLOWED.includes(role)) { const e = new Error('ممنوع'); e.code = '42501'; throw e; }
    const sa = role === 'super_admin';
    if (a === 'list') return { can_manage: sa, accounts: gacc.filter(x => sa || x.kind === 'center'), messages: gmsgs.filter(x => sa || x.account === 'center') };
    if (a === 'message') { const m = gmsgs.find(x => x.id === p.id); if (!sa && m.account !== 'center') throw new Error('ممنوع'); return Object.assign({ raw_text: 'نص الإيميل التجريبي', extracted: { summary: 'إيصال' } }, m); }
    if (!sa) { const e = new Error('للمالك بس'); e.code = '42501'; throw e; }
    const acc = gacc.find(x => x.kind === p.kind);
    if (a === 'senders') { acc.senders = p.senders; return { ok: true }; }
    if (a === 'pause') { acc.status = p.on ? 'paused' : 'linked'; return { ok: true }; }
    if (a === 'unlink') { acc.status = 'not_linked'; acc.email = null; return { ok: true }; }
    throw new Error('unknown ' + a);
  };
  const mserver = (a, p) => {
    if (!ALLOWED.includes(role)) { const e = new Error('ممنوع'); e.code = '42501'; throw e; }
    if (a === 'list') return { retention_days: retention, can_edit_retention: role === 'super_admin', captures: caps.slice() };
    if (a === 'save') { if (!p.confirm_duplicate) return { ok: false, duplicate: [{ source: 'sheet', day: '2026-12-08', amount: '1200.5', vendor: 'Facebook', card: '6090' }] };
      caps.unshift({ id: p.id, kind: 'text', day: p.fields.date, amount: +p.fields.amount, currency: p.fields.currency, vendor: p.fields.vendor, card_last4: p.fields.card_last4, op_code: p.fields.op_code,
        raw_text: 'تم خصم 1200.50', sha256: 'ab'.repeat(32), has_original: true, saved_at: '2026-12-08T09:00:00Z', by: 'FM', duplicate_confirmed: true }); return { ok: true, id: p.id }; }
    if (a === 'discard') return { ok: true };
    if (a === 'retention') { retention = p.days; return { retention_days: retention }; }
    throw new Error('unknown ' + a);
  };
  const server = (a, p) => {
    if (!ALLOWED.includes(role)) { const e = new Error('مصروفات ومطالبات للمالك والمدير المالي والسوبر أدمن بس'); e.code = '42501'; throw e; }
    if (a === 'overview') return overview();
    if (a === 'pay_partner') { const m = { id: 'm' + (moves.length + 1), amount: p.amount, method: p.method, reference: p.reference, status: 'pending', by: me }; moves.push(m); return m; }
    if (a === 'pay_partner_review') { const m = moves.find(x => x.id === p.id); if (m.by === me) throw new Error('مينفعش تعتمد طلب انت عامله'); m.status = p.ok ? 'approved' : 'rejected'; return m; }
    if (a === 'post_request') { const b = { id: 'b' + (batches.length + 1), rows: 3, total: 1100, center_total: 400, partner_total: 700, status: 'pending', by: me }; batches.push(b); return b; }
    if (a === 'post_review') { const b = batches.find(x => x.id === p.id); if (b.by === me) throw new Error('مينفعش'); b.status = p.ok ? 'approved' : 'rejected'; return b; }
    if (a === 'classify') return { ok: true };
    if (a === 'claim_audit') return audit();
    if (a === 'claim_confirm') { links[p.line_id] = p.appointment_id ? 'yes' : 'none'; return { ok: true }; }
    if (a === 'claim_unconfirm') { delete links[p.line_id]; return { ok: true }; }
    if (a === 'claim_pay_request') { const z = { id: 'z' + (cpays.length + 1), claim_id: p.id, claim_no: '900001', amount: audit().summary.payable_now, method: p.method, reference: p.reference, status: 'pending', by: me }; cpays.push(z); return z; }
    if (a === 'claim_pay_review') { const z = cpays.find(x => x.id === p.id); if (z.by === me) throw new Error('مينفعش'); z.status = p.ok ? 'approved' : 'rejected'; return z; }
    throw new Error('unknown ' + a);
  };
  w.SSMPDToast = { show: () => {} }; w.prompt = () => 'المبلغ غلط'; w.confirm = () => true;
  let tokN = 0; w.crypto.randomUUID = () => 'tok-' + (++tokN);
  const invokes = []; const gclCalls = []; const gcl = { id: false, secret: false, at: null };
  w.URL.createObjectURL = () => 'blob:x';
  w.SSMPDDb = { client: {
    rpc: async (n, a) => { if (n === 'clinic_finance_expenses_reports') { rcalls.push([role, a.p_action, JSON.parse(JSON.stringify(a.p))]); try { return { data: rserver(a.p_action, a.p) }; } catch (e) { return { error: e }; } }
      if (n === 'ec_google_client') { gclCalls.push([role, a.p_action, JSON.parse(JSON.stringify(a.p))]);
        if (role !== 'super_admin') return { error: Object.assign(new Error('للمالك بس'), { code: '42501' }) };
        if (a.p_action === 'set') { if (a.p.client_id) gcl.id = true; if (a.p.client_secret) gcl.secret = true; gcl.at = '2026-12-04T21:30:00Z'; }
        return { data: { client_id_set: gcl.id, client_secret_set: gcl.secret, updated_at: gcl.at, updated_by: gcl.at ? 'المالك' : '' } }; }
      if (n === 'clinic_finance_expenses_gmail') { gcalls.push([role, a.p_action, JSON.parse(JSON.stringify(a.p))]); try { return { data: gserver(a.p_action, a.p) }; } catch (e) { return { error: e }; } }
      if (n === 'clinic_finance_expenses_messages') { mcalls.push([role, a.p_action, JSON.parse(JSON.stringify(a.p))]); try { return { data: mserver(a.p_action, a.p) }; } catch (e) { return { error: e }; } }
      calls.push([role, a.p_action, JSON.parse(JSON.stringify(a.p))]); assert.equal(n, 'clinic_finance_expenses_claims');
      try { return { data: server(a.p_action, a.p) }; } catch (e) { return { error: e }; } },
    functions: { invoke: async (n, o) => { invokes.push([role, n, o && o.body]);
      if (n === 'ec-gmail') { if (o.body.action === 'finish') return role === 'super_admin' ? { data: { ok: true, message: 'اتربط center@x.test' } } : { data: { error: 'للمالك' } };
        if (o.body.action === 'auth_url') return role === 'super_admin' ? { data: { url: 'https://accounts.google.com/o/oauth2/v2/auth?x' } } : { data: { error: 'ربط الإيميل للمالك' } };
        if (o.body.action === 'report_now') return role === 'super_admin' ? { data: { report: { ran: true, mails: 4 } } } : { data: { error: 'للمالك بس' } };
        return { data: { gmail: [{ kind: 'center', read: 2, rows: 3 }] } }; }
      if (n === 'ec-message') { if (!ALLOWED.includes(role)) return { data: { error: 'مفيش صلاحية' } };
        if (o.body.action === 'original') return { data: { url: 'https://signed.example/x' } };
        return { data: { id: 'cap' + (caps.length + 1), raw_text: o.body.text || 'OCR النص الكامل', model: 'claude-haiku-5-5', same_file_saved_before: null,
          fields: { is_transaction: true, date: '2026-12-08', time: '11:00', amount: '1200.50', currency: 'EGP', vendor: 'FACEBK *TESTCODE', card_last4: '6090', card_type: 'ائتمان', op_code: 'TESTCODE', direction: 'charge' } } }; }
      assert.equal(n, 'ec-sync'); return { data: { read: { ok: true, new: 2, changed: 0 }, write: { written: 0 } } }; } } } };
  w.SSMPDFinanceControls = { panel: t => 'prior:' + t };
  w.eval(fs.readFileSync('assets/js/finance/finance-expenses-claims.js', 'utf8'));
  assert.equal(w.SSMPDFinanceControls.panel('reports'), 'prior:reports');
  const open = async () => { d.getElementById('fin').innerHTML = w.SSMPDFinanceControls.panel('expenses-claims', {}, {}); await tick(); await tick(); await tick(); return d.querySelector('[data-expenses-claims]'); };
  const modal = () => d.querySelector('.ec-modal');
  const submit = async vals => { const m = modal(); for (const [k, v] of Object.entries(vals || {})) m.querySelector('[name=' + k + ']').value = v; await m.querySelector('form').onsubmit({ preventDefault() {} }); await tick(); await tick(); };
  const x = async () => { const m = modal(); assert.ok(m.querySelector('[data-ec-x]'), 'every window has ✕'); m.querySelector('[data-ec-x]').click(); await tick(); assert.ok(!modal(), '✕ closes'); };

  // ---- reception / accountant: not listed, panel refuses, server refuses
  for (const r of ['reception', 'accountant', 'customer_service', 'general_manager']) {
    role = r; me = r; assert.equal(w.SSMPDExpensesClaims.allowed(), false, r + ' not allowed');
    assert.match(w.SSMPDFinanceControls.panel('expenses-claims', {}, {}), /للمالك والمدير المالي والسوبر أدمن بس/);
  }
  // ---- financial manager: tiles, sync, filters, search, more, classify, pay Mohamed, posting batch, claims audit + pay
  role = 'financial_manager'; me = 'fm'; assert.equal(w.SSMPDExpensesClaims.allowed(), true);
  let box = await open();
  assert.match(box.querySelector('[data-ec-balance]').textContent, /^55,441\.11$/, 'balance = the file (Latin digits)');
  assert.match(box.textContent, /مطابق ✓/, 'matches the file closing');
  assert.ok(!/[٠-٩]/.test(box.textContent), 'no Arabic-Indic digits');
  assert.match(box.textContent, /القيد الافتتاحي العام/, 'opening-balance note for the accountant');
  box.querySelector('[data-ec-sync]').click(); await tick(); await tick(); await tick(); assert.deepEqual(invokes[0].slice(0, 2), ['financial_manager', 'ec-sync']);
  box = d.querySelector('[data-expenses-claims]');
  // filters + search + month + more
  assert.equal(box.querySelectorAll('.ec-mv tbody tr').length, 200, 'first 200 rows');
  box.querySelector('[data-ec-more]').click(); box = d.querySelector('[data-expenses-claims]'); assert.equal(box.querySelectorAll('.ec-mv tbody tr').length, 235);
  box.querySelector('[data-ec-f="center"]').click(); box = d.querySelector('[data-expenses-claims]'); assert.equal(box.querySelectorAll('.ec-mv tbody tr').length, 1);
  box.querySelector('[data-ec-f="unclassified"]').click(); box = d.querySelector('[data-expenses-claims]'); assert.equal(box.querySelectorAll('.ec-mv tbody tr').length, 1);
  assert.match(box.querySelector('.ec-mv').textContent, /Mystery Shop/);
  box.querySelector('[data-ec-f="all"]').click(); box = d.querySelector('[data-expenses-claims]');
  const q = box.querySelector('[data-ec-q]'); q.value = 'claude'; q.oninput(); box = d.querySelector('[data-expenses-claims]');
  assert.equal(box.querySelectorAll('.ec-mv tbody tr').length, 1, 'typing search');
  const q2 = box.querySelector('[data-ec-q]'); q2.value = ''; q2.oninput(); box = d.querySelector('[data-expenses-claims]');
  const mo = box.querySelector('[data-ec-month]'); mo.value = '2026-12'; mo.onchange(); box = d.querySelector('[data-expenses-claims]'); assert.equal(box.querySelectorAll('.ec-mv tbody tr').length, 4);
  box.querySelector('[data-ec-month]').value = ''; box.querySelector('[data-ec-month]').onchange(); box = d.querySelector('[data-expenses-claims]');
  // classify an unknown vendor (12 accounts → the select gets the typing search automatically: no data-ss-off on it)
  box.querySelector('[data-ec-classify="Mystery Shop"]').click(); await tick();
  assert.ok(!modal().querySelector('select[name=account]').hasAttribute('data-ss-off'));
  await submit({ account: '050510' }); assert.deepEqual(calls.find(c => c[1] === 'classify')[2], { vendor: 'Mystery Shop', account: '050510' });
  box = await open();
  // ✕ on «سدّد لمحمد», then a real request
  box.querySelector('[data-ec-pay-partner]').click(); await tick(); await x();
  box.querySelector('[data-ec-pay-partner]').click(); await tick(); await submit({ amount: '1000', method: 'bank', reference: 'TRX-TEST-1' });
  { const r = calls.find(c => c[1] === 'pay_partner')[2]; assert.match(r.token, /^tok-\d+$/); delete r.token; assert.deepEqual(r, { amount: 1000, method: 'bank', reference: 'TRX-TEST-1', note: '' }); }
  box = await open(); assert.ok(!box.querySelector('[data-ec-pp-ok]'), 'FM cannot approve his own payment'); assert.match(box.textContent, /مستني شخص تاني يعتمده/);
  // posting batch
  box.querySelector('[data-ec-post]').click(); await tick(); await tick(); assert.ok(calls.some(c => c[1] === 'post_request'));
  box = await open(); assert.ok(!box.querySelector('[data-ec-batch-ok]'), 'not his own batch');
  // claims: filter + audit window
  box.querySelector('[data-ec-cf="paid"]').click(); box = d.querySelector('[data-expenses-claims]'); assert.match(box.textContent, /800001/);
  box.querySelector('[data-ec-cf="all"]').click(); box = d.querySelector('[data-expenses-claims]');
  box.querySelector('[data-ec-cf="open"]').click(); box = d.querySelector('[data-expenses-claims]'); assert.ok(!/800001/.test(box.querySelector('[data-ec-part="claims"]').textContent));
  box.querySelector('[data-ec-audit="c1"]').click(); await tick(); await tick();
  let m = modal(); assert.match(m.textContent, /مراجعة المطالبة — CliniDo/); assert.match(m.textContent, /محتاج مراجعة/); assert.match(m.textContent, /مش في المطالبة/);
  for (const f of ['first', 'repeat', 'absent', 'review', 'extra', 'all']) { m.querySelector('[data-ec-af="' + f + '"]').click(); m = modal(); }
  const csv = w.SSMPDExpensesClaims._t.xls(audit()); m.querySelector('[data-ec-xls]').click();
  assert.match(csv, /مريض تجريبي أول/); assert.match(csv, /مش في المطالبة/);
  m.querySelector('[data-ec-yes="l3"]').click(); await tick(); await tick(); m = modal(); assert.deepEqual(calls.filter(c => c[1] === 'claim_confirm').pop()[2], { line_id: 'l3', appointment_id: 'ap3', first_ok: false });
  m.querySelector('[data-ec-undo="l3"]').click(); await tick(); await tick(); m = modal(); assert.ok(calls.some(c => c[1] === 'claim_unconfirm'));
  m.querySelector('[data-ec-no="l3"]').click(); await tick(); await tick(); m = modal(); assert.deepEqual(calls.filter(c => c[1] === 'claim_confirm').pop()[2], { line_id: 'l3', appointment_id: null });
  m.querySelector('[data-ec-undo="l3"]').click(); await tick(); await tick(); m = modal();
  m.querySelector('[data-ec-yes="l3"]').click(); await tick(); await tick(); m = modal();
  assert.match(m.querySelector('[data-ec-pay-claim]').textContent, /500\.00/, 'pays the green only');
  m.querySelector('[data-ec-pay-claim]').click(); await tick(); await x();
  box = d.querySelector('[data-expenses-claims]'); box.querySelector('[data-ec-audit="c1"]').click(); await tick(); await tick(); modal().querySelector('[data-ec-pay-claim]').click(); await tick();
  await submit({ method: 'bank', reference: 'TRX-C1' });
  { const r = calls.find(c => c[1] === 'claim_pay_request')[2]; assert.match(r.token, /^tok-\d+$/); delete r.token; assert.deepEqual(r, { id: 'c1', method: 'bank', reference: 'TRX-C1', note: '' }); }
  box = await open(); assert.ok(!box.querySelector('[data-ec-cp-ok]'), 'FM cannot approve his own claim payment');
  box.querySelector('[data-ec-audit="c1"]').click(); await tick(); await tick(); await x();

  // ---- super admin (the owner): approves FM's requests, rejects with a reason, never his own
  role = 'super_admin'; me = 'sa'; box = await open();
  box.querySelector('[data-ec-pp-ok="m1"]').click(); await tick(); await tick(); assert.equal(moves[0].status, 'approved');
  box = await open(); box.querySelector('[data-ec-batch-no="b1"]').click(); await tick(); await tick(); assert.equal(batches[0].status, 'rejected');
  box = await open(); box.querySelector('[data-ec-cp-ok="z1"]').click(); await tick(); await tick(); assert.equal(cpays[0].status, 'approved');
  assert.deepEqual(calls.filter(c => /_review$/.test(c[1])).map(c => [c[0], c[1], c[2]]), [
    ['super_admin', 'pay_partner_review', { id: 'm1', ok: true, note: '' }], ['super_admin', 'post_review', { id: 'b1', ok: false, note: 'المبلغ غلط' }],
    ['super_admin', 'claim_pay_review', { id: 'z1', ok: true, note: '' }]]);
  box = await open(); assert.match(box.textContent, /اتسدّدوا ولسه ما اتكتبوش في الفايل/);
  // SA asks a batch; FM approves it
  box.querySelector('[data-ec-post]').click(); await tick(); await tick();
  role = 'financial_manager'; me = 'fm'; box = await open(); box.querySelector('[data-ec-batch-ok="b2"]').click(); await tick(); await tick(); assert.equal(batches[1].status, 'approved');
  // SA asks a payment; FM rejects it
  role = 'super_admin'; me = 'sa'; box = await open(); box.querySelector('[data-ec-pay-partner]').click(); await tick(); await submit({ amount: '10', method: 'cash', reference: '' });
  role = 'financial_manager'; me = 'fm'; box = await open(); box.querySelector('[data-ec-pp-no="m2"]').click(); await tick(); await tick(); assert.equal(moves[1].status, 'rejected');

  // ---- PR2 «إضافة سحبة من رسالة»: FM pastes, reviews, a probable duplicate needs «سجّلها برضه», details + «عرض الأصل»; SA sets the retention
  role = 'financial_manager'; me = 'fm'; box = await open(); await tick();
  box.querySelector('[data-ec-msg]').click(); await tick(); await x();
  box.querySelector('[data-ec-msg]').click(); await tick();
  await submit({}); assert.match(modal().querySelector('[data-ec-status]').textContent, /الزق نص الرسالة أو اختار صورة/);
  await submit({ text: 'تم خصم مبلغ 1200.50 جم من بطاقتك المنتهية بـ 6090 لدى FACEBK كود TESTCODE' }); await tick(); await tick();
  assert.deepEqual(JSON.parse(JSON.stringify(invokes.filter(i => i[1] === 'ec-message')[0][2])), { action: 'extract', kind: 'text', text: 'تم خصم مبلغ 1200.50 جم من بطاقتك المنتهية بـ 6090 لدى FACEBK كود TESTCODE' });
  let rv = modal(); assert.match(rv.textContent, /راجع السحبة قبل ما تتسجل/); assert.equal(rv.querySelector('[name=vendor]').value, 'FACEBK *TESTCODE'); assert.equal(rv.querySelector('[name=card_last4]').value, '6090');
  rv.querySelector('[name=amount]').value = '1200.50';
  await rv.querySelector('form').onsubmit({ preventDefault() {} }); await tick();
  assert.match(rv.querySelector('[data-ec-status]').textContent, /فيه سحبة شبهها متسجلة/); assert.equal(rv.querySelector('[data-ec-save]').textContent, 'سجّلها برضه');
  await rv.querySelector('form').onsubmit({ preventDefault() {} }); await tick(); await tick(); await tick();
  const sv = mcalls.filter(c => c[1] === 'save'); assert.equal(sv.length, 2); assert.equal(sv[1][2].confirm_duplicate, true); assert.equal(sv[1][2].fields.op_code, 'TESTCODE');
  box = d.querySelector('[data-expenses-claims]'); await tick(); await tick(); box = d.querySelector('[data-expenses-claims]');
  box.querySelector('[data-ec-cap="cap1"]').click(); await tick();
  let dm = modal(); assert.match(dm.textContent, /تفاصيل السحبة/); assert.match(dm.textContent, /SHA-256/); assert.match(dm.textContent, /تم خصم 1200\.50/);
  let opened = null; w.open = u => { opened = u; }; dm.querySelector('[data-ec-orig]').click(); await tick(); await tick(); assert.equal(opened, 'https://signed.example/x');
  await x();
  // a second extract closed with ✕ discards the draft
  box.querySelector('[data-ec-msg2]').click(); await tick(); await submit({ text: 'رسالة تانية للتجربة فيها مبلغ 50 جنيه' }); await tick(); await tick();
  await x(); await tick(); assert.deepEqual(mcalls.filter(c => c[1] === 'discard').pop()[2], { id: 'cap2' });
  assert.ok(!box.querySelector('[data-ec-retention]'), 'only the super admin changes the retention');
  role = 'super_admin'; me = 'sa'; box = await open(); await tick(); box = d.querySelector('[data-expenses-claims]'); w.prompt = () => '120';
  box.querySelector('[data-ec-retention]').click(); await tick(); await tick(); assert.equal(retention, 120);
  role = 'reception'; me = 'rc'; const rr = await w.SSMPDDb.client.functions.invoke('ec-message', { body: { action: 'extract', kind: 'text', text: 'xxxxxxxxxxxx' } }); assert.match(rr.data.error, /مفيش صلاحية/);
  assert.equal(typeof w.SSMPDExpensesClaims.openCapture, 'function');
  const drw = fs.readFileSync('assets/js/reception/reception-drawer.js', 'utf8'); assert.match(drw, /\['ecmsg','إضافة سحبة من رسالة'/); assert.match(drw, /function ecOnly\(a\)/);

  // ---- PR3 «الإيميلات المربوطة»: FM sees the centre mailbox only and reads now; the owner (SA) links / pauses / edits senders / unlinks
  role = 'financial_manager'; me = 'fm'; box = await open(); await tick(); await tick(); box = d.querySelector('[data-expenses-claims]');
  let gsec = box.querySelector('[data-ec-part="gmail"]');
  assert.match(gsec.textContent, /إيميل المركز/); assert.ok(!/إيميل محمد/.test(gsec.textContent), 'FM never sees the personal mailbox');
  assert.ok(!gsec.querySelector('[data-ec-glink],[data-ec-gunlink],[data-ec-gsenders]'), 'FM cannot link / unlink / edit');
  gsec.querySelector('[data-ec-gmsg="gm2"]').click(); await tick(); await tick(); assert.match(modal().textContent, /نص الإيميل التجريبي/); assert.ok(modal().querySelector('a[href="https://mail.google.com/y"]')); await x();
  gsec.querySelector('[data-ec-gsync]').click(); await tick(); await tick(); assert.deepEqual(JSON.parse(JSON.stringify(invokes.filter(i => i[1] === 'ec-gmail').pop())), ['financial_manager', 'ec-gmail', { action: 'sync_now' }]);
  role = 'super_admin'; me = 'sa'; box = await open(); await tick(); await tick(); box = d.querySelector('[data-expenses-claims]'); gsec = box.querySelector('[data-ec-part="gmail"]');
  assert.match(gsec.textContent, /إيميل محمد \(الشخصي\)/);
  let went = null; w.location.assign = u => { went = u; };
  gsec.querySelector('[data-ec-glink="center"]').click(); await tick(); await tick();
  assert.deepEqual(JSON.parse(JSON.stringify(invokes.filter(i => i[1] === 'ec-gmail').pop()[2])), { action: 'auth_url', kind: 'center', redirect_uri: 'https://x.test/' });
  gsec.querySelector('[data-ec-gpause="personal"]').click(); await tick(); await tick(); assert.equal(gacc[0].status, 'paused');
  box = d.querySelector('[data-expenses-claims]'); gsec = box.querySelector('[data-ec-part="gmail"]');
  gsec.querySelector('[data-ec-gsenders="personal"]').click(); await tick(); await submit({ senders: 'facebookmail.com\npayments-noreply@google.com\n' });
  assert.deepEqual(JSON.parse(JSON.stringify(gacc[0].senders)), ['facebookmail.com', 'payments-noreply@google.com']);
  box = d.querySelector('[data-expenses-claims]'); gsec = box.querySelector('[data-ec-part="gmail"]');
  gsec.querySelector('[data-ec-gunlink="personal"]').click(); await tick(); await tick(); assert.equal(gacc[0].status, 'not_linked');
  assert.deepEqual(gcalls.filter(c => c[0] === 'super_admin' && c[1] !== 'list' && c[1] !== 'message').map(c => c[1]), ['pause', 'senders', 'unlink']);
  // «إعداد ربط جوجل»: owner only, write-only into the vault, shows «مضبوط ✓» only, ✕ closes
  box = d.querySelector('[data-expenses-claims]'); gsec = box.querySelector('[data-ec-part="gmail"]');
  gsec.querySelector('[data-ec-gclient]').click(); await tick(); await tick();
  let gm = modal(); assert.match(gm.textContent, /مش مضبوط/); assert.match(gm.textContent, /https:\/\/x\.test\//, 'shows the redirect page to register in Google');
  assert.equal(gm.querySelector('[name="client_secret"]').type, 'password');
  await submit({ client_id: '123-abc.apps.googleusercontent.com', client_secret: 'GOCSPX-test-secret-1' }); await tick(); await tick();
  assert.deepEqual(gclCalls.filter(c => c[1] === 'set').pop(), ['super_admin', 'set', { client_id: '123-abc.apps.googleusercontent.com', client_secret: 'GOCSPX-test-secret-1' }]);
  box = d.querySelector('[data-expenses-claims]'); gsec = box.querySelector('[data-ec-part="gmail"]');
  gsec.querySelector('[data-ec-gclient]').click(); await tick(); await tick(); gm = modal();
  assert.equal((gm.textContent.match(/مضبوط ✓/g) || []).length, 2); assert.ok(!/GOCSPX|123-abc/.test(gm.innerHTML), 'the values never come back to the screen'); await x();
  role = 'financial_manager'; me = 'fm'; box = await open(); await tick(); await tick(); box = d.querySelector('[data-expenses-claims]');
  assert.ok(!box.querySelector('[data-ec-gclient]'), 'FM never sees «إعداد ربط جوجل»');
  role = 'super_admin'; me = 'sa';

  // ---- PR4 «التقارير اليومية»: the owner (SA) only — FM never sees the section
  role = 'financial_manager'; me = 'fm'; box = await open(); await tick(); await tick(); box = d.querySelector('[data-expenses-claims]');
  assert.ok(!box.querySelector('[data-ec-part="reports"]'), 'FM never sees the daily reports');
  role = 'super_admin'; me = 'sa'; box = await open(); await tick(); await tick(); box = d.querySelector('[data-expenses-claims]');
  let rsec = box.querySelector('[data-ec-part="reports"]'); assert.match(rsec.textContent, /9:00 الصبح/);
  rsec.querySelector('[data-ec-rnow]').click(); await tick(); await tick();
  assert.deepEqual(JSON.parse(JSON.stringify(invokes.filter(i => i[1] === 'ec-gmail').pop()[2])), { action: 'report_now' });
  box = d.querySelector('[data-expenses-claims]'); rsec = box.querySelector('[data-ec-part="reports"]');
  rsec.querySelector('[data-ec-rtoggle]').click(); await tick(); await tick(); assert.equal(rset.enabled, false);
  box = d.querySelector('[data-expenses-claims]'); rsec = box.querySelector('[data-ec-part="reports"]'); assert.match(rsec.querySelector('[data-ec-rtoggle]').textContent, /شغّل التقرير/);
  const hs = rsec.querySelector('[data-ec-rhour]'); hs.value = '7'; hs.onchange(); await tick(); await tick(); assert.equal(rset.hour, 7);
  box = d.querySelector('[data-expenses-claims]'); box.querySelector('[data-ec-report="rp1"]').click(); await tick(); await tick();
  let rm = modal(); assert.match(rm.textContent, /فاتورة CliniDo 900001/); assert.ok(rm.querySelector('a[href="https://mail.google.com/r1"]')); assert.ok(!/محتاجة رد أو قرار منك/.test(rm.textContent), 'empty sections hidden');
  await x();
  await w.SSMPDExpensesClaims.openReport('rp1'); await tick(); assert.match(modal().textContent, /التقرير اليومي — \u200E2026-12-01/); await x();

  // ---- back from Google to the dashboard page: the signed-in owner hands the code to ec-gmail 'finish' and the address is cleaned
  w.history.replaceState(null, '', '/?state=n-1&code=c-1&scope=' + encodeURIComponent('https://www.googleapis.com/auth/gmail.readonly'));
  w.SSMPDAuth = w.SSMPDAuth || {}; w.SSMPDAuth.currentAdmin = w.SSMPDAuth.currentAdmin || { role: 'super_admin', roles: ['super_admin'] };
  w.eval(fs.readFileSync('assets/js/finance/finance-expenses-claims.js', 'utf8')); await tick(); await tick(); await tick();
  assert.deepEqual(JSON.parse(JSON.stringify(invokes.filter(i => i[1] === 'ec-gmail').pop()[2])), { action: 'finish', code: 'c-1', state: 'n-1', redirect_uri: 'https://x.test/' });
  assert.equal(w.location.search, '', 'the code is removed from the address');

  // ---- wiring: listed only for the two roles, loads before finance-cash, cache stamps, help article
  const fc = fs.readFileSync('assets/js/finance/finance-cash.js', 'utf8');
  assert.match(fc, /'month-end','expenses-claims','doctors'/); assert.match(fc, /SSMPDExpensesClaims\.allowed\(\)\?\[\['expenses-claims','مصروفات ومطالبات'\]\]/);
  assert.match(fs.readFileSync('assets/js/finance/accounting-shell.js', 'utf8'), /\['expenses-claims','مصروفات ومطالبات'\]/);
  const html = fs.readFileSync('index.html', 'utf8');
  assert.ok(html.indexOf('finance-expenses-claims.js?v=') > 0 && html.indexOf('finance-expenses-claims.js') < html.indexOf('finance-cash.js?v='));
  assert.ok(html.indexOf('finance-expenses-claims.css?v=') > 0);
  assert.match(fs.readFileSync('assets/js/dashboard-help-data.js', 'utf8'), /"id": "expenses-claims-424"/);
  console.log('PASS expenses & claims: FM asks (pay Mohamed, batch, claim green), SA approves / rejects (never own), audit window buttons, ✕, search, Excel, roles hidden.');
})().catch(e => { console.error(e); process.exitCode = 1; });
