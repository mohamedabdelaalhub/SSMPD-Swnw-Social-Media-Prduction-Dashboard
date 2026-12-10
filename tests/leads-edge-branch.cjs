// ci:fast
// «الليدز لكل فرع» B1b-2 (owner 2026-12-10 «كل فرع لوحده ف الليدز»): the 7 leads Edge functions that read / change / create leads with the
// service role (RLS off) ask the database AS THE CALLER for public.branch_read_ids() / public.write_branch_id():
//   - one lead (leads-attempt, leads-update-status, leads-update-details, leads-complete-missing-data, lead-invoice-upload, leads-create
//     link): another branch's lead → 403 «الليد ده مش متاح لحسابك», nothing written; null scope («كل الفروع») / own branch → goes on;
//     rpc error → 500; duplicate-phone and patient matching only inside the lead's branch; a patient made from a lead gets the lead's branch;
//   - new leads (leads-create, leads-bulk-create): branch_id = write_branch_id(); duplicates / patients / customer-service assignee of that
//     branch only (no admin_branches row = Sono).
// Runs the REAL edge code (TypeScript transpiled) against a recording fake client.
const fs = require('fs'), ts = require('typescript'), assert = require('node:assert/strict');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
function load(name, state) {
  const js = ts.transpileModule(fs.readFileSync(`supabase/functions/${name}/index.ts`, 'utf8'), { compilerOptions: { target: 99, module: 1 } }).outputText;
  let handler = null;
  const result = (table, q) => {
    if (table === 'admins') return { data: q.calls.some(c => c[0] === 'maybeSingle') ? state.caller : state.cs.map(id => ({ id })), error: null };
    if (table === 'admin_extra_roles') return { data: [], error: null };
    if (table === 'admin_branches') return { data: state.adminBranches, error: null };
    if (table === 'leads') { if (q.calls.some(c => c[0] === 'insert' || c[0] === 'update')) return { data: { id: 'new' }, error: null };
      if (q.calls.some(c => c[0] === 'eq' && c[1] === 'id')) return { data: state.lead, error: null };
      return { data: null, error: null, count: 0 }; }
    return { data: null, error: null };
  };
  const mk = table => { const q = { table, calls: [] }; state.queries.push(q); const b = new Proxy({}, { get(_, k) {
    if (k === 'then') return (res, rej) => Promise.resolve(result(table, q)).then(res, rej);
    return (...a) => { q.calls.push([k, ...a]); if (k === 'maybeSingle' || k === 'single') return Promise.resolve(result(table, q)); return b; }; } }); return b; };
  const rpcB = (n, args) => { state.rpcs.push(n); const r = n in state.rpc ? state.rpc[n] : { data: {}, error: null };
    const p = Promise.resolve(r); p.single = () => p; return p; };
  const client = { auth: { getUser: () => Promise.resolve({ data: { user: { id: 'u' } }, error: null }) }, from: mk, rpc: rpcB };
  const req = m => m === 'npm:@supabase/supabase-js@2' ? { createClient: () => client } : {};
  const Deno = { env: { get: k => ({ SUPABASE_URL: 'https://x.test', SUPABASE_SERVICE_ROLE_KEY: 's', SUPABASE_ANON_KEY: 'a' })[k] || '' }, serve: h => { handler = h; } };
  new Function('require', 'exports', 'Deno', js)(req, {}, Deno);
  return handler;
}
const REC = { id: 'rec', role: 'reception', active: true, has_leads_archive_access: false, admin_extra_roles: [] };
async function call(name, { scope = [SONO], write = SONO, lead = { id: 'L', branch_id: SONO, assigned_to: 'rec', current_status: 'missing_data', interested_service: 'checkup' },
  body, form, cs = [], adminBranches = [], rpcErr = false } = {}) {
  const state = { caller: REC, queries: [], rpcs: [], lead, cs, adminBranches,
    rpc: { branch_read_ids: rpcErr ? { data: null, error: { message: 'boom' } } : { data: scope, error: null }, write_branch_id: { data: write, error: null } } };
  const init = form ? { method: 'POST', headers: { Authorization: 'Bearer t' }, body: form } : { method: 'POST', headers: { Authorization: 'Bearer t', 'Content-Type': 'application/json' }, body: JSON.stringify(body) };
  const r = await load(name, state)(new Request('https://x.test/' + name, init));
  let j = null; try { j = await r.json(); } catch {}
  const writes = state.queries.filter(q => q.calls.some(c => ['insert', 'update'].includes(c[0])) || false);
  return { status: r.status, j, state, writes, q: t => state.queries.filter(x => x.table === t) };
}
const eqB = (q, v) => q.calls.some(c => c[0] === 'eq' && c[1] === 'branch_id' && c[2] === v);
const ONE = {
  'leads-attempt': { lead_id: 'L', result: 'answered' },
  'leads-update-status': { lead_id: 'L', current_status: 'interested_undecided' },
  'leads-update-details': { lead_id: 'L', customer_name: 'عميل', phone: '01012345678', source: 'whatsapp' },
  'leads-complete-missing-data': { lead_id: 'L', customer_name: 'عميل اختبار تالت', phone: '01012345678', interested_service: 'checkup' },
};
(async () => {
  for (const [name, body] of Object.entries(ONE)) {
    let x = await call(name, { body, lead: { id: 'L', branch_id: ZM, assigned_to: 'rec', current_status: 'missing_data' } });
    assert.equal(x.status, 403, name + ': another branch → 403'); assert.match(x.j.error, /مش متاح لحسابك/);
    assert.equal(x.writes.length, 0, name + ': nothing written'); assert.ok(!x.state.rpcs.some(n => n.startsWith('rpc_update')), name + ': no update rpc');
    assert(x.q('leads')[0].calls.some(c => c[0] === 'select' && /branch_id/.test(c[1])), name + ': reads the lead branch');
    x = await call(name, { body, rpcErr: true }); assert.equal(x.status, 500, name + ': scope rpc error → 500');
    for (const scope of [null, [SONO]]) { x = await call(name, { body, scope }); assert.notEqual(x.status, 403, name + ': own branch / «كل الفروع» goes on (' + JSON.stringify(x.j) + ')'); assert.notEqual(x.status, 500, name + ' ' + JSON.stringify(x.j)); }
    x = await call(name, { body, scope: [ZM], lead: { id: 'L', branch_id: ZM, assigned_to: 'rec', current_status: 'missing_data', interested_service: 'checkup' } });
    assert.notEqual(x.status, 403, name + ': Zamzam caller, Zamzam lead → goes on');
    if (name === 'leads-update-details' || name === 'leads-complete-missing-data') {
      const dup = x.q('leads').find(q => q.calls.some(c => c[0] === 'eq' && c[1] === 'phone_normalized'));
      assert(dup && eqB(dup, ZM), name + ': duplicate phone only inside the lead branch');
      const pat = x.q('patients')[0]; assert(pat && eqB(pat, ZM), name + ': patient matching only inside the lead branch');
    }
  }
  // lead-invoice-upload: another branch → 403 before any patient / file / invoice work
  const fd = () => { const f = new FormData(); f.set('lead_id', 'L'); f.set('amount', '100'); f.set('department', 'عيادات'); f.set('file', new File([new Uint8Array([1])], 'a.pdf', { type: 'application/pdf' })); return f; };
  let x = await call('lead-invoice-upload', { form: fd(), lead: { id: 'L', branch_id: ZM, current_status: 'service_done' } });
  assert.equal(x.status, 403, 'invoice upload: another branch → 403'); assert.equal(x.q('patients').length + x.q('lead_invoices').length + x.q('patient_files').length, 0, 'invoice upload: nothing touched');
  const src = fs.readFileSync('supabase/functions/lead-invoice-upload/index.ts', 'utf8');
  assert.match(src, /\.eq\("phone_normalized", phoneNormalized\)\n\s+\.eq\("branch_id", lead\.branch_id\);/, 'invoice upload: patient matching inside the lead branch');
  assert.match(src, /created_by: caller\.id,\n\s+branch_id: lead\.branch_id,/, 'invoice upload: a new patient gets the lead branch');
  // leads-create
  const cbody = { customer_name: 'عميل جديد', phone: '01012345678', source: 'whatsapp' };
  x = await call('leads-create', { body: cbody, write: ZM, scope: [ZM], cs: ['cs1', 'cs2'], adminBranches: [{ admin_id: 'cs2', branch_id: ZM }] });
  assert.equal(x.status, 200, 'create: ' + JSON.stringify(x.j));
  const ins = x.q('leads').find(q => q.calls.some(c => c[0] === 'insert')).calls.find(c => c[0] === 'insert')[1];
  assert.equal(ins.branch_id, ZM, 'create: the new lead gets write_branch_id()'); assert.equal(ins.assigned_to, 'cs2', 'create: assignee from the same branch only');
  assert(eqB(x.q('patients')[0], ZM), 'create: patient matching inside the branch');
  assert(x.q('leads').some(q => q.calls.some(c => c[0] === 'eq' && c[1] === 'phone_normalized') && eqB(q, ZM)), 'create: duplicates inside the branch');
  x = await call('leads-create', { body: cbody, cs: ['cs1', 'cs2'], adminBranches: [{ admin_id: 'cs2', branch_id: ZM }] });
  const ins2 = x.q('leads').find(q => q.calls.some(c => c[0] === 'insert')).calls.find(c => c[0] === 'insert')[1];
  assert.equal(ins2.branch_id, SONO); assert.equal(ins2.assigned_to, 'cs1', 'create (Sono): Sono assignee (no branch row = Sono)');
  x = await call('leads-create', { body: { ...cbody, link_to_lead_id: 'L' }, lead: { id: 'L', branch_id: ZM } });
  assert.equal(x.status, 403, 'create: linking to another branch lead → 403'); assert.equal(x.q('lead_attempts').length, 0);
  // leads-bulk-create
  x = await call('leads-bulk-create', { body: { leads: [{ customer_name: 'أ ب', phone: '01012345678' }, { customer_name: 'بدون تليفون' }] }, write: ZM, cs: ['cs1', 'cs2'], adminBranches: [{ admin_id: 'cs2', branch_id: ZM }] });
  assert.equal(x.status, 200, 'bulk: ' + JSON.stringify(x.j));
  const bins = x.q('leads').filter(q => q.calls.some(c => c[0] === 'insert')).map(q => q.calls.find(c => c[0] === 'insert')[1]);
  assert.equal(bins.length, 2); assert(bins.every(r => r.branch_id === ZM && r.assigned_to === 'cs2'), 'bulk: every new lead (also «ناقص بيانات») in the write branch, branch assignee');
  x = await call('leads-bulk-create', { body: { leads: [{ customer_name: 'أ ب', phone: '01012345678' }] }, write: null });
  assert.equal(x.status, 500, 'bulk: no write branch → refused'); assert.equal(x.q('leads').filter(q => q.calls.some(c => c[0] === 'insert')).length, 0);
  console.log('leads-edge-branch: OK');
})().catch(e => { console.error(e); process.exit(1); });
