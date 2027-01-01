// ci:fast
// meta-publish-process + tiktok-publish-process «مفيش غلاف — مفيش نشر» (owner 2026-12-31). The real sources, Meta and the database mocked:
//  - a reel with no cover → NO Graph call at all (Facebook, Instagram, story), job «failed» COVER_MISSING with the clear message,
//    the item untouched; a job that already went out on one platform is «partial», nothing sent again;
//  - a cover that can't be read → nothing published; a network cut goes back to the queue, a missing file fails COVER_FETCH_ERROR;
//  - with a cover: Instagram gets cover_url, Facebook gets the picture as the video's preferred thumbnail after the post;
//  - Facebook refusing the picture never fails or repeats the post: «published» + FB_COVER; the server rehearsal sends nothing;
//  - image posts are unchanged; TikTok direct posts are stopped too, drafts and videos already received are not.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),ts=require('typescript');
let calls=[],thumbs=[],dbWrites=[],content,persisted={},thumbAnswer=()=>new Response('{"success":true}',{status:200}),broken=null;
async function mockFetch(url,init){url=String(url);
 if(/graph\.facebook\.com\/v[\d.]+\/[^/]+\/thumbnails$/.test(url)){thumbs.push({url,form:init.body});return thumbAnswer();}
 return new Response(new Uint8Array([137,80]),{status:200,headers:{'content-type':'image/png'}});}
const sandbox={console:{log(){},warn(){},error(){}},URL,Request,Response,FormData,Blob,fetch:mockFetch,Uint8Array,Date,setTimeout,clearTimeout,AbortController,Error,TypeError,Deno:{env:{get:k=>k==='SUPABASE_URL'?'https://test.supabase.co':'configured'},serve(){}},createClient:()=>admin,makePublishAssetStore:()=>async()=>'https://test/stored.png'};
const source=fs.readFileSync('supabase/functions/meta-publish-process/index.ts','utf8').replace(/^import .*;\n/gm,'');
const js=ts.transpileModule(source,{compilerOptions:{target:ts.ScriptTarget.ES2022,module:ts.ModuleKind.CommonJS},reportDiagnostics:true});assert.equal(js.diagnostics.length,0);
vm.createContext(sandbox);vm.runInContext(fs.readFileSync('assets/js/publication-text.js','utf8'),sandbox);vm.runInContext(js.outputText,sandbox);
const admin={rpc:async()=>({data:false}),from(table){let patch;return {select(){return this;},eq(){if(patch){dbWrites.push({table,patch});if(table==='meta_publish_jobs')Object.assign(persisted,patch);return Promise.resolve({error:null});}return this;},order(){return this;},limit(){return this;},update(p){patch=p;return this;},
  maybeSingle:async()=>({data:table==='content_items'?content:table==='meta_brand_config'?{facebook_page_id:'fb-page',instagram_business_account_id:'ig-account'}:null,error:null})};}};
