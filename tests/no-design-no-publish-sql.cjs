// ci:fast
// 20261207400000 «مفيش تصميم — مفيش نشر» (owner 2026-12-07, after the 2026-12-06 incident). PGlite, the REAL
// guard_content_transition() (20261110_claude_design_direct.sql) + the new trigger:
//  - the incident replayed: an account with page_manager + designer + approver (like Claude Creative) walks an image_post
//    idea → initial → in_design, then final_approval is REFUSED with «مفيش تصميم مرفوع — ارفع التصميم الأول»; after
//    design_file_url is set it goes final_approval → ready_to_publish → scheduled;
//  - a plain page_manager cannot schedule / publish an old ready_to_publish image_post with no design;
//  - stepping back stays open (scheduled → ready_to_publish, ready_to_publish → final_approval, same-stage reschedule);
//  - carousel needs 2+ slides, video needs design_file_url; link_post and NULL format are left alone;
//  - insert straight into scheduled and a format switch to image_post are refused; the service role is refused too;
//  - guard_content_transition() is byte-for-byte unchanged (rule 11); a second run refuses; the rollback removes it.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),path=require('path');
const root=path.resolve(__dirname,'..');
const MIG=path.join(root,'supabase/migrations/20261207400000_no_design_no_publish.sql'),RB=path.join(root,'supabase/rollbacks/20261207400000_no_design_no_publish.rollback.sql');
const NO_DESIGN=/مفيش تصميم مرفوع — ارفع التصميم الأول/;
(async()=>{
 const db=new PGlite();
 await db.exec(`create role authenticated; create role anon; create role service_role; create schema auth;
  create function auth.role() returns text language sql as $$select coalesce(nullif(current_setting('test.auth',true),''),'authenticated')$$;
  create function public.my_admin_id() returns uuid language sql as $$select nullif(current_setting('test.me',true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql as $$select r = any(string_to_array(coalesce(current_setting('test.roles',true),''),','))$$;
  create function public.can_manage_all_content() returns boolean language sql as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
  create table public.claude_design_requests(id uuid primary key default gen_random_uuid(),content_id uuid,style text,requested_by uuid,note text);
  create table public.content_items(id uuid primary key default gen_random_uuid(),title text,created_by uuid,stage text,assigned_designer uuid,
   design_execution text not null default 'human',content_format text,design_file_url text,carousel_slides jsonb not null default '[]'::jsonb,
   scheduled_publish_at timestamptz,scheduled_by uuid);`);
 await db.exec(fs.readFileSync(path.join(root,'supabase/migrations/20261110_claude_design_direct.sql'),'utf8'));
 await db.exec('create trigger content_items_guard before update on public.content_items for each row execute function public.guard_content_transition();');
 const claude='a0fbdfee-d147-4282-b988-186a9ae3e88c',pm='00000000-0000-4000-8000-000000000002';
 const as=async(me,roles,auth='authenticated')=>{await db.query("select set_config('test.me',$1,false),set_config('test.roles',$2,false),set_config('test.auth',$3,false)",[me,roles,auth]);};
 const ins=async(row)=>(await db.query(`insert into public.content_items(title,created_by,stage,content_format,design_file_url,carousel_slides,assigned_designer)
   values($1,$2,$3,$4,$5,coalesce($6::jsonb,'[]'::jsonb),$7) returning id`,[row.title||'x',row.by||pm,row.stage,row.format===undefined?'image_post':row.format,row.design||null,row.slides?JSON.stringify(row.slides):null,row.designer||null])).rows[0].id;
 const move=(id,stage,extra='')=>db.query(`update public.content_items set stage=$2${extra} where id=$1`,[id,stage]);
 const stage=async id=>(await db.query('select stage from public.content_items where id=$1',[id])).rows[0].stage;
 const guardDef=async()=>(await db.query("select pg_get_functiondef('public.guard_content_transition()'::regprocedure) d")).rows[0].d;

 // rows that already exist before the migration (legacy, no design)
 await as('', '', 'service_role');
 const legacyReady=await ins({stage:'ready_to_publish'}),legacySched=await ins({stage:'scheduled'}),legacyLink=await ins({stage:'ready_to_publish',format:'link_post'});
 const legacyNull=await ins({stage:'ready_to_publish',format:null}),legacyFmt=await ins({stage:'ready_to_publish',format:'link_post'});
 const before=await guardDef();

 await db.exec(fs.readFileSync(MIG,'utf8'));
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 assert.equal(await guardDef(),before,'rule 11: guard_content_transition() untouched');

 // 1. the incident: an account with page_manager + designer + approver (Claude Creative) cannot skip the design
 await as(claude,'page_manager,designer,approver');
 const sun=await ins({title:'الشتا ومفيش شمس؟ واقي الشمس لسه ضروري',by:claude,stage:'idea_selection',designer:claude});
 await move(sun,'initial_approval');await move(sun,'in_design');
 await assert.rejects(()=>move(sun,'final_approval'),NO_DESIGN,'no design → no final approval');
 assert.equal(await stage(sun),'in_design','the item stays in in_design');
 await db.query("update public.content_items set design_file_url='https://api.test/storage/v1/object/authenticated/content-designs/x/y/output.png' where id=$1",[sun]);
 await move(sun,'final_approval');await move(sun,'ready_to_publish');await move(sun,'scheduled',", scheduled_publish_at=now()+interval '1 day'");
 assert.equal(await stage(sun),'scheduled','with a design the normal flow works');
 // whitespace is not a design
 const blank=await ins({by:claude,stage:'in_design',design:'   ',designer:claude});
 await assert.rejects(()=>move(blank,'final_approval'),NO_DESIGN);

 // 2. plain page_manager on old rows without a design
 await as(pm,'page_manager');
 await assert.rejects(()=>move(legacyReady,'scheduled',", scheduled_publish_at=now()+interval '1 day'"),NO_DESIGN,'page_manager cannot schedule');
 await assert.rejects(()=>move(legacyReady,'published'),NO_DESIGN,'page_manager cannot mark published');
 await assert.rejects(()=>move(legacySched,'published'),NO_DESIGN,'cannot confirm a scheduled post with no design');
 // stepping back stays open, and same-stage edits (reschedule)
 await db.query("update public.content_items set scheduled_publish_at=now()+interval '2 days' where id=$1",[legacySched]);
 await move(legacySched,'ready_to_publish');assert.equal(await stage(legacySched),'ready_to_publish','cancel scheduling still works');
 await as(pm,'page_manager,approver');
 await move(legacySched,'final_approval');assert.equal(await stage(legacySched),'final_approval','revise before publish still works');
 await as(pm,'page_manager');
 // text formats untouched
 await move(legacyLink,'scheduled',", scheduled_publish_at=now()+interval '1 day'");assert.equal(await stage(legacyLink),'scheduled','link_post unaffected');
 await move(legacyNull,'published');assert.equal(await stage(legacyNull),'published','NULL format unaffected');
 // switching the format of a ready item to image_post without a design is refused
 await assert.rejects(()=>db.query("update public.content_items set content_format='image_post' where id=$1",[legacyFmt]),NO_DESIGN);

 // 3. carousel / video
 await as(claude,'page_manager,designer,approver');
 const car=await ins({by:claude,stage:'in_design',format:'carousel',designer:claude,slides:['https://a/1/output.png']});
 await assert.rejects(()=>move(car,'final_approval'),NO_DESIGN,'carousel with one slide');
 await as('', '', 'service_role');
 await db.query(`update public.content_items set carousel_slides='["https://a/1/output.png","https://a/2/output.png"]' where id=$1`,[car]);
 await as(claude,'page_manager,designer,approver');
 await move(car,'final_approval');assert.equal(await stage(car),'final_approval');
 const reel=await ins({by:claude,stage:'in_design',format:'video',designer:claude});
 await assert.rejects(()=>move(reel,'final_approval'),NO_DESIGN,'reel without a video');
 await db.query("update public.content_items set design_file_url='https://api.test/v.mp4', stage='final_approval' where id=$1",[reel]);
 assert.equal(await stage(reel),'final_approval','video uploaded in the same update passes');

 // 4. insert straight into a publishing stage; the service role and database jobs are covered too
 await assert.rejects(()=>ins({by:claude,stage:'scheduled'}),NO_DESIGN,'insert into scheduled');
 await as('', '', 'service_role');
 const svc=await ins({stage:'ready_to_publish',format:'link_post'});
 await assert.rejects(()=>db.query("update public.content_items set content_format='video' where id=$1",[svc]),NO_DESIGN,'service role too');
 const svc2=await ins({stage:'in_design'});
 await assert.rejects(()=>move(svc2,'scheduled'),NO_DESIGN,'service role cannot schedule without a design');
 await move(svc2,'needs_revision');assert.equal(await stage(svc2),'needs_revision','other stages untouched');

 // 5. rollback
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await db.query("select count(*)::int c from pg_trigger where tgname='content_items_design_before_publish'")).rows[0].c,0);
 assert.equal((await db.query("select to_regprocedure('public.guard_design_before_publish()') r")).rows[0].r,null);
 await move(svc2,'scheduled');assert.equal(await stage(svc2),'scheduled','after rollback the old behaviour is back');
 assert.equal(await guardDef(),before);
 await assert.rejects(()=>db.exec(fs.readFileSync(RB,'utf8')),/مش متطبّق/);
 // 6. the live dry-run file: carries the migration body, ends in rollback, and runs green on a stub of the live schema
 const LIVE=fs.readFileSync(path.join(root,'tests/no-design-no-publish-live-rollback.sql'),'utf8'),M=fs.readFileSync(MIG,'utf8');
 assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()),'live test carries the migration body');assert.match(LIVE.trim(),/rollback;$/);
 const live=new PGlite();
 await live.exec(`create role authenticated; create role anon; create role service_role; create schema auth;
  create function auth.uid() returns uuid language sql as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function auth.role() returns text language sql as $$select coalesce(nullif(current_setting('request.jwt.claim.role',true),''),current_setting('request.jwt.claims',true)::jsonb->>'role')$$;
  create table public.admins(id uuid primary key,user_id uuid,role text,active boolean,created_at timestamptz default now());
  create table public.admin_extra_roles(admin_id uuid,role text);
  create function public.my_admin_id() returns uuid language sql security definer as $$select id from public.admins where user_id=auth.uid() and active limit 1$$;
  create function public.has_role(r text) returns boolean language sql security definer as $$select exists(select 1 from public.admins a where a.id=public.my_admin_id() and (a.role=r or exists(select 1 from public.admin_extra_roles e where e.admin_id=a.id and e.role=r)))$$;
  create function public.can_manage_all_content() returns boolean language sql security definer as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
  create table public.claude_design_requests(id uuid primary key default gen_random_uuid(),content_id uuid,style text,requested_by uuid,note text);
  create table public.content_items(id uuid primary key default gen_random_uuid(),title text,brand text,created_by uuid,stage text,assigned_designer uuid,
   design_execution text not null default 'human',content_format text,design_file_url text,carousel_slides jsonb not null default '[]'::jsonb,scheduled_publish_at timestamptz,scheduled_by uuid);
  grant usage on schema public, auth to authenticated; grant select, update on public.content_items to authenticated; grant execute on all functions in schema public, auth to authenticated;
  insert into public.admins values('00000000-0000-4000-8000-0000000000a1','00000000-0000-4000-8000-0000000000b1','page_manager',true,now()),
   ('a0fbdfee-d147-4282-b988-186a9ae3e88c','00000000-0000-4000-8000-0000000000b2','page_manager',true,now()),('00000000-0000-4000-8000-0000000000a3','00000000-0000-4000-8000-0000000000b3','page_manager',true,now()-interval '1 year');
  insert into public.admin_extra_roles values('a0fbdfee-d147-4282-b988-186a9ae3e88c','designer'),('a0fbdfee-d147-4282-b988-186a9ae3e88c','approver'),('00000000-0000-4000-8000-0000000000a3','super_admin');`);
 await live.exec(fs.readFileSync(path.join(root,'supabase/migrations/20261110_claude_design_direct.sql'),'utf8'));
 await live.exec('create trigger content_items_guard before update on public.content_items for each row execute function public.guard_content_transition();');
 // the live triggers that matter for the fixtures: no edits of ready/scheduled items (guard_prepublication_revision, real source)
 const prep=fs.readFileSync(path.join(root,'supabase/migrations/20261008_prepublication_revision.sql'),'utf8');
 const ps=prep.indexOf('create or replace function public.guard_prepublication_revision()'),pe=prep.indexOf('end $$;',ps)+7;
 await live.exec(`alter table public.content_items add column body text, add column specialty text, add column caption_text text, add column hook_text text, add column cta_text text, add column cta_type text, add column script_text text,
   add column content_angle text, add column topic_service text, add column advertising_objective text, add column hypothesis_reason text, add column video_template text, add column target_duration_min_seconds int, add column target_duration_max_seconds int;
  create table public.meta_publish_jobs(content_id uuid,status text);`+prep.slice(ps,pe)+`
  create trigger content_items_prepublication_revision before update on public.content_items for each row execute function public.guard_prepublication_revision();`);
 const steps=await live.exec(LIVE);const rows=steps.find(r=>r.fields&&r.fields.some(f=>f.name==='step')).rows;
 assert.equal(rows.length,6);for(const r of rows)assert.equal(r.ok,true,r.step+': '+r.detail);
 assert.ok(!rows.some(r=>/skipped/.test(r.detail)),'nothing skipped on the stub');
 assert.equal((await live.query("select count(*)::int c from pg_trigger where tgname='content_items_design_before_publish'")).rows[0].c,0,'rolled back');
 console.log('PASS no design → no final approval / ready / scheduled / published (real guard_content_transition, incident replayed, step-back open, link_post/NULL untouched, service role covered, rollback).');
})().catch(e=>{console.error(e);process.exitCode=1;});
