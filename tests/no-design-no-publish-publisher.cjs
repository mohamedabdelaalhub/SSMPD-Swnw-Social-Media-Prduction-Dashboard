// ci:fast
// meta-publish-process «مفيش تصميم — مفيش نشر» (owner 2026-12-07). The real Edge Function source, Meta and the database mocked:
//  - image_post / carousel / video with no design → NO Graph call at all (no text-only Facebook post, no Instagram, no story),
//    job status «failed» (never «partial»), error_code DESIGN_MISSING with the clear message, the content item is not touched;
//  - the 2026-12-06 incident job (facebook + instagram + story, image_post, design_file_url NULL) → nothing published;
//  - unchanged: an image_post WITH a design publishes the photo; a link_post with no design still posts its text.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
let handler,calls=[],dbWrites=[],content;
const sandbox={console,URL,Request,Response,fetch,Uint8Array,Date,setTimeout,clearTimeout,AbortController,Deno:{env:{get:k=>k==='SUPABASE_URL'?'https://test.supabase.co':k==='META_PUBLISH_CRON_SECRET'?'cron':'configured'},serve:fn=>handler=fn},createClient:()=>admin,makePublishAssetStore:()=>async()=>'https://test/stored.png'};
const source=fs.readFileSync('supabase/functions/meta-publish-process/index.ts','utf8').replace(/^import .*;\n/gm,'');
const js=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS},reportDiagnostics:true});assert.equal(js.diagnostics.length,0);
vm.createContext(sandbox);vm.runInContext(fs.readFileSync('assets/js/publication-text.js','utf8'),sandbox);vm.runInContext(js.outputText,sandbox);
let persisted={};
const admin={from(table){let patch;return {select(){return this;},eq(){if(patch){dbWrites.push({table,patch});if(table==='meta_publish_jobs')Object.assign(persisted,patch);return Promise.resolve({error:null});}return this;},order(){return this;},limit(){return this;},update(p){patch=p;return this;},
  maybeSingle:async()=>({data:table==='content_items'?content:table==='meta_brand_config'?{facebook_page_id:'fb-page',instagram_business_account_id:'ig-account'}:null,error:null})};}};
sandbox.admin=admin;
sandbox.mockGraph=async(path,payload)=>{calls.push({path,payload});return {ok:true,data:{id:path.endsWith('/media_publish')?'ig-media':'post-1',status_code:'FINISHED',permalink:'https://test/post',permalink_url:'https://test/post',post_id:'post-1',data:[]}};};
vm.runInContext('graphPost=mockGraph;graphGet=mockGraph;waitInstagramContainers=async()=>null;rehostImageToStorage=async()=>"https://test/rehosted.png";composeStoryImage=async()=>"https://test/story.jpg";findExistingFacebook=async()=>({found:false});findExistingInstagram=async()=>({found:false});',sandbox);
const job={id:'9b618bb8-job',brand:'sono',content_id:'7f656bce-item',publish_facebook:true,publish_instagram:true,publish_story:true,attempt_count:1};
async function run(c,j=job){content=c;calls=[];dbWrites=[];persisted={};sandbox.job=j;await vm.runInContext('processJob(admin,job)',sandbox);return persisted;}
const base={title:'الشتا ومفيش شمس؟ واقي الشمس لسه ضروري',brand:'sono',caption_text:'كابشن',body:'نص',design_file_url:null,carousel_slides:[],agent_raw_output:null};
(async()=>{
 // the incident
 let r=await run({...base,content_format:'image_post'});
 assert.equal(calls.length,0,'no Graph call: no text-only Facebook post, no Instagram, no story');
 assert.equal(r.status,'failed');assert.notEqual(r.status,'partial');
 assert.equal(r.error_code,'DESIGN_MISSING');assert.match(r.error_message,/^مفيش تصميم — ماتنشرش/);
 assert(!dbWrites.some(w=>w.table==='content_items'),'the item is not marked published');
 assert(!('story_error' in r),'story not attempted');
 // blank design url is not a design either; carousel / video keep their own (already failing) checks, still nothing published
 r=await run({...base,content_format:'image_post',design_file_url:''});assert.equal(calls.length,0);assert.equal(r.error_code,'DESIGN_MISSING');
 r=await run({...base,content_format:'carousel'});assert.equal(calls.length,0);assert.equal(r.status,'failed');
 r=await run({...base,content_format:'video'});assert.equal(calls.length,0);assert.equal(r.status,'failed');
 // retry of a job that already had a story flag set changes nothing
 r=await run({...base,content_format:'image_post'},{...job,attempt_count:3});assert.equal(calls.length,0);assert.equal(r.error_code,'DESIGN_MISSING');
 // unchanged: with a design → photo post; link_post without design → text post
 r=await run({...base,content_format:'image_post',design_file_url:'https://test/design.png'},{...job,publish_story:false});
 assert(calls.some(c=>c.path==='fb-page/photos'),'photo posted');assert(!calls.some(c=>c.path==='fb-page/feed'),'never text-only');assert.notEqual(r.error_code,'DESIGN_MISSING');
 r=await run({...base,content_format:'link_post'},{...job,publish_instagram:false,publish_story:false});
 assert(calls.some(c=>c.path==='fb-page/feed'),'link_post still posts its text');assert.notEqual(r.error_code,'DESIGN_MISSING');
 console.log('PASS publisher: post/carousel/reel with no design → nothing published on any platform, job failed DESIGN_MISSING (not partial), no story; normal photo and link posts unchanged. Mocked Meta/database only.');
})().catch(e=>{console.error(e);process.exitCode=1});
