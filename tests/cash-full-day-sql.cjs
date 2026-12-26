// ci:fast
// The full cash day (tests/cash-full-day-live-rollback.sql, run on live before every cash release) as sent, on the real treasury / hand-over /
// case / settlement / cross-shift / reception code. Then the same file with one rule broken at a time: it must notice each one.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner}=x;
try{
 const files=fs.readdirSync('supabase/migrations'),has=n=>files.some(f=>f.startsWith(n)),rd=f=>fs.readFileSync(f,'utf8'),mig=n=>rd('supabase/migrations/'+files.find(f=>f.startsWith(n)));
 const L=rd('tests/cash-full-day-live-rollback.sql');assert.match(L,/\nrollback;\s*$/);assert.ok(!/\bcommit;/i.test(L),'never commits');
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
 // the chart and one real-looking main safe and drawer for the file to copy
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p)=>fin('treasury_command',[a,p,key()]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 await chart('account_create',{code:'0101010102',name:'درج',kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 await treasury('register_save',{name:'درج',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261219210000','20261124190000','20261125050000','20261206300000','20261208920000'])await db.exec(mig(n));
 await db.exec(`alter table clinic_finance.cash_cases add column if not exists carried_duplicate boolean not null default false, add column if not exists original_difference numeric(14,2);
  insert into clinic_finance.accounts(code,name,kind) values('5227','عجز الخزينة','expense'),('4119','زيادة','income') on conflict do nothing;insert into clinic_finance.account_config(code,is_system) values('5227',true),('4119',true) on conflict do nothing;
  create table if not exists admin_extra_roles(admin_id uuid, role text);
  create table if not exists public.staff_notifications(id uuid primary key default gen_random_uuid(), recipient_admin_id uuid not null, kind text not null, title text not null, created_at timestamptz not null default now(), read_at timestamptz);
  do $$ begin if not exists (select 1 from pg_constraint where conname='staff_notifications_kind_check') then alter table public.staff_notifications add constraint staff_notifications_kind_check check (kind in ('booking_today','arrived')); end if; end $$;
  alter table clinic_reception.payments add column if not exists receipt_no text, add column if not exists note text;`);
 await db.exec(mig('20261120110000'));await db.exec(mig('20261122200000'));await db.exec(mig('20261122220000'));
 // the shift indexes as live has them (20261122200000, 20261123100000)
 {const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index fin_register_main_open on clinic_finance.shifts(register_id) where status='open' and is_main;create unique index fin_cashier_main_open on clinic_finance.shifts(cashier_id) where status='open' and is_main;
   create unique index fin_register_collection_open on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;create unique index fin_cashier_collection_open on clinic_finance.shifts(cashier_id) where status='open' and ended_at is null and not is_main;`);}
 await db.exec(mig('20261123140000'));await db.exec(mig('20261217600000'));
 // stand-ins: the inbox shell, the accounts home and «مين لسه عنده فلوس» carry only the lines the case files patch; branches are one column
 await db.exec(`create schema if not exists ro_inner;create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  alter table public.admins alter column id set default gen_random_uuid(), add column if not exists user_id uuid, add column if not exists email text, add column if not exists active boolean default true;
  create table if not exists public.inventory_branches(id uuid primary key default gen_random_uuid(),name text not null unique,active boolean default true);
  create table public.branch_settings(branch_id uuid primary key,kind text default 'branch',license_label text default '-',doc_prefix text,is_default boolean not null default false,sort integer not null default 50);create table public.admin_active_branch(admin_id uuid primary key,branch_id uuid,updated_at timestamptz not null default now());create table public.admin_branches(admin_id uuid,branch_id uuid,primary key(admin_id,branch_id));
  create table if not exists public.admin_module_permissions(admin_id uuid,module_key text,can_view boolean,can_create boolean,can_update boolean,can_delete boolean,primary key(admin_id,module_key));
  alter table public.admin_module_permissions add column if not exists can_update boolean, add column if not exists can_delete boolean;
  alter table clinic_finance.registers add column if not exists branch_id uuid;alter table clinic_finance.shifts add column if not exists branch_id uuid;
  create function clinic_finance.t_stamp() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$begin select branch_id into new.branch_id from clinic_finance.registers where id=new.register_id;return new;end$$;
  create trigger aa_stamp_branch before insert on clinic_finance.shifts for each row execute function clinic_finance.t_stamp();
  create or replace function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as $$select true$$;create or replace function clinic_finance.in_branches(p uuid,bv uuid[]) returns boolean language sql stable as $$select true$$;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$begin return jsonb_build_object('visible',true,'requests','[]'::jsonb,'handovers','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0));end$$;
  create function ro_inner.clinic_finance_overview() returns jsonb language plpgsql stable security definer as $$declare n int;amt numeric;bv uuid[];v_needs jsonb:='[]'::jsonb;begin
    select count(*), coalesce(sum(abs(difference)), 0) into n, amt from clinic_finance.cash_cases cc where cc.status <> 'decided' and clinic_finance.in_branches((select x.branch_id from clinic_finance.shifts x where x.id = cc.shift_id), bv);
    if n > 0 then
      v_needs := v_needs || jsonb_build_object('kind', 'cash_cases', 'section', 'cases', 'count', n, 'amount', round(amt, 2),
        'label', 'فروق خزينة مفتوحة', 'detail', 'فروق جرد لسه ماتقفلش قرارها');
    end if;return jsonb_build_object('needs',v_needs);end$$;
  create or replace function public.clinic_finance_overview() returns jsonb language sql stable security definer as $$select ro_inner.clinic_finance_overview()$$;
  create or replace function public.clinic_finance_money_holders(p_action text,p jsonb default '{}') returns jsonb language plpgsql security definer as $$begin
    return jsonb_build_object(
      'differences', (select count(*) from clinic_finance.cash_cases k join clinic_finance.shifts s on s.id = k.shift_id where k.status <> 'decided' and clinic_finance.branch_visible(s.branch_id)));end$$;`);
 await db.exec(mig('20261218290000'));
 await db.exec(`alter function public.clinic_review_inbox() rename to review_inbox_before_switch;alter function public.review_inbox_before_switch() set schema clinic_finance;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$declare v jsonb:=clinic_finance.review_inbox_before_switch();begin return v;end$$;`);
 // 20261210130000: one main safe per branch; the end of a shift and the safe's count go to the one of its own branch
 await db.exec("drop index if exists clinic_finance.treasury_one_main;create unique index treasury_one_main on clinic_finance.registers(branch_id) where treasury_kind='main';drop function if exists public.default_branch_id();");
 // which branch a caller means: the real functions; the live default branch has its own safe, open in another person's name
 {const f=mig('20261204230000');for(const n of ['default_branch_id','sees_all_branches','my_branch_ids','active_branch_id','write_branch_id']){if(n==='default_branch_id')await db.exec(f.match(/create view clinic_finance\.branch_list as[\s\S]*?;/)[0]);await db.exec(n==='sees_all_branches'?mig('20261210120000').match(/create or replace function public\.sees_all_branches\(\)[\s\S]*?\$\$[\s\S]*?\$\$;/)[0]:f.match(new RegExp('create function public\\.'+n+'\\(\\)[\\s\\S]*?\\$\\$[\\s\\S]*?\\$\\$;'))[0]);}
  const b0=key();await owner("insert into public.inventory_branches(id,name) values($1,'الفرع الأساسي')",[b0]);await owner('insert into public.branch_settings(branch_id,is_default,sort) values($1,true,1)',[b0]);await owner('update clinic_finance.registers set branch_id=$1',[b0]);
  await as(3);await fin('open_shift',[main.id,key()]);await db.exec('reset role');}
 for(const [a,b,k] of [["where treasury_kind='main' and id<>s.register_id;","where treasury_kind='main' and id<>s.register_id and branch_id=s.branch_id;",1],["where treasury_kind = 'main' order by created_at limit 1","where treasury_kind = 'main' and branch_id = public.write_branch_id() order by created_at limit 1",2]]){
  const f=(await db.query("select pg_get_functiondef(p.oid) d from pg_proc p where p.prokind='f' and position($1 in p.prosrc)>0",[a])).rows;assert.equal(f.length,k,a);for(const r of f)await db.exec(r.d.split(a).join(b));}
 // the releases under test; the ones not merged yet are simply absent
 for(const n of ['20261223234000','20261223235000','20261223236000','20261223237000'])if(has(n)){await db.exec(mig(n));}
 const ws=(await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('DAY','live',$1) returning id",[id(1)]))[0].id;
 await db.exec(`reset role;create or replace function public.my_admin_id() returns uuid language sql stable security definer set search_path=pg_catalog,public as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  alter table clinic_reception.appointments drop constraint if exists appointments_provider_id_fkey, drop constraint if exists appointments_service_id_fkey;
  set session_replication_role=replica;insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,status,created_by) values('${ws}','${key()}','${key()}','${key()}',1,'{}','completed','${id(1)}');set session_replication_role=origin;`);
 await db.exec('alter table clinic_reception.settings drop constraint settings_check;update clinic_reception.settings set live_enabled=true');
 const sig=(await db.query("select md5(string_agg(t,'' order by t)) m from (select 'e'||id::text t from clinic_finance.entries union all select 's'||id::text from clinic_finance.shifts union all select 'r'||id::text from clinic_finance.registers union all select 'a'||id::text from admins) z"));
 // the live runner is NOT a superuser: it owns the objects and may act as the staff role, nothing more
 await db.exec("create role live_runner nosuperuser bypassrls createrole;grant postgres, authenticated to live_runner;grant create, temp on database postgres to live_runner;");
 assert.ok(!/session_replication_role|disable trigger|'role', *'postgres'/i.test(L),'no superuser-only step');
 const run=async(extra='')=>{await db.exec('set session authorization live_runner');assert.equal((await db.query("select current_setting('is_superuser') s")).rows[0].s,'off');try{const out=(await db.exec(L.replace(/\nrollback;\s*$/,'\n').replace('\nbegin;\n','\nbegin;\n'+extra+'\n'))).pop().rows;return out;}finally{await db.exec('rollback');await db.exec('reset session authorization');}};
 const out=await run();if(process.env.DAY_SHOW)for(const o of out)console.log(o.ok?'ok  ':'FAIL',o.step,'—',o.detail);
 for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);assert.equal(out.length,19);
 assert.equal((await db.query("select md5(string_agg(t,'' order by t)) m from (select 'e'||id::text t from clinic_finance.entries union all select 's'||id::text from clinic_finance.shifts union all select 'r'||id::text from clinic_finance.registers union all select 'a'||id::text from admins) z")).rows[0].m,sig.rows[0].m,'nothing stays');
 // each rule broken on purpose inside the transaction: the day must fail, at the row that guards it
 const breaks=[
  ['a zero limit after a surplus','20261223234000',"do $b$ declare d text:=pg_get_functiondef('clinic_finance.cash_limit_before_surplus(uuid)'::regprocedure);begin execute replace(replace(d,'cash_limit_before_surplus(','cash_limit('),'CREATE FUNCTION','CREATE OR REPLACE FUNCTION');end $b$;",/^06/],
  ['a decided case comes back','20261223235000',"create or replace function clinic_finance.case_todo(p_case uuid) returns text language sql stable security definer set search_path=pg_catalog,public as $b$select 'decide'::text$b$;",/^(08|11)/],
  ['more than the drawer with no reason','20261223236000',"drop trigger aa_handover_expected on clinic_finance.treasury_transfers;",/^04/],
  ['the safe does not follow a late settlement','20261223236000',"drop trigger zz_safe_book_follow on clinic_finance.lines;",/^13/],
  ['cash taken twice','2026',"create function pg_temp.twice() returns trigger language plpgsql as $b$begin if new.source='treasury_peer_in' then insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('x_again',new.source_id,'x',new.shift_id,new.created_by);insert into clinic_finance.lines(entry_id,account,debit,credit) select id,'1111',5,0 from clinic_finance.entries where source='x_again' and source_id=new.source_id union all select id,'4119',0,5 from clinic_finance.entries where source='x_again' and source_id=new.source_id;end if;return null;end$b$;create trigger zzz after insert on clinic_finance.entries for each row execute function pg_temp.twice();",/^03/]];
 let seen=0;for(const [why,need,sql,row] of breaks){if(!has(need))continue;const r=await run(sql),bad=r.filter(o=>!o.ok);assert.ok(bad.length&&row.test(bad[0].step),why+' → '+JSON.stringify(bad.slice(0,2)));seen++;}
 console.log('PASS full cash day: 19 steps on the real code, nothing stays; '+seen+' broken rules each noticed at their row.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
