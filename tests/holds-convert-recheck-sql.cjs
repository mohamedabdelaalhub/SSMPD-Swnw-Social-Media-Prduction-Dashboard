// ci:fast
// 20261216110000 SECURITY (iii): «فلوس قبل الخدمة» convert re-checks the holds after its lock. Runs the WHOLE scenario of
// tests/pre-service-holds-sql.cjs (real reception ↔ finance bridge on PGlite: take, return, shift guards, convert after «إنهاء الزيارة»,
// rest hold, replay, handover, aging) with the patch applied right after 20261214180000, so every existing expectation must still hold on the
// patched body. On top: the patch lands exactly once right after the lock line and filters status + holder, a second run is refused, nothing
// else in the body changes, grants stay revoked, and the rollback restores the saved body exactly; the live dry-run body is the migration body.
// (The concurrent interleaving itself cannot run on PGlite — one connection; the re-check is what closes it.)
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const ROOT = path.resolve(__dirname, '..');
const MIG = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261216110000_holds_convert_recheck.sql'), 'utf8');
// the live dry-run carries the migration body verbatim (minus begin / commit)
{ const L = fs.readFileSync(path.join(__dirname, 'holds-convert-recheck-live-rollback.sql'), 'utf8');
  const i = L.indexOf('<<<\n', L.indexOf('-- >>> BEGIN migration body')) + 4, j = L.indexOf('\n-- >>> END migration body <<<');
  assert(i > 3 && j > i, 'live markers');
  assert.equal(L.slice(i, j), MIG.split('\n').filter(l => l !== 'begin;' && l !== 'commit;').join('\n').replace(/\n+$/, ''), 'live body = migration');
  assert.match(L, /\nrollback;\s*$/, 'live test ends in rollback'); }
// the anchor is in the #1442 body exactly once, and the later in-place patch (20261215140000 f4) does not touch that line
{ const base = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261214180000_pre_service_holds.sql'), 'utf8');
  const anchor = '    perform 1 from clinic_reception.pre_service_holds where id = any(v_ids) for update;\n';
  assert.equal(base.split(anchor).length - 1, 1, 'anchor once in 20261214180000');
  assert(MIG.includes(anchor), 'migration anchors on the lock line');
  const f4 = fs.readFileSync(path.join(ROOT, 'supabase/migrations/20261215140000_practice_finance_guards.sql'), 'utf8');
  assert(!f4.includes('any(v_ids) for update'), '20261215140000 does not patch the lock line'); }
// run the full #1442 scenario on the patched body
const src = fs.readFileSync(path.join(__dirname, 'pre-service-holds-sql.cjs'), 'utf8');
const A = "await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');";
const B = "await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/لسه مع ناس/);";
assert.equal(src.split(A).length - 1, 1, 'pre-service-holds-sql.cjs apply marker moved; update this test');
assert.equal(src.split(B).length - 1, 1, 'pre-service-holds-sql.cjs rollback marker moved; update this test');
const PATCH = path.join(ROOT, 'supabase/migrations/20261216110000_holds_convert_recheck.sql');
const UNDO = path.join(ROOT, 'supabase/rollbacks/20261216110000_holds_convert_recheck.rollback.sql');
const afterApply = `
{const P=fs.readFileSync(${JSON.stringify(PATCH)},'utf8');
 const before=(await one("select pg_get_functiondef('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)'::regprocedure) d")).d;
 await db.exec(P);await assert.rejects(()=>db.exec(P),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const d=(await one("select pg_get_functiondef('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)'::regprocedure) d")).d;
 const lock=d.indexOf('any(v_ids) for update;'),re=d.indexOf('holds_convert_recheck');
 assert(lock>0&&re>lock&&d.indexOf("where y.id = any(v_ids) and y.status = 'pending' and y.holder_id = me;")>re,'re-check right after the lock');
 assert.equal(d.split('holds_convert_recheck').length-1,1,'patched once');
 {const i=d.indexOf('\\\\n    -- holds_convert_recheck'),e="'waiting', v_wait); end if;",j=d.indexOf(e,i)+e.length;assert(i>0&&j>i,'block');
  assert.equal(d.slice(0,i)+d.slice(j),before,'nothing else in the body changed');}
 assert.equal((await one("select has_function_privilege('authenticated','clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)','execute') x")).x,false,'still revoked from clients');
 globalThis.__holdsBefore=before;}
`;
const beforeRb = `
{// the re-check keeps only rows still pending AND still held by the caller (status + holder), after the lock
 const d=(await one("select pg_get_functiondef('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)'::regprocedure) d")).d;
 assert(d.includes("where y.id = any(v_ids) and y.status = 'pending' and y.holder_id = me;"),'re-check filters status and holder');
 // rollback of the patch restores the exact saved body
 await db.exec(fs.readFileSync(${JSON.stringify(UNDO)},'utf8'));
 assert.equal((await one("select pg_get_functiondef('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)'::regprocedure) d")).d,globalThis.__holdsBefore,'rollback restores the body');
 assert.equal((await one("select to_regclass('clinic_reception.holds_convert_saved_defs') t")).t,null,'saved-defs table gone');}
`;
let run = src.replace(A, A + afterApply).replace(B, beforeRb + B);
// the patched run reports under its own name
run = run.replace("const file=path.join(require('os').tmpdir(),'pre-service-holds-run-'", "const file=path.join(require('os').tmpdir(),'holds-convert-recheck-run-'");
run = run.replace(/console\.log\('PASS pre-service holds:/, "console.log('PASS holds convert re-check (full #1442 scenario on the patched body) — pre-service holds:");
// the scenario resolves its helpers relative to tests/ — run it from a file next to this one
const file = path.join(__dirname, '.holds-convert-recheck-run-' + process.pid + '.cjs');
fs.writeFileSync(file, run);
try { require(file); } finally { setTimeout(() => { try { fs.unlinkSync(file); } catch (_) {} }, 0); }
