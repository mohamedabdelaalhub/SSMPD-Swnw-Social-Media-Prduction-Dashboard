// ci:fast
// «فصل الأرقام المالية» PR1: the REAL leads-list edge code (TypeScript transpiled) against a fake Supabase client.
//   stats=1: GM / super / financial manager / accountant (primary or extra role) get total_income + income totals;
//            an archive-grant page manager gets the counts only (money_hidden, no total_income, no «total» in the rows);
//            the financial manager / accountant reach the stats but still not the leads list itself; plain customer service
//            is refused the stats as before.
//   lead-invoice-upload: the stored amount is echoed back only to money roles (+ reception).
const fs = require('fs'), ts = require('typescript'), assert = require('node:assert/strict');
function load(name, state) {
  const src = fs.readFileSync('supabase/functions/' + name + '/index.ts', 'utf8');
  const ast = ts.createSourceFile(name, src, ts.ScriptTarget.ES2022, true, ts.ScriptKind.TS);
  assert.equal(ast.parseDiagnostics.length, 0, name + ' parses');
  const js = ts.transpileModule(src, { compilerOptions: { target: 99, module: 1 } }).outputText;
  let handler = null;
  const fakeClient = () => {
    const mk = (table) => {
      const q = { table, calls: [] };
      const b = new Proxy({}, { get(_, k) {
        if (k === 'then') return (res, rej) => Promise.resolve(answer(q)).then(res, rej);
        return (...a) => { q.calls.push([k, ...a]); if (k === 'maybeSingle' || k === 'single') return Promise.resolve(answer(q, true)); return b; };
      } });
      state.queries.push(q); return b;
    };
    return { auth: { getUser: () => Promise.resolve({ data: { user: { id: 'user-' + state.caller.id } }, error: null }) }, from: mk,
      rpc: () => Promise.resolve({ data: null, error: null }) };
  };
  function answer(q, single) {
    if (q.table === 'admins') {
      if (single) return { data: state.caller, error: null };
      return { data: [{ id: 'a1', name: 'منى' }], error: null };
    }
    if (q.table === 'leads') {
      if (q.calls.some((c) => c.some((x) => x && x.count === 'exact'))) return { data: null, error: null, count: 5 };
      return { data: [{ current_status: 'booked', acquisition_type: 'ad' }, { current_status: 'new', acquisition_type: 'organic' }], error: null };
    }
    if (q.table === 'lead_invoices') return { data: [{ amount: 500, lead: { booked_by: 'a1', requested_department: 'جلدية' } }, { amount: 250, lead: { booked_by: 'a1', requested_department: 'أسنان' } }], error: null };
    return { data: single ? null : [], error: null, count: 0 };
  }
  const req = (m) => { if (m === 'npm:@supabase/supabase-js@2') return { createClient: () => fakeClient() }; return {}; };
  const Deno = { env: { get: (k) => ({ SUPABASE_URL: 'https://x.test', SUPABASE_SERVICE_ROLE_KEY: 's', SUPABASE_ANON_KEY: 'a' })[k] || '' }, serve: (h) => { handler = h; } };
  new Function('require', 'exports', 'Deno', js)(req, {}, Deno);
  return handler;
}
const who = (id, role, extra, grant) => ({ id, role, active: true, has_leads_archive_access: !!grant, admin_extra_roles: (extra || []).map((r) => ({ role: r })) });
async function call(caller, qs) {
  const state = { caller, queries: [] }; const h = load('leads-list', state);
  const r = await h(new Request('https://x.test/functions/v1/leads-list' + (qs || ''), { method: 'GET', headers: { Authorization: 'Bearer t' } }));
  return { status: r.status, body: await r.json().catch(() => null) };
}
(async () => {
  const money = [who('gm', 'general_manager'), who('sa', 'super_admin'), who('fm', 'financial_manager'), who('acc', 'accountant'), who('n1', 'nursing', ['accountant'])];
  for (const c of money) {
    const r = await call(c, '?stats=1');
    assert.equal(r.status, 200, c.id + ' stats: ' + JSON.stringify(r.body));
    assert.equal(r.body.total_income, 750, c.id + ' total_income');
    assert.equal(r.body.income_by_employee[0].total, 750); assert.equal(r.body.income_by_department.length, 2);
    assert.ok(r.body.income_by_department.every((d) => typeof d.total === 'number'), c.id + ' department totals');
    assert.ok(!r.body.money_hidden);
  }
  // archive-grant page manager: counts only
  const pm = await call(who('pm', 'page_manager', [], true), '?stats=1');
  assert.equal(pm.status, 200);
  assert.equal(pm.body.money_hidden, true); assert.ok(!('total_income' in pm.body), 'no total_income');
  assert.equal(pm.body.invoices_count, 2, 'invoice count kept');
  assert.deepEqual(pm.body.income_by_employee, [{ employee_id: 'a1', employee_name: 'منى', invoices_count: 2 }], 'employee rows without total');
  assert.ok(pm.body.income_by_department.every((d) => !('total' in d) && d.invoices_count === 1), 'department rows without total');
  assert.equal(pm.body.open, 5); assert.ok(pm.body.by_status && pm.body.by_acquisition_type, 'counts kept');
  assert.ok(!/750|500|250/.test(JSON.stringify(pm.body)), 'no amount anywhere in the grant holder answer');
  // an archive-grant holder with an extra finance role keeps the money
  assert.equal((await call(who('pm2', 'page_manager', ['financial_manager'], true), '?stats=1')).body.total_income, 750);
  // FM / accountant: stats only, not the leads list
  assert.equal((await call(who('acc', 'accountant'))).status, 403, 'accountant: leads list still refused');
  assert.equal((await call(who('fm', 'financial_manager'))).status, 403, 'FM: leads list still refused');
  // plain customer service / reception: stats refused as before; their own leads list unchanged
  assert.equal((await call(who('cs', 'customer_service'), '?stats=1')).status, 403, 'CS stats refused as before');
  assert.equal((await call(who('rec', 'reception'), '?stats=1')).status, 403, 'reception stats refused as before');
  assert.equal((await call(who('cs', 'customer_service'))).status, 200, 'CS list kept');
  assert.equal((await call(who('nurse', 'nursing'), '?stats=1')).status, 403, 'nurse refused');

  // lead-invoice-upload: amount echoed only to money roles + reception
  const up = fs.readFileSync('supabase/functions/lead-invoice-upload/index.ts', 'utf8');
  assert.equal(ts.createSourceFile('u', up, ts.ScriptTarget.ES2022, true, ts.ScriptKind.TS).parseDiagnostics.length, 0, 'lead-invoice-upload parses');
  assert.match(up, /const showAmount = roleIn\(caller, \["super_admin", "general_manager", "financial_manager", "accountant", "reception"\]\);/);
  assert.match(up, /invoice: showAmount \? invoice : invoiceNoAmount/);
  assert.equal((up.match(/return json\(\{ invoice/g) || []).length, 1, 'the only success answer is the stripped one');
  console.log('PASS money scope leads (real leads-list edge code): income totals for GM / super / FM / accountant (+ extra finance role); counts only for an archive-grant page manager; FM / accountant stats only; CS / reception / nurse stats refused as before; lead-invoice-upload echoes the amount only to money roles.');
})().catch((e) => { console.error(e); process.exit(1); });
