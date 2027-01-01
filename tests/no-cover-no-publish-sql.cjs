// ci:fast
// 20261231400000 «مفيش غلاف — مفيش نشر» (owner 2026-12-31, after the 2026-12-30 Dr. Dina reel). PGlite, the REAL
// guard_content_transition() and the REAL design trigger with the new cover trigger next to them:
//  - the incident replayed: Claude Creative uploads the video, the cover upload fails, and final_approval / ready / scheduled are
//    REFUSED with «مفيش غلاف للفيديو — ارفع الغلاف الأول»; with the cover the normal flow works;
//  - a video with neither file nor cover still says «مفيش تصميم» first;
//  - stepping back stays open; a cover is replaced but never removed at final_approval and after;
//  - image_post / carousel / link_post / NULL format untouched; a format switch to video and a direct insert are refused;
//    the service role is refused too;
//  - can_write_reel_cover(): open again for a scheduled / published video that has no cover, for the right roles only;
//  - a cover added to a published video queues it to the website again, once, and only when it changed;
//  - claude_alerts_data() lists the waiting Claude video; a second run refuses; the rollback restores both functions exactly.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),path=require('path');
const root=path.resolve(__dirname,'..'),read=f=>fs.readFileSync(path.join(root,f),'utf8');
const MIG=read('supabase/migrations/20261231400000_no_cover_no_publish.sql'),RB=read('supabase/rollbacks/20261231400000_no_cover_no_publish.rollback.sql');
const NO_COVER=/مفيش غلاف للفيديو — ارفع الغلاف الأول/,NO_DESIGN=/مفيش تصميم مرفوع/,KEEP=/ماينفعش يتشال/;
const claude='a0fbdfee-d147-4282-b988-186a9ae3e88c',pm='00000000-0000-4000-8000-0000000000a1',des='00000000-0000-4000-8000-0000000000a4';
const COVER='{"cover_image_url":"https://api.test/c.png","cover_tag":"مخ وأعصاب"}';
const cut=(s,a,b)=>{const i=s.indexOf(a);assert.ok(i>=0,a);return s.slice(i,s.indexOf(b,i+a.length)+b.length);};
const alertsOld=cut(read('supabase/migrations/20261224000000_caller_checks.sql'),'create or replace function public.claude_alerts_data','$$;');
const setup=read('supabase/setup.sql'),coverOld=cut(setup,'create or replace function public.can_write_reel_cover','\n$$;');
const schema=`create role authenticated; create role anon; create role service_role; create schema auth;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function auth.role() returns text language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claim.role',true),''),nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'role')$$;
  create table public.admins(id uuid primary key,user_id uuid,role text,active boolean,created_at timestamptz default now());
  create table public.admin_extra_roles(admin_id uuid,role text);
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=auth.uid() and active limit 1$$;
  create function public.has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins a where a.id=public.my_admin_id() and (a.role=r or exists(select 1 from public.admin_extra_roles e where e.admin_id=a.id and e.role=r)))$$;
  create function public.can_manage_all_content() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
  create function public.require_staff_caller() returns void language sql as $$select$$;
  create table public.claude_design_requests(id uuid primary key default gen_random_uuid(),content_id uuid,style text,requested_by uuid,note text);
  create table public.content_items(id uuid primary key default gen_random_uuid(),title text,brand text,created_by uuid,stage text,assigned_designer uuid,
   design_execution text not null default 'human',content_format text,design_file_url text,carousel_slides jsonb not null default '[]'::jsonb,cover_settings jsonb default '{}'::jsonb,
   scheduled_publish_at timestamptz,scheduled_by uuid,updated_at timestamptz default now());
  create table public.website_publications(content_id uuid primary key,action text,revision bigint default 1,attempts int default 0,next_attempt_at timestamptz,last_error text,updated_at timestamptz,website_publish_status text);
  create table public.meta_publish_jobs(id uuid,content_id uuid,brand text,status text,error_message text,updated_at timestamptz,last_attempt_at timestamptz);
  create table public.tiktok_publish_jobs(id uuid,brand text,status text,error_message text,updated_at timestamptz);
  create table public.social_comments(id uuid,brand text,category text,message text,alert boolean,alert_resolved_at timestamptz,updated_at timestamptz);
  create table public.social_messages(id uuid,alert boolean,alert_resolved_at timestamptz,updated_at timestamptz);
  grant usage on schema public, auth to authenticated; grant select, update on public.content_items to authenticated; grant execute on all functions in schema public, auth to authenticated;
  insert into public.admins values('${pm}','00000000-0000-4000-8000-0000000000b1','page_manager',true,now()),
   ('${claude}','00000000-0000-4000-8000-0000000000b2','page_manager',true,now()),('${des}','00000000-0000-4000-8000-0000000000b4','designer',true,now());
  insert into public.admin_extra_roles values('${claude}','designer'),('${claude}','approver');`;
