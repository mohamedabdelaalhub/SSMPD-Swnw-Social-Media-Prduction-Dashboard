// ci:fast
// Messenger / Instagram booking link (owner 2026-12-07; mig 20261207710000; contract agreed with the WhatsApp-agent chat). PGlite with
// stand-ins for the auto-book queue (auto_book_one books a «clear» booking, sends an unclear one to review):
//   service role only; bad channel / key / transcript answered as {ok:false,error}; the agent may call BEFORE its booking reaches the queue
//   ('received') — the row attaches by trigger when it arrives; a pending booking is booked in the SAME call ('confirmed', booking_no =
//   Masa number or B-XXXXXX, doctor, time) only when auto-book is on; unclear → 'waiting_reception' (+ reason); same request id twice =
//   one row (transcript kept / replaced, last 20, text ≤ 1000, from customer|agent); the system account's claims are restored;
//   reception lists links (badge channel, 24-hour window, transcript) and marks «تمت المتابعة» once; rollback.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const MIG='supabase/migrations/20261207710000_social_booking_link.sql',RB='supabase/rollbacks/20261207710000_social_booking_link.rollback.sql';
(async()=>{const db=new PGlite();const q=(t,p)=>db.query(t,p),one=async(t,p)=>(await q(t,p)).rows[0];
 const ws='00000000-0000-4000-8000-000000000001',staffU='00000000-0000-4000-8000-0000000000aa',staffA='00000000-0000-4000-8000-0000000000ab',sysU='00000000-0000-4000-8000-0000000000ad',sysA='00000000-0000-4000-8000-0000000000ac',doc='00000000-0000-4000-8000-0000000000d1';
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema clinic_reception;
  grant usage on schema public,clinic_reception to authenticated,service_role;
  create table public.admins(id uuid primary key,user_id uuid,name text,active boolean default true);
  create function public.my_admin_id() returns uuid language sql stable as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text default 'live');
  create table clinic_reception.providers(id uuid primary key,workspace_id uuid,name text,department text,active boolean default true);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,provider_id uuid,starts_at timestamptz,status text default 'booked');
  create table clinic_reception.auto_book_settings(id boolean primary key default true,enabled boolean default false,workspace_id uuid,system_admin_id uuid);
  create table clinic_reception.audit(id bigint generated always as identity primary key,workspace_id uuid not null,actor_id uuid not null,action text not null,entity_id uuid,created_at timestamptz default now(),detail jsonb not null default '{}');
  create table clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(),source text not null,external_id text not null,official_booking_id text,provider_id uuid,
    day date default current_date,starts_at timestamptz,customer_name text,ext_status text default 'active',state text default 'pending',review_kind text,reason text,
    appointment_id uuid,attempts int default 0,updated_at timestamptz default now(),unique(source,external_id));
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql security definer as $$declare me uuid:=public.my_admin_id();begin if me is null then raise exception 'سجل الدخول';end if;return me;end$$;
  -- stand-in for the real queue step: books «واضح» bookings as whoever the claims say, sends the rest to review
  create table public.who_booked(admin uuid);
  create function clinic_reception.auto_book_one(p_id uuid) returns text language plpgsql security definer as $$
  declare b clinic_reception.external_bookings%rowtype; a uuid; begin
    select * into b from clinic_reception.external_bookings where id=p_id for update;
    insert into public.who_booked values(public.my_admin_id());
    if b.customer_name like '%واضح%' and b.customer_name not like '%مش واضح%' then
      insert into clinic_reception.appointments(workspace_id,provider_id,starts_at) values('${ws}',b.provider_id,b.starts_at) returning id into a;
      update clinic_reception.external_bookings set state='booked',appointment_id=a where id=p_id; return 'booked';
    end if;
    update clinic_reception.external_bookings set state='review',review_kind='patient',reason='الرقم على ملفين — اختار المريض' where id=p_id; return 'review'; end $$;`);
 await q(`insert into public.admins values($1,$2,'نهى (استقبال)',true),($3,$4,'الحجز التلقائي',true)`,[staffA,staffU,sysA,sysU]);
 await q(`insert into clinic_reception.workspaces values($1,'live')`,[ws]);await q(`insert into clinic_reception.providers values($1,$2,'د. أحمد مثال','جلدية',true)`,[doc,ws]);
 await q(`insert into clinic_reception.auto_book_settings values(true,false,$1,$2)`,[ws,sysA]);
 const M=fs.readFileSync(MIG,'utf8');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);
 const svc=async p=>{await db.exec('reset role;set role service_role');try{return (await one('select public.clinic_reception_social_booking_link($1::jsonb) r',[JSON.stringify(p)])).r;}finally{await db.exec('reset role');}};
 const staff=async(a,p={})=>{await db.exec(`reset role;set role authenticated;select set_config('request.jwt.claim.sub','${staffU}',false)`);try{return (await one('select public.clinic_reception_social_links($1,$2,$3::jsonb) r',[ws,a,JSON.stringify(p)])).r;}finally{await db.exec("reset role;select set_config('request.jwt.claim.sub','',false)");}};
 const tomorrow=new Date(Date.now()+86400000).toISOString().slice(0,10)+'T15:00:00Z';
 const tr=[...Array(25)].map((_,i)=>({from:i%2?'agent':'customer',text:(i===24?'أكّد ':'رسالة '+i)+'x'.repeat(i===3?1500:0),at:new Date(Date.now()-60000*(25-i)).toISOString(),photo:'drop me'}));
 const base={channel:'messenger',conversation_id:'fb:900000000000001',customer_name:'منى واضح',phone:'+201000000042',for_whom:'self',transcript:tr,last_customer_message_at:new Date().toISOString()};

 // only the service role; bad input answered, not raised
 await db.exec(`set role authenticated`);await assert.rejects(()=>q(`select public.clinic_reception_social_booking_link('{}'::jsonb)`),/permission denied/);await db.exec('reset role');
 assert.equal((await svc({...base,channel:'whatsapp',booking_request_id:'r0'})).error,'bad_channel');
 assert.equal((await svc({...base,booking_request_id:''})).error,'missing_key');
 assert.equal((await svc({...base,booking_request_id:'r0',transcript:{a:1}})).error,'bad_transcript');

 // 1) the agent calls BEFORE its booking reaches the queue → 'received'; the booking arrives later and attaches by itself
 let r=await svc({...base,booking_request_id:'req-1'});assert.deepEqual([r.ok,r.status,r.appointment_id],[true,'received',null]);
 const L1=await one(`select transcript from clinic_reception.social_booking_links where booking_request_id='req-1'`);
 assert.equal(L1.transcript.length,20,'last 20');assert.equal(L1.transcript[19].text,'أكّد ');assert(!('photo' in L1.transcript[0]),'text only');assert(L1.transcript.every(m=>m.text.length<=1000));
 const eb1=(await one(`insert into clinic_reception.external_bookings(source,external_id,provider_id,starts_at,customer_name) values('whatsapp','req-1',$1,$2,'منى واضح') returning id`,[doc,tomorrow])).id;
 assert.equal((await one(`select external_booking_id e from clinic_reception.social_booking_links where booking_request_id='req-1'`)).e,eb1,'attached by trigger');
 // auto-book OFF: the call does not book (the cron would, later) → still 'received'
 r=await svc({...base,booking_request_id:'req-1',transcript:[]});assert.equal(r.status,'received');
 assert.equal((await one(`select jsonb_array_length(transcript) n from clinic_reception.social_booking_links where booking_request_id='req-1'`)).n,20,'empty transcript keeps the old one');
 // auto-book ON: booked in the same call, as the system account, claims restored → 'confirmed'
 await q(`update clinic_reception.auto_book_settings set enabled=true`);await db.exec(`select set_config('request.jwt.claim.sub','',false)`);
 r=await svc({...base,booking_request_id:'req-1'});
 assert.equal(r.status,'confirmed',JSON.stringify(r));assert(r.appointment_id);assert.equal(r.doctor,'د. أحمد مثال');assert.equal(Date.parse(r.starts_at),Date.parse(tomorrow));
 assert.match(r.booking_no,/^B-[0-9A-F]{6}$/,'short number when there is no Masa number');assert.equal(r.reason,null);
 assert.equal((await one(`select admin from public.who_booked order by ctid desc limit 1`)).admin,sysA,'booked as the system account');
 assert.equal((await one(`select current_setting('request.jwt.claim.sub',true) s`)).s,'','claims restored');
 assert.equal(+(await one(`select count(*) n from clinic_reception.social_booking_links`)).n,1,'one row per request');

 // 2) Masa number known → booking_no = Masa number; unclear → 'waiting_reception' + staff reason
 await q(`insert into clinic_reception.external_bookings(source,external_id,official_booking_id,provider_id,starts_at,customer_name) values('masa','M-77001','M-77001',$1,$2,'سارة واضح')`,[doc,tomorrow]);
 r=await svc({...base,booking_request_id:'req-2',official_booking_id:'M-77001',channel:'instagram',conversation_id:'ig:17800000000001'});
 assert.deepEqual([r.status,r.booking_no],['confirmed','M-77001']);
 await q(`insert into clinic_reception.external_bookings(source,external_id,provider_id,starts_at,customer_name) values('whatsapp','req-3',$1,$2,'كريم مش واضح')`,[doc,tomorrow]);
 r=await svc({...base,booking_request_id:'req-3',customer_name:'كريم مش واضح',last_customer_message_at:new Date(Date.now()-3*3600e3).toISOString()});
 assert.equal(r.status,'waiting_reception');assert.match(r.reason,/اختار المريض/);assert.equal(r.appointment_id,null);assert.equal(r.doctor,'د. أحمد مثال','the asked doctor shown');
 // cancelled at the source → 'cancelled'
 await q(`update clinic_reception.appointments set status='cancelled' where id=(select appointment_id from clinic_reception.external_bookings where external_id='M-77001')`);
 assert.equal((await svc({...base,booking_request_id:'req-2',official_booking_id:'M-77001',channel:'instagram',conversation_id:'ig:17800000000001'})).status,'cancelled');

 // 3) reception: list + «تمت المتابعة» once
 const list=(await staff('list')).links;assert.equal(list.length,3);assert(list.every(x=>x.brand==='sono'));
 const w3=list.find(x=>x.booking_request_id==='req-3');assert.deepEqual([w3.channel,w3.status,w3.conversation_id],['messenger','waiting_reception','fb:900000000000001']);
 assert(Math.abs(Date.parse(w3.window_ends_at)-(Date.parse(w3.last_customer_message_at)+86400000))<1000,'24-hour window');assert.equal(w3.transcript.length,20);
 assert.equal(list.find(x=>x.booking_request_id==='req-2').channel,'instagram');
 assert.equal((await staff('followed',{booking_request_id:'req-3'})).ok,true);
 await assert.rejects(()=>staff('followed',{booking_request_id:'req-3'}),/اتعلّم قبل كده/);
 const f3=(await staff('list')).links.find(x=>x.booking_request_id==='req-3');assert.equal(f3.followed_up_by_name,'نهى (استقبال)');
 assert.equal(+(await one(`select count(*) n from clinic_reception.audit where action='social_followed'`)).n,1);
 await db.exec('set role anon');await assert.rejects(()=>q(`select public.clinic_reception_social_links($1,'list','{}'::jsonb)`,[ws]),/permission denied/);await db.exec('reset role');

 // 4) Dr. Dina's page books Dr. Dina only (owner 2026-12-07): another doctor → reception, never booked by itself (on the call and on late arrival)
 const dina='00000000-0000-4000-8000-0000000000d2';await q(`insert into clinic_reception.providers values($1,$2,'د. دينا حسنى','تغذية',true)`,[dina,ws]);
 await q(`insert into clinic_reception.external_bookings(source,external_id,provider_id,starts_at,customer_name) values('whatsapp','dina-1',$1,$2,'هالة واضح')`,[doc,tomorrow]);
 r=await svc({...base,booking_request_id:'dina-1',customer_name:'هالة واضح',page_id:'351361291398271'});
 assert.equal(r.status,'waiting_reception','another doctor from Dina\'s page waits');assert.equal(r.reason,'صفحة دينا لحجز د. دينا بس');assert.equal(r.appointment_id,null,'not booked by itself');
 assert.equal((await one(`select review_kind k from clinic_reception.external_bookings where external_id='dina-1'`)).k,'doctor');
 await q(`insert into clinic_reception.external_bookings(source,external_id,provider_id,starts_at,customer_name) values('whatsapp','dina-2',$1,$2,'رنا واضح')`,[dina,tomorrow]);
 r=await svc({...base,booking_request_id:'dina-2',customer_name:'رنا واضح',channel:'instagram',conversation_id:'ig:17800000000009',brand:'dr_dina'});
 assert.equal(r.status,'confirmed','Dr. Dina from her page is booked (ي/ى ignored)');
 r=await svc({...base,booking_request_id:'dina-3',customer_name:'منى واضح',page_id:'17841468013973493'});assert.equal(r.status,'received');
 await q(`insert into clinic_reception.external_bookings(source,external_id,provider_id,starts_at,customer_name) values('whatsapp','dina-3',$1,$2,'منى واضح')`,[doc,tomorrow]);
 assert.deepEqual(Object.values(await one(`select state,reason from clinic_reception.external_bookings where external_id='dina-3'`)),['review','صفحة دينا لحجز د. دينا بس'],'late arrival guarded before the cron');
 assert.equal((await svc({...base,booking_request_id:'dina-3',customer_name:'منى واضح'})).status,'waiting_reception','stays with reception on a later call');
 assert.equal((await staff('list')).links.find(x=>x.booking_request_id==='dina-1').brand,'dr_dina');

 // rollback: links and functions go, the bookings stay
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await one(`select to_regclass('clinic_reception.social_booking_links') r`)).r,null);
 assert.equal(+(await one(`select count(*) n from clinic_reception.external_bookings`)).n,6,'bookings stay');
 await q(`insert into clinic_reception.external_bookings(source,external_id,customer_name) values('whatsapp','after-rb','x')`);
 console.log('PASS social booking link (mig 20261207710000): service role only, bad input answered, call before the booking arrives → received + attached by trigger, booked in the same call when auto-book is on (system account, claims restored) → confirmed + B-XXXXXX / Masa number + doctor + time, unclear → waiting_reception + reason, cancelled, one row per request (last 20 messages, text only, ≤1000), reception list (channel, 24h window, transcript) + «تمت المتابعة» once + audit, Dr. Dina page books Dr. Dina only (other doctor → reception, on the call and on late arrival), rollback keeps the bookings.');
})().catch(e=>{console.error(e);process.exit(1);});
