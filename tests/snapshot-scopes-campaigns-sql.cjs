// ci:fast
// 20261223260000: the reception snapshot reads the doctors' contracts once and runs the campaign rule only on the campaign's departments — same data.
// PGlite on the LIVE bodies (tests/fixtures/reception-speed-round2-live-defs.sql + 20261214970000) and the random data of
// tests/reception-speed-round2-sql.cjs: 160 random workspaces × 3 days, the scopes identical before / after AND equal to the full rule on every
// row; campaigns identical (exclusions, home, category, offers, spaces, null department); far fewer rule calls; the live dry-run file; exact rollback.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),R=f=>fs.readFileSync(f,'utf8');
const N='20261223260000_snapshot_scopes_campaigns_once',MIG=R('supabase/migrations/'+N+'.sql'),RB=R('supabase/rollbacks/'+N+'.rollback.sql'),LIVE=R('tests/snapshot-scopes-campaigns-live-rollback.sql');
const body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];assert.equal(body(LIVE),body(MIG),'live body == migration body');assert.match(LIVE.trim(),/rollback;$/);
const old=R('tests/reception-speed-round2-sql.cjs'),cut=(s,a,b)=>{const i=s.indexOf(a);assert(i>=0,a);return s.slice(i,s.indexOf(b,i)+b.length);};
const H=new Function('R','LIVE','MIG','assert',old.slice(old.indexOf('const NORM ='),old.indexOf('assert.equal(LIVE.slice('))+old.slice(old.indexOf('const U = n'),old.indexOf('(async () => {'))+';return {U,SETUP,scopeData};')(R,'','',assert);
const {U,SETUP,scopeData}=H,NY=R('supabase/migrations/20261219500000_new_year_derm_discount.sql'),SPEED2=R('supabase/migrations/20261214970000_reception_speed_round2.sql');
(async()=>{const db=new PGlite(),q=async(s,a)=>(await db.query(s,a)).rows;
try{
 await db.exec(SETUP);await db.exec('set check_function_bodies=off;\n'+R('tests/fixtures/reception-speed-round2-live-defs.sql'));
 const SW=Array.from({length:160},(_,i)=>U(20000+i));for(const w of SW)await db.exec(scopeData(w));
 // as on live: one active version per code
 await db.exec('update clinic_reception.services s set active=false where active and exists(select 1 from clinic_reception.services x where x.workspace_id=s.workspace_id and x.code=s.code and x.active and x.version>s.version)');
 await db.exec(SPEED2);
 await db.exec(`alter table clinic_reception.services add column is_home boolean default false,add column pricing_service_id uuid,add column offer boolean default false;create table public.pricing_services(id uuid primary key,category text);
  create table clinic_reception.desk_discount_campaigns(code text primary key,discount_kind text,label_ar text,workspace text,branch_id uuid,valid_from date,valid_to date,max_percent numeric,presets int[] default '{}',may_replace_offer boolean,department_names text[] default '{}',excluded_specialty_patterns text[] default '{}');
  create function clinic_reception.desk_campaign_branch_ok(a uuid,b uuid) returns boolean language sql stable as $$select true$$;create function clinic_reception.service_is_offer(p uuid) returns boolean language sql stable as $$select offer from clinic_reception.services where id=p$$;
  create function clinic_reception.desk_campaign_base_price(p uuid,d date) returns numeric language sql stable as $$select 7.5$$;create sequence public.t_camp;create sequence public.t_scope;
  ${cut(NY,'create function clinic_reception.desk_campaign_service_out(','\nend $$;').replace('\nbegin\n','\nbegin perform nextval(\'public.t_camp\');\n').replace(' stable ',' volatile ')}
  ${cut(NY,'create function clinic_reception.desk_campaigns_for(','\nend $$;')}
  insert into public.pricing_services values('${U(9001)}','جراحة تجميل'),('${U(9002)}','ليزر');
  update clinic_reception.services set is_home=(ctid::text like '%3)'),offer=(ctid::text like '%2)'),pricing_service_id=case when ctid::text like '%5)' then '${U(9001)}'::uuid when ctid::text like '%6)' then '${U(9002)}'::uuid end;
  update clinic_reception.services set department=' '||department||' ' where ctid::text like '%7)';update clinic_reception.services set department=null where ctid::text like '%8)';
  insert into clinic_reception.desk_discount_campaigns values('a','offer','عرض أ','sono',null,'2026-12-01','2027-01-15',50,'{25,50}',true,'{جلدية,ليزر}','{%جراح%,%غيار%}'),('b','offer','عرض ب','sono',null,'2026-12-05','2027-01-15',50,'{}',true,'{}','{}'),('c','new_year','ج','sono',null,'2026-12-10','2026-12-20',50,'{}',false,'{أسنان}','{}');
  create table clinic_reception.appointments(workspace_id uuid);alter table public.admins add column active boolean default true,add column user_id uuid default gen_random_uuid();create table clinic_reception.members(workspace_id uuid,admin_id uuid);
  create function clinic_reception.sync_catalog_for_read(p_workspace uuid) returns void language plpgsql security definer set search_path=pg_catalog,public as $$begin raise exception 'the dry-run must not sync';end $$;
  create function public.clinic_reception_snapshot(w uuid,a date,b date) returns jsonb language plpgsql as $$declare r jsonb;begin perform clinic_reception.sync_catalog_for_read(w);r:=clinic_reception.snapshot_before_closures(w,a,b)||jsonb_build_object('campaigns',clinic_reception.desk_campaigns_for(w,a),'shuffled',(select jsonb_agg(x order by random()) from generate_series(1,200) x));
   -- as on live, a later layer adds codes on purpose (20261121170000)
   return r||jsonb_build_object('provider_service_scopes',(r->'provider_service_scopes')||coalesce((select jsonb_object_agg(p.id,coalesce(r->'provider_service_scopes'->(p.id::text),'[]')||'["EXTRA"]') from clinic_reception.providers p where p.workspace_id=w),'{}'));end $$;
  insert into public.admins(id,role,name) values('${U(1)}','reception','x'),('${U(2)}','super_admin','y');insert into clinic_reception.members select id,'${U(1)}' from clinic_reception.workspaces;
  revoke all on function clinic_reception.desk_campaigns_for(uuid,date),clinic_reception.snapshot_before_closures(uuid,date,date) from public;`);
 const days=['2026-12-14','2026-12-25','2025-06-01'],scopes=async()=>JSON.stringify(await q(`select w.id,d,clinic_reception.snapshot_before_closures(w.id,d::date,d::date)->'provider_service_scopes' s from clinic_reception.workspaces w,unnest($1::text[]) d where w.mode='live' order by 1,2`,[days]));
 const truth=async()=>JSON.stringify(await q(`select w.id,d,coalesce((select jsonb_object_agg(provider_id,c) from (select s.provider_id,jsonb_agg(s.service_code order by s.service_code) c from clinic_reception.provider_service_scopes s join clinic_reception.providers p on p.id=s.provider_id and p.workspace_id=w.id where clinic_reception.has_provider_service_scope(s.provider_id,s.service_code,d::date) group by 1) z),'{}') s from clinic_reception.workspaces w,unnest($1::text[]) d where w.mode='live' order by 1,2`,[days]));
 const camps=async()=>JSON.stringify(await q("select w.id,d,clinic_reception.desk_campaigns_for(w.id,d::date)::text s from clinic_reception.workspaces w,unnest(array['2026-12-01','2026-12-12','2026-12-25','2027-02-01']) d order by 1,2"));
 const n=async()=>+(await q("select nextval('public.t_camp') x"))[0].x,sig=async()=>q("select p.oid::regprocedure::text f,md5(pg_get_functiondef(p.oid)) d,p.proacl::text a from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('clinic_reception','public') order by 1");
 const s0=await scopes(),t0=await truth(),d0=await sig();let a=await n();const c0=await camps(),k0=await n()-a;assert.equal(s0,t0,'the live query = the full rule');
 const allowed=(s0.match(/"C\d+"/g)||[]).length;assert(allowed>2000,'enough data: '+allowed);
 // the live file runs on the busiest workspace: one where only the contract allows some rows today
 await db.exec(`insert into clinic_reception.appointments select p.workspace_id from clinic_reception.provider_service_scopes sc join clinic_reception.providers p on p.id=sc.provider_id and p.active and p.doctor_key is not null join clinic_reception.workspaces w on w.id=p.workspace_id and w.mode='live'
  join lateral (select * from clinic_reception.services s where s.workspace_id=p.workspace_id and s.code=sc.service_code order by s.active desc,s.version desc limit 1) v on v.department<>p.department and p.department<>'التمريض' and not exists(select 1 from clinic_reception.services ph where ph.workspace_id=p.workspace_id and ph.placeholder and ph.code=sc.service_code) and not clinic_reception.is_basic_service(v.department,v.name)
  where clinic_reception.has_provider_service_scope_contract(p.id,sc.service_code,clinic_reception.today()) and not v.department=any(clinic_reception.provider_restricted_departments(p.id)) and not exists(select 1 from clinic_reception.provider_departments pd where pd.provider_id=p.id and pd.department=v.department)`);
 assert((await q('select count(*)::int n from clinic_reception.appointments'))[0].n>0);
 const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW||rows.some(r=>!r.ok))console.table(rows);assert.equal(rows.length,9);assert(rows.every(r=>r.ok===true));assert.equal(rows.find(r=>/^01b/.test(r.chk)).detail,'shuffled');
 // the checks still bite: a wrong contract rule is caught by 02 and 02b with the part of the rule, a lost campaign department by 03
 for(const [x,y,bad] of [["having count(*)=1)","having count(*)>=1 and false)",['02 ','02b']],["and btrim(coalesce(s.department, '')) = any(c.department_names)\n","and s.department = 'none'\n",['03 ']]]){assert.equal(LIVE.split(x).length,2);
  const m=(await db.exec(LIVE.replace(x,()=>y))).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(m);for(const k of bad)assert.equal(m.find(r=>r.chk.startsWith(k)).ok,false,k);if(bad.length===2)assert.match(m.find(r=>r.chk.startsWith('02b')).detail,/missing \{"contract/);}assert.deepEqual(await sig(),d0,'nothing kept');
 await db.exec(MIG);assert.equal(await scopes(),s0,'scopes identical');a=await n();assert.equal(await camps(),c0,'campaigns identical');const k1=await n()-a;assert(k1<k0/2,k0+' → '+k1+' campaign rule calls');
 const d1=await sig();for(const r of d1){const b=d0.find(x=>x.f===r.f);if(b)assert.equal(r.a,b.a,r.f+' grants kept');}
 await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');await db.exec(RB);assert.deepEqual(await sig(),d0,'exact rollback');
 console.log('PASS snapshot scopes + campaigns SQL: '+SW.length+' random workspaces × 3 days, '+allowed+' allowed scopes identical and equal to the full rule; campaigns identical, rule calls '+k0+' → '+k1+'; live dry-run file; exact rollback.');
}catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();
