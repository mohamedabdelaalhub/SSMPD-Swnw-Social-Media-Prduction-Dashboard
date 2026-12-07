// ci:fast
// 20261207600000 Claude Creative design upload (main chat 7, 2026-12-07). Live storage log: the gateway's op=upload_image
// (Claude's own JWT) → 403 «new row violates row-level security policy for table "objects"» on bucket content-designs.
// PGlite with the REAL can_write_private_design() + «private design upload» policy (20261006_private_design_files.sql) on a
// storage.objects stub with RLS:
//  - before: Claude (page_manager + designer + approver) is refused for an unassigned staff image_post in in_design
//    (design_execution human) — the incident; after the migration it goes in (output.png and source.png);
//  - still refused for Claude: scheduled / ready / published / idea items, items assigned to another person, video items,
//    other brands, other file names, owner_id of someone else; a plain designer / page_manager gains nothing;
//  - the staff paths are unchanged; can_write_private_design and «private design upload» byte-for-byte unchanged (rule 11);
//  - save_private_design_version / save_private_carousel (the REAL bodies from 20261010 / 20261009): Claude saves the image
//    design and a 2-slide carousel of an unassigned staff item in design (refused before), still refused for scheduled /
//    assigned-to-another-person items, a plain designer gains nothing; each RPC differs only by its one permission check and
//    the rollback restores both byte for byte; a live body without that check exactly once stops the migration;
//  - a second run refuses; the rollback removes it; the live dry-run carries the body verbatim, ends in rollback and runs green
//    on this stub.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),path=require('path');
const root=path.resolve(__dirname,'..');
const MIG=path.join(root,'supabase/migrations/20261207600000_claude_design_upload.sql'),RB=path.join(root,'supabase/rollbacks/20261207600000_claude_design_upload.rollback.sql');
const LIVE=path.join(root,'tests/claude-design-upload-live-rollback.sql');
const OLD=fs.readFileSync(path.join(root,'supabase/migrations/20261006_private_design_files.sql'),'utf8');
const oldFn=OLD.match(/create or replace function public\.can_write_private_design[\s\S]*?\n\$\$;\n/)[0];
const oldPolicy=OLD.match(/create policy "private design upload"[\s\S]*?\)\);\n/)[0];
const saveV=fs.readFileSync(path.join(root,'supabase/migrations/20261010_dina_design_templates.sql'),'utf8').match(/create or replace function public\.save_private_design_version[\s\S]*?\nend \$\$;\n/)[0];
const saveC=fs.readFileSync(path.join(root,'supabase/migrations/20261009_carousel_format.sql'),'utf8').match(/create or replace function public\.save_private_carousel[\s\S]*?\nend \$\$;\n/)[0];
const PREFIX='https://uuijfbpgvtdxgaosqpxo.supabase.co/storage/v1/object/authenticated/content-designs/';
const OLD_CHECK='public.can_write_private_design(p_content_id)',NEW_CHECK='(public.can_write_private_design(p_content_id) or public.claude_can_upload_design(p_content_id))';
const CLAUDE='a0fbdfee-d147-4282-b988-186a9ae3e88c',CL_UID='00000000-0000-4000-8000-0000000000c1';
const PM='00000000-0000-4000-8000-0000000000a1',PM_UID='00000000-0000-4000-8000-0000000000b1';
const DS='00000000-0000-4000-8000-0000000000a2',DS_UID='00000000-0000-4000-8000-0000000000b2';
const STUB=`create role authenticated; create role anon; create role service_role; create schema auth; create schema storage;
  create function auth.uid() returns uuid language sql as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table public.admins(id uuid primary key,user_id uuid,role text,active boolean,created_at timestamptz default now());
  create table public.admin_extra_roles(admin_id uuid,role text);
  create function public.my_admin_id() returns uuid language sql security definer stable as $$select id from public.admins where user_id=auth.uid() and active limit 1$$;
  create function public.has_role(r text) returns boolean language sql security definer stable as $$select exists(select 1 from public.admins a where a.id=public.my_admin_id() and (a.role=r or exists(select 1 from public.admin_extra_roles e where e.admin_id=a.id and e.role=r)))$$;
  create function public.can_manage_all_content() returns boolean language sql security definer stable as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
  create table public.content_items(id uuid primary key default gen_random_uuid(),title text,brand text,created_by uuid,stage text,assigned_designer uuid,
   design_execution text not null default 'human',content_format text,design_file_url text,carousel_slides jsonb not null default '[]'::jsonb,claude_hold boolean not null default false,scheduled_publish_at timestamptz,scheduled_by uuid);
  create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text,name text,owner_id text,created_at timestamptz default now());
  alter table storage.objects enable row level security;
  create table public.design_versions(id uuid primary key default gen_random_uuid(),content_id uuid,created_by uuid,scene_job_id uuid,source_file_url text,output_file_url text,settings jsonb,created_at timestamptz default now());
  create table public.design_jobs(id uuid primary key default gen_random_uuid(),content_id uuid,scene_storage_path text);
  create table public.activity_log(id bigserial primary key,content_id uuid,actor_id uuid,action text,from_stage text,to_stage text);
  grant usage on schema public, auth, storage to authenticated; grant select, insert on storage.objects to authenticated;
  grant execute on all functions in schema public, auth to authenticated;
  insert into public.admins values('${PM}','${PM_UID}','page_manager',true,now()-interval '2 years'),('${CLAUDE}','${CL_UID}','page_manager',true,now()),('${DS}','${DS_UID}','designer',true,now());
  insert into public.admin_extra_roles values('${CLAUDE}','designer'),('${CLAUDE}','approver');`;
