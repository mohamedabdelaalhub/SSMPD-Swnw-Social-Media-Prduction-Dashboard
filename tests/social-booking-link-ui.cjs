// «طلبات الحجز الآلية» → «ماسنجر / إنستجرام» (owner 2026-12-07; mig 20261207710000). Covers assets/js/reception/auto-booking-requests.js and
// assets/css/reception-workspace.css (4 channel buttons). Playwright on the real reception page (helpers/booking-wizard-harness.cjs): RECEPTION user,
// LIVE workspace, the real public.clinic_reception_social_links / clinic_reception_social_booking_link (the auto-book queue tables are stand-ins
// here: this harness does not load them). 1280 + 390.
//   the 4th button counts conversation bookings (needs action = waiting for reception, not followed up; today); its list shows the channel badge,
//   «✓ اتأكد لوحده» / «محتاج الاستقبال» + the reason, the number told to the customer, the last customer message and Meta's 24-hour window;
//   «عرض المحادثة» opens the conversation (✕ / Esc / outside close it); «تمت المتابعة ✓» is saved by the server and shows who.
const assert=require('node:assert/strict'),fs=require('fs'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const MIG=fs.readFileSync('supabase/migrations/20261207710000_social_booking_link.sql','utf8');
const SHOTS=process.env.RECEPTION_QA;
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 let appt=null;
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,seed:async({db,cmd,at,snap})=>{
   await db.exec('reset role');
   await db.exec(`do $$ begin if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;
     create table if not exists clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(),source text not null,external_id text not null,official_booking_id text,provider_id uuid,
       day date default current_date,starts_at timestamptz,customer_name text,ext_status text default 'active',state text default 'pending',review_kind text,reason text,
       appointment_id uuid,attempts int default 0,updated_at timestamptz default now(),unique(source,external_id));
     create table if not exists clinic_reception.auto_book_settings(id boolean primary key default true,enabled boolean default false,workspace_id uuid,system_admin_id uuid);
     do $x$ begin if to_regprocedure('clinic_reception.auto_book_one(uuid)') is null then
       execute 'create function clinic_reception.auto_book_one(p uuid) returns text language sql as ''select ''''pending''''::text'''; end if; end $x$;`);
   await db.exec(MIG);
   const t=new Date(Date.parse(at('15:00'))+86400000).toISOString();
   await cmd('availability',{provider_id:snap.providers[0].id,starts_at:new Date(Date.parse(at('00:05'))+86400000).toISOString(),ends_at:new Date(Date.parse(at('23:55'))+86400000).toISOString()});
   appt=(await cmd('book',{patient_id:snap.patients[0].id,provider_id:snap.providers[0].id,service_id:snap.services[0].id,starts_at:t,source:'facebook'})).id;
   await db.exec('reset role');
   await db.query(`insert into clinic_reception.external_bookings(source,external_id,official_booking_id,provider_id,starts_at,customer_name,state,appointment_id) values('masa','M-88001','M-88001',$1,$2,'منى تجربة','booked',$3)`,[snap.providers[0].id,t,appt]);
   await db.query(`insert into clinic_reception.external_bookings(source,external_id,provider_id,starts_at,customer_name,state,review_kind,reason) values('whatsapp','req-ig-2',$1,$2,'سارة مثال','review','patient','الرقم على ملفين — اختار المريض')`,[snap.providers[0].id,t]);
   const link=async p=>{await db.exec('reset role;set role service_role');try{return (await db.query('select public.clinic_reception_social_booking_link($1::jsonb) r',[JSON.stringify(p)])).rows[0].r;}finally{await db.exec('reset role');}};
   const now=Date.now(),tr=n=>[{from:'customer',text:'عايزة أحجز كشف جلدية',at:new Date(now-6e5).toISOString()},{from:'agent',text:'أهلاً بيكي، الاسم بالكامل إيه؟',at:new Date(now-5e5).toISOString()},{from:'customer',text:n,at:new Date(now-4e5).toISOString()}];
   let r=await link({channel:'messenger',conversation_id:'fb:900000000000001',booking_request_id:'req-fb-1',official_booking_id:'M-88001',customer_name:'منى تجربة',phone:'+201000000042',for_whom:'self',transcript:tr('أكّد'),last_customer_message_at:new Date(now-4e5).toISOString()});
   assert.deepEqual([r.status,r.booking_no],['confirmed','M-88001']);
   r=await link({channel:'instagram',conversation_id:'ig:17800000000002',booking_request_id:'req-ig-2',customer_name:'سارة مثال',phone:'+201011111021',for_whom:'child',transcript:tr('بنتي اسمها ليلى'),last_customer_message_at:new Date(now-23*3600e3).toISOString()});
   assert.equal(r.status,'waiting_reception');
 }});
 const {page,errors,db,w}=h;
 await page.evaluate(()=>{const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));window.SSMPDDb=Object.assign(window.SSMPDDb||{},{client:{rpc}});});
 await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-ab-open="social"]');
 const card=page.locator('#auto-booking-requests-rx'),btn=card.locator('[data-ab-open="social"]');
 await page.waitForFunction(()=>document.querySelector('[data-ab-open="social"] .ab-total').textContent==='2');
 assert.equal((await btn.locator('.ab-name').textContent()),'ماسنجر / إنستجرام');assert.match(await btn.locator('.ab-sub').textContent(),/1 محتاج إجراء/);
 assert.equal(await card.locator('[data-ab-open]').count(),4);
 await btn.click();await page.waitForSelector('[data-ab-soc]');
 const rows=card.locator('[data-ab-soc]');assert.equal(await rows.count(),2);
 const fb=card.locator('[data-ab-soc="req-fb-1"]'),ig=card.locator('[data-ab-soc="req-ig-2"]');
 assert.match(await fb.textContent(),/ماسنجر[\s\S]*اتأكد لوحده[\s\S]*رقم الحجز M-88001[\s\S]*آخر رسالة: «أكّد»[\s\S]*باقي 23 ساعة/);
 assert.match(await ig.textContent(),/إنستجرام[\s\S]*محتاج الاستقبال[\s\S]*\(الحجز لطفل\)[\s\S]*الرقم على ملفين — اختار المريض[\s\S]*آخر رسالة: «بنتي اسمها ليلى»[\s\S]*باقي \d+ دقيقة على مهلة ميتا/);
 // the conversation: opens, ✕ / Esc / outside close it
 await fb.locator('[data-ab-conv]').click();const dlg=page.locator('[data-ab-convbox] [role="dialog"]');await dlg.waitFor();
 assert.match(await dlg.textContent(),/ماسنجر — منى تجربة[\s\S]*عايزة أحجز كشف جلدية[\s\S]*الاسم بالكامل إيه؟[\s\S]*أكّد[\s\S]*للاطلاع بس/);
 assert.equal(await dlg.locator('.cu').count(),2);if(SHOTS)await page.screenshot({path:SHOTS+'/social-conversation-'+width+'.png'});
 await page.click('[data-ab-conv-close]');assert.equal(await page.locator('[data-ab-convbox]').count(),0,'✕ closes');
 await fb.locator('[data-ab-conv]').click();await page.keyboard.press('Escape');assert.equal(await page.locator('[data-ab-convbox]').count(),0,'Esc closes');
 await fb.locator('[data-ab-conv]').click();await page.mouse.click(5,5);assert.equal(await page.locator('[data-ab-convbox]').count(),0,'outside closes');
 if(SHOTS)await page.screenshot({path:SHOTS+'/social-list-'+width+'.png'});
 // «تمت المتابعة ✓» → saved by the server (as reception), shows who; the «needs action» count drops
 await ig.locator('[data-ab-follow]').click();
 await page.waitForFunction(()=>/✓ اتابعه/.test((document.querySelector('[data-ab-soc="req-ig-2"]')||{}).textContent||''));
 await db.exec('reset role');assert((await db.query(`select followed_up_by from clinic_reception.social_booking_links where booking_request_id='req-ig-2'`)).rows[0].followed_up_by,'saved');
 assert.match(await btn.locator('.ab-sub').textContent(),/مفيش حاجة مستنية/);
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();}
 console.log('PASS social booking link UI (reception user, live workspace, real RPCs, 1280/390): 4th button «ماسنجر / إنستجرام» with totals / needs action; rows with channel badge, auto-confirmed vs waiting + reason, booking number, last message, 24-hour window; «عرض المحادثة» (✕ / Esc / outside); «تمت المتابعة ✓» saved by the server.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
