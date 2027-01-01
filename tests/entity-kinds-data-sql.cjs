// ci:fast
// scripts/data/2026-12-22-entity-kinds.sql (the approved move plan) on a stand-in of the 43 live records: every entity gets its kind, the two
// duplicates are merged and hidden, percents come from the entity's own contract, AMIS 50 / 30, the 9 new ones; as written it keeps NOTHING;
// a missing or an already existing name stops the whole script; a second run is refused.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{prereq,wall,mig}=require('./helpers/entity-kinds-db.cjs');
const SQL=fs.readFileSync('scripts/data/2026-12-22-entity-kinds.sql','utf8');
assert.match(SQL.trim(),/\nrollback;[^\n]*$/,'ships as a dry run');assert.equal((SQL.match(/^commit;/gm)||[]).length,0);
assert.doesNotMatch(SQL,/\bdelete\s+from\b|\btruncate\b/i,'nothing is deleted');
const MIG=mig('20261222100000_entity_kinds'),BODY=MIG.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],DRY=fs.readFileSync('tests/entity-kinds-data-live-rollback.sql','utf8'),LT=fs.readFileSync('tests/entity-kinds-live-rollback.sql','utf8');
const part=(t,n)=>t.split('-- >>> '+n+' >>>\n')[1].split('\n-- <<< '+n+' <<<')[0];
assert.equal(part(LT,'body'),BODY,'live dry-run body == migration body');assert.equal(part(DRY,'body'),BODY,'data dry-run body == migration body');
assert.equal(part(DRY,'data'),SQL.split("\nset local statement_timeout = '20s';\n")[1].split('\nrollback;')[0],'data dry-run == the data script');
for(const t of [LT,DRY]){assert.match(t.trim(),/\nrollback;$/);assert.doesNotMatch(t,/cron\.job|masa/i);assert.equal((t.match(/^commit;/gm)||[]).length,0);}
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','booking_discount','discount_vezeeta_family','booking_discount_everywhere']);
try{
 const w=await rpc('clinic_reception_bootstrap');const LAB=(await rpc('clinic_reception_command',{p_workspace:w,p_action:'service',p_payload:{code:'LAB',name:'تحليل تجريبي',department:'المعمل',price:100,minutes:15,bom:[]},p_token:require('crypto').randomUUID()})).id;
 await db.exec('reset role;alter table admins add column if not exists name text');await prereq(db,{LAB});await wall(db);await db.exec('reset role');
 await db.exec(`create table if not exists public.contracting_entity_contacts(id uuid primary key default gen_random_uuid(),entity_id uuid not null references public.contracting_entities(id),full_name text,is_primary boolean not null default false);
  create unique index if not exists one_primary on public.contracting_entity_contacts(entity_id) where is_primary;create unique index ent_name on public.contracting_entities(lower(name));`);
 // name → [contract status, percent, cash-back]
 const live={'شركة ميد نت':['active',0],'صحة وان':['active',0],'مصر لتأمينات الحياة':['active',0],'مصر هيلث كير':['active',0],'ميد شور':['active',0],'عناية Enaya':['negotiating',0],'لميتلس كير':['negotiating',0],'ميد رايت MedRight':['negotiating',0],'ميد مارك MedMark TPA':['negotiating',0],'ميدي كونسلت':['negotiating',0],
  'مشروع علاج نقابة الأطباء':['active',0],'نقابة الصحفيين':['negotiating',0],'نقابة المهندسين':['active',0],'نقابة التجاريين (AMIS)':['negotiating',0],'selektiv':['negotiating',0],'ميد كارد':['negotiating',0,10],'المركز العربي':['active',30,10],'جهة تجربة':['suspended',15],
  '2learn academy':['active',30,10],'بايونيرز':['negotiating',30,10],'دار الارقم':['active',40,20],'دار الارقم فرع ٢':['active',40,20],'Funny bunny':['negotiating',30,10],'Green beans':null,'جرين بيز':['active',30,10],'Koky loly':['active',30,10],'Little hands':['active',30,10],'Map':['active',30,20],'Miss mamy':['active',40,20],'Miss mamy 3':['active',40,20],'Miss mamy سونو':['active',40,20],'Rose wood':['active',30,10],
  "Tot's and dot's":['active',40,20],"Tot's and dot's فرع ٢":['active',40,20],'بيبي':['active',40,20],'بيبي أينشتاين':['active',40,20],'بيبي اينشتاين':['active',40,20],'جولدن بلس':['negotiating',0],'جولدن كيدز':['active',30,10],'دارك':['active',30,10],'سباتس':['negotiating',0],'سوبر كيدز':['active',30,10],'ليتيل بيرد':['active',30,10]};
 assert.equal(Object.keys(live).length,43);
 for(const [n,c] of Object.entries(live)){const e=(await db.query("insert into public.contracting_entities(name,entity_type,category) values($1,'other','cash') returning id",[n])).rows[0].id;
  if(c)await db.query("insert into public.contracting_entity_contracts(entity_id,status,start_date,discount_percent,cashback_percent) values($1,$2,'2026-09-01',$3,$4)",[e,c[0],c[1],c[2]||0]);
  await db.query('insert into public.contracting_entity_contacts(entity_id,full_name,is_primary) values($1,$2,true)',[e,'مسؤول تجربة']);}
 const run=async sql=>{const r=await db.exec(sql);return r.map(x=>x.rows).filter(x=>x.length).pop();};
 const count=async()=>(await db.query('select count(*)::int n,count(entity_kind)::int k from public.contracting_entities')).rows[0];
 // before the migration is applied: body + data in one transaction
 const dry=await run(DRY);assert.equal(dry[dry.length-1].step,'999 all checks',JSON.stringify(dry[dry.length-1]));
 // the live test of the feature itself, on the stand-in
 await db.exec(`create schema if not exists auth;create table if not exists auth.users(id uuid primary key);alter table auth.users add column if not exists aud text,add column if not exists role text,add column if not exists email text,add column if not exists created_at timestamptz,add column if not exists updated_at timestamptz;
  alter table admins add column if not exists user_id uuid,add column if not exists email text;alter table admins alter column id set default gen_random_uuid();
  insert into clinic_reception.settings(id) values(true) on conflict do nothing;update clinic_reception.settings set live_enabled=true,cutover_at=now() where id;update clinic_reception.workspaces set mode='live' where id='${w}';`);
 for(const [c,n] of [['KSF','كشف تجريبي'],['SES','جلسة تجريبية']])await db.query("insert into clinic_reception.services(workspace_id,code,name,department,price,minutes,active) values($1,$2,$3,'الجلدية والتجميل',500,15,true)",[w,c,n]);
 const lt=await run(LT);if(process.env.SHOW)console.table(lt.map(x=>({chk:x.chk.slice(0,70),ok:x.ok,d:x.detail})));assert.equal(lt[lt.length-1].ok,true,JSON.stringify(lt.filter(x=>x.ok!==true),null,1));
 await db.exec(MIG);await db.exec('reset role');
 const out=await run(SQL);
 const last=out[out.length-1];assert.equal(last.step,'999 all checks',JSON.stringify(last));assert.ok(!/false|null/.test(last.result),last.result);
 const line=n=>out.find(r=>r.step==='نوع'&&r.entity===n).result;
 assert.match(line('Miss mamy'),/40٪ · شغال/);assert.match(line('Funny bunny'),/30٪ · مستني اعتماد/);assert.match(line('جولدن بلس'),/من غير نسبة/);assert.match(line('ميد كارد'),/25٪ · شغال/);assert.match(line('selektiv'),/20٪ · شغال/);
 assert.match(line('Green beans'),/30٪ · شغال/,'the merged contract gives the percent');
 assert.ok(out.some(r=>r.step==='دمج'&&/contacts.*فضل على السجل المخفي 1/.test(r.result)),'a second primary contact stays on the hidden record');
 assert.equal(out.filter(r=>r.step==='مش في الخطة').length,0);for(const n of ['لميتلس كير','نقابة التجاريين (AMIS)'])assert.ok(out.some(r=>r.step==='عقد مش شغال'&&r.entity===n),n);
 assert.deepEqual(await count(),{n:43,k:0},'as written it keeps nothing');
 // a wrong name stops everything
 await db.exec("update public.contracting_entities set name='اسم تاني' where name='دارك'");await assert.rejects(()=>db.exec(SQL),/أسماء مش موجودة أو متكررة: دارك/);await db.exec('rollback');await db.exec("update public.contracting_entities set name='دارك' where name='اسم تاني'");
 await db.exec("insert into public.contracting_entities(name,entity_type,category) values('النادي الاهلي','other','cash')");await assert.rejects(()=>db.exec(SQL),/جهات جديدة موجودة بالفعل: النادي الأهلي/);await db.exec("rollback;delete from public.contracting_entities where name='النادي الاهلي'");
 // the committed version
 const LIVE=SQL.trim().replace(/\nrollback;[^\n]*$/,'\ncommit;');await run(LIVE);assert.deepEqual(await count(),{n:52,k:52});
 const t=(await db.query("select t.scope,t.percent::float p,t.status from clinic_reception.entity_discount_terms t join public.contracting_entities e on e.id=t.entity_id where e.name like '%AMIS%' order by 1")).rows;
 assert.deepEqual(t,[{scope:'consultation',p:50,status:'active'},{scope:'other',p:30,status:'active'}]);
 const m=(await db.query("select d.name dup,k.name keep,k.entity_aliases a,(select count(*)::int from public.contracting_entity_contracts c where c.entity_id=k.id) n from public.contracting_entities d join public.contracting_entities k on k.id=d.merged_into order by 2")).rows;
 assert.deepEqual(m,[{dup:'جرين بيز',keep:'Green beans',a:['جرين بيز'],n:1},{dup:'بيبي اينشتاين',keep:'بيبي أينشتاين',a:['بيبي اينشتاين'],n:2}]);
 assert.equal((await db.query('select count(*)::int n from public.contracting_entities_overview_categories()')).rows[0].n,50,'«الجهات»: merged duplicates are not listed');
 await assert.rejects(()=>db.exec(LIVE),/السكريبت ده بيتشغل مرة واحدة/);await db.exec('rollback');
 console.log('PASS entity kinds data: dry run keeps nothing, 43 records → 41 entities + 9 new, merges, percents, wrong names refused, runs once; both live dry-runs pass on the stand-in');
}finally{await db.close();}
})().catch(e=>{console.error(e);process.exit(1);});
