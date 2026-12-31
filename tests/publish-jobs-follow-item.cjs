// ci:fast
// 20261231860000 + render-publish.js: TikTok and YouTube jobs follow the item, one waiting job each, and no schedule in the past.
// PGlite, the REAL guard_prepublication_revision and the two claim functions (old bodies from the rollback):
//  - before: an edit cancelled the Facebook job only, the other two were claimed with the old text, and a second schedule gave two jobs;
//  - now the three are cancelled, a started one stops the edit, a due job of an item back in approval is not claimed, a sent one is still followed;
//  - jobs already waiting wrongly are cancelled once by the migration; a past schedule is refused to staff, not to the service role;
// then the real schedule() in jsdom: a past date never reaches the review window; a coming one is reviewed with its day, hour and platforms.
const {PGlite}=require('@electric-sql/pglite'),{JSDOM}=require('jsdom'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),read=f=>fs.readFileSync(path.join(root,f),'utf8'),N='20261231860000_publish_jobs_follow_item',MIG=read('supabase/migrations/'+N+'.sql'),RB=read('supabase/rollbacks/'+N+'.rollback.sql');
const OLD=RB.slice(RB.indexOf('-- grant-decision'),RB.indexOf('drop trigger')),ME='00000000-0000-4000-8000-000000000001',T={tiktok:'tiktok_publish_jobs',youtube:'youtube_publish_jobs',meta:'meta_publish_jobs'};
(async()=>{const db=new PGlite();try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;
 create function auth.role() returns text language sql stable as $$select coalesce(nullif(current_setting('t.role',true),''),'authenticated')$$;
 create function public.my_admin_id() returns uuid language sql stable as $$select '${ME}'::uuid$$;create function public.can_manage_all_content() returns boolean language sql stable as $$select true$$;create function public.has_role(r text) returns boolean language sql stable as $$select true$$;
 create table public.content_items(id uuid primary key default gen_random_uuid(),title text,brand text,specialty text,body text,caption_text text,hook_text text,cta_text text,cta_type text,script_text text,design_file_url text,content_format text,content_angle text,topic_service text,advertising_objective text,hypothesis_reason text,video_template text,target_duration_min_seconds int,target_duration_max_seconds int,stage text,created_by uuid,scheduled_publish_at timestamptz,scheduled_by uuid,published_urls jsonb);
 create table public.meta_publish_jobs(id uuid primary key default gen_random_uuid(),content_id uuid,status text default 'pending',scheduled_at timestamptz,created_at timestamptz default clock_timestamp());
 create table public.tiktok_publish_jobs(id uuid primary key default gen_random_uuid(),content_id uuid,status text default 'pending',mode text not null default 'direct',publish_id text,scheduled_at timestamptz,attempts int default 0,last_attempt_at timestamptz,error_message text,created_at timestamptz default clock_timestamp(),updated_at timestamptz);
 create table public.youtube_publish_jobs(id uuid primary key default gen_random_uuid(),content_id uuid,status text default 'pending',upload_url text,scheduled_at timestamptz,attempts int default 0,last_attempt_at timestamptz,error_message text,created_at timestamptz default clock_timestamp(),updated_at timestamptz);`);
 await db.exec(OLD);await db.exec('create trigger content_items_prepublication_revision before update on public.content_items for each row execute function public.guard_prepublication_revision()');
 const v=async(q,a)=>Object.values((await db.query(q,a)).rows[0]||{x:null})[0],back=async f=>{await db.exec('begin');try{await f();}finally{await db.exec('rollback');}};
 const item=(stage='scheduled',h=5)=>v("insert into public.content_items(title,stage,created_by,scheduled_publish_at) values('فيديو',$1,$2,now()+make_interval(hours=>$3)) returning id",[stage,ME,h]);
 const job=(t,c,o={})=>v(`insert into public.${T[t]}(content_id,scheduled_at,status${o.col?','+o.col:''}) values($1,now()+make_interval(hours=>$2),$3${o.col?','+`'${o.val}'`:''}) returning id`,[c,o.h==null?5:o.h,o.status||'pending']);
 const st=async c=>Object.fromEntries(await Promise.all(Object.keys(T).map(async t=>[t,(await db.query(`select status from public.${T[t]} where content_id=$1 order by created_at`,[c])).rows.map(r=>r.status).join(',')])));
 const full=async()=>{const c=await item();for(const t in T)await job(t,c);return c;},edit=c=>db.query("update public.content_items set body='نص جديد',stage='final_approval' where id=$1",[c]);
 // ---- the faults
 await back(async()=>{const c=await full();await edit(c);assert.deepEqual(await st(c),{meta:'cancelled',tiktok:'pending',youtube:'pending'});await job('tiktok',c);assert.equal((await st(c)).tiktok,'pending,pending');
  await db.exec("update public.tiktok_publish_jobs set scheduled_at=now()-interval '1 minute'");assert.equal(await v('select count(*)::int from public.claim_due_tiktok_publish_jobs(9)'),2,'the same video twice');});
 // ---- jobs already waiting when the migration runs
 const gone=await item('final_approval'),dup=await item(),fine=await item(),sent=await item('final_approval');await job('tiktok',gone);await job('youtube',gone);await job('tiktok',dup);await job('tiktok',dup);await job('youtube',dup);await job('youtube',dup);await job('tiktok',fine);await job('youtube',fine);await job('tiktok',sent,{col:'publish_id',val:'P'});await job('tiktok',gone,{col:'mode',val:'inbox'});
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/مختلف عن المتوقع/);await db.exec('rollback');
 assert.deepEqual(await st(gone),{meta:'',tiktok:'cancelled,pending',youtube:'cancelled'},'the inbox draft stays');assert.deepEqual(await st(dup),{meta:'',tiktok:'cancelled,pending',youtube:'cancelled,pending'},'the newest stays');assert.deepEqual(await st(fine),{meta:'',tiktok:'pending',youtube:'pending'});assert.equal((await st(sent)).tiktok,'pending','a video already sent is still followed');
 // ---- an edit takes the three; a started one stops it
 let c=await full();await job('tiktok',c,{col:'mode',val:'inbox'});await edit(c);assert.deepEqual(await st(c),{meta:'cancelled',tiktok:'cancelled,pending',youtube:'cancelled'});assert.equal(await v('select stage from public.content_items where id=$1',[c]),'final_approval');
 for(const [t,s] of [['tiktok',"status='processing'"],['tiktok',"publish_id='P'"],['youtube',"status='processing'"],['youtube',"upload_url='u'"]]){c=await full();await db.query(`update public.${T[t]} set ${s} where content_id=$1`,[c]);await assert.rejects(()=>edit(c),/بدأ/,t+' '+s);assert.equal((await st(c)).meta,'pending','nothing changed');}
 // ---- one job per item: a new one replaces the waiting one, never doubles a running one
 c=await full();await job('tiktok',c);await job('youtube',c);assert.deepEqual(await st(c),{meta:'pending',tiktok:'cancelled,pending',youtube:'cancelled,pending'});
 await db.query("update public.youtube_publish_jobs set status='processing' where content_id=$1 and status='pending'",[c]);await assert.rejects(()=>job('youtube',c),/بيتنشر على يوتيوب دلوقتي/);await job('tiktok',c,{status:'failed'});assert.equal((await st(c)).tiktok,'cancelled,pending,failed');
 // ---- the publishers
 await db.exec('delete from public.tiktok_publish_jobs;delete from public.youtube_publish_jobs');const at={h:-1};const a=await item('needs_revision'),b=await item('scheduled'),p=await item('published');for(const x of [a,b,p]){await job('tiktok',x,at);await job('youtube',x,at);}await job('tiktok',gone,{...at,col:'mode',val:'inbox'});await job('tiktok',sent,{...at,col:'publish_id',val:'P'});
 assert.deepEqual((await db.query('select content_id from public.claim_due_tiktok_publish_jobs(9)')).rows.map(r=>r.content_id).sort(),[b,p,gone,sent].sort());assert.deepEqual((await db.query('select content_id from public.claim_due_youtube_publish_jobs(9)')).rows.map(r=>r.content_id).sort(),[b,p].sort());
 // ---- the time
 c=await item('ready_to_publish',null);const sched=h=>db.query("update public.content_items set stage='scheduled',scheduled_publish_at=now()+make_interval(mins=>$2) where id=$1",[c,h]);await assert.rejects(()=>sched(-15000),/الميعاد ده فات/);await sched(0);await db.query("update public.content_items set published_urls='{}' where id=$1",[c]);await assert.rejects(()=>sched(-60),/فات/);
 await db.exec("select set_config('t.role','service_role',false)");await sched(-60);await db.exec("select set_config('t.role','',false)");await db.query("update public.content_items set published_urls='{\"x\":1}' where id=$1",[c]);
 await db.exec(RB);assert.equal(await v("select count(*)::int from pg_proc where proname in ('publish_job_supersede','guard_schedule_time')"),0);c=await full();await job('tiktok',c);assert.equal((await st(c)).tiktok,'pending,pending','rollback');

 // ---- the screen
 const dom=new JSDOM('<div id="view-container"></div><select id="pb-brand-c1"><option value="sono" selected></option></select><input id="pb-when-c1">',{url:'https://test.invalid',runScripts:'outside-only'}),w=dom.window,d=w.document,toasts=[],saved=[],tick=()=>new Promise(r=>setTimeout(r,5));
 w.SSMPDI18n={textHtml:s=>s,text:s=>s};w.eval(read('assets/js/workflow.js'));w.SSMPDWorkflow.readPlatformCheckboxes=()=>['facebook','instagram'];w.SSMPDPublicationPreview={mount:()=>{}};w.SSMPDComments={};w.SSMPDAuth={currentAdmin:{id:'pm',role:'page_manager'}};w.SSMPDRoles={hasRole:()=>false};w.SSMPDToast={show:t=>toasts.push(t)};w.alert=t=>toasts.push(t);
 w.SSMPDDb={getContentItem:async()=>({id:'c1',stage:'ready_to_publish',title:'فيديو',body:'نص'}),updateContentItem:async(i,x)=>{saved.push(x);return x;},logActivity:async()=>{},createMetaPublishJob:async x=>saved.push(x),listContentItems:async()=>[]};
 w.eval(read('assets/js/content/content-text.js'));w.eval(read('assets/js/content/render-publish.js').replace('window.SSMPDRenderPublish = { render: render };','window.__s = schedule; window.__n = function(f){notify=f;};'));w.__n(t=>toasts.push(t));
 const local=ms=>{const t=new Date(Date.now()+ms),z=n=>String(n).padStart(2,'0');return t.getFullYear()+'-'+z(t.getMonth()+1)+'-'+z(t.getDate())+'T'+z(t.getHours())+':'+z(t.getMinutes());},when=d.getElementById('pb-when-c1');
 when.value=local(-11*864e5);w.__s('c1');await tick();assert.match(toasts.pop(),/الميعاد ده فات/);assert.equal(d.querySelector('.modal-backdrop'),null,'no review window for a past date');
 when.value=local(3*864e5);w.__s('c1');await tick();const line=d.querySelector('[data-when]').textContent;assert.match(line,/هتنزل/);assert.match(line,/فيسبوك/);assert(line.includes(new Date(Date.now()+3*864e5).toLocaleString('ar-EG-u-nu-latn',{weekday:'long'})));assert.equal(saved.length,0);
 d.querySelector('[data-continue]').click();await tick();await tick();assert.equal(saved[0].stage,'scheduled');assert.equal(saved[0].scheduled_publish_at,new Date(when.value).toISOString());w.close();
 console.log('PASS TikTok and YouTube jobs are cancelled with the edit, never doubled, never claimed for an item in approval; no schedule in the past; rollback.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
