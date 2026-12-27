// ci:fast
// The unit price after a percent discount follows the unit tiers (20261223110000): one last trigger stores the effective percent, every money formula stays as it is.
// The patched functions are the REAL latest bodies of the repo; then the refused rerun, the exact rollback and the whole live dry-run file. Invented data only.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const read=f=>fs.readFileSync(f,'utf8'),M='supabase/migrations/',BASE=read(M+'20261223100000_unit_price_rounding.sql'),MIG=read(M+'20261223110000_round_after_discount.sql'),RB=read('supabase/rollbacks/20261223110000_round_after_discount.rollback.sql'),LIVE=read('tests/round-after-discount-live-rollback.sql');
const cut=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`-- <<< ${k} <<<`)[0];
assert.equal(cut(LIVE,'body'),cut(MIG,'body'),'live dry-run carries the exact body');assert.equal(cut(LIVE,'rollback'),cut(RB,'body'),'and the exact rollback');assert.equal(cut(LIVE,'base'),cut(BASE,'body'),'and the exact base');assert.match(LIVE.trim(),/rollback;$/);
const grab=(f,sig)=>{const s=read(M+f),i=s.search(new RegExp('create (or replace )?function '+sig.replace(/\./g,'\\.')+'\\('))+s.slice(s.search(new RegExp('create (or replace )?function '+sig.replace(/\./g,'\\.')+'\\('))).indexOf('function ');assert(i>9,sig);const a=s.indexOf('$$',i),b=s.indexOf('$$',a+2);return 'create or replace '+s.slice(i,b+2)+';';};
const pick=(f,name)=>{const s=read(M+f),i=s.indexOf('create trigger '+name);assert(i>0,name);return s.slice(i,s.indexOf(';',i)+1);};
const REAL=[['20261126220000_day_movements.sql','public.clinic_finance_day_movements','clinic_finance.day_movements_before_money_scope'],['20261127140000_review_before_money.sql','public.clinic_reception_collect_review'],['20261210700000_reception_booking_details.sql','public.clinic_reception_booking_details'],
 ['20261214110000_prev_services_full.sql','public.clinic_reception_previous_services_full'],['20261205100000_collect_at_arrival.sql','public.clinic_reception_arrival','clinic_reception.arrival_before_money_scope'],['20261214170000_exceptional_discount_doctor_waiver.sql','public.clinic_reception_line_relief'],
 ['20261219500000_new_year_derm_discount.sql','public.clinic_reception_report_campaign_discounts'],['20261221330000_doctor_my_account.sql','public.doctor_my_account'],['20261215160000_doctor_waiver_stacking.sql','clinic_reception.line_relief_block_for'],['20261215160000_doctor_waiver_stacking.sql','clinic_reception.line_relief_apply'],
 ['20261126170000_staff_discount.sql','clinic_reception.order_discount','clinic_reception.order_discount_before_vezeeta_sms_only'],['20261203100000_vezeeta_sms_only.sql','clinic_reception.order_discount','clinic_reception.order_discount_before_new_year'],['20261219500000_new_year_derm_discount.sql','clinic_reception.order_discount','clinic_reception.order_discount_before_offers'],['20261220130000_desk_offers.sql','clinic_reception.order_discount'],
 ['20261220130000_desk_offers.sql','public.clinic_reception_offers_for'],['20261222100000_entity_kinds.sql','clinic_reception.set_payer'],['20261222100000_entity_kinds.sql','clinic_reception.entity_order_payer'],['20261222100000_entity_kinds.sql','clinic_reception.payer_quote']];