(async()=>{
 const db=new PGlite();
 await db.exec(STUB);await db.exec(oldFn);await db.exec(oldPolicy);await db.exec(saveV);await db.exec(saveC);
 await db.exec('grant execute on all functions in schema public to authenticated;');
 const ins=async(r)=>(await db.query(`insert into public.content_items(title,brand,created_by,stage,content_format,assigned_designer,design_execution)
   values('x',$1,$2,$3,$4,$5,$6) returning id`,[r.brand||'sono',r.by||PM,r.stage||'in_design',r.format===undefined?'image_post':r.format,r.designer||null,r.exec||'human'])).rows[0].id;
 const up=async(uid,item,file='output.png',owner=uid)=>{
   await db.exec(`set role authenticated; select set_config('request.jwt.claim.sub','${uid}',false);`);
   try{await db.query(`insert into storage.objects(bucket_id,name,owner_id) values('content-designs',$1,$2)`,[`${item}/${'0f0f0f0f-0000-4000-8000-'+String(Math.floor(Math.random()*1e12)).padStart(12,'0')}/${file}`,owner]);return true;}
   catch(e){assert.match(String(e.message),/row-level security/);return false;}
   finally{await db.exec('reset role;');}
 };
 // as <uid>: put an object at <name> (no RLS check, fixture) / call an RPC → true or the error text
 const put=async(uid,name)=>{await db.query(`insert into storage.objects(bucket_id,name,owner_id) values('content-designs',$1,$2)`,[name,uid]);return PREFIX+name;};
 let seq=0;const nm=(item)=>`${item}/0f0f0f0f-0000-4000-8000-${String(++seq).padStart(12,'0')}/output.png`;
 const call=async(uid,sql,params)=>{await db.exec(`set role authenticated; select set_config('request.jwt.claim.sub','${uid}',false);`);
   try{await db.query(sql,params);return true;}catch(e){return String(e.message);}finally{await db.exec('reset role;');}};
 const saveImg=async(uid,item)=>call(uid,'select public.save_private_design_version($1,$2,null,null,$3::jsonb,null)',[item,await put(uid,nm(item)),'{"s":1}']);
 const saveCar=async(uid,item)=>call(uid,'select public.save_private_carousel($1,$2::text[],$3::jsonb)',[item,[await put(uid,nm(item)),await put(uid,nm(item))],'{"s":1}']);
 const rpcDefs=async()=>(await db.query("select pg_get_functiondef('public.save_private_design_version(uuid,text,text,uuid,jsonb,uuid)'::regprocedure) v,pg_get_functiondef('public.save_private_carousel(uuid,text[],jsonb)'::regprocedure) c")).rows[0];
 const item=async id=>(await db.query('select design_file_url,carousel_slides from public.content_items where id=$1',[id])).rows[0];
 const fnDef=async()=>(await db.query("select pg_get_functiondef('public.can_write_private_design(uuid)'::regprocedure) d")).rows[0].d;
 const polDef=async()=>(await db.query("select with_check from pg_policies where schemaname='storage' and policyname='private design upload'")).rows[0].with_check;
 const fn0=await fnDef(),pol0=await polDef(),rpc0=await rpcDefs();
 const open=await ins({}),own=await ins({by:CLAUDE}),mine=await ins({designer:CLAUDE}),taken=await ins({designer:DS}),aiTaken=await ins({designer:DS,exec:'ai'});
 const sched=await ins({stage:'scheduled'}),ready=await ins({stage:'ready_to_publish'}),pub=await ins({stage:'published'}),idea=await ins({stage:'idea_selection'});
 const imgO=await ins({}),carO=await ins({format:'carousel'}),carT=await ins({format:'carousel',designer:DS}),carS=await ins({format:'carousel',stage:'scheduled'}),imgT=await ins({designer:DS});
 const video=await ins({format:'video'}),other=await ins({brand:'other'}),rev=await ins({stage:'needs_revision'}),fin=await ins({stage:'final_approval'}),nofmt=await ins({format:null});
 // before: the incident shape is refused for Claude; what already worked keeps working
 assert.equal(await up(CL_UID,open),false,'before: Claude refused for an unassigned staff image in design (the 2026-12-06 403)');
 assert.equal(await up(CL_UID,own),true,'before: own item ok');assert.equal(await up(CL_UID,mine),true,'before: assigned to Claude ok');
 assert.equal(await up(CL_UID,aiTaken),true,'before: approver branch (design_execution ai) ok');
 assert.match(await saveImg(CL_UID,imgO),/غير مسموح بتعديل التصميم/,'before: save_private_design_version refused for Claude');
 assert.match(await saveCar(CL_UID,carO),/غير مسموح بتعديل التصميم/,'before: save_private_carousel refused for Claude');
 assert.equal(await saveImg(CL_UID,own),true,'before: Claude saves its own item');
 // a live body that does not carry the check exactly once stops the migration, nothing changed
 await db.exec(saveV.replace(OLD_CHECK,'public.can_write_private_design(p_content_id) and '+OLD_CHECK));
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/found 2 — review before applying/);await db.exec('rollback');
 assert.equal((await db.query("select to_regprocedure('public.claude_can_upload_design(uuid)') r")).rows[0].r,null,'nothing applied');
 await db.exec(saveV);
 await db.exec(fs.readFileSync(MIG,'utf8'));
 // after
 assert.equal(await up(CL_UID,open),true,'after: Claude uploads output.png');assert.equal(await up(CL_UID,open,'source.png'),true,'source.png');
 assert.equal(await up(CL_UID,rev),true,'needs_revision');assert.equal(await up(CL_UID,fin),true,'final_approval');assert.equal(await up(CL_UID,nofmt),true,'no format (not video)');
 for(const [id,why] of [[taken,'assigned to another person'],[sched,'scheduled'],[ready,'ready_to_publish'],[pub,'published'],[idea,'idea_selection'],[video,'video'],[other,'other brand']])
   assert.equal(await up(CL_UID,id),false,'Claude still refused: '+why);
 assert.equal(await up(CL_UID,open,'reel-cover.png'),false,'other file names: not this policy');
 assert.equal(await up(CL_UID,open,'other.png'),false);
 assert.equal(await up(CL_UID,open,'output.png',PM_UID),false,'owner_id must be the caller');
 // the save RPCs
 assert.equal(await saveImg(CL_UID,imgO),true,'Claude saves the image design');assert.match((await item(imgO)).design_file_url,/^https:.*\/output\.png$/);
 assert.equal(await saveCar(CL_UID,carO),true,'Claude saves the carousel');assert.equal((await item(carO)).carousel_slides.length,2);
 assert.match(await saveImg(CL_UID,sched),/غير مسموح بتعديل التصميم/,'scheduled: refused');assert.match(await saveCar(CL_UID,carS),/غير مسموح بتعديل التصميم/,'scheduled carousel: refused');
 assert.match(await saveImg(CL_UID,imgT),/غير مسموح بتعديل التصميم/,'assigned to another person: refused');assert.match(await saveCar(CL_UID,carT),/غير مسموح بتعديل التصميم/);
 assert.match(await saveImg(DS_UID,imgO),/غير مسموح بتعديل التصميم/,'a plain designer gains nothing');assert.equal(await saveImg(DS_UID,imgT),true,'designer: own assignment as before');
 assert.equal(await saveImg(PM_UID,open),true,'page_manager own item as before');
 const rpc1=await rpcDefs();assert.equal(rpc1.v,rpc0.v.replace(OLD_CHECK,NEW_CHECK));assert.equal(rpc1.c,rpc0.c.replace(OLD_CHECK,NEW_CHECK),'only the permission check changed');
 // nobody else gains anything
 assert.equal(await up(DS_UID,open),false,'a plain designer is still refused for an unassigned item');assert.equal(await up(DS_UID,taken),true,'designer: own assignment as before');
 assert.equal(await up(PM_UID,open),true,'page_manager own item as before');assert.equal(await up(PM_UID,sched),false,'page_manager scheduled as before');
 assert.equal(await up(PM_UID,own),false,'page_manager cannot upload on Claude\'s item');
 assert.equal(await fnDef(),fn0,'can_write_private_design unchanged');assert.equal(await polDef(),pol0,'«private design upload» unchanged');
 assert.equal((await db.query("select has_function_privilege('anon','public.claude_can_upload_design(uuid)','execute') a")).rows[0].a,false);
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal(await up(CL_UID,open),false,'after rollback: back to the old behaviour');assert.equal(await up(CL_UID,own),true);
 assert.equal((await db.query("select to_regprocedure('public.claude_can_upload_design(uuid)') r")).rows[0].r,null);
 assert.deepEqual(await rpcDefs(),rpc0,'rollback restores both RPC bodies byte for byte');
 assert.match(await saveImg(CL_UID,imgO),/غير مسموح بتعديل التصميم/,'after rollback: RPC back to the old behaviour');
 await assert.rejects(()=>db.exec(fs.readFileSync(RB,'utf8')),/مش متطبّق/);await db.exec('rollback');
 // the live dry-run
 const L=fs.readFileSync(LIVE,'utf8'),M=fs.readFileSync(MIG,'utf8');
 assert.ok(L.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()),'live test carries the migration body');assert.match(L.trim(),/rollback;$/);
 const live=new PGlite();
 await live.exec(STUB);
 await live.exec(oldFn);await live.exec(oldPolicy);await live.exec(saveV);await live.exec(saveC);
 await live.exec('grant execute on all functions in schema public to authenticated;');
 await live.query(`insert into public.content_items(id,title,brand,created_by,stage,content_format) values('7f656bce-0000-4000-8000-000000000001','incident','sono','${PM}','scheduled','image_post')`);
 const res=await live.exec(L);
 const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='step')).rows;
 assert.ok(rows.length===17,'all steps reported');for(const r of rows)assert.equal(r.ok,true,r.step+': '+r.detail);
 assert.match(rows.find(r=>r.step.startsWith('0a')).detail,/42501/,'stub reproduces the live 403 before the migration');
 assert.equal((await live.query("select count(*)::int c from pg_policies where policyname='claude design upload'")).rows[0].c,0,'rolled back');
 assert.equal((await live.query("select count(*)::int c from storage.objects")).rows[0].c,0,'no object row left');
 assert.equal((await live.query("select count(*)::int c from public.design_versions")).rows[0].c,0,'no design version left');
 assert.ok(rows.some(r=>r.step.startsWith('5a'))&&rows.some(r=>r.step.startsWith('5d')),'save RPC steps ran');
 console.log('PASS claude design upload: Claude Creative uploads the design of an unassigned item it is designing (the 2026-12-06 403), nothing else widened, staff paths + can_write_private_design unchanged, rollback, save RPCs extended for the same case only, live dry-run green on the stub.');
})().catch(e=>{console.error(e);process.exitCode=1});
