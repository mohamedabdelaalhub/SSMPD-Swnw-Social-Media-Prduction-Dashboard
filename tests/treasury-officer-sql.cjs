// ci:fast
// «مسئول الخزنة» (20270103306000, PGlite, real roles through request.jwt claims): the REAL migration and rollback over the REAL old bodies
// of public.clinic_finance_review_shift / require_access / lock_day / shift_cash (20261017003349) and public.clinic_finance_arrival_void_review
// + clinic_reception.arrival_voids (20261218473000), a review-inbox base, the live shape of admin_extra_roles_role_check, and branches.
//   - the whole live dry-run file (tests/treasury-officer-live-rollback.sql) runs green on a live-shaped fixture and leaves nothing behind;
//   - matrix: without the key an accountant is refused everywhere; with it she reviews another cashier's submitted COLLECTION shift
//     (audit 'by' treasury_officer) but not her own, the main treasury's, the intermediate drawer's, a platform custody's, another
//     branch's, a not-submitted one, or with a short note; «راجعت» on another employee's done return, never hers; approve / reject stay
//     refused; the per-cashier read works; the inbox adds exactly her rows (deduped, counts); another accountant without the key sees
//     nothing new; the FM keeps the old body and the old inbox exactly; the key is refused as a base role by nobody (extra role only);
//   - apply twice refused; rollback exact (every saved body, ACL and the constraint back, the key removed), re-apply works.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');
const MIG=fs.readFileSync('supabase/migrations/20270103306000_treasury_officer.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20270103306000_treasury_officer.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/treasury-officer-live-rollback.sql','utf8');
assert.equal(LIVE.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('-- >>> body (copied verbatim into tests/treasury-officer-live-rollback.sql) >>>\n')[1].split('\n-- <<< body <<<')[0],'live dry-run body == migration body');
assert.equal(LIVE.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],'live dry-run rollback == rollback file');
const cut=(src,start)=>{const i=src.indexOf(start);assert(i>=0,start);return src.slice(i,src.indexOf('$$;',i)+3);};
const cc=fs.readFileSync('supabase/migrations/20261017003349_clinic_cash_control.sql','utf8');
const OLD=[cut(cc,'create or replace function clinic_finance.require_access'),cut(cc,'create or replace function clinic_finance.lock_day'),cut(cc,'create or replace function clinic_finance.shift_cash'),cut(cc,'create or replace function public.clinic_finance_review_shift')].join('\n');
const av=fs.readFileSync('supabase/migrations/20261218473000_arrival_void.sql','utf8');
const AVT=av.slice(av.indexOf('create table clinic_reception.arrival_voids('),av.indexOf(';',av.indexOf('create index arrival_voids_shift'))+1);
const AVR=cut(av,'create function public.clinic_finance_arrival_void_review');
const ROLES=['page_manager','designer','approver','general_manager','super_admin','reception','accountant','financial_manager','comments_replier'];
const BASE=`create role authenticated;create role anon;create schema auth;create schema clinic_finance;create schema clinic_reception;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table public.admins(id uuid primary key,user_id uuid,name text,email text,role text not null,active boolean not null default true);
  create table public.admin_extra_roles(admin_id uuid not null references public.admins(id) on delete cascade,role text not null,added_at timestamptz not null default now(),added_by uuid,primary key(admin_id,role));
  alter table public.admin_extra_roles add constraint admin_extra_roles_role_check check (role = any (array[${ROLES.map(r=>`'${r}'`).join(',')}]::text[]));
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=auth.uid() and active$$;
  create function public.has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins a where a.user_id=auth.uid() and a.active and (a.role=r or exists(select 1 from public.admin_extra_roles e where e.admin_id=a.id and e.role=r)))$$;
  create function clinic_finance.allowed(p_action text) returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager') or (p_action<>'review' and (public.has_role('accountant') or public.has_role('financial_manager'))) or (p_action='review' and public.has_role('financial_manager'))$$;
  create table clinic_finance.periods(closed_through date);
  create table clinic_finance.registers(id uuid primary key default gen_random_uuid(),name text not null unique,petty_limit numeric(14,2) not null default 0,treasury_kind text not null default 'unconfigured' check(treasury_kind in ('unconfigured','main','collection')),assigned_to uuid,account_code text);
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(),register_id uuid not null references clinic_finance.registers(id),cashier_id uuid not null references public.admins(id),token uuid not null default gen_random_uuid(),opened_at timestamptz not null default now(),closed_at timestamptz,status text not null default 'open' check(status in ('open','submitted','reviewed')),opening_book numeric(14,2) not null default 0,counted numeric(14,2),denominations jsonb,note text not null default '',review_note text,reviewed_by uuid references public.admins(id),reviewed_at timestamptz,ended_at timestamptz,end_counted numeric(14,2),branch_id uuid,is_main boolean not null default false);
  create unique index fin_register_active on clinic_finance.shifts(register_id) where status<>'reviewed';
  create unique index fin_cashier_active on clinic_finance.shifts(cashier_id) where status<>'reviewed';
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,shift_id uuid,created_by uuid);
  create table clinic_finance.lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
  create table clinic_finance.audit(id bigint generated always as identity primary key,actor uuid not null references public.admins(id),action text not null,entity_id uuid,detail jsonb not null default '{}',created_at timestamptz not null default now());
  create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id),alert_amount numeric not null default 10000,reviewer_ids uuid[] not null default '{}',active boolean not null default true);
  create table clinic_finance.platform_custody(register_id uuid primary key references clinic_finance.registers(id));
  create table public.admin_branches(admin_id uuid,branch_id uuid);
  create function public.default_branch_id() returns uuid language sql stable as $$select '00000000-0000-0000-0000-0000000000b1'::uuid$$;
  create function clinic_finance.visible_branches() returns uuid[] language sql stable security definer as $$select case when public.my_admin_id() is null then null when exists(select 1 from public.admin_branches where admin_id=public.my_admin_id()) then array(select branch_id from public.admin_branches where admin_id=public.my_admin_id()) else null end$$;
  create function clinic_finance.in_branches(p_branch uuid,p_vis uuid[]) returns boolean language sql stable as $$select p_vis is null or coalesce(p_branch,public.default_branch_id())=any(p_vis)$$;
  alter table clinic_finance.registers add column if not exists created_by uuid,add column if not exists parent_register_id uuid,add column if not exists branch_id uuid;
  alter table clinic_finance.entries add column created_at timestamptz default now(); create table clinic_reception.journal(id uuid,created_at timestamptz default now()); create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric,credit numeric);
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz); create table clinic_finance.accounts(code text primary key,name text,kind text); create table clinic_finance.account_config(code text,is_system boolean,is_postable boolean);
  create table public.inventory_branches(id uuid primary key,name text); create table public.admin_active_branch(admin_id uuid primary key,branch_id uuid);
  ${OLD}
  revoke all on function public.clinic_finance_review_shift(uuid,text) from public,anon;grant execute on function public.clinic_finance_review_shift(uuid,text) to authenticated;
  create table clinic_reception.workspaces(id uuid primary key,name text,mode text,branch_id uuid,created_at timestamptz default now());
  create table clinic_reception.members(workspace_id uuid,admin_id uuid,capabilities text[],primary key(workspace_id,admin_id)); create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid,active boolean default true); create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,active boolean default true);
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),workspace_id uuid,file_no text,name text,phone text,created_by uuid);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz,ends_at timestamptz,status text,source text,created_by uuid);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,patient_id uuid not null,opened_at timestamptz not null default now(),appointment_id uuid,status text,opened_by uuid);
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),workspace_id uuid,cashier_id uuid,status text default 'open',opened_at timestamptz default now(),finance_shift_id uuid);
  create function public.clinic_booking_shift(a text,p jsonb,t uuid) returns uuid language plpgsql security definer as $f$declare i uuid;begin insert into clinic_finance.shifts(register_id,cashier_id,opening_book) values((p->>'register_id')::uuid,public.my_admin_id(),0) returning id into i;return i;end$f$;
  create function clinic_reception.sync_native_links(w uuid) returns void language sql as $f$insert into clinic_reception.shifts(workspace_id,cashier_id,finance_shift_id) select w,s.cashier_id,s.id from clinic_finance.shifts s where s.status='open' and not exists(select 1 from clinic_reception.shifts r where r.finance_shift_id=s.id)$f$;
  create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),created_by uuid,method text,created_at timestamptz default now());
  create table clinic_reception.audit(id bigserial,workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb);
  ${AVT}
  ${AVR}
  revoke all on function public.clinic_finance_arrival_void_review(text,jsonb,uuid) from public,anon;grant execute on function public.clinic_finance_arrival_void_review(text,jsonb,uuid) to authenticated;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $f$
  declare me uuid:=public.my_admin_id();sh jsonb;n int;begin
   if me is null then raise exception 'سجل الدخول' using errcode='42501';end if;
   if not clinic_finance.allowed('view') then return jsonb_build_object('visible',false,'requests','[]'::jsonb,'shifts','[]'::jsonb,'handovers','[]'::jsonb,'open_shifts','[]'::jsonb,'counts',jsonb_build_object('total',0));end if;
   select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'mine',s.cashier_id=me,'rpc','clinic_finance_review_shift','target_id',s.id)),'[]'::jsonb) into sh from clinic_finance.shifts s where s.status='submitted' and clinic_finance.allowed('review');
   n:=jsonb_array_length(sh);
   return jsonb_build_object('visible',true,'can_review',clinic_finance.allowed('review'),'treasury',null,'shifts',sh,'open_shifts','[]'::jsonb,'handovers','[]'::jsonb,'requests','[]'::jsonb,'counts',jsonb_build_object('shifts',n,'handovers',0,'requests',0,'total',n));end$f$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
  -- live: writes on registers / shifts are audited with the JWT user as the (NOT NULL) actor
  create function clinic_finance.audit_write() returns trigger language plpgsql security definer as $f$begin insert into clinic_finance.audit(actor,action,entity_id) values(public.my_admin_id(),tg_table_name||'_'||lower(tg_op),new.id);return new;end$f$;
  create trigger zz_audit after insert or update on clinic_finance.registers for each row execute function clinic_finance.audit_write();
  create trigger zz_audit after insert or update on clinic_finance.shifts for each row execute function clinic_finance.audit_write();
  -- live clinic_finance.shift_auto_review (20261218150000): a collection shift submitted at count 0 with no lines is closed by itself and audited with
  -- actor = the last receiver — NULL for a never-collected shift → the NOT NULL actor refuses the whole update (fixed separately in #1628)
  create function clinic_finance.auto_review_stub() returns trigger language plpgsql security definer as $f$begin
   if new.status='submitted' and old.status is distinct from 'submitted' and coalesce(new.ended_at,new.closed_at) is not null and not new.is_main
      and exists(select 1 from clinic_finance.registers r where r.id=new.register_id and r.treasury_kind='collection') and coalesce(new.end_counted,new.counted,0)=0 then
     update clinic_finance.shifts set status='reviewed' where id=new.id;
     insert into clinic_finance.audit(actor,action,entity_id) values(null,'shift_reviewed',new.id);
   end if;return null;end$f$;
  create trigger zz_shift_auto_review after update of status on clinic_finance.shifts for each row execute function clinic_finance.auto_review_stub();`;
