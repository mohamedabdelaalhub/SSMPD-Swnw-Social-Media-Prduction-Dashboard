// ci:fast
// «دليل النظام» server rules (supabase/migrations/20261208300000_system_guides.sql) on PGlite: RLS on system_guides / guide_reads,
// storage SELECT policy, and every RPC's role check — reception / financial_manager / page_manager / general_manager / super_admin.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/system-guides-db.cjs');
(async()=>{const {db,as,aid}=await boot();try{
 await db.exec(fs.readFileSync('supabase/migrations/20261208300000_system_guides.sql','utf8'));
 const q=async(sql,p)=>(await db.query(sql,p||[])).rows,one=async(sql,p)=>(await q(sql,p))[0];
 const fails=async(sql,p,re,why)=>{let ok=false;try{await db.query(sql,p||[]);}catch(e){ok=re.test(e.message);if(!ok)throw e;}assert(ok,why);};
 // publish as super_admin
 await as(1);
 const bk=(await one("select public.upsert_system_guide($1::jsonb) v",[JSON.stringify({slug:'booking',title:'حجز موعد — كل الخيارات',summary:'الحجز بالخطوات',roles:['reception','customer_service'],page_titles:['الغلاف','المحتوى','الحجز العادي'],pdf_path:'x'})])).v;
 const fin=(await one("select public.upsert_system_guide($1::jsonb) v",[JSON.stringify({slug:'refunds',title:'الاسترداد',roles:['financial_manager','accountant'],pages:2,page_titles:['أ','ب']})])).v;
 assert.equal(bk.version,1);assert.equal(bk.pages,3,'pages default = page titles count');
 await as(3);await fails("select public.upsert_system_guide('{\"slug\":\"zz\",\"title\":\"zz\"}'::jsonb)",[],/للسوبر أدمن بس/,'reception cannot publish');
 await as(2);await fails("select public.upsert_system_guide('{\"slug\":\"zz\",\"title\":\"zz\"}'::jsonb)",[],/للسوبر أدمن بس/,'general manager cannot publish');
 // visibility
 const seen=async n=>{await as(n);return (await q('select slug from public.system_guides order by slug')).map(r=>r.slug);};
 assert.deepEqual(await seen(3),['booking'],'reception sees its guide only');
 assert.deepEqual(await seen(4),['refunds'],'financial manager sees its guide only');
 assert.deepEqual(await seen(5),[],'page manager sees none');
 assert.deepEqual(await seen(1),['booking','refunds'],'super sees all');assert.deepEqual(await seen(2),['booking','refunds'],'GM sees all');
 await db.exec('reset role');await db.query("insert into public.admin_extra_roles values($1,'reception')",[aid(5)]);
 assert.deepEqual(await seen(5),['booking'],'extra role counts');await db.exec('reset role');await db.query('delete from public.admin_extra_roles');
 // direct writes refused
 await as(3);await fails("insert into public.guide_reads(admin_id,guide_id,version) values($1,$2,1)",[aid(3),bk.id],/permission denied/,'no direct insert');
 await fails("update public.system_guides set title='x'",[],/permission denied/,'no direct update');
 // page paths
 const pu=(await one('select public.guide_page_urls($1,1,null) v',[bk.id])).v;
 assert.equal(pu.items.length,3);assert.equal(pu.items[2].path,bk.id+'/v1/p-003.webp');assert.equal(pu.items[2].title,'الحجز العادي');assert.equal(pu.bucket,'system-guides');
 await fails('select public.guide_page_urls($1)',[fin.id],/مش متاح لدورك/,'reception cannot open the finance guide');
 // storage policy
 await db.exec('reset role');await db.query("insert into storage.objects(bucket_id,name) values('system-guides',$1),('system-guides',$2),('system-guides','junk')",[bk.id+'/v1/p-001.webp',fin.id+'/v1/p-001.webp']);
 await as(3);assert.deepEqual((await q("select name from storage.objects")).map(r=>r.name),[bk.id+'/v1/p-001.webp'],'storage: reception reads only its guide files');
 await as(5);assert.equal((await q("select name from storage.objects")).length,0,'storage: page manager reads nothing');
 await as(1);assert.equal((await q("select name from storage.objects")).length,2,'storage: super reads guide files, never junk paths');
 // mark read
 await as(3);const mr=(await one('select public.mark_guide_read($1,1) v',[bk.id])).v;assert.equal(mr.version,1);
 await one('select public.mark_guide_read($1,1) v',[bk.id]);assert.equal((await q('select * from public.guide_reads')).length,1,'idempotent; own row visible');
 await fails('select public.mark_guide_read($1)',[fin.id],/مش متاح لدورك/,'cannot mark another role\'s guide');
 await as(6);assert.equal((await q('select * from public.guide_reads')).length,0,'another reception employee does not see my read');
 await as(2);assert.equal((await q('select * from public.guide_reads')).length,1,'GM sees all reads');
 // new version → read resets
 await as(1);const v2=(await one("select public.upsert_system_guide($1::jsonb,true) v",[JSON.stringify({id:bk.id})])).v;assert.equal(v2.version,2);
 await as(3);await fails('select public.mark_guide_read($1,1)',[bk.id],/اتحدّث/,'old version refused');
 // matrix
 await as(3);await fails('select public.guide_reads_matrix()',[],/للسوبر أدمن والمدير العام بس/,'reception has no matrix');
 await as(4);await fails('select public.guide_reads_matrix()',[],/للسوبر أدمن والمدير العام بس/,'financial manager has no matrix');
 await as(2);const m=(await one("select public.guide_reads_matrix('reception',null,50,0) v")).v;
 assert.equal(m.total,2);const r3=m.rows.find(r=>r.admin_id===aid(3));assert.equal(r3.guides.length,1);assert.equal(r3.guides[0].read,false,'read at v1, guide is v2 → لسه');
 await as(3);await one('select public.mark_guide_read($1,2) v',[bk.id]);await as(1);
 const m2=(await one("select public.guide_reads_matrix(null,'استقبال',50,0) v")).v;assert.equal(m2.rows.find(r=>r.admin_id===aid(3)).guides[0].read,true);
 console.log('PASS system guides SQL: visibility by role (+extra roles, super/GM all), no direct writes, page paths + storage policy per role, mark read idempotent + version reset, matrix super/GM only, publish super only.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
