// ci:fast
// «بلاش القروش» (20261220100000): A item prices round UP to the pound on every write (pharmacy ceiling → 0.50 step or unchanged, logged);
// B clinic_prices.resolve returns a whole patient price (contract prices unchanged); C a service invoice with piasters rounds UP, the
// difference on invoices.patient_rounding + its own posting 1122 → 4118, package / non-order invoices untouched; D the coverage share
// gives up the piasters (patched line runs in the stand-in command); rerun refused; exact rollback; then the whole live file runs here.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const MIG='supabase/migrations/20261220100000_patient_price_rounding.sql',RB='supabase/rollbacks/20261220100000_patient_price_rounding.rollback.sql';
const STANDINS=`create role anon;create role authenticated;create schema auth;create schema clinic_reception;create schema clinic_prices;create schema clinic_finance;
 create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
 create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
 create function public.my_admin_id() returns uuid language sql stable security definer as $$
   select id from public.admins where user_id::text=nullif(current_setting('request.jwt.claim.sub',true),'') and active $$;
 create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text);
 create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text default 'S1',department text default 'd');
 create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid);
 create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),workspace_id uuid,file_no text,name text,phone text,created_by uuid);
 create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz,ends_at timestamptz,status text,created_by uuid);
 create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,patient_id uuid,status text,opened_by uuid);
 create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,provider_id uuid,quantity numeric default 1,price numeric(14,2),discount numeric(5,2) default 0,snapshot jsonb,status text,created_by uuid,entitlement_id uuid);
 create table clinic_reception.entitlements(id uuid primary key default gen_random_uuid(),allocated_value numeric,quantity numeric);
 create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visit_id uuid,order_id uuid unique,package_id uuid,kind text,amount numeric(14,2) not null check(amount>0),payer_amount numeric(14,2) not null default 0,description text);
 create table clinic_reception.claims(id uuid primary key default gen_random_uuid(),invoice_id uuid,amount numeric);
 create table clinic_reception.order_quotes(order_id uuid,coverage numeric);
 create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,source text,source_id uuid,description text,dimensions jsonb,actor_id uuid not null,unique(workspace_id,source,source_id));
 create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric,credit numeric);
 create table clinic_finance.accounts(code text primary key,name text not null,kind text not null);
 insert into clinic_finance.accounts values('1122','ذمم المرضى','asset'),('4110','إيراد','income');
 create table clinic_finance.account_config(code text primary key references clinic_finance.accounts(code),is_system boolean default false);
 create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid);
 create table clinic_finance.lines(entry_id uuid,account text references clinic_finance.accounts(code),debit numeric,credit numeric);
 create function clinic_reception.post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns uuid language plpgsql security definer as $$
 declare v uuid;e uuid;begin
  insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id) values(p_workspace,p_source,p_id,p_description,p_dimensions,public.my_admin_id()) returning id into v;
  insert into clinic_reception.journal_lines values(v,p_debit,p_amount,0),(v,p_credit,0,p_amount);
  insert into clinic_finance.entries(source,source_id) values('reception_'||p_source,v) returning id into e;
  insert into clinic_finance.lines values(e,p_debit,p_amount,0),(e,p_credit,0,p_amount);return v;end $$;
 create table public.inventory_items(id uuid primary key default gen_random_uuid(),name text,category text,base_unit text,markup_percent numeric,current_sale_price numeric(14,2),
   max_sale_price numeric(14,2),patient_billable boolean default false,track_lots boolean,pending_review boolean,created_by uuid,active boolean default true);
 create function public.inventory_max_sale_price_guard() returns trigger language plpgsql as $$ begin
   if new.max_sale_price is not null and new.current_sale_price>new.max_sale_price then raise exception 'لا يُباع الصنف بأعلى من سعر الصيدلية'; end if; return new; end $$;
 create trigger zzz_inventory_max_sale_price before insert or update on public.inventory_items for each row execute function public.inventory_max_sale_price_guard();
 create table public.inventory_lots(item_id uuid,unit_cost numeric);
 create table clinic_reception.items(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,unit text,markup numeric default 0,sale_price numeric(14,2) not null default 0,highest_cost numeric default 0,inventory_item_id uuid);
 create function clinic_reception.sync_stock(p_workspace uuid) returns void language sql as $$
   update clinic_reception.items rx set sale_price=round(greatest(rx.highest_cost,coalesce((select max(unit_cost) from public.inventory_lots where item_id=rx.inventory_item_id),0))*(1+rx.markup/100),2)
    where rx.workspace_id=p_workspace and rx.inventory_item_id is not null $$;
 create function clinic_prices.resolve(p_service uuid,p_base numeric,p_date date,p_contract uuid default null) returns jsonb language plpgsql stable security definer as $$
 begin if p_contract is not null and p_contract<>'00000000-0000-4000-8000-0000000000cc' then raise exception 'لا توجد قائمة أسعار مرتبطة ومعتمدة لعقد الجهة'; end if; return jsonb_build_object('price',round(p_base*(1-case when p_contract is null then 0.1 else 0 end),2),'reason','r','source','existing'); end $$;
 revoke all on function clinic_prices.resolve(uuid,numeric,date,uuid) from public,anon,authenticated;
 -- the reception command's coverage step, with the live line verbatim
 create function clinic_reception.command_cover_standin(p_invoice uuid) returns numeric language plpgsql security definer set search_path=pg_catalog,public as $$
 declare i clinic_reception.invoices%rowtype;q record;cover numeric;begin
  select * into i from clinic_reception.invoices where id=p_invoice;select * into q from clinic_reception.order_quotes where order_id=i.order_id;
    select round((case when o.entitlement_id is null then o.price*o.quantity*(1-o.discount/100) else en.allocated_value*o.quantity/en.quantity end)*q.coverage/100,2) into cover from clinic_reception.orders o left join clinic_reception.entitlements en on en.id=o.entitlement_id where o.id=i.order_id;
  insert into clinic_reception.claims(invoice_id,amount) values(i.id,cover);update clinic_reception.invoices set payer_amount=least(cover,i.amount) where id=i.id;return cover;end $$;
 create function public.ro_wall_attach() returns integer language sql as $$ select 0 $$;`;
