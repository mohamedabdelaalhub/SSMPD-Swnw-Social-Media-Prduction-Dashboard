// ci:fast
// Static guard for 20261205370000_center_nurse_provider_guard.sql (owner 2026-12-04 «موافق، لكن عايز الممرض اللي يشتغل علي الحالة يبقي معروف»).
// The real behaviour is proven on live by tests/center-nurse-provider-guard-live-rollback.sql (ROLLBACK, real reception account, 9 checks).
const assert = require('assert'), fs = require('fs'), path = require('path');
const read = (f) => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const m = read('supabase/migrations/20261205370000_center_nurse_provider_guard.sql'), r = read('supabase/rollbacks/20261205370000_center_nurse_provider_guard.rollback.sql');
const live = read('tests/center-nurse-provider-guard-live-rollback.sql'), perf = read('supabase/migrations/20261202110000_nurse_performer.sql');
assert.match(m, /<> 'f6904f4fc78076b6d7a2de380d325b64'/, 'guards the live command body'); assert.match(r, /'f6904f4fc78076b6d7a2de380d325b64'/, 'rollback checks it is back');
assert.match(m, /rename to command_before_center_nurse/); assert.match(m, /set schema clinic_reception/);
assert.match(m, /\(s\.nursing/, 'nursing services'); assert.match(m, /o\.status = 'ordered'/, 'only orders about to run');
assert.match(m, /a\.performer_mode = 'nurse_alone'/, 'home booking allowed'); assert.match(m, /snapshot->>'code' = 'NUR-F61284'/, 'home visit fee allowed');
assert.match(m, /coalesce\(p_provider, \(select provider_id/, 'checks the provider the call will use');
assert.match(m, /using hint = 'center_nurse_provider'/); assert.match(m, /p_action in \('execute', 'execute_many'\)/);
assert.ok(!/performed_by/.test(m.replace(/--[^\n]*/g, '')), 'performer rules untouched'); assert.match(perf, /performer_required/, '«مين نفّذ» stays required (20261202110000)');
assert.match(live, /\nrollback;\s*$/); assert.match(live, /count\(\*\) = 10/); assert.match(m, /c\.reference like 'تمريض منزلي%'/, 'any service paid from her home contract is blocked in the centre');
assert.ok(live.includes(m.split('\nbegin;')[1].split('\ncommit;')[0].trim().slice(0, 400)), 'live test carries the migration body');
console.log('PASS center nurse provider guard (static): md5 + rename-wrap, nursing + ordered only, home booking / NUR-F61284 allowed, provider used by the call, hint, performer rule untouched, live test in sync');