const uid={[pm]:'00000000-0000-4000-8000-0000000000b1',[claude]:'00000000-0000-4000-8000-0000000000b2',[des]:'00000000-0000-4000-8000-0000000000b4'};
async function fresh(){
 const db=new PGlite();await db.exec(schema);
 await db.exec(read('supabase/migrations/20261110_claude_design_direct.sql'));
 await db.exec('create trigger content_items_guard before update on public.content_items for each row execute function public.guard_content_transition();');
 await db.exec(read('supabase/migrations/20261207400000_no_design_no_publish.sql'));
 await db.exec(alertsOld+'\n'+coverOld);
 return db;
}
(async()=>{
 const db=await fresh();
 const as=(who)=>db.query("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)",[who?uid[who]:'',who?'authenticated':'service_role']);
 const ins=async r=>(await db.query(`insert into public.content_items(title,brand,created_by,stage,content_format,design_file_url,cover_settings,assigned_designer) values('x','dr_dina',$1,$2,$3,$4,$5::jsonb,$6) returning id`,
  [r.by||pm,r.stage,r.format===undefined?'video':r.format,r.file===undefined?'https://api.test/v.mp4':r.file,r.cover===undefined?'{}':r.cover,r.designer||null])).rows[0].id;
 const move=(id,s)=>db.query('update public.content_items set stage=$2 where id=$1',[id,s]);
 const setCover=(id,c)=>db.query('update public.content_items set cover_settings=$2::jsonb where id=$1',[id,c]);
 const get=async(q,...a)=>(await db.query(q,a)).rows[0].v;
 const stage=id=>get('select stage v from public.content_items where id=$1',id);
 const def=f=>get(`select pg_get_functiondef('${f}'::regprocedure) v`);
 const F={guard:'public.guard_content_transition()',alerts:'public.claude_alerts_data(integer)',cover:'public.can_write_reel_cover(uuid)'};
 const before={guard:await def(F.guard),alerts:await def(F.alerts),cover:await def(F.cover)};

 // rows from before the migration
 await as(null);
 const oldSched=await ins({stage:'scheduled'}),oldPub=await ins({stage:'published'}),oldLink=await ins({stage:'ready_to_publish',format:'link_post',file:null}),oldNull=await ins({stage:'ready_to_publish',format:null,file:null});
 await db.exec(MIG);
 await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 assert.equal(await def(F.guard),before.guard,'rule 11: guard_content_transition() untouched');

 // 1. the incident
 await as(claude);
 const reel=await ins({by:claude,stage:'in_design',designer:claude});
 await assert.rejects(()=>move(reel,'final_approval'),NO_COVER);assert.equal(await stage(reel),'in_design','the reel waits in in_design');
 await setCover(reel,'{"cover_image_url":"   "}');await assert.rejects(()=>move(reel,'final_approval'),NO_COVER,'spaces are not a cover');
 await setCover(reel,'{"caption_style":"box"}');await assert.rejects(()=>move(reel,'final_approval'),NO_COVER,'other cover settings are not a cover');
 await setCover(reel,COVER);
 await move(reel,'final_approval');await move(reel,'ready_to_publish');await move(reel,'scheduled');assert.equal(await stage(reel),'scheduled');
 // cover and stage in the same update
 const both=await ins({by:claude,stage:'in_design',designer:claude});
 await db.query("update public.content_items set cover_settings=$2::jsonb,stage='final_approval' where id=$1",[both,COVER]);assert.equal(await stage(both),'final_approval');
 // neither file nor cover: the older message comes first
 const bare=await ins({by:claude,stage:'in_design',file:null,designer:claude});await assert.rejects(()=>move(bare,'final_approval'),NO_DESIGN);

 // 2. the cover is replaced, never removed, from final approval on; before it, free
 await assert.rejects(()=>setCover(reel,'{}'),KEEP);await assert.rejects(()=>db.query('update public.content_items set cover_settings=null where id=$1',[reel]),KEEP);
 await setCover(reel,'{"cover_image_url":"https://api.test/c2.png"}');
 const draft=await ins({by:claude,stage:'in_design',cover:COVER,designer:claude});await setCover(draft,'{}');

 // 3. step back stays open, same stage edits too
 await as(pm);await db.query("update public.content_items set scheduled_publish_at=now() where id=$1",[oldSched]);
 await move(oldSched,'ready_to_publish');assert.equal(await stage(oldSched),'ready_to_publish');
 await assert.rejects(()=>move(oldSched,'scheduled'),NO_COVER,'and it cannot go forward again');
 await assert.rejects(()=>move(oldSched,'published'),NO_COVER,'nor be marked published by hand');

 // 4. other formats
 await move(oldLink,'scheduled');await move(oldNull,'scheduled');
 await as(null);
 const img=await ins({stage:'ready_to_publish',format:'image_post',file:'https://api.test/d.png'});await move(img,'scheduled');
 await assert.rejects(()=>db.query("update public.content_items set content_format='video' where id=$1",[img]),NO_COVER,'switch to video');
 await assert.rejects(()=>ins({stage:'scheduled'}),NO_COVER,'insert at scheduled, service role');
 const svc=await ins({stage:'in_design'});await assert.rejects(()=>move(svc,'scheduled'),NO_COVER,'service role');await move(svc,'needs_revision');

 // 5. who may add the missing cover
 const can=async(who,id)=>{await as(who);return get('select public.can_write_reel_cover($1) v',id);};
 assert.equal(await can(claude,oldPub),true,'published with no cover: approver may add it');
 assert.equal(await can(pm,oldPub),true,'its page manager too');assert.equal(await can(des,oldPub),false,'a designer it is not assigned to cannot');
 await as(null);const pubCov=await ins({stage:'published',cover:COVER});
 assert.equal(await can(claude,pubCov),false,'published with a cover stays closed');assert.equal(await can(claude,reel),false,'scheduled with a cover stays closed');

 // 6. the website gets the new cover
 await as(null);
 const web=()=>db.query('select revision::int r,website_publish_status s,attempts::int a,last_error e from public.website_publications where content_id=$1',[oldPub]).then(x=>x.rows[0]);
 await db.query("insert into public.website_publications(content_id,action,website_publish_status,attempts,last_error) values($1,'upsert','failed',5,'COVER_MISSING')",[oldPub]);
 await setCover(oldPub,'{"caption_style":"box"}');assert.equal((await web()).r,1,'no cover yet: not queued');
 await setCover(oldPub,COVER);assert.deepEqual(await web(),{r:2,s:'queued',a:0,e:null});
 await setCover(oldPub,COVER.replace('مخ','المخ'));assert.equal((await web()).r,2,'same picture: not queued again');
 await db.query("update public.website_publications set action='unpublish',website_publish_status='unpublished'");await setCover(oldPub,'{"cover_image_url":"https://api.test/c3.png"}');
 assert.equal((await web()).s,'unpublished','a video taken off the website stays off');

 // 7. the hourly check
 await db.query("update public.content_items set updated_at=now()-interval '40 minutes' where id=$1",[bare]);
 const wait=await ins({by:claude,stage:'in_design',designer:claude}),fresh2=await ins({by:claude,stage:'in_design',designer:claude}),staff=await ins({stage:'in_design'});
 await db.query("update public.content_items set updated_at=now()-interval '40 minutes' where id=any($1)",[[wait,staff]]);
 const al=await get('select public.claude_alerts_data(65) v');
 assert.deepEqual(al.videos_missing_cover.map(x=>x.id),[wait],'only the Claude video that has its file and waited');assert.ok('meta_failed' in al&&'newly_stuck_publishing' in al);assert.ok(fresh2);

 // 8. rollback
 await db.exec(RB);
 assert.deepEqual({guard:await def(F.guard),alerts:await def(F.alerts),cover:await def(F.cover)},before,'both functions are back exactly');
 assert.equal(await get("select count(*)::int v from pg_trigger where tgname in ('content_items_design_cover_before_publish','content_items_website_cover_changed')"),0);
 await move(svc,'scheduled');assert.equal(await stage(svc),'scheduled');
 await assert.rejects(()=>db.exec(RB),/مش متطبّق/);

 // 9. the live dry-run file carries the migration body, ends in rollback, and is green on a stub of the live schema
 const LIVE=read('tests/no-cover-no-publish-live-rollback.sql');
 assert.ok(LIVE.includes(MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('commit;')).trim()),'live test carries the migration body');assert.match(LIVE.trim(),/rollback;$/);
 const live=await fresh();
 const rows=(await live.exec(LIVE)).find(r=>r.fields&&r.fields.some(f=>f.name==='step')).rows;
 assert.equal(rows.length,9);for(const r of rows)assert.equal(r.ok,true,r.step+': '+r.detail);
 assert.ok(!rows.some(r=>/skipped/.test(r.detail)));
 assert.equal((await live.query("select count(*)::int c from pg_trigger where tgname='content_items_design_cover_before_publish'")).rows[0].c,0,'rolled back');
 console.log('PASS no cover → no final approval / ready / scheduled / published (incident replayed, step-back open, cover replaced not removed, late cover allowed, website re-queued, hourly check, rollback exact).');
})().catch(e=>{console.error(e);process.exitCode=1;});
