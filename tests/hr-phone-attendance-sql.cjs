// ci:fast
// 20261206500000 «حضور بالموبايل» (PGlite, minimal HR stub): the server checks the center network (request IP), distance,
// accuracy, the bound phone and the one-minute limit; an accepted punch lands in clinic_people.device_punches on the person's own
// fingerprint-device code (punch 0 in / 1 out), refusals are logged without a punch; HR-only setup is audited; the rollback drops
// everything but keeps the punches.
const fs=require('fs'),assert=require('node:assert/strict');const {PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite();try{
await db.exec(fs.readFileSync('tests/fixtures/hr-phone-attendance-stub.sql','utf8'));
await db.exec(fs.readFileSync('supabase/migrations/20261206500000_hr_phone_attendance.sql','utf8'));
const out=await db.exec(fs.readFileSync('tests/fixtures/hr-phone-attendance-check.sql','utf8'));
const rows=out.find(r=>r.fields&&r.fields.some(f=>f.name==='k')&&r.rows.length>10).rows;
const bad=rows.filter(r=>r.ok!==true);assert.deepEqual(bad,[],'all checks t');assert(rows.length>=23,'23 checks');
await db.exec(fs.readFileSync('supabase/rollbacks/20261206500000_hr_phone_attendance.rollback.sql','utf8'));
const rb=(await db.query("select to_regprocedure('public.hr_phone_attendance(text,jsonb)') is null gone,to_regclass('clinic_people.phone_att_log') is null t,(select count(*)::int from clinic_people.device_punches) n")).rows[0];
assert.deepEqual([rb.gone,rb.t,rb.n],[true,true,2],'rollback drops the feature, punches stay');
console.log('PASS hr phone attendance SQL: '+rows.length+' checks (network, distance, accuracy, bound phone, rate limit, refusals logged, HR audited), rollback keeps punches.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
