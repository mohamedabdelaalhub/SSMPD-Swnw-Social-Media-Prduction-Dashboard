// ci:fast
// «منع السعر صفر» (20261220090000): Line 1 — a patient-billable item's reception / inventory price never drops from > 0 to 0 (the sync_stock
// formula and the mirror are the paths that did it), logged in price_zero_events; free items unchanged; a pharmacy ceiling below the old
// price wins. Line 2 — an order's issue of an item the patient pays for while its price is 0 is refused «سعر الصنف غير محدد — راجع المخزن»
// (execute → source = the order; «مستلزمات الزيارة» add → source = visit_supply_adds), free / marked-free / returns / non-order movements
// pass. Line 3 — the read-only list, inventory manager only. Rerun refused, exact rollback, then the whole live dry-run file runs here.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const MIG='supabase/migrations/20261220090000_zero_price_guard.sql',RB='supabase/rollbacks/20261220090000_zero_price_guard.rollback.sql';
const STANDINS=`create role anon;create role authenticated;create schema auth;create schema clinic_reception;
 create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
 create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
 create function public.my_admin_id() returns uuid language sql stable security definer as $$
   select id from public.admins where user_id::text=nullif(current_setting('request.jwt.claim.sub',true),'') and active $$;
 grant execute on function public.my_admin_id() to authenticated;
 create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text);
 create table clinic_reception.locations(id uuid primary key default gen_random_uuid(),workspace_id uuid);
 create table clinic_reception.services(id uuid primary key default gen_random_uuid());
 create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,service_id uuid,created_at timestamptz default now());
 create table public.inventory_items(id uuid primary key default gen_random_uuid(),sku text default 'ITM-'||left(gen_random_uuid()::text,6),name text,category text,
   base_unit text,markup_percent numeric,current_sale_price numeric(14,2),patient_billable boolean not null default false,track_lots boolean,pending_review boolean,
   created_by uuid,active boolean default true,max_sale_price numeric(14,2));
 create table public.inventory_lots(id uuid primary key default gen_random_uuid(),item_id uuid,unit_cost numeric);
 create table clinic_reception.items(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,code text not null,name text not null,unit text not null,
   markup numeric(8,4) not null,sale_price numeric(14,2) not null default 0,highest_cost numeric(14,4) not null default 0,inventory_item_id uuid,
   patient_billable boolean not null default false,unique(workspace_id,code));
 create function clinic_reception.items_billable_from_inventory() returns trigger language plpgsql as $$ begin
   select i.patient_billable into new.patient_billable from public.inventory_items i where i.id=new.inventory_item_id;
   new.patient_billable:=coalesce(new.patient_billable,false); return new; end $$;
 create trigger items_billable_from_inventory before insert or update of inventory_item_id on clinic_reception.items for each row execute function clinic_reception.items_billable_from_inventory();
 create function clinic_reception.mirror_item_price() returns trigger language plpgsql as $$ begin
   if new.inventory_item_id is not null and exists(select 1 from clinic_reception.workspaces where id=new.workspace_id and mode='live') and new.sale_price is distinct from old.sale_price then
     update public.inventory_items set current_sale_price=new.sale_price where id=new.inventory_item_id; end if; return new; end $$;
 create trigger reception_item_price_bridge after update on clinic_reception.items for each row execute function clinic_reception.mirror_item_price();
 -- the sync_stock price line (20261017044739 line 92), as it is
 create function clinic_reception.sync_stock(p_workspace uuid) returns void language sql as $$
   update clinic_reception.items rx set highest_cost=greatest(rx.highest_cost,coalesce((select max(unit_cost) from public.inventory_lots where item_id=rx.inventory_item_id),0)),
     sale_price=round(greatest(rx.highest_cost,coalesce((select max(unit_cost) from public.inventory_lots where item_id=rx.inventory_item_id),0))*(1+rx.markup/100),2)
    where rx.workspace_id=p_workspace and rx.inventory_item_id is not null $$;
 create table clinic_reception.service_billing(workspace_id uuid,service_id uuid,item_id uuid,billable boolean not null,updated_by uuid,primary key(service_id,item_id));
 create table clinic_reception.visit_supply_adds(id uuid primary key default gen_random_uuid(),order_id uuid);
 create table clinic_reception.lots(id uuid primary key default gen_random_uuid());
 create table clinic_reception.movements(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,item_id uuid not null references clinic_reception.items(id),
   location_id uuid not null,lot_id uuid not null references clinic_reception.lots(id),kind text not null,quantity numeric(14,3) not null,unit_cost numeric not null,
   sale_price numeric default 0,source_id uuid,actor_id uuid not null,created_at timestamptz default now());
 create function clinic_reception.billing_editor() returns boolean language sql stable security definer as $$
   select coalesce((select role in ('super_admin','general_manager') from public.admins where id=public.my_admin_id()),false) $$;
 create function public.ro_wall_attach() returns integer language sql as $$ select 0 $$;
 revoke all on schema clinic_reception from public, authenticated;`;
