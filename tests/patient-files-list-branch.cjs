// ci:fast
// «أرشيف المرضى لكل فرع» A7 (owner 2026-12-10): supabase/functions/patient-files-list reads with the service role, so it must filter by the
// caller's patient branches (public.patient_branch_ids(), migration 20261210410000), asked AS THE CALLER:
//   - list / search: .in('branch_id', scope); stats: patients + files counted inside the scope; one patient of another branch → 404;
//   - scope [] (the financial manager) → 403; scope null (an owner with «كل الفروع») → no filter (today's behaviour); rpc error → 500 (fails closed).
const fs = require('fs'), vm = require('vm'), assert = require('node:assert/strict'), { stripTypeScriptTypes } = require('node:module'), { webcrypto } = require('node:crypto');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
(async () => {
  let handler, scopeResult, calls;
  const caller = { id: 'rec', role: 'reception', active: true, has_archive_access: true, has_archive_review_access: false, has_archive_view_only: false, has_archive_reception_access: false, admin_extra_roles: [] };
  const patients = { p1: { id: 'p1', patient_code: 'P-2026-000001', branch_id: SONO }, z1: { id: 'z1', patient_code: 'ZM-P-2026-000001', branch_id: ZM } };
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: 'u' } } }) },
    rpc: async name => { calls.push('rpc:' + name); return scopeResult; },
    from: table => {
      const st = { table, filters: [] }; calls.push(st);
      const q = { select: () => q, eq: (c, v) => { st.filters.push(['eq', c, v]); return q; }, in: (c, v) => { st.filters.push(['in', c, v]); return q; }, or: () => q, gte: () => q, lte: () => q, order: () => q, limit: () => q,
        range: async () => ({ data: [], count: 0 }), insert: async () => ({ error: null }),
        maybeSingle: async () => ({ data: table === 'admins' ? caller : table === 'patients' ? patients[(st.filters.find(f => f[1] === 'id') || [])[2]] || null : null }),
        then: (ok, no) => Promise.resolve({ data: [], count: 0 }).then(ok, no) };
      return q;
    },
  };
  const c = { Deno: { env: { get: () => 'https://example.invalid' }, serve: f => handler = f }, createClient: () => client, Response, Request, URL, crypto: webcrypto, console };
  vm.createContext(c); vm.runInContext(stripTypeScriptTypes(fs.readFileSync('supabase/functions/patient-files-list/index.ts', 'utf8').replace(/^import .*\n/gm, '')), c);
  const run = async qs => { calls = []; return handler(new Request('https://example.invalid/?' + qs, { method: 'GET', headers: { Authorization: 'Bearer x' } })); };
  const ins = () => calls.filter(x => typeof x === 'object' && x.filters.some(f => f[0] === 'in'));
  // reception (Sono only)
  scopeResult = { data: [SONO], error: null };
  let r = await run('page=1'); assert.equal(r.status, 200);
  assert(calls.includes('rpc:patient_branch_ids'), 'asks the database for the scope');
  assert.deepEqual(ins().find(x => x.table === 'patients').filters.find(f => f[0] === 'in'), ['in', 'branch_id', [SONO]], 'list filtered by branch');
  r = await run('search=010'); assert.equal(r.status, 200); assert(ins().some(x => x.table === 'patients'), 'search filtered too');
  r = await run('stats=1'); assert.equal(r.status, 200); assert.equal(ins().filter(x => x.table === 'patients').length, 2, 'stats: patient counts in scope');
  assert.equal(ins().filter(x => x.table === 'patient_files').length, 3, 'stats: file counts in scope (through the patient)');
  r = await run('patient_id=p1'); assert.equal(r.status, 200, 'own-branch patient opens');
  r = await run('patient_id=z1'); assert.equal(r.status, 404, 'another branch\'s patient is «not found»');
  // owner «كل الفروع»
  scopeResult = { data: null, error: null };
  r = await run('page=1'); assert.equal(r.status, 200); assert.equal(ins().length, 0, 'no branch limit → no filter (unchanged)');
  r = await run('patient_id=z1'); assert.equal(r.status, 200);
  // the financial manager / no branch
  scopeResult = { data: [], error: null };
  r = await run('page=1'); assert.equal(r.status, 403, 'empty scope → no archive');
  // fails closed
  scopeResult = { data: null, error: { message: 'boom' } };
  r = await run('page=1'); assert.equal(r.status, 500, 'rpc error → refused');
  console.log('patient-files-list-branch: OK');
})().catch(e => { console.error(e); process.exit(1); });
