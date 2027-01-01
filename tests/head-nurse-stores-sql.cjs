// ci:fast
// 20261227190000 «حركة المخازن»، «الهالك»، «صلاحية الأدوية» (public.nursing_stores) on PGlite, over the LIVE reception chain that tests/supplies-performer-vitals-sql.cjs builds
// (real orders, stock, stores and people; invented names), with the open pack file on top. Covers: who may read and who is refused (a plain nurse too), no price / cost key anywhere,
// recorded / not recorded for every way of recording, consultations out, sections, Cairo day edges, two batches = one move, transfers and returns not counted as issued,
// waste with its reason, expiry edges at 3 months, no expiry date, no lot at all, the central store, another branch, bad periods, nothing written, the exact rollback.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const SRC = fs.readFileSync(path.join(__dirname, 'supplies-performer-vitals-sql.cjs'), 'utf8'), MARK = '// A) gate + scope';
assert(SRC.includes(MARK) && SRC.includes('async function bodyFn(){'), 'supplies-performer-vitals-sql.cjs markers moved; update this test');
const scenario = `
const R=f=>require('fs').readFileSync(f,'utf8'),V='20261227190000_head_nurse_stores',up=R('supabase/migrations/'+V+'.sql'),down=R('supabase/rollbacks/'+V+'.rollback.sql'),live_=R('tests/head-nurse-stores-live-rollback.sql');
const cut=(s,m)=>s.split('-- >>> '+m+' >>>\\n')[1].split('-- <<< '+m+' <<<')[0];
assert.equal(cut(live_,'body'),cut(up,'body'),'the live test holds the migration body');assert.equal(cut(live_,'rollback'),cut(down,'rollback'),'and the rollback body');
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
const before=await snap_();
await db.exec('reset role;'+up);await assert.rejects(()=>db.exec('reset role;'+up),/من قبل/);await db.exec('rollback');await as(1);
const S=async(n,a,p)=>{await as(n);try{return await call('nursing_stores',[a,p||{}]);}finally{await as(1);}};

// ---------- who
await q("update public.admins set name='ممرضة أسنان تجربة' where id=$1",[id(51)]);
for(const n of [51,52,53,54,56]){for(const a of ['moves','waste','expiry'])await assert.rejects(()=>S(n,a),/لرئيس التمريض والمدير العام/,'refused: '+n+' '+a);}
for(const a of ['moves','waste','expiry'])assert.equal(typeof await S(55,a),'object');
await q("insert into public.admin_extra_roles(admin_id,role) values($1,'head_nursing')",[id(52)]);assert.equal(typeof await S(52,'expiry'),'object','the extra role is enough');await q("delete from public.admin_extra_roles where admin_id=$1",[id(52)]);
for(const ro of ['general_manager','super_admin','financial_manager','accountant','reception']){await q('update public.admins set role=$2 where id=$1',[id(53),ro]);if(/general|super/.test(ro))assert.equal(typeof await S(53,'moves'),'object',ro);else await assert.rejects(()=>S(53,'moves'),/لرئيس التمريض/,ro);}
await q('update public.admins set active=false where id=$1',[id(55)]);await assert.rejects(()=>S(55,'moves'),/لرئيس التمريض/,'a stopped account');await q('update public.admins set active=true where id=$1',[id(55)]);
{const g=(await q("select has_function_privilege('anon','public.nursing_stores(text,jsonb)','execute') a, has_function_privilege('authenticated','public.nursing_stores(text,jsonb)','execute') b, has_function_privilege('authenticated','clinic_reception.stores_ops(timestamptz,timestamptz,uuid[])','execute') c, has_function_privilege('authenticated','clinic_reception.stores_services(timestamptz,timestamptz,uuid[])','execute') d, has_function_privilege('authenticated','clinic_reception.stores_name(uuid)','execute') e"))[0];assert.deepEqual(g,{a:false,b:true,c:false,d:false,e:false});}
assert.equal((await q("select count(*)::int n from pg_proc where proname in ('nursing_stores','stores_ops','stores_services','stores_section','stores_nurse','stores_name') and proconfig is null"))[0].n,0,'search_path is pinned');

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
const waiting=await visit(dentist,plain);
const today=(await q("select (now() at time zone 'Africa/Cairo')::date::text d"))[0].d,day=n=>new Date(Date.parse(today)+n*864e5).toISOString().slice(0,10);
let m=await S(55,'moves');const sec=(x,k)=>x.sections.find(s=>s.key===k);
assert.deepEqual([m.today,m.from,m.to],[today,today,today]);assert.deepEqual(m.sections.map(s=>s.key),['general','dental','physio','beauty']);
assert.deepEqual([sec(m,'dental').services,sec(m,'dental').recorded],[6,4],'the consultation and the service not done yet are out');
assert.deepEqual(m.missing.map(x=>x.service),['تنظيف جير','تنظيف جير']);assert.deepEqual(Object.keys(m.missing[0]).sort(),['at','file_no','nurse','section','service'],'the file number, never the patient name');
let hoda=m.people.find(x=>x.id===id(51));assert.deepEqual([hoda.section,hoda.total,hoda.recorded],['dental',6,4]);assert(hoda.last_at&&hoda.saves>=3);
assert.equal(sec(m,'dental').issued,3,'gloves, anaesthetic, cotton');assert.deepEqual(m.moves.filter(x=>x.section==='dental').map(x=>x.item).sort(),['جلافز','قطن','كارتريدج بنج']);
// the open pack counts; a doctor's assistant is a name too; a nursing service with no name is nobody's
await q("insert into clinic_reception.open_packs(id,workspace_id,item_id,location_id,opened_by) values($1,$2,$3,$4,$5)",['0b000000-0000-4000-8000-000000000001',live,GLV,DENT,id(51)]);
await q("insert into clinic_reception.open_pack_uses(pack_id,order_id,quantity,kind,created_by) values('0b000000-0000-4000-8000-000000000001',$1,0.1,'use',$2)",[miss2.o,id(51)]);
await q('update clinic_reception.orders set performed_by=$2 where id=$1',[miss1.o,id(54)]);
m=await S(55,'moves');assert.equal(m.missing.length,1);assert.equal(m.missing[0].nurse,id(54));assert.deepEqual([m.people[0].id,m.people[0].total,m.people[0].recorded],[id(54),1,0],'who has something missing is first');
await q('update clinic_reception.orders set performed_by=null,executed_by=$2 where id=$1',[miss1.o,id(53)]);assert.equal((await S(55,'moves')).missing.length,0,'done from reception with no nurse on it: not counted');
await q('update clinic_reception.services set nursing=true where id=$1',[plain]);m=await S(55,'moves');assert.deepEqual([m.missing.length,m.missing[0].nurse],[1,null]);assert.deepEqual([m.people[0].id,m.people[0].name,m.people[0].total],[null,null,1],'a nursing service with no name');

// ---------- day edges, in Cairo
const at=(d,t)=>"('"+d+' '+t+"'::timestamp at time zone 'Africa/Cairo')";
await q('update clinic_reception.orders set completed_at='+at(today,'00:00:00')+' where id=$1',[miss1.o]);assert.equal((await S(55,'moves')).missing.length,1,'midnight is today');
await q('update clinic_reception.orders set completed_at='+at(day(-1),'23:59:59')+' where id=$1',[miss1.o]);assert.equal((await S(55,'moves')).missing.length,0);assert.equal((await S(55,'moves',{from:day(-1),to:day(-1)})).missing.length,1,'one second earlier is yesterday');
const ST='552cff60-fcad-4f4f-9e0e-5c7df1c3b6b7',NS='0a000000-0000-4000-8000-000000000001',CENTRAL='00000000-0000-4000-8000-000000000001';
const item=async(n,c,k)=>(await q("insert into public.inventory_items(name,category,base_unit,pricing_kind,created_by) values($1,$2,'قطعة',$3,$4) returning id",[n,c||'عام',k||'supply',id(1)]))[0].id;
const lot=async(i,no,e)=>(await q("insert into public.inventory_lots(item_id,lot_number,expiry_date,received_quantity,unit_cost,created_by) values($1,$2,$3,100,5,$4) returning id",[i,no,e,id(1)]))[0].id;
const mv=(i,st,l,k,qty,when,note,who,rt,ri)=>q("insert into public.inventory_movements(item_id,location_id,lot_id,movement_type,quantity_delta,unit_cost,note,created_by,occurred_at,reference_type,reference_id) values($1,$2,$3,$4,$5,5,$6,$7,"+(when||'now()')+",$8,$9)",[i,st,l,k,qty,note||'',id(who||52),rt||'',ri||null]);
const gz=await item('شاش تجربة'),a=await lot(gz,'A1',day(200)),b=await lot(gz,'B1',day(300));await mv(gz,NS,a,'receipt',50);await mv(gz,NS,b,'receipt',50);
const y=day(-3),YP={from:y,to:y};
await mv(gz,NS,a,'issue',-2,at(y,'00:00:00'),'نفس الصرف');await mv(gz,NS,b,'issue',-3,at(y,'00:00:00'),'نفس الصرف');await mv(gz,NS,a,'issue',-1,at(day(-4),'23:59:59'));await mv(gz,NS,a,'issue',-1,at(day(-2),'00:00:00'));
m=await S(55,'moves',YP);assert.equal(m.moves.length,1,'two batches of one save are one move; the days beside it are out');assert.deepEqual([m.moves[0].quantity,m.moves[0].section,m.moves[0].who,m.moves[0].kind],[5,'general','ممرضة عام','issue']);
assert.deepEqual(m.people.map(x=>[x.name,x.total,x.saves]),[['ممرضة عام',0,1]],'recorded, with no service on her name');
// transfer, return to a supplier, a return, beauty and physio items
const tr=(await q("insert into public.inventory_transfers(source_id,destination_id,requested_by,receiver_id) values($1,$2,$3,$3) returning id",[NS,ST,id(1)]))[0].id;
await mv(gz,NS,a,'transfer_out',-4,at(y,'10:00'),'',52,'transfer',tr);await mv(gz,ST,a,'transfer_in',4,at(y,'10:00'),'',52,'transfer',tr);await mv(gz,NS,a,'issue',-1,at(y,'10:05'),'x',52,'supplier_return',tr);await mv(gz,NS,a,'return',1,at(y,'10:10'));
const cream=await item('كريم تجربة','خامات التجميل'),gel=await item('جل تجربة','مستلزمات علاج طبيعي');await mv(cream,NS,null,'receipt',9);await mv(gel,NS,null,'receipt',9);await mv(cream,NS,null,'issue',-1,at(y,'11:00'));await mv(gel,NS,null,'issue',-1,at(y,'11:00'));
m=await S(55,'moves',YP);assert.deepEqual(m.sections.map(s=>s.issued),[1,0,1,1]);assert.deepEqual(m.moves.map(x=>x.kind).sort(),['back','issue','issue','issue','transfer']);assert.equal(m.moves.find(x=>x.kind==='transfer').to_store,'رئيسي أسنان');assert.equal(m.moves_total,5);

// ---------- waste
let w=await S(55,'waste');assert.deepEqual([w.total,w.rows.length,w.last_at],[0,0,null],'never recorded: the screen can say so');
await mv(gz,ST,a,'waste',-2,at(y,'12:00'),'العلبة اتقطعت',51);await mv(gz,NS,a,'expired',-1,at(y,'13:00'),'  ',52);
w=await S(55,'waste');assert.equal(w.total,0);assert(w.last_at,'the last one is known even outside the period');
w=await S(55,'waste',YP);assert.deepEqual(w.rows.map(r=>[r.kind,r.item,r.quantity,r.unit,r.reason,r.who,r.store,r.section]),[['expired','شاش تجربة',1,'قطعة',null,'ممرضة عام','فرعي مستلزمات تمريض','general'],['waste','شاش تجربة',2,'قطعة','العلبة اتقطعت','ممرضة أسنان تجربة','رئيسي أسنان','dental']]);
assert.deepEqual((await S(55,'moves',YP)).sections.map(s=>s.wasted),[1,1,0,0]);

// ---------- expiry
const lim=(await q("select ((now() at time zone 'Africa/Cairo')::date+interval '3 months')::date::text a,((now() at time zone 'Africa/Cairo')::date+interval '3 months'+interval '1 day')::date::text b"))[0];
const med=await item('دواء تجربة','أدوية');for(const [no,e] of [['L-1',day(-1)],['L-2',today],['L-3',lim.a],['L-4',lim.b],['L-5',null],['L-6',day(5)]]){const l=await lot(med,no,e);await mv(med,NS,l,'receipt',6);if(no==='L-6')await mv(med,NS,l,'issue',-6);}
const bare=await item('حقن تجربة','عام','medicine');await mv(bare,CENTRAL,null,'receipt',7);
let e=await S(55,'expiry');assert.deepEqual([e.today,e.until],[today,lim.a]);const L_=n=>e.rows.find(r=>r.lot===n);
assert.deepEqual(['L-1','L-2','L-3','L-4','L-5'].map(n=>[L_(n).state,L_(n).medicine]),[['expired',true],['soon',true],['soon',true],['later',true],['none',true]]);assert.equal(L_('L-6'),undefined,'an empty batch is out');
assert.deepEqual([L_('L-1').days,L_('L-2').days,L_('L-5').days],[-1,0,null]);assert.equal(e.rows[0].lot,'L-1','expired first');assert.equal(e.rows.at(-1).expiry,null,'no date last');
{const x=e.rows.find(r=>r.item==='حقن تجربة');assert.deepEqual([x.state,x.lot,x.quantity,x.medicine],['none',null,7,true],'stock with no batch at all has no date either, and the central store is seen');}
assert.equal(e.rows.find(r=>r.item==='شاش تجربة'&&r.store==='فرعي مستلزمات تمريض').medicine,false);

// ---------- another branch sees the central store only
await q("select set_config('t.branch','{0c000000-0000-4000-8000-000000000001}',false)");e=await S(55,'expiry');assert.deepEqual([e.rows.some(r=>r.item==='حقن تجربة'),e.rows.some(r=>/أسنان|تمريض/.test(r.store))],[true,false]);assert.equal((await S(55,'moves',YP)).moves_total,0);assert.equal((await S(55,'waste',YP)).last_at,null);assert.equal(sec(await S(55,'moves'),'dental').services,0);await q("select set_config('t.branch','',false)");

// ---------- periods, no money, nothing written, the way back
await assert.rejects(()=>S(55,'moves',{from:today,to:day(-1)}),/بعد النهاية/);await assert.rejects(()=>S(55,'waste',{from:day(-93),to:today}),/3 شهور/);assert.equal((await S(55,'waste',{from:day(-92),to:today})).total,2);
await assert.rejects(()=>S(55,'moves',{from:'x'}),/راجع التاريخ/);for(const x of ['save',null])await assert.rejects(()=>S(55,x),/غير معروف/);
const sums=async()=>(await q("select (select count(*) from public.inventory_movements) a,(select count(*) from clinic_reception.movements) b,(select count(*) from clinic_reception.audit) c,(select count(*) from clinic_reception.lots) d"))[0],n0=await sums();
const all=[await S(55,'moves',{from:day(-5),to:today}),await S(55,'waste',{from:day(-5),to:today}),await S(55,'expiry')];assert.deepEqual(await sums(),n0,'reading writes nothing');
const keys=new Set();(function walk(o){if(Array.isArray(o))o.forEach(walk);else if(o&&typeof o==='object')for(const k in o){keys.add(k);walk(o[k]);}})(all);
assert.deepEqual([...keys].filter(k=>/cost|price|amount|value|sale|profit|margin|fee|revenue|money|debit|credit/i.test(k)),[],'no money key');
assert.deepEqual([...keys].sort(),['at','days','expiry','file_no','from','id','issued','item','key','kind','last_at','lot','medicine','missing','moves','moves_total','name','nurse','people','quantity','reason','recorded','rows','saves','section','sections','service','services','state','store','to','to_store','today','total','unit','until','wasted','who'],'exactly these keys');
assert(!/مريض تجريبي|0101000000|@test/.test(JSON.stringify(all)),'no patient name, phone or e-mail');
await db.exec('reset role;'+down);await as(1);assert.deepEqual(await snap_(),before,'the rollback restores every function and grant');
// the live dry-run file itself, on this copy (sign-in as on the server: request.jwt.claim.sub)
await db.exec(\`reset role;alter table public.admins add column if not exists user_id uuid;alter table public.admins add column if not exists email text;
 create or replace function public.my_admin_id() returns uuid language sql stable security definer as $f$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid and active $f$;
 create or replace function public.default_branch_id() returns uuid language sql stable as $f$ select branch_id from public.inventory_locations where branch_id is not null order by id limit 1 $f$;
 update clinic_reception.workspaces set branch_id = public.default_branch_id() where mode = 'live';\`);
{const out=(await db.exec(live_)).flatMap(r=>r.rows||[]).filter(r=>r.result);if(process.env.SHOW)console.table(out);assert(out.length>=20);assert.deepEqual(out.filter(r=>r.result!=='PASS'),[],'every row of the live dry-run passes here');}
assert.equal((await db.query("select count(*)::int n from public.inventory_items where name like '%rollback%'")).rows[0].n,0,'the live dry-run leaves nothing');
await db.close();console.log('PASS head nurse stores: roles, no money keys, recorded / missing in every way, Cairo day edges, waste, expiry at 3 months, no date, branches, read only, exact rollback');
}`;
const fnHead = SRC.slice(SRC.indexOf('async function bodyFn(){'), SRC.indexOf(MARK)), src = fnHead + scenario;
const body = '{' + src.slice(src.indexOf('{') + 1, src.lastIndexOf('}')) + '}})().catch(e=>{console.error(e);process.exit(1);});';
const da = fs.readFileSync(path.join(__dirname, 'doctor-assistant-nursing-sql.cjs'), 'utf8'), runner = da.slice(da.indexOf('const file=path.join')).replace(/doctor-assistant-run-/g, 'head-nurse-stores-run-');
const setupSrc = SRC.slice(0, SRC.indexOf('/* eslint-disable no-undef */'));
const setup = new Function('require', '__dirname', 'fs', 'path', 'assert', setupSrc.replace("const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');", '') + ';return setup;')(require, __dirname, fs, path, assert);
const file = path.join(require('os').tmpdir(), 'head-nurse-stores-' + process.pid + '.cjs');
fs.writeFileSync(file, setup.replace(/__dirname/g, JSON.stringify(__dirname)) + 'const body=' + JSON.stringify(body) + ';\n' + runner);
try { require(file); } finally { setTimeout(() => { try { fs.unlinkSync(file); } catch (_) { /* gone already */ } }, 0); }
