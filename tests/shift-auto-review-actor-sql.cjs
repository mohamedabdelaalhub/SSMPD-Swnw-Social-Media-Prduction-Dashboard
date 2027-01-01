// ci:fast
// 20261219210000 (live 2026-12-19): a never-collected drawer closed at 0 failed on the audit actor (NOT NULL) inside shift_auto_review.
// Same live-shaped harness as tests/shift-auto-review-zero-sql.cjs (real migrations, the real NOT NULL audit.actor), my_admin_id() also
// resolving request.jwt.claim.sub → admins.user_id like live. Checks: the bug reproduces before; after, a 0 close of a never-collected shift is
// reviewed by itself with reviewed_by NULL and audit actor = the closer (or the cashier when nobody is signed in); a received handover still
// records the receiver; the whole live dry-run file runs green and leaves nothing; apply twice refused; exact rollback; re-apply works.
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
 const rm=await treasury('register_save',{name:'خزينة مريم',treasury_kind:'collection',account_code:'0101010104',assigned_to:id(6),parent_register_id:main.id});
 await owner('insert into clinic_finance.intermediate_registers(register_id) values($1)',[rm.id]);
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
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000'])await db.exec(mig(n));
 await db.exec('reset role');await db.exec(mig('20261218150000'));await db.exec(mig('20261218160000'));   // + public.clinic_finance_end_empty («أقفل الوردية»)
 await db.exec(`alter table admins add column if not exists user_id uuid; update admins set user_id = id;
  create table if not exists public.admin_extra_roles(admin_id uuid, role text);
  create or replace function my_admin_id() returns uuid language sql stable as $$select coalesce(nullif(current_setting('test.admin',true),'')::uuid,
    (select id from admins where user_id = nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and active))$$;`);
 const row=async s=>(await owner('select status,reviewed_by,review_note from clinic_finance.shifts where id=$1',[s]))[0];
 const plainClose=s=>owner("update clinic_finance.shifts set ended_at=now(),end_counted=0,closed_at=now(),counted=0,status='submitted' where id=$1",[s]);
 const M=fs.readFileSync('supabase/migrations/20261219210000_shift_auto_review_actor.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261219210000_shift_auto_review_actor.rollback.sql','utf8');
 const LIVE=fs.readFileSync('tests/shift-auto-review-actor-live-rollback.sql','utf8');
 assert.equal(LIVE.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('-- >>> body (copied verbatim into tests/shift-auto-review-actor-live-rollback.sql) >>>\n')[1].split('\n-- <<< body <<<')[0],'live body == migration body');
 assert.equal(LIVE.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],'live rollback == rollback file');
 assert.match(M,/if to_regprocedure\('public\.ro_wall_attach\(\)'\) is not null then perform public\.ro_wall_attach\(\);/);
 // the bug, before: dina (4) has collected nothing on s2? use mahmoud (5): his shift s2 never collected → a 0 close fails on the actor
 await db.exec("select set_config('test.admin','',false)");
 await assert.rejects(()=>plainClose(s2),/actor/,'before: the 0 close of a never-collected shift fails on audit.actor');
 await as(5);await assert.rejects(()=>call('clinic_finance_end_empty',[s2,'x']),/actor/,'before: «أقفل الوردية» fails the same way');await db.exec("select set_config('test.admin','',false)");
 assert.equal((await row(s2)).status,'open');
 // the whole live dry-run (it finds s2 as an open never-collected zero shift; the FM = id(3))
 {const res=await db.exec(LIVE);const rows=res.filter(r=>r.rows&&r.rows.length&&'step' in r.rows[0]).pop().rows;
  assert.equal(rows.filter(r=>!r.ok).length,0,'live dry-run in PGlite: '+JSON.stringify(rows.filter(r=>!r.ok)));assert(rows.length>=8,'every step ran ('+rows.length+')');assert.match(rows[0].detail,/existing open zero shift/);assert.equal(rows.filter(r=>/SKIPPED/.test(r.detail)).length,0,'both screen paths ran: '+JSON.stringify(rows));
  assert.equal((await row(s2)).status,'open','the live file leaves nothing');
  assert.equal((await owner("select to_regclass('clinic_finance.auto_review_actor_saved') r"))[0].r,null);}
 const before=(await owner("select pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure) d"))[0].d;
 await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 // after: the cashier himself closes at 0 → reviewed by itself, reviewed_by NULL, audit actor = him
 await db.exec("select set_config('test.admin',$$"+id(5)+"$$,false)");await plainClose(s2);
 {const r=await row(s2);assert.equal(r.status,'reviewed');assert.equal(r.reviewed_by,null,'nobody received → reviewed_by stays empty');}
 assert.equal((await owner("select actor from clinic_finance.audit where entity_id=$1 and action='shift_reviewed'",[s2]))[0].actor,id(5),'audit actor = the closer');
 // a received handover still records the receiver (dina hands everything to Mariam, then a 0 close)
 {const ph=(x,q)=>call('clinic_finance_peer_handover',[x,q,key()]);await collect(s1,100,4);await as(4);const h=await ph('request',{from_shift:s1,to_shift:sm,amount:100});
  await as(6);await ph('accept',{id:h.id,counted:100});await db.exec("select set_config('test.admin','',false)");await plainClose(s1);
  assert.equal((await row(s1)).reviewed_by,id(6));assert.equal((await owner("select actor from clinic_finance.audit where entity_id=$1 and action='shift_reviewed'",[s1]))[0].actor,id(6),'receiver kept');}
 // nobody signed in (a job) → the cashier
 {await as(4);const s4=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await db.exec("select set_config('test.admin','',false)");await plainClose(s4);
  assert.equal((await row(s4)).status,'reviewed');assert.equal((await owner("select actor from clinic_finance.audit where entity_id=$1 and action='shift_reviewed'",[s4]))[0].actor,id(4),'no session → the cashier');}
 // exact rollback, re-apply
 await db.exec('reset role');await db.exec(RB);assert.equal((await owner("select pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure) d"))[0].d,before,'rollback exact');
 await db.exec(M);await db.exec(RB);assert.equal((await owner("select pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure) d"))[0].d,before,'second rollback exact');
 // the live file again with NO open zero shift left (all reviewed; Mariam's is intermediate) → its «made here» branch, before the fix
 {const res=await db.exec(LIVE);const rows=res.filter(r=>r.rows&&r.rows.length&&'step' in r.rows[0]).pop().rows;
  assert.equal(rows.filter(r=>!r.ok).length,0,'live dry-run (made here): '+JSON.stringify(rows.filter(r=>!r.ok)));assert.match(rows[0].detail,/made here/);}
 console.log('PASS auto-review actor: the never-collected 0 close failed before and closes by itself after (actor = closer / cashier, receiver kept), live file green, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
