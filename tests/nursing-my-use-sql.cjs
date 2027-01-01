// ci:fast
// 20261229840000 «استهلاكي اليوم وأمس» (public.nursing_my_use) on PGlite, over the live reception chain that tests/supplies-performer-vitals-sql.cjs builds.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const SRC = fs.readFileSync(path.join(__dirname, 'supplies-performer-vitals-sql.cjs'), 'utf8'), MARK = '// A) gate + scope';
assert(SRC.includes(MARK) && SRC.includes('async function bodyFn(){'), 'supplies-performer-vitals-sql.cjs markers moved; update this test');
const scenario = `
const R=f=>require('fs').readFileSync(f,'utf8'),V='20261227190000_head_nurse_stores',up=R('supabase/migrations/'+V+'.sql'),M='20261229840000_nursing_my_use',up2=R('supabase/migrations/'+M+'.sql'),down2=R('supabase/rollbacks/'+M+'.rollback.sql'),live_=R('tests/nursing-my-use-live-rollback.sql');
const cut=(s,m)=>s.split('-- >>> '+m+' >>>\\n')[1].split('-- <<< '+m+' <<<')[0];
assert.equal(cut(live_,'body'),cut(up2,'body'),'the live test holds the migration body');assert.equal(cut(live_,'rollback'),cut(down2,'rollback'),'and the rollback body');
await db.exec('reset role;'+R('supabase/migrations/20261214120000_dental_open_pack.sql'));await as(1);
// what this chain does not have yet; the text of the live files where it is short
await db.exec(\`reset role;
 alter table clinic_reception.orders add column if not exists performed_by uuid references public.admins(id);
 alter table clinic_reception.services add column if not exists nursing boolean not null default false;
 alter table clinic_reception.workspaces add column if not exists branch_id uuid;
 alter table public.inventory_items add column if not exists pricing_kind text not null default 'supply';
 create or replace function public.branch_read_ids() returns uuid[] language sql stable as $f$ select nullif(current_setting('t.branch', true), '')::uuid[] $f$;\`);
if(!(await q("select to_regclass('clinic_reception.patient_supplies') t"))[0].t){const f=R('supabase/migrations/20261017194115_inventory_patient_supply.sql'),i=f.indexOf('create table clinic_reception.patient_supplies');await db.exec('reset role;'+f.slice(i,f.indexOf('\\n);',i)+3));}
if(!(await q("select to_regclass('clinic_reception.visit_usage') t"))[0].t){const f=R('supabase/migrations/20261122270000_inventory_supplies_flow.sql');await db.exec('reset role;'+f.slice(f.indexOf('create table clinic_reception.visit_usage('),f.indexOf('create function public.clinic_reception_visit_usage(')));}
if(!(await q("select to_regprocedure('clinic_reception.is_consultation(uuid)') t"))[0].t){const f=R('supabase/migrations/20261127210000_consult_no_approval.sql');await db.exec('reset role;'+f.slice(f.indexOf('create function clinic_reception.is_consultation'),f.indexOf('create function clinic_reception.payer_contract_check(')));}
await as(1);
const snap_=async()=>(await q("select p.oid::regprocedure::text s, md5(pg_get_functiondef(p.oid)) h, p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_reception','clinic_finance') and p.prokind='f' order by 1"));
await assert.rejects(()=>db.exec('reset role;'+up2),/head_nurse_stores/,'needs the head nurse file first');await db.exec('rollback');
await db.exec('reset role;'+up);await as(1);const before=await snap_();
await db.exec('reset role;'+up2);await assert.rejects(()=>db.exec('reset role;'+up2),/من قبل/,'twice is refused');await db.exec('rollback');await as(1);
const S=async n=>{await as(n);try{return await call('nursing_my_use',[]);}finally{await as(1);}};

await assert.rejects(async()=>{await q('update public.admins set active=false where id=$1',[id(52)]);await S(52);},/للتمريض/,'a stopped account');await q('update public.admins set active=true where id=$1',[id(52)]);
// ---------- recorded or not: each way
const plain=(await cmd(live,'service',{code:'SCALE',name:'تنظيف جير',department:'الاسنان',price:200,minutes:20})).id;
const consult=(await cmd(live,'service',{code:'DCONS',name:'كشف أسنان',department:'الاسنان',price:100,minutes:20})).id;
for(const c of ['SCALE','DCONS']){const g=(await cmd(live,'agreement',{provider_id:dentist,service_code:c,rate:0,from:date,to:'2030-01-01',reference:'A-'+c})).id;await as(3);await cmd(live,'agreement_review',{id:g,approve:true});await as(1);}
const run=async(svc,p)=>{const v=await visit(dentist,svc);await P(51,'execute',{order_id:v.o,location_id:DENT,...p});return v;};
const listed=await run(dsvc,{materials:[{item_id:GLV,quantity:2},{item_id:ANS,quantity:1}]});
const none=await run(plain,{no_materials:true,material_note:'مفيش مستلزمات'});
const added=await run(plain,{materials:[{item_id:CTN,quantity:1}],patient_agreed:true});
const miss1=await run(plain,{materials:[]}),miss2=await run(plain,{materials:[]}),usage=await run(plain,{materials:[]}),cons=await run(consult,{materials:[]});
await q("insert into clinic_reception.visit_usage(workspace_id,visit_id,order_id,service_day,status,created_by) values($1,$2,$3,current_date,'none',$4)",[live,usage.v,usage.o,id(51)]);

const v=await S(51);assert.equal(v.days.length,2);assert.equal(v.days[0].day,v.today);
assert.deepEqual([v.days[0].services,v.days[0].missing.map(x=>x.service)],[6,['تنظيف جير','تنظيف جير']],'her services, and the two without supplies');
assert.deepEqual(v.days[0].items.map(x=>[x.item,Number(x.used),Number(x.wasted)]),[['جلافز',2,0],['قطن',1,0],['كارتريدج بنج',1,0]].sort((a,b)=>a[0]<b[0]?-1:1));assert.equal(v.days[1].services,0);
const other=await S(52);assert.deepEqual([other.days[0].services,other.days[0].moves.length,other.days[0].missing.length],[0,0,0],'another nurse sees none of it');
const keys=new Set();(function walk(o){if(Array.isArray(o))o.forEach(walk);else if(o&&typeof o==='object')for(const k in o){keys.add(k);walk(o[k]);}})(v);
assert.deepEqual([...keys].sort(),['at','day','days','file_no','item','items','kind','missing','moves','quantity','service','services','store','today','unit','used','wasted'],'exactly these keys: no price, no patient name');
await db.exec('reset role;'+down2);await as(1);assert.deepEqual(await snap_(),before,'the way back restores every function and grant');
// the live dry-run file itself, on this copy (sign-in as on the server: request.jwt.claim.sub)
await db.exec(\`reset role;alter table public.admins add column if not exists user_id uuid;alter table public.admins add column if not exists email text;
 create or replace function public.my_admin_id() returns uuid language sql stable security definer as $f$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid and active $f$;
 create or replace function public.default_branch_id() returns uuid language sql stable as $f$ select branch_id from public.inventory_locations where branch_id is not null order by id limit 1 $f$;
 update clinic_reception.workspaces set branch_id = public.default_branch_id() where mode = 'live';\`);
{const out=(await db.exec(live_)).flatMap(r=>r.rows||[]).filter(r=>r.check);if(process.env.SHOW)console.table(out);assert(out.length>=13);assert.deepEqual(out.filter(r=>!r.ok),[],'every row of the live dry-run passes here');}
assert.equal((await db.query("select count(*)::int n from public.inventory_items where name like '%rollback%'")).rows[0].n,0,'the live dry-run leaves nothing');
await db.close();console.log('PASS nursing_my_use: own rows only, today and yesterday in Cairo time, returns taken off, services without supplies, roles, no money, read only, twice, the way back');
}`;
const fnHead = SRC.slice(SRC.indexOf('async function bodyFn(){'), SRC.indexOf(MARK)), src = fnHead + scenario;
const body = '{' + src.slice(src.indexOf('{') + 1, src.lastIndexOf('}')) + '}})().catch(e=>{console.error(e);process.exit(1);});';
const da = fs.readFileSync(path.join(__dirname, 'doctor-assistant-nursing-sql.cjs'), 'utf8'), runner = da.slice(da.indexOf('const file=path.join')).replace(/doctor-assistant-run-/g, 'nursing-my-use-run-');
const setupSrc = SRC.slice(0, SRC.indexOf('/* eslint-disable no-undef */'));
const setup = new Function('require', '__dirname', 'fs', 'path', 'assert', setupSrc.replace("const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');", '') + ';return setup;')(require, __dirname, fs, path, assert);
const file = path.join(require('os').tmpdir(), 'nursing-my-use-' + process.pid + '.cjs');
fs.writeFileSync(file, setup.replace(/__dirname/g, JSON.stringify(__dirname)) + 'const body=' + JSON.stringify(body) + ';\n' + runner);
try { require(file); } finally { setTimeout(() => { try { fs.unlinkSync(file); } catch (_) { /* gone already */ } }, 0); }
