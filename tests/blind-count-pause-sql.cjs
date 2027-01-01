// ci:fast
// 20261218440000 (owner via Main 10, 2026-12-18 «نوقف العد الأعمي دا مؤقتا»): every masking site follows the EXISTING switch
// clinic_finance.blind_count_settings; the file pauses it. Paused: the cashier sees available / expected / differences, the receiver sees
// the sent amount (caps say blind_receipt false). ON again (the existing RPC): exactly today's blind answers. Logic / ledger unchanged.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 if(!(await db.query("select to_regclass('clinic_finance.blind_count_settings') r")).rows[0].r)await db.exec(mig('20261126220000'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;
 create table if not exists clinic_finance.cash_vouchers(id uuid primary key default gen_random_uuid(),shift_id uuid,status text not null default 'pending');
 create table if not exists clinic_finance.month_end_parties(key text primary key,direction text);
 create table if not exists clinic_finance.month_end_settlements(id uuid primary key default gen_random_uuid(),party text,month date,amount numeric,method text,shift_id uuid,reference text,created_by uuid,token uuid,status text not null default 'pending');
 -- the reads wrapped by 20261218220000 stand in with their LIVE signatures and the shapes the wrappers touch
 create function public.clinic_finance_main_custody(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
 declare s clinic_finance.shifts%rowtype; begin
  select * into s from clinic_finance.shifts where is_main and status='open' order by opened_at desc limit 1;
  return jsonb_build_object('configured',true,'holder',jsonb_build_object('mine',s.cashier_id=public.my_admin_id()),
   'pending',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'amount',t.amount)) from clinic_finance.treasury_transfers t where t.status='pending'),'[]'::jsonb)); end $$;
 create function public.clinic_finance_main_count_status() returns jsonb language sql stable security definer as $$select jsonb_build_object('configured',true)$$;
 create function public.clinic_review_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('visible',true,'handovers',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'amount',t.amount)) from clinic_finance.treasury_transfers t where t.status='pending'),'[]'::jsonb),
   'requests',coalesce((select jsonb_agg(jsonb_build_object('source','late_handover','id',h.id,'amount',case when ts.cashier_id=public.my_admin_id() then null else h.amount end))
     from clinic_finance.peer_handovers h join clinic_finance.shifts ts on ts.id=h.to_shift where h.status='pending'),'[]'::jsonb)) $$;
 -- the intermediate status of 20261218210000 (holder blind: no in_drawer / available / incoming_amount unless reviewer)
 create function clinic_finance.intermediate_available(p_shift uuid) returns numeric language plpgsql stable security definer set search_path = pg_catalog, public as $$ begin return clinic_finance.shift_available(p_shift); end $$;
 create function public.clinic_finance_intermediate(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
 declare sid uuid; begin
  select s.id into sid from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id=s.register_id and i.active where s.cashier_id=public.my_admin_id() and s.status='open' limit 1;
  if sid is null then return jsonb_build_object('shift',null); end if;
  return jsonb_build_object('shift',jsonb_build_object('id',sid,'cash',greatest(clinic_finance.intermediate_available(sid),0))
    || case when clinic_finance.allowed('review') then jsonb_build_object('in_drawer',clinic_finance.shift_available(sid),'available',clinic_finance.intermediate_available(sid),'incoming_amount',0) else '{}'::jsonb end); end $$;
 grant execute on function public.clinic_finance_main_custody(text,jsonb,uuid), public.clinic_finance_main_count_status(), public.clinic_review_inbox(), public.clinic_finance_intermediate(text,jsonb,uuid) to authenticated;
 revoke all on function public.clinic_finance_intermediate(text,jsonb,uuid) from public, anon;`);
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Mariam','reception')",[id(5),id(6)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03','04'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'dina',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const r2=await treasury('register_save',{name:'mahmoud',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(5),parent_register_id:main.id});
 const rm=await treasury('register_save',{name:'خزينة مريم',treasury_kind:'collection',account_code:'0101010104',assigned_to:id(6),parent_register_id:main.id});
 await owner('insert into clinic_finance.intermediate_registers(register_id) values($1)',[rm.id]);
 await as(4);const s1=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await as(5);const s2=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 await as(6);const si=await call('clinic_booking_shift',['open',{register_id:rm.id},key()]);
 {await db.exec('reset role');const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;
  for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index fin_register_main_open on clinic_finance.shifts(register_id) where status='open' and is_main;
   create unique index fin_register_collection_open on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;`);}
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261218170000','20261218180000','20261218270000','20261218220000'])await db.exec(mig(n));
 await as(3);const sm=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book) values($1,$2,$3,0) returning id",[main.id,id(3),key()]))[0].id;
 const collect=async(shift,amt,who)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]),tc=(a,p)=>call('clinic_finance_treasury_command',[a,p,key()]);
 const sh=()=>call('clinic_reception_shift_handovers',[null]);
 await collect(s1,1000,4);await collect(si,500,6);
 // live today: the blind count is ON (a blind state to pause)
 await owner("update clinic_finance.blind_count_settings set enabled=true, updated_at=now() - interval '3 days' where id");
 const settingBefore=(await owner('select enabled,updated_by,updated_at from clinic_finance.blind_count_settings where id'))[0];
 const fnames=['public.clinic_finance_peer_handover(text,jsonb,uuid)','public.clinic_finance_treasury_command(text,jsonb,uuid)','public.clinic_finance_main_custody(text,jsonb,uuid)',
   'public.clinic_finance_main_count_status()','public.clinic_review_inbox()','public.clinic_reception_shift_handovers(uuid[])','public.clinic_finance_intermediate(text,jsonb,uuid)','clinic_finance.blind_mask(jsonb)'];
 const defs=async()=>{await db.exec('reset role');return (await db.query('select '+fnames.map((f,i)=>`pg_get_functiondef('${f}'::regprocedure) f${i}`).join(','))).rows[0];};
 const acl=async()=>{await db.exec('reset role');return (await db.query("select string_agg(p.oid::regprocedure::text||'='||coalesce(p.proacl::text,'-'),' ' order by p.oid::regprocedure::text) a from pg_proc p where p.oid in ("+fnames.map(f=>`'${f}'::regprocedure`).join(',')+')')).rows[0].a;};
 // a blind baseline (before the file): one colleague handover waiting for Rec Two, one transfer waiting for the main, an accepted one with a difference
 await as(6);const hb=await ph('request',{from_shift:si,to_shift:s2,amount:100});assert.ok(!('expected_amount' in hb),'blind before');
 await as(4);const t0=await tc('transfer_request',{from_shift:s1,to_register:main.id,amount:200,reason:'تسليم',reference:'R-a'});
 await as(3);await tc('transfer_review',{id:t0.id,approve:true,counted:190});
 await as(4);const t1=await tc('transfer_request',{from_shift:s1,to_register:main.id,amount:50,reason:'تسليم',reference:'R-b'});
 const before=await defs(),aclBefore=await acl();
 const blindAnswers=async()=>{const o={};await as(5);o.inbox=await ph('inbox',{},null);await as(3);o.review=await call('clinic_review_inbox',[]);o.custody=await call('clinic_finance_main_custody',['status',{},null]);
   o.count=await call('clinic_finance_main_count_status',[]);await as(4);o.sh=await sh();await as(6);o.inter=await call('clinic_finance_intermediate',['status',{},null]);await as(5);o.review5=await call('clinic_review_inbox',[]);return o;};
 const blindBefore=await blindAnswers();
 // the file: body == live dry-run body, applies once
 const M=mig('20261218440000');
 {const T=fs.readFileSync('tests/blind-count-pause-live-rollback.sql','utf8');const R=fs.readFileSync('supabase/rollbacks/20261218440000_blind_count_pause.rollback.sql','utf8');
  assert.equal(T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
  assert.equal(T.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],R.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run rollback == rollback file');
  assert.match(T,/\nrollback;\s*$/);}
 await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 {const s=(await owner('select enabled from clinic_finance.blind_count_settings where id'))[0];assert.equal(s.enabled,false,'paused by the file');
  const sv=(await owner('select had_row,enabled from clinic_finance.blind_count_pause_saved'))[0];assert.equal(sv.had_row,true);assert.equal(sv.enabled,true);}
 assert.equal(await acl(),aclBefore,'same grants on the public names');
 // PAUSED
 await as(6);{const h=await ph('request',{from_shift:si,to_shift:s2,amount:100});assert.ok('expected_amount' in h&&'difference' in h,'the giver sees expected / difference: '+JSON.stringify(h));}
 await as(5);{const ib=await ph('inbox',{},null);assert.equal(ib.caps.blind_receipt,false);assert.equal(ib.caps.accept_counted,false);assert.equal(ib.caps.blind_paused,true);
  const r=ib.incoming.find(e=>e.id===hb.id);assert.equal(Number(r.amount),100,'the receiver sees the sent amount');}
 await as(5);{const a=await ph('accept',{id:hb.id,counted:100});assert.equal(Number(a.amount),100,'accept answer has the amount');}
 await as(3);{const ib=await call('clinic_review_inbox',[]);const r=ib.handovers.find(h=>h.id===t1.id);assert.equal(Number(r.amount),50,'main holder sees the amount');assert.equal(r.blind_receipt,false);assert.equal(ib.handover_caps.blind_receipt,false);
  const c=await call('clinic_finance_main_custody',['status',{},null]);assert.ok(c.pending.every(p=>'amount' in p));assert.equal(c.caps.blind_receipt,false);assert.equal(c.caps.accept_counted,false);
  assert.equal((await call('clinic_finance_main_count_status',[])).caps.blind_receipt,false);}
 await as(3);{const r=await tc('transfer_review',{id:t1.id,approve:true,counted:45});assert.equal(Number(r.amount),45);assert.equal(Number(r.difference),-5,'the counted answer shows the difference');}
 await as(4);{const o=await sh();const mine=o.find(s=>s.shift_id===s1);assert.ok(mine.items.every(i=>'difference' in i&&'expected' in i),'differences back');assert.equal(Number(mine.net_difference),-15,'−10 −5');}
 await as(6);{const it=await call('clinic_finance_intermediate',['status',{},null]);assert.equal(Number(it.shift.in_drawer),Number((await owner('select clinic_finance.shift_available($1) a',[si]))[0].a));assert.equal(Number(it.shift.in_drawer),300,'500 − 100 received − 100 in transit');assert.ok('available' in it.shift&&'incoming_amount' in it.shift);}
 await as(5);{const r=await call('clinic_review_inbox',[]);assert.ok(r.requests.every(e=>e.amount!==null),'late handover rows keep the amount');}
 // logic unchanged: the ledger is balanced, the differences are the real ones
 assert.equal(Number((await owner("select coalesce(sum(debit)-sum(credit),0) t from clinic_finance.lines"))[0].t),0);
 assert.equal(Number((await owner('select difference d from clinic_finance.treasury_transfers where id=$1',[t0.id]))[0].d),-10);
 // ON again through the existing RPC: only the super admin / FM; answers are exactly the blind ones
 await as(4);await assert.rejects(()=>call('clinic_finance_blind_count',['set',true]),/المدير المالي/);
 await as(3);await call('clinic_finance_blind_count',['set',true]);
 assert.equal(Number((await owner("select count(*) n from clinic_finance.audit where action='blind_count_setting'"))[0].n),1,'audited');
 {await as(6);const h=await ph('request',{from_shift:si,to_shift:s2,amount:10});assert.ok(!('expected_amount' in h)&&!('difference' in h),'blind again');}
 await as(4);const t2=await tc('transfer_request',{from_shift:s1,to_register:main.id,amount:20,reason:'تسليم',reference:'R-c'});
 {const o=await blindAnswers();
  assert.equal(o.inbox.caps.blind_receipt,true);assert.ok(o.inbox.incoming.every(e=>!('amount' in e)),'receiver blind again');
  assert.ok(o.review.handovers.every(h=>!('amount' in h)&&h.blind_receipt===true));assert.equal(o.review.handover_caps.blind_receipt,true);
  assert.ok(o.custody.pending.every(p=>!('amount' in p)));assert.deepEqual(o.count,blindBefore.count);
  assert.ok(o.sh.find(s=>s.shift_id===s1).items.every(i=>!('difference' in i)));assert.equal(o.sh.find(s=>s.shift_id===s1).net_difference,null);
  assert.ok(!('in_drawer' in o.inter.shift)&&!('in_drawer' in blindBefore.inter.shift),'holder blind again');assert.ok(o.review5.requests.some(e=>e.amount===null),'late row blind for its receiver');}
 await as(3);{const r=await tc('transfer_review',{id:t2.id,approve:true,counted:20});assert.ok(!('amount' in r)&&!('difference' in r),'blind counted answer');}
 // the live dry-run fixture itself (real roles from the JWT sub, like live)
 {await db.exec('reset role');
  await db.exec(`alter table admins add column if not exists user_id uuid;alter table admins add column if not exists created_at timestamptz not null default now();select set_config('test.admin','',false);
   create or replace function my_admin_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $q$
    select coalesce(nullif(current_setting('test.admin',true),'')::uuid, (select a.id from public.admins a where a.user_id = nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and a.active))$q$;`);
  await owner('update admins set user_id=id where id = any($1::uuid[])',[[id(1),id(3),id(4),id(6)]]);
  // the live dry-run runs BEFORE the apply: undo the file here first, then run the whole live block (its own final rollback stripped)
  await db.exec(fs.readFileSync('supabase/rollbacks/20261218440000_blind_count_pause.rollback.sql','utf8'));
  await db.query("select set_config('test.admin','',false)");
  const T=fs.readFileSync('tests/blind-count-pause-live-rollback.sql','utf8');
  await db.exec(T.replace(/\nrollback;\s*$/,'\n').replace(/\nselect step, ok, detail from _r order by n;\s*$/,'\n'));
  const res=(await db.query('select step, ok, detail from _r order by n')).rows;await db.exec('rollback');
  for(const r of res)assert.ok(r.ok,'live step '+r.step+': '+r.detail);assert.equal(res.length,8,'all live steps ran: '+JSON.stringify(res));
  assert.ok(res.find(r=>r.step.startsWith('04')).detail.indexOf('skipped')<0&&res.find(r=>r.step.startsWith('05')).detail.indexOf('skipped')<0&&res.find(r=>r.step.startsWith('06')).detail.indexOf('skipped')<0,'04–06 really ran here');}
 // exact rollback (already applied above): bodies, grants and the setting as before the file
 const after=await defs();for(const k of Object.keys(before))assert.equal(after[k],before[k],'body back: '+fnames[Number(k.slice(1))]);
 assert.equal(await acl(),aclBefore,'grants back');
 {const s=(await owner('select enabled,updated_by,updated_at from clinic_finance.blind_count_settings where id'))[0];assert.deepEqual(s,settingBefore,'setting exactly as before the file');}
 assert.equal((await db.query("select to_regclass('clinic_finance.blind_count_pause_saved') r")).rows[0].r,null);
 console.log('PASS blind count pause: the existing switch governs blind_mask + blind receipt (colleague inbox/accept, main custody/count/inbox, counted answer) + shift handovers + intermediate; paused = amounts / expected / differences shown, ON (super admin / FM, audited) = exactly the blind answers; ledger unchanged; live fixture 8/8; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
