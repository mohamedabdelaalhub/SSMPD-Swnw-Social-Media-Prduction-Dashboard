// ci:fast
// meta-publish-process: Meta (or a file) that never answers must not hold the publisher (owner 2027-01-01: «النشر بيقع في سونو»).
// That day one Instagram call of the server publisher stayed open from 11:00 Cairo; every later post of both pages waited behind it,
// and a Dr. Dina carousel then failed STUCK_TIMEOUT on the fallback because it was claimed together with a reel that was cut.
// The real source with the real graphGet / graphPost; Meta, files and database mocked, the clock runs 1000 times faster:
//  - every call that never answers, or whose body never ends, ends by itself, and the job gets a final state;
//  - Facebook without an answer: Instagram still goes out, the job is «partial» with a message the 15-minute retry picks up;
//    the retry looks the post up first and never posts it twice;
//  - a status check without an answer is «still processing», not an error;
//  - a story whose last step had no answer stays «unconfirmed» and is not sent again; an upload without an answer is sent again;
//  - a design file without an answer puts the job back in the queue;
//  - the fallback claims one job at a time.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
let handler,hang=()=>false,halfBody=()=>false,calls=[],posts=[],job,content,rpc=[],queue=[];
const never=signal=>new Promise((_,no)=>signal&&signal.addEventListener('abort',()=>no(new DOMException('aborted','AbortError'))));
const J=(o,status=200)=>new Response(JSON.stringify(o),{status,headers:{'content-type':'application/json'}});
async function mockFetch(url,init={}){url=String(url);const method=init.method||'GET',u=new URL(url),path=u.pathname.replace(/^\/v[\d.]+\//,''),body=init.body instanceof URLSearchParams?Object.fromEntries(init.body):{};
 const call={method,host:u.host,path,body};calls.push(call);
 if(hang(call))return never(init.signal);
 if(halfBody(call))return new Response(new ReadableStream({start(c){c.enqueue(new TextEncoder().encode('{"id":'));}}),{status:200});
 if(u.host!=='graph.facebook.com')return new Response(new Uint8Array([1,2,3]),{status:200,headers:{'content-type':'image/png'}});
 if(method==='GET'){if(path.endsWith('/published_posts'))return J({data:posts});if(path.endsWith('/media')||path.endsWith('/videos'))return J({data:[]});return J({status_code:'FINISHED',permalink:'https://ig/p',permalink_url:'https://fb/p'});}
 return J({id:path.replace('/','-'),post_id:path.replace('/','-')});}
const sandbox={console:{log(){},warn(){},error(){}},URL,URLSearchParams,Request,Response,Headers,FormData,Blob,fetch:mockFetch,Uint8Array,Date,AbortController,Error,TypeError,clearTimeout,
 setTimeout:(f,ms,...a)=>setTimeout(f,ms/1000,...a),Deno:{env:{get:k=>k==='SUPABASE_URL'?'https://test.supabase.co':k==='META_PUBLISH_CRON_SECRET'?'cron':'configured'},serve:fn=>handler=fn},
 createClient:()=>admin,makePublishAssetStore:()=>async(a,path)=>'https://test/'+path};
const source=fs.readFileSync('supabase/functions/meta-publish-process/index.ts','utf8').replace(/^import .*;\n/gm,'');
const js=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS},reportDiagnostics:true});assert.equal(js.diagnostics.length,0);
const admin={rpc:async(fn,args)=>{rpc.push({fn,args});return {data:fn==='claim_due_meta_publish_jobs'?queue.splice(0,args.p_limit):false,error:null};},
 from(table){let patch;const t={select(){return t;},order(){return t;},limit(){return t;},in(){return t;},gte(){return t;},update(p){patch=p;return t;},
  eq(c,v){if(patch){if(table==='meta_publish_jobs')Object.assign(v===job.id?job:{},patch);return Promise.resolve({error:null});}return t;},
  maybeSingle:async()=>({data:table==='content_items'?content:table==='meta_brand_config'?{facebook_page_id:'fb',instagram_business_account_id:'ig'}:null,error:null}),
  then(r){return Promise.resolve({data:[],error:null}).then(r);}};return t;}};
