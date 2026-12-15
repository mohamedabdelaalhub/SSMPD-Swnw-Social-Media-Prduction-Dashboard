// ci:fast
// 20261215700000 «الاجتماعات» الجزء التاني (owner 2026-12-15, the approved sample screens 1, 2, 3, 6): managers set a meeting (title,
// kind, Egypt time, length, repeat, Meet link only, invitees, agenda); every invited person gets the invite, a day-before reminder
// («لسه ما ردّيتش» for no answer), 15 minutes before and «بدأ دلوقتي» (those who said no only the invite); «هحضر» / «معتذر» needs a
// reason; at the start the popup stays until join / late (back in 5 minutes) / absent with a reason; the manager sees who came and how
// late; changing the time re-sends; cancel tells everyone; a repeating meeting makes the next one when it ends; no Gemini summary 2 hours
// after → the organizer is reminded; the summary links; «فكّر المتأخرين» sends the usual overdue task notice; the bell gets «📅» lines;
// only invited people see a meeting; closed tables; guard; rollback (the bell goes back).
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
  create table task_projects(id uuid primary key default gen_random_uuid(),title text not null,description text not null default '',created_by uuid,manager_id uuid);
  create table tasks(id uuid primary key default gen_random_uuid(),project_id uuid references task_projects(id) on delete cascade,parent_task_id uuid,title text not null,
   description text not null default '',expected_output text not null default '',assignee_id uuid not null,created_by uuid,status text not null default 'todo',priority text default 'normal',due_at timestamptz);
  create table task_notifications(id uuid primary key default gen_random_uuid(),recipient_id uuid,task_id uuid,kind text,message text,reference_date date not null default current_date,unique(recipient_id,task_id,kind,reference_date));
  create function task_create_project(p_title text,p_description text,p_manager_id uuid,p_members jsonb) returns uuid language sql as $$select gen_random_uuid()$$;
  create function task_create(p_project_id uuid,p_parent_task_id uuid,p_title text,p_description text,p_expected_output text,p_assignee_id uuid,p_due_at timestamptz,p_priority text) returns uuid language sql as $$select gen_random_uuid()$$;
  create table personal_notice_reads(admin_id uuid,notice_key text,primary key(admin_id,notice_key));
  create function personal_home_inbox() returns jsonb language sql stable as $$select jsonb_build_object('notices',jsonb_build_array(jsonb_build_object('key','task:1','type','task','id','x','at',now()-interval '1 hour','message','مهمة','read',false)),'unread',1,'limited',false)$$;
  grant execute on function personal_home_inbox() to authenticated;`);
 const id=n=>'65000000-0000-4000-8000-'+String(n).padStart(12,'0');
 for(const [n,r,nm,act] of [[1,'super_admin','محمد عبدالعال',true],[2,'general_manager','سامح',true],[3,'reception','مريم',true],[4,'designer','شروق',true],
   [5,'content','زينة',true],[6,'reception','قديم',false],[7,'ai_assistant','إنستنكت',true]])
  await db.query('insert into admins(id,email,name,role,active) values($1,$2,$3,$4,$5)',[id(n),'a'+n+'@x.test',nm,r,act]);
 await db.query("insert into admin_extra_roles values($1,'nursing')",[id(3)]);
 await db.exec(fs.readFileSync('supabase/migrations/20261215300000_meetings_notes_checklist.sql','utf8'));
 const B=fs.readFileSync('supabase/migrations/20261215700000_meetings_schedule_invites.sql','utf8');await db.exec(B);
 await assert.rejects(()=>db.exec(B),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 const as=async(n)=>{await db.exec('reset role');await db.query("select set_config('test.admin',$1,false),set_config('test.role','authenticated',false)",[n?id(n):'']);await db.exec('set role authenticated');};
 const call=async(fn,args=[])=>{const ph=args.map((_,i)=>'$'+(i+1)).join(',');return (await db.query(`select public.${fn}(${ph}) r`,args)).rows[0].r;};
 const sql=async(q,a)=>{await db.exec('reset role');return (await db.query(q,a)).rows;};
 const tick=async()=>(await sql('select meetings.tick() r'))[0].r;
 const notes=async(n)=>(await sql('select kind,message from meetings.notices where admin_id=$1 order by at,kind',[id(n)]));
 const IN=(h)=>new Date(Date.now()+h*36e5).toISOString();
 const MEET='https://meet.google.com/abc-defg-hij';

 // who: managers set meetings; employees can't; tables closed
 await as(null);await assert.rejects(()=>call('meeting_my'),/سجل الدخول/);
 await as(3);await assert.rejects(()=>call('meeting_schedules'),/للمديرين بس/);await assert.rejects(()=>call('meeting_schedule_options'),/للمديرين بس/);
 await assert.rejects(()=>call('meeting_schedule_save',[JSON.stringify({title:'x x',starts_at:IN(30),invitees:[id(3)]})]),/للمديرين بس/);
 await assert.rejects(()=>db.query('select * from meetings.schedules'),/permission denied/);await assert.rejects(()=>db.query('select * from meetings.notices'),/permission denied/);
 assert.deepEqual(await call('meeting_my'),{notices:[],live:[]});

 // options: active people with their roles (not the AI account), carry from the last summary
 await as(2);await call('meeting_import',[JSON.stringify({title:'اجتماع 13 ديسمبر',held_at:'2026-12-13T16:00:00Z',steps:[{title:'خطوة أولى',owner:'مريم'},{title:'خطوة تانية',owner:'زينة'}],pending:[{title:'ميزانية الإعلانات'}]})]);
 let o=await call('meeting_schedule_options');assert.deepEqual(o.people.map(p=>p.name).sort(),['زينة','سامح','شروق','محمد عبدالعال','مريم'].sort());
 assert.deepEqual(o.people.find(p=>p.name==='مريم').roles.sort(),['nursing','reception']);
 assert.equal(o.carry.open,2);assert.deepEqual(o.carry.pending,['ميزانية الإعلانات']);

 // save: checks
 const base={title:'اجتماع المقترحات والمتابعة',kind:'proposals',starts_at:IN(30),duration_min:60,repeat:'none',meet_url:MEET,agenda:['الباقات وعروض الليزر',' ','تبسيط شاشات الاستقبال'],gemini:true,invitees:[id(3),id(4),id(5)]};
 await assert.rejects(()=>call('meeting_schedule_save',[JSON.stringify({...base,title:' '})]),/اكتب عنوان/);
 await assert.rejects(()=>call('meeting_schedule_save',[JSON.stringify({...base,starts_at:''})]),/اليوم والساعة/);
 await assert.rejects(()=>call('meeting_schedule_save',[JSON.stringify({...base,starts_at:IN(-2)})]),/فات/);
 await assert.rejects(()=>call('meeting_schedule_save',[JSON.stringify({...base,meet_url:'https://evil.example/meet'})]),/جوجل ميت/);
 await assert.rejects(()=>call('meeting_schedule_save',[JSON.stringify({...base,invitees:[]})]),/مين المدعوين/);
 await assert.rejects(()=>call('meeting_schedule_save',[JSON.stringify({...base,invitees:[id(6)]})]),/مش نشط/);
 const sv=await call('meeting_schedule_save',[JSON.stringify(base)]);assert.equal(sv.invited,3);assert.equal(sv.notified,3,'the organizer gets no invite');
 const S1=sv.id;
 assert.equal((await notes(3))[0].kind,'invite');assert.match((await notes(3))[0].message,/عندك اجتماع مع الإدارة: «اجتماع المقترحات والمتابعة» .+ · \d{1,2}:\d{2} [صم]$/);
 assert.equal((await notes(2)).length,0);
 let L=await call('meeting_schedules');assert.equal(L.length,1);assert.equal(L[0].invited,4);assert.equal(L[0].yes,1,'the organizer counts as coming');
 assert.deepEqual(L[0].agenda,['الباقات وعروض الليزر','تبسيط شاشات الاستقبال']);assert.equal(L[0].kind_txt,'مقترحات');assert.equal(L[0].carry.open,2);

 // employee: sees the invite card, answers; «معتذر» needs a reason; another employee's meeting is not theirs
 await as(3);let my=await call('meeting_my');assert.equal(my.notices.length,1);assert.equal(my.notices[0].kind,'invite');assert.equal(my.live.length,0);
 let inv=await call('meeting_invite',[S1]);assert.equal(inv.invited_me,true);assert.equal(inv.mine.rsvp,'none');assert.equal(inv.created_by_name,'سامح');assert.equal(inv.calendar_event_id,undefined);
 await assert.rejects(()=>call('meeting_rsvp',[S1,false,'']),/سبب الاعتذار/);
 let rv=await call('meeting_rsvp',[S1,false,'عندي كشف في نفس الوقت']);assert.equal(rv.rsvp,'no');
 assert.equal((await call('meeting_my')).notices.length,0,'answered → the card goes');
 await as(4);await call('meeting_rsvp',[S1,true]);
 await as(1);assert.equal((await call('meeting_invite',[S1])).invited_me,false,'a manager can look');await assert.rejects(()=>call('meeting_rsvp',[S1,true]),/مش ليك/);
 await as(7);await assert.rejects(()=>call('meeting_invite',[S1]),/مش ليك/);
 await as(7);await assert.rejects(()=>call('meeting_join',[S1]),/مش ليك/);
 await as(2);let D=await call('meeting_schedule_detail',[S1]);
 const row=n=>D.invites.find(v=>v.admin_id===id(n));
 assert.equal(row(3).rsvp,'no');assert.equal(row(3).rsvp_reason,'عندي كشف في نفس الوقت');assert.equal(row(4).rsvp,'yes');assert.equal(row(5).rsvp,'none');assert.equal(row(2).organizer,true);

 // reminders: a day before (only those not saying no; «لسه ما ردّيتش» for no answer), 15 minutes, start
 await sql("update meetings.schedules set starts_at=now()+interval '20 hours', created_at=now()-interval '2 days' where id=$1",[S1]);
 await tick();await tick();
 assert.deepEqual((await notes(5)).map(x=>x.kind),['invite','day']);assert.match((await notes(5))[1].message,/بكرة .+لسه ما ردّيتش/);
 assert.doesNotMatch((await notes(4)).find(x=>x.kind==='day').message,/لسه ما ردّيتش/);
 assert.equal((await notes(3)).filter(x=>x.kind==='day').length,0,'said no → no reminders');
 await sql("update meetings.schedules set starts_at=now()+interval '10 minutes' where id=$1",[S1]);await tick();
 assert.match((await notes(4)).find(x=>x.kind==='soon').message,/كمان ربع ساعة/);assert.ok((await notes(2)).find(x=>x.kind==='soon'),'the organizer too');
 // the start: popup for those coming, not for who said no
 await sql("update meetings.schedules set starts_at=now()-interval '2 minutes' where id=$1",[S1]);await tick();
 assert.ok((await notes(5)).find(x=>x.kind==='start'));assert.equal((await notes(3)).filter(x=>x.kind==='start').length,0);
 await as(3);assert.equal((await call('meeting_my')).live.length,0,'said no → no popup');
 await as(5);my=await call('meeting_my');assert.equal(my.live.length,1);assert.equal(my.live[0].meet_url,MEET);assert.equal(my.live[0].invited,4);assert.equal(my.live[0].inside,0);
 assert.equal(my.notices.filter(n=>n.kind==='start').length,0,'start is the popup, not a corner card');
 // late → back after 5 minutes; join → saved with how late
 await call('meeting_late',[S1]);assert.equal((await call('meeting_my')).live.length,0,'snoozed');
 await sql("update meetings.invites set snooze_until=now()-interval '1 second' where admin_id=$1",[id(5)]);await as(5);assert.equal((await call('meeting_my')).live.length,1,'back after 5 minutes');
 let j=await call('meeting_join',[S1]);assert.equal(j.meet_url,MEET);assert.equal((await call('meeting_my')).live.length,0);
 await as(4);await assert.rejects(()=>call('meeting_absent',[S1,'']),/اكتب السبب/);await call('meeting_absent',[S1,'الكهربا قطعت']);assert.equal((await call('meeting_my')).live.length,0);
 await as(2);my=await call('meeting_my');assert.equal(my.live.length,1);assert.equal(my.live[0].organizer,true);assert.equal(my.live[0].inside,1);
 D=await call('meeting_schedule_detail',[S1]);assert.ok(row(5).joined_at);assert.equal(row(5).late_min,2);assert.equal(row(5).late_note,'هتأخر 5 دقايق');assert.equal(row(5).rsvp,'yes','joining answers yes');
 assert.equal(row(4).absent_reason,'الكهربا قطعت');assert.equal(D.joined,1);assert.equal(D.no,2);
 await assert.rejects(()=>call('meeting_schedule_cancel',[S1]),/بدأ خلاص/);

 // no summary 2 hours after the end → the organizer (once); linking the summary closes it
 await sql("update meetings.schedules set starts_at=now()-interval '4 hours' where id=$1",[S1]);await tick();await tick();
 assert.equal((await notes(2)).filter(x=>x.kind==='no_summary').length,1);assert.match((await notes(2)).find(x=>x.kind==='no_summary').message,/مالقيتش ملخص جيميناي/);
 await as(2);await assert.rejects(()=>call('meeting_schedule_save',[JSON.stringify({...base,id:S1})]),/خلص/);
 const sm=(await sql('select id from meetings.meetings limit 1'))[0].id;await call('meeting_schedule_link',[S1,sm]);
 D=await call('meeting_schedule_detail',[S1]);assert.equal(D.summary.title,'اجتماع 13 ديسمبر');assert.equal((await call('meeting_my')).notices.filter(n=>n.kind==='no_summary').length,0);

 // change the time → re-sent to everyone; new person gets the invite; removed person loses it
 await as(2);const S2=(await call('meeting_schedule_save',[JSON.stringify({...base,title:'اجتماع التدريب',kind:'training',invitees:[id(3),id(4)]})])).id;
 await as(3);const n3=(await call('meeting_my')).notices.map(n=>n.id);await call('meeting_notice_done',[n3]);assert.equal((await call('meeting_my')).notices.length,0);
 await as(2);let ch=await call('meeting_schedule_save',[JSON.stringify({...base,id:S2,title:'اجتماع التدريب',kind:'training',starts_at:IN(50),invitees:[id(3),id(5)]})]);
 assert.equal(ch.moved,true);assert.equal(ch.added,1);
 await as(3);my=await call('meeting_my');assert.equal(my.notices.length,1);assert.match(my.notices[0].message,/اتغيّر اجتماع «اجتماع التدريب»: بقى/);
 await as(5);assert.deepEqual((await call('meeting_my')).notices.filter(n=>n.schedule_id===S2).map(n=>n.kind),['invite'],'new person: the invite, not «changed»');
 await as(4);await assert.rejects(()=>call('meeting_invite',[S2]),/مش ليك/);
 // cancel tells everyone
 await as(2);let cn=await call('meeting_schedule_cancel',[S2]);assert.equal(cn.notified,2);
 await as(5);assert.match((await call('meeting_my')).notices.find(n=>n.schedule_id===S2).message,/اتلغى اجتماع/);await assert.rejects(()=>call('meeting_rsvp',[S2,true]),/اتلغى/);

 // repeating: when it ends the next one is made (same people, link), with an invite; only once
 await as(2);const S3=(await call('meeting_schedule_save',[JSON.stringify({...base,title:'اجتماع أسبوعي',repeat:'biweekly',invitees:[id(3),id(5)]})])).id;
 await sql("update meetings.schedules set starts_at=now()-interval '2 hours', gemini=false where id=$1",[S3]);
 let t=await tick();assert.equal(t.made,1);t=await tick();assert.equal(t.made,0);
 const nx=(await sql('select * from meetings.schedules where previous_id=$1',[S3]))[0];
 assert.ok(new Date(nx.starts_at)>new Date());assert.equal(nx.meet_url,MEET);assert.equal(nx.repeat,'biweekly');
 assert.equal((await sql('select count(*)::int n from meetings.invites where schedule_id=$1',[nx.id]))[0].n,3);
 assert.ok((await notes(5)).find(x=>x.message.includes('اجتماع أسبوعي')&&x.kind==='invite'));
 await as(2);D=await call('meeting_schedule_detail',[S3]);assert.equal(D.next.id,nx.id);

 // the bell: «📅» lines merged into personal_home_inbox; read through personal_notice_reads
 await as(5);let ib=await call('personal_home_inbox');const mt=ib.notices.filter(n=>n.type==='meeting');assert.ok(mt.length>=2);assert.ok(mt[0].message.startsWith('📅 '));
 assert.ok(ib.notices.some(n=>n.key==='task:1'),'the old notices stay');assert.equal(ib.unread,ib.notices.filter(n=>!n.read).length);

 // «فكّر المتأخرين»: overdue task notice once a day for late meeting tasks
 const mid=(await sql('select id from meetings.meetings limit 1'))[0].id;
 await sql("insert into task_projects(id,title) values('65000000-0000-4000-8000-00000000aaaa','اجتماع')");
 const tk=await sql(`insert into tasks(project_id,title,assignee_id,status,due_at) values('65000000-0000-4000-8000-00000000aaaa','خطوة أولى',$1,'in_progress',now()-interval '1 day'),
   ('65000000-0000-4000-8000-00000000aaaa','خطوة تانية',$2,'done',now()-interval '1 day') returning id`,[id(3),id(5)]);
 await sql("update meetings.items set task_id=$1 where meeting_id=$2 and sort_order=1 and kind='step'",[tk[0].id,mid]);
 await sql("update meetings.items set task_id=$1 where meeting_id=$2 and sort_order=2 and kind='step'",[tk[1].id,mid]);
 await as(3);await assert.rejects(()=>call('meeting_nudge_late',[mid]),/للمديرين بس/);
 await as(2);let nu=await call('meeting_nudge_late',[mid]);assert.equal(nu.sent,1,'only the late, not done');nu=await call('meeting_nudge_late',[mid]);assert.equal(nu.sent,0,'once a day');
 assert.match((await sql("select message from task_notifications where kind='overdue'"))[0].message,/تذكير من الإدارة/);

 // rollback: tables and functions gone, the bell back to the old function
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261215700000_meetings_schedule_invites.rollback.sql','utf8'));
 assert.equal((await sql("select to_regclass('meetings.schedules') r"))[0].r,null);assert.ok((await sql("select to_regclass('meetings.meetings') r"))[0].r,'part 1 stays');
 assert.equal((await sql("select count(*)::int n from pg_proc where proname in ('meeting_my','meeting_schedule_save','inbox_merge','home_inbox_before_meetings')"))[0].n,0);
 await as(5);ib=await call('personal_home_inbox');assert.deepEqual(ib.notices.map(n=>n.key),['task:1']);
 console.log('PASS meetings schedule: managers only, Meet links only, invites (not the organizer), rsvp with a reason, day / 15 min / start reminders (no answer flagged, «no» skipped), popup until join / late (5 min) / absent with reason, join time and lateness for the manager, time change re-sends, cancel, repeat makes the next one once, no-summary reminder once, link summary, late-task nudge once a day, bell lines, only invited people, closed tables, guard, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
