// ci:fast
// 20261218280000 item 10 (T6 + T8) — «للمراجعة النهاردة» lists pending month-end settlements (FM / GM / super, like settle_review), pending
// cash vouchers and cash-case settlements waiting for the 2nd person (finance 'review', like their RPCs), each with its existing RPC.
// PGlite over stand-ins shaped like the live tables: visibility per role, mine (maker / the case's own cashier), approve_blocked on an
// orphaned cash request, counts, nothing changes for a non-finance caller; the live dry-run check block runs here (real-role path:
// claims + role authenticated); exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261218280000_inbox_stuck_requests.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218280000_inbox_stuck_requests.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-stuck-requests-live-rollback.sql','utf8');
assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('\nbegin;\n')[1].split('\ncommit;')[0],'live rollback block == rollback file');
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 try{
  await db.exec(`create role authenticated;create role anon;create schema clinic_finance;
   create table public.admins(id uuid primary key,user_id uuid,name text,role text,active boolean default true,created_at timestamptz default now());
   insert into public.admins values('${U(1)}','${U(901)}','المدير المالي','financial_manager',true,'2026-01-01'),('${U(2)}','${U(902)}','المحاسب','accountant',true,'2026-01-02'),
     ('${U(3)}','${U(903)}','الاستقبال','reception',true,'2026-01-03'),('${U(4)}','${U(904)}','أمين الخزينة','accountant',true,'2026-01-04');
   create function public.my_admin_id() returns uuid language sql stable as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
   create function public.has_role(p text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
   create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role in ('financial_manager','accountant'))$$;
   create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
     if not clinic_finance.allowed('view') then return jsonb_build_object('visible',false,'requests','[]'::jsonb,'counts',jsonb_build_object('total',0));end if;
     return jsonb_build_object('visible',true,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),'counts',jsonb_build_object('requests',1,'total',3));end$$;
   revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
   create function public.clinic_finance_month_end(text,jsonb) returns jsonb language sql as $$select null::jsonb$$;
   create function public.clinic_finance_cash_voucher_command(text,jsonb,uuid) returns jsonb language sql as $$select null::jsonb$$;
   create function public.clinic_finance_case_settle(text,jsonb,uuid) returns jsonb language sql as $$select null::jsonb$$;
   create table clinic_finance.accounts(code text primary key);insert into clinic_finance.accounts values('2100');
   create table clinic_finance.registers(id uuid primary key,name text);insert into clinic_finance.registers values('${U(21)}','الخزينة الرئيسية'),('${U(22)}','الخزينة الوسيطة');
   create table clinic_finance.shifts(id uuid primary key,register_id uuid,cashier_id uuid,status text,ended_at timestamptz,opened_at timestamptz default now());
   insert into clinic_finance.shifts values('${U(31)}','${U(21)}','${U(4)}','open',null,'2026-12-18 08:00'),('${U(32)}','${U(22)}','${U(4)}','reviewed','2026-12-17 20:00','2026-12-17 08:00');
   create table clinic_finance.month_end_parties(key text primary key,name text,direction text);insert into clinic_finance.month_end_parties values('vezeeta','فيزيتا','payable');
   create table clinic_finance.month_end_settlements(id uuid primary key default gen_random_uuid(),party text,month date,amount numeric,method text,shift_id uuid,reference text,note text,created_by uuid,token uuid default gen_random_uuid(),status text default 'pending',created_at timestamptz default now());
   create table clinic_finance.cash_vouchers(id uuid primary key default gen_random_uuid(),voucher_no bigint generated always as identity,kind text,account text,shift_id uuid,gross numeric,withheld numeric default 0,reference text unique,description text,recipient text,created_by uuid,status text default 'pending',created_at timestamptz default now());
   create table clinic_finance.cash_cases(id uuid primary key default gen_random_uuid(),shift_id uuid,difference numeric,status text,settle_status text,settle_kind text,settle_note text,settle_by uuid,settle_at timestamptz default now());
   insert into clinic_finance.month_end_settlements(party,month,amount,method,shift_id,reference,created_by) values
     ('vezeeta','2026-11-01',700,'cash','${U(31)}','M-open','${U(2)}'),('vezeeta','2026-11-01',300,'cash','${U(32)}','M-orphan','${U(2)}'),('vezeeta','2026-11-01',90,'bank',null,'M-bank','${U(1)}'),
     ('vezeeta','2026-10-01',1,'cash','${U(31)}','M-done','${U(2)}');
   update clinic_finance.month_end_settlements set status='approved' where reference='M-done';
   insert into clinic_finance.cash_vouchers(kind,account,shift_id,gross,withheld,reference,description,recipient,created_by) values
     ('pay','2100','${U(31)}',120,20,'V-open','صيانة','مورد','${U(1)}'),('receive','2100','${U(32)}',50,0,'V-orphan','رد','موظف','${U(2)}');
   insert into clinic_finance.cash_cases(shift_id,difference,status,settle_status,settle_kind,settle_note,settle_by) values
     ('${U(32)}',-80,'decided','pending','shortage_expense','عجز','${U(2)}'),('${U(32)}',40,'decided',null,null,null,null);`);
  const def=async()=>(await q(`select n.nspname,p.proname,pg_get_functiondef(p.oid) d,coalesce(p.proacl::text,'') a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where p.proname in ('clinic_review_inbox','review_inbox_before_stuck') order by 1,2`)).rows;
  const before=await def();
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const inbox=async n=>{await q("select set_config('request.jwt.claim.sub',$1,false)",[U(900+n)]);await db.exec('set role authenticated');
    try{return (await one('select public.clinic_review_inbox() v')).v;}finally{await db.exec('reset role');}};
  const by=(v,src)=>v.requests.filter(e=>e.source===src);
  // FM: all three kinds
  let v=await inbox(1);
  assert.deepEqual(by(v,'month_end_settlement').map(e=>[e.reference,e.mine,!!e.approve_blocked]),[['M-open',false,false],['M-orphan',false,true],['M-bank',true,false]]);
  const vo=by(v,'cash_voucher');assert.deepEqual(vo.map(e=>[e.reference,e.mine,!!e.approve_blocked,+e.amount]),[['V-open',true,false,100],['V-orphan',false,true,50]]);
  assert.equal(vo[0].rpc,'clinic_finance_cash_voucher_command');assert.equal(vo[0].action,'review');assert.equal(vo[0].note_required,true);
  const cs=by(v,'cash_case_settle');assert.equal(cs.length,1,'only the one waiting for the 2nd person');assert.deepEqual([+cs[0].amount,cs[0].mine,cs[0].rpc,cs[0].action,cs[0].kind],[80,false,'clinic_finance_case_settle','review','shortage_expense']);
  assert.equal(by(v,'month_end_settlement')[0].rpc,'clinic_finance_month_end');assert.equal(by(v,'month_end_settlement')[0].action,'settle_review');assert.equal(by(v,'month_end_settlement')[0].party,'فيزيتا');
  assert.equal(by(v,'fin_request').length,1,'previous items kept');
  assert.deepEqual([v.counts.requests,v.counts.total],[1+2+1+1,3+2+1+1],'counts add the not-mine ones');
  // accountant (finance review, not manager): no month-end settlements; his own requests are «mine»
  v=await inbox(2);assert.equal(by(v,'month_end_settlement').length,0);
  assert.deepEqual(by(v,'cash_voucher').map(e=>[e.reference,e.mine]),[['V-open',false],['V-orphan',true]]);assert.equal(by(v,'cash_case_settle')[0].mine,true);
  // the case's own cashier may not review it
  v=await inbox(4);assert.equal(by(v,'cash_case_settle')[0].mine,true);
  // reception: not visible → unchanged
  v=await inbox(3);assert.deepEqual(v,{visible:false,requests:[],counts:{total:0}});
  // nothing pending → identical to the previous body
  await q("update clinic_finance.month_end_settlements set status='rejected'");await q("update clinic_finance.cash_vouchers set status='rejected'");await q("update clinic_finance.cash_cases set settle_status='approved'");
  v=await inbox(1);assert.deepEqual(v,{visible:true,requests:[{source:'fin_request',id:'x',mine:false}],counts:{requests:1,total:3}});
  await q("update clinic_finance.month_end_settlements set status='pending' where reference<>'M-done'");await q("update clinic_finance.cash_vouchers set status='pending'");await q("update clinic_finance.cash_cases set settle_status='pending' where settle_kind is not null");
  // ---- the LIVE dry-run check block, unchanged, before the apply
  await q("select set_config('request.jwt.claim.sub','',false)");
  await db.exec(RB);
  const res=await db.exec(L.replace(/\nrollback;\s*$/,'\n'));const out=res[res.length-1].rows;await db.exec('rollback');
  for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);
  assert.deepEqual(out.map(o=>o.step.slice(0,2)),['01','02','03','04','05'],JSON.stringify(out));
  // ---- exact rollback
  assert.deepEqual(await def(),before,'rollback restored the exact body and grants');
  await db.exec(M);await db.exec(RB);assert.deepEqual(await def(),before);
  console.log('PASS inbox stuck requests (item 10 T6+T8): month-end settlements for FM / GM / super, vouchers and cash-case settlements for finance review, each with its existing RPC, mine for the maker and the case cashier, approve_blocked on orphaned cash requests, counts, reception unchanged, nothing pending → identical, live check block runs (real-role path), exact rollback');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
