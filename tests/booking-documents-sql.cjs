// ci:fast
// 20270103400000 + 20270103410000: which documents a booking needs, which are there, which are missing; link / unlink; the exception by another manager; the
// switch (off; named people first) and «تسجيل حضور» that asks it, on the REAL command text of 20261223330000.
// PGlite on a small copy of the live tables: the live dry-run file itself runs on it, then the cases a live run does not reach: package, syndicate, merged
// entity, unknown age, a letter on a cash booking, consultations of the old way, practice workspace, the same photo uploaded twice, changed payer, a stale
// exception, cancelled bookings, the rollback that keeps people's rows. (The live file was also run on the structure dump of the live database.)
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const SW=fs.readFileSync('supabase/migrations/20270103400000_booking_switches.sql','utf8'),SWRB=fs.readFileSync('supabase/rollbacks/20270103400000_booking_switches.rollback.sql','utf8'),SWLIVE=fs.readFileSync('tests/booking-switches-live-rollback.sql','utf8'),
 N='20270103410000_booking_documents',MIG=fs.readFileSync(`supabase/migrations/${N}.sql`,'utf8'),RB=fs.readFileSync(`supabase/rollbacks/${N}.rollback.sql`,'utf8'),LIVE=fs.readFileSync('tests/booking-documents-live-rollback.sql','utf8');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