// The guards the server has on drawers and shifts, as they are in the migrations (the last text of each, with the later anchor patches), and the accounting permission by person.
// The live file runs under all of them: a main safe opens only for its signed-in custodian, a drawer follows the main of its branch, one open shift, a count of a safe opens a case, …
const DIR='supabase/migrations/',mig=v=>fs.readFileSync(DIR+fs.readdirSync(DIR).find(f=>f.startsWith(v)),'utf8');
function real(v,name){const s=mig(v),i=s.search(new RegExp('create (or replace )?function '+name.replace('.','\\.')+' *\\('));assert(i>=0,name+' in '+v);const tag=s.slice(i).match(/\bas\s+(\$[a-z_]*\$)/i)[1],a=s.indexOf(tag,i)+tag.length,b=s.indexOf(tag,a);return s.slice(i,s.indexOf(';',b)+1).replace(/^create (or replace )?function/,'create or replace function')+'\n';}
let GUARD=real('20261018205000','clinic_finance.register_guard'),hits=0;
for(const m of mig('20261019001000').matchAll(/\$old\$([\s\S]*?)\$old\$,\$new\$([\s\S]*?)\$new\$/g))if(GUARD.includes(m[1])){GUARD=GUARD.replace(m[1],()=>m[2]);hits++;}
{const m=mig('20261210130000').match(/'clinic_finance\.register_guard\(\)',\s*'((?:[^']|'')*)',\s*'((?:[^']|'')*)'\s*\|\| E'((?:[^']|'')*)', 1\)/),u=x=>x.replace(/''/g,"'");assert(GUARD.includes(u(m[1])));GUARD=GUARD.replace(u(m[1]),()=>u(m[2])+u(m[3]).replace(/\\n/g,'\n'));}
assert.equal(hits,4,'every later patch of register_guard is applied');
const trig=(v,name)=>{const m=mig(v).match(new RegExp('create trigger '+name+'\\s[^;]*?on clinic_finance\\.(?:shifts|registers)\\b[^;]*;'));assert(m,name);return m[0]+'\n';};
const GUARDS=`set check_function_bodies=off;drop trigger zz_shift_auto_review on clinic_finance.shifts;drop index clinic_finance.fin_register_active;drop index clinic_finance.fin_cashier_active;
  alter table clinic_finance.registers disable trigger zz_audit;update clinic_finance.registers set branch_id='00000000-0000-0000-0000-0000000000b1' where treasury_kind='main';alter table clinic_finance.registers enable trigger zz_audit;
  alter table clinic_finance.registers add column operation_mode text,add column responsible_role text,add column revision int default 0;alter table clinic_finance.account_config add column if not exists active boolean default true,add column if not exists archived boolean default false;
  alter table clinic_finance.shifts add column if not exists note text,add column if not exists close_event_no bigint;alter table clinic_finance.entries add column if not exists event_no bigserial;
  create table clinic_finance.cash_accounts(code text primary key);create table clinic_finance.cash_cases(id uuid default gen_random_uuid(),shift_id uuid unique,difference numeric);
  create table clinic_finance.peer_handovers(from_shift uuid,to_shift uuid,status text,end_of_shift boolean,decided_by uuid,decided_at timestamptz);create table clinic_finance.treasury_transfers(from_shift uuid,status text,reviewed_by uuid,reviewed_at timestamptz);
  create table clinic_reception.pre_service_holds(holder_id uuid,amount numeric,status text);create table clinic_finance.uncounted_closes(shift_id uuid,settled_at timestamptz);
  create table public.admin_module_permissions(admin_id uuid,module_key text,can_view boolean,can_create boolean,can_update boolean,can_delete boolean,primary key(admin_id,module_key));
  create function public.finance_module_allowed(m text,a text) returns boolean language sql stable security definer as $f$select exists(select 1 from public.admin_module_permissions p where p.admin_id=public.my_admin_id() and p.module_key=m and case a when 'view' then p.can_view when 'create' then p.can_create else p.can_update end)$f$;
  create function clinic_finance.intermediate_pending(p uuid) returns numeric language sql as $f$select 0::numeric$f$;
  create unique index treasury_one_main on clinic_finance.registers(branch_id) where treasury_kind='main';create unique index treasury_unique_account on clinic_finance.registers(account_code) where account_code is not null;
  create unique index fin_register_active on clinic_finance.shifts(register_id) where status<>'reviewed' and not is_main;create unique index fin_cashier_collection_active on clinic_finance.shifts(cashier_id) where status<>'reviewed' and not is_main;create unique index fin_cashier_main_open on clinic_finance.shifts(cashier_id) where status='open' and is_main;
  ${[['20261017003349','clinic_finance.allowed'],['20261018205000','clinic_finance.is_cash_account'],['20261018205000','clinic_finance.treasury_balance'],['20261019001000','clinic_finance.main_custodian'],['20261019001000','clinic_finance.shift_assignment_guard'],['20261118160000','clinic_finance.peer_pending_guard'],['20261123100000','clinic_finance.shift_single_active_message'],
    ['20261214180000','clinic_reception.pre_service_shift_guard'],['20261218010000','clinic_finance.shift_opening_zero'],['20261218150000','clinic_finance.shift_auto_review'],['20261218150000','clinic_finance.shift_auto_review_submit'],['20261206620000','clinic_finance.intermediate_register_of'],['20261218210000','clinic_finance.intermediate_end_guard'],
    ['20261223170000','clinic_finance.uncounted_review_guard'],['20261223236000','clinic_finance.carries_cash'],['20261223236000','clinic_finance.safe_close_align'],['20261223236000','clinic_finance.safe_close_case'],['20261224420000','clinic_finance.safe_same_old_count'],['20261210130000','clinic_finance.stamp_branch']].filter(x=>x[1]!=='clinic_finance.stamp_branch').map(x=>real(...x)).join('')}
  ${GUARD}
  ${[['20261018205000','treasury_register_guard'],['20261018205000','treasury_shift_assignment'],['20261118160000','peer_pending_shift_guard'],['20261120110000','shift_single_active_message'],['20261214180000','pre_service_holds_guard'],['20261218010000','ab_shift_opening_zero'],['20261218020000','zz_shift_auto_review'],['20261218210000','zz_intermediate_end_guard'],
    ['20261223170000','zz_uncounted_review_guard'],['20261223236000','ab_safe_close_align'],['20261223236000','ab_safe_close_case'],['20261224420000','ac_safe_same_old_count']].map(x=>trig(...x)).join('')}`;
