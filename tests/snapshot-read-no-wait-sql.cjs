// ci:fast
// 20261223240000: a reception read never waits behind the workspace lock (2026-12-23 «canceling statement due to statement timeout»). PGlite on the REAL
// bodies: sync_native_links (20261017130324 + 20261214970000), sync_catalog (20261028215551 + its later one-line patches), the read function
// (20261212970000). Checks: nothing to copy → no workspace lock and no write; each kind of change is noticed and copied; a fixed price with
// piasters is not a change; the sweeps leave rows that are off alone, so the catalogue skip holds; commands' sync still locks; exact rollback;
// the live dry-run file itself. One PGlite has one connection: waiting between two sessions is proven by the SKIP LOCKED text here and was run
// on PostgreSQL 16 with two sessions (numbers in the PR). DUMP=1 prints the schema for that run.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const R=f=>fs.readFileSync(f,'utf8'),M=n=>R('supabase/migrations/'+n+'.sql'),N='20261223240000_snapshot_read_no_wait';
const MIG=M(N),RB=R('supabase/rollbacks/'+N+'.rollback.sql'),LIVE=R('tests/snapshot-read-no-wait-live-rollback.sql');
const body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
assert.equal(body(LIVE),body(MIG),'live dry-run body == migration body');assert.match(LIVE.trim(),/rollback;$/);assert.match(MIG,/for update skip locked/);
const cut=(s,from,to)=>{const i=s.indexOf(from);assert(i>=0,from.slice(0,60));const j=s.indexOf(to,i);assert(j>i);return s.slice(i,j+to.length);};
const once=(s,a,b)=>{assert.equal(s.split(a).length,2,a.slice(0,70));return s.replace(a,()=>b);};
let NATIVE=cut(M('20261017130324_reception_canonical_catalog'),'create function clinic_reception.sync_native_links','\nend $$;');
{const s=M('20261214970000_reception_speed_round2'),p=s.slice(s.indexOf("'native_mirror'"));for(const m of p.matchAll(/\$a\$([\s\S]*?)\$a\$,\s*\$b\$([\s\S]*?)\$b\$/g))NATIVE=once(NATIVE,m[1],m[2]);
 NATIVE=once(NATIVE,' expected=clinic_finance.shift_cash(f.id),\n difference=f.counted-clinic_finance.shift_cash(f.id)\n from clinic_finance.shifts f where mapped.workspace_id=p_workspace and mapped.finance_shift_id=f.id;',
  ' expected=c.cash,\n difference=f.counted-c.cash\n from clinic_finance.shifts f cross join lateral (select clinic_finance.shift_cash(f.id) cash offset 0) c where mapped.workspace_id=p_workspace and mapped.finance_shift_id=f.id\n  and (mapped.status,mapped.closed_at,mapped.counted,mapped.reviewed_by,mapped.review_note,mapped.expected,mapped.difference)\n      is distinct from (f.status,f.closed_at,f.counted,f.reviewed_by,f.review_note,c.cash,f.counted-c.cash);');}