sandbox.admin=admin;vm.createContext(sandbox);vm.runInContext(fs.readFileSync('assets/js/publication-text.js','utf8'),sandbox);vm.runInContext(js.outputText,sandbox);
vm.runInContext('composeStoryImage=async()=>"https://test/story.jpg"',sandbox);
const image={title:'قيلولة 20 دقيقة تفرق مع مخك',brand:'dr_dina',caption_text:'كابشن',body:'نص',content_format:'image_post',design_file_url:'https://cdn.example/d.png',cover_settings:{},carousel_slides:[],agent_raw_output:null};
const fresh=o=>({id:'job-1',brand:'dr_dina',content_id:'item-1',publish_facebook:true,publish_instagram:true,publish_story:false,attempt_count:1,created_at:new Date().toISOString(),...o});
// «ends by itself»: the whole run has 5 real seconds; before the fix it never ended.
async function run(j,c=image){content=c;calls=[];job=j;sandbox.job={...j};await Promise.race([vm.runInContext('processJob(admin,job)',sandbox),new Promise((_,no)=>setTimeout(()=>no(new Error('the run never ended')),5000))]);return job;}
const sent=p=>calls.filter(c=>c.method==='POST'&&c.path===p).length;
const RETRY=/(unexpected error|try again|retry|temporar|HTTP (429|5[0-9][0-9])|timeout|ماخلصش معالجة|rate limit)/i; // meta_requeue_retryable_jobs()
(async()=>{
 // the incident: Facebook out, then the Instagram call never answers
 for(const how of ['no answer','half an answer']){
  const f=c=>c.method==='POST'&&c.path==='ig/media';hang=how==='no answer'?f:()=>false;halfBody=how==='no answer'?()=>false:f;
  const r=await run(fresh());assert.equal(r.status,'partial',how);assert.equal(r.facebook_post_id,'fb-photos');assert.ok(!r.instagram_media_id);assert.match(r.error_message,RETRY);assert.match(r.error_message,/ماردش خلال 120 ثانية/);}
 halfBody=()=>false;
 // the retry: only Instagram is sent
 hang=()=>false;let r=await run(fresh({facebook_post_id:'fb-photos',attempt_count:2}));assert.equal(r.status,'published');assert.equal(sent('fb/photos'),0);assert.equal(sent('ig/media_publish'),1);
 // Facebook took the post but never answered: the retry finds it and posts nothing again
 hang=c=>c.method==='POST'&&c.path==='fb/photos';r=await run(fresh());assert.equal(r.status,'partial');assert.equal(r.instagram_media_id,'ig-media_publish','Instagram does not wait for Facebook');assert.match(r.error_message,RETRY);
 hang=()=>false;posts=[{id:'real-post',message:vm.runInContext('SSMPDPublicationText',sandbox).compose(image),created_time:new Date().toISOString(),permalink_url:'https://fb/real'}];
 r=await run(fresh({instagram_media_id:'ig-media_publish',attempt_count:2}));assert.equal(r.status,'published');assert.equal(r.facebook_post_id,'real-post');assert.equal(sent('fb/photos'),0,'never posted twice');posts=[];
 // the look-up itself has no answer on a retry: nothing is sent
 hang=c=>c.path==='fb/published_posts';r=await run(fresh({instagram_media_id:'x',attempt_count:2}));assert.equal(r.status,'partial');assert.equal(sent('fb/photos'),0);
 // one status check without an answer = still processing
 let missed=0;hang=c=>c.method==='GET'&&c.path==='ig-media'&&!missed++;r=await run(fresh());assert.equal(r.status,'published');
 // stories: the last step without an answer may have gone out → unconfirmed; an upload without an answer → tried again
 hang=c=>c.path==='fb/photo_stories';r=await run(fresh({publish_story:true}));assert.equal(r.status,'published');assert.equal(r.story_facebook_id,'unconfirmed');assert.equal(r.story_instagram_id,'ig-media_publish');assert.match(r.story_error,/فيسبوك: .*timeout/);
 hang=c=>c.path==='fb/photos'&&c.body.published==='false';r=await run(fresh({publish_story:true}));assert.equal(r.story_facebook_id,null);assert.match(r.story_error,/timeout/);
 // a design file without an answer: back to the queue, nothing sent
 hang=c=>c.host==='cdn.example';r=await run(fresh());assert.equal(r.status,'pending');assert.equal(r.error_code,'ASSET_UPLOAD_RETRY');assert.equal(calls.filter(c=>c.method==='POST').length,0);
 // the fallback: one job per claim, so a cut run leaves the others waiting
 hang=()=>false;content=image;job=fresh();queue=[fresh(),fresh({id:'job-2'})];rpc=[];
 const res=await handler(new Request('https://x',{method:'POST',headers:{'X-Cron-Secret':'cron'}}));assert.equal((await res.json()).processed,2);
 const claims=rpc.filter(c=>c.fn==='claim_due_meta_publish_jobs');assert.equal(claims.length,3);assert(claims.every(c=>c.args.p_limit===1));
 console.log('PASS publisher: a call without an answer ends by itself, the other platform still goes out, the retry never posts twice, stories stay unconfirmed, the fallback claims one job at a time. Mocked Meta/database only.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1)});
