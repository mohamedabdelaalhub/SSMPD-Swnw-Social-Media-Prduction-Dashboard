// Shared PGlite fixture for tests/supplier-invoices-view-sql.cjs and tests/supplier-invoices-dom.cjs (20261216410000).
const SCHEMA=`create role authenticated; create role anon; create schema clinic_finance; create schema clinic_reception;
create table public.admins(id uuid primary key default gen_random_uuid(),name text,role text,active boolean default true);
create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
create function clinic_finance.allowed(p_action text) returns boolean language sql stable as $$
  select public.my_admin_id() is not null and exists(select 1 from public.admins where id=public.my_admin_id() and role in ('super_admin','general_manager','accountant','financial_manager') and (p_action<>'review' or role<>'accountant'))$$;
create function clinic_finance.require_access(p_action text) returns uuid language plpgsql as $$
begin if not clinic_finance.allowed(p_action) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode='42501';end if;return public.my_admin_id();end $$;
create table public.inventory_suppliers(id uuid primary key default gen_random_uuid(),name text not null unique,active boolean default true);
create table public.inventory_items(id uuid primary key default gen_random_uuid(),name text,base_unit text default 'وحدة',units_per_pack numeric default 1);
create table public.inventory_locations(id uuid primary key default gen_random_uuid(),name text);
create table public.inventory_lots(id uuid primary key default gen_random_uuid(),item_id uuid,lot_number text not null default '',expiry_date date);
create table public.inventory_requests(id uuid primary key default gen_random_uuid(),request_type text,status text default 'pending',requester_id uuid,reviewer_id uuid,supplier_name text default '',note text default '',review_note text default '',requested_at timestamptz default now(),reviewed_at timestamptz);
create table public.inventory_request_lines(id uuid primary key default gen_random_uuid(),request_id uuid,item_id uuid,quantity numeric,package_cost numeric default 0,received_quantity numeric default 0);
create table public.inventory_movements(id uuid primary key default gen_random_uuid(),item_id uuid,movement_type text,quantity_delta numeric,unit_cost numeric,reference_type text,reference_id uuid,created_at timestamptz default now(),lot_id uuid,location_id uuid,note text,created_by uuid);
create table clinic_finance.supplier_events(id uuid primary key default gen_random_uuid(),supplier_id uuid not null,movement_id uuid unique,amount numeric(14,2) not null,description text not null,created_at timestamptz not null default now());
create table clinic_finance.supplier_receipts(id uuid primary key default gen_random_uuid(),supplier_id uuid not null,order_id uuid not null,reference text not null,payload jsonb not null default '{}',created_by uuid,token uuid default gen_random_uuid(),created_at timestamptz not null default now(),invoice_date date,document_url text not null default '',invoice_total numeric(14,2));
create table clinic_finance.supplier_actions(id uuid primary key default gen_random_uuid(),kind text not null,supplier_id uuid,movement_id uuid,refund_id uuid,quantity numeric(14,3),amount numeric(14,2) not null default 0,cost numeric(14,2) not null default 0,method text constraint supplier_actions_method_check check (method in ('cash','bank','instapay')),shift_id uuid,reference text not null,note text not null,payload jsonb not null default '{}',created_by uuid,token uuid default gen_random_uuid(),created_at timestamptz not null default now(),status text not null default 'pending',reviewed_by uuid,reviewed_at timestamptz,review_note text);
create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text);
create table clinic_reception.suppliers(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,inventory_supplier_id uuid);
create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,source text,source_id uuid default gen_random_uuid(),description text not null,dimensions jsonb not null default '{}',created_at timestamptz not null default now());
create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric(14,2) default 0,credit numeric(14,2) default 0);
create function clinic_finance.legacy_supplier_balance(p_id uuid) returns numeric language sql stable security definer set search_path=pg_catalog,public as $$select coalesce((select sum(amount) from clinic_finance.supplier_events where supplier_id=p_id),0)+coalesce((select sum(case when kind='supplier_refund' then amount else -amount end) from clinic_finance.supplier_actions where supplier_id=p_id and status='approved' and kind in ('supplier_payment','supplier_refund')),0);$$;
create function clinic_finance.supplier_balance(p_id uuid) returns numeric language sql stable security definer set search_path=pg_catalog,public as $$select clinic_finance.legacy_supplier_balance(p_id)+coalesce((select sum(l.credit-l.debit) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id join clinic_reception.workspaces w on w.id=j.workspace_id join clinic_reception.suppliers s on s.id=nullif(j.dimensions->>'supplier_id','')::uuid and s.workspace_id=w.id where w.mode='live' and s.inventory_supplier_id=p_id and l.account='2111'),0)$$;`;
const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const DATA=`insert into public.admins(id,name,role) values('${U(1)}','محاسب','accountant'),('${U(2)}','مدير مالي','financial_manager'),('${U(3)}','استقبال','reception'),('${U(4)}','أمين مخزن','store_keeper'),('${U(5)}','المالك','super_admin');
insert into public.inventory_suppliers(id,name) values('${U(10)}','شركة النور'),('${U(11)}','lenos'),('${U(12)}','مورد بدون فواتير');
insert into public.inventory_items(id,name,base_unit,units_per_pack) values('${U(20)}','جوانتي','علبة',1),('${U(21)}','شاش','قطعة',10),('${U(22)}','كحول','زجاجة',1);
insert into public.inventory_locations(id,name) values('${U(30)}','مخزن المستلزمات الرئيسي');
insert into public.inventory_lots(id,item_id,lot_number,expiry_date) values('${U(31)}','${U(21)}','L-7','2028-01-01');
insert into public.inventory_requests(id,request_type,status,requester_id,reviewer_id,supplier_name,note,requested_at) values
 ('${U(40)}','purchase','completed','${U(4)}','${U(2)}','شركة النور','استكمال الرصيد','2026-11-01 10:00+02'),
 ('${U(41)}','purchase','completed','${U(4)}','${U(2)}','lenos','فاتورة مباشرة','2026-12-05 10:00+02'),
 ('${U(42)}','issue','completed','${U(4)}','${U(2)}','','صرف','2026-11-02 10:00+02');
insert into public.inventory_request_lines(request_id,item_id,quantity,package_cost,received_quantity) values
 ('${U(40)}','${U(20)}',20,95,20),('${U(40)}','${U(21)}',100,60,100),('${U(41)}','${U(22)}',12,45,12);
-- two partial deliveries of order 40 (different transactions), one direct invoice on 41
insert into clinic_finance.supplier_receipts(id,supplier_id,order_id,reference,created_by,created_at,invoice_date,invoice_total) values
 ('${U(50)}','${U(10)}','${U(40)}','INV-1','${U(4)}','2026-11-05 12:00+02','2026-11-04',1900),
 ('${U(51)}','${U(10)}','${U(40)}','INV-2','${U(4)}','2026-11-20 12:00+02',null,null),
 ('${U(52)}','${U(11)}','${U(41)}','LEN-9','${U(4)}','2026-12-06 12:00+02','2026-12-06',540);
insert into public.inventory_movements(id,item_id,movement_type,quantity_delta,unit_cost,reference_type,reference_id,created_at,lot_id,location_id) values
 ('${U(60)}','${U(20)}','receipt',20,95,'purchase','${U(40)}','2026-11-05 12:00+02',null,'${U(30)}'),
 ('${U(61)}','${U(21)}','receipt',100,6,'purchase','${U(40)}','2026-11-20 12:00+02','${U(31)}','${U(30)}'),
 ('${U(62)}','${U(22)}','receipt',12,45,'purchase','${U(41)}','2026-12-06 12:00+02',null,'${U(30)}'),
 ('${U(63)}','${U(20)}','issue',-2,95,'supplier_return','${U(70)}','2026-11-25 12:00+02',null,'${U(30)}');
insert into clinic_finance.supplier_events(supplier_id,movement_id,amount,description,created_at) values
 ('${U(10)}','${U(60)}',1900,'توريد أمر شراء','2026-11-05 12:00+02'),('${U(10)}','${U(61)}',600,'توريد أمر شراء','2026-11-20 12:00+02'),
 ('${U(11)}','${U(62)}',540,'توريد أمر شراء','2026-12-06 12:00+02'),
 ('${U(10)}',null,-190,'مرتجع للمورد — RET-1','2026-11-25 12:00+02'),
 ('${U(10)}',null,300,'رصيد افتتاحي','2026-10-01 09:00+02'),
 ('${U(11)}',null,-400,'سداد LEN من فلوس المنصات','2026-12-09 12:00+02');
insert into clinic_finance.supplier_actions(id,kind,supplier_id,movement_id,quantity,amount,method,reference,note,created_by,created_at,status,reviewed_by,reviewed_at) values
 ('${U(70)}','supplier_return','${U(10)}','${U(60)}',2,0,null,'RET-1','عبوات تالفة','${U(1)}','2026-11-24 12:00+02','approved','${U(2)}','2026-11-25 12:00+02'),
 ('${U(71)}','supplier_return','${U(10)}','${U(61)}',5,0,null,'RET-2','مقاس غلط','${U(1)}','2026-11-26 12:00+02','pending',null,null),
 ('${U(72)}','supplier_payment','${U(10)}',null,null,1000,'bank','TRX-1','دفعة','${U(1)}','2026-11-28 12:00+02','approved','${U(2)}','2026-11-28 13:00+02'),
 ('${U(73)}','supplier_payment','${U(10)}',null,null,50,'cash','C-1','مرفوض','${U(1)}','2026-11-29 12:00+02','rejected','${U(2)}','2026-11-29 13:00+02'),
 ('${U(74)}','supplier_refund','${U(11)}',null,null,20,'bank','RF-1','رد','${U(1)}','2026-12-10 12:00+02','approved','${U(2)}','2026-12-10 13:00+02');
insert into clinic_reception.workspaces(id,mode) values('${U(80)}','live'),('${U(81)}','practice');
insert into clinic_reception.suppliers(id,workspace_id,name,inventory_supplier_id) values('${U(82)}','${U(80)}','شركة النور','${U(10)}'),('${U(83)}','${U(81)}','شركة النور','${U(10)}');
insert into clinic_reception.journal(id,workspace_id,description,dimensions,created_at) values
 ('${U(84)}','${U(80)}','مشتريات من الاستقبال','{"supplier_id":"${U(82)}"}','2026-12-01 12:00+02'),
 ('${U(85)}','${U(81)}','تجربة','{"supplier_id":"${U(83)}"}','2026-12-01 12:00+02');
insert into clinic_reception.journal_lines(entry_id,account,debit,credit) values('${U(84)}','2111',0,75),('${U(84)}','1131',75,0),('${U(85)}','2111',0,999);`;
// step B / C extras: the ledger pieces supplier_command touches, at their live shape (post reduced to entries + lines)
const FIN=`create table clinic_finance.accounts(code text primary key,name text not null,kind text not null);
insert into clinic_finance.accounts values('1111','الخزينة','asset'),('1112','البنك','asset'),('1131','المخزون','asset'),('2111','مستحقات الموردين','liability'),('5122','فروق تكلفة مرتجعات الموردين','expense');
create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid,unique(source,source_id));
create table clinic_finance.lines(entry_id uuid references clinic_finance.entries(id),account text references clinic_finance.accounts(code),debit numeric,credit numeric);
create table clinic_finance.audit(id bigint generated always as identity,actor uuid,action text,entity_id uuid,detail jsonb,at timestamptz default now());
create table clinic_finance.requests(id uuid primary key default gen_random_uuid(),kind text,status text,invoice_id uuid,amount numeric);
create function clinic_finance.lock_day() returns void language sql as $$select$$;
create function clinic_finance.check_shift(uuid,boolean default true) returns void language sql as $$select$$;
create function clinic_finance.register_direction(uuid,text) returns void language sql as $$select$$;
create function public.inventory_location_can(uuid,text) returns boolean language sql as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role in ('store_keeper','financial_manager','super_admin'))$$;
create function public.inventory_location_balance(uuid,uuid,uuid,boolean) returns numeric language sql as $$select coalesce((select sum(quantity_delta) from public.inventory_movements where location_id=$1 and item_id=$2 and lot_id is not distinct from $3),0)$$;
create function public.inventory_location_cost(uuid,uuid,uuid,boolean) returns numeric language sql as $$select coalesce((select max(unit_cost) from public.inventory_movements where location_id=$1 and item_id=$2 and movement_type='receipt'),0)$$;
create function clinic_finance.post(p_source text,p_source_id uuid,p_description text,p_shift uuid,p_debit text,p_credit text,p_amount numeric) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare v uuid;begin if public.my_admin_id() is null or p_amount is null or p_amount<=0 then raise exception 'المبلغ أو المستخدم غير صالح';end if;
insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values(p_source,p_source_id,p_description,p_shift,public.my_admin_id()) returning id into v;
insert into clinic_finance.lines values(v,p_debit,p_amount,0),(v,p_credit,0,p_amount);return v;end $$;`;
const COMMAND=require('fs').readFileSync(__dirname+'/supplier-command-live.sql','utf8');
module.exports={SCHEMA,DATA,U,FIN,COMMAND};
