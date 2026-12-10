// ci:fast
// «الليدز لكل فرع» B1 (owner 2026-12-10): supabase/functions/leads-list reads with the service role (RLS off), so it asks the database AS THE
// CALLER for public.branch_read_ids() (migration 20261210460000) and filters every leads query by it: the list, the «missing data» list, the
// stats counters and the invoices (through the lead). null (an owner with «كل الفروع») → no filter (unchanged); an rpc error → 500.
// Runs the REAL edge code (TypeScript transpiled) against a recording fake client.
const fs = require('fs'), ts = require('typescript'), assert = require('node:assert/strict');
const SONO = '00000000-0000-4000-8000-000000000002';
function load(state) {
  const js = ts.transpileModule(fs.readFileSync('supabase/functions/leads-list/index.ts', 'utf8'), { compilerOptions: { target: 99, module: 1 } }).outputText;
  let handler = null;
  const mk = table => { const q = { table, calls: [] }; const b = new Proxy({}, { get(_, k) {
    if (k === 'then') return (res, rej) => Promise.resolve(table === 'admins' ? { data: [state.caller], error: null } : { data: [], error: null, count: 0 }).then(res, rej);
    return (...a) => { q.calls.push([k, ...a]); if (k === 'maybeSingle' || k === 'single') return Promise.resolve({ data: table === 'admins' ? state.caller : null, error: null }); return b; }; } }); state.queries.push(q); return b; };
  const client = { auth: { getUser: () => Promise.resolve({ data: { user: { id: 'u' } }, error: null }) }, from: mk,
    rpc: n => { state.rpcs.push(n); return Promise.resolve(state.scope); } };
  const req = m => m === 'npm:@supabase/supabase-js@2' ? { createClient: () => client } : {};
  const Deno = { env: { get: k => ({ SUPABASE_URL: 'https://x.test', SUPABASE_SERVICE_ROLE_KEY: 's', SUPABASE_ANON_KEY: 'a' })[k] || '' }, serve: h => { handler = h; } };
  new Function('require', 'exports', 'Deno', js)(req, {}, Deno);
  return handler;
}
const REC = { id: 'rec', role: 'reception', active: true, has_leads_archive_access: true, admin_extra_roles: [] };
async function run(scope, qs) {
  const state = { caller: REC, queries: [], rpcs: [], scope };
  const r = await load(state)(new Request('https://x.test/leads-list?' + qs, { method: 'GET', headers: { Authorization: 'Bearer t' } }));
  return { r, state, leadQs: state.queries.filter(q => q.table === 'leads'), inv: state.queries.filter(q => q.table === 'lead_invoices') };
}
const hasIn = (q, col) => q.calls.some(c => c[0] === 'in' && c[1] === col && JSON.stringify(c[2]) === JSON.stringify([SONO]));
(async () => {
  let x = await run({ data: [SONO], error: null }, 'page=1');
  assert.equal(x.r.status, 200); assert(x.state.rpcs.includes('branch_read_ids'), 'asks the scope');
  assert(x.leadQs.length >= 1 && x.leadQs.every(q => hasIn(q, 'branch_id')), 'list: every leads query filtered by branch');
  x = await run({ data: [SONO], error: null }, 'missing_basic=1');
  assert(x.leadQs.length >= 1 && x.leadQs.every(q => hasIn(q, 'branch_id')), 'missing-data list filtered');
  x = await run({ data: [SONO], error: null }, 'stats=1');
  assert.equal(x.r.status, 200);
  assert(x.leadQs.length >= 4 && x.leadQs.every(q => hasIn(q, 'branch_id')), 'stats: every counter filtered (' + x.leadQs.length + ')');
  assert(x.inv.length === 1 && hasIn(x.inv[0], 'lead.branch_id'), 'stats: invoices through the lead');
  x = await run({ data: null, error: null }, 'page=1');
  assert(x.leadQs.every(q => !q.calls.some(c => c[0] === 'in' && c[1] === 'branch_id')), 'no limit → no filter (unchanged)');
  x = await run({ data: null, error: { message: 'boom' } }, 'page=1');
  assert.equal(x.r.status, 500, 'rpc error → refused');
  console.log('leads-list-branch-edge: OK');
})().catch(e => { console.error(e); process.exit(1); });