(async()=>{
 const db=new PGlite();const q=async(s,a)=>(await db.query(s,a||[])).rows;
 await db.exec(STANDINS);
 const [ws]=await q("insert into clinic_reception.workspaces(mode) values('live') returning id");const W=ws.id;
 const [lc]=await q('insert into clinic_reception.locations(workspace_id) values($1::uuid) returning id',[W]);
 const [lt]=await q('insert into clinic_reception.lots default values returning id');
 const [sv]=await q('insert into clinic_reception.services default values returning id');
 const [od]=await q('insert into clinic_reception.orders(workspace_id,service_id) values($1::uuid,$2::uuid) returning id',[W,sv.id]);
 const [ad]=await q("insert into public.admins(user_id,role) values(gen_random_uuid(),'super_admin') returning id,user_id");
 const [pu]=await q("insert into public.admins(user_id,role) values(gen_random_uuid(),'page_manager') returning id,user_id");
 const item=async(tag,billable,price)=>{const [ii]=await q('insert into public.inventory_items(name,current_sale_price,patient_billable) values($1::text,$2::numeric,$3::boolean) returning id',[tag,price,billable]);
   const [rx]=await q("insert into clinic_reception.items(workspace_id,code,name,unit,markup,sale_price,inventory_item_id) values($1::uuid,$2::text,$2::text,'pc',20,$3::numeric,$4::uuid) returning id",[W,tag,price,ii.id]);
   return {inv:ii.id,rx:rx.id};};
 const BI=await item('billableInv',true,30);await q('update clinic_reception.items set sale_price=0 where id=$1::uuid',[BI.rx]);await q('update public.inventory_items set current_sale_price=30 where id=$1::uuid',[BI.inv]);
 const B=await item('billable15',true,15),F=await item('free15',false,15),B0=await item('billable0',true,0),F0=await item('free0',false,0);
 const rxp=async id=>+(await q('select sale_price from clinic_reception.items where id=$1::uuid',[id]))[0].sale_price;
 const invp=async id=>+(await q('select current_sale_price from public.inventory_items where id=$1::uuid',[id]))[0].current_sale_price;
 const issue=async(rx,qty,src)=>{try{await q("insert into clinic_reception.movements(workspace_id,item_id,location_id,lot_id,kind,quantity,unit_cost,source_id,actor_id) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,'included',$5::numeric,0,$6::uuid,$7::uuid)",[W,rx,lc.id,lt.id,qty,src,ad.id]);return '';}catch(e){return e.message;}};
 // before: the bug
 await q('select clinic_reception.sync_stock($1::uuid)',[W]);
 assert.equal(await rxp(B.rx),0,'before: sync_stock writes 0 for an item with no lots');assert.equal(await invp(B.inv),0,'before: the mirror copies 0 to inventory');
 assert.equal(await issue(B.rx,-1,od.id),'','before: a billable item at 0 goes out free');
 await q('update clinic_reception.items set sale_price=15 where id=$1::uuid',[B.rx]);await q('update clinic_reception.items set sale_price=15 where id=$1::uuid',[F.rx]);
 await db.exec(fs.readFileSync(MIG,'utf8'));
 // Line 1
 assert.equal(await rxp(BI.rx),30,'one-time: a billable reception row at 0 takes its inventory price');
 assert.equal((await q("select count(*)::int n from clinic_reception.price_zero_events where source='inventory_fallback' and reception_item_id=$1::uuid",[BI.rx]))[0].n,1,'one-time logged');
 await q('select clinic_reception.sync_stock($1::uuid)',[W]);
 assert.equal(await rxp(B.rx),15,'sync_stock keeps the billable price');assert.equal(await invp(B.inv),15,'inventory keeps it too (the mirror saw no change)');
 assert.equal(await rxp(F.rx),0,'free item still follows the formula');assert.equal(await rxp(BI.rx),30,'sync_stock keeps the inventory price');
 assert.equal(await rxp(B0.rx),0,'no price anywhere → stays 0 (Line 2 refuses it)');
 const NI=await item('newInv',true,0);await q('update public.inventory_items set current_sale_price=40 where id=$1::uuid',[NI.inv]);
 const [nr]=await q("insert into clinic_reception.items(workspace_id,code,name,unit,markup,sale_price,inventory_item_id) values($1::uuid,'new2','new2','pc',0,0,$2::uuid) returning sale_price",[W,NI.inv]);assert.equal(+nr.sale_price,40,'a new billable row at 0 takes the inventory price');
 const [ev]=await q("select count(*)::int n from clinic_reception.price_zero_events where reception_item_id=$1::uuid and source='reception_items' and kept_price=15",[B.rx]);assert.equal(ev.n,1,'logged');
 await q('insert into public.inventory_lots(item_id,unit_cost) values($1::uuid,20)',[B.inv]);await q('select clinic_reception.sync_stock($1::uuid)',[W]);
 assert.equal(await rxp(B.rx),24,'a real cost still reprices it (20 × 1.2)');assert.equal(await invp(B.inv),24,'mirrored');
 await q('update public.inventory_items set current_sale_price=null where id=$1::uuid',[B.inv]);assert.equal(await invp(B.inv),24,'inventory null refused for billable');
 await q('update public.inventory_items set current_sale_price=0 where id=$1::uuid',[F.inv]);assert.equal(await invp(F.inv),0,'free inventory item may go to 0');
 await q('update public.inventory_items set max_sale_price=10 where id=$1::uuid',[B0.inv]);await q('update public.inventory_items set current_sale_price=12 where id=$1::uuid',[B0.inv]);
 await q('update public.inventory_items set max_sale_price=5,current_sale_price=0 where id=$1::uuid',[B0.inv]);assert.equal(await invp(B0.inv),0,'a ceiling below the old price wins');
 await q('update public.inventory_items set max_sale_price=null where id=$1::uuid',[B0.inv]);
 // Line 2
 assert.match(await issue(B0.rx,-1,od.id),/^سعر الصنف غير محدد — راجع المخزن \(«billable0»\)/,'execute path refused');
 const [va]=await q('insert into clinic_reception.visit_supply_adds(order_id) values($1::uuid) returning id',[od.id]);
 assert.match(await issue(B0.rx,-1,va.id),/سعر الصنف غير محدد/,'visit supplies add path refused');
 assert.equal(await issue(F0.rx,-1,od.id),'','free item at 0 passes');
 assert.equal(await issue(B0.rx,2,od.id),'','a return passes');
 assert.equal(await issue(B0.rx,-1,gen()),'','a non-order source passes');
 assert.equal(await issue(B0.rx,-1,null),'','no source passes');
 assert.equal(await issue(B.rx,-1,od.id),'','a priced billable item passes');
 await q('insert into clinic_reception.service_billing(workspace_id,service_id,item_id,billable,updated_by) values($1::uuid,$2::uuid,$3::uuid,false,$5::uuid),($1::uuid,$2::uuid,$4::uuid,true,$5::uuid)',[W,sv.id,B0.rx,F0.rx,ad.id]);
 assert.equal(await issue(B0.rx,-1,od.id),'','marked free for the service passes');
 assert.match(await issue(F0.rx,-1,od.id),/سعر الصنف غير محدد/,'marked billable for the service at 0 refused');
 // Line 3
 const as=async(u,s)=>{await db.exec(`set request.jwt.claim.sub='${u}';set role authenticated`);try{return (await q(s))[0];}catch(e){return {error:e.message};}finally{await db.exec("reset role;reset request.jwt.claim.sub");}};
 const L=await as(ad.user_id,'select public.inventory_items_without_price() v');assert.ok(!L.error,L.error);
 const ids=L.v.map(r=>r.id);assert.ok(ids.includes(B0.inv),'listed: billable at 0');assert.ok(!ids.includes(F0.inv)&&!ids.includes(B.inv),'not listed: free / priced');
 assert.match((await as(pu.user_id,'select public.inventory_items_without_price() v')).error||'',/لمسؤول المخزن/,'page manager refused');
 assert.match((await as(ad.user_id,'select count(*) from clinic_reception.price_zero_events')).error||'',/permission denied/,'the log is not readable directly');
 // rerun refused, rollback
 let e=null;try{await db.exec(fs.readFileSync(MIG,'utf8'));}catch(x){e=x;}assert.match(e&&e.message,/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await q("select count(*)::int n from pg_trigger where tgname in ('zzzz_reception_price_keep','zzzz_inventory_price_keep','reception_price_missing_guard')"))[0].n,0,'rollback: triggers gone');
 assert.equal(await issue(B0.rx,-1,od.id),'','rollback: the old behaviour');
 // the live dry-run file, whole
 const db2=new PGlite();await db2.exec(STANDINS);
 await db2.exec(`insert into clinic_reception.workspaces(mode) values('live');insert into clinic_reception.locations(workspace_id) select id from clinic_reception.workspaces;
   insert into clinic_reception.services default values;insert into clinic_reception.orders(workspace_id,service_id) select w.id,s.id from clinic_reception.workspaces w,clinic_reception.services s;`);
 const res=await db2.exec(fs.readFileSync('tests/zero-price-guard-live-rollback.sql','utf8'));
 const rows=res.filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;
 for(const r of rows)assert.equal(r.ok,true,r.chk+' → '+r.detail);
 assert.equal(rows.length,16,'live rows');
 console.log('PASS zero price guard sql: sync_stock/mirror keep billable prices (logged), free items + real costs + ceiling unchanged, execute/add refused at 0, free/marked-free/returns/non-order pass, list gated, rerun refused, rollback, live file '+rows.length+' rows');
 process.exit(0);
 function gen(){return '00000000-0000-4000-8000-000000000001';}
})().catch(e=>{console.error(e);process.exit(1);});
