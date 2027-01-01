// ci:fast
// 20261219380000 finance batch 2b — «للمراجعة النهاردة» lists pending legacy assets, advance refunds, card-charge postings, platform claim
// payments, own-case retro rates, doctor contracts, journal corrections, manual journals, POS settlements and insurance actions, each with
// its EXISTING RPC and the SAME visibility as that RPC. PGlite over stand-ins shaped like the live tables (real roles: claims + role
// authenticated, no USAGE on clinic_finance): visibility per role, mine (maker; owner override on contracts / retro), approve_blocked
// reasons, filters (opening approved, corrections' own batches), the live dry-run file runs here as written, re-run refused, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261219380000_inbox_finance_2b.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261219380000_inbox_finance_2b.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-finance-2b-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/rollback;\s*$/.test(L));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const ROLES={1:'financial_manager',2:'general_manager',3:'accountant',4:'page_manager',5:'system_supervisor',6:'super_admin',7:'reception'};
const today=new Date(Date.now()+2*3600e3).toISOString().slice(0,10),month=today.slice(0,8)+'01';
async function fresh(){const db=new PGlite();
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
  ${Object.entries(ROLES).map(([n,r])=>`insert into public.admins(id,user_id,name,role) values('${U(n)}','${U(900+ +n)}','${r}','${r}');`).join('')}
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
  create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable security definer as $$select case when public.has_role('system_supervisor') then true
    when p='review' then exists(select 1 from public.admins where id=public.my_admin_id() and role in ('super_admin','general_manager','financial_manager'))
    else exists(select 1 from public.admins where id=public.my_admin_id() and role in ('super_admin','general_manager','financial_manager','accountant')) end$$;
  create function clinic_finance.ec_can() returns boolean language sql stable security definer as $$select public.has_role('financial_manager') or public.has_role('super_admin')$$;
  create table clinic_finance.owner_override(admin_id uuid);insert into clinic_finance.owner_override values('${U(6)}');
  create function clinic_finance.is_owner_override() returns boolean language sql stable security definer as $$select public.has_role('super_admin') and exists(select 1 from clinic_finance.owner_override where admin_id=public.my_admin_id())$$;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
    if public.my_admin_id() is null then return jsonb_build_object('visible',false);end if;
    return jsonb_build_object('visible',true,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),'counts',jsonb_build_object('requests',1,'total',3));end$$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
  create table clinic_finance.registers(id uuid primary key,name text,treasury_kind text);insert into clinic_finance.registers values('${U(21)}','الخزينة الرئيسية','main'),('${U(22)}','خزنة الاستقبال','none');
  create table clinic_finance.shifts(id uuid primary key,register_id uuid,status text,ended_at timestamptz);
  insert into clinic_finance.shifts values('${U(31)}','${U(21)}','open',null),('${U(32)}','${U(22)}','reviewed','2026-12-18');
  create table clinic_finance.entries(id uuid primary key,description text);insert into clinic_finance.entries values('${U(81)}','قيد مصروف');
  create table clinic_finance.lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0);insert into clinic_finance.lines values('${U(81)}','1114',500,0);
  create table clinic_finance.manual_batches(id uuid primary key default gen_random_uuid(),kind text,reference text,note text,payload jsonb,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_finance.business_requests(id uuid primary key default gen_random_uuid(),kind text,status text,subject text);insert into clinic_finance.business_requests(kind,status,subject) values('asset','approved','ASSET-OLD');
  create table clinic_finance.legacy_assets(id uuid primary key default gen_random_uuid(),subject text,reference text,payload jsonb,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_finance.pos_settlements(id uuid primary key default gen_random_uuid(),reference text,gross numeric,fee numeric,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_finance.advances(id uuid primary key,method text,status text default 'received',payload jsonb default '{}');
  create table clinic_finance.advance_uses(id uuid primary key default gen_random_uuid(),advance_id uuid,kind text,amount numeric,shift_id uuid,reference text,payload jsonb default '{}',status text,created_by uuid,created_at timestamptz default now());
  create function clinic_finance.advance_available(a uuid,x uuid default null) returns numeric language sql stable as $$select 100::numeric$$;
  create table clinic_finance.ec_post_batches(id uuid primary key default gen_random_uuid(),row_ids uuid[],total numeric,center_total numeric default 0,partner_total numeric default 0,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_finance.month_end_parties(key text primary key,name text);insert into clinic_finance.month_end_parties values('vezeeta','فيزيتا'),('clinidu','كلينيدو');
  create table clinic_finance.platform_audits(id uuid primary key default gen_random_uuid(),party text,from_month date,to_month date,status text);insert into clinic_finance.platform_audits(party,from_month,to_month,status) values('clinidu','2026-11-01','2026-11-01','pending');
  create table clinic_finance.ec_claim_payments(id uuid primary key default gen_random_uuid(),party text,month date,claim_no text,claim_amount numeric,amount numeric,method text,reference text,note text,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,doctor_name text,service_scope text,valid_from date,valid_to date,rate numeric,fee_kind text default 'percent',fixed_amount numeric,own_patient_rate numeric,reference text,supersedes uuid,status text,created_by uuid,created_at timestamptz default now());
  create table clinic_finance.own_case_rate_retro(id uuid primary key default gen_random_uuid(),contract_id uuid,doctor_key text,rate numeric,effective_from date,reason text,status text default 'pending',requested_by uuid,requested_at timestamptz default now());
  create table clinic_finance.journal_corrections(id uuid primary key default gen_random_uuid(),entry_id uuid,reverse_batch uuid,replacement_batch uuid,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_finance.insurance_claims(id uuid primary key,insurer text,reference text);insert into clinic_finance.insurance_claims values('${U(91)}','شركة تأمين','CL-9');
  create table clinic_finance.insurance_actions(id uuid primary key default gen_random_uuid(),claim_id uuid,kind text,amount numeric,reference text,reason text,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create function clinic_finance.claim_due(c uuid) returns numeric language sql stable as $$select 100::numeric$$;
  revoke all on schema clinic_finance from public, authenticated;
  insert into clinic_finance.legacy_assets(id,subject,reference,payload,created_by) values('${U(101)}','ASSET-NEW','OLD-1','{"amount":30000,"note":"جهاز"}','${U(3)}'),('${U(102)}','ASSET-OLD','OLD-2','{"amount":10}','${U(3)}');
  insert into clinic_finance.pos_settlements(id,reference,gross,fee,created_by) values('${U(111)}','POS-1',100,2,'${U(3)}'),('${U(112)}','POS-2',1000,20,'${U(3)}');
  insert into clinic_finance.advances(id,method) values('${U(121)}','cash'),('${U(122)}','cash'),('${U(123)}','bank');
  insert into clinic_finance.advance_uses(id,advance_id,kind,amount,shift_id,reference,status,created_by) values('${U(131)}','${U(121)}','refund',50,'${U(31)}','A1','pending','${U(3)}'),
    ('${U(132)}','${U(121)}','refund',500,'${U(31)}','A2','pending','${U(3)}'),('${U(133)}','${U(122)}','refund',50,'${U(32)}','A3','pending','${U(3)}'),
    ('${U(134)}','${U(123)}','refund',50,null,'A4','pending','${U(3)}'),('${U(135)}','${U(121)}','allocate',10,'${U(31)}','A5','pending','${U(3)}');
  insert into clinic_finance.ec_post_batches(id,row_ids,total,created_by) values('${U(141)}',array['${U(1)}'::uuid,'${U(2)}'::uuid],1500,'${U(3)}');
  insert into clinic_finance.ec_claim_payments(id,party,month,claim_no,claim_amount,amount,method,reference,created_by) values('${U(151)}','vezeeta','2026-11-01','C-1',900,900,'bank','R','${U(3)}'),('${U(152)}','clinidu','2026-11-01','C-2',100,100,'cash','R','${U(3)}');
  insert into clinic_finance.doctor_contracts(id,doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,status,created_by) values
    ('${U(161)}','dk1','د. أ','أسنان','2026-01-01','2027-12-31',30,'active','${U(3)}'),
    ('${U(162)}','dk1','د. أ','أسنان','2026-06-01','2026-12-31',35,'pending','${U(3)}'),
    ('${U(163)}','dk2','د. ب','جلدية','2027-01-01','2027-12-31',40,'pending','${U(6)}');
  insert into clinic_finance.doctor_contracts(id,doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,supersedes,status,created_by) values
    ('${U(164)}','dk1','د. أ','أسنان','2099-01-01','2099-12-31',33,'${U(161)}','pending','${U(1)}'),('${U(165)}','dk1','د. أ','أسنان','2026-01-01','2027-12-31',33,'${U(161)}','pending','${U(3)}');
  insert into clinic_finance.own_case_rate_retro(id,contract_id,doctor_key,rate,effective_from,reason,requested_by) values('${U(171)}','${U(161)}','dk1',40,'${month}','نسبة','${U(3)}'),('${U(172)}','${U(161)}','dk1',40,'2020-01-01','قديم','${U(6)}');
  insert into clinic_finance.manual_batches(id,kind,reference,note,payload,created_by) values
    ('${U(181)}','opening','OPEN','افتتاح','{"lines":[{"debit":100000},{"credit":100000}]}','${U(3)}'),
    ('${U(182)}','reversal','REV-1','عكس','{"lines":[{"debit":300}]}','${U(3)}'),('${U(183)}','correction','COR-1','بديل','{"lines":[{"debit":300},{"debit":0}]}','${U(3)}'),
    ('${U(184)}','correction','MAN-1','يدوي','{"lines":[{"debit":120}]}','${U(3)}');
  insert into clinic_finance.journal_corrections(id,entry_id,reverse_batch,replacement_batch,created_by) values('${U(191)}','${U(81)}','${U(182)}','${U(183)}','${U(3)}');
  insert into clinic_finance.insurance_actions(id,claim_id,kind,amount,reference,reason,created_by) values('${U(201)}','${U(91)}','payment',50,'R-1','تحصيل','${U(3)}'),
    ('${U(202)}','${U(91)}','credit_loss',500,'R-2','إعدام','${U(3)}'),('${U(203)}','${U(91)}','correction',999,'R-3','تصحيح','${U(3)}');`);
 // stand-ins the live file's seeded part needs: the columns it writes + the ten decide RPCs (same argument names as the live ones;
 // maker ≠ checker, pending only, reject needs a note)
 await db.exec(`alter table clinic_finance.legacy_assets add column token uuid;alter table clinic_finance.pos_settlements add column token uuid, add column payload jsonb;
  alter table clinic_finance.advances alter column id set default gen_random_uuid(), add column patient_ref text, add column amount numeric, add column reference text, add column created_by uuid, add column token uuid;
  alter table clinic_finance.advance_uses add column token uuid;alter table clinic_finance.ec_post_batches add column token uuid;
  create table clinic_finance.ec_source_rows(id uuid primary key);insert into clinic_finance.ec_source_rows values('${U(99)}');
  alter table clinic_finance.ec_claim_payments add column claim_row_id uuid, add column token uuid;
  alter table clinic_finance.doctor_contracts alter column status set default 'pending', add column basis text, add column base_scope text, add column deduction text, add column refund_policy text, add column payload jsonb, add column token uuid;
  alter table clinic_finance.own_case_rate_retro add column token uuid;alter table clinic_finance.manual_batches add column token uuid;
  alter table clinic_finance.insurance_actions add column token uuid, add column payload jsonb;alter table clinic_finance.entries add column created_at timestamptz default now();insert into clinic_finance.entries(id,description) values('${U(82)}','قيد آخر');
  create function clinic_finance.stub_decide(t text,mk text,i uuid,ok boolean,note text) returns void language plpgsql security definer as $f$declare m uuid;begin
    if not clinic_finance.allowed('review') and not clinic_finance.ec_can() then raise exception 'denied';end if;
    execute format('select %I from clinic_finance.%I where id=$1 and status=''pending''',mk,t) into m using i;
    if m is null then raise exception 'gone';end if;if m=public.my_admin_id() then raise exception 'maker';end if;
    if not ok and length(coalesce(note,''))<3 then raise exception 'note';end if;
    execute format('update clinic_finance.%I set status=$2 where id=$1',t) using i,case when ok then (case when t='doctor_contracts' then 'active' else 'approved' end) else 'rejected' end;end$f$;
  create function public.clinic_finance_legacy_asset(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql security definer as $f$begin
    perform clinic_finance.stub_decide('legacy_assets','created_by',(p_payload->>'id')::uuid,(p_payload->>'approve')::boolean,p_payload->>'note');return null;end$f$;
  create function public.clinic_finance_bank_command(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql security definer as $f$begin
    if p_token is null or p_action<>'pos_review' then raise exception 'bad';end if;
    perform clinic_finance.stub_decide('pos_settlements','created_by',(p_payload->>'id')::uuid,(p_payload->>'approve')::boolean,p_payload->>'note');return null;end$f$;
  create function public.clinic_booking_command(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql security definer as $f$begin
    if p_action<>'refund_review' then raise exception 'bad';end if;
    perform clinic_finance.stub_decide('advance_uses','created_by',(p_payload->>'id')::uuid,(p_payload->>'approve')::boolean,p_payload->>'note');return null;end$f$;
  create function public.clinic_finance_expenses_claims(p_action text,p jsonb default '{}') returns jsonb language plpgsql security definer as $f$begin
    if not clinic_finance.ec_can() then raise exception 'denied';end if;
    perform clinic_finance.stub_decide(case p_action when 'post_review' then 'ec_post_batches' when 'claim_pay_review' then 'ec_claim_payments' end,'created_by',(p->>'id')::uuid,(p->>'ok')::boolean,p->>'note');return '{}';end$f$;
  create function public.clinic_finance_own_case_retro(p_action text,p_payload jsonb default '{}',p_token uuid default null) returns jsonb language plpgsql security definer as $f$begin
    perform clinic_finance.stub_decide('own_case_rate_retro','requested_by',(p_payload->>'id')::uuid,(p_payload->>'approve')::boolean,p_payload->>'note');return '{}';end$f$;
  create function public.clinic_finance_doctor_command(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql security definer as $f$begin
    if p_action<>'contract_review' then raise exception 'bad';end if;
    perform clinic_finance.stub_decide('doctor_contracts','created_by',(p_payload->>'id')::uuid,(p_payload->>'approve')::boolean,p_payload->>'note');return null;end$f$;
  create function public.clinic_finance_ledger_command(p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $f$begin
    if p_token is null or p_action<>'correction_review' then raise exception 'bad';end if;
    perform clinic_finance.stub_decide('journal_corrections','created_by',(p_payload->>'id')::uuid,(p_payload->>'approve')::boolean,p_payload->>'note');return '{}';end$f$;
  create function public.clinic_finance_manual_command(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql security definer as $f$begin
    perform clinic_finance.stub_decide('manual_batches','created_by',(p_payload->>'id')::uuid,(p_payload->>'approve')::boolean,p_payload->>'note');return null;end$f$;
  create function public.clinic_finance_insurance_review(p_id uuid,p_approve boolean,p_note text) returns jsonb language plpgsql security definer as $f$begin
    perform clinic_finance.stub_decide('insurance_actions','created_by',p_id,p_approve,p_note);return '{}';end$f$;
  revoke all on function clinic_finance.stub_decide(text,text,uuid,boolean,text) from public;
  do $g$declare f text;begin foreach f in array array['clinic_finance_legacy_asset(text,jsonb,uuid)','clinic_finance_bank_command(text,jsonb,uuid)','clinic_booking_command(text,jsonb,uuid)',
    'clinic_finance_expenses_claims(text,jsonb)','clinic_finance_own_case_retro(text,jsonb,uuid)','clinic_finance_doctor_command(text,jsonb,uuid)','clinic_finance_ledger_command(text,jsonb,uuid)',
    'clinic_finance_manual_command(text,jsonb,uuid)','clinic_finance_insurance_review(uuid,boolean,text)'] loop
    execute 'revoke all on function public.'||f||' from public';execute 'grant execute on function public.'||f||' to authenticated';end loop;end$g$;`);
 return db;}
async function as(db,n){await db.exec(`select set_config('request.jwt.claim.sub','${U(900+n)}',false)`);await db.exec('set role authenticated');
 const r=(await db.query('select public.clinic_review_inbox() v')).rows[0].v;await db.exec('reset role');return r;}
const by=(v,s)=>(v.requests||[]).filter(e=>e.source===s),find=(v,id)=>(v.requests||[]).find(e=>e.id===id);
const SRC=['legacy_asset','advance_refund','ec_post','ec_claim_pay','own_case_retro','doctor_contract','journal_correction','manual_batch','pos_settlement','insurance_action'];
(async()=>{
 {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
  for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' '+r.detail);assert.ok(rows.find(r=>r.chk==='999 all checks'));for(const c of ['05','06','07','08','09','10'])assert.ok(rows.some(r=>r.chk.startsWith(c+' ')),'live check '+c+' present');
  assert.equal((await db.query("select to_regprocedure('clinic_finance.review_inbox_before_fin2b()') x")).rows[0].x,null,'live file keeps nothing');await db.close();}
 const db=await fresh();const before=(await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m;
 const old=await as(db,1);
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const fm=await as(db,1);
 const cnt={legacy_asset:2,advance_refund:4,ec_post:1,ec_claim_pay:2,own_case_retro:2,doctor_contract:4,journal_correction:1,manual_batch:2,pos_settlement:2,insurance_action:3};
 for(const [s,n] of Object.entries(cnt))assert.equal(by(fm,s).length,n,'FM '+s);
 assert.equal(+find(fm,U(101)).amount,30000);assert.equal(find(fm,U(101)).approve_blocked,null);assert.match(find(fm,U(102)).approve_blocked,/متسجّل من قبل/);assert.equal(find(fm,U(101)).note_required,true);
 assert.equal(find(fm,U(111)).approve_blocked,null);assert.match(find(fm,U(112)).approve_blocked,/وسيط البطاقات/);assert.equal(+find(fm,U(111)).net,98);
 assert.equal(find(fm,U(131)).approve_blocked,null);assert.match(find(fm,U(132)).approve_blocked,/المقدم المتاح/);assert.match(find(fm,U(133)).approve_blocked,/الوردية اتقفلت/);assert.equal(find(fm,U(134)).approve_blocked,null,'bank: no shift');
 assert.equal(find(fm,U(141)).rows,2);assert.equal(find(fm,U(141)).action,'post_review');
 assert.equal(find(fm,U(151)).approve_blocked,null);assert.match(find(fm,U(152)).approve_blocked,/مراجعة منصة مستنية/);assert.equal(find(fm,U(151)).party,'فيزيتا');
 assert.equal(find(fm,U(171)).approve_blocked,null);assert.match(find(fm,U(172)).approve_blocked,/أقدم من أول الشهر/);assert.equal(find(fm,U(171)).amount,null);
 assert.match(find(fm,U(162)).approve_blocked,/تتداخل/);assert.equal(find(fm,U(163)).approve_blocked,null);assert.equal(find(fm,U(164)).approve_blocked,null);assert.equal(find(fm,U(164)).kind,'revision');
 assert.match(find(fm,U(165)).approve_blocked,/سريان التعديل مضى/);assert.equal(find(fm,U(164)).mine,true,'FM own revision');
 assert.equal(+find(fm,U(191)).amount,300);assert.equal(find(fm,U(191)).entry,'قيد مصروف');assert.equal(find(fm,U(191)).reference,'COR-1');
 assert.ok(!find(fm,U(182))&&!find(fm,U(183)),'correction batches left to the correction');assert.match(find(fm,U(181)).approve_blocked,/الافتتاح العام/);assert.equal(+find(fm,U(184)).amount,120);
 assert.equal(find(fm,U(201)).approve_blocked,null);assert.match(find(fm,U(202)).approve_blocked,/الرصيد الحالي للمطالبة/);assert.equal(find(fm,U(203)).approve_blocked,null,'correction not capped');
 assert.equal(find(fm,U(201)).insurer,'شركة تأمين');
 const added=fm.requests.length-old.requests.length,mineN=fm.requests.filter(e=>SRC.includes(e.source)&&e.mine).length;
 assert.equal(added,23);assert.equal(mineN,1);assert.equal(fm.counts.requests,old.counts.requests+added-mineN);
 // GM: no expenses-claims rows
 const gm=await as(db,2);assert.equal(by(gm,'ec_post').length+by(gm,'ec_claim_pay').length,0,'GM: no ec');assert.equal(by(gm,'insurance_action').length,3);assert.equal(by(gm,'legacy_asset').length,2);
 // owner override: super's own contract / retro are not «mine»
 const sa=await as(db,6);assert.equal(find(sa,U(163)).mine,false,'owner override');assert.equal(find(sa,U(172)).mine,false);
 await db.exec(`delete from clinic_finance.owner_override`);const sa2=await as(db,6);assert.equal(find(sa2,U(163)).mine,true,'no override → mine');
 // accountant / reception / page / supervisor: nothing
 for(const n of [3,4,5,7]){const v=await as(db,n);assert.equal(v.requests.filter(e=>SRC.includes(e.source)).length,0,ROLES[n]+' sees none');}
 // opening approved → legacy assets leave (the RPC refuses every action)
 await db.exec(`update clinic_finance.manual_batches set status='approved' where id='${U(181)}'`);assert.equal(by(await as(db,1),'legacy_asset').length,0);
 await db.exec(RB);
 assert.equal((await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m,before,'rollback exact');
 assert.equal((await db.query("select has_function_privilege('authenticated','public.clinic_review_inbox()','execute') a")).rows[0].a,true);
 await db.close();
 console.log('PASS inbox finance 2b SQL: live file all true on stand-ins, ten sources per RPC gate (FM / GM / super / accountant / reception / page / supervisor), mine + owner override, approve_blocked reasons, opening / correction filters, re-run refused, exact rollback.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
