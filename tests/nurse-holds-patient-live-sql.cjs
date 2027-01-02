// ci:fast
// The live dry-run of the nurse hold carries the migration and the rollback word for word, is one transaction, and keeps nothing.
const assert=require('node:assert/strict'),fs=require('fs'),{mig,rollback}=require('./helpers/patient-safety-db.cjs');
const s=fs.readFileSync('tests/nurse-holds-patient-live-rollback.sql','utf8'),cut=(x,w)=>x.slice(x.indexOf('-- >>> '+w),x.indexOf('-- <<< '+w)),M='nurse_holds_patient';
assert(cut(mig(M),'body').length>9000&&s.includes(cut(mig(M),'body')),'migration body differs');assert(s.includes(cut(rollback(M),'rollback')),'rollback body differs');
assert.equal(s.match(/^begin;$/gm).length,1);assert.match(s,/\nrollback;\s*$/);assert.doesNotMatch(s,/^commit;/m);assert.doesNotMatch(s,/set_config\('session_replication_role/);
console.log('PASS nurse hold live dry-run: same bodies, one transaction, rolled back');
