// ci:fast
// A laser pulse keeps its piasters; the whole pound falls on the line (20261223040000). Runs the real 20261220100000 parts B + C first, shows
// the doubled price, then the migration, a rerun (refused), the exact rollback, and the whole live file. Invented data only.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const read=f=>fs.readFileSync(f,'utf8'),M='supabase/migrations/',MIG=M+'20261223040000_pulse_price_line_rounding.sql',RB='supabase/rollbacks/20261223040000_pulse_price_line_rounding.rollback.sql';
const cut=(f,a,b)=>{const s=read(f),i=s.indexOf(a),j=s.indexOf(b,i);assert(i>=0&&j>i,a);return s.slice(i,j);};
// the real expressions of the three patched bodies, inside small stand-ins
const X="round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)";
for(const [f,t] of [['20261127140000_review_before_money.sql',"'amount', coalesce(i.amount, "+X+")"],['20261210700000_reception_booking_details.sql',"'due', coalesce(i.amount, "+X+")"],['20261126220000_day_movements.sql',"'due', coalesce(i.amount, "+X+")"],
  ['20261217600000_cross_shift_collect.sql',"select sum(o.price * o.quantity * (1 - o.discount / 100)) from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered'"]])
 assert.equal(read(M+f).split(t).length,2,f+' anchor');
const BASE=`create role anon;create role authenticated;create schema auth;create schema clinic_reception;create schema clinic_prices;
 create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
 create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean);
 create table public.pricing_services(id uuid primary key default gen_random_uuid(),booking_code text,name text,base_price numeric,active boolean default true,supplies_used jsonb default '[]',profit_margin_percent numeric default 0);
 create table clinic_reception.laser_pulse_services(service_code text primary key);
 create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text);
 create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,version int,price numeric(14,2),active boolean default true,pricing_service_id uuid,pricing_evidence jsonb default '{}');
 create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid);
 create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),workspace_id uuid,file_no text,name text,phone text,created_by uuid);
 create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz,ends_at timestamptz,status text,created_by uuid);
 create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,patient_id uuid,status text,opened_by uuid);
 create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,provider_id uuid,quantity numeric(14,3) default 1,price numeric(14,2),discount numeric(5,2) default 0,snapshot jsonb,status text,created_by uuid,entitlement_id uuid);
 create table clinic_reception.order_quotes(order_id uuid,snapshot jsonb);
 create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visit_id uuid,order_id uuid,package_id uuid,kind text,amount numeric(14,2),description text,patient_rounding numeric(14,2) default 0);
 create table clinic_reception.package_templates(id uuid primary key default gen_random_uuid(),workspace_id uuid,pricing_package_id uuid,name text,price numeric,active boolean default true);
 create sequence clinic_reception.catalog_input_epoch;
 create function clinic_reception.today() returns date language sql stable as $$ select (now() at time zone 'Africa/Cairo')::date $$;
 create function clinic_prices.round_patient(v numeric) returns numeric language sql immutable as $$ select ceil(v) $$;
 create function clinic_prices.resolve(p_service uuid,p_base numeric,p_date date,p_contract uuid default null) returns jsonb language sql stable security definer as $$ select jsonb_build_object('price',p_base,'source','existing') $$;
 create function clinic_reception.credit_free(uuid,uuid) returns numeric language sql as $$ select 0::numeric $$;
 create function clinic_reception.sync_catalog(w uuid) returns void language plpgsql as $$ declare x record;e jsonb;n int; begin
  for x in select * from public.pricing_services where active loop e:=clinic_prices.resolve(x.id,x.base_price,clinic_reception.today());
   if exists(select 1 from clinic_reception.services where workspace_id=w and code=x.booking_code and active and price=(e->>'price')::numeric) then continue;end if;
   update clinic_reception.services set active=false where workspace_id=w and code=x.booking_code;
   select coalesce(max(version),0)+1 into n from clinic_reception.services where workspace_id=w and code=x.booking_code;
   insert into clinic_reception.services(workspace_id,code,name,version,price,pricing_service_id,pricing_evidence) values(w,x.booking_code,x.name,n,(e->>'price')::numeric,x.id,e);end loop;end $$;
 create schema clinic_finance;
 create function clinic_finance.day_movements_before_money_scope(p_shift uuid,p_from date,p_to date,p_cashier uuid) returns jsonb language plpgsql as $$ begin return (select jsonb_agg(jsonb_build_object('id',o.id,'due', coalesce(i.amount, ${X})) order by o.price*o.quantity) from clinic_reception.orders o left join clinic_reception.invoices i on i.order_id=o.id);end $$;
 create function public.clinic_reception_cross_shift(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql as $$ declare v clinic_reception.visits%rowtype; begin select * into v from clinic_reception.visits where id=(p_payload->>'visit')::uuid;
  return to_jsonb(coalesce((select sum(o.price * o.quantity * (1 - o.discount / 100)) from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered'), 0));end $$;
 insert into clinic_reception.laser_pulse_services values('T-P1'),('T-P2');
 insert into public.pricing_services(booking_code,name,base_price) values('T-P1','pulse a',0.5),('T-P2','pulse b',1),('T-S1','service',297.5),('T-S2','service',300);
 insert into clinic_reception.workspaces(mode) values('live');insert into clinic_reception.providers(workspace_id) select id from clinic_reception.workspaces;`;
