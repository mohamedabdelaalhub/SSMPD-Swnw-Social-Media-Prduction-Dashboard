// ci:fast
// Speed checklist item 12 (owner 2026-12-16): on every open the signed-in user's row was completed by three reads ONE AFTER ANOTHER
// (extra roles → inventory_my_access → inventory_supply_my_access) before any screen could start. Covers assets/js/auth.js
// (_attachRoles): the two inventory checks now start side by side with the roles read. This test pins that the RESULT is exactly
// the same as before — roles, extra roles, module permissions, inventory_assigned, inventory_supply_access, including every
// error → false case — and that both checks are already asked while the roles read is still in flight.
const { JSDOM } = require('./helpers/page-jsdom.cjs'), fs = require('node:fs'), assert = require('node:assert/strict');

function boot(opt) {
  const dom = new JSDOM('<main></main>', { url: 'https://x.test/', runScripts: 'outside-only' }), w = dom.window, log = [];
  let releaseRoles; const rolesGate = new Promise(r => releaseRoles = r);
  const ans = (v) => v instanceof Error ? Promise.reject(v) : Promise.resolve(v);
  w.SSMPDDb = {
    client: { rpc: n => { log.push('rpc:' + n); return ans(opt[n]); } },
    listAdminExtraRoles: id => { log.push('extra:' + id); return rolesGate.then(() => { if (opt.extra instanceof Error) throw opt.extra; return opt.extra; }); },
    listModulePermissions: id => { log.push('perms:' + id); return Promise.resolve(opt.perms || []); }
  };
  w.eval(fs.readFileSync('assets/js/auth.js', 'utf8'));
  return { w, log, releaseRoles };
}

(async () => {
  const cases = [
    { name: 'both true, extra role', extra: [{ role: 'reception' }], inventory_my_access: { data: true }, inventory_supply_my_access: { data: true }, want: { roles: ['nurse', 'reception'], inv: true, sup: true } },
    { name: 'false / error object', extra: [], inventory_my_access: { data: false }, inventory_supply_my_access: { error: { message: 'x' } }, want: { roles: ['nurse'], inv: false, sup: false } },
    { name: 'rpc throws', extra: [], inventory_my_access: new Error('net'), inventory_supply_my_access: { data: true }, want: { roles: ['nurse'], inv: false, sup: true } },
    { name: 'extra roles fail', extra: new Error('no table'), inventory_my_access: { data: true }, inventory_supply_my_access: { data: false }, want: { roles: ['nurse'], inv: true, sup: false } },
    { name: 'finance role → module permissions', extra: [{ role: 'accountant' }], perms: [{ module: 'cash' }], inventory_my_access: { data: true }, inventory_supply_my_access: { data: true }, want: { roles: ['nurse', 'accountant'], inv: true, sup: true, perms: 1 } }
  ];
  for (const c of cases) {
    const { w, log, releaseRoles } = boot(c);
    const p = w.SSMPDAuth._attachRoles({ id: 'a1', role: 'nurse' });
    await new Promise(r => setTimeout(r, 20));
    // both inventory checks are asked while the roles read is still waiting (before: only after it)
    assert(log.includes('rpc:inventory_my_access') && log.includes('rpc:inventory_supply_my_access'), c.name + ': both checks started in parallel: ' + log.join(','));
    assert(log.includes('extra:a1'));
    releaseRoles();
    const row = await p;
    assert.deepEqual(JSON.parse(JSON.stringify(row.roles)).sort(), c.want.roles.slice().sort(), c.name + ': roles');
    assert.equal(row.inventory_assigned, c.want.inv, c.name + ': inventory_assigned');
    assert.equal(row.inventory_supply_access, c.want.sup, c.name + ': inventory_supply_access');
    if (c.want.perms) assert.equal(row.module_permissions.length, c.want.perms, c.name + ': module permissions still read for finance roles');
    else assert.equal(row.module_permissions.length, 0, c.name + ': no module permissions');
    assert.equal(log.filter(x => x === 'rpc:inventory_my_access').length, 1, c.name + ': each check asked once');
    w.close();
  }
  // no rpc on the client (very old setups): unchanged, nothing set
  {
    const dom = new JSDOM('<main></main>', { url: 'https://x.test/', runScripts: 'outside-only' }), w = dom.window;
    w.SSMPDDb = { client: {}, listAdminExtraRoles: async () => [] };
    w.eval(fs.readFileSync('assets/js/auth.js', 'utf8'));
    const row = await w.SSMPDAuth._attachRoles({ id: 'a1', role: 'nurse' });
    assert.deepEqual(JSON.parse(JSON.stringify(row.roles)), ['nurse']); assert.equal(row.inventory_assigned, undefined); assert.equal(row.inventory_supply_access, undefined);
    w.close();
  }
  console.log('PASS auth parallel access: the two inventory checks start side by side with the roles read; roles, module permissions and both inventory flags (true / false / error → false) are exactly as before.');
})().catch(e => { console.error(e); process.exit(1); });
