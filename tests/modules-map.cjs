// ci:fast
// docs/MODULES-MAP.md — step 0 of the modules-folders plan (owner 2026-12-04: «موافق» on the map only, nothing moves).
// Checks the classifier in scripts/modules-map.mjs: fixed examples land in the right module, every current
// assets/js file gets exactly one module, and nothing is lost (the map's total equals the files on disk).
const fs = require('fs'), path = require('path'), assert = require('assert');
const root = path.join(__dirname, '..');
(async () => {
  const { MODULES, moduleOf, buildMap } = await import(path.join(root, 'scripts', 'modules-map.mjs'));
  const expect = {
    'inventory-workspace.js': 'inventory', 'render-inventory.js': 'inventory',
    'leads-revenue.js': 'leads', 'contracting-partnerships.js': 'contracts', 'today-operations.js': 'today',
    'finance-cash.js': 'finance', 'treasury-accordion.js': 'finance', 'render-accounting.js': 'finance',
    'reception-workspace.js': 'reception', 'patient-invoice-print.js': 'reception', 'arrival-collect.js': 'reception',
    'hr-payroll-workspace.js': 'hr', 'patient360.js': 'patients', 'nursing-home.js': 'patients',
    'render-production.js': 'content', 'design-studio.js': 'content', 'business-intelligence.js': 'management',
    'app.js': 'shared', 'publication-text.js': 'shared', 'nutrition-view.js': 'shared', 'db.js': 'shared', 'auth.js': 'shared', 'roles.js': 'shared', 'dashboard-help-data.js': 'shared',
  };
  for (const [f, m] of Object.entries(expect)) assert.strictEqual(moduleOf(f), m, f);
  const rel = fs.readdirSync(path.join(root, 'assets', 'js'), { recursive: true }).filter(f => f.endsWith('.js'));
  const files = rel.map(r => r.split('/').pop());
  // A file inside a module folder must belong to that module, and once a module has its folder every file of that
  // module lives in it (a new file is created there — docs/MODULES-MAP.md «من النهارده»).
  const folders = new Set(rel.filter(r => r.includes('/')).map(r => r.split('/')[0]));
  for (const r of rel) {
    const [dir, base] = r.includes('/') ? r.split('/') : ['', r];
    if (dir) assert.strictEqual(moduleOf(base), dir, r + ' is in the ' + dir + '/ folder but its name says module ' + moduleOf(base));
    else assert.ok(!folders.has(moduleOf(r)), 'assets/js/' + r + ' belongs to module «' + moduleOf(r) + '», whose folder exists: create/move it in assets/js/' + moduleOf(r) + '/');
  }
  const map = buildMap(files);
  const listed = [...map.values()].flat();
  assert.strictEqual(listed.length, files.length, 'every file appears once');
  assert.strictEqual(new Set(listed).size, files.length, 'no file in two modules');
  assert.strictEqual(map.size, MODULES.length + 1);
  console.log('modules-map: OK (' + files.length + ' files, ' + map.size + ' groups)');
})().catch(e => { console.error(e); process.exit(1); });
