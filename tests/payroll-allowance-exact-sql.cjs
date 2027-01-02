// ci:fast
// 20270104402000: the additions of a salary are added up, never worked out by subtracting rounded overtime hours from exact ones.
// PGlite, the REAL payroll_before_flex_shifts (old body from the rollback, new body from the migration) over a stand-in for the month figures:
//  - 10 recorded minutes at 50 an hour with overtime pay off: before -0.17 (the accounts refused the salary), now 0;
//  - 3.1667 recorded hours: before 0.17 paid too little or too much, now exactly the bonus + the commission;
//  - overtime pay on: only the approved hours × rate are added; the deduction still never passes the total;
//  - a second run is refused and the rollback restores the old body exactly.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),N='20270104402000_payroll_allowance_exact',MIG=fs.readFileSync(path.join(root,'supabase/migrations',N+'.sql'),'utf8'),RB=fs.readFileSync(path.join(root,'supabase/rollbacks',N+'.rollback.sql'),'utf8');
const OLD=RB.slice(RB.indexOf('CREATE OR REPLACE FUNCTION'),RB.indexOf('-- <<< rollback'));
(async()=>{const db=new PGlite();try{
 await db.exec(`create schema clinic_people;create table clinic_people.pay_rules(id uuid primary key,overtime_hour numeric);create table clinic_people.overtime_settings(id boolean primary key,pay_enabled boolean);
  insert into clinic_people.pay_rules values('00000000-0000-4000-8000-000000000001',50);insert into clinic_people.overtime_settings values(true,false);
  create table t_in(exact numeric,counted numeric,bonus numeric,comm numeric,ded numeric);insert into t_in values(0,0,0,0,0);
  create function clinic_people.overtime_counted_hours(p uuid,a date,b date) returns numeric language sql stable as $$select counted from t_in$$;
  create function clinic_people.payroll_before_overtime_control(p uuid,m date) returns jsonb language sql stable as $$select jsonb_build_object('month',m,'rule_id','00000000-0000-4000-8000-000000000001','base',6000,
   'overtime_hours',round(exact,2),'bonus',bonus,'commission',comm,'allowance',round(bonus+comm+exact*50,2),'salary_deduction',least(ded,round(6000+bonus+comm+exact*50,2)),'pre_tax_net',0) from t_in$$;`);
 await db.exec(OLD);
 const run=async(o={})=>{await db.query('update t_in set exact=$1,counted=$2,bonus=$3,comm=$4,ded=$5',[o.exact||0,o.counted||0,o.bonus||0,o.comm||0,o.ded||0]);
  const r=(await db.query("select clinic_people.payroll_before_flex_shifts(null,'2026-12-01') r")).rows[0].r;return [r.allowance,r.salary_deduction,r.pre_tax_net,r.overtime_pay].map(Number);};
 assert.deepEqual(await run({exact:10/60}),[-0.17,0,5999.83,0],'the fault: a refused salary');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/مختلف عن المتوقع/);await db.exec('rollback');
 assert.deepEqual(await run({exact:10/60}),[0,0,6000,0]);
 assert.deepEqual(await run({exact:19/6,bonus:500,comm:100,ded:30}),[600,30,6570,0]);
 for(let m=1;m<=400;m+=7)assert.equal((await run({exact:m/60}))[0],0,m+' recorded minutes, nothing approved');
 await db.exec('update clinic_people.overtime_settings set pay_enabled=true');
 assert.deepEqual(await run({exact:2+1/6,counted:1.67,bonus:500}),[583.5,0,6583.5,83.5]);assert.equal((await run({exact:1/6}))[0],0,'pay on, nothing approved');
 assert.deepEqual(await run({ded:99999}),[0,6000,0,0],'a deduction never passes the total');
 await db.exec(RB);const back=(await db.query("select pg_get_functiondef('clinic_people.payroll_before_flex_shifts(uuid,date)'::regprocedure) d")).rows[0].d;assert.equal(back.trim(),OLD.trim().replace(/;$/,'').trim());
 console.log('PASS the additions of a salary are the approved ones only, to the piaster; rollback exact.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
