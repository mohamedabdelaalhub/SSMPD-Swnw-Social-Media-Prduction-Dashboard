// ci:fast
// 20261220060000 — owner: «خدمات التمريض داخل المركز مش عليها نسب، النسب علي الخدمات المنزلية فقط». PGlite with stand-ins shaped like the live
// tables and the REAL home-nurse share code of 20261205390000 (pick / try / sync / triggers):
// in-centre «ممرض/ة لوحده» nursing gave a share before the fix and gives none after; a home visit (home-visit order on the visit) still gives
// 20%; the reversal is maker-checker (requester cannot approve, page manager refused), refused while a line is in a payout or the nurse was
// paid, reverses exactly what each nurse holds (per person), keeps the home lines, is idempotent, and a later credit note does not re-post;
// the payout guard refuses an in-centre invoice and lets a home one through; the nightly check row goes to 0; the live dry-run file runs here
// as written; anchor guard; rerun refused; rollback exact, refused once approved.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261220060000_nurse_share_home_only.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261220060000_nurse_share_home_only.rollback.sql','utf8');
const L=fs.readFileSync('tests/nurse-share-home-only-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/\nrollback;\s*$/.test(L));
const HUN=fs.readFileSync('supabase/migrations/20261205390000_home_unit_nurse_fee.sql','utf8');
const REAL=HUN.slice(HUN.indexOf('create table clinic_reception.home_unit_nurse('),HUN.indexOf('-- (B) template start date'));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const WS=U(500),PU=U(510),PA=U(511),PB=U(512),SN=U(520),SH=U(521),SX=U(522);
const STANDINS=`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_reception;create schema auth;create schema cron;
create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid unique,email text,name text,role text,active boolean default true,created_at timestamptz default now());
create table public.admin_extra_roles(admin_id uuid,role text);
insert into auth.users(id) values('${U(901)}'),('${U(902)}'),('${U(903)}'),('${U(904)}'),('${U(905)}');
insert into public.admins(id,user_id,name,role) values('${U(1)}','${U(901)}','acc','accountant'),('${U(2)}','${U(902)}','fm','financial_manager'),('${U(3)}','${U(903)}','pm','page_manager'),
 ('${U(4)}','${U(904)}','nurse a','nursing'),('${U(5)}','${U(905)}','nurse b','nursing');
create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),(nullif(current_setting('request.jwt.claims',true),'')::jsonb)->>'sub'),'')::uuid$$;
create function clinic_finance.allowed(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id()
 and role in ('super_admin','general_manager','financial_manager','accountant') and (p<>'review' or role<>'accountant'))$$;
create function clinic_finance.require_access(p text) returns uuid language plpgsql stable security definer as $$begin
 if not clinic_finance.allowed(p) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode='42501';end if;return public.my_admin_id();end$$;
create table clinic_finance.doctor_payouts(id uuid primary key default gen_random_uuid(),status text not null default 'pending');
create table clinic_reception.workspaces(id uuid primary key,mode text not null default 'live');
create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),order_id uuid,amount numeric,credit_amount numeric default 0,created_at timestamptz default now());
create table clinic_finance.desk_payout_rx(payout_id uuid not null references clinic_finance.doctor_payouts(id),rx_invoice_id uuid not null references clinic_reception.invoices(id),doctor_key text not null,
 fee numeric(14,2) not null check(fee>0),created_at timestamptz not null default now(),primary key(payout_id,rx_invoice_id));
create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,rate numeric,fee_kind text);
create function clinic_finance.doctor_contract_for_service(k text,code text,nm text,dep text,d date) returns setof clinic_finance.doctor_contracts language sql stable as $$
 select gen_random_uuid(),k,20::numeric,'percent'::text$$;
create table clinic_finance.paid_out(doctor_key text primary key,amount numeric);
create table clinic_reception.providers(id uuid primary key,workspace_id uuid,doctor_key text,admin_id uuid,name text);
create function public.is_supervisor() returns boolean language sql stable as $$select false$$;
create function public.clinic_review_inbox() returns jsonb language sql stable security definer as $$select jsonb_build_object('visible',clinic_finance.allowed('view'),'requests','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0))$$;
grant execute on function public.clinic_review_inbox() to authenticated;
create table clinic_reception.services(id uuid primary key,workspace_id uuid,name text,code text,department text,nursing boolean default false,is_home boolean not null default false);
create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),performer_mode text,nurse_admin_id uuid);
create table clinic_reception.appointment_extras(appointment_id uuid primary key,home boolean default false);
create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),appointment_id uuid);
create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,provider_id uuid,status text default 'open',performed_by uuid,
 net_revenue numeric,snapshot jsonb default '{}',completed_at timestamptz,doctor_fee numeric default 0,created_at timestamptz default now());
create table clinic_reception.claims(invoice_id uuid,contractual numeric);
create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,source text not null,source_id uuid not null,description text not null,
 dimensions jsonb not null default '{}',actor_id uuid not null,created_at timestamptz not null default now(),unique(workspace_id,source,source_id));
create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric(14,2) default 0,credit numeric(14,2) default 0);
create table clinic_reception.audit(id bigint generated always as identity,workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb,created_at timestamptz default now());
create function clinic_reception.post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns uuid
 language plpgsql security definer as $$declare v uuid;begin
 if p_amount is null or p_amount<=0 then raise exception 'مبلغ غير صالح';end if;
 insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id) values(p_workspace,p_source,p_id,p_description,p_dimensions,coalesce(public.my_admin_id(),'${U(2)}')) returning id into v;
 insert into clinic_reception.journal_lines values(v,p_debit,p_amount,0),(v,p_credit,0,p_amount);return v;end$$;
create function clinic_reception.home_nurse_provider(p_ws uuid,p_nurse uuid,out provider_id uuid,out nurse_key text) language sql stable as $$
 select p.id,p.doctor_key from clinic_reception.providers p where p.workspace_id=p_ws and p.admin_id=p_nurse$$;
create function clinic_finance.doctor_balance(p_key text) returns numeric language sql stable security definer as $$
 select coalesce((select sum(l.credit-l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id and l.account='2120'
   join clinic_reception.providers p on p.id=nullif(j.dimensions->>'provider_id','')::uuid and p.doctor_key=p_key),0)-coalesce((select amount from clinic_finance.paid_out where doctor_key=p_key),0)$$;
insert into clinic_reception.workspaces values('${WS}','live');
insert into clinic_reception.providers values('${PU}','${WS}',null,null,'unit'),('${PA}','${WS}','EMP-A','${U(4)}','ممرضة أ'),('${PB}','${WS}','EMP-B','${U(5)}','ممرض ب');
insert into clinic_reception.services values('${SN}','${WS}','قياس سكر عشوائي','N1','تمريض',true,false),('${SH}','${WS}','خدمة تمريض منزلي - رسوم الزيارة','H1','تمريض',false,true),
 ('${SX}','${WS}','حقنة عضل','N2','تمريض',true,false);
revoke all on schema clinic_finance from public,authenticated;revoke all on schema clinic_reception from public,authenticated;`;
const SAFE_CRON=`create function cron.schedule(a text,b text,c text) returns bigint language sql as $$select 1::bigint$$;create function cron.unschedule(a text) returns boolean language sql as $$select true$$;`;
async function fresh(patchPick){const db=new PGlite();await db.exec(STANDINS+SAFE_CRON);let real=REAL;if(patchPick)real=patchPick(real);await db.exec(real);return db;}
let seq=0;
// a completed nurse_alone order on a visit (home: the visit also carries the home-visit fee order); returns {order, invoice}
async function visit(db,{home,nurse,net=50,service=SN,status='completed'}){
  const ap=(await db.query(`insert into clinic_reception.appointments(performer_mode,nurse_admin_id) values('nurse_alone',$1) returning id`,[nurse])).rows[0].id;
  const v=(await db.query(`insert into clinic_reception.visits(appointment_id) values($1) returning id`,[ap])).rows[0].id;
  if(home)await db.query(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,status,net_revenue,snapshot) values('${WS}',$1,'${SH}','${PU}','completed',150,'{"name":"خدمة تمريض منزلي - رسوم الزيارة"}')`,[v]);
  const o=(await db.query(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,net_revenue,snapshot) values('${WS}',$1,$2,'${PU}',$3,'{"name":"x","code":"N"}') returning id`,[v,service,net])).rows[0].id;
  const i=(await db.query(`insert into clinic_reception.invoices(order_id,amount,created_at) values($1,$2,now()+make_interval(secs=>${++seq})) returning id`,[o,net])).rows[0].id;
  if(status==='completed')await db.query(`update clinic_reception.orders set status='completed',completed_at=now() where id=$1`,[o]);
  return {order:o,invoice:i,visit:v};
}
const held=async(db,o)=>Number((await db.query(`select coalesce(sum(l.credit-l.debit),0) h from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id and l.account='2120' where j.dimensions->>'order_id'=$1`,[o])).rows[0].h);
async function inbox(db,n){await db.exec(`set request.jwt.claim.sub='${U(900+n)}';set role authenticated`);
  try{const r=(await db.query(`select public.clinic_review_inbox() v`)).rows[0].v;return {r,it:(r.requests||[]).find(e=>e.source==='nurse_share_fix')||null};}finally{await db.exec('reset role;reset request.jwt.claim.sub');}}
