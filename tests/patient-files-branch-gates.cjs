// ci:fast
// «أرشيف المرضى لكل فرع» A5b (owner 2026-12-10): the staff patient-file Edge functions run with the service role (RLS off), so each one
// asks the database AS THE CALLER whether the patient is in their branch scope (public.patient_in_scope, live since 20261210410000):
//   - patient-files-download / -delete / -review / -upload: a patient of another branch → 404 (same answer as «not found»); rpc error → 500;
//     in scope → goes on as before;
//   - patients-create: the new patient gets the caller's branch (patient_branch_ids()[0]); the «same phone» check looks only inside that
//     scope; an empty scope (the financial manager) → 403.
const fs = require('fs'), vm = require('vm'), assert = require('node:assert/strict'), { stripTypeScriptTypes } = require('node:module'), { webcrypto } = require('node:crypto');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
function load(name, state) {
  let handler;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: 'u' } } }) },
    rpc: async (n, a) => { state.rpc.push(n); return state.rpcResult(n, a); },
    from: table => {
      const st = { table, filters: [] }; state.queries.push(st);
      const q = { select: () => q, eq: (c, v) => { st.filters.push(['eq', c, v]); return q; }, in: (c, v) => { st.filters.push(['in', c, v]); return q; }, order: () => q, limit: () => q, range: async () => ({ data: [], count: 0 }),
        update: () => q, delete: () => q, single: async () => ({ data: { id: 'file', review_status: 'approved' } }),
        insert: v => { st.insert = v; const r = { select: () => r, single: async () => ({ data: { id: 'new', patient_code: 'P-1', ...v }, error: null }), then: (ok, no) => Promise.resolve({ error: null }).then(ok, no) }; return r; },
        maybeSingle: async () => ({ data: table === 'admins' ? state.caller : table === 'patient_files' ? { id: 'file', patient_id: 'z1', drive_file_id: 'd', review_status: 'pending', category: 'other' } : table === 'patients' ? { id: 'z1', patient_code: 'ZM-P-2026-000001' } : null }),
        then: (ok, no) => Promise.resolve({ data: [], error: null }).then(ok, no) };
      return q;
    },
  };
  const c = { Deno: { env: { get: k => k === 'GOOGLE_SERVICE_ACCOUNT_JSON' ? '{}' : 'https://example.invalid' }, serve: f => handler = f }, createClient: () => client, Response, Request, URL, FormData, File, Blob, crypto: webcrypto, Uint8Array, console, fetch: async () => { throw Error('no network'); } };
  vm.createContext(c); vm.runInContext(stripTypeScriptTypes(fs.readFileSync('supabase/functions/' + name + '/index.ts', 'utf8').replace(/^import .*\n/gm, '')), c);
  return handler;
}
const caller = { id: 'rec', role: 'super_admin', active: true, has_archive_access: true, has_archive_review_access: true, has_archive_view_only: false, has_archive_reception_access: false, admin_extra_roles: [] };
(async () => {
  for (const name of ['patient-files-download', 'patient-files-delete', 'patient-files-review', 'patient-files-upload']) {
    for (const inScope of [false, true, 'error']) {
      const state = { rpc: [], queries: [], caller, rpcResult: n => inScope === 'error' ? { data: null, error: { message: 'boom' } } : { data: n === 'patient_in_scope' ? inScope : null, error: null } };
      const h = load(name, state);
      let req;
      if (name === 'patient-files-download') req = new Request('https://example.invalid/?file_id=file', { method: 'GET', headers: { Authorization: 'Bearer x' } });
      else if (name === 'patient-files-upload') { const fd = new FormData(); fd.set('patient_id', 'z1'); fd.set('category', 'id_document'); fd.set('file', new File(['x'], 'a.pdf', { type: 'application/pdf' })); req = new Request('https://example.invalid/', { method: 'POST', headers: { Authorization: 'Bearer x' }, body: fd }); }
      else req = new Request('https://example.invalid/', { method: 'POST', headers: { Authorization: 'Bearer x', 'Content-Type': 'application/json' }, body: JSON.stringify({ file_id: 'file', decision: 'approve' }) });
      const r = await h(req);
      assert(state.rpc.includes('patient_in_scope'), name + ': asks patient_in_scope');
      if (inScope === false) assert.equal(r.status, 404, name + ': another branch → 404');
      else if (inScope === 'error') assert.equal(r.status, 500, name + ': rpc error → 500 (fails closed)');
      else assert.notEqual(r.status, 404, name + ': in scope → goes on (' + r.status + ')');
    }
  }
  // patients-create
  const body = { full_name: 'مريض تجريبي', phone: '01099990000', age: 30, phone_owner: 'self' };
  for (const [scope, expectBranch] of [[[ZM], ZM], [[SONO], SONO], [null, undefined]]) {
    const state = { rpc: [], queries: [], caller, rpcResult: n => ({ data: n === 'patient_branch_ids' ? scope : null, error: null }) };
    const h = load('patients-create', state);
    const r = await h(new Request('https://example.invalid/', { method: 'POST', headers: { Authorization: 'Bearer x', 'Content-Type': 'application/json' }, body: JSON.stringify(body) }));
    const ins = state.queries.find(q => q.table === 'patients' && q.insert);
    assert(ins, 'patients-create inserted (status ' + r.status + ')');
    assert.equal(ins.insert.branch_id, expectBranch, 'patients-create: branch ' + JSON.stringify(scope));
  }
  {
    const state = { rpc: [], queries: [], caller, rpcResult: n => ({ data: n === 'patient_branch_ids' ? [ZM] : null, error: null }) };
    const h = load('patients-create', state);
    await h(new Request('https://example.invalid/', { method: 'POST', headers: { Authorization: 'Bearer x', 'Content-Type': 'application/json' }, body: JSON.stringify({ ...body, phone_owner: '' }) }));
    const peers = state.queries.find(q => q.table === 'patients' && q.filters.some(f => f[1] === 'phone_normalized'));
    assert.deepEqual(peers.filters.find(f => f[0] === 'in'), ['in', 'branch_id', [ZM]], 'same-phone check only inside the branch');
  }
  {
    const state = { rpc: [], queries: [], caller, rpcResult: n => ({ data: n === 'patient_branch_ids' ? [] : null, error: null }) };
    const r = await load('patients-create', state)(new Request('https://example.invalid/', { method: 'POST', headers: { Authorization: 'Bearer x', 'Content-Type': 'application/json' }, body: JSON.stringify(body) }));
    assert.equal(r.status, 403, 'empty scope → no archive');
  }
  console.log('patient-files-branch-gates: OK');
})().catch(e => { console.error(e); process.exit(1); });
