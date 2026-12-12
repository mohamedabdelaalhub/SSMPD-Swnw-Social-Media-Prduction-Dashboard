// ci:fast
// «مفيش تصميم — ماتنشرش» in the screens (owner 2026-12-07). jsdom, the real workflow.js helper (same rule as the database trigger):
//  - إدارة المحتوى, approver, final approval of an image_post with NO design: no «اعتماد نهائي» button (the server refuses it, rule 9),
//    a red «⛔ مفيش تصميم — ماتنشرش» notice, «طلب تعديل» still works (clicked → needs_revision) and ✕ closes the window (rule 10);
//    WITH a design: «اعتماد نهائي — جاهز للنشر» is there and clicked → ready_to_publish;
//  - تاب النشر card: no design → badge + notice, no «جدولة» / «نشر السوشيال الآن» / «تأكيد النشر يدويًا»; «إلغاء الجدولة» stays;
//    with a design everything is as before; a job failed with DESIGN_MISSING shows «مفيش تصميم — ماتنشرش»;
//  - «نشر محتاج متابعة» (Today panel) shows the failed job as «مفيش تصميم — ماتنشرش»;
//  - the helper: link_post / NULL format never count as missing; a carousel needs 2 slides; a field not loaded never hides a button.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('assert/strict'),path=require('path');
const root=path.resolve(__dirname,'..'),tick=()=>new Promise(r=>setImmediate(r)),src=f=>fs.readFileSync(path.join(root,'assets/js',f),'utf8');
(async()=>{
 // ---- the helper (real workflow.js) ----
 const wf=new JSDOM('<body></body>',{runScripts:'outside-only',url:'https://example.test'}).window;wf.eval(src('workflow.js'));
 const R=wf.SSMPDWorkflow;
 assert.equal(R.missingDesign({content_format:'image_post',design_file_url:null}),true);
 assert.equal(R.missingDesign({content_format:'image_post',design_file_url:'  '}),true);
 assert.equal(R.missingDesign({content_format:'image_post',design_file_url:'https://x/d.png'}),false);
 assert.equal(R.missingDesign({content_format:'video',design_file_url:null}),true);
 assert.equal(R.missingDesign({content_format:'carousel',design_file_url:'https://x/1.png',carousel_slides:['https://x/1.png']}),true);
 assert.equal(R.missingDesign({content_format:'carousel',carousel_slides:['https://x/1.png','https://x/2.png']}),false);
 assert.equal(R.missingDesign({content_format:'link_post',design_file_url:null}),false);
 assert.equal(R.missingDesign({content_format:null,design_file_url:null}),false);
 assert.equal(R.missingDesign({content_format:'image_post'}),false,'design_file_url not loaded → never hide');
 assert.match(R.noDesignNoticeHtml(),/مفيش تصميم — ماتنشرش/);assert.match(R.NO_DESIGN_MESSAGE,/مفيش تصميم مرفوع — ارفع التصميم الأول/);

 // ---- إدارة المحتوى: final approval as the approver ----
 const dom=new JSDOM('<div id="view-container"></div>',{runScripts:'outside-only',url:'https://example.test'}),w=dom.window;
 let current,updates=[];
 w.alert=()=>{};w.confirm=()=>true;w.SSMPDI18n={textHtml:s=>s,text:s=>s,html:s=>s};w.SSMPDAuth={currentAdmin:{id:'reviewer',role:'approver'}};
 w.SSMPDWorkflow={STAGES:['initial_approval','in_design','final_approval','ready_to_publish','needs_revision'].map(key=>({key,label:key})),brandBadgeHtml:()=>'',specialtyBadgeHtml:()=>'',contentFormatDetailsHtml:()=>'',contentFormatBadgeHtml:()=>'',stageLabel:s=>s,itemActionsHtml:()=>'',metaLinksSectionHtml:()=>'',brandSelectHtml:()=>'<select id="rv-brand"></select>',specialtySelectHtml:()=>'<select id="rv-specialty"></select>',wireItemActions:()=>{},wireMetaLinksSection:()=>{},draftSubmissionHtml:()=>'',wireDraftSubmission:()=>{},openPublishedPostOptions:()=>{},
  missingDesign:R.missingDesign,noDesignNoticeHtml:R.noDesignNoticeHtml};
 w.SSMPDComments={computeCommentStats:()=>({}),commentButtonHtml:()=>'',render:()=>{}};
 w.SSMPDDb={listContentItems:async()=>[current],getContentItem:async()=>current,listAdminsBasic:async()=>[],listAllComments:async()=>[],listMyCommentReads:async()=>[],listDesignersAll:async()=>[],getAppSettings:async()=>null,
  updateContentItem:async(id,patch)=>{updates.push(patch);current={...current,...patch};return current;},logActivity:async()=>{},latestClaudeDesignRequest:async()=>null,
  listComments:async()=>[{author_id:'reviewer',status:'pending'}],addComment:async()=>({})};
 w.SSMPDDrive={logDesignSent:async()=>{},logDesignUploaded:async()=>{}};w.SSMPDDesignStudio={open:()=>{},mount:()=>{}};w.SSMPDPublicationPreview={mount:()=>{}};w.SSMPDWebsite={mountAction:()=>{}};w.SSMPDCarouselContent={designNote:()=>'',itemHtml:()=>''};w.SSMPDRenderProduction={renderVideoJobSection:()=>{}};
 w.eval(src('finance/days-cards.js'));w.eval(src('content/render-review.js'));
 const d=w.document;
 async function show(){w.SSMPDRenderReview.render(d.getElementById('view-container'));await tick();d.querySelector('[data-id="item"]').click();await tick();await tick();}
 current={id:'item',title:'الشتا ومفيش شمس؟',brand:'sono',content_format:'image_post',stage:'final_approval',design_execution:'human',assigned_designer:'designer',created_by:'owner',design_file_url:null,updated_at:new Date().toISOString()};
 await show();
 assert.equal(d.querySelector('#rv-approve'),null,'no final-approval button without a design');
 assert.match(d.querySelector('.no-design-notice').textContent,/مفيش تصميم — ماتنشرش/);
 d.querySelector('#rv-reject').click();await tick();await tick();await tick();
 assert.equal(updates.pop().stage,'needs_revision','«طلب تعديل» sends it back');
 // ✕ closes
 current={...current,stage:'final_approval'};await show();
 const close=d.querySelector('.modal-backdrop .modal-close');assert(close,'✕ present');close.click();assert.equal(d.querySelector('.modal-backdrop'),null,'✕ closes');
 // with a design: the button is back and works
 current={...current,stage:'final_approval',design_file_url:'https://api.test/storage/v1/object/authenticated/content-designs/item/v/output.png'};
 await show();
 assert.equal(d.querySelector('.no-design-notice'),null);
 d.querySelector('#rv-approve').click();await tick();await tick();
 assert.equal(updates.pop().stage,'ready_to_publish','«اعتماد نهائي» → ready_to_publish');

 // ---- تاب النشر card (renderCard / jobStatusHtml from the real file) ----
 const pd=new JSDOM('<div id="out"></div>',{runScripts:'outside-only',url:'https://example.test'}),pw=pd.window;
 pw.SSMPDWorkflow=Object.assign({},R,{brandSelectHtml:()=>'<select></select>',brandBadgeHtml:()=>'',canEditItem:()=>true});
 pw.SSMPDComments={};pw.SSMPDAuth={currentAdmin:{id:'pm',role:'page_manager'}};pw.SSMPDRoles={hasRole:()=>false};
 pw.SSMPDTikTokPanel={html:()=>''};pw.SSMPDScheduleHistory={sectionHtml:()=>''};pw.SSMPDI18n={textHtml:s=>s};
 pw.eval(src('content/render-publish.js').replace('window.SSMPDRenderPublish = { render: render };','window.__pub = { card: renderCard, job: jobStatusHtml };'));
 const out=pd.window.document.getElementById('out');
 const card=(i,mode,job)=>{out.innerHTML=pw.__pub.card(i,{},mode,job);return out;};
 const item={id:'c1',title:'الشتا ومفيش شمس؟',brand:'sono',content_format:'image_post',stage:'ready_to_publish',design_file_url:null,publish_platforms:['facebook','instagram'],created_by:'pm'};
 let el=card(item,'ready',null);
 assert(el.querySelector('.no-design-pill'),'badge');assert(el.querySelector('.no-design-notice'),'notice');
 assert.equal(el.querySelector('[data-schedule]'),null);assert.equal(el.querySelector('[data-publish-now]'),null);
 el=card({...item,design_file_url:'https://x/d.png'},'ready',null);
 assert(el.querySelector('[data-schedule]')&&el.querySelector('[data-publish-now]'),'with a design: unchanged');assert.equal(el.querySelector('.no-design-notice'),null);
 // scheduled, failed job for missing design, manual platform → no «تأكيد النشر يدويًا», «إلغاء الجدولة» stays
 const failed={id:'j',status:'failed',error_code:'DESIGN_MISSING',error_message:'مفيش تصميم — ماتنشرش: …',publish_facebook:true,publish_instagram:true};
 el=card({...item,stage:'scheduled',scheduled_publish_at:new Date().toISOString(),publish_platforms:['facebook','instagram','snapchat']},'scheduled',failed);
 assert.match(el.querySelector('.no-design-job').textContent,/مفيش تصميم — ماتنشرش/);
 assert.equal(el.querySelector('[data-confirm-publish]'),null,'no manual confirm');assert(el.querySelector('[data-cancel-schedule]'),'cancel scheduling stays');
 el=card({...item,stage:'scheduled',design_file_url:'https://x/d.png',publish_platforms:['facebook','snapchat']},'scheduled',{id:'j2',status:'cancelled'});
 assert(el.querySelector('[data-confirm-publish]'),'with a design the manual confirm is unchanged');
 assert.equal(pw.__pub.job({id:'j3',status:'failed',error_code:'PUBLISH_ERROR',error_message:'x'}).includes('no-design-job'),false);

 // ---- «نشر محتاج متابعة» ----
 const od=new JSDOM('<div id="c"></div>',{runScripts:'outside-only',url:'https://example.test'}),ow=od.window;
 ow.SSMPDDb={metaPublishIssues:async()=>[{id:'j',title:'الشتا ومفيش شمس؟',brand:'sono',status:'failed',attempt_count:1,error_message:'مفيش تصميم — ماتنشرش: المادة دي مالهاش تصميم مرفوع'}],metaJobRetry:async()=>{}};
 ow.eval(src('today/ops-panels.js'));
 const api=ow.SSMPDOpsPanels;
 api.publishIssues(od.window.document.getElementById('c'));await tick();await tick();
 assert.match(od.window.document.querySelector('.ops-chip.bad').textContent,/مفيش تصميم — ماتنشرش/);
 console.log('PASS no-design screens: final approval hidden + notice + «طلب تعديل» + ✕, publish card hides schedule/publish/confirm, failed job and follow-up panel say «مفيش تصميم — ماتنشرش»; with a design everything unchanged.');
})().catch(e=>{console.error(e);process.exitCode=1;});
