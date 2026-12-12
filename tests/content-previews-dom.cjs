// ci:fast
// تاب إدارة المحتوى (2026-12-12): الصور اللي اتنقلت لـ Drive بعد النشر بتتعرض من نسخة خفيفة على السيرفر (content-previews)،
// ولو النسخة مش موجودة أو فشلت بترجع لـ Drive زي الأول. الصور الخاصة اللي لسه على التخزين ما اتغيرتش.
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('jsdom');
const root=__dirname+'/../',read=p=>fs.readFileSync(root+p,'utf8');
const ID='0f6c1d2e-3b4a-4c5d-8e9f-a0b1c2d3e4f5',API='https://api.example.test';
const tick=()=>new Promise(r=>setTimeout(r,20));
(async()=>{
 // ---- design-files: رابط النسخة الخفيفة ومسارها وتوقيعها من bucket content-previews ----
 const w=new JSDOM('<main></main>',{runScripts:'outside-only',url:'https://dash.example.test/'}).window;
 const signedCalls=[];
 w.SSMPD_CONFIG={supabase:{url:API+'/'}};
 w.SSMPDDb={client:{storage:{from:b=>({createSignedUrl:async(k,s)=>{signedCalls.push([b,k,s]);return k.includes('missing')?{error:{message:'Object not found'}}:{data:{signedUrl:API+'/signed/'+b+'/'+k}};}})}}};
 w.eval(read('assets/js/content/design-files.js'));
 const F=w.SSMPDDesignFiles;
 const pv=F.previewUrl(ID,'https://drive.google.com/file/d/AbC_12-x/view');
 assert.equal(pv,API+'/storage/v1/object/authenticated/content-previews/'+ID+'/AbC_12-x.jpg');
 assert.equal(F.previewUrl(ID,'https://drive.google.com/open?id=Q9'),API+'/storage/v1/object/authenticated/content-previews/'+ID+'/Q9.jpg');
 assert.equal(F.previewUrl(ID,API+'/storage/v1/object/authenticated/content-designs/a/b/output.png'),null,'only Drive links get a preview');
 assert.equal(F.previewUrl('not-a-uuid','https://drive.google.com/file/d/X/view'),null);
 assert.equal(F.previewUrl(ID,'https://evil.example/file/d/X/view'),null);
 assert.equal(F.previewPath(pv),ID+'/AbC_12-x.jpg');
 assert.equal(F.previewPath(API+'/storage/v1/object/authenticated/content-previews/../x.jpg'),null);
 assert.equal(F.path(pv),null,'a preview is not a private design file (studio/save untouched)');
 assert.equal(await F.resolve(pv),API+'/signed/content-previews/'+ID+'/AbC_12-x.jpg');
 assert.deepEqual(signedCalls.at(-1),['content-previews',ID+'/AbC_12-x.jpg',3600]);
 await assert.rejects(()=>F.resolve(API+'/storage/v1/object/authenticated/content-previews/'+ID+'/missing.jpg'),e=>/not found/i.test(e.message),'missing preview rejects so callers fall back to Drive');
 assert.equal(await F.resolve('https://drive.google.com/file/d/X/view'),'https://drive.google.com/file/d/X/view','Drive links unchanged');

 // ---- كروت الأيام (إدارة المحتوى): النسخة الخفيفة الأول، وDrive لو فشلت ----
 const d=new JSDOM('<main id="r"></main>',{runScripts:'outside-only',url:'https://dash.example.test/'}).window;
 const asked=[];let thumbsMode='ok';
 d.SSMPDDesignFiles={previewUrl:F.previewUrl,resolve:async u=>u};
 d.SSMPDThumbs={get:u=>{asked.push(u);return thumbsMode==='ok'?Promise.resolve('blob:https://dash.example.test/'+asked.length):Promise.reject(new Error('Object not found'));}};
 d.eval(read('assets/js/finance/days-cards.js'));
 const DC=d.SSMPDDaysCards;
 function mount(item){const box=d.document.createElement('div');box.innerHTML=DC.thumbHtml(item);d.document.body.append(box);DC.mountThumbs(box,[item]);return box;}
 const archived={id:ID,content_format:'image_post',design_file_url:'https://drive.google.com/file/d/D1/view'};
 let box=mount(archived);await tick();
 assert.equal(asked.at(-1),API+'/storage/v1/object/authenticated/content-previews/'+ID+'/D1.jpg','asks for the server preview');
 let img=box.querySelector('.pbd-thumb img');assert.match(img.src,/^blob:/,'shows the server preview');
 img.dispatchEvent(new d.Event('error'));
 assert.equal(img.src,'https://drive.google.com/thumbnail?id=D1&sz=w240','broken preview falls back to Drive');
 img.dispatchEvent(new d.Event('error'));assert(!img.isConnected,'Drive failing too leaves the placeholder icon');
 thumbsMode='missing';box=mount({...archived,id:ID.replace('f5','f6')});await tick();
 assert.equal(box.querySelector('.pbd-thumb img').src,'https://drive.google.com/thumbnail?id=D1&sz=w240','missing preview falls back to Drive');
 thumbsMode='ok';
 // كاروسيل مؤرشف: أول شريحة
 box=mount({id:ID,content_format:'carousel',carousel_slides:['https://drive.google.com/file/d/S1/view','https://drive.google.com/file/d/S2/view']});await tick();
 assert.equal(asked.at(-1),API+'/storage/v1/object/authenticated/content-previews/'+ID+'/S1.jpg');
 // ريل مؤرشف: الغلاف (مش الفيديو من Drive)
 box=mount({id:ID,content_format:'video',design_file_url:'https://drive.google.com/file/d/V1/view',cover_settings:{cover_image_url:'https://drive.google.com/file/d/C1/view'}});await tick();
 assert.equal(asked.at(-1),API+'/storage/v1/object/authenticated/content-previews/'+ID+'/C1.jpg');
 assert.equal(box.querySelector('.pbd-thumb video'),null,'no Drive video download for the thumb');
 // ريل مؤرشف من غير غلاف: زي الأول (مفيش نسخة خفيفة لفيديو)
 const before=asked.length;box=mount({id:ID,content_format:'video',design_file_url:'https://drive.google.com/file/d/V2/view'});await tick();
 assert.equal(asked.length,before,'no preview for a video file');
 // تصميم خاص لسه على التخزين: نفس الطريق القديم
 const priv=API+'/storage/v1/object/authenticated/content-designs/'+ID+'/u/output.png';
 box=mount({id:ID,content_format:'image_post',design_file_url:priv});await tick();
 assert.equal(asked.at(-1),priv,'private storage designs unchanged');

 // ---- تاب النشر فيه نسخة من نفس الكود: لازم نفس السلوك ----
 const rp=read('assets/js/content/render-publish.js');
 assert(/files\.previewUrl\(it\.id, info\.url\)/.test(rp)&&/attach\(driveThumb\)/.test(rp),'publish tab thumbs use the preview with Drive fallback');
 console.log('PASS: archived Drive images load from the server preview first (list cards, carousel cover slide, reel cover), fall back to Drive when missing or broken; private storage files unchanged.');
})().catch(e=>{console.error(e);process.exit(1);});
