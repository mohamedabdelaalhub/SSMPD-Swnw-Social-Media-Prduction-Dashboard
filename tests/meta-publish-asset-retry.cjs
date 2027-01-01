// ci:fast
// meta-publish-process: a network blip while copying the design must not fail the post for good (main chat 7, 2026-12-07:
// Dr. Dina reel job 6d2e6aeb failed on «فشل رفع الملف لـSupabase Storage: … connection reset» for a 3MB video).
// The real Edge Function source, fetch / storage / database mocked:
//  - rehostImageToStorage retries a network-class failure (connection reset, fetch TypeError, AbortError, HTTP 5xx / 429)
//    twice with 500ms then 1500ms backoff, then succeeds;
//  - a 4xx source / wrong type is NOT retried;
//  - in processJob, a persistent network failure puts the job back in the queue (status pending, ASSET_UPLOAD_RETRY,
//    scheduled a few minutes later) while attempt_count < 4, and fails only on the 4th run;
//  - a missing/broken source keeps the final VIDEO_FETCH_ERROR / IMAGE_FETCH_ERROR (failed) on the first run.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
let handler,fetchPlan=[],fetchCalls=0,storePlan=[],storeCalls=0,sleeps=[],dbWrites=[],content;
async function mockFetch(url){fetchCalls++;const step=fetchPlan.length?fetchPlan.shift():'ok';
  if(step==='reset')throw new Error('error sending request for url (https://api.swnwclinics.com/…): connection reset');
  if(step==='typeerror')throw new TypeError('fetch failed');
  if(step==='abort'){const e=new Error('The signal has been aborted');e.name='AbortError';throw e;}
  if(typeof step==='number')return new Response(step===404?'gateway timeout while looking up the file':'upstream says '+step,{status:step});
  if(step==='html')return new Response('<html>',{status:200,headers:{'content-type':'text/html'}});
  return new Response(new Uint8Array([1,2,3]),{status:200,headers:{'content-type':/cover/.test(String(url))?'image/png':'video/mp4'}});}
async function mockStore(){storeCalls++;const step=storePlan.length?storePlan.shift():'ok';
  if(step==='reset')throw new Error('فشل رفع الملف لـSupabase Storage: connection reset');
  if(step==='denied')throw new Error('فشل رفع الملف لـSupabase Storage: new row violates row-level security policy');
  return 'https://test/stored.mp4';}
const sandbox={console:{log(){},warn(){},error(){}},URL,Request,Response,fetch:mockFetch,Uint8Array,Date,setTimeout,clearTimeout,AbortController,TypeError,Error,
  Deno:{env:{get:k=>k==='SUPABASE_URL'?'https://test.supabase.co':k==='META_PUBLISH_CRON_SECRET'?'cron':'configured'},serve:fn=>handler=fn},
  createClient:()=>admin,makePublishAssetStore:()=>mockStore};
const source=fs.readFileSync('supabase/functions/meta-publish-process/index.ts','utf8').replace(/^import .*;\n/gm,'');
const js=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS},reportDiagnostics:true});assert.equal(js.diagnostics.length,0);
vm.createContext(sandbox);vm.runInContext(fs.readFileSync('assets/js/publication-text.js','utf8'),sandbox);vm.runInContext(js.outputText,sandbox);
let persisted={};
const admin={from(table){let patch;return {select(){return this;},eq(){if(patch){dbWrites.push({table,patch});if(table==='meta_publish_jobs')Object.assign(persisted,patch);return Promise.resolve({error:null});}return this;},order(){return this;},limit(){return this;},update(p){patch=p;return this;},
  maybeSingle:async()=>({data:table==='content_items'?content:table==='meta_brand_config'?{facebook_page_id:'fb-page',instagram_business_account_id:'ig-account'}:null,error:null})};}};