// live: these two bodies sit in ro_inner behind a public wrapper (20261218610000); without the supervisor they are still in public
const SCREENS=ro=>[['collect_review','amount'],['booking_details','due']].map(([n,k])=>{const b=s=>`create function ${s}.clinic_reception_${n}(p_workspace uuid,p uuid) returns jsonb language plpgsql as $$ begin return (select jsonb_build_object('${k}', coalesce(i.amount, ${X})) from clinic_reception.orders o left join clinic_reception.invoices i on i.order_id=o.id where o.id=p);end $$;`;
 return ro?b('ro_inner')+`create function public.clinic_reception_${n}(p_workspace uuid,p uuid) returns jsonb language plpgsql as $$ begin return ro_inner.clinic_reception_${n}(p_workspace,p);end $$;`:b('public');}).join('');
const R='20261220100000_patient_price_rounding.sql';
const ROUND=cut(M+R,'alter function clinic_prices.resolve(','-- C. the patient')+cut(M+R,'create function clinic_reception.invoice_round_patient()','create function clinic_reception.invoice_round_post()');
const EST=cut(M+'20261205100000_collect_at_arrival.sql','create function clinic_reception.order_patient_estimate','create function clinic_reception.visit_to_collect');
(async()=>{
 const setup=async(ro=true)=>{const db=new PGlite();await db.exec(BASE);await db.exec((ro?'create schema ro_inner;':'')+SCREENS(ro));await db.exec(ROUND);await db.exec(EST);await db.exec('select clinic_reception.sync_catalog(id) from clinic_reception.workspaces');return db;};
 const db=await setup(),q=async(s,a)=>(await db.query(s,a||[])).rows;
 const price=async c=>+(await q('select clinic_prices.resolve(id,base_price,current_date) r from public.pricing_services where booking_code=$1',[c]))[0].r.price;
 const defs=async()=>(await q("select md5(string_agg(pg_get_functiondef(p.oid),'' order by p.oid::regprocedure::text)) m from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('public','ro_inner','clinic_finance') or p.proname in ('resolve','order_patient_estimate')"))[0].m;
 const visit=(await q("insert into clinic_reception.visits(status) values('open') returning id"))[0].id;
 const order=async(p,n,d,ent)=>(await q("insert into clinic_reception.orders(visit_id,quantity,price,discount,status,entitlement_id) values($1,$2,$3,$4,'ordered',$5) returning id",[visit,n,p,d||0,ent||null]))[0].id;
 const est=async o=>+(await q('select clinic_reception.order_patient_estimate($1) e',[o]))[0].e;
 assert.equal(await price('T-P1'),1,'before: a 0.50 pulse is doubled');const before=await defs();
 await db.exec(read(MIG));
 assert.equal(await price('T-P1'),0.5);assert.equal(await price('T-P2'),1);assert.equal(await price('T-S1'),298,'other services still whole');assert.equal(await price('T-S2'),300);
 let o;for(const [n,w] of [[335,168],[150,75],[1766,883]]){o=await order(0.5,n);assert.equal(await est(o),w);
  assert.equal(+(await q('select public.clinic_reception_collect_review(null,$1) r',[o]))[0].r.amount,w);assert.equal(+(await q('select public.clinic_reception_booking_details(null,$1) r',[o]))[0].r.due,w);}
 assert.equal(+(await q("select public.clinic_reception_cross_shift(null,'x',jsonb_build_object('visit',$1::uuid),null) r",[visit]))[0].r,168+75+883,'the cross-shift limit accepts the rounded amounts');
 const dm=async()=>(await q('select clinic_finance.day_movements_before_money_scope(null,null,null,null) r'))[0].r;assert.deepEqual((await dm()).map(x=>+x.due),[75,168,883],'day movements = what reception asks for');
 // coverage: 333 at 35% → payer 116.55 → patient 217 (part D of 20261220100000)
 o=await order(333,1);await q("insert into clinic_reception.order_quotes values($1,'{\"coverage\":35}')",[o]);assert.equal(await est(o),217);
 // package line: untouched
 o=await order(0.45,335,0,'00000000-0000-4000-8000-000000000001');assert.equal(await est(o),0);assert.equal(+(await q('select public.clinic_reception_collect_review(null,$1) r',[o]))[0].r.amount,150.75);assert.equal(+(await dm()).find(x=>x.id===o).due,150.75);
 let e=null;try{await db.exec(read(MIG));}catch(x){e=x;}assert.match(e&&e.message,/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await db.exec(read(RB));assert.equal(await defs(),before,'exact rollback');assert.equal(await price('T-P1'),1);
 const pl=await setup(false);await pl.exec(read(MIG));assert.equal((await pl.query('select count(*)::int n from clinic_prices.pulse_saved_defs')).rows[0].n,6,'bodies still in public');
 // the live file, whole; its embedded body = the migration's
 const L=read('tests/pulse-price-line-rounding-live-rollback.sql'),body=s=>s.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=s=>s.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
 assert.equal(body(L),body(read(MIG)));assert.equal(rb(L),rb(read(RB)));
 const rows=(await (await setup()).exec(L)).filter(x=>x.fields&&x.fields.some(f=>f.name==='chk')).pop().rows;
 for(const x of rows){if(process.env.SHOW)console.log(x.chk,x.ok,x.detail);assert.equal(x.ok,true,x.chk+' → '+x.detail);}assert.equal(rows.length,9);
 console.log('PASS pulse price: 0.50 kept, 335/150/1766 pulses → 168/75/883, other services / coverage / package lines unchanged, rerun refused, exact rollback, live file 9 rows');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
