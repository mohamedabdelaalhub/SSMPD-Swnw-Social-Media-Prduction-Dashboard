// ci:fast
// Reports centre «الحضور والانصراف والجزاءات» reads the fingerprint (attendance_eval + exit punch), approved overtime and
// approved deductions only (owner 2026-12-06, reports audit fix 2). Stubs the HR evaluation layer; tests the report's aggregation.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite();
await db.exec(`create role authenticated;create role anon;create schema clinic_people;
create function public.report_require(c text) returns void language sql as $$select$$;
create function public.report_check_period(a date,b date) returns void language sql as $$select$$;
create function public.report_attendance_summary(p_from date,p_to date,p_branch uuid default null) returns jsonb language sql as $$select '{"old":true}'::jsonb$$;
create table clinic_people.people(id uuid primary key,full_name text,department text);
create table clinic_people.device_user_map(device_id text,device_user_id int,person_id uuid);
create table clinic_people.device_punches(device_id text,device_user_id int,ts timestamptz,punch int);
create table clinic_people.overtime_requests(person_id uuid,day date,minutes int,approved_minutes int,status text);
create table clinic_people.pay_adjustments(person_id uuid,month date,kind text,amount numeric,status text);
create table clinic_people.eval_fixture(day date,person_id uuid,exp_start timestamptz,exp_end timestamptz,first_in timestamptz,status text,late_min int,excused boolean);
create function clinic_people.attendance_eval(p_day date,p_now timestamptz default now())
 returns table(person_id uuid,template_id uuid,template_name text,color text,grace int,exp_start timestamptz,exp_end timestamptz,device_user_id int,first_in timestamptz,status text,late_min int,since_start int,excused boolean)
 language sql stable as $$select f.person_id,null::uuid,'صباحي',null,15,f.exp_start,f.exp_end,7,f.first_in,f.status,f.late_min,0,f.excused from clinic_people.eval_fixture f where f.day=p_day$$;
insert into clinic_people.people values('11111111-1111-1111-1111-111111111111','موظف بصمة','الاستقبال'),('22222222-2222-2222-2222-222222222222','موظف بلا بصمة','التمريض');
insert into clinic_people.device_user_map values('DEV1',7,'11111111-1111-1111-1111-111111111111');`);
const P='11111111-1111-1111-1111-111111111111',Q='22222222-2222-2222-2222-222222222222';
const day=async(d,who,status,first,late=0,excused=false)=>db.query(`insert into clinic_people.eval_fixture values($1::date,$2::uuid,($1::text||' 08:00+02')::timestamptz,($1::text||' 16:00+02')::timestamptz,$3::timestamptz,$4::text,$5::int,$6::boolean)`,[d,who,first,status,late,excused]);
await day('2026-11-01',P,'on_time','2026-11-01 07:55+02');
await day('2026-11-02',P,'late','2026-11-02 08:40+02',40);
await day('2026-11-03',P,'absent',null);
await day('2026-11-04',P,'mission',null,0,true);
await day('2026-11-05',P,'leave',null);
await day('2026-11-06',P,'late','2026-11-06 08:30+02',30,true);           // late but excused (permission)
await day('2026-11-01',Q,'unmapped',null);                                 // no fingerprint code: never absent
const punch=(ts,k)=>db.query(`insert into clinic_people.device_punches values('DEV1',7,$1::timestamptz,$2)`,[ts,k]);
await punch('2026-11-01 15:00+02',1);                                       // left 60 min early
await punch('2026-11-02 17:30+02',1);
await db.exec(`insert into clinic_people.overtime_requests values
 ('${P}','2026-11-02',90,60,'approved'),('${P}','2026-11-03',120,null,'pending'),('${P}','2026-11-06',30,null,'approved');
insert into clinic_people.pay_adjustments values
 ('${P}','2026-11-01','deduction',200,'approved'),('${P}','2026-11-01','deduction',500,'pending'),('${P}','2026-11-01','deduction',300,'rejected'),('${P}','2026-11-01','bonus',999,'approved');`);
await db.exec(fs.readFileSync('supabase/migrations/20261206213000_report_attendance_from_punches.sql','utf8'));
const r=(await db.query(`select public.report_attendance_summary('2026-11-01','2026-11-30',null) v`)).rows[0].v;
assert.equal(r.source,'fingerprint');
const p=r.rows.find(x=>x.full_name==='موظف بصمة'),q=r.rows.find(x=>x.full_name==='موظف بلا بصمة');
assert.equal(p.scheduled_days,5,'leave is not a scheduled working day');
assert.equal(p.attended_days,4,'on time + late + mission + excused late');
assert.equal(p.absent_days,1);
assert.equal(p.late_days,1,'excused lateness is not counted');assert.equal(p.late_minutes,40);
assert.equal(p.early_minutes,60,'last exit punch before shift end');
assert.equal(p.leave_days,1);assert.equal(p.mission_days,1);
assert.equal(p.overtime_minutes,90,'approved only, approved_minutes when set (60) else requested (30)');
assert.equal(Number(p.deductions),200,'approved deductions only');
assert.equal(q.absent_days,0,'people without a fingerprint code are never absent');assert.equal(q.unmapped_days,1);assert.equal(q.scheduled_days,0);
assert.equal(r.totals.people,2);assert.equal(r.totals.attended_days,4);assert.equal(Number(r.totals.deductions),200);
// Rule 11: the old body is kept, and the migration refuses to run twice.
assert.deepEqual((await db.query(`select public.report_attendance_summary_before_punches('2026-11-01','2026-11-30',null) v`)).rows[0].v,{old:true});
await assert.rejects(()=>db.exec(fs.readFileSync('supabase/migrations/20261206213000_report_attendance_from_punches.sql','utf8')),/من قبل/);
await db.exec('rollback');
// Rollback restores the previous function.
await db.exec(fs.readFileSync('supabase/rollbacks/20261206213000_report_attendance_from_punches.rollback.sql','utf8'));
assert.deepEqual((await db.query(`select public.report_attendance_summary('2026-11-01','2026-11-30',null) v`)).rows[0].v,{old:true});
// The live-rollback test carries the whole migration body verbatim and ends in ROLLBACK (never commits).
{const M=fs.readFileSync('supabase/migrations/20261206213000_report_attendance_from_punches.sql','utf8'),L=fs.readFileSync('tests/report-attendance-from-punches-live-rollback.sql','utf8');
 const body=M.slice(M.indexOf('\nbegin;\n')+1,M.lastIndexOf('\ncommit;')+1);assert.ok(body.length>500&&L.includes(body),'live file has the migration body verbatim');
 assert.ok(/\nrollback;\n$/.test(L),'ends in rollback');assert.ok(!/^commit;/m.test(L),'never commits');}
console.log('report attendance from punches: ok');
})().catch(e=>{console.error(e);process.exit(1);});
