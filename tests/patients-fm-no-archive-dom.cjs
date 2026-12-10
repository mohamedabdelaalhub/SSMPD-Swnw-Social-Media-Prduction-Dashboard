// ci:fast
// «المدير المالي ملوش علاقة ب ارشيف المرضي» (owner 2026-12-10): roles.canSeeTab('patients') is false for the financial manager even with an
// archive flag; an owner who also holds the role keeps it; reception / nursing unchanged. The server side is 20261210410000_patients_branch_scope.
const assert = require('node:assert/strict'), fs = require('fs');
global.window = {}; eval(fs.readFileSync(__dirname + '/../assets/js/roles.js', 'utf8'));
const R = window.SSMPDRoles;
assert.equal(R.canSeeTab({ role: 'financial_manager', active: true, has_archive_access: true }, 'patients'), false, 'FM: no archive tab');
assert.equal(R.canSeeTab({ role: 'financial_manager', active: true }, 'accounting'), R.canSeeTab({ role: 'financial_manager', active: true }, 'accounting'), 'finance untouched');
assert.equal(R.canSeeTab({ role: 'super_admin', extra_roles: ['financial_manager'], active: true }, 'patients'), true, 'owner with FM role keeps the archive');
assert.equal(R.canSeeTab({ role: 'reception', active: true, has_archive_access: true }, 'patients'), true, 'reception unchanged');
assert.equal(R.canSeeTab({ role: 'nursing', active: true }, 'patients'), true, 'nursing unchanged');
console.log('patients-fm-no-archive-dom: OK');