sandbox.admin=admin;
sandbox.sleepSpy=async ms=>{sleeps.push(ms);};
sandbox.mockGraph=async()=>({ok:true,data:{id:'post-1',status_code:'FINISHED',permalink:'https://test/post',permalink_url:'https://test/post',post_id:'post-1',data:[]}});
vm.runInContext('uploadSleep=sleepSpy;graphPost=mockGraph;graphGet=mockGraph;waitInstagramContainers=async()=>null;composeStoryImage=async()=>"https://test/story.jpg";findExistingFacebook=async()=>({found:false});findExistingInstagram=async()=>({found:false});',sandbox);
function reset(f=[],s=[]){fetchPlan=f.slice();storePlan=s.slice();fetchCalls=0;storeCalls=0;sleeps=[];dbWrites=[];persisted={};}
const rehost=(url='https://cdn.example/reel.mp4')=>{sandbox.u=url;return vm.runInContext('rehostImageToStorage(admin,"job-1",u,"",true)',sandbox);};
const reel={title:'نمل وحرقان في رجليك بالليل؟',brand:'dr_dina',caption_text:'كابشن',body:'نص',content_format:'video',design_file_url:'https://cdn.example/reel.mp4',cover_settings:{cover_image_url:'https://cdn.example/cover.png'},carousel_slides:[],agent_raw_output:null};
async function run(c,attempt){content=c;sandbox.job={id:'6d2e6aeb-job',brand:'dr_dina',content_id:'item-1',publish_facebook:true,publish_instagram:false,publish_story:false,attempt_count:attempt};await vm.runInContext('processJob(admin,job)',sandbox);return persisted;}
(async()=>{
 // 1) success after 1 and after 2 transient failures, backoff 500 then 1500
 reset([],['reset']);assert.equal(await rehost(),'https://test/stored.mp4');assert.equal(storeCalls,2);assert.deepEqual(sleeps,[500]);
 reset(['typeerror','abort']);assert.equal(await rehost(),'https://test/stored.mp4');assert.equal(fetchCalls,3);assert.deepEqual(sleeps,[500,1500]);
 reset([503,429]);assert.equal(await rehost(),'https://test/stored.mp4');assert.deepEqual(sleeps,[500,1500],'5xx and 429 are retried');
 // 2) gives up after 2 retries on a persistent network error, and the error is network-class
 reset([],['reset','reset','reset']);await assert.rejects(rehost(),/connection reset/);assert.equal(storeCalls,3);assert.deepEqual(sleeps,[500,1500]);
 // 3) 4xx / wrong type / storage refusal: no retry
 reset([404]);await assert.rejects(rehost(),/HTTP 404/);/* body says «timeout» but 4xx is final */assert.equal(fetchCalls,1);assert.deepEqual(sleeps,[]);
 reset(['html']);await assert.rejects(rehost(),/content-type/);assert.equal(fetchCalls,1);assert.deepEqual(sleeps,[]);
 reset([],['denied']);await assert.rejects(rehost(),/row-level security/);assert.equal(storeCalls,1);assert.deepEqual(sleeps,[]);
 // 4) processJob: the incident (persistent connection reset) goes back to the queue on runs 1–3, fails on run 4
 for(const [attempt,minutes] of [[1,2],[2,5],[3,10]]){
  reset([],['reset','reset','reset']);const t0=Date.now();const r=await run(reel,attempt);
  assert.equal(r.status,'pending','run '+attempt+': back to the queue, not failed');assert.equal(r.error_code,'ASSET_UPLOAD_RETRY');
  assert.match(r.error_message,new RegExp('بعد '+minutes+' دقايق \\(محاولة '+attempt+' من 4\\)'));assert.match(r.error_message,/connection reset/);
  const due=Date.parse(r.scheduled_at)-t0;assert(due>=minutes*60000-1000&&due<=minutes*60000+5000,'scheduled '+minutes+' min later');
 }
 reset([],['reset','reset','reset']);let r=await run(reel,4);
 assert.equal(r.status,'failed','4th run: stop retrying');assert.equal(r.error_code,'VIDEO_FETCH_ERROR');assert.match(r.error_message,/connection reset/);
 // 5) missing / broken source: VIDEO_FETCH_ERROR on the first run, no requeue, no retry
 reset([404]);r=await run(reel,1);assert.equal(r.status,'failed');assert.equal(r.error_code,'VIDEO_FETCH_ERROR');assert.match(r.error_message,/HTTP 404/);assert.equal(fetchCalls,1);assert(!('scheduled_at' in r));
 // 6) image post: same path, IMAGE_FETCH_ERROR kept for a broken source
 const post={...reel,content_format:'image_post',design_file_url:'https://cdn.example/post.png'};
 reset(['typeerror','typeerror','typeerror']);r=await run(post,1);assert.equal(r.status,'pending');assert.equal(r.error_code,'ASSET_UPLOAD_RETRY');
 reset(['html']);r=await run(post,1);assert.equal(r.status,'failed');assert.equal(r.error_code,'IMAGE_FETCH_ERROR');
 // 7) a blip that heals inside the run publishes normally
 reset([],['reset']);r=await run(reel,1);assert.equal(r.status,'published');assert.equal(r.facebook_post_id,'post-1');
 console.log('PASS meta-publish asset retry: 2 quick retries (500/1500ms) on connection reset / TypeError / AbortError / 5xx / 429, none on 4xx / wrong type / RLS; persistent network failure → pending ASSET_UPLOAD_RETRY in 2/5/10 min, failed VIDEO_FETCH_ERROR only on run 4; missing source fails at once; healed blip publishes.');
})().catch(e=>{console.error(e);process.exit(1);});
