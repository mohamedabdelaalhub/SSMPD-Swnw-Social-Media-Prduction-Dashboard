// ci:fast
// Rounding on the UNIT price only, totals exact (20261223100000). The real 20261220100000 and 20261223040000 run first, then this file, the
// coverage step, a rerun (refused), the exact rollback, and the whole live dry-run file. Invented data only.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const read=f=>fs.readFileSync(f,'utf8'),M='supabase/migrations/',MIG=read(M+'20261223100000_unit_price_rounding.sql'),RB=read('supabase/rollbacks/20261223100000_unit_price_rounding.rollback.sql'),LIVE=read('tests/unit-price-rounding-live-rollback.sql');
const body=s=>s.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=s=>s.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.equal(body(LIVE),body(MIG),'live dry-run carries the exact body');assert.equal(rb(LIVE),rb(RB),'and the exact rollback');assert.match(LIVE.trim(),/rollback;$/);
const old=read('tests/patient-price-rounding-sql.cjs'),STANDINS=old.slice(old.indexOf('const STANDINS=`')+16,old.indexOf('`;\n(async'));
const cut=(f,a,b)=>{const s=read(M+f),i=s.indexOf(a),j=s.indexOf(b,i);assert(i>=0&&j>i,a);return s.slice(i,j);};
const EK='20261222100000_entity_kinds.sql',X='round(o.price * o.quantity, 2) - round(o.price * o.quantity * o.discount / 100, 2)';
// the entity bodies carry the real answer lines
const share=(a,b)=>{const s=read(M+EK),i=s.indexOf(a),j=s.indexOf("'patient_share', ceil(",i),k=s.indexOf(b,j);assert(i>0&&j>i&&k>j);return s.slice(j,k);};
const MORE=`alter table clinic_reception.order_quotes add column snapshot jsonb;alter table clinic_reception.services add column version int default 1,add column active boolean default true,add column pricing_service_id uuid,add column pricing_evidence jsonb default '{}',add column price numeric(14,2);
 alter table clinic_reception.orders add column if not exists entitlement_id uuid,add column if not exists created_at timestamptz default now();
 create table public.pricing_services(id uuid primary key default gen_random_uuid(),booking_code text,canonical_code text,name text,base_price numeric,active boolean default true);
 create table clinic_reception.laser_pulse_services(service_code text primary key);create sequence clinic_reception.catalog_input_epoch;
 create table clinic_reception.package_templates(workspace_id uuid,pricing_package_id uuid,name text,price numeric,active boolean default true);
 create function clinic_reception.today() returns date language sql stable as $$ select current_date $$;
 create function clinic_reception.credit_free(uuid,uuid) returns numeric language sql as $$ select 0::numeric $$;
 create function clinic_reception.sync_catalog(w uuid) returns void language sql as $$ select $$;
 create or replace function clinic_prices.resolve(p_service uuid,p_base numeric,p_date date,p_contract uuid default null) returns jsonb language sql stable security definer as $$ select jsonb_build_object('price',p_base,'source','existing') $$;
 ${cut('20261205100000_collect_at_arrival.sql','create function clinic_reception.order_patient_estimate','create function clinic_reception.visit_to_collect')}
 create schema if not exists ro_inner;
 create function ro_inner.clinic_reception_collect_review(p_workspace uuid,p uuid) returns jsonb language plpgsql as $$ begin return (select jsonb_build_object('amount', coalesce(i.amount, ${X})) from clinic_reception.orders o left join clinic_reception.invoices i on i.order_id=o.id where o.id=p);end $$;
 create function ro_inner.clinic_reception_booking_details(p_workspace uuid,p uuid) returns jsonb language plpgsql as $$ begin return (select jsonb_build_object('due', coalesce(i.amount, ${X})) from clinic_reception.orders o left join clinic_reception.invoices i on i.order_id=o.id where o.id=p);end $$;
 create function clinic_finance.day_movements_before_money_scope(p_shift uuid,p_from date,p_to date,p_cashier uuid) returns jsonb language plpgsql as $$ begin return (select jsonb_agg(jsonb_build_object('due', coalesce(i.amount, ${X}))) from clinic_reception.orders o left join clinic_reception.invoices i on i.order_id=o.id where o.id=p_shift);end $$;
 create function public.clinic_reception_cross_shift(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql as $$ declare v clinic_reception.visits%rowtype; begin v.id:=(p_payload->>'visit')::uuid;
  return to_jsonb(coalesce((select sum(o.price * o.quantity * (1 - o.discount / 100)) from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered'), 0));end $$;
 create function clinic_reception.set_payer(p_workspace uuid,p_appointment uuid,p jsonb,p_me uuid) returns jsonb language plpgsql as $$ declare c jsonb:=p;pr numeric:=(p->>'price')::numeric; begin
  if p ? 'claim' then return jsonb_build_object(${share('create function clinic_reception.set_payer(',';\n')};end if;
  return jsonb_build_object('patient_share', ceil(pr * (1 - (c->>'percent')::numeric / 100)));end $$;
 create function clinic_reception.payer_quote(p_order uuid,p_me uuid) returns jsonb language plpgsql as $$ declare l record; begin select 100.5::numeric total, 40.25::numeric claim into l;return jsonb_build_object('patient_share', ceil(l.total - l.claim));end $$;
 create function clinic_reception.entity_order_payer(p_workspace uuid,p jsonb,p_me uuid) returns jsonb language plpgsql as $$ declare c jsonb:=p;o record; begin select 350::numeric price,1::numeric quantity into o;
  return jsonb_build_object('net', ceil(o.price * o.quantity * (1 - (c->>'percent')::numeric / 100)), ${share('create function clinic_reception.entity_order_payer(',';\n')};end $$;
 insert into clinic_reception.laser_pulse_services values('T-P1'),('T-P2');
 insert into public.pricing_services(booking_code,name,base_price) values('T-P1','pulse',0.5),('T-P2','pulse 2027',1.35),('T-S1','a',297.4),('T-S2','b',12.13),('T-S3','c',300);
 insert into clinic_reception.workspaces(mode) values('live');insert into clinic_reception.services(workspace_id) select id from clinic_reception.workspaces;insert into clinic_reception.providers(workspace_id) select id from clinic_reception.workspaces;`;
