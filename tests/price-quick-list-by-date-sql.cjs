// ci:fast
// 20261223020000 — «تعديل سعر سريع» uses the center list in force today: a list approved for later (or an expired one) no longer blocks
// the edit; two lists in force today, or none, are still refused; the rollback restores the exact old body; live dry-run body == migration body.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const rd=f=>fs.readFileSync(f,'utf8'),cut=t=>t.slice(t.indexOf('-- >>> body >>>'),t.indexOf('-- <<< body <<<'));
const BASE=rd('supabase/migrations/20261216100000_price_quick_set.sql'),MIG=rd('supabase/migrations/20261223020000_price_quick_list_by_date.sql');
const RB=rd('supabase/rollbacks/20261223020000_price_quick_list_by_date.rollback.sql'),LIVE=rd('tests/price-quick-list-by-date-live-rollback.sql');
assert.equal(cut(LIVE),cut(MIG),'live body == migration body');assert.ok(/rollback;\s*$/.test(LIVE));
const SUPER='00000000-0000-0000-0000-0000000000a1',NOW='00000000-0000-0000-0000-00000000c001',NEXT='00000000-0000-0000-0000-00000000c002',SVC='00000000-0000-0000-0000-000000000001';
(async()=>{
 const db=new PGlite();
 await db.exec(`create role authenticated; create role anon; create schema clinic_prices;
create table public.admins(id uuid primary key,name text,role text,active boolean default true);
create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
create function public.is_super() returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role='super_admin')$$;
create table public.pricing_services(id uuid primary key,name text,category text,base_price numeric,supplies_used jsonb default '[]',profit_margin_percent numeric default 0,active boolean default true,booking_code text);
create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text,version int,mode text,fallback text,valid_from date,valid_to date,list_kind text default 'center',contract_id uuid,status text,deleted_at timestamptz,revision int not null default 1,created_by uuid,reviewed_by uuid,issue_year int,application_year int);
create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid,service_id uuid,fixed_price numeric,discount_percent numeric not null default 0,discount_amount numeric not null default 0,notes text not null default '',unique(list_id,service_id));
create table clinic_prices.audit(id bigint generated always as identity primary key,actor_id uuid,action text,list_id uuid,details jsonb,created_at timestamptz default now());
create function clinic_prices.resolve(p_service uuid,p_price numeric,p_day date,p_contract uuid default null) returns jsonb language sql stable as $$
 select jsonb_build_object('price',coalesce((select i.fixed_price from clinic_prices.items i join clinic_prices.lists l on l.id=i.list_id where l.status='active' and p_day between l.valid_from and l.valid_to and i.service_id=p_service),p_price))$$;
insert into public.admins values('${SUPER}','المالك','super_admin');
insert into public.pricing_services(id,name,category,base_price,booking_code) values('${SVC}','خدمة تجربة','قسم',10,'T1');
insert into clinic_prices.lists(id,name,version,valid_from,valid_to,status,created_by) values
 ('${NOW}','المركز',1,(now() at time zone 'Africa/Cairo')::date-30,(now() at time zone 'Africa/Cairo')::date,'active','${SUPER}'),
 ('${NEXT}','المركز',2,(now() at time zone 'Africa/Cairo')::date+1,(now() at time zone 'Africa/Cairo')::date+300,'draft','${SUPER}');
insert into clinic_prices.items(list_id,service_id,fixed_price) values('${NOW}','${SVC}',10),('${NEXT}','${SVC}',13);`);
 await db.exec(BASE);await db.exec(`select set_config('t.me','${SUPER}',false)`);
 const src=async()=>(await db.query(`select prosrc from pg_proc where proname='quick_center_list'`)).rows[0].prosrc,before=await src();
 const set=p=>db.query(`select public.price_quick_set('${SVC}',${p}) r`);
 await db.exec(`update clinic_prices.lists set status='active' where id='${NEXT}'`);
 await assert.rejects(set(11),/لقيت 2/,'the bug: an approved later list blocks the edit');
 await db.exec(MIG);await assert.rejects(db.exec(MIG),/من قبل/);await db.exec('rollback');
 assert.equal((await set(11)).rows[0].r.list_id,NOW);
 assert.deepEqual((await db.query(`select fixed_price::float p from clinic_prices.items order by list_id`)).rows.map(x=>x.p),[11,13],'only the list in force changes');
 await db.exec(`update clinic_prices.lists set valid_from=valid_from-1 where id='${NEXT}'`);
 await assert.rejects(set(12),/لقيت 2/,'two lists in force today: refused');
 await db.exec(`update clinic_prices.lists set valid_to=valid_from where id='${NOW}'`);
 assert.equal((await set(14)).rows[0].r.list_id,NEXT,'an expired list does not block');
 await db.exec(`update clinic_prices.lists set valid_to=valid_from where id='${NOW}';update clinic_prices.lists set status='retired' where id='${NEXT}'`);
 await assert.rejects(set(15),/لقيت 0/,'none in force: refused');
 await db.exec(RB);assert.equal(await src(),before,'rollback: exact old body');
 console.log('PASS price quick list by date sql');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1)});
