// ci:fast
// 20261215300000 «الاجتماعات» (owner 2026-12-15 «ابدأ التنفيذ»): managers only (super admin / GM); import makes ordered steps + agreed /
// pending lines, matches «[name]» to an account (saved name → exact name → unique first name; «All» / «Unassigned» → nobody); the same
// notes link is not imported twice; assigning remembers the name; «ابعت المهام» makes ONE project and one task per assigned step through
// task_create_project / task_create (each person gets the usual notification), sending again only sends the new ones; ticking is for steps
// with no task; every step closed (ticked or task done / cancelled, through the trigger on tasks) → complete once for the one who added it,
// reopened when a task comes back; remove keeps the tasks; Google link is server only, token in the vault; closed tables; guard; rollback.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;grant usage on schema public to authenticated, service_role;
  create schema auth;create function auth.role() returns text language sql stable as $$select nullif(current_setting('test.role',true),'')$$;
  grant usage on schema auth to authenticated, service_role;grant execute on function auth.role() to authenticated, service_role;
  create schema vault;create table vault.secrets(id uuid primary key default gen_random_uuid(),name text unique,secret text,description text);
  create view vault.decrypted_secrets as select id,name,secret decrypted_secret from vault.secrets;
  create function vault.create_secret(s text,n text,d text) returns uuid language sql as $$insert into vault.secrets(name,secret,description) values(n,s,d) returning id$$;
  create function vault.update_secret(i uuid,s text) returns void language sql as $$update vault.secrets set secret=s where id=i$$;
  create table admins(id uuid primary key,email text not null,name text,role text,active boolean default true,user_id uuid,created_at timestamptz default now());
  create table admin_extra_roles(admin_id uuid,role text);
  create function my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function has_role(r text) returns boolean language sql stable as $$select exists(select 1 from admins where id=my_admin_id() and role=r and active)$$;
  create table task_projects(id uuid primary key default gen_random_uuid(),title text not null check(length(trim(title)) between 2 and 180),description text not null default '',created_by uuid,manager_id uuid);
  create table task_project_members(project_id uuid,admin_id uuid,role_name text,primary key(project_id,admin_id));
  create table tasks(id uuid primary key default gen_random_uuid(),project_id uuid not null references task_projects(id) on delete cascade,parent_task_id uuid,title text not null check(length(trim(title)) between 2 and 180),
   description text not null default '',expected_output text not null default '',assignee_id uuid not null,created_by uuid,status text not null default 'todo',priority text default 'normal',due_at timestamptz);
  create table task_notifications(id uuid primary key default gen_random_uuid(),recipient_id uuid,task_id uuid,kind text,message text);
  create function task_create_project(p_title text,p_description text,p_manager_id uuid,p_members jsonb) returns uuid language plpgsql security definer set search_path=public as $$declare v uuid;begin
   if not (has_role('super_admin') or has_role('general_manager')) then raise exception 'Not allowed to create projects';end if;
   insert into task_projects(title,description,created_by,manager_id) values(trim(p_title),coalesce(p_description,''),my_admin_id(),p_manager_id) returning id into v;
   insert into task_project_members values(v,p_manager_id,'manager');return v;end$$;
  create function task_create(p_project_id uuid,p_parent_task_id uuid,p_title text,p_description text,p_expected_output text,p_assignee_id uuid,p_due_at timestamptz,p_priority text) returns uuid language plpgsql security definer set search_path=public as $$declare v uuid;begin
   if not exists(select 1 from task_projects where id=p_project_id and manager_id=my_admin_id()) and not has_role('super_admin') then raise exception 'Not allowed to manage this project';end if;
   if not exists(select 1 from admins where id=p_assignee_id and active) then raise exception 'Assignee is not active';end if;
   insert into task_project_members values(p_project_id,p_assignee_id,'contributor') on conflict do nothing;
   insert into tasks(project_id,title,description,expected_output,assignee_id,created_by,due_at,priority) values(p_project_id,trim(p_title),coalesce(p_description,''),coalesce(p_expected_output,''),p_assignee_id,my_admin_id(),p_due_at,p_priority) returning id into v;
   insert into task_notifications(recipient_id,task_id,kind,message) values(p_assignee_id,v,'assigned','تم إسناد مهمة جديدة إليك: '||trim(p_title));return v;end$$;`);
 const id=n=>'64000000-0000-4000-8000-'+String(n).padStart(12,'0');
 for(const [n,r,nm,act] of [[1,'super_admin','محمد عبدالعال',true],[2,'general_manager','سامح',true],[3,'reception','Swnw Reception',true],[4,'designer','شروق شلتوت',true],
   [5,'content','زينة',true],[6,'reception','مريم أحمد',true],[7,'reception','مريم علي',true],[8,'reception','قديم',false]])
  await db.query('insert into admins(id,email,name,role,active) values($1,$2,$3,$4,$5)',[id(n),'a'+n+'@x.test',nm,r,act]);
 const M=fs.readFileSync('supabase/migrations/20261215300000_meetings_notes_checklist.sql','utf8');await db.exec(M);
 await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 const as=async(n,role)=>{await db.exec('reset role');await db.query("select set_config('test.admin',$1,false),set_config('test.role',$2,false)",[n?id(n):'',role||'authenticated']);await db.exec('set role '+(role==='service_role'?'service_role':'authenticated'));};
 const call=async(fn,args=[])=>{const ph=args.map((_,i)=>'$'+(i+1)).join(',');return (await db.query(`select public.${fn}(${ph}) r`,args)).rows[0].r;};
 const sql=async(q,a)=>{await db.exec('reset role');return (await db.query(q,a)).rows;};
 const DOC='1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-ab';
 const P={title:'اجتماع الإدارة الأسبوعي',held_at:'2026-12-13T16:01:00Z',notes_url:'https://docs.google.com/document/d/'+DOC+'/edit',doc_id:DOC,summary:'ملخص قصير',
  steps:[{title:'مراجعة جدول الحجوزات',detail:'تراجع حجوزات الأسبوع الجاي',owner:'Swnw Reception'},{title:'تصميم بوست العروض',detail:'',owner:'shrouk shaltout'},
   {title:'تجهيز سكريبت الريل',detail:'',owner:'زينة'},{title:'متابعة المرضى',detail:'',owner:'مريم'},{title:'كل الفريق يحضر التدريب',detail:'',owner:'All'},{title:'تحديث الأسعار',detail:'',owner:'Unassigned'},{title:'x',owner:'All'}],
  agreed:[{title:'تقليل وقت الانتظار',detail:'اتفقنا على 15 دقيقة بالكتير'}],pending:[{title:'ميزانية الإعلانات',detail:'محتاجة نقاش تاني'}]};

 // nobody / employees refused; tables closed
 await as(null);await assert.rejects(()=>call('meeting_list'),/سجل الدخول/);
 await as(3);await assert.rejects(()=>call('meeting_list'),/للمديرين بس/);await assert.rejects(()=>call('meeting_import',[JSON.stringify(P)]),/للمديرين بس/);
 await assert.rejects(()=>db.query('select * from meetings.meetings'),/permission denied/);
 await assert.rejects(()=>call('meeting_google_token'),/permission denied/);await assert.rejects(()=>call('meeting_google_begin',[id(1)]),/permission denied/);

 // import (GM): ordered steps, agreed / pending, matching
 await as(2);await assert.rejects(()=>call('meeting_import',[JSON.stringify({title:'فاضي',steps:[],agreed:[],pending:[]})]),/مالقيتش خطوات/);
 await assert.rejects(()=>call('meeting_import',[JSON.stringify({title:'لينك غلط',doc_id:'bad id!',steps:[{title:'خطوة'}]})]),/لينك الملخص مش مفهوم/);
 const imp=await call('meeting_import',[JSON.stringify(P)]);assert.equal(imp.existing,false);
 const again=await call('meeting_import',[JSON.stringify(P)]);assert.equal(again.existing,true);assert.equal(again.id,imp.id,'same link → same meeting');
 let m=await call('meeting_detail',[imp.id]);const steps=()=>m.items.filter(i=>i.kind==='step');
 assert.deepEqual(steps().map(s=>s.title),['مراجعة جدول الحجوزات','تصميم بوست العروض','تجهيز سكريبت الريل','متابعة المرضى','كل الفريق يحضر التدريب','تحديث الأسعار'],'in order, the 1-letter one dropped');
 assert.deepEqual(steps().map(s=>s.sort_order),[1,2,3,4,5,6]);
 assert.equal(steps()[0].assignee_id,id(3),'exact account name');assert.equal(steps()[0].assignee_name,'Swnw Reception');
 assert.equal(steps()[1].assignee_id,null,'english name with no saved match');assert.equal(steps()[2].assignee_id,id(5),'exact arabic name');
 assert.equal(steps()[3].assignee_id,null,'two مريم → not guessed');assert.equal(steps()[4].assignee_id,null);assert.equal(steps()[4].generic,true);assert.equal(steps()[5].generic,true);
 assert.equal(m.items.find(i=>i.kind==='agreed').detail,'اتفقنا على 15 دقيقة بالكتير');assert.equal(m.items.find(i=>i.kind==='pending').title,'ميزانية الإعلانات');
 assert.equal(m.completed_at,null);assert.equal(m.created_by_name,'سامح');
 let L=await call('meeting_list');assert.equal(L.length,1);assert.equal(L[0].steps,6);assert.equal(L[0].closed,0);assert.equal(L[0].tasks,0);

 // assign: remembered for the next meeting; inactive refused
 const s2=steps()[1].id,s4=steps()[3].id,s5=steps()[4].id,s6=steps()[5].id,s1=steps()[0].id,s3=steps()[2].id;
 await assert.rejects(()=>call('meeting_assign',[s2,id(8)]),/مش نشط/);
 let a=await call('meeting_assign',[s2,id(4)]);assert.equal(a.assignee_name,'شروق شلتوت');
 assert.equal((await sql("select admin_id from meetings.person_aliases where alias='shrouk shaltout'"))[0].admin_id,id(4));
 await as(2);await call('meeting_assign',[s4,id(6)]);await call('meeting_assign',[s5,id(1)]);
 assert.equal((await sql("select count(*)::int n from meetings.person_aliases where alias='all'"))[0].n,0,'«All» is never remembered');
 // next meeting: «shrouk shaltout» and «مريم» now match
 const imp2=await call('meeting_import',[JSON.stringify({title:'اجتماع المحتوى',steps:[{title:'بوست جديد',owner:'Shrouk  Shaltout'},{title:'رد على الرسايل',owner:'مريم'}]})]);
 const m2=await call('meeting_detail',[imp2.id]);assert.equal(m2.items[0].assignee_id,id(4),'saved name, spaces/case ignored');assert.equal(m2.items[1].assignee_id,id(6));
 assert.match(m2.title,/اجتماع المحتوى/);

 // ticking: only steps without a task
 await as(2);let c=await call('meeting_check',[s6,true]);assert.equal(c.done,true);assert.equal(c.complete,false);

 // send tasks: one project, one task per assigned step, the usual notification; again → only new ones
 await assert.rejects(()=>call('meeting_send_tasks',[imp.id,'2020-01-01T00:00:00Z']),/ميعاد التسليم فات/);
 const due=new Date(Date.now()+3*864e5).toISOString();
 let snd=await call('meeting_send_tasks',[imp.id,due]);assert.equal(snd.sent,5,'reception, شروق, زينة, مريم, the owner for «All»');
 const tk=await sql('select t.id,t.title,t.assignee_id,t.description,t.due_at,p.title pt,p.manager_id from tasks t join task_projects p on p.id=t.project_id order by t.title');
 assert.equal(new Set(tk.map(x=>x.pt)).size,1,'one project');assert.match(tk[0].pt,/^اجتماع: اجتماع الإدارة الأسبوعي — 2026-12-13$/);assert.equal(tk[0].manager_id,id(2));
 const rec=tk.find(x=>x.assignee_id===id(3));assert.equal(rec.title,'مراجعة جدول الحجوزات');assert.match(rec.description,/تراجع حجوزات الأسبوع الجاي\n\nمن اجتماع «اجتماع الإدارة الأسبوعي» \(2026-12-13\)، الخطوة رقم 1\./);
 assert.ok(rec.due_at);assert.equal((await sql("select count(*)::int n from task_notifications where kind='assigned'"))[0].n,5);
 await as(2);await assert.rejects(()=>call('meeting_send_tasks',[imp.id,null]),/مفيش خطوات ليها مسؤول/);
 await assert.rejects(()=>call('meeting_assign',[s1,id(6)]),/اتبعتت خلاص/);await assert.rejects(()=>call('meeting_check',[s1,true]),/ليها مهمة/);
 await assert.rejects(()=>call('meeting_item_remove',[s1]),/ليه مهمة/);
 L=await call('meeting_list');assert.equal(L.find(x=>x.id===imp.id).tasks,5);

 // tracking: tasks move → the meeting follows (trigger); all closed → complete, shown once to the one who added it
 const tid=n=>tk.find(x=>x.assignee_id===id(n)).id;
 await sql("update tasks set status='in_progress' where id=$1",[tid(3)]);await as(2);m=await call('meeting_detail',[imp.id]);
 assert.equal(steps()[0].task_status,'in_progress');assert.equal(steps()[0].closed,false);
 await sql("update tasks set status='done' where assignee_id in ($1,$2,$3,$4)",[id(3),id(4),id(5),id(6)]);
 assert.equal((await sql('select completed_at from meetings.meetings where id=$1',[imp.id]))[0].completed_at,null,'the «All» task is still open');
 await sql("update tasks set status='cancelled' where assignee_id=$1",[id(1)]);
 assert.ok((await sql('select completed_at from meetings.meetings where id=$1',[imp.id]))[0].completed_at,'trigger marked it complete');
 await as(1);assert.deepEqual(await call('meeting_done_unseen'),[],'only for the one who added it');
 await as(2);let un=await call('meeting_done_unseen');assert.equal(un.length,1);assert.equal(un[0].title,'اجتماع الإدارة الأسبوعي');
 await call('meeting_seen',[imp.id]);assert.deepEqual(await call('meeting_done_unseen'),[]);
 L=await call('meeting_list');assert.equal(L.find(x=>x.id===imp.id).closed,6);
 // a task comes back → not complete anymore; done again → shown again
 await sql("update tasks set status='revision' where id=$1",[tid(4)]);assert.equal((await sql('select completed_at from meetings.meetings where id=$1',[imp.id]))[0].completed_at,null);
 await sql("update tasks set status='done' where id=$1",[tid(4)]);await as(2);assert.equal((await call('meeting_done_unseen')).length,1);
 // the ticked step unticked → open
 await as(2);c=await call('meeting_check',[s6,false]);assert.equal(c.complete,false);c=await call('meeting_check',[s6,true]);assert.equal(c.complete,true);

 // remove a step with no task; the meeting (creator or owner only); tasks stay
 await as(2);const m2s=(await call('meeting_detail',[imp2.id])).items[1].id;let r=await call('meeting_item_remove',[m2s]);assert.equal(r.complete,false);
 await as(1);r=await call('meeting_remove',[imp2.id]);assert.equal(r.tasks_kept,0);
 await as(2);r=await call('meeting_remove',[imp.id]);assert.equal(r.tasks_kept,5);assert.equal((await sql('select count(*)::int n from tasks'))[0].n,5,'tasks stay');
 await assert.rejects(()=>call('meeting_detail',[imp.id]),/مش موجود/);

 // Google link: begin / finish / token are server only; status for managers; unlink super admin only
 await as(2);let g=await call('meeting_google_status');assert.equal(g.linked,false);assert.equal(g.can_link,false);
 await as(null,'service_role');await assert.rejects(()=>call('meeting_google_begin',[id(2)]),/للمالك/);
 const nonce=await call('meeting_google_begin',[id(1)]);
 await assert.rejects(()=>call('meeting_google_finish',[nonce,'reception@x.test','']),/صلاحية دايمة/);
 const f=await call('meeting_google_finish',[nonce,'Reception@X.test','rt-123']);assert.equal(f.email,'reception@x.test');
 await assert.rejects(()=>call('meeting_google_finish',[nonce,'reception@x.test','rt-9']),/انتهى/,'one use');
 assert.equal(await call('meeting_google_token'),'rt-123');
 await as(2);g=await call('meeting_google_status');assert.equal(g.linked,true);assert.equal(g.email,'reception@x.test');assert.equal(g.token,undefined);
 await assert.rejects(()=>call('meeting_google_unlink'),/للمالك بس/);
 await as(1);assert.equal((await call('meeting_google_status')).can_link,true);await call('meeting_google_unlink');
 assert.equal((await sql("select count(*)::int n from vault.secrets where name='swnw_meetings_google'"))[0].n,0);

 // rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261215300000_meetings_notes_checklist.rollback.sql','utf8'));
 assert.equal((await sql("select to_regclass('meetings.meetings') r"))[0].r,null);
 assert.equal((await sql("select count(*)::int n from pg_proc where proname like 'meeting\\_%'"))[0].n,0);
 assert.equal((await sql("select count(*)::int n from pg_trigger where tgname='meetings_task_status'"))[0].n,0);
 await sql("update tasks set status='todo'");
 console.log('PASS meetings: managers only, ordered steps + agreed / pending, name matching (saved → exact → unique first name, All / Unassigned nobody), same link once, assign remembers, one project + one task per assigned step with the usual notification, tick only steps without a task, trigger keeps completion (complete once, reopened when a task comes back), remove keeps tasks, Google link server only with the token in the vault, closed tables, guard, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