(async()=>{
 const setup=async()=>{const db=new PGlite();await db.exec(STANDINS);await db.exec(MORE);await db.exec(read(M+'20261220100000_patient_price_rounding.sql'));await db.exec(read(M+'20261223040000_pulse_price_line_rounding.sql'));return db;};
 const db=await setup(),q=async(s,a)=>(await db.query(s,a||[])).rows,one=async(s,a)=>Object.values((await q(s,a))[0])[0];
 const price=async c=>+(await one('select clinic_prices.resolve(id,base_price,current_date) r from public.pricing_services where booking_code=$1',[c])).price;
 const defs=()=>one("select md5(string_agg(pg_get_functiondef(p.oid),'' order by p.oid::regprocedure::text)) from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('public','ro_inner','clinic_finance','clinic_reception','clinic_prices') and p.prokind='f'");
 const uid=await one("insert into public.admins(user_id,role) values(gen_random_uuid(),'super_admin') returning user_id");await db.exec(`set request.jwt.claim.sub='${uid}'`);
 const W=await one('select id from clinic_reception.workspaces'),visit=await one("insert into clinic_reception.visits(workspace_id,status) values($1,'open') returning id",[W]);
 const order=(p,n,d)=>one("insert into clinic_reception.orders(workspace_id,visit_id,quantity,price,discount,status) values($1,$2,$3,$4,$5,'ordered') returning id",[W,visit,n,p,d||0]);
 assert.equal(await price('T-S2'),13,'before: up to the pound');const before=await defs();
 await db.exec(MIG);
 for(const [c,w] of [['T-P1',0.5],['T-P2',1.35],['T-S1',297],['T-S2',12.25],['T-S3',300]])assert.equal(await price(c),w,c);
 // asked = shown everywhere = exact
 let sum=0;for(const [n,p,d,w] of [[999,0.5,0,499.5],[1,350,15,297.5],[7,12.25,0,85.75]]){const o=await order(p,n,d);sum+=w;assert.equal(+(await one('select clinic_reception.order_patient_estimate($1)',[o])),w);
  assert.equal(+(await one('select ro_inner.clinic_reception_collect_review(null,$1)',[o])).amount,w);assert.equal(+(await one('select ro_inner.clinic_reception_booking_details(null,$1)',[o])).due,w);
  assert.equal(+(await one('select clinic_finance.day_movements_before_money_scope($1,null,null,null)',[o]))[0].due,w);}
 assert.equal(+(await one("select public.clinic_reception_cross_shift(null,'x',jsonb_build_object('visit',$1::uuid),null)",[visit])),sum,'the cross-shift limit = the exact sum');
 // coverage 333 at 35% → payer 116.55, patient 216.45: before the invoice and on it
 const o=await order(333,1);await q("insert into clinic_reception.order_quotes(order_id,coverage,snapshot) values($1,35,'{\"coverage\":35}')",[o]);assert.equal(+(await one('select clinic_reception.order_patient_estimate($1)',[o])),216.45);
 const inv=await one("insert into clinic_reception.invoices(workspace_id,order_id,kind,amount,payer_amount) values($1,$2,'service',333,0) returning id",[W,o]);assert.equal(+(await one('select clinic_reception.command_cover_standin($1)',[inv])),116.55,'the payer keeps its piasters');
 assert.equal((await one("select clinic_reception.set_payer(null,null,'{\"price\":350,\"percent\":15}',null)")).patient_share,297.5);assert.equal((await one("select clinic_reception.set_payer(null,null,'{\"total\":100.5,\"claim\":40.25}',null)")).patient_share,60.25);
 assert.equal((await one('select clinic_reception.payer_quote(null,null)')).patient_share,60.25);assert.deepEqual(await one("select clinic_reception.entity_order_payer(null,'{\"percent\":15}',null)"),{net:297.5,patient_share:297.5});
 // the switch
 await q("select clinic_prices.set_unit_rounding('up')");assert.equal(await price('T-S1'),298);await assert.rejects(q("select clinic_prices.set_unit_rounding('down')"));
 await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await db.exec(RB);assert.equal(await defs(),before,'exact rollback');assert.equal(await price('T-S2'),13);
 const db2=await setup(),rows=(await db2.exec(LIVE)).filter(x=>x.fields&&x.fields.some(f=>f.name==='chk')).pop().rows;
 for(const x of rows){if(process.env.SHOW)console.log(x.chk,x.ok,x.detail);assert.equal(x.ok,true,x.chk+' → '+x.detail);}assert.equal(rows.length,13);
 console.log('PASS unit price rounding');process.exit(0);
})().catch(e=>{console.error(e.message,e.where||'',e.stack.split('\n').filter(l=>/tests\//.test(l))[0]);process.exit(1);});
