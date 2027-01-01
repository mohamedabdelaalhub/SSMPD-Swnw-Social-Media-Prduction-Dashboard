// ci:fast
// 20261218210000 (P3, owner-approved cashier-flow plan 2026-12-18; audit T1/T10/T11): the intermediate treasury never promises the same
// cash twice — «المتاح للصرف» = in the drawer − pending payout requests, enforced at filing, at approval, on «سلّم للرئيسية» and at the end.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 const I=mig('20261206620000'),cut=(a,b)=>I.slice(I.indexOf(a),I.indexOf(b));
 // the intermediate pieces exactly as 20261206620000 defines them (lookup, approver, week); its other paths are not needed here
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;
 create table if not exists clinic_finance.instapay_deposits(id uuid primary key default gen_random_uuid(),shift_id uuid,amount numeric,status text);
 create table clinic_finance.month_end_parties(key text primary key,direction text not null);insert into clinic_finance.month_end_parties values('vezeeta','payable'),('ins','receivable');
 create table clinic_finance.month_end_settlements(id uuid primary key default gen_random_uuid(),party text,amount numeric(14,2) not null,method text not null,shift_id uuid,status text not null default 'pending',created_by uuid);
 create table clinic_finance.partner_moves(id uuid primary key default gen_random_uuid(),kind text,amount numeric(14,2),method text,shift_id uuid,status text not null default 'pending');
 create table clinic_finance.asset_classifications(id uuid primary key default gen_random_uuid(),funding text,cost numeric(14,2),shift_id uuid,status text not null default 'pending');`);
 if(!(await db.query("select to_regprocedure('public.has_role(text)') r")).rows[0].r)throw new Error('has_role');
 await db.exec(cut('create function clinic_finance.intermediate_approver()','-- TRUE only while'));
 await db.exec(cut('create function clinic_finance.intermediate_week(','revoke all on function clinic_finance.intermediate_week'));
 // the anchor of 20261206640000 on intermediate_week, applied as on LIVE
 {const P=mig('20261206640000');const blk=P.slice(P.indexOf('-- week summary'),P.indexOf('commit;',P.indexOf('-- week summary')));await db.exec(blk);}
 // 20261206640000 cash_line_guard exemption (an FM/GM/super approving on an open intermediate shift that is not hers)
 await db.exec(cut('create function clinic_finance.intermediate_open_shift(','create function clinic_finance.intermediate_own_shift('));
 await db.exec(`create function clinic_finance.intermediate_any_pay_ok(p_shift uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(clinic_finance.intermediate_open_shift(p_shift) and clinic_finance.intermediate_approver()
    and exists (select 1 from clinic_finance.shifts s where s.id = p_shift and s.cashier_id is distinct from public.my_admin_id()), false) $$;
 do $d$ declare d text := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure); a text := $a$and e.source<>'treasury_transfer_out'$a$;
 begin if (length(d)-length(replace(d,a,'')))/length(a)<>1 then raise exception 'guard anchor'; end if;
   execute replace(d,a,a||' and not clinic_finance.intermediate_any_pay_ok(e.shift_id)'); end $d$;
 -- the status RPC stands in with the same signature and shape ('shift' object with id / cash / mine)
 create function public.clinic_finance_intermediate(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
 declare sh clinic_finance.shifts%rowtype; begin
  select s.* into sh from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id=s.register_id where s.status='open' and s.ended_at is null order by s.opened_at desc limit 1;
  return jsonb_build_object('shift', case when sh.id is null then null else jsonb_build_object('id',sh.id,'cash',clinic_finance.cash_limit(sh.id),'mine',sh.cashier_id=public.my_admin_id()) end,
    'week', clinic_finance.intermediate_week(sh.register_id, current_date-6, current_date)); end $$;
 grant execute on function public.clinic_finance_intermediate(text,jsonb,uuid) to authenticated;`);
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Mariam','reception')",[id(5),id(6)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03','04'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'dina',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const rm=await treasury('register_save',{name:'خزينة مريم',treasury_kind:'collection',account_code:'0101010104',assigned_to:id(6),parent_register_id:main.id});
 await owner('insert into clinic_finance.intermediate_registers(register_id) values($1)',[rm.id]);
 await as(4);const s1=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);
 await as(6);const sm=await call('clinic_booking_shift',['open',{register_id:rm.id},key()]);
 await as(3);const smain=await call('clinic_booking_shift',['open',{register_id:main.id},key()]).catch(()=>null);
 {await db.exec('reset role');const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;
  for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index fin_register_collection_open on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;`);}
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261218180000'])await db.exec(mig(n));
 const defs=async()=>(await db.query("select pg_get_functiondef('public.clinic_finance_intermediate(text,jsonb,uuid)'::regprocedure) a, pg_get_functiondef('clinic_finance.intermediate_week(uuid,date,date)'::regprocedure) b")).rows[0];
 const before=await defs();
 const M=mig('20261218210000');
 {const T=fs.readFileSync('tests/intermediate-available-live-rollback.sql','utf8');const lb=T.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(T,/\nrollback;\s*$/);}
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const collect=async(shift,amt,who)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 const n=async(q,a)=>Number(Object.values((await owner(q,a))[0])[0]);
 const avail=s=>n('select clinic_finance.intermediate_available($1) a',[s]);
 const req=async(amt,extra={})=>(await owner(`insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('general_expense',$1,$2,'كهربا الشهر','إيصال',$3,$4,$5) returning id`,
   [sm,amt,JSON.stringify({category:'electricity',method:'cash',...extra}),id(6),key()]))[0].id;
 // money in: a cashier hands 1000 to Mariam (blind receipt of P2)
 await collect(s1,1000,4);await as(4);const h=await call('clinic_finance_peer_handover',['request',{from_shift:s1,to_shift:sm,amount:1000},key()]);
 await as(6);await call('clinic_finance_peer_handover',['accept',{id:h.id,counted:1000},key()]);
 assert.equal(await avail(sm),1000);
 // FILING: 600 electricity + 300 platform reserve 900 → 100 left; a 500 request is refused at filing (audit T11)
 await as(6);const q1=await req(600);
 const st=(await owner("insert into clinic_finance.month_end_settlements(party,amount,method,shift_id,created_by) values('vezeeta',300,'cash',$1,$2) returning id",[sm,id(6)]))[0].id;
 assert.equal(await avail(sm),100,'available after two pending requests');
 assert.equal(await n('select clinic_finance.intermediate_pending($1) p',[sm]),900);
 await assert.rejects(()=>req(500),/المتاح للصرف/);
 // not cash / not a payout: bank expense, a receivable platform line and a bank partner move reserve nothing
 await req(50,{method:'bank'});await owner("insert into clinic_finance.month_end_settlements(party,amount,method,shift_id) values('ins',70,'cash',$1)",[sm]);
 await owner("insert into clinic_finance.partner_moves(kind,amount,method,shift_id) values('withdrawal',90,'bank',$1),('deposit',90,'cash',$1)",[sm]);
 assert.equal(await avail(sm),100,'only cash payouts reserve');
 await assert.rejects(()=>owner("insert into clinic_finance.asset_classifications(funding,cost,shift_id) values('cash',150,$1)",[sm]),/المتاح للصرف/);
 // «سلّم للرئيسية» typed: at most what is not reserved; counted whole drawer or ending: refused while requests wait (audit item 10)
 await as(6);await assert.rejects(()=>call('clinic_finance_peer_handover',['request',{from_shift:sm,to_shift:s1,amount:150},key()]),/محجوز/);
 await assert.rejects(()=>call('clinic_finance_peer_handover',['request',{from_shift:sm,to_shift:s1,counts:{'100':10}},key()]),/طلبات صرف مستنية/);
 await assert.rejects(()=>owner('update clinic_finance.shifts set ended_at=now() where id=$1',[sm]),/قبل قفل الوردية/);
 // APPROVAL by the FM: q1 (600) posts — the other pending 300 stays covered
 await as(3);
 const post=async(src,sid,amt)=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',[src,sid,'صرف',sm,id(3)]))[0].id;
   await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'5219',$2,0),($1,'1111',0,$2)",[e,amt]);};
 await post('general_expense',q1,600);await owner("update clinic_finance.requests set status='approved' where id=$1",[q1]);
 assert.equal(await avail(sm),100);
 // the audit T1 path (−645 → −2,580): anything else spending the reserved cash is refused at the ledger line
 await assert.rejects(()=>post('shift_expense',key(),150),/المتاح للصرف/);
 await post('shift_expense',key(),100);assert.equal(await avail(sm),0);
 await post('month_end_settlement',st,300);await owner("update clinic_finance.month_end_settlements set status='approved' where id=$1",[st]);
 assert.equal(await avail(sm),0);assert.ok(await n('select clinic_finance.shift_available($1) a',[sm])>=0,'never below 0');
 // STATUS: Mariam sees «المتاح للصرف» + pending, not the drawer total / the incoming amount (blind); the FM sees all
 await collect(s1,55,4);await as(4);{const h2=await call('clinic_finance_peer_handover',['request',{from_shift:s1,to_shift:sm,amount:40},key()]);await as(6);await call('clinic_finance_peer_handover',['accept',{id:h2.id,counted:40},key()]);}
 await as(4);await call('clinic_finance_peer_handover',['request',{from_shift:s1,to_shift:sm,amount:15},key()]);
 await as(6);await req(20);
 await as(6);{const v=await call('clinic_finance_intermediate',['status',{},null]);const s=v.shift;
  assert.equal(Number(s.cash),20);assert.equal(Number(s.pending_payouts),20);assert.equal(Number(s.incoming_count),1);
  assert.ok(!('in_drawer' in s)&&!('incoming_amount' in s)&&!('available' in s),'blind for the holder: '+JSON.stringify(Object.keys(s)));}
 await as(3);{const s=(await call('clinic_finance_intermediate',['status',{},null])).shift;assert.equal(Number(s.in_drawer),40);assert.equal(Number(s.available),20);assert.equal(Number(s.incoming_amount),15);}
 // the week card: one figure per register (T10) + available / pending
 {const w=(await owner('select clinic_finance.intermediate_week($1,current_date-6,current_date) w',[rm.id]))[0].w;assert.equal(Number(w.cash),40);assert.equal(Number(w.available),20);assert.equal(Number(w.pending_payouts),20);}
 assert.equal(await n('select coalesce(sum(debit)-sum(credit),0) t from clinic_finance.lines'),0,'ledger balanced');
 // the live dry-run fixture itself runs here (claims only, like live: the FM is found from the JWT sub, the role stays the owner's)
 {await db.exec('reset role');const T=fs.readFileSync('tests/intermediate-available-live-rollback.sql','utf8');
  await db.exec(`alter table admins add column if not exists user_id uuid;alter table admins add column if not exists created_at timestamptz default now();select set_config('test.admin','',false);
   create or replace function my_admin_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $q$
    select coalesce(nullif(current_setting('test.admin',true),'')::uuid, (select a.id from public.admins a where a.user_id = nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and a.active))$q$;`);
  await owner("update admins set user_id=id where id=$1",[id(3)]);
  await owner("insert into admins(id,name,role,user_id) values($1,'Live A','reception',$1),($2,'Live B','reception',$2)",[id(7),id(8)]);
  await db.exec("do $$ begin if to_regclass('clinic_finance.platform_custody') is null then create table clinic_finance.platform_custody(register_id uuid); end if; end $$");
  await as(1);await chart('account_create',{code:'0101010105',name:'درج 05',kind:'asset',parent_code:'01010101'});await chart('account_create',{code:'0101010106',name:'درج 06',kind:'asset',parent_code:'01010101'});
  await treasury('register_save',{name:'aa live one',treasury_kind:'collection',account_code:'0101010105',assigned_to:id(7),parent_register_id:main.id});
  await treasury('register_save',{name:'ab live two',treasury_kind:'collection',account_code:'0101010106',assigned_to:id(8),parent_register_id:main.id});
  await db.exec('reset role');await db.query("select set_config('test.admin','',false)");await db.exec('begin');
  await db.exec("create temp table t_res(step text, ok boolean, detail text) on commit drop;");
  await db.exec(T.split('-- <<< body <<<\n')[1].split('\nselect step,')[0]);
  const res=(await db.query("select step, ok, detail from t_res order by step")).rows;await db.exec('rollback');
  for(const r of res)assert.ok(r.ok,'live fixture step '+r.step+': '+r.detail);assert.equal(res.length,9,'all live steps ran: '+JSON.stringify(res));}
 // exact rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261218210000_intermediate_available.rollback.sql','utf8'));
 const after=await defs();assert.equal(after.a,before.a,'status body back');assert.equal(after.b,before.b,'week body back');
 assert.equal((await db.query("select to_regprocedure('clinic_finance.intermediate_available(uuid)') r")).rows[0].r,null);
 assert.equal(Number((await db.query("select count(*) n from pg_trigger where tgname in ('zz_intermediate_reserve','ab_intermediate_reserve','zz_intermediate_end_guard')")).rows[0].n),0);
 console.log('PASS intermediate available: pending cash payouts reserve their amount at filing, approval posts within the reserve, other spending cannot touch reserved cash (T1), typed handover capped, counted handover / end refused while requests wait, status blind for the holder, week figure single (T10), exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
