// What 20261229700000_pay_before_exam reads, on top of a reception boot that already has its bridge: the REAL money functions from their own migrations where the
// boot does not have them yet, and the tables (branches, late add, service swap, employee debt, room tickets) as their migrations define the columns it reads.
const fs=require('fs'),path=require('path'),ROOT=path.resolve(__dirname,'..','..'),DIR=path.join(ROOT,'supabase','migrations');
const mig=n=>fs.readFileSync(path.join(DIR,fs.readdirSync(DIR).find(f=>f.startsWith(n))),'utf8');
const fnText=(file,name,as)=>{const t=mig(file),a=t.search(new RegExp('create (or replace )?function '+name.replace('.','\\.')+'\\('));if(a<0)throw new Error(file+': '+name);const o=t.indexOf('$$',a);
 return t.slice(a,t.indexOf('$$;',o+2)+3).replace(/^create (or replace )?function [\w.]+\(/,'create or replace function '+(as||name)+'(');};
const MIG='20261229700000',NAME=MIG+'_pay_before_exam';
const HOME='00000000-0000-4000-8000-000000000002',ZAM='b0000000-0000-4000-8000-000000000002',THIRD='b0000000-0000-4000-8000-000000000009';
async function stand(db){
 const has=async s=>(await db.query('select to_regclass($1) r',[s])).rows[0].r!==null,fn=async s=>(await db.query('select to_regprocedure($1) r',[s])).rows[0].r!==null;
 await db.exec('reset role;set check_function_bodies=off;create schema if not exists clinic_prices;create schema if not exists clinic_people;create schema if not exists clinic_finance');
 if(!(await fn('clinic_prices.round_patient(numeric)')))await db.exec(fnText('20261223100000','clinic_prices.round_patient'));
 if(!(await has('clinic_prices.service_group_categories')))await db.exec('create table clinic_prices.service_group_categories(category text primary key,group_code text not null)');
 for(const [f,n] of [['20261204090000','credit_free'],['20261223040000','order_patient_estimate']])if(n==='order_patient_estimate'||!(await fn('clinic_reception.'+n+'(uuid,uuid)')))await db.exec(fnText(f,'clinic_reception.'+n));
 // the branches, as 20261204230000 (three with a finance row; no test may lean on there being two)
 await db.exec(`create table if not exists public.inventory_branches(id uuid primary key default gen_random_uuid(),name text not null,active boolean not null default true);
  alter table public.inventory_branches add column if not exists active boolean not null default true;
  create table if not exists public.branch_settings(branch_id uuid primary key references public.inventory_branches(id),kind text not null default 'branch',is_default boolean not null default false,sort integer not null default 50);
  insert into public.inventory_branches(id,name) values('${HOME}','سونو'),('${ZAM}','زمزم'),('${THIRD}','فرع ثالث') on conflict do nothing;
  insert into public.branch_settings(branch_id,is_default,sort) values('${HOME}',true,1),('${ZAM}',false,2),('${THIRD}',false,3) on conflict do nothing;
  create table if not exists public.admin_branches(admin_id uuid not null,branch_id uuid not null,primary key(admin_id,branch_id));
  alter table clinic_reception.workspaces add column if not exists branch_id uuid references public.inventory_branches(id);`);
 if(!(await fn('public.default_branch_id()')))await db.exec("create function public.default_branch_id() returns uuid language sql stable as $f$select branch_id from public.branch_settings where is_default$f$");
 if(!(await fn('public.can_see_branch(uuid)')))await db.exec("create function public.can_see_branch(p_branch uuid) returns boolean language sql stable security definer as $f$select public.has_role('super_admin') or public.has_role('general_manager') or p_branch=any(coalesce((select array_agg(branch_id) from public.admin_branches where admin_id=public.my_admin_id()),array[public.default_branch_id()]))$f$");
 // the branch a person is working in, as 20261204230000: the one he picked, or his only one (super admin and general manager: none until they pick)
 await db.exec("create table if not exists public.admin_active_branch(admin_id uuid primary key,branch_id uuid,updated_at timestamptz not null default now())");
 if(!(await fn('public.active_branch_id()')))await db.exec("create function public.active_branch_id() returns uuid language sql stable security definer as $f$select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id=public.my_admin_id() and public.can_see_branch(a.branch_id)),(select case when public.has_role('super_admin') or public.has_role('general_manager') then null when count(*)=0 then public.default_branch_id() when count(*)=1 then (array_agg(branch_id))[1] end from public.admin_branches where admin_id=public.my_admin_id()))$f$");
 // the columns 20261215540000, 20261214140000, 20261208150000 and 20261120060000 give their tables
 await db.exec(`create table if not exists clinic_reception.late_adds(request_id uuid primary key default gen_random_uuid(),visit_id uuid not null,service_id uuid not null,status text not null);
  create table if not exists clinic_reception.service_swaps(request_id uuid primary key default gen_random_uuid(),visit_id uuid not null,new_service_id uuid not null,status text not null);
  create table if not exists clinic_finance.employee_debts(id uuid primary key default gen_random_uuid(),kind text not null default 'service',visit_id uuid,invoice_id uuid,amount numeric not null,status text not null default 'pending',requested_at timestamptz not null default clock_timestamp());
  create table if not exists clinic_reception.queue_entries(id uuid primary key default gen_random_uuid(),appointment_id uuid,status text,updated_by uuid,updated_at timestamptz);
  create table if not exists clinic_reception.dept_tickets(id uuid primary key default gen_random_uuid(),appointment_id uuid,status text not null default 'waiting');`);
 if(!(await has('clinic_reception.pre_service_holds')))await db.exec("create table clinic_reception.pre_service_holds(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visit_id uuid,appointment_id uuid,amount numeric,status text not null default 'pending',created_at timestamptz not null default clock_timestamp())");
 if(!(await fn('clinic_reception.visit_to_collect(uuid)'))){await db.exec(fnText('20261205100000','clinic_reception.visit_to_collect','clinic_reception.visit_to_collect_before_held'));
  await db.exec(fnText('20261218230000','clinic_reception.visit_held'));await db.exec(fnText('20261218230000','clinic_reception.visit_to_collect'));}
 if(!(await has('clinic_reception.payment_visits'))){const t=mig('20261224340000'),cut=(a,b)=>t.slice(t.indexOf(a),t.indexOf(b,t.indexOf(a))+b.length);
  await db.exec(cut('create table clinic_reception.payment_visits (',');\n')+cut('create table clinic_reception.credit_uses (',');\n'));
  await db.exec("create table if not exists clinic_reception.cancel_refunds(id uuid primary key default gen_random_uuid(),patient_id uuid,status text,legs jsonb not null default '[]')");
  for(const n of ['payment_left','visit_need','credit_kept','credit_for_visit'])await db.exec(fnText('20261224340000','clinic_reception.'+n));}
 await db.exec('set check_function_bodies=on');
}
// as public.set_active_branch: null = «كل الفروع»
const at=async(db,admin,branch)=>{await db.exec('reset role');await db.query('insert into public.admin_active_branch(admin_id,branch_id) values($1,$2) on conflict(admin_id) do update set branch_id=excluded.branch_id',[admin,branch]);};
module.exports={stand,at,mig,fnText,MIG,NAME,HOME,ZAM,THIRD,ROOT};