const B1='00000000-0000-0000-0000-0000000000b1',B2='00000000-0000-0000-0000-0000000000b2';
async function seed(db){
  await db.exec('alter table clinic_finance.registers disable trigger zz_audit;alter table clinic_finance.shifts disable trigger zz_audit;alter table clinic_finance.shifts disable trigger zz_shift_auto_review;');
  try{return await seed0(db);}finally{await db.exec('alter table clinic_finance.registers enable trigger zz_audit;alter table clinic_finance.shifts enable trigger zz_audit;alter table clinic_finance.shifts enable trigger zz_shift_auto_review;');}
}
async function seed0(db){
  const U={};for(const [k,role] of [['of','accountant'],['ac','accountant'],['ca','reception'],['cb','reception'],['cc','reception'],['cd','reception'],['ce','reception'],['fm','financial_manager'],['su','super_admin']]){
    U[k]=[randomUUID(),randomUUID()];await db.query('insert into public.admins(id,user_id,name,email,role) values($1,$2,$3,$4,$5)',[U[k][0],U[k][1],'موظف '+k,k+'@example.invalid',role]);}
  const reg=async(n,kind)=>(await db.query("insert into clinic_finance.registers(name,treasury_kind,account_code) values($1,$2,case when $2<>'unconfigured' then '1111'||left(md5($1),4) end) returning id",[n,kind])).rows[0].id;
  const R={col:await reg('درج 1','collection'),col2:await reg('درج 2','collection'),main:await reg('الرئيسية','main'),int:await reg('خزينة الحسابات','collection'),pc:await reg('عهدة منصة','collection'),off:await reg('درج قديم','unconfigured'),free:await reg('درج 4','collection')};
  await db.query('insert into clinic_finance.intermediate_registers(register_id) values($1)',[R.int]);await db.query('insert into clinic_finance.platform_custody(register_id) values($1)',[R.pc]);
  const sh=async(r,c,st,br,age)=>(await db.query("insert into clinic_finance.shifts(register_id,cashier_id,status,closed_at,counted,branch_id,opened_at) values($1,$2,$3,case when $3<>'open' then now() end,case when $3<>'open' then 0 end,$4,now()-($5||' hours')::interval) returning id",[r,c,st,br,String(age)])).rows[0].id;
  const S={col:await sh(R.col,U.ca[0],'submitted',B1,1),col2:await sh(R.col2,U.cc[0],'submitted',B2,2),main:await sh(R.main,U.su[0],'open',B1,3),int:await sh(R.int,U.cb[0],'open',B1,4),pc:await sh(R.pc,U.cd[0],'submitted',B1,5)};
  const W=randomUUID();await db.query("insert into clinic_reception.workspaces(id,name,mode) values($1,'live','live')",[W]);
  const rsh=(await db.query('insert into clinic_reception.shifts(workspace_id,cashier_id) values($1,$2) returning id',[W,U.ca[0]])).rows[0].id;
  const V=[];for(let i=0;i<5;i++){const p=(await db.query('insert into clinic_reception.patients(workspace_id) values($1) returning id',[W])).rows[0].id;V.push([(await db.query('insert into clinic_reception.visits(workspace_id,patient_id) values($1,$2) returning id',[W,p])).rows[0].id,p]);}
  return {U,R,S,W,rsh,V};
}
(async()=>{
 // ===== 1. the live dry-run file, whole, on a live-shaped fixture
 const live=new PGlite();
 try{
  await live.exec(BASE);await seed(live);await live.exec(GUARDS);
  // without its own custodian signed in, a main safe does not open (the refusal the server gave on 2/1/2027)
  await assert.rejects(live.exec(LIVE.replace("  perform pg_temp.be(p_who);\n",'')),/الخزينة الرئيسية للمدير المالي/);await live.exec('rollback');
  const res=await live.exec(LIVE);
  const rows=res.filter(r=>r.rows&&r.rows.length&&'step' in r.rows[0]).pop().rows;
  const bad=rows.filter(r=>!r.ok);assert.equal(bad.length,0,'live dry-run in PGlite: '+JSON.stringify(bad));
  assert.equal(rows.filter(r=>/SKIPPED/.test(r.detail)).length,0,'no live step skipped on the full fixture: '+JSON.stringify(rows.filter(r=>/SKIPPED/.test(r.detail))));
  assert(rows.length>=24,'every live step ran ('+rows.length+')');
  assert.equal((await live.query("select to_regprocedure('clinic_finance.treasury_officer()') r")).rows[0].r,null,'the live file rolls everything back');
  assert.equal((await live.query("select count(*)::int n from clinic_reception.arrival_voids")).rows[0].n,0);
 }finally{await live.close();}

 // ===== 2. matrix on the applied migration
 const db=new PGlite();
 try{
  await db.exec(BASE);const {U,R,S,W,rsh,V}=await seed(db);
  await db.exec('drop trigger zz_audit on clinic_finance.registers;drop trigger zz_audit on clinic_finance.shifts;drop trigger zz_shift_auto_review on clinic_finance.shifts;');   // the matrix counts audit rows exactly
  const q=(s,p)=>db.query(s,p);
  const snap=async()=>{const r={};for(const [k,f] of [['rs','public.clinic_finance_review_shift(uuid,text)'],['ib','public.clinic_review_inbox()'],['av','public.clinic_finance_arrival_void_review(text,jsonb,uuid)']]){
     r[k]=(await q(`select md5(pg_get_functiondef($1::regprocedure)) h,array_to_string(array(select x::text from unnest(proacl) x order by 1),' ') a from pg_proc where oid=$1::regprocedure`,[f])).rows[0];}
   r.ck=(await q("select pg_get_constraintdef(oid) d from pg_constraint where conname='admin_extra_roles_role_check'")).rows[0].d;return JSON.stringify(r);};
  const before=await snap();
  const as=async(k,sql,p)=>{await db.exec('reset role');await q("select set_config('request.jwt.claim.sub',$1,false)",[U[k][1]]);await db.exec('set role authenticated');
    try{return (await q(sql,p)).rows[0];}finally{await db.exec('reset role');}};
  const err=async(k,sql,p)=>{try{await as(k,sql,p);return 'ACCEPTED';}catch(e){return e.message;}};
  const rev=(k,id,note)=>as(k,'select public.clinic_finance_review_shift($1,$2) r',[id,note]);
  const avr=(k,a,payload)=>as(k,'select public.clinic_finance_arrival_void_review($1,$2::jsonb,gen_random_uuid()) r',[a,JSON.stringify(payload)]);
  const inbox=async k=>(await as(k,'select public.clinic_review_inbox() r')).r;
  const fmInboxBefore=await inbox('fm');
  await db.exec(MIG);
  await assert.rejects(()=>db.exec(MIG),/سبق تطبيق هذا الملف/,'apply twice refused');await db.exec('rollback');
  // arrival-void rows: another cashier's done, hers done, a waiting one
  const mk=async(i,c,st)=>(await q("insert into clinic_reception.arrival_voids(workspace_id,visit_id,patient_id,payment_ids,amount,shift_id,cashier_id,reason_code,status,token,done_at) values($1,$2,$3,'{}',50,$4,$5,'doctor_late',$6,gen_random_uuid(),case when $6='done' then now() end) returning id",[W,V[i][0],V[i][1],rsh,c,st])).rows[0].id;
  const A={o:await mk(0,U.ca[0],'done'),m:await mk(1,U.of[0],'done'),p:await mk(2,U.ca[0],'pending'),o2:await mk(3,U.cb[0],'done')};
  // --- without the key
  assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[S.col,'تمت المراجعة']),/ليس لديك صلاحية/,'accountant without the key: shift review refused (old body)');
  assert.match(await err('of',"select public.clinic_finance_arrival_void_review('reviewed',$1::jsonb,null)",[JSON.stringify({id:A.o})]),/المراجعة للحسابات فقط/);
  assert.match(await err('of',"select public.clinic_finance_arrival_void_review('cashiers','{}'::jsonb,null)"),/المراجعة للحسابات فقط/);
  let ib=await inbox('of');assert.equal(ib.shifts.length,0);assert.equal(ib.requests.length,0);assert.equal(ib.can_review,false);
  // --- the key: an extra role only (the base role check of admins is untouched; the extra-roles list accepts it and still accepts the old keys)
  await q("insert into public.admin_extra_roles(admin_id,role) values($1,'treasury_officer')",[U.of[0]]);
  await q("insert into public.admin_extra_roles(admin_id,role) values($1,'comments_replier')",[U.ac[0]]);await q("delete from public.admin_extra_roles where admin_id=$1",[U.ac[0]]);
  await assert.rejects(()=>q("insert into public.admin_extra_roles(admin_id,role) values($1,'nonsense')",[U.ac[0]]),/admin_extra_roles_role_check/);
  // inbox for her: the collection shift of B1 / B2 (sees all branches today), not the platform custody; the other employees' done returns
  ib=await inbox('of');
  assert.deepEqual(ib.shifts.map(s=>s.id).sort(),[S.col,S.col2].sort(),'her shift rows');
  assert(ib.shifts.every(s=>s.rpc==='clinic_finance_review_shift'&&s.mine===false&&s.by_treasury_officer===true));
  assert.deepEqual(ib.requests.map(r=>r.id).sort(),[A.o,A.o2].sort(),'her return rows: done, not hers, not the waiting one');
  assert(ib.requests.every(r=>JSON.stringify(r.actions)==='["reviewed"]'&&r.rpc==='clinic_finance_arrival_void_review'));
  assert.equal(ib.can_review,true);assert.deepEqual(ib.counts,{shifts:2,handovers:0,requests:2,total:4});
  // branch: limited to B1 → B2's shift disappears and is refused
  await q('insert into public.admin_branches values($1,$2)',[U.of[0],B1]);
  ib=await inbox('of');assert.deepEqual(ib.shifts.map(s=>s.id),[S.col]);
  assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[S.col2,'تمت المراجعة']),/للمدير المالي/,'another branch refused');
  // main / intermediate / platform custody / unconfigured / not submitted
  await q("update clinic_finance.shifts set status='submitted',closed_at=now(),counted=0 where id in ($1,$2)",[S.main,S.int]);
  for(const s of [S.main,S.int,S.pc])assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[s,'تمت المراجعة']),/للمدير المالي/);
  const offS=(await q("insert into clinic_finance.shifts(register_id,cashier_id,status,closed_at,counted,branch_id) values($1,$2,'submitted',now(),0,$3) returning id",[R.off,U.ac[0],B1])).rows[0].id;
  assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[offS,'تمت المراجعة']),/للمدير المالي/,'unconfigured register refused');
  const custS=(await q("insert into clinic_finance.shifts(register_id,cashier_id,status,closed_at,counted,branch_id,is_main) values($1,$2,'submitted',now(),0,$3,true) returning id",[R.free,U.ce[0],B1])).rows[0].id;
  assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[custS,'تمت المراجعة']),/للمدير المالي/,'main custody on a collection drawer refused');
  await q('delete from clinic_finance.shifts where id=$1',[custS]);
  const r3=(await q("insert into clinic_finance.registers(name,treasury_kind) values('درج 3','collection') returning id")).rows[0].id;
  const openS=(await q("insert into clinic_finance.shifts(register_id,cashier_id,status,branch_id) values($1,$2,'open',$3) returning id",[r3,U.fm[0],B1])).rows[0].id;
  assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[openS,'تمت المراجعة']),/الوردية غير جاهزة للمراجعة/);
  // her own (a shift of hers on a collection register)
  await q("update clinic_finance.shifts set cashier_id=$1 where id=$2",[U.of[0],S.col]);
  assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[S.col,'تمت المراجعة']),/لا يمكن مراجعة ورديتك بنفسك/);
  await q("update clinic_finance.shifts set cashier_id=$1 where id=$2",[U.ca[0],S.col]);
  assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[S.col,'x ']),/سجل نتيجة المراجعة/);
  assert.equal((await rev('of',S.col,'  مطابق  ')).r,S.col);
  let row=(await q('select status,reviewed_by,review_note from clinic_finance.shifts where id=$1',[S.col])).rows[0];
  assert.deepEqual(row,{status:'reviewed',reviewed_by:U.of[0],review_note:'مطابق'});
  let aud=(await q("select actor,detail from clinic_finance.audit where action='shift_reviewed' and entity_id=$1",[S.col])).rows;
  assert.equal(aud.length,1);assert.equal(aud[0].actor,U.of[0]);assert.equal(aud[0].detail.by,'treasury_officer');assert.equal(aud[0].detail.note,'مطابق');
  assert.equal((await rev('of',S.col,'مطابق')).r,S.col,'replay returns the same id');
  assert.equal((await q("select count(*)::int n from clinic_finance.audit where entity_id=$1",[S.col])).rows[0].n,1,'replay writes nothing');
  // another accountant without the key: unchanged
  assert.match(await err('ac','select public.clinic_finance_review_shift($1,$2)',[S.col2,'تمت المراجعة']),/ليس لديك صلاحية/);
  ib=await inbox('ac');assert.equal(ib.shifts.length,0);assert.equal(ib.requests.length,0);
  // arrival voids
  assert.equal((await avr('of','reviewed',{id:A.o,note:'تمام'})).r.status,'reviewed');
  assert.equal((await q('select reviewed_by from clinic_reception.arrival_voids where id=$1',[A.o])).rows[0].reviewed_by,U.of[0]);
  assert.match(await err('of',"select public.clinic_finance_arrival_void_review('reviewed',$1::jsonb,null)",[JSON.stringify({id:A.m})]),/لا يراجع الموظف عمليته/);
  for(const a of ['approve','reject'])assert.match(await err('of','select public.clinic_finance_arrival_void_review($1,$2::jsonb,null)',[a,JSON.stringify({id:A.p,note:'سبب الرفض'})]),/المراجعة للحسابات فقط/);
  assert.equal((await q('select status from clinic_reception.arrival_voids where id=$1',[A.p])).rows[0].status,'pending');
  const cs=(await avr('of','cashiers',{days:7})).r;assert.equal(cs.days,7);assert(cs.cashiers.length>=1);
  ib=await inbox('of');assert.deepEqual(ib.requests.map(r=>r.id),[A.o2],'reviewed one gone from the inbox');
  // a key holder who is not active is nobody
  await q('update public.admins set active=false where id=$1',[U.of[0]]);
  assert.match(await err('of',"select public.clinic_finance_arrival_void_review('cashiers','{}'::jsonb,null)"),/سجّل الدخول|المراجعة للحسابات فقط/);
  await q('update public.admins set active=true where id=$1',[U.of[0]]);
  // FM: the old body and the old inbox exactly (the key on top changes nothing for the FM)
  await q("insert into public.admin_extra_roles(admin_id,role) values($1,'treasury_officer')",[U.fm[0]]);
  assert.equal((await rev('fm',S.main,'مراجعة الرئيسية')).r,S.main,'FM reviews the main treasury shift');
  aud=(await q("select detail from clinic_finance.audit where action='shift_reviewed' and entity_id=$1",[S.main])).rows[0].detail;assert.equal(aud.by,undefined,'old body (no treasury_officer mark)');
  await q("update clinic_finance.shifts set status='submitted',reviewed_by=null,reviewed_at=null,review_note=null where id=$1",[S.main]);await q("delete from clinic_finance.audit where entity_id=$1",[S.main]);
  await q("update clinic_finance.shifts set status='submitted',reviewed_by=null,reviewed_at=null,review_note=null where id=$1",[S.col]);
  const fmNow=await inbox('fm');
  const base=(await as('fm','select clinic_finance.review_inbox_before_officer() r').catch(()=>null));
  assert.equal(base,null,'the saved base is not callable by the FM directly');
  await db.exec('reset role');await q("select set_config('request.jwt.claim.sub',$1,false)",[U.fm[1]]);
  const baseNow=(await q('select clinic_finance.review_inbox_before_officer() r')).rows[0].r;
  assert.deepEqual(fmNow,baseNow,'FM inbox == the old inbox');
  assert.deepEqual(Object.keys(fmNow).sort(),Object.keys(fmInboxBefore).sort());
  await q("delete from public.admin_extra_roles where admin_id=$1",[U.fm[0]]);
  // ===== 3. rollback exact, re-apply works
  await db.exec(RB);
  assert.equal(await snap(),before,'rollback: bodies, ACLs and the constraint back');
  assert.equal((await q("select count(*)::int n from public.admin_extra_roles where role='treasury_officer'")).rows[0].n,0,'the key removed');
  for(const f of ['clinic_finance.treasury_officer()','clinic_finance.treasury_officer_shift_ok(uuid)','clinic_finance.review_shift_before_officer(uuid,text)','clinic_finance.review_inbox_before_officer()'])
    assert.equal((await q('select to_regprocedure($1) r',[f])).rows[0].r,null,f+' gone');
  assert.equal((await q("select to_regclass('clinic_finance.treasury_officer_saved') r")).rows[0].r,null);
  assert.equal((await q('select status,reviewed_by from clinic_reception.arrival_voids where id=$1',[A.o])).rows[0].reviewed_by,U.of[0],'reviews done stay');
  assert.match(await err('of','select public.clinic_finance_review_shift($1,$2)',[S.col,'تمت المراجعة']),/ليس لديك صلاحية/,'after rollback: old rule');
  await db.exec(MIG);assert.notEqual((await q("select to_regprocedure('clinic_finance.treasury_officer()') r")).rows[0].r,null,'re-apply works');
  await db.exec(RB);assert.equal(await snap(),before,'second rollback exact');
  console.log('treasury-officer-sql: PASS');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})().catch(e=>{console.error(e);process.exit(1);});