const SRC=M('20261028215551_shared_price_references_and_list_permissions'),ci=SRC.search(/create or replace function clinic_reception\.sync_catalog\(/i);assert(ci>0);
let CAT=SRC.slice(ci,SRC.indexOf('end $function$',ci)+14)+';';CAT=CAT.replace(/sync_catalog\(/i,'sync_catalog_before_supervisor(');
CAT=once(CAT,'update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and (r.pricing_package_id is null or not exists(','update clinic_reception.package_templates r set active=false where r.workspace_id=p_workspace and not (r.pricing_package_id is null and coalesce(r.orthodontic,false)) and (r.pricing_package_id is null or not exists(');
const READ=cut(M('20261212970000_reception_home_speed'),'create function clinic_reception.sync_catalog_for_read(','\nend $$;').replace('sync_catalog_for_read(','sync_catalog_for_read_before_supervisor(');
const ROUND=cut(M('20261220100000_patient_price_rounding'),'create function clinic_reception.round_item_price','\n$$;'),ROUNDT=cut(M('20261220100000_patient_price_rounding'),'create function clinic_reception.price_round_reception','\nend $$;');
const FIXED=cut(M('20261202120000_reception_fixed_price'),'create function clinic_reception.fixed_price_guard','\nend $$;'),PHONE=cut(M('20261208130000_assistant_patient_lookup'),'create function clinic_reception.keep_reception_phone','\nend $$;');
const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0'),WS=U(50);
const SETUP=`do $$ begin create role anon; exception when duplicate_object then null; end $$;do $$ begin create role authenticated; exception when duplicate_object then null; end $$;
 create schema clinic_finance;create schema clinic_reception;create schema clinic_prices;set check_function_bodies=off;
 create table public.admins(id uuid primary key);create table public.patients(id uuid primary key,patient_code text,full_name text,phone text,gender text);
 create table public.inventory_items(id uuid primary key,active boolean,name text,base_unit text,markup_percent numeric,track_lots boolean,pricing_kind text,fixed_sale_price numeric,max_sale_price numeric);
 create table public.inventory_locations(id uuid primary key,active boolean,name text);create table public.inventory_suppliers(id uuid primary key,active boolean,name text);
 create table public.pricing_services(id uuid primary key,name text,active boolean,booking_enabled boolean,booking_code text,booking_department text,booking_minutes int,base_price numeric,supplies_used jsonb,profit_margin_percent numeric default 0,booking_requires_device boolean default false);
 create table public.pricing_supplies(id uuid primary key,name text,active boolean,inventory_item_id uuid,inventory_quantity_per_unit numeric,units_per_package numeric,package_price numeric);
 create table public.pricing_packages(id uuid primary key,name text,active boolean,booking_enabled boolean,booking_visits int,booking_validity_days int,booking_terms text,services_included jsonb,profit_margin_percent numeric default 0);
 create table public.contracting_entities(id uuid primary key,name text);
 create table public.contracting_entity_contracts(id uuid primary key,entity_id uuid,status text,booking_service_ids uuid[] default '{}',start_date date,end_date date,booking_billing_kind text,booking_coverage numeric,discount_percent numeric,terms_notes text,cashback_percent numeric,contract_number text,created_by uuid);
 create table clinic_finance.registers(id uuid primary key,name text,operation_mode text);
 create table clinic_finance.shifts(id uuid primary key,register_id uuid,cashier_id uuid,status text,opened_at timestamptz,closed_at timestamptz,counted numeric,reviewed_by uuid,review_note text,cash numeric default 0);
 create function clinic_finance.shift_cash(p uuid) returns numeric language sql stable as $f$select cash from clinic_finance.shifts where id=p$f$;
 create table clinic_reception.workspaces(id uuid primary key,mode text);create function clinic_reception.today() returns date language sql stable as $f$select (now() at time zone 'Africa/Cairo')::date$f$;
 create function clinic_reception.ws_is_live(p uuid) returns boolean language sql stable as $f$select exists(select 1 from clinic_reception.workspaces where id=p and mode='live')$f$;
 create function clinic_reception.number(p text,d int) returns numeric language sql immutable as $f$select round(p::numeric,d)$f$;
 create function clinic_prices.resolve(a uuid,b numeric,c date,d uuid default null) returns jsonb language sql stable as $f$select jsonb_build_object('price',b)$f$;
 create table clinic_reception.appointments(workspace_id uuid,starts_at timestamptz);
 create table clinic_reception.patients(id uuid primary key,workspace_id uuid,patient_id uuid,file_no text,name text,phone text,gender text);
 create table clinic_reception.items(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,unit text,markup numeric,track_expiry boolean,inventory_item_id uuid,sale_price numeric(14,2) not null default 0,unique(workspace_id,code));
 create table clinic_reception.price_round_events(source text,inventory_item_id uuid,reception_item_id uuid,from_price numeric,to_price numeric,ceiling numeric);
 create table clinic_reception.locations(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,inventory_location_id uuid);create table clinic_reception.suppliers(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,inventory_supplier_id uuid);
 create table clinic_reception.registers(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,direction text,finance_register_id uuid);
 create table clinic_reception.shifts(id uuid primary key,workspace_id uuid,register_id uuid,cashier_id uuid,status text,opened_at timestamptz,closed_at timestamptz,counted numeric,reviewed_by uuid,review_note text,expected numeric,difference numeric,finance_shift_id uuid);
 create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,version int default 1,department text,minutes int,requires_device boolean,price numeric,bom jsonb,active boolean not null default true,pricing_service_id uuid,source_fingerprint text,pricing_evidence jsonb,placeholder boolean default false);
 create table clinic_reception.catalog_issues(workspace_id uuid,kind text,source_id uuid,name text,detail text);create table clinic_reception.entities(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,kind text,contracting_entity_id uuid);
 create table clinic_reception.entity_contracts(id uuid primary key default gen_random_uuid(),workspace_id uuid,entity_id uuid,service_code text,price numeric,coverage numeric,valid_from date,valid_to date,reference text,terms text,status text not null,created_by uuid,external_contract_id uuid,source_fingerprint text,source_terms jsonb);
 create table clinic_reception.package_templates(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,version int default 1,price numeric,visits int,validity_days int,terms text,active boolean not null default true,pricing_package_id uuid,source_fingerprint text,orthodontic boolean default false);
 create table clinic_reception.template_lines(template_id uuid,visit_no int,service_id uuid,quantity numeric,standalone_price numeric,service_snapshot jsonb);
 create sequence clinic_reception.catalog_input_epoch;select setval('clinic_reception.catalog_input_epoch',1,true);
 create table clinic_reception.catalog_read_syncs(workspace_id uuid primary key,day date not null,epoch bigint not null,synced_at timestamptz not null);
 create function clinic_reception.catalog_input_changed() returns trigger language plpgsql as $f$begin perform nextval('clinic_reception.catalog_input_epoch');return null;end $f$;
 ${['public.pricing_services','public.pricing_packages','clinic_reception.services','clinic_reception.package_templates','clinic_reception.entity_contracts','public.contracting_entity_contracts'].map(t=>`create constraint trigger catalog_input_changed after insert or delete or update on ${t} deferrable initially deferred for each row execute function clinic_reception.catalog_input_changed();`).join('\n ')}
 ${ROUND}
 ${ROUNDT}
 ${FIXED}
 ${PHONE}
 create trigger zz_fixed before insert or update on clinic_reception.items for each row execute function clinic_reception.fixed_price_guard();
 create trigger zzzzz_round before insert or update on clinic_reception.items for each row execute function clinic_reception.price_round_reception();
 create trigger keep_phone before update of phone on clinic_reception.patients for each row execute function clinic_reception.keep_reception_phone();
 ${NATIVE}
 ${CAT}
 create function clinic_reception.sync_catalog(p_workspace uuid) returns void language plpgsql security definer as $f$begin perform clinic_reception.sync_catalog_before_supervisor(p_workspace);end $f$;
 ${READ}
 revoke all on all functions in schema clinic_reception from public;
 insert into clinic_reception.workspaces values('${WS}','live'),('${U(51)}','practice');
 insert into public.patients values('${U(1)}','P-1','مريض 1','0100','ذكر'),('${U(2)}','P-2','مريض 2','','أنثى');
 insert into clinic_reception.patients values('${U(11)}','${WS}','${U(1)}','P-1','مريض 1','0100','ذكر'),('${U(12)}','${WS}','${U(2)}','P-2','مريض 2','0111','أنثى');
 insert into public.inventory_items values('${U(21)}',true,'شاش','قطعة',20,true,'markup',null,null),('${U(22)}',true,'أمبول','أمبول',0,true,'fixed',12.5,null),('${U(23)}',true,'دواء','علبة',0,true,'fixed',12.3,12.6);
 insert into public.inventory_locations values('${U(31)}',true,'مخزن');insert into public.inventory_suppliers values('${U(32)}',true,'مورد');
 insert into clinic_finance.registers values('${U(41)}','درج','receive');insert into clinic_finance.shifts(id,register_id,cashier_id,status,opened_at,cash) values('${U(42)}','${U(41)}','${U(3)}','open',now(),100);
 insert into public.pricing_services values('${U(61)}','كشف',true,true,'KSHF','باطنة',15,300,'[]'),('${U(62)}','ناقصة',true,true,'','باطنة',15,300,'[]'),('${U(63)}','موقوفة',false,true,'OLD','باطنة',15,300,'[]');
 insert into clinic_reception.services(workspace_id,code,active,pricing_service_id) values('${WS}','OLD',false,'${U(63)}'),('${WS}','X1',false,null),('${WS}','BAD',false,'${U(62)}');
 insert into public.pricing_packages values('${U(71)}','باكج ناقص',true,true,null,null,'','[]'),('${U(72)}','باكج قديم',false,true,1,1,'شروط','[]');
 insert into clinic_reception.package_templates(workspace_id,code,active,pricing_package_id) values('${WS}','P1',false,'${U(71)}'),('${WS}','P2',false,'${U(72)}');
 insert into clinic_reception.entity_contracts(workspace_id,status,external_contract_id) values('${WS}','rejected','${U(81)}');`;
if(process.env.DUMP){process.stdout.write(SETUP);process.exit(0);}
(async()=>{const db=new PGlite(),q=async(s,a)=>(await db.query(s,a)).rows;
try{
 await db.exec(SETUP);
 const read=()=>db.exec(`select clinic_reception.sync_catalog_for_read_before_supervisor('${WS}')`);
 const st=async()=>(await q(`select (select last_value from clinic_reception.catalog_input_epoch)::int e,(select epoch from clinic_reception.catalog_read_syncs where workspace_id='${WS}')::int m`))[0];
 // did a read take the workspace row lock? FOR UPDATE stamps the row's xmax
 const locked=async f=>{const x=async()=>(await q(`select xmax::text x from clinic_reception.workspaces where id='${WS}'`))[0].x,b=await x();await f();return (await x())!==b;};
 const sigs=async()=>q("select p.proname n,md5(pg_get_functiondef(p.oid)) d,p.proacl::text a from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname='clinic_reception' order by 1");
 const rows=async()=>JSON.stringify(await q("select (select jsonb_agg(to_jsonb(s)-'id' order by code,version) from clinic_reception.services s) s,(select jsonb_agg(to_jsonb(s)-'id' order by code,version) from clinic_reception.package_templates s) p,(select jsonb_agg(to_jsonb(s)-'id') from clinic_reception.entity_contracts s) c,(select jsonb_agg(to_jsonb(s)-'id' order by code) from clinic_reception.items s) i,(select jsonb_agg(to_jsonb(s) order by id) from clinic_reception.shifts s) sh,(select jsonb_agg(to_jsonb(s) order by id) from clinic_reception.patients s) pt"));
 // BEFORE: every read locks, and the sweep moves the counter each time, so the skip never holds
 await read();await read();let s=await st();assert.notEqual(s.e,s.m,'the bug: the sync itself moves the counter');assert.equal(await locked(read),true,'the bug: a read with nothing to copy locks');
 const before=await rows(),d0=await sigs();
 // the live dry-run file
 const res=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(res.some(r=>r.ok!==true))console.log(res);assert.equal(res.length,8);assert(res.every(r=>r.ok===true));assert.deepEqual(await sigs(),d0,'nothing kept');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // one catalogue sync, then nothing: no lock, the counter stays still, same rows as the old sync leaves
 await read();s=await st();assert.equal(s.e,s.m,'the sync no longer moves the counter');assert.equal(await rows(),before,'same rows');
 assert.equal(await locked(read),false,'nothing to copy → no workspace lock');assert.equal(await locked(read),false);
 const differs=async()=>(await q(`select clinic_reception.native_links_differ('${WS}') x`))[0].x;assert.equal(await differs(),false,'a fixed price with piasters / under a ceiling is not a change');
 assert.deepEqual((await q('select sale_price::float p from clinic_reception.items where inventory_item_id is not null order by inventory_item_id')).map(r=>r.p),[0,13,12.5]);
 // every kind of change is noticed, copied under the lock, then quiet again — the same end state the mirror itself gives
 for(const [what,sql,chk] of [
  ['patient name',`update public.patients set full_name='اسم جديد' where id='${U(1)}'`,"select name='اسم جديد' x from clinic_reception.patients where file_no='P-1'"],
  ['patient phone',`update public.patients set phone='0122' where id='${U(2)}'`,"select phone='0122' x from clinic_reception.patients where file_no='P-2'"],
  ['item unit',`update public.inventory_items set base_unit='لفة' where id='${U(21)}'`,"select unit='لفة' x from clinic_reception.items where name='شاش'"],
  ['fixed price',`update public.inventory_items set fixed_sale_price=20.25 where id='${U(22)}'`,"select sale_price=21 x from clinic_reception.items where name='أمبول'"],
  ['new item',`insert into public.inventory_items values('${U(24)}',true,'جديد','قطعة',0,true,'markup',null,null)`,"select true x from clinic_reception.items where name='جديد'"],
  ['new location',`insert into public.inventory_locations values('${U(33)}',true,'مخزن 2')`,"select true x from clinic_reception.locations where name='مخزن 2'"],
  ['new supplier',`insert into public.inventory_suppliers values('${U(34)}',true,'مورد 2')`,"select true x from clinic_reception.suppliers where name='مورد 2'"],
  ['new register',`insert into clinic_finance.registers values('${U(43)}','درج 2','both')`,"select true x from clinic_reception.registers where name='درج 2'"],
  ['register mode',`update clinic_finance.registers set operation_mode='both' where id='${U(41)}'`,"select direction='both' x from clinic_reception.registers where name='درج'"],
  ['new shift',`insert into clinic_finance.shifts(id,register_id,cashier_id,status,opened_at,cash) values('${U(44)}','${U(43)}','${U(4)}','open',now(),0)`,`select true x from clinic_reception.shifts where id='${U(44)}'`],
  ['shift cash',`update clinic_finance.shifts set cash=250 where id='${U(42)}'`,`select expected=250 x from clinic_reception.shifts where id='${U(42)}'`],
  ['shift closed',`update clinic_finance.shifts set status='closed',counted=240,closed_at=now() where id='${U(42)}'`,`select status='closed' and difference=-10 x from clinic_reception.shifts where id='${U(42)}'`]]){
  await db.exec(sql);assert.equal(await differs(),true,what+' noticed');assert.equal(await locked(read),true,what+' copied under the lock');assert.equal((await q(chk))[0]?.x,true,what+' copied');
  await db.exec(`select clinic_reception.sync_native_links('${WS}')`);assert.equal(await differs(),false,what+' → quiet after');}
 // a blank archive phone does not count; another workspace is not live → nothing
 await db.exec(`update public.patients set phone='' where id='${U(2)}'`);assert.equal(await differs(),false);assert.equal((await q(`select clinic_reception.native_links_differ('${U(51)}') x`))[0].x,false);
 // the catalogue still syncs on a real change: a service switched off / a price change / a new day
 await read();await db.exec(`update public.pricing_services set base_price=350 where id='${U(61)}'`);await read();assert.equal((await q("select price::float p from clinic_reception.services where code='KSHF' and active"))[0].p,350);
 await db.exec(`update public.pricing_services set active=false where id='${U(61)}'`);await read();assert.equal((await q("select count(*)::int n from clinic_reception.services where code='KSHF' and active"))[0].n,0,'switched off');
 await read();assert.equal(await locked(read),false);await db.exec("update clinic_reception.catalog_read_syncs set day=day-1");assert.equal(await locked(read),true,'a new day → a full sync');
 // commands: their sync still takes the lock
 assert.equal(await locked(()=>db.exec(`select clinic_reception.sync_catalog('${WS}')`)),true,'commands keep the lock');
 // exact rollback
 await db.exec(RB);assert.deepEqual(await sigs(),d0);await assert.rejects(()=>db.exec(RB),/مش متطبق/);await db.exec('rollback');
 console.log('PASS snapshot read no wait SQL: nothing to copy → no lock, no write; 12 kinds of change noticed and copied; the catalogue skip holds; commands still lock; live dry-run file; exact rollback.');
}catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();
