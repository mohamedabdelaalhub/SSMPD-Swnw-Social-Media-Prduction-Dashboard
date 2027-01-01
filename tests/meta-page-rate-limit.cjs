// ci:fast
// «طلبات كتير على الصفحة» (owner 2026-12-12, main chat: «عيد نشره لو مانزلش، وعايز حل دايم للمشكلة دي»).
// 2026-12-12 15:00 Cairo: Dr. Dina's carousel went out on Instagram only — Facebook answered «(#80001) There have been too many calls
// to this Page account» (call_count 114%, estimated_time_to_regain_access 167 min) and the job ended «partial» for good; the comment
// sync kept re-reading ~85 posts every 5 minutes while the page was locked. Checks, with the real sources and Meta/database mocked:
//  - _shared/meta-rate-limit.ts: which Graph errors are rate limits, the usage header, the shared pause (never shortened, hard/soft);
//  - meta-publish-process: a rate-limit answer puts the job back in the queue for when Meta says the page is open again (+2 min),
//    keeps what already went out, records the hard pause; the duplicate check that could not read the page for the same reason
//    waits too (instead of the final «مقدرناش نتأكد» refusal); after 8 runs it ends partial as before; a locked page is not called;
//    a soft pause does not hold publishing; two posts of one page are kept 5 minutes apart without using up an attempt;
//  - both copies of the pause use the same social_settings key and field; the syncs skip a paused page and stop after a rate limit;
//  - تاب النشر shows the waiting message on a pending job.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path'),os=require('node:os'),ts=require('typescript');
const root=path.resolve(__dirname,'..'),read=f=>fs.readFileSync(path.join(root,f),'utf8');
const dir=fs.mkdtempSync(path.join(os.tmpdir(),'rl-'));
const bundle=(src,name)=>{const out=path.join(dir,name+'.cjs');require('./helpers/esbuild.cjs')([path.join(root,src),'--bundle','--format=cjs','--log-level=error',`--outfile=${out}`],{stdio:'inherit'});return require(out);};
const MIN=60_000;
const hdr=o=>({get:k=>o[k.toLowerCase()]??null});

// a tiny social_settings / meta_publish_jobs store
function makeDb(){
  const db={settings:new Map(),jobs:new Map(),writes:[],other:[]};
  db.from=(table)=>{
    const st={table,eqs:{},ins:{},gte:{},patch:null};
    const api={
      select(){return api;},order(){return api;},limit(){return api;},
      eq(k,v){st.eqs[k]=v;if(st.patch){db.writes.push({table,patch:st.patch,where:{...st.eqs}});if(table==='meta_publish_jobs'){const j=db.jobs.get(v)||{id:v};Object.assign(j,st.patch);db.jobs.set(v,j);}return Promise.resolve({error:null});}return api;},
      in(k,v){st.ins[k]=v;return api;},gte(k,v){st.gte[k]=v;return api;},
      update(p){st.patch=p;return api;},
      upsert(row){if(table==='social_settings')db.settings.set(row.key,JSON.parse(JSON.stringify(row.value)));db.writes.push({table,upsert:row});return Promise.resolve({error:null});},
      maybeSingle:async()=>{
        if(table==='social_settings'){const v=db.settings.get(st.eqs.key);return {data:v?{value:v}:null,error:null};}
        if(table==='content_items')return {data:db.content,error:null};
        if(table==='meta_brand_config')return {data:{facebook_page_id:'351361291398271',instagram_business_account_id:'17841468013973493'},error:null};
        return {data:null,error:null};},
      then(res,rej){ // awaited list query (meta_publish_jobs spacing lookup)
        let rows=[...db.jobs.values()].filter(j=>Object.entries(st.eqs).every(([k,v])=>j[k]===v));
        for(const [k,v] of Object.entries(st.ins))rows=rows.filter(j=>v.includes(j[k]));
        for(const [k,v] of Object.entries(st.gte))rows=rows.filter(j=>String(j[k]||'')>=v);
        return Promise.resolve({data:rows,error:null}).then(res,rej);}
    };
    return api;
  };
  return db;
}

