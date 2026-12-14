// ci:fast
// 20261214990000 «سيا» الجني والعصفورة (owner 2026-12-14 «تتغير وابدأ»): the genie sees only the caller's own overdue tasks and answers
// through the existing task_set_status / task_add_comment (done → review, never done); «shown» is logged once a day and «ignored»
// counts shown-without-answer; the bird is for super admin / GM (everyone) and managers (their team, any depth), never the person
// himself; messages and the red genie only to people in scope; red ack + excuse reach the manager; «الغلطة على مين» is for the
// accounts only and lands in the report history; the owner overview is super admin only; closed tables; guard; rollback.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;grant usage on schema public to authenticated, service_role;
  create table admins(id uuid primary key,email text not null,name text,role text,active boolean default true,user_id uuid,created_at timestamptz default now());
  create function my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function has_role(r text) returns boolean language sql stable as $$select exists(select 1 from admins where id=my_admin_id() and role=r and active)$$;
  create table task_projects(id uuid primary key,title text,manager_id uuid);
  create table tasks(id uuid primary key,project_id uuid,title text,assignee_id uuid,status text,priority text default 'normal',due_at timestamptz,completed_at timestamptz,created_at timestamptz default now());
  create table task_updates(id uuid primary key default gen_random_uuid(),task_id uuid,author_id uuid,body text,status_from text,status_to text,created_at timestamptz default clock_timestamp());
  create function task_can_manage_project(p uuid) returns boolean language sql stable as $$select has_role('super_admin') or exists(select 1 from task_projects where id=p and manager_id=my_admin_id())$$;
  create function task_set_status(p_task_id uuid,p_status text,p_note text) returns void language plpgsql security definer as $$declare t tasks%rowtype;begin
   select * into t from tasks where id=p_task_id; if t.assignee_id<>my_admin_id() then raise exception 'Only the assignee can update this task';end if;
   if p_status not in ('in_progress','review','blocked') then raise exception 'Invalid employee status';end if;
   update tasks set status=p_status where id=p_task_id;insert into task_updates(task_id,author_id,body,status_from,status_to) values(p_task_id,my_admin_id(),p_note,t.status,p_status);end$$;
  create function task_add_comment(p_task_id uuid,p_body text,p_attachments jsonb default '[]') returns uuid language plpgsql security definer as $$declare i uuid;begin
   insert into task_updates(task_id,author_id,body) values(p_task_id,my_admin_id(),p_body) returning id into i;return i;end$$;
  create schema clinic_people;create schema clinic_reception;
  create table clinic_people.people(id uuid primary key,full_name text,admin_id uuid,manager_id uuid,status text not null default 'active',created_at timestamptz default now());
  create table clinic_people.device_user_map(device_id int,device_user_id int,person_id uuid);
  create table clinic_people.device_punches(device_id int,device_user_id int,ts timestamptz,punch int default 0);
  create table clinic_people.att(day date,person_id uuid,status text,late_min int default 0,first_in timestamptz,excused boolean default false);
  create function clinic_people.attendance_eval(p_day date,p_now timestamptz default now()) returns table(person_id uuid,template_id uuid,template_name text,color text,grace integer,exp_start timestamptz,exp_end timestamptz,device_user_id integer,first_in timestamptz,status text,late_min integer,since_start integer,excused boolean)
   language sql stable as $$select a.person_id,null::uuid,'',null::text,0,null::timestamptz,null::timestamptz,null::int,a.first_in,a.status,a.late_min,0,a.excused from clinic_people.att a where a.day=p_day$$;
  create table clinic_reception.error_reports(id uuid primary key,reported_by uuid,reported_at timestamptz default now(),status text default 'open',history jsonb not null default '[]');
  create function clinic_reception.correction_staff() returns boolean language sql stable as $$select my_admin_id() is not null and (has_role('accountant') or has_role('financial_manager') or has_role('general_manager') or has_role('super_admin'))$$;
  create table content_items(id uuid primary key,title text,brand text,stage text,content_format text,design_file_url text,carousel_slides jsonb default '[]',updated_at timestamptz default now());`);
 const id=n=>'63000000-0000-4000-8000-'+String(n).padStart(12,'0');
 for(const [n,r,nm] of [[1,'super_admin','المالك'],[2,'general_manager','سامح'],[3,'reception','هالة'],[4,'reception','نورا'],[5,'accountant','كريم'],[6,'designer','منى']])
  await db.query('insert into admins(id,email,name,role) values($1,$2,$3,$4)',[id(n),'a'+n+'@x.test',nm,r]);
 // people: 101 owner, 103 هالة (manager), 104 نورا under هالة, 105 كريم (no manager), 107 a punch-only worker under 104 (depth 2), 108 ended under هالة
 for(const [p,a,m,nm,s] of [[101,1,null,'المالك','active'],[103,3,null,'هالة','active'],[104,4,103,'نورا','active'],[105,5,null,'كريم','active'],[107,null,104,'عم سيد','active'],[108,6,103,'منى','ended']])
  await db.query('insert into clinic_people.people(id,full_name,admin_id,manager_id,status) values($1,$2,$3,$4,$5)',[id(p),nm,a?id(a):null,m?id(m):null,s]);
 const today="(now() at time zone 'Africa/Cairo')::date";
 await db.exec(`insert into clinic_people.att values(${today},'${id(107)}','late',35,now(),false),(${today}-2,'${id(105)}','absent',0,null,false),
   (${today}-3,'${id(104)}','late',10,now(),false),(${today}-1,'${id(108)}','absent',0,null,false);
  insert into clinic_people.device_user_map values(1,7,'${id(105)}');insert into clinic_people.device_punches values(1,7,now()-interval '5 days',0);
  insert into task_projects values('${id(900)}','العمليات','${id(1)}');
  insert into tasks(id,project_id,title,assignee_id,status,due_at) values
   ('${id(201)}','${id(900)}','الاتصال بمرضى الليزر','${id(4)}','todo',now()-interval '3 days'),
   ('${id(202)}','${id(900)}','تحديث أسعار الباقات','${id(4)}','in_progress',now()-interval '2 days'),
   ('${id(203)}','${id(900)}','مش متأخرة','${id(4)}','todo',now()+interval '2 days'),
   ('${id(204)}','${id(900)}','تقرير الأسبوع','${id(4)}','revision',now()-interval '1 day'),
   ('${id(205)}','${id(900)}','تقرير مصروفات نوفمبر','${id(5)}','review',now()-interval '1 day'),
   ('${id(209)}','${id(900)}','رابعة متأخرة','${id(4)}','todo',now()-interval '6 hours');
  insert into tasks(id,project_id,title,assignee_id,status,due_at,completed_at) values('${id(206)}','${id(900)}','جدول المناوبات','${id(4)}','done',now()-interval '5 days',now()-interval '3 hours');
  insert into task_updates(task_id,author_id,body,created_at) values('${id(201)}','${id(1)}','كام مريض رجع حجز؟',now()-interval '1 hour');
  insert into clinic_reception.error_reports(id,reported_by) values('${id(301)}','${id(3)}'),('${id(302)}','${id(3)}');
  insert into content_items(id,title,brand,stage,content_format,design_file_url,carousel_slides) values
   ('${id(401)}','ريل عروض الليزر','sono','final_approval','video','https://x/v.mp4','[]'),
   ('${id(402)}','كاروسيل الباقات','sono','final_approval','carousel',null,'["https://x/1.png"]'),
   ('${id(403)}','بوست نصايح','dr_dina','initial_approval',null,null,'[]'),('${id(404)}','منشور','sono','published',null,null,'[]');`);
 const M=fs.readFileSync('supabase/migrations/20261214990000_sia_genie_bird.sql','utf8');await db.exec(M);
 await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 const as=async n=>{await db.exec('reset role');await db.query("select set_config('test.admin',$1,false)",[n?id(n):'']);await db.exec('set role authenticated');};
 const call=async(fn,args=[])=>{const ph=args.map((_,i)=>'$'+(i+1)).join(',');return (await db.query(`select public.${fn}(${ph}) r`,args)).rows[0].r;};
 const sql=async(q,a)=>{await db.exec('reset role');return (await db.query(q,a)).rows;};

 // nobody signed in → refused; the tables are closed to clients
 await as(null);await assert.rejects(()=>call('sia_me',[false]),/سجل الدخول/);
 await as(4);await assert.rejects(()=>db.query('select * from sia.bird_messages'),/permission denied/);await assert.rejects(()=>db.query('select * from sia.genie_events'),/permission denied/);

 // الجني الأزرق for نورا: her own overdue tasks only (3 at most), the question from the manager, the happy news, no stats
 await as(4);let me=await call('sia_me',[false]);
 assert.deepEqual(me.tasks.map(t=>t.id),[id(201),id(202),id(204)],'oldest 3 overdue, not the future one, not someone else\'s');
 assert.equal(me.overdue,4);assert.equal(me.tasks[0].ask,'كام مريض رجع حجز؟');assert.equal(me.tasks[0].ask_by,'المالك');assert.equal(me.tasks[0].days_late,3);
 assert.equal(me.tasks[0].project,'العمليات');assert.equal(me.news.length,1);assert.equal(me.news[0].title,'جدول المناوبات');
 assert.equal(me.is_owner,false);assert.equal(me.can_bird,true,'عم سيد is under her');assert.equal(me.stern,null);assert.equal(me.red,false);assert.equal(me.name,'نورا');

 // shown: once a day per task; never for someone else's task
 await call('sia_genie_log',['shown',id(201)]);const rep=await call('sia_genie_log',['shown',id(201)]);assert.equal(rep.repeat,true);
 await call('sia_genie_log',['shown',id(204)]);
 await assert.rejects(()=>call('sia_genie_log',['shown',id(205)]),/مش بتاعتك/);await assert.rejects(()=>call('sia_genie_log',['bogus',null]),/نوع غير معروف/);
 assert.equal((await sql("select count(*)::int n from sia.genie_events where kind='shown'"))[0].n,2);

 // answers: done → review (never done), wip → in_progress, reply needs text and is a comment; others' tasks refused
 await as(4);let a=await call('sia_genie_answer',[id(201),'done','']);assert.equal(a.status,'review');
 let t1=(await sql('select status from tasks where id=$1',[id(201)]))[0];assert.equal(t1.status,'review');
 let up=(await sql("select body,status_to from task_updates where task_id=$1 and author_id=$2 order by created_at desc limit 1",[id(201),id(4)]))[0];
 assert.match(up.body,/^خلصت المهمة\n\(سجّلتها سيا بطلب صاحب المهمة\)$/);assert.equal(up.status_to,'review');
 await as(4);await call('sia_genie_answer',[id(202),'wip','بكلم المرضى']);assert.equal((await sql('select status from tasks where id=$1',[id(202)]))[0].status,'in_progress');
 await as(4);await assert.rejects(()=>call('sia_genie_answer',[id(204),'reply','']),/اكتب ردك/);
 await call('sia_genie_answer',[id(204),'reply','رجع 4 مرضى']);assert.equal((await sql('select status from tasks where id=$1',[id(204)]))[0].status,'revision','reply leaves the status');
 await as(4);await assert.rejects(()=>call('sia_genie_answer',[id(205),'done','']),/مش بتاعتك/);await assert.rejects(()=>call('sia_genie_answer',[id(209),'close','']),/اختيار غير معروف/);
 // ignored = shown without an answer afterwards: 204 was shown then answered by reply → 0; show 209 and leave it → 1
 await as(4);await call('sia_genie_log',['shown',id(209)]);

 // العصفورة for هالة (manager): her team at any depth (نورا + عم سيد under نورا), never كريم, never the ended person, never herself
 await as(3);me=await call('sia_me',[false]);assert.equal(me.can_bird,true);assert.equal(me.is_owner,false);
 let b=await call('sia_bird_report');assert.equal(b.scope,'team');
 const by=n=>b.people.find(p=>p.person_id===id(n));
 assert.ok(by(104)&&by(107),'team at depth 1 and 2');assert.equal(by(105),undefined,'not in her team');assert.equal(by(108),undefined,'ended');assert.equal(by(103),undefined,'not herself');
 assert.equal(by(107).late_today,35);assert.equal(by(107).admin_id,null);assert.equal(by(104).overdue,3);assert.equal(by(104).late_days,1);assert.equal(by(104).ignored,1,'only 209 is ignored');
 // sending: only to her team, a ready line / her own text / the red genie (one pending red at a time)
 await assert.rejects(()=>call('sia_bird_send',[id(5),'good','شغلك حلو']),/مش في فريقك/);
 await assert.rejects(()=>call('sia_bird_send',[id(3),'good','شغلك حلو']),/مش في فريقك/);
 await assert.rejects(()=>call('sia_bird_send',[id(4),'good','']),/اكتب الرسالة/);await assert.rejects(()=>call('sia_bird_send',[id(4),'mean','x y']),/غير معروف/);
 const g1=await call('sia_bird_send',[id(4),'good','خلّي بالك، المدير بيتكلم عنك كويس. ابسط يا عم!']);assert.ok(g1.id);
 await call('sia_bird_send',[id(4),'red',null]);await assert.rejects(()=>call('sia_bird_send',[id(4),'red',null]),/مستنيه بالفعل/);
 // a plain employee (nobody under him) has no bird
 await as(5);await assert.rejects(()=>call('sia_bird_report'),/للمديرين بس/);await assert.rejects(()=>call('sia_bird_send',[id(3),'good','شكرًا ليك']),/مش في فريقك/);

 // نورا opens the board: the bird's line (no sender name), and the red genie with her own numbers
 await as(4);me=await call('sia_me',[false]);assert.equal(me.inbox.length,2);assert.equal(me.red,true);assert.ok(me.stern,'red requested → stats come');
 assert.equal(me.inbox[0].body,'خلّي بالك، المدير بيتكلم عنك كويس. ابسط يا عم!');assert.equal(me.inbox[0].from,undefined);assert.equal(me.inbox[0].from_admin,undefined,'sender hidden');
 assert.equal(me.stern.late_days,1);assert.equal(me.stern.late_min,10);assert.equal(me.stern.overdue,3);assert.equal(me.stern.ignored,1);assert.equal(me.stern.mistakes,0);
 await call('sia_bird_seen',[g1.id,null]);await assert.rejects(()=>call('sia_bird_seen',[id(999),null]),/مش موجودة/);
 await call('sia_genie_log',['red_ack',null,'كان عندي ظرف في البيت']);me=await call('sia_me',[false]);assert.equal(me.red,false);assert.equal(me.inbox.length,0);
 // كريم cannot mark نورا's message
 await as(3);b=await call('sia_bird_report');assert.equal(by(104).red_reply,'كان عندي ظرف في البيت');
 assert.equal(b.sent.length,2);assert.ok(b.sent.every(s=>s.seen_at),'both seen');assert.equal(b.sent.find(s=>s.tone==='red').reply,'كان عندي ظرف في البيت');
 // the weekly red genie on her own (no request): p_stern true
 await as(5);me=await call('sia_me',[true]);assert.equal(me.stern.absent_days,1);assert.equal(me.can_bird,false);

 // «الغلطة على مين»: the accounts only; history line; then the bird and the red genie count it
 for(const n of [3,4,6]){await as(n);await assert.rejects(()=>call('sia_mistake_owner',['set',JSON.stringify({id:id(301),admin_id:id(4)})]),/للحسابات بس/);}
 await as(5);let mo=await call('sia_mistake_owner',['set',JSON.stringify({id:id(301),admin_id:id(4)})]);assert.equal(mo.name,'نورا');
 await assert.rejects(()=>call('sia_mistake_owner',['set',JSON.stringify({id:id(399),admin_id:id(4)})]),/مش موجود/);
 let hist=(await sql('select made_by,history from clinic_reception.error_reports where id=$1',[id(301)]))[0];assert.equal(hist.made_by,id(4));assert.equal(hist.history[0].step,'made_by');assert.equal(hist.history[0].note,'نورا');assert.equal(hist.history[0].by,id(5));
 await as(5);let got=await call('sia_mistake_owner',['get',JSON.stringify({ids:[id(301),id(302)]})]);assert.equal(got.find(x=>x.id===id(301)).name,'نورا');assert.equal(got.find(x=>x.id===id(302)).made_by,null);
 const ppl=await call('sia_mistake_owner',['people']);assert.ok(ppl.some(p=>p.name==='نورا'));
 await as(3);b=await call('sia_bird_report');assert.equal(by(104).mistakes,1);
 await as(4);assert.equal((await call('sia_me',[true])).stern.mistakes,1);
 // clearing it
 await as(5);await call('sia_mistake_owner',['set',JSON.stringify({id:id(301),admin_id:null})]);assert.equal((await sql('select made_by from clinic_reception.error_reports where id=$1',[id(301)]))[0].made_by,null);

 // GM: everyone (كريم too, with the 5 days without a punch and the absence), but not the owner overview
 await as(2);b=await call('sia_bird_report');assert.equal(b.scope,'all');assert.ok(by(105));assert.equal(by(105).no_punch_days,5);assert.equal(by(105).absent_days,1);assert.ok(by(104)&&by(107));
 assert.equal(by(108),undefined);await assert.rejects(()=>call('sia_owner_overview'),/للمالك بس/);
 await call('sia_bird_send',[id(5),'strict','الغياب كتر، والمدير بيسأل عليك. خلّي حضورك يتكلم عنك.']);

 // the owner: tasks waiting for his review, overdue to follow up, content waiting (with / without the design)
 await as(1);me=await call('sia_me',[false]);assert.equal(me.is_owner,true);assert.equal(me.can_bird,true);assert.equal(me.can_content,true);
 const ov=await call('sia_owner_overview');
 assert.deepEqual(ov.review.map(x=>x.id).sort(),[id(201),id(205)].sort());assert.equal(ov.review.find(x=>x.id===id(205)).who,'كريم');
 assert.deepEqual(ov.follow.map(x=>x.id).sort(),[id(202),id(204),id(209)].sort());
 assert.deepEqual(ov.content.map(x=>x.id).sort(),[id(401),id(402),id(403)].sort());assert.equal(ov.content.find(x=>x.id===id(401)).has_design,true);assert.equal(ov.content.find(x=>x.id===id(402)).has_design,false);
 // bird sees everybody but the owner himself
 b=await call('sia_bird_report');assert.equal(by(101),undefined);

 // rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261214990000_sia_genie_bird.rollback.sql','utf8'));
 assert.equal((await sql("select to_regclass('sia.genie_events') r"))[0].r,null);
 assert.equal((await sql("select count(*)::int n from information_schema.columns where table_name='error_reports' and column_name='made_by'"))[0].n,0);
 assert.equal((await sql("select count(*)::int n from pg_proc where proname like 'sia\\_%'"))[0].n,0);
 console.log('PASS sia genie + bird: own overdue tasks + ask + news, shown once a day, answers through the task functions (done → review), ignored count, bird scope (all / team any depth, not self, not ended), send only in scope + one pending red, sender hidden, red ack reaches the manager, mistake owner for the accounts only with history, owner overview super admin only, closed tables, guard, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
