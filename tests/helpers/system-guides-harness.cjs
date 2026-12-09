// Real «دليل النظام» screen (assets/js/render-guides.js + roles.js + the page stylesheets in index order) with a mocked
// server that behaves like the migration: RLS by role on system_guides / guide_reads, guide_page_urls paths, signed URLs, mark read,
// matrix for super_admin / general_manager only. Page images = the real guide pages in docs/ui-references/mockups/system-guides-assets.
const fs=require('fs'),path=require('path');
const ROOT=path.resolve(__dirname,'..','..');
const CSS=['styles','ui-motion','dashboard-theme','dashboard-glass','swnw-calm','system-guides'];
const BK=JSON.parse(fs.readFileSync(path.join(ROOT,'scripts/guides/booking.titles.json'),'utf8'));
const AS=JSON.parse(fs.readFileSync(path.join(ROOT,'scripts/guides/reception-assistant.titles.json'),'utf8'));
const G=(n)=>'73000000-0000-4000-8000-'+String(n).padStart(12,'0');
const day=d=>new Date(Date.now()-d*864e5).toISOString();
const DEFAULT_GUIDES=[
 {id:G(1),slug:'booking',title:'حجز موعد — كل الخيارات',summary:'الحجز بالخطوات من أول المريض لحد التأكيد، والتصليحات',roles:['reception','customer_service'],pages:28,page_titles:BK,version:1,sort:10,updated_at:day(1),img:'bk'},
 {id:G(2),slug:'reception-assistant',title:'مساعد الاستقبال ✦',summary:'تكتب الحجز بكلامك والمساعد يجهّزه ويحصّله',roles:['reception'],pages:14,page_titles:AS,version:2,sort:20,updated_at:day(2),img:'as'},
 {id:G(3),slug:'shift-close',title:'تقفيل الوردية',summary:'تعدّ الخزنة وتقفل وتسلّم للي بعدك',roles:['reception'],pages:9,page_titles:Array.from({length:9},(_,i)=>'تقفيل — صفحة '+(i+1)),version:1,sort:30,updated_at:day(20)},
 {id:G(4),slug:'refunds',title:'الاسترداد وحساب الطبيب',summary:'تسوية الاسترداد ومستحقات الطبيب خطوة بخطوة',roles:['financial_manager','accountant'],pages:12,page_titles:Array.from({length:12},(_,i)=>i===4?'تسوية الخصم على الأتعاب':'الحسابات — صفحة '+(i+1)),version:1,sort:40,updated_at:day(3)},
 {id:G(5),slug:'phone-attendance',title:'الحضور بالموبايل',summary:'تسجيل الحضور والانصراف بالسيلفي',roles:['reception','nursing','page_manager','designer','accountant','financial_manager'],pages:6,page_titles:Array.from({length:6},(_,i)=>'الحضور — صفحة '+(i+1)),version:1,sort:50,updated_at:day(10)}
];
async function openGuides(browser,width,height,role,opts={}){
 const GUIDES=opts.guides||DEFAULT_GUIDES;   // a test may add its own guide rows (e.g. tests/expenses-guide-ui.cjs)
 const page=await browser.newPage({viewport:{width,height},deviceScaleFactor:opts.dpr||1,timezoneId:'Africa/Cairo'}),errors=[];
 page.on('pageerror',e=>errors.push(e.message));page.on('console',m=>{if(m.type()==='error'&&!/Failed to load resource/.test(m.text()))errors.push(m.text());});
 await page.route('**/*',r=>{const u=new URL(r.request().url());
  if(u.origin==='https://sg.test'){
   if(u.pathname==='/')return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body style="margin:0;padding:16px;background:var(--calm-canvas,#EEF0F3)"><main id="view-container"></main></body></html>'});
   const m=u.pathname.match(/^\/img\/([0-9a-f-]+)\/v\d+\/p-(\d+)\.webp$/);
   if(m){const g=GUIDES.find(x=>x.id===m[1]),n=+m[2],dir=path.join(ROOT,'docs/ui-references/mockups/system-guides-assets');const max=g&&g.img==='bk'?6:4;
    const f=g&&g.img?path.join(dir,g.img+'-'+String(((n-1)%max)+1).padStart(2,'0')+'.jpg'):path.join(dir,'bk-01.jpg');return r.fulfill({path:f,contentType:'image/jpeg'});}
   if(u.pathname.startsWith('/dl/'))return r.fulfill({contentType:'application/pdf',body:'%PDF-1.4'});
   const f=path.join(ROOT,u.pathname);if(f.startsWith(path.join(ROOT,'assets')+path.sep)&&fs.existsSync(f))return r.fulfill({path:f});}
  return r.abort();});
 await page.goto('https://sg.test/');
 for(const f of CSS)await page.addStyleTag({url:'/assets/css/'+f+'.css'});
 await page.addScriptTag({url:'/assets/js/roles.js'});
 await page.evaluate(([role,guides,reads])=>{
  const BOSS=['super_admin','general_manager'],me={id:'74000000-0000-4000-8000-000000000001',role,roles:[role],name:'موظف',active:true};
  window.calls=[];window.SSMPDAuth={currentAdmin:me};window.SSMPDToast={show:(t,k)=>window.calls.push({toast:t,kind:k})};
  const vis=g=>BOSS.includes(role)||g.roles.includes(role);window.__reads=reads.slice();
  const result=data=>({data,error:null});
  function q(table){const st={table,filters:[]};const api={select(){return api;},eq(k,v){st.filters.push([k,v]);return api;},order(){return api;},
    then(res,rej){window.calls.push({from:table,filters:st.filters});let data;
     if(table==='system_guides')data=guides.filter(vis).map(g=>{const c=Object.assign({},g);delete c.img;return c;});
     else if(table==='guide_reads')data=window.__reads.filter(r=>r.admin_id===me.id);else data=[];
     return Promise.resolve(result(data)).then(res,rej);}};return api;}
  const storage={from(b){return {createSignedUrls(paths,ttl){window.calls.push({sign:paths.length,bucket:b,ttl});return Promise.resolve(result(paths.map(p=>({path:p,signedUrl:'https://sg.test/img/'+p}))));},
    createSignedUrl(p,ttl,o){window.calls.push({signOne:p,bucket:b,ttl,download:o&&o.download});return Promise.resolve(result({signedUrl:'https://sg.test/dl/'+p}));}};}};
  function rpc(name,args){window.calls.push({rpc:name,args});const g=args&&guides.find(x=>x.id===args.p_guide);
   if(name==='guide_page_urls'){if(!g||!vis(g))return Promise.resolve({data:null,error:{message:'الدليل ده مش متاح لدورك'}});
    const from=Math.max(1,args.p_from||1),to=Math.min(g.pages,args.p_to||g.pages,from+39),items=[];for(let n=from;n<=to;n++)items.push({n,path:g.id+'/v'+g.version+'/p-'+String(n).padStart(3,'0')+'.webp',title:g.page_titles[n-1]||''});
    return Promise.resolve(result({guide_id:g.id,version:g.version,pages:g.pages,bucket:'system-guides',pdf_path:g.id+'/v'+g.version+'/guide.pdf',items}));}
   if(name==='mark_guide_read'){if(!g||!vis(g))return Promise.resolve({data:null,error:{message:'الدليل ده مش متاح لدورك'}});if(args.p_version!==g.version)return Promise.resolve({data:null,error:{message:'الدليل اتحدّث'}});
    window.__reads.push({admin_id:me.id,guide_id:g.id,version:g.version});return Promise.resolve(result({guide_id:g.id,version:g.version}));}
   if(name==='guide_reads_matrix'){if(!BOSS.includes(role))return Promise.resolve({data:null,error:{message:'للسوبر أدمن والمدير العام بس'}});
    const people=[['منى أحمد','reception'],['نور محمد','reception'],['هبة عادل','customer_service'],['كريم سامي','accountant'],['سارة خالد','financial_manager'],['عمر سعيد','page_manager']];
    let rows=people.map(([name,r],i)=>({admin_id:'p'+i,name,role:r,guides:guides.filter(x=>x.roles.includes(r)).map((x,j)=>({guide_id:x.id,title:x.title,read:(i+j)%2===0}))}));
    if(args.p_role)rows=rows.filter(x=>args.p_role.split(',').includes(x.role));if(args.p_search)rows=rows.filter(x=>x.name.includes(args.p_search));
    const total=rows.length;rows=rows.slice(args.p_offset||0,(args.p_offset||0)+(args.p_limit||20));return Promise.resolve(result({total,limit:args.p_limit,offset:args.p_offset,rows}));}
   return Promise.resolve({data:null,error:{message:'unexpected rpc '+name}});}
  window.SSMPDDb={client:{from:q,rpc,storage}};
 },[role,GUIDES,opts.reads||[]]);
 await page.addScriptTag({url:'/assets/js/render-guides.js'});
 await page.evaluate(()=>window.SSMPDSystemGuides.render(document.getElementById('view-container')));
 return {page,errors};
}
module.exports={openGuides,GUIDES:DEFAULT_GUIDES};
