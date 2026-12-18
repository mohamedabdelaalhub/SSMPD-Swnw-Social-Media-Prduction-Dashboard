// PGlite check of docs/ops/2026-12-18-apply-price-list-81.sql with the REAL inventory_set_fixed_price / inventory_set_pricing_kind bodies.
// usage: node docs/ops/2026-12-18-apply-price-list-81.pglite.mjs <funcs.sql extracted from 20261127280000 + 20261122300000> <ids.csv>
import {PGlite} from '@electric-sql/pglite';import fs from 'fs';
const db=new PGlite();const funcs=fs.readFileSync(process.argv[2],'utf8');
const apply=fs.readFileSync('docs/ops/2026-12-18-apply-price-list-81.sql','utf8');const dry=fs.readFileSync('docs/ops/2026-12-18-apply-price-list-81-live-rollback.sql','utf8');
const ids=fs.readFileSync(process.argv[3],'utf8').trim().split('\n').slice(1).map(l=>l.split(',')[0]);
await db.exec(`create schema clinic_finance;create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,name text,role text,active boolean);
insert into public.admins(user_id,name,role,active) values('00000000-0000-4000-8000-0000000000a1','محمد عبدالعال','super_admin',true),('00000000-0000-4000-8000-0000000000a2','موظف مخزن','reception',true);
create function public.my_admin_id() returns uuid language sql stable as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r and active)$$;
create function public.inventory_is_manager() returns boolean language sql stable as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
create function public.inventory_location_can(l uuid,a text) returns boolean language sql as $$select false$$;
create table public.inventory_items(id uuid primary key,sku text,name text,active boolean default true,pricing_kind text,fixed_sale_price numeric(14,2),current_sale_price numeric(14,2),markup_percent numeric,use_standard_markup boolean,patient_billable boolean default false,updated_at timestamptz);
-- verbatim from the inventory migration (live columns: changed_at, not created_at)
create table public.inventory_price_history (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.inventory_items(id),
  previous_price numeric(14,2) not null,
  new_price numeric(14,2) not null,
  previous_markup numeric(8,3) not null,
  new_markup numeric(8,3) not null,
  changed_by uuid not null references public.admins(id),
  changed_at timestamptz not null default now()
);
-- verbatim from the inventory migration
create table public.inventory_audit_events (
 id bigint generated always as identity primary key, entity_id uuid not null, kind text not null,
 actor_id uuid not null references public.admins(id), detail text not null default '', created_at timestamptz not null default now()
);
create table public.cost(item_id uuid primary key,c numeric);
create function clinic_finance.inventory_highest_purchase(i uuid) returns numeric language sql as $$select c from public.cost where item_id=i$$;
create function zz() returns trigger language plpgsql as $$begin if new.pricing_kind='fixed' then new.current_sale_price:=new.fixed_sale_price;new.use_standard_markup:=false;else new.fixed_sale_price:=null;end if;return new;end$$;
create trigger zz_inventory_fixed_price before update on public.inventory_items for each row execute function zz();`);
await db.exec(funcs);
let k=0;for(const id of ids){const kind=['supply','medicine','fixed'][k%3];const cost=2+k;await db.query("insert into public.inventory_items values($1,$2,'صنف',true,$3,$4,$5,$6,$7,false,now())",[id,'ITM-'+k,kind,kind==='fixed'?50:null,kind==='supply'?+(cost*1.35).toFixed(2):kind==='fixed'?50:cost,kind==='supply'?35:0,kind==='supply']);await db.query('insert into public.cost values($1,$2)',[id,cost]);k++;}
const snap=async()=>(await db.query('select id,pricing_kind,fixed_sale_price::text f,current_sale_price::text c,markup_percent::text m,use_standard_markup u from public.inventory_items order by id')).rows;
const before=JSON.stringify(await snap());
// dry-run first: nothing kept
const r0=await db.exec(dry);const chk0=r0.filter(x=>x.rows.length).pop().rows[0];console.log('dry check',chk0);
if(JSON.stringify(await snap())!==before)throw Error('dry-run changed data');
const parts=apply.split('-- ===================== UNDO');const r1=await db.exec(parts[0]);const res=r1.filter(x=>x.rows.length);
console.log('preview rows',res[0].rows.length,'below cost',res[0].rows.filter(r=>r.below_cost).length,'check',res[res.length-1].rows[0]);
try{await db.exec(parts[0]);console.log('RERUN NOT STOPPED');}catch(e){await db.exec('rollback').catch(()=>{});console.log('rerun stopped:',e.message.slice(0,60));}
const undo=parts[1].split('\n').filter(l=>l.startsWith('-- ')&&!l.startsWith('-- --')).map(l=>l.slice(3)).join('\n');const ru=await db.exec(undo);
console.log('moved after undo',ru.filter(x=>x.rows.length).map(x=>x.rows.length));console.log('undo exact:',JSON.stringify(await snap())===before);
