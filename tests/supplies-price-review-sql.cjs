// ci:fast
// 20261228180000 supplies price review on PGlite with the REAL receiving function, fixed-price migration and rounding rule:
// a purchase never changes a supply's price; it waits for approval by the general / financial manager; medicines unchanged.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID:id}=require('crypto');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const rd=f=>fs.readFileSync(f,'utf8'),cut=(src,a,b)=>src.slice(src.indexOf(a),src.indexOf(b,src.indexOf(a)));
 const loc=rd('supabase/migrations/202610160003_inventory_locations_transfers.sql'),round=rd('supabase/migrations/20261223100000_unit_price_rounding.sql');
 const M=rd('supabase/migrations/20261228180000_supplies_price_review.sql'),R=rd('supabase/rollbacks/20261228180000_supplies_price_review.rollback.sql');
 const fixed=rd('supabase/migrations/20261127280000_inventory_fixed_sale_price.sql');
 const C='00000000-0000-4000-8000-000000000001';
 await db.exec(`create role authenticated;create role anon;create schema auth;create schema clinic_finance;create schema clinic_prices;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table admins(id uuid primary key,user_id uuid,name text,role text,active boolean default true);
  create function my_admin_id() returns uuid language sql stable security definer as $$select id from admins where user_id=auth.uid()$$;
  create function has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from admins where user_id=auth.uid() and role=r)$$;
  create function inventory_is_manager() returns boolean language sql stable security definer as $$select has_role('super_admin') or has_role('general_manager')$$;
  create function inventory_location_can(l uuid,a text) returns boolean language sql stable as $$select public.inventory_is_manager() or public.has_role('storekeeper')$$;
  create table inventory_items(id uuid primary key default gen_random_uuid(),sku text,name text,category text default 'عام',base_unit text default 'قطعة',units_per_pack numeric not null default 1,track_lots boolean default false,active boolean default true,markup_percent numeric(12,4) not null default 0,current_sale_price numeric(14,2) not null default 0,use_standard_markup boolean not null default false,max_sale_price numeric(14,2),updated_at timestamptz default now(),pricing_kind text not null default 'supply' constraint inventory_items_pricing_kind_check check(pricing_kind in ('supply','medicine','shortage')));
  create table inventory_locations(id uuid primary key,name text,is_main boolean default true);
  insert into inventory_locations values('${C}','المخزن المركزي',true);
  create table inventory_requests(id uuid primary key,request_type text,status text,supplier_name text default '',completed_at timestamptz);
  create table inventory_request_lines(id uuid primary key default gen_random_uuid(),request_id uuid,item_id uuid,quantity numeric,package_cost numeric,received_quantity numeric default 0);
  create table inventory_lots(id uuid primary key default gen_random_uuid(),item_id uuid,lot_number text,expiry_date date,received_quantity numeric,unit_cost numeric,supplier_name text,created_by uuid);
  create table inventory_movements(id uuid primary key default gen_random_uuid(),item_id uuid,location_id uuid default '${C}',lot_id uuid,movement_type text,quantity_delta numeric,unit_cost numeric,unit_sale_price numeric,margin_percent numeric,reference_type text,reference_id uuid,note text,created_by uuid);
  create table inventory_price_history(id bigserial,item_id uuid,previous_price numeric,new_price numeric,previous_markup numeric,new_markup numeric,changed_by uuid);
  create table inventory_audit_events(id bigserial,entity_id uuid,kind text,actor_id uuid,detail text);
  create function clinic_finance.inventory_highest_purchase(p uuid) returns numeric language sql stable security definer as $$select max(unit_cost) from public.inventory_movements where item_id=p and movement_type='receipt' and reference_type='purchase'$$;
  create function inventory_set_pricing_kind(uuid,text,numeric) returns jsonb language sql as $$select '{}'::jsonb$$;
  create function inventory_pricing_list() returns jsonb language sql as $$select '[]'::jsonb$$;
  create table clinic_prices.unit_rounding(only_row boolean primary key default true,direction text);insert into clinic_prices.unit_rounding values(true,'nearest');`);
 await db.exec(round.slice(round.indexOf('create function clinic_prices.round_unit'),round.indexOf('$$;',round.indexOf('create function clinic_prices.round_unit'))+3));
 // the fixed-price migration without its owner-named items block
 await db.exec(fixed.slice(fixed.indexOf('alter table public.inventory_items drop constraint'),fixed.indexOf('-- the three items the owner named')));
 await db.exec(cut(loc,'create or replace function public.inventory_receive_request','\nend $$;')+'\nend $$;');
 await db.exec(`alter function public.inventory_receive_request(uuid,jsonb,text) set schema clinic_finance;alter function clinic_finance.inventory_receive_request(uuid,jsonb,text) rename to supplier_receive_base;`);
 const before=(await one("select md5(pg_get_functiondef('clinic_finance.supplier_receive_base(uuid,jsonb,text)'::regprocedure)||pg_get_functiondef('public.inventory_set_fixed_price(uuid,numeric)'::regprocedure)) h")).h;
 await db.exec(M);
 const P={};for(const r of ['general_manager','financial_manager','storekeeper','reception']){P[r]={a:id(),u:id()};await q('insert into admins values($1,$2,$3,$4,true)',[P[r].a,P[r].u,r,r]);}
 const as=async(w,fn)=>{await db.exec('begin');try{await q("select set_config('request.jwt.claim.sub',$1,true)",[P[w].u]);const x=await fn();await db.exec('commit');return x;}catch(e){await db.exec('rollback');throw e;}};
 const item=async(name,price,extra={})=>(await one('insert into inventory_items(name,markup_percent,current_sale_price,pricing_kind,category,max_sale_price) values($1,$2,$3,$4,$5,$6) returning id',[name,extra.markup??35,price,extra.kind||'supply',extra.category||'عام',extra.max||null])).id;
 const buy=async(it,cost,qty=100,who='storekeeper')=>{const r=id();await q("insert into inventory_requests(id,request_type,status) values($1,'purchase','approved')",[r]);await q('insert into inventory_request_lines(request_id,item_id,quantity,package_cost) values($1,$2,$3,$4)',[r,it,qty,cost]);
  await as(who,()=>q('select clinic_finance.supplier_receive_base($1,$2,$3)',[r,JSON.stringify([{item_id:it,quantity:qty,package_cost:cost}]),'']));};
 const price=async it=>+(await one('select current_sale_price p from inventory_items where id=$1',[it])).p;
 const call=(w,action,payload={})=>as(w,async()=>(await one('select public.supply_price_review($1,$2) r',[action,JSON.stringify(payload)])).r);
 const A=await item('a',5),B=await item('b',0),MED=await item('m',30,{kind:'medicine',markup:0}),PH=await item('p',9,{max:9}),DEN=await item('d',10,{category:'أسنان',markup:20});
 await buy(A,2.4);await buy(B,260,4);await buy(MED,38);await buy(PH,3);await buy(DEN,14);
 assert.equal(await price(A),5,'priced supply keeps its price');assert.equal(await price(B),0,'no price until approved');assert.equal(await price(DEN),10);
 assert.equal(await price(MED),38,'medicine follows the purchase as before');
 assert.equal((await call('financial_manager','count')).count,3,'medicine and pharmacy-price items are not queued');
 for(const w of ['storekeeper','reception'])await assert.rejects(call(w,'list'),/للمدير العام أو المدير المالي/);
 await assert.rejects(as('financial_manager',()=>q('select public.inventory_set_fixed_price($1,7)',[A])),/لمسؤول المخزن/,'the setter itself stays closed to the FM');
 let L=await call('financial_manager','list');const by=x=>L.find(r=>r.item_id===x);
 assert.deepEqual([+by(A).percent,+by(A).suggested_price],[150,6]);assert.deepEqual([+by(B).percent,+by(B).suggested_price],[40,364]);
 assert.deepEqual([by(DEN).dental,+by(DEN).percent,+by(DEN).suggested_price],[true,20,16.75],'dental: its own %, quarter rounding (16.80)');
 const pc=async cost=>+(await one('select percent from clinic_finance.supply_price_tiers where min_cost<=$1 order by min_cost desc limit 1',[cost])).percent;
 assert.deepEqual([await pc(4.99),await pc(5),await pc(49.99),await pc(50),await pc(199.99),await pc(200)],[150,100,100,75,75,40],'Dr. Dina\'s percentages');
 assert.equal((await call('storekeeper','pack',{item_id:A,per_big:100})).saved,true);assert.equal(+(await call('financial_manager','list')).find(r=>r.item_id===A).per_big,100,'box size recorded');
 await assert.rejects(call('reception','pack',{item_id:A,per_big:2}),/لمسؤول المخزن/);
 await assert.rejects(call('financial_manager','approve',{items:[{id:by(A).id,mode:'percent',percent:150,cost:9}]}),/اتغيّر/,'stale cost');
 await assert.rejects(call('financial_manager','approve',{items:[{id:by(A).id,mode:'fixed',price:0,cost:2.4}]}),/أكبر من صفر/);
 assert.equal(await price(A),5,'a refused approval changes nothing');
 assert.equal((await call('financial_manager','approve',{items:[{id:by(A).id,mode:'percent',percent:150,cost:by(A).cost}]})).approved,1);
 assert.equal(await price(A),6);
 await call('general_manager','approve',{items:[{id:by(B).id,mode:'fixed',price:350,cost:by(B).cost}]});assert.equal(await price(B),350);
 assert.equal((await one('select count(*)::int n from inventory_price_history where item_id=$1 and new_price=6',[A])).n,1);
 await assert.rejects(call('general_manager','approve',{items:[{id:by(A).id,mode:'percent',percent:150,cost:2.4}]}),/قبل كده/);
 await buy(A,2.4);assert.equal((await call('general_manager','count')).count,1,'same cost: not queued again');
 await buy(A,3);assert.equal(await price(A),6,'higher cost: price kept');assert.equal((await call('general_manager','count')).count,2);
 await db.exec(R);
 assert.equal((await one("select md5(pg_get_functiondef('clinic_finance.supplier_receive_base(uuid,jsonb,text)'::regprocedure)||pg_get_functiondef('public.inventory_set_fixed_price(uuid,numeric)'::regprocedure)) h")).h,before,'rollback restores both functions');
 assert.equal(await price(A),6,'rollback keeps prices');
 const live=rd('tests/supplies-price-review-live-rollback.sql');
 assert.ok(live.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;'))),'live dry-run carries this migration');assert.ok(/\nrollback;\s*$/.test(live)&&!/\ncommit;/.test(live));
 // the live dry-run's own block runs here too (with a stand-in for the direct supplier invoice) and leaves nothing behind
 await db.exec(`create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  alter table admins add column email text;alter table admins alter column id set default gen_random_uuid();alter table inventory_items add column created_by uuid;
  create table inventory_suppliers(id uuid primary key default gen_random_uuid(),name text,created_by uuid);
  create function public.inventory_direct_invoice(a text,p jsonb) returns jsonb language plpgsql security definer as $$declare r uuid:=gen_random_uuid();x jsonb;begin
   insert into inventory_requests(id,request_type,status) values(r,'purchase','approved');
   for x in select e from jsonb_array_elements(p->'lines') e loop
    insert into inventory_request_lines(request_id,item_id,quantity,package_cost) values(r,(x->>'item_id')::uuid,(x->>'quantity')::numeric,(x->>'package_cost')::numeric);end loop;
   perform clinic_finance.supplier_receive_base(r,p->'lines','');return '{}'::jsonb;end$$;`);
 const count=async()=>(await one('select (select count(*) from inventory_items)||\'/\'||(select count(*) from admins) c')).c,had=await count();
 const out=await db.exec(live),rows=out.map(x=>x.rows).find(x=>x&&x.length&&x[0].chk);
 assert.equal(rows.length,8);assert.deepEqual(rows.filter(x=>!x.ok).map(x=>x.chk),[]);assert.equal(await count(),had,'dry-run keeps nothing');
 console.log('PASS supplies price review SQL');
})().catch(e=>{console.error(e.message);process.exit(1);});
