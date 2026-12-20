// ci:fast
// 20261220110000 simple store-to-store transfers (owner «موافق على التلاتة»): (a) same branch → one approval by the source storekeeper, two
// branches → storekeeper + manager, never the requester; (b) dispatch on the last required approval, earliest expiry first; (c) any receive staff of
// the destination confirms (not the dispatcher), one tap or per line with a reason; the orange inbox rows (approval / «وصلك نقل» / «تم استلام
// النقل»). PGlite over stand-ins shaped like the live tables with the REAL transfer functions of 202610160003 copied from that file (claims + role
// authenticated, no USAGE on the private schema): the live dry-run file runs here as written (every check true), the central store counts as the
// same branch, re-run refused, exact rollback (a transfer with no named receiver gets the one who received it, else the requester).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261220110000_store_transfer_simple.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261220110000_store_transfer_simple.rollback.sql','utf8');
const L=fs.readFileSync('tests/store-transfer-simple-live-rollback.sql','utf8'),OLD=fs.readFileSync('supabase/migrations/202610160003_inventory_locations_transfers.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/rollback;\s*$/.test(L));
assert.ok(body.trimEnd().endsWith("perform public.ro_wall_attach(); end if; end $$;"),'a new table → ro_wall_attach at the end');
function real(name){const i=OLD.indexOf('create or replace function public.'+name+'(');assert.ok(i>=0,name);const j=OLD.indexOf('$$;',OLD.indexOf('$$',OLD.indexOf(' as $$',i)+6)-2);return OLD.slice(i,OLD.indexOf('$$;',i+20)+3);}
const REAL=['inventory_location_can','inventory_transfer_can_view','inventory_create_transfer','inventory_review_transfer','inventory_allocate_at','inventory_dispatch_transfer','inventory_receive_transfer'].map(real).join('\n');
async function fresh(){const db=new PGlite();
 await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_finance;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
  create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
  create function public.inventory_is_manager() returns boolean language sql stable security definer set search_path=public as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
  create table public.inventory_branches(id uuid primary key default gen_random_uuid(),name text not null unique,active boolean not null default true,created_at timestamptz default now());
  create table public.inventory_locations(id uuid primary key default gen_random_uuid(),branch_id uuid references public.inventory_branches(id),name text not null,kind text not null check(kind in ('central','substore')),
   active boolean not null default true,created_at timestamptz not null default now(),check((kind='central' and branch_id is null) or (kind='substore' and branch_id is not null)));
  create table public.inventory_location_staff(location_id uuid not null references public.inventory_locations(id),admin_id uuid not null references public.admins(id),
   responsibility text not null check(responsibility in ('senior_nursing','storekeeper','manager','receiver','counter')),primary key(location_id,admin_id,responsibility));
  create table public.inventory_items(id uuid primary key default gen_random_uuid(),sku text,name text not null,base_unit text not null default 'وحدة',pricing_kind text not null default 'supply',
   active boolean not null default true,created_by uuid,created_at timestamptz default now());
  create table public.inventory_lots(id uuid primary key default gen_random_uuid(),item_id uuid not null references public.inventory_items(id),lot_number text not null default '',expiry_date date,
   received_quantity numeric not null check(received_quantity>0),unit_cost numeric not null default 0,created_by uuid);
  create table public.inventory_movements(id uuid primary key default gen_random_uuid(),item_id uuid not null references public.inventory_items(id),location_id uuid not null references public.inventory_locations(id),
   lot_id uuid references public.inventory_lots(id),movement_type text not null check(movement_type in ('receipt','issue','sale','count_adjustment','return','opening_balance','waste','expired','transfer_out','transfer_in')),
   quantity_delta numeric(14,3) not null check(quantity_delta<>0),unit_cost numeric(14,2) not null default 0,reference_type text not null default '',reference_id uuid,created_by uuid not null references public.admins(id),
   note text not null default '',created_at timestamptz not null default now());
  create table public.inventory_transfers(id uuid primary key default gen_random_uuid(),source_id uuid not null references public.inventory_locations(id),destination_id uuid not null references public.inventory_locations(id),
   requested_by uuid not null references public.admins(id),receiver_id uuid not null references public.admins(id),status text not null default 'pending' check(status in ('pending','approved','rejected','in_transit','received','discrepancy')),
   storekeeper_by uuid references public.admins(id),manager_by uuid references public.admins(id),storekeeper_at timestamptz,manager_at timestamptz,dispatched_by uuid references public.admins(id),dispatched_at timestamptz,
   received_by uuid references public.admins(id),received_at timestamptz,note text not null default '',created_at timestamptz not null default now(),
   check(source_id<>destination_id),check(storekeeper_by is null or manager_by is null or storekeeper_by<>manager_by));
  create table public.inventory_transfer_lines(id uuid primary key default gen_random_uuid(),transfer_id uuid not null references public.inventory_transfers(id),item_id uuid not null references public.inventory_items(id),quantity numeric(14,3) not null check(quantity>0));
  create table public.inventory_transfer_allocations(id uuid primary key default gen_random_uuid(),line_id uuid not null references public.inventory_transfer_lines(id),lot_id uuid references public.inventory_lots(id),
   quantity numeric(14,3) not null check(quantity>0),received_quantity numeric(14,3) check(received_quantity>=0 and received_quantity<=quantity),unit_cost numeric not null check(unit_cost>=0));
  create table public.inventory_audit_events(id bigint generated always as identity primary key,entity_id uuid not null,kind text not null,actor_id uuid not null references public.admins(id),detail text not null default '',created_at timestamptz not null default now());
  ${REAL}
  -- the inbox before this file: base audience (finance roles) + narrow store staff (aud6) + the inv_transfer rows of batch 4 (same lane rule)
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
  declare me uuid:=public.my_admin_id();fin boolean;nar boolean;x jsonb;n int;begin
   if me is null then return jsonb_build_object('visible',false);end if;
   fin:=public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager');
   nar:=exists(select 1 from public.inventory_location_staff s join public.inventory_locations l on l.id=s.location_id and l.active where s.admin_id=me and s.responsibility in ('storekeeper','manager'));
   if not fin and not nar then return jsonb_build_object('visible',false);end if;
   select coalesce(jsonb_agg(jsonb_build_object('source','inv_transfer','kind',t.lane,'lane',t.lane,'id',t.id,'mine',t.requested_by=me,'approve_blocked',null,'other_signed',t.storekeeper_by is not null or t.manager_by is not null,
     'rpc','inventory_review_transfer','action',t.lane) order by t.created_at),'[]'::jsonb) into x
    from (select tr.*,case when tr.storekeeper_by is null and tr.manager_by is distinct from me and public.inventory_location_can(tr.source_id,'storekeeper') then 'storekeeper'
      when tr.manager_by is null and tr.storekeeper_by is distinct from me and (public.inventory_location_can(tr.source_id,'manager') or public.inventory_location_can(tr.destination_id,'manager')) then 'manager' end lane
      from public.inventory_transfers tr where tr.status='pending') t where t.lane is not null;
   if fin then x:=jsonb_build_array(jsonb_build_object('source','fin_request','id','f1','mine',false))||x;end if;
   select count(*) into n from jsonb_array_elements(x) e where not coalesce((e->>'mine')::boolean,false);
   return jsonb_build_object('visible',true,'narrow',not fin,'requests',x,'shifts','[]'::jsonb,'counts',jsonb_build_object('requests',n,'total',n+case when fin then 2 else 0 end));end$$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;grant execute on function public.clinic_review_inbox() to service_role;
  revoke all on function public.inventory_create_transfer(uuid,uuid,uuid,jsonb,text) from public,anon;grant execute on function public.inventory_create_transfer(uuid,uuid,uuid,jsonb,text) to authenticated;grant execute on function public.inventory_create_transfer(uuid,uuid,uuid,jsonb,text) to service_role;
  revoke all on function public.inventory_review_transfer(uuid,text,boolean,text) from public,anon;grant execute on function public.inventory_review_transfer(uuid,text,boolean,text) to authenticated;grant execute on function public.inventory_review_transfer(uuid,text,boolean,text) to service_role;
  revoke all on function public.inventory_receive_transfer(uuid,jsonb,text) from public,anon;grant execute on function public.inventory_receive_transfer(uuid,jsonb,text) to authenticated;grant execute on function public.inventory_receive_transfer(uuid,jsonb,text) to service_role;
  revoke all on schema clinic_finance from public,authenticated;`);
 return db;}
const FN="select md5(string_agg(pg_get_functiondef(p.oid)||coalesce(p.proacl::text,''),'|' order by p.proname)) m from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in ('inventory_create_transfer','inventory_review_transfer','inventory_receive_transfer','clinic_review_inbox')";
(async()=>{
 {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
  for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' '+r.detail);assert.ok(rows.find(r=>r.chk==='999 all checks'));
  for(let c=0;c<=14;c++)assert.ok(rows.some(r=>r.chk.startsWith(String(c).padStart(2,'0')+' ')),'live check '+c+' present');
  assert.ok(!rows.some(r=>r.chk.startsWith('98 ')),'no block error');
  assert.equal((await db.query("select count(*)::int n from public.inventory_transfers")).rows[0].n,0,'live file keeps nothing');
  assert.equal((await db.query("select to_regprocedure('public.inventory_confirm_transfer(uuid,jsonb,text)') x")).rows[0].x,null);await db.close();}
 const db=await fresh();const before=(await db.query(FN)).rows[0].m;
 const keeper='00000000-0000-0000-0000-000000000801',recv='00000000-0000-0000-0000-000000000802',ids={b:'00000000-0000-4000-8000-000000000002'};
 await db.exec(`insert into public.inventory_branches(id,name) values('${ids.b}','الفرع الحالي');insert into public.admins(id,user_id,name,role) values('${keeper}','00000000-0000-0000-0000-000000000901','مخزن','page_manager'),('${recv}','00000000-0000-0000-0000-000000000902','مستلم','page_manager');`);
 await db.exec(`insert into public.inventory_locations(id,branch_id,name,kind) values('00000000-0000-4000-8000-000000000001',null,'المخزن الرئيسي','central'),('00000000-0000-4000-8000-000000000002','${ids.b}','مخزن التمريض','substore');
  insert into public.inventory_location_staff values('00000000-0000-4000-8000-000000000001','${keeper}','storekeeper'),('00000000-0000-4000-8000-000000000002','${recv}','receiver');
  insert into public.inventory_items(id,name,base_unit) values('00000000-0000-0000-0000-000000000061','جوانتي','قطعة');
  insert into public.inventory_movements(item_id,location_id,movement_type,quantity_delta,unit_cost,created_by) values('00000000-0000-0000-0000-000000000061','00000000-0000-4000-8000-000000000001','opening_balance',20,2,'${keeper}');`);
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const as=async(uid,q)=>{await db.exec(`select set_config('request.jwt.claim.sub','${uid}',false)`);await db.exec('set role authenticated');try{return (await db.query(q)).rows[0];}finally{await db.exec('reset role');}};
 // the central store (no branch) counts as the Sono branch (owner 2026-12-20) — a Sono store is the same branch: the receiver asks, the central storekeeper's one approval dispatches
 const t=(await as('00000000-0000-0000-0000-000000000902',`select public.inventory_create_transfer('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002',null,'[{"item_id":"00000000-0000-0000-0000-000000000061","quantity":4}]','') id`)).id;
 const row=(await as('00000000-0000-0000-0000-000000000901',"select e from jsonb_array_elements(public.clinic_review_inbox()->'requests') e where e->>'source'='inv_transfer'")).e;
 assert.equal(row.lane,'storekeeper');assert.equal(row.final,true);assert.equal(row.cross_branch,false);
 await as('00000000-0000-0000-0000-000000000901',`select public.inventory_review_transfer('${t}','storekeeper',true,'') x`);
 assert.equal((await db.query(`select status from public.inventory_transfers where id='${t}'`)).rows[0].status,'in_transit','central → branch store: one approval');
 // central → a store of another branch: two branches (the central store is Sono's)
 await db.exec(`insert into public.inventory_branches(id,name) values('00000000-0000-0000-0000-000000000051','زمزم');insert into public.inventory_locations(id,branch_id,name,kind) values('00000000-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000051','مخزن زمزم','substore');`);
 const tz=(await db.query(`insert into public.inventory_transfers(source_id,destination_id,requested_by,receiver_id,note) values('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000003','${recv}',null,'') returning id`)).rows[0].id;
 assert.equal((await db.query(`select public.inventory_transfer_cross_branch('${tz}') x`)).rows[0].x,true,'central → another branch = two branches');
 await db.exec(`delete from public.inventory_transfers where id='${tz}'`);
 // the old manual dispatch still needs both signatures (nothing loosened there)
 await assert.rejects(()=>as('00000000-0000-0000-0000-000000000901',`select public.inventory_dispatch_transfer('${t}') x`),/الموافقتين/);
 // private helpers are not callable
 await assert.rejects(()=>as('00000000-0000-0000-0000-000000000901',`select public.inventory_transfer_auto_dispatch('${t}') x`),/permission denied/);
 await assert.rejects(()=>as('00000000-0000-0000-0000-000000000901',`select public.inventory_review_transfer_before_simple('${t}','storekeeper',true,'') x`),/permission denied/);
 // rollback: the transfer that names nobody gets the requester; everything else exactly as before
 await db.exec(RB);
 assert.equal((await db.query(FN)).rows[0].m,before,'rollback exact (bodies + grants)');
 assert.equal((await db.query(`select receiver_id from public.inventory_transfers where id='${t}'`)).rows[0].receiver_id,recv);
 assert.equal((await db.query("select attnotnull from pg_attribute where attrelid='public.inventory_transfers'::regclass and attname='receiver_id'")).rows[0].attnotnull,true);
 assert.equal((await db.query("select to_regclass('public.inventory_transfer_seen') x")).rows[0].x,null);
 await db.close();
 console.log('PASS store transfer simple SQL: live file all true on stand-ins (same branch one approval, two branches two, maker refused, auto-dispatch FEFO, receive by any destination staff, one tap / per line + reason, inbox rows, narrow inbox, stock + list), central store = same branch, old dispatch unchanged, helpers private, re-run refused, exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});
