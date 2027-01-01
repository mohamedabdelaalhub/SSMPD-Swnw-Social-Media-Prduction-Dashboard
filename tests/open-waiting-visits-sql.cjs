// ci:fast
// 20261218460000 public.clinic_reception_open_waiting_visits(workspace) — «زيارات مفتوحة بها خدمات لم تُنفَّذ» (owner 2026-12-18).
// PGlite on stand-in tables shaped like live: only OPEN visits of THAT workspace with ≥1 'ordered' service, any day (yesterday's too —
// the snapshot misses those); services = only the waiting ones; file_no, never name / phone; opener's name; before_today from the work
// day; a non-member is refused by access(); anon has no execute; double apply refused; the rollback removes it; live dry-run body == migration.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261218460000_open_waiting_visits.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218460000_open_waiting_visits.rollback.sql','utf8');
{const L=fs.readFileSync('tests/open-waiting-visits-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const u=n=>'20000000-0000-4000-8000-0000000000'+String(n).padStart(2,'0');
(async()=>{const db=new PGlite(),q=async(s,p)=>(await db.query(s,p)).rows;
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
  create table public.admins(id uuid primary key,name text);insert into public.admins values('${u(1)}','موظفة استقبال 1'),('${u(2)}','موظف 2');
  create table clinic_reception.members(workspace_id uuid,admin_id uuid);insert into clinic_reception.members values('${u(50)}','${u(1)}');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql as $$begin
    if not exists(select 1 from clinic_reception.members where workspace_id=p_workspace and admin_id=public.my_admin_id()) then raise exception 'ليس لديك صلاحية' using errcode='42501';end if;return public.my_admin_id();end$$;
  create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $$select ((p_at at time zone 'Africa/Cairo')-interval '4 hours')::date$$;
  create table clinic_reception.patients(id uuid primary key,file_no text,name text,phone text);
  create table clinic_reception.visits(id uuid primary key,workspace_id uuid,appointment_id uuid,patient_id uuid,visit_no bigint,status text,opened_by uuid,opened_at timestamptz);
  create table clinic_reception.orders(id uuid primary key,visit_id uuid,status text,snapshot jsonb,created_at timestamptz default now());
  insert into clinic_reception.patients values('${u(10)}','P-2026-000123','اسم تجريبي','01000000000'),('${u(11)}','P-2026-000456','اسم تاني','01000000001');
  insert into clinic_reception.visits values
   ('${u(20)}','${u(50)}','${u(30)}','${u(10)}',639,'open','${u(1)}',now()-interval '20 hours'),
   ('${u(21)}','${u(50)}','${u(31)}','${u(11)}',655,'open','${u(2)}',now()-interval '10 minutes'),
   ('${u(22)}','${u(50)}','${u(32)}','${u(11)}',600,'open','${u(1)}',now()-interval '3 hours'),
   ('${u(23)}','${u(50)}','${u(33)}','${u(10)}',590,'completed','${u(1)}',now()-interval '2 days'),
   ('${u(24)}','${u(51)}','${u(34)}','${u(10)}',700,'open','${u(1)}',now()-interval '2 days');
  insert into clinic_reception.orders(id,visit_id,status,snapshot,created_at) values
   ('${u(40)}','${u(20)}','ordered','{"name":"حقنة عضل"}',now()-interval '20 hours'),
   ('${u(41)}','${u(21)}','ordered','{"name":"كشف جلدية"}',now()),('${u(42)}','${u(21)}','completed','{"name":"تحليل"}',now()),('${u(43)}','${u(21)}','cancelled','{"name":"ملغي"}',now()),
   ('${u(44)}','${u(22)}','completed','{"name":"خلصت"}',now()),('${u(45)}','${u(23)}','ordered','{"name":"زيارة مقفولة"}',now()),('${u(46)}','${u(24)}','ordered','{"name":"مساحة تانية"}',now());`);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 await db.query("select set_config('test.admin',$1,false)",[u(1)]);
 const r=(await q('select public.clinic_reception_open_waiting_visits($1) r',[u(50)]))[0].r;
 assert.deepEqual(r.map(x=>x.visit_no),[639,655],'open + waiting only, this workspace, oldest first');
 const [a,b]=r;assert.equal(a.file_no,'P-2026-000123');assert.deepEqual(a.services,[{id:u(40),name:'حقنة عضل'}]);assert.equal(a.opened_by,'موظفة استقبال 1');assert.equal(a.appointment_id,u(30));
 assert.deepEqual(b.services.map(s=>s.name),['كشف جلدية'],'only the waiting services');
 const before=async t=>(await q(`select clinic_reception.business_day(now()-interval '${t}')<clinic_reception.business_day(now()) x`))[0].x,exp=await before('20 hours');
 assert.equal(a.before_today,exp,'before_today from the work day');assert.equal(b.before_today,await before('10 minutes'),'ten minutes ago is the day before only just after the work day turns');
 const age=(await q("select clinic_reception.business_day(now())-clinic_reception.business_day(now()-interval '20 hours') x"))[0].x;
 assert.equal(a.age_days,age,'age_days = work days since');assert.equal(b.age_days,b.before_today?1:0);
 assert(!JSON.stringify(r).includes('اسم تجريبي')&&!JSON.stringify(r).includes('0100000000'),'no patient name / phone');
 await db.query("select set_config('test.admin',$1,false)",[u(2)]);
 await assert.rejects(()=>db.query('select public.clinic_reception_open_waiting_visits($1)',[u(50)]),/صلاحية/,'non-member refused');
 assert.equal((await q("select has_function_privilege('anon','public.clinic_reception_open_waiting_visits(uuid)','execute') x"))[0].x,false);
 await db.exec(RB);assert.equal((await q("select to_regprocedure('public.clinic_reception_open_waiting_visits(uuid)') x"))[0].x,null,'rollback removes it');
 console.log('PASS open-waiting-visits SQL: open + waiting visits of the workspace (yesterday too), waiting services only, file_no only, opener, before_today, member-gated, anon none, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