async function as(db,n,action,note){await db.exec(`set request.jwt.claim.sub='${U(900+n)}';set role authenticated`);
  try{return (await db.query(`select public.clinic_finance_nurse_share_fix($1::text,jsonb_build_object('note',$2::text)) v`,[action,note||null])).rows[0].v;}finally{await db.exec('reset role;reset request.jwt.claim.sub');}}
const q1=async(db,s,a)=>(await db.query(s,a||[])).rows[0];
(async()=>{
  const db=await fresh();
  await db.exec(`set request.jwt.claim.sub='${U(902)}'`);
  // before the fix: in-centre nursing got a share (the bug), a home visit too
  const inA=await visit(db,{home:false,nurse:U(4),net:50});assert.equal(await held(db,inA.order),10,'bug reproduced: in-centre share 20% of 50');
  const inA2=await visit(db,{home:false,nurse:U(4),net:100});assert.equal(await held(db,inA2.order),20);
  const hmA=await visit(db,{home:true,nurse:U(4),net:100});assert.equal(await held(db,hmA.order),20,'home share 20%');
  // the one-time November posting on an in-centre order (nurse B)
  const inB=await visit(db,{home:false,nurse:U(5),net:50,service:SX,status:'open'});
  await db.query(`select clinic_reception.post('${WS}','home_nurse_retro',$1::uuid,'retro','5111','2120',10,jsonb_build_object('provider_id','${PB}','order_id',$1::text))`,[inB.order]);
  await db.exec(`reset request.jwt.claim.sub`);
  const pick0=(await q1(db,`select md5(pg_get_functiondef('clinic_reception.home_unit_nurse_pick(uuid)'::regprocedure)) m`)).m;
  await db.exec(M);
  // the live dry-run file, as written (self-consistent on this data), then on with the behaviour checks
  {const d2=await fresh();await d2.exec(`set request.jwt.claim.sub='${U(902)}'`);
   await visit(d2,{home:false,nurse:U(4),net:50});await visit(d2,{home:true,nurse:U(4),net:100});await d2.exec('reset request.jwt.claim.sub');
   const res=await d2.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
   for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' — '+r.detail);assert.equal(rows.length,14);
   console.log('live file in PGlite: '+rows.length+' checks ok — '+rows.find(r=>r.chk.startsWith('01')).detail);}
  // after the fix: a new in-centre nurse_alone order gives no share; a home visit still gives 20%
  await db.exec(`set request.jwt.claim.sub='${U(902)}'`);
  const inNew=await visit(db,{home:false,nurse:U(4),net:80});assert.equal(await held(db,inNew.order),0,'in-centre → no share');
  assert.equal((await q1(db,`select why from clinic_reception.home_unit_nurse_pick($1)`,[inNew.order])).why,'skip');
  const hmNew=await visit(db,{home:true,nurse:U(5),net:200});assert.equal(await held(db,hmNew.order),40,'home → 20%');
  await db.exec(`reset request.jwt.claim.sub`);
  // payout guard
  const pay=(await q1(db,`insert into clinic_finance.doctor_payouts default values returning id`)).id;
  await assert.rejects(db.query(`insert into clinic_finance.desk_payout_rx values($1,$2,'EMP-A',10)`,[pay,inA.invoice]),/داخل المركز/);await db.exec('rollback').catch(()=>{});
  await db.query(`insert into clinic_finance.desk_payout_rx values($1,$2,'EMP-A',20)`,[pay,hmA.invoice]);
  // plan
  const plan=await as(db,1,'plan');
  assert.deepEqual(plan.per_nurse.map(x=>[x.nurse_key,x.lines,Number(x.amount)]),[['EMP-A',2,30],['EMP-B',1,10]],'per nurse');
  assert.equal(plan.home_kept.lines,2);assert.equal(Number(plan.home_kept.amount),60);
  await assert.rejects(as(db,3,'plan'),/صلاحية/);await assert.rejects(as(db,3,'request'),/صلاحية/);
  // maker-checker
  assert.equal((await inbox(db,2)).it,null,'nothing queued → no orange-button row');
  const rq=await as(db,1,'request');assert.equal(rq.queued,3);assert.equal(Number(rq.amount),40);
  // the orange button: the checker sees ONE row (per nurse, owner's rule), counted; the requester sees it as «mine», not counted; page manager nothing
  {const c=await inbox(db,2);assert.ok(c.it,'checker sees the row');assert.equal(c.it.lines,3);assert.equal(Number(c.it.amount),40);assert.equal(c.it.mine,false);
   assert.equal(c.it.approve_blocked,null);assert.match(c.it.reason,/النسب علي الخدمات المنزلية فقط/);assert.equal(c.it.by,'acc');assert.equal(c.r.counts.total,1);
   assert.deepEqual(c.it.nurses.map(x=>[x.nurse,x.nurse_key,x.lines,Number(x.amount)]),[['ممرضة أ','EMP-A',2,30],['ممرض ب','EMP-B',1,10]]);
   const m=await inbox(db,1);assert.equal(m.it,null,'accountant has no review → no row');
   await db.exec(`update public.admins set role='financial_manager' where id='${U(1)}'`);
   const m2=await inbox(db,1);assert.equal(m2.it.mine,true);assert.equal(m2.r.counts.total,0,'mine is not counted');
   await db.exec(`update public.admins set role='accountant' where id='${U(1)}'`);
   assert.equal((await inbox(db,3)).it,null,'page manager: nothing');}
  await assert.rejects(as(db,1,'approve'),/صلاحية/,'accountant has no review');
  await db.exec(`update public.admins set role='financial_manager' where id='${U(1)}'`);
  await assert.rejects(as(db,1,'approve'),/غير اللي طلب/,'the requester cannot approve');
  await db.exec(`update public.admins set role='accountant' where id='${U(1)}'`);
  // refused while an in-centre line sits in a payout (inserted before the guard existed)
  await db.exec(`alter table clinic_finance.desk_payout_rx disable trigger desk_payout_rx_nurse_guard`);
  await db.query(`insert into clinic_finance.desk_payout_rx values($1,$2,'EMP-A',10)`,[pay,inA.invoice]);
  await db.exec(`alter table clinic_finance.desk_payout_rx enable trigger desk_payout_rx_nurse_guard`);
  await assert.rejects(as(db,2,'approve'),/طلب صرف \(EMP-A\)/);
  assert.match((await inbox(db,2)).it.approve_blocked,/طلب صرف \(EMP-A\)/,'the row says why approval is blocked');
  await db.query(`update clinic_finance.doctor_payouts set status='rejected' where id=$1`,[pay]);
  // refused when the nurse was paid through the accounting screen (balance below the reversal)
  await db.exec(`insert into clinic_finance.paid_out values('EMP-B',55)`);
  await assert.rejects(as(db,2,'approve'),/رصيد الممرض\/ة أقل.*EMP-B/);
  await db.exec(`delete from clinic_finance.paid_out`);
  // approve
  const ap=await as(db,2,'approve','راجعت الكشف');assert.equal((await inbox(db,2)).it,null,'row gone after approval');
  assert.equal(Number((await q1(db,`select count(*) n from clinic_reception.nurse_share_fix where review_note='راجعت الكشف'`)).n),3);assert.equal(ap.reversed,3);assert.equal(Number(ap.amount),40);
  for(const [o,h] of [[inA.order,0],[inA2.order,0],[inB.order,0],[hmA.order,20],[hmNew.order,40]])assert.equal(await held(db,o),h,'held after');
  const ent=(await db.query(`select l.account,sum(l.debit) d,sum(l.credit) c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.dimensions ? 'in_centre_reversal' group by 1 order by 1`)).rows.map(r=>[r.account,Number(r.d),Number(r.c)]);
  assert.deepEqual(ent,[['2120',40,0],['5111',0,40]],'Dr 2120 / Cr 5111');
  assert.match((await q1(db,`select description d from clinic_reception.journal where dimensions ? 'in_centre_reversal' limit 1`)).d,/النسب علي الخدمات المنزلية فقط/);
  assert.equal(Number((await q1(db,`select count(*) n from clinic_reception.audit where action='nurse_share_incentre_reversal'`)).n),3);
  assert.equal((await q1(db,`select lines from clinic_finance.nurse_share_checks`)).lines,0,'check row 0');
  // idempotent; a later credit note on a reversed order does not re-post
  assert.equal((await as(db,1,'request')).queued,0);assert.equal((await as(db,2,'approve')).reversed,0);
  await db.query(`update clinic_reception.invoices set credit_amount=5 where id=$1`,[inA.invoice]);assert.equal(await held(db,inA.order),0,'no re-post');
  // the guard lets the in-centre invoice through now that nothing is held
  const pay2=(await q1(db,`insert into clinic_finance.doctor_payouts default values returning id`)).id;
  await assert.rejects(db.query(`insert into clinic_finance.desk_payout_rx values($1,$2,'EMP-A',10)`,[pay2,inNew.invoice]).then(()=>{throw new Error('ok-no-share');}),/ok-no-share/);
  const chk=await as(db,1,'check');assert.equal(chk.checks.length,1);
  // rerun refused; rollback refused once approved
  await assert.rejects(db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  await assert.rejects(db.exec(RB),/الرجوع ممنوع/);await db.exec('rollback');
  console.log('behaviour: ok');
  // exact rollback
  // reject path (fresh db): the row goes, nothing posted, the note kept
  {const d5=await fresh();await d5.exec(`set request.jwt.claim.sub='${U(902)}'`);const o=await visit(d5,{home:false,nurse:U(4),net:50});await d5.exec('reset request.jwt.claim.sub');
   await d5.exec(M);await as(d5,1,'request');const rj=await as(d5,2,'reject','مش دلوقتي');assert.equal(rj.rejected,1);
   assert.equal((await inbox(d5,2)).it,null);assert.equal(await held(d5,o.order),10);
   assert.equal((await q1(d5,`select review_note from clinic_reception.nurse_share_fix`)).review_note,'مش دلوقتي');console.log('reject path: ok');}
  {const d3=await fresh();const ib0=(await q1(d3,`select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m`)).m;await d3.exec(M);await d3.exec(RB);
   assert.equal((await q1(d3,`select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m`)).m,ib0,'inbox restored');
   assert.equal(Number((await q1(d3,`select count(*) n from information_schema.role_routine_grants where routine_name='clinic_review_inbox' and grantee='authenticated'`)).n)>0,true);
   assert.equal((await q1(d3,`select md5(pg_get_functiondef('clinic_reception.home_unit_nurse_pick(uuid)'::regprocedure)) m`)).m,pick0);
   assert.equal((await q1(d3,`select to_regclass('clinic_reception.nurse_share_fix') x`)).x,null);
   assert.equal(Number((await q1(d3,`select count(*) n from pg_trigger where tgname='desk_payout_rx_nurse_guard'`)).n),0);console.log('rollback exact: ok');}
  // anchor guard
  {const d4=await fresh(r=>r.replace("if ap.performer_mode is distinct from 'nurse_alone' then why := 'skip'; return; end if;","if ap.performer_mode is distinct from 'nurse_alone' then why := 'skip';  return; end if;"));
   await assert.rejects(d4.exec(M),/نقطة الربط/);await d4.exec('rollback');assert.equal((await q1(d4,`select to_regclass('clinic_reception.nurse_share_fix') x`)).x,null);console.log('anchor guard: ok');}
  console.log('nurse-share-home-only-sql: PASS');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
