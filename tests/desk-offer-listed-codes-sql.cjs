// ci:fast
// 20261222130000: a service listed BY CODE in an offer is not dropped by the offer's name patterns (owner 2026-12-19 «والخلع الجراحي يدخل في العرض»).
// PGlite on the REAL functions of 20261220130000 (desk_offer_service_out / desk_offer_percent) + 20261219500000 (desk_campaign_branch_ok) over a small
// schema: the live dry-run file itself, the migration, its guards, the exact rollback. The booking path is covered in tests/desk-offers-sql.cjs.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const rd=f=>fs.readFileSync(path.join(__dirname,'..',f),'utf8'),N='20261222130000_desk_offer_listed_codes';
const MIG=rd('supabase/migrations/'+N+'.sql'),RB=rd('supabase/rollbacks/'+N+'.rollback.sql'),LIVE=rd('tests/desk-offer-listed-codes-live-rollback.sql');
const body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
assert.equal(body(LIVE),body(MIG),'live dry-run body == migration body');assert.match(LIVE.trim(),/rollback;$/);assert.doesNotMatch(LIVE,/^\s*commit;/mi);
assert.match(MIG,/set local lock_timeout = '3s'/);assert.match(MIG,/set local statement_timeout = '20s'/);
const fn=(file,name)=>{const s=rd('supabase/migrations/'+file),i=s.indexOf('create function clinic_reception.'+name+'(');assert(i>=0,name);const j=s.indexOf('\n$$;',i),k=s.indexOf('\nend $$;',i);
 return j>=0&&(k<0||j<k)?s.slice(i,j+4):s.slice(i,k+8);};