const FIX=`create role anon;create role authenticated;create schema auth;create schema clinic_reception;create schema clinic_prices;create schema clinic_finance;create schema ro_inner;set check_function_bodies=off;
 create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
 create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
 create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id::text=nullif(current_setting('request.jwt.claim.sub',true),'') $$;
 create table public.pricing_services(id uuid primary key default gen_random_uuid(),booking_code text,base_price numeric,active boolean default true);
 create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text);
 create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,active boolean default true,price numeric(14,2),pricing_service_id uuid,pricing_evidence jsonb default '{}');
 create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid);
 create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),workspace_id uuid,file_no text,name text,phone text,created_by uuid);
 create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz,ends_at timestamptz,status text,created_by uuid);
 create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,patient_id uuid,status text,opened_by uuid);
 create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,provider_id uuid,quantity numeric(14,3) not null default 1,price numeric(14,2) not null,discount numeric(5,2) not null default 0 check(discount between 0 and 100),snapshot jsonb,status text default 'ordered',created_by uuid,created_at timestamptz default now(),completed_at timestamptz,entitlement_id uuid);
 create table clinic_reception.order_quotes(order_id uuid,coverage numeric,snapshot jsonb);
 create table clinic_reception.laser_pulse_services(service_code text primary key);create sequence clinic_reception.catalog_input_epoch;
 create table clinic_reception.line_reliefs(id uuid primary key default gen_random_uuid(),order_id uuid,kind text,percent numeric,status text);create table clinic_reception.line_relief_other(order_id uuid primary key,percent numeric,updated_at timestamptz default now());
 create function clinic_reception.line_relief_payer(uuid) returns boolean language sql as $$ select false $$;
 create function clinic_reception.line_relief_total(p_order uuid,p_other numeric) returns numeric language sql as $$ select least(100,p_other+coalesce((select sum(percent) from clinic_reception.line_reliefs where order_id=p_order and status='approved'),0)) $$;
 create function clinic_prices.is_pulse(p uuid) returns boolean language sql stable as $$ select exists(select 1 from public.pricing_services s join clinic_reception.laser_pulse_services l on l.service_code=s.booking_code where s.id=p) $$;
 create function clinic_prices.resolve_before_rounding(uuid,numeric,date,uuid) returns jsonb language sql as $$ select jsonb_build_object('price',$2) $$;create function clinic_prices.resolve(p_service uuid,p_base numeric,p_date date,p_contract uuid default null) returns jsonb language sql as $$ select jsonb_build_object('price',$2) $$;
 create function clinic_prices.round_patient(v numeric) returns numeric language sql as $$ select ceil(v) $$;create function clinic_reception.round_item_price(v numeric,cap numeric) returns numeric language sql as $$ select ceil(v) $$;
 create function clinic_reception.price_round_reception() returns trigger language plpgsql as $$ begin return new;end $$;create function clinic_reception.price_round_inventory() returns trigger language plpgsql as $$ begin return new;end $$;create function clinic_reception.invoice_round_patient() returns trigger language plpgsql as $$ begin return new;end $$;
 ${grab('20261223040000_pulse_price_line_rounding.sql','clinic_reception.order_patient_estimate')}
 ${REAL.map(([f,n,as])=>as?grab(f,n).replace('function '+n+'(','function '+as+'('):grab(f,n)).join('\n')}
 ${grab('20261215160000_doctor_waiver_stacking.sql','clinic_reception.line_relief_keep_waiver')}${pick('20261215160000_doctor_waiver_stacking.sql','line_relief_keep_waiver')}
 create function clinic_reception.t_cap() returns trigger language plpgsql as $$ begin if new.discount is distinct from old.discount and new.discount>90 then raise exception 'over the limit';end if;return new;end $$;create trigger staff_order_discount before update of discount on clinic_reception.orders for each row execute function clinic_reception.t_cap();
 create function public.ro_wall_attach() returns integer language sql as $$ select 0 $$;
 insert into clinic_reception.laser_pulse_services values('T-P');insert into public.pricing_services(booking_code,base_price) values('T-P',0.5),('T-S',188);insert into clinic_reception.workspaces(mode) values('live');
 insert into clinic_reception.services(workspace_id,code,name,price,pricing_service_id) select w.id,p.booking_code,p.booking_code,p.base_price,p.id from clinic_reception.workspaces w,public.pricing_services p;insert into clinic_reception.providers(workspace_id) select id from clinic_reception.workspaces;`;
