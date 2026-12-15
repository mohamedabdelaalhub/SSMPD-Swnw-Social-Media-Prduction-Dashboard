// ci:fast
// 20261215400000 «طلب تعديل» (owner approved building it 2026-12-15, Muse's note): any signed-in employee submits (10–2000 letters,
// optional png/jpeg screenshot in his OWN folder that really exists, used once); the server records name, branch, time; 20 a day per
// employee (Cairo day); an employee sees only his own; the managers (super admin / GM, also as an extra role) list all, filter by status,
// change status (reject needs a reason; history kept), re-send the e-mail; the mail queue is server only (claim → token → result; a stale
// token is ignored; failed stays saved and is re-sendable); the e-mail carries the FULL text (line breaks kept) with long digit runs masked; closed tables; storage policies;
// re-apply guard; rollback.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;grant usage on schema public to authenticated, service_role;
  create schema auth;create function auth.role() returns text language sql stable as $$select nullif(current_setting('test.role',true),'')$$;
  grant usage on schema auth to authenticated, service_role;grant execute on function auth.role() to authenticated, service_role;
  create table admins(id uuid primary key,email text not null,name text,role text,active boolean default true,user_id uuid,created_at timestamptz default now());
  create table admin_extra_roles(admin_id uuid,role text);
  create function my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from admins where id=my_admin_id() and role=r and active)
    or exists(select 1 from admin_extra_roles where admin_id=my_admin_id() and role=r)$$;
  create table inventory_branches(id uuid primary key,name text);
  create schema clinic_people;create table clinic_people.jobs(id uuid primary key,title_ar text);
  create table clinic_people.people(id uuid primary key default gen_random_uuid(),admin_id uuid unique,full_name text,job_title text not null default '',job_id uuid);
  insert into clinic_people.jobs values('a0000000-0000-4000-8000-000000000001','مصمم جرافيك');
  insert into inventory_branches values('b0000000-0000-4000-8000-000000000001','سونو — حدائق الأهرام'),('b0000000-0000-4000-8000-000000000002','زمزم');
  create function active_branch_id() returns uuid language sql stable as $$select nullif(current_setting('test.branch',true),'')::uuid$$;
  create schema storage;grant usage on schema storage to authenticated;
  create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
  create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text,name text,owner uuid);
  alter table storage.objects enable row level security;grant select,insert on storage.objects to authenticated;`);
 const id=n=>'65000000-0000-4000-8000-'+String(n).padStart(12,'0');
 for(const [n,r,nm] of [[1,'super_admin','محمد عبدالعال'],[2,'general_manager','سامح'],[3,'reception','مريم أحمد'],[4,'designer','شروق'],[5,'reception','مدير بدور إضافي']])
  await db.query('insert into admins(id,email,name,role) values($1,$2,$3,$4)',[id(n),'a'+n+'@x.test',nm,r]);
 await db.query("insert into admin_extra_roles values($1,'general_manager')",[id(5)]);
 // HR files: 3 has full name + typed job title; 4 has a job from the catalog only; 2 has none (account name used)
 await db.query("insert into clinic_people.people(admin_id,full_name,job_title) values($1,'مريم أحمد محمود السيد','موظفة استقبال')",[id(3)]);
 await db.query("insert into clinic_people.people(admin_id,full_name,job_id) values($1,'شروق محمد شلتوت','a0000000-0000-4000-8000-000000000001')",[id(4)]);
 const M=fs.readFileSync('supabase/migrations/20261215400000_modification_requests.sql','utf8');await db.exec(M);
 await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 const as=async(n,role,branch)=>{await db.exec('reset role');await db.query("select set_config('test.admin',$1,false),set_config('test.role',$2,false),set_config('test.branch',$3,false)",[n?id(n):'',role||'authenticated',branch||'']);await db.exec('set role '+(role==='service_role'?'service_role':'authenticated'));};
 const call=async(fn,args=[])=>{const ph=args.map((_,i)=>'$'+(i+1)).join(',');return (await db.query(`select public.${fn}(${ph}) r`,args)).rows[0].r;};
 const sql=async(q,a)=>{await db.exec('reset role');return (await db.query(q,a)).rows;};
 const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
 const P=o=>JSON.stringify(Object.assign({body:'زرار الحفظ في شاشة الخزينة مش بيشتغل لما أدوس عليه',screen:'reception_services',screen_label:'خدمات العيادات الخارجية'},o||{}));

 // bucket private, 2 MB, png / jpeg
 const b=(await sql("select * from storage.buckets where id='modification-requests'"))[0];
 assert.equal(b.public,false);assert.equal(Number(b.file_size_limit),2097152);assert.deepEqual(b.allowed_mime_types,['image/png','image/jpeg']);

 // nobody signed in refused; tables + mail RPCs closed to clients
 await as(null);await assert.rejects(()=>call('modification_request_submit',[P()]),/سجل الدخول/);await assert.rejects(()=>call('modification_request_mine'),/سجل الدخول/);
 await as(3);await assert.rejects(()=>db.query('select * from modreq.requests'),/permission denied/);
 await assert.rejects(()=>call('modification_request_mail_claim',[U(1)]),/permission denied/);
 await assert.rejects(()=>call('modification_request_mail_result',[U(1),U(2),true,null]),/permission denied/);
 await assert.rejects(()=>call('modification_request_list',[null]),/للمالك والإدارة بس/);
 await assert.rejects(()=>call('modification_request_set_status',[U(1),'done','']),/للمالك والإدارة بس/);
 await assert.rejects(()=>call('modification_request_requeue',[U(1)]),/للمالك والإدارة بس/);

 // submit: text checks, server-recorded name / branch / time, screen key sanitised
 await as(3,'authenticated','b0000000-0000-4000-8000-000000000001');
 await assert.rejects(()=>call('modification_request_submit',[P({body:'قصير'})]),/10 حروف على الأقل/);
 await assert.rejects(()=>call('modification_request_submit',[P({body:'ا'.repeat(2001)})]),/2000 حرف/);
 await assert.rejects(()=>call('modification_request_submit',['[]']),/بيانات الطلب ناقصة/);
 const r1=await call('modification_request_submit',[P({screen:'x\'; drop table',created_by:id(1),created_by_name:'مزوّر',branch_name:'مزوّر'})]);
 assert.equal(r1.created_by,id(3));assert.equal(r1.created_by_name,'مريم أحمد محمود السيد','full name from the HR file');assert.equal(r1.created_by_title,'موظفة استقبال');assert.equal(r1.branch_name,'سونو — حدائق الأهرام');assert.equal(r1.screen,'','bad screen key dropped');
 assert.equal(r1.status,'new');assert.equal(r1.mail_status,'pending');assert.equal(r1.used_today,1);assert.equal(r1.daily_limit,20);assert.ok(Number(r1.number)>=1);
 assert.ok(Math.abs(new Date(r1.created_at)-Date.now())<60000,'server time');
 // the screenshot: own folder, really uploaded, used once
 const IMG=(n,ext)=>id(n)+'/'+U(900+n)+'.'+(ext||'png');
 await assert.rejects(()=>call('modification_request_submit',[P({image_path:IMG(4)})]),/الصورة مش مفهومة/,'another person\'s folder');
 await assert.rejects(()=>call('modification_request_submit',[P({image_path:id(3)+'/x.gif'})]),/الصورة مش مفهومة/);
 await assert.rejects(()=>call('modification_request_submit',[P({image_path:IMG(3)})]),/ما اترفعتش/);
 // storage policies: own folder only, path shape only
 await assert.rejects(()=>db.query("insert into storage.objects(bucket_id,name) values('modification-requests',$1)",[IMG(4)]),/row-level security/);
 await assert.rejects(()=>db.query("insert into storage.objects(bucket_id,name) values('modification-requests',$1)",[id(3)+'/evil.svg']),/row-level security/);
 await db.query("insert into storage.objects(bucket_id,name) values('modification-requests',$1)",[IMG(3)]);
 const r2=await call('modification_request_submit',[P({image_path:IMG(3)})]);assert.equal(r2.image_path,IMG(3));
 await assert.rejects(()=>call('modification_request_submit',[P({image_path:IMG(3)})]),/متبعتة في طلب تاني/);
 assert.equal((await db.query("select count(*)::int n from storage.objects where bucket_id='modification-requests'")).rows[0].n,1,'reads own file');
 await as(4);assert.equal((await db.query("select count(*)::int n from storage.objects where bucket_id='modification-requests'")).rows[0].n,0,'another employee cannot see it');
 await as(2);assert.equal((await db.query("select count(*)::int n from storage.objects where bucket_id='modification-requests'")).rows[0].n,1,'a manager can');
 await assert.rejects(()=>db.query("insert into storage.objects(bucket_id,name) values('modification-requests',$1)",[IMG(3,'jpg')]),/row-level security/,'manager cannot write into an employee folder');

 // employee sees only his own
 await as(4);const r4=await call('modification_request_submit',[P({body:'عايز زرار طباعة في شاشة المصمم لو سمحتم'})]);assert.equal(r4.branch_name,'','no branch → empty');assert.equal(r4.created_by_name,'شروق محمد شلتوت');assert.equal(r4.created_by_title,'مصمم جرافيك','job from the catalog');
 let mine=await call('modification_request_mine');assert.equal(mine.items.length,1);assert.equal(mine.items[0].id,r4.id);assert.equal(mine.is_manager,false);assert.equal(mine.used_today,1);
 assert.equal(await call('modification_request_notify_allowed',[r1.id]),false,'not his request');assert.equal(await call('modification_request_notify_allowed',[r4.id]),true);
 await as(3);mine=await call('modification_request_mine');assert.equal(mine.items.length,2);assert.deepEqual(mine.items.map(i=>i.id),[r2.id,r1.id]);assert.equal(mine.items[0].mail_attempts,undefined,'no mail internals');

 // daily limit 20 (Cairo day, owner 2026-12-15); yesterday's do not count
 for(let i=0;i<18;i++)await call('modification_request_submit',[P({body:'طلب رقم '+(i+3)+' في نفس اليوم للتجربة'})]);
 await assert.rejects(()=>call('modification_request_submit',[P()]),/وصلت لحد 20 طلبات النهارده/);
 await sql("update modreq.requests set created_at=now()-interval '2 days' where created_by=$1 and id<>$2",[id(3),r1.id]);
 await as(3);assert.equal((await call('modification_request_mine')).used_today,1);await call('modification_request_submit',[P()]);

 // managers: list + filter + counts; extra-role GM counts as a manager
 await as(5);let L=await call('modification_request_list',[null]);assert.equal(L.counts.all,22);assert.equal(L.counts.new,22);assert.equal(L.items.length,22);
 assert.ok(Array.isArray(L.items[0].history));assert.equal((await call('modification_request_mine')).is_manager,true);
 await assert.rejects(()=>call('modification_request_list',['bogus']),/حالة غير معروفة/);
 await as(1);await assert.rejects(()=>call('modification_request_set_status',[r1.id,'rejected','']),/اكتب سبب الرفض/);
 await assert.rejects(()=>call('modification_request_set_status',[r1.id,'paused','']),/حالة غير معروفة/);
 let s=await call('modification_request_set_status',[r1.id,'in_progress','شغالين عليه']);assert.equal(s.status,'in_progress');assert.equal(s.status_by_name,'محمد عبدالعال');
 s=await call('modification_request_set_status',[r1.id,'done','اتصلح في الإصدار الجاي']);
 assert.deepEqual(s.history.map(h=>[h.from,h.to]),[[null,'new'],['new','in_progress'],['in_progress','done']]);
 await call('modification_request_set_status',[r4.id,'rejected','مش في نطاق الداشبورد']);
 L=await call('modification_request_list',['done']);assert.equal(L.items.length,1);assert.equal(L.counts.done,1);assert.equal(L.counts.rejected,1);
 await as(3);mine=await call('modification_request_mine');const m1=mine.items.find(i=>i.id===r1.id);assert.equal(m1.status,'done');assert.equal(m1.status_note,'اتصلح في الإصدار الجاي','employee sees the note');

 // mail queue: server only; claim gives a token + masked summary; busy while sending; stale token ignored; failed → re-send
 const LONG='المريض رقم تليفونه 01012345678 والرقم القومي ٢٩٠٠١٠١٢٣٤٥٦٧٨ عنده مشكلة في الفاتورة\nسطر تاني فيه رقم قصير 12345 '+'ا'.repeat(1800)+' آخر كلمة';
 await sql("update modreq.requests set body=$2 where id=$1",[r2.id,LONG]);
 await as(null,'service_role');let c=await call('modification_request_mail_claim',[r2.id]);
 assert.equal(c.status,'ready');assert.equal(c.created_by_name,'مريم أحمد محمود السيد');assert.equal(c.created_by_title,'موظفة استقبال');assert.equal(c.has_image,true);assert.equal(c.screen_label,'خدمات العيادات الخارجية');
 assert.doesNotMatch(c.text,/01012345678|٢٩٠٠١٠١٢٣٤٥٦٧٨/);assert.match(c.text,/••••••/);
 assert.match(c.text,/\nسطر تاني فيه رقم قصير 12345 /,'line breaks + short numbers kept');assert.match(c.text,/آخر كلمة$/,'the whole text, not a 200-letter summary');assert.ok(!('body' in c)&&!('image_path' in c),'no full text / image path');
 assert.equal((await call('modification_request_mail_claim',[r2.id])).status,'busy');
 assert.equal((await call('modification_request_mail_result',[r2.id,U(77),true,null])).status,'stale');
 assert.equal((await call('modification_request_mail_result',[r2.id,c.token,false,'EMAIL_NOT_CONFIGURED'])).status,'failed');
 assert.equal((await call('modification_request_mail_result',[r2.id,c.token,true,null])).status,'stale','token used once');
 assert.equal((await call('modification_request_mail_claim',[U(5)])).status,'missing');
 await as(3);assert.equal(await call('modification_request_notify_allowed',[r2.id]),true,'own failed request can be retried');
 await as(2);L=await call('modification_request_list',[null]);let it=L.items.find(i=>i.id===r2.id);assert.equal(it.mail_status,'failed');assert.equal(it.mail_error,'EMAIL_NOT_CONFIGURED');assert.equal(L.counts.mail_failed,1);
 await sql("update modreq.requests set mail_status='sending',mail_claimed_at=now() where id=$1",[r2.id]);
 await as(2);await assert.rejects(()=>call('modification_request_requeue',[r2.id]),/بيتبعت دلوقتي/);
 await sql("update modreq.requests set mail_status='failed',mail_claimed_at=now()-interval '1 hour' where id=$1",[r2.id]);
 await as(2);assert.equal((await call('modification_request_requeue',[r2.id])).mail_status,'pending');
 await as(null,'service_role');c=await call('modification_request_mail_claim',[r2.id]);assert.equal((await call('modification_request_mail_result',[r2.id,c.token,true,null])).status,'sent');
 assert.equal((await call('modification_request_mail_claim',[r2.id])).status,'already_sent');
 await as(3);assert.equal(await call('modification_request_notify_allowed',[r2.id]),false,'sent → the employee cannot trigger again');
 await as(2);assert.equal(await call('modification_request_notify_allowed',[r2.id]),true,'a manager can');
 assert.equal((await sql('select mail_attempts from modreq.requests where id=$1',[r2.id]))[0].mail_attempts,2);

 // no HR file → the account name, no title
 await as(2);const rg=await call('modification_request_submit',[P()]);assert.equal(rg.created_by_name,'سامح');assert.equal(rg.created_by_title,'');
 // anon has nothing
 await db.exec('reset role');await db.exec('set role anon');await assert.rejects(()=>call('modification_request_mine'),/permission denied/);

 // rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261215400000_modification_requests.rollback.sql','utf8'));
 assert.equal((await sql("select to_regclass('modreq.requests') r"))[0].r,null);
 assert.equal((await sql("select count(*)::int n from pg_policies where policyname like 'modification_requests_%'"))[0].n,0);
 assert.equal((await sql("select count(*)::int n from pg_proc where proname like 'modification_request_%'"))[0].n,0);
 console.log('PASS modification requests SQL: submit + server-recorded context, image own-folder/exists/once, 20 a day, sender full name + job title, own-only vs managers, status + history, mail claim/token/result/requeue, full masked text, closed tables, storage policies, guard, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
