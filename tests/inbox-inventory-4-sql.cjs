// ci:fast
// 20261220010000 batch 4 (inventory) — «للمراجعة النهاردة» lists staff supply requests, purchase / issue requests, store-to-store transfers (the
// lane the caller can still sign), submitted counts and pending imports, each with its EXISTING RPC and the SAME visibility as that RPC. PGlite
// over stand-ins shaped like the live tables (the real store-permission functions copied; claims + role authenticated, no USAGE on the private
// schemas): visibility per role (FM / GM / accountant / page / supervisor / super / storekeeper / store manager), lanes, mine (maker),
// approve_blocked (period closed, unexpired stock short, count incomplete, import missing cost), cost-gated amounts, the live dry-run file runs
// here as written (every check true), re-run refused, a broken part drops itself only, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261220010000_inbox_inventory_4.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261220010000_inbox_inventory_4.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-inventory-4-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/rollback;\s*$/.test(L));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');const C='00000000-0000-4000-8000-000000000001',S=U(52),X=U(53),I1=U(61),I2=U(62);
const ROLES={1:'financial_manager',2:'general_manager',3:'accountant',4:'page_manager',5:'system_supervisor',6:'super_admin',7:'designer',9:'designer'};
async function fresh(){const db=new PGlite();
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_reception;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
  ${Object.entries(ROLES).map(([n,r])=>`insert into public.admins(id,user_id,name,role) values('${U(n)}','${U(900+ +n)}','${r}${n}','${r}');`).join('')}
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
  create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
    if public.my_admin_id() is null then return jsonb_build_object('visible',false);end if;
    return jsonb_build_object('visible',true,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),'counts',jsonb_build_object('requests',1,'total',3));end$$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
  create function clinic_reception.can_see_cost() returns boolean language sql stable security definer as $$select public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin')$$;
  create table clinic_finance.periods(closed_through date primary key);
  create table public.inventory_branches(id uuid primary key,name text);insert into public.inventory_branches values('${U(50)}','فرع 1');
  create table public.inventory_locations(id uuid primary key,branch_id uuid,name text,active boolean default true,created_at timestamptz default now());
  insert into public.inventory_locations values('${C}',null,'المخزن الرئيسي المركزي',true,'2026-01-01'),('${S}','${U(50)}','مخزن التمريض',true,'2026-02-01'),('${X}','${U(50)}','مخزن قديم',false,'2026-03-01');
  create table public.inventory_location_staff(location_id uuid,admin_id uuid,responsibility text);
  insert into public.inventory_location_staff values('${C}','${U(7)}','storekeeper'),('${S}','${U(9)}','manager');
  create table public.inventory_items(id uuid primary key,name text,base_unit text,units_per_pack numeric default 1,active boolean default true,created_at timestamptz default now());
  insert into public.inventory_items values('${I1}','جوانتي','علبة',4,true,'2026-01-01'),('${I2}','قديم','علبة',1,false,'2026-01-02');
  create table public.inventory_lots(id uuid primary key,item_id uuid,expiry_date date);insert into public.inventory_lots values('${U(71)}','${I1}','2020-01-01');
  create table public.inventory_movements(id serial,item_id uuid,location_id uuid,lot_id uuid,quantity_delta numeric,unit_cost numeric);
  insert into public.inventory_movements(item_id,location_id,lot_id,quantity_delta,unit_cost) values('${I1}','${C}',null,10,5),('${I1}','${C}','${U(71)}',50,5);
  create table public.inventory_requests(id uuid primary key default gen_random_uuid(),request_type text,status text default 'pending',requester_id uuid,supplier_name text default '',note text default '',requested_at timestamptz default now(),staff_supply boolean default false,supply_location_id uuid);
  create table public.inventory_request_lines(id uuid primary key default gen_random_uuid(),request_id uuid,item_id uuid,quantity numeric,package_cost numeric default 0,requested_unit_cost numeric);
  create table public.inventory_transfers(id uuid primary key default gen_random_uuid(),source_id uuid,destination_id uuid,requested_by uuid,receiver_id uuid,status text default 'pending',storekeeper_by uuid,manager_by uuid,note text default '',created_at timestamptz default now());
  create table public.inventory_transfer_lines(id uuid primary key default gen_random_uuid(),transfer_id uuid,item_id uuid,quantity numeric);
  create table public.inventory_count_sessions(id uuid primary key default gen_random_uuid(),title text,status text,assigned_to uuid,created_by uuid,submitted_at timestamptz,note text default '',created_at timestamptz default now(),location_id uuid);
  create table public.inventory_count_lines(id uuid primary key default gen_random_uuid(),session_id uuid,item_id uuid,lot_id uuid,system_quantity numeric default 0,counted_quantity numeric);
  create table public.inventory_import_batches(id uuid primary key default gen_random_uuid(),location_id uuid,mode text,as_of timestamptz,fingerprint text,filename text default '',payload jsonb,status text default 'pending',created_by uuid,created_at timestamptz default now());
  -- the real store-permission functions (202610130003 / 202610160003 / 202610160005)
  create function public.inventory_is_manager() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;
  create function public.inventory_can_manage() returns boolean language sql stable security definer as $$select public.inventory_is_manager() or public.has_role('accountant') or public.has_role('financial_manager')$$;
  create function public.inventory_location_can(p_location uuid,p_action text) returns boolean language sql stable security definer as $$
   select exists(select 1 from public.admins a where a.id=public.my_admin_id() and a.active)
   and exists(select 1 from public.inventory_locations l where l.id=p_location and l.active)
   and case when p_action='storekeeper' then exists(select 1 from public.inventory_location_staff where location_id=p_location and admin_id=public.my_admin_id() and responsibility='storekeeper')
   when public.inventory_is_manager() then p_action in ('view','manage','request','receive','count','manager')
   else exists(select 1 from public.inventory_location_staff s where s.location_id=p_location and s.admin_id=public.my_admin_id() and
    case p_action when 'view' then true when 'manage' then s.responsibility in ('storekeeper','manager') when 'manager' then s.responsibility='manager' else false end) end$$;
  create function public.inventory_supply_can_manage(p_location uuid) returns boolean language sql stable security definer as $$select public.inventory_location_can(p_location,'storekeeper') or public.inventory_location_can(p_location,'manage')$$;
  create function public.inventory_location_balance(p_location uuid,p_item uuid,p_lot uuid default null,p_all_lots boolean default true) returns numeric language sql stable security definer as $$
   select coalesce(sum(quantity_delta),0) from public.inventory_movements where location_id=p_location and item_id=p_item and (p_all_lots or lot_id is not distinct from p_lot)$$;
  create function public.inventory_location_cost(p_location uuid,p_item uuid,p_lot uuid default null,p_all_lots boolean default true) returns numeric language sql stable security definer as $$
   select greatest(0,coalesce(sum(quantity_delta*unit_cost)/nullif(sum(quantity_delta),0),0)) from public.inventory_movements where location_id=p_location and item_id=p_item and (p_all_lots or lot_id is not distinct from p_lot)$$;
  -- stand-ins for the five decide RPCs (live file): same argument names, the live gates and note rules
  create function public.inventory_supply_process(p_id uuid,p_action text,p_note text default '') returns void language plpgsql security definer as $f$declare r record;begin
    select * into r from public.inventory_requests where id=p_id and staff_supply;if not found or not public.inventory_supply_can_manage(r.supply_location_id) then raise exception 'denied';end if;
    if r.status<>'pending' then raise exception 'done';end if;
    if p_action='reject' then if length(trim(coalesce(p_note,''))) not between 2 and 500 then raise exception 'note';end if;update public.inventory_requests set status='rejected' where id=p_id;
    else update public.inventory_requests set status='completed' where id=p_id;end if;end$f$;
  create function public.inventory_review_request(p_id uuid,p_approve boolean,p_note text) returns void language plpgsql security definer as $f$begin
    if exists(select 1 from clinic_finance.periods where closed_through>=current_date) then raise exception 'locked';end if;
    if not public.inventory_can_manage() then raise exception 'denied';end if;
    if p_approve and exists(select 1 from public.inventory_requests where id=p_id and request_type='purchase' and requester_id=public.my_admin_id()) then raise exception 'maker';end if;
    update public.inventory_requests set status=case when p_approve then 'approved' else 'rejected' end where id=p_id and status='pending' and not staff_supply;if not found then raise exception 'gone';end if;end$f$;
  create function public.inventory_review_transfer(p_id uuid,p_lane text,p_approve boolean,p_note text default '') returns void language plpgsql security definer as $f$declare t record;me uuid:=public.my_admin_id();begin
    select * into t from public.inventory_transfers where id=p_id;if not found or t.status<>'pending' then raise exception 'gone';end if;
    if p_lane='storekeeper' and not public.inventory_location_can(t.source_id,'storekeeper') then raise exception 'sk';end if;
    if p_lane='manager' and not (public.inventory_location_can(t.source_id,'manager') or public.inventory_location_can(t.destination_id,'manager')) then raise exception 'mg';end if;
    if (p_lane='storekeeper' and (t.storekeeper_by is not null or t.manager_by=me)) or (p_lane='manager' and (t.manager_by is not null or t.storekeeper_by=me)) then raise exception 'two people';end if;
    if not p_approve then if length(trim(coalesce(p_note,'')))<2 then raise exception 'note';end if;update public.inventory_transfers set status='rejected' where id=p_id;
    elsif p_lane='storekeeper' then update public.inventory_transfers set storekeeper_by=me where id=p_id;else update public.inventory_transfers set manager_by=me where id=p_id;end if;
    update public.inventory_transfers set status='approved' where id=p_id and status='pending' and storekeeper_by is not null and manager_by is not null;end$f$;
  create function public.inventory_approve_count(p_session_id uuid) returns void language plpgsql security definer as $f$declare s record;begin
    select * into s from public.inventory_count_sessions where id=p_session_id;if not found or s.status<>'submitted' or not public.inventory_location_can(s.location_id,'manager') then raise exception 'denied';end if;
    if exists(select 1 from public.inventory_count_lines where session_id=s.id and counted_quantity is null) then raise exception 'incomplete';end if;
    update public.inventory_count_sessions set status='approved' where id=s.id;end$f$;
  create function public.inventory_approve_import(p_id uuid,p_approve boolean) returns void language plpgsql security definer as $f$declare b record;begin
    select * into b from public.inventory_import_batches where id=p_id;if not found or b.status<>'pending' then raise exception 'gone';end if;
    if not public.inventory_location_can(b.location_id,'manager') then raise exception 'denied';end if;
    update public.inventory_import_batches set status=case when p_approve then 'approved' else 'rejected' end where id=p_id;end$f$;
  revoke all on function public.inventory_supply_process(uuid,text,text),public.inventory_review_request(uuid,boolean,text),public.inventory_review_transfer(uuid,text,boolean,text),public.inventory_approve_count(uuid),public.inventory_approve_import(uuid,boolean) from public;
  grant execute on function public.inventory_supply_process(uuid,text,text),public.inventory_review_request(uuid,boolean,text),public.inventory_review_transfer(uuid,text,boolean,text),public.inventory_approve_count(uuid),public.inventory_approve_import(uuid,boolean) to authenticated;
  revoke all on schema clinic_finance from public, authenticated;revoke all on schema clinic_reception from public, authenticated;
  -- rows
  insert into public.inventory_requests(id,request_type,requester_id,note,staff_supply,supply_location_id) values
    ('${U(101)}','issue','${U(7)}','نقص في الوردية',true,'${C}'),('${U(102)}','issue','${U(1)}','كمية كبيرة',true,'${C}'),('${U(103)}','issue','${U(1)}','مخزن موقوف',true,'${X}');
  insert into public.inventory_requests(id,request_type,requester_id,supplier_name,note) values('${U(104)}','issue','${U(3)}','',''),('${U(105)}','purchase','${U(1)}','مورد تجريبي','شراء');
  insert into public.inventory_request_lines(request_id,item_id,quantity,package_cost,requested_unit_cost) values
    ('${U(101)}','${I1}',2,0,null),('${U(102)}','${I1}',30,0,null),('${U(103)}','${I1}',1,0,null),('${U(104)}','${I1}',4,0,2.5),('${U(105)}','${I1}',3,12,null);
  insert into public.inventory_transfers(id,source_id,destination_id,requested_by,receiver_id,storekeeper_by) values('${U(201)}','${C}','${S}','${U(3)}','${U(3)}',null),('${U(202)}','${C}','${S}','${U(3)}','${U(3)}','${U(7)}');
  insert into public.inventory_transfer_lines(transfer_id,item_id,quantity) values('${U(201)}','${I1}',2),('${U(202)}','${I1}',1);
  insert into public.inventory_count_sessions(id,title,status,assigned_to,created_by,submitted_at,location_id) values('${U(301)}','جرد ديسمبر','submitted','${U(7)}','${U(6)}',now(),'${C}'),('${U(302)}','جرد ناقص','submitted','${U(7)}','${U(6)}',now(),'${C}'),('${U(303)}','مفتوح','open','${U(7)}','${U(6)}',null,'${C}');
  insert into public.inventory_count_lines(session_id,item_id,system_quantity,counted_quantity) values('${U(301)}','${I1}',10,8),('${U(302)}','${I1}',10,null);
  insert into public.inventory_import_batches(id,location_id,mode,as_of,fingerprint,filename,payload,created_by) values
    ('${U(401)}','${C}','opening','2026-12-01','f1','opening.xlsx','[{"item_id":"${I1}","name":"جوانتي","quantity":2,"factor":1,"unit":"علبة","unit_cost":"5"}]','${U(1)}'),
    ('${U(402)}','${C}','count','2026-12-01','f2','count.xlsx','[{"item_id":"${I1}","name":"جوانتي","quantity":2,"factor":1,"unit":"علبة","unit_cost":""}]','${U(1)}');`);
 return db;}
async function as(db,n){await db.exec(`select set_config('request.jwt.claim.sub','${U(900+n)}',false)`);await db.exec('set role authenticated');
 const r=(await db.query('select public.clinic_review_inbox() v')).rows[0].v;await db.exec('reset role');return r;}
const by=(v,s)=>(v.requests||[]).filter(e=>e.source===s),find=(v,id)=>(v.requests||[]).find(e=>e.id===id),ids=(v,s)=>by(v,s).map(e=>e.id).sort();
const SRC=['inv_supply','inv_request','inv_transfer','inv_count','inv_import'];
(async()=>{
 {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
  for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' '+r.detail);assert.ok(rows.find(r=>r.chk==='999 all checks'));
  for(const c of ['00','01','02','03','04','05','06','07','08','09','10'])assert.ok(rows.some(r=>r.chk.startsWith(c+' ')),'live check '+c+' present');
  assert.match(rows.find(r=>r.chk.startsWith('10 ')).detail,/inv_request approved.*inv_count approved.*decided 5/);
  assert.equal((await db.query("select to_regprocedure('clinic_finance.review_inbox_before_inv4()') x")).rows[0].x,null,'live file keeps nothing');await db.close();}
 const db=await fresh();const before=(await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m;
 const old=await as(db,6);
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // super admin: every store (manager rights everywhere, never a storekeeper lane)
 const sa=await as(db,6);
 assert.deepEqual(ids(sa,'inv_supply'),[U(101),U(102)],'inactive store hidden');assert.deepEqual(ids(sa,'inv_request'),[U(104),U(105)]);
 assert.deepEqual(ids(sa,'inv_transfer'),[U(201),U(202)]);assert.deepEqual(ids(sa,'inv_count'),[U(301),U(302)]);assert.deepEqual(ids(sa,'inv_import'),[U(401),U(402)]);
 const s1=find(sa,U(101));assert.equal(+s1.amount,10,'2 × cost 5 (central average)');assert.equal(s1.rpc,'inventory_supply_process');assert.equal(s1.action,'dispatch');
 assert.match(s1.items,/جوانتي × 2 علبة/);assert.equal(s1.store,'المخزن الرئيسي المركزي');assert.equal(s1.approve_blocked,null);assert.equal(s1.mine,false);assert.ok(!('workspace_id' in s1));
 assert.match(find(sa,U(102)).approve_blocked,/لا يكفي/,'expired lot not counted');
 assert.equal(+find(sa,U(104)).amount,10,'4 × 2.5');assert.equal(+find(sa,U(105)).amount,9,'3 × 12 / 4');assert.equal(find(sa,U(105)).supplier,'مورد تجريبي');assert.equal(find(sa,U(105)).kind,'purchase');
 const t1=find(sa,U(201));assert.equal(t1.lane,'manager');assert.equal(t1.action,'manager');assert.equal(t1.other_signed,false);assert.equal(t1.to,'فرع 1 / مخزن التمريض');
 assert.equal(find(sa,U(202)).other_signed,true);
 const c1=find(sa,U(301));assert.equal(+c1.diffs,1);assert.equal(+c1.lines,1);assert.equal(c1.approve_only,true);assert.equal(c1.approve_blocked,null);assert.equal(c1.rpc,'inventory_approve_count');
 assert.match(find(sa,U(302)).approve_blocked,/غير مكتمل/);
 assert.equal(+find(sa,U(401)).amount,10);assert.equal(find(sa,U(401)).approve_blocked,null);assert.equal(+find(sa,U(401)).rows,1);assert.match(find(sa,U(402)).approve_blocked,/تكلفة الوحدة/);
 assert.equal(sa.requests.length-old.requests.length,10);assert.equal(sa.counts.requests,old.counts.requests+10,'super: none mine');
 // the storekeeper of the central store (a non-finance role): supplies there (own = mine), the storekeeper lane of the unsigned transfer only
 const sk=await as(db,7);assert.deepEqual(ids(sk,'inv_supply'),[U(101),U(102)]);assert.equal(find(sk,U(101)).mine,true);assert.equal(+find(sk,U(101)).amount,10,'the storekeeper manages the store → sees its cost');
 assert.deepEqual(ids(sk,'inv_transfer'),[U(201)]);assert.equal(find(sk,U(201)).lane,'storekeeper');
 assert.equal(by(sk,'inv_count').length+by(sk,'inv_import').length+by(sk,'inv_request').length,0,'storekeeper: no count / import / request');
 // the manager of the sub-store: the manager lane of transfers into it; nothing of the central store
 const mg=await as(db,9);assert.equal(find(mg,U(201)).amount,null,'manager of the destination only: no source cost');assert.deepEqual(ids(mg,'inv_transfer'),[U(201),U(202)]);assert.equal(find(mg,U(201)).lane,'manager');
 assert.equal(by(mg,'inv_supply').length+by(mg,'inv_count').length+by(mg,'inv_import').length+by(mg,'inv_request').length,0);
 // FM / accountant: purchase & issue requests only (own = mine); GM: like the super admin
 const fm=await as(db,1);assert.deepEqual(ids(fm,'inv_request'),[U(104),U(105)]);assert.equal(find(fm,U(105)).mine,true);assert.equal(by(fm,'inv_supply').length+by(fm,'inv_transfer').length+by(fm,'inv_count').length+by(fm,'inv_import').length,0);
 const ac=await as(db,3);assert.equal(find(ac,U(104)).mine,true);assert.equal(find(ac,U(105)).mine,false);
 const gm=await as(db,2);assert.equal(gm.requests.filter(e=>SRC.includes(e.source)).length,10);
 for(const n of [4,5]){const v=await as(db,n);assert.equal(v.requests.filter(e=>SRC.includes(e.source)).length,0,ROLES[n]+' sees none');}
 // period closed: purchase / issue approval blocked, supply too
 await db.exec("insert into clinic_finance.periods values((now() at time zone 'Africa/Cairo')::date)");const lk=await as(db,6);
 assert.match(find(lk,U(104)).approve_blocked,/مقفلة/);assert.match(find(lk,U(101)).approve_blocked,/مقفلة/);await db.exec('delete from clinic_finance.periods');
 // a broken part drops itself only
 await db.exec('drop table public.inventory_import_batches');const br=await as(db,6);assert.equal(by(br,'inv_import').length,0);assert.equal(by(br,'inv_count').length,2,'others stay');
 await db.exec(RB);
 assert.equal((await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m,before,'rollback exact');
 assert.equal((await db.query("select has_function_privilege('authenticated','public.clinic_review_inbox()','execute') a")).rows[0].a,true);
 assert.equal((await db.query("select to_regprocedure('clinic_finance.inbox4_block(text,uuid)') x")).rows[0].x,null);
 await db.close();
 console.log('PASS inbox inventory 4 SQL: live file all true on stand-ins, five inventory sources per RPC gate (super / GM / FM / accountant / page / supervisor / storekeeper / store manager), lanes, mine, blocks (period, stock, count, import), cost gate, re-run refused, broken part isolated, exact rollback.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