(async()=>{
 const db=new PGlite();const q=async(s,a)=>(await db.query(s,a||[])).rows;await db.exec(STANDINS);
 const [ws]=await q("insert into clinic_reception.workspaces(mode) values('live') returning id");const W=ws.id;
 const [su]=await q("insert into public.admins(user_id,role) values(gen_random_uuid(),'super_admin') returning id,user_id");
 await db.exec(`set request.jwt.claim.sub='${su.user_id}'`);
 const [sv]=await q('insert into clinic_reception.services(workspace_id) values($1::uuid) returning id',[W]);
 const order=async(price,disc)=>(await q("insert into clinic_reception.orders(workspace_id,price,discount,status) values($1::uuid,$2::numeric,$3::numeric,'ordered') returning id",[W,price,disc]))[0].id;
 const invoice=async(o,amt,pkg)=>(await q("insert into clinic_reception.invoices(workspace_id,order_id,package_id,kind,amount,description) values($1::uuid,$2::uuid,$3::uuid,'service',$4::numeric,'x') returning *",[W,o,pkg||null,amt]))[0];
 // before
 const o0=await order(350,15);assert.equal(+(await invoice(o0,297.5)).amount,297.5,'before: the patient pays 297.50');
 const [i0]=await q("insert into public.inventory_items(name,current_sale_price) values('a',177.78) returning current_sale_price");assert.equal(+i0.current_sale_price,177.78);
 await db.exec(fs.readFileSync(MIG,'utf8'));
 // A
 const ins=async(p,cap)=>(await q('insert into public.inventory_items(name,current_sale_price,max_sale_price) values($1::text,$2::numeric,$3::numeric) returning id,current_sale_price',['x',p,cap]))[0];
 assert.equal(+(await ins(177.78,null)).current_sale_price,178,'inventory 177.78 → 178');
 assert.equal(+(await ins(12.2,12.5)).current_sale_price,12.5,'ceiling: the 0.50 step');
 const c3=await ins(12.35,12.35);assert.equal(+c3.current_sale_price,12.35,'ceiling: unchanged');
 assert.equal((await q('select count(*)::int n from clinic_reception.price_round_events'))[0].n,2,'ceiling cases logged');
 assert.equal(+(await ins(40,null)).current_sale_price,40,'whole price unchanged');
 const plain=await ins(30,null);
 const [rx]=await q("insert into clinic_reception.items(workspace_id,code,name,unit,markup,sale_price,highest_cost,inventory_item_id) values($1::uuid,'c','c','u',20,40.74,33.95,$2::uuid) returning id,sale_price",[W,plain.id]);
 assert.equal(+rx.sale_price,41,'reception 40.74 → 41');
 await q('update clinic_reception.items set sale_price=40 where id=$1::uuid',[rx.id]);
 await q('select clinic_reception.sync_stock($1::uuid)',[W]);
 assert.equal(+(await q('select sale_price from clinic_reception.items where id=$1::uuid',[rx.id]))[0].sale_price,41,'sync_stock formula 33.95 × 1.2 = 40.74 → 41');
 // B
 const r=(await q('select clinic_prices.resolve($1::uuid,99.5,current_date) p, clinic_prices.resolve($1::uuid,99.5,current_date,$2::uuid) c',[sv.id,'00000000-0000-4000-8000-0000000000cc']))[0];
 assert.equal(+r.p.price,90,'list price 89.55 → 90');assert.equal(+r.p.price_before_rounding,89.55,'the exact value kept beside it');
 assert.equal(+r.c.price,99.5,'contract price unchanged');
 // C
 const o1=await order(350,15);const v1=await invoice(o1,297.5);
 assert.equal(+v1.amount,298,'297.50 → 298');assert.equal(+v1.patient_rounding,0.5);
 const jl=await q("select l.account,l.debit,l.credit from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.source='price_rounding' and j.source_id=$1::uuid order by l.account",[v1.id]);
 assert.deepEqual(jl.map(x=>[x.account,+x.debit,+x.credit]),[['1122',0.5,0],['4118',0,0.5]],'1122 → 4118');
 assert.equal((await q("select count(*)::int n from clinic_finance.lines where account='4118' and credit=0.5"))[0].n,1,'finance ledger too');
 assert.equal((await q("select name from clinic_finance.accounts where code='4118'"))[0].name,'فروق تقريب أسعار');
 const o2=await order(300,0);const v2=await invoice(o2,300);assert.equal(+v2.patient_rounding,0,'whole: untouched');
 const o3=await order(100,0);const v3=await invoice(o3,33.33,gen());assert.equal(+v3.amount,33.33,'package line untouched');
 const [v4]=await q("insert into clinic_reception.invoices(workspace_id,kind,amount) values($1::uuid,'service',12.5) returning amount",[W]);assert.equal(+v4.amount,12.5,'non-order invoice (supply sale) untouched');
 assert.equal((await q("select count(*)::int n from clinic_reception.journal where source='price_rounding'"))[0].n,1,'one posting only');
 // D
 const o5=await order(333,0);const v5=await invoice(o5,333);await q('insert into clinic_reception.order_quotes values($1::uuid,35)',[o5]);
 const cv=+(await q('select clinic_reception.command_cover_standin($1::uuid) c',[v5.id]))[0].c;
 assert.equal(cv,116,'payer 116.55 → 116 (patient 217, not 216.45)');
 const [pv5]=await q('select amount-payer_amount s from clinic_reception.invoices where id=$1::uuid',[v5.id]);assert.equal(+pv5.s,217);
 // rerun, rollback
 let e=null;try{await db.exec(fs.readFileSync(MIG,'utf8'));}catch(x){e=x;}assert.match(e&&e.message,/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await db.exec(`set request.jwt.claim.sub='${su.user_id}'`);
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal(+(await ins(10.25,null)).current_sale_price,10.25,'rollback: no rounding');
 assert.equal(+(await q('select clinic_prices.resolve($1::uuid,99.5,current_date) p',[sv.id]))[0].p.price,89.55,'rollback: resolve restored');
 const o6=await order(350,15);assert.equal(+(await invoice(o6,297.5)).amount,297.5,'rollback: invoice exact');
 assert.doesNotMatch((await q("select pg_get_functiondef('clinic_reception.command_cover_standin(uuid)'::regprocedure) d"))[0].d,/round_patient/,'rollback: command restored');
 assert.equal((await q("select count(*)::int n from clinic_finance.accounts where code='4118'"))[0].n,1,'4118 kept: a line was posted on it');
 assert.equal((await q("select count(*)::int n from clinic_finance.account_config where code='4118' and is_system"))[0].n,1,'its chart row kept too');
 // the live dry-run file, whole
 const db2=new PGlite();await db2.exec(STANDINS);
 await db2.exec(`insert into clinic_reception.workspaces(mode) values('live');insert into clinic_reception.services(workspace_id) select id from clinic_reception.workspaces;
   insert into clinic_reception.providers(workspace_id) select id from clinic_reception.workspaces;
   -- live invoices carry deferred constraint triggers: the rollback block's ALTER TABLE must still work after the fixture
   create function clinic_reception.invoice_deferred_check() returns trigger language plpgsql as $$ begin return null; end $$;
   create constraint trigger invoice_deferred_check after insert on clinic_reception.invoices deferrable initially deferred
     for each row execute function clinic_reception.invoice_deferred_check();`);
 const res=await db2.exec(fs.readFileSync('tests/patient-price-rounding-live-rollback.sql','utf8'));
 const rows=res.filter(x=>x.fields&&x.fields.some(f=>f.name==='chk')).pop().rows;
 for(const x of rows)assert.equal(x.ok,true,x.chk+' → '+x.detail);
 assert.equal(rows.length,10,'live rows');
 console.log('PASS patient price rounding sql: item prices round up (ceiling → 0.50 / unchanged, logged), sync_stock, list resolve whole (contract unchanged), invoice 297.50 → 298 posted 1122 → 4118, whole/package/non-order untouched, coverage share whole, rerun refused, rollback, live file '+rows.length+' rows');
 process.exit(0);
function gen(){return '00000000-0000-4000-8000-0000000000aa';}
})().catch(e=>{console.error(e);process.exit(1);});
