// ci:fast
// 20261218300000 (F4 option A): «استلمت» on a colleague handover whose receiving shift has ENDED moves it to the receiver's open shift on the
// same register (audited) and receives it there; no open shift → refused (peer_target_ended). Real peer handover chain (base → receipt).
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Mariam','reception')",[id(5),id(6)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03','04'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'dina',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const r2=await treasury('register_save',{name:'mahmoud',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(5),parent_register_id:main.id});
 // the shift indexes exactly as LIVE has them: only an OPEN, not-ended collection shift is unique per register/cashier
 {await db.exec('reset role');const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;
  for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index fin_register_main_open on clinic_finance.shifts(register_id) where status='open' and is_main;
   create unique index fin_cashier_main_open on clinic_finance.shifts(cashier_id) where status='open' and is_main;
   create unique index fin_register_collection_open on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;
   create unique index fin_cashier_collection_open on clinic_finance.shifts(cashier_id) where status='open' and ended_at is null and not is_main;`);}
 await db.exec('reset role');await db.exec(mig('20261213920000'));
 for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261218180000'])await db.exec(mig(n));
 const fn='public.clinic_finance_peer_handover(text,jsonb,uuid)';
 const snap=async()=>(await db.query(`select pg_get_functiondef('${fn}'::regprocedure) d,(select proacl::text from pg_proc where oid='${fn}'::regprocedure) a`)).rows[0];
 const before=await snap();
 const M=mig('20261218300000'),RB=fs.readFileSync('supabase/rollbacks/20261218300000_peer_receive_reroute.rollback.sql','utf8'),L=fs.readFileSync('tests/peer-receive-reroute-live-rollback.sql','utf8');
 assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
 assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('\nbegin;\n')[1].split('\ncommit;')[0],'live rollback block == rollback file');
 assert.match(L,/\nrollback;\s*$/);
 // ---- the LIVE block first (before the apply), on this real chain with real roles. Like live: callers are found from the JWT sub
 await as(4);const s0=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await as(5);const s00=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 await db.exec(`reset role;begin;set local session_replication_role=replica;update clinic_finance.shifts set status='submitted',ended_at=now(),closed_at=now() where id in ('${s0}','${s00}');commit;`);   // two drawers with history, none open now
 await db.exec(`reset role;alter table admins add column if not exists user_id uuid;alter table admins add column if not exists created_at timestamptz not null default now();
   -- like live (20261204230000): branch_id NOT NULL with NO default on shifts / entries / lines, a BEFORE INSERT trigger stamps it (replica skips it)
   create or replace function clinic_finance.stamp_branch_t() returns trigger language plpgsql as $sb$ begin if new.branch_id is null then new.branch_id := '00000000-0000-4000-8000-000000000002'; end if; return new; end $sb$;
   do $sb$ declare t text; begin foreach t in array array['clinic_finance.shifts','clinic_finance.entries','clinic_finance.lines'] loop
     if not exists (select 1 from pg_attribute where attrelid = t::regclass and attname = 'branch_id' and not attisdropped) then
       execute format('alter table %s add column branch_id uuid not null default %L', t, '00000000-0000-4000-8000-000000000002');
       execute format('alter table %s alter column branch_id drop default', t);
       execute format('create trigger aa_stamp_branch before insert on %s for each row execute function clinic_finance.stamp_branch_t()', t); end if;
   end loop; end $sb$;select set_config('test.admin','',false);
   create or replace function my_admin_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $q$
    select coalesce(nullif(current_setting('test.admin',true),'')::uuid, (select a.id from public.admins a where a.user_id = nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and a.active))$q$;`);
 await owner("insert into admins(id,name,role,user_id) values($1,'Giver Live','reception',$1),($2,'Receiver Live','reception',$2)",[id(7),id(8)]);
 {await db.exec('reset role');const res=await db.exec(L.replace(/\nrollback;\s*$/,'\n'));const out=res[res.length-1].rows;await db.exec('rollback');
  for(const r of out)assert.equal(r.ok,true,r.step+' — '+r.detail);
  assert.deepEqual(out.map(r=>r.step.slice(0,2)),['01','02','03','04','05','06','07'],JSON.stringify(out));}
 await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]);
 const cash=async s=>Number((await owner('select clinic_finance.shift_cash($1) c',[s]))[0].c);
 const collect=async(shift,amt,who)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 await as(4);const s1=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await as(5);const s2=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 await collect(s1,1000,4);
 // 1) Dina hands 300 to Mahmoud; Mahmoud ends his shift before he receives; he opens a new one on the same drawer
 await as(4);let h=await ph('request',{from_shift:s1,to_shift:s2,counts:{'100':3}});
 await owner("update clinic_finance.shifts set ended_at=now() where id=$1",[s2]);   // as live: ended (counted out), still open — peer_pending_guard keeps its status while this waits
 await as(5);await assert.rejects(()=>ph('accept',{id:h.id,counted:300}),e=>/افتح وردية جديدة على «mahmoud»/.test(e.message)&&e.hint==='peer_target_ended');
 assert.equal((await owner('select to_shift from clinic_finance.peer_handovers where id=$1',[h.id]))[0].to_shift,s2,'not moved');
 const s3=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 await as(4);await assert.rejects(()=>ph('accept',{id:h.id,counted:300}),/مش ليك/);
 await as(5);const c3=await cash(s3),d0=Number((await owner('select difference from clinic_finance.peer_handovers where id=$1',[h.id]))[0].difference);await ph('accept',{id:h.id,counted:280});   // blind receipt kept: 280 of 300
 {const r=(await owner('select status,to_shift,amount,difference from clinic_finance.peer_handovers where id=$1',[h.id]))[0];
  assert.equal(r.status,'accepted');assert.equal(r.to_shift,s3);assert.equal(Number(r.amount),280);assert.equal(Number(r.difference)-d0,-20,'the 20 short is added to the giver handover difference');}
 assert.equal(await cash(s3)-c3,280,'posted on the new shift');
 {const a=(await owner("select detail from clinic_finance.audit where action='peer_handover_rerouted' and entity_id=$1",[h.id]));assert.equal(a.length,1);assert.equal(a[0].detail.old_shift,s2);assert.equal(a[0].detail.new_shift,s3);}
 // 2) an open target: unchanged (no reroute row)
 await as(4);h=await ph('request',{from_shift:s1,to_shift:s3,counts:{'100':1}});await as(5);await ph('accept',{id:h.id,counted:100});
 assert.equal((await owner("select count(*)::int n from clinic_finance.audit where action='peer_handover_rerouted' and entity_id=$1",[h.id]))[0].n,0);
 // 3) reject on an ended target still works as before (nothing moved)
 await as(4);h=await ph('request',{from_shift:s1,to_shift:s3,counts:{'100':1}});await owner("update clinic_finance.shifts set ended_at=now() where id=$1",[s3]);
 await as(5);await ph('reject',{id:h.id,note:'مش معايا'});
 assert.deepEqual((await owner('select status,to_shift from clinic_finance.peer_handovers where id=$1',[h.id]))[0],{status:'rejected',to_shift:s3});
 // ---- exact rollback
 await db.exec('reset role');await db.exec(RB);assert.deepEqual(await snap(),before,'exact rollback (body + grants)');
 assert.equal((await db.query("select to_regprocedure('clinic_finance.peer_handover_before_reroute(text,jsonb,uuid)') r")).rows[0].r,null);
 console.log('PASS peer receive reroute (F4 A): ended target → received in the open shift on the same register (blind count + difference kept, audited), no open shift → peer_target_ended with nothing moved, not yours refused, open target / reject unchanged, live block 7/7, exact rollback');
}catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