assert.equal(part(SWLIVE,'body'),part(SW,'body'));assert.equal(part(SWLIVE,'rollback'),part(SWRB,'rollback'));assert(part(LIVE,'needs').includes(part(SW,'body')),'the dry-run brings the switches itself');
const CMD=fs.readFileSync('supabase/migrations/20261223330000_booking_follows_service.sql','utf8').match(/create function public\.clinic_reception_command[\s\S]*?\nend \$\$;/)[0];
assert.match(MIG,/perform public\.ro_wall_attach\(\); end if; end \$\$;\n-- <<< body <<<\ncommit;\s*$/);
assert(!/\b(alter|drop) (table|function|trigger)\b(?! clinic_reception\.booking_document)/i.test(part(MIG,'body')),'only its own objects, and three anchors in the reception command');
const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite();try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;create schema storage;create schema clinic_reception;create schema ro_inner;grant usage on schema public,auth to authenticated,anon;
 create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
 create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=auth.uid() and active$$;
 create function public.has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where user_id=auth.uid() and active and role=r)$$;
 create function public.ro_is_sup_user() returns boolean language sql stable security definer as $$select has_role('system_supervisor')$$;
 create function public.ro_shape(p_mode text,v jsonb) returns jsonb language sql stable security definer as $$select case when ro_is_sup_user() then v||'{"shaped":true}' else v end$$;revoke all on function public.ro_shape(text,jsonb) from public;
 create function public.ro_wall() returns trigger language plpgsql security definer as $$begin if ro_is_sup_user() then raise exception 'حسابك للاطّلاع فقط' using errcode='42501';end if;return coalesce(new,old);end$$;
 create function public.ro_wall_attach() returns integer language plpgsql security definer as $$declare r record;n int:=0;begin for r in select c.oid::regclass t from pg_class c join pg_namespace s on s.oid=c.relnamespace where s.nspname='clinic_reception' and c.relkind='r' and not exists(select 1 from pg_trigger g where g.tgrelid=c.oid and g.tgname='_ro_wall') loop execute format('create trigger _ro_wall before insert or update or delete on %s for each row execute function public.ro_wall()',r.t);n:=n+1;end loop;return n;end$$;
 create table storage.objects(bucket_id text,name text);
 create table public.patients(id uuid primary key default gen_random_uuid(),full_name text,phone text,age int,created_by uuid);
 create table public.patient_files(id uuid primary key default gen_random_uuid(),patient_id uuid not null references public.patients(id) on delete cascade,category text not null,drive_file_id text not null,file_name text not null,checksum text,other_description text,review_status text not null default 'pending',uploaded_by uuid,uploaded_at timestamptz not null default now());
 create table public.contracting_entities(id uuid primary key default gen_random_uuid(),name text,entity_type text,category text,entity_kind text,merged_into uuid);
 create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(),entity_id uuid references public.contracting_entities(id),status text,start_date date);
 create table clinic_reception.workspaces(id uuid primary key,name text,mode text);
 create table clinic_reception.providers(id uuid primary key,workspace_id uuid,active boolean default true);
 create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,version int default 1,price numeric,active boolean default true,placeholder boolean default false,requires_device boolean default false,pricing_service_id uuid,pricing_evidence jsonb default '{}');
 create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,file_no text,name text,phone text,birth_date date,created_by uuid);
 create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz,ends_at timestamptz,status text,created_by uuid,package_id uuid,payer_kind text,payer_mode text,payer_pending boolean not null default false,payer_coverage_percent numeric,payer_entity_id uuid,payer_contract_id uuid,payer_proof_path text,payer_by uuid,payer_at timestamptz);
 create table clinic_reception.entity_letters(id uuid primary key default gen_random_uuid(),appointment_id uuid,entity_id uuid,mode text,created_at timestamptz default now(),dropped_at timestamptz);
 create table clinic_reception.audit(id bigint generated always as identity,workspace_id uuid not null,actor_id uuid not null,action text not null,entity_id uuid,created_at timestamptz default now(),detail jsonb not null default '{}');
 create function clinic_reception.rcm_truthy(p text) returns boolean language sql immutable as $$select lower(coalesce(p,'')) in ('true','1','yes','on')$$;
 create function clinic_reception.is_consultation(p uuid) returns boolean language sql stable as $$select exists(select 1 from clinic_reception.services where id=p and name like 'كشف%')$$;
 create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql stable security definer set search_path=pg_catalog,public as $$begin
  if public.my_admin_id() is not null and (has_role('super_admin') or has_role('general_manager') or has_role('system_supervisor') and p_action in ('view','book','execute','review') or case p_action when 'view' then has_role('reception') or has_role('customer_service') or has_role('nursing') or has_role('financial_manager')
   when 'book' then has_role('reception') or has_role('customer_service') when 'execute' then has_role('reception') or has_role('nursing') when 'review' then has_role('financial_manager') else false end) then return public.my_admin_id();end if;
  raise exception 'ليس لديك صلاحية هذه المساحة' using errcode='42501';end$$;
 insert into clinic_reception.workspaces values('${U(1)}','حي','live'),('${U(2)}','تدريب','trial');insert into clinic_reception.providers(id,workspace_id) values('${U(3)}','${U(1)}');insert into clinic_reception.services(id,workspace_id,code,name,price) values('${U(4)}','${U(1)}','A','جلسة',300),('${U(5)}','${U(1)}','B','كشف باطنة',300);`);
 await db.exec(`create table clinic_reception.appointment_extra_lines(appointment_id uuid,service_id uuid,added_order_id uuid);create function clinic_reception.booking_follow_service(uuid,text,uuid) returns void language sql as $$select$$;
 create function clinic_reception.command_before_service_follow(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $$begin perform clinic_reception.access(p_workspace,'execute');if p_action='arrive' then update clinic_reception.appointments set status='arrived' where id=(p_payload->>'id')::uuid;end if;return jsonb_build_object('id',p_payload->>'id');end$$;
 ${CMD}
 revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public;grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
 const q=async(s,a)=>(await db.query(s,a)).rows,one=async(s,a)=>Object.values((await q(s,a))[0]||{})[0];
 const sigs=()=>q("select c.relname::text n from pg_class c join pg_namespace s on s.oid=c.relnamespace where s.nspname in ('clinic_reception','public') union all select p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce(p.proacl::text,'') from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('clinic_reception','public') and p.prokind='f' order by 1");
 const before=await sigs();
 // the live dry-run file itself
 const swrows=(await db.exec(SWLIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;assert.equal(swrows.length,12);for(const r of swrows)assert.equal(r.ok,true,r.chk+' — '+r.detail);assert.deepEqual(await sigs(),before);
 const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(rows);assert(rows.length>=45,String(rows.length));for(const r of rows)assert.equal(r.ok,true,r.chk+' — '+r.detail);assert.deepEqual(await sigs(),before);assert.equal(+(await one('select count(*) from public.patients')),0);

 await assert.rejects(()=>db.exec(MIG),/20270103400000 الأول/);await db.exec('rollback');await db.exec(SW);const sw=await sigs();await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 for(const [n,r] of [[11,'reception'],[12,'general_manager'],[13,'financial_manager'],[14,'super_admin'],[15,'customer_service']])await q('insert into public.admins(id,user_id,name,role) values($1,$1,$2,$3)',[U(n),'موظف '+n,r]);
 for(const n of [21,22])await q('insert into public.patients(id,full_name) values($1,$2)',[U(n),'مريض تجربة']);
 await q(`insert into clinic_reception.patients(id,workspace_id,patient_id,file_no,name,birth_date) values($1,$2,$3,'T1','مريض تجربة','1990-01-01'),($4,$2,$5,'T2','مريض تجربة',null),($6,$2,null,'T3','مريض تجربة','1990-01-01'),($7,$8,$3,'T4','مريض تجربة','1990-01-01')`,[U(31),U(1),U(21),U(32),U(22),U(33),U(34),U(2)]);
 for(const [n,m] of [[41,null],[42,null],[43,U(41)]])await q("insert into public.contracting_entities(id,name,merged_into) values($1,'جهة تجربة',$2)",[U(n),m]);await q("insert into public.contracting_entity_contracts(id,entity_id,status) values($1,$2,'active')",[U(51),U(41)]);
 let k=0;const book=async(o={})=>{const c={workspace_id:U(1),patient_id:U(31),provider_id:U(3),service_id:U(4),starts_at:`2027-03-${String(1+(k%27)).padStart(2,'0')}T10:00:00Z`,ends_at:'2027-04-30T10:00:00Z',status:'booked',payer_kind:'cash',...o};k++;const ks=Object.keys(c);return one(`insert into clinic_reception.appointments(${ks}) values(${ks.map((_,i)=>'$'+(i+1))}) returning id`,ks.map(x=>c[x]));};
 const as=async(n,s,a)=>{await q("select set_config('request.jwt.claim.sub',$1,false)",[U(n)]);await db.exec('set role authenticated');try{return await one(s,a);}finally{await db.exec('reset role');await q("select set_config('request.jwt.claim.sub','',false)");}};
 const read=(n,a,w=U(1))=>as(n,'select public.clinic_reception_booking_documents($1,$2) v',[w,a]),cmd=(n,x,p,w=U(1))=>as(n,'select public.clinic_reception_booking_documents_command($1,$2,$3) v',[w,x,p]);
 const st=a=>one('select clinic_reception.booking_documents_state($1)',[a]),miss=async a=>(await st(a)).missing.join(),file=(p,o={})=>one('insert into public.patient_files(patient_id,category,drive_file_id,file_name,checksum,other_description) values($1,$2,$3,$3,$4,$5) returning id',[p,o.cat||'insurance','x',o.sum||String(Math.random()),o.label||null]);
 const LET={payer_kind:'contract',payer_mode:'letter',payer_entity_id:U(41),payer_coverage_percent:50};

 // what is needed
 assert.equal(await miss(await book({package_id:U(99)})),'');assert.equal(await miss(await book({payer_kind:'union'})),'','a syndicate discount: nothing');assert.equal((await st(await book({package_id:U(99),payer_kind:'contract',payer_coverage_percent:80,payer_contract_id:U(51)}))).reason,'package');
 let a=await book();await q("insert into clinic_reception.entity_letters(appointment_id,entity_id,mode) values($1,$2,'letter')",[a,U(42)]);assert.equal(await miss(a),'national_id,coverage_card,approval_letter','a live letter on a second service counts');assert.equal((await st(a)).entity_id,U(42));
 await q('update clinic_reception.entity_letters set dropped_at=now() where appointment_id=$1',[a]);assert.equal(await miss(a),'','a dropped one does not');
 let s=await st(await book({...LET,patient_id:U(32)}));assert.equal(s.age_known,false);assert.equal(s.missing[0],'national_id');await q('update public.patients set age=15 where id=$1',[U(22)]);assert.equal((await st(await book({...LET,patient_id:U(32)}))).missing[0],'birth_certificate');
 // 16 exactly on the visit day → the ID
 await q("update clinic_reception.patients set birth_date='2011-03-10' where id=$1",[U(32)]);for(const [d,w] of [['2027-03-10','national_id'],['2027-03-09','birth_certificate']])assert.equal((await st(await book({...LET,patient_id:U(32),starts_at:d+'T10:00:00Z'}))).missing[0],w,d);
 const OLD={payer_kind:'contract',payer_contract_id:U(51),payer_coverage_percent:80};a=await book({...OLD,service_id:U(5)});assert.match(await miss(a),/approval_letter/);
 assert.equal((await cmd(14,'setting',{mode:'off',consult_needs_approval:false})).consult_needs_approval,false);assert.doesNotMatch(await miss(a),/approval_letter/);assert.match(await miss(await book(OLD)),/approval_letter/,'other services still need it');await cmd(14,'setting',{mode:'off',consult_needs_approval:true});
 await assert.rejects(()=>cmd(14,'setting',{mode:'refuse'}),/تاريخ البداية/);await assert.rejects(()=>cmd(14,'setting',{mode:'x'}),/اختار/);

 // links
 a=await book(LET);const F=await file(U(21),{cat:'id_document'}),card=await file(U(21)),ltr=await file(U(21),{sum:'same'});
 await cmd(15,'link',{appointment_id:a,file_id:F,type:'national_id'});
 let r=await cmd(11,'link',{appointment_id:a,file_id:card,type:'coverage_card'});assert.equal(r.documents.missing.join(),'approval_letter','a card without a date counts for its own booking');
 let b=await book(LET);s=await st(b);assert.equal(s.missing.join(),'coverage_card,approval_letter');assert.equal(s.required[1].state,'no_expiry');
 const r2=await cmd(11,'link',{appointment_id:a,file_id:card,type:'coverage_card',card_expiry:'2027-12-31'});assert.equal(r2.link_id,r.link_id,'the date is added to the same row');assert.equal(await miss(b),'approval_letter');
 assert.equal(await miss(await book({...LET,payer_entity_id:U(43)})),'approval_letter','an entity that was merged is the same entity');
 assert.equal(+(await one("select count(*) from clinic_reception.audit where entity_id=$1 and action='booking_document_update'",[a])),1);
 await cmd(11,'link',{appointment_id:a,file_id:ltr,type:'approval_letter'});assert.equal(await miss(a),'');
 await q('update clinic_reception.appointments set payer_entity_id=$2 where id=$1',[a,U(42)]);assert.equal(await miss(a),'coverage_card,approval_letter','another payer: the old letter and card stop counting');await q('update clinic_reception.appointments set payer_entity_id=$2 where id=$1',[a,U(41)]);
 const copy=await file(U(21),{sum:'same'});await assert.rejects(()=>cmd(11,'link',{appointment_id:b,file_id:copy,type:'approval_letter'}),/زيارة تانية/);
 await q("update clinic_reception.appointments set status='cancelled' where id=$1",[a]);assert.equal((await cmd(11,'link',{appointment_id:b,file_id:copy,type:'approval_letter'})).documents.complete,true,'the cancelled visit frees its letter');
 await assert.rejects(()=>cmd(11,'link',{appointment_id:a,file_id:copy,type:'national_id'}),/ملغي/);
 await assert.rejects(()=>cmd(11,'link',{appointment_id:b,file_id:'nope',type:'national_id'}),/طلب غير صالح/);
 a=await book({...LET,patient_id:U(33)});assert.equal((await read(11,a)).archive_linked,false);await assert.rejects(()=>cmd(11,'link',{appointment_id:a,file_id:F,type:'national_id'}),/أرشيف/);
 a=await book();await assert.rejects(()=>cmd(11,'link',{appointment_id:a,file_id:card,type:'coverage_card'}),/مش على جهة/);
 // practice never feeds the live space (nor the other way)
 a=await book({...LET,workspace_id:U(2),patient_id:U(34)});assert.match(await miss(a),/national_id/);await assert.rejects(()=>read(11,a),/الحجز مش موجود/);
 // the same link again after an unlink, and a file deleted from the archive
 a=await book(LET);const two=await file(U(21));r=await cmd(11,'link',{appointment_id:a,file_id:two,type:'approval_letter'});await cmd(11,'unlink',{link_id:r.link_id,reason:'صورة غلط'});assert.match(await miss(a),/approval_letter/);
 await cmd(11,'unlink',{link_id:r.link_id,reason:'صورة غلط'});assert.equal(+(await one("select count(*) from clinic_reception.audit where entity_id=$1 and action='booking_document_unlink'",[a])),1);
 await cmd(11,'link',{appointment_id:a,file_id:two,type:'approval_letter'});assert.equal(await miss(a),'');await q('delete from public.patient_files where id=$1',[two]);assert.match(await miss(a),/approval_letter/);
 const free=await file(U(21),{cat:'insurance',label:'اسم شخص هنا'});s=await read(11,a);const cand=s.unconfirmed.find(x=>x.file_id===free);assert(cand&&cand.guess===null);assert(!JSON.stringify(s).includes('اسم شخص هنا'),'free text never leaves');

 // the exception
 await assert.rejects(()=>cmd(11,'exception_ask',{appointment_id:a,reason:'لا'}),/سبب/);
 r=await cmd(11,'exception_ask',{appointment_id:a,reason:'الجواب جاي'});assert.equal((await cmd(11,'exception_ask',{appointment_id:a,reason:'الجواب جاي'})).exception_id,r.exception_id,'pressed twice: one request');
 assert.equal((await read(13,a)).can_decide,true);assert.equal((await read(11,a)).can_decide,false);assert.equal((await read(11,a)).can_ask,false);
 await q('update public.patient_files set review_status=$2 where id=$1',[F,'rejected']);await assert.rejects(()=>cmd(13,'exception_decide',{exception_id:r.exception_id,approve:true,reason:'موافقة تجربة'}),/اتغيّر/,'the list grew after the request');
 const n2=await cmd(12,'exception_ask',{appointment_id:a,reason:'القايمة زادت'});assert.notEqual(n2.exception_id,r.exception_id);await assert.rejects(()=>cmd(12,'exception_decide',{exception_id:n2.exception_id,approve:true,reason:'موافقة تجربة'}),/حد تاني/);
 await assert.rejects(()=>cmd(13,'exception_decide',{exception_id:r.exception_id,approve:true,reason:'موافقة تجربة'}),/قبل كده/);await assert.rejects(()=>cmd(13,'exception_decide',{exception_id:n2.exception_id,reason:'موافقة تجربة'}),/موافقة أو رفض/);
 assert.equal((await as(13,'select public.clinic_reception_booking_documents_waiting($1) v',[U(1)])).rows.length,1);await assert.rejects(()=>as(11,'select public.clinic_reception_booking_documents_waiting($1) v',[U(1)]),/صلاحية/);
 assert.equal((await cmd(13,'exception_decide',{exception_id:n2.exception_id,approve:true,reason:'موافقة تجربة'})).documents.excepted,true);assert.equal((await cmd(13,'exception_decide',{exception_id:n2.exception_id,approve:true,reason:'موافقة تجربة'})).status,'allowed','pressed twice');
 s=await read(11,a);assert.equal(s.exception.decided_by_name,'موظف 13');assert.equal(s.exception.covers_now,true);assert.equal(s.missing.length,2);await assert.rejects(()=>cmd(11,'exception_ask',{appointment_id:a,reason:'تاني مرة'}),/موافق عليه/);
 a=await book({...LET,patient_id:U(32)});r=await cmd(11,'exception_ask',{appointment_id:a,reason:'مفيش ورق'});assert.equal((await cmd(13,'exception_decide',{exception_id:r.exception_id,approve:false,reason:'لازم الورق'})).status,'refused');assert.equal((await st(a)).excepted,false);assert.equal((await read(11,a)).can_ask,true);
 await assert.rejects(()=>q("update clinic_reception.booking_document_exceptions set decided_by=asked_by"),/check/i,'the table itself refuses the asker');
 // the answer the later arrival wrapper will use
 const arr=async x=>(await one('select clinic_reception.booking_documents_arrival($1)',[x])).arrival;assert.equal(await arr(a),'ok');for(const m of ['warn','refuse']){await cmd(14,'setting',{mode:m,starts_on:'2027-01-01',everyone:true});assert.equal(await arr(a),m);}await cmd(14,'setting',{mode:'off'});
 for(const t of ['booking_documents','booking_document_exceptions','booking_document_settings'])await assert.rejects(()=>as(14,`select count(*) from clinic_reception.${t}`),/permission denied/);

 // rollback: stops while people's rows are there
 await assert.rejects(()=>db.exec(RB),/هتضيع/);await db.exec('rollback');await db.exec("set swnw.booking_documents_drop='yes'");await db.exec(RB);assert.deepEqual(await sigs(),sw);await assert.rejects(()=>db.exec(RB),/مش مطبق/);await db.exec('rollback');await db.exec(SWRB);assert.deepEqual(await sigs(),before);
 console.log('PASS booking documents: what each way of payment needs, the 16th birthday, stored ID and card, new letter every visit, one row, unlink, exception by another manager, setting off, private tables, rollback, live dry-run file ('+rows.length+' rows).');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,500),(e.stack||'').split('\n').filter(x=>x.includes('booking-documents')).join(' '));process.exitCode=1;}finally{await db.close();}})();
