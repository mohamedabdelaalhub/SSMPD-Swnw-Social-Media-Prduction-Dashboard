// ci:fast
// 20261219230000 «كل الخزن حتى لو صفر تسلّم للخزنة الوسيطة» (proposal for the owner, main chat 10 2026-12-19) — PGlite on the real migrations
// (peer hand-over 20261118160000 → 20261218180000, the intermediate holder hint, the auto-review + its actor fix, the real NOT NULL audit):
// my_admin_id() also resolves request.jwt.claim.sub like live. Matrix: options/holder read the target (open / last_ended_at / self);
// zero to an OPEN intermediate shift and zero to the REGISTER both auto-accept (no money, the giver closes, audit actor = the giver);
// a counted drawer to the register while it is closed is parked, the giver ends, the holder's next shift picks it up and «استلمت» closes it;
// a mid-shift amount to a closed register is refused; the old screen path (to_shift = the intermediate shift) is covered too; the parked
// hand-over can be cancelled (the giver's shift reopens); maker ≠ checker (her linked reception account: non-zero refused, zero allowed);
// the whole live dry-run file is green; apply twice refused; rollback refused while parked/auto rows exist; exact rollback + re-apply.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true, created_at timestamptz not null default now());
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Mariam','reception'),($3,'Mariam R','reception')",[id(5),id(6),id(7)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03','04','05'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'dina',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const r2=await treasury('register_save',{name:'mahmoud',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(5),parent_register_id:main.id});
 const rm=await treasury('register_save',{name:'خزينة مريم',treasury_kind:'collection',account_code:'0101010104',assigned_to:id(6),parent_register_id:main.id});
 await owner('insert into clinic_finance.intermediate_registers(register_id) values($1)',[rm.id]);
 const r3=await treasury('register_save',{name:'mariam-rec',treasury_kind:'collection',account_code:'0101010105',assigned_to:id(7),parent_register_id:main.id});
 await as(4);const s1=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await as(5);const s2=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);
 await as(6);const sm=await call('clinic_booking_shift',['open',{register_id:rm.id},key()]);
 const collect=async(shift,amt,who)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 // the shift indexes exactly as LIVE has them (2026-12-17 dump): only an OPEN, not-ended collection shift is unique per register/cashier
 {await db.exec('reset role');const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;
  for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index fin_register_main_open on clinic_finance.shifts(register_id) where status='open' and is_main;
   create unique index fin_cashier_main_open on clinic_finance.shifts(cashier_id) where status='open' and is_main;
   create unique index fin_register_collection_open on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;
   create unique index fin_cashier_collection_open on clinic_finance.shifts(cashier_id) where status='open' and ended_at is null and not is_main;`);}
 await db.exec('reset role');for(const n of ['20261213920000','20261218010000','20261218020000','20261218150000','20261218160000','20261218180000','20261219210000','20261218110000'])await db.exec(mig(n));
 await db.exec(`alter table admins add column if not exists user_id uuid; update admins set user_id = id;
  create or replace function my_admin_id() returns uuid language sql stable as $$select coalesce(nullif(current_setting('test.admin',true),'')::uuid,
    (select id from admins where user_id = nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and active))$$;`);
 const M=fs.readFileSync('supabase/migrations/20261219230000_intermediate_always_target.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261219230000_intermediate_always_target.rollback.sql','utf8');
 const LIVE=fs.readFileSync('tests/intermediate-always-target-live-rollback.sql','utf8');
 assert.equal(LIVE.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('-- >>> body (copied verbatim into tests/intermediate-always-target-live-rollback.sql) >>>\n')[1].split('\n-- <<< body <<<')[0],'live body == migration body');
 assert.equal(LIVE.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],'live rollback == rollback file');
 assert.match(M,/if to_regprocedure\('public\.ro_wall_attach\(\)'\) is not null then perform public\.ro_wall_attach\(\);/);
 const defs=async()=>JSON.stringify((await owner(`select p.proname n,md5(pg_get_functiondef(p.oid)) h,array_to_string(array(select x::text from unnest(p.proacl) x order by 1),' ') a from pg_proc p join pg_namespace s on s.oid=p.pronamespace
   where (s.nspname='public' and p.proname in ('clinic_finance_peer_handover','clinic_finance_intermediate_holder')) or (s.nspname='clinic_finance' and p.proname in ('peer_json','peer_handover_before_inter','inter_park')) order by 1`))
   .concat(await owner("select column_name,is_nullable from information_schema.columns where table_schema='clinic_finance' and table_name='peer_handovers' order by 1")));
 const ph=(a,p,k)=>call('clinic_finance_peer_handover',[a,p,k===undefined?key():k]);
 const Z={'200':0,'100':0,'50':0,'20':0,'10':0,'5':0,'1':0,'0.5':0,'0.25':0};
 const row=async s=>(await owner('select status,ended_at,reviewed_by,end_counted from clinic_finance.shifts where id=$1',[s]))[0];
 const hrow=async h=>(await owner('select status,to_shift,to_register,amount,auto_accepted,decided_by from clinic_finance.peer_handovers where id=$1',[h]))[0];
 // ===== the live dry-run first (before the migration), on this live-shaped state: Mariam's intermediate shift sm is open
 const runLive=async(parked)=>{await db.exec("select set_config('test.admin','',false)");await db.exec('reset role');const res=await db.exec(LIVE);
  const rows=res.filter(r=>r.rows&&r.rows.length&&'step' in r.rows[0]).pop().rows;
  assert.equal(rows.filter(r=>!r.ok).length,0,'live dry-run in PGlite: '+JSON.stringify(rows.filter(r=>!r.ok)));assert.equal(rows.length,9,'steps ran: '+rows.length);
  assert.equal(rows.filter(r=>/SKIPPED/.test(r.detail)).length,parked?0:1,JSON.stringify(rows));if(parked)assert.match(rows[4].step,/PARKED/);
  assert.equal((await owner("select to_regclass('clinic_finance.inter_target_saved') r"))[0].r,null,'the live file leaves nothing');};
 await runLive(false);   // her intermediate shift is open → routed
 await owner("update clinic_finance.shifts set ended_at=now() where id=$1",[sm]);await runLive(true);   // today's live state: ended → parked, she opens, receives
 await owner("update clinic_finance.shifts set ended_at=null where id=$1",[sm]);
 const before=await defs();
 await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 await db.exec(RB);assert.equal(await defs(),before,'exact rollback (bodies, grants, columns)');await db.exec(M);
 // options + holder
 await as(4);{const o=await ph('options',{},null);assert.equal(o.intermediate.register_id,rm.id);assert.equal(o.intermediate.open,true);assert.equal(o.intermediate.shift_id,sm);assert.equal(o.intermediate.self,false);}
 {const h=await call('clinic_finance_intermediate_holder');assert.equal(h.open,true);assert.ok('last_ended_at' in h);}
 // 1. zero → the register while her shift is OPEN: routed to her shift, auto-accepted, dina's shift closes by itself
 await as(4);let h=await ph('request',{from_shift:s1,to_register:rm.id,end_shift:true,counts:Z,note:'لا يوجد تحصيل اليوم'});
 {const r=await hrow(h.id);assert.equal(r.status,'accepted');assert.equal(r.to_shift,sm);assert.equal(r.auto_accepted,true);assert.equal(r.decided_by,null);}
 assert.equal((await row(s1)).status,'reviewed','dina closed at once');
 assert.equal((await owner("select actor from clinic_finance.audit where entity_id=$1 and action='shift_reviewed'",[s1]))[0].actor,id(4),'audit actor = the giver');
 assert.equal(Number((await owner("select count(*) n from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where e.source_id=$1",[h.id]))[0].n),0,'no ledger line');
 // 2. her intermediate shift ends (today's state) → options say closed + when
 await owner("update clinic_finance.shifts set ended_at=now(),end_counted=0 where id=$1",[sm]);
 await as(5);{const o=await ph('options',{},null);assert.equal(o.intermediate.open,false);assert.ok(o.intermediate.last_ended_at);assert.equal(o.intermediate.shift_id,null);}
 // 3. a mid-shift amount to the closed register is refused; a counted end of shift is parked
 await collect(s2,300,5);await as(5);
 await assert.rejects(()=>ph('request',{from_shift:s2,to_register:rm.id,amount:100}),/غير مفتوحة الآن/);
 const C300=Object.assign({},Z,{'100':3});h=await ph('request',{from_shift:s2,to_register:rm.id,end_shift:true,counts:C300,note:''});
 {const r=await hrow(h.id);assert.equal(r.status,'pending');assert.equal(r.to_shift,null);assert.equal(r.to_register,rm.id);assert.equal(Number(r.amount),300);assert.equal(h.parked,true);}
 assert.ok((await row(s2)).ended_at,'the giver ended');
 await as(6);assert.equal(Number((await ph('inbox',{},null)).parked),1,'the holder sees 1 waiting');
 // 5. the holder opens a new intermediate shift → the parked hand-over attaches; «استلمت 300» → the giver’s shift closes (receiver = her)
 await as(6);const sm2=await call('clinic_booking_shift',['open',{register_id:rm.id},key()]);
 assert.equal((await hrow(h.id)).to_shift,sm2,'attached to her new shift');
 await as(6);await ph('accept',{id:h.id,counted:300});
 {const r=await hrow(h.id);assert.equal(r.status,'accepted');assert.equal(r.decided_by,id(6));}
 {const r=await row(s2);assert.equal(r.status,'reviewed');assert.equal(r.reviewed_by,id(6));}
 // 6. the old screen path: to_shift = her shift with 0 → also auto-accepted
 await as(4);const s4=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);
 h=await ph('request',{from_shift:s4,to_shift:sm2,end_shift:true,counts:Z,note:'لا يوجد تحصيل اليوم'});
 assert.equal((await hrow(h.id)).auto_accepted,true);assert.equal((await row(s4)).status,'reviewed');
 // 7. a parked hand-over can be cancelled by the giver; the shift reopens
 await owner("update clinic_finance.shifts set ended_at=now(),end_counted=0 where id=$1",[sm2]);
 await as(5);const s5=await call('clinic_booking_shift',['open',{register_id:r2.id},key()]);await collect(s5,50,5);
 await as(5);h=await ph('request',{from_shift:s5,to_register:rm.id,end_shift:true,counts:Object.assign({},Z,{'50':1}),note:''});
 assert.equal((await hrow(h.id)).to_shift,null);
 await as(5);await ph('cancel',{id:h.id});assert.equal((await hrow(h.id)).status,'cancelled');{const r=await row(s5);assert.equal(r.status,'open');assert.equal(r.ended_at,null,'reopened');}
 // 8. maker ≠ checker: her reception account (id 7) linked to her → a non-zero drawer refused, zero allowed (auto-accepted)
 await owner('insert into clinic_finance.same_person_links(admin_a,admin_b) values($1,$2)',[id(7),id(6)]);
 await as(7);const s7=await call('clinic_booking_shift',['open',{register_id:r3.id},key()]);await collect(s7,100,7);
 await as(7);await assert.rejects(()=>ph('request',{from_shift:s7,to_register:rm.id,end_shift:true,counts:Object.assign({},Z,{'100':1}),note:''}),/خزينتك الوسيطة/);
 {const o=await ph('options',{},null);assert.equal(o.intermediate.self,true);}
 await as(7);const s8=s7;await owner("delete from clinic_finance.lines where entry_id in (select id from clinic_finance.entries where shift_id=$1)",[s8]);await owner("delete from clinic_finance.entries where shift_id=$1",[s8]);
 h=await ph('request',{from_shift:s8,to_register:rm.id,end_shift:true,counts:Z,note:'لا يوجد تحصيل اليوم'});assert.equal((await hrow(h.id)).auto_accepted,true,'zero allowed for her own drawer');
 // 9. the rollback is refused while parked / auto-accepted rows exist
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/مركونة أو مستلمة تلقائيًا/);await db.exec('rollback');
 console.log('PASS intermediate always a target: zero auto-accepted (open shift / closed register / old path), counted drawer parked → attached → received, mid-shift refused, cancel reopens, maker ≠ checker, live file green, rollback guarded');
}finally{await db.close();}
})().catch(e=>{console.error(e);process.exit(1);});
