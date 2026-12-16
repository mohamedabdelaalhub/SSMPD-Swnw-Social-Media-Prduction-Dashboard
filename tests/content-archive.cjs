const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');
const root=__dirname+'/../',read=p=>fs.readFileSync(root+p,'utf8');
(async()=>{
 const w=new JSDOM('<main id="r"></main>',{runScripts:'outside-only',url:'https://example.test/'}).window;
 w.SSMPDPublicationText={compose:()=>'نص النشر',source:()=>'caption_text'};
 w.SSMPDDesignFiles={resolve:async u=>u};
 w.eval(read('assets/js/content/publication-preview.js'));
 const mount=item=>{const el=w.document.createElement('div');w.document.body.append(el);w.SSMPDPublicationPreview.mount(el,item,{details:false});return el;};
 // image post archived on Drive -> iframe preview + link + archive note
 let el=mount({brand:'sono',content_format:'image_post',design_file_url:'https://drive.google.com/file/d/AbC123/view',media_archived_at:'2026-10-13T00:00:00Z'});
 assert.equal(el.querySelector('iframe').src,'https://drive.google.com/file/d/AbC123/preview');
 assert(/drive\.google\.com\/file\/d\/AbC123/.test(el.querySelector('a.publication-preview__file').href));
 assert(/اتنقلت لجوجل درايف/.test(el.textContent),'archive note');
 // carousel with Drive slides -> thumbnail images, never the raw view page
 el=mount({brand:'sono',content_format:'carousel',carousel_slides:['https://drive.google.com/file/d/S1/view','https://drive.google.com/file/d/S2/view']});
 const slides=[...el.querySelectorAll('.publication-carousel__slide img')].map(i=>i.src);
 assert.deepEqual(slides,['https://drive.google.com/thumbnail?id=S1&sz=w1080','https://drive.google.com/thumbnail?id=S2&sz=w1080']);
 // video with a Drive reel and a Drive cover
 el=mount({brand:'dr_dina',content_format:'video',design_file_url:'https://drive.google.com/file/d/V1/view',cover_settings:{cover_image_url:'https://drive.google.com/file/d/C1/view'}});
 assert.equal(el.querySelector('iframe').src,'https://drive.google.com/file/d/V1/preview');
 await new Promise(r=>setTimeout(r,20));
 assert.equal(el.querySelector('.publication-preview__cover img').src,'https://drive.google.com/thumbnail?id=C1&sz=w480');
 // a private Supabase file still goes through the signed-url path
 let signedFor=null;w.SSMPDDesignFiles.resolve=async u=>{signedFor=u;return 'https://signed.example/x.png';};
 el=mount({brand:'sono',content_format:'image_post',design_file_url:'https://x.supabase.co/storage/v1/object/authenticated/content-designs/a/b/output.png'});
 await new Promise(r=>setTimeout(r,20));assert(signedFor&&el.querySelector('img'),'supabase file still signed');
 // 2026-12-12: with a server preview (content-previews) the archived item shows it first; Drive stays the fallback
 const PID='0f6c1d2e-3b4a-4c5d-8e9f-a0b1c2d3e4f5',missing=new Set();
 w.SSMPDDesignFiles={previewUrl:(id,u)=>{const m=/\/d\/([\w-]+)/.exec(u);return m?'https://api.test/storage/v1/object/authenticated/content-previews/'+id+'/'+m[1]+'.jpg':null;},
  resolve:async u=>{const m=/content-previews\/[^/]+\/([\w-]+)\.jpg$/.exec(u);if(m&&missing.has(m[1]))throw new Error('Object not found');return m?'https://api.test/signed/'+m[1]+'.jpg':u;}};
 el=mount({id:PID,brand:'sono',content_format:'image_post',design_file_url:'https://drive.google.com/file/d/AbC123/view',media_archived_at:'2026-10-13T00:00:00Z'});
 await new Promise(r=>setTimeout(r,20));
 assert.equal(el.querySelector('.publication-post__media img').src,'https://api.test/signed/AbC123.jpg','server preview shown');
 assert.equal(el.querySelector('iframe'),null,'no heavy Drive viewer when the preview exists');
 assert(/drive\.google\.com\/file\/d\/AbC123/.test(el.querySelector('a.publication-preview__file').href),'original still opens from Drive');
 el.querySelector('.publication-post__media img').dispatchEvent(new w.Event('error'));
 assert.equal(el.querySelector('iframe').src,'https://drive.google.com/file/d/AbC123/preview','broken preview falls back to the Drive viewer');
 missing.add('NoPrev');
 el=mount({id:PID,brand:'sono',content_format:'image_post',design_file_url:'https://drive.google.com/file/d/NoPrev/view'});
 await new Promise(r=>setTimeout(r,20));
 assert.equal(el.querySelector('iframe').src,'https://drive.google.com/file/d/NoPrev/preview','missing preview falls back to the Drive viewer');
 el=mount({id:PID,brand:'sono',content_format:'carousel',carousel_slides:['https://drive.google.com/file/d/S1/view','https://drive.google.com/file/d/NoPrev/view']});
 await new Promise(r=>setTimeout(r,20));
 assert.deepEqual([...el.querySelectorAll('.publication-carousel__slide img')].map(i=>i.src),['https://api.test/signed/S1.jpg','https://drive.google.com/thumbnail?id=NoPrev&sz=w1080']);
 el.querySelector('.publication-carousel__slide img').dispatchEvent(new w.Event('error'));
 assert.equal(el.querySelector('.publication-carousel__slide img').src,'https://drive.google.com/thumbnail?id=S1&sz=w1080','broken slide preview falls back to Drive');
 el=mount({id:PID,brand:'dr_dina',content_format:'video',design_file_url:'https://drive.google.com/file/d/V1/view',cover_settings:{cover_image_url:'https://drive.google.com/file/d/C1/view'}});
 await new Promise(r=>setTimeout(r,20));
 assert.equal(el.querySelector('iframe').src,'https://drive.google.com/file/d/V1/preview','a reel itself still plays from Drive');
 assert.equal(el.querySelector('.publication-preview__cover img').src,'https://api.test/signed/C1.jpg','reel cover from the server preview');
 missing.add('C2');
 el=mount({id:PID,brand:'dr_dina',content_format:'video',design_file_url:'https://drive.google.com/file/d/V1/view',cover_settings:{cover_image_url:'https://drive.google.com/file/d/C2/view'}});
 await new Promise(r=>setTimeout(r,20));
 assert.equal(el.querySelector('.publication-preview__cover img').src,'https://drive.google.com/thumbnail?id=C2&sz=w480','missing cover preview falls back to Drive');
 // wiring: bridge handler, edge function, config, migration
 const gs=read('apps-script/Code.gs');assert(/action === "content_archive"/.test(gs)&&/function handleContentArchive_/.test(gs)&&/Checksum mismatch/.test(gs));
 const fn=read('supabase/functions/content-archive-process/index.ts');
 for(const needle of ['content_archive_candidates','content_archive_commit','content_archive_pending_cleanup','content_archive_mark_cleared','X-Cron-Secret','sha256'])assert(fn.includes(needle),needle);
 assert(fn.indexOf('content_archive_commit')<fn.indexOf('removeAll("content-designs"'),'commit happens before any removal');
 assert(/\[functions\.content-archive-process\]/.test(read('supabase/config.toml')));
 const sql=read('supabase/migrations/202610150001_content_media_archive.sql');
 assert(/interval '2 days'/.test(sql)&&/interval '1 day'/.test(sql)&&/website_publications/.test(sql)&&!/delete\s+from/i.test(sql),'2-day rule, 1-day grace, website guard, no deletes in SQL');
 assert(!/exists \(select 1 from public\.website_publications w where w\.content_id = c\.id and w\.action = 'upsert'\)\)/.test(sql.split('content_archive_commit')[0]),'website items are archived too');
 assert(/'_slides', case when jsonb_typeof/.test(sql)&&/website_auto_enqueue/.test(sql)&&/website_auto_platform/.test(sql),'website payload patch + auto publish');
 assert(/staleWebsite/.test(fn)&&/website-/.test(fn),'temporary website staging files are cleaned');
 // server previews: made right after each image is archived (never blocking), backfill for older items, never removed by cleanup
 const pvs=read('supabase/functions/content-archive-process/previews.ts');
 assert(/PREVIEW_BUCKET = "content-previews"/.test(pvs)&&/PREVIEW_WIDTH = 1080/.test(pvs)&&/encodeJPEG/.test(pvs)&&/drive\.readonly/.test(pvs),'preview helper');
 assert(fn.indexOf('storePreview(admin, item.content_id')>fn.indexOf('content_archive_files").insert')&&/catch \(e\) \{ console\.warn\("content preview failed"/.test(fn),'preview after the archive row, failures only logged');
 assert(/previews_backfill === true/.test(fn)&&/content_preview_backfill_candidates/.test(fn)&&!/remove\(|removeAll\("content-previews"/.test(fn.split('async function backfillPreviews')[1]),'backfill mode removes nothing');
 assert(!/content-previews/.test(fn.split('if (!body.skip_cleanup)')[1].split('return json(report)')[0]),'cleanup never touches previews');
 const pmig=read('supabase/migrations/20261212500000_content_previews.sql');
 assert(/'content-previews','content-previews',false/.test(pmig)&&/for select to authenticated/.test(pmig)&&!/for (insert|update|delete)/.test(pmig)&&!/delete\s+from/i.test(pmig),'private bucket, read-only policy, no deletes');
 assert(/grant execute on function public\.content_preview_backfill_candidates\(uuid,integer\) to service_role/.test(pmig)&&/from public, anon, authenticated/.test(pmig),'backfill list is service-role only');
 assert(fs.existsSync(root+'supabase/rollbacks/20261212500000_content_previews.rollback.sql'),'rollback file');
 const worker=read('supabase/functions/website-publish-process/index.ts');assert(/stageForWebsite/.test(worker)&&/readDriveFile/.test(worker)&&/slideDrive/.test(worker),'website worker reads Drive slides/video');
 console.log('PASS: Drive previews for archived items (image/carousel/video/cover), Supabase files unchanged, bridge + edge function + migration wiring.');
})().catch(e=>{console.error(e);process.exit(1);});
