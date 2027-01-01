// ci:fast
// «مفيش غلاف — مفيش نشر» in the screens (owner 2026-12-31). jsdom, the real workflow.js helper and the real reel-cover.js button:
//  - إدارة المحتوى, approver: a video with no cover has no «اعتماد نهائي», shows «⛔ مفيش غلاف — ماتنشرش» with the cover button above it;
//    after the cover is saved the notice goes, «اعتماد نهائي» is back and clicked → ready_to_publish; «طلب تعديل» and ✕ always work;
//  - المصمم: choosing the video file with no cover is stopped BEFORE the upload with the way to make the cover; with a cover it goes on;
//  - تاب النشر: badge + notice + the cover button, no «جدولة» / «نشر السوشيال الآن» / «تأكيد النشر يدويًا»; «إلغاء الجدولة» stays;
//    failed jobs say why, and a cover Facebook refused is shown on a published job;
//  - الأرشيف: a published video with no cover offers the button, one with a cover does not;
//  - who may add a late cover (canEdit), and the website list says the reason in words.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('assert/strict'),path=require('path');
const root=path.resolve(__dirname,'..'),tick=()=>new Promise(r=>setImmediate(r)),src=f=>fs.readFileSync(path.join(root,'assets/js',f),'utf8');
const page=(html='')=>new JSDOM(html,{runScripts:'outside-only',url:'https://example.test'}).window;
const FILE='https://api.test/v.mp4',COVER={cover_image_url:'https://api.test/c.png'};
// reel-cover.js reads document.currentScript.src when it loads
function loadCover(w){w.SSMPDRoles=Object.assign({},w.SSMPDRoles,{canCreateAIDesign:()=>true});Object.defineProperty(w.document,'currentScript',{configurable:true,value:{src:'https://example.test/assets/js/content/reel-cover.js'}});w.eval(src('content/reel-cover.js'));delete w.document.currentScript;}
const coverBtn=el=>[...el.querySelectorAll('.reel-cover-box button')].find(b=>/غلاف الريل/.test(b.textContent));
(async()=>{
 // ---- the helper ----
 const wf=page('<body></body>');wf.eval(src('workflow.js'));const R=wf.SSMPDWorkflow;
 const miss=(cover_settings,content_format='video')=>R.missingCover({content_format,cover_settings});
 assert.equal(miss({}),true);assert.equal(miss(null),true);assert.equal(miss({cover_image_url:'  '}),true);assert.equal(miss({caption_style:'box'}),true);assert.equal(miss(COVER),false);
 assert.equal(miss({},'image_post'),false);assert.equal(miss({},null),false);assert.equal(R.missingCover({content_format:'video'}),false,'not loaded → never hide a button');
 assert.match(R.noCoverNoticeHtml(),/مفيش غلاف — ماتنشرش/);

 // ---- إدارة المحتوى ----
 let w=page('<div id="view-container"></div>'),current,updates=[];
 w.alert=()=>{};w.confirm=()=>true;w.SSMPDI18n={textHtml:s=>s,text:s=>s,html:s=>s};w.SSMPDAuth={currentAdmin:{id:'reviewer',role:'approver'}};
 w.SSMPDWorkflow={STAGES:['initial_approval','in_design','final_approval','ready_to_publish','needs_revision'].map(key=>({key,label:key})),brandBadgeHtml:()=>'',specialtyBadgeHtml:()=>'',contentFormatDetailsHtml:()=>'',contentFormatBadgeHtml:()=>'',stageLabel:s=>s,itemActionsHtml:()=>'',metaLinksSectionHtml:()=>'',brandSelectHtml:()=>'<select id="rv-brand"></select>',specialtySelectHtml:()=>'<select id="rv-specialty"></select>',wireItemActions:()=>{},wireMetaLinksSection:()=>{},draftSubmissionHtml:()=>'',wireDraftSubmission:()=>{},openPublishedPostOptions:()=>{},
  missingDesign:R.missingDesign,noDesignNoticeHtml:R.noDesignNoticeHtml,missingCover:R.missingCover,noCoverNoticeHtml:R.noCoverNoticeHtml};
 w.SSMPDComments={computeCommentStats:()=>({}),commentButtonHtml:()=>'',render:()=>{}};
 w.SSMPDDb={listContentItems:async()=>[current],getContentItem:async()=>current,listAdminsBasic:async()=>[],listAllComments:async()=>[],listMyCommentReads:async()=>[],listDesignersAll:async()=>[],getAppSettings:async()=>null,
  updateContentItem:async(id,patch)=>{updates.push(patch);current={...current,...patch};return current;},logActivity:async()=>{},latestClaudeDesignRequest:async()=>null,listComments:async()=>[{author_id:'reviewer',status:'pending'}],addComment:async()=>({})};
 w.SSMPDDrive={logDesignSent:async()=>{},logDesignUploaded:async()=>{}};w.SSMPDPublicationPreview={mount:()=>{}};w.SSMPDWebsite={mountAction:()=>{}};w.SSMPDCarouselContent={designNote:()=>'',itemHtml:()=>''};w.SSMPDRenderProduction={renderVideoJobSection:()=>{}};
 w.SSMPDDesignStudio={open:()=>{},mount:(slot,item)=>w.SSMPDReelCover.mount(slot,item)};
 loadCover(w);w.eval(src('finance/days-cards.js'));w.eval(src('content/render-review.js'));
 let d=w.document;
 const show=async()=>{w.SSMPDRenderReview.render(d.getElementById('view-container'));await tick();d.querySelector('[data-id="item"]').click();await tick();await tick();};
 const reel={id:'item',title:'وجع حاد في راسك بعد الآيس كريم؟',brand:'dr_dina',content_format:'video',stage:'final_approval',design_execution:'human',assigned_designer:'designer',created_by:'owner',design_file_url:FILE,cover_settings:{},updated_at:new Date().toISOString()};
 current={...reel};await show();
 const approve=()=>d.querySelector('#rv-approve');
 assert.equal(approve().hidden,true);assert.equal(approve().style.display,'none','no final approval while the cover is missing');
 assert.match(d.querySelector('.no-cover-notice').textContent,/مفيش غلاف — ماتنشرش/);
 const make=coverBtn(d);assert.match(make.textContent,/تصميم غلاف الريل/);make.click();
 const editor=d.querySelector('[data-save]').closest('.modal-backdrop');assert.ok(editor,'the cover maker opens');editor.querySelector('.modal-close').click();assert.equal(d.querySelector('[data-save]'),null,'✕ closes it');
 d.querySelector('.reel-cover-box').dispatchEvent(new w.CustomEvent('reel-cover-saved',{bubbles:true,detail:{id:'item',url:COVER.cover_image_url}}));
 assert.equal(d.querySelector('.no-cover-notice'),null);assert.equal(approve().hidden,false);assert.equal(approve().style.display,'');
 approve().click();await tick();await tick();assert.equal(updates.pop().stage,'ready_to_publish');
 current={...reel};await show();d.querySelector('#rv-reject').click();await tick();await tick();await tick();assert.equal(updates.pop().stage,'needs_revision','«طلب تعديل» without a cover');
 current={...reel};await show();d.querySelector('.content-review-modal .modal-close').click();assert.equal(d.querySelector('.modal-backdrop'),null,'✕ closes');
 current={...reel,cover_settings:COVER};w.SSMPDDesignFiles={resolve:async u=>u};await show();assert.equal(d.querySelector('.no-cover-notice'),null);assert.equal(approve().hidden,false,'with a cover: as before');

 // ---- who may add a late cover ----
 const can=(stage,cover_settings)=>w.SSMPDReelCover.canEdit({...reel,stage,cover_settings});
 assert.deepEqual([can('in_design',{}),can('in_design',COVER),can('scheduled',{}),can('published',{}),can('scheduled',COVER),can('published',COVER)],[true,true,true,true,false,false]);

 // ---- تاب النشر ----
 const pw=page('<div id="out"></div>');
 pw.SSMPDWorkflow=Object.assign({},R,{brandSelectHtml:()=>'<select></select>',brandBadgeHtml:()=>'',canEditItem:()=>true});
 pw.SSMPDComments={};pw.SSMPDAuth={currentAdmin:{id:'pm',role:'page_manager'}};pw.SSMPDRoles={hasRole:()=>false};pw.SSMPDDb={};
 pw.SSMPDTikTokPanel={html:()=>''};pw.SSMPDScheduleHistory={sectionHtml:()=>''};pw.SSMPDI18n={textHtml:s=>s};loadCover(pw);
 pw.eval(src('content/render-publish.js').replace('window.SSMPDRenderPublish = { render: render };','window.__pub = { card: renderCard, job: jobStatusHtml, slots: mountCoverSlots };'));
 const out=pw.document.getElementById('out');let redrawn=0;
 const card=(i,mode,job)=>{out.innerHTML=pw.__pub.card(i,{},mode,job);pw.__pub.slots(out,[i],()=>redrawn++);return out;};
 const it={...reel,id:'c1',stage:'ready_to_publish',publish_platforms:['facebook','instagram'],created_by:'pm'};
 let el=card(it,'ready',null);
 assert.ok(el.querySelector('.no-cover-pill')&&el.querySelector('.no-cover-notice'));assert.equal(el.querySelector('[data-schedule]'),null);assert.equal(el.querySelector('[data-publish-now]'),null);
 assert.ok(coverBtn(el),'the cover is made from the card');el.querySelector('.reel-cover-box').dispatchEvent(new pw.CustomEvent('reel-cover-saved',{bubbles:true}));assert.equal(redrawn,1,'the list is drawn again');
 el=card({...it,cover_settings:COVER},'ready',null);assert.ok(el.querySelector('[data-schedule]')&&el.querySelector('[data-publish-now]'));assert.equal(el.querySelector('.no-cover-pill'),null);assert.equal(el.querySelector('.reel-cover-box'),null,'with a cover: as before');
 el=card({...it,design_file_url:null},'ready',null);assert.ok(el.querySelector('.no-design-notice'));assert.equal(el.querySelector('.no-cover-notice'),null,'no file: one notice, the design one');
 const failed={id:'j',status:'failed',error_code:'COVER_MISSING',error_message:'مفيش غلاف — ماتنشرش: …',publish_facebook:true};
 el=card({...it,stage:'scheduled',scheduled_publish_at:new Date().toISOString(),publish_platforms:['facebook','snapchat']},'scheduled',failed);
 assert.match(el.querySelector('.no-cover-job').textContent,/مفيش غلاف — ماتنشرش/);assert.ok(coverBtn(el));assert.equal(el.querySelector('[data-confirm-publish]'),null);assert.ok(el.querySelector('[data-cancel-schedule]'));
 assert.match(pw.__pub.job({...failed,error_code:'COVER_FETCH_ERROR'}),/ملف الغلاف مش بيفتح/);
 assert.match(pw.__pub.job({id:'j2',status:'published',error_code:'FB_COVER',error_message:'فيسبوك مارضيش ياخد الغلاف'}),/fb-cover-job[^]*فيسبوك مارضيش ياخد الغلاف/);
 assert.doesNotMatch(pw.__pub.job({id:'j3',status:'published',error_code:null}),/cover-job/);

 // ---- المصمم: handleUpload from the real file ----
 const dw=page('<div id="upload-status"></div>');dw.SSMPDWorkflow=R;dw.SSMPDComments={};dw.SSMPDAuth={currentAdmin:{id:'d1',role:'designer'}};let uploads=0;
 dw.SSMPDDrive={uploadDesignFile:async()=>{uploads++;throw new Error('stop here');}};dw.SSMPDDb={};
 const design=src('content/render-design.js'),exp=design.match(/window\.SSMPDRenderDesign\s*=\s*\{[^}]*\};/)[0];dw.eval(design.replace(exp,'window.__up=handleUpload;'));
 const status=dw.document.getElementById('upload-status'),box=()=>dw.document.createElement('div'),mp4={type:'video/mp4',name:'reel.mp4',size:10};
 dw.__up(mp4,{...reel,stage:'in_design',design_file_url:null},box());await tick();
 assert.equal(uploads,0,'stopped before the upload');assert.match(status.textContent,/مفيش غلاف للفيديو[^]*تصميم غلاف الريل/);
 dw.__up(mp4,{...reel,stage:'in_design',cover_settings:COVER},box());await tick();await tick();assert.equal(uploads,1,'with a cover the upload starts');

 // ---- source wiring ----
 const arch=src('content/render-archive.js');assert.match(arch,/id="archive-reel-cover"/);assert.match(arch,/W\.missingCover\(item\)\) window\.SSMPDReelCover\.mount\(backdrop\.querySelector\("#archive-reel-cover"\), item\)/);
 const site=src('content/website-publish.js');assert.match(site,/COVER_MISSING:'⛔ مفيش غلاف/);assert.match(site,/esc\(reasons\[st\.last_error\]\|\|st\.last_error\)/);
 assert.match(src('content/render-production.js'),/settings = Object\.assign\(\{\}, item\.cover_settings \|\| \{\}, settings\);\s*window\.SSMPDDb\.updateContentItem\(item\.id, \{ cover_settings: settings \}\)/,'the video settings no longer erase the saved cover');
 console.log('PASS no-cover screens: final approval waits for the cover and comes back after it, designer stopped before the upload, publish card offers the cover, failed jobs say why, late cover only when missing.');
})().catch(e=>{console.error(e);process.exitCode=1;});
