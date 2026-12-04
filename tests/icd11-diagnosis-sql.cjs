// ci:fast
// 20261204120000_icd11_diagnosis_code on PGlite: the three diagnosis tables get diagnosis_icd_code / diagnosis_icd_release,
// valid WHO codes save, malformed codes or a code without release are refused, free text (null code) still saves, the
// migration is re-runnable, and the rollback drops only the new columns (the diagnosis text stays).
const fs=require('fs'),assert=require('node:assert/strict');
const {PGlite}=require(require.resolve('@electric-sql/pglite',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]}));
const MIG='supabase/migrations/20261204120000_icd11_diagnosis_code.sql',RB='supabase/rollbacks/20261204120000_icd11_diagnosis_code.rollback.sql';
const T=['patient_prescriptions','patient_lab_requests','patient_radiology_requests'];
(async()=>{const db=new PGlite();
 for(const t of T)await db.exec(`create table public.${t}(id serial primary key, patient_id uuid, diagnosis text not null default '')`);
 await db.exec("insert into public.patient_prescriptions(diagnosis) values ('قديم')");
 const cols=async t=>(await db.query(`select column_name from information_schema.columns where table_name=$1 order by 1`,[t])).rows.map(r=>r.column_name);
 const refused=async sql=>{try{await db.exec(sql);}catch(e){return e;}throw Error('expected a refusal: '+sql);};
 await db.exec(fs.readFileSync(MIG,'utf8'));await db.exec(fs.readFileSync(MIG,'utf8')); // re-runnable
 for(const t of T){
  assert.ok((await cols(t)).includes('diagnosis_icd_code')&&(await cols(t)).includes('diagnosis_icd_release'),t+': columns');
  for(const c of ['5A11','BA00','ME84.2','CA40.Z','1A00'])await db.exec(`insert into public.${t}(diagnosis,diagnosis_icd_code,diagnosis_icd_release) values ('x','${c}','2026-01')`);
  await db.exec(`insert into public.${t}(diagnosis) values ('كتابة حرة')`);
  for(const bad of [`'5a11','2026-01'`,`'BA00 ','2026-01'`,`'XYZ','2026-01'`,`'BA00.123','2026-01'`,`'BA00',null`,`'BA00','2026'`])
   await refused(`insert into public.${t}(diagnosis,diagnosis_icd_code,diagnosis_icd_release) values ('x',${bad})`);
 }
 assert.equal((await db.query("select diagnosis from public.patient_prescriptions where id=1")).rows[0].diagnosis,'قديم','old rows untouched');
 await db.exec(fs.readFileSync(RB,'utf8'));
 for(const t of T){const c=await cols(t);assert.ok(!c.includes('diagnosis_icd_code')&&!c.includes('diagnosis_icd_release')&&c.includes('diagnosis'),t+': rollback');}
 await db.exec(fs.readFileSync(MIG,'utf8'));assert.ok((await cols(T[0])).includes('diagnosis_icd_code'),'re-apply after rollback');
 console.log('icd11-diagnosis-sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});
