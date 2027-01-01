// ci:fast
// meta-publish-process respects claude_hold («⏸ ماتجدولهاش يا Claude») at publish time (main chat 7, 2026-12-06 incident:
// the run set claude_hold on Sono image_post 7f656bce… after scheduling it, the job already existed, a text-only Facebook post
// went out at 10:00 UTC on 12-07). The real Edge Function source, Meta and the database mocked:
//  - held item + job created by Claude, or item scheduled_by Claude → NO Graph call, job failed CLAUDE_HOLD, item untouched;
//  - unchanged: a held item a PERSON scheduled (job + scheduled_by = that person) still publishes; no hold → publishes.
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
const CLAUDE='a0fbdfee-d147-4282-b988-186a9ae3e88c',PERSON='11111111-2222-3333-4444-555555555555';
const withDesign={...base,content_format:'image_post',design_file_url:'https://test/design.png'};
(async()=>{
 // the incident: Claude scheduled it (job + scheduled_by Claude), then put the hold
 let r=await run({...withDesign,claude_hold:true,scheduled_by:CLAUDE},{...job,created_by:CLAUDE});
 assert.equal(calls.length,0,'no Graph call at all: no Facebook, no Instagram, no story');
 assert.equal(r.status,'failed');assert.equal(r.error_code,'CLAUDE_HOLD');assert.match(r.error_message,/موقوفة عن Claude/);
 assert(!dbWrites.some(w=>w.table==='content_items'),'the item is not marked published');
 // the exact incident shape (no design either): the hold wins first, still nothing published
 r=await run({...base,content_format:'image_post',claude_hold:true,scheduled_by:CLAUDE},{...job,created_by:CLAUDE});
 assert.equal(calls.length,0);assert.equal(r.error_code,'CLAUDE_HOLD');
 // job made by Claude even if a person touched scheduled_by; or item scheduled by Claude with a job of unknown creator
 r=await run({...withDesign,claude_hold:true,scheduled_by:PERSON},{...job,created_by:CLAUDE});assert.equal(calls.length,0);assert.equal(r.error_code,'CLAUDE_HOLD');
 r=await run({...withDesign,claude_hold:true,scheduled_by:CLAUDE},{...job,created_by:null});assert.equal(calls.length,0);assert.equal(r.error_code,'CLAUDE_HOLD');
 // link_post (text) held by Claude: nothing either
 r=await run({...base,content_format:'link_post',claude_hold:true,scheduled_by:CLAUDE},{...job,created_by:CLAUDE,publish_instagram:false,publish_story:false});
 assert.equal(calls.length,0);assert.equal(r.error_code,'CLAUDE_HOLD');
 // unchanged: a person scheduled a held item from the dashboard → publishes (the hold only ever stopped Claude)
 r=await run({...withDesign,claude_hold:true,scheduled_by:PERSON},{...job,created_by:PERSON,publish_story:false});
 assert(calls.some(c=>c.path==='fb-page/photos'),'person-scheduled held item still posts');assert.notEqual(r.error_code,'CLAUDE_HOLD');
 // unchanged: Claude job, no hold → publishes
 r=await run({...withDesign,claude_hold:false,scheduled_by:CLAUDE},{...job,created_by:CLAUDE,publish_story:false});
 assert(calls.some(c=>c.path==='fb-page/photos'));assert.notEqual(r.error_code,'CLAUDE_HOLD');
 // column missing / null → treated as no hold
 r=await run({...withDesign},{...job,created_by:CLAUDE,publish_story:false});assert(calls.some(c=>c.path==='fb-page/photos'));
 console.log('PASS publisher: claude_hold on a Claude-made job / Claude-scheduled item → nothing published, job failed CLAUDE_HOLD; person-scheduled held items and un-held items publish as before. Mocked Meta/database only.');
})().catch(e=>{console.error(e);process.exitCode=1});