const OFF='20261220130000_desk_offers.sql',NY='20261219500000_new_year_derm_discount.sql',BR='00000000-0000-4000-8000-000000000002',SIG='clinic_reception.desk_offer_service_out(text,uuid,uuid)';
(async()=>{const db=new PGlite(),q=async(s,a)=>(await db.query(s,a)).rows;
try{
 await db.exec(`create role anon;create role authenticated;create schema clinic_reception;create table public.pricing_services(id uuid primary key,category text);
  create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text,branch_id uuid);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,code text,name text,department text,active boolean default true,is_home boolean default false,pricing_service_id uuid);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),opened_at timestamptz);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,status text,discount numeric default 0,discount_campaign text);
  create table clinic_reception.desk_discount_campaigns(code text primary key,discount_kind text,branch_id uuid,department_names text[] default '{}',excluded_specialty_patterns text[] default '{}',
   scope_service_codes text[] default '{}',scope_providers uuid[] default '{}',excluded_service_codes text[] default '{}',offer_percent numeric,dept_percents jsonb default '{}');`);
 for(const [f,n] of [[NY,'desk_campaign_branch_ok'],[OFF,'desk_offer_service_out'],[OFF,'desk_offer_percent']])await db.exec(fn(f,n));
 await db.exec('revoke all on function '+SIG+' from public,anon,authenticated');
 const ws=(await q("insert into clinic_reception.workspaces(mode,branch_id) values('live',$1) returning id",[BR]))[0].id,DOC='d0000000-0000-4000-8000-000000000001',S={};
 for(const [c,n,d,h] of [['0000104','خلع جراحي (سنة أو ضرس)','الاسنان'],['0000110','خلع جراحي ضرس عقل مدفون','الاسنان'],['0000575','CSF Report','التحاليل'],['0000001','حشو عصب','الاسنان'],
  ['DERM1','جراحة إزالة شامة','جلديه وتجميل'],['DERM2','تقشير','جلديه وتجميل'],['HOME','خلع جراحي منزلي','الاسنان',true],['EXC','جراحة لثة','الاسنان'],['DOC1','استشارة جراحة','العظام']])
  S[c]=(await q('insert into clinic_reception.services(workspace_id,code,name,department,is_home) values($1,$2,$3,$4,$5) returning id',[ws,c,n,d,!!h]))[0].id;
 const pats=['%جراح%','%report%'];
 const camp=(code,kind,o)=>q('insert into clinic_reception.desk_discount_campaigns(code,discount_kind,branch_id,department_names,excluded_specialty_patterns,scope_service_codes,scope_providers,excluded_service_codes,offer_percent,dept_percents) values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)',
  [code,kind,BR,o.deps||[],o.pats||pats,o.codes||[],o.provs||[],o.exc||[],o.pct||50,JSON.stringify(o.dp||{})]);
 await camp('new_year_2027_list','offer',{codes:['0000104','0000110','0000575','0000001','HOME','EXC'],exc:['EXC'],dp:{'الاسنان':25}});
 await camp('new_year_2027','offer',{deps:['جلديه وتجميل']});await camp('doc_offer','offer',{provs:[DOC]});await camp('wf','package_price',{pats:[]});
 for(const [day,c] of [['2026-12-20T10:00Z',null],['2026-12-21T10:00Z','new_year_2027_list'],['2026-12-10T10:00Z',null]]){const v=(await q('insert into clinic_reception.visits(opened_at) values($1) returning id',[day]))[0].id;
  await q("insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,discount_campaign) values($1,$2,$3,'completed',$4)",[ws,v,S['0000104'],c]);}
 const def=async()=>(await q('select md5(pg_get_functiondef(oid)) d,proacl::text a from pg_proc where oid=$1::regprocedure',[SIG]))[0];
 const out=async(c,s,p=null)=>(await q('select clinic_reception.desk_offer_service_out($1,$2,$3) x',[c,S[s],p]))[0].x;
 const d0=await def();assert.equal(await out('new_year_2027_list','0000104'),'excluded:%جراح%','the bug');
 // the live dry-run file: every check true, nothing kept
 const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;
 if(rows.some(r=>r.ok!==true))console.log(rows);assert.equal(rows.length,8);assert(rows.every(r=>r.ok===true),'every live check true');
 assert.match(rows[6].detail,/visits 2 · lines 2 · visits without this offer 1 \(of them with another discount 0\)/);
 assert.deepEqual(await def(),d0,'the live file keeps nothing');assert.equal((await q("select to_regclass('clinic_reception.offer_listed_codes_saved') x"))[0].x,null);
 // the migration
 await db.exec(MIG);
 for(const c of ['0000104','0000110','0000575','0000001'])assert.equal(await out('new_year_2027_list',c),null,c+' in');
 assert.equal(await out('new_year_2027_list','HOME'),'excluded:is_home');assert.equal(await out('new_year_2027_list','EXC'),'excluded:service');assert.equal(await out('new_year_2027_list','DERM2'),'scope');
 assert.equal(await out('new_year_2027','DERM1'),'excluded:%جراح%','in by department only → still filtered');assert.equal(await out('new_year_2027','DERM2'),null);
 assert.equal(await out('doc_offer','DOC1',DOC),'excluded:%جراح%','in by doctor only → still filtered');assert.equal(await out('doc_offer','DOC1'),'scope');
 assert.equal((await def()).a,d0.a,'grants kept');
 assert.equal((await q("select relrowsecurity r from pg_class where oid='clinic_reception.offer_listed_codes_saved'::regclass"))[0].r,true);
 await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await db.exec(RB);assert.deepEqual(await def(),d0,'exact rollback');await assert.rejects(()=>db.exec(RB),/مش متطبق/);await db.exec('rollback');
 // a body that is not the expected one → nothing applied
 await db.exec(fn(OFF,'desk_offer_service_out').replace('create function','create or replace function').replace("return 'no_service'","return 'no_svc'"));const dx=await def();
 await assert.rejects(()=>db.exec(MIG),/اتغيّرت عن النسخة المتوقعة/);await db.exec('rollback');assert.deepEqual(await def(),dx);
 console.log('PASS desk offer listed codes SQL: a listed code beats the name patterns; is_home / excluded codes win; department-only and doctor-only services still filtered; live dry-run file; md5 guards; exact rollback.');
}catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();
