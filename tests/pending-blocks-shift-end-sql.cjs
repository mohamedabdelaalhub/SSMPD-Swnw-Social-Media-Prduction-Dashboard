// ci:fast
// 20261218270000 item 10 (T4 + T5) — a pending CASH month-end settlement or a pending cash voucher now counts in has_pending_shift,
// so no shift end / handover / main count / custody change can orphan it. PGlite: the REAL original has_pending_shift (20261017013522)
// over stand-in tables shaped like the live ones, the real close_shift gate shape, the live dry-run check block, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
const M=mig('20261218270000'),RB=fs.readFileSync('supabase/rollbacks/20261218270000_pending_blocks_shift_end.rollback.sql','utf8'),OLD=mig('20261017013522');
const L=fs.readFileSync('tests/pending-blocks-shift-end-live-rollback.sql','utf8');
assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('\nbegin;\n')[1].split('\ncommit;')[0],'live rollback block == rollback file');
const line=OLD.split('\n').find(l=>l.startsWith('create function clinic_finance.has_pending_shift('));assert(line,'original has_pending_shift');
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 try{
  await db.exec(`create role authenticated;create role anon;create schema clinic_finance;
   create table public.admins(id uuid primary key,active boolean default true,created_at timestamptz default now());insert into public.admins values('${U(1)}',true,'2026-01-01');
   create table clinic_finance.accounts(code text primary key);insert into clinic_finance.accounts values('1110'),('2100');
   create table clinic_finance.shifts(id uuid primary key,status text default 'open',ended_at timestamptz,opened_at timestamptz default now());
   insert into clinic_finance.shifts values('${U(11)}','open',null,'2026-12-18 08:00'),('${U(12)}','reviewed','2026-12-17 20:00','2026-12-17 08:00');
   create table clinic_finance.requests(shift_id uuid,status text);create table clinic_finance.advance_uses(shift_id uuid,status text);
   create table clinic_finance.doctor_payouts(shift_id uuid,status text);create table clinic_finance.supplier_actions(shift_id uuid,status text);
   create table clinic_finance.business_requests(payload jsonb,status text);
   create table clinic_finance.month_end_parties(key text primary key);insert into clinic_finance.month_end_parties values('vezeeta');
   create table clinic_finance.month_end_settlements(id uuid primary key default gen_random_uuid(),party text,month date,amount numeric,method text,shift_id uuid,reference text,created_by uuid,token uuid,status text default 'pending');
   create table clinic_finance.cash_vouchers(id uuid primary key default gen_random_uuid(),kind text,account text,shift_id uuid,gross numeric,withheld numeric default 0,reference text unique,description text,recipient text,created_by uuid,status text default 'pending');`);
  await db.exec(line);await db.exec('revoke all on function clinic_finance.has_pending_shift(uuid) from public,anon,authenticated');
  // the gate every shift end uses (close_shift / end_shift / peer end / main count / custody)
  await db.exec(`create function clinic_finance.end_shift(p uuid) returns void language plpgsql as $$begin
    if clinic_finance.has_pending_shift(p) then raise exception 'توجد طلبات معلقة على الوردية';end if;update clinic_finance.shifts set ended_at=now() where id=p;end$$;`);
  const def=async()=>(await q(`select p.proname,pg_get_functiondef(p.oid) d,coalesce(p.proacl::text,'') a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='clinic_finance' and p.proname like 'has_pending_shift%' order by 1`)).rows;
  const before=await def();
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const hp=async s=>(await one('select clinic_finance.has_pending_shift($1) v',[s])).v;
  const S=U(11);assert.equal(await hp(S),false);
  // a pending cash voucher blocks the end; approve/reject (status change) frees it
  await q(`insert into clinic_finance.cash_vouchers(kind,account,shift_id,gross,reference,description,recipient,created_by) values('pay','2100',$1,50,'V-1','مصروف','مورد','${U(1)}')`,[S]);
  assert.equal(await hp(S),true);await assert.rejects(()=>q('select clinic_finance.end_shift($1)',[S]),/طلبات معلقة/);
  await q("update clinic_finance.cash_vouchers set status='rejected' where reference='V-1'");assert.equal(await hp(S),false);
  // a pending CASH settlement blocks; bank / wallet do not (they post on no shift)
  await q(`insert into clinic_finance.month_end_settlements(party,month,amount,method,shift_id,reference,created_by,token) values('vezeeta','2026-12-01',100,'bank',$1,'B-1','${U(1)}',gen_random_uuid())`,[S]);
  assert.equal(await hp(S),false,'bank does not block');
  await q(`insert into clinic_finance.month_end_settlements(party,month,amount,method,shift_id,reference,created_by,token) values('vezeeta','2026-12-01',100,'cash',$1,'C-1','${U(1)}',gen_random_uuid())`,[S]);
  assert.equal(await hp(S),true);await q("update clinic_finance.month_end_settlements set status='approved' where reference='C-1'");assert.equal(await hp(S),false);
  // the old kinds still block (saved body still called)
  await q("insert into clinic_finance.requests values($1,'pending')",[S]);assert.equal(await hp(S),true);await q('delete from clinic_finance.requests');
  await q("insert into clinic_finance.business_requests values($1,'pending')",[JSON.stringify({shift_id:S})]);assert.equal(await hp(S),true);await q('delete from clinic_finance.business_requests');
  await q('select clinic_finance.end_shift($1)',[S]);assert.ok((await one('select ended_at from clinic_finance.shifts where id=$1',[S])).ended_at,'ends when nothing waits');
  for(const f of ['clinic_finance.has_pending_shift(uuid)','clinic_finance.has_pending_shift_before_vouchers(uuid)'])
    assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') g",[f])).g,false,f);
  // ---- the LIVE dry-run check block, unchanged, before the apply
  await db.exec(RB);
  const res=await db.exec(L.replace(/\nrollback;\s*$/,'\n'));const out=res[res.length-1].rows;await db.exec('rollback');
  for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);
  assert.deepEqual(out.map(o=>o.step.slice(0,2)),['01','02','03','04','05','06'],JSON.stringify(out));
  assert.equal(+(await one("select count(*) n from clinic_finance.cash_vouchers where reference like 'DRYRUN%'")).n,0);
  // ---- exact rollback
  assert.deepEqual(await def(),before,'rollback restored the exact body and grants');
  await db.exec(M);await db.exec(RB);assert.deepEqual(await def(),before);
  console.log('PASS pending blocks shift end (item 10 T4+T5): pending cash voucher and pending CASH settlement now block every shift end (bank / wallet do not), approve / reject frees it, the old kinds still block through the saved body, no client grant, live check block runs, exact rollback');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