sandbox.admin=admin;
sandbox.mockGraph=async(path,payload)=>{calls.push({path,payload});return {ok:true,data:{id:path.endsWith('/media_publish')?'ig-media':'vid-1',status_code:'FINISHED',permalink:'https://test/post',permalink_url:'https://test/post',post_id:'p',data:[]}};};
sandbox.mockRehost=async(a,job,url,suffix='')=>{if(broken&&suffix==='-cover')throw broken;return 'https://test/rehosted'+suffix+(suffix?'.png':'.mp4');};
vm.runInContext('uploadSleep=async()=>{};graphPost=mockGraph;graphGet=mockGraph;waitInstagramContainers=async()=>null;rehostImageToStorage=mockRehost;composeStoryImage=async()=>"https://test/story.jpg";publishStories=async()=>({});findExistingFacebook=async()=>({found:false});findExistingInstagram=async()=>({found:false});',sandbox);
const job={id:'job-1',brand:'dr_dina',content_id:'item-1',publish_facebook:true,publish_instagram:true,publish_story:true,attempt_count:1};
async function run(c,j=job){content=c;calls=[];thumbs=[];dbWrites=[];persisted={};sandbox.job=j;await vm.runInContext('processJob(admin,job)',sandbox);return persisted;}
const reel={title:'وجع حاد في راسك بعد الآيس كريم؟',brand:'dr_dina',caption_text:'كابشن',body:'نص',content_format:'video',design_file_url:'https://x/reel.mp4',cover_settings:{},carousel_slides:[],agent_raw_output:null};
const good={...reel,cover_settings:{cover_image_url:'https://x/reel-cover.png'}};
(async()=>{
 // the incident: published with cover_settings = {}
 for(const cover_settings of [{},null,undefined,{cover_image_url:''},{cover_image_url:'  '},{caption_style:'box'}]){
  const r=await run({...reel,cover_settings});
  assert.equal(calls.length+thumbs.length,0,'nothing sent to Meta');assert.equal(r.status,'failed');assert.equal(r.error_code,'COVER_MISSING');assert.match(r.error_message,/^مفيش غلاف — ماتنشرش/);
  assert(!dbWrites.some(w=>w.table==='content_items'),'the item is not marked published');
 }
 let r=await run(reel,{...job,facebook_post_id:'old'});assert.equal(calls.length,0);assert.equal(r.status,'partial','what already went out stays recorded');
 // unreadable cover
 broken=new Error('HTTP 404');r=await run(good);assert.equal(calls.length,0);assert.equal(r.status,'failed');assert.equal(r.error_code,'COVER_FETCH_ERROR');assert.match(r.error_message,/ملف الغلاف مش راضي يفتح.*HTTP 404/);
 broken=new Error('connection reset');r=await run(good);assert.equal(calls.length,0);assert.equal(r.status,'pending');assert.equal(r.error_code,'ASSET_UPLOAD_RETRY');broken=null;
 // with a cover
 r=await run(good);assert.equal(r.status,'published');assert.equal(r.error_code,null);assert.equal(r.error_message,null);
 assert.equal(calls.find(c=>c.path==='ig-account/media').payload.cover_url,'https://test/rehosted-cover.png');
 assert.equal(calls.filter(c=>c.path==='fb-page/videos').length,1);assert.equal(thumbs.length,1);assert.match(thumbs[0].url,/\/vid-1\/thumbnails$/);
 assert.equal(thumbs[0].form.get('is_preferred'),'true');assert.ok(thumbs[0].form.get('source').size>0);
 // Facebook refuses the picture: the post stays, the reason is on the job
 thumbAnswer=()=>new Response('{"error":{"message":"Unsupported post request"}}',{status:400});
 r=await run(good);assert.equal(r.status,'published');assert.equal(r.error_code,'FB_COVER');assert.match(r.error_message,/الفيديو اتنشر.*Unsupported post request/);assert.equal(calls.filter(c=>c.path==='fb-page/videos').length,1,'never posted twice');assert.equal(thumbs.length,3);
 // server rehearsal: no direct call to Meta
 sandbox.__REHEARSE=true;r=await run(good);assert.equal(thumbs.length,0);assert.equal(r.status,'published');delete sandbox.__REHEARSE;
 // other formats
 r=await run({...reel,content_format:'image_post',design_file_url:'https://x/d.png'});assert.equal(r.status,'published');assert.equal(thumbs.length,0);

 // TikTok: the check sits after the mode is known and before anything is sent
 const tk=fs.readFileSync('supabase/functions/tiktok-publish-process/index.ts','utf8');
 assert.match(tk,/published_urls,cover_settings"\)\.eq\("id", job\.content_id\)/,'the cover is loaded');
 const at=tk.indexOf('if (mode === "direct" && !job.publish_id && !String((content.cover_settings || {}).cover_image_url || "").trim()) throw new Error("مفيش غلاف');
 assert.ok(at>tk.indexOf('const mode = job.mode || "direct";')&&at<tk.indexOf('const account = await refreshIfNeeded'),'stopped before TikTok is contacted');
 console.log('PASS publisher: no cover → nothing on any platform (COVER_MISSING), unreadable cover → retry or COVER_FETCH_ERROR, Facebook + Instagram get the cover, a refused Facebook cover never repeats the post, TikTok direct posts stopped. Mocked Meta/database only.');
})().catch(e=>{console.error(e);process.exitCode=1});
