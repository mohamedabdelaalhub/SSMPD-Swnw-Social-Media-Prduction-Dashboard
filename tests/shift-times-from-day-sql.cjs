// ci:fast
// 20270104404000: new hours of a shift start from a day; the days before it keep the hours they had. PGlite, the REAL bodies of the five functions
// (old ones from the rollback) over a small schema:
//  - the fault: 09:00 → 08:00 on the last day of a month made every past day late; now they stay on time and only the new days use 08:00;
//  - no date sent (an open old screen) = from today; a coming date leaves today alone and shows as «next»; the next edit replaces it;
//    a date up to staff_rule_switches.shift_past_days back (0 = today's choice) is a correction from that day; a name / colour / «متوقفة» edit keeps the hours;
//  - swaps read the hours of their own day; HR only; a second run is refused; the rollback restores the five bodies and today's hours.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),N='20270104404000_shift_times_from_day',RULES=fs.readFileSync(path.join(root,'supabase/migrations/20270104400000_staff_rule_switches.sql'),'utf8'),MIG=fs.readFileSync(path.join(root,'supabase/migrations',N+'.sql'),'utf8'),RB=fs.readFileSync(path.join(root,'supabase/rollbacks',N+'.rollback.sql'),'utf8');
const OLD=RB.slice(RB.indexOf('-- grant-decision'),RB.indexOf('drop function clinic_people.shift_templates_on'));
const H='00000000-0000-4000-8000-00000000000a',P='00000000-0000-4000-8000-00000000000b';
(async()=>{const db=new PGlite();try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema clinic_people;
 create table public.admins(id uuid primary key,name text);insert into public.admins values('${H}','HR');
 create function public.my_admin_id() returns uuid language sql stable as $$select '${H}'::uuid$$;
 create function clinic_people.manage() returns boolean language sql stable as $$select coalesce(current_setting('t.hr',true),'1')='1'$$;
 create table clinic_people.audit(id bigint generated always as identity,actor_id uuid,action text,record_id uuid,after_data jsonb);
 create table clinic_people.people(id uuid primary key,full_name text,code text,department text,job_title text,status text default 'active',kind text default 'employee',admin_id uuid);
 create table clinic_people.shift_templates(id uuid primary key default gen_random_uuid(),name text not null unique,start_time time not null,end_time time not null,grace_minutes int not null default 10,color text not null default '#0F369D',active boolean not null default true,created_by uuid,created_at timestamptz not null default now());
 create table clinic_people.person_shifts(id bigint generated always as identity primary key,person_id uuid,dow smallint,template_id uuid,valid_from date,valid_to date,created_by uuid);
 create table clinic_people.shift_swaps(id uuid primary key default gen_random_uuid(),requester_id uuid,partner_id uuid,created_at timestamptz default now());
 create table clinic_people.shift_overrides(person_id uuid,day date,template_id uuid,active boolean default true,swap_id uuid);
 create table clinic_people.shift_credits(id uuid,person_id uuid,earned_day date,expires_on date,voided boolean,used_swap_id uuid);
 create table clinic_people.flex_links(person_id uuid,valid_to date);
 create table clinic_people.device_user_map(person_id uuid,device_id text,device_user_id int);create table clinic_people.device_punches(device_id text,device_user_id int,ts timestamptz,punch int);
 create table clinic_people.requests(person_id uuid,kind text,status text,from_date date,to_date date);
 create function clinic_people.swap_plan(s clinic_people.shift_swaps) returns table(person_id uuid,day date,template_id uuid) language sql stable as $$select o.person_id,o.day,o.template_id from clinic_people.shift_overrides o where o.swap_id=s.id$$;
 create function clinic_people.weekly_slot(p uuid,d date) returns clinic_people.person_shifts language sql stable as $$select null::clinic_people.person_shifts$$;
 insert into clinic_people.people(id,full_name) values('${P}','موظف تجربة');insert into clinic_people.device_user_map values('${P}','D',1);`);
 await db.exec(RULES);await db.exec(OLD);
 const v=async(q,a)=>Object.values((await db.query(q,a)).rows[0])[0],day=n=>v("select ((now() at time zone 'Africa/Cairo')::date+$1::int)::text",[n]);
 const cmd=async(a,p)=>v('select public.hr_shifts_command($1,$2::jsonb)',[a,JSON.stringify(p)]);
 const ws=async()=>(await v('select public.hr_shifts_workspace()')).templates[0];
 // hours in force day by day, from 40 days back to 40 days ahead, as «HH:MM xN»
 const seen=async()=>{const r=(await db.query("select to_char(e.exp_start at time zone 'Africa/Cairo','HH24:MI') s,count(*)::int n,min(g.i)::int a from generate_series(-40,40) g(i), lateral clinic_people.attendance_eval_before_day_shifts((now() at time zone 'Africa/Cairo')::date+g.i) e group by 1 order by 3")).rows;return r.map(x=>x.s+' from '+x.a).join(', ');};
 const late=()=>v("select count(*)::int from generate_series(-30,-1) g(i), lateral clinic_people.attendance_eval_before_day_shifts((now() at time zone 'Africa/Cairo')::date+g.i) e where e.status='late'");
 const T=await cmd('template_save',{name:'صباحي',start_time:'09:00',end_time:'17:00'});
 await db.query("insert into clinic_people.person_shifts(person_id,dow,template_id,valid_from) select $1,g,$2,(now() at time zone 'Africa/Cairo')::date-60 from generate_series(0,6) g",[P,T]);
 await db.exec("insert into clinic_people.device_punches select 'D',1,((now() at time zone 'Africa/Cairo')::date-i+time '09:00') at time zone 'Africa/Cairo',0 from generate_series(1,30) i");
 const edit=(s,e,o={})=>cmd('template_save',{id:T,name:'صباحي',start_time:s,end_time:e,grace_minutes:10,...o});
 await db.exec('begin');await edit('08:00','16:00');assert.equal(await late(),30,'the fault: every past day became late');await db.exec('rollback');
 const before=await v("select string_agg(p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid)),',' order by p.oid::regprocedure::text) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_people')");
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/مختلف عن المتوقع/);await db.exec('rollback');
 assert.equal(await late(),0);assert.equal(await seen(),'09:00 from -40','nothing changed by the migration itself');
 // today, without a date: what an open old screen sends
 await db.exec('begin');await edit('08:00','16:00');assert.equal(await late(),0);assert.equal(await seen(),'09:00 from -40, 08:00 from 0');assert.equal((await ws()).start_time,'08:00');
 await edit('10:00','18:00');assert.equal(await seen(),'09:00 from -40, 10:00 from 0','a second edit the same day replaces the first');
 await edit('09:00','17:00');assert.equal(await seen(),'09:00 from -40','back to the old hours leaves nothing behind');assert.equal(await v('select count(*)::int from clinic_people.shift_template_past'),0);await db.exec('rollback');
 // a coming day
 await edit('08:00','16:00',{valid_from:await day(5)});assert.equal(await seen(),'09:00 from -40, 08:00 from 5');
 let w=await ws();assert.equal(w.start_time,'09:00');assert.deepEqual(w.next,{from:await day(5),start_time:'08:00',end_time:'16:00',grace_minutes:10});
 await edit('09:00','17:00',{name:'صباحي ثابت',color:'#F15A22',active:false});assert.equal(await seen(),'09:00 from -40, 08:00 from 5','a name edit from an old screen keeps the waiting change');
 await edit('08:00','16:00',{color:'#0F369D'});assert.equal(await seen(),'09:00 from -40, 08:00 from 5','a colour edit from the new form too');
 await edit('08:00','16:00',{valid_from:await day(10)});assert.equal(await seen(),'09:00 from -40, 08:00 from 10','postponed');
 await edit('07:00','15:00',{valid_from:await day(3),grace_minutes:5});assert.equal(await seen(),'09:00 from -40, 07:00 from 3','the next edit replaces the waiting one');assert.equal((await ws()).next.grace_minutes,5);
 await edit('09:00','17:00',{valid_from:await day(3)});assert.equal(await seen(),'09:00 from -40');assert.equal((await ws()).next,null,'cancelled');
 // a correction of past days: not before today until the switch allows it, then up to that many days back, then one inside it
 assert.equal((await v('select public.hr_shifts_workspace()')).past_days,0);await assert.rejects(async()=>edit('08:00','16:00',{valid_from:await day(-1)}),/تبدأ من اليوم أو بعده/);await db.exec('update public.staff_rule_switches set shift_past_days=31');
 await edit('08:00','16:00',{valid_from:await day(-10)});assert.equal(await seen(),'09:00 from -40, 08:00 from -10');assert.equal(await late(),10);
 await edit('08:30','16:30',{valid_from:await day(-4)});assert.equal(await seen(),'09:00 from -40, 08:00 from -10, 08:30 from -4');
 await edit('09:00','17:00',{valid_from:await day(-7)});assert.equal(await late(),3,'08:00 stays for three days only');
 await assert.rejects(async()=>edit('06:00','14:00',{valid_from:await day(-32)}),/31 يوم/);await assert.rejects(async()=>edit('06:00','14:00',{valid_from:await day(900)}),/يسري من/);
 // a swap reads the hours of its own day
 await edit('11:00','19:00',{valid_from:await day(8)});const s=await v('insert into clinic_people.shift_swaps(requester_id) values($1) returning id',[P]);
 for(const [n,h] of [[7,'09:00'],[8,'11:00']]){await db.query("delete from clinic_people.shift_overrides");await db.query('insert into clinic_people.shift_overrides(person_id,day,template_id,swap_id,active) values($1,$2::date,$3,$4,false)',[P,await day(n),T,s]);
  assert.equal(await v("select to_char(clinic_people.swap_first_start(x) at time zone 'Africa/Cairo','HH24:MI') from clinic_people.shift_swaps x"),h);assert.match((await v('select public.hr_shift_swaps_list()')).swaps[0].plan[0].shift,new RegExp(h));}
 await db.exec("select set_config('t.hr','0',false)");await assert.rejects(()=>edit('08:00','16:00'),/تحتاج إدارة الموارد البشرية/);await db.exec("select set_config('t.hr','1',false)");
 await db.exec('set role authenticated');await assert.rejects(()=>db.query('select * from clinic_people.shift_template_past'),/permission denied/);await db.exec('reset role');
 await db.exec(RB);assert.equal((await ws()).start_time,'09:00','today’s hours stay after the rollback, not the ones of day 8');
 assert.equal(await v("select string_agg(p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid)),',' order by p.oid::regprocedure::text) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_people')"),before,'rollback exact');
 console.log('PASS shift hours start from a day: past days keep theirs, coming change waits and can be replaced, corrections up to 31 days, swaps by day, rollback exact.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
