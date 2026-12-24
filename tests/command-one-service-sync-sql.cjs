// ci:fast
// 20261223270000: a booking syncs only the service it books («ما يقرب الخدمة اللي احنا مختارينها فقط»). PGlite on the real sync text (the base of
// tests/snapshot-read-no-wait-sql.cjs + the later one-line patches). Random catalogues: every command of every service, package and contract
// line gives the same answer, price, supplies and refusal as the old command with its full sync; exact rollback; the live dry-run file itself.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),{execFileSync}=require('child_process');
const R=f=>fs.readFileSync(f,'utf8'),M=n=>R('supabase/migrations/'+n+'.sql'),N='20261223270000_command_one_service_sync';
const MIG=M(N),RB=R('supabase/rollbacks/'+N+'.rollback.sql'),LIVE=R('tests/command-one-service-sync-live-rollback.sql'),body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
assert.equal(body(LIVE),body(MIG),'live dry-run body == migration body');assert.match(LIVE.trim(),/rollback;$/);
let S=execFileSync('node',['tests/snapshot-read-no-wait-sql.cjs'],{env:{...process.env,DUMP:'1'},encoding:'utf8',maxBuffer:1e8});
const once=(a,b)=>{assert.equal(S.split(a).length,2,a.slice(0,80));S=S.replace(a,()=>b);};
const pick=(n,k)=>{const m=M(n).match(new RegExp('\\b'+k+" (?:constant )?text := '((?:[^']|'')*)';"));assert(m,n+' '+k);return m[1].replaceAll("''","'");};
for(const [n,a,b] of [['20261122090000_service_later_live_catalog','a1','b1'],['20261126040000_auto_book_consult_guard','a','b'],['20261216210000_package_offers_pulse','a','b'],['20261223060000_catalog_rebuild_speed','a','b']])once(pick(n,a),pick(n,b));
// the price engine is a table here: a price per service, contract and date span; «blocked» refuses like the real one
once("create function clinic_prices.resolve(a uuid,b numeric,c date,d uuid default null) returns jsonb language sql stable as $f$select jsonb_build_object('price',b)$f$;",
 `create table clinic_prices.t(service uuid,contract uuid,price numeric,coverage numeric,blocked boolean default false,f date,u date);
 create function clinic_prices.resolve(a uuid,b numeric,c date,d uuid default null) returns jsonb language plpgsql stable as $f$declare r record;begin
  select * into r from clinic_prices.t where service=a and contract is not distinct from d and c between f and u order by f desc limit 1;
  if r.blocked then raise exception 'الخدمة مش في اللائحة';end if;return jsonb_strip_nulls(jsonb_build_object('price',coalesce(r.price,b),'coverage',r.coverage,'list',r.f));end $f$;
 create function clinic_prices.package_offer_price(uuid,date) returns numeric language sql stable as $f$select null::numeric$f$;`);
once("select (now() at time zone 'Africa/Cairo')::date","select coalesce(nullif(current_setting('t.today',true),'')::date,date '2026-12-23')");
once('placeholder boolean default false);','placeholder boolean default false,is_home boolean not null default false);');
S=S.replace(/ insert into public\.pricing_services values[\s\S]*$/,'');
const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0'),WS=U(50);
const LINE="if p_action in ('book','order_add','package_sell','quote') then perform clinic_reception.sync_catalog(p_workspace);end if;";
assert.equal(M('20261017130324_reception_canonical_catalog').split(LINE).length,2,'the real command line');
// the command: the real sync line and the real refusals; it answers with what would be charged
const cmd=(name,line)=>`create function ${name}(p_workspace uuid,p_action text,p_payload jsonb) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$declare r jsonb;begin
 perform 1 from clinic_reception.workspaces where id=p_workspace for update;
 ${line}
 if p_action in ('book','order_add') then select to_jsonb(s)-'id' into r from clinic_reception.services s where workspace_id=p_workspace and id=(p_payload->>'service_id')::uuid and active and (pricing_service_id is not null or placeholder);if r is null then raise exception 'الخدمة تغيرت';end if;
 elsif p_action='package_sell' then select (to_jsonb(t)-'id')||jsonb_build_object('lines',(select jsonb_agg(to_jsonb(l)-'template_id' order by l.visit_no,l.service_id) from clinic_reception.template_lines l where l.template_id=t.id)) into r from clinic_reception.package_templates t where t.id=(p_payload->>'template_id')::uuid and t.active;if r is null then raise exception 'راجع الباكج';end if;
 elsif p_action='quote' then select to_jsonb(c)-'id' into r from clinic_reception.entity_contracts c where c.id=(p_payload->>'contract_id')::uuid and c.status='active';if r is null then raise exception 'راجع العقد';end if;end if;
 return r;end $f$;`;
