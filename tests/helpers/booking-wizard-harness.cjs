// Real «حجز موعد» (4-step wizard, owner 2026-12-06) for tests and screenshots: every stylesheet of index.html in order, every reception
// script of index.html in order (so every booking module the live app has is there), real server functions on PGlite (helpers/reception.cjs)
// in a LIVE workspace, signed in as a RECEPTION member. No network. opts.capacity={booked,capacity} stands in for the doctor's day
// load (clinic_reception_auto_book 'capacity', a migration this harness does not load) — display only.
const fs=require('fs'),path=require('path'),boot=require('./reception.cjs');
const ROOT=path.resolve(__dirname,'..','..');
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
const MIGS=['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere','booking_payer_kind','reception_home_visit_notes'];
function indexAssets(){const s=fs.readFileSync(path.join(ROOT,'index.html'),'utf8');
 const css=[...s.matchAll(/href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]);
 const js=[...s.matchAll(/src="(assets\/js\/[^"?]+)/g)].map(m=>m[1]).filter(f=>/\/reception\/|patients\/doctor-grades\.js|latin-digits\.js|\/select-search\.js$/.test(f));
 return {css,js};}
async function openBooking(browser,opts={}){
 const role=opts.role||'reception',width=opts.width||1280,height=opts.height||900;
 const {db,rpc,as,id}=await boot(MIGS);
 await db.exec('reset role');await db.exec("alter table admins add column if not exists name text");
 await db.exec(fs.readFileSync(path.join(ROOT,'supabase/migrations',fs.readdirSync(path.join(ROOT,'supabase/migrations')).find(n=>n.endsWith('_reception_booking_drafts.sql'))),'utf8'));
 await db.query("update admins set name=case when role='reception' then 'نهى (استقبال)' else 'المدير' end");
 await as(1);
 const today=cairoDay(new Date()),at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');let k=100;const key=()=>'62000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 await db.exec('reset role');await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);
 await db.exec("create schema if not exists storage;create table if not exists storage.objects(bucket_id text,name text);grant usage on schema storage to authenticated;grant insert on storage.objects to authenticated;");
 const snap0=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});
 for(const p of snap0.patients){const arch=(await db.query("insert into public.patients(id) values(gen_random_uuid()) returning id")).rows[0].id;await db.query("update clinic_reception.patients set patient_id=$1 where id=$2",[arch,p.id]);}
 await as(1);await cmd('member',{admin_id:id(3),capabilities:opts.capabilities||['view','book','execute','collect']});
 const provider=snap0.providers[0].id;await cmd('availability',{provider_id:provider,starts_at:at('00:05'),ends_at:at('23:55')});
 if(opts.seed)await opts.seed({db,rpc,as,id,cmd,w,at,today,snap:snap0});
 await as(role==='reception'?3:1);
 const page=await browser.newPage({viewport:{width,height},deviceScaleFactor:opts.dpr||1,timezoneId:'Africa/Cairo'}),errors=[];
 page.on('pageerror',e=>errors.push(e.message));page.on('dialog',d=>{if(opts.onDialog)return opts.onDialog(d);errors.push('dialog: '+d.message());d.dismiss();});
 const calls=[];
 await page.exposeFunction('rxRpc',async(n,a)=>{calls.push({n,a:JSON.parse(JSON.stringify(a||{}))});return rpc(n,a);});
 await page.exposeFunction('rxUpload',async(bucket,p)=>{await db.exec('reset role');await db.query('insert into storage.objects values($1,$2)',[bucket,p]);await as(role==='reception'?3:1);return p;});
 await page.route('**/*',r=>{const u=new URL(r.request().url());if(u.origin==='https://reception.test'){if(u.pathname==='/')return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"></head><body><main id="root"></main></body></html>'});const f=path.join(ROOT,u.pathname);if(f.startsWith(path.join(ROOT,'assets')+path.sep)&&fs.existsSync(f))return r.fulfill({path:f});}return r.abort();});
 await page.goto('https://reception.test/');
 const {css,js}=indexAssets();for(const f of css)await page.addStyleTag({url:'/'+f});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'${role==='reception'?id(3):id(1)}',role:'${role}',name:'نهى (استقبال)'}};window.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['${role}'],hasRole:(a,r)=>r==='${role}',hasAnyRole:(a,l)=>l.indexOf('${role}')>=0};window.__cap=${JSON.stringify(opts.capacity||null)};window.SSMPDDb={client:{rpc:(n,a)=>(n==='clinic_reception_auto_book'&&a&&a.p_action==='capacity'&&window.__cap)?Promise.resolve({data:{days:[{day:a.p_payload.from,booked:window.__cap.booked,capacity:window.__cap.capacity}]},error:null}):rxRpc(n,a).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}})),auth:{getUser:()=>Promise.resolve({data:{user:{id:'rec-uid'}}})},storage:{from:b=>({upload:p=>rxUpload(b,p).then(()=>({data:{path:p},error:null}))})},from:()=>({select:()=>({eq:()=>Promise.resolve({data:[],error:null}),in:()=>Promise.resolve({data:[],error:null}),then:r=>r({data:[],error:null})})})},receptionWorkspaces:()=>Promise.resolve([{id:'${w}',mode:'live'}]),receptionBootstrap:()=>Promise.resolve('${w}'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 for(const f of js)await page.addScriptTag({url:'/'+f}).catch(e=>errors.push('load '+f+': '+e.message));
 /* «حجز جديد» (owner 2026-12-11) asks «حجز موعد» / «بيع مستلزمات» first; these booking tests take «حجز موعد» (the same booking window).
    The chooser itself is tested in tests/reception-new-booking-dom.cjs. opts.keepChooser leaves it for the test. */
 if(!opts.keepChooser)await page.evaluate(()=>new MutationObserver(()=>{const b=document.querySelector('[data-nb-chooser] [data-nb-pick="book"]');if(b)b.click();}).observe(document.body,{childList:true}));
 await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));
 await page.waitForSelector('[data-rx-section]',{timeout:10000});const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();
 return {page,errors,calls,db,rpc,as,id,cmd,w,at,today,snap:snap0,provider};
}
module.exports={openBooking,cairoDay};
