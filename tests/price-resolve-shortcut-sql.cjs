// ci:fast
// 20261223250000: clinic_prices.resolve skips the pulse / rounding look-ups for a price already on its rounding step — every answer identical.
// PGlite on the REAL resolve, round_unit and is_pulse: every piaster from 0 to 120 pounds, 3-decimal and negative prices, null and refused
// answers, pulses, both rounding directions, a contract; fewer look-ups; the live dry-run file; md5 guard; exact rollback.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const R=f=>fs.readFileSync(f,'utf8'),N='20261223250000_price_resolve_shortcut',MIG=R('supabase/migrations/'+N+'.sql'),RB=R('supabase/rollbacks/'+N+'.rollback.sql'),LIVE=R('tests/price-resolve-shortcut-live-rollback.sql');
const body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];assert.equal(body(LIVE),body(MIG));assert.match(LIVE.trim(),/rollback;$/);
const U=R('supabase/migrations/20261223100000_unit_price_rounding.sql'),P=R('supabase/migrations/20261223040000_pulse_price_line_rounding.sql');
const cut=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,a);return s.slice(i,s.indexOf(b,i)+b.length);};
const S='00000000-0000-4000-8000-000000000001',L='00000000-0000-4000-8000-000000000002';
(async()=>{const db=new PGlite(),q=async(s,a)=>(await db.query(s,a)).rows;
try{
 await db.exec(`create role anon;create role authenticated;create schema clinic_prices;create schema clinic_reception;set check_function_bodies=off;create sequence public.t_pulse;
  create table public.pricing_services(id uuid primary key,booking_code text,base_price numeric);create table clinic_reception.laser_pulse_services(service_code text);insert into clinic_reception.laser_pulse_services values('LAS');
  insert into public.pricing_services values('${S}','KSHF',300),('${L}','LAS',1.35);create table clinic_reception.services(pricing_service_id uuid,price numeric,active boolean);insert into clinic_reception.services values('${S}',299.6,true);
  create function clinic_reception.today() returns date language sql stable as $$select date '2026-12-23'$$;
  create function clinic_prices.resolve_before_rounding(a uuid,b numeric,c date,d uuid) returns jsonb language plpgsql stable as $$begin if b=-1 then return null;end if;if b=-2 then return jsonb_build_object('price',null);end if;if b=-3 then raise exception 'مرفوض';end if;
   return jsonb_build_object('price',b,'source','base');end $$;
  ${cut(U,'create table clinic_prices.unit_rounding','insert into clinic_prices.unit_rounding(direction) values (\'nearest\');')}
  ${cut(U,'create function clinic_prices.round_unit','\n$$;')}
  ${cut(P,'create function clinic_prices.is_pulse','\n$$;').replace('select exists','select nextval(\'public.t_pulse\')>0 and exists').replace(' stable ',' volatile ')}
  ${cut(U,'create or replace function clinic_prices.resolve(','\nend $$;')}
  revoke all on function clinic_prices.resolve(uuid,numeric,date,uuid) from public;`);
 const all=()=>q(`select s,d,b,clinic_prices.resolve(s,b,date '2026-12-23',d) r from unnest(array['${S}','${L}']::uuid[]) s,unnest(array[null,'${S}']::uuid[]) d,
   (select g/100.0 b from generate_series(0,12000) g union all select g/1000.0 from generate_series(1,60001,37) g union all select unnest(array[-1,-2,-5.5,1000,999.99,12345.67,49.995,49.875])) x order by 1,2,3`);
 const n=async()=>+(await q("select nextval('public.t_pulse') x"))[0].x,sig=async()=>(await q("select md5(pg_get_functiondef(oid)) d,proacl::text a from pg_proc where oid='clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure"))[0];
 const d0=await sig(),out={};let a=await n();out.nearest=await all();const calls0=await n()-a;await db.exec("update clinic_prices.unit_rounding set direction='up'");out.up=await all();await db.exec("update clinic_prices.unit_rounding set direction='nearest'");
 const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(rows.some(r=>!r.ok))console.log(rows);assert.equal(rows.length,4);assert(rows.every(r=>r.ok===true));assert.deepEqual(await sig(),d0,'nothing kept');
 await db.exec(MIG);a=await n();assert.deepEqual(await all(),out.nearest,'nearest: identical');const calls1=await n()-a;assert(calls1<calls0);
 await db.exec("update clinic_prices.unit_rounding set direction='up'");assert.deepEqual(await all(),out.up,'up: identical');
 a=await n();await q(`select clinic_prices.resolve('${S}',300,date '2026-12-23')`);assert.equal(await n()-a,1,'a whole-pound price: no look-up');
 await assert.rejects(()=>q(`select clinic_prices.resolve('${S}',-3,date '2026-12-23')`),/مرفوض/);assert.equal((await sig()).a,d0.a);
 await assert.rejects(()=>db.exec(MIG),/اتغيّرت عن النسخة المتوقعة/);await db.exec('rollback');await db.exec(RB);assert.deepEqual(await sig(),d0,'exact rollback');
 console.log('PASS price resolve shortcut SQL: '+(out.nearest.length*2)+' answers identical in both rounding directions; no look-up for a price already on its step; live dry-run file; exact rollback.');
}catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();
