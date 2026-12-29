// ci:fast
// supabase/backfills/20261215180000_er_infusion_contracts*.sql — 0001432 «تركيب محلول غير شامل المستلزمات» into the contracts that include
// its sibling ER services. PGlite with small stand-ins of the live tables and of clinic_prices.resolve (one contract prices it, one refuses
// with an error, one blocks it with a null price, one has no sibling, one already has it): the read-only report runs and changes nothing;
// the apply script (ROLLBACK as shipped) leaves nothing; with COMMIT it adds the id ONLY where it prices, backs up the old arrays and
// refuses a second run; the rollback removes exactly that id and drops the backup.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const RO=fs.readFileSync('supabase/backfills/20261215180000_er_infusion_contracts_readonly.sql','utf8');
const AP=fs.readFileSync('supabase/backfills/20261215180000_er_infusion_contracts.sql','utf8');
const RB=fs.readFileSync('supabase/backfills/20261215180000_er_infusion_contracts.rollback.sql','utf8');
const commit=s=>{assert.match(s.trim(),/\nrollback;$/);return s.trim().replace(/\nrollback;$/,'\ncommit;');};
(async()=>{const db=new PGlite(),q=async(s,p)=>(await db.query(s,p)).rows;
 await db.exec(`create role anon;create role authenticated;create schema clinic_prices;create schema clinic_reception;
  create table public.pricing_services(id uuid primary key default gen_random_uuid(),code text,name text,base_price numeric,active boolean default true);
  create table public.contracting_entities(id uuid primary key default gen_random_uuid(),name text);
  create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(),entity_id uuid,status text,start_date date,end_date date,booking_billing_kind text,booking_service_ids uuid[] not null default '{}');
  create table public.insurance_plans(id uuid primary key default gen_random_uuid(),contract_id uuid);
  create table public.insurance_plan_service_rules(plan_id uuid,service_id uuid);
  create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),contract_id uuid,name text,version int,status text,valid_from date,valid_to date,fallback text,deleted_at timestamptz);
  create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid,service_id uuid,fixed_price numeric,discount_percent numeric);
  create table clinic_prices.contract_price_rules(contract_id uuid);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),pricing_service_id uuid,code text,price numeric,active boolean default true);
  create function clinic_prices.service_group(p uuid) returns text language sql as $$select 'emergency'$$;
  create function clinic_reception.payer_price(c uuid,s uuid,d date) returns jsonb language sql as $$select jsonb_build_object('price',150,'blocked',false)$$;
  -- resolve stand-in: entity name decides
  create function clinic_prices.resolve(p_service uuid,p_base numeric,p_date date,p_contract uuid) returns jsonb language plpgsql as $$
  declare n text; begin select e.name into n from public.contracting_entity_contracts c join public.contracting_entities e on e.id=c.entity_id where c.id=p_contract;
   if n='REFUSE' then raise exception 'الخدمة مش في عقد الجهة — الاستقبال هيأكد'; end if;
   if n='BLOCK' then return jsonb_build_object('price',null); end if;
   return jsonb_build_object('price',round(p_base*0.9,2),'coverage',80); end $$;
  insert into public.pricing_services(code,name,base_price) values('0001432','تركيب محلول غير شامل المستلزمات',150),('0000175','محلول وريدي',100),('0000999','تركيب أنبوبة حنجرية (غير شامل المستلزمات)',300),('0000001','كشف',200);`);
 const ps=Object.fromEntries((await q('select code,id from public.pricing_services')).map(r=>[r.code,r.id]));
 const mk=async(name,ids)=>(await q("with e as (insert into public.contracting_entities(name) values($1) returning id) insert into public.contracting_entity_contracts(entity_id,status,start_date,booking_billing_kind,booking_service_ids) select id,'active','2026-01-01','insurer',$2::uuid[] from e returning id",[name,ids]))[0].id;
 const OK=await mk('OK',[ps['0000175'],ps['0000001']]),OK2=await mk('OK2',[ps['0000999']]),REF=await mk('REFUSE',[ps['0000175']]),BLK=await mk('BLOCK',[ps['0000999']]),
  NONE=await mk('NONE',[ps['0000001']]),HAS=await mk('HAS',[ps['0000175'],ps['0001432']]);
 const arr=async c=>(await q('select booking_service_ids b from public.contracting_entity_contracts where id=$1',[c]))[0].b;
 const before={};for(const c of [OK,OK2,REF,BLK,NONE,HAS])before[c]=await arr(c);
 // read-only: runs, changes nothing
 await db.exec(RO);for(const c of Object.keys(before))assert.deepEqual(await arr(c),before[c],'read-only changed nothing');
 // apply as shipped (ROLLBACK): nothing left
 await db.exec(AP);for(const c of Object.keys(before))assert.deepEqual(await arr(c),before[c],'dry run left nothing');
 assert.equal((await q("select to_regclass('clinic_prices.er_infusion_0001432_backup') t"))[0].t,null);
 // apply with COMMIT
 await db.exec(commit(AP));
 for(const c of [OK,OK2])assert.deepEqual(await arr(c),[...before[c],ps['0001432']],'added where it prices');
 for(const c of [REF,BLK,NONE,HAS])assert.deepEqual(await arr(c),before[c],'untouched: refuses / blocked / no sibling / already has it');
 const bk=await q('select contract_id,resolved from clinic_prices.er_infusion_0001432_backup order by contract_id');
 assert.deepEqual(bk.map(r=>r.contract_id).sort(),[OK,OK2].sort());assert.equal(bk[0].resolved.price,135,'the contract price (rules / list), not invented');
 await assert.rejects(()=>db.exec(commit(AP)),/اتطبّق قبل كده/);await db.exec('rollback');
 // rollback with COMMIT
 await db.exec(commit(RB));for(const c of Object.keys(before))assert.deepEqual(await arr(c),before[c],'rollback restores every array');
 assert.equal((await q("select to_regclass('clinic_prices.er_infusion_0001432_backup') t"))[0].t,null);
 console.log('PASS 0001432 into the contracts with its ER siblings: read-only and dry run change nothing; COMMIT adds it only where resolve() prices it (refused / blocked / no sibling / already there untouched), backup + second run refused; rollback removes exactly it');
})().catch(e=>{console.error(e);process.exit(1);});