(async()=>{
 const setup=async()=>{const db=new PGlite();await db.exec(FIX);return db;};
 const db=await setup(),q=async(s,a)=>(await db.query(s,a||[])).rows,one=async(s,a)=>Object.values((await q(s,a))[0])[0];
 await assert.rejects(db.exec(MIG),/20261223100000/);await db.exec('rollback');await db.exec(BASE);
 const defs=()=>one("select md5(string_agg(pg_get_functiondef(p.oid),'' order by p.oid::regprocedure::text)) from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('public','clinic_finance','clinic_reception','clinic_prices')");
 const svc=await one("select id from clinic_reception.services where code='T-S'"),pulse=await one("select id from clinic_reception.services where code='T-P'");
 const order=(n,p,d,s,st,en)=>one("insert into clinic_reception.orders(quantity,price,discount,service_id,status,entitlement_id) values($1,$2,$3,$4,$5,$6) returning id",[n,p,d,s||svc,st||'ordered',en||null]);
 const row=async o=>{const r=(await q("select *,round(price*quantity*(1-discount/100),2) net,round(price*quantity,2)-round(round(price*quantity,2)*discount/100,2) inv from clinic_reception.orders where id=$1",[o]))[0];assert.equal(r.net,r.inv);return {net:+r.net,d:+r.discount,g:r.discount_granted==null?null:+r.discount_granted};};
 const old=await order(1,188,30),before=await defs();
 await db.exec(MIG);
 assert.equal((await row(old)).net,131.6,'a line saved before stays');
 for(const [n,p,d,w,g] of [[3,188,30,396,30],[1,350,15,298,15],[1,63,30,44,30],[7,30.5,10,192.5,10],[2,300,10,540,null],[1,200,100,0,null],[1,1.2,30,0.84,null],[250,97,33,16250,33]]){const r=await row(await order(n,p,d));assert.equal(r.net,w,`${n}x${p}-${d}%`);assert.equal(r.g,g);if(g==null)assert.equal(r.d,d);}
 assert.equal((await row(await order(999,0.5,30,pulse))).net,349.65,'pulses exact');assert.equal((await row(await order(1,188,30,null,'ordered',svc))).net,131.6,'a package line is left');
 const o=await order(1,188,0);await q("insert into clinic_reception.order_quotes(order_id,coverage) values($1,50)",[o]);await q('update clinic_reception.orders set discount=30 where id=$1',[o]);assert.equal((await row(o)).net,131.6,'an entity contract line is left');
 // the granted percent again = no change; a new price rounds again; execution does not touch it; a guard sees the granted percent
 const a=await order(1,63,30);await q('update clinic_reception.orders set discount=30 where id=$1',[a]);assert.deepEqual([(await row(a)).net,(await row(a)).g],[44,30]);
 await q('update clinic_reception.orders set price=188 where id=$1',[a]);assert.deepEqual([(await row(a)).net,(await row(a)).g],[132,30]);await q("update clinic_reception.orders set status='completed' where id=$1",[a]);assert.deepEqual([(await row(a)).net,(await row(a)).g],[132,30]);
 await assert.rejects(q('update clinic_reception.orders set discount=95 where id=$1',[await order(1,188,30)]),/over the limit/);
 await q('update clinic_reception.orders set discount=0 where id=$1',[old]);assert.deepEqual(await row(old),{net:188,d:0,g:null});
 // doctor waiver on top (real functions): 30 other + 10 relief = 40 → 112.8 → 113; writing the total again does not add the relief twice
 const l=await order(1,188,30);await q("insert into clinic_reception.line_reliefs(order_id,kind,percent,status) values($1,'waiver',10,'approved')",[l]);
 assert.equal(+(await one('select clinic_reception.line_relief_apply($1)',[l])),40);assert.equal(+(await one('select percent from clinic_reception.line_relief_other where order_id=$1',[l])),30,'the other discount is the granted one, not 29.787');assert.deepEqual([(await row(l)).net,(await row(l)).g],[113,40]);
 await q('update clinic_reception.orders set discount=40 where id=$1',[l]);assert.equal((await row(l)).g,40);await q('update clinic_reception.orders set discount=20 where id=$1',[l]);assert.deepEqual([(await row(l)).net,(await row(l)).g],[132,30],'20 other + 10 relief');
 // the waiver goes: only the other discount stays; granted again: back on top of it; and a waiver on a line with no other discount
 await q("update clinic_reception.line_reliefs set status='cancelled' where order_id=$1",[l]);await one('select clinic_reception.line_relief_apply($1)',[l]);assert.deepEqual([(await row(l)).net,(await row(l)).g],[150,20],'188 - 20% = 150.40 → 150');
 await q("update clinic_reception.line_reliefs set status='approved' where order_id=$1",[l]);await one('select clinic_reception.line_relief_apply($1)',[l]);assert.deepEqual([(await row(l)).net,(await row(l)).g],[132,30]);
 const w1=await order(1,188,0);await q("insert into clinic_reception.line_reliefs(order_id,kind,percent,status) values($1,'waiver',30,'approved')",[w1]);await one('select clinic_reception.line_relief_apply($1)',[w1]);await one('select clinic_reception.line_relief_apply($1)',[w1]);assert.deepEqual([(await row(w1)).net,(await row(w1)).g],[132,30]);
 await q("update clinic_reception.line_reliefs set status='cancelled' where order_id=$1",[w1]);await one('select clinic_reception.line_relief_apply($1)',[w1]);assert.deepEqual(await row(w1),{net:188,d:0,g:null},'no trace of the waiver');
 const up=await order(1,63,0);await q("insert into clinic_reception.line_reliefs(order_id,kind,percent,status) values($1,'discount',30,'approved')",[up]);await one('select clinic_reception.line_relief_apply($1)',[up]);assert.deepEqual([(await row(up)).net,(await row(up)).g],[44,30]);
 await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const nets=()=>one("select string_agg(round(price*quantity*(1-discount/100),2)::text,',' order by id) from clinic_reception.orders"),n0=await nets();
 await db.exec(RB);assert.equal(await defs(),before,'exact rollback');assert.equal(await nets(),n0,'no line moves');assert(+(await one('select count(*) from clinic_prices.after_discount_granted'))>0);
 // the whole live file, on a database that has neither migration (07 and 09 need the full schema: live only)
 const db2=await setup();const rows=(await db2.exec(LIVE)).filter(x=>x.fields&&x.fields.some(f=>f.name==='chk')).pop().rows;
 for(const x of rows){if(process.env.SHOW)console.log(x.chk,x.ok,x.detail);if(!/^0[79] /.test(x.chk))assert.equal(x.ok,true,x.chk+' → '+x.detail);}assert.equal(rows.length,19);
 console.log('PASS round after discount');process.exit(0);
})().catch(e=>{console.error(e.message,e.where||'',e.stack.split('\n').filter(l=>/tests\//.test(l))[0]);process.exit(1);});
