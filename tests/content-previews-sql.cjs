// ci:fast
// 20261212500000_content_previews (PGlite): bucket خاص للنسخ الخفيفة، قراءة بس بصلاحية تصميم المادة، وقائمة التعبئة
// بترجع الصور المؤرشفة (تصميم/شريحة/غلاف) اللي لسه ملهاش نسخة، بالترتيب ومن غير الفيديو؛ والتراجع بيشيل الدالة والسياسة.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261212500000_content_previews.sql','utf8'),R=fs.readFileSync('supabase/rollbacks/20261212500000_content_previews.rollback.sql','utf8');
const C1='11111111-1111-4111-8111-111111111111',C2='22222222-2222-4222-8222-222222222222';
(async()=>{
 const db=new PGlite();
 await db.exec(`create role anon; create role authenticated; create role service_role;
  create schema storage; create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
  create table storage.objects(bucket_id text,name text); alter table storage.objects enable row level security;
  create table public.content_items(id uuid primary key);
  create table public.content_archive_files(id uuid primary key,content_id uuid,kind text,position int,original_bucket text,original_path text,drive_url text,drive_file_id text,storage_deleted_at timestamptz);
  create table public.readers(content_id uuid);
  create function public.can_read_private_design(p uuid) returns boolean language sql stable security definer as $$ select exists(select 1 from public.readers r where r.content_id=p) $$;
  insert into public.content_items values ('${C1}'),('${C2}');`);
 await assert.rejects(()=>new PGlite().exec(M),/content_archive_files/,'refuses to run before the archive migration');
 await db.exec(M);await db.exec(M);// يتشغّل مرتين من غير مشاكل
 const b=(await db.query("select public,file_size_limit,allowed_mime_types from storage.buckets where id='content-previews'")).rows[0];
 assert.deepEqual(b,{public:false,file_size_limit:3145728,allowed_mime_types:['image/jpeg']});
 const f=(id,cid,kind,url,extra={})=>db.query('insert into public.content_archive_files values ($1,$2,$3,0,$4,$5,$6,$7,$8)',[id,cid,kind,extra.bucket||'content-designs','p/'+id,url,extra.fid||null,extra.deleted||null]);
 await f('00000000-0000-4000-8000-000000000001',C1,'design','https://drive.google.com/file/d/D1/view');
 await f('00000000-0000-4000-8000-000000000002',C1,'slide','https://drive.google.com/open?id=S1',{deleted:'2026-12-01'});
 await f('00000000-0000-4000-8000-000000000003',C1,'video','https://drive.google.com/file/d/V1/view',{bucket:'video-inputs'});
 await f('00000000-0000-4000-8000-000000000004',C2,'cover','https://drive.google.com/file/d/K1/view');
 await f('00000000-0000-4000-8000-000000000005',C2,'design','https://drive.google.com/drive/folders/x',{fid:'FID9'});
 await db.exec(`insert into storage.objects values ('content-previews','${C2}/K1.jpg'),('content-designs','${C1}/D1.jpg')`);
 const list=async(after=null,limit=20)=>(await db.query('select id::text,drive_id,kind,storage_deleted_at is not null as gone from public.content_preview_backfill_candidates($1,$2)',[after,limit])).rows;
 let rows=await list();
 assert.deepEqual(rows.map(r=>[r.drive_id,r.kind,r.gone]),[['D1','design',false],['S1','slide',true],['FID9','design',false]],'pending images only, in order, no video, K1 already has one');
 rows=await list('00000000-0000-4000-8000-000000000001',1);assert.deepEqual(rows.map(r=>r.drive_id),['S1'],'pages by id');
 // صلاحية الدالة: service_role بس
 const grants=(await db.query("select grantee from information_schema.routine_privileges where routine_name='content_preview_backfill_candidates' order by 1")).rows.map(r=>r.grantee);
 assert(grants.includes('service_role')&&!grants.includes('authenticated')&&!grants.includes('anon')&&!grants.includes('PUBLIC'),grants.join());
 // سياسة القراءة: نفس صلاحية تصميم المادة، ومسار سليم بس
 await db.exec(`insert into public.readers values ('${C1}'); insert into storage.objects values ('content-previews','${C1}/D1.jpg'),('content-previews','${C2}/X.jpg'),('content-previews','bad/../x.jpg'),('content-designs','${C1}/u/output.png');
  grant usage on schema storage to authenticated; grant select on storage.objects to authenticated; grant execute on function public.can_read_private_design(uuid) to authenticated;`);
 await db.exec('set role authenticated');
 const seen=(await db.query('select bucket_id,name from storage.objects order by 2')).rows.map(r=>r.name);
 await db.exec('reset role');
 assert.deepEqual(seen,[C1+'/D1.jpg'],'only previews of items the user may read');
 const pol=(await db.query("select cmd from pg_policies where policyname='content preview view'")).rows;assert.deepEqual(pol.map(p=>p.cmd),['SELECT']);
 await db.exec(R);
 assert.equal((await db.query("select count(*)::int n from pg_policies where policyname='content preview view'")).rows[0].n,0);
 assert.equal((await db.query("select to_regprocedure('public.content_preview_backfill_candidates(uuid,integer)') is null as gone")).rows[0].gone,true);
 assert.equal((await db.query("select count(*)::int n from storage.objects where bucket_id='content-previews'")).rows[0].n,4,'rollback deletes no files');
 console.log('PASS: content-previews bucket is private and read-only for whoever may read the design; backfill list = archived images without a preview (no video), service-role only; rollback removes the policy and the list, keeps files.');
})().catch(e=>{console.error(e);process.exit(1);});