(async()=>{
 // ---------- 1) the shared module ----------
 const rl=bundle('supabase/functions/_shared/meta-rate-limit.ts','shared');
 for(const m of ['(#80001) There have been too many calls to this Page account. Wait a bit and try again.','(#4) Application request limit reached',
   '(#17) User request limit reached','(#32) Page request limit reached','(#613) Calls to this api have exceeded the rate limit.','graph 80001: There have been too many calls to this Page account'])
   assert.equal(rl.isMetaRateLimit(m),true,m);
 for(const m of ['(#100) Tried accessing nonexisting field','Graph timeout after 20s','Unsupported get request.','(#40) something','(#4000) other',undefined,null,''])
   assert.equal(rl.isMetaRateLimit(m),false,String(m));
 assert.deepEqual(rl.usageFromHeaders(hdr({'x-business-use-case-usage':JSON.stringify({'351361291398271':[{type:'pages',call_count:114,total_cputime:1,total_time:54,estimated_time_to_regain_access:167}]})})),{pct:114,regainMin:167});
 assert.deepEqual(rl.usageFromHeaders(hdr({'x-app-usage':'{"call_count":12,"total_time":85,"total_cputime":3}'})),{pct:85,regainMin:0});
 assert.deepEqual(rl.usageFromHeaders(hdr({'x-business-use-case-usage':'not json'})),{pct:0,regainMin:0});
 assert.deepEqual(rl.usageFromHeaders(null),{pct:0,regainMin:0});
 let db=makeDb();const t0=Date.parse('2026-12-12T13:21:00Z');
 assert.equal(await rl.cooldownUntil(db,'dr_dina',t0),0,'nothing recorded: go ahead');
 let until=await rl.setCooldown(db,'dr_dina',{hard:true,minutes:167,reason:'(#80001) too many calls',source:'test'},t0);
 assert.equal(until,t0+167*MIN);assert.equal(db.settings.get('meta_cooldown:dr_dina').hard_until,new Date(t0+167*MIN).toISOString());
 assert.equal(await rl.cooldownUntil(db,'dr_dina',t0+MIN),t0+167*MIN);assert.equal(await rl.cooldownUntil(db,'sono',t0+MIN),0,'per brand');
 assert.equal(await rl.setCooldown(db,'dr_dina',{hard:true,minutes:10,reason:'x',source:'test'},t0+MIN),t0+167*MIN,'a pause is never shortened');
 await rl.setCooldown(db,'dr_dina',{hard:false,reason:'usage 85%',source:'test'},t0+MIN);
 assert.equal(db.settings.get('meta_cooldown:dr_dina').soft_until,new Date(t0+21*MIN).toISOString(),'soft pause 20 min, kept beside the hard one');
 assert.equal(db.settings.get('meta_cooldown:dr_dina').hard_until,new Date(t0+167*MIN).toISOString());
 assert.equal(await rl.cooldownUntil(db,'dr_dina',t0+170*MIN),0,'over after the time');
 assert.equal(await rl.setCooldown(db,'x',{hard:true,minutes:9999,reason:'',source:'t'},t0),t0+360*MIN,'at most 6 hours');
 assert.equal(await rl.setCooldown(db,'y',{hard:true,reason:'',source:'t'},t0),t0+30*MIN,'no estimate: 30 minutes');
 const broken={from(){throw new Error('db down');}};
 assert.equal(await rl.cooldownUntil(broken,'dr_dina'),0,'a database error never blocks a sync');
 await rl.setCooldown(broken,'dr_dina',{hard:true,reason:'',source:'t'});

 // ---------- 2) the publisher ----------
 const source=read('supabase/functions/meta-publish-process/index.ts').replace(/^import .*;\n/gm,'');
 const js=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS},reportDiagnostics:true});assert.equal(js.diagnostics.length,0);
 const sandbox={console:{log(){},warn(){},error(){}},URL,URLSearchParams,Request,Response,Headers,fetch:async()=>{throw new Error('no network in tests');},Uint8Array,Date,setTimeout,clearTimeout,AbortController,JSON,
   Deno:{env:{get:k=>k==='SUPABASE_URL'?'https://test.supabase.co':k==='META_PUBLISH_CRON_SECRET'?'cron':'configured'},serve:()=>{}},createClient:()=>null,makePublishAssetStore:()=>async()=>'https://test/x.png'};
 vm.createContext(sandbox);vm.runInContext(read('assets/js/publication-text.js'),sandbox);vm.runInContext(js.outputText,sandbox);
 // Graph: by default everything works; `plan` answers Facebook's /feed (the carousel post) and the page read
 let calls=[],plan={};
 const LIMIT={error:{message:'(#80001) There have been too many calls to this Page account. Wait a bit and try again.',code:80001}};
 const BUC={'x-business-use-case-usage':JSON.stringify({'351361291398271':[{type:'pages',call_count:114,total_time:54,total_cputime:1,estimated_time_to_regain_access:167}]})};
 sandbox.fetch=async(url,init)=>{
   const u=new URL(String(url)),p=u.pathname.replace(/^\/v\d+\.\d+\//,'');calls.push({p,method:init?.method||'GET'});
   const answer=(body,status=200,h={})=>new Response(JSON.stringify(body),{status,headers:{'content-type':'application/json',...h}});
   if(p.endsWith('/published_posts'))return plan.read==='limit'?answer(LIMIT,400,BUC):answer({data:[]});
   if(p.endsWith('/media')&&init?.method!=='POST')return answer({data:[]});
   if(p.endsWith('/feed'))return plan.feed==='limit'?answer(LIMIT,400,BUC):answer({id:'351361291398271_99'});
   if(p.endsWith('/photos'))return answer({id:'photo-'+calls.length});
   if(p.endsWith('/media_publish'))return answer({id:'ig-media-1'});
   if(p.endsWith('/media'))return answer({id:'ig-container-1'});
   return answer({id:'x',permalink:'https://www.instagram.com/p/Dg2XVUmCNzc/',permalink_url:'https://www.facebook.com/351361291398271/posts/99',status_code:'FINISHED'});
 };
 vm.runInContext('waitInstagramContainers=async()=>null;rehostImageToStorage=async(a,b,u)=>u;composeStoryImage=async()=>"https://test/story.jpg";',sandbox);
 const carousel={title:'بتنام في النهار غصب عنك؟ 4 حاجات عن النعاس المفرط',brand:'dr_dina',caption_text:'كابشن',body:'نص',content_format:'carousel',design_file_url:null,
   carousel_slides:[{url:'https://test/s1.png'},{url:'https://test/s2.png'},{url:'https://test/s3.png'}],agent_raw_output:null};
 const baseJob={id:'b20efe9e-job',brand:'dr_dina',content_id:'item-1',publish_facebook:true,publish_instagram:true,publish_story:false,attempt_count:1,
   status:'processing',created_at:'2026-12-11T20:22:22Z',scheduled_at:'2026-12-12T13:00:00Z'};
 vm.runInContext('carouselSlideUrls=(id,s)=>(s||[]).map(x=>x.url);',sandbox);
 async function run(job,setup){db=makeDb();db.content=carousel;db.jobs.set(job.id,{...job});if(setup)setup(db);calls=[];sandbox.admin=db;sandbox.job=job;
   const before=Date.now();await vm.runInContext('processJob(admin,job)',sandbox);return {job:db.jobs.get(job.id),before,db};}

 // a) the incident: Instagram goes out, Facebook says «too many calls» → back to the queue for 167+2 min, nothing lost
 plan={feed:'limit'};
 let r=await run(baseJob);
 assert.equal(r.job.status,'pending','not «partial» for good');assert.equal(r.job.error_code,'META_RATE_LIMIT');
 assert.equal(r.job.instagram_media_id,'ig-media-1','Instagram kept');assert.equal(r.job.facebook_post_id,undefined);
 const at=Date.parse(r.job.scheduled_at);assert(at>=r.before+169*MIN-5000&&at<=Date.now()+169*MIN+5000,'Meta\'s own estimate (167 min) + 2');
 assert.match(r.job.error_message,/طلبات كتير على الصفحة/);assert.match(r.job.error_message,/محاولة 1 من 8/);assert.match(r.job.error_message,/[0-9]/);assert.doesNotMatch(r.job.error_message,/[٠-٩]/,'English digits (rule 8)');
 assert(r.db.settings.get('meta_cooldown:dr_dina').hard_until,'pause recorded for the syncs');assert.equal(r.db.settings.get('meta_cooldown:dr_dina').source,'meta-publish-process');
 assert(!r.db.writes.some(w=>w.table==='content_items'),'the item waits for the whole post');
 // b) the retry: Instagram already done (skipped), the page still locked for reads → waits again instead of «مقدرناش نتأكد»
 plan={read:'limit'};
 r=await run({...baseJob,attempt_count:2,instagram_media_id:'ig-media-1',instagram_permalink:'https://www.instagram.com/p/Dg2XVUmCNzc/'});
 assert.equal(r.job.status,'pending');assert.equal(r.job.error_code,'META_RATE_LIMIT');assert.match(r.job.error_message,/محاولة 2 من 8/);
 assert(!calls.some(c=>c.p.endsWith('/feed')),'nothing posted while the page cannot be checked');assert(!calls.some(c=>c.p.includes('17841468013973493')),'Instagram not touched again');
 // c) the page open again: Facebook only, job published, the item marked published
 plan={};
 r=await run({...baseJob,attempt_count:3,instagram_media_id:'ig-media-1',instagram_permalink:'https://www.instagram.com/p/Dg2XVUmCNzc/'});
 assert.equal(r.job.status,'published');assert.equal(r.job.facebook_post_id,'351361291398271_99');assert.equal(r.job.error_code,null);
 assert(calls.some(c=>c.p.endsWith('/feed')));assert(!calls.some(c=>c.p.includes('17841468013973493')));
 assert(r.db.writes.some(w=>w.table==='content_items'&&w.patch.stage==='published'));
 // d) after 8 runs it ends as before (partial, the error kept)
 plan={feed:'limit'};
 r=await run({...baseJob,attempt_count:8});
 assert.equal(r.job.status,'partial');assert.equal(r.job.error_code,'PUBLISH_ERROR');assert.match(r.job.error_message,/80001/);
 // e) page already locked (by a sync or another job): no call to Meta at all, attempt kept
 plan={};
 r=await run(baseJob,d=>d.settings.set('meta_cooldown:dr_dina',{hard_until:new Date(Date.now()+40*MIN).toISOString()}));
 assert.equal(calls.length,0,'the locked page is not called');assert.equal(r.job.status,'pending');assert.equal(r.job.error_code,'META_RATE_LIMIT');
 assert(Math.abs(Date.parse(r.job.scheduled_at)-(Date.now()+42*MIN))<5000);assert.equal(r.job.attempt_count,1,'the attempt counted by the claim is kept');
 // f) a soft pause (usage close to the limit) does not hold publishing; another brand's pause neither
 r=await run(baseJob,d=>{d.settings.set('meta_cooldown:dr_dina',{soft_until:new Date(Date.now()+15*MIN).toISOString()});d.settings.set('meta_cooldown:sono',{hard_until:new Date(Date.now()+60*MIN).toISOString()});});
 assert.equal(r.job.status,'published');
 // g) spacing: another Dr. Dina post went out 1 min ago → this one waits until 5 min after it, without using up an attempt
 const oneMinAgo=new Date(Date.now()-MIN).toISOString();
 r=await run({...baseJob,attempt_count:1},d=>d.jobs.set('other',{id:'other',brand:'dr_dina',status:'published',last_attempt_at:oneMinAgo}));
 assert.equal(calls.length,0);assert.equal(r.job.status,'pending');assert.equal(r.job.error_code,'PAGE_SPACING');assert.equal(r.job.attempt_count,0);
 assert(Math.abs(Date.parse(r.job.scheduled_at)-(Date.parse(oneMinAgo)+5*MIN))<1000);assert.match(r.job.error_message,/نبعد بينهم/);
 //    a reel of the page still processing on Instagram counts; a job that is itself waiting its turn, another brand, or itself does not
 r=await run(baseJob,d=>d.jobs.set('reel',{id:'reel',brand:'dr_dina',status:'pending',error_code:null,instagram_container_id:'c1',last_attempt_at:oneMinAgo}));
 assert.equal(r.job.error_code,'PAGE_SPACING');
 r=await run(baseJob,d=>{d.jobs.set('w1',{id:'w1',brand:'dr_dina',status:'pending',error_code:'PAGE_SPACING',last_attempt_at:oneMinAgo});
   d.jobs.set('w2',{id:'w2',brand:'dr_dina',status:'pending',error_code:'META_RATE_LIMIT',last_attempt_at:oneMinAgo});
   d.jobs.set('s',{id:'s',brand:'sono',status:'published',last_attempt_at:oneMinAgo});d.jobs.get(baseJob.id).last_attempt_at=oneMinAgo;});
 assert.equal(r.job.status,'published','no ping-pong between waiting jobs');
 //    a post 6 min ago is far enough
 r=await run(baseJob,d=>d.jobs.set('old',{id:'old',brand:'dr_dina',status:'published',last_attempt_at:new Date(Date.now()-6*MIN).toISOString()}));
 assert.equal(r.job.status,'published');
 // h) an ordinary Facebook error is not a rate limit: partial as before
 sandbox.fetch=(orig=>async(url,init)=>String(url).includes('/feed')?new Response(JSON.stringify({error:{message:'(#100) Invalid parameter'}}),{status:400}):orig(url,init))(sandbox.fetch);
 r=await run(baseJob);assert.equal(r.job.status,'partial');assert.equal(r.job.error_code,'PUBLISH_ERROR');

 // ---------- 3) one key, one field, in both copies; the server build anchors still match exactly once ----------
 const pub=read('supabase/functions/meta-publish-process/index.ts'),shared=read('supabase/functions/_shared/meta-rate-limit.ts');
 assert.match(shared,/COOLDOWN_KEY_PREFIX = "meta_cooldown:"/);assert.match(pub,/"meta_cooldown:" \+ brand/);assert.match(pub,/hard_until/);
 const reOf=s=>s.match(/const RATE_LIMIT_RE = (\/.*\/i);/)[1];assert.equal(reOf(pub),reOf(shared),'same rate-limit errors in both copies');
 for(const anchor of ['async function graphPost(path: string, params: Record<string, string>) {\n','Deno.serve(async (req) => {',
   'async function waitInstagramContainers(ids: string[], token: string, maxSeconds: number): Promise<string | null> {\n'])
   assert.equal(pub.split(anchor).length-1,1,'server build anchor: '+anchor.slice(0,40));
 assert.doesNotMatch(pub,/^import .*_shared/m,'the publisher stays import-free (it is also built into the server publisher)');

 // ---------- 4) the syncs leave a paused page alone and stop at the first rate limit ----------
 const comments=read('supabase/functions/meta-comments/index.ts');
 assert.match(comments,/const pausedUntil = await cooldownUntil\(db, brand\);\n  if \(pausedUntil\) \{[^\n]*return; \}/,'comment sync skips a paused page');
 assert.match(comments,/const gget = pageGet\(db, brand\);/,'every page read in syncBrand goes through pageGet');
 assert.match(comments,/filter\(\(j\) => fbListOk && stale\(j\.facebook_post_id\)\)/);assert.match(comments,/filter\(\(j\) => igListOk && stale\(j\.instagram_media_id\)\)/);
 assert.match(comments,/if \(c === undefined \|\| c < 0\) return age > 2 \* 3600e3;/,'posts outside the page list: every 2 hours, not every run');
 assert.match(comments,/pausedBrands\.has\(brand\)\) \{ report\.errors\.push\(`\$\{brand\} syncMessages: paused/);
 assert.match(read('supabase/functions/meta-engagement-sync/index.ts'),/isMetaRateLimit\(result\.error\)[\s\S]*setCooldown\(admin, job\.brand, \{ hard: true/);
 assert.match(read('supabase/functions/meta-insights/index.ts'),/if \(paused\.get\(job\.brand\)\) continue;[\s\S]*errs\.find\(\(e\) => isMetaRateLimit\(e\)\)/);
 assert.match(read('supabase/functions/meta-leadgen-sync/index.ts'),/if \(await cooldownUntil\(admin, b\.brand\)\)[\s\S]*if \(err && isMetaRateLimit\(err\)\)/);
 //    pageGet behaviour (same code as in index.ts, run here): stops after the first rate limit and records the pause; soft pause at ≥80%
 const pg=comments.match(/function pageGet\(db: any, brand: string\) \{[\s\S]*?\n\}\n/)[0];
 const pgjs=ts.transpileModule(pg,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS}}).outputText;
 let gcalls=0,answers=[];const box={gget:async()=>{gcalls++;return answers.shift();},isMetaRateLimit:rl.isMetaRateLimit,SOFT_USAGE_PCT:rl.SOFT_USAGE_PCT,setCooldown:(d,b,o)=>rl.setCooldown(d,b,o)};
 vm.createContext(box);vm.runInContext(pgjs,box);
 db=makeDb();let g=box.pageGet(db,'dr_dina');
 answers=[{ok:true,data:{},usage:{pct:30,regainMin:0}},{ok:false,data:{},error:'(#80001) There have been too many calls to this Page account.',usage:{pct:114,regainMin:167}}];
 assert.equal((await g('a',{})).ok,true);assert.equal((await g('b',{})).ok,false);
 const third=await g('c',{});assert.equal(third.ok,false);assert.match(third.error,/skipped/);assert.equal(gcalls,2,'no call after the rate limit');
 assert(Math.abs(Date.parse(db.settings.get('meta_cooldown:dr_dina').hard_until)-(Date.now()+167*MIN))<5000,'Meta\'s estimate used');
 db=makeDb();g=box.pageGet(db,'sono');answers=[{ok:true,data:{},usage:{pct:85,regainMin:0}},{ok:true,data:{},usage:{pct:90,regainMin:0}}];
 await g('a',{});await g('b',{});assert(db.settings.get('meta_cooldown:sono').soft_until);assert(!db.settings.get('meta_cooldown:sono').hard_until);
 assert.equal(db.writes.filter(w=>w.upsert).length,1,'soft pause written once per run');

 // ---------- 5) تاب النشر: the waiting message on a pending job, cancel still there ----------
 const {JSDOM}=require('jsdom');
 const pd=new JSDOM('<div id="out"></div>',{runScripts:'outside-only',url:'https://example.test'}),pw=pd.window;
 pw.SSMPDWorkflow={brandSelectHtml:()=>'',brandBadgeHtml:()=>''};pw.SSMPDComments={};pw.SSMPDAuth={currentAdmin:{id:'pm',role:'page_manager'}};pw.SSMPDRoles={hasRole:()=>false};
 pw.eval(read('assets/js/content/render-publish.js').replace('window.SSMPDRenderPublish = { render: render };','window.__pub = { job: jobStatusHtml };'));
 const out=pd.window.document.getElementById('out');
 out.innerHTML=pw.__pub.job({id:'j1',status:'pending',publish_facebook:true,publish_instagram:true,instagram_permalink:'https://www.instagram.com/p/Dg2XVUmCNzc/',
   error_code:'META_RATE_LIMIT',error_message:'فيسبوك/انستجرام قالوا «طلبات كتير على الصفحة» وطلبوا نستنى — هنكمّل النشر لوحدنا الساعة 6:22 م بتوقيت القاهرة (محاولة 1 من 8)'});
 assert.match(out.querySelector('.meta-job-wait').textContent,/⏳ .*هنكمّل النشر لوحدنا/);assert(out.querySelector('[data-cancel-meta-job="j1"]'),'«إلغاء النشر التلقائي» still there');
 assert.doesNotMatch(out.textContent,/سبب المشكلة/,'not shown as a problem');
 out.innerHTML=pw.__pub.job({id:'j2',status:'pending',error_code:'PAGE_SPACING',error_message:'فيه منشور تاني على نفس الصفحة اتنشر من دقايق — هننشر ده الساعة 9:05 م'});
 assert.match(out.querySelector('.meta-job-wait').textContent,/نبعد|هننشر ده/);
 out.innerHTML=pw.__pub.job({id:'j3',status:'pending'});assert.equal(out.querySelector('.meta-job-wait'),null,'an ordinary scheduled job shows no message');
 out.innerHTML=pw.__pub.job({id:'j4',status:'partial',error_code:'PUBLISH_ERROR',error_message:'فيسبوك: (#100)'});assert.equal(out.querySelector('.meta-job-wait'),null);assert.match(out.textContent,/سبب المشكلة/);
 console.log('meta-page-rate-limit: ok');
})().catch(e=>{console.error(e);process.exit(1);});