(async()=>{const db=new PGlite(),q=async(s,a)=>(await db.query(s,a)).rows;try{
 await db.exec(S);await db.exec(M('20261223240000_snapshot_read_no_wait'));
 await db.exec(`create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,service_id uuid);create function public.ro_is_sup_user() returns boolean language sql as $f$select false$f$;`);
 await db.exec(`create trigger x after insert or update or delete on public.pricing_supplies for each row execute function clinic_reception.catalog_input_changed();create trigger x after insert or update or delete on clinic_prices.t for each row execute function clinic_reception.catalog_input_changed();`);
 await db.exec(cmd('clinic_reception.command_x',LINE));await db.exec(cmd('public.command_old',LINE.replace("'book',","'book' ,")));
 let seed=7;const rnd=n=>{seed=(seed*1103515245+12345)%2147483648;return Math.floor(seed/65536)%n;};
 const NS=14,NP=4,NC=3,SV=i=>U(1000+i),PK=i=>U(2000+i),CT=i=>U(3000+i),SP=i=>U(4000+i);
 await db.exec(`insert into public.contracting_entities values('${U(90)}','جهة');`);
 for(let i=0;i<3;i++)await db.exec(`insert into public.pricing_supplies values('${SP(i)}','م${i}',true,'${U(21+i)}',1,10,${20+i})`);
 for(let i=0;i<NS;i++)await db.exec(`insert into public.pricing_services values('${SV(i)}','خ${i}',true,true,'S-${i}','قسم',15,${100+10*i},'${JSON.stringify(i%3?[{supply_id:SP(i%3),quantity:'2'}]:[])}',${i%4*5})`);
 for(let i=0;i<NP;i++)await db.exec(`insert into public.pricing_packages values('${PK(i)}','ب${i}',true,true,2,30,'شروط','${JSON.stringify([1,2].map(v=>({service_id:SV(i*3+v),visit_no:v,quantity:'1'})))}',0)`);
 for(let i=0;i<NC;i++)await db.exec(`insert into public.contracting_entity_contracts values('${CT(i)}','${U(90)}','active',array[${[0,1,2,3,4].map(k=>`'${SV(i*4+k)}'`)}]::uuid[],'2026-01-01','${i==1?'2027-01-10':'2027-12-31'}','insurer',80,0,'شروط',0,'C${i}','${U(3)}')`);
 await db.exec(`insert into clinic_reception.services(workspace_id,code,name,placeholder) values('${WS}','LATER','تتحدد عند الحضور',true);insert into clinic_reception.package_templates(workspace_id,code,name,orthodontic) values('${WS}','ORTHO-1','تقويم',true)`);
 const sigs=()=>q("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) d,p.proacl::text a from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname='clinic_reception' order by 1"),d0=await sigs();
 await db.exec(`select clinic_reception.sync_catalog('${WS}')`);
 const res=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW||res.some(r=>r.ok!==true))console.table(res);assert(res.length>=16&&res.every(r=>r.ok===true),'live dry-run file');assert.deepEqual(await sigs(),d0,'nothing kept');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // run one command in a sub-transaction that is always undone; answer = result or refusal, + how many services rows it looked at being priced
 await db.exec(`create function public.try(f text,a text,p jsonb) returns jsonb language plpgsql as $f$declare r jsonb;begin
  begin execute format('select %s($1,$2,$3)',f) into r using '${WS}'::uuid,a,p;raise exception 'undo %',r using errcode='P0099';exception when sqlstate 'P0099' then return jsonb_build_object('ok',r);when others then return jsonb_build_object('no',sqlerrm);end;end $f$;`);
 const T=async()=>q(`with c as (select 'book' a,jsonb_build_object('service_id',id) p from clinic_reception.services union all select 'order_add',jsonb_build_object('service_id',id) from clinic_reception.services where active
   union all select 'package_sell',jsonb_build_object('template_id',id) from clinic_reception.package_templates union all select 'quote',jsonb_build_object('order_id',o.id,'contract_id',e.id) from clinic_reception.entity_contracts e join clinic_reception.orders o on o.service_id=(select s.id from clinic_reception.services s where s.code=e.service_code order by version desc limit 1) where e.id in (select id from clinic_reception.entity_contracts order by status, md5(id::text) limit 12))
   select a,p,public.try('public.command_old',a,p) o,public.try('clinic_reception.command_x',a,p) n from c`);
 let cmp=0,okd=0,no=0;const kinds={};
 for(let round=0;round<Number(process.env.ROUNDS||60);round++){
  const i=rnd(NS),muts=[`update public.pricing_services set base_price=${50+rnd(900)} where id='${SV(i)}'`,`update public.pricing_services set active=not active where id='${SV(i)}'`,`update public.pricing_services set booking_minutes=case when booking_minutes is null then 20 end where id='${SV(i)}'`,
   `update public.pricing_supplies set package_price=${10+rnd(200)} where id='${SP(rnd(3))}'`,`update public.pricing_supplies set active=not active where id='${SP(1)}'`,
   `insert into clinic_prices.t values('${SV(i)}',null,${60+rnd(800)},null,false,'2026-12-20','2027-01-15')`,`insert into clinic_prices.t values('${SV(i)}',null,${60+rnd(800)},null,false,'2027-01-16','2027-12-31')`,
   `insert into clinic_prices.t values('${SV(i)}','${CT(rnd(NC))}',${40+rnd(800)},${rnd(100)},${rnd(5)==0},'2026-12-0${1+rnd(9)}','2027-12-31')`,`delete from clinic_prices.t where blocked or service='${SV(i)}'`,
   `update public.contracting_entity_contracts set booking_coverage=${rnd(100)} where id='${CT(rnd(NC))}'`,`update public.contracting_entity_contracts set status=case when status='active' then 'ended' else 'active' end where id='${CT(rnd(NC))}'`,
   // a change the counter has not shown yet (its commit is still landing): the price must be the live one anyway
   `set session_replication_role=replica;update public.pricing_services set base_price=${50+rnd(900)} where id='${SV(i)}';reset session_replication_role`,`set session_replication_role=replica;insert into clinic_prices.t values('${SV(i)}','${CT(rnd(NC))}',${40+rnd(800)},${rnd(100)},false,'2026-12-10','2027-12-31');reset session_replication_role`,
   `update public.pricing_packages set active=not active where id='${PK(rnd(NP))}'`,`update public.pricing_packages set profit_margin_percent=${rnd(30)} where id='${PK(rnd(NP))}'`,`select clinic_reception.sync_catalog_for_read_before_supervisor('${WS}')`,`select clinic_reception.sync_catalog_for_read_before_supervisor('${WS}')`];
  for(let k=rnd(3);k>=0;k--)await db.exec(muts[rnd(muts.length)]);
  if(rnd(3)==0)await db.exec(`set t.today='${['2026-12-23','2027-01-12','2027-01-16'][rnd(3)]}'`);
  if(rnd(4)==0)await db.exec(`select clinic_reception.sync_catalog_for_read_before_supervisor('${WS}')`);
  await db.exec(`insert into clinic_reception.orders(workspace_id,service_id) select workspace_id,id from clinic_reception.services s where active and pricing_service_id is not null and not exists(select 1 from clinic_reception.orders o where o.service_id=s.id)`);
  for(const r of await T()){assert.deepEqual(r.n,r.o,`round ${round} ${r.a} ${JSON.stringify(r.p)}`);cmp++;if(r.o.ok){okd++;kinds[r.a]=(kinds[r.a]||0)+1;}else no++;}
 }
 assert(okd>500&&no>200&&Object.keys(kinds).length===4,JSON.stringify([okd,no,kinds]));
 // a booking touches its own service only; the next opening's full sync still brings the rest
 await db.exec(`reset t.today;delete from clinic_prices.t;update public.pricing_services set active=true,booking_minutes=15;update public.pricing_supplies set active=true;select clinic_reception.sync_catalog_for_read_before_supervisor('${WS}');select clinic_reception.sync_catalog_for_read_before_supervisor('${WS}')`);
 const price=async i=>(await q(`select price::float p from clinic_reception.services where active and pricing_service_id='${SV(i)}'`))[0]?.p;
 await db.exec(`update public.pricing_services set base_price=700,profit_margin_percent=0,supplies_used='[]' where id in ('${SV(0)}','${SV(3)}')`);const other=await price(3);
 const syn=`select clinic_reception.sync_catalog_for_command('${WS}','book',jsonb_build_object('service_id',(select id from clinic_reception.services where active and pricing_service_id='${SV(0)}')))`;
 await db.exec(syn);assert.equal(await price(0),700);assert.equal(await price(3),other,'another service waits for the full sync');
 await db.exec(`select clinic_reception.sync_catalog_for_read_before_supervisor('${WS}')`);assert.equal(await price(3),700,'the next opening brings it');
 // the placeholder, an unknown id and a manual template change nothing
 const n0=JSON.stringify(await q('select * from clinic_reception.services order by id'));
 await db.exec(`select clinic_reception.sync_catalog_for_command('${WS}','book',jsonb_build_object('service_id',(select id from clinic_reception.services where placeholder)));select clinic_reception.sync_catalog_for_command('${WS}','order_add','{"service_id":"${U(9)}"}');select clinic_reception.sync_catalog_for_command('${WS}','book','{}');select clinic_reception.sync_catalog_for_command('${WS}','package_sell',jsonb_build_object('template_id',(select id from clinic_reception.package_templates where orthodontic)))`);
 assert.equal(JSON.stringify(await q('select * from clinic_reception.services order by id')),n0);assert.equal((await q('select active from clinic_reception.package_templates where orthodontic'))[0].active,true);
 await db.exec(RB);assert.deepEqual(await sigs(),d0,'exact rollback');await assert.rejects(()=>db.exec(RB),/مش متطبق/);await db.exec('rollback');
 console.log(`PASS command one service sync: ${cmp} commands = the old answer (${okd} accepted ${JSON.stringify(kinds)}, ${no} refused); live dry-run file; exact rollback.`);
}catch(e){console.error(e.message,e.where||"",e.detail||"",(e.stack||"").split("\n").filter(x=>x.includes("one-service")).join(" "));process.exitCode=1;}finally{await db.close();}})();
